app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui
import core.View
import core.Ctx

# Text entries with long values (tests/dvui/scripts/longtext.scm): DVUI's entry holds 10000
# bytes unless it gets another limit. Each button loads a long value into an entry and sets
# `want`, the text that the `input` event must send after the spec's edit; `#result` says
# "exact" when the last `input` sent it, else the two lengths.
Model : { name : Str, other : Str, notes : Str, capped : Str, last : Str, want : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", other: "", notes: "", capped: "", last: "", want: "" }

# 25000 bytes.
ascii : Str
ascii = Str.repeat("abcdefghij", 2500)

# A two, a three and a four byte character from byte 9999 on.
utf8 : Str
utf8 = Str.concat(Str.repeat("a", 9999), Str.concat("é€😀", Str.repeat("ü", 3000)))

# 2000 lines, 34000 bytes.
lines : Str
lines = Str.repeat("line of notes é\n", 2000)

size : Str -> Str
size = |s| s.count_utf8_bytes().to_str()

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Long text"), Dvui.size(480, 640)],
		[
			Dvui.column(
				[Dvui.id("page"), Dvui.gap(4), Dvui.pad(4)],
				[
					Dvui.text_input([Dvui.id("name"), Dvui.a11y("Name"), Dvui.value_of(|m| m.name), Dvui.on_input(|v, m| { ..m, name: v, last: v })]),
					Dvui.text_input([Dvui.id("other"), Dvui.a11y("Other"), Dvui.value_of(|m| m.other), Dvui.on_input(|v, m| { ..m, other: v, last: v })]),
					Dvui.text_area([Dvui.id("notes"), Dvui.a11y("Notes"), Dvui.height(Px(120)), Dvui.value_of(|m| m.notes), Dvui.on_input(|v, m| { ..m, notes: v, last: v })]),
					Dvui.text_input([Dvui.id("capped"), Dvui.a11y("Capped"), Dvui.maxlength(12000), Dvui.value_of(|m| m.capped), Dvui.on_input(|v, m| { ..m, capped: v, last: v })]),
					Dvui.button([Dvui.id("ascii"), Dvui.on_click(|m| { ..m, name: ascii, want: ascii.drop_prefix("a") })], [Dvui.text("ascii")]),
					Dvui.button([Dvui.id("utf8"), Dvui.on_click(|m| { ..m, name: utf8, want: Str.concat("x", utf8) })], [Dvui.text("utf8")]),
					Dvui.button([Dvui.id("lines"), Dvui.on_click(|m| { ..m, notes: lines, want: Str.concat(lines, "x") })], [Dvui.text("lines")]),
					Dvui.button([Dvui.id("near"), Dvui.on_click(|m| { ..m, name: Str.repeat("a", 9998), want: Str.concat(Str.repeat("a", 9998), "bcd") })], [Dvui.text("near")]),
					Dvui.button([Dvui.id("copied"), Dvui.on_click(|m| { ..m, name: utf8, other: "", want: utf8 })], [Dvui.text("copied")]),
					Dvui.button([Dvui.id("prefix"), Dvui.on_click(|m| { ..m, name: Str.concat("pre", m.name), want: Str.concat("pre", Str.concat(ascii, "z")) })], [Dvui.text("prefix")]),
					Dvui.button([Dvui.id("full"), Dvui.on_click(|m| { ..m, capped: Str.repeat("é", 11999), want: Str.concat(Str.repeat("é", 11999), "b") })], [Dvui.text("full")]),
					Dvui.label([Dvui.id("result")], [Dvui.text_of(|m| if (m.last == m.want) "exact" else "${size(m.last)} bytes, want ${size(m.want)}")]),
				],
			),
		],
	)
