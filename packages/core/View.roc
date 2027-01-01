# The shape of `refuses` is adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
import Out
import Attr
import Css
import Ctx
import Io
import Js
import Lazy
import Lens
import Loaded
import Stored
import Writer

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
	## for both: each variant costs code in each lift (docs 7.2). Kind 2 is unused.
	## Kind 3 (`Lift.each_lazy`, WN): a lazy each. The host owns the window and mounts only
	## the rows at places `[start, end)` of the list it shows, plus the row that holds the
	## focus. The watched hole is its header: the length, the edge keys and the key at the
	## pinned place (`Lift.lazy_header`). Its part is a carrier, not an element:
	## `El(options, [], parts)`, the options the static text "<initial> <overscan> <stripe>
	## <flags>" (`Lazy.options`), the parts the handler of the rows in view when it has one
	## (`Sub("range", "", On(...))`, its event `Lazy.data`), then the item. Both holes read
	## three env entries after those of the each: `start`, `end` and `pin` (the pinned place
	## + 1, or 0); without them the keys give every place. The keys hole gives the indexed
	## keys (`item_at`) of the places `[start, end)` and of the pinned place, in place order.
	## Its static meaning is places `[0, initial)`; in law mode every place, marked for
	## `render_ranged`. A kind, not a variant of its own: each variant costs code in each
	## lift and match over a view, in every app (docs 7.2).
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
	## block platform use "every", "window", "key", "port", "media". Kind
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

	## `await` with a delay (`{#await}` `delay={ms}`, docs/TEMPLATES_DESIGN.md 4.3): in the first
	## `ms(model)` milliseconds after a start the await shows what it showed before (nothing
	## on its first mount, the previous part on a restart), and a settle in that time shows
	## its part at once. Else the pending part shows at `ms` and stays at least `ms`. The
	## delay is read at each start. A server render, and the render that starts the app,
	## show the pending part at once. A host without the delayed await runs it as `await`.
	await_delayed : (s -> U64), (s -> Str), (Str, Io({}) => Try(v, [Canceled, ..e])), View(s), (v -> View(s)), ([Canceled, ..e] -> View(s)) -> View(s)
	await_delayed = |ms, key, task!, pending, then, catch|
		View.await(|s| View.delay_key(ms(s), key(s)), |k, io| task!(View.undelay(k), io), pending, then, catch)

	## The key text of a delayed await (RT14): byte 4, the delay in decimal, byte 4, the key
	## (`compile.DELAY_MARK`). The engine reads the delay at a start and compares the key only.
	delay_key : U64, Str -> Str
	delay_key = |ms, key| "\u(4)${ms.to_str()}\u(4)${key}"

	## The key of a key text, without the delay of `delay_key`.
	undelay : Str -> Str
	undelay = |k|
		if (k.starts_with("\u(4)"))
			match k.drop_prefix("\u(4)").split_first("\u(4)") {
				Ok({ before: _, after }) => after
				Err(_) => k
			}
		else
			k

	## The static render at an env, for a settled part (its render closure). `law`: an
	## await part is printed between the bytes 2 and 3 (the law check masks it).
	render_in : View(s), s, List(U64), Bool -> Str
	render_in = |view, model, env, law| render_at(view, model, env, { law, urls: Bool.False, marks: Bool.False, depth: 0 }, Html, NoPick)

	## `render_in` in law mode, without the attributes `refuses` names: the page as the web
	## host and `TestHost` have it. The native hosts load no page, so they keep them.
	render_law : View(s), s, List(U64) -> Str
	render_law = |view, model, env| render_at(view, model, env, law_mode, Html, NoPick)

	## `render_law` over the hosts' ranges: the rows of each lazy each are those at places
	## `[start, end)` of its list and at the pinned place (`pin` - 1; 0: none), one range for
	## each lazy each of the page in document order (a lazy each in a row that is not mounted
	## has none). The law of a host with lazy eaches (TestHost, a check host).
	render_ranged : View(s), s, List(U64), List(View.Rows) -> Str
	render_ranged = |view, model, env, ranges| View.ranged(render_law(view, model, env), ranges)

	## The places of a lazy each that a host mounts: `[start, end)`, and the pinned place
	## `pin` - 1 (0: none).
	Rows : { start : U64, end : U64, pin : U64 }

	## A page in law mode (`render_law`, `render_in`) with the rows of its lazy eaches cut to
	## `ranges` (`render_ranged`). The marks go.
	ranged : Str, List(View.Rows) -> Str
	ranged = |page, ranges| {
		var $out = []
		var $k = 0
		# For each open lazy each: its range ("dropped" when it is in a row that is cut),
		# the places seen, whether the row at hand is kept.
		var $open = []
		for b in page.to_utf8() {
			if b == 0x16 {
				none = { start: 0, end: 0, pin: 0 }
				if $open.all(|f| f.keep) {
					$open = $open.append({ r: ranges.get($k) ?? none, at: 0, keep: Bool.False })
					$k = $k + 1
				} else {
					$open = $open.append({ r: none, at: 0, keep: Bool.False })
				}
			} else if b == 0x17 {
				match $open.last() {
					Ok(f) => {
						keep = (f.at >= f.r.start and f.at < f.r.end) or f.at + 1 == f.r.pin
						$open = $open.drop_last(1).append({ r: f.r, at: f.at + 1, keep })
					}
					Err(_) => {}
				}
			} else if b == 0x18 {
				$open = $open.drop_last(1)
			} else if $open.all(|f| f.keep) {
				$out = $out.append(b)
			}
		}
		Str.from_utf8_lossy($out)
	}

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

	## The node of a load, for L3 (docs/LOAD_DESIGN.md 3.7): keep the entry of the load that
	## `of` gives loaded while the node is mounted. `lens` is the place of the cache in the model,
	## the cache that `of` reads: `View.load(users, |m| m.users.entry(m.user_id).from(get_user!))`.
	## The node looks at its entry at its mount, at a new key, at an `invalidate`, a `recheck` or a
	## `remove` of it, and at a sweep (3.5); it loads when the entry is due (3.4). Nodes of one key
	## share one load. A key that waits (`entry_try` with an `Err`) loads nothing.
	##
	## The load is a task of the app's root (`Ctx.root`): it ends and lands in the cache also when
	## the node goes first. In the view of an `each` item, the lens starts at the item, so the
	## load ends with its item: put the node in the parent, or use a template. It shows nothing.
	load : Lens(s, Loaded(k, a, [Canceled, ..e])), (s -> Loaded.Load(k, a, [Canceled, ..e])) -> View(s) where [k.is_eq : k, k -> Bool]
	load = |lens, of|
		Switch(
			2,
			|s, _, _| of(s).marker(),
			|_| Sub(
				"task",
				"load",
				On(
					"task",
					0,
					With(
						|s, _, _, _, ctx| {
							l = of(s)
							key = l.key
							load! = l.load!
							ctx.root().run!(|io| (Writer.load(key, load!))(io.effects(), Writer.of(io, 0, lens)))
							s
						},
					),
				),
			),
		)

	## Keep the value at `lens` in `stored` for as long as this node is mounted:
	## - at mount, read it: a stored value replaces the model's, a missing one keeps the
	##   model's (the model's initial value is the default); nothing is written at mount;
	## - after each change of the value (`==`), store it. A value that came from the store (the
	##   read, another tab) is stored back as the same bytes: a write that changes nothing;
	## - when another tab or process changes the key, put its value in the model; when it
	##   removes the key, report `Removed` (the model keeps its value);
	## - a read or write error goes to `on_problem` (`Stored.describe` words it).
	##
	## One node of the model-syncing family (`View.title`, `View.leave`; the template element
	## `<boink:persist stored={...} bind:value={...} onproblem={...} />` lowers to this call:
	## `View.persist(stored, <lens of the bind path>, <the onproblem handler as a function of the
	## problem and the model>)`). It shows nothing. Replies only (`Ctx`): it runs where tasks
	## do not (the web without JSPI).
	##
	## How: a derive of the value whose child (a new one at each change, mounted again by the
	## host) is the task node `persist N`, N the number of the change: its handler reads at
	## number 0 and stores after, and the `storage` subscription beside it (`Stored.sub_arg`).
	## The task node is the host's start at mount and at each change; both run replies only, so
	## nothing here waits.
	persist : Stored(a), Lens(s, a), (Stored.Problem, s -> s) -> View(s) where [a.is_eq : a, a -> Bool]
	persist = |st, lens, on_problem| persist_derive(st, lens, on_problem, Err(None), 0)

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

	## A view with no state, at any state type: the form that `{@render e}` of a template
	## gives to a plain `View({})` value. Elements, texts, static attributes, holes and
	## blocks stay; a hole reads `{}` and the env of its block. A handler, a subscription
	## and a task go: a dropped handler becomes the static attribute
	## `on<event> left out: {@render} has no state`, whose name has a space, so every
	## printer and host leaves it out. A `Gate` is its child, an `Await` its pending part
	## (its task does not run), and a `Sub` an empty text. A `script` element (tag in any ASCII
	## case) with its children goes: an empty `template` with the static attribute
	## `script left out: {@render} does not take a script` takes its place, which every printer
	## and host leaves out as the dropped handler, with the same "refused" line in a check build.
	stateless : View({}) -> View(s)
	stateless = |plain| stateless_walk(plain, |_| {}, 0)

	## The value form of a template place: what `{@render e}` writes, in generated code.
	## `read` reads the names of `e` as a hole does (model, env, depth) and gives the key;
	## `build` gives the plain view. An equal key (`==`) to the one the node holds gives
	## `Err(Same)`, and `build` does not run. Else the child is `stateless` of `build`, and
	## the next derive holds the new key. The static meaning is the child of the first key.
	value : (s, List(U64), U64 -> k), (s, List(U64), U64 -> View({})) -> View(s) where [k.is_eq : k, k -> Bool]
	value = |read, build| value_of(read, build, Err(None))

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
	## print of its tree (HTML for the views of the `Html` frontend), with no hydration
	## markers: the plain print. The render law compares a live tree with it.
	render : View(s), s -> Str
	render = |view, model| render_at(view, model, [], plain_mode, Html, NoPick)

	## The leave guard of a view: while it is mounted and `f(model)` is true, leaving asks
	## first. `holds` is the finest part of the URL whose change counts as leaving: `Path`
	## (a change of the path), `Query` (of the path or the query) or `Fragment` (any change).
	## An in-app navigation that changes a held part is held (`Router.Nav`'s `held`) until
	## the app calls `Router.proceed!` or `Router.stay!`; a tab close or reload asks through
	## the browser, and a desktop window close with the platform's dialog. It is
	## `<boink:leave when={...} holds={...} />` of a template, and it writes nothing. The
	## host counts the mounted guards of each level (a subscription of kind `leave` whose
	## argument is the level: `0`, `1`, `2`), so no Roc runs on a navigation.
	leave : [Path, Query, Fragment], (s -> Bool) -> View(s)
	leave = |holds, f| {
		level = match holds {
			Path => "0"
			Query => "1"
			Fragment => "2"
		}
		Show(View.flag_fn(f), Sub("leave", level, On("leave", 0, Pure(|s, _, _, _| s))))
	}

	## The title node of a view: the title of the window, or of the document in a browser.
	## The last one mounted shows; when it goes, the one before it shows again. With none
	## mounted the host keeps its own title. A change of `f(model)` replaces the title.
	## It is `<boink:title>` of a template, and it writes nothing.
	title : (s -> Str) -> View(s)
	title = |f| Switch(0, View.str_fn(f), |txt| Sub("title", txt, On("title", 0, Pure(|s, _, _, _| s))))

	## The title that a page shows (`View.title`), as a server's shell puts it in `<title>`:
	## the text of the last title node in document order, `""` with none. The text is plain:
	## escape it in HTML. An `{#await}` shows its pending part, as the page a server sends.
	title_of : View(s), s -> Str
	title_of = |view, model|
		found_at(view, model, []).fold(
			"",
			|last, found|
				match found {
					Title(t) => t
					Tag(_, _) => last
				},
		)

	## Tags for the `<head>` of a static render: `meta` and `link` elements, whose attributes
	## may be holes. It is `<boink:head>` of a template. A page (`render`, `render_page`) has
	## nothing of it, not the element and no markers: `head_of` gives the tags. boink leaves it
	## out of the app that a browser runs, so use it only in a view that a server renders.
	## The template writes a `Show` around it as `head([Show(f, head(...))])`, so that the
	## `Show` has no markers in a page either.
	head : List(View(s)) -> View(s)
	head = |tags| El("boink:head", [], tags)

	## The tags of the `head` nodes of a view, as a server puts them in the `<head>` of its
	## shell: each on its own line, attribute values escaped, with `data-boink-head` so that
	## boink's router can tell them from the shell's own. The last one wins for the same
	## `name` or `property` of a `meta`, and for `rel="canonical"` of a `link`. Another
	## element is left out. An `{#await}` shows its pending part, as `title_of` does.
	head_of : View(s), s -> Str
	head_of = |view, model| {
		tags = found_at(view, model, []).join_map(
			|found|
				match found {
					Tag(tag, env) => [head_tag(tag, model, env)]
					Title(_) => []
				},
		)
		# From the last: a tag whose key is already taken lost.
		tags.fold_rev(
			{ keys: [], out: "" },
			|t, acc|
				if t.key != "" and acc.keys.contains(t.key) {
					acc
				} else {
					{ keys: acc.keys.append(t.key), out: "${t.html}\n${acc.out}" }
				},
		).out
	}

	## The page a server sends (`Html.render`), with hydration markers: `render` with the
	## nodes of each region between its markers (`region`, M9). `render` is the plain print.
	render_page : View(s), s -> Str
	render_page = |view, model| render_at(view, model, [], page_mode, Html, NoPick)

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
	keeps_style = |name, val| Css.keeps(name, val)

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
	## child's text is left out when it would end the element with the text before it. With
	## a hole among them (`holed`) they are one text hole (docs/BOINK_SPECS.md, "Raw text"), so
	## their joined text is left out whole when it would end the element.
	raw_join : Str, List(Str), Bool -> Str
	raw_join = |tag, texts, holed|
		if holed {
			joined = Str.join_with(texts, "")
			if (View.ends_raw(tag, joined)) "" else joined
		} else {
			texts.fold(
				"",
				|acc, t| {
					joined = Str.concat(acc, t)
					if (View.ends_raw(tag, joined)) acc else joined
				},
			)
		}

	## The rule of the children of a raw text element `tag` (`style`, `script`, by the name
	## only), docs/BOINK_SPECS.md, "Raw text" (RX1): text only, so any other child (an element,
	## a slot) stops the render (the engine refuses its template). Whether they are one text
	## hole: two or more, with a hole among them.
	raw_hole : Str, List(View(s)) -> Bool
	raw_hole = |tag, cs|
		if cs.all(|c| is_text_child(c)) {
			cs.len() > 1 and cs.any(is_text_of)
		} else {
			crash "View: a ${tag} element takes text children only (text, text_of): the HTML parser reads its content as one text"
		}

	## Whether the HTML parser reads the content of an HTML element `tag` as text (HTML 13.1.2,
	## 13.2.6.4.7): a comment there is text, so `region` writes no markers in it. The raw text
	## elements (`is_raw_text`), the RCDATA ones (`textarea`, `title`), and the other elements
	## the parser reads as RAWTEXT or PLAINTEXT. `noscript` is among them because a browser
	## parses a page with scripting on, and then its content is RAWTEXT.
	text_only : Str -> Bool
	text_only = |tag| View.is_raw_text(tag) or ["textarea", "title", "xmp", "iframe", "noembed", "noframes", "noscript", "plaintext"].contains(tag.with_ascii_lowercased())

	## The nodes of a region (an `each`'s items, a `show`'s part, a `switch`'s branch, an
	## `await`'s part) in the
	## page a server sends (`render_page`, M9): between `<!--boink:KIND-->` and `<!--/boink:KIND-->`,
	## so hydration knows where they start and end (runtime.js `hydrateFrom`). The markers nest
	## as the regions do. Model text cannot write one: `escape_text` and `escape_attr` escape
	## `<` and `>`. With `marks` false (the law, the native renders, text-only content) it is
	## `inner` as it is.
	region : Str, Str, Bool -> Str
	region = |kind, inner, marks| if (marks) "<!--boink:${kind}-->${inner}<!--/boink:${kind}-->" else inner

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
		field_value = rattrs.fold(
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
		match (tag, field_value) {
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
				opt_value = own ?? View.collapse_space(text_of_option({}))
				if (opt_value == v and !rattrs.contains(Bare("selected"))) rattrs.append(Bare("selected")) else rattrs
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

# The walk of `stateless`. `w` carries the state type through each level: a walk whose type
# variable is only in its result is refused as polymorphic recursion (Roc 12-16).
stateless_walk : View({}), (s -> {}), U64 -> View(s)
stateless_walk = |node, w, depth|
	match node {
		Text(t) => Text(t)
		TextOf(h) => TextOf(|_, env, d| h({}, env, d))
		# Data adds no tags to the head of a page.
		El("boink:head", _, _) => Text("")
		El(tag, attrs, cs) =>
			if depth >= max_depth {
				# The cap of the engine: an empty copy of the element stops the walk here; every printer and
				# host leaves it out (a check build tells it), as the engine does for an element nested deeper than 512.
				El(tag, [], [])
			} else if is_script(tag) {
				# A script from data does not run: an empty inert template with the static attribute of the dropped element.
				El("template", [Static("script left out: {@render} does not take a script", "")], [])
			} else {
				El(tag, attrs.map(stateless_attr), cs.map(|c| stateless_walk(c, w, depth + 1)))
			}
		Each(k, c) => Each(|_, env, d| k({}, env, d), stateless_walk(c, w, depth))
		EachBy(n, k, h, c) => EachBy(n, |_, env, d| k({}, env, d), |_, env, d| h({}, env, d), stateless_walk(c, w, depth))
		Show(f, c) => Show(|_, env, d| f({}, env, d), stateless_walk(c, w, depth))
		Switch(n, k, br) => Switch(n, |_, env, d| k({}, env, d), |key| stateless_walk(br(key), w, depth))
		Keyed(key, c) => Keyed(key, stateless_walk(c, w, depth))
		Gate(_, c) => stateless_walk(c, w, depth)
		Sub(_, _, _) => Text("")
		Derive(g) =>
			Derive(
				|_, env, d|
					match g({}, env, d) {
						Ok((c, nx)) => Ok((stateless_walk(c, w, 0), stateless_walk(nx, w, 0)))
						Err(Same) => Err(Same)
					},
			)
		Await(_, p, _) => stateless_walk(p, w, depth)
	}

# A `script` tag, ASCII case ignored.
is_script : Str -> Bool
is_script = |tag| tag.with_ascii_lowercased() == "script"

# A handler becomes the static attribute of the dropped handler.
stateless_attr : Attr({}) -> Attr(s)
stateless_attr = |a|
	match a {
		Static(n, v) => Static(n, v)
		Hole(k, n, h) => Hole(k, n, |_, env, d| h({}, env, d))
		On(e, _, _) => Static("on${e} left out: {@render} has no state", "")
		RemoveIf(e, _) => Static("on${e} left out: {@render} has no state", "")
		OnList(e, _) => Static("on${e} left out: {@render} has no state", "")
		Select(e) => Static("on${e} left out: {@render} has no state", "")
	}

# The derive of `value`: `old` is the key it holds (`Err(None)` before the first call).
value_of : (s, List(U64), U64 -> k), (s, List(U64), U64 -> View({})), Try(k, [None]) -> View(s) where [k.is_eq : k, k -> Bool]
value_of = |read, build, old|
	Derive(
		|m, env, d| {
			v = read(m, env, d)
			match old {
				Ok(o) if o == v => Err(Same)
				_ => Ok((View.stateless(build(m, env, d)), value_of(read, build, Ok(v))))
			}
		},
	)

# The derive of `persist`: `n` is the generation of the child it gives next (0 at mount).
persist_derive : Stored(a), Lens(s, a), (Stored.Problem, s -> s), Try(a, [None]), U64 -> View(s) where [a.is_eq : a, a -> Bool]
persist_derive = |st, lens, on_problem, old, n|
	Derive(
		|m, _, _| {
			v = lens.read(m)
			match old {
				Ok(o) if o == v => Err(Same)
				_ => Ok((persist_node(st, lens, on_problem, n), persist_derive(st, lens, on_problem, Ok(v), n + 1)))
			}
		},
	)

# The child of generation `n`: two subscriptions in one view, an `each` of two items whose
# item is a switch on the item's place: place 0 is the task node `persist n` (its handler reads
# the key at generation 0, else stores the value) and place 1 the subscription to other tabs'
# changes of the key. The derive gives a new child (so the host mounts it again, and the task
# node starts again) at each change of the value. A node of a view has one root, and only a
# handler writes (an await's start has the empty write set), hence the two items.
persist_node : Stored(a), Lens(s, a), (Stored.Problem, s -> s), U64 -> View(s)
persist_node = |st, lens, on_problem, n|
	Each(
		|_, _, _| ["0", "1"],
		Switch(
			0,
			|_, env, _| (env.last() ?? 0).to_str(),
			|place|
				if place == "0" {
					Sub(
						"task",
						"persist ${n.to_str()}",
						On(
							"task",
							0,
							With(
								|m, _, _, _, ctx| {
									if n == 0 {
										ctx.load!(
											st,
											|r|
												|m2|
													match r {
														Ok(v) => lens.modify(m2, |_| v)
														Err(Missing) => m2
														Err(Invalid(why)) => on_problem(Invalid(why), m2)
														Err(Failed(why)) => on_problem(Failed(why), m2)
													},
										)
									} else {
										ctx.store!(
											st,
											lens.read(m),
											|r|
												|m2|
													match r {
														Ok({}) => m2
														Err(Quota) => on_problem(Quota, m2)
														Err(Unencodable(why)) => on_problem(Unencodable(why), m2)
														Err(Failed(why)) => on_problem(Failed(why), m2)
													},
										)
									}
									m
								},
							),
						),
					)
				} else {
					Sub(
						"storage",
						Stored.sub_arg(st),
						On(
							"storage",
							0,
							With(
								|m, _, _, _, ctx| {
									ctx.load!(
										st,
										|r|
											|m2|
												match r {
													Ok(v) => lens.modify(m2, |_| v)
													Err(Missing) => on_problem(Removed, m2)
													Err(Invalid(why)) => on_problem(Invalid(why), m2)
													Err(Failed(why)) => on_problem(Failed(why), m2)
												},
									)
									m
								},
							),
						),
					)
				},
		),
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

# How `render_at` prints: `law` marks await parts for the render law, `urls` prints a page (no
# refused attributes, form fields in their page form), `marks` writes the region markers.
# `depth`: the elements around the node, from the root or from the last view value (the engine's count).
Mode : { law : Bool, urls : Bool, marks : Bool, depth : U64 }

# The element nesting that the engine and the browser keep (`MAX_DEPTH` of hostlib/engine/compile.zig).
max_depth : U64
max_depth = 512

# The law of the hosts that load a page (`View.render_law`).
law_mode : Mode
law_mode = { law: Bool.True, urls: Bool.True, marks: Bool.False, depth: 0 }

# The page a server sends (`View.render_page`, `Html.render`).
page_mode : Mode
page_mode = { law: Bool.False, urls: Bool.True, marks: Bool.True, depth: 0 }

# The plain print (`View.render`).
plain_mode : Mode
plain_mode = { law: Bool.False, urls: Bool.True, marks: Bool.False, depth: 0 }

# Each hole kind is called at one place, so its dispatch code is not
# repeated (docs/BOINK_SIGNALS.md, 8.4): the holes of a node are
# listed first, then called in one `map`.
# `mode.law`: mark await parts (`render_in`). `mode.urls`: a page (the web's static render and the law of
# the hosts that load one): leave out what `View.refuses` names, and print form fields in their
# page form (`View.page_field`). `ns`: the namespace of the node's place. `pick`: the value of
# the select the node is in (an option that has it is `selected`). An HTML void element has no
# children; the text of an HTML raw text element is as it is (`render_raw`), without a text
# that would end it. `mode.marks`: a region here writes its markers (`View.render_page` only;
# `region`).
render_at : View(s), s, List(U64), Mode, [Html, Svg, Math], [NoPick, Pick(Str)] -> Str
render_at = |node, model, env, mode, ns, pick| {
	texts = holes_of(node).map(|h| h(model, env, 0))
	text = texts.first() ?? ""
	match node {
		Text(t) => View.escape_text(t)
		TextOf(_) => View.escape_text(text)
		El(_, _, _) if (mode.depth >= max_depth) => {
			# Left out, as the engine does (the check host tells it at the mount: a `dbg` here would warn in every optimized server build).
			""
		}
		# `<boink:head>`: no part of a page. The render law prints it: a host has its elements.
		El("boink:head", _, _) if (!mode.law) => ""
		El(tag, attrs, cs) => {
			own = View.ns_of(tag, ns)
			kids = View.kids_ns(own, tag)
			# The stop of a child that is not text, in any namespace (`raw_hole`).
			holed = View.is_raw_text(tag) and View.raw_hole(tag, cs)
			all = resolve(attrs, texts)
			field = if (mode.urls and own == Html) View.page_field(tag, all) else { attrs: all, text: NoText, pick: NoPick }
			# An option group passes its select's value on to its options.
			kid_pick = if (tag == "optgroup") pick else field.pick
			# The parser reads a comment in the text of these elements as text: no markers there.
			kid_marks = mode.marks and !(own == Html and View.text_only(tag))
			inner =
				match field.text {
					Text(t) => t
					NoText =>
						if View.is_void_in(own, tag) {
							""
						} else if own == Html and View.is_raw_text(tag) {
							View.raw_join(tag, cs.map(|c| render_raw(c, model, env, { ..mode, depth: mode.depth + 1 }, kids)), holed)
						} else {
							cs.fold("", |acc, c| Str.concat(acc, render_at(c, model, env, { ..mode, marks: kid_marks, depth: mode.depth + 1 }, kids, kid_pick)))
						}
				}
			rattrs = if (tag == "option") View.option_attrs(field.attrs, pick, |_| plain_text(cs, model, env)) else field.attrs
			"${View.open_tag(tag, if (mode.urls) without_refused(View.tag_of(tag), rattrs) else rattrs)}${inner}${View.close_in(own, tag)}"
		}
		# A lazy each. Law mode: every place, the lazy each between the bytes 0x16 and 0x18 and
		# each row after a byte 0x17 (`View.ranged` keeps the rows of the host's ranges). Else
		# places `[0, initial)`.
		EachBy(3, keys, _, El(o, _, parts)) => {
			item = parts.last() ?? Text("")
			rows = |e| keys(model, e, 0).fold_with_index("", |out, k, i| Str.concat(if (mode.law) Str.concat(out, "\u(17)") else out, render_at(item, model, env.append(View.item_at(k, i)), mode, ns, pick)))
			if (mode.law) "\u(16)${rows(env)}\u(18)" else View.region("each", rows(env.concat([0, Lazy.numbers(o).initial, 0])), mode.marks)
		}
		Each(keys, item) | EachBy(_, keys, _, item) =>
		# The accumulator is a plain string, so each concat appends in place.
			View.region("each", keys(model, env, 0).fold_with_index("", |out, k, i| Str.concat(out, render_at(item, model, env.append(View.item_at(k, i)), mode, ns, pick))), mode.marks)
		Show(_, c) => View.region("show", if (text != "") render_at(c, model, env, mode, ns, pick) else "", mode.marks)
		Switch(_, _, branch) => View.region("switch", render_at(branch(text), model, env, mode, ns, pick), mode.marks)
		Keyed(_, c) | Gate(_, c) => render_at(c, model, env, mode, ns, pick)
		Sub("note", _, Hole(_, _, f)) => if (mode.law and mode.urls) "\u(6)${f(model, env, 0)}\u(7)" else ""
		Sub(_, _, _) => ""
		# From nothing: the first call of a derive always gives its child.
		Derive(g) =>
			match g(model, env, 0) {
				Ok((c, _)) => render_at(c, model, env, { ..mode, depth: 0 }, ns, pick)
				Err(_) => ""
			}
		# The pending part (as Svelte SSR); in law mode between the bytes 2 and 3, in the page
		# render between its region markers.
		Await(_, p, _) => {
			part = render_at(p, model, env, mode, ns, pick)
			if (mode.law) "\u(2)${part}\u(3)" else View.region("await", part, mode.marks)
		}
	}
}

# The title nodes and the head tags of a view in document order (`View.title_of`,
# `View.head_of`): the same walk as `render_at`, so the title of an await is the one of its
# pending part. Only those two call it, so an app that asks for neither has none of it.
found_at : View(s), s, List(U64) -> List([Title(Str), Tag(View(s), List(U64))])
found_at = |node, model, env| {
	text = holes_of(node).map(|h| h(model, env, 0)).first() ?? ""
	match node {
		# A tag of the head, or a block around tags (a `Show` there is in a `head` of its own).
		El("boink:head", _, cs) =>
			cs.join_map(
				|c|
					match c {
						El("meta", _, _) | El("link", _, _) => [Tag(c, env)]
						_ => found_at(c, model, env)
					},
			)
		El(_, _, cs) => cs.join_map(|c| found_at(c, model, env))
		EachBy(3, keys, _, El(o, _, parts)) => keys(model, env.concat([0, Lazy.numbers(o).initial, 0]), 0).fold_with_index([], |out, k, i| out.concat(found_at(parts.last() ?? Text(""), model, env.append(View.item_at(k, i)))))
		Each(keys, item) | EachBy(_, keys, _, item) => keys(model, env, 0).fold_with_index([], |out, k, i| out.concat(found_at(item, model, env.append(View.item_at(k, i)))))
		Show(_, c) => if (text != "") found_at(c, model, env) else []
		Switch(_, _, branch) => found_at(branch(text), model, env)
		Keyed(_, c) | Gate(_, c) => found_at(c, model, env)
		Sub(kind, arg, _) => if (kind == "title") [Title(arg)] else []
		Derive(g) =>
			match g(model, env, 0) {
				Ok((c, _)) => found_at(c, model, env)
				Err(_) => []
			}
		Await(_, p, _) => found_at(p, model, env)
		_ => []
	}
}

# One `meta` or `link` of the head, printed as a page prints it, and the key under which a
# later tag replaces it ("": none does).
head_tag : View(s), s, List(U64) -> { key : Str, html : Str }
head_tag = |node, model, env| {
	match node {
		El(tag, attrs, _) => {
			rattrs = resolve(attrs, holes_of(node).map(|h| h(model, env, 0)))
			value = |name|
				rattrs.fold(
					"",
					|found, r|
						match r {
							Pair(n, v) => if (n.with_ascii_lowercased() == name) v else found
							_ => found
						},
				)
			name = value("name")
			property = value("property")
			key =
				if tag == "link" {
					if (value("rel").with_ascii_lowercased() == "canonical") "canonical" else ""
				} else if name != "" {
					"name ${name.with_ascii_lowercased()}"
				} else if property != "" {
					"property ${property}"
				} else {
					""
				}
			{ key, html: View.open_tag(tag, without_refused(tag, rattrs).append(Bare("data-boink-head"))) }
		}
		_ => { key: "", html: "" }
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

is_text_of : View(s) -> Bool
is_text_of = |node|
	match node {
		TextOf(_) => Bool.True
		_ => Bool.False
	}

is_text_child : View(s) -> Bool
is_text_child = |node|
	match node {
		Text(_) | TextOf(_) => Bool.True
		_ => Bool.False
	}

# A child of a raw text element (`style`, `script`): its text as it is, since the HTML
# parser reads raw text with no character references (the engine writes templates so too).
render_raw : View(s), s, List(U64), Mode, [Html, Svg, Math] -> Str
render_raw = |node, model, env, mode, ns|
	match node {
		Text(t) => t
		TextOf(h) => h(model, env, 0)
		_ => render_at(node, model, env, { ..mode, marks: Bool.False }, ns, NoPick)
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
						} else if k == 15 {
							# A media hole (`bind:paused`): state of the player, not markup.
							st.out
						} else if n.starts_with(".") {
							# A value of a custom element (`Js`).
							name = n.drop_prefix(".")
							match Js.attribute(v) {
								Value(text) => st.out.append(Pair(name, text))
								Present => st.out.append(Bare(name))
								Absent => st.out
							}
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

# RT14: the key text of a delayed await, and its key.
expect View.undelay(View.delay_key(150, "k/1")) == "k/1"
expect View.undelay("k") == "k"

expect View.render(View.el("p", [Static("class", "a")], [View.text("x < y & \"z\"")]), {}) == "<p class=\"a\">x &lt; y &amp; \"z\"</p>"

expect View.render(View.el("div", [], [View.el("style", [], [View.text("a > b { content: \"<&>\" }")]), View.el("p", [], [View.text("a > b")])]), {}) == "<div><style>a > b { content: \"<&>\" }</style><p>a &gt; b</p></div>"

expect View.render(View.el("input", [Hole(11, "value", View.str_fn(|m| m)), Hole(13, "checked", View.flag_fn(|_| Bool.True))], []), "a\"b") == "<input value=\"a&quot;b\" checked>"

# A media hole (kind 15, `bind:time`) writes no attribute.
expect View.render(View.el("video", [Static("src", "a.webm"), Hole(15, "time", View.str_fn(|_| "2"))], []), {}) == "<video src=\"a.webm\"></video>"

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

# A value of a custom element is an attribute of a page when it is a text, a number or `True`.
expect {
	view = View.el("x-e", [Hole(11, ".help-text", View.str_fn(|m| Js.text(m))), Hole(11, ".n", View.str_fn(|_| "3")), Hole(11, ".on", View.str_fn(|_| Js.flag(Bool.True))), Hole(11, ".off", View.str_fn(|_| Js.flag(Bool.False))), Hole(11, ".items", View.str_fn(|_| Js.json([1.U8]))), Hole(11, ".href", View.str_fn(|m| Js.json(m)))], [])
	View.render(view, "a\"b") == "<x-e help-text=\"a&quot;b\" n=\"3\" on href=\"a&quot;b\"></x-e>"
		and View.render(view, "javascript:x") == "<x-e help-text=\"javascript:x\" n=\"3\" on></x-e>"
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

# M9: the page render marks each region (an `each`, a `show`, a `switch`), nested regions
# inside, an empty one too; the law and the other renders are as before.
expect {
	cell = View.el("i", [], [View.text_of(|_| "c")])
	row = View.el("li", [], [Each(|_, _, _| ["a", "b"], cell)])
	view = View.el("ul", [], [Each(|m, _, _| m.rows, row), View.show(|m| m.on, View.text("on")), View.switch(|_| "k", |k| View.text(k))])
	View.render_page(view, { rows: ["x"], on: Bool.False })
		== "<ul><!--boink:each--><li><!--boink:each--><i>c</i><i>c</i><!--/boink:each--></li><!--/boink:each--><!--boink:show--><!--/boink:show--><!--boink:switch-->k<!--/boink:switch--></ul>"
		and View.render_page(view, { rows: [], on: Bool.True }) == "<ul><!--boink:each--><!--/boink:each--><!--boink:show-->on<!--/boink:show--><!--boink:switch-->k<!--/boink:switch--></ul>"
		and View.render(view, { rows: ["x"], on: Bool.False }) == "<ul><li><i>c</i><i>c</i></li>k</ul>"
		and View.render_law(view, { rows: ["x"], on: Bool.False }, []) == "<ul><li><i>c</i><i>c</i></li>k</ul>"
		and View.render_in(view, { rows: ["x"], on: Bool.False }, [], Bool.False) == "<ul><li><i>c</i><i>c</i></li>k</ul>"
}

# FM14: a note (a "note" subscription that boink writes in the view of a form) shows only in the
# web's render law, between the bytes 6 and 7.
expect {
	view = View.el("p", [], [View.text("a"), Sub("note", "", Hole(0, "", View.str_fn(|n| "x${n}")))])
	View.render_law(view, "3", []) == "<p>a\u(6)x3\u(7)</p>"
		and View.render(view, "3") == "<p>a</p>"
		and View.render_page(view, "3") == "<p>a</p>"
		and View.render_in(view, "3", [], Bool.True) == "<p>a</p>"
}

# M9: an await's part (the pending part on a server) is a region too; the law keeps its bytes 2
# and 3, and the plain print has neither.
expect {
	view = View.el("p", [], [View.await(|_| "k", |_, _| Ok("done"), View.el("i", [], [View.text("wait")]), |t| View.text(t), |_| View.text("no"))])
	View.render_page(view, {}) == "<p><!--boink:await--><i>wait</i><!--/boink:await--></p>"
		and View.render(view, {}) == "<p><i>wait</i></p>"
		and View.render_law(view, {}, []) == "<p>\u(2)<i>wait</i>\u(3)</p>"
}

# M9: the rows of a table's list go in the tbody with their markers; the options of a select
# have theirs; no markers in an element whose content the parser reads as text (RCDATA; a
# slot in a raw text element stops the view since RX1); model text cannot write a marker.
expect {
	row = View.el("tr", [], [View.el("td", [], [View.text_of(|m| m)])])
	opt = View.el("option", [], [View.text_of(|m| m)])
	text = View.text_of(|m| m)
	view = View.el("div", [], [View.el("table", [], [Each(|_, _, _| ["a"], row)]), View.el("select", [], [Each(|_, _, _| ["a"], opt)]), View.el("title", [], [View.show(|_| Bool.True, text)]), View.el("p", [Hole(11, "title", View.str_fn(|m| m))], [View.show(|_| Bool.True, text)])])
	View.render_page(view, "<!--/boink:each-->")
		== "<div><table><tbody><!--boink:each--><tr><td>&lt;!--/boink:each--&gt;</td></tr><!--/boink:each--></tbody></table><select><!--boink:each--><option>&lt;!--/boink:each--&gt;</option><!--/boink:each--></select><title>&lt;!--/boink:each--&gt;</title><p title=\"&lt;!--/boink:each--&gt;\"><!--boink:show-->&lt;!--/boink:each--&gt;<!--/boink:show--></p></div>"
}

# RX1: with a hole among the text children of a raw text element, their joined text is left
# out whole when it would end the element (they are one text hole); static text alone leaves
# out the one text. In SVG the text is escaped and kept.
expect {
	css = View.el("STYLE", [], [View.text(".x { color: "), View.text_of(|c| c), View.text_of(|c| if (c == "red") "" else ";"), View.text(" }")])
	View.render(css, "red") == "<STYLE>.x { color: red }</STYLE>"
		and View.render(css, "</style><b>") == "<STYLE></STYLE>"
		and View.render(View.el("style", [], [View.text("a"), View.text("</style>"), View.text("b")]), "") == "<style>ab</style>"
		and View.render(View.el("svg", [], [View.el("style", [], [View.text("a<"), View.text_of(|c| c)])]), "</style>") == "<svg><style>a&lt;&lt;/style&gt;</style></svg>"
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

# `View.stateless`: a handler becomes the static attribute of the dropped handler, which a
# page does not print; text, a static attribute and a hole stay, a hole reads `{}`.
expect {
	plain : View({})
	plain = View.el("p", [Static("id", "a"), On("click", 0, Pure(|_, _, _, _| {})), Hole(11, "title", View.str_fn(|_| "t"))], [View.text("x"), View.text_of(|_| "h")])
	node : View(Str)
	node = View.stateless(plain)
	kept = match node {
		El("p", [Static("id", "a"), Static("onclick left out: {@render} has no state", ""), Hole(11, "title", _)], [Text("x"), TextOf(_)]) => Bool.True
		_ => Bool.False
	}
	kept and View.render(node, "state") == "<p id=\"a\" title=\"t\">xh</p>"
}

# `View.stateless`: a script element (any case) and its children go, an inert template takes its place; another view is not changed.
expect {
	plain : View({})
	plain = View.el("div", [], [View.el("SCRIPT", [], [View.text("alert(1)")]), View.el("p", [], [View.text("x")])])
	node : View(Str)
	node = View.stateless(plain)
	root : View(Str)
	root = View.stateless(View.el("script", [Static("src", "x.js")], []))
	View.render(node, "s") == "<div><template></template><p>x</p></div>"
		and View.render(root, "s") == "<template></template>"
		and View.render(plain, {}) == "<div><SCRIPT>alert(1)</SCRIPT><p>x</p></div>"
}

# `View.stateless`: blocks stay (a show reads `{}`), a gate is its child, a subscription is empty text.
expect {
	plain : View({})
	plain = View.el("div", [], [Show(|_, _, _| "1", View.text("a")), Show(|_, _, _| "", View.text("b")), Gate(|_, _, _, _, _| [], View.text("g")), Sub("every", "1", On("tick", 0, Pure(|_, _, _, _| {})))])
	node : View(Str)
	node = View.stateless(plain)
	shown = match node {
		El("div", [], [Show(_, _), Show(_, _), Text("g"), Text("")]) => Bool.True
		_ => Bool.False
	}
	shown and View.render(node, "state") == "<div>ag</div>"
}

# `View.value`: a new key builds the child (stateless); an equal key is `Same` and `build` does not run.
expect {
	build : Str, List(U64), U64 -> View({})
	build = |m, _, _| if (m == "cd") crash "build ran" else View.el("p", [On("click", 0, Pure(|_, _, _, _| {}))], [View.text(m)])
	node : View(Str)
	node = View.value(|m, _, _| m.count_utf8_bytes(), build)
	match node {
		Derive(g) =>
			match g("ab", [], 0) {
				Ok((child, Derive(next))) => {
					# "cd" has the key of "ab": `build` (it crashes on "cd") does not run.
					same = match next("cd", [], 0) {
						Err(Same) => Bool.True
						Ok(_) => Bool.False
					}
					other = match next("xyz", [], 0) {
						Ok(_) => Bool.True
						Err(Same) => Bool.False
					}
					View.render(child, "") == "<p>ab</p>" and same and other
				}
				_ => Bool.False
			}
		_ => Bool.False
	}
}

# A chain of `n` nested `i` elements.
chain_of : U64 -> View({})
chain_of = |n| if (n == 0) View.text("x") else View.el("i", [], [chain_of(n - 1)])

# `render_at` keeps 512 nested elements and leaves out the 513th with its children (the cap of the engine);
# the page of a view value counts its own levels, so a value 512 deep fits at any place.
expect {
	r512 = View.render(chain_of(512), {})
	r513 = View.render(chain_of(513), {})
	r1000 = View.render(chain_of(1000), {})
	inner : View(Str)
	inner = View.value(|_, _, _| 0, |_, _, _| chain_of(512))
	nested = View.el("p", [], [View.el("p", [], [inner])])
	fits = View.render(nested, "s")
	opens = |str| str.split_on("<i>").len() - 1
	opens(r512) == 512 and r512.contains("x")
		and opens(r513) == 512 and !r513.contains("x")
		and opens(r1000) == 512 and r1000.ends_with("</i>")
		and opens(fits) == 512 and fits.contains("x")
}
