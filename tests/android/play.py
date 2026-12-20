"""The items play-* of tests/android/device.py: the loops of `play:` on play.apk (tests/android/play_tpl). The rules are in
docs/KEYFRAMES_DESIGN.md 2. Each drawn frame is compared with the place that the rules give; the frames are counted with the
probe `idle`."""
import sys
import time

device, anim, progress = (sys.modules[x] for x in ("device", "anim", "progress"))
Fail, NoFrame, OWN = device.Fail, anim.NoFrame, anim.OWN
vectors = anim.vectors
# A number may be off by this part of itself, or of 1 (the trace has thousandths).
OFF = 0.004


class Loop:
    """A `play:` as the test expects it. `at` gives the six numbers, `ms` after its first frame."""

    def __init__(self, frames, duration, easing=anim.LINEAR, delay=0, repeat=1, alternate=False):
        self.frames, self.delay, self.alternate, self.easing = frames, delay, alternate, vectors.progress(easing)
        self.duration = vectors.settle(vectors.spring(*easing[1:])) if easing[0] == "spring" else duration
        # 0 is forever.
        self.length = float("inf") if repeat == 0 else self.duration * repeat

    def at(self, ms):
        t = ms - self.delay
        if t < 0 or t >= self.length:
            return OWN
        n, rest = divmod(t, self.duration)
        if self.alternate and n % 2:
            rest = self.duration - rest
        return anim.six(vectors.at_pos(self.frames, self.easing(rest, self.duration)))


FADE = [(0, {"opacity": 0})]
PULSE = Loop(FADE, 400, delay=200, repeat=0, alternate=True)
KEEP = Loop(FADE, 400, repeat=0)
TURN = Loop([(0, {"opacity": 0.8}), (1, {"opacity": 0.8, "dx": 20, "rotate": 90})], 500, repeat=0)


def over(a, b):
    """Two layers: opacities and scales multiply, offsets and angles add."""
    return [a[0] * b[0], a[1] + b[1], a[2] + b[2], a[3] * b[3], a[4] * b[4], a[5] + b[5]]


