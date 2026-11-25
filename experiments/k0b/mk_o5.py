# K0b: make the O5 variants of the generated template TodoMVC (boink output at HEAD).
# O5: no Model field. A derive is op 16 at the root; its `branch` (type Call(s) -> Template(s),
# the K0b core patch) gives [] when the value did not change, else a table: op 0 the next
# derive (it holds the new value), ops 1.. the readers (they hold the new value).
# A reader hole in the spec has n = (derive + 1) * 256 + reader; the host takes its function
# from the table of that derive. T5: `left` (readers: the two holes of the todo count).
# T5b: T5 and `ndone` (reader: the `{#if}` of "Clear completed").
W = '/home/george/dev/Karakatiza666/roc-shpadoinkle/.tmp/wt-k0b/examples/k0b/v/'
base = open(W + 'T0/TodoMvc.roc').read()

def must(s, old, new, count=1):
    assert s.count(old) == count, (old, s.count(old))
    return s.replace(old, new)

def o5(s, two):
    # The user wrote `{@derived left : U64 = todos.keep_if(|t| !t.done).len()}`: no `left` function.
    s = must(s, 'left : Model -> U64\nleft = |m| m.todos.keep_if(|t| !t.done).len()\n\n', '')
    # The two holes become readers of the table: their arms leave boink_texts.
    s = must(s, '''		# TodoMvc.boink:77:38 text
		8 => {
			model = m
			boink_str(left(model))
		}
		# TodoMvc.boink:77:60 text
		9 => {
			model = m
			boink_str(if left(model) == 1 " item left" else " items left")
		}
''', '')
    if two:
        s = must(s, '''		# TodoMvc.boink:83:9 {#if}
		13 => {
			todos = m.todos
			boink_flag(todos.any(|t| t.done))
		}
''', '')
    derives = '''# ---- derived values (K0b O5): a table of functions over the value ----
boink_dtexts_left : U64, U64, Model, List(U64) -> Str
boink_dtexts_left = |boink_j, left, _m, _env|
	match boink_j {
		# TodoMvc.boink:77:38 text
		1 => boink_str(left)
		# TodoMvc.boink:77:60 text
		2 => boink_str(if left == 1 " item left" else " items left")
		_ => crash "boink: no reader ${boink_j.to_str()} of left in TodoMvc.boink"
	}

# TodoMvc.boink:3 {@derived left : U64}
boink_derive_left : Try(U64, [None]) -> Box((Template.Call(Model) -> Template(Model)))
boink_derive_left = |boink_old|
	Box.box(
		|boink_c| {
			m = Box.unbox(boink_c.model)
			todos = m.todos
			boink_v = todos.keep_if(|t| !t.done).len()
			if boink_old == Ok(boink_v) {
				Template.{ ops: [], gates: [] }
			} else {
				boink_table(boink_derive_left(Ok(boink_v)), [1, 2].map(|boink_j| Box.box(|boink_r| boink_dtexts_left(boink_j, boink_v, Box.unbox(boink_r.model), boink_r.env))))
			}
		},
	)

'''
    if two:
        derives += '''boink_dtexts_ndone : U64, U64, Model, List(U64) -> Str
boink_dtexts_ndone = |boink_j, ndone, _m, _env|
	match boink_j {
		# TodoMvc.boink:83:9 {#if}
		1 => boink_flag(ndone > 0)
		_ => crash "boink: no reader ${boink_j.to_str()} of ndone in TodoMvc.boink"
	}

# TodoMvc.boink:4 {@derived ndone : U64}
boink_derive_ndone : Try(U64, [None]) -> Box((Template.Call(Model) -> Template(Model)))
boink_derive_ndone = |boink_old|
	Box.box(
		|boink_c| {
			m = Box.unbox(boink_c.model)
			todos = m.todos
			boink_v = todos.keep_if(|t| t.done).len()
			if boink_old == Ok(boink_v) {
				Template.{ ops: [], gates: [] }
			} else {
				boink_table(boink_derive_ndone(Ok(boink_v)), [1].map(|boink_j| Box.box(|boink_r| boink_dtexts_ndone(boink_j, boink_v, Box.unbox(boink_r.model), boink_r.env))))
			}
		},
	)

'''
    derives += '''# A changed table: op 0 the next derive, then one reader op for each function.
boink_table : Box((Template.Call(Model) -> Template(Model))), List(Box((Template.Call(Model) -> Str))) -> Template(Model)
boink_table = |boink_next, boink_fs| {
	boink_st = boink_stubs({})
	boink_d = { code: 16, n: 1, a: "", b: "", text: boink_st.text, keys: boink_st.keys, act: boink_st.act, branch: boink_next }
	Template.{ ops: boink_fs.fold([boink_d], |boink_acc, boink_f| boink_acc.append({ code: 3, n: 0, a: "", b: "", text: boink_f, keys: boink_st.keys, act: boink_st.act, branch: boink_st.branch })), gates: [] }
}

boink_derives : U64 -> Box((Template.Call(Model) -> Template(Model)))
boink_derives = |boink_i|
	match boink_i {
		0 => boink_derive_left(Err(None))
%s		_ => crash "boink: no derive ${boink_i.to_str()} in TodoMvc.boink"
	}

# ---- template ops (docs/TEMPLATES_DESIGN.md 5.10) ----
''' % ('\t\t1 => boink_derive_ndone(Err(None))\n' if two else '')
    s = must(s, '# ---- template ops (docs/TEMPLATES_DESIGN.md 5.10) ----\n', derives)
    labels = 'draft todos todos.done filter todos.editing todos.title todos.draft left' + (' ndone' if two else '')
    s = must(s, 'boink_labels = "draft todos todos.done filter todos.editing todos.title todos.draft"', 'boink_labels = "%s"' % labels)
    # The derives at the root: op 16, read set todos.done (bit 2, mask 4).
    ops = '\t{ c: 16, n: 1, a: "", b: "4", i: 0, j: 0 },\n'
    if two:
        ops += '\t{ c: 16, n: 1, a: "", b: "4", i: 1, j: 0 },\n'
    s = must(s, '\t{ c: 1, n: 3, a: "section", b: "", i: 0, j: 0 },\n\t{ c: 10, n: 0, a: "class", b: "todoapp", i: 0, j: 0 },\n',
             ops + '\t{ c: 1, n: 3, a: "section", b: "", i: 0, j: 0 },\n\t{ c: 10, n: 0, a: "class", b: "todoapp", i: 0, j: 0 },\n')
    # Readers: derive 0 readers 1, 2 read `left` (bit 7); derive 1 reader 1 reads `ndone` (bit 8).
    s = must(s, '\t{ c: 3, n: 0, a: "", b: "", i: 8, j: 0 },\n\t{ c: 3, n: 0, a: "", b: "", i: 9, j: 0 },\n',
             '\t{ c: 3, n: 257, a: "", b: "128", i: 8, j: 0 },\n\t{ c: 3, n: 258, a: "", b: "128", i: 9, j: 0 },\n')
    if two:
        s = must(s, '\t{ c: 5, n: 0, a: "", b: "4", i: 13, j: 0 },', '\t{ c: 5, n: 513, a: "", b: "256", i: 13, j: 0 },')
    s = must(s, '3 | 5 | 11 | 12 | 13 | 14 => { code: boink_code, n: 0, a: boink_o.a, b: boink_o.b, text: boink_tb(boink_o.i), keys',
             '3 | 5 | 11 | 12 | 13 | 14 => { code: boink_code, n: boink_o.n, a: boink_o.a, b: boink_o.b, text: if (boink_o.n == 0) boink_tb(boink_o.i) else boink_st.text, keys')
    s = must(s, '\t\t_ => { code: boink_code, n: boink_o.n, a: boink_o.a, b: boink_o.b, text: boink_st.text, keys: boink_st.keys, act: boink_st.act, branch: boink_st.branch }\n',
             '\t\t16 => { code: 16, n: boink_o.n, a: "", b: boink_o.b, text: boink_st.text, keys: boink_st.keys, act: boink_st.act, branch: boink_derives(boink_o.i) }\n\t\t_ => { code: boink_code, n: boink_o.n, a: boink_o.a, b: boink_o.b, text: boink_st.text, keys: boink_st.keys, act: boink_st.act, branch: boink_st.branch }\n')
    return s

import os
for name, two in (('T5', False), ('T5b', True)):
    os.makedirs(W + name, exist_ok=True)
    open(W + name + '/TodoMvc.roc', 'w').write(o5(base, two))
    open(W + name + '/app.roc', 'w').write(open(W + 'T0/app.roc').read())
print('ok')
