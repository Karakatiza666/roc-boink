#!/usr/bin/env python3
"""The A9 checklist on one device (experiments/skip-cross-compile PLAN.md A9).

  device.py MODE SERIAL APK_DIR [--group GROUP | ITEM...]
  device.py --check-groups
  device.py --list-groups

MODE: emulator (x86_64) or phone (arm64-v8a). APK_DIR holds counter.apk, rows.apk, fade.apk,
motion.apk, controls.apk, anim.apk, routes.apk, progress.apk, play.apk, value.apk, tasks.apk, lazy.apk, crash.apk, persist.apk, k3.apk and net.apk (scripts/android-device.sh). ITEM: one of
ITEMS (default: all). The whole list takes more than 600 s on a phone, so a run that has a time
limit uses one group at a time: `--group GROUP` (or ANDROID_DEVICE_GROUP=GROUP in
scripts/android-device.sh) runs the items of GROUPS[GROUP], and each group fits in 600 s.
Every item is in exactly one group, with the item it needs (NEEDS); `--check-groups` checks
that and needs no device (android-linux-test runs it), `--list-groups` prints the groups.
Each check prints PASS or FAIL; the exit code is 1 when one failed. The app is uninstalled at
the end, the rotation settings are restored, and /data/local/tmp/boink-ui.xml is deleted.

The k3 and net items need `adb reverse tcp:8765`: a run starts tests/dvui/net/servers.py
on this machine with tests/android/net_routes.json, one server for each such item, forwards
tcp:8765 to it, and stops the server by its PID. `adb reverse --remove tcp:8765` is the last
step of a run, also after a failure. A run stops with an error when tcp:8765 is forwarded
already.

Input goes through `adb shell input` (taps, key events, text), node bounds come from
`uiautomator dump`, the mirror state from the app's probe (Probe.kt: `am start --es boink.probe`,
then `run-as` reads files/probe.json). Where a state is compared, it is the P1 corpus
(tests/mobile/parity/<case>/state.jsonl) of the Linux recording sink.
"""
import json
import os
import re
import struct
import subprocess
import sys
import tempfile
import time
import urllib.request
import xml.etree.ElementTree as ET

ADB = os.environ.get("ADB", "/opt/android-sdk/platform-tools/adb")
PKG = "dev.boink.host"
ACT = PKG + "/.MainActivity"
UI = "/data/local/tmp/boink-ui.xml"
GBOARD = "com.google.android.inputmethod.latin"
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ABI = {"emulator": "x86_64", "phone": "arm64-v8a"}
# The items of tests/android/anim.py. The cases and the limits are its own.
ANIM_ITEMS = ["curve", "frames", "spring", "exit", "revive", "pose", "hit", "late", "reduced", "scale", "rotation", "background", "idle", "inert", "cost"]
# The items of anim.py for moves and for exits out of the flow (AN8).
MOVE_ITEMS = ["flip", "flipenter", "flipleave", "switch", "flipquiet", "flipreduced", "flipends", "pixels", "blendshort", "blendmask", "blendmove"]
# The items of tests/android/nav.py.
NAV_ITEMS = ["back", "root", "held", "double", "exit", "rotation", "kill", "restore", "bar", "swipe", "cancel", "guardswipe", "pushswipe", "pane", "link", "deep"]
# The items of tests/android/sheets.py.
SHEET_ITEMS = ["open", "back", "drag", "scrim", "close", "guard", "inner", "expand", "cover", "rotation"]
# The items of tests/android/tabs.py.
TAB_ITEMS = ["bar", "switch", "back", "other", "guard", "again", "rotation", "kill"]
# The items of tests/android/images.py.
IMAGE_ITEMS = ["placeholder", "show", "size", "failure", "change", "cache"]
# The items of tests/android/dialog.py.
DIALOG_ITEMS = ["show", "cancel", "root", "back", "guard", "sheet"]
# The items of tests/android/websocket.py.
SOCKET_ITEMS = ["talk", "close", "ended", "stop", "away", "tls"]
# The items of tests/android/progress.py.
PROGRESS_ITEMS = ["node", "idle", "list", "plays", "still"]
# The items of tests/android/overlay.py.
OVERLAY_ITEMS = ["places", "touch", "two"]
# The items of tests/android/play.py.
PLAY_ITEMS = ["first", "passes", "mix", "idle", "away", "rotation", "reduced", "scale", "list", "wrong", "cost"]
# The items of the GPU kinds (GPU14, on gpu.apk: tests/android/gpu_tpl).
GPU_ITEMS = ["kinds", "textures", "owners", "surface", "return", "kept", "turn"]
# item: the APK it runs on, in run order.
ITEMS = [
    ("load", "counter"), ("abi", "counter"), ("counter", "counter"), ("rotation", "counter"),
    ("back", "counter"), ("teardown", "counter"),
    ("ime", "rows"), ("focus-scroll", "rows"), ("delete", "rows"), ("filter", "rows"), ("rotation-field", "rows"), ("gboard", "rows"),
    ("anims", "fade"), ("motion", "motion"),
    # GP2, GP3: `scroll`, `switch`, `slider` and the kinds of a text field (examples/android/controls).
    ("inputs-scroll", "controls"), ("inputs-values", "controls"), ("inputs-field", "controls"),
    ("tasks", "tasks"), ("art-signals", "tasks"),
    ("lazy-range", "lazy"), ("lazy-scroll", "lazy"), ("lazy-pin", "lazy"),
    ("fatal", "crash"),
    # AN6, AN7: the Android player against the oracle (tests/android/anim.py, on anim.apk).
    *[("anim-" + i, "anim") for i in ANIM_ITEMS + MOVE_ITEMS],
    # NV3: the system Back of a routed app (tests/android/nav.py, on routes.apk).
    *[("nav-" + i, "routes") for i in NAV_ITEMS],
    # NV8: sheets and covers of a routed app (tests/android/sheets.py, on sheets.apk).
    *[("sheet-" + i, "sheets") for i in SHEET_ITEMS],
    # NV11: tabs of a routed app (tests/android/tabs.py, on tabs.apk).
    *[("tab-" + i, "tabs") for i in TAB_ITEMS],
    # `<image src>`: remote images (tests/android/images.py, on images.apk; emulator only).
    *[("image-" + i, "images") for i in IMAGE_ITEMS],
    # GP4: dialogs of a routed app (tests/android/dialog.py, on dialog.apk).
    *[("dialog-" + i, "dialog") for i in DIALOG_ITEMS],
    # `pf.WebSocket` (tests/android/websocket.py, on socket.apk).
    *[("socket-" + i, "socket") for i in SOCKET_ITEMS],
    # The element `progress` (tests/android/progress.py, on progress.apk).
    *[("progress-" + i, "progress") for i in PROGRESS_ITEMS],
    # `overlay` over a `gpu-surface` (tests/android/overlay.py, on overlay.apk).
    *[("overlay-" + i, "overlay") for i in OVERLAY_ITEMS],
    # The loops of `play:` (tests/android/play.py, on play.apk).
    *[("play-" + i, "play") for i in PLAY_ITEMS],
    # `{@render e}`: a view built from data (examples/android/value, on value.apk).
    ("value", "value"),
    # `Mobile.share!`, `copy!`, `haptic!` and `app-state` (tests/android/phone_tpl, on phone.apk).
    ("phone-share", "phone"), ("phone-copy", "phone"), ("phone-haptic", "phone"), ("phone-state", "phone"),
    ("persist-relaunch", "persist"), ("persist-kill", "persist"), ("persist-remove", "persist"), ("session-gone", "persist"), ("lock", "persist"),
    # GPU14: core GpuDevice and Gpu on Vulkan (tests/android/gpu_tpl, on gpu.apk).
    *[("gpu-" + i, "gpu") for i in GPU_ITEMS],
    # K3: loads in a template app (tests/android/k3_tpl, on k3.apk).
    ("k3-loads", "k3"),
    ("query-load", "net"), ("query-cache", "net"), ("http-cancel", "net"), ("http-timeout", "net"), ("cookies", "net"), ("redirect", "net"), ("patch", "net"),
]
# Each group fits in 600 s (the time limit of a run). Every item is in exactly one group.
GROUPS = {
    "counter": ["load", "abi", "counter", "rotation", "back", "teardown"],
    "rows": ["ime", "focus-scroll", "delete", "filter", "rotation-field", "gboard"],
    "tasks-lazy": ["anims", "tasks", "art-signals", "lazy-range", "lazy-scroll", "lazy-pin", "fatal"],
    "motion": ["motion"],
    "controls": ["inputs-scroll", "inputs-values", "inputs-field"],
    "anim-play": ["anim-" + i for i in ANIM_ITEMS[:8]],
    "anim-system": ["anim-" + i for i in ANIM_ITEMS[8:]],
    "anim-moves": ["anim-" + i for i in MOVE_ITEMS],
    "nav": ["nav-" + i for i in NAV_ITEMS],
    "sheet": ["sheet-" + i for i in SHEET_ITEMS],
    "tabs": ["tab-" + i for i in TAB_ITEMS],
    "images": ["image-" + i for i in IMAGE_ITEMS],
    "dialog": ["dialog-" + i for i in DIALOG_ITEMS],
    "socket": ["socket-" + i for i in SOCKET_ITEMS],
    "progress": ["progress-" + i for i in PROGRESS_ITEMS],
    "overlay": ["overlay-" + i for i in OVERLAY_ITEMS],
    "play": ["play-" + i for i in PLAY_ITEMS],
    "value": ["value"],
    "phone": ["phone-share", "phone-copy", "phone-haptic", "phone-state"],
    "persist": ["persist-relaunch", "persist-kill", "persist-remove", "session-gone", "lock"],
    "gpu": ["gpu-" + i for i in GPU_ITEMS],
    "k3": ["k3-loads"],
    "net": ["query-load", "query-cache", "http-cancel", "http-timeout", "cookies", "redirect", "patch"],
}
NET_PORT = 8765
# An item that goes on from the state another item left: that one runs first.
NEEDS = {"focus-scroll": "ime", "delete": "focus-scroll", "filter": "delete", "art-signals": "tasks",
         "persist-kill": "persist-relaunch", "persist-remove": "persist-kill"}


def check_groups():
    """Every item is in exactly one group, a group has no unknown item, and an item is in the group of the item it needs."""
    names = [i for i, _ in ITEMS]
    bad = []
    for g, items in GROUPS.items():
        bad += [f"group {g}: no item {i}" for i in items if i not in names]
    for i in names:
        in_groups = [g for g, items in GROUPS.items() if i in items]
        if len(in_groups) != 1:
            bad.append(f"item {i} is in {len(in_groups)} groups ({' '.join(in_groups) or 'none'}), not 1")
    for i, n in NEEDS.items():
        if [g for g, items in GROUPS.items() if i in items] != [g for g, items in GROUPS.items() if n in items]:
            bad.append(f"item {i} is not in the group of the item it needs, {n}")
    return bad


# The rows that `focus-scroll` adds after three: more than a screen and the overscan, so a part of the list is not mounted.
MORE = 40
# An absent number (Wire.NONE).
NONE = 0xFFFFFFFF


class Fail(Exception):
    pass


def corpus(case):
    with open(os.path.join(ROOT, "tests/mobile/parity", case, "state.jsonl")) as f:
        return [json.loads(line) for line in f if line.strip()]


def strip(state, *keys):
    return {k: v for k, v in state.items() if k not in keys}


def texts(tree):
    """The text of each text node of a state tree, in order."""
    out = []
    _, _, kind, name, _, kids = tree
    if kind in (1, 2):
        out.append(name)
    for k in kids:
        out += texts(k)
    return out


def labels(tree):
    """The text of each `text` element of a state tree, in order (its text children joined)."""
    out = []
    _, _, kind, name, _, kids = tree
    if kind == 0 and name == "text":
        out.append("".join(k[3] for k in kids if k[2] in (1, 2)))
    for k in kids:
        out += labels(k)
    return out


