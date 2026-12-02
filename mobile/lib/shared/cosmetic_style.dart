import 'package:flutter/material.dart';

/// How one cosmetic looks, and the level that unlocks it.
///
/// Shaped like AvatarStyle and BadgeStyle: each registry (outfits, headwear,
/// pets, room items) maps the key the server stores to one of these, so art,
/// names and levels can change without a migration.
///
/// Until the drawn art arrives, every item shows a placeholder: an emoji on a
/// colour, or just the colour. Setting [asset] swaps in the real picture, and
/// nothing that uses the registry has to change.
class CosmeticStyle {
  const CosmeticStyle({
    required this.title,
    required this.background,
    this.emoji,
    this.asset,
    this.piece,
    this.sprite,
    this.unlockLevel = 1,
    this.retired = false,
  });

  final String title;

  /// Placeholder colour, and the tint behind a transparent picture.
  final Color background;

  /// Placeholder picture. Emoji from Unicode 6, which every Android version
  /// the study includes can draw; null for a plain colour swatch.
  final String? emoji;

  /// A transparent PNG under assets/cosmetics/, once drawn. Null until then.
  /// The icon: what wardrobe tiles, unlock lists and reward callouts show.
  final String? asset;

  /// What the character wears: the name of the piece in the LPC sheets
  /// tools/export_character.php writes to assets/character/, such as
  /// `tee_red` or `amber`. Only the character's own categories have one;
  /// character_looks.dart turns the pieces into the layers to draw.
  final String? piece;

  /// A pet that walks: its frame strips. Only pets have one; a pet without
  /// one is drawn as its [asset] and hops instead of walking.
  final PetSprite? sprite;

  /// The level a child must reach to unlock it. Levels come from
  /// lib/shared/leveling.dart; 1 means from the start.
  final int unlockLevel;

  /// No longer offered: no level unlocks it, and the wardrobe shows it only
  /// to a child who already has it, so nothing a child owns is taken away.
  final bool retired;

  bool unlockedAt(int level) => !retired && unlockLevel <= level;
}

/// A walking pet's pictures, written by tools/export_pets.php: two strips
/// of equal frames side by side, every frame cut to the same box so the feet
/// stay on one line, and every pet facing left as drawn.
class PetSprite {
  const PetSprite({
    required this.walk,
    required this.walkFrames,
    required this.idle,
    required this.idleFrames,
    required this.frameWidth,
    required this.frameHeight,
    required this.height,
  });

  /// The walk cycle strip and its number of frames.
  final String walk;
  final int walkFrames;

  /// Standing still: its strip and number of frames.
  final String idle;
  final int idleFrames;

  /// One frame's size in the strip's own pixels.
  final int frameWidth;
  final int frameHeight;

  /// How tall the pet stands beside the character, as a share of the
  /// character's height: a cat comes up to the knee, a deer to the shoulder.
  final double height;
}

/// A cosmetic's picture: the drawn asset when there is one, otherwise its
/// placeholder.
class CosmeticArt extends StatelessWidget {
  const CosmeticArt(this.style, {super.key, this.size = 64});

  final CosmeticStyle style;
  final double size;

  @override
  Widget build(BuildContext context) {
    final asset = style.asset;
    final emoji = style.emoji;

    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: style.background,
        borderRadius: BorderRadius.circular(size * 0.22),
      ),
      child: asset != null
          ? Image.asset(
              asset,
              width: size * 0.9,
              height: size * 0.9,
              // Pixel art: crisp edges rather than a blur when it grows.
              filterQuality: FilterQuality.none,
            )
          : emoji != null
              ? ExcludeSemantics(
                  child: Text(emoji, style: TextStyle(fontSize: size * 0.5)),
                )
              : null,
    );
  }
}
