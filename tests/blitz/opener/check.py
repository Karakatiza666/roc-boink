#!/usr/bin/env python3
"""What `Desktop.open!` starts is on its own (OP3): opener.roc with fake tools (fake.py).

    check.py real BIN         no window: the harness (`--boink-ui`) and `--boink-run`
                              (tests/blitz/real/run.sh)
    check.py window BIN       a real window, over AT-SPI (through run.sh only: a private
                              D-Bus session)

The app's PATH has one directory with the two fakes, so nothing can be opened. A fake that
runs on must never get a signal and must still run after the app ended, whatever the app does:
get an answer, leave the view, start the next one of `on_click_latest`, quit, close its window.
Every wait has a limit, and the fakes end on their own.

Exit 0 pass, 1 fail, 77 skip (window: no AT-SPI).
"""
import ctypes
import ctypes.util
import os
import signal
import subprocess
import sys
import tempfile
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
QUIT_LIMIT = 1.5  # s: less than the 2 s from a SIGTERM to the SIGKILL of `Process.run!`
fails = []


def lines(path):
    try:
        with open(path) as f:
            return f.read().splitlines()
    except FileNotFoundError:
        return []


def until(test, limit):
    end = time.monotonic() + limit
    while time.monotonic() < end:
        if test():
            return True
        time.sleep(0.05)
    return bool(test())


class Case:
    """One run of the app in a directory of its own. `on`: the modes of the fakes that still
    run when the app ended, one for each."""

    def __init__(self, work, exe, name, on, tools=True):
        self.name, self.exe, self.on = name, exe, on
        self.dir = os.path.join(work, name)
        os.makedirs(os.path.join(self.dir, "bin"))
        if tools:
            with open(os.path.join(HERE, "fake.py")) as f:
                text = f"#!{os.path.realpath(sys.executable)} -I\n" + f.read()
            for t in ("xdg-open", "notify-send"):
                p = os.path.join(self.dir, "bin", t)
                with open(p, "w") as f:
                    f.write(text)
                os.chmod(p, 0o755)
        self.env = dict(os.environ, PATH=os.path.join(self.dir, "bin"), FAKE_DIR=self.dir, XDG_DATA_HOME=self.dir, BOINK_CHECK="1")
        self.out, self.times, self.ended = [], [], 0.0

    def fail(self, why):
        fails.append(f"{self.name}: {why}")

    def log(self):
        return [tuple(l.split(" ", 2)) for l in lines(os.path.join(self.dir, "fake.log"))]

    def count(self, event):
        return sum(1 for _, _, e in self.log() if e.startswith(event))

    def start(self, args):
        self.proc = subprocess.Popen([self.exe] + args, cwd=self.dir, env=self.env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=open(os.path.join(self.dir, "app.err"), "w"), text=True)
        self.reader = threading.Thread(target=self.read, daemon=True)
        self.reader.start()

    def script(self, steps):
        p = os.path.join(self.dir, "script.txt")
        with open(p, "w") as f:
            f.write("\n".join(steps) + "\n")
        self.start(["--boink-ui", p])

    def read(self):
        for l in self.proc.stdout:
            self.times.append(time.monotonic())
            self.out.append(l.rstrip("\n"))
        self.proc.wait()
        self.ended = time.monotonic()

    def last(self, line):
        return max((t for l, t in zip(self.out, self.times) if l == line), default=0.0)

    def join(self, code=0, limit=40):
        """The app's end, with `code`."""
        self.reader.join(limit)
        if self.reader.is_alive():
            self.proc.kill()
            self.reader.join(5)
            self.fail(f"the app did not end in {limit} s")
        elif self.proc.returncode != code:
            self.fail(f"exit {self.proc.returncode}, want {code}\n" + "\n".join([l for l in self.out if "FAIL" in l][:6] + self.out[-4:] + lines(os.path.join(self.dir, "app.err"))[-4:]))

    def alone(self):
        """After the app's end: the fakes were on their own, and run on."""
        time.sleep(0.3)  # a signal sent at the end would be there by now
        log = self.log()
        wrong = [f"{mode}: {e}" for _, mode, e in log if e.startswith(("got ", "write failed")) or (e.startswith("start ") and e != "start null=1,1,1 leader=1")]
        for w in dict.fromkeys(wrong):
            self.fail(f"{wrong.count(w)} fake(s) {w} (want null=1,1,1 leader=1 and no signal)")
        for mode in self.on:
            if not any(m == mode and e.startswith("start") for _, m, e in log):
                self.fail(f"no fake {mode} was started")
        if self.count("ended by itself"):
            self.fail("a fake ended before the check: the run took too long to prove anything")
        # A killed one cannot get to its end.
        open(os.path.join(self.dir, "stop"), "w").close()
        if not until(lambda: self.count("ended by itself") == len(self.on), 5):
            self.fail(f"{self.count('ended by itself')} of {len(self.on)} fakes ran to their own end")


