# K0b probe O5: a derive is a table of closures over its value.
# The derive op's callable (the `branch` field, with the type `Call(s) -> Template(s)`)
# computes the value, compares it with the value it captured, and gives an empty table
# (no change) or a new table: op 0 is the next derive (it captures the new value), ops 1..
# are the readers (they capture the new value). Every type the host sees names only `s`.
# A small copy of Template, View, Lift and a host loop, to check the types and the run.

Call(s) : { model : Box(s), env : List(U64), ev : Str, block : U32 }
Op(s) : { code : U8, n : U32, text : Box((Call(s) -> Str)), branch : Box((Call(s) -> Tmpl(s))) }
Tmpl(s) := [Tmpl(List(Op(s)))]

ops_of : Tmpl(s) -> List(Op(s))
ops_of = |t| match t {
	Tmpl(xs) => xs
}

stub_text : {} -> Box((Call(s) -> Str))
stub_text = |{}| Box.box(|_| "")

stub_branch : {} -> Box((Call(s) -> Tmpl(s)))
stub_branch = |{}| Box.box(|_| Tmpl([]))

# ---- Template mode: what boink emits for `{@derived left : U64 = ...}` ----
# Readers of `left` are spec holes marked (derive 0, reader j). Their closures come from the table.
Model : { todos : List(Bool), filter : Str }

left_readers : U64, U64, Model -> Str
left_readers = |j, left, m| match j {
	1 => left.to_str()
	2 => if left == 1 " item left (${m.filter})" else " items left (${m.filter})"
	_ => ""
}

reader : U64, U64 -> Op(Model)
reader = |j, v| { code: 3, n: 0, text: Box.box(|c| left_readers(j, v, Box.unbox(c.model))), branch: stub_branch({}) }

derive_left : Try(U64, [None]) -> Box((Call(Model) -> Tmpl(Model)))
derive_left = |old| Box.box(|c| {
	m = Box.unbox(c.model)
	v = m.todos.keep_if(|t| !t).len()
	if old == Ok(v) {
		Tmpl([])
	} else {
		Tmpl([{ code: 16, n: 1, text: stub_text({}), branch: derive_left(Ok(v)) }, reader(1, v), reader(2, v)])
	}
})

# A second derive of another type, in the same op list.
derive_words : Try(List(Str), [None]) -> Box((Call(Model) -> Tmpl(Model)))
derive_words = |old| Box.box(|c| {
	m = Box.unbox(c.model)
	v = [m.filter, "x"]
	if old == Ok(v) {
		Tmpl([])
	} else {
		w = v
		Tmpl([{ code: 16, n: 1, text: stub_text({}), branch: derive_words(Ok(v)) }, { code: 3, n: 0, text: Box.box(|_| Str.join_with(w, ",")), branch: stub_branch({}) }])
	}
})

root : List(Op(Model))
root = [
	{ code: 16, n: 1, text: stub_text({}), branch: derive_left(Err(None)) },
	{ code: 16, n: 1, text: stub_text({}), branch: derive_words(Err(None)) },
]

# ---- L3 mode: `computed(f, |v| child)`; the child is lowered with the value ----
View(s) := [Text(Str), TextOf((s -> Str)), El(Str, List(View(s))), Derive(Step(s))]
Step(s) := [Step((s -> Try((View(s), Step(s)), [Same])))]

computed : (s -> k), (k -> View(s)) -> View(s) where [k.is_eq : k, k -> Bool]
computed = |f, child| Derive(step_of(f, child, Err(None)))

step_of : (s -> k), (k -> View(s)), Try(k, [None]) -> Step(s) where [k.is_eq : k, k -> Bool]
step_of = |f, child, old| Step(|m| {
	v = f(m)
	if old == Ok(v) Err(Same) else Ok((child(v), step_of(f, child, Ok(v))))
})

run_step : Step(s), s -> Try((View(s), Step(s)), [Same])
run_step = |st, m| match st {
	Step(g) => g(m)
}

# The lift of a part through a lens (read only here): the derive variant is lifted as well.
lift : View(a), (s -> a) -> View(s)
lift = |v, rd| match v {
	Text(t) => Text(t)
	TextOf(g) => TextOf(|m| g(rd(m)))
	El(t, cs) => El(t, cs.map(|c| lift(c, rd)))
	Derive(st) => Derive(lift_step(st, rd))
}

lift_step : Step(a), (s -> a) -> Step(s)
lift_step = |st, rd| Step(|m| match run_step(st, rd(m)) {
	Ok((ch, st2)) => Ok((lift(ch, rd), lift_step(st2, rd)))
	Err(Same) => Err(Same)
})

