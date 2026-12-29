"""M6 on a PC with no GPU: the last CNN blocks, the LSTM and the heads, trained on
pictures altered the way phones differ.

    python ml/11_train_on_cpu.py [--cache FOLDER] [--windows 2000] [--step NAME] [--blocks FILE]

05 trains on saved features of untouched clips, so its model knows only the
cameras the public datasets were filmed with. 06 alters every picture and trains
end to end, which needs a GPU. This gives the same kind of model on a CPU in about
a day (step 1 a few hours, step 2 five or six hours a run on four old cores, 3
and 4 an hour and a half). It starts from MobileNetV2's ImageNet weights, not
from 05, and saves artifacts/work/stage2.keras as 06 does, which 07, 08 and 09
pick up. Four steps, each skipped when its result is there already (--step runs
one of them):

1. pictures. Every training window (16 frames at 4 a second) is drawn from a
   home's clips of one chore, joined in order, and altered the same way across
   its frames: how much of the picture the phone would see (public head cameras
   are far wider than a phone's), where it points, a tilt, now and then a quarter
   turn, light, colour, blur, noise, something in the way, the pace of the work.
   One window in five is left as it was filmed. The CNN up to block 6 stays as
   ImageNet made it, so it runs once per picture and what it gives is kept, at
   eight bits a number. --windows sets how many windows a chore gets, shared out
   over its homes so that one busy kitchen does not outweigh ten others; "other"
   gets four times as many, the same from each dataset: shared over homes alone,
   kitchens got one in ten, and fruit only moved about at a sink passed for
   washing it (QA, 28 December 2026). The clips of the validation homes go
   through as the phone would see them.
2. blocks. The CNN from --from-block on (10; BatchNorm frozen, as in 06) learns
   to name the chore from a few pictures of a window at a time, their features
   averaged. The epoch that does best on the validation homes is kept. This is
   done --runs times, from ImageNet's weights each time and with everything in
   another order, and the weights of the runs are averaged, --keep of the
   average being ImageNet's own: what one run made of its training homes alone
   mostly cancels out, and less is forgotten of what the network knew of the
   world before, so it does better in homes none of the runs has seen
   (Wortsman et al., 2022, "Model soups" and "Robust fine-tuning"). Of 0 to 55
   percent, 35 told the chores apart best in the validation homes.
3. features. The tuned blocks run over every saved picture.
4. head. The projection, the LSTM and the three heads learn from those, 16 frames
   at a time. Part of the features are dropped, and the best epoch on the
   validation homes is kept.

--blocks takes blocks tuned before in place of step 2, and the model in the app
was made that way on 30 December 2026. Its blocks are the average of 26 December,
when washing food still counted as making a snack and homework as reading; only its
head has learned today's chores. Two new runs on today's chores did worse in the
validation homes none of the runs had seen (macro-F1 0.490 against 0.503, each
with a head trained in step 4, and worse at telling fruit from mugs), and the
average of all four was no better either.

In steps 2 and 4 windows are blended in pairs, most of them only slightly, and
the weights kept are a running average of the last steps': both hold up better in
homes the network has never seen.

A second lesson runs beside the chores in steps 2 and 4. Charades-Ego says for
every second of its videos which of 157 everyday actions are going on (holding a
broom, opening a cupboard, washing a window, drinking), so --actions windows are
drawn from its whole videos, altered like the others, and the network learns to
tell those actions as well. Nothing on the phone uses them and they are left out
of the saved model; they teach it hands and household things in many more homes
than the chores alone, filmed with phones. Only videos of people who are in no
validation or test home are used. Without the dataset there is no such lesson.

Why a source must not give a chore away: some chores were only ever filmed by one
dataset, and a model can learn the look of that dataset's camera instead of the
chore. The altered colours and sharpness work against that, and so does --prior:
while training, each window's scores are shifted by how common each chore is
among its own dataset's windows, so knowing the dataset earns nothing.

Movement energy is worked out from the altered pictures, as the phone would. The
test homes are never opened here. The cache needs about 9 KB a picture (11 GB at
the defaults) and is read in no order, so put it on a solid-state disk.
"""
import argparse
import hashlib
import json
import queue
import shutil
import threading
import time
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from types import SimpleNamespace

import numpy as np
from PIL import Image

import pipeline as p

CUT = "block_6_project_BN"  # where the CNN is cut: what it gives here is kept
LOW = (12, 12, 64)    # and is this large, for a 192 x 192 picture
OTHER_SHARE = 4       # "other" is many things, so it gets this many times the windows
CHUNK = 12.0          # seconds of clips decoded together at least, where a home has them
AT_ONCE = 12          # windows drawn from them at a time
ACTIONS = 157         # Charades-Ego's, c000 to c156
ACTIONS_COUNT = 0.1   # what the second lesson weighs beside naming the chore
WHOLE = ""            # the label of a whole video, which names no chore
# A run of step 2 starts over when it was stopped. Its best weights so far are
# here; to go on with those instead, rename this as RUN names a finished one.
UNFINISHED = "blocks.unfinished.weights.h5"
RUN = "blocks.run{}.weights.h5"
HISTORY = "blocks.history.json"  # how each run went, for stage2.json
PLAIN = 0.2           # windows left as filmed
SPEEDS = (0.75, 1.4)
GREY = np.array([0.299, 0.587, 0.114])
# How much of the picture's short side a phone would see, per source: a GoPro on
# the head (EPIC) sees far more than a phone does, a phone or webcam no more.
VIEW = {"epic_kitchens_100": (0.5, 1.0), "homer_v2": (0.75, 1.0), "charades_ego": (0.75, 1.0), "own": (0.85, 1.0)}


# ---------------------------------------------------------------- which windows

def chunks_of(clips):
    """A home's clips of one chore, in order, grouped into runs of at least
    CHUNK seconds: a window can start in one clip and end in the next, as the
    phone sees minutes of one chore."""
    groups = defaultdict(list)
    for clip in clips:
        groups[(clip["household"], clip["label"])].append(clip)
    chunks = []
    for key in sorted(groups):
        run, length = [], 0.0
        for clip in groups[key]:
            run.append(clip)
            length += p.clip_seconds(clip)
            if length >= CHUNK:
                chunks.append(run)
                run, length = [], 0.0
        if run:
            chunks.append(run)
    return chunks


