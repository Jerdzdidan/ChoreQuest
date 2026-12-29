"""What the training scripts share, and what must match the phone exactly.

Five things here are copies of the app's own code, kept line for line, because
a model trained on numbers the phone computes differently is a different model:

- prepare(): the picture the CNN sees. The centre square, shrunk to
  size x size by averaging, RGB scaled from 0..255 to -1..1.
  (mobile/lib/core/quest_session/frame_prep.dart, prepareYuv)
- movement_energy(): how much the picture changed between two prepared frames,
  the one extra number per frame the LSTM gets.
  (mobile/lib/core/quest_session/lstm_detector.dart, movementEnergy)
- smooth(): each signal is the mean of the model's last three outputs.
  (mobile/lib/core/quest_session/lstm_detector.dart, TemporalCore)
- target_probability() and leading(): the chore's probability with those of
  the chores that count as doing it, put right for a child who was given that
  chore, and whether it leads.
  (mobile/lib/core/quest_session/lstm_detector.dart, TemporalCore.decide, and
  done_gate.dart, GateThresholds.given)
- DoneGate: when the Done button appears.
  (mobile/lib/core/quest_session/done_gate.dart)

And one layout both sides read from backend/resources/model_config.json:
backbone.tflite takes one prepared frame (1, S, S, 3) and gives a 256-number
embedding; temporal.tflite takes the last 16 of them, each with its movement
energy appended (1, 16, 257), and gives one vector: the chore probabilities
(every chore plus "other"), then the activity score, then the scene
probabilities.

TensorFlow is imported only inside the functions that need it, so the parts that
are plain arithmetic run, and can be checked, on a machine without it.
"""
import csv
import json
import math
import shutil
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

import numpy as np

ML = Path(__file__).resolve().parent
ROOT = ML.parent

# Never committed (see .gitignore): videos, clips, frames and features.
DATA = ML / "data"
RAW = DATA / "raw"
CLIPS = DATA / "clips"
FRAMES = DATA / "frames"
FEATURES = DATA / "features"
CLIPS_CSV = DATA / "clips.csv"
SPLITS_JSON = DATA / "splits.json"

# Trained Keras models (*.keras is git-ignored), metrics and the shipped files.
ARTIFACTS = ML / "artifacts"
WORK = ARTIFACTS / "work"
METRICS = ARTIFACTS / "metrics"
CHAPTER4 = ARTIFACTS / "chapter4"

MANIFEST = ML / "chore_manifest.json"
MODEL_CONFIG = ROOT / "backend" / "resources" / "model_config.json"
APP_MODELS = ROOT / "mobile" / "assets" / "models"

CLIP_FPS = 8   # clips are cut at this rate, so training can vary the speed
FPS = 4        # what the phone gives the model
WINDOW = 16    # frames the LSTM looks at: four seconds
POOLED = 1280  # MobileNetV2's pooled features
EMBED = 256    # the projection the backbone ends with
GRID = 16      # movement energy is sampled on a 16 x 16 grid
SMOOTHING = 3  # each signal is the mean of the last three outputs, as on the phone
PREPARED = 2   # goes up when prepare() changes: 2 since it averages instead of picking the nearest pixel
SHORT_SIDE = 256  # clips and cached frames are this tall (or wide), no more
# scene: the room the clip was filmed in, where its source says (EPIC is all
# kitchen; Charades-Ego names its room); empty when it does not, and a chore's
# clip then counts as filmed in the chore's place on the quest map.
CLIP_COLUMNS = ["clip", "source", "household", "start", "end", "label", "domain", "scene"]
# A public action is often shorter than one window: a throw into the bin takes
# about three seconds, and a window over it alone would be its first frame
# repeated a dozen times, which the phone never sees after a quest's first
# seconds. So a clip's windows get this many frames of history from the end of
# the clips before it of the same chore in the same home (with_history),
# joined as 07 and 09 join them into sessions: a quest is minutes of one chore.
HISTORY = WINDOW - 1

# HomER v2 (DS-2, DS-3): Toloka's first-person household videos, CC BY 4.0.
# Its metadata (the rows of its parquet file, signed video links included)
# comes from Hugging Face's dataset viewer, so no parquet library is needed.
HOMER_DATASET = "toloka/homer-v2"
HOMER_ROWS = "https://datasets-server.huggingface.co/rows?dataset=toloka%2Fhomer-v2&config=default&split=train"
HOMER_DIR = DATA / "homer_v2"
HOMER_VIDEOS = HOMER_DIR / "videos.json"        # every row, links included (never committed)
HOMER_SHORTLIST = HOMER_DIR / "shortlist.csv"   # videos whose description names a chore
HOMER_LABELS = ML / "labels" / "homer_v2"
HOMER_SEGMENTS = HOMER_LABELS / "segments.csv"  # the team's labels: video_id, start, end, chore_key
HOMER_PEOPLE = HOMER_LABELS / "videos.csv"      # per video: who recorded it (as far as the team can tell), done or skipped
SEGMENT_COLUMNS = ["video_id", "start", "end", "chore_key"]
# EPIC's rows that someone looked at, in the same columns: they overrule the
# manifest's verbs and nouns. "none" is a row that shows no chore after all.
EPIC_SEGMENTS = ML / "labels" / "epic_kitchens_100" / "segments.csv"
PEOPLE_COLUMNS = ["video_id", "person", "status"]

