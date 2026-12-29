# The marks of core: `boink build` puts an add-on in a web site only when the wasm of the app holds
# the text of its module (zig/boink/src/site.zig). The compiler can remove such a text, and then the
# app ships without the add-on and with no message. So one small app for each public read of
# `Controls` and for each module is built for release, and its wasm must hold exactly its marks.
#
#   python3 -I tests/unit/core_marks.py [ROC] [NAME...]
#
# Run from the repo root after `zig build host boink`. Work dir: .tmp/core-marks/. Exits 1 when a
# build fails or a mark is wrong.
import os, shutil, subprocess, sys

roc = sys.argv[1] if len(sys.argv) > 1 else "tools/roc/roc"
only = sys.argv[2:]
WORK = os.path.join(".tmp", "core-marks")
CONTROLS = "boink:core.Controls"
DEVICES = "boink:core.Controls+devices"
FACTS = "boink:core.Facts"
ASSET = "boink:core.Asset.open!.media"
AUDIO = "boink:core.Audio.open!.media"
TEXT = "boink:core.TextRaster.media"
SAVES = "boink:core.Saves.libmedia"
RENDER = "boink:core.Render"
GPU = "boink:core.GpuDevice.open!"
TAPE = "boink:core.Tape.take!"
MARKS = [CONTROLS, DEVICES, FACTS, ASSET, AUDIO, TEXT, SAVES, RENDER, GPU, TAPE]

HEAD = """app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Asset
import core.Audio
import core.Controls
import core.Ctx
import core.Facts
import core.Frame
import core.GpuDevice
import core.Io
import core.Lens
import core.Render
import core.Saves
import core.Tape
import core.TextRaster
import core.View
import html.Html exposing [el, text_of]

Model : { n : U64 }

view : View(Model)
view = el("div", [], [text_of(|m| m.n.to_str())])
"""

# A game whose step reads one fact of the frame `i`.
GAME = HEAD + """
main = App.{ init!, view, game: Frame.loop({ surface: "", at: "n", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.n, |m, f| { ..m, n: f(m.n) }), step, |_| Frame.idle) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 0 }

step : U64, Frame.Input -> U64
step = |n, i| n + (if (READ) 1 else 0)
"""

# An app whose task makes one call and writes whether it worked.
TASK = HEAD + """
main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.run!(task!)
	{ n: 0 }
}

task! : Io(Model) => Try({}, [Canceled])
task! = |io| {
	n = if (CALL) 1 else 0
	io.write!(|m| { ..m, n })
	Ok({})
}
"""