def plan(clips, windows):
    """The windows to draw, as (chunk, how many) with at most AT_ONCE each:
    `windows` a chore (OTHER_SHARE times that for "other", the same from each
    dataset), shared over its homes by the square root of what each has
    filmed, and over a home's chunks by their length."""
    chunks = chunks_of(clips)
    seconds = [sum(p.clip_seconds(c) for c in chunk) for chunk in chunks]
    counts = np.zeros(len(chunks), int)
    for label in sorted({chunk[0]["label"] for chunk in chunks}):
        mine = [i for i, chunk in enumerate(chunks) if chunk[0]["label"] == label]
        homes = defaultdict(float)
        for i in mine:
            homes[chunks[i][0]["household"]] += seconds[i]
        weight = np.array([homes[chunks[i][0]["household"]] ** -0.5 * seconds[i] for i in mine])
        if label == "other":
            sources = np.array([chunks[i][0]["source"] for i in mine])
            weight = weight / [weight[sources == source].sum() for source in sources]
        wanted = windows * (OTHER_SHARE if label == "other" else 1)
        # Even steps along the running total: every chunk gets its share, to
        # within one window.
        edges = np.concatenate([[0.0], np.cumsum(weight) / weight.sum() * wanted])
        counts[mine] = np.diff(np.floor(edges + 0.5).astype(int))
    return [(chunk, min(AT_ONCE, int(count) - start)) for chunk, count in zip(chunks, counts)
            for start in range(0, count, AT_ONCE)]


def whole_videos(splits):
    """The second lesson's videos, as clips labelled WHOLE with their actions:
    Charades-Ego's, but for those of validation and test homes."""
    kept_back = {*splits["val"], *splits["test"]}
    videos = []
    for name, row in sorted((p.charades_rows() or {}).items()):
        file, home = p.CHARADES_EGO_VIDEOS / f"{name}.mp4", f"charades-{row['subject']}"
        if home not in kept_back and row["actions"] and float(row["length"] or 0) >= CHUNK and file.exists():
            videos.append({"clip": str(file), "source": "charades_ego", "household": home, "label": WHOLE,
                           "start": 0, "end": row["length"], "actions": p.charades_actions(row)})
    return videos


# ---------------------------------------------------------------- one altered window

def decode_chunk(chunk):
    """The clips' frames at 8 a second, one array per clip, all of one size: a
    home's clips come from one camera, so an odd one out is left out."""
    files = [(p.CLIPS / clip["clip"], clip["label"] == WHOLE) for clip in chunk]  # a whole video's path is complete
    parts = [p.decode(file, p.CLIP_FPS, p.picture_of(file) if whole else None) for file, whole in files]
    parts = [part for part in parts if len(part)]
    return [part for part in parts if part.shape[1:] == parts[0].shape[1:]]


def draw(rng, count, starts, shape, source):
    """Everything random about one window: which frames, with the one before
    them for the first one's movement, and how they change."""
    plain = rng.random() < PLAIN
    step = p.CLIP_FPS / p.FPS * (1.0 if plain else rng.uniform(*SPEEDS))
    span = step * (p.WINDOW - 1)
    # Now and then a window from a quest's first seconds, its first frame
    # repeated at the front as the phone does.
    early = rng.random() < 0.05
    first = rng.uniform(-0.7 * span, 0) if early else rng.uniform(0, max(count - 1 - span, 0))
    at = np.clip(np.round(first + step * np.arange(-1, p.WINDOW)).astype(int), 0, count - 1)
    if not plain:
        for k in range(1, len(at)):  # a frame the phone was too busy for
            if rng.random() < 0.05:
                at[k] = at[k - 1]
    # No movement is counted between two clips: the phone never sees a cut.
    joined = np.searchsorted(starts, at, side="right")
    calm = (joined[1:] == joined[:-1]).astype(np.float32)

    height, width = shape
    short = min(height, width)
    side = short if plain else short * np.sqrt(rng.uniform(*np.square(VIEW.get(source, (0.75, 1.0)))))
    aspect = 1.0 if plain else np.exp(rng.uniform(-0.16, 0.16))
    w, h = side * np.sqrt(aspect), side / np.sqrt(aspect)
    if plain:
        x, y, angle = width / 2, height / 2, 0.0
    else:
        x = width / 2 + (rng.beta(2, 2) - 0.5) * max(width - w, 0)
        y = height / 2 + (rng.beta(2, 2) - 0.5) * max(height - h, 0)
        angle = np.radians(rng.uniform(-12, 12) + (rng.choice([90, 270]) if rng.random() < 0.06 else 0))
    flip = -1.0 if rng.random() < 0.5 else 1.0
    look = SimpleNamespace(box=(x, y, w, h, angle, flip), light=None, noise=0.0, hidden=None, blur=[])
    if plain:
        return at, calm, look
    look.light = (np.exp(rng.uniform(np.log(0.5), np.log(1.5))),     # how much
                  np.exp(rng.uniform(np.log(0.7), np.log(1.45))),    # gamma
                  rng.uniform(0.7, 1.35), rng.uniform(0.5, 1.4),     # contrast, colour
                  np.exp(rng.uniform(-0.13, 0.13, 3)))               # white balance
    if rng.random() < 0.4:
        look.noise = rng.uniform(0.0, 0.035)
    if rng.random() < 0.3:                                           # something in the way
        side = rng.uniform(0.1, 0.35, 2)
        corner = rng.uniform(0, 1 - side)
        look.hidden = (*corner, *(corner + side))
    kind = rng.random()
    if kind < 0.25:                                                  # out of focus
        bell = np.exp(-((np.arange(7) - 3) ** 2) / (2 * rng.uniform(0.5, 1.5) ** 2))
        bell /= bell.sum()
        look.blur = [bell[:, None], bell[None, :]]
    elif kind < 0.45:                                                # a moving head
        turn, length = rng.uniform(0, np.pi), rng.uniform(1.5, 3.4)
        streak = np.zeros((7, 7))
        for t in np.linspace(-length, length, 15):
            streak[int(round(3 + t * np.sin(turn))), int(round(3 + t * np.cos(turn)))] += 1 / 15
        look.blur = [streak]
    return at, calm, look


