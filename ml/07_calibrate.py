"""M7: calibrate the probabilities and pick each chore's thresholds.

    python ml/07_calibrate.py [--idle-rate 0.05] [--within 60] [--dry-run]

Runs the best trained model (06's stage 3, else 2 from 06 or 11, else 05's stage
1) over the validation split exactly as the phone will: 4 frames a second,
prepared as the phone prepares them, one signal about every second.

1. Temperature. One number T divides the chore logits so that a probability of
   0.8 means right about 80 percent of the time; T is chosen to minimise the
   validation log-loss. 08 builds it into temporal.tflite.

2. The odds. The model learned with every chore about equally often, one window in
   twenty-eight, so on its own it asks for strong evidence before it names one.
   On the phone the question is another: this child was told to do this chore, so
   is this it? By Bayes' rule the chore's odds are then those the model gives
   times one number, assigned_odds. It is chosen like the temperature, to
   minimise the validation log-loss, now of that question, for a child who is at
   the chore half of the time (pipeline.even_odds), over all chores together.
   A chore that was one window in twenty-eight should come out near 27. The Done
   gate and the parent's evidence both use the probability after this, so 0.6
   means more likely this chore than not.

3. Thresholds, for every movement-checked chore. One that shares another's class
   (watched_as in the manifest) is measured on that class's sessions, with its
   own minimum seconds. The chores its entry in the config lists under
   also_counts, if any, are a real part of it; their probability is added to the
   chore's own, here as on the phone (pipeline.counted). That list is set by hand
   and left alone here.
   A household's clips of one label are joined into sessions, and each session is
   played through the Done gate (pipeline.DoneGate, the app's own rule) for
   every pair of min_probability and min_activity on a grid. Every home counts:
   one with too little footage for a session is played again from the start until
   there is enough (pipeline.sessions). Until 28 December 2026 a session was as
   long as its clips. Two in five of the wrong-chore ones were too short for Done
   to show at all, which flattered these rates, and some chores had two or three
   of their own to go by. Limits chosen on full ones did better in homes left out
   of the choosing, in 44 tries of 50 with a first model.
   - idle false triggers: of the "other" sessions (idle, walking, talking,
     playing, on the phone), how many would have shown Done for this chore within
     two minutes, or twice its minimum where that is longer. Meant to stay under
     --idle-rate (5 percent).
   - wrong-chore triggers: of the sessions of every other chore, those that
     count as this one left out, how many would have shown Done in the same
     time. Meant to stay under --wrong-rate (10 percent): a child sweeping is not
     washing the dishes.
   - the look-alike: the same for the one other chore that would have shown it
     most often. A mean over twenty chores hides it: with washing the dishes let
     through four times in five, "wash the fruit" still showed Done in only one
     wrong session of ten, and a mug passed for fruit (QA, 28 December 2026).
     Each chore's share is blended with that of all of them, as if
     --shared-sessions more had gone that way, since the highest of twenty
     shares from a few sessions each is mostly chance.
   - work hits: of this chore's sessions, how many showed Done no later than
     --within seconds after a perfect detector could have (the chore's minimum
     seconds of movement).
   The pair with the best sum of hits and margin, less the look-alike's share,
   is chosen, every point over either rate taking five points off that (OVER):
   showing Done for the look-alike costs what missing the work does. The margin
   is the share of the chore's own moments that count, less the share of all
   others that do (phone_margin in 09): with a handful of sessions many pairs
   hit equally often, and the hundreds of moments tell which of them makes the
   fewest mistakes. The rates are a price and not a wall because with a few dozen
   idle sessions one of them is three points: a wall would turn on that one.
   Picked on half of the homes and scored on the other half, the price finds
   more of the work than the wall does, for half a point more false triggers.
   A few homes say little about a chore, and a pair picked from two sessions is
   noise, so a chore's hits are blended with the mean of all chores' first, as
   if --shared-sessions (10) more sessions had gone the way they go for the
   average chore: one with few sessions stays near what works for all, one
   with many follows its own. What works best for all chores together, at the
   same price on average, becomes the defaults, which a chore with no entry of
   its own gets.
   A chore whose pair is over a rate is marked, and so is one that misses more
   than 10 percent of real work: the plan asks for both at once.
   min_seconds stays as the catalogue sets it; gap_seconds and min_movement (what
   a phone lying still sees of its own noise) as the config sets them by hand.
   Each run sets min_probability and min_activity in the defaults, and sets or
   clears them for every chore it calibrates, so an earlier run's pair never
   lingers; any other setting in a chore's entry is left alone.

The expected false-trigger rates and work miss rate at the chosen
thresholds are printed per chore, with what the evidence would tell a parent
(evidence_bands are set by hand), then written to backend/resources/
model_config.json (BE-6: phones read it at their next app open, no new APK)
with a new version, and to artifacts/work/calibration.json for 08.
--dry-run prints the table and writes nothing.
"""
import argparse
import datetime

