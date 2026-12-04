/// Whoever is signed in is signed out the moment ChoreQuest leaves the
/// screen (app.dart), except when ChoreQuest itself opened a screen of
/// Android's: a settings page App Lock or the alarms need, or the file
/// picker for alarm music. Those go through [around], and the person comes
/// back signed in, as they left.
///
/// Android says only that the app left, not why, so a leave that comes
/// within a few seconds of opening such a screen is taken to be it. Away
/// longer than [longestAway] signs out on return all the same: a grown-up
/// who opened Settings and walked off has left the phone.
class LeavingOnPurpose {
  LeavingOnPurpose({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  static const _grace = Duration(seconds: 10);
  static const longestAway = Duration(minutes: 5);

  DateTime? _openedAt;
  DateTime? _awaySince;

  /// Opens a screen of Android's through [open].
  Future<T> around<T>(Future<T> Function() open) {
    _openedAt = _now();
    return open();
  }

  /// The app left the screen: whether ChoreQuest sent it.
  bool left() {
    if (_awaySince != null) return true;
    final opened = _openedAt;
    _openedAt = null;
    if (opened == null || _now().difference(opened) > _grace) return false;
    _awaySince = _now();
    return true;
  }

  /// The app is back: whether it was away on purpose for longer than
  /// [longestAway].
  bool backTooLate() {
    final since = _awaySince;
    _awaySince = null;
    _openedAt = null;
    return since != null && _now().difference(since) > longestAway;
  }
}

/// One for the app: the screens that open Android's and the app root share
/// it, and neither has a Riverpod ref where it is needed.
final leavingOnPurpose = LeavingOnPurpose();
