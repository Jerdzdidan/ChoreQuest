<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Child;
use App\Models\QuestDelay;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Validation\Rule;
use Illuminate\Validation\ValidationException;

class QuestDelayController extends Controller
{
    /**
     * POST /my/quest-delays: the ring screen's Snooze and Stop for now, a
     * session left unfinished, and a session started.
     *
     * Reached with the child's token, or with the phone's alarm ticket for
     * that child, since the ring screen opens with no one signed in. The
     * time recorded is the server's, on arrival: a delay the phone could not
     * send is not counted.
     */
    public function store(Request $request): JsonResponse
    {
        /** @var Child $child */
        $child = $request->user();

        $data = $request->validate([
            'assignment_id' => ['required', 'integer'],
            'kind' => ['required', 'string', Rule::in(QuestDelay::KINDS)],
        ]);

        if (! $child->assignments()->whereKey($data['assignment_id'])->exists()) {
            throw ValidationException::withMessages([
                'assignment_id' => ['That quest is not yours.'],
            ]);
        }

        $delay = QuestDelay::create([
            'child_id' => $child->id,
            'assignment_id' => $data['assignment_id'],
            'kind' => $data['kind'],
        ]);

        return response()->json(['delay_id' => $delay->id], 201);
    }
}
