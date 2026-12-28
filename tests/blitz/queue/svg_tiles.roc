app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text]
import core.View
import core.Ctx
import pf.Desktop

# An SVG image repeats as `background-repeat` and `mask-repeat` say (Blitz patch 0072).
# svg_tiles.scm, a pixel golden. Boxes, top to bottom: `repeat` (the default), `repeat-x`,
# `repeat-y` from a centered tile, `space`, `round`, `no-repeat`, and a mask that repeats.
Model : {}

# An asset of `Desktop.add_assets!`: any value with a name and bytes.
Asset :: { label : Str, data : List(U8) }.{
	new : Str, List(U8) -> Asset
	new = |label, data| { label, data }

	name : Asset -> Str
	name = |a| a.label

	bytes : Asset -> List(U8)
	bytes = |a| a.data
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	dot = "<svg xmlns='http://www.w3.org/2000/svg' width='20' height='20'><circle cx='10' cy='10' r='8' fill='teal'/></svg>"
	Desktop.add_assets!([Asset.new("dot", dot.to_utf8())])
	{}
}

css : Str
css =
	\\body { margin: 0; background: white; }
	\\div { width: 130px; height: 50px; margin: 4px 8px; padding: 5px; border: 1px solid black; background-image: url(asset:dot); }
	\\#x { background-repeat: repeat-x; }
	\\#y { background-repeat: repeat-y; background-position: center; }
	\\#space { background-repeat: space; }
	\\#round { background-repeat: round; }
	\\#once { background-repeat: no-repeat; }
	\\#mask { background: rgb(200, 0, 0); mask-image: url(asset:dot); }

view : View(Model)
view =
	el("main", [], [el("style", [], [text(css)])].concat(["all", "x", "y", "space", "round", "once", "mask"].map(|id| el("div", [attr("id", id)], []))))
