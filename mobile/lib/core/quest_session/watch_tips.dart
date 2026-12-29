import 'dart:typed_data';

/// What to tell a child whose quest the phone is not seeing.
enum WatchTip {
  /// The picture is too dark to make anything out.
  tooDark,

  /// Nothing like the chore for longer still, and most of it looked like one
  /// other chore.
  anotherChore,

  /// Nothing like the chore for a while: most often the phone looks past the
  /// child's hands.
  showHands,
}

/// Works out when a child needs a hint, and which: only after [patience]
/// without a moment that looked like the chore, so a child who is doing fine
/// is never talked at. In the dark the wait is shorter, since no movement
/// will be seen until there is light. For another chore it is longer, and most
/// moments must have looked like the same one: sooner, or with any chores, one
/// child in five who was at the right chore would have been told it was not.
///
/// Pure: times and pictures are handed in.
class WatchTips {
  WatchTips({
    this.patience = const Duration(seconds: 12),
    this.patienceInTheDark = const Duration(seconds: 4),
    this.patienceForAnother = const Duration(seconds: 20),
    this.dark = 40,
  });

  final Duration patience;
  final Duration patienceInTheDark;
  final Duration patienceForAnother;

  /// The mean brightness, out of 255, under which a picture is too dark.
  final double dark;

  Duration? _since;
  double? _brightness;

  // Since the last moment that looked like the chore: how many did not, and
  // how many of those looked like each other chore, by its model class.
  var _missed = 0;
  final _others = <int, int>{};

  /// One frame's small grey picture (lumaThumbnail). A few seconds of them
  /// are averaged, so one dark moment says nothing.
  void frame(Uint8List thumbnail, Duration at) {
    _since ??= at;
    if (thumbnail.isEmpty) return;
    var sum = 0;
    for (final value in thumbnail) {
      sum += value;
    }
    final mean = sum / thumbnail.length;
    final before = _brightness;
    _brightness = before == null ? mean : before * 0.9 + mean * 0.1;
  }

  /// A moment that looked like the chore.
  void matched(Duration at) {
    _since = at;
    _missed = 0;
    _others.clear();
  }

  /// A moment that did not; [another]: the class of the other chore it looked
  /// like, if it did.
  void missed({int? another}) {
    _missed++;
    if (another != null) _others[another] = (_others[another] ?? 0) + 1;
  }

  /// The hint for now, or null when there is nothing to say.
  WatchTip? at(Duration now) {
    final since = _since;
    if (since == null) return null;
    final waited = now - since;
    if ((_brightness ?? 255) < dark && waited >= patienceInTheDark) return WatchTip.tooDark;
    if (waited < patience) return null;
    return waited >= patienceForAnother && _others.values.any((times) => times * 2 > _missed)
        ? WatchTip.anotherChore
        : WatchTip.showHands;
  }
}
