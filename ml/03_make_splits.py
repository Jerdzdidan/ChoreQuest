"""M3, DS-4: split by person and household, never by clip.

    python ml/03_make_splits.py [--seed 7] [--val 0.15] [--test 0.15] [--keep]

Writes data/splits.json: {"train": [...], "val": [...], "test": [...]}, lists
of households. A person or home in training must not appear in testing, or
every number in Chapter 4 is flattering and wrong, so the split is made over
households (EPIC participants, HomER people, your H-numbers), and the script
stops with an error if any household ends up in two splits.

HomER v2 has no participant ids. Its household is the person the labeller
named in 10_label_homer.py ("Recorded by"); a video no one matched to another
counts as its own person. Two videos of one person the labeller did not
recognise could still land on both sides: say so in Chapter 3.

Your own homes, HomER's people, EPIC's participants and Charades-Ego's people
are each split on their own, so every split holds some of each: your in-domain
clips matter most, and HomER is the closest public match to a strapped-on
phone. Within each group, households are shuffled with the seed and dealt out
until each split holds about its share of clips; then households change places,
as long as it helps, until every chore has about its share of homes and of
clips in each split. Without that a chore filmed in a dozen homes could end up
with none to test it on. Only labels and counts are looked at, never how well
anything is recognised.

--keep leaves every household that data/splits.json has in val or test where it
is, and deals the new ones with the same seed. The dealing weighs households
by their clips, so taking a chore out of the model would otherwise move homes
between splits and change the test set that every earlier number was
measured on. A household in train may still change places with the new ones: a
model trained after that has not learned from it, but one trained before it
has, so leave such homes out when comparing the two. Slice B (QA, 6 December)
used it: the split was made with --seed 599 while the model still had nine
chores, and kept with --keep after four of them went to parents. It was kept
again when the model grew to twenty-two chores (25 December). HomER homes that
turned out to be one home then got a new name, and were dealt as new. And again,
with --seed 25, when washing food, reading and homework became chores of their
own (28 December): the seed was taken for moving the fewest homes, which was
three of one clip each, from train to val.
"""
import argparse
import json
import random
from collections import Counter

import pipeline as p


def deal(households, sizes, val, test, rng):
    """Households into train, val and test, about val and test of the clips."""
    order = sorted(households)
    rng.shuffle(order)
    total = sum(sizes[h] for h in order)
    split = {"train": [], "val": [], "test": []}
    filled = Counter()
    for household in order:
        # The split furthest below its share takes the next household.
        want = {"val": val * total - filled["val"], "test": test * total - filled["test"]}
        if len(order) >= 3 and not split["val"]:
            name = "val"
        elif len(order) >= 3 and not split["test"]:
            name = "test"
        else:
            name = max(want, key=want.get) if max(want.values()) > 0 else "train"
        split[name].append(household)
        filled[name] += sizes[household]
    return split


def balance(split, movable, clips, val, test, rng, rounds=30000):
    """Moves households between splits while that brings every chore nearer
    its share of homes and of clips in val and test. split: lists of
    households by name, changed in place; movable: those that may move."""
    share = {"val": val, "test": test}
    count = Counter((c["household"], c["label"]) for c in clips)
    labels_of, homes, size = {}, Counter(), Counter()
    for (household, label), n in count.items():
        labels_of.setdefault(household, {})[label] = n
        homes[label] += 1
        size[label] += n
    where = {h: name for name, households in split.items() for h in households}
    have_homes, have_clips = Counter(), Counter()
    for household, name in where.items():
        for label, n in labels_of.get(household, {}).items():
            have_homes[(name, label)] += 1
            have_clips[(name, label)] += n

    def off(name, label, extra_homes=0, extra_clips=0):
        """How far one chore is from its share in one split."""
        if name == "train":
            return 0.0
        h = (have_homes[(name, label)] + extra_homes) / homes[label] - share[name]
        c = (have_clips[(name, label)] + extra_clips) / size[label] - share[name]
        return h * h + 0.5 * c * c

    order = sorted(movable)
    for _ in range(rounds if order else 0):
        household = rng.choice(order)
        old, new = where[household], rng.choice(["train", "val", "test"])
        if new == old or sum(1 for n in where.values() if n == old) <= 1:
            continue
        gain = 0.0
        for label, n in labels_of[household].items():
            gain += off(old, label) + off(new, label) - off(old, label, -1, -n) - off(new, label, 1, n)
        if gain <= 1e-9:
            continue
        where[household] = new
        for label, n in labels_of[household].items():
            have_homes[(old, label)] -= 1
            have_clips[(old, label)] -= n
            have_homes[(new, label)] += 1
            have_clips[(new, label)] += n
    for name in split:
        split[name] = sorted(h for h, w in where.items() if w == name)


