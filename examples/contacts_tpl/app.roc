app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Contacts

# A contact list as a template (docs/TEMPLATES_DESIGN.md 5.13, step LW7): a windowed list
# of 10,000 contacts with a search filter, `{#each contacts.keep_if(|c| matches(query, c))
# as c (c.id) window={win}}`, a selection and a detail pane. Run with
# tests/e2e/contacts_tpl_test.roc (scripts/l3-sets.sh, and the e2e-web suite).
Model : Contacts.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Contacts.init!(flags, ctx)

view : View(Model)
view = Contacts.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Contacts.ops
