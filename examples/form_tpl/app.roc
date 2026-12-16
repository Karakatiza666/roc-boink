app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
	valid: "../../packages/valid/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Signup

# A sign-up form (FM4): a `Form` whose draft binds to the inputs, checked by a `valid` schema,
# with an async name check, a submit that maps a 422 onto its fields, rows with keys, and a
# draft save. Run with tests/e2e/form_tpl_test.roc against the dev server's /api/names/<name>
# and /api/signup (platforms/web/www/serve.mjs), and by examples/form_tpl/specs/form.scm and
# form-blitz.scm against staged answers.
Model : Signup.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Signup.init!(flags, ctx)

view : View(Model)
view = Signup.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Signup.ops
