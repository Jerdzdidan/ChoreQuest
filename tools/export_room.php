<?php
/**
 * Cut the room's furniture out of Eliza Wyatt's LPC Revised sheets.
 *
 *     php tools/fetch_room_art.php
 *     php tools/export_room.php
 *
 * Every item becomes one transparent PNG, mobile/assets/room/<key>.png,
 * named by the key the server stores, at the sheet's own pixel size and
 * trimmed to what is drawn. The room scene places each by its bottom edge,
 * so nothing here needs a position. Re-running writes the same files.
 *
 * The sheets are LPC Revised (github.com/ElizaWy/LPC), CC-BY 3.0 or OGA-BY
 * 3.0; the artists of every sheet used here are on the app's credits screen.
 */

$root = dirname(__DIR__);
$art = "$root/tools/art/lpc-revised/Objects";
$out = "$root/mobile/assets/room";
@mkdir($out, 0777, true);

const FLOOR_LAMP = 'Furniture/Lighting, Floor.png';
const SOFA_CHAIR = 'Furniture/Seating/Chair, Sofa A.png';
const OTTOMAN = 'Furniture/Seating/Ottoman, Small A.png';
const LOVESEAT = 'Furniture/Seating/Loveseat, Small - Casual Solid A.png';
const SOFA = 'Furniture/Seating/Sofa, Casual A.png';
const PLANTER = 'Furniture/Planter.png';
const FLOWERS = 'Small Items/Flowers.png';
const CURTAINS = 'Wall Items/Curtains.png';
const LANDSCAPES = 'Wall Items/Paintings, Landscape.png';
const STILL_LIFE = 'Wall Items/Paintings, Still Life.png';
const POSTERS = 'Wall Items/Posters.png';
const VINE_RUG = 'Furniture/Rugs/Swirling Vine Rug.png';

// The sheets' colour order, shared by the sofa chairs and ottomans.
$upholstery = ['yellow', 'red', 'blue', 'green', 'brown', 'dark', 'gray', 'cream'];

