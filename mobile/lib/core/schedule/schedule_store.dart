import 'dart:convert';
import 'dart:io';

import '../models/api_dates.dart';
import '../models/chore.dart';

/// Whose schedule it is, as the server last said: a family phone keeps one
/// per child, and its ring screen shows their face and name.
class ScheduleChild {
  const ScheduleChild({required this.id, required this.name, required this.avatar});

  final int id;
  final String name;
  final String avatar;
}

/// A child's schedule as the server last sent it (BE-7), with when it was
/// fetched: every active quest with its weekdays, alarm, ringtone and camera.
class ScheduleSnapshot {
  const ScheduleSnapshot({
    required this.assignments,
    required this.timezone,
    required this.fetchedAt,
    this.serverTime,
    this.child,
  });

  factory ScheduleSnapshot.fromJson(Map<String, dynamic> json) {
    final child = json['child'] as Map<String, dynamic>?;
    return ScheduleSnapshot(
      assignments: [
        for (final raw in (json['assignments'] as List? ?? const []).cast<Map<String, dynamic>>())
          Assignment.fromJson(raw),
      ],
      timezone: json['timezone'] as String? ?? '',
      serverTime: DateTime.tryParse(json['server_time'] as String? ?? ''),
      fetchedAt: DateTime.tryParse(json['fetched_at'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
      child: child == null
          ? null
          : ScheduleChild(
              id: child['id'] as int,
              name: child['name'] as String? ?? '',
              avatar: child['avatar'] as String? ?? '',
            ),
    );
  }

  final List<Assignment> assignments;

  /// The household's timezone, which the alarms ring in.
  final String timezone;
  final DateTime? serverTime;

  /// When the phone last reached the server for it.
  final DateTime fetchedAt;

  /// Null in a copy saved before the server said.
  final ScheduleChild? child;
}

/// Keeps one child's schedule in a JSON file in the app's own files (DV-2),
/// so the alarms can be armed again with no connection: after the app is
/// killed, after the phone restarts, or on a day without Wi-Fi.
///
/// Written to a fresh file and renamed over the old one, so a crash part-way
/// leaves the previous schedule whole.
class ScheduleStore {
  ScheduleStore(this.file);

  final File file;

  /// Saves what the server sent, stamped with when it arrived.
  Future<void> save(Map<String, dynamic> fromServer, DateTime fetchedAt) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode({...fromServer, 'fetched_at': fetchedAt.toUtc().toIso8601String()}), flush: true);
    await temp.rename(file.path);
  }

  /// The last schedule saved, or null when there is none or it cannot be
  /// read. A quest this phone sent keeps the later of the server's day and
  /// this phone's ([markSent]).
  Future<ScheduleSnapshot?> load() async {
    try {
      if (!await file.exists()) return null;
      final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final sent = await _readSent();
      if (sent.isNotEmpty) {
        json['assignments'] = [
          for (final raw in (json['assignments'] as List? ?? const []).cast<Map<String, dynamic>>())
            _withSent(raw, sent[raw['id']]),
        ];
      }
      return ScheduleSnapshot.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  /// Days this phone sent quests on, by quest id, beside the schedule: one
  /// sent with no connection waits in the upload queue, and the server's
  /// copy does not show it until it goes.
  File get _sentFile => File('${file.path}.sent');

  /// A quest was sent from this phone, or saved to go once the connection
  /// is back, on [day]: that day's ring is skipped, offline too and after a
  /// sync whose server copy does not show it yet. Marks over a day old are
  /// dropped, as the server's copy has them by then.
  Future<void> markSent(int assignmentId, DateTime day) async {
    final today = DateTime(day.year, day.month, day.day);
    final marks = await _readSent()
      ..removeWhere((_, on) => on.isBefore(today.subtract(const Duration(days: 1))))
      ..[assignmentId] = today;
    await file.parent.create(recursive: true);
    final temp = File('${_sentFile.path}.tmp');
    await temp.writeAsString(
      jsonEncode({for (final MapEntry(:key, :value) in marks.entries) '$key': isoDate(value)}),
      flush: true,
    );
    await temp.rename(_sentFile.path);
  }

  Future<Map<int, DateTime>> _readSent() async {
    try {
      if (!await _sentFile.exists()) return {};
      final json = jsonDecode(await _sentFile.readAsString()) as Map<String, dynamic>;
      return {
        for (final MapEntry(:key, :value) in json.entries)
          ?int.tryParse(key): parseApiDate(value as String),
      };
    } catch (_) {
      return {};
    }
  }

  static Map<String, dynamic> _withSent(Map<String, dynamic> raw, DateTime? mark) {
    if (mark == null) return raw;
    final server = raw['sent_on'] as String?;
    if (server != null && !parseApiDate(server).isBefore(mark)) return raw;
    return {...raw, 'sent_on': isoDate(mark)};
  }

  /// The child is no longer rung on this phone.
  Future<void> delete() async {
    for (final saved in [file, _sentFile]) {
      try {
        if (await saved.exists()) await saved.delete();
      } catch (_) {
        // Left behind, but nothing reads a schedule without its ticket.
      }
    }
  }
}
