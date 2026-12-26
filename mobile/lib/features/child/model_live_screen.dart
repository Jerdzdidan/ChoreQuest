import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/camera/phone_session_camera.dart';
import '../../core/quest_session/chore_detector.dart';
import '../../core/quest_session/done_gate.dart';
import '../../core/quest_session/frame_prep.dart';
import '../../core/quest_session/lstm_detector.dart';
import '../../core/quest_session/model_config.dart';
import '../../core/quest_session/tflite_models.dart';
import 'quest_session_providers.dart';

/// In test builds only: what the movement model makes of the camera right
/// now, for trying a chore in a real home without running a quest. Its three
/// best guesses, the room, and, for the chore picked, whether this moment
/// counts and how far Done would be, by the thresholds the server serves.
///
/// Watches exactly as a quest does: the same camera, frames, detector and
/// gate. Nothing is saved or sent.
class ModelLiveScreen extends ConsumerStatefulWidget {
  const ModelLiveScreen({super.key, required this.models});

  final LstmModels models;

  @override
  ConsumerState<ModelLiveScreen> createState() => _ModelLiveScreenState();
}

class _ModelLiveScreenState extends ConsumerState<ModelLiveScreen> {
  final _camera = PhoneSessionCamera();
  late final _prep = FramePrepWorker(size: _card.inputSize);
  late final AppLifecycleListener _life;
  final _clock = Stopwatch();

  /// The app went to the background and let go of the camera. Coming back
  /// from the camera permission's own question is not that.
  var _paused = false;

  late String _chore = _chores.first;
  LstmDetector? _detector;
  DoneGate? _gate;
  DetectorSignal? _signal;
  Duration? _doneAt;
  Duration? _lastFrame;
  String? _error;

  ModelCard get _card => widget.models.card;

  /// Every chore the model can watch for, those that share a class included.
  late final _chores = [
    for (final (index, key) in _card.classes.indexed)
      if (index != _card.otherClass) key,
    ..._card.watchedAs.keys,
  ]..sort();

