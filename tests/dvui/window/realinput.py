#!/usr/bin/env python3
"""Real-input regression test of the app-drawn window decorations (decor.zig).

OPT-IN ONLY. This drives the REAL pointer of your desktop session through a virtual
mouse (/dev/uinput, no root when logind gives your user the device). It never runs by
default: tests/dvui/window/run.sh runs it only with BOINK_REAL_INPUT=1, and it refuses
to start without BOINK_REAL_INPUT=1 itself.

    BOINK_REAL_INPUT=1 python3 -I tests/dvui/window/realinput.py EXE [--x11]
    python3 -I tests/dvui/window/realinput.py --dry-run     (no device, no window)

What it does, with the window that EXE opens (BOINK_LOG_WINDOW=1, BOINK_DECOR=app; Wayland,
or X11 through XWayland with --x11):

  0. waits up to 20 s for YOU to move the pointer into the test window (that is the
     consent and also how the driver finds the window: on Wayland an app does not know
     where its window is). It then steers in a closed loop on the `[win] motion` lines
     (window coordinates), so pointer acceleration does not matter.
  1. move: a left drag on the title bar by about 80 x 40 px. Checks: the press is not
     delivered to the app (SDL's hit test gave it to the compositor), and afterwards the
     pointer is at the same point of the window (the window moved with it); on X11 also
     a `moved` event.
  2. resize: a left drag from the bottom-right corner band by about 50 x 35 px. Check:
     `resized` with a larger width and height.
  3. maximize with the bar's button. Check: `maximized`. (Not restore: after it the
     pointer is outside the restored window; restore is checked by the scripted run.)
  4. minimize with the bar's button. Checks: `minimized`, and the pointer no longer
     reaches the window. Then the app is ended with SIGTERM (exit code 0).

Safety: every press is made only when the last event says the pointer is over the
target point of the test window and the window has the keyboard focus (so it is on top
there); moves are small steps inside the window; any `leave` or `blur` aborts the run.
On every exit path (failure, exception, SIGINT, SIGTERM, the 90 s alarm) the button is
released and the device destroyed (the kernel also releases what a destroyed device
held). Only one button is used; no key is ever sent.

--dry-run runs the same steps against a simulated compositor (pointer acceleration, a
move and a resize grab, buttons) and prints the events it would inject: a check of the
driver's logic without touching the session.
"""
import fcntl
import os
import queue
import re
import signal
import struct
import subprocess
import sys
import threading
import time

EV_SYN, EV_KEY, EV_REL = 0, 1, 2
REL_X, REL_Y = 0, 1
BTN_LEFT = 0x110
UI_SET_EVBIT, UI_SET_KEYBIT, UI_SET_RELBIT = 0x40045564, 0x40045565, 0x40045566
UI_DEV_SETUP, UI_DEV_CREATE, UI_DEV_DESTROY = 0x405C5503, 0x5501, 0x5502


class Fail(Exception):
    pass


# ------------------------------------------------------------------ devices

class Uinput:
    """A relative mouse with one button."""

    def __init__(self):
        self.fd = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK)
        self.down = False
        fcntl.ioctl(self.fd, UI_SET_EVBIT, EV_KEY)
        fcntl.ioctl(self.fd, UI_SET_KEYBIT, BTN_LEFT)
        fcntl.ioctl(self.fd, UI_SET_EVBIT, EV_REL)
        fcntl.ioctl(self.fd, UI_SET_RELBIT, REL_X)
        fcntl.ioctl(self.fd, UI_SET_RELBIT, REL_Y)
        setup = struct.pack("HHHH80sI", 0x06, 0x1234, 0x5678, 1, b"boink-decor-test", 0)
        fcntl.ioctl(self.fd, UI_DEV_SETUP, setup)
        fcntl.ioctl(self.fd, UI_DEV_CREATE)
        time.sleep(1.0)  # the compositor picks the device up

    def _ev(self, t, code, value):
        os.write(self.fd, struct.pack("llHHi", 0, 0, t, code, value))

    def rel(self, dx, dy):
        if dx:
            self._ev(EV_REL, REL_X, dx)
        if dy:
            self._ev(EV_REL, REL_Y, dy)
        self._ev(EV_SYN, 0, 0)

    def button(self, down):
        self._ev(EV_KEY, BTN_LEFT, 1 if down else 0)
        self._ev(EV_SYN, 0, 0)
        self.down = down

    def close(self):
        if self.fd is None:
            return
        try:
            if self.down:
                self.button(False)
            time.sleep(0.05)
            fcntl.ioctl(self.fd, UI_DEV_DESTROY)
        finally:
            os.close(self.fd)
            self.fd = None


