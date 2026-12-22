#!/usr/bin/env python3
"""Remote images of an Android app on an emulator (`<image src>`, docs/GUIDE.md "Images on a phone").

  images.py SERIAL APK [ITEM...]   (device.py runs the same items as the group images)

APK is the debug APK of tests/android/images (scripts/android-device.sh builds it as images.apk). ITEM: one of ITEMS
(default: all). Each item prints PASS or FAIL; the exit code is 1 when one failed. Emulator only: the app loads from this
machine at 10.0.2.2, port PORT, where this script serves the files and counts the requests. The colors are read from a
screenshot inside the bounds of the accessibility node of each image (its aria-label).

To add an item: a method `t_NAME` of Run and its name in ITEMS and in tests/android/device.py (IMAGE_ITEMS).
"""
import http.server
import os
import struct
import sys
import threading
import time
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))


def load(name, path):
    import importlib.util
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, path))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


device = sys.modules.get("device") or load("device", "device.py")
Fail = device.Fail
PKG = device.PKG
ITEMS = ["placeholder", "show", "size", "failure", "change", "cache"]
PORT = 8766
RED, GREEN, BLUE = (220, 30, 30), (30, 160, 60), (30, 60, 200)
SLOW_SECONDS = 15


def png(w, h, rgb):
    """A PNG of one color."""
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = (b"\0" + bytes(rgb) * w) * h
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


FILES = {
    "/red.png": png(100, 100, RED),
    "/slow.png": png(100, 100, RED),
    "/green.png": png(100, 100, GREEN),
    "/big.png": png(3000, 2000, BLUE),
    "/small.png": png(50, 30, GREEN),
}


class Server:
    """The files on 127.0.0.1:PORT, which the emulator reaches as 10.0.2.2. `hits` is the paths asked for, without `queries`."""

    def __init__(self):
        hits = self.hits = []
        queries = self.queries = []

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                path, _, query = self.path.partition("?")
                hits.append(path)
                if query:
                    queries.append(query)
                if path == "/slow.png":
                    time.sleep(SLOW_SECONDS)
                body = FILES.get(path)
                self.send_response(200 if body is not None else 404)
                body = body if body is not None else b"no such file\n"
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args):
                pass

        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
        self.server.daemon_threads = True
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def count(self, path):
        return self.hits.count(path)

    def stop(self):
        self.server.shutdown()
        self.server.server_close()