def seen_through(frames, box, size):
    """The size x size picture a phone would take of each frame, where box is
    what it sees: the middle, the width and height, the tilt and whether it is
    mirrored. Past the frame's edge, the frame goes on mirrored."""
    x, y, w, h, angle, flip = box
    cos, sin, right, down = np.cos(angle), np.sin(angle), flip * w / size, h / size
    a, b, d, e = right * cos, -down * sin, right * sin, down * cos
    c, f = x - (a + b) * size / 2, y - (d + e) * size / 2
    corners = [(c + i * a + j * b, f + i * d + j * e) for i in (0, size) for j in (0, size)]
    # Only the part of the frame it looks at, and a pixel to spare.
    (left, top), (far, low) = np.floor(np.min(corners, axis=0)).astype(int) - 1, np.ceil(np.max(corners, axis=0)).astype(int) + 1
    height, width = frames.shape[1:3]
    part = frames[:, max(top, 0):min(low, height), max(left, 0):min(far, width)]
    over = ((0, 0), (max(-top, 0), max(low - height, 0)), (max(-left, 0), max(far - width, 0)), (0, 0))
    if np.any(over):
        part = np.pad(part, over, "symmetric")
    return [Image.fromarray(np.ascontiguousarray(frame)).transform(
        (size, size), Image.Transform.AFFINE, (a, b, c - left, d, e, f - top), Image.Resampling.BILINEAR) for frame in part]


def smeared(x, kernel):
    size, (rows, columns) = x.shape[1], np.array(kernel.shape) // 2
    wide = np.pad(x, ((0, 0), (rows, rows), (columns, columns), (0, 0)), "reflect")
    out = np.zeros_like(x)
    for i, j in np.argwhere(kernel):
        out += wide[:, i:i + size, j:j + size] * np.float32(kernel[i, j])
    return out


def altered(frames, calm, look, size, rng):
    """One window's frames (uint8, the one before it first) changed as drawn:
    16 prepared pictures, -1..1, and their movement energy."""
    pictures = seen_through(frames, look.box, size)
    if look.light:
        light, gamma, contrast, colour, balance = look.light
        shade = (np.arange(256) / 255.0) ** gamma * light
        table = np.rint(np.clip(shade * balance[:, None], 0, 1) * 255).astype(int).ravel().tolist()
        pictures = [picture.point(table) for picture in pictures]
        mean = np.mean([np.asarray(picture)[::6, ::6] @ GREY for picture in pictures])
        mix = contrast * (colour * np.eye(3) + (1 - colour) * GREY)
        rows = np.column_stack([mix, np.full(3, (1 - contrast) * mean)]).ravel().tolist()
        pictures = [picture.convert("RGB", rows) for picture in pictures]
    x = np.stack([np.asarray(picture) for picture in pictures]).astype(np.float32) / 255.0
    for kernel in look.blur:
        x = smeared(x, kernel)
    if look.noise:
        x += rng.standard_normal(x.shape, np.float32) * np.float32(look.noise)
    if look.hidden:
        top, left, low, far = np.rint(np.array(look.hidden) * size).astype(int)
        x[:, top:low, left:far] = 0.35
    x = np.clip(x, 0.0, 1.0) * 2.0 - 1.0
    return x[1:], p.energies(x)[1:] * calm


# ---------------------------------------------------------------- the saved pictures

class Cache:
    """The folder the saved pictures live in: what the frozen part of the CNN
    gives for each, at eight bits a number, with the scale of each channel."""

    # train: the windows of the chores; more: the second lesson's; val: clips.
    FILES = ("scale.npy", "val.npz", "val_low.npy", "val_pooled.npy",
             *(f"{name}{part}" for name in ("train", "more")
               for part in (".npz", "_low.npy", "_energy.npy", "_at.npy", "_done.npy", "_pooled.npy")))

    def __init__(self, folder):
        self.folder = Path(folder)
        self.folder.mkdir(parents=True, exist_ok=True)

    def path(self, name):
        return self.folder / name

    def load(self, name, **kwargs):
        return np.load(self.path(name), **kwargs)

    def settled(self, key):
        """True when the cache was made for these windows; otherwise it is
        emptied and marked as theirs."""
        mark = self.path("made_for.txt")
        if mark.exists() and mark.read_text() == key:
            return True
        for name in self.FILES:
            self.path(name).unlink(missing_ok=True)
        mark.write_text(key)
        return False


def compiled(model, tf):
    """A model as one TensorFlow function that only looks: no training, no
    Keras loop around it."""
    signature = [tf.TensorSpec((None, *model.input.shape[1:]), tf.float32)]
    return tf.function(lambda x: model(x, training=False), input_signature=signature, autograph=False)


def quick(model, tf):
    """A part of the CNN as a function from pictures (n, ...) to its numbers,
    run by TFLite: TensorFlow's own to about the fourth decimal, and on a
    processor four times as fast. Each thread that calls it gets an
    interpreter to itself."""
    converter, folder = p.converter_for(model, [1, *model.input.shape[1:]], tf)
    try:
        content = converter.convert()
    finally:
        shutil.rmtree(folder, ignore_errors=True)
    own = threading.local()

    def run(batch):
        if not hasattr(own, "lite"):
            own.lite = p.Lite(content)
        return own.lite(batch)

    return run


def low_part(cnn, keras, tf):
    return quick(keras.Model(cnn.input, cnn.get_layer(CUT).output), tf)


def channel_scale(run, pictures):
    """One step size per channel, so that its largest values just fit in a
    signed byte."""
    top = np.percentile(np.abs(run(pictures)), 99.95, axis=(0, 1, 2))
    return (np.maximum(top, 1e-3) / 127.0).astype(np.float32)


def to_bytes(x, scale):
    return np.clip(np.round(x / scale), -127, 127).astype(np.int8)


