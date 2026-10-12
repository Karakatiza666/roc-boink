import shp.Html
import shp.Out
import shp.Ctx
import shp.Attr
import shp.Lens

## Template lowering (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 8.2). It walks a
## view one time and gives a flat list of ops in pre-order. The host builds
## the HTML, node refs, holes, handlers and slots from it
## (shpadoinkle/host/compile.zig). Each hole, handler and branch is a boxed
## function that the host calls directly. Roc code never calls a boxed
## function, so the app has no boxy runtime (8.4).
Template(s) := { ops : List(Template.Op(s)) }.{

	## The argument of each call from the host: the model, the env, the event
	## data ("" for a hole) and the handle of the block (for the Ctx).
	Call(s) : { model : Box(s), env : List(U64), ev : Str, block : U32 }

	## One node or attribute. Codes, with the fields they use:
	## 1 element (`a` tag, `n` children), 2 static text (`a`), 3 text hole (`text`),
	## 4 each (`keys`), 5 show (`text` gives "" for false), 6 switch (`text` gives
	## the key, `branch` the template of a key), 7 keyed (`a` key), 8 subscription
	## (`a` kind, `b` argument, `act`), 9 each with a selection (`keys`, `text`
	## gives the selected key). Attributes follow their element: 10 static
	## (`a` name, `b` value), 11 attribute, 12 property, 13 boolean (`text` gives
	## "" for false), 14 style property, 20 handler (`a` event, `act`), 21 handler
	## that writes the list around its item (`on_list`), 22 handler that changes
	## no list (`on_at`), 23 handler that writes only the selection (`on_select`).
	## Each, each with a selection, show and keyed have one child node after
	## them. Fields an op does not use hold a stub.
	Op(s) : { code : U8, n : U32, a : Str, b : Str, text : Box((Template.Call(s) -> Str)), keys : Box((Template.Call(s) -> List(Str))), act : Box((Template.Call(s) => Box(s))), branch : Box((Str -> Template(s))) }

	## Lower a view. `ctx` gives the Ctx of a block handle.
	lower : Html(s), (U32 -> Ctx(s)) -> Template(s)
	lower = |node, ctx| {
		stubs = { text: no_text({}), keys: no_keys({}), act: no_act({}), branch: no_branch({}) }
		{ ops: lower_node(node, ctx, stubs, []) }
	}

	ops_of : Template(s) -> List(Template.Op(s))
	ops_of = |t| t.ops
}

Act(s) : [Pure(Out.Fn(s)), With(Ctx.Act(s))]

Stubs(s) : { text : Box((Template.Call(s) -> Str)), keys : Box((Template.Call(s) -> List(Str))), act : Box((Template.Call(s) => Box(s))), branch : Box((Str -> Template(s))) }

op : Stubs(s), U8, U32, Str, Str -> Template.Op(s)
op = |st, code, n, a, b| { code, n, a, b, text: st.text, keys: st.keys, act: st.act, branch: st.branch }

# An op with its own boxes, the stubs for the others. No record update, so
# no stub is counted and dropped again (docs 7.2).
op_with : U8, Str, Str, Stubs(s) -> Template.Op(s)
op_with = |code, a, b, f| { code, n: 0, a, b, text: f.text, keys: f.keys, act: f.act, branch: f.branch }

