<?php

namespace App\Http\Controllers\Api;

use App\Domain\Verification\Decision;
use App\Http\Controllers\Controller;
use App\Models\Assignment;
use App\Models\Child;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

/**
 * GET /my/schedule (BE-7), for the child or the phone's alarm ticket for
 * them: everything the phone needs to arm its alarms with no further request, kept on the phone so it works offline
 * (DV-2, DV-3).
 *
 * Every active daily assignment, whatever its weekdays, and every active
 * one-time assignment from the household's today on, each with its schedule,
 * its chore (verification mode, class and minimum time included) and the
 * latest day it was sent and not sent back (`sent_on`); the
 * server's time; and the household's timezone and date, so the phone works
 * the next ring out on the household's clock (TZ1-TZ3).
 */
class MyScheduleController extends Controller
{
    public function show(Request $request): JsonResponse
    {
        /** @var Child $child */
        $child = $request->user();
        $now = $child->localNow();

        $assignments = $child->assignments()
            ->with('template')
            ->where('is_active', true)
            ->where(fn ($q) => $q
                ->where('recurrence', 'daily')
                ->orWhere(fn ($once) => $once
                    ->where('recurrence', 'once')
                    ->whereDate('scheduled_date', '>=', $now->toDateString())))
            ->orderBy('id')
            ->get();

        // The household's latest day each quest was sent and not sent back
        // (waiting for a grown-up, or approved): the phone skips that day's
        // ring, so a quest done early does not ring later the same day.
        $sentOn = $child->submissions()
            ->toBase()
            ->whereIn('assignment_id', $assignments->pluck('id'))
            ->whereIn('status', [Decision::PENDING, Decision::APPROVED])
            ->groupBy('assignment_id')
            ->selectRaw('assignment_id, MAX(for_date) AS sent_on')
            ->pluck('sent_on', 'assignment_id');

        return response()->json([
            // Whose schedule it is: a family phone keeps one per child, and
            // its ring screen shows the child's face and name.
            'child' => [
                'id' => $child->id,
                'name' => $child->name,
                'avatar' => $child->avatar,
            ],
            'server_time' => now()->toIso8601String(),
            'timezone' => $now->timezoneName,
            'today' => $now->toDateString(),
            'assignments' => $assignments->map(fn (Assignment $a) => AssignmentController::payloadFor($a) + [
                'sent_on' => isset($sentOn[$a->id]) ? substr((string) $sentOn[$a->id], 0, 10) : null,
            ])->all(),
        ]);
    }
}
