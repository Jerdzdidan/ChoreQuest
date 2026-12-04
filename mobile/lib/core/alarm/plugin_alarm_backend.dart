import 'dart:convert';

import 'package:alarm/alarm.dart';

import '../../shared/ringtones.dart';
import 'quest_alarm_service.dart';

/// The alarm plugin (DV-4): a foreground service with the system alarm
/// manager, so an alarm rings with the app closed and the screen locked,
/// opens the full-screen ring page, loops its sound and vibrates.
class PluginAlarmBackend implements AlarmBackend {
  const PluginAlarmBackend();

  @override
  Future<bool> set(QuestAlarm alarm) => Alarm.set(
        alarmSettings: AlarmSettings(
          id: alarm.assignmentId,
          dateTime: alarm.at,
          // A file in the app's own files, or null: the phone's own alarm
          // sound, which the plugin rings itself.
          assetAudioPath: alarm.sound,
          loopAudio: true,
          vibrate: true,
          androidFullScreenIntent: true,
          // Swiping the app away must not silence it: only the session does
          // (DV-6), the ring screen's Snooze and Stop, or the safety net
          // (DV-7).
          androidStopAlarmOnTermination: false,
          warningNotificationOnKill: true,
          // From quiet to full over the ramp, not full at once: the users
          // are four to ten.
          volumeSettings: VolumeSettings.fade(fadeDuration: rampUp),
          notificationSettings: NotificationSettings(
            title: alarm.childName == null || alarm.childName!.isEmpty
                ? 'Time for a quest!'
                : 'Time for ${alarm.childName}\'s quest!',
            body: '${alarm.choreName}. Open ChoreQuest to start it.',
            // No stop button, and a swipe puts it straight back: the ring
            // screen is the way to answer it.
            stopButton: null,
            androidStopAlarmOnDismiss: false,
          ),
          payload: jsonEncode({
            'assignment_id': alarm.assignmentId,
            'child_id': alarm.childId,
            if (alarm.snooze) 'snooze': true,
          }),
        ),
      );

  @override
  Future<bool> remove(int assignmentId) => Alarm.stop(assignmentId);

  @override
  Future<Set<int>> scheduledIds() async => {for (final alarm in await Alarm.getAlarms()) alarm.id};

  @override
  Future<ArmedAlarm?> armed(int assignmentId) async {
    for (final alarm in await Alarm.getAlarms()) {
      if (alarm.id != assignmentId) continue;
      var snooze = false;
      try {
        final payload = alarm.payload;
        snooze = payload != null && (jsonDecode(payload) as Map<String, dynamic>)['snooze'] == true;
      } catch (_) {
        // A payload from an older build: a scheduled ring.
      }
      return ArmedAlarm(at: alarm.dateTime, snooze: snooze);
    }
    return null;
  }

  @override
  Future<bool> isRinging(int assignmentId) => Alarm.isRinging(assignmentId);

  @override
  Stream<Set<int>> get ringing => Alarm.ringing.map((set) => {for (final alarm in set.alarms) alarm.id});
}
