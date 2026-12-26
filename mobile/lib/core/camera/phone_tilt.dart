import 'package:flutter/services.dart';

/// How far the phone is turned from upright, in quarter turns clockwise (0 to
/// 3), from Android's own readings in degrees. The screen is locked upright
/// during a quest, so this is the only thing that knows a phone on a head
/// strap lies on its side.
///
/// A turn is taken up only once the phone is well past halfway to it, so a
/// head tilting to and fro at 45 degrees never flips the picture.
///
/// Pure: readings in, turns out.
class QuarterTurns {
  /// Degrees from the last quarter at which the next one takes over.
  static const _past = 60;

  int _turns = 0;

  int get turns => _turns;

  /// Takes one reading, in degrees clockwise from upright.
  int add(int degrees) {
    final reading = degrees % 360;
    final away = (reading - _turns * 90) % 360;
    final distance = away > 180 ? 360 - away : away;
    if (distance > _past) _turns = ((reading + 45) ~/ 90) % 4;
    return _turns;
  }
}

/// The phone's readings, while someone listens.
Stream<int> phoneTilt() =>
    const EventChannel('com.chorequest/tilt').receiveBroadcastStream().where((degrees) => degrees is int).cast<int>();
