import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/alarm/alarm_safety_net.dart';
import '../../core/alarm/alarm_ticket_api.dart';
import '../../core/alarm/quest_alarm_service.dart';
import '../../core/app_lock/app_lock_platform.dart';
import '../../core/models/chore.dart';
import '../../core/schedule/next_alarm.dart';
import '../../core/schedule/schedule_store.dart';
import '../../core/schedule/schedule_sync.dart';
import '../../core/session/session.dart';
import '../../core/session/session_controller.dart';
import '../auth/household_api.dart';
import '../child/live_camera_screen.dart';
import '../child/quest_session_providers.dart';
import 'alarm_ring_screen.dart';

/// A grown-up changed a quest on this phone: its alarms are armed again now,
/// rather than at the next return to the app, so a quest due in a minute
/// still rings.
void rearmAlarmsNow(WidgetRef ref) =>
    unawaited(ref.read(scheduleSyncProvider).sync().then((_) {}, onError: (_) {}));

/// Around every home screen, whoever is signed in, or no one: a family
/// phone rings the quests of every child of the household once a grown-up
/// has signed in on it, and of every child who signed in on it (DV-5). The
/// ring screen shows whose quest it is, so no one needs to be signed in.
///
/// - Opens the ring screen for each quest alarm that rings, over whatever is
///   on screen, and starts its longest-ring clock (DV-7), counted from the
///   alarm's own minute so a phone woken late does not ring longer. While a
///   child is doing a quest here, other alarms wait until they are done
///   (QuestAlarmHold).
/// - Answers it: Start the chore opens the session with no PIN, and the
///   phone goes to its home screen when it ends; Snooze and Stop for now
///   quiet it and record the delay for the late-point rule.
/// - Fetches every child's schedule and arms it at start and on each return
///   to the app (DV-3). A signed-in child's home does that for itself.
class AlarmGate extends ConsumerStatefulWidget {
  const AlarmGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AlarmGate> createState() => _AlarmGateState();
}

class _AlarmGateState extends ConsumerState<AlarmGate> with WidgetsBindingObserver {
  StreamSubscription<Set<int>>? _ringing;
  NavigatorState? _navigator;

  /// Ring screens open, by alarm id.
  final _rings = <int, Route<void>>{};

  /// Alarms answered with Start the chore, until the phone says they have
  /// stopped ringing: their ring screen must not open again meanwhile.
  final _answered = <int>{};
  final _looking = <int>{};
  final _timeouts = <int, Timer>{};

  QuestAlarmService get _alarms => ref.read(questAlarmServiceProvider);

