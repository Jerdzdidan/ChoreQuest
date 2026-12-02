<?php
/**
 * Write the character's layers: every skin, face, hair, top, bottom, shoes
 * and hat the app offers, as walk and idle sheets, and its wardrobe icons.
 *
 *     php tools/fetch_lpc.php        (once: the LPC pieces and their credits)
 *     php tools/export_character.php
 *
 * The pieces are the Universal LPC Spritesheet Character Generator's, for the
 * teen body (tools/art/lpc). Most are drawn once in a base palette and
 * recoloured here the way the generator does it: each colour of the base
 * palette is swapped for the same colour of the chosen palette
 * (tools/art/lpc/palette_definitions). Some are drawn in fixed colours.
 *
 * Writes into mobile/assets/character/:
 *
 *   <layer>_walk.png  576 x 256: 9 frames of 64 x 64, rows facing up, left,
 *                     down and right, as LPC draws them
 *   <layer>_idle.png  128 x 256: 2 frames, the same four rows
 *   icons/<category>_<key>.png  the wardrobe tile: the front-facing idle
 *                     frame cut to its pixels
 *
 * lib/shared/character_looks.dart names the same layers and keys; change
 * both together. Fails, writing nothing, if a piece is missing or a colour
 * it needs is not in its palette.
 */

$root = dirname(__DIR__);
$lpc = "$root/tools/art/lpc";
$out = "$root/mobile/assets/character";

// ---------------------------------------------------------------- palettes

$palettes = [];
foreach (['body', 'cloth', 'hair', 'metal', 'eye'] as $material) {
    $palettes[$material] = json_decode(file_get_contents("$lpc/palette_definitions/$material/{$material}_ulpc.json"), true);
}
$bases = ['body' => 'light', 'cloth' => 'white', 'hair' => 'orange', 'metal' => 'steel', 'eye' => 'blue'];

function fail(string $message): never
{
    fwrite(STDERR, "error: $message\n");
    exit(1);
}

/** A colour swap: base palette colour (0xRRGGBB) to the chosen one. */
function swap(string $material, string $to): array
{
    global $palettes, $bases;
    $from = $palettes[$material][$bases[$material]] ?? fail("no base palette for $material");
    $target = $palettes[$material][$to] ?? fail("no $material palette '$to'");
    $map = [];
    foreach ($from as $i => $hex) $map[hexdec(ltrim($hex, '#'))] = hexdec(ltrim($target[$i], '#'));
    return $map;
}

// ---------------------------------------------------------------- images

function load(string $path): GdImage
{
    is_file($path) or fail("missing $path");
    $im = imagecreatefrompng($path) or fail("cannot read $path");
    imagepalettetotruecolor($im);
    imagealphablending($im, false);
    imagesavealpha($im, true);
    return $im;
}

function blank(int $w, int $h): GdImage
{
    $im = imagecreatetruecolor($w, $h);
    imagealphablending($im, false);
    imagesavealpha($im, true);
    imagefill($im, 0, 0, imagecolorallocatealpha($im, 0, 0, 0, 127));
    return $im;
}

/** Swaps colours in place through each map in turn; a colour no map knows is kept. */
function recolour(GdImage $im, array $maps): GdImage
{
    if (!$maps) return $im;
    $w = imagesx($im);
    $h = imagesy($im);
    for ($y = 0; $y < $h; $y++) {
        for ($x = 0; $x < $w; $x++) {
            $c = imagecolorat($im, $x, $y);
            $a = ($c >> 24) & 0x7F;
            if ($a === 127) continue;
            $rgb = $c & 0xFFFFFF;
            foreach ($maps as $map) {
                if (isset($map[$rgb])) {
                    $rgb = $map[$rgb];
                    break;
                }
            }
            imagesetpixel($im, $x, $y, ($a << 24) | $rgb);
        }
    }
    return $im;
}

/** Draws [top] over [base], both the same size. */
function over(GdImage $base, GdImage $top): GdImage
{
    imagealphablending($base, true);
    imagecopy($base, $top, 0, 0, 0, 0, imagesx($top), imagesy($top));
    imagealphablending($base, false);
    return $base;
}

/**
 * One layer's sheet for [anim]: each source is a sheet folder, recoloured by
 * its maps or read in a fixed colour, drawn in the order given.
 *
 * @param list<array{0: string, 1: array, 2?: string}> $sources [folder, maps, fixed colour]
 */
function sheet(array $sources, string $anim): GdImage
{
    global $lpc;
    $result = null;
    foreach ($sources as $source) {
        [$folder, $maps] = $source;
        $fixed = $source[2] ?? null;
        $path = $fixed === null ? "$lpc/spritesheets/$folder/$anim.png" : "$lpc/spritesheets/$folder/$anim/$fixed.png";
        $im = recolour(load($path), $maps);
        $result = $result === null ? $im : over($result, $im);
    }
    return $result;
}

