#!/usr/bin/env python3
"""Dialogs of a routed Android app on a device (docs/MOBILE_GAPS_SKIP.md 3, row GP4).

  dialog.py SERIAL APK [ITEM...]   (device.py runs the same items as the group dialog)

APK is the debug APK of examples/android/dialog (scripts/android-device.sh builds it as dialog.apk). ITEM: one of ITEMS
(default: all). Each item prints PASS or FAIL; the exit code is 1 when one failed.

The app: a home page that asks a question (a dialog with the buttons no, a cancel, and yes), a pushed page `edit` with a
leave guard on its draft, a question of its own and the question of the guard (keep, discard), and a half sheet `share` that
asks with no button (the host gives OK). A dialog is a window of its own (Material's AlertDialog): what shows is read from
the UI tree of all windows; the page under it from the probe. The rules: one dialog shows, Back goes to it first (its
`close`), and never closes the page, the sheet or the app under it (Nav.kt, A1 to A3).

To add an item: a method `t_NAME` of Run and its name in ITEMS and in tests/android/device.py (DIALOG_ITEMS).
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
sheets = sys.modules.get("sheets") or load("sheets", "sheets.py")
Fail = device.Fail
PKG = device.PKG
ITEMS = ["show", "cancel", "root", "back", "guard", "sheet"]
ASK = "Keep the photo?"
RENAME = "Rename the file?"
DISCARD = "Discard the draft?"


class Run(sheets.Run):
    # ------------------------------------------------------------ helpers

    def shows(self, title, what, timeout=5):
        """The dialog with this title is on the display, in a window over the app; its node."""
        return self.node(title, what, timeout)

    def gone(self, title, what, timeout=5):
        end = time.time() + timeout
        while any((n.get("text") or "") == title for n in self.d.ui_windows().iter("node")):
            if time.time() > end:
                raise Fail(f"{what}: the dialog {title!r} still shows")
            time.sleep(0.4)

    def dialogs(self):
        """The `dialog` elements of the state tree."""
        def walk(t):
            _, _, kind, name, _, kids = t
            return ([t] if kind == 0 and name == "dialog" else []) + [x for k in kids for x in walk(k)]
        return walk(self.d.probe()["state"]["tree"])

    def home_is(self, text, what):
        got = self.at("/", what, depth=1)
        if text not in got:
            raise Fail(f"{what}: the home has {got}, not {text!r}")

    def edit_is(self, text, what):
        got = self.at("/edit", what, depth=2)
        if text not in got:
            raise Fail(f"{what}: the page edit has {got}, not {text!r}")

    def ask_home(self, what):
        self.tap_node("ask", what)
        self.shows(ASK, what)
        self.node("The photo stays in the album.", f"{what}: the message")

    # ------------------------------------------------------------ items

    def t_show(self):
        """ask mounts a dialog: an alert with the title, the message and the buttons; yes sends its click, the app unmounts it."""
        self.start()
        self.ask_home("ask")
        if len(self.dialogs()) != 1:
            raise Fail(f"the tree has {len(self.dialogs())} dialogs, not 1")
        self.node("yes", "the button yes")
        self.node("no", "the button no")
        self.tap_node("yes", "yes")
        self.gone(ASK, "yes")
        self.home_is("home answer yes closes 0 url /", "yes")
        if self.dialogs():
            raise Fail("the dialog is still in the tree")
        return "shown, yes sent click"

    def t_cancel(self):
        """The cancel button (role cancel) sends its own click, not close."""
        self.start()
        self.ask_home("ask")
        self.tap_node("no", "no")
        self.gone(ASK, "no")
        self.home_is("home answer no closes 0 url /", "no")
        return "no sent click"

    def t_root(self):
        """At the root, Back closes the dialog (its close) and the app stays: the system does not get that Back."""
        self.start()
        self.ask_home("ask")
        self.d.key("KEYCODE_BACK")
        self.gone(ASK, "Back")
        self.home_is("home answer none closes 1 url /", "Back")
        if not self.foreground():
            raise Fail("the app left at the Back that closed the dialog")
        return "Back closed the dialog, not the app"

    def t_back(self):
        """On a pushed page, Back closes the dialog first and not the screen; the next Back pops the screen."""
        self.start()
        self.tap_node("edit", "edit")
        self.at("/edit", "edit", depth=2)
        self.tap_node("ask", "ask")
        self.shows(RENAME, "ask")
        self.d.key("KEYCODE_BACK")
        self.gone(RENAME, "Back")
        self.edit_is("edit closes 1 url /edit", "Back closed the dialog")
        self.d.key("KEYCODE_BACK")
        self.home_is("home answer none closes 0 url /", "the next Back")
        return "Back closed the dialog, then popped the screen"

    def t_guard(self):
        """A held Back shows the guard's question; Back closes it (stay), and the guard still holds the next Back; discard leaves."""
        self.start()
        self.tap_node("edit", "edit")
        self.at("/edit", "edit", depth=2)
        self.type_draft("x")
        self.d.key("KEYCODE_BACK")
        self.shows(DISCARD, "Back under the guard")
        self.node("The text that you wrote goes.", "the message of the guard")
        self.at("/edit", "held Back", depth=2)
        self.d.key("KEYCODE_BACK")
        self.gone(DISCARD, "Back on the question")
        self.edit_is("edit closes 0 url /edit", "Back on the question")
        if self.draft() != "x":
            raise Fail(f"the draft is {self.draft()!r} after the close")
        self.d.key("KEYCODE_BACK")
        self.shows(DISCARD, "the guard after the close")
        self.at("/edit", "held again", depth=2)
        self.tap_node("keep", "keep")
        self.gone(DISCARD, "keep")
        self.edit_is("edit closes 0 url /edit", "keep")
        self.d.key("KEYCODE_BACK")
        self.shows(DISCARD, "the guard after keep")
        self.tap_node("discard", "discard")
        self.gone(DISCARD, "discard")
        self.home_is("home answer none closes 0 url /", "discard")
        return "Back closed the question, the guard held again, discard left"

    def t_sheet(self):
        """Over a half sheet, Back closes the dialog and the sheet stays; the OK of a dialog with no button sends close."""
        self.start()
        self.tap_node("share", "share")
        self.at("/share", "share", depth=2)
        self.tap_node("ask", "ask")
        self.shows("Shared", "ask")
        self.d.key("KEYCODE_BACK")
        self.gone("Shared", "Back")
        got = self.at("/share", "Back closed the dialog", depth=2)
        if "share closes 1 url /share" not in got:
            raise Fail(f"Back: the sheet has {got}")
        self.node("share closes 1 url /share", "the sheet after the Back")
        self.tap_node("ask", "ask again")
        self.shows("Shared", "ask again")
        self.tap_node("OK", "OK")
        self.gone("Shared", "OK")
        got = self.at("/share", "OK", depth=2)
        if "share closes 2 url /share" not in got:
            raise Fail(f"OK: the sheet has {got}")
        self.d.key("KEYCODE_BACK")
        self.home_is("home answer none closes 0 url /", "Back closes the sheet")
        return "Back closed the dialog, not the sheet; OK sent close"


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
                print(f"[android-dialog] {name}: PASS ({note}; {time.time() - t0:.0f} s)", flush=True)
            except (Fail, OSError) as e:
                failed += 1
                print(f"[android-dialog] {name}: FAIL ({e})", flush=True)
    finally:
        run.end()
        d.adb("uninstall", PKG, check=False)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
