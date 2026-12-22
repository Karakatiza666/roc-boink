#!/usr/bin/env python3
"""Compares what SwiftUI played (the traces of the replay app) with the oracle of tests/mobile/anim/vectors.py, with the rules of
docs/MOBILE_ANIMATION_DESIGN.md 10.1.

    python3 -I tests/ios/check.py DIR [--only CASE,...] [--md FILE]

DIR has a folder for each mode (full, reduced, system) with CASE.jsonl and CASE.plays.jsonl. Exit 1 when a rule is broken."""
import importlib.util
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
spec_ = importlib.util.spec_from_file_location("vectors", os.path.join(HERE, "../mobile/anim/vectors.py"))
V = importlib.util.module_from_spec(spec_)
spec_.loader.exec_module(V)
from cases import BAR, LOOP_A  # noqa: E402

FIELDS = ["opacity", "dx", "dy", "mx", "my", "sx", "sy", "rotate"]
DRAWN = [0, 1, 2, 5, 6, 7]
WINDOW = 50.0  # ms on each side of the stamp of a sample
EARLY, LATE = 17.0, 250.0  # ms, the `left` of an exit
EARLIEST, TWO_FRAMES = -17, 34  # ms, the start of a play after the call (section 0: the first frame after its batch, up to 2 frames)
EXACT, STAMP = 0.01, 4  # of the travel, as tests/android/anim.py; ms, a stamp is the time when SwiftUI asks the probe, not the time of its frame
AT_ONCE = 100.0  # ms, the `left` under reduced motion
STALL, BACK = 25.0, 100.0  # ms, a gap between frames that marks the next stamp as late; the most that its window reaches back


def fields_at(frames, p):
    """The fields of a progress, by the interpolation of vectors.py on decoded frames. Past an end, the end segment goes on."""
    i = 0
    while i + 2 < len(frames) and frames[i + 1][0] <= p:
        i += 1
    (ta, a), (tb, b) = frames[i], frames[i + 1]
    return [x + (y - x) * (p - ta) / (tb - ta) for x, y in zip(a, b)]


def curve(play):
    """f(ms after the delay), 0 to 1. The searches ask for the same times again and again."""
    f, known = plain_curve(play), {}

    def at(ms):
        ms = round(ms, 4)
        if ms not in known:
            known[ms] = f(ms)
        return known[ms]

    return at


def plain_curve(play):
    kind, *n = play["timing"]
    if kind == "spring":
        f = V.spring(*n)
        return lambda ms: f(ms / 1000) if ms > 0 else 0.0
    f, d = V.bezier(*n), play["duration"]
    return lambda ms: f(ms / d)


