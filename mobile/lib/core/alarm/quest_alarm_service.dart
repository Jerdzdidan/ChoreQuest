import '../models/chore.dart';
import '../schedule/next_alarm.dart';

/// One quest's alarm, as the phone arms it.
class QuestAlarm {
  const QuestAlarm({
    required this.assignmentId,
    required this.childId,
    required this.at,
    required this.choreName,
    this.sound,
    this.childName,
    this.snooze = false,
  });

  /// The alarm's id is the assignment's, so a quest has one alarm at a time.
  final int assignmentId;
  final int childId;
  final DateTime at;
  final String choreName;

  /// For the notification, on a phone that rings more than one child.
  final String? childName;

  /// The file it rings with: a copy of one of the phone's alarm sounds or of
  /// music added on it (AlarmSounds). Null rings the phone's own alarm sound.
  final String? sound;

  /// A ring put off with Snooze, which the next sync keeps.
  final bool snooze;
}

/// An alarm the plugin holds, ringing or waiting.
class ArmedAlarm {
  const ArmedAlarm({required this.at, required this.snooze});

  final DateTime at;
  final bool snooze;
}

/// What the alarm service asks of the alarm plugin, so the rules can be
/// checked without a phone.
abstract class AlarmBackend {
  Future<bool> set(QuestAlarm alarm);

  /// Takes the alarm away, ringing or not.
  Future<bool> remove(int assignmentId);

  Future<Set<int>> scheduledIds();

  /// When the quest's alarm is set for, ringing or not; null when it has none.
  Future<ArmedAlarm?> armed(int assignmentId);

  Future<bool> isRinging(int assignmentId);

  /// The ids ringing now, as they change.
  Stream<Set<int>> get ringing;
}

/// Arms, re-arms and stops quest alarms on a family phone (DV-4), for every
/// child who signed in on it.
///
/// Every quest's next ring is worked out by nextAlarm, on the phone's clock,
/// which is the household's clock when the phone reported its timezone
/// (TZ2). A daily quest is armed for its next weekday again whenever its
/// alarm is stopped, and every alarm is re-armed at each app start and sync.
///
/// A ringing alarm goes quiet only through [stop] and [snooze]: the live
/// session's first matching movement (or, with no model, Start and the
/// Before photo) (DV-6), the ring screen's Snooze and Stop for now, and the
/// safety net's timeout (DV-7), and [putOff] while a child is doing another
/// quest (QuestAlarmHold). [cancel] and [rearmAll] never touch an alarm that
/// is ringing, nor a snooze that has not rung yet (unless its quest was sent
/// that day). The other ways are [silenceOffSchedule], for an alarm whose
/// quest is gone, which has no session to stop it, and [doneToday], for one
/// whose quest was sent today.
class QuestAlarmService {
  QuestAlarmService(this.backend, {DateTime Function()? now, Future<String?> Function(String ringtoneKey)? soundFor})
      : _now = now ?? DateTime.now,
        _soundFor = soundFor ?? _phoneAlarm;

  final AlarmBackend backend;
  final DateTime Function() _now;

  /// The file a quest's ringtone key rings with on this phone (AlarmSounds),
  /// or null for the phone's own alarm sound.
  final Future<String?> Function(String ringtoneKey) _soundFor;

  static Future<String?> _phoneAlarm(String _) async => null;

  /// How long Snooze puts a ring off.
  static const snoozeFor = Duration(minutes: 10);

  /// Each child's name, by id, from the last schedules armed, for the
  /// notification.
  final _names = <int, String>{};

  Future<QuestAlarm> _alarm(Assignment assignment, DateTime at, {bool snooze = false}) async => QuestAlarm(
        assignmentId: assignment.id,
        childId: assignment.childId,
        childName: _names[assignment.childId],
        at: at,
        choreName: assignment.chore.name,
        sound: await _soundFor(assignment.ringtoneKey),
        snooze: snooze,
      );

  /// Arms the quest's next ring, or takes its alarm away when it has none.
  /// A snooze still to ring is kept, unless the quest was sent the day it
  /// would ring. No ring is armed for a day the quest was already sent.
  /// Returns when it will ring.
  Future<DateTime?> arm(Assignment assignment, {DateTime? after}) async {
    if (await backend.isRinging(assignment.id)) return null;
    final held = await backend.armed(assignment.id);
    if (held != null && held.snooze && held.at.isAfter(_now()) && !isSameDay(held.at, assignment.sentOn)) {
      return held.at;
    }
    final at = nextAlarm(assignment.schedule, after ?? _now(), active: assignment.isActive, sentOn: assignment.sentOn);
    if (at == null) {
      await cancel(assignment.id);
      return null;
    }
    await backend.set(await _alarm(assignment, at));
    return at;
  }

  /// Takes away a quest's alarm that has not started ringing.
  Future<void> cancel(int assignmentId) async {
    if (await backend.isRinging(assignmentId)) return;
    if ((await backend.scheduledIds()).contains(assignmentId)) await backend.remove(assignmentId);
  }

  /// The quest was sent today (its [Assignment.sentOn] says so): a ring
  /// still waiting for today goes, ringing or not, and its next day's is
  /// armed.
  Future<void> doneToday(Assignment assignment) async {
    await backend.remove(assignment.id);
    await arm(assignment);
  }

  /// Arms every quest on the schedules and takes away alarms for quests no
  /// longer on them, leaving a ringing one alone. [names] are the children's,
  /// by id.
  Future<void> rearmAll(List<Assignment> assignments, {Map<int, String> names = const {}}) async {
    _names.addAll(names);
    final wanted = {for (final a in assignments) a.id};
    for (final id in await backend.scheduledIds()) {
      if (!wanted.contains(id)) await cancel(id);
    }
    for (final assignment in assignments) {
      await arm(assignment);
    }
  }

  /// Silences a ringing alarm and arms the quest's next ring. See the class
  /// note for who may call this. Stop for now on the ring screen is this
  /// too: the quest waits on the list until it is done or rings again.
  Future<void> stop(Assignment assignment) async {
    await backend.remove(assignment.id);
    // After this minute, so today's ring is not armed again.
    await arm(assignment, after: _now().add(const Duration(minutes: 1)));
  }

  /// Snooze on the ring screen: quiet now, and the same alarm rings again
  /// in [snoozeFor]. Its next scheduled ring is armed once that one stops.
  Future<DateTime> snooze(Assignment assignment) async {
    final at = _now().add(snoozeFor);
    await putOff(assignment, at);
    return at;
  }

  /// Quiet now, ringing or not, and the same alarm rings at [at] instead,
  /// which syncs keep like a snooze: [snooze], and an alarm waiting for a
  /// quest under way to end (QuestAlarmHold).
  Future<void> putOff(Assignment assignment, DateTime at) async {
    await backend.remove(assignment.id);
    await backend.set(await _alarm(assignment, at, snooze: true));
  }

  /// Silences an alarm whose quest is not on [schedule]: the parent removed
  /// or paused it while it rang, so there is no quest to start and nothing
  /// else could stop it. Does nothing to a quest that is on it.
  Future<void> silenceOffSchedule(int assignmentId, List<Assignment> schedule) async {
    if (schedule.any((a) => a.id == assignmentId)) return;
    await backend.remove(assignmentId);
  }
}
