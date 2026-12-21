import View
import Lift
import Out
import Ctx
import Attr
import Lazy
import Lens

## Template lowering (docs/BOINK_SIGNALS.md, 8.2). It walks a
## view one time and gives a flat list of ops in pre-order. The host builds
## the HTML, node refs, holes, handlers and slots from it
## (hostlib/engine/compile.zig). Each hole, handler and branch is a boxed
## function that the host calls directly. Roc code never calls a boxed
## function, so the app has no boxy runtime (8.4).
Template(s) := { ops : List(Template.Op(s)), gates : List(Box((Template.Pair(s) -> List(Bool)))) }.{

	## The argument of each call from the host: the model, the env, the event
	## data ("" for a hole) and the handle of the block (for the Ctx).
	Call(s) : { model : Box(s), env : List(U64), ev : Str, block : Block }

	## The handle of a block (a mounted part of the template: the root, a row, a
	## branch). The host makes it and gives it back in each `Call`; an app never
	## reads inside it. Apps name it `Template.Block` in the `ops` signature, so the representation can change without touching them.
	Block : U64

	## One node or attribute. Codes, with the fields they use:
	## 1 element (`a` tag, `n` children), 2 static text (`a`), 3 text hole (`text`),
	## 4 each (`keys`), 5 show (`text` gives "" for false), 6 switch (`text` gives
	## the key, `branch` the template of a key; `n` 1: `View.remount`, whose branch does
	## not read the key, so the host compiles it one time and remounts it when the
	## key changes), 7 scope (`a` key: byte 1 then labels is a label scope, any
	## other key a plain scope, only its child; `n` 0), 8 subscription
	## (`a` kind, `b` argument, `act`; `n` the handler's mode in bits 0 to 2, and from
	## boink with bit 3 set, its write set in bits 4 and up), 0 nothing (a subscription without a
	## handler; a host skips it), 9 each with a watched hole (`keys`; `n` 0: `text`
	## gives the selected key; `n` 1: an `each_with`, whose `text` the host does not
	## call (a write that reaches it refreshes all items); `n` 2 and up: a gate, `gates[n - 2]` compares
	## the part before and after a full write, and its child is an `each` (a
	## gated list) or the part of a `focus_eq` (one scope)). A task node is a subscription of kind
	## "task" (`View.task`). Attributes follow their element: 10 static
	## (`a` name, `b` value), 11 attribute, 12 property, 13 boolean (`text` gives
	## "" for false), 14 style property, 15 an item action outside its list
	## (`remove_if`, `on_list`, `on_select` outside an `each`/`each_sel`, from
	## `lower_checked`: `a` the event, `b` the function; it does nothing, the host
	## reports it when it compiles the template), 20 handler (`a` event, `act`), 21 handler
	## that writes the list around its item (`on_list`), 23 handler that writes only
	## the selection (`on_select`). Bit 2 without bit 1 (22) means nothing: the host
	## reads it as 20. 16 a derived value, a node (docs/BOINK_CONSOLIDATE.md 11.2): `branch`
	## gives its table, `[]` when the value did not change, else op 16 (the next derive,
	## which holds the new value) and then the readers. `n` 1: the readers are ops of the
	## template with a reader mark in the high half of their `n` (hostlib/engine/compile.zig,
	## READER_SHIFT; boink; `b` its read set, `a` its place), and `n` 3 a derive with no equality
	## cut-off (an iterated `{#each}`); `n` 0: the readers are the child part (`View.Derive`). No child op.
	## 17 an await (docs/BOINK_TASK_WRITES.md 4.3): `text` gives the key, `act` starts the
	## task (the host calls it with the model and env of the await's block, the pending
	## part's block and the key in `ev`; the start gets the model, env and depth 0, as a
	## handler does, and the box gives the model back unchanged), and the pending part is its one child. The task's end
	## hands the host the table of the settled part (`lower_await`): op 0 its render
	## closure, which the host never mounts, then the part.
	## 18 a lazy each (WN, `View.EachBy` kind 3): `keys` its keys hole, `text` its header
	## hole; its child is the carrier of its part, an element op (1) that is no element: `a`
	## the options, `n` 2 when its range handler, a subscription (8) of kind "range" of the
	## template the lazy each is in (whose event data is `Lazy.data`), comes before the item,
	## else 1.
	## Ops 16 to 18 are not attributes, though their codes are above 10.
	## Mode bits can be combined (`Attr.keeps_items`, drop self 8), so handler
	## codes are 20 to 27. Each, each with a watched hole, a gate, show and scope
	## have one child node after them. Codes 10 and up are attributes. Fields an
	## op does not use hold a stub.
	##
	## Read and write sets (docs/TEMPLATES_DESIGN.md 5.11): a template compiler may put
	## them in the `b` of a hole (3, 5, 6, 11 to 14: the model fields it reads), an
	## each (4, 9: the fields its keys read, then those of its watched hole) and a
	## handler (20 to 27: the fields it writes), as decimal numbers with a bit for
	## each root field, split by a space. A host built with sets does not call a
	## hole that reads no field the handler wrote. "" (as `lower` makes it): all.
	Op(s) : { code : U8, n : U32, a : Str, b : Str, text : Box((Template.Call(s) -> Str)), keys : Box((Template.Call(s) -> List(Str))), act : Box((Template.Call(s) => Box(s))), branch : Box((Template.Call(s) -> Template(s))) }

	## The argument of a gate call (code 9, `n` 2 and up): the model before and after
	## a full write, the env, and the old index of each new item of an `each`
	## ([] for the first call, and for a `focus_eq`).
	Pair(s) : { old : Box(s), new : Box(s), env : List(U64), map : List(U64) }

	## Lower a view. `ctx` gives the Ctx of a block handle.
	lower : View(s), (Block -> Ctx(s)) -> Template(s)
	lower = |node, ctx| lower_node([node], { ctx, settle!: |_, _| {} }, stubs({}), lower_attr)

	## `lower` for a platform that settles await blocks: `settle!(block, table)` hands the
	## host the table of a settled part, for the await whose pending part is the block
	## `block`. `roots(part)` gives the roots of that table, a stack: the part, then op 0
	## (the platform's law flavor: a text hole that renders the part; release: `Text("")`).
	lower_await : View(s), (Block -> Ctx(s)), (Block, Template(s) => {}), (View(s) -> List(View(s))) -> Template(s)
	lower_await = |node, ctx, settle!, roots| lower_node([node], { ctx, settle!: table_settle(ctx, settle!, roots, lower_attr) }, stubs({}), lower_attr)

	## `lower` for a template whose platform lowers a settled part: `settle!(block, part)`
	## hands the platform the settled part as a view, for the await whose pending part is
	## the block `block` (the settle of a boink template's `ops`; a plain view in a
	## boink template, AW11).
	lower_settle : View(s), (Block -> Ctx(s)), (Block, View(s) => {}) -> Template(s)
	lower_settle = |node, ctx, settle!| lower_node([node], { ctx, settle! }, stubs({}), lower_attr)

	## The table of a settled part: op 0 is its render closure (a text hole the host
	## never mounts; the platform's law render, "" in a release build), then the part.
	settled : View(s), (Block -> Ctx(s)), (View(s) -> List(View(s))) -> Template(s)
	settled = |part, ctx, roots| lower_node(roots(part), { ctx, settle!: |_, _| {} }, stubs({}), lower_attr)

	## The table of a settled part for a platform that settles (`settled` with the settle of
	## `lower_await`): an await in the part settles too. The op list flavor of a platform
	## gives a template's `ops` a settle that lowers the part with it (boink, step AW3).
	settled_await : View(s), (Block -> Ctx(s)), (Block, Template(s) => {}), (View(s) -> List(View(s))) -> Template(s)
	settled_await = |part, ctx, settle!, roots| lower_node(roots(part), { ctx, settle!: table_settle(ctx, settle!, roots, lower_attr) }, stubs({}), lower_attr)

	## `settled_await` with the checked attribute lowering (`lower_await_checked`).
	settled_await_checked : View(s), (Block -> Ctx(s)), (Block, Template(s) => {}), (View(s) -> List(View(s))) -> Template(s)
	settled_await_checked = |part, ctx, settle!, roots| lower_node(roots(part), { ctx, settle!: table_settle(ctx, settle!, roots, lower_attr_checked) }, stubs({}), lower_attr_checked)

	## `lower` for a host that reports an item action outside its list
	## (`remove_if`, `on_list`, `on_select` outside an `each`/`each_sel`): such an
	## action is op 15 (`a` the event, `b` the function) instead of nothing. The
	## native platforms use it (Blitz and DVUI through `lower_await_checked`, macOS); the
	## DVUI, Blitz and macOS hosts report the op. The web platform uses `lower_await`, so its apps carry
	## no code for it (an op of its own cost every web app 0.1 to 0.35 KB).
	lower_checked : View(s), (Block -> Ctx(s)) -> Template(s)
	lower_checked = |node, ctx| lower_node([node], { ctx, settle!: |_, _| {} }, stubs({}), lower_attr_checked)

	## `lower_checked` for a platform that settles await blocks, as `lower_await` is for
	## `lower` (the desktop platforms).
	lower_await_checked : View(s), (Block -> Ctx(s)), (Block, Template(s) => {}), (View(s) -> List(View(s))) -> Template(s)
	lower_await_checked = |node, ctx, settle!, roots| lower_node([node], { ctx, settle!: table_settle(ctx, settle!, roots, lower_attr_checked) }, stubs({}), lower_attr_checked)

	## The `branch` of op 16 for a `View.value` node (`{@render e}`, generated code): the
	## table of the derive, as `lower` makes it. The call gives `[]` when the key is equal
	## to the one the node holds, else the next derive (op 16) and the child. `cx` gives the
	## Ctx of a block handle. A view that is not a `View.value` gives no ops.
	value_branch : View(s), (Block -> Ctx(s)) -> Box((Call(s) -> Template(s)))
	value_branch = |node, cx|
		match node {
			Derive(g) => derive_box(g, { ctx: cx, settle!: |_, _| {} }, lower_attr)
			_ => Box.box(|_| { ops: [], gates: [] })
		}

	## The gates of a template, by gate number (an op with code 9 and `n` 2 + the number).
	## A separate list, not an op field: an op field costs every app code (docs 7.2).
	gates_of : Template(s) -> List(Box((Template.Pair(s) -> List(Bool))))
	gates_of = |t| t.gates

	ops_of : Template(s) -> List(Template.Op(s))
	ops_of = |t| t.ops
}

