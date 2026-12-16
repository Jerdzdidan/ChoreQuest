<?php

namespace App\Http\Controllers\Api;

use App\Domain\Allocation\LedgerService;
use App\Domain\Family\FamilyQuestService;
use App\Domain\Model\ModelConfig;
use App\Domain\Progress\BadgeService;
use App\Domain\Verification\Decision;
use App\Domain\Verification\Evidence;
use App\Domain\Verification\EvidenceRouter;
use App\Domain\Verification\Routing;
use App\Domain\Verification\UprightPhoto;
use App\Http\Controllers\Controller;
use App\Models\Child;
use App\Models\Submission;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Storage;
use Illuminate\Validation\ValidationException;

/**
 * POST /quest-sessions (BE-2), for a child, or the phone's alarm ticket for
 * them when the quest was started from its ringing alarm: a finished live
 * quest session, Before and After photos and the evidence summary.
 *
 * Stored as one submission, the row XP, streaks, badges, family quests and
 * the ledger already read. It arrives pending, routing pending_review, the
 * honest word for "waiting for a person", and most sessions stay that way
 * until a parent decides (ReviewController::decide).
 *
 * One kind is approved here instead (QA 6 December, slice C): a session the
 * model watched, of a chore whose auto_approve switch is on, with strong
 * evidence (EvidenceRouter). It is credited at once exactly as a parent's
 * approval would be, its routing says auto_approved so the machine's
 * verdict stays apart from any later parent decision, and the parent can
 * still undo it.
 */
class SessionController extends Controller
{
    public function __construct(
        private readonly EvidenceRouter $router,
        private readonly LedgerService $ledger,
        private readonly BadgeService $badges,
        private readonly FamilyQuestService $family,
    ) {
    }

    public function store(Request $request): JsonResponse
    {
        /** @var Child $child */
        $child = $request->user();

        $data = $request->validate([
            'assignment_id' => ['required', 'integer'],
            'before' => ['required', 'image', 'max:8192'],
            'after' => ['required', 'image', 'max:8192'],
            'evidence' => ['required', 'string', 'max:'.Evidence::MAX_BYTES],
            'client_token' => ['required', 'uuid'],
        ]);

        // A replayed upload returns the original rather than creating a twin.
        $existing = Submission::where('client_token', $data['client_token'])->first();
        if ($existing) {
            abort_unless($existing->child_id === $child->id, 409);

            return response()->json(['submission' => SubmissionController::payloadFor($existing), 'duplicate' => true]);
        }

        $raw = json_decode($data['evidence'], true);
        if (! is_array($raw)) {
            throw ValidationException::withMessages(['evidence' => ['The evidence must be a JSON object.']]);
        }

        $assignment = $child->assignments()->with('template')->find($data['assignment_id']);
        abort_unless($assignment, 404);

        $today = $child->localNow()->toDateString();

        // One approved session per chore per day, as for photos before.
        $alreadyDone = $child->submissions()
            ->where('assignment_id', $assignment->id)
            ->whereDate('for_date', $today)
            ->where('status', Decision::APPROVED)
            ->exists();
        if ($alreadyDone) {
            throw ValidationException::withMessages([
                'assignment_id' => ['You have already finished this quest today.'],
            ]);
        }

        $evidence = Evidence::clean($raw);

        // The server decides whether the model's figures count, from the
        // catalogue, not from what the phone says: a custom or manual chore
        // is manual whatever arrives, and so is a session the model sat out.
        $motion = $assignment->template->isMotionChecked()
            && ($evidence['mode'] ?? null) === 'lstm'
            && ! ($evidence['model_unavailable'] ?? false);
        $mode = $motion ? Submission::MODE_LSTM : Submission::MODE_MANUAL;
        $evidence['mode'] = $mode;

        $folder = "submissions/{$child->id}";
        $before = $request->file('before')->store($folder, 'local');
        $after = $request->file('after')->store($folder, 'local');

        // Upright, and with the phone's metadata gone, before anyone sees
        // them (rule 7).
        UprightPhoto::fix(Storage::disk('local')->path($before));
        UprightPhoto::fix(Storage::disk('local')->path($after));

        $submission = $child->submissions()->create([
            'assignment_id' => $assignment->id,
            'photo_path' => $after,
            'before_photo_path' => $before,
            // The model's columns carry its figures only for a movement-
            // checked chore; model_label names the chore it watched for.
            'model_label' => $motion ? $assignment->template->key : null,
            'model_confidence' => $motion ? ($evidence['mean_probability'] ?? null) : null,
            'model_version' => $motion ? ($evidence['model_version'] ?? null) : null,
            'inference_ms' => $motion ? ($evidence['mean_model_ms'] ?? null) : null,
            'evidence' => $evidence,
            'session_started_at' => $this->time($evidence['started_at'] ?? null),
            'session_done_at' => $this->time($evidence['finished_at'] ?? null),
            'active_seconds' => $motion ? ($evidence['active_seconds'] ?? null) : null,
            'verification_mode' => $mode,
            'camera_source' => $this->camera($evidence['camera'] ?? null),
            'routing' => Routing::PENDING_REVIEW,
            'status' => Decision::PENDING,
            'for_date' => $today,
            'client_token' => $data['client_token'],
        ]);

        $submission->setRelation('assignment', $assignment);

        $routing = $this->router->route(
            $motion,
            ModelConfig::autoApproves($assignment->template->key),
            $assignment->template->key,
            $evidence,
            ModelConfig::evidenceBands(),
        );

        // Sent with the phone's alarm ticket, from a quest started on the
        // ring screen with no PIN (QA, 16 December 2026): nothing showed it
        // was the child, so a parent always decides, whatever the evidence.
        $byTicket = ! $child->tokenCan('child');

        if ($routing === Routing::AUTO_APPROVED && ! $byTicket) {
            $submission = $this->approve($submission);
        }

        return response()->json(['submission' => SubmissionController::payloadFor($submission)], 201);
    }

