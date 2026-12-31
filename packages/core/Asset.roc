import Io
import GpuDevice

## Files that the host holds: the files of the app's `assets/` folder and bytes that the app
## made. A `Slice` names a range of a file. The GPU, the audio decoder (`Audio.load!`), the font
## code (`TextRaster.font!`) and Roc read slices, so the bytes of a texture or a mesh go from the
## file to the GPU and never enter Roc. Call it from tasks.
##
## ```roc
## file = Asset.open!(io, "ship.png")?
## Asset.upload!(device, { ..Asset.whole(file), codec: Picture }, Rect(texture, { layer: 0, x: 0, y: 0, width: 64, height: 64, mips: False }))?
## Asset.close!(io, file)
## ```
##
## The wire: `Io.op!` kinds 143 to 147. A SLICE is the text `AT LEN SIZE CODEC`, separated by
## spaces, with CODEC `raw`, `deflate`, `picture` or `packed`.
##
## | Kind | Call | `num` | `text` | `body` | Answer |
## | --- | --- | --- | --- | --- | --- |
## | 143 | `open!` | 0 | `PATH TAB MARK` | | `num` the file, `text` its length in bytes |
## | 143 | `of_bytes!` | 1 | `TAB MARK` | the bytes | the same |
## | 144 | `bytes!` | the file | SLICE, `raw`, `deflate` or `packed` | | `body` |
## | 144 | `pixels!` | the file | SLICE, `picture` | | `num` is width * 2^32 + height, `body` the RGBA |
## | 145 | `upload!` | the file | `SLICE TAB INTO` | | |
## | 146 | `changed!` | 0 | | | `text`: a path on each line |
## | 147 | `close!` | the file | | | none, the call does not wait |
##
## INTO is `range BUFFER AT`, `levels TEXTURE LAYER FIRST COUNT` or `rect TEXTURE LAYER X Y WIDTH
## HEIGHT MIPS`, separated by spaces, with MIPS 0 or 1. The statuses: 200 done, 0 a network
## error, 2 canceled, 3 not on this host, 6 no GPU, 7 no such file, 8 out of memory, 9 a wrong
## value, 11 the device is lost.
Asset :: [].{

	## A file of the host. `len` in bytes. It lives until `close!`.
	File := { id : U64, len : U64 }

	## How the bytes of a slice are stored. `Deflate` is a raw deflate stream (RFC 1951).
	## `Picture` is a PNG or a JPEG, on the web also a WebP. `Packed` is a slice of a game's
	## pack, which only the asset bake writes. A packed picture can go into a texture of blocks
	## (BC7, BC5, ASTC, EAC), and the host makes the blocks. A pack that is newer than the host is
	## `Unsupported`.
	Codec : [Raw, Deflate, Picture, Packed]

	## `len` bytes of the file from byte `at`. `size` is the byte count after the decode of a
	## `Deflate` or `Packed` slice, and another count is `Invalid`. A packed picture counts the RGBA8
	## texels of all its levels, also when it goes into a texture of blocks. For `Raw` it is `len`.
	## For a `Picture` the host does not read it.
	Slice : { file : Asset.File, at : U64, len : U64, size : U64, codec : Asset.Codec }

	## Where an upload goes. `Range`: a buffer from this byte. `Levels`: the mip levels from
	## `first` of one layer, one after another with tight rows, in the format of the texture.
	## `Rect`: a part of level 0 of one layer. A `Picture` must have the size of the part. `mips`
	## makes the smaller levels of the layer from level 0 after the write.
	Into : [
		Range(GpuDevice.Buffer, U64),
		Levels(GpuDevice.Texture, { layer : U32, first : U32, count : U32 }),
		Rect(GpuDevice.Texture, { layer : U32, x : U32, y : U32, width : U32, height : U32, mips : Bool }),
	]

	Error : [NotFound(Str), Network(Str), Invalid(Str), Unsupported(Str), OutOfMemory, Lost(Str), Canceled]

	## The file at `path` in `assets/`, with `/` between folders. `..`, a leading `/`, a
	## backslash, a tab and a scheme are `Invalid`.
	open! : Io(s), Str => Try(Asset.File, Asset.Error)
	open! = |io, path| file_of(io.op!(143, 0, "${path}\t${mark}", []))

	## A file with these bytes.
	of_bytes! : Io(s), List(U8) => Try(Asset.File, Asset.Error)
	of_bytes! = |io, bytes| file_of(io.op!(143, 1, "\t${mark}", bytes))

	## Forget the file. An upload that runs keeps the bytes until it ends.
	close! : Io(s), Asset.File => {}
	close! = |io, f| {
		_ = io.op!(147, f.id, "", [])
		{}
	}

	## The whole file as a `Raw` slice.
	whole : Asset.File -> Asset.Slice
	whole = |f| { file: f, at: 0, len: f.len, size: f.len, codec: Raw }

	## The bytes of the slice, inflated for `Deflate`. For a `Picture` they are those of the
	## encoded file, and `pixels!` decodes it.
	bytes! : Io(s), Asset.Slice => Try(List(U8), Asset.Error)
	bytes! = |io, s| {
		stored = if (s.codec == Picture) { ..s, size: s.len, codec: Raw } else s
		a = io.op!(144, s.file.id, Asset.text(stored), [])
		if (a.status == 200) Ok(a.body) else Err(Asset.error_of(a))
	}

	## The picture in the slice, decoded to 4 bytes for each pixel with straight alpha, the top
	## row first. The codec of the slice is not read.
	pixels! : Io(s), Asset.Slice => Try({ width : U32, height : U32, rgba : List(U8) }, Asset.Error)
	pixels! = |io, s| {
		a = io.op!(144, s.file.id, Asset.text({ ..s, codec: Picture }), [])
		if (a.status == 200) Ok({ width: a.num.shr_zf_wrap(32).to_u32_wrap(), height: a.num.to_u32_wrap(), rgba: a.body }) else Err(Asset.error_of(a))
	}

	## Decode the slice and write it into a buffer or a texture with the `CopyDst` usage. The
	## bytes do not enter Roc. The host spreads large uploads over frames.
	upload! : GpuDevice(s), Asset.Slice, Asset.Into => Try({}, Asset.Error)
	upload! = |d, s, into| {
		a = d.host().op!(145, s.file.id, upload_text(s, into), [])
		if (a.status == 200) Ok({}) else Err(Asset.error_of(a))
	}

	## Wait until files of `assets/` change, and give their paths. Only `boink dev` changes
	## files, on the web, on DVUI, on Android and in the iOS simulator. On other hosts the call waits
	## until the task ends.
	changed! : Io(s) => Try(List(Str), Asset.Error)
	changed! = |io| {
		a = io.op!(146, 0, "", [])
		if (a.status == 200) Ok(paths_of(a.text)) else Err(Asset.error_of(a))
	}

	## The error as one line of text.
	message : Asset.Error -> Str
	message = |e|
		match e {
			NotFound(t) => "not found: ${t}"
			Network(t) => "network: ${t}"
			Invalid(t) => "invalid: ${t}"
			Unsupported(t) => "unsupported: ${t}"
			OutOfMemory => "out of memory"
			Lost(t) => "lost: ${t}"
			Canceled => "canceled"
		}

	## For the modules of core that send a slice: its text on the wire, `AT LEN SIZE CODEC`.
	text : Asset.Slice -> Str
	text = |s| {
		codec =
			match s.codec {
				Raw => "raw"
				Deflate => "deflate"
				Picture => "picture"
				Packed => "packed"
			}
		"${s.at.to_str()} ${s.len.to_str()} ${s.size.to_str()} ${codec}"
	}

	## For the modules of core that send a slice: an answer with a status other than 200.
	error_of : Io.Answer -> Asset.Error
	error_of = |a|
		match a.status {
			0 => Network(a.text)
			2 => Canceled
			3 => Unsupported(a.text)
			6 => Unsupported("no GPU")
			7 => NotFound(a.text)
			8 => OutOfMemory
			9 => Invalid(a.text)
			11 => Lost(a.text)
			n => Lost("status ${n.to_str()}: ${a.text}")
		}
}

