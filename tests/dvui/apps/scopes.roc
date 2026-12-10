app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui
import core.View
import core.Ctx
import core.Io
import core.Lens
import pf.Task

# Scheduler II edge cases (phase 11, tests/dvui/sched/scopes.scm and
# crash.txt): spawn and await (twice), a scope that ends with an unawaited child,
# `Task.scope!` with a defer, `all!` (in order; the first error cancels the
# others), `race!` (losers canceled), `timeout!`, a cancel that cascades to
# grandchildren (their defers apply), `max_tasks`; then the crash cases: a
# `crash` in a child (the tree is abandoned up to its root, siblings canceled,
# defers applied, other tasks go on), a `crash` inside a write, a stack
# overflow, and the watchdog (a canceled task that keeps waiting, a task that
# never waits), and a crash in one `each` row's task (the other rows run on, the
# row's defer marks it stopped). Every case writes lines into `log`.
Job : { name : Str, status : Str }

Model : { log : List(Str), depth : U64, jobs : List(Job) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: [], depth: 100_000_000, jobs: [] }

jobs_lens : Lens(Model, List(Job))
jobs_lens = Lens.new(|m| m.jobs, |m, f| { ..m, jobs: f(m.jobs) })

## A row's task (its `Io` is the row). The row named "bad" crashes; its defer
## turns it "stopped" however the task ends.
job! : Io(Job) => Try({}, [Canceled])
job! = |io| {
	io.defer!(|j| if j.status == "running" { ..j, status: "stopped" } else j)
	io.sleep!(10)?
	name = io.read!(|j| j.name)
	if name == "bad" {
		boom("boom in a row")?
	}
	io.sleep!(10)?
	io.write!(|j| { ..j, status: "done" })
	Ok({})
}

job_view : View(Job)
job_view =
	Dvui.row(
		[Dvui.class("job")],
		[
			Dvui.text_of(|j| "${j.name} ${j.status}"),
			Dvui.show(|j| j.status == "running", Dvui.task("job", job!)),
		],
	)

say! : Io(Model), Str => {}
say! = |io, s| io.write!(|m| { ..m, log: m.log.append(s) })

later! : Io(Model), Str => {}
later! = |io, s| io.defer!(|m| { ..m, log: m.log.append(s) })

nap! : Io(Model), U64, Str => Try(Str, [Canceled])
nap! = |io, ms, s| {
	io.sleep!(ms)?
	Ok(s)
}

spawn_await! : Io(Model) => Try({}, [Canceled])
spawn_await! = |io| {
	a = Task.spawn!(io, |c| nap!(c, 20, "a"))
	b = Task.spawn!(io, |c| nap!(c, 10, "b"))
	x = a.await!()?
	y = b.await!()?
	z = a.await!()?
	say!(io, "await ${x}${y}${z}")
	Ok({})
}

unawaited! : Io(Model) => Try({}, [Canceled])
unawaited! = |io| {
	_ = Task.spawn!(
		io,
		|c| {
			later!(c, "orphan defer")
			c.sleep!(100)?
			say!(c, "late")
			Ok({})
		},
	)
	say!(io, "body done")
	Ok({})
}

scoped! : Io(Model) => Try({}, [Canceled])
scoped! = |io| {
	r = Task.scope!(
		io,
		|c| {
			later!(c, "scope defer")
			_ = Task.spawn!(
				c,
				|d| {
					d.sleep!(100)?
					say!(d, "never")
					Ok({})
				},
			)
			"inner"
		},
	)
	say!(io, "after ${r}")
	Ok({})
}

all_ok! : Io(Model) => Try({}, [Canceled])
all_ok! = |io| {
	r = Task.all!(io, [|c| nap!(c, 20, "x"), |c| nap!(c, 10, "y"), |c| nap!(c, 0, "z")])?
	say!(io, "all ${Str.join_with(r, ",")}")
	Ok({})
}

all_err! : Io(Model) => Try({}, [Canceled])
all_err! = |io| {
	r =
		Task.all!(
			io,
			[
				|c| {
					c.sleep!(10)?
					Err(Boom)
				},
				|c| {
					c.sleep!(100)?
					say!(c, "never")
					Ok(1.U64)
				},
				|c| {
					later!(c, "sibling defer")
					c.sleep!(100)?
					Ok(2.U64)
				},
			],
		)
	text =
		match r {
			Ok(_) => "ok"
			Err(Boom) => "Boom"
			Err(Canceled) => return Err(Canceled)
		}
	say!(io, "all ${text}")
	Ok({})
}

race_it! : Io(Model) => Try({}, [Canceled])
race_it! = |io| {
	r =
		Task.race!(
			io,
			[
				|c| {
					v = nap!(c, 30, "slow")?
					say!(c, "slow wrote")
					Ok(v)
				},
				|c| nap!(c, 10, "fast"),
			],
		)?
	say!(io, "race ${r}")
	Ok({})
}

timeouts! : Io(Model) => Try({}, [Canceled])
timeouts! = |io| {
	t1 =
		Task.timeout!(
			io,
			50,
			|c| {
				c.sleep!(100)?
				Ok("done")
			},
		)
	t2 = Task.timeout!(io, 50, |c| nap!(c, 10, "quick"))
	show = |t|
		match t {
			Ok(s) => s
			Err(TimedOut) => "timed out"
			Err(Canceled) => "canceled"
		}
	say!(io, "timeout ${show(t1)} ${show(t2)}")
	Ok({})
}

