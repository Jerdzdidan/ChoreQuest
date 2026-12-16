import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/alarm/quest_alarm_service.dart';
import '../../core/models/chore.dart';
import '../../shared/avatars.dart';
import '../../shared/chore_icons.dart';
import '../../shared/theme.dart';
import '../auth/household_api.dart';

/// The page a ringing quest alarm opens, over the lock screen too, and over
/// whoever is signed in, or no one (DV-5). Like a clock app's alarm: the
/// time, whose quest it is with their face and name, the chore, and three
/// answers.
///
/// - Start the chore quiets the alarm at once and goes straight into the
///   live session, with no PIN; when it ends, the phone goes to its home
///   screen.
/// - Snooze rings again in ten minutes.
/// - Stop for now goes quiet; the quest waits on the list.
///
/// Snooze and Stop for now start the late-point clock when the parent turned
/// that rule on. The back button does nothing: one of the three answers the
/// alarm, or the longest ring does (DV-7). AlarmGate does the answering.
class AlarmRingScreen extends StatefulWidget {
  const AlarmRingScreen({
    super.key,
    required this.assignment,
    required this.child,
    required this.ringingSince,
    required this.onStart,
    required this.onSnooze,
    required this.onStop,
  });

  final Assignment assignment;
  final RosterChild child;
  final DateTime ringingSince;

  /// Null when it went ahead, or what to tell the child when it cannot.
  final Future<String?> Function() onStart;
  final Future<void> Function() onSnooze;
  final Future<void> Function() onStop;

  @override
  State<AlarmRingScreen> createState() => _AlarmRingScreenState();
}

class _AlarmRingScreenState extends State<AlarmRingScreen> {
  Timer? _tick;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _answer(Future<String?> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    String? problem;
    try {
      problem = await action();
    } catch (_) {
      problem = "That didn't work. Try again.";
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (problem != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final chore = widget.assignment.chore;
    final now = DateTime.now();
    final minutes = now.difference(widget.ringingSince).inMinutes;
    final colors = QuestColors.of(context);
    final green = colors.header.first;
    final name = widget.child.name;
    final snoozeMinutes = QuestAlarmService.snoozeFor.inMinutes;

    final quiet = OutlinedButton.styleFrom(
      foregroundColor: Colors.white,
      side: const BorderSide(color: Colors.white70, width: 2),
      minimumSize: const Size(64, 60),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      textStyle: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    );

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: green,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    TimeOfDay.fromDateTime(now).format(context),
                    textAlign: TextAlign.center,
                    style: text.displayMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    minutes == 0 ? 'Ringing now' : 'Ringing for $minutes min',
                    textAlign: TextAlign.center,
                    style: text.bodyLarge?.copyWith(color: Colors.white70),
                  ),
                  const SizedBox(height: 24),
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                      child: AvatarBadge(widget.child.avatar, size: 112),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      name.isEmpty ? 'Time for a quest!' : '$name, it\'s quest time!',
                      textAlign: TextAlign.center,
                      style: text.headlineSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          ChoreIcon(icon: chore.icon, category: chore.category, size: 56),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Text(chore.name, style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _answer(widget.onStart),
                    // White on the green: the one thing on the page to find.
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: green,
                      minimumSize: const Size(64, 72),
                      textStyle: text.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 32),
                    label: const Text('Start the chore'),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy
                              ? null
                              : () => _answer(() async {
                                    await widget.onSnooze();
                                    return null;
                                  }),
                          style: quiet,
                          icon: const Icon(Icons.snooze_rounded),
                          label: Text('Snooze $snoozeMinutes min', textAlign: TextAlign.center),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy
                              ? null
                              : () => _answer(() async {
                                    await widget.onStop();
                                    return null;
                                  }),
                          style: quiet,
                          icon: const Icon(Icons.alarm_off_rounded),
                          label: const Text('Stop for now', textAlign: TextAlign.center),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
