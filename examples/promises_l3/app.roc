app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, each, el, focus, on_click, on_click_shape, on_click_with, scope, text, text_of]
import core.View
import core.Lens
import core.Ctx

# A test app for the debug check (its specs: examples/promises_l3/specs/).
# Each button breaks one promise the types do not enforce (docs 6.7) on purpose:
# duplicate `each` keys, two label scopes whose labels miss what they read, an item
# label (`items[]`) on a handler that changes the list, a shape handler that changes a
# kept item, and replies
# and a task that capture the model or a deep part of it. Do not copy these patterns.
# The long strings and lists are built at run time: constant data has no refcount (docs 8).
Row : { name : Str, tags : List(Str) }

Group : { title : Str, inner : { names : List(Str) } }

Model : { items : List(Str), a : I64, log : List(Str), first : Str, rows : List(Row), groups : List(Group), motto : Str, held : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| {
	heap = |text| Str.concat(flags, text)
	# Rows 0 and 1 share their name: sharing inside the model is not a capture.
	shared = heap("row name zero and one")
	{
		items: ["k0", "k1"],
		a: 0,
		log: [flags, heap("a log line long enough for the heap")],
		first: "",
		rows: [
			{ name: shared, tags: [heap("tag of row zero, on the heap")] },
			{ name: shared, tags: [heap("tag of row one, on the heap")] },
			{ name: heap("row name two, on the heap"), tags: [] },
		],
		groups: [{ title: heap("group title, on the heap"), inner: { names: [heap("group name, on the heap")] } }],
		motto: motto_text,
		held: "",
	}
}

# A top-level constant: static data with refcount 0.
motto_text : Str
motto_text = "a constant string, not on the heap"

# The tail of the `stale` button's strings: long, so their blocks are of a size nothing else takes.
stale_text : Str
stale_text = " a string for the stale button, long enough that its block is of a size class of its own, well past the other strings of this app and the closures of its replies"

no_row : {} -> Row
no_row = |{}| { name: "", tags: [] }

no_group : {} -> Group
no_group = |{}| { title: "", inner: { names: [] } }

# A button with a handler that starts a reply which waits 600 s, so the reply stays during the next updates.
waiting : Str, (Model -> (Model -> Model)) -> View(Model)
waiting = |id, reply_of|
	el(
		"button",
		[
			attr("id", id),
			on_click_with(
				|m, ctx| {
					ctx.after!(600_000, reply_of(m))
					m
				},
			),
		],
		[text(id)],
	)

items_lens : Lens(Model, List(Str))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

# The key of an item is its first word.
item_key : Str -> Str
item_key = |k| k.split_on(" ").first() ?? k

# Both keyed scopes use this lens, so they are not disjoint.
a_lens : Lens(Model, I64)
a_lens = Lens.new(|m| m.a, |m, f| { ..m, a: f(m.a) })

view : View(Model)
view =
	el(
		"div",
		[],
		[
			# Wrong: the new key is the key of item 0.
			el("button", [attr("id", "dup"), on_click(|m| { ..m, items: m.items.append("k0") })], [text("dup")]),
			# Wrong: an item label (`items[]`: items of the list, which stays) on a handler that
			# adds an item.
			el("button", [attr("id", "items"), on_click(|m| { ..m, items: m.items.append("q${m.items.len().to_str()}") }).writes("items[]")], [text("items")]),
			# Wrong: a shape handler that changes item "k1", which stays in the list.
			el("button", [attr("id", "shape"), on_click_shape(|m| { ..m, items: m.items.map(|k| if (k == "k1") "k1 changed" else k) })], [text("shape")]),
			# Fix the list again with a root handler.
			el("button", [attr("id", "reset"), on_click(|m| { ..m, items: ["k0", "k1"] })], [text("reset")]),
			el("ul", [], [scope("items", each(items_lens, item_key, el("li", [], [text_of(|k| k)])))]),
			# Wrong: the scopes "x" and "y" claim disjoint places, but both read `a`.
			scope("x", focus(a_lens, el("button", [attr("id", "x"), on_click(|n| n + 1)], [text_of(|n| "x=${n.to_str()}")]))),
			scope("y", focus(a_lens, el("span", [attr("id", "y")], [text_of(|n| "y=${n.to_str()}")]))),
			# Wrong: the reply keeps the model of the click, so the next write to `log` copies it.
			el(
				"button",
				[
					attr("id", "capture"),
					on_click_with(
						|m, ctx| {
							ctx.after!(600_000, |_| m)
							m
						},
					),
				],
				[text_of(|m| "capture ${m.log.len().to_str()}")],
			),
			el("button", [attr("id", "log"), on_click(|m| { ..m, log: m.log.append("x") })], [text("log")]),
			# Right: a dropped last item leaves its old string pointer in the list's spare capacity.
			# The new string takes the freed block, and two replies hold it. Not a part of the model.
			el(
				"button",
				[
					attr("id", "stale"),
					on_click_with(
						|m, ctx| {
							grown = m.log.append(Str.concat(m.log.first() ?? "", stale_text))
							log = grown.drop_at(grown.len() - 1)
							fresh = Str.concat(m.log.first() ?? "", stale_text)
							ctx.after!(600_000, |s| { ..s, held: fresh })
							ctx.after!(600_000, |s| { ..s, held: fresh })
							{ ..m, log }
						},
					),
				],
				[text("stale")],
			),
			# Right: two parts of the model share a string. That is not a capture.
			el("button", [attr("id", "share"), on_click(|m| { ..m, first: m.log.get(1) ?? "" })], [text_of(|m| "share ${m.first}")]),
			# Right: the reply holds a new string built from an item, not the item.
			waiting(
				"copy",
				|m| {
					label = "row: ${(m.rows.first() ?? no_row({})).name}"
					|s| { ..s, held: label }
				},
			),
			# Right: the reply holds constant data of the model. It has no refcount (docs 8).
			waiting(
				"constant",
				|m| {
					motto = m.motto
					|s| { ..s, held: motto }
				},
			),
			# Wrong: the reply holds one item of a list (its name is also in row 1).
			waiting(
				"item",
				|m| {
					row = m.rows.first() ?? no_row({})
					|s| { ..s, held: row.name, a: row.tags.len().to_i64_wrap() }
				},
			),
			# Wrong: the reply holds a list in a nested record of an item.
			waiting(
				"nested",
				|m| {
					names = match m.groups.first() ?? no_group({}) {
						{ inner: { names: ns }, title: _ } => ns
					}
					|s| { ..s, a: names.len().to_i64_wrap() }
				},
			),
			# Wrong: the reply holds the string of an item.
			waiting(
				"string",
				|m| {
					name = (m.rows.get(2) ?? no_row({})).name
					|s| { ..s, held: name }
				},
			),
			# Wrong: a task holds the tags of an item.
			el(
				"button",
				[
					attr("id", "task"),
					on_click_with(
						|m, ctx| {
							tags = (m.rows.get(1) ?? no_row({})).tags
							ctx.spawn!(
								|aw| {
									aw.sleep!(600_000)
									|s| { ..s, a: tags.len().to_i64_wrap() }
								},
							)
							m
						},
					),
				],
				[text("task")],
			),
			el("span", [attr("id", "held")], [text_of(|m| m.held)]),
		],
	)
