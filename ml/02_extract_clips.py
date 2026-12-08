"""M2: cut the training clips the manifest asks for.

    python ml/02_extract_clips.py --dry-run         # counts only, cuts nothing
    python ml/02_extract_clips.py --list-videos     # the EPIC videos it would use
    python ml/02_extract_clips.py [--jobs 6]        # cut everything not cut yet

Where it looks (all under ml/, none of it committed):

    labels/epic_kitchens_100/EPIC_100_train.csv, EPIC_100_validation.csv,
        EPIC_100_verb_classes.csv, EPIC_100_noun_classes.csv
        (from github.com/epic-kitchens/epic-kitchens-100-annotations)
    data/raw/epic_kitchens_100/<participant>/videos/<video_id>.MP4   (optional)
    labels/homer_v2/segments.csv and videos.csv   (the team's, 10_label_homer.py)
    data/homer_v2/videos.json                     (00_intake.py: the video links)
    data/raw/own/<household>/<chore key or other>/<any video>   (M10)

EPIC-KITCHENS-100's videos are full-HD originals of 1 to 6 GB, served by the
University of Bristol (data.bris.ac.uk) at about half a megabyte a second per
connection. So an EPIC video is not downloaded: FFmpeg reads only the seconds a
clip needs, straight from Bristol, with HTTP range requests, and --jobs clips
are cut at once. A video already under data/raw/epic_kitchens_100/ is used
instead. The "other" clips from HomER (below) are cut from HomER's links the
same way.

HomER v2's labelled videos are 146 MB to 1 GB each, so they are fetched one at
a time: downloaded to data/raw/homer_v2/, every segment cut, then the original
deleted, so the disk holds one video at most. A link that has expired stops the
run with a note to run 00_intake.py again, which refreshes them; clips already
cut stay cut.

For EPIC-KITCHENS a row is a chore's when its verb is one of the chore's verbs
and one of the row's nouns is one of its nouns (a chore that lists no verbs, or
no nouns, matches on the other alone). A row two chores would both claim is
left out, since a clip labelled two ways teaches the model a contradiction; the
report lists which chores collide, so the manifest can be narrowed. HomER's
segments are labelled by chore (the team's labels), and every one is kept;
one longer than a minute becomes consecutive clips of up to a minute. Your own
recordings are filed by folder.

"other" (not doing any chore) comes from the manifest's other_sources: EPIC
rows matched the same way, claimed as "other" and so also dropped when a chore
claims them too; and evenly spaced stretches of whole HomER videos from the
categories that hold no chore, leaving out any video whose description uses a
chore's words; and stretches of Charades-Ego's verified first-person videos in
which every action is one the manifest lists as no chore (reading, a phone, a
laptop, sitting, walking about) and nothing else happens within a second, cut
into clips of up to clip_seconds, at most clips of them in turn from each
person. Its videos come from 00_intake.py --charades-ego.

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
    """(label, verbs, nouns) for every EPIC source: the chores', then other's."""
    wants = []
    for chore in manifest["chores"]:
        for source in chore.get("sources", []):
            if source["dataset"] == "epic_kitchens_100":
                wants.append((chore["key"], set(source.get("verbs", [])), set(source.get("nouns", []))))
    for source in manifest.get("other_sources", []):
        if source["dataset"] == "epic_kitchens_100":
            wants.append(("other", set(source.get("verbs", [])), set(source.get("nouns", []))))
    return wants


def epic_candidates(manifest):
    verbs, nouns = class_keys("verb"), class_keys("noun")
    files = [EPIC_LABELS / name for name in ("EPIC_100_train.csv", "EPIC_100_validation.csv")]
    if verbs is None or nouns is None or not all(f.exists() for f in files):
        print("EPIC-KITCHENS: label files not found under ml/labels/epic_kitchens_100/; skipped")
        return [], Counter()
    wants = epic_wants(manifest)
    found, ambiguous = [], Counter()
    for file in files:
        for row in read_csv(file):
            verb = verbs.get(int(row["verb_class"]))
            row_nouns = {nouns.get(int(n)) for n in ast.literal_eval(row["all_noun_classes"])}
            claims = {key for key, vs, ns in wants if (not vs or verb in vs) and (not ns or row_nouns & ns)}
            if len(claims) > 1:
                ambiguous[tuple(sorted(claims))] += 1
                continue
            if not claims:
                continue
            start, end = seconds(row["start_timestamp"]), seconds(row["stop_timestamp"])
            if end - start < MIN_SECONDS:
                continue
            participant = row["participant_id"]
            found.append({
                "label": claims.pop(),
                "source": "epic_kitchens_100",
                "household": f"epic-{participant}",
                "video": p.RAW / "epic_kitchens_100" / participant / "videos" / f"{row['video_id']}.MP4",
                "video_id": row["video_id"],
                "start": start,
                "end": min(end, start + MAX_SECONDS),
                "name": f"epic_{row['narration_id']}",
                "remote": True,
                "scene": "kitchen",
            })
    return found, ambiguous


def homer_candidates(keys):
    """Every labelled HomER segment of a chore the model learns (or "other"),
    cut into clips of up to a minute; and the labelled segments the model does
    not use, counted by chore (a manual chore, until it is switched on)."""
    segments = p.read_rows(p.HOMER_SEGMENTS, p.SEGMENT_COLUMNS)
    if not segments:
        print("HomER v2: no segments labelled yet (labels/homer_v2/segments.csv); skipped")
        return [], Counter()
    people = {r["video_id"]: r for r in p.read_rows(p.HOMER_PEOPLE, p.PEOPLE_COLUMNS)}
    found, unused = [], Counter()
    for row in segments:
        key = row["chore_key"]
        if key not in keys:
            unused[key] += 1
            continue
        video_id = str(row["video_id"])
        start, end = float(row["start"]), float(row["end"])
        while end - start >= MIN_SECONDS:
            piece = min(end, start + MAX_SECONDS)
            found.append({
                "label": key,
                "source": "homer_v2",
                "household": f"homer-{p.homer_person(video_id, people)}",
                "video": p.RAW / "homer_v2" / f"{video_id}.mp4",
                "video_id": video_id,
                "start": start,
                "end": piece,
                "name": f"homer_{video_id}_{int(start * 10):06d}",
            })
            start = piece
    return found, unused


def chore_words(manifest):
    """Every word a chore's HomER source would use, as patterns."""
    words = {w.lower() for chore in manifest["chores"] for source in chore.get("sources", [])
             if source.get("dataset") == "homer_v2" for w in source.get("describe", [])}
    return [re.compile(r"\b" + re.escape(w) + r"\b") for w in sorted(words)]


