"""Check ml/chore_manifest.json, the list of chores the app offers and the model learns.

    python ml/check_manifest.py

Exits with an error, listing every problem, if a movement-checked chore has no
first-person dataset source, or if the manifest is inconsistent in a way that
would let the catalogue and the model disagree. A chore with no source is
checked by a parent (manual): Phase 5 trains on first-person video only, and a
chore no first-person dataset shows cannot be learned.

A chore can share another's class instead of having one (watched_as): it then
carries that chore's model_class, and that chore must have a class of its own.

Sources come in three kinds:
- EPIC-KITCHENS-100 verbs and nouns. When the dataset's own class files are
  present under ml/labels/epic_kitchens_100/, each one is looked up there.
  but_not lists words that rule a narration out; looked_at says the rows only
  count once they are in ml/labels/epic_kitchens_100/segments.csv, whose
  chore_key may also be "none".
- HomER v2: one of its seven categories that hold chores, and words its
  videos' descriptions would use, for shortlisting (DS-2). Its labels are in
  ml/labels/homer_v2/segments.csv (video_id, start, end, chore_key, as
  10_label_homer.py writes them).
- Charades-Ego: the action classes (c000 to c156) its stretches were
  shortlisted by. Its labels are in ml/labels/charades_ego/segments.csv, with
  the same columns.
When a label file is present, every chore_key in it must be a chore in the
manifest (or "other"), and its segments per chore are counted.

"other" may also come from Charades-Ego: its action classes that are no
chore, the shortest and longest clip, how many clips, and a map from its rooms
to the scene head's.
"""
import csv
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MANIFEST = os.path.join(HERE, "chore_manifest.json")
LABELS = os.path.join(HERE, "labels")
SEGMENTS = {name: os.path.join(LABELS, name, "segments.csv") for name in ("homer_v2", "charades_ego", "epic_kitchens_100")}
CHARADES_CLASS = re.compile(r"^c(0\d\d|1[0-4]\d|15[0-6])$")

LOCATIONS = {"kitchen", "bedroom", "study", "outdoor", "other"}
DIFFICULTIES = {"easy", "medium", "hard"}
MODES = {"lstm", "manual"}
KEY = re.compile(r"^[a-z][a-z0-9_]{1,59}$")
HOMER_CATEGORIES = {
    "Cleaning", "Dining Table Tasks", "Laundry & Garment Care",
    "Indoor Plant Activities", "Home Organization", "Food Preparation",
    "Desk & Office Tasks",
}
# The same seven as HomER's data names them: none of them can give "other" clips.
HOMER_CHORE_CODES = {
    "cleaning", "dining_table_tasks", "laundry_garment_care",
    "indoor_plants_activities", "home_organization", "food_preparation",
    "desk_office_tasks",
}


def epic_classes(kind):
    """EPIC-KITCHENS-100 class keys, from EPIC_100_<kind>_classes.csv, or None."""
    path = os.path.join(LABELS, "epic_kitchens_100", f"EPIC_100_{kind}_classes.csv")
    if not os.path.exists(path):
        return None
    with open(path, encoding="utf-8") as f:
        return {row["key"] for row in csv.DictReader(f)}


