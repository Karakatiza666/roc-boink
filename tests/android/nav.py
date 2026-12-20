#!/usr/bin/env python3
"""The system Back of a routed Android app on a device (docs/MOBILE_NAVIGATION_DESIGN.md 6.4, row NV3).

  nav.py SERIAL APK [ITEM...]   (device.py runs the same items as the group nav)

APK is the debug APK of examples/android/routes_tpl (scripts/android-device.sh builds it as routes.apk). ITEM: one of
ITEMS (default: all). Each item prints PASS or FAIL; the exit code is 1 when one failed. The app is uninstalled and the
duration scale and the rotation are put back at the end.

The app: a home page, and a post page with a text field, a leave guard on its draft (`<boink:leave>`) and the buttons
open, like, next, up, stay and leave. Back is the system key (`adb shell input keyevent KEYCODE_BACK`); what shows is read
from the mirror (the probe), not from pixels.

To add an item: a method `t_NAME` of Run and its name in ITEMS and in tests/android/device.py (ITEMS, GROUPS).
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
ITEMS = ["back", "root", "held", "double", "exit", "rotation", "kill", "restore"]
SCALE = "animator_duration_scale"


class Run:
    def __init__(self, d, rotator=None):
        self.d = d
        # The rotation helpers of device.py (they remember the settings that they change).
        self.rotator = rotator or device.Run("emulator", d.serial, "", [])
        self.rotator.d = d
        self.scale = None

    # ------------------------------------------------------------ helpers

    def labels(self):
        return device.labels(self.d.state()["tree"])

    def wait_labels(self, pred, what, timeout=8):
        end = time.time() + timeout
        while True:
            got = self.labels()
            if pred(got):
                return got
            if time.time() > end:
                raise Fail(f"{what}: the texts are {got}")
            time.sleep(0.3)

    def at(self, url, what, timeout=8):
        """The one page of url `url` is shown: its text names the URL, and no other page text is there."""
        def one(t):
            pages = [x for x in t if " url " in x]
            return len(pages) == 1 and pages[0].endswith(" url " + url)
        return self.wait_labels(one, f"{what}: expected {url}", timeout)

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
            v = device.attrs(self.d.state()["tree"], "text-field")
            if v and v[0].get("value") == s:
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

    # ------------------------------------------------------------ items

    def t_back(self):
        """Back goes one entry back at each depth, and the page that comes is made again."""
        pid = self.start()
        self.d.tap("open")
        self.at("/posts/1", "open")
        self.d.tap("like")
        self.wait_labels(lambda t: any("likes 1" in x for x in t), "like")
        self.d.tap("next")
        self.at("/posts/2", "next")
        self.d.key("KEYCODE_BACK")
        self.at("/posts/1", "Back from 2")
        if not self.foreground():
            raise Fail("Back from depth 2 left the app")
        self.d.key("KEYCODE_BACK")
        self.at("/", "Back from 1")
        if not self.foreground() or self.d.pid() != pid:
            raise Fail("Back to the first entry left the app")
        self.d.no_crash(pid)
        return "2 -> 1 -> 0, the app stays in front"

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
        if device.attrs(self.d.state()["tree"], "text-field")[0].get("value") != "x":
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
            t = self.labels()
            if sum(1 for x in t if x.startswith("home opened")) != 1:
                raise Fail(f"the home is not there once: {t}")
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
        self.d.sh(f"monkey -p {PKG} -c android.intent.category.LAUNCHER 1")
        return pid

    def t_kill(self):
        """The system ended the process in the background: the stack comes back, and Back goes through it to the first entry."""
        self.start()
        self.d.tap("open")
        self.d.tap("next")
        self.at("/posts/2", "next")
        pid = self.kill_and_start()
        self.at("/posts/2", "after the kill", timeout=15)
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
        """A page that mounts with a draft (post 3) is in the stack: its guard does not hold the next push of the restore, and holds again after it."""
        self.start()
        self.d.tap("open")
        self.d.tap("next")
        self.d.tap("next")
        self.at("/posts/3", "next, next")
        # Post 3 opens with a draft: its guard holds the push to post 4 until the user leaves.
        self.d.tap("next")
        self.wait_labels(self.question, "the question of post 3")
        self.d.tap("leave")
        self.at("/posts/4", "leave post 3")
        pid = self.kill_and_start()
        self.at("/posts/4", "the whole stack after the kill: post 4 on top", timeout=15)
        new = self.d.pid()
        if new == pid:
            raise Fail("the process was not new")
        self.d.key("KEYCODE_BACK")
        self.at("/posts/3", "Back from 4 after the restore")
        # The draft of post 3 is there again: its guard holds the Back to post 2, and Stay keeps the page.
        self.d.key("KEYCODE_BACK")
        self.wait_labels(self.question, "the guard after the restore")
        self.at("/posts/3", "held Back after the restore")
        self.d.tap("stay")
        self.at("/posts/3", "Stay")
        self.d.no_crash(new)
        return "/posts/4 restored in a new process under the guard of post 3; the guard holds the next Back"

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
