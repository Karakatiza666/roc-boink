import Out
import Attr
import Ctx
import Await
import Lens

## A view: a template with holes that read the model. Build it one time.
## Its meaning is `render`: one model in, one page out.
Html(s) := [
	Text(Str),
	TextOf(Out.Text(s)),
	El(Str, List(Attr(s)), List(Html(s))),

	## Keys hole and item template. The item holes read env[depth].
	Each(Out.Keys(s), Html(s)),

	## An `each` with a selection: keys hole, selected key hole, item template.
	## The host refreshes the old and the new selected item when the key changes.
	EachSel(Out.Keys(s), Out.Text(s), Html(s)),

	## Flag hole and the part to show when it is true.
	Show(Out.Flag(s), Html(s)),

	## Key hole and the branch for each key. The host keeps one template for each key.
	Switch(Out.Text(s), (Str -> Html(s))),

	## A `focus_keyed` scope. Scopes with a different key are disjoint.
	Keyed(Str, Html(s)),

	## A subscription: source kind, argument, handler (an `On` or `OnWith` attribute).
	## It runs while its block is mounted. Kinds: "every", "window", "key", "port", "url".
	Sub(Str, Str, Attr(s)),
].{

	## The part an item of an `each_sel` reads: its item, and whether it is
	## selected. Only `each_sel` makes one, so a handler cannot change the
	## selection through it (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 6.6).
	Sel(a) :: { item : a, sel : Str, key : a -> Str }.{
		item : Html.Sel(a) -> a
		item = |w| w.item

		## True when the key of the item is the selected key.
		selected : Html.Sel(a) -> Bool
		selected = |w| (w.key)(w.item) == w.sel

		## Change the item. The selection stays.
		map : Html.Sel(a), (a -> a) -> Html.Sel(a)
		map = |w, f| sel_map(w, f)

		## A lens to the item, to use an `Html(a)` view in the item with `focus`.
		lens : {} -> Lens(Html.Sel(a), a)
		lens = |{}| Lens.new(|w| w.item, |w, f| sel_map(w, f))
	}

	## Static text.
	text : Str -> Html(s)
	text = |t| Text(t)

	## An element. The rows of a `table` go in a `tbody`, as the HTML parser puts them.
	el : Str, List(Attr(s)), List(Html(s)) -> Html(s)
	el = |tag, attrs, children| El(tag, attrs, if tag == "table" table_rows(children) else children)

	## A static class.
	class : Str -> Attr(s)
	class = |c| Static("class", c)

	## A static attribute.
	attr : Str, Str -> Attr(s)
	attr = |name, value| Static(name, value)

	## A text node that reads the model.
	text_of : (s -> Str) -> Html(s)
	text_of = |f| TextOf(str_fn(f))

	class_of : (s -> Str) -> Attr(s)
	class_of = |f| AttrOf("class", str_fn(f))

	attr_of : Str, (s -> Str) -> Attr(s)
	attr_of = |name, f| AttrOf(name, str_fn(f))

	## A DOM property, for example `value`. The static backend writes it as an attribute.
	prop_of : Str, (s -> Str) -> Attr(s)
	prop_of = |name, f| PropOf(name, str_fn(f))

	## A boolean attribute, for example `checked`.
	bool_of : Str, (s -> Bool) -> Attr(s)
	bool_of = |name, f| BoolOf(name, |s, _, _| f(s))

	## One style property. All style properties of an element go in one `style` attribute.
	style_of : Str, (s -> Str) -> Attr(s)
	style_of = |name, f| StyleOf(name, str_fn(f))

	## A handler for `event`. It gets the event data (input value, key name).
	on : Str, (Str, s -> s) -> Attr(s)
	on = |event, k| On(event, 0, |s, _, _, ev| k(ev, s))

	on_click : (s -> s) -> Attr(s)
	on_click = |k| On("click", 0, |s, _, _, _| k(s))

	on_dblclick : (s -> s) -> Attr(s)
	on_dblclick = |k| On("dblclick", 0, |s, _, _, _| k(s))

	on_blur : (s -> s) -> Attr(s)
	on_blur = |k| On("blur", 0, |s, _, _, _| k(s))

	## The handler gets the new value of the field.
	on_input : (Str, s -> s) -> Attr(s)
	on_input = |k| Html.on("input", k)

	## The handler gets the key name, for example "Enter".
	on_key : (Str, s -> s) -> Attr(s)
	on_key = |k| Html.on("keydown", k)

	## A handler that can start effects through the Ctx.
	on_with : Str, (Str, s, Ctx(s) => s) -> Attr(s)
	on_with = |event, h!| OnWith(event, |s, _, _, ev, ctx| h!(ev, s, ctx))

	on_click_with : (s, Ctx(s) => s) -> Attr(s)
	on_click_with = |h!| OnWith("click", |s, _, _, _, ctx| h!(s, ctx))

	## Experimental (docs 11.8): a click starts a direct-style task (`Ctx.spawn!`).
	on_click_await : (Await => (s -> s)) -> Attr(s)
	on_click_await = |task!| OnWith(
		"click",
		|s, _, _, _, ctx| {
			ctx.spawn!(task!)
			s
		},
	)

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
	## keys holes and does not visit the other `each` items (6.6).
	on_at : Lens(s, a), Str, (Str, a -> a) -> Attr(s)
	on_at = |lens, event, k| On(event, 2, |s, _, _, ev| lens.modify(s, |a| k(ev, a)))

	## `on_input` that writes only the part behind `lens` (see `on_at`).
	on_input_at : Lens(s, a), (Str, a -> a) -> Attr(s)
	on_input_at = |lens, k| Html.on_at(lens, "input", k)

	## `on_click` that writes only the part behind `lens` (see `on_at`).
	on_click_at : Lens(s, a), (a -> a) -> Attr(s)
	on_click_at = |lens, k| Html.on_at(lens, "click", |_, a| k(a))

	## A handler for `event` that changes no item that stays in a list, other
	## than the items around the handler. It can add, remove and move items, and
	## write the model outside the items. The refresh mounts the new items and
	## does not call the holes of the kept items (4.6).
	on_shape : Str, (Str, s -> s) -> Attr(s)
	on_shape = |event, k| On(event, 4, |s, _, _, ev| k(ev, s))

	## `on_click` that changes no item that stays in a list (see `on_shape`).
	on_click_shape : (s -> s) -> Attr(s)
	on_click_shape = |k| On("click", 4, |s, _, _, _| k(s))

	## In an item of an `each_sel`: on `event`, make this item the selected one.
	## Only the old and the new selected item refresh.
	on_select : Str -> Attr(Html.Sel(a))
	on_select = |event| Select(event)

	on_click_select : {} -> Attr(Html.Sel(a))
	on_click_select = |{}| Select("click")

	## liftC: a view of the part becomes a view of the whole. Paid one time, at build.
	focus : Lens(s, a), Html(a) -> Html(s)
	focus = |lens, child| lift(child, lens_zoom(lens))

	## A `focus` that states it is disjoint from sibling scopes with a different key.
	focus_keyed : Str, Lens(s, a), Html(a) -> Html(s)
	focus_keyed = |key, lens, child| Keyed(key, Html.focus(lens, child))

	## A keyed list. Each item reads only its own item.
	each : Lens(s, List(a)), (a -> Str), Html(a) -> Html(s)
	each = |lens, key, item| {
		z = {
			get: |s, env, d| item_at(lens.read(s), item_at(env, d)),
			over: |s, env, d, f| lens.modify(s, |xs| update_at(xs, item_at(env, d), f)),
			take!: item_take(lens),
			put: item_put(lens),
			step: 1,
			list: Ok(|s, env, d, f| lens.modify(s, |xs| f(item_at(env, d), xs))),
			drop: Ok(|s, env, d, p| lens.modify(s, |xs| drop_if(xs, item_at(env, d), p))),
			select: Err(Pass),
		}
		Each(|s, _, _| lens.read(s).map(key), lift(item, z))
	}

	## A keyed list with a selection, as `createSelector` in Solid. `sel` is the
	## selected key ("" for none). An item reads its own item and whether it is
	## selected (`Html.Sel`). When the selected key changes, only the old and
	## the new selected item refresh. `on_select` in an item writes `sel`.
	each_sel : Lens(s, List(a)), (a -> Str), Lens(s, Str), Html(Html.Sel(a)) -> Html(s)
	each_sel = |lens, key, sel, item| {
		wrap = |x, sk| sel_of(x, sk, key)
		z = {
			get: |s, env, d| wrap(item_at(lens.read(s), item_at(env, d)), sel.read(s)),
			over: |s, env, d, f| {
				sk = sel.read(s)
				lens.modify(s, |xs| update_at(xs, item_at(env, d), |x| f(wrap(x, sk)).item))
			},
			take!: |s, env, d, k!| {
				sk = sel.read(s)
				item_take(lens)(s, env, d, |s1, x| k!(s1, wrap(x, sk)))
			},
			put: |s, env, d, w| item_put(lens)(s, env, d, w.item),
			step: 1,
			# No `on_list` in an item of an `each_sel`: use the selection.
			list: Err(Pass),
			drop: Ok(
				|s, env, d, p| {
					sk = sel.read(s)
					lens.modify(s, |xs| drop_if(xs, item_at(env, d), |x| p(wrap(x, sk))))
				},
			),
			select: Ok(
				|s, env, d| {
					k = key(item_at(lens.read(s), item_at(env, d)))
					sel.modify(s, |_| k)
				},
			),
		}
		EachSel(|s, _, _| lens.read(s).map(key), |s, _, _| sel.read(s), lift(item, z))
	}

	## Show `child` only when `f` is true.
	show : (s -> Bool), Html(s) -> Html(s)
	show = |f, child| Show(|s, _, _| f(s), child)

	## Pick a branch by key. `branch` runs one time for each key.
	switch : (s -> Str), (Str -> Html(s)) -> Html(s)
	switch = |f, branch| Switch(str_fn(f), branch)

	## liftMC: show `child` on the `Ok` part, and nothing on `Err`.
	focus_try : Lens(s, Try(a, e)), Html(a) -> Html(s)
	focus_try = |lens, child| {
		get = |s, _, _|
			match lens.read(s) {
				Ok(a) => a
				Err(_) => crash "focus_try read an Err"
			}
		over = |s, _, _, f| lens.modify(s, |t| t.map_ok(f))
		z = { get, over, take!: shared_take(get), put: over_put(over), step: 0, list: Err(Pass), drop: Err(Pass), select: Err(Pass) }
		Show(|s, _, _| lens.read(s).is_ok(), lift(child, z))
	}

	## A key event of a keyboard subscription. `key` is the logical key ("a",
	## "Enter"), `code` the physical key ("KeyA").
	KeyEvent : { key : Str, code : Str, ctrl : Bool, shift : Bool, alt : Bool, meta : Bool, repeat : Bool }

	## A file the user picked in a file input. Effects refer to it by `id`.
	FileInfo : { id : U32, name : Str, size : U64, mime : Str }

	## Run `k` each `ms` milliseconds while this node is mounted. `k` gets the time in ms since the Unix epoch.
	every : U64, (I64, s -> s) -> Html(s)
	every = |ms, k| Sub("every", ms.to_str(), On("every", 0, |s, _, _, ev| k(I64.from_str(ev) ?? 0, s)))

	## Listen to `event` on the window while this node is mounted. `k` gets the key name of a key event, else "".
	on_window : Str, (Str, s -> s) -> Html(s)
	on_window = |event, k| Sub("window", event, On(event, 0, |s, _, _, ev| k(ev, s)))

	## A document key subscription for `event` ("keydown" or "keyup"). An empty
	## `keys` list matches all keys. With `prevent`, the browser default of a matched key does not run.
	keyboard : Str, List(Str), Bool, (Html.KeyEvent, s -> s) -> Html(s)
	keyboard = |event, keys, prevent, k| {
		arg = Str.join_with([event, if prevent "1" else "0"].concat(keys), "\n")
		Sub("key", arg, On(event, 0, |s, _, _, ev| k(key_event(ev), s)))
	}

	## All keydown events of the document.
	on_key_down : (Html.KeyEvent, s -> s) -> Html(s)
	on_key_down = |k| Html.keyboard("keydown", [], Bool.False, k)

	## Values that JS sends to port `name` (`app.sendPort`).
	on_port : Str, (Str, s -> s) -> Html(s)
	on_port = |name, k| Sub("port", name, On(name, 0, |s, _, _, ev| k(ev, s)))

	## Like `on_port`, with a Ctx.
	on_port_with : Str, (Str, s, Ctx(s) => s) -> Html(s)
	on_port_with = |name, h!| Sub("port", name, OnWith(name, |s, _, _, ev, ctx| h!(ev, s, ctx)))

	## Back and forward in the browser history. `k` gets the new URL (path, query and fragment).
	on_url_change : (Str, s -> s) -> Html(s)
	on_url_change = |k| Sub("url", "", On("url", 0, |s, _, _, ev| k(ev, s)))

	## The file picked in a file input.
	on_file : (Html.FileInfo, s -> s) -> Attr(s)
	on_file = |k| On("change", 0, |s, _, _, ev| k(file_info(ev), s))

	## Like `on_file`, with a Ctx.
	on_file_with : (Html.FileInfo, s, Ctx(s) => s) -> Attr(s)
	on_file_with = |h!| OnWith("change", |s, _, _, ev, ctx| h!(file_info(ev), s, ctx))

	## Static backend: the reference meaning of a view.
	render : Html(s), s -> Str
	render = |view, model| render_at(view, model, [])

	## The open tag of an element. Both backends print with it.
	open_tag : Str, List([Pair(Str, Str), Bare(Str), Style(Str, Str)]) -> Str
	open_tag = |tag, rattrs| {
		(plain, styles) = rattrs.fold(
			("", []),
			|(acc, ss), r|
				match r {
					Pair(n, v) => ("${acc} ${n}=\"${escape_attr(v)}\"", ss)
					Bare(n) => ("${acc} ${n}", ss)
					Style(n, v) => (acc, ss.append("${n}: ${v}"))
				},
		)
		style = if styles.is_empty() "" else " style=\"${escape_attr(Str.join_with(styles, "; "))}\""
		"<${tag}${plain}${style}>"
	}

	## The close tag. A void element (for example `input`) has none.
	close_tag : Str -> Str
	close_tag = |tag| if is_void(tag) "" else "</${tag}>"

	## Escape text for an HTML text node.
	escape_text : Str -> Str
	escape_text = |t| t.replace_each("&", "&amp;").replace_each("<", "&lt;").replace_each(">", "&gt;")
}

