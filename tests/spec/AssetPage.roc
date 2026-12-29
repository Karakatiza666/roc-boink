import core.Asset
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# The app of tests/spec/specs/asset_files.scm and asset_upload.scm: `Asset` on the files of
# tests/spec/asset/assets/ and on bytes of the app. Each button runs one group and adds a line to
# the log. An error is its tag only, because each host has its own text for it.
#   #open      a file, one in a folder, a missing one, and paths outside of assets/
#   #read      parts of files and of bytes, raw and deflate
#   #refused   a wrong end, size or stream of a slice, and a closed file
#   #pixels    a picture with straight alpha
#   #hold      a task under the key "hold" opens a file whose download waits. #stop cancels it, and
#              also the upload of #slow
#   #watch     a task waits for changed files, two times
#   #no-gpu    an upload with a device that no host gave
#   #ranges    uploads into a buffer
#   #levels    uploads into the levels of a layer, and into a part of a texture
#   #pictures  a picture into a layer, with its mip levels
#   #wrong     what an upload refuses
#   #slow      an upload of more bytes than one frame takes. #close closes its file, #free frees its
#              buffer, and #end reads the end of the buffer
AssetPage :: [].{
	Model : { log : List(Str), files : List(Asset.File), buffers : List(GpuDevice.Buffer) }

	init! : Str, Ctx(Model) => Model
	init! = |_flags, _ctx| { log: [], files: [], buffers: [] }

	note! : Io(Model), Str => {}
	note! = |io, line| io.write!(|m| { ..m, log: m.log.append(line) })

	tag : Asset.Error -> Str
	tag = |e|
		match e {
			NotFound(_) => "not found"
			Network(_) => "network"
			Invalid(_) => "invalid"
			Unsupported(_) => "unsupported"
			OutOfMemory => "out of memory"
			Lost(t) => "lost ${t}"
			Canceled => "canceled"
		}

	group! : Io(Model), (Io(Model) => Try(Str, Asset.Error)) => Try({}, [Canceled])
	group! = |io, f!|
		match f!(io) {
			Ok(line) => {
				note!(io, line)
				Ok({})
			}
			Err(Canceled) => Err(Canceled)
			Err(e) => {
				note!(io, "failed: ${Asset.message(e)}")
				Ok({})
			}
		}

	gpu_error : GpuDevice.Error -> Asset.Error
	gpu_error = |e|
		match e {
			Canceled => Canceled
			_ => Lost(GpuDevice.message(e))
		}

	numbers : List(U8) -> Str
	numbers = |bytes| Str.join_with(bytes.map(|b| b.to_str()), ",")

	utf8 : List(U8) -> Str
	utf8 = |bytes| Str.from_utf8(bytes) ?? "not text"

	text_or_tag : Try(List(U8), Asset.Error) -> Str
	text_or_tag = |r|
		match r {
			Ok(bytes) => "\"${utf8(bytes)}\""
			Err(e) => tag(e)
		}

	ok_or_tag : Try({}, Asset.Error) -> Str
	ok_or_tag = |r|
		match r {
			Ok({}) => "ok"
			Err(e) => tag(e)
		}

	open! : Io(Model) => Try(Str, Asset.Error)
	open! = |io| {
		size! : Str => Str
		size! = |path|
			match Asset.open!(io, path) {
				Ok(f) => {
					Asset.close!(io, f)
					f.len.to_str()
				}
				Err(e) => tag(e)
			}
		sizes = "${size!("digits.txt")} ${size!("pics/four.png")} ${size!("pics/a b#1.txt")}"
		missing = size!("none.txt")
		outside = "${size!("../app.wasm")}, ${size!("pics/../digits.txt")}, ${size!("/digits.txt")}, ${size!("pics\\four.png")}, ${size!("http://localhost/a")}, ${size!("a\tb")}, ${size!("")}"
		Ok("sizes ${sizes}; missing ${missing}; outside ${outside}")
	}

	read! : Io(Model) => Try(Str, Asset.Error)
	read! = |io| {
		digits = Asset.open!(io, "digits.txt")?
		packed = Asset.open!(io, "digits.deflate")?
		made = Asset.of_bytes!(io, "from Roc".to_utf8())?
		all = Asset.bytes!(io, Asset.whole(digits))?
		part = Asset.bytes!(io, { ..Asset.whole(digits), at: 4, len: 3, size: 3 })?
		none = Asset.bytes!(io, { ..Asset.whole(digits), at: 16, len: 0, size: 0 })?
		inflated = Asset.bytes!(io, { ..Asset.whole(packed), size: 48, codec: Deflate })?
		unpacked = Asset.bytes!(io, { ..Asset.whole(Asset.open!(io, "words.pack")?), size: 74, codec: Packed })?
		own = Asset.bytes!(io, { ..Asset.whole(made), at: 5, len: 3, size: 3 })?
		encoded = Asset.bytes!(io, { ..Asset.whole(digits), codec: Picture })?
		Ok("all ${utf8(all)}; part ${utf8(part)}; none ${none.len().to_str()}; inflated ${utf8(inflated)}; unpacked ${utf8(unpacked)}; from Roc ${made.len.to_str()} ${utf8(own)}; not decoded ${utf8(encoded)}")
	}

	refused! : Io(Model) => Try(Str, Asset.Error)
	refused! = |io| {
		digits = Asset.open!(io, "digits.txt")?
		packed = Asset.open!(io, "digits.deflate")?
		whole = Asset.whole(digits)
		stream : Asset.Slice
		stream = { ..Asset.whole(packed), size: 48, codec: Deflate }
		read_as! : Asset.Slice => Str
		read_as! = |s| text_or_tag(Asset.bytes!(io, s))
		past = "${read_as!({ ..whole, at: 14, len: 3, size: 3 })}, ${read_as!({ ..whole, at: 17, len: 0, size: 0 })}"
		size = read_as!({ ..whole, size: 15 })
		sizes = "${read_as!({ ..stream, size: 47 })}, ${read_as!({ ..stream, size: 49 })}, ${read_as!({ ..stream, size: 4000000000 })}"
		cut = read_as!({ ..stream, len: packed.len - 1 })
		other = read_as!({ ..whole, codec: Deflate })
		words = { ..Asset.whole(Asset.open!(io, "words.pack")?), size: 74, codec: Packed }
		packs = "${read_as!({ ..words, size: 73 })}, ${read_as!({ ..words, len: 1 })}, ${read_as!({ ..whole, codec: Packed })}"
		Asset.close!(io, digits)
		closed = read_as!(whole)
		again = read_as!(Asset.whole(Asset.open!(io, "digits.txt")?))
		Ok("past the end ${past}; raw size ${size}; inflated size ${sizes}; cut ${cut}; no deflate ${other}; packed ${packs}; closed ${closed}; opened again ${again}")
	}

	pixels! : Io(Model) => Try(Str, Asset.Error)
	pixels! = |io| {
		four = Asset.pixels!(io, Asset.whole(Asset.open!(io, "pics/four.png")?))?
		digits = match Asset.pixels!(io, Asset.whole(Asset.open!(io, "digits.txt")?)) {
			Ok(_) => "a picture"
			Err(e) => tag(e)
		}
		Ok("${four.width.to_str()}x${four.height.to_str()} ${numbers(four.rgba.take_first(20))}; text ${digits}")
	}

	hold! : Io(Model) => Try(Str, Asset.Error)
	hold! = |io| {
		note!(io, "opening")
		f = Asset.open!(io, "pics/a b#1.txt")?
		Ok("opened ${f.len.to_str()}")
	}

	watch! : Io(Model) => Try(Str, Asset.Error)
	watch! = |io| {
		note!(io, "watching")
		first = Asset.changed!(io)?
		note!(io, "changed ${Str.join_with(first, " and ")}")
		second = Asset.changed!(io)?
		Ok("then ${Str.join_with(second, " and ")}")
	}

	no_gpu! : Io(Model) => Try(Str, Asset.Error)
	no_gpu! = |io| {
		digits = Asset.open!(io, "digits.txt")?
		match GpuDevice.open!(io) {
			Err(NoGpu) => Ok("no GPU")
			Err(Unsupported(_)) => Ok("no GPU")
			Err(e) => Err(gpu_error(e))
			Ok(device) => {
				made = device.buffer!({ size: 16, usage: [CopyDst], owner: App }).map_err(gpu_error)?
				Ok("a GPU: ${ok_or_tag(Asset.upload!(device, Asset.whole(digits), Range(made, 0)))}")
			}
		}
	}

	ranges! : Io(Model) => Try(Str, Asset.Error)
	ranges! = |io| {
		device = GpuDevice.open!(io).map_err(gpu_error)?
		digits = Asset.open!(io, "digits.txt")?
		packed = Asset.open!(io, "digits.deflate")?
		into = device.upload!({ usage: [CopyDst, CopySrc], owner: App }, "................................................................".to_utf8()).map_err(gpu_error)?
		Asset.upload!(device, { ..Asset.whole(digits), at: 2, len: 4, size: 4 }, Range(into, 4))?
		raw = device.read!(into, 0, 12).map_err(gpu_error)?
		Asset.upload!(device, { ..Asset.whole(packed), size: 48, codec: Deflate }, Range(into, 16))?
		inflated = device.read!(into, 8, 56).map_err(gpu_error)?
		# A buffer of 6 bytes: 2 bytes up to its end are no multiple of 4.
		short = device.upload!({ usage: [CopyDst, CopySrc], owner: App }, "......".to_utf8()).map_err(gpu_error)?
		Asset.upload!(device, { ..Asset.whole(digits), at: 9, len: 2, size: 2 }, Range(short, 4))?
		ending = device.read!(short, 0, 6).map_err(gpu_error)?
		Ok("raw ${utf8(raw)}; inflated ${utf8(inflated)}; up to the end ${utf8(ending)}")
	}

	# The words of `level` of `layer` of an array texture, as RGBA with red in the low byte.
	texels! : GpuDevice(Model), GpuDevice.Texture, U32, U32, U32 => Try(Str, GpuDevice.Error)
	texels! = |device, t, layer, level, count| {
		gpu = Gpu.on(device)
		kernel = gpu.pipeline!({
			contract: 1,
			source: Str.join_with(
				[
					"@group(0) @binding(0) var t : texture_2d_array<f32>;",
					"@group(0) @binding(1) var<storage, read_write> out : array<u32>;",
					"@compute @workgroup_size(16)",
					"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
					"  let w = textureDimensions(t, ${level.to_str()}).x;",
					"  if (id.x < arrayLength(&out)) { out[id.x] = pack4x8unorm(textureLoad(t, vec2<u32>(id.x % w, id.x / w), ${layer.to_str()}, ${level.to_str()})); }",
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
		Ok(Str.join_with(List.repeat({}, count.to_u64()).map_with_index(|_, i| answers.u32_at(at + 4 * i).to_str()), ","))
	}

	array! : GpuDevice(Model), GpuDevice.Format, U32, U32 => Try(GpuDevice.Texture, Asset.Error)
	array! = |device, format, side, mips|
		device.texture!({ width: side, height: side, format, usage: [Sampled, CopyDst], dimension: D2Array, layers: 3, mips, owner: App }, []).map_err(gpu_error)

	levels! : Io(Model) => Try(Str, Asset.Error)
	levels! = |io| {
		device = GpuDevice.open!(io).map_err(gpu_error)?
		# Level 1 has 2 by 2 texels, and level 2 has one.
		bytes = Asset.of_bytes!(io, [1, 0, 0, 0, 2, 0, 0, 0, 3, 0, 0, 0, 4, 0, 0, 0, 5, 0, 0, 0])?
		t = array!(device, Rgba8, 4, 3)?
		Asset.upload!(device, Asset.whole(bytes), Levels(t, { layer: 1, first: 1, count: 2 }))?
		Asset.upload!(device, { ..Asset.whole(bytes), len: 8, size: 8 }, Rect(t, { layer: 2, x: 1, y: 2, width: 1, height: 2, mips: Bool.False }))?
		Ok("level 1 ${texels!(device, t, 1, 1, 4).map_err(gpu_error)?}; level 2 ${texels!(device, t, 1, 2, 1).map_err(gpu_error)?}; other layer ${texels!(device, t, 0, 1, 4).map_err(gpu_error)?}; rect ${texels!(device, t, 2, 0, 16).map_err(gpu_error)?}")
	}

	pictures! : Io(Model) => Try(Str, Asset.Error)
	pictures! = |io| {
		device = GpuDevice.open!(io).map_err(gpu_error)?
		four = { ..Asset.whole(Asset.open!(io, "pics/four.png")?), codec: Picture }
		blocks = { ..Asset.whole(Asset.open!(io, "pics/blocks.png")?), codec: Picture }
		all : U32, Bool -> { layer : U32, x : U32, y : U32, width : U32, height : U32, mips : Bool }
		all = |layer, mips| { layer, x: 0, y: 0, width: 4, height: 4, mips }
		t = array!(device, Rgba8, 4, 3)?
		Asset.upload!(device, four, Rect(t, all(1, Bool.False)))?
		exact = texels!(device, t, 1, 0, 5).map_err(gpu_error)?
		unmade = texels!(device, t, 1, 1, 1).map_err(gpu_error)?
		# The blocks of 2 by 2 texels of blocks.png are 40 and 80 (red) in the first row, 120 and 160 below.
		Asset.upload!(device, blocks, Rect(t, all(2, Bool.True)))?
		made = "${texels!(device, t, 2, 1, 4).map_err(gpu_error)?} and ${texels!(device, t, 2, 2, 1).map_err(gpu_error)?}"
		untouched = texels!(device, t, 1, 1, 1).map_err(gpu_error)?
		Ok("exact ${exact}; no mips ${unmade}; mips ${made}; other layer ${untouched}")
	}

	wrong! : Io(Model) => Try(Str, Asset.Error)
	wrong! = |io| {
		device = GpuDevice.open!(io).map_err(gpu_error)?
		digits = Asset.whole(Asset.open!(io, "digits.txt")?)
		packed = Asset.whole(Asset.open!(io, "digits.deflate")?)
		four = { ..Asset.whole(Asset.open!(io, "pics/four.png")?), codec: Picture }
		b = device.buffer!({ size: 32, usage: [CopyDst], owner: App }).map_err(gpu_error)?
		t = array!(device, Rgba8, 4, 3)?
		red = array!(device, R8, 4, 1)?
		fixed = device.texture!({ width: 4, height: 4, format: Rgba8, usage: [Sampled], owner: App }, []).map_err(gpu_error)?
		freed = device.buffer!({ size: 32, usage: [CopyDst], owner: App }).map_err(gpu_error)?
		device.free!(freed.id)
		at! : Asset.Slice, Asset.Into => Str
		at! = |s, into| ok_or_tag(Asset.upload!(device, s, into))
		rect : GpuDevice.Texture, U32, U32, U32 -> Asset.Into
		rect = |of, layer, x, width| Rect(of, { layer, x, y: 0, width, height: 4, mips: Bool.False })
		buffers = "${at!(digits, Range(b, 20))}, ${at!(digits, Range(b, 2))}, ${at!({ ..digits, len: 3, size: 3 }, Range(b, 0))}, ${at!(digits, Range(freed, 0))}"
		slices = "${at!({ ..digits, at: 8 }, Range(b, 0))}, ${at!({ ..packed, size: 32, codec: Deflate }, Range(b, 0))}, ${at!(four, Range(b, 0))}"
		levels = "${at!(digits, Levels(t, { layer: 3, first: 1, count: 1 }))}, ${at!({ ..digits, len: 8, size: 8 }, Levels(t, { layer: 0, first: 2, count: 2 }))}, ${at!(digits, Levels(t, { layer: 0, first: 0, count: 1 }))}, ${at!(four, Levels(t, { layer: 0, first: 0, count: 1 }))}"
		rects = "${at!(four, rect(t, 0, 1, 4))}, ${at!(four, rect(t, 0, 0, 3))}, ${at!(four, rect(red, 0, 0, 4))}, ${at!(four, rect(fixed, 0, 0, 4))}, ${at!({ ..digits, codec: Picture }, rect(t, 0, 0, 4))}"
		right = "${at!(digits, Range(b, 16))}, ${at!(digits, rect(red, 2, 0, 4))}, ${at!(four, rect(t, 2, 0, 4))}"
		Ok("buffers ${buffers}; slices ${slices}; levels ${levels}; rects ${rects}; right ${right}")
	}

	# 6 MiB, and one frame takes 4. The last byte is 7.
	slow_bytes : U64
	slow_bytes = 6291456

	slow! : Io(Model) => Try(Str, Asset.Error)
	slow! = |io| {
		device = GpuDevice.open!(io).map_err(gpu_error)?
		f = Asset.of_bytes!(io, List.repeat(0.U8, slow_bytes - 1).append(7))?
		b = device.buffer!({ size: slow_bytes, usage: [CopyDst, CopySrc], owner: App }).map_err(gpu_error)?
		io.write!(|m| { ..m, files: [f], buffers: [b], log: m.log.append("uploading") })
		Ok("uploaded: ${ok_or_tag(Asset.upload!(device, Asset.whole(f), Range(b, 0)))}")
	}

	close! : Io(Model) => Try(Str, Asset.Error)
	close! = |io| {
		for f in io.read!(|m| m.files) {
			Asset.close!(io, f)
		}
		Ok("closed")
	}

	free! : Io(Model) => Try(Str, Asset.Error)
	free! = |io| {
		device = GpuDevice.open!(io).map_err(gpu_error)?
		for b in io.read!(|m| m.buffers) {
			device.free!(b.id)
		}
		Ok("freed")
	}

	end! : Io(Model) => Try(Str, Asset.Error)
	end! = |io| {
		device = GpuDevice.open!(io).map_err(gpu_error)?
		var $ends = []
		for b in io.read!(|m| m.buffers) {
			$ends = $ends.append(numbers(device.read!(b, slow_bytes - 4, 4).map_err(gpu_error)?))
		}
		Ok("ends with ${Str.join_with($ends, " ")}")
	}

	button : Str, (Model, Ctx(Model) => Model) -> View(Model)
	button = |id, f| el("button", [attr("id", id), on_click_with(f)], [text(id)])

	run_button : Str, (Io(Model) => Try(Str, Asset.Error)) -> View(Model)
	run_button = |id, f!|
		button(
			id,
			|m, ctx| {
				ctx.run!(|io| group!(io, f!))
				m
			},
		)

	held_button : Str, (Io(Model) => Try(Str, Asset.Error)) -> View(Model)
	held_button = |id, f!|
		button(
			id,
			|m, ctx| {
				ctx.latest!("hold", |io| group!(io, f!))
				m
			},
		)

	buttons : List(View(Model))
	buttons = [
		run_button("open", open!),
		run_button("read", read!),
		run_button("refused", refused!),
		run_button("pixels", pixels!),
		held_button("hold", hold!),
		held_button("watch", watch!),
		button(
			"stop",
			|m, ctx| {
				ctx.cancel!("hold")
				{ ..m, log: m.log.append("stopped") }
			},
		),
		button("clear", |m, _| { ..m, log: [] }),
		run_button("no-gpu", no_gpu!),
		run_button("ranges", ranges!),
		run_button("levels", levels!),
		run_button("pictures", pictures!),
		run_button("wrong", wrong!),
		held_button("slow", slow!),
		run_button("close", close!),
		run_button("free", free!),
		run_button("end", end!),
	]

	log : Model -> Str
	log = |m| Str.join_with(m.log, " | ")

	# The tags of the root and of the log differ by host: DVUI has its own.
	view_in : Str, Str -> View(Model)
	view_in = |root, line| el(root, [], buttons.concat([el(line, [attr("id", "log")], [text_of(log)])]))
}
