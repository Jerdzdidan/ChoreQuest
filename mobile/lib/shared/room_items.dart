import 'package:flutter/material.dart';

import 'cosmetic_style.dart';

/// The fixed places in a child's room where an item can go. The room is one
/// illustrated scene with these slots, not a free-roam tile map.
enum RoomSlot {
  rug,
  wall,
  plant,
  curtain,
  lamp,
  seat,
  appliance;

  String get label => switch (this) {
        rug => 'Rug',
        wall => 'Wall art',
        plant => 'Plant',
        curtain => 'Curtains',
        lamp => 'Lamp',
        seat => 'Seat',
        appliance => 'Furniture',
      };
}

/// A room item: a cosmetic that belongs in one [slot]. Its [asset] is the
/// item itself, cut from Eliza Wyatt's LPC Revised furniture by
/// tools/export_room.php at the sheet's own pixel size, so the room scene
/// draws every item at one scale and they match each other and the
/// character.
class RoomItemStyle extends CosmeticStyle {
  const RoomItemStyle({
    required this.slot,
    required super.title,
    required String super.asset,
    required super.background,
    super.unlockLevel,
  });

  final RoomSlot slot;
}

const _room = 'assets/room';

/// Everything that can go in a child's room, keyed as the server stores it,
/// grouped by slot and ordered from the start of each slot's list. Every slot
/// has two choices open from level 1. The rugs, pictures and plants keep the
/// keys of the earlier placeholders, redrawn, so what a child placed stays.
const roomItems = <String, RoomItemStyle>{
  // ---- rugs ----
  'rug_star': RoomItemStyle(slot: RoomSlot.rug, title: 'Rainbow Checkers Rug', asset: '$_room/rug_star.png', background: Color(0xFFEBDCCB)),
  'rug_ocean': RoomItemStyle(slot: RoomSlot.rug, title: 'Ocean Swirl Rug', asset: '$_room/rug_ocean.png', background: Color(0xFFD5E6F5)),
  'rug_rainbow': RoomItemStyle(slot: RoomSlot.rug, title: 'Rainbow Rug', asset: '$_room/rug_rainbow.png', background: Color(0xFFF7DEE9), unlockLevel: 2),
  'rug_jungle': RoomItemStyle(slot: RoomSlot.rug, title: 'Jungle Swirl Rug', asset: '$_room/rug_jungle.png', background: Color(0xFFD9F0CB), unlockLevel: 4),
  'rug_rose': RoomItemStyle(slot: RoomSlot.rug, title: 'Rose Swirl Rug', asset: '$_room/rug_rose.png', background: Color(0xFFF7DEE9), unlockLevel: 6),
  'rug_lavender': RoomItemStyle(slot: RoomSlot.rug, title: 'Lavender Swirl Rug', asset: '$_room/rug_lavender.png', background: Color(0xFFE4DDF4), unlockLevel: 8),

  // ---- wall art ----
  'wall_sun': RoomItemStyle(slot: RoomSlot.wall, title: 'Sunny Hills Painting', asset: '$_room/wall_sun.png', background: Color(0xFFFFF1C2)),
  'wall_waterfall': RoomItemStyle(slot: RoomSlot.wall, title: 'Waterfall Painting', asset: '$_room/wall_waterfall.png', background: Color(0xFFD9F0CB)),
  'wall_map': RoomItemStyle(slot: RoomSlot.wall, title: 'Desert Farm Painting', asset: '$_room/wall_map.png', background: Color(0xFFFFE3CC), unlockLevel: 2),
  'wall_sailboat': RoomItemStyle(slot: RoomSlot.wall, title: 'Sailboat Painting', asset: '$_room/wall_sailboat.png', background: Color(0xFFD5E6F5), unlockLevel: 2),
  'wall_superhero': RoomItemStyle(slot: RoomSlot.wall, title: 'Red Sun Poster', asset: '$_room/wall_superhero.png', background: Color(0xFFF7DEE9), unlockLevel: 3),
  'wall_beach': RoomItemStyle(slot: RoomSlot.wall, title: 'Beach Painting', asset: '$_room/wall_beach.png', background: Color(0xFFD5EEF5), unlockLevel: 3),
  'wall_wave': RoomItemStyle(slot: RoomSlot.wall, title: 'Big Wave Painting', asset: '$_room/wall_wave.png', background: Color(0xFFD5E6F5), unlockLevel: 4),
  'wall_space': RoomItemStyle(slot: RoomSlot.wall, title: 'Starry Night Painting', asset: '$_room/wall_space.png', background: Color(0xFFD5DCF5), unlockLevel: 5),
  'wall_blossom': RoomItemStyle(slot: RoomSlot.wall, title: 'Blossom Painting', asset: '$_room/wall_blossom.png', background: Color(0xFFF7DEE9), unlockLevel: 6),
  'wall_poppies': RoomItemStyle(slot: RoomSlot.wall, title: 'Red Flowers Painting', asset: '$_room/wall_poppies.png', background: Color(0xFFFFE3CC), unlockLevel: 7),
  'wall_roses': RoomItemStyle(slot: RoomSlot.wall, title: 'White Roses Painting', asset: '$_room/wall_roses.png', background: Color(0xFFFFF1C2), unlockLevel: 8),
  'wall_galaxy': RoomItemStyle(slot: RoomSlot.wall, title: 'Galaxy Poster', asset: '$_room/wall_galaxy.png', background: Color(0xFFE4DDF4), unlockLevel: 9),

  // ---- plants ----
  'plant_daisy': RoomItemStyle(slot: RoomSlot.plant, title: 'Flower Pot', asset: '$_room/plant_daisy.png', background: Color(0xFFD9F0CB)),
  'plant_leafy_blue': RoomItemStyle(slot: RoomSlot.plant, title: 'Leafy Plant', asset: '$_room/plant_leafy_blue.png', background: Color(0xFFD5E6F5)),
  'plant_cactus': RoomItemStyle(slot: RoomSlot.plant, title: 'Big Fern', asset: '$_room/plant_cactus.png', background: Color(0xFFD7F0C9), unlockLevel: 2),
  'plant_fern_box': RoomItemStyle(slot: RoomSlot.plant, title: 'Fern Planter', asset: '$_room/plant_fern_box.png', background: Color(0xFFFFE3CC), unlockLevel: 3),
  'plant_sunflower': RoomItemStyle(slot: RoomSlot.plant, title: 'Fire Flower', asset: '$_room/plant_sunflower.png', background: Color(0xFFFFE7B8), unlockLevel: 4),
  'plant_leafy_white': RoomItemStyle(slot: RoomSlot.plant, title: 'Leafy Plant, White Pot', asset: '$_room/plant_leafy_white.png', background: Color(0xFFE4E7EA), unlockLevel: 5),
  'plant_bonsai': RoomItemStyle(slot: RoomSlot.plant, title: 'Little Tree', asset: '$_room/plant_bonsai.png', background: Color(0xFFCFE8C0), unlockLevel: 6),
  'plant_rose_tree': RoomItemStyle(slot: RoomSlot.plant, title: 'Rose Tree', asset: '$_room/plant_rose_tree.png', background: Color(0xFFF7DEE9), unlockLevel: 8),

  // ---- curtains, round the window ----
  'curtain_yellow': RoomItemStyle(slot: RoomSlot.curtain, title: 'Sunny Curtains', asset: '$_room/curtain_yellow.png', background: Color(0xFFFFF1C2)),
  'curtain_blue': RoomItemStyle(slot: RoomSlot.curtain, title: 'Blue Curtains', asset: '$_room/curtain_blue.png', background: Color(0xFFD5E6F5)),
  'curtain_red': RoomItemStyle(slot: RoomSlot.curtain, title: 'Red Curtains', asset: '$_room/curtain_red.png', background: Color(0xFFF7DEE9), unlockLevel: 2),
  'curtain_green': RoomItemStyle(slot: RoomSlot.curtain, title: 'Green Curtains', asset: '$_room/curtain_green.png', background: Color(0xFFD9F0CB), unlockLevel: 3),
  'curtain_cream': RoomItemStyle(slot: RoomSlot.curtain, title: 'Cream Curtains', asset: '$_room/curtain_cream.png', background: Color(0xFFFFF6E5), unlockLevel: 4),
  'curtain_gray': RoomItemStyle(slot: RoomSlot.curtain, title: 'Gray Curtains', asset: '$_room/curtain_gray.png', background: Color(0xFFE4E7EA), unlockLevel: 5),
  'curtain_brown': RoomItemStyle(slot: RoomSlot.curtain, title: 'Brown Curtains', asset: '$_room/curtain_brown.png', background: Color(0xFFFFE3CC), unlockLevel: 6),
  'curtain_dark': RoomItemStyle(slot: RoomSlot.curtain, title: 'Midnight Curtains', asset: '$_room/curtain_dark.png', background: Color(0xFFD5DCF5), unlockLevel: 7),

  // ---- lamps ----
  'lamp_cream': RoomItemStyle(slot: RoomSlot.lamp, title: 'Cozy Lamp', asset: '$_room/lamp_cream.png', background: Color(0xFFFFF1C2)),
  'lamp_drum': RoomItemStyle(slot: RoomSlot.lamp, title: 'Round Lamp', asset: '$_room/lamp_drum.png', background: Color(0xFFFFE7B8)),
  'lamp_cone': RoomItemStyle(slot: RoomSlot.lamp, title: 'Tent Lamp', asset: '$_room/lamp_cone.png', background: Color(0xFFFFE3CC), unlockLevel: 2),
  'lamp_lantern': RoomItemStyle(slot: RoomSlot.lamp, title: 'Lantern Lamp', asset: '$_room/lamp_lantern.png', background: Color(0xFFFFF6E5), unlockLevel: 3),
  'lamp_arc': RoomItemStyle(slot: RoomSlot.lamp, title: 'Reading Lamp', asset: '$_room/lamp_arc.png', background: Color(0xFFE4E7EA), unlockLevel: 4),
  'lamp_teal': RoomItemStyle(slot: RoomSlot.lamp, title: 'Teal Lamp', asset: '$_room/lamp_teal.png', background: Color(0xFFD5EEF5), unlockLevel: 5),
  'lamp_teal_stand': RoomItemStyle(slot: RoomSlot.lamp, title: 'Lamp with a Shelf', asset: '$_room/lamp_teal_stand.png', background: Color(0xFFD5EEF5), unlockLevel: 7),
  'lamp_candles': RoomItemStyle(slot: RoomSlot.lamp, title: 'Castle Candles', asset: '$_room/lamp_candles.png', background: Color(0xFFE4DDF4), unlockLevel: 9),

  // ---- seats ----
  'seat_chair_yellow': RoomItemStyle(slot: RoomSlot.seat, title: 'Sunny Armchair', asset: '$_room/seat_chair_yellow.png', background: Color(0xFFFFF1C2)),
  'seat_ottoman_green': RoomItemStyle(slot: RoomSlot.seat, title: 'Green Footstool', asset: '$_room/seat_ottoman_green.png', background: Color(0xFFD9F0CB)),
  'seat_chair_blue': RoomItemStyle(slot: RoomSlot.seat, title: 'Blue Armchair', asset: '$_room/seat_chair_blue.png', background: Color(0xFFD5E6F5), unlockLevel: 2),
  'seat_office_chair': RoomItemStyle(slot: RoomSlot.seat, title: 'Gamer Chair', asset: '$_room/seat_office_chair.png', background: Color(0xFFE4E7EA), unlockLevel: 3),
  'seat_loveseat_red': RoomItemStyle(slot: RoomSlot.seat, title: 'Red Loveseat', asset: '$_room/seat_loveseat_red.png', background: Color(0xFFF7DEE9), unlockLevel: 4),
  'seat_chair_green': RoomItemStyle(slot: RoomSlot.seat, title: 'Green Armchair', asset: '$_room/seat_chair_green.png', background: Color(0xFFD9F0CB), unlockLevel: 5),
  'seat_loveseat_blue': RoomItemStyle(slot: RoomSlot.seat, title: 'Blue Loveseat', asset: '$_room/seat_loveseat_blue.png', background: Color(0xFFD5E6F5), unlockLevel: 6),
  'seat_sofa_orange': RoomItemStyle(slot: RoomSlot.seat, title: 'Orange Sofa', asset: '$_room/seat_sofa_orange.png', background: Color(0xFFFFE3CC), unlockLevel: 7),
  'seat_sofa_green': RoomItemStyle(slot: RoomSlot.seat, title: 'Green Sofa', asset: '$_room/seat_sofa_green.png', background: Color(0xFFD9F0CB), unlockLevel: 8),
  'seat_sofa_blue': RoomItemStyle(slot: RoomSlot.seat, title: 'Blue Sofa', asset: '$_room/seat_sofa_blue.png', background: Color(0xFFD5E6F5), unlockLevel: 9),
  'seat_sofa_cloud': RoomItemStyle(slot: RoomSlot.seat, title: 'Cloud Sofa', asset: '$_room/seat_sofa_cloud.png', background: Color(0xFFFFF6E5), unlockLevel: 10),

  // ---- big furniture and appliances, against the wall ----
  'app_bookshelf': RoomItemStyle(slot: RoomSlot.appliance, title: 'Bookshelf', asset: '$_room/app_bookshelf.png', background: Color(0xFFFFE3CC)),
  'app_tv': RoomItemStyle(slot: RoomSlot.appliance, title: 'TV', asset: '$_room/app_tv.png', background: Color(0xFFE4E7EA)),
  'app_clock': RoomItemStyle(slot: RoomSlot.appliance, title: 'Grandfather Clock', asset: '$_room/app_clock.png', background: Color(0xFFFFE7B8), unlockLevel: 2),
  'app_mirror': RoomItemStyle(slot: RoomSlot.appliance, title: 'Standing Mirror', asset: '$_room/app_mirror.png', background: Color(0xFFD5EEF5), unlockLevel: 3),
  'app_fridge': RoomItemStyle(slot: RoomSlot.appliance, title: 'Snack Fridge', asset: '$_room/app_fridge.png', background: Color(0xFFE4E7EA), unlockLevel: 4),
  'app_oven': RoomItemStyle(slot: RoomSlot.appliance, title: 'Toy Oven', asset: '$_room/app_oven.png', background: Color(0xFFFFE3CC), unlockLevel: 5),
  'app_vanity': RoomItemStyle(slot: RoomSlot.appliance, title: 'Star Mirror Desk', asset: '$_room/app_vanity.png', background: Color(0xFFF7DEE9), unlockLevel: 6),
  'app_tree': RoomItemStyle(slot: RoomSlot.appliance, title: 'Holiday Tree', asset: '$_room/app_tree.png', background: Color(0xFFD9F0CB), unlockLevel: 8),
};

/// The items that fit [slot], in the registry's order. The first is what
/// the slot holds until a child chooses something else.
Map<String, RoomItemStyle> roomItemsIn(RoomSlot slot) => {
      for (final entry in roomItems.entries)
        if (entry.value.slot == slot) entry.key: entry.value,
    };
