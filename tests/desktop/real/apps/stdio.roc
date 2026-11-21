app [Model, init!, view] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/desktop/main.roc",
}

import core.Io
import core.Ctx
import core.View
import html.Html exposing [el, text_of]

# examples/dvui/stdio.roc with an html view (tests/desktop/real,
# milestone M4); the task logic is the
# DVUI app's, unchanged.

# stdio: each line of standard input goes into the model and back to
# standard output upper-cased, while the window stays live.
Model : { lines : List(Str), eof : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { lines: [], eof: False }

stdin! : Io(Model) => Try({}, [Canceled])
stdin! = |io| {
	while True {
		match io.read_line!() {
			Ok(line) => {
				io.print!(line.with_ascii_uppercased())
				io.write!(|m| { ..m, lines: m.lines.append(line) })
			}
			Err(Eof) => {
				io.write!(|m| { ..m, eof: True })
				return Ok({})
			}
			Err(Canceled) => return Err(Canceled)
		}
	}
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			Html.task("stdin", stdin!),
			el("label", [], [text_of(|m| Str.join_with(m.lines, "\n"))]),
			el("p", [], [text_of(|m| if (m.eof) "end of input" else "")]),
		],
	)
