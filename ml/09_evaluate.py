"""M9: every Chapter 4 table, from the saved models and splits, in one command.

    python ml/09_evaluate.py [--within 60] [--watch-rule 0.60] [--submissions export.tsv]

Runs the two TFLite files the phone ships (artifacts/backbone.tflite and
temporal.tflite, from 08) over the held-out households (the test split), the
way the phone runs them, and writes CSV files to artifacts/chapter4/:

Does it recognise the chore? (every test window; also for your own clips and
the public ones apart, each source apart, and all but Charades-Ego, which
is the test set from before Charades-Ego was added)
    recognition_summary.csv     windows, top-1 accuracy, macro-F1, calibration
                                error (ECE, 15 bins)
    recognition_per_chore.csv   precision, recall, F1 and windows per chore
    confusion_matrix.csv        rows: true chore, columns: predicted
    calibration_bins.csv        confidence against accuracy, for the
                                reliability diagram

Does the phone recognise each chore it watches for? (every test window)
    detection_per_chore.csv     per chore in the catalogue, not per class. The
                                phone never has to pick one chore out of all of
                                them: the child was given one, and it asks
                                whether this is it. So first, by its rule and
                                thresholds in the model config (assigned_odds,
                                min_probability, min_activity, min_movement,
                                also_counts): phone_finds, how many of the
                                chore's own windows it takes for the chore;
                                phone_mistakes, how many of everything else, half
                                of that nothing at all and half some other chore
                                (pipeline.even_odds); and phone_margin, the first
                                less the second. A phone that always says yes, or
                                guesses, has a margin of 0, one that is never
                                wrong 1. (An F1 of this question would flatter:
                                always saying yes gets 0.67.) Then the harder
                                question: precision, recall and F1 when the
                                chore, with those that count as it, has to be
                                the model's top guess of all

Does it know the room? (the windows whose clip has a room: pipeline.clip_scene)
    scene_accuracy.csv          per room: windows and how many the scene head
                                put in it; then all of them, and kitchen or
                                not, which is what a chore's rooms switch in
                                the model config would ask

Does Done appear at the right time? (your own clips: the in-domain ones; the
public ones only if you have none yet, and the file says so)
    done_timing.csv             per chore, at the thresholds the server serves
                                now (backend/resources/model_config.json): how
                                often Done appears within two minutes (or twice
                                the chore's minimum, if longer) of idling or
                                play, how often while a different chore is done,
                                and while the one is done that it takes for this
                                one most (look_alike, pipeline.look_alike:
                                washing the dishes for washing the fruit), how
                                often it fails to appear in real work (not
                                within --within seconds of the chore's
                                minimum), median seconds until Done. A home
                                with too little footage for a session is played
                                again from the start until there is enough
                                (pipeline.sessions), so every home counts. Then
                                the note the parent gets with a session that
                                reached Done but looked more like another
                                chore: how often a different chore gets it, as
                                it should, and how often the real work does. A
                                chore that shares another's class (watched_as)
                                is measured on that class's sessions

Which chores is it good enough for? (only with --watch-rule. QA of 16 December:
the phone watches only the chores that are sure to be detected. That was read as
an F1 of at least 0.60 for the model's top guess, out of six classes. Out of
over twenty, and for a phone that was told which chore to look for, the same
bar is put to phone_margin in detection_per_chore.csv: 0.60 means it finds at
least six in ten of the chore's moments, and more for every mistake it makes)
    model_config.json           every chore that falls under it gets
                                watched: false, so a parent checks it, with
                                the numbers in _why_not_watched; one that has
                                reached it loses the switch

Do parents agree? (only with --submissions: the 30 tester families' sessions,
exported from the server's database)
    parent_agreement.csv        per evidence level, sessions approved and
                                turned down, and the turned-down sessions that
                                had Done available (the new "false approval");
                                sessions the server approved by itself are a
                                level of their own, turned down meaning the
                                parent undid it (an automatic approval left
                                standing counts as approved)

    Export it on the server machine with:
    C:\\xampp\\mysql\\bin\\mysql.exe -u root chorequest -B -e "SELECT id,
      verification_mode, model_confidence, active_seconds,
      JSON_UNQUOTE(JSON_EXTRACT(evidence, '$.scene_change')) AS scene_change,
      routing, parent_decision, status FROM submissions
      WHERE verification_mode IN ('lstm', 'manual')"
      > export.tsv

Is it light enough for a phone? Those numbers come from the phones themselves:
the debug benchmark screen (M11). Is it better than a ready-made model? See
12_baselines.py, which writes the same files for MoViNet.
"""
import argparse
import csv
import json

