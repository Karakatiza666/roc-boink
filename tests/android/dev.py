#!/usr/bin/env python3
"""A full `boink dev` session on one device (docs/MOBILE_DEV_DESIGN.md 5, the emulator items).

  dev.py MODE SERIAL ROC        (zig build android-dev-device; BOINK, ZIG, ADB)

MODE: emulator (x86_64) or phone (arm64-v8a). A copy of examples/android/counter in
.tmp/android-dev-device/app/ is run with the real `boink dev` on SERIAL and edited; each step is
checked on the device (the UI tree, the screen's pixels, the app's log lines) and prints PASS or
FAIL, the times as TIME lines. A failed step ends the run. The app dev.boink.host is uninstalled
at the start and at the end; the night mode is restored. The screen must be on and unlocked.
"""
import os
import queue
import re
import shutil
import signal
import struct
import subprocess
import sys
import threading
import time
import xml.etree.ElementTree as ET

ADB = os.environ.get("ADB", "/opt/android-sdk/platform-tools/adb")
PKG = "dev.boink.host"
UI = "/data/local/tmp/boink-ui.xml"
ABI = {"emulator": "x86_64", "phone": "arm64-v8a"}
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
# The same depth as examples/android/counter, so the paths of the app's header hold.
WORK = os.path.join(ROOT, ".tmp", "android-dev-device")
APP = os.path.join(WORK, "app", "app.roc")
TEMPLATE = os.path.join(WORK, "app", "Counter.boink")


class Fail(Exception):
    pass