/** key => [sheet, [x, y, w, h]] or a closure that returns the picture. */
$items = [
    // ---- lamps: the lit one of each pair ----
    'lamp_cream' => [FLOOR_LAMP, [0, 0, 32, 56]],
    'lamp_drum' => [FLOOR_LAMP, [0, 128, 32, 56]],
    'lamp_cone' => [FLOOR_LAMP, [64, 64, 32, 56]],
    'lamp_lantern' => [FLOOR_LAMP, [64, 128, 32, 56]],
    'lamp_arc' => [FLOOR_LAMP, [0, 64, 32, 56]],
    'lamp_teal' => [FLOOR_LAMP, [128, 128, 32, 56]],
    'lamp_teal_stand' => [FLOOR_LAMP, [128, 64, 32, 56]],
    'lamp_candles' => [FLOOR_LAMP, [64, 0, 32, 58]],

    // ---- seats: each seen from the front ----
    'seat_chair_yellow' => [SOFA_CHAIR, [0, 0, 32, 32]],
    'seat_chair_blue' => [SOFA_CHAIR, [0, 64, 32, 32]],
    'seat_chair_green' => [SOFA_CHAIR, [0, 96, 32, 32]],
    'seat_ottoman_green' => [OTTOMAN, [96, 0, 32, 32]],
    'seat_office_chair' => ['Furniture/Seating/Chair, Office.png', [0, 40, 32, 42]],
    'seat_loveseat_red' => [LOVESEAT, [64, 0, 64, 32]],
    'seat_loveseat_blue' => [LOVESEAT, [128, 0, 64, 32]],
    'seat_sofa_orange' => [SOFA, [160, 0, 96, 62]],
    'seat_sofa_green' => [SOFA, [320, 0, 96, 62]],
    'seat_sofa_blue' => [SOFA, [0, 128, 96, 62]],
    'seat_sofa_cloud' => [SOFA, [0, 0, 96, 62]],

    // ---- big things against the wall ----
    'app_bookshelf' => ['Furniture/Cabinet.png', [64, 100, 32, 70]],
    'app_tv' => fn () => tvOnBench($art),
    'app_clock' => ['Furniture/Clock, Grandfather.png', [0, 16, 32, 80]],
    'app_mirror' => ['Furniture/Mirror, Standing.png', [0, 0, 64, 64]],
    'app_fridge' => ['Furniture/Fridge.png', [32, 0, 32, 64]],
    'app_oven' => ['Furniture/Oven, Modern.png', [0, 0, 32, 64]],
    'app_vanity' => ['Furniture/Desk, Vanity.png', [0, 0, 64, 96]],
    'app_tree' => ['Furniture/Christmas Tree.png', [0, 0, 96, 128]],

    // ---- plants ----
    'plant_daisy' => [PLANTER, [128, 0, 32, 32]],
    'plant_leafy_blue' => [FLOWERS, [128, 64, 32, 32]],
    'plant_cactus' => [PLANTER, [128, 32, 32, 64]],
    'plant_fern_box' => [PLANTER, [0, 24, 32, 72]],
    'plant_sunflower' => [PLANTER, [96, 0, 32, 32]],
    'plant_leafy_white' => [FLOWERS, [128, 96, 32, 32]],
    'plant_bonsai' => [PLANTER, [64, 0, 32, 96]],
    'plant_rose_tree' => [PLANTER, [32, 0, 32, 96]],

    // ---- rugs ----
    'rug_star' => ['Furniture/Rugs/Rainbow Checkered Rug.png', [64, 0, 128, 64]],
    'rug_rainbow' => ['Furniture/Rugs/Rainbow Rug.png', [96, 96, 96, 64]],
    'rug_jungle' => fn () => hueShift(crop($art, VINE_RUG, [0, 0, 160, 64]), -70),
    'rug_ocean' => [VINE_RUG, [0, 0, 160, 64]],
    'rug_rose' => [VINE_RUG, [0, 64, 160, 64]],
    'rug_lavender' => fn () => hueShift(crop($art, VINE_RUG, [0, 0, 160, 64]), 80),

    // ---- wall art ----
    'wall_sun' => [LANDSCAPES, [0, 96, 96, 32]],
    'wall_waterfall' => [LANDSCAPES, [8, 0, 48, 32]],
    'wall_map' => [LANDSCAPES, [0, 64, 96, 32]],
    'wall_sailboat' => [LANDSCAPES, [8, 32, 48, 32]],
    'wall_superhero' => [POSTERS, [0, 36, 32, 40]],
    'wall_beach' => [LANDSCAPES, [94, 33, 34, 31]],
    'wall_wave' => [LANDSCAPES, [72, 0, 48, 32]],
    'wall_space' => [LANDSCAPES, [96, 64, 32, 56]],
    'wall_blossom' => [STILL_LIFE, [8, 0, 48, 33]],
    'wall_poppies' => [STILL_LIFE, [64, 4, 32, 50]],
    'wall_roses' => [STILL_LIFE, [96, 0, 32, 33]],
    'wall_galaxy' => [POSTERS, [36, 32, 24, 28]],
];

// Curtains, tied back on a rod: four colours down each half of the sheet.
foreach ([['yellow', 'red', 'brown', 'dark'], ['blue', 'green', 'gray', 'cream']] as $half => $colours) {
    foreach ($colours as $row => $colour) {
        $items["curtain_$colour"] = [CURTAINS, [104 + 384 * $half, 32 + 96 * $row, 48, 64]];
    }
}

function crop(string $art, string $sheet, array $box): GdImage
{
    static $sheets = [];
    $sheets[$sheet] ??= (function () use ($art, $sheet) {
        $im = imagecreatefrompng("$art/$sheet");
        imagepalettetotruecolor($im);
        return $im;
    })();
    [$x, $y, $w, $h] = $box;
    $im = blank($w, $h);
    imagecopy($im, $sheets[$sheet], 0, 0, $x, $y, $w, $h);
    return $im;
}

function blank(int $w, int $h): GdImage
{
    $im = imagecreatetruecolor($w, $h);
    imagealphablending($im, false);
    imagesavealpha($im, true);
    imagefill($im, 0, 0, imagecolorallocatealpha($im, 0, 0, 0, 127));
    imagealphablending($im, true);
    return $im;
}

