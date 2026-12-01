#!/usr/bin/env python3
"""Accessibility of the window host over AT-SPI (docs/gpu/DESIGN.md, "Desktop: embedded
assets, accessibility").

    atspi.py EXE [--dump]

Starts EXE (tests/dvui/apps/a11y.roc linked with the window host, AccessKit on) under
X11 from / with an input script that keeps it open, finds its accessible application on
the AT-SPI bus, and checks the roles, names, values, states and focus of its widgets.
Then it presses "Save" through the AT-SPI Action interface (an action request reaching
the app through AccessKit), checks the modal dialog that opens, presses its "OK" and
waits for the app to see both clicks and close. `--dump` prints the accessible tree.

Exit 0 when every check passes, 1 on a failure, 77 when AT-SPI is not available (no
session bus or display, no a11y bus, no python3-gi Atspi): the caller reports a skip.

AccessKit's Linux adapter stays dormant until an assistive technology is announced on
the a11y bus (org.a11y.Status IsEnabled or ScreenReaderEnabled). The script turns
IsEnabled on for the run if it was off and restores it at the end. Every wait has a
time limit; the app is killed if it is still running at the end.

**Only in a private session** (tests/dvui/a11y/private-session.sh, which
tests/dvui/window/run.sh uses): IsEnabled is a session-wide setting that the a11y bus
launcher stores in GSettings (dconf), so turning it on through the user's session bus
changed their desktop settings (and left them changed when a run was killed). main()
refuses to run unless BOINK_PRIVATE_BUS=1 and HOME is BOINK_A11Y_HOME (the private session
sets both). Importing this file (tests/blitz/a11y/check.py does) changes nothing.

    sh tests/dvui/a11y/private-session.sh .tmp/a11y-dvui python3 -I -B tests/dvui/a11y/atspi.py EXE
"""
import ctypes
import ctypes.util
import os
import shutil
import subprocess
import sys
import tempfile
import time
import warnings

warnings.filterwarnings("ignore", category=DeprecationWarning)

try:
    import gi

    gi.require_version("Atspi", "2.0")
    from gi.repository import Atspi
except Exception as e:  # noqa: BLE001
    print(f"[a11y] skip: no python3-gi Atspi ({e})")
    sys.exit(77)

STATUS = ["--session", "--dest", "org.a11y.Bus", "--object-path", "/org/a11y/bus"]
# AT-SPI role names that changed between versions.
ROLES = {"button": "push button"}


def gdbus(*args):
    return subprocess.run(["gdbus", "call", *STATUS, *args], capture_output=True, text=True, timeout=10)


def is_enabled():
    try:
        r = gdbus("--method", "org.freedesktop.DBus.Properties.Get", "org.a11y.Status", "IsEnabled")
    except (OSError, subprocess.TimeoutExpired):
        return None
    if r.returncode != 0:
        return None
    return "true" in r.stdout


def set_enabled(on):
    if not private_session():
        raise RuntimeError("org.a11y.Status IsEnabled is only set inside a private session (private-session.sh)")
    gdbus("--method", "org.freedesktop.DBus.Properties.Set", "org.a11y.Status", "IsEnabled", f"<{'true' if on else 'false'}>")


def walk(acc, depth=0, out=None):
    out = [] if out is None else out
    if acc is None or depth > 40:
        return out
    try:
        name = acc.get_name() or ""
        n = acc.get_child_count()
        role = acc.get_role_name()
    except Exception:  # noqa: BLE001
        return out
    out.append((depth, acc, ROLES.get(role, role), name))
    for i in range(min(n, 500)):
        walk(acc.get_child_at_index(i), depth + 1, out)
    return out


def states(acc):
    return {Atspi.StateType(t).value_nick for t in acc.get_state_set().get_states()}


def text_of(acc):
    try:
        return Atspi.Text.get_text(acc, 0, Atspi.Text.get_character_count(acc))
    except Exception:  # noqa: BLE001
        return None


def value_of(acc):
    try:
        if "Value" not in acc.get_interfaces():
            return None
        return Atspi.Value.get_current_value(acc)
    except Exception:  # noqa: BLE001
        return None


def find_app(pid, limit):
    deadline = time.time() + limit
    while time.time() < deadline:
        desk = Atspi.get_desktop(0)
        for i in range(desk.get_child_count()):
            app = desk.get_child_at_index(i)
            try:
                if app is not None and app.get_process_id() == pid and app.get_child_count() > 0:
                    return app
            except Exception:  # noqa: BLE001
                pass
        time.sleep(0.25)
    return None


