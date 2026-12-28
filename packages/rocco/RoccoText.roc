import assets.Pack
import core.Asset
import core.GpuDevice
import core.TextRaster
import draw.Draw
import stage.Stage
import text.Book
import RoccoGpu

## The pictures and texts of a `Book` on the GPU.
RoccoText :: [].{

	Metrics : Str, Book.Request -> Try(Book.Sheet, [BadMetrics(Str)])

	no_files : RoccoText.Metrics
	no_files = |_, _| Err(BadMetrics("a font from a file needs `font_files: Book.file_sheet` in the spec"))

	## Make a book and its GPU objects. A `Picture` image `NAME` is the file `NAME.png` of the
	## assets. `index` is the pack index, or `Book.no_packs`. The packs with fonts of the book
	## must be loaded. The images of packs need no load by a `Library`. `metrics` reads the
	## metrics of `File` fonts: `Book.file_sheet`, or `RoccoText.no_files` in a game without such
	## fonts, which leaves about 86 KB of code out.
	make! : RoccoGpu.Screen(s), Stage.Config, Stage.Parts, Book.Spec, (Str -> Str), Pack.Index, RoccoText.Metrics => Try(Draw.Handles, Str)
	make! = |screen, config, parts, spec, text_of, index, metrics| {
		device = screen.device
		io = device.host()
		var $sheets = []
		var $pixels = []
		for job in Book.jobs(spec, text_of) {
			(sheet, slice) = sheet!(device, metrics, job)?
			$sheets = $sheets.append(sheet)
			$pixels = $pixels.append(slice)
		}
		var $sizes = []
		var $files = []
		for art in spec.images {
			if is_picture(art) {
				(size, slice) = picture!(device, "${art.name}.png")?
				$sizes = $sizes.append(size)
				$files = $files.append(slice)
			}
		}
		(sheets, pixels, sizes, files) = ($sheets, $pixels, $sizes, $files)
		built = Book.build(spec, text_of, sheets, sizes, index) ? problem_of
		made = RoccoGpu.make!(screen, Draw.kit(config, built)) ? GpuDevice.message
		handles = Draw.handles(parts, built, made)
		put_all!(device, handles, pixels, built.sheets)?
		put_all!(device, handles, files, built.pictures)?
		for part in built.packed {
			file = Asset.open!(io, part.path) ? |e| "${part.path}: ${Asset.message(e)}"
			done = Asset.upload!(device, { file, at: part.from.at, len: part.from.len, size: part.from.size, codec: part.from.codec }, rect(handles, part.place))
			Asset.close!(io, file)
			done ? |e| "${part.path}: ${Asset.message(e)}"
			for cell in part.cells {
				device.write!(RoccoGpu.buffer_of(handles.cells), cell.at, cell.record) ? GpuDevice.message
			}
		}
		Ok(handles)
	}
}

# The sheet of a job and its pixels, in a file that the caller closes.
sheet! : GpuDevice(s), RoccoText.Metrics, Book.Job => Try((Book.Sheet, Asset.Slice), Str)
sheet! = |device, sheet_of, job|
	match job {
		Host(request) =>
			match TextRaster.raster!(device.host(), request) {
				Ok(s) => Ok(({ width: s.width, height: s.height, ascent: s.ascent, descent: s.descent, glyphs: s.glyphs, kerns: s.kerns }, s.pixels))
				Err(Unsupported(_)) => tiny!(device, request)
				Err(e) => Err("text: ${Asset.message(e)}")
			}
		Tiny(request) => tiny!(device, request)
		File({ metrics, image, request }) => {
			file = Asset.open!(device.host(), metrics) ? |e| "${metrics}: ${Asset.message(e)}"
			bytes = Asset.bytes!(device.host(), Asset.whole(file))
			Asset.close!(device.host(), file)
			json = Str.from_utf8_lossy(bytes ? |e| "${metrics}: ${Asset.message(e)}")
			sheet = sheet_of(json, request) ? |BadMetrics(why)| "${metrics}: ${why}"
			(_, slice) = picture!(device, image)?
			Ok((sheet, slice))
		}
	}

tiny! : GpuDevice(s), Book.Request => Try((Book.Sheet, Asset.Slice), Str)
tiny! = |device, request| {
	{ sheet, pixels } = Book.tiny_sheet(request)
	file = Asset.of_bytes!(device.host(), pixels) ? Asset.message
	Ok((sheet, Asset.whole(file)))
}

# The size of a PNG is in its first 24 bytes. Another picture is decoded for its size.
picture! : GpuDevice(s), Str => Try((Book.Size, Asset.Slice), Str)
picture! = |device, path| {
	io = device.host()
	file = Asset.open!(io, path) ? |e| "${path}: ${Asset.message(e)}"
	slice = { ..Asset.whole(file), codec: Picture }
	head = Asset.bytes!(io, { file, at: 0, len: file.len.min(24), size: file.len.min(24), codec: Raw }) ? |e| "${path}: ${Asset.message(e)}"
	match png_size(head) {
		Ok(size) => Ok((size, slice))
		Err(NotPng) => {
			p = Asset.pixels!(io, slice) ? |e| "${path}: ${Asset.message(e)}"
			Ok(({ width: p.width, height: p.height }, slice))
		}
	}
}

png_size : List(U8) -> Try(Book.Size, [NotPng])
png_size = |b| {
	word = |at| b.sublist({ start: at, len: 4 }).fold(0.U32, |n, byte| n * 256 + byte.to_u32())
	if (b.len() == 24 and b.sublist({ start: 0, len: 8 }) == [137, 80, 78, 71, 13, 10, 26, 10]) Ok({ width: word(16), height: word(20) }) else Err(NotPng)
}

is_picture : Book.Art -> Bool
is_picture = |art|
	match art.from {
		Picture => True
		_ => False
	}

put_all! : GpuDevice(s), Draw.Handles, List(Asset.Slice), List(Book.Place) => Try({}, Str)
put_all! = |device, handles, slices, places| {
	var $i = 0.U64
	for slice in slices {
		place = places.get($i) ? |_| "a book has fewer places than sheets"
		done = Asset.upload!(device, slice, rect(handles, place))
		Asset.close!(device.host(), slice.file)
		done ? |e| "the pictures of a book: ${Asset.message(e)}"
		$i = $i + 1
	}
	Ok({})
}

rect : Draw.Handles, Book.Place -> Asset.Into
rect = |handles, p| {
	id = match p.on {
		Pictures => handles.pictures
		Fields => handles.fields
	}
	Rect(RoccoGpu.texture_of(id), { layer: p.layer, x: p.x, y: p.y, width: p.width, height: p.height, mips: False })
}

problem_of : [Full, NoGlyph(Str), BadText(Str), BadSheets(Str), BadPack(Str)] -> Str
problem_of = |e|
	match e {
		Full => "the book is full: a picture is larger than a page, or there are too many cells"
		NoGlyph(t) => "the book lacks a character: ${t}"
		BadText(t) => "a text of the book: ${t}"
		BadSheets(t) => "the sheets of the book: ${t}"
		BadPack(t) => "an image of the book: ${t}"
	}

expect png_size([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 1, 2, 0, 0, 0, 7]) == Ok({ width: 258, height: 7 })
expect png_size([137, 80, 78, 71]) == Err(NotPng)