/** The front-facing first idle frame of [sheets] stacked, cut to its pixels. */
function icon(array $idleSheets): GdImage
{
    $frame = blank(64, 64);
    imagealphablending($frame, true);
    foreach ($idleSheets as $sheet) imagecopy($frame, $sheet, 0, 0, 0, 128, 64, 64);
    imagealphablending($frame, false);
    $l = 64; $t = 64; $r = -1; $b = -1;
    for ($y = 0; $y < 64; $y++) {
        for ($x = 0; $x < 64; $x++) {
            if (((imagecolorat($frame, $x, $y) >> 24) & 0x7F) === 127) continue;
            $l = min($l, $x); $t = min($t, $y); $r = max($r, $x); $b = max($b, $y);
        }
    }
    $r >= 0 or fail('an icon came out empty');
    $cut = blank($r - $l + 1, $b - $t + 1);
    imagecopy($cut, $frame, 0, 0, $l, $t, $r - $l + 1, $b - $t + 1);
    return $cut;
}

// ---------------------------------------------------------------- what the app offers

$skins = ['light', 'amber', 'olive', 'taupe', 'bronze', 'brown', 'black'];
$faces = ['a' => 'head/heads/human/male', 'b' => 'head/heads/human/female'];
$hairStyles = [
    'plain' => ['hair/plain/adult'],
    'cowlick' => ['hair/cowlick/adult'],
    'buzzcut' => ['hair/buzzcut/adult'],
    'curly' => ['hair/curly_short/adult'],
    'afro' => ['hair/afro/adult'],
    'bob' => ['hair/bob/adult'],
    'page' => ['hair/page/adult'],
    'long' => ['hair/long_straight/adult'],
    'bun' => ['hair/bangs_bun/adult'],
    'ponytail' => ['hair/high_ponytail/adult/fg', 'hair/high_ponytail/adult/bg'],
    'braid' => ['hair/braid/adult/fg', 'hair/braid/adult/bg'],
    'princess' => ['hair/princess/adult/fg', 'hair/princess/adult/bg'],
];
$hairColours = ['black', 'dark_brown', 'chestnut', 'light_brown', 'blonde', 'ginger', 'pink', 'blue'];

$cloth = fn (string $c) => [swap('cloth', $c)];
$metal = fn (string $c) => [swap('metal', $c)];
$tops = [
    'tee_red' => [['torso/clothes/shortsleeve/shortsleeve/teen', $cloth('red')]],
    'tee_blue' => [['torso/clothes/shortsleeve/shortsleeve/teen', $cloth('blue')]],
    'tee_green' => [['torso/clothes/shortsleeve/shortsleeve/teen', $cloth('green')]],
    'tee_yellow' => [['torso/clothes/shortsleeve/shortsleeve/teen', $cloth('yellow')]],
    'polo_navy' => [['torso/clothes/shortsleeve/shortsleeve_polo/teen', $cloth('navy')]],
    'polo_orange' => [['torso/clothes/shortsleeve/shortsleeve_polo/teen', $cloth('orange')]],
    'sweater_purple' => [['torso/clothes/longsleeve/longsleeve2/teen', $cloth('purple')]],
    'sweater_teal' => [['torso/clothes/longsleeve/longsleeve2/teen', $cloth('teal')]],
    'cardigan_pink' => [['torso/clothes/longsleeve/longsleeve2_cardigan/teen', $cloth('pink')]],
    'tank_sky' => [['torso/clothes/sleeveless/sleeveless2/teen', $cloth('sky')]],
    'overalls_blue' => [['torso/clothes/shortsleeve/shortsleeve/teen', []], ['torso/aprons/overalls/teen', [], 'blue']],
    'overalls_red' => [['torso/clothes/shortsleeve/shortsleeve/teen', []], ['torso/aprons/overalls/teen', [], 'red']],
    'overalls_green' => [['torso/clothes/shortsleeve/shortsleeve/teen', []], ['torso/aprons/overalls/teen', [], 'green']],
    'leather_armor' => [['torso/clothes/longsleeve/longsleeve2/teen', $cloth('brown')], ['torso/armour/leather/teen', []]],
    'legion_armor' => [['torso/clothes/longsleeve/longsleeve2/teen', $cloth('red')], ['torso/armour/legion/teen', []]],
    'knight_armor' => [['torso/clothes/longsleeve/longsleeve2/teen', $cloth('gray')], ['torso/armour/plate/teen', []]],
    'golden_armor' => [['torso/clothes/longsleeve/longsleeve2/teen', $cloth('white')], ['torso/armour/plate/teen', $metal('gold')]],
];
$bottoms = [
    'pants_blue' => [['legs/pants/thin', $cloth('blue')]],
    'pants_black' => [['legs/pants/thin', $cloth('black')]],
    'pants_brown' => [['legs/pants/thin', $cloth('brown')]],
    'shorts_navy' => [['legs/shorts/shorts/thin', $cloth('navy')]],
    'shorts_red' => [['legs/shorts/shorts/thin', $cloth('red')]],
    'skirt_pink' => [['legs/skirts/plain/thin', $cloth('pink')]],
    'skirt_purple' => [['legs/skirts/plain/thin', $cloth('purple')]],
    'leggings_gray' => [['legs/leggings/thin', $cloth('gray')]],
    'cuffed_tan' => [['legs/cuffed/thin', $cloth('tan')]],
];
$shoes = [
    'shoes_black' => [['feet/shoes/basic/thin', $cloth('black')]],
    'shoes_brown' => [['feet/shoes/basic/thin', $cloth('brown')]],
    'shoes_white' => [['feet/shoes/basic/thin', $cloth('white')]],
    'sandals_tan' => [['feet/sandals/thin', $cloth('tan')]],
    'boots_brown' => [['feet/boots/basic/thin', $cloth('leather')]],
    'boots_black' => [['feet/boots/rimmed/thin', $cloth('black')]],
];
$hats = [
    'cap_brown' => [['hat/cloth/leather_cap/adult', [], 'brown']],
    'cap_blue' => [['hat/cloth/leather_cap/adult', [], 'blue']],
    'cap_feather' => [['hat/cloth/leather_cap/adult', [], 'brown'], ['hat/cloth/leather_cap/feather/adult', [], 'red']],
    'tricorne' => [['hat/pirate/tricorne/basic/adult', [], 'black']],
    'bonnie' => [['hat/pirate/bonnie/adult', [], 'navy'], ['hat/pirate/bonnie/feather/adult', [], 'red']],
    'cavalier' => [['hat/pirate/cavalier/adult', [], 'purple'], ['hat/pirate/cavalier/feather/adult', [], 'white']],
    'captain' => [['hat/pirate/bicorne/athwart/captain/adult', [], 'navy']],
    'holiday_red' => [['hat/holiday/christmas/adult', [], 'red']],
    'holiday_green' => [['hat/holiday/christmas/adult', [], 'green']],
    'wizard_star' => [['hat/magic/celestial/adult', [], 'blue']],
    'wizard_moon' => [['hat/magic/celestial_moon/adult', [], 'purple']],
    'viking' => [['hat/helmet/barbarian_viking/adult', []]],
    'norse' => [['hat/helmet/spangenhelm_viking/adult', []]],
    'legion_helmet' => [['hat/helmet/legion/adult', $metal('brass')]],
    'knight_helmet' => [['hat/helmet/armet/adult', []]],
    'space_helmet' => [['hat/helmet/xeon/adult', $metal('silver')]],
];

