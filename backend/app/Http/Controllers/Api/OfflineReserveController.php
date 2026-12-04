<?php

namespace App\Http\Controllers\Api;

use App\Domain\AppLock\AppLockInput;
use App\Domain\AppLock\OfflineReserves;
use App\Http\Controllers\Controller;
use App\Models\Child;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Carbon;

/**
 * POST /screen-time/reserve, child only: settle this phone's offline
 * reserve for the child with what the phone reports, and set a new one
 * aside (OfflineReserves).
 *
 * The phone sends it whenever the child signs in on it or opens a locked
 * app there online. reserve_id is the reserve its report is about, absent
 * when it holds none; used_minutes and unlocks are all it has drawn and
 * opened from that reserve so far.
 *
 * 200 with "reserve": the minutes now on the phone, or null when none were
 * set aside (no minutes left, or App Lock is not on for this phone).
 */
class OfflineReserveController extends Controller
{
    public function __construct(private readonly OfflineReserves $reserves) {}

    public function store(Request $request): JsonResponse
    {
        $data = $request->validate([
            'device_key' => AppLockInput::deviceKey(),
            'reserve_id' => ['nullable', 'integer', 'min:1'],
            'used_minutes' => ['sometimes', 'integer', 'min:0', 'max:1440'],
            'unlocks' => ['sometimes', 'array', 'max:'.OfflineReserves::MAX_UNLOCKS],
            'unlocks.*.package' => AppLockInput::package(),
            // Milliseconds since 1970, from the phone's clock.
            'unlocks.*.at' => ['required', 'integer', 'min:0'],
        ]);

        /** @var Child $child */
        $child = $request->user();

        $unlocks = array_map(
            fn (array $unlock) => [
                'package' => $unlock['package'],
                'at' => Carbon::createFromTimestampMs($unlock['at']),
            ],
            $data['unlocks'] ?? [],
        );

        $result = $this->reserves->sync(
            $child,
            $data['device_key'],
            $data['reserve_id'] ?? null,
            (int) ($data['used_minutes'] ?? 0),
            $unlocks,
            Carbon::now(),
            $child->localNow(),
        );

        return response()->json([
            'reserve' => $result->reserve === null ? null : [
                'id' => $result->reserve->id,
                'minutes' => $result->reserve->minutes,
            ],
            'balance_minutes' => $result->balanceMinutes,
            'settled_used_minutes' => $result->settledUsed,
        ]);
    }
}
