import 'package:confetti/confetti.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/child_progress.dart';
import '../../core/models/chore.dart';
import '../../core/models/submission.dart';
import '../../shared/format.dart';
import '../../shared/theme.dart';
import 'child_providers.dart';
import 'live_camera_screen.dart';
import 'reward_callouts.dart';
import 'submission_sender.dart';

/// What happened to the finished quest, told gently.
///
/// A quest session is usually "Sent to your grown-up!", and the XP, the
/// minutes and the confetti come when the grown-up says yes (LS-10). Only
/// when the server approved it at once, on strong evidence for a chore
/// switched on for that, does the celebration come here. Anything sent back
/// is a gentle request to try again, never a failure.
class SubmissionResultScreen extends ConsumerWidget {
  const SubmissionResultScreen({
    super.key,
    required this.assignment,
    required this.outcome,
    this.progressBefore,
    this.fromSession = false,
    this.alarmToken,
  });

  final Assignment assignment;
  final SendOutcome outcome;

  /// A live quest session rather than an older single photo.
  final bool fromSession;

  /// The quest was started from its alarm (QuestSessionScreen.alarmToken):
  /// leaving this page goes to the phone's home screen, not into the app.
  final String? alarmToken;

  /// The child's progress just before the photo was sent, to tell what an
  /// approval unlocked. Null when it had not loaded.
  final ChildProgress? progressBefore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    final status = switch (outcome) {
      Sent(:final submission) => submission.status,
      _ => null,
    };

    final colors = QuestColors.of(context);
    final (icon, colour, title, message) = switch (outcome) {
      Sent() when status == SubmissionStatus.approved => (
          Icons.celebration_rounded,
          colors.done,
          'You did it!',
          'Your screen time went up.',
        ),
      Sent() when status == SubmissionStatus.rejected => (
          Icons.image_search_rounded,
          colors.saved.ink,
          "Let's try that quest again",
          "It's hard to see that it's finished. Try again, or ask a grown-up to check it.",
        ),
      Sent() when fromSession => (
          Icons.send_rounded,
          colors.waiting,
          'Sent to your grown-up!',
          "Great job! When they say yes, you'll get your reward.",
        ),
      Sent() => (
          Icons.hourglass_top_rounded,
          colors.waiting,
          'Great job!',
          'A grown-up will look at your quest soon.',
        ),
      Refused(:final message) => (
          Icons.info_rounded,
          scheme.primary,
          'This quest was not sent',
          message,
        ),
      // Why it did not get through is for a grown-up. What the child needs to
      // know is that the quest is safe and nothing more needs doing.
      Queued() => (
          Icons.cloud_upload_rounded,
          colors.saved.ink,
          'Your quest is saved',
          'It will send to your grown-up by itself when the phone is online again.',
        ),
    };

    final balance = status == SubmissionStatus.approved
        ? ref.watch(balanceProvider)
        : null;
    final current =
        balance != null && balance.hasValue ? balance.requireValue : null;

    final approved = status == SubmissionStatus.approved;
    final progressAfter = approved ? ref.watch(progressProvider).value : null;

    final fromAlarm = alarmToken != null;
    void leave() => fromAlarm ? leaveQuestFromAlarm(context, ref) : Navigator.of(context).pop();

    final page = Scaffold(
      body: Stack(
        children: [
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 132,
                        height: 132,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colour.withValues(alpha: 0.14),
                        ),
                        child: Icon(icon, size: 76, color: colour),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(message, textAlign: TextAlign.center, style: text.titleMedium),
                    if (current != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        'You have ${formatMinutes(current.spendableMinutes)} of screen time.',
                        textAlign: TextAlign.center,
                        style: text.titleLarge?.copyWith(color: colour),
                      ),
                      if (current.earningBlocked)
                        Text(
                          "That's all the screen time you can earn for now.",
                          textAlign: TextAlign.center,
                          style: text.bodyMedium,
                        ),
                    ],
                    if (approved) ...[
                      const SizedBox(height: 20),
                      RewardCallouts(
                        difficulty: assignment.chore.difficulty,
                        before: progressBefore,
                        after: progressAfter,
                      ),
                    ],
                    const SizedBox(height: 32),
                    if (status == SubmissionStatus.rejected) ...[
                      FilledButton.icon(
                        onPressed: () => Navigator.of(context).pushReplacement(
                          MaterialPageRoute(
                            builder: (_) => QuestSessionScreen(assignment: assignment, alarmToken: alarmToken),
                          ),
                        ),
                        icon: const Icon(Icons.replay_rounded),
                        label: const Text('Try the quest again'),
                      ),
                      const SizedBox(height: 12),
                    ],
                    OutlinedButton(
                      onPressed: leave,
                      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 52)),
                      child: Text(fromAlarm ? 'Close' : 'Back to my quests'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Over the page, never in the way of it: taps pass straight
          // through to the buttons.
          if (approved) const Positioned.fill(child: _Celebration()),
        ],
      ),
    );
    if (!fromAlarm) return page;
    // Started from its alarm: the back button goes to the home screen too.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) leave();
      },
      child: page,
    );
  }
}

/// A short burst of confetti for an approved photo, and only for that.
///
/// Purely decorative: it takes no taps, says nothing to a screen reader, and
/// holds nothing up, so the child can go straight back to their quests. It
/// does not play at all for someone who has turned animations off.
class _Celebration extends StatefulWidget {
  const _Celebration();

  @override
  State<_Celebration> createState() => _CelebrationState();
}

class _CelebrationState extends State<_Celebration> {
  final _controller = ConfettiController(
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || MediaQuery.of(context).disableAnimations) return;
      _controller.play();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConfettiWidget(
            confettiController: _controller,
            blastDirectionality: BlastDirectionality.explosive,
            emissionFrequency: 0.1,
            numberOfParticles: 16,
            minBlastForce: 8,
            maxBlastForce: 28,
            gravity: 0.3,
            colors: QuestColors.of(context).confetti,
          ),
        ),
      ),
    );
  }
}
