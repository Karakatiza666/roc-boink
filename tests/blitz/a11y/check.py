#!/usr/bin/env python3
"""Accessibility of the Blitz platform over AT-SPI (milestone M6,
docs/gpu/blitz-design.md 9.2). Reuses the helpers of tests/dvui/a11y/atspi.py.

    check.py BIN_DIR [--dump]

BIN_DIR holds the apps, built against the Blitz platform: counter
(examples/blitz/counter_l3/counter.roc), todos (examples/blitz/todos_l3/todos.roc), widgets
(examples/widgets_l3/blitz.roc), titles, files, keys and dialog (titles.roc, files.roc, keys.roc, dialog.roc, here) and windows
(examples/blitz/windows_l3/windows.roc). Each app runs in a real window on this display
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
    import atspi as A  # tests/dvui/a11y/atspi.py: walk, states, text_of, value_of, find_app, press, focus_window, dump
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
    def __init__(self, exe, args, log, **extra):
        self.log = open(log, "w")
        env = dict(os.environ, BOINK_QUIET_ASSETS="1", **extra)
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
            nofocus = A.focus_window(a.proc.pid)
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


def check_files(bin_dir, tmp):
    """File inputs (DF7): a push button named by its label, else "Choose file", described by its
    file; a press opens the file chooser, here the answer of BOINK_CHOOSER (no dialog). A
    disabled one takes no press. KB1: Enter and Space (real keys, XTEST) on the focused one
    open the chooser too, one pick each."""
    path = os.path.join(tmp, "hello.txt")
    with open(path, "w") as f:
        f.write("hello")
    a = App(os.path.join(bin_dir, "files"), [], os.path.join(tmp, "files.log"), BOINK_CHOOSER=path)
    try:
        if a.app is None:
            return fail("files: not on the AT-SPI bus in 15 s")
        nodes, _ = until(a.app, lambda ns: find(ns, "push button", "Choose file") is not None)
        if SHOW:
            A.dump(nodes)
        COUNTS["files"] = len(nodes)
        files = {n: acc for n in ("Choose file", "Resume", "Locked") if (acc := need(nodes, "push button", n, "files: ")) is not None}
        for n, acc in files.items():
            if acc.get_description() != "No file chosen":
                fail(f"files: {n}: description {acc.get_description()!r}, want 'No file chosen'")
            locked = n == "Locked"
            if has_state(acc, "focusable") == locked or has_state(acc, "enabled") == locked:
                fail(f"files: {n}: {sorted(A.states(acc))}, want {'neither' if locked else 'both'} focusable and enabled")
            actions = [Atspi.Action.get_action_name(acc, i) for i in range(Atspi.Action.get_n_actions(acc))] if acc.get_action_iface() else []
            if ("click" in actions) == locked:
                fail(f"files: {n}: actions {actions}, want {'no click' if locked else 'click'}")
        anchor_link(a, nodes)
        if "Choose file" in files:
            A.press(files["Choose file"], FAILS, "Choose file")
            nodes, ok = until(a.app, lambda ns: find(ns, "push button", "Choose file").get_description() == "hello.txt" and "picked hello.txt 1" in doc_text(ns))
            if not ok:
                got = find(nodes, "push button", "Choose file")
                fail(f"files: pressing Choose file: description {got and got.get_description()!r}, document text {doc_text(nodes)!r}; want 'hello.txt' and 'picked hello.txt 1'")
            else:
                file_keys(a, files["Choose file"])
    finally:
        a.close()


def anchor_link(a, nodes):
    """AX3: an `<a tabindex=0>` with no `href` and a click handler is a link named from its text,
    as Chromium and Firefox expose it (HTML-AAM's `generic` has no name); a press runs the
    handler, and the name follows the new text."""
    link = find(nodes, "link", "Open menu")
    if link is None:
        got = [(r, n) for _, _, r, n in nodes if "menu" in n or r in ("section", "link")]
        return fail(f"files: no link named 'Open menu' for the clickable <a> with no href; got {got}")
    A.press(link, FAILS, "Open menu")
    nodes, ok = until(a.app, lambda ns: find(ns, "link", "Close menu") is not None and "picked menu 0" in doc_text(ns))
    if not ok:
        fail(f"files: pressing Open menu: document text {doc_text(nodes)!r}, links {[n for _, _, r, n in nodes if r == 'link']}; want 'picked menu 0' and a link 'Close menu'")


def file_keys(a, acc):
    """KB1: Enter, then Space, on the focused file input: each one more pick (BOINK_CHOOSER)."""
    try:
        keys = A.Keys()
    except (OSError, AttributeError) as e:
        return skip(f"files: Enter and Space: {e}")
    try:
        why = A.focus_window(a.proc.pid)
        if why is not None:
            return skip(f"files: Enter and Space: {why}")
        try:
            Atspi.Component.grab_focus(acc)
        except Exception as e:  # noqa: BLE001
            return fail(f"files: Choose file: grab_focus ({e})")
        _, ok = until(a.app, lambda ns: has_state(find(ns, "push button", "Choose file"), "focused"))
        if not ok:
            return fail("files: Choose file has no focus after grab_focus")
        for n, key in ((2, "Return"), (3, "space")):
            keys.press(key)
            nodes, ok = until(a.app, lambda ns: f"picked hello.txt {n}" in doc_text(ns))
            if not ok:
                fail(f"files: {key} on the focused Choose file: document text {doc_text(nodes)!r}, want 'picked hello.txt {n}'")
    finally:
        keys.close()


def check_keys(bin_dir, tmp):
    """KB10: the first of two fields with `autofocus` has the focus when the window opens, and the
    first key (real, XTEST) goes to it. KB8: ArrowDown on a focused radio button focuses and
    checks the next one of its group. DF3: an `<input type=range>` is a slider with the Value
    interface (its value, minimum, maximum and step); SetCurrentValue moves it to a step, and
    Right on the focused one adds a step; the model follows both. (AccessKit reports the focused
    state while the window has the input focus: focus_window first.)"""
    a = App(os.path.join(bin_dir, "keys"), [], os.path.join(tmp, "keys.log"))
    try:
        if a.app is None:
            return fail("keys: not on the AT-SPI bus in 15 s")
        nodes, _ = until(a.app, lambda ns: find(ns, "entry", "Name") is not None)
        if SHOW:
            A.dump(nodes)
        COUNTS["keys"] = len(nodes)
        range_value(a, nodes)
        try:
            keys = A.Keys()
        except (OSError, AttributeError) as e:
            return skip(f"keys: real keys: {e}")
        try:
            why = A.focus_window(a.proc.pid)
            if why is not None:
                return skip(f"keys: real keys: {why}")
            nodes, ok = until(a.app, lambda ns: has_state(find(ns, "entry", "Name"), "focused"))
            if not ok:
                name = find(nodes, "entry", "Name")
                return fail(f"keys: Name has no focus when the window opens (autofocus): {sorted(A.states(name)) if name else 'no entry Name'}")
            if has_state(find(nodes, "entry", "Other"), "focused"):
                fail("keys: the second autofocus field has the focus")
            keys.press("x")
            nodes, ok = until(a.app, lambda ns: "name x size" in doc_text(ns))
            if not ok:
                return fail(f"keys: the first key: document text {doc_text(nodes)!r}, want 'name x size none'")
            # KT7b: a set-value of an assistive technology is one undo step; Ctrl+Z restores
            # the text from before it
            try:
                Atspi.EditableText.set_text_contents(find(nodes, "entry", "Name"), "set")
            except Exception as e:  # noqa: BLE001
                return fail(f"keys: Name: no EditableText ({e})")
            nodes, ok = until(a.app, lambda ns: "name set size" in doc_text(ns))
            if not ok:
                return fail(f"keys: Name after SetTextContents: document text {doc_text(nodes)!r}, want 'name set size ...'")
            keys.send("Control_L", True)
            try:
                keys.press("z")
            finally:
                keys.send("Control_L", False)
            nodes, ok = until(a.app, lambda ns: "name x size" in doc_text(ns) and A.text_of(find(ns, "entry", "Name")) == "x")
            if not ok:
                return fail(f"keys: Ctrl+Z after a set-value: document text {doc_text(nodes)!r}, Name {A.text_of(find(nodes, 'entry', 'Name'))!r}; want 'name x size ...' and 'x'")
            small = need(nodes, "radio button", "Small", "keys: ")
            if small is None:
                return
            try:
                Atspi.Component.grab_focus(small)
            except Exception as e:  # noqa: BLE001
                return fail(f"keys: Small: grab_focus ({e})")
            _, ok = until(a.app, lambda ns: has_state(find(ns, "radio button", "Small"), "focused"))
            if not ok:
                return fail("keys: Small has no focus after grab_focus")
            keys.press("Down")
            nodes, ok = until(a.app, lambda ns: "size Medium" in doc_text(ns) and has_state(find(ns, "radio button", "Medium"), "checked") and has_state(find(ns, "radio button", "Medium"), "focused"))
            if not ok:
                medium = find(nodes, "radio button", "Medium")
                fail(f"keys: Down on Small: document text {doc_text(nodes)!r}, Medium {sorted(A.states(medium)) if medium else None}; want 'size Medium', Medium checked and focused")
            volume = find(nodes_of(a.app), "slider", "Volume")
            if volume is None:
                return fail("keys: no slider Volume")
            try:
                Atspi.Component.grab_focus(volume)
            except Exception as e:  # noqa: BLE001
                return fail(f"keys: Volume: grab_focus ({e})")
            _, ok = until(a.app, lambda ns: has_state(find(ns, "slider", "Volume"), "focused"))
            if not ok:
                return fail("keys: Volume has no focus after grab_focus")
            keys.press("Right")
            nodes, ok = until(a.app, lambda ns: "volume 10" in doc_text(ns) and A.value_of(find(ns, "slider", "Volume")) == 10)
            if not ok:
                fail(f"keys: Right on Volume: document text {doc_text(nodes)!r}, value {A.value_of(find(nodes, 'slider', 'Volume'))}; want 'volume 10' and 10")
            select_list(a, keys)
        finally:
            keys.close()
    finally:
        a.close()


def select_list(a, keys):
    """DF1: the select Fruit is a combo box, expandable and not expanded, with no list box. Space
    opens its list: the combo box is expanded, and the list box has a list item for each option,
    the chosen one (cherry) selected. Down selects date, Return chooses it and closes the list."""

    def item(ns, name):
        return find(ns, "list item", name)

    nodes = nodes_of(a.app)
    combo = need(nodes, "combo box", "Fruit", "keys: ")
    if combo is None:
        return
    if not has_state(combo, "expandable") or has_state(combo, "expanded") or find(nodes, "list box") is not None:
        return fail(f"keys: combo box Fruit {sorted(A.states(combo))}, list box {find(nodes, 'list box') is not None}; want expandable, not expanded, no list box")
    try:
        Atspi.Component.grab_focus(combo)
    except Exception as e:  # noqa: BLE001
        return fail(f"keys: Fruit: grab_focus ({e})")
    _, ok = until(a.app, lambda ns: has_state(find(ns, "combo box", "Fruit"), "focused"))
    if not ok:
        return fail("keys: Fruit has no focus after grab_focus")
    keys.press("space")
    nodes, ok = until(a.app, lambda ns: has_state(find(ns, "combo box", "Fruit"), "expanded") and find(ns, "list box") is not None and has_state(item(ns, "cherry"), "selected") and not has_state(item(ns, "apple"), "selected"))
    if SHOW:
        A.dump(nodes)
    if not ok:
        items = [(n, sorted(A.states(acc))) for _, acc, r, n in nodes if r == "list item"]
        return fail(f"keys: Space on Fruit: combo box {sorted(A.states(find(nodes, 'combo box', 'Fruit')))}, list box {find(nodes, 'list box') is not None}, items {items}; want expanded, a list box, cherry selected")
    keys.press("Down")
    nodes, ok = until(a.app, lambda ns: has_state(item(ns, "date"), "selected") and not has_state(item(ns, "cherry"), "selected"))
    if not ok:
        items = [(n, sorted(A.states(acc))) for _, acc, r, n in nodes if r == "list item"]
        return fail(f"keys: Down in the list of Fruit: items {items}; want date selected")
    keys.press("Return")
    nodes, ok = until(a.app, lambda ns: "fruit date" in doc_text(ns) and find(ns, "list box") is None and not has_state(find(ns, "combo box", "Fruit"), "expanded"))
    if not ok:
        fail(f"keys: Return in the list of Fruit: document text {doc_text(nodes)!r}, list box {find(nodes, 'list box') is not None}; want 'fruit date' and the list closed")


def range_value(a, nodes):
    """DF3: the range Volume (0 to 10, step 2, the model's 4) over AT-SPI's Value interface."""
    volume = need(nodes, "slider", "Volume", "keys: ")
    if volume is None:
        return
    try:
        got = (Atspi.Value.get_current_value(volume), Atspi.Value.get_minimum_value(volume), Atspi.Value.get_maximum_value(volume), Atspi.Value.get_minimum_increment(volume))
        if got != (4, 0, 10, 2):
            fail(f"keys: slider Volume: value, minimum, maximum, step {got}, want (4, 0, 10, 2)")
        # 7 is off the step: the value is the nearest step, the greater of two
        Atspi.Value.set_current_value(volume, 7)
    except Exception as e:  # noqa: BLE001
        return fail(f"keys: slider Volume: Value interface ({e})")
    nodes, ok = until(a.app, lambda ns: A.value_of(find(ns, "slider", "Volume")) == 8 and "volume 8" in doc_text(ns))
    if not ok:
        fail(f"keys: SetCurrentValue 7 on Volume: value {A.value_of(find(nodes, 'slider', 'Volume'))}, document text {doc_text(nodes)!r}; want 8 and 'volume 8'")
def check_dialog(bin_dir, tmp):
    """DF6: `show_modal!` (Delete, pressed over AT-SPI) shows a dialog with the dialog role and
    the modal state, and the page outside it is inert: Delete is no longer focusable. `close_modal!`
    (Yes) closes it, and Delete is focusable again."""
    a = App(os.path.join(bin_dir, "dialog"), [], os.path.join(tmp, "dialog.log"))
    try:
        if a.app is None:
            return fail("dialog: not on the AT-SPI bus in 15 s")
        nodes, _ = until(a.app, lambda ns: find(ns, "push button", "Delete") is not None)
        COUNTS["dialog"] = len(nodes)
        delete = need(nodes, "push button", "Delete", "dialog: ")
        if delete is None:
            return
        if find(nodes, "dialog") is not None:
            fail("dialog: a dialog before Delete")
        if not has_state(delete, "focusable"):
            return fail(f"dialog: Delete {sorted(A.states(delete))}, want focusable before the dialog opens")
        A.press(delete, FAILS, "Delete")
        nodes, ok = until(a.app, lambda ns: has_state(find(ns, "dialog"), "modal") and not has_state(find(ns, "push button", "Delete"), "focusable"))
        if SHOW:
            A.dump(nodes)
        dlg = find(nodes, "dialog")
        if not ok:
            delete = find(nodes, "push button", "Delete")
            return fail(f"dialog: after Delete: dialog {sorted(A.states(dlg)) if dlg else None}, Delete {sorted(A.states(delete)) if delete else None}; want a modal dialog and Delete not focusable (inert)")
        if dlg.get_name() != "Really delete?":
            fail(f"dialog: the dialog is named {dlg.get_name()!r}, want 'Really delete?'")
        yes = need(nodes, "push button", "Yes", "dialog: ")
        if yes is None:
            return
        if not has_state(yes, "focusable"):
            fail(f"dialog: Yes {sorted(A.states(yes))}, want focusable (in the dialog)")
        A.press(yes, FAILS, "Yes")
        _, ok = until(a.app, lambda ns: find(ns, "dialog") is None and has_state(find(ns, "push button", "Delete"), "focusable"))
        if not ok:
            fail("dialog: Yes over AT-SPI did not close the dialog (or Delete stayed inert)")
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
    for check in (check_counter, check_todos, check_widgets, check_titles, check_files, check_keys, check_dialog, check_windows):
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
        " SetCurrentValue on a slider; window names that follow their titles; file inputs named, described by their file, pressed (BOINK_CHOOSER) and opened with Enter and Space; the autofocus field focused at the start and the first real key in it, ArrowDown checking the next radio button; a select as a combo box whose list (a list box, the chosen list item selected) Space opens and Return closes; a dialog shown by show_modal! with the modal state, the page out of the focus chain until close_modal!; three windows as frames, one closed and the app quit over AT-SPI"
        + "".join(f"; skipped (not passed): {m}" for m in SKIPS)
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