# The HTML parser puts each run of rows of a `table` in one `tbody` (docs
# 11.9). `el` does the same, so the templates, the static render and its parse
# agree. A row is a `tr`, or a slot whose part is a `tr`. Blank text and
# subscriptions after a row stay in its `tbody`.
table_rows : List(Html(s)) -> List(Html(s))
table_rows = |cs| {
	st = cs.fold(
		{ out: [], run: [] },
		|acc, c|
			if is_row(c) or (!acc.run.is_empty() and is_blank(c)) {
				{ out: acc.out, run: acc.run.append(c) }
			} else {
				{ out: flush_rows(acc.out, acc.run).append(c), run: [] }
			},
	)
	flush_rows(st.out, st.run)
}

flush_rows : List(Html(s)), List(Html(s)) -> List(Html(s))
flush_rows = |out, run| if run.is_empty() out else out.append(El("tbody", [], run))

is_row : Html(s) -> Bool
is_row = |node|
	match node {
		El(t, _, _) => t == "tr"
		# The part of a slot can be a slot too: an `each` of `show` rows.
		Each(_, c) | EachSel(_, _, c) | Show(_, c) | Keyed(_, c) => is_row(c)
		_ => Bool.False
	}

is_blank : Html(s) -> Bool
is_blank = |node|
	match node {
		Text(t) => t.trim() == ""
		Sub(_, _, _) => Bool.True
		_ => Bool.False
	}

