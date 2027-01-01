app [Model, main] {
	assets: "../../../.tmp/rocconstein/packages/assets/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	math: "../../../.tmp/rocconstein/packages/math/main.roc",
	own: "own/main.roc",
	pf: platform "../../../platforms/web/main.roc",
	phys: "../../../.tmp/rocconstein/packages/phys/main.roc",
	rb: "../../../.tmp/rocconstein/packages/core/main.roc",
	save: "../../../.tmp/rocconstein/packages/save/main.roc",
	scene: "../../../.tmp/rocconstein/packages/scene/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [el, text_of]
import Arena
import Site
import Walls

# An app that has the three levels, for tests/live/items.py. It never runs: `boink emit --live` looks only at how it
# names them.
Model : { things : U64, files : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_, _| { things: Site.built.len() + Arena.built.len() + Walls.walls.len(), files: ["Site.rows", "Arena.rows", "Walls.rows"] }

view : View(Model)
view = el("p", [], [text_of(|m| "${m.things.to_str()} ${m.files.len().to_str()}")])
