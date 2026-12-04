# The shape of `refuses` is adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
import Out
import Attr
import Css
import Ctx
import Io
import Lens
import Remote

## A view: a template with holes that read the model. Build it one time.
## Its meaning is `render`: one model in, one page out.
##
## This is the core IR (layer 2) that the platform lowers to template ops.
## All holes and handlers in it take the root model and the env: the `Lift`
## module lifts a view of a part, and the `Html` package (layer 3) builds
## views with HTML names.
View(s) := [
	Text(Str),
	TextOf(Out.Text(s)),
	El(Str, List(Attr(s)), List(View(s))),

	## Keys hole and item template. The item holes read env[depth].
	Each(Out.Keys(s), View(s)),

	## An `each` with a watched text hole: kind, keys hole, watched hole, item
	## template. The host calls the watched hole at each refresh of the list.
	## Kind 0 (`each_sel`): the hole gives the selected key; when it changes,
	## the old and the new selected item refresh. Kind 1 (`each_with`): the host
	## does not call the hole; a write that reaches the list (by the labels of the
	## pair scope around it, else every write) refreshes all items. One variant
	## for both: each variant costs code in each lift (docs 7.2).
	EachBy(U8, Out.Keys(s), Out.Text(s), View(s)),

	## Flag hole ("" is false) and the part to show when it is true.
	Show(Out.Text(s), View(s)),

	## Kind, key hole and the branch for each key. Kind 0: the host keeps one
	## template for each key. Kind 1 (`View.remount`, `{#key e}` of a template):
	## the branch does not read the key, so the host keeps one template and
	## remounts it when the key changes. Kind 2 (`View.effect`): kind 1 whose branch
	## is one task node; the task writes in the label scope around the switch (a
	## branch of kind 0 or 1 compiles alone, at the root). One variant for all, as `EachBy`.
	Switch(U8, Out.Text(s), (Str -> View(s))),

	## A scope. A key that starts with byte 1 is a label scope (`Lift.scope`,
	## docs/BOINK_WRITES.md 3.1) or a stored mark (`Lift.stored`). A host treats
	## any other key as a plain scope: its child alone.
	Keyed(Str, View(s)),

	## A gated scope (`Lift.each_eq`, `Lift.focus_eq`): its child, an `Each` or
	## the part of a `focus_eq`, refreshes after a full write only where `Diff`
	## says the part changed. The host keeps the model from before the write
	## for it. The static meaning is the child's.
	Gate(Out.Diff(s), View(s)),

	## A subscription: source kind, argument, handler (an `On` attribute).
	## It runs while its block is mounted. The kinds are a contract between a
	## frontend and a platform, not a core rule; the `Html` frontend and the
	## block platform use "every", "window", "key", "port", "url", "media". Kind
	## "task" is a task node (`task`, `effect`): argument "name key", and a
	## `Ctx` handler that starts the task. A platform that runs tasks calls
	## the handler when the node mounts and cancels the task when the node's
	## block is freed (the desktop and the block platform both do).
	Sub(Str, Str, Attr(s)),

	## A derived value (docs/BOINK_CONSOLIDATE.md 11.2). The function runs the derive
	## on the model: `Err(Same)` when the value is equal to the one it holds, else the
	## child as of the new value and the next derive (a `Derive` that holds it). The
	## static meaning is the child of the value from nothing. `View.computed` makes it.
	Derive((s, List(U64), U64 -> Try((View(s), View(s)), [Same]))),

	## An await block (docs/BOINK_TASK_WRITES.md 4.3): key hole, pending part, and the
	## start of its task. The host calls the start with the model, env and depth of its
	## call (as `Ctx.Act` gets them, so a task can bind the item it reads at its start),
	## the key, the `Ctx` of the pending part's block (the task's owner: a new key or a
	## freed block cancels it) and the settle of that block; the task ends with
	## `settle!(part)` (`then(v)` or `catch(e)`). All the task code is in the closure
	## that `View.await` makes, so an app with no await links none of it. The static
	## meaning is the pending part.
	Await(Out.Text(s), View(s), (s, List(U64), U64, Str, Ctx(s), (View(s) => {}) => {})),
].{

	## An await block (docs/BOINK_TASK_WRITES.md 4.4): the key, the task, the pending
	## part, the part of `Ok(v)` and the part of an error other than `Canceled`. The task
	## runs while the pending part is mounted, with the key it started with; it gets only
	## the effects of the model (`Io.effects`: it reads `{}` and writes nothing). Its end
	## swaps the part of its result in for the pending part. A new key cancels the running
	## task and shows the pending part again; a canceled task settles nothing.
	await : (s -> Str), (Str, Io({}) => Try(v, [Canceled, ..e])), View(s), (v -> View(s)), ([Canceled, ..e] -> View(s)) -> View(s)
	await = |key, task!, pending, then, catch|
		Await(
			View.str_fn(key),
			pending,
			|_, _, _, k, ctx, settle!|
				ctx.run!(
					|io|
						match task!(k, io.effects()) {
							Ok(v) => {
								settle!(then(v))
								Ok({})
							}
							Err(Canceled) => Err(Canceled)
							Err(e) => {
								settle!(catch(e))
								Ok({})
							}
						},
				),
		)

	## The static render at an env, for a settled part (its render closure). `law`: an
	## await part is printed between the bytes 2 and 3 (the law check masks it).
	render_in : View(s), s, List(U64), Bool -> Str
	render_in = |view, model, env, law| render_at(view, model, env, law, Bool.False, Html, NoPick)

	## `render_in` in law mode, without the attributes `refuses` names: the page as the web
	## host and `TestHost` have it. The native hosts load no page, so they keep them.
	render_law : View(s), s, List(U64) -> Str
	render_law = |view, model, env| render_at(view, model, env, Bool.True, Bool.True, Html, NoPick)

	## Static text.
	text : Str -> View(s)
	text = |t| Text(t)

	## A text node that reads the model.
	text_of : (s -> Str) -> View(s)
	text_of = |f| TextOf(View.str_fn(f))

	## An element. The rows of a `table` go in a `tbody`, as the HTML parser
	## puts them, so the templates, the static render and its parse agree.
	el : Str, List(Attr(s)), List(View(s)) -> View(s)
	el = |tag, attrs, children| El(tag, attrs, if (tag == "table") table_rows(children) else children)

	## An element with no HTML rule (no `tbody`): for frontends that are not HTML.
	node : Str, List(Attr(s)), List(View(s)) -> View(s)
	node = |tag, attrs, children| El(tag, attrs, children)

	## A task that runs while this node is mounted, as a subscription does. It
	## is canceled when the node goes: its `show`/`switch` part hides, its
	## `each` item is removed, its window closes.
	task : Str, (Io(s) => Try({}, [Canceled, ..e])) -> View(s)
	task = |name, task!| task_node(name, "", task!)

	## A keyed task node (docs/BOINK_CONSOLIDATE.md 4.2): a task with a key from the
	## model. When `key(model)` changes, the running task is canceled (it sees
	## `Err(Canceled)`) and a new one starts with the new key: a cancellation by data
	## (search as you type, a reload round, a per-row check). A new key remounts the
	## node: the old task's block is freed (canceling it), then the new one mounts and
	## its task reads the key from the model. The host keeps one template for all keys
	## (a `switch` of kind 2). The task writes in the label scope around the node, so a
	## `scope` around it names what it writes.
	effect : (s -> Str), (Str, Io(s) => Try({}, [Canceled, ..e])) -> View(s)
	effect = |key, task!| Switch(
		2,
		View.str_fn(key),
		|_| Sub(
			"task",
			" ",
			On(
				"task",
				0,
				With(
					|s, _, _, _, ctx| {
						k = key(s)
						ctx.run!(|io| task!(k, io))
						s
					},
				),
			),
		),
	)

	## Keep the part behind `lens` loaded from `key(model)`: `Loading` when the
	## key changes, then `Ready` or `Failed`. A stale load is canceled, so it
	## never writes.
	load : (s -> Str), Lens(s, Remote(a, [Canceled, ..e])), (Str, Io(s) => Try(a, [Canceled, ..e])) -> View(s)
	load = |key, lens, load!|
		View.effect(
			key,
			|k, io| {
				io.write!(|m| lens.modify(m, |_| Loading))
				match load!(k, io) {
					Ok(v) => io.write!(|m| lens.modify(m, |_| Ready(v)))
					Err(Canceled) => {}
					Err(err) => io.write!(|m| lens.modify(m, |_| Failed(err)))
				}
				Ok({})
			},
		)

	## Show `child` only when `f` is true.
	show : (s -> Bool), View(s) -> View(s)
	show = |f, child| Show(View.flag_fn(f), child)

	## Pick a branch by key. `branch` runs one time for each key.
	switch : (s -> Str), (Str -> View(s)) -> View(s)
	switch = |f, branch| Switch(0, View.str_fn(f), branch)

	## Remount `child` when the key changes: its state (inputs, focus, tasks,
	## subscriptions) starts again. `child` does not see the key, so one template
	## serves every key (a `switch` keeps one template for each key it saw).
	remount : (s -> Str), View(s) -> View(s)
	remount = |f, child| Switch(1, View.str_fn(f), |_| child)

	## A value computed from the model, kept by this node: `child` gets it. `f` runs
	## at mount and after a write that reaches the node (the labels of the scope
	## around it, as a hole); when its value is equal (`==`) to the one it holds,
	## nothing in `child` runs. When it changed, every hole in `child` runs again
	## with the new value; a write that does not change it calls none of them. So
	## the holes of `child` read only the value: a hole there that also reads the
	## model says so with a scope (`scope`, its labels from the root, as in a
	## switch branch). The value is not in the model: a handler that needs it
	## calls `f`. The host keeps the nodes of `child` when its shape (tags, static
	## text, attributes) stays the same, and mounts it again when it changes.
	computed : (s -> k), (k -> View(s)) -> View(s) where [k.is_eq : k, k -> Bool]
	computed = |f, child| derive_of(f, child, Err(None))

	## Pick a branch by a value with `==`, typically a tag of a union:
	## `switch_on(|m| m.page, [Home, Counters, About], page_view)`. A typo in
	## a case is a type error, unlike a `switch` key string. `cases` lists the
	## values. `branch` is called once for each case, when the switch is built:
	## for a top-level `view`, when the app is compiled, so nothing at run time;
	## in the child of a derive, each time the derive's value changes. A switch of
	## N cases holds the N branch views and a list of N. Picking a branch on a
	## render or an update is a list lookup: no branch is built again. A value
	## missing from `cases` shows nothing.
	switch_on : (s -> k), List(k), (k -> View(s)) -> View(s) where [k.is_eq : k, k -> Bool]
	switch_on = |f, cases, branch|
		Switch(
			0,
			|s, _, _| {
				v = f(s)
				match cases.find_first_index(|c| c == v) {
					Ok(i) => i.to_str()
					Err(_) => ""
				}
			},
			{
				# The branches are built here, not in the closure: a branch with a lifted
				# part (`focus`, `focus_try`) built in the closure at run time made
				# lambda-set specialization (Roc nightly-2026-11-20 and later) not finish
				# at `--opt=speed` (roc-lang/roc#13686; docs/gpu/roc-compiler-bugs.md,
				# bug 10).
				views = cases.map(branch)
				|key|
					match U64.from_str(key) {
						Ok(i) => views.get(i) ?? Text("")
						Err(_) => Text("")
					}
			},
		)

	## A text hole from a function of the model.
	str_fn : (s -> Str) -> Out.Text(s)
	str_fn = |f| |s, _, _| f(s)

	## A flag is a text hole: "1" for true, "" for false. So flags and texts are
	## one function type, with one call site and one lift (docs 7.2).
	flag_fn : (s -> Bool) -> Out.Text(s)
	flag_fn = |f| |s, _, _| if (f(s)) "1" else ""

	## Static backend: the reference meaning of a view, and the canonical
	## print of its tree (HTML for the views of the `Html` frontend). The
	## render law compares a live tree with it.
	render : View(s), s -> Str
	render = |view, model| render_at(view, model, [], Bool.False, Bool.True, Html, NoPick)

	## The open tag of an element. Both backends print with it. What is no name is not
	## printed (`tag_of`, `keeps_name`). A declaration that `keeps_style` refuses is left out
	## of the `style` attribute.
	open_tag : Str, List([Pair(Str, Str), Bare(Str), Style(Str, Str)]) -> Str
	open_tag = |tag, rattrs| {
		(plain, styles) = rattrs.fold(
			("", []),
			|(acc, ss), r|
				match r {
					Pair(n, v) => (if (View.keeps_name(n)) "${acc} ${n}=\"${escape_attr(v)}\"" else acc, ss)
					Bare(n) => (if (View.keeps_name(n)) "${acc} ${n}" else acc, ss)
					Style(n, v) => (acc, ss.append((n, v)))
				},
		)
		kept = styles.keep_if(|(n, v)| View.keeps_style(n, v)).map(|(n, v)| "${n}: ${v}")
		style = if (styles.is_empty()) "" else " style=\"${escape_attr(Str.join_with(kept, "; "))}\""
		"<${View.tag_of(tag)}${plain}${style}>"
	}

	## Whether `name` is an attribute name, as HTML has them: not empty, with no whitespace,
	## control or `"'<>/=`. An attribute with another name is not printed. The engine has the
	## same rule (hostlib/engine/names.zig); hostlib/test/names.txt holds both to one table.
	keeps_name : Str -> Bool
	keeps_name = |name| {
		b = name.to_utf8()
		!b.is_empty() and b.all(|c| c > ' ' and c != '"' and c != '\'' and c != '<' and c != '>' and c != '/' and c != '=' and c != 0x7F) and !has_c1(b)
	}

	## Whether `name` is a tag: a name that starts with an ASCII letter.
	keeps_tag : Str -> Bool
	keeps_tag = |name|
		match name.to_utf8() {
			[c, ..] => ((c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z')) and View.keeps_name(name)
			[] => Bool.False
		}

	## The tag that an element with the tag `tag` has in a page: `boink-refused` for one that
	## is no tag. Its attributes, handlers and children stay.
	tag_of : Str -> Str
	tag_of = |tag| if (View.keeps_tag(tag)) tag else "boink-refused"

	## Whether a page must not have attribute `name` with value `v`, which would run as script:
	## an event handler (`on` and a letter, in any case: a handler is a Roc function), or a
	## `javascript:` URL in an attribute whose URL a page loads or follows. The scheme is
	## read as the URL parser of a browser reads it: tabs and newlines are dropped anywhere,
	## controls and spaces at the start, and the case does not matter. An SVG animation (`tag`)
	## can write its `to`, `from`, `by` or an entry of its `values` in the `href` of a link,
	## whatever its `attributeName` is now. runtime.js has the
	## same rule (`refuses`); hostlib/test/urls.txt holds both to one table.
	refuses : Str, Str, Str -> Bool
	refuses = |tag, name, v|
		if is_handler(name) {
			Bool.True
		} else {
			match name.with_ascii_lowercased() {
				"href" | "src" | "action" | "formaction" | "xlink:href" | "data" => is_script_url(v)
				"to" | "from" | "by" | "values" => is_animation(tag) and v.split_on(";").any(is_script_url)
				_ => Bool.False
			}
		}

	## Whether `name: value` is one declaration of a `style` attribute, which a page can have: a
	## style hole sets one property. Refused: a name that is not made of letters, digits, `-`,
	## `_` and non-ASCII characters; a value with a `;` or a `{` outside brackets, a `!` (so
	## `!important`), a bracket with no partner, or a string, comment or `url(` with no end. The
	## engine has the same rule (hostlib/engine/style.zig); hostlib/test/styles.txt holds both
	## to one table.
	keeps_style : Str, Str -> Bool
	keeps_style = |name, value| Css.keeps(name, value)

	## The close tag of an HTML element. A void element (for example `input`) has none.
	close_tag : Str -> Str
	close_tag = |tag| View.close_in(Html, tag)

	## The close tag of an element of namespace `ns`. An HTML void element has none.
	close_in : [Html, Svg, Math], Str -> Str
	close_in = |ns, tag| if (View.is_void_in(ns, tag)) "" else "</${View.tag_of(tag)}>"

	## Whether `tag` in namespace `ns` is a void element (no children, no end tag): by its
	## ASCII-lowercased name, in HTML only. The engine has the same rule (compile.zig `isVoid`),
	## and hostlib/test/markup.txt holds both to one table.
	is_void_in : [Html, Svg, Math], Str -> Bool
	is_void_in = |ns, tag| ns == Html and is_void(tag.with_ascii_lowercased())

	## Whether the HTML parser reads the text of an HTML element `tag` as raw text: `style`
	## and `script`, by the ASCII-lowercased name. Their text is printed as it is, with no
	## escapes. In SVG and MathML they are not raw text (`render` escapes their text).
	is_raw_text : Str -> Bool
	is_raw_text = |tag| {
		name = tag.with_ascii_lowercased()
		name == "style" or name == "script"
	}

	## The namespace of an element `tag` in a place of namespace `ns`: `svg` is SVG, `math`
	## MathML, any other the place's (runtime.js `build`, compile.zig `nsOf`).
	ns_of : Str, [Html, Svg, Math] -> [Html, Svg, Math]
	ns_of = |tag, ns|
		match tag {
			"svg" => Svg
			"math" => Math
			_ => ns
		}

	## The namespace of the children of an element `tag` of namespace `ns`: HTML again in SVG's
	## `foreignObject`, `desc` and `title` and MathML's `mi`, `mo`, `mn`, `ms` and `mtext`.
	kids_ns : [Html, Svg, Math], Str -> [Html, Svg, Math]
	kids_ns = |ns, tag|
		match (ns, tag) {
			(Svg, "foreignObject") | (Svg, "desc") | (Svg, "title") => Html
			(Math, "mi") | (Math, "mo") | (Math, "mn") | (Math, "ms") | (Math, "mtext") => Html
			_ => ns
		}

	## Whether raw text `text` would end its element `tag`, or in a `script` start a comment
	## that hides the end tag: `</` and the element's name in any case, or `<!--` in a
	## `script`. Such a text is not written (compile.zig `endsRaw`).
	ends_raw : Str, Str -> Bool
	ends_raw = |tag, raw| {
		low = raw.with_ascii_lowercased()
		name = tag.with_ascii_lowercased()
		low.contains("</${name}") or (name == "script" and low.contains("<!--"))
	}

	## The text of a raw text element `tag` from the texts of its children, as they are: a
	## child's text is left out when it would end the element with the text before it.
	raw_join : Str, List(Str) -> Str
	raw_join = |tag, texts|
		texts.fold(
			"",
			|acc, t| {
				joined = Str.concat(acc, t)
				if (View.ends_raw(tag, joined)) acc else joined
			},
		)

	## The env entry of the item with key `k` at position `i`: `i`, or the index into the
	## source list of an indexed key "\u(01)<index> <key>" (an `{#each}` over a derived
	## index list, docs/TEMPLATES_DESIGN.md 5.12; the hosts read it the same way).
	item_at : Str, U64 -> U64
	item_at = |k, i|
		if k.starts_with("\u(01)") {
			match k.drop_prefix("\u(01)").split_first(" ") {
				Ok({ before, after: _ }) => U64.from_str(before) ?? i
				Err(NotFound) => i
			}
		} else {
			i
		}

	## Escape text for an HTML text node.
	escape_text : Str -> Str
	escape_text = |t| t.replace_each("&", "&amp;").replace_each("<", "&lt;").replace_each(">", "&gt;")

	## The page form of a form field's value (JF1; the web host keeps its DOM so). A textarea
	## has its value as its text (SSR1; HTML 4.10.11): escaped, and with one more line feed
	## when it starts with a line break, which the HTML parser drops (SSR2; 13.2.6.4.7, and
	## 13.2.3.5 makes a CR one). A select has none: its option of that value is `selected`
	## (SSR3, `View.option_attrs`). Neither element has a `value` attribute.
	page_field : Str, List([Pair(Str, Str), Bare(Str), Style(Str, Str)]) -> { attrs : List([Pair(Str, Str), Bare(Str), Style(Str, Str)]), text : [NoText, Text(Str)], pick : [NoPick, Pick(Str)] }
	page_field = |tag, rattrs| {
		value = rattrs.fold(
			Err(None),
			|acc, r| match r {
				Pair("value", v) => Ok(v)
				_ => acc
			},
		)
		rest = rattrs.drop_if(
			|r| match r {
				Pair("value", _) => Bool.True
				_ => Bool.False
			},
		)
		match (tag, value) {
			("textarea", Ok(v)) => {
				lead = if (v.starts_with("\n") or v.starts_with("\r")) "\n" else ""
				{ attrs: rest, text: Text("${lead}${View.escape_text(v)}"), pick: NoPick }
			}
			("select", Ok(v)) => { attrs: rest, text: NoText, pick: Pick(v) }
			_ => { attrs: rattrs, text: NoText, pick: NoPick }
		}
	}

	## An option's attributes in a select whose value is `pick`: `selected` when its value
	## equals it. An option's value is its `value` attribute, else its text with ASCII
	## whitespace stripped and collapsed (HTML 4.10.10); `text` gives that text.
	option_attrs : List([Pair(Str, Str), Bare(Str), Style(Str, Str)]), [NoPick, Pick(Str)], ({} -> Str) -> List([Pair(Str, Str), Bare(Str), Style(Str, Str)])
	option_attrs = |rattrs, pick, text_of_option|
		match pick {
			NoPick => rattrs
			Pick(v) => {
				own = rattrs.fold(
					Err(None),
					|acc, r| match r {
						Pair("value", o) => Ok(o)
						_ => acc
					},
				)
				value = own ?? View.collapse_space(text_of_option({}))
				if (value == v and !rattrs.contains(Bare("selected"))) rattrs.append(Bare("selected")) else rattrs
			}
		}

	## A text with ASCII whitespace stripped and collapsed to single spaces.
	collapse_space : Str -> Str
	collapse_space = |t| {
		words = t.replace_each("\t", " ").replace_each("\n", " ").replace_each("\r", " ").replace_each("\u(C)", " ").split_on(" ")
		Str.join_with(words.keep_if(|w| w != ""), " ")
	}
}

# The HTML parser puts each run of rows of a `table` in one `tbody` (docs
# 11.9). A row is a `tr`, or a slot whose part is a `tr`. Blank text and
# subscriptions after a row stay in its `tbody`.
table_rows : List(View(s)) -> List(View(s))
table_rows = |cs| {
	st = cs.fold(
		{ out: [], run: [] },
		|acc, c|
			if is_row(c) or (!acc.run.is_empty() and is_blank(c)) {
				{ out: acc.out, run: acc.run.append(c) }
			} else {
				{ out: flush_rows(acc.out, acc.run).append(c), run: [] }
			},
	)
	flush_rows(st.out, st.run)
}

flush_rows : List(View(s)), List(View(s)) -> List(View(s))
flush_rows = |out, run| if (run.is_empty()) out else out.append(El("tbody", [], run))

is_row : View(s) -> Bool
is_row = |node|
	match node {
		El(t, _, _) => t == "tr"
		# The part of a slot can be a slot too: an `each` of `show` rows.
		Each(_, c) | EachBy(_, _, _, c) | Show(_, c) | Keyed(_, c) | Gate(_, c) => is_row(c)
		_ => Bool.False
	}

# The derive of `computed`: `old` is the value it holds (`Err(None)` before the first call).
derive_of : (s -> k), (k -> View(s)), Try(k, [None]) -> View(s) where [k.is_eq : k, k -> Bool]
derive_of = |f, child, old|
	Derive(
		|m, _, _| {
			v = f(m)
			match old {
				Ok(o) if o == v => Err(Same)
				_ => Ok((child(v), derive_of(f, child, Ok(v))))
			}
		},
	)

# A task node: a subscription of kind "task" whose handler starts the task.
# No new `View` variant, so lifting, lowering and rendering it cost no code.
task_node : Str, Str, (Io(s) => Try({}, [Canceled, ..e])) -> View(s)
task_node = |name, key, task!|
	Sub(
		"task",
		"${name} ${key}",
		On(
			"task",
			0,
			With(
				|s, _, _, _, ctx| {
					ctx.run!(task!)
					s
				},
			),
		),
	)

is_blank : View(s) -> Bool
is_blank = |node|
	match node {
		Text(t) => t.trim() == ""
		Sub(_, _, _) => Bool.True
		_ => Bool.False
	}

# ---- static backend ----

# Each hole kind is called at one place, so its dispatch code is not
# repeated (docs/BOINK_SIGNALS.md, 8.4): the holes of a node are
# listed first, then called in one `map`.
# `law`: mark await parts (`render_in`). `urls`: a page (the web's static render and the law of
# the hosts that load one): leave out what `View.refuses` names, and print form fields in their
# page form (`View.page_field`). `ns`: the namespace of the node's place. `pick`: the value of
# the select the node is in (an option that has it is `selected`). An HTML void element has no
# children; the text of an HTML raw text element is as it is (`render_raw`), without a text
# that would end it.
render_at : View(s), s, List(U64), Bool, Bool, [Html, Svg, Math], [NoPick, Pick(Str)] -> Str
render_at = |node, model, env, law, urls, ns, pick| {
	texts = holes_of(node).map(|h| h(model, env, 0))
	text = texts.first() ?? ""
	match node {
		Text(t) => View.escape_text(t)
		TextOf(_) => View.escape_text(text)
		El(tag, attrs, cs) => {
			own = View.ns_of(tag, ns)
			kids = View.kids_ns(own, tag)
			all = resolve(attrs, texts)
			field = if (urls and own == Html) View.page_field(tag, all) else { attrs: all, text: NoText, pick: NoPick }
			# An option group passes its select's value on to its options.
			kid_pick = if (tag == "optgroup") pick else field.pick
			inner =
				match field.text {
					Text(t) => t
					NoText =>
						if View.is_void_in(own, tag) {
							""
						} else if own == Html and View.is_raw_text(tag) {
							View.raw_join(tag, cs.map(|c| render_raw(c, model, env, law, urls, kids)))
						} else {
							cs.fold("", |acc, c| Str.concat(acc, render_at(c, model, env, law, urls, kids, kid_pick)))
						}
				}
			rattrs = if (tag == "option") View.option_attrs(field.attrs, pick, |_| plain_text(cs, model, env)) else field.attrs
			"${View.open_tag(tag, if (urls) without_refused(View.tag_of(tag), rattrs) else rattrs)}${inner}${View.close_in(own, tag)}"
		}
		Each(keys, item) | EachBy(_, keys, _, item) =>
		# The accumulator is a plain string, so each concat appends in place.
			keys(model, env, 0).fold_with_index("", |out, k, i| Str.concat(out, render_at(item, model, env.append(View.item_at(k, i)), law, urls, ns, pick)))
		Show(_, c) => if (text != "") render_at(c, model, env, law, urls, ns, pick) else ""
		Switch(_, _, branch) => render_at(branch(text), model, env, law, urls, ns, pick)
		Keyed(_, c) | Gate(_, c) => render_at(c, model, env, law, urls, ns, pick)
		Sub(_, _, _) => ""
		# From nothing: the first call of a derive always gives its child.
		Derive(g) =>
			match g(model, env, 0) {
				Ok((c, _)) => render_at(c, model, env, law, urls, ns, pick)
				Err(_) => ""
			}
		# The pending part (as Svelte SSR); in law mode between the bytes 2 and 3.
		Await(_, p, _) => if (law) "\u(2)${render_at(p, model, env, law, urls, ns, pick)}\u(3)" else render_at(p, model, env, law, urls, ns, pick)
	}
}

# The text of an option's children: its value when it has no `value` attribute.
plain_text : List(View(s)), s, List(U64) -> Str
plain_text = |cs, model, env|
	cs.fold(
		"",
		|acc, c|
			match c {
				Text(t) => Str.concat(acc, t)
				TextOf(h) => Str.concat(acc, h(model, env, 0))
				El(_, _, inner) => Str.concat(acc, plain_text(inner, model, env))
				_ => acc
			},
	)

# A child of a raw text element (`style`, `script`): its text as it is, since the HTML
# parser reads raw text with no character references (the engine writes templates so too).
render_raw : View(s), s, List(U64), Bool, Bool, [Html, Svg, Math] -> Str
render_raw = |node, model, env, law, urls, ns|
	match node {
		Text(t) => t
		TextOf(h) => h(model, env, 0)
		_ => render_at(node, model, env, law, urls, ns, NoPick)
	}

# The holes of a node, in order (a flag is a text hole).
holes_of : View(s) -> List(Out.Text(s))
holes_of = |node|
	match node {
		TextOf(h) | Switch(_, h, _) | Show(h, _) => [h]
		El(_, attrs, _) =>
			attrs.fold(
				[],
				|ts, a|
					match a {
						Hole(_, _, h) => ts.append(h)
						_ => ts
					},
			)
		_ => []
	}

# The attributes of an element with the values of its holes, in the order of `holes_of`.
resolve : List(Attr(s)), List(Str) -> List([Pair(Str, Str), Bare(Str), Style(Str, Str)])
resolve = |attrs, texts| {
	start = { out: [], t: 0 }
	attrs.fold(
		start,
		|st, a|
			match a {
				Static(n, v) => { ..st, out: st.out.append(Pair(n, v)) }
				Hole(k, n, _) => {
					v = texts.get(st.t) ?? ""
					out =
						if k == 13 {
							if (v != "") st.out.append(Bare(n)) else st.out
						} else if k == 14 {
							st.out.append(Style(n, v))
						} else {
							st.out.append(Pair(n, v))
						}
					{ out, t: st.t + 1 }
				}
				On(_, _, _) | RemoveIf(_, _) | OnList(_, _) | Select(_) => st
			},
	).out
}

# Attributes without those `View.refuses` names.
without_refused : Str, List([Pair(Str, Str), Bare(Str), Style(Str, Str)]) -> List([Pair(Str, Str), Bare(Str), Style(Str, Str)])
without_refused = |tag, rattrs|
	rattrs.keep_if(
		|r|
			match r {
				Pair(n, v) => !View.refuses(tag, n, v)
				Bare(n) => !View.refuses(tag, n, "")
				Style(_, _) => Bool.True
			},
	)

# Whether `v` is a `javascript:` URL, as the URL parser of a browser reads it.
is_script_url : Str -> Bool
is_script_url = |v| {
	url = Str.to_utf8(v.with_ascii_lowercased()).keep_if(|b| b != 9 and b != 10 and b != 13)
	start = url.find_first_index(|b| b > 32) ?? 0
	url.sublist({ start, len: 11 }) == Str.to_utf8("javascript:")
}

# Whether an element with the tag `tag` is an SVG animation that can write a link's URL: `animate`
# or `set`, in any case, also with a prefix (`createElementNS` makes a `set` of `x:set`).
is_animation : Str -> Bool
is_animation = |tag| {
	local = tag.with_ascii_lowercased().split_on(":").last() ?? ""
	local == "animate" or local == "set"
}

# Whether `name` is an event handler's attribute: `on` and a letter, in any case.
is_handler : Str -> Bool
is_handler = |name|
	match name.with_ascii_lowercased().to_utf8() {
		['o', 'n', c, ..] => c >= 'a' and c <= 'z'
		_ => Bool.False
	}

# Whether a name has a control of U+0080 to U+009F: the bytes C2 80 to C2 9F.
has_c1 : List(U8) -> Bool
has_c1 = |b| b.contains(0xC2) and b.fold({ last: 0.U8, found: Bool.False }, |st, c| { last: c, found: st.found or (st.last == 0xC2 and c < 0xA0) }).found

escape_attr : Str -> Str
escape_attr = |t| View.escape_text(t).replace_each("\"", "&quot;")

is_void : Str -> Bool
is_void = |tag| ["area", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"].contains(tag)

expect View.render(View.el("p", [Static("class", "a")], [View.text("x < y & \"z\"")]), {}) == "<p class=\"a\">x &lt; y &amp; \"z\"</p>"

expect View.render(View.el("div", [], [View.el("style", [], [View.text("a > b { content: \"<&>\" }")]), View.el("p", [], [View.text("a > b")])]), {}) == "<div><style>a > b { content: \"<&>\" }</style><p>a &gt; b</p></div>"

expect View.render(View.el("input", [Hole(11, "value", View.str_fn(|m| m)), Hole(13, "checked", View.flag_fn(|_| Bool.True))], []), "a\"b") == "<input value=\"a&quot;b\" checked>"

# JF1, SSR1 and SSR2: a textarea's value is its escaped text, with one more line feed when it
# starts with a line break; no `value` attribute. A native host's render (`render_in`) keeps it.
expect {
	ta = View.el("textarea", [Static("id", "t"), Hole(12, "value", View.str_fn(|m| m))], [])
	View.render(ta, "a<b>&</textarea>") == "<textarea id=\"t\">a&lt;b&gt;&amp;&lt;/textarea&gt;</textarea>"
		and View.render(ta, "\nx") == "<textarea id=\"t\">\n\nx</textarea>"
		and View.render(ta, "\rx") == "<textarea id=\"t\">\n\rx</textarea>"
		and View.render(ta, "") == "<textarea id=\"t\"></textarea>"
		and View.render_in(ta, "a", [], Bool.False) == "<textarea id=\"t\" value=\"a\"></textarea>"
}

# SSR3: a select's value is the `selected` of its options of that value (the `value` attribute,
# else the text stripped and collapsed), also in an option group; none when no option has it.
expect {
	opt = |v| View.el("option", [Static("value", v)], [View.text(v)])
	sel = View.el("select", [Hole(12, "value", View.str_fn(|m| m))], [opt("a"), View.el("optgroup", [], [opt("b")]), View.el("option", [], [View.text("  c \n d ")])])
	View.render(sel, "b") == "<select><option value=\"a\">a</option><optgroup><option value=\"b\" selected>b</option></optgroup><option>  c \n d </option></select>"
		and View.render(sel, "c d") == "<select><option value=\"a\">a</option><optgroup><option value=\"b\">b</option></optgroup><option selected>  c \n d </option></select>"
		and View.render(sel, "z") == "<select><option value=\"a\">a</option><optgroup><option value=\"b\">b</option></optgroup><option>  c \n d </option></select>"
}

# A page has no `javascript:` URL, from a static attribute, a hole or a property;
# `render_in` (the law of a native host) keeps it.
expect {
	view = View.el("a", [Static("href", "javascript:a"), Hole(11, "title", View.str_fn(|m| m))], [View.el("img", [Hole(12, "src", View.str_fn(|m| m))], [])])
	View.render(view, " Java\tScript:x")
		== "<a title=\" Java\tScript:x\"><img></a>"
		and View.render_law(view, "javascript:x", [])
			== "<a title=\"javascript:x\"><img></a>"
		and View.render_in(view, "javascript:x", [], Bool.True) == "<a href=\"javascript:a\" title=\"javascript:x\"><img src=\"javascript:x\"></a>"
		and View.render(view, "/x") == "<a title=\"/x\"><img src=\"/x\"></a>"
}

# No text is an event handler, from a static attribute, a hole, a property or a flag;
# `render_in` keeps it.
expect {
	view = View.el("b", [Static("onClick", "a"), Hole(11, "ONCLICK", View.str_fn(|m| m)), Hole(12, "onerror", View.str_fn(|m| m)), Hole(13, "onload", View.flag_fn(|_| Bool.True)), Static("on-click", "a")], [])
	View.render(view, "x")
		== "<b on-click=\"a\"></b>"
		and View.render_in(view, "x", [], Bool.True) == "<b onClick=\"a\" ONCLICK=\"x\" onerror=\"x\" onload on-click=\"a\"></b>"
}

expect {
	view = View.el("div", [Hole(14, "color", View.str_fn(|m| m.c)), Hole(14, "width", View.str_fn(|_| "1px"))], [View.show(|m| m.on, View.text("on"))])
	View.render(view, { c: "red", on: Bool.False }) == "<div style=\"color: red; width: 1px\"></div>"
}

expect {
	row = View.el("tr", [], [View.el("td", [], [View.text_of(|m| m)])])
	view = View.el("table", [], [View.el("caption", [], []), View.text(" "), row, View.text(" "), View.show(|_| Bool.True, row), View.el("tfoot", [], [])])
	View.render(view, "x") == "<table><caption></caption> <tbody><tr><td>x</td></tr> <tr><td>x</td></tr></tbody><tfoot></tfoot></table>"
}

# `node` has no HTML rule: the rows of a `table` node get no `tbody`.
expect {
	row = View.el("tr", [], [View.el("td", [], [View.text_of(|m| m)])])
	View.render(View.node("table", [], [row]), "x") == "<table><tr><td>x</td></tr></table>"
}

# `switch_on` picks the branch of the value's place in `cases`; a missing value shows nothing.
expect {
	view : View({ page : [Home, About, Gone] })
	view = View.switch_on(
		|m| m.page,
		[Home, About],
		|p| match p {
			Home => View.text("home")
			About => View.text("about")
			Gone => View.text("gone")
		},
	)
	View.render(view, { page: About }) == "about" and View.render(view, { page: Home }) == "home" and View.render(view, { page: Gone }) == ""
}

# The static render of a derive is its child as of the model, from nothing.
expect {
	d : View(Str)
	d = Derive(|m, _, _| Ok((View.text("${m}!"), View.text(""))))
	View.render(View.el("p", [], [d]), "a") == "<p>a!</p>"
}

# `computed`: the static render is the child of the value; the derive gives `Same` for an equal value.
expect {
	view : View({ a : U64, b : Str })
	view = View.computed(|m| m.a // 2, |h| View.text_of(|_| h.to_str()))
	same = match view {
		Derive(g) =>
			match g({ a: 4, b: "x" }, [], 0) {
				Ok((_, Derive(next))) =>
					match (next({ a: 5, b: "y" }, [], 0), next({ a: 6, b: "y" }, [], 0)) {
						(Err(Same), Ok(_)) => Bool.True
						_ => Bool.False
					}
				_ => Bool.False
			}
		_ => Bool.False
	}
	View.render(View.el("p", [], [view]), { a: 7, b: "" }) == "<p>3</p>" and same
}