def attrs(tree, tag):
    """The attributes of each element `tag` of a state tree, in order."""
    out = []
    _, _, kind, name, a, kids = tree
    if kind == 0 and name == tag:
        out.append(a)
    for k in kids:
        out += attrs(k, tag)
    return out


class Device:
    def __init__(self, serial):
        self.serial = serial
        self.seq = 0

    def adb(self, *args, check=True, timeout=120):
        r = subprocess.run([ADB, "-s", self.serial, *args], capture_output=True, text=True, timeout=timeout)
        if check and r.returncode != 0:
            raise Fail(f"adb {' '.join(args)}: exit {r.returncode}: {r.stderr.strip() or r.stdout.strip()}")
        return r.stdout

    def adb_bytes(self, *args, timeout=60):
        r = subprocess.run([ADB, "-s", self.serial, *args], capture_output=True, timeout=timeout)
        if r.returncode != 0:
            raise Fail(f"adb {' '.join(args)}: exit {r.returncode}: {r.stderr.decode(errors='replace').strip()}")
        return r.stdout

    def sh(self, cmd, check=True, timeout=60):
        return self.adb("shell", cmd, check=check, timeout=timeout)

    def pid(self):
        return self.sh(f"pidof {PKG}", check=False).strip()

    def launch(self, cold=False, flags=""):
        out = self.sh(f"am start -W {'-S ' if cold else ''}{flags} -n {ACT}")
        if "Status: ok" not in out:
            raise Fail(f"am start: {out.strip()}")
        time.sleep(0.5)

    def probe(self, what="state"):
        self.seq += 1
        self.sh(f"am start -n {ACT} --es boink.probe {what} --ei boink.seq {self.seq}")
        end = time.time() + 15
        while time.time() < end:
            out = self.sh(f"run-as {PKG} cat files/probe.json", check=False)
            try:
                m = json.loads(out)
            except ValueError:
                m = {}
            if m.get("seq") == self.seq:
                if "state" in m:
                    m["state"] = json.loads(m["state"])
                return m
            time.sleep(0.2)
        raise Fail(f"probe {what}: no answer (pid {self.pid() or 'none'})")

    def state(self):
        return self.probe()["state"]

    def wait_state(self, want, drop=(), timeout=8):
        """Probe until the state (without the keys `drop`) is `want`."""
        end = time.time() + timeout
        while True:
            got = strip(self.state(), *drop)
            if got == want:
                return got
            if time.time() > end:
                raise Fail("state differs from the corpus:\n  want " + json.dumps(want)[:600] + "\n  got  " + json.dumps(got)[:600])
            time.sleep(0.3)

    def wait_texts(self, pred, what, timeout=8):
        end = time.time() + timeout
        while True:
            s = self.state()
            t = texts(s["tree"])
            if pred(t):
                return s
            if time.time() > end:
                raise Fail(f"{what}: texts are {t}")
            time.sleep(0.3)

    def ui(self):
        for _ in range(5):
            out = self.sh(f"uiautomator dump {UI}", check=False)
            if "dumped" in out:
                xml = self.sh(f"cat {UI}")
                return ET.fromstring(xml[xml.index("<"):])
            time.sleep(0.5)
        raise Fail("uiautomator dump failed: " + out.strip())

    def nodes(self, text=None, cls=None, root=None):
        root = root if root is not None else self.ui()
        return [n for n in root.iter("node") if (text is None or n.get("text") == text) and (cls is None or n.get("class") == cls)]

    @staticmethod
    def box(n):
        return tuple(map(int, re.findall(r"\d+", n.get("bounds"))))

    @staticmethod
    def center(n):
        x1, y1, x2, y2 = Device.box(n)
        return (x1 + x2) // 2, (y1 + y2) // 2

    def tap(self, text=None, cls=None, index=0, root=None, settle=0.4):
        ns = self.nodes(text, cls, root)
        if len(ns) <= index:
            raise Fail(f"no node text={text!r} class={cls} on screen")
        x, y = self.center(ns[index])
        self.sh(f"input tap {x} {y}")
        time.sleep(settle)

    def key(self, *codes):
        self.sh("input keyevent " + " ".join(codes))
        time.sleep(0.3)

    def text(self, s):
        self.sh(f"input text {s}")
        time.sleep(0.4)

    def ime_shown(self):
        return "mInputShown=true" in self.sh("dumpsys input_method")

    def ui_windows(self):
        """The UI tree of every window, the soft keyboard too (a plain dump has the app window only)."""
        for _ in range(5):
            out = self.sh(f"uiautomator dump --windows {UI}", check=False)
            if "dumped" in out:
                xml = self.sh(f"cat {UI}")
                return ET.fromstring(xml[xml.index("<"):])
            time.sleep(0.5)
        raise Fail("uiautomator dump --windows failed: " + out.strip())

    def logcat(self, *args):
        return self.adb("logcat", "-d", *args, timeout=60)

    def no_crash(self, since_pid):
        """No Java exception or native crash of the app in the log since the last clear."""
        crash = self.logcat("-b", "crash")
        main = self.logcat("-s", "AndroidRuntime:E", "ActivityManager:E")
        bad = [l for l in (crash + main).splitlines() if PKG in l or f"pid: {since_pid}" in l or "FATAL EXCEPTION" in l]
        if bad:
            raise Fail("a crash in the log: " + " | ".join(bad[:4]))