# The manifest names HomER's categories as its card does; the data uses codes.
HOMER_CATEGORY_CODES = {
    "Cleaning": "cleaning",
    "Dining Table Tasks": "dining_table_tasks",
    "Laundry & Garment Care": "laundry_garment_care",
    "Indoor Plant Activities": "indoor_plants_activities",
    "Home Organization": "home_organization",
    "Food Preparation": "food_preparation",
    "Desk & Office Tasks": "desk_office_tasks",
}

# Charades-Ego (QA of 6 December 2026): AI2's paired first- and third-person
# videos of scripted indoor activities, under AI2's licence for non-commercial
# use. Only its first-person videos are kept (id ending in EGO). Stretches with
# nothing chore-like in them become "other" clips: a phone or laptop, sitting,
# walking about; and since 25 December 2026 its chore stretches, each one
# looked at and labelled, teach the chores too (02_extract_clips.py).
CHARADES_EGO_LABELS_URL = "https://ai2-public-datasets.s3-us-west-2.amazonaws.com/charades/CharadesEgo.zip"
CHARADES_EGO_VIDEOS_URL = "https://ai2-public-datasets.s3-us-west-2.amazonaws.com/charades/CharadesEgo_v1_480.tar"
CHARADES_EGO = RAW / "charades_ego"                   # annotations (never committed)
CHARADES_EGO_VIDEOS = CHARADES_EGO / "videos"         # the first-person videos, 480p
CHARADES_EGO_CSVS = ("CharadesEgo_v1_train.csv", "CharadesEgo_v1_test.csv")
CHARADES_SEGMENTS = ML / "labels" / "charades_ego" / "segments.csv"  # video_id, start, end, chore_key, as HomER's


def fail(message):
    sys.exit(f"error: {message}")


# ---------------------------------------------------------------- the manifest

def load_manifest():
    with open(MANIFEST, encoding="utf-8") as f:
        return json.load(f)


def class_keys(manifest):
    """What the model learns, by model class, then "other" last, as the model's
    outputs. A class goes by the key of the chore it is learned from; the
    chores that share it (watched_as) are not classes of their own."""
    lstm = sorted((c for c in manifest["chores"] if c["verification_mode"] == "lstm" and not c.get("watched_as")),
                  key=lambda c: c["model_class"])
    keys = [c["key"] for c in lstm]
    if [c["model_class"] for c in lstm] != list(range(len(keys))) or manifest["other_class"] != len(keys):
        fail("model classes must run 0..n-1 with other_class = n; run check_manifest.py")
    return keys + ["other"]


def class_of(manifest):
    """Every movement-checked chore's class key: its own, or that of the chore
    it is watched as."""
    return {c["key"]: c.get("watched_as") or c["key"] for c in manifest["chores"] if c["verification_mode"] == "lstm"}


def scene_keys(manifest):
    """The scene head's classes: the quest map's places."""
    return sorted({c["location"] for c in manifest["chores"]})


def chore_by_key(manifest):
    return {c["key"]: c for c in manifest["chores"]}


def clip_scene(clip, manifest):
    """The scene head's target for a clip: the room it was filmed in where
    its source says (02 records it), else the chore's place on the quest
    map; None for an "other" clip from nowhere known, which then teaches the
    scene head nothing."""
    locations = {c["key"]: c["location"] for c in manifest["chores"]}
    return clip.get("scene") or locations.get(clip["label"]) or None


# ---------------------------------------------------------------- the model config

def load_config():
    with open(MODEL_CONFIG, encoding="utf-8") as f:
        return json.load(f)


def input_size(config=None):
    return int((config or load_config())["model"]["input_size"])


# ---------------------------------------------------------------- copied from the phone

