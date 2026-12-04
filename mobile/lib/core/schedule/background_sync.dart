import 'dart:io';

import 'package:alarm/alarm.dart';
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

import '../alarm/alarm_sounds.dart';
import '../alarm/plugin_alarm_backend.dart';
import '../alarm/quest_alarm_service.dart';
import '../api/api_client.dart';
import '../app_files.dart';
import '../session/session.dart';
import '../session/session_store.dart';
import 'schedule_store.dart';
import 'schedule_sync.dart';

const _task = 'chorequest.schedule-sync';

/// Where a child's schedule is saved, in the app's private files: one file
/// per child, since a family phone rings every child who signed in on it.
String scheduleFileFor(int childId) => 'schedule_$childId.json';

/// The schedules this phone keeps: one for each child with an alarm ticket
/// here, and the signed-in child's when they have none (they signed in
/// before tickets, or the phone could not keep it). Null when the tickets
/// cannot be read.
Future<List<ScheduleSource>?> scheduleSources(SessionStore store, Directory base) async {
  final tickets = await store.readAlarmTickets();
  if (tickets == null) return null;
  ScheduleStore saved(int childId) => ScheduleStore(appFile(base, scheduleFileFor(childId)));
  final sources = [
    for (final ticket in tickets.values)
      ScheduleSource(
        childId: ticket.childId,
        fetch: () => ApiClient(readToken: () async => ticket.ticket).get('/my/schedule'),
        store: saved(ticket.childId),
        refused: () async {
          // Only this ticket: a grown-up or the child may have signed in
          // since, and the phone holds a newer one that still works.
          if (await store.forgetAlarmTicket(ticket.childId, refused: ticket.ticket)) {
            await saved(ticket.childId).delete();
          }
        },
      ),
  ];
  final session = await store.readSession();
  if (session is ChildSession && !tickets.containsKey(session.id)) {
    sources.add(ScheduleSource(
      childId: session.id,
      fetch: () => ApiClient(readToken: () async => session.token).get('/my/schedule'),
      store: saved(session.id),
    ));
  }
  return sources;
}

/// Runs in a background isolate about every 15 minutes, the most Android
/// allows (DV-3): with the app closed, a schedule the parent changed is
/// fetched and armed, for every child who signed in on this phone, signed
/// in now or not.
@pragma('vm:entry-point')
void scheduleSyncDispatcher() {
  Workmanager().executeTask((task, input) async {
    try {
      final store = SessionStore();
      final base = await getApplicationSupportDirectory();
      await Alarm.init();
      await ScheduleSync(
        sources: () => scheduleSources(store, base),
        // Android cannot be asked for its alarm sounds from here, so the
        // copies the app made are used; a quest without one rings the
        // phone's own alarm sound.
        alarms: QuestAlarmService(const PluginAlarmBackend(), soundFor: AlarmSounds(base).pathFor),
      ).sync();
    } catch (_) {
      // The next run tries again; the saved schedules stay armed meanwhile.
    }
    return true;
  });
}

/// Starts the 15-minute background sync. Registering again changes nothing.
Future<void> startBackgroundScheduleSync() async {
  await Workmanager().initialize(scheduleSyncDispatcher);
  await Workmanager().registerPeriodicTask(
    _task,
    _task,
    frequency: const Duration(minutes: 15),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
  );
}
