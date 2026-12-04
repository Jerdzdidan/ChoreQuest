import '../api/api_client.dart';
import '../api/api_exception.dart';
import 'app_lock_platform.dart';

/// Settles a child's offline reserve on this phone with the server and sets
/// the next one aside (POST /screen-time/reserve, rule 9): what the phone
/// used and opened goes up, the new reserve comes back. [client] carries the
/// child's own token.
///
/// Best effort. When the server cannot be reached, or refuses, the phone
/// keeps what it holds and reports it next time.
Future<void> syncOfflineReserve({
  required AppLockPlatform platform,
  required ApiClient client,
  required int childId,
}) async {
  final deviceKey = await platform.deviceKey();
  if (deviceKey == null) return;
  final report = await platform.reserveReport(childId);
  final Map<String, dynamic> body;
  try {
    body = await client.post('/screen-time/reserve', body: {
      'device_key': deviceKey,
      'reserve_id': report.reserveId,
      'used_minutes': report.usedMinutes,
      'unlocks': [
        for (final unlock in report.unlocks) {'package': unlock.package, 'at': unlock.at},
      ],
    });
  } on ApiException {
    return;
  }
  final reserve = body['reserve'] as Map<String, dynamic>?;
  await platform.keepReserve(
    childId: childId,
    report: report,
    reserveId: reserve?['id'] as int?,
    minutes: reserve?['minutes'] as int? ?? 0,
    balanceMinutes: body['balance_minutes'] as int? ?? 0,
  );
}
