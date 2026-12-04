<?php

namespace App\Http\Controllers\Api;

use App\Domain\AppLock\AppLockInput;
use App\Domain\Auth\AlarmTickets;
use App\Http\Controllers\Controller;
use App\Models\Child;
use App\Models\User;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

/**
 * POST /alarm-tickets, parent only: an alarm ticket for every child of the
 * household, for the phone the grown-up is signed in on (AlarmTickets).
 *
 * With them the phone rings every child's quests with no one signed in, the
 * ring screen showing whose quest it is, so no child has to sign in on the
 * phone first. Each replaces any ticket this phone held for that child.
 */
class AlarmTicketController extends Controller
{
    public function store(Request $request): JsonResponse
    {
        $data = $request->validate([
            'device_key' => AppLockInput::deviceKey(),
        ]);

        /** @var User $parent */
        $parent = $request->user();

        $tickets = $parent->children()->orderBy('id')->get()->map(fn (Child $child) => [
            'child' => [
                'id' => $child->id,
                'name' => $child->name,
                'avatar' => $child->avatar,
            ],
            'ticket' => AlarmTickets::issue($child, $data['device_key']),
        ]);

        return response()->json(['tickets' => $tickets->all()]);
    }
}