def real(work, exe):
    pool(work, exe)
    cases = []

    def case(name, on, steps, **kw):
        c = Case(work, exe, name, on, **kw)
        c.script(steps)
        cases.append(c)
        return c

    # The answers. `bg`, whose browser runs on, at once; `big` and `quiet`, which run on
    # themselves, after the limit (5 s) and not before; a notification at its end.
    quick = ["fast ok", "fail failed(exit code 3)", "bg ok", "notify-fail failed(exit code 3)"]
    case("answers", ["big", "quiet", "bg"], [
        "click #fast", f'until 3000 expect entry #log "{quick[0]}"',
        "click #fail", f'until 3000 expect entry #log "{quick[1]}"',
        "click #bg", f'until 3000 expect entry #log "{quick[2]}"',
        "click #n-fail", f'until 3000 expect entry #log "{quick[3]}"',
        "click #big", "click #quiet", "click #n-long", "wait 3500",
        f'expect text #log "{", ".join(quick)}"', "expect running 3",
        'until 4000 expect entry #log "big ok"', 'until 1000 expect entry #log "quiet ok"',
        "expect running 1", 'until 4000 expect entry #log "notify-long ok"', "expect running 0"])
    case("missing", [], ["click #fast", 'until 3000 expect text #log "fast failed(xdg-open)"', "click #n-fail", 'until 3000 expect entry #log "notify-fail failed(notify-send)"'], tools=False)
    leave = case("leave", ["quiet", "stubborn", "bg", "big"], [
        "click #bg", 'until 3000 expect entry #log "bg ok"',
        "click #quiet", "click #stubborn", "click #big", "click #n-slow", "wait 1000",
        "click #leave", "until 300 expect running 0", "wait 3000", 'expect text #log "bg ok"'])
    case("latest", ["quiet", "quiet"], [
        "click #latest", "wait 1000", "click #latest", "expect running 1",
        "wait 4500", 'expect text #log ""', 'until 3000 expect text #log "quiet ok"', "expect running 0", "wait 500", 'expect text #log "quiet ok"'])
    quit_ = case("quit", ["quiet", "stubborn", "bg"], ["click #bg", "click #quiet", "click #stubborn", "click #n-slow", "wait 1000"])
    # R17 and the exit check of BOINK_CHECK (one thread, the fds of the start, no live task).
    run = Case(work, exe, "run", ["quiet"])
    run.start(["--boink-run", "exit"])
    cases.append(run)
    for c in cases:
        c.join(4 if c is run else 0)
    for c in (quit_, leave):
        t = c.ended - c.last("> " + ("wait 1000" if c is quit_ else 'expect text #log "bg ok"'))
        if t > QUIT_LIMIT:
            c.fail(f"the app's end took {t:.2f} s, want at most {QUIT_LIMIT} s")
    for c in (quit_, leave):
        if not until(lambda: c.count("sent") == 1, 4):
            c.fail("the notification was not sent")
    for c in cases:
        c.alone()
    return "the answers, a missing tool, a view left, the next of on_click_latest, a quit, exit! and 64 openers at once: none got a signal, each outlived the app"


def pool(work, exe):
    """64 openers that run: no pool thread is held, and one thread waits for them all."""
    c = Case(work, exe, "pool", ["quiet"] * 64)
    c.script(["click #quiet"] * 64 + ["expect running 64", "click #probe", 'until 3000 expect entry #log "probe ok"',
             "click #fast", 'until 3000 expect entry #log "fast ok"', "wait 8000", "expect running 0"])
    if not until(lambda: c.count("start null") >= 65 or c.ended, 15):
        c.fail(f"{c.count('start null')} fakes started, want 65")
    task = f"/proc/{c.proc.pid}/task"
    if os.path.isdir("/proc/self/task") and c.proc.poll() is None:
        names = [n for t in os.listdir(task) for n in lines(f"{task}/{t}/comm")]
        io, waits = sum(n.startswith("boink-io-") for n in names), names.count("boink-open")
        if io > 4 or waits != 1:
            c.fail(f"{io} pool threads and {waits} threads that wait for the openers, want at most 4 and 1")
    c.join()
    c.alone()


