#!/usr/bin/env python3
"""Real windows on Wayland (BL1): the counter and the template TodoMVC in a headless weston.

    check.py COUNTER_BIN TODOMVC_BIN        (through run.sh only)

Each app runs with WAYLAND_DEBUG=1 (libwayland prints every request and event) and must open a
toplevel (the compositor configures it), draw (attach a buffer and commit), take an action (over
AT-SPI: weston's headless backend has no pointer and no keyboard), show its result and draw again,
and close (`--boink-exit-after`) with status 0. Nothing but Wayland can have shown them: there is
no X server in the sandbox and no DISPLAY. The control: with the compositor's socket taken away,
the counter must fail to open.

Exit 0 pass, 1 fail, 77 skip (no AT-SPI).
"""
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "dvui", "a11y"))

if os.environ.get("BOINK_PRIVATE_BUS") != "1" or os.environ.get("HOME") != os.environ.get("BOINK_A11Y_HOME", "-"):
    print("[wayland] refusing to run outside a private D-Bus session (use tests/blitz/wayland/run.sh)")
    sys.exit(2)
SOCKET = os.environ.get("WAYLAND_DISPLAY", "")
if os.path.basename(SOCKET) != "hidden-wayland":
    print(f"[wayland] refusing the compositor {SOCKET!r} (use scripts/hidden-display.sh --wayland)")
    sys.exit(2)

try:
    import atspi as A  # tests/dvui/a11y/atspi.py
    from gi.repository import Atspi
except SystemExit:
    raise
except Exception as e:  # noqa: BLE001
    print(f"[wayland] skip: no python3-gi Atspi ({e})")
    sys.exit(77)

EXIT_AFTER = 12000  # ms after the first frame
fails = []


def until(test, limit=8.0):
    deadline = time.time() + limit
    while time.time() < deadline:
        if test():
            return True
        time.sleep(0.05)
    return False


def read(path):
    with open(path, errors="replace") as f:
        return f.read()


def frames(log):
    """The commits of the toplevel's surface that had a buffer attached."""
    text = read(log)
    m = re.search(r"get_xdg_surface\(new id xdg_surface[#@](\d+), wl_surface[#@](\d+)\)", text)
    if not m:
        return 0
    s = m[2]
    return len(re.findall(rf"wl_surface[#@]{s}\.attach\(wl_buffer", text))


def counter(app):
    nodes = A.walk(app)
    plus = [a for _, a, role, n in nodes if role == "push button" and n == "+"]
    if len(plus) != 1:
        return f"no + button in {[(r, n) for _, _, r, n in nodes]}"
    A.press(plus[0], fails, "+")
    seen = []

    def shown():
        seen[:] = [A.text_of(a) or "" for _, a, role, _ in A.walk(app) if role.startswith("document")]
        return any("1" in t for t in seen)
    return None if until(shown, 4) else f"the document does not show 1: {seen}"


def todomvc(app):
    entry = [a for _, a, role, _ in A.walk(app) if role in ("entry", "text") and "EditableText" in a.get_interfaces()]
    if len(entry) != 1:
        return f"no text field in {[(r, n) for _, _, r, n in A.walk(app)]}"
    if not Atspi.EditableText.set_text_contents(entry[0], "milk"):
        return "SetTextContents failed"
    return None if until(lambda: A.text_of(entry[0]) == "milk") else f"the field has {A.text_of(entry[0])!r}"


def run(name, exe, act):
    log = os.path.join(os.environ["HOME"], f"{name}.log")
    before = len(fails)
    with open(log, "w") as out:
        p = subprocess.Popen([exe, "--boink-check", "--boink-exit-after", str(EXIT_AFTER)], env=dict(os.environ, WAYLAND_DEBUG="1"), stdout=out, stderr=subprocess.STDOUT)
    try:
        app = A.find_app(p.pid, 15)
        if app is None:
            fails.append(f"{name}: not on the AT-SPI bus in 15 s")
        else:
            if not until(lambda: re.search(r"xdg_toplevel[#@]\d+\.configure\(", read(log))):
                fails.append(f"{name}: no configured toplevel")
            if not until(lambda: frames(log) > 0):
                fails.append(f"{name}: no frame")
            # The frames of the start are over: one after the action is the action's.
            drawn = frames(log)
            since = time.time()

            def still():
                nonlocal drawn, since
                if frames(log) != drawn:
                    drawn, since = frames(log), time.time()
                return time.time() - since >= 1
            if not until(still, 5):
                fails.append(f"{name}: it draws frames without end")
            error = act(app)
            if error:
                fails.append(f"{name}: {error}")
            elif not until(lambda: frames(log) > drawn):
                fails.append(f"{name}: the action drew no frame (still {drawn})")
        try:
            code = p.wait(timeout=EXIT_AFTER / 1000 + 15)
            if code != 0:
                fails.append(f"{name}: exit {code}")
        except subprocess.TimeoutExpired:
            fails.append(f"{name}: did not close")
    finally:
        if p.poll() is None:
            p.kill()
            p.wait()
    if len(fails) > before:
        lines = read(log).splitlines()
        print("\n".join(l[:200] for l in lines if not re.match(r"\[ *\d+\.\d+\]", l)))
        print("\n".join(l[:160] for l in lines[-25:]))
    else:
        kde = sorted(set(re.findall(r"registry[#@]\d+\.(?:global|bind)\(.*(org_kde\w+)", read(log))))
        print(f"[wayland] {name}: opened, {frames(log)} frames, took an action, closed (KDE globals seen or bound: {kde or 'none'})")


def main():
    exes = sys.argv[1:3]
    if os.environ.get("DISPLAY"):
        fails.append("DISPLAY is set")
    x = [l.split()[-1] for l in open("/proc/net/unix") if ".X11-unix" in l]
    if x or os.listdir("/tmp/.X11-unix"):
        fails.append(f"an X server is there: {x}")
    if A.is_enabled() is None:
        print("[wayland] skip: no AT-SPI bus (org.a11y.Bus)")
        return 77
    A.set_enabled(True)  # the private session's bus only (run.sh)
    r = A.gdbus("--method", "org.a11y.Bus.GetAddress")
    addr = r.stdout.strip().strip("(),").strip("'") if r.returncode == 0 else ""
    if not addr:
        print("[wayland] skip: the private a11y bus has no address")
        return 77
    os.environ["AT_SPI_BUS_ADDRESS"] = addr
    Atspi.init()
    run("counter", exes[0], counter)
    run("todomvc_tpl", exes[1], todomvc)
    # The control: no socket, no window.
    os.rename(SOCKET, SOCKET + ".away")
    try:
        r = subprocess.run([exes[0], "--boink-exit-after", "1000"], capture_output=True, text=True, timeout=30)
        if r.returncode == 0 or "no event loop" not in r.stderr:
            fails.append(f"without the compositor's socket the counter did not fail to open: exit {r.returncode}, {r.stderr[-300:]!r}")
        else:
            print(f"[wayland] control: without the socket the counter opens nothing (exit {r.returncode})")
    except subprocess.TimeoutExpired:
        fails.append("without the compositor's socket the counter ran on")
    finally:
        os.rename(SOCKET + ".away", SOCKET)
    for f in fails:
        print(f"[wayland] FAIL: {f}")
    return 1 if fails else 0


sys.exit(main())
