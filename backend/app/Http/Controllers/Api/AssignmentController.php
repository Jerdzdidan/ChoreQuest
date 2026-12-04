<?php

namespace App\Http\Controllers\Api;

use App\Domain\Chores\AlarmClash;
use App\Http\Controllers\Controller;
use App\Models\Assignment;
use App\Models\Child;
use App\Models\ChoreTemplate;
use App\Models\User;
use Carbon\Carbon;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Validation\Rule;
use Illuminate\Validation\ValidationException;

class AssignmentController extends Controller
{
    public function index(Request $request): JsonResponse
    {
        $request->validate(['child_id' => ['required', 'integer']]);

        $child = $request->user()->children()->find($request->integer('child_id'));
        abort_unless($child, 404);

        $assignments = $child->assignments()->with('template')->orderBy('due_time')->get();

        return response()->json([
            'assignments' => $assignments->map(fn (Assignment $a) => $this->payload($a))->all(),
        ]);
    }

    public function store(Request $request): JsonResponse
    {
        $data = $request->validate([
            'child_id' => ['required', 'integer'],
            'chore_template_id' => ['required', 'integer', 'exists:chore_templates,id'],
            'points' => ['sometimes', 'integer', 'min:1', 'max:100'],
            'due_time' => ['nullable', 'date_format:H:i'],
            'recurrence' => ['sometimes', 'in:daily,once'],
            'scheduled_date' => ['nullable', 'date'],
            'location' => ['sometimes', 'string', Rule::in(Assignment::LOCATIONS)],
            ...$this->scheduleRules(),
        ]);

        $child = $request->user()->children()->find($data['child_id']);
        abort_unless($child, 404);

        $template = ChoreTemplate::visibleTo($request->user())->find($data['chore_template_id']);

        // Another parent's custom chore is as good as absent. A retired chore
        // keeps the assignments it already has but takes no new ones.
        if (! $template || $template->isRetired()) {
            throw ValidationException::withMessages([
                'chore_template_id' => [$template
                    ? sprintf('"%s" is no longer in the catalogue.', $template->name)
                    : 'That chore is not in your catalogue.'],
            ]);
        }

        // A chore outside the child's age band is refused rather than silently
        // accepted. The age grading is a safety claim in Chapter 1, not a hint.
        if (! $template->suitsAge($child->age())) {
            throw ValidationException::withMessages([
                'chore_template_id' => [sprintf(
                    '"%s" is meant for ages %d to %d, and %s is %d.',
                    $template->name, $template->min_age, $template->max_age, $child->name, $child->age()
                )],
            ]);
        }

        $schedule = $this->schedule($data);
        $this->refuseClash($request->user(), $child, $schedule + ['is_active' => true], null);

        $assignment = $child->assignments()->create([
            'chore_template_id' => $template->id,
            // Points are copied from the template, then owned by the parent.
            'points' => $data['points'] ?? $template->default_points,
            // Where in the home it happens, chosen by the parent. Without one,
            // the quest is grouped under "other" on the child's map.
            'location' => $data['location'] ?? 'other',
            ...$schedule,
        ]);

        return response()->json(['assignment' => $this->payload($assignment->load('template'))], 201);
    }