def close_window(pid, limit=8.0):
    """WM_DELETE_WINDOW, as a window manager's close button, to the window of process `pid`."""
    x = ctypes.CDLL(ctypes.util.find_library("X11") or "libX11.so.6")
    vp, ul = ctypes.c_void_p, ctypes.c_ulong
    x.XOpenDisplay.restype, x.XDefaultRootWindow.restype, x.XInternAtom.restype = vp, ul, ul
    d = vp(x.XOpenDisplay(None))
    if not d:
        return False

    def atom(n):
        return x.XInternAtom(d, n, 0)

    def window():
        r, p, kids, n = ul(), ul(), ctypes.POINTER(ul)(), ctypes.c_uint()
        x.XQueryTree(d, ul(x.XDefaultRootWindow(d)), ctypes.byref(r), ctypes.byref(p), ctypes.byref(kids), ctypes.byref(n))
        for w in [kids[i] for i in range(n.value)]:
            t, f, items, after, data = ul(), ctypes.c_int(), ul(), ul(), vp()
            x.XGetWindowProperty(d, ul(w), ul(atom(b"_NET_WM_PID")), ctypes.c_long(0), ctypes.c_long(1), 0, ul(6), ctypes.byref(t), ctypes.byref(f), ctypes.byref(items), ctypes.byref(after), ctypes.byref(data))
            if data.value and items.value == 1 and ctypes.cast(data, ctypes.POINTER(ul))[0] == pid:
                return w
        return None

    class Message(ctypes.Structure):
        _fields_ = [("type", ctypes.c_int), ("serial", ul), ("send", ctypes.c_int), ("d", vp), ("w", ul), ("mt", ul), ("fmt", ctypes.c_int), ("l", ctypes.c_long * 5)]

    class Event(ctypes.Union):
        _fields_ = [("m", Message), ("pad", ctypes.c_long * 24)]

    if not until(lambda: window() is not None, limit):
        return False
    e = Event()
    e.m.type, e.m.w, e.m.mt, e.m.fmt, e.m.l[0] = 33, window(), atom(b"WM_PROTOCOLS"), 32, atom(b"WM_DELETE_WINDOW")
    x.XSendEvent(d, ul(e.m.w), 0, ctypes.c_long(0), ctypes.byref(e))
    x.XCloseDisplay(d)
    return True


def window(work, exe):
    sys.path.insert(0, os.path.join(HERE, "..", "..", "dvui", "a11y"))
    if os.environ.get("BOINK_PRIVATE_BUS") != "1" or os.environ.get("HOME") != os.environ.get("BOINK_A11Y_HOME", "-"):
        print("[opener] refusing to run outside a private D-Bus session (use tests/blitz/opener/run.sh)")
        sys.exit(2)
    import atspi as A  # tests/dvui/a11y/atspi.py: exit 77 without python3-gi Atspi

    if A.is_enabled() is None:
        print("[opener] skip: no AT-SPI bus (org.a11y.Bus)")
        sys.exit(77)
    A.set_enabled(True)  # the private session's bus only (run.sh)
    r = A.gdbus("--method", "org.a11y.Bus.GetAddress")
    os.environ["AT_SPI_BUS_ADDRESS"] = r.stdout.strip().strip("(),").strip("'")
    A.Atspi.init()
    modes = ["quiet", "stubborn", "bg", "big"]
    # WL1: on Wayland only the compositor sends a window its close (xdg_toplevel.close), and
    # weston's headless backend has no pointer to press a close button with; no client can
    # close another's window, as WM_DELETE_WINDOW does on X11. The close is checked on X11.
    wayland = bool(os.environ.get("WAYLAND_DISPLAY")) and not os.environ.get("DISPLAY")
    if wayland:
        print("[opener] limit on Wayland: the window closed while openers run: only the compositor closes a window, and weston's headless backend has no pointer for its close button (checked on X11)")
    for how in ("SIGTERM",) if wayland else ("close", "SIGTERM"):
        c = Case(work, exe, how, modes)
        # Self-closing: at most 40 s after the first frame, whatever happens here.
        c.start(["--boink-exit-after", "40000"])
        # A first start on a software renderer, with a cold AT-SPI registry, can take long.
        app = A.find_app(c.proc.pid, 30)
        buttons = {}

        def found():
            buttons.clear()
            buttons.update({n: acc for _, acc, role, n in A.walk(app) if role == "push button"})
            return all(m in buttons for m in modes)

        if app is None or not until(found, 15):
            c.fail(f"not on the AT-SPI bus in time (buttons: {sorted(buttons)}; the app {'runs' if c.proc.poll() is None else f'ended with {c.proc.returncode}'}; its stderr: {lines(os.path.join(c.dir, 'app.err'))[-5:]})")
            c.proc.kill()
            c.join(-9)
            continue
        for m in modes:
            A.press(buttons[m], fails, m)
        # bg is two processes, the opener and its browser.
        if not until(lambda: c.count("start null") == 4 and c.count("browser") == 1 and c.count("wrote 2 MiB") == 1, 4):
            c.fail(f"the fakes did not get going: {c.log()}")
        t = time.monotonic()
        if how == "SIGTERM":
            c.proc.send_signal(signal.SIGTERM)
        elif not close_window(c.proc.pid):
            c.fail("no window to close")
        c.join(-signal.SIGTERM if how == "SIGTERM" else 0, 10)
        if c.ended - t > QUIT_LIMIT:
            c.fail(f"the app's end took {c.ended - t:.2f} s, want at most {QUIT_LIMIT} s")
        c.alone()
    return f"{'a SIGTERM' if wayland else 'a closed window and a SIGTERM'} while four openers run: none got a signal, each outlived the app"


def main():
    with tempfile.TemporaryDirectory(prefix="opener-check.", dir=os.environ["TMPDIR"]) as work:
        done = {"real": real, "window": window}[sys.argv[1]](work, sys.argv[2])
    for f in fails:
        print(f"[opener] FAIL: {f}")
    if fails:
        return 1
    print(f"[opener] {done}")
    return 0


sys.exit(main())
