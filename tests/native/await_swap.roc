# The 12-step swap test of await blocks (docs/BOINK_TASK_WRITES.md, AW0.3 and AW0b.6)
# on the op list that `Template.lower` makes. The host below is a small model of the
# engine: it walks the op list, keeps one block state per await op (17), starts an
# await's task with a Ctx whose `send!` runs the task at once with `Await.scripted`,
# lowers the part handed to settle as the platform does (`Template.settled` with the
# check flavor's law render as op 0), swaps it in, and checks the render law. Roc has no
# mutable cell, so the settle continues the script (continuation passing). Mutants of the
# host show what the checks catch: `no_swap` (10 law failures) and `stale` (3) are caught
# by the law; `accept_stale` (the host does not cancel a task whose key changed, so it
# settles) by the engine's stale guard (AW2, `settle` in hostlib/engine/engine.zig): a
# settle for a block that is not the live pending part of an await is dropped, and the
# check host reports a broken promise (1). The law alone does not catch it.
# A program, not an `expect`: an `expect` cannot call an effectful function.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	core: "../../packages/core/main.roc",
}

import pf.Stdout
import core.View
import core.Template
import core.Ctx
import core.Io
import core.Http
import core.Lens
import core.Lift
import core.Await

echo! : Str => {}
echo! = |line| {
	_ = Stdout.write!(line)
	{}
}

Model : { id : Str, count : U64, picked : Str, prefs : { lang : Str } }

User : { id : Str, name : Str }

fetch_user! : Str, Io({}) => Try(User, Http.Error)
fetch_user! = |uid, io| {
	body = Http.get("/user/${uid}").send!(io, Http.as_text)?
	Ok({ id: uid, name: body })
}

# The part of a lens: an await inside `Lift.focus` (its key and its parts read the part).
prefs_view : View({ lang : Str })
prefs_view =
	View.await(
		|p| p.lang,
		|k, io| Http.get("/hello/${k}").send!(io, Http.as_text),
		View.el("i", [], [View.text("...")]),
		|hi| View.el("b", [], [View.text(hi), View.text_of(|p| " [${p.lang}]")]),
		|_| View.text("no greeting"),
	)

view : View(Model)
view =
	View.el(
		"div",
		[],
		[
			View.el("input", [Hole(12, "value", View.str_fn(|m| m.id))], []),
			View.await(
				|m| m.id,
				|k, io| fetch_user!(k, io),
				View.el("p", [], [View.text("Loading..."), View.text_of(|m| " (${m.id})")]),
				|u|
					View.el(
						"div",
						[Static("id", "user")],
						[
							View.el("p", [], [View.text("${u.name} has "), View.text_of(|m| m.count.to_str()), View.text(" items")]),
							View.el("button", [On("click", 0, Pure(|m, _, _, _| { ..m, picked: u.id }))], [View.text("Pick")]),
						],
					),
				|e| View.el("p", [Static("class", "error")], [View.text(Str.inspect(e))]),
			),
			Lift.focus(Lens.new(|m| m.prefs, |m, f| { ..m, prefs: f(m.prefs) }), prefs_view),
			View.el("p", [], [View.text_of(|m| "count ${m.count.to_str()}, picked ${m.picked}")]),
		],
	)

# ---- the host model ----

Blk : { key : Str, gen : U64, state : [Pending, Settled(Template(Model), Model)] }

# `broken`: the broken promises the engine's stale guard reported.
Host : { model : Model, blks : List(Blk), law_fails : U64, broken : U64 }

# Mutants of the host, to see what the law catches.
Mode : { no_swap : Bool, stale : Bool, accept_stale : Bool }

ok_mode : Mode
ok_mode = { no_swap: Bool.False, stale: Bool.False, accept_stale: Bool.False }

call : Model, Str -> Template.Call(Model)
call = |m, ev| { model: Box.box(m), env: [], ev, block: 0 }

