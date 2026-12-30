app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [el, text_of]
import core.Ctx
import core.Io
import core.Process
import core.View

# A web app that starts a process: the web has none, so `boink build` refuses it (grants.zig).
Model : { out : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.run!(git!)
	{ out: "" }
}

git! : Io(Model) => Try({}, [Canceled])
git! = |io| {
	_ = Process.run!(io, { program: "git", args: ["log"] })
	Ok({})
}

view : View(Model)
view = el("p", [], [text_of(|m| m.out)])