class Sim:
    """A simulated compositor and app for --dry-run: window at (wx, wy), w x h, the app's
    title bar and buttons as decor.zig lays them out, accelerated pointer motion, move
    and resize grabs, the bar's buttons. Emits the `[win]` lines the host would."""

    def __init__(self, out, x11):
        self.out, self.x11 = out, x11
        self.wx, self.wy, self.w, self.h = 900, 500, 322, 238
        self.px, self.py = 1500.0, 1200.0  # the pointer, outside the window
        self.grab = None
        self.maxed = self.minimized = False
        self.down = False
        self.planned = []
        self.emit("[win] mode app")
        self.emit("[win] focus id=4")
        self.emit("[win] size id=4 %d %d" % (self.w, self.h))
        self.decor()

    def emit(self, line):
        self.out.put(line)

    def decor(self):
        y = 19
        self.emit("[win] decor id=4 bar=37 minimize=%d,%d maximize=%d,%d close=%d,%d" % (self.w - 82, y, self.w - 52, y, self.w - 22, y))

    def inside(self):
        return not self.minimized and self.wx <= self.px < self.wx + self.w and self.wy <= self.py < self.wy + self.h

    def user_enters(self):
        self.px, self.py = self.wx + 150.0, self.wy + 120.0
        self.emit("[win] enter id=4")
        self.motion()

    def motion(self):
        if self.inside():
            self.emit("[win] motion id=4 %.1f %.1f" % (self.px - self.wx, self.py - self.wy))

    def rel(self, dx, dy):
        self.planned.append("rel %+d %+d" % (dx, dy))
        f = lambda d: d * (1.0 if abs(d) <= 3 else 1.6)  # pointer acceleration
        was = self.inside()
        self.px += f(dx)
        self.py += f(dy)
        if self.grab == "move":
            self.wx += f(dx)
            self.wy += f(dy)
            return
        if self.grab == "resize":
            self.w += f(dx)
            self.h += f(dy)
            return
        if was and not self.inside():
            self.emit("[win] leave id=4")
        self.motion()

    def button(self, down):
        self.planned.append("button %s" % ("down" if down else "up"))
        self.down = down
        x, y = self.px - self.wx, self.py - self.wy
        if down:
            if not self.maxed and (x >= self.w - 5 and y >= self.h - 5):
                self.grab = "resize"
            elif y < 37 and x < self.w - 100:
                self.grab = "move"
            else:
                self.emit("[win] down id=4 1 %.1f %.1f" % (x, y))
            return
        if self.grab == "move":
            self.grab = None
            if self.x11:
                self.emit("[win] moved id=4 %d %d" % (self.wx, self.wy))
            return
        if self.grab == "resize":
            self.grab = None
            self.w, self.h = round(self.w), round(self.h)
            self.emit("[win] resized id=4 %d %d" % (self.w, self.h))
            self.decor()
            return
        self.emit("[win] up id=4 1 %.1f %.1f" % (x, y))
        for name, bx in (("minimize", self.w - 82), ("maximize", self.w - 52)):
            if abs(x - bx) <= 12 and abs(y - 19) <= 12:
                if name == "minimize":
                    self.minimized = True
                    self.emit("[win] minimized id=4")
                    self.emit("[win] leave id=4")
                elif self.maxed:
                    self.maxed = False
                    self.wx, self.wy, self.w, self.h = self.saved
                    self.emit("[win] restored id=4")
                    self.decor()
                    self.motion()
                else:
                    self.maxed = True
                    self.saved = (self.wx, self.wy, self.w, self.h)
                    self.wx, self.wy, self.w, self.h = 0, 32, 2560, 1500
                    self.emit("[win] maximized id=4")
                    self.decor()
                    self.motion()

    def close(self):
        pass


