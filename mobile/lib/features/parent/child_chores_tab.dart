import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/models/child_chores.dart';
import '../../core/models/child_profile.dart';
import '../../core/models/chore.dart';
import '../../core/models/submission.dart';
import '../../shared/async_view.dart';
import '../../shared/chore_icons.dart';
import '../../shared/format.dart';
import '../../shared/schedule_text.dart';
import '../../shared/submission_photo.dart';
import '../../shared/verification_tag.dart';
import '../alarm/alarm_gate.dart';
import 'assign_chore_sheet.dart';
import 'catalogue_picker_screen.dart';
import 'parent_providers.dart';
import 'review_labels.dart';
import 'submission_review_screen.dart';

/// A child's chores in plain parts (QA, 18 December 2026): what they
/// finished in the last 7 days, each opening its Before and After as a
/// notification does; what they missed today; and the chores still given,
/// daily and one time, each with Edit, Pause and Delete.
class ChildChoresTab extends ConsumerWidget {
  const ChildChoresTab({super.key, required this.child});

  final ChildProfile child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chores = ref.watch(childChoresProvider(child.id));
    final rule = ref.watch(ruleProvider(child.id));
    final minutesPerPoint =
        rule.hasValue ? rule.requireValue.minutesPerPoint : null;

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'assign-chore-${child.id}',
        onPressed: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => CataloguePickerScreen(child: child),
            ),
          );
          if (context.mounted) ref.invalidate(childChoresProvider(child.id));
        },
        icon: const Icon(Icons.add_task),
        label: const Text('Assign chore'),
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(childChoresProvider(child.id).future),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            AsyncView<ChildChores>(
              value: chores,
              onRetry: () => ref.invalidate(childChoresProvider(child.id)),
              builder: (context, data) {
                final today = DateUtils.dateOnly(data.today);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Heading(
                      icon: Icons.task_alt_rounded,
                      title: 'Finished this week',
                      count: data.finished.length,
                      hint: 'The last 7 days. Tap one to see its Before and After.',
                    ),
                    if (data.finished.isEmpty)
                      _Empty('${child.name} has not finished a chore in the last 7 days.')
                    else
                      for (final submission in data.finished)
                        _FinishedTile(child: child, submission: submission),
                    _Heading(
                      icon: Icons.event_busy_rounded,
                      title: 'Missed today',
                      count: data.missed.length,
                      hint: 'Due today, its time has passed, and nothing was sent.',
                    ),
                    if (data.missed.isEmpty)
                      const _Empty('Nothing missed today.')
                    else
                      for (final assignment in data.missed)
                        _MissedTile(assignment: assignment),
                    _Heading(
                      icon: Icons.checklist_rounded,
                      title: 'Active chores',
                      count: data.daily.length + data.oneTime.length,
                      hint: 'Edit, pause or delete any of them.',
                    ),
                    if (data.daily.isEmpty && data.oneTime.isEmpty)
                      _Empty('${child.name} has no chores yet. Tap "Assign chore" to choose some.')
                    else ...[
                      const _SubHeading('Daily'),
                      if (data.daily.isEmpty)
                        const _Empty('No daily chores.')
                      else
                        for (final assignment in data.daily)
                          _ActiveTile(
                            child: child,
                            assignment: assignment,
                            minutesPerPoint: minutesPerPoint,
                            today: today,
                          ),
                      const _SubHeading('One time'),
                      if (data.oneTime.isEmpty)
                        const _Empty('No one-time chores waiting.')
                      else
                        for (final assignment in data.oneTime)
                          _ActiveTile(
                            child: child,
                            assignment: assignment,
                            minutesPerPoint: minutesPerPoint,
                            today: today,
                          ),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({
    required this.icon,
    required this.title,
    required this.count,
    required this.hint,
  });

  final IconData icon;
  final String title;
  final int count;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Row(
              children: [
                Icon(icon, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$title ($count)',
                    style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Text(hint, style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class _SubHeading extends StatelessWidget {
  const _SubHeading(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 6),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        message,
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}

/// A chore the child sent in the last 7 days: its After photo, when, and
/// where it stands. Tapping opens it as a notification does, Before and
/// After side by side, with the parent's answer.
class _FinishedTile extends ConsumerWidget {
  const _FinishedTile({required this.child, required this.submission});

  final ChildProfile child;
  final Submission submission;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final s = submission;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => SubmissionReviewScreen(submission: s)),
          );
          // An answer there changes where it stands here.
          if (context.mounted) ref.invalidate(childChoresProvider(child.id));
        },
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox.square(
                  dimension: 64,
                  child: SubmissionPhoto(url: s.photoUrl, decodeWidth: 192),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.choreName ?? 'Chore',
                      style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      sentLabel(context, s.submittedAt),
                      style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 6),
                    DecisionChip(submission: s),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// A chore due today whose time has passed with nothing sent.
class _MissedTile extends StatelessWidget {
  const _MissedTile({required this.assignment});

  final Assignment assignment;

  @override
  Widget build(BuildContext context) {
    final chore = assignment.chore;
    final due = assignment.dueTime;
    final localizations = MaterialLocalizations.of(context);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        leading: ChoreIcon(icon: chore.icon, category: chore.category, size: 44),
        title: Text(chore.name),
        subtitle: Text(
          due == null ? 'Not done today' : 'Was due at ${alarmText(due, localizations)}',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    );
  }
}

/// A chore still given, daily or one time: what it is and when, with
/// Edit, Pause or Turn on, and Delete.
class _ActiveTile extends ConsumerWidget {
  const _ActiveTile({
    required this.child,
    required this.assignment,
    required this.minutesPerPoint,
    required this.today,
  });

  final ChildProfile child;
  final Assignment assignment;
  final int? minutesPerPoint;

  /// The household's date, to tell a one-time chore whose day has passed.
  final DateTime today;

  void _changed(WidgetRef ref) {
    ref.invalidate(childChoresProvider(child.id));
    ref.invalidate(assignmentsProvider(child.id));
    rearmAlarmsNow(ref);
  }

  void _say(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => AssignChoreSheet(
        child: child,
        template: assignment.chore,
        existing: assignment,
      ),
    );
    if (context.mounted) ref.invalidate(childChoresProvider(child.id));
  }

  Future<void> _setActive(BuildContext context, WidgetRef ref, bool active) async {
    try {
      await ref.read(parentApiProvider).updateAssignment(assignment.id, isActive: active);
      _changed(ref);
    } on ApiException catch (e) {
      if (context.mounted) _say(context, e.message);
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final name = assignment.chore.name;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete $name?'),
        content: Text(
          'It comes off ${child.name}\'s chores and its alarm stops. Its '
          'finished quests and their photos are deleted too; screen time '
          'already earned stays. To stop it for a while without losing '
          'anything, use Pause instead.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    try {
      await ref.read(parentApiProvider).removeAssignment(assignment.id);
      _changed(ref);
      if (context.mounted) _say(context, '$name deleted.');
    } on ApiException catch (e) {
      if (context.mounted) _say(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chore = assignment.chore;
    final localizations = MaterialLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final perPoint = minutesPerPoint;
    final date = assignment.scheduledDate;
    final dayPassed = assignment.recurrence == Recurrence.once &&
        date != null &&
        DateUtils.dateOnly(date).isBefore(today);

    final details = [
      perPoint == null
          ? pointsLabel(assignment.points)
          : '${pointsLabel(assignment.points)} '
              '(${formatMinutes(assignment.points * perPoint)})',
      if (assignment.location != QuestLocation.other) assignment.location.label,
    ].join(' · ');

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            leading: Opacity(
              opacity: assignment.isActive ? 1 : 0.4,
              child: ChoreIcon(icon: chore.icon, category: chore.category, size: 44),
            ),
            title: Text(chore.name),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // PS-9: the schedule in one line, read from what is saved, so
                // it follows an edit as soon as the list reloads.
                Text(scheduleLine(assignment.schedule, localizations)),
                Text(details),
                const SizedBox(height: 4),
                VerificationTag(chore.verificationMode),
                if (!assignment.isActive)
                  Text('Paused', style: TextStyle(color: scheme.tertiary)),
                if (dayPassed)
                  Text(
                    'Its day has passed. Edit it to give it a new day, or delete it.',
                    style: TextStyle(color: scheme.error),
                  ),
              ],
            ),
            onTap: () => _edit(context, ref),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
            child: OverflowBar(
              alignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: () => _edit(context, ref),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit'),
                ),
                TextButton.icon(
                  onPressed: () => _setActive(context, ref, !assignment.isActive),
                  icon: Icon(assignment.isActive ? Icons.pause_circle_outline : Icons.play_circle_outline),
                  label: Text(assignment.isActive ? 'Pause' : 'Turn on'),
                ),
                TextButton.icon(
                  onPressed: () => _delete(context, ref),
                  style: TextButton.styleFrom(foregroundColor: scheme.error),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
