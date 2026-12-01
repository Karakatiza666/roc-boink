#!/usr/bin/env python3
"""Accessibility of the Blitz platform over AT-SPI (milestone M6,
docs/gpu/blitz-design.md 9.2). Reuses the helpers of tests/dvui/a11y/atspi.py.

    check.py BIN_DIR [--dump]

BIN_DIR holds the apps, built against the Blitz platform: counter
(examples/blitz/counter.roc), todos (examples/blitz/todos.roc), widgets
(examples/widgets/blitz.roc), titles (titles.roc, here) and windows
(examples/blitz/windows.roc). Each app runs in a real window on this display
(self-closing: `--boink-exit-after`, and killed at the end of its check), and the script reads its accessible tree from the AT-SPI bus:
roles, names, states, values and text, then acts through AT-SPI (Action `click`,
EditableText `SetTextContents`, Value `SetCurrentValue`) and reads the result.

**Run it through run.sh only**: it must be inside a private D-Bus session whose
only service is the AT-SPI bus launcher, with a private HOME, XDG_RUNTIME_DIR and
`GSETTINGS_BACKEND=memory`, so turning AT-SPI on (org.a11y.Status IsEnabled, which
AccessKit waits for) never reaches the user's session, settings or files. It refuses
to run otherwise (BOINK_PRIVATE_BUS=1 and HOME equal to BOINK_A11Y_HOME).

Exit 0 when every check passes, 1 on a failure, 77 when AT-SPI is not available.
"""
import ctypes
import ctypes.util
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tests", "dvui", "a11y"))

if os.environ.get("BOINK_PRIVATE_BUS") != "1" or not os.environ.get("BOINK_A11Y_HOME") or os.environ.get("HOME") != os.environ.get("BOINK_A11Y_HOME"):
    print("[a11y] refusing to run outside a private D-Bus session with a private HOME (use tests/blitz/a11y/run.sh)")
    sys.exit(2)

try:
    import atspi as A  # tests/dvui/a11y/atspi.py: walk, states, text_of, value_of, find_app, press, dump
    from gi.repository import Atspi, GLib
except SystemExit:
    raise
except Exception as e:  # noqa: BLE001
    print(f"[a11y] skip: no python3-gi Atspi ({e})")
    sys.exit(77)

FAILS = []
SKIPS = []
COUNTS = {}
SHOW = "--dump" in sys.argv


def fail(msg):
    FAILS.append(msg)
    print(f"[a11y] FAIL: {msg}")


def skip(msg):
    """Checks that did not run here (not passed): printed, and named in the last line."""
    SKIPS.append(msg)
    print(f"[a11y] skip: {msg}")


class _XErrorEvent(ctypes.Structure):
    _fields_ = [("type", ctypes.c_int), ("display", ctypes.c_void_p), ("resourceid", ctypes.c_ulong),
                ("serial", ctypes.c_ulong), ("error_code", ctypes.c_ubyte), ("request_code", ctypes.c_ubyte),
                ("minor_code", ctypes.c_ubyte)]


_XERROR_HANDLER = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.POINTER(_XErrorEvent))


