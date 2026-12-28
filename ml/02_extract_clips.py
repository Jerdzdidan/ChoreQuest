"""M2: cut the training clips the manifest asks for.

    python ml/02_extract_clips.py --dry-run         # counts only, cuts nothing
    python ml/02_extract_clips.py --list-videos     # the EPIC videos it would use
    python ml/02_extract_clips.py [--jobs 6]        # cut everything not cut yet

Where it looks (all under ml/, none of it committed):

    labels/epic_kitchens_100/EPIC_100_train.csv, EPIC_100_validation.csv,
        EPIC_100_verb_classes.csv, EPIC_100_noun_classes.csv
        (from github.com/epic-kitchens/epic-kitchens-100-annotations)
    labels/epic_kitchens_100/segments.csv         (optional: rows looked at)
    data/raw/epic_kitchens_100/<participant>/videos/<video_id>.MP4   (optional)
    labels/homer_v2/segments.csv and videos.csv   (10_label_homer.py)
    data/homer_v2/videos.json                     (00_intake.py: the video links)
    labels/charades_ego/segments.csv              (video_id, start, end, chore_key)
    data/raw/charades_ego/                        (00_intake.py --charades-ego)
    data/raw/own/<household>/<chore key or other>/<any video>   (M10)

EPIC-KITCHENS-100's videos are full-HD originals of 1 to 6 GB, served by the
University of Bristol (data.bris.ac.uk) at about half a megabyte a second per
connection. So an EPIC video is not downloaded: FFmpeg reads only the seconds a
clip needs, straight from Bristol, with HTTP range requests, and --jobs clips
are cut at once. A video already under data/raw/epic_kitchens_100/ is used
instead. HomER v2's videos are 146 MB to 1 GB each and are read from HomER's
links the same way (a copy under data/raw/homer_v2/ is used instead). Those
links expire: run 00_intake.py again to refresh them, then this; clips already
cut stay cut.

For EPIC-KITCHENS a row is a chore's when its verb is one of the chore's verbs
and one of the row's nouns is one of its nouns (a chore that lists no verbs, or
no nouns, matches on the other alone). A row two chores would both claim is
left out, since a clip labelled two ways teaches the model a contradiction; the
report lists which chores collide, so the manifest can be narrowed. A chore
that shares another's class (watched_as) is cut under that class's key.

Verbs and nouns say little about some chores: "put down cutlery" is a table
being set, a drawer being filled or a sink being emptied. So a source can name
words that rule a row out (but_not), or say that its rows only count once
someone has looked at them (looked_at); and segments.csv holds what they saw,
as video_id, start, end, chore_key ("other", or "none" for no chore at all).
It overrules the verbs and nouns: a row that touches a stretch in it is left
out, and the stretch itself is cut, whole when it is a row of the dataset's and
in pieces of up to 20 seconds otherwise. These come on top of --max-per-chore.

HomER's and Charades-Ego's chore clips come from label files. HomER's videos
run five to ten minutes of one chore, and two moments a minute apart teach more
than sixty seconds in a row, so each video gives 20-second stretches spread
evenly over what is labelled: four to twelve a video, more where a chore has
few videos, leaving out the seconds at a video's ends where the camera is being
started and stopped. Charades-Ego's stretches are a few seconds each and are
kept whole. Some of its videos are upright phone pictures with black bars at
the sides; the bars are cut away, since no phone gives the model any. Your own
recordings are filed by folder.

"other" (not doing any chore) comes from the manifest's other_sources: EPIC
rows matched the same way, claimed as "other" and so also dropped when a chore
claims them too; and evenly spaced stretches of whole HomER videos from the
categories that hold no chore, leaving out any video whose description uses a
chore's words and any that is labelled or marked skipped; and stretches of
Charades-Ego's verified first-person videos in which every action is one the
manifest lists as no chore (a phone, a laptop, sitting, eating, walking about)
and nothing else happens within a second, cut into clips of up to clip_seconds,
at most clips of them in turn from each person. The label files may name "other"
stretches too.

A clip already cut under another label (its chore changed in the manifest or
the label files) is moved to the new one, with its saved features, not cut
again.

Each clip is cut with FFmpeg into data/clips/<label>/, silent, 8 frames a
second, 256 pixels on its short side: the model looks at 192 or 224 pixels four
times a second, and anything more is disk. data/clips.csv lists them: clip,
source, household, start, end (seconds in the source; a whole video is timed
from 0), label, domain, scene. The household is what 03 splits
by: the EPIC participant, the HomER person (as the team marked them; HomER has
no participant ids), the Charades-Ego subject, or your H-number. The scene is
the room the clip was filmed in, where the source says: kitchen for all of
EPIC, Charades-Ego's own room and HomER's category through the manifest's
scenes maps; empty otherwise, and a chore's clip then counts as filmed in the
chore's place on the quest map (pipeline.clip_scene).

The report is the tracker: per chore, clips from EPIC, HomER and your own
videos, and how many homes they come from, with thin classes marked, so gaps
show before training. Your own clips are also tallied per chore and per home.
"""
import argparse
import ast
import csv
import math
import re
import subprocess
import threading
import time
import urllib.error
import urllib.request
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor, as_completed