class Track:
    """One layer of one node. The one rule for a play that starts while another runs is the blend (docs/MOBILE_ANIMATION_DESIGN.md 6.1,
    what SwiftUI does): the play goes from the value that the older plays give at that time, which still moves, to its target."""

    def __init__(self, layer, plays, base):
        self.layer, self.plays, self.base = layer, plays, base
        last = base
        for p in plays:
            p["to"] = p["pose"] if layer == "pose" else ([0.0] if p["dir"] == "down" else [1.0])
            p["delta"] = [x - y for x, y in zip(p["to"], last)]
            p["f"] = p.get("f") or curve(p)
            last = p["to"]

    def state(self, t, lags=None):
        v = list(self.base)
        for k, p in enumerate(self.plays):
            e = p["f"](t - p["t"] - p["delay"] - (lags[k] if lags else 0))
            v = [x + (to - x) * e for x, to in zip(v, p["to"])]
        return v

    def fields(self, state):
        return state if self.layer == "pose" else fields_at(self.plays[0]["frames"], state[0])

    def travel(self):
        out = [0.0] * 8
        for p in self.plays:
            d = [abs(x) for x in p["delta"]] if self.layer == "pose" else [max(f[1][i] for f in p["frames"]) - min(f[1][i] for f in p["frames"]) for i in range(8)]
            out = [max(a, b) for a, b in zip(out, d)]
        return out

    def stalls(self, samples):
        """The frames after a gap while a play runs: stamp to the length of the gap. The main thread was busy, so the stamp is late and
        the value is of an earlier time. A delay also gives a gap: there nothing plays."""
        return {b[0]: b[0] - a[0] for a, b in zip(samples, samples[1:]) if b[0] - a[0] > STALL
                and any(p["t"] + p["delay"] + 20 <= a[0] and b[0] <= p["t"] + p["delay"] + p["duration"] for p in self.plays)}

    def excess(self, t, got, lags=None, back=0.0):
        """How far the fields `got` are outside the oracle's window, as a part of the limit (over 1: fails), the field, and the distance.
        The window reaches `back` ms more into the past."""
        step = WINDOW / 12
        want = [self.fields(self.state(t + k * step, lags)) for k in range(-12 - math.ceil(back / step), 13)]
        travel, worst = self.travel(), (0.0, "", 0.0)
        for i in DRAWN:
            lo, hi = min(w[i] for w in want), max(w[i] for w in want)
            over = max(lo - got[i], got[i] - hi, 0.0)
            limit = 0.02 if FIELDS[i] in ("opacity", "sx", "sy") else max(1.0, 0.02 * travel[i])
            worst = max(worst, (over / limit, FIELDS[i], over))
        return worst

    def fit(self, samples, latest=120):
        """The delay of each play that gives the smallest error over all frames, and that error as a part of the travel (report only)."""
        size = [max(abs(p["delta"][i]) for p in self.plays) for i in range(len(self.base))]

        def err(lags, part):
            return max((abs(a - b) / z for t, v in part for a, b, z in zip(self.state(t, lags), v, size) if z), default=0.0)

        # A play is fitted on the frames before the next one starts.
        lags = [0] * len(self.plays)
        for k, p in enumerate(self.plays):
            stop = self.plays[k + 1]["t"] if k + 1 < len(self.plays) else math.inf
            part = [x for x in samples if p["t"] <= x[0] < stop]
            lags[k] = min((err(lags[:k] + [x] + lags[k + 1:], part), x) for x in range(EARLIEST, latest + 1))[1]
        return err(lags, samples), lags


    def end(self):
        return max(p["t"] + p["delay"] + p["duration"] for p in self.plays)

    def groups(self):
        """A track for each run of plays that overlap."""
        out = []
        for p in self.plays:
            if not out or p["t"] > out[-1].end():
                out.append(Track(self.layer, [p], out[-1].plays[-1]["to"] if out else self.base))
            else:
                out[-1] = Track(self.layer, out[-1].plays + [p], out[-1].base)
        return out

    def exact(self, samples):
        """The largest distance from the exact curve, as a part of the travel, with each play from its own first frame. The window of
        50 ms cannot see a play that starts again in place of going on; this limit can. Two faults of the stamps are known (the main
        thread is busy, the clock of SwiftUI is not): after a gap of more than 25 ms the stamp of the first frame is late, so it is not
        judged; and at a gap, or at the start of the second play, the clock may move against the stamps by at most one frame. A play with
        no overlap may have one such move at any frame: it has no rule of overlap that the move could hide.
        Gives the distance, the number of gaps, and those moves in ms."""
        size = [max(abs(p["delta"][i]) for p in self.plays) for i in range(len(self.base))]
        if not any(size):  # a play to the value that the layer has: nothing may move
            return max(abs(a - b) for _, v in samples for a, b in zip(v, self.base)), 0, []
        gaps = [(b - d, b) for b, d in self.stalls(samples).items()]
        samples = [x for x in samples if x[0] not in [b for _, b in gaps]]
        lags = self.fit(samples)[1]

        def far(part, lags, move=0):
            return max((min(max(abs(a - b) / z for a, b, z in zip(self.state(t - move + j, lags), v, size) if z) for j in range(-STAMP, STAMP + 1, 2)) for t, v in part), default=0.0)

        def moved(cuts, best):
            """The distance when the clock moves at `cuts`: the first play is fitted before the first cut, the second play has any start."""
            edges, found = [-math.inf] + cuts + [math.inf], None
            parts = [[x for x in samples if a < x[0] <= b] for a, b in zip(edges, edges[1:])]
            first = self.fit(parts[0])[1][0] if parts[0] else lags[0]
            for k in range(EARLIEST - 17, TWO_FRAMES + 18, 3) if len(lags) > 1 else [0]:
                mine = [first, k] + lags[2:] if len(lags) > 1 else [first]
                worst, at, way = far(parts[0], mine), 0, []
                for part in parts[1:]:
                    if worst >= best:
                        break
                    x, _, at = min((far(part, mine, m), abs(m - at), m) for m in range(at - 17, at + 18, 2))
                    worst, way = max(worst, x), way + [at]
                if worst < best:
                    best, found = worst, way
            return best, found

        best, moves = far(samples, lags), []
        cuts = sorted({b for _, b in gaps} | {p["t"] for p in self.plays[1:2]})
        # A play with no overlap may have its move at any frame.
        tries = [cuts] if cuts else [[t] for t, _ in samples[1:-1]]
        for c in tries if best > EXACT else []:
            best, way = moved(c, best)
            moves = way or moves
        return best, len(gaps), moves


