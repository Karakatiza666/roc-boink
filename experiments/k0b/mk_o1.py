# K0b (copy of .tmp/k0/mk_tpl.py, paths only): make the O1 variants of the generated template TodoMVC (boink 0.14.0 output).
# T1: one derived place `left` (O1: `left ?: U64` added to Model by boink).
# T2: T1 and a second derived place `ndone` read by the `{#if}` of "Clear completed".
import sys, re
W = '/home/george/dev/Karakatiza666/roc-shpadoinkle/.tmp/wt-k0b/examples/k0b/v/'
base = open(W + 'T0/TodoMvc.roc').read()

def must(s, old, new, count=1):
    assert s.count(old) == count, (old, s.count(old))
    return s.replace(old, new)

def o1(s, two):
    fields = 'left ?: U64, ndone ?: U64' if two else 'left ?: U64'
    s = must(s, 'Model : { todos : List(Todo), draft : Str, filter : Str, next_id : U64 }',
             'Model : { todos : List(Todo), draft : Str, filter : Str, next_id : U64, %s }' % fields)
    # The user wrote `{@derived left : U64 = todos.keep_if(|t| !t.done).len()}`: no `left` function.
    s = must(s, 'left : Model -> U64\nleft = |m| m.todos.keep_if(|t| !t.done).len()\n\n', '')
    s = must(s, '''			model = m
			boink_str(left(model))''', '''			left = m.?left ?? crash "boink: derived left read before mount (TodoMvc.boink:77:38)"
			boink_str(left)''')
    s = must(s, '''			model = m
			boink_str(if left(model) == 1 " item left" else " items left")''', '''			left = m.?left ?? crash "boink: derived left read before mount (TodoMvc.boink:77:60)"
			boink_str(if left == 1 " item left" else " items left")''')
    if two:
        s = must(s, '''			todos = m.todos
			boink_flag(todos.any(|t| t.done))''', '''			ndone = m.?ndone ?? crash "boink: derived ndone read before mount (TodoMvc.boink:83:9)"
			boink_flag(ndone > 0)''')
    arms = '''		# TodoMvc.boink:3 {@derived left : U64}
		0 => {
			todos = m.todos
			boink_v = todos.keep_if(|t| !t.done).len()
			match m.?left {
				Ok(boink_old) if boink_old == boink_v => m
				_ => {
					Ctx.edit!(boink_ctx, "derive", "left")
					{ ..m, left: boink_v }
				}
			}
		}
'''
    if two:
        arms += '''		# TodoMvc.boink:4 {@derived ndone : U64}
		1 => {
			todos = m.todos
			boink_v = todos.keep_if(|t| t.done).len()
			match m.?ndone {
				Ok(boink_old) if boink_old == boink_v => m
				_ => {
					Ctx.edit!(boink_ctx, "derive", "ndone")
					{ ..m, ndone: boink_v }
				}
			}
		}
'''
    table = '''# ---- derives (handlers with a Ctx) ----
boink_acts_with! : U64, Model, List(U64), U64, Str, Ctx(Model) => Model
boink_acts_with! = |boink_i, m, _env, _d, _ev, boink_ctx|
	match boink_i {
%s		_ => crash "boink: no handler ${boink_i.to_str()} in TodoMvc.boink"
	}

# ---- tree ----
''' % arms
    s = must(s, '# ---- tree ----\n', table)
    s = must(s, 'boink_on : Str, U8, U64 -> Attr(Model)\n', 'boink_on_with = |boink_event, boink_mode, boink_i| On(boink_event, boink_mode, With(|m, env, d, ev, ctx| boink_acts_with!(boink_i, m, env, d, ev, ctx)))\n\nboink_on : Str, U8, U64 -> Attr(Model)\n')
    subs = 'Sub("derive", "left", boink_on_with("derive", 8, 0)), '
    if two:
        subs += 'Sub("derive", "ndone", boink_on_with("derive", 8, 1)), '
    s = must(s, '''		[Static("class", "todoapp")],
		[
			View.el(
				"header",''', '''		[Static("class", "todoapp")],
		[
			%sView.el(
				"header",''' % subs)
    labels = 'draft todos todos.done filter todos.editing todos.title todos.draft left' + (' ndone' if two else '')
    s = must(s, 'boink_labels = "draft todos todos.done filter todos.editing todos.title todos.draft"', 'boink_labels = "%s"' % labels)
    # The derives: subscriptions of kind derive at the root, read set todos.done (bit 2) in n.
    ops = '\t{ c: 8, n: %d, a: "derive", b: "left", i: 0, j: 1 },\n' % (8 | (4 << 4))
    if two:
        ops += '\t{ c: 8, n: %d, a: "derive", b: "ndone", i: 1, j: 1 },\n' % (8 | (4 << 4))
    s = must(s, '\t{ c: 1, n: 3, a: "section", b: "", i: 0, j: 0 },\n\t{ c: 10, n: 0, a: "class", b: "todoapp", i: 0, j: 0 },\n',
             ops + '\t{ c: 1, n: 3, a: "section", b: "", i: 0, j: 0 },\n\t{ c: 10, n: 0, a: "class", b: "todoapp", i: 0, j: 0 },\n')
    # The reader holes 8 and 9 read `left` (bit 7); hole 13 `ndone` (bit 8).
    s = must(s, '\t{ c: 3, n: 0, a: "", b: "", i: 8, j: 0 },\n\t{ c: 3, n: 0, a: "", b: "", i: 9, j: 0 },\n',
             '\t{ c: 3, n: 0, a: "", b: "128", i: 8, j: 0 },\n\t{ c: 3, n: 0, a: "", b: "128", i: 9, j: 0 },\n')
    if two:
        s = must(s, '\t{ c: 5, n: 0, a: "", b: "4", i: 13, j: 0 },', '\t{ c: 5, n: 0, a: "", b: "256", i: 13, j: 0 },')
    s = must(s, 'boink_op = |boink_o, _boink_cx, boink_st| {', 'boink_op = |boink_o, boink_cx, boink_st| {')
    s = must(s, 'act: boink_ab(boink_o.i), branch', 'act: if (boink_o.j == 1) Box.box(|boink_c| Box.box(boink_acts_with!(boink_o.i, Box.unbox(boink_c.model), boink_c.env, 0, boink_c.ev, boink_cx(boink_c.block)))) else boink_ab(boink_o.i), branch')
    return s

open(W + 'T1/TodoMvc.roc', 'w').write(o1(base, False))
open(W + 'T2/TodoMvc.roc', 'w').write(o1(base, True))
print('ok')
