app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	site: "../lib/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import site.Page
import site.Flags

# The browser half of the SSR example (docs/BOINK_CONSOLIDATE.md DP1): the server
# (server/main.roc) renders Page.view of Page.init(Flags.decode(flags)) and embeds the
# flags string; this app builds its model from that same string, so the runtime adopts
# the server's nodes (mount({ hydrate: true }) in boot.js). `ops` makes this a build
# of the template's op list (scripts/roc-build-app.sh: check is `ops`, release `release-ops`).
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| Page.init(Flags.decode(flags))

view : View(Model)
view = Page.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Page.ops
