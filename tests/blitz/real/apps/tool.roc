app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/blitz/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.View
import html.Html exposing [el, text_of]

# tests/dvui/apps/tool.roc with an html view (tests/blitz/real,
# milestone M4); the task logic is the
# DVUI app's, unchanged.

# Tool mode on the real host (phase 12, `zig build dvui-test-real`): stdin lines
# echoed, then a digest (kind 16), the clock (kind 5) and `exit!(3)` (R17) while
# three other tasks still run: a ticker (a sleep loop, printing to stderr), a
# `when!` that never holds (with a defer), and one that fails at once (R12).
Model : { got : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { got: 0 }

main! : Io(Model) => Try({}, [Canceled])
main! = |io| {
	while Bool.True {
		match io.read_line!() {
			Ok(line) => {
				io.print!("got ${line}")
				io.write!(|m| { got: m.got + 1 })
			}
			Err(Eof) => break
			Err(Canceled) => return Err(Canceled)
		}
	}
	d = io.op!(16, 0, "SHA-256", "abc".to_utf8()).body
	first =
		match d {
			[a, b, c, e, ..] => "${a.to_str()},${b.to_str()},${c.to_str()},${e.to_str()}"
			_ => "short"
		}
	io.print!("sha256 ${d.len().to_str()} ${first}")
	io.print!(if (io.now!() > 1_700_000_000_000) "clock ok" else "clock wrong")
	got = io.read!(|m| m.got)
	io.print!("bye after ${got.to_str()}")
	io.exit!(3)
	# Canceled now: this line is dropped (R6).
	io.print!("after exit")
	Ok({})
}

ticker! : Io(Model) => Try({}, [Canceled])
ticker! = |io| {
	var $n = 0
	while $n < 1_000_000 {
		io.sleep!(20)?
		io.eprint!("tick")
		$n = $n + 1
	}
	Ok({})
}

never! : Io(Model) => Try({}, [Canceled])
never! = |io| {
	io.defer!(|m| m)
	_ = io.when!(|m| if (m.got >= 1000) Ok({}) else Err(NotYet))?
	Ok({})
}

fails! : Io(Model) => Try({}, [Canceled, Oops(Str)])
fails! = |_io| Err(Oops("on purpose"))

view : View(Model)
view =
	el(
		"main",
		[],
		[
			Html.task("main", main!),
			Html.task("ticker", ticker!),
			Html.task("never", never!),
			Html.task("fails", fails!),
			el("p", [], [text_of(|m| "got ${m.got.to_str()}")]),
		],
	)
