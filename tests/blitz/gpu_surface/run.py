#!/usr/bin/env python3
# `<canvas data-gpu>` in real windows (scripts/blitz.sh gpu-surface; spike S2, design 10.3) and
# the surface kinds 128 to 130 (M1): surface.roc draws a gradient with a kernel, under an Xvfb of
# this script's own, its pixels read from the X server's framebuffer (-fbdir, an XWD file). With
# BOINK_SHARED_GPU=0 the second window has a device of its own: its surface is refused (design
# 6.7) and its canvas stays blank. The frame times with and without the canvas are printed.
#
#   python3 -I tests/blitz/gpu_surface/run.py APP_BIN
#
# Exit 0 pass, 1 fail, 77 skip (no Xvfb, no lavapipe, no libxkbcommon-x11). The session's
# display is never used. Vulkan must present to an Xlib window, which SwiftShader cannot:
# lavapipe, the system's, else the Android emulator's (with the system's xcb libraries
# preloaded: it brings a second libxcb, whose extension ids clash with the first's).
import ctypes, glob, os, re, shutil, struct, subprocess, sys, tempfile, time

EMU = "/opt/android-sdk/emulator/lib64"
app = os.path.abspath(sys.argv[1])
work = tempfile.mkdtemp(prefix="gpu-surface-", dir=os.environ.get("TMPDIR"))


def skip(why):
    print(f"[gpu-surface] skip: {why}")
    sys.exit(77)


def client_env():
    drop = ("WAYLAND_DISPLAY", "DISPLAY", "XAUTHORITY", "DBUS_SESSION_BUS_ADDRESS", "XDG_RUNTIME_DIR", "WGPU_BACKEND", "WGPU_ADAPTER_NAME", "BOINK_SHARED_GPU")
    env = {k: v for k, v in os.environ.items() if k not in drop}
    system = glob.glob("/usr/share/vulkan/icd.d/lvp_icd*.json")
    emu = f"{EMU}/vulkan/lvp_icd.json"
    if system:
        icd = system[0]
    elif os.path.exists(emu):
        icd = emu
        libs = ["xcb", "xcb-present", "xcb-shm", "xcb-sync", "xcb-xfixes", "xcb-randr", "xcb-dri3"]
        env["LD_PRELOAD"] = " ".join(p for n in libs for p in sorted(glob.glob(f"/usr/lib/*-linux-gnu/lib{n}.so.?")))
    else:
        skip("no lavapipe")
    env["VK_ICD_FILENAMES"] = env["VK_DRIVER_FILES"] = icd
    try:
        # winit (xkbcommon-dl) opens libxkbcommon-x11.so.0, else libxkbcommon-x11.so: a system
        # with no -dev package has only the first.
        ctypes.CDLL("libxkbcommon-x11.so.0")
    except OSError:
        # The same, from the Android emulator's Qt, under the second name winit opens.
        d = f"{work}/lib"
        os.mkdir(d)
        for name, src in (("libxkbcommon-x11.so", "libxkbcommon-x11.so.0"), ("libxkbcommon.so.0", "libxkbcommon.so.0"), ("libxcb-xkb.so.1", "libxcb-xkb.so.1")):
            if not os.path.exists(f"{EMU}/qt/lib/{src}"):
                skip("no libxkbcommon-x11")
            os.symlink(f"{EMU}/qt/lib/{src}", f"{d}/{name}")
        env["LD_LIBRARY_PATH"] = d
    print(f"[gpu-surface] Vulkan: {icd}")
    return env