def prepare(frames, size):
    """An RGB frame (H x W x 3, uint8), or a stack of them, as the CNN takes
    it: the centre square, shrunk to size x size, each pixel the mean of the
    ones it stands for, scaled to -1..1. As prepareYuv does, but for its
    rounding of colour: it averages a phone's YUV frame, this one RGB."""
    height, width = frames.shape[-3:-1]
    side = min(width, height)
    left = (width - side) // 2
    top = (height - side) // 2
    square = frames[..., top:top + side, left:left + side, :]
    starts = (np.arange(size) * side) // size
    # How many rows (and columns) of the square each small one stands for.
    counts = np.maximum(np.diff(np.append(starts, side)), 1)
    rows = np.zeros((*frames.shape[:-3], size, side, 3), np.float32)
    small = np.zeros((*frames.shape[:-3], size, size, 3), np.float32)
    for k in range(counts.max()):
        at = np.nonzero(counts > k)[0]
        rows[..., at, :, :] += square[..., starts[at] + k, :, :]
    for k in range(counts.max()):
        at = np.nonzero(counts > k)[0]
        small[..., at, :] += rows[..., starts[at] + k, :]
    small /= (counts[:, None, None] * counts[None, :, None]).astype(np.float32)
    return small / 127.5 - 1.0


def movement_energy(previous, current):
    """How much the picture changed between two prepared frames, 0 to 1: the
    mean absolute change in brightness over a 16 x 16 grid of points. The
    first frame of a session has none."""
    if previous is None:
        return 0.0
    size = current.shape[0]
    points = (np.arange(GRID) * size) // GRID
    weights = np.array([0.299, 0.587, 0.114], dtype=np.float32)
    before = previous[points][:, points] @ weights
    after = current[points][:, points] @ weights
    return float(np.mean(np.abs(after - before)) / 2.0)


def energies(prepared):
    """Movement energy for every frame of a sequence."""
    out = np.zeros(len(prepared), dtype=np.float32)
    for i in range(1, len(prepared)):
        out[i] = movement_energy(prepared[i - 1], prepared[i])
    return out


def window_at(embeddings, energy, end):
    """The LSTM's input for the frame at index end: the last WINDOW frames up
    to it, the earliest repeated at the front when there are fewer, as the
    phone does at the start of a session."""
    start = end - WINDOW + 1
    rows = [max(i, 0) for i in range(start, end + 1)]
    return np.concatenate([embeddings[rows], energy[rows, None]], axis=1)


def signal_frames(count):
    """Which frames the phone runs the LSTM after: every FPS-th, about once a
    second, starting with the FPS-th."""
    return list(range(FPS - 1, count, FPS))


def earlier_clips(clips):
    """Each clip's path mapped to the clips before it in the list with the same
    label in the same household, nearest first (a few at most). clips.csv keeps
    a home's clips of one chore in the order they happened."""
    earlier, seen = {}, {}
    for clip in clips:
        key = (clip["household"], clip["label"])
        earlier[clip["clip"]] = seen.get(key, [])[-WINDOW:][::-1]
        seen.setdefault(key, []).append(clip)
    return earlier


def with_history(arrays, earlier_arrays, frames=HISTORY):
    """A clip's per-frame arrays (a tuple, all the same length) with up to
    `frames` frames of history in front, from the ends of the clips before it
    (earlier_arrays: their tuples, nearest first). Returns the joined tuple
    and how many frames of history it starts with. Movement energy needs no
    fixing at the joins: each clip's first frame already has none."""
    pieces, have = [], 0
    for previous in earlier_arrays:
        if have >= frames:
            break
        take = min(frames - have, len(previous[0]))
        if take:
            pieces.insert(0, tuple(a[len(a) - take:] for a in previous))
            have += take
    if not pieces:
        return tuple(arrays), 0
    return tuple(np.concatenate([*(piece[i] for piece in pieces), a]) for i, a in enumerate(arrays)), have


def labelled_ends(count, history=0):
    """The signal frames, at FPS, whose window ends in the clip itself rather
    than in the history in front of it; the last frame when none does."""
    return [end for end in signal_frames(count) if end >= history] or [count - 1]


class DoneGate:
    """When Done appears. done_gate.dart, line for line."""

    def __init__(self, min_probability, min_activity, min_seconds, gap_seconds, chore_must_lead=False, min_movement=0.0):
        self.min_probability = min_probability
        self.min_activity = min_activity
        self.min_movement = min_movement
        self.min_seconds = min_seconds
        self.gap_seconds = gap_seconds
        self.chore_must_lead = chore_must_lead
        self.first_movement = None
        self.last_match = None
        self.done_at = None
        self.active_seconds = 0.0

    def matches(self, probability, activity, leads=True, movement=1.0):
        return (probability >= self.min_probability and activity >= self.min_activity
                and movement >= self.min_movement and (leads or not self.chore_must_lead))

    def feed(self, at, probability, activity, leads=True, movement=1.0):
        """One signal, at seconds into the session; leads says whether the
        chore was the top guess. Returns the time Done became available, if
        this signal made it so."""
        if not self.matches(probability, activity, leads, movement):
            return None
        if self.first_movement is None:
            self.first_movement = at
        if self.last_match is not None:
            gap = at - self.last_match
            if 0 <= gap <= self.gap_seconds:
                self.active_seconds += gap
        self.last_match = at
        if self.done_at is None and self.active_seconds >= self.min_seconds:
            self.done_at = at
            return at
        return None