def rest(play, d):
    """The last ms after the delay at which the distance of a spring from its target is `d` or more."""
    return max([ms for ms in range(1, 10001) if abs(1 - play["f"](ms)) >= d] or [0])


class Result:
    def __init__(self, name):
        self.name, self.rows, self.bad, self.worst, self.fits = name, [], [], 0.0, []
        self.ends, self.lefts, self.starts, self.exact = [], [], 0.0, []

    def need(self, ok, why):
        if not ok:
            self.bad.append(why)


def check(path, name):
    r = Result(name)
    ev = [json.loads(line) for line in open(path, encoding="utf-8")]
    done = [e for e in ev if e["ev"] == "done"][-1]
    reduced = done["reduced"]
    mode = os.path.basename(os.path.dirname(path))
    r.need(reduced == (mode in ("reduced", "system")), f"reduced motion is {reduced} in the mode {mode}")
    r.need(done["failure"] is None, f"replay: {done['failure']}")
    r.need(not [e for e in ev if e["ev"] == "guard"], "guard lines")
    plays = sorted((e for e in ev if e["ev"] == "play"), key=lambda p: p["id"])
    eyes = any(e["ev"] == "pixels" for e in ev)
    ends = {e["id"]: e for e in ev if e["ev"] == "end"}
    gone = {}
    for e in ev:
        if e["ev"] == "gone":
            gone[(e["node"], e["gen"])] = e["t"]
    for p in plays:
        e = ends.get(p["id"])
        if not e and gone.get((p["node"], p["gen"]), p["t"] + 1e9) < p["t"] + p["delay"] + p["duration"] + LATE:
            continue  # the node went before the end of the play
        newer = [q for q in plays if q["id"] > p["id"] and (q["node"], q["gen"], q["layer"]) == (p["node"], p["gen"], p["layer"])]
        r.need(e is not None and e["by"] in (["completion", "overlap"] if newer else ["completion"]), f"play {p['id']}: no end by the completion of SwiftUI")
        if e and not newer:
            r.ends.append(e["t"] - p["t"] - p["delay"] - p["duration"])
    r.need(len({(p["node"], p["gen"]) for p in plays if p["layer"] == "enter"}) == len([p for p in plays if p["layer"] == "enter"]), "an enter starts two times for one node")

    frames = {}
    for e in ev:
        if e["ev"] == "frame":
            frames.setdefault((e["node"], e["gen"], e["layer"]), []).append((e["t"], e["v"] if e["layer"] == "pose" else [e["p"]]))
    tracks = {}
    for p in plays:
        tracks.setdefault((p["node"], p["gen"], p["layer"]), []).append(p)
    r.need(tracks or reduced or name in ("move", "loop"), "no play")
    for key, ps in tracks.items():
        got = frames.get(key, [])
        before = [v for t, v in got if t <= ps[0]["t"] + 1]
        base = before[-1] if before else ([0.0] if key[2] == "enter" else [1.0])
        if key[2] == "enter":
            r.need(before and before[0] == [0.0] and [0.0] == base, "the first frame of an enter is not its closed state")
        tr = Track(key[2], ps, base)
        first, end = ps[0]["t"], max(p["t"] + p["delay"] + p["duration"] for p in ps)
        moving = [g for g in got if first <= g[0] <= end]
        starts, late = None, tr.stalls(got)
        for p in ps:
            b = p["t"] + p["delay"]
            for part in (0.25, 0.5, 0.75, None):
                at = b + part * p["duration"] if part else b + p["duration"] + 100
                if part and gone.get(key[:2], at) < at:
                    continue
                back = 0.0
                if part:
                    if not got:
                        r.need(False, f"play {p['id']}: no frames")
                        continue
                    # A frame with a stamp on time is taken first. A late one is judged only when there is no other near `at`.
                    near = [s for s in got if s[0] not in late and abs(s[0] - at) <= WINDOW]
                    t, v = min(near or got, key=lambda s: abs(s[0] - at))
                    back = min(late.get(t, 0.0), BACK)
                    r.need(eyes or abs(t - at) <= WINDOW, f"play {p['id']}: no frame within {WINDOW:.0f} ms of {part:.0%}")
                else:
                    # The last frame holds, until the node goes.
                    t = min(at, gone.get(key[:2], at))
                    v = [x for s, x in got if s <= t][-1]
                over, field, by = tr.excess(t, tr.fields(v), back=back)
                if over > 1 and len(ps) > 1 and not eyes:
                    # Plays that overlap start after their calls with different delays, and one window cannot move both.
                    starts = starts or tr.fit(moving, TWO_FRAMES)[1]
                    r.starts = max(r.starts, over)
                    over, field, by = tr.excess(t, tr.fields(v), starts, back)
                r.rows.append((p["id"], key[2], p["dir"], part, t - b, tr.fields(v), tr.fields(tr.state(t)), over))
                if eyes:
                    continue  # a capture holds the main thread: only the pixels are judged
                r.worst = max(r.worst, over)
                r.need(over <= 1, f"play {p['id']} {key[2]} at {part or 'end'}: {field} is {by:.3f} outside the window (limit part {over:.2f})")
        if moving:
            blend, lags = tr.fit(moving)
            if not eyes:
                for group in tr.groups():
                    seen = [g for g in moving if group.plays[0]["t"] <= g[0] <= group.end()]
                    if not seen:
                        r.need(False, f"play {group.plays[0]['id']}: no frame in its time")
                        continue
                    x = group.exact(seen)
                    r.exact.append(x)
                    r.need(x[0] <= EXACT, f"node {key[0]} {key[2]}: {x[0]:.4f} of the travel from the exact curve")
            r.fits.append((blend, lags, len(moving) * 1000 / (end - first)))

    # The end of each exit.
    leaves = [(i, e) for i, e in enumerate(ev) if e["ev"] == "leave"]
    for n, (i, lv) in enumerate(leaves):
        later = [e for e in ev[i:] if e.get("block") == lv["block"] and e["ev"] in ("left", "revive", "leave")][1:]
        lefts = 0
        for e in later:
            if e["ev"] != "left":
                break
            lefts += 1
        revived = bool(later) and later[0]["ev"] == "revive"
        r.need(lefts == (0 if revived else 1), f"block {lv['block']}: {lefts} left")
        if revived or not later:
            continue
        t = later[0]["t"]
        own = [p for p in plays if p["turn"] == lv["turn"] and p["layer"] == "exit" and p["dir"] == "down"]
        if not own:
            r.lefts.append(("at once", t - lv["t"], 0.0, AT_ONCE))
            r.need(t - lv["t"] <= AT_ONCE, f"block {lv['block']}: left after {t - lv['t']:.0f} ms, at once is wanted")
            continue
        lo = max(p["t"] + p["delay"] + (rest(p, 0.01) if p["timing"][0] == "spring" else p["duration"] - EARLY) for p in own)
        hi = max(p["t"] + p["delay"] + (rest(p, 0.001) if p["timing"][0] == "spring" else p["duration"]) + LATE for p in own)
        r.lefts.append(("spring" if own[0]["timing"][0] == "spring" else "curve", t - lv["t"], lo - lv["t"], hi - lv["t"]))
        r.need(lo <= t <= hi, f"block {lv['block']}: left at {t - lv['t']:.0f} ms, the window is {lo - lv['t']:.0f} to {hi - lv['t']:.0f}")
    if reduced:
        for key, got in frames.items():
            if key not in tracks and key[2] != "pose":
                r.need(all(v[0] in (0.0, 1.0) for _, v in got), f"node {key[0]}: a value between the ends under reduced motion")

    golden = os.path.join(HERE, "../mobile/parity", name, "plays.jsonl")
    if os.path.exists(golden) and not reduced:
        with open(golden, "rb") as a, open(path[: -len(".jsonl")] + ".plays.jsonl", "rb") as b:
            r.need(a.read() == b.read(), "plays.jsonl is not the file of the recording")
    r.scale = readings(os.path.join(os.path.dirname(path), "../full/still.jsonl"))
    if name in SPECIAL:
        SPECIAL[name](r, ev, plays, reduced)
    r.pixels = [e for e in ev if e["ev"] == "pixels"]
    r.os = done["os"]
    return r


