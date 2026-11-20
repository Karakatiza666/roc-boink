import core.View
import core.Attr
import core.Lift
import core.Lens
import core.Ctx
import core.Await
import core.Io
import core.Remote
import core.TestHost

## The HTML frontend (layer 3): element, attribute and event names over the
## core IR (`View`). A namespace of functions, so the `View` type and its
## methods stay in the core package. Apps write `Html.el(...)` and type their
## views `View(Model)`.
Html :: [].{

	## The part an item of an `each_sel` reads (`Lift.Sel`).
	Sel(a) : Lift.Sel(a)

	## Static text.
	text : Str -> View(s)
	text = |t| View.text(t)

	## An element. The rows of a `table` go in a `tbody`, as the HTML parser puts them.
	el : Str, List(Attr(s)), List(View(s)) -> View(s)
	el = |tag, attrs, children| View.el(tag, attrs, children)

	## A static class.
	class : Str -> Attr(s)
	class = |c| Static("class", c)

	## A static attribute.
	attr : Str, Str -> Attr(s)
	attr = |name, value| Static(name, value)

	## A text node that reads the model.
	text_of : (s -> Str) -> View(s)
	text_of = |f| View.text_of(f)

	class_of : (s -> Str) -> Attr(s)
	class_of = |f| Hole(11, "class", View.str_fn(f))

	attr_of : Str, (s -> Str) -> Attr(s)
	attr_of = |name, f| Hole(11, name, View.str_fn(f))

	## A DOM property, for example `value`. The static backend writes it as an attribute.
	prop_of : Str, (s -> Str) -> Attr(s)
	prop_of = |name, f| Hole(12, name, View.str_fn(f))

	## A boolean attribute, for example `checked`.
	bool_of : Str, (s -> Bool) -> Attr(s)
	bool_of = |name, f| Hole(13, name, View.flag_fn(f))

	## One style property. All style properties of an element go in one `style` attribute.
	style_of : Str, (s -> Str) -> Attr(s)
	style_of = |name, f| Hole(14, name, View.str_fn(f))

	## A handler for `event`. It gets the event data (input value, key name).
	on : Str, (Str, s -> s) -> Attr(s)
	on = |event, k| On(event, 0, Pure(|s, _, _, ev| k(ev, s)))

	on_click : (s -> s) -> Attr(s)
	on_click = |k| On("click", 0, Pure(|s, _, _, _| k(s)))

	on_dblclick : (s -> s) -> Attr(s)
	on_dblclick = |k| On("dblclick", 0, Pure(|s, _, _, _| k(s)))

	on_blur : (s -> s) -> Attr(s)
	on_blur = |k| On("blur", 0, Pure(|s, _, _, _| k(s)))

	## The handler gets the new value of the field.
	on_input : (Str, s -> s) -> Attr(s)
	on_input = |k| Html.on("input", k)

	## The handler gets the key name, for example "Enter".
	on_key : (Str, s -> s) -> Attr(s)
	on_key = |k| Html.on("keydown", k)

	## A handler that can start effects through the Ctx.
	on_with : Str, (Str, s, Ctx(s) => s) -> Attr(s)
	on_with = |event, h!| On(event, 0, With(|s, _, _, ev, ctx| h!(ev, s, ctx)))

	on_click_with : (s, Ctx(s) => s) -> Attr(s)
	on_click_with = |h!| On("click", 0, With(|s, _, _, _, ctx| h!(s, ctx)))

	## Experimental (docs 11.8): a click starts a direct-style task (`Ctx.spawn!`).
	on_click_await : (Await => (s -> s)) -> Attr(s)
	on_click_await = |task!| On(
		"click",
		0,
		With(
			|s, _, _, _, ctx| {
				ctx.spawn!(task!)
				s
			},
		),
	)

	# ---- task handlers (docs/gpu/DESIGN.md 4.1, 5.1, 5.2) ----
	#
	# The same four as `Dvui`, with the same types, so a handler ports unchanged.
	# The order to reach for: a pure handler (`on_click`); a task node (`task`,
	# `task_of`, `load`) for work that follows the model; `on_*_run` and
	# `on_*_latest` for work the user starts; `on_*_with` + `Ctx` as the escape
	# hatch. Tasks need JSPI in the browser (`WebAssembly.Suspending`).

	## A click writes `pending` at once, then starts `task!`, owned by this
	## element's block (it is canceled when the block goes: its `show` hides, its
	## item is removed) and seeing the pending write:
	## `Html.on_click_run(|m| { ..m, status: "sending" }, submit!)`.
	on_click_run : (s -> s), (Io(s) => Try({}, [Canceled, ..e])) -> Attr(s)
	on_click_run = |pending, task!| On(
		"click",
		0,
		With(
			|s, _, _, _, ctx| {
				ctx.run!(task!)
				pending(s)
			},
		),
	)

	## `on_click_run` under a key: a second click cancels the running task first.
	on_click_latest : Str, (s -> s), (Io(s) => Try({}, [Canceled, ..e])) -> Attr(s)
	on_click_latest = |key, pending, task!| On(
		"click",
		0,
		With(
			|s, _, _, _, ctx| {
				ctx.latest!(key, task!)
				pending(s)
			},
		),
	)

	## Every input writes `pending` with the new value and restarts the task under
	## `key` (search as you type, autosave): the previous one is canceled in its
	## wait, so an older response never overwrites a newer one.
	on_input_latest : Str, (Str, s -> s), (Str, Io(s) => Try({}, [Canceled, ..e])) -> Attr(s)
	on_input_latest = |key, pending, task!| On(
		"input",
		0,
		With(
			|s, _, _, ev, ctx| {
				ctx.latest!(key, |io| task!(ev, io))
				pending(ev, s)
			},
		),
	)

	## The submit of a `form` (Enter in a field, a submit button). The page does
	## not load. It gets the value of the form's first text field ("" when it has
	## none); a form with more fields reads them from the model.
	on_submit : (Str, s -> s) -> Attr(s)
	on_submit = |k| Html.on("submit", k)

	## A submit writes `pending` with the text, then starts `task!` with it.
	on_submit_run : (Str, s -> s), (Str, Io(s) => Try({}, [Canceled, ..e])) -> Attr(s)
	on_submit_run = |pending, task!| On(
		"submit",
		0,
		With(
			|s, _, _, ev, ctx| {
				ctx.run!(|io| task!(ev, io))
				pending(ev, s)
			},
		),
	)

	## A task that runs while this node is mounted (`View.task`): it is canceled
	## when the node goes (its `show` hides, its item is removed).
	task : Str, (Io(s) => Try({}, [Canceled, ..e])) -> View(s)
	task = |name, task!| View.task(name, task!)

	## A task restarted when `key(model)` changes (`View.task_of`): the running one
	## is canceled first.
	task_of : (s -> Str), (Str, Io(s) => Try({}, [Canceled, ..e])) -> View(s)
	task_of = |key, task!| View.task_of(key, task!)

	## Keep a `Remote` loaded from `key(model)` (`View.load`): `Loading` when the
	## key changes, then `Ready` or `Failed`; a stale load never writes.
	load : (s -> Str), Lens(s, Remote(a, [Canceled, ..e])), (Str, Io(s) => Try(a, [Canceled, ..e])) -> View(s)
	load = |key, lens, load!| View.load(key, lens, load!)

	## Remove the item of the nearest `each` when `p` is true. Outside an `each` it does nothing.
	remove_if : Str, (Str, s -> Bool) -> Attr(s)
	remove_if = |event, p| RemoveIf(event, |s, _, _, ev| p(ev, s))

	on_click_remove : {} -> Attr(s)
	on_click_remove = |{}| Html.remove_if("click", |_, _| Bool.True)

	## A handler in an item of an `each` that writes the whole list, for
	## example to move an item. It gets the event data, the index of its item
	## and the list. All items of the list refresh. The element must be in the
	## item template, not in a `focus` in it. To select one item, use `each_sel`.
	on_list : Str, (Str, U64, List(s) -> List(s)) -> Attr(s)
	on_list = |event, f| OnList(event, f)

	on_click_list : (U64, List(s) -> List(s)) -> Attr(s)
	on_click_list = |f| OnList("click", |_, i, xs| f(i, xs))

	## A handler for `event` that writes only the part behind `lens`. The part
	## must not be or hold a list that an `each` shows, or an item of one, other
	## than the items around the handler. Then the refresh does not call the
	## keys holes and does not visit the other `each` items (6.6). The same as
	## `Html.on(event, |v, m| lens.modify(m, |a| k(v, a))).quiet()` (`Attr.quiet`),
	## which is the form to prefer; with `each_eq` lists the hint is rarely needed.
	on_at : Lens(s, a), Str, (Str, a -> a) -> Attr(s)
	on_at = |lens, event, k| On(event, 2, Pure(|s, _, _, ev| lens.modify(s, |a| k(ev, a))))

	## `on_input` that writes only the part behind `lens` (see `on_at`).
	on_input_at : Lens(s, a), (Str, a -> a) -> Attr(s)
	on_input_at = |lens, k| Html.on_at(lens, "input", k)

	## `on_click` that writes only the part behind `lens` (see `on_at`).
	on_click_at : Lens(s, a), (a -> a) -> Attr(s)
	on_click_at = |lens, k| Html.on_at(lens, "click", |_, a| k(a))

	## A handler for `event` that changes no item that stays in a list, other
	## than the items around the handler. It can add, remove and move items, and
	## write the model outside the items. The refresh mounts the new items and
	## does not call the holes of the kept items (4.6). The same as
	## `Html.on(event, k).keeps_items()` (`Attr.keeps_items`), the form to prefer.
	on_shape : Str, (Str, s -> s) -> Attr(s)
	on_shape = |event, k| On(event, 4, Pure(|s, _, _, ev| k(ev, s)))

	## `on_click` that changes no item that stays in a list (see `on_shape`).
	on_click_shape : (s -> s) -> Attr(s)
	on_click_shape = |k| On("click", 4, Pure(|s, _, _, _| k(s)))

	## In an item of an `each_sel`: on `event`, make this item the selected one.
	## Only the old and the new selected item refresh.
	on_select : Str -> Attr(Lift.Sel(a))
	on_select = |event| Select(event)

	on_click_select : {} -> Attr(Lift.Sel(a))
	on_click_select = |{}| Select("click")

	## liftC: a view of the part becomes a view of the whole. Paid one time, at build.
	focus : Lens(s, a), View(a) -> View(s)
	focus = |lens, child| Lift.focus(lens, child)

	## A `focus` that states it is disjoint from sibling scopes with a different
	## key. Deprecated: `focus_eq` (gates flavor) skips an unchanged part with
	## no promise to keep; a wrong key here leaves the view stale in release
	## builds. Kept until the next breaking release.
	focus_keyed : Str, Lens(s, a), View(a) -> View(s)
	focus_keyed = |key, lens, child| Keyed(key, Lift.focus(lens, child))

	## A keyed list. Each item reads only its own item.
	each : Lens(s, List(a)), (a -> Str), View(a) -> View(s)
	each = |lens, key, item| Lift.each(lens, key, item)

	## `each` over a list that `lens` computes, such as the visible items of a
	## filtered list (`Lift.each_computed`). `each` takes an item out of its list
	## while a handler with a `Ctx` runs (so the item's write is in place), which
	## a computed list's setter cannot undo; here every item write keeps the
	## list's length and order, and such a handler copies the parts of the item
	## it writes.
	each_computed : Lens(s, List(a)), (a -> Str), View(a) -> View(s)
	each_computed = |lens, key, item| Lift.each_computed(lens, key, item)

	## `each` with an equality gate (`Lift.each_eq`): after a full write, an
	## unchanged list costs one `==` and no keys call, and a changed list
	## refreshes only the items that are new or not `==` to their old value. A
	## plain handler is then about as cheap as `on_at` or `on_shape`. The item
	## type needs `==` (no functions inside). Signed zero: an item that changes
	## only from `0.0` to `-0.0` keeps its old text. Opt-in for now; it becomes
	## the default `each` at the next breaking release. The gate needs the gates
	## flavor of the platform (`platforms/shpadoinkle/gates.roc`, release
	## `shpadoinkle-signals-gates`); the default host has no gate engine (it
	## costs every app about 2.5 KB) and refreshes a gated list as an `each`.
	each_eq : Lens(s, List(a)), (a -> Str), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	each_eq = |lens, key, item| Lift.each_eq(lens, key, item)

	## `focus` with an equality gate (`Lift.focus_eq`): after a full write the
	## part refreshes only when it changed. No promise to keep (it replaces
	## `focus_keyed`). Opt-in for now, and on the gates flavor, as `each_eq`.
	focus_eq : Lens(s, a), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	focus_eq = |lens, child| Lift.focus_eq(lens, child)

	## `focus` with a parent policy (`Lift.focus_policy`): after every write
	## from inside the child the parent runs `policy` on the whole model
	## (derive, clamp, veto by resetting a draft, route a request field).
	focus_policy : Lens(s, a), (s -> s), View(a) -> View(s)
	focus_policy = |lens, policy, child| Lift.focus_policy(lens, policy, child)

	## `each` with a parent policy (`Lift.each_policy`): `policy(key, model)`
	## after every write from inside the item with that key. Item handlers
	## refresh every item on the default flavor; replies to an item's `Ctx`
	## refresh the other items only on the gates flavor (`each_eq`).
	each_policy : Lens(s, List(a)), (a -> Str), (Str, s -> s), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	each_policy = |lens, key, policy, item| Lift.each_policy(lens, key, policy, item)

	## A read-only view of a value derived from the model (`Lift.memo`): it
	## refreshes only when `project(model)` changed. No handlers inside. On
	## the gates flavor (`focus_eq`); elsewhere it refreshes as a `focus`.
	memo : (s -> k), View(k) -> View(s) where [k.is_eq : k, k -> Bool]
	memo = |project, child| Lift.memo(project, child)

	## A keyed list with a selection, as `createSelector` in Solid. `sel` is the
	## selected key ("" for none). An item reads its own item and whether it is
	## selected (`Html.Sel`). When the selected key changes, only the old and
	## the new selected item refresh. `on_select` in an item writes `sel`.
	each_sel : Lens(s, List(a)), (a -> Str), Lens(s, Str), View(Lift.Sel(a)) -> View(s)
	each_sel = |lens, key, sel, item| Lift.each_sel(lens, key, sel, item)

	## The part of a component with shared state: its own state (`local`) and
	## the shared state (`shared`). See `focus_shared` and `each_shared`.
	Shared(a, b) : Lens.Shared(a, b)

	## A view of the part behind `local` that also reads and writes the
	## `shared` field of the model. Inside, a composable typed on
	## `{ shared : { auth : Auth, .. }, .. }` works as at the root.
	focus_shared : Lens({ shared : b, ..r }, a), View(Lens.Shared(a, b)) -> View({ shared : b, ..r })
	focus_shared = |local, child| Lift.focus_shared(local, child)

	## `focus_shared` with any lens to the shared state.
	focus_with : Lens(s, a), Lens(s, b), View(Lens.Shared(a, b)) -> View(s)
	focus_with = |local, sh, child| Lift.focus_with(local, sh, child)

	## A keyed list whose items also read and write the `shared` field of the
	## model. When the shared state changes, after any write, all items
	## refresh. Other writes keep the rules of `each`: an item write refreshes
	## only its item. The list compares `Str.inspect` of the shared state, so
	## keep the shared state small.
	each_shared : Lens({ shared : b, ..r }, List(a)), (a -> Str), View(Lens.Shared(a, b)) -> View({ shared : b, ..r })
	each_shared = |lens, key, item| Lift.each_shared(lens, key, item)

	## `each_shared` with any lens to the shared state.
	each_with : Lens(s, List(a)), (a -> Str), Lens(s, b), View(Lens.Shared(a, b)) -> View(s)
	each_with = |lens, key, sh, item| Lift.each_with(lens, key, sh, item)

	## `each_shared` gated by `==` on the list and the shared state
	## (`Lift.each_shared_eq`) instead of a `Str.inspect` fingerprint: an
	## unchanged list and shared state cost two compares. Opt-in, on the gates
	## flavor, as `each_eq`.
	each_shared_eq : Lens({ shared : b, ..r }, List(a)), (a -> Str), View(Lens.Shared(a, b)) -> View({ shared : b, ..r }) where [a.is_eq : a, a -> Bool, b.is_eq : b, b -> Bool]
	each_shared_eq = |lens, key, item| Lift.each_shared_eq(lens, key, item)

	## `each_with` gated by `==` (`Lift.each_with_eq`). Gates flavor.
	each_with_eq : Lens(s, List(a)), (a -> Str), Lens(s, b), View(Lens.Shared(a, b)) -> View(s) where [a.is_eq : a, a -> Bool, b.is_eq : b, b -> Bool]
	each_with_eq = |lens, key, sh, item| Lift.each_with_eq(lens, key, sh, item)

	## Show `child` only when `f` is true.
	show : (s -> Bool), View(s) -> View(s)
	show = |f, child| View.show(f, child)

	## Pick a branch by key. `branch` runs one time for each key.
	switch : (s -> Str), (Str -> View(s)) -> View(s)
	switch = |f, branch| View.switch(f, branch)

	## Pick a branch by a value of a tag union (`View.switch_on`): a typo in a
	## case is a type error. A value missing from `cases` shows nothing.
	switch_on : (s -> k), List(k), (k -> View(s)) -> View(s) where [k.is_eq : k, k -> Bool]
	switch_on = |f, cases, branch| View.switch_on(f, cases, branch)

	## liftMC: show `child` on the `Ok` part, and nothing on `Err`.
	focus_try : Lens(s, Try(a, e)), View(a) -> View(s)
	focus_try = |lens, child| Lift.focus_try(lens, child)

	## A key event of a keyboard subscription. `key` is the logical key ("a",
	## "Enter"), `code` the physical key ("KeyA").
	KeyEvent : { key : Str, code : Str, ctrl : Bool, shift : Bool, alt : Bool, meta : Bool, repeat : Bool }

	## A file the user picked in a file input. Effects refer to it by `id`.
	FileInfo : { id : U32, name : Str, size : U64, mime : Str }

	## Run `k` each `ms` milliseconds while this node is mounted. `k` gets the time in ms since the Unix epoch.
	every : U64, (I64, s -> s) -> View(s)
	every = |ms, k| Sub("every", ms.to_str(), On("every", 0, Pure(|s, _, _, ev| k(I64.from_str(ev) ?? 0, s))))

	## Listen to `event` on the window while this node is mounted. `k` gets the key name of a key event, else "".
	on_window : Str, (Str, s -> s) -> View(s)
	on_window = |event, k| Sub("window", event, On(event, 0, Pure(|s, _, _, ev| k(ev, s))))

	## A document key subscription for `event` ("keydown" or "keyup"). An empty
	## `keys` list matches all keys. With `prevent`, the browser default of a matched key does not run.
	keyboard : Str, List(Str), Bool, (Html.KeyEvent, s -> s) -> View(s)
	keyboard = |event, keys, prevent, k| {
		arg = Str.join_with([event, if prevent "1" else "0"].concat(keys), "\n")
		Sub("key", arg, On(event, 0, Pure(|s, _, _, ev| k(key_event(ev), s))))
	}

	## All keydown events of the document.
	on_key_down : (Html.KeyEvent, s -> s) -> View(s)
	on_key_down = |k| Html.keyboard("keydown", [], Bool.False, k)

	## Values that JS sends to port `name` (`app.sendPort`).
	on_port : Str, (Str, s -> s) -> View(s)
	on_port = |name, k| Sub("port", name, On(name, 0, Pure(|s, _, _, ev| k(ev, s))))

	## Like `on_port`, with a Ctx.
	on_port_with : Str, (Str, s, Ctx(s) => s) -> View(s)
	on_port_with = |name, h!| Sub("port", name, On(name, 0, With(|s, _, _, ev, ctx| h!(ev, s, ctx))))

	## Back and forward in the browser history. `k` gets the new URL (path, query and fragment).
	on_url_change : (Str, s -> s) -> View(s)
	on_url_change = |k| Sub("url", "", On("url", 0, Pure(|s, _, _, ev| k(ev, s))))

	## The file picked in a file input.
	on_file : (Html.FileInfo, s -> s) -> Attr(s)
	on_file = |k| On("change", 0, Pure(|s, _, _, ev| k(file_info(ev), s)))

	## Like `on_file`, with a Ctx.
	on_file_with : (Html.FileInfo, s, Ctx(s) => s) -> Attr(s)
	on_file_with = |h!| On("change", 0, With(|s, _, _, ev, ctx| h!(file_info(ev), s, ctx)))

	## Static backend: the reference meaning of a view (`View.render`).
	render : View(s), s -> Str
	render = |view, model| View.render(view, model)
}