# Lifting. A zoom is how a child scope reads and writes its part of the
# parent. `step` is the env entries it uses: 0 for `focus`, 1 for `each`.
# `take!` gives the part to an effectful handler, `put` writes it back.
# `take!` passes the part to a function, not in a tuple: a destructured
# tuple keeps its fields shared, so a write to the part would copy it.
# `list` writes the list with the index of the item, `drop` removes the item
# when a test is true, only for `each`. `select` writes the selection of an `each_sel`.
Zoom(s, a) : {
	get : s, List(U64), U64 -> a,
	over : s, List(U64), U64, (a -> a) -> s,
	take! : s, List(U64), U64, (s, a => s) => s,
	put : s, List(U64), U64, a -> s,
	step : U64,
	list : Try((s, List(U64), U64, (U64, List(a) -> List(a)) -> s), [Pass]),
	drop : Try((s, List(U64), U64, (a -> Bool) -> s), [Pass]),
	select : Try((s, List(U64), U64 -> s), [Pass]),
}

lens_zoom : Lens(s, a) -> Zoom(s, a)
lens_zoom = |lens| {
	get = |s, _, _| lens.read(s)
	over = |s, _, _, f| lens.modify(s, f)
	{ get, over, take!: shared_take(get), put: over_put(over), step: 0, list: Err(Pass), drop: Err(Pass), select: Err(Pass) }
}