# ------------------------------------------------------------------ the app's events

class Events:
    def __init__(self, q, verbose):
        self.q, self.verbose = q, verbose
        self.main = None
        self.size = None
        self.buttons = {}
        self.bar = 0
        self.pos = None
        self.pos_seq = 0
        self.focused = False
        self.inside = False
        self.log = []

    def pump(self, timeout=0.0):
        """Take the lines queued so far (waiting up to `timeout` for the first)."""
        end = time.monotonic() + timeout
        got = False
        while True:
            left = end - time.monotonic()
            try:
                line = self.q.get(timeout=left) if (left > 0 and not got) else self.q.get_nowait()
            except queue.Empty:
                return got
            got = True
            self.take(line)

    def take(self, line):
        if line is None:
            raise Fail("the app ended")
        if not line.startswith("[win] "):
            return
        if self.verbose:
            print("  " + line)
        w = line.split()
        kind = w[1]
        m = re.match(r"id=(\d+)", w[2]) if len(w) > 2 else None
        wid = int(m.group(1)) if m else None
        if kind == "size" and self.main is None:
            self.main, self.size = wid, (int(w[3]), int(w[4]))
        if wid is not None and self.main is not None and wid != self.main:
            return
        self.log.append(line)
        if kind == "decor":
            self.bar = int(w[3].split("=")[1])
            for part in w[4:]:
                name, xy = part.split("=")
                x, y = xy.split(",")
                self.buttons[name] = (float(x), float(y))
        elif kind == "motion":
            self.pos = (float(w[3]), float(w[4]))
            self.pos_seq += 1
            self.inside = True
        elif kind == "resized":
            self.size = (int(w[3]), int(w[4]))
        elif kind == "focus":
            self.focused = True
        elif kind == "blur":
            self.focused = False
        elif kind == "enter":
            self.inside = True
        elif kind == "leave":
            self.inside = False

    def since(self, n, kind):
        return [l for l in self.log[n:] if l.split()[1] == kind]

    def wait_for(self, kind, n, timeout, dev=None):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if self.since(n, kind):
                return self.since(n, kind)[0]
            self.pump(0.05)
        raise Fail("no `%s` event within %.1f s" % (kind, timeout))


# ------------------------------------------------------------------ the steps

def settle(ev, dev, sim, t):
    if sim is None:
        time.sleep(t)
    ev.pump(0.0 if sim else 0.02)


def nudge_pos(ev, dev, sim):
    """A fresh pointer position: a 1 px step right and back."""
    seq = ev.pos_seq
    dev.rel(1, 0)
    ev.pump(0.3)
    dev.rel(-1, 0)
    end = time.monotonic() + 0.5
    while ev.pos_seq < seq + 2 and time.monotonic() < end:
        ev.pump(0.05)
    if ev.pos_seq == seq:
        raise Fail("no motion event: the pointer is not over the test window")
    return ev.pos


def steer(ev, dev, sim, tx, ty, tol=1.0):
    """Closed loop to window point (tx, ty): small steps, never out of the window."""
    for _ in range(400):
        ev.pump(0.0)
        if not ev.inside:
            raise Fail("the pointer left the test window (stopped)")
        x, y = ev.pos
        ex, ey = tx - x, ty - y
        if abs(ex) <= tol and abs(ey) <= tol:
            return
        step = lambda e: 0 if abs(e) <= tol else (int(max(-10, min(10, e * 0.4))) or (1 if e > 0 else -1)) if abs(e) > 6 else (1 if e > 0 else -1)
        seq = ev.pos_seq
        dev.rel(step(ex), step(ey))
        end = time.monotonic() + 0.3
        while ev.pos_seq == seq and time.monotonic() < end:
            ev.pump(0.03)
    raise Fail("could not steer the pointer to %.0f,%.0f (at %s)" % (tx, ty, ev.pos))