class Device:
    def __init__(self, serial):
        self.serial = serial

    def run(self, *args, check=True, timeout=60):
        r = subprocess.run([ADB, "-s", self.serial, *args], capture_output=True, timeout=timeout)
        if check and r.returncode != 0:
            raise Fail(f"adb {' '.join(args)}: exit {r.returncode}: {r.stderr.decode(errors='replace').strip()}")
        return r.stdout

    def sh(self, cmd, check=True):
        return self.run("shell", cmd, check=check).decode(errors="replace")

    def pid(self):
        return self.sh(f"pidof {PKG}", check=False).strip()

    def nodes(self):
        """(text, x, y) of each node of the UI tree with a text."""
        out = ""
        for _ in range(3):
            out = self.sh(f"uiautomator dump {UI} && cat {UI}", check=False)
            at = out.find("<?xml")
            if at >= 0:
                break
            time.sleep(0.3)
        else:
            raise Fail("uiautomator dump failed: " + out.strip())
        found = []
        for n in ET.fromstring(out[at:]).iter("node"):
            if n.get("package") != PKG or not n.get("text"):
                continue
            x0, y0, x1, y1 = map(int, re.findall(r"-?\d+", n.get("bounds")))
            found.append((n.get("text"), (x0 + x1) // 2, (y0 + y1) // 2))
        return found

    def texts(self):
        return [t for t, _, _ in self.nodes()]

    def see(self, what, want, seconds=20):
        """Wait until `want(texts)` holds."""
        end = time.time() + seconds
        while True:
            texts = self.texts()
            if want(texts):
                return texts
            if time.time() > end:
                raise Fail(f"{what}: the screen has {texts}")
            time.sleep(0.2)

    def count(self, n):
        self.see(f"the count {n}", lambda t: str(n) in t)

    def tap(self, label, times=1):
        for t, x, y in self.nodes():
            if t == label:
                for _ in range(times):
                    self.sh(f"input tap {x} {y}")
                return
        raise Fail(f"no node with the text {label!r}: {self.texts()}")

    def status_bar(self):
        """The pixels (luminance) of the left third of the status bar: the clock and the notification icons."""
        height = None
        for m in re.finditer(r"type=statusBars[^\n]*?frame=\[0,0\]\[\d+,(\d+)\]", self.sh("dumpsys window")):
            height = int(m.group(1))
            break
        if not height:
            raise Fail("no status bar frame in dumpsys window")
        raw = self.run("exec-out", "screencap")
        w, h = struct.unpack_from("<II", raw)
        head = len(raw) - w * h * 4
        if head not in (12, 16):
            raise Fail(f"screencap: {len(raw)} bytes for {w}x{h}")
        out = []
        for y in range(height):
            row = raw[head + y * w * 4: head + (y * w + w // 3) * 4]
            out += [(2126 * row[i] + 7152 * row[i + 1] + 722 * row[i + 2]) // 10000 for i in range(0, len(row), 4)]
        return out


class Session:
    """One `boink dev` run: its own process group, its lines with their times."""

    def __init__(self, dev, roc, log):
        argv = [os.environ.get("BOINK", os.path.join(ROOT, "zig-out/bin/boink")), "dev", "--roc=" + roc,
                "--device=" + dev.serial, "--max-seconds=1800", APP]
        self.p = subprocess.Popen(argv, cwd=ROOT, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, start_new_session=True)
        self.lines = []
        self.new = queue.Queue()
        self.at = 0
        self.log = log
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        with open(self.log, "w") as f:
            for raw in self.p.stdout:
                line = raw.decode(errors="replace").rstrip("\n")
                f.write(line + "\n")
                f.flush()
                self.new.put((time.time(), line))

    def wait(self, pattern, seconds):
        """The time of the next line that matches `pattern` (after the last one that was waited for)."""
        end = time.time() + seconds
        while True:
            while self.at < len(self.lines):
                t, line = self.lines[self.at]
                self.at += 1
                if re.search(pattern, line):
                    return t
            try:
                self.lines.append(self.new.get(timeout=0.2))
            except queue.Empty:
                if self.p.poll() is not None and self.new.empty():
                    raise Fail(f"boink dev ended (exit {self.p.returncode}) with no line {pattern!r}")
                if time.time() > end:
                    raise Fail(f"no line {pattern!r} within {seconds} s")

    def seen(self, pattern):
        while not self.new.empty():
            self.lines.append(self.new.get())
        return [line for _, line in self.lines if re.search(pattern, line)]

    def group(self):
        """The command lines of the live processes of boink's process group."""
        out = []
        for d in os.listdir("/proc"):
            if not d.isdigit():
                continue
            try:
                with open(f"/proc/{d}/stat") as f:
                    state, _, pgrp = f.read().rsplit(")", 1)[1].split()[:3]
                if int(pgrp) == self.p.pid and state != "Z":
                    with open(f"/proc/{d}/cmdline", "rb") as f:
                        out.append(f.read().replace(b"\0", b" ").decode(errors="replace"))
            except OSError:
                pass
        return out

    def stop(self, sig, to_group):
        (os.killpg if to_group else os.kill)(self.p.pid, sig)
        try:
            return self.p.wait(timeout=30)
        except subprocess.TimeoutExpired:
            raise Fail("boink dev did not end within 30 s of the signal")

    def kill(self):
        try:
            os.killpg(self.p.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass


def edit(old, new):
    with open(TEMPLATE) as f:
        text = f.read()
    if text.count(old) != 1:
        raise Fail(f"{TEMPLATE}: {old!r} is not there once")
    with open(TEMPLATE, "w") as f:
        f.write(text.replace(old, new))
    return time.time()


def passed(what):
    print(f"PASS android-dev-device: {what}", flush=True)


def timed(what, seconds):
    print(f"TIME android-dev-device: {what}: {seconds:.2f} s", flush=True)


def check(ok, what, detail=""):
    if not ok:
        raise Fail(f"{what}{': ' + detail if detail else ''}")
    passed(what)


def status_bar_check(dev, night):
    dev.sh(f"cmd uimode night {'yes' if night else 'no'}")
    dev.see("the app after the theme change", lambda t: "+" in t)
    # The new Activity draws, the bars' icons fade to their new colour.
    time.sleep(2)
    px = dev.status_bar()
    back = sum(1 for v in px if (v < 80 if night else v > 200)) / len(px)
    ink = sum(1 for v in px if (v > 170 if night else v < 110))
    theme, colour = ("dark", "light") if night else ("light", "dark")
    check(back > 0.7 and ink > 100, f"{theme} theme: {colour} status bar icons on a {theme} bar",
          f"{back:.0%} of the bar is {theme}, {ink} {colour} pixels")


def session(dev, roc, run):
    """Each step; `run` keeps the session so that the caller can end it."""
    t0 = time.time()
    s = run(roc, "dev.log")
    s.wait(r"boink dev: started build 1 on ", 900)
    s.wait(r"\[host\] dev: on \(state .*, build 1\)", 30)
    dev.count(0)
    passed("first build: the app runs as build 1 in dev mode, its log in the terminal")
    timed("first build (host libraries, app, Gradle, install, start)", time.time() - t0)

    status_bar_check(dev, False)
    status_bar_check(dev, True)
    dev.sh("cmd uimode night no")
    dev.see("the app after the theme change", lambda t: "+" in t)
    time.sleep(1)

    dev.tap("+", 3)
    dev.count(3)
    passed("3 taps: the count is 3")

    t = edit(">Reset</button>", ">Zero</button>")
    s.wait(r"boink dev: markup 1 with no build", 30)
    shown = s.wait(r"\[host\] dev: markup 1 swapped", 30)
    dev.see("the new label and the count 3", lambda x: "Zero" in x and "3" in x)
    check(not s.seen(r"build 2"), "markup edit: the new label with no build, the count stays")
    timed("markup edit to the app's swap", shown - t)

    pid = dev.pid()
    t = edit("count = count + 1}", "count = count + 10}")
    s.wait(r"boink dev: build 2 ok", 300)
    s.wait(r"boink dev: build 1 ended on the quit file", 30)
    s.wait(r"boink dev: started build 2", 60)
    shown = s.wait(r"\[host\] dev: model kept", 30)
    dev.count(3)
    dev.tap("+")
    dev.count(13)
    check(dev.pid() != pid, "code edit: build 2 runs with the model kept, 3 then 13")
    timed("code edit to build 2 with the model", shown - t)

    pid = dev.pid()
    t = edit("count = count + 10}", "count = count + no_such_name}")
    failed = s.wait(r"boink dev: build 3 failed", 300)
    dev.see("the error banner", lambda x: any("no_such_name" in v for v in x))
    check("13" in dev.texts() and dev.pid() == pid, "compile error: the banner shows it, build 2 runs on")
    timed("compile error to the report", failed - t)

    t = edit("count = count + no_such_name}", "count = count + 100}")
    s.wait(r"boink dev: build 4 ok", 300)
    s.wait(r"boink dev: started build 4", 60)
    shown = s.wait(r"\[host\] dev: model kept", 30)
    dev.see("no banner", lambda x: "13" in x and not any("no_such_name" in v for v in x))
    dev.tap("+")
    dev.count(113)
    passed("fix: build 4, the banner is gone, 13 then 113")
    timed("fix to build 4 with the model", shown - t)

    t = time.time()
    code = s.stop(signal.SIGINT, True)
    timed("Ctrl-C to the end of boink dev", time.time() - t)
    s.wait(r"boink dev: build 4 ended on the quit file", 5)
    check(code == 0 and not dev.pid(), "end: Ctrl-C ends boink (exit 0) and the app, on the quit file", f"exit {code}, pid {dev.pid()!r}")
    left = s.group()
    check(not left, "end: no process of boink dev is left (adb logcat)", str(left))

    dev.sh(f"am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n {PKG}/.MainActivity")
    dev.see("the kept model", lambda x: "113" in x and "Zero" in x)
    dev.tap("+")
    dev.count(213)
    passed("launcher start after the end: the pushed build, the model kept")

    # A stamp of another device: boink installs the host APK again, over the app that runs.
    stamp = os.path.join(WORK, "app", ".boink", "app", "android", "host.stamp")
    with open(stamp) as f:
        words = f.read().split()
    with open(stamp, "w") as f:
        f.write(f"{words[0]} {words[1]} other\n")
    s = run(roc, "dev2.log")
    s.wait(r"boink dev: the running app ended on the quit file", 900)
    s.wait(r"boink dev: adb install -r", 60)
    s.wait(r"boink dev: started build 1", 120)
    s.wait(r"\[host\] dev: model kept", 30)
    dev.count(213)
    passed("a new host APK while the app runs: the model saved before the install, kept after")
    code = s.stop(signal.SIGTERM, False)
    s.wait(r"boink dev: build 1 ended on the quit file", 5)
    left = s.group()
    check(code == 0 and not dev.pid() and not left, "SIGTERM to boink alone ends it, the app and adb logcat", f"exit {code}, left {left}")


def main(mode, serial, roc):
    roc = os.path.abspath(roc)
    dev = Device(serial)
    abi = dev.sh("getprop ro.product.cpu.abi").strip()
    if abi != ABI[mode]:
        sys.exit(f"android-dev-device: {serial} is {abi}, not {ABI[mode]} (-Dandroid-device-mode)")
    shutil.rmtree(os.path.join(WORK, "app"), ignore_errors=True)
    os.makedirs(os.path.join(WORK, "app"))
    for name in ("app.roc", "Counter.boink"):
        shutil.copy(os.path.join(ROOT, "examples/android/counter", name), os.path.join(WORK, "app", name))

    # "Night mode: yes" (or no, auto, custom_schedule, custom_bedtime): the word that restores it.
    night = dev.sh("cmd uimode night").split(":")[-1].strip() or "no"
    dev.sh("input keyevent KEYCODE_WAKEUP")
    dev.sh("wm dismiss-keyguard", check=False)
    dev.run("uninstall", PKG, check=False)
    since = dev.sh("date '+%m-%d %H:%M:%S.000'").strip()
    sessions = []

    def run(roc, log):
        sessions.append(Session(dev, roc, os.path.join(WORK, log)))
        return sessions[-1]

    t0 = time.time()
    try:
        dev.sh("cmd uimode night no")
        session(dev, roc, run)
        logged = dev.run("logcat", "-d", "-T", since).decode(errors="replace")
        check("writable file" not in logged, "no 'writable file' line in logcat")
    except (Fail, subprocess.TimeoutExpired) as e:
        print(f"FAIL android-dev-device: {e}", flush=True)
        for s in sessions:
            print(f"--- {s.log}")
            with open(s.log) as f:
                print("".join(f.readlines()[-30:]), end="")
        return 1
    finally:
        for s in sessions:
            s.kill()
        dev.sh(f"cmd uimode night {night}", check=False)
        dev.run("uninstall", PKG, check=False)
        dev.sh(f"rm -f {UI}", check=False)
    print(f"android-dev-device: pass in {time.time() - t0:.0f} s")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 4 or sys.argv[1] not in ABI:
        sys.exit(__doc__)
    sys.exit(main(*sys.argv[1:]))
