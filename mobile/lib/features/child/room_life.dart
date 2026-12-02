import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../shared/character_looks.dart';
import '../../shared/lpc_character.dart';
import '../../shared/pet_sprite.dart';
import '../../shared/pets.dart';

/// The child's character and pet, alive in their room.
///
/// Both start in the middle of the floor, then wander like a game's
/// characters: walk somewhere, stop and look around, walk again. They move
/// the way something with weight does: they speed up from a standstill, ease
/// off as they arrive, and turn to face where they are going. The
/// character's feet step in time with the ground it covers, so they never
/// slide. The pet likes to stay near the character. A tap makes either one
/// stop, turn round and say something in a speech bubble.
///
/// Everything here is measured in room pixels, the LPC art's own pixels, and
/// drawn [scale] screen pixels to one. With the phone's reduce-motion setting
/// on, they stand still in the middle and still talk when tapped.
class RoomLife extends StatefulWidget {
  const RoomLife({
    super.key,
    required this.scale,
    required this.look,
    required this.petKey,
    this.name,
  });

  /// Screen pixels to one room pixel.
  final double scale;
  final CharacterLook look;

  /// The pet's key, or [defaultPet] for none.
  final String petKey;

  /// The child's name, for "Hi, Mia!".
  final String? name;

  /// Where feet can go, in room pixels: the open floor between the furniture
  /// against the wall and the plant in the front corner.
  static const floor = Rect.fromLTRB(44, 128, 236, 182);

  @override
  State<RoomLife> createState() => _RoomLifeState();
}

/// One of the two: where its feet are, how it is moving, what it is doing.
class _Walker {
  _Walker({
    required this.position,
    required this.topSpeed,
    required this.acceleration,
    required this.restFor,
  }) : target = position;

  Offset position;
  Offset velocity = Offset.zero;
  Offset target;

  /// Room pixels a second.
  final double topSpeed;

  /// How quickly it gets up to speed or stops, in room pixels a second each
  /// second.
  final double acceleration;

  double restFor;
  bool travelling = false;
  Facing facing = Facing.down;

  /// How far through the walk cycle its feet are; one is a whole cycle.
  double stride = 0;

  String? saying;
  double sayFor = 0;
  double hop = 0;

  double get speed => velocity.distance;
}

class _RoomLifeState extends State<RoomLife> with SingleTickerProviderStateMixin {
  final _random = math.Random();
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  bool _still = false;

  static const _start = Offset(132, 152);
  final _me = _Walker(position: _start, topSpeed: 34, acceleration: 70, restFor: 1.2);
  final _pet = _Walker(position: _start + const Offset(30, 14), topSpeed: 46, acceleration: 120, restFor: 1.8);

  static const _talkSeconds = 3.0;
  static const _hopSeconds = 0.35;

  /// Ground one walk cycle (eight frames, two steps) covers, in room pixels.
  static const _cycleLength = 30.0;

  /// Below this speed the character stands rather than steps.
  static const _steppingSpeed = 4.0;

  List<String> get _lines => [
        if (widget.name != null) 'Hi, ${widget.name}!',
        'Hello!',
        'How are you?',
        "Let's do a quest!",
        'I love our room!',
        'Did you finish your chores?',
        'High five!',
        "You're awesome!",
        'What should we do next?',
      ];

  bool get _hasPet => widget.petKey != defaultPet;

  @override
  void initState() {
    super.initState();
    _ticker.start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    // A long frame (the app paused, a slow phone) is taken as a short one,
    // so nobody jumps across the room.
    final dt = math.min((elapsed - _last).inMicroseconds / 1e6, 0.05);
    _last = elapsed;
    _step(_me, dt, followMe: false);
    if (_hasPet) {
      _step(_pet, dt, followMe: true);
      _keepApart(_pet, _me, dt);
    }
    setState(() {});
  }

