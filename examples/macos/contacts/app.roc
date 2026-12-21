app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Contacts

# The contacts app of roc-native-macos (examples/contacts) as a .boink template on the macOS
# platform (docs/BOINK_MACOS_HANDOVER.md 3.1, step LW7): a lazy list with a search
# filter, a selection, a scroll to it and a detail pane.
Model : Contacts.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Contacts.init!(args, ctx)

view : View(Model)
view = Contacts.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Contacts.ops
