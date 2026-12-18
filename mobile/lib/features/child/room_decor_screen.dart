import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/models/cosmetics.dart';
import '../../core/session/session.dart';
import '../../core/session/session_controller.dart';
import '../../shared/character_looks.dart';
import '../../shared/cosmetic_style.dart';
import '../../shared/inline_error.dart';
import '../../shared/leveling.dart';
import '../../shared/pets.dart';
import '../../shared/theme.dart';
import 'category_row.dart';
import 'child_providers.dart';
import 'room_life.dart';
import 'wardrobe.dart';

/// The child's room: one scene with seven places to decorate, each swapped
/// from what the child has unlocked: the picture on the wall, the curtains
/// round the window, a lamp, a seat, a big piece of furniture, the rug and a
/// plant. The child's character and pet live in it, walking about and
/// talking when tapped.
///
/// The fixed-slot room the plan settled on, not a tile map. What is chosen is
/// saved on the server (U7), so the room looks the same next time.
class RoomDecorScreen extends ConsumerStatefulWidget {
  const RoomDecorScreen({super.key});

  @override
  ConsumerState<RoomDecorScreen> createState() => _RoomDecorScreenState();
}

class _RoomDecorScreenState extends ConsumerState<RoomDecorScreen> {
  String? _busy;
  String? _error;

