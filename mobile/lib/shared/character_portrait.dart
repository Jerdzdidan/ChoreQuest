import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'avatars.dart';
import 'character_looks.dart';
import 'cosmetic_style.dart';
import 'lpc_character.dart';
import 'pet_sprite.dart';

/// The child's character, dressed in what they are wearing and breathing,
/// with their pet beside them, on the soft colour of the animal they sign in
/// with.
///
/// The character is the LPC paper doll (LpcCharacter): every piece is a sheet
/// of the same frames, so the layers line up with no offsets to get wrong.
/// The pet is not worn: it stands beside the character on the same ground
/// line.
class CharacterPortrait extends StatelessWidget {
  const CharacterPortrait({
    super.key,
    required this.avatar,
    required this.look,
    required this.pet,
    this.size = 180,
  });

  /// The animal the child signs in with. The character is a separate figure;
  /// the animal's colour is the soft tint behind it.
  final String avatar;
  final CharacterLook look;

  /// Null when the child has no pet with them.
  final CosmeticStyle? pet;
  final double size;

  @override
  Widget build(BuildContext context) {
    final pet = this.pet;
    final ground = size * 0.04;

    // The frame is bigger than the character in it: sized so the character
    // stands 88% of the portrait's height, feet on the ground line.
    final frame = size * 0.88 / LpcCharacter.height;
    final middle = size * 0.5;
    final characterHeight = frame * LpcCharacter.height;

    return Semantics(
      label: [
        look.description,
        if (pet != null) 'with ${pet.title}',
      ].join(' '),
      child: ExcludeSemantics(
        child: SizedBox(
          width: size * 1.35,
          height: size,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: middle - size * 0.4,
                top: size * 0.12,
                child: Container(
                  width: size * 0.8,
                  height: size * 0.8,
                  decoration: BoxDecoration(
                    color: avatarFor(avatar).background,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Positioned(
                left: middle - frame / 2,
                top: size - ground - frame * LpcCharacter.feet,
                child: LpcCharacter(look: look, size: frame),
              ),
              if (pet != null)
                Positioned(
                  right: 0,
                  bottom: ground,
                  child: AnimatedPet(
                    style: pet,
                    // As tall as it is beside the character, no wider than
                    // the space beside it.
                    height: pet.sprite == null
                        ? size * 0.36
                        : math.min(
                            characterHeight * pet.sprite!.height,
                            size * 0.45 * pet.sprite!.frameHeight / pet.sprite!.frameWidth,
                          ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
