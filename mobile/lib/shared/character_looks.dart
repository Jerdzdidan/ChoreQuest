import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'cosmetic_style.dart';

/// Everything a child's character can look like and wear, keyed as the
/// server stores it, one registry per category.
///
/// The character is drawn from the Universal LPC Spritesheet Character
/// Generator's teen body, recoloured and cut by tools/export_character.php
/// into one walk sheet and one idle sheet per piece under assets/character/.
/// Each item's [CosmeticStyle.piece] names its piece there; [CharacterLook]
/// stacks the pieces into the layers to draw.
///
/// Skin, face and hair are who a child is, not rewards: all of them are open
/// from the start and stay off the Reward Track. Clothes, shoes, hats and the
/// brightest hair colours unlock with levels.
const _icons = 'assets/character/icons';

/// Skin tones, lightest first. The keys are the bodies of earlier versions,
/// so a body a child already chose is still theirs.
const bodies = <String, CosmeticStyle>{
  'body_1': CosmeticStyle(title: 'Light', piece: 'light', asset: '$_icons/skin_light.png', background: Color(0xFFFFE3CC)),
  'body_2': CosmeticStyle(title: 'Amber', piece: 'amber', asset: '$_icons/skin_amber.png', background: Color(0xFFFFE7B8)),
  'body_5': CosmeticStyle(title: 'Olive', piece: 'olive', asset: '$_icons/skin_olive.png', background: Color(0xFFE3EBC8)),
  'body_6': CosmeticStyle(title: 'Taupe', piece: 'taupe', asset: '$_icons/skin_taupe.png', background: Color(0xFFEDE0D4)),
  'body_3': CosmeticStyle(title: 'Bronze', piece: 'bronze', asset: '$_icons/skin_bronze.png', background: Color(0xFFF4DCC4)),
  'body_4': CosmeticStyle(title: 'Brown', piece: 'brown', asset: '$_icons/skin_brown.png', background: Color(0xFFE8D5C4)),
  'body_7': CosmeticStyle(title: 'Deep brown', piece: 'black', asset: '$_icons/skin_black.png', background: Color(0xFFDCCFC4)),
};

const faces = <String, CosmeticStyle>{
  'face_a': CosmeticStyle(title: 'Face 1', piece: 'a', asset: '$_icons/face_a.png', background: Color(0xFFD5E6F5)),
  'face_b': CosmeticStyle(title: 'Face 2', piece: 'b', asset: '$_icons/face_b.png', background: Color(0xFFF7DEE9)),
};

const hairStyles = <String, CosmeticStyle>{
  'hair_plain': CosmeticStyle(title: 'Short hair', piece: 'plain', asset: '$_icons/hair_plain.png', background: Color(0xFFFFE3CC)),
  'hair_cowlick': CosmeticStyle(title: 'Cowlick', piece: 'cowlick', asset: '$_icons/hair_cowlick.png', background: Color(0xFFD5E6F5)),
  'hair_buzzcut': CosmeticStyle(title: 'Buzz cut', piece: 'buzzcut', asset: '$_icons/hair_buzzcut.png', background: Color(0xFFD9F0CB)),
  'hair_curly': CosmeticStyle(title: 'Curly', piece: 'curly', asset: '$_icons/hair_curly.png', background: Color(0xFFFFF1C2)),
  'hair_afro': CosmeticStyle(title: 'Afro', piece: 'afro', asset: '$_icons/hair_afro.png', background: Color(0xFFF7DEE9)),
  'hair_page': CosmeticStyle(title: 'Mop top', piece: 'page', asset: '$_icons/hair_page.png', background: Color(0xFFE4DDF4)),
  'hair_bob': CosmeticStyle(title: 'Bob', piece: 'bob', asset: '$_icons/hair_bob.png', background: Color(0xFFFFE3CC)),
  'hair_long': CosmeticStyle(title: 'Long hair', piece: 'long', asset: '$_icons/hair_long.png', background: Color(0xFFD5E6F5)),
  'hair_bun': CosmeticStyle(title: 'Bun', piece: 'bun', asset: '$_icons/hair_bun.png', background: Color(0xFFD9F0CB)),
  'hair_ponytail': CosmeticStyle(title: 'Ponytail', piece: 'ponytail', asset: '$_icons/hair_ponytail.png', background: Color(0xFFFFF1C2)),
  'hair_braid': CosmeticStyle(title: 'Braid', piece: 'braid', asset: '$_icons/hair_braid.png', background: Color(0xFFF7DEE9)),
  'hair_princess': CosmeticStyle(title: 'Very long hair', piece: 'princess', asset: '$_icons/hair_princess.png', background: Color(0xFFE4DDF4)),
};