# The item leaves the list during an effectful handler, so it is unique
# there: swap it to the end, read it, drop it. All in place.
item_take : Lens(s, List(a)) -> (s, List(U64), U64, (s, a => s) => s)
item_take = |lens|
	|s, env, d, k!| {
		i = item_at(env, d)
		s1 = lens.modify(s, |xs| swap_at(xs, i, xs.len() - 1))
		part = item_at(lens.read(s1), lens.read(s1).len() - 1)
		k!(lens.modify(s1, |xs| xs.drop_last(1)), part)
	}

item_put : Lens(s, List(a)) -> (s, List(U64), U64, a -> s)
item_put = |lens|
	|s, env, d, a|
		lens.modify(
			s,
			|xs| {
				ys = xs.append(a)
				swap_at(ys, item_at(env, d), ys.len() - 1)
			},
		)

sel_of : a, Str, (a -> Str) -> Html.Sel(a)
sel_of = |item, sel, key| { item, sel, key }

# A `match` takes the fields out of `w`, so a unique item is written in place.
# Field access (`f(w.item)`), a record update and a destructured argument all
# keep the item shared and copy it (nightly 2026-10-11, 11.4).
sel_map : Html.Sel(a), (a -> a) -> Html.Sel(a)
sel_map = |w, f|
	match w {
		{ item, sel, key } => { item: f(item), sel, key }
	}

