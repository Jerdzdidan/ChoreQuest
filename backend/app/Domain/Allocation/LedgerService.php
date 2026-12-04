<?php

namespace App\Domain\Allocation;

use App\Models\Child;
use App\Models\FamilyQuest;
use App\Models\LedgerEntry;
use App\Models\QuestDelay;
use App\Models\Submission;
use Illuminate\Database\QueryException;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\DB;

/**
 * Everything the engine deliberately does not do: reading the ledger, holding
 * a lock, and writing the result.
 *
 * The engine decides; this class arranges for it to decide on figures that
 * cannot change underneath it.
 */
class LedgerService
{
    /**
     * A week runs Monday to Sunday.
     *
     * A rolling seven-day window would be defensible arithmetically but not to
     * a child: earning less today than yesterday for the same chore has no
     * visible cause under a rolling window. A fixed boundary is predictable,
     * which is the property the study is actually claiming.
     */
    public const WEEK_STARTS_ON = Carbon::MONDAY;

    public function __construct(private readonly AllocationEngine $engine)
    {
    }

    /**
     * Credit an approved submission. Safe to call twice: the unique index on
     * (submission_id, entry_type) means a second attempt writes nothing and
     * the existing entry comes back instead.
     */
    public function credit(Submission $submission): ?LedgerEntry
    {
        return DB::transaction(function () use ($submission) {
            // Serialise allocation for this child. Without the lock, two
            // submissions approved at the same moment both read the same
            // remaining allowance and both release against it, quietly
            // exceeding the cap.
            $child = Child::whereKey($submission->child_id)->lockForUpdate()->firstOrFail();

            $existing = $this->entryFor($submission, LedgerEntry::EARNED);

            if ($existing) {
                return $existing;
            }

            $rule = $child->rule();
            $forDate = $submission->for_date;
            $late = $rule->late_deduction_enabled;
            $delayed = $late ? $this->delayedMinutes($submission) : 0;

            $allocation = $this->engine->compute(
                points: $submission->assignment->points,
                minutesPerPoint: $rule->minutes_per_point,
                dailyCapMinutes: $rule->daily_cap_minutes,
                weeklyCapMinutes: $rule->weekly_cap_minutes,
                alreadyEarnedToday: $this->earnedOn($child, $forDate),
                alreadyEarnedThisWeek: $this->earnedInWeekOf($child, $forDate),
                delayedMinutes: $delayed,
                deductEveryHours: $late ? $rule->late_deduction_every_hours : 0,
                deductPoints: $late ? $rule->late_deduction_points : 0,
            );

            $notes = array_filter([
                $allocation->pointsDeducted > 0
                    ? sprintf('%d %s off for putting it off %s', $allocation->pointsDeducted,
                        $allocation->pointsDeducted === 1 ? 'point' : 'points', self::duration($delayed))
                    : null,
                $allocation->cappedBy ? 'Trimmed by the '.$allocation->cappedBy.' limit' : null,
            ]);

            try {
                return LedgerEntry::create([
                    'child_id' => $child->id,
                    'submission_id' => $submission->id,
                    'entry_type' => LedgerEntry::EARNED,
                    'minutes' => $allocation->releasedMinutes,
                    'points' => $allocation->points,
                    'points_deducted' => $allocation->pointsDeducted ?: null,
                    'minutes_gross' => $allocation->grossMinutes,
                    'minutes_forfeited' => $allocation->forfeitedMinutes,
                    'for_date' => $forDate,
                    'note' => $notes === [] ? null : implode('; ', $notes),
                ]);
            } catch (QueryException) {
                // Lost a race to the unique index. The other writer's entry is
                // the correct one, so this call becomes a no-op.
                return $this->entryFor($submission, LedgerEntry::EARNED);
            }
        });
    }