KEYS = {CONTROLS}
# The text of `devices` starts with that of `controls`.
MORE = {CONTROLS, DEVICES}
SLICE = "{ file: { id: 1, len: 1 }, at: 0, len: 1, size: 1, codec: Raw }"
cases = [
    ("no_fact", GAME, "i.surface.width > 3", set()),
    # The state of the mixer needs no add-on: without `Audio.open!` it is `Off`.
    ("audio_state", GAME, "i.audio.status == Running", set()),
    ("key_down", GAME, "i.controls.key_down(KeyA)", KEYS),
    ("key_pressed", GAME, "i.controls.key_pressed(KeyA)", KEYS),
    ("pointer", GAME, "i.controls.pointer().x > 1", KEYS),
    ("mouse_delta", GAME, "i.controls.mouse_delta().dy > 1", KEYS),
    ("button_down", GAME, "i.controls.button_down(Primary)", KEYS),
    ("button_pressed", GAME, "i.controls.button_pressed(Primary)", KEYS),
    ("pointer_locked", GAME, "i.controls.pointer_locked()", KEYS),
    ("focused", GAME, "i.controls.focused()", KEYS),
    ("word", GAME, "i.controls.word(3) == 1", KEYS),
    ("key_released", GAME, "i.controls.key_released(KeyA)", MORE),
    ("button_released", GAME, "i.controls.button_released(Primary)", MORE),
    ("wheel", GAME, "i.controls.wheel().dy > 1", MORE),
    ("wheel_zoom", GAME, "i.controls.wheel().zoom > 1", MORE),
    ("pad_connected", GAME, "i.controls.pad(0).connected", MORE),
    ("pad_family", GAME, "i.controls.pad(1).family == Nintendo", MORE),
    ("pad_generation", GAME, "i.controls.pad(2).generation == 4", MORE),
    ("pad_rumble", GAME, "i.controls.pad(3).rumble", MORE),
    ("fold_touches", GAME, "i.controls.fold_touches(0, |k, _| k + 1) > 0", MORE),
    ("fold_touches_x", GAME, "i.controls.fold_touches(0.F32, |k, t| k + t.x) > 0", MORE),
    ("more_word", GAME, "i.controls.more_word(44) == 1", MORE),
    ("labels", TASK, 'Controls.labels!(io) != ""', MORE),
    ("facts", TASK, "Facts.read!(io).can(TouchFirst)", {FACTS}),
    ("asset_open", TASK, 'Asset.open!(io, "a").is_ok()', {ASSET}),
    ("asset_of_bytes", TASK, "Asset.of_bytes!(io, [1]).is_ok()", {ASSET}),
    ("audio_open", TASK, "Audio.open!(io, []).is_ok()", {AUDIO}),
    ("text_raster", TASK, 'TextRaster.raster!(io, { family: "a", weight: 400, px: 9, spread: 1, ink: Field, texts: ["a"], pairs: [] }).is_ok()', {TEXT}),
    ("text_font", TASK, 'TextRaster.font!(io, "a", ' + SLICE + ").is_ok()", {TEXT}),
    ("saves_read", TASK, 'Saves.read!(io, "a").is_ok()', {SAVES}),
    ("saves_write", TASK, 'Saves.write!(io, "a", [1]).is_ok()', {SAVES}),
    ("saves_remove", TASK, 'Saves.remove!(io, "a").is_ok()', {SAVES}),
    ("saves_list", TASK, "Saves.list!(io).is_ok()", {SAVES}),
    ("tape_take", TASK, "Tape.take!(io).is_ok()", {TAPE}),
    ("tape_crashed", TASK, "Tape.take_crashed!(io).is_ok()", {TAPE}),
    ("render", TASK, "(match GpuDevice.open!(io) { Ok(d) => Render.on(d).pipelines!([" + '{ contract: 1, source: "", vertex: "v", fragment: "", buffers: [], groups: [], topology: Triangles, cull: None, depth: NoDepth, color_targets: [] }' + "]).is_ok(), Err(_) => False })", {GPU, RENDER}),
]

os.makedirs(WORK, exist_ok=True)
bad = ran = 0
for name, form, expression, wanted in cases:
    if only and name not in only:
        continue
    ran += 1
    app = os.path.join(WORK, name + ".roc")
    wasm = os.path.join(WORK, name + ".wasm")
    with open(app, "w") as f:
        f.write(form.replace("READ", expression).replace("CALL", expression))
    r = subprocess.run(["scripts/roc-build-app.sh", roc, "size", app, wasm, "release"], capture_output=True, text=True, timeout=300)
    if r.returncode != 0:
        print(f"FAIL {name}: the build failed\n{(r.stdout + r.stderr)[-3000:]}", flush=True)
        bad += 1
        continue
    data = open(wasm, "rb").read()
    found = {m for m in MARKS if m.encode() in data}
    if found == wanted:
        print(f"ok   {name}: {len(data)} B", flush=True)
    else:
        print(f"FAIL {name}: missing {sorted(wanted - found)}, not expected {sorted(found - wanted)}", flush=True)
        bad += 1
if ran == 0:
    sys.exit(f"core_marks: no case has one of the names {only}")
if bad == 0:
    shutil.rmtree(WORK)
print(f"core marks: {ran - bad} of {ran} right")
sys.exit(1 if bad else 0)
