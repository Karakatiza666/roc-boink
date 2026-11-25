app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	ui: "../../../packages/ui/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

import html.Html exposing [attr, class, el, text]
import ui.Ui
import core.View
import core.Ctx
import core.Lens

# The motion of the `packages/ui` components (step A10, docs/ANIMATION_DESIGN.md 8.8): one app
# on two hosts, held to the same values by the ui_*.txt scripts of this directory. This is the
# desktop copy; ui_web.roc is the same app on the other host (only the platform line and this
# line differ).
# scripts/parity-web.sh runs the scripts in headless Chromium (tests/e2e/parity.mjs), and
# scripts/desktop.sh ui runs them on the desktop (parity/ui/ui_*).
#
# The select's list, the menu's list, the dialog and its backdrop, and the toasts have
# `Html.transition(Anim.css({}))` in packages/ui/Ui.roc; `Ui.css` gives the motion. This app
# sets the times and easings with the `--ui-*` properties: 200 ms in and 100 ms out, linear,
# so the values half way are exact on both hosts.
Model : { fruit : Ui.Select, menu : Ui.Menu, dialog : Ui.Dialog, toasts : Ui.Toasts, log : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { fruit: Ui.select_state("pear"), menu: Ui.menu_state, dialog: Ui.dialog_state, toasts: Ui.toasts_state, log: "" }

css : Str
css =
	\\body { margin: 0; font-family: sans-serif; background: rgb(255, 255, 255); }
	\\:root { --ui-in: 200ms; --ui-out: 100ms; --ui-ease-in: linear; --ui-ease-out: linear; }
	\\.row { height: 32px; }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(Ui.css)]),
			el("style", [], [text(css)]),
			el("div", [class("row")], [Ui.select("fruit|fruit", "fruit", fruit_lens, |_| fruits)]),
			el("div", [class("row")], [Ui.menu("file", "File", menu_lens, items)]),
			el(
				"div",
				[class("row")],
				[
					el("button", [attr("id", "open"), attr("type", "button"), Ui.open_dialog(dialog_lens, "dlg", "#open")], [text("Open")]),
					el("button", [attr("id", "notify"), attr("type", "button"), Html.on_click(|m| { ..m, toasts: Ui.toast(m.toasts, "Saved") })], [text("Notify")]),
				],
			),
			el("p", [attr("id", "log")], [Html.text_of(|m| m.log)]),
			Ui.dialog("dlg", dialog_lens, "Rename", [el("button", [attr("id", "dlg-cancel"), attr("type", "button"), Ui.close_dialog(dialog_lens)], [text("Cancel")])]),
			Ui.toasts("toasts", toasts_lens),
		],
	)

fruits : List(Ui.Option)
fruits = [{ value: "apple", label: "Apple" }, { value: "pear", label: "Pear" }, { value: "plum", label: "Plum" }]

items : List(Ui.MenuItem(Model))
items = [{ label: "New", act: |m| { ..m, log: "new" } }, { label: "Save", act: |m| { ..m, log: "save" } }]

fruit_lens : Lens(Model, Ui.Select)
fruit_lens = Lens.new(|m| m.fruit, |m, f| { ..m, fruit: f(m.fruit) })

menu_lens : Lens(Model, Ui.Menu)
menu_lens = Lens.new(|m| m.menu, |m, f| { ..m, menu: f(m.menu) })

dialog_lens : Lens(Model, Ui.Dialog)
dialog_lens = Lens.new(|m| m.dialog, |m, f| { ..m, dialog: f(m.dialog) })

toasts_lens : Lens(Model, Ui.Toasts)
toasts_lens = Lens.new(|m| m.toasts, |m, f| { ..m, toasts: f(m.toasts) })
