app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.GpuDevice
import core.Io
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]
import SendGroup

# tests/spec/specs/gpu_send_dvui.scm on DVUI (SendGroup.roc).
Model : SendGroup.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: [], kept: [] }

button : Str, (Model, Ctx(Model) => Model) -> View(Model)
button = |id, f| el("button", [attr("id", id), on_click_with(f)], [text(id)])

# A group's line, or its error.
line! : Io(Model), Try(Str, GpuDevice.Error) => Try({}, [Canceled])
line! = |io, r|
	match r {
		Ok(l) => {
			SendGroup.note!(io, l)
			Ok({})
		}
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			SendGroup.note!(io, GpuDevice.message(e))
			Ok({})
		}
	}

view : View(Model)
view =
	el(
		"column",
		[],
		[
			button(
				"send",
				|m, ctx| {
					ctx.run!(|io| line!(io, SendGroup.sends!(io)))
					m
				},
			),
			button(
				"leave",
				|m, ctx| {
					ctx.run!(|io| line!(io, SendGroup.leave!(io)))
					m
				},
			),
			button(
				"count",
				|m, ctx| {
					ctx.run!(|io| line!(io, SendGroup.count!(io)))
					m
				},
			),
			el("label", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, " | "))]),
		],
	)
