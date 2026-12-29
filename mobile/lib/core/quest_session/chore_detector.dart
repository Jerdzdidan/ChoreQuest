/// What the movement detector reports about one moment of a quest session
/// (LS-4): how much the last few seconds look like the assigned chore, and
/// whether there was task-like movement at all.
class DetectorSignal {
  const DetectorSignal({
    required this.at,
    required this.targetProbability,
    required this.activity,
    this.movement,
    this.topClass,
    this.targetLeads,
    this.room,
  });

  /// When, counted from the moment the session started.
  final Duration at;

  /// The model's probability that the child is doing the assigned chore, or
  /// one the config says counts as it, as if nobody had told it which chore
  /// that is (GateThresholds.given puts that in).
  final double targetProbability;

  /// How much task-like movement there was, 0 (still) to 1.
  final double activity;

  /// How much the picture itself changed over the last few seconds, 0 to 1:
  /// next to nothing for a phone nobody wears or holds. Null when the
  /// detector does not say.
  final double? movement;

  /// The class the model thought most likely, for the evidence; null when
  /// the detector does not say.
  final int? topClass;

  /// Whether the assigned chore was the model's top guess, ahead of every
  /// other chore and of "not doing a chore"; null when the detector does
  /// not say.
  final bool? targetLeads;

  /// The room the model thought it saw (bedroom, kitchen, outdoor, study or
  /// other); null when the detector does not say.
  final String? room;
}

/// Turns what the camera sees into [DetectorSignal]s for the session.
///
/// The real one (LS-5) runs the CNN on every frame and the LSTM about once a
/// second; with no model there is NoModelDetector, and the session runs
/// manual.
abstract class ChoreDetector {
  /// False when no model could be loaded: the session then runs manual and
  /// the parent is told (LS-5).
  bool get available;

  /// The model's name and version, for the evidence.
  String get version;

  /// The mean time the model took per frame so far, in milliseconds, for the
  /// evidence; null when it does not measure.
  int? get meanModelMs;

  /// Whether it wants camera frames at all. A detector with no model needs
  /// none, so no frame is prepared for it.
  bool get needsFrames;

  /// One signal at a time, in order, until [stop].
  Stream<DetectorSignal> get signals;

  /// The model's class for the chore with this catalogue key, found by the
  /// key in the model's own class list rather than taken from the number
  /// the server sends, so a catalogue older or newer than the model can
  /// never point it at another chore's output (QA, 6 December 2026). Null
  /// when the model does not know the chore, or knows it only as "not
  /// doing a chore": the quest then goes to the parent.
  int? classFor(String choreKey);

  /// The other way round: the catalogue key of the chore a class was learned
  /// from; null for "not doing a chore" and for a class it does not have.
  String? choreFor(int modelClass);

  /// Starts watching for the chore with this class. [alsoCounts] are the
  /// classes that count as doing it too, because they are a part of it.
  Future<void> start({required int targetClass, Set<int> alsoCounts = const {}});

  /// One camera frame, prepared as the model takes it (LS-3), at [at] into
  /// the session. A detector still busy with the last frame drops this one:
  /// frames are never queued.
  void addFrame(List<double> frame, Duration at);

  /// The CNN's embedding of a single prepared frame, for the scene change
  /// between Before and After; null when the detector has none.
  Future<List<double>?> embed(List<double> frame);

  Future<void> stop();
}
