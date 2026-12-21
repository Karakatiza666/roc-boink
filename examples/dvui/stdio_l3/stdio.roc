app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.View
import dvui.Dvui

# stdio: each line of standard input goes into the model and back to
# standard output upper-cased, while the window stays live.
Model : { lines : List(Str), eof : Bool }

main = App.{ init!, view }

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
	Dvui.window(
		[Dvui.title("stdio"), Dvui.size(400, 300)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.task("stdin", stdin!),
					Dvui.lines(|m| m.lines),
					Dvui.text_of(|m| if (m.eof) "end of input" else ""),
				],
			),
		],
	)
