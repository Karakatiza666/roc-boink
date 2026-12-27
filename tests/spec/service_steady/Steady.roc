import core.Io
import core.View
import core.Worker

## The steady service spec (tests/spec/specs/service_steady.scm, perf-010 T4) in the core
## vocabulary, for app.roc (web) and app_dvui.roc. `steady` keeps a list of 1000 numbers and
## sets one in place at each message; it answers the message itself. `held` is the same with a
## second holder of the list in its state, so each message copies the 8000 bytes (the copy that
## the service counters must show). #warm opens both and sends 3 messages to each; #steady and
## #held send 10 more to one of them.
Steady := [].{

	Model : { log : List(Str), steady : U64, held : U64 }

	init : {} -> Steady.Model
	init = |{}| { log: [], steady: 0, held: 0 }

	entries : List(Worker.Service)
	entries = [steady, held]

	view_of : Str, Str -> View(Steady.Model)
	view_of = |column, line|
		View.el(
			column,
			[],
			[
				button("warm", warm!),
				button("steady", |io| ten!(io, "steady", |m| m.steady)),
				button("held", |io| ten!(io, "held", |m| m.held)),
				View.el(line, [Static("id", "log")], [View.text_of(|m| Str.join_with(m.log, ", "))]),
			],
		)
}

State : { items : List(U64), alias : List(U64), steps : U64 }

# One message: one number set in place; with `hold` the state keeps a second holder of the list.
step_of : Bool -> (State, List(U8) -> (State, List(U8)))
step_of = |hold| |s, msg| {
	{ items, alias, steps } = s
	i = steps % items.len()
	next = items.set(i, steps) ?? []
	(if (hold) { items: next, alias: next, steps: steps + 1 } else { items: next, alias, steps: steps + 1 }, msg)
}

start : List(U8) -> Try(State, Str)
start = |_| Ok({ items: List.repeat(0, 1000), alias: [], steps: 0 })

steady : Worker.Service
steady = Worker.service("steady", start, step_of(Bool.False))

held : Worker.Service
held = Worker.service("held", start, step_of(Bool.True))

say! : Io(Steady.Model), Str => Try({}, [Canceled])
say! = |io, line| {
	io.write!(|m| { ..m, log: m.log.append(line) })
	Ok({})
}

# The test path: one message to the service and its answer (the message back).
call! : Io(Steady.Model), U64, List(U8) => Str
call! = |io, port, bytes| {
	a = io.op!(152, port, "", bytes)
	if a.status == 200 a.body.len().to_str() else "status ${a.status.to_str()}"
}

warm! : Io(Steady.Model) => Try({}, [Canceled])
warm! = |io|
	match (Worker.open!(io, steady, []), Worker.open!(io, held, [])) {
		(Ok(a), Ok(b)) => {
			pa = Worker.port_id(a).to_u64()
			pb = Worker.port_id(b).to_u64()
			var $out = []
			for _ in [1, 2, 3] {
				$out = $out.append(call!(io, pa, [1, 2, 3, 4])).append(call!(io, pb, [1, 2, 3, 4]))
			}
			io.write!(|m| { ..m, steady: pa, held: pb })
			say!(io, "warm: ${Str.join_with($out, " ")}")
		}
		_ => say!(io, "warm: no open")
	}

ten! : Io(Steady.Model), Str, (Steady.Model -> U64) => Try({}, [Canceled])
ten! = |io, name, port_of| {
	port = io.read!(port_of)
	var $out = []
	var $i = 0
	while $i < 10 {
		$out = $out.append(call!(io, port, [5, 6, 7, 8]))
		$i = $i + 1
	}
	say!(io, "${name}: ${Str.join_with($out, " ")}")
}

button : Str, (Io(Steady.Model) => Try({}, [Canceled])) -> View(Steady.Model)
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
