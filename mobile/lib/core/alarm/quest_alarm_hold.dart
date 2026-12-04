import 'dart:async';

import '../models/chore.dart';
import '../schedule/next_alarm.dart';
import 'quest_alarm_service.dart';

/// Keeps every other quest's alarm quiet while a child is doing a quest on
/// this phone, and rings what came due once they are done, so no alarm cuts
/// into a chore under way.
///
/// - While a quest is under way, an alarm due within [_lookAhead] is put
///   off to [_putOffBy] from now, again and again until the quest ends, and
///   syncs keep it like a snooze. It is put off a little at a time rather
///   than taken away, so a phone whose app is killed mid-quest still rings
///   it within minutes.
/// - One that rings anyway (a background sync armed it again) is put off the
///   same way the moment it starts: the gate asks [quiet] before opening its
///   ring screen.
/// - The quest's own alarm, coming due while the child is doing it, is
///   answered: quiet, and its next ring armed.
/// - When the quest ends (sent, saved, left, or the child signed out), each
///   alarm put off rings at its own time, or [_afterDone] from now when that
///   has passed. They ring a minute apart, earliest first, so two never ring
///   together.
class QuestAlarmHold {
  QuestAlarmHold({required this.alarms, required this.lookUp, DateTime Function()? now})
      : _now = now ?? DateTime.now;

  /// Read each time: the service is made again when the alarm sounds change.
  final QuestAlarmService Function() alarms;

  /// A quest on the schedules saved on this phone; null when it is on none.
  final Future<Assignment?> Function(int assignmentId) lookUp;
  final DateTime Function() _now;

  static const _lookAhead = Duration(seconds: 60);
  static const _putOffBy = Duration(minutes: 2);
  static const _checkEvery = Duration(seconds: 20);
  static const _afterDone = Duration(seconds: 5);
  static const _apart = Duration(minutes: 1);

  Assignment? _underway;
  Object? _session;
  Timer? _timer;

  /// Alarms put off, by quest id, with when each was due.
  final _held = <int, DateTime>{};

  /// One change at a time, so ringing what was held never races putting it
  /// off.
  Future<void> _last = Future.value();

  Future<void> _serial(Future<void> Function() step) =>
      _last = _last.then((_) => step()).then((_) {}, onError: (_) {});

  /// A quest's session opened: other alarms wait until it ends. Returns the
  /// handle to end it with.
  Object begin(Assignment assignment) {
    final session = Object();
    _session = session;
    _underway = assignment;
    _timer?.cancel();
    _timer = Timer.periodic(_checkEvery, (_) => unawaited(_serial(_putOffDue)));
    unawaited(_serial(_putOffDue));
    return session;
  }

  /// The session closed, however it ended. A session opened since has
  /// taken over, and ending this one leaves it alone.
  void end(Object session) {
    if (!identical(_session, session)) return;
    _session = null;
    _underway = null;
    _timer?.cancel();
    _timer = null;
    unawaited(_serial(_release));
  }

  /// An alarm started ringing: true when it was put off (or, the quest's
  /// own, answered) because a quest is under way, and no ring screen should
  /// open for it.
  Future<bool> quiet(int assignmentId) async {
    if (_underway == null) return false;
    var quieted = false;
    await _serial(() async => quieted = await _quiet(assignmentId));
    return quieted;
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _putOffDue() async {
    if (_underway == null) return;
    final backend = alarms().backend;
    final soon = _now().add(_lookAhead);
    for (final id in await backend.scheduledIds()) {
      if (_underway == null) return;
      final armed = await backend.armed(id);
      if (armed == null) continue;
      if (armed.at.isAfter(soon) && !await backend.isRinging(id)) continue;
      await _quiet(id);
    }
  }

  Future<bool> _quiet(int id) async {
    final underway = _underway;
    if (underway == null) return false;
    final service = alarms();
    final armed = await service.backend.armed(id);
    final now = _now();
    if (id == underway.id) {
      // The child is doing this one now: this ring is answered.
      await service.backend.remove(id);
      await service.arm(underway, after: (armed?.at ?? now).add(const Duration(minutes: 1)));
      return true;
    }
    final assignment = await lookUp(id);
    // Off every schedule: the gate quiets it as it does any such alarm.
    if (assignment == null || _underway == null) return false;
    _held.putIfAbsent(id, () => armed?.at ?? now);
    await service.putOff(assignment, now.add(_putOffBy));
    return true;
  }

  Future<void> _release() async {
    // A quest begun since: they wait for that one too.
    if (_underway != null || _held.isEmpty) return;
    final service = alarms();
    final held = _held.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
    _held.clear();
    var next = _now().add(_afterDone);
    for (final MapEntry(key: id, value: due) in held) {
      // Taken away meanwhile (the quest was removed or paused), or already
      // ringing: nothing to do.
      if (await service.backend.armed(id) == null || await service.backend.isRinging(id)) continue;
      final assignment = await lookUp(id);
      if (assignment == null) continue;
      if (isSameDay(_now(), assignment.sentOn)) {
        // Sent meanwhile, on this phone or another: no ring today.
        await service.doneToday(assignment);
        continue;
      }
      final at = due.isAfter(next) ? due : next;
      await service.putOff(assignment, at);
      next = at.add(_apart);
    }
  }
}