import numpy as np

import pipeline as p

PROBABILITIES = np.round(np.arange(0.30, 0.951, 0.05), 2)
ACTIVITIES = np.round(np.arange(0.10, 0.801, 0.10), 2)
WORK_TARGET = 0.90  # the plan's target: Done in at least 90 percent of real work
OVER = 5.0  # points of work missed that one point over the rates counts as


def softmax(logits, temperature):
    z = logits / temperature
    z = z - z.max(axis=1, keepdims=True)
    e = np.exp(z)
    return e / e.sum(axis=1, keepdims=True)


def fit_temperature(logits, labels):
    best, best_loss = 1.0, np.inf
    for t in np.arange(0.5, 5.001, 0.01):
        probabilities = softmax(logits, t)
        loss = -np.mean(np.log(probabilities[np.arange(len(labels)), labels] + 1e-12))
        if loss < best_loss:
            best, best_loss = float(t), loss
    return round(best, 2), float(best_loss)


def fit_odds(probabilities, labels):
    """assigned_odds, and the log-loss with it and without. probabilities: of
    every window, "other" last."""
    other = probabilities.shape[1] - 1
    chores = [c for c in range(other) if np.sum(labels == c) >= 30]
    weights = {c: p.even_odds(labels, [c], other) for c in chores}

    def loss(odds):
        each = []
        for c in chores:
            says = np.clip(p.target_probability(probabilities, [c], odds), 1e-6, 1 - 1e-6)
            each.append(-np.sum(weights[c] * np.log(np.where(labels == c, says, 1 - says))))
        return float(np.mean(each))

    best = min(np.unique(np.round(np.geomspace(1, 200, 80))), key=loss)
    return float(best), loss(best), loss(1.0)


def seen_by_gate(target, sessions, settings):
    """Sessions (as pipeline.session_arrays) as the gate sees them for one
    chore, whatever min_probability and min_activity: times, the chore's
    probability, activity, and which signals its other rules let count."""
    others = {**settings, "min_probability": 0.0, "min_activity": 0.0}
    return [(session[0], p.target_probability(session[1], target, settings["assigned_odds"]), session[2],
             p.counting(session, target, others)) for session in sessions]


def rates(positive, idle, wrong, gate_settings, within, shared):
    """For one pair of thresholds, over sessions from seen_by_gate: the share
    of idle and of wrong-chore sessions that would show Done, that of the
    look-alike (pipeline.look_alike), the work hit rate, and the median seconds
    to Done. wrong: a list of sessions per other chore."""
    min_probability, min_activity, min_seconds, gap = gate_settings

    def done(session):
        times, probability, activity, may = session
        return p.fast_done_time(times, may & (probability >= min_probability) & (activity >= min_activity), min_seconds, gap)

    reached = lambda group: [done(s) is not None for s in group]
    _, alike, all_wrong = p.look_alike([reached(group) for group in wrong], shared) or (None, None, None)
    times = [done(s) for s in positive]
    hits = [t for t in times if t is not None and t <= min_seconds + within]
    finished = [t for t in times if t is not None]
    return (float(np.mean(reached(idle))) if idle else None, all_wrong, alike, len(hits) / len(positive) if positive else None,
            float(np.median(finished)) if finished else None)


