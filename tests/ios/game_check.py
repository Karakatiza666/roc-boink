#!/usr/bin/env python3
"""The devices, files, sounds, saves, texts, GPU and frame loop of a live iOS app in the booted simulator (job `game` of ios.yml).

    python3 -I tests/ios/game_check.py APP OUT_DIR [FINGERS]

APP is `game` (tests/ios/game_tpl), `devices` (tests/macos/devices as an iOS app), `gpu` (tests/android/gpu_tpl) or `kill` (the game
again: the system ends the process while it writes a save), `tone` (the sound of the game), and `dots` or `cove`: a game of rocconstein (tests/ios/games.sh). The app dev.boink.APP is installed. FINGERS: the library of
tests/ios/fingers.m. The probe of Live/Probe.swift runs the steps; the lines of its log and the screenshots are checked."""
import os
import random
import re
import shutil
import signal
import struct
import subprocess
import sys
import threading
import time

KINDS = "read 1,2,30,4; doubled 2,4,60,8; grid ok; stride invalid; source invalid; stale invalid; sampler made"
failures = []


def check(ok, what):
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failures.append(what)


def simctl(*args, **more):
    return subprocess.run(["xcrun", "simctl", *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=120, **more).stdout


class App:
    """One start of the app with the steps of the probe. `at`: {step: what to do when the step ran}."""

    def __init__(self, name, steps, out, fingers=None):
        self.id = "dev.boink." + name
        self.lines, self.out, self.steps = [], out, steps
        # When each line came.
        self.times = []
        env = dict(os.environ, SIMCTL_CHILD_BOINK_IOS_PROBE="nav:" + ",".join(steps))
        self.gates = os.path.abspath(f"{out}/gates")
        shutil.rmtree(self.gates, ignore_errors=True)
        os.makedirs(self.gates)
        env["SIMCTL_CHILD_BOINK_IOS_GATES"] = self.gates
        if fingers:
            env["SIMCTL_CHILD_DYLD_INSERT_LIBRARIES"] = os.path.abspath(fingers)
        self.process = subprocess.Popen(["xcrun", "simctl", "launch", "--console-pty", "--terminate-running-process", "booted", self.id],
                                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env)
        self.reader = threading.Thread(target=self.read, daemon=True)
        self.reader.start()

    def read(self):
        for raw in self.process.stdout:
            self.times.append(time.time())
            self.lines.append(raw.decode("utf-8", "replace").rstrip("\r\n"))
            with open(f"{self.out}/{self.id}.live.txt", "a") as f:
                f.write(f"{self.times[-1]:.1f} {self.lines[-1]}\n")

    def wait(self, pattern, seconds=60, since=0):
        end = time.time() + seconds
        while time.time() < end:
            # The app can end while the last lines are on their way.
            ended = self.process.poll() is not None and not self.reader.is_alive()
            for l in self.lines[since:]:
                if re.search(pattern, l):
                    return l
            if ended:
                self.dead(f"the app ended before a line '{pattern}'")
            time.sleep(0.05)
        check(False, f"no line '{pattern}' in {seconds} s")
        return ""

    def dead(self, why):
        """No later check can pass."""
        check(False, why)
        self.end()
        print("     the last lines of the app:\n       " + "\n       ".join(l[:300] for l in self.lines[-40:]))
        sys.exit(1)

    def step(self, k):
        """The texts after step `k`."""
        l = self.wait(rf"\[host\] ios nav {k} {re.escape(self.steps[k - 1])}: leaving", 90)
        return l.split(" texts=", 1)[-1]

    def game(self, k):
        """The line `ios game` after step `k` as numbers and texts."""
        l = self.wait(rf"\[host\] ios game {k} ", 90)
        s = re.search(r"frames=(\d+) scale=(\d+) safe=(\d+),(\d+),(\d+),(\d+) ring=(.*?) surfaces=\[(?:(\w+) at (-?\d+),(-?\d+) (\d+)x(\d+) taken (\d+) shown (\d+))?", l)
        if not s:
            return dict.fromkeys(("frames", "scale", "top", "left", "bottom", "right", "x", "y", "w", "h", "taken", "shown"), -1) | {"ring": "?"}
        names = ("frames", "scale", "top", "left", "bottom", "right", "ring", "name", "x", "y", "w", "h", "taken", "shown")
        return {n: v if n in ("ring", "name") else int(v or -1) for n, v in zip(names, s.groups())}

    def shot(self, name):
        path, start = f"{self.out}/{name}.bmp", time.time()
        simctl("io", "booted", "screenshot", "--mask=ignored", "--type=bmp", path)
        picture = Picture(path)
        subprocess.run(["sips", "-s", "format", "png", "-Z", "900", path, "--out", path[:-3] + "png"], stdout=subprocess.DEVNULL)
        os.remove(path)
        if time.time() - start > 10:
            print(f"     the screenshot {name} took {time.time() - start:.0f} s")
        return picture

    def when(self, line, since=0):
        return self.times[self.lines.index(line, since)]

    def pid(self):
        """From the list of the system: `simctl launch` writes its line with the pid when the app ends."""
        found = [l.split() for l in simctl("spawn", "booted", "launchctl", "list").splitlines() if f":{self.id}[" in l]
        return int(found[0][0])

    def end(self):
        simctl("terminate", "booted", self.id)
        try:
            self.process.wait(20)
        except subprocess.TimeoutExpired:
            self.process.kill()
        with open(f"{self.out}/{self.id}.txt", "a") as f:
            f.write("\n".join(self.lines) + "\n")
        check(not any("boink-ios:" in l or "session halted" in l for l in self.lines), f"{self.id}: no failure in the log")


class Picture:
    def __init__(self, path):
        with open(path, "rb") as f:
            self.d = f.read()
        self.start, = struct.unpack_from("<I", self.d, 10)
        self.w, self.h, _, bits = struct.unpack_from("<iiHH", self.d, 18)
        self.size = bits // 8
        self.row = (self.w * self.size + 3) // 4 * 4

    def at(self, x, y):
        up = y if self.h < 0 else self.h - 1 - y
        i = self.start + up * self.row + x * self.size
        b, g, r = self.d[i:i + 3]
        return r, g, b

    def points(self, step):
        return [self.at(x, y) for y in range(0, abs(self.h), step) for x in range(0, self.w, step)]

    def colours(self):
        return len({(r // 16, g // 16, b // 16) for r, g, b in self.points(8)})

    def unlike(self, other):
        """The part of the points that differ."""
        a, b = self.points(4), other.points(4)
        return sum(max(abs(p - q) for p, q in zip(x, y)) > 24 for x, y in zip(a, b)) / len(a)

    def red(self):
        """The number of red pixels."""
        n = 0
        for y in range(0, abs(self.h), 4):
            for x in range(0, self.w, 4):
                r, g, b = self.at(x, y)
                n += r > 150 and g < 90 and b < 90
        return n * 16


def new_pictures(app, name, state):
    """The game changes the shade of its picture every 40 turns: the screen must show both shades."""
    x, y = (state["x"] + state["w"] // 2) * state["scale"], (state["y"] + state["h"] - 10) * state["scale"]
    # On a slow Mac a screenshot takes seconds, and a few of them can all meet the same shade.
    reds, seen, start = [], [], time.time()
    while (time.time() < start + 8 or len(reds) < 12) and max(reds, default=0) - min(reds, default=0) < 10:
        reds.append(app.shot(name).at(x, y)[0])
        seen.append(f"{reds[-1]} at {time.time() - start:.1f} s")
    check(max(reds) - min(reds) >= 10 and min(reds) > 150, f"{name}: the screen gets new pictures, red {', '.join(seen)}")


def red_surface(app, name, state):
    picture, want = app.shot(name), state["w"] * state["h"] * state["scale"] ** 2
    got = picture.red()
    check(0.9 * want < got < 1.1 * want, f"{name}: the screen shows the red picture of the game: {got} pixels, the surface has {want}")
    return picture


def game(out, fingers):
    steps = ["press setup", "press show", "press tell", "press sound", "finger 1 down screen 30 40", "finger 2 down screen 90 40", "finger 1 move screen 35 45",
             "finger 2 cancel screen 90 40", "finger 1 up screen 35 45", "press show", "rotate landscape", "mark landscape", "rotate portrait", "mark all rates",
             "rate 30", "mark 30", "rate 0", "hide", "press show", "mark back", "mark go on", "audio began", "press show", "audio ended", "audio reset", "press show"]
    app = App("game", steps, out, fingers)

    def keeps_up(what, text, state):
        """`text`: the state of the game 1.1 s before `state`."""
        drawn = re.search(r"drawn (\d+);", text)
        check(bool(drawn) and state["taken"] >= int(drawn[1]) - 4, f"{what}: the pictures keep up with the game: {drawn and drawn[1]} lists, 1.1 s later {state['taken']} pictures")

    first = app.step(2)
    g1, g2 = app.game(1), app.game(2)
    print("     " + first)
    check("faults 0;" in first and "back 0 " in first, "the lists of the game have no fault, and the time does not go back")
    # The state is 1.1 s younger than the text. The first picture can take seconds in the simulator.
    keeps_up("start", first, g2)
    for k in range(5, 10):
        app.step(k)
    text = app.step(10)
    print("     " + text)
    keeps_up("fingers", text, app.game(10))
    x, y = g2["x"], g2["y"]
    seen = re.search(r"fingers (\d+) down ([\d.]+),([\d.]+) / (\d+) down ([\d.]+),([\d.]+) / (\d+) canceled / (\d+) up", text)
    check(bool(seen), "two fingers: down, down, canceled, up")
    if seen:
        a, ax, ay, b, bx, by, c, d = seen.groups()
        check(a == d and b == c and a != b and int(b) < 1 << 24, f"the fingers keep their small ids {a} and {b}")
        near = lambda got, want: abs(float(got) - want) < 2
        # The place of a finger is in pixels of the surface or in points of it.
        places = [(ax, 30), (ay, 40), (bx, 90), (by, 40)]
        check(all(near(g, w) for g, w in places) or all(near(g, w * g2["scale"]) for g, w in places) or all(near(g, w + o) for (g, w), o in zip(places, (x, y, x, y))), f"their places: {ax},{ay} and {bx},{by}")
    check("mouse up" in text, "the first finger let the mouse go")
    check("heard é b" in text, "Frame.tell! reaches the game")
    check("sound running" in text, "the sound runs")
    clips = re.search(r"clips (\d+) (\d+);", text)
    check(bool(clips) and int(clips[1]) > 0 and int(clips[2]) == 400_000_000, f"the Ogg sound and the Opus sound of 400 ms are decoded: {clips and clips[0]}")
    check(any("the sound is here" in l for l in app.lines), "the audio session is active")
    # The app waits at the step `hide`, so these screenshots can take their time.
    app.wait(r"ios nav soon 18 hide")
    port = app.game(17)
    screen = red_surface(app, "start", port)
    new_pictures(app, "start-later", port)
    wide, high = screen.w // port["scale"], abs(screen.h) // port["scale"]
    place = lambda g: (g["x"], g["y"], g["w"], g["h"])
    check(port["top"] > 0 and place(port) == (0, 0, wide, 120 + port["top"]), f"full screen: the surface goes on to the top of the screen: {place(port)}, safe area {port['top']}")
    land = app.game(12)
    check(land["left"] > 0 and place(land) == (0, 0, high, 120 + land["top"]), f"landscape: it goes on to both sides: {place(land)}, safe area {land['left']}")
    port = app.game(14)
    check((port["w"], port["h"]) == (g2["w"], g2["h"]), "portrait again: the first size")
    # The state after a step is 1.1 s after it, and the next step starts 1.5 s after it.
    fast, slow = app.game(15), app.game(16)
    rate = (slow["frames"] - fast["frames"]) / 1.5
    all_rate = (port["frames"] - app.game(13)["frames"]) / 1.5
    check(20 < rate < 36, f"30 frames each second when the display is slow (low power mode): {rate:.0f}; before it {all_rate:.0f}")
    # Another app comes to the front, and the system stops this one.
    before = app.lines.index(app.wait(r"ios nav soon 18 hide"))
    simctl("launch", "booted", "com.apple.Preferences")
    hidden = app.wait(r"\[host\] hidden: frames=", 30, before)
    time.sleep(8)
    simctl("launch", "booted", app.id)
    shown = app.wait(r"\[host\] shown: frames=", 30, before)
    check(hidden[-6:].split("=")[-1] == shown[-6:].split("=")[-1] and bool(hidden), f"no frame while the app is hidden: {hidden} / {shown}")
    # The frames stop before the app is hidden and start after it is shown: at the ends of the time that it is not active.
    paused = app.wait(r"\[host\] inactive: frames=", 30, before)
    resumed = app.wait(r"\[host\] active: frames=", 30, before)
    check(bool(paused) and paused.split("=")[-1] == resumed.split("=")[-1], f"no frame while the app is not active: {paused} / {resumed}")
    text = app.step(19)
    back = app.game(20)
    print("     " + text)
    keeps_up("return", text, back)
    more = app.game(21)
    check(more["taken"] > back["taken"], f"the pictures go on after the return: {back['taken']}, then {more['taken']}")
    old, new = (re.search(r"turns (\d+) steps (\d+) back (\d+) faults (\d+)", t) for t in (app.step(10), text))
    if old and new:
        ticks = int(new[2]) - int(old[2])
        at = [app.when(app.wait(p)) for p in (r"ios nav soon 10 ", r"ios nav soon 19 ")]
        away = app.when(resumed, before) - app.when(paused, before)
        active = at[1] - at[0] - away
        # A step is 1/60 s. The pause may give the 8 steps of one turn.
        check(away > 7 and 30 * active < ticks < 60 * active + 60, f"the time of the game does not jump over the pause: {ticks} steps in {active:.1f} s, and {away:.1f} s not active")
        first = re.search(r"pause (\d+) ms (\d+) steps", text)
        check(bool(first) and abs(int(first[1]) / 1000 - away) < 1 and int(first[2]) <= 8, f"the first turn after the pause: {first and first[0]}, at most 8 steps after {away:.1f} s")
        check((new[3], new[4]) == ("0", "0"), "after the return the time does not go back, and no list has a fault")
    lost = app.step(23)
    print("     " + lost)
    began = [i for i, l in enumerate(app.lines) if "audio: the sound went" in l]
    check(bool(began), "a call takes the sound")
    app.step(25)
    check(bool(began) and any("the sound is here" in l for l in app.lines[began[-1]:]), "the end of the call gives it back")
    check(any("the service of the system started again" in l for l in app.lines), "a new audio service opens the device again")
    text = app.step(26)
    check("sound running" in text, "the sound runs again")
    app.wait("ios nav done")
    red_surface(app, "return", back)
    new_pictures(app, "return-later", back)
    app.end()
    overlay(out, fingers)


def overlay(out, fingers):
    """Controls over the surface: which fingers the game gets, and the panel that lets the picture through."""
    # Points of the surface, because the probe finds no element without a mark: the panel, the text "free" and the gap between "a" and "b".
    panel, button, free, gap = "screen 93% 45%", "screen 50% 45%", "screen 50% 90%", "screen 11% 90%"
    steps = ["press setup", "finger 1 down screen 60 80", f"finger 2 down {panel}", f"finger 2 up {panel}", f"finger 2 down {button}", f"finger 2 up {button}", "finger 2 down page", "finger 2 up page", f"finger 3 down {free}", f"finger 3 up {free}", f"finger 3 down {gap}", f"finger 3 up {gap}", "finger 1 up screen 60 80",
             f"finger 1 down {panel}", "finger 2 down screen 60 80", "finger 2 up screen 60 80", f"finger 1 up {panel}", "press show", "gate overlay"]
    app = App("game", steps, out, fingers)
    text = app.step(18)
    print("     " + text)
    # On iOS 26 a made finger presses no button of SwiftUI, also not beside the picture. So this shows only that both are the same.
    over, beside = app.step(6).endswith("showtap"), app.step(8).endswith("showpage")
    check(over == beside, f"a finger presses a button over the picture as one beside it: {over}, {beside}")
    check(not any(l.endswith(": not done") for l in app.lines), "each finger was made")
    got = [f.split()[1] for f in text.split("fingers ")[-1].split(" / ")]
    want = ["down", "down", "up", "down", "up", "up", "down", "up"]
    check([g.rstrip(".") for g in got] == want, f"the game gets the fingers on the picture, on a text and in the gap of a row, not those on the panel and the button: {got}")
    g = app.game(18)
    picture, s = app.shot("overlay"), g["scale"]
    # The panel: 40 by 24 points, 8 from the right and from the top of the safe area. Its blue is half over the red picture.
    r, _, b = picture.at((g["x"] + g["w"] - 8 - 20) * s, (g["top"] + 8 + 12) * s)
    check(90 < r < 150 and 90 < b < 160, f"the red picture shows through the panel: {r}, {b}")
    r, _, b = picture.at((g["x"] + g["w"] - 8 - 60) * s, (g["top"] + 8 + 12) * s)
    check(r > 150 and b < 60, f"beside the panel is the picture alone: {r}, {b}")
    open(os.path.join(app.gates, "overlay"), "w").close()
    app.wait("ios nav done")
    app.end()


def devices(out, fingers):
    want = {"facts": "audio assets saves glyphs shaping pads rumble touch", "labels": "", "files": "file 67 PNG 8x1 32", "none": "not found: none.png",
            "saves": "saves [slot 2] 2 left 0", "sound": "sound ", "text": "text 3 A yes space no AB yes pixels yes height yes AV closer yes", "font": "font added", "no font": "invalid: font: not a font"}
    moves = ["finger 1 down stick 4 4", "press show", "finger 2 down jump", "press show", "finger 1 up stick 4 4", "press show", "finger 2 up jump", "press show",
             "key 26 down", "press show", "key 26 up", "press show", "press post", "mark focus", "focus 0", "focus 1"]
    # The next step waits for the answer: the first sound opens the device, which can take seconds.
    until = [f"until {'on port' if b == 'sound' else text}" if text else "mark" for b, text in want.items()]
    steps = [s for b, u in zip(want, until) for s in ("press " + b, u)] + moves
    app = App("devices", steps, out, fingers)
    for i, (button, text) in enumerate(want.items()):
        got = app.step(2 * i + 2)
        check(got.endswith(text) if button != "sound" else "sound 1 on port" in got or "sound 2 on port" in got, f"{button}: {got[-120:]}")
    at = {m: 2 * len(want) + i + 1 for i, m in enumerate(moves)}
    shows = [2 * len(want) + i + 1 for i, m in enumerate(moves) if m == "press show"]
    texts = [app.step(k) for k in shows]
    for t in texts:
        print("     " + t[-170:])
    virtual = [int(v[1]) if (v := re.search(r"virtual (\d+) ", t)) else -1 for t in texts]
    check(virtual[:4] == [1 << 5, 1 << 5 | 1 << 3, 1 << 3, 0], f"the virtual buttons under one, two, one and no finger: {virtual[:4]}")
    check("W" in texts[4].split(";")[0].split("jump")[-1].split() and "W" not in texts[5].split(";")[0].split("jump")[-1].split(), "the key W is down, then up")
    check(all("focused" in t for t in texts), "the app has the focus")
    ring = [app.game(at[m])["ring"] for m in ("mark focus", "focus 0", "focus 1")]
    check("-" not in ring and "?" not in ring and ring[1] != ring[0] and ring[2] == ring[0], f"the game moves the focus: {ring}")
    app.wait("ios nav done")
    app.end()


def gpu(out, fingers):
    steps = ["press kinds", "mark", "press surface", "mark", "press hold", "press stop", "press probe", "press long", "press stop-long", "press after", "mark", "press textures", "mark", "mark"]
    app = App("gpu", steps, out)
    # The page keeps each line. The first shaders can take longer than one step.
    got = app.step(4)
    print("     " + got[-400:])
    check(KINDS in got, "the GPU kinds of the shared list")
    check(re.search(r"one surface; target invalid; \d+x\d+; framed", got) is not None, "surface: " + got[-60:])
    g, picture = app.game(4), app.shot("gradient")
    s = g["scale"]
    check(g["y"] >= g["top"] > 0, f"without --fullscreen the surface is under the status bar: y {g['y']}, safe area {g['top']}")
    a, b = picture.at((g["x"] + 2) * s, (g["y"] + 2) * s), picture.at((g["x"] + g["w"] - 3) * s, (g["y"] + g["h"] - 3) * s)
    check(a[0] < 60 and a[1] < 60 and b[0] > 190 and b[1] > 190 and all(90 < p[2] < 170 for p in (a, b)), f"the screen shows the gradient: {a} to {b}, taken {g['taken']}")
    got = app.step(11)
    check("holding | the task buffer is freed | long started | long canceled | after the cancel: 10,12" in got, "owners and cancel: " + got[-120:])
    got = app.step(14)
    # What Metal of the simulator has not is reported, not hidden.
    print("     textures: " + got.split(" | ")[-1])
    app.end()


def kill(out, fingers):
    for i in range(5):
        app = App("game", ["press keep"] + ["mark"] * 20, out)
        app.wait(r"texts=.*keeping|ios nav 1 ")
        time.sleep(random.uniform(0.1, 1.2))
        os.kill(app.pid(), signal.SIGKILL)
        app.process.wait(20)
        app = App("game", ["press kept"], out)
        got = app.step(1)
        check(got.endswith("whole"), f"a save after the end of the process {i + 1}: {got[-40:]}")
        app.end()


def held(app, gate, *names):
    """The pictures at the step `gate`, while the steps of the app wait."""
    app.wait(rf"\[host\] ios nav soon \d+ gate {gate}: waits", 150)
    return [app.shot(n) for n in names]


def moving(app, gate, first):
    """New pictures come while the steps wait at the gate. A picture that stands still has no other point."""
    n, share = 0, 0.0
    while n < 12 and share < 0.0005:
        n, share = n + 1, app.shot(gate).unlike(first)
    check(share >= 0.0005, f"{gate}: the picture moves: {share:.2%} of it after {n} more screenshots")
    return share


def leave(app, gate):
    open(f"{app.gates}/{gate}", "w").close()


def hide(app):
    """Another app comes to the front for some seconds."""
    at = app.lines.index(app.wait(r"ios nav soon \d+ hide: waits", 150))
    simctl("launch", "booted", "com.apple.Preferences")
    check(bool(app.wait(r"\[host\] hidden: frames=", 60, at)), "the app is hidden")
    time.sleep(3)
    simctl("launch", "booted", app.id)
    check(bool(app.wait(r"\[host\] active: frames=", 60, at)), "the app is active again")


def sounds(app, steps):
    for k in [i + 1 for i, s in enumerate(steps) if s == "sound"]:
        l = app.wait(rf"\[host\] ios sound {k}: ", 150)
        m = re.search(r"frames (-?\d+) peak ([\d.e-]+)", l)
        check(bool(m) and int(m[1]) > 0 and float(m[2]) > 0.001, f"the device plays a sound {'after the return' if k > steps.index('hide') else 'in the game'}: {l}")


def finish(app, steps):
    app.wait("ios nav done", 150)
    late = [l for l in app.lines if "not done" in l]
    check(not late, f"each step was done: {late}")
    text = app.step(len(steps))
    check("failed" not in text, f"the page tells no failure: {text}")
    for l in [l for l in app.lines if re.search(r"gpu|wgpu|Metal|unsupported", l)][:20]:
        print("     " + l[:300])
    print("     " + next(l for l in reversed(app.lines) if "[host] ios game" in l))
    app.end()


def tone(out, fingers):
    """The two sounds of the test game, with a gain of 0.1."""
    steps = ["press setup", "press sound", "until showsound", "mark", "sound", "press show", "mark end"]
    app = App("game", steps, out, fingers)
    l = app.wait(r"\[host\] ios sound 5: ", 150)
    m = re.search(r"frames (-?\d+) peak ([\d.e-]+)", l)
    check(bool(m) and int(m[1]) > 0 and 0.001 < float(m[2]) < 0.5, f"the device plays the sounds: {l}")
    finish(app, steps)


def dots(out, fingers):
    # The first finger is the stick, the second one shoots, the third one is on the pause sign.
    steps = ["gone …", "until Play", "gate title", "press Play", "gone Play", "finger 1 down dots 20% 60%", "finger 1 move dots 32% 60%", "finger 2 down dots 80% 60%",
             "gate play", "sound", "finger 2 up dots 80% 60%", "finger 1 up dots 32% 60%", "finger 3 down dots 94% 8%", "finger 3 up dots 94% 8%", "until Resume", "gate paused",
             "press Resume", "gone Resume", "hide", "gate back", "sound", "mark end"]
    app = App("dots", steps, out, fingers)
    title, = held(app, "title", "title-start")
    check(title.colours() > 8, f"the title is drawn: {title.colours()} colours")
    leave(app, "title")
    play, = held(app, "play", "play-start")
    check(play.colours() > 12, f"the game is drawn: {play.colours()} colours, {play.unlike(title):.1%} other than the title")
    moving(app, "play", play)
    leave(app, "play")
    held(app, "paused", "paused")
    check("Resume" in app.step(15), "a finger on the pause sign stops the game: the page has Resume")
    leave(app, "paused")
    hide(app)
    back, = held(app, "back", "back-start")
    check(back.colours() > 12, f"the game is drawn after the return: {back.colours()} colours")
    moving(app, "back", back)
    leave(app, "back")
    sounds(app, steps)
    finish(app, steps)


def cove(out, fingers):
    # The first finger is the stick (the knight walks away from the camera), the second one turns the camera.
    steps = ["gone loading", "gate start", "sound", "finger 1 down cove 20% 60%", "finger 1 move cove 20% 35%", "gate walked", "finger 1 up cove 20% 35%",
             "finger 2 down cove 60% 30%", "finger 2 move cove 70% 30%", "finger 2 move cove 80% 30%", "gate looked", "finger 2 up cove 80% 30%",
             "press Save", "until bytes", "press Load", "until loaded", "hide", "gate back", "sound", "mark end"]
    app = App("cove", steps, out, fingers)
    start, = held(app, "start", "start-start")
    check(start.colours() > 50, f"the world is drawn: {start.colours()} colours")
    idle = moving(app, "start", start)
    leave(app, "start")
    walked, = held(app, "walked", "walked")
    leave(app, "walked")
    looked, = held(app, "looked", "looked")
    leave(app, "looked")
    for what, a, b in (("the stick moves the knight", start, walked), ("a drag turns the camera", walked, looked)):
        check(b.unlike(a) > max(0.1, 2 * idle), f"{what}: {b.unlike(a):.1%} of the picture is another, {idle:.1%} with no finger")
    hide(app)
    back, = held(app, "back", "back-start")
    check(back.colours() > 50, f"the world is drawn after the return: {back.colours()} colours")
    moving(app, "back", back)
    leave(app, "back")
    check(re.search(r"saved \d+ bytes", app.step(14)) is not None, f"the game is saved: {app.step(14)[-60:]}")
    check("loaded" in app.step(16), "the save is loaded")
    sounds(app, steps)
    finish(app, steps)


name, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
{"game": game, "devices": devices, "gpu": gpu, "kill": kill, "tone": tone, "dots": dots, "cove": cove}[name](out, sys.argv[3] if len(sys.argv) > 3 else None)
print(f"game_check: {name}: " + (f"{len(failures)} failures" if failures else "pass"))
sys.exit(1 if failures else 0)
