import '../models/chore.dart';
import 'quest_alarm_service.dart';

/// The one place, beside the live session and the ring screen's Snooze and
/// Stop for now, that may silence a ringing alarm (DV-7): if no one answers
/// it, an alarm nothing stopped would leave the phone ringing.
///
/// After the longest ring (the model config's max_ring_minutes) it stops
/// by itself; the quest counts as missed, with no points taken off, and the
/// parent is told.
class AlarmSafetyNet {
  AlarmSafetyNet({required this.alarms, required this.report});

  final QuestAlarmService alarms;

  /// POST /my/alarm-events for the quest's child: timed_out.
  final Future<void> Function(String kind, Assignment assignment) report;

  /// How long an alarm that started at [ringingSince] has left before it
  /// stops by itself, never below nothing.
  static Duration remaining(DateTime ringingSince, int maxRingMinutes, DateTime now) {
    final left = ringingSince.add(Duration(minutes: maxRingMinutes)).difference(now);
    return left.isNegative ? Duration.zero : left;
  }

  /// The alarm rang its longest: quiet, missed, and the parent told.
  Future<void> timedOut(Assignment assignment) async {
    await alarms.stop(assignment);
    try {
      await report('timed_out', assignment);
    } catch (_) {
      // The alarm is quiet either way; the report is a courtesy that can fail.
    }
  }
}
