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

# The scheduler's rule app (phase 10, tests/dvui/sched/rules.scm): owners (a
# handler's block, a task node, an `each` item), cancel by key (`ctx.latest!`,
# `ctx.cancel!`, `io.latest!` sharing the key table), a `show`n task node, a write
# that makes its own task stale (R7), a stale read after the item is removed (R9),
# handler first (R4), the yield budget (R13), `when!`, an `io.run!` sibling that
# outlives its starter, `defer!`, and the task modes of F4: `ctx.first!` (the
# running task wins), `Fut.cancel!` (one child), `ctx.root()` (an item's task
# that outlives its item, and a cancel in the root's key table).
Row : { id : Str, name : Str, status : Str, count : U64, note : Str }

Model : {
	rows : List(Row),
	next : U64,
	ticks : U64,
	ticking : Bool,
	timer : Str,
	flag : Bool,
	saw : Str,
	busy : Bool,
	sum : U64,
	presses : U64,
	reached : Str,
	firsts : U64,
	futs : Str,
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	rows: [row_of(1), row_of(2)],
	next: 3,
	ticks: 0,
	ticking: Bool.False,
	timer: "idle",
	flag: Bool.False,
	saw: "",
	busy: Bool.False,
	sum: 0,
	presses: 0,
	reached: "no",
	firsts: 0,
	futs: "",
}

row_of : U64 -> Row
row_of = |n| { id: "r${n.to_str()}", name: "row ${n.to_str()}", status: "idle", count: 0, note: "" }

rows_lens : Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

# A task node shown while `ticking`: hiding it cancels it in its sleep.
ticker! : Io(Model) => Try({}, [Canceled])
ticker! = |io| {
	var $go = Bool.True
	while $go {
		io.sleep!(100)?
		io.write!(|m| { ..m, ticks: m.ticks + 1 })
		$go = io.read!(|m| m.ticks < 1000)
	}
	Ok({})
}

# Waits (`when!`) until the button was pressed three times.
watch! : Io(Model) => Try({}, [Canceled])
watch! = |io| {
	n = io.when!(|m| if m.presses >= 3 Ok(m.presses) else Err(NotYet))?
	io.write!(|m| { ..m, reached: "yes at ${n.to_str()}" })
	Ok({})
}

# A long computation that yields (R13): 200 steps, then one write.
compute! : Io(Model) => Try({}, [Canceled])
compute! = |io| {
	var $i = 0
	var $s = 0
	while $i < 200 {
		$s = $s + $i
		io.yield!()?
		$i = $i + 1
	}
	sum = $s
	io.write!(|m| { ..m, sum })
	Ok({})
}

# `ctx.first!` (F4): a press while this runs under its key starts nothing.
first_job! : Io(Model) => Try({}, [Canceled])
first_job! = |io| {
	io.sleep!(300)?
	io.write!(|m| { ..m, firsts: m.firsts + 1 })
	Ok({})
}

# `Fut.cancel!` (F4): of two children, the canceled one gives `Canceled`, its sibling its result.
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

