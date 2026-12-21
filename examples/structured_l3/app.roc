app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, class, each, el, on_click, on_click_latest, on_click_remove, on_click_run, on_click_with, show, text, text_of]
import core.View
import core.Attr
import core.Ctx
import core.Io
import core.Http
import core.Lens
import pf.Task

# Structured concurrency on the web (docs/gpu/DESIGN.md 4.4, phase 18 part 2):
# `pf.Task` has the desktop's API and rules over JSPI tasks. Each button runs one
# pattern; examples/structured_l3/specs/structured.scm checks it. The dev server answers
# /after/<ms> after <ms> milliseconds.
Row : { id : Str, seen : Str }

Model : {
	parts : List(Str),
	total : Str,
	failed : Str,
	raced : Str,
	timed : Str,
	nested : Str,
	late : List(Str),
	open : Bool,
	ticks_a : U64,
	ticks_b : U64,
	ticks_c : U64,
	stopped : List(Str),
	keyed : Str,
	runs : U64,
	crashed : Str,
	count : U64,
	go : Bool,
	yields : Str,
	stubborn : Bool,
	rows : List(Row),
	firsts : U64,
	futs : Str,
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	parts: [],
	total: "",
	failed: "",
	raced: "",
	timed: "",
	nested: "",
	late: [],
	open: Bool.True,
	ticks_a: 0,
	ticks_b: 0,
	ticks_c: 0,
	stopped: [],
	keyed: "",
	runs: 0,
	crashed: "",
	count: 0,
	go: Bool.False,
	yields: "",
	stubborn: Bool.False,
	rows: ["r1", "r2"].map(|id| { id, seen: "" }),
	firsts: 0,
	futs: "",
}

# A write that must never land: the task that makes it was canceled before.
late! : Io(Model), Str => {}
late! = |io, what| io.write!(|m| { ..m, late: m.late.append(what) })

# ---- all!: three requests at once, each writes its part as it arrives; the
# results come in order. 300 + 100 + 200 ms in about 300 ms.

fetch_part! : Io(Model), Str => Try(Str, [Canceled, Failed])
fetch_part! = |io, ms|
	match Http.get("/after/${ms}").send!(io, Http.as_text) {
		Ok(body) => {
			io.write!(|m| { ..m, parts: m.parts.append(body) })
			Ok(body)
		}
		Err(Canceled) => Err(Canceled)
		Err(_) => Err(Failed)
	}

all_parts! : Io(Model) => Try({}, [Canceled, Failed])
all_parts! = |io| {
	t0 = io.now!()
	got = Task.all!(io, [|c| fetch_part!(c, "300"), |c| fetch_part!(c, "100"), |c| fetch_part!(c, "200")])?
	took = io.now!() - t0
	speed = if (took < 550) "together" else "one by one"
	io.write!(|m| { ..m, total: "${Str.join_with(got, ",")} ${speed}" })
	Ok({})
}

# ---- all! with an error: the first error cancels the others and is the result.

all_fails! : Io(Model) => Try({}, [Canceled])
all_fails! = |io| {
	r = Task.all!(
		io,
		[
			|c| {
				c.sleep!(100)?
				Err(Boom)
			},
			|c| {
				c.sleep!(800)?
				late!(c, "all")
				Ok({})
			},
		],
	)
	failed =
		match r {
			Ok(_) => "ok"
			Err(Boom) => "boom"
			Err(Canceled) => return Err(Canceled)
		}
	io.write!(|m| { ..m, failed })
	Ok({})
}

# ---- race!: the first to end wins; the loser is canceled (its write never lands).

race_two! : Io(Model) => Try({}, [Canceled])
race_two! = |io| {
	winner = Task.race!(
		io,
		[
			|c| {
				c.sleep!(400)?
				late!(c, "race")
				Ok("slow")
			},
			|c| {
				c.sleep!(100)?
				Ok("fast")
			},
		],
	)?
	io.write!(|m| { ..m, raced: winner })
	Ok({})
}

# ---- timeout!: the body, or `TimedOut` (then the body is canceled).

with_timeouts! : Io(Model) => Try({}, [Canceled])
with_timeouts! = |io| {
	slow = Task.timeout!(
		io,
		150,
		|c| {
			c.sleep!(1000)?
			late!(c, "timeout")
			Ok("done")
		},
	)
	quick = Task.timeout!(
		io,
		1000,
		|c| {
			c.sleep!(50)?
			Ok("in time")
		},
	)
	label = |r|
		match r {
			Ok(s) => s
			Err(TimedOut) => "timed out"
			Err(Canceled) => "canceled"
		}
	io.write!(|m| { ..m, timed: "${label(slow)}|${label(quick)}" })
	Ok({})
}

# ---- spawn! and await!: a child that spawns a grandchild; results come back up.

