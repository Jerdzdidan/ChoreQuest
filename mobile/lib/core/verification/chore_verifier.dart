import '../models/chore.dart';

/// What the photo checker made of one picture.
class Verdict {
  const Verdict({this.label, this.confidence, this.modelVersion, this.inferenceMs});

  /// No checker ran. The server sends every such submission to a parent.
  static const none = Verdict();

  /// 'done' or 'not_done'.
  final String? label;

  /// Confidence in [label], from 0 to 1.
  final double? confidence;

  /// Stored with every submission, so Chapter 4 can separate real model
  /// results from anything recorded while this stand-in was in use.
  final String? modelVersion;

  /// Capture-to-result time on the handset. Left null by the stand-in, which
  /// does no real work, so it cannot pollute the performance figures.
  final int? inferenceMs;
}

/// The on-device photo checker. A trained photo model would go behind this
/// same interface; until then there is NoPhotoVerifier.
abstract interface class ChoreVerifier {
  Future<Verdict> verify({required String photoPath, required ChoreTemplate chore});
}

/// No photo model exists, so no photo is judged on the phone: every one
/// reaches a parent. This replaces the stand-in whose result a tester picked
/// in debug builds (QA, 16 December 2026): it was taken for a real check.
class NoPhotoVerifier implements ChoreVerifier {
  const NoPhotoVerifier();

  @override
  Future<Verdict> verify({
    required String photoPath,
    required ChoreTemplate chore,
  }) async =>
      Verdict.none;
}
