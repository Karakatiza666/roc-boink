app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [button, column, label, on_click_with, text, text_of, window]
import core.Ctx
import core.Io
import core.View

# The app of tests/dvui/specs/advance_tasks.scm (WK1b): "Later" shows an entry with the
# focus (`Dvui.autofocus`) 500 ms after the click (`ctx.after!`). DVUI focuses it in a frame
# of the step, and its focus handler writes `focused` there, after the walk; the task node
# "watch" (`io.when!`) wakes on that write and writes "done" at once. The walk must run the
# watcher and walk its write before the step ends. The task node "boot" writes `booted`
# at once when the setup's `seed` starts the task layer: that write is walked before the
# first step.
Model : { armed : Bool, focused : Bool, done : Bool, booted : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { armed: Bool.False, focused: Bool.False, done: Bool.False, booted: Bool.False }

watch! : Io(Model) => Try({}, [Canceled])
watch! = |io| {
	io.when!(|m| if (m.focused) Ok({}) else Err(NotYet))?
	io.write!(|m| { ..m, done: Bool.True })
	Ok({})
}

flag : Bool -> Str
flag = |b| if (b) "true" else "false"

# A task that writes at once, as the setup's `seed` starts the task layer.
boot! : Io(Model) => Try({}, [Canceled])
boot! = |io| {
	io.write!(|m| { ..m, booted: Bool.True })
	Ok({})
}

view : View(Model)
view =
	window(
		[Dvui.title("Advance")],
		[
			column(
				[],
				[
					button(
						[
							Dvui.id("later"),
							on_click_with(
								|m, ctx| {
									ctx.after!(500, |k| { ..k, armed: Bool.True })
									m
								},
							),
						],
						[text("Later")],
					),
					Dvui.show(|m| m.armed, Dvui.text_input([Dvui.id("name"), Dvui.autofocus({}), Dvui.on_focus(|b, m| { ..m, focused: b })])),
					label([Dvui.id("state")], [text_of(|m| "focused ${flag(m.focused)} done ${flag(m.done)}")]),
					Dvui.show(|m| m.done, label([Dvui.id("done")], [text("done")])),
					Dvui.show(|m| m.booted, label([Dvui.id("booted")], [text("booted")])),
					Dvui.task("watch", watch!),
					Dvui.task("boot", boot!),
				],
			),
		],
	)
