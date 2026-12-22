app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.Codec
import core.Ctx
import core.Io
import core.View
import core.Worker
import html.Html exposing [attr, el, on_click_run, text, text_of]

# `core.Worker` (docs/design/gpu-worker-design.md 7, spike S1 of 10.2): a job that sums a large
# list, a job that loops past its timeout, a canceled job, a name `main` does not list, a
# crashing job. tests/spec/specs/worker.scm and tests/e2e/worker_web.mjs drive it.
Model : { log : List(Str), ticks : U64, kept : Str }

# Sum of 0 to n - 1, over a list the job builds: it allocates, and it is pure.
sum : Worker.Job(U64, U64)
sum = Worker.job("sum", Codec.msgpack({}), Codec.msgpack({}), |n| List.repeat(1.U64, n).fold({ i: 0.U64, s: 0.U64 }, |a, _| { i: a.i + 1, s: a.s + a.i }).s)

# Loops for `n` steps; 0 never ends. It reads a list so the loop cannot be removed.
spin : Worker.Job(U64, U64)
spin = Worker.job(
	"spin",
	Codec.msgpack({}),
	Codec.msgpack({}),
	|n| {
		var $i = 0.U64
		var $acc = 0.U64
		while n == 0 or $i < n {
			$acc = $acc.bitwise_xor($i)
			$i = $i + 1
		}
		$acc
	},
)

boom : Worker.Job(U64, U64)
boom = Worker.job(
	"boom",
	Codec.msgpack({}),
	Codec.msgpack({}),
	|n| {
		if n == 7 {
			crash "boom in a job"
		}
		n
	},
)

# Not in `main.jobs`.
missing : Worker.Job(U64, U64)
missing = Worker.job("missing", Codec.msgpack({}), Codec.msgpack({}), |n| n)

main = App.{ init!, view, jobs: [Worker.entry(sum), Worker.entry(spin), Worker.entry(boom)] }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { log: [], ticks: 0, kept: "" }

say! : Io(Model), Str, Try(U64, Worker.Error) => Try({}, [Canceled])
say! = |io, name, r| {
	line = match r {
		Ok(n) => "${name}: ${n.to_str()}"
		Err(e) => "${name}: ${Worker.message(e)}"
	}
	io.write!(|m| { ..m, log: m.log.append(line) })
	Ok({})
}

sum! : Io(Model) => Try({}, [Canceled])
sum! = |io| say!(io, "sum", Worker.ask!(io, {}, sum, 1_000_000))

timeout! : Io(Model) => Try({}, [Canceled])
timeout! = |io| say!(io, "spin", Worker.ask!(io, { timeout_ms: 1000 }, spin, 0))

cancel! : Io(Model) => Try({}, [Canceled])
cancel! = |io|
	match Worker.submit!(io, {}, spin, 0) {
		Ok(job) => {
			io.sleep!(100)?
			Worker.cancel!(io, job)
			say!(io, "cancel", Worker.await!(io, job))
		}
		Err(e) => say!(io, "cancel", Err(e))
	}

# `on_cancel: Finish`: the canceled job runs to its end on its worker.
finish! : Io(Model) => Try({}, [Canceled])
finish! = |io|
	match Worker.submit!(io, { on_cancel: Finish }, spin, 100_000_000) {
		Ok(job) => {
			io.sleep!(20)?
			Worker.cancel!(io, job)
			say!(io, "finish", Worker.await!(io, job))
		}
		Err(e) => say!(io, "finish", Err(e))
	}

# A second click under the same key cancels the first task, and its job with it.
latest! : Io(Model) => Try({}, [Canceled])
latest! = |io| say!(io, "latest", Worker.ask!(io, {}, spin, 0))

stop_latest! : Io(Model) => Try({}, [Canceled])
stop_latest! = |_io| Ok({})

missing! : Io(Model) => Try({}, [Canceled])
missing! = |io| say!(io, "missing", Worker.ask!(io, {}, missing, 1))

boom! : Io(Model) => Try({}, [Canceled])
boom! = |io| say!(io, "boom", Worker.ask!(io, {}, boom, 7))

# Six jobs at once: more than the pool has, so some wait in the queue.
many! : Io(Model) => Try({}, [Canceled])
many! = |io| {
	var $jobs = []
	for n in [10.U64, 20, 30, 40, 50, 60] {
		match Worker.submit!(io, {}, sum, n) {
			Ok(job) => {
				$jobs = $jobs.append(job)
			}
			Err(e) => say!(io, "many", Err(e))?
		}
	}
	for job in $jobs {
		say!(io, "many", Worker.await!(io, job))?
	}
	Ok({})
}

button : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
button = |id, task!| el("button", [attr("id", id), on_click_run(|m| m, task!)], [text(id)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			button("sum", sum!),
			button("timeout", timeout!),
			button("cancel", cancel!),
			button("finish", finish!),
			button("missing", missing!),
			button("boom", boom!),
			button("many", many!),
			el("button", [attr("id", "latest"), Html.on_click_latest("job", |m| m, latest!)], [text("latest")]),
			el("button", [attr("id", "stop"), Html.on_click_latest("job", |m| m, stop_latest!)], [text("stop")]),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, ", "))]),
		],
	)
