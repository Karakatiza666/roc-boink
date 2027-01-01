#!/usr/bin/env python3
"""`Loaded` and `View.load` in the live iOS app in the booted simulator (docs/LOAD_DESIGN.md 3, LD4), for the section ios-live of the Mac job (macos.yml).

    python3 -I tests/ios/loads_check.py APP_ID OUT_DIR

The app is tests/spec/loads_l3/android.roc built for iOS, with `base_url` set to http://127.0.0.1:8767, installed. This script
serves its requests on that port, with the answers and delays below, and starts the app with the probe of Live/Probe.swift
(`BOINK_IOS_PROBE=nav:...`): each step 1.5 s after the one before, then the texts of the tree 1.1 s after it. It checks the
texts of each step and the number of requests of each URL. The cases are those of tests/spec/specs/loads.scm: a chain, two
caches with one key (B2), a failed reload that keeps the value (B6), a `set` during a load (B4), a canceled first load that
stays canceled until `reload` (B1), a server that fails with a slow failed part (2 requests), a handler's load canceled by its
key, and `keep: 1` (an eviction, three shown keys).
"""
import http.server
import os
import re
import subprocess
import sys
import threading
import time

PORT = 8767

# PATH: the answers in order (the last one repeats): (status, body, seconds before the answer). The app's round stays 0,
# so one URL of the user has the answers of each step.
ANSWERS = {
    "/u/1/r0": [(200, "ann", 0.3), (500, "down", 0.3), (200, "late", 3.0), (200, "ann2", 0.3)],
    "/u/2/r0": [(200, "late bob", 3.0), (200, "bob", 0.3)],
    "/u/3/r0": [(500, "down", 0.4)],
    "/u/9/r0": [(200, "nine", 3.0)],
    "/p/ann": [(200, "p1", 0.1)],
    "/p/eve": [(200, "p2", 0.1)],
    "/p/ann2": [(200, "p3", 0.1)],
}
for n in (1, 2, 3):
    ANSWERS[f"/o/{n}"] = [(200, f"other{n}", 0.1)]
for n in range(1, 7):
    ANSWERS[f"/r/{n}"] = [(200, f"r{n}", 0.1)]

# The steps of the probe, and for each step K the texts that the tree must contain 1.1 s after it.
STEPS = ["press home", "press reload", "press reload", "press set", "press reload", "press next", "press cancel", "press away",
         "press home", "press reload", "press next", "press fetch 9", "press stop 9", "press rows 1", "press rows 2",
         "press rows 3", "press rows 1", "press rows 4 5 6"]
WANT = {
    1: ["user: ann", "projects: p1", "other: other1", "part: shown"],
    2: ["user: ann", "problem: failed", "busy: no", "projects: p1"],
    3: ["user: ann", "busy: yes"],
    4: ["user: eve", "busy: no", "problem: none", "projects: p2"],
    5: ["user: ann2", "projects: p3"],
    6: ["user: loading"],
    7: ["user: canceled", "projects: canceled"],
    9: ["user: canceled", "part: failed"],
    10: ["user: bob"],
    11: ["user: failed"],
    12: ["nine: loading busy"],
    13: ["nine: canceled idle"],
    14: ["rows: r1"],
    15: ["rows: r2"],
    16: ["rows: r3"],
    17: ["rows: r1"],
    18: ["rows: r4 r5 r6"],
}
# The requests of each URL at the end.
COUNTS = {"/u/1/r0": 4, "/u/2/r0": 2, "/u/3/r0": 2, "/u/9/r0": 1, "/o/1": 1, "/o/2": 1, "/o/3": 1, "/p/ann": 1, "/p/eve": 1, "/p/ann2": 1,
          "/r/1": 2, "/r/2": 1, "/r/3": 1, "/r/4": 1, "/r/5": 1, "/r/6": 1}


class Server:
    """Serves ANSWERS on 127.0.0.1:PORT and counts the requests of each path."""

    def __init__(self):
        self.hits = []
        lock = threading.Lock()
        hits = self.hits

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                with lock:
                    k = sum(1 for h in hits if h == self.path)
                    hits.append(self.path)
                answers = ANSWERS.get(self.path, [(404, "missing", 0)])
                status, body, wait = answers[min(k, len(answers) - 1)]
                time.sleep(wait)
                data = body.encode()
                try:
                    self.send_response(status)
                    self.send_header("Content-Type", "text/plain")
                    self.send_header("Content-Length", str(len(data)))
                    self.end_headers()
                    self.wfile.write(data)
                except OSError:
                    pass

            def log_message(self, *_):
                pass

        self.httpd = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def count(self, path):
        return sum(1 for h in self.hits if h == path)

    def stop(self):
        self.httpd.shutdown()


def check(text, server):
    lines = [ln.rstrip("\r") for ln in text.split("\n")]
    bad = []
    for k, step in enumerate(STEPS, 1):
        head = f"[host] ios nav {k} {step}: "
        got = [ln[len(head):] for ln in lines if ln.startswith(head)]
        if len(got) != 1 or got[0] == "not done":
            bad.append(f"step {k} {step}: {len(got)} lines {got[:1]}")
            continue
        m = re.search(r"texts=(.*)$", got[0])
        texts = m.group(1) if m else ""
        for w in WANT.get(k, []):
            if w not in texts:
                bad.append(f"step {k} {step}: no '{w}' in {texts}")
    if "[host] ios nav done" not in lines:
        bad.append("no '[host] ios nav done'")
    if any("boink-ios:" in ln for ln in lines):
        bad.append("a fatal line 'boink-ios:'")
    for path, n in COUNTS.items():
        if server.count(path) != n:
            bad.append(f"{path}: {server.count(path)} requests, want {n}")
    return bad


def main():
    if len(sys.argv) != 3:
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 2
    app, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    server = Server()
    console = os.path.join(out, "loads.txt")
    try:
        env = dict(os.environ, SIMCTL_CHILD_BOINK_IOS_PROBE="nav:" + ",".join(STEPS))
        with open(console, "w") as f:
            p = subprocess.Popen(["xcrun", "simctl", "launch", "--console-pty", "--terminate-running-process", "booted", app],
                                 stdout=f, stderr=f, env=env)
            try:
                end = time.time() + 120
                while time.time() < end:
                    if "ios nav done" in open(console, errors="replace").read():
                        break
                    time.sleep(1)
                # The late answers (3 s) end after the last step.
                time.sleep(4)
                subprocess.run(["xcrun", "simctl", "io", "booted", "screenshot", os.path.join(out, "loads.png")], timeout=120, check=False)
            finally:
                subprocess.run(["xcrun", "simctl", "terminate", "booted", app], timeout=120, check=False)
                try:
                    p.wait(timeout=60)
                except subprocess.TimeoutExpired:
                    p.kill()
        text = open(console, errors="replace").read().replace("\r", "")
        print("\n".join(ln for ln in text.splitlines() if "ios nav" in ln))
        print(f"[ios-loads] requests {sorted(server.hits)}")
        bad = check(text, server)
    finally:
        server.stop()
    for b in bad:
        print("[ios-loads] FAIL: " + b)
    if not bad:
        print("[ios-loads] PASS: the chain, B1 to B6, the slow failed part, the canceled task, the sweep")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
