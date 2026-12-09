app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import Sheet

# boink check maps roc's errors in a user name of a static directive back to Sheet.boink (E5,
# docs/ANIMATION_ENGINES.md 5.1 and 6.2): a name that is no `<script>` name falls back to the
# engine's built-in (`html.Anim.spinn` does not exist, at the arg); a qualified name that does
# not exist, at the arg; a `<script>` function of another engine's type (a local `Tween` on
# the html.Anim engine), a type mismatch at the arg.
Model : Sheet.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Sheet.init!(flags, ctx)

view : View(Model)
view = Sheet.view
