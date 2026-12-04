<?php

namespace App\Domain\AppLock;

use App\Models\OfflineReserve;

/**
 * What came of settling and setting aside an offline reserve.
 */
final class ReserveResult
{
    public function __construct(
        /** The reserve now on the phone, or null when none was set aside. */
        public readonly ?OfflineReserve $reserve,
        /** The child's balance afterwards, the reserve not in it. */
        public readonly int $balanceMinutes,
        /** Minutes the settled reserve used, or null when none was open. */
        public readonly ?int $settledUsed,
    ) {}
}
