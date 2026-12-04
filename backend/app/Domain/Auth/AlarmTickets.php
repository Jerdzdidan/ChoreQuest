<?php

namespace App\Domain\Auth;

use App\Models\Child;

/**
 * A phone's alarm ticket for one child: a token with the `schedule` ability
 * alone, which can only read that child's schedule, record the ring
 * screen's Snooze and Stop, and report an alarm that rang its longest
 * (routes/api.php). Every other child route still demands `child`, and
 * every parent route `parent` (rule 6).
 *
 * The phone keeps it with no one signed in, so a child's alarms ring and
 * show their face and name without a sign-in; starting the quest still
 * takes their PIN. One per child per phone: issuing again replaces it.
 * Removing the child removes it with their other tokens.
 *
 * Issued when the child signs in on the phone, and for every child of the
 * household when a grown-up signs in there.
 */
final class AlarmTickets
{
    public static function issue(Child $child, string $deviceKey): string
    {
        $name = 'alarm-schedule:'.$deviceKey;
        $child->tokens()->where('name', $name)->delete();

        return $child->createToken($name, ['schedule'])->plainTextToken;
    }
}
