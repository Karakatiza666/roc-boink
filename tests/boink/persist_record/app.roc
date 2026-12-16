app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Stored
import core.TestHost
import Prefs
import Settings

# Compile check of the golden Settings.roc (ST8): `<boink:persist>` binds a whole record, a
# `Stored(Settings)` of `Codec.msgpack`, as the RECIPES "Stored settings" recipe does. The lens is
# the path `prefs`; a write of one of its fields starts the task node again, a write of
# another path does not.
Model : Settings.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Settings.init!(flags, ctx)

view : View(Model)
view = Settings.view

start : Model
start = { prefs: { theme: Light, size: 3 }, banner: "" }

expect TestHost.start(view, start).tasks() == ["persist 0"]
expect TestHost.start(view, start).count("storage") == 1 and Stored.sub_arg(Prefs.settings) == "0\tprefs.settings"
expect TestHost.start(view, start).write(|m| { ..m, banner: "x" }).tasks() == ["persist 0"]
expect TestHost.start(view, start).write(|m| { ..m, prefs: { ..m.prefs, size: 4 } }).tasks() == ["persist 1"]
expect TestHost.start(view, start).write(|m| { ..m, prefs: { ..m.prefs, theme: Dark } }).tasks() == ["persist 1"]
expect TestHost.start(view, start).html() == "<main><p>3 </p></main>"
