app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Asset
import core.Ctx
import core.Encoder
import core.Frame
import core.GpuDevice
import core.Io
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# A frame loop that writes 64 KiB to the GPU in each frame, while a task loads 64 MiB of assets
# (tests/e2e/asset_play_web.mjs, which makes the files):
#   #raw       16 parts of 4 MiB of raw.pack into a buffer
#   #deflate   the same parts, compressed, from deflate.pack. sizes.txt has their stored sizes
#   #pictures  4 pictures of 2048 by 2048 pixels into the layers of a texture, with mip levels
#   #missing   a file that is not there
Game : { target : [NoTarget, Into(GpuDevice.Buffer)], list : List(U8) }

Model : { game : Game, log : Str }

main = App.{ init!, view, game }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { game: { target: NoTarget, list: [] }, log: "" }

game : Frame.Loop(Model)
game = Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out)

step : Game, Frame.Input -> Game
step = |g, _|
	match g.target {
		NoTarget => g
		Into(b) => { ..g, list: Encoder.new({}).write_buffer(b, 0, List.repeat(1.U8, 65536)).bytes() }
	}

out : Game -> Frame.Out
out = |g| { commands: g.list, changed: 0, run: Continue, on_arrival: Bool.False }

part : U64
part = 4194304

gpu_error : GpuDevice.Error -> Asset.Error
gpu_error = |e| Lost(GpuDevice.message(e))

# The device, once the frame loop writes to it.
playing! : Io(Model) => Try(GpuDevice(Model), Asset.Error)
playing! = |io| {
	device = GpuDevice.open!(io).map_err(gpu_error)?
	b = device.buffer!({ size: 65536, usage: [CopyDst], owner: App }).map_err(gpu_error)?
	io.write!(|m| { ..m, game: { ..m.game, target: Into(b) } })
	Ok(device)
}

raw! : Io(Model) => Try(Str, Asset.Error)
raw! = |io| {
	device = playing!(io)?
	f = Asset.open!(io, "raw.pack")?
	b = device.buffer!({ size: 16 * part, usage: [CopyDst, CopySrc], owner: App }).map_err(gpu_error)?
	for i in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15] {
		Asset.upload!(device, { file: f, at: i * part, len: part, size: part, codec: Raw }, Range(b, i * part))?
	}
	Asset.close!(io, f)
	last = device.read!(b, 16 * part - 4, 4).map_err(gpu_error)?
	Ok("raw ${Str.inspect(last)}")
}

deflate! : Io(Model) => Try(Str, Asset.Error)
deflate! = |io| {
	device = playing!(io)?
	f = Asset.open!(io, "deflate.pack")?
	sizes = Str.from_utf8(Asset.bytes!(io, Asset.whole(Asset.open!(io, "sizes.txt")?))?) ?? ""
	b = device.buffer!({ size: 16 * part, usage: [CopyDst, CopySrc], owner: App }).map_err(gpu_error)?
	var $at = 0
	var $to = 0
	for word in sizes.split_on(",") {
		len = U64.from_str(word) ?? 0
		Asset.upload!(device, { file: f, at: $at, len, size: part, codec: Deflate }, Range(b, $to))?
		$at = $at + len
		$to = $to + part
	}
	last = device.read!(b, 16 * part - 4, 4).map_err(gpu_error)?
	Ok("deflate ${Str.inspect(last)}")
}

pictures! : Io(Model) => Try(Str, Asset.Error)
pictures! = |io| {
	device = playing!(io)?
	t = device.texture!({ width: 2048, height: 2048, format: Rgba8Srgb, usage: [Sampled, CopyDst], dimension: D2Array, layers: 4, mips: 12, owner: App }, []).map_err(gpu_error)?
	for layer in [0, 1, 2, 3] {
		f = Asset.open!(io, "${layer.to_str()}.png")?
		Asset.upload!(device, { ..Asset.whole(f), codec: Picture }, Rect(t, { layer, x: 0, y: 0, width: 2048, height: 2048, mips: Bool.True }))?
		Asset.close!(io, f)
	}
	Ok("pictures")
}

missing! : Io(Model) => Try(Str, Asset.Error)
missing! = |io| {
	f = Asset.open!(io, "missing")?
	Ok("found ${f.len.to_str()}")
}

button : Str, (Io(Model) => Try(Str, Asset.Error)) -> View(Model)
button = |id, load!|
	el(
		"button",
		[
			attr("id", id),
			on_click_with(
				|m, ctx| {
					ctx.run!(
						|io| {
							line = match load!(io) {
								Ok(done) => done
								Err(e) => Asset.message(e)
							}
							io.write!(|now| { ..now, log: line })
							Ok({})
						},
					)
					{ ..m, log: "" }
				},
			),
		],
		[text(id)],
	)

view : View(Model)
view = el("main", [], [button("raw", raw!), button("deflate", deflate!), button("pictures", pictures!), button("missing", missing!), el("p", [attr("id", "log")], [text_of(|m| m.log)])])