Act(s) : [Pure(Out.Fn(s)), With(Ctx.Act(s))]

# The platform for the lowering: the Ctx of a block, and the settle of an await, which
# gets the pending part's block and the settled part.
Pf(s) : { ctx : Template.Block -> Ctx(s), settle! : Template.Block, View(s) => {} }

# The settle of a platform that takes the table of a settled part (`lower_await`): it lowers
# the part here (its roots by `roots`, op 0: its render closure) with this same settle, and
# hands `settle!` the table. Only the start of an await calls it, so an app with no await
# links no settle code.
table_settle : (Template.Block -> Ctx(s)), (Template.Block, Template(s) => {}), (View(s) -> List(View(s))), LowerAttr(s) -> (Template.Block, View(s) => {})
table_settle = |ctx, settle!, roots, la| |block, part| settle!(block, lower_node(roots(part), { ctx, settle!: table_settle(ctx, settle!, roots, la) }, stubs({}), la))

Stubs(s) : { text : Box((Template.Call(s) -> Str)), keys : Box((Template.Call(s) -> List(Str))), act : Box((Template.Call(s) => Box(s))), branch : Box((Template.Call(s) -> Template(s))) }

op : Stubs(s), U8, U32, Str, Str -> Template.Op(s)
op = |st, code, n, a, b| { code, n, a, b, text: st.text, keys: st.keys, act: st.act, branch: st.branch }