    /**
     * A child's share of a family quest's reward (F3).
     *
     * Hangs off one of that child's own approved photos, so no screen time is
     * ever written without one, and goes through the same engine as a chore,
     * so a reward cannot take a child past the day's or the week's cap. Safe
     * to call twice: the unique index on (family_quest_id, child_id) means a
     * second attempt writes nothing and the first entry comes back.
     */
    public function creditFamilyReward(
        Child $child,
        FamilyQuest $quest,
        Submission $contribution,
        Carbon $forDate,
    ): ?LedgerEntry {
        return DB::transaction(function () use ($child, $quest, $contribution, $forDate) {
            $locked = Child::whereKey($child->id)->lockForUpdate()->firstOrFail();

            $existing = LedgerEntry::where('family_quest_id', $quest->id)
                ->where('child_id', $locked->id)
                ->first();

            if ($existing) {
                return $existing;
            }

            $rule = $locked->rule();

            // The reward is minutes, not points, so it enters the engine at a
            // minute each and the caps do the rest.
            $allocation = $this->engine->compute(
                points: $quest->reward_minutes_each,
                minutesPerPoint: 1,
                dailyCapMinutes: $rule->daily_cap_minutes,
                weeklyCapMinutes: $rule->weekly_cap_minutes,
                alreadyEarnedToday: $this->earnedOn($locked, $forDate),
                alreadyEarnedThisWeek: $this->earnedInWeekOf($locked, $forDate),
            );

            try {
                return LedgerEntry::create([
                    'child_id' => $locked->id,
                    'submission_id' => $contribution->id,
                    'family_quest_id' => $quest->id,
                    'entry_type' => LedgerEntry::FAMILY_REWARD,
                    'minutes' => $allocation->releasedMinutes,
                    'points' => null,
                    'minutes_gross' => $allocation->grossMinutes,
                    'minutes_forfeited' => $allocation->forfeitedMinutes,
                    'for_date' => $forDate,
                    'note' => 'Family quest: '.$quest->title
                        .($allocation->cappedBy ? ', trimmed by the '.$allocation->cappedBy.' limit' : ''),
                ]);
            } catch (QueryException) {
                // Lost a race to the unique index; the other writer's entry is
                // the correct one.
                return LedgerEntry::where('family_quest_id', $quest->id)
                    ->where('child_id', $locked->id)
                    ->first();
            }
        });
    }

    /**
     * Undo a credit after a parent overturns an approval.
     *
     * The original entry stays. A compensating entry is appended instead, so
     * the history still shows that minutes were granted and then withdrawn,
     * which is what a parent explaining the decision to a child needs.
     *
     * The reversal is for the full amount even when the child has already
     * spent it, so the balance can land below zero and is then worked off by
     * the next chore. Forgiving the shortfall would mean an overturned
     * approval sometimes costs nothing, and a child would learn that quickly.
     */
    public function reverse(Submission $submission, ?string $note = null): ?LedgerEntry
    {
        return DB::transaction(function () use ($submission, $note) {
            $child = Child::whereKey($submission->child_id)->lockForUpdate()->firstOrFail();

            $credit = $this->entryFor($submission, LedgerEntry::EARNED);

            if (! $credit || $credit->minutes === 0) {
                return null;
            }

            $already = $this->entryFor($submission, LedgerEntry::REVERSAL);

            if ($already) {
                return $already;
            }

            try {
                return LedgerEntry::create([
                    'child_id' => $child->id,
                    'submission_id' => $submission->id,
                    'entry_type' => LedgerEntry::REVERSAL,
                    'minutes' => -$credit->minutes,
                    'for_date' => $credit->for_date,
                    'note' => $note ?? 'A grown-up changed this to not finished',
                ]);
            } catch (QueryException) {
                return $this->entryFor($submission, LedgerEntry::REVERSAL);
            }
        });
    }

    /**
     * Whether this submission's earning has already been taken back.
     *
     * The unique index allows one earning and one reversal per submission, so
     * after a reversal a second approval could not credit the chore again: it
     * would mark the photo approved while its minutes stayed withdrawn. The
     * caller refuses that approval instead of recording it.
     */
    public function hasBeenReversed(Submission $submission): bool
    {
        return $this->entryFor($submission, LedgerEntry::REVERSAL) !== null;
    }

    /**
     * Spend screen time. Never takes the balance below zero, so a child cannot
     * spend minutes they do not have.
     */
    public function consume(Child $child, int $minutes, ?string $note = null): LedgerEntry
    {
        return DB::transaction(function () use ($child, $minutes, $note) {
            $locked = Child::whereKey($child->id)->lockForUpdate()->firstOrFail();

            $take = min(max(0, $minutes), max(0, $this->balance($locked)));

            return LedgerEntry::create([
                'child_id' => $locked->id,
                'entry_type' => LedgerEntry::CONSUMED,
                'minutes' => -$take,
                'for_date' => $locked->localNow()->toDateString(),
                'note' => $note,
            ]);
        });
    }

    public function balance(Child $child): int
    {
        return (int) LedgerEntry::where('child_id', $child->id)->sum('minutes');
    }