# In the text of kind 143. `boink build` (zig/boink/src/site.zig) puts assets.js in the web site
# of an app whose wasm holds it.
mark : Str
mark = "boink:core.Asset.open!.media"

file_of : Io.Answer -> Try(Asset.File, Asset.Error)
file_of = |a| if (a.status == 200) Ok({ id: a.num, len: U64.from_str(a.text) ?? 0 }) else Err(Asset.error_of(a))

paths_of : Str -> List(Str)
paths_of = |t| t.split_on("\n").keep_if(|path| path != "")

upload_text : Asset.Slice, Asset.Into -> Str
upload_text = |s, into| "${Asset.text(s)}\t${into_text(into)}"

into_text : Asset.Into -> Str
into_text = |into|
	match into {
		Range(b, at) => "range ${b.id.to_str()} ${at.to_str()}"
		Levels(t, l) => "levels ${t.id.to_str()} ${l.layer.to_str()} ${l.first.to_str()} ${l.count.to_str()}"
		Rect(t, r) => {
			mips = if (r.mips) "1" else "0"
			"rect ${t.id.to_str()} ${r.layer.to_str()} ${r.x.to_str()} ${r.y.to_str()} ${r.width.to_str()} ${r.height.to_str()} ${mips}"
		}
	}

# ------------------------------------------------------------ tests: the texts of kinds 143 to 146

answer : U16, Str -> Io.Answer
answer = |status, t| { status, num: 7, text: t, body: [] }

texture : GpuDevice.Texture
texture = { id: 8, width: 64, height: 32, format: Rgba8 }

rect : Bool -> Asset.Into
rect = |mips| Rect(texture, { layer: 3, x: 4, y: 5, width: 6, height: 7, mips })

expect into_text(Range({ id: 7, len: 512 }, 256)) == "range 7 256"

expect into_text(Levels(texture, { layer: 3, first: 1, count: 4 })) == "levels 8 3 1 4"

expect into_text(rect(True)) == "rect 8 3 4 5 6 7 1" and into_text(rect(False)) == "rect 8 3 4 5 6 7 0"

expect Asset.text(Asset.whole({ id: 1, len: 5 })) == "0 5 5 raw"

expect upload_text({ file: { id: 1, len: 90 }, at: 10, len: 20, size: 64, codec: Deflate }, Range({ id: 7, len: 64 }, 0)) == "10 20 64 deflate\trange 7 0"

expect Asset.text({ ..Asset.whole({ id: 1, len: 5 }), codec: Picture }) == "0 5 5 picture"

expect file_of(answer(200, "123")).map_ok(|f| (f.id, f.len)) == Ok((7, 123))

expect file_of(answer(7, "ship.png")).map_ok(|f| f.id) == Err(NotFound("ship.png"))

expect [0, 2, 3, 6, 7, 8, 9, 11, 12].map(|status| Asset.error_of(answer(status, "x"))) == [Network("x"), Canceled, Unsupported("x"), Unsupported("no GPU"), NotFound("x"), OutOfMemory, Invalid("x"), Lost("x"), Lost("status 12: x")]

expect paths_of("a.png\nmusic/b.ogg\n") == ["a.png", "music/b.ogg"] and paths_of("") == []
