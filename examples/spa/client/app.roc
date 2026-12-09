app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, text, text_of]
import core.View
import core.Ctx

# The client of the served SPA example (docs/BOINK_CONSOLIDATE.md DP3): a counter that shows
# the path it was opened at. The server answers every path with no file extension with the
# same index.html (a deep link); www/boot.js passes `location.pathname` as the flags, so
# `#path` shows which link the browser opened. scripts/spa.sh build builds it in the release
# flavor.
Model : { path : Str, count : I64 }

## The model of the flags, the browser's `location.pathname` (an empty string is `/`).
start : Str -> Model
start = |flags| { path: if flags == "" "/" else flags, count: 0 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| start(flags)

view : View(Model)
view =
	el(
		"main",
		[attr("id", "spa")],
		[
			el("p", [attr("id", "path")], [text_of(|m| m.path)]),
			el("button", [attr("id", "inc"), on_click(|m| { ..m, count: m.count + 1 })], [text("+")]),
			el("span", [attr("id", "count")], [text_of(|m| m.count.to_str())]),
		],
	)

expect start("/a/b") == { path: "/a/b", count: 0 }
expect start("") == { path: "/", count: 0 }
