#!/usr/bin/env python3
"""Sheets and covers of a routed Android app on a device (docs/MOBILE_NAVIGATION_DESIGN.md 4.6, row NV8).

  sheets.py SERIAL APK [ITEM...]   (device.py runs the same items as the group sheet)

APK is the debug APK of examples/android/sheets (scripts/android-device.sh builds it as sheets.apk). ITEM: one of ITEMS
(default: all). Each item prints PASS or FAIL; the exit code is 1 when one failed.

The app: a home page with the buttons write (a half sheet with a leave guard on its draft), photo (a full sheet), about
(a cover) and post (a push). A sheet or a cover is a window of its own over the stack; each is one group of screens
(rule M1). What is open is read from the probe (`screens`, `shown`, the `present` of each screen); where it is on the
display is read from the UI tree of all windows. After each close the log must have no made-up end of a screen exit
(rule M4: the container reports the end of the hide).

To add an item: a method `t_NAME` of Run and its name in ITEMS and in tests/android/device.py (SHEET_ITEMS).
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
nav = sys.modules.get("nav") or load("nav", "nav.py")
Fail = device.Fail
PKG = device.PKG
ITEMS = ["open", "back", "drag", "scrim", "close", "guard", "inner", "expand", "cover", "rotation"]
RESERVE = "nav: the end of a screen transition was not reported"


class Run(nav.Run):
    # ------------------------------------------------------------ helpers

    def present(self, x):
        return x[4].get("present", "push")

    def groups(self, live):
        """The live screens (state trees) cut before each sheet or cover, except the first (M1)."""
        out = []
        for i, x in enumerate(live):
            if i == 0 or self.present(x) != "push":
                out.append([])
            out[-1].append(x)
        return out

    def at(self, url, what, depth=None, timeout=8):
        """The page of `url` is on top, no screen leaves, and the container composes the top screen of each group."""
        end = time.time() + timeout
        while True:
            m = self.d.probe()
            all_ = self.screens_of(m["state"]["tree"])
            live = [x for i in m["screens"] for x in all_ if x[0] == i]
            ok = live and len(all_) == len(live) and sorted(m["shown"]) == sorted(g[-1][0] for g in self.groups(live))
            got = device.labels(live[-1]) if live else []
            if ok and any(t.endswith(" url " + url) for t in got) and (depth is None or len(live) == depth):
                return got
            if time.time() > end:
                raise Fail(f"{what}: expected {url} (depth {depth}): screens {m['screens']}, shown {m['shown']}, top texts {got}")
            time.sleep(0.3)

    def node(self, text, what, timeout=5):
        """The node of the UI tree of all windows that has this text, or that ends with it."""
        end = time.time() + timeout
        while True:
            ns = [n for n in self.d.ui_windows().iter("node") if (n.get("text") or "").endswith(text) or n.get("content-desc") == text]
            if ns:
                return ns[0]
            if time.time() > end:
                raise Fail(f"{what}: no node {text!r} on the display")
            time.sleep(0.4)

    def tap_node(self, text, what):
        x, y = self.d.center(self.node(text, what))
        self.d.sh(f"input tap {x} {y}")
        time.sleep(0.4)

    def size_of(self):
        if self.size is None:
            w, h = self.d.sh("wm size").split()[-1].split("x")
            self.size = int(w), int(h)
        return self.size

    def drag_down(self, text, what):
        """A drag from the node with this text to the bottom of the display."""
        x, y = self.d.center(self.node(text, what))
        _, h = self.size_of()
        self.d.sh(f"input swipe {x} {y} {x} {int(h * 0.97)} 250")
        time.sleep(0.6)

    def no_reserve(self, what):
        if RESERVE in self.d.logcat("-s", "Boink"):
            raise Fail(f"{what}: the end of a screen exit was made up (no report of the container)")

    def start(self):
        self.d.adb("logcat", "-b", "all", "-c")
        self.d.launch(cold=True)
        self.at("/", "start", depth=1)
        return self.d.pid()

    def home(self, what, opened=None):
        got = self.at("/", what, depth=1)
        if opened is not None and not any(t == f"home opened {opened} url /" for t in got):
            raise Fail(f"{what}: the home lost its state: {got}")
        self.no_reserve(what)

    # ------------------------------------------------------------ items

    def t_open(self):
        """write opens a half sheet over the home: two groups; the container composes the home under the sheet's window."""
        self.start()
        self.tap_node("write", "write")
        self.at("/compose", "write", depth=2)
        m = self.d.probe()
        top = self.screens_of(m["state"]["tree"])[-1]
        if self.present(top) != "half-sheet":
            raise Fail(f"the screen of compose has present {self.present(top)!r}")
        self.node("compose url /compose", "the sheet")
        _, h = self.size_of()
        y = self.d.center(self.node("compose url /compose", "the sheet"))[1]
        if y < h * 0.35:
            raise Fail(f"a half sheet opens at half the height: its first text is at y {y} of {h}")
        return f"screens {m['screens']}, shown {m['shown']}, the sheet's text at y {y} of {h}"

    def t_back(self):
        """Back on the first screen of a sheet closes it (one pop); the home keeps its state; the hide reports its end."""
        self.start()
        self.tap_node("write", "write")
        self.at("/compose", "write", depth=2)
        self.d.key("KEYCODE_BACK")
        self.home("Back", opened=1)
        return "closed by Back"

    def t_drag(self):
        """A drag down closes a full sheet: the router pops it in the same call."""
        self.start()
        self.tap_node("photo", "photo")
        self.at("/photo", "photo", depth=2)
        _, h = self.size_of()
        y = self.d.center(self.node("photo url /photo", "the sheet"))[1]
        if y > h * 0.35:
            raise Fail(f"a full sheet opens at the full height: its first text is at y {y} of {h}")
        self.drag_down("photo url /photo", "the sheet")
        self.home("drag down")
        return f"the sheet's text at y {y} of {h}; closed by a drag"

    def t_scrim(self):
        """A tap on the scrim above a half sheet closes it."""
        self.start()
        self.tap_node("write", "write")
        self.at("/compose", "write", depth=2)
        w, h = self.size_of()
        self.d.sh(f"input tap {w // 2} {int(h * 0.12)}")
        self.home("scrim", opened=1)
        return "closed by the scrim"

    def t_close(self):
        """The close button (an X) of the bar of a sheet's first screen closes it."""
        self.start()
        self.tap_node("photo", "photo")
        self.at("/photo", "photo", depth=2)
        self.tap_node("Close", "the close of the bar")
        self.home("Close")
        return "closed by the X of the bar"

    def t_guard(self):
        """A draft holds each close of the sheet: Back and a drag give the question and the sheet stays; leave closes it."""
        self.start()
        self.tap_node("write", "write")
        self.at("/compose", "write", depth=2)
        self.type_draft("x")
        self.d.key("KEYCODE_BACK")
        self.wait_labels(self.question, "Back under the guard")
        self.at("/compose", "held Back", depth=2)
        self.tap_node("stay", "stay")
        self.wait_labels(lambda t: not self.question(t), "stay")
        self.drag_down("compose url /compose", "the sheet")
        self.wait_labels(self.question, "a drag under the guard")
        self.at("/compose", "held drag", depth=2)
        self.node("compose url /compose", "the sheet after a held drag")
        self.tap_node("leave", "leave")
        self.home("leave", opened=1)
        return "Back and a drag held, leave closed the sheet"

    def t_inner(self):
        """A push from a sheet goes into the sheet's own stack; Back pops in the sheet, then closes it."""
        self.start()
        self.tap_node("write", "write")
        self.at("/compose", "write", depth=2)
        self.tap_node("more", "more")
        self.at("/posts/9", "more", depth=3)
        m = self.d.probe()
        live = [x for i in m["screens"] for x in self.screens_of(m["state"]["tree"]) if x[0] == i]
        sizes = [len(g) for g in self.groups(live)]
        if sizes != [1, 2]:
            raise Fail(f"the groups are {sizes}, not [1, 2]")
        self.node("post 9 likes 0 url /posts/9", "the post in the sheet")
        self.d.key("KEYCODE_BACK")
        self.at("/compose", "Back in the sheet", depth=2)
        self.node("compose url /compose", "the sheet after the pop")
        self.d.key("KEYCODE_BACK")
        self.home("Back from the sheet", opened=1)
        return "push and pop inside the sheet, then close"

    def t_expand(self):
        """A half sheet goes up to the full height with a drag up, and stays open."""
        self.start()
        self.tap_node("write", "write")
        self.at("/compose", "write", depth=2)
        _, h = self.size_of()
        x, y = self.d.center(self.node("compose url /compose", "the sheet"))
        self.d.sh(f"input swipe {x} {y} {x} {int(h * 0.05)} 300")
        time.sleep(0.8)
        y2 = self.d.center(self.node("compose url /compose", "the sheet after the drag"))[1]
        if y2 > h * 0.3:
            raise Fail(f"the sheet did not go up: its text at y {y} then {y2} of {h}")
        self.at("/compose", "expanded", depth=2)
        self.d.key("KEYCODE_BACK")
        self.home("Back", opened=1)
        return f"text at y {y} then {y2} of {h}"

    def t_cover(self):
        """A cover takes the window and has a close; done (`Router.go!(-1)`) and Back close it."""
        self.start()
        self.tap_node("about", "about")
        self.at("/about", "about", depth=2)
        self.node("Close", "the close of the cover's bar")
        x, y = self.d.center(self.node("about url /about", "the cover"))
        _, h = self.size_of()
        if y > h * 0.4:
            raise Fail(f"the cover is not at the top: its text at y {y} of {h}")
        self.tap_node("done", "done")
        self.home("done")
        self.tap_node("about", "about again")
        self.at("/about", "about again", depth=2)
        self.d.key("KEYCODE_BACK")
        self.home("Back")
        return "closed by done and by Back"

    def t_rotation(self):
        """A rotation keeps the sheet open with its draft."""
        self.start()
        self.tap_node("write", "write")
        self.at("/compose", "write", depth=2)
        self.type_draft("y")
        self.rotator.rotate(1)
        try:
            self.at("/compose", "rotated", depth=2)
            self.node("compose url /compose", "the sheet after the rotation")
            if self.draft() != "y":
                raise Fail(f"the draft is {self.draft()!r} after the rotation")
        finally:
            self.rotator.restore_rotation()
        self.at("/compose", "rotated back", depth=2)
        self.tap_node("clear", "clear")
        self.wait_labels(lambda t: True, "clear")
        if self.draft() != "":
            raise Fail("clear did not empty the draft")
        self.d.key("KEYCODE_BACK")
        self.home("Back after clear", opened=1)
        return "sheet and draft kept"


def main():
    if len(sys.argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    serial, apk = sys.argv[1], sys.argv[2]
    items = sys.argv[3:] or ITEMS
    d = device.Device(serial)
    run = Run(d)
    d.adb("install", "-r", "-t", apk, timeout=300)
    failed = 0
    try:
        for name in items:
            t0 = time.time()
            try:
                note = run.item(name)
                print(f"[android-sheets] {name}: PASS ({note}; {time.time() - t0:.0f} s)", flush=True)
            except (Fail, OSError) as e:
                failed += 1
                print(f"[android-sheets] {name}: FAIL ({e})", flush=True)
    finally:
        run.end()
        d.adb("uninstall", PKG, check=False)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
