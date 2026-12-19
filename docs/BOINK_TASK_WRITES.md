# Boink: task write sets from the place where the task starts, and `{#await}`

Status: design, revision 2, 2026-11-26. No source is changed. It answers the `X-hold` row of `docs/BOINK_CONSOLIDATE.md` (consolidate doc) section 6.2. Revision 1 was accepted with the defaults of its Q1, Q2, Q3, Q5 and Q6 (user, 2026-11-26). Revision 2 makes the write set per write, not per task (its Q4, decided the other way), adds the root writer as a first-class escape hatch (3.6), and adds promises to templates (section 4). Sketch: `.tmp/task-writes/sketch.roc`.

Evidence labels: [source] read in the named file at path:line; [checked] `roc check` passed on the sketch; [inferred] reasoning, not checked or measured.

## 1. The problem

| # | Line |
|---|---|
| 1 | A task is direct-style code: it gets an `Io(s)` and writes with `io.write!(\|s\| ...)`, an opaque `s -> s` (`packages/core/Io.roc:83`) |
| 2 | A task at the root writes "all": the engine cannot see into the function (writes doc 3.5) |
| 3 | The planned fix, `writes="..."` on `<boink:effect>`, is a promise that only the check host checks (consolidate doc 4.2) |
| 4 | Reading the task body "when it is in the same module" is rejected: a module boundary is not a rule for what is checked |
| 5 | Goal: each write wakes only the fields it writes, known from construction, for full tasks (loops, retries, parallel work, timers), in plain direct style |

### 1.1 What the code already does

| Fact | Where |
|---|---|
| A handler under a lens gets `Ctx(a)`. `Ctx.zoom` lifts its replies and its task writes with the zoom of the lens, so a task it starts gets `Io(a)` and can only make an `a -> a` | [source] `packages/core/Ctx.roc:227-237` (`zoom`), `:239-248` (`lift_send`, `lift_reply`), `:251-266` (`start!`) |
| `Io.focus` narrows an `Io` by a lens. Its `write!` passes the mode through, so a mode tag survives any later `focus`, `restrict` or child start | [source] `Io.roc:129-139` (`focus`), `:260-270` (`restrict`) |
| A task keeps one write set from its start to its end: `Reply.deps`, taken from `E.ACT_DEPS` when the task is made | [source] `platforms/web/host/host.zig:480-487`, `:531` |
| `ACT_DEPS` is the label scope of the handler (`Handler.reply`) or, for a task node, the scope of the node | [source] `hostlib/engine/engine.zig:1330-1332`, `hostlib/engine/compile.zig:1151` |
| Each task write is one host call with a mode (0 now, 1 at scope end, 2 read). The host applies it with the task's set, then `writeMask(deps)` and a refresh | [source] `host.zig:814-840` (`roc_access`), `:1080-1095` (`applyReply`) |
| boink puts no label scope around a template handler or task node, so a template task writes all | [source] `docs/TEMPLATES_DESIGN.md:467`, `:471` |
| `Io` has no operation that changes the view. Its kinds are HTTP, time, stdio, files, processes, clipboard, notifications, sockets, model access and task control | [source] `Io.roc:333-349` (`allowed`) |

So most of the mechanism exists. The gaps: the set is per task, L3 scope labels are not tied to the lens, and templates do not use it.

## 2. Directions

| Direction | How it works | Write set source | Sound in templates | Sound in L3 | User code | Size cost | Cannot express | Verdict |
|---|---|---|---|---|---|---|---|---|
| A. Task at a place (lens and labels) | The start site is under a place. The task gets `Io(part)` from `Ctx.zoom`; the host keeps the place's set | The place, fixed at the start | Yes: boink makes the lens and the labels from one path | Promise: label and lens are written apart (`boink check` L1, L2) | `clock! : Io(I64) => ...` | 0 B engine [inferred] | A write narrower than the place | Take, as the one-writer case of C |
| B. Record place: one `Io` of several paths | `Io({ hits, busy, error })` | Union of the paths, for every write | Yes | Promise | `io.write!(\|s\| { ..s, busy: Bool.False })` | One record lens per site [inferred] | Per-write sets: a write of `busy` wakes `hits` readers | Revision 1. Replaced by C (the user wants per-write sets) |
| C. One writer per field, groups for one write of several fields | The task gets a record of writers; each writer is an `Io` with a fixed set id; a group writer writes several fields in one write | Each writer's set id, fixed at mount | Yes: boink makes each writer's lens and set from one path list | Promise (L3 builds writers by index) | `w.busy.write!(\|_\| Bool.False)` | 4 closures per writer per start; `Io` helpers per field type, shared by the app [inferred] | Nothing found: one-field writes and one-refresh multi-field writes are both there | Take (section 3) |
| D. Typed write set in `Io` | A phantom place type: `Io(s, [Hits, Busy])` | The type | Yes | Yes | Every signature with `Io`, `Ctx`, `View` gets a second variable | 0 B [inferred]; every signature changes | Labels as strings; Roc has no macros | Reject: a new framework type in every user signature (writes doc 10) |
| E. Model-only side effects | Other effects give values to the task and never change what a hole reads | - | Already true | Already true | - | 0 | - | A property, not a mechanism. Holes are functions of the model, so focus, scroll, dialogs and the URL cannot make a set unsound. The URL comes back through a subscription handler with its own set [source] `docs/TEMPLATES_DESIGN.md:264`; `Ctx.roc:20-22` |
| F. boink's view of the start site | boink derives the sets from the start site (`ctx.at(...)`), never from the task body | The start site | Yes | n/a | As C | As C | As C | Take: the template side of C |
| G. `writes=` on `<boink:effect>` | A promise; the check host verifies after each task write | User text | No (a promise) | n/a | `writes="results"` | Check host only | - | Replace with F |
| H. boink reads the task body | Statically read the `io.write!` calls | Body analysis | Only in the same module | n/a | Unchanged | boink code | Anything across modules | Rejected by the user |
| I. Names on lenses | `lens.named("hits")`; each write reports its lens's name | The lens | Yes | Yes | Unchanged | 14.9 KB in L3 TodoMVC [source] writes doc 3.1 | - | Rejected in W2 for size |
| J. Diff the fields after each write | The record lens compares each field before and after (`==`) | Run time | Yes | Yes | As B | O(field size) per write, `is_eq` on every field type | - | Reject: run time cost, and not by construction |
| K. Batch all writes of a turn | The host refreshes once at the task's next wait, with the union of the writes | Each writer | Yes | Promise | As C, with no groups | Engine only [inferred] | - | Reject: it breaks host rule R7 (a write that frees its own block cancels the task at that write) [source] `host.zig:715-716` |
| L. Requests as data (outbox) | roc-signals `design.md:2587-2632` | The site | Yes | Yes | Reducers and outboxes | - | Plain tasks | Rejected by the user |

## 3. Recommended design: writers

### 3.1 The rule

| Rule | Text |
|---|---|
| R1 | A task gets an effects `Io({})` and one writer per name of its place. It gets no other `Io`, so by its types it can write only through its writers. `Io({})` reads and writes nothing of the model |
| R2 | A writer is a `Writer(T)` (core type module, user decision 1 after Y0b), made by `Writer.of(io, k, lens)` over `Io.writer_access` and tagged with its index `k`. Its methods: `write!`, `defer!`, `read!`, `when!`. The host maps the index to a `u32` set id (H1), fixed when the handler or node is compiled. Every write through the writer has that set, and nothing else |
| R3 | A group writer names several paths. It gives an `Io` of the record of those paths. One write through it is one host call and one refresh, and its set is the union of its paths, made at compile time (`joinSets` once, not per write) |
| R4 | One path gives `io : Io({})` and one `Writer(T)` (`clock! : Io({}), Writer(I64) => ...`), the same form as several writers; there is no `Io(T)` task form (user decision 2 after Y0b) |
| R5 | A child task is started on `io` (`io.run!`, `Task.all!`) and writes through the writers it captures, with their sets: the host gives a child its parent's writer list. No narrowed writer until a `Writer.focus` is needed (Y0b.3). A narrower `Io` never makes a wider set |
| R6 | The root model is a writer too: `model` in `ctx.at(...)` gives `w.model : Io(Model)`, and each write through it is "all" for that write only. `ctx.run!` with no `.at` is the same with `model` as the only writer. Both are legal and listed by `boink explain` (3.6) |
| R7 | The same mechanism serves a task that a handler starts (an async handler, X2b), a task node (`<boink:effect>`, `Html.effect_at`), and their replies (`.after!`, `Http`'s `.task`): each carries its writer list, and the host keeps it with the task |

R1 to R7 do not depend on where the task's code lives. boink reads the start site, never the task.

### 3.2 Template syntax

| Form | Meaning |
|---|---|
| `ctx.at(p)` | One writer: the task gets `(io, w)` with `w : Writer(T)` of path `p` (a model path, or an item path in `{#each}`), R4 |
| `ctx.at(p1, p2)` | Several writers: the task gets `(io, w)`, `io : Io({})`, `w : { n1 : Writer(T1), n2 : Writer(T2) }`; `nk` is the last field name of `pk` |
| `ctx.at(hits: search.results, ...)` | A name for a path (revision 1 Q2) |
| `ctx.at(..., start: (busy, error))` | A group writer `start : Writer({ busy : Bool, error : Str })` |
| `ctx.at(..., model)` | The root writer `model : Writer(Model)` (3.6). `model` is already the template name of the whole model (`model = ...`, `docs/TEMPLATES_DESIGN.md` 4.5) |
| `ctx.at(...).run!(\|io, w\| t)`, `.latest!(k, \|io, w\| t)`, `.first!(k, \|io, w\| t)` | Start a task with these writers |
| `ctx.at(p).debounce!(k, ms, f)` | Write `f` of the path (or of one group) `ms` ms after the last call with the key `k`: `.latest!(k, Writer.late(ms, f))` |
| `<boink:effect key={e} on={\|_, ctx\| ctx.at(...).run!(...)} />` | A keyed task node; with no `key`, it runs while mounted. It replaces `<boink:task>` |
| A path the task only reads (`ctx.at(presses, reached)`) | A writer that is never written costs no wake (revision 1 Q3 default, now free) |

| boink check | Message |
|---|---|
| Two paths of one group overlap (`start: (feed, feed.items)`) | PLACE: overlapping paths |
| Two writers get one name, or a name is `io` | PLACE: name clash, with the `name: path` hint |
| A path is not a model or item path | the existing UNKNOWN NAME |

What boink writes for `ctx.at(hits, busy, error, start: (busy, error))`: the generated wrapper `boink_search!` in the sketch [checked]. It builds `effects(io)` and the record of writers from the root `Io`; the root `Io` stays in generated code, so the user's task never sees it. Each writer is `Io.focus` with its index (the sketch's `writer` stands in for it, without the index). A one-path writer uses the existing `boink_over_<field>` lens, so a list grows in place.

### 3.3 Engine, and H1 set ids

| Part | Change |
|---|---|
| Writer list of a handler or node | Tokens `>path` among the handler's labels (after the event; those of the first act of the event, whose acts start their tasks with one list) or leading a task node's `b` (before its name and key, which may hold any text), one token per writer, in index order. A group is one token with `+`: `>busy+error`. `compile.zig` makes one set id per token when the template compiles (a group is one set of its paths, made as a handler's labels are: no `joinSets`) and keeps the list in `Handler.reply` or `Sub.deps` |
| `Io`, `Writer` | A writer's `write!` and `defer!` add its tag to the mode: `mode + 256 * (k + 1)` for writer index `k` from 0 (Y0.6 row 7). Tag 0 (no writer) is the task's own set. The one stored function of a `Writer` is `Io.writer_access(io, k, lens)` (`Io`'s fields are hidden outside `Io.roc`); no new `Io` field. `Io.effects(io)` drops writes with no host call (Y0.6 row 6) |
| Host per task | The task keeps one `u64` as today (`Reply.deps`, `Info.writes`): a set id, or the value of its writer list (where it starts in a `u32` table + 1, in bits 32 and up). The list value is the empty own set for `writeMask`, so the hosts keep it as an opaque value; a child task keeps its parent's |
| Host per write | `roc_access(mode, f)`: `tag = mode >> 8`; set id = `Compiler.writerSet(task set, tag)`: writer `tag - 1` of the list, or the task's own set for tag 0; `DEPS = writeMask(set)`; `applyReply` as today. One shift and one load more than today; no join, no string |
| Defer | `w.busy.defer!(...)` keeps its writer's set id with the deferred write (`E_DEFER`), as `deps` today [source] `host.zig:828-831` |
| Desktop, DVUI | The same mode rule in their `access` (`platforms/dvui/host/engine/engine.zig:338-343` keeps `actWrites` today) [inferred] |

Cost per write against today [inferred, measured in Y0]: the same host call, plus `mode >> 8` and one table load. A write wakes fewer holes: the search's `busy` writes stop calling the `hits` readers. Size: the engine table and the token branch [inferred +150 to +300 B web host]. Roc side: one `Io` record (4 closures) per writer per task start, and the `Io` helpers per field type (`Io(Bool)`, `Io(Str)`), shared across the app, so fewer instances than revision 1's record places [inferred].

### 3.4 L3 API

| Name | Type | Note |
|---|---|---|
| `Html.effect` | `(s -> Str), (Str, Io(s) => Try({}, [Canceled, ..e])) -> View(s)` | As in X1. One writer: the place around it (`Html.focus(lens, Html.scope(labels, ...))`) |
| `Html.effect_at` | `(s -> Str), Str, Lens(s, a), (Str, Io(a) => Try({}, [Canceled, ..e])) -> View(s)` | One writer from a lens and its labels. Body: `View.switch(key, \|k\| Html.focus(lens, Html.scope(labels, Html.task("", \|io\| task!(k, io)))))` [checked] |
| Several writers | A task node whose `b` starts with the tokens `">hits >busy >error >busy+error "`, or a handler `.writes(">hits >busy >error >busy+error")`, and `\|k, io\| search!(k, Io.effects(io), { hits: Writer.of(io, 0, hits_l), ... })` (`examples/writers/app.roc`) | The index and the label are written apart: a promise (Q2). Same engine path as templates |

### 3.5 Examples

The task code is in `.tmp/task-writes/sketch.roc` (section "revision 2"), with the wrappers boink would write; `roc check` passed [checked]. The template lines use the new syntax and are not checked. Model (root fields): `query, retry, hits, busy, error, source, feed : { items, progress, next }, uid, user, posts, now`.

#### 3.5.1 Search with a loading flag, an error and retries

```
<input bind:value={query} />
<button onclick={|_| retry = retry + 1}>Retry</button>
<boink:effect key={"${query}/${retry}"}
	on={|_, ctx| ctx.at(hits, busy, error, start: (busy, error), shown: (hits, error)).run!(|io, w| search!(query, io, w))} />
```

```roc
Search : { hits : Io(List(Str)), busy : Io(Bool), error : Io(Str), start : Io({ busy : Bool, error : Str }), shown : Io({ hits : List(Str), error : Str }) }

search! : Str, Io({}), Search => Try({}, [Canceled])
search! = |q, io, w| {
	w.start.write!(|_| { busy: Bool.True, error: "" })
	w.busy.defer!(|_| Bool.False)
	var $tries = 0.U64
	while $tries < 4 {
		match Http.get("/search?q=${q}").send!(io, Http.as_text) {
			Ok(body) => {
				w.shown.write!(|_| { hits: body.split_on("\n"), error: "" })
				return Ok({})
			}
			Err(Canceled) => return Err(Canceled)
			Err(e) => {
				w.error.write!(|_| "try ${($tries + 1).to_str()}: ${Str.inspect(e)}")
				io.sleep!(250 * ($tries + 1))?
				$tries = $tries + 1
			}
		}
	}
	Ok({})
}
```

| Write | Set |
|---|---|
| `w.start.write!` | `busy error` (one refresh) |
| `w.error.write!` (each retry) | `error` |
| `w.shown.write!` | `hits error` (one refresh) |
| `w.busy.defer!` (at the end, or on cancel) | `busy` |
| Key read set | `query retry`. A new key cancels the task; the defer clears `busy` |

#### 3.5.2 A paginated load in a loop, with progress

```
<boink:effect key={source} on={|_, ctx| ctx.at(items: feed.items, progress: feed.progress).run!(|io, w| load_feed!(source, io, w))} />
```

```roc
load_feed! : Str, Io({}), { items : Io(List(Item)), progress : Io(Str) } => Try({}, [Canceled])
load_feed! = |src, io, w| {
	w.items.write!(|_| [])
	var $page = 0.U64
	var $more = Bool.True
	while $more {
		match Http.get("${src}?page=${$page.to_str()}").send!(io, Http.as_text) {
			Ok("") => { $more = Bool.False }
			Ok(body) => {
				got = body.split_on("\n").map_with_index(|t, i| { id: $page * 100 + i, title: t })
				w.items.write!(|xs| xs.concat(got))
				$page = $page + 1
				w.progress.write!(|_| "page ${$page.to_str()}")
			}
			Err(Canceled) => return Err(Canceled)
			Err(e) => {
				w.progress.write!(|_| "stopped: ${Str.inspect(e)}")
				$more = Bool.False
			}
		}
	}
	w.progress.write!(|_| "done")
	Ok({})
}
```

Sets: `w.items` writes `feed.items`, `w.progress` writes `feed.progress`. The two writes of a page are two refreshes, and the list grows in place (a one-path lens). A group `page: (feed.items, feed.progress)` makes one refresh, but its record lens shares the list with the model, so `concat` copies it [inferred; 3.7 row 1].

#### 3.5.3 Two requests at once, writing two places

```
<boink:effect key={uid} on={|_, ctx| ctx.at(user, posts).run!(|io, w| board!(uid, io, w))} />
```

```roc
board! : Str, Io({}), { user : Io(Str), posts : Io(List(Str)) } => Try({}, [Canceled])
board! = |uid, io, w| {
	_ = Task.all!(io, [
		|c| { u = Http.get("/user/${uid}").send!(c, Http.as_text) ?? "?"; w.user.write!(|_| u); Ok({}) },
		|c| { p = Http.get("/posts/${uid}").send!(c, Http.as_text) ?? ""; w.posts.write!(|_| p.split_on("\n")); Ok({}) },
	])?
	Ok({})
}
```

(Compressed here; `roc fmt` layout in the sketch [checked].) Sets: `user` for the first child's write, `posts` for the second. A child writes through the parent's writer, which is still canceled with the task (its owner) [inferred: the writer's `call!` is the parent's].

#### 3.5.4 A timer, and a subscription

```
<boink:effect on={|_, ctx| ctx.at(now).run!(clock!)} />
```

```roc
clock! : Io({}), Writer(I64) => Try({}, [Canceled])
clock! = |io, w| {
	while w.read!(|t| t >= 0) {
		t = io.now!()
		w.write!(|_| t)
		io.sleep!(1000)?
	}
	Ok({})
}
```

Set: `now` (R4: one path, `Io({})` and one `Writer`). It stops when its block goes. A watcher that waits on `presses` and writes `reached`: `ctx.at(presses, reached)`; `w.presses.when!(...)` reads, `w.reached.write!` writes `reached` only.

#### 3.5.5 An async handler (X2b)

```
<button onclick={|_, ctx| busy = true; ctx.at(hits, busy, error, shown: (hits, error)).latest!("search", |io, w| search!(query, io, w))}>Go</button>
```

The handler's own write: `busy`. Its writer tokens: `>hits >busy >error >hits+error`. The task's writes have the sets of 3.5.1. `latest!` cancels the older task with the same key.

### 3.6 The root model: an escape hatch, first-class

The user's question: `io.write!` writes the place (R1 already), and a separate `io.write_global!` writes the root model.

| Form | Types? | Rules | Result |
|---|---|---|---|
| `io.write_global!` on the same `Io(s)` | No. The field needs the root type, which `Io(s)` does not name. `Wr(s) := { ..., write_global! : (r -> r) => {} }` with a free `r`: roc gives "undeclared type variable r" [checked: `.tmp/task-writes/global/bad.roc`] | - | Not possible |
| `Io(s, root)` | Yes: `Wr(s, r)` type-checks [checked: `.tmp/task-writes/global/two.roc`] | A second framework type parameter in every signature with `Io` (and `Ctx`, `View`, which build it) | Reject (writes doc 10) |
| An erased root update (`write_global! : (a -> a) => {}`, any `a`) | No: roc gives "undeclared type variable a"; a record field cannot be generic, and Roc has no existential types [checked: `.tmp/task-writes/global/erased.roc`]; `Io.roc:16` says the same of `Io` | - | Reject |
| A root writer at the start site: `ctx.at(hits, busy, model)` gives `w.model : Writer(Model)` | Yes: an `Io` of the user's own `Model` [checked: `w.model` is a writer like the others in the sketch's `boink_user!`, which writes `Io(Model)`] | No new type; `Io(Model)` is in the user's code today | Take |

Decision: the root writer `model` in `ctx.at(...)`. The task names it in its writer record, so a global write is visible in the task's signature (`{ hits : Writer(List(Str)), model : Writer(Model) }`) and at the start site.

| Point | Rule |
|---|---|
| Per-write sets | `w.model.write!` is "all" for that write only (token `>/`, the root path of the label grammar, writes doc 3.1). Writes through the other writers keep their own sets. No task-level union |
| boink code | The same writer the other names get, with the identity lens. No special case |
| LSP | `model` completes inside `ctx.at(...)` as any root field does; no new resolution |
| `boink explain` | Lists each writer with its set, and `model: all` with the start site's line |
| L3 | `Writer.of(io, k, Lens.new(\|m\| m, \|m, f\| f(m)))` with token `>/` |
| Docs | A row in the template docs (4.5) and in `Html.scope`'s doc text, beside the per-place writers |

### 3.7 Costs and limits

| # | Limit | Effect | Mitigation |
|---|---|---|---|
| 1 | A group writer's record lens shares a list with the model, so an in-place change (`concat`) copies it [inferred] | O(n) per write for a list in a group | Write lists through one-path writers (3.5.2). Y0 measures it; later, boink may move the field out with a placeholder when it knows the type (Q3) |
| 2 | One `Io` record per writer per task start [inferred] | A few small allocations per start, not per write | Y0 measures `stat_allocs` |
| 3 | Effects through `Io({})`, writes through `w` | Two arguments for a task with several writers | R4 keeps one argument for one writer |
| 4 | L3 indexes and labels are written apart | A wrong index or label is a broken promise | `boink check` L2 reads the literal `Writer.of(io, k, ...)` and the token list (Q2); the check host |
| 5 | `init!` gets `Ctx(Model)` | A task started in `init!` writes all | Start it from a root `<boink:effect>` (revision 1 Q6) |

## 4. Promises in templates: `{#await}`

### 4.1 Syntax

```
{#await |io| fetch_user!(id, io)}
	<p>Loading...</p>
{:then user}
	<p>{user.name} has {count} items</p>
	<button onclick={|_| picked = user.id}>Pick</button>
{:catch err}
	<p class="error">{Str.inspect(err)}</p>
{/await}
```

| Form | Meaning |
|---|---|
| `{#await t}` | `t : Io({}) => Try(v, [Canceled, ..e])`. The body up to `{:then}` is the pending part |
| `{:then v}`, `{:catch e}` | The part for `Ok(v)`, and for `Err(e)` other than `Canceled`. Either may be left out (then nothing shows) |
| `{#await t then v}` | No pending part |
| `key={e}` on `{#await}` | Restart when `e` changes. Default: the model bindings that `t` reads (as a hole's read set), and the item paths it reads in an `{#each}` item (`row.q`, AW6.2) |
| When `t` reads its inputs | At the start (decision D3 of `.tmp/design/aw5-aw6.md`): a new key starts the task with the model and, in an `{#each}` item, the item of that moment. With `key=`, the inputs are those of the last key change: a write that does not change the key does not reach a running or settled task. Since AW9.2 every task binds its inputs from the start's call (the model, the env of the await's block and the depth, `View.Await` since AW9.1): a task of the model binds the names it reads, a task that reads an item binds the item too, also in a `{:then}` or `{:catch}` part. The same holds on DVUI since AW9.3 ("AW9 result") |

### 4.2 Meaning in Boink terms

| Question | Design |
|---|---|
| Where the state lives | In the block, as `computed` O5 (consolidate doc 11): the result is captured by the closures of the `{:then}` part's op table, which the block holds and drops. Not in the model |
| Why not a boink-owned place (K0 O1) | O1 adds a field to the user's `Model`; the user rule allows a field only when no field-free option keeps the four rules (consolidate doc 11, user rule). O5 keeps them: one model (the value is never written and is not state of the app), handlers stay `s -> s`, no framework type (the user sees a plain `v`), no free cell (no name, no handle; it lives and dies with its block). A fetched value is not a function of the model, but it is a function of the key, and a remount fetches it again |
| What re-runs it | A keyed switch, as `<boink:effect>`: its key hole has the read set of `key=` (default: the bindings of `t`). A new key frees the block, which cancels the task, and mounts the pending part with a new task |
| Cancellation | The task's owner is the await block: a new key, a hidden `{#if}`, a removed item or a closed window cancels it. A canceled task settles nothing |
| Write set | None. The task gets only `Io({})` (R1), so it cannot write the model. The settle wakes no hole outside the block |
| Settle | When the task ends, the host replaces the block's part with the table that the end gives (the `{:then}` or `{:catch}` part lowered with `v` or `e` captured), and mounts it. Mount calls its holes once |
| How `{:then v}` holes read `v` | boink emits one function per await: `boink_await_K(r)` gives the op table of the part with `v` captured (as `boink_dtexts_left` in O5). A hole may also read the model (`{count}`): its read set is its model bindings, so a later write of `count` refreshes it; `v` never changes inside one table |
| Handlers in the parts | Plain `s -> s` handlers; they can use `v` (captured). `picked = user.id` writes `picked` |
| Retry | Put a counter in the key: `key={"${id}/${retry}"}` and `<button onclick={\|_\| retry = retry + 1}>` in `{:catch}` |
| keep (D4), devSwap | Nothing to keep: after a reload the block mounts pending and fetches again. A dev swap (level 2) keeps the await's key hole and start box, so the await keeps its task (AW3b, AW3.6) |
| Render law, static render | The static render shows the pending part (as Svelte SSR). The check host compares a settled block with the static render of its held table (the table carries a render closure on the check flavor only) [inferred; Q5] |

### 4.3 Engine and core

Revised after AW0 and AW0b (section "AW0b result"), and after AW2c and AW3 for what was built (the results overrule this table where they differ; the user rules are in `docs/TEMPLATES_DESIGN.md` 4.3). The carrier is a `View` variant whose task code is all inside the closure that `View.await` makes, so an app that builds no await links none of it. No `View`, `Await` or `Io` is in a type the host sees, and `Template` and `Template.Op` keep their fields. Prototype: `.tmp/aw0b/C5/` (patch `.tmp/aw0b/c5.patch`).

| Part | Change |
|---|---|
| View | `Await(Out.Text(s), View(s), (s, List(U64), U64, Str, Ctx(s), (View(s) => {}) => {}))`: the key hole, the pending part, and the start. The start gets the model, env and depth of its call first, in the order of `Ctx.Act` (AW9.1), so a task can bind the item it reads at its start. `View.await(key, task!, pending, then, catch)` makes the start `\|_, _, _, k, ctx, settle!\| ...` (it reads none of the three): it zooms `ctx` to `{}` (reads give `{}`, writes change nothing), runs `task!(k, io)` with `Ctx.run!`, and calls `settle!(then(v))`, or `settle!(catch(e))` for an error other than `Canceled`. On `Canceled` it settles nothing. The static meaning is the pending part. `View.render_in(view, model, env, law)`: the render at an env; in law mode, each await part is printed between the bytes 2 and 3 |
| Lift | `Await(k, p, t) => Await(lift_text(k, z), lift(p, z), \|s, env, d, key, cs, settle!\| t((z.get)(s, env, d), env, d + z.step, key, Ctx.zoom(cs, z, d), \|part\| settle!(lift(part, z))))`: the part's start gets the part's model, env and depth (as `lift_derive` gives a derive), the part's Ctx zoomed at the depth of the call (AW9.1; before, a zoom at depth 0), and the part it settles is lifted |
| Template | Op 17: `text` the key hole, `act` the start box, one child (the pending part). No new field. `lower_await(view, ctx, settle!, roots)` is `lower` for a platform that settles: `settle! : U32, Template(s) => {}` hands the host a settled table, and `roots : View(s) -> List(View(s))` gives the roots of that table (a stack: the part, then op 0). The start box is `\|c\| { t(Box.unbox(c.model), c.env, 0, c.ev, ctx(c.block), \|part\| settle!(c.block, lower_node(roots(part), ...))); c.model }`: the host calls it with the model and env of the await's block, the pending part's block (the task's owner) and the key in `ev`; the start gets the model, env and depth 0, as `act_box` gives a handler (AW9.1), and the box gives the model back unchanged. `lower` keeps its signature; under it an await stays pending. `settled(part, ctx, roots)` lowers a settled part for a test host. Built also: `lower_await_checked` (desktop, DVUI), and `settled_await` and `settled_await_checked`, which boink's `ops` uses at the settle (AW2, AW3). AW11: the lowering's settle takes the settled part as a view; `lower_await` gives it `table_settle`, which lowers the part with `roots` and hands the host the table, as before. `lower_settle(view, ctx, settle!)` takes a settle of a part view, as a boink template's `ops` gets it: boink lowers a plain view with it. AW9: boink's start binds the task from the start's model, env and depth before `Ctx.run!` (AW9.2). On web the task's owner is the block that the host passes to `startAwait` (`CUR_OWNER`), not the block of `ctx(c.block)`; no test on web checks the owner of a nested task ("AW9 result") |
| Platform | One hosted function, `Host.settle! : U32, Box(Template(a)) => {}` (`roc_settle`), on web, desktop and DVUI. `view_for_host` is `Template.lower_await(view, ctx_for, settle_for!, Law.settle_roots)` on web, `Template.lower_await_checked(...)` on desktop and DVUI (AW2). The macOS platform settles nothing (AW3). `Law.settle_roots` in the check flavor is `[part, TextOf(\|m, env, _\| View.render_in(part, m, env, Bool.True))]`. Op 0 is the settled block's render closure (Q5). In the release flavor it is `[part, View.text("")]`, so a release build has no render hole. The release `Law` package gets the `core` dependency for it |
| Engine | Op 17 is a slot, like a remount switch. Its key hole has the key's read set. At mount and at each key change, the host frees the old child block. Freeing it cancels the task and the task's `io.run!` children: that is the existing rule for tasks a block owns. The host then compiles and mounts the pending part and calls `act` with the new block and the key. `roc_settle(block, table)` comes from the running task of `block`. If `block` is not the live pending block of an await, the host drops the table; with a working cancel this cannot happen, and the check host reports it. Otherwise the host compiles the table, frees the pending block, and mounts the settled block from op 1. The check host keeps op 0 as the block's render closure. The settle is the task's last act: freeing its own block ends the task there, and does not cancel it again (as host rule R7). The engine keeps a settled part's template by shape (op codes and static texts), so a second settle of one shape compiles nothing; a part with a handler, list, switch, subscription, derive or nested await compiles per settle (AW2c) |
| Write set | The await task's `Io({})` writes nothing. In X2b, a task that op 17 starts gets an empty write set |
| Stale settle | The render law cannot catch one (AW0.3, AW0b.6). The guard is that a key change or a block free cancels the task (AW2's gate). AW2 built a second check: a settle for a block that is not the live pending part of an await is dropped, and the check host reports it ("AW2 result") |
| Cost | Measured (AW0b.3, AW0b.4), Roc side, for an app with no await: +224 to +356 B in plain L3 apps (K1's `Derive` arm: about +265 B), and +1.4 to +3.9 KB in apps with many lifts (the `Await` arm in each `View` match, the same cause as K1's +0.9 to +2.2 KB). The first await costs about +23 KB (HTTP, the `Io` parts, the three parts): `aw_one` is 3,146 B below today's `View.load` form. Engine, measured: +1,605 B of host object code; an app with no await pays about +750 B (AW2.4), and +99 B more for the kept parts (AW2c.5). boink's template apps with no await pay +0 B on top (AW3.5) |

### 4.4 L3 form

`Html.await : (s -> Str), (Str, Io({}) => Try(v, [Canceled, ..e])), View(s), (v -> View(s)), (e -> View(s)) -> View(s)`: key, task, pending view, then view, catch view. Only `View` and `Io` in the signature. The then and catch views are functions of the value, as O5's L3 child form (`View.computed`). The catch view gets the task's whole error type (`[Canceled, ..e]`; it is never called with `Canceled`). Built in AW1 [checked: `tests/e2e/await_block_test.roc`]. The task shape `fetch_user! : Str, Io({}) => Try(Str, [...])` is in the sketch [checked].

## 5. Steps

| Row | Change |
|---|---|
| X0 | None |
| X1 | Add `Html.effect_at` (3.4). The C4b finding (a task node in a `switch` branch has no scope) is fixed by the writer tokens on the node itself |
| Y0 (new, before X2b) | Probe: the sketch built in release. Measure (a) the size of one `Io(Model)` task against the writers form, (b) `stat_allocs` per task start (3.7 row 2), (c) `stat_alloc_bytes` of a group write of a list (3.7 row 1), (d) hole calls of the search script, per task set against per writer. Gate: a table here, and the per-write cost of 3.3 confirmed |
| X2b | Core `Writer` (over `Io.writer_access`) and `Io.effects`; `compile.zig` `>path` and `>a+b` tokens to a writer list of set ids (H1); `roc_access` maps `mode >> 8` to a set id; the same in desktop and DVUI. The same code serves handlers and task nodes; a handler or node with writer tokens gives its task the empty own set (Y0b.5). Gate: an engine test: a `busy` write does not call a `hits` hole; a group write is one refresh; web, desktop, DVUI. **Done** ("X2b result") |
| X2 | boink: `ctx.at(...)` (paths, names, groups, the PLACE checks), the wrapper that builds `Io({})` and the writers, the tokens on element handlers and on `<boink:effect>`; no `writes=`. Gate: goldens; `stress_tpl` calls equal or lower; a mutant that writes outside its writers does not compile (a type error). Done ("X2 result") |
| X3 | Docs: README "Limits" row for a root task (R6), and `Html.scope` doc lines in `Html.roc:303-312` |
| C4h | Becomes the DVUI part of R2: a task node takes its node's writer list when it mounts, also at init. Same gate. **Done** (2026-11-27, docs/BOINK_CONSOLIDATE.md C4h): no host change; every host already gives a node mounted at init its `Sub.deps` (writer list or scope). The rules calls were the handlers' tasks at the root, fixed by label scopes in the app |
| `writes=` | Goes. It is never built |
| AW0 (new) | Probe after K1: the `Settle` carrier, the settle swap, the render law of a settled block (Q5). Gate: a probe app type-checks and runs; sizes recorded. **Done** ("AW0 result"): the 4.3 carrier cannot be built; its replacement cost +21,675 B with no await |
| AW0b (new) | Find the cause of AW0's cost and a carrier near K1's arm. **Done** ("AW0b result"): the cause was a `View` inside a type the host sees, plus task code in a box the host calls. Carrier C5 (4.3) costs +224 to +356 B in plain apps with no await |
| AW1 | Core and the web platform (both flavors), as 4.3: `View.Await`, `View.await`, `View.render_in`, the `Lift` arm, op 17 and `Template.lower_await`, `Template.settled`, `Law.settle_roots`, `Html.await` (4.4), `Host.settle!` declared. `TestHost` mounts the pending part and settles from a script: it runs the start with a Ctx whose `send!` runs the task at once with `Await.scripted`, and the settle continues (as `.tmp/aw0b/probe/`). Gate: `roc test` of core; an L3 test app; the 12-step swap test with law failures 0, and `no_swap` (10) and `stale` (3) caught; `accept_stale` stays uncaught, as documented. No `View`, `Await` or `Io` in a host-visible type: `roc_platform_abi.zig` has no new layout except `Box(Template)` in `roc_settle`. Sizes against the commit before AW1, for apps with no await: `counter`, `jsbench` and `shared` at most +400 B each; `stress` at most +1.4 KB; `todomvc` at most +2.3 KB; `widgets` at most +3.9 KB. A larger growth is a finding. These go over the `todomvc` and `widgets` budgets in `perf/sizes.tsv`, so the user decides on raising them, as for K1. First await (`aw_one` against `aw_base`) at most +23.3 KB | **Done** ("AW1 result"): every gate holds but the budgets: `counter`, `jsbench`, `todomvc` and `stress` go over theirs (the growth is AW0c's, the budgets shrank since)
| AW2 | Engine and hosts: op 17 (4.3 Engine) and `roc_settle` on web, desktop and DVUI; cancel on key change and on block free. Gate: a key that changes 3 times gives 2 cancels and 1 settle; no settle after a block free (the stale settle: the only guard, see AW0.3); an `io.run!` child of an await task is canceled with it; no hole outside the block is called at settle; a settled part with a nested await; a settle under `focus` and in an `each` item; the check host compares a settled block with op 0. Engine size measured with `--debug`; target at most K1's derive slot (+1.6 KB web host) | **Done** ("AW2 result"): every gate holds but six size budgets (+731 to +874 B per web app)
| AW3 | boink: `{#await}`, `{:then}`, `{:catch}`, `{#await t then v}`, `key=`; the default key from the bindings of `t`; `boink explain` shows the key read set. boink's `{#await}` emits the `Await` node, as L3 does. No `Template` literal change: `Template` keeps its fields (AW0.6 row 8 no longer applies). Gate: goldens; an e2e test of search, error and retry; template apps with no await at +0 B | Done ("AW3 result"): every gate holds; template apps +0 B. The `ops` of every app takes a second argument, the settle. Holes of a settled part read all and its handlers write all (AW3.4). `devSwap` op 17 is a separate patch (AW3.6), applied as AW3b
| AW4 | Docs: `docs/TEMPLATES_DESIGN.md` 4.3, the README. They state that a stale settle is guarded by cancellation, not by the render law | Done (2026-11-27): `docs/TEMPLATES_DESIGN.md` 4.3 has the rules and limits of `{#await}` as built, the README has "Promises: `{#await}`", the DVUI and macOS docs say that `{#await}` is not supported there yet, and this section 4.3 takes the AW2c and AW3 results. Links checked
| AW5 | The sets of a settled part: boink writes label scopes and handler labels into each part view (option B2 of `.tmp/design/aw5-aw6.md`). Gate: `search_tpl_test` `CountCalls` 2 and `RetryPending` 2; settles_test unchanged; apps with no await at +0 B | Done ("AW5 result"): `inc` 4 to 2 hole calls, Retry 5 to 2

## 6. Open questions

| # | Question | Default |
|---|---|---|
| Q1 | Group syntax: `name: (a, b)` in `ctx.at`, or a separate `group(a, b)`? | `name: (a, b)` |
| Q2 | L3 several writers: index and label written apart (`io.writer(1, lens)` and `">hits"`), or no multi-writer form in L3 (one `effect_at` per field)? | Keep the index form; `boink check` L2 checks literal indexes against the token list |
| Q3 | A group with a list: accept the copy (3.7 row 1), or let boink move the field out with a placeholder (`[]`, `""`, `0`) when it knows the type? | Accept, and document one-path writers for lists; decide after Y0 |
| Q4 | `{#await}` default key: the bindings `t` reads, or always an explicit `key=`? | The bindings; `key=` overrides |
| Q5 | Render law for a settled `{#await}` block: compare with a render closure in the held table (check flavor only), or skip the block's subtree? | The render closure |
| Q6 | Should `{:then}` keep the old value while a new key loads (Svelte shows pending again)? | Show pending again, as Svelte |
| Q7 | The root writer's name in `ctx.at(...)`: `model` (the template name of the whole model), or a new word such as `root`? | `model` |

## AW0 result: the settle carrier, the swap, the render law

Measured 2026-11-26 at `5eec6e2` (K1), roc nightly in `tools/roc/roc`. No tracked file changed except this section and the AW0 row of the consolidate doc. Every build and run was capped (16 GB, no swap) in the shared lock. Files (untracked): `.tmp/aw0/`: `base/` and `pat/` are copies of `packages/core`, `packages/html` (from `git archive HEAD`) and `platforms/web` (with its built hosts); `pat/` has the patch below. `pat3/` to `pat7/` are the size variants of AW0.4; `cycle/` the cycle check of AW0.1. `probe/` is the patched core with `probe.roc`. Logs: `batch1b.log`, `batch2.log`, `probe.log`, `sizes1.log` to `sizes6.log`.

### AW0.1 The carrier as written does not type-check

| Check | Result |
|---|---|
| `Settle((Await => Template(s)))` as a `Ctx.Send` case (4.3) | `Ctx` cannot name `Template` (or `View`): `Template` imports `Ctx`, and `View` imports `Ctx` too (a handler gets a `Ctx`). With `import Template` in `Ctx.roc` (`.tmp/aw0/cycle/core`), `roc check` of the package crashes the compiler: "Segmentation fault (SIGSEGV)", while it type-checks module `Anim`. The unpatched core checks clean [checked] |
| If the cycle compiled | `Ctx.zoom` lifts every `Send` case with `lift_send`. A `Template(a)` of a part cannot become a `Template(s)` of the root: its ops are boxed closures over the part's `Call`. So a `Settle` case could only be sent at the root, and the zoom would need a `crash` arm [inferred] |
| An `Await` or a `View` in a type the host sees | Rejected by roc: "hosted function requires boxed lambda". `Await` is a record with the function `wait!`, and `View` holds functions; both fail as an argument and as a result of a boxed function inside `Template(Model)` (the path in the message: `field awaits -> payload -> payload -> argument 2 -> field wait!`, then `-> result -> element 1 -> element 3`). Each must be boxed itself [checked]. The design's `(Await => Template(s))` would meet the same rule for `Await` |

### AW0.2 The carrier that works: a list in `Template`, as `gates`

| Part | Patch (`.tmp/aw0/pat/`) |
|---|---|
| View | A variant `Await(Out.Text(s), View(s), (Str, Io({}) => Try(View(s), [Canceled])))`: key hole, pending part, task. The task gets the key and an `Io({})`, and gives the settled part already built (`then(v)` or `catch(e)`), so `v` and `e` are captured and the variant names only `s`. `View.await(key, task, pending, then, catch)` builds it (the L3 form of 4.4) |
| Lift | One arm: the key hole and the pending part as usual; the task's result is lifted after it runs (the task gets no part, so it needs no zoom) |
| Template | `Template(s) := { ops, gates, awaits : List(Template.Settle(s)) }` with `Settle(s) : Box((Template.Call(s), Box(Await) => Box(Try(View(s), [Canceled]))))`. Op 17: `text` the key hole, `n` the index in `awaits`, one child after it (the pending part, compiled with its template). `Template.settled(part, ctx, render)` gives the table of a settled part: op 0 is a text hole whose function is `render` (the render closure, made with the roots trick of K1, no concat), then the part. `Template.empty` is the table of a canceled settle |
| Platform | One provided function, `roc_settle` (`settle_for_host!`): it calls the `Settle` box with the op's `Call` (`ev` the key, `env`, `block`) and `Box.box(await_for({}))`, then `Template.settled(part, ctx_for, \|m, env\| Law.render_in(part, m, env))`. It runs on the host's fiber, as `run_task`. The check flavor's `Law.render_in` is the static render; the release flavor's gives "" |
| View.render | `Await` renders its pending part (as Svelte SSR). `View.render_in(view, model, env, law)` is new: the render at an env (a settled part in an item reads its env), and in `law` mode an await part is printed between the bytes 2 and 3 |
| TestHost | Mounts the pending part, remounted on a new key (no settle: AW1) |
| Ctx | No change. `Ctx.Send` keeps its two cases; no new hosted function |

The task's `Io({})`: reads give `{}` with no host call (an `access!` that returns `({}, env)`), so it cannot read or write the model. A child task (`io.run!`, `io.latest!`) starts through the block's `Ctx` zoomed to `{}`, so it is owned by the await op's block, not by the await task: a new key does not cancel it until that block goes [inferred]. `Task.all!` children use `Host.spawn!`, a child of the running task, and are not affected.

The patched core: `roc test` 130 passed (the 103 of K1 and the rest of the package; no new test). `roc check` passes for the four probe apps on the patched platform.

### AW0.3 The swap and the law, run

`probe/probe.roc` is a program (built with `roc build`, run as a binary) that imports the patched core modules. Its host walks the real op list of `Template.lower`, keeps one state per await op (key, generation, pending or the settled table), runs a task from `Template.awaits_of` with a scripted `Await` (an effectful function that prints each wait), lowers the settled part with `Template.settled` and the check flavor's law render, and swaps it in. The view: an input, an await on `id` (pending `Loading... (id)`, then `{name} has {count} items` and a Pick button whose handler writes the captured `u.id`, catch `Str.inspect(e)`), an await under `Lift.focus` on `prefs.lang`, and a footer.

| Step | Live DOM (the await parts) | Law |
|---|---|---|
| 1 mount; 2 `count + 1` | `<p>Loading... (1)</p>`, `<i>...</i>`; the pending hole stays live | ok |
| 3 settle block 0 (`/user/1` gives "Ada") | `<div id="user"><p>Ada has 1 items</p>...`; the table has 10 ops, op 0 the render closure; the pending part is dropped | ok |
| 4 `count + 1` | `Ada has 2 items`: a hole of the settled part reads the model | ok |
| 5 click Pick | `picked 1`: the settled handler captured `u` | ok |
| 6 settle block 1 (under `focus`) | `<b>hello [en]</b>`: the lifted part reads its part | ok |
| 7 `id` 1 -> 2 | Block 0: a new generation, the pending part again: `Loading... (2)` | ok |
| 8 the task of generation 0 ends | Dropped: its block went | ok |
| 9 the task of `id` 2 ends: 404 | The catch part: `<p class="error">Status(404)</p>` | ok |
| 10 `id` 2 -> 3, `lang` en -> fr | Both blocks pending again | ok |
| 11 the task of `id` 3 is canceled (status 2) | Nothing settles; the pending part stays | ok |
| 12 settle block 1 (fr) | `<b>salut [fr]</b>` | ok |

The law the probe checks, and the change it makes to Q5:

| Part | Rule |
|---|---|
| Page | The static render in law mode prints each await part between bytes 2 and 3. On both sides, the part of each settled block becomes one marker (the live side prints the marker for a settled block; the static side replaces its k-th outermost await part, k in op order). Then the strings must be equal. A pending block is checked here, inside its markers |
| Settled block | Its live DOM (inner await parts in law mode) must equal op 0 of its table at the current model and env |
| Why the page needs the markers | The static render shows the pending part, the live page the settled one, so a page compare without them fails at every settle. Q5's "skip the subtree" needs the same markers; the render closure adds the block check |

| Host (mutant) | Law failures over the 12 steps | Caught by the law |
|---|---|---|
| Correct | 0 | - |
| `no_swap`: the settled table is kept but the pending DOM stays | 10 | Yes, at the settle |
| `stale`: the settled part's holes are not refreshed after a write | 3 | Yes, at the next write it misses |
| `accept_stale`: a canceled task of key 1 settles while the key is 2 | 0 | No |

The last row is a limit of the law, not of the probe: the render closure is made from the same part as the table, and the value is not a function of the model, so no render law can tell a right settle from a stale one. AW2's gate (a key that changes 3 times gives 2 cancels and 1 settle; no settle after a block free) is the only guard; it must stay.

### AW0.4 Wasm size (release, `--opt=size`)

The apps in `.tmp/aw0/{base,pat,pat3}/examples/`, built with the release flavor of their platform copy (`--replace-dep ./platforms/web/main.roc ./platforms/web/release.roc`). Both copies use the same prebuilt release host, so the deltas are the Roc side only. `roc_settle` is added to the wasm exports of the patched platform, so the linker keeps it (in AW2 the host calls it); "Δ" is against B0.

| Variant | App, tree | What | Size (B) | Δ |
|---|---|---|---|---|
| B0 | `aw_base`, base | Input, button, footer; no await; HEAD core and platform | 68,160 | 0 |
| T0 | `aw_today`, base | The same load today: `View.load` into a `Remote` field, a `switch` on it | 94,574 | +26,414 |
| P0 | `aw_base`, pat | B0 on the patched core and platform (`roc_settle` exported): no await in the app | 89,835 | +21,675 |
| P1 | `aw_one`, pat | One await (a user load, then a hole and a handler in the settled part) | 103,319 | +35,159 (+13,484 over P0; +8,745 over T0) |
| P2 | `aw_two`, pat | Two awaits (the second gives a list) | 105,252 | +37,092 (second: +1,933) |
| P1c | `aw_one`, pat3 | P1, the render closure made with `View.render_in` in place of the release `Law` | 120,500 | +52,340 (+17,181 over P1) |

Where the +21,675 B of an app with no await go (`aw_base`, each row one change less):

| Variant | Change against the row above | Size (B) | Part |
|---|---|---|---|
| P0 | - | 89,835 | - |
| P0e (pat5) | `roc_settle` gives `Template.empty` (no lowering, no render closure) | 89,350 | 485: the lowering and the law in `roc_settle` |
| P0n (pat4) | `roc_settle` not exported (the linker drops it) | 88,935 | 415: `roc_settle` itself |
| L6 (pat6) | The await task's child start is a no-op (no `Ctx.zoom`, no `Ctx.latest!`) | 84,985 | 3,950: child tasks through the block's `Ctx` |
| L7 (pat7) | The `Settle` box never runs the task (no `Io.of_task`) | 79,233 | 5,752: the task's `Io({})` |
| B0 | No patch | 68,160 | 11,073: the `View.Await` variant, its `Lift` arm, op 17 and the `awaits` field |

| Fact | Value |
|---|---|
| Every L3 app, as patched | +21,675 B, with no await. Not acceptable as it is (K1 accepted +1,297 to +1,595 B). The 11,073 B of the variant, the lift arm and the field is about 40 times K1's `Derive` arm in a plain app (about 265 B, consolidate doc 14.4); the cause is not found here (no `--debug` build was made). Likely parts [inferred]: the `Lift` arm lifts the settled part inside an effectful closure, so a second copy of `lift` (consolidate doc 14.4 found the same for `lower_node`); the new `List(Box(...))` field in every `Template` record and its drop code; the boxed `Try(View(s), ...)` result |
| The task's `Io({})` and child start | 9,702 B, in every app with the variant, because `lower_node` links `settle_box`. An app that already starts tasks has `Io.of_task` and `Ctx.latest!` already [inferred], so for it the cost is near the 11 KB row |
| First await | +13,484 B (P1 - P0): `fetch_user!`, `Http.send!` and the HTTP parts of `Io`, the three parts of the view |
| Next await | +1,933 B |
| Against today's form | P1 is 8,745 B over T0. T0 pays the task path too (+26,414 over B0) |
| The render closure | Must come from the platform's `Law`: made from `View.render_in` it puts the static render in a release build, +17,181 B (P1c) |
| `roc_settle` | Kept in the wasm: the export check on `out/pat-*.wasm` finds `roc_settle` (`wasm_exports.py`) |

### AW0.5 Gate

| Gate | Result |
|---|---|
| A probe app type-checks and runs | `probe/probe.roc` builds with `roc build` and runs as a binary (`probe.log`); the four apps `aw_base`, `aw_one`, `aw_two` (pat) and `aw_one` (pat3) pass `roc check` and build in release; the patched core passes `roc test` (130) |
| The render law holds | 0 failures over 12 steps on the correct host; the law catches the `no_swap` and `stale` host mutants; it cannot catch a stale settle (AW0.3) |
| Sizes recorded | AW0.4. The cost for an app with no await (+21,675 B) is a finding for AW1, not a pass |

### AW0.6 Where the design does not work as written, and the fix

| # | Design (4.2, 4.3, 4.4, Q5) | What AW0 found | Proposed fix |
|---|---|---|---|
| 1 | Carrier: a `Ctx.Send` case `Settle((Await => Template(s)))` | Not possible: `Ctx` cannot import `Template` or `View` (the cycle crashes roc), and a zoom cannot lift a table | The carrier is a list beside `gates`: `Template.awaits`, op 17 `n` its index; the host runs it through one provided function `roc_settle` (AW0.2). No `Ctx` change. AW1's row "`Ctx.Send` `Settle`" becomes "`Template.awaits`, op 17, `View.Await`, `Template.settled`" |
| 2 | The task's end gives a table | A task that lowers its own part would need the law render in core, which pulls the static render into release builds (AW0.4, P1c) | The task gives the part as a `View` (boxed); the platform lowers it and adds the render closure from `Law` (check flavor only) |
| 3 | `Await` passed to the settle | A host-visible type may not hold `Await` or `View` unboxed, also as an argument or result | `Box(Await)` in, `Box(Try(View(s), [Canceled]))` out |
| 4 | Q5: compare a settled block with its render closure | Works per block (AW0.3), but the page law then fails at every settle unless the static render and the live serialization mark the await parts | Law mode: await parts between markers (check flavor: `Law.render` uses `View.render_in(..., law)`); the check host masks settled parts on both sides, then checks each settled block against op 0 of its table. Static render for SSR is unchanged |
| 5 | Q5 (implied): the law guards a settled block | It cannot catch a stale settle (AW0.3, `accept_stale`) | State it in the docs; keep AW2's cancel gate as the guard |
| 6 | 4.4: `catch : e -> View(s)` | Roc cannot take `Canceled` out of the open union, so `catch` gets `[Canceled, ..e]` and a `match` in it needs a `Canceled` arm (never taken) | Accept, and say so in the doc text of `Html.await`; or give `catch` a closed union the user names |
| 7 | The await's children | A child started with `io.run!` / `io.latest!` in an await task goes through the block's `Ctx`, so a new key does not cancel it | AW1: give the await task's `Io` a host-side child start (the task's own scope, as `Host.spawn!`), not the block's `Ctx` |
| 8 | boink | `gen.zig` writes `Template.{ ops: ..., gates: ... }` literals (7 sites); a new field breaks every template app | AW3 (or AW1) adds `awaits: []` there, and boink's `{#await}` emits op 17 and its `awaits` entry |
| 9 | 4.3 cost: "Roc side close to O5's +2,067 B for a first derive" | +21,675 B for an L3 app with no await, +13,484 B for the first await (AW0.4) | AW1 gate: the cost for an app with no await, before the rest of AW1. Start with a `--debug` build of P0 and L7 (function names, as consolidate doc 14.4). Drop the child start through `Ctx` (row 7). If the variant cannot get near K1's arm cost, the await is not a core `View` variant for every app, and the design question goes back to the user |
| 10 | Engine (AW2) [inferred] | A settled L3 part may change its shape with `v` (a list), so the engine compiles each settled table; boink's `{:then}` has one shape, so a template app can reuse one compiled part | AW2: compile per settle first; cache by op codes and static texts as K2's child does |

## Y0 result: the writers in release, sizes, allocations, hole calls

Measured 2026-11-26 at `5eec6e2` (K1), roc nightly in `tools/roc/roc`. No tracked file changed except this section and the Y0 row of the consolidate doc. Every build and run was capped (16 GB, no swap) in the shared lock. Files (untracked), all in `.tmp/y0/`: `wt/` is a detached worktree of `5eec6e2` with `probe.patch` applied; `mk.py` writes the probe apps (`apps/`, copied to `wt/examples/y0/`); `build.sh`, `run.sh`, `drive.mjs` build and drive them; results in `chk.jsonl`, `chk2.jsonl`, `speed.jsonl`, build logs `log-*.txt`.

`probe.patch`: core `Io.writer(io, k, lens)` (a focus whose writes add `256 * (k + 1)` to the mode; a child start keeps it, R5) and `Io.effects(io)` (R1); the web host's `roc_access` takes `tag = mode >> 8` and, for a tag, uses set `PROBE_W[tag - 1]` in place of the task's set, for the write and for a defer; `PROBE_W` is one fixed table of writer tokens for the probe apps (`hits`, `busy`, `error`, `busy+error`, `hits+error`, `items`, `progress`, `items+progress`), made once with `pathSet` (H1 and per-handler lists are X2b's work). The check host logs, per update, `stat_allocs`, `stat_alloc_bytes` and hole calls (the same window as `stat_allocs`), and per task the allocations from `run_task` to its first host call.

Apps (L3, every hole and handler labelled; the task under `View.switch` on `query/retry`, as `Html.effect_at`): the search script of 3.5.1 with a fake fetch (a 5 ms sleep, two failures, then three hits), so one run writes `start`, `error`, `error`, `shown` and the `busy` defer. Views: 11 holes (`query`, `retry`, 2 `hits`, `busy`, `error`, 4 `other`, the key).

| App | Task |
|---|---|
| `y0_sn` | No task (size baseline) |
| `y0_sm` | The search as one `Io(Model)` task, node set `/` (all): the root writer, R6 |
| `y0_sp` | The same task, node set `hits busy error`: today's one set per task |
| `y0_sw` | The writers form of 3.5.1: `hits`, `busy`, `error`, groups `start: (busy, error)`, `shown: (hits, error)`; node set `hits busy error` |
| `y0_swn` | Alternative A: writers with no groups (`hits`, `busy`, `error`; `start` and `shown` are two writes each) |
| `y0_swf` | Alternative B: a writer is one write function `(a -> a) => {}` (and a `defer` twin), not an `Io(a)`; same tags, same groups |
| `y0_swl` | Size attribution only: `y0_sw` with a writer whose child start does nothing |
| `y0_sm2`, `y0_sw2` | `y0_sm`, `y0_sw` plus a second task, the clock of 3.5.4: `Io(Model)`, or one writer `Io(I64)` (R4) |
| `y0_feed` | 3.5.2 with a list of 2,000 strings; four task nodes, each adds 10 items and sets `progress` for 3 pages: root `Io(Model)` (one write), one-path writers, one-path writers through the sketch's `field` lens, a group writer `page: (items, progress)` |

### Y0.1 Size (release flavor, `--opt=size`, wasm bytes)

| App | Bytes | Against |
|---|---|---|
| `y0_sn` | 72,699 | - |
| `y0_sm` | 87,315 | +14,616 over `y0_sn` (the task path: `Io`, `of_task`, the switch, sleep) |
| `y0_sp` | 87,343 | +28 over `y0_sm` (one scope) |
| `y0_sw` | 88,895 | **+1,580 over `y0_sm`**, +1,552 over `y0_sp` |
| `y0_swl` | 88,765 | -130 against `y0_sw`: the child start of the writers |
| `y0_swn` | 88,541 | -354 against `y0_sw`: the two groups (two record lenses, two record `Io` instances) |
| `y0_swf` | 87,265 | **-1,630 against `y0_sw`**, -50 against `y0_sm` |
| `y0_sm2` | 89,065 | the second task as `Io(Model)`: +1,750 |
| `y0_sw2` | 91,242 | the second task as one writer `Io(I64)`: +2,347, so +597 more than as `Io(Model)` |

What makes the writers form cost: an `Io(a)` per field type (measured: B and `y0_swl`; the split below is [inferred]). Each writer type is a new `Io` instance: its record of four closures (`call!`, `write!`, `model!`, `start!`) and every `Io` function the task calls at that type (`write!`, `defer!`, and in the clock `now!`, `sleep!`). The search has five writers of four types; the clock adds `Io(I64)`. The instances are shared by type across the app (3.3's [inferred] holds per type, not per writer). The write-function shape (B) has the same sets, groups, tags and calls, and costs nothing over `Io(Model)`: the cost is the `Io` instance, not the tags, the lenses or the record of writers.

### Y0.2 `stat_allocs` per task start

| App | Node start (one update) | `run_task` to its first host call | Total |
|---|---|---|---|
| `y0_sm` | 3 allocations, 166 B, 11 hole calls | 2, 76 B | 5, 242 B |
| `y0_sp` | 3, 166 B, 4 calls | 2, 76 B | 5, 242 B |
| `y0_sw` | 3, 166 B, 4 calls | 2, 68 B | 5, 234 B |
| `y0_swn` | 3, 166 B, 4 calls | 2, 76 B | 5, 242 B |
| `y0_swf` | 3, 166 B, 4 calls | 2, 68 B | 5, 234 B |

The writers add no allocation at a start: the five `Io` records (20 closures) and the record of writers are not on the heap (3.7 row 2: not a cost). The same at `--opt=speed`.

### Y0.3 `stat_alloc_bytes` of a group write of a list (`y0_feed`)

Per page, two runs of each node, `--opt=size` and `--opt=speed` the same:

| Form | Writes per page | Each write: allocations, bytes, hole calls |
|---|---|---|
| Root `Io(Model)`, `{ ..m, items: m.items.concat(got), progress }` | 1 | 1, 64 B, 2 |
| One-path writers, record-update lens (`boink_over_items`: `\|m, f\| { ..m, items: f(m.items) }`) | 2 | 1, 64 B, 1; then 1, 64 B, 1 |
| One-path writer, the sketch's `field` lens (`put(m, f(get(m)))`) | 2 | **2, 24,912 to 26,592 B, 1** (the list is copied); then 1, 64 B, 1 |
| Group writer `page: (items, progress)`, record lens | 1 | 1, 64 B, 2 |

The group write is in place: 3.7 row 1 ([inferred] copy) does not happen. The one larger group write (2 allocations, 39,852 B, in the second run's first page) is the list growing after the `field` run left it at its exact length, not a copy. The copy comes from the get-then-put lens: the `field` helper in the sketch (`boink_feed!`, `boink_board!`) copies a list on every write; boink must keep the record-update form (`boink_over_<field>`, as 3.2 says) and the record lens of the sketch's `start`/`shown`.

### Y0.4 Hole calls of one search run (after the click; the click itself is 2 in every app)

| App | Node start | `start` | `error` | `error` | `shown` | `busy` defer | Task end | Total | Writes only | Refreshes |
|---|---|---|---|---|---|---|---|---|---|---|
| `y0_sm` (all) | 11 | 11 | 11 | 11 | 11 | 11 | 11 | 77 | 55 | 7 |
| `y0_sp` (one task set) | 4 | 4 | 4 | 4 | 4 | 4 | 4 | 28 | 20 | 7 |
| `y0_sw` (writers) | 4 | 2 | 1 | 1 | 3 | 1 | 4 | **16** | **8** | 7 |
| `y0_swn` (no groups) | 4 | 1 + 1 | 1 | 1 | 2 + 1 | 1 | 4 | 16 | 8 | 9 |
| `y0_swf` (write functions) | 4 | 2 | 1 | 1 | 3 | 1 | 4 | 16 | 8 | 7 |

The writers make each write wake only its fields: 8 calls for the writes against 20 with one task set and 55 with `Io(Model)`. Half of the writers form's 16 are two refreshes that write nothing: the node's start (its subscription act, `s -> s` plus the start) and the task's end reply both refresh with the node's own set.

### Y0.5 Gate

| Gate | Result |
|---|---|
| A table here | Y0.1 to Y0.4 |
| The per-write cost of 3.3 | Confirmed. A writer write is one host call, as today; the host adds `mode & 0xff`, `mode >> 8` and one table load; the Roc side of a write is 1 allocation, 72 B with its refresh (against 2, 102 B through `Io(Model)`, where the extra is the hole calls' strings) |
| Render law | 0 failures in every run (`chk.jsonl`, `chk2.jsonl`, `speed.jsonl`) |

### Y0.6 What this means for the writer shape

| # | Design | What Y0 found | Proposal |
|---|---|---|---|
| 1 | 3.3: "one `Io` record (4 closures) per writer per task start; the `Io` helpers per field type, shared by the app" | No run-time cost (Y0.2), but the size cost is real: +1,580 B for the search, +597 B for a one-writer clock over the same task as `Io(Model)`. It is the `Io(a)` instance per field type | Choose, user: keep `Io(a)` writers (they can `read!`, `when!`, `defer!` and start children at their place), or a smaller writer type. Measured: B (`y0_swf`) is -1,630 B with the same sets and calls; its user syntax is `(w.start!)(f)`. An opaque `Writer(a)` with methods over one stored function keeps `w.busy.write!(f)` and costs +48 B over `Io(Model)`: measured in Y0b, which recommends it. R4 (one path gives `Io(T)`) keeps the `Io(T)` cost for one-writer tasks either way |
| 2 | 3.7 row 1, Q3: a group with a list copies it | Not so: the record lens group is in place (Y0.3) | Q3: nothing to accept or move out; groups are fine for lists. Remove 3.7 row 1 and the "concat copies" line under 3.5.2 |
| 3 | The sketch's `field(get, put)` helper and `boink_feed!` | Copies the list on each write (Y0.3) | boink emits `\|m, f\| { ..m, p: f(m.p) }` for a one-path writer (existing `boink_over_<field>`) and the record lens of the sketch for a group; never get-then-put |
| 4 | Groups (R3) | Same hole calls as separate writes; 2 refreshes fewer per search run; +354 B for two groups (Y0.1) | Keep (Q1 default) |
| 5 | The task node's own set | The node start and the task end refresh with it though they write nothing: 8 of 16 calls (Y0.4) | X2b: a node or handler whose task has writers gets an empty own set (R1 already says the task writes only through its writers; the root writer has its own token `>/`). Then the search run is 8 calls (measured in Y0b.5) |
| 6 | The sketch's `effects` (`Io.focus` with a constant lens) | Its `write!` still calls the host and refreshes with the task's set | `Io.effects` drops writes with no host call (the probe's form). `Io({})` then cannot wake anything, as R1 says |
| 7 | 3.3 "`mode + 256 * (k + 1)`" and "set id = `list[k - 1]`" use `k` for two things | Ambiguous | The probe: writer index `k` from 0, tag `k + 1` in the mode, set `list[tag - 1]`; tag 0 is the task's own set |

The design's defaults Q1 to Q7 were taken. The probe does not measure the engine's size for X2b (the token branch and per-handler lists; 3.3 [inferred] +150 to +300 B): its host table is a fixed probe table.

### Y0b The opaque `Writer(a)`, and the own set of a task with writers

Measured 2026-11-26 in the same setup (`.tmp/y0/wt` at `5eec6e2`, the same host and `probe.patch`; release flavor; every build and run capped, 16 GB, no swap, in the shared lock). Added on top (untracked, `.tmp/y0/probe-b.patch`): core `Io.writer_access`, `Io.writer_write`, `Io.writer_rw`, `Io.writer_wait` (the stored functions; `Io`'s fields are hidden outside `Io.roc`, so they are built there) and three type modules, `Writer`, `WriterLean`, `WriterX`. `mkb.py` writes the apps from `mk.py`'s pieces; results in `chkb.jsonl`, `speedb.jsonl`, `feedb.jsonl`, `emptyb.jsonl`, `b2.out`, `b3.out`. `y0_sm` and `y0_sw` rebuilt with the new core give Y0's bytes (87,315 and 88,895): the added functions cost nothing unused.

The form ([checked]: it builds and runs):

```roc
Writer(a) :: {
	access! : U32, (a -> a) => [Value(a), Wrote, Canceled],
}.{
	of : Io(s), U32, Lens(s, a) -> Writer(a)          # wraps Io.writer_access(io, k, lens)
	write! : Writer(a), (a -> a) => {}                 # access!(0, f): tagged write
	defer! : Writer(a), (a -> a) => {}                 # access!(1, f): tagged defer
	read! : Writer(a), (a -> b) => b                   # access!(2, _): the part, through the lens
	when! : Writer(a), (a -> Try(b, e)) => Try(b, [Canceled])  # access!(4, _) yield, then (3, _) wait-and-read
}
```

`Io.writer_access(io, k, lens)` is one closure per writer: modes 0 and 1 call `(io.write!)(mode + 256 * (k + 1), ...)`, mode 2 reads `lens.read` of `(io.model!)({})`, mode 3 waits for a model write (host op 13) and reads, mode 4 yields (op 3). The user's task code is the same text as 3.5.1 (`w.start.write!(...)`, `w.busy.defer!(...)`, `w.error.write!(...)`); only the `Search` type says `Writer(Bool)` for `Io(Bool)`.

| App | Writer |
|---|---|
| `y0_sww` | `Writer(a)`, the form above (write, defer, read, when) |
| `y0_swv` | `WriterLean(a)`: one stored `U32, (a -> a) => {}`, methods `write!`, `defer!` only |
| `y0_swx` | `WriterX(a)`: a typed `access!` (write, defer, read) and a second, type-free field `wait! : U32 => Bool` for `when!` |
| `y0_sww2`, `y0_swv2` | plus the clock of 3.5.4 as `clock_w! : Io({}), Writer(I64)` (or `WriterLean(I64)`) |
| `y0_smq`, `y0_swq`, `y0_swwq`, `y0_swxq` | `y0_sm`, `y0_sw`, `y0_sww`, `y0_swx` plus one `when!` on `busy` after the start write (`io.when!`, `w.busy.when!`) |
| `y0_swc`, `y0_swwc` | `y0_sw`, `y0_sww` with the `shown` write made in a child (`Task.all!(io, [\|_c\| { w.shown.write!(...); Ok({}) }])`) |
| `y0_swwe` | `y0_sww` with an own set that wakes no hole (node labels `/now`; no hole of the search reads `now`): the X2b proposal of Y0.6 row 5 |
| `y0_feedw` | `y0_feed` with `Writer` for every writer |

#### Y0b.1 Size (release flavor, wasm bytes)

| App | `--opt=size` | Against `y0_sm` | Against `y0_sw` | `--opt=speed` | Speed against `y0_sm` |
|---|---|---|---|---|---|
| `y0_sm` (`Io(Model)`) | 87,315 | - | -1,580 | 109,498 | - |
| `y0_sw` (`Io(a)` writers) | 88,895 | +1,580 | - | 110,410 | +912 |
| `y0_swf` (write functions) | 87,265 | -50 | -1,630 | 109,379 | -119 |
| `y0_swv` (`WriterLean`) | 87,036 | **-279** | -1,859 | 111,437 | +1,939 |
| `y0_sww` (`Writer`) | 87,363 | **+48** | **-1,532** | 111,251 | +1,753 |
| `y0_swx` (`WriterX`) | 87,576 | +261 | -1,319 | - | - |

| Second task, the clock | Bytes it adds | Against `Io(Model)` |
|---|---|---|
| `Io(Model)` (`y0_sm2` - `y0_sm`, Y0) | +1,750 | - |
| `Io(I64)`, R4 (`y0_sw2` - `y0_sw`, Y0) | +2,347 | +597 |
| `Io({})` and `Writer(I64)` (`y0_sww2` - `y0_sww`) | +1,910 | +160 |
| `Io({})` and `WriterLean(I64)` (`y0_swv2` - `y0_swv`) | +1,967 | +217 |

| One `when!` (first use) | Bytes it adds |
|---|---|
| `io.when!` on `Io(Model)` (`y0_smq` - `y0_sm`) | +479 |
| `w.busy.when!` on `Io(Bool)` (`y0_swq` - `y0_sw`) | +470 |
| `w.busy.when!` on `Writer(Bool)` (`y0_swwq` - `y0_sww`) | +630 |
| `w.busy.when!` on `WriterX(Bool)` (`y0_swxq` - `y0_swx`) | +488 (but `WriterX` starts +213 over `Writer`) |

What it says:

| # | Finding |
|---|---|
| 1 | At `--opt=size` (the size budgets' setting, `scripts/perf-record.sh`), `Writer(a)` costs the same as `Io(Model)` (+48 B) and as the write functions (+98 B), and 1,532 B less than `Io(a)` writers. Y0's cause holds: the cost was the `Io(a)` instance per field type, not the tags, lenses or the record of writers |
| 2 | Read and wait in the stored function cost +327 B for the search's four writer types (`y0_sww` - `y0_swv`), paid per writer type whether or not the task reads. [inferred] about 80 B per type; `Io(a)` pays about 400 B per type |
| 3 | A second, type-free closure for the waits (`WriterX`) is worse (+213 B): one more field in every writer costs more than the shared branches |
| 4 | At `--opt=speed`, both `Writer` forms are larger than `Io(a)` writers (+841 B, +1,027 B), though the write functions are not. Not explained [inferred: the methods are inlined per call site at speed]. Only `jsbench_tpl` is budgeted at speed |
| 5 | A one-writer task as `Io({})` and `Writer(T)` costs 437 B less than R4's `Io(T)`, and 160 B more than the same task as `Io(Model)` |

#### Y0b.2 Allocations, group writes, hole calls, render law

| App | `stat_allocs` per task start (node start; `run_task` to its first host call) | Hole calls of one search run | Render law |
|---|---|---|---|
| `y0_sw` (Y0) | 3, 166 B; 2, 68 B | 16 (writes 8), 7 refreshes | 0 failures |
| `y0_sww` | 3, 166 B; 2, 68 B (the same at `--opt=speed`) | 4, 2, 1, 1, 3, 1, 4 = 16 (writes 8), 7 refreshes | 0 failures (24 checks), size and speed |
| `y0_swv` | 3, 166 B; **3, 84 B** (one allocation more, not explained) | 16 (writes 8) | 0 failures |
| `y0_swc` / `y0_swwc` (write from a child) | 3, 166 B; 3, 116 B, and the child 1, 64 B (both forms the same) | 16 (writes 8): the child's `shown` write calls 3 holes, its writer's set | 0 failures (27) |

Group writes (`y0_feedw` against Y0.3): every row is the same to the byte. The group writer `page : Writer({ items, progress })` writes the list in place (1 allocation, 64 B, 2 hole calls per page); the `field` get-then-put lens still copies it (24,912 to 26,592 B). The writer type does not change Y0.3: the lens decides.

#### Y0b.3 What `Writer(a)` loses against an `Io(a)` writer

| Ability of an `Io(a)` writer | In `Writer(a)` | Cost |
|---|---|---|
| `write!`, `defer!` | The same methods, the same tags and sets | 0: `Writer` with no read is -279 B against `Io(Model)` |
| `read!` | `w.busy.read!(g)`: mode 2 of the stored function | In the +327 B of Y0b.1 row 2, per writer type, used or not. Not per use |
| `when!` | `w.busy.when!(g)`: a method over modes 3 and 4. Same meaning as `Io.when!` (yield, read, wait for a model write, read again) | Per use only: +630 B at the first use against +470 for `Io(Bool)`. The method is generic, so a writer type that never waits pays nothing for it beyond row 2 |
| Child start at its place (`w.busy.run!(\|c\| ...)` with `c : Io(Bool)`; R5) | No: a `Writer(a)` cannot make an `Io(a)`. A child starts on the effects `Io({})` (`io.run!`, `Task.all!`) and captures the writers | 0: the captured writer keeps its set and the child is still owned by the task (`y0_swc` and `y0_swwc` are the same in calls, allocations and law). Lost: handing a child a function typed `Io(T) => ...` that writes through its argument. R5 shrinks to "a child writes through the writers it captures" |
| Effects on the writer (`w.busy.sleep!`, `w.busy.send!`) | No: effects go through `io : Io({})` | 0. This is R1 as written: effects through `io`, writes through `w` |
| `Io.focus` of a writer (a narrower writer, R5) | Not built. A `Writer.focus(w, lens) -> Writer(b)` method that composes `access!` is possible | [inferred] per use only, as `when!` |
| `Io.restrict` | Applies to `io : Io({})`; a writer has no effects to restrict | 0 |

#### Y0b.4 Recommendation: the writer shape

| Form | `--opt=size` against `Io(Model)` | `--opt=speed` | Allocations per start | Hole calls (writes) | User syntax | `read!` | `when!` | Child at its place | Verdict |
|---|---|---|---|---|---|---|---|---|---|
| `Io(Model)`, one task set (R6) | 0 | 0 | 5, 242 B | 55 (all), 20 (one set) | `io.write!(\|m\| { ..m, busy: Bool.True })` | Yes | Yes | Yes | The escape hatch (3.6), not the default |
| `Io(a)` writers (3.1 R2, as designed) | **+1,580**; +597 per one-writer task | +912 | 5, 234 B | 8 | `w.busy.write!(f)` | Yes | Yes | Yes | Reject: the `Io(a)` instance per field type |
| Write functions (`y0_swf`) | -50 | -119 | 5, 234 B | 8 | `(w.start!)(f)`, a `busy_defer!` field per defer | No | No | No | Reject: the syntax, and no read or wait |
| `WriterLean(a)` | -279 | +1,939 | 6, 250 B | 8 | `w.busy.write!(f)` | No | No | No (capture) | Only if read and wait at the writer are not wanted; the extra allocation is not explained |
| **`Writer(a)`** | **+48**; one-writer task -437 against `Io(T)` | +1,753 | 5, 234 B | 8 | `w.busy.write!(f)`, `w.busy.read!(g)`, `w.busy.when!(g)` | Yes (about 80 B per writer type) | Yes (per use) | No (capture, same sets) | **Take** |
| `WriterX(a)` (type-free wait field) | +261 | - | - | - | as `Writer` | Yes | Yes | No | Reject: larger than `Writer` |

Recommendation for design session 06: take `Writer(a)`. It keeps the designed syntax and every ability except a child that gets an `Io` at the writer's place, which capture replaces at no cost. Size is that of `Io(Model)` at `--opt=size`. The speed growth (Y0b.1 row 4) is the one open cost; the user decides whether it matters. If taken, the design text changes as follows (not made here; the user decides first):

| Where | Change |
|---|---|
| R2 | A writer is a `Writer(T)` (core type module), made by `Writer.of(io, k, lens)` over `Io.writer_access`. Its methods: `write!`, `defer!`, `read!`, `when!` |
| R4 | One path gives `Io({})` and one `Writer(T)` (`clock! : Io({}), Writer(I64) => ...`): -437 B against `Io(T)`, and the same shape as several writers. Or keep `Io(T)` for one path at that cost; the user decides |
| R5 | A child started on `io` writes through the writers it captures, with their sets. No narrowed writer until a `Writer.focus` is needed |
| 3.2, 3.5 | `w : { n1 : Writer(T1), ... }`; the task bodies are unchanged |
| 3.4 | `io.writer(k, lens)` becomes `Writer.of(io, k, lens)` |
| 3.6 | The root writer is `w.model : Writer(Model)` |
| X2b | Core `Writer` and `Io.writer_access` in place of `Io.writer` |

#### Y0b.5 X2b proposal: a task with writers gets an empty own set

From Y0.6 row 5. A node or handler whose task has writers (any `>` token) gets the empty set as the task's own set: the `Reply.deps` used for a write with tag 0, for the node's start act and for the task's end reply. Writes through writers keep their sets; the root writer keeps its own token `>/` (R6), so "write all" is still there, and named. A handler's own write (`busy = true` in 3.5.5) keeps its labels; only the set of the task it starts is empty. Sound because the start act (`s -> s` plus the start) and the end reply write nothing, and by R1 the task has no other way to write.

| Measured (`y0_swwe`, `Writer` form, the own set wakes no hole) | Node start | `start` | `error` | `error` | `shown` | `busy` defer | Task end | Total |
|---|---|---|---|---|---|---|---|---|
| Hole calls | 0 | 2 | 1 | 1 | 3 | 1 | 0 | **8** |
| Against `y0_sww` (own set `hits busy error`) | 4 | 2 | 1 | 1 | 3 | 1 | 4 | 16 |

| Search run (one click, after it) | Hole calls |
|---|---|
| `Io(Model)` (all) | 77 |
| `Io(Model)`, one task set | 28 |
| Writers, own set as today | 16 |
| **Writers, empty own set** | **8**: only the fields each write writes |

The node start also allocates less: 2 allocations, 136 B against 3, 166 B, and the task end 1, 72 B against 2, 102 B (no hole strings). Render law: 0 failures (24 checks). Engine change [inferred]: in `compile.zig`, a handler or node with writer tokens keeps 0 as its task set; no host change (the host already uses the task's set for tag 0).

## AW0b result: where AW0's bytes went, and a carrier with no cost for an app with no await

Measured 2026-11-26 at `1f98de3`, roc nightly in `tools/roc/roc`. The release host is the one the main tree built after K1 (`platforms/web/targets/release/`); no host code changed since K1. No tracked file changed except 4.3, the AW rows of section 5, this section and the AW0b row of the consolidate doc. Every build was capped (16 GB, no swap) in the shared lock. Files (untracked) are in `.tmp/aw0b/`. `base/` is `git archive HEAD` of core, html and the web platform; `pat/` is AW0's patch on it; `L4` to `L10` and `L7b` to `L7e` are the ladder; `C1` to `C6` are the carriers. `fb/` and `fc/` are the repo apps on HEAD and on C5. `probe/` is the swap test on C5. `c5.patch` is the C5 change. The logs are `sizes1.log` to `sizes9.log` and `probe.log`. Sizes are release, `--opt=size` (`sizes.sh`, `sizes_full.sh`). Function diffs use `--debug` builds with `.tmp/v0f/fdiff.py` and `py/cat.py`. Roc procedure names are hashes, so the ladder names them by what each step removes.

### AW0b.1 AW0's +21,662 B (on HEAD), one change at a time (`aw_base`, no await)

| Tree | Against the row below | Size (B) | Step |
|---|---|---|---|
| pat | `roc_settle` exported | 91,040 | +900 |
| L4 | The child start through the block's `Ctx` (`Ctx.zoom`, `Ctx.latest!`) | 90,140 | +3,948 |
| L6 | The settle box runs the task (`Io.of_task` of the host's `Await`) | 86,192 | +5,754 |
| L7 | The `awaits` field, with a stub box (`Box((Call, Box(Await) => Box(Try(View(s), [Canceled]))))`) | 80,438 | +10,821 |
| L8 | Op 17 with its key hole and pending child | 69,617 | +158 |
| L9 | The real `Lift` arm (`aw_base` has no lift, so it is not linked) | 69,459 | 0 |
| L10 | The `View.Await` variant and minimal arms | 69,459 | +81 |
| base | HEAD | 69,378 | - |

Which part of the field's type costs (the L7 stub, one type at a time):

| Field element type | Size (B) | Over L8 |
|---|---|---|
| `Box((Call(s) -> Str))` (a type the glue already has) | 69,759 | +142 |
| `Box((Call(s) => Template(s)))` | 69,759 | +142 |
| `Box((Call(s), Box(Await) => Template(s)))` | 69,875 | +258 |
| `Box((Call(s) => Box(Try(View(s), [Canceled]))))` | 80,339 | +10,722 |

| Cause | Bytes | Evidence |
|---|---|---|
| A `View(s)` in a type the host sees (the result of the settle box, inside `Template`, which `roc_view` returns) | about 10.7 KB | L7d against L7b. The debug diff L8 to L7: Roc procedures +15.6 KB and host −6.7 KB (the lowering moves out of the host's `start`, where it was inlined), builtins +0.9 KB, RC +0.7 KB. The new code includes `native_callable.drivePending`, `roc_builtins_native_callable_call`, a procedure that calls `js_io` and `js_wait` (both become wasm imports), and the host's `eReply` and `eHeaders`. A `View` the host can hold makes the closures in `View`'s lambda sets callable from the host, so the `Io` code that the lift's await closure reaches is linked, though nothing calls it [inferred from the diff] |
| Task code in a box the host calls | 5,754 + 3,948 B | A box in a host-visible field is reachable, so everything its body calls is compiled: `Io.of_task` with the host's `Await`, and `Ctx.zoom` with `Ctx.latest!` |
| `roc_settle` and its lowering | 900 B | An export is always linked |

### AW0b.2 Rules this found (measured, `aw_base`)

| # | Rule | Evidence |
|---|---|---|
| 1 | No `View`, `Await` or `Io` in a type the host sees: the `Template` record, an op box, or a provided function | AW0b.1 |
| 2 | A closure that always-run code builds is compiled, even when the only call to it is through a lambda set that is empty in this app. Passing the platform's settle function to the lowering, unused, cost +1,491 B (`C1h` against `C1g`). A closure only `View.await` builds costs nothing until an app builds an await | `C1g` 69,589; `C1h` 71,080 |
| 3 | A new closure in a lambda set that is called everywhere costs at each call site. The settled table's render hole (`TextOf` of the law render) made in core cost about +1.4 KB in every app. Made only by the check flavor's `Law`, it costs nothing in release | `C3` 71,035 against `C5` 69,627 |
| 4 | Lowering into a separate closure is not the cost, and moving it into the shared `part_box` made it worse (+330 B) | `C4` 71,365 |
| 5 | Building the `Ctx({})` zoom in the always-run start box costs nothing in a plain app, but +531 B in `stress` | `C6` |

### AW0b.3 The carriers tried (release, B; Δ against `base`, or against today's form for `aw_today`)

| Carrier | What | `aw_base` (no await) | `aw_today` (a load task, no await) | `aw_one` | `aw_two` |
|---|---|---|---|---|---|
| base | HEAD | 69,378 | 95,782 | - | - |
| AW0 (`pat`) | `Template.awaits`, `roc_settle` | +21,662 | - | 104,524 | 106,457 |
| C1 | Start function in the variant; the platform's settle function passed to the lowering; render hole made in core | +1,740 | +1,922 | 93,742 | 96,653 |
| C2 | C1 with one function of the block giving its `Ctx` and its settle | +1,823 | +2,429 | 94,076 | - |
| C3 | C1 with the lowering in core; the platform only hands the table over | +1,657 | +1,827 | 94,620 | 97,538 |
| C4 | C3 with the settle as a `part_box` branch box | +1,987 | +2,252 | 94,482 | 97,345 |
| **C5** | C3 with the root `Ctx(s)` passed to the start (the zoom to `{}` inside `View.await`) and op 0 from `Law.settle_roots` (4.3) | **+249** | **+224** | **92,636** | **97,302** |
| C6 | C5 with the `Ctx({})` built in the start box | +249 | - | - | - |

C1 to C4 stand in for the hosted `settle!` with `Host.spawn!`, so the table goes through a real host symbol. The first C1 build declared `roc_settle` as a hosted function that the release host does not define. It linked with no error and no wasm import [observed], so AW2 must check that the host defines the symbol. For C5, the first await costs +23,009 B (`aw_one` against `aw_base`), which is 3,146 B less than today's form (T0, `aw_today`), and 11,888 B less than AW0's `aw_one`. Of `aw_two`'s second await, +4,666 B is its list and its `then` part.

### AW0b.4 C5 on the repo apps (no await; `fb/` HEAD, `fc/` C5)

| App | HEAD (B) | C5 (B) | Δ | K1's `Derive` arm (consolidate doc 14.4) |
|---|---|---|---|---|
| `counter` | 69,011 | 69,249 | +238 | about +265 (plain app) |
| `jsbench` | 92,891 | 93,247 | +356 | |
| `shared` | 95,449 | 95,797 | +348 | |
| `stress` | 143,159 | 144,526 | +1,367 | +2,233 |
| `todomvc` | 113,973 | 116,206 | +2,233 | +938 |
| `widgets` | 323,909 | 327,802 | +3,893 | |

| Fact | Value |
|---|---|
| Where the lift apps' bytes go | `widgets --debug`: four Roc procedures grow (+2,605, +887, +427 and +118 B). These are the `View` matches of the lift and the lowering, inlined into large functions. The host, builtins and RC code are unchanged |
| The `Lift` arm's closure | Its body does not matter. With an empty settle, and with no closure at all (`fc5l`, `fc5m`), `todomvc`, `stress` and `widgets` are the same within ±205 B. The cost is the arm itself, as K1's `Derive` arm: Roc has no dead-variant pass (14.4) |
| Budgets | `perf-record.sh` builds differ in absolute bytes from these builds (`todomvc` 115,100 there), so take only the Δ. Added to `perf/sizes.tsv`, the Δ goes over the `todomvc` budget (116,288) and the `widgets` budget (328,768). `stress` stays 114 B under its budget. `counter`, `jsbench` and `shared` stay under theirs. The user decides on a raise, as for K1 |
| Not measured | Template apps (`release-ops`): they do not lower a `View`, and `Template` keeps its fields, so they should be +0 [inferred; AW3 gate] |

### AW0b.5 What C5 changes against AW0's form

| Point | AW0 | C5 |
|---|---|---|
| Carrier | `Template.awaits` (a list of boxes the host sees) and the export `roc_settle` | The start function in `View.Await`; the act box of op 17; one hosted `Host.settle!` |
| Who runs the task | The host, through `roc_settle` on its fiber, with an `Await` it passes in | `Ctx.run!` of the pending block's `Ctx`: an ordinary block-owned task |
| Task owner | The await op's block | The pending part's block, so a key change cancels the task and its `io.run!` children. This fixes AW0.6 row 7 with no host-side child start |
| Lowering of the settled part | The platform (`Template.settled` in `roc_settle`) | Core, in the closure that only the start calls; the platform gives `roots` (op 0) and the hand-off |
| Render closure (op 0) | The release `Law` gives a closure that returns "" | The release `Law` gives `Text("")`; only the check flavor has a closure |
| `Template` fields | +1 (`awaits`; boink's 7 literal sites change) | None |
| `Ctx` | No change | No change |

### AW0b.6 The swap and the law, run on C5

`probe/probe.roc` is AW0's probe on the C5 core. The await ops are found in op order and their start functions in the view in the same pre-order. The one under `Lift.focus` is lifted already. The host's `Ctx` runs a `Task` at once with the scripted `Await`. Roc has no mutable cell, so the settle function continues the script (continuation-passing). A task that the host cancelled (a new key or a freed block) never runs to its end, so the correct host does not start it again. The `accept_stale` mutant runs it anyway. Step 11's task gets status 2 (`Canceled`), and `View.await`'s closure settles nothing.

| Run | Result |
|---|---|
| The 12 steps (`probe.log`) | The same live DOM as AW0.3 at every step: 10 ops in block 0's settled table and 4 in block 1's, both counting op 0 (the render closure); the catch part `Status(404)`; the part under `focus` reads its part |
| Correct host | Law failures 0 |
| `no_swap` | 10, caught |
| `stale` | 3, caught |
| `accept_stale` | 0, not caught. As in AW0.3, only AW2's cancel gate guards a stale settle |
| Core | `roc test` of the C5 core: 130 passed. `roc check` of `aw_one` and `aw_two` on the check flavor (`main.roc`) and the release flavor: clean |

### AW0b.7 Gate, and what is left to decide

| Gate (AW0b row) | Result |
|---|---|
| A measured breakdown | AW0b.1 (the ladder and the field types), AW0b.2 (the rules) |
| A carrier with its no-await cost | C5: +224 to +356 B in plain apps, about K1's arm. +1.4 to +3.9 KB in apps with many lifts (K1: +0.9 to +2.2 KB) |
| AW1 gate set | Section 5, rows AW1 to AW4 |

| Option for the lift-app cost | Effect | Status |
|---|---|---|
| Accept, as K1 was accepted | The `todomvc` and `widgets` budgets are raised by the Δ in AW1 | The default. The user decides (design session 06) |
| `{#await}` as `{#key}` plus a two-field variant `Await(View(s), Start)`: the key and the remount come from the existing switch (kind 1), and the start reads the key from the model | One fewer field in each arm, and op 17 has no key logic | Not measured. The arm stays, so the saving is small at most [inferred] |
| No new variant (an await built from `Switch`, `Derive` and a task node) | 0 B | Not possible: a task node's handler gets only a `Ctx(s)`, which cannot name `View` or `Template`, so it cannot settle; `Derive` is pure |

## User decisions after Y0, Y0b and AW0b (2026-11-26, relayed by session 06)

| # | Decision |
|---|---|
| 1 | Writer shape (changed 2026-11-26, replaces the first answer "keep the `Io(a)` writers"): the opaque `Writer(a)` of Y0b, with `write!`, `defer!`, `read!` and `when!`; effects go through `io : Io({})`. A child at a writer's place is started on `io` and captures the writers (Y0b.4). The design text of 3.2 to 3.6, R2, R5 and X2b follows Y0b's list of changes when X1 and X2b are built. The cause of the `--opt=speed` growth (+1,753 B against `Io(Model)`) is follow-up row Y0c, not a blocker |
| 2 | R4 (changed 2026-11-26, replaces "keeps `Io(T)`"): a task with one path uses `io : Io({})` plus one `Writer(T)`, the same form as a task with several writers; there is no `Io(T)` task form (Y0b measured it 437 B smaller than R4's `Io(I64)`) |
| 3 | X2b: a node whose task has writers gets an empty own set (Y0b measured 8 hole calls per search run against 16). X2b builds it |
| 4 | AW0b budget: neither (a) nor (b) yet. Probe AW0c first: K1's `Derive` and the `Await` of C5 share one `View` variant, so every match on `View` pays one extra arm, not two; report todomvc, widgets and stress against separate variants. Then (a) or the shared form goes to the user |

## AW0c result: one `View` variant for `Derive` and `Await`

Measured 2026-11-26 at `75bd07d`, roc nightly in `tools/roc/roc`. No tracked file changed except this section and the AW0c row of the consolidate doc. Every build and test ran capped (16 GB, no swap) in the shared lock. Files (untracked) are in `.tmp/aw0c/`: `m/` is `git archive HEAD` of `packages`, `examples` and `platforms/web` with the generated `release.roc` and the release host (byte-identical to the host AW0b used); `c/` is `m/` with AW0b's `c5.patch`; the worktree `.tmp/wt-aw0c` (detached at `75bd07d`) is `c/` with the shared form S1 (`s1.patch`, against `c/`); `f/` is the flat form F (`f.patch`, against `c/`). `aw_base` and `aw_one` are AW0b's probe apps. Sizes: `sizes.sh` (release flavor, `--opt=size`, as AW0b's `sizes_full.sh`), logs `sizes1.log` and `f.log`. The swap probe: `probe/` (S1) and `probe_f/` (F), logs `probe.log` and `probe_f.log`. The `m/` sizes equal `perf/sizes.tsv` byte for byte, so these builds are the ones `perf-record.sh sizes` makes.

### AW0c.1 The shared forms

| Form | `View` variant | Arms |
|---|---|---|
| Separate (C5) | `Derive(get)` and `Await(key, pending, start)` | Two arms in each `match` on `View` |
| S1, a nested union | `Hold([Derive(get), Await(key, pending, start)])`: one variant; the two cases are an inner tag union in its payload. `View.await` builds `Hold(Await(...))`; a derive is `Hold(Derive(...))` | Each match names `Hold(Derive(g))` and `Hold(Await(k, p, t))`: one outer tag, a second switch inside it |
| F, a flat payload | `Hold(kind, key, pending, get, start)`: kind 0 a derive (key, pending and start are fillers that `View.derive_hold` puts in), kind 1 an await (get is a filler `\|_, _, _\| Err(Same)`) | The lift is one arm for both kinds (it lifts all four fields). The lowering, the static render and `TestHost` keep one body per kind, chosen by `kind` |

Both forms keep the semantics of K1 and C5 exactly: op 16 with `n` 0 and its table from `part_box` (the next derive as op 0, no list concat), `Err(Same)` as the cut-off, the reader holes and derive slot of the engine unchanged (no engine, host or `Template` field change); op 17 with its key hole, the start in `act`, the pending part as its child, the task in the closure `View.await` builds, `Host.settle!` through `Template.lower_await`, the pending block as the task's owner, and op 0 of a settled table from `Law.settle_roots`. Only the shape of the `View` variant differs.

### AW0c.2 Sizes (release, `--opt=size`, B; Δ against master)

| App | master (K1 only) | + C5 (separate) | Δ | + S1 (nested) | Δ | + F (flat) | Δ | Budget |
|---|---|---|---|---|---|---|---|---|
| `todomvc` | 114,086 | 115,416 | +1,330 | 114,995 | +909 | 115,722 | +1,636 | 116,288 |
| `widgets` | 323,909 | 324,422 | +513 | 325,052 | +1,143 | 324,429 | +520 | 328,768 |
| `stress` | 143,159 | 144,526 | +1,367 | 145,484 | **+2,325** | 147,049 | **+3,890** | 144,640 |
| `counter` | 69,011 | 69,249 | +238 | 69,469 | +458 | 69,295 | +284 | 69,760 |
| `jsbench` | 92,891 | 93,247 | +356 | 93,973 | **+1,082** | 93,254 | +363 | 93,824 |
| `shared` | 95,449 | 95,797 | +348 | 96,584 | **+1,135** | 95,857 | +408 | 96,448 |
| `aw_base` (no await) | 69,378 | 69,627 | +249 | 70,173 | +795 | 69,668 | +290 | - |
| `aw_one` (one await) | - | 92,636 | - | 93,256 | +620 over C5 | 93,328 | +692 over C5 | - |
| Sum of the six repo apps | - | - | +4,152 | - | +7,052 | - | +7,101 | - |

Bold: over the budget in `perf/sizes.tsv`.

| Fact | Value |
|---|---|
| The shared variant does not save bytes | Both shared forms cost more than two separate variants: S1 +2,900 B and F +2,949 B over C5 on the six apps. Only `todomvc` gets smaller with S1 (−421 B against C5). S1 puts `stress`, `jsbench` and `shared` over budget; F puts `stress` over |
| Why S1 costs more [inferred from the sizes; no `--debug` diff was made] | The inner union is a second tag union in each `View` specialization: its own layout, refcount and drop code, and a second switch in each match. Roc monomorphizes `lift`, `render_at` and the lowering per model type, so that code is repeated per specialization. Plain apps pay it too (+220 to +790 B over C5) |
| Why F costs more [inferred] | One lift arm for both kinds lifts all four fields of every held value: a derive now also lifts its filler key, filler pending part and filler start, and an await lifts its filler `get`. So each lift arm has the bodies of both kinds plus the fillers; the inlined copies of `lift` (consolidate doc 14.4) grow, worst in `stress` (+3,890) |
| What an arm costs | AW0b.4 found that the arm, not its closure body, is the cost. AW0c adds: merging two arms into one does not remove that cost; the bodies (the recursive `lift` and `lower_node` call sites that LLVM inlines) stay, and the sharing adds code of its own. Without dead-variant removal in Roc, no `View` shape makes a second kind of node free |
| AW0b's lift-app numbers were too high | AW0b.4's `fc/` tree had a `Lift.roc` from before EW1 (`6a6e678`), while its `fb/` tree had EW1's. So AW0b's `todomvc` +2,233 and `widgets` +3,893 mixed in EW1's −1,127 and −3,380. On the same master, C5 costs `todomvc` +1,330 and `widgets` +513 (`stress` +1,367, as AW0b). C5 keeps every one of the six apps under its budget today: `stress` by 114 B, the others by 511 B or more. AW0b.7's "over budget" for `todomvc` and `widgets` does not hold on this master |

### AW0c.3 Correctness of the shared forms

| Check | S1 | F |
|---|---|---|
| `roc test packages/core/main.roc` | 94 passed (master: 94) | 94 passed |
| AW0's 12-step swap test and the render law (`probe/probe.roc` on the shared core) | The log is the same as AW0b's, line for line (task lines aside): correct host 0 law failures, `no_swap` 10, `stale` 3, `accept_stale` 0 (a stale settle is caught only by AW2's cancel gate, as before) | The same: `probe_f.log` is identical to S1's `probe.log` (0, 10, 3, 0) |
| `tests/e2e/derived_test.roc` (check host, `--opt=speed`, its own port) | 1/1 passed | Not run (the same op list and engine; the core change is the one checked by `roc test`) |
| K1's engine tests | The two `op DERIVE` tests of `engine_derive_test.zig` pass (`zig test hostlib/engine/engine.zig --test-filter 'op DERIVE'`); the engine's 82 compile and keyed tests (`hostlib/engine/root.zig`) pass | The engine does not change in either form |

### AW0c.4 What the shared form costs in code clarity

| Point | Separate variants (C5) | S1 (nested) | F (flat) |
|---|---|---|---|
| Reading a match | `Derive(g) =>`, `Await(k, p, t) =>` | `Hold(Derive(g)) =>`, `Hold(Await(k, p, t)) =>`: one more level in every pattern and constructor (lift, lowering, static render, `TestHost`, `derive_box`, the tests) | `Hold(0, _, _, g, _) =>`, `Hold(1, k, p, _, t) =>`: positional fields, and a magic kind number in every pattern |
| Types | Each variant has the fields it uses | The same fields, one level down | Every value carries fields it does not use; a derive needs a constructor (`View.derive_hold`) to fill them, and a wrong kind with a real `get` type-checks |
| Lift | Two arms, each with its own fields | Two patterns under one tag | One arm, but it lifts fillers, and the derive's next value is rebuilt through `View.derive_hold` |
| The idea "a block holds a value and picks a view" | Two names for two nodes; the doc text says what they share | Says it in the type | Says it in the type, at the cost of the fillers |

### AW0c.5 Gate, and the choice for the user

| Gate (AW0c row) | Result |
|---|---|
| Deltas reported | AW0c.2: master, master + C5, master + S1 and master + F for the six "sizes" apps, `aw_base` and `aw_one` |
| The shared form keeps K1 and C5 | AW0c.3 |

| Option | Bytes (six apps, against master) | Budgets |
|---|---|---|
| (a) Separate variants (C5 as 4.3 gives it) | +4,152 | All six within their budgets on this master; no raise is needed now (`stress` has 114 B left) |
| S1, one variant with a nested union | +7,052 | `stress`, `jsbench`, `shared` over |
| F, one variant with a flat payload | +7,101 | `stress` over |

Recommendation: (a). Sharing one `View` variant does not make the second kind free in Roc as it is; it costs more bytes and reads worse. The budgets for (a) need no raise today; `stress` is the one that the next change to `Lift` or `View` will push over first. The user decides (session 06).

User decision (2026-11-26, relayed by session 06): AW0c option (a). `Derive` (K1) and `Await` (C5) stay two separate `View` variants, with no budget change. AW1 goes ahead in its plan order with C5 and the budgets of section 5.

## X2b result: writer lists in the engine, `Writer` and `Io.effects` in core

Built 2026-11-27 on `8124634` (X1). The shape follows user decisions 1 to 3 after Y0b: the opaque `Writer(a)`, effects through `io : Io({})`, one form for one or several writers, and the empty own set of a task with writers.

### X2b.1 What was built

| Part | Where | What |
|---|---|---|
| `Writer(a)` | `packages/core/Writer.roc` | Y0b's form: one stored function `access!`; `Writer.of(io, k, lens)`, `write!`, `defer!`, `read!`, `when!` |
| `Io.writer_access`, `Io.effects` | `packages/core/Io.roc` | The stored function of writer `k` (modes 0 to 4, tag `256 * (k + 1)`); the effects `Io({})`, whose writes are dropped with no host call and whose children get effects too |
| Writer tokens | `hostlib/engine/compile.zig` (`writersOf`) | `>path`, `>a+b`, `>/` among a handler's labels or leading a task node's `b`. One set per token when the template compiles (a group is one set of its paths); the list is a record in `WIDS` (length, set ids; NO_SET for all), and its value (`id << 32`) is the handler's `reply` or the node's `deps`. `labelsSet` skips writer tokens |
| `Compiler.writerSet(w, tag)` | `compile.zig` | The set of one write: writer `tag - 1` of the list; 0 for tag 0 (the own set); all past the list; `w` itself when `w` is no list (a plain set, all) |
| Empty own set | `compile.zig` (`maskOf`, `setIds`) | A list value is the empty set: the node's start act, the task's end reply and a write with no writer wake nothing (Y0b.5) |
| Web | `platforms/web/host/host.zig` | `roc_access` takes `tagged & 0xff` as the mode and `writerSet(task set, tagged >> 8)` for the write and for a defer; a reply or task started while a task runs keeps the task's set (`eReply`), so a child's captured writers map through its parent's list. Before, a child of a task kept `ACT_DEPS` (all): the desktop and DVUI hosts already gave a child its parent's set |
| DVUI | `platforms/dvui/host/tasks.zig`, `engine/engine.zig`, `sched.zig`, `platforms/dvui/main.roc` | `Host.write!` splits the mode, the write gets `E.writerSet(...)`; a `Defer` keeps its write set (`writes`) from when it was made |
| Desktop | `platforms/blitz/host/src/tasks.rs`, `engine.rs`, `platforms/blitz/engine/engine.zig`, `platforms/blitz/sched/src/sched.rs`, `platforms/blitz/main.roc` | The same, through the engine export `boink_engine_writer_set` |

### X2b.2 Choices made here (section 5 left them open)

| # | Choice | Why |
|---|---|---|
| 1 | A task node's writer tokens lead its `b` (`">hits >busy+error name key"`), and only those before the first other token count | The name and key follow and a key can hold any text (boink's `"name ${key}"`), so trailing tokens could be data. Only a node of kind "task" reads them: another subscription's `b` is its argument (a port name, a period). The host traces and `expect tasks` show the whole `b`, writers included |
| 2 | A handler's writer tokens are those of the first act of its event | All acts of one event start their tasks with one list (`ACT_DEPS` is per event), and each task numbers its writers from 0, so one list per event is the only consistent rule; reading the first act only also saved about 170 B of host code against a pass over every act |
| 3 | The writer list is a `WIDS` record and a `u64` value in bits 32 and up, not a field beside `Handler.reply` and a second value per task | The hosts already keep one opaque `u64` per task and per defer; a list value needs no new host state, and `writeMask` gives the empty own set for it with no host change |
| 4 | A write through a writer of a task with no list gets the task's own set | A writer's lens is inside the task's place, so the own set covers it; a tag past the list is all |
| 5 | At most 32 writers per handler or node keep their sets; more write all | The list is built in a fixed array on the stack (no list code in the wasm) |
| 6 | No L3 constructor for a task node with writers (`Html.effect_at`) | Not in X2b's row; boink (X2) writes the node literal. L3 uses `.writes(">...")` on a handler or the node's `b`, with `Writer.of` indexes written apart (Q2) |

### X2b.3 Gates

| Gate | Result |
|---|---|
| Engine test (section 5) | `engine_writers_test.zig`: a `busy` write calls the busy hole only, not the hits hole; the group `busy+error` is one refresh of both holes (2 calls); `>/` calls all; the click's and the node's own refresh call nothing. `compile_html_test.zig`: the lists, the group set, the own set, lead tokens, `>/`, past the list, a port's `b` |
| Mutants (each in a capped scope with a time limit: `zig test` 300 s, a host suite 600 s) | All 13 killed. Engine: the `+` split ignored, writer tokens kept in the handler's own set, a list that is not the empty set, a handler or task node that ignores its tokens, a task node that reads tokens past its lead, a writer index off by one, tag 0 that keeps the list, a subscription other than a task node with writers. Hosts: the tag ignored on the web (`Mismatch(Busy, "")`, the write woke nothing), on DVUI and on the desktop (`writers` fails at its first `next`); a web child that keeps all (`Mismatch(ChildCalls, "5")`) |
| Web | `examples/writers/app.roc` and `tests/e2e/writers_test.roc` (part 1, check host): the click 0 hole calls, `busy` 1, the group 2, a child's `hits` 1, the root 5, the `busy` defer at the end; render law ok |
| DVUI, desktop | `tests/dvui/apps/writers.roc` with `tests/dvui/sched/writers.scm` (speed and dev, seeds 0 to 20) and its desktop port `tests/blitz/sched/apps/writers.roc` (seeds 0 to 20, golden equal to the DVUI one): the same calls 0, 1, 2, 1, 5 |
| Suites | `test`, `e2e-web-1`, `e2e-web-2`, `l3-sets`, `parity-web`, `dvui-check`, `dvui-test-engine`, `dvui-test-sched`, `dvui-tpl`, `blitz-host`, `blitz-test-1` (sched seeds 0 to 20, `SCHED_CALLS` ticker 202), `blitz-test-2`, `blitz-test-3` pass. boink output is unchanged (no boink source changed), so `boink-test` was not run |

### X2b.4 Size

`scripts/perf-record.sh sizes`: every app within its budget, +529 to +561 B against `8124634` (`counter` 70,962 to 71,496 B, `outer_tpl` 70,006 to 70,547 B against its budget 70,592 B, `jsbench_tpl` at speed +540 B). All of it is host code; the Roc side adds nothing to an app that builds no writer. Over the +150 to +300 B that 3.3 inferred. By function (release host object): `writersOf` +360, `node` +194 (the handler and task node branches), `record` +89 (the `WIDS` record that `newSet` now shares, `newSet` -84), `roc_access` +86 (`writerSet` inlined), `maskOf` +31, `eReply` +12. Cuts made: the first act's tokens only (-170 B, choice 2), the list in `WIDS` (-140 B against an arena of its own), the child's set in `eReply` (-59 B against two sites).

## X2 result: `ctx.at` in boink

Built 2026-11-27 on `5a95a9e` (X2b), rebased on `3a8e6bd` (C4h; it changes no boink input). boink gives a template task its writers from the start site: `ctx.at(...)` in an element handler or in the handler of `<boink:effect>`. The template form is in `docs/TEMPLATES_DESIGN.md` 4.8.

### X2.1 What was built

| Part | Where | What |
|---|---|---|
| `ctx.at(...)` | `zig/boink/src/gen.zig` (`atSites`, `atWriters`, `atPlace`) | Paths (`hits`, `feed.items`), `name: path`, groups `name: (a, b)`, `model`; in an `{#each}`, paths of the innermost item. Then `.run!(t)` or `.latest!(k, t)` |
| The wrapper | `gen.zig` (`atHelper`, `writerOf`) | `boink_at_N = \|boink_t!\| \|boink_io\| boink_t!(Io.effects(boink_io), writers)`, one for each call. The statement becomes `boink_ctx.run!(boink_at_N(t))`. A root field writer uses `boink_over_<field>`; a nested path and a group write in place (Y0.6 row 3). One path with no name gives the writer itself (R4), else a record |
| Writer tokens | `gen.zig` (`handler`, `viewEvent`, `lowerSub`) | `>/hits`, `>/busy+/error`, `>/`, in index order. A handler: after its labels in `a`, with its own write labels in `a` too. A task node: leading its `b` (`>/now name key`). Both lowerings (op list and the DVUI view) |
| `<boink:effect>` | `packages/core/boink.zon`, `zig/boink/src/schema.zig` (`Sub.tag`, `word`), `lsp_analyze.zig`, `tests/lsp/client.py` | The task node's tag. `<boink:task>` is gone (no alias); the op is still `Sub("task", ...)` |
| Key hole set | `gen.zig` (`specOf`) | The switch op of a keyed task node has its key hole's read set in `b` (it was "" , all). From the consolidate doc's X2 row ("the key's read set from boink") |
| `boink explain` | `gen.zig` | A `writer` row for each writer with its set |
| PLACE checks | `gen.zig` | The rows of `docs/TEMPLATES_DESIGN.md` 4.8 |

### X2.2 Choices made here (the design left them open)

| # | Choice | Why |
|---|---|---|
| 1 | Writer tokens are root paths (`>/hits`), not relative (`>hits`) | A task node at a switch-branch root takes the label scope around the switch (C4b), and the DVUI view puts scopes around nodes; a root path is the same set in every scope. The engine reads both (`underScope`) |
| 2 | One path with a name (`ctx.at(hits: search.results)`) gives a record, not the writer itself | The name is then a field name; only an unnamed single path is R4's plain `Writer(T)` |
| 3 | In an `{#each}`, `ctx.at` takes paths of the innermost item only | `ctx` is the item's there (`Ctx.zoom`), so the task's `Io` is `Io(Item)`; a root path would need a second `Io` of the same task. PLACE error otherwise |
| 4 | A handler with `ctx.at` may not start another task or reply through `ctx` (`ctx.run!`, `ctx.after!`, `ctx` as a value) | With writer tokens its tasks get the empty own set (Y0b.5), so such a task's writes would wake nothing. The methods with no reply (`log!`, `cancel!`, `navigate!`, `push_url!`, `replace_url!`, `port_send!`, `show_modal!`, `close_modal!`, `focus!`, `focus_last!`) stay |
| 5 | Two `ctx.at` calls in one handler share one writer list: the second numbers its writers after the first | The engine keeps one list per event (X2b.2 choice 2) |
| 6 | Two handlers of one event on one element, one with writers: PLACE error | The host reads the list of the first act only (X2b.2 choice 2) |
| 7 | `ctx.run!(t)` with no `ctx.at` stays (`Io(Model)`, R6) | 3.6: legal; the m3 golden keeps it |
| 8 | A group's record fields are the last names of its paths; two equal last names are a PLACE error | 3.2 says `nk` is the last field name; a group has no other names |

### X2.3 Gates

| Gate | Result |
|---|---|
| Goldens | New: `tests/boink/writers` (output, map, explain; `roc check` and `roc test` 59/59 of its `app.roc`), `err_place_overlap`, `err_place_name`, `err_place_item`, `err_place_ctx`. Changed: `m3` only (`<boink:task>` to `<boink:effect>` in the source: the hash, three comment columns +2, the map; the keyed switch op's `b` "" to "8", the key's read set `query`). Every other tracked `.boink` output (`tests/boink`, `examples`, desktop, DVUI, macOS) is byte-identical against `5a95a9e`. `body_forms`: its `Forms.roc` and `Forms.roc.map` were ignored by a tracked `.gitignore` since R1, so the golden failed in a fresh checkout; they are added (byte-identical with `5a95a9e`'s output) and the `.gitignore` removed |
| A test that fails without the change | `examples/writers_tpl` (the template form of `examples/writers/app.roc`, plus a keyed `<boink:effect>` with one writer) and `tests/e2e/writers_tpl_test.roc` (part 1; in `scripts/boink-e2e.sh`): the click 0 calls, `busy` 1, the group 2, a child's `hits` 1, the root 7 (all holes of this page), the defer; the keyed node's write 1 call, twice; render law ok. Before X2 the template does not build |
| `zig build boink-test` | pass (152 PASS lines) |
| `zig build boink-lsp-test` | pass (0 failed) |
| e2e-templates | 20 passed, 0 failed |
| `l3-sets` | 21 passed, 0 failed |
| `dvui-tpl` | pass |
| `e2e-web-1` | 30/30, `writers_tpl_test` among them (the new test is in part 1) |
| blitz-host, blitz-test-2/3 | not run: the boink output of the desktop apps is byte-identical |
| `stress_tpl` hole calls (`scripts/boink-ops-diff.sh`, size) | 6,571 -> 3,948 before (5a95a9e boink) and after: equal. TodoMVC 200 -> 149, jsbench 12,027 -> 12,015, both the same |
| Sizes (`scripts/perf-record.sh sizes`) | every size equals the record (`outer_tpl` 70,547 B, budget 70,592 B) |

### X2.4 Mutants (each in a capped scope with a time limit)

| Mutant | Result |
|---|---|
| The task writes the model outside its writers: `io.write!(\|m\| { ..m, error: "outside" })` in `search!` (golden `writers`) | `roc check`: type mismatch at the task (`io : Io({})`) |
| `ctx.at` without `error`, the task's `Search` still has it | `roc check`: type mismatch at the wrapper call |
| Token emission: a group's paths as separate tokens (`>/busy >/error`) | `writers_tpl_test`: `Mismatch(Group, "start\|")` |
| Token emission: no writer tokens in the handler's `a` | `Mismatch(BusyCalls, "7")` |
| Token emission: writer index off by one in the wrapper | `Mismatch(Busy, "")` |
| Token emission: no writer tokens leading a task node's `b` | `Mismatch(Load, "")` |

## AW1 result: the await block in core and the web platform

Built 2026-11-27 on `f2d69fa` and rebased on `5940965` (V1), as 4.3 and the AW1 row of section 5, with C5's separate `Await` variant (AW0c decision (a)). Core and the web platform only: no engine or host code changes (AW2).

### AW1.1 What was built

| Part | Change |
|---|---|
| `View` | `Await(Out.Text(s), View(s), (Str, Ctx(s), (View(s) => {}) => {}))`; `View.await(key, task!, pending, then, catch)`; `View.render_in(view, model, env, law)` (law mode: each await part between the bytes 2 and 3). The static render shows the pending part |
| `View.await`'s task | Runs with `ctx.run!` on the pending block's `Ctx` and gets `io.effects()` (X2b's `Io.effects`: it reads `{}` and writes nothing, with no host call). AW0b's prototype zoomed the `Ctx` to `{}` with a unit zoom; that zoom called the host's `access!` through every lifted zoom with depth 0, which reads the wrong item (or crashes "stale each index") under two nested `each`. `Io.effects` makes no such call, so the depth the `Lift` arm passes is never used |
| `Lift` | The `Await` arm: the key and the pending part lifted, the start given the part's `Ctx`, the settled part lifted |
| `Template` | Op 17 (`text` the key, `act` the start box, the pending part its child), `lower_await(view, ctx, settle!, roots)`, `settled(part, ctx, roots)`. `lower` and `lower_checked` keep their signatures; under them an await stays pending. `Template` and `Template.Op` keep their fields |
| Web platform | `Host.settle! : U32, Box(Template(a)) => {}` (`roc_settle`), declared, not defined by the host (AW2). `view_for_host` is `Template.lower_await(view, ctx_for, settle_for!, Law.settle_roots)`. `Law.settle_roots`: check flavor `[part, TextOf(the law render of the part)]`, the render boxed (AW1.4); release `[part, View.text("")]` (the release `Law` package gets the `core` dependency) |
| `zig/boink/src/flavor.zig` | The `ops` flavor edit finds the new `view_for_host` line (the flavor build stops when its anchor is missing); the snapshot `tests/boink/flavor/web/main.roc` and its five `ops` diffs take the new line. boink's compile output does not change |
| `Html` | `Html.await` (4.4) |
| `Await.scripted` | Also answers the `Io` of a task that runs on it (`Io.of_task`, kind 100 + k): HTTP from the script, packed as `of_task` unpacks it (a body of 12 bytes or more was misread before), the rest as `Io.scripted` |
| `TestHost` | `LAwait` mounts the pending part; a new key mounts it again (the host cancels the task). `TestHost.awaits(h)` lists the awaits ("key", "key settled"). `TestHost.settle!(h, n, aw, next!)` runs await `n`'s start with a `Ctx` whose `send!` runs the task at once with `aw`; the settle mounts the part and calls `next!` (continuation passing: Roc has no mutable cell). A task that ends `Canceled` does not call `next!`. `lawful` checks the law per block (Q5): the page with each settled part masked against the static render in law mode, and each settled part against `View.render_in` of that part at its env |

### AW1.2 Gates

| Gate | Result |
|---|---|
| `roc test` of core | 104 passed (one new expect: `Await.scripted`'s `Io` answer) |
| L3 test app | `tests/native/await_block.roc` (basic-cli, `zig build e2e-native`): 14 steps, the render law at each: pending, settle, a part that reads the model, a handler that captured the value, a new key (pending again), the catch part (404), a canceled task settles nothing, an await under `Html.focus`, two in `each` items (one reads its item, one a network error) |
| Swap test | `tests/native/await_swap.roc` (AW0b's probe on the repo core, `zig build e2e-native`): correct host 0 law failures, `no_swap` 10, `stale` 3, `accept_stale` 0 (not caught, as documented: only AW2's cancel guards a stale settle). Each count is asserted |
| TestHost mutants (each capped) | The settled part not refreshed on a write: caught at step 4 (by the text check and, with it removed, by `lawful`); no swap at settle: caught by `lawful` at step 3 |
| Host-visible types | The web glue regenerated (`roc glue` ZigGlue, into `.tmp/aw1/glue`) against master's with the same generator: the only new layout is `roc_settle(u32, *Template)` and its `Box(Template)` release; no `View`, `Await` or `Io`. The glue file is not committed: the committed one is older than the generator (unrelated changes), and AW2 defines `roc_settle` |
| First await | `aw_one` 93,420 B against `aw_base` 72,112 B: +21,308 B (gate +23.3 KB). `aw_one` imports no `roc_settle`: the release host does not define it, and the link drops the call with no error (AW0b.3); AW2 must define it |

### AW1.3 Size (`scripts/perf-record.sh sizes`, release, `--opt=size`, on `5940965`)

| App | Record (B) | AW1 (B) | Δ | Budget | AW1 row limit |
|---|---|---|---|---|---|
| `counter` | 72,487 | 72,725 | +238 | 73,216 | +400 |
| `jsbench` | 96,461 | 96,817 | +356 | 97,472 | +400 |
| `todomvc` | 119,062 | 120,409 | +1,347 | 120,256 (**over** by 153) | +2.3 KB |
| `stress` | 146,748 | 148,115 | +1,367 | 148,224 | +1.4 KB |
| `shared` | 98,948 | 99,296 | +348 | 99,968 | +400 |
| `widgets` | 325,311 | 325,824 | +513 | 328,768 | +3.9 KB |
| template apps (`outer_tpl`, `jsbench_tpl`, `todomvc_tpl`, size and speed), `runtime.js` | - | equal | 0 | - | AW3: +0 |

The growth is AW0c's C5 growth to the byte (+238, +356, +1,330, +1,367, +348, +513; `todomvc` +17), the same as on `f2d69fa`: V1's raised budgets cover all but `todomvc`, which is over by 153 B. The boxed law render (AW1.4) is in the check flavor only, so these release sizes do not change with it. The budget is not edited: the user decides (06).

Where the bytes go (variants on this tree; each variant built and measured, then undone):

| Variant | counter | jsbench | todomvc | stress | shared | widgets |
|---|---|---|---|---|---|---|
| The platform passes no-op settle and roots (`lower`) | 0 | 0 | 0 | 0 | 0 | 0 |
| The settled part lowered by the platform (`settle!` gets the `View`; `Template.settled` in `main.roc`) | 0 | 0 | 0 | 0 | 0 | 0 |
| The op 17 arm made by `op_with` | 0 | 0 | 0 | 0 | 0 | 0 |
| No `Pf` record and no start box (op 17 with a stub `act`) | -38 | -87 | -153 | -163 | -87 | -79 |
| No op 17 arm in `lower_node` (an await lowers to op 0) | -157 | -274 | -607 | -385 | -212 | -338 |
| ... and no `Lift` arm | -157 | -274 | -959 | -809 | -212 | -338 |
| What is left: the variant in the other `View` matches | +81 | +82 | +388 | +558 | +136 | +175 |

A `--debug` function diff of `counter` puts all of it in the host's `start` (+218 B, the lowering inlined there); no new function. The settle closures, the platform's settle function and `Law.settle_roots` cost 0 in an app with no await (rule 2 of AW0b.2 does not bite: they are only reachable from the start box). No variant cuts a whole arm without dropping the feature: the cost is the arms, as AW0b.4 and AW0c found (no dead-variant removal in Roc). The `Pf` record and the start box are the smallest part (38 to 163 B), and the start box is the carrier itself.

### AW1.4 Allocations: the law render's closure, now boxed

The first AW1 build failed three allocation limits in `e2e-web-2` and `l3-sets` (`tests/e2e/alloc_limits.txt`), in apps with no await:

| Scenario | master (calls, bytes) | first AW1 build | AW1 | Limit |
|---|---|---|---|---|
| `todomvc.add` | 18, 2,048 | 20, 1,744 | 18, 2,048 | 18, 2,048 |
| `todomvc.toggle` | 19, 2,064 | 21, 1,760 | 19, 2,064 | 19, 2,064 |
| `stress.inc` | 135, 28,681 | 140, 24,257 | 135, 28,681 | 135, 29,864 |

These are the updates that lower a part at run time (the derive table of TodoMVC's count, the first "odd" branch of `stress`), on the check flavor (the speed builds of the e2e suite). Found with a trace of each Roc allocation in the update (a temporary host export, not committed): master's lowering allocates blocks of a 152-byte element (160 B, 1,528 B for ten), the first AW1 build the same element at 80 B plus small extra blocks. Measured, each on the speed build: `lower` in place of `lower_await` gives master's counts to the call and the byte; so does the check flavor's `Law.settle_roots` with op 0 as `View.text("")`. The cause is the closure of op 0: `TextOf(|m, env, _| View.render_in(part, m, env, Bool.True))` captures a `View`, and joins the lambda set of every text hole of the app, so the captures of the lowering's closures got a new layout, used in every update that lowers a part, await or not. The fix: the check flavor boxes the render (`Box.box(|m, env| View.render_in(part, ...))`) and the hole's closure captures only the box. All three are back to master's counts; the limits are not changed. The release flavor's op 0 is `View.text("")` and never had the cost.

An earlier bisection in this row blamed "any twelfth `View` variant". It was wrong: each of its steps kept the check flavor's `settle_roots`. AW0c's shared form (`Hold([Derive, Await])`, eleven variants) was tried too: `todomvc.add` 22 calls, worse.

### AW1.5 Left for later rows

| Row | What |
|---|---|
| AW2 | `roc_settle` in the web, desktop and DVUI hosts; op 17 in the engine (the engine has no op 17 yet, so an app with `Html.await` runs on no host yet: AW1 adds no web example with an await); the cancel gate. The web glue is made again then |
| AW2 | The desktop platform lowers with `lower_checked`, so its awaits stay pending until it uses a settling lowering |
| Later | `Lift.up_all` (`each_policy`) and `Lift.writer_in` (`memo`) do not look into an await's parts, as for `Derive` |


## Y0c result: where `Writer(a)`'s bytes at `--opt=speed` go

Measured 2026-11-27 on `d764c9b`, roc nightly-2026-11-15-f25da45, release flavor, every build capped (16 GB, no swap) in the shared lock. No tracked file changed except this section and the Y0c row. Files (untracked), all in `.tmp/y0c/`: `apps/` (Y0's `sm`, `sw`, `sww` on today's core; minimal probes `m1` to `w6`; reproduction attempts `r1` to `r5`); `probe.patch` (Y0's `Io.writer`, for `sw` only); `funcs.py` (function sizes from the name section), `dis.py` (a wasm call graph and body listing), `cmp.py` (a function diff); `irbuild.sh` (a build that copies roc's bitcode from `ROC_CACHE_DIR` before roc deletes it, then `zig clang -cc1 -emit-llvm` turns it into text) and `ir/dupsw.py` (switches whose cases all call one function); `Io.f2.roc`, `Io.f3.roc`, `Io.fix1.roc` (the workarounds below); `repro/` (the reproduction).

### Y0c.1 The deltas on today's master

| App | `--opt=size` | Against `sm` | `--opt=speed` | Against `sm` |
|---|---|---|---|---|
| `sm` (one `Io(Model)` task) | 90,527 | - | 113,133 | - |
| `sw` (`Io(a)` writers) | 92,107 | +1,580 | 114,045 | +912 |
| `sww` (`Writer(a)`) | 90,575 | +48 | 114,886 | **+1,753** |

Every app is about 3.2 kB larger than in Y0b (the host has grown since `5eec6e2`); the deltas are those of Y0b to the byte.

### Y0c.2 Function diff (`--debug`, speed)

`--debug` keeps the name section. Its builds differ slightly from the plain ones (one function more, code 657 B larger in `sm`), so the totals are those of the `--debug` builds; the deltas agree within 20 B. Roc functions have hashed names, so they are matched by size and by their callees.

| Part (wasm code bytes) | `sm` | `sww` | Δ |
|---|---|---|---|
| `roc_builtins_str_split` as its own function | 0 (inlined once) | 1,388 | **+1,388** |
| Refcount helpers (`roc_llvm_rc_*`) | 4,667 | 5,160 | +493 |
| Roc functions | 34,199 | 34,048 | -151 (the task +98, the reply dispatcher -247) |
| Code section | 108,263 | 109,993 | +1,730 |

The search's `shown` write calls `Str.split_on`. In `sm` the reply dispatcher has it once, and LLVM inlines `str_split` there. In `sww` the dispatcher has the same `shown` write body twice, with identical code and only the branch depths different. So `str_split` has two call sites, and LLVM keeps it as its own function. The dispatcher's `br_table` has 9 entries in `sww`: 8 arms for 4 written writer types, plus the default.

### Y0c.3 Cause: the Roc compiler makes two identical members of one lambda set

In the bitcode before LLVM's passes, the closure that `Io.of_task` gives the host (`|a, env, _| f(a, env)`, applied through the platform's boxed `after_task`) switches on the lambda-set tag of `f`. In `sww`, `f` has two members for each writer type, tags 0 and 1. Both members call the same specialization of `writer_access`'s inner closure `|s, _| lens.modify(s, f)`, with the same arguments. The default case is `roc_runtime_error`. The minimal one-writer probe `w1` has one such pair, and `sww` has four. `m1` (`Io(Model)`), `sw` (`Io(a)`) and `w6` (`Io.focus`) have none. Every web app, `sm` too, has one other such pair in platform or core code; it is not attributed here.

| What changes (`w1`: one `Writer`; `w4`: `Io.writer_access` called from the app; `sww`) | Duplicate member |
|---|---|
| As in core: `tag = 256 * (k + 1)`, then `(io.write!)(mode + tag, \|s, _\| lens.modify(s, f))` | Yes |
| Only the write path (modes 2 to 4 removed) | Yes |
| No `tag` (`mode + 256`, `mode`, or `0`) | No |
| `tag` kept; the inner closure gets `\|a\| f(a)` in place of `f` | No |
| `256 * (k + 1)` computed inside the call (F3); or the inner closure made by a top-level `through(lens, f)` (F2) | No |
| `read!` and `when!` removed from `Writer` | Yes (`w1` the same to the byte) |
| `Writer.write!` passes `\|a\| f(a)` | Yes, and larger (`--debug`: `w1` +66 B, `sww` +428 B) |

What triggers it: a returned closure that captures a let-bound value (`tag`) and passes its own argument into the closure that it hands to a stored function, where that closure is later called through a box. `.tmp/y0c/repro/` reproduces it without core. `dup.roc` has the duplicate pair and `nodup.roc` does not; the two differ in one line, the captured `tag`. Without the box (`apps/r5.roc`) there is no duplicate. This is the compiler's lambda-set specialization, not our code. Nothing was filed upstream.

### Y0c.4 Attribution of +1,753 B, and the workarounds

| Build of `sww` | `--opt=size` | Against `sm` | `--opt=speed` | Against `sm` |
|---|---|---|---|---|
| Core as on master | 90,575 | +48 | 114,886 | +1,753 |
| F3: `(io.write!)(mode + 256 * (k + 1), ...)`, no `tag` | 90,931 | +404 | **113,455** | **+322** |
| F2: the inner closure from a top-level helper | 90,931 | +404 | 113,455 | +322 |
| The inner closure gets `\|a\| f(a)` | 92,269 | +1,742 | 114,012 | +879 |

| Part of the speed delta | Bytes |
|---|---|
| The duplicate lambda-set members (master minus F3): `str_split` out of line (+1,388), and each written writer type's body twice in the reply dispatcher | **1,431** |
| What a writer costs without them (F3 against `sm`): code +290 (refcount helpers for the writer closures' captures +406, Roc functions -168, `--debug` figures), data +26, other sections +6 | 322 |
| Total | 1,753 |

At `--opt=size` the duplicates are in the bitcode too. LLVM keeps each body out of line once and calls it from both arms, so they cost little: +48 B against `Io(Model)`. Without the duplicates (F3), LLVM inlines each single-use body into the dispatcher, and that is 356 B larger (`--debug`: one 3,372 B function in place of 1,356 + 1,049 + 389 + 189 B).

`Io(a)` writers, +912 B at speed: no duplicate members (checked in the bitcode). The reply dispatcher is +607 B (one arm per `Io(a)` type, through the focus chain), the task +156 B and the refcount helpers +104 B. This is Y0's cause: one `Io(a)` instance per field type.

### Y0c.5 Decision: no code change

The cause is in the compiler. The workarounds found trade size for speed: F3 saves 1,431 B at speed and costs 356 B at `--opt=size`, the setting of every budget except `jsbench_tpl`. No budgeted app builds a `Writer` today (only `examples/writers/app.roc` and the test apps), so neither form moves a gate. F3 is one line in `Io.writer_access`, keeps the API and the design, and is ready (`.tmp/y0c/Io.f3.roc`) if speed builds of writer apps matter more than size builds. It can also go once the compiler no longer duplicates the member; `repro/` checks that.

## Y0d result: the "one more pair" in every web app, and the pairs in other apps

Measured 2026-11-27 on `7a29bf2`, roc nightly-2026-11-15-f25da45, release flavor, every build capped (16 GB, no swap) in the shared lock. No tracked file changed except this section and the Y0d row. Files (untracked), all in `.tmp/y0d/`: `dupsw2.py` (a stricter `dupsw.py`, below), `where.py` (a function's or a block's source places from the `!dbg` metadata, with the `inlinedAt` chain), `attr.sh` (both, for every hit), `irb.sh`/`inner.sh` (Y0c's `irbuild.sh` for any app path, the bitcode grabbed inside the lock), `dbgb.sh`; probe apps `apps/e1` to `e7`; `Template.v1.roc`, `Template.b1.roc`, `Lift.l1.roc` (the variants below); `batch*.out` (the sizes).

### Y0d.1 The pair Y0c saw is not a duplicate lambda-set member

Y0c's `dupsw.py` matches the switch cases by the sequence of functions they call, not by their arguments. In `sm` its one two-case hit is `Template.lower_attr` (`packages/core/Template.roc` 188-197): the `Hole` and `On` arms both call `op_with` and `List.append`, with different arguments (the `On` arm also builds `act_box`). Two distinct `match` arms, so nothing to remove. Its two three-case hits are the arms of `lower_node`'s first `match` (lines 139-161) that call `op` or `op_with`; also distinct.

`dupsw2.py` compares the instructions of each case's first block, with `!dbg` dropped and the values defined in the block and the allocas renamed by order of first use (other values keep their names). It finds every duplicate Y0c found (`w1` one pair, `sww` four, the repro's `dup.roc` one) and not the three hits above.

### Y0d.2 What every L3 web app does have: one or-pattern, copied per alternative

`dupsw2.py` finds one group in every app with `lower_node` (`sm`, `sw`, `sww`, `m1`, `w1`, the repro apps, `counter`, `jsbench`, `todomvc`, `stress`, the `each` probes): `lower_node`'s second `match`, line 174,
`Each(_, c) | EachBy(_, _, _, c) | Show(_, c) | Keyed(_, c) | Await(_, c, _) => $todo = $todo.append(c)`.
Roc lowers an or-pattern as one switch case per alternative, each taking `c` out of its box (load, copy 64 B, `incref`, `decref` the box), then one jump to the shared body. Where the alternatives keep the child at the same offset, the cases are identical. This is not a lambda-set member: it is the pattern compiler, and LLVM does not merge the cases (the `--opt=size` wasm of `sm` has four copies of about 70 B behind four `br_table` targets; at speed, four of about 195 B). Template apps (`todomvc_tpl`, `outer_tpl`) lower no view at run time and do not have it.

Which alternatives are identical depends on the app's `View` layout: in `sm` and `counter` `Await`, `Each`, `EachBy` and `Show` (child at offset 0; `Keyed` has its `Str` first); in an app with `each` (`e1` to `e7`, `jsbench`), `Await`, `EachBy` and `Show` (offset 16), and `Each` differs too.

| Variant of line 174 | `sm` size | `counter` | `jsbench` | `todomvc` | `stress` | `shared` | `widgets` | `todomvc_tpl` | `sm` speed | `todomvc` speed |
|---|---|---|---|---|---|---|---|---|---|---|
| Master | 90,527 | 72,725 | 96,817 | 120,409 | 148,115 | 99,296 | 325,824 | 101,339 | 113,133 | 166,450 |
| V1: `Keyed(_, c)` as its own arm | -147 | -142 | -88 | **+27** | **+27** | -88 | **+27** | 0 | -417 | **+132** |

V1 changes only `lower_node` (`--debug` function diff: `sm` 7,744 to 7,597 B at size, 12,756 to 12,339 at speed; `todomvc` 8,294 to 8,321 at size). With `Keyed` out, the rest of the cases sink into the shared body where they are identical, which is every app without `each`; in an app with `each` they are not, and the second `append` path costs 27 B. No static grouping fits both layouts. So V1 is not free at `--opt=size` (three budgeted apps +27 B) and is not proposed; it is in `.tmp/y0d/v1-not-proposed.patch` if the trade is wanted. `View.is_row`'s or-pattern (`View.roc` 320) gives the same kind of group in apps that build tables at run time (`todomvc`, `stress`, `e4`, `e6`).

### Y0d.3 Real duplicate lambda-set members: run-time `lift`

Per app, with `dupsw2.py` on the speed `--debug` bitcode (pairs of identical members; the or-pattern groups of Y0d.2 not counted):

| App | Pairs | Where |
|---|---|---|
| `sm`, `counter`, `todomvc_tpl` | 0 | |
| `e1`, `e2`, `e3` (an `each` at the top level), `e5` (with an item handler), `e7` (the item chosen by an `if`) | 0 | |
| `e4`, `e6` (an `each` inside a `View.switch` branch) | 10 | Below |
| `todomvc` (the same shape: `todo_list`, its `Html.each` in the filter switch's branch) | 11 | Below; the eleventh is a second pair in `part_box`'s dispatcher (`Template.roc` 228) |
| `jsbench` | 2 | `item_put`'s closure in `lens.modify` (`Lift.roc` 733), reached from `each_sel`'s `put` (168) |
| `stress` | 12 | `Lift.focus` (34) and `each` lifted at run time: `Lens.read` (`Lens.roc` 39) through `lift`'s attribute map and `lift_text` (818), `lift_keys` (821), the branch closure (882), `item_put` (733), `sel_map` (777) through `Ctx.roc` 248 |
| `outer_tpl` | 2 | `Iter.collect` in the generated `Outer.init!` (builtins, app code) |

In `todomvc` (and `e6`, the minimal form) each dispatcher of a lifted closure has the same lifted function twice: `text_box` (`Template.roc` 213) has `lift_text`'s closure (`Lift.roc` 818) twice; `keys_box` (216) has `each_of`'s keys closure (576) and `lift_keys`'s (821) twice each; `diff_box` (283) `lift_diff`'s (826); `act_box` (256) `lift_fn`'s (830); `part_box` (228) `lift_derive`'s (895); the branch dispatcher `lift`'s `|key| lift(branch(key), z)` (882); the zoom's `over` and `take!` (582, 722, 729, 733) and `Lens.modify` (`Lens.roc` 43) twice.

The trigger is `lift` running at run time. A top-level view is evaluated when the app is compiled: in `e2` the bitcode has 5 subprograms from `Lift.roc`, and no pair; inside a switch branch (`e6`) it has 120, and every lifted closure has two members. This is Y0c.3's mechanism in another place (closures that capture the zoom record and pass their arguments into its closures, later called from a boxed host closure); the cause is in the compiler's lambda-set specialization. Two shape changes do not remove it: B1, `branch_box` with its root closure from a top-level `branch_roots` (Y0c's F2 form), and L1, `lift`'s `El` arm with loops in place of `attrs.map(|a| ...)` and `cs.map(|c| ...)`. Both builds of `e6` have the same 10 pairs.

Cost: not measured, as no variant without the pairs exists. At `--opt=size` the duplicate members call one out-of-line function, but each keeps its own arm: in `todomvc`, `text_box`'s dispatcher (2,939 B) has its two `lift_text` arms at 165 B each, and inside them the lifted text's own lambda set again twice. So the pairs are likely worth several hundred bytes in `todomvc` and `stress`, more at speed.

### Y0d.4 Decision: no code change

The pair Y0c reported does not exist (a `dupsw.py` false positive). The identical code every L3 app has is `lower_node`'s or-pattern; splitting it saves 88 to 147 B in apps without `each` and costs 27 B in `todomvc`, `stress` and `widgets`, so it is not free at size. The real duplicate members are in apps that lift at run time (`todomvc`, `stress`, `jsbench`); the two shapes tried leave them. A new row (Y0e) can look for a shape of `Lift`'s closures that avoids them, with `e6` as the probe and a measured size of `todomvc` as its gate. Nothing filed upstream.

## Y0e result: lifted closures capture the zoom fields they call

Measured 2026-11-27 on `a29219c`, roc nightly-2026-11-15-f25da45, release flavor, every build capped (16 GB, no swap) in the shared lock. One code change, in `packages/core/Lift.roc`. Files (untracked), all in `.tmp/y0e/`: Y0d's tools for this worktree (`irb.sh`, `inner.sh`, `dupsw2.py`, `where.py`, `attr.sh`), `try.sh` (a `--debug` speed build and its pair count), `Lift.d1.roc` to `Lift.d7.roc` (diagnostic variants, not shapes to keep), `Lift.c1.roc` to `Lift.c5.roc` (the shapes below), `apps/` (Y0d's `e1` to `e7`; new `p1` to `p3`), `spec_constr.zig` (the compiler pass, read at `f25da45`), `gates/` (the gate logs).

### Y0e.1 Cause: SpecConstr clones a closure whose captures it knows

The compiler's call-pattern specialization (`src/postcheck/monotype_lifted/spec_constr.zig` at `f25da45`, "SpecConstr") writes a worker of a small function (a body under 200 expressions) for a call that passes a known record, tag or closure in an argument the function takes apart. In the worker the argument is a known value. When the worker (or a body the pass rewrites with a known value) makes a closure whose captures are such known values and not plain locals, the pass makes a "callable worker": a new function id for that closure, keyed by its template and its capture ABI. The new id and the original have the same code and layout, so they become one procedure, but they are two members of the closure's lambda set. Where the original stays reachable (from a call the pass could not specialize), both reach one dispatcher: the pair Y0d.3 counted.

In `Lift`, the zoom is that known value: `each_of` passes `item_zoom(...)`, a record of closures, to `lift`; the lifted closures of `lift_text`, `lift_keys`, `lift_diff`, `lift_fn` and `lift_attr` captured the whole zoom `z` and read `z.get`, `z.over` and `z.step` on every call. Y0c.3's trigger (a captured let-bound `tag`) is the same mechanism.

Diagnostic variants on `e6` (speed `--debug`, pairs found by `dupsw2.py`, or-pattern groups not counted; master 10):

| Variant (not kept) | Pairs | What it shows |
|---|---|---|
| D1: no `Derive` and `Await` arms in `lift` | 9 | |
| D3: D1 and no `Switch` arm | 5 | `lift_text` and `lift_keys` pairs gone |
| D5: no zoom reads in `lift_attr` | 12 | not the reads at lift time |
| D6: `lift`'s body padded past 200 expressions | 4 | no `lift` worker, no `lift_*` pairs: SpecConstr's |
| D7: the zoom passed boxed (`Box.unbox(Box.box(item_zoom(...)))`) | 6 | no `lift_*` pairs, but `todomvc` +817 B at size |
| p1 to p3 (`e6` with the lens and item made in the branch; a plain `text_of` in a branch) | 10, 10, 0 | not top-level constants; closures not lifted have no pair |

The newer local compiler (`d13b9d6`, a debug build) did not finish `e6` within the 600 s cap, so whether upstream still does this is not known.

### Y0e.2 The shape: capture the fields, read them at lift time

Each lifted closure captures the zoom fields it calls, read once when `lift` runs, not the zoom: `lift_text = |f, z| { get = z.get; step = z.step; |s, env, d| f(get(s, env, d), env, d + step) }`; the same for `lift_keys`, `lift_diff` (`get`, `step`), `lift_fn` (`over`, `step`) and both closures of `RemoveIf` in `lift_attr`. The API, the types and the zoom are unchanged; a call does one field read less.

| Shape (cumulative) | `e6` pairs | `e6` speed | `todomvc` size | `stress` size |
|---|---|---|---|---|
| Master | 10 | 128,294 | 121,259 | 148,946 |
| C1: `lift_text`, `lift_keys`, `lift_fn` | 7 | 126,915 | 121,005 | |
| **C2: C1 and `lift_diff`, `RemoveIf` (taken)** | **6** | **126,551** | **119,461** | **145,987** |
| C3: C2 and the branch and derive closures rebuild the zoom from its fields | 5 | 126,548 | 119,461 | |
| C4: C2 and `lift_act_with` (`take!`, `put`, `step`) | 5 | 126,036 | 121,117 | |
| C5: C2 without the `lift_fn` change | | | 120,455 | 147,810 |

C3 removes one more pair and saves nothing, at the cost of a record rebuilt in every branch call: not taken. C4 costs 1,656 B in `todomvc`: not taken.

Pairs per app (speed `--debug`, the count of Y0d.3):

| App | Master | Y0e | Wasm (`--debug` speed) |
|---|---|---|---|
| `todomvc` | 11 | 7 | 187,028 to 178,783 (-8,245) |
| `stress` | 12 | 10 | 255,300 to 247,475 (-7,825) |
| `jsbench` | 2 | 0 | 148,702 to 143,375 (-5,327) |

What stays: `each_of`'s keys closure and the item zoom's `over`/`put` closures (they capture the list `lens`, a `Lens` whose fields `Lift` cannot read), `Lens.modify`, `lift`'s branch closure and `lift_derive` (they pass the whole zoom on to `lift`).

### Y0e.3 Sizes (`scripts/perf-record.sh sizes`, against `perf/sizes.tsv`)

| Key | Recorded | Y0e | Δ | Budget |
|---|---|---|---|---|
| web/size/counter.wasm | 73,575 | 73,575 | 0 | 74,240 |
| web/size/jsbench.wasm | 97,666 | 95,754 | **-1,912** | 98,560 |
| web/size/todomvc.wasm | 121,259 | 119,461 | **-1,798** | 121,664 |
| web/size/stress.wasm | 148,946 | 145,987 | **-2,959** | 149,632 |
| web/size/shared.wasm | 100,126 | 99,930 | -196 | 101,056 |
| web/size/outer_tpl.wasm | 72,388 | 72,388 | 0 | 73,024 |
| web/size/widgets.wasm | 326,670 | 323,818 | **-2,852** | 328,768 |
| web/size/jsbench_tpl.wasm | 84,589 | 84,589 | 0 | 85,376 |
| web/size/todomvc_tpl.wasm | 102,188 | 102,188 | 0 | 103,168 |
| web/speed/jsbench_tpl.wasm | 103,782 | 103,782 | 0 | 104,832 |
| web/runtime.js (raw, Brotli) | 82,122, 22,847 | the same | 0 | |

No size grows. The template apps and `counter` lift nothing at run time and are unchanged to the byte. `perf/sizes.tsv` is not updated here (the gate says 5 sizes differ from the record: `sizes --update` when this is committed).

### Y0e.4 Gates

All on `a29219c` + Y0e, in the worktree, one at a time under the shared lock (logs in `.tmp/y0e/gates/`): `test` pass (188 s), `e2e-web-1` pass (428 s), `e2e-web-2` pass (339 s; the allocation limits of `tests/e2e/alloc_limits.txt` unchanged and met), `l3-sets` pass (327 s), `parity-web` pass (59 s), `zig build e2e-templates` with the roc-run-shim pass (22 of 22), `sizes` pass (no size over its budget), `dvui-check` pass (107 s), `blitz-host` pass (191 s), `blitz-test-2` pass (192 s). Nothing filed upstream.

## AW2 result: the await block in the engine and the hosts

Built 2026-11-27 on `4cae492`, as 4.3 (Engine) and the AW2 row of section 5. Engine op 17, `roc_settle` in the web, desktop and DVUI hosts, the cancel on a key change and on a block free, and the render law of a settled block. The size budgets of six web apps do not hold (AW2.4): the user decides.

### AW2.1 What was built

| Part | Change |
|---|---|
| `compile.zig` | `AWAIT` (17): a slot like `SHOW` and `DERIVE` (no pair reset, not an attribute). Its `text` is the key hole, its child the pending part; the start box (`act`) is kept in `Slot.branch` |
| `engine.zig` | `awaitKey` at mount and refresh: the key hole is called; the same key refreshes the part; a new key frees the part (`dropPart`), mounts the pending part (`awaitPart`, with its intro on a refresh) and calls the start with the pending block's handle and the key, through the optional hook `H.startAwait`, with `ACT_DEPS` 0 (the task writes nothing, X2b). `settle(bh, table)`: see AW2.2. `lawPage(static, out)` (check hosts): see AW2.2. `writeFrom` split into `setEnv` and `setOrigin`; `introOf` taken out of `mountNew`; `addEntry` no longer sets `IN_DERIVE` (its derive caller does). The debug check verifies the key of an await. Debug counts `STAT_AWAITS`, `STAT_SETTLES`, `STAT_SETTLE_CALLS` |
| `engine_await_test.zig` (new) | A fake host: 3 key changes give 2 cancels (frees of pending blocks) and 1 settle that calls 1 hole; a settle after a `show` hid the await is dropped and reported; a nested await and `lawPage`; awaits in `each` items with their env and `lawPage` |
| Web host | `startAwait`: the task's owner is the pending block (`CUR_OWNER`), and it is no child of the running task (`CUR_TASK` NONE), so an await mounted by a settle is not canceled when the settling task ends. `roc_settle(block, table)` moves the table out of its box and calls `E.settle`. `render_static` gives the law page (check flavor). The glue `roc_platform_abi.zig` is made again (`roc glue`, as AW1's); it has no gate pair any more, so `PairArg` is a local struct, and keep results are read with `payload_ok`/`payload_err`. `stat_all(4 + k)` (check flavor) gives the await counts: no new export name, which would be a new entry in `main.roc`'s export list and in boink's flavor anchors |
| Desktop | `Native.startAwait` sets `ACT` to the pending block (index NONE, event "await"), so `Host.start!` makes it the owner; `boink_engine_act_writes` is 0 for it. `boink_engine_settle`; `roc_settle` (`hosted.rs`) goes to `tasks::settle_await`, which drops the table of a canceled task and calls the engine on the main stack. `boink_engine_render` gives the law page. A start in record mode (before `sim` or `real`) keeps its act, so an await mounted at init is owned by its pending block, not the root. Glue made again (`scripts/blitz.sh glue`) |
| DVUI | The same: `Desk.startAwait`, `settle`, `tasks.settleAwait`, `roc_settle` in `hosted.zig`, the law page in `render()`, record mode keeps the act (`tasks.recordAct`, the event copied). Glue made again |
| Desktop and DVUI platforms | `Host.settle!`, `"roc_settle"` hosted; `view_for_host` is `Template.lower_await_checked(view, ctx_for, settle_for!, settle_roots)` (new in core: `lower_await` with the checked attribute lowering); `render_for_host` renders in law mode. `zig/boink/src/flavor.zig`'s desktop anchor and `tests/boink/flavor/blitz/` take the new line |
| `scripts/hosted-check.py` (new) | Each name in a platform's `hosted { }` block must be a global symbol the host defines (wasm object: its linking symbol table; native: `nm -g --defined-only`). Run by `scripts/e2e-web.sh` (the four web host flavors), `scripts/blitz.sh host` and `dvui-test-engine`. On the main checkout's web host it reports `defines no roc_settle` |
| Tests | `examples/settles/app.roc` and `tests/e2e/settles_test.roc` (web, part 1); `tests/dvui/apps/awaits.roc` with `tests/dvui/sched/awaits.scm` (`spec-dvui`) and its desktop port `tests/blitz/sched/apps/awaits.roc` (`scripts/blitz.sh sched`, parity with the DVUI golden). `tests/e2e/await_swap_test.roc` models the engine's stale guard: `accept_stale` is now caught (1 broken promise) |

### AW2.2 Choices made here, and why

| Choice | Why |
|---|---|
| The pending block owns the task | The existing rule for tasks a block owns does the cancel: a new key frees the pending block, a `show`, an item removal or a parent free frees it too, and each host's free cancels the block's tasks and their `io.run!` children. No new cancel path in any host |
| The start goes through a host hook (`startAwait`), not a handler act | The engine calls the start with the block handle; only the host knows how it names a task's owner (web `CUR_OWNER`, desktop and DVUI `ACT`). The hook is optional, so a host without tasks needs nothing |
| A settle frees the pending block, which cancels the settling task (R7) | The settle is the task's last act; its end is `end (canceled)` and writes nothing. A separate "settled" task state would be a new host rule for the same result |
| Stale guard: the block must be the live pending part (its slot of kind await, the slot's child template, the slot's kid); else the table is dropped and the check host reports a broken promise | The cancel is the real guard (AW0.3); the check catches a host whose cancel is broken, which the render law cannot (`accept_stale`). The kid test is redundant with the other two (an equivalent mutant, AW2.3); it stays as a cheap assertion |
| The settled part is an entry of the slot (`addEntry`, from op 1), compiled per settle | The switch cache's eviction frees it with no new code. Each settle has a new table (a closure over a new value), so there is nothing to look up by key (4.3, AW0.6 row 10) |
| Only the settled part's holes are called | `STAT_CALLS` is reset and only the part mounts, at the slot's anchor with the env of the await's block. The web test asserts 2 (its count hole and its nested await's key hole); the engine test 1 |
| Await parts never revive | A revived pending block would bring back a task that was canceled |
| Nested awaits started while a settle mounts are no children of the settling task | That task ends right after the settle and would cancel them (web: `CUR_TASK` NONE in `startAwait`; desktop and DVUI: `ACT` wins over the current task) |
| Render law: `lawPage` | The static render in law mode marks each await part (bytes 2 and 3); the engine replaces each mark, in document order with the live awaits, by the render of the settled table's op 0 at its block's env (recursively, for nested awaits), and strips the marks. Hosts compare the live view with that page, so the JS and Rust canons do not change |
| The settled table is moved out of its box | The engine keeps the table; the box is freed (incref of the lists first when the box is shared) |
| Record mode keeps the act of a start | An await mounted before `sim` would otherwise be owned by the root, and a key change would not cancel it (the first desktop run showed it: `t1 start [init]`, no cancel) |

### AW2.3 Gates (each capped, one at a time; base `4cae492`)

| Gate | Result |
|---|---|
| `test` | pass, 169 s (engine 94 tests with `engine_await_test.zig`) |
| `e2e-web-1` | pass, 407 s (`settles_test`: 4 starts and 3 settles at mount; key b then c: `Loading b`, tasks 1, then `c:"after 300" n=0`; starts, settles, settle calls 7, 4, 2; compiles +1; the nested await settles; tasks 0, so the `io.run!` child of "a" (5 s) was canceled; a write after the settle; a new key under `focus`; a hidden await: no settle after 1.7 s; law ok) |
| `e2e-web-2`, `l3-sets`, `parity-web` | pass (297, 298, 56 s) |
| `e2e-templates`, `boink-test` (zig steps, roc-run-shim) | pass (21 of 21; 285, 60 s) |
| `blitz-host` | pass (hosted-check: 15 hosted functions of `libhost.a`) |
| `blitz-test-1`, `-2`, `-3` | pass (288, 154, 119 s; `awaits`: golden equal at seed 0 and to the DVUI golden, steps at seeds 1 to 20) |
| `dvui-check`, `dvui-test-engine`, `dvui-tpl` | pass (80, 79, 62 s; hosted-check: 14 hosted functions of the DVUI host object) |
| `dvui-test-sched` (zig step) | pass (30 runs, `awaits` at speed and dev) |
| `await_swap_test` | correct host 0; `no_swap` 10, `stale` 3 (law); `accept_stale` 1 broken promise (the engine's stale guard) |
| `sizes` | **fail**: 6 apps over budget (AW2.4) |

Mutants (each capped, with a time limit; `.tmp/aw2/mutant-*.log`):

| Mutant | Caught by |
|---|---|
| The settle frees no pending block | engine tests |
| `lawPage` keeps the pending render of a settled part | engine tests |
| A key change frees no part | engine tests |
| The settle refreshes the whole parent block | engine tests, `settles_test` (`7\|4\|9`) |
| Web: the task's owner is not the pending block | `settles_test` (KeyB) |
| Web: an await started in a settle is a child of the settling task | `settles_test` (Nested) |
| Web: `render_static` without the law page | `settles_test` (RenderLaw) |
| Desktop: `startAwait` sets no `ACT` | desktop sched `awaits` |
| Desktop: record mode drops the act | desktop sched `awaits` |
| DVUI: `startAwait` sets no `ACT` | `dvui-test-sched` `awaits` |
| `accept_stale` (`await_swap_test` host) | the modeled stale guard (1) |
| The stale guard without its kid test | not caught: equivalent (a live pending block whose slot and template match is that slot's kid) |

### AW2.4 Size (`scripts/perf-record.sh sizes`, release, `--opt=size`)

| App | Record (B) | AW2 (B) | Δ | Budget |
|---|---|---|---|---|
| `counter` | 72,725 | 73,476 | +751 | 73,216 (**over** by 260) |
| `jsbench` | 96,817 | 97,567 | +750 | 97,472 (**over** by 95) |
| `todomvc` | 120,409 | 121,160 | +751 | 121,664 |
| `stress` | 148,115 | 148,847 | +732 | 149,632 |
| `shared` | 99,296 | 100,027 | +731 | 99,968 (**over** by 59) |
| `outer_tpl` | 71,538 | 72,289 | +751 | 72,256 (**over** by 33) |
| `widgets` | 325,824 | 326,571 | +747 | 328,768 |
| `jsbench_tpl` | 83,740 | 84,490 | +750 | 84,480 (**over** by 10) |
| `todomvc_tpl` | 101,339 | 102,089 | +750 | 101,376 (**over** by 713) |
| `jsbench_tpl` (speed) | 102,753 | 103,627 | +874 | 103,680 |

The growth is the engine's, the same in every app (template apps too). The release web host object's code (function bodies by symbol, `.tmp/aw2/objfuncs.py`, against the main checkout's host, whose host code equals `4cae492`'s): +1,605 B. By function: `awaitKey` +567, `settle` +387, `roc_settle` +205, `decrefBoxWith` +132 (the box release), `awaitPart` +129, `introOf` +120 (out of `mountNew`, -88), `setEnv` +476 and `writeFrom` -464 (+12), `RocListWith.incref` +59; the rest renames. An app with no await links no `roc_settle`, `settle` or box release (about 780 B), so it pays about +750 B: under K1's derive slot (about +1.6 KB per web app), over the user's default of +1,000 B engine growth only in the object, not in any app. Six budgets do not hold; they are not edited. The user decides (raise them, or ask for a smaller await slot).

### AW2.5 Left for later rows

| Row | What |
|---|---|
| AW3 | boink's `{#await}`. The dev swap (`devSwap`) does not handle op 17 yet: a swap of a template with an await is not tested. Done: "AW3 result"; the `devSwap` hunk is not applied (AW3.6) |
| AW2c | Settled parts are compiled per settle, not cached. Done: "AW2c result" |
| Later | `Template.lower_await_checked` is a new public core function (desktop, DVUI) |

## AW2c result: settled parts kept by shape

Built 2026-11-27 on `231c8ab`, as the AW2c row of the consolidate doc (AW0.6 row 10, AW2.5). A settle whose table has the shape of a part compiled before uses that part's template: no compile. Only `hostlib/engine/` changed, with its tests, `examples/settles/app.roc` and `tests/e2e/settles_test.roc`; no host code.

### AW2c.1 What was built

| Part | Change |
|---|---|
| `settle` | The pending part goes first (`dropPart`), then `settledPart` gives the template, then the part mounts with block kind `settled` and the table's bytes in its `key` |
| `settledPart` (new) | The key of the entry is a hash (FNV-1a) of the shape: the code and the `a` and `b` texts of ops 1.. . It looks in the bucket of (template, slot, key) for an entry whose table has the same shape (`sameShape`, K2's test: the same codes, `n` and static texts, and no list, switch, subscription, handler, derive or await). Else a new entry (`partEntry`) |
| `partEntry` (new, from `childTemplate`) | Marks the reader ops of the table `CHILD_READER`, takes a reference to the table for the entry, and compiles from op 1. The derive child uses it too |
| `childFn` | A reader op of a settled part calls the same op of its block's own table (`tableOf(blk.key)`); of a derive child, its derive's table, as before |
| `Kind.settled` (new) | A part that keeps its table in `key`. `freeBlock` drops it; `scopeOf` treats it as a part; a settle to a settled block is stale (only `part` is pending) |
| `tableOf(key bytes)` | Takes the bytes, so a slot state (derive) and a block (settled part) use the same form |
| `lawPage` | The render of op 0 of the block's own table, not the entry's |

### AW2c.2 Choices, and why

| Choice | Why |
|---|---|
| Key: op codes and static texts, as K2 | The functions of a table are closures over a new value at every settle, so they cannot be the key. A part of the same codes and texts compiles to the same template. The reader ops call the table of their block, so no closure of the table the entry was compiled from runs again |
| Parts with a handler, list, switch, subscription, derive or nested await are not reused | Their compiled templates keep functions of the table they were compiled from (K2's rule, `keepsShape`). They compile per settle, as in AW2. `examples/settles/app.roc`'s `#main` part has a nested await, so it still compiles once per settle |
| Lifetime: the slot's switch cache, not the await's life or a global table | An entry is an entry of the await slot (as in AW2): unused when no block shows it, kept up to UNUSED_MAX (16) unused entries, the oldest freed after that (`evict`, `freeEntry`, `H.dropLowered`). A global table as H1's `record` would keep parts of freed templates; a per-await life would drop the part at each new key, which is the case to reuse |
| The entry keeps its own reference to its table | The block whose table the entry was compiled from can go first; the entry's `Hole.name` pointers stay valid. The freed block drops only its own reference |
| Each settled block keeps its table (in `key`) | Two blocks can show one entry with different values (two `each` items). `key` is empty for a part, so no new field; a derive keeps its table the same way |
| A hash key, not one chain for the slot | With one await in each of many items, each settle would compare every entry of the slot. The hash costs about 100 B |
| `Kind.settled`, not a test of the entry's slot kind | `freeBlock` runs for every block. A test of the entry's slot was +136 B, the kind +48 B |
| The pending part is freed before the lookup | Its free can evict unused entries (a switch in the pending part); the entry found must not be one of them |

### AW2c.3 Compile counts

| Case | AW2 | AW2c |
|---|---|---|
| Engine test: a second settle of the same shape (new key, another value) | 1 | 0 |
| Engine test: a nested-await shape, then static texts "x", "y", "x", then the plain shape after a hide and show | 1, 1, 1, 1, 1 | 1, 1, 1, 0, 0 |
| Engine test: two `each` items settle with one shape | 2 | 1 (one template, two tables) |
| `settles_test`: `#main` settles "c", then its nested await | 1, 1 | 1, 1 (a nested await: not reused) |
| `settles_test`: `#lang` "fr", back to "en", "fr" again | 1, 1, 1 | 1, 0, 0 (compiles over the test: 5 before, 3 now) |

### AW2c.4 Mutants (each capped, `timeout 300`; `.tmp/aw2c/mut/`)

| Mutant | Caught by |
|---|---|
| `wrong_shape`: the lookup takes an entry by its key alone (no `sameShape`) | engine test: a second part with a nested await reuses the first one's template (compiles 5, not 6) |
| `shape_no_texts`: neither the key nor `sameShape` reads the static texts | engine test ("y" after "x": 0 compiles, not 1); the K2 derive test |
| `no_entry_ref`: the entry takes no reference to its table | engine tests: write after free once the first block goes (also with the derive tests left out) |
| `stale_table`: a settled part's holes call the table its entry was compiled from | engine tests (`v1`, not `v2`; the second item shows `v3/1`) |
| `no_part_drop`: `freeBlock` keeps a settled part's table | engine tests: the test allocator reports the tables as leaks |
| `law_entry`: `lawPage` renders op 0 of the entry's table | engine tests (`<b>v1</b>`, not `<b>v2</b>`) |

The hash key is not a guard: a hash that ignores the texts with `sameShape` intact is only slower (an equivalent mutant, not run).

### AW2c.5 Size

Release web host object (`platforms/web/targets/release/wasm32/host.wasm`), function bodies by symbol (`.tmp/aw2c/objsz.py`, `fdiff.py`), against `231c8ab`: engine code 42,998 -> 43,714 B, **+716 B**. By function: `settle` +554 (with `settledPart`: the hash and the lookup), `sameShape` +382 and `deriveChild` -359 (now outlined: two callers), `partEntry` +237 and `childTemplate` -213, `childFn` +58, `freeBlock` +48, `awaitKey` +11, `awaitPart` -2. An app with no await links no `settle`: about +160 B. Tried and not kept: `findEntry` with a shape argument (+132 B in every app), the entry's slot kind tested in `freeBlock` (+136 B; `Kind.settled` is +48 B). The app sizes (`scripts/perf-record.sh sizes`) were still running at hand-back.

Per app (`scripts/perf-record.sh sizes`, release): an app with no await pays +99 B (counter 73,575, jsbench 97,666, todomvc 121,259, stress 148,946, shared 100,126, outer_tpl 72,388, widgets 326,670, jsbench_tpl 84,589, todomvc_tpl 102,188 B); the speed build of jsbench_tpl +155 B.

### AW2c.6 Gates (each capped, one at a time; base `231c8ab`)

| Gate | Result |
|---|---|
| `test` | pass, 199 s (before the last engine-test step was added; the engine tests pass alone after it: 101 of 101) |
| `e2e-web-1` | pass, 405 s (`settles_test` with the new compile checks) |
| `e2e-web-2`, `l3-sets`, `parity-web` | pass (340, 338, 55 s) |
| `e2e-templates` (zig step, roc-run-shim) | pass (22 of 22) |
| `blitz-host`, `blitz-test-1`, `-2`, `-3` | pass (145, 312, 160, 137 s) |
| `dvui-check`, `dvui-test-engine`, `dvui-tpl`, `dvui-test-sched` | pass (84, 98, 71, 134 s) |
| `sizes` | every size-build app +99 B, within budget; `web/speed/jsbench_tpl.wasm` 103,627 -> 103,782 B (+155 B), over its budget of 103,680 B by 102 B; the user raised it to 104,832 B (measured + 1 %, rounded up to 64 B; 2026-11-27) |
| `test` (rerun on `231c8ab` + AW2c with the last engine-test step) | pass, 259 s |

## AW3 result: `{#await}` in boink

Built 2026-11-27 on `a29219c` (AW2c), as 4.1 and the AW3 row of section 5. boink parses `{#await}`, emits the `View` node `Await` (as `View.await` of L3) and op 17 in the op list, and its settle goes through a new second argument of `ops`.

### AW3.1 Syntax

| Form | Meaning |
|---|---|
| `{#await t}pending{:then v}ok{:catch e}error{/await}` | `t` is a task `\|io\| ...` of type `Io({}) => Try(v, [Canceled, ..e])`. Each part may be empty or left out (then nothing shows); `{:catch}` without a name binds nothing |
| `{#await t then v}ok{/await}` | The short form: no pending part. A `{:then}` in it is an error |
| `key={e}` after the task (both forms) | The key hole is `e` (a `Str`); its read set is the names of `e` |
| No `key=` | The key hole is `Str.inspect` of the field and `model` names that `t` reads (`Str.inspect((a, b))` for two, `""` for none); its read set is those names |
| `v`, `e` | A parameter of the part's function, constant in the part. The task of an await nested in the part can read it; it is not in that await's default key (a new value mounts the part again) |

Errors (each with an error golden `tests/boink/err_await_*`):

| Title | When | Golden |
|---|---|---|
| `AWAIT` | no task (`{#await}`) | `err_await_empty` |
| `AWAIT` | `key=` without braces, unclosed or empty | `err_await_key` |
| `AWAIT` | a part other than `{:then}` and `{:catch}` (`{:else}`) | `err_await_part` |
| `AWAIT` | `{:then}` in the short form | `err_await_then` |
| `AWAIT` | `{:then}` after `{:catch}` (`err_await_order`); a part twice (no golden) | `err_await_order` |
| `AWAIT TASK` | the task reads an `{#each}` item, its index, `selected` or a prop | `err_await_task` |
| `AWAIT COMPONENT` | an await in a component (html has it since AW6.3, DVUI since AW6.3d: the error and its golden are gone) | `err_await_component` (removed) |
| `NAME CLASH` | a part value with the name of a field or a template name | `err_await_clash` |
| `NAME CLASH` | a part value with a name of the generated code (`d`): the message names its role in the generated code and gives another name (AW8) | `err_await_name_d` |
| `ONE ROOT` | a part with two or more roots: the message gives the number of roots and tells you to wrap them in one element (AW8) | `err_await_two_roots` |
| `EACH SOURCE` | an `{#each}` over a part value | `err_await_each` |
| `AWAIT TARGET` | a schema with `awaits` false (macOS; DVUI until AW6.1a) | unit test in `gen.zig` |

### AW3.2 What was built

| Part | Change |
|---|---|
| `parse.zig` | `Node.await_` (`task`, `key`, `pending`, `then_`, `catch_`, `short`); `awaitBlock` reads the head (the task ends at a top-level `then` or `key=`) and the parts; the messages above. UNKNOWN BLOCK lists `{#await}` |
| `gen.zig` | `analyseAwait`: the task's bindings, the key hole (default or `key=`), the parts with their value as a binding of kind `part`. View: `Await(key, pending, boink_await_K)` with `boink_start(task, then, catch)` (a start that reads the model with `io.read!`, runs the task with `Io.effects`, settles `then(v)` or `catch(e)`, and settles nothing on `Canceled`). Ops: `{ c: 17, ..., i: key hole, j: await }` then the pending part; `boink_op` arm 17 boxes the start through `boink_aw(j, ctx, settle!)`. Each part is a function `boink_part_P(v...)` with its own tables `boink_texts_pP`, `boink_keys_pP`, `boink_acts_pP`; nested parts take the chain of outer values. `boink explain` gives the key row of each await (its read set) and marks holes and handlers of a part as all (AW3.4) |
| `ops` | `ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)` for every app: the second argument is the platform's settle of a part `View`. A template with no await ignores it (`boink_template = \|boink_cx, _boink_settle!\|`) and imports no `Io` |
| `flavor.zig` | The web ops flavors call `ops(ctx_for, \|block, part\| settle_for!(block, Template.settled_await(part, ctx_for, settle_for!, Law.settle_roots)))`; desktop the same with `Template.settled_await_checked` and `settle_roots`. Flavor goldens made again |
| Core | `Template.settled_await` and `settled_await_checked`: lower a settled part `View` with the settle and the roots, as `Template.settled` does |
| macOS | `platforms/macos/main.roc`: `ops(ctx_for, \|_, _\| {})` (no await on macOS yet) |
| Apps | Every `ops` annotation and hand-written `ops` takes the settle (template apps, `examples/derived/app.roc`, `examples/macos/counter`, desktop `labels.roc`, `mutant.roc`, the `tests/boink` apps) |
| `scope.zig`, `lsp_analyze.zig` | Part values in scope (kind `value`); hover "the value of the task (`{:then}`), constant in its part"; completion of `#await`, `:then` and `:catch` in an await, and `await` after `{/` |
| `markup.zig` | Dev level 2: an op 17 in the root list needs a build (`.build = "an await in the root list"`), as long as `devSwap` does not take op 17 (AW3.6) |
| Grammar | `editors/tree-sitter-boink`: `await_start`, `then_tag`, `catch_tag`, highlights (Zed copy the same), a corpus case. The corpus passes 16 of 16 |
| Example | `examples/search_tpl` (search with error and retry), `tests/e2e/search_tpl_test.roc` (part 2, `e2e-templates`, `parts.txt`) |
| Goldens | `tests/boink/await` (`Users.boink`: a default key, a `{:then}` part with handlers, a `ctx` handler, an each over the model, a nested await that reads the outer value, a catch with retry, `key=`, a bare `{:catch}`, the short form; `TestHost` gives the keys `["1", "1/0", ""]` and the law), 9 error goldens, the unit test `await (AW3)` |

### AW3.3 Hole calls (`tests/e2e/search_tpl_test.roc`, check host)

| Step | Checked |
|---|---|
| Mount | 2 starts, 2 settles (`a: "after 300" n=0`, `"after 100"`), tasks 0, law |
| Query "slow", then "b" | `Searching slow`, tasks 1; `Searching b` at once; then `b: "after 300" n=0`; starts, settles, last settle calls 4, 3, 2 (the settle calls only the 2 holes of the `{:then}` part); tasks 0 (the slow task was canceled); law |
| `inc` after the settle | `n=1`, `count 1`; 4 hole calls: `count`, and the 3 holes of the two settled parts, which read all (AW3.4); law |
| Query "fail" | `Status(404)` in the `{:catch}` part; starts, settles, last settle calls 5, 4, 1; law |
| Retry | `Searching fail` at once, 5 hole calls (the handler is in a part, so it writes all); then `fail: "after 300" n=1`, starts 6, settles 5, settle calls 2, no `#error`; law |
| Short form | `key={"once"}`: one start for the whole test |

### AW3.4 Choices made here, and why

| Choice | Why |
|---|---|
| The settle is a second argument of `ops` | The op list is built once from `ops(ctx_for)`; a part's start needs the platform's settle, which only the platform knows (web `settle_for!` with `Law.settle_roots`, desktop the checked form). An app with no await ignores it: +0 B (AW3.5) |
| A settled part is lowered from its `View` at the settle (`Template.settled_await`), not from boink's part tables | It is the path AW1 and AW2 built and tested, with the render law of a settled block. Cost: the holes of a part read all, and its handlers write all, so a write of any field calls every hole of a settled part (AW3.3 `inc`: 3 part holes). `boink explain` says so: "reads all (in an `{:then}` or `{:catch}` part, which the platform lowers from its view at the settle; a view has no sets)". The part tables (`boink_texts_pP`) have the sets; settling them as ops is a later row |
| The default key is `Str.inspect` of the names | A key hole gives a `Str`; `Str.inspect` of a tuple is one hole for any number of names, and its read set is the names, so a write of another field calls no key hole |
| The task reads the model at the start (`io.read!`) | The task runs after the start; reading through the `Io` gives the model of that moment, with no capture of a stale one |
| No await in components and on DVUI; in an `{#each}` item the task cannot read the item | A component's place and an item's env are not known when the start reads the model; the DVUI view lowering has no settle path. Each is an error that names the limit |

### AW3.5 Size (`scripts/perf-record.sh sizes`, release, `--opt=size`)

| App | Record (`a29219c`, B) | AW3 (B) | Δ |
|---|---|---|---|
| `counter` | 73,575 | 73,575 | 0 |
| `jsbench` | 97,666 | 97,666 | 0 |
| `todomvc` | 121,259 | 121,259 | 0 |
| `stress` | 148,946 | 148,946 | 0 |
| `shared` | 100,126 | 100,126 | 0 |
| `outer_tpl` | 72,388 | 72,388 | 0 |
| `widgets` | 326,670 | 326,670 | 0 |
| `jsbench_tpl` | 84,589 | 84,589 | 0 |
| `todomvc_tpl` | 102,188 | 102,188 | 0 |
| `jsbench_tpl` (speed) | 103,782 | 103,782 | 0 |
| `runtime.js` | 82,122 raw, 22,847 Brotli | the same | 0 |

Every size equals the record: the template apps with no await are +0 B (the second argument of `ops` is unused and goes away), and so are the L3 apps. `--update` changes nothing in `perf/sizes.tsv`.

### AW3.6 devSwap and op 17

`devSwap` does not take op 17 in this patch: the coordinator asked to keep any engine hunk out of it while AW2c changed the engine. Until it lands, `boink dev` gives a build, not a swap, when the root list of a template has an await (`markup.zig`: "an await in the root list").

The proposed hunk is `.tmp/aw3/devswap.patch` (made on `a29219c` + AW3; it applies after `aw3.patch` with `git apply`):

| File | Change |
|---|---|
| `hostlib/engine/engine.zig` | 6 lines: `devFind` gets the kind `await_` (an `AWAIT` op with the same `j`); `.text` also finds an `AWAIT` op by its key hole `i`; `devSwap` gives a new op 17 the key hole (`text`) and the start box (`act`) of the running build |
| `hostlib/engine/engine_dev_test.zig` | `HostOf(with_sets, tag)` (a separate engine for the test), a fake `startAwait` that counts starts and drops the key; test "dev swap of a template with an await (AW3)": a swap that adds a section keeps the await's key hole and start box (a second start with act 9), and a swap whose await is not in the running build fails |
| `zig/boink/src/markup.zig` | The build guard goes; op 17 maps its key hole (`text_i`) and its await number must be in the running build |

Engine tests with the hunk on `a29219c`: 99 of 99 pass (`.tmp/aw3/devswap-test.res`); without the engine hunk the new test fails.

### AW3.7 Gates (each capped, one at a time; base `a29219c`)

| Gate | Result |
|---|---|
| `boink-test` (zig step, roc-run-shim) | pass (84 unit tests; `await`, 9 `err_await_*`, `flavor`, `target_macos`, `target_macos_window`) |
| `boink-lsp-test` | pass (`lsp: 0 failed`, worker and in-process; the 9 error goldens, completion and hover of `{#await}`) |
| `e2e-templates` (zig step, roc-run-shim) | pass (23 of 23, with `search_tpl_test`), 465 s |
| `e2e-web-1`, `e2e-web-2` (`scripts/ci.sh`) | pass (400, 423 s) |
| `parts check` | pass |
| `test` (`scripts/ci.sh`) | pass, 200 s |
| `blitz-host`, `dvui-tpl` (`scripts/ci.sh`; core changed) | pass (191, 86 s) |
| `sizes` | pass: every size equals the record (AW3.5) |
| `l3-sets` | not run: no engine change in this patch |

Mutants (each capped and time-limited; `.tmp/aw3/mut/`):

| Mutant | Caught by |
|---|---|
| `default_key_empty`: the default key is always `""` | `search_tpl_test` (`Slow`: no new task for "slow"); the app build also warns (unused prelude names) |
| `default_key_first_only`: the default key keeps only the first name the task reads (`query`, not `retry`) | `search_tpl_test` (`RetryPending`: a retry starts no task) |
| `then_catch_swapped`: `boink_start(task, catch, then)` | `search_tpl` build (a type error: the error type has no `to_str`); `search_tpl_test` (no page) |
| `key_ignored`: `key=` is dropped, the default key is used | `boink-test`: the `tests/boink/await` golden (24 lines) and its `roc test` (`awaits` gives `""`, not `"1/0"`). `search_tpl_test` does not catch it: its only `key=` (`"once"`) gives the same restarts as the default key |
| `no_op17`: the op list has no op 17 (only the pending part) | `search_tpl_test` (`Mount`: nothing settles) |
| `flavor_no_settle`: the web ops flavor passes `\|_, _\| {}` as the settle | `search_tpl_test` (`Mount`), with `platforms/web/ops.roc` made by the mutant boink; `boink-test` `flavor` (the golden diff) |

### AW3.8 Left for later rows

| Row | What |
|---|---|
| Later | Settle a part from its op tables with read and write sets, so a write calls only the part holes that read it. Done: AW5 (labels in the part view, "AW5 result") |
| Later | A task that reads an `{#each}` item; `{#await}` in a component, on DVUI and macOS. An await in an item whose task reads only the model is accepted, but no test runs one |
| Later | `{#each}` over a part value |
| AW3 devswap | `devSwap` op 17 (`.tmp/aw3/devswap.patch`, AW3.6), and with it a dev swap (level 2) of a template with an await. Done: AW3b (`13e7865`) |

## AW5 result: the sets of a settled part

Built 2026-11-28 on `5a736b2` + AW6a, as option B2 of `.tmp/design/aw5-aw6.md` (decision D1), steps B1 to B8. Only `zig/boink/src/gen.zig` changed in the compiler; the engine has a new test and no code change. Core, the flavors, the apps, the engine and the hosts are unchanged.

### AW5.1 What was built

| Part | Change |
|---|---|
| Part view | `emitAwaits` writes each part tree with `g.part_tree` set. `viewLabels()` is true there, so the part view gets label scopes and handler labels by the rules of the DVUI view lowering (docs/BOINK_SCHEMA.md 20.2): absolute labels, a scope only where the set changes |
| Part root | `boink_scope("/@part", ...)`. `@part` is not a Roc field name, and no handler writes it. A node in the part that reads nothing (only part values) is in `/@part` (`partLit`), so no field write calls it |
| Text holes | Each direct text hole of an element in a part has its own scope (B3). The element's scope is the union of its attribute holes only. The attribute holes of one element share one set (`scope` row in `boink explain`) |
| Handlers | Each handler in a part states its write labels (`click /retry`); a handler that writes all, or nothing, states `/` (B2) |
| `Ctx` handlers | An element with a `Ctx` handler (`With`) is in the root scope `/`. The engine gives the replies and tasks of a handler the scope around it (`Handler.reply`); in `/@part` they would write only `@part` |
| Nested awaits | An await in a part is in a scope of its key's read set, so its key hole is called by a write of a field it reads |
| Branches | A switch branch in a part starts at the root scope (a branch compiles alone), as in the view lowering |
| Root view and op list | No change: the root view and the op list have no label scope. Every golden with no await is byte-identical |
| `boink explain` | `part_why` and the `in_part` flag are gone. A part row gives its own set (`reads nothing`, `reads count`, `writes retry`). A new `scope` row for each part root: `scope  {:then} part  reads nothing (its root scope /@part: ...)` |
| Engine test (B4) | `engine_await_test.zig` "label scopes in a settled part (AW5)": a settled table `scope("\u(1)/@part", <p>a {v} n={scope("\u(1)/count", count)} z</p>)`. The HTML tree is `<p>a <!----> n=<!----> z</p>` (the scopes make no node, the static texts stay apart). A write of another field calls 0 part holes, a write of `count` calls 1 (`count`), a write of all calls the key and both holes |

### AW5.2 The `@part` read bit

`@part` is a path, so the engine gives it one read bit (`pathSet`) in each app whose view has an await part. With the other paths of the app, at most 63 paths have their own bit (compile.zig, OVERFLOW). An app at that limit gets one path fewer.

### AW5.3 Hole calls (`tests/e2e/search_tpl_test.roc`, check host)

| Step | AW3 | AW5 | Why |
|---|---|---|---|
| `inc` (writes `count`), `CountCalls` | 4 | 2 | `count` and the part's `{count}` (scope `/count`). `{hits}` and the short form's `{text}` are in `/@part` |
| Retry (writes `retry`), `RetryPending` | 5 | 2 | The handler states `click /retry`: the key hole and the hole of the new pending part. The new key drops the `{:catch}` part before its holes are called |
| Every other step | the same | the same | Starts, settles and settle calls are unchanged |

`settles_test` (L3, `Html.await`) is unchanged: an L3 part has no labels unless the app puts a `Lift.scope` in it.

### AW5.4 Choices

| Choice | Why |
|---|---|
| B2, not B1 | B4 shows that a scope around a text hole between static texts keeps the HTML tree, so each text hole can have its own set (inc 2, not 3) |
| B2, not option A | No public API change, no new core function, no change of the `ops` type; the labels use the path that the DVUI view lowering uses (AW6.1 uses it too) |
| A handler that writes nothing states `/` | As in the view lowering: `labelsOf` gives the same "" for nothing and for all. Wider, never wrong |
| `Ctx` handler at the root scope | Its replies write all, as at the root of the op list. Its element's attribute holes then read all (wider, never wrong) |

### AW5.5 Size (`scripts/perf-record.sh sizes`, release, `--opt=size`)

Every size equals the record (`counter` 73,575, `jsbench` 95,754, `todomvc` 119,461, `stress` 145,987, `shared` 99,930, `outer_tpl` 72,388, `widgets` 323,818, `jsbench_tpl` 84,589, `todomvc_tpl` 102,188, `jsbench_tpl` speed 103,782 B; `runtime.js` 82,122 raw, 22,847 Brotli). No app in the list has an await, so the labels add 0 B there. The part views of an app with an await (`search_tpl`) are larger by their scopes; no size row records that app. `--update` was not run: no number changed.

### AW5.6 Gates (each capped, one at a time; base `5a736b2` + AW6a)

| Gate | Result |
|---|---|
| `boink-test` (zig step, roc-run-shim) | pass: unit tests (with "await (AW5)" and the changed "await (AW3)"), the `tests/boink/await` golden (view, map, explain) with its `roc check` and `roc test`; every other golden unchanged |
| `boink-lsp-test` | pass (`lsp: 0 failed`); the hover test of a part hole now wants its set (`reads count`), not "all" |
| engine tests (`zig test hostlib/engine/engine_await_test.zig`) | 97 of 97 pass, with the new B4 test |
| `e2e-templates` (zig step, roc-run-shim) | `boink e2e: passed 23, failed 0` (with `search_tpl_test`: `CountCalls` 2, `RetryPending` "Searching fail\|2") |
| `e2e-web-2` (`scripts/ci.sh`; part 2 holds `search_tpl_test`, `tests/e2e/parts.txt`) | pass, 31 of 31 browser tests, 330 s |
| `blitz-host` (`scripts/ci.sh`) | pass, 413 s |
| `sizes` | pass: every size equals the record |

### AW5.7 Mutants (each capped and time-limited; `.tmp/aw5/mut/`, results `.tmp/aw5/mut-*.res`)

| Mutant (step) | Caught by |
|---|---|
| `no_root_scope` (B1): the part root has no `/@part` scope | `search_tpl_test` `CountCalls` (4, not 2) |
| `scope_on_root` (B1): labels in the root view too (`viewLabels()` for every html template) | `boink-test` unit tests (4 fail, the html goldens in `gen.zig`) |
| `handler_no_labels` (B2): a part handler without labels (it writes only `@part`) | `search_tpl_test` `RetryPending` (no new task: `undefined\|2`) |
| `union_per_element` (B3): the text holes of an element share its scope | `search_tpl_test` `CountCalls` (3, not 2) |
| `relative_labels` (B3): scopes in a part without the leading `/` (joined to `@part`) | `search_tpl_test` `Count` (`n=0` after `inc`: the part's `count` hole is not called) |
| `part_empty` (B4): the engine test's `/@part` scope is `""` | engine test "label scopes in a settled part (AW5)" (the other field's write calls the part's holes) |
| `explain_all` (B5): `boink explain` gives part rows all | `boink-test` unit tests "await (AW3)" and "await (AW5)" |
| `ctx_scope`: no root scope around an element with a `Ctx` handler | `boink-test` unit test "await (AW5)" |

### AW5.8 Left for later rows

| Row | What |
|---|---|
| AW6.1 | DVUI templates with `{#await}`: the part trees as flat views with these labels |
| Later | A `Ctx` handler in a part: its element reads all (the root scope). An engine reply set from the handler's own labels would keep the element's scope |
| Later | A handler that writes nothing states `/` (all), as in the view lowering |
| Later | L3 `Html.await` parts have no labels; an app can put `Lift.scope` in a part |

## AW6.1a result: `{#await}` in the DVUI view lowering

Built 2026-11-28 on `8954ac7`, as step 6.1a of `.tmp/design/aw5-aw6.md` 4.3. boink only: `zig/boink/src/gen.zig`, `zig/boink/src/schema.zig` (the test), `packages/dvui/boink.zon` (`.awaits = true`). Core, the flavors, the engine, the DVUI host and `build.zig` are unchanged: the DVUI host already settles an `Await` of the view (AW2, `lower_await_checked`).

### AW6.1a.1 What was built

| Part | Change |
|---|---|
| Schema | `packages/dvui/boink.zon` sets `.awaits = true`, so `{#await}` is no longer `AWAIT TARGET` on DVUI. macOS stays `false` |
| The await in the view | `viewScope` gives an await the read set of its key (`/key`) in the view lowering too, not only in a part tree. `emitBare` writes `Await(key, pending, boink_await_K)` in that scope (an await is not flat, so `flatBare` never gets one; its arm stays `unreachable`, with the reason). A write of a field that the key does not read calls no key hole |
| A key that reads nothing | The short form and a constant `key=`: the await is in the scope `/@part` (no write changes `@part`), so no write calls the key hole, as its empty `b` set in the op list. `boink explain` gives a `scope  {#await} key  reads nothing` row |
| The parts | The AW5 part views (`boink_part_K`), with `View.node` as the builder: the root in `/@part`, a scope per direct text hole that reads a field, handler labels. No op list, no spec list, no `Template` on DVUI (D7) |
| `Ctx` handlers | The AW5 rule now holds in the whole view lowering: an element with a `Ctx` handler is in the root scope `/`, so its replies and tasks write all. Without it, a `Ctx` handler in the pending part (in the key scope) would reply into `/key` only. No other DVUI golden or example has a `Ctx` handler, so no output changes |
| `AWAIT TASK` | The message for a task that reads an `{#each}` item, its index or `selected` names the target: "a task that reads an item is not built yet on the dvui target". The message for a prop or a handler name is as before |
| Unit test | "await on dvui (AW6.1a)" replaces the dvui check of "await (AW3)": the key scope, the `/@part` scope of a constant key, the `Ctx` element at `/`, the part views, no op list, the explain rows, the item task error with the schema name |
| Golden | `tests/boink/target_dvui_await` (`Loads.boink`): the default key, a nested await with `key=` in the `{:then}` part, a `{:catch}` part, the short form. `run.sh`: the module, the map and the explain equal; `roc check`; `roc test` (2 expects: the pending keys and the render law, after a write of another field and after a new key). `loads.txt` on the DVUI host (`zig build dvui-test`): starts, cancels, settles, hole calls, law after each step |

### AW6.1a.2 Hole calls (`loads.txt`, headless DVUI host)

| Step | Calls | Why |
|---|---|---|
| `click #other` (writes `other`) | 1 | Its label only. The key of the first await (`/key`) and the short form's key (`/@part`) are not called |
| Settle of the `{:then}` part | 4 | `{body}`, `{count}`, the nested key and the nested pending part's `{retry}` |
| `click #inc` (writes `count`) | 1 | The part's `{count}` (`/count`); `{body}` is in `/@part` |
| `click #retry` (the part's handler, `click /retry`) | 2 | The nested key hole and the hole of its new pending part |
| `click #b`, `click #bad` (writes `key`) | 2 each | The key hole and the hole of the new pending part; the task of `b` is canceled |
| Settle of the `{:catch}` part | 1 | `{Str.inspect(e)}` |

### AW6.1a.3 Gates (each capped, one at a time; base `8954ac7`; `.tmp/aw61/*.res`)

| Gate | Result |
|---|---|
| `boink-test` (zig step, roc-run-shim) | pass: unit tests, `target_dvui_await` (roc check, roc test), `err_await_task` with the new message; every other golden unchanged |
| `boink-lsp-test` | pass (`lsp: 0 failed`) |
| `e2e-templates` | `boink e2e: passed 23, failed 0` |
| `dvui-tpl` (`scripts/ci.sh`) | pass |
| `dvui-check` (`scripts/ci.sh`) | pass |
| `loads.txt` (`zig build dvui-test`) | pass: 7 events, law after each; 6 tasks started, 0 left |
| `sizes` | pass: every size equals the record (no app in the list has an await) |

### AW6.1a.4 Mutants (each capped; `.tmp/aw61/mut-*.res`)

| Mutant | Caught by |
|---|---|
| `m1_no_key_scope`: no key scope at the root (the key hole runs at every write) | `loads.txt` line 15, `click #other`: 2 calls, not 1 |
| `m2_part_no_at_part`: the part view without its `/@part` root | `loads.txt` line 24, `click #inc`: 3 calls, not 1 |
| `m3_const_key_no_scope`: a key that reads nothing in no scope | `loads.txt` line 15: 2 calls, not 1 |
| `m4_ctx_part_only`: the `Ctx` root scope only in a part tree | unit test "await on dvui (AW6.1a)" |

### AW6.1a.5 Left for later rows

| Row | What |
|---|---|
| AW6.1b | A DVUI example app with an await (`examples/dvui_tpl`), its script with `expect calls`, and the dvui-tpl entry for `tests/boink/target_dvui_await/loads.txt` (one line in the `targets` list of `addDvuiTpl` in `build.zig`) |
| AW6.2 | An item task. On DVUI it stays `AWAIT TASK` |
| Later | A `Ctx` handler's element reads all (the root scope), as in AW5 |

## AW6.1b result: a DVUI template app with `{#await}`, run on the DVUI host

Built 2026-11-28 on `7c53060` (AW6.1a), as step 6.1b of `.tmp/design/aw5-aw6.md` 4.3. It checks AW6.1a's await lowering at run time on the headless DVUI host. No compiler, core, engine or host change: a new example, its script, and two entries in `addDvuiTpl` (`build.zig`).

### AW6.1b.1 What was built

| Part | Change |
|---|---|
| Example | `examples/dvui_tpl/search` (`Search.boink`, `app.roc`, `search.txt`): a search keyed by `query` (default key), a `{:then}` part with `{hits}`, `{count}`, a handler that writes `retry` and a nested await with `key={retry.to_str()}`, a `{:catch}` part, the short form `{#await t then v}`, a `Ctx` handler (`ctx.run!(bump!)`, a task that writes `count`) in the pending part and in the settled part, and an await with a constant key inside `{#if shown}` |
| Script | `search.txt` (`--boink-test`, `sim`): routes for each URL (the "slow" query takes 2 s, "fail" is a 404), then each step with `expect calls` (the last event, or the last settle of an `advance`), `expect text`, `expect counters` (started, canceled, dropped, running) and `expect law` |
| `build.zig` | `addDvuiTpl`: the app `search` (module `Search`) and the target `loads` (`tests/boink/target_dvui_await`, module `Loads`), so `dvui-tpl` runs `search.txt` and `loads.txt` |
| Docs | `docs/dvui/TEMPLATES.md`: the example, the `dvui-tpl` row, the hole calls of a `Ctx` handler |

### AW6.1b.2 Hole calls and tasks (`search.txt`, headless DVUI host)

| Step | Calls | Checked, and why |
|---|---|---|
| Mount | 5 | `{other}`, the key hole (`/query`), the pending part's `{query}`, the short form's key, the `{#if}` hole. 2 tasks started |
| `click #other` (writes `other`) | 1 | Its label only: the key hole (`/query`) and the short form's key (`/@part`) are not called; no task starts |
| The short form settles | 1 | `{t}` |
| The `{:then}` part settles | 4 | `{hits}`, `{count}`, the nested key, the nested pending part's `{retry}` |
| `click #inc` (writes `count`) | 1 | The part's `{count}` (`/count`); `{hits}` is in `/@part` |
| `click #again` (the part's handler, `click /retry`) | 2 | The nested `key=` await restarts: its key hole and the hole of its new pending part; one task starts |
| `click #bump` in the settled part (a `Ctx` task writes `count`) | 9 | Every live hole: the element of a `Ctx` handler is in the root scope `/`, so the task's write writes all. `{count}` shows it (`n=11`). The keys are the same, so no await starts again |
| `click #slow` (writes `query`) | 2 | The key hole and the new pending part's hole; the slow task starts |
| `click #bump` in the pending part (inside the key scope `/query`) | 6 | Every live hole too; the key is still "slow", so the slow task runs on |
| `click #a` (writes `query`) | 2 | The slow task is canceled (`canceled` 4 to 5) |
| 2 s later | 1 | "a" settles, then its nested await (the last settle, `{info}`). The slow task never settles: `canceled` 7 and `dropped` 7 (each canceled task's end write), no "settle dropped (not a pending block)" |
| `click #fail`, then its settle | 2, 1 | The `{:catch}` part: `{Str.inspect(err)}` gives `Status(404)` |
| `click #toggle` (shows the `{#if}`) | 2 | The `{#if}` hole and the mount of the await in it; its task starts |
| `click #toggle` 100 ms later (hides it) | 1 | The `{#if}` hole. Its task is canceled with its block; 1 s later (past its 500 ms route) the part has not settled, nothing runs, `canceled` 9 and `dropped` 9, 3 live blocks, and the run ends with no live Roc allocation and no tree node left |

A settle frees the pending block, which cancels the settling task (R7), so `canceled` counts each settle too. The calls equal what AW5 and AW6.1a give on the web and in `loads.txt`; none differs from the design. The new numbers are the `Ctx` handlers: their writes call every live hole (9 and 6), wider than a labeled handler (1), as AW5.4 chose ("wider, never wrong"). The script also passes at seeds 0 to 20 (`--boink-seeds 0..20`, the same driver lines; run by hand, not in `dvui-tpl`).

### AW6.1b.3 Mutant (capped, time-limited; `.tmp/aw6b/mut-no-act.res`)

| Mutant | Caught by |
|---|---|
| `no_act`: the DVUI host's `startAwait` (`platforms/dvui/host/engine/engine.zig`) sets no `ACT`, so the pending block does not own its task (the design's row 6.1b mutant) | `search.txt` line 84: `counters: canceled=0 (expected 4)`; no settle cancels its task and no key change cancels the old one. Reverted |

### AW6.1b.4 Gates (each capped, one at a time; base `7c53060`; `.tmp/aw6b/*.res`)

| Gate | Result |
|---|---|
| `dvui-tpl` (`scripts/ci.sh`) | pass, 65 s: `search.txt` (10 events, law after each, live 0) and `loads.txt` (7 events) with the other 7 scripts |
| `dvui-test-sched` (`scripts/ci.sh`) | pass, 431 s |
| `dvui-check` (`scripts/ci.sh`) | pass, 82 s |
| `dvui-test-engine` (`scripts/ci.sh`) | pass, 85 s |
| `boink-test` (zig step, roc-run-shim) | pass (with `target_dvui_await`: roc check, roc test) |
| `test` (`scripts/ci.sh`) | pass, 165 s |
| `sizes` | pass: every size equals the record (no app in the list has an await) |

### AW6.1b.5 Left for later rows

| Row | What |
|---|---|
| AW6.2 | An item task. On DVUI it stays `AWAIT TASK` |
| Later | A `Ctx` handler's writes call every live hole (its element is in the root scope); an engine reply set from the handler's own labels would narrow them |

## AW6.4 result: an `{#each}` over a part value

Built 2026-11-28 on `b22b936`, as step 6.4 of `.tmp/design/aw5-aw6.md` 4.3 (decision D4: writes in such an each are errors, no new syntax). boink only: `zig/boink/src/gen.zig`. Core, the flavors, the engine, the hosts and `build.zig` are unchanged.

### AW6.4.1 What was built

| Part | Change |
|---|---|
| Place root `part` | `{:then hits}...{#each hits as h (h.id)}...{/each}` is no longer `EACH SOURCE`. The source of the each is the part value (`Place.root.part`), a parameter of the part's tables (`boink_vP`) |
| Item accessor | `boink_item_K = \|boink_vP, env, d\| List.get(boink_vP, env.get(d) ?? 0) ?? crash ...`: the item is read from the value by its env index. An inner each over a list in the item reads through the outer accessor. `List.get` and `List.is_empty` (of `{:else}`), not the methods: the value's type is known only where the part is used |
| Sets | The value is constant in its part (a new value mounts the part again), so a place in it reads nothing a write changes (`placeBits` 0): the keys hole, the `{:else}` hole and the holes that read only the item have the read set 0, so they are in the part scope `/@part`. A hole that also reads a field is in that field's scope. A handler in the item may read the item and write model fields |
| Part ids | The analysis numbers the parts as `lowerAwait` does (`an_parts`), so the each of the first pass knows its part |
| Errors | `AWAIT EACH` in an item of such an each: a write to the item, `drop`, `bind:` (`partWrite`), `select=` and `window=` on the each, `ctx` in the item (zoomed to the item), a component's `state=` of the item |
| Lowerings | The op lowering (html; the part's view at the settle) and the DVUI view lowering |
| Fix | In a template with awaits, the root handler table's env and depth parameters are `_env, _d` when only part arms use them (the suffix match missed the `ev` after them) |

### AW6.4.2 Hole calls (`tests/e2e/search_tpl_test.roc`, check host)

The short form's task gives a list (`words!`), shown with `{#each words as w (w)}` in its part.

| Step | Checked |
|---|---|
| Mount | The part shows `got"after 100"`; starts and settles as before |
| `inc` after the settles, `CountCalls` | `calls\|keys` is `2\|0`: `count` and the search part's `{count}`; no keys call and no item hole call of the part's each |
| Every other step | The same as AW5 |

### AW6.4.3 Choices

| Choice | Why |
|---|---|
| A place root, not an alias of the value | The keys hole, the accessors and the sets go through `Place`; the root says where the list is and that it is read-only |
| Errors for writes (D4) | A write to the value would change a constant of the part; the model is where a list that changes lives |
| `ctx` in the item is an error | In an item, `ctx` is zoomed to the item, whose `over` would write the value |

### AW6.4.4 Gates (each capped, one at a time; base `b22b936`; `.tmp/aw64/aw64-*.res`)

| Gate | Result |
|---|---|
| `boink-test` (zig step, roc-run-shim) | pass: unit tests (with "await each (AW6.4)"), `await_each` (roc check, roc test), `target_dvui_await_each`, the 4 `err_await_each_*` goldens, `boink check examples/search_tpl/app.roc`; every other golden unchanged |
| `boink-lsp-test` | pass (`lsp: 0 failed`) |
| `e2e-templates` | `boink e2e: passed 23, failed 0`, run as two capped parts (16 and 7 tests): the whole step took more than the 600 s cap (exit 124) |
| `e2e-web-2` (`scripts/ci.sh`) | pass, 31 of 31 browser tests (with `search_tpl_test`), 304 s |
| `dvui-tpl` (`scripts/ci.sh`) | pass |
| `sizes` | pass: every size equals the record (no app in the list has an await) |

### AW6.4.5 Mutants (each capped; `.tmp/aw64/mut-*.res`)

| Mutant | Caught by |
|---|---|
| `m1_keys_all`: the keys read set of an each over a part value is all | `search_tpl_test` `CountCalls`: `3\|2`, not `2\|0` |
| `m2_item_model`: the item is read from the model (`boink_item_K(m, env, d)`) | the `search_tpl` build: 3 type errors in the generated module |
| `m3_no_write_check`: no `AWAIT EACH` for a write to the item | `err_await_each_write` (boink stops at `unreachable` in `writePlace`) |

### AW6.4.6 Left for later rows

| Row | What |
|---|---|
| AW10 (done) | Roc's type inference: in a part, `h.id == picked` (an item field of a part value compared with a model field) left the field types of the value unresolved (`missing method to_str`), while `n == picked` (the value itself) and `{h.name}` type-checked. The cause is wider: any two fields of an item in the part's holes ("AW10 result"). Since AW10, the part's texts are method calls and these holes type-check (golden `tests/boink/await_each_fields`) |
| AW6.2 | A task that reads an item (op list) |

## AW10 result: two fields of an item in a part (a Roc gap in type inference)

Found in AW6.4 (AW6.4.6), done 2026-11-28 on `a461e24`, rebased on `5581966` (after AW9.1: the goldens were generated again from the rebased boink). boink only: `zig/boink/src/gen.zig` (`partStr`). Core, the flavors, the engine, the hosts and `build.zig` are unchanged. The repro with no boink is in `.tmp/aw10/repro/`. Nothing is filed upstream: the user decides that.

### AW10.1 The gap

| Item | Finding |
|---|---|
| Roc | `nightly-2026-11-15-f25da45` (`tools/roc/roc version`) |
| Command | `roc check Repro.roc` (`.tmp/aw10/repro/`, a type module of 17 lines) |
| Error | Two `missing method`: "This to_str call is on a value of type a, which never resolved to a concrete type, so it has no to_str method", at `str = \|v\| v.to_str()` and at the use of `part` (`view = part({ id: 1, name: "a" })`) |
| Shape | `text = \|h\| if (h.id == 1) str(h.name) else ""` with `str : a -> Str where [a.to_str : a -> Str]`, and `part = \|h\| { id: h.id, text: \|_m\| text(h) }`, neither annotated. `part` is used at a known type |
| Needed for the error | All of these: (1) `text` gives one field of the record to a function with a `where` clause; (2) `text` reads another field (`h.id == 1`, `h.id > 0`, `Str.inspect(h.id)`, `same(h.id, 1)` with `same : U64, U64 -> Bool`, or `str(h.id)`); (3) a lambda in `part` calls `text`; (4) `part` reads a field of the record outside the lambda |
| No error | `h.name.to_str()` (the method) in place of `str(h.name)`; an annotation on `text` or on `part`; `text(h)` not in a lambda; `part` reads no field outside the lambda; the body of `text` written in the lambda |
| Cause (as far as we can tell) | The `to_str` constraint that the call of `str` puts on the type of the field `name` is lost when the record type of `h` goes through the two functions with no annotation (generalized) and the closure: the field's type never resolves to `Str`. A method call (`h.name.to_str()`) puts the same constraint on the field directly, and it resolves |
| In boink | The tables of a part (`boink_texts_p0`, `boink_keys_p0`, `boink_acts_p0`) have no annotation: the type of the part value is known only where the part is used (`boink_start`). A text hole `boink_str(h.name)`, another hole that reads `h.id` in the same table, and the handler or keys table that reads `.id` give the shape. Holes that read two fields of an item failed: `{h.name}` and `{h.id}`, or `{h.name}` and `h.id == picked`. The row of AW6.4.6 named only the comparison |

### AW10.2 What was built

| Part | Change |
|---|---|
| `partStr` (gen.zig) | In the tables of a `{:then}` or `{:catch}` part (`cur_part` set), the text of a hole is the method call `e.to_str()`, not `boink_str(e)`. An `e` that is not a lower-case name or field path is in parentheses (`(Str.inspect(err)).to_str()`): `Red.to_str()` would be a function of a module `Red`. The same for the schema's default pattern `boink_str({value})` (`pattern`). The meaning is the same: `boink_str` is `\|v\| v.to_str()` |
| Scope | Only the part tables change. The root tables have annotations and keep `boink_str`. `boink_start`, `boink_await_K` and `boink_aw` are unchanged |
| Goldens | New `tests/boink/await_each_fields` (`Picks.boink`: `class:on={h.id == picked}`, `{h.name} #{h.id}`, `{#if h.id == picked}`; `roc check`, `roc test`). Changed: `await/Users.roc`, `await_each/Hits.roc`, `target_dvui_await/Loads.roc`, `target_dvui_await_each/Finds.roc` and their maps (only the texts of the part tables). Every other golden is byte-identical |
| Unit tests | AW3: `s.to_str()` and `(Str.inspect(e)).to_str()` in the part tables. AW6.4: `h.id.to_str()` (keys) and `h.name.to_str()` (text) |

### AW10.3 Workarounds for template authors and Roc code

boink avoids the gap in the code it writes. A hole of a part that calls a generic function of the `<script>` on an item field has the shape again: `{fmt(h.name)}` with `fmt : a -> Str where [a.to_str : a -> Str]` and `{#if h.id == picked}` in the same part fails (3 errors). Checked on the AW10 boink:

| Workaround | Result |
|---|---|
| An annotation with concrete types on the function (`fmt : Str -> Str`) | pass |
| A typed helper that takes the whole item (`is_picked : Hit, U64 -> Bool`, `{#if is_picked(h, picked)}`) | pass |
| The method in place of the generic function (`{h.name.to_str()}`, or `{h.name}`) | pass |
| A typed helper on the field (`same(h.id, picked)`), `Str.inspect(h.id)` | fail: they still read a second field |

### AW10.4 Gates (each capped, one at a time; base `a461e24`; `.tmp/aw10/*.res`)

| Gate | Result |
|---|---|
| `boink-test` (zig step, roc-run shim) | pass: 216 PASS, 0 FAIL (unit tests, `await_each_fields` with roc check and roc test, every await golden, `boink check` of the examples); every golden outside the four await goldens is byte-identical |
| `boink-lsp-test` | pass (`lsp: 0 failed`) |
| `e2e-templates-1` | pass: `boink e2e part 1: passed 16, failed 0` |
| `e2e-templates-2` | pass: `boink e2e part 2: passed 8, failed 0` (with `search_tpl_test` and `rows_tpl_test`) |
| `sizes` (`scripts/perf-record.sh sizes`) | pass: every size equals the record (no app in the list has an await) |
| Repro (`.tmp/aw10/repro/check-all.sh`) | `Repro.roc`, `FailTwoStr.roc`, `FailTyped.roc`: 2 errors each. `OkMethod.roc`, `OkAnnot.roc`, `OkWhole.roc`, `OkNoLambda.roc`, `OkOneField.roc`: no errors |

On `5581966` (the rebase, after AW9.1; `.tmp/aw10/*-r.res`). The four await goldens of AW9.1 generated again from the rebased boink equal the merged files; `await_each_fields/Picks.roc` was generated again (AW9.1's `boink_start` and `boink_aw`).

| Gate | Result |
|---|---|
| `boink-test` | pass: 216 PASS, 0 FAIL |
| `boink-lsp-test` | pass (`lsp: 0 failed`) |
| `e2e-templates-2` | pass: `boink e2e part 2: passed 8, failed 0` |
| `sizes` | pass: every size equals the record |

### AW10.5 Mutant (capped; `.tmp/aw10/mut-m1.res`)

| Mutant | Caught by |
|---|---|
| `m1_no_part_str`: `wrapped` without its part branch (the part texts are `boink_str(e)` again) | `await_each_fields`: the golden differs, and `roc check` of the output gives 6 `missing method` errors |

## AW6.2 result: a task that reads an `{#each}` item

Built 2026-11-28 on AW6.4 (`b22b936` + AW6.4), as steps 6.2a and 6.2b of `.tmp/design/aw5-aw6.md` 4.3 (decision D3: an item task binds its inputs at the start). boink only: `zig/boink/src/gen.zig`. Core, the flavors, the engine, the hosts and `build.zig` are unchanged: the engine's start of an await (`awaitKey`) already gives the start box a `Call` with the model, the env of the await's block and the pending block.

### AW6.2.1 What was built

| Part | Change |
|---|---|
| The check | `lowerAwait` accepts a task that reads an `{#each}` item, its index or `selected` (also through a `{@const}` or a snippet argument) in the op list. In a `{:then}` or `{:catch}` part (the platform lowers it from its view) and on DVUI (the view lowering) it stays `AWAIT TASK`, with a message that names the reason. A prop or a handler name is `AWAIT TASK` as before |
| The task function | `boink_task_K = \|m, env, d\| { row = boink_item_1(m, env, d) ... \|io\| ... }`: the prelude reads the item as a hole does |
| Bind at start | `boink_aw` matches the await number in the start box, so an item task's arm can read the host's call: `K => boink_start(\|_\| boink_task_K(Box.unbox(boink_c.model), boink_c.env, 0), boink_part_P, ...)`. The task gets the model and the env of that call (the item's index at depth 0), at the start. The owner of the task is the pending block (`boink_cx(boink_c.block)`), so a removed item cancels its task. A template with no item task keeps the old `boink_aw` (every golden with no item task is byte-identical) |
| Default key | `Str.inspect` of the model names and the item paths the task reads: `Str.inspect(row.q)`, not the whole item. Its read set is those paths at their depth (`rows.q`) and the lists around it, so a write of another field of the item (`row.n`, label `rows[].n`) does not change the key. An index and `selected` go in by name |
| `key=` | As before; its holes may read the item. The inputs are those of the last key change (D3) |
| The view | The view's `Await` has no env at its start (`View.await`): `boink_await_K = \|_boink_k, _boink_ctx, _boink_settle!\| {}` starts no task. A template app runs the op list (W7); a test host or `Template.lower` of the view shows the pending part |
| `boink explain` | The key row says `{#await} key (the model names and item paths the task reads)  reads team team.id` |

### AW6.2.2 Starts, cancels, settles, hole calls (`tests/e2e/rows_tpl_test.roc`, check host)

`examples/rows_tpl`: 3 rows (`a`, `slow` of 2 s, `c`), each with `{#await |io| look!(row.q, io)}`.

| Step | Starts | Settles | Tasks | Calls, keys | Checked |
|---|---|---|---|---|---|
| Mount | 3 | 2 (rows 1, 3) | 1 | 2, 3 (the last settle) | each row shows its own result; law |
| Drop row 2 (`drop(row)`) | 3 | 2 | 0: 1 cancel | 1, 1 | law; 2.5 s later still 2 settles: no stale settle (the check host reports one as a broken promise) |
| Swap (`rows.swap(0, 1)`, an edit) | 3 | 2 | 0 | 0, 0 | the rows move, their parts stay; law |
| `row.n` of row 1 (not read by the task) | 3 | 2 | 0 | 8, 0 | no new start; law |
| `row.q` of row 3 (read by the task) | 4 | 2 | 1 | 8, 0 | row 3 is pending (`wait cx`), row 1 keeps its part; law |
| Settle of row 3 | 4 | 3 | 0 | 2, 0 | `cx: "after 300"`; law |

The 8 calls of an item field write are the holes of both rows that read `rows` (the list around them) or the field: the key hole of each row is called and gives the same key for row 1.

### AW6.2.3 Choices

| Choice | Why |
|---|---|
| Bind from the start box's call (D3) | The call has the model and the item's env at the start; a read at the task's first step would need the env inside the task (`Io` gives it only to the platform) |
| Item paths in the key, not `Str.inspect(row)` | A key of the whole item changes when any field changes (the task would restart on `row.n`), and costs an inspect of the whole item at each key-hole call |
| A no-op start in the view | The view's start (`Str, Ctx, settle`) knows no env, so it cannot bind the item; a start that read item 0 would be wrong. The op list is what a template app runs |
| No change of `boink_aw` with no item task | The match stays outside the box, so the other await goldens are unchanged |

### AW6.2.4 Gates (each capped, one at a time; base AW6.4 on `b22b936`; `.tmp/aw64/aw62-*.res`)

| Gate | Result |
|---|---|
| `boink-test` (zig step, roc-run-shim) | pass: unit tests (with "await item (AW6.2)"), `tests/boink/await` (view, map, explain; roc check, roc test: the pending keys `["1", "1/0", "", "5"]` and the law), `err_await_task` (now an item task in a part), `boink check examples/rows_tpl/app.roc`; every other golden unchanged |
| `boink-lsp-test` | pass (`lsp: 0 failed`) |
| `e2e-templates` | `boink e2e: passed 24, failed 0` (with `rows_tpl_test`), run as two capped parts (16 and 8 tests): the whole step takes more than the 600 s cap |
| `e2e-web-2` (`scripts/ci.sh`; `rows_tpl_test` is in part 2, `tests/e2e/parts.txt`) | pass, 32 of 32 browser tests, 311 s |
| `dvui-tpl` (`scripts/ci.sh`) | pass |
| `sizes` | pass: every size equals the record (no app in the list has an await) |

### AW6.2.5 Mutants (each capped; `.tmp/aw64/mut-*.res`)

| Mutant | Caught by |
|---|---|
| `m4_env_empty`: the start box binds with the env `[]` | `rows_tpl_test` `Mount`: row 3 shows row 1's result (`a: "after 300"\|a: "after 300"`) |
| `m5_key_no_items`: the item paths left out of the default key | `rows_tpl_test` `Edit`: a write of `row.q` starts no task (`3\|undefined\|...`) |
| `m6_owner_root`: the task's owner is the root block, not the item's pending block | `rows_tpl_test` `DropCalls` (`0\|0`: the drop of row 2 is not the drop self of a row with no task of its own) |

### AW6.2.6 Left for later rows

| Row | What |
|---|---|
| Later | An item task in a `{:then}` or `{:catch}` part, and on DVUI: the view's start would need the env (a core change: `View.await` with the call's model and env, or `Ctx` access to the block's env) |
| Later | The view of a template with an item task starts no task for it (`TestHost`, `Template.lower`) |
| AW6.3 | `{#await}` in a component |

## AW9.1 result: the view's await start gets the model, env and depth of its call

Built 2026-11-28 on `ebcfab9`, as step 9.1 of `.tmp/design/aw9.md` (option A). Core gives `View.Await`'s start the model, env and depth of its call, as `Ctx.Act` gives a handler; boink's generated await code follows mechanically, with no change in behaviour (binding at start in a part and on DVUI is 9.2 and 9.3). No engine, host, glue or `ops` change: every host already passes the model and env in the start box's `Call` (`awaitKey` in `hostlib/engine/engine.zig`).

### AW9.1.1 What was built

| Part | Change |
|---|---|
| `View.roc` | `Await(Out.Text(s), View(s), (s, List(U64), U64, Str, Ctx(s), (View(s) => {}) => {}))`, argument order of `Ctx.Act`. `View.await`'s start is `\|_, _, _, k, ctx, settle!\| ...` (the body is unchanged: its task reads `{}`) |
| `Template.roc` | `await_box` passes `Box.unbox(c.model), c.env, 0` before the key, as `act_box` does for `With(k)`; op 17 doc |
| `Lift.roc` | `Await` arm: `\|s, env, d, key, cs, settle!\| t(get(s, env, d), env, d + step, key, Ctx.zoom(cs, z, d), ...)` with `get = z.get`, `step = z.step` taken at lift time (ladder v2b, AW9.1.3). It replaces AW1's zoom at depth 0 with the zoom at the real depth |
| `TestHost.roc` | `Start(s)` follows; `settle!` calls the start with `h.model, a.env, 0` (`a.env` is the env of the await's block, from `awaits_of`). Test only |
| `zig/boink/src/gen.zig` | `boink_start`'s type and lambda take `_boink_m, _boink_env, _boink_d` first; the no-op `boink_await_K` of an item task takes six parameters; `boink_aw` calls the start with `Box.unbox(boink_c.model), boink_c.env, 0`. Nothing reads the new parameters yet (9.2) |
| Goldens | Only the await goldens change: `tests/boink/await/Users.roc`, `await_each/Hits.roc`, `target_dvui_await/Loads.roc`, `target_dvui_await_each/Finds.roc` (the `.roc.map` files are unchanged: the line count is the same) |
| `tests/native/await_swap.roc` | Its own model host calls the starts with `h.model, [], 0` (its awaits are at the root and under `Lift.focus`) |
| `tests/native/await_block.roc` | Steps 15 to 18: a raw `View.Await` whose start reads its item from `(m, env, d)`, in a flat `Html.each` and in an each in an each. `TestHost.settle!` of await 1 shows item 1's note (`raw Y`); of await 3 (group 0, item 1, env `[0, 1]`) `raw Q`; of await 4 (group 1, item 0) `raw R`; the awaits list and the render law after each |

### AW9.1.2 Sizes (release, `--opt=size`, B; base = the record, which equals `ebcfab9`: AW6.2's gate)

| App | Record (`ebcfab9`) | AW9.1 | Δ | Budget |
|---|---|---|---|---|
| counter | 73,575 | 73,575 | 0 | 74,240 |
| jsbench | 95,754 | 95,754 | 0 | 98,560 |
| todomvc | 119,461 | 119,365 | -96 | 121,664 |
| stress | 145,987 | 146,122 | +135 | 149,632 |
| shared | 99,930 | 99,930 | 0 | 101,056 |
| widgets | 323,818 | 323,818 | 0 | 328,768 |
| outer_tpl, jsbench_tpl, todomvc_tpl (size), jsbench_tpl (speed) | | | 0 (equal to the byte) | |
| runtime.js raw, Brotli | 82,122, 22,847 | equal | 0 | |

No row is over its budget. The record is not updated here (the manager commits; `scripts/perf-record.sh sizes --update` with this commit). Allocations: `tests/e2e/alloc_limits.txt` unchanged, e2e-web-2 and l3-sets pass on it.

### AW9.1.3 The ladder

Each variant built, measured with `scripts/perf-record.sh sizes`, then undone (`.tmp/aw9/ladder/`). Lambda-set pairs: `.tmp/y0d/dupsw2.py` on the pre-pass IR of release speed `--debug` builds (`.tmp/aw9/ir/`).

| Variant | Lift arm | todomvc | stress | Other apps | Pairs todomvc, stress, jsbench (base 8, 12, 1) | Correct |
|---|---|---|---|---|---|---|
| v1 | type change and `await_box` only; the arm zooms and reads at depth 0 | +22 | +70 | 0 | not measured | no: a nested each reads the wrong item |
| v2 | `(z.get)(s, env, d)`, `d + z.step`, `Ctx.zoom(cs, z, d)` | +22 | +70 | 0 | 8, 12, 1 | yes |
| v2b (kept) | v2 with `get = z.get`, `step = z.step` taken at lift time (Y0e shape) | -96 | +135 | 0 | 7, 11, 1 | yes |

v2b is kept: the smaller total (+39 B against +92 B) and one lambda-set pair less in todomvc and stress (the pair removed is the existing `switch_case19`/`switch_case16`, 15 instructions; no new pair), though stress alone is 65 B larger than with v2. v1 equals v2 to the byte, so the real depth costs nothing over a depth-0 zoom. `--debug` function diff (`.tmp/v0f/fdiff.py`, speed `--debug` wasm against the base): v2 todomvc +84 B of code, stress +631 B; v2b todomvc -18 B, stress +1,135 B (renamed and re-inlined functions).

### AW9.1.4 Gates (each capped, one at a time; base `ebcfab9`; `.tmp/aw9/*.res`)

| Gate | Result |
|---|---|
| core `roc test` | `All (104) tests passed` |
| `await_block_test` (built and run) | `await block: 14 steps passed`, `raw starts, 4 steps passed, render law at each` |
| `await_swap_test` | correct host 0 law failures, 0 broken; mutants `no_swap` 10, `stale` 3, `accept_stale` 1 broken (unchanged) |
| ci `test` | pass (193 s) |
| ci `e2e-web-1` (with `await_test`, `await_block_test`, `await_swap_test`, `settles_test`; hosted-check of the four web hosts) | pass (407 s) |
| ci `e2e-web-2` | pass (364 s), `alloc_limits.txt` unchanged |
| ci `l3-sets` | pass (363 s; a first run failed to start its server: port 8791 held by another agent's server) |
| ci `parity-web` | pass (57 s) |
| `zig build boink-test` | pass; only the four await goldens changed |
| `zig build boink-lsp-test` | pass, `lsp: 0 failed` |
| e2e-templates in two capped parts (test lists of `scripts/boink-e2e.sh`) | `boink e2e: passed 16, failed 0` (240 s) and `passed 8, failed 0` (109 s) |
| desktop (`blitz-host`, `blitz-test-1`, `-2`, `-3`) | pass (165, 351, 175, 150 s); hosted-check of `libhost.a` 15 of 15 |
| ci `dvui-test-sched`, `dvui-tpl`, `dvui-check` | pass (115, 65, 92 s) |
| `roc glue` (`platforms/blitz/glue/ZigGlue.roc`, and `RustGlue.roc` for desktop) of web, desktop and DVUI `main.roc` | patch output equals base output, and equals the committed glue |
| sizes | pass: no size over its budget; template apps equal the record (AW9.1.2) |

### AW9.1.5 Mutants (each capped and reverted; `.tmp/aw9/mut-*.res`)

| Mutant | Caught by |
|---|---|
| `TestHost.settle!` passes env `[]` | `await_block_test` step 12, the first settle in an each item: `stale each index` (the item zoom reads `env[0]` of `[]`) |
| `Lift` passes `d` for `d + step` | `await_block_test` step 17 (nested each): group 0, item 1 shows `raw P`, not `raw Q` (the inner zoom reads the group's index) |
| `await_box` passes env `[]` | left for 9.2 (`rows_tpl_test`, once boink reads the env in the start) |

### AW9.1.6 Left for 9.2 to 9.4

| Step | What |
|---|---|
| 9.2 (boink session) | `boink_start` binds the task at the start from `_boink_m, _boink_env, _boink_d`; `boink_await_K` a real start for item tasks; `boink_aw` one form; `AWAIT TASK` in a part goes. The comment over the no-op `boink_await_K` ("the view knows no env at the start") is stale since 9.1 and goes with the no-op |
| 9.3 | DVUI view lowering: item tasks, key scope |
| 9.4 | TEMPLATES_DESIGN 4.3, docs/dvui/TEMPLATES.md and README limits rows |

## AW11 result: an `Html.await` in a plain view in a template settles

Built 2026-11-28 on `37eb364` (BOINK_CONSOLIDATE row AW11). Before, `boink_raw` lowered a plain view (`{@render V.view at f}`) with `Template.lower(view, boink_cx)`. The settle of `lower` does nothing, so an `Html.await` in the view showed its pending part and never settled.

### AW11.1 What was built

| Part | Change |
|---|---|
| `zig/boink/src/gen.zig` | `boink_raw : U64, (Template.Block -> Ctx(M)), (Template.Block, View(M) => {}) -> Template(M)` lowers each plain view with `Template.lower_settle(view, boink_cx, boink_settle!)`. A template with a plain view gives the settle of its `ops` to `boink_tmpl`, `boink_raw` and `boink_op`; `boink_op` names it `_boink_settle!` when no await and no switch branch reads it. A template with no plain view is unchanged |
| Core (`.tmp/aw11/core.patch`, not in the boink patch: the desktop session owns core) | `Pf.settle! : U32, View(s) => {}`: the lowering's settle takes the settled part as a view; `Pf` has no `roots`. `table_settle(ctx, settle!, roots, la)` makes the old settle from a table settle: it lowers the part with `roots` and this same settle, and hands `settle!` the table. `lower_await`, `lower_await_checked`, `settled_await` and `settled_await_checked` use it, so their meaning does not change. New `lower_settle(view, ctx, settle!)`: `lower` with a settle of a part view, as a boink template's `ops` gets it. `await_box` calls `pf.settle!(c.block, part)` and takes no `LowerAttr` |
| Why core | The settle of a template's `ops` takes a part view (the platform lowers it with `settled_await`). `lower_await` takes a settle of a table and the platform's `roots`, which the template does not have. A table cannot give back its view |
| Goldens | Only `tests/boink/m2/Shop.roc` (the one golden with a plain view); its `.roc.map` is unchanged (same line count) |
| Example, test | `examples/plain_await_tpl` (`Page.boink` places `Lookup.view` at `look`; the await's key is `id`, its task `/after/200`). `tests/e2e/plain_await_tpl_test.roc`, in `scripts/boink-e2e.sh` part 2 and `tests/e2e/parts.txt` part 2 |
| macOS | Its `ops` gets `\|_, _\| {}` as the settle, of the same type, so the generated code is the same shape; an await there stays pending, as before. No macOS golden or example has a plain view; `target_macos`, `target_macos_window` and the `examples/macos/*_tpl` checks pass |

### AW11.2 The test (check host)

| Step | Check |
|---|---|
| Mount | the `then` part of key 1 (`1: "after 200" n=0`); 1 start, 1 settle (`stat_all` 4, 5); no pending part; render law |
| `bump` (writes `n`) | the settled part shows `n=1`; render law |
| `next` (writes the key `id`) | the pending part `Loading 2`, render law; then the `then` part of key 2; 2 starts, 2 settles; render law |
| `other` (outside the place) | the settled part stays; render law |

On the base (`37eb364`, `.tmp/aw11/before.res`) the test fails at the mount: `Mismatch(Mount, "undefined")` (no `then` part after 4 s). With the fix it passes (`plain await tpl: 5 steps passed, render law after each`).

### AW11.3 Gates (each capped, one at a time; base `37eb364`; `.tmp/aw11/*.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` | pass, 217 PASS, 0 FAIL; only `m2/Shop.roc` changed |
| `zig build boink-lsp-test` | pass, `lsp: 0 failed` |
| `zig build e2e-templates-1` | `boink e2e part 1: passed 16, failed 0` |
| `zig build e2e-templates-2` | `boink e2e part 2: passed 9, failed 0` (with `plain_await_tpl_test`) |
| `plain_await_tpl_test` (built and run) | `plain await tpl: 5 steps passed, render law after each`; on the base: `Mismatch(Mount, "undefined")` |
| core `roc test` (with the core patch) | `All (104) tests passed` |
| `zig build test` | pass |
| `zig build e2e-web-1` | `34/34 browser tests passed` (with `await_test`, `await_block_test`, `await_swap_test`, `settles_test`) |
| `zig build e2e-web-2` | `33/33 browser tests passed` (with `plain_await_tpl_test`) |
| `zig build dvui-check` | pass (17 examples build) |
| sizes | not run: the permission check denied `scripts/perf-record.sh sizes`. To do before the commit |

### AW11.4 Mutants

| Mutant | Caught by |
|---|---|
| `boink_raw` back to `Template.lower(view, boink_cx)` (`.tmp/aw11/mut-lower.res`) | `plain_await_tpl_test` at the mount: `Mismatch(Mount, "undefined")` |

## AW9.2 result: an item task in an await part (bind at start)

Built 2026-11-28 on `ef71dae` (AW9.1), rebased on `37eb364` (AW10) and on `497efcb` (AW11), as step 9.2 of `.tmp/design/aw9.md` (option A; Q2 yes). boink only: `zig/boink/src/gen.zig`. Core, the engine, the hosts, glue and `build.zig` are unchanged.

### AW9.2.1 What was built

| Part | Change |
|---|---|
| `boink_start` | It takes the start's `boink_m, boink_env, boink_d` and binds the task first: `boink_task! = boink_t(boink_m, boink_env, boink_d)`, then `boink_ctx.run!` with `Io.effects`. Its task type is `Model, List(U64), U64 -> (Io({}) => Try(v, [Canceled, ..e]))` |
| Model tasks (Q2, a sub-step) | A task of the model binds its names at the start too: no `io.read!` in the start. The start's model is the model of the host's call |
| Task functions | Every task takes `\|vs..., m, env, d\|` (`_env`, `_d` when it reads no item). A task that reads an item reads it in its prelude (`t = boink_item_1(m, env, d)`) |
| The start in a part | `boink_start(\|m, env, d\| boink_task_K(boink_v0, m, env, d), ...)`: the platform lowers the part, and `Template.await_box` calls the start with the model and the env of the nested await's block |
| `boink_await_K` | A real start for every root await (`boink_start(boink_task_K, ...)`). The no-op start of an item task and its stale comment ("the view knows no env") are gone. So `TestHost` and `Template.lower` start item tasks too |
| `boink_aw` | One form for every template: the match on the await number, then the start with `Box.unbox(boink_c.model), boink_c.env, 0`. The AW6.2 item branch is gone |
| The check | `lowerAwait` accepts an item task in a `{:then}` or `{:catch}` part. `awaitTaskFail` has no in-part item message; the prop and handler-name message stays; the DVUI item message stays (step 9.3), with a reason that is true after 9.1 (the view lowering has no key scope for item paths yet) |
| Default key, `boink explain` | As AW6.2, in the part's table: `Str.inspect((t.id, lang))`, explain row `{#await} key (the model names and item paths the task reads)  reads lang team team.id` |

### AW9.2.2 Tests

| Test | What |
|---|---|
| Unit test "await item (AW6.2, AW9.2)" | The root item task: `boink_await_0 = boink_start(boink_task_0, ...)`, `0 => boink_await_0`, no `boink_start(\|_\|`, no no-op, no `io.read!`. In a part: an each over a model list, its task reads the item and the part value; the part start passes `m, env, d`; the key has `row.q`; explain `reads rows rows.q`. DVUI stays `AWAIT TASK` |
| Unit test "await (AW3)" | The task heads `\|m, _env, _d\|` and the start that binds before `run!` |
| Golden `tests/boink/await` | New: an each over `team` in the `{:then user}` part, each item's task reads `t.id`; an await in the `{:then got}` part of the outer each reads the outer item `u.id` and `got.name`. `roc check`, `roc test` (the root keys `["1", "1/0", "", "5"]`, law) |
| Golden `err_await_task` | Now the DVUI case (run.sh with a DVUI `app.roc`; `messages.dvui.txt`), and `--target=html` compiles the same template. A prop read is not reachable as a golden: `AWAIT COMPONENT` comes first (`analyseAwait`), and handler names are not in scope in markup |
| Other await goldens | `await_each`, `await_each_fields`, `target_dvui_await`, `target_dvui_await_each`: only the `boink_start` and task heads change. Every golden with no await is byte-identical |
| `examples/rows_tpl` | 4 rows (`a`, `slow`, `c`, `slow`); in each row's `{:then got}` part a nested `{#await \|io\| look!("${row.q}/2", io)}`. A query that starts with "slow" takes 2 s. The probe of bind at start (Q2): the `late` click shows an `{#if probe}` await with `key={"probe"}` whose task reads `tag`, and in the same handler starts `ctx.at(tag).run!(late!)`, which writes `tag` at once |

`tests/e2e/rows_tpl_test.roc` (check host; starts, settles: `stat_all` 4 and 5; tasks: `app.tasks()`):

| Step | Starts | Settles | Tasks | Checked |
|---|---|---|---|---|
| Mount | 6 (4 outer, 2 nested) | 4 | 2 | rows 1 and 3 show `a/2: "after 300"`, `c/2: "after 300"` (each nested task bound to its own row); law |
| Drop row 2 (outer runs) | 6 | 4 | 1 | 1 cancel; 1 call, 1 keys (drop self); law |
| Row 4 settles | 7 | 5 | 1 | its part started the nested task (`wait slow/2`); law |
| Drop row 4 (nested runs) | 7 | 5 | 0 | the nested task is canceled; law; 2.5 s later still 5 settles (no stale settle) |
| Swap | 7 | 5 | 0 | 0 calls, 0 keys; the parts and nested parts stay; law |
| `row.n` of row 1 | 7 | 5 | 0 | no start; law |
| `row.q` of row 3 | 8 | 5 | 1 | the outer task starts again, row 1 keeps both parts; law |
| Settles of row 3 | 9 | 7 | 0 | then the nested task of the new part starts and settles: `cx/2: "after 300"`; law |
| `late` (probe, Q2) | | | | the handler's task runs first (its effect is queued before the await's start) and writes `tag` = "late" before the await's task takes its first step; the await shows `tag []`, the value of its start; `tag-now` is "late"; law |

### AW9.2.3 Mutants (each capped and reverted; `.tmp/aw92/mut-*.res`)

| Mutant | Result |
|---|---|
| `m1`: the part start binds env `[]` (`boink_task_K(outer, m, [], d)`) | Killed by `rows_tpl_test` `Mount`: row 3's nested part shows row 1's result (`a/2: "after 300"\|a/2: "after 300"`) |
| `m2`: item paths left out of the default key in a part (`if (item and g.cur_part == null)`) | Killed by the unit test "await item (AW6.2, AW9.2)" (the part's key has no `row = boink_item_0(m, env, d)`; the golden `tests/boink/await` differs too). `rows_tpl_test` cannot see it: the outer key reads `row.q` as well, so a write of `row.q` drops the nested block and its new start comes anyway |
| `m3`: the nested owner is the root block (`(pf.ctx)(0)` in `Template.await_box`, core) | Equivalent on web: `rows_tpl_test` passes. The web host's `startAwait` sets the task owner (`CUR_OWNER = bh`, `platforms/web/host/host.zig` 331 to 339) for the whole start call; the `Ctx` block does not choose the owner |
| `m4` (Q2): model tasks keep `io.read!` (the model read at the task's first step, the env bound at the start) | Killed by `rows_tpl_test` `Probe` (`tag [late]`), on `497efcb`. Before the probe it was equivalent (`rows_tpl_test` and `search_tpl_test` passed on `ef71dae` and `37eb364`): no test wrote the model between a start and its task's first step |
| `m5` (left by AW9.1): `Template.await_box` passes env `[]` (core) | Killed by `rows_tpl_test` `Mount` (as `m1`) |

### AW9.2.4 Gates (each capped, one at a time; base `497efcb`; `.tmp/aw92/*-r.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` | pass, 217 PASS lines, 0 FAIL: the zig unit tests, every golden; only the await goldens changed (`await`, `await_each`, `await_each_fields`, `target_dvui_await`, `target_dvui_await_each`), and `err_await_task` is the new DVUI case |
| `zig build boink-lsp-test` | pass, `lsp: 0 failed` |
| `zig build e2e-templates-1` | `boink e2e part 1: passed 16, failed 0` |
| `zig build e2e-templates-2` | `boink e2e part 2: passed 9, failed 0` (with `search_tpl_test`, unchanged under Q2, and `rows_tpl_test` with the probe) |
| ci `e2e-web-2` | pass, 33 of 33 browser tests (353 s) |
| ci `dvui-tpl` (DVUI goldens changed) | pass (18 s) |
| `scripts/perf-record.sh sizes` | pass, every size equals the record |

### AW9.2.5 Sizes (`scripts/perf-record.sh sizes`, release, `--opt=size`; record of `497efcb`)

| App | Record | AW9.2 | Δ |
|---|---|---|---|
| counter, jsbench, todomvc, stress, shared, widgets (L3) | 73,588, 95,767, 119,455, 146,236, 99,943, 324,008 | equal | 0 |
| outer_tpl, jsbench_tpl, todomvc_tpl (size), jsbench_tpl (speed) | 72,388, 84,589, 102,188, 103,782 | equal | 0 |
| runtime.js raw, Brotli | 82,122, 22,847 | equal | 0 |

No app in the list has an await, so boink's await code does not reach them.

### AW9.2.6 Left

| Step | What |
|---|---|
| 9.3 | DVUI view lowering: item tasks (`AWAIT TASK` there now), key scope of item paths |
| 9.4 | docs/dvui/TEMPLATES.md and README limits rows |
| 9.4, known gap | The nested owner is not tested on web. The host's `startAwait` sets the owner, so the test must be a check on the host side |
| Finding | The owner of a nested task on web is the block the host passes to `startAwait` (`CUR_OWNER`), not the `Ctx` block of `Template.await_box`; a core mutant of that `Ctx` block is equivalent on web |

## AW9.3 result: an item task on DVUI (the view lowering)

Built 2026-11-28 on `b86ab1d` (AW9.2), as the boink part of step 9.3 of `.tmp/design/aw9.md`. boink only: `zig/boink/src/gen.zig`, one new golden, `build.zig` (one `dvui-tpl` entry) and a comment in `scripts/ci.sh`. Core, the engine, the hosts and glue are unchanged. The DVUI example `examples/dvui_tpl/rows` is the desktop session's.

### AW9.3.1 What was built

| Part | Change |
|---|---|
| The check | `lowerAwait` accepts a task that reads an `{#each}` item, its index or `selected` in the view lowering (DVUI), at the root and in a `{:then}` or `{:catch}` part. The start is the one of AW9.2: it binds the item from the call (the model and the env of the await's block) |
| `AWAIT TASK` | A guard with one message (a prop or a handler name). No template reaches it: a prop is only in a component, where `AWAIT COMPONENT` comes first (`analyseAwait`); a handler's names (`.event`, `ctx`) are in scope only in a handler body; a path argument of a snippet always has a place (`pushSnippet`, and `prelude` asserts it). The `item` parameter and the DVUI message are gone |
| `err_await_task` | Removed. It was the DVUI item case, which compiles now, and no other case is reachable |
| Key scope of an item task | New field `AwaitInfo.scope_deps`: for an item task with the default key, the bits of the paths its task reads (`boundBits`, so `rows.q`), without the lists of the eaches around it (`enclosingBits`, which the key's read set has). `viewScope` puts the await in that scope (`/rows.q`; `/lang /rows.q` when it also reads `lang`). A write of another field of the item (`rows[].n`) does not overlap `rows.q`, so it does not call the key hole. A write of the list (`rows`), of the item (`rows[]`) or of `rows[].q` overlaps it. An index or a whole item reads its list, so its bit stays. With `key=`, the scope is the read set of `key=`, as before |
| Part views on html | `viewScope` is also the scope of a part view on html (AW5 part tree). An item task in a part there gets the same scope: in `tests/boink/await`, `/lang /team /team.id` becomes `/lang /team.id` and `/team /team.id` becomes `/team.id` |
| `boink explain` | In the view lowering, a `scope` row for the await of an item task: `scope  {#await} key  reads rows.q (its scope: the paths its task reads, not the lists around it; ...)`. The `hole` row of the key keeps its read set (`reads rows rows.q`) |

### AW9.3.2 Tests

| Test | What |
|---|---|
| Unit test "await item (AW6.2, AW9.2, AW9.3)" | On DVUI: the task binds the row (`boink_task_0 = \|m, env, d\|` with `row = boink_item_0(m, env, d)`), `boink_await_0 = boink_start(boink_task_0, ...)`, the await in `boink_scope("/lang /rows.q", Await(...))`, the item's other hole in `/rows /rows.n`, no op list; explain: the hole row `reads lang rows rows.q` and the scope row `reads lang rows.q` |
| Golden `tests/boink/target_dvui_await_item` | `Items.boink`: 3 rows; in each row a `bump` (writes `row.n`), an `edit` (writes `row.q`), a `drop`, the label `{row.n}`, and `{#await \|io\| look!(row.q, io)}` with a static pending part; in its `{:then got}` part a nested `{#await \|io\| look!("${row.q}/2", io)}`. `swap` writes `rows = flip(rows)`. run.sh: `Items.roc`, `Items.roc.map`, `Items.explain.txt`, `roc check`, `roc test` (the keys `["\"a\"", "\"b\"", "\"c\""]`, after `bump` the same, after `edit` of row b `"\"bx\""`, after `drop` 2 keys; law) |
| `items.txt` in `dvui-tpl` | The DVUI host (simulation), below. `build.zig` `addDvuiTpl` has the entry `items` |
| Other goldens | Only `tests/boink/await/Users.roc` changes (2 scope strings). Every other golden is byte-identical |

`items.txt` (row b takes 2 s; the nested task of row a takes 2 s; the law after every step):

| Step | Calls | Started | Checked |
|---|---|---|---|
| Mount | | 3 | requests `q/a`, `q/b`, `q/c`: each task bound to its own row |
| `#other` | 1 | 3 | its label only |
| 100 ms | | 5 | rows a and c settle; their parts start the nested tasks, requests `q/a/2`, `q/c/2` (bound to their own rows) |
| 100 ms | | 5 | row c's nested task settles (`C2`) |
| `bump` of row b (pending) | 1 | 5 | the label `{row.n}` only; not the key hole |
| `bump` of row a (settled) | 2 | 5 | the label and the part's `{got}` hole (in `/rows`, the list around the part); not the nested key hole |
| `swap` | 12 | 5 | a plain write of `rows`: every hole in its scope; no task starts; the parts stay |
| `edit` of row c | | 6 | only row c starts again; then its new part starts the nested task (7), which settles |
| `drop` of row b (outer task runs) | 1 | 7 | the task is canceled |
| `drop` of row a (nested task runs) | 1 | 7 | the nested task is canceled |
| 2000 ms | | 7 | no stale settle: `canceled=7 dropped=7 running=0` (5 settles, 2 drops) |

### AW9.3.3 Mutants (each capped and reverted; `.tmp/aw93/mut-*.res`, `.tmp/aw93/mut/*.diff`)

| Mutant | Result |
|---|---|
| `m1`: the DVUI start ignores env and binds item 0 (`boink_t(boink_m, boink_env.map(\|_\| 0), boink_d)` in the view lowering) | Killed by `items.txt` line 20: requests `q/a` 3 times |
| `m2`: no item-path key scope (`viewScope` uses the key's read set: `/rows /rows.q`) | Killed by `items.txt` line 44: `bump` of row b calls 2 holes (the label and the key hole), not 1. (The unit test also checks the scope string; it was not run on this mutant.) |

### AW9.3.4 Gates (each capped, one at a time; base `b86ab1d`; `.tmp/aw93/*.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` | pass, 219 PASS lines, 0 FAIL (217 on `b86ab1d`: `err_await_task` gone, 3 lines of `target_dvui_await_item` new). The zig unit tests pass (a first run failed 2 of 90: the AW6.1a test still expected `AWAIT TASK`, and a tab count in the new check; both fixed in the tests only, `boink-test-1.res`). Of the old goldens only `tests/boink/await/Users.roc` changes |
| `zig build boink-lsp-test` | pass, `lsp: 0 failed` |
| ci `dvui-tpl` | pass, 10 scripts (5 examples, 5 target tests with `items.txt`) |
| ci `dvui-check` | pass |
| ci `dvui-test-sched` | pass |
| `zig build e2e-templates-2` | `boink e2e part 2: passed 9, failed 0` (`rows_tpl_test` with the new part-view scope `/rows.q` of its nested await) |
| `scripts/perf-record.sh sizes` | pass, every size equals the record |

### AW9.3.5 Sizes (`scripts/perf-record.sh sizes`, release, `--opt=size`)

Every row equals the record (the record of `497efcb`, which AW9.2 also equals): counter 73,588, jsbench 95,767, todomvc 119,455, stress 146,236, shared 99,943, widgets 324,008, outer_tpl 72,388, jsbench_tpl 84,589, todomvc_tpl 102,188, jsbench_tpl (speed) 103,782; runtime.js 82,122 raw, 22,847 Brotli. No app in the list has an await.

### AW9.3.6 Left and findings

| Item | What |
|---|---|
| Desktop session | `examples/dvui_tpl/rows` with its script and two `addDvuiTpl` entries (design 9.3). The golden's names: `boink_await_0 = boink_start(boink_task_0, boink_part_0, ...)` for the row's await, `boink_task_1` with `\|m, env, d\| boink_task_1(boink_v0, m, env, d)` in `boink_part_0` for the nested one, the scopes `/rows.q` |
| 9.4 | README limits row (it still says an item task in a part or on DVUI is `AWAIT TASK`); BOINK_TASK_WRITES 4.3 rows |
| Finding: the part's holes in an each | A hole of a `{:then}` part in an `{#each}` that reads only the part value (`{got}`) is in the list's scope (`/rows`, from `enclosingBits`), not in `/@part`. So any item write calls it (`bump` of a settled row: 2 calls). Not changed here: it changes every part in an each |
| Finding: an item write calls every hole of the item | The other holes of an item are in `/rows /rows.x`; the label `/rows` overlaps every item write (`rows[].n`), so on DVUI an item write calls all holes of the item, as `labels.txt` and `todos.txt` show. Only the await's key scope leaves the list out (this step) |
| Finding: `rows = rows.swap(0, 1)` on DVUI | In this golden, a handler `rows = rows.swap(0, 1)` (a shape edit, `click =/rows`, mode 4) failed the DVUI engine check: "broken promise: read set: after the "click" handler, whose write set the template states, a key of an each changed from "1" to "2"". The golden uses `rows = flip(rows)` (a plain write). Not isolated from item awaits; for the desktop session (engine, host) |

## AW9 result: an item task everywhere an await can be

Row AW9 of docs/BOINK_CONSOLIDATE.md, design `.tmp/design/aw9.md` (option A). Steps 9.1 to 9.4 are done (2026-11-28). Left: the desktop session's `examples/dvui_tpl/rows`.

| Step | Result | What |
|---|---|---|
| 9.1 | [AW9.1 result](#aw91-result-the-views-await-start-gets-the-model-env-and-depth-of-its-call) | Core: `View.Await`'s start takes `(s, List(U64), U64, Str, Ctx(s), ...)`, the order of `Ctx.Act`. `Template.await_box`, `Lift` (at the real depth) and `TestHost.settle!` give it the model, env and depth of the call |
| 9.2 | [AW9.2 result](#aw92-result-an-item-task-in-an-await-part-bind-at-start) | boink: every task binds its inputs at the start, from the call (model tasks too). An item task compiles in a `{:then}` or `{:catch}` part. The view's start of an item task is a real start, so `TestHost` and `Template.lower` start it |
| 9.3 | [AW9.3 result](#aw93-result-an-item-task-on-dvui-the-view-lowering) | boink: an item task compiles in the DVUI view lowering. In a view, the label scope of an item task's default key is the paths its task reads (`/rows.q`) |
| 9.4 | this section | Docs: a row of 4.1, the Template row of 4.3, the README limits row, the AW6.2 comment in `lowerAwait`. docs/TEMPLATES_DESIGN.md 4.3 was correct already (AW9.2 and AW9.3 changed it) |

A write of another field of the item (`rows[].n`) does not start the task again on any target. The hole calls differ:

| Where | Key hole on a write of `rows[].n` |
|---|---|
| A view (DVUI, and a part view on html) | Not called: the scope is `/rows.q` (AW9.3) |
| The op list on html (a root `{#each}`) | Called once, with no start: the key's read set has the list (`rows rows.q`), and the write mask of `rows[].n` has the list bit (`overlaps` in `hostlib/engine/compile.zig`; only the keys mask of an each leaves it out). The key is the same, so the host keeps the block |

Checked (AW9.4) with `examples/rows_tpl` on the check host (`.tmp/aw94/probe.res`): a `bump` of a settled row calls 10 holes and starts nothing (6 starts before and after). With the part's `{got}` hole made static, it calls 9. The 10 are the 4 `id` holes and the label of the row, the key hole, and 4 holes of the settled part and its nested part (each in `/rows`, AW9.3 finding). The nested await's key hole is in `/rows.q`, so it is not called. Row AW12 of docs/BOINK_CONSOLIDATE.md has the part holes.

| Item | What |
|---|---|
| Known gap | The owner of a nested task is not tested on web. The web host's `startAwait` sets the owner (`CUR_OWNER`), so a core mutant of the `Ctx` block is equivalent there (AW9.2.3, `m3`). It needs a check on the host side |
| Read bits | Each item path that a task reads has its own read bit (`rows.q`). Past 63 paths, the paths share bit 63, which every write wakes: the result stays correct, with more hole calls. No test app is near the limit |
| Left | `examples/dvui_tpl/rows` with its script (desktop session) |

## AW6.3a result: the settle interface for components (D1)

Built 2026-11-28 on `b86ab1d` (BOINK_CONSOLIDATE row AW6, step 6.3a of `.tmp/design/aw63.md`, decision U1). Before, a component's `ops` had no settle: the parent called `Tag.ops(scope, props, boink_cx, boink_st)`. An await in a component (step 6.3b) needs the platform's settle in the component's op list. Each `.boink` compiles alone, so the parent does not know if a component has an await.

### AW6.3a.1 The interface (D1)

| Part | Form |
|---|---|
| Component (`boink_template`) | `\|scope, props, boink_cx, boink_st, boink_settle!\|`, a 5th parameter. `_boink_settle!` when nothing in the component settles (no await, no component). markup.zig still finds a component module by `"\nboink_template = \|scope, props"` |
| Use (parent) | `Tag.ops(boink_scope_N, { ... }, boink_cx, boink_st, boink_settle!)`: the settle of the parent's own `ops` |
| Parent op list | A template that uses a component names the settle in `boink_template` and gives it to `boink_list` or `boink_tmpl`, and they give it to `boink_comp = \|..., boink_n, boink_cx, boink_st, boink_settle!\|`. `boink_op` names it `_boink_settle!` when no await and no switch branch reads it (as in AW11) |
| Component in a component | The middle component names `boink_settle!` and passes it on; a switch branch in a component gives it to `boink_list` too |
| Today | No component can have an await (`AWAIT COMPONENT` stays until 6.3b). So every component gets the settle; a component that uses no component names it `_boink_settle!` |
| Type | The settle has the type of the root's: `(Template.Block, View(Model) => {})`. A component module has no annotations; `roc check` of the use types it |

### AW6.3a.2 The ladder (build and measure D1; D2 only if D1 costs)

Measured as `scripts/perf-record.sh sizes` builds: `scripts/roc-build-app.sh <roc> size <app> <out> release` (release-ops for a template app, `--opt=size`). The m2 app is `tests/boink/m2` (the golden `Shop.boink`, `Counter.boink`, `Plain.roc`). Its `app.roc` exposes no `ops`, so the measure used a copy of the case with `ops = Shop.ops` (`tests/boink/zz_m2size` in the worktree, deleted after the measure; not in the patch). Logs: `.tmp/aw63a/ladder-before.res`, `ladder-after.res`.

| App | Base `b86ab1d` (B) | D1 (B) | Δ |
|---|---|---|---|
| `examples/parts_tpl` | 107,841 | 107,841 | 0 |
| m2 app (`tests/boink/m2`, with `ops`) | 114,105 | 114,105 | 0 |

The two wasm files of each app differ in 4 bytes at the same size. D2 (sibling scan, `Options.await_comps`, scope.zig `hasAwait`) was not built: D1 met the rule of U1 (+0 B on parts_tpl and the m2 app, every recorded row equal).

Every recorded row with D1 (`scripts/perf-record.sh sizes`, no `--update`; `.tmp/aw63a/sizes.res`), against `perf/sizes.tsv` (record of `37eb364`, equal to `b86ab1d`):

| Key | Record (B) | D1 (B) | Δ |
|---|---|---|---|
| `web/size/counter.wasm`, `jsbench`, `todomvc`, `stress`, `shared` | 73,588, 95,767, 119,455, 146,236, 99,943 | equal | 0 |
| `web/size/outer_tpl.wasm`, `widgets` | 72,388, 324,008 | equal | 0 |
| `web/size/jsbench_tpl.wasm`, `todomvc_tpl` | 84,589, 102,188 | equal | 0 |
| `web/speed/jsbench_tpl.wasm` | 103,782 | equal | 0 |
| `web/runtime.js.raw`, `web/runtime.js.br` | 82,122, 22,847 | equal | 0 |
| `web/size/parts_tpl.wasm` (new, budget `-`) | new line | 107,841 | - |

Before the record had the new key, the run exited 1 for one reason: `web/size/parts_tpl.wasm` had no line. `scripts/perf-record.sh sizes --update` then wrote it as the line `web/size/parts_tpl.wasm 107841 -` (tab-separated) (`.tmp/aw63a/sizes-update.res`). The diff of `perf/sizes.tsv` changes only the header lines `commit`, `date` and `machine`, and adds that line (`.tmp/aw63a/sizes-diff.res`). After the update, `sizes` passes: every size equals the record (`sizes-after-update.res`). For a row with budget `-` the check skips only the budget test: with the recorded value of parts_tpl set to 107,000 for one run, `sizes` passed and reported `web/size/parts_tpl.wasm: 107841 B, recorded 107000 B (841 B), budget - B` and "1 size(s) differ from the record" (`sizes-differs-probe.res`; the file was restored, cmp equal). No app of the record has a component, so D1 does not reach them.

### AW6.3a.3 Decision

D1. The size rule of U1 holds, and D1 has one `ops` type for every component and no cross-file work: the parent's output does not depend on the component's content. D2 stays the fall-back if a later component app shows a cost.

### AW6.3a.4 Tests and mutant

| Test | Check |
|---|---|
| Goldens | `tests/boink/m2/Counter.roc` (the 5-parameter `boink_template`) and `tests/boink/m2/Shop.roc` (`boink_comp` and `Counter.ops` with the settle). No other golden has a component, so no other golden changed. With the base gen.zig the goldens differ (`.tmp/aw63a/revert-check.res`), so `boink-test` fails |
| Unit test "component settle (AW6.3a, D1)" | The component's `boink_template` with `_boink_settle!`; the parent's `boink_template`, `boink_comp` and the call `Counter.ops(..., boink_cx, boink_st, boink_settle!)`; a component that uses a component passes `boink_settle!` on; a template with no component keeps `_boink_settle!` |

| Mutant | Caught by |
|---|---|
| The parent passes `\|_, _\| {}` to the component in place of its settle (`Tag.ops(..., boink_cx, boink_st, \|_, _\| {})`; `.tmp/aw63a/mut-noop-settle.res`) | The unit test "component settle (AW6.3a, D1)": `missing 0 => Counter.ops(boink_scope_0, { label: boink_prop_0_label }, boink_cx, boink_st, boink_settle!)`; 90 pass, 1 fail of 91 |

There is no e2e test yet: no component has an await, so no settle reaches a component. Step 6.3c adds it.

### AW6.3a.5 Gates (each capped, one at a time; base `b86ab1d`; `.tmp/aw63a/*.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` | pass, 217 PASS, 0 FAIL; only `m2/Shop.roc` and `m2/Counter.roc` changed |
| `zig build boink-lsp-test` | pass, `lsp: 0 failed` |
| `zig build e2e-templates-1` | `boink e2e part 1: passed 16, failed 0` (roc through the build-and-exec shim `.tmp/rocwrap/roc`: with the plain roc every test exits 2 on the Playwright package warning, `.tmp/aw63a/e2e-templates-1-plainroc.res`) |
| `zig build e2e-templates-2` | `boink e2e part 2: passed 9, failed 0` (the same shim) |
| `scripts/ci.sh --only dvui-check` | pass |
| `scripts/ci.sh --only dvui-tpl` | not run: no `target_dvui_*` golden changed |
| `scripts/perf-record.sh sizes` | before `--update`: exit 1, only because the new key `web/size/parts_tpl.wasm` had no line; every recorded row equal. `sizes --update`: the new row parts_tpl 107841, budget `-`. After: pass, every size equals the record |

## AW6.3 result: `{#await}` in a component (html)

Built 2026-11-28 on `9fa2520`, as steps 6.3b, 6.3c and 6.3e of `.tmp/design/aw63.md` (decisions U2, U3, U4, U6). boink only: `zig/boink/src/gen.zig`, a new golden, a new example and its browser test, the e2e lists. Core, the engine, the hosts and glue are unchanged. Step 6.3a (the settle of a component's `ops`, D1) is the section "AW6.3a result".

### AW6.3.1 What was built (6.3b)

| Part | Change |
|---|---|
| The check | `AWAIT COMPONENT` only in a component on the view lowering (DVUI), with a narrower message: "not yet (step 6.3d); the html target has it". macOS has `AWAIT TARGET` first |
| A prop in a task (U2) | A prop is a function of `(m, env, d)`, so the task binds it at its start, as a field. `lowerAwait` accepts it. `AWAIT TASK` is a guard for handler names only |
| Default key (U2) | The prop names join the model names: `Str.inspect((q, label))` |
| Task | `boink_task_K = \|scope, props, vs..., m, env, d\|` (`_scope`, `_props` when not read) |
| Starts | `boink_await_K = \|scope, props\| boink_start(\|m, env, d\| boink_task_K(scope, props, m, env, d), \|boink_r\| boink_part_P(scope, props, boink_r), ...)`: a function, so each use has its own start (design 2.7). The view writes `boink_await_K(scope, props)`; a nested start (`startCall`) passes `scope, props` and the outer values |
| `boink_start` | No annotation in a component (its module names no root model); the use types it |
| Part tables | `boink_i, scope, props, vs..., m, env, d[, ev]` |
| Part view (U3) | `boink_part_P = \|scope, props, vs\|`; no `/@part` root and no AW5 labels (`viewLabels` is false in a component's part tree): the part reads all, and the label scope of the use's place (op 7 in the parent) gives its labels |
| Part refs | `tRef`, `kRef`: `\|m, env, d\| boink_texts_pP(i, scope, props, vs, m, env, d)`. `hrefEvent`: `On(event, U8.bitwise_and(mode, scope.modes), Pure(...))`, the mask of `boink_on` |
| Root tables | The AW3 rescan (part arms in their own tables) also sets `scope`/`_scope` and `props`/`_props` from the root arms |
| Op list | `boink_aw = \|scope, props, boink_j, boink_cx, boink_settle!\|`, `0 => boink_await_0(scope, props)`; op 17: `boink_aw(scope, props, boink_o.j, ...)`. The settle is the one of the component's `ops` (AW6.3a) |
| An each over a part value | `boink_item_N = \|scope, boink_vP, env, d\|` in a component: its env index is `env.get(d + scope.step)` |
| `boink explain` | A part row: `scope  {:then} part  reads all (in a component; its place gives its labels where it is used)` |

### AW6.3.2 Tests

| Test | What |
|---|---|
| Unit test "await component (AW6.3)" | The task head and prelude (state and prop), the key `Str.inspect((q, label))`, `boink_await_0 = \|scope, props\| ...`, the view's `boink_await_0(scope, props)`, a nested start with `scope, props, boink_v0`, the part table and view heads, the two masked part handlers (mode 0 and a drop, 8), an each in the part at `d + scope.step`, `boink_aw` and op 17, `boink_template` with the settle; no `boink_start :`, no `/@part`, no `boink_scope(`; the explain row; with `key={q}` the root table is `_props` while the part reads the prop (the rescan); DVUI is `AWAIT COMPONENT` |
| Golden `tests/boink/await_comp` | `Child.boink` (a component; its task reads `q` and the prop `label`; the `{:then}` part has a pure handler that writes `q`, an each over the state list `tags` with a drop, and a nested await; a `{:catch}` part) and `Parent.boink` (use 1 at the root field `a` with `label="one"`, use 2 in each item of `rows` with `label={title}`). Module, map, explain of both; `roc check`; `roc test`: the keys of the three uses, a write of `a.q` changes only use 1's key, a write of `title` only the item uses' keys, the component's handler writes its own use's state, a drop of an item drops its await, the op list equals `Template.lower(view)`; the law in each |
| Golden `err_await_component` | Now a run.sh case (as `err_await_task` was): with a DVUI `app.roc` boink fails with `messages.dvui.txt`; `--target=html` compiles the same template. Not a `messages.txt` case: `tests/lsp/client.py` reads those with the html schema |
| Other goldens | Unchanged (byte-identical) |

### AW6.3.3 The browser test (6.3c)

`examples/comps_tpl` (kept apart from `parts_tpl`, which stays await-free for its size row): `Comps.boink` uses `Look.boink` at `a` (`label="one"`) and in each row (`label={title}`). Row 1 has an empty `q` (its task fails at once: `{:catch}`); row 2 is at index 1 in the env and its `q` is "slow" (2 s). `tests/e2e/comps_tpl_test.roc` runs on the check host (`stat_all` 4 and 5: starts and settles; `app.tasks()`), in part 2 of `scripts/boink-e2e.sh` and of `tests/e2e/parts.txt`.

| Step | Starts | Settles | Tasks | Checked |
|---|---|---|---|---|
| Mount | 4 | 3 | 1 | use 1 and its nested part (`one a/2`), its tag `x`; row 1 `Missing("T")`; row 2 `wait slow`; law |
| Write `a.q` | 5 | 3 | 2 | use 1 pending again (`wait ax`), row 2 unchanged; law |
| Use 1 settles | 6 | 5 | 1 | `one ax`, then its nested task; law |
| Write `title` | 8 | 6 | 1 | rows 1 and 2 start again (their prop); row 1 `Missing("T!")`; use 1 keeps its parts; law |
| Row 2 settles | 9 | 7 | 1 | `T! slow`; its tags `y,z` (its own state, at `d + scope.step`); its nested task runs; law |
| Drop a tag in row 2's part | 9 | 7 | 1 | the tag goes; 24 hole calls, 4 keys calls (mode 8 masked to 0 by the use's modes 1: the place refreshes); law |
| Write `a.n` | 9 | 7 | 1 | no start; use 1's part shows `n` 1; law |
| Drop row 2 (nested task runs) | 9 | 7 | 0 | 1 cancel; law; 2.5 s later still 7 settles (no stale settle); law |

The design's "mount 3 starts" became 4: the env mutant needs an item use at index 1 (the parent's `env.get(d) ?? 0` binds row 1 for a start with env `[]`), so the example has a first row.

### AW6.3.4 Mutants (each applied, run, then reverted; `.tmp/aw63b/mut/*.res`, `*.diff`)

The golden check (`mut/golden.res`) generates `tests/boink/await_comp` with the mutant boink; `boink-test` compares those files byte for byte.

| Mutant | Result |
|---|---|
| `m1`: the task env `[]` (`boink_task_K(scope, props, ..., m, [], d)`) | As written, `roc build` of `comps_tpl` fails (unused `env`). `m1b` (`\|m, _env, d\|`): killed by `comps_tpl_test` `MountTexts` (row 2 binds row 1: `Missing("T")\|undefined`); `Child.roc` differs |
| `m2`: the prop left out of the default key | Killed by `comps_tpl_test` `Title` (row 1 still `Missing("T")`); `Child.roc` differs. The golden's `roc test` and the unit test check the key too (not run on this mutant) |
| `m3`: a part `On` without the mode mask | `comps_tpl_test` passes (equivalent on web: the drop step gives 24 calls, 4 keys with and without the mask). Caught by the golden (`Child.roc` differs, 4 lines). The unit test checks the two masked `On` strings (not run on this mutant) |
| `m4`: no `d + scope.step` (`envIdx` in a component without `scope.step`) | Killed by `comps_tpl_test` `Use2Counts` (`z,z`); `Child.roc` differs |
| `m5`: the parent dedups `boink_comp` arms by tag | Killed by `comps_tpl_test` `MountTexts` (the item uses run with use 1's scope); `Parent.roc` differs |
| `m6`: the settle not threaded (the parent passes `\|_, _\| {}`) | As written, `roc build` fails (unused `boink_settle!` in `boink_comp`). `m6b` (`if Bool.False`): `roc build` fails ("unconditional condition"). `m6c` (`\|b, p\| if b == 4294967295 boink_settle!(b, p) else {}`): killed by `comps_tpl_test` `Mount` (no part ever settles: `undefined`). The AW6.3a unit test checks the call text (not run on this mutant) |

### AW6.3.5 Gates (each capped, one at a time; base `9fa2520`; `.tmp/aw63b/*.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` | pass, 223 PASS lines, 0 FAIL (the zig unit tests; `await_comp` with roc check and roc test; `err_await_component` as run.sh; `boink check examples/comps_tpl/app.roc`). Every older golden is byte-identical. Two earlier runs failed only on wrong expectations of the new unit test (`boink-test-1.res`, `boink-test-2.res`), fixed in the test |
| `zig build boink-lsp-test` | pass, `lsp: 0 failed` |
| `zig build e2e-templates-1` | `boink e2e part 1: passed 16, failed 0` (roc through the build-and-exec shim `.tmp/rocwrap/roc`) |
| `zig build e2e-templates-2` | `boink e2e part 2: passed 10, failed 0` (with `comps_tpl_test`) |
| `scripts/ci.sh --only dvui-check` | pass |
| `scripts/ci.sh --only dvui-tpl` | not run: no `target_dvui_*` golden changed |
| `scripts/perf-record.sh sizes` | pass, every size equals the record (of `0b91f32`, MC4) |

### AW6.3.6 Sizes (`scripts/perf-record.sh sizes`, release, `--opt=size`)

| App | Record | AW6.3 | Δ |
|---|---|---|---|
| counter, jsbench, todomvc, stress, shared, widgets | 73,714, 95,893, 119,581, 146,362, 100,069, 324,134 | equal | 0 |
| outer_tpl, jsbench_tpl, todomvc_tpl (size), jsbench_tpl (speed) | 72,514, 84,715, 102,314, 103,930 | equal | 0 |
| parts_tpl (no budget) | 107,967 | equal | 0 |
| runtime.js raw, Brotli | 82,122, 22,847 | equal | 0 |

No app in the list has an await in a component: `parts_tpl` has components with no await, and their output did not change.

### AW6.3.7 Left and findings

| Item | What |
|---|---|
| 6.3d | Done: "AW6.3d result" below |
| 6.5b | macOS host (unchanged) |
| Finding: the mask is equivalent on web | A component's part handlers have modes 0 and 8 (drop self); in an item the use's modes are 1, so the mask gives 0. Without the mask the check host gives the same calls (24 holes, 4 keys on a tag drop) and the law holds. Only the golden and the unit test see it |
| Finding: number literals in a component | A component module has no annotations: `n = n + 1` with `n : U64` fails `roc check` at the use (`U64, Dec -> U64`). The goldens write `1.U64`. Not changed here (it is not an await rule) |
| Finding: unused names fail an app build | A mutant that leaves `env` or `boink_settle!` unused, or an `if Bool.False`, fails `roc build` through boink's warnings, before any test runs |
| Not run | The Y0c lambda-set check (`dupsw2.py` on the LLVM IR of `comps_tpl`, design 2.7): no IR dump was made |

## AW6.3d result: `{#await}` in a component on DVUI

Built 2026-11-28 on `fc13b92`, rebased on `ae97ae7` (SW1), as step 6.3d of `.tmp/design/aw63.md`. boink: one check removed in `zig/boink/src/gen.zig`; a new golden with its DVUI script, a new DVUI example. Core, the engine, the hosts and glue are unchanged.

| Part | Change |
|---|---|
| The check | `AWAIT COMPONENT` (in a component on the view lowering) is removed from `analyseAwait`. No target rejects an await in a component: html since AW6.3, DVUI now; macOS has `AWAIT TARGET` first. The golden `err_await_component` is removed (no template reaches the error) |
| The view lowering | No change. The component's view already takes the AW6.3 forms: `boink_task_K = \|scope, props, m, env, d\|`, `boink_await_K = \|scope, props\| boink_start(...)` written as `boink_await_K(scope, props)` in the view, nested starts with `scope, props`, parts `boink_part_P = \|scope, props, vs\|`. A component's view writes no labels (`viewLabels`), so its parts read all; the label scope of the use's place in the parent's view gives them (`boink_scope("/title /rows /rows.c", Child.view(...))`) |
| Unit test | "await component (AW6.3)": the DVUI case compiles, with the start a function of `scope, props`, no `boink_scope(`, no `/@part`, no op list |

### AW6.3d.1 Tests

| Test | What it checks |
|---|---|
| Golden `tests/boink/target_dvui_await_comp` (run.sh) | Child.boink (task reads `q` and the prop `label`; a `{:then}` part with a handler that writes the state and a nested await reading the part value and the prop; a `{:catch}` part) and Parent.boink (use 1 at `a` with `label="one"`, a use in each row of `rows` with `label={title}`) on the dvui schema: module, map, explain, `roc check`, `roc test` (per-use keys `("one", "a")`, `("t", "r")`, `("t", "s")`; `a.q` changes use 1's key only, `title` the item uses' keys only, `other` and a use's `n` no key; a drop takes its await away; the law after each) |
| `comps.txt` (dvui-tpl, DVUI headless host) | Mount: 3 starts with their own URLs (`one/a`, `t/r`, `t/s`). `other`: 1 call, 0 starts. Settles start the nested tasks with their own prop (`one/A/2`, `t/R/2`). A use's `n`: 10 calls, 0 starts. `a.q`: 2 calls, use 1 restarts, its running nested task goes. `title`: 7 calls, only the item uses restart (`tx/r`, `tx/s`; row 2's running task canceled). Drop of row 2 while its task runs: canceled. End: started=10 canceled=10 dropped=10 running=0 (no stale settle); law after every step |
| Example `examples/dvui_tpl/cards` (`cards.txt`, dvui-tpl, built by `boink build`) | Card (task reads `city` and the prop `unit`) at the root field `home` and in each row of `cards`, every use with `unit={unit}`: 3 starts; a 404 shows the `{:catch}` part; a part handler writing a field no task reads (`seen`) starts nothing; the `{:catch}` part's handler writes `city` and restarts its use only; `unit` restarts all three with the new prop and cancels the running one; a drop cancels; no stale settle; law after every step |

### AW6.3d.2 Mutants (each on a copy of the golden's Child.roc, built and run on comps.txt with a 60 s limit; `.tmp/aw63d/mut/`)

| Mutant | Killed by |
|---|---|
| The start ignores the env (`boink_task_0(scope, props, m, [], d)`): the use in row 2 binds row 1's state | comps.txt line 23 (requests `t/r` twice) |
| The start binds the first use's props (`{ label: \|_, _, _\| "one" }`) | comps.txt line 21 (requests `one/r`, `one/s`: no route, the tasks settle at once) |
| The prop left out of the key (`Str.inspect(q)`) | comps.txt line 67 (the `title` write calls 0 holes, not 7; the item uses do not restart) |

### AW6.3d.3 Gates (each capped, one at a time; base `ae97ae7`; `.tmp/aw63d/*.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` | pass, 225 PASS lines, 0 FAIL (`target_dvui_await_comp` with roc check and roc test; `err_await_component` gone) |
| `zig build boink-lsp-test` | pass, 0 failed |
| `dvui-tpl` | pass, 14 scripts (`cards.txt`, `comps.txt` new) |
| `dvui-check`, `dvui-test-sched` | pass |
| `e2e-templates-2` | pass, 10/10 (roc through the build-and-exec shim) |
| sizes | pass: every size equals the record |

### AW6.3d.4 Findings

| Item | What |
|---|---|
| A component's handler is not narrowed on DVUI | A component's handlers have no write labels of their own (`boink_on(scope, props, "click", ...)`: the component does not know its place), so a write of `n` in one use calls 10 holes, the key holes among them; the keys stay, so nothing starts. Narrowing it needs the use's labels in the component's handler (the later row of design 2.5) |
| Generator bug (not an await rule): an unused `m` | A template whose only text hole is an `{#each}`'s outer-fields hole (`0 => ""`) gets `boink_texts = \|boink_i, m, _env, _d\|` with `m` unused, and `boink build` fails on the warning. Found in the first `examples/dvui_tpl/cards`; the example has a `{unit}` label, so it has another hole. Not fixed here (`gen.zig` is the boink session's) |
| Unused names fail a mutant's build | As in AW6.3: a mutant that leaves `env`, `label` or `props` unused fails `roc build` on the warning; the mutants rename them (`_env`, `_props`) |

## AW12 result: the holes of a part in an `{#each}`

Built 2026-11-28 on `fc13b92`, row AW12 of docs/BOINK_CONSOLIDATE.md (AW9.3 finding F1). The compiler change is in `zig/boink/src/gen.zig` only. Tests: `examples/rows_tpl` and `tests/e2e/rows_tpl_test.roc`, the golden `tests/boink/target_dvui_await_item` with `items.txt`, `examples/dvui_tpl/rows/rows.txt`, the golden `tests/boink/await`, a new unit test. Core, the engine, the hosts, glue and `build.zig` are unchanged.

### AW12.1 The problem

`enclosingBits` gives a node in an `{#each}` item the bits of the lists around it: the node reads its item through the env (the item's index), and the env changes only when a list changes. A `{:then}` or `{:catch}` part inside the item got these bits too. So a hole of the part that reads only the part value (`{got}`) was in `/rows`, and the engine's `overlaps("rows[].n", "rows")` is true: every write of an item field called it.

### AW12.2 The rule

| Node in a part in an item | Before | AW12 |
|---|---|---|
| A hole that reads only part values (`{got}`) | `/rows` | no scope of its own: the part root `/@part` |
| A hole that reads an item field (`{row.t}`) | `/rows /rows.t` | `/rows.t` |
| A hole that reads `row.id` (`id="got-{row.id}"`) | `/rows /rows.id` | `/rows.id` |
| A hole that reads the index (`{i}`) or the whole item (`{row}`) | `/rows` | `/rows` (no change: `boundBits` gives them the list bit) |
| The key hole of a nested await (read set) | `rows rows.q` | `rows.q` (its scope was `/rows.q` already, AW9.3) |
| The keys of an each in the part over `row.tags` | `rows rows.tags` | `rows.tags` |
| A node in an each in the part | the bits of that each's list | the same |
| The pending part, the item's other holes | `/rows /rows.n` | the same (row AW13) |
| A component's part | reads all (AW6.3) | the same |

### AW12.3 Why it is correct

| Write | Before | AW12 | Why |
|---|---|---|---|
| `rows[].n` (an item field that no part hole reads) | every part hole of the item | no part hole | `rows[].n` does not overlap `rows.t`, `rows.id`, `rows.q` or `@part` |
| `rows[].t` (an item field that a part hole reads) | every part hole of the item | the holes that read `t` | `rows[].t` overlaps `rows.t` |
| `rows` (a plain write: `flip`, `rotate`) | every part hole | the part holes that read the item or the index | `rows` is a prefix of `rows.t`, so it overlaps it. A hole that reads only part values keeps its value: the part's block is in the item's block, which the engine keeps by the item's key |
| `rows[]` (a write of the whole item) | every part hole | the part holes that read the item | `rows[]` overlaps `rows.t` |
| A shape edit on html (`rows.swap`, a drop self) | no part hole (the host moves or drops the blocks) | the same | The host calls no hole for a moved block (`SwapCalls` 0, `DropCalls` 1, AW6.2) |
| A write of the field the task reads (`rows[].q`) | the key hole: a new key | the same | The new key drops the part before its holes are called |

The part value is a function of the await's key: the part stays only while the key is the same. A part's node reads the item only by its bound paths (`boundBits`). An index or a whole item gives the list's bit, so a write of the list still reaches such a hole. This is the rule of the await key's scope in AW9.3 (`AwaitInfo.scope_deps`), applied to the part.

The implementation: `PartInfo.each_base` is the depth of `each_stack` where the part starts. In a part, `enclosingBits` counts only the eaches from `each_base`, the eaches inside the part. One change reaches every read set that uses `enclosingBits` in a part: text and attribute holes, `{#if}`, `{#key}` and switch holes, the keys of an each, `select=`, a `{@render}` place, a component use. The html part views (AW5) and the DVUI view lowering use the same read sets (`viewScope`, `holeDeps`), so both targets change the same way.

### AW12.4 Hole calls

`tests/e2e/rows_tpl_test.roc` (check host). The `bump` of settled row 1 (writes `rows[].n`); `.tmp/aw12/measure-*.res`, `.tmp/aw12/mut-m1.res`:

| Template | Before AW12 | AW12 | Which |
|---|---|---|---|
| `examples/rows_tpl` of `fc13b92` (4 `id` holes) | 10 | 6 | AW12: the 4 `id` holes, the label `bump {row.n}`, the key hole. Before: and 4 part holes (`{got}`, `{got2}`, 2 `id` holes) |
| `examples/rows_tpl` now (a `tick` button, `{row.t}` in the part) | 13 (mutant `m1`) | 7 | AW12: the 5 `id` holes, the label, the key hole. Before: and 6 part holes |
| The same, `tick` of row 1 (writes `rows[].t`, read only in the part) | 13 (not run: `m1` stops at the bump) | 8 | AW12: the 7, and `{row.t}` |
| `examples/rows_tpl` of `fc13b92`, `edit` of row 3 (writes `rows[].q`) | 8 | 8 | The new key drops the part |

The 7 calls that stay are the op list's holes of the row. They read the list (`rows`), and the write mask of `rows[].n` has the list bit (AW9.4). Row AW13 is about these holes.

DVUI scripts (the headless host; `expect calls` is exact; "before" is the script of `fc13b92`, which passes there):

| Script, step | Before AW12 | AW12 |
|---|---|---|
| `rows.txt`, `bump` of a settled row (rows a and c) | 2 | 1 (the label `{row.n}`) |
| `rows.txt`, `rotate` (a plain write of `rows`) | 11 | 9 (`{got}` of rows a and c not called) |
| `items.txt` now (`{row.n}` in the part), `bump` of settled row a | 3 (not run: the label, `{got}`, `{row.n}`) | 2 (the label and the part's `{row.n}`) |
| `items.txt` now, `swap` (`flip`) | 14 (not run) | 11 (`{got}` and `{got2}` not called) |

Every other step of the three scripts has the same counts.

### AW12.5 Tests

| Test | What |
|---|---|
| Unit test "await part in an each (AW12)" | html: `{s}` with no scope (in `/@part`), `{row.n}` in `/rows.n`, the index in `/rows`, an each in the part over `row.tags` in `/rows.tags`; explain `reads nothing`, `reads rows.n`; the root await's key keeps `reads rows rows.q`. DVUI: the same scopes in the part view, and the item's own hole in `/rows /rows.n` |
| `rows_tpl_test` | New steps `BumpCalls` (7), `Tick` (`t-1` is 1, `t-3` is 0) and `TickCalls` (8); law after each |
| `items.txt` | A new part hole `<label class="pn">{row.n}</label>`: `bump` of row a calls 2 and shows `pn` 1 in row a, 0 in row c; `swap` calls 11 and the `pn` values move with their rows; law |
| `rows.txt` | The counts above; law |
| Golden `tests/boink/await` | `Users.roc`, `Users.explain.txt`: the parts in the eaches over `team` (5 scopes and 7 explain rows: `/team` becomes no scope, `/team /team.name` becomes `/team.name`, the nested key `reads team.id`) |
| Golden `tests/boink/target_dvui_await_item` | `Items.boink` (the `pn` hole), `Items.roc`, `Items.roc.map`, `Items.explain.txt` |

### AW12.6 Mutants (each applied, run, then reverted; `.tmp/aw12/mut-*.res`, `.tmp/aw12/mut-*.diff`)

| Mutant | Result |
|---|---|
| `m1`: in a part, `enclosingBits` counts every each (`from = 0`): the part holes are in the list's scope again | Killed by `rows_tpl_test` `BumpCalls` (`13\|0`, not `7\|0`), by `rows.txt` line 55 (a bump of row a calls 2, not 1) and by the unit test (`missing View.el("b", [], [TextOf(`) |
| `m2`: in a part, an item path of an each around the await gives no bit (`boundBits`, `.item` with a path): a part hole that reads an item field is not in its scope | Killed by `rows_tpl_test` `Tick` (`7\|0\|0`: `t-1` stays 0, a stale part) and by `rows.txt` line 69 (`rotate` calls 7, not 9: the nested key holes are not called), and by the unit test (`missing View.el("i", [], [boink_scope("/rows.n", TextOf(`). `items.txt` was not reached (`dvui-tpl` stops at the first script that fails) |
| `m3`: in a part, the index of an each around the await gives no bit: a write of the list no longer reaches a part hole that reads the index | Killed by the unit test "await part in an each (AW12)" (`missing View.el("u", [], [boink_scope("/rows", TextOf(`). At run time, by the probe `.tmp/aw12/probe-index/` (`items.txt` with `<label class="pi">{i}</label>` in the part, and no drop steps) line 50: the index hole has no bit, so no write calls it (a bump of row a calls 2, not 3). The probe is not committed: see finding F1 |

The unit test runs are `.tmp/aw12/mut-m*-unit.res` (`zig build boink-test`: 92 of 93 unit tests pass, the AW12 test fails). Each mutant is reverted (`reverted: gen.zig ok` in its `.res`). The DVUI target test runs the module that its directory keeps, so each run made `Items.roc` again with the mutant boink first, then put the kept files back.

### AW12.7 Gates (each capped, one at a time; base `fc13b92`; `.tmp/aw12/*.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` (`boink-test.res`) | pass: 223 PASS lines, 0 FAIL (223 on `fc13b92`). The zig unit tests pass with the new test. Changed goldens: `tests/boink/await` (`Users.roc`, `Users.explain.txt`) and `tests/boink/target_dvui_await_item` (the template changed too). Both have an `{:then}` part in an `{#each}`. Every other golden is byte-identical |
| `zig build boink-lsp-test` (`boink-lsp-test.res`) | pass, `lsp: 0 failed` |
| `zig build e2e-templates-1` (`e2e-templates-1.res`) | `boink e2e part 1: passed 16, failed 0` |
| `zig build e2e-templates-2` (`e2e-templates-2.res`) | `boink e2e part 2: passed 10, failed 0` (with `rows_tpl_test`: `BumpCalls`, `Tick`, `TickCalls`) |
| ci `dvui-tpl`, `dvui-check`, `dvui-test-sched` (`ci-dvui.res`, logs `ci-dvui-*.log`) | pass (25 s, 75 s, 113 s): 11 scripts, with `rows` (8 events) and `items` (7 events) |
| ci `e2e-web-2` (`ci-e2e-web-2.res`, `ci-e2e-web-2.log`) | pass, 34 of 34 browser tests, 381 s |
| `scripts/perf-record.sh sizes` (`sizes.res`) | pass: every size equals the record (counter 73,714, jsbench 95,893, todomvc 119,581, stress 146,362, shared 100,069, outer_tpl 72,514, widgets 324,134, jsbench_tpl 84,715, todomvc_tpl 102,314, jsbench_tpl speed 103,930, parts_tpl 107,967; runtime.js 82,122 raw, 22,847 Brotli). No app in the list has an await |

### AW12.8 Findings

| Finding | What |
|---|---|
| F1: an index hole after a drop self | A hole that reads the index of an item (`{i}`) is stale after a drop self (`drop(row)`, W4) of an item before it. Measured on DVUI with the AW12 build (`.tmp/aw12/dvui-tpl-1-index-probe.log`: a first version of this `items.txt` with `{i}` in the part, line 82, the drop of row b: the tree has `pi` 1 and 2, the render 0 and 1; the law fails). So the committed `items.txt` has no index hole. The hole was in `/rows` before AW12 too, so this is not new. The cause [inferred]: a drop self calls only the one-key read (`DropCalls` 1), and `onlyDropsSelf` does not look at index reads. On html a shape edit (`rows.swap`) calls no hole either, so an index hole there is stale too [inferred, not run]. For the boink session (do not mark a drop self, or a shape edit, when the each reads its index) or the engine |
| F2: the op list keeps the list bit | On html the item holes outside the part (the 5 `id` holes, the label, the key hole) read `rows`, and the write mask of `rows[].n` has the list bit (AW9.4), so a bump still calls 7 holes. Row AW13 (for DVUI) is the same question |

## SW1b and BG1 result: the swap as an edit statement on DVUI, and an unused `m`

Built 2026-11-28 on `76e10c4`, rows SW1b and BG1 of docs/BOINK_CONSOLIDATE.md. The compiler change is in `zig/boink/src/gen.zig` only (two hunks: the `armTokens` comment, and the model parameter in `partTable`). Tests: the golden `tests/boink/target_dvui_await_item` with `items.txt`, `examples/dvui_tpl/rows` with `rows.txt`, a new golden `tests/boink/each_outer_only`. Core, the engine, the hosts, glue and `build.zig` are unchanged.

### SW1b.1 The swap back in the apps

SW1 made the DVUI platform forward kind 10, so `rows = rows.swap(0, 1)` in a handler works on DVUI. The two apps that used a named function (a plain write of `rows`) for the swap now use the edit statement, or have it as a new step.

| App | Change |
|---|---|
| `tests/boink/target_dvui_await_item` (`Items.boink`) | `flip` (`rs.swap(0, 1) ?? rs`, a plain write) is removed. The `swap` button is `rows = rows.swap(0, 1)`: an edit statement, mode 4 (shape), labels `click =/rows`, in `boink_acts_with!` with the report `Ctx.edit!(boink_ctx, "swap", "0 1")` and the bounds check. The golden is made again: `Items.roc`, `Items.roc.map` (the act moves to the `Ctx` table, `boink_edited`, `boink_on_with`; every source line after the script is 4 lines up), `Items.explain.txt` (`click, shape, edits rows  writes rows`; the line numbers) |
| `examples/dvui_tpl/rows` (`Rows.boink`) | `rotate` stays (a plain-write reorder with a keys call; IX1 needs it). New button `#swap` with `rows = rows.swap(0, 1)`. The comment over `rotate` no longer says that the DVUI engine check refuses a shape edit |

### SW1b.2 Hole calls (`dvui-tpl`, the headless host; `expect calls` is exact)

| Script, step | Before | SW1b | Why |
|---|---|---|---|
| `items.txt`, `click #swap` (rows a, b, c to b, a, c) | 11 (`flip`, 1 tree op) | 0 (2 tree ops) | Before: a plain write of `rows` called every hole in the list's scope: the keys hole, and 4 in row a (n, key, nested key, the part's n), 2 in row b (n, key), 4 in row c. Now: the act reports `swap 0 1`; the engine moves the two item blocks with no keys call, and no hole reads a value that the swap changes |
| `rows.txt`, `click #rotate` | 9 | 9 | No change: still a plain write |
| `rows.txt`, `click #swap` (new step, rows b, c, a to c, b, a) | - | 0 (2 tree ops) | As in `items.txt`: no keys call, no task starts or is canceled (`started=5 canceled=3 running=2`) |
| `rows.txt`, `click button.bump @0` (new step, row c at 0) | - | 1 | The label `{row.n}` of row c only, as every other bump; `label.n` is 2, 1, 1 |
| `rows.txt`, `click #swap` (new step, back to b, c, a) | - | 0 (2 tree ops) | Row c moves back to 1 with its n: `label.n` is 1, 2, 1 |
| `rows.txt`, mount | 8 calls, 25 tree ops, 45 nodes | 8 calls, 26 tree ops, 47 nodes | The new button (an element and its text) |

Every other step of the two scripts has the same counts as before ("before": `.tmp/aw12/ci-dvui-tpl.log`, the AW12 run; the per-step lines are in `.tmp/sw1b/base-*-steps.txt` and `.tmp/sw1b/new-*-steps.txt`). The rest of `rows.txt` runs on b, c, a as before, so its steps did not change. No script reads the index (`{i}`): an index hole is stale after a shift until IX1 is done.

### SW1b.3 The `armTokens` comment

It said "its host drops kind 10". Since SW1 the DVUI host forwards kind 10. The comment now says why the view lowering still has no arm report: `Template.lower` gives each `On` an empty `b`, and the engine reads the arm tokens (`#b`, `#`) only from `b` (`compile.zig` `armTables`), so it has no arm table and takes the static set.

### SW1b.4 Arm reports for the view lowering (part c): not built

| Item | Result |
|---|---|
| Can boink do it alone | No. The view lowering writes `On(event, mode, f)`. `Template.lower` (`packages/core/Template.roc`) makes the op with `a` = the event and its labels and `b` = `""`. The engine reads `#b<base> #<arm>` only from `b`. A token in the event text is read as a label. So arm reports need a change in core (`Template.lower`) or the engine, which this row may not touch |
| Calls it could save on the list-edit steps | None [inferred from `runSets`]: an act with only edit statements and no arm has its base set equal to its static set, so a `#b` token narrows nothing. The edit steps already call 0 holes (table SW1b.2). `rotate` has no arm and no edit, so it gets no tokens |
| Sizes | Not measured for (c): no (c) code exists. The sizes of the patch are in SW1b.7 |

So (c) is left out. A later row can add it with a core change (`On` with a `b`, or `Template.lower` moving `#` tokens to `b`) if a DVUI template has a handler with arms.

### SW1b.5 BG1: an unused `m`

| Item | What |
|---|---|
| The bug | A template whose only text hole is an `{#each}`'s outer-fields hole (`0 => ""`) got `boink_texts = \|boink_i, m, _env, _d\|`. No arm reads `m`; roc warns ("Variable m is defined here and then never used"), `roc check` gives no "No errors found", and `boink build` fails. The shape: an item's handler reads an outer field (`row.name = mark`) and no other text or attribute hole exists |
| The fix | `partTable` scans the text of the root table's arms (the lines and the result of each arm with no part) for every root table, not only with awaits. When no arm reads `m`, the parameter is `_m`. The scan with awaits now puts a newline after each line too (it joined the lines before), so it never joins two names into one |
| `env`, `d` | The root tables take them from the per-table use marks (`envParams`). A test run that used the text scan for them in every table gave the same output for all 44 golden modules: the marks agree with the text, so no change |
| `scope`, `props` | Components: the marks, and the text scan with awaits (AW6.3). No change |
| Other tables | `boink_keys`: every keys arm reads the model (an each's source is a model path, or an item of an each, which reads `boink_item_K(m, env, d)`). `boink_acts`, `boink_acts_with!`: every act starts with `var $boink_m = m`. Attribute holes are in `boink_texts`. Part tables already name each parameter from their text (AW3). So only `boink_texts` can have an unused `m`, and the fix covers every root table |
| Golden | New `tests/boink/each_outer_only`: `Rows.boink` (an each whose items have only a button whose handler reads the outer field `mark`; a button that writes `mark`), `Rows.roc`, `Rows.roc.map`, `Rows.explain.txt`, `app.roc` (web platform) with 2 expects on `TestHost`: the handler of row 2 writes `mark` into its name; a write of `mark` then the handler reads the new value; the law after each. `roc check` and `roc test` pass |
| On the base `gen.zig` | The golden fails: `Rows.roc differs` (`m` for `_m`), and the base output with the golden's `app.roc` fails `roc check` (exit 2, "0 errors and 1 warning", the unused `m`). `.tmp/sw1b/mut-bg1-revert.res` |

### SW1b.6 Mutants

| Mutant | Result |
|---|---|
| BG1 reverted (the `gen.zig` of `76e10c4`) | Killed: `each_outer_only` fails (`Rows.roc differs`), and its base output fails `roc check` on the unused `m`. Reverted (`reverted: gen.zig ok` in `.tmp/sw1b/mut-bg1-revert.res`) |
| The arm report left out of the view lowering | Not run: (c) is not built |

The swap steps are checked by the scripts themselves: `expect calls 0` fails with the old `flip` (11), and the SW1 mutant (`roc_edit` drops the report) already fails `swap.txt` at its first swap.

### SW1b.7 Gates (each capped, one at a time, under the shared lock; base `76e10c4`; `.tmp/sw1b/*.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` (`boink-test.res`) | pass: 228 PASS lines, 0 FAIL (225 on the base; the 3 new lines are `each_outer_only`: roc check, roc test, the case). Changed goldens: `target_dvui_await_item` (the template changed: `Items.boink`, `Items.roc`, `Items.roc.map`, `Items.explain.txt`) and the new `each_outer_only`. Every other golden is byte-identical (also checked before the gate: 44 golden modules made again, 0 differ) |
| `zig build boink-lsp-test` (`boink-lsp-test.res`) | pass, `lsp: 0 failed` |
| ci `dvui-tpl`, `dvui-check`, `dvui-test-sched` (`ci-dvui.res`, `ci-dvui.tsv`, logs `ci-dvui-*.log`) | pass (28 s, 74 s, 104 s): 14 scripts, `rows` 11 events, `items` 7 events, law after each |
| `zig build e2e-templates-2` (`e2e-templates-2.res`, roc through the build-and-exec shim) | `boink e2e part 2: passed 10, failed 0` |
| `scripts/perf-record.sh sizes` (`sizes.res`, no `--update`) | pass: every size equals the record (counter 73,714, jsbench 95,893, todomvc 119,581, stress 146,362, shared 100,069, outer_tpl 72,514, widgets 324,134, jsbench_tpl 84,715, todomvc_tpl 102,314, jsbench_tpl speed 103,930, parts_tpl 107,967; runtime.js 82,122 raw, 22,847 Brotli). No app in the list has the BG1 shape or a DVUI target |

### SW1b.8 Findings

| Finding | What |
|---|---|
| F1: arm reports on DVUI need core | The view lowering cannot send arm tokens: `Template.lower` gives each `On` an empty `b`, and the engine reads `#b` and `#` only from `b` (SW1b.4). A DVUI handler with arms takes the static set. This matters only for a DVUI template with a handler that has arms; no DVUI script has one now |
| F2: `boink gen` in a golden directory | `boink gen` writes a `.gitignore` (the generated files) next to the template. Made again in place, the goldens `target_dvui_await_item` and `each_outer_only` got one; both are removed and are not in the patch |

## TC1 result: a pending task held the whole model

Built 2026-11-29 on `ab7dbf2`, row TC1 of docs/BOINK_CONSOLIDATE.md (the DP5 finding). The fix is one binding in two places: the start of an await in `zig/boink/src/gen.zig` (`boink_aw`) and in core (`Template.await_box`). The engine, the hosts, glue and `build.zig` are unchanged.

### TC1.1 The cause

The start box of an await gets the call record `c` (`Template.Call`: the model box, the env, the block, the key). It hands the task a settle closure. Before the fix, that closure read `c.block`:

| Place | Before |
|---|---|
| `boink_aw` (op 17, every template app) | `\|boink_p\| boink_settle!(boink_c.block, boink_p)` |
| core `await_box` (a plain view's `View.await`, lowered at run time) | `\|part\| (pf.settle!)(c.block, part)` |

A Roc closure captures each variable that its body names, as a whole. A closure that reads `c.block` captures all of `c`, with `c.model`, the model box. The settle closure goes into the task's reply (`ctx.run!`), so the pending task held the model box. The next write then found the box shared: the handler's unbox copied the record and gave each refcounted part one more reference. The check host's deep capture check (`dbgDeep`) sees that part reachable from the waiting reply, with a refcount above its references in the model.

The task closure itself was not the cause. `boink_task_0 = |m, _env, _d| { name = m.name; |io| greet!(name, io) }` captures `name` only, and `boink_start`'s inner closure names no `boink_m`.

### TC1.2 Evidence (each capped; `.tmp/tc1/`)

| Variant | Where | Result |
|---|---|---|
| Base (`51efb1b`), repro `/greet?name=Pa`, click while pending | SSR check | Fails: `holds a part of the model at depth 1 (path +20; refcount 2, 1 in the model)`. +20 is `motd`, which the task does not read |
| `boink_aw` fix only, `/greet?name=AwaitWrite` | SSR check | `motd` is no longer held. Fails at +32 (`name`, refcount 3, 2 in the model): the task binds `name` at its start by design (D3), and that name is a heap string (finding TC1.6) |
| `boink_aw` fix only, `/greet` (the name is the literal "world") | SSR check | Passes, 11 of 11 |
| `boink_aw` fix reverted (mutant), `/greet` | SSR check | Fails at step 6, path +20 (`motd`) |
| `boink_aw` fix reverted, core unfixed | e2e-templates-2 | `search_tpl_test` fails at `LawB` (path +16, `note`), `plain_await_tpl_test` at `LawPendingWrite` (path +24, `note`) |
| `boink_aw` fix, core unfixed | e2e-templates-2 | `search_tpl_test` passes; `plain_await_tpl_test` still fails at `LawPendingWrite` (path +24): the core path has the same capture |
| Both fixed | e2e-templates-2 | Passes (TC1.4) |

### TC1.3 Why search_tpl did not catch it

Its model had no refcounted part: `query` is a small string, `retry` and `count` are numbers. The first test model also failed to catch it, with `note: "a note on the heap, not a small string"`: a string literal is static data with no refcount, so the check skips it. The test models now make `note` at run time (`"note ${flags}".repeat(8)`).

### TC1.4 What was changed

| Part | Change |
|---|---|
| `zig/boink/src/gen.zig` | `boink_aw` binds `boink_b = boink_c.block`; the settle closure and `boink_cx` read `boink_b`. Unit test: the start expects the binding, and `boink_settle!(boink_c.block` must not be in the output |
| `packages/core/Template.roc` | `await_box` binds `block = c.block` the same way (core patch) |
| Goldens | `tests/boink/await/Users.roc`, `await_comp/Child.roc`, `await_each/Hits.roc`, `await_each_fields/Picks.roc`: one line more in `boink_aw`. The `.roc.map` files are unchanged (the line is after the mapped lines) |
| `examples/search_tpl` | Model field `note`, made at run time. `search_tpl_test` gets a last step: query "slow", a write of `count` while it waits, the law |
| `examples/plain_await_tpl` | Model field `note`, made at run time. The Lookup task waits 500 ms (was 200 ms). `plain_await_tpl_test` gets a step: a write of `other` while the task of key 2 waits, the law (core path) |
| `examples/ssr/specs/ssr_await_write_check.scm` | New spec (check flavor): on `/greet`, a click while the greet task waits, the law, the settle, a second click, the law. `ssr_await_check.scm` points to it in place of the click-after-settle note |

### TC1.5 Gates and sizes

Each gate capped, one at a time, on `ab7dbf2` with both hunks (`.tmp/tc1/*.res`).

| Gate | Result |
|---|---|
| `zig build boink-test` | pass: 229 cases, unit tests 94 of 94. Only the four await goldens of TC1.4 changed. No DVUI golden changed, so `dvui-tpl` and `dvui-test-sched` were not needed |
| `zig build boink-lsp-test` | pass, `lsp: 0 failed` |
| `zig build e2e-templates-1` | `passed 16, failed 0` |
| `zig build e2e-templates-2` | `passed 11, failed 0` |
| `scripts/e2e-deploy.sh check` (with the example checks) | pass: ssr lib 204, client 207, server 220 tests; 8 check specs, with `ssr_await_write_check` 11 of 11; spa 164 and 7 tests |
| `scripts/e2e-deploy.sh --no-check release` | pass: every ssr and spa release spec |
| `scripts/ci.sh --only e2e-web-2` (core changed) | pass (388 s) |
| `scripts/perf-record.sh sizes` | pass, no size over its budget |

Sizes (release, B; the record of `ab7dbf2`):

| App | Record | TC1 | Δ | Budget |
|---|---|---|---|---|
| counter | 74,106 | 74,106 | 0 | |
| jsbench | 96,285 | 96,285 | 0 | |
| todomvc | 119,973 | 119,906 | -67 | 121,664 |
| stress | 146,754 | 146,682 | -72 | 149,632 |
| shared | 100,461 | 100,461 | 0 | |
| outer_tpl | 72,906 | 72,906 | 0 | |
| widgets | 324,526 | 324,526 | 0 | |
| jsbench_tpl (size, speed), todomvc_tpl | | | 0 | |
| parts_tpl (no budget) | 108,359 | 108,292 | -67 | - |
| runtime.js raw, Brotli | 82,122, 22,847 | equal | 0 | |

The record is not updated here (`--update` goes with the commit).

### TC1.6 Findings

| Finding | What |
|---|---|
| F1: a task that binds a refcounted name | A task binds the names it reads at its start (D3, AW9.2). When such a name is a heap string or list, the pending task holds that part of the model, and the check host reports it as a model capture (TC1.2, `name` at +32). This is the design, not a capture of the model. The check host has no way to tell the two apart. A fix needs a host or design decision (row TC2): for example, the check skips the parts that the task's own bindings hold, or the promise text names this case. `ssr_await_write_check` uses `/greet` with no name, so its name is a literal |
| F2: the `{#if path == "/greet"}` limit | Kept. With TC1 a write while the task waits keeps the law, but a page with a name parameter still trips F1. The limit also keeps the other pages free of a 500 ms GET. Drop it when TC2 is done |

## AW13 result: item holes read their bound paths alone

Built 2026-11-29 on `ab7dbf2` and rebased on master `5a4dd15` (after TC1 and SP4b), row AW13 of docs/BOINK_CONSOLIDATE.md (AW12 finding F2; design `.tmp/design/aw13.md`, with its manager decisions). Part A is the DVUI step (the view lowering). Part B is the same rule on the op list (html, macOS): see AW13.8. The compiler change is in `zig/boink/src/gen.zig` only. Core, the engine (`hostlib/engine`), the hosts, glue and `build.zig` are unchanged.

### AW13.1 The rule (part A)

`readSet` gives a hole its read set. Before AW13 it was `boundBits(bs) | enclosingBits(bs)`: the bound paths of the hole, and the lists of the eaches around it. In the view lowering (`viewLowering()`) a hole now reads `boundBits(bs)` alone.

| Hole in an item (DVUI) | Before | AW13 |
|---|---|---|
| A field (`{row.n}`) | `/rows /rows.n` | `/rows.n` |
| The await key of an item task (`row.q`) | read set `rows rows.q`, scope `/rows.q` (AW9.3) | read set and scope `rows.q` |
| The whole item (`{Str.inspect(row)}`) | `/rows` | `/rows` (no change: `boundBits` gives the list) |
| The index (`{i}`) | `/rows#` (IX1) | the same |
| An outer index in an inner item (`{i + 1}`) | `/rows# /rows.tags` | `/rows#` |
| An inner field (`{t.x}`) | `/rows /rows.tags /rows.tags.x` | `/rows.tags.x` |
| A hole that reads nothing of the item (a constant, `{lang}`) | its own bits | the same |
| A component's hole | all (AW6.3) | the same |

These keep `enclosingBits` (manager decision Q3): the keys of an each, `select=`, `each_with`, `{:else}`, `{@render}`, component props. The keys need it: the stored mark (W5) tests `keys.deps == placeBits(src)`, and without the lists around it an inner each over `row.tags` would get the mark (mutant M5).

### AW13.2 Why it is correct

An item hole reads its item through the env index. The index changes only when the structure of the list changes, and the keyed reconcile keeps a block by its key, so after a move the item behind the new index is the same item. Its fields change only by a write whose path overlaps them. Path by path (design section 2):

| Write | Does it call `{row.n}` (`/rows.n`) | Why |
|---|---|---|
| `rows` (a plain write: `rotate`, `flip`) | yes | `rows` is a prefix of `rows.n` (`overlaps`) |
| `rows[]` (a whole item, L3 labels) | yes | `rows[]` overlaps `rows.n` |
| `rows[].n` | yes | the same path |
| `rows[].q` (another field) | no | `n` did not change (the write set's promise) |
| An edit report, a drop self, a `.shape` write | no (no change) | the engine does not refresh the moved items; the index pass (IX1) refreshes the index holes |
| `select=`, `each_with`, the index pass | no change | they use the keys set, the pair scope, or `rows#` |

The engine check (`verify`) calls every hole again after each refresh, and `expect law` checks the render. Both pass on every step of every DVUI script.

### AW13.3 Hole calls (`dvui-tpl`, the headless host; `expect calls` is exact)

Every other step of the 15 scripts has the same count as on `ab7dbf2` (`.tmp/aw13b/a-steps.diff` against the probe's base run, `.tmp/aw13/base-steps.txt`).

| Script, step | Before | AW13 | Why |
|---|---|---|---|
| `todos.txt`, the 3 toggles (write `todos[].done`) | 5 | 4 | the item's `{todo.title}` (`/todos.title`) is not called |
| `labels.txt`, the toggle | 2 | 1 | the same: only the checkbox hole (`/todos.done`) |
| `rows.txt`, `edit` of row c (writes `rows[].q`) | 2 | 1 | `{row.n}` is not called; the key hole (`/rows.q`) is |
| `items.txt`, `edit` of row c | 2 (no `expect calls` line before) | 1 | the same; the line is new |
| `index.txt`, `flip` (a plain write of `rows`) | 22 | 18 | the inner `{i + 1}` of the 4 rows reads `rows#` only: the index pass calls it for the 2 rows that moved (1 + 12 + 5) |
| `rows.txt`, `bump` of the settled rows a and c (3 steps) | 1 | 2 | new: the part's whole row `{Str.inspect(row)}` (`/rows`) |
| `rows.txt`, `rotate` | 12 | 14 | new: the same hole in the parts of rows a and c |

The todos script is 70 hole calls in 19 events (73 before; `Dvui.roc` 76).

### AW13.4 Tests

| Test | What |
|---|---|
| Unit test "item holes read their paths (AW13)" | DVUI: `{row.n}` in `/rows.n`, the whole item in the keys scope `/rows` (no scope of its own), `{i}` in `/rows#`, the inner `{t.x}` in `/rows.tags.x`, the inner keys `/rows /rows.tags`; the explain rows. html: the op list keeps the lists (`reads rows rows.n`, `reads rows rows.tags rows.tags.x`) |
| Unit tests AW9 ("await item"), AW12, DL | Their DVUI item holes: `/rows.n` (was `/rows /rows.n`), `/todos.done`; the DVUI await key `reads lang rows.q` |
| `examples/dvui_tpl/rows` (Q4) | New `<label class="all">{Str.inspect(row)}</label>` in the `{:then}` part. It is in the part, not in the item: in the item a hole with no bits is under the keys scope `/rows` anyway, so the output with mutant M3 is the same there. The bumps check `label.all` (`expect texts`) and the law |
| Scripts | The counts of AW13.3, with comments; law after each event |
| Goldens | `target_dvui_labels` (`Labels.roc`, `Labels.explain.txt`), `target_dvui_await_item` (`Items.roc`, `Items.explain.txt`), `target_dvui_window` (`Rows.roc`, `Rows.explain.txt`), `target_dvui_anim` (`Tweens.roc`, `Tweens.roc.map`, `Tweens.explain.txt`). Every other golden is byte-identical (45 modules made again, 9 files differ, all in these 4) |

### AW13.5 Mutants (each applied to `gen.zig`, run, then reverted; `.tmp/aw13b/mut/<m>.res`, `.tmp/aw13b/mut/<m>.diff`)

Each run: `zig build boink`, the goldens made again in a copy (`gencmp`, 45 modules), then the named gate. Each `.res` ends with `reverted: gen.zig ok`.

| Mutant | Result |
|---|---|
| M1: no gate (`readSet` keeps `enclosingBits` in the view lowering, the base rule) | Killed: `dvui-tpl`, `todos.txt` line 38 (a toggle calls 5, not 4). The 9 DVUI golden files go back to the base |
| M2: the rule on every target (no `viewLowering()` gate) | Killed: `boink-test`, 4 unit tests fail (AW9 "await item", AW12, AW13, IX1: html explain rows such as `reads rows rows.n`). 34 web and macOS golden files differ in 19 cases. This is part B |
| M3: a whole item gives no bit (`boundBits`, `.item` with no path) | Killed: `dvui-tpl`, `rows.txt` line 56 (the bump of row a): the law fails, the part's `label.all` stays `{ id: 1, n: 0, q: "a" }`. No golden changes: no golden has a whole-item hole outside the keys scope |
| M4: an item path gives no bit (`.item` with a path) | Killed: `dvui-tpl`, `todos.txt` line 38 (5, not 4: the item holes have no set and are under the keys scope `/todos`). 45 golden files differ |
| M5: the keys of an each drop `enclosingBits` too | Killed: `dvui-tpl`, `index.txt` line 27 (a bump calls 1, not 2: the inner keys no longer read `rows`). 1 golden file differs (`features/Features.roc`: the inner keys mask 260 to 256). No stored mark changes in the goldens (finding F2) |

### AW13.6 Gates (each capped, one at a time, under the shared lock; `.tmp/aw13b/a-*.res` on `ab7dbf2`, `.tmp/aw13b/ar2-*.res` on `5a4dd15`)

| Gate | Result |
|---|---|
| goldens made again in a copy (`ar2-build-gencmp.res`) | 45 modules, 0 diffs against the committed goldens |
| `zig build boink-test` (`a-boink-test.res`, `ar2-boink-test.res`) | pass: 229 PASS lines, 0 FAIL (229 on the base). The zig unit tests pass with the new test. Changed goldens: the 4 of AW13.4 |
| `zig build boink-lsp-test` (`a-boink-lsp-test.res`, `ar2-boink-lsp-test.res`) | pass, `lsp: 0 failed` (worker and in-process) |
| ci `dvui-tpl`, `dvui-check`, `dvui-test-sched` on `ab7dbf2` (`a-ci-dvui.res`, `a-ci-dvui.tsv`, logs `a-ci-logs/`) | pass (81 s, 79 s, 114 s): 15 scripts, law after each event |
| ci `dvui-check`, `spec-dvui`, `dvui-test-sched`, `dvui-test-walk`, `dvui-tpl` on `5a4dd15` (`ar2-ci-dvui.res`, `ar2-ci-dvui.tsv`, logs `ar2-ci-logs/`) | pass (77 s, 88 s, 109 s, 95 s, 77 s). The step names are from `scripts/ci.sh --list` after SP4b (`ar2-ci-list.res`). The hole calls of the 15 scripts are the same as on `ab7dbf2` (`ar2-steps.txt`) |
| `zig build e2e-templates-2` (`a-e2e-templates-2.res`, `ar2-e2e-templates-2.res`, roc through the build-and-exec shim) | `boink e2e part 2: passed 11, failed 0` (html: the op list is byte-identical) |
| `scripts/perf-record.sh sizes` (`a-sizes.res`, `ar2-sizes.res`, no `--update`) | pass: every size equals the record (AW13.7) |

### AW13.7 Sizes (`scripts/perf-record.sh sizes`, release, `--opt=size`)

On `5a4dd15` every row equals the record: counter 74,106, jsbench 96,285, todomvc 119,906, stress 146,682, shared 100,461, outer_tpl 72,906, widgets 324,526, jsbench_tpl 85,107, todomvc_tpl 102,706, jsbench_tpl speed 104,419, parts_tpl 108,292 (recorded only); runtime.js 82,122 raw, 22,847 Brotli. No web golden and no web example changes in part A.

### AW13.8 Part B: the op list (html, macOS)

Part B is a separate patch on top of part A (design option H1). It lands only when the desktop session agrees (manager decision Q1: the macOS goldens, the web sizes, the headroom). `readSet` drops the `viewLowering()` gate: every hole outside a component reads `boundBits` alone, also in the op list, whose `b` masks feed `hostlib/engine` on the web, the check host and macOS. The engine and compile.zig are unchanged (design option H2, an engine write mask, is dropped: Q2). A read mask of 0 (a constant attribute in an item, macOS `spacing`) means the hole reads nothing: it runs at the mount only (`setOf`, compile.zig).

Hole calls (check host, the engine check after each write):

| Test, step | Before B | B | Why |
|---|---|---|---|
| `rows_tpl_test` `BumpCalls` (writes `rows[].n`) | 7 | 1 | only the label `bump {row.n}`; not the 5 `id` holes (`rows.id`) nor the key hole (`rows.q`) |
| `rows_tpl_test` `TickCalls` (writes `rows[].t`) | 8 | 1 | only the part's `{row.t}` |
| TodoMVC template, `TODOMVC_EDIT_CALLS` (typing writes `todos[].draft`) | 10 | 6 | not the row's class, checkbox, title and `{#if}` holes |
| TodoMVC template, `TODOMVC_KEY_CALLS` Escape (writes `todos.editing`, `todos.draft`) | 9 | 7 | not the row's checkbox and title holes |

Every other count in `e2e-templates-1`, `e2e-templates-2` and `e2e-web-2` is the same.

Goldens made again (`.tmp/aw13b/b-gencmp.txt`; 34 files in 19 cases, the same set as mutant M2): `anim_flip`, `anim_user`, `arms`, `await`, `body_forms`, `handler_param`, `items`, `window_table`, `writers`, `todomvc` (each `.roc` and `.explain.txt`), `window`, `window_keep` (`Plain.roc`, `Rows.roc`, `Rows.explain.txt`), `m2` (`Shop.roc`, `Shop.explain.json`), `edits`, `features`, `m3`, `m4`, `regress` (`.roc`), `target_macos` (`Gallery.roc`). Only `b` masks and `reads` rows change (`todos todos.done` to `todos.done`). No `.roc.map` changes. `target_macos_window` (the macOS engine replay) is byte-identical.

Tests changed: the unit tests AW9, AW12, AW13 and IX1 expect the html read sets without the lists (`reads rows.n`, `reads lang rows.q`, `reads rows#`, `reads rows.tags#`); `tests/lsp/client.py` hover "an item's type and its hole's reads" (`reads rows.label`); `tests/e2e/rows_tpl_test.roc`; `scripts/boink-e2e.sh` (the TodoMVC counts); comments in `gen.zig` (`readSet`, `enclosingBits`, the await key) and `examples/todomvc/tests/edit_test.roc`.

Gates (each capped, one at a time, under the shared lock; base part A on `ab7dbf2`, `.tmp/aw13b/b-*.res`; base part A on `5a4dd15`, `.tmp/aw13b/br2-*.res`):

| Gate | Result |
|---|---|
| goldens made again in a copy (`br2-build-gencmp.res`) | 45 modules, 0 diffs against the committed goldens |
| `zig build boink-test` (`b-boink-test.res`, `br2-boink-test.res`) | pass: 229 PASS lines, 0 FAIL |
| `zig build boink-lsp-test` (`b-boink-lsp-test.res`, `br2-boink-lsp-test.res`) | pass, `lsp: 0 failed` (worker and in-process). The first run on `ab7dbf2` (`b-boink-lsp-test.try1.res`) failed only on the hover expectation, then fixed |
| `zig build e2e-templates-1` (`b-e2e-templates-1.res`, `br2-e2e-templates-1.res`) | `boink e2e part 1: passed 16, failed 0`. The first run on `ab7dbf2` (`b-e2e-templates-1.try1.res`) failed `edit_test` (`EditCalls("6", "10")`) and `key_calls_test` (Escape 7, not 9), then the counts were updated |
| `zig build e2e-templates-2` (`b-e2e-templates-2.res`, `br2-e2e-templates-2.res`) | `boink e2e part 2: passed 11, failed 0` |
| ci `e2e-web-2` (`b-ci-e2e-web-2.res`, `br2-ci-e2e-web-2.res`, `.log`) | pass, 35 of 35 browser tests (419 s on `ab7dbf2`, 384 s on `5a4dd15`) |
| ci `macos-engine` (`b-ci-macos-engine.res`, `br2-ci-macos-engine.res`, `.log`) | pass. On `5a4dd15` the step took 0 s: the zig cache already held the result for the same tree |
| `scripts/perf-record.sh sizes` (`b-sizes.res`, no `--update`, on `ab7dbf2`) | pass: no row over its budget. outer_tpl 72,905 (-1 B; budget 73,024), todomvc_tpl 102,705 (-1 B; budget 103,168); every other row equals the record |
| `scripts/perf-record.sh sizes --update` on `5a4dd15` (`br2-sizes-update.res`, the diff `sizes-diff.res`) | pass. Only 2 rows move: outer_tpl 72,906 to 72,905 (budget 73,024), todomvc_tpl 102,706 to 102,705 (budget 103,168). `perf/sizes.tsv` is in part B |

With part B, finding F3 holds everywhere: `AwaitInfo.scope_deps` equals the await key's read set on every target.

### AW13.9 Findings

| Finding | What |
|---|---|
| F1: the AW9 and DL unit tests | The design's prototype (P1) did not run `boink-test`. Two more unit tests check a DVUI item hole: "await item (AW6.2, AW9.2, AW9.3)" (`/rows /rows.n`, the key `reads lang rows rows.q`) and "view lowering (DL)" (`/todos /todos.done`). Both now expect the bound paths alone |
| F2: M5 and the stored mark | The design keeps `enclosingBits` in the keys for the stored mark (W5). M5 changes no stored mark in the 45 golden modules; it is killed by a count (`index.txt`: the inner keys hole is no longer called on a bump). So the keys of an inner each may also read only their own paths. That is not in AW13 (Q3) |
| F3: `scope_deps` | In the view lowering the await key's read set is now its item paths, as `AwaitInfo.scope_deps` (AW9.3). The two are equal there, so `scope_deps` is needed only in an html part view until part B. With part B it is equal to the key's set everywhere and can go (a later cleanup; it removes the `scope  {#await} key` explain rows) |
| F4: `boink gen` in a golden directory | The goldens were made again in a copy (`.tmp/aw13b/gencmp-a1`), so no `.gitignore` was written into a golden directory |

## BG2 and KM1 result: unused `scope` and `props` in a component, and a test of the keys mask

Base: `af6080c` (first built on `8d34b68`; rebased with no conflict, every golden made again: 48 modules, no diff). Rows BG2 and KM1 of docs/BOINK_CONSOLIDATE.md, both done (2026-11-29). Row SD1 (drop `AwaitInfo.scope_deps`, AW13 F3) is not done: it waits for AW14 D2. Evidence is in `.tmp/bg2/`.

### BG2.1 The bug

The AW14 D2 probe (desktop session) found it. A component that passes a prop on to an inner component gets a prop function that does not read `scope`. `roc build` exits 2 on the warning. It happens on master too.

Reproduction: `tests/boink/comp_pass_prop`. `Parent` uses `Middle` with `label={title}`. `Middle` is a component with no hole of its own. It uses `Inner` three times. On the base `gen.zig`, `roc check app.roc` gives 0 errors and 6 warnings (exit 2), all in `Middle.roc`:

| Function | Base head | Unused |
|---|---|---|
| `boink_prop_0_label` (`label={label}`, a prop passed on) | `\|scope, props\|` | `scope` |
| `boink_prop_1_label` (`label={name}`, a state field) | `\|scope, props\|` | `props` |
| `boink_prop_2_label` (`label="const"`) | `\|scope, props\|` | `scope`, `props` |
| `boink_op` (no hole, keys, branch, await or handler arm) | `\|scope, props, boink_o, ...\|` | `scope`, `props` |

### BG2.2 The fix (`zig/boink/src/gen.zig`)

| Place | Change |
|---|---|
| `lowerComponent`, the prop functions | The value is made first. Then the head names `scope` and `props` by a text scan of the value (`usesWord`), as BG1 does for `m`. A constant prop (`label="x"`, a bare attribute) reads neither: `\|_scope, _props\|` |
| `boink_op` | In a component, every arm of the op function but the default arm reads `scope, props`. With no such arm, the head is `\|_scope, _props, ...\|` |

The other functions of a component read both in every golden and in the new case (`boink_view`, `boink_comp`, `boink_list`, `boink_template`, the state function `boink_scope_N`, which reads `scope.step`). Not checked: a component with no hole and no inner component (static markup only), whose `boink_view` may read neither.

### BG2.3 Golden and mutant

| Check | Result |
|---|---|
| New golden `tests/boink/comp_pass_prop` (`Parent`, `Middle`, `Inner`) | roc check: no errors. roc test: 2 TestHost expects (each inner use shows its prop; a write of the parent's field reaches the inner use through the prop passed on; the law) |
| `Inner.roc`, `Parent.roc` on the base | Byte-identical. Only `Middle.roc` differs (4 lines, the heads above) |
| Mutant: the fix reverted (the base `gen.zig`) | Killed: `Middle.roc differs`, and the base output fails `roc check` (6 warnings, exit 2). `.tmp/bg2/mut-bg2-revert.res` |
| Other goldens | Byte-identical: no other golden has a component prop that reads one of `scope`, `props` alone, or a component op function with no arm |

### KM1.1 The case

AW13 F2: mutant M5 (the keys of an each drop `enclosingBits`) changed no stored mark in the goldens. The case the design worried about is an inner each over a root field inside an outer each:

```
{#each rows as row (row.id)}<li>{#each tags as t (t)}<b>{t}</b>{/each}</li>{/each}
```

The inner keys read `rows tags` (`enclosingBits` adds `rows`). Without `rows`, the keys' read set equals the place of the inner each (`tags`), and the second test of the stored mark (`g.keys.items[keys].deps == placeBits(info.src)`) holds.

### KM1.2 Why M5 alone cannot change a stored mark

`isStoredEach` takes an each at depth 0 only. At depth 0 the each stack is empty, so `enclosingBits` is 0 and M5 changes nothing there. At depth 1 or more `isStoredEach` is false, whatever the keys read. So the two tests are two guards for the same rule. The mutants show it:

| Mutant | Inner keys (html `b`, explain, DVUI scope) | Stored marks (html) | Unit test "keys mask (KM1)" |
|---|---|---|---|
| None (the fix) | `3`, `reads rows tags`, `/rows /tags` | 2 (the outer each, the root each over `tags`) | Passes |
| M5: the keys drop `enclosingBits` | `2`, `reads tags`, `/tags` | 2 | Fails (the mask). Also fail: AW13 "item holes read their paths", IX1 "index read" |
| M5D: M5, and no depth gate in `isStoredEach` | `2`, `reads tags`, `/tags` | 3 (the inner each too; DVUI `boink_scope("=", Each(boink_k(1)`) | Fails (the mask). The same 3 unit tests fail |
| D: no depth gate alone | `3`, `reads rows tags`, `/rows /tags` | 2 (the keys test keeps the inner each out) | Passes (its outputs are the ones the test pins) |

Evidence: `.tmp/bg2/mut-km1.res`. Each mutant was applied to `gen.zig`, built into its own prefix, probed, then reverted (`reverted: gen.zig ok`).

### KM1.3 The test

Unit test "keys mask (KM1)" in `gen.zig`. It pins, on html, the inner keys mask (`b: "3"` after the `li` op), the stored mark with the outer keys (`b: "1"`) and with the root keys (`b: "2"`), and the count of stored marks (2). It pins the explain rows `reads rows tags` and `reads tags`. On DVUI it pins `boink_scope("/rows", boink_scope("=", Each(boink_k(0), ... boink_scope("/rows /tags", Each(boink_k(1), ...`. If a later change makes the keys of an inner each read their own paths alone (AW13 F2), this test must change, and the depth gate of `isStoredEach` is then the only guard of the stored mark.

### BG2.4 Gates (each capped, one at a time, under the shared lock; on `af6080c` + change, `.tmp/bg2/r2/<gate>.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` | 232 PASS, 0 FAIL (the unit tests with "keys mask (KM1)"; the new golden `comp_pass_prop`; every other golden byte-identical) |
| `zig build boink-lsp-test` | lsp: 0 failed |
| `zig build e2e-templates-2` (`-De2e-web-port=8968`: port 8788 was in use by another job) | 11 passed, 0 failed |
| `scripts/ci.sh --only dvui-tpl,dvui-check` | dvui-check pass, dvui-tpl pass |
| `scripts/perf-record.sh sizes` (no `--update`) | Every size equals the record |

The same gates passed on `8d34b68` + change (`.tmp/bg2/<gate>.res`). The KM1 mutants ran on `8d34b68`. On `af6080c` the base `gen.zig` still fails the new golden (`Middle.roc` differs; `roc check` 6 warnings, exit 2; `.tmp/bg2/r2/goldens.res`).

## TC2 result: an await's task holds what it binds; its start is checked

Built 2026-11-29 on `5052d22`, row TC2 of docs/BOINK_CONSOLIDATE.md (finding TC1.6 F1). The change is in the check host only (`platforms/web/host/host.zig`, all under `DEBUG`), so the release wasm does not change. boink, core, the engine and the other hosts are unchanged.

### TC2.1 The decision

A task binds the names it reads at its start (D3, AW9.2). A name that is a heap string or list is a part of the model, so the waiting task holds it: its snapshot. The deep capture check (`dbgDeep`) saw that part reachable from a waiting reply with a refcount above its references in the model, and told it as a capture, the same line as TC1's real capture.

| Option | Verdict |
|---|---|
| (b) the task copies what it binds | Rejected. A copy per bound heap value at every start (a long list: O(n) per start), though most starts see no write of what they bound. Without a copy, Roc copies only when a write changes the bound value in place while the task waits, and that copy is what the snapshot means. A seamless slice does not help: it shares the allocation and its refcount. Roc has no way to say "copy" short of rebuilding the value |
| (a1) the check skips the parts a task's own bindings hold | Not possible as asked: the host cannot tell the task closure's captures from the settle closure's inside one erased reply, and to the host a part held by a binding and a part held through a captured record are the same words |
| (a2) the check knows the model box | Chosen, as below |

The rule: a waiting reply of an `{#await}` (the task its start made, the task's children and their writes) may hold parts of the model: they are what the task bound. It must not hold the model box. The start of an await gets the box in its call record (`c.model`) and gives it back, so after the start the box has the refcount it had before; one more reference means a closure that the start made holds the box. That is exactly TC1's capture (the settle closure read `c.block` and captured all of `c`). The check host:

| Part | What |
|---|---|
| `REPLY_AWAIT` | By reply id: the reply was made while an await's start ran (`startAwait`), or by a task that is an await's (a child, a defer, its result). Set in `dbgReply` |
| `dbgStartBegin`, `dbgStartEnd` | Around the start's call in `startAwait`: the refcount of the model box before and after. More after: the line `model capture: a reply (task) of the "init" handler holds the model box (refcount 2, 1 before the start of its await), so the next write copies the model. ...`, told at the start, before any write and whatever runs then (an `Io` task that read the model turns the deep check off, not this one) |
| `dbgDeep` | Walks only the replies that are not an await's |
| `tellCapture` (top check) | A part that only an await's reply holds is not told |

Why it has no false negative for a template: a boink task binds only the names it reads (`boink_task_K = \|m, env, d\| { name = m.name; \|io\| ... }`), so a part held beyond that can come only from the start's machinery (the settle, `boink_start`), and that machinery can reach the model only through the call record's box. A handler's reply or task is checked as before, at any depth (`examples/promises/app.roc`: `item`, `nested`, `string`, `task`).

Known gap: an await task of a plain view written as `\|m\| \|io\| greet!(m.name, io)` captures the whole record `m` inline, not the box. To the host that is a task that binds every field, so it is not told (before TC2 it was, together with every legitimate binding). A plain view should bind the names its task reads first, as boink does (BOINK_SIGNALS 6.7).

### TC2.2 What was changed

| Part | Change |
|---|---|
| `platforms/web/host/host.zig` | `REPLY_AWAIT`, `IN_START`, `START_REPLY`; `dbgStartBegin`/`dbgStartEnd` in `startAwait`; `dbgDeep` and `tellCapture` pass over an await's replies; the comment on the capture check |
| `examples/ssr/lib/Page.boink` | The `{#if path == "/greet"}` limit is gone (TC1.6 F2): every page has the greet `{#await}`. The `expect` for `/` asserts the pending part |
| `examples/ssr/specs/ssr_await_write_check.scm` | The page is `/greet?name=AwaitWriteLong`: a name from the query, too long to be a small string, which the task binds; the name is this spec's own, so the server's count stays 1 though every page now greets |
| `examples/search_tpl`, `tests/e2e/search_tpl_test.roc` | A query that starts with "slow" takes 2 s; a last step fills a long query (a refcounted string), writes `count` while its task waits, and checks the law (`LawWriteBound`) |
| docs | BOINK_SIGNALS 4.7 and 6.7 (the await start row, the reason, the known gap, the line) |

### TC2.3 Mutants (each capped and reverted; `.tmp/tc2/mut*.res`)

| Mutant | Killed by |
|---|---|
| m3: no exemption (an await's replies in the deep walk and the top check again) | `ssr_await_write_check` and `ssr_hydrated_check` (a name from the query; `/items/3?name=Ada` now has the greet await too), `search_tpl_test` at `LawWriteBound` (`holds a part of the model at depth 1 (path +28; refcount 2, 1 in the model)`) |
| m1: TC1's gen.zig capture (`boink_settle!(boink_c.block, ...)`) | The start check, at the mount: `ssr_await_check`, `ssr_await_write_check`, `ssr_hydrated_check`; `search_tpl`, `rows_tpl`, `comps_tpl`, `index_tpl` at `LawMount` (`holds the model box (refcount 2, 1 before the start of its await)`). Before TC2 it was seen only after a write |
| m2: TC1's core capture (`(pf.settle!)(c.block, part)` in `await_box`) | `plain_await_tpl`, `rows_tpl`, `comps_tpl` at `LawMount` |

### TC2.4 Gates and sizes

Each capped, one at a time, on `5052d22` with the change (`.tmp/tc2/b-*.res`, logs `b-*.ci.log`; the same set passed on `5a4dd15` before the rebase, `.tmp/tc2/*.res`).

| Gate | Result |
|---|---|
| `ci.sh --only e2e-deploy` | pass: ssr lib 204, client 207, server 220 tests; check 8 specs (`ssr_await_write_check` 11 of 11), release 7; spa 164 and 7 tests, 4 specs |
| `e2e-templates-1` | passed 16, failed 0 |
| `e2e-templates-2` | passed 11, failed 0 |
| `l3-sets` | passed 24, failed 0 |
| `e2e-web-1` | 34 of 34 (with `promises_test`: the handler capture lines are unchanged) |
| `e2e-web-2` | 35 of 35 |
| `test` | pass |
| `sizes` | pass: every size equals the record (the change is `DEBUG` only) |

boink, core and the engine are unchanged, so boink-test, blitz-test-1 and dvui-test-sched were not run.

Row DP5b (drop the `/greet` limit, keep a spec that writes while the task waits) is covered by TC2.2 except its note on `ssr_await_check`, whose clicks still come after the settle; the write while the task waits is `ssr_await_write_check`.

## ED1b result: one edit list per handler

Base: `6d91fc8`. Row ED1b of docs/BOINK_CONSOLIDATE.md, done (2026-11-29). Design: `.tmp/design/ed1b.md`, option B. Option A (each report names its list) is held as row ED1c. Evidence is in `.tmp/ed1b/`.

### ED1b.1 The change (`zig/boink/src/gen.zig`)

| Place | Change |
|---|---|
| `editLists` | After the loop that fills the list set, the set is cut to one list: `if (out.items.len > 1) out.shrinkRetainingCapacity(1);`. The kept list is the first in source order of the edit statements |
| Effect on a handler that edits two lists | The kept list keeps its `=` label and its reports, and applies them O(1). The edits of another list are plain writes: `append`, `prepend`, `concat`, `drop_at` and `[]` are written as any write; `swap`, `insert`, `update` and `set` keep their bounds check, with no report. That list reconciles in full by its keys, as before ED1b |
| Engine, compile.zig | No change. The compile guard (`Handler.edits` 0 for two or more `=` lists) stays for a hand-written `Ctx.edit!` and for joined `Html.on_edit` acts |

### ED1b.2 Output that changes

| Module | Change |
|---|---|
| `examples/dvui_tpl/swap` (`Swap.roc`, act `both`) | The event label `click =/rows /next =/items` becomes `click /rows /next =/items`; the line `Ctx.edit!(boink_ctx, "append", "1")` goes; the explain comment `edits items rows` becomes `edits items`. Every other act is byte-identical |
| Every other example (31 `.boink` files made again with the base and the capped boink) | Byte-identical |
| Every golden (48 modules made again in a copy) | Byte-identical |

### ED1b.3 Tests and mutant

| Check | Result |
|---|---|
| Unit test "one edit list per handler (ED1b)" | A handler that edits `items` and `rows`, in both orders: the event has exactly one `=` (the first list), the act has one edit report (besides `arm`), and no report for the second list. A one-list handler keeps its report |
| `examples/dvui_tpl/swap/swap.txt` `both` | `expect calls` 13 to 9: `items` applies its swap with no keys call; `rows` reconciles in full (the keys hole, the new label and the 7 kept labels) |
| Mutant M1: the cap line removed | Killed by the unit test and by `swap.txt` (`.tmp/ed1b/mut.res`) |

### ED1b.4 Gates (each capped, one at a time, under the shared lock; on `6d91fc8` + change, `.tmp/ed1b/<gate>.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` | The unit tests (97, with "one edit list per handler (ED1b)"), then 232 PASS, 0 FAIL; every golden byte-identical |
| `zig build boink-lsp-test` | lsp: 0 failed |
| `zig build e2e-templates-2` (port 8788) | 11 passed, 0 failed |
| `scripts/ci.sh --only dvui-tpl,dvui-check` | dvui-check pass, dvui-tpl pass (`swap.txt` `both` 9 calls) |
| `scripts/perf-record.sh sizes` (no `--update`) | Every size equals the record |

Not done: the `boink explain` note for the dropped list (design 3.1). The handler row prints `edits items` only.

## SC1a result: a text hole has its own scope when the holes of its element read different sets

Base: `7280a3b` (first built on `6d91fc8`; rebased with no code conflict). Row SC1 of docs/BOINK_CONSOLIDATE.md, done as SC1a (2026-11-29). Design: `.tmp/design/sc1.md` 4.1 (design D1). Row SC1b (a read set per attribute hole) is open for the desktop session. Evidence is in `.tmp/sc1a/`.

### SC1a.1 The change (`zig/boink/src/gen.zig`)

| Place | Change |
|---|---|
| New `ownTexts(el)` | True in a part tree (AW5, as before). Where the view has labels (`viewLabels`), true when the holes of `el` (attribute holes and direct text holes) do not all read one set. Else false |
| `viewScope`, `.el` arm | The direct text holes go into the element's union only when `ownTexts` is false (before: when not in a part tree) |
| `emitKid` | A parameter `own`: a text hole with `own` goes through `emitTree`, so `scopeFor` gives it its own scope |
| `emitBare` and `flatBare`, `.el` arms | Compute `ownTexts` once per element and use it for each text child |

When all the holes of an element read one set, the output does not change (`<label>{x}</label>` keeps `boink_scope("/x", View.node("label", ...))`). The op list (html, macOS) is unchanged: each hole has its own `b` mask already. No engine, core or host file changes.

### SC1a.2 Output and calls

| Item | Before | After |
|---|---|---|
| `target_dvui_window` `Rows.roc` | `boink_scope("/rows.name /rows.n", View.node("button", ..., [TextOf(boink_t(0)), View.text(": "), TextOf(boink_t(1))]))` | `View.node("button", ..., [boink_scope("/rows.name", TextOf(boink_t(0))), View.text(": "), boink_scope("/rows.n", TextOf(boink_t(1)))])` |
| `target_dvui_window` `Rows.explain.txt` | `scope  <button>  reads rows.name rows.n (text and text share it)` | Row removed. Each text hole keeps its `hole` row |
| `examples/dvui_tpl/window/window.txt`, item click (writes `rows[].n`) | `expect calls 3` | `expect calls 2` (`{row.n}` and the title hole) |

Every other golden is byte-identical (48 modules made again in a copy). The other DVUI scripts have equal counts: their shared elements have attribute holes (`todos.txt`, `labels.txt`), which SC1b covers.

### SC1a.3 Tests and mutants

| Test | What it pins |
|---|---|
| New unit test "own text scopes (SC1)" | DVUI: `<button>{row.name}: {row.n}</button>` in an each gives `boink_scope("/rows.name", ...)` and `boink_scope("/rows.n", ...)`, no `boink_scope("/rows.name /rows.n"`, no explain "share it" row; `<label>{x}</label>` keeps its element scope; html: no `boink_scope` |
| Unit test "index read (IX1)", changed | Its inner `<label>{i} {t}</label>` reads `/rows#` and `/rows.tags`. Before, the element had one scope `/rows# /rows.tags`. Now each text hole has its own scope. The design did not list this test |
| `window.txt` | The item click is 2 calls; the render law after the script |

Mutants (`.tmp/sc1a/mutants.res`; run on `6d91fc8` + change; gen.zig restored after each):

| Mutant | Unit tests that fail | Goldens that differ |
|---|---|---|
| M1: `ownTexts` false where the view has labels (the base) | SC1, IX1 | `target_dvui_window` (2 files) |
| M2: `ownTexts` true always (D1 always) | SC1, view lowering DL (2 tests), await item (AW6.2, AW9.2, AW9.3), AW12, AW13 | 6 DVUI modules (`target_dvui`, `target_dvui_labels`, `target_dvui_await`, `target_dvui_await_item`, `target_dvui_await_each`, `target_dvui_await_comp`) |
| M3: own scopes written, but `viewScope` still adds the text holes to the union | SC1, IX1, AW5, AW6.1a, AW6.4, AW12 | 11 files (part views on html and DVUI too) |
| M4: the text holes out of the union, but written bare | SC1, IX1 | `target_dvui_window` `Rows.roc` |
| M5: the sets test compares only attribute holes | SC1, IX1 | `target_dvui_window` (2 files) |

### SC1a.4 Gates

Gates on `7280a3b` + change (`.tmp/sc1a/*.res`):

| Gate | Result |
|---|---|
| Goldens made again in a copy (`gold.sh`) | 48 modules, 0 diffs against the changed tree; only `target_dvui_window` differs from the base |
| `boink emit` of every `examples/` `.boink`, base against change (`basecmp.res`) | 57 templates, 1 diff (`examples/dvui_tpl/window/Rows.boink`); every web and macOS output byte-identical |
| `zig build boink-test` | 232 PASS, 0 FAIL (98 unit tests) |
| `zig build boink-lsp-test` | 0 failed |
| `scripts/ci.sh --only dvui-tpl,dvui-check,spec-dvui,dvui-test-sched,dvui-test-walk` | All pass. `window.txt` item click 2 calls, law after each event. The sched specs (SP4e) and their seed-0 trace goldens pass with no trace diff |
| `zig build e2e-templates-2` (port 8788) | 11 passed, 0 failed (second run). The first run failed `index_tpl_test` at `PrependCalls` (`1\|1`, want `15\|1`), with web output byte-identical to the base: a flaky step, not this change |
| `scripts/perf-record.sh sizes` (no `--update`) | Every size equals the record |

## AW14 result: a component's handlers write under the use's write base (D2)

Base: `47cb67b` (first built on `316184e`, rebased onto `6e05973` and then `47cb67b` with no code conflict; every golden byte-identical after each rebase). Row AW14 of docs/BOINK_CONSOLIDATE.md, built as design D2 after LC1 (user decision 2026-11-29). Design: `.tmp/design/aw14-concept.md` (decision and build conditions), `.tmp/design/aw14-d2.md` (the prototype), `.tmp/design/lc1.md` sections 2 and 8 (the base in the context). D1 (`.tmp/aw14b/wt`) does not land. Evidence in `.tmp/aw14d2b/`.

### AW14.1 What changed

| Part | Change |
|---|---|
| Engine mark (`compile.zig` `BASE_MARK`) | Op KEYED with `n` 0 whose `a` starts with byte 2: a write base, its paths after the byte. In the label-scope branch of the KEYED walk: `c.base` is the base joined to the base around it, or, with none, to the label scope; saved and restored with the other label state. Without sets it is a plain scope |
| Handler labels (`labelsSet`) | Under a base the handler's relative tokens join to the base, not to the label scope. Holes, keys, replies, `@local`/`@shared` and a handler with no labels keep the label scope; `editsSet` is unchanged |
| Label context (LC1) | `context` interns `scope 0 base` when a base is set (a base crosses under a pair too); `seeded` splits the text at the 0 byte. So a component's relative write in a switch branch, a settled await part or a derive child joins the base of its slot, as inline |
| boink, the use (`gen.zig` `lowerComponent`, `compBase`) | The view: `Keyed("\u(2)/rows[].c", Tally.view(...))`; the op list: op 7 `n` 0 `"\u(2)/rows[].c"` before op 100. `/a` for a root field, `/rows[].c` for an exact item label, `/rows.c` for the plain path; relative (`sub`) in a component; none for the whole model or state |
| boink, the component (`writeSet`, `stateBits`, `compEvent`) | `writeSet` follows a component's writes (the paths of its own Model; `model = ...` every field). A handler's event carries them, relative and constant: `boink_on(scope, props, "click n k", 0, 1)`, `On("click q", ...)` in a part, `{ c: 20, a: "click count" }` in the op list. A handler that writes all or nothing, or has writer tokens, keeps no labels (it writes the place, as before) |
| `boink explain` | A component's handler row: `writes n`; the header says the handlers write the paths of its state under the write base of each use |
| Not changed | Core, the hosts, runtime.js; the holes of a component still read all of its place (AW14b) |

### AW14.2 Hole calls

| Script, step | Before | After |
|---|---|---|
| `examples/dvui_tpl/cards/cards.txt` `click button.seen @1` (a `{:then}` part handler) | 12 | 6 |
| `cards.txt` `click button.fix` (a `{:catch}` part handler) | 12 | 4 |
| `tests/boink/target_dvui_await_comp/comps.txt` `click button.bump @2` | 10 | 4 |
| `tests/boink/target_dvui_comp/comp.txt` (new): item use inc, its `{#if}` branch handler, root inc, root branch handler, other row, two-field item, two-field root, other, title | - | 4, 4, 4, 5, 4, 4, 5, 1, 16 (before D2 a click calls every hole of every use: 16) |
| `tests/e2e/comps_tpl_test.roc` DropTag (a drop in the part) | 24 calls, 4 keys | 12, 2 |
| `tests/e2e/parts_test.roc` (new step): the reset button in the counter's `{#if}` branch, item and root | - | the count shows 0; render law holds |

### AW14.3 Tests and mutants

| Check | What it pins |
|---|---|
| `compile_html_test.zig` "a write base ..." | Relative labels join to the base; holes keep the scope; a nested relative base; a relative base with none around it joins to the scope; without sets a plain scope |
| `engine_context_test.zig` "write base (AW14 D2) ..." | `click k` under `scope("box w", base("/w", ...))` writes `w.k` inline and in a switch branch, a settled await part and a derive child: the hole `{/w.k}` and the children's `{k}` are called, `{/box.k}` is not |
| Unit test "component write labels (AW14 D2)" | `model = ...` in a component writes every field of its Model (`click n`); a stateless component (`Model : {}`, so `stateBits` gives all) keeps its event unlabelled and writes the place, as before |
| `tests/boink/target_dvui_comp` (golden and `dvui-tpl` script) | The `{#if}` stale case of `.tmp/aw14c`: `click button.kb` keeps the render law |
| `parts_test.roc` | The same on html (the check host) |
| Mutant MA: the base does not cross the context | See AW14.5 |
| Mutant MB: `labelsSet` ignores the base | See AW14.5 |
| Mutant MC: handlers in an await part keep no labels (the prototype's F4) | See AW14.5 |

### AW14.4 Size (`scripts/perf-record.sh sizes --update`, base `47cb67b`; its record equals `6e05973` and `316184e`)

| Row | Base | AW14 | Delta | Budget |
|---|---|---|---|---|
| counter | 74,436 | 74,821 | +385 | 75,136 |
| jsbench | 96,615 | 97,000 | +385 | 98,560 |
| todomvc | 120,236 | 120,621 | +385 | 121,664 |
| stress | 147,013 | 147,398 | +385 | 149,632 |
| shared | 100,791 | 101,176 | +385 | 102,208 (was 101,056) |
| outer_tpl | 73,235 | 73,620 | +385 | 73,920 |
| widgets | 324,855 | 325,240 | +385 | 328,768 |
| jsbench_tpl | 85,437 | 85,822 | +385 | 86,272 |
| todomvc_tpl | 103,035 | 103,420 | +385 | 104,512 (was 103,168) |
| speed/jsbench_tpl | 104,784 | 105,198 | +414 | 105,792 |
| parts_tpl (recorded only) | 108,622 | 111,918 | +3,296 | - |

Every web row +385 B of engine (speed/jsbench_tpl +414 B); runtime.js 0 B (82,122 raw, 22,847 Brotli). Two rows went over budget: shared by 120 B and todomvc_tpl by 252 B. By user decision (2026-11-29) their budgets were raised to the measured size + 1 %, rounded up to 64 B (the rule for a new key, BOINK_BENCHMARKS Q2): shared 101,056 → 102,208 B and todomvc_tpl 103,168 → 104,512 B. Every other budget is unchanged; perf/sizes.tsv has the new bytes. parts_tpl (recorded only) 111,918: +473 B from D2 (385 engine, 88 app code: the base ops and the longer events) and +2,823 B from the `{#if}` test branch added to its Counter. Measured variants of the engine (counter row): the mark and the join alone, with no base in the context, +225 B (todomvc_tpl still over by 92); the base in the context as `scope 0 base` +401 B, trimmed (built) +385 B; two ids in `Slot.ctx` +377 B (a 32 K path-table limit); an allocated text +557 B; a child whose whole context is the base +295 B (changes how a child under a base resolves relative reads; not built). None fits todomvc_tpl's 133 B of headroom, hence the raise.

### AW14.5 Mutants (each applied, run, then reverted; `.tmp/aw14d2b/mut/`)

| Mutant | Killed by |
|---|---|
| MA: `context` leaves the base out (the child keeps the scope only) | `engine_context_test` "write base"; `comp.txt` line 21 (`click button.kb`: 17 hole calls, not 4: the branch's `k` joins the place scope, wider); `comps_tpl_test` DropTag (17 calls, 4 keys). `parts_test` passes under MA: with LC1 the scope crosses, so the branch write is wide, never stale |
| MB: `labelsSet` ignores the base | `compile_html_test` "a write base", `engine_context_test` "write base"; `comp.txt` line 13 (17 hole calls, not 4) |
| MC: handlers in an await part keep no labels (the prototype's F4) | `cards.txt` line 32 (`click button.seen @1`: 12 hole calls, not 6) |

### AW14.6 Gates (on `47cb67b` + change, each capped through `scripts/job.sh` or `JOB_TIER=... scripts/ci.sh --only STEP`; `.tmp/aw14d2m/m-<gate>.res`)

| Gate | Result |
|---|---|
| Goldens made again in a copy, after each rebase | 0 diffs against the changed tree |
| `zig build boink-test` (medium) | 235 PASS, 0 FAIL (with the unit test "component write labels (AW14 D2)", and the AW6.3 test's part events now `click q`, `click tags`) |
| `zig build boink-lsp-test` (medium) | pass, lsp 0 failed |
| `roc check tests/boink/comp_pass_prop/app.roc` | No errors found (0 errors, 0 warnings; it checks Parent.roc and Middle.roc) |
| ci `blitz-host`, `dvui-test-engine` (heavy) | pass |
| ci `test-roc`, `test-native`, `test-node`, `macos-engine`, `dvui-tpl`, `dvui-check`, `spec-dvui`, `e2e-templates-1`, `e2e-templates-2` (11/11), `e2e-web-1` to `e2e-web-3`, `e2e-web-5` to `e2e-web-7`, `l3-sets`, `spec-web` (medium) | pass |
| ci `e2e-web-4` (medium) | pass, 10/10 browser tests (second run). The first run stopped before any test: `free-port.sh` gave 8788 and another session's server took it before the suite bound it (`port 8788 is in use`), a pick-then-bind race outside this change |
| ci `sizes` (heavy), after the two budget raises (AW14.4) | pass: every size equals the record |

## SD1 result: the await key's scope is its read set

Base: `88785ea` (after AW14 D2). Row SD1 of docs/BOINK_CONSOLIDATE.md, done (2026-11-30). AW13 finding F3 (`.tmp/design/aw13.md`). Evidence is in `.tmp/sd1/`.

### SD1.1 The change

| Before | SD1 |
|---|---|
| `AwaitInfo.scope_deps`: for an item task with the default key, `boundBits` of the bindings the key keeps | removed |
| `viewScope`, `.await_`: an item key with `scope_deps` gets the scope `scope_deps` and the explain row "its scope: the paths its task reads" | an item key with the default key gets the scope of its read set (`holeDeps(aw.key)`) and the same explain row |

After AW13 part B, `readSet` outside a component is `boundBits`, so the key's read set and `scope_deps` were the same value. The change is in `zig/boink/src/gen.zig` only. The generated code and the explain output do not change.

### SD1.2 Proof

| Step | Result |
|---|---|
| Temporary assert in `viewScope`: `scope_deps` equals the key's read set, then `zig build boink-test` | 235 PASS, 0 FAIL. The inverted assert (a panic when the two are equal) crashes 3 gen.zig unit tests (AW6.1a, AW6.2, AW12), so the check is reached |
| Every golden module of `tests/boink` made again in a copy with the changed `boink gen` (and `boink explain` where a golden has it) | 50 modules, 0 diff lines |
| Mutant: the item key's scope is `ALL_FIELDS` in the place that read `scope_deps` | killed: the gen.zig unit test "await item (AW6.2, AW9.2, AW9.3)" (`/lang /rows.q` missing); the goldens `await/Users.roc`, `target_dvui_await_item/Items.roc` and `Items.explain.txt` differ |

The mutant is killed on html and on DVUI, so no new unit test is necessary.

### SD1.3 Gates (each capped through `scripts/job.sh medium` or `JOB_TIER=medium`; `.tmp/sd1/<gate>.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` | 235 PASS, 0 FAIL |
| `zig build boink-lsp-test` | pass, lsp 0 failed |
| ci `dvui-tpl`, `dvui-check` | pass |
| `zig build e2e-templates-2` (port from `free-port.sh 1 auto`) | 11 passed, 0 failed |
| `scripts/perf-record.sh sizes` | pass: every size equals the record |

## AW14b result: the reads of a component under its use's write base

Design: `.tmp/design/aw14b-lc1b.md` (two steps; step 1 is the engine, steps SD1 and 2 are boink's). Rows AW14b and LC1b of docs/BOINK_CONSOLIDATE.md. Evidence in `.tmp/aw14b1/`.

### AW14b.1 Step 1: LC1b reduced and rule R (engine, base `88785ea`)

| Part (`hostlib/engine/compile.zig`) | Change |
|---|---|
| LC1b (`context` at a SWITCH or AWAIT slot) | A switch or await child under a write base (`BASE_MARK`) is bounded: its `""` is the scope around the slot (a component's use scope), not the whole model. A derive child stays unbounded: its `""` is its value (`DERIVE_PLACE`); bounding it fails the engine test "write base (AW14 D2)" |
| Rule R (`underScope`, the plain label-scope join) | Under a write base a relative name joins to the base, not to the label scope, for a read as for a write: a hole's or key's relative label, a handler's write token, an edit token `=path`, and the labels of a plain label scope. `""`, `/path`, `@local` and `@shared` are as without a base. The pair branch is unchanged (boink writes no pair in a component) |
| `labelsSet` | D2's swap (`c.scope = c.base` while it runs) is gone: `underScope` joins to the base |
| Behaviour change: a bare token | Under a base a bare `""` (or `=` alone) is the label scope; under D2's swap a bare write token gave the base. boink writes no bare token in a component (`compEvent` gives no labels for a handler that writes all or nothing), so no app changes; the mutant "R joins `\"\"` too" pins it |
| Edit tokens (`editsSet`) | Under a base a relative `=path` joins to the base, as a write token: a relative name in a component is relative to its base (under D2 only `labelsSet`'s tokens had the swap). boink writes no `=path` in a component (`editLists` gives none), and `=/x` is unchanged |
| Not changed | gen.zig, core, the hosts, runtime.js; every golden byte-identical |

Why R changes nothing boink emits today: under a base, D2's output has relative names only in handler labels (already the base) and in a nested base (unchanged); a component's holes are `""` and a nested use is `labels all`. Step 2 (gen.zig) writes relative read labels in a component, and R resolves them.

### AW14b.2 Hole calls (step 1)

| Script, step | AW14 (D2) | Step 1 |
|---|---|---|
| `examples/dvui_tpl/cards/cards.txt` `click button.seen @1` | 6 | 4 |
| `cards.txt` `click button.fix` | 4 | 2 |
| `cards.txt` `click #unit` | 7 | 7 |
| `cards.txt` `click button.drop @1` | 3 | 1 |
| `tests/boink/target_dvui_await_comp/comps.txt` `click button.bump @2` | 4 | 2 |
| `comps.txt` `click #title` | 7 | 4 |
| `comps.txt` `click button.drop @1` | 4 | 1 |
| `comps.txt` `click #other`, `click #edit-a` | 1, 2 | 1, 2 |
| `tests/e2e/comps_tpl_test.roc` DropTag (calls, keys) | 12, 2 | 7, 1 |
| Sum cards / comps | 20 / 18 | 14 / 10 |

The calls that go are the part holes of the other uses: a settled part under a base no longer reads the whole model. `tests/boink/target_dvui_comp/comp.txt` is unchanged (no hole in a component's branch or part).

### AW14b.3 Tests and mutants

| Check | What it pins |
|---|---|
| `engine_context_test.zig` "write base (LC1b): ..." | Under `scope("box w", base("/w", ...))` a `""` hole in a switch branch and in a settled await part: a write of `w.k` calls both, a write of `/other` neither |
| `engine_context_test.zig` "write base (AW14 D2)" (unchanged) | The derive child stays unbounded: its `""` hole is not called by `w.k` |
| `compile_html_test.zig` "under a write base a relative read name joins to the base ... (AW14b rule R)" | Under `scope("title rows rows.c")` and `base("/rows[].c")`: the hole token `n` and the label scope `n` read `rows[].c.n`; a label scope `k` in the scope `n` reads `rows[].c.k`; `""` is the label scope; a write of `title` or `rows[].c.k` does not call `n`, a write of `rows[].c.n` does |
| `compile_html_test.zig` "a write base ... (AW14 D2)" (unchanged) | The write sets with the swap removed |

Mutants (each applied, run with a 240 s limit, then reverted; `.tmp/aw14b1/mutant-*.log`):

| Mutant | Killed by |
|---|---|
| M1a: no bound (LC1b off) | engine "write base (LC1b)" |
| M1b: a derive slot bounded too | engine "write base (AW14 D2)" |
| M2: no rule R (both places; the swap stays removed) | engine "write base (AW14 D2)", compile_html "a write base (AW14 D2)", compile_html "rule R" |
| M2c: R in `underScope` only, not in the label-scope join | compile_html "rule R" |
| M2d: R joins `""` too | engine "write base (AW14 D2)", compile_html "a write base (AW14 D2)", compile_html "rule R" |

### AW14b.4 Size (`scripts/perf-record.sh sizes`, against the record of `88785ea`)

| Row | `88785ea` | Step 1 | Delta | Budget |
|---|---|---|---|---|
| counter | 74,821 | 74,819 | -2 | 75,136 |
| jsbench | 97,000 | 96,998 | -2 | 98,560 |
| todomvc | 120,621 | 120,619 | -2 | 121,664 |
| stress | 147,398 | 147,396 | -2 | 149,632 |
| shared | 101,176 | 101,174 | -2 | 102,208 |
| outer_tpl | 73,620 | 73,618 | -2 | 73,920 |
| widgets | 325,240 | 325,238 | -2 | 328,768 |
| jsbench_tpl | 85,822 | 85,820 | -2 | 86,272 |
| todomvc_tpl | 103,420 | 103,418 | -2 | 104,512 |
| speed/jsbench_tpl | 105,198 | 105,186 | -12 | 105,792 |
| parts_tpl (recorded only) | 111,918 | 111,916 | -2 | - |

runtime.js 0 B (82,122 raw, 22,847 Brotli). LC1b adds about 20 B and rule R with the swap removed saves about 22 B (the design's measured variants). No row is over its budget.

### AW14b.5 Gates (on `88785ea` + step 1, each capped through `scripts/job.sh` or `JOB_TIER=... scripts/ci.sh --only STEP`; `.tmp/aw14b1/<chain>-<gate>.res`)

| Gate | Result |
|---|---|
| `zig test hostlib/engine/engine.zig`, `root.zig` (medium) | 113/113, 119/119 |
| `zig build boink-test` (medium) | 235 PASS, 0 FAIL; every golden byte-identical |
| `zig build boink-lsp-test` (medium) | pass, lsp 0 failed |
| ci `blitz-host`, `dvui-test-engine`, `sizes` (heavy) | pass |
| ci `dvui-tpl` (the new cards and comps counts), `spec-dvui`, `dvui-check`, `macos-engine`, `test-roc`, `test-native`, `test-node`, `e2e-templates-1` (16/16), `e2e-templates-2` (11/11, comps_tpl_test DropTag `7\|1`) (medium) | pass |
| ci `e2e-web-1` to `e2e-web-7` (7, 10, 9, 10, 10, 10, 10 browser tests), `l3-sets` (24/24), `spec-web` (medium) | pass |
| Other count files (`comp.txt`, `items.txt`, `loads.txt`, `labels.txt`, the other `examples/dvui_tpl` scripts, the html template tests) | unchanged, pass |

### AW14b.6 Step 3: relative read labels in a component (gen.zig, base `b47dd14`)

The design's step 2 (option A3, section 2.4). Evidence in `.tmp/aw14b3/`.

| Part (`zig/boink/src/gen.zig`) | Change |
|---|---|
| `readSet` | `boundBits` in a component too: a state path is a relative label (`n`, `tags`; `g.fields` are the component's Model). A prop, `model` alone and an index read stay all: the label scope of the use's place |
| `viewLabels`, `scopeLit`, `viewScope` | A component's view and part views have labels. `scopeLit` in a component gives relative labels, which the engine joins to the use's write base (rule R), and no scope for all (not `/`). A `Ctx` element, a nested use (`labels all`) and a subscription get no scope. An each gets one plain scope (the union of keys and hole), never a pair. Handlers keep `compEvent` |
| Nesting rule (`readsUse`, design F7) | In a component a node gets a narrowed scope only if no node under it reads the use's scope: a hole, keys or key that reads all, a handler with no write labels, a nested use. Under it: element children (SC1a's own texts too), the branches of a switch, the `{#key}` child, the item of an each, the pending part and the settled parts of an await. A node that fails the rule gets no scope (wider, never stale) |
| Branches and parts | In a component `emitBranch` and the `.key` arm keep the scope in effect (the branch is bounded under the base, LC1b). A component's part has no `/@part` root: its root scope is its await's (`partRootScope`); a part node that reads only part values gets `/@part` |
| Op list (html, macOS) | A component template gets the label table of its relative paths (op 7 `n` 2), its branch templates too, and its holes get masks. A component with no op list hole that names a path has no table (`opMasks`) |
| `boink explain` | The component header says its holes read the paths of its state under each use's base; a hole row says `reads n`; a part row says its root is in its await's scope |
| `boink_scope` | Defined in a component that has a scope (also when the only scope is an index mark) |

Golden diffs (only component modules): `await_comp/Child` (.roc, .explain.txt), `comp_pass_prop/Inner.roc` (table, mask), `m2/Counter` (.roc, .explain.txt), `target_dvui_await_comp/Child` (.roc, .explain.txt), `target_dvui_comp/Tally` (.boink, .roc, .roc.map, .explain.txt). The other 47 golden modules of tests/boink (the 9 `target_macos_*` modules among them; none has a component) made again with the step's boink: 0 diff lines.

New cases: `target_dvui_comp/Tally.boink` has `label.ab` (an opacity hole that reads `n` and a prop text) and a `{label}` in its `{#if}` branch; `comp.txt` checks both after `click #title`, with the law. `examples/parts_tpl/Counter.boink` has a `{label}` in its `{#if}` branch; `parts_test.roc` has a title step with the law and the item `+` count (PARTS_INC_CALLS). gen unit test "component read labels (AW14b)"; the tests "view lowering (DL)" and "await component (AW6.3)" follow.

Hole calls (step 1 column: `cards.txt`, `parts_test` and DropTag measured with step 1's gen.zig and this step's test files, `.tmp/aw14b3/mut/BASE`; `comps.txt` as step 1 left it):

| Script, step | Step 1 | Step 3 |
|---|---|---|
| `cards.txt` `click button.seen @1`, `fix`, `#unit`, `drop @1` | 4, 2, 7, 1 | 2, 2, 4, 1 |
| `comps.txt` `#other`, `bump @2`, `#edit-a`, `#title`, `drop @1` | 1, 2, 2, 4, 1 | 1, 2, 1, 2, 1 |
| `comp.txt` `inc @1`, `kb`, `inc @0`, `kb @0`, `inc @3`, `both @2`, `both @0`, `#other`, `#title` (7 holes for each use) | 7, 7, 7, 8, 7, 7, 8, 1, 28 | 6, 6, 6, 7, 6, 7, 8, 1, 20 |
| `comps_tpl_test` DropTag (calls, keys) | 7, 1 | 4, 1 |
| `parts_test` item `+` | 5 | 4 |
| Sum cards / comps | 14 / 10 | 9 / 7 |

The `comp.txt` step 1 column is inferred (every hole of the use for a state write, every hole of every use for `title`); the others are measured. In `comp.txt` the nesting rule costs: the `{#if}` and `label.ab` hold a prop hole, so their `n` holes read the use's scope, and a state write of a use calls its 5 holes that read that scope. The use's scope holds the place and the lists, so a prop hole is still called by a state write of its use (design A4, a later row).

Mutants (each applied to gen.zig, then boink made, every golden made again, `dvui-tpl` run with the `expect calls` lines of the 3 count scripts left out so that every count shows, then reverted; `.tmp/aw14b3/mut/<name>/`):

| Mutant | Killed by |
|---|---|
| M2a: no nesting rule | golden `target_dvui_comp/Tally.roc`; `comp.txt` `click #title`: render law broken (`label.ab` and `label.lb` stay `t`) |
| M2b: `/` for all in a component | not killed: equivalent. The nesting rule gives no scope to every node whose set is all before `scopeLit` sees it (0 golden diff, the same counts) |
| M2c: no `/@part` for a part value hole | goldens `await_comp/Child.roc`, `target_dvui_await_comp/Child.roc`; `cards.txt` `seen @1` 3 calls (not 2) |
| M2d: absolute labels in a component | goldens `await_comp`, `target_dvui_await_comp`, `target_dvui_comp`; `cards.txt` `seen @1`: render law broken |
| M2e: a pair scope for an each in a component | not killed: equivalent. In a component the keys set, `select=` and the outer-field hole are all (`lowerEach`), so the "a side is all" fallback gives one plain scope without the component branch; a golden each with `select=` or outer fields cannot tell them apart, so none was added |
| M2f: no label table in a component (masks only) | goldens `await_comp/Child.roc`, `comp_pass_prop/Inner.roc`, `m2/Counter.roc`; e2e-templates-2: `parts_test` (the counter's `{count}` stays `Sum: 0` after `+`) and `comps_tpl_test` (LawBumpA: broken promise, a hole changed after a handler whose write set the template states). A mask with no table is not all: its bits name nothing |

Size (`scripts/perf-record.sh sizes` on `b47dd14` + step 3; the record is still of `88785ea`):

| Row | Record (`88785ea`) | Step 3 | Against `b47dd14` |
|---|---|---|---|
| counter, jsbench, todomvc, outer_tpl, jsbench_tpl, todomvc_tpl | 74,821, 97,000, 120,621, 73,620, 85,822, 103,420 | 74,732, 96,911, 120,532, 73,531, 85,733, 103,331 | 0 (record -2 for step 1, -87 for the handoff) |
| stress, shared, widgets, speed/jsbench_tpl | 147,398, 101,176, 325,240, 105,198 | 147,196, 101,021, 325,152, 105,097 | 0 (the handoff's -200, -153, -86, step 1's -12) |
| parts_tpl (components; recorded only, budget -) | 111,918 | 112,096 | about +267 (`b47dd14` not measured: 111,916 at step 1 less the handoff's -87 to -89) |

The rows without a component equal `b47dd14` (their generated code is byte-identical; the deltas against the record are those of step 1 and the handoff). parts_tpl grows by the relative scopes in its part views, the label table and masks of `Counter`, and the new `{label}` in its branch. No row is over its budget; runtime.js 84,841 B raw, 23,651 B Brotli (unchanged).

Gates (on `b47dd14` + step 3, each capped through `scripts/job.sh` or `JOB_TIER=medium scripts/ci.sh --only STEP`; `.tmp/aw14b3/<gate>.res`):

| Gate | Result |
|---|---|
| every golden module of tests/boink made again (`regen.res`) | 56 modules, 0 diff lines |
| `zig build boink-test` | 265 PASS, 0 FAIL |
| `zig build boink-lsp-test` | pass, lsp 0 failed |
| ci `dvui-tpl` (the new counts), `dvui-check`, `macos-engine`, `e2e-web-2` | pass |
| `e2e-templates-1`, `e2e-templates-2` | 16/16, 11/11 (parts_test, comps_tpl_test DropTag `4\|1`) |
| `scripts/perf-record.sh sizes` | pass, no row over its budget |

## TC3 result: a canceled task settles nothing, whatever its result

Built 2026-11-30 on `fe5273e`, rebased on `1e112f8` (RT1b landed) and `4e39d45`, row TC3 of docs/BOINK_CONSOLIDATE.md (the macos-ci M11 review finding; repro `.tmp/m11/broken-promise.md`). Evidence in `.tmp/tc3/`.

### TC3.1 Which it was: the web host's drop was missing, the promise was right

`View.await`'s start runs the task in `ctx.run!` and calls `settle!` inside the task when the task's own function gives `Ok(v)` or an error other than `Canceled`. A task that ignores the `Canceled` answer of its wait and ends `Ok` therefore calls `Host.settle!` (`roc_settle`) while it runs, canceled or not. Who knows that the task was canceled:

| Layer | Knows the task? | Before TC3 |
|---|---|---|
| Engine (`hostlib/engine/engine.zig` `settle`) | No: it gets a block handle and a table. A handle that is not the live pending part of an await is either a canceled task (the host's job) or a host that did not cancel (`staleSettle`, the broken promise). The report is the check that the host canceled, so the engine cannot own the drop without losing that check | Reports every stale settle, rightly |
| Desktop (`platforms/blitz/host/src/tasks.rs` `settle_await`) | Yes (`Info.canceled`) | Drops it: `settle dropped (canceled)` |
| DVUI (`platforms/dvui/host/tasks.zig` `settleAwait`) | Yes | Drops it, the same line |
| macOS (`platforms/macos/engine/tasks.zig` `settle`) | Yes | Drops it, the same line |
| Web (`platforms/web/host/host.zig` `roc_settle`) | Yes (`CUR_TASK`, `taskLive`: its owner is NONE or a freed block) | Passed it to the engine: the bug |

So the settle of a canceled task is dropped in each host's task layer, and only the web's was missing. The promise's text ("its task was not canceled") was right for the web host: from the engine's side the host had not acted on the cancel.

The same gap at the task's end (the RT1b finding, relayed by the manager: `react_tasks.scm`'s "stop", a hide that cancels a task node, counts 12 hole calls and 2 updates on web against 6 and 1 on desktop): a root task's end write (the reply its run gave) goes to `finish_task` when the task returns, and the web host applied it whenever the task's block was mounted, canceled or not. A task node in a `show` has a block that outlives the hide that cancels it (its owner), so the hide cost a second full refresh that wrote nothing. The desktop and DVUI task layers drop a canceled task's write (`write dropped (canceled)`, R6). Probe (`.tmp/tc3/probe-*.log`, a task node in `examples/storage/app.roc`'s `show`): the hide was 2 updates and 8 hole calls before, 1 and 4 after.

### TC3.2 What was changed

| Part | Change |
|---|---|
| `platforms/web/host/host.zig` `roc_settle` | After the table is moved out of its box: when a task runs (`CUR_TASK != NONE`) and it is canceled (`!taskLive(CUR_TASK)`: its block went, its key changed, or JS canceled its key), the table is dropped (`t.decref`) and the engine is not called. A settle outside a task goes to the engine as before |
| `platforms/web/host/host.zig` `finish_task` | Before `takeReply`, from the slot's kind and owner: the end write of a canceled task (`kind == .task`, `!taskLive`) is dropped with no call and no refresh, and counted in `stat_dropped` (now "replies dropped without a call": block gone, or a canceled task's end write; `app.dropped()` is what RT1i exposes). The check comes before `takeReply` because its `writeFrom` is more than a context: it sets the env, the origin steps and `CUR_OWNER` (the owner of the next task a handler or `init!` starts) and allocates, for a write that is not made. A defer still applies however its task ended (R8): defers get their own reply kind, `deferred`, so `finish_task` tells them from a task's end |
| `examples/storage/app.roc` | `write_after!` ends `Ok(key)` whatever its wait answered (the repro's form; it ended `Err(Canceled)` after a canceled wait to avoid the bug). The `show` also holds `#ticker`, a task node that sleeps for a minute |
| `tests/e2e/storage_test.roc` | After the hide, waits for no running task (`TasksEnded`), checks no write (`CanceledWritesNothing`, as before), no settle (`CanceledSettlesNothing`: `stat_all(5)`, the check host's settles, is 3: `#a`, `#b`, `#kept`), one update for the hide (`HideOneUpdate`: `stat_all(13)`, the check host's updates) and the law (its promises: no stale settle). `#kept` is awaited before the show, so its settle is outside the hide's window. A second show before the law: the check host read the engine's promises only at an update (finding F1; TC3b removes this show). The 300 ms sleep is gone |
| `tests/blitz/sched/apps/awaits.roc`, `tests/dvui/apps/awaits.roc` | A "late" await in its own `show` (`#late-toggle`), whose task (`ignore!`) ends `Ok(k)` whatever its wait answered |
| `tests/spec/specs/react_tasks.web.counts` | "stop": calls 6, keys 2, updates 1, each hole bucket 1 (text 3), as desktop (F2) |
| `tests/dvui/sched/awaits.scm` (desktop, DVUI) | A route for `/late` (1 s); at the end: show, hide 100 ms later, 1 s, no running task; show again, 1 s, the part `late` (a task that is not canceled still settles). Verdict and trace goldens: `t8 ... cancel (block gone)`, `response canceled`, `settle dropped (canceled)`; `t9 ... settle (0 hole calls)` |

The engine, core, boink and the other hosts are unchanged. A spec on the web runner was not used: the web spec steps have no settle count, and storage_test is where the repro lives; the desktop and DVUI runners express it with the trace golden and the engine check after each step.

### TC3.3 Mutants (each applied in `.tmp/wt-tc3-m`, run, then reverted; `.tmp/tc3/mut-*.log`)

| Mutant | Killed by |
|---|---|
| web: no drop in `roc_settle` | `storage_test`: `RenderLaw(Law, "promises: broken promise: await: a settle reached a block that is not the pending part of an await: ...")` |
| web: no drop in `finish_task` (the canceled end write applies) | `storage_test`: `HideOneUpdate`: `Mismatch(HideOneUpdate, "2")` (the hide is 2 updates) |
| desktop: `settle_await`'s `drop` always false | `awaits.scm` step 36 (the hide): `check: broken promise: await: a settle reached ...`; trace `t8 settle dropped (not a pending block)` |
| DVUI: `settleAwait` never sets `drop` | `awaits.scm` step 36 at --opt speed and dev: `engine check: broken promise: await: a settle reached ...` |

The web mutants ran on the final code (the `roc_settle` one also on the first form of the test, `.tmp/tc3/mut-web-settle-v1.log`); the desktop and DVUI ones on the first patch, whose awaits apps, spec and task layers the later changes do not touch.

### TC3.4 Gates (on `fe5273e` + change, each capped through `scripts/job.sh` or `JOB_TIER=... scripts/ci.sh --only STEP`; `.tmp/tc3/<gate>.res`)

| Gate | Result |
|---|---|
| Web, final form on `4e39d45` (`s-*.res`; `finish_task`'s drop before `takeReply` and counted) | `e2e-web-1` (storage_test), `e2e-web-2` (blocks_test), `e2e-web-6` (review_test, tasks_test: the `app.dropped()` tests), `spec-web`, `test-native`: pass; `sizes`: pass |
| Web, rebased on `1e112f8`, the count not yet there (`r-*.res`) | `spec-web` (react_tasks 7 of 7 with the new web counts), `e2e-web-1` (storage_test), `e2e-templates-2`, `test-node`: pass; `sizes`: pass, the same deltas as on `fe5273e` |
| Web, on `fe5273e` with the final patch (`v3-*.res`; `v4-e2e-web-1.res` after storage_test's last step) | `e2e-web-1` to `e2e-web-7`, `spec-web`, `e2e-templates-1`, `e2e-templates-2`, `l3-sets`, `test-node`, `test-roc`: pass; `sizes`: pass |
| Desktop, DVUI, macOS, boink (on the first patch, `roc_settle` and the awaits spec; the later changes are in `platforms/web` and `examples/storage/app.roc` only, which none of these builds) | `blitz-host` (heavy), `dvui-test-engine` (heavy), `spec-dvui`, `dvui-test-sched`, `dvui-tpl`, `dvui-check`, `spec-blitz-1`, `spec-blitz-2`, `blitz-test-1` to `-3`, `macos-engine`, `test-native`, `zig build boink-test` (265 PASS), `zig build macos-linux-test`: pass |

### TC3.5 Findings

| Finding | What |
|---|---|
| F1: promises are read only at an update | runtime.js reads the engine's report (`debug_report`, `checkPromises`) in `apply`. A promise broken at a task's end with no update after it (here: a stale settle, which adds no ops, from a task whose end write is now dropped) stays unread until the next update, and `Browser.law!` and the spec runners' law step read `app.promises` only. Before the `finish_task` drop, the canceled task's end write was the update that surfaced the stale settle in storage_test; with it, the settle mutant passed storage_test until the test showed the part again before the law. A fix is the web runtime's (read the report at a task's end, or in the law step), not this row's: runtime.js and the spec runner belong to the web sessions. Fixed by TC3b ("TC3b result") |
| F2: RT1b's web counts | `tests/spec/specs/react_tasks.web.counts` (RT1b) recorded "stop" at 12 calls, 4 keys and 2 updates (every hole bucket twice). With TC3 they are 6, 2 and 1, as desktop; the golden's "stop" lines are updated here. `writes` stays 1 on web against 2 on desktop, which counts the canceled task's dropped end write |

### TC3.6 Sizes

`scripts/perf-record.sh sizes` (`.tmp/tc3/s-sizes.res`, on `4e39d45`): pass, no size over its budget.

| Row | Record | TC3 | Δ | Budget |
|---|---|---|---|---|
| counter | 74,749 | 74,858 | +109 | 75,136 |
| jsbench | 96,928 | 97,037 | +109 | 98,560 |
| todomvc | 120,549 | 120,658 | +109 | 121,664 |
| stress | 147,213 | 147,312 | +99 | 149,632 |
| shared | 101,038 | 101,137 | +99 | 102,208 |
| outer_tpl | 73,548 | 73,657 | +109 | 73,920 |
| widgets | 325,169 | 325,278 | +109 | 328,768 |
| jsbench_tpl | 85,750 | 85,859 | +109 | 86,272 |
| todomvc_tpl | 103,348 | 103,457 | +109 | 104,512 |
| speed/jsbench_tpl | 105,117 | 105,227 | +110 | 105,792 |
| parts_tpl (no budget) | 112,113 | 112,222 | +109 | - |
| runtime.js raw, Brotli | 84,841, 23,651 | equal | 0 | |

Every row pays for the `finish_task` drop (every app has `finish_task`). A first form, with a `stat_dropped` branch on the block's liveness, cost +130 to +141 B; a check after `takeReply` with no count +78 to +88 B; the final form (before `takeReply`, counted: the review of 4f and 3b) +99 to +110 B. `stat_dropped` is in the release host too (`app.dropped()`), so its count is not check-host only. No row has an await, so the `roc_settle` drop is not linked in them: measured apart (release, `--opt=size`), `examples/storage/app.roc` (before its task node) 94,568 B before, 94,609 B with it (+41 B). The record is not updated here (`--update` goes with the commit).

## KT4 result: an unknown literal id in `ctx.focus!` is a boink error

Base: `58abeb4`. Row KT4 of docs/BOINK_CONSOLIDATE.md, done (2026-11-30). Evidence is in `.tmp/kt4/`.

### KT4.1 The rules

No `.boink` file used `focus!` before KT4. The spellings that a handler of a template can use are `ctx.focus!(s)` (the method form, as `packages/ui/Ui.roc`) and `Ctx.focus!(ctx, s)` (as `examples/blitz/windows.roc`); `focus_last!` takes a selector too. The check takes all four.

| Rule | Decision |
|---|---|
| A checked call | One of the four spellings in a handler (an attribute value), with one string literal `"#id"`; `id` has only letters, digits, `_` and `-` |
| Not checked | Every other selector: `"#${id}-list"`, `"main .row"`, a name. boink cannot know its value |
| The ids | The static `id="..."` of every element: the root, the `{#if}` branches, the `{#each}` items and `{:else}`, `{#key}`, the `{#await}` parts, the `{#snippet}` bodies. An id in an item repeats; it counts |
| An id in a component that the template uses | Counts. The host looks up the selector in the whole document, and a component's elements are in that document. boink reads `Tag.boink` beside the template, and the components that it uses, each once |
| Open template: no literal is checked | An element with `id={...}` or `id="a-{n}"` (in the template or in a component); a `{@render Mod.view}` (a plain view); a component that boink cannot read or parse; a component template itself (its focus call may name an id of the page that uses it, which boink does not see when it compiles the component) |
| The error | UNKNOWN ID at the literal: "`ctx.focus!("#usrname")`: no element has `id="usrname"` in this template, its blocks, snippets and components, so the focus would not move." and a hint: AW8's "Did you mean `#username`?", else "The ids are `#a` and `#b`.", else "No element of the template has a static `id`." |
| Where | `scope.zig`: `templateIds` (the ids and `open`), `idHint`, `checkFocus`. boink runs it in `main.zig` `checkUses` after the compile, with the component prop check (the same reader of sibling templates). The language server runs it in `diagnoseUses` (the component read from its open buffer, else its file), severity 1 |

KT5 can call `templateIds` and `idHint`.

A component has no `Ctx` handler today (COMPONENT, `err_ctx_component`), so the component-template rule has no golden: gen refuses such a template before the check. The scope.zig unit test covers it.

### KT4.2 Tests

| Test | What |
|---|---|
| `focus_ids` (with `app.roc`: roc check and one expect) | Accepted: a literal id at the root, in an `{#if}` branch and its `{:else}`, an `{#each}` item (`focus_last!`), both `{#await}` parts, a snippet, the component `Panel` (`Ctx.focus!(ctx, "#inner")`); a computed selector and a compound selector, not checked |
| `focus_dynamic` | Accepted: `id={field}` makes `"#later"` not an error |
| `focus_dynamic_comp` | Accepted: the component `Row` has `id="row-{n}"`, so `"#row-1"` is not an error |
| `focus_view` | Accepted: `{@render Plain.view at plain}` makes `"#plain-input"` not an error |
| `err_focus_id` | Refused, with "Did you mean `#username`?" |
| `err_focus_none` | Refused, `Ctx.focus!(ctx, "#name")`, no static id |
| `err_focus_component` | Refused, `ctx.focus_last!`; the list of ids has the component's ids |
| scope.zig unit test | Every accepted and refused form above, and a component template (open) |
| lsp_analyze.zig unit test | UNKNOWN ID as a diagnostic at line 7 with the hint, the component from its open buffer; none when the id is right |

### KT4.3 Proof

| Step | Result |
|---|---|
| Every golden module of `tests/boink` made again in a copy with the new boink (`.tmp/kt4/regen.sh`, `cp -rL`) | 62 modules, 0 diff lines (`regen.res`). No existing golden changes; no host code changed, so no wasm changes |
| Mutant 1: the check dropped (`checkFocus` returns no finding) | killed: `err_focus_id`, `err_focus_none`, `err_focus_component` fail (exit 0); the scope.zig unit test fails (`mut1-goldens.res`, `mut1.res`) |
| Mutant 2: a dynamic id treated as absent (`id={...}` and `id="a-{n}"` do not make the template open) | killed: `focus_dynamic`, `focus_dynamic_comp` fail (UNKNOWN ID); the unit test fails (`mut2.res`) |
| Mutant 3: a component template treated as closed | killed by the scope.zig unit test (`mut3.res`); every golden passes, because gen refuses a `Ctx` handler in a component before the check |

### KT4.4 Gates (each capped through `scripts/job.sh medium` or `JOB_TIER=medium`; `.tmp/kt4/<gate>.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` | 275 PASS, 0 FAIL (the 7 new cases; `boink check` of every example passes, so no example has an unknown literal id) |
| `zig build boink-lsp-test` | pass, lsp 0 failed (the new lsp_analyze.zig unit test with it) |
| ci `dvui-tpl` | pass |
| `zig build e2e-templates-1` (port from `free-port.sh 1 auto`) | passed 2, failed 0 |
| `zig build e2e-templates-2` (port from `free-port.sh 1 auto`) | passed 11, failed 0 |

## TC3b result: the web check host reads the promises at a task end with no update

Built 2026-11-30 on `9d0aab5`, row TC3b of docs/BOINK_CONSOLIDATE.md (TC3 finding F1). Design `.tmp/design/tc3b.md`. Evidence in `.tmp/tc3b/`.

### TC3b.1 What was changed

| Part | Change |
|---|---|
| `platforms/web/www/runtime.js` `flush` | When a task end or a task wait has no ops to apply (`cmd_len`, `effects_len` and `queued` are 0), the check host calls `checkPromises`. Before, only `apply` read the engine's report (`debug_report`). `endTask` calls `flush` first, and a wait calls it in a microtask, so one line covers both. The release host does not call it (`check` is false) |
| `tests/e2e/storage_test.roc` | The second `#show` and its `LateWaitsAgain` wait are removed. The law comes directly after `CanceledSettlesNothing`, with no update after the canceled tasks end |

The other hosts are not changed. Desktop, DVUI and macOS read the report after each turn or step, with or without ops (F1).

Options that were not used (design 3): a getter on `app.promises` (over the Brotli budget, and it reads late, F3); a drain in the test's law string (a copy of the `checkPromises` decode in each test file); a drain at `endTask` only (it does not cover a wait).

### TC3b.2 Size

The release wasm does not change. runtime.js is one file for the release host and the check host.

| Row | Record (`9d0aab5`) | TC3b | Δ | Budget | Room left |
|---|---|---|---|---|---|
| runtime.js raw | 84,841 | 84,903 | +62 | 84,992 | 89 |
| runtime.js Brotli 11 | 23,651 | 23,668 | +17 | 23,680 | 12 |

### TC3b.3 Revert check (by hand, capped; `.tmp/tc3b/rc-*.log`)

M1 is `roc_settle` in `platforms/web/host/host.zig` without the TC3 line that drops the settle of a canceled task (`if (CUR_TASK != NONE and !taskLive(CUR_TASK)) return ...`). The settle of the canceled `#late` task then reaches `staleSettle`, which reports. M1 does not change `stat_all(5)`, so in storage_test only the law sees M1.

| Run | Host | runtime.js | storage_test | Log |
|---|---|---|---|---|
| (i) | M1 | TC3b | Fails: `RenderLaw(Law, "promises: broken promise: await: a settle reached a block that is not the pending part of an await: ...")` | `rc-i-m1-tc3b.log` |
| (ii) | M1 | TC3b reverted | Passes: the report is not read (the gap) | `rc-ii-m1-notc3b.log` |

The design probes (`.tmp/tc3b/p1-*.log` to `p3-*.log`) show the same pair on a probe test, and no false report with the correct host.

### TC3b.4 Gates

On `9d0aab5` + TC3b, each capped through `JOB_TIER=medium scripts/ci.sh --only STEP` or `scripts/job.sh medium`; `.tmp/tc3b/<gate>.res`.

| Gate | Result |
|---|---|
| `e2e-web-1` to `e2e-web-7` (storage_test in part 1) | pass |
| `spec-web`, `spec-web-mutants-1` to `-3` | pass |
| `e2e-templates-1`, `e2e-templates-2`, `l3-sets`, `test-node` | pass |
| `scripts/perf-record.sh sizes` | pass, no size over its budget. runtime.js as in TC3b.2. The wasm rows differ from the record by the TC3 deltas of TC3.6 (+99 to +110 B), equal to the TC3 sizes: TC3b adds 0 B to the wasm |

Not run: the desktop, DVUI and macOS gates (no change there).

### TC3b.5 Findings

| Finding | What | Label |
|---|---|---|
| F1 | Before TC3b, the web check host read the report only at an update. Desktop, DVUI and macOS read it after each turn or step | code |
| F2 | After TC3, a correct host makes no report with no ops after it. The only such report is `staleSettle` at a task end, which is a host bug. TC3b adds no pass or fail on a correct host; it lets the law catch such a bug (M1) with no extra update | code, measured |
| F3 | `E.begin()` tells only the first line while the buffer holds one. An unread task-end line hid the first broken promise of the next update. TC3b reads it at the task end, so this does not occur | code, inferred |
| F4 | The Brotli room of runtime.js is 12 B after TC3b. A getter on `app.promises` (+46 B Brotli) does not fit without a budget raise | measured |

## BG3 result: an `{#each}` with no text hole

Base: `8fed22c`. Row BG3 of docs/BOINK_CONSOLIDATE.md, done (2026-11-30). The JD1 review found it (`.tmp/design/jd1-review.md` 7; probes in `.tmp/jd1r/`). Evidence is in `.tmp/bg3/`.

### BG3.1 The bug

A template (app or component) with an `{#each}` and no text hole does not compile. `boink check` says "Nothing is named boink_tb in this scope" at the generated op arm `9`.

| Place in `emitOps` | Base |
|---|---|
| `boink_tb` | Written only when the root text table has an arm (`mainArms(g.texts.items) > 0`) |
| Arm `9 => ... text: boink_tb(...)` | Written whenever the root keys table has an arm |

Op 9 is an each with a `by` (`select=` or outer fields). `lowerEach` always adds a text arm for it. So an each without a text arm never gives op 9, and the arm is not necessary.

### BG3.2 The fix (`zig/boink/src/gen.zig`)

`emitOps` writes arm `9` only when the root text table has an arm. Arm `4` (the keys) stays as it was.

The other possible fix was to always write `boink_tb`. It was not used, because:

| Always write `boink_tb` | Write arm 9 only with a text arm |
|---|---|
| `boink_tb` calls `boink_texts`, which does not exist with no text arm. So that table would also have to be always written, with only a default arm | One condition. No new code in the output |
| Every app with no text hole gets dead code: two functions and an arm that no op reaches | The output of a template with a text arm does not change |

### BG3.3 Goldens and mutant

| Check | Result |
|---|---|
| New golden `tests/boink/each_no_text` (app `Tags`: `<ul>{#each tags as t (t)}<li onclick={\|_\| drop(t)}></li>{/each}</ul>`) | roc check: no errors. roc test: 2 TestHost expects (one item for each tag; a click drops its tag; the law) |
| New golden `tests/boink/each_no_text_comp` (`Parent` with a text hole uses the component `Tags`, the same markup) | roc check: no errors. roc test: 2 TestHost expects (the same, on the component's state) |
| Mutant: the old unconditional arm 9 (the base `gen.zig`) | Killed: in both goldens `Tags.roc differs` (the arm `9` line), and its output fails `roc check` ("Nothing is named boink_tb"). `Parent.roc` does not change. `.tmp/bg3/mut-bg3.res`, `.tmp/bg3/mut-bg3-check.res` |
| Other goldens | Made again with the new boink: no diff (`.tmp/bg3/regen.res`). Every other template has a text arm, or no keys arm |

### BG3.4 Gates (each capped, one at a time; on `8fed22c` + change, `.tmp/bg3/<gate>.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` | 272 PASS, 0 FAIL (the new goldens `each_no_text`, `each_no_text_comp`; every other golden byte-identical) |
| `zig build boink-lsp-test` | lsp: 0 failed |
| `scripts/ci.sh --only dvui-tpl` | pass |
| `zig build e2e-templates-1` | passed 2, failed 0 |
| `zig build e2e-templates-2` | passed 11, failed 0 |
| `scripts/perf-record.sh sizes` (no `--update`) | Every size equals the record |

## XS1 boink result: `on` and a letter, in any case, is an event handler; attribute and style names

Base: `002661b`. Row XS1 of docs/BOINK_CONSOLIDATE.md, the template half of part (a), done (2026-11-30). The probe is 4a's (`.tmp/design/xs1.md` section 1 case 1, `.tmp/xs1/tpl.txt`). Evidence is in `.tmp/xs1b/` (files with the prefix `on-`).

### XS1.1 The rules

HTML reads attribute names in any case. Before this change, `parse.zig` `splitName` made a handler only of `on` and a lower-case letter, so `onClick={v}`, `ONCLICK="..."` and `oNerror={v}` compiled to a plain attribute, and the browser ran its text as script.

| Rule | Decision |
|---|---|
| Which names | `on` and an ASCII letter, in any case (`isEventName` in `gen.zig`). Not `on` alone (the handler of a subscription), not `on-click`, not `data-on`. Not on a component or a `<boink:...>` node: their attribute names are their own |
| Lower case | A handler, as before (`onclick={\|_\| ...}`) |
| Another case | The error EVENT CASE at the name: "`onClick`: an event handler is written in lower case: `onclick={\|_\| ...}`. HTML reads attribute names in any case, so `onClick` would be the `onclick` attribute, and its text would run as script." |
| The event | The event, lower-cased, must be in the target schema's `events`, on every target (html, dvui, macOS). Before, only a closed schema checked it. Else the error UNKNOWN EVENT: "the html target sends no event `foo`", then the list (16 events or fewer), or "Did you mean" and "The events are the `events` list of the html schema", then "A name that starts with `on` and a letter, in any case, is an event handler, never a plain attribute." |
| The html events | `packages/html/boink.zon` `.events`: the nine common events first (the completion order), then the event handlers of the HTML standard (GlobalEventHandlers), the Pointer Events, Touch Events, UI Events (focusin, focusout, composition), CSS Animations and Transitions, Selection and Fullscreen events: 104 names. The web runtime listens to any event type on the root (`listen`, capture), so a listed event reaches its handler |
| Where | `gen.zig` `checkEvents`, called from `checkMods` before `checkVocab` (whose own event check it replaces). `schema.zig` `isEvent` checks the list on every schema. The language server gives the messages as diagnostics (it runs `gen.compile`) and completes all 104 html events |

### XS1.2 Tests

| Test | What |
|---|---|
| `err_on_case` | Refused: `onClick={\|_\| n = 0}` beside a valid `onclick`, EVENT CASE |
| `err_on_unknown` | Refused: `onfoo={\|_\| s = ""}` beside a valid `oninput`, UNKNOWN EVENT |
| `on_events` | Accepted: `onclick`, `onpointerenter`, `onpointerleave`, `on-x="1"`, `data-on="2"`; `.roc` and `.roc.map` goldens |
| gen.zig unit test "XS1: a name that is `on` and a letter ..." | html: `onClick`, `ONCLICK="go()"`, `oNerror={s}`, `ONCLICK\|shape`, an SVG `g` with `onClick`, `onclck` (Did you mean `onclick`), `onFoo`; dvui: `onClick`, `onKeyup`; macOS: `onClick`, `onkeydown`; the place of each message; the valid neighbours compile |
| schema.zig, lsp_analyze.zig unit tests; `tests/lsp/client.py` | html has 104 events, `isEvent("anything")` is false; the completion lists the directives, then the 104 events (the client checks the first 17 labels in order, and four of the new events) |

### XS1.3 Proof

| Step | Result |
|---|---|
| Every golden module of `tests/boink` made again with the new boink (`.tmp/xs1b/regen.sh`, `cp -rL`) | 66 modules, 0 diff lines |
| `boink emit` of every `.boink` of `examples/` | No error: no example has an `on` name in another case or an unknown event |
| Mutant: `checkEvents` returns at once (`on-mut.res`, `on-mut-goldens.res`) | Killed: `err_on_case` and `err_on_unknown` exit 0; the gen.zig unit test fails |

### XS1.4 Gates (each capped through `scripts/job.sh medium` or `JOB_TIER=medium`, one at a time; `.tmp/xs1b/on-<gate>.res`)

| Gate | Result |
|---|---|
| `zig build boink-test` | 287 PASS, 0 FAIL (the 3 new cases; `boink check` of every example passes) |
| `zig build boink-lsp-test` | pass, lsp 0 failed. The first run failed only on the old exact completion list in `tests/lsp/client.py` (`on-boink-lsp-test.first.res`); the client now checks the first 17 labels and four new events |
| ci `dvui-tpl` | pass |
| `zig build e2e-templates-1` (port from `free-port.sh 1 auto`) | passed 2, failed 0 |
| `zig build e2e-templates-2` (port from `free-port.sh 1 auto`) | passed 11, failed 0 |

No host code changed and the generated code of every golden is the same, so no wasm size changes; sizes were not measured.

### XS1.5 Attribute names and `style:` names

The template halves of XS1 (f) and (e), on `b08dec60` (after the engine halves, 6bcc6582: there a bad attribute name is dropped and a bad `style:` name is left out at run time; here both are compile errors). Evidence in `.tmp/xs1c/`.

| Rule | Decision |
|---|---|
| Attribute name | The HTML attribute-name grammar and the name rule agreed with 4f for the engine (XS1 (f)): no white space, no control character (below U+0020, and U+007F), none of `"`, `'`, `<`, `>`, `/`, `=`. boink adds `{` and `}`: it has no spread, shorthand or computed name. The parser already ends a name at white space, `=`, `>` and `/>`, so the check (`parse.zig` `checkAttrName`) looks for the others in every attribute name, also a directive's (`class:a{n}`) |
| Name in braces | `<p {v}>`, `<p {...v}>`, `{n}={v}`, `{@attach v}`: the error ATTRIBUTE NAME at the brace: "`{v}`: an attribute name is text, not an expression in braces. boink has no spread (`{...v}`), shorthand (`{v}`) or computed name (`{n}={v}`): write the name and the value, `title={v}`." Before, each compiled silently to a literal attribute name |
| Another bad character | `a"b`, `a'b`, `a<b`, `a/onclick`, `<img/src={v}>` (the name `/src`), a control character: ATTRIBUTE NAME at that character: "`a"b`: an attribute name has no `"`. HTML attribute names have no white space, control characters, ... and boink names no `{` or `}`: write the name in letters, digits, `-`, `_`, `:` and `.`." A control character is named as `U+0001` |
| `style:` name | One CSS property name: an ASCII letter, or `-` and a letter (a vendor prefix), then letters, digits and `-`; or a custom property, `--` and one or more letters, digits, `-`, `_` and non-ASCII characters (`--café`: a valid custom property is no compile error; the engine's style rule takes these bytes too) (`schema.zig` `isCssProperty`). Else the error STYLE at the name: "`style:color;background`: `color;background` is not a CSS property name. A `style:` name is one property ..."; with no name, "`style:` names no CSS property". `style:{n}={v}` is ATTRIBUTE NAME (the parser sees the brace first) |
| Where the style rule is | Schema data: the `style:` entry of `packages/html/boink.zon` has `names = .css_property` (new `Directive.names`, default `.any`); `gen.zig` `checkHoleName` runs from `checkMods` for every hole directive. This agrees with XS1 (e) (one value scanner, 97c1dbf): the name is fixed and checked at compile time, and the scanner sets only that one property from the value |

| Test | What |
|---|---|
| `err_attr_name` | Refused: `a"b={v}` beside a valid `title={v}` |
| `err_attr_spread` | Refused: `<p {v}>` |
| `err_style_name` | Refused: `style:color;background={c}` beside a valid `style:color` |
| `style_names` | Accepted: `style:color`, `style:background-color`, `style:-webkit-text-stroke`, `style:--gap`, `style:--café`; `.roc` and `.roc.map` goldens |
| gen.zig unit test "XS1: an attribute name in the HTML grammar ..." | Every form above with its place (`{v}`, `{...v}`, `{n}={v}`, `{@attach v}`, `a"b`, `a'b`, `a<b`, `a/onclick`, `/src`, U+0001, `class:a{n}`, `style:`, `style:color;background`, `style:café`, `style:color:red`, `style:-`, `style:--`, `style:1x`); the valid neighbours compile |

| Step | Result |
|---|---|
| Every golden made again with the new boink (`regen.res`, `regen-gold.diff`) | 122 modules (`.roc`, `.roc.map`, explain files) and 85 `messages.txt` goldens: 0 diff, except the new `style_names` module |
| The new goldens on the base `b08dec60` (`base.res`) | `err_attr_name`, `err_attr_spread`, `err_style_name` fail (exit 0, no error); `style_names` passes there too (it is the accepted case) |
| Mutant names: `checkAttrName` returns at once (`mut.res`) | Killed: `err_attr_name`, `err_attr_spread` exit 0; the unit test fails |
| Mutant style: `checkHoleName` returns at once (`mut.res`) | Killed: `err_style_name` exits 0; the unit test fails |

The land gates ran on the commit, each capped (`.tmp/xs1c/res/<gate>.res`): `zig build boink-test` (also `boink check` of every example), and the ci steps boink-lsp, dvui-tpl, spec-web, test-node, spec-dvui, spec-blitz-1 and -2, e2e-templates-1 and -2, sizes, l3-sets, e2e-web-1 to -7.

No host code and no Roc code changed (only boink and the `style:` entry of the schema it reads), so no app size changes (the ci step `sizes` compares every size with the record).
