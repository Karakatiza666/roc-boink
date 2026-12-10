app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import macos.Mac

# FL1 F5: a macOS app with no `.boink` file and no `ops` in its `App.{ ... }` literal. boink
# refuses it before roc runs (run.sh, messages.txt); built with roc alone, it stops at the
# start (tests/macos/no_ops.out).
Model : { n : I64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0 }

view : View(Model)
view = Mac.text([], [View.text_of(|m| m.n.to_str())])