    public function update(Request $request, Assignment $assignment): JsonResponse
    {
        $this->authoriseOwnership($request, $assignment);

        $data = $request->validate([
            'points' => ['sometimes', 'integer', 'min:1', 'max:100'],
            'due_time' => ['nullable', 'date_format:H:i'],
            'is_active' => ['sometimes', 'boolean'],
            'location' => ['sometimes', 'string', Rule::in(Assignment::LOCATIONS)],
            'recurrence' => ['sometimes', 'in:daily,once'],
            'scheduled_date' => ['nullable', 'date'],
            ...$this->scheduleRules(),
        ]);

        // The schedule can be changed after the quest is set (PS-7): what is
        // sent replaces what was there, the rest is kept, and the whole is
        // checked as if it were new.
        $schedule = array_intersect_key($data, array_flip([
            'due_time', 'recurrence', 'scheduled_date', 'days_of_week',
            'ringtone_key', 'camera_source', 'alarm_enabled',
        ]));
        $rest = array_diff_key($data, $schedule);

        if ($schedule !== []) {
            $rest += $this->schedule($schedule + [
                'due_time' => $assignment->due_time === null ? null : substr($assignment->due_time, 0, 5),
                'recurrence' => $assignment->recurrence,
                'scheduled_date' => $assignment->scheduled_date?->toDateString(),
                'days_of_week' => $assignment->days_of_week,
                'ringtone_key' => $assignment->ringtone_key,
                'alarm_enabled' => $assignment->alarm_enabled,
            ]);
        }

        // Only a change to when it rings, or turning it back on, is checked,
        // so a clash saved before the check existed does not block an edit
        // to the points.
        if ($schedule !== [] || ($rest['is_active'] ?? false)) {
            $this->refuseClash($request->user(), $assignment->child, $rest + [
                'due_time' => $assignment->due_time === null ? null : substr($assignment->due_time, 0, 5),
                'recurrence' => $assignment->recurrence,
                'scheduled_date' => $assignment->scheduled_date?->toDateString(),
                'days_of_week' => $assignment->days_of_week,
                'alarm_enabled' => $assignment->alarm_enabled,
                'is_active' => $assignment->is_active,
            ], $assignment->id);
        }

        $assignment->update($rest);

        return response()->json(['assignment' => $this->payload($assignment->fresh()->load('template'))]);
    }

    public function destroy(Request $request, Assignment $assignment): JsonResponse
    {
        $this->authoriseOwnership($request, $assignment);
        $assignment->delete();

        return response()->json(['message' => 'Assignment removed.']);
    }

    /**
     * The child-facing list. Reached with a `child` ability token, so it can
     * only ever return the caller's own chores.
     */
    public function today(Request $request): JsonResponse
    {
        $child = $request->user();
        // Today where the household lives, not on the server's UTC clock.
        $now = $child->localNow();

        $assignments = $child->assignments()
            ->dueOn($now)
            ->with('template')
            ->orderByRaw('due_time IS NULL, due_time')
            ->get();

        return response()->json([
            'date' => $now->toDateString(),
            'chores' => $assignments->map(fn (Assignment $a) => $this->payload($a))->all(),
        ]);
    }

    /**
     * The schedule fields a parent may send (PS-7).
     *
     * @return array<string, list<mixed>>
     */
    private function scheduleRules(): array
    {
        return [
            // ISO weekdays, 1 Monday to 7 Sunday. At least one when given.
            'days_of_week' => ['nullable', 'array', 'min:1', 'max:7'],
            'days_of_week.*' => ['integer', 'between:1,7', 'distinct'],
            // default (the ringing phone's own alarm sound), sound:<title>
            // (one of the phone's alarm sounds), music:<file name> (music
            // added on a phone), or a key from before, which rings the
            // default. Its shape is all the server can check: the sound
            // itself is on the phone.
            'ringtone_key' => ['sometimes', 'string', 'max:120', 'regex:/^(default|(sound|music):[^\x00-\x1F]{1,110}|[a-z0-9_]{1,30})$/u'],
            // The phone's back camera only (CAM-1). An older phone that still
            // sends phone and no camera is fine.
            'camera_source' => ['sometimes', 'string', Rule::in(Assignment::CAMERA_SOURCES)],
            'camera_device_id' => ['prohibited'],
            'alarm_enabled' => ['sometimes', 'boolean'],
        ];
    }