def wait_for(app, button, limit=10):
    """The app's nodes once a push button named `button` is there (AccessKit pushes the
    tree after activation, then after each frame)."""
    deadline = time.time() + limit
    nodes = []
    while time.time() < deadline:
        nodes = walk(app)
        if any(r == "push button" and n == button for _, _, r, n in nodes):
            break
        time.sleep(0.25)
    return nodes


def press(acc, fails, what):
    try:
        n = Atspi.Action.get_n_actions(acc)
        names = [Atspi.Action.get_action_name(acc, i) for i in range(n)]
        Atspi.Action.do_action(acc, names.index("click") if "click" in names else 0)
        return True
    except Exception as e:  # noqa: BLE001
        fails.append(f"push button {what}: no click action ({e})")
        return False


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


def on_hidden_display():
    """Whether DISPLAY is the display of scripts/hidden-display.sh: PID 1 of its sandbox is that
    script, with the display's number in its environment (elsewhere PID 1 is not ours to read)."""
    try:
        with open("/proc/1/environ", "rb") as f:
            number = dict(v.split(b"=", 1) for v in f.read().split(b"\0") if b"=" in v).get(b"HD_DISPLAY")
    except OSError:
        return False
    return number is not None and not os.environ.get("WAYLAND_DISPLAY") and os.environ.get("DISPLAY") == f":{number.decode()}"


class Keys:
    """Key presses on the X display, as a keyboard's: XTEST (libXtst, which libatspi links too),
    through ctypes. They go to the window with the X input focus (focus_window). Only on a
    hidden display: on the user's own one they would go to the window the user types in."""

    def __init__(self):
        if not on_hidden_display():
            raise OSError("not on a hidden display (scripts/hidden-display.sh)")
        self.x = ctypes.CDLL(ctypes.util.find_library("X11") or "libX11.so.6")
        self.t = ctypes.CDLL(ctypes.util.find_library("Xtst") or "libXtst.so.6")
        vp, ul = ctypes.c_void_p, ctypes.c_ulong
        self.x.XOpenDisplay.restype, self.x.XOpenDisplay.argtypes = vp, [ctypes.c_char_p]
        self.x.XCloseDisplay.argtypes = [vp]
        self.x.XSync.argtypes = [vp, ctypes.c_int]
        self.x.XStringToKeysym.restype, self.x.XStringToKeysym.argtypes = ul, [ctypes.c_char_p]
        self.x.XKeysymToKeycode.restype, self.x.XKeysymToKeycode.argtypes = ctypes.c_ubyte, [vp, ul]
        self.t.XTestFakeKeyEvent.argtypes = [vp, ctypes.c_uint, ctypes.c_int, ul]
        self.dpy = self.x.XOpenDisplay(None)
        if not self.dpy:
            raise OSError(f"cannot open the X display {os.environ.get('DISPLAY')!r}")

    def send(self, name, down):
        """The key of the keysym `name` ("Return", "space", "Control_L") goes down or up."""
        code = self.x.XKeysymToKeycode(self.dpy, self.x.XStringToKeysym(name.encode()))
        self.t.XTestFakeKeyEvent(self.dpy, code, 1 if down else 0, 0)
        self.x.XSync(self.dpy, 0)

    def press(self, name, held=0.0):
        """A press of `name`, let go after `held` s (the X server repeats it meanwhile)."""
        self.send(name, True)
        try:
            time.sleep(held)
        finally:
            self.send(name, False)

    def close(self):
        self.x.XCloseDisplay(self.dpy)


def dump(nodes):
    for d, acc, r, n in nodes:
        extra = ""
        v = value_of(acc)
        if v is not None:
            extra += f" value={v:g}"
        t = text_of(acc)
        if t:
            extra += f" text={t!r}"
        print(f"{'  ' * d}{r} {n!r}{extra} {sorted(states(acc))}")


