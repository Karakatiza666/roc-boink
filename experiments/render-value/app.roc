app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

# RV0 probe (docs/RENDER_VALUE_DESIGN.md 11): the core part of `{@render e}` written outside
# core, on Boink 0.0.6 core. It checks that (1) a `View({})` converts to `View(s)` with a walk
# that drops the handlers and has no `Lift` instance, (2) a derive that reads the model, the env
# and the depth (as an item hole) holds the value and gives `Same` for an equal one, (3) the
# page render prints the child of a recursive view 32 deep and 5,000 elements, with no region
# marker of its own, and (4) the op list has one op 16 for the value.
import core.App
import core.Attr
import core.Ctx
import core.Template
import core.View
import html.Html

Tree := [Leaf(Str), Node(Str, List(Tree))].{ is_eq : _ }

Model : { doc : Tree, other : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { doc: chain(32), other: 0 }

# A chain `depth` deep.
chain : U64 -> Tree
chain = |depth| if depth == 0 Tree.Leaf("end") else Tree.Node("n${depth.to_str()}", [chain(depth - 1)])

# A wide tree: `n` leaves under one node.
wide : U64 -> Tree
wide = |n| Tree.Node("root", List.repeat(0, n).fold_with_index([], |acc, _, i| acc.append(Tree.Leaf(i.to_str()))))

# The app's plain view: recursive, with a handler that the conversion drops.
tree_view : Tree -> View({})
tree_view = |t|
	match t {
		Leaf(s) => Html.el("li", [Html.on_click(|m| m)], [Html.text(s)])
		Node(s, kids) => Html.el("li", [Html.attr("class", "n")], [Html.text(s), Html.el("ul", [], kids.map(|k| tree_view(k)))])
	}

# PV2: `View({})` to `View(s)`. Text, elements and static attributes stay; a hole reads `{}`;
# a handler, a subscription and a task go. Blocks keep their own env.
stateless : View({}) -> View(s)
stateless = |node| walk(node, |_| {})

# The walk. `w` passes the state type through each level unchanged: with the type
# variable only in its result, the checker calls the recursion polymorphic (RV0 finding).
walk : View({}), (s -> {}) -> View(s)
walk = |node, w|
	match node {
		Text(t) => Text(t)
		TextOf(h) => TextOf(|_, env, d| h({}, env, d))
		El(tag, attrs, cs) => El(tag, attrs.keep_if(is_kept).map(attr_of), cs.map(|c| walk(c, w)))
		Each(k, c) => Each(|_, env, d| k({}, env, d), walk(c, w))
		EachBy(n, k, h, c) => EachBy(n, |_, env, d| k({}, env, d), |_, env, d| h({}, env, d), walk(c, w))
		Show(f, c) => Show(|_, env, d| f({}, env, d), walk(c, w))
		Switch(n, k, br) => Switch(n, |_, env, d| k({}, env, d), |key| walk(br(key), w))
		Keyed(key, c) => Keyed(key, walk(c, w))
		Gate(_, c) => walk(c, w)
		Sub(_, _, _) => Text("")
		Derive(g) => Derive(|_, env, d| match g({}, env, d) {
			Ok((c, nx)) => Ok((walk(c, w), walk(nx, w)))
			Err(Same) => Err(Same)
		})
		Await(_, p, _) => walk(p, w)
	}

is_kept : Attr({}) -> Bool
is_kept = |a|
	match a {
		Static(_, _) | Hole(_, _, _) => Bool.True
		_ => Bool.False
	}

attr_of : Attr({}) -> Attr(s)
attr_of = |a|
	match a {
		Static(n, v) => Static(n, v)
		Hole(k, n, h) => Hole(k, n, |_, env, d| h({}, env, d))
		_ => Static("", "")
	}

# PV3, PV4: the value form. `read` reads the names as a hole does (model, env, depth).
value : (s, List(U64), U64 -> k), (k -> View({})) -> View(s) where [k.is_eq : k, k -> Bool]
value = |read, build| value_of(read, build, Err(None))

value_of : (s, List(U64), U64 -> k), (k -> View({})), Try(k, [None]) -> View(s) where [k.is_eq : k, k -> Bool]
value_of = |read, build, old|
	Derive(
		|m, env, d| {
			v = read(m, env, d)
			match old {
				Ok(o) if o == v => Err(Same)
				_ => Ok((stateless(build(v)), value_of(read, build, Ok(v))))
			}
		},
	)

view : View(Model)
view = Html.el("section", [Html.attr("id", "readme")], [Html.el("ul", [], [doc_value])])

# (3) The page render: the child at its place, no marker of the derive, no handler.
expect {
	out = View.render_page(view, { doc: chain(2), other: 0 })
	out == "<section id=\"readme\"><ul><li class=\"n\">n2<ul><li class=\"n\">n1<ul><li>end</li></ul></li></ul></li></ul></section>"
}

# (3) 32 deep and 5,000 elements.
expect {
	deep = View.render_page(view, { doc: chain(32), other: 0 })
	many = View.render_page(view, { doc: wide(5000), other: 0 })
	deep.count_utf8_bytes() > 32 * 20 and Str.contains(many, "<li>4999</li>")
}

# (2) The derive holds its value: an equal value gives `Same`, another a new child.
doc_value : View(Model)
doc_value = value(|m, _, _| m.doc, tree_view)

expect {
	match doc_value {
		Derive(g) =>
			match g({ doc: chain(3), other: 0 }, [], 0) {
				Ok((_, Derive(next))) => {
					same = match next({ doc: chain(3), other: 7 }, [], 0) {
						Err(Same) => Bool.True
						_ => Bool.False
					}
					changed = match next({ doc: chain(4), other: 7 }, [], 0) {
						Ok(_) => Bool.True
						_ => Bool.False
					}
					same and changed
				}
				_ => Bool.False
			}
		_ => Bool.False
	}
}

# (4) The op list: the value is one op 16 with `n` 0; its child is not in the static list.
expect {
	ops = Template.ops_of(Template.lower(view, |_| crash "no ctx"))
	ops.map(|o| o.code) == [1, 10, 1, 16]
}
