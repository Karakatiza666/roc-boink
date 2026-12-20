#!/usr/bin/env python3
"""The Android player on a device against the oracle (docs/MOBILE_ANIMATION_DESIGN.md 10.1): rows AN6 and AN8.

  anim.py SERIAL APK [ITEM...]   (device.py runs the same items as the groups anim-play, anim-system and anim-moves)

APK is the debug APK of tests/android/anim_tpl (scripts/android-device.sh builds it as anim.apk). ITEM: one of ITEMS
(default: all). Each item prints PASS or FAIL with its numbers; the exit code is 1 when one failed. The duration scale
and the rotation are put back at the end, and the app is uninstalled.

A case is a script for the probe `play` (Probe.kt): the app clicks its own buttons at exact times and gives a trace of
each turn, each line of the play log and the six numbers that each node drew in each frame. `Oracle` gives the numbers
of the same plays from tests/mobile/anim/vectors.py: a Bezier by bisection and a spring by its two roots, with no code
of the app. Every drawn frame must be in the limits of 10.1, not only the frames at 25 %, 50 % and 75 %, and near the exact
curve (EXACT). A move (FLIP) has the same limit for the offset that each drawing of the window had: the first one after the
batch must have the item at its old place (risk R1). The item `pixels` looks at the screen itself for that.

To add a case: a node with an `id` and a button in the app, and an item here that calls `case` with the plays.
"""
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, path))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


# device.py that runs this file registers itself as `device`: one module, one `Fail`.
device = sys.modules.get("device") or load("device", "device.py")
vectors = load("vectors", "../mobile/anim/vectors.py")
Fail = device.Fail

SCALE = "animator_duration_scale"
NUMBERS = ["opacity", "dx", "dy", "sx", "sy", "rotate"]
OWN = [1, 0, 0, 1, 1, 0]
LINEAR = ["linear"]
OUT_CUBIC = ["bezier", 0.33, 1, 0.68, 1]
SPRING = ["spring", 1, 100, 10]
# The window around a frame's time stamp, and the limit of each number (10.1).
WINDOW = 50
# `left` after the expected end of an exit: at most 17 ms early, 250 ms late.
EARLY, LATE = 17, 250
# More than 10.1 asks: with each play from its own first frame there is no window, and a number may be off by this part of
# its travel. The window of 50 ms alone takes a play that restarts for one that blends (0.06 of the travel in case 6).
EXACT = 0.01


def six(v):
    """The eight fields of a frame as the six drawn numbers."""
    return [v[0], v[1], v[2], v[5], v[6], v[7]]


class Play:
    """A play that the test expects: its layer, the click that starts it, its timing, its frames (enter, exit) or its pose."""

    def __init__(self, layer, step, easing=OUT_CUBIC, duration=400, delay=0, frames=None, up=True, pose=None, covered=False):
        self.layer, self.step, self.easing, self.delay, self.frames, self.up, self.pose = layer, step, easing, delay, frames, up, pose
        # A newer play ended before this one: nothing shows of it any more, so no frame is drawn for the rest of it.
        self.covered = covered
        self.duration = vectors.settle(vectors.spring(*easing[1:])) if easing[0] == "spring" else duration


class Oracle:
    """The six numbers of a node at a time, from its plays, each with its begin in ms."""

    def __init__(self, plays, begins, scale=1):
        self.plays = [(p, b, vectors.progress(p.easing)) for p, b in zip(plays, begins)]
        self.scale = scale
        self.end = max(b + (p.delay + p.duration) * scale for p, b in zip(plays, begins))
        self.memo = {}

    def part(self, p, begin, f, ms):
        t = (ms - begin) / self.scale - p.delay
        return 0 if t <= 0 else 1 if t >= p.duration else f(t, p.duration)

    def at(self, ms):
        if ms in self.memo:
            return self.memo[ms]
        out = list(OWN)
        for layer in ("enter", "exit"):
            ps = [x for x in self.plays if x[0].layer == layer and ms >= x[1]]
            if not ps:
                continue
            # From the oldest play to the newest: v = v + (target - v) * progress.
            pos = 0 if layer == "enter" else 1
            for p, b, f in ps:
                pos += ((1 if p.up else 0) - pos) * self.part(p, b, f, ms)
            # At rest and open the layer is the own state: when the newest play is done, what runs below does not show.
            if ps[-1][0].up and self.part(*ps[-1], ms) == 1:
                continue
            v = six(vectors.at_pos(ps[-1][0].frames, pos))
            out = [out[0] * v[0], out[1] + v[1], out[2] + v[2], out[3] * v[3], out[4] * v[4], out[5] + v[5]]
        pose, old = list(OWN), list(OWN)
        for p, b, f in self.plays:
            if p.layer == "pose" and ms >= b:
                new = six(vectors.state(p.pose))
                # Only the fields that this play changes are its own: the others go on with the plays below.
                pose = [x + (n - x) * self.part(p, b, f, ms) if n != o else x for x, n, o in zip(pose, new, old)]
                old = new
        out = [out[0] * pose[0], out[1] + pose[1], out[2] + pose[2], out[3] * pose[3], out[4] * pose[4], out[5] + pose[5]]
        self.memo[ms] = out
        return out


class NoFrame(Fail):
    """The device drew no frame near a time that must have one."""