def grid_of(positive, idle, wrong, min_seconds, gap, within, shared):
    """rates() for every pair on the grid: arrays (probabilities, activities)
    of the idle rate, the wrong-chore rate, the look-alike's rate and the hit
    rate, and the medians."""
    cells = [[rates(positive, idle, wrong, (probability, activity, min_seconds, gap), within, shared)
              for activity in ACTIVITIES] for probability in PROBABILITIES]
    pick = lambda i: np.array([[np.nan if cell[i] is None else cell[i] for cell in row] for row in cells], float)
    return tuple(pick(i) for i in range(5))


def margins_of(target, moments, labels, other, settings):
    """For every pair on the grid, the share of a chore's own moments that
    count less the share of all others that do, weighed by pipeline.even_odds.
    moments: every validation window, as if one session's signals."""
    mine = labels == target[0]
    if not mine.any():
        return np.zeros((len(PROBABILITIES), len(ACTIVITIES)))
    weights = p.even_odds(labels, target, other)
    worth = np.where(mine, weights / weights[mine].sum(), -weights / weights[~mine].sum())
    (_, says, moves, may), = seen_by_gate(target, [moments], settings)
    return np.array([[worth[may & (says >= probability) & (moves >= activity)].sum()
                      for activity in ACTIVITIES] for probability in PROBABILITIES])


def choose(good, idle, wrong, alike, idle_rate, wrong_rate):
    """The place on the grid where good (hits and margin together), less the
    look-alike's share and what it is over the rates, is highest, and whether it
    is under both. On a tie, the stricter pair."""
    over = np.maximum(np.nan_to_num(idle) - idle_rate, 0) + np.maximum(np.nan_to_num(wrong) - wrong_rate, 0)
    worth = good - np.nan_to_num(alike) - OVER * over
    _, _, i, j = max((round(float(worth[i, j]), 6), i + j, i, j) for i, j in np.ndindex(worth.shape))
    return (i, j), bool(over[i, j] <= 1e-9)


