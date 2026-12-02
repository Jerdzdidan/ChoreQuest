import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/cosmetics.dart';
import '../../shared/character_looks.dart';
import '../../shared/cosmetic_style.dart';
import '../../shared/cosmetics.dart';
import '../../shared/leveling.dart';
import 'child_providers.dart';
import 'cosmetic_unlocks.dart';

/// The child's cosmetics as the server records them, brought up to date with
/// their level first: whatever the level unlocks is recorded (U6) before the
/// list is read, so a child who has just levelled up can wear the new items
/// straight away.
final wardrobeProvider = AsyncNotifierProvider.autoDispose<WardrobeController, Wardrobe>(
  WardrobeController.new,
);

class WardrobeController extends AsyncNotifier<Wardrobe> {
  @override
  Future<Wardrobe> build() async {
    final api = ref.watch(childApiProvider);
    final progress = await ref.watch(progressProvider.future);
    await CosmeticUnlocks(api).sync(levelFor(progress.xp).level);
    return api.cosmetics();
  }

  /// Puts on an item the child owns. The server keeps one per category and
  /// answers with the whole wardrobe, which replaces what is shown.
  Future<void> equip(CosmeticCategory category, String key) async {
    final wardrobe = await ref.read(childApiProvider).equip(category, key);
    state = AsyncData(wardrobe);
  }
}

/// What a category shows as worn: the item on, or the registry's default when
/// the child has not chosen one or chose something this version no longer
/// knows.
String wornIn(Wardrobe wardrobe, CosmeticCategory category) {
  final key = wardrobe.equippedIn(category);
  return (key == null ? null : currentKey(category, key)) ?? defaultKeyFor(category);
}

String defaultKeyFor(CosmeticCategory category) => cosmeticsIn(category).keys.first;

/// The item [wardrobe] shows in [category]; the defaults while it loads.
CosmeticStyle wornStyle(Wardrobe? wardrobe, CosmeticCategory category) {
  final key = wardrobe == null ? defaultKeyFor(category) : wornIn(wardrobe, category);
  return cosmeticsIn(category)[key] ?? cosmeticsIn(category).values.first;
}

/// The child's character as [wardrobe] dresses it.
CharacterLook lookOf(Wardrobe? wardrobe) {
  CosmeticStyle worn(CosmeticCategory category) => wornStyle(wardrobe, category);
  final top = worn(CosmeticCategory.outfit);
  final bottom = worn(CosmeticCategory.bottom);
  final hat = worn(CosmeticCategory.headwear);

  return CharacterLook(
    skin: worn(CosmeticCategory.body).piece!,
    face: worn(CosmeticCategory.face).piece!,
    hair: worn(CosmeticCategory.hair).piece!,
    dye: worn(CosmeticCategory.dye).piece!,
    top: top.piece!,
    bottom: bottom.piece!,
    shoes: worn(CosmeticCategory.shoes).piece!,
    hat: hat.piece,
    description: [
      'Your character, wearing the ${top.title} and ${bottom.title}',
      if (hat.piece != null) 'and the ${hat.title}',
    ].join(' '),
  );
}