  void _step(_Walker w, double dt, {required bool followMe}) {
    if (w.hop > 0) w.hop = math.max(0, w.hop - dt);

    if (w.saying != null) {
      w.sayFor -= dt;
      if (w.sayFor <= 0) {
        w.saying = null;
        w.restFor = 0.8;
      }
      _brake(w, dt, hard: true);
      return;
    }
    if (_still) {
      w.velocity = Offset.zero;
      return;
    }
    if (!w.travelling) {
      _brake(w, dt, hard: false);
      w.restFor -= dt;
      if (w.restFor <= 0) {
        _pickTarget(w, followMe: followMe);
      } else if (w == _me && w.speed < 1 && _random.nextDouble() < dt * 0.35) {
        // Standing about, it looks around now and then, mostly at you.
        w.facing = const [Facing.down, Facing.down, Facing.left, Facing.right][_random.nextInt(4)];
      }
      return;
    }

    // Arrive: full speed while far, easing down over the last stretch.
    final toTarget = w.target - w.position;
    final distance = toTarget.distance;
    if (distance < 1.5 && w.speed < 10) {
      w.travelling = false;
      w.restFor = 1.2 + _random.nextDouble() * 3;
      return;
    }
    const slowingDistance = 22.0;
    final wanted = toTarget / distance * (w.topSpeed * math.min(1, distance / slowingDistance));
    _steer(w, wanted, dt);
  }

  /// Changes the walker's velocity towards [wanted], no faster than it can.
  void _steer(_Walker w, Offset wanted, double dt) {
    final change = wanted - w.velocity;
    final most = w.acceleration * dt;
    w.velocity += change.distance <= most ? change : change / change.distance * most;
    _move(w, dt);
  }

  void _brake(_Walker w, double dt, {required bool hard}) {
    if (w.speed == 0) return;
    final most = w.acceleration * dt * (hard ? 3 : 1.5);
    w.velocity = w.speed <= most ? Offset.zero : w.velocity - w.velocity / w.speed * most;
    _move(w, dt);
  }

  void _move(_Walker w, double dt) {
    final f = RoomLife.floor;
    final next = w.position + w.velocity * dt;
    w.position = Offset(next.dx.clamp(f.left, f.right).toDouble(), next.dy.clamp(f.top, f.bottom).toDouble());
    w.stride += w.speed * dt / _cycleLength;

    // Face the way it is going, changing only when one way clearly wins, so
    // it does not flicker on a diagonal.
    if (w.speed > _steppingSpeed) {
      final v = w.velocity;
      if (v.dx.abs() > v.dy.abs() * 1.3) {
        w.facing = v.dx > 0 ? Facing.right : Facing.left;
      } else if (v.dy.abs() > v.dx.abs() * 1.3) {
        w.facing = v.dy > 0 ? Facing.down : Facing.up;
      }
    }
  }

  /// The pet gives the character room rather than walking through it.
  void _keepApart(_Walker pet, _Walker me, double dt) {
    final gap = pet.position - me.position;
    final distance = gap.distance;
    const room = 16.0;
    if (distance >= room || distance == 0) return;
    final push = gap / distance * (room - distance) * math.min(1, dt * 6);
    final f = RoomLife.floor;
    final next = pet.position + push;
    pet.position = Offset(next.dx.clamp(f.left, f.right).toDouble(), next.dy.clamp(f.top, f.bottom).toDouble());
  }

  void _pickTarget(_Walker w, {required bool followMe}) {
    final f = RoomLife.floor;
    Offset spot() {
      if (followMe && _random.nextDouble() < 0.6) {
        final side = _random.nextBool() ? 1 : -1;
        return _me.position + Offset(side * (18 + _random.nextDouble() * 20), (_random.nextDouble() - 0.5) * 24);
      }
      return Offset(f.left + _random.nextDouble() * f.width, f.top + _random.nextDouble() * f.height);
    }

    // Somewhere worth walking to, not a shuffle on the spot.
    var target = spot();
    for (var tries = 0; tries < 6 && (target - w.position).distance < 28; tries++) {
      target = spot();
    }
    w.target = Offset(target.dx.clamp(f.left, f.right).toDouble(), target.dy.clamp(f.top, f.bottom).toDouble());
    w.travelling = true;
  }

  void _talk(_Walker w, List<String> lines) {
    setState(() {
      w.saying = lines[_random.nextInt(lines.length)];
      w.sayFor = _talkSeconds;
      w.hop = _hopSeconds;
      w.travelling = false;
      // Turn to the child who tapped.
      if (w == _me) w.facing = Facing.down;
    });
  }

  /// Nearer the front is a little bigger.
  double _depth(_Walker w) {
    final f = RoomLife.floor;
    return 0.94 + 0.12 * (w.position.dy - f.top) / f.height;
  }

  double _hopLift(_Walker w) => w.hop > 0 ? math.sin(w.hop / _hopSeconds * math.pi) : 0;