/// Hair colours: no picture, just the colour itself on the tile.
const hairColours = <String, CosmeticStyle>{
  'dye_dark_brown': CosmeticStyle(title: 'Dark brown', piece: 'dark_brown', background: Color(0xFF5A3A28)),
  'dye_black': CosmeticStyle(title: 'Black', piece: 'black', background: Color(0xFF2B2A33)),
  'dye_chestnut': CosmeticStyle(title: 'Chestnut', piece: 'chestnut', background: Color(0xFF8C4A2F)),
  'dye_light_brown': CosmeticStyle(title: 'Light brown', piece: 'light_brown', background: Color(0xFFA9774F)),
  'dye_blonde': CosmeticStyle(title: 'Blonde', piece: 'blonde', background: Color(0xFFE9C46A)),
  'dye_ginger': CosmeticStyle(title: 'Ginger', piece: 'ginger', background: Color(0xFFD2691E)),
  'dye_pink': CosmeticStyle(title: 'Bubblegum pink', piece: 'pink', background: Color(0xFFF08CB4), unlockLevel: 3),
  'dye_blue': CosmeticStyle(title: 'Ocean blue', piece: 'blue', background: Color(0xFF4F7FD8), unlockLevel: 5),
};

/// Tops. The category is still called outfit on the server.
const outfits = <String, CosmeticStyle>{
  'tee_yellow': CosmeticStyle(title: 'Sunny Tee', piece: 'tee_yellow', asset: '$_icons/top_tee_yellow.png', background: Color(0xFFFFF1C2)),
  'tee_blue': CosmeticStyle(title: 'Sky Tee', piece: 'tee_blue', asset: '$_icons/top_tee_blue.png', background: Color(0xFFD5E6F5)),
  'tee_red': CosmeticStyle(title: 'Cherry Tee', piece: 'tee_red', asset: '$_icons/top_tee_red.png', background: Color(0xFFF7DEE9)),
  'tee_green': CosmeticStyle(title: 'Leafy Tee', piece: 'tee_green', asset: '$_icons/top_tee_green.png', background: Color(0xFFD9F0CB), unlockLevel: 2),
  'polo_navy': CosmeticStyle(title: 'Navy Polo', piece: 'polo_navy', asset: '$_icons/top_polo_navy.png', background: Color(0xFFD5E6F5), unlockLevel: 2),
  'tank_sky': CosmeticStyle(title: 'Beach Tank Top', piece: 'tank_sky', asset: '$_icons/top_tank_sky.png', background: Color(0xFFD5EEF5), unlockLevel: 3),
  'overalls_blue': CosmeticStyle(title: 'Denim Overalls', piece: 'overalls_blue', asset: '$_icons/top_overalls_blue.png', background: Color(0xFFD5E6F5), unlockLevel: 3),
  'polo_orange': CosmeticStyle(title: 'Orange Polo', piece: 'polo_orange', asset: '$_icons/top_polo_orange.png', background: Color(0xFFFFE3CC), unlockLevel: 4),
  'sweater_teal': CosmeticStyle(title: 'Teal Sweater', piece: 'sweater_teal', asset: '$_icons/top_sweater_teal.png', background: Color(0xFFD5F0EA), unlockLevel: 4),
  'cardigan_pink': CosmeticStyle(title: 'Pink Cardigan', piece: 'cardigan_pink', asset: '$_icons/top_cardigan_pink.png', background: Color(0xFFF7DEE9), unlockLevel: 5),
  'overalls_red': CosmeticStyle(title: 'Farmer Overalls', piece: 'overalls_red', asset: '$_icons/top_overalls_red.png', background: Color(0xFFFFE3CC), unlockLevel: 5),
  'sweater_purple': CosmeticStyle(title: 'Purple Sweater', piece: 'sweater_purple', asset: '$_icons/top_sweater_purple.png', background: Color(0xFFE4DDF4), unlockLevel: 6),
  'overalls_green': CosmeticStyle(title: 'Garden Overalls', piece: 'overalls_green', asset: '$_icons/top_overalls_green.png', background: Color(0xFFD9F0CB), unlockLevel: 6),
  'leather_armor': CosmeticStyle(title: 'Explorer Armor', piece: 'leather_armor', asset: '$_icons/top_leather_armor.png', background: Color(0xFFFFE3CC), unlockLevel: 7),
  'legion_armor': CosmeticStyle(title: 'Hero Armor', piece: 'legion_armor', asset: '$_icons/top_legion_armor.png', background: Color(0xFFF7DEE9), unlockLevel: 8),
  'knight_armor': CosmeticStyle(title: 'Knight Armor', piece: 'knight_armor', asset: '$_icons/top_knight_armor.png', background: Color(0xFFE4E7EA), unlockLevel: 9),
  'golden_armor': CosmeticStyle(title: 'Golden Armor', piece: 'golden_armor', asset: '$_icons/top_golden_armor.png', background: Color(0xFFFFF1C2), unlockLevel: 10),
};

