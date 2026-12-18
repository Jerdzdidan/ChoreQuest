<?php

namespace App\Http\Controllers\Api;

use App\Domain\Allocation\LedgerService;
use App\Domain\Progress\ProgressService;
use App\Domain\Verification\Decision;
use App\Http\Controllers\Controller;
use App\Models\Assignment;
use App\Models\Child;
use App\Models\Submission;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

/**
 * GET /children/{child}/chores (QA, 18 December 2026): one child's chores as
 * the parent's Chores tab shows them, in four lists, every day counted in
 * the household's own timezone.
 *
 * - finished: what the child sent in the last 7 days, today included,
 *   newest first, whatever became of it, each with its Before and After as
 *   the notification list sends them.
 * - missed: quests missed today: due today (CompletionRate::dueOn), nothing
 *   sent for today (MissedQuests), and their time already past. A quest
 *   with no time is not missed until the day is over, and one given today
 *   after its time is not missed today.
 * - daily: every repeating quest, on or paused.
 * - one_time: every one-off quest not yet done, its day still to come or
 *   gone by; done means something was sent for it and not sent back.
 *
 * Read-only: it changes nothing, and decides nothing the rest of the app
 * does not already decide the same way.
 */
class ChildChoresController extends Controller
{
    public function __construct(
        private readonly ProgressService $progress,
        private readonly LedgerService $ledger,
    ) {
    }

    public function show(Request $request, Child $child): JsonResponse
    {
        abort_unless($child->user_id === $request->user()->id, 404);

        $now = $child->localNow();
        $today = $now->toDateString();
        $clock = $now->format('H:i');

        $finished = $child->submissions()
            ->with(['assignment.template', 'child'])
            ->whereDate('for_date', '>=', $now->copy()->subDays(6)->toDateString())
            ->latest()
            ->get();

        $assignments = $child->assignments()->with('template')->orderBy('due_time')->get();

        $dueNotSent = array_column($this->progress->missedOn($child, $today), 'assignment_id');
        $missed = $assignments->filter(function (Assignment $a) use ($dueNotSent, $today, $clock, $now) {
            if (! in_array($a->id, $dueNotSent, true) || $a->due_time === null) {
                return false;
            }
            $due = substr((string) $a->due_time, 0, 5);
            $given = $a->created_at->copy()->setTimezone($now->getTimezone());

            return $due <= $clock
                && ! ($given->toDateString() === $today && $given->format('H:i') >= $due);
        });

        $once = $assignments->where('recurrence', 'once');
        $doneOnce = $child->submissions()
            ->whereIn('assignment_id', $once->pluck('id'))
            ->where('status', '!=', Decision::REJECTED)
            ->pluck('assignment_id')
            ->flip();

        return response()->json([
            'today' => $today,
            'finished' => $finished->map(fn (Submission $s) => SubmissionController::payloadFor($s) + [
                'child_name' => $s->child->name,
                // As the review queue sends it (ReviewController::index).
                'late' => $s->status === Decision::PENDING ? $this->ledger->lateDeduction($s) : null,
            ])->values()->all(),
            'missed' => $missed->map(fn (Assignment $a) => AssignmentController::payloadFor($a))->values()->all(),
            'daily' => $assignments->where('recurrence', 'daily')
                ->map(fn (Assignment $a) => AssignmentController::payloadFor($a))->values()->all(),
            'one_time' => $once->reject(fn (Assignment $a) => $doneOnce->has($a->id))
                ->sortBy(fn (Assignment $a) => $a->scheduled_date?->toDateString().' '.$a->due_time)
                ->map(fn (Assignment $a) => AssignmentController::payloadFor($a))->values()->all(),
        ]);
    }
}
