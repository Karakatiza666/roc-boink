app [Model, init!, view] {
	pf: platform "../../platforms/desktop/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.Io
import core.Ctx
import core.View
import dvui.Dvui

# stdio: each line of standard input goes into the model and back to
# standard output upper-cased, while the window stays live.
Model : { lines : List(Str), eof : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { lines: [], eof: Bool.False }

stdin! : Io(Model) => Try({}, [Canceled])
stdin! = |io| {
	while Bool.True {
		match io.read_line!() {
			Ok(line) => {
				io.print!(line.with_ascii_uppercased())
				io.write!(|m| { ..m, lines: m.lines.append(line) })
			}
			Err(Eof) => {
				io.write!(|m| { ..m, eof: Bool.True })
				return Ok({})
			}
			Err(Canceled) => return Err(Canceled)
		}
	}
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("stdio"), Dvui.size(400, 300)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.task("stdin", stdin!),
					lines(|m| m.lines),
					Dvui.text_of(|m| if (m.eof) "end of input" else ""),
				],
			),
		],
	)

## A list of lines, one text.
lines : (s -> List(Str)) -> View(s)
lines = |f| Dvui.label([Dvui.wrap(Words)], [Dvui.text_of(|m| Str.join_with(f(m), "\n"))])