import numpy as np

import pipeline as p

BINS = 15


def write_csv(name, header, rows):
    p.CHAPTER4.mkdir(parents=True, exist_ok=True)
    with open(p.CHAPTER4 / name, "w", encoding="utf-8", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(header)
        writer.writerows(rows)


def calibration_error(confidence, right):
    edges = np.linspace(0, 1, BINS + 1)
    rows, error = [], 0.0
    for low, high in zip(edges[:-1], edges[1:]):
        inside = (confidence > low) & (confidence <= high)
        if inside.any():
            gap = abs(confidence[inside].mean() - right[inside].mean())
            error += inside.mean() * gap
            rows.append((round(low, 3), round(high, 3), int(inside.sum()),
                         round(float(confidence[inside].mean()), 4), round(float(right[inside].mean()), 4)))
        else:
            rows.append((round(low, 3), round(high, 3), 0, "", ""))
    return float(error), rows


def recognition(truth, probabilities, keys, domains, sources=None):
    from sklearn.metrics import confusion_matrix, f1_score, precision_recall_fscore_support

    guess = probabilities.argmax(axis=1)
    confidence = probabilities.max(axis=1)
    subsets = {"all": np.ones(len(truth), bool), "own": domains == "own", "public": domains == "public"}
    if sources is not None:
        for source in sorted(set(sources)):
            subsets[source] = sources == source
        if "charades_ego" in subsets:
            subsets["all_but_charades_ego"] = sources != "charades_ego"
    summary = []
    for subset, pick in subsets.items():
        if not pick.any():
            continue
        ece, _ = calibration_error(confidence[pick], (guess[pick] == truth[pick]).astype(float))
        summary.append((subset, int(pick.sum()), round(float(np.mean(guess[pick] == truth[pick])), 4),
                        round(float(f1_score(truth[pick], guess[pick], labels=range(len(keys)), average="macro",
                                             zero_division=0)), 4), round(ece, 4)))
    write_csv("recognition_summary.csv", ["clips", "windows", "top1_accuracy", "macro_f1", "ece"], summary)

    precision, recall, f1, support = precision_recall_fscore_support(truth, guess, labels=range(len(keys)), zero_division=0)
    write_csv("recognition_per_chore.csv", ["chore", "precision", "recall", "f1", "windows"],
              [(k, round(float(precision[i]), 4), round(float(recall[i]), 4), round(float(f1[i]), 4), int(support[i]))
               for i, k in enumerate(keys)])
    matrix = confusion_matrix(truth, guess, labels=range(len(keys)))
    write_csv("confusion_matrix.csv", ["true \\ predicted", *keys], [(k, *row) for k, row in zip(keys, matrix)])
    _, bins = calibration_error(confidence, (guess == truth).astype(float))
    write_csv("calibration_bins.csv", ["confidence_from", "confidence_to", "windows", "mean_confidence", "accuracy"], bins)
    return summary


DETECTION = ["class", "also_counts", "phone_finds", "phone_mistakes", "phone_margin", "top_guess_precision",
             "top_guess_recall", "top_guess_f1", "windows", "homes"]


def detection(truth, windows, homes, keys, classes, config):
    """What the phone makes of each window, chore by chore: {chore: {column of
    DETECTION: value}}. windows: them all as if one session's signals
    (pipeline.session_arrays)."""
    out = {}
    for key, learned_from in classes.items():
        t = p.thresholds_for(config, key, None)
        target = p.counted(keys, classes, key, t["also_counts"])
        mine, elsewhere = truth == target[0], ~np.isin(truth, target)
        says = p.counting(windows, target, t)
        weights = p.even_odds(truth, target, len(keys) - 1)
        half = float(weights[mine].sum())
        finds = float(weights[mine & says].sum()) / half if half else 0.0
        mistakes = float(weights[elsewhere & says].sum()) / (1 - half) if half < 1 else 0.0

        top = p.leading(windows[1], target)
        right, wrong = int((top & mine).sum()), int((top & elsewhere).sum())
        precision = right / (right + wrong) if right + wrong else 0.0
        recall = right / int(mine.sum()) if mine.any() else 0.0
        row = (learned_from, " ".join(t["also_counts"]), finds, mistakes, finds - mistakes, precision, recall,
               2 * precision * recall / (precision + recall) if right else 0.0, int(mine.sum()), len(set(homes[mine])))
        out[key] = {name: round(value, 4) if isinstance(value, float) else value for name, value in zip(DETECTION, row)}
    write_csv("detection_per_chore.csv", ["chore", *DETECTION], [(key, *row.values()) for key, row in out.items()])
    return out


def scene_accuracy(truth, guess, scenes):
    """The scene head on the windows whose clip has a room (truth >= 0)."""
    known = truth >= 0
    rows = []
    for i, room in enumerate(scenes):
        pick = truth == i
        if pick.any():
            rows.append((room, int(pick.sum()), int((guess[pick] == i).sum()),
                         round(float(np.mean(guess[pick] == i)), 4)))
    if known.any():
        rows.append(("all", int(known.sum()), int((guess[known] == truth[known]).sum()),
                     round(float(np.mean(guess[known] == truth[known])), 4)))
        if "kitchen" in scenes:
            k = scenes.index("kitchen")
            same = (guess[known] == k) == (truth[known] == k)
            rows.append(("kitchen_or_not", int(known.sum()), int(same.sum()), round(float(np.mean(same)), 4)))
    write_csv("scene_accuracy.csv", ["room", "windows", "guessed_right", "accuracy"], rows)
    return rows


def done_timing(test, parts, temporal, keys, classes, chores, config, within):
    own = [c for c in test if c["domain"] == "own"]
    clips, note = (own, "own clips") if own else (test, "public clips: no own clips in the test split yet")

    def arrays(group):
        return [p.session_arrays(p.session_signals([parts[c["clip"]] for c in s if c["clip"] in parts], temporal))
                for s in group]

    rows, made = [], {}
    for key, learned_from in classes.items():
        t = p.thresholds_for(config, key, chores[key].get("min_active_seconds"))
        target = p.counted(keys, classes, key, t["also_counts"])
        work = [s for s in arrays(p.sessions(clips, learned_from, t["min_seconds"] + within + 30)) if len(s[0])]
        each = p.sessions_of_each(clips, keys, t["min_seconds"], arrays, made)
        idle = each["other"]
        others = [k for i, k in enumerate(keys[:-1]) if i not in target]

        done = lambda session: p.done_at(session, target, t)
        # What the parent is told of a session with Done: it looked more like another chore.
        noted = lambda session, at: p.looked_like(session, target, t, at) not in (*target, len(keys) - 1)
        percent = lambda count, total: round(100 * count / total, 1) if total else ""
        false = sum(done(s) is not None for s in idle)
        elsewhere = [[(s, done(s)) for s in each[k]] for k in others]
        reached = [[at is not None for _, at in group] for group in elsewhere]
        wrong = [(s, at) for group in elsewhere for s, at in group if at is not None]
        worst = p.look_alike(reached)
        alike = reached[worst[0]] if worst else []
        times = [done(s) for s in work]
        missed = sum(1 for x in times if x is None or x > t["min_seconds"] + within)
        finished = [(s, x) for s, x in zip(work, times) if x is not None]
        rows.append((key, learned_from, " ".join(t["also_counts"]), t["min_probability"], t["min_activity"],
                     t["min_seconds"], t["chore_must_lead"], len(idle), percent(false, len(idle)),
                     sum(map(len, reached)), percent(len(wrong), sum(map(len, reached))),
                     others[worst[0]] if any(alike) else "", len(alike), percent(sum(alike), len(alike)),
                     len(work), percent(missed, len(work)),
                     round(float(np.median([x for _, x in finished])), 1) if finished else "",
                     percent(sum(noted(s, at) for s, at in wrong), len(wrong)),
                     percent(sum(noted(s, at) for s, at in finished), len(finished))))
    write_csv("done_timing.csv", ["chore", "class", "also_counts", "min_probability", "min_activity", "min_seconds",
                                  "chore_must_lead", "idle_sessions", "idle_false_trigger_pct",
                                  "other_chore_sessions", "other_chore_trigger_pct",
                                  "look_alike", "look_alike_sessions", "look_alike_trigger_pct",
                                  "work_sessions", "work_miss_pct", "median_seconds_to_done",
                                  "other_chore_noted_pct", "work_noted_pct"], rows)
    return note


def apply_watch_rule(least, version, detected, config):
    """Hands every chore whose margin on the test homes is under `least`
    (detected: from detection) to parents, and takes back those that reached
    it. The config's version changes, so phones take it up."""
    entries, off = dict(config.get("chores") or {}), []
    for key, row in detected.items():
        entry = {k: v for k, v in (entries.get(key) or {}).items() if k not in ("watched", "_why_not_watched")}
        if row["phone_margin"] < least:
            off.append(key)
            on = f" (watching it as {row['class']})" if row["class"] != key else ""
            entry["watched"] = False
            entry["_why_not_watched"] = (
                f"In the test homes the phone{on} finds {row['phone_finds']:.0%} of this chore's moments and takes "
                f"{row['phone_mistakes']:.0%} of all others for it, a margin of {row['phone_margin']:.2f}, under {least:.2f} "
                f"({row['windows']} windows from {row['homes']} homes; ml/artifacts/chapter4/detection_per_chore.csv). "
                f"A parent checks it until more clips lift it.")
        if entry:
            entries[key] = entry
        else:
            entries.pop(key, None)
    config["chores"] = entries
    config["version"] = f"{version}-watched"
    p.write_json(p.MODEL_CONFIG, config)
    return off


def parent_agreement(path, config):
    with open(path, encoding="utf-8", newline="") as f:
        sample = f.read(2048)
        f.seek(0)
        rows = list(csv.DictReader(f, dialect=csv.Sniffer().sniff(sample, delimiters="\t,")))
    bands = config["evidence_bands"]

    def number(value):
        return None if value in (None, "", "NULL", "null") else float(value)

    def level(row):
        """NotificationController::priorityOf, for a quest session."""
        if row["verification_mode"] == "manual":
            return "manual_check"
        if row.get("routing") == "auto_approved":
            return "approved_automatically"
        probability, seconds, scene = number(row["model_confidence"]), number(row["active_seconds"]), number(row["scene_change"])
        weak = ((probability or 0.0) < bands["probability"] or (seconds or 0) < bands["active_seconds"]
                or (scene is not None and scene < bands["scene_change"]))
        return "check_carefully" if weak else "looks_genuine"

    decided = [r for r in rows if r["status"] in ("approved", "rejected")]
    out = []
    for name in ("looks_genuine", "check_carefully", "manual_check", "approved_automatically"):
        these = [r for r in decided if level(r) == name]
        approved = sum(r["status"] == "approved" for r in these)
        out.append((name, len(these), approved, len(these) - approved,
                    round(100 * approved / len(these), 1) if these else ""))
    # Every motion-checked session had Done available: it could not be sent
    # without. A grown-up turning one down is the new false approval.
    motion = [r for r in decided if r["verification_mode"] == "lstm"]
    turned_down = sum(r["status"] == "rejected" for r in motion)
    out.append(("done_available_but_turned_down", len(motion), len(motion) - turned_down, turned_down,
                round(100 * turned_down / len(motion), 1) if motion else ""))
    write_csv("parent_agreement.csv", ["evidence_level", "decided_sessions", "approved", "turned_down", "approved_pct"], out)
    return len(decided)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--within", type=float, default=60.0)
    parser.add_argument("--watch-rule", type=float,
                        help="the least phone_margin a chore needs in the test homes for the phone to watch it")
    parser.add_argument("--submissions", help="the server export described above (tab- or comma-separated)")
    parser.add_argument("--models", default=str(p.ARTIFACTS), help="folder with the two .tflite files and model_card.json")
    args = parser.parse_args()

    from pathlib import Path

    folder = Path(args.models)
    for file in ("backbone.tflite", "temporal.tflite", "model_card.json"):
        if not (folder / file).exists():
            p.fail(f"{folder / file} is missing; run 08_convert.py first")
    with open(folder / "model_card.json", encoding="utf-8") as f:
        card = json.load(f)
    manifest, config = p.load_manifest(), p.load_config()
    keys, classes, chores = p.class_keys(manifest), p.class_of(manifest), p.chore_by_key(manifest)
    if card["classes"] != keys:
        p.fail("the model's classes differ from the manifest's; convert again (08) after changing the manifest")
    backbone = p.Lite((folder / "backbone.tflite").read_bytes())
    lite_temporal = p.Lite((folder / "temporal.tflite").read_bytes())
    lo, hi = card["outputs"]["chore"]
    activity_at = card["outputs"]["activity"]
    scenes = card["scenes"]
    scene_lo, scene_hi = card["outputs"].get("scene", [activity_at + 1, activity_at + 1 + len(scenes)])

    def temporal(windows):
        out = lite_temporal(windows)
        return out[:, lo:hi], out[:, activity_at]

    p.need_ffmpeg()
    test = p.clips_in("test")
    parts, truth, probabilities, activity, movement = {}, [], [], [], []
    domains, sources, homes, rooms, room_guess = [], [], [], [], []
    earlier = p.earlier_clips(test)
    for clip in test:
        frames = p.clip_frames(clip, card["input_size"])
        if not len(frames):
            continue
        parts[clip["clip"]] = (backbone(frames), p.energies(frames))
        # The clips before it of the same chore in the same home as history,
        # as in training (pipeline.with_history).
        (embeddings, energy), history = p.with_history(
            parts[clip["clip"]], [parts[e["clip"]] for e in earlier[clip["clip"]] if e["clip"] in parts])
        ends = p.labelled_ends(len(embeddings), history)
        windows = np.stack([p.window_at(embeddings, energy, e) for e in ends])
        out = lite_temporal(windows)
        probabilities.append(out[:, lo:hi])
        activity.append(out[:, activity_at])
        movement.append(windows[:, :, -1].mean(axis=1))
        truth += [keys.index(clip["label"])] * len(ends)
        domains += [clip["domain"]] * len(ends)
        sources += [clip["source"]] * len(ends)
        homes += [clip["household"]] * len(ends)
        room = p.clip_scene(clip, manifest)
        rooms += [scenes.index(room) if room in scenes else -1] * len(ends)
        room_guess.append(out[:, scene_lo:scene_hi].argmax(axis=1))
    if not probabilities:
        p.fail("no test clips could be read")

    truth, probabilities = np.array(truth), np.concatenate(probabilities)
    summary = recognition(truth, probabilities, keys, np.array(domains), np.array(sources))
    windows = np.arange(len(truth)), probabilities, np.concatenate(activity), np.concatenate(movement)
    detected = detection(truth, windows, np.array(homes), keys, classes, config)
    rooms_table = scene_accuracy(np.array(rooms), np.concatenate(room_guess), scenes)
    note = done_timing(test, parts, temporal, keys, classes, chores, config, args.within)
    print(f"Model {card['version']} on {len(parts)} held-out clips.")
    for subset, windows, accuracy, macro, ece in summary:
        print(f"  {subset:20} {windows:6} windows  top-1 {accuracy:.4f}  macro-F1 {macro:.4f}  ECE {ece:.4f}")
    for room, windows, right, accuracy in rooms_table:
        if room in ("all", "kitchen_or_not"):
            print(f"  scene head, {room:14} {windows:6} windows  accuracy {accuracy:.4f}")
    print(f"  Done timing from {note}.")
    if args.watch_rule is not None:
        off = apply_watch_rule(args.watch_rule, card["version"], detected, config)
        print(f"  {len(classes) - len(off)} of {len(classes)} movement-checked chores reach {args.watch_rule:.2f}; "
              f"handed to parents: {', '.join(off) or 'none'}")
    if args.submissions:
        print(f"  Parent agreement over {parent_agreement(args.submissions, config)} decided sessions.")
    print(f"Wrote the tables to {p.CHAPTER4.relative_to(p.ML)}/.")


if __name__ == "__main__":
    main()
