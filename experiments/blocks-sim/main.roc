# Simulation of the block design (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, section 6).
# The view is a template built once. Holes read the model. Lenses are modify-shaped.
# `render` is the static backend. `mount` and `refresh` model the wasm host.

# Index path of the `each` items around a hole, outermost first.
Env : List(U64)

# What a hole returns. One shape for every hole, so the host calls one kind of function.
Out(s) := [Txt(Str), Keys(List(Str)), New(s)]

# Every hole and handler is lifted to the root model at construction.
# The host calls it with the root model, the env, and depth 0.
Fn(s) : Box((s, Env, U64 -> Out(s)))

# Declared before Html: a nominal type that refers to one declared later, with
# a boxed function inside, crashes roc check (roc-lang/roc#12237).
Attr(s) := [ClassOf(Fn(s)), OnClick(Fn(s))]

Html(s) := [
	Text(Str),
	TextOf(Fn(s)),
	El(Str, List(Attr(s)), List(Html(s))),
	Each(Fn(s), Html(s)),
]

call_str : Fn(s), s, Env -> Str
call_str = |f, s, env|
	match (Box.unbox(f))(s, env, 0) {
		Txt(t) => t
		_ => crash "hole did not return text"
	}

call_keys : Fn(s), s, Env -> List(Str)
call_keys = |f, s, env|
	match (Box.unbox(f))(s, env, 0) {
		Keys(ks) => ks
		_ => crash "hole did not return keys"
	}

call_new : Fn(s), s, Env -> s
call_new = |f, s, env|
	match (Box.unbox(f))(s, env, 0) {
		New(m) => m
		_ => s
	}

# A lens with a modify function, so a write keeps the model unique.
Lens(s, a) : { get : s -> a, over : s, (a -> a) -> s }

# How a child scope reads and writes its part of the parent. `step` is 1 for `each`.
Zoom(s, a) : { get : s, Env, U64 -> a, over : s, Env, U64, (a -> a) -> s, step : U64 }

lift_read : Fn(a), Zoom(s, a) -> Fn(s)
lift_read = |f, z|
	Box.box(
		|s, env, d|
			match (Box.unbox(f))((z.get)(s, env, d), env, d + z.step) {
				Txt(t) => Txt(t)
				Keys(ks) => Keys(ks)
				New(_) => crash "read hole returned a model"
			},
	)

lift_act : Fn(a), Zoom(s, a) -> Fn(s)
lift_act = |k, z|
	Box.box(
		|s, env, d|
			New(
				(z.over)(
					s,
					env,
					d,
					|a|
						match (Box.unbox(k))(a, env, d + z.step) {
							New(a2) => a2
							_ => a
						},
				),
			),
	)

lift_attr : Attr(a), Zoom(s, a) -> Attr(s)
lift_attr = |attr, z|
	match attr {
		ClassOf(h) => ClassOf(lift_read(h, z))
		OnClick(k) => OnClick(lift_act(k, z))
	}

# liftC: paid once, when the template is built, not on every update.
lift : Html(a), Zoom(s, a) -> Html(s)
lift = |node, z|
	match node {
		Text(t) => Text(t)
		TextOf(h) => TextOf(lift_read(h, z))
		El(tag, attrs, cs) => El(tag, attrs.map(|a| lift_attr(a, z)), cs.map(|c| lift(c, z)))
		Each(keys, item) => Each(lift_read(keys, z), lift(item, z))
	}

# ---- combinators ----

text : Str -> Html(s)
text = |t| Text(t)

text_of : (s -> Str) -> Html(s)
text_of = |f| TextOf(Box.box(|s, _, _| Txt(f(s))))

el : Str, List(Attr(s)), List(Html(s)) -> Html(s)
el = |tag, attrs, cs| El(tag, attrs, cs)

class_of : (s -> Str) -> Attr(s)
class_of = |f| ClassOf(Box.box(|s, _, _| Txt(f(s))))

on_click : (s -> s) -> Attr(s)
on_click = |k| OnClick(Box.box(|s, _, _| New(k(s))))

focus : Lens(s, a), Html(a) -> Html(s)
focus = |lens, child| lift(child, { get: |s, _, _| (lens.get)(s), over: |s, _, _, f| (lens.over)(s, f), step: 0 })

item_at : List(a), U64 -> a
item_at = |xs, i|
	match xs.get(i) {
		Ok(x) => x
		Err(_) => crash "stale each index"
	}

each : Lens(s, List(a)), (a -> Str), Html(a) -> Html(s)
each = |lens, key, item| {
	z = {
		get: |s, env, d| item_at((lens.get)(s), item_at(env, d)),
		over: |s, env, d, f| (lens.over)(s, |xs| xs.update(item_at(env, d), f) ?? xs),
		step: 1,
	}
	Each(Box.box(|s, _, _| Keys((lens.get)(s).map(key))), lift(item, z))
}

