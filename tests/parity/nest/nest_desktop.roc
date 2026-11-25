app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

import html.Html exposing [attr, el, text, on_click, show]
import core.View
import core.Lens
import core.Ctx
import core.Io

# Step A5 follow-up (docs/ANIMATION_DESIGN.md 8.4; docs/gpu/blitz-design.md 12, A5): one app
# on two hosts, held to the same values by the nest_*.txt scripts of this directory. This is
# the desktop copy; nest_web.roc is the same app on the other host (only the platform line
# differs). A leaving block whose top nodes are also top nodes of a block that leaves and
# comes back.
#
# The `show` part holds only an `each`, so its range starts at the first live item. When
# item `y` leaves, its nodes stay after `x`, in the range of the part. The items have a
# spec that ends in `global`, so the part leaves too (the outro of `x`). `#x` fades in
# 200 ms, `#y` in 400 ms.
#
# `#blink` starts a task that hides the part and shows it again with no wait between: the
# two writes are applied in one turn, so the LEAVE and the REVIVE of the part come in one
# batch of ops.
Item : { id : Str }

Model : { a : Bool, items : List(Item) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { a: Bool.True, items: both }

both : List(Item)
both = [{ id: "x" }, { id: "y" }]

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

blink! : Io(Model) => Try({}, [Canceled])
blink! = |io| {
	io.write!(|m| { ..m, a: !m.a })
	io.write!(|m| { ..m, a: !m.a })
	Ok({})
}

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\.it { width: 100px; height: 20px; background: rgb(0, 0, 255); opacity: 1; }
	\\#x { transition: opacity 200ms linear; }
	\\#y { transition: opacity 400ms linear; }
	\\.it[data-closed] { opacity: 0; }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "a"), on_click(|m| { ..m, a: !m.a })], [text("a")]),
			el("button", [attr("id", "drop"), on_click(|m| { ..m, items: m.items.keep_if(|t| t.id != "y") })], [text("drop")]),
			el("button", [attr("id", "reset"), on_click(|m| { ..m, items: both })], [text("reset")]),
			el(
				"button",
				[
					attr("id", "blink"),
					Html.on_click_with(
						|m, ctx| {
							ctx.run!(blink!)
							m
						},
					),
				],
				[text("blink")],
			),
			el(
				"div",
				[attr("id", "box")],
				[show(|m| m.a, Html.each(items_lens, |t| t.id, el("div", [Html.attr_of("id", |t| t.id), attr("class", "it"), attr("data-boink-t", "css global")], [])))],
			),
		],
	)
