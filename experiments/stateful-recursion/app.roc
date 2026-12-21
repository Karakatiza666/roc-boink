app [Model, main] {
	core: "../../packages/core/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

# SR0 probe, the Roc side (docs/STATEFUL_RECURSION_DESIGN.md 17). The code that boink will
# write for a stateful recursive part, written by hand on Boink 0.0.7 core. It checks that
# (1) one body function, generic in the state type, builds a tree of any depth through a lazy
# switch branch, with no Lift instance and no closure chain per level, and type-checks at two
# state types (no polymorphic recursion); (2) the node of a hole and the write of a handler come
# from the env alone (the kid index of each level after the recursion base); (3) the depth cap
# stops the branch; (4) the op list is finite: the body is not in the static list.
import core.App
import core.Ctx
import core.Template
import core.View

Tree := [Node(Str, Bool, List(Tree))]

name_of : Tree -> Str
name_of = |t|
	match t {
		Node(n, _, _) => n
	}

open_of : Tree -> Bool
open_of = |t|
	match t {
		Node(_, o, _) => o
	}

kids_of : Tree -> List(Tree)
kids_of = |t|
	match t {
		Node(_, _, ks) => ks
	}

toggle : Tree -> Tree
toggle = |t|
	match t {
		Node(n, o, ks) => Node(n, !o, ks)
	}

# The place of the recursion root in the model (the bind of a component, the alias of a snippet).
Scope(s) : { get : s, List(U64), U64 -> Tree, over : s, List(U64), U64, (Tree -> Tree) -> s }

# The depth cap of the design (S8), small here so the probe can reach it.
cap : U64
cap = 6

# The kid indexes of the levels: the env entries after the recursion base (no local each here).
path_of : List(U64), U64 -> List(U64)
path_of = |env, base| env.drop_first(base)

# `boink_rec_get`: the node of a path.
node_at : Tree, List(U64) -> Tree
node_at = |t, path| path.fold(t, |n, i| kids_of(n).get(i) ?? crash "probe: stale index")

# `boink_rec_over`: the write of the node of a path, as one walk.
over_at : Tree, List(U64), (Tree -> Tree) -> Tree
over_at = |t, path, f|
	match path.first() {
		Err(_) => f(t)
		Ok(i) =>
			match t {
				Node(n, o, ks) => Node(n, o, ks.map_with_index(|k, j| if j == i over_at(k, path.drop_first(1), f) else k))
			}
	}

# The handler of a node: toggle its `open`, found from the env.
write_at : Scope(s), U64 -> (s, List(U64), U64, Str -> s)
write_at = |sc, base| |m, env, d, _| (sc.over)(m, env, d, |root| over_at(root, path_of(env, base), toggle))

# The body of one level: `<li onclick>{name} {#if open}<ul>{#each kids}{@render node(k)}{/each}</ul>{/if}</li>`.
# One function at every level: the recursive site is a switch whose branch calls it again.
body : Scope(s), U64 -> View(s)
body = |sc, base| {
	node = |m, env, d| node_at((sc.get)(m, env, d), path_of(env, base))
	El(
		"li",
		[On("click", 0, Pure(write_at(sc, base)))],
		[
			TextOf(|m, env, d| name_of(node(m, env, d))),
			Show(
				|m, env, d| if open_of(node(m, env, d)) "1" else "",
				El(
					"ul",
					[],
					[
						Each(
							|m, env, d| kids_of(node(m, env, d)).map_with_index(|_, i| i.to_str()),
							# The site: the key is "" at the cap, so the branch stops there.
							Switch(0, |_, env, _| if env.len() - base >= cap "" else "r", |key| if key == "" Text("") else body(sc, base)),
						),
					],
				),
			),
		],
	)
}

# A full tree: `w` kids per node, `levels` levels, all open.
full : U64, U64, Str -> Tree
full = |w, levels, at| Node(at, Bool.True, if levels <= 1 [] else List.repeat(0, w).map_with_index(|_, i| full(w, levels - 1, "${at}.${i.to_str()}")))

# The first state type.
Model : { tree : Tree, other : U64 }

scope_a : Scope(Model)
scope_a = { get: |m, _, _| m.tree, over: |m, _, _, f| { ..m, tree: f(m.tree) } }

view : View(Model)
view = El("ul", [], [body(scope_a, 0)])

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { tree: full(2, 3, "r"), other: 0 }

# A second state type: the same body, one more instance (one for each root type, none per level).
ModelB : { x : { t : Tree }, n : U64 }

scope_b : Scope(ModelB)
scope_b = { get: |m, _, _| m.x.t, over: |m, _, _, f| { ..m, x: { t: f(m.x.t) } } }

view_b : View(ModelB)
view_b = El("ol", [], [body(scope_b, 0)])

count : Str, Str -> U64
count = |s, pat| Str.split_on(s, pat).len() - 1

# (1) A full tree of 2 kids and 3 levels: 7 nodes, in order.
expect {
	out = View.render(view, { tree: full(2, 3, "r"), other: 0 })
	count(out, "<li>") == 7 and Str.contains(out, "<li>r<ul><li>r.0<ul><li>r.0.0<ul></ul></li><li>r.0.1<ul></ul></li></ul></li>")
}

# (1) The second state type renders the same tree.
expect {
	a = View.render(view, { tree: full(3, 3, "r"), other: 0 })
	b = View.render(view_b, { x: { t: full(3, 3, "r") }, n: 1 })
	a.replace_first("<ul>", "<ol>").replace_last("</ul>", "</ol>") == b and count(a, "<li>") == 13
}

# (2) The handler of the node at env [1, 0] (path r.1.0) toggles that node only.
expect {
	m = { tree: full(2, 3, "r"), other: 0 }
	m2 = write_at(scope_a, 0)(m, [1, 0], 0, "")
	out = View.render(view, m2)
	open_of(node_at(m2.tree, [1, 0])) == Bool.False and open_of(node_at(m2.tree, [1, 1])) and count(out, "<li>") == 7
}

# (2) With a recursion base of 2 (two outer each entries), the same node.
expect {
	m = { tree: full(2, 3, "r"), other: 0 }
	m2 = write_at(scope_a, 2)(m, [5, 9, 1, 0], 0, "")
	open_of(node_at(m2.tree, [1, 0])) == Bool.False
}

# (3) A chain 10 deep stops at the cap: 6 levels.
expect {
	out = View.render(view, { tree: full(1, 10, "c"), other: 0 })
	count(out, "<li>") == cap
}

# (4) The op list is finite: `ul`, the root body's `li`, its handler, its hole, a show; the
# each, its switch and the next levels are in the show's child and in branches.
expect {
	ops = Template.ops_of(Template.lower(view, |_| crash "no ctx"))
	codes = ops.map(|o| o.code)
	codes.len() < 12 and codes.contains(4) and codes.contains(6)
}