nested! : Io(Model) => Try({}, [Canceled])
nested! = |io| {
	child = Task.spawn!(
		io,
		|c| {
			grand = Task.spawn!(
				c,
				|g| {
					g.sleep!(50)?
					Ok(2.U64)
				},
			)
			n = grand.await!()?
			Ok(n + 1)
		},
	)
	n = child.await!()?
	# Awaiting again gives the same result.
	again = child.await!()?
	io.write!(|m| { ..m, nested: "nested ${n.to_str()} ${again.to_str()}" })
	Ok({})
}

# ---- a task node that supervises children: closing the panel cancels it, and
# with it its children (their defers apply, their writes stop). A narrower
# scope ends its own child when the scope returns.

ticker! : Io(Model), Str, (Model -> Model) => Try({}, [Canceled])
ticker! = |io, name, bump| {
	io.defer!(|m| { ..m, stopped: m.stopped.append(name) })
	while True {
		io.sleep!(100)?
		io.write!(bump)
	}
}

supervisor! : Io(Model) => Try({}, [Canceled])
supervisor! = |io| {
	a = Task.spawn!(io, |c| ticker!(c, "a", |m| { ..m, ticks_a: m.ticks_a + 1 }))
	_b = Task.spawn!(io, |c| ticker!(c, "b", |m| { ..m, ticks_b: m.ticks_b + 1 }))
	Task.scope!(
		io,
		|s| {
			_c = Task.spawn!(s, |c| ticker!(c, "c", |m| { ..m, ticks_c: m.ticks_c + 1 }))
			s.sleep!(250)
		},
	)?
	# Children never end by themselves: this waits until the panel closes.
	a.await!()
}

# ---- latest!: a new click cancels the old task, and the old task's child with it.

keyed! : Io(Model) => Try({}, [Canceled])
keyed! = |io| {
	run = io.read!(|m| m.runs)
	child = Task.spawn!(
		io,
		|c| {
			c.sleep!(400)?
			c.write!(|m| { ..m, keyed: "child ${run.to_str()}" })
			Ok({})
		},
	)
	child.await!()
}

# ---- a crash in a child: the tree is canceled from its root (R14); the path of
# the crashed task is reported (R12).

crash_parent! : Io(Model) => Try({}, [Canceled])
crash_parent! = |io| {
	io.defer!(|m| { ..m, crashed: "parent ended" })
	child = Task.spawn!(
		io,
		|c| {
			c.sleep!(20)?
			if c.read!(|m| m.count) < 1_000_000 {
				crash "child crashed"
			}
			Ok({})
		},
	)
	child.await!()?
	io.sleep!(2000)
}

# ---- R1: fifty children wait for the same write, so they wake in the same
# turn; each reads, asks the clock and prints (calls that do not wait), then
# writes. No other task runs in between, so no increment is lost.

count_up! : Io(Model) => Try({}, [Canceled])
count_up! = |io| {
	var $children = []
	for _ in 0.U64..<50 {
		$children = $children.append(
			|c| {
				c.when!(|m| if (m.go) Ok({}) else Err(NotYet))?
				n = c.read!(|m| m.count)
				_ = c.now!()
				c.print!("count ${n.to_str()}")
				c.write!(|m| { ..m, count: n + 1 })
				Ok({})
			},
		)
	}
	$children = $children.append(
		|c| {
			c.sleep!(50)?
			c.write!(|m| { ..m, go: Bool.True })
			Ok({})
		},
	)
	_ = Task.all!(io, $children)?
	Ok({})
}

# ---- R13: `yield!` returns at once while the turn has budget, so 2000 yields
# take far less than 2000 turns.

yielder! : Io(Model) => Try({}, [Canceled])
yielder! = |io| {
	t0 = io.now!()
	var $i = 0.U64
	while $i < 2000 {
		io.yield!()?
		$i = $i + 1
	}
	took = io.now!() - t0
	io.write!(|m| { ..m, yields: if (took < 1500) "fast" else "slow ${took.to_str()}" })
	Ok({})
}

# ---- R15: a task that ignores `Canceled` and keeps waiting is abandoned.

stubborn! : Io(Model) => Try({}, [Canceled])
stubborn! = |io| {
	var $n = 0.U64
	while $n < 1_000_000 {
		_ = io.sleep!(10)
		$n = $n + 1
	}
	Ok({})
}

# ---- R9: a task in an `each` item that reads after its item was removed (it
# ignores the `Canceled` of its sleep) reads the row as it was, not a crash.

watch! : Io(Row) => Try({}, [Canceled])
watch! = |io| {
	_ = io.sleep!(300)
	id = io.read!(|r| r.id)
	io.write!(|r| { ..r, seen: "seen ${id}" })
	Ok({})
}

# ---- the task modes (F4). `ctx.first!`: a click while this runs under its key starts nothing.

first_job! : Io(Model) => Try({}, [Canceled])
first_job! = |io| {
	io.sleep!(300)?
	io.write!(|m| { ..m, firsts: m.firsts + 1 })
	Ok({})
}

