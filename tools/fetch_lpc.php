<?php
/**
 * Download the LPC character pieces ChoreQuest uses, and their credits.
 *
 *     php tools/fetch_lpc.php
 *
 * From the Universal LPC Spritesheet Character Generator
 * (github.com/LiberatedPixelCup/Universal-LPC-Spritesheet-Character-Generator)
 * it fetches only the walk and idle sheets of the items listed below, for
 * the teen body, into tools/art/lpc/spritesheets/<same path>, and each
 * item's definition (which names its artists and licences) into
 * tools/art/lpc/sheet_definitions/<same path>. The colour palettes are in
 * tools/art/lpc/palette_definitions. tools/export_character.php turns these
 * into the app's pictures.
 *
 * Every item kept here is licensed CC0, CC-BY or OGA-BY (credit, no
 * share-alike); the credits screen names every artist. Re-running fetches
 * only what is missing.
 */

$root = dirname(__DIR__);
$art = "$root/tools/art/lpc";
$base = 'https://raw.githubusercontent.com/LiberatedPixelCup/Universal-LPC-Spritesheet-Character-Generator/master';

// [definition file, sheet folder(s), pre-coloured variants or null for the base sheet]
$items = [
    // The body and the two heads, recoloured to each skin tone.
    ['body/body.json', ['body/bodies/teen'], null],
    ['head/heads/human/heads_human_male.json', ['head/heads/human/male'], null],
    ['head/heads/human/heads_human_female.json', ['head/heads/human/female'], null],

    // Hair, recoloured to each hair colour.
    ['hair/short/hair_plain.json', ['hair/plain/adult'], null],
    ['hair/short/hair_cowlick.json', ['hair/cowlick/adult'], null],
    ['hair/bald/hair_buzzcut.json', ['hair/buzzcut/adult'], null],
    ['hair/curly/hair_curly_short.json', ['hair/curly_short/adult'], null],
    ['hair/afro/hair_afro.json', ['hair/afro/adult'], null],
    ['hair/bob/hair_bob.json', ['hair/bob/adult'], null],
    ['hair/short/hair_page.json', ['hair/page/adult'], null],
    ['hair/long/hair_long_straight.json', ['hair/long_straight/adult'], null],
    ['hair/braids/hair_bangs_bun.json', ['hair/bangs_bun/adult'], null],
    ['hair/braids/hair_high_ponytail.json', ['hair/high_ponytail/adult/fg', 'hair/high_ponytail/adult/bg'], null],
    ['hair/braids/hair_braid.json', ['hair/braid/adult/fg', 'hair/braid/adult/bg'], null],
    ['hair/xlong/hair_princess.json', ['hair/princess/adult/fg', 'hair/princess/adult/bg'], null],

    // Tops, recoloured.
    ['torso/shirts/shortsleeve/torso_clothes_shortsleeve.json', ['torso/clothes/shortsleeve/shortsleeve/teen'], null],
    ['torso/shirts/shortsleeve/torso_clothes_shortsleeve_polo.json', ['torso/clothes/shortsleeve/shortsleeve_polo/teen'], null],
    ['torso/shirts/longsleeve/torso_clothes_longsleeve2.json', ['torso/clothes/longsleeve/longsleeve2/teen'], null],
    ['torso/shirts/longsleeve/torso_clothes_longsleeve2_cardigan.json', ['torso/clothes/longsleeve/longsleeve2_cardigan/teen'], null],
    ['torso/shirts/sleeveless/torso_clothes_sleeveless2.json', ['torso/clothes/sleeveless/sleeveless2/teen'], null],
    ['torso/aprons/torso_aprons_overalls.json', ['torso/aprons/overalls/teen'], ['blue', 'red', 'green']],
    ['torso/armour/torso_armour_leather.json', ['torso/armour/leather/teen'], null],
    ['torso/armour/torso_armour_plate.json', ['torso/armour/plate/teen'], null],
    ['torso/armour/torso_armour_legion.json', ['torso/armour/legion/teen'], null],

    // Bottoms and shoes, recoloured.
    ['legs/pants/legs_pants.json', ['legs/pants/thin'], null],
    ['legs/shorts/legs_shorts.json', ['legs/shorts/shorts/thin'], null],
    ['legs/skirts/legs_skirts_plain.json', ['legs/skirts/plain/thin'], null],
    ['legs/leggings/legs_leggings.json', ['legs/leggings/thin'], null],
    ['legs/pants/legs_cuffed.json', ['legs/cuffed/thin'], null],
    ['feet/shoes/feet_shoes_basic.json', ['feet/shoes/basic/thin'], null],
    ['feet/boots/feet_boots_basic.json', ['feet/boots/basic/thin'], null],
    ['feet/boots/feet_boots_rim.json', ['feet/boots/rimmed/thin'], null],
    ['feet/feet_sandals.json', ['feet/sandals/thin'], null],

    // Hats: the fabric ones come in fixed colours, the helmets recoloured.
    ['headwear/hats/caps/hat_cap_leather.json', ['hat/cloth/leather_cap/adult'], ['brown', 'blue']],
    ['headwear/hats/caps/hat_cap_leather_feather.json', ['hat/cloth/leather_cap/feather/adult'], ['red']],
    ['headwear/hats/tricorne/hat_tricorne.json', ['hat/pirate/tricorne/basic/adult'], ['black']],
    ['headwear/hats/athwart/hat_bicorne_athwart_captain.json', ['hat/pirate/bicorne/athwart/captain/adult'], ['navy']],
    // A feather is its own piece, worn on its hat.
    ['headwear/hats/caps/hat_cap_bonnie.json', ['hat/pirate/bonnie/adult'], ['navy']],
    ['headwear/hats/caps/hat_cap_bonnie_feather.json', ['hat/pirate/bonnie/feather/adult'], ['red']],
    ['headwear/hats/caps/hat_cap_cavalier.json', ['hat/pirate/cavalier/adult'], ['purple']],
    ['headwear/hats/caps/hat_cap_cavalier_feather.json', ['hat/pirate/cavalier/feather/adult'], ['purple', 'white']],
    ['headwear/hats/magic/hat_magic_celestial.json', ['hat/magic/celestial/adult'], ['blue']],
    ['headwear/hats/magic/hat_magic_celestial_moon.json', ['hat/magic/celestial_moon/adult'], ['purple']],
    ['headwear/hats/holiday/hat_holiday_christmas.json', ['hat/holiday/christmas/adult'], ['red', 'green']],
    ['headwear/helmets/helmets/hat_helmet_barbarian_viking.json', ['hat/helmet/barbarian_viking/adult'], null],
    ['headwear/helmets/helmets/hat_helmet_spangenhelm_viking.json', ['hat/helmet/spangenhelm_viking/adult'], null],
    ['headwear/helmets/helmets/hat_helmet_legion.json', ['hat/helmet/legion/adult'], null],
    ['headwear/helmets/helmets/hat_helmet_armet.json', ['hat/helmet/armet/adult'], null],
    ['headwear/helmets/helmets/hat_helmet_xeon.json', ['hat/helmet/xeon/adult'], null],
];

