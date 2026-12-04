import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_files.dart';
import '../session/leaving_on_purpose.dart';

/// One of the phone's own alarm sounds.
class PhoneSound {
  const PhoneSound({required this.title, required this.uri});

  final String title;
  final String uri;
}

/// Why a sound could not be added, said for a parent.
class AlarmSoundProblem implements Exception {
  const AlarmSoundProblem(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Where quest alarms get their sound (PS-8): the ringing phone's own alarm
/// sounds, and music added from its files. Nothing is uploaded: the server
/// keeps a key, and each phone rings what it has.
///
/// Keys, as the server stores them (assignments.ringtone_key):
/// - `default`: the phone's own alarm sound, whatever it is set to.
/// - `sound:<title>`: one of the phone's alarm sounds, by its title.
/// - `music:<file name>`: music added on a phone, by its file name.
///
/// A key from before these (the bundled jingles) rings the default. The
/// alarm rings a copy in the app's own files, so it rings with the app
/// closed; a phone without the chosen sound or music rings its own alarm.
class AlarmSounds {
  AlarmSounds(this.base);

  final Directory base;

  static const _channel = MethodChannel('com.chorequest/alarm_sounds');

  static const defaultKey = 'default';
  static const _soundPrefix = 'sound:';
  static const _musicPrefix = 'music:';

  /// The most music the phone copies for one alarm.
  static const maxMusicMegabytes = 30;

  Directory get _sounds => Directory(appFile(base, 'alarm_sounds').path);
  Directory get _music => Directory(appFile(base, 'alarm_music').path);

  static String soundKey(String title) => '$_soundPrefix$title';

  static bool isMusic(String key) => key.startsWith(_musicPrefix);

  /// What a parent sees for [key].
  static String titleFor(String key) {
    if (key.startsWith(_soundPrefix)) return key.substring(_soundPrefix.length);
    if (key.startsWith(_musicPrefix)) return _withoutExtension(key.substring(_musicPrefix.length));
    return "This phone's alarm sound";
  }

  /// A title or file name as a file name: letters, digits, spaces and
  /// `. _ ( ) -`, at most 100 characters.
  static String safeName(String name) {
    final cleaned = name
        .replaceAll(RegExp(r'[^A-Za-z0-9 ._()\-]'), '_')
        .replaceAll(RegExp(r'\.{2,}'), '.')
        .replaceAll(RegExp(r'^[.\s]+'), '')
        .trim();
    return cleaned.length <= 100 ? cleaned : cleaned.substring(0, 100);
  }

  /// The file [key] rings with on this phone, or null for the phone's own
  /// alarm sound, which is also what rings when this phone does not have it.
  /// Reads files only, so it works in the background sync too.
  Future<String?> pathFor(String key) async {
    try {
      if (key.startsWith(_musicPrefix)) {
        final name = safeName(key.substring(_musicPrefix.length));
        if (name.isEmpty) return null;
        final file = File(appFile(_music, name).path);
        return await file.exists() ? file.path : null;
      }
      if (key.startsWith(_soundPrefix)) return (await _copyOf(key.substring(_soundPrefix.length)))?.path;
    } catch (_) {
      // Unreadable: the phone's own alarm rings.
    }
    return null;
  }

  /// Copies the phone's alarm sounds that [keys] name into the app's files,
  /// where the alarm can ring them. With the app open only: Android is
  /// asked for them.
  Future<void> prepare(Iterable<String> keys) async {
    try {
      final titles = {
        for (final key in keys)
          if (key.startsWith(_soundPrefix)) key.substring(_soundPrefix.length),
      };
      final missing = [
        for (final title in titles)
          if (await _copyOf(title) == null) title,
      ];
      if (missing.isEmpty) return;
      final phone = await phoneSounds();
      for (final title in missing) {
        final sound = phone.where((s) => s.title == title).firstOrNull;
        // Not on this phone: its own alarm sound rings instead.
        if (sound == null) continue;
        await _copy(sound.uri, _sounds, safeName(title));
      }
    } catch (_) {
      // Tried again at the next sync; until then the phone's own alarm rings.
    }
  }

  /// This phone's alarm sounds; none where Android cannot say.
  Future<List<PhoneSound>> phoneSounds() async {
    try {
      final raw = await _channel.invokeListMethod<Map<Object?, Object?>>('list') ?? const [];
      return [
        for (final sound in raw)
          PhoneSound(title: sound['title'] as String, uri: sound['uri'] as String),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// The title of the alarm sound this phone is set to, if it can say.
  Future<String?> defaultTitle() async {
    try {
      return await _channel.invokeMethod<String>('defaultTitle');
    } catch (_) {
      return null;
    }
  }

  /// Music already added on this phone, as keys.
  Future<List<String>> addedMusic() async {
    try {
      if (!await _music.exists()) return const [];
      final names = [
        await for (final entity in _music.list())
          if (entity is File && !entity.path.endsWith('.part')) _baseName(entity.path),
      ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return [for (final name in names) '$_musicPrefix$name'];
    } catch (_) {
      return const [];
    }
  }

  /// Android's own file picker, for a music file, which is copied into the
  /// app's files. Its key, or null when nothing was chosen.
  Future<String?> addMusic() async {
    final Map<String, Object?>? picked;
    try {
      picked = await leavingOnPurpose.around(() => _channel.invokeMapMethod<String, Object?>('pickMusic'));
    } on PlatformException {
      throw const AlarmSoundProblem("This phone can't open its music files.");
    } on MissingPluginException {
      throw const AlarmSoundProblem("This phone can't open its music files.");
    }
    if (picked == null) return null;
    final size = (picked['size'] as num?)?.toInt() ?? -1;
    if (size > maxMusicMegabytes * 1024 * 1024) {
      throw const AlarmSoundProblem('That file is too big for an alarm. Choose one under $maxMusicMegabytes MB.');
    }
    var name = safeName(picked['name'] as String? ?? '');
    if (_withoutExtension(name).isEmpty) name = 'Music';
    final path = await _copy(picked['uri'] as String, _music, _withoutExtension(name));
    return '$_musicPrefix${_baseName(path)}';
  }

  /// A few seconds of [key], on the alarm volume, getting louder as it
  /// starts. A sound that will not play is silent.
  Future<void> preview(String key) async {
    try {
      final path = await pathFor(key);
      String? uri;
      if (path == null && key.startsWith(_soundPrefix)) {
        uri = (await phoneSounds()).where((s) => s.title == titleFor(key)).firstOrNull?.uri;
      }
      await _channel.invokeMethod<void>('preview', {'path': path, 'uri': uri});
    } catch (_) {
      // No sound is no harm.
    }
  }

  Future<void> stopPreview() async {
    try {
      await _channel.invokeMethod<void>('stopPreview');
    } catch (_) {
      // Nothing playing.
    }
  }

  Future<File?> _copyOf(String title) async {
    if (!await _sounds.exists()) return null;
    final stem = safeName(title);
    await for (final entity in _sounds.list()) {
      if (entity is File && _withoutExtension(_baseName(entity.path)) == stem) return entity;
    }
    return null;
  }

  Future<String> _copy(String uri, Directory dir, String stem) async {
    try {
      final path = await _channel.invokeMethod<String>('copy', {'uri': uri, 'dir': dir.path, 'stem': stem});
      if (path == null) throw const AlarmSoundProblem("That sound couldn't be copied.");
      return path;
    } on PlatformException catch (e) {
      throw AlarmSoundProblem(
        e.message == 'too_big'
            ? 'That file is too big for an alarm. Choose one under $maxMusicMegabytes MB.'
            : "That sound couldn't be copied.",
      );
    }
  }

  static String _baseName(String path) => path.split(Platform.pathSeparator).last;

  static String _withoutExtension(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }
}

/// This phone's alarm sounds and music.
final alarmSoundsProvider = Provider<AlarmSounds>((ref) => AlarmSounds(ref.watch(appFilesProvider)));