    /**
     * Only earnings count towards a cap: a chore's own minutes and a share of
     * a family quest's reward (F3) alike.
     *
     * A reversal must not hand back cap headroom: if it did, an
     * approve-reject-approve cycle would let a child earn past the daily
     * limit. So the caps are computed from EARNED rows alone, while the
     * spendable balance is computed from every row.
     */
    public function earnedOn(Child $child, Carbon $date): int
    {
        return (int) LedgerEntry::where('child_id', $child->id)
            ->whereIn('entry_type', LedgerEntry::EARNING_KINDS)
            ->whereDate('for_date', $date->toDateString())
            ->sum('minutes');
    }

    public function earnedInWeekOf(Child $child, Carbon $date): int
    {
        $start = $date->copy()->startOfWeek(self::WEEK_STARTS_ON);
        $end = $start->copy()->addDays(6);

        return (int) LedgerEntry::where('child_id', $child->id)
            ->whereIn('entry_type', LedgerEntry::EARNING_KINDS)
            ->whereBetween('for_date', [$start->toDateString(), $end->toDateString()])
            ->sum('minutes');
    }

    /**
     * How long, in whole minutes, a submission's quest was put off before
     * its session began: the input to the late-point rule.
     *
     * The clock starts at the first Snooze or Stop for now on the ring screen
     * since the quest's previous submission. It stops while a session is
     * under way (started), and starts again when the child leaves a session
     * unfinished (left); a left with nothing put off before it starts
     * nothing. It ends when this submission's session began, or when the
     * submission arrived if the phone's start is later than that. Each time
     * is the server's, from when the record arrived, so a Snooze the phone
     * could not send is not counted.
     */
    public function delayedMinutes(Submission $submission): int
    {
        $arrived = $submission->created_at;
        $began = $submission->session_started_at;
        $end = $began !== null && $began->lte($arrived) ? $began : $arrived;

        $previous = Submission::where('assignment_id', $submission->assignment_id)
            ->where('child_id', $submission->child_id)
            ->where('id', '<', $submission->id)
            ->max('created_at');

        $delays = QuestDelay::where('child_id', $submission->child_id)
            ->where('assignment_id', $submission->assignment_id)
            ->when($previous, fn ($query) => $query->where('created_at', '>', $previous))
            ->where('created_at', '<=', $end)
            ->orderBy('created_at')
            ->orderBy('id')
            ->get(['kind', 'created_at']);

        $seconds = 0;
        $since = null;
        $putOff = false;

        foreach ($delays as $delay) {
            $at = $delay->created_at->getTimestamp();

            if (in_array($delay->kind, [QuestDelay::SNOOZED, QuestDelay::STOPPED], true)) {
                $putOff = true;
                $since ??= $at;
            } elseif ($delay->kind === QuestDelay::LEFT) {
                if ($putOff) {
                    $since ??= $at;
                }
            } elseif ($delay->kind === QuestDelay::STARTED && $since !== null) {
                $seconds += max(0, $at - $since);
                $since = null;
            }
        }

        if ($since !== null) {
            $seconds += max(0, $end->getTimestamp() - $since);
        }

        return intdiv($seconds, 60);
    }

    /**
     * What the late-point rule would take off a submission waiting for the
     * parent, for their review: null when the rule is off for the child or
     * the quest was not put off.
     *
     * @return array{delayed_minutes: int, points_off: int}|null
     */
    public function lateDeduction(Submission $submission): ?array
    {
        $rule = $submission->child->rule();
        if (! $rule->late_deduction_enabled) {
            return null;
        }

        $delayed = $this->delayedMinutes($submission);
        if ($delayed === 0) {
            return null;
        }

        return [
            'delayed_minutes' => $delayed,
            'points_off' => AllocationEngine::pointsOff(
                $submission->assignment->points,
                $delayed,
                $rule->late_deduction_every_hours,
                $rule->late_deduction_points,
            ),
        ];
    }

    /** "2 h 10 min", "45 min". */
    private static function duration(int $minutes): string
    {
        $hours = intdiv($minutes, 60);
        $rest = $minutes % 60;

        return match (true) {
            $hours === 0 => $rest.' min',
            $rest === 0 => $hours.' h',
            default => $hours.' h '.$rest.' min',
        };
    }

    private function entryFor(Submission $submission, string $type): ?LedgerEntry
    {
        return LedgerEntry::where('submission_id', $submission->id)
            ->where('entry_type', $type)
            ->first();
    }
}
