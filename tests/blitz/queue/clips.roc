app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# Desktop work queue Q2b and Q2c (docs/gpu/blitz-design.md 12, "Desktop work queue"): a box
# is clipped by the boxes on its containing-block chain that clip, not by those of the box
# that paints it, and an opacity group is not clipped to its border box (clips.txt; Blitz
# patches 0025-0027). Each cell holds one shape:
#
# - a fixed backdrop in a small fixed layer that clips (toggled): it covers the viewport;
# - an absolute box adopted by an opacity group, outside the group's box: painted with the
#   group's opacity;
# - a box adopted by a small layer that clips (`isolation: isolate; overflow: hidden`), with
#   on its containing-block chain a box that clips, a transformed box, a scroll container:
#   clipped by those, not by the layer;
# - a z-indexed box in a static box that clips: clipped by it;
# - an absolute box in a positioned box that clips (its containing block): clipped by it.
Model : { layer : Bool, log : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { layer: False, log: [] }

note : Model, Str -> Model
note = |m, line| { ..m, log: m.log.append(line) }

css : Str
css =
	\\body { margin: 0; font-size: 14px; line-height: 20px; color: rgb(20, 20, 20); background: rgb(255, 255, 255); }
	\\button { font-size: 14px; padding: 2px 8px; margin: 4px; }
	\\#top { height: 40px; }
	\\#log { position: absolute; left: 100px; top: 8px; margin: 0; }
	\\.cell { position: absolute; width: 180px; height: 110px; }
	\\.layer { isolation: isolate; overflow: hidden; width: 10px; height: 10px; }
	\\#layer { position: fixed; left: 300px; top: 8px; width: 80px; height: 30px; overflow: hidden; z-index: 5; background: rgb(0, 160, 0); }
	\\#layer-backdrop { position: fixed; inset: 0; background: rgba(0, 0, 200, 0.3); }
	\\#cell-g { left: 8px; top: 48px; }
	\\#g-cb { position: relative; width: 180px; height: 100px; }
	\\#group { opacity: 0.5; width: 40px; height: 40px; background: rgb(200, 0, 0); }
	\\#escaped { position: absolute; left: 60px; top: 30px; width: 60px; height: 60px; background: rgb(0, 0, 0); }
	\\#cell-c { left: 210px; top: 48px; width: 80px; }
	\\#c-clip { overflow: hidden; width: 80px; height: 60px; background: rgb(230, 230, 230); }
	\\#c-cb { position: relative; width: 80px; height: 60px; }
	\\#c-box { position: absolute; left: 5px; top: 5px; width: 150px; height: 150px; background: rgb(0, 100, 200); }
	\\#cell-z { left: 300px; top: 48px; width: 90px; }
	\\#z-clip { overflow: hidden; width: 60px; height: 40px; }
	\\#z-box { position: relative; z-index: 1; width: 150px; height: 150px; background: rgb(0, 150, 150); }
	\\#cell-d { left: 320px; top: 160px; width: 70px; }
	\\#d-clip { position: relative; overflow: hidden; width: 60px; height: 40px; }
	\\#d-box { position: absolute; left: 10px; top: 10px; width: 100px; height: 100px; background: rgb(150, 150, 0); }
	\\#cell-t { left: 8px; top: 160px; }
	\\#t-clip { overflow: hidden; width: 100px; height: 80px; background: rgb(230, 230, 230); }
	\\#t-cb { transform: translate(10px, 10px); width: 100px; height: 80px; }
	\\#t-box { position: fixed; left: 0; top: 0; width: 150px; height: 150px; background: rgb(200, 120, 0); }
	\\#cell-s { left: 210px; top: 160px; width: 100px; }
	\\#s-scroll { overflow: auto; width: 100px; height: 80px; background: rgb(230, 230, 230); }
	\\#s-cb { position: relative; width: 100px; height: 300px; }
	\\#s-box { position: absolute; left: 0; top: 60px; width: 100px; height: 100px; background: rgb(120, 0, 160); }

# A box adopted by a small layer that clips, inside `cb`, inside `outer`.
nested : Str, Str, Str, Str -> View(Model)
nested = |cell, outer, cb, box|
	el(
		"div",
		[attr("id", cell), attr("class", "cell")],
		[
			el(
				"div",
				[attr("id", outer)],
				[
					el(
						"div",
						[attr("id", cb)],
						[el("div", [attr("class", "layer")], [el("div", [attr("id", box), Html.on_click(|m| note(m, box))], [])])],
					),
				],
			),
		],
	)

view : View(Model)
view =
	el(
		"div",
		[attr("id", "clips")],
		[
			el("style", [], [text(css)]),
			el(
				"div",
				[attr("id", "top")],
				[
					el("button", [attr("id", "open-layer"), attr("type", "button"), Html.on_click(|m| { ..m, layer: True })], [text("Layer")]),
					el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, "|"))]),
				],
			),
			el(
				"div",
				[attr("id", "cell-g"), attr("class", "cell")],
				[
					el(
						"div",
						[attr("id", "g-cb")],
						[el("div", [attr("id", "group")], [el("div", [attr("id", "escaped"), Html.on_click(|m| note(m, "escaped"))], [])])],
					),
				],
			),
			nested("cell-c", "c-clip", "c-cb", "c-box"),
			el(
				"div",
				[attr("id", "cell-z"), attr("class", "cell")],
				[el("div", [attr("id", "z-clip")], [el("div", [attr("id", "z-box"), Html.on_click(|m| note(m, "z-box"))], [])])],
			),
			el(
				"div",
				[attr("id", "cell-d"), attr("class", "cell")],
				[el("div", [attr("id", "d-clip")], [el("div", [attr("id", "d-box"), Html.on_click(|m| note(m, "d-box"))], [])])],
			),
			nested("cell-t", "t-clip", "t-cb", "t-box"),
			nested("cell-s", "s-scroll", "s-cb", "s-box"),
			Html.show(
				|m| m.layer,
				el(
					"div",
					[attr("id", "layer")],
					[el("div", [attr("id", "layer-backdrop"), Html.on_click(|m| note({ ..m, layer: False }, "backdrop"))], [])],
				),
			),
		],
	)