# Remove item `i` when `p` is true. `xs` is used one time after the test, so it is written in place.
drop_if : List(a), U64, (a -> Bool) -> List(a)
drop_if = |xs, i, p| if p(item_at(xs, i)) xs.drop_at(i) else xs

# A lens zoom cannot take the part out, so the part stays shared with the
# model during an effectful handler: a nested write in the part copies it.
shared_take : (s, List(U64), U64 -> a) -> (s, List(U64), U64, (s, a => s) => s)
shared_take = |get| |s, env, d, k!| k!(s, get(s, env, d))

over_put : (s, List(U64), U64, (a -> a) -> s) -> (s, List(U64), U64, a -> s)
over_put = |over| |s, env, d, a| over(s, env, d, |_| a)

str_fn : (s -> Str) -> Out.Text(s)
str_fn = |f| |s, _, _| f(s)

item_at : List(a), U64 -> a
item_at = |xs, i|
	match xs.get(i) {
		Ok(x) => x
		Err(_) => crash "stale each index"
	}

swap_at : List(a), U64, U64 -> List(a)
swap_at = |xs, i, j|
	match xs.swap(i, j) {
		Ok(ys) => ys
		Err(_) => crash "stale each index"
	}

update_at : List(a), U64, (a -> a) -> List(a)
update_at = |xs, i, f|
	# `xs` is used one time, so a unique list is written in place (5.1).
	match xs.update(i, f) {
		Ok(ys) => ys
		Err(_) => crash "stale each index"
	}

# Read holes: read the part, call the hole of the part.

lift_text : Out.Text(a), Zoom(s, a) -> Out.Text(s)
lift_text = |f, z| |s, env, d| f((z.get)(s, env, d), env, d + z.step)

lift_flag : Out.Flag(a), Zoom(s, a) -> Out.Flag(s)
lift_flag = |f, z| |s, env, d| f((z.get)(s, env, d), env, d + z.step)

lift_keys : Out.Keys(a), Zoom(s, a) -> Out.Keys(s)
lift_keys = |f, z| |s, env, d| f((z.get)(s, env, d), env, d + z.step)

# A handler writes the part in place with `over`.
lift_fn : Out.Fn(a), Zoom(s, a) -> Out.Fn(s)
lift_fn = |k, z| |s, env, d, ev| (z.over)(s, env, d, |a| k(a, env, d + z.step, ev))

lift_reply : Out.Reply(a), Zoom(s, a) -> Out.Reply(s)
lift_reply = |f, z| |s, env, d| (z.over)(s, env, d, |a| f(a, env, d + z.step))

