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
import core.Gpu
import core.GpuDevice
import core.Io
import core.TextRaster
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# The app of tests/spec/specs/text_web.mjs: `TextRaster` on the web. Each button adds a line to the
# log.
#   #draw  a sheet of distance fields and one of colours, both uploaded into textures, read back and
#          compared with their files. The log has the boxes
#   #font  `font!` with the file font.ttf of assets/, which the test serves, and a sheet of it
#   #bad   what `font!` and `raster!` refuse
Model : { log : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: [] }

note! : Io(Model), Str => {}
note! = |io, line| io.write!(|m| { ..m, log: m.log.append(line) })

# The words of layer 0 of an array texture of `width` x `height` texels.
texels! : GpuDevice(Model), GpuDevice.Texture, U32, U32 => Try(List(U32), GpuDevice.Error)
texels! = |device, t, width, height| {
	gpu = Gpu.on(device)
	count = width * height
	kernel = gpu.pipeline!({
		contract: 1,
		source: Str.join_with(
			[
				"@group(0) @binding(0) var t : texture_2d_array<f32>;",
				"@group(0) @binding(1) var<storage, read_write> out : array<u32>;",
				"@compute @workgroup_size(16)",
				"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
				"  let w = textureDimensions(t, 0).x;",
				"  if (id.x < arrayLength(&out)) { out[id.x] = pack4x8unorm(textureLoad(t, vec2<u32>(id.x % w, id.x / w), 0, 0)); }",
				"}",
			],
			"\n",
		),
		entry: "main",
		workgroup: 16,
		bindings: [{ slot: 0, access: Surface, stride: 0 }, { slot: 1, access: ReadWrite, stride: 4 }],
	})?
	words = gpu.buffer!({ size: 4 * count.to_u64(), usage: [Storage], owner: Task })?
	list = Encoder.new({}).dispatch(kernel, count, 2).bind(t.id).bind(words.id).read_buffer(words, 0, 4 * count, { tag: 1, stamp: 0 })
	answers : Frame.Arrivals
	answers = gpu.submit!(list)?
	at = answers.fold(0, |_, a| a.at)
	Ok(List.repeat({}, count.to_u64()).map_with_index(|_, i| answers.u32_at(at + 4 * i)))
}

# Upload the sheet into a texture of its size, and compare the texels with the file.
uploaded! : Io(Model), TextRaster.Sheet, [Field, Colour] => Try(Str, Str)
uploaded! = |io, sheet, ink| {
	gpu_failed = |e| GpuDevice.message(e)
	device = GpuDevice.open!(io).map_err(gpu_failed)?
	format = if (ink == Field) R8 else Rgba8
	t = device.texture!({ width: sheet.width, height: sheet.height, format, usage: [Sampled, CopyDst], dimension: D2Array, layers: 2, mips: 1, owner: App }, []).map_err(gpu_failed)?
	Asset.upload!(device, sheet.pixels, Rect(t, { layer: 0, x: 0, y: 0, width: sheet.width, height: sheet.height, mips: Bool.False })).map_err(Asset.message)?
	bytes = Asset.bytes!(io, sheet.pixels).map_err(Asset.message)?
	Asset.close!(io, sheet.pixels.file)
	found = texels!(device, t, sheet.width, sheet.height).map_err(gpu_failed)?
	same = 
		match ink {
			Field => found.map(|w| w.to_u8_wrap()) == bytes
			Colour => found.fold([], |b, w| w.to_u64().append_le_bytes_to(b, 4) ?? []) == bytes
		}
	Ok(if (same) "same" else "differs")
}

boxes : TextRaster.Sheet -> Str
boxes = |s| Str.join_with(s.glyphs.map(|g| "${g.x.to_str()},${g.y.to_str()},${g.w.to_str()},${g.h.to_str()},${g.left.to_str()},${g.top.to_str()},${g.advance.to_str()}"), ";")

sheet! : Io(Model), TextRaster.Request => Try(Str, Str)
sheet! = |io, request| {
	s = TextRaster.raster!(io, request).map_err(Asset.message)?
	name = if (request.ink == Field) "field" else "colour"
	texture = uploaded!(io, s, request.ink)?
	Ok("${name} ${s.width.to_str()} ${s.height.to_str()} ${s.ascent.to_str()} ${s.descent.to_str()} ${texture} ${boxes(s)}")
}

draw! : Io(Model) => Try(Str, Str)
draw! = |io| {
	base = { family: "Liberation Sans, sans-serif", weight: 400, px: 48, spread: 6, ink: Field, texts: ["Ag", " ", "مرحبا بالعالم", "नमस्ते", "x"], pairs: [] }
	fields = sheet!(io, base)?
	note!(io, fields)
	sheet!(io, { ..base, ink: Colour, texts: ["⭐", "👍🏽", "👩‍🚀"] })
}

font! : Io(Model) => Try(Str, Str)
font! = |io| {
	file = Asset.open!(io, "font.ttf").map_err(Asset.message)?
	TextRaster.font!(io, "asset-font-7", Asset.whole(file)).map_err(Asset.message)?
	Asset.close!(io, file)
	s = TextRaster.raster!(io, { family: "asset-font-7", weight: 400, px: 100, spread: 4, ink: Field, texts: ["i", "W"], pairs: [] }).map_err(Asset.message)?
	Asset.close!(io, s.pixels.file)
	Ok("advances ${Str.join_with(s.glyphs.map(|g| g.advance.to_str()), " ")}")
}

bad! : Io(Model) => Try(Str, Str)
bad! = |io| {
	tag = |r| 
		match r {
			Ok(_) => "ok"
			Err(Invalid(_)) => "invalid"
			Err(e) => Asset.message(e)
		}
	junk = Asset.of_bytes!(io, "no font".to_utf8()).map_err(Asset.message)?
	font = tag(TextRaster.font!(io, "junk", Asset.whole(junk)))
	request = { family: "serif", weight: 400, px: 32, spread: 4, ink: Field, texts: ["a"], pairs: [] }
	family = tag(TextRaster.raster!(io, { ..request, family: "a, , b" }))
	size = tag(TextRaster.raster!(io, { ..request, px: 0 }))
	large = tag(TextRaster.raster!(io, { ..request, px: 8000, texts: ["WWWW"] }))
	Ok("font ${font}, family ${family}, px ${size}, large ${large}")
}

run_button : Str, (Io(Model) => Try(Str, Str)) -> View(Model)
run_button = |id, f!|
	el(
		"button",
		[
			attr("id", id),
			on_click_with(
				|m, ctx| {
					ctx.run!(
						|io| {
							match f!(io) {
								Ok(line) => note!(io, line)
								Err(why) => note!(io, "failed: ${why}")
							}
							Ok({})
						},
					)
					m
				},
			),
		],
		[text(id)],
	)

view : View(Model)
view = el("main", [], [run_button("draw", draw!), run_button("font", font!), run_button("bad", bad!), el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, " | "))])])
