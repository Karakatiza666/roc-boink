app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_with, text, text_of]
import core.View
import core.Ctx
import core.Io

# ST10: `io.exclusive!` (tests/spec/specs/exclusive.scm). One task takes the lock "l", nests the
# same name inside it (the host answers `Failed` at once, a deadlock otherwise), and takes "l"
# again after the first section ended (the hold was released). The log has a line for each step.
Model : { log : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { log: [] }

note! : Io(Model), Str => {}
note! = |io, line| io.write!(|m| { ..m, log: m.log.append(line) })

shown : Try({}, [Canceled, Failed(Str)]) -> Str
shown = |r|
	match r {
		Ok({}) => "ok"
		Err(Canceled) => "canceled"
		Err(Failed(why)) => "failed ${why}"
	}

section! : Io(Model) => Try({}, [Canceled])
section! = |io| {
	nested = io.exclusive!(
		"l",
		|held| {
			note!(held, "held")
			held.exclusive!("l", |_| Ok({}))
		},
	)
	note!(io, "nested: ${shown(nested)}")
	again = io.exclusive!("l", |_| Ok({}))
	note!(io, "again: ${shown(again)}")
	Ok({})
}

# The hold is the task's (tests/spec/specs/exclusive_hold.scm): a task takes "k" and keeps it
# until it is canceled; another task waits for "k" and gets it when the first is gone.
hold! : Io(Model) => Try({}, [Canceled, Failed(Str)])
hold! = |io|
	io.exclusive!(
		"k",
		|held| {
			note!(held, "holding")
			held.sleep!(600000)?
			Ok({})
		},
	)

wait_for! : Io(Model) => Try({}, [Canceled, Failed(Str)])
wait_for! = |io|
	io.exclusive!(
		"k",
		|held| {
			note!(held, "got")
			Ok({})
		},
	)

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el(
				"button",
				[
					attr("id", "go"),
					on_click_with(
						|m, ctx| {
							ctx.run!(section!)
							m
						},
					),
				],
				[text("go")],
			),
			el(
				"button",
				[
					attr("id", "hold"),
					on_click_with(
						|m, ctx| {
							ctx.latest!("h", hold!)
							m
						},
					),
				],
				[text("hold")],
			),
			el(
				"button",
				[
					attr("id", "wait"),
					on_click_with(
						|m, ctx| {
							ctx.run!(wait_for!)
							m
						},
					),
				],
				[text("wait")],
			),
			el(
				"button",
				[
					attr("id", "release"),
					on_click_with(
						|m, ctx| {
							ctx.cancel!("h")
							m
						},
					),
				],
				[text("release")],
			),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, ","))]),
		],
	)