# A root task under "save" at the top: it starts only when no row's `save` holds the key.
root_save! : Io(Model) => Try({}, [Canceled])
root_save! = |io| {
	io.write!(|m| { ..m, firsts: m.firsts + 10 })
	Ok({})
}

# `Fut.cancel!`: of two children, the canceled one gives `Canceled`, its sibling its result.
futs! : Io(Model) => Try({}, [Canceled])
futs! = |io| {
	a = Task.spawn!(
		io,
		|c| {
			c.sleep!(100)?
			Ok("a")
		},
	)
	b = Task.spawn!(
		io,
		|c| {
			c.sleep!(100)?
			Ok("b")
		},
	)
	a.cancel!()
	ra = a.await!() ?? "a canceled"
	rb = b.await!() ?? "b canceled"
	io.write!(|m| { ..m, futs: "${ra}, ${rb}" })
	Ok({})
}

# `ctx.root()`: a row's task owned by the app's root block, so removing the row does not
# cancel it. It writes the row while the row is there; its first touch of the row after the
# removal cancels it there, and that write is dropped. `first!` under "save" in the root's
# key table: one save at a time across the rows and the top's `root-first`.
save! : Io(Row) => Try({}, [Canceled])
save! = |io| {
	io.write!(|r| { ..r, seen: "saving" })
	io.sleep!(300)?
	io.write!(|r| { ..r, seen: "saved" })
	Ok({})
}

rows : Lens(Model, List(Row))
rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

button : Str, Str, Attr(Model) -> View(Model)
button = |id, label, handler| el("button", [attr("id", id), handler], [text(label)])

out : Str, (Model -> Str) -> View(Model)
out = |id, f| el("p", [attr("id", id)], [text_of(f)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("h1", [], [text("Structured concurrency")]),
			button("all", "All", on_click_run(|m| { ..m, parts: [], total: "running" }, all_parts!)),
			out("parts", |m| Str.join_with(m.parts, ",")),
			out("total", |m| m.total),
			button("all-fails", "All, one fails", on_click_run(|m| { ..m, failed: "running" }, all_fails!)),
			out("failed", |m| m.failed),
			button("race", "Race", on_click_run(|m| { ..m, raced: "running" }, race_two!)),
			out("raced", |m| m.raced),
			button("timeout", "Timeouts", on_click_run(|m| { ..m, timed: "running" }, with_timeouts!)),
			out("timed", |m| m.timed),
			button("nested", "Nested", on_click_run(|m| m, nested!)),
			out("nested-out", |m| m.nested),
			out("late", |m| Str.join_with(m.late, ",")),
			button("toggle", "Toggle panel", on_click(|m| { ..m, open: !m.open })),
			show(|m| m.open, el("div", [attr("id", "panel")], [Html.task("supervisor", supervisor!)])),
			out("ticks", |m| "${m.ticks_a.to_str()} ${m.ticks_b.to_str()} ${m.ticks_c.to_str()}"),
			out("stopped", |m| Str.join_with(m.stopped, ",")),
			button("keyed", "Keyed", on_click_latest("keyed", |m| { ..m, runs: m.runs + 1 }, keyed!)),
			out("keyed-out", |m| m.keyed),
			button("crash", "Crash", on_click_run(|m| m, crash_parent!)),
			out("crashed", |m| m.crashed),
			button("count", "Count", on_click_run(|m| { ..m, count: 0, go: Bool.False }, count_up!)),
			out("count-out", |m| m.count.to_str()),
			button("yield", "Yield", on_click_run(|m| m, yielder!)),
			out("yields", |m| m.yields),
			button("stubborn", "Stubborn", on_click(|m| { ..m, stubborn: !m.stubborn })),
			show(|m| m.stubborn, el("div", [], [Html.task("stubborn", stubborn!)])),
			el(
				"ul",
				[attr("id", "rows")],
				[
					each(
						rows,
						|r| r.id,
						el(
							"li",
							[],
							[
								text_of(|r| "${r.id}:${r.seen}"),
								el("button", [class("watch"), on_click_run(|r| r, watch!)], [text("watch")]),
								el("button", [class("remove"), on_click_remove({})], [text("remove")]),
								el(
									"button",
									[
										class("save"),
										on_click_with(
											|r, ctx| {
												ctx.root().first!("save", save!)
												r
											},
										),
									],
									[text("save")],
								),
							],
						),
					),
				],
			),
			button(
				"first",
				"First",
				on_click_with(
					|m, ctx| {
						ctx.first!("first", first_job!)
						m
					},
				),
			),
			out("firsts", |m| m.firsts.to_str()),
			# Under the key "save" of the root's key table, as a row's `save`.
			button(
				"root-first",
				"Root first",
				on_click_with(
					|m, ctx| {
						ctx.root().first!("save", root_save!)
						m
					},
				),
			),
			button("futs", "Futs", on_click_run(|m| m, futs!)),
			out("futs-out", |m| m.futs),
		],
	)
