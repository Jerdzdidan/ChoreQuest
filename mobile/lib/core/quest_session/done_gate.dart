import 'chore_detector.dart';

/// The numbers the Done gate works to for one chore, from the model config
/// (BE-6), which the calibration script tunes without a new app.
class GateThresholds {
  const GateThresholds({
    required this.minProbability,
    required this.minSeconds,
    required this.gapSeconds,
    this.minActivity = 0.3,
    this.minMovement = 0,
    this.assignedOdds = 1,
    this.choreMustLead = false,
    this.rooms = const [],
    this.alsoCounts = const [],
  });

  /// A moment counts only when the assigned chore, now that it is known to
  /// be the one assigned ([given]), has at least this probability...
  final double minProbability;

  /// ...and sees at least this much task-like movement. Energetic movement
  /// that does not look like the chore never counts, nor does standing still
  /// beside it.
  final double minActivity;

  /// ...and the picture itself moves at least this much, a little more than
  /// a camera's noise: a phone left lying by the sink sees a sink, but
  /// nobody at work.
  final double minMovement;

  /// How many times likelier the chore is than the model takes it to be.
  /// The model learned with every chore about equally often, so each is a
  /// rare thing to it; but this child was given this one, which makes it
  /// about as likely as everything else together. 1 changes nothing.
  final double assignedOdds;

  /// Seconds of matching movement before Done appears.
  final int minSeconds;

  /// A pause up to this long between matching moments (a child fetching the
  /// dustpan) counts as part of the work; a longer one does not count, but
  /// nothing already earned is ever taken away.
  final int gapSeconds;

  /// A moment counts only when the assigned chore is the model's top guess,
  /// ahead of every other chore and of "not doing a chore". Off as a rule:
  /// the child was given this chore, so what matters is whether this is it,
  /// not whether some other chore looks a little more like it.
  final bool choreMustLead;

  /// When not empty, a moment counts only when the model's room guess is
  /// one of these, such as kitchen for a dish chore.
  final List<String> rooms;

  /// The chores, by key, that count as doing this one because they are a
  /// real part of it, not because they look the same: that let washing a mug
  /// pass for washing the fruit. Their probability is added to the chore's
  /// own before the gate sees it.
  final List<String> alsoCounts;

  /// The model's [probability] that this is the chore, put right for a child
  /// who was told to do it: its odds times [assignedOdds].
  /// ml/pipeline.py target_probability.
  double given(double probability) {
    final weighed = probability * assignedOdds;
    return weighed / (weighed + 1 - probability);
  }
}

/// What the gate tells the session.
sealed class GateEvent {
  const GateEvent();
}

/// The first movement that matches the chore: this stops the alarm (DV-6).
class FirstMovement extends GateEvent {
  const FirstMovement(this.at);

  final Duration at;
}

/// How far along the child is, 0 to 1.
class Progress extends GateEvent {
  const Progress(this.fraction, this.activeSeconds);

  final double fraction;
  final double activeSeconds;
}

/// Enough matching movement: Done may appear, and stays.
class DoneAvailable extends GateEvent {
  const DoneAvailable(this.at);

  final Duration at;
}

/// Works out, from the detector's signals, when the child first moves like
/// the chore, how far along they are, and when Done becomes available (LS-6).
///
/// Pure: no clock and no Flutter; each signal carries its own time, so a
/// test can feed it made-up signals and read the answer.
class DoneGate {
  DoneGate(this.thresholds);

  final GateThresholds thresholds;

  Duration? _firstMovement;
  Duration? _lastMatch;
  Duration? _doneAt;
  var _activeSeconds = 0.0;

  // What the evidence summary reports (LS-8).
  var _signals = 0;
  var _probabilitySum = 0.0;
  var _probabilityMax = 0.0;
  Duration _lastAt = Duration.zero;
  final _timeline = <(int, double)>[];
  final _tops = <int, int>{};

  bool get movementSeen => _firstMovement != null;
  bool get doneAvailable => _doneAt != null;
  Duration? get firstMovementAt => _firstMovement;

  /// Seconds of movement that matched the chore so far.
  double get activeSeconds => _activeSeconds;

  /// 0 to 1, reaching 1 when Done is available.
  double get progress => doneAvailable ? 1 : (_activeSeconds / thresholds.minSeconds).clamp(0.0, 1.0);

  double? get meanProbability => _signals == 0 ? null : _probabilitySum / _signals;
  double? get maxProbability => _signals == 0 ? null : _probabilityMax;

  /// The model class that was most often the top guess in the moments that
  /// counted; null before any, or when the detector does not say. It can be
  /// another chore's: the gate asks how likely the assigned chore is, not
  /// whether another is likelier, so a mug washed for "wash the fruit" can
  /// count, and this is what tells the parent (QA, 28 December 2026).
  int? get lookedLike {
    int? most;
    for (final top in _tops.keys) {
      if (most == null || _tops[top]! > _tops[most]!) most = top;
    }
    return most;
  }

  /// The session so far, by the detector's own clock.
  Duration get lastSignalAt => _lastAt;

  /// One point every 5 seconds: (second, probability of the chore).
  List<(int, double)> get timeline => List.unmodifiable(_timeline);

  /// Whether this moment looks like the assigned chore being done. A
  /// detector that does not say how much moved, which chore leads, or which
  /// room it sees, is not held to those rules.
  bool matches(DetectorSignal signal) =>
      thresholds.given(signal.targetProbability) >= thresholds.minProbability &&
      signal.activity >= thresholds.minActivity &&
      (signal.movement ?? double.infinity) >= thresholds.minMovement &&
      (!thresholds.choreMustLead || signal.targetLeads != false) &&
      (thresholds.rooms.isEmpty || signal.room == null || thresholds.rooms.contains(signal.room));

  /// Takes one signal and returns what it changed, in order.
  List<GateEvent> feed(DetectorSignal signal) {
    _record(signal);
    if (!matches(signal)) return const [];
    if (signal.topClass case final top?) _tops[top] = (_tops[top] ?? 0) + 1;

    final events = <GateEvent>[];
    if (_firstMovement == null) {
      _firstMovement = signal.at;
      events.add(FirstMovement(signal.at));
    }

    final last = _lastMatch;
    if (last != null) {
      final gap = signal.at - last;
      if (!gap.isNegative && gap.inMilliseconds <= thresholds.gapSeconds * 1000) {
        _activeSeconds += gap.inMilliseconds / 1000;
      }
    }
    _lastMatch = signal.at;

    if (!doneAvailable) {
      events.add(Progress(progress, _activeSeconds));
      if (_activeSeconds >= thresholds.minSeconds) {
        _doneAt = signal.at;
        events.add(DoneAvailable(signal.at));
      }
    }
    return events;
  }

  void _record(DetectorSignal signal) {
    final probability = thresholds.given(signal.targetProbability);
    _signals++;
    _probabilitySum += probability;
    if (probability > _probabilityMax) _probabilityMax = probability;
    if (signal.at > _lastAt) _lastAt = signal.at;
    final second = signal.at.inSeconds - signal.at.inSeconds % 5;
    if (_timeline.isEmpty || _timeline.last.$1 < second) {
      _timeline.add((second, double.parse(probability.toStringAsFixed(2))));
    }
  }
}
