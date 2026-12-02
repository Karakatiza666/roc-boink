import core.Ctx
import core.Io
import core.Lens
import core.Lift
import core.View

## The hidden-item cases (docs/BOINK_CONSOLIDATE.md RL2), in the core vocabulary only, so one
## model and one view run on the web, Blitz, native and macOS (the thin apps beside this
## file: hidden_acts.roc, hidden_tasks.roc and their `_macos` twins; the specs of those names
## in tests/spec/specs/). An item write through a list lens that computes its list (a
## filter, b and d hidden) must leave every other item of the stored list as it is, in its
## place. The first text prints the whole stored list in model order: the render law compares
## the view only, so it cannot see a hidden item that moved.
Hidden := [].{

	Item : { id : Str, done : Bool, n : U64 }

	Model : { items : List(Hidden.Item), only_done : Bool, sel : Str, note : U64 }

	init : {} -> Hidden.Model
	init = |{}| {
		items: [item("a", Bool.True), item("b", Bool.False), item("c", Bool.True), item("d", Bool.False)],
		only_done: Bool.True,
		sel: "",
		note: 0,
	}

	## Every way an item handler writes: pure, with a Ctx (it adds to its own item), the task
	## and the spawned task of a handler, and a handler with a Ctx in each kind of `each`.
	acts : View(Hidden.Model)
	acts =
		View.el(
			"vstack",
			[],
			[
				stored_list,
				controls,
				list([Lift.each(visible, |x| x.id, plain_row)]),
				list([Lift.each_eq(visible, |x| x.id, ctx_row("eq", 1_000))]),
				list([Lift.each_sel(visible, |x| x.id, sel, sel_row)]),
				list([Lift.each_with(visible, |x| x.id, note, with_row)]),
				list([Lift.each_computed(visible, |x| x.id, ctx_row("computed", 4_000))]),
				list([Lift.each(by_place, |x| x.id, ctx_row("place", 5_000))]),
				list([Lift.each(by_key, |x| x.id, ctx_row("key", 6_000))]),
			],
		)

	## Task nodes in the rows: each task writes at its start and 1000 ms later. A task start
	## is a handler with a Ctx that gives its item back unchanged.
	tasks : View(Hidden.Model)
	tasks =
		View.el(
			"vstack",
			[],
			[
				stored_list,
				controls,
				list([Lift.each(visible, |x| x.id, task_row(1))]),
				list([Lift.each_eq(visible, |x| x.id, task_row(10))]),
				list([Lift.each(by_place, |x| x.id, task_row(100))]),
				list([Lift.each(by_key, |x| x.id, effect_row(1_000))]),
			],
		)
}

item : Str, Bool -> Hidden.Item
item = |id, done| { id, done, n: 0 }

add : Hidden.Item, U64 -> Hidden.Item
add = |x, k| { ..x, n: x.n + k }

show_item : Hidden.Item -> Str
show_item = |x| "${x.id}${x.n.to_str()}"

# ---- lenses

items : Lens(Hidden.Model, List(Hidden.Item))
items = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

sel : Lens(Hidden.Model, Str)
sel = Lens.new(|m| m.sel, |m, f| { ..m, sel: f(m.sel) })

note : Lens(Hidden.Model, U64)
note = Lens.new(|m| m.note, |m, f| { ..m, note: f(m.note) })

shown : Hidden.Model, Hidden.Item -> Bool
shown = |m, x| !m.only_done or x.done

visible : Lens(Hidden.Model, List(Hidden.Item))
visible = Lens.filtered(items, shown, |x| x.id)

# A filter by hand, written back by position: the visible places take the new visible items
# in order.
by_place : Lens(Hidden.Model, List(Hidden.Item))
by_place =
	Lens.new(
		|m| m.items.keep_if(|x| shown(m, x)),
		|m, f| {
			st = m.items.fold(
				{ out: [], rest: f(m.items.keep_if(|x| shown(m, x))) },
				|acc, x|
					if shown(m, x) {
						match acc.rest {
							[next, .. as more] => { out: acc.out.append(next), rest: more }
							_ => acc
						}
					} else {
						{ out: acc.out.append(x), rest: acc.rest }
					},
			)
			{ ..m, items: st.out.concat(st.rest) }
		},
	)

