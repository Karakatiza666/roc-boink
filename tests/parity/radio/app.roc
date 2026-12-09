app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# KB8: radio button groups by the keyboard (tests/parity/specs/radio_keys.scm), one app on the
# web and Blitz hosts. Each radio button, and the checkbox, logs its `click`, `input` and
# `change` with the event data; `#clear` empties the log. Groups: `g` (none checked), `h` (`h2` checked), two radio
# buttons with no name, `g` again in a form (another group), `k` with a disabled radio button,
# `solo` alone in its group, the checkbox `cb`, and a tall block after it so the page scrolls.
# RC1 (tests/parity/specs/radio_checked_click.scm) clicks `h2` (checked from the start), `r1`
# and `cb`.
Model : { log : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: "" }

add = |m, entry| { log: if (m.log == "") entry else "${m.log} ${entry}" }

control = |kind, id, attrs|
	el(
		"input",
		[
			attr("type", kind),
			attr("id", id),
			Html.on_click(|m| add(m, "${id}.click")),
			Html.on("input", |v, m| add(m, "${id}.input(${v})")),
			Html.on("change", |v, m| add(m, "${id}.change(${v})")),
		].concat(attrs),
		[],
	)

radio = |id, attrs| control("radio", id, attrs)

button = |id| el("button", [attr("id", id)], [text(id)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("button", [attr("id", "clear"), Html.on_click(|_| { log: "" })], [text("clear")]),
			el("p", [attr("id", "log")], [text_of(|m| if (m.log == "") "none" else m.log)]),
			button("a"),
			radio("r1", [attr("name", "g")]),
			radio("r2", [attr("name", "g")]),
			radio("r3", [attr("name", "g")]),
			button("m"),
			radio("h1", [attr("name", "h")]),
			radio("h2", [attr("name", "h"), Html.bool_of("checked", |_| Bool.True)]),
			radio("h3", [attr("name", "h")]),
			radio("u1", []),
			radio("u2", []),
			el("form", [attr("id", "f")], [radio("s1", [attr("name", "g")]), radio("s2", [attr("name", "g")])]),
			radio("k1", [attr("name", "k")]),
			radio("k2", [attr("name", "k"), attr("disabled", "")]),
			radio("k3", [attr("name", "k")]),
			button("z"),
			radio("solo", [attr("name", "solo")]),
			control("checkbox", "cb", []),
			el("div", [attr("style", "height: 2000px")], []),
		],
	)