class Server:
    """tests/dvui/net/servers.py on this machine (its own process, stopped by its PID) and `adb reverse` to it."""

    def __init__(self, d):
        self.d = d
        self.proc = None
        self.port = 0
        self.reversed = False

    def start(self):
        self.stop()
        if f"tcp:{NET_PORT}" in self.d.adb("reverse", "--list") and not self.reversed:
            raise Fail(f"tcp:{NET_PORT} is forwarded already: not touched")
        tmp = os.path.join(ROOT, ".tmp", "android-device")
        os.makedirs(tmp, exist_ok=True)
        portfile = os.path.join(tmp, f"net-{os.getpid()}.port")
        if os.path.exists(portfile):
            os.remove(portfile)
        # servers.py ends itself after 300 s, whatever happens here.
        self.proc = subprocess.Popen(
            ["python3", "-I", os.path.join(ROOT, "tests/dvui/net/servers.py"), "http", portfile, "--routes", os.path.join(ROOT, "tests/android/net_routes.json")],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        end = time.time() + 15
        while time.time() < end:
            if os.path.exists(portfile) and open(portfile).read().strip():
                break
            if self.proc.poll() is not None:
                raise Fail("servers.py ended at the start")
            time.sleep(0.05)
        else:
            raise Fail("servers.py gave no port in 15 s")
        self.port = int(open(portfile).read().strip())
        os.remove(portfile)
        self.d.adb("reverse", f"tcp:{NET_PORT}", f"tcp:{self.port}")
        self.reversed = True

    def stats(self):
        """The count of clients that went away (`/stats`: aborted=N)."""
        with urllib.request.urlopen(f"http://127.0.0.1:{self.port}/stats", timeout=5) as r:
            return int(r.read().decode().split("aborted=")[1].strip())

    def hits(self):
        """The requests that a route answered (`/hits`)."""
        with urllib.request.urlopen(f"http://127.0.0.1:{self.port}/hits", timeout=5) as r:
            return r.read().decode().splitlines()

    def stop(self):
        if self.proc is not None:
            self.proc.terminate()
            try:
                self.proc.wait(5)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait(5)
            self.proc = None

    def close(self):
        self.stop()
        if self.reversed:
            self.d.adb("reverse", "--remove", f"tcp:{NET_PORT}", check=False)
            self.reversed = False


class Run:
    def __init__(self, mode, serial, apks, items):
        self.mode, self.abi = mode, ABI[mode]
        self.d = Device(serial)
        self.apks = apks
        self.items = items
        self.server = Server(self.d)
        self.results = []
        self.rotation = None
        self.player = None
        self.router = None
        self.sheets = None
        self.tabs = None
        self.images = None
        self.dialogs = None
        self.sockets = None
        self.bars = None
        self.hud = None
        self.loops = None
        # The titles that `delete` leaves, for `filter`.
        self.titles = None

    # ------------------------------------------------------------ helpers

    def install(self, app):
        path = os.path.join(self.apks, app + ".apk")
        self.d.adb("install", "-r", "-t", path, timeout=300)
        self.d.adb("logcat", "-b", "all", "-c")

    def rotate(self, to):
        if self.rotation is None:
            self.rotation = (self.d.sh("settings get system accelerometer_rotation").strip(), self.d.sh("settings get system user_rotation").strip())
        # Lock first, then turn: a lock while the screen turns writes the current rotation back.
        if self.d.sh("settings get system accelerometer_rotation").strip() != "0":
            self.d.sh("settings put system accelerometer_rotation 0")
        self.d.sh(f"settings put system user_rotation {to}")
        return self.wait_rotation(to)

    def wait_rotation(self, to):
        end = time.time() + 10
        while time.time() < end:
            time.sleep(0.7)
            r = self.d.ui()
            if r.get("rotation") == str(to):
                return r
        raise Fail(f"the screen did not turn to rotation {to}")

    def restore_rotation(self):
        """The rotation settings as they were, after the screen is back at the saved rotation."""
        if self.rotation is None:
            return
        acc, user = self.rotation
        self.rotation = None
        if user != "null":
            self.d.sh(f"settings put system user_rotation {user}", check=False)
            if self.d.sh("settings get system accelerometer_rotation").strip() == "0":
                self.wait_rotation(int(user))
        if acc == "null":
            self.d.sh("settings delete system accelerometer_rotation", check=False)
        elif self.d.sh("settings get system accelerometer_rotation").strip() != acc:
            self.d.sh(f"settings put system accelerometer_rotation {acc}", check=False)
        got = (self.d.sh("settings get system accelerometer_rotation").strip(), self.d.sh("settings get system user_rotation").strip())
        if got != (acc, user):
            raise Fail(f"rotation settings are {got}, not the saved {(acc, user)}")

    # ------------------------------------------------------------ counter.apk

    def t_load(self):
        """Cold start: the library loads, the engine starts, the first batch is the Linux sink's turn 0."""
        self.d.launch(cold=True)
        pid = self.d.pid()
        if not pid:
            raise Fail("no process after am start")
        self.d.wait_state(corpus("counter")[0])
        log = self.d.logcat("-s", "AndroidRuntime", "linker", "Boink")
        if "UnsatisfiedLinkError" in log or "dlopen failed" in log:
            raise Fail("the library did not load: " + log[-400:])
        self.d.no_crash(pid)
        return f"pid {pid}, state = counter turn 0"

    def t_abi(self):
        """The device ABI's library runs (primaryCpuAbi: not the translated ABI), mapped in place from the APK."""
        dev = self.d.sh("getprop ro.product.cpu.abi").strip()
        page = self.d.sh("getconf PAGE_SIZE").strip()
        if dev != self.abi:
            raise Fail(f"device ABI {dev}, mode {self.mode} needs {self.abi}")
        pkg = self.d.sh(f"dumpsys package {PKG}")
        m = re.search(r"primaryCpuAbi=(\S+)", pkg)
        if not m or m.group(1) != self.abi:
            raise Fail(f"the app runs as {m.group(1) if m else '?'}, not {self.abi}")
        pid = self.d.pid()
        maps = self.d.sh(f"run-as {PKG} cat /proc/{pid}/maps")
        if any(l.endswith("libboink_app.so") for l in maps.splitlines()):
            raise Fail("libboink_app.so is an extracted file, not mapped from the APK")
        if not any("r-xp" in l and l.endswith("base.apk") for l in maps.splitlines()):
            raise Fail("no executable mapping of base.apk (the library in place)")
        return f"{dev}, page {page} B, libboink_app.so mapped from base.apk"

    def t_counter(self):
        """+ + + - then Reset: each state is the Linux sink's state after the same intents."""
        c = corpus("counter")
        self.d.launch(cold=True)
        self.d.wait_state(c[0])
        root = self.d.ui()
        for label, turn in (("+", 1), ("+", 2), ("+", 3), ("-", 4)):
            self.d.tap(label, root=root)
            self.d.wait_state(c[turn])
        self.d.tap("Reset", root=root)
        self.d.wait_state(c[5])
        return "turns 1..5 = corpus"

    def t_rotation(self):
        """Turn the screen: the Activity is new, the session is the same (no new start, no remount)."""
        self.d.launch(cold=True)
        root = self.d.ui()
        self.d.tap("+", root=root)
        self.d.tap("+", root=root)
        before = self.d.wait_texts(lambda t: t[0] == "2", "count 2")
        pid = self.d.pid()
        try:
            self.rotate(1)
            after = self.d.state()
            if after != before or self.d.pid() != pid:
                raise Fail(f"the state changed on rotation: turn {before['turn']} -> {after['turn']}, texts {texts(after['tree'])}")
            self.d.tap("+")
            self.d.wait_texts(lambda t: t[0] == "3", "+ after rotation")
            self.rotate(0)
            self.d.wait_texts(lambda t: t[0] == "3", "count after rotating back")
        finally:
            self.restore_rotation()
        self.d.no_crash(pid)
        return "count 2 kept, + works in landscape, turns unchanged"

    def t_back(self):
        """Back leaves the screen; the session lives; a relaunch shows the same tree and takes input."""
        self.d.launch(cold=True)
        self.d.tap("+")
        before = self.d.wait_texts(lambda t: t[0] == "1", "count 1")
        pid = self.d.pid()
        self.d.key("KEYCODE_BACK")
        time.sleep(1)
        top = self.d.sh("dumpsys activity activities | grep -E 'topResumedActivity|ResumedActivity:'", check=False)
        if PKG in top:
            raise Fail("the app is still resumed after Back: " + top.strip())
        if self.d.pid() != pid:
            raise Fail("Back ended the process")
        self.d.launch()
        if self.d.state() != before:
            raise Fail("the tree changed after Back and relaunch")
        self.d.tap("+")
        self.d.wait_texts(lambda t: t[0] == "2", "+ after relaunch")
        self.d.no_crash(pid)
        return "background, same pid, same state, + works"

    def t_teardown(self):
        """A new Activity in a live process keeps the session; a killed process mounts fresh."""
        c0 = corpus("counter")[0]
        self.d.launch(cold=True)
        self.d.tap("+")
        kept = self.d.wait_texts(lambda t: t[0] == "1", "count 1")
        pid = self.d.pid()
        # FLAG_ACTIVITY_NEW_TASK | FLAG_ACTIVITY_CLEAR_TASK: the old Activity goes, a new one comes.
        self.d.launch(flags="-f 0x10008000")
        if self.d.pid() != pid or self.d.state() != kept:
            raise Fail("a new Activity lost the session")
        # Background kill, then cold start: a fresh mount, never restored handles.
        self.d.key("KEYCODE_HOME")
        # am kill takes only a cached process: try until the system made it one.
        for _ in range(20):
            self.d.sh(f"am kill {PKG}")
            time.sleep(0.5)
            if not self.d.pid():
                break
        else:
            raise Fail("am kill left the process (not cached after 10 s)")
        self.d.launch()
        self.d.wait_state(c0)
        self.d.sh(f"am force-stop {PKG}")
        time.sleep(0.5)
        if self.d.pid():
            raise Fail("force-stop left the process")
        self.d.launch()
        self.d.wait_state(c0)
        self.d.no_crash(pid)
        return "new Activity keeps state; kill and force-stop mount turn 0 fresh"

    # ------------------------------------------------------------ rows.apk

    def field(self, root=None):
        ns = self.d.nodes(cls="android.widget.EditText", root=root)
        if not ns:
            raise Fail("no text field on screen")
        return ns[0]

    def t_ime(self):
        """The soft keyboard comes up; typed text and a mid-string insert reach the engine, caret in place."""
        c = corpus("rows")
        self.d.launch(cold=True)
        self.d.wait_state(c[0])
        self.d.tap(cls="android.widget.EditText", settle=1.0)
        if not self.d.ime_shown():
            raise Fail("no soft keyboard after a tap on the field")
        self.d.text("mlk")
        self.d.wait_state(strip(c[1], "turn"), drop=("turn",))
        self.d.key("KEYCODE_MOVE_HOME")
        self.d.key("KEYCODE_DPAD_RIGHT")
        self.d.text("i")
        self.d.wait_state(strip(c[2], "turn"), drop=("turn",))
        shown = self.field().get("text")
        if shown != "milk":
            raise Fail(f"the field shows {shown!r}, not 'milk'")
        # A burst: several key events in one `input` call reach the field inside one frame.
        burst = "abcdefgh"
        self.d.text(burst)
        want = "mi" + burst + "lk"
        end = time.time() + 5
        while self.field().get("text") != want and time.time() < end:
            time.sleep(0.3)
        shown = self.field().get("text")
        if shown != want:
            raise Fail(f"a burst of {len(burst)} keys left {shown!r}, not {want!r}")
        # Caret moves in one call: Home, then two Right keys, so the caret is at 2; 'X' goes there.
        self.d.key("KEYCODE_MOVE_HOME", "KEYCODE_DPAD_RIGHT", "KEYCODE_DPAD_RIGHT")
        self.d.text("X")
        want = "mi" + "X" + burst + "lk"
        end = time.time() + 5
        while self.field().get("text") != want and time.time() < end:
            time.sleep(0.3)
        shown = self.field().get("text")
        if shown != want:
            raise Fail(f"Home, Right, Right, 'X' left {shown!r}, not {want!r}")
        # Remove the burst and the X (one call), so the later items start from 'milk'.
        self.d.key(*["KEYCODE_FORWARD_DEL"] * len(burst), "KEYCODE_DEL")
        self.d.wait_state(strip(c[2], "turn"), drop=("turn",))
        return "keyboard up; 'mlk', then 'i' at 1 = corpus turns 1, 2; a key burst and a caret burst kept"

    def t_gboard(self):
        """Gboard taps: composing text, a suggestion, Delete and a mid-string insert reach the engine."""
        ime = self.d.sh("settings get secure default_input_method").strip()
        if not ime.startswith(GBOARD):
            return f"SKIP: the IME is {ime}, not Gboard"
        self.d.launch(cold=True)
        self.d.wait_state(corpus("rows")[0])
        self.d.tap(cls="android.widget.EditText", settle=1.5)
        if not self.d.ime_shown():
            raise Fail("no soft keyboard after a tap on the field")

        def gkey(desc):
            for n in self.d.ui_windows().iter("node"):
                if n.get("package") == GBOARD and n.get("clickable") == "true" and n.get("content-desc") == desc:
                    x, y = self.d.center(n)
                    self.d.sh(f"input tap {x} {y}")
                    time.sleep(0.3)
                    return
            raise Fail(f"no Gboard key or suggestion {desc!r} (is the keyboard on its letter layer?)")

        def engine_value():
            def find(t):
                if isinstance(t, list):
                    if len(t) > 4 and t[3] == "text-field":
                        return t[4].get("value")
                    for c in t:
                        r = find(c)
                        if r is not None:
                            return r
            return find(self.d.state()["tree"])

        def expect(want, what):
            end = time.time() + 6
            while True:
                shown, held = self.field().get("text"), engine_value()
                if shown == want and held == want:
                    return
                if time.time() > end:
                    raise Fail(f"{what}: the field shows {shown!r}, the engine holds {held!r}, want {want!r}")
                time.sleep(0.3)

        for c in "mil":
            gkey(c)
        expect("mil", "composing 'mil'")
        gkey("milk")
        expect("milk ", "the suggestion 'milk' (Gboard adds a space)")
        gkey("Delete")
        expect("milk", "Delete after the suggestion")
        gkey("y")
        expect("milky", "a letter after the Delete (the caret is at the end)")
        self.d.key("KEYCODE_MOVE_HOME")
        gkey("a")
        gkey("b")
        expect("abmilky", "composing 'ab' at the start")
        gkey("Delete")
        expect("amilky", "Delete inside the composing word")
        gkey("Space")
        expect("a milky", "a space after the composing word")
        return "Gboard: composing, suggestion, Delete, Home + composing, Space; field and engine agree at each step"

    def t_focus_scroll(self):
        """Focus stays in the field across submits; a long list scrolls and keeps row identity."""
        c = corpus("rows")
        root = self.d.ui()
        self.d.tap("Add", root=root)
        self.d.wait_state(strip(c[3], "turn"), drop=("turn",))
        if self.field().get("focused") != "true":
            raise Fail("the field lost the focus after Add")
        # No tap on the field: the keys go to the focused field.
        # Turn 8: the third row is past `initial: 2`, and the host asks for the range [0, 3), as the step `scroll list 0 3` does.
        for word, turn in (("eggs", 5), ("bread", 8)):
            self.d.text(word)
            self.d.tap("Add", root=root)
            self.d.wait_state(strip(c[turn], "turn"), drop=("turn",))
        n, last = 3, f"r{MORE}"
        for i in range(1, MORE + 1):
            self.d.text(f"r{i:02d}")
            self.d.tap("Add", root=root, settle=0.2)
            n += 1
        self.d.wait_texts(lambda t: f"{n} left" in "".join(t), f"{n} rows")
        self.d.key("KEYCODE_BACK")
        for _ in range(10):
            if not self.d.ime_shown():
                break
            time.sleep(0.3)
        else:
            raise Fail("Back did not hide the keyboard")
        root = self.d.ui()
        if self.d.nodes(last, root=root):
            raise Fail("the list is not longer than the screen")
        x1, y1, x2, y2 = self.d.box(self.the_list(root))
        x = (x1 + x2) // 2
        for _ in range(10):
            self.d.sh(f"input swipe {x} {y2 - 40} {x} {y1 + 40} 300")
            time.sleep(0.5)
            if self.d.nodes(last):
                break
        else:
            raise Fail(f"{last} never came on screen")
        self.d.tap(last)
        s = self.d.wait_texts(lambda t: f"{n - 1} left" in "".join(t), f"toggle of {last}")
        done = [a["title"] for a in attrs(s["tree"], "checkbox") if a.get("checked") == "true"]
        if done != [last]:
            raise Fail(f"checked rows are {done}, not {last}")
        return f"focus kept over {n} submits; {n} rows, scrolled, {last} toggled"

    def the_list(self, root):
        """The scrollable list of the app (not of another window, such as the notification shade)."""
        for x in root.iter("node"):
            if x.get("scrollable") == "true" and x.get("package") == PKG:
                return x
        raise Fail("no scrollable list of the app on screen")

    def listing(self, root=None):
        """The list on screen: its node, and the (title, checkbox node, Delete node) of each row, from the top."""
        view = self.the_list(root if root is not None else self.d.ui())
        self.list_box = self.d.box(view)
        out = []
        boxes = [x for x in view.iter("node") if x.get("checkable") == "true"]
        deletes = self.d.nodes("Delete", root=view)
        for b in sorted(boxes, key=lambda x: self.d.box(x)[1]):
            title = next((t.get("text") for t in b.iter("node") if t.get("text")), None)
            _, y1, _, y2 = self.d.box(b)
            own = [x for x in deletes if y1 <= self.d.center(x)[1] <= y2]
            out.append((title, b, own[0] if own else None))
        return view, out

    def whole(self, want):
        """The rows on screen are a run of `want` with no gap or blank place; gives the (title, top) of each."""
        view, rows = self.listing()
        _, top, _, bottom = self.d.box(view)
        # A row that is cut by an edge can have no title in the dump.
        rows = [r for r in rows if r[0]]
        titles = [r[0] for r in rows]
        if not rows or titles[0] not in want:
            raise Fail(f"rows on screen are {titles}")
        at = want.index(titles[0])
        if titles != want[at : at + len(titles)]:
            raise Fail(f"rows on screen are {titles}, not a run of {want}")
        mid = [self.d.center(r[1])[1] for r in rows[1:-1]]
        steps = {b - a for a, b in zip(mid, mid[1:])}
        if not steps:
            raise Fail(f"a gap in the list: the only rows on screen are {titles}")
        step = max(steps)
        ends = [self.d.box(rows[0][1])[1] - top, bottom - self.d.box(rows[-1][1])[3]]
        if step - min(steps) > 2 or max(ends) > step:
            raise Fail(f"a gap in the list: steps {sorted(steps)}, {ends} px at the edges")
        return [(r[0], self.d.box(r[1])[1]) for r in rows]

    def drag(self, up, part=0.5):
        """A slow drag of the list (where `listing` found it) by a part of its height (up: to the rows below)."""
        x1, y1, x2, y2 = self.list_box
        x, h = (x1 + x2) // 2, int((y2 - y1) * part)
        a, b = (y2 - 60, y2 - 60 - h) if up else (y1 + 60, y1 + 60 + h)
        self.d.sh(f"input swipe {x} {a} {x} {b} 800")
        time.sleep(0.7)

    def walk(self, want, each=None):
        """From the first row to the last: every row of `want` comes on screen, in order, with no gap."""
        for _ in range(12):
            if self.whole(want)[0][0] == want[0]:
                break
            self.drag(up=False, part=0.8)
        seen = []
        for _ in range(20):
            titles = [t for t, _ in self.whole(want)]
            if each:
                each()
            seen += [t for t in titles if t not in seen]
            if titles[-1] == want[-1]:
                break
            self.drag(up=True)
        if seen != want:
            raise Fail(f"the rows seen are {seen}, not {want}")

    def t_delete(self):
        """Fill leaves room for what comes after it; Delete by touch in a scrolled list moves only the rows below."""
        want = ["milk", "eggs", "bread"] + [f"r{i:02d}" for i in range(1, MORE + 1)]
        self.listing()
        self.drag(up=False, part=0.3)
        for pick in (4, 1):
            before = self.whole(want)
            if before[0][0] == want[0]:
                raise Fail("the list is not scrolled")
            view, rows = self.listing()
            cut = [t for t, _, d in rows[1:-1] if d is None]
            if cut:
                raise Fail(f"no Delete label on screen in the rows {cut}")
            title, _, button = next(r for r in rows if r[0] == before[pick][0])
            x, y = self.d.center(button)
            self.d.sh(f"input tap {x} {y}")
            want.remove(title)
            # The last row is done.
            self.d.wait_texts(lambda t: f"{len(want) - 1} left" in "".join(t), f"Delete of {title}")
            # The text after the list (`height={Fill}`) is on screen.
            if not any(f"{len(want) - 1} left" in (n.get("text") or "") for n in self.d.ui().iter("node")):
                raise Fail("the text below the list is not on screen")
            after = self.whole(want)
            if after[:pick] != before[:pick]:
                raise Fail(f"the rows above {title} moved: {before[:pick]} to {after[:pick]}")
            if after[pick] != (before[pick + 1][0], before[pick][1]):
                raise Fail(f"the place of {title} has {after[pick]}, not {before[pick + 1][0]} at {before[pick][1]}")
        self.titles = want
        return f"Delete labels and the text below the list on screen; 2 rows deleted in a scrolled list, {len(want)} left"

    def t_filter(self):
        """Each filter shows its rows, the list scrolls through all of them, and the keyboard stays hidden."""
        want = self.titles
        if not want:
            raise Fail("no rows from the item delete")

        def choose(old, new):
            self.d.tap(old)
            self.d.tap(new, settle=1.2)
            # focus-scroll hid the keyboard; the field has the focus, and the menu closes: it must stay hidden.
            if self.d.ime_shown():
                raise Fail(f"the keyboard opened after the choice of {new}")

        self.walk(want)
        choose("All", "Active")
        self.walk(want[:-1])
        choose("Active", "All")

        def check_off():
            for t, b, _ in self.listing()[1]:
                if t and b.get("checked") == "false":
                    x, y = self.d.center(b)
                    self.d.sh(f"input tap {x} {y}")
            time.sleep(0.4)

        self.walk(want, check_off)
        self.d.wait_texts(lambda t: "0 left" in "".join(t), "all rows done")
        choose("All", "Done")
        self.walk(want)
        return f"scrolled through All ({len(want)}), Active ({len(want) - 1}), Done ({len(want)})"

    def t_rotation_field(self):
        """Rotation keeps a field's text being typed, and the caret at its end."""
        self.d.launch(cold=True)
        self.d.tap(cls="android.widget.EditText", settle=1.0)
        self.d.text("par")
        try:
            self.rotate(1)
            if self.field().get("text") != "par":
                raise Fail(f"the field shows {self.field().get('text')!r} after rotation")
            self.d.tap(cls="android.widget.EditText", settle=1.0)
            self.d.key("KEYCODE_MOVE_END")
            self.d.text("t")
            s = self.d.state()
            v = attrs(s["tree"], "text-field")[0].get("value")
            if v != "part":
                raise Fail(f"the value is {v!r} after rotation, not 'part'")
        finally:
            self.restore_rotation()
        return "'par' kept, 'part' after typing in landscape"

    # ------------------------------------------------------------ controls.apk

    def shown_node(self, what, pred, up=True):
        """The first node on screen that `pred` takes; the page is dragged (up: towards its end) until one is."""
        for _ in range(12):
            root = self.d.ui()
            found = [n for n in root.iter("node") if pred(n)]
            if found:
                return found[0]
            # Inside the page, not on the keyboard.
            box = [n for n in root.iter("node") if n.get("class") == "android.widget.ScrollView"]
            y1, h = (self.d.box(box[0])[1], self.d.box(box[0])[3] - self.d.box(box[0])[1]) if box else (0, self.d.box(root.find("node"))[3])
            x, a, b = 40, y1 + int(h * 0.8), y1 + int(h * 0.2)
            if not up:
                a, b = b, a
            self.d.sh(f"input swipe {x} {a} {x} {b} 400")
            time.sleep(0.8)
        raise Fail(f"{what}: not on screen after 12 drags")

    def values(self, tag, attr="value"):
        return [a.get(attr) for a in attrs(self.d.state()["tree"], tag)]

    def until_values(self, tag, want, attr="value"):
        end = time.time() + 8
        while True:
            got = self.values(tag, attr)
            if got == want:
                return
            if time.time() > end:
                raise Fail(f"{tag} {attr}: {got}, not {want}")
            time.sleep(0.3)

    def tap_at(self, n, part):
        """A tap at `part` (0 to 1) of the width of the node `n`, in the middle of its height. The bounds of a slider are
        wider than its track, so the ends are 40 px inside them (past the end of the track, which gives the end value)."""
        x1, y1, x2, y2 = self.d.box(n)
        self.d.sh(f"input tap {x1 + 40 + int((x2 - x1 - 80) * part)} {(y1 + y2) // 2}")
        time.sleep(0.5)

    def t_inputs_scroll(self):
        """The page is higher than the screen: a drag brings its end into view, and `ctx.scroll_to!` its top again."""
        self.d.launch(cold=True)
        if not self.d.nodes(text="Open"):
            raise Fail("no checkbox at the start")
        if self.d.nodes(text="Back to top"):
            raise Fail("the end of the page is on screen at the start: the page does not test a scroll")
        end = self.shown_node("the button at the end", lambda n: n.get("text") == "Back to top")
        if self.d.nodes(text="Open"):
            raise Fail("the top is still on screen at the end of the page")
        x, y = self.d.center(end)
        self.d.sh(f"input tap {x} {y}")
        time.sleep(1)
        if not self.d.nodes(text="Open") or self.d.nodes(text="Back to top"):
            raise Fail("scroll_to did not bring the top into view")
        return "a drag shows the end; scroll_to shows the top"

    def t_inputs_values(self):
        """A switch and two sliders send their values, and the engine writes them back."""
        self.d.launch(cold=True)
        sliders = lambda: self.d.nodes(cls="android.widget.SeekBar")
        if len(sliders()) != 2:
            raise Fail(f"{len(sliders())} sliders on screen, not 2")
        self.until_values("slider", ["3", "0.5"])
        for part, want in ((0.5, "5"), (1.0, "10"), (0.0, "0")):
            self.tap_at(sliders()[0], part)
            self.until_values("slider", [want, "0.5"])
        self.tap_at(sliders()[1], 1.0)
        self.until_values("slider", ["0", "1"])
        self.d.wait_texts(lambda t: "0 1" in "".join(t), "the text of the two values")
        self.d.tap("Show password")
        self.until_values("switch", ["true"], "checked")
        self.d.tap("Show password")
        self.until_values("switch", ["false"], "checked")
        return "slider 3 to 5, 10, 0; step 0.25 to 1; switch on and off"

    def hide_ime(self):
        """Back closes the keyboard; with no keyboard on screen it would leave the app."""
        if self.d.ime_shown():
            self.d.key("KEYCODE_BACK")
            time.sleep(0.8)

    def input_type(self):
        m = re.findall(r"inputType=0x([0-9a-f]+)", self.d.sh("dumpsys input_method"))
        return int(m[-1], 16) if m else None

    def t_inputs_field(self):
        """A secure field hides its text until the switch shows it; `keyboard` and `secure` set the input type; `lines` the height."""
        self.d.launch(cold=True)
        edits = lambda: self.d.nodes(cls="android.widget.EditText")
        name, secret = edits()[0], edits()[1]
        x, y = self.d.center(secret)
        self.d.sh(f"input tap {x} {y}")
        time.sleep(1.5)
        kind = self.input_type()
        # TYPE_CLASS_TEXT | TYPE_TEXT_VARIATION_PASSWORD
        if kind is None or kind & 0xFFF != 0x81:
            raise Fail(f"input type of the secure field: {kind and hex(kind)}, not a password")
        self.d.text("hunter2")
        self.until_values("text-field", ["", "hunter2", "", ""])
        shown = [n for n in edits() if n.get("password") == "true"]
        if len(shown) != 1 or "hunter2" in shown[0].get("text", ""):
            raise Fail(f"the secure field shows {[n.get('text') for n in edits()]}")
        self.hide_ime()
        self.d.tap("Show password")
        self.until_values("switch", ["true"], "checked")
        if not any(n.get("text") == "hunter2" for n in edits()):
            raise Fail(f"the field does not show its text after the switch: {[n.get('text') for n in edits()]}")
        self.hide_ime()
        kinds = {}
        # TYPE_TEXT_VARIATION_EMAIL_ADDRESS, TYPE_CLASS_NUMBER.
        for label, mask, want in (("Email", 0xFFF, 0x21), ("Notes", 0xF, 0x2)):
            hint = self.shown_node(f"the field {label}", lambda n: n.get("text") == label)
            x, y = self.d.center(hint)
            self.d.sh(f"input tap {x} {y}")
            time.sleep(1.5)
            kinds[label] = self.input_type()
            if kinds[label] is None or kinds[label] & mask != want:
                raise Fail(f"input type of {label}: {kinds[label] and hex(kinds[label])}, not {hex(want)}")
            self.hide_ime()
        tall = self.shown_node("Notes", lambda n: n.get("class") == "android.widget.EditText" and any(c.get("text") == "Notes" for c in n.iter("node")))
        one = self.d.box(name)
        if self.d.box(tall)[3] - self.d.box(tall)[1] < 1.5 * (one[3] - one[1]):
            raise Fail(f"the field of 3 lines is {self.d.box(tall)}, the field of one {one}")
        return "password hidden then shown; input types password, email " + hex(kinds["Email"]) + ", number " + hex(kinds["Notes"]) + "; 3 lines higher than 1"

    # ------------------------------------------------------------ fade.apk

    def turn_times(self):
        out = {}
        for line in self.d.logcat("-v", "epoch", "-s", "BoinkProbe").splitlines():
            m = re.match(r"\s*(\d+\.\d+).*BoinkProbe: turn (\d+) (-?\d+) leaving=(\d+)", line)
            if m:
                out[int(m.group(2))] = (float(m.group(1)), int(m.group(4)))
        return out

    def t_anims(self):
        """An outro plays for its time (200 ms), then its left removes the node: Linux turn 3."""
        c = corpus("fade")
        self.d.launch(cold=True)
        self.d.wait_state(c[0])
        root = self.d.ui()
        self.d.tap("toggle", root=root)
        self.d.wait_state(c[1])
        time.sleep(0.5)
        self.d.tap("toggle", root=root)
        self.d.wait_state(c[3], timeout=5)
        t = self.turn_times()
        if 2 not in t or 3 not in t:
            raise Fail(f"turn log {t}")
        if t[2][1] == 0:
            raise Fail("turn 2 left nothing leaving")
        ms = (t[3][0] - t[2][0]) * 1000
        if not 150 <= ms <= 2000:
            raise Fail(f"the outro took {ms:.0f} ms, not about 200")
        return f"outro {ms:.0f} ms, then left: state = fade turn 3"

    # ------------------------------------------------------------ motion.apk

    def shown(self):
        return labels(self.d.state()["tree"])

    def until(self, pred, what, timeout=4):
        end = time.time() + timeout
        while True:
            got = self.shown()
            if pred(got):
                return got
            if time.time() > end:
                raise Fail(f"{what}: the texts are {got}")
            time.sleep(0.2)

    def t_motion(self):
        """examples/android/motion: each part comes, goes and ends with its `left`, also one with a `play:` that has no end; two poses change; the keyed each moves; no animation line in the log."""
        self.d.launch(cold=True)
        root = self.d.ui()
        base = self.until(lambda t: t[-3:] == ["a", "b", "c"], "start")
        for button, word in (("Note", "Saved"), ("Pop", "Popped"), ("Tag", "New"), ("Steps", "Three"), ("Record", "On air")):
            self.d.tap(button, root=root, settle=0.2)
            self.until(lambda t: word in t, button + " shows")
            time.sleep(1.8)
            self.d.tap(button, root=root, settle=0.2)
            self.until(lambda t: word not in t, button + " goes", timeout=5)
        # A revival: the exit of Pop runs for about a second; the second tap brings the part back, and it stays.
        self.d.tap("Pop", root=root, settle=0.2)
        self.d.tap("Pop", root=root, settle=0.3)
        self.d.tap("Pop", root=root, settle=0.3)
        time.sleep(2.5)
        self.until(lambda t: "Popped" in t, "the revived part stays")
        self.d.tap("Pop", root=root, settle=0.2)
        self.until(lambda t: "Popped" not in t, "Pop goes at last", timeout=5)
        poses = lambda: [a.get("pose") for a in attrs(self.d.state()["tree"], "text") if a.get("pose")]
        before = poses()
        self.d.tap("Sheet", root=root, settle=0.3)
        self.d.tap("Wide", root=root, settle=0.3)
        after = poses()
        if len(before) != 2 or len(after) != 2 or before[0] == after[0] or before[1] == after[1]:
            raise Fail(f"the poses did not change: {before} then {after}")
        self.d.tap("Shuffle", root=root, settle=0.5)
        got = self.until(lambda t: t[-3:] == ["c", "a", "b"], "Shuffle")
        bad = [l for l in self.d.logcat("-s", "Boink").splitlines() if "anim:" in l]
        if bad:
            raise Fail("an animation line in the log: " + bad[0])
        return "five parts came and went, a revival stayed, two poses changed, Shuffle gave c a b, no animation line in the log"

    # ------------------------------------------------------------ anim.apk

    def load(self, name):
        """The module tests/android/NAME.py, also for the modules that are loaded after it."""
        import importlib.util
        spec = importlib.util.spec_from_file_location(name, os.path.join(ROOT, f"tests/android/{name}.py"))
        m = sys.modules[name] = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(m)
        return m

    def the_player(self):
        """The runner of tests/android/anim.py."""
        if self.player is None:
            sys.modules.setdefault("device", sys.modules[__name__])
            self.player = self.load("anim").Run(self.d)
            self.player.begin()
        return self.player

    def anim_item(self, name):
        """One item of tests/android/anim.py (the player against the oracle) on anim.apk."""
        return self.the_player().item(name)

    # ------------------------------------------------------------ progress.apk

    def progress_item(self, name):
        """One item of tests/android/progress.py (the element `progress`) on progress.apk."""
        player = self.the_player()
        if self.bars is None:
            self.bars = self.load("progress").Run(self.d, player)
        return self.bars.item(name)

    # ------------------------------------------------------------ overlay.apk

    def overlay_item(self, name):
        """One item of tests/android/overlay.py (controls over a `gpu-surface`) on overlay.apk."""
        player = self.the_player()
        if self.hud is None:
            self.hud = self.load("overlay").Run(self.d, player)
        return self.hud.item(name)

    # ------------------------------------------------------------ play.apk

    def play_item(self, name):
        """One item of tests/android/play.py (the loops of `play:`) on play.apk."""
        player = self.the_player()
        if self.loops is None:
            self.load("progress")
            self.loops = self.load("play").Run(self.d, player)
        return self.loops.item(name)

    # ------------------------------------------------------------ routes.apk

    def nav_item(self, name):
        """One item of tests/android/nav.py (Back and the native stack of a routed app) on routes.apk."""
        if self.router is None:
            sys.modules.setdefault("device", sys.modules[__name__])
            import importlib.util
            spec = importlib.util.spec_from_file_location("nav", os.path.join(ROOT, "tests/android/nav.py"))
            nav = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(nav)
            self.router = nav.Run(self.d, self)
        return self.router.item(name)

    # ------------------------------------------------------------ sheets.apk

    def sheet_item(self, name):
        """One item of tests/android/sheets.py (sheets and covers of a routed app) on sheets.apk."""
        if self.sheets is None:
            sys.modules.setdefault("device", sys.modules[__name__])
            import importlib.util
            spec = importlib.util.spec_from_file_location("sheets", os.path.join(ROOT, "tests/android/sheets.py"))
            sheets = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(sheets)
            self.sheets = sheets.Run(self.d, self)
        return self.sheets.item(name)

    # ------------------------------------------------------------ tabs.apk

    def tab_item(self, name):
        """One item of tests/android/tabs.py (tabs of a routed app) on tabs.apk."""
        if self.tabs is None:
            sys.modules.setdefault("device", sys.modules[__name__])
            import importlib.util
            spec = importlib.util.spec_from_file_location("tabs", os.path.join(ROOT, "tests/android/tabs.py"))
            tabs = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(tabs)
            self.tabs = tabs.Run(self.d, self)
        return self.tabs.item(name)

    # ------------------------------------------------------------ images.apk

    def image_item(self, name):
        """One item of tests/android/images.py (remote images) on images.apk."""
        if self.images is None:
            sys.modules.setdefault("device", sys.modules[__name__])
            import importlib.util
            spec = importlib.util.spec_from_file_location("images", os.path.join(ROOT, "tests/android/images.py"))
            images = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(images)
            self.images = images.Run(self.d, self)
        return self.images.item(name)

    # ------------------------------------------------------------ socket.apk

    def socket_item(self, name):
        """One item of tests/android/websocket.py (`pf.WebSocket`) on socket.apk."""
        if self.sockets is None:
            import importlib.util
            sys.modules.setdefault("device", sys.modules[__name__])
            spec = importlib.util.spec_from_file_location("websocket", os.path.join(ROOT, "tests/android/websocket.py"))
            sockets = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(sockets)
            self.sockets = sockets.Run(self.d, self)
        return self.sockets.item(name)

    # ------------------------------------------------------------ dialog.apk

    def dialog_item(self, name):
        """One item of tests/android/dialog.py (dialogs of a routed app) on dialog.apk."""
        if self.dialogs is None:
            sys.modules.setdefault("device", sys.modules[__name__])
            import importlib.util
            spec = importlib.util.spec_from_file_location("dialog", os.path.join(ROOT, "tests/android/dialog.py"))
            dialog = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(dialog)
            self.dialogs = dialog.Run(self.d, self)
        return self.dialogs.item(name)

    # ------------------------------------------------------------ tasks.apk

    def t_tasks(self):
        """Fibers on this ABI: a sleeping task resumes and writes; a stack overflow abandons only its task."""
        self.d.launch(cold=True)
        root = self.d.ui()
        pid = self.d.pid()
        self.d.tap("Load", root=root)
        self.d.wait_texts(lambda t: t[0].startswith("loaded at ") and t[1] == "1", "Load")
        self.d.tap("Deep", root=root, settle=1.5)
        log = self.d.logcat("-s", "Boink")
        if "stack overflow (the stack guard)" not in log:
            raise Fail("no guard log line after Deep: " + log[-300:])
        if self.d.pid() != pid:
            raise Fail("the process ended after Deep")
        self.d.tap("Load", root=root)
        self.d.wait_texts(lambda t: t[0].startswith("loaded at ") and t[1] == "2", "Load after Deep")
        self.d.tap("Keep", root=root, settle=0.1)
        self.d.tap("Hide", root=root)
        self.d.wait_texts(lambda t: t[0] == "kept" and "Slow" not in t, "Keep, then Hide")
        self.d.no_crash(pid)
        return "sleep/resume, guard hit abandoned the task, root task outlived its branch"

    def t_art_signals(self):
        """With the guard's SIGSEGV handler in front, ART's implicit null checks still throw."""
        pid = self.d.pid()
        log = self.d.logcat("-s", "Boink")
        if "stack overflow (the stack guard)" not in log:
            raise Fail("the guard was not hit before (run tasks first)")
        m = self.d.probe("npe")
        if m.get("npe") != "caught 100000 of 100000":
            raise Fail(f"npe probe: {m}")
        if self.d.pid() != pid:
            raise Fail("the process ended in the npe probe")
        self.d.tap("Load")
        self.d.wait_texts(lambda t: t[0].startswith("loaded at ") and t[1] == "3", "Load after the npe probe")
        self.d.no_crash(pid)
        return "100000 NPEs caught after a guard hit; the app goes on"

    # ------------------------------------------------------------ lazy.apk

    def lazy_view(self):
        """What is on screen: the (top, bottom) of the list, the {place: (top, bottom)} of its rows, the two status texts."""
        root = self.d.ui()
        view = self.the_list(root)
        _, top, _, bottom = self.d.box(view)
        # The label is as high as its row (the bounds of a field are not exact: they are at least 48 dp).
        rows = {}
        for n in view.iter("node"):
            m = re.match(r"row (\d+)", n.get("text") or "")
            if m:
                _, y1, _, y2 = self.d.box(n)
                rows[int(m.group(1))] = (y1, y2)
        if not rows:
            raise Fail("no rows on screen")
        status = " ".join(n.get("text") or "" for n in root.iter("node"))
        shown = re.search(r"(\d+) to (\d+) of (\d+)", status)
        count = re.search(r"(\d+) events, (\d+) repeats", status)
        if not shown or not count:
            raise Fail("no range text on screen: " + status[:200])
        return (top, bottom), rows, tuple(map(int, shown.groups())), tuple(map(int, count.groups()))

    def lazy_shown(self, what):
        """The view when the range text names exactly the rows on screen, and no range event was a repeat."""
        end = time.time() + 5
        while True:
            port, rows, shown, (events, repeats) = self.lazy_view()
            places = sorted(rows)
            if repeats:
                raise Fail(f"{what}: {repeats} of {events} range events repeat the range before")
            if places == list(range(places[0], places[-1] + 1)) and shown == (places[0], places[-1] + 1, 1000):
                return port, rows, shown, events
            if time.time() > end:
                raise Fail(f"{what}: the range text is {shown}, the rows on screen are {places}")
            time.sleep(0.3)

    def lazy_drag(self, up, ms=300):
        x1, y1, x2, y2 = self.d.box(self.the_list(self.d.ui()))
        a, b = (y2 - 60, y1 + 60) if up else (y1 + 60, y2 - 60)
        self.d.sh(f"input swipe {(x1 + x2) // 4} {a} {(x1 + x2) // 4} {b} {ms}")
        time.sleep(0.7)

    def t_lazy_range(self):
        """`onrange` gives the rows on screen, not the mounted ones, once for each change."""
        self.d.launch(cold=True)
        _, _, shown, events = self.lazy_shown("start")
        seen = [shown]
        for what in ("up", "up", "up", "down", "Last", "down", "First"):
            if what in ("up", "down"):
                self.lazy_drag(what == "up")
            else:
                self.d.tap(what, settle=0.7)
            _, _, shown, now = self.lazy_shown(f"after {what}")
            if shown == seen[-1] or now <= events:
                raise Fail(f"{what}: range {seen[-1]} to {shown}, events {events} to {now}")
            lz = self.d.state()["lazy"][0]
            if lz[5] != NONE:
                raise Fail(f"{what}: row {lz[5]} is pinned, and no field has the focus")
            if lz[3] > max(0, shown[0] - 4) or lz[4] < min(1000, shown[1] + 4):
                raise Fail(f"{what}: the places {lz[3]} to {lz[4]} are mounted, in view are {shown}")
            # Nothing moves: no event.
            time.sleep(0.5)
            if self.lazy_shown(f"rest after {what}")[3] != now:
                raise Fail(f"{what}: a range event while the list rests")
            events = now
            seen.append(shown)
        return f"{len(seen)} ranges = the rows on screen, {events} events, no repeat"

    def t_lazy_scroll(self):
        """`ctx.scroll_to!` of row 500, which is higher than the others: Start, Center, End and Nearest."""
        self.d.launch(cold=True)

        def go(*buttons):
            for b in buttons:
                self.d.tap(b, settle=0.7)
            port, rows, _, _ = self.lazy_shown(" ".join(buttons))
            if 500 not in rows:
                raise Fail(f"{' '.join(buttons)}: row 500 is not on screen, {min(rows)} to {max(rows)} are")
            return port, rows[500]

        (top, bottom), row = go("First", "Start")
        high = row[1] - row[0]
        middle = (top + bottom - high) // 2
        for buttons, want in (
            (("Start",), top),
            (("First", "Center"), middle),
            (("Nearest",), middle),
            (("First", "End"), bottom - high),
            (("First", "Nearest"), bottom - high),
            (("Nearest",), bottom - high),
            (("Last", "Nearest"), top),
            (("Last", "Center"), middle),
            (("Last", "End"), bottom - high),
        ):
            _, got = go(*buttons)
            if abs(got[0] - want) > 2 or abs(got[1] - want - high) > 2:
                raise Fail(f"{' '.join(buttons)}: row 500 is at {got}, not {(want, want + high)}, in the list {(top, bottom)}")
        # Cut by an edge: the smallest scroll shows all of it at that edge.
        for button, move, want in (("Start", 100, top), ("End", -100, bottom - high)):
            go(button)
            self.d.sh(f"input swipe 250 {middle} 250 {middle - move} 1000")
            time.sleep(0.7)
            cut = self.lazy_view()[1].get(500, (0, 0))
            if not 0 < cut[1] - cut[0] < high - 2:
                raise Fail(f"row 500 is at {cut}: not cut by the edge")
            _, got = go("Nearest")
            if abs(got[0] - want) > 2 or abs(got[1] - want - high) > 2:
                raise Fail(f"Nearest of a cut row: row 500 is at {got}, not {(want, want + high)}")
        return f"row 500 ({high} px) at the top, middle and bottom of {bottom - top} px; Nearest from above, below, in view and cut"

    def t_lazy_pin(self):
        """The row that holds the focus stays mounted out of view, with the text that only its field has."""
        self.d.launch(cold=True)

        def note(place):
            """The text of the field of a row on screen."""
            _, rows, _, _ = self.lazy_shown(f"row {place}")
            if place not in rows:
                raise Fail(f"row {place} is not on screen, {min(rows)} to {max(rows)} are")
            for n in self.d.nodes(cls="android.widget.EditText"):
                if self.d.box(n)[1] == rows[place][0]:
                    return n
            raise Fail(f"no field in row {place}")

        def away(what, place, text):
            lz = self.d.state()
            rec, kept = lz["lazy"][0], [int(x.split()[1]) for x in texts(lz["tree"]) if x.startswith("row ")]
            if not rec[5] == place < rec[3] or place not in kept or place + 1 in kept:
                raise Fail(f"{what}: the lazy record is {rec}, mounted rows {kept}")
            if place in self.lazy_shown(what)[1]:
                raise Fail(f"{what}: row {place} is still on screen")
            self.d.tap("First", settle=0.7)
            got = note(place).get("text")
            if got != text:
                raise Fail(f"{what}: the field of row {place} has {got!r} after the way back, not {text!r}")

        def type_in(place, s):
            x, y = self.d.center(note(place))
            self.d.sh(f"input tap {x} {y}")
            time.sleep(1)
            self.d.text(s)
            if self.d.ime_shown():
                self.d.key("KEYCODE_BACK")
                time.sleep(0.7)

        type_in(3, "keep")
        for _ in range(4):
            self.lazy_drag(up=True)
        away("after drags", 3, "keep")
        self.d.tap("Last", settle=0.7)
        away("after Last", 3, "keep")
        # The focus did not move: the keys still go to the field.
        self.d.text("er")
        if note(3).get("text") != "keeper":
            raise Fail(f"the field has {note(3).get('text')!r} after more keys, not 'keeper'")
        type_in(5, "next")
        self.d.tap("Last", settle=0.7)
        away("focus in row 5", 5, "next")
        return "the text of row 3, then of row 5, kept while the row was far out of view; only that row stayed mounted"

    # ------------------------------------------------------------ crash.apk

    def t_fatal(self):
        """A Roc crash on the main stack: one fatal log line, SIGABRT, a tombstone, no hang."""
        self.d.launch(cold=True)
        self.d.tap("+")
        self.d.wait_texts(lambda t: t[0] == "1", "+")
        pid = self.d.pid()
        self.d.adb("logcat", "-b", "all", "-c")
        self.d.tap("crash", settle=0)
        end = time.time() + 10
        while self.d.pid() == pid and time.time() < end:
            time.sleep(0.3)
        if self.d.pid() == pid:
            raise Fail("the process still runs 10 s after the crash (a hang)")
        time.sleep(2)
        main = self.d.logcat("-s", "Boink:F")
        if "roc crashed: boink probe: a crash on purpose" not in main:
            raise Fail("no fatal Boink line: " + main[-300:])
        crash = self.d.logcat("-b", "crash")
        if "SIGABRT" not in crash or PKG not in crash:
            raise Fail("no SIGABRT crash dump of the app: " + crash[-300:])
        if "Abort message: 'roc crashed: boink probe" not in crash:
            raise Fail("the crash dump has no abort message")
        tomb = self.d.logcat("-s", "tombstoned")
        if f"received crash request for pid {pid}" not in tomb or "Tombstone written to" not in tomb:
            raise Fail("no tombstone of the app: " + tomb[-300:])
        self.d.launch()
        self.d.wait_texts(lambda t: t[0] == "0", "relaunch after the crash")
        return "F Boink line, SIGABRT dump with abort message, tombstone, relaunch at 0"

    # ------------------------------------------------------------ persist.apk

    def label_is(self, want, what=None, timeout=8):
        """Wait until a `text` element of the state reads `want`."""
        end = time.time() + timeout
        got = []
        while True:
            got = labels(self.d.state()["tree"])
            if want in got:
                return got
            if time.time() > end:
                raise Fail(f"{what or want!r}: the texts are {got}")
            time.sleep(0.3)

    def stored_files(self):
        return self.d.sh(f"run-as {PKG} ls files/boink", check=False).split()

    def stop_app(self):
        self.d.sh(f"am force-stop {PKG}")
        time.sleep(0.5)
        if self.d.pid():
            raise Fail("force-stop left the process")

    def t_persist_relaunch(self):
        """Three +, Home (the host flushes at onStop), force-stop, a cold launch: the count is back, and storage.bin is in files/boink."""
        self.d.sh(f"pm clear {PKG}")
        self.d.launch(cold=True)
        self.label_is("count 0", "a clean start")
        root = self.d.ui()
        for _ in range(3):
            self.d.tap("+", root=root)
        self.label_is("count 3")
        self.d.key("KEYCODE_HOME")
        time.sleep(1)
        self.stop_app()
        self.d.launch(cold=True)
        self.label_is("count 3", "the count after a kill")
        files = self.stored_files()
        if "storage.bin" not in files:
            raise Fail(f"files/boink has {files}, not storage.bin")
        return "count 3 back after Home and force-stop; storage.bin in files/boink"

    def t_persist_kill(self):
        """One more + and no Home: the write job of the host ran within 1 s, so a force-stop keeps it."""
        self.d.launch(cold=True)
        self.label_is("count 3")
        self.d.tap("+")
        self.label_is("count 4")
        time.sleep(1)
        self.stop_app()
        self.d.launch(cold=True)
        self.label_is("count 4", "the count after a kill with no Home")
        return "count 4 back after a force-stop 1 s after the tap"

    def t_persist_remove(self):
        """clear removes the key: after Home and a force-stop the count starts at 0 again, and storage.bin has no key `count`."""
        self.d.launch(cold=True)
        self.label_is("count 4")
        self.d.tap("clear")
        self.d.key("KEYCODE_HOME")
        time.sleep(1)
        self.stop_app()
        data = self.d.adb_bytes("exec-out", f"run-as {PKG} cat files/boink/storage.bin")
        if b"count" in data:
            raise Fail(f"storage.bin still has the key count ({len(data)} bytes)")
        self.d.launch(cold=True)
        self.label_is("count 0", "the count after a clear")
        return f"count 0 after clear, Home, force-stop; storage.bin is {len(data)} bytes with no key count"

    def t_session_gone(self):
        """The session value is process memory: gone after a force-stop; the local value stays."""
        self.d.launch(cold=True)
        self.label_is("count 0")
        root = self.d.ui()
        self.d.tap("+", root=root)
        self.d.tap("Session", root=root)
        self.d.tap("Set", root=root)
        self.label_is("session set")
        self.label_is("count 1")
        self.d.key("KEYCODE_HOME")
        time.sleep(1)
        self.stop_app()
        self.d.launch(cold=True)
        got = self.label_is("count 1", "the local count after a kill")
        if "session -" not in got or "clicked" not in got:
            raise Fail(f"after the kill the texts are {got}: want session - and clicked")
        return "session back to its default, count 1 and the saved text kept"

    def t_lock(self):
        """io.exclusive! answers on bionic (the HOME fallback of the macOS lock directory would fail here)."""
        self.d.launch(cold=True)
        self.label_is("bumped 0")
        self.d.tap("bump")
        got = self.label_is("bumped 1", "bump")
        if "lock " not in got:
            raise Fail(f"the lock text is not empty: {got}")
        return "bumped 1, no lock error"

    # ------------------------------------------------------------ k3.apk

    def k3_shows(self, *want):
        """The column has these texts and the button: in the mirror and on the screen, no other view."""
        views = [("text", w) for w in want] + [("button", "next")]
        drawn = lambda n: "".join(texts(n))
        end = time.time() + 10
        while True:
            tree = self.d.state()["tree"]
            column = tree[5][0]
            got = [(k[3], drawn(k)) for k in column[5] if k[2] in (0, 1, 2)]
            if got == views and len(tree[5]) == 1:
                break
            if time.time() > end:
                raise Fail(f"the column is {got}, not {views}")
            time.sleep(0.3)
        screen = [n.get("text") for n in self.d.nodes() if n.get("package") == PKG and n.get("text")]
        if screen != [t for _, t in views]:
            raise Fail(f"the texts on the screen are {screen}, not {[t for _, t in views]}")

    def t_k3_loads(self):
        """A `{#await}` in a column, a `{@load}` and an `{#await}` in a `text`; "next" loads one new key."""
        self.d.launch(cold=True)
        pid = self.d.pid()
        self.k3_shows("title", "beside bob", "inline cy", "di")
        self.d.tap("next")
        self.k3_shows("title", "beside cy", "inline di", "eve")
        got = sorted(self.server.hits())
        want = [f"GET /u/{k}" for k in (2, 3, 4, 5)]
        if got != want:
            raise Fail(f"the requests are {got}, not {want}")
        self.d.no_crash(pid)
        return "4 requests, the texts before and after next, no extra view"

    # ------------------------------------------------------------ net.apk

    def net_up(self):
        self.server.start()

    def net_down(self):
        self.server.close()

    def t_query_load(self):
        """A cold start loads a: "Loading a", then "Got alpha" within 4 s (the server holds the answer 1.5 s)."""
        self.d.launch(cold=True)
        t0 = time.time()
        seen = []
        end = t0 + 4
        while time.time() < end:
            line = [l for l in labels(self.d.state()["tree"]) if l.split(" ")[0] in ("Idle", "Loading", "Got", "Failed")]
            if line and (not seen or seen[-1] != line[0]):
                seen.append(line[0])
            if line and line[0] == "Got alpha":
                break
            time.sleep(0.1)
        if "Got alpha" not in seen:
            raise Fail(f"no Got alpha in 4 s: {seen}")
        if "Loading a" not in seen:
            raise Fail(f"Got alpha with no Loading a before it: {seen}")
        return f"{' then '.join(seen)} after {time.time() - t0:.1f} s"

    def t_query_cache(self):
        """Key b loads beta; back to key a is the cached alpha at once: no Loading a, no refetch."""
        self.d.launch(cold=True)
        self.label_is("Got alpha", timeout=5)
        root = self.d.ui()
        self.d.tap("Key b", root=root, settle=0)
        self.label_is("Got beta", timeout=5)
        t0 = time.time()
        self.d.tap("Key a", root=root, settle=0)
        t1 = time.time()
        got = labels(self.d.state()["tree"])
        t2 = time.time()
        if "Got alpha" not in got:
            raise Fail(f"{t2 - t1:.2f} s after the tap the texts are {got}, not Got alpha")
        time.sleep(0.5)
        got = labels(self.d.state()["tree"])
        if "Got alpha" not in got:
            raise Fail(f"0.5 s later the texts are {got}")
        return f"Got alpha {t2 - t1:.2f} s after the tap (the probe is that long); nothing loaded again"

    def answers(self):
        """The number of answers that the host gave to the engine since the install (its `http: request N answered` log lines)."""
        return len(re.findall(r"http: request \d+ answered", self.d.logcat("-s", "Boink")))

    def t_http_cancel(self):
        """slow starts /slow?ms=5000, stop ends it: the server sees the client go (aborted +1), the host gives no answer for it, and the app goes on."""
        # The answers of the items before are not counted.
        self.d.adb("logcat", "-b", "all", "-c")
        self.d.launch(cold=True)
        pid = self.d.pid()
        self.label_is("Got alpha", timeout=5)
        base = self.server.stats()
        # The host logs each answer that it gives to the engine: a canceled request must give none.
        answered = self.answers()
        if answered != 1:
            raise Fail(f"{answered} answers before slow, want 1 (alpha)")
        root = self.d.ui()
        self.d.tap("slow", root=root, settle=0.3)
        self.label_is("Waiting", timeout=3)
        self.d.tap("stop", root=root, settle=0)
        t0 = time.time()
        end = t0 + 2
        while self.server.stats() != base + 1:
            if time.time() > end:
                raise Fail(f"the server's aborted count is {self.server.stats()}, not {base + 1}, 2 s after stop")
            time.sleep(0.05)
        took = time.time() - t0
        time.sleep(6)
        if self.server.stats() != base + 1:
            raise Fail(f"the aborted count is {self.server.stats()} after 6 s, not {base + 1}")
        if self.answers() != answered:
            raise Fail(f"the host answered the canceled request: {self.answers()} answers, not {answered}")
        got = labels(self.d.state()["tree"])
        if any(l.startswith("Slow") for l in got) or "Waiting" in got:
            raise Fail(f"the slow part is still there: {got}")
        log = self.d.logcat()
        bad = [l for l in log.splitlines() if re.search(r"StrictMode|NetworkOnMainThread|policy=", l)]
        if bad:
            raise Fail("StrictMode or NetworkOnMainThread in logcat: " + " | ".join(bad[:3]))
        self.d.no_crash(pid)
        return f"aborted +1 in {took:.2f} s after stop, no late answer, no StrictMode line"

    def t_http_timeout(self):
        """timeout (500 ms) ends with Timeout, and the engine cancels the request: the server sees the client go."""
        self.d.launch(cold=True)
        self.label_is("Got alpha", timeout=5)
        base = self.server.stats()
        self.d.tap("timeout", settle=0)
        t0 = time.time()
        self.label_is("out failed Timeout", timeout=4)
        shown = time.time() - t0
        end = time.time() + 2
        while self.server.stats() != base + 1:
            if time.time() > end:
                raise Fail(f"the aborted count is {self.server.stats()}, not {base + 1}")
            time.sleep(0.05)
        return f"Timeout shown {shown:.1f} s after the tap, aborted +1"

    def t_cookies(self):
        """anon sends none; login stores the cookie; whoami sends it; anon still sends none; a new process has an empty jar."""
        self.d.launch(cold=True)
        self.label_is("Got alpha", timeout=5)
        root = self.d.ui()
        self.d.tap("anon", root=root)
        self.label_is("out cookie: ", "anon")
        self.d.tap("login", root=root)
        self.label_is("out login set", "login")
        self.d.tap("whoami", root=root)
        self.label_is("out cookie: sid=abc", "whoami")
        self.d.tap("anon", root=root)
        self.label_is("out cookie: ", "anon after login")
        self.stop_app()
        self.d.launch(cold=True)
        self.label_is("Got alpha", timeout=5)
        self.d.tap("whoami")
        self.label_is("out cookie: ", "whoami in a new process")
        return "cookie: ; cookie: sid=abc; cookie: ; a new process: cookie: "

    def t_redirect(self):
        """hops follows three redirects and shows the body and the final URL."""
        self.d.launch(cold=True)
        self.label_is("Got alpha", timeout=5)
        self.d.tap("hops")
        end = time.time() + 6
        while True:
            got = [l for l in labels(self.d.state()["tree"]) if l.startswith("out hops done")]
            if got:
                break
            if time.time() > end:
                raise Fail("no hops done")
            time.sleep(0.3)
        if not got[0].endswith("/hops?n=0"):
            raise Fail(f"the final URL is not .../hops?n=0: {got[0]!r}")
        return got[0]

    def t_patch(self):
        """PATCH: the server saw that method."""
        self.d.launch(cold=True)
        self.label_is("Got alpha", timeout=5)
        self.d.tap("patch")
        self.label_is("out PATCH", "patch", timeout=6)
        return "the server saw PATCH"

    # ------------------------------------------------------------ value.apk

    # ------------------------------------------------------------ phone.apk

    def t_phone_share(self):
        """`Mobile.share!` opens the system chooser with the text; Back returns to the app."""
        self.d.launch(cold=True)
        pid = self.d.pid()
        self.d.tap("Share", settle=2)
        top = self.d.sh("dumpsys activity activities | grep -E 'ResumedActivity'")
        if "Chooser" not in top:
            raise Fail("no chooser after Share: " + top.strip()[:300])
        shown = [n.get("text", "") for n in self.d.nodes(root=self.d.ui())]
        if not any("boink note: two" in t for t in shown):
            raise Fail(f"the chooser does not show the text: {shown[:20]}")
        self.d.key("4")
        time.sleep(1)
        self.d.wait_texts(lambda t: "active;" in t, "the app after Back")
        self.d.no_crash(pid)
        return "chooser with the text, Back returns"

    def pasted(self, button, want):
        """Press `button`, paste into the empty field and wait for `want` in it."""
        self.d.launch(cold=True)
        self.d.tap(button)
        self.d.tap(cls="android.widget.EditText", settle=1)
        self.d.key("279")
        end = time.time() + 8
        while True:
            got = [a.get("value", "") for a in attrs(self.d.state()["tree"], "text-field")]
            if got and want in got[0]:
                return got[0]
            if time.time() > end:
                raise Fail(f"after {button} the paste gives {got}, not {want!r}")
            time.sleep(0.3)

    def t_phone_copy(self):
        """`Mobile.copy!` (core `Clipboard.copy!`, kind 41) sets the clipboard: a paste gives the text. A copy and a haptic of one handler both happen."""
        # Both first: the clipboard then holds another text than the note, also after an earlier run.
        self.d.logcat("-c")
        self.pasted("Both", "both")
        log = self.d.logcat("-s", "Boink")
        if "clipboard: write, 4 chars, 200" not in log or "phone: haptic success" not in log:
            raise Fail("Both: not both in the log: " + log[-300:])
        first = self.pasted("Copy", "boink note: two")
        return f"paste gives {first!r}; Both copies and vibrates"

    def t_phone_haptic(self):
        """Each kind of `Mobile.haptic!` reaches the host, and the system gets a vibration of the app."""
        self.d.launch(cold=True)
        pid = self.d.pid()
        self.d.logcat("-c")
        root = self.d.ui()
        for word in ("Tap", "Success", "Warning", "Error"):
            self.d.tap(word, root=root)
        log = self.d.logcat("-s", "Boink")
        missing = [w for w in ("tap", "success", "warning", "error") if f"phone: haptic {w}" not in log]
        if missing:
            raise Fail(f"no log line for {missing}: " + log[-300:])
        self.d.no_crash(pid)
        return "four kinds in the log"

    def t_phone_state(self):
        """`app-state`: told `active` at mount, `background` at Home, `active` at the return; a rotation is not the background."""
        self.d.launch(cold=True)
        pid = self.d.pid()
        states = lambda t: "".join(x for x in t if x.startswith(("active", "background")))
        self.d.wait_texts(lambda t: states(t) == "active;", "told at mount")
        self.d.key("3")
        time.sleep(2)
        self.d.launch()
        self.d.wait_texts(lambda t: states(t) == "active;background;active;", "Home and return")
        try:
            self.rotate(1)
            self.rotate(0)
            self.d.wait_texts(lambda t: states(t) == "active;background;active;", "no change on rotation")
        finally:
            self.restore_rotation()
        if self.d.pid() != pid:
            raise Fail("the process ended")
        self.d.no_crash(pid)
        return "active, background on Home, active on return, nothing on rotation"

    def t_value(self):
        """`{@render e}`: the tree of data (level 2, level 1, end, leaf 0), deeper and wider rebuild it, a click changes only its button, `dropped` does nothing."""
        tree = lambda t: [x for x in t if x.startswith(("level", "end", "leaf"))]
        has = lambda t, w: w in "|".join(t).replace("|", "")
        self.d.launch(cold=True)
        s = self.d.wait_texts(lambda t: "level 2" in t, "the first tree")
        want = ["level 2", "level 1", "end", "leaf 0", "leaf 0"]
        if tree(texts(s["tree"])) != want:
            raise Fail(f"the first tree is {tree(texts(s['tree']))}, not {want}")
        pid = self.d.pid()
        self.d.tap("clicks 0")
        s = self.d.wait_texts(lambda t: has(t, "clicks 1"), "clicks 1")
        if tree(texts(s["tree"])) != want:
            raise Fail("a click changed the tree")
        self.d.tap("deeper")
        s = self.d.wait_texts(lambda t: "level 3" in t, "deeper: level 3")
        self.d.tap("wider")
        s = self.d.wait_texts(lambda t: sum(1 for x in t if x.startswith("leaf")) >= 6, "wider: more leaves")
        if not has(texts(s["tree"]), "clicks 1"):
            raise Fail("the click count was lost")
        self.d.tap("dropped")
        time.sleep(0.5)
        if texts(self.d.state()["tree"]) != texts(s["tree"]):
            raise Fail("the dropped button changed the screen")
        log = [l for l in self.d.logcat("-s", "Boink").splitlines() if "refused" in l]
        if not any("has no state" in l for l in log):
            raise Fail("the check build logged no refused line for the dropped handler (logcat Boink: " + repr(log[:2]) + ")")
        self.d.no_crash(pid)
        return "tree 2/1/end/leaf 0, deeper and wider rebuild, click local, dropped inert; refused line: " + log[0].split(": ", 1)[-1][:90]

    # ------------------------------------------------------------ gpu.apk (GPU14)

    GPU_KINDS = "read 1,2,30,4; doubled 2,4,60,8; grid ok; stride invalid; source invalid; stale invalid; sampler made"
    # tests/spec/specs/gpu_textures.scm, the same line on every host.
    GPU_TEXTURES = "depth target made; layers 10,20,30,40,50,60,70,80,90,100; cube made; volume 1,2,3,4,5,6,7,8,9; generated 0,100,200,100,100; indirect made; layers on D2 invalid; depth bytes unsupported; r8 storage unsupported; R32Float mips unsupported; 2 samples unsupported; sampler invalid; render kinds answer; 139 to 149 unsupported"

    def gpu_log(self, pred, what, timeout=30):
        """The text of the log node when `pred` holds; a GPU error line fails at once with its text."""
        end = time.time() + timeout
        while True:
            t = [x for x in texts(self.d.state()["tree"]) if x.startswith(("read", "depth", "unsupported", "no GPU", "holding", "one surface", "invalid", "lost", "out of memory"))]
            line = t[0] if t else ""
            if pred(line):
                return line
            if line.startswith(("unsupported", "no GPU", "lost", "out of memory")) or time.time() > end:
                raise Fail(f"{what}: the log is {line!r}")
            time.sleep(0.3)

    def gpu_device(self):
        """The adapter of the app's device, from the engine's log line (`gpu: device ...`)."""
        lines = [l for l in self.d.logcat("-s", "Boink").splitlines() if "gpu: device" in l]
        return lines[-1].split("gpu: device", 1)[1].strip() if lines else "?"

    def t_gpu_kinds(self):
        """The kinds of the shared spec list: round trips, kernels, Invalid answers, a sampler."""
        self.d.logcat("-c")
        self.d.launch(cold=True)
        pid = self.d.pid()
        self.d.tap("kinds")
        line = self.gpu_log(lambda l: l.startswith(self.GPU_KINDS), "kinds")
        self.d.no_crash(pid)
        return f"{line[:40]}...; device {self.gpu_device()}"

    def t_gpu_textures(self):
        """Textures: dimensions, levels, generated mips, Invalid and Unsupported answers, kinds 132, 134, 135 and 139 to 149."""
        self.d.launch(cold=True)
        pid = self.d.pid()
        self.d.tap("textures")
        self.gpu_log(lambda l: l == self.GPU_TEXTURES, "textures")
        self.d.no_crash(pid)
        return "the line of gpu_textures.scm"

    def t_gpu_owners(self):
        """A `Task` buffer goes with its task; a cancel of a task that waits for the GPU; the device works after it."""
        self.d.launch(cold=True)
        pid = self.d.pid()
        self.d.tap("hold")
        self.gpu_log(lambda l: l == "holding", "hold")
        self.d.tap("stop")
        self.d.tap("probe")
        self.gpu_log(lambda l: l == "holding | the task buffer is freed", "probe")
        root = self.d.ui()
        self.d.tap("long", root=root, settle=0.2)
        self.d.tap("stop-long", root=root)
        self.d.tap("after")
        line = self.gpu_log(lambda l: l == "holding | the task buffer is freed | long started | long canceled | after the cancel: 10,12", "after the cancel")
        self.d.no_crash(pid)
        return line

    def gpu_frame(self):
        """Tap `surface`; the line and the colors of the surface's picture (left top, right bottom) on the screen."""
        frames = lambda l: l.count("framed")
        before = frames(self.gpu_log(lambda l: True, "before surface"))
        self.d.tap("surface")
        line = self.gpu_log(lambda l: frames(l) > before and re.fullmatch(r"one surface; target invalid; \d+x\d+; framed", l.split(" | ")[-1]) is not None, "surface").split(" | ")[-1]
        time.sleep(0.5)
        a, b = self.gpu_pixels()
        self.gradient(a, b)
        return line, a, b

    def gpu_pixels(self):
        """The colors of the surface on the screen: 4 pixels from its left top and its right bottom."""
        view = [n for n in self.d.ui().iter("node") if n.get("class") == "android.view.SurfaceView"]
        if len(view) != 1:
            raise Fail(f"{len(view)} SurfaceView nodes, not 1")
        x1, y1, x2, y2 = self.d.box(view[0])
        raw = self.d.adb_bytes("exec-out", "screencap")
        w, h = struct.unpack_from("<2I", raw)
        start = len(raw) - w * h * 4
        at = lambda x, y: tuple(raw[start + (y * w + x) * 4 :][:3])
        return at(x1 + 4, y1 + 4), at(x2 - 5, y2 - 5)

    def gradient(self, a, b, where="the surface shows"):
        # The kernel: red by x, green by y, blue 0.5.
        if not (a[0] < 40 and a[1] < 40 and b[0] > 200 and b[1] > 200 and all(100 < p[2] < 160 for p in (a, b))):
            raise Fail(f"{where} {a} at its top left and {b} at its bottom right, not the gradient")

    def t_gpu_surface(self):
        """`surface!` of the element: one surface, its size in pixels; a kernel writes it and `frame!` shows it."""
        self.d.launch(cold=True)
        pid = self.d.pid()
        line, a, b = self.gpu_frame()
        self.d.no_crash(pid)
        return f"{line}; pixels {a} to {b}"

    def t_gpu_return(self):
        """Home lets the window go (the engine first), the return gives a new one: the next frame shows again."""
        self.d.launch(cold=True)
        pid = self.d.pid()
        self.gpu_frame()
        self.d.key("3")
        time.sleep(2)
        self.d.launch()
        line, a, b = self.gpu_frame()
        if self.d.pid() != pid:
            raise Fail("the process ended")
        self.d.no_crash(pid)
        return f"after Home: {line}; pixels {a} to {b}"

    def t_gpu_kept(self):
        """Home takes the window: the next one shows the last picture, and the app draws no new one."""
        self.d.launch(cold=True)
        pid = self.d.pid()
        self.gpu_frame()
        for _ in range(3):
            self.d.key("KEYCODE_HOME")
            time.sleep(2)
            self.d.launch()
            time.sleep(1)
            self.gradient(*self.gpu_pixels(), "after Home the surface shows")
        self.d.no_crash(pid)
        return "the picture is there after 3 times Home, with no new frame"

    def t_gpu_turn(self):
        """A turn of the screen makes a new Activity with a new window: the picture stays, and the app draws no new one."""
        self.d.launch(cold=True)
        pid = self.d.pid()
        self.gpu_frame()
        try:
            for to in (1, 0, 3, 0):
                self.rotate(to)
                time.sleep(1.5)
                a, b = self.gpu_pixels()
                # The other side is wider: the old picture is at the left of it.
                self.gradient(a, b if to == 0 else (255, 255, 128), f"at rotation {to} the surface shows")
        finally:
            self.restore_rotation()
        if self.d.pid() != pid:
            raise Fail("the process ended")
        self.d.no_crash(pid)
        return "the picture is there after 4 turns, with no new frame"

    # ------------------------------------------------------------ run

    def run(self):
        installed = None
        want = set(self.items)
        for _ in NEEDS:
            want |= {NEEDS[i] for i in want if i in NEEDS}
        # The items take the screen to be upright (bounds, swipes): lock portrait for the run, then put the settings back.
        held = [(k, self.d.sh(f"settings get system {k}").strip()) for k in ("user_rotation", "accelerometer_rotation")]
        try:
            self.d.sh("settings put system accelerometer_rotation 0; settings put system user_rotation 0")
            for item, app in ITEMS:
                if want and item not in want:
                    continue
                net = app in ("net", "k3")
                t0 = time.time()
                try:
                    if installed != app:
                        self.install(app)
                        installed = app
                    if net:
                        self.net_up()
                    note = getattr(self, "t_" + item.replace("-", "_"))()
                    self.results.append((item, "PASS", note))
                except (Fail, subprocess.TimeoutExpired, OSError) as e:
                    self.results.append((item, "FAIL", str(e)))
                finally:
                    if net:
                        self.server.close()
                self.results[-1] = self.results[-1][:2] + (f"{self.results[-1][2]}; {time.time() - t0:.0f} s",)
                print(f"[android-device] {self.mode} {item}: {self.results[-1][1]} ({self.results[-1][2]})", flush=True)
        finally:
            self.server.close()
            if self.player is not None:
                self.player.end()
            if self.router is not None:
                self.router.end()
            try:
                self.restore_rotation()
            except Fail as e:
                self.results.append(("restore", "FAIL", str(e)))
            for k, v in held:
                self.d.sh(f"settings delete system {k}" if v == "null" else f"settings put system {k} {v}", check=False)
            self.d.adb("uninstall", PKG, check=False)
            self.d.sh(f"rm -f {UI}", check=False)
        fails = [r for r in self.results if r[1] == "FAIL"]
        print(f"[android-device] {self.mode} {self.d.serial}: {len(self.results) - len(fails)} PASS, {len(fails)} FAIL")
        return 1 if fails else 0


for _name in ANIM_ITEMS + MOVE_ITEMS:
    setattr(Run, "t_anim_" + _name, (lambda n: lambda self: self.anim_item(n))(_name))
for _name in NAV_ITEMS:
    setattr(Run, "t_nav_" + _name, (lambda n: lambda self: self.nav_item(n))(_name))
for _name in SHEET_ITEMS:
    setattr(Run, "t_sheet_" + _name, (lambda n: lambda self: self.sheet_item(n))(_name))
for _name in TAB_ITEMS:
    setattr(Run, "t_tab_" + _name, (lambda n: lambda self: self.tab_item(n))(_name))
for _name in IMAGE_ITEMS:
    setattr(Run, "t_image_" + _name, (lambda n: lambda self: self.image_item(n))(_name))
for _name in DIALOG_ITEMS:
    setattr(Run, "t_dialog_" + _name, (lambda n: lambda self: self.dialog_item(n))(_name))
for _name in SOCKET_ITEMS:
    setattr(Run, "t_socket_" + _name, (lambda n: lambda self: self.socket_item(n))(_name))
for _name in PLAY_ITEMS:
    setattr(Run, "t_play_" + _name, (lambda n: lambda self: self.play_item(n))(_name))
for _name in OVERLAY_ITEMS:
    setattr(Run, "t_overlay_" + _name, (lambda n: lambda self: self.overlay_item(n))(_name))
for _name in PROGRESS_ITEMS:
    setattr(Run, "t_progress_" + _name, (lambda n: lambda self: self.progress_item(n))(_name))


def main():
    bad = check_groups()
    if bad:
        print("device.py: the groups are wrong:\n  " + "\n  ".join(bad), file=sys.stderr)
        return 1
    if sys.argv[1:] == ["--check-groups"]:
        print(f"device.py: {len(ITEMS)} items in {len(GROUPS)} groups, each item in one group")
        return 0
    if sys.argv[1:] == ["--list-groups"]:
        for g, items in GROUPS.items():
            print(g, " ".join(items))
        return 0
    if len(sys.argv) < 4 or sys.argv[1] not in ABI:
        print(__doc__, file=sys.stderr)
        return 2
    items = sys.argv[4:]
    if items[:1] == ["--group"]:
        if len(items) != 2 or items[1] not in GROUPS:
            print(f"device.py: --group takes one of {' '.join(GROUPS)}", file=sys.stderr)
            return 2
        items = GROUPS[items[1]]
    names = [i for i, _ in ITEMS]
    for i in items:
        if i not in names:
            print(f"device.py: no item {i} (items: {' '.join(names)})", file=sys.stderr)
            return 2
    # The images items load from this machine at 10.0.2.2, which only an emulator has: the whole list on a phone leaves them out.
    if sys.argv[1] == "phone" and not sys.argv[4:]:
        items = [i for i in items or names if not i.startswith("image-")]
        print("[android-device] images: left out, they need an emulator")
    return Run(sys.argv[1], sys.argv[2], sys.argv[3], items).run()


if __name__ == "__main__":
    sys.exit(main())
