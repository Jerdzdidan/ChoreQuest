import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/alarm/alarm_sounds.dart';

/// The sound a quest's alarm rings with (PS-8), like a clock app's: the
/// phone's own alarm sound unless the parent chooses another of its alarm
/// sounds, or music added from its files. The play button plays it first,
/// on the alarm volume, getting louder as it starts, as the alarm does.
///
/// Nothing is uploaded. The phone that rings plays what it has: a sound or
/// music it does not have rings its own alarm sound instead.
class RingtoneField extends ConsumerWidget {
  const RingtoneField({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final bool enabled;

  Future<void> _choose(BuildContext context, WidgetRef ref) async {
    final sounds = ref.read(alarmSoundsProvider);
    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => _SoundChooser(initial: value, sounds: sounds),
    );
    await sounds.stopPreview();
    if (chosen == null) return;
    onChanged(chosen);
    // One of this phone's sounds is copied now, ready to ring here.
    unawaited(sounds.prepare([chosen]));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = AlarmSounds.titleFor(value);

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(AlarmSounds.isMusic(value) ? Icons.library_music_rounded : Icons.music_note_rounded),
      title: const Text('Alarm sound'),
      subtitle: Text(title),
      trailing: IconButton(
        tooltip: 'Play $title',
        icon: const Icon(Icons.play_circle_outline_rounded),
        onPressed: enabled ? () => ref.read(alarmSoundsProvider).preview(value) : null,
      ),
      onTap: enabled ? () => _choose(context, ref) : null,
    );
  }
}

class _SoundChooser extends StatefulWidget {
  const _SoundChooser({required this.initial, required this.sounds});

  final String initial;
  final AlarmSounds sounds;

  @override
  State<_SoundChooser> createState() => _SoundChooserState();
}

class _SoundChooserState extends State<_SoundChooser> {
  late String _chosen = widget.initial.startsWith('sound:') || AlarmSounds.isMusic(widget.initial)
      ? widget.initial
      : AlarmSounds.defaultKey;
  List<PhoneSound>? _phone;
  List<String> _music = const [];
  String? _defaultTitle;
  var _adding = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final sounds = widget.sounds;
    final (phone, music, title) = await (sounds.phoneSounds(), sounds.addedMusic(), sounds.defaultTitle()).wait;
    if (!mounted) return;
    setState(() {
      _phone = phone;
      _music = music;
      _defaultTitle = title;
    });
  }

  void _pick(String? key) {
    if (key == null) return;
    setState(() => _chosen = key);
    unawaited(widget.sounds.preview(key));
  }

  Future<void> _addMusic() async {
    await widget.sounds.stopPreview();
    setState(() {
      _adding = true;
      _problem = null;
    });
    try {
      final key = await widget.sounds.addMusic();
      if (key == null || !mounted) return;
      final music = await widget.sounds.addedMusic();
      if (!mounted) return;
      setState(() => _music = music);
      _pick(key);
    } on AlarmSoundProblem catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final phone = _phone;
    final phoneTitles = {for (final sound in phone ?? const <PhoneSound>[]) sound.title};
    // Chosen on another phone: kept on the list, saying what rings here.
    final elsewhere = switch (_chosen) {
      final key when key.startsWith('sound:') && phone != null && !phoneTitles.contains(AlarmSounds.titleFor(key)) => key,
      final key when AlarmSounds.isMusic(key) && !_music.contains(key) => key,
      _ => null,
    };

    Widget heading(String label) => Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
          child: Text(label, style: text.titleSmall?.copyWith(color: scheme.primary)),
        );

    return AlertDialog(
      title: const Text('Alarm sound'),
      contentPadding: const EdgeInsets.symmetric(vertical: 8),
      content: SizedBox(
        width: double.maxFinite,
        child: RadioGroup<String>(
          groupValue: _chosen,
          onChanged: _pick,
          child: ListView(
            shrinkWrap: true,
            children: [
              RadioListTile<String>(
                value: AlarmSounds.defaultKey,
                title: const Text("This phone's alarm sound"),
                subtitle: Text(_defaultTitle == null
                    ? 'Whatever each phone is set to'
                    : '$_defaultTitle here; whatever each phone is set to'),
              ),
              if (elsewhere != null)
                RadioListTile<String>(
                  value: elsewhere,
                  title: Text(AlarmSounds.titleFor(elsewhere)),
                  subtitle: const Text("Not on this phone, so this phone rings its own alarm sound"),
                ),
              heading('Alarm sounds on this phone'),
              if (phone == null)
                const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
              else if (phone.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                  child: Text("This phone didn't list any.", style: text.bodyMedium),
                )
              else
                for (final sound in phone)
                  RadioListTile<String>(value: AlarmSounds.soundKey(sound.title), title: Text(sound.title)),
              heading('Music on this phone'),
              for (final key in _music)
                RadioListTile<String>(
                  value: key,
                  title: Text(AlarmSounds.titleFor(key)),
                  secondary: const Icon(Icons.library_music_rounded),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _adding ? null : _addMusic,
                    icon: _adding
                        ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.add_rounded),
                    label: const Text('Add music'),
                  ),
                ),
              ),
              if (_problem case final problem?)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(problem, style: text.bodySmall?.copyWith(color: scheme.error)),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                child: Text(
                  'Music stays on the phone it was added on. A phone without the '
                  'chosen sound rings its own alarm sound.',
                  style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(context).pop(_chosen), child: const Text('Choose')),
      ],
    );
  }
}