def overshoot(r, ev, plays, reduced):
    top = max((e["p"] for e in ev if e["ev"] == "frame" and e["layer"] == "enter"), default=0)
    r.need(1.14 <= top <= 1.19 or reduced, f"the spring passes its target to {top:.3f}, 1.163 is wanted")


def staggered(r, ev, plays, reduced):
    r.need([p["delay"] for p in plays] == ([] if reduced else [0, 120, 240] * 2), f"delays {[p['delay'] for p in plays]}")


def at_top(r, ev, plays, reduced):
    """The third item starts below and ends at the top; with no reduced motion it is seen on the way."""
    start = [e["t"] for e in ev if e["ev"] == "batch" and e["turn"] == 2]
    ys = [(e["t"] - start[0], e["blue"][2]) for e in ev if e["ev"] == "pixels" and e["blue"] and start]
    r.need(ys and ys[0][1] > ys[-1][1] + 100, f"the blue item does not go up: {ys[:1]} {ys[-1:]}")
    if ys and not reduced:
        a, b = [y for t, y in ys if t < 0][-1], ys[-1][1]
        mid = [(t, (a - y) / (a - b)) for t, y in ys if 200 <= t <= 800]
        r.need(len([e for e in ev if e["ev"] == "move"]) == 3, "three items start a move")
        r.need(len([m for m in mid if 0.1 < m[1] < 0.9]) >= 2, f"the move has no place between its ends: {mid}")
        r.moves = mid