# An op with its own boxes, the stubs for the others. No record update, so
# no stub is counted and dropped again (docs 7.2).
op_with : U8, Str, Str, Stubs(s) -> Template.Op(s)
op_with = |code, a, b, f| { code, n: 0, a, b, text: f.text, keys: f.keys, act: f.act, branch: f.branch }

# A loop with a stack of nodes, not a recursive function: LLVM inlines the
# first level of a recursive function into its caller, which copied all of
# the lowering into the branch box (docs 7.2).
stubs : {} -> Stubs(s)
stubs = |{}| { text: no_text({}), keys: no_keys({}), act: no_act({}), branch: no_branch({}) }

# How an attribute becomes ops: `lower_attr`, or `lower_attr_checked` (desktop).
LowerAttr(s) : Attr(s), Pf(s), Stubs(s), List(Template.Op(s)) -> List(Template.Op(s))

# `roots` is a stack: the last root is lowered first.
lower_node : List(View(s)), Pf(s), Stubs(s), LowerAttr(s) -> Template(s)
lower_node = |roots, pf, st, la| {
	var $acc = []
	var $gates = []
	var $todo = roots
	while !$todo.is_empty() {
		node = $todo.last() ?? Text("")
		$todo = $todo.drop_last(1)
		# One op for each node, then the attributes of an element, then the
		# children on the stack. One `append` of each kind, not one per node kind.
		o = match node {
			Text(t) => op(st, 2, 0, t, "")
			TextOf(f) => op_with(3, "", "", { text: text_box(f), keys: st.keys, act: st.act, branch: st.branch })
			El(tag, _, cs) => op(st, 1, cs.len().to_u32_wrap(), tag, "")
			Each(keys, _) => op_with(4, "", "", { text: st.text, keys: keys_box(keys), act: st.act, branch: st.branch })
			# Kinds 0 and 1: op 9 with `n` the kind (op 9 `n` 2 and up are gates). Kind 3: a lazy
			# each (op 18), its part after it. One branch for all kinds: a branch costs code in every
			# app (docs 7.2).
			EachBy(kind, keys, watch, _) => {
				code: if (kind == 3) 18 else 9,
				n: if (kind < 2) kind.to_u32() else 0,
				a: "",
				b: "",
				text: text_box(watch),
				keys: keys_box(keys),
				act: st.act,
				branch: st.branch,
			}
			Show(f, _) => op_with(5, "", "", { text: text_box(f), keys: st.keys, act: st.act, branch: st.branch })
			# `n` 1 (`View.remount`): the branch does not read the key; the host compiles it one time.
			Switch(n, k, br) => { code: 6, n: n.to_u32(), a: "", b: "", text: text_box(k), keys: st.keys, act: st.act, branch: branch_box(br, pf, la) }
			Keyed(key, _) => op(st, 7, 0, key, "")
			# A gate: code 9 with `n` 2 + its number in `gates`, then its child.
			Gate(_, _) => op(st, 9, 2 + $gates.len().to_u32_wrap(), "", "")
			# A derive (code 16, `n` 0): its `branch` gives the table, its child is in it.
			Derive(g) => { code: 16, n: 0, a: "", b: "", text: st.text, keys: st.keys, act: st.act, branch: derive_box(g, pf, la) }
			# An await (code 17): its key hole, the start of its task (`act`, called with the
			# pending part's block and the key in `ev`), its pending part after it.
			Await(k, _, t) => { code: 17, n: 0, a: "", b: "", text: text_box(k), keys: st.keys, act: await_box(t, pf), branch: st.branch }
			# A subscription is not a DOM node.
			Sub(kind, arg, a) =>
				match a {
					# `n`: the handler's mode, as a handler's code has it (E2).
					On(_, mode, h) => { code: 8, n: mode.to_u32(), a: kind, b: arg, text: st.text, keys: st.keys, act: act_box(h, pf.ctx), branch: st.branch }
					_ => op(st, 0, 0, "", "")
				}
		}
		$acc = $acc.append(o)
		match node {
			El(_, attrs, cs) => {
				$acc = attrs.fold($acc, |a, at| la(at, pf, st, a))
				$todo = cs.fold_rev($todo, |c, t| t.append(c))
			}
			Gate(g, c) => {
				$gates = $gates.append(diff_box(g))
				$todo = $todo.append(c)
			}
			Each(_, c) | EachBy(_, _, _, c) | Show(_, c) | Keyed(_, c) | Await(_, c, _) => {
				$todo = $todo.append(c)
			}
			_ => {}
		}
	}
	{ ops: $acc, gates: $gates }
}