# `ctx.root()` (F4): a row's task owned by the app's root block. It writes the row; after the
# row is removed it runs on, and its writes are dropped.
save! : Io(Row) => Try({}, [Canceled])
save! = |io| {
	io.write!(|r| { ..r, note: "saving" })
	io.sleep!(200)?
	io.write!(|r| { ..r, note: "saved" })
	Ok({})
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("rules")],
		[
			Dvui.column(
				[Dvui.gap(4)],
				[
					# Labels: each label names the field it reads; each button `.writes` what its own
					# write changes. A task keeps the write set of its starter: a task node its scope,
					# a handler's task the `Dvui.scope` around the handler (not its `.writes`, which
					# covers the handler's own write; C4h), so the buttons that start tasks are in one.
					Dvui.scope("ticks", Dvui.label([Dvui.id("ticks")], [Dvui.text_of(|m| m.ticks.to_str())])),
					Dvui.button([Dvui.id("tick"), Dvui.on_click(|m| { ..m, ticking: !m.ticking }).writes("ticking")], [Dvui.text("Tick")]),
					Dvui.scope("ticking ticks", Dvui.show(|m| m.ticking, Dvui.task("ticker", ticker!))),
					Dvui.scope("timer", Dvui.label([Dvui.id("timer")], [Dvui.text_of(|m| m.timer)])),
					Dvui.scope(
						"timer",
						Dvui.button(
							[
								Dvui.id("restart"),
								Dvui.on_click_with(
									|m, ctx| {
										ctx.latest!(
											"timer",
											|io| {
												io.sleep!(200)?
												io.write!(|x| { ..x, timer: "fired" })
												Ok({})
											},
										)
										{ ..m, timer: "armed" }
									},
								),
							],
							[Dvui.text("Restart")],
						),
					),
					Dvui.button(
						[
							Dvui.id("stop"),
							Dvui.on_click_with(
								|m, ctx| {
									ctx.cancel!("timer")
									{ ..m, timer: "stopped" }
								},
							).writes("timer"),
						],
						[Dvui.text("Stop")],
					),
					# A task that starts a task under the same key: `io.latest!` and
					# `ctx.latest!` share the key table of the top level.
					Dvui.scope(
						"timer",
						Dvui.button(
							[
								Dvui.id("relay"),
								Dvui.on_click_with(
									|m, ctx| {
										ctx.run!(
											|io| {
												io.latest!(
													"timer",
													|c| {
														c.sleep!(50)?
														c.write!(|x| { ..x, timer: "relayed" })
														Ok({})
													},
												)
												Ok({})
											},
										)
										m
									},
								),
							],
							[Dvui.text("Relay")],
						),
					),
					# An `io.run!` child outlives the task that started it.
					Dvui.scope(
						"timer",
						Dvui.button(
							[
								Dvui.id("spawn"),
								Dvui.on_click_with(
									|m, ctx| {
										ctx.run!(
											|io| {
												io.run!(
													|c| {
														c.sleep!(300)?
														c.write!(|x| { ..x, timer: "child done" })
														Ok({})
													},
												)
												Ok({})
											},
										)
										m
									},
								),
							],
							[Dvui.text("Spawn")],
						),
					),
					# R4: the handler's write is seen by the task's first read.
					Dvui.scope(
						"flag saw",
						Dvui.button(
							[
								Dvui.id("flag"),
								Dvui.on_click_with(
									|m, ctx| {
										ctx.run!(
											|io| {
												saw = io.read!(|x| if x.flag "flag set" else "flag not set")
												io.write!(|x| { ..x, saw })
												Ok({})
											},
										)
										{ ..m, flag: Bool.True }
									},
								),
							],
							[Dvui.text("Flag")],
						),
					),
					Dvui.scope("saw", Dvui.label([Dvui.id("saw")], [Dvui.text_of(|m| m.saw)])),
					# `defer!`: busy goes back to false however the task ends.
					Dvui.scope(
						"busy sum",
						Dvui.button(
							[
								Dvui.id("busy"),
								Dvui.on_click_with(
									|m, ctx| {
										ctx.latest!(
											"busy",
											|io| {
												io.write!(|x| { ..x, busy: Bool.True })
												io.defer!(|x| { ..x, busy: Bool.False })
												io.sleep!(500)?
												io.write!(|x| { ..x, sum: x.sum + 1000 })
												Ok({})
											},
										)
										m
									},
								),
							],
							[Dvui.text("Busy")],
						),
					),
					Dvui.scope("busy", Dvui.label([Dvui.id("busyflag")], [Dvui.text_of(|m| if m.busy "busy" else "free")])),
					Dvui.scope(
						"sum",
						Dvui.button(
							[
								Dvui.id("compute"),
								Dvui.on_click_with(
									|m, ctx| {
										ctx.run!(compute!)
										m
									},
								),
							],
							[Dvui.text("Compute")],
						),
					),
					Dvui.scope("sum", Dvui.label([Dvui.id("sum")], [Dvui.text_of(|m| m.sum.to_str())])),
					Dvui.scope("presses reached", Dvui.task("watch", watch!)),
					Dvui.button([Dvui.id("press"), Dvui.on_click(|m| { ..m, presses: m.presses + 1 }).writes("presses")], [Dvui.text("Press")]),
					Dvui.scope("reached", Dvui.label([Dvui.id("reached")], [Dvui.text_of(|m| m.reached)])),
					Dvui.button([Dvui.id("add"), Dvui.on_click(|m| { ..m, rows: m.rows.append(row_of(m.next)), next: m.next + 1 }).writes("rows next")], [Dvui.text("Add")]),
					Dvui.scope("rows", Dvui.column([Dvui.id("rows")], [Dvui.each(rows_lens, |r| r.id, row)])),
					Dvui.scope(
						"firsts",
						Dvui.button(
							[
								Dvui.id("first"),
								Dvui.on_click_with(
									|m, ctx| {
										ctx.first!("first", first_job!)
										m
									},
								),
							],
							[Dvui.text("First")],
						),
					),
					Dvui.scope("firsts", Dvui.label([Dvui.id("firsts")], [Dvui.text_of(|m| m.firsts.to_str())])),
					Dvui.scope(
						"futs",
						Dvui.button(
							[
								Dvui.id("futs"),
								Dvui.on_click_with(
									|m, ctx| {
										ctx.run!(futs!)
										m
									},
								),
							],
							[Dvui.text("Futs")],
						),
					),
					Dvui.scope("futs", Dvui.label([Dvui.id("futs-out")], [Dvui.text_of(|m| m.futs)])),
				],
			),
		],
	)

