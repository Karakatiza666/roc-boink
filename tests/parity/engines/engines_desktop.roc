app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

import html.Html exposing [attr, el, text, on_click, show]
import html.Anim
import core.View
import core.Attr
import core.Ctx
import core.Lens

# Step E3 (docs/ANIMATION_ENGINES.md 9, 13): the CSS engine `html.Anim`, whose built-ins are Roc on
# the generic `keyframes` kind, held to the values of the old kinds of `core.Anim`. One app on two
# hosts. This is the desktop copy, a draft for step E2/E3 on the desktop (scripts/desktop.sh ui does
# not run it yet); engines_web.roc is the same app on the web (only the platform line differs).
# tests/e2e/parity.mjs runs the engines_*.txt scripts here (scripts/parity-web.sh).
#
# The app is the builtin app (tests/parity/builtin/builtin_web.roc, without its `#gen` part) and the
# flip app (tests/parity/flip/flip_web.roc) in one page, on `html.Anim` in place of `core.Anim`.
# The ids and the layout are those of the two apps: the flip buttons and lists come first (`#a` at
# 80 px), so the scripts copy the expected values of builtin_*.txt and flip_*.txt unchanged.
#
# Two user functions, written in this app on the generic calls:
# - `swish` (a transition on `keyframes`, 3 frames, 200 ms linear) on `#user` (part `#box5`,
#   `#toggle5`): opacity 0, 0.8, 1 and translateX 40, 10, 0 px at `t` 0, 0.5, 1.
# - `glide` (an `animate:` function on `move`, the symbolic delta) on the items `#ua` to `#ud` of
#   `#ulist`: `translate(calc(dx * u), calc(dy * u * 0.5))`, 200 ms linear. The y move is half the
#   delta.
Item : { id : Str }

Model : { open : Bool, open2 : Bool, open3 : Bool, open5 : Bool, items : List(Item) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { open: Bool.False, open2: Bool.False, open3: Bool.False, open5: Bool.False, items: all }

all : List(Item)
all = [{ id: "a" }, { id: "b" }, { id: "c" }, { id: "d" }]

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

## A user transition on `keyframes`: exact frames at 0, 50 and 100 %.
swish : {} -> Anim
swish = |{}| Anim.keyframes({ duration: 200, frames: [(0, "opacity: 0; transform: translateX(40px)"), (0.5, "opacity: 0.8; transform: translateX(10px)"), (1, "opacity: 1; transform: translateX(0px)")] })

## A user `animate:` function: the symbolic delta (`d.dx` is `var(--boink-dx)`), half way in y.
glide : {} -> Anim
glide = |{}| Anim.move({ duration: 200, css: |_t, u, d| "transform: translate(calc(${d.dx} * ${u.to_str()}), calc(${d.dy} * ${u.to_str()} * 0.5))" })

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\button { display: block; height: 20px; margin: 0; padding: 0; border: 0; }
	\\.list { position: relative; margin: 0; padding: 0; }
	\\.it { width: 100px; height: 20px; margin: 0; padding: 0; background: rgb(0, 0, 255); }
	\\.rm { width: 10px; height: 10px; }
	\\.k { width: 100px; height: 20px; margin: 0; padding: 0; background: rgb(0, 0, 255); }
	\\#css { transition: opacity 200ms linear; }
	\\#css[data-closed] { opacity: 0; }

box : Str, List(Attr(Model)) -> View(Model)
box = |id, attrs| el("div", [attr("id", id), attr("class", "k")].concat(attrs), [])

button : Str, (Model -> Model) -> View(Model)
button = |id, f| el("button", [attr("id", id), on_click(f)], [text(id)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			# The flip app (its rects: `#a` at 80 px, `#a2` at 160 px).
			button("rev", |m| { ..m, items: m.items.rev() }),
			button("drop", |m| { ..m, items: m.items.keep_if(|t| t.id != "b") }),
			button("back", |m| { ..m, items: [{ id: "b" }].concat(m.items.keep_if(|t| t.id != "b")) }),
			button("reset", |m| { ..m, items: all }),
			el(
				"div",
				[attr("id", "list"), attr("class", "list")],
				[Html.each(items_lens, |t| t.id, el("div", [Html.attr_of("id", |t| t.id), attr("class", "it"), Anim.animate(Anim.flip({ duration: 200, easing: "linear" })), Anim.outro(Anim.fade({ duration: 200, easing: "linear" }))], [el("button", [attr("class", "rm"), Html.on_click_remove({})], [])]))],
			),
			el(
				"div",
				[attr("id", "list2"), attr("class", "list")],
				[Html.each(items_lens, |t| t.id, el("div", [Html.attr_of("id", |t| "${t.id}2"), attr("class", "it"), Anim.animate(Anim.flip({ duration: 200, easing: "linear" }).always())], []))],
			),
			# The user `animate:` function (`#ua` at 240 px).
			el(
				"div",
				[attr("id", "ulist"), attr("class", "list")],
				[Html.each(items_lens, |t| t.id, el("div", [Html.attr_of("id", |t| "u${t.id}"), attr("class", "it"), Anim.animate(glide({}))], []))],
			),
			# The builtin app.
			button("toggle", |m| { ..m, open: !m.open }),
			button("toggle2", |m| { ..m, open2: !m.open2 }),
			show(
				|m| m.open,
				el(
					"div",
					[attr("id", "box")],
					[
						box("fade", [Anim.transition(Anim.fade({ duration: 200, easing: "linear" }))]),
						box("fly", [Anim.transition(Anim.fly({ duration: 200, easing: "linear", y: 20 }))]),
						box("slide", [Anim.transition(Anim.slide({ duration: 200, easing: "linear" }))]),
						box("scale", [Anim.transition(Anim.scale({ duration: 200, easing: "linear", start: 0.5 }))]),
						box("blur", [Anim.transition(Anim.blur({ duration: 200, easing: "linear", amount: 10 }))]),
						box("mix", [Anim.intro(Anim.fade({ duration: 200, easing: "linear", delay: 100 })), Anim.outro(Anim.fly({ duration: 200, easing: "linear", x: 40 }))]),
						box("def", [Anim.transition(Anim.fade({}))]),
						box("always", [Anim.transition(Anim.fade({ duration: 200, easing: "linear" }).always())]),
						box("css", [Anim.transition(Anim.css({}))]),
					],
				),
			),
			show(|m| m.open2, el("div", [attr("id", "part2")], [box("p2", [Anim.transition(Anim.fade({ duration: 200, easing: "linear" }))])])),
			button("toggle3", |m| { ..m, open3: !m.open3 }),
			show(
				|m| m.open3,
				el(
					"div",
					[attr("id", "box3")],
					[
						box("cust", [Anim.transition(Anim.custom({ duration: 200, css: |t, u| "opacity: ${t.to_str()}; transform: translateX(${(u * 40).to_str()}px); margin-left: ${(u * 8).to_str()}px" }))]),
						box("lin", [Anim.transition(Anim.fade({ duration: 200, easing: "linear(0, 0.25 50%, 1)" }))]),
						box("glob", [Anim.transition(Anim.fade({ duration: 200, easing: "linear" }).global().always())]),
					],
				),
			),
			button("toggle5", |m| { ..m, open5: !m.open5 }),
			show(|m| m.open5, el("div", [attr("id", "box5")], [box("user", [Anim.transition(swish({}))])])),
		],
	)
