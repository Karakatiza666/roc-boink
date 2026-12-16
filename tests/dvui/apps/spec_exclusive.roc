app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [button, column, label, on_click_with, text, text_of, window]
import core.View
import core.Ctx
import core.Io

# tests/spec/exclusive.roc in the DVUI vocabulary (ST10): one task takes the lock "l", nests the
# same name (a `Failed` at once), and takes it again after the first section ended.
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
	window(
		[Dvui.title("Exclusive")],
		[
			column(
				[],
				[
					button(
						[
							Dvui.id("go"),
							on_click_with(
								|m, ctx| {
									ctx.run!(section!)
									m
								},
							),
						],
						[text("go")],
					),
					button(
						[
							Dvui.id("hold"),
							on_click_with(
								|m, ctx| {
									ctx.latest!("h", hold!)
									m
								},
							),
						],
						[text("hold")],
					),
					button(
						[
							Dvui.id("wait"),
							on_click_with(
								|m, ctx| {
									ctx.run!(wait_for!)
									m
								},
							),
						],
						[text("wait")],
					),
					button(
						[
							Dvui.id("release"),
							on_click_with(
								|m, ctx| {
									ctx.cancel!("h")
									m
								},
							),
						],
						[text("release")],
					),
					label([Dvui.id("log")], [text_of(|m| Str.join_with(m.log, ","))]),
				],
			),
		],
	)
