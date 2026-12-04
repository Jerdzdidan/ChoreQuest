<?php

namespace App\Domain\Chores;

use Carbon\CarbonImmutable;

/**
 * Whether two quest alarms would ring at the same moment.
 *
 * A family phone rings every child's quests, and the ring screen shows one
 * child and one quest at a time, so two alarms at the same hour and minute
 * on a day they share cannot both be answered. Pure: no database, no clock.
 * The caller passes each schedule in, and today's date for one-time quests.
 *
 * "The same time" is the same hour and minute. Alarms a minute apart do not
 * clash. A one-time quest whose day has passed clashes with nothing.
 */
final class AlarmClash
{
    private const WEEKDAYS = [1 => 'Mondays', 'Tuesdays', 'Wednesdays', 'Thursdays', 'Fridays', 'Saturdays', 'Sundays'];

    /**
     * The days both quests ring, said for a parent ("on Mondays and
     * Fridays", "every day", "on Fri 12 Dec"), or null when they share none.
     *
     * @param  array{recurrence: string, scheduled_date: ?string, days_of_week: ?array<int>}  $a
     * @param  array{recurrence: string, scheduled_date: ?string, days_of_week: ?array<int>}  $b
     */
    public static function sharedDays(array $a, array $b, string $today): ?string
    {
        foreach ([$a, $b] as $quest) {
            if ($quest['recurrence'] === 'once' && ($quest['scheduled_date'] ?? '') < $today) {
                return null;
            }
        }

        $aOnce = $a['recurrence'] === 'once';
        $bOnce = $b['recurrence'] === 'once';

        if ($aOnce && $bOnce) {
            return $a['scheduled_date'] === $b['scheduled_date'] ? self::onDate($a['scheduled_date']) : null;
        }

        if ($aOnce || $bOnce) {
            [$once, $daily] = $aOnce ? [$a, $b] : [$b, $a];
            $weekday = CarbonImmutable::parse($once['scheduled_date'])->isoWeekday();

            return in_array($weekday, self::days($daily), true) ? self::onDate($once['scheduled_date']) : null;
        }

        $shared = array_values(array_intersect(self::days($a), self::days($b)));
        if ($shared === []) {
            return null;
        }
        if (count($shared) === 7) {
            return 'every day';
        }

        $names = array_map(fn (int $d) => self::WEEKDAYS[$d], $shared);
        $last = array_pop($names);

        return 'on '.($names === [] ? $last : implode(', ', $names).' and '.$last);
    }

    /**
     * @param  array{days_of_week: ?array<int>}  $quest
     * @return list<int>
     */
    private static function days(array $quest): array
    {
        $days = $quest['days_of_week'] ?? null;

        return $days === null ? [1, 2, 3, 4, 5, 6, 7] : array_map('intval', $days);
    }

    private static function onDate(string $date): string
    {
        return 'on '.CarbonImmutable::parse($date)->format('D j M');
    }
}
