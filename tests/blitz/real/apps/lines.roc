app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/blitz/main.roc",
}

import core.App
import core.Io
import core.Http
import core.Ctx
import core.View
import html.Html exposing [el, text_of]
import pf.Task

# examples/dvui/lines_l3/lines.roc with an html view (tests/blitz/real,
# milestone M4); the task logic is the
# DVUI app's, unchanged.

# Tool mode: the same sliding window (Rust's `buffered(8)`),
# with a flat `await!` and an `exit!` when the input is done.
Model : { read : U64, done : U64, failed : U64, last : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { read: 0, done: 0, failed: 0, last: "" }

window : U64
window = 8

one! : Io(Model), Str => Try(Str, [Canceled])
one! = |io, url| {
	r = Http.get(url).send!(io, Http.response)
	io.write!(|m| { ..m, done: m.done + 1, failed: if (r.is_ok()) m.failed else m.failed + 1 })
	match r {
		Ok(res) => Ok("${res.status.to_str()} ${url}")
		Err(Canceled) => Err(Canceled)
		Err(HttpErr(e)) => Ok("ERR ${url} ${Str.inspect(e)}")
	}
}

main_task! : Io(Model) => Try({}, [Canceled])
main_task! = |io| {
	var $flight = []
	var $more = True
	while $more or !$flight.is_empty() {
		# Print the oldest when the window is full or the input is done.
		if $flight.len() >= window or !$more {
			match $flight {
				[oldest, .. as rest] => {
					io.print!(oldest.await!()?)
					$flight = rest
				}
				[] => {}
			}
		} else {
			match io.read_line!() {
				Ok(line) if line.trim() == "" => {}
				Ok(line) => {
					$flight = $flight.append(Task.spawn!(io, |c| one!(c, line.trim())))
					io.write!(|m| { ..m, read: m.read + 1, last: line })
				}
				Err(Eof) => {
					$more = False
				}
				Err(Canceled) => return Err(Canceled)
			}
		}
	}
	io.exit!(0)
	Ok({})
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			Html.task("stdin", main_task!),
			el("p", [], [text_of(|m| "read ${m.read.to_str()}, done ${m.done.to_str()}, failed ${m.failed.to_str()}")]),
			el("p", [], [text_of(|m| "last: ${m.last}")]),
		],
	)