  Future<void> _place(CosmeticCategory slot, String key) async {
    setState(() {
      _busy = '${slot.name}:$key';
      _error = null;
    });
    try {
      await ref.read(wardrobeProvider.notifier).equip(slot, key);
    } on ApiRejected catch (e) {
      if (mounted) setState(() => _error = e.errorFor('key') ?? e.message);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final progress = ref.watch(progressProvider);
    final level = progress.hasValue ? levelFor(progress.requireValue.xp).level : 1;
    final loaded = ref.watch(wardrobeProvider);
    final wardrobe = loaded.value;
    final error = _error;

    CosmeticStyle inSlot(CosmeticCategory slot) => wornStyle(wardrobe, slot);

    return Scaffold(
      appBar: AppBar(title: const Text('My room')),
      // The room stays in view above the choices, so a child sees each
      // change as they make it (QA, 18 December 2026). It takes at most
      // 40% of the screen's height, leaving room for the choices.
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.4),
              child: Center(
                child: RoomScene(
                  furniture: (
                    wall: inSlot(CosmeticCategory.wall),
                    curtain: inSlot(CosmeticCategory.curtain),
                    lamp: inSlot(CosmeticCategory.lamp),
                    seat: inSlot(CosmeticCategory.seat),
                    appliance: inSlot(CosmeticCategory.appliance),
                    rug: inSlot(CosmeticCategory.rug),
                    plant: inSlot(CosmeticCategory.plant),
                  ),
                  life: (
                    look: lookOf(wardrobe),
                    petKey: wardrobe == null ? defaultPet : wornIn(wardrobe, CosmeticCategory.pet),
                    name: switch (ref.watch(sessionProvider)) {
                      AsyncData(value: final ChildSession s) => s.name.split(' ').first,
                      _ => null,
                    },
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => ref.refresh(wardrobeProvider.future),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                children: [
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    InlineError(error),
                  ],
                  if (loaded.hasError && wardrobe == null) ...[
                    const SizedBox(height: 12),
                    const InlineError("Couldn't load your things. Pull down to try again."),
                  ],
                  for (final (slot, title) in const [
                    (CosmeticCategory.wall, 'Wall art'),
                    (CosmeticCategory.curtain, 'Curtains'),
                    (CosmeticCategory.lamp, 'Lamps'),
                    (CosmeticCategory.seat, 'Seats'),
                    (CosmeticCategory.appliance, 'Furniture'),
                    (CosmeticCategory.rug, 'Rugs'),
                    (CosmeticCategory.plant, 'Plants'),
                  ]) ...[
                    const SizedBox(height: 16),
                    Text(title, style: text.titleMedium),
                    const SizedBox(height: 6),
                    CategoryRow(
                      category: slot,
                      level: level,
                      wardrobe: wardrobe,
                      busy: _busy,
                      onWear: (key) => _place(slot, key),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What is in the room's seven places.
typedef RoomFurniture = ({
  CosmeticStyle wall,
  CosmeticStyle curtain,
  CosmeticStyle lamp,
  CosmeticStyle seat,
  CosmeticStyle appliance,
  CosmeticStyle rug,
  CosmeticStyle plant,
});

/// Who lives in the room: the child's character as dressed, and their pet.
typedef RoomLifeLooks = ({CharacterLook look, String petKey, String? name});

/// The room itself, laid out in room pixels, the furniture art's own pixels,
/// on a 256 x 192 floor plan scaled to the width it is given. Along the back
/// wall, left to right: a lamp, the seat with the picture above it, the
/// window in its curtains, and the big furniture. On the floor, the rug, and
/// in the front corner the plant, drawn over anyone walking behind it.
///
/// Every item stands on its bottom edge at its own size, so a sofa is wider
/// than a stool and a fridge taller than a lamp, as they are drawn. Only a
/// very tall item (the holiday tree) is shrunk to fit under the ceiling.
class RoomScene extends StatelessWidget {
  const RoomScene({super.key, required this.furniture, this.life});

  final RoomFurniture furniture;
  final RoomLifeLooks? life;

  static const width = 256.0;
  static const height = 192.0;

  /// Where the wall meets the floor, and where things against the wall stand.
  static const _skirting = 112.0;
  static const _againstWall = 116.0;

  @override
  Widget build(BuildContext context) {
    final life = this.life;
    final f = furniture;

    return AspectRatio(
      aspectRatio: width / height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: LayoutBuilder(
          builder: (context, box) {
            final s = box.maxWidth / width;
            return Stack(
              children: [
                Positioned.fill(
                  child: Semantics(
                    label: 'Your room: the ${f.wall.title} on the wall, ${f.curtain.title} at the window, '
                        'the ${f.lamp.title}, the ${f.seat.title}, the ${f.appliance.title}, '
                        'the ${f.rug.title} on the floor and the ${f.plant.title} in the corner',
                    child: ExcludeSemantics(child: _back(context, s)),
                  ),
                ),
                if (life != null)
                  Positioned.fill(
                    child: RoomLife(scale: s, look: life.look, petKey: life.petKey, name: life.name),
                  ),
                // The plant is nearest the front, over anyone behind it.
                _standing(f.plant, s, centreX: 22, base: 190, tallest: 70, widest: 40, ignorePointer: true),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _back(BuildContext context, double s) {
    final f = furniture;
    final room = QuestColors.of(context).room;

    return Stack(
      children: [
        Positioned.fill(child: CustomPaint(painter: _WallAndFloor(room: room, scale: s, skirting: _skirting))),
        // The window, framed by its curtains.
        _window(f.curtain, s, centreX: 162, top: 22),
        // The picture above the seat.
        _hung(f.wall, s, centreX: 84, middle: 48),
        _standing(f.lamp, s, centreX: 20, base: _againstWall, tallest: 60, widest: 36),
        _standing(f.seat, s, centreX: 84, base: _againstWall, tallest: 48),
        _standing(f.appliance, s, centreX: 222, base: _againstWall, tallest: 92, widest: 66),
        // The rug, flat in the middle of the floor.
        _rug(f.rug, s),
      ],
    );
  }

  /// [item] standing on [base], centred on [centreX], shrunk only if taller
  /// than [tallest] or wider than [widest].
  Widget _standing(
    CosmeticStyle item,
    double s, {
    required double centreX,
    required double base,
    required double tallest,
    double widest = 100,
    bool ignorePointer = false,
  }) =>
      _Placed(
        asset: item.asset!,
        scale: s,
        box: Rect.fromLTRB(centreX - widest / 2, base - tallest, centreX + widest / 2, base),
        alignment: Alignment.bottomCenter,
        ignorePointer: ignorePointer,
      );

  Widget _hung(CosmeticStyle item, double s, {required double centreX, required double middle}) => _Placed(
        asset: item.asset!,
        scale: s,
        box: Rect.fromCenter(center: Offset(centreX, middle), width: 92, height: 56),
        alignment: Alignment.center,
      );

  Widget _rug(CosmeticStyle item, double s) => _Placed(
        asset: item.asset!,
        scale: s,
        box: Rect.fromCenter(center: const Offset(136, 152), width: 132, height: 54),
        alignment: Alignment.center,
      );

  /// The window behind [curtain], sized to its rod: sky through four panes.
  Widget _window(CosmeticStyle curtain, double s, {required double centreX, required double top}) {
    const glass = Rect.fromLTWH(-17, 3, 34, 44);
    return Stack(
      children: [
        Positioned(
          left: (centreX + glass.left) * s,
          top: (top + glass.top) * s,
          width: glass.width * s,
          height: glass.height * s,
          child: CustomPaint(painter: _Window(scale: s)),
        ),
        _Placed(
          asset: curtain.asset!,
          scale: s,
          box: Rect.fromLTWH(centreX - 24, top, 48, 64),
          alignment: Alignment.topCenter,
        ),
      ],
    );
  }
}

/// One room item in its [box] (room pixels), drawn at its own pixel size,
/// [scale] screen pixels to each, and shrunk only if it would not fit.
class _Placed extends StatelessWidget {
  const _Placed({
    required this.asset,
    required this.scale,
    required this.box,
    required this.alignment,
    this.ignorePointer = false,
  });

  final String asset;
  final double scale;
  final Rect box;
  final Alignment alignment;
  final bool ignorePointer;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: box.left * scale,
      top: box.top * scale,
      width: box.width * scale,
      height: box.height * scale,
      child: IgnorePointer(
        ignoring: ignorePointer,
        child: Align(
          alignment: alignment,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: alignment,
            child: Image.asset(
              asset,
              // One picture pixel to one room pixel.
              scale: 1 / scale,
              // Pixel art: crisp edges rather than a blur when it grows.
              filterQuality: FilterQuality.none,
              gaplessPlayback: true,
            ),
          ),
        ),
      ),
    );
  }
}

class _WallAndFloor extends CustomPainter {
  _WallAndFloor({required this.room, required this.scale, required this.skirting});

  final ({Color wall, Color floor, Color frame}) room;
  final double scale;
  final double skirting;

  @override
  void paint(Canvas canvas, Size size) {
    final s = scale;
    final floorTop = skirting * s;

    // The wall, a little darker towards the ceiling, with a picture rail.
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, floorTop),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.lerp(room.wall, Colors.black, 0.06)!, room.wall],
        ).createShader(Rect.fromLTWH(0, 0, size.width, floorTop)),
    );
    canvas.drawRect(Rect.fromLTWH(0, 10 * s, size.width, 2 * s), Paint()..color = Color.lerp(room.wall, room.frame, 0.25)!);

    // Floorboards: long planks, their ends staggered row by row.
    canvas.drawRect(Rect.fromLTWH(0, floorTop, size.width, size.height - floorTop), Paint()..color = room.floor);
    final seam = Paint()
      ..color = Color.lerp(room.floor, room.frame, 0.35)!
      ..strokeWidth = math.max(1, s * 0.75);
    const plank = 10.0;
    for (var row = 0; skirting + row * plank < RoomScene.height; row++) {
      final y = (skirting + row * plank) * s;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), seam);
      for (var x = (row % 3) * 28.0 + 12; x < RoomScene.width; x += 84) {
        canvas.drawLine(Offset(x * s, y), Offset(x * s, y + plank * s), seam);
      }
    }

    // The skirting board where the wall meets the floor.
    canvas.drawRect(Rect.fromLTWH(0, floorTop - 4 * s, size.width, 4 * s), Paint()..color = room.frame);
    canvas.drawRect(
      Rect.fromLTWH(0, floorTop - 4 * s, size.width, s),
      Paint()..color = Color.lerp(room.frame, Colors.white, 0.25)!,
    );
  }

  @override
  bool shouldRepaint(_WallAndFloor old) => old.room != room || old.scale != scale;
}

class _Window extends CustomPainter {
  _Window({required this.scale});

  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final s = scale;
    final whole = Offset.zero & size;
    const frame = Color(0xFFF7F3EA);
    const shade = Color(0xFFB9B1A2);

    canvas.drawRect(whole, Paint()..color = frame);
    final glass = whole.deflate(2.5 * s);
    canvas.drawRect(
      glass,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF7EC8F2), Color(0xFFCDEBFA)],
        ).createShader(glass),
    );
    // A cloud drifting past, and the panes' cross.
    final cloud = Paint()..color = Colors.white.withValues(alpha: 0.9);
    canvas.drawOval(Rect.fromLTWH(glass.left + 4 * s, glass.top + 8 * s, 12 * s, 5 * s), cloud);
    canvas.drawOval(Rect.fromLTWH(glass.left + 9 * s, glass.top + 6 * s, 9 * s, 6 * s), cloud);
    final bar = Paint()..color = frame;
    canvas.drawRect(Rect.fromCenter(center: glass.center, width: 2 * s, height: glass.height), bar);
    canvas.drawRect(Rect.fromCenter(center: glass.center, width: glass.width, height: 2 * s), bar);
    // The sill.
    canvas.drawRect(Rect.fromLTWH(-2 * s, size.height - 2 * s, size.width + 4 * s, 3 * s), Paint()..color = shade);
  }

  @override
  bool shouldRepaint(_Window old) => old.scale != scale;
}