def focus_window(pid, limit=5.0):
    """Give the X input focus to the top-level window of process `pid`, as a window manager
    would when it maps (AX2). On a hidden display (Xvfb, scripts/hidden-display.sh) there is
    no window manager, so no window ever has the focus, and AccessKit reports an object
    focused only while its window has it (accesskit_consumer); the app never takes the focus
    itself, so the test gives it: XSetInputFocus on the window whose _NET_WM_PID is `pid`
    (winit sets it), through libX11 with ctypes (no python Xlib needed). Tries for at most
    `limit` s (the window may not be viewable yet). Returns None once XGetInputFocus names
    the window (or on Wayland, where the compositor gives the focus), else the reason."""
    if os.environ.get("WAYLAND_DISPLAY") or not os.environ.get("DISPLAY"):
        return None
    name = ctypes.util.find_library("X11") or "libX11.so.6"
    try:
        x = ctypes.CDLL(name)
    except OSError as e:
        return f"no libX11 to set the X input focus ({e})"
    vp, ul, pul = ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong)
    x.XOpenDisplay.restype, x.XOpenDisplay.argtypes = vp, [ctypes.c_char_p]
    x.XCloseDisplay.argtypes = [vp]
    x.XDefaultRootWindow.restype, x.XDefaultRootWindow.argtypes = ul, [vp]
    x.XInternAtom.restype, x.XInternAtom.argtypes = ul, [vp, ctypes.c_char_p, ctypes.c_int]
    x.XQueryTree.argtypes = [vp, ul, pul, pul, ctypes.POINTER(pul), ctypes.POINTER(ctypes.c_uint)]
    x.XGetWindowProperty.argtypes = [vp, ul, ul, ctypes.c_long, ctypes.c_long, ctypes.c_int, ul, pul,
                                     ctypes.POINTER(ctypes.c_int), pul, pul, ctypes.POINTER(ctypes.c_void_p)]
    x.XFree.argtypes = [vp]
    x.XSetInputFocus.argtypes = [vp, ul, ctypes.c_int, ul]
    x.XGetInputFocus.argtypes = [vp, pul, ctypes.POINTER(ctypes.c_int)]
    x.XSync.argtypes = [vp, ctypes.c_int]
    x.XSetErrorHandler.restype, x.XSetErrorHandler.argtypes = vp, [vp]
    errors = []

    def on_error(_dpy, ev):  # an X error is reported here, not by Xlib's default (exit)
        errors.append(ev.contents.error_code)
        return 0
    handler = _XERROR_HANDLER(on_error)
    dpy = x.XOpenDisplay(None)
    if not dpy:
        return f"cannot open the X display {os.environ.get('DISPLAY')!r} to set the input focus"
    # The handler is the whole process's: put back below, before `handler` is collected.
    before = x.XSetErrorHandler(ctypes.cast(handler, vp))
    try:
        root = x.XDefaultRootWindow(dpy)
        wm_pid = x.XInternAtom(dpy, b"_NET_WM_PID", 0)
        cardinal = 6  # XA_CARDINAL

        def windows_of_pid():
            r, p, kids, n = ul(), ul(), pul(), ctypes.c_uint()
            if not x.XQueryTree(dpy, root, ctypes.byref(r), ctypes.byref(p), ctypes.byref(kids), ctypes.byref(n)):
                return []
            ws = [kids[i] for i in range(n.value)]
            if kids:
                x.XFree(kids)
            found = []
            for w in ws:
                t, f, items, after, data = ul(), ctypes.c_int(), ul(), ul(), ctypes.c_void_p()
                if x.XGetWindowProperty(dpy, w, wm_pid, 0, 1, 0, cardinal, ctypes.byref(t), ctypes.byref(f),
                                        ctypes.byref(items), ctypes.byref(after), ctypes.byref(data)) == 0 and data.value:
                    if f.value == 32 and items.value == 1 and ctypes.cast(data, pul)[0] == pid:
                        found.append(w)
                    x.XFree(data)
            return found

        deadline = time.time() + limit
        ws = []
        while time.time() < deadline:
            ws = windows_of_pid()
            for w in ws:
                del errors[:]
                x.XSetInputFocus(dpy, w, 2, 0)  # RevertToParent, CurrentTime
                x.XSync(dpy, 0)
                got, revert = ul(), ctypes.c_int()
                x.XGetInputFocus(dpy, ctypes.byref(got), ctypes.byref(revert))
                if not errors and got.value == w:
                    print(f"[a11y] the X input focus is on window 0x{w:x} of pid {pid} (no window manager gives it; AX2)", flush=True)
                    return None
            time.sleep(0.1)
        if not ws:
            return f"no top-level X window with _NET_WM_PID {pid} in {limit:g} s"
        return f"XSetInputFocus on the window of pid {pid} did not take in {limit:g} s (X errors {errors})"
    finally:
        x.XCloseDisplay(dpy)
        x.XSetErrorHandler(before)


def nodes_of(app):
    # A walk that races an update of the tree (a list box closing while it is walked) meets
    # a child that is gone ("The application no longer exists"): walk again, a few times.
    for k in range(10):
        try:
            return A.walk(app)
        except Exception as e:  # noqa: BLE001
            print(f"[a11y] walk {k}: {e}", flush=True)
            if k == 9:
                raise
            time.sleep(0.1)