def homer_other_candidates(manifest):
    """Evenly spaced stretches of HomER videos from the categories that hold
    no chore, labelled "other". Each video counts as its own person, unless the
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
    found = []
    for source in sources:
        queues = []
        for code in sorted(source["category_codes"]):
            videos = [r for r in rows.values() if r.get("category") == code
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
    for item in filter(None, (row["actions"] or "").split(";")):
        cls, start, end = item.split()
        (keep if cls in allowed else others).append((float(start), min(float(end), length)))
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


def charades_other_candidates(manifest):
    """"other" clips from Charades-Ego's verified first-person videos: the
    stretches with nothing chore-like in them (charades_stretches), cut into
    clips of up to clip_seconds. The person filmed is the household."""
    sources = [s for s in manifest.get("other_sources", []) if s["dataset"] == "charades_ego"]
    if not sources:
        return []
    files = [p.CHARADES_EGO / name for name in p.CHARADES_EGO_CSVS]
    if not all(f.exists() for f in files):
        print("Charades-Ego: annotations not found (run 00_intake.py --charades-ego); its 'other' clips skipped")
        return []
    rows = [r for f in files for r in read_csv(f) if r["egocentric"] == "Yes" and r["verified"] == "Yes"]
    found = []
    for source in sources:
        allowed, rooms = set(source["classes"]), source.get("scenes", {})
        least, longest = float(source["min_seconds"]), float(source["clip_seconds"])
        picked = []
        for row in sorted(rows, key=lambda r: r["id"]):
            for start, end in charades_stretches(row, allowed, least):
                while end - start >= least:
                    piece_end = min(end, start + longest)
                    picked.append({
                        "label": "other",
                        "source": "charades_ego",
                        "household": f"charades-{row['subject']}",
                        "video": p.CHARADES_EGO_VIDEOS / f"{row['id']}.mp4",
                        "video_id": row["id"],
                        "start": start,
                        "end": piece_end,
                        "name": f"charades_{row['id']}_{int(start * 10):06d}",
                        "remote": False,
                        "scene": rooms.get(row["scene"], "other"),
                    })
                    start = piece_end
        found += spread(picked, int(source["clips"]))
    return found


def download(url, out):
    """One HomER video, streamed to disk. False when its link has expired."""
    out.parent.mkdir(parents=True, exist_ok=True)
    partial = out.with_suffix(".part")
    try:
        with urllib.request.urlopen(url, timeout=120) as response, open(partial, "wb") as f:
            while True:
                chunk = response.read(1 << 20)
                if not chunk:
                    break
                f.write(chunk)
    except urllib.error.HTTPError as e:
        partial.unlink(missing_ok=True)
        if e.code in (401, 403, 404):
            return False
        raise
    partial.replace(out)
    return True


def own_candidates(keys):
    root = p.RAW / "own"
    if not root.exists():
        print("Own recordings: data/raw/own/ not found; skipped")
        return [], []
    found, unknown = [], []
    for household in sorted(d for d in root.iterdir() if d.is_dir()):
        for folder in sorted(d for d in household.iterdir() if d.is_dir()):
            if folder.name not in keys:
                unknown.append(str(folder.relative_to(p.ML)))
                continue
            for video in sorted(folder.iterdir()):
                if video.suffix.lower() in VIDEO_SUFFIXES:
                    found.append({
                        "label": folder.name,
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
    FFmpeg reads only the seconds it needs."""
    command = ["ffmpeg", "-v", "error", "-y"]
    if source.startswith("http"):
        command += ["-reconnect", "1", "-reconnect_on_network_error", "1", "-reconnect_delay_max", "20",
                    "-rw_timeout", "120000000"]
    if candidate["start"] is not None:
        command += ["-ss", f"{candidate['start']:.3f}", "-to", f"{candidate['end']:.3f}"]
    elif candidate["source"] == "own":
        command += ["-t", f"{MAX_SECONDS}"]
    scale = (f"fps={p.CLIP_FPS},"
             f"scale='if(gt(iw,ih),-2,{p.SHORT_SIDE})':'if(gt(iw,ih),{p.SHORT_SIDE},-2)'")
    command += ["-i", source, "-an", "-vf", scale,
                "-c:v", "libx264", "-preset", "veryfast", "-crf", "23", "-pix_fmt", "yuv420p", str(out)]
    out.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(command, check=True, capture_output=True)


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
            out.unlink(missing_ok=True)
            if not source.startswith("http"):
                break
            time.sleep(5 * (attempt + 1))
    return "failed"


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
    parser.add_argument("--max-per-chore", type=int, default=400, help="public clips kept per chore (default 400)")
    parser.add_argument("--jobs", type=int, default=6, help="clips cut at once (default 6)")
    args = parser.parse_args()

    manifest = p.load_manifest()
    keys = p.class_keys(manifest)
    epic, ambiguous = epic_candidates(manifest)
    homer, unused = homer_candidates(set(keys))
    own, unknown = own_candidates(set(keys))
    public = spread([c for c in epic if c["label"] in keys], args.max_per_chore)
    public += spread(homer_other_candidates(manifest), args.max_per_chore)
    public += spread(charades_other_candidates(manifest), args.max_per_chore)
    chosen = public + homer + own

    if args.list_videos:
        needed = sorted({c["video_id"] for c in public if c["source"] == "epic_kitchens_100"})
        p.DATA.mkdir(parents=True, exist_ok=True)
        (p.DATA / "epic_videos_needed.txt").write_text("\n".join(needed) + "\n", encoding="utf-8")
        print(f"{len(needed)} EPIC-KITCHENS videos are needed; listed in data/epic_videos_needed.txt")
        return

    if not args.dry_run:
        p.need_ffmpeg()
    links = p.homer_videos() if not args.dry_run and p.HOMER_VIDEOS.exists() else {}
    expired = False
    results = [None] * len(chosen)
    missing, failed, to_fetch = Counter(), Counter(), Counter()
    pooled = []
    # HomER's labelled clips come grouped by video, so each video is fetched
    # once and deleted as soon as its last segment is cut.
    labelled = lambda c: c["source"] == "homer_v2" and not c.get("remote")
    homer_left = Counter(c["video_id"] for c in chosen if labelled(c)
                         and not (p.CLIPS / c["label"] / f"{c['name']}.mp4").exists())
    for i, c in enumerate(chosen):
        out = p.CLIPS / c["label"] / f"{c['name']}.mp4"
        if out.exists():
            results[i] = row_for(c, out, args.dry_run)
            continue
        if labelled(c):
            if args.dry_run or expired:
                missing[c["source"]] += 1
                continue
            if not c["video"].exists():
                link = links.get(c["video_id"])
                if link is None:
                    print(f"HomER video {c['video_id']} is not in data/homer_v2/videos.json; run 00_intake.py")
                    missing[c["source"]] += 1
                    continue
                print(f"  downloading HomER video {c['video_id']} ({link.get('size_mb', '?')} MB)")
                if not download(link["download_url"], c["video"]):
                    print("A HomER link has expired. Run 00_intake.py to refresh them, then this again.")
                    expired = True
                    missing[c["source"]] += 1
                    continue
            try:
                cut(c, out, str(c["video"]))
                results[i] = row_for(c, out)
            except subprocess.CalledProcessError:
                failed[c["source"]] += 1
                out.unlink(missing_ok=True)
            finally:
                homer_left[c["video_id"]] -= 1
                if homer_left[c["video_id"]] <= 0:
                    c["video"].unlink(missing_ok=True)
            continue
        local = c["video"] is not None and c["video"].exists()
        if not local and not c.get("remote"):
            missing[c["source"]] += 1
            continue
        if args.dry_run:
            if local:
                results[i] = row_for(c, out, True)
            else:
                to_fetch[c["source"]] += 1
            continue
        pooled.append((i, c, out))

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
    if unused:
        print("\nHomER segments for chores the model does not check (manual), not cut: "
              + ", ".join(f"{k} {v}" for k, v in sorted(unused.items())))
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
        print("\nVideos not on disk or online, so not cut: " + ", ".join(f"{k} {v}" for k, v in missing.items()))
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
