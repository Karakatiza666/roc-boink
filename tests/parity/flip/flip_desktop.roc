app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

import html.Html exposing [attr, el, text, on_click]
import core.View
import core.Lens
import core.Ctx
import core.Anim

# Step A8 (docs/ANIMATION_DESIGN.md 8.6): FLIP of keyed `each` items. One app on two hosts,
# held to the same values by the flip_*.txt scripts of this directory. This is the desktop
# copy (scripts/desktop.sh ui); flip_web.roc is the same app on the other host (only the
# platform line differs).
#
# `#list` has the items `#a` to `#d` (20 px high, one under the other), each with
# `Anim.flip` (200 ms, linear) and a fade outro (200 ms, linear), so the values at fixed times
# are exact. `#list2` shows the same items (`#a2` to `#d2`) with `Anim.flip(...).always()`
# and no outro: it moves under reduced motion too. The buttons: `#rev` reverses the list,
# `#drop` removes `b`, `#back` puts `b` first, `#reset` gives `a b c d`. The `.rm` button of
# an item of `#list` removes its own item (`Html.on_click_remove`: the engine's drop-self path).
#
# The batch part (flip_batch.txt, after `#list2`): two keyed lists in one batch. `#xlist` has
# `#x1` and `#x2`, `#ylist` under it has `#y1` to `#y3`, both with `Anim.flip` (200 ms,
# linear). `#mix` removes `x1` and reverses the y items in one update; `#unmix` puts `x1`
# back and gives `y1 y2 y3`. The op of `#xlist` moves `#ylist` before the FLIP op of `#ylist`
# comes, so the old places of the y items must be kept before the batch.
Item : { id : Str }

Model : { items : List(Item), xs : List(Item), ys : List(Item) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { items: all, xs: xs_all, ys: ys_all }

all : List(Item)
all = [{ id: "a" }, { id: "b" }, { id: "c" }, { id: "d" }]

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

xs_all : List(Item)
xs_all = [{ id: "x1" }, { id: "x2" }]

ys_all : List(Item)
ys_all = [{ id: "y1" }, { id: "y2" }, { id: "y3" }]

xs_lens : Lens(Model, List(Item))
xs_lens = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })

ys_lens : Lens(Model, List(Item))
ys_lens = Lens.new(|m| m.ys, |m, f| { ..m, ys: f(m.ys) })

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\button { display: block; height: 20px; margin: 0; padding: 0; border: 0; }
	\\.list { position: relative; margin: 0; padding: 0; }
	\\.it { width: 100px; height: 20px; margin: 0; padding: 0; background: rgb(0, 0, 255); }
	\\.rm { width: 10px; height: 10px; }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "rev"), on_click(|m| { ..m, items: m.items.rev() })], [text("rev")]),
			el("button", [attr("id", "drop"), on_click(|m| { ..m, items: m.items.keep_if(|t| t.id != "b") })], [text("drop")]),
			el("button", [attr("id", "back"), on_click(|m| { ..m, items: [{ id: "b" }].concat(m.items.keep_if(|t| t.id != "b")) })], [text("back")]),
			el("button", [attr("id", "reset"), on_click(|m| { ..m, items: all })], [text("reset")]),
			el(
				"div",
				[attr("id", "list"), attr("class", "list")],
				[Html.each(items_lens, |t| t.id, el("div", [Html.attr_of("id", |t| t.id), attr("class", "it"), Html.animate(Anim.flip({ duration: 200, easing: "linear" })), Html.outro(Anim.fade({ duration: 200, easing: "linear" }))], [el("button", [attr("class", "rm"), Html.on_click_remove({})], [])]))],
			),
			el(
				"div",
				[attr("id", "list2"), attr("class", "list")],
				[Html.each(items_lens, |t| t.id, el("div", [Html.attr_of("id", |t| "${t.id}2"), attr("class", "it"), Html.animate(Anim.flip({ duration: 200, easing: "linear" }).always())], []))],
			),
			# The batch part (`#mix` at 240 px, `#x1` at 280 px, `#y1` at 320 px).
			el("button", [attr("id", "mix"), on_click(|m| { ..m, xs: m.xs.keep_if(|t| t.id != "x1"), ys: m.ys.rev() })], [text("mix")]),
			el("button", [attr("id", "unmix"), on_click(|m| { ..m, xs: xs_all, ys: ys_all })], [text("unmix")]),
			el(
				"div",
				[attr("id", "xlist"), attr("class", "list")],
				[Html.each(xs_lens, |t| t.id, el("div", [Html.attr_of("id", |t| t.id), attr("class", "it"), Html.animate(Anim.flip({ duration: 200, easing: "linear" }))], []))],
			),
			el(
				"div",
				[attr("id", "ylist"), attr("class", "list")],
				[Html.each(ys_lens, |t| t.id, el("div", [Html.attr_of("id", |t| t.id), attr("class", "it"), Html.animate(Anim.flip({ duration: 200, easing: "linear" }))], []))],
			),
		],
	)
