app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# Desktop work queue Q1 and Q2 (docs/gpu/blitz-design.md 12, "Desktop work queue"): markup
# that must behave on the Blitz host as in a browser (fixed.txt, disabled.txt).
#
# Q1: a modal layer (a fixed, z-indexed wrapper) holding a fixed backdrop and a fixed box,
# the shape `packages/ui` avoids (Blitz patch 0019); a dialog centred with a transform
# (patch 0021: getBoundingClientRect); a fixed, z-indexed bar over a document that scrolls
# (patch 0020). Q2: disabled controls get no click (patch 0022), also inside a clickable
# card and on the control's own text.
Model : { layer : Bool, centred : Bool, log : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { layer: False, centred: False, log: [] }

note : Model, Str -> Model
note = |m, line| { ..m, log: m.log.append(line) }

css : Str
css =
	\\body { margin: 0; font-size: 14px; line-height: 20px; color: rgb(20, 20, 20); background: rgb(255, 255, 255); }
	\\button { font-size: 14px; padding: 2px 8px; margin: 4px; }
	\\#bar { position: fixed; top: 0; right: 0; left: 0; height: 32px; z-index: 5; background: rgb(40, 100, 220); }
	\\#page { padding-top: 40px; }
	\\#tall { height: 900px; background: linear-gradient(rgb(255, 255, 255), rgb(200, 200, 200)); }
	\\#layer { position: fixed; inset: 0; z-index: 20; }
	\\#layer-backdrop { position: fixed; inset: 0; z-index: 10; background: rgba(0, 0, 0, 0.4); }
	\\#layer-box { position: fixed; top: 80px; left: 60px; width: 200px; padding: 12px; z-index: 11; background: white; }
	\\#centred-backdrop { position: fixed; inset: 0; z-index: 20; background: rgba(0, 0, 0, 0.4); }
	\\#centred { position: fixed; top: 50%; left: 50%; transform: translate(-50%, -50%); width: 220px; padding: 12px; z-index: 21; background: white; }
	\\#card { padding: 8px; background: rgb(240, 240, 220); }

view : View(Model)
view =
	el(
		"div",
		[attr("id", "shapes")],
		[
			el("style", [], [text(css)]),
			el("div", [attr("id", "bar")], [el("button", [attr("id", "bar-btn"), attr("type", "button"), Html.on_click(|m| note(m, "bar"))], [text("Bar")])]),
			el(
				"div",
				[attr("id", "page")],
				[
					el("button", [attr("id", "open-layer"), attr("type", "button"), Html.on_click(|m| { ..m, layer: True })], [text("Layer")]),
					el("button", [attr("id", "open-centred"), attr("type", "button"), Html.on_click(|m| { ..m, centred: True })], [text("Centred")]),
					el(
						"div",
						[attr("id", "card"), Html.on_click(|m| note(m, "card"))],
						[
							el("button", [attr("id", "off"), attr("type", "button"), attr("disabled", ""), Html.on_click(|m| note(m, "off"))], [el("span", [attr("id", "off-text")], [text("Off")])]),
							el("button", [attr("id", "on"), attr("type", "button"), Html.on_click(|m| note(m, "on"))], [text("On")]),
							el("input", [attr("id", "off-check"), attr("type", "checkbox"), attr("disabled", ""), Html.on_click(|m| note(m, "off-check click")), Html.on("change", |v, m| note(m, "off-check ${v}"))], []),
						],
					),
					el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, "|"))]),
					el("div", [attr("id", "tall")], []),
				],
			),
			Html.show(
				|m| m.layer,
				el(
					"div",
					[attr("id", "layer")],
					[
						el("div", [attr("id", "layer-backdrop"), Html.on_click(|m| note({ ..m, layer: False }, "layer backdrop"))], []),
						el(
							"div",
							[attr("id", "layer-box")],
							[
								el("p", [], [text("A box in a layer.")]),
								el("button", [attr("id", "layer-ok"), attr("type", "button"), Html.on_click(|m| note({ ..m, layer: False }, "layer ok"))], [text("OK")]),
							],
						),
					],
				),
			),
			Html.show(
				|m| m.centred,
				el(
					"div",
					[attr("id", "centred-modal")],
					[
						el("div", [attr("id", "centred-backdrop"), Html.on_click(|m| note({ ..m, centred: False }, "centred backdrop"))], []),
						el(
							"div",
							[attr("id", "centred")],
							[
								el("p", [], [text("A centred dialog.")]),
								el("button", [attr("id", "centred-cancel"), attr("type", "button"), Html.on_click(|m| note({ ..m, centred: False }, "centred cancel"))], [text("Cancel")]),
								el("button", [attr("id", "centred-ok"), attr("type", "button"), Html.on_click(|m| note({ ..m, centred: False }, "centred ok"))], [text("OK")]),
							],
						),
					],
				),
			),
		],
	)