# A `RemoveIf`, `OnList` or `Select` outside an `each` (or `each_sel`) does
# nothing. Inside, `each` made it an `On`. Outside, `lower_checked` makes it op
# 15, which the DVUI host reports when it compiles the template (at startup,
# or when a switch branch first shows).
lower_attr : Attr(s), Pf(s), Stubs(s), List(Template.Op(s)) -> List(Template.Op(s))
lower_attr = |at, pf, st, a|
	match at {
		Static(n, v) => a.append(op(st, 10, 0, n, v))
		# Codes 11 to 14: the hole kind is the code.
		Hole(k, n, f) => a.append(op_with(k, n, "", { text: text_box(f), keys: st.keys, act: st.act, branch: st.branch }))
		# Codes 20 to 27: the handler mode (bits 1, 2, 4) is the code minus 20. Mode bit 8,
		# drop self (a `remove_if` in a stored list), is `n` 1 (docs/BOINK_WRITES.md 3.3); `n` is the
		# mode over 8 (`Attr.On`).
		On(e, m, h) => a.append({ ..op_with(20 + m.bitwise_and(7).to_u8_wrap(), e, "", { text: st.text, keys: st.keys, act: act_box(h, pf.ctx), branch: st.branch }), n: m.div_trunc_by(8).to_u32() })
		_ => a
	}