# Static render (render law): the derive runs from nothing.
render : View(s), s -> Str
render = |v, m| match v {
	Text(t) => t
	TextOf(g) => g(m)
	El(t, cs) => "<${t}>${Str.join_with(cs.map(|c| render(c, m)), "")}</${t}>"
	Derive(st) => match run_step(st, m) {
		Ok((ch, _)) => render(ch, m)
		Err(Same) => ""
	}
}

# Lowering of a derive: its callable lowers the child with the value, next derive at op 0.
lower : View(s) -> List(Op(s))
lower = |v| match v {
	Text(_) => [{ code: 2, n: 0, text: stub_text({}), branch: stub_branch({}) }]
	TextOf(g) => [{ code: 3, n: 0, text: Box.box(|c| g(Box.unbox(c.model))), branch: stub_branch({}) }]
	El(_, cs) => [{ code: 1, n: cs.len().to_u32_wrap(), text: stub_text({}), branch: stub_branch({}) }].concat(cs.join_map(lower))
	Derive(st) => [{ code: 16, n: 0, text: stub_text({}), branch: derive_box(st) }]
}

derive_box : Step(s) -> Box((Call(s) -> Tmpl(s)))
derive_box = |st| Box.box(|c| match run_step(st, Box.unbox(c.model)) {
	Ok((ch, st2)) => Tmpl([{ code: 16, n: 0, text: stub_text({}), branch: derive_box(st2) }].concat(lower(ch)))
	Err(Same) => Tmpl([])
})

Part : { todos : List(Bool), filter : Str }
App : { part : Part, title : Str }

part_view : View(Part)
part_view = El("footer", [computed(|p| p.todos.keep_if(|t| !t).len(), |left| El("span", [Text("left: "), TextOf(|p| "${left.to_str()} of ${p.todos.len().to_str()} (${p.filter})")]))])

app_view : View(App)
app_view = El("main", [TextOf(|a| a.title), lift(part_view, |a| a.part)])

# ---- the host: holds the table of each derive, calls readers from it ----
call : Box((Call(s) -> a)), s -> a
call = |f, m| (Box.unbox(f))({ model: Box.box(m), env: [], ev: "", block: 0 })

# One refresh: call the derive of the table; an empty answer keeps the table.
refresh : List(Op(s)), s -> (Bool, List(Op(s)))
refresh = |table, m| match table.first() {
	Ok(d) => {
		next = ops_of(call(d.branch, m))
		if next.is_empty() (Bool.False, table) else (Bool.True, next)
	}
	Err(_) => (Bool.False, table)
}

texts : List(Op(s)), s -> Str
texts = |table, m| Str.join_with(table.keep_if(|o| o.code == 3).map(|o| call(o.text, m)), "|")

main! = |_args| {
	m0 = { todos: [Bool.True, Bool.False], filter: "all" }
	m1 = { ..m0, filter: "active" }
	m2 = { ..m1, todos: [Bool.False, Bool.False] }
	# Mount: call each root derive from its start op.
	mounted = root.map(|d| ops_of(call(d.branch, m0)))
	r1 = mounted.map(|t| refresh(t, m1))
	r2 = r1.map(|(_, t)| refresh(t, m2))
	line = |rs, m| Str.join_with(rs.map(|(ch, t)| "${Str.inspect(ch)} ${texts(t, m)}"), "; ")
	echo!("template: mount ${Str.join_with(mounted.map(|t| texts(t, m0)), "; ")}\n")
	echo!("template: filter ${line(r1, m1)}\n")
	echo!("template: todos ${line(r2, m2)}\n")
	# L3: the derive under a lens, its lowered table and its static render.
	a0 = { part: m0, title: "T" }
	a2 = { ..a0, part: m2 }
	echo!("l3 render: ${render(app_view, a0)} / ${render(app_view, a2)}\n")
	l3 = lower(app_view)
	tbl0 = match l3.find_first(|o| o.code == 16) {
		Ok(d) => ops_of(call(d.branch, a0))
		Err(_) => []
	}
	(c1, tbl1) = refresh(tbl0, { ..a0, title: "U" })
	(c2, tbl2) = refresh(tbl1, a2)
	echo!("l3 table: ${tbl0.len().to_str()} ops, ${texts(tbl0, a0)}; title write ${Str.inspect(c1)}; todos write ${Str.inspect(c2)} ${texts(tbl2, a2)}\n")
	Ok({})
}