  ChildSession? get _signedInChild => switch (ref.read(sessionProvider)) {
        AsyncData(value: final ChildSession session) => session,
        _ => null,
      };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _navigator = Navigator.of(context);
      _ringing = _alarms.backend.ringing.listen(_onRinging, onError: (_) {});
      _sync();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_ringing?.cancel());
    for (final timer in _timeouts.values) {
      timer.cancel();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
  }

  /// Whether this gate has asked for the household's alarm tickets. It is
  /// built again for each sign-in (app.dart keys the app by who is signed
  /// in), so a grown-up's sign-in asks once.
  bool _ticketsAsked = false;

  void _sync() {
    if (_signedInChild != null) return;
    unawaited(_syncNow());
  }

  /// With a grown-up signed in, tickets for every child of the household
  /// first, so their quests ring here with no child having signed in on
  /// this phone; then every schedule fetched and armed.
  Future<void> _syncNow() async {
    final grownUp = switch (ref.read(sessionProvider)) {
      AsyncData(value: ParentSession()) => true,
      _ => false,
    };
    final sync = ref.read(scheduleSyncProvider);
    if (grownUp && !_ticketsAsked) {
      _ticketsAsked = true;
      final tickets = ref.read(alarmTicketApiProvider);
      final client = ref.read(apiClientProvider);
      try {
        final deviceKey = await ref.read(appLockPlatformProvider).deviceKey();
        if (deviceKey != null) await tickets.fetchForHousehold(client, deviceKey);
      } catch (_) {
        // Offline: the tickets already kept are used, and the next
        // grown-up sign-in asks again.
      }
    }
    try {
      await sync.sync();
    } catch (_) {
      // The saved schedules stay armed; the next return to the app tries again.
    }
  }

  Future<void> _onRinging(Set<int> ids) async {
    for (final id in _timeouts.keys.toList()) {
      if (!ids.contains(id)) _timeouts.remove(id)?.cancel();
    }
    for (final id in {..._rings.keys, ..._answered}) {
      if (ids.contains(id)) continue;
      _closeRing(id);
      _answered.remove(id);
    }
    for (final id in ids) {
      // Marked before any wait, so a second update while this one looks the
      // quest up does not open the page twice.
      if (_rings.containsKey(id) || _answered.contains(id) || !_looking.add(id)) continue;
      try {
        // A child is doing another quest here: it rings once they are done.
        if (!await ref.read(questAlarmHoldProvider).quiet(id)) await _open(id);
      } catch (_) {
        // Looked up again at the next change, or on return to the app.
      } finally {
        _looking.remove(id);
      }
      if (!mounted) return;
    }
  }

  Future<void> _open(int id) async {
    final sync = ref.read(scheduleSyncProvider);
    var saved = await sync.saved();
    var found = ScheduleSync.find(saved, id);
    if (found == null) {
      // An alarm can ring before the first sync has finished.
      saved = await sync.sync();
      found = ScheduleSync.find(saved, id);
    }
    if (!mounted) return;
    if (found == null) {
      await _quietOffSchedule(id, saved);
      return;
    }
    final (snapshot, assignment) = found;
    if (isSameDay(DateTime.now(), assignment.sentOn)) {
      // Already sent today: armed before this phone knew.
      await _alarms.doneToday(assignment);
      return;
    }
    final since = await _ringStart(id);
    final child = await _childFor(snapshot, assignment.childId);
    if (!mounted || !await _alarms.backend.isRinging(id)) return;
    _armTimeout(assignment, since);
    final route = MaterialPageRoute<void>(
      builder: (_) => AlarmRingScreen(
        assignment: assignment,
        child: child,
        ringingSince: since,
        onStart: () => _start(id, assignment),
        onSnooze: () => _putOff(id, assignment, QuestDelay.snoozed),
        onStop: () => _putOff(id, assignment, QuestDelay.stopped),
      ),
    );
    _rings[id] = route;
    unawaited(_navigator!.push(route));
  }

  /// When the ringing alarm was set for: a snooze's own minute, not the
  /// quest's.
  Future<DateTime> _ringStart(int id) async {
    final at = (await _alarms.backend.armed(id))?.at;
    final now = DateTime.now();
    return at != null && at.isBefore(now) ? at : now;
  }

  /// The face and name to show: the server's from the schedule, the ones
  /// kept with the child's ticket, or the signed-in child's.
  Future<RosterChild> _childFor(ScheduleSnapshot snapshot, int childId) async {
    if (snapshot.child case final child? when child.id == childId) {
      return RosterChild(id: child.id, name: child.name, avatar: child.avatar);
    }
    final ticket = (await ref.read(sessionStoreProvider).readAlarmTickets())?[childId];
    if (ticket != null) return RosterChild(id: childId, name: ticket.name, avatar: ticket.avatar);
    final me = _signedInChild;
    if (me != null && me.id == childId) return RosterChild(id: childId, name: me.name, avatar: me.avatar);
    return RosterChild(id: childId, name: '', avatar: '');
  }

  /// Start the chore: the alarm goes quiet at once, and the ring screen
  /// gives way to the quest session, with no PIN (QA, 16 December 2026): the
  /// phone's own lock screen already stood in the way, and a second PIN for
  /// the chore was one too many. The quest is sent with the signed-in
  /// child's token, or else the phone's alarm ticket for the child, which
  /// the server lets send a quest session; a parent always decides one sent
  /// on a ticket. Finished or left, the phone goes to its home screen, never
  /// into the app (leaveQuestFromAlarm).
  Future<String?> _start(int id, Assignment assignment) async {
    final ring = _rings[id];
    if (ring == null || !ring.isActive) return null;
    final me = _signedInChild;
    final token = me != null && me.id == assignment.childId
        ? me.token
        : await ref.read(alarmTicketApiProvider).tokenFor(assignment.childId);
    if (!mounted) return null;
    // Nothing can be sent from here: it rings on, for Snooze or Stop.
    if (token == null) return 'Ask a grown-up to sign in on this phone first.';

    // Answered: quiet now, its next ring armed, and no longest-ring report.
    _rings.remove(id);
    _answered.add(id);
    _timeouts.remove(id)?.cancel();
    await _alarms.stop(assignment);
    if (!mounted || !ring.isActive) return null;

    _navigator!.replace(
      oldRoute: ring,
      newRoute: MaterialPageRoute<void>(
        builder: (_) => QuestSessionScreen(assignment: assignment, alarmToken: token),
      ),
    );
    return null;
  }

  /// Snooze or Stop for now: quiet, and the delay recorded for the
  /// late-point rule, with the phone's ticket for the child.
  Future<void> _putOff(int id, Assignment assignment, QuestDelay kind) async {
    if (kind == QuestDelay.snoozed) {
      await _alarms.snooze(assignment);
    } else {
      await _alarms.stop(assignment);
    }
    unawaited(ref.read(alarmTicketApiProvider).recordDelay(assignment.childId, id, kind));
    _timeouts.remove(id)?.cancel();
    _closeRing(id);
  }

  void _closeRing(int id) {
    final route = _rings.remove(id);
    if (route == null || !route.isActive) return;
    if (route.isCurrent) {
      _navigator?.pop();
    } else {
      _navigator?.removeRoute(route);
    }
  }

  /// An alarm for a quest on no schedule here: the parent removed or paused
  /// it while it rang, so there is no quest to start and no session to stop
  /// it. It goes quiet. With no saved schedule at all to tell by, the
  /// longest ring still bounds it.
  Future<void> _quietOffSchedule(int id, List<ScheduleSnapshot>? saved) async {
    if (saved != null && saved.isNotEmpty) {
      await _alarms.silenceOffSchedule(id, [for (final snapshot in saved) ...snapshot.assignments]);
      return;
    }
    final maxMinutes = ref.read(modelConfigProvider).value?.maxRingMinutes ?? 10;
    _timeouts[id]?.cancel();
    _timeouts[id] = Timer(Duration(minutes: maxMinutes), () {
      _timeouts.remove(id);
      unawaited(_alarms.silenceOffSchedule(id, const []));
    });
  }

  void _armTimeout(Assignment assignment, DateTime since) {
    _timeouts[assignment.id]?.cancel();
    final maxMinutes = ref.read(modelConfigProvider).value?.maxRingMinutes ?? 10;
    final left = AlarmSafetyNet.remaining(since, maxMinutes, DateTime.now());
    final net = ref.read(alarmSafetyNetProvider);
    _timeouts[assignment.id] = Timer(left, () {
      _timeouts.remove(assignment.id);
      unawaited(net.timedOut(assignment));
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