def guard(ev, what):
    """Only press over the test window while it has the focus."""
    ev.pump(0.0)
    if not ev.focused:
        raise Fail("%s: the test window does not have the focus (not pressing)" % what)
    if not ev.inside:
        raise Fail("%s: the pointer is not over the test window (not pressing)" % what)


def click(ev, dev, sim, what):
    guard(ev, what)
    dev.button(True)
    settle(ev, dev, sim, 0.08)
    dev.button(False)
    settle(ev, dev, sim, 0.2)


def drag(ev, dev, sim, what, dx, dy, steps):
    guard(ev, what)
    dev.button(True)
    settle(ev, dev, sim, 0.15)
    for _ in range(steps):
        dev.rel(dx, dy)
        settle(ev, dev, sim, 0.02)
    settle(ev, dev, sim, 0.1)
    dev.button(False)
    settle(ev, dev, sim, 0.5)


def run_steps(ev, dev, sim, x11, results):
    def step(name, fn):
        try:
            fn()
            results.append((name, True, ""))
            print("PASS %s" % name)
        except Fail as e:
            results.append((name, False, str(e)))
            print("FAIL %s: %s" % (name, e))
            raise

    def wait_ready():
        end = time.monotonic() + 15
        while (ev.main is None or "maximize" not in ev.buttons or ev.buttons["minimize"] == ev.buttons["close"]) and time.monotonic() < end:
            ev.pump(0.1)
        if "maximize" not in ev.buttons:
            raise Fail("no `[win] decor` line: not the app-drawn title bar (BOINK_DECOR=app?)")
        print("Move the pointer into the test window now (20 s); it is then driven for about 10 s.")
        if sim:
            sim.user_enters()
        end = time.monotonic() + 20
        while ev.pos is None and time.monotonic() < end:
            ev.pump(0.1)
        if ev.pos is None:
            raise Fail("the pointer did not come into the test window within 20 s")
        end = time.monotonic() + 5
        while not ev.focused and time.monotonic() < end:
            ev.pump(0.1)
        w, h = ev.size
        steer(ev, dev, sim, w / 2, h / 2)

    def move():
        bx = min(50.0, ev.buttons["minimize"][0] - 40)
        by = ev.bar / 2
        steer(ev, dev, sim, bx, by)
        n = len(ev.log)
        drag(ev, dev, sim, "move", 10, 5, 8)
        if ev.since(n, "down"):
            raise Fail("the press on the bar reached the app (no hit test)")
        x, y = nudge_pos(ev, dev, sim)
        if abs(x - bx) > 8 or abs(y - by) > 8:
            raise Fail("the window did not follow the pointer: pointer at %.0f,%.0f of the window, was %.0f,%.0f" % (x, y, bx, by))
        if x11 and not ev.since(n, "moved"):
            raise Fail("no `moved` event (X11)")

    def resize():
        w, h = ev.size
        steer(ev, dev, sim, w - 2, h - 2, tol=0.6)
        n = len(ev.log)
        drag(ev, dev, sim, "resize", 6, 4, 6)
        line = ev.wait_for("resized", n, 2.0)
        nw, nh = int(line.split()[3]), int(line.split()[4])
        if nw <= w or nh <= h:
            raise Fail("resized to %dx%d from %dx%d: not larger" % (nw, nh, w, h))

    def maximize():
        # Restore is not driven here: after it the pointer is where the maximized window's
        # button was, outside the restored window (the scripted `decor maximize` run and
        # the guided check cover it).
        steer(ev, dev, sim, ev.size[0] / 2, ev.size[1] / 2)
        settle(ev, dev, sim, 0.3)
        nudge_pos(ev, dev, sim)
        steer(ev, dev, sim, *ev.buttons["maximize"])
        n = len(ev.log)
        click(ev, dev, sim, "maximize")
        ev.wait_for("maximized", n, 3.0)

    def minimize():
        settle(ev, dev, sim, 0.3)
        nudge_pos(ev, dev, sim)
        steer(ev, dev, sim, *ev.buttons["minimize"])
        n = len(ev.log)
        click(ev, dev, sim, "minimize")
        ev.wait_for("minimized", n, 3.0)
        settle(ev, dev, sim, 0.3)
        seq = ev.pos_seq
        for d in (3, -3, 3, -3):
            dev.rel(d, 0)
            settle(ev, dev, sim, 0.1)
        ev.pump(0.3)
        if ev.pos_seq != seq:
            raise Fail("the pointer still reaches the window after `minimized`")

    step("find the window (you move the pointer in)", wait_ready)
    step("move: drag the title bar", move)
    step("resize: drag the bottom-right corner", resize)
    step("maximize with the bar's button", maximize)
    step("minimize with the bar's button (from maximized)", minimize)


