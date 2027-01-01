#!/usr/bin/env python3
"""Loads in a template app in the booted simulator (K3, docs/LOAD_DESIGN.md 10), for the section ios-live of the Mac job (macos.yml).

    python3 -I tests/ios/k3_check.py APP_ID OUT_DIR

The app is tests/android/k3_tpl built for iOS, installed. Its URLs have the base http://127.0.0.1:8765: this script serves them
on that port and starts the app with the probe of Live/Probe.swift (the step `tree` logs the mirror tree). It checks the whole
tree before and after "next" (the texts, and no other view) and that there are 4 requests.
"""
import http.server
import os
import subprocess
import sys
import threading
import time

PORT = 8765
ANSWERS = {"/u/2": "bob", "/u/3": "cy", "/u/4": "di", "/u/5": "eve"}
STEPS = ["tree", "press next", "tree"]


def column(*texts):
    return '(window (column (text "title") ' + " ".join(f"(text {t})" for t in texts) + ' (button "next")))'


# The tree at each `tree` step, by the number of the step (the recording sink's `dump`, tests/android/k3.out, on one line).
WANT = {1: column('"beside " "bob"', '"inline " "cy"', '"di"'), 3: column('"beside " "cy"', '"inline " "di"', '"eve"')}


class Server:
    """Serves ANSWERS on 127.0.0.1:PORT and keeps the path of each request."""

    def __init__(self):
        self.hits = []
        hits = self.hits

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                hits.append(self.path)
                data = ANSWERS.get(self.path, "missing").encode()
                self.send_response(200 if self.path in ANSWERS else 404)
                self.send_header("Content-Type", "text/plain")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def log_message(self, *_):
                pass

        self.httpd = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def stop(self):
        self.httpd.shutdown()


def check(text, hits):
    lines = [ln.rstrip("\r") for ln in text.split("\n")]
    bad = []
    for k, want in WANT.items():
        head = f"[host] ios tree {k}: "
        got = [ln[len(head):] for ln in lines if ln.startswith(head)]
        if got != [want]:
            bad.append(f"tree at step {k}: {got}, want {want}")
    if "[host] ios nav done" not in lines:
        bad.append("no '[host] ios nav done'")
    if any("not done" in ln or "boink-ios:" in ln for ln in lines):
        bad.append("a step 'not done' or a fatal line 'boink-ios:'")
    if sorted(hits) != sorted(ANSWERS):
        bad.append(f"the requests are {sorted(hits)}, want {sorted(ANSWERS)}")
    return bad


def main():
    if len(sys.argv) != 3:
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 2
    app, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    server = Server()
    console = os.path.join(out, "k3.txt")
    try:
        env = dict(os.environ, SIMCTL_CHILD_BOINK_IOS_PROBE="nav:" + ",".join(STEPS))
        with open(console, "w") as f:
            p = subprocess.Popen(["xcrun", "simctl", "launch", "--console-pty", "--terminate-running-process", "booted", app],
                                 stdout=f, stderr=f, env=env)
            try:
                end = time.time() + 60
                while time.time() < end:
                    if "ios nav done" in open(console, errors="replace").read():
                        break
                    time.sleep(1)
                subprocess.run(["xcrun", "simctl", "io", "booted", "screenshot", os.path.join(out, "k3.png")], timeout=120, check=False)
            finally:
                subprocess.run(["xcrun", "simctl", "terminate", "booted", app], timeout=120, check=False)
                try:
                    p.wait(timeout=60)
                except subprocess.TimeoutExpired:
                    p.kill()
        text = open(console, errors="replace").read().replace("\r", "")
        print("\n".join(ln for ln in text.splitlines() if "ios nav" in ln or "ios tree" in ln))
        print(f"[ios-k3] requests {sorted(server.hits)}")
        bad = check(text, server.hits)
    finally:
        server.stop()
    for b in bad:
        print("[ios-k3] FAIL: " + b)
    if not bad:
        print("[ios-k3] PASS: 4 requests, the texts before and after next, no extra view")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