function fetch(string $url, string $to): bool
{
    if (is_file($to) && filesize($to) > 0) return true;
    @mkdir(dirname($to), 0777, true);
    $ch = curl_init($url);
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_FOLLOWLOCATION => true, CURLOPT_TIMEOUT => 60]);
    $body = curl_exec($ch);
    $code = curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    curl_close($ch);
    if ($code !== 200 || $body === false || $body === '') {
        fwrite(STDERR, "missing ($code): $url\n");
        return false;
    }
    file_put_contents($to, $body);
    return true;
}

$ok = 0;
$failed = 0;
foreach ($items as [$definition, $folders, $variants]) {
    fetch("$base/sheet_definitions/$definition", "$art/sheet_definitions/$definition") ? $ok++ : $failed++;
    foreach ($folders as $folder) {
        foreach (['walk', 'idle'] as $anim) {
            $paths = $variants === null ? ["$anim.png"] : array_map(fn ($v) => "$anim/$v.png", $variants);
            foreach ($paths as $p) {
                $url = "$base/spritesheets/" . str_replace(' ', '%20', "$folder/$p");
                fetch($url, "$art/spritesheets/$folder/$p") ? $ok++ : $failed++;
            }
        }
    }
}
echo "$ok files in place, $failed missing\n";
exit($failed ? 1 : 0);
