import 'package:flutter/material.dart';

import '../../core/models/cosmetics.dart';
import '../../shared/cosmetic_tile.dart';
import '../../shared/cosmetics.dart';
import 'wardrobe.dart';

/// One category's items in a row, worn, open and locked alike.
class CategoryRow extends StatelessWidget {
  const CategoryRow({
    super.key,
    required this.category,
    required this.level,
    required this.wardrobe,
    required this.busy,
    required this.onWear,
  });

  final CosmeticCategory category;
  final int level;
  final Wardrobe? wardrobe;
  final String? busy;
  final ValueChanged<String> onWear;

  @override
  Widget build(BuildContext context) {
    final worn = wardrobe;
    final wearing = worn == null ? defaultKeyFor(category) : wornIn(worn, category);

    // In the order a child earns them: by unlock level, and in registry order
    // within a level, so the default stays first. A retired item shows only
    // to a child who already has it.
    final items = [
      for (final (i, entry) in cosmeticsIn(category).entries.indexed)
        if (!entry.value.retired || entry.key == wearing || (worn?.owns(category, entry.key) ?? false)) (i, entry),
    ]..sort((a, b) {
        final byLevel = a.$2.value.unlockLevel.compareTo(b.$2.value.unlockLevel);
        return byLevel != 0 ? byLevel : a.$1.compareTo(b.$1);
      });

    return SizedBox(
      height: 140,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final (_, entry) in items)
            CosmeticTile(
              style: entry.value,
              state: entry.key == wearing
                  ? TileState.worn
                  : entry.value.unlockedAt(level) || (worn?.owns(category, entry.key) ?? false)
                      ? TileState.open
                      : TileState.locked,
              busy: busy == '${category.name}:${entry.key}',
              onTap: () => onWear(entry.key),
            ),
        ],
      ),
    );
  }
}
