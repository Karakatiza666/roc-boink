# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
import core.View
import core.Attr
import core.Lazy
import core.Lift
import core.Lens
import core.Ctx
import core.Await
import core.Io
import core.Http
import core.Query
import core.TestHost
import Anim
import core.Motion
import core.Input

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

	## A DOM property: `value`, `checked`, `selected`, `selectedIndex`, `indeterminate`, `muted`,
	## `scrollTop` or `scrollLeft`, with the attribute of the same name. Another name is an
	## attribute only. The static backend writes it as an attribute.
	prop_of : Str, (s -> Str) -> Attr(s)
	prop_of = |name, f| Hole(12, name, View.str_fn(f))

	## A boolean attribute, for example `checked`, and the property when it is one of `prop_of`.
	bool_of : Str, (s -> Bool) -> Attr(s)
	bool_of = |name, f| Hole(13, name, View.flag_fn(f))

	## One style property. All style properties of an element go in one `style` attribute. A
	## value that is more than the value of one property is left out (`View.keeps_style`): one
	## with a `;` or `!important`, or with an open bracket, string or comment.
	style_of : Str, (s -> Str) -> Attr(s)
	style_of = |name, f| Hole(14, name, View.str_fn(f))

	## A handler for `event`. It gets the event data: the value of a field, the checked
	## state of a checkbox ("true"/"false"), for a scroll "TOP HEIGHT" (px), for a
	## transition or animation event the property or animation name, then " ::before" or
	## " ::after" when a pseudo-element runs it ("opacity", "fadein ::before"; web host,
	## the Blitz host after its queue item Q8g). A key event is typed: `keydown` takes
	## `Html.on_key` (a template also binds `onkeyup`), and `Html.on` with `keydown` or `keyup` crashes when the view is built.
	on : Str, (Str, s -> s) -> Attr(s)
	on = |event, k| On(raw_event(event), 0, Pure(|s, _, _, ev| k(ev, s)))

	on_click : (s -> s) -> Attr(s)
	on_click = |k| On("click", 0, Pure(|s, _, _, _| k(s)))

	on_dblclick : (s -> s) -> Attr(s)
	on_dblclick = |k| On("dblclick", 0, Pure(|s, _, _, _| k(s)))

	## A handler of a pointer event: `Down` (`pointerdown`), `Up`, `Move`, `Cancel`, `Click`,
	## `AuxClick` (the middle, back, forward or secondary button) or `ContextMenu` (the
	## secondary button, a long press, the menu key). It gets the `Html.PointerEvent`.
	## For `|capture`, `|lock` or the samples of a move use `on_pointer_down` and
	## `on_pointer_samples`.
	on_pointer : [Down, Up, Move, Cancel, Click, AuxClick, ContextMenu], (Html.PointerEvent, s -> s) -> Attr(s)
	on_pointer = |which, k| On(pointer_event(which), 0, Pure(|s, _, _, ev| k(Input.pointer(ev), s)))

	## `on_pointer` that can start effects through the Ctx (`ctx.release_pointer!(e.id)`).
	on_pointer_with : [Down, Up, Move, Cancel, Click, AuxClick, ContextMenu], (Html.PointerEvent, s, Ctx(s) => s) -> Attr(s)
	on_pointer_with = |which, h!| On(pointer_event(which), 0, With(|s, _, _, ev, ctx| h!(Input.pointer(ev), s, ctx)))

	## A `pointerdown` handler with the template's modifiers: `capture` (`onpointerdown|capture`:
	## the element gets this pointer's moves, up and cancel wherever it goes, until up or
	## cancel), `lock` (`onpointerdown|lock`: pointer lock, `e.movement` past the screen
	## edge) and `samples` (the event has its `samples` and `predicted`).
	on_pointer_down : { capture : Bool, lock : Bool, samples : Bool }, (Html.PointerEvent, s -> s) -> Attr(s)
	on_pointer_down = |o, k| {
		mode = (if o.capture 128.U16 else 0).bitwise_or(if o.samples 256 else 0).bitwise_or(if o.lock 512 else 0)
		On("pointerdown", mode, Pure(|s, _, _, ev| k(if o.samples Input.pointer_samples(ev) else Input.pointer(ev), s)))
	}

	## A `pointermove` handler that gets the samples since the last call (`e.samples`, oldest
	## first, the last is this event) and the host's predicted ones (`e.predicted`): ink.
	on_pointer_samples : (Html.PointerEvent, s -> s) -> Attr(s)
	on_pointer_samples = |k| On("pointermove", 256, Pure(|s, _, _, ev| k(Input.pointer_samples(ev), s)))

	## A wheel or trackpad scroll handler (`Html.WheelEvent`). In a template,
	## `onwheel|prevent` also stops the scroll of the page.
	on_wheel : (Html.WheelEvent, s -> s) -> Attr(s)
	on_wheel = |k| On("wheel", 0, Pure(|s, _, _, ev| k(Input.wheel(ev), s)))

	## The mouse or pen is over the element (true) or left it (false). A finger has no hover.
	on_hover : (Bool, s -> s) -> Attr(s)
	on_hover = |k| On("hover", 0, Pure(|s, _, _, ev| k(ev == "true", s)))

	## The pointer lock that `on_pointer_down({ lock: Bool.True, .. })` asked for started
	## (true) or ended (false: Escape, `ctx.unlock_pointer!()`, the window lost the focus).
	on_lock : (Bool, s -> s) -> Attr(s)
	on_lock = |k| On("lock", 0, Pure(|s, _, _, ev| k(ev == "true", s)))

	on_blur : (s -> s) -> Attr(s)
	on_blur = |k| On("blur", 0, Pure(|s, _, _, _| k(s)))

	## The handler gets the new value of the field.
	on_input : (Str, s -> s) -> Attr(s)
	on_input = |k| Html.on("input", k)

	## A `keydown` handler. It gets the key event (`Html.KeyEvent`): Save is
	## `Html.on_key(|e, m| if e.key == "s" and e.mods == { ..Html.no_mods, primary: Bool.True } save(m) else m)`.
	on_key : (Html.KeyEvent, s -> s) -> Attr(s)
	on_key = |k| On("keydown", 0, Pure(|s, _, _, ev| k(Html.key_data(ev), s)))

	## `on_key` that can start effects through the Ctx.
	on_key_with : (Html.KeyEvent, s, Ctx(s) => s) -> Attr(s)
	on_key_with = |h!| On("keydown", 0, With(|s, _, _, ev, ctx| h!(Html.key_data(ev), s, ctx)))

	## A handler that can start effects through the Ctx. For a key event use `on_key_with`.
	on_with : Str, (Str, s, Ctx(s) => s) -> Attr(s)
	on_with = |event, h!| On(raw_event(event), 0, With(|s, _, _, ev, ctx| h!(ev, s, ctx)))

	## The edit of a list, as data (docs/BOINK_WRITES.md 3.4), with the model `s` whose
	## other fields the handler wrote: `on_edit` applies the edit through its lens and
	## reports it, so a host with read sets mounts, frees, moves or refreshes only the items
	## it names, with no keys call for the list. Indexes are those of the list before the
	## edit; an edit with one out of range changes nothing (`Insert` past the end appends).
	## The model is in each tag, not beside the edit in a tuple or a record: the model of a
	## tuple or record that a handler argument returned kept a second reference to the
	## list, so the edit copied it (W5, measured on jsbench's swap).
	Edit(s, a) : [
		Keep(s),
		Append(s, List(a)),
		Prepend(s, List(a)),
		Insert(s, U64, List(a)),
		Remove(s, List(U64)),
		Swap(s, U64, U64),
		Move(s, U64, U64),
		Update(s, List(U64), (a -> a)),
		Clear(s),
	]

	## A handler that changes the list behind `lens` by an `Edit`. `f` gets the event
	## data and the model and gives the edit with the model, its other fields written
	## (the list as it was: the edit is the only write of the list). Name the list with
	## `=` in its labels, and the other places it writes: `.writes("=rows next_id")`.
	## Without a `=` label, or on a host without sets, the list refreshes as for any write.
	on_edit : Lens(s, List(a)), Str, (Str, s -> Html.Edit(s, a)) -> Attr(s)
	on_edit = |lens, event, f| On(event, 0, With(|s, _, _, ev, ctx| {
		nums = |xs| Str.join_with(xs.map(|x| x.to_str()), " ")
		match f(ev, s) {
			Keep(s1) => s1
			Append(s1, xs) => {
				ctx.edit!("append", xs.len().to_str())
				lens.modify(s1, |l| l.concat(xs))
			}
			Prepend(s1, xs) => {
				ctx.edit!("prepend", xs.len().to_str())
				lens.modify(s1, |l| xs.concat(l))
			}
			Insert(s1, at, xs) => {
				ctx.edit!("insert", "${at.to_str()} ${xs.len().to_str()}")
				lens.modify(s1, |l| l.sublist({ start: 0, len: at }).concat(xs).concat(l.drop_first(at)))
			}
			Remove(s1, ix) => {
				ctx.edit!("remove", nums(ix))
				lens.modify(s1, |l| remove_at(l, ix))
			}
			Swap(s1, x, y) => {
				ctx.edit!("swap", "${x.to_str()} ${y.to_str()}")
				lens.modify(s1, |l| if x < l.len() and y < l.len() unique(l.swap(x, y)) else l)
			}
			Move(s1, from, to) => {
				ctx.edit!("move", "${from.to_str()} ${to.to_str()}")
				lens.modify(s1, |l| match l.get(from) {
					Ok(x) if to < l.len() => unique(l.drop_at(from).insert(to, x))
					_ => l
				})
			}
			Update(s1, ix, g) => {
				ctx.edit!("update", nums(ix))
				lens.modify(s1, |l| ix.fold(l, |acc, x| if x < acc.len() unique(acc.update(x, g)) else acc))
			}
			Clear(s1) => {
				ctx.edit!("clear", "")
				lens.modify(s1, |_| [])
			}
		}
	}))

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
	# `effect`, `View.query`) for work that follows the model; `on_*_run` and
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

	## A keyed task node (`View.effect`): a task restarted when `key(model)` changes;
	## the running one is canceled first. One template serves every key. The task
	## writes in the label scope around it (`Html.scope("hits", Html.effect(...))`).
	effect : (s -> Str), (Str, Io(s) => Try({}, [Canceled, ..e])) -> View(s)
	effect = |key, task!| View.effect(key, task!)

	## The title of the window, or of the document in a browser (`View.title`): the last
	## mounted title node shows, and with none the host keeps its own. A change of `f(model)`
	## replaces it. `<boink:title>` of a template is this node.
	title : (s -> Str) -> View(s)
	title = |f| View.title(f)

	## The title that `Html.render` shows (`View.title_of`): the text of the last title node
	## of the page, `""` with none. A server puts it in the shell's `<title>`, escaped.
	title_of : View(s), s -> Str
	title_of = |view, model| View.title_of(view, model)

	## The leave guard (`View.leave`, `<boink:leave>`).
	leave : [Path, Query, Fragment], (s -> Bool) -> View(s)
	leave = |holds, f| View.leave(holds, f)

	## An await block (`View.await`, docs/BOINK_TASK_WRITES.md 4.4): `pending` shows while
	## `task!` runs with the key `key(model)`, then `then(v)` for `Ok(v)`, or `catch(e)` for
	## an error other than `Canceled`. The task gets `Io({})`: HTTP, time, child tasks, but
	## nothing of the model, so it writes nothing. The parts can read the model and have
	## handlers, which can use the value. A new key cancels the running task and shows
	## `pending` again; to retry, put a counter in the key. The static render is `pending`.
	## `await(|m| m.id, |id, io| Http.get("/user/${id}").send!(io, Http.as_text), text("Loading..."), |name| text(name), |e| text(Str.inspect(e)))`
	await : (s -> Str), (Str, Io({}) => Try(v, [Canceled, ..e])), View(s), (v -> View(s)), ([Canceled, ..e] -> View(s)) -> View(s)
	await = |key, task!, pending, then, catch| View.await(key, task!, pending, then, catch)

	## Remove the item of the nearest `each` when `p` is true. Outside an `each` it does nothing.
	remove_if : Str, (Str, s -> Bool) -> Attr(s)
	remove_if = |event, p| RemoveIf(raw_event(event), |s, _, _, ev| p(ev, s))

	## `remove_if` on `keydown`: the predicate gets the key event.
	drop_if_key : (Html.KeyEvent, s -> Bool) -> Attr(s)
	drop_if_key = |p| RemoveIf("keydown", |s, _, _, ev| p(Html.key_data(ev), s))

	on_click_remove : {} -> Attr(s)
	on_click_remove = |{}| Html.remove_if("click", |_, _| Bool.True)

	## A handler in an item of an `each` that writes the whole list, for
	## example to move an item. It gets the event data, the index of its item
	## and the list. All items of the list refresh. The element must be in the
	## item template, not in a `focus` in it. To select one item, use `each_sel`.
	on_list : Str, (Str, U64, List(s) -> List(s)) -> Attr(s)
	on_list = |event, f| OnList(raw_event(event), f)

	on_click_list : (U64, List(s) -> List(s)) -> Attr(s)
	on_click_list = |f| OnList("click", |_, i, xs| f(i, xs))

	## A handler for `event` that changes no item that stays in a list, other
	## than the items around the handler. It can add, remove and move items, and
	## write the model outside the items. The refresh mounts the new items and
	## does not call the holes of the kept items (4.6). The same as
	## `Html.on(event, k).keeps_items()` (`Attr.keeps_items`), the form to prefer.
	on_shape : Str, (Str, s -> s) -> Attr(s)
	on_shape = |event, k| On(raw_event(event), 4, Pure(|s, _, _, ev| k(ev, s)))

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

	## A label scope: `labels` (paths of the model, relative to the scope around it)
	## name what `child` reads and writes, so a host with read sets skips its holes
	## after writes elsewhere (docs/BOINK_WRITES.md 3.1). `Lift.scope`.
	## A root reply or task write is an opaque `s -> s`: it writes all and refreshes
	## every list it reaches. To make it narrower:
	## - A reply or task write that a handler starts: put `.writes(labels)` on the
	##   handler, or put the handler in a `scope`; its replies and task writes get
	##   its labels.
	## - A subscription's tasks and replies: put the subscription in a `scope`.
	## - A reply that changes one part: start it from a handler under a `focus` of
	##   that part's lens; `Ctx.zoom` lifts the reply and it gets the scope's labels.
	## - A reply that changes the structure of a list: report it with `on_edit`
	##   from the handler, or use `.keeps_items()`.
	scope : Str, View(s) -> View(s)
	scope = |labels, child| Lift.scope(labels, child)

	## A keyed list. Each item reads only its own item. Copies: a plain handler, a reply and
	## a task write change the item in place; a handler with a `Ctx` copies the parts of the
	## item it changes, so an append to a list inside the item copies that list for each
	## write (`Lift.each`).
	each : Lens(s, List(a)), (a -> Str), View(a) -> View(s)
	each = |lens, key, item| Lift.each(lens, key, item)

	## `each` over a list that `lens` computes, such as the visible items of a
	## filtered list (`Lift.each_computed`): `each` without the stored mark. Item writes
	## and their cost are as for `each`.
	each_computed : Lens(s, List(a)), (a -> Str), View(a) -> View(s)
	each_computed = |lens, key, item| Lift.each_computed(lens, key, item)

	## `focus` with a parent policy (`Lift.focus_policy`): after every write
	## from inside the child the parent runs `policy` on the whole model
	## (derive, clamp, veto by resetting a draft, route a request field).
	focus_policy : Lens(s, a), (s -> s), View(a) -> View(s)
	focus_policy = |lens, policy, child| Lift.focus_policy(lens, policy, child)

	## A keyed list with a selection, as `createSelector` in Solid. `sel` is the
	## selected key ("" for none). An item reads its own item and whether it is
	## selected (`Html.Sel`). When the selected key changes, only the old and
	## the new selected item refresh. `on_select` in an item writes `sel`.
	each_sel : Lens(s, List(a)), (a -> Str), Lens(s, Str), View(Lift.Sel(a)) -> View(s)
	each_sel = |lens, key, sel, item| Lift.each_sel(lens, key, sel, item)

	## The part of a component with shared state: its own state (`local`) and
	## the shared state (`shared`). A view of the part behind `local` that also
	## reads and writes the shared state is `focus(local.with_shared(sh), view)`
	## (`Lens.with_shared`; `Lens.shared({})` is the `shared` field of the model),
	## in a pair scope (`scope("profile|shared", ...)`). Inside, a composable typed
	## on `{ shared : { auth : Auth, .. }, .. }` works as at the root.
	Shared(a, b) : Lens.Shared(a, b)

	## A keyed list whose items also read and write the shared state behind `sh`
	## (`Lens.shared({})` for the `shared` field). Put it right under a pair scope
	## that names the list and the shared state: `scope("rows|shared", each_with(...))`.
	## An item handler says what it writes: `.writes("@local")` (its item: only its
	## row refreshes) or `.writes("@shared")` (every item refreshes); a handler with
	## no labels writes both (docs/BOINK_WRITES.md 5).
	each_with : Lens(s, List(a)), (a -> Str), Lens(s, b), View(Lens.Shared(a, b)) -> View(s)
	each_with = |lens, key, sh, item| Lift.each_with(lens, key, sh, item)

	## A long keyed list that mounts only the rows in view of its scroll box (`{#each ... lazy}`
	## of a template): the host finds the box (the nearest ancestor with `overflow-y: auto` or
	## `scroll`, else the document), measures the rows, sizes the spacers and mounts the rows
	## at places `[start, end)` plus `overscan` rows past each edge and the row that holds the
	## focus. Write the scroll box around it, with a height and `overflow-y: auto`. The rows may
	## have any height. `opts`: `Lazy.{}` for the defaults, or `Lazy.{ initial: 100, overscan: 8,
	## stripe: 6, on_range: |r, m| { ..m, shown: r } }`. A host with no layout mounts places
	## `[0, initial)`. A row plays its intro and outro when a model write inserts or removes it,
	## and none when a scroll mounts or unmounts it (docs/ANIMATION_DESIGN.md 4.7).
	each_lazy : Lens(s, List(a)), (a -> Str), Lazy(s), View(a) -> View(s)
	each_lazy = |lens, key, opts, item| Lift.each_lazy(lens, key, opts, item)

	## The window of an `each_window` (`Lift.Window`): scroll offset, box height,
	## row height and overscan in px and rows, and the row that holds the focus.
	## Keep it in the model, one for each windowed list.
	ListWindow : Lift.Window

	## A window for rows of `row` px in a box about `height` px high (the first
	## scroll event gives the real height). Overscan: 4 rows past each edge.
	list_window : U64, U64 -> Html.ListWindow
	list_window = |row, height| Lift.window(row, height)

	## A long keyed list that mounts only the rows its scroll box shows, plus an
	## overscan, between two spacers (docs/gpu/blitz-design.md 8.4): a `div` with
	## `attrs` (give it a height and `overflow-y: auto`) whose scroll handler
	## moves the window behind `win`. Rows that stay in the window keep their
	## blocks; the focused row stays mounted while it is scrolled out. Rows should
	## be `win.row` px high (an estimate works: the spacers are then approximate).
	## The item's root should be an element (it gets the focus handlers).
	## A row plays its intro and outro when a model write inserts or removes it, and
	## none when a scroll mounts or unmounts it (docs/ANIMATION_DESIGN.md 4.7).
	each_window : List(Attr(s)), Lens(s, List(a)), (a -> Str), Lens(s, Html.ListWindow), View(a) -> View(s)
	each_window = |attrs, lens, key, win, item|
		View.el("div", attrs.append(Html.on_window_scroll(win)), Html.window_rows(lens, key, win, "div", item))

	## The children of an `each_window` for a scroll box of your own (a table:
	## `Html.window_rows(lens, key, win, "tr", row)` in a `tbody`, with
	## `on_window_scroll` on the box around the table): a top spacer, the rows,
	## a bottom spacer. The spacers are `spacer_tag` elements with class
	## `boink-spacer` and `aria-hidden`.
	window_rows : Lens(s, List(a)), (a -> Str), Lens(s, Html.ListWindow), Str, View(a) -> List(View(s))
	window_rows = |lens, key, win, spacer_tag, item|
		Lift.each_window(lens, key, win, |h| View.node(spacer_tag, [Static("class", "boink-spacer"), Static("aria-hidden", "true"), Hole(14, "height", h)], []), item)

	## The scroll handler of the box around `window_rows`.
	on_window_scroll : Lens(s, Html.ListWindow) -> Attr(s)
	on_window_scroll = |win| Lift.window_scroll(win)

	## Show `child` only when `f` is true.
	show : (s -> Bool), View(s) -> View(s)
	show = |f, child| View.show(f, child)

	## A value computed from the model, kept by this node: `child` gets it
	## (`View.computed`). `f` runs when a write reaches the node; when the value is
	## equal to the last one, no hole in `child` runs. The holes of `child` read the
	## value only: one that also reads the model says so with a `scope` inside.
	## `computed(left, |n| text_of(|_| "${n.to_str()} left"))`. A static text
	## that uses the value (`text("${n.to_str()}")`) changes the shape of `child`:
	## each new value mounts it again.
	computed : (s -> k), (k -> View(s)) -> View(s) where [k.is_eq : k, k -> Bool]
	computed = |f, child| View.computed(f, child)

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

	## A key event: of an element (`onkeydown`, `onkeyup`, `Html.on_key`) or of a key
	## subscription (`Html.keyboard`). `key` is the W3C key value ("a", "S", "Enter",
	## "ArrowUp"), `code` the physical key ("KeyS", "Digit1", "ShiftLeft"), `mods` the
	## modifier keys that are down, and `repeat` is true on an auto-repeat keydown.
	##
	## The host applies one key rule on every platform. While `primary` or `secondary` is
	## down (a shortcut), `key` is a lower-case letter: Primary+Shift+S and Primary+S under
	## Caps Lock give "s". On a non-Latin layout a letter key gives the Latin letter of
	## `code` ("ы" on the key S gives "s"), and a key of the digit row gives its digit when
	## Shift is up (Primary+1 on AZERTY gives "1"). Punctuation and the letters of a Latin
	## layout stay as printed. With no shortcut modifier, `key` is the W3C value. The host
	## sends no key event of an IME composition, and clears `primary` and `alt` while
	## AltGraph is down (not on Apple, where Option is `alt`).
	KeyEvent : { key : Str, code : Str, mods : Html.Mods, repeat : Bool }

	## The modifier keys that are down (`Input.Mods`: the same type for keys, pointers and
	## the wheel). `primary` is Command on Apple (macOS, iOS, iPadOS) and Control elsewhere;
	## `secondary` is Control on Apple and the Windows, Super or Meta key elsewhere;
	## `alt` is Option on Apple. Compare the whole set with `==`:
	## `e.mods == { ..Html.no_mods, primary: Bool.True }` is exactly Primary.
	Mods : Input.Mods

	## A pointer or click event (`Input.PointerEvent`).
	PointerEvent : Input.PointerEvent

	## A wheel or trackpad scroll event (`Input.WheelEvent`).
	WheelEvent : Input.WheelEvent

	## No modifier key. `{ ..Html.no_mods, primary: Bool.True }` is exactly Primary.
	no_mods : Html.Mods
	no_mods = { primary: Bool.False, shift: Bool.False, alt: Bool.False, secondary: Bool.False }

	## The key event of the event data (the wire KE1: key, a tab, code, a tab, then one
	## flag byte, '@' plus the bits 1 primary, 2 shift, 4 alt, 8 secondary, 16 repeat).
	## A text with no tab is a key with no code and no modifier.
	key_data : Str -> Html.KeyEvent
	key_data = |ev| {
		w = key_wire(ev)
		{
			key: ev.drop_last_bytes(w.len - w.key_end) ?? ev,
			code: (ev.drop_last_bytes(w.len - w.code_end) ?? ev).drop_first_bytes(w.key_end + 1) ?? "",
			mods: mods_of(w.flags),
			repeat: U64.bitwise_and(w.flags, 16) != 0,
		}
	}

	## A file the user picked in a file input (`Ctx.FileInfo`). Effects refer to it by `id`.
	FileInfo : Ctx.FileInfo

	## Run `k` each `ms` milliseconds while this node is mounted. `k` gets the time in ms since the Unix epoch.
	every : U64, (I64, s -> s) -> View(s)
	every = |ms, k| Sub("every", ms.to_str(), On("every", 0, Pure(|s, _, _, ev| k(I64.from_str(ev) ?? 0, s))))

	## Run `k` once on each frame of the host while this node is mounted (docs/ANIMATION_DESIGN.md
	## 3.4, 5.4, 8.7). `k` gets the frame time in ms of the host clock (`requestAnimationFrame` on
	## the web; the virtual clock in a test). Mount it only while something moves, so the host is
	## idle when it settled: `Html.show(|m| m.bar.moving(), Html.on_frame(|t, m| { ..m, bar: m.bar.step(t) }))`
	## (`core.Motion`). Put it in a `scope` of what it writes, so a frame refreshes only the holes that read it.
	on_frame : (F64, s -> s) -> View(s)
	on_frame = |k| Sub("frame", "", On("frame", 0, Pure(|s, _, _, ev| k(F64.from_str(ev) ?? 0.0, s))))

	## Listen to `event` on the window while this node is mounted. `k` gets the key name of a key event, else "".
	on_window : Str, (Str, s -> s) -> View(s)
	on_window = |event, k| Sub("window", event, On(event, 0, Pure(|s, _, _, ev| k(ev, s))))

	## A document key subscription for `event` ("keydown" or "keyup"). An empty
	## `keys` list matches all keys. With `prevent`, the browser default of a matched key does not run.
	keyboard : Str, List(Str), Bool, (Html.KeyEvent, s -> s) -> View(s)
	keyboard = |event, keys, prevent, k| {
		arg = Str.join_with([event, if prevent "1" else "0"].concat(keys), "\n")
		Sub("key", arg, On(event, 0, Pure(|s, _, _, ev| k(Html.key_data(ev), s))))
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

	## The user's colour scheme (Media Queries 5 `prefers-color-scheme`): once when
	## this node mounts, then on every change. `Light` when the system says nothing.
	## For looks prefer CSS (`@media (prefers-color-scheme: dark)`); this is for logic.
	on_scheme : ([Light, Dark], s -> s) -> View(s)
	on_scheme = |k| media("prefers-color-scheme\ndark\nlight", |v, s| k(if v == "dark" Dark else Light, s))

	## The user asks for less motion (`prefers-reduced-motion: reduce`): once when
	## this node mounts, then on every change.
	on_reduced_motion : (Bool, s -> s) -> View(s)
	on_reduced_motion = |k| media("prefers-reduced-motion\nreduce\nno-preference", |v, s| k(v == "reduce", s))

	## The file picked in a file input.
	on_file : (Html.FileInfo, s -> s) -> Attr(s)
	on_file = |k| On("change", 0, Pure(|s, _, _, ev| k(file_info(ev), s)))

	## Like `on_file`, with a Ctx.
	on_file_with : (Html.FileInfo, s, Ctx(s) => s) -> Attr(s)
	on_file_with = |h!| On("change", 0, With(|s, _, _, ev, ctx| h!(file_info(ev), s, ctx)))

	## The intro and the outro of an element: `Anim.transition` of the CSS engine (`html.Anim`),
	## kept here as an alias. `el("div", [Html.transition(Anim.css({})),
	## class("transition duration-200 data-closed:opacity-0")], kids)`.
	transition : Anim -> Attr(s)
	transition = |a| Anim.transition(a)

	## The intro only: `Anim.intro`.
	intro : Anim -> Attr(s)
	intro = |a| Anim.intro(a)

	## The outro only: `Anim.outro`.
	outro : Anim -> Attr(s)
	outro = |a| Anim.outro(a)

	## The FLIP mark of a keyed `each` item: `Anim.animate`. `Html.animate(Anim.flip({}))` on the
	## root element of the item.
	animate : Anim -> Attr(s)
	animate = |a| Anim.animate(a)

	## The page a server sends, with hydration markers (`View.render_page`): each list, `show`,
	## `switch` and `await` has its nodes between `<!--boink:KIND-->` and `<!--/boink:KIND-->`,
	## which the web runtime reads when it hydrates the page. `View.render` is the plain print,
	## with no markers: use it for an e-mail, a static export or any HTML no runtime hydrates.
	render : View(s), s -> Str
	render = |view, model| View.render_page(view, model)
}