/** Cut away the empty rows and columns around what is drawn. */
function trimmed(GdImage $im): GdImage
{
    $w = imagesx($im);
    $h = imagesy($im);
    [$l, $t, $r, $b] = [$w, $h, -1, -1];
    for ($y = 0; $y < $h; $y++) {
        for ($x = 0; $x < $w; $x++) {
            if (((imagecolorat($im, $x, $y) >> 24) & 0x7F) < 127) {
                $l = min($l, $x); $t = min($t, $y); $r = max($r, $x); $b = max($b, $y);
            }
        }
    }
    if ($r < 0) throw new RuntimeException('nothing drawn');
    $out = blank($r - $l + 1, $b - $t + 1);
    imagealphablending($out, false);
    imagecopy($out, $im, 0, 0, $l, $t, $r - $l + 1, $b - $t + 1);
    return $out;
}

/** Turn every colour's hue by [degrees], keeping how light and how grey it is. */
function hueShift(GdImage $im, float $degrees): GdImage
{
    $w = imagesx($im);
    $h = imagesy($im);
    $out = blank($w, $h);
    imagealphablending($out, false);
    for ($y = 0; $y < $h; $y++) {
        for ($x = 0; $x < $w; $x++) {
            $c = imagecolorat($im, $x, $y);
            $a = ($c >> 24) & 0x7F;
            [$hue, $s, $l] = toHsl(($c >> 16) & 0xFF, ($c >> 8) & 0xFF, $c & 0xFF);
            [$r, $g, $b] = toRgb(fmod($hue + $degrees + 360, 360), $s, $l);
            imagesetpixel($out, $x, $y, imagecolorallocatealpha($out, $r, $g, $b, $a));
        }
    }
    return $out;
}

function toHsl(int $r, int $g, int $b): array
{
    $r /= 255; $g /= 255; $b /= 255;
    $max = max($r, $g, $b);
    $min = min($r, $g, $b);
    $l = ($max + $min) / 2;
    if ($max == $min) return [0.0, 0.0, $l];
    $d = $max - $min;
    $s = $l > 0.5 ? $d / (2 - $max - $min) : $d / ($max + $min);
    $h = match (true) {
        $max == $r => fmod(($g - $b) / $d + 6, 6),
        $max == $g => ($b - $r) / $d + 2,
        default => ($r - $g) / $d + 4,
    };
    return [$h * 60, $s, $l];
}

function toRgb(float $h, float $s, float $l): array
{
    $c = (1 - abs(2 * $l - 1)) * $s;
    $x = $c * (1 - abs(fmod($h / 60, 2) - 1));
    $m = $l - $c / 2;
    [$r, $g, $b] = match (intdiv((int) $h, 60)) {
        0 => [$c, $x, 0],
        1 => [$x, $c, 0],
        2 => [0, $c, $x],
        3 => [0, $x, $c],
        4 => [$x, 0, $c],
        default => [$c, 0, $x],
    };
    return [(int) round(($r + $m) * 255), (int) round(($g + $m) * 255), (int) round(($b + $m) * 255)];
}

/** The smaller widescreen TV on its foot, standing on a low wooden bench. */
function tvOnBench(string $art): GdImage
{
    $bench = trimmed(crop($art, 'Furniture/Shelf.png', [0, 40, 64, 24]));
    $foot = trimmed(crop($art, 'Furniture/TV, Widescreen.png', [32, 84, 32, 12]));
    $tv = trimmed(crop($art, 'Furniture/TV, Widescreen.png', [320, 20, 60, 40]));
    $w = imagesx($bench);
    $benchTop = imagesy($tv) + imagesy($foot) - 6;
    $out = blank($w, $benchTop + imagesy($bench));
    imagecopy($out, $bench, 0, $benchTop, 0, 0, imagesx($bench), imagesy($bench));
    // The foot stands on the bench's top, a few pixels back from its edge.
    $footTop = $benchTop + 7 - imagesy($foot);
    imagecopy($out, $foot, intdiv($w - imagesx($foot), 2), $footTop, 0, 0, imagesx($foot), imagesy($foot));
    imagecopy($out, $tv, intdiv($w - imagesx($tv), 2), $footTop + 3 - imagesy($tv), 0, 0, imagesx($tv), imagesy($tv));
    return $out;
}

$written = 0;
foreach ($items as $key => $source) {
    $im = $source instanceof Closure ? $source() : crop($art, $source[0], $source[1]);
    imagepng(trimmed($im), "$out/$key.png");
    $written++;
}
echo "$written room items in mobile/assets/room\n";
