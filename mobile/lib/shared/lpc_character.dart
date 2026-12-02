import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'character_looks.dart';

/// The child's character, drawn from its LPC layers (CharacterLook.layers):
/// one 64 x 64 frame of every layer, stacked, in a [size] square.
///
/// With a [walkFrame] it shows that step of the walk cycle, 0 to 7, so
/// whoever moves the character decides how fast its feet go and they never
/// slide. Without one it stands and breathes on its own, or stands still
/// with the phone's reduce-motion setting on.
///
/// In every frame the feet are on row 62 of the 64, centred across.
class LpcCharacter extends StatefulWidget {
  const LpcCharacter({
    super.key,
    required this.look,
    required this.size,
    this.facing = Facing.down,
    this.walkFrame,
  });

  final CharacterLook look;

  /// The side of the square one frame fills.
  final double size;
  final Facing facing;
  final int? walkFrame;

  /// Where the feet are in a frame, as a share of its side from the top.
  static const feet = 62 / 64;

  /// How tall the character is, from the top of the head to the feet, as a
  /// share of the frame.
  static const height = 50 / 64;

  @override
  State<LpcCharacter> createState() => _LpcCharacterState();
}

class _LpcCharacterState extends State<LpcCharacter> {
  List<ui.Image>? _walk;
  List<ui.Image>? _idle;
  CharacterLook? _loading;
  Timer? _breath;
  int _idleFrame = 0;

  @override
  void initState() {
    super.initState();
    _load(widget.look);
  }

  @override
  void didUpdateWidget(LpcCharacter old) {
    super.didUpdateWidget(old);
    if (old.look != widget.look) _load(widget.look);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _breath?.cancel();
    _breath = null;
    _idleFrame = 0;
    if (!MediaQuery.disableAnimationsOf(context)) {
      // In for a long breath, out for a short one.
      _breath = Timer.periodic(const Duration(milliseconds: 700), (timer) {
        if (widget.walkFrame == null && mounted) {
          setState(() => _idleFrame = timer.tick % 3 == 0 ? 1 : 0);
        }
      });
    }
  }

  @override
  void dispose() {
    _breath?.cancel();
    super.dispose();
  }

  Future<void> _load(CharacterLook look) async {
    _loading = look;
    try {
      final layers = look.layers;
      final walk = await Future.wait([for (final layer in layers) _Sheets.load('assets/character/${layer}_walk.png')]);
      final idle = await Future.wait([for (final layer in layers) _Sheets.load('assets/character/${layer}_idle.png')]);
      // Only the newest look: a slow load must not replace a later one.
      if (!mounted || _loading != look) return;
      setState(() {
        _walk = walk;
        _idle = idle;
      });
    } catch (_) {
      // A missing picture (rootBundle throws an Error for that, not an
      // Exception) leaves the last look showing rather than a blank.
    }
  }

  @override
  Widget build(BuildContext context) {
    final walkFrame = widget.walkFrame;
    final images = walkFrame == null ? _idle : _walk;
    final row = widget.facing.index;
    final column = walkFrame == null ? _idleFrame : 1 + walkFrame % 8;

    return SizedBox.square(
      dimension: widget.size,
      child: images == null
          ? null
          : CustomPaint(
              painter: _FramePainter(
                images: images,
                source: Rect.fromLTWH(column * 64.0, row * 64.0, 64, 64),
              ),
            ),
    );
  }
}

class _FramePainter extends CustomPainter {
  _FramePainter({required this.images, required this.source});

  final List<ui.Image> images;
  final Rect source;

  // Pixel art: each pixel a crisp square however big it is drawn.
  static final _paint = Paint()
    ..filterQuality = FilterQuality.none
    ..isAntiAlias = false;

  @override
  void paint(Canvas canvas, Size size) {
    final target = Offset.zero & size;
    for (final image in images) {
      canvas.drawImageRect(image, source, target, _paint);
    }
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.source != source || !identical(old.images, images);
}

/// The decoded sheets, shared by every character on screen. Holds the most
/// recently used ones, enough for a few looks, so trying on clothes does not
/// keep every sheet ever drawn.
abstract final class _Sheets {
  static const _keep = 72;
  // A map literal keeps insertion order, oldest first.
  static final _cache = <String, Future<ui.Image>>{};

  static Future<ui.Image> load(String asset) {
    final cached = _cache.remove(asset);
    final image = cached ?? _decode(asset);
    _cache[asset] = image;
    while (_cache.length > _keep) {
      _cache.remove(_cache.keys.first);
    }
    return image;
  }

  static Future<ui.Image> _decode(String asset) async {
    try {
      final data = await rootBundle.load(asset);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      return (await codec.getNextFrame()).image;
    } catch (_) {
      _cache.remove(asset);
      rethrow;
    }
  }
}