# One pass over the bytes of KE1 `key\tcode\tF` (`iter_utf8` does not allocate, unlike
# `to_utf8` of a small string): the byte index of the first tab (the end of the key) and of
# the second (the end of the code), each the length when there is none; and the flags, the
# byte after the last tab when it is the last byte, '@' (64) plus the bits, else 0.
key_wire : Str -> { len : U64, key_end : U64, code_end : U64, flags : U64 }
key_wire = |ev| {
	len = ev.count_utf8_bytes()
	var $i = 0
	var $key_end = len
	var $code_end = len
	var $prev = 0
	var $last = 0
	for b in ev.iter_utf8() {
		if b == 9 and $key_end == len {
			$key_end = $i
		} else if b == 9 and $code_end == len {
			$code_end = $i
		}
		$prev = $last
		$last = b
		$i = $i + 1
	}
	flags = if $prev == 9 and $last >= 64 and $last < 96 ($last - 64).to_u64() else 0
	{ len, key_end: $key_end, code_end: $code_end, flags }
}

expect key_wire("a\tKeyA\tR") == { len: 8, key_end: 1, code_end: 6, flags: 18 }
expect key_wire("Enter") == { len: 5, key_end: 5, code_end: 5, flags: 0 }
expect key_wire("") == { len: 0, key_end: 0, code_end: 0, flags: 0 }
expect key_wire("й\tKeyQ") == { len: 7, key_end: 2, code_end: 7, flags: 0 }
expect key_wire("a\tKeyA\t5").flags == 0 and key_wire("\tA").flags == 1 and key_wire("a\tR").flags == 18