# `lower_attr`, and an item action outside its list is op 15 (`a` the event,
# `b` the function) for the DVUI host's startup check.
lower_attr_checked : Attr(s), Pf(s), Stubs(s), List(Template.Op(s)) -> List(Template.Op(s))
lower_attr_checked = |at, pf, st, a|
	match at {
		RemoveIf(e, _) => a.append(op(st, 15, 0, e, "remove_if"))
		OnList(e, _) => a.append(op(st, 15, 0, e, "on_list"))
		Select(e) => a.append(op(st, 15, 0, e, "on_select"))
		_ => lower_attr(at, pf, st, a)
	}

# Boxed functions for the host. Roc only makes them; the host calls them.

text_box : Out.Text(s) -> Box((Template.Call(s) -> Str))
text_box = |f| Box.box(|c| f(Box.unbox(c.model), c.env, 0))

keys_box : Out.Keys(s) -> Box((Template.Call(s) -> List(Str)))
keys_box = |f| Box.box(|c| f(Box.unbox(c.model), c.env, 0))

# A switch branch is lowered when the host asks for its key (in `ev`).
branch_box : (Str -> View(s)), Pf(s), LowerAttr(s) -> Box((Template.Call(s) -> Template(s)))
branch_box = |br, pf, la| part_box(|c| Ok([br(c.ev)]), pf, la)

# The table of a derive: [] when its value did not change, else op 16 (the next derive,
# which holds the new value) and the child lowered with the new value.
derive_box : (s, List(U64), U64 -> Try((View(s), View(s)), [Same])), Pf(s), LowerAttr(s) -> Box((Template.Call(s) -> Template(s)))
derive_box = |g, pf, la|
	part_box(
		|c|
			match g(Box.unbox(c.model), c.env, 0) {
				# A stack: `Derive(next)` gives op 0, then the child.
				Ok((child, Derive(next))) => Ok([child, Derive(next)])
				_ => Err(Same)
			},
		pf,
		la,
	)

# One boxed function body that lowers a part at run time, for a switch branch and a
# derive: `f` gives the roots to lower (a stack), or `Err` for no ops. One body, so
# one copy of `lower_node` in it (a second body cost about 5 KB in an app with switches).
# The derive's op 16 comes from its `Derive` root, not from a list concat (a concat of
# ops cost 5 to 7 KB).
part_box : (Template.Call(s) -> Try(List(View(s)), [Same])), Pf(s), LowerAttr(s) -> Box((Template.Call(s) -> Template(s)))
part_box = |f, pf, la|
	Box.box(
		|c|
			match f(c) {
				Ok(roots) => lower_node(roots, pf, stubs({}), la)
				Err(_) => { ops: [], gates: [] }
			},
	)

# A handler gives the new model. The model is not kept for a fallback, so it
# stays unique (6.7). Only a handler with a Ctx makes the Ctx of its block.
act_box : Act(s), (Template.Block -> Ctx(s)) -> Box((Template.Call(s) => Box(s)))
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

# The start of an await's task, for the host: it calls it with the model and env of
# the await's block, the pending part's block (the task's owner) and the key in `ev`;
# the start gets the model, env and depth 0, as `act_box` gives a handler. The task
# code is in `t` (made by `View.await`), so an app with no await builds this box but
# links no task code.
await_box : (s, List(U64), U64, Str, Ctx(s), (View(s) => {}) => {}), Pf(s) -> Box((Template.Call(s) => Box(s)))
await_box = |t, pf|
	Box.box(
		|c| {
			# The settle gets the pending part's block and the part (`table_settle` lowers it).
			# It captures the block only: a closure that reads `c.block` captures all of `c`,
			# with the model box, and the pending task would hold the model (TC1).
			block = c.block
			t(Box.unbox(c.model), c.env, 0, c.ev, (pf.ctx)(block), |part| (pf.settle!)(block, part))
			c.model
		},
	)

diff_box : Out.Diff(s) -> Box((Template.Pair(s) -> List(Bool)))
diff_box = |g| Box.box(|p| g(Box.unbox(p.old), Box.unbox(p.new), p.env, 0, p.map))