def start_xvfb():
    if not shutil.which("Xvfb"):
        skip("no Xvfb")
    r, w = os.pipe()
    p = subprocess.Popen(["Xvfb", "-displayfd", str(w), "-screen", "0", "800x400x24", "-nolisten", "tcp", "-fbdir", work], pass_fds=[w], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    os.close(w)
    with os.fdopen(r) as f:
        n = f.readline().strip()
    if not n:
        p.terminate()
        skip("Xvfb did not start")
    print(f"[gpu-surface] Xvfb :{n}, pid {p.pid}")
    return p, f":{n}"


def screen():
    """pixel(x, y) -> (r, g, b) of the framebuffer now."""
    b = open(f"{work}/Xvfb_screen0", "rb").read()
    head = struct.unpack(">25I", b[:100])
    size, ncolors, stride, bpp = head[0], head[19], head[12], head[11]
    assert bpp == 32 and head[7] == 0, "want little-endian 32-bit pixels"
    start = size + ncolors * 12

    def pixel(x, y):
        o = start + y * stride + x * 4
        return b[o + 2], b[o + 1], b[o]

    return pixel


RED, GREEN, WHITE = (255, 0, 0), (0, 255, 0), (255, 255, 255)


def page(x0, w, h, canvas=True, blank=False):
    """(where, colour) checks of one window at x0: the bands and the canvas between them (a
    blank canvas: white)."""
    c = [((x0 + w // 2, 20), RED), ((x0 + w - 1, 39), RED)]
    if not canvas:
        return c + [((x0 + w // 2, 60), GREEN), ((x0 + w // 2, 120), WHITE)]
    if blank:
        return c + [((x0 + w // 2, h - 20), GREEN), ((x0 + w // 2, 40 + (h - 80) // 2), WHITE), ((x0 + 1, 41), WHITE)]
    ch = h - 80
    c += [((x0 + w // 2, h - 20), GREEN), ((x0, h - 1), GREEN), ((x0 + w - 1, h - 40), GREEN)]
    for x, y in ((0, 0), (w - 1, 0), (0, ch - 1), (w - 1, ch - 1), (w // 3, ch // 4), (w // 2, ch // 2), (3 * w // 4, 3 * ch // 4)):
        c.append(((x0 + x, 40 + y), (round(255 * x / (w - 1)), round(255 * y / (ch - 1)), 128)))
    return c


def wrong(checks):
    px = screen()
    return [(at, px(*at), want) for at, want in checks if any(abs(a - b) > 2 for a, b in zip(px(*at), want))]


fails = 0


def fail(msg):
    global fails
    fails += 1
    print(f"[gpu-surface] FAIL {msg}")


def run(name, args, stages, ms, shared=True, textures=None, timing=True, says=None):
    """Run the app; each stage (name, checks) must be on the screen, in order, before it ends."""
    log = f"{work}/{name}.log"
    e = dict(env, **({"BOINK_LOG_TIMING": "1"} if timing else {}), **({} if shared else {"BOINK_SHARED_GPU": "0"}))
    bad = []
    with open(log, "w") as out:
        p = subprocess.Popen([app, *args, "--boink-check", "--boink-exit-after", str(ms)], env=e, stdout=out, stderr=out)
        try:
            todo = list(stages)
            end = time.monotonic() + 60
            while todo and p.poll() is None and time.monotonic() < end:
                bad = wrong(todo[0][1])
                if not bad:
                    print(f"[gpu-surface] ok {name}: {todo.pop(0)[0]}")
                else:
                    time.sleep(0.1)
            if todo:
                fail(f"{name}: not on the screen: {todo[0][0]} (at, got, want): {bad[:4]}")
            code = p.wait(timeout=60)
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()
    text = open(log, errors="replace").read()
    windows = 2 if "two" in args else 1
    devices = 1 if shared else windows
    want = f"gpu: {devices} devices, {devices} vello renderers for {windows} windows"
    made = re.findall(r"gpu surface: new (\d+x\d+) texture", text)
    if code != 0 or want not in text or re.search(r"panicked|FATAL|live Roc|cannot|\[host\] check:", text) or (textures is not None and sorted(made) != sorted(textures)) or (says is not None and says not in text):
        fail(f"{name}: exit {code}, textures {made} (want {textures}), want {want!r} and {says!r}:")
        print("\n".join(l for l in text.splitlines() if "[host]" in l or "panicked" in l))
    return text


env = client_env()
xvfb, env["DISPLAY"] = start_xvfb()
try:
    one = page(0, 300, 240)
    both = one + page(400, 300, 240)
    refused = "surface second: unsupported: the canvas \"second\" is in window 1, which has a GPU device of its own (BOINK_SHARED_GPU=0)"
    run("two windows, shared", ["two"], [("HTML above and below the gradient in both", both)], 2000, textures=["300x160"] * 2)
    run("resize, shared", ["two", "grows"], [("300x240", both), ("360x300 after the resize", page(0, 360, 300) + page(400, 360, 300))], 5000, textures=["300x160"] * 2 + ["360x220"] * 2)
    # One device per app (design 6.7): the second window's surface is refused, its HTML is drawn.
    run("two windows, BOINK_SHARED_GPU=0", ["two"], [("the gradient in the first, a blank canvas in the second", one + page(400, 300, 240, blank=True))], 2000, shared=False, textures=["300x160"], says=refused)
    run("resize, BOINK_SHARED_GPU=0", ["two", "grows"], [("300x240", one), ("360x300 after the resize", page(0, 360, 300) + page(400, 360, 300, blank=True))], 5000, shared=False, textures=["300x160", "360x220"], says=refused)
    run("attribute op", ["dyn"], [("gradient", one)], 2000, textures=["300x160"])
    run("canvas leaves and comes back", ["drops"], [("gradient", one), ("canvas gone", page(0, 300, 240, canvas=False)), ("a new one", one)], 7000, textures=["300x160"] * 2)
    # Over the 300x160 canvas from y 40: a panel of 60x40 with half of the picture, and a box 8 px from the corner.
    dark = [((30, 60), (13, 16, 64)), ((58, 78), (25, 31, 64))]
    box = [((x, y), (0, 0, 0)) for x, y in ((233, 153), (290, 190))] + [((x, y), (round(255 * x / 299), round(255 * (y - 40) / 159), 128)) for x, y in ((61, 60), (30, 82), (230, 170), (294, 170), (260, 194))]
    run("controls over the canvas", ["hud"], [("a translucent panel and a box", dark + box)], 2000, textures=["300x160"])
    # The frame time: the same page with a small animation, so every frame is drawn.
    for name, args in (("300x240 with the canvas", ["spins"]), ("300x240 without the canvas", ["spins", "plain"]), ("800x400 with the canvas", ["spins", "big"]), ("800x400 without the canvas", ["spins", "big", "plain"])):
        text = run(f"frame time {name}", args, [], 4000)
        m = re.search(r"frame time: .*", text)
        if m:
            print(f"[gpu-surface] {name}: {m.group(0)}")
        else:
            fail(f"frame time {name}: no line")
finally:
    xvfb.terminate()
    xvfb.wait()
    shutil.rmtree(work, ignore_errors=True)
print(f"[gpu-surface] {'ok' if fails == 0 else f'{fails} failed'}")
sys.exit(1 if fails else 0)
