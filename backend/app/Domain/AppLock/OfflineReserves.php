<?php

namespace App\Domain\AppLock;

use App\Domain\Allocation\LedgerService;
use App\Models\AppLockPhone;
use App\Models\AppUnlock;
use App\Models\Child;
use App\Models\LedgerEntry;
use App\Models\OfflineReserve;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\DB;

/**
 * A child's offline reserve (rule 9, as amended): a few of their earned
 * minutes, spent by the server ahead of time for one phone, so a locked app
 * can still open there while the phone cannot reach the server.
 *
 * Only the server spends, still. Setting minutes aside writes them as spent,
 * one -minutes 'offline_reserve' row, and the phone counts them down one
 * minute at a time and never more. Back online, it reports how many it used
 * and which apps it opened, and the reserve settles: a +minutes
 * 'reserve_return' row gives the whole reserve back, a -used 'consumed' row
 * spends what was used, each opening is recorded as an unlock (rule 10),
 * and a new reserve is set aside from what the child has then. No earlier
 * row is changed (rule 2).
 *
 * The phone also falls back on its reserve when the server says the
 * child's balance is spent: the reserve is part of what they earned.
 */
class OfflineReserves
{
    /** The most minutes one phone holds for one child. */
    public const MINUTES = 10;

    /** The most offline openings one report may carry. */
    public const MAX_UNLOCKS = 200;

    public const NOTE_SET_ASIDE = 'Kept on a phone for offline use';

    public const NOTE_RETURNED = 'Offline time settled';

    /** The note on what was used of a reserve. */
    public const NOTE_USED = 'App Lock, offline';

    public function __construct(private readonly LedgerService $ledger) {}

    /**
     * Settles this child's open reserve on $deviceKey with the phone's
     * report, then sets a new one aside.
     *
     * $reportedId is the reserve the phone's report is about: null when it
     * holds none. $usedMinutes and $unlocks are everything it has drawn and
     * opened from that reserve so far, whether or not an earlier report
     * already carried some of it.
     *
     * A reserve is only set aside on a phone App Lock is on for.
     *
     * @param  list<array{package: string, at: Carbon}>  $unlocks
     */
    public function sync(
        Child $child,
        string $deviceKey,
        ?int $reportedId,
        int $usedMinutes,
        array $unlocks,
        Carbon $now,
        Carbon $today,
    ): ReserveResult {
        return DB::transaction(function () use ($child, $deviceKey, $reportedId, $usedMinutes, $unlocks, $now, $today) {
            // One at a time per child, as spending is: two phones settling
            // at once cannot both set aside the same minutes.
            $locked = Child::whereKey($child->id)->lockForUpdate()->firstOrFail();

            $open = OfflineReserve::where('child_id', $locked->id)
                ->where('device_key', $deviceKey)
                ->whereNull('settled_at')
                ->lockForUpdate()
                ->first();

            $used = null;
            if ($open !== null) {
                [$usedMinutes, $unlocks] = $this->newSince($open, $locked, $deviceKey, $reportedId, $usedMinutes, $unlocks);
                $used = $this->settle($open, $locked, $deviceKey, $usedMinutes, $unlocks, $now, $today);
            }

            $balance = $this->ledger->balance($locked);
            $appLockOn = AppLockPhone::where('user_id', $locked->user_id)->where('device_key', $deviceKey)->exists();
            $minutes = $appLockOn ? min(self::MINUTES, max(0, $balance)) : 0;

            $reserve = null;
            if ($minutes > 0) {
                $entry = LedgerEntry::create([
                    'child_id' => $locked->id,
                    'entry_type' => LedgerEntry::OFFLINE_RESERVE,
                    'minutes' => -$minutes,
                    'for_date' => $today->toDateString(),
                    'note' => self::NOTE_SET_ASIDE,
                ]);
                $reserve = OfflineReserve::create([
                    'child_id' => $locked->id,
                    'device_key' => $deviceKey,
                    'minutes' => $minutes,
                    'set_aside_entry_id' => $entry->id,
                ]);
                $balance -= $minutes;
            }

            return new ReserveResult($reserve, $balance, $used);
        });
    }

    /** Minutes held in open reserves for this child, on every phone. */
    public function heldFor(Child $child): int
    {
        return (int) OfflineReserve::where('child_id', $child->id)->whereNull('settled_at')->sum('minutes');
    }

    /**
     * The part of the phone's report that is about $open.
     *
     * A report about another reserve means an earlier answer never reached
     * the phone: it went on drawing from a reserve that had already settled.
     * What it drew beyond that settlement belongs to $open, and the
     * openings already recorded are skipped. A phone with no reserve, or
     * one the server does not know, used none of $open.
     *
     * @param  list<array{package: string, at: Carbon}>  $unlocks
     * @return array{0: int, 1: list<array{package: string, at: Carbon}>}
     */
    private function newSince(OfflineReserve $open, Child $child, string $deviceKey, ?int $reportedId, int $usedMinutes, array $unlocks): array
    {
        if ($reportedId === $open->id) {
            return [$usedMinutes, $unlocks];
        }
        $earlier = $reportedId === null ? null : OfflineReserve::whereKey($reportedId)
            ->where('child_id', $child->id)
            ->where('device_key', $deviceKey)
            ->whereNotNull('settled_at')
            ->first();
        if ($earlier === null) {
            return [0, []];
        }

        return [
            max(0, $usedMinutes - (int) $earlier->minutes_used),
            array_values(array_slice($unlocks, (int) $earlier->unlocks_count)),
        ];
    }

    /**
     * @param  list<array{package: string, at: Carbon}>  $unlocks
     * @return int The minutes it used, as written.
     */
    private function settle(OfflineReserve $reserve, Child $child, string $deviceKey, int $usedMinutes, array $unlocks, Carbon $now, Carbon $today): int
    {
        $used = max(0, min($reserve->minutes, $usedMinutes));

        $returned = LedgerEntry::create([
            'child_id' => $child->id,
            'entry_type' => LedgerEntry::RESERVE_RETURN,
            'minutes' => $reserve->minutes,
            'for_date' => $today->toDateString(),
            'note' => self::NOTE_RETURNED,
        ]);
        if ($used > 0) {
            LedgerEntry::create([
                'child_id' => $child->id,
                'entry_type' => LedgerEntry::CONSUMED,
                'minutes' => -$used,
                'for_date' => $today->toDateString(),
                'note' => self::NOTE_USED,
            ]);
        }

        // When each app was opened, as the phone's clock said, kept within
        // the reserve's own lifetime.
        $from = $reserve->created_at;
        foreach ($unlocks as $unlock) {
            $at = $unlock['at']->copy()->max($from)->min($now);
            (new AppUnlock)->forceFill([
                'user_id' => $child->user_id,
                'device_key' => $deviceKey,
                'package' => $unlock['package'],
                'method' => AppUnlock::CHILD_RESERVE,
                'child_id' => $child->id,
                'created_at' => $at,
            ])->save();
        }

        $reserve->forceFill([
            'minutes_used' => $used,
            'unlocks_count' => count($unlocks),
            'return_entry_id' => $returned->id,
            'settled_at' => $now,
        ])->save();

        return $used;
    }
}