def find(nodes, role, name=None, contains=None):
    for _, acc, r, n in nodes:
        if r == role and (name is None or n == name) and (contains is None or contains in n):
            return acc
    return None


def need(nodes, role, name, what=None):
    acc = find(nodes, role, name)
    if acc is None:
        fail(f"{what or ''}no {role} named {name!r}")
    return acc


def until(app, test, limit=8.0):
    """Walk the app's tree until `test(nodes)` is true, at most `limit` s."""
    deadline = time.time() + limit
    nodes = []
    while time.time() < deadline:
        nodes = nodes_of(app)
        try:
            if test(nodes):
                return nodes, True
        except Exception:  # noqa: BLE001
            pass
        time.sleep(0.2)
    return nodes, False


def has_state(acc, st):
    return acc is not None and st in A.states(acc)


def attributes(acc):
    try:
        return dict(acc.get_attributes() or {})
    except Exception:  # noqa: BLE001
        return {}


class Events:
    """AT-SPI events of some types, as (type, source role, source name, any_data name);
    delivered while `wait` runs the GLib main context."""

    def __init__(self, *types):
        self.got = []
        self.listener = Atspi.EventListener.new(self.on_event)
        for t in types:
            self.listener.register(t)

    def on_event(self, ev):
        try:
            data = ev.any_data.get_name() if isinstance(ev.any_data, Atspi.Accessible) else None
            self.got.append((ev.type, ev.source.get_role_name(), ev.source.get_name(), data))
        except Exception as e:  # noqa: BLE001
            self.got.append((ev.type, None, None, f"error {e}"))

    def wait(self, test, limit=5.0):
        deadline = time.time() + limit
        ctx = GLib.MainContext.default()
        while time.time() < deadline:
            while ctx.iteration(False):
                pass
            if any(test(e) for e in self.got):
                return True
            time.sleep(0.05)
        return False

    def close(self):
        for t in ("object:active-descendant-changed",):
            try:
                self.listener.deregister(t)
            except Exception:  # noqa: BLE001
                pass


def doc_text(nodes):
    for _, acc, r, _ in nodes:
        if r == "document frame":
            return A.text_of(acc) or ""
    return ""


class App:
    def __init__(self, exe, args, log):
        self.log = open(log, "w")
        env = dict(os.environ, BOINK_QUIET_ASSETS="1")
        # Self-closing: at most 40 s after the first frame, whatever happens here.
        self.proc = subprocess.Popen([exe, *args, "--boink-exit-after", "40000"], cwd="/", env=env, stdout=self.log, stderr=subprocess.STDOUT)
        self.app = A.find_app(self.proc.pid, 15)

    def close(self):
        if self.proc.poll() is None:
            self.proc.kill()
            self.proc.wait()
        self.log.close()


def check_counter(bin_dir, tmp):
    a = App(os.path.join(bin_dir, "counter"), [], os.path.join(tmp, "counter.log"))
    try:
        if a.app is None:
            return fail("counter: not on the AT-SPI bus in 15 s")
        nodes, ok = until(a.app, lambda ns: find(ns, "push button", "+") is not None)
        if SHOW:
            A.dump(nodes)
        COUNTS["counter"] = len(nodes)
        need(nodes, "frame", "Boink", "counter: ")
        plus = need(nodes, "push button", "+", "counter: ")
        need(nodes, "push button", "-", "counter: ")
        if plus is not None and not has_state(plus, "focusable"):
            fail("counter: + is not focusable")
        if "0" not in doc_text(nodes):
            fail(f"counter: the document text {doc_text(nodes)!r} has no 0")
        for _ in range(2):
            A.press(plus, FAILS, "+")
            time.sleep(0.15)
        _, ok = until(a.app, lambda ns: "2" in doc_text(ns))
        if not ok:
            fail(f"counter: two presses of + over AT-SPI: document text {doc_text(nodes_of(a.app))!r}, want 2")
    finally:
        a.close()