  @override
  Widget build(BuildContext context) {
    final s = widget.scale;
    final pet = petFor(widget.petKey);

    final frame = 64 * s * _depth(_me);
    final characterHeight = frame * LpcCharacter.height;
    final stepping = _me.speed > _steppingSpeed;
    final meFeet = _me.position * s;

    final petHeight = characterHeight * (pet.sprite?.height ?? 0.3) * _depth(_pet) / _depth(_me);
    final petWidth = AnimatedPet.widthFor(pet, petHeight);
    final petFeet = _pet.position * s;
    final petFacingRight = switch (_pet.facing) {
      Facing.right => true,
      Facing.left => false,
      Facing.up || Facing.down => _petFacedRight,
    };
    _petFacedRight = petFacingRight;

    final me = Positioned(
      left: meFeet.dx - frame / 2,
      top: meFeet.dy - frame * LpcCharacter.feet - _hopLift(_me) * frame * 0.12,
      child: _Tappable(
        label: '${widget.look.description}. Tap to say hello.',
        onTap: () => _talk(_me, _lines),
        child: LpcCharacter(
          look: widget.look,
          size: frame,
          facing: _me.facing,
          walkFrame: stepping ? (_me.stride * 8).floor() % 8 : null,
        ),
      ),
    );

    final petBody = Positioned(
      left: petFeet.dx - petWidth / 2,
      top: petFeet.dy - petHeight * (1 + _hopLift(_pet) * 0.12),
      child: _Tappable(
        label: '${pet.title}. Tap to say hello.',
        onTap: () => _talk(_pet, petSounds(widget.petKey)),
        child: AnimatedPet(
          style: pet,
          height: petHeight,
          walking: _pet.speed > _steppingSpeed,
          facingRight: petFacingRight,
        ),
      ),
    );

    // Back to front: whoever is nearer the front is drawn over the other.
    final bodies = <(double, Widget)>[
      (meFeet.dy, me),
      if (_hasPet) (petFeet.dy, petBody),
    ]..sort((a, b) => a.$1.compareTo(b.$1));

    final roomWidth = 256 * s;
    final headTop = meFeet.dy - frame * (LpcCharacter.feet - LpcCharacter.height);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final (_, body) in bodies) body,
        if (_me.saying case final line?) _bubble(line, meFeet.dx, headTop - 2, roomWidth),
        if (_hasPet)
          if (_pet.saying case final line?) _bubble(line, petFeet.dx, petFeet.dy - petHeight * 1.05, roomWidth),
      ],
    );
  }

  /// The pet's art faces only left or right; going up or down it keeps the
  /// way it last faced.
  bool _petFacedRight = false;

  /// A speech bubble whose tail points down at [x], [top].
  Widget _bubble(String text, double x, double top, double roomWidth) {
    const width = 170.0;
    final left = (x - width / 2).clamp(4.0, math.max(4.0, roomWidth - width - 4)).toDouble();
    return Positioned(
      left: left,
      width: width,
      bottom: 192 * widget.scale - top,
      child: IgnorePointer(
        child: Semantics(
          liveRegion: true,
          label: text,
          child: ExcludeSemantics(child: _SpeechBubble(text: text, tailAt: (x - left) / width)),
        ),
      ),
    );
  }
}

class _Tappable extends StatelessWidget {
  const _Tappable({required this.label, required this.onTap, required this.child});

  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ExcludeSemantics(child: child),
        ),
      );
}

class _SpeechBubble extends StatelessWidget {
  const _SpeechBubble({required this.text, required this.tailAt});

  final String text;

  /// Where along the bubble's width the tail points, 0 to 1.
  final double tailAt;

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF2B2B2B);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.6, end: 1),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutBack,
      builder: (context, scale, child) => Transform.scale(
        scale: scale,
        alignment: Alignment(tailAt * 2 - 1, 1),
        child: child,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: ink, width: 1.5),
              boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 4, offset: Offset(0, 2))],
            ),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: ink),
            ),
          ),
          Align(
            alignment: Alignment(tailAt.clamp(0.1, 0.9) * 2 - 1, 0),
            child: CustomPaint(size: const Size(14, 8), painter: _TailPainter(ink)),
          ),
        ],
      ),
    );
  }
}

class _TailPainter extends CustomPainter {
  const _TailPainter(this.ink);

  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, -1.5)
      ..lineTo(size.width / 2, size.height)
      ..lineTo(size.width, -1.5);
    canvas.drawPath(path, Paint()..color = Colors.white);
    canvas.drawPath(
      path,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_TailPainter oldDelegate) => oldDelegate.ink != ink;
}