no_act : {} -> Box((Template.Call(s) => Box(s)))
no_act = |{}| Box.box(|c| c.model)

no_text : {} -> Box((Template.Call(s) -> Str))
no_text = |{}| Box.box(|_| "")

no_keys : {} -> Box((Template.Call(s) -> List(Str)))
no_keys = |{}| Box.box(|_| [])

no_branch : {} -> Box((Template.Call(s) -> Template(s)))
no_branch = |{}| Box.box(|_| { ops: [], gates: [] })

# ---- tests ----

# The tests build views with the core constructors (`View`, `Lift`, `Attr`
# tags), not the `Html` package: the platform does not depend on layer 3.

codes : View(s) -> List((U8, U32, Str, Str))
codes = |view| Template.ops_of(Template.lower(view, |_| Ctx.none({}))).map(|o| (o.code, o.n, o.a, o.b))

# Pre-order: the element, its attributes, then its children.
expect {
	view : View(Str)
	view = View.el("p", [Static("class", "a"), Hole(11, "title", View.str_fn(|m| m))], [View.text("x"), View.text_of(|m| m)])
	codes(view) == [(1, 2, "p", ""), (10, 0, "class", "a"), (11, 0, "title", ""), (2, 0, "x", ""), (3, 0, "", "")]
}

# Each, show and a scope have one child after them. A switch has none.
expect {
	view : View({ xs : List(Str), on : Bool, n : U64 })
	view = View.el(
		"div",
		[],
		[
			Lift.each(Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) }), |x| x, View.text_of(|x| x)),
			View.show(|m| m.on, View.text("s")),
			Keyed("k", Lift.focus(Lens.new(|m| m.n, |m, f| { ..m, n: f(m.n) }), View.text("n"))),
			View.switch(|m| if (m.on) "a" else "b", |key| View.text(key)),
		],
	)
	codes(view).map(|(c, _, _, _)| c) == [1, 7, 4, 3, 5, 2, 7, 2, 6]
}

# Handlers and subscriptions. A `RemoveIf` outside an `each` gives no op (op 15 with
# `lower_checked`, which the DVUI, Blitz and macOS hosts report); inside, a handler with `n` 1 (drop self:
# `each` is a stored list, docs/BOINK_WRITES.md 3.3). `OnList` gives code 21. The
# each has its stored mark before it: op 7, the label mark and `=` (W5).
expect {
	lens = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	remove = RemoveIf("click", |_, _, _, _| Bool.True)
	every = Sub("every", "10", On("every", 0, Pure(|m, _, _, _| { ..m, n: m.n + 1 })))
	item = View.el("b", [RemoveIf("click", |_, _, _, _| Bool.True), OnList("input", |_, _, xs| xs)], [])
	view = View.el(
		"p",
		[remove, On("keydown", 0, Pure(|m, _, _, _| m))],
		[every, Lift.each(lens, |x| x, item)],
	)
	checked = Template.ops_of(Template.lower_checked(view, |_| Ctx.none({}))).map(|o| (o.code, o.n, o.a, o.b))
	codes(view) == [(1, 2, "p", ""), (20, 0, "keydown", ""), (8, 0, "every", "10"), (7, 0, "\u(1)=", ""), (4, 0, "", ""), (1, 0, "b", ""), (20, 1, "click", ""), (21, 0, "input", "")]
		and checked == [(1, 2, "p", ""), (15, 0, "click", "remove_if"), (20, 0, "keydown", ""), (8, 0, "every", "10"), (7, 0, "\u(1)=", ""), (4, 0, "", ""), (1, 0, "b", ""), (20, 1, "click", ""), (21, 0, "input", "")]
}

# A subscription's op has its handler's mode in `n` (E2), as a handler's code has it.
expect {
	view : View({ n : U64 })
	view = View.el("p", [], [Sub("every", "10", On("every", 2, Pure(|m, _, _, _| { ..m, n: m.n + 1 })))])
	Template.ops_of(Template.lower(view, |_| Ctx.none({}))).map(|o| (o.code, o.n, o.a)) == [(1, 1, "p"), (8, 2, "every")]
}

# A switch branch is lowered when the host asks for its key.
expect {
	view : View(Str)
	view = View.switch(|m| m, |key| View.el("i", [], [View.text(key)]))
	t = Template.lower(view, |_| Ctx.none({}))
	b = match Template.ops_of(t).first() {
		Ok(o) => Template.ops_of((Box.unbox(o.branch))(call_ev("x"))).map(|x| x.a)
		Err(_) => []
	}
	b == ["i", "x"]
}