def save_pictures(cache, name, clips, windows, seed, size, run, jobs):
    """Step 1 for the training homes: the windows drawn from these clips, with
    the frame of the lot (8 a second) that each of their pictures shows."""
    if cache.path(f"{name}.npz").exists():
        return
    tasks = plan(clips, windows)
    counts = np.array([count for _, count in tasks])
    total = int(counts.sum())
    first = np.concatenate([[0], np.cumsum(counts)])
    done_path = cache.path(f"{name}_done.npy")
    done = np.load(done_path) if done_path.exists() else np.zeros(len(tasks), bool)
    fresh = not done.any()
    mode = "w+" if fresh else "r+"
    low = np.lib.format.open_memmap(cache.path(f"{name}_low.npy"), mode, np.int8, (total, p.WINDOW, *LOW))
    energy = np.lib.format.open_memmap(cache.path(f"{name}_energy.npy"), mode, np.float32, (total, p.WINDOW))
    shows = np.lib.format.open_memmap(cache.path(f"{name}_at.npy"), mode, np.int32, (total, p.WINDOW))
    print(f"{name}: {total} windows in {len(tasks)} lots, {int(done.sum())} lots done already", flush=True)
    scale_path = cache.path("scale.npy")
    scale = np.load(scale_path) if scale_path.exists() else None

    def lot_of(i):
        """One lot of windows: decoded, drawn and altered."""
        (chunk, count), rng = tasks[i], np.random.default_rng([seed, i])
        try:
            parts = decode_chunk(chunk)
        except Exception as e:  # a clip FFmpeg cannot read: say so, carry on
            print(f"  could not read a run of {chunk[0]['clip']}: {e}", flush=True)
            parts = []
        if not parts:
            return None
        frames = np.concatenate(parts)
        starts = np.cumsum([len(part) for part in parts])[:-1]
        out = []
        for _ in range(count):
            at, calm, look = draw(rng, len(frames), starts, frames.shape[1:3], chunk[0]["source"])
            out.append((*altered(frames[at], calm, look, size, rng), at[1:]))
        return tuple(np.stack(part) for part in zip(*out))

    waiting = [i for i in np.random.default_rng(seed).permutation(len(tasks)) if not done[i]]
    if scale is None:
        first_lot = next(lot for lot in map(lot_of, waiting) if lot is not None)
        scale = channel_scale(run, first_lot[0].reshape(-1, size, size, 3)[:256])
        np.save(scale_path, scale)
    ready, limit = queue.Queue(), threading.Semaphore(2 * jobs)

    def work(i):
        try:
            lot = lot_of(i)
            if lot is not None:
                seen = to_bytes(run(lot[0].reshape(-1, size, size, 3)), scale)
                lot = seen.reshape(-1, p.WINDOW, *LOW), *lot[1:]
            ready.put((i, lot))
        except Exception as e:  # said by the loop below, which stops there
            ready.put((i, e))

    started, made = time.time(), 0
    with ThreadPoolExecutor(jobs) as pool:
        def feed():
            for i in waiting:
                limit.acquire()
                pool.submit(work, i)
        feeder = threading.Thread(target=feed, daemon=True)
        feeder.start()
        for n in range(1, len(waiting) + 1):
            i, result = ready.get()
            limit.release()
            if isinstance(result, Exception):
                raise result
            if result is not None:
                mine = slice(first[i], first[i + 1])
                low[mine], energy[mine], shows[mine] = result
                made += len(result[0])
                done[i] = True
            if n % 100 == 0 or n == len(waiting):
                for part in (low, energy, shows):
                    part.flush()
                np.save(done_path, done)
                rate = made / (time.time() - started)
                print(f"  {n} of {len(waiting)} lots, {made} windows, {rate * p.WINDOW:.0f} pictures a second", flush=True)
        feeder.join()
    of = lambda field: np.repeat([chunk[0][field] for chunk, _ in tasks], counts)
    np.savez(cache.path(f"{name}.npz"), kept=np.repeat(done, counts), label=of("label"), home=of("household"),
             source=of("source"), clip=of("clip"))


def save_clean(cache, name, clips, size, run, jobs):
    """Step 1 for homes the model does not learn from: every frame the phone
    would see, unaltered. The scale comes from the training pictures."""
    if cache.path(f"{name}.npz").exists():
        return
    scale = cache.load("scale.npy")

    def seen(clip):
        try:
            frames = p.clip_frames(clip, size)
        except Exception as e:
            print(f"  could not read {clip['clip']}: {e}", flush=True)
            frames = []
        if not len(frames):
            return np.zeros((0, *LOW), np.int8), np.zeros(0, np.float32)
        return to_bytes(run(frames), scale), p.energies(frames)

    lows, moves, lengths = [], [], []
    started = time.time()
    with ThreadPoolExecutor(jobs) as pool:
        for start in range(0, len(clips), 64):
            for low, moved in pool.map(seen, clips[start:start + 64]):
                lengths.append(len(low))
                lows.append(low)
                moves.append(moved)
            print(f"  {name}: {min(start + 64, len(clips))} of {len(clips)} clips, "
                  f"{sum(lengths) / (time.time() - started):.0f} pictures a second", flush=True)
    np.save(cache.path(f"{name}_low.npy"), np.concatenate(lows))
    np.savez(cache.path(f"{name}.npz"), energy=np.concatenate(moves), length=np.array(lengths),
             clip=np.array([c["clip"] for c in clips]))


# ---------------------------------------------------------------- step 2: the last blocks

def top_part(cnn, keras, from_block=0):
    """The CNN after the cut, sharing its layers with the whole CNN, so what
    this learns is in there too. It learns from from_block on; BatchNorm stays
    as ImageNet left it."""
    top = keras.Model(cnn.get_layer(CUT).output, cnn.output, name="top")
    for layer in top.layers:
        early = layer.name.startswith("block_") and int(layer.name.split("_")[1]) < from_block
        layer.trainable = not early and not isinstance(layer, keras.layers.BatchNormalization)
    return top


def blending(rng, count, strength):
    """How much of each window stays when it is blended with another (mixup):
    at least half, and mostly nearly all."""
    if not strength:
        return np.ones(count, np.float32)
    mix = rng.beta(strength, strength, count).astype(np.float32)
    return np.maximum(mix, 1 - mix)


