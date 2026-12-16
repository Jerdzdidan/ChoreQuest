import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/alarm/alarm_safety_net.dart';
import '../../core/alarm/alarm_sounds.dart';
import '../../core/alarm/alarm_ticket_api.dart';
import '../../core/alarm/plugin_alarm_backend.dart';
import '../../core/alarm/quest_alarm_hold.dart';
import '../../core/alarm/quest_alarm_service.dart';
import '../../core/app_files.dart';
import '../../core/camera/phone_session_camera.dart';
import '../../core/camera/session_camera.dart';
import '../../core/device/phone_readiness.dart';
import '../../core/device/platform_readiness_probe.dart';
import '../../core/models/chore.dart';
import '../../core/quest_session/chore_detector.dart';
import '../../core/quest_session/model_config.dart';
import '../../core/quest_session/no_model_detector.dart';
import '../../core/quest_session/tflite_models.dart';
import '../../core/schedule/background_sync.dart';
import '../../core/schedule/schedule_store.dart';
import '../../core/schedule/schedule_sync.dart';
import '../../core/session/session.dart';
import '../../core/session/session_controller.dart';
import '../../core/uploads/upload_queue.dart';
import 'child_providers.dart';
import 'quest_session_controller.dart';
import 'submission_sender.dart';
import 'upload_sync.dart';

/// The camera a session watches through: the phone's back camera, on a
/// strap (CAM-3).
final sessionCameraProvider = Provider<SessionCamera Function(Assignment assignment)>(
  (ref) => (_) => PhoneSessionCamera(),
);

/// The movement detector a session watches with: the real model (LS-5) in
/// every build, debug ones too, when the model files are bundled and load;
/// otherwise none, which runs every session manual. The debug builds' fake
/// detector is gone (QA, 16 December 2026): testers took what it pretended
/// for the model's work.
final choreDetectorProvider = Provider<ChoreDetector Function()>((ref) {
  final models = ref.watch(lstmModelsProvider).value;
  return () => models?.detector() ?? const NoModelDetector();
});

/// The movement model's card and two files (LS-5), loaded once; null when
/// they are missing or will not load.
final lstmModelsProvider = FutureProvider<LstmModels?>((ref) => LstmModels.load(rootBundle));

/// The model config, fetched at app open and kept for offline (BE-6).
final modelConfigProvider = FutureProvider<ModelConfig>((ref) {
  final store = ModelConfigStore(
    api: ref.watch(apiClientProvider),
    file: appFile(ref.watch(appFilesProvider), 'model_config.json'),
  );
  return store.load();
});

/// The quest alarms on this phone (DV-4).
final questAlarmServiceProvider = Provider<QuestAlarmService>(
  (ref) => QuestAlarmService(const PluginAlarmBackend(), soundFor: ref.watch(alarmSoundsProvider).pathFor),
);

/// Stops a quest's ringing alarm and arms its next ring. The live session's
/// first matching movement is its only caller (DV-6); the ring screen and
/// the safety net (DV-7) go to the alarm service themselves.
final alarmStopperProvider = Provider<void Function(Assignment assignment)>((ref) {
  final alarms = ref.watch(questAlarmServiceProvider);
  return (assignment) => alarms.stop(assignment).catchError((_) {});
});

/// Keeps other quests' alarms quiet while a child does a quest on this
/// phone, and rings them once the child is done. One for the app's life, so
/// it outlasts the sign-out a session can end with.
final questAlarmHoldProvider = Provider<QuestAlarmHold>((ref) {
  final hold = QuestAlarmHold(
    alarms: () => ref.read(questAlarmServiceProvider),
    lookUp: (id) async => ScheduleSync.find(await ref.read(scheduleSyncProvider).saved(), id)?.$2,
  );
  ref.onDispose(hold.dispose);
  return hold;
});

/// A quest was sent, or saved to go once the connection is back: its alarm
/// skips the rest of today on this phone, offline too, and the schedules
/// are armed again at once.
final questSentProvider = Provider<Future<void> Function(Assignment assignment)>((ref) {
  return (assignment) async {
    final store = ScheduleStore(appFile(ref.read(appFilesProvider), scheduleFileFor(assignment.childId)));
    await store.markSent(assignment.id, DateTime.now());
    await ref.read(scheduleSyncProvider).sync();
  };
});