row : View(Row)
row =
	Dvui.row(
		[Dvui.class("item"), Dvui.gap(8)],
		[
			Dvui.label([Dvui.class("name")], [Dvui.text_of(|r| r.name)]),
			Dvui.label([Dvui.class("status")], [Dvui.text_of(|r| r.status)]),
			Dvui.label([Dvui.class("count")], [Dvui.text_of(|r| r.count.to_str())]),
			Dvui.label([Dvui.class("note")], [Dvui.text_of(|r| r.note)]),
			# Owned by the item's block: removing the row cancels it.
			Dvui.button(
				[
					Dvui.class("start"),
					Dvui.on_click_with(
						|r, ctx| {
							ctx.run!(
								|io| {
									io.sleep!(100)?
									io.write!(|x| { ..x, count: x.count + 1 })
									io.sleep!(100)?
									io.write!(|x| { ..x, count: x.count + 1 })
									Ok({})
								},
							)
							r
						},
					),
				],
				[Dvui.text("Start")],
			),
			Dvui.button([Dvui.class("go"), Dvui.on_click(|r| { ..r, status: "run" })], [Dvui.text("Go")]),
			Dvui.button([Dvui.class("remove"), Dvui.on_click_remove({})], [Dvui.text("x")]),
			# Owned by the root block (F4): removing the row does not cancel it (its next touch of
			# the row does). `first!` under the key
			# "save" of the root's key table, so `unsave` (a row's handler) reaches it.
			Dvui.button(
				[
					Dvui.class("save"),
					Dvui.on_click_with(
						|r, ctx| {
							ctx.root().first!("save", save!)
							r
						},
					),
				],
				[Dvui.text("Save")],
			),
			Dvui.button(
				[
					Dvui.class("unsave"),
					Dvui.on_click_with(
						|r, ctx| {
							ctx.root().cancel!("save")
							r
						},
					),
				],
				[Dvui.text("Unsave")],
			),
			# R7: the write of "done" hides this task's own node, so the task is
			# canceled at that write: "late" is dropped, the next wait gives Canceled.
			Dvui.show(
				|r| r.status == "run",
				Dvui.task(
					"job",
					|io| {
						io.sleep!(50)?
						io.write!(|x| { ..x, status: "done" })
						io.write!(|x| { ..x, note: "late" })
						io.sleep!(10)?
						io.write!(|x| { ..x, note: "after" })
						Ok({})
					},
				),
			),
			# R9: canceled by the removal of its row, it still reads the row.
			Dvui.button(
				[
					Dvui.class("watch"),
					Dvui.on_click_with(
						|r, ctx| {
							ctx.run!(
								|io| {
									match io.sleep!(1000) {
										Ok({}) => Ok({})
										Err(Canceled) => {
											name = io.read!(|x| x.name)
											Err(ReadAfterCancel(name))
										}
									}
								},
							)
							r
						},
					),
				],
				[Dvui.text("Watch")],
			),
		],
	)