class Run(progress.Run):
    def item(self, name):
        try:
            return super().item(name)
        except NoFrame as e:
            print(f"[android-play] {name}: again ({e})", flush=True)
            return super().item(name)

    def script(self, text, cold=True, **k):
        return self.player.script(text, cold=cold, warm=False, **k)

    def follow(self, t, node, want, begin, end=float("inf"), least=20, gone=None, off=None):
        """Each frame that `node` drew from `begin` to `end` is the one that `want` gives for its time after `begin`. The row `gone`
        of the trace removes the node: a value that is set after it is in no frame, and its time stamp is the one of the last frame.
        `off` is the limit in units, for a spring: Compose computes it in steps of 1 ms, and this one goes 0.55 units in 1 ms."""
        rows = t.rows
        t.rows = rows[:gone]
        draws = [(at - begin, v) for at, v in t.draws(node) if begin - 0.5 <= at < end]
        t.rows = rows
        if len(draws) < least:
            raise NoFrame(f"{node} drew {len(draws)} frames, {least} are wanted")
        for ms, v in draws:
            # The first frame of a pass may be at either side of the edge: the time stamps are in microseconds.
            if not any(all(abs(x - y) <= (off or OFF * max(1, abs(y))) for x, y in zip(v, want(ms + d))) for d in (0, -0.002, 0.002)):
                raise Fail(f"{node} is {v} at {ms:.1f} ms, {[round(x, 3) for x in want(ms)]} is wanted")
        return draws

    # ------------------------------------------------------------ items

    def t_first(self):
        """The first mount of the app plays, where `in:` does not."""
        t, _ = self.script("wait 1500")
        seen = [v[0] for _, v in t.draws("first")]
        if len(seen) < 40 or min(seen) > 0.1 or max(seen) < 0.9:
            raise Fail(f"{len(seen)} frames of the first mount, opacity {min(seen, default=1)} to {max(seen, default=1)}")
        return f"{len(seen)} frames in 1.5 s after a cold start"

    def t_passes(self):
        """The passes: the delay once, a pass back, an end after the last pass at the own state, a curve in each pass, a spring."""
        t, _ = self.script("click First; click Pulse; wait 2600; click Pulse; click Twice; wait 1000; click Bounce; wait 2500")
        n = len(self.follow(t, "pulse", PULSE.at, t.first(1), least=35, gone=t.turns[2]))
        ends = []
        for node, step, loop in (("twice", 3, Loop([(0, {"dx": 30, "opacity": 0.4})], 300, anim.OUT_CUBIC, repeat=2, alternate=True)),
                                 ("both", 3, Loop([(0, {"dx": 50, "opacity": 0})], 250, anim.OUT_CUBIC)),
                                 ("bounce", 4, Loop([(0, {"dx": 100})], 0, anim.SPRING))):
            draws = self.follow(t, node, loop.at, t.first(step), least=8, off=0.6 if node == "bounce" else None)
            # The end is the first frame of the own state after the last one of the loop: the next tap can draw the node again.
            last = max(i for i, (_, v) in enumerate(draws) if v != OWN)
            if last + 1 == len(draws) or not 0 <= draws[last + 1][0] - loop.length < 60:
                raise Fail(f"{node} ends at {draws[min(last + 1, len(draws) - 1)]}, its passes are {loop.length:.0f} ms")
            ends.append(f"{node} {draws[last + 1][0]:.0f} of {loop.length:.0f} ms")
        return f"{n} frames of a loop on the curve; ends: {', '.join(ends)}"

    def t_mix(self):
        """A layer of its own over a pose and an exit. The exit does not wait for the loop, and the loop runs in it."""
        t, _ = self.script("click First; click Mix; wait 700; click Far; wait 900; click Mix; wait 900")
        begin = t.first(1)
        others = anim.Oracle([anim.Play("pose", 2, pose={"dx": 100, "opacity": 0.5}), anim.Play("exit", 3, anim.LINEAR, 300, frames=FADE, up=False)], [t.first(2), t.first(3)])
        n = len(self.follow(t, "mix", lambda ms: over(TURN.at(ms), others.at(ms + begin)), begin, least=45, gone=next(i for i, r in enumerate(t.rows) if r[1] == "play" and "\"left\"" in r[2])))
        if len(t.lefts) != 1 or not 280 < t.lefts[0][0] - t.begins[3] < 600:
            raise Fail(f"the exit of 300 ms ends at {t.lefts}, its LEAVE is at {t.begins[3]:.0f}")
        return f"{n} frames of three layers on the curve, left {t.lefts[0][0] - t.begins[3]:.0f} ms after the LEAVE"

    def t_idle(self):
        """Frames only while a loop runs: none without one, after a loop has gone, and after the last pass."""
        self.turns("the first loop")
        self.click("First")
        self.quiet("no loop")
        self.click("Pulse")
        n = self.turns("a loop")
        self.click("Pulse")
        self.quiet("the loop has gone")
        self.click("Twice")
        time.sleep(1)
        self.quiet("after the last pass")
        return f"{n} frame callbacks in 2 s with a loop, 0 without one, after it has gone and after an end"

    def t_away(self):
        """No frames in the background, also with `always`. In front a loop starts again, a play with an end does not."""
        self.click("First", "Pulse", "Keep")
        self.quiet("in the background", wait=4000, act=lambda: self.d.sh("input keyevent KEYCODE_HOME"))
        self.d.launch()
        time.sleep(1)
        n = self.turns("in front again")
        self.click("Pulse", "Keep", "Long")
        self.turns("a play of 20 s")
        self.d.sh("input keyevent KEYCODE_HOME")
        # The system stops the Activity when the launcher is there and idle.
        time.sleep(4)
        self.d.launch()
        time.sleep(1)
        self.quiet("a play with an end after the background")
        return f"0 frame callbacks in the background, {n} in 2 s in front again; a play of 20 s does not come back"

    def t_rotation(self):
        """The screen turns: the loop goes on, with the clock that it had."""
        try:
            t, _ = self.script("click First; click Pulse; wait 6000", during=lambda: (time.sleep(2), self.player.rotator.rotate(1)))
        finally:
            self.player.rotator.restore_rotation()
        made = [r[0] for r in t.rows if r[1] == "create"]
        if not made:
            raise NoFrame("no new Activity in the trace")
        n = len(self.follow(t, "pulse", PULSE.at, t.first(1), least=60))
        after = sum(1 for at, _ in t.draws("pulse") if at > made[0])
        if after < 30:
            raise Fail(f"{after} frames after the rotation")
        return f"{n} frames on one curve, {after} of them after the rotation"

    def t_reduced(self):
        """Reduced motion while loops run: the plain one stops at the own state, `always` goes on. Off: the plain one starts at pass 1."""
        def act():
            time.sleep(2)
            self.player.set_scale(0)
            time.sleep(1.5)
            self.player.set_scale(1)
        try:
            t, _ = self.script("click First; click Pulse; click Keep; wait 7000", during=act)
        finally:
            self.player.set_scale(1)
        draws = t.draws("pulse")
        gaps = [(a, b) for a, b in zip(draws, draws[1:]) if b[0] - a[0] > 700]
        if len(gaps) != 1:
            raise Fail(f"{len(gaps)} pauses of the loop, 1 is wanted")
        (stop, last), (again, _) = gaps[0]
        if last != OWN:
            raise Fail(f"the loop stops at {last}")
        self.follow(t, "pulse", PULSE.at, t.first(1), stop)
        # The delay draws nothing: the first frame is the one that begins pass 1, at most one frame late.
        def from_one(ms):
            return PULSE.at(ms + 200)
        late = next((d / 10 for d in range(0, 700) if all(abs(v[0] - from_one(at - again + d / 10)[0]) < 0.01 for at, v in draws if again <= at < again + 1500)), None)
        if late is None:
            raise Fail("the loop does not start again at pass 1")
        n = len(self.follow(t, "keep", KEEP.at, t.first(2), least=200))
        return f"a pause of {again - stop:.0f} ms at the own state, then pass 1; `always`: {n} frames on one curve"

    def t_scale(self):
        """The duration scale 0.5 while a loop runs: from then on a pass takes half the time, with no jump."""
        def act():
            time.sleep(2.5)
            self.player.set_scale(0.5)
        try:
            t, _ = self.script("click First; click Pulse; wait 6500", during=act)
        finally:
            self.player.set_scale(1)
        draws = t.draws("pulse")
        # How fast the opacity goes, in passes of 400 ms.
        pace = [(b[0], abs(b[1][0] - a[1][0]) / (b[0] - a[0]) * 400) for a, b in zip(draws, draws[1:]) if 5 < b[0] - a[0] < 40 and 0.2 < a[1][0] < 0.8]
        old, new = [p for at, p in pace if at < t.first(1) + 1500], [p for at, p in pace if at > draws[-1][0] - 1500]
        if len(old) < 20 or len(new) < 20:
            raise NoFrame(f"{len(old)} and {len(new)} steps")
        if any(abs(p - 1) > 0.05 for p in old) or any(abs(p - 2) > 0.1 for p in new):
            raise Fail(f"the pace is {min(old):.2f} to {max(old):.2f}, then {min(new):.2f} to {max(new):.2f}; 1 and 2 are wanted")
        return f"the pace 1 in {len(old)} steps, then 2 in {len(new)} steps"

    def t_list(self):
        """A loop in a row of a lazy list: no frames when the row is far out of the view, and it starts again when it is back."""
        self.click("First", "Rows")
        self.turns("the first row")
        x1, y1, x2, y2 = self.d.box(next(n for n in self.d.ui().iter("node") if n.get("scrollable") == "true" and n.get("package") == device.PKG))
        x, lo, hi = (x1 + x2) // 2, y1 + 20, y2 - 20
        for _ in range(4):
            self.d.sh(f"input swipe {x} {hi} {x} {lo} 250")
        time.sleep(2)
        if "loop" in device.labels(self.d.state()["tree"]):
            raise Fail("the row is still mounted")
        self.quiet("the row is gone")
        for _ in range(8):
            self.d.sh(f"input swipe {x} {lo} {x} {hi} 250")
        time.sleep(1)
        self.turns("the row is back")
        return "runs in the view, 0 frame callbacks out of it, runs again"

    def t_wrong(self):
        """0 ms and a spring with passes: no play, no frames, one log line each."""
        self.d.adb("logcat", "-c")
        self.click("First", "Wrong", "Wrong", "Wrong")
        self.quiet("what does not play")
        got = [l.split("anim: ", 1)[1] for l in self.d.logcat("-s", "Boink").splitlines() if "anim: " in l]
        if len(got) != 2 or not got[0].startswith("a play of 0 ms is not played: ") or not got[1].startswith("a spring with repeat or alternate is not played: "):
            raise Fail(f"the log lines are {got}")
        return "0 frame callbacks, two log lines"

    def t_cost(self):
        """The cost of a frame with 1 loop and with 100 (gfxinfo framestats)."""
        self.click("First")
        out = []
        for label, button in (("1 loop", "One"), ("100 loops", "Grid")):
            self.click(button, settle=4)
            self.d.sh(f"dumpsys gfxinfo {device.PKG} reset")
            time.sleep(2)
            n, ui, an, dr, rt = self.player.stats()
            out.append((ui[0], f"{label}: {n} frames, UI thread median {ui[0]:.2f} ms, 90 % {ui[1]:.2f} ms (animation {an:.2f}, traversal and draw {dr:.2f}), render thread median {rt:.2f} ms"))
            self.click(button)
        text = "; ".join(x for _, x in out)
        # One frame of a 60 Hz screen in a debug build. The median: the 90 % grows with the load of the machine of the emulator.
        if max(x for x, _ in out) > 16.7:
            raise Fail("the loops take more than a frame of the UI thread: " + text)
        return text