def label_segments(dataset):
    """A dataset's labelled segments as rows, or None before there is a file."""
    if not os.path.exists(SEGMENTS[dataset]):
        return None
    with open(SEGMENTS[dataset], encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def is_source(source):
    """Whether a source names something to learn from."""
    if source.get("dataset") == "homer_v2":
        return bool(source.get("category")) and bool(source.get("describe"))
    if source.get("dataset") == "charades_ego":
        return bool(source.get("classes"))
    return bool(source.get("verbs") or source.get("nouns"))


def check(manifest):
    problems = []
    datasets = manifest.get("datasets", {})
    categories = {c["key"] for c in manifest.get("categories", [])}
    known = {
        ("epic_kitchens_100", "verbs"): epic_classes("verb"),
        ("epic_kitchens_100", "nouns"): epic_classes("noun"),
    }

    # Each class's number, by the chore it is learned from.
    owners = {c.get("key"): c.get("model_class") for c in manifest.get("chores", [])
              if c.get("verification_mode") == "lstm" and not c.get("watched_as")}
    keys, names, classes = set(), set(), []
    for chore in manifest.get("chores", []):
        key = chore.get("key", "?")
        say = lambda message: problems.append(f"{key}: {message}")

        if not KEY.match(key):
            say("key must be lower_snake_case")
        if key in keys:
            say("key used twice")
        keys.add(key)
        if chore.get("name") in names:
            say("name used twice")
        names.add(chore.get("name"))

        for field in ("name", "description", "icon"):
            if not chore.get(field):
                say(f"no {field}")
        if chore.get("category") not in categories:
            say(f"category {chore.get('category')!r} is not in the category list")
        if chore.get("location") not in LOCATIONS:
            say(f"location {chore.get('location')!r} is not a quest map place")
        if chore.get("difficulty") not in DIFFICULTIES:
            say(f"difficulty {chore.get('difficulty')!r}")
        lo, hi = chore.get("min_age"), chore.get("max_age")
        if not (isinstance(lo, int) and isinstance(hi, int) and 4 <= lo <= hi <= 10):
            say(f"ages {lo}-{hi} must sit within 4-10")
        if not (isinstance(chore.get("points"), int) and chore["points"] > 0):
            say("points must be a whole number above 0")

        mode = chore.get("verification_mode")
        if mode not in MODES:
            say(f"verification_mode {mode!r}")
        elif mode == "lstm":
            shares = chore.get("watched_as")
            if not isinstance(chore.get("model_class"), int):
                say("an lstm chore needs a model_class")
            elif shares and shares not in owners:
                say(f"watched_as {shares!r} is not a chore with a class of its own")
            elif shares and owners[shares] != chore["model_class"]:
                say(f"is watched as {shares}, so its model_class must be {owners[shares]}")
            elif not shares:
                classes.append(chore["model_class"])
            if not (isinstance(chore.get("min_active_seconds"), int) and chore["min_active_seconds"] > 0):
                say("an lstm chore needs min_active_seconds above 0")
        else:
            if any(chore.get(f) is not None for f in ("model_class", "min_active_seconds", "watched_as")):
                say("a manual chore has no model_class, no min_active_seconds and no watched_as")

        # The rule the catalogue rests on: the model only checks what a
        # first-person dataset the team can train from shows. A chore that
        # shares a class rests on its class's sources.
        if mode == "lstm" and not chore.get("watched_as") and not any(is_source(s) for s in chore.get("sources", [])):
            say("no dataset source: a movement-checked chore must map to a first-person dataset (or be manual)")
        for source in chore.get("sources", []):
            dataset = source.get("dataset")
            if dataset not in datasets:
                say(f"source dataset {dataset!r} is not in the dataset list")
            if dataset == "homer_v2":
                if source.get("category") not in HOMER_CATEGORIES:
                    say(f"HomER category {source.get('category')!r} is not one of the seven that hold chores")
                words = source.get("describe")
                if not (isinstance(words, list) and words and all(isinstance(w, str) and w.strip() for w in words)):
                    say("a HomER source needs the words its description would use (describe)")
                continue
            if dataset == "charades_ego":
                listed = source.get("classes")
                if not (isinstance(listed, list) and listed):
                    say("a Charades-Ego source needs the action classes it was shortlisted by (classes)")
                for label in listed or []:
                    if not (isinstance(label, str) and CHARADES_CLASS.match(label)):
                        say(f"Charades has no action class {label!r} (c000 to c156)")
                continue
            for field in ("verbs", "nouns"):
                classes_known = known.get((dataset, field))
                if classes_known is None:
                    continue
                for label in source.get(field, []):
                    if label not in classes_known:
                        say(f"{dataset} has no {field[:-1]} class {label!r}")

    # Where "other" comes from (02_extract_clips.py): EPIC rows by verb and
    # noun, and whole HomER videos from categories that hold no chore.
    for number, source in enumerate(manifest.get("other_sources", []), start=1):
        say = lambda message, n=number: problems.append(f"other_sources[{n}]: {message}")
        dataset = source.get("dataset")
        if dataset not in datasets:
            say(f"source dataset {dataset!r} is not in the dataset list")
        rooms = {c["location"] for c in manifest.get("chores", [])}
        for room in (source.get("scenes") or {}).values():
            if room not in rooms:
                say(f"scene {room!r} is not a place any chore has, so the scene head has no such class")
        if dataset == "charades_ego":
            listed = source.get("classes")
            if not (isinstance(listed, list) and listed):
                say("a Charades-Ego source of 'other' needs classes")
            for label in listed or []:
                if not (isinstance(label, str) and CHARADES_CLASS.match(label)):
                    say(f"Charades has no action class {label!r} (c000 to c156)")
            for field in ("min_seconds", "clip_seconds", "clips"):
                if not (isinstance(source.get(field), (int, float)) and source[field] > 0):
                    say(f"{field} must be a number above 0")
            if (source.get("min_seconds") or 0) > (source.get("clip_seconds") or 0):
                say("min_seconds cannot be more than clip_seconds")
            continue
        if dataset == "homer_v2":
            codes = source.get("category_codes")
            if not (isinstance(codes, list) and codes and all(isinstance(c, str) and c for c in codes)):
                say("a HomER source of 'other' needs category_codes")
            elif set(codes) & HOMER_CHORE_CODES:
                say(f"{', '.join(sorted(set(codes) & HOMER_CHORE_CODES))} holds chores, so cannot give 'other' clips")
            for field in ("videos", "clips_per_video", "clip_seconds"):
                if not (isinstance(source.get(field), (int, float)) and source[field] > 0):
                    say(f"{field} must be a number above 0")
            continue
        if not (source.get("verbs") or source.get("nouns")):
            say("an EPIC source of 'other' needs verbs or nouns")
        for field in ("verbs", "nouns"):
            classes_known = known.get((dataset, field))
            for label in source.get(field, []) if classes_known is not None else []:
                if label not in classes_known:
                    say(f"{dataset} has no {field[:-1]} class {label!r}")

    if sorted(classes) != list(range(len(classes))):
        problems.append(f"model_class numbers must run 0 to {len(classes) - 1} with none repeated, got {sorted(classes)}")
    if manifest.get("other_class") != len(classes):
        problems.append(f"other_class must be {len(classes)}, the class after the last chore")

    for dataset in SEGMENTS:
        for number, row in enumerate(label_segments(dataset) or [], start=2):
            where = f"{dataset}/segments.csv line {number}"
            besides = ("other", "none") if dataset == "epic_kitchens_100" else ("other",)
            if row.get("chore_key") not in keys and row.get("chore_key") not in besides:
                problems.append(f"{where}: {row.get('chore_key')!r} is not a chore in the manifest")
            try:
                if not float(row["start"]) < float(row["end"]):
                    problems.append(f"{where}: start must come before end")
            except (KeyError, TypeError, ValueError):
                problems.append(f"{where}: start and end must be seconds")

    return problems


def main():
    with open(MANIFEST, encoding="utf-8") as f:
        manifest = json.load(f)
    problems = check(manifest)
    if problems:
        for problem in problems:
            print(f"error: {problem}", file=sys.stderr)
        sys.exit(1)

    chores = manifest["chores"]
    lstm = [c for c in chores if c["verification_mode"] == "lstm"]
    unsourced = [c["key"] for c in chores if not c.get("watched_as") and not any(is_source(s) for s in c.get("sources", []))]
    shared = [c for c in lstm if c.get("watched_as")]
    print(f"{len(chores)} chores, {len(lstm)} movement-checked and {len(chores) - len(lstm)} checked by a parent; "
          f"the model learns {len(lstm) - len(shared)} of them, and {len(shared)} share one of those classes")
    if unsourced:
        print("no first-person source yet, so checked by a parent: " + ", ".join(unsourced))
    print("EPIC-KITCHENS labels looked up: " + ("yes" if epic_classes("verb") else "no class files under ml/labels yet (shape checked only)"))
    for dataset, name in (("homer_v2", "HomER"), ("charades_ego", "Charades-Ego"), ("epic_kitchens_100", "EPIC-KITCHENS")):
        segments = label_segments(dataset)
        if segments is None:
            print(f"{name} segments: none labelled yet (labels/{dataset}/segments.csv)")
            continue
        counts = {}
        for row in segments:
            counts[row["chore_key"]] = counts.get(row["chore_key"], 0) + 1
        print(f"{name} segments: {len(segments)}, " + ", ".join(f"{k} {v}" for k, v in sorted(counts.items())))


if __name__ == "__main__":
    main()