mods_of : U64 -> Html.Mods
mods_of = |f| { primary: U64.bitwise_and(f, 1) != 0, shift: U64.bitwise_and(f, 2) != 0, alt: U64.bitwise_and(f, 4) != 0, secondary: U64.bitwise_and(f, 8) != 0 }

# The event of a pointer handler (`Html.on_pointer`).
pointer_event : [Down, Up, Move, Cancel, Click, AuxClick, ContextMenu] -> Str
pointer_event = |which|
	match which {
		Down => "pointerdown"
		Up => "pointerup"
		Move => "pointermove"
		Cancel => "pointercancel"
		Click => "click"
		AuxClick => "auxclick"
		ContextMenu => "contextmenu"
	}

# `keydown` and `keyup` are typed (`Html.on_key`); a handler of the raw text crashes when
# the view is built.
raw_event : Str -> Str
raw_event = |event|
	if event == "keydown" or event == "keyup" {
		crash "Html.on(\"${event}\") gets no key event: use Html.on_key, Html.on_key_with or Html.drop_if_key, whose handler gets an Html.KeyEvent (`.keeps_items()` gives the shape form)"
	} else {
		event
	}

# A media preference subscription (docs/COLOR_SCHEME_DESIGN.md 4): the feature,
# then its keyword values, split by newlines; the last value is the default.
# The event data is the keyword that matches now.
media : Str, (Str, s -> s) -> View(s)
media = |arg, k| Sub("media", arg, On("media", 0, Pure(|s, _, _, ev| k(ev, s))))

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