const bottoms = <String, CosmeticStyle>{
  'pants_blue': CosmeticStyle(title: 'Blue Jeans', piece: 'pants_blue', asset: '$_icons/bottom_pants_blue.png', background: Color(0xFFD5E6F5)),
  'shorts_navy': CosmeticStyle(title: 'Navy Shorts', piece: 'shorts_navy', asset: '$_icons/bottom_shorts_navy.png', background: Color(0xFFD5E6F5)),
  'skirt_pink': CosmeticStyle(title: 'Pink Skirt', piece: 'skirt_pink', asset: '$_icons/bottom_skirt_pink.png', background: Color(0xFFF7DEE9)),
  'pants_black': CosmeticStyle(title: 'Black Pants', piece: 'pants_black', asset: '$_icons/bottom_pants_black.png', background: Color(0xFFE4E7EA), unlockLevel: 2),
  'leggings_gray': CosmeticStyle(title: 'Gray Leggings', piece: 'leggings_gray', asset: '$_icons/bottom_leggings_gray.png', background: Color(0xFFE4E7EA), unlockLevel: 2),
  'shorts_red': CosmeticStyle(title: 'Red Shorts', piece: 'shorts_red', asset: '$_icons/bottom_shorts_red.png', background: Color(0xFFF7DEE9), unlockLevel: 3),
  'cuffed_tan': CosmeticStyle(title: 'Explorer Pants', piece: 'cuffed_tan', asset: '$_icons/bottom_cuffed_tan.png', background: Color(0xFFFFE7B8), unlockLevel: 4),
  'pants_brown': CosmeticStyle(title: 'Brown Pants', piece: 'pants_brown', asset: '$_icons/bottom_pants_brown.png', background: Color(0xFFFFE3CC), unlockLevel: 5),
  'skirt_purple': CosmeticStyle(title: 'Purple Skirt', piece: 'skirt_purple', asset: '$_icons/bottom_skirt_purple.png', background: Color(0xFFE4DDF4), unlockLevel: 6),
};