def source_prior(labels, sources, classes, strength):
    """Per window, how much each class's score is shifted while training:
    strength times the log of how common the class is among the windows of the
    same dataset. A class the dataset never filmed counts as one in a
    thousand, not never, so its score still learns to stay low there."""
    shift = np.zeros((len(labels), classes), np.float32)
    for source in np.unique(sources):
        mine = sources == source
        share = np.bincount(labels[mine], minlength=classes) / mine.sum()
        shift[mine] = strength * np.log(np.maximum(share, 1e-3))
    return shift


def going_on(cache, videos):
    """The second lesson's answers: which actions go on in each saved picture,
    (windows, 16, 157)."""
    saved, at = cache.load("more.npz"), cache.load("more_at.npy")
    actions = {v["clip"]: v["actions"] for v in videos}
    seen = np.zeros((*at.shape, ACTIONS), bool)
    for i, clip in enumerate(saved["clip"]):
        for action, start, end in actions[clip]:
            seen[i, :, int(action[1:])] |= (at[i] >= start * p.CLIP_FPS) & (at[i] <= end * p.CLIP_FPS)
    return seen


def action_layer(keras):
    # Few of them go on at once, so it starts by saying no to each.
    return keras.layers.Dense(ACTIONS, name="going_on", bias_initializer=keras.initializers.Constant(-3.5))


