app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Io
import core.View
import core.Worker
import Wide
import html.Html exposing [attr, el, on_click_run, text, text_of]

# The web fork pool (www/jobs.js, docs/design/perf/worker-fork-join.md 8): tests/e2e/fork_web.mjs
# drives it. `wide` runs the messages of Wide.roc and compares the answers with the sequential
# path; `slow` starts a long fork and `shut` closes its port while it runs. An app of its own, so
# that the pool tests need no other service. (Before the Box in `Worker.Kernel`, Wide and Forks
# in one `main` mixed up their kernels on the pinned Roc: roc-compiler-bugs.md bug 21. app.roc
# now lists both.)
Model : { log : List(Str), port : U64 }

main = App.{ init!, view, services: [Wide.service] }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { log: [], port: 0 }

say! : Io(Model), Str => Try({}, [Canceled])
say! = |io, line| {
	io.write!(|m| { ..m, log: m.log.append(line) })
	Ok({})
}

# The test path: one message to the service and its answer (kind 152).
call! : Io(Model), Worker.Port, List(U8) => Str
call! = |io, port, bytes| {
	a = io.op!(152, Worker.port_id(port).to_u64(), "", bytes)
	if a.status == 200 {
		Str.from_utf8(a.body) ?? "?"
	} else if a.status == 11 {
		Worker.message(Lost(a.text))
	} else {
		Worker.message(Refused)
	}
}

wide! : Io(Model) => Try({}, [Canceled])
wide! = |io|
	match Worker.open!(io, Wide.service, []) {
		Ok(port) => {
			var $out = []
			for msg in Wide.messages {
				$out = $out.append(call!(io, port, msg))
			}
			Worker.close!(io, port)
			say!(io, "wide: ${Str.join_with($out, " ")} ${Wide.same($out)}")
		}
		Err(e) => say!(io, "wide: ${Worker.message(e)}")
	}

slow! : Io(Model) => Try({}, [Canceled])
slow! = |io|
	match Worker.open!(io, Wide.service, []) {
		Ok(port) => {
			io.write!(|m| { ..m, port: Worker.port_id(port).to_u64() })
			_ = say!(io, "slow: open")
			say!(io, "slow: ${call!(io, port, [9, 255, 255])}")
		}
		Err(e) => say!(io, "slow: ${Worker.message(e)}")
	}

shut! : Io(Model) => Try({}, [Canceled])
shut! = |io| {
	port = io.read!(|m| m.port)
	_ = io.op!(151, port, "", [])
	say!(io, "shut")
}

button : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
button = |id, task!| el("button", [attr("id", id), on_click_run(|m| m, task!)], [text(id)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			button("wide", wide!),
			button("slow", slow!),
			button("shut", shut!),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, ", "))]),
		],
	)
