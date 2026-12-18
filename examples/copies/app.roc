app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, class, class_of, each, each_sel, el, focus, on_click, on_click_select, on_click_with, scope, text, text_of]
import core.View
import core.Lens
import core.Ctx

# Writes that must stay in place (docs/BOINK_SIGNALS.md, 5.1).
# Each list has 50,000 numbers (400 KB). A button adds 1 to the first number.
# The host counts the bytes Roc allocates in a handler or reply (`app.stats.write`):
# a copy of a list shows as 400 KB or more (tests/e2e/copies_test.roc).
Group : { id : Str, xs : List(I64) }

Model : { big : List(I64), groups : List(Group), picks : List(Group), sel : Str, extra : List(Group) }

main = App.{ init!, view }

# The size depends on the flags, so the lists are built at run time. A
# constant list is static data, and its first write copies it.
init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| {
	size = 50_000 + flags.count_utf8_bytes()
	group_of = |id| { id, xs: List.repeat(0, size) }
	{ big: List.repeat(0, size), groups: ["a", "b", "c"].map(group_of), picks: ["p", "q"].map(group_of), sel: "", extra: ["x", "y"].map(group_of) }
}

# Add 1 to the first number. The list is used one time, so a unique list is written in place.
bump : List(I64) -> List(I64)
bump = |xs|
	match xs.update(0, |v| v + 1) {
		Ok(ys) => ys
		Err(_) => crash "empty list"
	}

first : List(I64) -> Str
first = |xs| (xs.first() ?? 0).to_str()

big_lens : Lens(Model, List(I64))
big_lens = Lens.new(|m| m.big, |m, f| { ..m, big: f(m.big) })

groups_lens : Lens(Model, List(Group))
groups_lens = Lens.new(|m| m.groups, |m, f| { ..m, groups: f(m.groups) })

picks_lens : Lens(Model, List(Group))
picks_lens = Lens.new(|m| m.picks, |m, f| { ..m, picks: f(m.picks) })

# An `each_computed` (the each of a filtered list) over a stored list: as in an `each`, an
# item handler with a Ctx reads its item in place, so its write copies the list of the item
# it bumps (docs/BOINK_SIGNALS.md 4.7 and 5.1).
extra_lens : Lens(Model, List(Group))
extra_lens = Lens.new(|m| m.extra, |m, f| { ..m, extra: f(m.extra) })

sel_lens : Lens(Model, Str)
sel_lens = Lens.new(|m| m.sel, |m, f| { ..m, sel: f(m.sel) })

view : View(Model)
view =
	el(
		"div",
		[],
		[
			# A root handler.
			el("button", [attr("id", "root"), on_click(|m| { ..m, big: bump(m.big) })], [text("root")]),
			# A handler in a focus.
			focus(big_lens, el("button", [attr("id", "focus"), on_click(bump)], [text("focus")])),
			# A labelled root handler through a lens: it writes `big`, which no list reads
			# (each list is in its own scope).
			el("button", [attr("id", "at"), on_click(|m| big_lens.modify(m, bump)).writes("big")], [text("at")]),
			el("p", [attr("id", "big")], [text_of(|m| first(m.big))]),
			el("ul", [], [scope("groups", each(groups_lens, |g| g.id, group))]),
			el("ol", [], [scope("picks|sel", each_sel(picks_lens, |g| g.id, sel_lens, pick))]),
			el("menu", [], [scope("extra", Html.each_computed(extra_lens, |g| g.id, group))]),
		],
	)

# An item: a handler, a handler with a Ctx, and a reply.
group : View(Group)
group =
	el(
		"li",
		[],
		[
			el("button", [class("inc"), on_click(|g| { ..g, xs: bump(g.xs) })], [text("+")]),
			el(
				"button",
				[
					class("ctx"),
					on_click_with(
						|g, ctx| {
							ctx.log!("ctx ${g.id}")
							{ ..g, xs: bump(g.xs) }
						},
					),
				],
				[text("ctx")],
			),
			el(
				"button",
				[
					class("later"),
					on_click_with(
						|g, ctx| {
							ctx.after!(0, |h| { ..h, xs: bump(h.xs) })
							g
						},
					),
				],
				[text("later")],
			),
			el("span", [], [text_of(|g| "${g.id}=${first(g.xs)}")]),
		],
	)

# An item of an `each_sel`: a handler, a handler with a Ctx, and a select.
pick : View(Html.Sel(Group))
pick =
	el(
		"li",
		[class_of(|w| if (w.selected()) "on" else "")],
		[
			el("button", [class("inc"), on_click(|w| w.map(|g| { ..g, xs: bump(g.xs) }))], [text("+")]),
			el(
				"button",
				[
					class("ctx"),
					on_click_with(
						|w, ctx| {
							ctx.log!("ctx ${w.item().id}")
							w.map(|g| { ..g, xs: bump(g.xs) })
						},
					),
				],
				[text("ctx")],
			),
			el("button", [class("sel"), on_click_select({})], [text("sel")]),
			el("span", [], [text_of(|w| "${w.item().id}=${first(w.item().xs)}")]),
		],
	)
