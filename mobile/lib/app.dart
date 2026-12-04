import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/session/leaving_on_purpose.dart';
import 'core/session/session.dart';
import 'core/session/session_controller.dart';
import 'features/alarm/alarm_gate.dart';
import 'features/app_lock/app_lock_gate.dart';
import 'features/auth/welcome_screen.dart';
import 'features/child/child_home_screen.dart';
import 'features/parent/parent_shell.dart';
import 'shared/theme.dart';

/// The root. Decides which of three worlds the device is in: signed out, a
/// parent's, or a child's.
///
/// The MaterialApp is keyed by who is signed in. When that changes, Flutter
/// discards the entire navigation stack and starts clean, so a PIN screen can
/// never be left sitting on top of a child's freshly opened home, and nothing
/// a parent opened can survive into a child's session on the same phone. The
/// guarantee holds without every sign-in and sign-out remembering to pop
/// routes, which over sixteen slices someone eventually would forget.
///
/// Whoever is signed in is signed out the moment ChoreQuest leaves the
/// screen: sent to the background, switched away from, closed, or the
/// screen turned off. A child's phone left lying around opens on Who are
/// you?, never on a parent's settings. The exception is a screen of
/// Android's that ChoreQuest itself opened (LeavingOnPurpose). Quest alarms
/// keep ringing for every child who signed in here (AlarmGate), and App Lock
/// keeps locking, neither needing anyone signed in.
class ChoreQuestApp extends ConsumerStatefulWidget {
  const ChoreQuestApp({super.key});

  @override
  ConsumerState<ChoreQuestApp> createState() => _ChoreQuestAppState();
}

class _ChoreQuestAppState extends ConsumerState<ChoreQuestApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused || AppLifecycleState.detached:
        if (!leavingOnPurpose.left()) _signOut();
      case AppLifecycleState.resumed:
        if (leavingOnPurpose.backTooLate()) _signOut();
      case AppLifecycleState.inactive || AppLifecycleState.hidden:
        // A permission prompt or the notification shade over ChoreQuest:
        // it has not left.
        break;
    }
  }

  void _signOut() => unawaited(ref.read(sessionProvider.notifier).signOutOnLeaving());

  @override
  Widget build(BuildContext context) {
    final (String identity, Widget home) = switch (ref.watch(sessionProvider)) {
      AsyncData(value: ParentSession(:final id)) => (
          'parent-$id',
          const ParentShell(),
        ),
      AsyncData(value: ChildSession(:final id)) => (
          'child-$id',
          const ChildHomeScreen(),
        ),
      AsyncData(value: SignedOut()) => ('signed-out', const WelcomeScreen()),
      AsyncError() => ('signed-out', const WelcomeScreen()),
      AsyncLoading() => ('restoring', const _Restoring()),
    };

    return MaterialApp(
      key: ValueKey(identity),
      title: 'ChoreQuest',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      // Quest alarms (DV-5) and App Lock (AL-3, AL-6) work whoever is
      // signed in, or no one.
      home: AlarmGate(child: AppLockGate(child: home)),
    );
  }
}

class _Restoring extends StatelessWidget {
  const _Restoring();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}