# A transition is a static attribute: the static render keeps it (docs/ANIMATION_DESIGN.md 3.3).
expect Html.render(Html.el("p", [Html.transition(Anim.css({})), Html.intro(Anim.css({})), Html.outro(Anim.css({}).global())], []), {}) == "<p data-boink-t=\"css\" data-boink-in=\"css\" data-boink-out=\"css global\"></p>"

# KE1: the key, the code and the flag byte; every flag; `==` on `mods`.
expect {
	e = Html.key_data("a\tKeyA\tR")
	e == { key: "a", code: "KeyA", mods: { ..Html.no_mods, shift: Bool.True }, repeat: Bool.True }
}
expect Html.key_data("s\tKeyS\tA").mods == { ..Html.no_mods, primary: Bool.True }
expect Html.key_data("s\tKeyS\tC").mods == { ..Html.no_mods, primary: Bool.True, shift: Bool.True }
expect Html.key_data("x\tKeyX\tD").mods == { ..Html.no_mods, alt: Bool.True }
expect Html.key_data("x\tKeyX\tH").mods == { ..Html.no_mods, secondary: Bool.True }
expect Html.key_data("Enter\tEnter\tP") == { key: "Enter", code: "Enter", mods: Html.no_mods, repeat: Bool.True }
expect Html.key_data("a\tKeyA\t_") == { key: "a", code: "KeyA", mods: { primary: Bool.True, shift: Bool.True, alt: Bool.True, secondary: Bool.True }, repeat: Bool.True }
expect Html.key_data("a\tKeyA\t@") == { key: "a", code: "KeyA", mods: Html.no_mods, repeat: Bool.False }
# A text with no tab: the key alone, no code, no flag.
expect Html.key_data("Enter") == { key: "Enter", code: "", mods: Html.no_mods, repeat: Bool.False }
# A tab key is the named value "Tab", so a key text holds no tab.
expect Html.key_data("Tab\tTab\t@") == { key: "Tab", code: "Tab", mods: Html.no_mods, repeat: Bool.False }
# A key or code of more than one byte, and a text with a code but no flag byte.
expect Html.key_data("й\tKeyQ\tA") == { key: "й", code: "KeyQ", mods: { ..Html.no_mods, primary: Bool.True }, repeat: Bool.False }
expect Html.key_data("a\tKeyA") == { key: "a", code: "KeyA", mods: Html.no_mods, repeat: Bool.False }