# A filter by hand, written back by key: an item whose key is not in the new visible list
# keeps its old value.
by_key : Lens(Hidden.Model, List(Hidden.Item))
by_key =
	Lens.new(
		|m| m.items.keep_if(|x| shown(m, x)),
		|m, f| {
			after = f(m.items.keep_if(|x| shown(m, x)))
			{ ..m, items: m.items.map(|x| after.find_first(|y| y.id == x.id) ?? x) }
		},
	)

# ---- views

# The stored model: the list in model order, the selection and the shared note.
stored_list : View(Hidden.Model)
stored_list = View.el("text", [], [View.text_of(|m| "${Str.join_with(m.items.map(show_item), " ")} ${m.sel}/${m.note.to_str()}")])

controls : View(Hidden.Model)
controls =
	View.el(
		"hstack",
		[],
		[
			press("All", |m| { ..m, only_done: Bool.False }),
			press("Only done", |m| { ..m, only_done: Bool.True }),
			press("Mark d", |m| { ..m, items: m.items.map(|x| if (x.id == "d") { ..x, done: Bool.True } else x) }),
			press("Rotate", |m| { ..m, items: m.items.drop_first(1).concat(m.items.take_first(1)) }),
		],
	)

list : List(View(Hidden.Model)) -> View(Hidden.Model)
list = |rows| View.el("vstack", [], rows)

press : Str, (s -> s) -> View(s)
press = |name, f| View.el("button", [On("click", 0, Pure(|s, _, _, _| f(s)))], [View.text(name)])

press_with : Str, (s, Ctx(s) => s) -> View(s)
press_with = |name, f!| View.el("button", [On("click", 0, With(|s, _, _, _, ctx| f!(s, ctx)))], [View.text(name)])

plain_row : View(Hidden.Item)
plain_row =
	View.el(
		"hstack",
		[],
		[
			View.el("text", [], [View.text_of(show_item)]),
			press("pure", |x| add(x, 1)),
			press_with("ctx", |x, _ctx| add(x, 10)),
			press_with(
				"run",
				|x, ctx| {
					ctx.run!(
						|io| {
							io.write!(|y| add(y, 100))
							Ok({})
						},
					)
					x
				},
			),
			press_with(
				"spawn",
				|x, ctx| {
					ctx.spawn!(|_aw| |y| add(y, 200))
					x
				},
			),
			press_with(
				"reply",
				|x, ctx| {
					ctx.after!(0, |y| add(y, 400))
					x
				},
			),
		],
	)

ctx_row : Str, U64 -> View(Hidden.Item)
ctx_row = |name, k| View.el("hstack", [], [View.el("text", [], [View.text_of(show_item)]), press_with(name, |x, _ctx| add(x, k))])

sel_row : View(Lift.Sel(Hidden.Item))
sel_row = View.el("hstack", [], [View.el("text", [], [View.text_of(|w| show_item(w.item()))]), press_with("sel", |w, _ctx| w.map(|x| add(x, 2_000)))])

with_row : View(Lens.Shared(Hidden.Item, U64))
with_row =
	View.el(
		"hstack",
		[],
		[
			View.el("text", [], [View.text_of(|p| show_item(p.local))]),
			press_with("with", |p, _ctx| { local: add(p.local, 3_000), shared: p.shared + 1 }),
		],
	)

# Writes `k` at the task's start and again after 1000 ms.
twice! : Io(Hidden.Item), U64 => Try({}, [Canceled])
twice! = |io, k| {
	io.write!(|x| add(x, k))
	io.sleep!(1000)?
	io.write!(|x| add(x, k))
	Ok({})
}

task_row : U64 -> View(Hidden.Item)
task_row = |k| View.el("hstack", [], [View.el("text", [], [View.text_of(show_item)]), View.task("tick", |io| twice!(io, k))])

effect_row : U64 -> View(Hidden.Item)
effect_row = |k| View.el("hstack", [], [View.el("text", [], [View.text_of(show_item)]), View.effect(|x| x.id, |_, io| twice!(io, k))])