def check_todos(bin_dir, tmp):
    a = App(os.path.join(bin_dir, "todos"), ["milk", "eggs"], os.path.join(tmp, "todos.log"))
    try:
        if a.app is None:
            return fail("todos: not on the AT-SPI bus in 15 s")
        nodes, _ = until(a.app, lambda ns: find(ns, "check box", "milk") is not None)
        if SHOW:
            A.dump(nodes)
        COUNTS["todos"] = len(nodes)
        need(nodes, "frame", "Todos (2)", "todos: ")
        need(nodes, "form", "", "todos: ")
        entry = need(nodes, "entry", "What needs to be done?", "todos: ")
        # The label has the system's scheme (Html.on_scheme, Q6b M4): "Theme: system (light)" or "(dark)".
        if find(nodes, "push button", contains="Theme: system (") is None:
            fail("todos: no push button named 'Theme: system (...)'")
        milk = need(nodes, "check box", "milk", "todos: ")
        need(nodes, "check box", "eggs", "todos: ")
        remove = need(nodes, "push button", "Remove eggs", "todos: ")
        if milk is not None:
            if not has_state(milk, "checkable") or has_state(milk, "checked"):
                fail(f"todos: check box milk: {sorted(A.states(milk))}, want checkable and not checked")
            A.press(milk, FAILS, "milk")
            nodes, ok = until(a.app, lambda ns: has_state(find(ns, "check box", "milk"), "checked") and find(ns, "frame", "Todos (1)") is not None)
            if not ok:
                fail("todos: pressing check box milk over AT-SPI: not checked, or the title is not 'Todos (1)'")
        if entry is not None:
            try:
                Atspi.EditableText.set_text_contents(entry, "bread")
            except Exception as e:  # noqa: BLE001
                fail(f"todos: entry: no EditableText ({e})")
            _, ok = until(a.app, lambda ns: A.text_of(find(ns, "entry", "What needs to be done?")) == "bread" or (find(ns, "entry") is not None and "bread" in (A.text_of(find(ns, "entry")) or "")))
            if not ok:
                fail(f"todos: entry text after SetTextContents: {A.text_of(find(nodes_of(a.app), 'entry'))!r}, want 'bread'")
        if remove is not None:
            A.press(remove, FAILS, "Remove eggs")
            _, ok = until(a.app, lambda ns: find(ns, "check box", "eggs") is None and find(ns, "frame", "Todos (0)") is not None)
            if not ok:
                fail("todos: pressing Remove eggs over AT-SPI did not remove it")
    finally:
        a.close()


