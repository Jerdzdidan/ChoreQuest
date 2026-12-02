import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'cosmetic_style.dart';

/// A pet, alive: its walk cycle while [walking], otherwise standing still and
/// breathing, from the strips tools/export_pets.php writes (PetSprite).
///
/// The art faces left; [facingRight] mirrors it. A pet without strips (the
/// retired round heads) is its picture, hopping while it walks. With the
/// phone's reduce-motion setting on, it stands still on its first frame.
class AnimatedPet extends StatefulWidget {
  const AnimatedPet({
    super.key,
    required this.style,
    required this.height,
    this.walking = false,
    this.facingRight = false,
  });

  final CosmeticStyle style;

  /// How tall it is drawn; the width follows from the frames.
  final double height;
  final bool walking;
  final bool facingRight;

  /// The width [height] gives this pet.
  static double widthFor(CosmeticStyle style, double height) {
    final sprite = style.sprite;
    return sprite == null ? height : height * sprite.frameWidth / sprite.frameHeight;
  }

  @override
  State<AnimatedPet> createState() => _AnimatedPetState();
}

class _AnimatedPetState extends State<AnimatedPet> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  Duration _elapsed = Duration.zero;
  int _frame = 0;
  double _hop = 0;
  bool _still = false;

  // Frames a second: a brisk walk, a slow idle.
  static const _walkFps = 10;
  static const _idleFps = 4;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    if (_still) {
      if (_ticker.isActive) _ticker.stop();
      _frame = 0;
      _hop = 0;
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    _elapsed = elapsed;
    final sprite = widget.style.sprite;
    if (sprite == null) {
      final hop = widget.walking ? (math.sin(elapsed.inMilliseconds / 1000 * math.pi * 5)).abs() : 0.0;
      if ((hop - _hop).abs() > 0.02) setState(() => _hop = hop);
      return;
    }
    final frames = widget.walking ? sprite.walkFrames : sprite.idleFrames;
    final fps = widget.walking ? _walkFps : _idleFps;
    final frame = (_elapsed.inMilliseconds * fps ~/ 1000) % frames;
    if (frame != _frame) setState(() => _frame = frame);
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    final sprite = style.sprite;
    final h = widget.height;

    Widget art;
    if (sprite == null) {
      final asset = style.asset;
      art = Transform.translate(
        offset: Offset(0, -_hop * h * 0.15),
        child: SizedBox(
          width: h,
          height: h,
          child: asset != null
              ? Image.asset(asset, fit: BoxFit.contain, filterQuality: FilterQuality.none)
              : Center(child: Text(style.emoji ?? '', style: TextStyle(fontSize: h * 0.6))),
        ),
      );
    } else {
      final frames = widget.walking ? sprite.walkFrames : sprite.idleFrames;
      final frame = _frame % frames;
      final w = h * sprite.frameWidth / sprite.frameHeight;
      art = SizedBox(
        width: w,
        height: h,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: 0,
            maxWidth: double.infinity,
            child: Transform.translate(
              offset: Offset(-frame * w, 0),
              child: Image.asset(
                widget.walking ? sprite.walk : sprite.idle,
                width: w * frames,
                height: h,
                fit: BoxFit.fill,
                // Pixel art: crisp edges rather than a blur when it grows.
                filterQuality: FilterQuality.none,
                gaplessPlayback: true,
              ),
            ),
          ),
        ),
      );
    }

    return widget.facingRight ? Transform.flip(flipX: true, child: art) : art;
  }
}
