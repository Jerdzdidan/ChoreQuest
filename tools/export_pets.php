<?php
/**
 * Write the walking pets' frame strips and their wardrobe icons.
 *
 *     php tools/export_pets.php
 *
 * Reads the CC0 sprites in tools/art/opengameart-pets/ (see its License.txt)
 * and writes, for each pet, into mobile/assets/cosmetics/pets/:
 *
 *   <key>_walk.png  the walk cycle, frames side by side, left to right
 *   <key>_idle.png  standing still, the same way
 *   <key>.png       the first idle frame cut to its own pixels: the icon
 *
 * Every frame of one pet, walking or idle, is cut to the same box (the union
 * of all its frames), so the feet stay on one line when the app switches
 * between the two. Every pet faces left, as drawn. No scaling: the app draws
 * the pixels larger with no smoothing (FilterQuality.none).
 *
 * PHP and its GD extension only, as XAMPP ships them. Prints each pet's frame
 * counts, which lib/shared/pets.dart must match. Fails, writing nothing, if a
 * source is missing or a strip does not divide into whole frames.
 */

$root = dirname(__DIR__);
$art = "$root/tools/art/opengameart-pets";
$out = "$root/mobile/assets/cosmetics/pets";

// Strips already cut into equal frames: [file, frame width, which frames].
// null takes every frame.
$strips = [
    'rabbit' => ['walk' => ['scratchio_Rabbit_Hop.png', 32, null], 'idle' => ['scratchio_Rabbit_Idle.png', 32, null]],
    'fox' => ['walk' => ['scratchio_Fox_Walk.png', 64, null], 'idle' => ['scratchio_Fox_Idle.png', 64, null]],
    'boar' => ['walk' => ['scratchio_Boar_Walk.png', 64, null], 'idle' => ['scratchio_Boar_Idle.png', 64, null]],
    'wolf' => ['walk' => ['scratchio_Wolf_Walk.png', 64, null], 'idle' => ['scratchio_Wolf_Walk.png', 64, [0]]],
    'bear' => ['walk' => ['scratchio_Bear_Walk.png', 64, null], 'idle' => ['scratchio_Bear_Idle.png', 64, null]],
    'deer' => ['walk' => ['scratchio_Deer_Walk.png', 72, null], 'idle' => ['scratchio_Deer_Idle.png', 72, null]],
];

// Sheets drawn on a flat background colour, a row per animation:
// [file, row, which frames in it]. Rows and frames are found by the gaps of
// background between them.
$sheets = [
    'cat' => ['walk' => ['shepardskin_cat_sheet.gif', 1, null], 'idle' => ['shepardskin_cat_sheet.gif', 0, [0, 1, 2]]],
    'dog' => ['walk' => ['shepardskin_dog_sheet.gif', 1, null], 'idle' => ['shepardskin_dog_sheet.gif', 0, [0, 2]]],
];

function fail(string $message): never
{
    fwrite(STDERR, "error: $message\n");
    exit(1);
}

function load(string $path): GdImage
{
    is_file($path) or fail("missing $path");
    $im = str_ends_with($path, '.gif') ? imagecreatefromgif($path) : imagecreatefrompng($path);
    $im or fail("cannot read $path");
    // Palette images answer imagecolorat with an index; true colour answers
    // with the colour and its alpha, which is what the rest of this reads.
    imagepalettetotruecolor($im);
    imagealphablending($im, false);
    imagesavealpha($im, true);
    return $im;
}

/** A transparent true-colour canvas. */
function canvas(int $w, int $h): GdImage
{
    $im = imagecreatetruecolor($w, $h);
    imagealphablending($im, false);
    imagesavealpha($im, true);
    imagefill($im, 0, 0, imagecolorallocatealpha($im, 0, 0, 0, 127));
    return $im;
}

/** A sheet with its background colour turned transparent, as true colour. */
function unbackground(GdImage $src): GdImage
{
    $w = imagesx($src);
    $h = imagesy($src);
    $bg = imagecolorat($src, 0, 0);
    $im = canvas($w, $h);
    for ($y = 0; $y < $h; $y++) {
        for ($x = 0; $x < $w; $x++) {
            $i = imagecolorat($src, $x, $y);
            if ($i === $bg) continue;
            $c = imagecolorsforindex($src, $i);
            if (($c['alpha'] ?? 0) === 127) continue;
            imagesetpixel($im, $x, $y, imagecolorallocatealpha($im, $c['red'], $c['green'], $c['blue'], 0));
        }
    }
    return $im;
}

function opaque(GdImage $im, int $x, int $y): bool
{
    return ((imagecolorat($im, $x, $y) >> 24) & 0x7F) < 127;
}

/** Runs of [start, end] along one axis where [$hit] is true. */
function runs(int $n, callable $hit): array
{
    $out = [];
    $start = null;
    for ($i = 0; $i <= $n; $i++) {
        $on = $i < $n && $hit($i);
        if ($on && $start === null) $start = $i;
        if (!$on && $start !== null) {
            $out[] = [$start, $i - 1];
            $start = null;
        }
    }
    return $out;
}

