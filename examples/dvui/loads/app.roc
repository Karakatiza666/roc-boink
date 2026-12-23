app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import Loads

# Loads and the typed cache `Loaded` in a DVUI app (docs/GUIDE.md "Loads and the cache"): the app
# of examples/loads with its caches in the `Model`. For its requests, run the web dev server
# (`node platforms/web/www/serve.mjs 8788`), which gives the files of examples/loads/www and
# refuses the PUT of a rename, so a new name goes back.
Model : Loads.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Loads.init!(args, ctx)

view : View(Model)
view = Loads.view