# ------------------------------------------------------------------ main

def main():
    args = sys.argv[1:]
    dry = "--dry-run" in args
    x11 = "--x11" in args
    verbose = "-v" in args
    rest = [a for a in args if not a.startswith("-")]
    q = queue.Queue()
    results = []
    dev = app = sim = None

    def on_signal(sig, _frame):
        raise Fail("signal %d" % sig)

    for s in (signal.SIGINT, signal.SIGTERM, signal.SIGALRM, signal.SIGHUP):
        signal.signal(s, on_signal)
    signal.alarm(90)
    code = 1
    try:
        if dry:
            sim = dev = Sim(q, x11)
        else:
            if os.environ.get("BOINK_REAL_INPUT") != "1":
                print("[realinput] refusing: this moves your real pointer; set BOINK_REAL_INPUT=1 to run it")
                return 2
            if not rest:
                print(__doc__)
                return 2
            if not os.access("/dev/uinput", os.W_OK):
                print("[realinput] skipped: /dev/uinput is not writable by this user (no root is used)")
                return 3
            env = dict(os.environ, BOINK_LOG_WINDOW="1", BOINK_DECOR="app", BOINK_CHECK="1", BOINK_LOG="0")
            env.pop("SDL_VIDEO_DRIVER", None)
            env["BOINK_VIDEO"] = "x11" if x11 else "wayland"
            app = subprocess.Popen([rest[0]], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, bufsize=1)

            def reader():
                for line in app.stderr:
                    q.put(line.rstrip("\n"))
                q.put(None)

            threading.Thread(target=reader, daemon=True).start()
            dev = Uinput()
        ev = Events(q, verbose)
        try:
            run_steps(ev, dev, sim, x11, results)
        except Fail:
            pass
        if dry:
            print("[realinput] dry run: %d events would be injected: %s ..." % (len(sim.planned), ", ".join(sim.planned[:12])))
        code = 0 if results and all(ok for _, ok, _ in results) and len(results) == 5 else 1
    except Fail as e:
        print("FAIL: %s" % e)
        code = 1
    finally:
        signal.alarm(0)
        if dev is not None:
            dev.close()
        if app is not None:
            if app.poll() is None:
                app.terminate()
            try:
                rc = app.wait(timeout=10)
            except subprocess.TimeoutExpired:
                app.kill()
                rc = app.wait()
            if rc != 0:
                print("FAIL: the app exited with code %d" % rc)
                code = 1
    passed = sum(1 for _, ok, _ in results if ok)
    print("[realinput] %s: %d of 5 steps passed%s" % ("passed" if code == 0 else "FAILED", passed, " (dry run)" if dry else ""))
    return code


if __name__ == "__main__":
    sys.exit(main())