def tune_blocks(cnn, cache, train, val, seen, keys, args, seed, keras, tf):
    """One run of step 2. train: arrays per window; val: arrays per clip; seen:
    the second lesson's answers, or None. Returns the history; the weights in
    cnn are the best epoch's."""
    from sklearn.metrics import f1_score

    top = top_part(cnn, keras, args.from_block)
    low = cache.load("train_low.npy", mmap_mode="r")
    scale = cache.load("scale.npy")
    rows = np.nonzero(train["kept"])[0]
    shift = source_prior(train["label"], train["source"], len(keys), args.prior)
    rng = np.random.default_rng(seed)
    of = args.frames

    pictures = keras.Input((of, *LOW), dtype="float32")
    prior = keras.Input((len(keys),))
    each = top(keras.ops.reshape(pictures, (-1, *LOW)))
    pooled = keras.ops.mean(keras.ops.reshape(each, (-1, of, p.POOLED)), axis=1)
    logits = keras.layers.Dense(len(keys), name="name_it")(keras.layers.Dropout(0.3)(pooled))
    inputs, outputs = [pictures, prior], [keras.layers.Add(name="named")([logits, prior])]
    losses = [keras.losses.CategoricalCrossentropy(from_logits=True, label_smoothing=0.1)]
    if seen is not None:
        # The second lesson: one picture of its own for every chore window.
        more = cache.load("more_low.npy", mmap_mode="r")
        there = np.nonzero(cache.load("more.npz")["kept"])[0]
        one = keras.Input(LOW, dtype="float32")
        inputs.append(one)
        outputs.append(action_layer(keras)(keras.layers.Dropout(0.3)(top(one))))
        losses.append(lambda y, x: ACTIONS_COUNT * tf.reduce_sum(
            tf.nn.sigmoid_cross_entropy_with_logits(labels=tf.cast(y, x.dtype), logits=x), axis=-1))
    model = keras.Model(inputs, outputs)
    namer = keras.Model(pooled, logits)  # the name, from features already averaged

    steps = len(rows) // args.batch
    rate = keras.optimizers.schedules.CosineDecay(
        args.blocks_rate / 20, steps * args.blocks_epochs, warmup_target=args.blocks_rate, warmup_steps=steps // 4)
    optimizer = keras.optimizers.AdamW(rate, weight_decay=0.02, clipnorm=1.0, use_ema=True, ema_momentum=0.998)
    model.compile(optimizer, losses)
    one_hot = np.eye(len(keys), dtype=np.float32)

    class Batches(keras.utils.PyDataset):
        def __init__(self):
            super().__init__(workers=2, max_queue_size=8)
            self.order = rows[rng.permutation(len(rows))]
            self.picks = rng.random((len(rows), p.WINDOW)).argsort(axis=1)[:, :of]
            self.mix = blending(rng, len(rows), args.blend)
            if seen is not None:
                self.more = rng.permutation(np.resize(there, len(rows)))
                self.which = rng.integers(0, p.WINDOW, len(rows))

        def __len__(self):
            return steps

        def __getitem__(self, i):
            some = slice(i * args.batch, (i + 1) * args.batch)
            taken = np.stack([low[r][np.sort(k)] for r, k in zip(self.order[some], self.picks[some])]).astype(np.float32) * scale
            # Each window blended with the one across from it in the lot.
            part = self.mix[some]
            both = lambda x: (x.T * part + x[::-1].T * (1 - part)).T
            x, y = [both(taken), both(shift[self.order[some]])], [both(one_hot[train["label"][self.order[some]]])]
            if seen is not None:
                x.append(np.stack([more[r, k] for r, k in zip(self.more[some], self.which[some])]).astype(np.float32) * scale)
                y.append(seen[self.more[some], self.which[some]].astype(np.float32))
            return tuple(x), tuple(y)

    fast_top = compiled(top, tf)

    def score():
        """Validation macro-F1, each clip named from up to eight pictures."""
        features = np.stack([np.mean(fast_top(some.astype(np.float32) * scale).numpy(), axis=0) for some in val["sample"]])
        guess = np.argmax(namer.predict(features, verbose=0), axis=1)
        return float(f1_score(val["label"], guess, labels=range(len(keys)), average="macro", zero_division=0))

    history, best, best_f1 = [], None, -1.0
    trained = model.trainable_variables
    for epoch in range(1, args.blocks_epochs + 1):
        started = time.time()
        lost = model.fit(Batches(), epochs=1, verbose=0).history
        loss = lost["named_loss" if seen is not None else "loss"][-1]
        # Scored, and kept, with the running average of the weights; training
        # goes on from the weights themselves.
        raw = [v.numpy() for v in trained]
        optimizer.finalize_variable_values(trained)
        f1 = score()
        history.append({"epoch": epoch, "loss": round(float(loss), 4), "val_macro_f1": round(f1, 4)})
        if seen is not None:
            history[-1]["actions_loss"] = round(float(lost["going_on_loss"][-1]), 4)
        print(f"blocks epoch {epoch:2}  loss {loss:.4f}  validation macro-F1 by clip {f1:.4f}  "
              f"({(time.time() - started) / 60:.0f} min)", flush=True)
        if f1 > best_f1:
            best_f1, best = f1, cnn.get_weights()
            cnn.save_weights(p.WORK / UNFINISHED)
        for v, value in zip(trained, raw):
            v.assign(value)
    cnn.set_weights(best)
    return history


# ---------------------------------------------------------------- step 3: features

def pooled_features(cnn, low, scale, keras, tf, label, jobs):
    """What the tuned blocks give for every saved picture, as float16."""
    run = quick(top_part(cnn, keras), tf)
    shape = low.shape[:-3]
    out = np.zeros((*shape, p.POOLED), np.float16)
    each = 256 // int(np.prod(shape[1:])) if len(shape) > 1 else 256

    def some(start):
        pictures = low[start:start + each].reshape(-1, *LOW).astype(np.float32) * scale
        out[start:start + each] = run(pictures).reshape(-1, *shape[1:], p.POOLED)
        return len(pictures)

    started, made = time.time(), 0
    with ThreadPoolExecutor(jobs) as pool:
        for n, count in enumerate(pool.map(some, range(0, len(low), each)), 1):
            made += count
            if n % 400 == 0:
                print(f"  {label}: {n * each} of {len(low)}, {made / (time.time() - started):.0f} pictures a second", flush=True)
    return out


class CleanWindows:
    """The windows the phone would see in a set of clips, from saved features
    of their frames: as pipeline.FeatureWindows, with the clips before each as
    its history."""

    def __init__(self, clips, features, saved, keys, scenes, manifest):
        ends = np.cumsum(saved["length"])
        parts = {c: (features[e - n:e], saved["energy"][e - n:e])
                 for c, e, n in zip(saved["clip"], ends, saved["length"]) if n}
        earlier = p.earlier_clips(clips)
        pooled, energy, chore, scene, clip_of = [], [], [], [], []
        for number, clip in enumerate(clips):
            if clip["clip"] not in parts:
                continue
            (own, moved), history = p.with_history(
                parts[clip["clip"]], [parts[e["clip"]] for e in earlier[clip["clip"]] if e["clip"] in parts])
            room = p.clip_scene(clip, manifest)
            for end in p.labelled_ends(len(own), history):
                rows = np.maximum(np.arange(end - p.WINDOW + 1, end + 1), 0)
                pooled.append(own[rows])
                energy.append(moved[rows, None])
                chore.append(keys.index(clip["label"]))
                scene.append(scenes.index(room) if room in scenes else -1)
                clip_of.append(number)
        self.inputs = {"pooled": np.stack(pooled), "energy": np.stack(energy).astype(np.float32)}
        self.chore, self.scene, self.clip = np.array(chore), np.array(scene), np.array(clip_of)


# ---------------------------------------------------------------- step 4: the LSTM and the heads

def train_head(train, val, more, keys, scenes, args, keras, tf, quiet=False):
    """Step 4. train: arrays per window (pooled, energy, label, scene, source);
    val: CleanWindows; more: the second lesson's (pooled, energy, seen), or
    None. Returns the model, in 05's layout, and its history."""
    from sklearn.metrics import f1_score

    model = p.stage1_model(len(keys), len(scenes))
    logits = keras.Model(model.input, {"chore": model.get_layer("chore_logits").output,
                                       "activity": model.get_layer("activity").output,
                                       "scene": model.get_layer("scene").output,
                                       "going_on": action_layer(keras)(model.get_layer("dropout").output)})
    labels = train["label"]
    count = len(labels)
    working = (labels != len(keys) - 1).astype(np.float32)
    balance = np.where(working > 0, 0.5 / max(working.mean(), 1e-6), 0.5 / max(1 - working.mean(), 1e-6)).astype(np.float32)
    shift = source_prior(labels, train["source"], len(keys), args.prior)
    chores = np.eye(len(keys), dtype=np.float32)[labels] * 0.9 + 0.1 / len(keys)
    rooms = np.eye(len(scenes), dtype=np.float32)[np.maximum(train["scene"], 0)] * (train["scene"] >= 0)[:, None]
    steps = count // args.batch_head
    rate = keras.optimizers.schedules.CosineDecay(
        args.head_rate / 20, steps * args.head_epochs, warmup_target=args.head_rate, warmup_steps=steps)
    optimizer = keras.optimizers.AdamW(rate, weight_decay=args.decay, clipnorm=1.0)
    weights = logits.trainable_variables
    optimizer.build(weights)
    average = [tf.Variable(v) for v in weights]
    rng = np.random.default_rng(args.seed)

    @tf.function(reduce_retracing=True, autograph=False)
    def step(pooled, energy, chore, activity, room, prior, weight, seen, keep):
        n = tf.shape(chore)[0]  # the chores' windows; the second lesson's come after
        with tf.GradientTape() as tape:
            # The same features go missing from all 16 frames.
            pooled = tf.cast(pooled, tf.float32)
            pooled *= tf.cast(tf.random.uniform((tf.shape(pooled)[0], 1, p.POOLED)) < keep, tf.float32) / keep
            out = logits({"pooled": pooled, "energy": energy}, training=True)
            named = tf.reduce_mean(tf.nn.softmax_cross_entropy_with_logits(chore, out["chore"][:n] + prior))
            works = tf.clip_by_value(out["activity"][:n, 0], 1e-6, 1 - 1e-6)
            moved = -tf.reduce_mean(weight * (activity * tf.math.log(works) + (1 - activity) * tf.math.log(1 - works)))
            rooms = tf.math.log(tf.clip_by_value(out["scene"][:n], 1e-6, 1.0))
            placed = -tf.reduce_mean(tf.reduce_sum(room * rooms, axis=1))
            told = tf.reduce_sum(tf.nn.sigmoid_cross_entropy_with_logits(labels=seen, logits=out["going_on"][n:]))
            told /= tf.maximum(tf.cast(tf.shape(seen)[0], tf.float32), 1.0)
            loss = named + 0.5 * moved + 0.3 * placed + ACTIONS_COUNT * told
        optimizer.apply_gradients(zip(tape.gradient(loss, weights), weights))
        for slow, now in zip(average, weights):
            slow.assign(slow * 0.998 + now * 0.002)
        return loss

    history, best, best_f1 = [], None, -1.0
    others = len(more["seen"]) if more else 0
    share = -(-others // steps)  # so that an epoch goes through all of them
    for epoch in range(1, args.head_epochs + 1):
        order, total = rng.permutation(count), 0.0
        next_ones = rng.permutation(others)
        for i in range(steps):
            a = np.sort(order[i * args.batch_head:(i + 1) * args.batch_head])
            b = rng.permutation(a)
            mix = blending(rng, len(a), args.blend)
            m2, m3 = mix[:, None], mix[:, None, None]
            both = lambda x, m: x[a] * m + x[b] * (1 - m)
            pooled = train["pooled"][a].astype(np.float32) * m3 + train["pooled"][b].astype(np.float32) * (1 - m3)
            energy, seen = both(train["energy"], m3), np.zeros((0, ACTIONS), np.float32)
            if others:
                c = np.sort(next_ones[i * share:(i + 1) * share])
                pooled = np.concatenate([pooled, more["pooled"][c].astype(np.float32)])
                energy, seen = np.concatenate([energy, more["energy"][c]]), more["seen"][c]
            total += float(step(pooled, energy, both(chores, m2), both(working, mix), both(rooms, m2),
                                both(shift, m2), both(balance, mix), seen, 1 - args.drop))
        raw = [v.numpy() for v in weights]
        for v, slow in zip(weights, average):
            v.assign(slow)
        guess = model.predict(val.inputs, batch_size=512, verbose=0)["chore"].argmax(axis=1)
        f1 = float(f1_score(val.chore, guess, labels=range(len(keys)), average="macro", zero_division=0))
        history.append({"epoch": epoch, "loss": round(total / steps, 4), "val_macro_f1": round(f1, 4),
                        "val_accuracy": round(float(np.mean(guess == val.chore)), 4)})
        if not quiet:
            print(f"head epoch {epoch:2}  loss {total / steps:.4f}  validation macro-F1 {f1:.4f}  "
                  f"accuracy {history[-1]['val_accuracy']:.4f}", flush=True)
        if f1 > best_f1:
            best_f1, best = f1, model.get_weights()
        for v, value in zip(weights, raw):
            v.assign(value)
    model.set_weights(best)
    return model, history


def whole_model(cnn, head, keys, scenes, size, keras):
    """The tuned CNN and the head as one model in 06's layout."""
    frames = keras.Input((p.WINDOW, size, size, 3), name="frames")
    energy = keras.Input((p.WINDOW, 1), name="energy")
    project = keras.layers.TimeDistributed(keras.layers.Dense(p.EMBED, name="projection"), name="project")
    x = project(keras.layers.TimeDistributed(cnn, name="cnn")(frames))
    chore, activity, scene = p.heads(keras.layers.Concatenate(name="with_energy")([x, energy]), len(keys), len(scenes))
    model = keras.Model({"frames": frames, "energy": energy},
                        {"chore": keras.layers.Softmax(name="chore")(chore), "activity": activity, "scene": scene})
    project.layer.set_weights(head.get_layer("project").layer.get_weights())
    for name in ("lstm", "chore_logits", "activity", "scene"):
        model.get_layer(name).set_weights(head.get_layer(name).get_weights())
    return model


# ---------------------------------------------------------------- all of it

def settings(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cache", default=str(p.DATA / "cache"), help="where the saved pictures go (default data/cache)")
    parser.add_argument("--step", choices=["pictures", "blocks", "features", "head"], help="run only this step")
    parser.add_argument("--windows", type=int, default=2000, help="training windows a chore (default 2000)")
    parser.add_argument("--actions", type=int, default=16000,
                        help="windows of the second lesson, Charades-Ego's actions (default 16000; 0 for none)")
    parser.add_argument("--jobs", type=int, default=6, help="clips worked on at once (default 6)")
    parser.add_argument("--prior", type=float, default=0.5, help="how much of a dataset's own mix of chores is taken out")
    parser.add_argument("--frames", type=int, default=3, help="pictures of a window averaged while tuning the blocks")
    parser.add_argument("--batch", type=int, default=32, help="windows a step while tuning the blocks")
    parser.add_argument("--from-block", type=int, default=10, help="the first of the CNN's blocks that learns (7 at least; default 10)")
    parser.add_argument("--runs", type=int, default=2, help="how often the blocks are tuned, for the average of them all (default 2)")
    parser.add_argument("--keep", type=float, default=0.35, help="how much of ImageNet's own weights that average keeps (default 0.35)")
    parser.add_argument("--blocks", help="blocks tuned before (a blocks.weights.h5), taken as they are in place of step 2")
    parser.add_argument("--blocks-epochs", type=int, default=6)
    parser.add_argument("--blocks-rate", type=float, default=2e-4)
    parser.add_argument("--batch-head", type=int, default=128)
    parser.add_argument("--head-epochs", type=int, default=12)
    parser.add_argument("--head-rate", type=float, default=1e-3)
    parser.add_argument("--decay", type=float, default=0.02)
    parser.add_argument("--drop", type=float, default=0.4, help="share of the features dropped while training the head")
    parser.add_argument("--blend", type=float, default=0.2, help="how strongly windows are blended (0: not at all)")
    parser.add_argument("--seed", type=int, default=7)
    return parser.parse_args(argv)


def training_arrays(cache, clips, keys, scenes, manifest):
    """Per training window: its label, home, dataset and room, as numbers."""
    saved = cache.load("train.npz")
    by_clip = {c["clip"]: c for c in clips}
    rooms = [p.clip_scene(by_clip[c], manifest) for c in saved["clip"]]
    return {"kept": saved["kept"], "source": saved["source"], "home": saved["home"],
            "label": np.array([keys.index(x) for x in saved["label"]]),
            "scene": np.array([scenes.index(r) if r in scenes else -1 for r in rooms])}


def main():
    args = settings()
    import tensorflow as tf
    from tensorflow import keras

    p.need_ffmpeg()
    keras.utils.set_random_seed(args.seed)
    manifest = p.load_manifest()
    keys, scenes, size = p.class_keys(manifest), p.scene_keys(manifest), p.input_size()
    clips, splits = p.read_clips(), p.read_splits()
    learn, check = p.clips_in("train", clips, splits), p.clips_in("val", clips, splits)
    videos = whole_videos(splits) if args.actions else []
    cache = Cache(args.cache)
    cnn = p.trunk(size)
    p.WORK.mkdir(parents=True, exist_ok=True)

    key = hashlib.sha256(json.dumps([[c["clip"] for c in learn], [c["clip"] for c in check], args.windows,
                                     [Path(v["clip"]).name for v in videos], args.actions, args.seed,
                                     size, SPEEDS, VIEW, CUT]).encode()).hexdigest()
    if not cache.settled(key):
        for file in p.WORK.glob("blocks.*"):
            file.unlink()

    wanted = lambda step: args.step in (None, step)
    if wanted("pictures"):
        run = low_part(cnn, keras, tf)
        save_pictures(cache, "train", learn, args.windows, args.seed, size, run, args.jobs)
        save_clean(cache, "val", check, size, run, args.jobs)
        if videos:
            save_pictures(cache, "more", videos, args.actions, args.seed + 1, size, run, args.jobs)
    train = training_arrays(cache, clips, keys, scenes, manifest)
    scale = cache.load("scale.npy")
    seen = going_on(cache, videos) if videos else None

    tuned = Path(args.blocks) if args.blocks else p.WORK / "blocks.weights.h5"
    if args.blocks and not tuned.exists():
        p.fail(f"{tuned} is missing")
    told = tuned.with_name(HISTORY)
    metrics = json.loads(told.read_text()) if told.exists() else {}
    if wanted("blocks") and not tuned.exists():
        saved, low = cache.load("val.npz"), cache.load("val_low.npy", mmap_mode="r")
        ends = np.cumsum(saved["length"])
        label_of = {c["clip"]: keys.index(c["label"]) for c in check}
        some = [(low[np.unique(np.linspace(e - n, e - 1, 8).astype(int))], label_of[c])
                for c, e, n in zip(saved["clip"], ends, saved["length"]) if n]
        checked = {"sample": [s for s, _ in some], "label": np.array([x for _, x in some])}
        untouched, runs = cnn.get_weights(), []
        for n in range(1, args.runs + 1):
            own = p.WORK / RUN.format(n)
            if own.exists():
                cnn.load_weights(own)
            else:
                seed = args.seed + 100 * (n - 1)
                keras.utils.set_random_seed(seed)
                cnn.set_weights(untouched)
                print(f"blocks, run {n} of {args.runs}", flush=True)
                metrics[f"blocks, run {n}"] = tune_blocks(cnn, cache, train, checked, seen, keys, args, seed, keras, tf)
                p.write_json(told, metrics)
                (p.WORK / UNFINISHED).replace(own)
            runs.append(cnn.get_weights())
        cnn.set_weights([args.keep * start + (1 - args.keep) * np.mean(same, axis=0)
                         for start, same in zip(untouched, zip(*runs))])
        cnn.save_weights(tuned)
        for n in range(1, args.runs + 1):
            (p.WORK / RUN.format(n)).unlink()
        for name in ("train", "val", "more"):
            cache.path(f"{name}_pooled.npy").unlink(missing_ok=True)
    elif tuned.exists():
        cnn.load_weights(tuned)

    if wanted("features"):
        for name in ("train", "val", *(["more"] if videos else [])):
            # Those in the cache may come from other blocks.
            if args.blocks or not cache.path(f"{name}_pooled.npy").exists():
                np.save(cache.path(f"{name}_pooled.npy"),
                        pooled_features(cnn, cache.load(f"{name}_low.npy", mmap_mode="r"), scale, keras, tf, name, args.jobs))

    if wanted("head"):
        rows = np.nonzero(train["kept"])[0]
        arrays = {k: v[rows] for k, v in train.items()}
        arrays["pooled"] = cache.load("train_pooled.npy", mmap_mode="r")[rows]
        arrays["energy"] = cache.load("train_energy.npy")[rows][:, :, None]
        more = None
        if videos:
            rows = np.nonzero(cache.load("more.npz")["kept"])[0]
            # An action counts as much as the part of the window it goes on for.
            more = {"pooled": cache.load("more_pooled.npy", mmap_mode="r")[rows],
                    "energy": cache.load("more_energy.npy")[rows][:, :, None], "seen": seen[rows].mean(axis=1, dtype=np.float32)}
        val = CleanWindows(check, cache.load("val_pooled.npy"), cache.load("val.npz"), keys, scenes, manifest)
        print(f"{len(arrays['label'])} training windows, {len(val.chore)} validation windows, {len(keys)} classes", flush=True)
        head, metrics["head"] = train_head(arrays, val, more, keys, scenes, args, keras, tf)
        whole_model(cnn, head, keys, scenes, size, keras).save(p.WORK / "stage2.keras")
        report(head, val, keys, metrics, args)


def report(head, val, keys, metrics, args):
    from sklearn.metrics import confusion_matrix, precision_recall_fscore_support

    guess = head.predict(val.inputs, batch_size=512, verbose=0)["chore"].argmax(axis=1)
    precision, recall, f1, support = precision_recall_fscore_support(val.chore, guess, labels=range(len(keys)), zero_division=0)
    best = max(metrics["head"], key=lambda e: e["val_macro_f1"])
    p.write_json(p.METRICS / "stage2.json", {
        "trained_by": "11_train_on_cpu.py", "settings": {k: v for k, v in vars(args).items() if k not in ("cache", "step")},
        "best_val_macro_f1": best["val_macro_f1"], "epochs": metrics,
        "per_chore": [{"chore": k, "precision": round(float(precision[i]), 4), "recall": round(float(recall[i]), 4),
                       "f1": round(float(f1[i]), 4), "windows": int(support[i])} for i, k in enumerate(keys)],
        "confusion": confusion_matrix(val.chore, guess, labels=range(len(keys))).tolist(),
    })
    for i, k in enumerate(keys):
        print(f"  {k:28} precision {precision[i]:.2f}  recall {recall[i]:.2f}  F1 {f1[i]:.2f}  {int(support[i]):5} windows")
    print(f"Best validation macro-F1 {best['val_macro_f1']:.4f}. Saved artifacts/work/stage2.keras and artifacts/metrics/stage2.json")


if __name__ == "__main__":
    main()