# `View.remount` is a switch with `n` 1 whose branch gives the same part for every key.
expect {
	view : View(Str)
	view = View.remount(|m| m, View.el("i", [], [View.text_of(|m| m)]))
	t = Template.lower(view, |_| Ctx.none({}))
	match Template.ops_of(t).first() {
		Ok(o) => o.code == 6 and o.n == 1 and Template.ops_of((Box.unbox(o.branch))(call_ev("a"))).map(|x| x.code) == Template.ops_of((Box.unbox(o.branch))(call_ev("b"))).map(|x| x.code)
		Err(_) => Bool.False
	}
}

# each_sel gives code 9 with its item after it. In the item, `Select` gives code 23.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	sel = Lens.new(|m| m.sel, |m, f| { ..m, sel: f(m.sel) })
	row : View(Lift.Sel(Str))
	row = View.el("b", [Select("click")], [])
	view = View.el("p", [On("input", 0, Pure(|m, _, _, v| sel.modify(m, |_| v)))], [Lift.each_sel(rows, |r| r, sel, row)])
	codes(view) == [(1, 1, "p", ""), (20, 0, "input", ""), (7, 0, "\u(1)=", ""), (9, 0, "", ""), (1, 0, "b", ""), (23, 0, "click", "")]
}

# A shape handler (mode 4) gives code 24, also in an item.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	view : View({ rows : List(Str) })
	view = View.el("p", [On("click", 4, Pure(|m, _, _, _| m))], [Lift.each(rows, |r| r, View.el("b", [On("keydown", 4, Pure(|r, _, _, _| r))], []))])
	codes(view) == [(1, 1, "p", ""), (24, 0, "click", ""), (7, 0, "\u(1)=", ""), (4, 0, "", ""), (1, 0, "b", ""), (24, 0, "keydown", "")]
}

# A gate is code 9 with `n` 2 + its number, followed by its child: an `each_eq` gives the
# gate, then the stored mark, then the each. Its box in `gates` compares the part before and after a write.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	n = Lens.new(|m| m.n, |m, f| { ..m, n: f(m.n) })
	view : View({ rows : List(Str), n : U64 })
	view = View.el("p", [], [Lift.each_eq(rows, |r| r, View.text_of(|r| r)), Lift.focus_eq(n, View.text_of(|x| x.to_str()))])
	gates = Template.gates_of(Template.lower(view, |_| Ctx.none({})))
	diff = |i, old, new, map|
		match gates.get(i) {
			Ok(g) => (Box.unbox(g))({ old: Box.box(old), new: Box.box(new), env: [], map })
			Err(_) => [Bool.False]
		}
	m0 = { rows: ["a", "b"], n: 1 }
	codes(view) == [(1, 2, "p", ""), (9, 2, "", ""), (7, 0, "\u(1)=", ""), (4, 0, "", ""), (3, 0, "", ""), (9, 3, "", ""), (3, 0, "", "")]
		and gates.len() == 2
		and diff(0, m0, { ..m0, n: 2 }, []) == []
		and diff(0, m0, { ..m0, rows: ["b", "c"] }, [1, U64.highest]) == [Bool.False, Bool.True]
		and diff(1, m0, { ..m0, n: 2 }, []) == [Bool.True]
		and diff(1, m0, { ..m0, rows: [] }, []) == []
}

# The hint `keeps_items` sets mode bit 4. On a non-handler it does nothing.
expect {
	on : Str -> Attr({ rows : List(Str) })
	on = |e| On(e, 0, Pure(|m, _, _, _| m))
	id : Attr({ rows : List(Str) })
	id = Static("id", "x")
	view = View.el("p", [on("click"), on("keydown").keeps_items(), id.keeps_items()], [])
	codes(view) == [(1, 0, "p", ""), (20, 0, "click", ""), (24, 0, "keydown", ""), (10, 0, "id", "x")]
}

# A task node is a subscription of kind "task"; an `effect` is a switch of kind 2 over one.
expect {
	view : View({ q : Str })
	view = View.el("p", [], [View.task("sock", |_| Ok({})), View.effect(|m| m.q, |_, _| Ok({})), View.text("x")])
	codes(view) == [(1, 3, "p", ""), (8, 0, "task", "sock "), (6, 2, "", ""), (2, 0, "x", "")]
}