# An effectful handler cannot run inside `over`, so it takes the part out
# first and puts it back after. Replies are lifted by the same zoom, and the
# host gives the env at reply time.
lift_act_with : Ctx.Act(a), Zoom(s, a) -> Ctx.Act(s)
lift_act_with = |k, z|
	|s, env, d, ev, ctx|
		(z.take!)(
			s,
			env,
			d,
			|s1, part| {
				a2 = k(part, env, d + z.step, ev, Ctx.zoom(ctx, |f| lift_reply(f, z)))
				(z.put)(s1, env, d, a2)
			},
		)

lift_attr : Attr(a), Zoom(s, a) -> Attr(s)
lift_attr = |attr, z|
	match attr {
		Static(n, v) => Static(n, v)
		AttrOf(n, h) => AttrOf(n, lift_text(h, z))
		PropOf(n, h) => PropOf(n, lift_text(h, z))
		BoolOf(n, h) => BoolOf(n, lift_flag(h, z))
		StyleOf(n, h) => StyleOf(n, lift_text(h, z))
		On(e, m, k) => On(e, m, lift_fn(k, z))
		OnWith(e, k) => OnWith(e, lift_act_with(k, z))
		RemoveIf(e, p) =>
			match z.drop {
				Ok(dw) => On(e, 0, |s, env, d, ev| dw(s, env, d, |x| p(x, env, d + z.step, ev)))
				Err(Pass) => RemoveIf(e, |s, env, d, ev| p((z.get)(s, env, d), env, d + z.step, ev))
			}
		OnList(e, f) =>
			match z.list {
				Ok(lw) => On(e, 1, |s, env, d, ev| lw(s, env, d, |i, xs| f(ev, i, xs)))
				Err(Pass) => crash "on_list is not in the item template of an each (each_sel has none)"
			}
		Select(e) =>
			match z.select {
				Ok(sw) => On(e, 3, |s, env, d, _| sw(s, env, d))
				Err(Pass) => Select(e)
			}
	}

# liftC on a tree: map over the nodes one time.
lift : Html(a), Zoom(s, a) -> Html(s)
lift = |node, z|
	match node {
		Text(t) => Text(t)
		TextOf(h) => TextOf(lift_text(h, z))
		El(tag, attrs, cs) => El(tag, attrs.map(|a| lift_attr(a, z)), cs.map(|c| lift(c, z)))
		Each(keys, item) => Each(lift_keys(keys, z), lift(item, z))
		EachSel(keys, sel, item) => EachSel(lift_keys(keys, z), lift_text(sel, z), lift(item, z))
		Show(f, c) => Show(lift_flag(f, z), lift(c, z))
		Switch(k, branch) => Switch(lift_text(k, z), |key| lift(branch(key), z))
		Keyed(key, c) => Keyed(key, lift(c, z))
		Sub(kind, arg, a) => Sub(kind, arg, lift_attr(a, z))
	}

# ---- static backend ----

# Each hole kind is called at one place, so its dispatch code is not
# repeated (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 8.4): the holes of a node are
# listed first, then called in one `map`.
render_at : Html(s), s, List(U64) -> Str
render_at = |node, model, env| {
	(ths, fhs) = holes_of(node)
	texts = ths.map(|h| h(model, env, 0))
	flags = fhs.map(|h| h(model, env, 0))
	text = texts.first() ?? ""
	match node {
		Text(t) => Html.escape_text(t)
		TextOf(_) => Html.escape_text(text)
		El(tag, attrs, cs) => {
			inner = cs.fold("", |acc, c| Str.concat(acc, render_at(c, model, env)))
			"${Html.open_tag(tag, resolve(attrs, texts, flags))}${inner}${Html.close_tag(tag)}"
		}
		Each(keys, item) | EachSel(keys, _, item) =>
		# The accumulator is a plain string, so each concat appends in place.
			keys(model, env, 0).fold_with_index("", |out, _, i| Str.concat(out, render_at(item, model, env.append(i))))
		Show(_, c) => if flags.first() ?? Bool.False render_at(c, model, env) else ""
		Switch(_, branch) => render_at(branch(text), model, env)
		Keyed(_, c) => render_at(c, model, env)
		Sub(_, _, _) => ""
	}
}

