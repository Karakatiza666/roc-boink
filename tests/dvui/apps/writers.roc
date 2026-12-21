app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui
import core.Ctx
import core.Io
import core.Lens
import core.View
import core.Writer

# The writers of a task on the DVUI platform (docs/BOINK_TASK_WRITES.md 3.3, step X2b;
# tests/dvui/sched/writers.scm), the task of examples/writers_l3/app.roc. `go` starts a task with
# six writers, named by its writer tokens in token order: `hits`, `busy`, `error`, the
# group `busy+error`, the root `/` and `step`, which the task only reads. Each `next`
# writes `step`, and the task makes its next write: `busy`, the group, `hits` from a child
# task, the root. A write wakes only the holes of its writer's paths; the task's own set is
# empty, so its start and its end wake nothing, and the defer of `busy` writes `busy` only.
Model : { hits : Str, busy : Str, error : Str, other : Str, step : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { hits: "", busy: "", error: "", other: "", step: 0 }

Search : {
	hits : Writer(Str),
	busy : Writer(Str),
	error : Writer(Str),
	start : Writer({ busy : Str, error : Str }),
	model : Writer(Model),
	step : Writer(U64),
}

search! : Io({}), Search => Try({}, [Canceled])
search! = |io, w| {
	w.busy.defer!(|_| "done")
	at!(w, 1)?
	w.busy.write!(|_| "yes")
	at!(w, 2)?
	w.start.write!(|_| { busy: "start", error: "none" })
	at!(w, 3)?
	# A child on the effects `Io` writes through the writer it captures. It waits after
	# that (until its block goes), so its end does not hide its write's update.
	io.run!(
		|c| {
			w.hits.write!(|_| "3 hits")
			c.sleep!(600000)
		},
	)
	at!(w, 4)?
	w.model.write!(|m| { ..m, other: "root" })
	at!(w, 5)
}

# Wait until `step` is at least `n`.
at! : Search, U64 => Try({}, [Canceled])
at! = |w, n| {
	_ = w.step.when!(|s| if (s >= n) Ok(s) else Err(Before))?
	Ok({})
}

go! : Model, Ctx(Model) => Model
go! = |m, ctx| {
	ctx.run!(
		|io|
			search!(
				Io.effects(io),
				{
					hits: Writer.of(io, 0, Lens.new(|r| r.hits, |r, f| { ..r, hits: f(r.hits) })),
					busy: Writer.of(io, 1, Lens.new(|r| r.busy, |r, f| { ..r, busy: f(r.busy) })),
					error: Writer.of(io, 2, Lens.new(|r| r.error, |r, f| { ..r, error: f(r.error) })),
					start: Writer.of(
						io,
						3,
						Lens.new(
							|r| { busy: r.busy, error: r.error },
							|r, f| {
								g = f({ busy: r.busy, error: r.error })
								{ ..r, busy: g.busy, error: g.error }
							},
						),
					),
					model: Writer.of(io, 4, Lens.new(|r| r, |r, f| f(r))),
					step: Writer.of(io, 5, Lens.new(|r| r.step, |r, f| { ..r, step: f(r.step) })),
				},
			),
	)
	m
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("writers")],
		[
			Dvui.column(
				[Dvui.gap(4)],
				[
					Dvui.button([Dvui.id("go"), Dvui.on_click_with(go!).writes(">hits >busy >error >busy+error >/ >step")], [Dvui.text("go")]),
					Dvui.button([Dvui.id("next"), Dvui.on_click(|m| { ..m, step: m.step + 1 }).writes("step")], [Dvui.text("next")]),
					Dvui.scope("hits", Dvui.label([Dvui.id("hits")], [Dvui.text_of(|m| m.hits)])),
					Dvui.scope("busy", Dvui.label([Dvui.id("busy")], [Dvui.text_of(|m| m.busy)])),
					Dvui.scope("error", Dvui.label([Dvui.id("error")], [Dvui.text_of(|m| m.error)])),
					Dvui.scope("other", Dvui.label([Dvui.id("other")], [Dvui.text_of(|m| m.other)])),
					Dvui.scope("step", Dvui.label([Dvui.id("step")], [Dvui.text_of(|m| m.step.to_str())])),
				],
			),
		],
	)
