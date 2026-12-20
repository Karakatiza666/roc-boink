#!/usr/bin/env python3
"""The Android player on a device against the oracle (docs/MOBILE_ANIMATION_DESIGN.md 10.1): row AN6.

  anim.py SERIAL APK [ITEM...]   (device.py runs the same items as the groups anim-play and anim-system)

APK is the debug APK of tests/android/anim_tpl (scripts/android-device.sh builds it as anim.apk). ITEM: one of ITEMS
(default: all). Each item prints PASS or FAIL with its numbers; the exit code is 1 when one failed. The duration scale
and the rotation are put back at the end, and the app is uninstalled.

A case is a script for the probe `play` (Probe.kt): the app clicks its own buttons at exact times and gives a trace of
each turn, each line of the play log and the six numbers that each node drew in each frame. `Oracle` gives the numbers
of the same plays from tests/mobile/anim/vectors.py: a Bezier by bisection and a spring by its two roots, with no code
of the app. Every drawn frame must be in the limits of 10.1, not only the frames at 25 %, 50 % and 75 %, and near the exact
curve (EXACT).

To add a case: a node with an `id` and a button in the app, and an item here that calls `case` with the plays.
"""
import importlib.util
import json
import os
import re
import sys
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
# its travel. The window of 50 ms alone takes a play that restarts for one that adds (0.06 of the travel in case 6).
EXACT = 0.01


def six(v):
    """The eight fields of a frame as the six drawn numbers."""
    return [v[0], v[1], v[2], v[5], v[6], v[7]]


class Play:
    """A play that the test expects: its layer, the click that starts it, its timing, its frames (enter, exit) or its pose."""

    def __init__(self, layer, step, easing=OUT_CUBIC, duration=400, delay=0, frames=None, up=True, pose=None):
        self.layer, self.step, self.easing, self.delay, self.frames, self.up, self.pose = layer, step, easing, delay, frames, up, pose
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
            pos = 0 if layer == "enter" else 1
            for p, b, f in ps:
                pos += (1 if p.up else -1) * self.part(p, b, f, ms)
            # At rest and open the layer is the own state.
            if ps[-1][0].up and all(self.part(p, b, f, ms) == 1 for p, b, f in ps):
                continue
            v = six(vectors.at_pos(ps[-1][0].frames, pos))
            out = [out[0] * v[0], out[1] + v[1], out[2] + v[2], out[3] * v[3], out[4] * v[4], out[5] + v[5]]
        pose, old = list(OWN), list(OWN)
        for p, b, f in self.plays:
            if p.layer == "pose" and ms >= b:
                new = six(vectors.state(p.pose))
                pose = [x + (n - o) * self.part(p, b, f, ms) for x, n, o in zip(pose, new, old)]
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
            for q in (0.25, 0.5, 0.75):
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
        self.script("click Curve; click Spring; click Pose; wait 1700")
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
        self.d.launch(cold=True)
        self.d.tap("Box", settle=0.8)
        root = self.d.ui()
        self.d.tap("Press", root=root)
        if "inside 1" not in " ".join(device.labels(self.d.state()["tree"])):
            raise Fail("Press does not count before the exit")
        self.d.tap(cls="android.widget.EditText", root=root, settle=0.8)
        if self.d.nodes(cls="android.widget.EditText")[0].get("focused") != "true" or not self.d.ime_shown():
            raise Fail("the field has no focus before the exit")
        press = self.d.center(self.d.nodes("Press", root=root)[0])

        def act():
            # The first step of a script comes 600 ms after its intent.
            time.sleep(1)
            self.d.sh(f"input tap {press[0]} {press[1]}")
            self.d.sh("input text x")
            shown = self.d.ui()
            return shown, self.d.ime_shown(), self.d.state()

        t, (shown, ime, state) = self.script("click Box; wait 4500", cold=False, during=act)
        if not [1 for at, _ in t.draws("box") if at > t.begins[0] + 3000]:
            raise Fail("the box did not play to its end")
        # The probe of the state came while the box still left.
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
        return "tap and key sent nothing, no focus, no keyboard, not in the accessibility data; " + self.left_after(t, 0, 4000)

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
        """R8: the frame cost of 100 poses that play together (gfxinfo framestats), beside 1."""
        self.d.launch(cold=True)
        out = []
        for label, what, secs in (("1 play", "Box", 1.5), ("100 plays", "Wave", 1.5)):
            if what == "Wave":
                self.d.tap("Box", settle=4.5)
                self.d.tap("Grid", settle=1)
                self.d.tap("Wave", settle=3)
            else:
                self.d.tap("Box", settle=1)
            at = self.d.center(self.d.nodes(what)[0])
            self.d.sh(f"input tap {at[0]} {at[1]}")
            time.sleep(0.5)
            self.d.sh(f"dumpsys gfxinfo {device.PKG} reset")
            time.sleep(secs - 0.5)
            out.append((label, self.stats()))
            time.sleep(3)
        text = "; ".join(f"{label}: {n} frames, UI thread median {ui[0]:.2f} ms, 90 % {ui[1]:.2f} ms (animation {an:.2f}, traversal and draw {dr:.2f}), render thread median {rt:.2f} ms" for label, (n, ui, an, dr, rt) in out)
        # One frame of a 60 Hz screen, for the UI thread alone.
        if out[1][1][1][1] > 16.7:
            raise Fail("100 plays take more than a frame of the UI thread: " + text)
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


ITEMS = ["curve", "frames", "spring", "exit", "revive", "pose", "reduced", "scale", "late", "rotation", "background", "idle", "inert", "hit", "cost"]


def main():
    if len(sys.argv) < 3 or any(i not in ITEMS for i in sys.argv[3:]):
        print(__doc__ + "\nITEMS: " + " ".join(ITEMS), file=sys.stderr)
        return 2
    return Run(device.Device(sys.argv[1])).run(sys.argv[2], sys.argv[3:] or ITEMS)


if __name__ == "__main__":
    sys.exit(main())