# The roots of a settled table as the check flavor's `Law.settle_roots` gives them: the
# part, then op 0, a text hole that renders the part with await parts marked.
law_roots : View(Model) -> List(View(Model))
law_roots = |p| [p, TextOf(|m, env, _| View.render_in(p, m, env, Bool.True))]

lowered : {} -> Template(Model)
lowered = |{}| Template.lower(view, |_| Ctx.none({}))
text_of_op : Template.Op(Model), Model -> Str
text_of_op = |o, m| (Box.unbox(o.text))(call(m, ""))

is_attr : U8 -> Bool
is_attr = |c| c >= 10 and c != 16 and c != 17

# The attributes after an element op, as the static render prints them.
attrs_at : List(Template.Op(Model)), U64, Model -> (List([Pair(Str, Str), Bare(Str), Style(Str, Str)]), U64)
attrs_at = |ops, i, m| {
	var $i = i
	var $out = []
	var $go = Bool.True
	while $go {
		match ops.get($i) {
			Ok(o) if is_attr(o.code) => {
				$out =
					if o.code == 10 {
						$out.append(Pair(o.a, o.b))
					} else if o.code == 11 or o.code == 12 {
						$out.append(Pair(o.a, text_of_op(o, m)))
					} else if o.code == 13 {
						if (text_of_op(o, m) != "") $out.append(Bare(o.a)) else $out
					} else if o.code == 14 {
						$out.append(Style(o.a, text_of_op(o, m)))
					} else {
						$out
					}
				$i = $i + 1
			}
			_ => {
				$go = Bool.False
			}
		}
	}
	($out, $i)
}

# The live DOM of the node at op `i`, and the op after it. `law`: an await block is
# printed between bytes 2 and 3, a settled one as byte 5 (its own law checks it).
walk : List(Template.Op(Model)), U64, Model, List(Blk), Mode, Bool -> (Str, U64)
walk = |ops, i, m, blks, mode, law| {
	# The await number of op i: the count of await ops before it (op 17 has no index; C1).
	awn = ops.take_first(i).keep_if(|o| o.code == 17).len()
	walk_at(ops, i, m, blks, mode, law, awn)
}

walk_at : List(Template.Op(Model)), U64, Model, List(Blk), Mode, Bool, U64 -> (Str, U64)
walk_at = |ops, i, m, blks, mode, law, awn|
	match ops.get(i) {
		Err(_) => ("", i)
		Ok(o) =>
			if o.code == 1 {
				(attrs, j) = attrs_at(ops, i + 1, m)
				var $k = j
				var $inner = ""
				var $c = 0
				while $c < o.n {
					(h, k2) = walk(ops, $k, m, blks, mode, law)
					$inner = Str.concat($inner, h)
					$k = k2
					$c = $c + 1
				}
				("${View.open_tag(o.a, attrs)}${$inner}${View.close_tag(o.a)}", $k)
			} else if o.code == 2 {
				(View.escape_text(o.a), i + 1)
			} else if o.code == 3 {
				(View.escape_text(text_of_op(o, m)), i + 1)
			} else if o.code == 17 {
				(pending, k) = walk(ops, i + 1, m, blks, mode, law)
				content = match blks.get(awn) {
					Ok(b) =>
						match b.state {
							Settled(t, at) if !mode.no_swap => if (law) "\u(5)" else settled_dom(t, if (mode.stale) at else m, Bool.False)
							_ => pending
						}
					Err(_) => pending
				}
				(if (law) "\u(2)${content}\u(3)" else content, k)
			} else {
				# A subscription or handler op outside an element: no DOM.
				("", i + 1)
			}
	}

# The live DOM of a settled table: op 0 is its render closure, op 1 its part.
settled_dom : Template(Model), Model, Bool -> Str
settled_dom = |t, m, law| walk(Template.ops_of(t), 1, m, [], ok_mode, law).0