# The text holes and flag holes of a node, in order.
holes_of : Html(s) -> (List(Out.Text(s)), List(Out.Flag(s)))
holes_of = |node|
	match node {
		TextOf(h) | Switch(h, _) => ([h], [])
		Show(f, _) => ([], [f])
		El(_, attrs, _) =>
			attrs.fold(
				([], []),
				|(ts, fs), a|
					match a {
						AttrOf(_, h) | PropOf(_, h) | StyleOf(_, h) => (ts.append(h), fs)
						BoolOf(_, f) => (ts, fs.append(f))
						_ => (ts, fs)
					},
			)
		_ => ([], [])
	}

# The attributes of an element with the values of its holes, in the order of `holes_of`.
resolve : List(Attr(s)), List(Str), List(Bool) -> List([Pair(Str, Str), Bare(Str), Style(Str, Str)])
resolve = |attrs, texts, flags| {
	start = { out: [], t: 0, f: 0 }
	attrs.fold(
		start,
		|st, a|
			match a {
				Static(n, v) => { ..st, out: st.out.append(Pair(n, v)) }
				AttrOf(n, _) | PropOf(n, _) => { ..st, out: st.out.append(Pair(n, texts.get(st.t) ?? "")), t: st.t + 1 }
				StyleOf(n, _) => { ..st, out: st.out.append(Style(n, texts.get(st.t) ?? "")), t: st.t + 1 }
				BoolOf(n, _) => { ..st, out: if flags.get(st.f) ?? Bool.False st.out.append(Bare(n)) else st.out, f: st.f + 1 }
				On(_, _, _) | OnWith(_, _) | RemoveIf(_, _) | OnList(_, _) | Select(_) => st
			},
	).out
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

escape_attr : Str -> Str
escape_attr = |t| Html.escape_text(t).replace_each("\"", "&quot;")

is_void : Str -> Bool
is_void = |tag| ["area", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"].contains(tag)

expect Html.render(Html.el("p", [Html.class("a")], [Html.text("x < y & \"z\"")]), {}) == "<p class=\"a\">x &lt; y &amp; \"z\"</p>"

expect Html.render(Html.el("input", [Html.attr_of("value", |m| m), Html.bool_of("checked", |_| Bool.True)], []), "a\"b") == "<input value=\"a&quot;b\" checked>"

expect {
	view = Html.el("div", [Html.style_of("color", |m| m.c), Html.style_of("width", |_| "1px")], [Html.show(|m| m.on, Html.text("on"))])
	Html.render(view, { c: "red", on: Bool.False }) == "<div style=\"color: red; width: 1px\"></div>"
}

expect {
	lens = Lens.new(|m| m.r, |m, f| { ..m, r: f(m.r) })
	view = Html.focus_try(lens, Html.text_of(|n| n.to_str()))
	ok : { r : Try(I64, [None]) }
	ok = { r: Ok(5) }
	none : { r : Try(I64, [None]) }
	none = { r: Err(None) }
	Html.render(view, ok) == "5" and Html.render(view, none) == ""
}

expect {
	e = key_event("a\tKeyA\t18")
	e.key == "a" and e.code == "KeyA" and e.shift and e.repeat and !e.ctrl and !e.alt and !e.meta
}

expect file_info("3\t79\ttext/plain\tnotes.txt") == { id: 3, size: 79, mime: "text/plain", name: "notes.txt" }

expect {
	row = Html.el("tr", [], [Html.el("td", [], [Html.text_of(|m| m)])])
	view = Html.el("table", [], [Html.el("caption", [], []), Html.text(" "), row, Html.text(" "), Html.show(|_| Bool.True, row), Html.el("tfoot", [], [])])
	Html.render(view, "x") == "<table><caption></caption> <tbody><tr><td>x</td></tr> <tr><td>x</td></tr></tbody><tfoot></tfoot></table>"
}

# The rows of an `each` whose item is a `show` of a `tr` (a filtered table) go in a `tbody` too.
expect {
	row = Html.show(|x| x != "b", Html.el("tr", [], [Html.el("td", [], [Html.text_of(|x| x)])]))
	lens = Lens.new(|m| m, |m, f| f(m))
	view = Html.el("table", [], [Html.each(lens, |x| x, row)])
	Html.render(view, ["a", "b", "c"]) == "<table><tbody><tr><td>a</td></tr><tr><td>c</td></tr></tbody></table>"
}
