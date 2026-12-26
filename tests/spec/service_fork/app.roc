app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.View
import Fan

# A forking service on the web and the Blitz spec platform (`--replace-dep`):
# tests/spec/specs/service_fork.scm and service_fork_one.scm (Fan.roc), and the web lanes of
# tests/e2e/fork_lanes_web.mjs (`#lanes`). One forking service in `main` only.
Model : Fan.Model

main = App.{ init!, view, services: [Fan.service], jobs: Fan.entries }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Fan.init({})

view : View(Model)
view = Fan.view_of("div", "p")