/// What the phone does for a child with its alarm ticket for them: works
/// with no one signed in.
final alarmTicketApiProvider = Provider<AlarmTicketApi>((ref) => AlarmTicketApi(ref.watch(sessionStoreProvider)));

/// The safety net beside the session (DV-7): the longest ring, reported to
/// the parent for the quest's child.
final alarmSafetyNetProvider = Provider<AlarmSafetyNet>((ref) {
  final tickets = ref.watch(alarmTicketApiProvider);
  return AlarmSafetyNet(
    alarms: ref.watch(questAlarmServiceProvider),
    report: (kind, assignment) => tickets.reportAlarmEvent(assignment.childId, kind, assignment.id),
  );
});

/// A child's schedule saved on this phone (DV-2).
final scheduleStoreProvider = Provider.family<ScheduleStore, int>(
  (ref, childId) => ScheduleStore(appFile(ref.watch(appFilesProvider), scheduleFileFor(childId))),
);

/// What this phone's alarms need, read from Android (DV-1).
final readinessProbeProvider = Provider<ReadinessProbe>((ref) => const PlatformReadinessProbe());

/// Checks the phone, keeps the result and reports it with the last schedule
/// sync (DV-10).
final phoneReadinessProvider = Provider<PhoneReadinessService>((ref) {
  final me = switch (ref.watch(sessionProvider)) {
    AsyncData(value: final ChildSession s) => s,
    _ => null,
  };
  return PhoneReadinessService(
    probe: ref.watch(readinessProbeProvider),
    store: ReadinessStore(appFile(ref.watch(appFilesProvider), 'phone_readiness.json')),
    report: ref.watch(childApiProvider).reportDeviceStatus,
    lastSync: () async => me == null ? null : (await ref.read(scheduleStoreProvider(me.id)).load())?.fetchedAt,
    strap: ref.watch(strapStoreProvider),
  );
});

/// Whether a grown-up has said a phone strap is ready (CAM-3).
final strapStoreProvider = Provider<StrapStore>((ref) => StrapStore(appFile(ref.watch(appFilesProvider), 'strap_ready')));

/// Fetches every child's schedule on this phone, saves each and arms them
/// (DV-3), whoever is signed in, or no one.
final scheduleSyncProvider = Provider<ScheduleSync>(
  (ref) => ScheduleSync(
    sources: () => scheduleSources(ref.read(sessionStoreProvider), ref.read(appFilesProvider)),
    alarms: ref.watch(questAlarmServiceProvider),
    prepare: (assignments) => ref.read(alarmSoundsProvider).prepare(assignments.map((a) => a.ringtoneKey)),
  ),
);

/// Hands a finished session to the upload queue and tries to send it at once
/// (LS-9), under the signed-in child's own sign-in. Saved first, so a session
/// that cannot go now is not lost.
final sessionSenderProvider = Provider<Future<SendOutcome> Function(SessionPackage package)>((ref) {
  final me = switch (ref.watch(sessionProvider)) {
    AsyncData(value: final ChildSession s) => s,
    _ => null,
  };
  return (package) async {
    if (me == null) return const Refused('Sign in again to send this quest.');
    final send = sessionSenderWith(
      queue: ref.read(uploadQueueProvider),
      sync: ref.read(uploadSyncProvider(me.token)),
      childId: me.id,
    );
    return send(package);
  };
});

/// Sends a finished session for [childId] through [sync], whose token is
/// who sends it: the signed-in child's, or the phone's alarm ticket for a
/// quest started from its alarm. Into the upload queue first, then up now if
/// it can be; one that waits goes up at the child's next sign-in.
Future<SendOutcome> Function(SessionPackage package) sessionSenderWith({
  required UploadQueue queue,
  required UploadSync sync,
  required int childId,
}) =>
    (package) async {
      final upload = await queue.enqueueSession(
        clientToken: package.clientToken,
        childId: childId,
        assignmentId: package.assignment.id,
        choreName: package.assignment.chore.name,
        sourceBeforePath: package.beforePath,
        sourceAfterPath: package.afterPath,
        evidence: package.evidence,
      );
      final result = await sync.send(upload);
      return switch (result.outcome) {
        UploadOutcome.sent => Sent(result.submission!),
        UploadOutcome.refused => Refused(result.message ?? 'This quest was not accepted.'),
        UploadOutcome.waiting => Queued(result.message ?? 'No connection.'),
      };
    };
