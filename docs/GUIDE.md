# The Boink guide

The features of Boink beyond the first app, one section each: shared state, tasks, windowed lists, `{#await}`, `{#match}`, components and slots, and plugins. The basics (the model, handlers, the `.boink` template) are in the [tutorial](../tutorial/README.md); the deployment recipes are in [RECIPES.md](RECIPES.md); the design of each feature is in [TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md).

## Contents

- [Editors](#editors)
- [Shared state](#shared-state)
- [Tasks](#tasks)
- [Windowed lists](#windowed-lists)
- [Promises: `{#await}`](#promises-await)
- [Variants: `{#match}`](#variants-match)
- [Components: bindable props](#components-bindable-props)
- [Component children: slots](#component-children-slots)
- [Plugins](#plugins)
  - [The markdown plugin](#the-markdown-plugin)

## Editors

`boink lsp` is the language server of `.boink` files: diagnostics as you type, a `roc check` on save mapped to the `.boink` lines, completion, hover and go to definition ([docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md) 12.2). Each release has editor plugins of its own version:

- **VS Code**: `boink-vscode-VERSION.vsix` from the release (`code --install-extension boink-vscode-0.0.3.vsix`). Highlighting of HTML, Roc holes and scripts, blocks, directives and CSS; the language server; outline and folding. It runs `boink.path` when set, else the boink of its own release, downloaded once from the release and checked against its SHA-256 (`boink.version`: `"latest"` or a tag picks another), else `boink` on `PATH`. Source and settings: [editors/vscode](../editors/vscode/README.md).
- **Zed**: `editors/zed` (`zed: install dev extension`), with the tree-sitter grammar `editors/tree-sitter-boink`. It runs `lsp.boink.binary` when set, else `boink` on `PATH`, else the boink of its own release, downloaded once.

## Shared state

State that many components use lives in the `shared` field of the model. A composable is a module with a state type, actions and views typed on any model or part with its field in `shared`; components import it, and no parent passes it down (as Vue 3 composables). `Html.focus_shared` and `Html.each_shared` mount a component whose part is `Html.Shared(Local, Shared)`: its own state and the shared state. An `each_shared` list refreshes all its items when the shared state changes, after any write. Guide: [docs/BOINK_SHARED_STATE.md](BOINK_SHARED_STATE.md). Example: `examples/shared/` (composables `Auth.roc` and `Cart.roc`).

## Tasks

A handler can start an `Io` task: direct-style code that waits in place (JSPI, `WebAssembly.Suspending`) and changes the model with `io.write!`. In a browser without JSPI, an app with tasks does not start (`mount` rejects); an app without tasks needs no JSPI. `Html` has the same task handlers as `Dvui`, the DVUI platform's vocabulary, with the same types, so the code ports unchanged ([docs/dvui/CONCEPTS.md](dvui/CONCEPTS.md) explains tasks; [docs/gpu/DESIGN.md](gpu/DESIGN.md) 5.1 and 5.2 give the rules):

| Handler | Meaning |
|---|---|
| `on_click_run(pending, task!)` | A click writes `pending` at once, then starts `task!`, owned by the element's block (canceled when its `show` hides or its item is removed) |
| `on_click_latest(key, pending, task!)` | The same, and a new click cancels the running task under `key` first |
| `on_input_latest(key, pending, task!)` | Each input writes `pending` with the value and restarts the task: search as you type. An older response never overwrites a newer one |
| `on_submit_run(pending, task!)` | The submit of a `form` (no page load), with the value of its first text field |
| `task(name, task!)`, `effect(key, task!)`, `load(key, lens, load!)` | View nodes: a task that runs while the node is mounted, one restarted when `key(model)` changes (one template for all keys; it writes in the label scope around it), a `Remote` kept loaded |

```roc
search! : Str, Io(Model) => Try({}, [Canceled])
search! = |q, io| {
	hits =
		match Http.get("/search?q=${q}").send!(io, Http.as_text) {
			Ok(body) => body
			Err(Canceled) => return Err(Canceled)
			Err(_) => "error"
		}
	io.write!(|m| { ..m, hits })
	Ok({})
}

el("input", [on_input_latest("search", |q, m| { ..m, query: q, hits: "searching..." }, search!)], [])
```

A wait (`send!`, `sleep!`, `yield!`, `when!`) gives `Err(Canceled)` once the task is canceled, and the runtime aborts its fetch or timer; a canceled task's writes are dropped. `io.defer!` writes apply when the task ends, however it ends. A task that ends with another error is reported in `app.taskErrors`, `app.taskFailures` (with the task path) and the console. Stdin, files and processes are desktop-only (status 3). Example: `examples/search/app.roc`.

In a handler with a `Ctx`, a start mode says what happens when a task already runs under the same key. A key belongs to a key table: the one of the handler's `{#each}` item, or the top level's. `io.run!`, `io.latest!`, `io.first!` and `io.cancel!` do the same from a task, in the same table. On every platform (web, Blitz, DVUI, macOS):

| Start | When a task runs under `key` | Use |
|---|---|---|
| `ctx.run!(task!)` | (no key) | Fire and forget, owned by the handler's block |
| `ctx.latest!(key, task!)` | It is canceled, the new one starts: the newest wins | Search as you type, autosave, a restartable timer |
| `ctx.first!(key, task!)` | Nothing starts: the running one wins | A double submit, a second click on a button whose request is still out |
| `ctx.cancel!(key)` | It is canceled | A cancel button |

`ctx.root()` is the same `Ctx` with the app's root block as the owner of the tasks it starts and the root's key table for its keys: `ctx.root().run!(save!)`, `ctx.root().first!("logout", logout!)`, `ctx.root().cancel!("logout")`. Such a task is not canceled when its page, `{#if}` branch or item goes (save on leave, log out, analytics); it ends with the app. It still writes the part of its handler while that part is there; its first read or write of the part after the part went cancels it there, and that write is dropped (on every platform). The task's HTTP and other host calls do not depend on the part, so a save started this way finishes. In a template, `ctx.at(paths).first!(key, |io, w| ...)` starts a task with writers under `first!`, as `.latest!` does.

`pf.Task` (structured concurrency) and `pf.WebSocket` have the same API on the web, Blitz and DVUI platforms, so task code that uses them compiles for each:

```roc
import pf.Task
import pf.WebSocket

# Three requests at once; the first error cancels the others.
parts = Task.all!(io, [|c| Http.get("/a").send!(c, Http.as_text), |c| Http.get("/b").send!(c, Http.as_text), |c| Http.get("/c").send!(c, Http.as_text)])?

# A connection for the life of a scope: it closes when the scope returns.
Task.scope!(io, |s| {
	opened = WebSocket.connect!(s, { url: "/ws/chat" })?
	_ = opened.conn.send!(Text("hello"))
	opened.conn.receive!()
})
```

`spawn!`/`await!`, `all!`, `race!`, `timeout!` and `scope!` run children as JSPI tasks owned by the current scope: a scope ends by canceling the children that still run, waiting for them, closing its WebSockets and applying its defers. `fut.cancel!()` cancels one child (and the tasks it started) and leaves its siblings running; its `await!` then gives `Err(Canceled)`, and nothing happens to a child that ended. The browser's WebSocket has no Ping or Pong (`ping!`/`pong!` give `Network(...)`), accepts only close codes 1000 and 3000 to 4999 (a scope end closes with 1000 "scope ended"), sends no extra headers, and resolves a relative URL against the page. Examples: `examples/structured/app.roc`, `examples/sockets/app.roc`, `examples/chat/app.roc` (the task code of `examples/dvui/chat.roc`, unchanged).

Examples: `counter`, `todomvc/`, `shared/` (shared state with composables), `jsbench` (js-framework-benchmark), effects (`fetch`, `time`, `debounce`, `keyboard`, `ports`, `navigation`, `modal`, `upload`), `subs`, `hydrate/` (server render plus hydration), `search` (`Io` task handlers), `structured` (`pf.Task`), `sockets` and `chat` (`pf.WebSocket`), `await` (experimental JSPI tasks with `Await`).

## Windowed lists

A windowed list mounts only the rows in view of its scroll box, plus an overscan, between a top and a bottom spacer. Use it for long lists (10,000 rows and more). In a `.boink` template, add `window={win}` after the key of an `{#each}`:

```
<input bind:value={query} />
<div style="height: 240px; overflow-y: auto">
	{#each contacts.keep_if(|c| c.name.contains(query)) as c (c.id) window={win}}
		<div class="row" style="height: 24px" onclick={|_| sel = c.id}>{c.name}</div>
	{:else}
		<p>No contacts</p>
	{/each}
</div>
```

| Part | Rule |
|---|---|
| The window field | A model field (or field path) of type `Lift.Window`, one for each windowed list. Set it in `init!`: `Html.list_window(row_px, box_px)` on web, `Mac.list_window(rows)` on macOS, `Lift.window(row, height)` on DVUI |
| Place | The each is the only child of its scroll box. In a table (`div > table > tbody > {#each}`) the box is the `div` |
| A scroll | The box sends `scroll`; the generated handler writes only the window field (mode 4). The rows that stay keep their nodes, and their holes are not called |
| Focus | On web, the row that has the focus stays mounted while it is out of view |
| `keep_if` | `{#each xs.keep_if(f) ...}`: the window counts the kept items. Each spacer and keys hole runs the filter once over the list, so a scroll costs 4 passes over the list on web and 3 on macOS (214 us for each scroll event at 10,000 rows with a `contains` filter, native) |
| Rows | Give the rows one height and set `row` to it. With other heights the spacers are approximate |
| Transitions | A scroll plays no intro, outro or FLIP. After a model write, the rows that stay mounted slide to their new places when the row has `animate:flip` (`Html.animate` in L3). A row that a model write pushes out of the window or pulls into it, and that stays in the list, plays no outro or intro; a row inserted or removed inside the window plays its intro or outro, local or `\|global`. On macOS a row of a `list` takes the table row kinds, `in:row_fade`, `row_slide` (a direction) and `in:row_gap`, which the table plays with `insertRows` and `removeRows` and its own row animation; a layer kind on such a row is a boink error that names the row kind, and FLIP is not on rows. A stack whose `{#if}` branch changes takes `transition:swap={{ kind: Push(Left) }}` (or `Fade`, `MoveIn(edge)`, `Reveal(edge)`; `duration`, 250 ms by default): the old children go and the new come as one `CATransition` on the stack's layer, a fade under Reduce Motion unless `\|always`. A child of a `<vstack>` or `<hstack>` takes `in:disclose` and `out:disclose` (`duration`, 250 ms by default): the stack opens and closes its place with its layout animated, so the neighbours move, and the child shows and goes at once under Reduce Motion unless `\|always`; `slide` scales the layer and keeps the place. `fly`, `slide`, `scale` and `between` take `timing: Spring({ mass, stiffness, damping })` for a `CASpringAnimation`, which lasts its settling time. The known differences (docs/ANIMATION_DESIGN.md 4.7): a row moved from or to a far place, a sort, and some mixed batches at an edge play as new or removed rows |
| Not in version 1 | `select=` with `window=` (read the selection as an outer field), a windowed each in a component or in another `{#each}`, an index with `keep_if` |

| Target | Window mode | What it mounts | Who writes the window |
|---|---|---|---|
| html | `lift` | the rows in view and an overscan, between `div` spacers (`tr` in a table), sizes in px; fillers keep the row stripe | the scroll handler on the box, the focus handlers on the row |
| macos | `lift` | the rows in view and an overscan, between `list-gap` elements with a row count (no px, no fillers, no focus handlers) | the scroll handler on the `list` |
| dvui | `host` | every row: a plain keyed each that the DVUI host culls when it draws (in a `scroll`, 64 rows and more) | nothing: the field keeps its value from `init!` |

| Error | When |
|---|---|
| `EACH` | `window={}` is empty or not closed, or a second `window=` |
| `WINDOW` | the path is not a model field path; the each is in a component or in another `{#each}`; `select=` with `window=` |
| `WINDOW TYPE` | the script declares the field type and it is not a window type (`Lift.Window`, `Html.ListWindow`, `Mac.ListWindow`) |
| `WINDOW PLACE` | the each is not the only child of its parent, or the parent is not an allowed scroll box (macOS: a `list`; DVUI: a `scroll`, `column` or `row`) |
| `WINDOW ITEM ROOT` | on web, the item is not one element (it gets the focus handlers) |

Examples: `examples/contacts_tpl` (10,000 contacts, a search filter, a selection and a detail pane; `examples/macos/contacts_tpl` is the macOS twin), `examples/window_tpl` (100,000 rows). The L3 form is `Html.each_window` (`Mac.each_window` on macOS). Design and rules: [docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md) 5.13.

## Promises: `{#await}`

An await block shows a pending part while a task runs, then the part for its result. In a `.boink` template, write the task after `{#await`, and the parts after `{:then}` and `{:catch}` (from `examples/search_tpl`):

```
{#await |io| search!(query, retry, io)}
	<p>Searching {query}</p>
{:then hits}
	<p>{hits}</p>
{:catch err}
	<p>{Str.inspect(err)}</p>
	<button onclick={|_| retry = retry + 1}>Retry</button>
{/await}
```

| Part | Rule |
|---|---|
| The task | `\|io\| ...` of type `Io({}) => Try(v, [Canceled, ..e])`. It reads its inputs when it starts (the model, and in an `{#each}` item the item), and it cannot write the model |
| The parts | The text before `{:then}` is the pending part. `{:then v}` shows for `Ok(v)`, `{:catch e}` for any `Err(e)` but `Canceled`. Each part may be empty or left out. `v` and `e` are constants in their part |
| The short form | `{#await t then v}...{/await}`: no pending part |
| The key | By default, the model fields that the task reads. A write to one of them cancels the running task, shows the pending part again and starts a new task. `key={e}` (a `Str`) sets the key: `{#await t key={"${id}/${retry}"}}` |
| Cancel | A new key, a hidden `{#if}` branch or a removed `{#each}` item cancels the task and its `io.run!` children. A canceled task settles nothing. This cancel, not the render law, guards against a stale settle |
| The settle | The host replaces the pending part with the settled part, and calls only the holes of that part |
| Sets of a settled part | A write calls only the holes of a settled part that read the field it writes: boink writes the read and write labels into the part's view (AW5) |
| Retry | Read a counter in the task or in `key=`, and increment it in `{:catch}` (as above) |

| Limit | Plan row |
|---|---|
| In a settled part, the attribute holes of one element share one read set (the union). Each text hole has its own set, and a handler its write set (AW5) | - |
| The parts of an L3 `Html.await` read all, unless the app puts a `Lift.scope` in the part | - |
| An `{#each}` over a part value (`{:then hits}`, `{#each hits as h (h.id)}`) is read-only: a write to the item, `bind:`, `select=` and a handler with a `Ctx` parameter in the item are the error `AWAIT EACH` (AW6.4) | - |
| In a component on html (AW6.3, `examples/comps_tpl`) and on DVUI (AW6.3d, `examples/dvui_tpl/cards`): the task may read the component's state and props, and each use starts its own task. A component's parts read all: the label scope of the use's place gives their labels | AW6 |
| A task that reads an `{#each}` item works in the op list (AW6.2), in an `{:then}` or `{:catch}` part (AW9.2, `examples/rows_tpl`) and on DVUI (AW9.3); not in macOS templates (`AWAIT TARGET`). DVUI templates have it (AW6.1a, [docs/dvui/TEMPLATES.md](dvui/TEMPLATES.md)) | AW6 |

The L3 form is `Html.await(key, task!, pending, then, catch)` (`View.await`). Examples: `examples/search_tpl` (template), `examples/settles/app.roc` (L3). Design and rules: [docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md#43-blocks-and-directives) 4.3, [docs/BOINK_TASK_WRITES.md](BOINK_TASK_WRITES.md#4-promises-in-templates-await) 4, results [AW2](BOINK_TASK_WRITES.md#aw2-result-the-await-block-in-the-engine-and-the-hosts) and [AW3](BOINK_TASK_WRITES.md#aw3-result-await-in-boink). Plan rows: [docs/BOINK_CONSOLIDATE.md](BOINK_CONSOLIDATE.md) AW5, AW6.

## Variants: `{#match}`

A match block shows one case for each tag of a tag union. In a `.boink` template, write the value after `{#match`, and each case after `{:case}`. The pattern is a Roc pattern (from `examples/match_tpl`):

```
{#match st}
	{:case Loading}
		<p>loading</p>
	{:case Loaded(title, rows)}
		<h1>{title}</h1>
		<input bind:value={title} />
		{#each rows as row (row.id)}
			<li><input type="checkbox" bind:checked={row.done} />{row.label}</li>
		{/each}
	{:case Failed(msg)}
		<p>{msg}</p>
{/match}
```

| Part | Rule |
|---|---|
| The cases | `{:case P}` or `{:case P if c}`. `P` is a Roc pattern: a tag with its arguments, `_`, or `A \| B`. The first case that matches shows. The match must cover every tag: Roc reports a missing tag (`non exhaustive match`) at the `{#match}`, and a case that can never match (`redundant pattern`, a warning) at its `{:case}` |
| The payload names | A name in a pattern is in scope in the guard and the body of its case. A hole reads it. When the case changes, the host mounts the new case. A write that keeps the case mounts nothing: a payload write (`title = ...` in the case) calls only the holes that read that payload |
| Writes | A name bound directly as a tag argument of a match on a model path (`title` and `rows` in `{:case Loaded(title, rows)}`) is writable: a handler, `bind:` and the items of an `{#each}` over it write into the tag. Another name (in an or-pattern, an `as` name, a record or list pattern, a match on an expression) is read-only: a write is the error `MATCH WRITE` |
| Items | An `{#each}` over a payload keeps its keys. A write to one item calls the holes of that item only, and no key hole |
| A `Ctx` parameter (`\|_, ctx\|`) | Not in a handler of an item of an `{#each}` over a payload (`MATCH EACH`). Use it in a handler outside that `{#each}` |
| Errors | `MATCH` (no value, content before the first `{:case}`, a part other than `{:case}`, a case with no pattern), `MATCH ELSE` (`{:else}` in a match: write `{:case _}`), `MATCH WRITE`, `MATCH EACH`, `NAME CLASH` (a payload name with the name of a field or of a template name) |

The targets: html (web and Blitz), DVUI and macOS. Design and rules: [docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md) 4.

## Components: bindable props

A component is a `.boink` file with `<script lang="roc" component>`. It declares its bindable props in `Binds` and its value props in `Props`:

```
<script lang="roc" component>
Binds : { count : I64, step : I64 }
Props : { label : Str }
</script>

<b>{label}: {count}</b><button onclick={|_| count = count + step}>+</button>
```

A use binds each bindable prop to a path of its own state with `bind:name={path}`, and gives each value prop a value:

```
<Counter bind:count={total.count} bind:step={total.step} label="Total" />
{#each items as item (item.id)}<Counter bind:count={item.n} bind:step={step} label={item.name} />{/each}
```

| Part | Rule |
|---|---|
| A bind | A path: a field of the model or of an item, with fields after it. The component reads and writes it by its name. Each bind can come from a different place |
| A record bind | A component that works on a record as a whole takes one bind of the record type (`Binds : { c : Counted }`, `<Card bind:c={a} />`) |
| Types | A parent that stores the bound fields together can use the type `Counter.Binds` for them |
| Writes | A write in the component calls only the holes that read the path of that bind, also in a component in a component and in slot content |
| Errors (`COMPONENT PROP`) | A `bind:` that is not in `Binds`, a value prop given with `bind:`, a bindable prop given as a value, and a bindable prop that the use does not bind. A bind of the wrong type is roc's type error, at the tag of the use |

## Component children: slots

A use of a component can give it content. The component shows the content in its slots. In the component, `{@render name()}` is the slot `name`: a required slot, so every use gives it content. `{#render name()}{:else}...{/render}` is an optional slot with a fallback. At the use, the markup between the tags is the slot `children`, and a `{#snippet name()}` between the tags is the slot `name`.

`Card.boink` (a component):

```
<section class="card">
	<h2>{#render header()}{:else}<b>{title}</b>{/render}</h2>
	{#if open}{@render children()}{/if}
</section>
```

A use of it:

```
<Card bind:open={card.open} title="Tasks">
	{#snippet header()}<i>{name}</i>{/snippet}
	<div><button onclick={|_| n = n + 1}>+</button> {n}</div>
</Card>
```

A slot can take arguments. The component gives them in the render, and the snippet at the use takes them as parameters:

```
<!-- Items.boink -->
<ul>{#each items as it (it.id)}<li>{@render row(it)}</li>{/each}</ul>

<!-- a use -->
<Items bind:items={list}>
	{#snippet row(item)}<b>{item.name}</b> {n}{/snippet}
</Items>
```

| Part | Rule |
|---|---|
| Names in content | Content uses the names of the template that writes it: its fields, its `{#each}` items and constants around the use, and the parameters of its snippet. The fields and props of the component are not in scope. A handler in content writes the fields of the template that writes it |
| `children` | The markup between the tags of the use that is not a `{#snippet}`. With arguments, write it as `{#snippet children(x)}` |
| A named slot | `{#snippet name(params)}...{/snippet}` between the tags. Each slot is given one time at most |
| A required slot | `{@render name()}` in the component. A use that gives no content for it is an error at the use |
| A fallback | `{#render name()}{:else}fallback{/render}` in the component makes `name` optional: the `{:else}` part is shown when the use gives no content for `name`, as in `{#each}`. The body before `{:else}` is empty. This is not content passed to the slot: it is the fallback |
| Arguments | `{@render row(it)}` gives arguments, and `{#snippet row(item)}` takes them. Each render of a slot gives the same number of arguments. An argument is read-only in content. Content can run an `{#each}` over a list in an argument |
| Where a slot can be | Among the children of an element, or as the whole body of a block (`{#if}`, `{:case}`, an `{#each}` item). As the whole body of a block the content must be one element or block. A slot that the component forwards as a root of such content of another component takes one element or block too. A component can render a slot more than one time, also in its `{#each}` |
| Forwarding | `{@render children()}` in the content of another use gives the slot of this component to that component |
| Component uses in content | Content can hold uses of components, with content of their own |
| What a write calls | A hole in content reads what it reads next to the use. A hole that reads a slot argument reads the state of the use and what the props of the use read. In the component, an `{#each}` around a slot render refreshes all its items on each write that reaches it |
| Errors (`SLOT`) | At a use: a `{#snippet}` or content for a slot that the component does not have, a slot given two times, a snippet whose number of parameters is not the number of arguments, and more than one root where the slot is the whole body of a block. In content: a write of a slot argument (also `bind:`), and `select=` or `window=` on an `{#each}` over a slot argument. In the component: a different number of arguments in two renders of one slot, a slot render that is not a call (`{@render name}`), and a slot in a part of an `{#await}` |

The targets: html (web and Blitz), DVUI and macOS. In an editor, the language server gives the type and the source of a slot argument on hover (the component's argument, when it is a path), and goes from the name of a `{#snippet}` at a use to the render of the slot in the component. Examples: `examples/slots_tpl`, `examples/slots_nested_tpl` (forwarding and nested uses), `examples/slots_args_tpl` (arguments). Design and rules: [docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md) 4.6.

## Plugins

A plugin lets an app use a source format that boink does not read itself (markdown, a data file), or make a module that has no file (a route table). The plugin gives boink template text, and boink compiles it as a `.boink` file. Errors in that text, and roc's errors in its holes, are told at the plugin's source file and line.

An app declares its plugins in `Build.roc`, next to `app.roc`. It is a small Roc app on the boink plugin platform, so roc checks the options of each plugin:

```roc
app [build] {
	pf: platform "../../platforms/plugin/main.roc",
	plugin: "../../packages/plugin/main.roc",
	upper: "plugins/upper/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import upper.Upper

build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(Upper.plugin, { prefix: "made by upper", strict: Bool.True }),
		Exe({ name: "banner", path: "tools/banner", sha256: "...", options: [Str("banner", "hello")] }),
	],
}
```

`Build` has two optional fields: `plugins` (none by default) and `web`, what a web build writes (below).

`Build.roc` can also name the plugin platform and the `BoinkPlugin` package by their release URLs, `roc-boink-plugin` and `roc-boink-plugin-api` in the release's `urls.txt` (Linux x64). A plugin package then names the same `roc-boink-plugin-api` URL. The plugin platform's target is x64musl: its host has no C library, so roc links the plugin runner as one static executable that runs on any x86_64 Linux.

| Kind | What it is | What it can do |
|---|---|---|
| Roc plugin (`BoinkPlugin.use`) | A Roc package that exports a `Plugin(opts, st)` record: `configure`, and the optional hooks `transform`, `load` and `update` | Only compute. Its hooks are pure, so it cannot read files, use the network or start processes. boink gives it the bytes it needs |
| Exe plugin (`Exe`) | Any program of the project that reads and writes one JSON object per line | What the user can do. boink runs it only when its file has the pinned `sha256`, in `.boink/<app>/`, with only `PATH` and `BOINK_*` in its environment. An Exe plugin has the trust of a build dependency |

| Command | Effect |
|---|---|
| `boink build app.roc` (also `check`, `test`, `run`, `dev`) | Builds the plugin runner from `Build.roc` when it changed, then runs the plugins before the templates. Outputs are cached under `.boink/<app>/plugins/` |
| `boink plugin pin app.roc` | Writes the `sha256` of each Exe plugin's file into `Build.roc` |
| `boink build --no-plugins app.roc` | Runs no plugin; a file that a plugin claims is an error |
| `boink build --verify-plugins app.roc` | Runs each plugin two times and fails when the outputs differ |
| `boink explain --app=app.roc Post.md` (also `emit`) | The explain report (or the module) of a file that a plugin claims, each row at its line in `Post.md` |

In `boink dev`, a prose edit in a file that a plugin claims is a markup swap with no build, as for a `.boink` file. So is a markup change of a virtual module, when a file that its `load` named in `deps` changes. A change of `Build.roc` or of a plugin's code makes a new runner. In the editor, `boink lsp` gives the diagnostics of a file that a plugin claims as you type: the plugin's errors and boink's errors, at the line and column of that file, from the buffer and not from the saved file. On save, it also gives roc's errors in the file's holes. Hover and go to definition work in a hole of that file, at its lines: hover gives the type of a name, and definition goes to its place in the script. When the plugin runner is not built yet, the file shows one note while the runner builds in the background; typing does not wait for it. Example: `examples/plugin_tpl` (the Roc plugin `Upper` for `.up` files). How to write a plugin: [docs/RECIPES.md](RECIPES.md) "Plugins". Rules: [docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md) 5.9a.

### What a web build writes

The `web` field of `Build` says where a web build goes and under which URL path the app is served. `Web` is a builder, and every call is optional:

```roc
build : Build
build = Build.{ web: Web.site("dist").base("/docs") }
```

| Call | Meaning |
|---|---|
| `Web.site(dir)` | A site: a directory, relative to the app directory. The default is `Web.site("dist")` |
| `Web.single(file)` | One HTML file, relative to the app directory |
| `.base("/docs")` | The URL path the app is served under, `/` by default. It starts with `/` and does not end with `/` (`/` itself is fine); no `?`, `#` or `..` (`WEB BASE`) |
| `.urls(Hash)` | Hash URLs (`#/posts/3`) instead of history URLs (`Path`, the default). A base is not used with `Hash` (`WEB BASE HASH`, a warning: the base is ignored) |

An output path outside the app directory, the app directory itself, or inside `.boink`, `www` or `routes` is `WEB PATH`. An app with no `Build.roc` gets `Web.site("dist")` at base `/`. boink asks the runner of `Build.roc` for the value (the request `web`, after `configure`); the other platforms (Blitz, DVUI, macOS) build bundles and ignore `web`.

### The site of a web build

`boink build app.roc` of a web app (without `--output`) builds the wasm (`--target=wasm32`, `--wasm-stack-size=1048576` and `--opt=size` unless you give them) and writes a site into the directory of `Web.site`, with one summary line (`site: dist/ (index.html, 3 static pages, 404.html)`). Any static host serves it:

| File | What it is |
|---|---|
| `index.html`, `404.html` | The shell: your `www/index.html` (boink adds its tags before `</head>`; it needs one `id="app"` element and no script of its own: WEB SHELL otherwise), or boink's own with `<title>` the app name and a link for each top-level `www/*.css`. `404.html` has the same bytes, for a URL that no file has |
| `about.html` and `about/index.html` | The same shell, once for each static route of `routes/` (`about/`, `(auth)/login/`, `[[lang]]/docs/` without its value, `posts/[...rest]/` without a rest), so a host that serves `/about` from `about.html` and one that serves it from `about/index.html` both find it. A route with a parameter has no file: its URLs are answered by the host's fallback (`404.html`), and the router shows the page. With `.urls(Hash)` there is only `index.html` |
| `_boink/boot.js` | The boot boink writes, the one stable name: it mounts the app and names the hashed files (the flags are the URL less the base, and the history index; an `id="boink-flags"` element of a server-rendered page wins and hydrates) |
| `_boink/runtime.<hash>.js`, `app.<hash>.wasm`, `router.<hash>.js` | The runtime, the wasm and the add-ons. The name has the first 8 hex digits of the SHA-256 of the content, so a deploy never mixes an old runtime with a new wasm: serve `_boink/*` as immutable and the rest with revalidation |
| everything in `www/` | Copied as it is, subdirectories included; dot files are not copied. A file that has a shell's path (`www/about.html`, `www/404.html`) is WEB CLASH, and `www/_boink/` is WEB PATH |

The shells carry `<meta http-equiv="Content-Security-Policy" content="script-src 'self' 'wasm-unsafe-eval'; ...">` (not when your `www/index.html` has its own), and preload the runtime and the wasm. An app with no `routes/` at base `/` has relative URLs (`_boink/boot.js`), so the site works under any path; a routed app, or a base, has absolute URLs with the base, because one shell answers `/docs/posts/7` and `/docs/about`. The storage prefix is `<base>:`, the same for every build. The paths of the last build are in `.boink/<app>/site-manifest`: the next build removes exactly those, and no file of yours in the directory. `boink site --wasm=app.wasm app.roc` writes the site of a wasm that was built already (`boink build --output=x.wasm` writes the wasm only, as before).

#### Host configs

A static host answers a URL by a file. The static routes have their files; a URL of a route with a parameter (`/posts/7`, `/fr/guide`) has none, so boink also writes what each host needs to answer it with the shell and status 200, and leaves every other URL on `404.html` with status 404 (the router shows the not-found page). A route like `posts/[...rest]` rewrites `/posts/*`; the root `[...path]` has no rule, so unknown URLs stay 404. With `.urls(Hash)` there is no rewrite rule: one `index.html` answers every route.

Read from the deployed directory, so written into the site:

| File | Host | What it has |
|---|---|---|
| `_redirects` | Netlify, Cloudflare Pages, GitLab Pages | one `200` rewrite to the base per route with a parameter (`/docs/posts/:id  /docs/  200`); only where no file matches. Not written when there is no rule and the app has none |
| `_headers` | Netlify, Cloudflare Pages | the hashed files of `_boink/` immutable (`max-age=31536000`), `boot.js` and the shells `no-cache` |
| `staticwebapp.config.json` | Azure Static Web Apps | `routes` (`boot.js`, `_boink/*`, a rewrite to `index.html` for the static words before the first parameter and `/*`), `404` override. Azure wildcards come last, so `[[lang]]/guide` has no rule there: the summary names it and its URLs get 404 |
| `.htaccess` | Apache with `AllowOverride` | `ErrorDocument 404`, `/about` as `about.html`, one rewrite per route with a parameter (each with `RewriteCond ... !-f` and `!-d`: a file is never shadowed), caching |
| `.nojekyll` | GitHub Pages | keeps `_boink/` (Jekyll drops `_` directories). GitHub Pages has no rewrites: a URL with a parameter gets `404.html` (status 404), and the app still renders the page |

Read from the project, so written to `.boink/<app>/hosts/` for you to merge (boink writes nothing next to your sources): `vercel.json` (`rewrites`, `headers`, `cleanUrls`), `firebase.json` (`hosting` with `rewrites` by `regex`; `public` is the site directory), `nginx.conf` (`location` blocks for the `server`) and `Caddyfile` (a matcher, `rewrite`, `handle_errors`). Each says where its lines go. The build summary names every file:

```
site: dist/ (index.html, 6 static pages, 404.html; 200 rewrites for posts/[...rest], users/[id=U64])
hosts: dist/_redirects, dist/_headers, dist/staticwebapp.config.json, dist/.htaccess, dist/.nojekyll
merge: .boink/app/hosts/{vercel.json,firebase.json,nginx.conf,Caddyfile} (see RECIPES "Deploy a site")
```

With a base other than `/`, every pattern carries it and the summary adds `note: base /docs: move _redirects and _headers to the published root` (Netlify, Cloudflare and Vercel publish a directory at the domain root). The type of a parameter is not checked by a host: `/posts/abc` gets 200 and the router's not-found page.

A file of `www/` with the name of a host config (`www/_redirects`, `www/.htaccess`, ...) is WEB CLASH: one of the two rule sets would silently win. Put your own rules in `www/hosts/<name>` (`_redirects`, `_headers`, `.htaccess` or `staticwebapp.config.json`): boink writes them before its own rules (the JSON is merged, your `routes` first, your `responseOverrides` winning). Any other file in `www/hosts/`, or a JSON that does not parse, is WEB HOSTS.

### The markdown plugin

The markdown plugin (`plugins/markdown`, a Roc plugin) makes each `.md` file of an app a template. Add it to `Build.roc`:

```roc
md: "../../plugins/markdown/main.roc",
```

```roc
build = Build.{ plugins: [BoinkPlugin.use(Markdown.plugin, { holes: Bool.True })] }
```

| Item | Rule |
|---|---|
| Markdown | CommonMark 0.31.2, and the GFM pipe tables (alignment, `\|` for a pipe in a cell). All the blocks go in one `<article>` |
| Holes (`holes: Bool.True`) | `{expr}` in prose, in a link and in a tag is a boink hole. A line that starts with `{#`, `{:`, `{/` or `{@` is a block line (`{#if}`, `{#each}`). `\{` is a brace in the text |
| HTML and scripts | Inline and block HTML go into the template. `<script lang="roc">` and `<script module lang="roc">` go into the template as they are |
| A page with no instance script | A component with `Binds : {}`. A parent uses it as `<Intro />` |
| Front matter | A YAML subset between two `---` lines at the start of the file. It becomes the record `meta` of the module (`Intro.meta.title`); the table is in `plugins/markdown/Front.roc` |
| Heading ids | The slug of the heading's text (lower case, `-` for a space, no other punctuation); a slug used before gets `-1`, `-2`. `# Title {#name}` sets the id |
| Code blocks | `<pre><code class="language-roc">`, with no highlight |
| Errors | The plugin's errors (FRONT MATTER, UNCLOSED HOLE), boink's errors and roc's errors in a hole or in a front matter field are told at the line and column of the `.md` file |

The front matter subset:

| Form | Type of the field |
|---|---|
| `title: Guide`, `title: "Guide"`, `title: 'Guide'` | `Str` |
| `draft: true`, `draft: false` | `Bool` |
| `order: 12`, `order: -3` | `I64` |
| `weight: 1.5` | `Dec` |
| `tags: [a, "b c"]`, or `tags:` and then one `- a` line for each item | `List(Str)` |

A key is a lower-case Roc name. Blank lines and `#` comments are allowed. Any other form (a nested map, `null`, a block scalar, an anchor) is the error FRONT MATTER at its line. Example: `examples/docs_md`. Recipe: [docs/RECIPES.md](RECIPES.md) "Markdown pages".