# A label scope (W2) is a `Keyed` whose key is byte 1 then the labels: op 7, `n` 0. A
# handler's write labels follow its event after a space (`Attr.writes`); its mode stays.
expect {
	on : Str -> Attr({ n : U64 })
	on = |e| On(e, 0, Pure(|m, _, _, _| m))
	id : Attr({ n : U64 })
	id = Static("id", "x")
	view = Lift.scope("todos filter", View.el("p", [on("click").writes("n"), on("input").keeps_items().writes("a [].b"), id.writes("n")], []))
	codes(view) == [(7, 0, "\u(1)todos filter", ""), (1, 0, "p", ""), (20, 0, "click n", ""), (24, 0, "input a [].b", ""), (10, 0, "id", "x")]
}

# The call a host makes for a switch branch: the key in `ev`.
call_ev : Str -> Template.Call(Str)
call_ev = |key| { model: Box.box(""), env: [], ev: key, block: 0 }

# A derive of the byte count of the model, as `View.computed` makes it.
test_derive : Try(U64, [None]) -> View(Str)
test_derive = |old|
	Derive(
		|m, _, _| {
			v = m.count_utf8_bytes()
			if (old == Ok(v)) Err(Same) else Ok((View.text(v.to_str()), test_derive(Ok(v))))
		},
	)

# A derive is op 16 with `n` 0. Its table: the next derive (op 16), then the child as of
# the model; `[]` from the next derive while the value is the same.
expect {
	view : View(Str)
	view = View.el("p", [], [test_derive(Err(None))])
	call = |m| { model: Box.box(m), env: [], ev: "", block: 0 }
	table = |o, m| Template.ops_of((Box.unbox(o.branch))(call(m)))
	match Template.ops_of(Template.lower(view, |_| Ctx.none({}))) {
		[_, d] => {
			t1 = table(d, "ab")
			nexts = t1.take_first(1)
			same = match nexts {
				[nx] => table(nx, "cd").len() == 0 and table(nx, "abc").len() == 2
				_ => Bool.False
			}
			d.code == 16 and d.n == 0 and t1.map(|x| (x.code, x.a)) == [(16, ""), (2, "2")] and same
		}
		_ => Bool.False
	}
}

# A lazy each is op 18, then the carrier of its part (op 1, `a` its options, `n` 2 with a range
# handler: a subscription of kind "range", then the item). The stored mark of `each_lazy` comes first.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	view : View({ rows : List(Str), n : U64 })
	view = View.el("p", [], [Lift.each_lazy(rows, |r| r, Lazy.{ initial: 7, on_range: |_, m| { ..m, n: 1 } }, View.text_of(|r| r)), Lift.each_lazy(rows, |r| r, Lazy.{}, View.text("x"))])
	codes(view) == [(1, 2, "p", ""), (7, 0, "\u(1)=", ""), (18, 0, "", ""), (1, 2, "7 4 2 0", ""), (8, 0, "range", ""), (3, 0, "", ""), (7, 0, "\u(1)=", ""), (18, 0, "", ""), (1, 1, "50 4 2 0", ""), (2, 0, "x", "")]
}

# `View.value`: the derive calls `build` only for a new key; a handler of the value is gone and
# a hole reads `{}`. The static meaning is the child of the first key.
expect {
	built : Str, List(U64), U64 -> View({})
	built = |_, _, _| View.el("p", [Attr.On("click", 0, Pure(|_, _, _, _| {})), Attr.Static("id", "a")], [View.text_of(|_| "x")])
	node : View(Str)
	node = View.value(|m, _, _| m, built)
	call = |m| { model: Box.box(m), env: [], ev: "", block: 0 }
	table = |o, m| Template.ops_of((Box.unbox(o.branch))(call(m)))
	match Template.ops_of(Template.lower(View.el("div", [], [node]), |_| Ctx.none({}))) {
		[_, d] => {
			t1 = table(d, "k1")
			same = match t1.take_first(1) {
				[nx] => table(nx, "k1").len() == 0 and table(nx, "k2").len() == 5
				_ => Bool.False
			}
			vb = Template.ops_of((Box.unbox(Template.value_branch(node, |_| Ctx.none({}))))(call("k1")))
			d.code == 16 and d.n == 0 and same and t1.map(|x| x.code) == [16, 1, 10, 10, 3] and vb.map(|x| x.code) == [16, 1, 10, 10, 3]
		}
		_ => Bool.False
	}
}