# The static law render with each settled block's part replaced by byte 5: the k-th
# outermost await part (between bytes 2 and 3) is block k of the root template.
mask : Str, List(Bool) -> Str
mask = |s, settled| {
	var $out = []
	var $depth = 0
	var $k = 0
	var $skip = Bool.False
	for b in s.to_utf8() {
		if b == 2 {
			if $depth == 0 {
				$skip = settled.get($k) ?? Bool.False
				$k = $k + 1
				$out = $out.append(2)
				if $skip {
					$out = $out.append(5)
				}
			} else if !$skip {
				$out = $out.append(b)
			}
			$depth = $depth + 1
		} else if b == 3 {
			$depth = $depth - 1
			if $depth == 0 {
				$out = $out.append(3)
				$skip = Bool.False
			} else if !$skip {
				$out = $out.append(b)
			}
		} else if !$skip {
			$out = $out.append(b)
		}
	}
	Str.from_utf8_lossy($out)
}

show : Str -> Str
show = |s| s.replace_each("\u(2)", "{").replace_each("\u(3)", "}").replace_each("\u(5)", "#settled")

# The render law: the page with the settled parts masked on both sides, then each
# settled block's live DOM against its own render closure (op 0 of its table).
law! : Host, Mode, Str => Host
law! = |h, mode, step| {
	ops = Template.ops_of(lowered({}))
	live = walk(ops, 0, h.model, h.blks, mode, Bool.True).0
	flags = h.blks.map(
		|b|
			match b.state {
				Settled(_, _) => !mode.no_swap
				Pending => Bool.False
			},
	)
	stat = mask(View.render_in(view, h.model, [], Bool.True), flags)
	page_ok = live == stat
	if !page_ok {
		echo!("  LAW FAIL page at ${step}:\n    live   ${show(live)}\n    static ${show(stat)}\n")
	}
	var $fails = if (page_ok) 0 else 1
	for b in h.blks {
		match b.state {
			Settled(t, at) => {
				m = if (mode.stale) at else h.model
				shown = if (mode.no_swap) walk(ops, 0, h.model, [], ok_mode, Bool.False).0 else settled_dom(t, m, Bool.True)
				want = match Template.ops_of(t).first() {
					Ok(o) => text_of_op(o, h.model)
					Err(_) => ""
				}
				if !shown.contains(want) or (!mode.no_swap and shown != want) {
					echo!("  LAW FAIL settled block at ${step}:\n    live   ${show(shown)}\n    render ${show(want)}\n")
					$fails = $fails + 1
				}
			}
			Pending => {}
		}
	}
	{ ..h, law_fails: h.law_fails + $fails }
}

# One step: print the live DOM and check the law.
step! : Host, Mode, Bool, Str => Host
step! = |h, mode, quiet, name| {
	if !quiet {
		ops = Template.ops_of(lowered({}))
		echo!("${name}: ${walk(ops, 0, h.model, h.blks, mode, Bool.False).0}\n")
	}
	law!(h, mode, name)
}

# The keys of the await ops of the root template, in op order.
keys : Model -> List(Str)
keys = |m| Template.ops_of(lowered({})).keep_if(|o| o.code == 17).map(|o| text_of_op(o, m))

# A write, then the refresh: an await whose key changed frees its part (its task is
# canceled: a new generation) and shows the pending part again.
write! : Host, (Model -> Model), Bool => Host
write! = |h, f, quiet| {
	m = f(h.model)
	ks = keys(m)
	var $blks = []
	var $i = 0
	for b in h.blks {
		nb = match ks.get($i) {
			Ok(k) if k != b.key => {
				if !quiet {
					echo!("  block ${$i.to_str()}: key ${b.key} -> ${k}: cancel the task of generation ${b.gen.to_str()}, pending again\n")
				}
				{ key: k, gen: b.gen + 1, state: Pending }
			}
			_ => b
		}
		$blks = $blks.append(nb)
		$i = $i + 1
	}
	{ ..h, model: m, blks: $blks }
}

