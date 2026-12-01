app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import html.Html exposing [attr, el, show, text]
import core.View
import core.Ctx
import core.Io
import pf.Window

# A second window 1 s after the start (GP1, tests/blitz/gpu/run.sh: the GPU that goes away
# between the first window and a later one). With the argument `both` it opens at the start.
# `soon`: it opens in the first turn. `quits`: the app exits with status 0 in the turn that
# opens it; a failure's status must win.
Model : { second : Bool, soon : Bool, quits : Bool }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { second: args.contains("both"), soon: args.contains("soon"), quits: args.contains("quits") }

open! : Io(Model) => Try({}, [Canceled])
open! = |io| {
	m = io.read!(|n| n)
	if !m.soon {
		io.sleep!(1000)?
	}
	io.write!(|n| { ..n, second: Bool.True })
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
			Window.window([Window.title("First"), Window.size(300, 200)], el("p", [attr("id", "first")], [text("first")])),
			show(|m| m.second, Window.window([Window.title("Second"), Window.size(200, 100)], el("p", [attr("id", "second")], [text("second")]))),
			Html.task("open", open!),
		],
	)
