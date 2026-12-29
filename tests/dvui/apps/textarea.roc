app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import core.View
import core.Ctx

# Two text areas with one text (tests/dvui/scripts/textarea.scm): `code` keeps its long lines
# whole (`Dvui.wrap(Clip)`), `notes` breaks them. `#result` says where the text differs from
# the loaded text: the line and the byte in it, both from 0. `#line` is the line alone.
Model : { text : Str, before : Str, big : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { text: "", before: "", big: Bool.False }

# A first line of 600 bytes, wider than both areas.
long_line : Str
long_line = Str.concat(Str.repeat("word ", 120), "\nsecond\nthird")

# 1,250 lines, 50,000 bytes.
file : Str
file = Str.repeat("a line of a file with forty bytes in it\n", 1250)

load : Model, Str -> Model
load = |m, text| { ..m, text, before: text }

edited : Model, Str -> Model
edited = |m, text| { ..m, text }

# The place of the first byte that differs.
place : Str, Str -> { line : U64, byte : U64 }
place = |old, new| {
	olds = old.split_on("\n")
	news = new.split_on("\n")
	line = olds.map2(news, |a, b| a == b).find_first_index(|same| !same) ?? 0
	a = (olds.get(line) ?? "").to_utf8()
	b = (news.get(line) ?? "").to_utf8()
	{ line, byte: a.map2(b, |x, y| x == y).find_first_index(|same| !same) ?? U64.min(a.len(), b.len()) }
}

result : Model -> Str
result = |m|
	if m.text == m.before {
		"no edit"
	} else {
		p = place(m.before, m.text)
		"${m.text.count_utf8_bytes().to_str()} bytes, line ${p.line.to_str()} byte ${p.byte.to_str()}"
	}

edited_line : Model -> Str
edited_line = |m| if (m.text == m.before) "no edit" else "line ${place(m.before, m.text).line.to_str()}"

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Text areas"), Dvui.size(480, 640)],
		[
			Dvui.column(
				[Dvui.id("page"), Dvui.gap(4), Dvui.pad(4)],
				[
					Dvui.text_area([Dvui.id("code"), Dvui.a11y("Code"), Dvui.wrap(Clip), Dvui.font_family(Mono), Dvui.height(Px(240)), Dvui.width(Px(400)), Dvui.value_of(|m| m.text), Dvui.on_input(|v, m| edited(m, v))]),
					Dvui.text_area([Dvui.id("notes"), Dvui.a11y("Notes"), Dvui.height(Px(120)), Dvui.width(Px(400)), Dvui.value_of(|m| m.text), Dvui.on_input(|v, m| edited(m, v))]),
					Dvui.button([Dvui.id("long"), Dvui.on_click(|m| load(m, long_line))], [Dvui.text("long")]),
					Dvui.button([Dvui.id("file"), Dvui.on_click(|m| load(m, file))], [Dvui.text("file")]),
					Dvui.button([Dvui.id("prefix"), Dvui.on_click(|m| load(m, Str.concat("one\ntwo\n", m.text)))], [Dvui.text("prefix")]),
					Dvui.label([Dvui.id("line")], [Dvui.text_of(edited_line)]),
					Dvui.label([Dvui.id("result")], [Dvui.text_of(result)]),
				],
			),
		],
	)