# The start functions of the await blocks of the root view, in op order (pre-order,
# as `lower_node`). The one under `Lift.focus` is already lifted to the root.
starts : View(Model) -> List((Model, List(U64), U64, Str, Ctx(Model), (View(Model) => {}) => {}))
starts = |node|
	match node {
		El(_, _, cs) => cs.fold([], |acc, c| acc.concat(starts(c)))
		Each(_, c) | EachBy(_, _, _, c) | Show(_, c) | Keyed(_, c) | Gate(_, c) => starts(c)
		Await(_, p, t) => [t].concat(starts(p))
		_ => []
	}

# The Ctx of the host model: `send!` runs a task at once with the scripted `Await`
# (its end write is the identity: an await task writes nothing); reads see `m`.
host_ctx : Model -> Ctx(Model)
host_ctx = |m| {
	send!: |q|
		match q {
			Task(g) => {
				_ = g(Await.scripted(users))
				{}
			}
			Reply(_, _) => {}
		},
	say!: |_, _, _| {},
	access!: |_, _| (m, []),
}

# A step of the script.
Step : [Write((Model -> Model), Str), Settle(U64, U64, Str, Bool, Str), Click(U64, Str)]

# Run the script. A settle starts the block's task (its start function, as the host
# calls op 17's `act`), and the settle function it gets continues the script with the
# part swapped in. A task the host canceled (a new key, a freed block: AW2's cancel
# gate) never runs to its end, so nothing settles; `accept_stale` runs it anyway, and the
# settle meets the engine's stale guard: the task's block (generation `gen`) is no longer
# the pending part, so the table is dropped and a broken promise reported.
# `canceled`: the script's task is canceled before it ends (status 2 in AW0).
go! : Host, List(Step), Mode, Bool, (Host => {}) => {}
go! = |h, steps, mode, quiet, done!|
	match steps {
		[] => done!(h)
		[Write(f, name), .. as rest] => go!(step!(write!(h, f, quiet), mode, quiet, name), rest, mode, quiet, done!)
		[Click(n, name), .. as rest] => go!(step!(click!(h, n), mode, quiet, name), rest, mode, quiet, done!)
		[Settle(n, gen, key, canceled, name), .. as rest] =>
			match h.blks.get(n) {
				Ok(b) if (b.gen == gen or mode.accept_stale) and !canceled =>
					match starts(view).get(n) {
						Ok(t) => {
							t(
								h.model,
								[],
								0,
								key,
								host_ctx(h.model),
								|part| if b.gen != gen {
									if !quiet {
										echo!("  block ${n.to_str()}: a settle for generation ${gen.to_str()} (now ${b.gen.to_str()}): dropped, broken promise\n")
									}
									go!(step!({ ..h, broken: h.broken + 1 }, mode, quiet, name), rest, mode, quiet, done!)
								} else {
									table = Template.settled(part, |_| Ctx.none({}), law_roots)
									if !quiet {
										echo!("  block ${n.to_str()}: settled, ${Template.ops_of(table).len().to_str()} ops (op 0 the render closure); the pending part is dropped\n")
									}
									h1 = { ..h, blks: h.blks.set(n, { ..b, state: Settled(table, h.model) }) ?? h.blks }
									go!(step!(h1, mode, quiet, name), rest, mode, quiet, done!)
								},
							)
						}
						Err(_) => go!(h, rest, mode, quiet, done!)
					}
				Ok(b) if canceled and b.gen == gen => {
					# The task runs and gets `Canceled` (status 2): `View.await`'s closure settles nothing.
					match starts(view).get(n) {
						Ok(t) => t(h.model, [], 0, key, host_ctx(h.model), |_| echo!("  BUG: a canceled task settled\n"))
						Err(_) => {}
					}
					if !quiet {
						echo!("  block ${n.to_str()}: the task was canceled, nothing settles\n")
					}
					go!(step!(h, mode, quiet, name), rest, mode, quiet, done!)
				}
				_ => {
					if !quiet {
						echo!("  block ${n.to_str()}: a task of generation ${gen.to_str()} ended after its block went: canceled, nothing settles\n")
					}
					go!(step!(h, mode, quiet, name), rest, mode, quiet, done!)
				}
			}
	}