class Trace:
    def __init__(self, answer):
        self.rows = [[r[0] / 1000] + r[1:] for r in answer["trace"]]
        bad = [r for r in self.rows if r[1] == "error"]
        if bad:
            raise Fail(f"the script: {bad[0]}")
        steps = [i for i, r in enumerate(self.rows) if r[1] == "step"]
        # The turn of a click runs in the click: its batch is applied at the first `turn` after the step.
        self.turns = [next(k for k in range(i, len(self.rows)) if self.rows[k][1] == "turn") for i in steps]
        self.begins = [self.rows[k][0] for k in self.turns]
        self.plays = [(r[0], json.loads(r[2])) for r in self.rows if r[1] == "play"]
        self.lefts = [(at, p["left"]) for at, p in self.plays if "left" in p]

    def first(self, step):
        """The time of the first frame of the player after the batch of the click `step`: the time 0 of its plays."""
        return next(r[0] for r in self.rows[self.turns[step] :] if r[1] == "frame")

    def paints(self, node, since=0):
        """What each drawing of the window showed of a child of a column or a row, from the row `since` on: [ms, x, y, dx, dy] in px."""
        shown = [(r[0], next((i for i in r[2] if i[0] == node), None)) for r in self.rows[since:] if r[1] == "paint"]
        return [[at, *i[1:3], i[3] / 1000, i[4] / 1000] for at, i in shown if i]

    def draws(self, node):
        return [(r[0], [x / 1000 for x in r[3:]]) for r in self.rows if r[1] == "draw" and r[2] == node]