def check(splits):
    seen = {}
    for name, households in splits.items():
        for household in households:
            if household in seen:
                p.fail(f"household {household} is in both {seen[household]} and {name}")
            seen[household] = name


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--seed", type=int, default=7)
    parser.add_argument("--val", type=float, default=0.15)
    parser.add_argument("--test", type=float, default=0.15)
    parser.add_argument("--keep", action="store_true",
                        help="households data/splits.json has in val or test stay there; those in train may still "
                             "move out of it, and new ones are dealt")
    args = parser.parse_args()

    clips = p.read_clips()
    sizes = Counter(c["household"] for c in clips)
    rng = random.Random(args.seed)
    own = {c["household"] for c in clips if c["domain"] == "own"}
    homer = {h for h in sizes if h.startswith("homer-")} - own
    charades = {h for h in sizes if h.startswith("charades-")} - own
    public = set(sizes) - own - homer - charades

    splits = {"train": [], "val": [], "test": []}
    if args.keep and p.SPLITS_JSON.exists():
        with open(p.SPLITS_JSON, encoding="utf-8") as f:
            for name, households in json.load(f).items():
                splits[name] += [h for h in households if h in sizes]
    kept = {h for households in splits.values() for h in households}
    held_out = set(splits["val"]) | set(splits["test"])  # never learned from, before or now
    for group in (own, homer, public, charades):
        if group - kept:
            for name, households in deal(group - kept, sizes, args.val, args.test, rng).items():
                splits[name] += households
    balance(splits, set(sizes) - held_out, clips, args.val, args.test, rng)
    check(splits)
    p.write_json(p.SPLITS_JSON, {name: sorted(households) for name, households in splits.items()})

    print(f"{'split':6} {'homes':>6} {'own homes':>10} {'HomER people':>13} {'clips':>7} {'own clips':>10} {'HomER clips':>12}")
    for name, households in splits.items():
        chosen = set(households)
        rows = [c for c in clips if c["household"] in chosen]
        print(f"{name:6} {len(chosen):>6} {len(chosen & own):>10} {len(chosen & homer):>13} {len(rows):>7} "
              f"{sum(c['domain'] == 'own' for c in rows):>10} {sum(c['household'] in homer for c in rows):>12}")
    labels = sorted({c["label"] for c in clips})
    print(f"\n{'homes (clips) per chore':28} {'train':>12} {'val':>12} {'test':>12}")
    for label in labels:
        cells = []
        for households in splits.values():
            rows = [c for c in clips if c["label"] == label and c["household"] in set(households)]
            cells.append(f"{len({c['household'] for c in rows})} ({len(rows)})")
        print(f"{label:28} " + " ".join(f"{cell:>12}" for cell in cells))
    empty = [(name, label) for name, households in splits.items() for label in labels
             if not any(c["label"] == label and c["household"] in set(households) for c in clips)]
    if empty:
        print("\nChores with no clip in a split (record more homes, or the numbers for them mean little):")
        for name, label in empty:
            print(f"  {name}: {label}")
    print(f"\nWrote {p.SPLITS_JSON.relative_to(p.ML)}. No household is in two splits.")


if __name__ == "__main__":
    main()
