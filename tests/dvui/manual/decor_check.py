#!/usr/bin/env python3
"""The guided check of the window decorations (run it through decor.sh).

    decor_check.py EXE [--replay LOG]

Runs EXE with BOINK_LOG_WINDOW=1 (the host's `[win]` window events, decor.zig) and asks you
to do one thing at a time; each step is checked from the window events, with a time limit:

  1. drag the title bar             `moved` (X11) or, on Wayland, where an app is not told
                                    its position: the compositor's grab (the press on the
                                    bar does not reach the app, the pointer leaves and
                                    comes back at the same point of the window); else it
                                    asks you to confirm
  2. resize from a corner or edge   `resized` to another size
  3. minimize, then restore it      `minimized`, then the window back (`restored`,
     from the dock or task bar      `shown`, `exposed` or `focus`)
  4. maximize, then restore         `maximized`, then `restored`
  5. close it with the title bar    `close`, and the app ends with exit code 0

PASS or FAIL per step, a summary, exit code 1 on any failure. Nothing is injected: you
do every step with your own mouse.

--replay LOG checks a recorded log instead of a live app, without prompts (a self-test of
the checks): `[win]` lines (a run's standard error), split into the steps by lines
`--- STEP` (move, resize, minimize, maximize, close); the lines before the first marker
(mode, size) belong to every step.
"""
import os
import queue
import re
import subprocess
import sys
import threading
import time

STEP_S = 30

STEPS = [
    ("move", "Drag the window by its title bar to another place."),
    ("resize", "Resize the window from its bottom-right corner (or any edge)."),
    ("minimize", "Minimize the window (the bar's first button), then bring it back from the dock or task bar."),
    ("maximize", "Maximize the window (the bar's middle button or the compositor's), then restore it the same way."),
    ("close", "Close the window with its title bar's close button."),
]


class Log:
    def __init__(self, q, replay):
        self.q, self.replay = q, replay
        self.lines = []
        self.main = None
        self.mode = None
        self.ended = False

    def pump(self, timeout):
        end = time.monotonic() + timeout
        while True:
            left = end - time.monotonic()
            try:
                line = self.q.get(timeout=max(0.0, left)) if left > 0 else self.q.get_nowait()
            except queue.Empty:
                return
            if line is None:
                self.ended = True
                return
            if not line.startswith("[win] "):
                continue
            w = line.split()
            if w[1] == "mode":
                self.mode = w[2]
                continue
            m = re.match(r"id=(\d+)", w[2]) if len(w) > 2 else None
            if m and w[1] == "size" and self.main is None:
                self.main = m.group(1)
            if m and self.main is not None and m.group(1) != self.main:
                continue
            self.lines.append(w[1:])
            if self.replay and self.q.empty():
                return

    def kinds(self, n):
        return [w[0] for w in self.lines[n:]]


def check_move(log, n):
    ev = log.lines[n:]
    if any(w[0] == "moved" and (w[2], w[3]) != ("0", "0") for w in ev):
        return "moved"
    # Wayland: no position. The compositor's grab: the press on the bar is not
    # delivered, the pointer leaves the surface during the grab and comes back at
    # about the same point of the window.
    last = None
    for i, w in enumerate(ev):
        if w[0] == "motion":
            last = (float(w[2]), float(w[3]))
        if w[0] == "down":
            last = None
        if w[0] == "leave" and last is not None:
            for v in ev[i + 1:]:
                if v[0] == "motion":
                    x, y = float(v[2]), float(v[3])
                    if abs(x - last[0]) <= 12 and abs(y - last[1]) <= 12:
                        return "the compositor's grab (leave, back at the same point)"
                    break
    return None


def check_resize(log, n):
    ev = [w for w in log.lines[n:] if w[0] == "resized"]
    return "resized to %sx%s" % (ev[-1][2], ev[-1][3]) if ev else None


def check_minimize(log, n):
    k = log.kinds(n)
    if "minimized" not in k:
        return None
    after = k[k.index("minimized") + 1:]
    back = [x for x in after if x in ("restored", "shown", "exposed", "focus")]
    return "minimized, then %s" % back[0] if back else None


