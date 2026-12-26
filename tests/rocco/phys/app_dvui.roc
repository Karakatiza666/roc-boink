app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
	phys: "../../../.tmp/rocconstein/packages/phys/main.roc",
	phys_worker: "../../../.tmp/rocconstein/packages/phys-worker/main.roc",
	rocco: "../../../packages/rocco/main.roc",
}

import core.App
import core.Ctx
import core.View
import rocco.RoccoWorker
import Pile

# The forking physics service of the adapter on DVUI (Pile.roc): tests/rocco/phys/phys_fork.scm and phys_fork_one.scm.
Model : Pile.Model

main = App.{ init!, view, services: [RoccoWorker.phys] }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Pile.init({})

view : View(Model)
view = Pile.view_of("column", "label")
