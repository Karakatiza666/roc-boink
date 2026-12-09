app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text]
import core.View
import core.Ctx

# Desktop work queue Q2e and Q2h (docs/gpu/blitz-design.md 12, "Desktop work queue"):
# opacity, clip paths and masks apply to a box's outline and outer shadow too (Blitz patch
# 0028), and `overflow: clip` on one axis clips that axis only (0030); effects.txt, a
# pixel golden.
Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\.card { position: absolute; top: 30px; width: 60px; height: 60px; background: rgb(255, 255, 255); box-shadow: 16px 16px 0 0 rgb(0, 0, 0); outline: 6px solid rgb(200, 0, 0); }
	\\#faded { left: 30px; opacity: 0.5; }
	\\#clipped { left: 140px; clip-path: inset(0); }
	\\#masked { left: 250px; mask-image: linear-gradient(rgb(0, 0, 0), rgb(0, 0, 0)); }
	\\.axis { position: absolute; top: 150px; width: 60px; height: 40px; background: rgb(230, 230, 230); }
	\\.axis > div { width: 120px; height: 100px; background: rgb(0, 100, 200); }
	\\#clip-x { left: 30px; overflow-x: clip; overflow-y: visible; }
	\\#clip-y { left: 200px; overflow-x: visible; overflow-y: clip; }

view : View(Model)
view =
	el(
		"div",
		[attr("id", "effects")],
		[
			el("style", [], [text(css)]),
			el("div", [attr("id", "faded"), attr("class", "card")], []),
			el("div", [attr("id", "clipped"), attr("class", "card")], []),
			el("div", [attr("id", "masked"), attr("class", "card")], []),
			el("div", [attr("id", "clip-x"), attr("class", "axis")], [el("div", [], [])]),
			el("div", [attr("id", "clip-y"), attr("class", "axis")], [el("div", [], [])]),
		],
	)