# A loop with a stack of nodes, not a recursive function: LLVM inlines the
# first level of a recursive function into its caller, which copied all of
# the lowering into the branch box (docs 7.2).
lower_node : Html(s), (U32 -> Ctx(s)), Stubs(s), List(Template.Op(s)) -> List(Template.Op(s))
lower_node = |root, ctx, st, acc0| {
	var $acc = acc0
	var $todo = [root]
	while !$todo.is_empty() {
		node = $todo.last() ?? root
		$todo = $todo.drop_last(1)
		match node {
			Text(t) => {
				$acc = $acc.append(op(st, 2, 0, t, ""))
			}
			TextOf(f) => {
				$acc = $acc.append(op_with(3, "", "", { text: text_box(f), keys: st.keys, act: st.act, branch: st.branch }))
			}
			El(tag, attrs, cs) => {
				$acc = attrs.fold($acc.append(op(st, 1, cs.len().to_u32_wrap(), tag, "")), |a, at| lower_attr(at, ctx, st, a))
				$todo = $todo.concat(cs.rev())
			}
			Each(keys, item) => {
				$acc = $acc.append(op_with(4, "", "", { text: st.text, keys: keys_box(keys), act: st.act, branch: st.branch }))
				$todo = $todo.append(item)
			}
			EachSel(keys, sel, item) => {
				$acc = $acc.append(op_with(9, "", "", { text: text_box(sel), keys: keys_box(keys), act: st.act, branch: st.branch }))
				$todo = $todo.append(item)
			}
			Show(f, c) => {
				$acc = $acc.append(op_with(5, "", "", { text: text_box(f), keys: st.keys, act: st.act, branch: st.branch }))
				$todo = $todo.append(c)
			}
			Switch(k, br) => {
				$acc = $acc.append(op_with(6, "", "", { text: text_box(k), keys: st.keys, act: st.act, branch: branch_box(br, ctx) }))
			}
			Keyed(key, c) => {
				$acc = $acc.append(op(st, 7, 0, key, ""))
				$todo = $todo.append(c)
			}
			# A subscription is not a DOM node.
			Sub(kind, arg, a) => {
				$acc = match a {
					On(_, _, h) => $acc.append(op_with(8, kind, arg, { text: st.text, keys: st.keys, act: act_box(h, ctx), branch: st.branch }))
					_ => $acc
				}
			}
		}
	}
	$acc
}

# A `RemoveIf`, `OnList` or `Select` outside an `each` (or `each_sel`) does nothing. Inside, `each` made it an `On` or `OnUp`.
lower_attr : Attr(s), (U32 -> Ctx(s)), Stubs(s), List(Template.Op(s)) -> List(Template.Op(s))
lower_attr = |at, ctx, st, a|
	match at {
		Static(n, v) => a.append(op(st, 10, 0, n, v))
		# Codes 11 to 14: the hole kind is the code.
		Hole(k, n, f) => a.append(op_with(k, n, "", { text: text_box(f), keys: st.keys, act: st.act, branch: st.branch }))
		# Codes 20 to 23: the handler mode is the code minus 20.
		On(e, m, h) => a.append(op_with(20 + m, e, "", { text: st.text, keys: st.keys, act: act_box(h, ctx), branch: st.branch }))
		_ => a
	}

# Boxed functions for the host. Roc only makes them; the host calls them.

text_box : Out.Text(s) -> Box((Template.Call(s) -> Str))
text_box = |f| Box.box(|c| f(Box.unbox(c.model), c.env, 0))

keys_box : Out.Keys(s) -> Box((Template.Call(s) -> List(Str)))
keys_box = |f| Box.box(|c| f(Box.unbox(c.model), c.env, 0))

# A switch branch is lowered when the host asks for its key.
branch_box : (Str -> Html(s)), (U32 -> Ctx(s)) -> Box((Str -> Template(s)))
branch_box = |br, ctx| Box.box(|key| Template.lower(br(key), ctx))

# A handler gives the new model. The model is not kept for a fallback, so it
# stays unique (6.7). Only a handler with a Ctx makes the Ctx of its block.
act_box : Act(s), (U32 -> Ctx(s)) -> Box((Template.Call(s) => Box(s)))
act_box = |h, ctx|
	Box.box(
		|{ model, env, ev, block }| {
			m = Box.unbox(model)
			Box.box(
				match h {
					Pure(k) => k(m, env, 0, ev)
					With(k) => k(m, env, 0, ev, ctx(block))
				},
			)
		},
	)

no_act : {} -> Box((Template.Call(s) => Box(s)))
no_act = |{}| Box.box(|c| c.model)