    /**
     * The stored schedule for what was sent, with the rules that hold across
     * fields: a one-time quest needs its date and has no weekdays; a daily
     * quest has no date. Every quest uses the phone's back camera (CAM-1).
     *
     * @param  array<string, mixed>  $data
     * @return array<string, mixed>
     */
    private function schedule(array $data): array
    {
        $recurrence = $data['recurrence'] ?? 'daily';

        if ($recurrence === 'once' && empty($data['scheduled_date'])) {
            throw ValidationException::withMessages([
                'scheduled_date' => ['A one-off chore needs the date it is due.'],
            ]);
        }

        $days = $data['days_of_week'] ?? null;
        if ($days !== null) {
            $days = array_values(array_unique(array_map('intval', $days)));
            sort($days);
        }

        return [
            'due_time' => $data['due_time'] ?? null,
            'recurrence' => $recurrence,
            'scheduled_date' => $recurrence === 'once' ? $data['scheduled_date'] : null,
            'days_of_week' => $recurrence === 'daily' ? $days : null,
            'ringtone_key' => $data['ringtone_key'] ?? Assignment::DEFAULT_RINGTONE,
            'camera_source' => Assignment::CAMERA_PHONE,
            'camera_device_id' => null,
            'alarm_enabled' => $data['alarm_enabled'] ?? true,
        ];
    }

    /**
     * Refuses a quest whose alarm would ring at the same hour and minute, on
     * a day they share, as another quest's in the household, whichever child
     * it is for: the family phone rings them all, one at a time
     * (AlarmClash). Quests that are paused, have no alarm or no time are
     * never in the way.
     *
     * @param  array<string, mixed>  $quest  the quest as it would be saved
     */
    private function refuseClash(User $parent, Child $child, array $quest, ?int $ignoreId): void
    {
        $time = $quest['due_time'] ?? null;
        if ($time === null || ! ($quest['alarm_enabled'] ?? true) || ! ($quest['is_active'] ?? true)) {
            return;
        }
        $time = substr($time, 0, 5);
        $today = $child->localNow()->toDateString();

        $others = Assignment::whereIn('child_id', $parent->children()->pluck('id'))
            ->where('is_active', true)
            ->where('alarm_enabled', true)
            ->whereNotNull('due_time')
            ->when($ignoreId, fn ($q) => $q->whereKeyNot($ignoreId))
            ->with(['child', 'template'])
            ->get();

        foreach ($others as $other) {
            if (substr($other->due_time, 0, 5) !== $time) {
                continue;
            }
            $days = AlarmClash::sharedDays($quest, [
                'recurrence' => $other->recurrence,
                'scheduled_date' => $other->scheduled_date?->toDateString(),
                'days_of_week' => $other->days_of_week,
            ], $today);

            if ($days !== null) {
                throw ValidationException::withMessages([
                    'due_time' => [sprintf(
                        "%s's \"%s\" already rings at %s %s. Two alarms can't ring at the same time, so pick another time.",
                        $other->child->name,
                        $other->template->name,
                        Carbon::createFromFormat('H:i', $time)->format('g:i A'),
                        $days,
                    )],
                ]);
            }
        }
    }

    private function authoriseOwnership(Request $request, Assignment $assignment): void
    {
        abort_unless(
            $assignment->child()->where('user_id', $request->user()->id)->exists(),
            404
        );
    }

    private function payload(Assignment $a): array
    {
        return self::payloadFor($a);
    }

    public static function payloadFor(Assignment $a): array
    {
        return [
            'id' => $a->id,
            'child_id' => $a->child_id,
            'points' => $a->points,
            'due_time' => $a->due_time,
            'recurrence' => $a->recurrence,
            'scheduled_date' => $a->scheduled_date?->toDateString(),
            // PS-7: null means every day.
            'days_of_week' => $a->days_of_week,
            'ringtone_key' => $a->ringtone_key,
            'camera_source' => $a->camera_source,
            'camera_device_id' => $a->camera_device_id,
            'alarm_enabled' => $a->alarm_enabled,
            'is_active' => $a->is_active,
            'location' => $a->location,
            'chore' => ChoreTemplateController::payloadFor($a->template),
        ];
    }
}
