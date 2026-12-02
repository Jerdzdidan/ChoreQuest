import '../core/models/cosmetics.dart';
import 'character_looks.dart';
import 'cosmetic_style.dart';
import 'pets.dart';
import 'room_items.dart';

/// Every cosmetic registry, reached by category.
///
/// The registries hold the unlock levels, beside the level thresholds in
/// leveling.dart; this puts them side by side so the app can work out
/// everything a level unlocks in one place.
Map<String, CosmeticStyle> cosmeticsIn(CosmeticCategory category) =>
    switch (category) {
      CosmeticCategory.body => bodies,
      CosmeticCategory.face => faces,
      CosmeticCategory.hair => hairStyles,
      CosmeticCategory.dye => hairColours,
      CosmeticCategory.outfit => outfits,
      CosmeticCategory.bottom => bottoms,
      CosmeticCategory.shoes => shoes,
      CosmeticCategory.headwear => headwear,
      CosmeticCategory.pet => pets,
      CosmeticCategory.rug => roomItemsIn(RoomSlot.rug),
      CosmeticCategory.wall => roomItemsIn(RoomSlot.wall),
      CosmeticCategory.plant => roomItemsIn(RoomSlot.plant),
      CosmeticCategory.curtain => roomItemsIn(RoomSlot.curtain),
      CosmeticCategory.lamp => roomItemsIn(RoomSlot.lamp),
      CosmeticCategory.seat => roomItemsIn(RoomSlot.seat),
      CosmeticCategory.appliance => roomItemsIn(RoomSlot.appliance),
    };

/// Who a child is rather than what they earn: every skin, face and hair
/// style is open from the start, and none of them is a reward.
bool isIdentity(CosmeticCategory category) => switch (category) {
      CosmeticCategory.body || CosmeticCategory.face || CosmeticCategory.hair => true,
      CosmeticCategory.dye ||
      CosmeticCategory.outfit ||
      CosmeticCategory.bottom ||
      CosmeticCategory.shoes ||
      CosmeticCategory.headwear ||
      CosmeticCategory.pet ||
      CosmeticCategory.rug ||
      CosmeticCategory.wall ||
      CosmeticCategory.plant ||
      CosmeticCategory.curtain ||
      CosmeticCategory.lamp ||
      CosmeticCategory.seat ||
      CosmeticCategory.appliance =>
        false,
    };

/// The registry key a stored [key] stands for now: itself, or for an item
/// earlier versions stored under another name, its new key. Null for a key
/// this version does not know at all.
String? currentKey(CosmeticCategory category, String key) {
  if (cosmeticsIn(category).containsKey(key)) return key;
  return switch (category) {
    CosmeticCategory.outfit => renamedOutfits[key],
    CosmeticCategory.headwear => renamedHeadwear[key],
    _ => null,
  };
}

/// Every item a child at [level] has unlocked, across all categories, in
/// registry order. Deterministic: the same level always unlocks the same
/// items.
List<(CosmeticCategory, String)> cosmeticsUnlockedAt(int level) => [
      for (final category in CosmeticCategory.values)
        for (final entry in cosmeticsIn(category).entries)
          if (entry.value.unlockedAt(level)) (category, entry.key),
    ];

/// What a child at [level] has unlocked that [wardrobe] does not hold yet.
///
/// Never anything to take away: an item recorded at a higher level, or under
/// an older, lower threshold, stays in the wardrobe.
List<(CosmeticCategory, String)> unlocksToRecord(int level, Wardrobe wardrobe) => [
      for (final (category, key) in cosmeticsUnlockedAt(level))
        if (!wardrobe.owns(category, key)) (category, key),
    ];