class Run:
    def __init__(self, d):
        self.d = d
        # An old answer in the app's files never has the number of this run.
        d.seq = int(time.time()) % 1000000 * 1000
        self.table = []
        self.rotator = device.Run("emulator", d.serial, "", [])
        self.rotator.d = d

    # ------------------------------------------------------------ helpers

    def script(self, text, cold=True, during=None, warm=True):
        """Runs a script in the app; `during` acts from outside while it runs."""
        if cold:
            self.d.launch(cold=True)
            time.sleep(1)
            if warm:
                self.warm()
        self.d.seq += 1
        seq = self.d.seq
        self.d.sh(f"am start -n {device.ACT} --es boink.probe play --ei boink.seq {seq} --es boink.script '{text}'")
        note = during() if during else None
        return Trace(self.answer(seq)), note

    def warm(self):
        """The first play of a process in a debug build stops for 100 to 200 ms (a release build: not more than one frame). Not a part of a case."""
        self.script("click Always; wait 500; click Always; wait 500", cold=False)

    def answer(self, seq):
        end = time.time() + 30
        while time.time() < end:
            try:
                m = json.loads(self.d.sh(f"run-as {device.PKG} cat files/probe.json", check=False))
            except ValueError:
                m = {}
            if m.get("seq") == seq:
                return m
            time.sleep(0.2)
        raise Fail(f"no answer of the probe {seq}")

    def compare(self, name, t, node, plays, scale=1):
        """Each frame that `node` drew against the oracle; gives the largest error when a play begins at its first frame."""
        draws = t.draws(node)
        if not draws:
            raise NoFrame(f"{node} drew nothing")
        begins = [t.begins[p.step] for p in plays]
        wide = Oracle(plays, begins, scale)
        lo, hi = round(begins[0]), int(wide.end) + 1
        travel = [max(wide.at(ms)[k] for ms in range(lo, hi)) - min(wide.at(ms)[k] for ms in range(lo, hi)) for k in range(6)]
        limit = [max(1.0, 0.02 * travel[k]) if NUMBERS[k] in ("dx", "dy", "rotate") else 0.02 for k in range(6)]
        for at, v in draws:
            near = [wide.at(round(ms)) for ms in range(int(at) - WINDOW, int(at) + WINDOW + 1)]
            for k in range(6):
                a, b = min(x[k] for x in near) - limit[k], max(x[k] for x in near) + limit[k]
                if not a <= v[k] <= b:
                    raise Fail(f"{node} {NUMBERS[k]} is {v[k]} at {at - begins[0]:.0f} ms, not in {a:.3f} to {b:.3f}")
        # The frames at 25 %, 50 % and 75 % of each play: one must be near each.
        for p, b in zip(plays, begins):
            for q in (() if p.covered else (0.25, 0.5, 0.75)):
                ms = b + (p.delay + q * p.duration) * scale
                if not any(abs(at - ms) <= WINDOW for at, _ in draws):
                    raise NoFrame(f"{node}: no frame at {q:.0%} of the {p.layer} play")
        last = draws[-1][1]
        want = wide.at(hi + 200)
        if any(abs(last[k] - want[k]) > 0.002 for k in range(6)):
            raise Fail(f"{node} ends at {last}, not {want}")
        # How exact the curve is: each play from its own first frame, no window.
        firsts = [t.first(p.step) for p in plays]
        exact = Oracle(plays, firsts, scale)
        err = 0
        for at, v in draws:
            err = max([err] + [abs(v[k] - exact.at(at)[k]) / max(travel[k], 1e-9) for k in range(6) if travel[k] > 0])
        if err > EXACT:
            raise Fail(f"{node} is {err:.4f} of the travel off the curve, the limit is {EXACT}")
        lag = max(f - b for f, b in zip(firsts, begins))
        self.table.append((name, len(draws), err, lag))
        return f"{len(draws)} frames in the limits, first frame {lag:.0f} ms after the batch, largest error {err:.4f} of the travel"

    def moves(self, name, t, node, steps, easing=OUT_CUBIC, duration=400, delay=0, scale=1):
        """Each drawing of the item `node` against the oracle: the click of each of `steps` moves it, and the moves blend.
        `duration` is one number, or one for each step."""
        f = vectors.progress(easing)
        durations = duration if isinstance(duration, list) else [duration] * len(steps)
        parts = []
        for s in steps:
            before, after = [p for p in t.paints(node) if p[0] < t.first(s)], t.paints(node, t.turns[s])
            if not before or not after:
                raise NoFrame(f"{node} is not drawn around the click {s}")
            delta = [before[-1][k] - after[0][k] for k in (1, 2)]
            if delta == [0, 0]:
                raise Fail(f"{node} has no new place after the click {s}")
            parts.append((t.first(s), delta))
        travel = max(abs(x) for _, d in parts for x in d)
        paints = t.paints(node, t.turns[steps[0]])
        # On the screen, from the oldest play to the newest: v = v + (place - v) * progress. The place after each click is the sum of what the clicks moved it.
        places = [[0, 0]]
        for _, d in parts:
            places.append([places[-1][k] - d[k] for k in (0, 1)])
        err = 0
        for at, _, _, *drawn in paints:
            for k in (0, 1):
                v, here = 0, 0
                for (begin, _), place, dur in zip(parts, places[1:], durations):
                    ms = (at - begin) / scale - delay
                    if at >= begin:
                        v += (place[k] - v) * (0 if ms <= 0 else 1 if ms >= dur else f(ms, dur))
                        here = place[k]
                want = v - here
                err = max(err, abs(drawn[k] - want) / travel)
                if err > EXACT:
                    raise Fail(f"{node} is {drawn[k]} px from its place at {at - parts[0][0]:.0f} ms on the axis {'xy'[k]}, not {want:.1f}")
        for q in (0.25, 0.5, 0.75):
            if not any(abs(at - parts[-1][0] - (delay + q * durations[-1]) * scale) <= WINDOW for at, *_ in paints):
                raise NoFrame(f"{node}: no frame at {q:.0%} of the move")
        if paints[-1][3:] != [0, 0]:
            raise Fail(f"{node} ends {paints[-1][3:]} px from its place")
        self.table.append((name, len(paints), err, parts[0][0] - t.begins[steps[0]]))
        return f"{node}: {len(paints)} frames, the first at the old place, largest error {err:.4f} of {travel} px"

    @staticmethod
    def rest(t, nodes, since=0):
        """No drawing from the row `since` on has one of the items away from its place."""
        for n in nodes:
            paints = t.paints(n, since)
            if not paints:
                raise NoFrame(f"{n} is not drawn")
            for p in paints:
                if p[3:] != [0, 0]:
                    raise Fail(f"{n} is {p[3:]} px from its place at {p[0]:.0f} ms")

    @staticmethod
    def left_after(t, step, ms, early=EARLY, late=LATE):
        """One `left`, in the window around `ms` after the click `step`."""
        if len(t.lefts) != 1:
            raise Fail(f"{len(t.lefts)} left, not 1")
        got = t.lefts[0][0] - t.begins[step]
        if not ms - early <= got <= ms + late:
            raise Fail(f"left {got:.0f} ms after the LEAVE, not in {ms - early:.0f} to {ms + late:.0f}")
        return f"one left, {got:.0f} ms after the LEAVE ({ms:.0f} expected)"

    # ------------------------------------------------------------ the seven cases

    FLY = [(0, {"opacity": 0, "dx": 100})]

    def t_curve(self):
        """1: an OutCubic enter."""
        t, _ = self.script("click Curve; wait 600")
        return self.compare("1 curve", t, "curve", [Play("enter", 0, frames=[(0, {"opacity": 0, "dx": 100, "dy": -50})])])

    def t_frames(self):
        """2: three frames, linear."""
        t, _ = self.script("click Frames; wait 600")
        return self.compare("2 three frames", t, "frames", [Play("enter", 0, LINEAR, frames=[(0, {"opacity": 0, "rotate": 90}), (0.5, {"dy": -20, "sx": 1.5, "sy": 1.5}), (1, {})])])

    def t_spring(self):
        """3: a spring enter, with its overshoot."""
        t, _ = self.script("click Spring; wait 1800")
        over = min(v[1] for _, v in t.draws("spring"))
        if over > -10:
            raise Fail(f"no overshoot: the smallest dx is {over}")
        return self.compare("3 spring", t, "spring", [Play("enter", 0, SPRING, frames=[(0, {"dx": 100, "sx": 0.5, "sy": 0.5})])]) + f", overshoot {over:.1f} dp of 100"

    HALF = [(0, {"opacity": 0, "sx": 0.5, "sy": 0.5})]

    def t_exit(self):
        """4: an exit at 50 % of an enter."""
        t, _ = self.script("click Both; wait 200; click Both; wait 900")
        note = self.compare("4 exit in enter", t, "both", [Play("enter", 0, frames=self.FLY), Play("exit", 1, frames=self.HALF, up=False)])
        return note + "; " + self.left_after(t, 1, 400)

    def t_revive(self):
        """5: a revival at 50 % of an exit: no left."""
        t, _ = self.script("click Both; wait 700; click Both; wait 200; click Both; wait 900")
        note = self.compare("5 revival", t, "both", [Play("enter", 0, frames=self.FLY), Play("exit", 1, frames=self.HALF, up=False), Play("exit", 2, frames=self.HALF)])
        if t.lefts:
            raise Fail(f"a revived block has a left: {t.lefts}")
        return note + "; no left"

    def t_pose(self):
        """6: a second pose at 50 % of the first."""
        t, _ = self.script("click Pose; wait 200; click Pose; wait 700")
        return self.compare("6 pose", t, "pose", [Play("pose", 0, pose={"dx": 100, "opacity": 0.5}), Play("pose", 1, pose={})])

    def t_blendshort(self):
        """A short pose ends under a long one: the value is its target from the end on, with no jump, and the long play goes on below."""
        t, _ = self.script("click Tune; wait 300; click Tune; wait 1900")
        return self.compare("short over long", t, "blend", [Play("pose", 0, duration=1600, pose={"dx": 100}, covered=True), Play("pose", 1, duration=150, pose={"dx": 40})])

    def t_blendmask(self):
        """A pose that changes the opacity only does not touch dx: the long play of dx goes on at its own pace."""
        t, _ = self.script("click Tune; wait 400; click Mask; wait 1900")
        return self.compare("mask", t, "blend", [Play("pose", 0, duration=1600, pose={"dx": 100}), Play("pose", 1, pose={"dx": 100, "opacity": 0.2})])

    def set_scale(self, x):
        self.d.sh(f"settings put global {SCALE} {x}" if x is not None else f"settings delete global {SCALE}")

    def away(self, x):
        """A new duration scale while the app is in the background: it must read it when it comes back."""
        self.d.launch(cold=True)
        self.d.key("KEYCODE_HOME")
        time.sleep(1)
        self.set_scale(x)
        self.d.launch()
        self.warm()

    def t_reduced(self):
        """7: reduced motion (scale 0): no value between the ends, left in 100 ms; with `always`, case 1."""
        try:
            self.away(0)
            t, _ = self.script("click Both; wait 300; click Both; wait 300; click Always; wait 600", cold=False)
            between = [v for _, v in t.draws("both") if v != OWN and v[0] != 0]
            if between:
                raise Fail(f"a value between the ends: {between[0]}")
            note = self.left_after(t, 1, 0, 0, 100)
            note += "; always: " + self.compare("7 always, scale 0", t, "always", [Play("enter", 2, frames=self.FLY)])
            # A cold start reads it too.
            t, _ = self.script("click Curve; wait 300", warm=False)
            if any(v != OWN for _, v in t.draws("curve")):
                raise Fail("a cold start at scale 0 plays")
            return note
        finally:
            self.set_scale(self.scale)

    # ------------------------------------------------------------ more than the seven

    def t_scale(self):
        """The duration scale 0.5 halves the times, also of a delay and of a spring; the change comes while the app is open."""
        try:
            self.d.launch(cold=True)
            self.set_scale(0.5)
            time.sleep(1)
            self.warm()
            t, _ = self.script("click Curve; wait 400; click Late; wait 300; click Late; wait 1400", cold=False)
            note = self.compare("scale 0.5", t, "curve", [Play("enter", 0, frames=[(0, {"opacity": 0, "dx": 100, "dy": -50})])], 0.5)
            sink = Play("exit", 2, SPRING, delay=100, frames=[(0, {"opacity": 0, "dy": 40})], up=False)
            note += "; spring: " + self.compare("scale 0.5, spring", t, "late", [sink], 0.5)
            return note + "; " + self.left_after(t, 2, (100 + sink.duration) / 2)
        finally:
            self.set_scale(self.scale)

    def t_late(self):
        """A spring exit with a delay: left between the distance 0.01 and 0.001 of the spring, plus 250 ms."""
        t, _ = self.script("click Late; wait 300; click Late; wait 2500")
        sink = Play("exit", 1, SPRING, delay=100, frames=[(0, {"opacity": 0, "dy": 40})], up=False)
        note = self.compare("spring exit, delay", t, "late", [sink])
        f = vectors.spring(1, 100, 10)
        near = max(ms for ms in range(1, 5000) if abs(1 - f(ms / 1000)) >= 0.01)
        return note + "; " + self.left_after(t, 1, 100 + sink.duration, sink.duration - near)

    # ------------------------------------------------------------ moves (AN8)

    ITEMS4 = ["item1", "item2", "item3", "item4"]

    def t_flip(self):
        """A keyed each in a column, a row and a form: the items move from their old places; a second move at 50 % adds to the first."""
        t, _ = self.script("click Moves; wait 700; click Turn; wait 200; click Turn; wait 900; click Swap; wait 1300")
        notes = [self.moves("move in a move", t, "item4", [1, 2])]
        for n in self.ITEMS4:
            self.moves("move in a move", t, n, [1, 2])
            notes.append(self.moves("move, x axis, delay", t, n.replace("item", "side"), [1, 2], LINEAR, delay=100))
        notes.append(self.moves("move, form", t, "pair1", [3], LINEAR, 1000))
        order = sorted(self.ITEMS4, key=lambda n: t.paints(n)[-1][2])
        if order != ["item3", "item4", "item1", "item2"]:
            raise Fail(f"the order after two turns is {order}")
        return "; ".join([notes[0], notes[1], notes[-1]])

    def t_blendmove(self):
        """A short move ends over a long one (the base of the offsets changes at each layout): no jump, and the blend of the oracle.
        The duration scale falls to 1/8 between the two moves, and a play has the scale of its start."""
        def faster():
            time.sleep(1.5)
            self.set_scale(0.125)

        try:
            t, _ = self.script("click Moves; wait 700; click Turn; wait 1400; click Turn; wait 2200", during=faster)
        finally:
            self.set_scale(self.scale)
        notes = [self.moves("short move over a long one", t, n, [1, 2], LINEAR, [1600, 200]) for n in ("tide1", "tide4")]
        return "; ".join(notes)

    def t_flipenter(self):
        """An item that enters while the others move: one time 0, and the new item plays its enter at its own place."""
        t, _ = self.script("click Moves; wait 700; click Add; wait 700")
        notes = [self.compare("enter beside moves", t, "item9", [Play("enter", 1, frames=[(0, {"opacity": 0, "dx": 60})])])]
        self.rest(t, ["item9"])
        notes += [self.moves("move beside an enter", t, n, [1]) for n in self.ITEMS4]
        return "; ".join(notes[:2])

    @staticmethod
    def stays(t, node, since, until=None):
        """The node has one place and one size in each drawing from the click `since` (and the one before it) to the click `until`."""
        rows = t.rows[: t.turns[until]] if until else t.rows
        shown = [(r[0], i[1:3] + i[5:7]) for r in rows if r[1] == "paint" for i in r[2] if i[0] == node]
        old = [x for at, x in shown if at < t.first(since)][-1:]
        now = [x for at, x in shown if at >= t.first(since)]
        if not old or len(now) < 5:
            raise NoFrame(f"{node}: {len(now)} drawings after the click {since}")
        bad = [x for x in now if x != old[0]]
        if bad:
            raise Fail(f"{node} goes from {old[0]} to {bad[0]} (x, y, w, h)")

    def t_flipleave(self):
        """An item that leaves gives its room up at once: it plays its exit at its old place and the others move; REMOVE moves nothing."""
        t, _ = self.script("click Moves; wait 700; click Drop; wait 900")
        away = [(0, {"opacity": 0, "dx": 60})]
        notes = [self.compare("exit beside moves", t, "item2", [Play("exit", 1, frames=away, up=False)]), self.left_after(t, 1, 400)]
        self.stays(t, "item2", 1)
        self.rest(t, ["item1", "item2"])
        notes += [self.moves("move beside an exit", t, n, [1]) for n in ("item3", "item4")]
        ends = {tuple(p[1:3]) for p in t.paints("item3", t.turns[1])}
        if len(ends) != 1:
            raise Fail(f"item3 has the places {ends}: the end of the exit moved it")
        # It comes back at 50 %: its exit turns, and the others move back.
        t, _ = self.script("click Moves; wait 700; click Drop; wait 200; click All; wait 900")
        self.compare("revival beside moves", t, "item2", [Play("exit", 1, frames=away, up=False), Play("exit", 2, frames=away)])
        self.stays(t, "item2", 1)
        self.rest(t, ["item1", "item2"])
        notes.append("back: " + self.moves("move beside a revival", t, "item3", [1, 2]))
        if t.lefts:
            raise Fail(f"a revived item has a left: {t.lefts}")
        return "; ".join(notes)

    def t_switch(self):
        """R2: a branch that leaves is out of the flow at its old place, and it and the nodes beside it keep their state."""
        self.d.launch(cold=True)
        self.warm()
        self.d.tap("Screens", settle=1)
        x, y = self.d.center(self.d.nodes("row 1")[0])
        self.d.sh(f"input swipe {x} {y + 60} {x} {y - 400} 600")
        self.d.tap(cls="android.widget.EditText", settle=1)
        self.d.sh("input text ab")
        time.sleep(0.5)

        def look(root):
            rows = [(n.get("text"), n.get("bounds")) for n in root.iter("node") if (n.get("text") or "").startswith("row ")]
            field = next(n for n in root.iter("node") if n.get("class") == "android.widget.EditText")
            return {n.get("text"): n.get("bounds") for n in root.iter("node") if "title" in (n.get("text") or "")}, rows, field

        def acts():
            time.sleep(1)
            self.d.sh("input text c")
            return look(self.d.ui()), self.d.ime_shown()

        titles, rows, field = look(self.d.ui())
        if not rows or rows[0][0] == "row 0":
            raise Fail(f"the list did not scroll: {rows[:1]}")
        t, ((titles2, rows2, field2), ime) = self.script("click Go; wait 4500; click Go; wait 7000", cold=False, during=acts)
        top = lambda b: int(b.split(",")[1].split("]")[0])
        if list(titles2) != ["second title"] or rows2:
            raise Fail(f"in the exit the accessibility data has {titles2} and {rows2[:2]}")
        if top(titles2["second title"]) != top(titles["first title"]):
            raise Fail(f"the new branch is at {titles2}, the old one was at {titles}")
        if not top(field2.get("bounds")) < top(field.get("bounds")):
            raise Fail("the old branch still has room")
        if field2.get("focused") != "true" or not ime or field2.get("text") != "abc":
            raise Fail(f"the field beside the branch: focused {field2.get('focused')}, keyboard {ime}, text {field2.get('text')!r}")
        # Out of the flow and back: each drawing has the old branch at its place, with its size.
        self.stays(t, "first", 0)
        self.stays(t, "wide", 0)
        wide, other = ([i for r in t.rows if r[1] == "paint" for i in r[2] if i[0] == n] for n in ("wide", "other"))
        if [other[-1][k] for k in (1, 2, 5)] != [wide[0][k] for k in (1, 2, 5)]:
            raise Fail(f"the new part that fills the row is {other[-1]}, the old one {wide[0]}")
        titles3, rows3, field3 = look(self.d.ui())
        if (titles3, rows3) != (titles, rows) or field3.get("bounds") != field.get("bounds"):
            raise Fail(f"after the revival: {titles3} {rows3[:1]} {field3.get('bounds')}, before {titles} {rows[:1]} {field.get('bounds')}")
        if field3.get("focused") != "true":
            raise Fail("the field lost the focus at the revival")
        return f"the new branch begins at the old one's place, the old one stays there; the list keeps its scroll ({rows[0][0]}), the field beside keeps focus, keyboard and text"

    def t_flipquiet(self):
        """A place that changes for another reason starts no move; a move that runs goes on."""
        t, _ = self.script("click Moves; wait 700; click Pose; wait 500; click Turn; wait 100; click Pose; wait 800")
        sides = [n.replace("item", "side") for n in self.ITEMS4]
        a, b = [[p for p in t.paints("side1") if p[0] < t.begins[k]][-1][1] for k in (1, 2)]
        if a == b:
            raise Fail("the place did not change: no proof")
        head = Trace.__new__(Trace)
        head.rows = t.rows[: t.turns[2]]
        self.rest(head, sides)
        return "a wider sibling starts no move; beside a move: " + self.moves("place change in a move", t, "side1", [2], LINEAR, delay=100)

    def t_flipreduced(self):
        """Reduced motion: an item is at its new place in the first frame; with `always` it moves at scale 1."""
        try:
            self.away(0)
            t, _ = self.script("click Moves; wait 700; click Turn; wait 900", cold=False)
            self.rest(t, self.ITEMS4)
            return "no offset; always: " + self.moves("move, always, scale 0", t, "side4", [1], LINEAR, delay=100)
        finally:
            self.set_scale(self.scale)

    def t_flipends(self):
        """The background and a rotation end the moves; after the rotation the next FLIP moves from the new places."""
        def home():
            time.sleep(1.6)
            self.d.sh("input keyevent KEYCODE_HOME")
        t, _ = self.script("click Many; wait 1000; click Shift; wait 4000", during=home)
        begin, last = t.first(1), [r[0] for r in t.rows if r[1] == "frame"][-1]
        if not 100 < last - begin < 2500:
            raise Fail(f"the last frame of the player is {last - begin:.0f} ms after the start of a move of 3000 ms")
        note = f"background: no frame after {last - begin:.0f} of 3000 ms"
        self.d.launch()
        time.sleep(1)
        t, _ = self.script("wait 300; click Pose; wait 300", cold=False)
        self.rest(t, ["many1"])
        try:
            t, _ = self.script("click Many; wait 1000; click Shift; wait 6000; click Shift; wait 3300", during=lambda: (time.sleep(1.8), self.rotator.rotate(1)))
        finally:
            self.rotator.restore_rotation()
        made = [i for i, r in enumerate(t.rows) if r[1] == "create"]
        if not made or not 0 < t.rows[made[0]][0] - t.first(1) < 2700:
            raise Fail("no new Activity in the middle of the move: no proof")
        rest = Trace.__new__(Trace)
        rest.rows = t.rows[made[0] : t.turns[2]]
        self.rest(rest, ["many1", "many9"])
        return note + f"; rotation {t.rows[made[0]][0] - t.first(1):.0f} ms after the start: no offset; then " + self.moves("move after a rotation", t, "many9", [2], duration=3000)

    def t_pixels(self):
        """R1 on the screen: a wide and a narrow button change places 10 times. The top of the wide one, in raw frames of the screen, never jumps."""
        w, h, x, dev = 108, 240, 40, "/data/local/tmp/boink-anim.raw"
        self.d.launch(cold=True)
        time.sleep(1)
        self.warm()
        rec = subprocess.Popen([device.ADB, "-s", self.d.serial, "shell", f"screenrecord --output-format=raw-frames --size {w}x{h} {dev} & echo $!; wait"], stdout=subprocess.PIPE, text=True)
        try:
            pid = rec.stdout.readline().strip()
            time.sleep(0.5)
            self.script("click Moves; wait 800" + "; click Swap; wait 1100" * 10, cold=False)
            self.d.sh(f"kill {pid}", check=False)
            rec.wait(20)
            with tempfile.TemporaryDirectory() as tmp:
                self.d.adb("pull", dev, tmp + "/raw", timeout=60)
                with open(tmp + "/raw", "rb") as f:
                    raw = f.read()
        finally:
            rec.kill()
            self.d.sh(f"rm -f {dev}", check=False)
        tops, size = [], w * h * 3
        for o in range(0, len(raw) - size + 1, size):
            # The lower half of the screen: there only the wide button is dark at x.
            dark = [y for y in range(h // 2 - 10, h) if sum(raw[o + (y * w + x) * 3 :][:3]) < 480]
            tops.append(dark[0] if dark else None)
        # From the last frame without the list: the buttons that were there before are not the two.
        tops = [y for y in tops if y is not None and y < h * 0.8]
        way, jump = max(tops) - min(tops), max(abs(a - b) for a, b in zip(tops, tops[1:]))
        if len(tops) < 300 or way < 15:
            raise NoFrame(f"{len(tops)} frames, {way} px: no proof")
        if jump > 4:
            raise Fail(f"the button jumps by {jump} of {way} px")
        return f"{len(tops)} frames of 10 moves of {way} px, the largest step is {jump} px"

    def t_rotation(self):
        """The screen turns in the middle of an exit: the play goes on, one left, and nothing plays again."""
        try:
            t, _ = self.script("click Curve; click Box; wait 600; click Box; wait 5500", during=lambda: (time.sleep(2), self.rotator.rotate(1)))
        finally:
            self.rotator.restore_rotation()
        note = self.compare("exit, rotation", t, "box", [Play("exit", 2, LINEAR, 4000, frames=[(0, {"opacity": 0})], up=False)])
        note += "; " + self.left_after(t, 2, 4000)
        if not [1 for r in t.rows if r[1] == "create" and t.begins[2] + 100 < r[0] < t.lefts[0][0] - 100]:
            raise Fail("no new Activity in the middle of the exit: no proof")
        if len(t.plays) != 3:
            raise Fail(f"the play log has more than the enter, the exit and the left: {t.plays}")
        if any(v != OWN for at, v in t.draws("curve") if at > t.begins[0] + 500):
            raise Fail("the enter played again")
        self.gone("Press")
        return note

    def gone(self, text):
        if text in device.texts(self.d.state()["tree"]):
            raise Fail(f"{text} stays in the tree")

    def t_background(self):
        """The app goes to the background in the middle of an exit: the play ends there, one left."""
        def home():
            time.sleep(1)
            self.d.sh("input keyevent KEYCODE_HOME")
        t, _ = self.script("click Box; wait 600; click Box; wait 5000", during=home)
        if len(t.lefts) != 1 or t.lefts[0][0] - t.begins[1] > 3500:
            raise Fail(f"left {t.lefts} after the LEAVE at {t.begins[1]:.0f}")
        self.d.launch()
        self.gone("Press")
        return f"one left, {t.lefts[0][0] - t.begins[1]:.0f} ms after the LEAVE of 4000 ms"

    def t_idle(self):
        """No frame callback of the process in the 2 s after the last play."""
        self.script("click Curve; click Spring; click Pose; click Moves; wait 500; click Turn; wait 1400")
        self.d.seq += 1
        self.d.sh(f"am start -n {device.ACT} --es boink.probe idle --ei boink.seq {self.d.seq} --ei boink.ms 2000")
        n = self.answer(self.d.seq)["frames"]
        if n:
            raise Fail(f"{n} frame callbacks in 2 s with nothing to play")
        # The counter sees frames when something plays.
        x, y = self.d.center(self.d.nodes("Box")[0])
        self.d.seq += 1
        self.d.sh(f"am start -n {device.ACT} --es boink.probe idle --ei boink.seq {self.d.seq} --ei boink.ms 1500")
        time.sleep(0.6)
        self.d.sh(f"input tap {x} {y}; input tap {x} {y}")
        seen = self.answer(self.d.seq)["frames"]
        if not seen:
            raise Fail("the counter sees no frame while a spring plays")
        return f"0 frame callbacks in 2 s; {seen} in 1.5 s with a play"

    def t_inert(self):
        """A leaving column: a tap sends nothing, the field loses the focus, and no node of it is in the accessibility data."""
        # The exit of this column lasts 9 s (the host cuts an exit at 10 s), and the script ends 3 s after it, so the answer comes after the acts. The acts are slow adb calls, also on a loaded
        # machine. The proof is the order of the events: the state says `leaving` before the first act and after the last
        # one, and the answer of the script comes after all of them.
        self.d.launch(cold=True)
        self.d.tap("Slow", settle=0.8)
        root = self.d.ui()
        self.d.tap("Press", root=root)
        if "inside 1" not in " ".join(device.labels(self.d.state()["tree"])):
            raise Fail("Press does not count before the exit")
        self.d.tap(cls="android.widget.EditText", root=root, settle=0.8)
        if self.d.nodes(cls="android.widget.EditText")[0].get("focused") != "true" or not self.d.ime_shown():
            raise Fail("the field has no focus before the exit")
        press = self.d.center(self.d.nodes("Press", root=root)[0])

        def act():
            # The exit begins at the first step of the script, 600 ms after its intent: wait for it, by the state.
            end = time.time() + 20
            while not self.d.state()["leaving"]:
                if time.time() > end:
                    raise Fail("the column did not begin to leave: no proof")
                time.sleep(0.3)
            self.d.sh(f"input tap {press[0]} {press[1]}")
            self.d.sh("input text x")
            shown = self.d.ui()
            return shown, self.d.ime_shown(), self.d.state()

        t, (shown, ime, state) = self.script("click Slow; wait 12000", cold=False, during=act)
        if not [1 for at, _ in t.draws("slow") if at > t.begins[0] + 3000]:
            raise Fail("the column did not play to its end")
        # The last probe of the state came while the column still left: all acts were inside the exit.
        if not state["leaving"]:
            raise Fail("the acts came after the exit: no proof")
        if "inside 1" not in " ".join(device.labels(state["tree"])):
            raise Fail("a tap in the leaving column sent a click")
        if device.attrs(state["tree"], "text-field")[0].get("value"):
            raise Fail("a leaving field took a key")
        x = [n.get("class") + " " + repr(n.get("text")) for n in shown.iter("node") if n.get("text") in ("Press", "Tick") or n.get("class") == "android.widget.EditText"]
        x += [n.get("bounds") for n in shown.iter("node") if n.get("clickable") == "true" and self.d.center(n) == press]
        if x:
            raise Fail(f"the leaving column is in the accessibility data: {x}")
        if ime:
            raise Fail("the keyboard stays for a leaving field")
        return "tap and key sent nothing, no focus, no keyboard, not in the accessibility data; " + self.left_after(t, 0, 9000)

    def t_hit(self):
        """A pose moves a button by 100 dp: a tap where it is drawn clicks it, a tap where it was does not (design 13). The new place is computed, not read."""
        self.d.launch(cold=True)
        time.sleep(0.5)
        was = self.d.center(self.d.nodes("Mover")[0])
        px = round(100 * int(re.search(r"\d+", self.d.sh("wm density")).group()) / 160)
        self.d.tap("Pose", settle=1.5)
        count = lambda: " ".join(device.labels(self.d.state()["tree"]))
        self.d.sh(f"input tap {was[0]} {was[1]}")
        time.sleep(0.5)
        if "inside 0" not in count():
            raise Fail("a tap where the button was clicked it")
        self.d.sh(f"input tap {was[0] + px} {was[1]}")
        time.sleep(0.5)
        if "inside 1" not in count():
            raise Fail(f"a tap {px} px right of the old place, where the button is drawn, did not click it")
        # The accessibility data has the new place too.
        now = self.d.center(self.d.nodes("Mover")[0])
        if abs(now[0] - was[0] - px) > 2:
            raise Fail(f"the accessibility bounds of the button moved {now[0] - was[0]} px, not {px}")
        return f"the button moved {px} px; a tap at the old place sends nothing, at the new place one click, the bounds follow"

    def t_cost(self):
        """R8: the frame cost of 100 poses that play together, and of 100 moved items (gfxinfo framestats), beside 1."""
        self.d.launch(cold=True)
        out = []
        for label, what, mount, secs in (("1 play", "Box", None, 1.5), ("100 plays", "Wave", "Grid", 1.5), ("100 moves", "Shift", "Many", 1.5)):
            if mount:
                self.d.tap(out[-1][1], settle=4.5)
                self.d.tap(mount, settle=1)
                self.d.tap(what, settle=3.5)
            else:
                self.d.tap("Box", settle=1)
            at = self.d.center(self.d.nodes(what)[0])
            self.d.sh(f"input tap {at[0]} {at[1]}")
            time.sleep(0.5)
            self.d.sh(f"dumpsys gfxinfo {device.PKG} reset")
            time.sleep(secs - 0.5)
            out.append((label, mount or what, self.stats()))
            time.sleep(3)
        text = "; ".join(f"{label}: {n} frames, UI thread median {ui[0]:.2f} ms, 90 % {ui[1]:.2f} ms (animation {an:.2f}, traversal and draw {dr:.2f}), render thread median {rt:.2f} ms" for label, _, (n, ui, an, dr, rt) in out)
        # One frame of a 60 Hz screen, for the UI thread alone.
        if max(o[2][1][1] for o in out) > 16.7:
            raise Fail("the plays take more than a frame of the UI thread: " + text)
        return text

    def stats(self):
        rows, head = [], None
        for line in self.d.sh(f"dumpsys gfxinfo {device.PKG} framestats").splitlines():
            w = line.strip().rstrip(",").split(",")
            if w[0] == "Flags":
                head = w
            elif head and len(w) == len(head) and w[0] == "0":
                rows.append(dict(zip(head, map(int, w))))
        if len(rows) < 10:
            raise Fail(f"{len(rows)} frames in framestats")

        def mid(f, q=0.5):
            xs = sorted(f(r) / 1e6 for r in rows)
            return xs[int(q * (len(xs) - 1))]

        ui = lambda r: r["SyncQueued"] - r["HandleInputStart"]
        return (len(rows), (mid(ui), mid(ui, 0.9)), mid(lambda r: r["PerformTraversalsStart"] - r["AnimationStart"]),
                mid(lambda r: r["SyncQueued"] - r["PerformTraversalsStart"]), mid(lambda r: r["FrameCompleted"] - r["SyncStart"]))

    # ------------------------------------------------------------ run

    def begin(self):
        """The duration scale is 1 for the run; the first start of a new APK is slow, and is not a part of a case."""
        old = self.d.sh(f"settings get global {SCALE}").strip()
        self.old = old
        self.saved = None if old == "null" else old
        self.set_scale(1)
        self.scale = "1"
        self.d.launch(cold=True)
        time.sleep(3)

    def item(self, name):
        """One item: its note. A device that drops the frames around a sample time gives no proof: the item runs again, twice at most."""
        for left in (2, 1, 0):
            try:
                return getattr(self, "t_" + name)()
            except NoFrame as e:
                if not left:
                    raise
                print(f"[android-anim] {name}: again ({e})", flush=True)

    def end(self):
        """The duration scale as it was, and the table of the cases that ran."""
        self.set_scale(self.saved)
        if self.table:
            print("| Case | Frames | Largest error, part of the travel | First frame after the batch, ms |\n|---|---|---|---|")
            for name, n, err, lag in self.table:
                print(f"| {name} | {n} | {err:.4f} | {lag:.0f} |")

    def run(self, apk, items):
        fails = 0
        self.d.adb("install", "-r", "-t", apk, timeout=300)
        self.begin()
        try:
            for item in items:
                try:
                    note = self.item(item)
                    print(f"[android-anim] {item}: PASS ({note})", flush=True)
                except (Fail, OSError) as e:
                    fails += 1
                    print(f"[android-anim] {item}: FAIL ({e})", flush=True)
        finally:
            self.end()
            self.d.adb("uninstall", device.PKG, check=False)
            self.d.sh(f"rm -f {device.UI}", check=False)
        print(f"[android-anim] {self.d.serial}: {len(items) - fails} PASS, {fails} FAIL; {SCALE} is {self.d.sh(f'settings get global {SCALE}').strip()} (it was {self.old})")
        return 1 if fails else 0


ITEMS = ["curve", "frames", "spring", "exit", "revive", "pose", "reduced", "scale", "late", "flip", "flipenter", "flipleave", "switch", "flipquiet", "flipreduced", "flipends", "pixels", "blendshort", "blendmask", "blendmove", "rotation", "background", "idle", "inert", "hit", "cost"]


def main():
    if len(sys.argv) < 3 or any(i not in ITEMS for i in sys.argv[3:]):
        print(__doc__ + "\nITEMS: " + " ".join(ITEMS), file=sys.stderr)
        return 2
    return Run(device.Device(sys.argv[1])).run(sys.argv[2], sys.argv[3:] or ITEMS)


if __name__ == "__main__":
    sys.exit(main())