def check(exe, show, fails):
    tmp = tempfile.mkdtemp(prefix="a11y.", dir=os.environ.get("TMPDIR"))
    proc = None
    try:
        script = os.path.join(tmp, "a11y.in")
        with open(script, "w") as f:
            f.write('until 25000 expect text #clicks "clicked 2"\nclose\n')
        env = dict(os.environ, SDL_VIDEO_DRIVER="x11", BOINK_LOG="0", BOINK_CHECK="1")
        log = os.path.join(tmp, "app.out")
        with open(log, "w") as out:
            # From / : the image is an embedded asset, nothing is read next to the app.
            proc = subprocess.Popen([exe, "--input", script], cwd="/", env=env, stdout=out, stderr=subprocess.STDOUT)
        Atspi.init()
        app = find_app(proc.pid, 15)
        if app is None:
            fails.append("the app did not appear on the AT-SPI bus in 15 s")
            return 0
        nodes = wait_for(app, "Save")
        if show:
            dump(nodes)

        def one(role, name, among=None):
            for _, acc, r, n in among or nodes:
                if r == role and n == name:
                    return acc
            fails.append(f"no {role} named {name!r}")
            return None

        def has(acc, what, st):
            if acc is not None and st not in states(acc):
                fails.append(f"{what}: not {st} ({sorted(states(acc))})")

        one("frame", "A11y")
        save = one("push button", "Save")
        one("push button", "Close")
        email = one("entry", "Email")
        # (Contains: on a live desktop a stray key press may reach the focused entry.)
        if email is not None and "a@b.c" not in (text_of(email) or ""):
            fails.append(f"entry Email: text {text_of(email)!r}, want 'a@b.c'")
        has(email, "entry Email", "focused")
        has(one("check box", "Remember me"), "check box Remember me", "checked")
        vol = one("slider", "Volume")
        # DVUI reports a slider's fraction (0..1), not the app's range.
        if vol is not None and (value_of(vol) is None or abs(value_of(vol) - 0.4) > 0.005):
            fails.append(f"slider Volume: value {value_of(vol)}, want 0.4 (40 of 0..100)")
        one("panel", "Color")
        one("radio button", "Red")
        has(one("radio button", "Green"), "radio button Green", "checked")
        one("combo box", "Size")
        one("image", "Logo")
        has(one("page tab", "First"), "page tab First", "selected")
        one("page tab", "Second")
        count = len(nodes)
        # Actions through AccessKit: Save (the model opens the dialog), then its OK.
        if save is not None and press(save, fails, "Save"):
            nodes2 = wait_for(app, "OK")
            if show:
                print("-- after Save:")
                dump(nodes2)
            has(one("dialog", "Notice", nodes2), "dialog Notice", "modal")
            ok = one("push button", "OK", nodes2)
            if ok is not None and press(ok, fails, "OK"):
                try:
                    proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    fails.append("pressing OK over AT-SPI did not reach the app (no 'clicked 2' in 10 s)")
        if proc.poll() is not None:
            text = open(log).read()
            if proc.returncode != 0 or "exit check: code 0" not in text:
                fails.append(f"the app exited with {proc.returncode}:\n{text[-1500:]}")
        return count
    finally:
        if proc is not None and proc.poll() is None:
            proc.kill()
            proc.wait()
        shutil.rmtree(tmp, ignore_errors=True)


def private_session():
    """True inside private-session.sh's session (a private bus and HOME)."""
    home = os.environ.get("BOINK_A11Y_HOME")
    return os.environ.get("BOINK_PRIVATE_BUS") == "1" and bool(home) and os.environ.get("HOME") == home


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    if not private_session():
        print("[a11y] refusing to run outside a private D-Bus session with a private HOME: turning AT-SPI on would change the user's session settings (use tests/dvui/a11y/private-session.sh)")
        return 2
    if not os.environ.get("DBUS_SESSION_BUS_ADDRESS") or not os.environ.get("DISPLAY"):
        print("[a11y] skip: no session bus or no X display")
        return 77
    was = is_enabled()
    if was is None:
        print("[a11y] skip: no AT-SPI bus (org.a11y.Bus)")
        return 77
    if not was:
        set_enabled(True)
    fails = []
    try:
        count = check(sys.argv[1], "--dump" in sys.argv, fails)
    finally:
        if not was:
            set_enabled(False)
    for f in fails:
        print(f"[a11y] FAIL: {f}")
    if fails:
        return 1
    print(f"[a11y] AT-SPI: {count} accessible nodes; window, buttons, entry, check box, slider, radios, combo box, image, tabs, dialog (names, roles, value, states, focus); Save and OK pressed over AT-SPI")
    return 0


if __name__ == "__main__":
    sys.exit(main())
