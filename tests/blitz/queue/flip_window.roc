app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, on_click]
import core.View
import core.Lens
import core.Ctx
import html.Anim
import pf.Window

# Step E4 (docs/ANIMATION_ENGINES.md 12.3): a FLIP in a secondary window (Blitz only: the web
# has one document). The main window has `#mlist` (`#m1`, `#m2`); `#open` opens the window
# `#side`, which has `#wlist` (`#w1` to `#w3`). Both lists use the same `Anim.flip` spec
# (200 ms, linear), so its `@keyframes` rule is registered before `#side` opens: the new
# document must get the rules when it opens, and the FLIP record and play must use the
# window's own document. `#mrev` and `#wrev` reverse the lists. flip_window.txt.
Item : { id : Str }

Model : { side : Bool, ms : List(Item), ws : List(Item) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { side: Bool.False, ms: [{ id: "m1" }, { id: "m2" }], ws: [{ id: "w1" }, { id: "w2" }, { id: "w3" }] }

ms_lens : Lens(Model, List(Item))
ms_lens = Lens.new(|m| m.ms, |m, f| { ..m, ms: f(m.ms) })

ws_lens : Lens(Model, List(Item))
ws_lens = Lens.new(|m| m.ws, |m, f| { ..m, ws: f(m.ws) })

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\button { display: block; height: 20px; margin: 0; padding: 0; border: 0; }
	\\.list { position: relative; margin: 0; padding: 0; }
	\\.it { width: 100px; height: 20px; margin: 0; padding: 0; background: rgb(0, 0, 255); }

flip : Anim
flip = Anim.flip({ duration: 200, easing: "linear" })

list : Str, Lens(Model, List(Item)) -> View(Model)
list = |id, lens| el("div", [attr("id", id), attr("class", "list")], [Html.each(lens, |t| t.id, el("div", [Html.attr_of("id", |t| t.id), attr("class", "it"), Html.animate(flip)], []))])

main_view : View(Model)
main_view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "open"), on_click(|m| { ..m, side: Bool.True })], [text("open")]),
			el("button", [attr("id", "mrev"), on_click(|m| { ..m, ms: m.ms.rev() })], [text("mrev")]),
			list("mlist", ms_lens),
		],
	)

side_view : View(Model)
side_view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "wrev"), on_click(|m| { ..m, ws: m.ws.rev() })], [text("wrev")]),
			list("wlist", ws_lens),
		],
	)

view : View(Model)
view =
	el(
		"div",
		[],
		[
			Window.window([attr("id", "main_window"), Window.title("FLIP"), Window.size(200, 300)], main_view),
			Html.show(|m| m.side, Window.window([attr("id", "side"), Window.title("Side"), Window.size(200, 200)], side_view)),
		],
	)
