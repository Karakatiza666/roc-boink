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

# Compile check of the golden Settings.roc (ST8): `<boink:persist>` lowers to `View.persist` with
# the lens of its `bind:value` path. At mount it has the task node "persist 0" and the
# `storage` subscription of the key; a write of the bound path starts the node again with the
# next number, a write of another path does not.
Model : Settings.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Settings.init!(flags, ctx)

view : View(Model)
view = Settings.view

start : Model
start = { prefs: { theme: "light", laps: 0 }, banner: "" }

expect TestHost.start(view, start).tasks() == ["persist 0"]
expect TestHost.start(view, start).count("storage") == 1 and Stored.sub_arg(Prefs.theme) == "0\tprefs.theme"
expect TestHost.start(view, start).write(|m| { ..m, prefs: { ..m.prefs, laps: 3 } }).tasks() == ["persist 0"]
expect TestHost.start(view, start).write(|m| { ..m, banner: "x" }).tasks() == ["persist 0"]
expect TestHost.start(view, start).write(|m| { ..m, prefs: { ..m.prefs, theme: "dark" } }).tasks() == ["persist 1"]
expect TestHost.start(view, start).html() == "<main><p>light </p></main>"