import pipeline as p

LABELS = p.ML / "labels"
EPIC_LABELS = LABELS / "epic_kitchens_100"
VIDEO_SUFFIXES = {".mp4", ".mov", ".mkv", ".avi", ".webm", ".3gp"}
MIN_SECONDS = 2.0
MAX_SECONDS = 60.0
THIN = 40
FLOOR = 20

# HomER's labelled videos: stretches this long, spread over each video, as many
# as bring a chore's videos near the target together, within these limits.
STRETCH = 20.0
STRETCH_TARGET = 240
STRETCHES = (4, 12)
EDGE = 5.0  # seconds at a video's start and end, where the camera is handled

# Where Bristol serves EPIC-KITCHENS: the 55 original videos (P01_01) by split,
# the 2020 extension (P01_101) by participant.
EPIC_55 = "https://data.bris.ac.uk/datasets/3h91syskeag572hl6tvuovwv4d/videos"
EPIC_100 = "https://data.bris.ac.uk/datasets/2g1n6qdydwa9u22shpxqzp0t8m"
TRIES = 3


def seconds(stamp):
    """EPIC's 00:01:02.345 as seconds."""
    hours, minutes, rest = stamp.split(":")
    return int(hours) * 3600 + int(minutes) * 60 + float(rest)


def read_csv(path):
    with open(path, encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def class_keys(kind):
    path = EPIC_LABELS / f"EPIC_100_{kind}_classes.csv"
    return {int(row["id"]): row["key"] for row in read_csv(path)} if path.exists() else None


def epic_wants(manifest):
    """(label, verbs, nouns, but_not) for every EPIC source whose rows count
    unseen: the chores' (each under its class's key), then other's."""
    classes = p.class_of(manifest)
    sources = [(classes.get(chore["key"], chore["key"]), source)
               for chore in manifest["chores"] for source in chore.get("sources", [])]
    sources += [("other", source) for source in manifest.get("other_sources", [])]
    return [(label, set(source.get("verbs", [])), set(source.get("nouns", [])), re.compile(
                "|".join(rf"\b{re.escape(word)}" for word in source["but_not"])) if source.get("but_not") else None)
            for label, source in sources
            if source["dataset"] == "epic_kitchens_100" and not source.get("looked_at")]


def epic_candidates(manifest):
    verbs, nouns = class_keys("verb"), class_keys("noun")
    files = [EPIC_LABELS / name for name in ("EPIC_100_train.csv", "EPIC_100_validation.csv")]
    if verbs is None or nouns is None or not all(f.exists() for f in files):
        print("EPIC-KITCHENS: label files not found under ml/labels/epic_kitchens_100/; skipped")
        return [], Counter()
    wants, classes = epic_wants(manifest), p.class_of(manifest)
    looked_at = defaultdict(list)
    for row in p.read_rows(p.EPIC_SEGMENTS, p.SEGMENT_COLUMNS):
        looked_at[row["video_id"]].append((float(row["start"]), float(row["end"]), row["chore_key"]))
    found, ambiguous, names = [], Counter(), {}

    def clip(label, video_id, start, end, name):
        participant = video_id.split("_")[0]
        return {
            "label": label,
            "source": "epic_kitchens_100",
            "household": f"epic-{participant}",
            "video": p.RAW / "epic_kitchens_100" / participant / "videos" / f"{video_id}.MP4",
            "video_id": video_id,
            "start": start,
            "end": min(end, start + MAX_SECONDS),
            "name": f"epic_{name}",
            "remote": True,
            "scene": "kitchen",
        }

    for file in files:
        for row in read_csv(file):
            verb = verbs.get(int(row["verb_class"]))
            row_nouns = {nouns.get(int(n)) for n in ast.literal_eval(row["all_noun_classes"])}
            start, end = seconds(row["start_timestamp"]), seconds(row["stop_timestamp"])
            if row["video_id"] in looked_at:
                names[(row["video_id"], round(start, 2), round(end, 2))] = row["narration_id"]
                if any(a < end and start < b for a, b, _ in looked_at[row["video_id"]]):
                    continue
            claims = {key for key, vs, ns, but_not in wants if (not vs or verb in vs) and (not ns or row_nouns & ns)
                      and not (but_not and but_not.search(row["narration"].lower()))}
            if len(claims) > 1:
                ambiguous[tuple(sorted(claims))] += 1
                continue
            if not claims:
                continue
            if end - start >= MIN_SECONDS:
                found.append(clip(claims.pop(), row["video_id"], start, end, row["narration_id"]))
    seen = []
    for video_id, parts in sorted(looked_at.items()):
        for start, end, key in parts:
            label = "other" if key == "other" else classes.get(key)
            if label is None or end - start < MIN_SECONDS:
                continue
            row = names.get((video_id, round(start, 2), round(end, 2)))
            pieces = [(start, end)] if row else stretches(start, end, math.ceil((end - start) / STRETCH))
            seen += [clip(label, video_id, a, b, row or f"{video_id}_{int(a * 10):06d}_{int(b * 10):06d}")
                     | {"looked_at": True} for a, b in pieces]
    return seen + found, ambiguous


def stretches(start, end, count):
    """At most count pieces of STRETCH seconds, evenly spaced over start..end;
    all of it, in pieces of about that length, when it is no longer."""
    length = end - start
    if length <= count * STRETCH:
        pieces = max(1, math.ceil(length / STRETCH))
        return [(start + length * i / pieces, start + length * (i + 1) / pieces) for i in range(pieces)]
    step = (length - STRETCH) / (count - 1) if count > 1 else 0.0
    return [(start + step * i, start + step * i + STRETCH) for i in range(count)]


def homer_candidates(classes):
    """Stretches of every labelled HomER segment of a chore the model learns
    (or "other"), read from HomER's links; and the labelled segments the model
    does not use, counted by chore (a manual chore, until it is switched on).
    classes: every movement-checked chore's class key (pipeline.class_of)."""
    segments = p.read_rows(p.HOMER_SEGMENTS, p.SEGMENT_COLUMNS)
    if not segments:
        print("HomER v2: no segments labelled yet (labels/homer_v2/segments.csv); skipped")
        return [], Counter()
    lengths = {i: float(r.get("duration_sec") or 0) for i, r in p.homer_videos().items()} if p.HOMER_VIDEOS.exists() else {}
    people = {r["video_id"]: r for r in p.read_rows(p.HOMER_PEOPLE, p.PEOPLE_COLUMNS)}
    used, unused = defaultdict(list), Counter()
    for row in segments:
        key = row["chore_key"]
        label = "other" if key == "other" else classes.get(key)
        if label is None:
            unused[key] += 1
            continue
        video_id = str(row["video_id"])
        start, end = max(float(row["start"]), EDGE), float(row["end"])
        if lengths.get(video_id):
            end = min(end, lengths[video_id] - EDGE)
        if end - start >= MIN_SECONDS:
            used[(label, video_id)].append((start, end))
    videos = Counter(label for label, _ in used)
    found = []
    for (label, video_id), parts in used.items():
        count = min(STRETCHES[1], max(STRETCHES[0], round(STRETCH_TARGET / videos[label])))
        total = sum(end - start for start, end in parts)
        for start, end in parts:
            for piece, piece_end in stretches(start, end, max(1, round(count * (end - start) / total))):
                found.append({
                    "label": label,
                    "source": "homer_v2",
                    "household": f"homer-{p.homer_person(video_id, people)}",
                    "video": p.RAW / "homer_v2" / f"{video_id}.mp4",
                    "video_id": video_id,
                    "start": piece,
                    "end": piece_end,
                    "name": f"homer_{video_id}_{int(piece * 10):06d}_{int(piece_end * 10):06d}",
                    "remote": True,
                })
    return found, unused


def chore_words(manifest):
    """Every word a chore's HomER source would use, as patterns."""
    words = {w.lower() for chore in manifest["chores"] for source in chore.get("sources", [])
             if source.get("dataset") == "homer_v2" for w in source.get("describe", [])}
    return [re.compile(r"\b" + re.escape(w) + r"\b") for w in sorted(words)]


def homer_other_candidates(manifest):
    """Evenly spaced stretches of HomER videos from the categories that hold
    no chore, labelled "other", but for the videos someone has looked at:
    the labelled ones say themselves what is a chore, and those marked
    skipped are too near one to be called "other" (people fold towels in the
    personal-care videos). Each video counts as its own person, unless the
    team marked it otherwise."""
    sources = [s for s in manifest.get("other_sources", []) if s["dataset"] == "homer_v2"]
    if not sources:
        return []
    if not p.HOMER_VIDEOS.exists():
        print("HomER v2: data/homer_v2/videos.json not found (run 00_intake.py); its 'other' clips skipped")
        return []
    rows = p.homer_videos()
    patterns = chore_words(manifest)
    people = {r["video_id"]: r for r in p.read_rows(p.HOMER_PEOPLE, p.PEOPLE_COLUMNS)}
    seen = {str(r["video_id"]) for r in p.read_rows(p.HOMER_SEGMENTS, p.SEGMENT_COLUMNS)}
    seen |= {v for v, r in people.items() if r["status"] == "skipped"}
    found = []
    for source in sources:
        queues = []
        for code in sorted(source["category_codes"]):
            videos = [r for r in rows.values() if r.get("category") == code and str(r["id"]) not in seen
                      and not any(pt.search((r.get("description") or "").lower()) for pt in patterns)]
            queues.append(sorted(videos, key=lambda r: int(r["id"])))
        picked = []
        while len(picked) < source["videos"] and any(queues):
            for queue in queues:
                if queue and len(picked) < source["videos"]:
                    picked.append(queue.pop(0))
        length = float(source["clip_seconds"])
        rooms = source.get("scenes", {})
        for row in picked:
            total = float(row.get("duration_sec") or 0)
            count = min(int(source["clips_per_video"]), int(total // length))
            for k in range(count):
                start = max(0.0, total * (k + 1) / (count + 1) - length / 2)
                video_id = str(row["id"])
                found.append({
                    "label": "other",
                    "source": "homer_v2",
                    "household": f"homer-{p.homer_person(video_id, people)}",
                    "video": None,
                    "video_id": video_id,
                    "start": start,
                    "end": min(total, start + length),
                    "name": f"homer_{video_id}_{int(start * 10):06d}",
                    "remote": True,
                    "scene": rooms.get(row.get("category"), ""),
                })
    return found


def charades_stretches(row, allowed, min_seconds, pad=1.0):
    """The stretches of one Charades-Ego video where every annotated action is
    allowed and no other action is within pad seconds: (start, end) pairs of
    at least min_seconds."""
    length = float(row["length"] or 0)
    keep, others = [], []
    for action, start, end in p.charades_actions(row):
        (keep if action in allowed else others).append((start, min(end, length)))
    merged = []
    for start, end in sorted(keep):
        if merged and start <= merged[-1][1]:
            merged[-1][1] = max(merged[-1][1], end)
        else:
            merged.append([start, end])
    found = []
    for start, end in merged:
        pieces = [(start, end)]
        for o_start, o_end in others:
            o_start, o_end = o_start - pad, o_end + pad
            pieces = [q for a, b in pieces for q in ((a, min(b, o_start)), (max(a, o_end), b)) if q[1] > q[0]]
        found += [q for q in pieces if q[1] - q[0] >= min_seconds]
    return found


def charades_rooms(manifest):
    """The scene head's room for each of Charades-Ego's."""
    return {k: v for s in manifest.get("other_sources", []) if s["dataset"] == "charades_ego"
            for k, v in s.get("scenes", {}).items()}


def charades_clip(row, start, end, label, rooms):
    return {
        "label": label,
        "source": "charades_ego",
        "household": f"charades-{row['subject']}",
        "video": p.CHARADES_EGO_VIDEOS / f"{row['id']}.mp4",
        "video_id": row["id"],
        "start": start,
        "end": end,
        "name": f"charades_{row['id']}_{int(start * 10):06d}_{int(end * 10):06d}",
        "remote": False,
        "scene": rooms.get(row["scene"], "other"),
    }


def charades_candidates(manifest):
    """The labelled Charades-Ego stretches of chores the model learns, in
    clips of up to STRETCH seconds, the person filmed as the household; and
    the ones it does not use, counted by chore."""
    segments = p.read_rows(p.CHARADES_SEGMENTS, p.SEGMENT_COLUMNS)
    if not segments:
        return [], Counter()
    rows = p.charades_rows()
    if rows is None:
        print("Charades-Ego: annotations not found (run 00_intake.py --charades-ego); its chore clips skipped")
        return [], Counter()
    classes, rooms = p.class_of(manifest), charades_rooms(manifest)
    found, unused = [], Counter()
    for segment in segments:
        key = segment["chore_key"]
        label = "other" if key == "other" else classes.get(key)
        row = rows.get(segment["video_id"])
        if label is None or row is None:
            unused[key] += 1
            continue
        start, end = float(segment["start"]), float(segment["end"])
        if end - start >= MIN_SECONDS:
            found += [charades_clip(row, a, b, label, rooms)
                      for a, b in stretches(start, end, math.ceil((end - start) / STRETCH))]
    return found, unused


def charades_other_candidates(manifest):
    """"other" clips from Charades-Ego's verified first-person videos: the
    stretches with nothing chore-like in them (charades_stretches), cut into
    clips of up to clip_seconds. The person filmed is the household."""
    sources = [s for s in manifest.get("other_sources", []) if s["dataset"] == "charades_ego"]
    if not sources:
        return []
    rows = p.charades_rows()
    if rows is None:
        print("Charades-Ego: annotations not found (run 00_intake.py --charades-ego); its 'other' clips skipped")
        return []
    # A stretch someone labelled a chore is never "other" as well.
    claimed = defaultdict(list)
    for r in p.read_rows(p.CHARADES_SEGMENTS, p.SEGMENT_COLUMNS):
        claimed[r["video_id"]].append((float(r["start"]), float(r["end"])))
    found = []
    for source in sources:
        allowed, rooms = set(source["classes"]), charades_rooms(manifest)
        least, longest = float(source["min_seconds"]), float(source["clip_seconds"])
        picked = []
        for row in sorted(rows.values(), key=lambda r: r["id"]):
            for start, end in charades_stretches(row, allowed, least):
                while end - start >= least:
                    piece_end = min(end, start + longest)
                    if not any(a < piece_end and start < b for a, b in claimed[row["id"]]):
                        picked.append(charades_clip(row, start, piece_end, "other", rooms))
                    start = piece_end
        found += spread(picked, int(source["clips"]))
    return found


def own_candidates(classes):
    root = p.RAW / "own"
    if not root.exists():
        print("Own recordings: data/raw/own/ not found; skipped")
        return [], []
    found, unknown = [], []
    for household in sorted(d for d in root.iterdir() if d.is_dir()):
        for folder in sorted(d for d in household.iterdir() if d.is_dir()):
            label = "other" if folder.name == "other" else classes.get(folder.name)
            if label is None:
                unknown.append(str(folder.relative_to(p.ML)))
                continue
            for video in sorted(folder.iterdir()):
                if video.suffix.lower() in VIDEO_SUFFIXES:
                    found.append({
                        "label": label,
                        "source": "own",
                        "household": f"own-{household.name}",
                        "video": video,
                        "video_id": video.stem,
                        "start": None,
                        "end": None,
                        "name": f"own_{household.name}_{video.stem}",
                    })
    return found, unknown


def spread(candidates, limit):
    """At most limit clips per chore, taken in turn from each household, so
    one prolific participant does not become the whole class."""
    by_chore = defaultdict(lambda: defaultdict(list))
    for c in candidates:
        by_chore[c["label"]][c["household"]].append(c)
    kept = []
    for households in by_chore.values():
        queues = [list(v) for _, v in sorted(households.items())]
        taken = 0
        while queues and taken < limit:
            for queue in list(queues):
                if not queue:
                    queues.remove(queue)
                    continue
                kept.append(queue.pop(0))
                taken += 1
                if taken >= limit:
                    break
    return kept


_epic_urls = {}
_epic_lock = threading.Lock()


def exists(url):
    request = urllib.request.Request(url, method="HEAD")
    try:
        with urllib.request.urlopen(request, timeout=60):
            return True
    except urllib.error.HTTPError:
        return False


def epic_url(video_id):
    """Where Bristol serves an EPIC video, or None if it does not."""
    with _epic_lock:
        if video_id in _epic_urls:
            return _epic_urls[video_id]
    participant, number = video_id.split("_")
    if len(number) == 3:
        url = f"{EPIC_100}/{participant}/videos/{video_id}.MP4"
    else:
        url = next((u for u in (f"{EPIC_55}/{split}/{participant}/{video_id}.MP4" for split in ("train", "test"))
                    if exists(u)), None)
    with _epic_lock:
        _epic_urls[video_id] = url
    return url


def source_of(candidate, links):
    """The file or link FFmpeg reads a clip from, or None."""
    video = candidate["video"]
    if video is not None and video.exists():
        return str(video)
    if not candidate.get("remote"):
        return None
    if candidate["source"] == "epic_kitchens_100":
        return epic_url(candidate["video_id"])
    link = links.get(candidate["video_id"])
    return link["download_url"] if link else None


def cut(candidate, out, source):
    """Silent, 8 frames a second, 256 on the short side, upright. From a link,
    FFmpeg reads only the seconds it needs. Written beside its place and moved
    there when whole, so stopping the script never leaves half a clip that the
    next run would take for a finished one."""
    command = ["ffmpeg", "-v", "error", "-y"]
    if source.startswith("http"):
        command += ["-reconnect", "1", "-reconnect_on_network_error", "1", "-reconnect_delay_max", "20",
                    "-rw_timeout", "120000000"]
    if candidate["start"] is not None:
        command += ["-ss", f"{candidate['start']:.3f}", "-to", f"{candidate['end']:.3f}"]
    elif candidate["source"] == "own":
        command += ["-t", f"{MAX_SECONDS}"]
    crop = "crop={}:{}:{}:{},".format(*p.picture_of(candidate["video"])) if candidate["source"] == "charades_ego" else ""
    scale = (f"{crop}fps={p.CLIP_FPS},"
             f"scale='if(gt(iw,ih),-2,{p.SHORT_SIDE})':'if(gt(iw,ih),{p.SHORT_SIDE},-2)'")
    command += ["-i", source, "-an", "-vf", scale,
                "-c:v", "libx264", "-preset", "veryfast", "-crf", "23", "-pix_fmt", "yuv420p", "-f", "mp4"]
    out.parent.mkdir(parents=True, exist_ok=True)
    half = out.with_suffix(".part")
    try:
        subprocess.run([*command, str(half)], check=True, capture_output=True)
        half.replace(out)
    finally:
        half.unlink(missing_ok=True)


def cut_with_retries(candidate, out, links):
    """Cuts one clip, trying again after a network hiccup. Returns
    "cut", "missing" or "failed"."""
    source = source_of(candidate, links)
    if source is None:
        return "missing"
    for attempt in range(TRIES):
        try:
            cut(candidate, out, source)
            return "cut"
        except subprocess.CalledProcessError:
            if not source.startswith("http"):
                break
            time.sleep(5 * (attempt + 1))
    return "failed"


def already_cut(name, out):
    """The same clip under another label, moved to this one with its saved
    features; False when there is none."""
    for path in p.CLIPS.glob(f"*/{name}.mp4"):
        if path == out:
            continue
        out.parent.mkdir(parents=True, exist_ok=True)
        path.replace(out)
        old, new = p.FEATURES / path.parent.name / f"{name}.npz", p.FEATURES / out.parent.name / f"{name}.npz"
        if old.exists():
            new.parent.mkdir(parents=True, exist_ok=True)
            old.replace(new)
        return True
    return False


def row_for(c, out, dry_run=False):
    # Whole videos (your own) are timed from the clip itself.
    start, end = c["start"], c["end"]
    if start is None:
        start, end = 0.0, (p.video_seconds(out) if not dry_run else 0.0)
    return {
        "clip": str(out.relative_to(p.CLIPS).as_posix()),
        "source": c["source"],
        "household": c["household"],
        "start": f"{start:.3f}",
        "end": f"{end:.3f}",
        "label": c["label"],
        "domain": "own" if c["source"] == "own" else "public",
        "scene": c.get("scene", ""),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--dry-run", action="store_true", help="count and report; cut nothing")
    parser.add_argument("--list-videos", action="store_true", help="write data/epic_videos_needed.txt and stop")
    parser.add_argument("--max-per-chore", type=int, default=400, help="EPIC rows matched by verb and noun kept per chore (default 400)")
    parser.add_argument("--jobs", type=int, default=6, help="clips cut at once (default 6)")
    parser.add_argument("--offline", action="store_true",
                        help="cut nothing from the web: go on with the clips and videos on disk, "
                             "for when a dataset's server is slow (a later run fetches the rest)")
    args = parser.parse_args()

    manifest = p.load_manifest()
    keys, classes = p.class_keys(manifest), p.class_of(manifest)
    epic, ambiguous = epic_candidates(manifest)
    homer, unused = homer_candidates(classes)
    charades, unused_charades = charades_candidates(manifest)
    own, unknown = own_candidates(classes)
    wanted = [c for c in epic if c["label"] in keys]
    # Someone picked the ones they looked at: they come on top of --max-per-chore.
    public = [c for c in wanted if c.get("looked_at")]
    public += spread([c for c in wanted if not c.get("looked_at")], args.max_per_chore)
    public += homer + charades
    public += homer_other_candidates(manifest)
    public += charades_other_candidates(manifest)
    chosen = public + own

    if args.list_videos:
        needed = sorted({c["video_id"] for c in public if c["source"] == "epic_kitchens_100"})
        p.DATA.mkdir(parents=True, exist_ok=True)
        (p.DATA / "epic_videos_needed.txt").write_text("\n".join(needed) + "\n", encoding="utf-8")
        print(f"{len(needed)} EPIC-KITCHENS videos are needed; listed in data/epic_videos_needed.txt")
        return

    if not args.dry_run:
        p.need_ffmpeg()
    links = p.homer_videos() if not args.dry_run and p.HOMER_VIDEOS.exists() else {}
    results = [None] * len(chosen)
    missing, failed, to_fetch = Counter(), Counter(), Counter()
    pooled, moved = [], 0
    for i, c in enumerate(chosen):
        out = p.CLIPS / c["label"] / f"{c['name']}.mp4"
        if not out.exists() and not args.dry_run and c["source"] != "own" and already_cut(c["name"], out):
            moved += 1
        if out.exists():
            results[i] = row_for(c, out, args.dry_run)
            continue
        local = c["video"] is not None and c["video"].exists()
        if not local and (args.offline or not c.get("remote")):
            missing[c["source"]] += 1
            continue
        if args.dry_run:
            if local:
                results[i] = row_for(c, out, True)
            else:
                to_fetch[c["source"]] += 1
            continue
        pooled.append((i, c, out))

    if moved:
        print(f"{moved} clips already cut under another label, moved.")
    if pooled:
        print(f"Cutting {len(pooled)} clips, {args.jobs} at a time"
              f" ({sum(1 for _, c, _ in pooled if c['video'] is None or not c['video'].exists())} read from the web)...")
        done = 0
        with ThreadPoolExecutor(max_workers=args.jobs) as pool:
            futures = {pool.submit(cut_with_retries, c, out, links): (i, c, out) for i, c, out in pooled}
            for future in as_completed(futures):
                i, c, out = futures[future]
                outcome = future.result()
                if outcome == "cut":
                    results[i] = row_for(c, out)
                elif outcome == "missing":
                    missing[c["source"]] += 1
                else:
                    failed[c["source"]] += 1
                done += 1
                if done % 50 == 0 or done == len(pooled):
                    print(f"  {done} of {len(pooled)} ({sum(failed.values())} failed)", flush=True)

    rows = [r for r in results if r is not None]
    if not args.dry_run:
        p.CLIPS_CSV.parent.mkdir(parents=True, exist_ok=True)
        with open(p.CLIPS_CSV, "w", encoding="utf-8", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=p.CLIP_COLUMNS)
            writer.writeheader()
            writer.writerows(rows)

    report(keys, rows, chosen, missing, failed, to_fetch, ambiguous, unknown, args.dry_run)
    manual = [c for c in epic if c["label"] not in keys]
    if manual:
        homes = defaultdict(set)
        for c in manual:
            homes[c["label"]].add(c["household"])
        print("\nEPIC clips for chores a parent checks now (manual), not cut: "
              + ", ".join(f"{k} {n} from {len(homes[k])} homes" for k, n in sorted(Counter(c["label"] for c in manual).items())))
    for name, left in (("HomER", unused), ("Charades-Ego", unused_charades)):
        if left:
            print(f"\n{name} segments for chores the model does not check (manual), not cut: "
                  + ", ".join(f"{k} {v}" for k, v in sorted(left.items())))
    if unused:
        print("Switch a chore to lstm in the manifest once it has enough of them.")


def report(keys, rows, chosen, missing, failed, to_fetch, ambiguous, unknown, dry_run):
    cut = Counter((r["label"], r["source"]) for r in rows)
    wanted = Counter(c["label"] for c in chosen)
    homes = defaultdict(set)
    for c in chosen:
        homes[c["label"]].add(c["household"])
    print()
    print(f"{'chore':34} {'EPIC':>5} {'HomER':>6} {'Chrd':>5} {'own':>5} {'cut':>6} {'of':>6} {'homes':>6}")
    for key in keys:
        epic, homer, own = cut[(key, "epic_kitchens_100")], cut[(key, "homer_v2")], cut[(key, "own")]
        charades = cut[(key, "charades_ego")]
        total = epic + homer + charades + own
        mark = ""
        if wanted[key] < FLOOR:
            mark = "  <- under the floor"
        elif wanted[key] < THIN:
            mark = "  <- thin"
        print(f"{key:34} {epic:>5} {homer:>6} {charades:>5} {own:>5} {total:>6} {wanted[key]:>6} {len(homes[key]):>6}{mark}")
    print(f"{'total':34} {sum(v for (_, s), v in cut.items() if s == 'epic_kitchens_100'):>5} "
          f"{sum(v for (_, s), v in cut.items() if s == 'homer_v2'):>6} "
          f"{sum(v for (_, s), v in cut.items() if s == 'charades_ego'):>5} {sum(v for (_, s), v in cut.items() if s == 'own'):>5} "
          f"{len(rows):>6} {len(chosen):>6}")
    if to_fetch:
        print("\nTo cut from the web: " + ", ".join(f"{k} {v}" for k, v in to_fetch.items()))
    if missing:
        print("\nClips whose video is not on disk or could not be reached, so not cut: "
              + ", ".join(f"{k} {v}" for k, v in missing.items()))
    if failed:
        print("FFmpeg could not cut: " + ", ".join(f"{k} {v}" for k, v in failed.items())
              + ". Run again to retry them; for HomER, run 00_intake.py first if its links have expired.")
    if ambiguous:
        print()
        print(f"EPIC rows that more than one label claims, left out ({sum(ambiguous.values())}). The manifest's")
        print("verbs and nouns overlap here; narrowing them gives these chores their clips back:")
        for chores, count in ambiguous.most_common(12):
            print(f"  {count:6}  {' / '.join(chores)}")
    if unknown:
        print("Folders under data/raw/own/ that are not a chore key or 'other', skipped:")
        for folder in unknown:
            print(f"  {folder}")

    own = [r for r in rows if r["domain"] == "own"]
    if own:
        homes_own = sorted({r["household"] for r in own})
        tally = Counter((r["label"], r["household"]) for r in own)
        print("\nYour own clips, per chore and home (M10 asks for 40 per chore across 6 homes):")
        print(f"{'chore':34} " + " ".join(f"{h.removeprefix('own-'):>5}" for h in homes_own) + "  total")
        for key in keys:
            line = [tally[(key, h)] for h in homes_own]
            print(f"{key:34} " + " ".join(f"{n:>5}" for n in line) + f"  {sum(line):>5}")
    if dry_run:
        print("\nDry run: nothing was cut and data/clips.csv was not written.")


if __name__ == "__main__":
    main()