def readings(path):
    """The case `still`: [opacity, what the pixel probe reads there]. A resting opacity of 0.5 reads 0.545, so the readings are a scale."""
    if not os.path.exists(path):
        return [[0.0, 0.0], [1.0, 1.0]]
    ev = [json.loads(line) for line in open(path, encoding="utf-8")]
    plays, out = [e for e in ev if e["ev"] == "play"], [[0.0, 0.0]]
    for p, stop in zip(plays, [p["t"] for p in plays[1:]] + [math.inf]):
        seen = sorted(e["red"][0] for e in ev if e["ev"] == "pixels" and e["red"] and p["t"] + p["duration"] + 150 < e["t"] and e["t"] + e["took"] < stop)
        out.append([p["pose"][0], seen[len(seen) // 2]])
    return out + [[1.0, 1.0]]


def still(r, ev, plays, reduced):
    scale = r.scale
    r.need(len(scale) == 8 and all(a[1] < b[1] for a, b in zip(scale, scale[1:-1])), f"the readings do not rise: {scale}")
    # Measured on 18.5 and 26.2: the reading is 1.09 times the opacity, and 1 from 0.92 on (wide color, read as sRGB).
    r.need(all(abs(got - min(1, 1.09 * o)) <= 0.02 for o, got in scale), f"the scale of the pixel probe is not the known one: {scale}")


def read_as(scale, o):
    """What the pixel probe reads for the opacity `o`."""
    for (a, x), (b, y) in zip(scale, scale[1:]):
        if o <= b:
            return x + (y - x) * (o - a) / (b - a)
    return o


def drawn(r, ev, color, at, layers, home, count):
    """The pixels of a text against the values of the probe: they show that the drawing modifiers get what the probe gets. The window
    is the time of the capture and two frames on each side. `home`: the place of the box with no offset. Limits: 0.05 for the opacity,
    3 units for x."""
    seen = 0
    for e in ev:
        if e["ev"] != "pixels" or not at[0] <= e["t"] <= at[1] or not e[color]:
            continue
        steps = [e["t"] - 34 + k * (e["took"] + 68) / 24 for k in range(25)]
        want = [[f(t) for f in layers] for t in steps]
        op, dx = [read_as(r.scale, math.prod(w[0] for w in ws)) for ws in want], [sum(w[1] for w in ws) for ws in want]
        got = (e[color][0], e[color][1] - home)
        seen += min(op) < 0.95 and max(op) > 0.05
        r.need(min(op) - 0.05 <= got[0] <= max(op) + 0.05, f"pixels: opacity {got[0]:.3f}, the probe has {min(op):.3f} to {max(op):.3f}")
        r.need(got[0] < 0.2 or min(dx) - 3 <= got[1] <= max(dx) + 3, f"pixels: x {got[1]:.0f}, the probe has {min(dx):.0f} to {max(dx):.0f}")
    r.need(seen >= count, f"pixels: {seen} captures of {color} in the play")


def probed(ev, play):
    """The fields of the layer of `play` at a time: linear between the frames of the probe, and the own state while the layer rests open."""
    rests = [(e["t"], e["on"]) for e in ev if e["ev"] == "rest" and (e["node"], e["gen"], e["layer"]) == (play["node"], play["gen"], play["layer"])]
    key = (play["node"], play["gen"], play["layer"])
    got = []
    for e in ev:
        if e["ev"] in ("frame", "play") and (e["node"], e["gen"], e["layer"]) == key:
            if e["ev"] == "frame":
                got.append((e["t"], e["v"] if play["layer"] == "pose" else fields_at(play["frames"], e["p"])))
            elif got:
                got.append((e["t"], got[-1][1]))  # the value held until this play

    def at(t):
        if rests and ([True] + [on for s, on in rests if s <= t])[-1]:
            return [1, 0, 0, 0, 0, 1, 1, 0]
        before, after = [g for g in got if g[0] <= t], [g for g in got if g[0] > t]
        if not before or not after:
            return (before or after)[-1 if before else 0][1]
        (a, x), (b, y) = before[-1], after[0]
        return [p + (q - p) * (t - a) / (b - a) for p, q in zip(x, y)]

    return at


def one_turn(r, ev, plays, reduced):
    """Three plays of one batch, each with its own timing, and a change of the layout that does not play."""
    here = [p for p in plays if p["turn"] == 2]
    start = min(p["t"] for p in here)
    before = [e for e in ev if e["ev"] == "pixels" and e["t"] < start and e["red"]][-1]["red"]
    drawn(r, ev, "red", (start, start + 850), [probed(ev, p) for p in here if p["layer"] != "enter"], before[1], 5)
    drawn(r, ev, "blue", (start, start + 600), [probed(ev, p) for p in here if p["layer"] == "enter"], before[1], 1)
    ys = {e["red"][2] for e in ev if e["ev"] == "pixels" and start + 20 < e["t"] < start + 800 and e["red"]}
    r.need(len(ys) == 1 and min(ys) > before[2] + 50, f"the place in the layout plays: {sorted(ys)}")


def own_rest(r, ev, plays, reduced):
    """The open frame has the opacity 0.5 and x 60, but a layer that rests open draws 1 and 0."""
    start, stop = plays[0]["t"], plays[-1]["t"] + 2600
    for color, node in zip(("red", "blue"), sorted({p["node"] for p in plays})):
        mine = {p["layer"]: p for p in plays if p["node"] == node}
        seen = [e for e in ev if e["ev"] == "pixels" and e[color]]
        home = seen[-1][color][1]
        drawn(r, ev, color, (start, stop), [probed(ev, p) for p in mine.values()], home, 8)
        for what, a, b in (("the enter", plays[0]["t"] + 1200, min(p["t"] for p in plays if p["dir"] == "down")), ("the revival", plays[-1]["t"] + 1200, stop)):
            rest = [e[color][0] for e in seen if a < e["t"] and e["t"] + e["took"] < b]
            r.need(rest and min(rest) > 0.95, f"{color}: the opacity after {what} is {rest}, 1 is wanted")


def slow(r, ev, plays, reduced):
    home = [e for e in ev if e["ev"] == "pixels" and e["red"]][-1]["red"][1]
    for p in plays:
        drawn(r, ev, "red", (p["t"], p["t"] + 2400), [probed(ev, p)], home, 5)


def progress(r, ev, plays, reduced):
    """The UIKit views at the end of each turn: a spinner that turns until its exit ends, then one bar with each value of cases.py, then none."""
    seen, now = {}, []
    turn = None
    for e in ev:
        if e["ev"] == "batch":
            seen[turn], turn = now, e["turn"]
        elif e["ev"] == "native":
            now = e["views"]
    seen[turn] = now
    want = [[], [["spin", 1]], None, []] + [[["bar", v]] for _, v in BAR] + [[]]
    for t, w in enumerate(want):
        got = seen.get(t, [])
        if w is None:
            continue
        same = [g[0] for g in got] == [x[0] for x in w] and all(abs(g[1] - x[1]) < 0.001 for g, x in zip(got, w))
        r.need(same, f"turn {t}: the views are {got}, {w} is wanted")


def looped(r, ev, plays, reduced):
    """`play:` (the case `loop` of cases.py) on its own clock: the play with an end alternates once and ends by itself after its passes;
    the forever one starts again at each pass and stops when its node goes. Under reduced motion neither plays."""
    loops = [e for e in ev if e["ev"] == "loop"]
    if reduced:
        r.need(not loops, f"{len(loops)} plays of play: under reduced motion")
        return
    r.need(len(loops) == 2, f"{len(loops)} plays of play:, 2 are wanted")
    if len(loops) != 2:
        return
    a, b = loops
    end = {e["id"]: e for e in ev if e["ev"] == "end"}.get(a["id"])
    want = LOOP_A[0] + LOOP_A[1]
    took = end["t"] - a["t"] if end else None
    r.need(end is not None and end["by"] == "completion" and want - EARLY <= took <= want + LATE, f"the play with an end ends {took} ms after its start, {want} is wanted")
    gone = min((e["t"] for e in ev if e["ev"] == "gone" and (e["node"], e["gen"]) == (b["node"], b["gen"])), default=math.inf)
    for loop, stop, name in ((a, a["t"] + want, "with an end"), (b, gone, "forever")):
        seen = [(e["t"], e["p"]) for e in ev if e["ev"] == "loopframe" and e["id"] == loop["id"] and e["p"] is not None]
        p = [x for _, x in seen]
        r.need(p and min(p) < 0.2 and max(p) > 0.8, f"the play {name}: its places do not go from 0 to 1: {min(p, default=None)} to {max(p, default=None)}")
        r.need(all(t <= stop + LATE for t, _ in seen), f"the play {name}: a frame after its end")
        # A new pass starts at 0 again; a pass back does not jump.
        jumps = sum(1 for x, y in zip(p, p[1:]) if x - y > 0.5)
        r.need(jumps == 0 if loop is a else jumps >= 3, f"the play {name}: {jumps} new passes")


SPECIAL = {"loop": looped, "progress": progress, "one_turn_drawn": one_turn, "slow": slow, "own_rest": own_rest, "still": still, "spring": overshoot, "stagger": staggered, "move": at_top}


def main():
    args = sys.argv[1:]
    only = args[args.index("--only") + 1].split(",") if "--only" in args else None
    out = ["| mode/case | samples | worst, part of the limit | exact curve, of the travel | error with no tolerance of the stamps | start after the call, ms | frames/s | play end after its time, ms | `left` after LEAVE, ms (window) | result |", "|---|---|---|---|---|---|---|---|---|---|"]
    bad = 0
    detail = []
    for mode in sorted(os.listdir(args[0])):
        folder = os.path.join(args[0], mode)
        if not os.path.isdir(folder):
            continue
        for f in sorted(os.listdir(folder)):
            name = f[: -len(".jsonl")]
            if not f.endswith(".jsonl") or f.endswith(".plays.jsonl") or (only and name not in only):
                continue
            try:
                r = check(os.path.join(folder, f), name)
            except (IndexError, KeyError, ValueError) as e:
                r = Result(name)
                r.bad = [f"the trace has no answer: {type(e).__name__} {e}"]
                r.pixels, r.os = [], "?"
            err = ", ".join(f"{e:.4f}" for e, _, _ in r.fits)
            lag = ", ".join(" ".join(map(str, x)) for _, x, _ in r.fits)
            fps = ", ".join(f"{x:.0f}" for _, _, x in r.fits)
            ends = f"{min(r.ends):.0f} to {max(r.ends):.0f}" if r.ends else ""
            lefts = ", ".join(f"{t:.0f} ({lo:.0f} to {hi:.0f})" for _, t, lo, hi in r.lefts)
            mark = f"; MARKED: {r.starts:.2f} with one start for both plays" if r.starts else ""
            exact = ", ".join(f"{x:.4f}" + (f" (frames left out: {n}, clock {m})" if n or m else "") for x, n, m in r.exact)
            out.append(f"| {mode}/{name} | {len(r.rows)} | {r.worst:.2f}{mark} | {exact} | {err} | {lag} | {fps} | {ends} | {lefts} | {'FAIL' if r.bad else 'pass'} |")
            bad += bool(r.bad)
            for b in r.bad:
                detail.append(f"FAIL {mode}/{name}: {b}")
    if len(out) == 2:
        detail.append("FAIL: no trace")
        bad = 1
    print("\n".join(out + [""] + detail))
    if "--md" in args:
        with open(args[args.index("--md") + 1], "w", encoding="utf-8") as h:
            h.write("\n".join(out + [""] + detail) + "\n")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
