app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.Codec
import core.Ctx
import core.Io
import core.Template
import core.View
import core.Worker

# The memory of `core.Worker` jobs and services on the macOS platform (hostlib/jobs/heap.zig):
# tests/spec/specs/worker_memory.scm. A job or a service past its `memory_mib` is lost, and the
# heaps of jobs that end, crash or are stopped all go.
Model : { log : List(Str) }

main = App.{ init!, view, ops, jobs: [Worker.entry(grow), Worker.entry(crash_big), Worker.entry(churn)], services: [hoard] }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: [] }

mib_bytes : U64
mib_bytes = 1_048_576

# A list of `mib` MiB: its length.
grow : Worker.Job(U64, U64)
grow = Worker.job("grow", Codec.msgpack({}), Codec.msgpack({}), |mib| List.repeat(1.U8, mib * mib_bytes).len())

# A list of 1 MiB, then a crash when its length is `n`.
crash_big : Worker.Job(U64, U64)
crash_big = Worker.job(
	"crash_big",
	Codec.msgpack({}),
	Codec.msgpack({}),
	|n| {
		big = List.repeat(1.U8, mib_bytes)
		if big.len() == n {
			crash "boom with 1 MiB"
		}
		big.len()
	},
)

# Lists of 1000 bytes, one after the other, until it is stopped.
churn : Worker.Job(U64, U64)
churn = Worker.job(
	"churn",
	Codec.msgpack({}),
	Codec.msgpack({}),
	|n| {
		var $total = 0.U64
		while n == 0 or $total < n {
			$total = $total + List.repeat(1.U8, 1000).len()
		}
		$total
	},
)

# Keeps 1 MiB more for each message; answers the MiB it keeps.
hoard : Worker.Service
hoard = Worker.service(
	"hoard",
	|_| Ok([]),
	|kept, _msg| {
		next = kept.concat(List.repeat(1.U8, mib_bytes))
		(next, [(next.len() // mib_bytes).to_u8_wrap()])
	},
)

say! : Io(Model), Str => {}
say! = |io, line| io.write!(|m| { ..m, log: m.log.append(line) })

result_of : Try(U64, Worker.Error) -> Str
result_of = |r|
	match r {
		Ok(n) => n.to_str()
		Err(e) => Worker.message(e)
	}

grow! : Io(Model) => Try({}, [Canceled])
grow! = |io| {
	say!(io, "grow 64 in 8: ${result_of(Worker.ask!(io, { memory_mib: 8 }, grow, 64))}")
	say!(io, "grow 16 in 32: ${result_of(Worker.ask!(io, { memory_mib: 32 }, grow, 16))}")
	Ok({})
}

# Up to 16 messages to a service of 4 MiB: the first error.
hoard! : Io(Model) => Try({}, [Canceled])
hoard! = |io| {
	match Worker.open_with!(io, { memory_mib: 4 }, hoard, []) {
		Ok(port) => {
			var $sent = 0.U64
			var $line = "hoard: kept 16 MiB"
			while $sent < 16 {
				match Worker.call!(io, port, []) {
					Ok(_) => {
						$sent = $sent + 1
					}
					Err(e) => {
						$line = "hoard: ${Worker.message(e)}"
						$sent = 16
					}
				}
			}
			Worker.close!(io, port)
			say!(io, $line)
		}
		Err(e) => say!(io, "hoard: ${Worker.message(e)}")
	}
	Ok({})
}

# 100 jobs that crash with 1 MiB each.
crash100! : Io(Model) => Try({}, [Canceled])
crash100! = |io| {
	var $lost = 0.U64
	var $k = 0.U64
	while $k < 100 {
		match Worker.ask!(io, {}, crash_big, mib_bytes) {
			Err(Lost(_)) => {
				$lost = $lost + 1
			}
			_ => {}
		}
		$k = $k + 1
	}
	say!(io, "crash: ${$lost.to_str()} lost")
	Ok({})
}

timeout! : Io(Model) => Try({}, [Canceled])
timeout! = |io| {
	say!(io, "churn: ${result_of(Worker.ask!(io, { timeout_ms: 1000, memory_mib: 2 }, churn, 0))}")
	Ok({})
}

button : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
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

view : View(Model)
view =
	View.el(
		"vstack",
		[],
		[
			button("grow", grow!),
			button("hoard", hoard!),
			button("crash", crash100!),
			button("timeout", timeout!),
			View.el("text", [Static("id", "log")], [View.text_of(|m| Str.join_with(m.log, ", "))]),
		],
	)

# An L3 app lowers its view at run time.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)