def thresholds_for(config, chore_key, catalogue_min_seconds):
    """ModelConfig.thresholdsFor in the app. Its rooms switch is not here:
    these sessions carry no room guess, so a chore with rooms set is
    replayed as if it had none."""
    chores = config.get("chores")
    entry = chores.get(chore_key, {}) if isinstance(chores, dict) else {}
    defaults = config.get("defaults", {})

    def pick(key, fallback):
        return entry.get(key, defaults.get(key, fallback))

    min_seconds = entry.get("min_seconds", catalogue_min_seconds if catalogue_min_seconds is not None else defaults.get("min_seconds", 30))
    odds = float(pick("assigned_odds", 1))
    return {
        "min_probability": float(pick("min_probability", 0.6)),
        "min_activity": float(pick("min_activity", 0.3)),
        "min_movement": float(pick("min_movement", 0)),
        "assigned_odds": odds if odds > 0 else 1.0,
        "min_seconds": int(min_seconds),
        "gap_seconds": int(pick("gap_seconds", 8)),
        "chore_must_lead": pick("chore_must_lead", False) is True,
        "also_counts": [k for k in entry.get("also_counts", []) if isinstance(k, str)],
    }


def counted(keys, classes, chore_key, also_counts=()):
    """Which outputs count as doing a chore: its own class first, then those
    of the chores its config names in also_counts (a real part of the chore,
    not one that only looks the same). keys: class_keys; classes: class_of. A
    chore the model does not know adds nothing."""
    out = [keys.index(classes[chore_key])]
    for key in also_counts:
        if key in classes and keys.index(classes[key]) not in out:
            out.append(keys.index(classes[key]))
    return out


def target_probability(probabilities, target, odds=1.0):
    """The chore's probability for every signal of a session (n, classes):
    the sum over target, the outputs that count as it (counted), put right for
    a child who was told to do it. The model learned with every chore about
    equally often, so each is a rare thing to it; this child was given this
    one, which makes its odds `odds` times what the model says (assigned_odds
    in the config; Bayes' rule)."""
    says = np.minimum(probabilities[:, target].sum(axis=1), 1.0)
    return says * odds / (says * odds + 1.0 - says)


def even_odds(truth, target, other):
    """What each window weighs when asking how well a phone tells one chore
    from everything else, for a child who was given it and is at it half of the
    time: half of the weight on the chore's own windows, a quarter on "other"
    (index other), a quarter on the other chores, each class alike. The windows
    of what counts as the chore too weigh nothing. truth: each window's class;
    target: from counted."""
    weights = np.zeros(len(truth))
    rest = [c for c in np.unique(truth) if c not in target and c != other]
    for share, group in ((0.5, target[:1]), (0.25, [other]), (0.25, rest)):
        for c in group:
            mine = truth == c
            weights[mine] = share / len(group) / max(mine.sum(), 1)
    return weights / max(weights.sum(), 1e-12)


def done_time(signals, target, gate, odds=1.0):
    """When Done appeared in a session, from its signals (session_signals),
    for the chore whose outputs are target (counted); None if never."""
    for at, probabilities, activity, movement in signals:
        row = np.asarray(probabilities)[None]
        when = gate.feed(at, float(target_probability(row, target, odds)[0]), float(activity),
                         bool(leading(row, target)[0]), float(movement))
        if when is not None:
            return when
    return None


# ---------------------------------------------------------------- clips and splits

def homer_videos():
    """HomER's rows by video id, as 00_intake.py saved them."""
    if not HOMER_VIDEOS.exists():
        fail(f"{HOMER_VIDEOS} is missing; run 00_intake.py first")
    with open(HOMER_VIDEOS, encoding="utf-8") as f:
        return {str(row["id"]): row for row in json.load(f)["rows"]}


def read_rows(path, columns):
    """A CSV the team keeps, as dicts; empty when there is none yet."""
    if not path.exists():
        return []
    with open(path, encoding="utf-8", newline="") as f:
        rows = list(csv.DictReader(f))
    missing = [c for c in columns if rows and c not in rows[0]]
    if missing:
        fail(f"{path} has no column {', '.join(missing)}")
    return rows


def write_rows(path, columns, rows):
    """Writes a CSV the team keeps, to a new file first, so a crash part-way
    leaves the old one whole."""
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_suffix(".tmp")
    with open(temp, "w", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=columns)
        writer.writeheader()
        writer.writerows({c: row.get(c, "") for c in columns} for row in rows)
    temp.replace(path)


def homer_person(video_id, people=None):
    """Who recorded a HomER video, as the team marked it. HomER has no
    participant ids, so a video is its own person unless marked otherwise."""
    people = people if people is not None else {r["video_id"]: r for r in read_rows(HOMER_PEOPLE, PEOPLE_COLUMNS)}
    person = (people.get(str(video_id)) or {}).get("person", "").strip()
    return person or f"video-{video_id}"


