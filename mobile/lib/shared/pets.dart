import 'package:flutter/material.dart';

import 'cosmetic_style.dart';

/// Pets that keep a child's character company, keyed as the server stores
/// them.
///
/// "No pet" comes first and is what every child starts with; Buddy the Dog is
/// open from the start so there is always one to choose. Every pet offered
/// walks: its frame strips come from CC0 sprites on OpenGameArt
/// (tools/art/opengameart-pets), cut by tools/export_pets.php, whose printed
/// frame counts and sizes these must match.
///
/// The panda, penguin, parrot and monkey were Kenney's round animal heads.
/// They are retired, not removed: a child who has one keeps it, and it hops
/// around the room, but no level offers them any more.
const pets = <String, CosmeticStyle>{
  'none': CosmeticStyle(
    title: 'No pet',
    emoji: '🏠',
    background: Color(0xFFE4E7EA),
  ),
  'dog': CosmeticStyle(
    title: 'Buddy the Dog',
    asset: 'assets/cosmetics/pets/dog.png',
    emoji: '🐶',
    background: Color(0xFFE9DCD2),
    sprite: PetSprite(
      walk: 'assets/cosmetics/pets/dog_walk.png',
      walkFrames: 6,
      idle: 'assets/cosmetics/pets/dog_idle.png',
      idleFrames: 2,
      frameWidth: 16,
      frameHeight: 10,
      height: 0.3,
    ),
  ),
  'cat': CosmeticStyle(
    title: 'Whiskers the Cat',
    asset: 'assets/cosmetics/pets/cat.png',
    emoji: '🐱',
    background: Color(0xFFE4E1FF),
    unlockLevel: 2,
    sprite: PetSprite(
      walk: 'assets/cosmetics/pets/cat_walk.png',
      walkFrames: 6,
      idle: 'assets/cosmetics/pets/cat_idle.png',
      idleFrames: 3,
      frameWidth: 19,
      frameHeight: 15,
      height: 0.34,
    ),
  ),
  'rabbit': CosmeticStyle(
    title: 'Hopper the Rabbit',
    asset: 'assets/cosmetics/pets/rabbit.png',
    emoji: '🐰',
    background: Color(0xFFF7DDE8),
    unlockLevel: 3,
    sprite: PetSprite(
      walk: 'assets/cosmetics/pets/rabbit_walk.png',
      walkFrames: 10,
      idle: 'assets/cosmetics/pets/rabbit_idle.png',
      idleFrames: 10,
      frameWidth: 31,
      frameHeight: 25,
      height: 0.34,
    ),
  ),
  'fox': CosmeticStyle(
    title: 'Rusty the Fox',
    asset: 'assets/cosmetics/pets/fox.png',
    emoji: '🍂',
    background: Color(0xFFFFE3CC),
    unlockLevel: 4,
    sprite: PetSprite(
      walk: 'assets/cosmetics/pets/fox_walk.png',
      walkFrames: 8,
      idle: 'assets/cosmetics/pets/fox_idle.png',
      idleFrames: 6,
      frameWidth: 49,
      frameHeight: 32,
      height: 0.46,
    ),
  ),
  'boar': CosmeticStyle(
    title: 'Truffles the Boar',
    asset: 'assets/cosmetics/pets/boar.png',
    emoji: '🐗',
    background: Color(0xFFE9DCD2),
    unlockLevel: 5,
    sprite: PetSprite(
      walk: 'assets/cosmetics/pets/boar_walk.png',
      walkFrames: 8,
      idle: 'assets/cosmetics/pets/boar_idle.png',
      idleFrames: 8,
      frameWidth: 44,
      frameHeight: 28,
      height: 0.42,
    ),
  ),
  'wolf': CosmeticStyle(
    title: 'Misty the Wolf',
    asset: 'assets/cosmetics/pets/wolf.png',
    emoji: '🐺',
    background: Color(0xFFD5E6F5),
    unlockLevel: 6,
    sprite: PetSprite(
      walk: 'assets/cosmetics/pets/wolf_walk.png',
      walkFrames: 8,
      idle: 'assets/cosmetics/pets/wolf_idle.png',
      idleFrames: 1,
      frameWidth: 50,
      frameHeight: 30,
      height: 0.48,
    ),
  ),
  'bear': CosmeticStyle(
    title: 'Bruno the Bear',
    asset: 'assets/cosmetics/pets/bear.png',
    emoji: '🐻',
    background: Color(0xFFFFF1C2),
    unlockLevel: 7,
    sprite: PetSprite(
      walk: 'assets/cosmetics/pets/bear_walk.png',
      walkFrames: 8,
      idle: 'assets/cosmetics/pets/bear_idle.png',
      idleFrames: 12,
      frameWidth: 58,
      frameHeight: 30,
      height: 0.55,
    ),
  ),
  'deer': CosmeticStyle(
    title: 'Maple the Deer',
    asset: 'assets/cosmetics/pets/deer.png',
    emoji: '🌲',
    background: Color(0xFFD7F0C9),
    unlockLevel: 8,
    sprite: PetSprite(
      walk: 'assets/cosmetics/pets/deer_walk.png',
      walkFrames: 8,
      idle: 'assets/cosmetics/pets/deer_idle.png',
      idleFrames: 10,
      frameWidth: 67,
      frameHeight: 51,
      height: 0.85,
    ),
  ),
  'panda': CosmeticStyle(
    title: 'Bamboo the Panda',
    asset: 'assets/cosmetics/pets/panda.png',
    emoji: '🐼',
    background: Color(0xFFFFF1C2),
    unlockLevel: 2,
    retired: true,
  ),
  'penguin': CosmeticStyle(
    title: 'Waddles the Penguin',
    asset: 'assets/cosmetics/pets/penguin.png',
    emoji: '🐧',
    background: Color(0xFFD7F0C9),
    unlockLevel: 4,
    retired: true,
  ),
  'parrot': CosmeticStyle(
    title: 'Chirpy the Parrot',
    asset: 'assets/cosmetics/pets/parrot.png',
    emoji: '🐦',
    background: Color(0xFFD5E6F5),
    unlockLevel: 5,
    retired: true,
  ),
  'monkey': CosmeticStyle(
    title: 'Mango the Monkey',
    asset: 'assets/cosmetics/pets/monkey.png',
    emoji: '🐵',
    background: Color(0xFFE4E1FF),
    unlockLevel: 6,
    retired: true,
  ),
};

/// Every child starts without a pet.
const defaultPet = 'none';

/// The pet for [key], or the default for a key this version does not know.
/// A child who was given the old 'turtle' or 'dragon' before L1 falls back
/// to no pet rather than to a missing picture; the old 'cat' is a cat again.
CosmeticStyle petFor(String key) => pets[key] ?? pets[defaultPet]!;

/// What a pet says when it is tapped in the room.
List<String> petSounds(String key) => switch (key) {
      'dog' => const ['Woof!', 'Woof woof!', 'Let\'s play!'],
      'cat' => const ['Meow!', 'Purr…', 'Mrrow?'],
      'rabbit' => const ['*hop hop*', '*sniff sniff*', 'Carrot?'],
      'fox' => const ['Yip!', '*swishes tail*', 'Hee hee!'],
      'boar' => const ['Oink!', '*snuffle*', 'Snort!'],
      'wolf' => const ['Awoo!', '*wags tail*', 'Arf!'],
      'bear' => const ['Grr… hug?', '*big yawn*', 'Honey?'],
      'deer' => const ['*nods hello*', '*ears twitch*', 'Hi there!'],
      _ => const ['Hi!', '*happy wiggle*'],
    };
