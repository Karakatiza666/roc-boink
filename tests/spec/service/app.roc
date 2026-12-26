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
import Forks
import Wide
import html.Html exposing [attr, el, on_click_run, text, text_of]

# `core.Worker` services: a state kept between messages on a worker of its own. Until command
# lists post to a service, the test path is kind 152 (one message and its answer, from a task).
# tests/spec/specs/service.scm and tests/e2e/service_web.mjs drive it; `probe` and `probe_copy`
# are probe PH0 (a 16 MB state stepped 400 times, in place and with a copy each step).
Model : { log : List(Str) }

# The sum of the bytes so far; the start bytes count as their length. It answers the sum as text.
counter : Worker.Service
counter = Worker.service(
	"counter",
	|bytes| Ok(bytes.len()),
	|n, msg| {
		next = msg.fold(n, |a, b| a + b.to_u64())
		(next, next.to_str().to_utf8())
	},
)

# Answers the length of a message; crashes on the message [7].
boom : Worker.Service
boom = Worker.service(
	"boom",
	|_| Ok({}),
	|s, msg| {
		if msg == [7] {
			crash "boom in a service"
		}
		(s, msg.len().to_str().to_utf8())
	},
)

# Its start refuses empty start bytes.
picky : Worker.Service
picky = Worker.service("picky", |bytes| if (bytes.is_empty()) Err("no start bytes") else Ok({}), |s, msg| (s, msg))

# Not in `main.services`.
missing : Worker.Service
missing = Worker.service("missing", |_| Ok({}), |s, msg| (s, msg))

Probe : { items : List(U64), alias : List(U64), steps : U64 }

# One step of probe PH0: one item set. With `hold`, the state keeps a second reference to the
# list, so the next set copies the 16 MB (the control).
probe_step : Bool -> (Probe, List(U8) -> (Probe, List(U8)))
probe_step = |hold| |s, _msg| {
	{ items, alias, steps } = s
	i = steps % items.len()
	v = items.get(i) ?? 0
	next = items.set(i, v + 1) ?? []
	(if (hold) { items: next, alias: next, steps: steps + 1 } else { items: next, alias, steps: steps + 1 }, (steps + 1).to_str().to_utf8())
}

probe_start : List(U8) -> Try(Probe, Str)
probe_start = |_| Ok({ items: List.repeat(0, 2_000_000), alias: [], steps: 0 })

probe : Worker.Service
probe = Worker.service("probe", probe_start, probe_step(Bool.False))

probe_copy : Worker.Service
probe_copy = Worker.service("probe_copy", probe_start, probe_step(Bool.True))

# `Wide.service` (not opened here) has kernels of other context types than those of `Forks`. Listed
# after `Forks.forker`, it made the pinned Roc run a Wide kernel for a Forks fork before the Box in
# `Worker.Kernel` (docs/gpu/roc-compiler-bugs.md, bug 21): the "fork" answers then go wrong.
main = App.{ init!, view, services: [counter, boom, picky, probe, probe_copy, Forks.other, Forks.forker, Wide.service] }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { log: [] }

say! : Io(Model), Str => Try({}, [Canceled])
say! = |io, line| {
	io.write!(|m| { ..m, log: m.log.append(line) })
	Ok({})
}

# The test path: one message to the service and its answer.
call! : Io(Model), Worker.Port, List(U8) => Try(Str, Worker.Error)
call! = |io, port, bytes| {
	a = io.op!(152, Worker.port_id(port).to_u64(), "", bytes)
	if a.status == 200 {
		Ok(Str.from_utf8(a.body) ?? "?")
	} else if a.status == 11 {
		Err(Lost(a.text))
	} else {
		Err(Refused)
	}
}

shown : Try(Str, Worker.Error) -> Str
shown = |r|
	match r {
		Ok(s) => s
		Err(e) => Worker.message(e)
	}

# Opens `s`, sends each message, logs "NAME: answer, answer, ...", and closes it.
run! : Io(Model), Str, Worker.Service, List(U8), List(List(U8)), Bool => Try({}, [Canceled])
run! = |io, name, s, start, msgs, close|
	match Worker.open!(io, s, start) {
		Ok(port) => {
			var $out = []
			for msg in msgs {
				$out = $out.append(shown(call!(io, port, msg)))
			}
			if close {
				Worker.close!(io, port)
				# A message after the close is refused.
				$out = $out.append(shown(call!(io, port, [1])))
			}
			say!(io, "${name}: ${Str.join_with($out, " ")}")
		}
		Err(e) => say!(io, "${name}: ${Worker.message(e)}")
	}

count! : Io(Model) => Try({}, [Canceled])
count! = |io| run!(io, "count", counter, [0, 0], [[1, 2], [3], []], Bool.True)

# Two services at once: each keeps its own state.
two! : Io(Model) => Try({}, [Canceled])
two! = |io|
	match (Worker.open!(io, counter, []), Worker.open!(io, counter, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0])) {
		(Ok(a), Ok(b)) => {
			a1 = shown(call!(io, a, [1]))
			b1 = shown(call!(io, b, [1]))
			a2 = shown(call!(io, a, [1]))
			Worker.close!(io, a)
			b2 = shown(call!(io, b, [1]))
			Worker.close!(io, b)
			say!(io, "two: ${a1} ${b1} ${a2} ${b2}")
		}
		_ => say!(io, "two: no open")
	}

boom! : Io(Model) => Try({}, [Canceled])
boom! = |io| run!(io, "boom", boom, [], [[1], [7], [1]], Bool.False)

missing! : Io(Model) => Try({}, [Canceled])
missing! = |io| run!(io, "missing", missing, [], [], Bool.False)

picky! : Io(Model) => Try({}, [Canceled])
picky! = |io| run!(io, "picky", picky, [], [], Bool.False)

# Probe PH0: 400 steps of a 16 MB state.
probe_of! : Io(Model), Str, Worker.Service => Try({}, [Canceled])
probe_of! = |io, name, s|
	match Worker.open!(io, s, []) {
		Ok(port) => {
			var $last = ""
			var $i = 0
			while $i < 400 {
				$last = shown(call!(io, port, []))
				$i = $i + 1
			}
			Worker.close!(io, port)
			say!(io, "${name}: ${$last}")
		}
		Err(e) => say!(io, "${name}: ${Worker.message(e)}")
	}

probe! : Io(Model) => Try({}, [Canceled])
probe! = |io| probe_of!(io, "probe", probe)

probe_copy! : Io(Model) => Try({}, [Canceled])
probe_copy! = |io| probe_of!(io, "probe_copy", probe_copy)

# A service that forks: two phases, no chunks, a crash in a chunk, the same answers as with no host.
fork! : Io(Model) => Try({}, [Canceled])
fork! = |io|
	match Worker.open!(io, Forks.forker, []) {
		Ok(port) => {
			var $out = []
			for msg in Forks.messages {
				$out = $out.append(shown(call!(io, port, msg)))
			}
			say!(io, "fork: ${Str.join_with($out, " ")} ${Forks.same($out)}")
		}
		Err(e) => say!(io, "fork: ${Worker.message(e)}")
	}

button : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
button = |id, task!| el("button", [attr("id", id), on_click_run(|m| m, task!)], [text(id)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			button("count", count!),
			button("two", two!),
			button("boom", boom!),
			button("missing", missing!),
			button("picky", picky!),
			button("probe", probe!),
			button("probe_copy", probe_copy!),
			button("fork", fork!),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, ", "))]),
		],
	)