# ---- static backend: the reference semantics ----

attrs_str : List(Attr(s)), s, Env -> Str
attrs_str = |attrs, model, env|
	attrs.fold(
		"",
		|acc, a|
			match a {
				ClassOf(h) => "${acc} class=\"${call_str(h, model, env)}\""
				OnClick(_) => acc
			},
	)

render_at : Html(s), s, Env -> Str
render_at = |node, model, env|
	match node {
		Text(t) => t
		TextOf(h) => call_str(h, model, env)
		El(tag, attrs, cs) => "<${tag}${attrs_str(attrs, model, env)}>${cs.fold("", |acc, c| Str.concat(acc, render_at(c, model, env)))}</${tag}>"
		Each(keys, item) => {
			call_keys(keys, model, env).fold({ out: "", i: 0 }, |st, _| { out: Str.concat(st.out, render_at(item, model, env.append(st.i))), i: st.i + 1 }).out
		}
	}

render : Html(s), s -> Str
render = |view, model| render_at(view, model, [])

# ---- live backend: what the host keeps per mounted node ----

# Holes keep their last value. `each` keeps one live subtree per key.
LAttr(s) := [LClass(Fn(s), Str), LClick(Fn(s))]

Live(s) := [
	LText(Str),
	LHole(Fn(s), Str),
	LEl(Str, List(LAttr(s)), List(Live(s))),
	LEach(Fn(s), Html(s), List((Str, Live(s)))),
]

# Counters: holes evaluated, DOM writes made.
Stats : { evals : U64, writes : U64 }

mount_attr : Attr(s), s, Env, Stats -> (LAttr(s), Stats)
mount_attr = |a, model, env, st|
	match a {
		ClassOf(h) => (LClass(h, call_str(h, model, env)), { ..st, evals: st.evals + 1, writes: st.writes + 1 })
		OnClick(k) => (LClick(k), st)
	}

mount : Html(s), s, Env, Stats -> (Live(s), Stats)
mount = |node, model, env, st|
	match node {
		Text(t) => (LText(t), { ..st, writes: st.writes + 1 })
		TextOf(h) => (LHole(h, call_str(h, model, env)), { ..st, evals: st.evals + 1, writes: st.writes + 1 })
		El(tag, attrs, cs) => {
			(las, st1) = attrs.fold(
				([], st),
				|(acc, s1), a| {
					(la, s2) = mount_attr(a, model, env, s1)
					(acc.append(la), s2)
				},
			)
			(lcs, st2) = cs.fold(
				([], st1),
				|(acc, s1), c| {
					(lc, s2) = mount(c, model, env, s1)
					(acc.append(lc), s2)
				},
			)
			(LEl(tag, las, lcs), { ..st2, writes: st2.writes + 1 })
		}
		Each(keys, item) => {
			ks = call_keys(keys, model, env)
			(items, st1) = ks.fold(
				([], { ..st, evals: st.evals + 1 }),
				|(acc, s1), k| {
					(li, s2) = mount(item, model, env.append(acc.len()), s1)
					(acc.append((k, li)), s2)
				},
			)
			(LEach(keys, item, items), st1)
		}
	}

refresh_attr : LAttr(s), s, Env, Stats -> (LAttr(s), Stats)
refresh_attr = |a, model, env, st|
	match a {
		LClass(h, old) => {
			v = call_str(h, model, env)
			(LClass(h, v), { evals: st.evals + 1, writes: if v == old st.writes else st.writes + 1 })
		}
		LClick(k) => (LClick(k), st)
	}

# `dirty` is the env of the handler that wrote. A sibling item of that handler
# cannot have changed: it reads only its own item, and the write went to another.
refresh : Live(s), s, Env, Env, Stats -> (Live(s), Stats)
refresh = |live, model, env, dirty, st|
	match live {
		LText(t) => (LText(t), st)
		LHole(h, old) => {
			v = call_str(h, model, env)
			(LHole(h, v), { evals: st.evals + 1, writes: if v == old st.writes else st.writes + 1 })
		}
		LEl(tag, las, lcs) => {
			(las2, st1) = las.fold(
				([], st),
				|(acc, s1), a| {
					(la, s2) = refresh_attr(a, model, env, s1)
					(acc.append(la), s2)
				},
			)
			(lcs2, st2) = lcs.fold(
				([], st1),
				|(acc, s1), c| {
					(lc, s2) = refresh(c, model, env, dirty, s1)
					(acc.append(lc), s2)
				},
			)
			(LEl(tag, las2, lcs2), st2)
		}
		LEach(keys, item, old_items) => {
			ks = call_keys(keys, model, env)
			depth = env.len()
			# The one item that holds the write, when the write is inside this each.
			hot = if dirty.len() > depth and dirty.take_first(depth) == env Ok(item_at(dirty, depth)) else Err(NoItem)
			(items, st1) = ks.fold(
				([], { ..st, evals: st.evals + 1 }),
				|(acc, s1), k| {
					i = acc.len()
					ienv = env.append(i)
					match old_items.find_first(|(ok, _)| ok == k) {
						Ok((_, li)) if hot == Ok(i) or hot == Err(NoItem) => {
							(li2, s2) = refresh(li, model, ienv, dirty, s1)
							(acc.append((k, li2)), s2)
						}
						Ok((_, li)) => (acc.append((k, li)), s1)
						Err(_) => {
							(li, s2) = mount(item, model, ienv, s1)
							(acc.append((k, li)), s2)
						}
					}
				},
			)
			(LEach(keys, item, items), st1)
		}
	}