def read_clips():
    if not CLIPS_CSV.exists():
        fail(f"{CLIPS_CSV} is missing; run 02_extract_clips.py first")
    with open(CLIPS_CSV, encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def read_splits():
    if not SPLITS_JSON.exists():
        fail(f"{SPLITS_JSON} is missing; run 03_make_splits.py first")
    with open(SPLITS_JSON, encoding="utf-8") as f:
        return json.load(f)


def clips_in(split, clips=None, splits=None):
    """The clips whose household is in this split."""
    clips = clips if clips is not None else read_clips()
    households = set((splits or read_splits())[split])
    return [c for c in clips if c["household"] in households]


def feature_path(clip):
    return FEATURES / (Path(clip["clip"]).with_suffix(".npz"))


def frames_path(clip):
    return FRAMES / (Path(clip["clip"]).with_suffix(".npy"))


# ---------------------------------------------------------------- video

def need_ffmpeg():
    for tool in ("ffmpeg", "ffprobe"):
        if shutil.which(tool) is None:
            fail(f"{tool} is not on PATH. Install FFmpeg (https://ffmpeg.org) and try again.")


def video_size(path):
    """Width and height of a clip this pipeline cut (no rotation flag left)."""
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height", "-of", "csv=p=0", str(path)],
        capture_output=True, text=True, check=True,
    ).stdout.strip()
    width, height = (int(v) for v in out.split(",")[:2])
    return width, height


def video_seconds(path):
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
        capture_output=True, text=True, check=True,
    ).stdout.strip()
    return float(out)


def decode(path, fps, picture=None):
    """Every frame of a cut clip at fps, as uint8 RGB (T, H, W, 3). With
    picture (picture_of), that part of a whole video, shrunk as 02 shrinks a
    clip."""
    if picture is None:
        width, height = video_size(path)
        filters = f"fps={fps}"
    else:
        w, h, x, y = picture
        width, height = (round(side * SHORT_SIDE / min(w, h) / 2) * 2 for side in (w, h))
        filters = f"crop={w}:{h}:{x}:{y},fps={fps},scale={width}:{height}"
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(path), "-vf", filters, "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
        capture_output=True, check=True,
    ).stdout
    frame = width * height * 3
    count = len(raw) // frame
    return np.frombuffer(raw[: count * frame], dtype=np.uint8).reshape(count, height, width, 3)


# ---------------------------------------------------------------- Charades-Ego

def charades_rows():
    """Charades-Ego's verified first-person videos, by id; None without its
    annotations."""
    files = [CHARADES_EGO / name for name in CHARADES_EGO_CSVS]
    if not all(f.exists() for f in files):
        return None
    rows = {}
    for file in files:
        with open(file, encoding="utf-8", newline="") as f:
            rows.update({r["id"]: r for r in csv.DictReader(f) if r["egocentric"] == "Yes" and r["verified"] == "Yes"})
    return rows


def charades_actions(row):
    """What goes on in one of its videos: (action, start, end), the action by
    its code (c000 to c156), the times in seconds."""
    found = [item.split() for item in (row["actions"] or "").split(";") if item]
    return [(action, float(start), float(end)) for action, start, end in found]


_pictures = {}
_pictures_lock = threading.Lock()


