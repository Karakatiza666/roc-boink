app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import dvui.Dvui

# The dev overlay on the walk (`zig build dvui-test-walk -Ddvui`, script devoverlay.txt): an
# app with `dev`, so `boink dev`'s files are read; no `keep`, so a model file is not kept.
Model : { count : U64 }

main = App.{ init!, view, dev: {} }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("devoverlay")],
		[
			Dvui.button([Dvui.id("add"), Dvui.on_click(|m| { ..m, count: m.count + 1 })], [Dvui.text("add")]),
		],
	)