# Event data of a key subscription: key, code and flags, split by tabs.
# Flags: 1 ctrl, 2 shift, 4 alt, 8 meta, 16 repeat (www/runtime.js).
key_event : Str -> Html.KeyEvent
key_event = |ev| {
	parts = ev.split_on("\t")
	key = parts.get(0) ?? ""
	code = parts.get(1) ?? ""
	f = U64.from_str(parts.get(2) ?? "") ?? 0
	bit = |n| (f // n) % 2 == 1
	{ key, code, ctrl: bit(1), shift: bit(2), alt: bit(4), meta: bit(8), repeat: bit(16) }
}

# Event data of a file input: id, size, mime and name, split by tabs.
file_info : Str -> Html.FileInfo
file_info = |ev| {
	parts = ev.split_on("\t")
	{
		id: U32.from_str(parts.get(0) ?? "") ?? 0,
		size: U64.from_str(parts.get(1) ?? "") ?? 0,
		mime: parts.get(2) ?? "",
		name: Str.join_with(parts.drop_first(3), "\t"),
	}
}

expect Html.render(Html.el("p", [Html.class("a")], [Html.text("x < y & \"z\"")]), {}) == "<p class=\"a\">x &lt; y &amp; \"z\"</p>"

expect Html.render(Html.el("input", [Html.attr_of("value", |m| m), Html.bool_of("checked", |_| Bool.True)], []), "a\"b") == "<input value=\"a&quot;b\" checked>"

expect {
	e = key_event("a\tKeyA\t18")
	e.key == "a" and e.code == "KeyA" and e.shift and e.repeat and !e.ctrl and !e.alt and !e.meta
}

expect file_info("3\t79\ttext/plain\tnotes.txt") == { id: 3, size: 79, mime: "text/plain", name: "notes.txt" }

# The task handlers are `With` handlers of the right event (the host runs them
# with a `Ctx`; their pending write and the task start are in core `Ctx`).
expect {
	shape = |a|
		match a {
			On(e, m, With(_)) => "${e}:${m.to_str()}:with"
			_ => "other"
		}
	ok = |_| Ok({})
	ok2 = |_, _| Ok({})
	[
		shape(Html.on_click_run(|m| m, ok)),
		shape(Html.on_click_latest("k", |m| m, ok)),
		shape(Html.on_input_latest("k", |_, m| m, ok2)),
		shape(Html.on_submit_run(|_, m| m, ok2)),
	]
	== ["click:0:with", "click:0:with", "input:0:with", "submit:0:with"]
}

# A submit is a pure handler with the form's text; task handlers render as nothing.
expect {
	view = Html.el("form", [Html.on_submit(|v, m| "${m}${v}"), Html.on_submit_run(|v, m| "${m}${v}", |_, _| Ok({}))], [Html.el("button", [Html.on_click_run(|m| m, |_| Ok({}))], [Html.text("go")])])
	Html.render(view, "") == "<form><button>go</button></form>"
}

# Task nodes are core task nodes: a task, a task with a key, a load.
expect {
	view : View({ q : Str, r : Remote(Str, [Canceled]) })
	view = Html.el(
		"p",
		[],
		[
			Html.task("clock", |_| Ok({})),
			Html.task_of(|m| m.q, |_, _| Ok({})),
			Html.load(|m| "l${m.q}", Lens.new(|m| m.r, |m, f| { ..m, r: f(m.r) }), |_, _| Ok("x")),
		],
	)
	h = TestHost.start(view, { q: "a", r: Idle })
	h.tasks() == ["clock ", " a", " la"] and h.lawful() and Html.render(view, { q: "a", r: Idle }) == "<p></p>"
}
