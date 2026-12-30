app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/blitz/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.View
import html.Html exposing [el]
import pf.Desktop

# `Desktop.open!` and `Desktop.notify!` on the real Blitz host (OP2; tests/blitz/real/run.sh),
# with no window (`--boink-run`) and fake `xdg-open` and `notify-send` on PATH that write down
# their arguments: each text is one argument, never an option and never read by a shell.
Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

show : Try({}, [OpenFailed(Str), NotGranted, Canceled]) -> Str
show = |r|
	match r {
		Ok(_) => "ok"
		Err(OpenFailed(why)) => "failed: ${why}"
		Err(NotGranted) => "not granted"
		Err(Canceled) => "canceled"
	}

main! : Io(Model) => Try({}, [Canceled])
main! = |io| {
	for target in ["https://a.example/?q=b c&d;$(touch x)`touch y`|z", "./-x", " -x", "--version", "--", "-", "-x"] {
		r = Desktop.open!(io, target)
		io.print!("open <${target}> ${show(r)}")
	}
	for n in [("Saved", "notes.txt"), ("--help", "-b"), ("-t", "5"), ("--", "--"), ("a; touch x", "$(touch y)")] {
		r = Desktop.notify!(io, n.0, n.1)
		io.print!("notify <${n.0}> <${n.1}> ${show(r)}")
	}
	Ok({})
}

view : View(Model)
view = el("main", [], [Html.task("main", main!)])