def check_maximize(log, n):
    k = log.kinds(n)
    if "maximized" not in k:
        return None
    return "maximized, then restored" if "restored" in k[k.index("maximized") + 1:] else None


def check_close(log, n):
    return "close" if "close" in log.kinds(n) else None


CHECKS = {"move": check_move, "resize": check_resize, "minimize": check_minimize, "maximize": check_maximize, "close": check_close}


def ask(question):
    try:
        return input(question + " [y/N] ").strip().lower() in ("y", "yes")
    except EOFError:
        return False


def replay_main(path):
    head, chunks, cur = [], {}, None
    with open(path) as f:
        for line in f:
            line = line.rstrip("\n")
            if line.startswith("--- "):
                cur = line[4:].strip()
                chunks[cur] = []
            elif cur is None:
                head.append(line)
            else:
                chunks[cur].append(line)
    results = []
    for name, _ in STEPS:
        q = queue.Queue()
        for line in head + chunks.get(name, []):
            q.put(line)
        q.put(None)
        log = Log(q, True)
        log.pump(0.0)
        n = len([1 for line in head if line.startswith("[win] ") and not line.startswith("[win] mode")])
        how = CHECKS[name](log, n)
        results.append((name, how is not None))
        print("%s %s%s" % ("PASS" if how else "FAIL", name, ": " + how if how else ""))
    passed = sum(1 for _, ok in results if ok)
    print("[decor-check] %s: %d of %d passed (replay)" % ("passed" if passed == len(STEPS) else "FAILED", passed, len(STEPS)))
    return 0 if passed == len(STEPS) else 1


def main():
    args = sys.argv[1:]
    replay = None
    if "--replay" in args:
        replay = args[args.index("--replay") + 1]
    q = queue.Queue()
    app = None
    if replay:
        return replay_main(replay)
    else:
        if not args:
            print(__doc__)
            return 2
        env = dict(os.environ, BOINK_LOG_WINDOW="1", BOINK_CHECK="1", BOINK_LOG="0")
        app = subprocess.Popen([args[0]], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, bufsize=1)

        def reader():
            for line in app.stderr:
                if line.startswith("[host] window"):
                    print(line.rstrip())
                q.put(line.rstrip("\n"))
            q.put(None)

        threading.Thread(target=reader, daemon=True).start()
    log = Log(q, replay is not None)
    log.pump(0.0 if replay else 3.0)
    if not replay:
        print("Decorations: %s (app: the host's title bar; server: the compositor's; libdecor; system: the X11 window manager)" % log.mode)
    results = []
    for k, (name, text) in enumerate(STEPS, 1):
        n = len(log.lines)
        if not replay:
            print("\nStep %d of %d: %s (%d s)" % (k, len(STEPS), text, STEP_S))
        how = None
        end = time.monotonic() + (0 if replay else STEP_S)
        while True:
            log.pump(0.0 if replay else 0.2)
            how = CHECKS[name](log, n)
            if how or time.monotonic() >= end or log.ended:
                break
        if replay:
            # Each step takes the log up to its first match, then the next step goes on.
            pass
        if not how and name == "move" and not replay and log.mode in ("app", "server", "libdecor") and not log.ended:
            if ask("No move was reported by the window events (Wayland tells an app no position). Did the window move?"):
                how = "confirmed by you"
        ok = how is not None
        results.append((name, ok))
        print("%s %s%s" % ("PASS" if ok else "FAIL", name, ": " + how if how else ""))
        if log.ended and name != "close":
            print("FAIL the app ended early")
            break
    code = None
    if app is not None:
        try:
            code = app.wait(timeout=10)
        except subprocess.TimeoutExpired:
            app.terminate()
            code = app.wait()
        if code != 0:
            results.append(("exit code 0", False))
            print("FAIL the app exited with code %d" % code)
    passed = sum(1 for _, ok in results if ok)
    print("\n[decor-check] %s: %d of %d passed" % ("passed" if passed == len(results) == len(STEPS) else "FAILED", passed, len(results)))
    return 0 if passed == len(results) == len(STEPS) else 1


if __name__ == "__main__":
    sys.exit(main())
