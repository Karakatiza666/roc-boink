"""The items progress-* of tests/android/device.py: the element `progress` on progress.apk (tests/android/progress_tpl). The rules are in
experiments/skip-cross-compile/DESIGN-mobile-vocabulary.md, "`progress`". The probes are `a11y` (what Android gives to a screen
reader), `idle` (the frame callbacks of the process) and `play` (what is drawn)."""
import struct
import subprocess
import sys
import time

device = sys.modules["device"]
Fail = device.Fail
BAR = "android.widget.ProgressBar"
# The palette around the bar in Bars.boink.
PRIMARY = (0x00, 0x6A, 0x6A)


class Run:
    def __init__(self, d, player):
        self.d, self.player = d, player
        self.root = None

    def item(self, name):
        self.d.launch(cold=True)
        self.root = self.d.ui()
        pid = self.d.pid()
        note = getattr(self, "t_" + name)()
        self.d.no_crash(pid)
        # A value that is no number is no error: nothing in the log of the host.
        bad = [l for l in self.d.logcat("-s", "Boink:E").splitlines() if " E Boink" in l]
        if bad:
            raise Fail("an error line in the log: " + bad[0])
        return note

    def click(self, *names, settle=0.4):
        for n in names:
            self.d.tap(n, root=self.root, settle=settle)

    def nodes(self):
        """[class, name, [min, max, value] in thousandths or None] of each progress, for a screen reader."""
        return [[c, name, r] for c, name, _, r in self.d.probe("a11y")["nodes"]]

    def want(self, what, *nodes):
        got = self.nodes()
        if got != [[BAR, *n] for n in nodes]:
            raise Fail(f"{what}: the accessibility nodes are {got}, {list(nodes)} are wanted")

    def frames(self, ms=2000, wait=500, act=None):
        """The frame callbacks of the process in `ms`, from `wait` ms after the call on. `act` runs after the call."""
        self.d.seq += 1
        self.d.sh(f"am start -n {device.ACT} --es boink.probe idle --ei boink.seq {self.d.seq} --ei boink.ms {ms} --ei boink.wait {wait}")
        if act:
            act()
        return self.player.answer(self.d.seq)["frames"]

    def quiet(self, what, **k):
        n = self.frames(**k)
        if n:
            raise Fail(f"{what}: {n} frame callbacks in 2 s, 0 are wanted")

    def turns(self, what):
        n = self.frames()
        if n < 20:
            raise Fail(f"{what}: {n} frame callbacks in 2 s, so the spinner stands still")
        return n

    def pixel(self):
        """The screen now, as a function that gives the (red, green, blue) at x, y."""
        raw = subprocess.run([device.ADB, "-s", self.d.serial, "exec-out", "screencap"], stdout=subprocess.PIPE, timeout=30, check=True).stdout
        w, h = struct.unpack_from("<2I", raw)
        start = len(raw) - w * h * 4
        return lambda x, y: tuple(raw[start + (y * w + x) * 4 :][:3])

    # ------------------------------------------------------------ items

    def t_node(self):
        """Class, name, range and value of a bar and of a spinner; a wrong value and a wrong total have their defined part."""
        bar = lambda part, name="Upload": [name, [0, 1000, part]]
        self.want("3 of 10", bar(300))
        for button, part in (("Step", 700), ("Step", 1000), ("Nan", 0), ("Three", 300), ("Minus", 0), ("Three", 300), ("Total", 0), ("Total", 300)):
            self.click(button)
            self.want("after " + button, bar(part))
        # The node as another process sees it.
        seen = [(n.get("class"), n.get("content-desc")) for n in self.d.ui().iter("node") if n.get("class") == BAR]
        if seen != [(BAR, "Upload")]:
            raise Fail(f"uiautomator sees {seen}")
        # The color is the `primary` of the palette around it: the done part, and the rest at 24 % on the color of the screen.
        x1, y1, x2, y2 = self.d.box(next(n for n in self.d.ui().iter("node") if n.get("class") == BAR))
        at, y = self.pixel(), (y1 + y2) // 2
        done, rest, back = (at(x, yy) for x, yy in ((x1 + (x2 - x1) // 10, y), (x1 + (x2 - x1) * 6 // 10, y), (x1 + (x2 - x1) // 2, y2 + 200)))
        for what, got, want in (("done part", done, PRIMARY), ("rest", rest, [p * 0.24 + b * 0.76 for p, b in zip(PRIMARY, back)])):
            if any(abs(a - b) > 4 for a, b in zip(got, want)):
                raise Fail(f"the color of the {what} is {got}, {tuple(want)} is wanted")
        self.click("Name", "Wait")
        self.want("busy in place", ["Copy", None])
        self.click("Wait", "Busy")
        self.want("with a spinner", ["Loading", None], bar(300, "Copy"))
        # A busy element as wide as the window has the size of any spinner and is in the center of its width.
        self.click("Wait")
        box = {n.get("content-desc"): self.d.box(n) for n in self.d.ui().iter("node") if n.get("class") == BAR}
        size = lambda b: (b[2] - b[0], b[3] - b[1])
        if size(box["Copy"]) != size(box["Loading"]) or abs(box["Copy"][0] + box["Copy"][2] - x1 - x2) > 4:
            raise Fail(f"the places of the spinners are {box}, the bar was from {x1} to {x2}")
        self.click("Wait")
        # The exit of the spinner takes 600 ms; a leaving node is not in the accessibility data.
        self.click("Busy", settle=0)
        self.want("the spinner leaves", bar(300, "Copy"))
        return "class ProgressBar, names, range 0 to 1, 8 values, the palette; a spinner has no range and its own size"

    def t_idle(self):
        """Frames only while a spinner is on the screen: none with a bar, after a spinner has gone, and in the background."""
        self.quiet("a bar")
        self.click("Busy")
        seen = [self.turns("a spinner")]
        self.click("Busy")
        time.sleep(2)
        self.quiet("2 s after the spinner has gone")
        self.click("Wait")
        seen.append(self.turns("a bar that is busy"))
        self.quiet("in the background", wait=2500, act=lambda: self.d.sh("input keyevent KEYCODE_HOME"))
        self.d.launch()
        time.sleep(1)
        seen.append(self.turns("back on the screen"))
        self.click("Wait")
        time.sleep(0.5)
        self.quiet("a bar again")
        return f"0 callbacks with a bar, after the spinner, and in the background; {seen} with a spinner"

    def t_list(self):
        """A spinner in a row of a lazy list: no frames while the row is out of the view."""
        self.click("Bar", "Rows")
        self.want("the first row", ["Row", None])
        self.turns("the first row")
        x1, y1, x2, y2 = self.d.box(next(n for n in self.d.ui().iter("node") if n.get("scrollable") == "true" and n.get("package") == device.PKG))
        x, lo, hi = (x1 + x2) // 2, y1 + 20, y2 - 20
        for _ in range(4):
            self.d.sh(f"input swipe {x} {hi} {x} {lo} 250")
        time.sleep(2)
        if not any((n.get("text") or "").startswith("row ") for n in self.d.ui().iter("node")):
            raise Fail("no row on the screen after the scroll")
        self.want("after the scroll")
        self.quiet("the row is out of the view")
        for _ in range(8):
            self.d.sh(f"input swipe {x} {lo} {x} {hi} 250")
        time.sleep(1)
        self.want("back at the top", ["Row", None])
        self.turns("the row is back")
        return "turns in the view, 0 callbacks out of it, turns again"

    def t_plays(self):
        """`in:`, `out:`, `pose` and `animate:flip` on a progress, and nothing plays after them."""
        t, _ = self.player.script("click Busy; wait 900; click Busy; wait 1500; click Pose; wait 900; click Items; wait 500; click Turn; wait 900", warm=False)
        self.root = self.d.ui()
        for what, a, b in (("enter", t.begins[0], t.begins[1]), ("exit", t.begins[1], t.begins[2])):
            half = [v[0] for at, v in t.draws("spin") if a <= at < b and 0.1 < v[0] < 0.9]
            if len(half) < 3:
                raise Fail(f"the {what} of the spinner has {len(half)} frames between its ends")
        if len(t.lefts) != 1 or not 500 < t.lefts[0][0] - t.begins[1] < 1000:
            raise Fail(f"the exit of 600 ms ends at {t.lefts}, its LEAVE is at {t.begins[1]:.0f}")
        last = t.draws("bar")[-1:]
        if not last or last[0][1] != [0.5, 40, 0, 1, 1, 0]:
            raise Fail(f"the pose of the bar ends at {last}")
        moved = [dy for _, _, _, _, dy in t.paints("3", t.turns[4]) if dy]
        if len(moved) < 3:
            raise Fail(f"the bar of item 3 has {len(moved)} frames of a move")
        self.want("after the plays", ["Upload", [0, 1000, 300]], *[[None, [0, 1000, p]] for p in (750, 250, 500)])
        self.quiet("after the plays")
        return f"enter, exit (left after {t.lefts[0][0] - t.begins[1]:.0f} ms), pose, a move of {len(moved)} frames, then 0 callbacks"

    def t_still(self):
        """The system has no animations (an animator scale of 0): the spinner is there and asks for no frames. This is the rule of Compose."""
        try:
            self.player.set_scale(0)
            self.d.launch(cold=True)
            self.click("Busy")
            time.sleep(1)
            self.want("the spinner is there", ["Loading", None], ["Upload", [0, 1000, 300]])
            self.quiet("a spinner with the animator scale 0")
        finally:
            self.player.set_scale(1)
        return "the node is there, 0 callbacks"