const shoes = <String, CosmeticStyle>{
  'shoes_brown': CosmeticStyle(title: 'Brown Shoes', piece: 'shoes_brown', asset: '$_icons/shoes_shoes_brown.png', background: Color(0xFFFFE3CC)),
  'shoes_white': CosmeticStyle(title: 'White Sneakers', piece: 'shoes_white', asset: '$_icons/shoes_shoes_white.png', background: Color(0xFFE4E7EA)),
  'sandals_tan': CosmeticStyle(title: 'Sandals', piece: 'sandals_tan', asset: '$_icons/shoes_sandals_tan.png', background: Color(0xFFFFE7B8), unlockLevel: 2),
  'shoes_black': CosmeticStyle(title: 'Black Shoes', piece: 'shoes_black', asset: '$_icons/shoes_shoes_black.png', background: Color(0xFFE4E7EA), unlockLevel: 3),
  'boots_brown': CosmeticStyle(title: 'Hiking Boots', piece: 'boots_brown', asset: '$_icons/shoes_boots_brown.png', background: Color(0xFFFFE3CC), unlockLevel: 4),
  'boots_black': CosmeticStyle(title: 'Hero Boots', piece: 'boots_black', asset: '$_icons/shoes_boots_black.png', background: Color(0xFFE4E7EA), unlockLevel: 7),
};

/// Hats. "No hat" comes first and is what every child starts with, so a hat
/// can always be taken off.
const headwear = <String, CosmeticStyle>{
  'none': CosmeticStyle(title: 'No hat', emoji: '😀', background: Color(0xFFE4E7EA)),
  'cap_brown': CosmeticStyle(title: 'Adventure Cap', piece: 'cap_brown', asset: '$_icons/hat_cap_brown.png', background: Color(0xFFFFF1C2)),
  'cap_blue': CosmeticStyle(title: 'Blue Cap', piece: 'cap_blue', asset: '$_icons/hat_cap_blue.png', background: Color(0xFFD5E6F5), unlockLevel: 2),
  'holiday_red': CosmeticStyle(title: 'Holiday Hat', piece: 'holiday_red', asset: '$_icons/hat_holiday_red.png', background: Color(0xFFF7DEE9), unlockLevel: 2),
  'cap_feather': CosmeticStyle(title: 'Feather Cap', piece: 'cap_feather', asset: '$_icons/hat_cap_feather.png', background: Color(0xFFFFE3CC), unlockLevel: 3),
  'holiday_green': CosmeticStyle(title: 'Elf Hat', piece: 'holiday_green', asset: '$_icons/hat_holiday_green.png', background: Color(0xFFD9F0CB), unlockLevel: 3),
  'wizard_star': CosmeticStyle(title: 'Star Wizard Hat', piece: 'wizard_star', asset: '$_icons/hat_wizard_star.png', background: Color(0xFFD5E6F5), unlockLevel: 4),
  'bonnie': CosmeticStyle(title: 'Sailor Hat', piece: 'bonnie', asset: '$_icons/hat_bonnie.png', background: Color(0xFFF7DEE9), unlockLevel: 4),
  'tricorne': CosmeticStyle(title: 'Pirate Hat', piece: 'tricorne', asset: '$_icons/hat_tricorne.png', background: Color(0xFFE4E7EA), unlockLevel: 5),
  'cavalier': CosmeticStyle(title: 'Musketeer Hat', piece: 'cavalier', asset: '$_icons/hat_cavalier.png', background: Color(0xFFE4DDF4), unlockLevel: 5),
  'wizard_moon': CosmeticStyle(title: 'Moon Wizard Hat', piece: 'wizard_moon', asset: '$_icons/hat_wizard_moon.png', background: Color(0xFFE4DDF4), unlockLevel: 6),
  'captain': CosmeticStyle(title: 'Captain Hat', piece: 'captain', asset: '$_icons/hat_captain.png', background: Color(0xFFD5E6F5), unlockLevel: 6),
  'viking': CosmeticStyle(title: 'Viking Helmet', piece: 'viking', asset: '$_icons/hat_viking.png', background: Color(0xFFFFE3CC), unlockLevel: 7),
  'norse': CosmeticStyle(title: 'Explorer Helmet', piece: 'norse', asset: '$_icons/hat_norse.png', background: Color(0xFFE4E7EA), unlockLevel: 7),
  'legion_helmet': CosmeticStyle(title: 'Hero Helmet', piece: 'legion_helmet', asset: '$_icons/hat_legion_helmet.png', background: Color(0xFFFFF1C2), unlockLevel: 8),
  'knight_helmet': CosmeticStyle(title: 'Knight Helmet', piece: 'knight_helmet', asset: '$_icons/hat_knight_helmet.png', background: Color(0xFFE4E7EA), unlockLevel: 9),
  'space_helmet': CosmeticStyle(title: 'Space Helmet', piece: 'space_helmet', asset: '$_icons/hat_space_helmet.png', background: Color(0xFFD5E6F5), unlockLevel: 10),
};

