# Mutants of the devices, media and text code of the macOS engine: each edit must fail the unit tests of its
# file or change the transcript of tests/macos/devices. Run by hand, about 1 minute for each app mutant:
#   zig build macos-linux-test -Dmacos-only=devices
#   python3 -I tests/macos/devices_mutants.py ZIG APP.a libboink_media.so [PART_OF_A_NAME]
# APP.a: `boink build --target=x64glibc --opt=speed` of the app. The library has libboink_audio.so beside it. Exits 1 when a mutant survives, does not
# apply or does not compile. A run of an app that does not end in 60 s counts as killed, and its line says so.
import difflib, os, re, shutil, subprocess, sys, tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import mutant

ENGINE = "platforms/macos/engine/"
UNIT = [
    ("a number that is not finite counts", "controls.zig", "if (!std.math.isFinite(v)) return;", "if (!std.math.isFinite(v) and false) return;"),
    ("any number is a key action", "controls.zig", "if (v == i) return x;", "if (v >= i) return x;"),
    ("a button that is not there", "controls.zig", "if (e.id >= std.enums.values(input.Button).len) return;", "if (e.id > std.enums.values(input.Button).len) return;"),
    ("a press off the surface is on it", "controls.zig", "e.x != 0, e.y != 0, e.time_ns", "e.x != 0, true, e.time_ns"),
    ("the lock keeps the last place", "controls.zig", "d.pointerLeave();\n        },\n        .focus", "},\n        .focus"),
    ("a unit of 0", "controls.zig", "if (e.x > 0) {", "if (e.x >= 0) {"),
    ("a label with no text", "controls.zig", "if (tab + 1 == line.len) continue;", ""),
    ("the Return key is the one of the numbers", "controls.zig", '0x24, "Enter"', '0x24, "NumpadEnter"'),
    ("the box has no spread", "text.zig", "g.w = ink.x1 - ink.x0 + 1 + 2 * r.spread;", "g.w = ink.x1 - ink.x0 + 1 + r.spread;"),
    ("the box is one row low", "text.zig", "g.top = @as(i32, @intCast(pen[1]))", "g.top = 1 + @as(i32, @intCast(pen[1]))"),
    ("the colours keep their alpha", "text.zig", "out.* = straight(v, from[3]);", "out.* = v;"),
    ("a failed line is a space", "text.zig", "canvas.items.ptr, width, height) == 0) return error.Host;", "canvas.items.ptr, width, height) == 9) return error.Host;"),
    ("a box leaks", "text.zig", "errdefer gpa.free(box);", ""),
    ("a pair that fails keeps its number", "text.zig", "advance = 0;\n        var word", "{}\n        var word"),
    ("the last pair is lost", "text.zig", "orelse pairs.len;", "orelse break;"),
    ("a pair takes the next left", "text.zig", "        at = end + 1;", "        at = between + 1;"),
    ("a byte 1 in a text is a pair", "text.zig", "std.mem.replaceScalar(u8, line, 1, ' ');", ""),
    ("a weight of 0", "text.zig", "number(words.next(), 1, 1000)", "number(words.next(), 0, 1000)"),
]
APP = [
    ("the parts are dropped", "parts.zig", "    given = copy;\n", "    copy.flags = 0;\n"),
    ("no gamepad fact", "tasks.zig", '.{ p.flags & parts.flag_pads != 0, "pads" }', '.{ false, "pads" }'),
    ("the labels do not count", "root.zig", "if (frames_on) frames.labelsChanged();", ""),
    ("the audio session is not told", "tasks.zig", "if (kind == 153) if (parts.given.audio_open) |f| f();", ""),
    ("the font bytes are the whole request", "tasks.zig", "if (num == 1) {\n        var words", "if (num == 2) {\n        var words"),
    ("the sheet has no file", "tasks.zig", "return answerBytes(200, file.num, \"\", w.sheet.sheet);", "return answerBytes(200, 0, \"\", w.sheet.sheet);"),
    ("the sound state is not read", "frame_loop.zig", "if (media.running()) |x| x.table.audio_state(x.svc, turn.now_ns, host_frame.audioWords(&block));", ""),
    ("the rumble of the phone goes to a gamepad", "frame_loop.zig", "if (pad == host_frame.input.phone_pad) return f(pad, 0, low, high, ms);", "if (pad == host_frame.input.phone_pad) return;"),
    ("no focus moves", "frame_loop.zig", "if (parts.given.focus) |f| f(@backingInt(action));", "if (parts.given.rumble == null) if (parts.given.focus) |f| f(@backingInt(action));"),
    ("the posts to the devices are dropped", "frame_loop.zig", "device_port => host_frame.input.devicePost(data, Motors{}),", "device_port => {},"),
    ("the saves are in the assets", "media.zig", ".saves = p.saves,\n        .saves_len = p.saves_len,", ".saves = null,\n        .saves_len = 0,"),
    ("the media library has no assets", "media.zig", ".assets = p.assets,\n        .assets_len = p.assets_len,", ".assets = null,\n        .assets_len = 0,"),
]


