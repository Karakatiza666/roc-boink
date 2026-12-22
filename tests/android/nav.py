#!/usr/bin/env python3
"""The system Back of a routed Android app on a device (docs/MOBILE_NAVIGATION_DESIGN.md 6.4, row NV3).

  nav.py SERIAL APK [ITEM...]   (device.py runs the same items as the group nav)

APK is the debug APK of examples/android/routes (scripts/android-device.sh builds it as routes.apk). ITEM: one of
ITEMS (default: all). Each item prints PASS or FAIL; the exit code is 1 when one failed. The app is uninstalled and the
duration scale and the rotation are put back at the end.

The app: a home page, and a post page with a text field, a leave guard on its draft (`<boink:leave>`) and the buttons
open, like, next, up, stay and leave. The open pages are the screens of a native stack, all mounted. What shows is read
from the probe, not from pixels: `screens` (the live screens, the last one on top), `shown` (those that the container
composes) and the mirror. Back is the system key (`adb shell input keyevent KEYCODE_BACK`); a swipe is the system's back
gesture from the left edge (the items that swipe need gesture navigation). The item deep prints the size of the process
and the time of one write at a stack of 2 and of 20 screens (docs/MOBILE_NAVIGATION_DESIGN.md D4).

To add an item: a method `t_NAME` of Run and its name in ITEMS and in tests/android/device.py (NAV_ITEMS).
"""
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))


def load(name, path):
    import importlib.util
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, path))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


device = sys.modules.get("device") or load("device", "device.py")
Fail = device.Fail
PKG = device.PKG
ITEMS = ["back", "root", "held", "double", "exit", "rotation", "kill", "restore", "bar", "swipe", "cancel", "guardswipe", "pushswipe", "pane", "link", "deep"]
SCALE = "animator_duration_scale"


