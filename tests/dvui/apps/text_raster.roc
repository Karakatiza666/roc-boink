app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Asset
import core.Ctx
import core.Io
import core.TextRaster
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# tests/dvui/specs/text_raster.scm: `TextRaster` on DVUI, with the kerning of the system's fonts.
# What it checks does not depend on the version of a font. tests/spec/specs/text_web.mjs checks the
# pixels of the web.
Model : { log : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: "" }

# The two characters of each pair are also the texts 0 to 2, and the pair as one word is the texts
# 3 to 5.
request : TextRaster.Request
request = {
	family: "DejaVu Sans, sans-serif",
	weight: 400,
	px: 64,
	spread: 4,
	ink: Field,
	texts: ["A", "V", "T", "AV", "To", "oo", "o", " "],
	pairs: [{ left: "A", right: "V" }, { left: "T", right: "o" }, { left: "o", right: "o" }],
}

near : F32, F32 -> Bool
near = |a, b| a - b < 0.05 and b - a < 0.05

apart : TextRaster.Glyph, TextRaster.Glyph -> Bool
apart = |a, b| a.w == 0 or b.w == 0 or a.x + a.w <= b.x or b.x + b.w <= a.x or a.y + a.h <= b.y or b.y + b.h <= a.y

draw! : Io(Model) => Try(Str, Str)
draw! = |io| {
	s = TextRaster.raster!(io, request).map_err(Asset.message)?
	bytes = Asset.bytes!(io, s.pixels).map_err(Asset.message)?
	Asset.close!(io, s.pixels.file)
	advance = |i| (s.glyphs.get(i) ?? { x: 0, y: 0, w: 0, h: 0, left: 0, top: 0, advance: 0 }).advance
	kern = |l, r| s.kerns.fold(0.F32, |sum, k| if (k.left == l and k.right == r) k.advance else sum)
	inside = s.glyphs.all(|g| g.x + g.w <= s.width and g.y + g.h <= s.height)
	no_overlap = s.glyphs.map_with_index(|g, i| (g, i)).all(|(g, i)| s.glyphs.drop_first(i + 1).all(|o| apart(g, o)))
	yes = |b| if (b) "yes" else "no"
	Ok(
		Str.join_with(
			[
				"glyphs ${s.glyphs.len().to_str()}",
				"boxes ${yes(inside and no_overlap)}",
				"pixels ${yes(bytes.len() == s.width.to_u64() * s.height.to_u64())}",
				"height ${yes(s.ascent > 0 and s.descent > 0)}",
				"closer ${yes(kern("A", "V") < -1 and kern("T", "o") < -1)}",
				"oo ${yes(near(kern("o", "o"), 0))}",
				"words ${yes(near(advance(3), advance(0) + advance(1) + kern("A", "V")) and near(advance(4), advance(2) + advance(6) + kern("T", "o")))}",
				"space ${yes((s.glyphs.get(7) ?? { x: 0, y: 0, w: 1, h: 0, left: 0, top: 0, advance: 0 }).w == 0 and advance(7) > 5)}",
			],
			", ",
		),
	)
}

bad! : Io(Model) => Try(Str, Str)
bad! = |io| {
	tag = |r|
		match r {
			Ok(_) => "ok"
			Err(Invalid(_)) => "invalid"
			Err(e) => Asset.message(e)
		}
	family = tag(TextRaster.raster!(io, { ..request, family: "a, , b" }))
	size = tag(TextRaster.raster!(io, { ..request, px: 0 }))
	large = tag(TextRaster.raster!(io, { ..request, px: 8000, texts: ["WWWW"], pairs: [] }))
	Ok("family ${family}, px ${size}, large ${large}")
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
							line = match f!(io) {
								Ok(done) => done
								Err(why) => "failed: ${why}"
							}
							io.write!(|now| { ..now, log: line })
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
view = el("column", [], [run_button("draw", draw!), run_button("bad", bad!), el("label", [attr("id", "log")], [text_of(|m| m.log)])])
