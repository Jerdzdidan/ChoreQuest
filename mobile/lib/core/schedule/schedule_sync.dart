import '../alarm/quest_alarm_service.dart';
import '../api/api_exception.dart';
import '../models/chore.dart';
import 'schedule_store.dart';

/// One child's schedule on this phone: how it is fetched, where it is
/// saved, and what happens when the server no longer takes this phone's
/// ticket for them.
class ScheduleSource {
  const ScheduleSource({required this.childId, required this.fetch, required this.store, this.refused});

  final int childId;

  /// GET /my/schedule, with the phone's alarm ticket for the child.
  final Future<Map<String, dynamic>> Function() fetch;
  final ScheduleStore store;

  /// The ticket was refused: the child was removed from the household.
  final Future<void> Function()? refused;
}

/// Keeps the alarms on a family phone in step with the schedules the parent
/// sets (DV-3), for every child who has signed in on it: fetches them when
/// the app opens or comes back, and from a background task about every 15
/// minutes, saves each (DV-2), arms what is new and changed, and takes away
/// what was removed.
///
/// Offline, the saved copies are armed again, so a killed app or a day
/// without a connection leaves every alarm in place.
class ScheduleSync {
  ScheduleSync({
    required this.sources,
    required this.alarms,
    this.prepare,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Null when the phone cannot tell whose schedules it keeps; its alarms are
  /// then left as they are.
  final Future<List<ScheduleSource>?> Function() sources;
  final QuestAlarmService alarms;

  /// Readies what the quests need before they are armed: with the app open,
  /// the copies of the phone's alarm sounds they ring with (AlarmSounds).
  final Future<void> Function(List<Assignment> assignments)? prepare;
  final DateTime Function() _now;

  Future<void> _last = Future.value();

  /// Every child's schedule now armed, from the server or, offline, the
  /// saved copy. One sync at a time: one asked for while another runs
  /// starts after it, so two never arm and take away alarms at once.
  Future<List<ScheduleSnapshot>> sync() {
    final run = _last.then((_) => _syncNow());
    _last = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<List<ScheduleSnapshot>> _syncNow() async {
    final all = await sources();
    if (all == null) return const [];
    final snapshots = <ScheduleSnapshot>[];
    for (final source in all) {
      try {
        await source.store.save(await source.fetch(), _now());
      } on ApiUnauthorised {
        await source.refused?.call();
        continue;
      } catch (_) {
        // No connection, or the server was unhappy: arm what was saved.
      }
      final snapshot = await source.store.load();
      if (snapshot != null) snapshots.add(snapshot);
    }
    final assignments = [for (final snapshot in snapshots) ...snapshot.assignments];
    await prepare?.call(assignments);
    await alarms.rearmAll(
      assignments,
      names: {
        for (final snapshot in snapshots)
          if (snapshot.child case final child?) child.id: child.name,
      },
    );
    return snapshots;
  }

  /// The schedules saved on this phone, without fetching; null when the
  /// phone cannot tell whose it keeps.
  Future<List<ScheduleSnapshot>?> saved() async {
    final all = await sources();
    if (all == null) return null;
    return [
      for (final source in all) ?await source.store.load(),
    ];
  }

  /// A quest and the schedule it is on, looked up in what is saved.
  static (ScheduleSnapshot, Assignment)? find(List<ScheduleSnapshot>? saved, int assignmentId) {
    for (final snapshot in saved ?? const <ScheduleSnapshot>[]) {
      for (final assignment in snapshot.assignments) {
        if (assignment.id == assignmentId) return (snapshot, assignment);
      }
    }
    return null;
  }
}