/// What every child wears on their head until they choose something else.
const defaultHeadwear = 'none';

/// Keys earlier versions of the app stored for tops and hats that are now
/// drawn differently, and the item each now shows as. A child who wore one
/// still sees their character dressed until they choose again.
const renamedOutfits = <String, String>{
  'rainbow_hoodie': 'sweater_teal',
  'explorer_jacket': 'leather_armor',
  'ninja_outfit': 'sweater_purple',
  'pirate_coat': 'legion_armor',
  'superhero_suit': 'tee_red',
  'space_suit': 'knight_armor',
  'sunny_tee': 'tee_yellow',
  'garden_overalls': 'overalls_green',
  'sailor_shirt': 'polo_navy',
  'baker_apron': 'overalls_red',
  'royal_robe': 'sweater_purple',
  'forest_ranger': 'overalls_green',
  'jungle_vest': 'tank_sky',
  'shadow_cloak': 'sweater_purple',
  'dragon_scale': 'legion_armor',
  'star_mage_robe': 'sweater_purple',
  'champion_armor': 'golden_armor',
};

const renamedHeadwear = <String, String>{
  'adventure_cap': 'cap_brown',
  'ninja_headband': 'cap_blue',
  'pirate_hat': 'tricorne',
  'wizard_hat': 'wizard_star',
  'superhero_mask': 'cap_feather',
  'ranger_hat': 'cap_brown',
  'leaf_crown': 'holiday_green',
  'sea_tiara': 'wizard_moon',
  'eagle_headdress': 'cavalier',
  'sea_knight_helmet': 'legion_helmet',
  'viking_helmet': 'viking',
  'golden_helmet': 'knight_helmet',
  'royal_crown': 'captain',
  'golden_horned_helmet': 'norse',
};

/// Which way the character faces: the rows of every LPC sheet, top to
/// bottom.
enum Facing { up, left, down, right }

/// One character, as pieces of the LPC sheets: what to draw, not what the
/// server stores. Two looks with the same pieces are equal, so a widget can
/// tell when it has new pictures to load.
@immutable
class CharacterLook {
  const CharacterLook({
    required this.skin,
    required this.face,
    required this.hair,
    required this.dye,
    required this.top,
    required this.bottom,
    required this.shoes,
    this.hat,
    this.description = 'Your character',
  });

  final String skin;
  final String face;
  final String hair;
  final String dye;
  final String top;
  final String bottom;
  final String shoes;

  /// Null with no hat on.
  final String? hat;

  /// What a screen reader says for it.
  final String description;

  /// The hair styles drawn in two parts, the back part behind the body.
  static const _hairWithBack = {'ponytail', 'braid', 'princess'};

  /// The layers to draw, bottom to top, each the name of a pair of sheets
  /// under assets/character/: `<name>_walk.png` and `<name>_idle.png`. The
  /// order is the generator's: hair at the back, body, shoes, legs, boots
  /// over the legs, top, head, hair, hat.
  List<String> get layers {
    final boots = shoes.startsWith('boots');
    final hat = this.hat;
    return [
      if (_hairWithBack.contains(hair)) 'hair_${hair}_${dye}_bg',
      'body_$skin',
      if (!boots) 'shoes_$shoes',
      'bottom_$bottom',
      if (boots) 'shoes_$shoes',
      'top_$top',
      'head_${face}_$skin',
      'hair_${hair}_$dye',
      if (hat != null) 'hat_$hat',
    ];
  }

  @override
  bool operator ==(Object other) => other is CharacterLook && listEquals(other.layers, layers);

  @override
  int get hashCode => Object.hashAll(layers);
}
