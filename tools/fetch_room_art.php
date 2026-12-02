<?php
/**
 * Download the room furniture ChoreQuest uses, and its credits.
 *
 *     php tools/fetch_room_art.php
 *
 * From Eliza Wyatt's LPC Revised (github.com/ElizaWy/LPC), licensed CC-BY 3.0
 * or OGA-BY 3.0 (credit, no share-alike), into tools/art/lpc-revised/<same
 * path>, with the Credits.txt beside each folder's pictures.
 * tools/export_room.php cuts them into the app's pictures. Re-running fetches
 * only what is missing; nothing is ever deleted.
 */

$root = dirname(__DIR__);
$art = "$root/tools/art/lpc-revised";
$base = 'https://raw.githubusercontent.com/ElizaWy/LPC/main';

$files = [
    'README.md',
    'Objects/Furniture/Credits.txt',
    'Objects/Furniture/Fridge.png',
    'Objects/Furniture/Oven, Modern.png',
    'Objects/Furniture/TV, Widescreen.png',
    'Objects/Furniture/Countertop.png',
    'Objects/Furniture/Sink, Countertop.png',
    'Objects/Furniture/Lighting, Floor.png',
    'Objects/Furniture/Planter.png',
    'Objects/Furniture/Dresser.png',
    'Objects/Furniture/Shelf.png',
    'Objects/Furniture/Cabinet.png',
    'Objects/Furniture/End Table.png',
    'Objects/Furniture/Clock, Grandfather.png',
    'Objects/Furniture/Christmas Tree.png',
    'Objects/Furniture/Desk, Vanity.png',
    'Objects/Furniture/Table, Card.png',
    'Objects/Furniture/Mirror, Standing.png',
    'Objects/Furniture/Beds/Credits.txt',
    'Objects/Furniture/Beds/Beds, Child.png',
    'Objects/Furniture/Beds/Beds, Single  A.png',
    'Objects/Furniture/Beds/Beds, Double.png',
    'Objects/Furniture/Seating/Credits.txt',
    'Objects/Furniture/Seating/Chair, Sofa A.png',
    'Objects/Furniture/Seating/Sofa, Casual A.png',
    'Objects/Furniture/Seating/Loveseat, Small - Casual Solid A.png',
    'Objects/Furniture/Seating/Ottoman, Small A.png',
    'Objects/Furniture/Seating/Chair, Office.png',
    'Objects/Furniture/Rugs/Credits.txt',
    'Objects/Furniture/Rugs/Rainbow Rug.png',
    'Objects/Furniture/Rugs/Swirling Vine Rug.png',
    'Objects/Furniture/Rugs/Rainbow Checkered Rug.png',
    'Objects/Wall Items/Credits.txt',
    'Objects/Wall Items/Curtains.png',
    'Objects/Wall Items/Paintings, Landscape.png',
    'Objects/Wall Items/Paintings, Still Life.png',
    'Objects/Wall Items/Posters.png',
    'Objects/Wall Items/Lighting, Wall.png',
    'Objects/Small Items/Credits.txt',
    'Objects/Small Items/Flowers.png',
    'Objects/Small Items/Lighting, Table.png',
    'Objects/Small Items/Laptop.png',
    'Objects/Small Items/Games.png',
    'Objects/Small Items/Presents.png',
];

$ok = 0;
$failed = 0;
foreach ($files as $file) {
    $to = "$art/$file";
    if (is_file($to) && filesize($to) > 0) {
        $ok++;
        continue;
    }
    $url = $base . '/' . implode('/', array_map('rawurlencode', explode('/', $file)));
    $ch = curl_init($url);
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_FOLLOWLOCATION => true, CURLOPT_TIMEOUT => 60]);
    $body = curl_exec($ch);
    $code = curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    curl_close($ch);
    if ($code !== 200 || $body === false || $body === '') {
        fwrite(STDERR, "missing ($code): $file\n");
        $failed++;
        continue;
    }
    @mkdir(dirname($to), 0777, true);
    file_put_contents($to, $body);
    $ok++;
}
echo "$ok files in place, $failed missing\n";
exit($failed ? 1 : 0);
