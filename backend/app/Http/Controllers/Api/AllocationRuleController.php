<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\AllocationRule;
use App\Models\Child;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Validation\ValidationException;

/**
 * The parent's screen-time rules for one child: the exchange rate, the two
 * caps, the late-point rule, and the two confidence thresholds. The phone
 * no longer shows the thresholds (rule 4 keeps the model's own in the model
 * config); they are still accepted from older builds.
 */
class AllocationRuleController extends Controller
{
    public function show(Request $request, Child $child): JsonResponse
    {
        $this->authoriseOwnership($request, $child);

        return response()->json(['rule' => $this->payload($child->rule())]);
    }

    public function update(Request $request, Child $child): JsonResponse
    {
        $this->authoriseOwnership($request, $child);

        $data = $request->validate([
            'minutes_per_point' => ['sometimes', 'integer', 'min:1', 'max:120'],
            'daily_cap_minutes' => ['sometimes', 'integer', 'min:0', 'max:1440'],
            'weekly_cap_minutes' => ['sometimes', 'integer', 'min:0', 'max:10080'],
            'confidence_high' => ['sometimes', 'numeric', 'between:0,1'],
            'confidence_low' => ['sometimes', 'numeric', 'between:0,1'],
            // Points off for doing it later: every so many hours a quest was
            // put off takes so many points off it (LedgerService).
            'late_deduction_enabled' => ['sometimes', 'boolean'],
            'late_deduction_every_hours' => ['sometimes', 'integer', 'between:1,12'],
            'late_deduction_points' => ['sometimes', 'integer', 'between:1,10'],
        ]);

        $rule = $child->rule();

        // Validate the rule as it will be after the change, not as it is now:
        // a partial PATCH can break a pairwise invariant even when each field
        // is individually valid.
        $merged = [
            'daily_cap_minutes' => $data['daily_cap_minutes'] ?? $rule->daily_cap_minutes,
            'weekly_cap_minutes' => $data['weekly_cap_minutes'] ?? $rule->weekly_cap_minutes,
            'confidence_high' => $data['confidence_high'] ?? $rule->confidence_high,
            'confidence_low' => $data['confidence_low'] ?? $rule->confidence_low,
        ];

        // The abstention band must exist. Collapsing or inverting it would
        // remove the parent from the loop entirely, which the design forbids.
        if ((float) $merged['confidence_low'] >= (float) $merged['confidence_high']) {
            throw ValidationException::withMessages([
                'confidence_low' => ['The lower threshold must sit below the upper one, so that uncertain submissions still reach you.'],
            ]);
        }

        // A weekly cap under the daily one makes the daily figure a lie.
        if ((int) $merged['weekly_cap_minutes'] < (int) $merged['daily_cap_minutes']) {
            throw ValidationException::withMessages([
                'weekly_cap_minutes' => ['The weekly limit cannot be lower than the daily limit.'],
            ]);
        }

        $rule->update($data);

        return response()->json(['rule' => $this->payload($rule->fresh())]);
    }

    private function authoriseOwnership(Request $request, Child $child): void
    {
        abort_unless($child->user_id === $request->user()->id, 404);
    }

    private function payload(AllocationRule $rule): array
    {
        return [
            'child_id' => $rule->child_id,
            'minutes_per_point' => $rule->minutes_per_point,
            'daily_cap_minutes' => $rule->daily_cap_minutes,
            'weekly_cap_minutes' => $rule->weekly_cap_minutes,
            'confidence_high' => $rule->confidence_high,
            'confidence_low' => $rule->confidence_low,
            'late_deduction_enabled' => $rule->late_deduction_enabled,
            'late_deduction_every_hours' => $rule->late_deduction_every_hours,
            'late_deduction_points' => $rule->late_deduction_points,
        ];
    }
}