attrs_live_str : List(LAttr(s)) -> Str
attrs_live_str = |las|
	las.fold(
		"",
		|acc, a|
			match a {
				LClass(_, v) => "${acc} class=\"${v}\""
				LClick(_) => acc
			},
	)

# What the DOM shows: the live tree printed.
show : Live(s) -> Str
show = |live|
	match live {
		LText(t) => t
		LHole(_, v) => v
		LEl(tag, las, lcs) => "<${tag}${attrs_live_str(las)}>${lcs.fold("", |acc, c| Str.concat(acc, show(c)))}</${tag}>"
		LEach(_, _, items) => items.fold("", |acc, (_, li)| Str.concat(acc, show(li)))
	}

# Handlers in document order, with the env each one is mounted at.
handlers : Live(s), Env -> List((Env, Fn(s)))
handlers = |live, env|
	match live {
		LText(_) | LHole(_, _) => []
		LEl(_, las, lcs) => {
			own = las.keep_oks(
				|a|
					match a {
						LClick(k) => Ok((env, k))
						LClass(_, _) => Err(NotClick)
					},
			)
			lcs.fold(own, |acc, c| acc.concat(handlers(c, env)))
		}
		LEach(_, _, items) => items.fold({ acc: [], i: 0 }, |st, (_, li)| { acc: st.acc.concat(handlers(li, env.append(st.i))), i: st.i + 1 }).acc
	}

# ---- app: todo list with a root counter ----

Todo : { id : Str, title : Str, done : Bool }

Model : { todos : List(Todo), clicks : I64 }

todos_lens : Lens(Model, List(Todo))
todos_lens = { get: |m| m.todos, over: |m, f| { ..m, todos: f(m.todos) } }

todo_item : Html(Todo)
todo_item =
	el(
		"li",
		[class_of(|t| if t.done "done" else "open"), on_click(|t| { ..t, done: !t.done })],
		[text_of(|t| t.title)],
	)

view : Html(Model)
view =
	el(
		"div",
		[on_click(|m| { ..m, clicks: m.clicks + 1, todos: m.todos.append({ id: "n${m.clicks.to_str()}", title: "new", done: Bool.False }) })],
		[
			el("ul", [], [each(todos_lens, |t| t.id, todo_item)]),
			text_of(|m| "${m.todos.keep_if(|t| !t.done).len().to_str()} left"),
		],
	)

State : { model : Model, live : Live(Model), stats : Stats }

start : Model -> State
start = |model| {
	(live, stats) = mount(view, model, [], { evals: 0, writes: 0 })
	{ model, live, stats }
}

# Fire handler `i`: apply it to the model, then refresh only what it can reach.
fire : State, U64 -> State
fire = |state, i| {
	(env, k) = item_at(handlers(state.live, []), i)
	model = call_new(k, state.model, env)
	(live, stats) = refresh(state.live, model, [], env, { evals: 0, writes: 0 })
	{ model, live, stats }
}

seed : Model
seed = {
	todos: List.repeat({}, 100).fold(
		[],
		|acc, _| {
			i = acc.len().to_str()
			acc.append({ id: "t${i}", title: "todo ${i}", done: Bool.False })
		},
	),
	clicks: 0,
}

report : Str, State -> Str
report = |label, s| {
	ok = if show(s.live) == render(view, s.model) "same" else "DIFFERENT"
	"${label}: evals ${s.stats.evals.to_str()}, writes ${s.stats.writes.to_str()}, live vs render: ${ok}\n"
}

main! = |_args| {
	s0 = start(seed)
	s1 = fire(s0, 6)
	s2 = fire(s1, 0)
	echo!(report("mount", s0))
	echo!(report("toggle item 5", s1))
	echo!(report("root click", s2))
	Ok({})
}

# The render law: the live DOM always equals a fresh static render of the model.
expect {
	s = fire(fire(fire(start(seed), 6), 0), 3)
	show(s.live) == render(view, s.model)
}

# A toggle inside one item evaluates that item's 2 holes, the each keys and the root count.
expect {
	s = fire(start(seed), 6)
	s.stats.evals == 4 and s.stats.writes == 2
}
