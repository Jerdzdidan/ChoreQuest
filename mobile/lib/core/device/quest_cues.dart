import 'dart:async';

import 'package:flutter/services.dart';

/// A signal a child can hear and feel while the phone is strapped on, with
/// its screen out of sight (CueChannel.kt).
enum QuestCue {
  /// The phone recognises the chore: the ring has started to fill.
  seen,

  /// Done is on the screen.
  done,
}

/// Buzzes and beeps [cue]. A phone that cannot do either stays quiet; the
/// screen says the same.
void playQuestCue(QuestCue cue) {
  unawaited(const MethodChannel('com.chorequest/cues').invokeMethod<void>(cue.name).catchError((_) {}));
}
