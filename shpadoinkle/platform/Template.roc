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
		stubs = { text: no_text({}), keys: no_keys({}), act: group([], ctx), branch: no_branch({}) }
		{ ops: lower_node(node, ctx, stubs, []) }
	}

	ops_of : Template(s) -> List(Template.Op(s))
	ops_of = |t| t.ops
}

Act(s) : [Pure(Out.Fn(s)), With(Ctx.Act(s))]

Stubs(s) : { text : Box((Template.Call(s) -> Str)), keys : Box((Template.Call(s) -> List(Str))), act : Box((Template.Call(s) => Box(s))), branch : Box((Str -> Template(s))) }

op : Stubs(s), U8, U32, Str, Str -> Template.Op(s)
op = |st, code, n, a, b| { code, n, a, b, text: st.text, keys: st.keys, act: st.act, branch: st.branch }

lower_node : Html(s), (U32 -> Ctx(s)), Stubs(s), List(Template.Op(s)) -> List(Template.Op(s))
lower_node = |node, ctx, st, acc|
	match node {
		Text(t) => acc.append(op(st, 2, 0, t, ""))
		TextOf(f) => acc.append({ ..op(st, 3, 0, "", ""), text: text_box(f) })
		El(tag, attrs, cs) => {
			a1 = acc.append(op(st, 1, cs.len().to_u32_wrap(), tag, ""))
			a2 = attrs.fold(a1, |a, at| lower_attr(at, ctx, st, a))
			cs.fold(a2, |a, c| lower_node(c, ctx, st, a))
		}
		Each(keys, item) => lower_node(item, ctx, st, acc.append({ ..op(st, 4, 0, "", ""), keys: keys_box(keys) }))
		EachSel(keys, sel, item) => lower_node(item, ctx, st, acc.append({ ..op(st, 9, 0, "", ""), keys: keys_box(keys), text: text_box(sel) }))
		Show(f, c) => lower_node(c, ctx, st, acc.append({ ..op(st, 5, 0, "", ""), text: flag_box(f) }))
		Switch(k, br) => acc.append({ ..op(st, 6, 0, "", ""), text: text_box(k), branch: branch_box(br, ctx) })
		Keyed(key, c) => lower_node(c, ctx, st, acc.append(op(st, 7, 0, key, "")))
		# A subscription is not a DOM node.
		Sub(kind, arg, a) =>
			match a {
				On(_, _, k) => acc.append({ ..op(st, 8, 0, kind, arg), act: group([Pure(k)], ctx) })
				OnWith(_, k) => acc.append({ ..op(st, 8, 0, kind, arg), act: group([With(k)], ctx) })
				_ => acc
			}
	}

# A `RemoveIf`, `OnList` or `Select` outside an `each` (or `each_sel`) does nothing. Inside, `each` made it an `On` or `OnUp`.
lower_attr : Attr(s), (U32 -> Ctx(s)), Stubs(s), List(Template.Op(s)) -> List(Template.Op(s))
lower_attr = |at, ctx, st, a|
	match at {
		Static(n, v) => a.append(op(st, 10, 0, n, v))
		AttrOf(n, f) => a.append({ ..op(st, 11, 0, n, ""), text: text_box(f) })
		PropOf(n, f) => a.append({ ..op(st, 12, 0, n, ""), text: text_box(f) })
		BoolOf(n, f) => a.append({ ..op(st, 13, 0, n, ""), text: flag_box(f) })
		StyleOf(n, f) => a.append({ ..op(st, 14, 0, n, ""), text: text_box(f) })
		# Codes 20 to 23: the handler mode is the code minus 20.
		On(e, m, k) => a.append({ ..op(st, 20 + m, 0, e, ""), act: group([Pure(k)], ctx) })
		OnWith(e, k) => a.append({ ..op(st, 20, 0, e, ""), act: group([With(k)], ctx) })
		_ => a
	}

# Boxed functions for the host. Roc only makes them; the host calls them.

text_box : Out.Text(s) -> Box((Template.Call(s) -> Str))
text_box = |f| Box.box(|c| f(Box.unbox(c.model), c.env, 0))

# "1" for true, "" for false.
flag_box : Out.Flag(s) -> Box((Template.Call(s) -> Str))
flag_box = |f| Box.box(|c| if f(Box.unbox(c.model), c.env, 0) "1" else "")

keys_box : Out.Keys(s) -> Box((Template.Call(s) -> List(Str)))
keys_box = |f| Box.box(|c| f(Box.unbox(c.model), c.env, 0))

# A switch branch is lowered when the host asks for its key.
branch_box : (Str -> Html(s)), (U32 -> Ctx(s)) -> Box((Str -> Template(s)))
branch_box = |br, ctx| Box.box(|key| Template.lower(br(key), ctx))

# A handler gives the new model. The model is not kept for a fallback, so it
# stays unique (6.7). Only a handler with a Ctx makes the Ctx of its block.
group : List(Act(s)), (U32 -> Ctx(s)) -> Box((Template.Call(s) => Box(s)))
group = |hs, ctx|
	Box.box(
		|{ model, env, ev, block }| {
			var $m = Box.unbox(model)
			for h in hs {
				$m = match h {
					Pure(k) => k($m, env, 0, ev)
					With(k) => k($m, env, 0, ev, ctx(block))
				}
			}
			Box.box($m)
		},
	)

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