## A tree three deep; "Stop tree" cancels its root by key: the cancel cascades.
tree! : Io(Model) => Try({}, [Canceled])
tree! = |io| {
	later!(io, "root defer")
	a = Task.spawn!(
		io,
		|c| {
			later!(c, "child defer")
			_ = Task.spawn!(
				c,
				|d| {
					later!(d, "grandchild defer")
					d.sleep!(1000)?
					Ok({})
				},
			)
			c.sleep!(1000)?
			Ok({})
		},
	)
	a.await!()?
	say!(io, "tree done")
	Ok({})
}

## Five children at once; with `max_tasks 3` two start, the others are refused
## (canceled at once), so `all!` gives `Canceled`.
many! : Io(Model) => Try({}, [Canceled])
many! = |io| {
	r = Task.all!(io, [|c| nap!(c, 10, "1"), |c| nap!(c, 10, "2"), |c| nap!(c, 10, "3"), |c| nap!(c, 10, "4"), |c| nap!(c, 10, "5")])
	text =
		match r {
			Ok(l) => Str.join_with(l, "")
			Err(Canceled) => "canceled"
		}
	io.defer!(|m| { ..m, log: m.log.append("many ${text}") })
	Ok({})
}

boom : Str -> Try({}, [Canceled])
boom = |why| crash why

## A child crashes: the tree is abandoned up to this root (R14).
crashy! : Io(Model) => Try({}, [Canceled])
crashy! = |io| {
	later!(io, "crash root defer")
	_ = Task.spawn!(
		io,
		|c| {
			later!(c, "sibling defer")
			c.sleep!(1000)?
			Ok({})
		},
	)
	b = Task.spawn!(
		io,
		|c| {
			c.sleep!(10)?
			boom("boom in a child")
		},
	)
	b.await!()?
	say!(io, "never")
	Ok({})
}

bystander! : Io(Model) => Try({}, [Canceled])
bystander! = |io| {
	io.sleep!(50)?
	say!(io, "bystander")
	Ok({})
}

bad_write! : Io(Model) => Try({}, [Canceled])
bad_write! = |io| {
	later!(io, "write crash defer")
	say!(io, "before")
	io.write!(|m| if m.depth > 0 { ..m, log: m.log.append(crash_str("boom in a write")) } else m)
	say!(io, "never")
	Ok({})
}

crash_str : Str -> Str
crash_str = |why| crash why

deep : U64 -> List(U64)
deep = |n| if n == 0 [] else deep(n - 1).append(n)

overflow! : Io(Model) => Try({}, [Canceled])
overflow! = |io| {
	later!(io, "overflow defer")
	n = io.read!(|m| m.depth)
	k = deep(n).len()
	say!(io, "never ${k.to_str()}")
	Ok({})
}

## Swallows `Canceled` and waits again: the watchdog abandons it after 100.
stubborn! : Io(Model) => Try({}, [Canceled])
stubborn! = |io| {
	later!(io, "stubborn defer")
	while io.read!(|m| m.depth) > 0 {
		_ = io.sleep!(10)
	}
	Ok({})
}

## Never waits: canceled by the busy detector, then abandoned by the watchdog.
spin! : Io(Model) => Try({}, [Canceled])
spin! = |io| {
	later!(io, "spin defer")
	var $n = 0.U64
	while io.read!(|m| m.depth) > 0 {
		$n = $n + 1
	}
	say!(io, "never ${$n.to_str()}")
	Ok({})
}

run_button : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
run_button = |id, task!|
	Dvui.button(
		[
			Dvui.id(id),
			Dvui.on_click_with(
				|m, ctx| {
					ctx.run!(task!)
					m
				},
			).writes("log"),
		],
		[Dvui.text(id)],
	)

key_button : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
key_button = |id, task!|
	Dvui.button(
		[
			Dvui.id(id),
			Dvui.on_click_with(
				|m, ctx| {
					ctx.latest!(id, task!)
					m
				},
			).writes("log"),
		],
		[Dvui.text(id)],
	)

stop_button : Str, Str -> View(Model)
stop_button = |id, key|
	Dvui.button(
		[
			Dvui.id(id),
			Dvui.on_click_with(
				|m, ctx| {
					ctx.cancel!(key)
					m
				},
			).writes("log"),
		],
		[Dvui.text(id)],
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("scopes")],
		[
			Dvui.column(
				[Dvui.gap(4)],
				[
					# Labels: the log, and the buttons whose tasks write it, are `log`; the jobs are `jobs`.
					Dvui.scope("log", Dvui.label([Dvui.id("log")], [Dvui.text_of(|m| Str.join_with(m.log, "|"))])),
					Dvui.button([Dvui.id("clear"), Dvui.on_click(|m| { ..m, log: [] }).writes("log")], [Dvui.text("Clear")]),
					run_button("await", spawn_await!),
					run_button("unawaited", unawaited!),
					run_button("scoped", scoped!),
					run_button("all_ok", all_ok!),
					run_button("all_err", all_err!),
					run_button("race", race_it!),
					run_button("timeouts", timeouts!),
					key_button("tree", tree!),
					stop_button("stop_tree", "tree"),
					run_button("many", many!),
					run_button("crashy", crashy!),
					run_button("bystander", bystander!),
					run_button("bad_write", bad_write!),
					run_button("overflow", overflow!),
					key_button("stubborn", stubborn!),
					stop_button("stop_stubborn", "stubborn"),
					run_button("spin", spin!),
					Dvui.button(
						[Dvui.id("jobs"), Dvui.on_click(|m| { ..m, jobs: ["a", "bad", "c"].map(|name| { name, status: "running" }) }).writes("jobs")],
						[Dvui.text("jobs")],
					),
					Dvui.scope("jobs", Dvui.each(jobs_lens, |j| j.name, job_view)),
				],
			),
		],
	)
