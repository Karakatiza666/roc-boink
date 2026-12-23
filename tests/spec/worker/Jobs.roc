import core.Codec
import core.Ctx
import core.Io
import core.View
import core.Worker

## The jobs of app.roc in the core vocabulary only, for the native apps beside it: app_macos.roc
## (tests/spec/specs/worker.scm and worker_stop.scm on the macOS Linux test host) and
## app_android.roc (tests/android/worker.steps on the Android recording sink). The hosts run each
## job on a job thread (hostlib/jobs). Besides the web app's jobs: a loop of 10^10 steps with a
## 1 s timeout, and a recursion that overflows its stack with no allocation (the job thread's guard).
Jobs := [].{

	Model : { log : List(Str) }

	init : {} -> Jobs.Model
	init = |{}| { log: [] }

	entries : List(Worker.Entry)
	entries = [Worker.entry(sum), Worker.entry(spin), Worker.entry(boom), Worker.entry(deep)]

	view : View(Jobs.Model)
	view = Jobs.view_of("vstack", "text")

	## The buttons and the log in a `column` element with the log in a `line` element.
	view_of : Str, Str -> View(Jobs.Model)
	view_of = |column, line|
		View.el(
			column,
			[],
			[
				button("sum", sum!),
				button("timeout", timeout!),
				button("slow", slow!),
				button("cancel", cancel!),
				button("missing", missing!),
				button("boom", boom!),
				button("deep", deep!),
				button("many", many!),
				View.el("button", [Static("id", "latest"), On("click", 0, With(|s, _, _, _, ctx| latest_run!(s, ctx, latest!)))], [View.text("latest")]),
				View.el("button", [Static("id", "stop"), On("click", 0, With(|s, _, _, _, ctx| latest_run!(s, ctx, stop_latest!)))], [View.text("stop")]),
				View.el(line, [Static("id", "log")], [View.text_of(|m| Str.join_with(m.log, ", "))]),
			],
		)
}

# Sum of 0 to n - 1, over a list the job builds: it allocates, and it is pure.
sum : Worker.Job(U64, U64)
sum = Worker.job("sum", Codec.msgpack({}), Codec.msgpack({}), |n| List.repeat(1.U64, n).fold({ i: 0.U64, s: 0.U64 }, |a, _| { i: a.i + 1, s: a.s + a.i }).s)

# Loops for `n` steps; 0 never ends. No allocation: only a stop signal ends it early.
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

# A recursion of depth `n` that is not a tail call and allocates nothing.
depth : U64 -> U64
depth = |n| if (n == 0) 0 else n - depth(n - 1)

deep : Worker.Job(U64, U64)
deep = Worker.job("deep", Codec.msgpack({}), Codec.msgpack({}), depth)

# Not in `main.jobs`.
missing : Worker.Job(U64, U64)
missing = Worker.job("missing", Codec.msgpack({}), Codec.msgpack({}), |n| n)

say! : Io(Jobs.Model), Str, Try(U64, Worker.Error) => Try({}, [Canceled])
say! = |io, name, r| {
	line = match r {
		Ok(n) => "${name}: ${n.to_str()}"
		Err(e) => "${name}: ${Worker.message(e)}"
	}
	io.write!(|m| { ..m, log: m.log.append(line) })
	Ok({})
}

sum! : Io(Jobs.Model) => Try({}, [Canceled])
sum! = |io| say!(io, "sum", Worker.ask!(io, {}, sum, 1_000_000))

timeout! : Io(Jobs.Model) => Try({}, [Canceled])
timeout! = |io| say!(io, "spin", Worker.ask!(io, { timeout_ms: 1000 }, spin, 0))

# A loop of 10^10 steps (seconds of work) with a 1 s timeout.
slow! : Io(Jobs.Model) => Try({}, [Canceled])
slow! = |io| say!(io, "slow", Worker.ask!(io, { timeout_ms: 1000 }, spin, 10_000_000_000))

cancel! : Io(Jobs.Model) => Try({}, [Canceled])
cancel! = |io|
	match Worker.submit!(io, {}, spin, 0) {
		Ok(job) => {
			io.sleep!(100)?
			Worker.cancel!(io, job)
			say!(io, "cancel", Worker.await!(io, job))
		}
		Err(e) => say!(io, "cancel", Err(e))
	}

latest! : Io(Jobs.Model) => Try({}, [Canceled])
latest! = |io| say!(io, "latest", Worker.ask!(io, {}, spin, 0))

stop_latest! : Io(Jobs.Model) => Try({}, [Canceled])
stop_latest! = |_io| Ok({})

missing! : Io(Jobs.Model) => Try({}, [Canceled])
missing! = |io| say!(io, "missing", Worker.ask!(io, {}, missing, 1))

boom! : Io(Jobs.Model) => Try({}, [Canceled])
boom! = |io| say!(io, "boom", Worker.ask!(io, {}, boom, 7))

deep! : Io(Jobs.Model) => Try({}, [Canceled])
deep! = |io| say!(io, "deep", Worker.ask!(io, {}, deep, 100_000_000))

# Six jobs at once: more than the pool has, so some wait in the queue.
many! : Io(Jobs.Model) => Try({}, [Canceled])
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

# A second click under the key "job" cancels the task that runs under it, and its job.
latest_run! : Jobs.Model, Ctx(Jobs.Model), (Io(Jobs.Model) => Try({}, [Canceled])) => Jobs.Model
latest_run! = |m, ctx, task!| {
	ctx.latest!("job", task!)
	m
}

button : Str, (Io(Jobs.Model) => Try({}, [Canceled])) -> View(Jobs.Model)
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
