#!/usr/bin/env python3
"""Remote images of the live iOS app in the booted simulator: images_check.py APP_ID OUT_DIR (the app of tests/android/images,
built for iOS with the base http://127.0.0.1:8766, installed; the section ios-live of the Mac job, .github/workflows/macos.yml).

It serves the files of tests/android/images.py and starts the app twice. First start: each URL is asked for once (three images
have one of them), the large image is decoded small, the missing one fails with 404. Second start, a new process: only the
missing one is asked for. Screenshots: placeholder.png (the slow image still loads), loaded.png, cached.png.
"""
import importlib.util
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("images", os.path.join(HERE, "..", "android", "images.py"))
images = importlib.util.module_from_spec(spec)
spec.loader.exec_module(images)
ASKED = ["/big.png", "/missing.png", "/red.png", "/slow.png", "/small.png"]


def simctl(*args, **kw):
    return subprocess.run(["xcrun", "simctl", *args], timeout=120, **kw)


def main():
    app, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    server = images.Server()
    fails = []
    try:
        for start, shots in (("first", ["placeholder", "loaded"]), ("second", ["cached"])):
            before = len(server.hits)
            console = os.path.join(out, start + ".txt")
            with open(console, "w") as f:
                p = subprocess.Popen(["xcrun", "simctl", "launch", "--console-pty", "--terminate-running-process", "booted", app], stdout=f, stderr=f)
                try:
                    if start == "first":
                        end = time.time() + 60
                        while server.count("/slow.png") == 0 and time.time() < end:
                            time.sleep(0.5)
                        time.sleep(3)
                        simctl("io", "booted", "screenshot", os.path.join(out, shots[0] + ".png"), check=False)
                        time.sleep(images.SLOW_SECONDS)
                    else:
                        time.sleep(15)
                    simctl("io", "booted", "screenshot", os.path.join(out, shots[-1] + ".png"), check=False)
                finally:
                    simctl("terminate", "booted", app, check=False)
                    try:
                        p.wait(timeout=60)
                    except subprocess.TimeoutExpired:
                        p.kill()
            text = open(console, errors="replace").read().replace("\r", "")
            lines = [l for l in text.splitlines() if "boink image:" in l]
            print(f"[ios-images] {start} start: requests {server.hits[before:]}")
            print("\n".join(lines))
            got = sorted(server.hits[before:])
            want = ASKED if start == "first" else ["/missing.png"]
            if got != want:
                fails.append(f"{start} start: requests {got}, want {want}")
            if not any("/missing.png" in l and "status 404" in l for l in lines):
                fails.append(f"{start} start: no 404 failure line for missing.png")
            if any("secret" in l or "#part" in l for l in lines) or "token=secret" not in server.queries:
                fails.append(f"{start} start: a query in the log, or none at the server {server.queries}")
            big = [m for l in lines for m in re.findall(r"/big\.png: (\d+)x\d+ of 3000x2000", l)]
            if not big or int(big[0]) >= 750:
                fails.append(f"{start} start: big.png was not decoded small: {big}")
    finally:
        server.stop()
    for f in fails:
        print("[ios-images] FAIL: " + f)
    if not fails:
        print("[ios-images] PASS: one request a URL, then only the missing one; big.png decoded small; 404 fails")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