def picture_of(video):
    """The part of a Charades-Ego video that holds a picture, as (width,
    height, x, y): some were filmed upright and carry black bars. A row or
    column is bar when it is black in every one of eight frames across the
    video."""
    with _pictures_lock:
        if video in _pictures:
            return _pictures[video]
    width, height = video_size(video)
    across = 160
    down = max(2, round(across * height / width / 2) * 2)
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(video), "-vf", f"fps=8/{max(1.0, video_seconds(video)):.2f},scale={across}:{down}",
         "-f", "rawvideo", "-pix_fmt", "gray", "-"], capture_output=True, check=True).stdout
    frames = np.frombuffer(raw[: len(raw) // (across * down) * across * down], np.uint8).reshape(-1, down, across)
    picture = (width, height, 0, 0)
    if len(frames):
        def extent(lit):
            kept = np.nonzero(lit)[0]
            return (kept[0], kept[-1] + 1) if len(kept) else (0, len(lit))
        left, right = extent(np.percentile(frames, 99, axis=(0, 1)) > 14)
        top, bottom = extent(np.percentile(frames, 99, axis=(0, 2)) > 14)
        if right - left < 0.94 * across or bottom - top < 0.94 * down:
            # A little inside the edge, where the bar's border is blurred.
            x, y = math.ceil((left + 1) * width / across), math.ceil((top + 1) * height / down)
            w, h = math.floor((right - left - 2) * width / across), math.floor((bottom - top - 2) * height / down)
            if w >= width / 4 and h >= height / 4:
                picture = (w // 2 * 2, h // 2 * 2, x, y)
    with _pictures_lock:
        _pictures[video] = picture
    return picture


# ---------------------------------------------------------------- the network

def heads(x, classes, scenes):
    """The LSTM and its three heads, from (16, 257) inputs. The chore head
    gives logits; softmax (and the calibration temperature) come after."""
    from tensorflow import keras

    x = keras.layers.LSTM(128, name="lstm")(x)
    x = keras.layers.Dropout(0.3, name="dropout")(x)
    chore = keras.layers.Dense(classes, name="chore_logits")(x)
    activity = keras.layers.Dense(1, activation="sigmoid", name="activity")(x)
    scene = keras.layers.Dense(scenes, activation="softmax", name="scene")(x)
    return chore, activity, scene


def stage1_model(classes, scenes):
    """Trained on saved features: per frame the pooled CNN features and the
    movement energy, the projection to 256 applied to every frame, then the
    LSTM and heads."""
    from tensorflow import keras

    pooled = keras.Input((WINDOW, POOLED), name="pooled")
    energy = keras.Input((WINDOW, 1), name="energy")
    projected = keras.layers.TimeDistributed(keras.layers.Dense(EMBED, name="projection"), name="project")(pooled)
    chore, activity, scene = heads(keras.layers.Concatenate(name="with_energy")([projected, energy]), classes, scenes)
    chore = keras.layers.Softmax(name="chore")(chore)
    return keras.Model({"pooled": pooled, "energy": energy}, {"chore": chore, "activity": activity, "scene": scene}, name="stage1")


def trunk(size, weights="imagenet"):
    from tensorflow import keras

    return keras.applications.MobileNetV2(input_shape=(size, size, 3), include_top=False, weights=weights, pooling="avg")


def deploy_models(projection, lstm_heads, size, temperature=1.0, cnn=None):
    """The two files the phone runs. projection: the Dense(256) layer;
    lstm_heads: a model from (16, 257) to (chore logits, activity, scene);
    cnn: a MobileNetV2 trunk (pooled), ImageNet weights when None."""
    from tensorflow import keras

    cnn = cnn or trunk(size)
    frame = keras.Input((size, size, 3), name="frame")
    dense = keras.layers.Dense(EMBED, name="projection")
    embedding = dense(cnn(frame))
    dense.set_weights(projection.get_weights())
    backbone = keras.Model(frame, embedding, name="backbone")

    window = keras.Input((WINDOW, EMBED + 1), name="window")
    logits, activity, scene = lstm_heads(window)
    chore = keras.layers.Softmax(name="chore")(keras.layers.Rescaling(1.0 / temperature, name="temperature")(logits))
    joined = keras.layers.Concatenate(name="outputs")([chore, activity, scene])
    temporal = keras.Model(window, joined, name="temporal")
    return backbone, temporal


def lstm_heads_of(model, classes, scenes):
    """The LSTM and heads of a stage 1 or end-to-end model, as their own model
    from (16, 257)."""
    from tensorflow import keras

    window = keras.Input((WINDOW, EMBED + 1))
    chore, activity, scene = heads(window, classes, scenes)
    out = keras.Model(window, [chore, activity, scene])
    for name in ("lstm", "chore_logits", "activity", "scene"):
        out.get_layer(name).set_weights(model.get_layer(name).get_weights())
    return out


def output_layout(classes, scenes):
    """Where each head sits in temporal.tflite's one output vector."""
    return {
        "chore": [0, len(classes)],
        "activity": len(classes),
        "scene": [len(classes) + 1, len(classes) + 1 + len(scenes)],
    }


def write_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(value, f, indent=2)
        f.write("\n")


# ---------------------------------------------------------------- training windows

class FeatureWindows:
    """Every window the phone would see in a set of clips, from the saved
    features: one ending at each signal frame (about once a second) of the
    clip, with the clips before it as history (with_history). Kept as
    per-clip arrays plus an index, so the windows themselves are built a batch
    at a time instead of all at once."""

    def __init__(self, clips, keys, scenes, manifest):
        self.pooled, self.energy, self.index = [], [], []
        chore, activity, scene, domain = [], [], [], []
        earlier, loaded = earlier_clips(clips), {}
        for clip in clips:
            path = feature_path(clip)
            if not path.exists():
                continue
            with np.load(path) as saved:
                pooled, energy = saved["pooled"], saved["energy"]
            if len(pooled) == 0:
                continue
            loaded[clip["clip"]] = (pooled, energy)
            (pooled, energy), history = with_history(
                (pooled, energy), [loaded[e["clip"]] for e in earlier[clip["clip"]] if e["clip"] in loaded])
            c = len(self.pooled)
            self.pooled.append(pooled)
            self.energy.append(energy)
            ends = labelled_ends(len(pooled), history)
            label = clip["label"]
            room = clip_scene(clip, manifest)
            for end in ends:
                self.index.append((c, end))
                chore.append(keys.index(label))
                activity.append(0.0 if label == "other" else 1.0)
                scene.append(scenes.index(room) if room in scenes else -1)
                domain.append(clip["domain"])
        self.chore = np.array(chore, dtype=np.int32)
        self.activity = np.array(activity, dtype=np.float32)
        self.scene = np.array(scene, dtype=np.int32)
        self.domain = np.array(domain)

    def __len__(self):
        return len(self.index)

    def inputs(self, rows):
        """Pooled features (n, 16, 1280) and energy (n, 16, 1) for these rows."""
        pooled, energy = [], []
        for row in rows:
            c, end = self.index[row]
            window = window_at(self.pooled[c].astype(np.float32), self.energy[c], end)
            pooled.append(window[:, :POOLED])
            energy.append(window[:, POOLED:])
        return {"pooled": np.stack(pooled), "energy": np.stack(energy)}


# ---------------------------------------------------------------- sessions, as the phone runs them

def clip_frames(clip, size):
    """A clip as the phone would feed it: 4 frames a second, prepared."""
    frames = decode(CLIPS / clip["clip"], FPS)
    return np.stack([prepare(f, size) for f in frames]) if len(frames) else np.zeros((0, size, size, 3), np.float32)


def sessions(clips, label, seconds):
    """Sessions of this many seconds, each a household's clips of one label
    joined end to end: public clips are a few seconds each, and a quest session
    lasts minutes. A home's last one is filled up from its first clips, so that
    every home has one, however little it filmed: it says what the phone would
    do if the child kept at it like that. Only a home with less than one window
    of the model is left out."""
    by_home = {}
    for clip in clips:
        if clip["label"] == label:
            by_home.setdefault(clip["household"], []).append(clip)
    out = []
    for home in sorted(by_home):
        own, used, current, length = by_home[home], 0, [], 0.0
        if sum(map(clip_seconds, own)) < WINDOW / FPS:
            continue
        while used < len(own) or current:
            current.append(own[used % len(own)])
            length += clip_seconds(current[-1])
            used += 1
            if length >= seconds:
                out.append(current)
                current, length = [], 0.0
    return out


def clip_seconds(clip):
    return float(clip["end"]) - float(clip["start"])


def session_signals(parts, temporal):
    """The signals a phone would make over a session, from each clip's frame
    embeddings and movement energy (joined in order), and temporal: a function
    from windows (n, 16, 257) to (chore probabilities (n, classes), activity
    (n,)). One signal every FPS frames: (seconds, probabilities, activity,
    movement), the last the mean movement energy of the window."""
    if not parts:
        return []
    embeddings = np.concatenate([e for e, _ in parts])
    energy = np.concatenate([g for _, g in parts])
    ends = signal_frames(len(embeddings))
    if not ends:
        return []
    windows = np.stack([window_at(embeddings, energy, end) for end in ends])
    probabilities, activity = smooth(*temporal(windows))
    return [(end / FPS, probabilities[i], float(activity[i]), float(windows[i, :, -1].mean())) for i, end in enumerate(ends)]


def smooth(probabilities, activity):
    """Each output as the mean of it and the ones before it, up to SMOOTHING,
    as the phone smooths what the LSTM says before the Done gate sees it."""
    probabilities, activity = np.asarray(probabilities, np.float64), np.asarray(activity, np.float64)
    out_p, out_a = np.empty_like(probabilities), np.empty_like(activity)
    for i in range(len(activity)):
        lo = max(0, i - SMOOTHING + 1)
        out_p[i] = probabilities[lo:i + 1].mean(axis=0)
        out_a[i] = activity[lo:i + 1].mean()
    return out_p, out_a


# ---------------------------------------------------------------- the trained model, as the phone will run it

def trained_model():
    """The best model trained so far: stage 3, else 2, else 1."""
    from tensorflow import keras

    for name in ("stage3", "stage2", "stage1"):
        path = WORK / f"{name}.keras"
        if path.exists():
            return name, keras.models.load_model(path)
    fail("no trained model in artifacts/work/; run 05_train_head.py (and 06) first")


def deployable(temperature=1.0):
    """The trained model split as the phone runs it: backbone (frame to
    embedding) and temporal (window to one output vector), plus the LSTM and
    heads alone, giving chore logits, for calibration."""
    manifest = load_manifest()
    keys, scenes, size = class_keys(manifest), scene_keys(manifest), input_size()
    name, model = trained_model()
    cnn = trunk(size) if name == "stage1" else model.get_layer("cnn").layer
    projection = model.get_layer("project").layer
    lstm = lstm_heads_of(model, len(keys), len(scenes))
    backbone, temporal = deploy_models(projection, lstm, size, temperature, cnn)
    return name, backbone, temporal, lstm


def session_arrays(signals):
    """A session's signals as arrays: times (n,), probabilities (n, classes),
    activity (n,), movement (n,)."""
    if not signals:
        return np.zeros(0), np.zeros((0, 0)), np.zeros(0), np.zeros(0)
    times, probabilities, activity, movement = zip(*signals)
    return np.array(times, np.float64), np.stack(probabilities), np.array(activity, np.float64), np.array(movement, np.float64)


def leading(probabilities, target):
    """Where the chore leads (n, classes) probabilities: the outputs that count
    as it (target, from counted), taken together, are no less than any other."""
    rest = np.delete(probabilities, target, axis=1)
    return probabilities[:, target].sum(axis=1) >= rest.max(axis=1)


def counting(session, target, settings):
    """Which of a session's signals (session_arrays) count as the chore whose
    outputs are target (counted), at its settings (thresholds_for):
    DoneGate.matches for all of them at once."""
    _, probabilities, activity, movement = session
    says = ((target_probability(probabilities, target, settings["assigned_odds"]) >= settings["min_probability"])
            & (activity >= settings["min_activity"]) & (movement >= settings["min_movement"]))
    return says & leading(probabilities, target) if settings["chore_must_lead"] else says


def fast_done_time(times, counts, min_seconds, gap_seconds):
    """DoneGate over a whole session at once, from which of its signals count:
    the same answer, without a Python loop per signal."""
    matched = times[counts]
    if len(matched) == 0:
        return None
    gaps = np.diff(matched)
    active = np.concatenate([[0.0], np.cumsum(np.where((gaps >= 0) & (gaps <= gap_seconds), gaps, 0.0))])
    reached = np.nonzero(active >= min_seconds)[0]
    return float(matched[reached[0]]) if len(reached) else None


def done_at(session, target, settings):
    """When Done would appear in a session (session_arrays) for the chore whose
    outputs are target (counted), at its settings (thresholds_for); None if
    never."""
    return fast_done_time(session[0], counting(session, target, settings), settings["min_seconds"], settings["gap_seconds"])


def sessions_of_each(clips, keys, min_seconds, arrays, made):
    """Per class, "other" too, the sessions over which the gate of a chore with
    these min_seconds must stay shut unless they are its own: two minutes, or
    twice that minimum where it is longer (reading takes two minutes itself).
    arrays turns sessions into session_arrays; made, a dict, keeps them between
    calls."""
    seconds = max(120, 2 * min_seconds)
    if seconds not in made:
        made[seconds] = {key: [s for s in arrays(sessions(clips, key, seconds)) if len(s[0])] for key in keys}
    return made[seconds]


def looked_like(session, target, settings, until):
    """The class most often the top guess among a session's moments that counted
    up to a time (DoneGate.lookedLike in the app): what the parent is told when
    it is another chore's."""
    counts = counting(session, target, settings) & (session[0] <= until)
    return int(np.bincount(session[1][counts].argmax(axis=1)).argmax())


def look_alike(done, shared=10):
    """Of the other chores, the one that shows Done for this one most often.
    done: per other chore, a list with True for each session that showed it. A
    chore's share is blended with that of all of them, as if shared sessions
    more had gone that way: the highest of twenty shares from a few sessions
    each is mostly chance. (its index in done, its blended share, the share of
    all of them); None when there is no session."""
    every = [x for sessions in done for x in sessions]
    if not every:
        return None
    mean = sum(every) / len(every)
    blended = [(sum(x) + shared * mean) / (len(x) + shared) if x else 0.0 for x in done]
    worst = int(np.argmax(blended))
    return worst, blended[worst], mean


def converter_for(model, shape, tf):
    """A converter from the model exported as a SavedModel with one fixed input
    shape. With Keras 3 (TensorFlow 2.16 on), converting a tf.function of the
    model leaves its weights as variables the TFLite interpreter cannot read
    (READ_VARIABLE fails), and converting the Keras model directly cannot lower
    the LSTM; exporting first freezes the weights and handles both."""
    folder = tempfile.mkdtemp(prefix="chorequest-export-")
    model.export(folder, format="tf_saved_model", verbose=False,
                 input_signature=[tf.TensorSpec(shape, tf.float32)])
    return tf.lite.TFLiteConverter.from_saved_model(folder), folder


class Lite:
    """A TFLite file in the desktop interpreter, fed one input at a time, as
    the phone does."""

    def __init__(self, content):
        import tensorflow as tf

        self.interpreter = tf.lite.Interpreter(model_content=content)
        self.interpreter.allocate_tensors()
        self.input = self.interpreter.get_input_details()[0]["index"]
        self.output = self.interpreter.get_output_details()[0]["index"]

    def __call__(self, batch):
        out = []
        for item in batch:
            self.interpreter.set_tensor(self.input, item[None].astype(np.float32))
            self.interpreter.invoke()
            out.append(self.interpreter.get_tensor(self.output)[0])
        return np.stack(out)
