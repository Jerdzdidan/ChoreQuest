import 'package:flutter/material.dart';

/// The attribution HomER v2's licence asks for, as ml/chore_manifest.json
/// gives it.
const homerAttribution = 'HomER v2 by Toloka, CC BY 4.0';

/// The attribution EPIC-KITCHENS-100's licence asks for, as
/// ml/chore_manifest.json gives it.
const epicAttribution = 'EPIC-KITCHENS-100 by Damen et al. (University of Bristol), CC BY-NC 4.0';

/// Every artist named in the credits of the LPC character pieces the app
/// uses (tools/art/lpc/sheet_definitions), as the generator lists them.
const _lpcCharacterArtists = 'Ahmad3366, Benjamin K. Smith (BenCreating), '
    'bluecarrot16, dalonedrau, Durrani, Eliza Wyatt (ElizaWy), Evert, '
    'JaidynReiman, Joe White, Johannes Sjölund (wulax), kheftel, Lanea '
    'Zimmerman (Sharm), Mandi Paugh, Manuel Riecke (MrBeast), Matthew Krohn '
    '(Makrohn), Michael Whitlock (bigbeargames), MuffinElZangano, Napsio '
    '(Vitruvian Studio), Nila122, Nyom, Page, Pierre Vigier (pvigier), Sander '
    'Frenken (castelonia), Stephen Challener (Redshrike), thecilekli, '
    'TheraHedwig, Tracy and William.Thompsonj';

/// Who drew the artwork in ChoreQuest (L2).
///
/// The LPC character and furniture are OGA-BY or CC BY 3.0, which ask for
/// every artist by name. Kenney's packs are CC0 and ask for nothing; they
/// are named because it costs nothing to say so. The badge drawings come from
/// game-icons.net under CC BY 3.0, which does require the author's name
/// beside each one, so every badge is listed with the artist who drew it.
///
/// Below the artwork, the videos the movement check learned from (DS-6).
class CreditsScreen extends StatelessWidget {
  const CreditsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Artwork and credits')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Text(
            'The pictures in ChoreQuest are free artwork made by other people. '
            'These are their names and licences.',
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 24),
          _Source(
            title: 'Liberated Pixel Cup (LPC) character art',
            licence: 'OGA-BY 3.0 or CC BY 3.0 — the artists below must be named '
                '(a few pieces are CC0)',
            url: 'github.com/LiberatedPixelCup/Universal-LPC-Spritesheet-Character-Generator',
            note: 'The character a child dresses up and walks around their room: '
                'its body, faces, hair, clothes, shoes and hats, through the '
                'Universal LPC Spritesheet Character Generator.',
            items: const [_lpcCharacterArtists],
          ),
          const SizedBox(height: 20),
          _Source(
            title: 'LPC Revised furniture',
            licence: 'OGA-BY 3.0 or CC BY 3.0 — the artists below must be named',
            url: 'github.com/ElizaWy/LPC',
            note: 'Everything in a child’s room: the lamps, seats, furniture, '
                'curtains, rugs, pictures and plants.',
            items: const [
              'Eliza Wyatt (DeathsDarling): the fridge, oven, TV, mirror, '
                  'mirror desk, bench, office chair, sofas, rugs, paintings, '
                  'posters and potted plants, and the recolours of all the rest',
              'Lanea Zimmerman (Sharm): the bookshelf, grandfather clock, '
                  'holiday tree, floor lamps, planters, armchairs, loveseats, '
                  'footstools and curtains',
              'BlueCarrot16: the armchairs, loveseats, footstools and curtains',
            ],
          ),
          const SizedBox(height: 20),
          _Source(
            title: 'Kenney',
            licence: 'CC0 1.0 (public domain)',
            url: 'kenney.nl',
            note: 'The older pets, the pictures on the story chapters, and the '
                'alarm sounds.',
            items: const [
              'Animal Pack Redux',
              'Emotes pack',
              '85 Short music jingles',
            ],
          ),
          const SizedBox(height: 20),
          _Source(
            title: 'OpenGameArt.org',
            licence: 'CC0 1.0 (public domain)',
            url: 'opengameart.org',
            note: 'The pets that walk around a child’s room.',
            items: const [
              'Shepardskin: Cat sprites, Dog Sprites',
              'ScratchIO: Animated Wild Animals (rabbit, fox, boar, wolf, bear, deer)',
            ],
          ),
          const SizedBox(height: 20),
          _Source(
            title: 'game-icons.net',
            licence: 'CC BY 3.0 — the artists below must be named',
            url: 'game-icons.net',
            note: 'The badge drawings.',
            items: const [
              'Lorc: Rookie Hero (sprout), Chore Champion (trophy), Study Star '
                  '(open book), Outdoor Explorer (pine tree), Helping Hand (high five)',
              'Delapouite: Kitchen Hero (cooking pot), Bedroom Hero (bunk beds), '
                  'Early Bird (rooster), Weekend Warrior (calendar), Perfect Week '
                  '(checklist), Century Club (star medal), Team Player (team idea)',
              'Carl Olsen: Streak Star (flame)',
            ],
          ),
          const SizedBox(height: 24),
          Text(
            'Nothing here was changed except in size and colour, and the pieces '
            'used were cut from the packs above.',
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 32),
          Semantics(
            header: true,
            child: Text(
              'What the movement check learned from',
              style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 12),
          // Phase 6: CC BY-NC 4.0 asks for the name and the licence, and
          // allows non-commercial use only.
          _Source(
            title: 'EPIC-KITCHENS-100',
            licence: 'CC BY-NC 4.0 — the authors must be named; not for sale',
            url: 'epic-kitchens.github.io',
            note: 'Videos of people working in their own kitchens, filmed from '
                'their own point of view, with every action already marked. The '
                'parts that show a kitchen chore, and some that show other '
                'kitchen work, were cut into short clips for the model to learn '
                'from. No video is inside the app.',
            items: const [epicAttribution],
          ),
          const SizedBox(height: 20),
          // DS-6: CC BY 4.0 asks for the name, the licence and what was changed.
          _Source(
            title: 'HomER v2',
            licence: 'CC BY 4.0 — Toloka must be named',
            url: 'huggingface.co/datasets/toloka/homer-v2',
            note: 'Videos of people doing jobs at home, filmed from their own '
                'point of view. Short stretches of its repair, craft, desk and '
                'bathroom videos were cut into clips, so the model learns what '
                'someone who is not doing a chore looks like. No video is '
                'inside the app.',
            items: const [homerAttribution],
          ),
        ],
      ),
    );
  }
}

class _Source extends StatelessWidget {
  const _Source({
    required this.title,
    required this.licence,
    required this.url,
    required this.note,
    required this.items,
  });

  final String title;
  final String licence;
  final String url;
  final String note;
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            SelectableText(url, style: text.bodyMedium?.copyWith(color: scheme.primary)),
            const SizedBox(height: 2),
            Text(licence, style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 10),
            Text(note, style: text.bodyMedium),
            const SizedBox(height: 10),
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('• ', style: text.bodyMedium),
                    Expanded(child: Text(item, style: text.bodyMedium)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
