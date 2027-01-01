app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.View
import dvui.Dvui
import pf.Desktop

# Desktop.open! and Desktop.notify! with a text that starts with `-` (OP2d,
# tests/dvui/scripts/openprobe.scm): an open of such a target is refused with the reason, in the
# simulation too; a URL opens, a notification is sent.
Model : { status : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { status: "idle" }

show : Try({}, [OpenFailed(Str), NotGranted, Canceled]) -> Str
show = |r|
	match r {
		Ok({}) => "ok"
		Err(OpenFailed(why)) => "failed: ${why}"
		Err(NotGranted) => "not granted"
		Err(Canceled) => "canceled"
	}

open_option! : Io(Model) => Try({}, [Canceled])
open_option! = |io| {
	s = show(Desktop.open!(io, "--version"))
	io.write!(|m| { ..m, status: "open ${s}" })
	Ok({})
}

open_url! : Io(Model) => Try({}, [Canceled])
open_url! = |io| {
	s = show(Desktop.open!(io, "https://example.com/doc"))
	io.write!(|m| { ..m, status: "open ${s}" })
	Ok({})
}

notify_dash! : Io(Model) => Try({}, [Canceled])
notify_dash! = |io| {
	s = show(Desktop.notify!(io, "-t", "-b"))
	io.write!(|m| { ..m, status: "notify ${s}" })
	Ok({})
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("openprobe")],
		[
			Dvui.column(
				[Dvui.gap(4)],
				[
					Dvui.button([Dvui.id("option"), Dvui.on_click_run(|m| m, open_option!)], [Dvui.text("option")]),
					Dvui.button([Dvui.id("url"), Dvui.on_click_run(|m| m, open_url!)], [Dvui.text("url")]),
					Dvui.button([Dvui.id("notify"), Dvui.on_click_run(|m| m, notify_dash!)], [Dvui.text("notify")]),
					Dvui.label([Dvui.id("status")], [Dvui.text_of(|m| m.status)]),
				],
			),
		],
	)