class Run:
    def __init__(self, d, rotator=None):
        self.d = d
        # The rotation helpers of device.py (they remember the settings that they change).
        self.rotator = rotator or device.Run("emulator", d.serial, "", [])
        self.rotator.d = d
        self.scale = None
        self.size = None
        self.down = False

    # ------------------------------------------------------------ helpers

    def screens_of(self, tree):
        """The `screen` elements of a state tree, in order; a node is [id, block, kind, name, attrs, kids]."""
        _, _, kind, name, _, kids = tree
        if kind == 0 and name == "screen":
            return [tree]
        return [x for k in kids for x in self.screens_of(k)]

    def settled(self, m):
        """The top screen of the probe answer [m] when the stack is at rest (no screen leaves, only the top one is composed), else None."""
        all_ = self.screens_of(m["state"]["tree"])
        live = m["screens"]
        if not live or len(all_) != len(live) or m["shown"] != live[-1:]:
            return None
        return next((x for x in all_ if x[0] == live[-1]), None)

    def top(self):
        """The top screen, also in a transition."""
        m = self.d.probe()
        return next((x for x in self.screens_of(m["state"]["tree"]) if m["screens"] and x[0] == m["screens"][-1]), None)

    def labels(self):
        """The texts of the screen on top."""
        x = self.top()
        return device.labels(x) if x else []

    def draft(self):
        v = device.attrs(self.top(), "text-field")
        return v[0].get("value") if v else None

    def wait_labels(self, pred, what, timeout=8):
        end = time.time() + timeout
        while True:
            got = self.labels()
            if pred(got):
                return got
            if time.time() > end:
                raise Fail(f"{what}: the texts of the top screen are {got}")
            time.sleep(0.3)

    def at(self, url, what, depth=None, timeout=8):
        """The page of url `url` is the top screen, the stack is at rest, and it has `depth` screens (when given)."""
        end = time.time() + timeout
        while True:
            m = self.d.probe()
            x = self.settled(m)
            got = device.labels(x) if x else []
            if any(t.endswith(" url " + url) for t in got) and (depth is None or len(m["screens"]) == depth):
                return got
            if time.time() > end:
                raise Fail(f"{what}: expected {url} (depth {depth}): screens {m['screens']}, shown {m['shown']}, top texts {got}")
            time.sleep(0.3)

    def foreground(self):
        out = self.d.sh("dumpsys activity activities | grep -E 'topResumedActivity|ResumedActivity:'", check=False)
        return PKG in out

    def left(self, what):
        """The app is in the background (the system took the Back), and its process lives."""
        end = time.time() + 5
        while self.foreground():
            if time.time() > end:
                raise Fail(f"{what}: the app is still resumed")
            time.sleep(0.3)

    def start(self):
        self.d.launch(cold=True)
        self.at("/", "start")
        return self.d.pid()

    def type_draft(self, s):
        self.d.tap(cls="android.widget.EditText", settle=0.8)
        self.d.text(s)
        self.wait_labels(lambda t: True, "typed")
        end = time.time() + 5
        while time.time() < end:
            if self.draft() == s:
                self.hide_keyboard()
                return
            time.sleep(0.3)
        raise Fail("the draft is not " + repr(s))

    def hide_keyboard(self):
        """The first Back of a user with the keyboard open closes the keyboard: it is the system's, not the router's."""
        if self.d.ime_shown():
            self.d.key("KEYCODE_BACK")
            time.sleep(0.5)
            if self.d.ime_shown():
                raise Fail("the keyboard stays after Back")

    def question(self, t):
        return any(x.startswith("discard the draft? held ") for x in t)

    def set_scale(self, v):
        if self.scale is None:
            self.scale = self.d.sh(f"settings get global {SCALE}").strip()
        self.d.sh(f"settings put global {SCALE} {v}")

    def restore_scale(self):
        if self.scale is None:
            return
        s, self.scale = self.scale, None
        if s in ("null", ""):
            self.d.sh(f"settings delete global {SCALE}", check=False)
        else:
            self.d.sh(f"settings put global {SCALE} {s}", check=False)

    # The back gesture from the left edge, in steps, so that the finger can be held.

    def touch(self, *steps):
        """Each step is (DOWN | MOVE | UP, fraction of the width); the finger is at half the height."""
        if self.size is None:
            w, h = self.d.sh("wm size").split()[-1].split("x")
            self.size = int(w), int(h)
        w, h = self.size
        self.d.sh("; ".join(f"input motionevent {a} {max(1, int(w * x))} {h // 2}" for a, x in steps))
        self.down = steps[-1][0] != "UP"

    def lift(self):
        """An item that failed while it held the finger: lift it, or the next touches are part of that gesture."""
        if self.down:
            self.touch(("UP", 0))

    def hold(self):
        self.touch(("DOWN", 0), ("MOVE", 0.2), ("MOVE", 0.4), ("MOVE", 0.6))
        time.sleep(0.5)

    def swipe(self):
        self.hold()
        self.touch(("MOVE", 0.8), ("UP", 0.8))

    def bar(self):
        """(the texts of the screen, has the Back arrow of the bar) as the accessibility tree gives them."""
        ns = list(self.d.ui().iter("node"))
        return [n.get("text") for n in ns if n.get("text")], [n for n in ns if n.get("content-desc") == "Navigate up"]

    # ------------------------------------------------------------ items

    def t_back(self):
        """Back goes one entry back at each depth, and the page below is as it was: its state stayed."""
        pid = self.start()
        self.d.tap("open")
        self.at("/posts/1", "open")
        self.d.tap("like")
        self.wait_labels(lambda t: any("likes 1" in x for x in t), "like")
        self.d.tap("next")
        self.at("/posts/2", "next")
        self.d.key("KEYCODE_BACK")
        self.at("/posts/1", "Back from 2", depth=2)
        self.wait_labels(lambda t: any("likes 1" in x for x in t), "the state of the covered page")
        if not self.foreground():
            raise Fail("Back from depth 2 left the app")
        self.d.key("KEYCODE_BACK")
        self.at("/", "Back from 1", depth=1)
        self.wait_labels(lambda t: any("home opened 1 " in x for x in t), "the state of the home page")
        if not self.foreground() or self.d.pid() != pid:
            raise Fail("Back to the first entry left the app")
        self.d.no_crash(pid)
        return "2 -> 1 -> 0, the covered pages kept their state, the app stays in front"

    def t_root(self):
        """Back at the first entry leaves the app as Android does; the process and its state live."""
        pid = self.start()
        self.d.key("KEYCODE_BACK")
        self.left("Back at the first entry")
        if self.d.pid() != pid:
            raise Fail("Back at the first entry ended the process")
        self.d.launch()
        self.at("/", "relaunch")
        self.d.tap("open")
        self.at("/posts/1", "open after relaunch")
        self.d.no_crash(pid)
        return "background, same pid, the app takes input after the relaunch"

    def t_held(self):
        """A draft holds the Back: the app asks, Stay keeps the page and its draft, Back again asks again, Leave goes back."""
        pid = self.start()
        self.d.tap("open")
        self.at("/posts/1", "open")
        self.type_draft("x")
        self.d.key("KEYCODE_BACK")
        t = self.wait_labels(self.question, "the question after Back")
        if not any(x.endswith("pop /") for x in t):
            raise Fail(f"the question names no pop to /: {t}")
        self.at("/posts/1", "held")
        if not self.foreground():
            raise Fail("a held Back left the app")
        self.d.tap("stay")
        self.wait_labels(lambda t: not self.question(t), "Stay")
        if self.draft() != "x":
            raise Fail("Stay lost the draft")
        self.d.key("KEYCODE_BACK")
        self.wait_labels(self.question, "the question after the second Back")
        # A Back while the question shows asks again; it does not leave.
        self.d.key("KEYCODE_BACK")
        self.at("/posts/1", "Back while the question shows")
        if not self.foreground():
            raise Fail("a Back over the question left the app")
        self.d.tap("leave")
        self.at("/", "Leave")
        self.d.no_crash(pid)
        return "question, Stay (draft kept), question again, Back over it, Leave -> /"

    def t_double(self):
        """Two Backs in one command: two entries back; at the first entry the second goes to the system; a held one asks once."""
        pid = self.start()
        self.d.tap("open")
        self.d.tap("next")
        self.at("/posts/2", "next")
        self.d.sh("input keyevent KEYCODE_BACK KEYCODE_BACK")
        self.at("/", "two Backs from 2")
        if not self.foreground():
            raise Fail("two Backs from depth 2 left the app")
        self.d.tap("open")
        self.at("/posts/1", "open")
        self.d.sh("input keyevent KEYCODE_BACK KEYCODE_BACK")
        self.left("two Backs from depth 1: the second is the system's")
        if self.d.pid() != pid:
            raise Fail("the process ended")
        self.d.launch()
        self.at("/", "relaunch")
        self.d.tap("open")
        self.type_draft("y")
        self.d.sh("input keyevent KEYCODE_BACK KEYCODE_BACK")
        self.wait_labels(self.question, "two Backs over a draft")
        self.at("/posts/1", "two held Backs")
        if not self.foreground():
            raise Fail("two held Backs left the app")
        self.d.no_crash(pid)
        return "2 -> 0, 1 -> 0 -> system, a draft held both"

    def t_exit(self):
        """A Back while the page that was left still plays its exit (slow animations): the home comes back once, nothing is lost."""
        pid = self.start()
        try:
            self.set_scale(10)
            self.d.tap("open", settle=0.05)
            self.d.key("KEYCODE_BACK")
            time.sleep(4)
            self.set_scale(1)
            self.at("/", "Back in the exit")
            m = self.d.probe()
            if len(self.screens_of(m["state"]["tree"])) != 1:
                raise Fail(f"the home is not the one screen: {m['screens']}")
            self.d.tap("open")
            self.at("/posts/1", "open after the exit")
        finally:
            self.restore_scale()
        if not self.foreground():
            raise Fail("the app left")
        self.d.no_crash(pid)
        return "Back 50 ms into a 2 s exit: / once, then open works"

    def t_rotation(self):
        """Back after the screen turned: the new Activity takes the Back, also a held one."""
        pid = self.start()
        self.d.tap("open")
        self.at("/posts/1", "open")
        try:
            self.rotator.rotate(1)
            self.at("/posts/1", "after the turn")
            self.d.key("KEYCODE_BACK")
            self.at("/", "Back after the turn")
            if not self.foreground() or self.d.pid() != pid:
                raise Fail("Back after the turn left the app")
            self.d.tap("open")
            self.type_draft("z")
            self.d.key("KEYCODE_BACK")
            self.wait_labels(self.question, "the question in landscape")
            self.rotator.rotate(0)
            self.at("/posts/1", "back in portrait")
            self.d.key("KEYCODE_BACK")
            self.wait_labels(self.question, "the question after the second turn")
            self.d.tap("leave")
            self.at("/", "Leave")
        finally:
            self.rotator.restore_rotation()
        self.d.no_crash(pid)
        return "Back after a turn: one entry back; a held Back asks after each turn"

    def kill_and_start(self):
        """The system ends the process in the background; the launcher starts the same task again. Gives the new pid."""
        self.d.key("KEYCODE_HOME")
        time.sleep(1.5)
        pid = self.d.pid()
        self.d.sh(f"am kill {PKG}")
        end = time.time() + 5
        while self.d.pid() == pid and time.time() < end:
            time.sleep(0.3)
        if self.d.pid() == pid:
            raise Fail("am kill did not end the process")
        # The task is still there: the launcher's icon, or the recents, start the same Activity with its saved state.
        # Not `monkey`: it thaws the rotation at its end, so a locked screen turns again.
        self.d.sh(f"am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -f 0x10200000 -n {device.ACT}")
        return pid

    def t_kill(self):
        """The system ended the process in the background: the stack comes back, and Back goes through it to the first entry."""
        self.start()
        self.d.tap("open")
        self.d.tap("next")
        self.at("/posts/2", "next")
        pid = self.kill_and_start()
        self.at("/posts/2", "after the kill", depth=3, timeout=15)
        new = self.d.pid()
        if new == pid:
            raise Fail("the process was not new")
        self.d.key("KEYCODE_BACK")
        self.at("/posts/1", "Back after the kill")
        self.d.key("KEYCODE_BACK")
        self.at("/", "Back to the first entry after the kill")
        self.d.key("KEYCODE_BACK")
        self.left("Back at the first entry after the kill")
        self.d.no_crash(new)
        return "/posts/2 restored in a new process; Back goes 1, 0, then out"

    def t_restore(self):
        """A page that mounts with a draft (post 3) is in the stack: its guard does not hold the pushes of the restore, and holds again after it."""
        self.start()
        self.d.tap("open")
        self.d.tap("next")
        self.d.tap("next")
        self.at("/posts/3", "next, next", depth=4)
        # Post 3 opens with a draft. A push keeps the page, so its guard does not hold it.
        self.d.tap("next")
        self.at("/posts/4", "next over a draft", depth=5)
        pid = self.kill_and_start()
        self.at("/posts/4", "the whole stack after the kill: post 4 on top", depth=5, timeout=15)
        new = self.d.pid()
        if new == pid:
            raise Fail("the process was not new")
        self.d.key("KEYCODE_BACK")
        self.at("/posts/3", "Back from 4 after the restore", depth=4)
        # The draft of post 3 is there again: its guard holds the Back to post 2, and Stay keeps the page.
        self.d.key("KEYCODE_BACK")
        self.wait_labels(self.question, "the guard after the restore")
        self.at("/posts/3", "held Back after the restore", depth=4)
        self.d.tap("stay")
        self.at("/posts/3", "Stay", depth=4)
        self.d.no_crash(new)
        return "/posts/4 and the 4 screens below restored in a new process; the guard of post 3 holds the Back"

    def open_link(self, url):
        out = self.d.sh(f"am start -W -a android.intent.action.VIEW -d '{url}'")
        if "Status: ok" not in out:
            raise Fail(f"am start {url}: {out.strip()}")

    def t_link(self):
        """NV10: a link of the app's URL scheme (routes.apk has `boinkroutes`) opens its page with the pages above it below, when
        it starts the app and while the app runs; a guard of a screen that goes holds it; a link that is no plain URL is dropped."""
        self.d.sh(f"am force-stop {PKG}")
        self.open_link("boinkroutes://posts/7")
        self.at("/posts/7", "the link starts the app", depth=2, timeout=15)
        pid = self.d.pid()
        self.d.key("KEYCODE_BACK")
        self.at("/", "Back to the page above the link's", depth=1)
        self.d.tap("open")
        self.d.tap("next")
        self.at("/posts/2", "open, next", depth=3)
        self.open_link("boinkroutes://posts/9")
        self.at("/posts/9", "a link while the app runs", depth=2)
        self.d.key("KEYCODE_BACK")
        got = self.at("/", "Back after the link", depth=1)
        if not any("home opened 1 " in x for x in got):
            raise Fail(f"the first screen lost its state: {got}")
        self.open_link("boinkroutes://user@posts/3")
        self.at("/", "a link with a user is dropped", depth=1)
        self.d.tap("open")
        self.at("/posts/1", "open", depth=2)
        self.type_draft("abc")
        self.open_link("boinkroutes://posts/8")
        self.wait_labels(self.question, "the guard of the draft holds the link")
        self.at("/posts/1", "held link", depth=2)
        self.d.tap("leave")
        self.at("/posts/8", "leave, then the link", depth=2)
        self.d.no_crash(pid)
        return "/posts/7 started the app over /; a running link replaced the screens above /; a guard held one"

    def t_bar(self):
        """The bar: the title of each screen, the Back arrow on all but the first, and the arrow goes back."""
        pid = self.start()
        texts, up = self.bar()
        if "Home" not in texts or up:
            raise Fail(f"the bar of the first screen: {texts}, {len(up)} arrows")
        self.d.tap("open")
        self.at("/posts/1", "open")
        texts, up = self.bar()
        if "Post 1" not in texts or "Home" in texts or len(up) != 1:
            raise Fail(f"the bar of post 1: {texts}, {len(up)} arrows")
        x, y = self.d.center(up[0])
        self.d.sh(f"input tap {x} {y}")
        self.at("/", "the arrow of the bar", depth=1)
        self.d.no_crash(pid)
        return "Home with no arrow, Post 1 with one, the arrow pops"

    def t_swipe(self):
        """The back gesture from the edge pops one screen; on the first screen it leaves the app."""
        pid = self.start()
        self.d.tap("open")
        self.d.tap("like")
        self.d.tap("next")
        self.at("/posts/2", "next", depth=3)
        self.swipe()
        got = self.at("/posts/1", "swipe", depth=2)
        if not any("likes 1" in x for x in got):
            raise Fail(f"the page below lost its state: {got}")
        self.swipe()
        self.at("/", "second swipe", depth=1)
        self.swipe()
        self.left("a swipe on the first screen")
        if self.d.pid() != pid:
            raise Fail("the process ended")
        self.d.launch()
        self.at("/", "relaunch", depth=1)
        self.d.no_crash(pid)
        return "two swipes pop two screens, a third one leaves"

    def t_cancel(self):
        """A gesture that goes back to the edge: the page below showed during it, and nothing changed."""
        pid = self.start()
        self.d.tap("open")
        self.d.tap("like")
        self.at("/posts/1", "open", depth=2)
        self.hold()
        m = self.d.probe()
        if len(m["shown"]) != 2:
            raise Fail(f"no preview of the page below during the gesture: shown {m['shown']}")
        self.touch(("MOVE", 0.3), ("MOVE", 0.05), ("MOVE", 0), ("UP", 0))
        got = self.at("/posts/1", "cancelled swipe", depth=2)
        if not any("likes 1" in x for x in got):
            raise Fail(f"the page lost its state: {got}")
        self.d.no_crash(pid)
        return "preview during the gesture, the same screen and state after it"

    def t_guardswipe(self):
        """A screen with a draft shows no preview of the page below, and the completed gesture asks."""
        pid = self.start()
        self.d.tap("open")
        self.type_draft("x")
        self.at("/posts/1", "draft", depth=2)
        self.hold()
        m = self.d.probe()
        if len(m["shown"]) != 1 or m["back"] != 2:
            raise Fail(f"a preview under a guard: shown {m['shown']}, back {m['back']}")
        self.touch(("MOVE", 0.8), ("UP", 0.8))
        self.wait_labels(self.question, "the question after the swipe")
        self.at("/posts/1", "held swipe", depth=2)
        if self.draft() != "x":
            raise Fail("the draft is lost")
        self.d.tap("leave")
        self.at("/", "Leave", depth=1)
        self.d.no_crash(pid)
        return "no preview, the question, Leave -> /"

    def t_pushswipe(self):
        """A push while the finger holds a back gesture: the gesture belongs to the screen that was on top, so it pops nothing."""
        pid = self.start()
        self.d.tap("open")
        self.at("/posts/1", "open", depth=2)
        # The probe clicks `next` in the app 2.5 s from now, while the finger is down.
        self.d.seq += 1
        play = self.d.seq
        self.d.sh(f"am start -n {device.ACT} --es boink.probe play --ei boink.seq {self.d.seq} --es boink.script 'wait 2500;click next'")
        time.sleep(0.8)
        self.hold()
        # No other probe before the script answered: its answer would replace theirs.
        end = time.time() + 15
        while f'"seq":{play},' not in self.d.sh(f"run-as {PKG} cat files/probe.json", check=False):
            if time.time() > end:
                raise Fail("the script of the probe did not answer")
            time.sleep(0.2)
        self.wait_labels(lambda t: any(x.endswith(" url /posts/2") for x in t), "the push during the gesture")
        self.touch(("MOVE", 0.8), ("UP", 0.8))
        time.sleep(1.5)
        self.at("/posts/2", "after the release", depth=3)
        self.d.key("KEYCODE_BACK")
        self.at("/posts/1", "Back after it", depth=2)
        self.d.no_crash(pid)
        return "the pushed screen stays after the release, one Back pops it"

    def t_pane(self):
        """The screen reader gets the title of the screen on top as its pane title, and no covered one."""
        pid = self.start()

        def panes(want, what):
            end = time.time() + 8
            while True:
                got = self.d.probe("a11y")["panes"]
                if [x for x in got if x == "Home" or x.startswith("Post ")] == [want]:
                    return
                if time.time() > end:
                    raise Fail(f"{what}: the pane titles are {got}")
                time.sleep(0.3)

        panes("Home", "start")
        self.d.tap("open")
        self.at("/posts/1", "open")
        panes("Post 1", "open")
        self.d.key("KEYCODE_BACK")
        self.at("/", "Back")
        panes("Home", "Back")
        self.d.no_crash(pid)
        return "Home, Post 1, Home: one pane title at a time"

    def pss(self):
        """The PSS of the process in MB."""
        for line in self.d.sh(f"dumpsys meminfo {PKG}").splitlines():
            f = line.split()
            if f[:2] == ["TOTAL", "PSS:"]:
                return int(f[2]) / 1024
        raise Fail("dumpsys meminfo gives no TOTAL PSS")

    def write_ms(self, n=20):
        """The median time from a click on `like` of the top screen to the applied turn, in ms."""
        m = self.d.probe("play --es boink.script '" + ";".join(["click like", "wait 250"] * n) + "'")
        ms, start = [], None
        for row in m["trace"]:
            if row[1] == "step":
                start = row[0]
            elif row[1] == "turn" and start is not None:
                ms.append((row[0] - start) / 1000)
                start = None
            elif row[1] == "error":
                raise Fail(f"probe: {row[2]}")
        if len(ms) != n:
            raise Fail(f"{len(ms)} turns for {n} clicks")
        return sorted(ms)[n // 2]

    def t_deep(self):
        """A stack 20 deep: each screen stays mounted, only the top one is composed, a write and a Back work, and the pops go to the first."""
        pid = self.start()
        self.d.tap("open")
        self.at("/posts/1", "open", depth=2)
        shallow = self.pss(), self.write_ms()
        for i in range(2, 20):
            self.d.tap("next", settle=0.6)
        self.at("/posts/19", "18 more pushes", depth=20, timeout=20)
        deep = self.pss(), self.write_ms()
        self.wait_labels(lambda t: any("likes 20 " in x for x in t), "20 writes in the top screen")
        for i in range(18, -1, -1):
            self.d.key("KEYCODE_BACK")
            # A page with a draft holds the Back: post 3 (from `init`) and each page that a write made dirty.
            if self.question(self.labels()):
                self.d.tap("leave")
            self.at(f"/posts/{i}" if i else "/", f"Back to depth {i + 1}", depth=i + 1)
        self.d.no_crash(pid)
        return (f"20 screens and back; 2 screens: {shallow[0]:.0f} MB PSS, {shallow[1]:.1f} ms a write; "
                f"20 screens: {deep[0]:.0f} MB, {deep[1]:.1f} ms")

    # ------------------------------------------------------------ run

    def end(self):
        self.restore_scale()
        try:
            self.rotator.restore_rotation()
        except Fail:
            pass

    def item(self, name):
        try:
            return getattr(self, "t_" + name)()
        finally:
            self.lift()
            self.restore_scale()


def main():
    if len(sys.argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    serial, apk = sys.argv[1], sys.argv[2]
    items = sys.argv[3:] or ITEMS
    d = device.Device(serial)
    run = Run(d)
    d.adb("install", "-r", "-t", apk, timeout=300)
    d.adb("logcat", "-b", "all", "-c")
    failed = 0
    try:
        for name in items:
            t0 = time.time()
            try:
                note = run.item(name)
                print(f"[android-nav] {name}: PASS ({note}; {time.time() - t0:.0f} s)", flush=True)
            except (Fail, OSError) as e:
                failed += 1
                print(f"[android-nav] {name}: FAIL ({e})", flush=True)
    finally:
        run.end()
        d.adb("uninstall", PKG, check=False)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