def check_widgets(bin_dir, tmp):
    a = App(os.path.join(bin_dir, "widgets"), [], os.path.join(tmp, "widgets.log"))
    try:
        if a.app is None:
            return fail("widgets: not on the AT-SPI bus in 15 s")
        nodes, _ = until(a.app, lambda ns: find(ns, "slider", "Volume") is not None)
        if SHOW:
            A.dump(nodes)
        COUNTS["widgets"] = len(nodes)
        combo = need(nodes, "combo box", "Pear", "widgets: select: ")
        if combo is not None and find(nodes, "list box") is not None:
            fail("widgets: the select's list box is there before it was opened")
        vol = need(nodes, "slider", "Volume", "widgets: ")
        if vol is not None:
            if A.value_of(vol) != 40:
                fail(f"widgets: slider Volume: value {A.value_of(vol)}, want 40")
            try:
                lo, hi = Atspi.Value.get_minimum_value(vol), Atspi.Value.get_maximum_value(vol)
                if (lo, hi) != (0, 100):
                    fail(f"widgets: slider Volume: range {lo}..{hi}, want 0..100")
                Atspi.Value.set_current_value(vol, 55)
            except Exception as e:  # noqa: BLE001
                fail(f"widgets: slider Volume: Value interface ({e})")
            _, ok = until(a.app, lambda ns: A.value_of(find(ns, "slider", "Volume")) == 55 and "volume 55" in doc_text(ns))
            if not ok:
                fail(f"widgets: SetCurrentValue 55 on Volume: value {A.value_of(find(nodes_of(a.app), 'slider', 'Volume'))}")
        need(nodes, "slider", "Hue", "widgets: ")
        need(nodes, "entry", "Hex colour", "widgets: ")
        need(nodes, "push button", "File", "widgets: menu: ")
        tree = need(nodes, "tree", "Files", "widgets: ")
        src = need(nodes, "tree item", "src", "widgets: ")
        if tree is not None and not has_state(tree, "focusable"):
            fail("widgets: tree Files is not focusable")
        if src is not None and not has_state(src, "selectable"):
            fail(f"widgets: tree item src: {sorted(A.states(src))}, want selectable")
        # Desktop work queue Q3 (b), accesskit patch 0001: aria-expanded is the expandable
        # and expanded states. src has children and is closed; LICENSE has none.
        if src is not None and (not has_state(src, "expandable") or has_state(src, "expanded")):
            fail(f"widgets: tree item src: {sorted(A.states(src))}, want expandable and not expanded")
        lic = need(nodes, "tree item", "LICENSE", "widgets: ")
        if lic is not None and has_state(lic, "expandable"):
            fail(f"widgets: tree item LICENSE: {sorted(A.states(lic))}, want not expandable")
        if combo is not None and (not has_state(combo, "expandable") or has_state(combo, "expanded")):
            fail(f"widgets: combo box Pear: {sorted(A.states(combo))}, want expandable and not expanded")
        # Q3 (a), Blitz patch 0024: no object of unknown role (comments and elements with
        # no role were "unknown" objects); the culled table's aria-hidden spacers stay out
        # (AccessKit's filter), so the table's children are its rows only.
        unknown = [r for _, _, r, _ in nodes if r == "unknown"]
        if unknown:
            fail(f"widgets: {len(unknown)} objects of role unknown")
        table = need(nodes, "table", None, "widgets: ")
        if table is not None:
            kids = [A.ROLES.get(k.get_role_name(), k.get_role_name()) for k in (table.get_child_at_index(i) for i in range(table.get_child_count())) if k is not None]
            if set(kids) != {"table row"} or len(kids) < 2:
                fail(f"widgets: the table's children are {kids}, want table rows only")
        need(nodes, "column header", "Name", "widgets: ")
        need(nodes, "table cell", "Ada 0", "widgets: ")
        sep = need(nodes, "separator", "Resize Name", "widgets: ")
        if sep is not None and A.value_of(sep) != 180:
            fail(f"widgets: separator Resize Name: value {A.value_of(sep)}, want 180 (aria-valuenow)")
        # Sorting by City over AT-SPI: the first row's city becomes Baku.
        city = find(nodes, "push button", "City")
        if city is not None:
            # Q3 (b, c), accesskit patch 0002 and Blitz 0010: aria-sort is the object
            # attribute `sort`, none before a sort ("none" is no attribute).
            header = find(nodes, "column header", "City")
            if header is None or "sort" in attributes(header):
                fail(f"widgets: column header City before sorting: attributes {attributes(header)}, want no sort")
            A.press(city, FAILS, "City")

            def first_city(ns):
                cells = [n for _, _, r, n in ns if r == "table cell"]
                return cells[2] if len(cells) >= 3 else None
            nodes, ok = until(a.app, lambda ns: first_city(ns) == "Baku")
            if not ok:
                fail(f"widgets: pressing column header City did not sort (first city {first_city(nodes_of(a.app))!r})")
            sorts = {n: attributes(acc).get("sort") for _, acc, r, n in nodes if r == "column header"}
            if sorts != {"Name": None, "Age": None, "City": "ascending"}:
                fail(f"widgets: the sort attributes of the column headers are {sorts}, want City ascending")
            A.press(find(nodes, "push button", "City"), FAILS, "City")
            nodes, ok = until(a.app, lambda ns: attributes(find(ns, "column header", "City")).get("sort") == "descending")
            if not ok:
                fail(f"widgets: pressing City again: sort {attributes(find(nodes, 'column header', 'City')).get('sort')!r}, want descending")
        # The select: press opens the listbox, its options are there, the chosen one selected.
        if combo is not None:
            # Q3 (b, c): the focus on the combobox (AT-SPI grab_focus, AccessKit's Focus);
            # opened, its aria-activedescendant names the chosen option (Blitz 0010), which
            # AT-SPI reports focused (accesskit_consumer) and announces from the combobox
            # with object:active-descendant-changed (accesskit patch 0003).
            # AX2: the window must have the input focus first (no window manager on a
            # hidden display); when it cannot be given, the three focus checks are skipped.
            nofocus = focus_window(a.proc.pid)
            if nofocus is not None:
                skip(f"widgets: 3 focus checks (combo box focused after grab_focus, option Pear focused, active-descendant-changed): {nofocus}")
            events = Events("object:active-descendant-changed")
            try:
                Atspi.Component.grab_focus(combo)
            except Exception as e:  # noqa: BLE001
                fail(f"widgets: combo box: grab_focus ({e})")
            if nofocus is None:
                _, ok = until(a.app, lambda ns: has_state(find(ns, "combo box"), "focused"))
                if not ok:
                    fail(f"widgets: combo box after grab_focus: {sorted(A.states(find(nodes_of(a.app), 'combo box')))}, want focused")
            A.press(combo, FAILS, "select")
            nodes, ok = until(a.app, lambda ns: find(ns, "list box") is not None)
            if not ok:
                fail("widgets: pressing the select over AT-SPI did not open its list box")
            pear = find(nodes, "list item", "Pear") or find(nodes, "option", "Pear")
            apple = find(nodes, "list item", "Apple") or find(nodes, "option", "Apple")
            if pear is None or apple is None:
                roles = sorted({r for _, _, r, _ in nodes})
                fail(f"widgets: the list box has no options Pear and Apple (roles: {roles})")
            else:
                if not has_state(pear, "selected"):
                    fail(f"widgets: option Pear: {sorted(A.states(pear))}, want selected")
                open_combo = find(nodes, "combo box")
                if not has_state(open_combo, "expanded"):
                    fail(f"widgets: the open combo box: {sorted(A.states(open_combo))}, want expanded")
                if nofocus is None and (not has_state(pear, "focused") or has_state(open_combo, "focused")):
                    fail(f"widgets: active descendant: option Pear {sorted(A.states(pear))}, combo box {sorted(A.states(open_combo))}; want Pear focused, not the combo box")
                if nofocus is None and not events.wait(lambda e: e[1] == "combo box" and e[3] == "Pear"):
                    fail(f"widgets: no object:active-descendant-changed from the combo box naming Pear (events {events.got})")
                A.press(apple, FAILS, "Apple")
                _, ok = until(a.app, lambda ns: find(ns, "combo box", "Apple") is not None and find(ns, "list box") is None)
                if not ok:
                    fail("widgets: pressing option Apple over AT-SPI did not choose it")
            events.close()
        # The dialog: modal.
        rename = find(nodes_of(a.app), "push button", "Rename…")
        if rename is None:
            fail("widgets: no push button Rename…")
        else:
            A.press(rename, FAILS, "Rename…")
            nodes, ok = until(a.app, lambda ns: find(ns, "dialog") is not None)
            dlg = find(nodes, "dialog")
            if not ok or dlg is None:
                fail("widgets: pressing Rename… over AT-SPI opened no dialog")
            elif not has_state(dlg, "modal"):
                fail(f"widgets: dialog {dlg.get_name()!r}: {sorted(A.states(dlg))}, want modal")
    finally:
        a.close()


