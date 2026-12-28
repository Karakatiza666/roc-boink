import Io
import Asset

## Text as pictures, drawn by the text engine of the platform. A request with single characters
## makes the glyphs of a font. A request with whole strings makes labels, with ligatures,
## right-to-left text and the fallback fonts of the platform. The pixels can differ between
## platforms.
##
## ```roc
## sheet = TextRaster.raster!(io, { family: "sans-serif", weight: 700, px: 48, spread: 6, ink: Field, texts: ["A", "B"], pairs: [{ left: "A", right: "B" }] })?
## Asset.upload!(device, sheet.pixels, Rect(page, { layer: 0, x: 0, y: 0, width: sheet.width, height: sheet.height, mips: False }))?
## Asset.close!(io, sheet.pixels.file)
## ```
##
## The wire: `Io.op!` kind 149. The fields of `text` are separated by tabs, their parts by spaces.
##
## | `num` | Call | `text` | `body` | Answer |
## | --- | --- | --- | --- | --- |
## | 0 | `raster!` | `FAMILY TAB WEIGHT PX SPREAD INK TAB MARK`, INK is `field` or `colour`. With pairs, `TAB PAIRS` follows: the left and the right of each pair, all with a 1 byte between two | the texts in UTF-8 with a 0 byte between two | `num` the file of the pixels, `body` the sheet |
## | 1 | `font!` | `FAMILY TAB FILE AT LEN SIZE CODEC TAB MARK` | | |
##
## The sheet is words: width, height (U32), ascent, descent (F32), the count of glyphs (U32), then
## 7 words for each text in the order of the request: x, y, w, h (U32), left, top, advance (F32).
## Then one word for each pair in the order of the request: its kerning in pixels (F32). A host
## that sends none gives no kerning.
##
## Kerning is on: a text of more than one character is shaped and drawn with the kerning of its
## font. The kerning of a pair is the width of the two characters as one text with kerning, less
## their width without it, so a ligature does not count.
## The statuses are those of `Asset`.
TextRaster :: [].{

	## `family`: a CSS list of font families. `weight`: 1 to 1000. `px`: pixels of one em.
	## `spread`: pixels of distance around the ink. `Field`: one byte for each pixel, the
	## distance to the outline: 128 on it, more inside, 0 and 255 at `spread` pixels from it.
	## `Colour`: RGBA with straight alpha, for colour emoji. `texts`: at least one, with no 0 byte.
	Request : { family : Str, weight : U32, px : U32, spread : U32, ink : [Field, Colour], texts : List(Str), pairs : List(TextRaster.Pair) }

	## Two characters that follow each other in a text, whose kerning the caller wants. No part
	## has a byte 0 or 1.
	Pair : { left : Str, right : Str }

	## A correction of the way of the pen between two characters, in pixels of `px`.
	Kern : { left : Str, right : Str, advance : F32 }

	## The box of one text in the sheet, with its `spread`. `left`, `top`: from the pen on the
	## baseline to the left and top side of the box, in pixels, y up. `advance`: the way of the pen.
	Glyph : { x : U32, y : U32, w : U32, h : U32, left : F32, top : F32, advance : F32 }

	## `ascent`, `descent`: the height of the font above and below the baseline in pixels, both
	## positive. `kerns`: the pairs of the request whose kerning is not 0. `pixels`: the rows of
	## the sheet from the top, with no gap between rows. Close its file after the upload.
	Sheet : { width : U32, height : U32, ascent : F32, descent : F32, glyphs : List(TextRaster.Glyph), kerns : List(TextRaster.Kern), pixels : Asset.Slice }

	## Give the font in the slice the name `family` for later requests. The file can be closed
	## after it.
	font! : Io(s), Str, Asset.Slice => Try({}, Asset.Error)
	font! = |io, family, s| {
		a = io.op!(149, 1, font_text(family, s), [])
		if (a.status == 200) Ok({}) else Err(Asset.error_of(a))
	}

	## Draw every text into one sheet. A character that the font does not have comes from a
	## fallback font of the platform.
	raster! : Io(s), TextRaster.Request => Try(TextRaster.Sheet, Asset.Error)
	raster! = |io, r| {
		a = io.op!(149, 0, request_text(r), Str.join_with(r.texts, "\u(0)").to_utf8())
		if (a.status == 200) Ok(sheet_of(a, r.ink, r.pairs)) else Err(Asset.error_of(a))
	}
}

# `boink build` (zig/boink/src/site.zig) puts text.js in the web site of an app whose wasm holds it.
mark : Str
mark = "boink:core.TextRaster.media"

font_text : Str, Asset.Slice -> Str
font_text = |family, s| "${family}\t${s.file.id.to_str()} ${Asset.text(s)}\t${mark}"

request_text : TextRaster.Request -> Str
request_text = |r| {
	ink =
		match r.ink {
			Field => "field"
			Colour => "colour"
		}
	head = "${r.family}\t${r.weight.to_str()} ${r.px.to_str()} ${r.spread.to_str()} ${ink}\t${mark}"
	if (r.pairs.is_empty()) head else "${head}\t${Str.join_with(r.pairs.map(|p| "${p.left}\u(1)${p.right}"), "\u(1)")}"
}