# Media subscriptions: the keyword maps to the typed value; an unknown one is the default.
expect {
	view : View({ scheme : [Light, Dark], motion : Bool })
	view = Html.el(
		"p",
		[],
		[
			Html.on_scheme(|scheme, m| { ..m, scheme }),
			Html.on_reduced_motion(|motion, m| { ..m, motion }),
			View.text_of(|m| if m.scheme == Dark "dark" else "light"),
			View.text_of(|m| if m.motion "reduce" else "full"),
		],
	)
	h0 = TestHost.start(view, { scheme: Light, motion: Bool.False })
	dark = TestHost.fire_on(h0, "media", 0, "media", "dark")
	light = TestHost.fire_on(dark, "media", 0, "media", "light")
	unknown = TestHost.fire_on(dark, "media", 0, "media", "no-such")
	reduce = TestHost.fire_on(h0, "media", 1, "media", "reduce")
	full = TestHost.fire_on(reduce, "media", 1, "media", "no-preference")
	other = TestHost.fire_on(reduce, "media", 1, "media", "no-such")
	[dark, light, unknown, reduce, full, other].map(|h| TestHost.html(h))
	== ["<p>darkfull</p>", "<p>lightfull</p>", "<p>lightfull</p>", "<p>lightreduce</p>", "<p>lightfull</p>", "<p>lightfull</p>"]
}