  ModelConfig get _config => ref.read(modelConfigProvider).value ?? ModelConfig.fallback;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(
      onPause: () {
        _paused = true;
        unawaited(_close());
      },
      onResume: () {
        if (!_paused) return;
        _paused = false;
        unawaited(_open());
      },
    );
    unawaited(WakelockPlus.enable().catchError((_) {}));
    _watchFor(_chore);
    unawaited(_prep.start().then((_) => _open()));
  }

  @override
  void dispose() {
    _life.dispose();
    unawaited(_detector?.stop());
    unawaited(_camera.close());
    _prep.stop();
    unawaited(WakelockPlus.disable().catchError((_) {}));
    super.dispose();
  }

  Future<void> _open() async {
    try {
      await _camera.open();
      if (!mounted) {
        await _camera.close();
        return;
      }
      await _camera.startFrames(_onFrame);
      if (mounted) setState(() => _error = null);
    } on Object catch (e) {
      if (mounted) setState(() => _error = 'The camera would not open: $e');
    }
  }

  Future<void> _close() async {
    await _camera.stopFrames();
    await _camera.close();
  }

  /// Starts over for [chore], as a new quest would.
  void _watchFor(String chore) {
    unawaited(_detector?.stop());
    final gate = DoneGate(_config.thresholdsFor(chore));
    final detector = LstmDetector(card: _card, backbone: widget.models.backbone, temporal: widget.models.temporal);
    unawaited(detector.start(
      targetClass: detector.classFor(chore)!,
      alsoCounts: {for (final key in gate.thresholds.alsoCounts) ?detector.classFor(key)},
    ));
    detector.signals.listen((signal) {
      if (!mounted || detector != _detector) return;
      setState(() {
        _signal = signal;
        for (final event in gate.feed(signal)) {
          if (event is DoneAvailable) _doneAt = event.at;
        }
      });
    });
    _clock
      ..reset()
      ..start();
    setState(() {
      _chore = chore;
      _detector = detector;
      _gate = gate;
      _signal = null;
      _doneAt = null;
      _lastFrame = null;
    });
  }

  /// Four frames a second, as in a quest.
  void _onFrame(YuvFrame frame) {
    final at = _clock.elapsed;
    final last = _lastFrame;
    if (_prep.busy || (last != null && at - last < const Duration(milliseconds: 250))) return;
    _lastFrame = at;
    unawaited(_prep.prepare(frame).then((input) {
      if (input != null && mounted) _detector?.addFrame(input, at);
    }));
  }

  @override
  Widget build(BuildContext context) {
    // Opened before the server's thresholds were there: over again with them.
    ref.listen(modelConfigProvider, (before, now) {
      if (now.hasValue && before?.value?.version != now.value?.version) _watchFor(_chore);
    });
    final text = Theme.of(context).textTheme;
    final error = _error;
    return Scaffold(
      appBar: AppBar(title: const Text('What the phone sees')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Test builds only. Nothing is saved or sent.',
            style: text.labelLarge?.copyWith(color: Theme.of(context).colorScheme.primary),
          ),
          const SizedBox(height: 12),
          if (error != null)
            Text(error, style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error))
          else
            // The middle square: all the model gets of the picture.
            Center(
              child: SizedBox.square(
                dimension: 240,
                child: ClipRect(
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(width: 300, height: 400, child: _camera.preview()),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _chore,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Watch for'),
            items: [for (final key in _chores) DropdownMenuItem(value: key, child: Text(_words(key)))],
            onChanged: (key) {
              if (key != null) _watchFor(key);
            },
          ),
          const SizedBox(height: 16),
          if (_signal case final signal?) ..._reading(signal, text) else const Text('Looking…'),
        ],
      ),
    );
  }

  List<Widget> _reading(DetectorSignal signal, TextTheme text) {
    final gate = _gate!;
    final limits = gate.thresholds;
    final chances = _detector!.lastChores;
    final best = [for (var i = 0; i < chances.length; i++) i]..sort((a, b) => chances[b].compareTo(chances[a]));
    final done = _doneAt;
    return [
      Text(
        gate.matches(signal) ? 'This counts as the chore' : 'This does not count as the chore',
        style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
      Text('${_percent(limits.given(signal.targetProbability))} of ${_percent(limits.minProbability)} needed · '
          'activity ${_percent(signal.activity)} of ${_percent(limits.minActivity)} · '
          'movement ${(signal.movement ?? 0).toStringAsFixed(3)} of ${limits.minMovement.toStringAsFixed(3)}'
          '${limits.choreMustLead && signal.targetLeads == false ? ' · something else leads' : ''}'),
      if (limits.alsoCounts.isNotEmpty) Text('Also counts: ${limits.alsoCounts.map(_words).join(', ')}'),
      const SizedBox(height: 8),
      LinearProgressIndicator(value: gate.progress, minHeight: 10),
      const SizedBox(height: 4),
      Text(done == null
          ? '${gate.activeSeconds.round()} of ${limits.minSeconds} seconds'
          : 'Done would have shown after ${done.inSeconds} seconds'),
      const SizedBox(height: 16),
      Text('Best guesses', style: text.titleMedium),
      for (final i in best.take(3))
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            children: [
              Expanded(child: Text(i == _card.otherClass ? 'Not a chore' : _words(_card.classes[i]))),
              SizedBox(width: 120, child: LinearProgressIndicator(value: chances[i].clamp(0, 1), minHeight: 8)),
              SizedBox(width: 52, child: Text(_percent(chances[i]), textAlign: TextAlign.end)),
            ],
          ),
        ),
      const SizedBox(height: 12),
      Text('Room: ${signal.room ?? 'not said'} · ${_detector!.meanModelMs ?? 0} ms a frame · '
          'model ${_card.version} · thresholds ${_config.version}'),
    ];
  }
}

String _percent(double share) => '${(share * 100).round()}%';

String _words(String key) => '${key[0].toUpperCase()}${key.substring(1).replaceAll('_', ' ')}';
