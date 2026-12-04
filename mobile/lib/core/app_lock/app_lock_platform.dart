import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../device/phone_readiness.dart';
import '../session/leaving_on_purpose.dart';
import 'app_lock_models.dart';

export 'app_lock_models.dart';

/// App Lock's Android side (AL-3): the watcher in AppLockService, reached
/// through AppLockChannel. Replaceable, since tests have no Android.
abstract class AppLockPlatform {
  /// This phone's key for its rules and reports.
  Future<String?> deviceKey();

  /// Null where the phone cannot say (not Android, or a test without one).
  Future<AppLockStatus?> status();

  /// Opens what turns [check] on.
  Future<FixOutcome> fix(AppLockCheck check);

  Future<void> turnOn({required int householdId, required String ticket, required String baseUrl});

  Future<void> turnOff();

  /// Starts the watcher again if Android stopped it. Whether App Lock is on.
  Future<bool> ensureRunning();

  /// What the watcher locks: the server's rules for this phone.
  Future<void> setRules(Map<String, AppSetting> rules);

  Future<List<InstalledApp>> installedApps();

  Future<Uint8List?> appIcon(String package, {int size = 96});

  Future<String?> appLabel(String package);

  /// The lock screen ChoreQuest was opened for, if it was.
  Future<LockRequest?> pendingLock();

  Future<void> clearLock();

  /// Milliseconds left of a minute the server already spent for [childId],
  /// kept when they last left a locked app or the screen turned off.
  Future<int> bankedMs(int childId);

  /// After the first minute is bought, or with [useBank] on what
  /// [bankedMs] said is left: the watcher buys the rest, with [token], and
  /// counts down. Any banked time is added either way. False when [useBank]
  /// finds nothing banked any more, and the lock screen should buy a minute.
  ///
  /// With [fromReserve], the minutes come from the child's offline reserve
  /// instead, and [token] may be empty. Without [useBank] its first minute
  /// is drawn here, and false means none is left. [reason] is what the lock
  /// screen says when it runs out.
  Future<bool> startChildSession({
    required String package,
    required String token,
    required int childId,
    required int balanceAfter,
    bool useBank = false,
    bool fromReserve = false,
    LockReason reason = LockReason.offline,
  });

  /// Minutes of [childId]'s offline reserve left on this phone.
  Future<int> reserveLeft(int childId);

  /// What this phone has to tell the server about [childId]'s reserve.
  Future<ReserveReport> reserveReport(int childId);

  /// The server's answer to [report]: the new reserve ([reserveId] null for
  /// none) and the balance beside it. The minutes left here afterwards.
  Future<int> keepReserve({
    required int childId,
    required ReserveReport report,
    required int? reserveId,
    required int minutes,
    required int balanceMinutes,
  });

  /// [pin] was just accepted by the server: keeps a salted check of it, so
  /// the lock screen can tell it is [childId] offline.
  Future<void> rememberPin({
    required int childId,
    required String pin,
    required String name,
    required String avatar,
    required String householdCode,
  });

  /// [childId]'s PIN, checked on this phone alone.
  Future<OfflinePin> checkPin(int childId, String pin);

  /// The children of [householdCode] whose PIN this phone knows, for the
  /// lock screen offline.
  Future<List<OfflineChild>> offlineChildren(String householdCode);

  /// After a grown-up's unlock is recorded.
  Future<void> allowGrownUp(String package);

  Future<bool> openApp(String package);

  Future<void> goHome();

  /// Each time the watcher asks for the lock screen while ChoreQuest runs.
  Stream<void> get lockRequests;
}

final appLockPlatformProvider = Provider<AppLockPlatform>((ref) => MethodChannelAppLock());