# The wire of the media kind (docs/COLOR_SCHEME_DESIGN.md 4).
expect {
	arg = |v|
		match v {
			Sub(kind, a, On(e, 0, Pure(_))) => "${kind}|${a}|${e}"
			_ => "other"
		}
	[arg(Html.on_scheme(|_, m| m)), arg(Html.on_reduced_motion(|_, m| m))]
	== ["media|prefers-color-scheme\ndark\nlight|media", "media|prefers-reduced-motion\nreduce\nno-preference|media"]
}

# The wire of the frame kind (docs/ANIMATION_DESIGN.md 8.7): no argument, the event is the kind.
expect {
	arg = |v|
		match v {
			Sub(kind, a, On(e, 0, Pure(_))) => "${kind}|${a}|${e}"
			_ => "other"
		}
	arg(Html.on_frame(|_, m| m)) == "frame||frame"
}

# A frame gets the time in ms (the event data) and steps a `Motion`; the subscription is
# mounted only while the value moves.
expect {
	view : View({ bar : Motion })
	view = Html.el(
		"p",
		[],
		[
			Html.show(|m| m.bar.moving(), Html.on_frame(|t, m| { ..m, bar: m.bar.step(t) })),
			View.text_of(|m| m.bar.value().to_str()),
		],
	)
	h0 = TestHost.start(view, { bar: Motion.tween({ duration: 200 }).to(1.0) })
	h1 = TestHost.fire_on(h0, "frame", 0, "frame", "1000")
	h2 = TestHost.fire_on(h1, "frame", 0, "frame", "1050")
	h3 = TestHost.fire_on(h2, "frame", 0, "frame", "1100.0")
	h4 = TestHost.fire_on(h3, "frame", 0, "frame", "1250")
	[h0, h1, h2, h3, h4].map(|h| TestHost.html(h)) == ["<p>0</p>", "<p>0</p>", "<p>0.25</p>", "<p>0.5</p>", "<p>1</p>"]
	and [h0, h3, h4].map(|h| TestHost.count(h, "frame")) == [1, 1, 0]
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

# A title node is a subscription of kind title whose argument is the text; the page shows the last
# one in document order, and the plain print has none of it.
title_view : View({ n : U64, on : Bool })
title_view = Html.el("main", [], [Html.title(|m| "Todos ${m.n.to_str()}"), Html.show(|m| m.on, Html.title(|_| "Details")), Html.el("p", [], [Html.text("x")])])

expect Html.title_of(title_view, { n: 2, on: Bool.False }) == "Todos 2" and Html.title_of(title_view, { n: 2, on: Bool.True }) == "Details"
expect Html.title_of(Html.el("p", [], []), { n: 0, on: Bool.False }) == ""
expect TestHost.start(title_view, { n: 2, on: Bool.False }).count("title") == 1 and TestHost.start(title_view, { n: 2, on: Bool.True }).count("title") == 2
expect Html.render(title_view, { n: 2, on: Bool.False }) == "<main><!--boink:switch--><!--/boink:switch--><!--boink:show--><!--/boink:show--><p>x</p></main>"
expect TestHost.start(title_view, { n: 2, on: Bool.True }).lawful()

# A leave guard is a subscription of kind leave whose argument is the level, mounted while its
# condition holds; the page has no trace of it.
leave_view : View({ draft : Str })
leave_view = Html.el("form", [], [Html.leave(Path, |m| m.draft != ""), Html.leave(Fragment, |_| Bool.True)])

expect TestHost.start(leave_view, { draft: "" }).count("leave") == 1 and TestHost.start(leave_view, { draft: "x" }).count("leave") == 2
expect TestHost.start(leave_view, { draft: "x" }).lawful() and Html.render(leave_view, { draft: "x" }) == "<form><!--boink:show--><!--/boink:show--><!--boink:show--><!--/boink:show--></form>"

# Task nodes are core task nodes: a task, a keyed task (`effect`), a query.
expect {
	view : View({ q : Str, r : Query(Str, [Canceled]) })
	view = Html.el(
		"p",
		[],
		[
			Html.task("clock", |_| Ok({})),
			Html.effect(|m| m.q, |_, _| Ok({})),
			View.query(|m| "l${m.q}", Lens.new(|m| m.r, |m, f| { ..m, r: f(m.r) }), 0, |_, _| Ok("x")),
		],
	)
	h = TestHost.start(view, { q: "a", r: Query.empty(10) })
	h.tasks() == ["clock ", " a", "query"] and h.lawful() and Html.render(view, { q: "a", r: Query.empty(10) }) == "<p><!--boink:switch--><!--/boink:switch--><!--boink:switch--><!--/boink:switch--></p>"
}

# `each_window` (docs/gpu/blitz-design.md 8.4): 100 rows of 10 px in a 30 px box with an
# overscan of 2. The rows mounted, the spacers, keyed reuse on a scroll, the focused row
# pinned while scrolled out, and the render law after each step.
WinModel : { rows : List(Str), win : Html.ListWindow, typed : Str }

win_view : View(WinModel)
win_view =
	Html.each_window(
		[Html.attr("id", "box")],
		Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) }),
		|r| r,
		Lens.new(|m| m.win, |m, f| { ..m, win: f(m.win) }),
		Html.el("p", [Html.attr_of("id", |r| r)], [Html.text_of(|r| r)]),
	)

