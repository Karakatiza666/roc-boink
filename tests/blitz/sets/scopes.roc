app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx
import core.Lens
import core.Attr

# Label scopes (`Html.scope`) and handler write labels (`.writes`) of WRITES W2
# (docs/BOINK_WRITES.md 3.1, 3.5) on the plain Blitz platform: the view is lowered
# by `Template.lower_checked`, and the Blitz engine reads its sets, so a write skips
# the holes whose labels it misses (tests/blitz/sets/scopes.txt, scripts/blitz.sh sets).
#
# - A handler with `.writes(...)` has an ON op whose event is "click status": the host
#   must give the DOM the event alone (`Handler.name`), else the click never arrives.
# - The Load button's reply (`ctx.after!`, a task on the Blitz host that writes on its fiber)
#   and the Run task (`ctx.run!`: a write on its fiber and a `defer!`, applied at the end
#   of its scope) keep the labels of the label scope around their handler, not the
#   handler's own `.writes`: their refresh skips the holes of other scopes.
#
# scripts/blitz.sh makes the same view without labels from this file by replacing the
# bodies of `scope` and `writes` (keep each a one-line definition), and the mutant whose
# Load scope says less than its reply writes (`"status loads"` -> `"status"`).
Item : { id : Str, title : Str, done : Bool }

Model : { draft : Str, items : List(Item), next_id : U64, count : U64, status : Str, loads : U64, busy : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { draft: "", items: [], next_id: 0, count: 0, status: "idle", loads: 0, busy: False }

scope : Str, View(Model) -> View(Model)
scope = |labels, v| Html.scope(labels, v)

writes : Attr(Model), Str -> Attr(Model)
writes = |a, labels| a.writes(labels)

view : View(Model)
view =
	el(
		"div",
		[],
		[
			# Typing writes `draft` (the scope); Enter also adds an item.
			scope(
				"draft",
				el(
					"input",
					[
						attr("id", "new"),
						Html.prop_of("value", |m| m.draft),
						Html.on_input(|v, m| { ..m, draft: v }),
						writes(Html.on_key(|e, m| if (e.key == "Enter") add(m) else m), "draft /items /next_id"),
					],
					[],
				),
			),
			scope("items", el("ul", [attr("id", "list")], [Html.each(items_lens, |t| t.id, item)])),
			scope("items", el("span", [attr("id", "left")], [text_of(|m| "${left(m).to_str()} left")])),
			scope("count", el("button", [attr("id", "inc"), Html.on_click(|m| { ..m, count: m.count + 1 })], [text_of(|m| m.count.to_str())])),
			# The reply writes `status` and `loads`: the scope names both.
			scope(
				"status loads",
				el(
					"div",
					[],
					[
						el(
							"button",
							[
								attr("id", "load"),
								writes(
									Html.on_click_with(
										|m, ctx| {
											ctx.after!(30, |x| { ..x, status: "loaded", loads: x.loads + 1 })
											{ ..m, status: "loading" }
										},
									),
									"status",
								),
							],
							[text("Load")],
						),
						el("span", [attr("id", "status")], [text_of(|m| m.status)]),
					],
				),
			),
			scope("loads", el("span", [attr("id", "loads")], [text_of(|m| m.loads.to_str())])),
			# A task: a write on its fiber, and a `defer!` at the end of its scope.
			scope(
				"busy status",
				el(
					"div",
					[],
					[
						el(
							"button",
							[
								attr("id", "run"),
								writes(
									Html.on_click_with(
										|m, ctx| {
											ctx.run!(
												|io| {
													io.defer!(|x| { ..x, busy: False })
													io.sleep!(30)?
													io.write!(|x| { ..x, status: "ran" })
													Ok({})
												},
											)
											{ ..m, busy: True }
										},
									),
									"busy",
								),
							],
							[text("Run")],
						),
						el("span", [attr("id", "busy")], [text_of(|m| if (m.busy) "busy" else "free")]),
					],
				),
			),
			# Outside any scope: it reads all, so every write calls it.
			el("p", [attr("id", "summary")], [text_of(|m| "${m.count.to_str()} count, ${m.items.len().to_str()} items")]),
		],
	)

item : View(Item)
item = el("li", [Html.class_of(|t| if (t.done) "done" else ""), Html.on_click(|t| { ..t, done: !t.done })], [text_of(|t| t.title)])

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

left : Model -> U64
left = |m| m.items.count_if(|t| !t.done)

add : Model -> Model
add = |m| {
	title = m.draft.trim()
	if title.is_empty() {
		m
	} else {
		{ ..m, items: m.items.append({ id: "i${m.next_id.to_str()}", title, done: False }), draft: "", next_id: m.next_id + 1 }
	}
}
