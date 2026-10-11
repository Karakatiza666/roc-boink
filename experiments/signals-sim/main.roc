# Simulation of lens-scoped reactivity. A `focus` slot is a signal:
# its lens `get` is the read, its `set` is the write.

Node(s) := [
	Text(Str),
	Button(Str, Box((s -> s))),
	El(List(Node(s))),
	# Slot key and a lazy child, called with the CURRENT model. It captures no model.
	Focus(Str, Box((s -> Node(s)))),
]

# liftC: map a child tree to a parent tree through a lens
lift : Node(a), (b -> a), (a, b -> b) -> Node(b)
lift = |node, get, set|
	match node {
		Text(t) => Text(t)
		Button(l, h) => Button(l, Box.box(|b| set((Box.unbox(h))(get(b)), b)))
		El(cs) => El(cs.map(|c| lift(c, get, set)))
		Focus(k, f) => Focus(k, Box.box(|b| lift((Box.unbox(f))(get(b)), get, set)))
	}

focus : Str, (b -> a), (a, b -> b), (a -> Node(a)) -> Node(b)
focus = |key, get, set, child| Focus(key, Box.box(|b| lift(child(get(b)), get, set)))

# Rendered output: text, handlers with their slot path, and how many slot views ran
Out(s) : { text : List(Str), handlers : List((Str, Box((s -> s)))), evals : U64, cache : Dict(Str, Node(s)) }

clean : Str, Str -> Bool
clean = |slot, dirty| !(slot.starts_with(dirty) or dirty.starts_with(slot))

walk : Node(s), s, Str, Str, Dict(Str, Node(s)), Out(s) -> Out(s)
walk = |node, model, path, dirty, old, out|
	match node {
		Text(t) => { ..out, text: out.text.append(t) }
		Button(l, h) => { ..out, text: out.text.append("[${l}]"), handlers: out.handlers.append((path, h)) }
		El(cs) => cs.fold(out, |acc, c| walk(c, model, path, dirty, old, acc))
		Focus(k, f) => {
			p = "${path}/${k}"
			(child, evals) = match old.get(p) {
				Ok(cached) if clean(p, dirty) => (cached, out.evals)
				_ => ((Box.unbox(f))(model), out.evals + 1)
			}
			walk(child, model, p, dirty, old, { ..out, evals, cache: out.cache.insert(p, child) })
		}
	}

render : (s -> Node(s)), s, Str, Dict(Str, Node(s)) -> Out(s)
render = |view, model, dirty, old|
	walk(view(model), model, "", dirty, old, { text: [], handlers: [], evals: 0, cache: Dict.empty() })

# ---- app: Shpadoinkle calculator shape ----
Model : { left : I64, right : I64 }

counter : I64 -> Node(I64)
counter = |n| El([Text(n.to_str()), Button("+", Box.box(|x| x + 1))])

view : Model -> Node(Model)
view = |m|
	El([
		focus("left", |s| s.left, |l, s| { ..s, left: l }, counter),
		focus("right", |s| s.right, |r, s| { ..s, right: r }, counter),
		Text("= ${(m.left + m.right).to_str()}"),
	])

# Fire handler i: apply its continuation, dirty its slot path, re-render.
fire : (Model, Out(Model)), U64 -> (Model, Out(Model))
fire = |(model, out), i| {
	(path, h) = out.handlers.get(i) ?? ("", Box.box(|s| s))
	m2 = (Box.unbox(h))(model)
	(m2, render(view, m2, path, out.cache))
}

main! = |_args| {
	m0 = { left: 0, right: 0 }
	s0 = (m0, render(view, m0, "", Dict.empty()))
	s1 = fire(s0, 0)
	s2 = fire(s1, 1)
	s3 = fire(s2, 1)
	for (label, (_, o)) in [("initial", s0), ("left +", s1), ("right +", s2), ("right +", s3)] {
		echo!("${label}: ${Str.join_with(o.text, " ")}  slot views run: ${o.evals.to_str()}\n")
	}
	Ok({})
}

expect {
	m0 = { left: 0, right: 0 }
	(m1, o1) = fire((m0, render(view, m0, "", Dict.empty())), 0)
	m1.left == 1 and o1.evals == 1
}