/// Answered by AppLockChannel and, for notifications and battery saving,
/// by the readiness checklist's own channel (DV-1), which already opens
/// those screens.
class MethodChannelAppLock implements AppLockPlatform {
  MethodChannelAppLock() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'lock') _locks.add(null);
    });
  }

  static const _channel = MethodChannel('com.chorequest/app_lock');
  static const _readiness = MethodChannel('com.chorequest/readiness');

  final _locks = StreamController<void>.broadcast();

  Future<T?> _call<T>(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<String?> deviceKey() => _call<String>('deviceKey');

  @override
  Future<AppLockStatus?> status() async {
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('status');
      if (raw == null) return null;
      final checks = (raw['checks'] as Map?) ?? const {};
      return AppLockStatus(
        enabled: raw['enabled'] == true,
        running: raw['running'] == true,
        checks: {for (final check in AppLockCheck.values) check: checks[check.key] == true},
        phoneName: raw['phone_name'] as String? ?? 'This phone',
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<FixOutcome> fix(AppLockCheck check) async {
    try {
      // Android's settings open over ChoreQuest; the grown-up comes back
      // still signed in.
      final raw = await leavingOnPurpose.around(() => switch (check) {
            AppLockCheck.usageAccess || AppLockCheck.overlay =>
              _channel.invokeMethod<String>('open', {'what': check.key}),
            AppLockCheck.notifications || AppLockCheck.battery =>
              _readiness.invokeMethod<String>('fix', {'row': check.key}),
          });
      return FixOutcome.parse(raw);
    } catch (_) {
      return FixOutcome.unavailable;
    }
  }

  @override
  Future<void> turnOn({required int householdId, required String ticket, required String baseUrl}) =>
      _call<void>('turnOn', {'household_id': householdId, 'ticket': ticket, 'base_url': baseUrl});

  @override
  Future<void> turnOff() => _call<void>('turnOff');

  @override
  Future<bool> ensureRunning() async => await _call<bool>('ensureRunning') ?? false;

  @override
  Future<void> setRules(Map<String, AppSetting> rules) => _call<void>('setRules', {
        'rules': {
          for (final entry in rules.entries)
            if (entry.value != AppSetting.open) entry.key: entry.value.key,
        },
      });

  @override
  Future<List<InstalledApp>> installedApps() async {
    final raw = await _call<List<Object?>>('installedApps') ?? const [];
    return [
      for (final app in raw.whereType<Map<Object?, Object?>>())
        InstalledApp(package: '${app['package']}', label: '${app['label']}'),
    ];
  }

  @override
  Future<Uint8List?> appIcon(String package, {int size = 96}) =>
      _call<Uint8List>('appIcon', {'package': package, 'size': size});

  @override
  Future<String?> appLabel(String package) => _call<String>('appLabel', {'package': package});

  @override
  Future<LockRequest?> pendingLock() async {
    final raw = await _call<Map<Object?, Object?>>('pendingLock');
    if (raw == null) return null;
    final package = raw['package'] as String?;
    if (package == null) return null;
    return LockRequest(
      package: package,
      label: raw['label'] as String? ?? package,
      reason: LockReason.parse(raw['reason'] as String?),
      setting: AppSetting.parse(raw['setting'] as String?),
    );
  }

  @override
  Future<void> clearLock() => _call<void>('clearLock');

  @override
  Future<int> bankedMs(int childId) async => await _call<int>('bankedMs', {'child_id': childId}) ?? 0;

  @override
  Future<bool> startChildSession({
    required String package,
    required String token,
    required int childId,
    required int balanceAfter,
    bool useBank = false,
    bool fromReserve = false,
    LockReason reason = LockReason.offline,
  }) async =>
      await _call<bool>('startChildSession', {
        'package': package,
        'token': token,
        'child_id': childId,
        'balance_after': balanceAfter,
        'use_bank': useBank,
        'from_reserve': fromReserve,
        'reason': reason.key,
      }) ??
      false;

  @override
  Future<int> reserveLeft(int childId) async => await _call<int>('reserveLeft', {'child_id': childId}) ?? 0;

  @override
  Future<ReserveReport> reserveReport(int childId) async {
    final raw = await _call<Map<Object?, Object?>>('reserveReport', {'child_id': childId});
    if (raw == null) return const ReserveReport.none();
    final unlocks = (raw['unlocks'] as List?) ?? const [];
    return ReserveReport(
      reserveId: raw['reserve_id'] as int?,
      usedMinutes: raw['used_minutes'] as int? ?? 0,
      unlocks: [
        for (final unlock in unlocks.whereType<Map<Object?, Object?>>())
          (package: '${unlock['package']}', at: unlock['at'] as int? ?? 0),
      ],
    );
  }

  @override
  Future<int> keepReserve({
    required int childId,
    required ReserveReport report,
    required int? reserveId,
    required int minutes,
    required int balanceMinutes,
  }) async =>
      await _call<int>('keepReserve', {
        'child_id': childId,
        'reserve_id': reserveId ?? 0,
        'minutes': minutes,
        'reported_used': report.usedMinutes,
        'reported_unlocks': report.unlocks.length,
        'balance_minutes': balanceMinutes,
      }) ??
      0;

  @override
  Future<void> rememberPin({
    required int childId,
    required String pin,
    required String name,
    required String avatar,
    required String householdCode,
  }) =>
      _call<void>('rememberPin', {
        'child_id': childId,
        'pin': pin,
        'name': name,
        'avatar': avatar,
        'household': householdCode,
      });

  @override
  Future<OfflinePin> checkPin(int childId, String pin) async =>
      OfflinePin.parse(await _call<String>('checkPin', {'child_id': childId, 'pin': pin}));

  @override
  Future<List<OfflineChild>> offlineChildren(String householdCode) async {
    final raw = await _call<List<Object?>>('offlineChildren', {'household': householdCode}) ?? const [];
    return [
      for (final child in raw.whereType<Map<Object?, Object?>>())
        OfflineChild(
          id: child['id'] as int? ?? 0,
          name: '${child['name']}',
          avatar: '${child['avatar']}',
          minutesLeft: child['left'] as int? ?? 0,
        ),
    ];
  }

  @override
  Future<void> allowGrownUp(String package) => _call<void>('allowGrownUp', {'package': package});

  @override
  Future<bool> openApp(String package) async => await _call<bool>('openApp', {'package': package}) ?? false;

  @override
  Future<void> goHome() => _call<void>('goHome');

  @override
  Stream<void> get lockRequests => _locks.stream;
}
