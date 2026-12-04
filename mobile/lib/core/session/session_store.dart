import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'session.dart';

/// Keeps the session on the device between launches.
///
/// It lives in the platform's secure storage rather than plain preferences. A
/// token in shared preferences can be copied off the phone by anyone with a
/// USB cable, and this token governs a child's screen-time rules. Secure
/// storage encrypts it under a key held by the Android keystore.
class SessionStore {
  SessionStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  /// Kept in memory so every API request does not go to the keystore.
  String? _token;

  static const _sessionKey = 'chorequest.session';

  /// Survives a child signing out, so the device returns to that household's
  /// avatar picker instead of asking for the code again. A family phone is
  /// paired once.
  static const _householdKey = 'chorequest.household_code';

  /// The grown-ups who signed in on this phone with their password, by id:
  /// their email, to fill in next time, and the pin ticket that lets their
  /// PIN work here (rule 6). Survives signing out, like the household.
  static const _grownUpsKey = 'chorequest.grown_ups';

  /// The phone's alarm ticket for each child who signed in on it, by id, so
  /// their quest alarms keep ringing here after they are signed out.
  /// Survives signing out; goes with the household.
  static const _alarmTicketsKey = 'chorequest.alarm_tickets';

  Future<Session> readSession() async {
    try {
      final raw = await _storage.read(key: _sessionKey);
      if (raw == null) {
        _token = null;
        return const SignedOut();
      }
      final session =
          Session.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      _token = session.token;
      return session;
    } catch (_) {
      // Unreadable: data from an older build, a corrupted value, or a keystore
      // key that no longer exists because the app was restored from a backup.
      // Signing out is the only safe reading of a session that cannot be
      // trusted, and it means the app root never lands in an error state.
      _token = null;
      try {
        await _storage.delete(key: _sessionKey);
      } catch (_) {
        // Nothing further to do here; the next sign-in overwrites it.
      }
      return const SignedOut();
    }
  }

  Future<String?> readToken() async => _token ?? (await readSession()).token;

  Future<void> writeSession(Session session) async {
    await _storage.write(key: _sessionKey, value: jsonEncode(session.toJson()));
    _token = session.token;
  }

  Future<void> clearSession() async {
    await _storage.delete(key: _sessionKey);
    _token = null;
  }

  Future<String?> readHouseholdCode() async {
    try {
      return await _storage.read(key: _householdKey);
    } catch (_) {
      return null;
    }
  }

  /// A different household on this phone takes the last one's alarm
  /// tickets with it: their children's quests stop ringing here.
  Future<void> writeHouseholdCode(String code) async {
    final before = await readHouseholdCode();
    if (before != null && before.toUpperCase() != code.toUpperCase()) await forgetAlarmTickets();
    await _storage.write(key: _householdKey, value: code);
  }

  Future<void> forgetHousehold() async {
    await forgetAlarmTickets();
    await _storage.delete(key: _householdKey);
  }

