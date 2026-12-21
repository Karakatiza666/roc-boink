# K0b: the L3 TodoMVC variants (examples/todomvc_l3/app.roc at HEAD) in the worktree.
# L0 today; L1, L1b the O1 variants of K0 (.tmp/k0/variants/k0_l3o1*, which apply to HEAD);
# L5, L5b O5: `View.computed(f, |v| child)` (the K0b core patch); no Model field; the
# child's holes hold the value. L5: the todo count. L5b: and the "Clear completed" show.
import os, shutil
R = '/home/george/dev/Karakatiza666/roc-shpadoinkle/'
E = R + '.tmp/wt-k0b/examples/'
base = open(E + 'todomvc/app.roc').read()

def must(s, old, new, count=1):
    assert s.count(old) == count, (old, s.count(old))
    return s.replace(old, new)

def put(name, text):
    os.makedirs(E + 'k0b_' + name, exist_ok=True)
    open(E + 'k0b_' + name + '/app.roc', 'w').write(text)

put('L0', base)
put('L1', open(R + '.tmp/k0/variants/k0_l3o1/app.roc').read())
put('L1b', open(R + '.tmp/k0/variants/k0_l3o1b/app.roc').read())

def o5(s, two):
    s = must(s, '''							Html.scope(
								"todos",
								Html.el(
									"span",
									[Html.class("todo-count")],
									[
										Html.el("strong", [], [Html.text_of(|m| left(m).to_str())]),
										Html.text_of(|m| if (left(m) == 1) " item left" else " items left"),
									],
								),
							),''', '''							Html.scope(
								"todos",
								View.computed(
									left,
									|n|
										Html.el(
											"span",
											[Html.class("todo-count")],
											[
												Html.el("strong", [], [Html.text_of(|_| n.to_str())]),
												Html.text_of(|_| if (n == 1) " item left" else " items left"),
											],
										),
								),
							),''')
    if two:
        s = must(s, '''								Html.show(
									|m| m.todos.any(|t| t.done),''', '''								View.computed(
									|m| m.todos.keep_if(|t| t.done).len(),
									|nd| Html.show(
									|_| nd > 0,''')
        s = must(s, '''Html.text("Clear completed")]),
								),''', '''Html.text("Clear completed")]),
								)),''')
    return s

put('L5', o5(base, False))
put('L5b', o5(base, True))
print('ok')
