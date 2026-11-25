app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import html.Html exposing [attr, el, text, on_click, show]
import core.View
import core.Ctx
import core.Anim
import "dialog_tw.css" as tw : Str

# The dialog test of step A4 (docs/ANIMATION_DESIGN.md 8): one app on two hosts, held to the
# same values by the dialog_*.txt scripts of this directory. This is the web copy;
# dialog_desktop.roc is the same app on the other host (only the platform line differs).
# tests/e2e/parity.mjs runs the scripts here, in headless Chromium (scripts/parity-web.sh).
#
# A `show` part with two elements that have `Html.transition(Anim.css({}))`: `#dlg` with plain
# CSS (`[data-closed]`), `#tw` with Tailwind v4 (`data-closed:opacity-0`). Both fade in
# 200 ms (linear) when the part mounts, and out when it goes: the part leaves, so its nodes
# stay until the fade ended. Under reduced motion neither has a transition.
#
# dialog_tw.css is Tailwind v4.3.5's output for this app (scripts/tailwind.sh -i
# dialog_tw_in.css -o dialog_tw.css, in this directory).
Model : { open : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { open: Bool.False }

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\#dlg { width: 100px; height: 20px; background: rgb(0, 0, 255); opacity: 1; transition: opacity 200ms linear; }
	\\#dlg[data-closed] { opacity: 0; }
	\\@media (prefers-reduced-motion: reduce) { #dlg { transition: none; } }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(tw)]),
			el("style", [], [text(css)]),
			el("button", [attr("id", "toggle"), on_click(|m| { ..m, open: !m.open })], [text("toggle")]),
			show(
				|m| m.open,
				el(
					"div",
					[attr("id", "box")],
					[
						el("div", [attr("id", "dlg"), Html.transition(Anim.css({}))], [el("button", [attr("id", "close"), on_click(|m| { ..m, open: Bool.False })], [text("close")])]),
						el("div", [attr("id", "tw"), Html.transition(Anim.css({})), attr("class", "h-5 w-24 bg-blue-700 transition-opacity duration-200 ease-linear data-closed:opacity-0 motion-reduce:transition-none")], []),
					],
				),
			),
		],
	)