no_text : {} -> Box((Template.Call(s) -> Str))
no_text = |{}| Box.box(|_| "")

no_keys : {} -> Box((Template.Call(s) -> List(Str)))
no_keys = |{}| Box.box(|_| [])

no_branch : {} -> Box((Str -> Template(s)))
no_branch = |{}| Box.box(|_| { ops: [] })

# ---- tests ----

codes : Html(s) -> List((U8, U32, Str, Str))
codes = |view| Template.ops_of(Template.lower(view, |_| Ctx.none({}))).map(|o| (o.code, o.n, o.a, o.b))

# Pre-order: the element, its attributes, then its children.
expect {
	view : Html(Str)
	view = Html.el("p", [Html.class("a"), Html.attr_of("title", |m| m)], [Html.text("x"), Html.text_of(|m| m)])
	codes(view) == [(1, 2, "p", ""), (10, 0, "class", "a"), (11, 0, "title", ""), (2, 0, "x", ""), (3, 0, "", "")]
}

# Each, show and keyed have one child after them. A switch has none.
expect {
	view : Html({ xs : List(Str), on : Bool, n : U64 })
	view = Html.el(
		"div",
		[],
		[
			Html.each(Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) }), |x| x, Html.text_of(|x| x)),
			Html.show(|m| m.on, Html.text("s")),
			Html.focus_keyed("k", Lens.new(|m| m.n, |m, f| { ..m, n: f(m.n) }), Html.text("n")),
			Html.switch(|m| if m.on "a" else "b", |key| Html.text(key)),
		],
	)
	codes(view).map(|(c, _, _, _)| c) == [1, 4, 3, 5, 2, 7, 2, 6]
}

# Handlers and subscriptions. A `remove_if` outside an `each` gives no op; inside, a handler. `on_list` gives code 21.
expect {
	lens = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	view = Html.el(
		"p",
		[Html.remove_if("click", |_, _| Bool.True), Html.on_key(|_, m| m)],
		[Html.every(10, |t, m| { ..m, n: m.n + t }), Html.each(lens, |x| x, Html.el("b", [Html.on_click_remove({}), Html.on_list("input", |_, _, xs| xs)], []))],
	)
	codes(view) == [(1, 2, "p", ""), (20, 0, "keydown", ""), (8, 0, "every", "10"), (4, 0, "", ""), (1, 0, "b", ""), (20, 0, "click", ""), (21, 0, "input", "")]
}

# A switch branch is lowered when the host asks for its key.
expect {
	view : Html(Str)
	view = Html.switch(|m| m, |key| Html.el("i", [], [Html.text(key)]))
	t = Template.lower(view, |_| Ctx.none({}))
	b = match Template.ops_of(t).first() {
		Ok(o) => Template.ops_of((Box.unbox(o.branch))("x")).map(|x| x.a)
		Err(_) => []
	}
	b == ["i", "x"]
}

# each_sel gives code 9 with its item after it. In the item, `on_click_select` gives code 23. `on_input_at` gives code 22.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	sel = Lens.new(|m| m.sel, |m, f| { ..m, sel: f(m.sel) })
	row : Html(Html.Sel(Str))
	row = Html.el("b", [Html.on_click_select({})], [])
	view = Html.el("p", [Html.on_input_at(sel, |v, _| v)], [Html.each_sel(rows, |r| r, sel, row)])
	codes(view) == [(1, 1, "p", ""), (22, 0, "input", ""), (9, 0, "", ""), (1, 0, "b", ""), (23, 0, "click", "")]
}

# `on_click_shape` gives code 24, also in an item.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	view : Html({ rows : List(Str) })
	view = Html.el("p", [Html.on_click_shape(|m| m)], [Html.each(rows, |r| r, Html.el("b", [Html.on_shape("keydown", |_, r| r)], []))])
	codes(view) == [(1, 1, "p", ""), (24, 0, "click", ""), (4, 0, "", ""), (1, 0, "b", ""), (24, 0, "keydown", "")]
}
