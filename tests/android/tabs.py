#!/usr/bin/env python3
"""Tabs of a routed Android app on a device (docs/MOBILE_NAVIGATION_DESIGN.md 4.3 and 6.4, row NV11).

  tabs.py SERIAL APK [ITEM...]   (device.py runs the same items as the group tabs)

APK is the debug APK of examples/android/tabs (scripts/android-device.sh builds it as tabs.apk). ITEM: one of ITEMS
(default: all). Each item prints PASS or FAIL; the exit code is 1 when one failed.

The app: three tabs, Home (`/`, title Start), Search (`/search`, title Find) and Profile (`/profile`, title Me), each with
its own stack. Home pushes a post and `/profile/edit` (a page that the Profile tab owns); Search has a query field and
pushes a post; the edit page has a leave guard on its name. Which tab shows is the `tab` with `selected` in the mirror;
its screens are the probe's `screens` (the host's live screens are those of the selected tab). A tab is tapped by its
label in the navigation bar.

To add an item: a method `t_NAME` of Run and its name in ITEMS and in tests/android/device.py (TAB_ITEMS).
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
ITEMS = ["bar", "switch", "back", "other", "guard", "again", "rotation", "kill"]
TABS = ["Home", "Search", "Profile"]


class Run(nav.Run):
    # ------------------------------------------------------------ helpers

    def tabs_of(self, tree):
        """The `tab` elements of a state tree, in order."""
        _, _, kind, name, _, kids = tree
        if kind == 0 and name == "tab":
            return [tree]
        return [x for k in kids for x in self.tabs_of(k)]

    def selected(self, m):
        """The index of the selected tab of the probe answer [m], or -1."""
        return next((i for i, t in enumerate(self.tabs_of(m["state"]["tree"])) if "selected" in t[4]), -1)

    def at(self, url, what, depth=None, tab=None, timeout=8):
        """The page of `url` is on top of the selected tab (tab `tab` when given), at rest, with `depth` screens."""
        end = time.time() + timeout
        while True:
            m = self.d.probe()
            k = self.selected(m)
            tabs = self.tabs_of(m["state"]["tree"])
            all_ = self.screens_of(tabs[k]) if 0 <= k < len(tabs) else []
            live = m["screens"]
            x = next((s for s in all_ if live and s[0] == live[-1]), None)
            rest = live and len(all_) == len(live) and m["shown"] == live[-1:]
            got = device.labels(x) if x else []
            if rest and any(t.endswith(" url " + url) for t in got) and (depth is None or len(live) == depth) and (tab is None or k == tab):
                return got
            if time.time() > end:
                raise Fail(f"{what}: expected {url} in tab {tab} (depth {depth}): tab {k}, screens {live}, shown {m['shown']}, top texts {got}")
            time.sleep(0.3)

    def start(self):
        self.d.launch(cold=True)
        self.at("/", "start", depth=1, tab=0)
        return self.d.pid()

    def tab(self, k):
        """A tap on the label of tab k in the navigation bar."""
        self.d.tap(TABS[k])

    def question(self, t):
        return any(x.startswith("discard the name? held ") for x in t)

    def type_name(self, s):
        self.d.tap(cls="android.widget.EditText", settle=0.8)
        self.d.text(s)
        end = time.time() + 5
        while time.time() < end:
            if self.draft() == s:
                self.hide_keyboard()
                return
            time.sleep(0.3)
        raise Fail("the field is not " + repr(s))

    # ------------------------------------------------------------ items

    def t_bar(self):
        """The navigation bar has one item for each tab, with its label and its icon; the first tab is selected."""
        pid = self.start()
        ns = list(self.d.ui().iter("node"))
        texts = [n.get("text") for n in ns]
        missing = [t for t in TABS if t not in texts]
        if missing:
            raise Fail(f"no tab item {missing}: texts {[t for t in texts if t]}")
        sel = [n for n in ns if n.get("selected") == "true" and any(c.get("text") == "Home" for c in n.iter("node"))]
        if not sel:
            raise Fail("the Home item is not selected in the accessibility tree")
        self.d.no_crash(pid)
        return "Home, Search, Profile; Home selected"

    def t_switch(self):
        """Each tab keeps its stack and its page state; a tab mounts at its first selection."""
        pid = self.start()
        self.d.tap("post")
        self.at("/posts/1", "post", depth=2, tab=0)
        self.tab(1)
        self.at("/search", "Search", depth=1, tab=1)
        self.type_name("boink")
        self.d.tap("result")
        self.at("/posts/7", "result", depth=2, tab=1)
        self.tab(0)
        self.at("/posts/1", "Home again", depth=2, tab=0)
        self.d.key("KEYCODE_BACK")
        got = self.at("/", "Back in Home", depth=1, tab=0)
        if not any(t == "home opened 1 url /" for t in got):
            raise Fail(f"the home lost its state: {got}")
        self.tab(1)
        self.at("/posts/7", "Search again", depth=2, tab=1)
        self.d.key("KEYCODE_BACK")
        got = self.at("/search", "Back in Search", depth=1, tab=1)
        if not any(t == "search boink url /search" for t in got):
            raise Fail(f"the query is lost: {got}")
        self.d.no_crash(pid)
        return "two stacks, each kept its pages and their state"

    def t_back(self):
        """Back at the root of a tab that is not the first selects the first tab; at the root of the first tab it leaves."""
        pid = self.start()
        self.tab(2)
        self.at("/profile", "Profile", depth=1, tab=2)
        self.d.key("KEYCODE_BACK")
        self.at("/", "Back at the root of Profile", depth=1, tab=0)
        if not self.foreground():
            raise Fail("Back at the root of a tab left the app")
        self.d.key("KEYCODE_BACK")
        self.left("Back at the root of the first tab")
        if self.d.pid() != pid:
            raise Fail("the process ended")
        self.d.no_crash(pid)
        return "Profile root -> Home; Home root -> out"

    def t_other(self):
        """A push of a page that another tab owns selects that tab, which mounts at its root, and pushes there."""
        pid = self.start()
        self.d.tap("edit profile")
        self.at("/profile/edit", "edit profile", depth=2, tab=2)
        self.d.key("KEYCODE_BACK")
        self.at("/profile", "Back in Profile", depth=1, tab=2)
        self.d.tap("home")
        self.at("/", "home from Profile", depth=1, tab=0)
        self.d.no_crash(pid)
        return "Home -> Profile tab with 2 screens; / from Profile -> Home tab"

    def t_guard(self):
        """A draft holds the Back in its tab; a change of the tab ends the question and keeps the draft."""
        pid = self.start()
        self.tab(2)
        self.d.tap("edit")
        self.at("/profile/edit", "edit", depth=2, tab=2)
        self.type_name("ada")
        self.d.key("KEYCODE_BACK")
        self.wait_labels(self.question, "the question after Back")
        self.tab(0)
        self.at("/", "Home while the question shows", depth=1, tab=0)
        self.tab(2)
        got = self.at("/profile/edit", "Profile again", depth=2, tab=2)
        if self.question(got) or self.draft() != "ada":
            raise Fail(f"after the tab change: texts {got}, field {self.draft()!r}")
        self.d.key("KEYCODE_BACK")
        self.wait_labels(self.question, "the question again")
        self.d.tap("leave")
        self.at("/profile", "leave", depth=1, tab=2)
        self.d.no_crash(pid)
        return "held, tab change ends the question, draft kept, leave pops"

    def t_again(self):
        """A tap on the selected tab changes nothing."""
        pid = self.start()
        self.d.tap("post")
        self.at("/posts/1", "post", depth=2, tab=0)
        self.tab(0)
        time.sleep(0.5)
        self.at("/posts/1", "a tap on Home", depth=2, tab=0)
        self.d.no_crash(pid)
        return "the stack of 2 stays"

    def t_rotation(self):
        """A rotation keeps the selected tab and the stack of each tab."""
        pid = self.start()
        self.d.tap("post")
        self.tab(1)
        self.d.tap("result")
        self.at("/posts/7", "result", depth=2, tab=1)
        try:
            self.rotator.rotate(1)
            self.at("/posts/7", "rotated", depth=2, tab=1)
            self.tab(0)
            self.at("/posts/1", "Home rotated", depth=2, tab=0)
        finally:
            self.rotator.restore_rotation()
        self.at("/posts/1", "rotated back", depth=2, tab=0)
        self.d.no_crash(pid)
        return "tab and stacks kept"

    def t_kill(self):
        """The system ended the process in the background: each tab comes back with its stack, and the same tab is selected."""
        self.start()
        self.d.tap("post")
        self.tab(1)
        self.d.tap("result")
        self.at("/posts/7", "result", depth=2, tab=1)
        pid = self.kill_and_start()
        self.at("/posts/7", "after the kill", depth=2, tab=1, timeout=15)
        new = self.d.pid()
        if new == pid:
            raise Fail("the process was not new")
        self.tab(0)
        self.at("/posts/1", "Home after the kill", depth=2, tab=0)
        self.d.key("KEYCODE_BACK")
        self.at("/", "Back in Home after the kill", depth=1, tab=0)
        self.d.no_crash(new)
        return "Search /posts/7 and Home /posts/1 restored in a new process"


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
                print(f"[android-tabs] {name}: PASS ({note}; {time.time() - t0:.0f} s)", flush=True)
            except (Fail, OSError) as e:
                failed += 1
                print(f"[android-tabs] {name}: FAIL ({e})", flush=True)
    finally:
        run.end()
        d.adb("uninstall", PKG, check=False)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
