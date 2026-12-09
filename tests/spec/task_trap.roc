app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, on_click_with, text, text_of]
import core.View
import core.Attr
import core.Ctx
import core.Io
import pf.Task

# TW1: a trap in one task ends that task only (tests/spec/specs/task_trap.scm and
# task_trap_window.scm). Each task writes a line of the log; a task that traps writes none.
Model : { go : Bool, go2 : Bool, log : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { go: Bool.False, go2: Bool.False, log: [] }

note! : Io(Model), Str => {}
note! = |io, line| io.write!(|m| { ..m, log: m.log.append(line) })

# A Roc crash that the compiler cannot see coming.
crash_now! : Io(Model), Str => {}
crash_now! = |io, what| {
	if io.read!(|m| m.log.len()) < 1_000_000 {
		crash what
	}
}

# A child that sleeps 10 ms (the test clock), and its join.
joined! : Io(Model) => Try(U64, [Canceled])
joined! = |io| {
	child = Task.spawn!(
		io,
		|c| {
			c.sleep!(10)?
			Ok(7.U64)
		},
	)
	child.await!()
}

# ---- task_trap.scm: two tasks in `when!` wake in one update; the first crashes.

crasher! : Io(Model) => Try({}, [Canceled])
crasher! = |io| {
	io.when!(|m| if (m.go) Ok({}) else Err(NotYet))?
	crash_now!(io, "a crashed")
	Ok({})
}

joiner! : Io(Model) => Try({}, [Canceled])
joiner! = |io| {
	io.when!(|m| if (m.go) Ok({}) else Err(NotYet))?
	note!(io, "b woke")
	n = joined!(io)?
	note!(io, "b joined ${n.to_str()}")
	Ok({})
}

# ---- task_trap_window.scm: a task that crashes at its start, a task started right after it
# (before JS ends the crashed one), an older task in `when!` and one that never resumes.

waiter! : Io(Model), Str => Try({}, [Canceled])
waiter! = |io, name| {
	io.when!(|m| if (m.go2) Ok({}) else Err(NotYet))?
	note!(io, "${name} woke")
	n = joined!(io)?
	note!(io, "${name} joined ${n.to_str()}")
	Ok({})
}

crash_at_start! : Io(Model) => Try({}, [Canceled])
crash_at_start! = |io| {
	crash_now!(io, "a2 crashed")
	Ok({})
}

never! : Io(Model) => Try({}, [Canceled])
never! = |io| {
	io.sleep!(1_000_000_000)?
	note!(io, "never woke")
	Ok({})
}

later! : Io(Model) => Try({}, [Canceled])
later! = |io| {
	n = joined!(io)?
	note!(io, "later joined ${n.to_str()}")
	Ok({})
}

button : Str, Attr(Model) -> View(Model)
button = |id, handler| el("button", [attr("id", id), handler], [text(id)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			button(
				"park",
				on_click_with(
					|m, ctx| {
						ctx.run!(crasher!)
						ctx.run!(joiner!)
						m
					},
				),
			),
			button("go", on_click(|m| { ..m, go: Bool.True })),
			button(
				"never",
				on_click_with(
					|m, ctx| {
						ctx.run!(never!)
						m
					},
				),
			),
			button(
				"older",
				on_click_with(
					|m, ctx| {
						ctx.run!(|io| waiter!(io, "older"))
						m
					},
				),
			),
			button(
				"burst",
				on_click_with(
					|m, ctx| {
						ctx.run!(crash_at_start!)
						ctx.run!(|io| waiter!(io, "b2"))
						m
					},
				),
			),
			button("go2", on_click(|m| { ..m, go2: Bool.True })),
			button(
				"later",
				on_click_with(
					|m, ctx| {
						ctx.run!(later!)
						m
					},
				),
			),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, ","))]),
		],
	)
