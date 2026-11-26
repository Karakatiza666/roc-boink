app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

import html.Html exposing [attr, el, text, on_click]
import core.View
import core.Lens
import core.Ctx
import html.Anim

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
#
# The size part (flip_size.txt, `#size` at the right): a FLIP
# where an item does not move but changes its size (docs/ANIMATION_ENGINES.md 3.1, "FLIP skip").
# `#slist` has `#s1` to `#s3` with `Anim.flip` (a `keyframes` FLIP, 200 ms, linear).
# `#swap` makes the first item half as wide (class `half`, 50 px) and swaps the two others;
# `#unswap` gives the first item its full width and the old order. The first item keeps its
# place and plays a scale.
#
# The E4 parts (docs/ANIMATION_ENGINES.md, `#e4` under the size part at the right): `#plist` has `#p1` and `#p2` with
# `Anim.flip` (200 ms, linear) and a delay of 100 ms (flip_delay.txt); `#olist` has `#o1` and
# `#o2` with `Anim.flip` (200 ms, linear) on their own `transform: translateX(5px)`
# (flip_own.txt). `#prev` and `#orev` reverse them.
Item : { id : Str }

SizeItem : { id : Str, class : Str }

Model : { items : List(Item), xs : List(Item), ys : List(Item), ss : List(SizeItem), ps : List(Item), os : List(Item) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { items: all, xs: xs_all, ys: ys_all, ss: ss_all, ps: [{ id: "p1" }, { id: "p2" }], os: [{ id: "o1" }, { id: "o2" }] }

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

ss_all : List(SizeItem)
ss_all = [{ id: "1", class: "it" }, { id: "2", class: "it" }, { id: "3", class: "it" }]

ss_swapped : List(SizeItem)
ss_swapped = [{ id: "1", class: "it half" }, { id: "3", class: "it" }, { id: "2", class: "it" }]

ss_lens : Lens(Model, List(SizeItem))
ss_lens = Lens.new(|m| m.ss, |m, f| { ..m, ss: f(m.ss) })

ps_lens : Lens(Model, List(Item))
ps_lens = Lens.new(|m| m.ps, |m, f| { ..m, ps: f(m.ps) })

os_lens : Lens(Model, List(Item))
os_lens = Lens.new(|m| m.os, |m, f| { ..m, os: f(m.os) })

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\button { display: block; width: 100px; height: 20px; margin: 0; padding: 0; border: 0; }
	\\.list { position: relative; margin: 0; padding: 0; }
	\\.it { width: 100px; height: 20px; margin: 0; padding: 0; background: rgb(0, 0, 255); }
	\\.rm { width: 10px; height: 10px; }
	\\.own { transform: translateX(5px); }
	\\.half { width: 50px; }
	\\#size { position: absolute; left: 100px; top: 0; }
	\\#e4 { position: absolute; left: 100px; top: 120px; }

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
			# The E4 parts, out of the flow at the right under the size part (x 100, y 120), so the
			# places above stay and a click does not scroll the 300 px high page of the web runner:
			# `#prev` at 120 px, `#p1` at 140 px, `#orev` at 180 px, `#o1` at 200 px.
			el(
				"div",
				[attr("id", "e4")],
				[
					el("button", [attr("id", "prev"), on_click(|m| { ..m, ps: m.ps.rev() })], [text("prev")]),
					el(
						"div",
						[attr("id", "plist"), attr("class", "list")],
						[Html.each(ps_lens, |t| t.id, el("div", [Html.attr_of("id", |t| t.id), attr("class", "it"), Html.animate(Anim.flip({ duration: 200, delay: 100, easing: "linear" }))], []))],
					),
					el("button", [attr("id", "orev"), on_click(|m| { ..m, os: m.os.rev() })], [text("orev")]),
					el(
						"div",
						[attr("id", "olist"), attr("class", "list")],
						[Html.each(os_lens, |t| t.id, el("div", [Html.attr_of("id", |t| t.id), attr("class", "it own"), Html.animate(Anim.flip({ duration: 200, easing: "linear" }))], []))],
					),
				],
			),
			# The size part, out of the flow at the right (x 100), so the places above stay and a
			# click does not scroll: `#swap` at 0 px, `#s1` at 40 px.
			el(
				"div",
				[attr("id", "size")],
				[
					el("button", [attr("id", "swap"), on_click(|m| { ..m, ss: ss_swapped })], [text("swap")]),
					el("button", [attr("id", "unswap"), on_click(|m| { ..m, ss: ss_all })], [text("unswap")]),
					el(
						"div",
						[attr("id", "slist"), attr("class", "list")],
						[Html.each(ss_lens, |t| t.id, el("div", [Html.attr_of("id", |t| "s${t.id}"), Html.attr_of("class", |t| t.class), Html.animate(Anim.flip({ duration: 200, easing: "linear" }))], []))],
					),
				],
			),
		],
	)
