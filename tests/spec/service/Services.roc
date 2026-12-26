import core.Io
import core.View
import core.Worker
import Forks
import Wide

## The services of app.roc in the core vocabulary only, for the native apps beside it:
## app_dvui.roc (tests/spec/specs/service.scm on DVUI) and app_macos.roc (the macOS Linux test
## host). Each service has a thread and a `Run` of its own (hostlib/jobs). No probe PH0.
Services := [].{

	Model : { log : List(Str) }

	init : {} -> Services.Model
	init = |{}| { log: [] }

	## `Wide.service` is not opened: it is the second forking service of roc-compiler-bugs.md bug 21
	## (as in app.roc), after `Forks.forker`.
	entries : List(Worker.Service)
	entries = [counter, boom, picky, Forks.other, Forks.forker, Wide.service]

	## The buttons and the log in a `column` element with the log in a `line` element.
	view_of : Str, Str -> View(Services.Model)
	view_of = |column, line|
		View.el(
			column,
			[],
			[
				button("count", count!),
				button("two", two!),
				button("boom", boom!),
				button("missing", missing!),
				button("picky", picky!),
				button("fork", fork!),
				View.el(line, [Static("id", "log")], [View.text_of(|m| Str.join_with(m.log, ", "))]),
			],
		)
}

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

say! : Io(Services.Model), Str => Try({}, [Canceled])
say! = |io, line| {
	io.write!(|m| { ..m, log: m.log.append(line) })
	Ok({})
}

# The test path: one message to the service and its answer.
call! : Io(Services.Model), Worker.Port, List(U8) => Try(Str, Worker.Error)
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
run! : Io(Services.Model), Str, Worker.Service, List(U8), List(List(U8)), Bool => Try({}, [Canceled])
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

count! : Io(Services.Model) => Try({}, [Canceled])
count! = |io| run!(io, "count", counter, [0, 0], [[1, 2], [3], []], Bool.True)

# Two services at once: each keeps its own state.
two! : Io(Services.Model) => Try({}, [Canceled])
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

boom! : Io(Services.Model) => Try({}, [Canceled])
boom! = |io| run!(io, "boom", boom, [], [[1], [7], [1]], Bool.False)

missing! : Io(Services.Model) => Try({}, [Canceled])
missing! = |io| run!(io, "missing", missing, [], [], Bool.False)

picky! : Io(Services.Model) => Try({}, [Canceled])
picky! = |io| run!(io, "picky", picky, [], [], Bool.False)

# A service that forks: two phases, no chunks, a crash in a chunk, the same answers as with no host.
fork! : Io(Services.Model) => Try({}, [Canceled])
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

button : Str, (Io(Services.Model) => Try({}, [Canceled])) -> View(Services.Model)
button = |id, task!|
	View.el(
		"button",
		[
			Static("id", id),
			On(
				"click",
				0,
				With(
					|s, _, _, _, ctx| {
						ctx.run!(task!)
						s
					},
				),
			),
		],
		[View.text(id)],
	)
