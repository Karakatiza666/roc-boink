app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, show, text]
import core.View
import core.Ctx
import core.Io
import pf.Window

# A second window 1 s after the start (GP1, tests/blitz/gpu/run.sh: the GPU that goes away
# between the first window and a later one). With the argument `both` it opens at the start.
# `soon`: it opens in the first turn. `quits`: the app exits with status 0 in the turn that
# opens it; a failure's status must win. `grows`: the first window grows to 400x300 instead
# (GR1: a resize whose swapchain fails).
Model : { second : Bool, soon : Bool, quits : Bool, grows : Bool, big : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { second: args.contains("both"), soon: args.contains("soon"), quits: args.contains("quits"), grows: args.contains("grows"), big: Bool.False }

open! : Io(Model) => Try({}, [Canceled])
open! = |io| {
	m = io.read!(|n| n)
	if !m.soon {
		io.sleep!(1000)?
	}
	if m.grows {
		io.write!(|n| { ..n, big: Bool.True })
	} else {
		io.write!(|n| { ..n, second: Bool.True })
	}
	if m.quits {
		io.exit!(0)
	}
	Ok({})
}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			Window.window([Window.title("First"), Html.attr_of("size", |m| if m.big "400x300" else "300x200")], el("p", [attr("id", "first")], [text("first")])),
			show(|m| m.second, Window.window([Window.title("Second"), Window.size(200, 100)], el("p", [attr("id", "second")], [text("second")]))),
			Html.task("open", open!),
		],
	)