# A click on the first `click` handler of block `n`'s settled part: the handler
# captured the settled value.
click! : Host, U64 => Host
click! = |h, n|
	match h.blks.get(n) {
		Ok({ state: Settled(t, _), key: _, gen: _ }) =>
			match Template.ops_of(t).find_first(|o| o.code == 20 and o.a == "click") {
				Ok(o) => { ..h, model: Box.unbox((Box.unbox(o.act))(call(h.model, ""))) }
				Err(_) => h
			}
		_ => h
	}

users : List({ method : Str, url : Str, status : U16, body : Str })
users = [
	{ method: "GET", url: "/user/1", status: 200, body: "Ada" },
	{ method: "GET", url: "/user/2", status: 404, body: "" },
	{ method: "GET", url: "/user/3", status: 2, body: "" },
	{ method: "GET", url: "/hello/en", status: 200, body: "hello" },
	{ method: "GET", url: "/hello/fr", status: 200, body: "salut" },
]

script : List(Step)
script = [
	Write(|m| { ..m, count: m.count + 1 }, "2 count+1 (pending)"),
	Settle(0, 0, "1", Bool.False, "3 settle block 0"),
	Write(|m| { ..m, count: m.count + 1 }, "4 count+1 (settled part reads count)"),
	Click(0, "5 click Pick (handler captured u)"),
	Settle(1, 0, "en", Bool.False, "6 settle block 1 (under focus)"),
	Write(|m| { ..m, id: "2" }, "7 id 1 -> 2"),
	Settle(0, 0, "1", Bool.False, "8 the old task (gen 0) ends"),
	Settle(0, 1, "2", Bool.False, "9 the new task ends: 404, the catch part"),
	Write(|m| { ..m, id: "3", prefs: { lang: "fr" } }, "10 id 2 -> 3, lang en -> fr"),
	Settle(0, 2, "3", Bool.True, "11 the task of id 3 is canceled"),
	Settle(1, 1, "fr", Bool.False, "12 settle block 1 again (fr)"),
]

# Run the script with a host mode; `want` law failures and broken promises in all, else
# the program crashes.
run! : Mode, Bool, Str, U64 => {}
run! = |mode, quiet, label, want| {
	m0 = { id: "1", count: 0, picked: "", prefs: { lang: "en" } }
	h0 = { model: m0, blks: keys(m0).map(|k| { key: k, gen: 0, state: Pending }), law_fails: 0, broken: 0 }
	go!(
		step!(h0, mode, quiet, "1 mount"),
		script,
		mode,
		quiet,
		|h| {
			echo!("${label}: law failures ${h.law_fails.to_str()}, broken promises ${h.broken.to_str()}\n")
			if h.law_fails + h.broken != want {
				crash "await_swap: ${label}: ${h.law_fails.to_str()} law failures and ${h.broken.to_str()} broken promises, want ${want.to_str()} in all"
			}
		},
	)
}

main! = |_args| {
	codes = Template.ops_of(lowered({})).map(|o| o.code.to_str())
	echo!("ops: ${Str.join_with(codes, " ")}; awaits: ${starts(view).len().to_str()}\n")
	echo!("SSR (static render, pending parts): ${View.render(view, { id: "1", count: 0, picked: "", prefs: { lang: "en" } })}\n")
	run!(ok_mode, Bool.False, "correct host", 0)
	run!({ no_swap: Bool.True, stale: Bool.False, accept_stale: Bool.False }, Bool.True, "mutant no_swap (the host keeps the pending DOM after a settle)", 10)
	run!({ no_swap: Bool.False, stale: Bool.True, accept_stale: Bool.False }, Bool.True, "mutant stale (the settled part's holes are not refreshed)", 3)
	run!({ no_swap: Bool.False, stale: Bool.False, accept_stale: Bool.True }, Bool.True, "mutant accept_stale (a task of key 1 is not canceled and settles while the key is 2): caught by the engine's stale guard", 1)
	Ok({})
}