// ---------------------------------------------------------------- build

$layers = [];  // name => [walk, idle]
$icons = [];   // name => image

$layer = function (string $name, array $sources) use (&$layers) {
    $layers[$name] = [sheet($sources, 'walk'), sheet($sources, 'idle')];
    return $layers[$name];
};

$eyes = swap('eye', 'brown');
foreach ($skins as $skin) {
    $body = $layer("body_$skin", [['body/bodies/teen', [swap('body', $skin)]]]);
    foreach ($faces as $face => $folder) {
        $head = $layer("head_{$face}_$skin", [[$folder, [swap('body', $skin), $eyes]]]);
        if ($face === 'a') $icons["skin_$skin"] = icon([$body[1], $head[1]]);
        if ($skin === 'amber') $icons["face_$face"] = icon([$head[1]]);
    }
}

foreach ($hairStyles as $style => $folders) {
    foreach ($hairColours as $colour) {
        $map = [swap('hair', $colour)];
        $fg = $layer("hair_{$style}_$colour", [[$folders[0], $map]]);
        if (isset($folders[1])) $layer("hair_{$style}_{$colour}_bg", [[$folders[1], $map]]);
        if ($colour === 'dark_brown') {
            $bg = isset($folders[1]) ? [$layers["hair_{$style}_{$colour}_bg"][1]] : [];
            $icons["hair_$style"] = icon([...$bg, $layers['head_a_amber'][1], $fg[1]]);
        }
    }
}

foreach (['top' => $tops, 'bottom' => $bottoms, 'shoes' => $shoes, 'hat' => $hats] as $category => $items) {
    foreach ($items as $key => $sources) {
        $made = $layer("{$category}_$key", $sources);
        $icons["{$category}_$key"] = icon([$made[1]]);
    }
}

// ---------------------------------------------------------------- write

foreach ($layers as $name => [$walk, $idle]) {
    (imagesx($walk) === 576 && imagesy($walk) === 256) or fail("$name walk is " . imagesx($walk) . 'x' . imagesy($walk));
    (imagesx($idle) === 128 && imagesy($idle) === 256) or fail("$name idle is " . imagesx($idle) . 'x' . imagesy($idle));
}
@mkdir("$out/icons", 0777, true);
foreach ($layers as $name => [$walk, $idle]) {
    imagepng($walk, "$out/{$name}_walk.png", 9);
    imagepng($idle, "$out/{$name}_idle.png", 9);
}
foreach ($icons as $name => $im) imagepng($im, "$out/icons/$name.png", 9);

echo count($layers), ' layers (', 2 * count($layers), ' sheets) and ', count($icons), " icons written to mobile/assets/character/\n";