def check_titles(bin_dir, tmp):
    """The window nodes' names (AX1): the default one, one that follows the model while
    nothing else in its window changes, an empty one, and one that stays."""
    a = App(os.path.join(bin_dir, "titles"), [], os.path.join(tmp, "titles.log"))
    try:
        if a.app is None:
            return fail("titles: not on the AT-SPI bus in 15 s")
        frames = lambda ns: sorted(n for d, _, r, n in ns if r == "frame" and d == 1)
        nodes, _ = until(a.app, lambda ns: len(frames(ns)) == 3 and find(ns, "push button", "Clear") is not None)
        if SHOW:
            A.dump(nodes)
        COUNTS["titles"] = len(nodes)
        for button, want in ((None, "Second 0"), ("Rename", "Second 1"), ("Clear", ""), ("Rename", "Second 2")):
            if button is not None:
                A.press(find(nodes, "push button", button), FAILS, button)
            want = sorted(["Boink", want, "Third"])
            nodes, ok = until(a.app, lambda ns: frames(ns) == want)
            if not ok:
                fail(f"titles: {'at the start' if button is None else 'after ' + button} the frames are {frames(nodes)}, want {want}")
    finally:
        a.close()


def check_windows(bin_dir, tmp):
    a = App(os.path.join(bin_dir, "windows"), ["prefs", "bare"], os.path.join(tmp, "windows.log"))
    try:
        if a.app is None:
            return fail("windows: not on the AT-SPI bus in 15 s")
        nodes, ok = until(a.app, lambda ns: len([1 for d, _, r, _ in ns if r == "frame" and d == 1]) == 3 and find(ns, "push button", "Done") is not None)
        if SHOW:
            A.dump(nodes)
        COUNTS["windows"] = len(nodes)
        frames = sorted(n for d, _, r, n in nodes if r == "frame" and d == 1)
        if frames != ["Bare", "Preferences", "Windows (prefs open)"]:
            fail(f"windows: frames {frames}, want Bare, Preferences, Windows (prefs open)")
        done = need(nodes, "push button", "Done", "windows: ")
        need(nodes, "entry", None, "windows: ")
        if done is not None:
            A.press(done, FAILS, "Done")
            _, ok = until(a.app, lambda ns: find(ns, "frame", "Preferences") is None and find(ns, "frame", "Windows") is not None)
            if not ok:
                fail(f"windows: Done over AT-SPI did not close Preferences (frames {sorted(n for d, _, r, n in nodes_of(a.app) if r == 'frame' and d == 1)})")
        quit_ = find(nodes_of(a.app), "push button", "Quit")
        if quit_ is None:
            fail("windows: no push button Quit")
        else:
            A.press(quit_, FAILS, "Quit")
            try:
                code = a.proc.wait(timeout=10)
                if code != 0:
                    fail(f"windows: Quit: exit {code}")
            except subprocess.TimeoutExpired:
                fail("windows: Quit over AT-SPI did not end the app (the main window unmounted)")
    finally:
        a.close()


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    bin_dir = sys.argv[1]
    if not (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")):
        print("[a11y] skip: no display")
        return 77
    if A.is_enabled() is None:
        print("[a11y] skip: no AT-SPI bus (org.a11y.Bus)")
        return 77
    A.set_enabled(True)  # the private session's bus only (run.sh)
    # The private session's a11y bus, for libatspi here and AccessKit in the apps (both
    # read AT_SPI_BUS_ADDRESS first; libatspi would otherwise try the X root window's
    # AT_SPI_BUS property, which names the user's bus).
    r = A.gdbus("--method", "org.a11y.Bus.GetAddress")
    addr = r.stdout.strip().strip("(),").strip("'") if r.returncode == 0 else ""
    if not addr:
        print("[a11y] skip: the private a11y bus has no address")
        return 77
    os.environ["AT_SPI_BUS_ADDRESS"] = addr
    Atspi.init()
    tmp = os.path.join(os.environ.get("TMPDIR", "/nonexistent"), "a11y-blitz")
    os.makedirs(tmp, exist_ok=True)
    for check in (check_counter, check_todos, check_widgets, check_titles, check_windows):
        check(bin_dir, tmp)
    if FAILS:
        print(f"[a11y] {len(FAILS)} failure(s); app logs in {tmp}")
        return 1
    print(
        "[a11y] AT-SPI: "
        + ", ".join(f"{k} {v} nodes" for k, v in COUNTS.items())
        + "; roles, names, states (focusable, checkable/checked, selectable/selected, modal, editable, expandable/expanded),"
        " no unknown objects, sort attributes, the active descendant (focused, active-descendant-changed), values (slider, separator),"
        " text; click on buttons, check box, column header, combobox, option; SetTextContents on an entry;"
        " SetCurrentValue on a slider; window names that follow their titles; three windows as frames, one closed and the app quit over AT-SPI"
        + "".join(f"; skipped (not passed): {m}" for m in SKIPS)
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