def edit(path, old, new):
    text = open(path).read()
    if text.count(old) != 1 or old == new:
        sys.exit(f"devices mutants: `{old}` is {text.count(old)} times in {path}, or its edit changes nothing")
    open(path, "w").write(text.replace(old, new))


def modules(engine):
    """The modules of the Linux test host, with ENGINE for its files."""
    t = ["-target", "x86_64-linux-gnu", "-mcpu", "baseline", "-Odebug"]
    names = ["boink_engine", "sched", "store", "anim_spec", "jobs", "gpu_api", "gpu_commands", "times_api", "host_frame", "media_api", "text_sheet", "host_tape"]
    paths = {
        "boink_engine": "hostlib/engine/root.zig", "sched": "platforms/dvui/host/sched.zig", "store": "hostlib/store.zig",
        "anim_spec": "hostlib/anim/spec.zig", "jobs": "hostlib/jobs/jobs.zig", "gpu_api": "hostlib/gpu/api.zig",
        "gpu_commands": "hostlib/gpu/commands.zig", "times_api": "hostlib/gpu/times_api.zig",
        "host_frame": "hostlib/frame/root.zig", "media_api": "hostlib/media/api.zig",
        "text_sheet": "platforms/dvui/host/text_sheet.zig",
        "host_tape": "hostlib/tape/tape.zig",
    }
    out = t + [x for n in names for x in ("--dep", n)] + [f"-Mroot={engine}linux_host.zig"]
    for n in names:
        out += t + (["--dep", "sched"] if n == "jobs" else []) + [f"-M{n}={paths[n]}"]
    return out


def main():
    zig, app, media = (os.path.abspath(x) for x in sys.argv[1:4])
    want = sys.argv[4] if len(sys.argv) > 4 else ""
    bad = 0
    with tempfile.TemporaryDirectory(dir=os.environ.get("TMPDIR")) as tmp:
        engine = os.path.join(tmp, "engine/")

        def fresh():
            shutil.rmtree(engine, ignore_errors=True)
            shutil.copytree(ENGINE, engine)

        def unit(file):
            root = ["--dep", "host_frame", f"-Mroot={engine}{file}", "-Mhost_frame=hostlib/frame/root.zig"]
            if file == "text.zig":
                root = ["--dep", "text_sheet", f"-Mroot={engine}{file}", "-Mtext_sheet=platforms/dvui/host/text_sheet.zig"]
            return subprocess.run([zig, "test", *root, "-lc", "--cache-dir", tmp + "/cache"], capture_output=True, text=True)

        def run_app():
            lib, exe = tmp + "/libhost.a", tmp + "/app"
            r = subprocess.run([zig, "build-lib", "--name", "host", "-static", f"-femit-bin={lib}", *modules(engine), "-lc", "--cache-dir", tmp + "/cache"], capture_output=True, text=True)
            if r.returncode != 0:
                return None, r.stderr
            r = subprocess.run([zig, "cc", "-o", exe, lib, app], capture_output=True, text=True)
            if r.returncode != 0:
                return None, r.stderr
            with tempfile.TemporaryDirectory(dir=tmp) as saves:
                env = dict(os.environ, BOINK_MEDIA_LIB=media, ROC_ASSETS=os.path.abspath("tests/macos/devices/assets"), BOINK_SAVES_DIR=saves)
                # The transcript is the standard output only.
                try:
                    code, out = mutant.run(["bash", "-c", 'exec "$0" tests/macos/devices.steps 2>/dev/null', exe], 60, env=env)
                except mutant.OutOfMemory:
                    code, out = None, ""
                return "no end" if code is None else out, ""

        def verdict(name, killed, why=""):
            nonlocal bad
            bad += not killed
            print(f"{'killed  ' if killed else 'SURVIVED'} {name} {why}", flush=True)

        fresh()
        for f in ("controls.zig", "text.zig"):
            if (r := unit(f)).returncode != 0:
                sys.exit(f"devices mutants: {f} fails with no edit\n{r.stderr[-3000:]}")
        for name, file, old, new in UNIT:
            if want in name:
                fresh()
                edit(engine + file, old, new)
                r = unit(file)
                compiled = re.search(r"^\d+/\d+ ", r.stderr, re.M) is not None
                verdict(name, r.returncode != 0 and compiled, "" if r.returncode == 0 or compiled else "does not compile: " + r.stderr[:600])
        golden = open("tests/macos/devices.out").read()
        fresh()
        out, err = run_app()
        if out != golden:
            differ = "\n".join(difflib.unified_diff(golden.splitlines(), (out or "").splitlines(), lineterm=""))
            sys.exit(f"devices mutants: the app fails with no edit\n{err[-3000:]}\n{differ[:3000]}")
        for name, file, old, new in APP:
            if want in name:
                fresh()
                edit(engine + file, old, new)
                out, err = run_app()
                verdict(name, out not in (None, golden), "no end in 60 s or in 6 GB" if out == "no end" else "" if out is not None else "does not compile: " + err[:600])
    sys.exit(1 if bad else 0)


main()