win_start : {} -> TestHost(WinModel)
win_start = |{}| TestHost.start(win_view, { rows: (0.U64..<100).iter().map(|i| "r${i.to_str()}").collect(), win: { ..Html.list_window(10, 30), overscan: 2 }, typed: "" })

# The ids of the mounted rows, and the spacer heights.
win_rows : TestHost(WinModel) -> Str
win_rows = |h| {
	parts = TestHost.html(h).split_on("<p id=\"")
	ids = parts.drop_first(1).map(|p| p.split_on("\"").first() ?? "")
	Str.join_with(ids, " ")
}

win_spacers : TestHost(WinModel) -> Str
win_spacers = |h| {
	parts = TestHost.html(h).split_on("height: ")
	Str.join_with(parts.drop_first(1).map(|p| p.split_on("\"").first() ?? ""), " ")
}

expect {
	h0 = win_start({})
	h1 = TestHost.fire_on(h0, "#box", 0, "scroll", "200 30")
	h2 = TestHost.fire_on(h1, "#box", 0, "scroll", "210 30")
	win_rows(h0) == "r0 r1 r2 r3 r4 r5"
	and win_spacers(h0) == "0px 0px 940px"
	and h0.lawful()
	and win_rows(h1) == "r18 r19 r20 r21 r22 r23 r24 r25"
	and win_spacers(h1) == "180px 0px 740px"
	and h1.lawful()
	and win_rows(h2) == "r19 r20 r21 r22 r23 r24 r25 r26"
	and win_spacers(h2) == "190px 730px"
	and h2.lawful()
}

# A scroll by one row removes one row and one filler, mounts one row (its place, id and
# text holes) and writes the two spacers: 7 hole calls with the two keys holes, 7 writes. The kept rows are not
# refreshed (the scroll handler keeps items) and their holes are not called again.
expect {
	h1 = TestHost.fire_on(win_start({}), "#box", 0, "scroll", "200 30")
	h2 = TestHost.fire_on(h1, "#box", 0, "scroll", "210 30")
	TestHost.writes(h2) == 7 and TestHost.evals(h2) == 7
}

# The focused row stays mounted when it scrolls out above or below, with a gap spacer
# between it and the window; focusout unpins it.
expect {
	h1 = TestHost.fire_on(win_start({}), "#box", 0, "scroll", "200 30")
	h2 = TestHost.fire_on(h1, "#r20", 0, "focusin", "")
	h3 = TestHost.fire_on(h2, "#box", 0, "scroll", "600 30")
	h4 = TestHost.fire_on(h3, "#box", 0, "scroll", "0 30")
	h5 = TestHost.fire_on(h4, "#r20", 0, "focusout", "")
	h2.model().win.focus == "r20"
	and win_rows(h3) == "r20 r58 r59 r60 r61 r62 r63 r64 r65"
	and win_spacers(h3) == "200px 0px 370px 340px"
	and h3.lawful()
	and win_rows(h4) == "r0 r1 r2 r3 r4 r5 r20"
	and win_spacers(h4) == "0px 0px 140px 0px 790px"
	and h4.lawful()
	and win_rows(h5) == "r0 r1 r2 r3 r4 r5"
	and win_spacers(h5) == "0px 0px 940px"
	and h5.lawful()
}

# An item handler writes its own row (the index in the list, not the place in the window).
expect {
	item = Html.el("p", [Html.attr_of("id", |r| r), Html.on_click(|r| "${r}!")], [Html.text_of(|r| r)])
	view : View(WinModel)
	view = Html.each_window([Html.attr("id", "box")], Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) }), |r| r, Lens.new(|m| m.win, |m, f| { ..m, win: f(m.win) }), item)
	h0 = TestHost.start(view, win_start({}).model())
	h1 = TestHost.fire_on(TestHost.fire_on(h0, "#box", 0, "scroll", "500 30"), "#r52", 0, "click", "")
	(h1.model().rows.get(52) ?? "") == "r52!" and h1.lawful()
}