  /// Null when they cannot be read, which is not the same as none: a phone
  /// that cannot read its tickets leaves its alarms as they are rather than
  /// taking them all away.
  Future<Map<int, AlarmTicket>?> readAlarmTickets() async {
    try {
      final raw = await _storage.read(key: _alarmTicketsKey);
      if (raw == null) return const {};
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final entry in json.entries)
          int.parse(entry.key): AlarmTicket.fromJson(entry.value as Map<String, dynamic>),
      };
    } catch (_) {
      return null;
    }
  }

  /// Keeps a child's alarm ticket after they sign in, replacing their last
  /// one. Best effort, like [rememberGrownUp]: without it the child's
  /// alarms ring here only while they are signed in, until they next sign in.
  Future<void> keepAlarmTicket(AlarmTicket ticket) async {
    try {
      final kept = {...?await readAlarmTickets()};
      kept[ticket.childId] = ticket;
      await _writeAlarmTickets(kept);
    } catch (_) {
      // Nothing further: see above.
    }
  }

  /// A grown-up signed in: a ticket for every child of the household,
  /// each replacing the one kept for that child.
  Future<void> keepAlarmTickets(List<AlarmTicket> tickets) async {
    try {
      final kept = {...?await readAlarmTickets()};
      for (final ticket in tickets) {
        kept[ticket.childId] = ticket;
      }
      await _writeAlarmTickets(kept);
    } catch (_) {
      // Nothing further: see above.
    }
  }

  /// The server refused [refused], a child's ticket: they were removed from
  /// the household. Kept when a newer ticket has replaced it meanwhile,
  /// which the server's refusal of the old one says nothing about. Whether
  /// it was forgotten.
  Future<bool> forgetAlarmTicket(int childId, {String? refused}) async {
    try {
      final kept = await readAlarmTickets();
      final current = kept?[childId];
      if (kept == null || current == null) return false;
      if (refused != null && current.ticket != refused) return false;
      await _writeAlarmTickets({...kept}..remove(childId));
      return true;
    } catch (_) {
      // Refused again at the next sync, and forgotten then.
      return false;
    }
  }

  Future<void> forgetAlarmTickets() async {
    try {
      await _storage.delete(key: _alarmTicketsKey);
    } catch (_) {
      // Nothing further: a ticket the server no longer accepts is forgotten
      // when it is refused.
    }
  }

  Future<void> _writeAlarmTickets(Map<int, AlarmTicket> tickets) => _storage.write(
        key: _alarmTicketsKey,
        value: jsonEncode({for (final entry in tickets.entries) '${entry.key}': entry.value.toJson()}),
      );

  Future<Map<int, KnownGrownUp>> readGrownUps() async {
    try {
      final raw = await _storage.read(key: _grownUpsKey);
      if (raw == null) return const {};
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final entry in json.entries)
          int.parse(entry.key): KnownGrownUp.fromJson(entry.value as Map<String, dynamic>),
      };
    } catch (_) {
      // Unreadable: the grown-ups sign in with their password again.
      return const {};
    }
  }

  /// Remembers a grown-up after a sign-in. A null [pinTicket] keeps the one
  /// already kept.
  ///
  /// Best effort: if the keystore cannot be written, the sign-in or the
  /// change that led here still stands, and the grown-up only types their
  /// password once more before their PIN works on this phone.
  Future<void> rememberGrownUp(int id, {required String email, String? pinTicket}) async {
    try {
      final known = {...await readGrownUps()};
      known[id] = KnownGrownUp(email: email, pinTicket: pinTicket ?? known[id]?.pinTicket);
      await _storage.write(
        key: _grownUpsKey,
        value: jsonEncode({for (final entry in known.entries) '${entry.key}': entry.value.toJson()}),
      );
    } catch (_) {
      // Nothing further: see above.
    }
  }
}

/// A grown-up this phone has seen sign in with their password.
class KnownGrownUp {
  const KnownGrownUp({required this.email, this.pinTicket});

  factory KnownGrownUp.fromJson(Map<String, dynamic> json) =>
      KnownGrownUp(email: json['email'] as String, pinTicket: json['pin_ticket'] as String?);

  final String email;

  /// From the server at their last password sign-in here. Without it their
  /// PIN does not work on this phone.
  final String? pinTicket;

  Map<String, dynamic> toJson() => {'email': email, 'pin_ticket': pinTicket};
}

/// A child who signed in on this phone, kept after they are signed out: the
/// phone's alarm ticket for them, a token that can only read their schedule
/// and record what the ring screen does (routes/api.php), with the face and
/// name the ring screen shows.
class AlarmTicket {
  const AlarmTicket({required this.childId, required this.ticket, required this.name, required this.avatar});

  factory AlarmTicket.fromJson(Map<String, dynamic> json) => AlarmTicket(
        childId: json['child_id'] as int,
        ticket: json['ticket'] as String,
        name: json['name'] as String? ?? '',
        avatar: json['avatar'] as String? ?? '',
      );

  final int childId;
  final String ticket;
  final String name;
  final String avatar;

  Map<String, dynamic> toJson() => {'child_id': childId, 'ticket': ticket, 'name': name, 'avatar': avatar};
}
