app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import About

# The about window of roc-native-macos as a .boink template on the macOS platform. `boink build`
# compiles About.boink to About.roc in a staged copy (.boink/), then builds the app; the
# images are the files of assets/ (scripts/macos.sh bundle puts them in the .app).
Model : About.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| About.init!(args, ctx)

view : View(Model)
view = About.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = About.ops