    /**
     * Approves a strong session as a parent's approval would: the ledger,
     * the household's shared quests, then badges once it has committed.
     *
     * Only while it is still waiting and nothing else of the same chore was
     * approved for that day in the meantime; otherwise it stays with the
     * parent. A failure on the way rolls back and leaves it waiting too,
     * which is where it would have been without automatic approval.
     */
    private function approve(Submission $submission): Submission
    {
        try {
            return DB::transaction(function () use ($submission) {
                // The submission's row, then the child's: the order
                // ReviewController::decide and LedgerService::credit take
                // them in, so the two never wait on each other. Two sessions
                // of one chore arriving together are approved one at a time,
                // and the second sees the first.
                $locked = Submission::whereKey($submission->id)->lockForUpdate()->firstOrFail();
                Child::whereKey($locked->child_id)->lockForUpdate()->firstOrFail();

                $taken = Submission::where('child_id', $locked->child_id)
                    ->where('assignment_id', $locked->assignment_id)
                    ->whereDate('for_date', $locked->for_date->toDateString())
                    ->where('status', Decision::APPROVED)
                    ->whereKeyNot($locked->id)
                    ->exists();

                if ($taken || $locked->status !== Decision::PENDING || $locked->parent_decision !== null) {
                    return $locked->load('assignment.template');
                }

                // The machine's verdict, written once. The parent's own
                // columns stay empty for the parent.
                $locked->update([
                    'routing' => Routing::AUTO_APPROVED,
                    'status' => Decision::APPROVED,
                ]);
                $locked->load('assignment.template');

                $this->ledger->credit($locked);
                $this->family->record($locked);

                $childId = $locked->child_id;
                DB::afterCommit(function () use ($childId) {
                    $child = Child::find($childId);

                    if ($child) {
                        $this->badges->awardAfterApproval($child);
                    }
                });

                return $locked;
            });
        } catch (\Throwable $e) {
            report($e);

            return $submission->refresh()->load('assignment.template');
        }
    }

    /**
     * An ISO time from the phone, in UTC as every timestamp is stored, or
     * none when it cannot be read. Without the conversion a phone's
     * 09:00+08:00 would be stored as 09:00 UTC, eight hours late.
     */
    private function time(?string $raw): ?Carbon
    {
        if ($raw === null) {
            return null;
        }
        try {
            return Carbon::parse($raw)->utc();
        } catch (\Throwable) {
            return null;
        }
    }

    /** The camera as the assignments table names sources: phone or external. */
    private function camera(?string $raw): ?string
    {
        return match (true) {
            $raw === null => null,
            str_starts_with($raw, 'phone') => 'phone',
            default => 'external',
        };
    }
}