def told_to_parents(measured, chosen_pairs):
    """The mean probability a parent would see, for sessions in which Done
    appears at the chosen thresholds: of real work, and of everything else."""
    real, false = [], []
    for key, (positive, others, min_seconds, gap) in measured.items():
        probability, activity = chosen_pairs[key]
        for group, into in ((positive, real), (others, false)):
            for times, says, moves, may in group:
                at = p.fast_done_time(times, may & (says >= probability) & (moves >= activity), min_seconds, gap)
                if at is not None:
                    into.append(float(says[times <= at].mean()))
    return np.array(real), np.array(false)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--idle-rate", type=float, default=0.05)
    parser.add_argument("--wrong-rate", type=float, default=0.10)
    parser.add_argument("--within", type=float, default=60.0)
    parser.add_argument("--shared-sessions", type=float, default=10,
                        help="how many sessions of the average chore a chore's own are blended with")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    p.need_ffmpeg()
    manifest = p.load_manifest()
    keys, classes = p.class_keys(manifest), p.class_of(manifest)
    chores = p.chore_by_key(manifest)
    config = p.load_config()
    size = p.input_size(config)
    name, backbone, _, lstm = p.deployable()
    print(f"Calibrating {name} on the validation split, input size {size}.")

    val = p.clips_in("val")
    parts = {}
    for clip in val:
        frames = p.clip_frames(clip, size)
        if len(frames):
            parts[clip["clip"]] = (backbone.predict(frames, verbose=0), p.energies(frames))

    def raw(windows):
        logits, activity, _ = lstm.predict(windows, verbose=0)
        return logits, activity[:, 0]

    # 1. Temperature, on every validation window, with the clips before each
    # as its history, as stage 1 trained.
    window_logits, window_activity, window_movement, window_labels = [], [], [], []
    earlier = p.earlier_clips(val)
    for clip in val:
        if clip["clip"] in parts:
            (embeddings, energy), history = p.with_history(
                parts[clip["clip"]], [parts[e["clip"]] for e in earlier[clip["clip"]] if e["clip"] in parts])
            ends = p.labelled_ends(len(embeddings), history)
            windows = np.stack([p.window_at(embeddings, energy, e) for e in ends])
            logits, activity = raw(windows)
            window_logits.append(logits)
            window_activity.append(activity)
            window_movement.append(windows[:, :, -1].mean(axis=1))
            window_labels += [keys.index(clip["label"])] * len(ends)
    if not window_logits:
        p.fail("no validation clips could be read")
    window_logits, window_labels = np.concatenate(window_logits), np.array(window_labels)
    temperature, loss = fit_temperature(window_logits, window_labels)
    print(f"Temperature {temperature} (validation log-loss {loss:.4f}).")

    # 2. What the phone knows and the model does not: which chore was given.
    window_says = softmax(window_logits, temperature)
    odds, with_odds, without = fit_odds(window_says, window_labels)
    config["defaults"] = {**(config.get("defaults") or {}), "assigned_odds": odds}
    print(f"Odds of the assigned chore times {odds:g} (log-loss {with_odds:.4f}, against {without:.4f} without).")

    def temporal(windows):
        logits, activity = raw(windows)
        return softmax(logits, temperature), activity

    def signals_of(group):
        return [p.session_arrays(p.session_signals([parts[c["clip"]] for c in session if c["clip"] in parts], temporal))
                for session in group]

    # 3. Thresholds, per chore.
    if not p.sessions(val, "other", 120):
        p.fail('no "other" sessions in the validation split to measure idle false triggers on')
    moments = np.arange(len(window_labels)), window_says, np.concatenate(window_activity), np.concatenate(window_movement)
    measured, played, made = {}, {}, {}
    for key, learned_from in classes.items():
        settings = p.thresholds_for(config, key, chores[key].get("min_active_seconds"))
        min_seconds, gap = settings["min_seconds"], settings["gap_seconds"]
        target = p.counted(keys, classes, key, settings["also_counts"])
        work = signals_of(p.sessions(val, learned_from, min_seconds + args.within + 30))
        positive = seen_by_gate(target, [s for s in work if len(s[0])], settings)
        each = p.sessions_of_each(val, keys, min_seconds, signals_of, made)
        idle = seen_by_gate(target, each["other"], settings)
        wrong = [seen_by_gate(target, each[k], settings) for i, k in enumerate(keys[:-1]) if i not in target]
        measured[key] = (grid_of(positive, idle, wrong, min_seconds, gap, args.within, args.shared_sessions),
                         margins_of(target, moments, window_labels, len(keys) - 1, settings), len(positive), len(idle))
        if key == learned_from:
            played[key] = positive, idle + sum(wrong, []), min_seconds, gap

    # What works for all chores together: each class counts once.
    own = [(grid, margin) for key, (grid, margin, sessions, *_) in measured.items() if classes[key] == key and sessions]
    if not own:
        p.fail("no chore has a validation session long enough for Done")
    everyone = [np.nanmean([grid[i] for grid, _ in own], axis=0) for i in range(4)]
    shared, _ = choose(everyone[3] + np.mean([margin for _, margin in own], axis=0), *everyone[:3],
                       args.idle_rate, args.wrong_rate)
    defaults = {"min_probability": float(PROBABILITIES[shared[0]]), "min_activity": float(ACTIVITIES[shared[1]])}

    chosen, table = {}, []
    for key, (grid, margin, sessions, idling) in measured.items():
        idle, wrong, alike, hits, median = grid
        blended = everyone[3] if not sessions else (
            (sessions * hits + args.shared_sessions * everyone[3]) / (sessions + args.shared_sessions))
        at, safe = choose(blended + margin, idle, wrong, alike, args.idle_rate, args.wrong_rate)
        pair = {"min_probability": float(PROBABILITIES[at[0]]), "min_activity": float(ACTIVITIES[at[1]])}
        if pair != defaults:
            chosen[key] = pair
        value = lambda array: None if np.isnan(array[at]) else float(array[at])
        notes = ([] if safe else ["over a rate"]) + ([] if sessions else ["no sessions of its own"])
        if sessions and value(hits) < WORK_TARGET:
            notes.append(f"misses over {1 - WORK_TARGET:.0%} of real work")
        table.append((key, *pair.values(), value(idle), value(wrong), value(alike), value(hits), value(median), sessions,
                      idling, "; ".join(notes)))

    print(f"\n{'chore':30} {'prob':>5} {'act':>5} {'idle':>6} {'wrong':>6} {'alike':>6} {'miss':>6} {'median':>7} {'work':>5} {'idle':>5}")
    print(f"{'':30} {'':>5} {'':>5} {'Done%':>6} {'Done%':>6} {'Done%':>6} {'%':>6} {'s':>7} {'sess':>5} {'sess':>5}")
    for key, probability, activity, idle, wrong, alike, hit, median, n_pos, n_neg, note in table:
        def pct(x):
            return "-" if x is None else f"{100 * x:.1f}"
        miss = None if hit is None else 1 - hit
        print(f"{key:30} {probability if probability is not None else '-':>5} {activity if activity is not None else '-':>5} "
              f"{pct(idle):>6} {pct(wrong):>6} {pct(alike):>6} {pct(miss):>6} {median if median is not None else '-':>7} "
              f"{n_pos:>5} {n_neg:>5}  {note}")
    print(f"All chores together, now the defaults: probability {defaults['min_probability']}, activity "
          f"{defaults['min_activity']}: Done in {everyone[3][shared]:.1%} of work, {everyone[0][shared]:.1%} of idle, "
          f"{everyone[1][shared]:.1%} of wrong-chore and {everyone[2][shared]:.1%} of look-alike sessions.")
    real, false = told_to_parents(played, {row[0]: row[1:3] for row in table})
    band = (config.get("evidence_bands") or {}).get("probability", 0.6)
    for name, group in (("real work", real), ("everything else", false)):
        if len(group):
            print(f"Where Done shows, the mean probability a parent sees for {name}: median {np.median(group):.2f}, "
                  f"a tenth under {np.percentile(group, 10):.2f}; under the evidence band of {band}: {np.mean(group < band):.0%}.")

    if args.dry_run:
        print("\nDry run: nothing written.")
        return
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M")
    config["version"] = f"calibrated-{stamp}"
    config["model"]["temperature"] = temperature
    config["model"]["other_class"] = len(keys) - 1
    config["defaults"] = {**(config.get("defaults") or {}), **defaults}
    entries = dict(config.get("chores") or {})
    for key in classes:
        entry = {k: v for k, v in (entries.get(key) or {}).items() if k not in ("min_probability", "min_activity")}
        entry.update(chosen.get(key, {}))
        if entry:
            entries[key] = entry
        else:
            entries.pop(key, None)
    config["chores"] = entries
    p.write_json(p.MODEL_CONFIG, config)
    p.write_json(p.WORK / "calibration.json", {
        "model": name, "temperature": temperature, "version": config["version"],
        "assigned_odds": odds, "idle_rate": args.idle_rate, "wrong_rate": args.wrong_rate, "within": args.within,
        "shared_sessions": args.shared_sessions, "defaults": defaults,
        "chores": {row[0]: {"min_probability": row[1], "min_activity": row[2], "idle_false_trigger": row[3],
                            "wrong_chore_trigger": row[4], "look_alike_trigger": row[5], "work_hit": row[6],
                            "median_seconds_to_done": row[7], "work_sessions": row[8], "idle_sessions": row[9],
                            "note": row[10]} for row in table},
    })
    print(f"\nWrote backend/resources/model_config.json (version {config['version']}) and artifacts/work/calibration.json.")


if __name__ == "__main__":
    main()