class Run:
    def __init__(self, d, _run=None):
        self.d = d
        self.server = None
        self.started = False
        self.density = 1.0

    def item(self, name):
        return getattr(self, "t_" + name)()

    def end(self):
        if self.server:
            self.server.stop()
            self.server = None

    # ------------------------------------------------------------ helpers

    def ensure(self):
        """The app with an empty cache, once for the run."""
        if self.started:
            return
        if not self.d.serial.startswith("emulator-"):
            raise Fail("the images items need an emulator (10.0.2.2)")
        dpi = [l for l in self.d.sh("wm density").splitlines() if ":" in l][-1]
        self.density = int(dpi.split(":")[1]) / 160
        self.server = Server()
        self.d.sh(f"pm clear {PKG}")
        self.d.adb("logcat", "-b", "all", "-c")
        self.d.launch(cold=True)
        self.started = True

    def shot(self):
        """The screen: (width, height, RGBA bytes)."""
        raw = self.d.adb_bytes("exec-out", "screencap")
        w, h = struct.unpack_from("<II", raw)
        return w, h, raw[len(raw) - 4 * w * h:]

    def bounds(self, label, timeout=10):
        end = time.time() + timeout
        while True:
            for n in self.d.ui().iter("node"):
                if n.get("content-desc") == label:
                    return self.d.box(n)
            if time.time() > end:
                raise Fail(f"no node with the name {label!r}")
            time.sleep(0.5)

    def pixel(self, shot, x, y):
        w, _, data = shot
        at = 4 * (y * w + x)
        return tuple(data[at:at + 3])

    def color(self, label, shot):
        """The color in the middle of the image `label`."""
        x1, y1, x2, y2 = self.bounds(label)
        return self.pixel(shot, (x1 + x2) // 2, (y1 + y2) // 2)

    def mark(self, label, shot):
        """The width of the drawn part of `label` (the pixels that differ from its corner) as a part of its width."""
        x1, y1, x2, y2 = self.bounds(label)
        back = self.pixel(shot, x1 + 1, y1 + 1)
        xs = [x for x in range(x1, x2, 2) for y in range(y1, y2, 2) if sum(abs(a - b) for a, b in zip(self.pixel(shot, x, y), back)) > 60]
        return (max(xs) - min(xs)) / (x2 - x1) if xs else 0.0

    def wait_color(self, label, want, timeout=30):
        end = time.time() + timeout
        while True:
            got = self.color(label, self.shot())
            if all(abs(a - b) <= 12 for a, b in zip(got, want)):
                return got
            if time.time() > end:
                raise Fail(f"{label}: the color is {got}, not {want}; requests {self.server.hits}")
            time.sleep(0.5)

    def log_of(self, name):
        """The log lines of the host for the file `name`; no line of it shows a token."""
        log = self.d.logcat("-s", "Boink:I")
        if "secret" in log or "#part" in log:
            raise Fail("the log shows a query or a fragment: " + " | ".join(l for l in log.splitlines() if "secret" in l or "#part" in l))
        if "token=secret" not in self.server.queries:
            raise Fail(f"the server did not get the token: {self.server.queries}")
        lines = [l for l in log.splitlines() if f"/{name}: " in l]
        if not lines:
            raise Fail(f"no log line for {name}")
        return lines

    def size_dp(self, label):
        x1, y1, x2, y2 = self.bounds(label)
        return round((x2 - x1) / self.density), round((y2 - y1) / self.density)

    # ------------------------------------------------------------ items

    def t_placeholder(self):
        """While an image loads its placeholder shows."""
        self.ensure()
        self.wait_color("remote", RED)
        shot = self.shot()
        width = self.mark("slow", shot)
        if self.color("slow", shot) == RED or width < 0.5:
            raise Fail(f"no placeholder: color {self.color('slow', shot)}, drawn width {width:.2f}")
        self.wait_color("slow", RED)
        return f"the star over {width:.0%} of the box, then the image"

    def t_show(self):
        """The images show, and two of one URL are one request."""
        self.ensure()
        for label, want in (("remote", RED), ("again", RED), ("swap", RED), ("big", BLUE), ("natural", GREEN)):
            self.wait_color(label, want)
        if self.server.count("/red.png") != 1:
            raise Fail(f"/red.png was asked for {self.server.count('/red.png')} times: {self.server.hits}")
        return "five images; one request for three uses of one URL"

    def t_size(self):
        """The size attributes and the natural size; a large image is decoded small."""
        self.ensure()
        self.wait_color("big", BLUE)
        got = {label: self.size_dp(label) for label in ("remote", "big", "natural")}
        for label, want in (("remote", (80, 80)), ("big", (120, 80)), ("natural", (50, 30))):
            if any(abs(a - b) > 1 for a, b in zip(got[label], want)):
                raise Fail(f"{label} is {got[label]} dp, not {want}")
        lines = self.log_of("big.png")
        decoded = int(lines[-1].split("/big.png: ")[1].split("x")[0])
        if not 120 * self.density <= decoded < 3000 / 4:
            raise Fail(f"big.png was decoded {decoded} px wide for a box of {120 * self.density:.0f} px")
        return f"80x80, 120x80 and 50x30 dp; big.png decoded {decoded} px wide of 3000"

    def t_failure(self):
        """A URL that the server does not have shows the broken-image mark, not the placeholder."""
        self.ensure()
        self.wait_color("remote", RED)
        time.sleep(1)
        width = self.mark("missing", self.shot())
        if not 0 < width < 0.45:
            raise Fail(f"the failure look: drawn width {width:.2f} of the box (the placeholder is over 0.5); requests {self.server.hits}")
        if self.server.count("/missing.png") != 1:
            raise Fail(f"/missing.png: {self.server.hits}")
        self.log_of("missing.png")
        return f"a small mark ({width:.0%} of the box), one request"

    def t_change(self):
        """A new `src` loads the new image."""
        self.ensure()
        self.wait_color("swap", RED)
        self.d.tap("swap")
        self.wait_color("swap", GREEN)
        self.d.tap("swap")
        self.wait_color("swap", RED)
        if self.server.count("/red.png") != 1 or self.server.count("/green.png") != 1:
            raise Fail(f"requests: {self.server.hits}")
        return "red, green, red; one request each"

    def t_cache(self):
        """A new process draws the images from the disk; only the one that failed is asked for again."""
        self.ensure()
        self.wait_color("remote", RED)
        self.wait_color("slow", RED)
        self.wait_color("big", BLUE)
        self.d.sh(f"am force-stop {PKG}")
        before = list(self.server.hits)
        self.d.launch(cold=True)
        for label, want in (("remote", RED), ("slow", RED), ("big", BLUE), ("natural", GREEN)):
            self.wait_color(label, want, timeout=10)
        time.sleep(1)
        new = self.server.hits[len(before):]
        if new != ["/missing.png"]:
            raise Fail(f"after the start: the requests {new}, want only /missing.png")
        return "four images from the disk; only /missing.png again"


def main():
    if len(sys.argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    serial, apk = sys.argv[1], sys.argv[2]
    items = sys.argv[3:] or ITEMS
    d = device.Device(serial)
    run = Run(d)
    d.adb("install", "-r", "-t", apk, timeout=300)
    failed = 0
    try:
        for name in items:
            t0 = time.time()
            try:
                note = run.item(name)
                print(f"[android-images] {name}: PASS ({note}; {time.time() - t0:.0f} s)", flush=True)
            except (Fail, OSError) as e:
                failed += 1
                print(f"[android-images] {name}: FAIL ({e})", flush=True)
    finally:
        run.end()
        d.adb("uninstall", PKG, check=False)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