/** Frames of one sheet row as [x, y, w, h] boxes. */
function sheetFrames(GdImage $im, int $row): array
{
    $w = imagesx($im);
    $h = imagesy($im);
    $bands = runs($h, function ($y) use ($im, $w) {
        for ($x = 0; $x < $w; $x++) if (opaque($im, $x, $y)) return true;
        return false;
    });
    isset($bands[$row]) or fail("sheet has no row $row");
    [$y0, $y1] = $bands[$row];
    $cols = runs($w, function ($x) use ($im, $y0, $y1) {
        for ($y = $y0; $y <= $y1; $y++) if (opaque($im, $x, $y)) return true;
        return false;
    });
    return array_map(fn ($c) => [$c[0], $y0, $c[1] - $c[0] + 1, $y1 - $y0 + 1], $cols);
}

/** Frames of an equal-width strip as [x, y, w, h] boxes. */
function stripFrames(GdImage $im, int $frameWidth, string $name): array
{
    $w = imagesx($im);
    $w % $frameWidth === 0 or fail("$name is $w wide, not a whole number of $frameWidth-pixel frames");
    return array_map(fn ($i) => [$i * $frameWidth, 0, $frameWidth, imagesy($im)], range(0, $w / $frameWidth - 1));
}

/** The opaque pixels' box inside [x, y, w, h], relative to the frame, or null. */
function bbox(GdImage $im, array $frame): ?array
{
    [$fx, $fy, $fw, $fh] = $frame;
    $l = $fw; $t = $fh; $r = -1; $b = -1;
    for ($y = 0; $y < $fh; $y++) {
        for ($x = 0; $x < $fw; $x++) {
            if (!opaque($im, $fx + $x, $fy + $y)) continue;
            $l = min($l, $x); $t = min($t, $y); $r = max($r, $x); $b = max($b, $y);
        }
    }
    return $r < 0 ? null : [$l, $t, $r, $b];
}

$written = [];
$summary = [];
$all = [];
foreach ($strips as $key => $anims) {
    foreach ($anims as $anim => [$file, $fw, $pick]) {
        $im = load("$art/$file");
        imagealphablending($im, false);
        $frames = stripFrames($im, $fw, $file);
        $all[$key][$anim] = [$im, $pick === null ? $frames : array_map(fn ($i) => $frames[$i], $pick)];
    }
}
foreach ($sheets as $key => $anims) {
    foreach ($anims as $anim => [$file, $row, $pick]) {
        $im = unbackground(load("$art/$file"));
        $frames = sheetFrames($im, $row);
        $all[$key][$anim] = [$im, $pick === null ? $frames : array_map(fn ($i) => $frames[$i] ?? fail("$file row $row has no frame $i"), $pick)];
    }
}

foreach ($all as $key => $anims) {
    // One box for every frame of this pet, frames aligned by their bottom
    // centre, so the feet sit on one line and the body does not jump.
    $cellW = 0; $cellH = 0;
    foreach ($anims as [$im, $frames]) {
        foreach ($frames as $f) {
            $cellW = max($cellW, $f[2]);
            $cellH = max($cellH, $f[3]);
        }
    }
    $l = $cellW; $t = $cellH; $r = -1; $b = -1;
    foreach ($anims as [$im, $frames]) {
        foreach ($frames as $f) {
            $box = bbox($im, $f) ?? fail("$key has an empty frame");
            $dx = intdiv($cellW - $f[2], 2);
            $dy = $cellH - $f[3];
            $l = min($l, $box[0] + $dx); $t = min($t, $box[1] + $dy);
            $r = max($r, $box[2] + $dx); $b = max($b, $box[3] + $dy);
        }
    }
    $w = $r - $l + 1;
    $h = $b - $t + 1;

    $counts = [];
    foreach ($anims as $anim => [$im, $frames]) {
        $strip = canvas($w * count($frames), $h);
        foreach ($frames as $i => [$fx, $fy, $fw, $fh]) {
            $dx = intdiv($cellW - $fw, 2) - $l;
            $dy = ($cellH - $fh) - $t;
            imagecopy($strip, $im, $i * $w + $dx, $dy, $fx, $fy, $fw, $fh);
        }
        $written["{$key}_$anim.png"] = $strip;
        $counts[$anim] = count($frames);
    }

    // The icon: the first idle frame, cut to its own pixels.
    [$im, $frames] = $anims['idle'];
    $first = $written["{$key}_idle.png"];
    $box = bbox($first, [0, 0, $w, $h]);
    $icon = canvas($box[2] - $box[0] + 1, $box[3] - $box[1] + 1);
    imagecopy($icon, $first, 0, 0, $box[0], $box[1], imagesx($icon), imagesy($icon));
    $written["$key.png"] = $icon;

    $summary[] = sprintf('%-6s frame %2d x %2d   walk %2d   idle %2d', $key, $w, $h, $counts['walk'], $counts['idle']);
}

is_dir($out) or mkdir($out, 0777, true);
foreach ($written as $name => $im) {
    imagepng($im, "$out/$name", 9) or fail("cannot write $out/$name");
}
echo implode("\n", $summary), "\n", count($written), " files written to mobile/assets/cosmetics/pets/\n";