# Sibling parity (`ListWindow.stripe`): each mounted row is the child of the box at a
# place equal to its index in the list + 1, modulo the stripe, as if all rows were
# mounted, after scrolls by odd numbers of rows and with the focused row pinned.
win_parity : TestHost(WinModel), U64 -> Bool
win_parity = |h, stripe| {
	tags = TestHost.html(h).split_on("<").drop_first(2).keep_if(|t| !t.starts_with("/"))
	tags.map_with_index(
		|t, j|
			if t.starts_with("p id=\"r") {
				n = U64.from_str(t.drop_prefix("p id=\"r").split_on("\"").first() ?? "") ?? 0
				(j + 1 + stripe - (n + 1) % stripe) % stripe == 0
			} else {
				Bool.True
			},
	)
	.all(|ok| ok)
}

expect {
	go = |h, ev| TestHost.fire_on(h, "#box", 0, "scroll", ev)
	h0 = win_start({})
	steps = [h0, go(h0, "10 30"), go(h0, "30 30"), go(h0, "70 30"), go(h0, "250 30")]
	pinned = go(TestHost.fire_on(go(h0, "200 30"), "#r21", 0, "focusin", ""), "530 30")
	below = go(TestHost.fire_on(go(h0, "200 30"), "#r21", 0, "focusin", ""), "30 30")
	steps.all(|h| win_parity(h, 2) and h.lawful()) and win_parity(pinned, 2) and win_parity(below, 2) and pinned.lawful() and below.lawful()
}

# With a stripe of 6, `nth-child(3n)` and `nth-child(2n)` hold too.
expect {
	h0 = TestHost.start(win_view, { ..win_start({}).model(), win: { ..Html.list_window(10, 30), overscan: 2, stripe: 6 } })
	hs = ["10 30", "40 30", "70 30", "130 30", "250 30"].map(|ev| TestHost.fire_on(h0, "#box", 0, "scroll", ev))
	pinned = TestHost.fire_on(TestHost.fire_on(hs.first() ?? h0, "#r3", 0, "focusin", ""), "#box", 0, "scroll", "530 30")
	hs.all(|h| win_parity(h, 6) and h.lawful()) and win_parity(pinned, 6) and pinned.lawful()
}

# A label scope is a plain scope for a host without sets: scopes `settings` and
# `settings.theme` side by side both refresh after a write in one of them (W2 gate),
# and a handler with write labels fires on its event alone.
expect {
	view : View({ theme : Str, size : U64 })
	view = Html.el(
		"div",
		[],
		[
			Html.scope("settings", Html.el("button", [Html.attr("id", "b"), Html.on_click(|m| { ..m, theme: "dark", size: m.size + 1 }).writes("theme size")], [Html.text_of(|m| m.size.to_str())])),
			Html.scope("settings.theme", Html.el("p", [], [Html.text_of(|m| m.theme)])),
		],
	)
	h0 = TestHost.start(view, { theme: "light", size: 1 })
	h1 = TestHost.fire_on(h0, "#b", 0, "click", "")
	h1.html() == "<div><button id=\"b\">2</button><p>dark</p></div>" and h1.lawful()
}

# `Html.Edit`'s `Remove`: the items at `ix` (indexes of the list before), each one time,
# as the host frees them; none when one is out of range, as the host then refreshes. A
# mask and one pass, not a sort of `ix`: `sort_with` made an app 62 KB larger.
remove_at : List(a), List(U64) -> List(a)
remove_at = |l, ix| {
	n = l.len()
	if ix.any(|x| x >= n) {
		l
	} else {
		gone = ix.fold(List.repeat(Bool.False, n), |m, x| unique(m.set(x, Bool.True)))
		var $out = []
		var $k = 0
		for x in l {
			if !(gone.get($k) ?? Bool.False) {
				$out = $out.append(x)
			}
			$k = $k + 1
		}
		$out
	}
}

# The list of an edit whose bounds were checked first (`Html.on_edit`): no `?? l`, which
# would keep the old list alive and make the edit copy it.
unique : Try(List(a), [OutOfBounds]) -> List(a)
unique = |r|
	match r {
		Ok(l) => l
		Err(_) => []
	}

# `Html.Mods` is `Input.Mods`: a key event's mods compare with a pointer event's.
expect Html.key_data("s\tKeyS\tA").mods == Input.pointer("0 0 0 0 0 0 0 0 0 0 1").mods

# The pointer handlers decode the wire.
expect {
	view : View({ at : F64, n : U64, hover : Bool })
	view = Html.el(
		"div",
		[
			Html.attr("id", "d"),
			Html.on_pointer(Down, |e, m| { ..m, at: e.x }),
			Html.on_pointer(Click, |e, m| { ..m, n: e.clicks }),
			Html.on_hover(|on, m| { ..m, hover: on }),
			Html.on_wheel(|w, m| { ..m, at: m.at + w.dy }),
		],
		[Html.text_of(|m| "${m.at.to_str()} ${m.n.to_str()} ${if m.hover "in" else "out"}")],
	)
	h = TestHost.start(view, { at: 0.0, n: 0, hover: Bool.False })
		.fire_on("#d", 0, "pointerdown", "1250 0")
		.fire_on("#d", 0, "click", "0 0 0 0 0 0 0 0 1 0 0 0 0 2")
		.fire_on("#d", 0, "hover", "true")
		.fire_on("#d", 0, "wheel", "0 0 0 150")
	h.html() == "<div id=\"d\">14 2 in</div>"
}

# `on_pointer_down` sets the mode bits of its modifiers: 128 `|capture`, 256 samples, 512
# `|lock` (`n` 16, 32 and 64 of the op).
expect {
	modes = [Html.on_pointer_down({ capture: Bool.True, lock: Bool.False, samples: Bool.False }, |_, m| m), Html.on_pointer_down({ capture: Bool.False, lock: Bool.True, samples: Bool.True }, |_, m| m), Html.on_pointer_samples(|_, m| m), Html.on_pointer(AuxClick, |_, m| m)].map(
		|a|
			match a {
				On(e, mode, _) => "${e} ${mode.to_str()}"
				_ => ""
			},
	)
	modes == ["pointerdown 128", "pointerdown 768", "pointermove 256", "auxclick 0"]
}