# The words before the first glyph, and the words of one glyph.
head_words : U64
head_words = 5

glyph_words : U64
glyph_words = 7

sheet_of : Io.Answer, [Field, Colour], List(TextRaster.Pair) -> TextRaster.Sheet
sheet_of = |a, ink, pairs| {
	word = |i| U32.from_le_bytes(a.body, 4 * i) ?? 0
	real = |i| F32.from_bits(word(i))
	(width, height) = (word(0), word(1))
	pixel_bytes =
		match ink {
			Field => 1
			Colour => 4
		}
	size = pixel_bytes * width.to_u64() * height.to_u64()
	# The words that are there bound the count.
	count = word(4).to_u64().min(((a.body.len() // 4).max(head_words) - head_words) // glyph_words)
	var $glyphs = List.with_capacity(count)
	var $i = 0.U64
	while $i < count {
		at = head_words + glyph_words * $i
		$glyphs = $glyphs.append({ x: word(at), y: word(at + 1), w: word(at + 2), h: word(at + 3), left: real(at + 4), top: real(at + 5), advance: real(at + 6) })
		$i = $i + 1
	}
	after = head_words + glyph_words * count
	var $kerns = []
	var $p = 0.U64
	for p in pairs {
		# A word that the host did not send is 0.
		advance = real(after + $p)
		if advance < 0 or advance > 0 {
			$kerns = $kerns.append({ left: p.left, right: p.right, advance })
		}
		$p = $p + 1
	}
	{ width, height, ascent: real(2), descent: real(3), glyphs: $glyphs, kerns: $kerns, pixels: Asset.whole({ id: a.num, len: size }) }
}

# ------------------------------------------------------------ tests

expect font_text("Fira Sans", Asset.whole({ id: 3, len: 90 })) == "Fira Sans\t3 0 90 90 raw\tboink:core.TextRaster.media"

request : TextRaster.Request
request = { family: "Fira Sans, serif", weight: 700, px: 48, spread: 6, ink: Field, texts: [], pairs: [] }

expect request_text(request) == "Fira Sans, serif\t700 48 6 field\tboink:core.TextRaster.media"

expect request_text({ ..request, ink: Colour }) == "Fira Sans, serif\t700 48 6 colour\tboink:core.TextRaster.media"

# A sheet of 2x3 pixels, ascent 1, descent 0.5, and the glyphs of two texts.
answer : Io.Answer
answer = {
	status: 200,
	num: 9,
	text: "",
	body: [2.U32, 3, 0x3F800000, 0x3F000000, 2, 0, 0, 1, 2, 0xBF800000, 0x3F800000, 0x40000000, 1, 0, 1, 3, 0, 0, 0x3F800000].fold([], |b, w| w.to_u64().append_le_bytes_to(b, 4) ?? []),
}

expect {
	s = sheet_of(answer, Field, [])
	s.width == 2 and s.height == 3 and s.ascent.to_bits() == 0x3F800000 and s.descent.to_bits() == 0x3F000000 and s.glyphs.map(|g| (g.x, g.y, g.w, g.h)) == [(0, 0, 1, 2), (1, 0, 1, 3)]
}

expect sheet_of(answer, Field, []).glyphs.map(|g| (g.left.to_bits(), g.top.to_bits(), g.advance.to_bits())) == [(0xBF800000, 0x3F800000, 0x40000000), (0, 0, 0x3F800000)]

# A field has one byte for each pixel, a colour sheet four.
expect sheet_of(answer, Field, []).pixels.file.id == 9 and sheet_of(answer, Field, []).pixels.len == 6 and sheet_of(answer, Colour, []).pixels.len == 24

# A count above the glyphs that are there.
expect sheet_of({ ..answer, body: answer.body.set(18, 1) ?? [] }, Field, []).glyphs.len() == 2

# A short body.
expect sheet_of({ ..answer, body: [] }, Field, []).glyphs.is_empty()

expect request_text({ ..request, pairs: [{ left: "A", right: "V" }, { left: " ", right: "T" }] }) == "Fira Sans, serif\t700 48 6 field\t${mark}\tA\u(1)V\u(1) \u(1)T"

# The words after the glyphs are the kerning of the pairs. One of 0 is left out, and so is one
# that the host did not send.
expect {
	body = [0xC0000000.U32, 0, 0x3F800000].fold(answer.body, |b, w| w.to_u64().append_le_bytes_to(b, 4) ?? [])
	pairs = [{ left: "A", right: "V" }, { left: "a", right: "b" }, { left: "T", right: "o" }, { left: "x", right: "y" }]
	kerns = sheet_of({ ..answer, body }, Field, pairs).kerns
	kerns.map(|k| (k.left, k.right, k.advance.to_bits())) == [("A", "V", 0xC0000000), ("T", "o", 0x3F800000)] and sheet_of(answer, Field, pairs).kerns.is_empty()
}
