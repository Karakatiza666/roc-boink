# The Boink guide

The features of Boink beyond the first app, one section each: shared state, tasks, HTTP, storage, forms, routing, events, animation, edit statements for lists, reducers, lazy lists, `{#await}`, `{#match}`, components and slots, imports by path, and plugins. The basics (the model, handlers, the `.boink` template) are in the [tutorial](../tutorial/README.md); the deployment recipes are in [RECIPES.md](RECIPES.md); the design of each feature is in [TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md).

## Contents

- [Install](#install)
- [Editors](#editors)
- [Script blocks: what is public](#script-blocks-what-is-public)
- [One folder for several platforms](#one-folder-for-several-platforms)
- [Imports by path](#imports-by-path)
- [Shared state](#shared-state)
- [Tasks](#tasks)
- [Effects: `<boink:effect>`](#effects-boinkeffect)
- [JS effects](#js-effects)
- [GPU compute and workers](#gpu-compute-and-workers)
- [The licenses of an app](#the-licenses-of-an-app)
- [Games with rocconstein](#games-with-rocconstein)
- [HTTP](#http)
- [Loads and the cache](#loads-and-the-cache)
- [Storage](#storage)
- [Forms](#forms)
- [Routing](#routing)
- [Events](#events)
- [Animation](#animation)
- [Writing lists: edit statements](#writing-lists-edit-statements)
- [Reducers: a write through a script function](#reducers-a-write-through-a-script-function)
- [Lazy lists](#lazy-lists)
- [Promises: `{#await}`](#promises-await)
- [Busy and progress: `<progress>` on a phone](#busy-and-progress-progress-on-a-phone)
- [Lists of any value: `{#each}` over `iter`](#lists-of-any-value-each-over-iter)
- [Variants: `{#match}`](#variants-match)
- [Components: bindable props](#components-bindable-props)
- [Snippets: typed parameters and recursive snippets](#snippets-typed-parameters-and-recursive-snippets)
- [A tree that changes](#a-tree-that-changes)
- [Component children: slots](#component-children-slots)
- [JavaScript components](#javascript-components)
- [Share components in a package](#share-components-in-a-package)
- [A view built from data: `{@render e}`](#a-view-built-from-data-render-e)
- [Share, copy, haptics and the app state on a phone](#share-copy-haptics-and-the-app-state-on-a-phone)
- [Launch screen and icon of a phone app](#launch-screen-and-icon-of-a-phone-app)
- [The limits of memory and time](#the-limits-of-memory-and-time)
- [Run a web app in dev mode](#run-a-web-app-in-dev-mode)
- [Run a full-stack app in dev mode](#run-a-full-stack-app-in-dev-mode)
- [Many apps in one project](#many-apps-in-one-project)
- [Run a DVUI app in dev mode](#run-a-dvui-app-in-dev-mode)
- [Run a phone app in dev mode](#run-a-phone-app-in-dev-mode)
- [Test an app](#test-an-app)
- [A macOS app bundle](#a-macos-app-bundle)
- [An iOS app](#an-ios-app)
- [Ship a phone app to a store](#ship-a-phone-app-to-a-store)
- [Limits of the engine: rows and block handles](#limits-of-the-engine-rows-and-block-handles)
- [The markdown package](#the-markdown-package)
- [Plugins](#plugins)
  - [Files and modules from bytes](#files-and-modules-from-bytes)
  - [The markdown plugin](#the-markdown-plugin)

## Install

Install boink with Talon 0.0.5 or later: `tln tool install Karakatiza666/roc-boink/boink@0.0.9 --roc pinned`. The flag makes Talon build boink with the Roc nightly that the release pins; without it, Talon can use another installed compiler.

## Editors

`boink lsp` is the language server of `.boink` files: diagnostics as you type, a `roc check` on save mapped to the `.boink` lines, completion, hover and go to definition ([docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md) 12.2). On a target with native elements (macOS, DVUI, Android, iOS), completion in a start tag offers the attributes of that element (`<column ` offers `spacing`, `padding` and `pose`), then the attributes of every element. Each release has editor plugins of its own version:

- **VS Code**: `boink-vscode-VERSION.vsix` from the release (`code --install-extension boink-vscode-0.0.9.vsix`). Highlighting of HTML, Roc holes and scripts, blocks, directives and CSS; the language server; outline and folding. It runs `boink.path` when set, else the boink of its own release, downloaded once from the release and checked against its SHA-256 (`boink.version`: `"latest"` or a tag picks another), else `boink` on `PATH`. Source and settings: [editors/vscode](../editors/vscode/README.md).
- **Zed**: `editors/zed` (`zed: install dev extension`), with the tree-sitter grammar `editors/tree-sitter-boink`. It runs `lsp.boink.binary` when set, else `boink` on `PATH`, else the boink of its own release, downloaded once.

## Script blocks: what is public

A template has at most two script blocks. They differ in one thing: what other files can use.

| Block | What it holds | Other files |
|---|---|---|
| `<script lang="roc">` | Imports, types, constants, functions, loads | See only the names that boink knows (below) |
| `<script public lang="roc">` | Definitions and types of your own that another file uses | See all of them, as `Card.empty` and `Card.Counted` |

Most templates need only the `<script>`. You can indent its body, with the same tabs or spaces before each definition.

### The names that boink knows

boink, or the code that it writes, reads some names from outside a template. Write them in the `<script>`: they are public with no other word.

| File | Values | Types |
|---|---|---|
| App template | `init!` | `Model` (or the name in `model="Name"`) |
| Component (`<script component>`) | none | `Props`, `Binds` |
| Page (`routes/.../Page.boink`) | `init`, `guard`, `screen`, `pages` ([Static export](#static-export)) | `Model` |
| Root layout (`routes/Layout.boink`) | `init`, `guard`, `tabs` | `Model` |
| Other layout | `init`, `guard` | `Model` |

A name is known only in the kind of file that the table gives. For example, `init!` in a component is a private name. The language server completes the known names and shows them on hover, and `boink explain` has a `public` row for each one that a `<script>` defines.

A known type goes in the `<script>`, because boink reads its fields there. In `<script public>` it is an error.

### Your own exports

A function, a constant or a type that another file uses goes in `<script public>`. For example, `Card.boink`:

```
<script lang="roc" component>
Binds : { c : Counted }
</script>

<script public lang="roc">
Counted : { count : U64, note : Str }

empty : Counted
empty = { count: 0, note: "" }
</script>

<p>{c.count} {c.note}</p>
```

The app template uses both names:

```
<script lang="roc">
import core.Ctx
import Card

Model : { a : Card.Counted }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { a: Card.empty }
</script>

<main><Card bind:c={a} /></main>
```

In its own file, each block and the markup use the names of the other block with no module name, as `Counted` in `Binds` above.

| Rule | What happens |
|---|---|
| One name in `<script>` and in `<script public>` | The error NAME CLASH: rename or remove one |
| `component` on the tag of a `<script public>` | An error: `component` goes on the `<script>`, so a component with exports has two blocks |
| Another file uses a name of your `<script>` | Roc's error, with a hint that says to move the name to `<script public>` |
| A load (`user = users.at(id).from(get_user!)`) in `<script public>` | The error LOAD EXPORT: a load is private to its file. Move it to the `<script>` |
| Another file, also a `.roc` file, names a load | The error LOAD EXPORT. Read the cache of the load with `.at(..)`, declare a load on it there, or export a function of its state from `<script public>`: `user_state = \|m\| user(m)` |

A function with a `!` in the `<script>` can be called from another file today (Roc nightly 12-28, [roc#14323](https://github.com/roc-lang/roc/issues/14323)). Do not rely on it: a later Roc may refuse it. Put an effect that another file uses in `<script public>`.

### Private types

A type of the `<script>` is private, but for `Model` (or the name in `model="Name"`), `Props` and `Binds`. A public type or value can still use a private type. Another file can then work with the value, and cannot write the name of the type.

| With a private type, another file can | It cannot |
|---|---|
| Read the fields of a value, and build a new record for it | Write the name of the type, as in `t : Page.Todo` |
| Call a method of the value, and pass the value on | |

To let another file name the type, move it to `<script public>`.

### A name that looks like a known name

A misspelled known name is a private definition that does nothing: a page with `gaurd` has no guard. boink gives the warning NEAR NAME.

| Case | Message |
|---|---|
| Nothing uses a definition that is one letter from a known name of this file, and the known name is not defined | ``Nothing uses `gaurd`. Is it `guard`, a name that boink reads here?`` |
| Nothing uses a definition with a known name of another kind of file, such as `tabs` in a layout that is not the root | ``Nothing uses `tabs`, and boink does not read it in this kind of file.`` |
| A known name comes from an import and nothing uses it | ``` `guard` is imported, so it is not public in this file: write `guard = Auth.guard`. ``` |

A misspelled known type, such as `Modle` or `Prop`, adds a line to the error that it causes.

To turn off the warning, rename the definition or use it.

| Where | What NEAR NAME does |
|---|---|
| `boink check` | Exit code 2 when Roc has no error. Other boink warnings keep exit code 0 |
| `boink build`, `boink run`, `boink dev` | Show the warning and go on |
| The editor | Always shows it for a private definition. It may leave it out for a definition of `<script public>`: `boink check` decides |

The `<script public>` definitions of a package get no NEAR NAME: the users of the package can read them.

### Move an app from `<script module>`

`<script public>` was `<script module>` before. The old word is the error SCRIPT. In the text of a plugin, the error names the plugin, which must write `<script public>`. For your own templates, run `boink migrate` in the app directory:

```sh
boink migrate            # rewrite the templates in place
boink migrate --check    # write nothing; exit code 1 when a file would change
boink migrate --library  # for a package of components: keep every type alias public
```

It changes the word, moves the known names into the `<script>`, and moves each type alias that another file names into `<script public>`. Give it all the directories that share a template in one run: `boink migrate app1 app2`. A package whose users are outside these directories needs `--library`.

## One folder for several platforms

A folder can have a program for each platform, and each program its own pages:

```text
app.roc       imports Page     the browser
android.roc   imports Phone    a phone
Page.boink    <main>...
Phone.boink   <column>...
Game.roc      both programs import it
```

`boink build android.roc` leaves `Page.boink` out, because only `app.roc` leads to it. So a page can use elements that another platform does not have. A program leads to the modules and components that it names, and to those that they name. boink compiles a page that no program names too, and tells its mistakes. In a folder with `routes/`, each program has all pages.

## Imports by path

A template or a `.roc` module imports a file of another directory by its path. The first `/` is the directory of `app.roc`:

```roc
import /lib/functions/Price
import /lib/components/Badge
import /lib/sale/Badge as SaleBadge
```

`boink new` and these docs keep the app in `src/`, so `/lib/...` is `src/lib/...`:

```
my-app/
  .gitignore
  src/
    app.roc
    routes/
    lib/
      components/Counter.boink
      functions/
      types/
      services/
```

The names under `src/lib/` are a convention, and boink gives them no meaning. With `app.roc` at the root of the project and the code in `src/`, the path is `/src/lib/...`. boink writes `Build.roc`, `www/`, `dist/` and `.boink/` beside `app.roc`, or reads them there.

A tag names what the script imported under that name:

| Case | Rule |
|---|---|
| A tag with an import | `<Name>` is the module that the script binds to `Name`: the last part of the path, or the name after `as` |
| A tag with no import | The file in the directory of the template. In a route file, the file beside `app.roc` |
| A tag that only another directory has | An error that gives the import line. boink does not search the directories for a tag |
| Two imports with one name | An error at the second import. Give it another name with `as` |
| `lib/sale/Badge.boink` imports `/lib/components/Badge` | The same error, because `Badge` is the name of the file itself. Use `as` |
| Which file | `Name.boink`, else `Name.roc`, else `Name.js` or `Name.ts`. A `.boink` and a `.js` file with one name are the error `JS NAME` |
| `import ./X`, `../a/X`, `a/X` | Relative to the importing file, as in Roc. In a route file it is an error that gives the `/` form |
| `import "file"` and npm paths | Relative to the file that has the line |
| A template in a subdirectory that nothing imports | boink does not compile it |

A directory name in a path starts with a letter and has letters, digits and `_`. The name of a module starts with a capital letter. An import cannot go above the directory of `app.roc`. Code for more than one app goes into a package.

A route file has no relative imports, because boink writes its module at the top of the copy of the app. Write `import /lib/components/Card`. A plain `import Card` in a route file means `Card` beside `app.roc`.

The example is `examples/lib`. The imports work the same way on each platform. They have not run on a Mac, an Android or iOS device, or Windows yet.

### Local packages

A [local package](#one-app-on-several-element-sets) is for code that more than one app uses. A directory under `lib/` differs from it:

| Point | `lib/` of the app | A local package |
|---|---|---|
| Import | `import /lib/functions/Price` | `import shared.Posts` |
| Setup | None | A `main.roc`, and a line in the header of `app.roc` |
| Which modules are visible | Each file | Those that `package [...] {}` lists. They are beside `main.roc` |
| Imports of the app's modules | Yes | No |
| Other packages | Those of `app.roc` | Those of its own header |

Inside a package, `/` is the directory of its `main.roc`.

### `.roc` files

A `.roc` module uses the same paths. In an app with templates, `boink check`, `build` and `test` follow them. In an app with no templates, plain `roc` does.

| Import | Meaning |
|---|---|
| `import /lib/functions/Price` | From the directory of `app.roc` |
| `import ./Price`, `import ../types/Money` | From the directory of the importing file |
| `import Price`, `import deep/Price` | The same |

`src/lib/functions/Price` without the first `/` is relative to the importing file, and `lib.functions.Price` does not parse. A `.roc` file that imports a template works only through boink, because boink makes the module of the template.

Roc takes `/` from the directory of the file that you give it. So a tool that opens a file inside `lib/` gives false errors:

| Tool | On a file inside `lib/` with a `/` or `../` import |
|---|---|
| `roc check`, `roc test` | `FileNotFound` for `/`, `import escapes package root` for `../` |
| The Roc language server | The same errors, and no go to definition through that import |

Run `roc check src/app.roc` and `roc test src/app.roc`, which also run the `expect`s of the imported modules. In an app with templates, run `boink check` and `boink test`. `import ./Price` and `import Price` work everywhere, and so does `roc fmt`.

### Errors

| Message | Cause |
|---|---|
| `IMPORT NOT FOUND` | No file at the path. The message names a file of the same name in another directory, if there is one. For a plain `import Price` beside `app.roc` with no such file anywhere, Roc's own report shows |
| `IMPORT PATH` | A form that Roc does not take (`$lib/`, `lib.a.Price`, `my-lib/`, a path above the directory of `app.roc`), or a relative path in a route file |
| `IMPORT CASE` | The file on disk has other upper and lower case letters, or its name starts with a small letter |
| `NAME TAKEN` | Two imports, or an import and the file itself, have one name |
| `IMPORT CYCLE` | Files import each other. The message lists them |

## Shared state

State that many components use lives in the `shared` field of the model. A composable is a module with a state type, actions and views typed on any model or part with its field in `shared`; components import it, and no parent passes it down (as Vue 3 composables). `Html.focus_shared` and `Html.each_shared` mount a component whose part is `Html.Shared(Local, Shared)`: its own state and the shared state. An `each_shared` list refreshes all its items when the shared state changes, after any write. Guide: [docs/BOINK_SHARED_STATE.md](BOINK_SHARED_STATE.md). Example: `examples/shared_l3/` (composables `Auth.roc` and `Cart.roc`).

## Tasks

A handler can start an `Io` task: direct-style code that waits in place (JSPI, `WebAssembly.Suspending`) and changes the model with `io.write!`. In a browser without JSPI, an app with tasks does not start (`mount` rejects) and a server-rendered page stays readable; an app without tasks needs no JSPI. A load runs in a task, so an app with a load needs JSPI. JSPI is on by default in Chrome and Edge 137, Firefox 153 and Safari 27. An app that sends HTTP has tasks, so it has this floor. `Html` has the same task handlers as `Dvui`, the DVUI platform's vocabulary, with the same types, so the code ports unchanged ([docs/dvui/CONCEPTS.md](dvui/CONCEPTS.md) explains tasks; [docs/gpu/DESIGN.md](gpu/DESIGN.md) 5.1 and 5.2 give the rules):

| Handler | Meaning |
|---|---|
| `on_click_run(pending, task!)` | A click writes `pending` at once, then starts `task!`, owned by the element's block (canceled when its `show` hides or its item is removed) |
| `on_click_latest(key, pending, task!)` | The same, and a new click cancels the running task under `key` first |
| `on_input_latest(key, pending, task!)` | Each input writes `pending` with the value and restarts the task: search as you type. An older response never overwrites a newer one |
| `on_submit_run(pending, task!)` | The submit of a `form` (no page load), with the value of its first text field |
| `task(name, task!)`, `effect(key, task!)`, `View.load(lens, of)` | View nodes: a task that runs while the node is mounted, one restarted when `key(model)` changes (one template for all keys; it writes in the label scope around it), the entry of a load kept loaded in a `Loaded` cache ([Loads and the cache](#loads-and-the-cache)) |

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

A wait (`send!`, `sleep!`, `yield!`, `when!`) gives `Err(Canceled)` once the task is canceled, and the runtime aborts its fetch or timer; a canceled task's writes are dropped. `io.defer!` writes apply when the task ends, however it ends. A task that ends with another error is reported in `app.taskErrors`, `app.taskFailures` (with the task path) and the console. Stdin, files and processes are desktop-only (status 3). Example: `examples/search_l3/app.roc`.

In a handler with a `Ctx`, a start mode says what happens when a task already runs under the same key. A key belongs to a key table: the one of the handler's `{#each}` item, or the top level's. `io.run!`, `io.latest!`, `io.first!` and `io.cancel!` do the same from a task, in the same table. On every platform (web, Blitz, DVUI, macOS):

| Start | When a task runs under `key` | Use |
|---|---|---|
| `ctx.run!(task!)` | (no key) | Fire and forget, owned by the handler's block |
| `ctx.latest!(key, task!)` | It is canceled, the new one starts: the newest wins | Search as you type, autosave, a restartable timer |
| `ctx.first!(key, task!)` | Nothing starts: the running one wins | A double submit, a second click on a button whose request is still out |
| `ctx.cancel!(key)` | It is canceled | A cancel button |

A write after a delay is a debounce: a new call with the same key starts the wait again, and `ctx.cancel!(key)` drops it.

| Form | `f` | Where |
|---|---|---|
| `ctx.debounce!(key, ms, f)` | `Model -> Model` | `Html` views and app templates |
| `ctx.at(path).debounce!(key, ms, f)` | `T -> T`, where `T` is the type of the path | Templates, and the only form in a page or a layout |

```
<input oninput={|e, ctx| ctx.at(filter).debounce!("filter", 200, |_| e)} />
```

`ctx.at` takes one path here, or one group (`ctx.at(both: (text, count)).debounce!(...)`, where `f` gets and gives the record). The write wakes only the holes that read the path. A layout above is a path too: `ctx.at(root.filter)`.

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

`spawn!`/`await!`, `all!`, `race!`, `timeout!` and `scope!` run children as JSPI tasks owned by the current scope: a scope ends by canceling the children that still run, waiting for them, closing its WebSockets and applying its defers. `fut.cancel!()` cancels one child (and the tasks it started) and leaves its siblings running; its `await!` then gives `Err(Canceled)`, and nothing happens to a child that ended. The browser's WebSocket has no Ping or Pong (`ping!`/`pong!` give `Network(...)`), accepts only close codes 1000 and 3000 to 4999 (a scope end closes with 1000 "scope ended"), sends no extra headers, and resolves a relative URL against the page. Examples: `examples/structured_l3/app.roc`, `examples/sockets_l3/app.roc`, `examples/chat_l3/app.roc` (the task code of `examples/dvui/chat_l3/chat.roc`, unchanged).

On Android and iOS `pf.WebSocket` is the same too, and there is no `pf.Task`: a connection belongs to the task that opened it, and closes with 1001 when the task ends. It sends extra headers, and has no Ping or Pong. `wss:` takes the certificates that the system trusts. `ws:` reaches any address from Android, and only the local network from iOS, after the system asked the user. An app that opens no connection does not have the client. The system stops a hidden app after a while, and its connections break then.

Examples: `counter`, `todomvc/`, `shared/` (shared state with composables), `jsbench` (js-framework-benchmark), effects (`fetch`, `time`, `debounce`, `keyboard`, `ports`, `navigation`, `modal`, `upload`), `subs`, `hydrate/` (server render plus hydration), `search` (`Io` task handlers), `structured` (`pf.Task`), `sockets` and `chat` (`pf.WebSocket`), `await` (experimental JSPI tasks with `Await`).

## Effects: `<boink:effect>`

An effect keeps something outside the model in step with it: a timer loop, a socket, a request, the focus, a port. It is an element in the markup, so its life is the life of its block: the page, an `{#if}` branch, one item of an `{#each}`.

Use an effect only when nothing else fits:

| Need | Use |
|---|---|
| A value that follows from the model | A script function in a hole ([RECIPES.md](RECIPES.md#derived-values)) |
| An answer to a click or a key | The handler |
| Load a value to show it here | [`{#await}`](#promises-await) |
| Load a value to share or cache | A load (a `Loaded` cache in the model) |
| Keep a value stored | `<boink:persist>` ([Storage](#storage)) |
| A timer, a window event | `<boink:every>`, `<boink:window>` |
| The window title | `<boink:title>` |
| `<meta>` and `<link>` of a rendered page | `<boink:head>` |
| A third-party JS SDK or library | [A JS effect module](#js-effects) |
| A socket, a stream, a loop, a system outside the model | `<boink:effect run>` |
| Tell the outside about a change (focus, port, analytics) | `<boink:effect do>` |

```
<boink:effect at={hits, busy} run={|io, w| search!(query, io, w)} />
<boink:effect at={seconds} run={clock!} />
<boink:effect do={|ctx| ctx.port_send!("theme", theme)} />
```

| Attribute | Meaning |
|---|---|
| `run={task}` | A task. It starts when the block mounts. When a value that it reads changes, the old task is canceled and a new one starts |
| `do={\|ctx\| ...}` | Commands that end at once. They run when the block mounts, and again when a value that they read changes |
| `at={places}` | The only places that the task of `run` can write. The grammar of `ctx.at(...)`. Not with `do` |
| `key={e}` | A `Str` that replaces the derived key |
| `name="..."` | The name of the task in traces |

An effect has `run` or `do`, not both, and no children. When its block goes, its task is canceled and the task's `defer!` writes apply. A server render runs no effect.

### `run`: a task

`run` is a lambda or the name of a script function. It gets `io : Io({})` (HTTP, sleep, time, child tasks, but no model) and, with `at`, the writers:

| `at` | Type of the task |
|---|---|
| one path, `at={hits}` | `Io({}), Writer(T) => Try({}, [Canceled, ..e])` |
| several, a name or a group, `at={hits, busy, start: (busy, error)}` | `Io({}), W => Try({}, [Canceled, ..e])`, where `W` is a record of writers (`w.hits`, `w.start`) |
| none | `Io({}) => Try({}, [Canceled, ..e])`: it writes nothing |

A loop is a task that calls itself. Put it in an `{#if}` to stop it:

```
clock! : Io({}), Writer(U64) => Try({}, [Canceled])
clock! = |io, w| {
	io.sleep!(1000)?
	w.write!(|n| n + 1)
	clock!(io, w)
}
```

```
{#if open}
	<boink:effect at={seconds} run={clock!} />
{/if}
```

In a row of an `{#each}`, `at` names the row, and each row has its own task:

```
{#each rows as row (row.id)}
	<li>
		{row.found}
		<boink:effect at={row.found} run={|io, w| look!(row.q, io, w)} />
	</li>
{/each}
```

The task has the values that `run` reads at its start. To read a value and not track it, put its path in `at` and read it through its writer. A writer that is not written costs no refresh:

```
find! : Str, Io({}), Writer(Str), Writer(Str) => Try({}, [Canceled])
find! = |q, _io, hits, lang| {
	l = lang.read!(|x| x)
	hits.write!(|_| "${q} ${l}")
	Ok({})
}
```

```
<boink:effect at={hits, lang} run={|io, w| find!(query, io, w.hits, w.lang)} />
```

### `do`: commands

`do` is a lambda with one parameter. Its type is `Cmd`: `after!`, `debounce!`, `cancel!`, `log!`, `port_send!`, `show_modal!`, `close_modal!`, `focus!`, `focus_last!`, `scroll_to!`, `release_pointer!`, `unlock_pointer!`, and the router commands (`Router.push!` and the others). The body can use local names, `if`, `match` and `for`.

A `Cmd` cannot write the model and cannot start a task, also in a script function that gets it. A reply of `after!` or `debounce!` runs on nothing, so it refreshes nothing. For a delayed write, use `run` with `io.sleep!`.

### The key

With no `key`, boink makes the key from what `run` or `do` reads, at the paths that it reads. It follows pure script functions.

| Code | Key |
|---|---|
| `\|io, w\| search!(query, lang, io, w)` | `query`, `lang` |
| `\|io, w\| load!(feed.url, io, w)` | `feed.url`, not all of `feed` |
| `\|io, w\| look!(row.q, io, w)` in a row | `row.q` |
| `\|io, w\| go!(request(model), io, w)`, where `request` reads `query` | `query` |
| `{clock!}` | nothing: it starts once for each mount |

A write that leaves the key equal does nothing. `boink explain` shows the key of each effect, and the editor shows it when you point at `run` or `do`.

Write `key={e}` when the derived key is not what you want:

| Case | `key` |
|---|---|
| Start again only on a change of one value | `key={version.to_str()}`. `boink explain` lists what the code reads and the key does not (`not tracked: lang`) |
| Once for each mount | `key={""}` |
| A large list: the key text is built at each write that reaches the list | A version number of the list |
| A value of an opaque type with no `to_inspect` | Read a plain field, give the type a `to_inspect` that shows each part that matters, or write `key` |

### In a component

`run` and `do` work in a component (its handlers stay pure). `at` names the binds, or an item of one. A component has no `model`. The key reads binds and props:

```
<script lang="roc" component>
import core.Io
import core.Writer

Binds : { result : Str }

Props : { query : Str }

look! : Str, Io({}), Writer(Str) => Try({}, [Canceled])
look! = |q, _io, w| {
	w.write!(|_| "found ${q}")
	Ok({})
}
</script>

<div>
	<boink:effect at={result} run={|io, w| look!(query, io, w)} />
	<p>{result}</p>
</div>
```

A bind and a prop can be one place in the parent (`bind:result={x} query={x}`). boink checks each use, and also the components that the component uses. In the content of a slot, `at` names places of the template that writes the content, never a slot argument.

### Messages

| Message | When | What to do |
|---|---|---|
| EFFECT CYCLE (error) | `at` overlaps a value that the derived key reads: each write would start the task again | Read the value with `w.name.read!`, write a `key`, or write another place |
| EFFECT CYCLE (warning) | `at` overlaps a value that your `key` reads | Make sure that the key stops changing. `key={phase} at={phase}` is one step for each phase |
| EFFECT KEY | The code reads all of `model`, or a value of an opaque type with no `to_inspect` | Pass the fields that the task needs, or write `key` |
| EFFECT DO | A write, or a task, in the body of `do` | Start a task with `run` |
| EFFECT FORM | `on=`, both or none of `run` and `do`, `at` with `do`, children, or an effect in the body of a recursive part | Follow the message. For `on=`, it prints the new form of your own text |
| SLOT | `at` names a slot argument | Write a place of the template that writes the slot content |
| A Roc error: `run!` on a value whose type does not have that method | A script function that gets the `Cmd` starts a task | Start the task with `run` |

### Limits

| Limit | Detail |
|---|---|
| JSPI | `run` needs JSPI in a browser, as each task does (see [Tasks](#tasks)). `do` does not |
| Two effects | boink does not check two effects that write each other's keys. `boink explain` shows both |
| Recursive part | No effect in the body of a recursive part. Put it in a component that the part uses |
| The value of a `run` | It is the value at the start of the task. A later write starts a new task, or read it through a writer |
| Removing its own block | An effect in `{#if phase == Checking}` that writes `phase` removes itself: that write lands, and the task is canceled there. Make such a write the last step |

## JS effects

A JS effect is a Roc module that declares typed endpoints (`Js.call("Pdf.text")`, `Js.events`), and a `.js` file with the same name beside it that implements them. Roc asks, and the JS answers with a typed value or a typed error. It runs on the web only: a build for another platform of an app that imports such a module stops with `JS EFFECT PLATFORM`. Use the built-in form for HTTP, storage, timers, the clipboard and media. The page [JavaScript effects](../site/content/web/javascript-effects.md) has the API, the types, the build check and the tests.

## GPU compute and workers

`core` has two parts that run work off the UI thread:

| Part | What it runs | Where it runs |
|---|---|---|
| `GpuDevice` and `Gpu` | Compute kernels, written as WGSL text, with buffers, textures and a surface | The GPU of the host. The surface is `<canvas data-gpu="NAME">` on the web and Blitz, `<gpu-surface name="NAME">` on macOS and Android, and `<canvas gpu="NAME">` or `<canvas data-gpu="NAME">` on DVUI |
| `Worker` | A pure Roc function with a name, called a job | A thread of a pool, or a dedicated web worker |
| `Worker` services | A pure state machine with a name, called a service: it keeps its state between messages | A thread for each service, or a dedicated web worker with one wasm instance for each service |

Both are called from a task, because each call can wait. A handler starts the task with `ctx.latest!` or `ctx.run!` (see [Tasks](#tasks)).

The kernels of `GpuDevice` and `Gpu` can be written as Roc functions, which the `wgsl` package translates to WGSL at build time: see [WGSL: Roc kernels for the GPU](gpu/WGSL.md).

### Which hosts answer

| Host | `GpuDevice` (kinds 120 to 131) | `Worker` (kinds 140 to 142) | `Worker` services (kinds 150 to 152) | `core.Render`, `sampler!`, `target!`, command lists, limits and the frame loop of `game` (kinds 132 to 138) |
|---|---|---|---|---|
| Web | Yes, in a browser with WebGPU. No WebGPU: `Unsupported`. No adapter: `NoGpu` | Yes: a dedicated worker with its own wasm instance for each job, from the add-on `jobs.js` | Yes: a dedicated worker that keeps one wasm instance for each service. A frame loop also posts to a service | Yes, in a browser with WebGPU |
| Blitz (Linux, macOS, Windows) | Yes, on the device of the window. A run with no window (a spec, `--boink-run`) makes a device of its own. No adapter: `NoGpu` | Yes | Yes: a thread for each service. A frame loop also posts to a service | Yes |
| macOS | Yes, when the app has `libboink_gpu.dylib` beside it. No Metal device: `NoGpu`. No library: `Unsupported` | Yes | Yes: a thread for each service | Yes, when the app has `libboink_gpu.dylib` |
| Android | Yes, when the app is built with the GPU library (it calls `GpuDevice.open!`). No Vulkan adapter: `NoGpu`. Built without it: `Unsupported` | Yes | Yes: a thread for each service | Yes, when the app is built with the GPU library |
| iOS | Yes, when the app is linked with the GPU library (`ios.sh link` adds it to an app that calls `GpuDevice.open!`). No Metal device: `NoGpu`. Built without it: `Unsupported` | Yes | Yes: a thread for each service | Yes, when the app is linked with the GPU library |
| DVUI (Linux, macOS, Windows) | Yes, in a window app that `boink build` or `boink dev` builds (the app calls `GpuDevice.open!`, so it gets the GPU host). wgpu-native must be beside the program. A `--headless` tool: yes, with `libboink_gpu` and wgpu-native beside it. A window app built by plain `roc build` has no GPU host: `Unsupported`. No adapter: the app does not open (see "GPU in a DVUI window") | Yes | Yes: a thread for each service. A frame loop also posts to a service | Yes, in a window app with the GPU host and in a `--headless` tool |

`Unsupported` is status 3, and its text says what is missing: `no WebGPU`, `not on blitz`, `not on macos`, `not on android`, `not on ios`, `not on dvui`, or the name of the library. `NoGpu` is status 6.

### Errors

| Status | Roc value | Meaning |
|---|---|---|
| 2 | `Canceled` | The task was canceled. Write nothing |
| 3 | `Unsupported(text)` | This host or browser has no such path |
| 6 | `NoGpu` | No GPU adapter |
| 9 | `Invalid(text)` | A stale handle, a layout that does not match the kernel, WGSL that does not compile, or a wrong field of a texture or a sampler |
| 11 | `Lost(text)` | The device was lost, or a job crashed |

A job has its own errors: `Timeout` (status 7), `Canceled` (2), `Unsupported` (3) and `Lost(text)` (11). `GpuDevice.message` and `Worker.message` give one line of text for an error, for a status line.

### Textures and samplers

`GpuDevice.texture!` makes a texture. The fields with `?:` are optional:

```roc
# Two layers of 2 by 2 texels and two mip levels: 2 * 4 + 2 * 1 bytes.
t = device.texture!({ width: 2, height: 2, format: R8, usage: [Sampled], dimension: D2Array, layers: 2, mips: 2, owner: Task }, bytes)?
```

| Field | Default | Meaning |
|---|---|---|
| `dimension` | `D2` | `D2`, `D2Array`, `Cube` or `D3` |
| `layers` | 1 | `D2Array`: the number of layers. `Cube`: the number of cubes, 6 layers each |
| `depth` | 1 | `D3`: the size on the third axis |
| `samples` | 1 | Samples per texel. Above 1: `D2` only, one mip level, no bytes |
| `mips` | 1 | The number of mip levels, from 1 to the full chain of the largest size |
| `generate_mips` | `False` | The bytes hold level 0 only, and the host makes the other levels from it |

The bytes, with no header and no padding: the mip levels in order (level 0 first; with `generate_mips`, level 0 only). In each level, the slices in order: the layers, the cube faces +X, -X, +Y, -Y, +Z, -Z of each cube, or z = 0 first for `D3`. In each slice, the rows from top to bottom, each row the level width times the bytes per texel. Level i has the size max(1, size >> i) on each axis. The layer count stays the same in each level. The depth of a `D3` texture does not. An empty list gives a texture with no initial data.

| Formats | Bytes per texel |
|---|---|
| `R8` | 1 |
| `Rg8` | 2 |
| `Rgba8`, `Rgba8Srgb`, `Bgra8`, `Bgra8Srgb`, `Rg16Float`, `R32Float` | 4 |
| `Rgba16Float` | 8 |
| `Rgba32Float` | 16 |
| `Depth32`, `Depth24Stencil8` | No bytes |

`GpuDevice.sampler!` takes `filter` (`Nearest` or `Linear`) and `wrap` (`Clamp`, `Repeat` or `Mirror`). Optional fields: `wrap_u`, `wrap_v` and `wrap_w` (default `wrap`), `compare` (default `None`, else a comparison sampler), `anisotropy` (default 1; above 1 needs `Linear`), `lod_min` and `lod_max` (default 0 and 32). The web and Blitz make samplers; the other hosts answer `Unsupported`.

| Answer | When |
|---|---|
| `Invalid` (from `core`, before the host) | A size or count of 0, `layers` without `D2Array` or `Cube`, `depth` without `D3`, a `Cube` that is not square, `samples` with more than one level or with bytes, more mips than the full chain, `generate_mips` with no bytes, a byte length that does not match. A sampler with `anisotropy` 0, `anisotropy` above 1 with `Nearest`, or `lod_min` below 0 or above `lod_max` |
| `Unsupported` (from the host) | Bytes in a depth format. A storage texture (`StorageWrite`) of a format other than `Rgba8`, `Rgba16Float`, `R32Float` and `Rgba32Float`. A sample count other than 1 or 4, or 4 of `Rgba32Float`. `generate_mips` of a format other than `R8`, `Rg8`, `Rgba8`, `Rgba8Srgb`, `Bgra8` and `Bgra8Srgb` |

Every host with a GPU path gives these answers, because each one uses the format table of WebGPU core. The host makes generated mips on the CPU: each texel is the mean of the 2 by 2 texels under it (2 by 2 by 2 for `D3`), with sRGB colors in linear light. The `Indirect` usage of a buffer is for the arguments of an indirect draw or dispatch.

### A job

A job is a pure function. It calls no host function, no task and no write. Its input and its answer are bytes of a `Codec`. The app lists its jobs in `main`, and a task asks for a job and waits for its answer:

```roc
# A pure function, run on a job thread (or a dedicated web worker).
sum_job : Worker.Job(List(U64), U64)
sum_job = Worker.job("sum", Codec.msgpack({}), Codec.msgpack({}), |xs| xs.fold(0, |a, x| a + x))

main = App.{ init!, view, jobs: [Worker.entry(sum_job)] }

# A task: ask for the job, wait for its answer, and show the result or the error.
sum! : Io(Model) => Try({}, [Canceled])
sum! = |io| {
	match Worker.ask!(io, {}, sum_job, [1, 2, 3]) {
		Ok(total) => io.write!(|m| { ..m, answer: "sum ${total.to_str()}" })
		Err(Canceled) => return Err(Canceled)
		Err(e) => io.write!(|m| { ..m, answer: Worker.message(e) })
	}
	Ok({})
}
```

| Call | What it does |
|---|---|
| `Worker.ask!(io, spec, job, input)` | Asks for the job and waits. A cancellation point |
| `Worker.submit!` and `Worker.await!` | Start a job, go on, and wait for it later |
| `Worker.cancel!` | Cancels a job. A later `await!` answers `Canceled` |
| `timeout_ms` in the spec | The job answers `Timeout` when it runs longer |

A name that is not in `jobs` answers `Lost`. The web app needs `worker-src blob:` in its Content-Security-Policy when it has its own policy (see [Deploy a site](RECIPES.md#deploy-a-site)).

### A service

A service is a job that lives: a pure start and a pure step, with a state that stays between messages. The app lists its services in `main`, and a task opens one with start bytes and closes it:

```roc
# The state is the sum of the bytes so far. Each message gives the next state and an answer.
counter : Worker.Service
counter = Worker.service("counter", |_start| Ok(0.U64), |n, msg| {
	next = msg.fold(n, |a, b| a + b.to_u64())
	(next, next.to_str().to_utf8())
})

main = App.{ init!, view, services: [counter] }

open_counter! : Io(Model) => Try({}, [Canceled])
open_counter! = |io| {
	match Worker.open!(io, counter, []) {
		Ok(port) => io.write!(|m| { ..m, counter: Ok(port) })
		Err(e) => io.write!(|m| { ..m, counter: Err(Worker.message(e)) })
	}
	Ok({})
}

add! : Io(Model), Worker.Port, List(U8) => Try({}, [Canceled])
add! = |io, port, bytes| {
	match Worker.call!(io, port, bytes) {
		Ok(answer) => io.write!(|m| { ..m, sum: Str.from_utf8(answer) ?? "" })
		Err(Canceled) => return Err(Canceled)
		Err(e) => io.write!(|m| { ..m, sum: Worker.message(e) })
	}
	Ok({})
}
```

| Call | What it does |
|---|---|
| `Worker.service(name, start, step)` | A service for `main.services`. `start` makes the first state from the start bytes; `step` gives the next state and the answer of one message |
| `Worker.open!(io, service, bytes)` | Starts the service on its own thread and gives its `Worker.Port`. `Lost(text)` when `start` gives an error or crashes, or the name is not in `services` |
| `Worker.call!(io, port, bytes)` | Sends one message and waits for its answer, from any task. `Lost(text)` when the service crashes on it, `Refused` when the port is closed or its service was lost, `Canceled` when the task is canceled (the service steps the message all the same) |
| `Worker.close!(io, port)` | Stops the service. Its later messages are refused |

A service does not belong to the task that opened it: it lives until `close!` or the end of the app. It steps its messages one at a time, in order, and gives one answer for each. The state is held in the step's closure, so the state type stays hidden and a step changes the state in place, with no copy. A service that crashes is lost, and its port refuses messages.

On the web, Blitz and DVUI a frame loop (`main.game`) sends a message with the `post` record of its command list, `Encoder.post(port, stamp, bytes)`, and does not wait. Each post gets one answer in a later turn, in `Frame.Input.mail`: the tag is the port, `stamp` is the one of the post, and the status is 200, 11 (the service was lost) or 12 (the port is closed or lost). A crash also gives the report `ServiceLost(port, text)`, and a port with more than 8 messages waiting gives `ServiceBehind(port, count)` once. An answer also starts an `Arrival` turn when the last turn set `on_arrival`.

On the web, Blitz and DVUI a frame loop reads the keyboard and the mouse in `Frame.Input.controls` (`core.Controls`), with no handler: `key_down` and `button_down` are the state at the turn, `key_pressed` and `button_pressed` are what went down since the last frame, `pointer` is the place on the surface in device pixels and `mouse_delta` the motion in CSS pixels (the raw motion under the pointer lock of `onpointerdown|lock`). Keys are those of the whole page or window, except while a text field has the focus. A button counts when it is pressed on the surface, or under the lock. On the web, give the `<canvas>` a `tabindex`: while it has the focus, or the pointer is locked, the arrows, Space, PageUp, PageDown, Home and End do not scroll the page (a chord with Control, Alt or Meta stays the browser's). The web code of the facts is the add-on `controls.js`, which `boink build` puts in a site only for an app that reads a fact. A lost focus releases every key and button. Input does not wake an `Idle` loop. For a simulation with a fixed step, keep a `Frame.Clock` in the model and call `Frame.advance` with `now_ns`.

### Stopped jobs

| Host | How a timeout or a cancel stops the job | Roc memory of the stopped job |
|---|---|---|
| Web | The dedicated worker is ended. The next job gets a new instance | Freed with the instance |
| macOS, iOS, Android, DVUI, Blitz | The job stops at its next allocation. A loop that never allocates stops at once, by a signal to its thread (on Windows, a suspend of the thread) | Not freed. The memory of a stopped job stays allocated, and the host does not count it |

A job that crashes, or that overflows its stack, answers `Lost` and loses only that job. On a native host its Roc memory is not freed, as for a stopped job. The other jobs and the pool go on.

### Licenses

| Host | What the app ships | Where it comes from |
|---|---|---|
| Web | Nothing for the GPU. WebGPU is in the browser | Not needed |
| macOS | `libboink_gpu.dylib` and `libwgpu_native.dylib`, beside the program or in the app's `Frameworks` folder, and `licenses/wgpu-native.md` | `boink build` puts them beside an app that calls `GpuDevice.open!`. `boink bundle` does it for [a bundle](#a-macos-app-bundle) |
| Android | `libwgpu_native.so` for each ABI, and `assets/licenses/wgpu-native.md` in the APK | `apk.sh`, for an app that calls `GpuDevice.open!`. An app with no GPU call has neither file |
| iOS | wgpu-native in the program, and `licenses/wgpu-native.md` in the app | `ios.sh link`, for an app that calls `GpuDevice.open!`. The first such link downloads wgpu-native (22 MB, checked by its hash) into `~/.cache/boink`. Without a network, set `IOS_WGPU_LIB` to a copy of `libwgpu_native.a` |
| Blitz | Nothing extra. The GPU code is in the Blitz host, and `licenses/boink.md` has its licenses | `boink build` |
| DVUI | For a window app that calls `GpuDevice.open!`: wgpu-native (`libwgpu_native.so`, `wgpu_native.dll` or `libwgpu_native.dylib`) beside the program, and `licenses/wgpu-native.md`. A `--headless` tool that uses `GpuDevice` also needs `libboink_gpu`. An app that does not call `GpuDevice.open!` needs none of these files | `boink build` and `boink dev` put them beside the program. From a checkout, `zig build -Ddvui -Dgpu dvui-release` fills `zig-out/dvui-release/window-gpu/`, and `zig build -Dgpu dvui-gpu` builds `libboink_gpu` for a headless tool |

`wgpu-native.md` holds the license texts of the Rust crates of wgpu-native in full, in one file. The other files of the folder are in [The licenses of an app](#the-licenses-of-an-app).

### GPU in a DVUI window

A window app that calls `GpuDevice.open!` draws its widgets through wgpu-native, on the same device as its kernels. A GPU canvas (`<canvas gpu="NAME">`) is one of the textures of that drawing, so a frame does not copy the picture to the CPU. The window opens with its first frame. The frame loop of `main` runs at the pace of the window's presents, with no cap of 60 frames a second.

`boink build` and `boink dev` choose this host by themselves. An app that calls `GpuDevice.open!` is built again on the GPU platform of the release bundle, and `boink` puts these files beside the program:

| File | Platform |
|---|---|
| `libwgpu_native.so` | Linux x86_64 and arm64 |
| `wgpu_native.dll` | Windows x64 |
| `libwgpu_native.dylib` | macOS (Apple silicon) |
| `licenses/wgpu-native.md` | all targets: the license texts of wgpu-native and its Rust crates |

Ship the library and the folder `licenses/` with the program. Plain `roc build` does not add them, and it does not choose the GPU host: the window app then answers each GPU call with `Unsupported` and the text `core GpuDevice: this program has no GPU host (boink build gives it to an app that uses GpuDevice)`. The window still opens.

When the machine has no adapter, the app does not open. It writes one line to standard error and exits with code 1. Linux needs a Vulkan driver, Windows a Direct3D 12 or Vulkan driver, and macOS Metal:

```
[host] this app draws with the GPU and needs Vulkan (Linux), Direct3D 12 (Windows) or Metal (macOS): no adapter (Vulkan; ...)
```

The same happens when the library is missing (`wgpu-native is missing`, with the path it tried). The error dialog shows the same text, unless the run is a check run or `BOINK_NO_DIALOG=1` is set.

| Variable | Effect |
|---|---|
| `BOINK_NO_DIALOG=1` | No error dialog. The line on standard error stays |
| `BOINK_WGPU_LIB` | The path of wgpu-native to load, in place of the file beside the program |
| `BOINK_CHECK=1` | A check run: no error dialog |

Software adapters (lavapipe, SwiftShader, WARP) are not used for an app that a person runs. They count as no adapter, and the project's tests and CI set `BOINK_GPU_FALLBACK=1` to allow them.


### Examples

| Example | What it shows |
|---|---|
| `examples/gpu_l3` | A WGSL kernel draws a gradient into `<canvas data-gpu="demo">` on the web. The status line shows the error of `GpuDevice` |
| `examples/mandelbrot` | A deep-zoom Mandelbrot on the web. The reference orbit is a `Worker` job, and the GPU draws the view |
| `examples/blitz/mandelbrot` | The same app in a native window on Blitz, with the same tasks (`examples/mandelbrot/explorer`) |

Both name released bundles in their headers. The package `mandelbrot` (the orbit, the kernels and the render) works by path from a checkout. It imports `core` (a released bundle too) and no platform. Its numbers beyond `F64` are the released packages [bigfloat](https://github.com/Karakatiza666/roc-bigfloat) and [floatexp](https://github.com/Karakatiza666/roc-floatexp).

## The licenses of an app

An app has code of Boink and of other projects in it, such as Zig, Joy and libopus. Their licenses ask you to give their texts to each person who gets a copy of the app. Each build puts the texts into a folder `licenses/`:

| Platform | Where the folder is |
|---|---|
| Web | `dist/licenses/`. With `Web.single`, beside the HTML file |
| Blitz, DVUI, macOS | Beside the program. `boink bundle` puts it into `Contents/Resources` of the `.app` |
| Android | `assets/licenses/` in the APK |
| iOS | `licenses/` in the app |

| File | When | What it covers |
|---|---|---|
| `boink.md` | Always | Boink, and all that the platform links into each app. For Blitz and DVUI also the crates and libraries of the window |
| `boink-packs.md` | The app has the native decoders of pictures (`Asset.open!`) | stb_image |
| `boink-audio.md` | The app plays sounds (`Audio.open!`) | stb_vorbis, dr_mp3, dr_wav and miniaudio |
| `boink-opus.md` | The assets have Opus sounds | libopus |
| `wgpu-native.md` | The app has wgpu-native | wgpu-native and its crates |

What you do with the folder:

- **Web:** upload `licenses/` with the site. No page loads it, so it adds nothing to the download of a page. You can link `licenses/boink.md` from an about page.
- **Desktop:** put `licenses/` into the archive or the installer with the program.
- **Phones and `boink bundle`:** nothing, because the folder is in the app.

Add the licenses of your own art, fonts, sounds and Roc packages yourself, for example as `www/credits.txt`. The licenses of npm packages are in [`npm-licenses.txt`](#packages-in-a-component-file).

Three builds do not have the whole folder:

- A Blitz or DVUI app on the platform of a checkout has no `boink.md`, and `boink` says so. The platform of a release has the list of the crates.
- Plain `roc build` makes the program only.
- A page that you make yourself from the single files of a release. Copy `LICENSE`, `THIRD_PARTY_NOTICES.md` and the `licenses-*` files of the release to your site.

## Games with rocconstein

[rocconstein](https://github.com/Karakatiza666/rocconstein) is a game engine as pure Roc packages: entity stores, a fixed-step game spec, deterministic physics, GPU compute, drawing and input. Its packages import no platform. The package `rocco` of this repository connects them to Boink (`roc-boink/rocco` in a Talon registry). Apps import it as `rocco`.

| Module | What it gives |
| --- | --- |
| `RoccoFrame` | the `Frame.Spec` of a game loop, the labels of a game, the `Frame.Out` of a turn, and the copy of draw commands into the command list of the frame |
| `RoccoGpu` | the device and surface, the GPU objects of `Solid` (3D) and `Sprites` (2D) scenes, the resize loops, and the error line of a load task |
| `RoccoWorker` | the physics service of the rocconstein package `phys-worker`, and how a load task opens it |
| `RoccoInput` | the actions of the rocconstein package `input` from the controls of a frame |

The header of an app names `rocco` and each rocconstein package that the app imports by URL. `core` is the core package of Boink, and `rb` is the core package of rocconstein:

```roc
app [Model, main] {
	pf: platform "https://github.com/Karakatiza666/roc-boink/releases/download/0.0.9/roc-boink-web-<hash>.tar.zst",
	core: "https://github.com/Karakatiza666/roc-boink/releases/download/0.0.9/roc-boink-core-<hash>.tar.zst",
	html: "https://github.com/Karakatiza666/roc-boink/releases/download/0.0.9/roc-boink-html-<hash>.tar.zst",
	rocco: "https://github.com/Karakatiza666/roc-boink/releases/download/0.0.9/rocco-<hash>.tar.zst",
	rb: "https://github.com/Karakatiza666/rocconstein/releases/download/0.1.0/core-<hash>.tar.zst",
	draw: "https://github.com/Karakatiza666/rocconstein/releases/download/0.1.0/draw-<hash>.tar.zst",
	input: "https://github.com/Karakatiza666/rocconstein/releases/download/0.1.0/input-<hash>.tar.zst",
	phys_worker: "https://github.com/Karakatiza666/rocconstein/releases/download/0.1.0/phys-worker-<hash>.tar.zst",
	roc: "<the Roc nightly of the release>",
}
```

The `urls.txt` of each release gives the URLs, and its `header.roc` the Roc nightly.

All rocconstein URLs of an app must be of one rocconstein release, the one that `rocco` names. Roc takes two URLs of one package as two packages with two sets of types, and the compiler refuses the mix. Roc-boink 0.0.9 names rocconstein 0.1.0.

The [rocconstein README](https://github.com/Karakatiza666/rocconstein#readme) describes the packages and their examples.

A turn of a game must change its lists in place. [Change lists in place](https://github.com/Karakatiza666/rocconstein#change-lists-in-place) in that README says how to write such a change and how to find a copy.

## HTTP

`Http` (`import core.Http`) builds a request as a value and sends it from a task. There is one HTTP API for every platform: web (`fetch`), Blitz, DVUI, macOS and Android. A request is plain data until `send!` runs it, so a test runs it with `Io.scripted` or with a spec stub. Tasks need JSPI in a browser (see Tasks above and the README, "Install").

```roc
import core.Http

load! : Io(Model) => Try({}, [Canceled])
load! = Http.get("/api/users").task(
	Http.as_json({}),
	|r|
		|m|
			match r {
				Ok(users) => { ..m, users }
				Err(p) => { ..m, note: Http.message(HttpErr(p)) }
			},
)

create! : Str, Io(Model) => Try(User, Http.Error)
create! = |name, io|
	Http.post("/api/users").header("idempotency-key", "k1").retry(2).json({ name }).send!(io, Http.as_json({}))
```

| Part | Names | Rule |
|---|---|---|
| Start | `Http.get`, `post`, `put`, `patch`, `delete`, `head`, `options`, `Http.request(method, url)` | `Method` is a tag union, so a typo is a type error |
| Build | `header`, `query`, `path`, `timeout_ms`, `max_bytes`, `retry` | `query` and `path` percent-encode. `path` adds one segment after a `/`: use it, not string interpolation, for an id |
| Body | `body(codec, value)`, `json(value)`, `file_body(id)`, `body_stream(media_type)` | The codec sets `content-type`. A value that the codec cannot write (a `NaN` in JSON) is `Encode(why)`, and nothing is sent |
| Send | `send!(io, expect)` in a task, `req.task(expect, reply)` for a handler | `send!` gives `Try(a, Http.Error)` |
| Expect | `Http.as_json({})`, `Http.as_text`, `Http.decoded(codec)`, `Http.empty`, `Http.response` | `as_json`, `as_text` and `decoded` check the status and decode in one step. `empty` ignores the body. `response` gives any status |
| Errors | `Canceled`, `HttpErr(problem)` | A `Problem` is `Timeout`, `Network(why)`, `Status(response)`, `Decode(why)` or `Encode(why)`. `Http.message(error)` gives a line for the user |
| Read | `Http.header_of(res, name)`, `Http.error_body(problem, codec)` | `header_of` ignores case and joins repeated headers. `error_body` decodes the body of a `Status` problem (the field errors of a 422) |

A response outside 2xx is `Status(response)` with the response kept, never a success. The default timeout is 30 s (`timeout_ms(0)`: none). `retry(n)` tries again after a timeout, a network error, or a 408, 429, 500, 502, 503 or 504, with a backoff and the server's `Retry-After`. It applies to GET, HEAD, PUT, DELETE and OPTIONS, and to a request with an `idempotency-key` header, so a plain POST is never sent twice. A retry wait is a cancellation point.

### From a handler

A handler starts HTTP with `req.task(expect, reply)`. It gives a task, so it goes to every start of the Tasks section. `reply` takes the `Try(a, Http.Problem)` and gives the model change. It runs once, and a canceled task applies nothing.

| Need | Code |
|---|---|
| Load on a click | `on_click_run(\|m\| { ..m, note: "loading" }, Http.get(url).task(Http.as_text, \|r\| \|m\| { ..m, note: r ?? "error" }))` |
| One submit at a time | `ctx.first!("save", Http.put("/doc").json(doc).task(Http.empty, saved))`: a second click while the request is out does nothing |
| Search as you type | `on_input_latest("q", pending, search_task)`: a newer input cancels the request of the older one |
| A cancel button | `ctx.cancel!("save")` |
| Work that outlives its page | `ctx.root().run!(Http.post("/log").json(event).task(Http.empty, \|_\| \|m\| m))` |
| Into a `Remote` field | `Http.get(url).task(Http.as_json({}), \|r\| \|m\| { ..m, user: Remote.of(r) })` |

### Cancel, ownership and stale replies

A request belongs to the task that sends it, and the task belongs to a block, a key or a scope. When the block goes (an `{#if}` hides it, an item is removed, a route changes), the request is aborted and its writes are dropped. There is no controller to pass or to forget. A timeout is `Timeout`, a separate error from `Canceled`. `ctx.latest!` and `{#await}` cancel the older request, so a late reply never overwrites a newer one.

### Cookies, redirects and platform options

| Option | Web | Blitz, macOS, DVUI, Android |
|---|---|---|
| `credentials(Omit \| SameOrigin \| Include)` | fetch's `credentials` (default `SameOrigin`) | `Include`: the run's cookie jar (in memory, per run): a response's `Set-Cookie` is kept and sent back by the RFC 6265 domain, path, `Secure` and expiry rules. `Omit` and `SameOrigin` send and keep none |
| `redirect(Follow \| Error \| Manual)` | fetch's `redirect`; `Manual` gives an opaque response (status 0) | Blitz, macOS and Android: `Follow` (at most 20, http(s) only), `Error` (a redirect is `Network("redirect")`), `Manual` (the 3xx response with its `location`). DVUI follows at most 20 redirects as Blitz does and has no modes |
| `web({ mode, cache, keepalive, priority, integrity, referrer, referrer_policy })` | passed to `fetch` | Ignored. A native host prints one line to stderr per run when an app sets it |
| `file_body(id)` (a picked file) | yes | macOS: yes. DVUI: refused. Blitz: `Network("files: not on blitz")`. Android: `Network("files: not on android")` |
| `res.url` | the final URL after redirects | the same (macOS, Blitz and Android) |

Every host follows only http and https redirects. Blitz, macOS and Android drop the `authorization` header when a redirect changes the origin. The `boink-*` directives that `credentials`, `redirect`, `web`, `file_body` and `max_bytes` write are never sent to the server. A response with status 0 is an opaque no-cors response: only `Http.empty` and `Http.response` accept it, and it has no body or headers to read. Status text is not kept (HTTP/2 and 3 have none).

On Android the same `Http` runs on `HttpURLConnection`, and these rules apply:

| Rule | Android |
|---|---|
| Methods | GET, HEAD, POST, PUT, DELETE, OPTIONS, TRACE and PATCH. Any other method (`Http.Other("PROPFIND")`) gives `Network("method PROPFIND: not on android")` |
| Cleartext | A release APK allows HTTPS only. A debug APK also allows `http://127.0.0.1` and `http://localhost`. Any other `http://` URL gives `Network` with the platform's text |
| Permission | The APK asks for `android.permission.INTERNET` |
| Cookies | `Include` uses the run's cookie jar (the rules and the public suffix list of DVUI), in memory for the run. The jar is not in the storage file, so a restart is a new session |
| Body without a type | A POST with a body and no `content-type` gets one from the platform. Set `content-type` in the request |
| Transfers | `Http.open!` is `Network("HTTP transfers (Http.open!): not on Android yet")` |

### Streams and progress

`req.open!(io)` starts the request and gives a `Transfer` at once. `t.next!({})` gives the events in order: `Sent(progress)` while the request body goes out, `Head(head)` once, a `Chunk(bytes)` for each piece of the response, then `End`. `t.collect!(expect, report!)` reads the rest and calls `report!` with the `Progress` (`sent`, `send_total`, `received`, `receive_total`) after each event that moves it: an upload or a download with a progress bar. `body_stream(media_type)`, then `t.write!(chunk)` and `t.end_body!({})`, send a request body that the task writes while it goes out. `t.cancel!({})` aborts. A `Transfer` belongs to the scope that opened it, as a WebSocket does, and one task reads it. `open!` never retries.

On the web, streams use the add-on `stream.js` (release asset `roc-boink-stream.js`). A hand-written page passes it as the mount option `addons: { stream: () => import('./stream.js') }`. A request body stream needs Chromium (`duplex: "half"`, HTTP/2); another browser answers `Network("request streams: not in this browser")`.

### Tests

`Io.scripted` answers the requests of a task in a unit test. In a spec, `(stub-http ...)` with the options `:after <ms>` and `:chunks (...) :every <ms>` stages answers, and `(expect-request :url ... :method ... :count n)` checks what was sent ([docs/BOINK_SPECS.md](BOINK_SPECS.md) 6.22). Example: `examples/api_l3` (list, create with a 422, search with `latest!`, save with `first!`, a cancel button, retry, a streamed response, an upload with progress; `platforms/web/www/serve.mjs` answers its routes).

## Loads and the cache

A load is a value that a task gets, for example from a server. It is kept in a typed cache in the model, and it is declared in one line of the normal `<script>`:

```
<script lang="roc">
import core.Ctx
import core.Http
import core.Io
import core.Loaded

User : { id : U64, name : Str }

Model : { user_id : U64, users : Loaded(U64, User, Http.Error) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { user_id: 1, users: Loaded.empty({ keep: 50, max_age: 60_000 }) }

get_user! : U64, Io({}) => Try(User, Http.Error)
get_user! = |id, io| Http.get("/api/users/${id.to_str()}").send!(io, Http.as_json({}))

user = users.at(user_id).from(get_user!)
</script>
<main>
	{#await user}
		<p>Loading</p>
	{:then u}
		<h1>{u.name}</h1>
	{:catch e}
		<p>{Http.message(e)}</p>
	{/await}
	<button onclick={|_| users = user.reload()} disabled={user.loading()}>Reload</button>
</main>
```

| Part | What it is |
|---|---|
| `users : Loaded(U64, User, Http.Error)` | The cache: a field of the model, with the type of the key, of the value and of the error |
| `Loaded.empty({ keep, max_age })` | An empty cache. `keep`: about how many entries stay. `max_age`: the ms after which a value is due for a new load. 0: each mount loads. `U64.highest`: a value never gets too old |
| `user = users.at(user_id).from(get_user!)` | The load: "the entry `user_id` of `users`, from `get_user!`" |
| `{#await user}` or `{@load user}` | A mount. It keeps the entry loaded while it is there |

The app, a page, a layout and a component declare loads. The complete app of `examples/loads` shows a chain, a reload, an optimistic rename, a load for each row, a component and a routed app; `examples/dvui/loads` is the same in DVUI elements.

### The line of a load

| Part | Rule |
|---|---|
| `name` | Lower case, at the start of a line, with no type annotation. It is private to its file |
| `\|args\|` | For a key that comes from the caller: `member = \|id\| users.at(id).from(get_user!)` |
| `CACHE.at(KEY)` | A place of type `Loaded`: a field of the model, a layout's field in a page (`root.users`), a bind of a component |
| `KEY` | A value of the key type. It can have `?` in it (see "A key that waits") |
| `.from(BODY)` | A function `key, Io({}) => Try(value, [Canceled, ..e])`: a name, or a lambda with a block. It reads its key, its own names, functions of the file and imports. It reads no field and no other load: put a value that changes the result in the key |

Any other form around the chain (braces, an `if`) is the error LOAD. Put a choice in the key.

### What the name gives

| In the markup | Gives |
|---|---|
| `user` | The state, a `Remote`: `Idle`, `Loading`, `Ready(value)` or `Failed(error)` |
| `user.loading()`, `user.problem()`, `user.key` | About the load: whether one runs, the error of the last one, the key |
| `user.reload()`, `user.update(f)`, `user.set(value, time)`, `user.cancel()` | The new cache. Assign it: `users = user.reload()`, in a page `root.users = user.reload()`. A write to another cache is the error LOAD WRITE |
| `member(id)` | The state of a load with an argument |

A read starts nothing. A mount starts a load: `{#await user}`, or `{@load user}`. A mount also mounts the parents that its key needs, so `{#await projects}` alone loads the user too. If nothing in a file mounts a load that the file reads, `boink check` warns (LOAD NOT MOUNTED). A key that nothing mounts is `Loading` for ever. It is never `Idle`, and no request goes out.

`{@load user, team}` keeps loads mounted and has no parts. Use it for a value that only an attribute, a `{#match}` or a script function reads, and to load a value before the reader asks for it (`{@load next}`).

Two mounts of one key, and two loads of one key, send one request.

### `{#await}` on a load

`{#await user}` shows the pending part while there is no value, then `{:then u}`. Each part has one element. `{:catch e}` shows only when there is no value. A new key shows the pending part, or at once the value that the cache has.

When a reload fails, the settled part stays, with the old value. Nothing on the screen changes. So an app that wants to tell the reader adds a line:

```
{#await user then u}
	<div>
		<h1>{u.name}</h1>
		{#match user.problem()}
		{:case Ok(e)}<p>Not reloaded: {Http.message(e)}</p>
		{:case Err(_)}
		{/match}
	</div>
{/await}
```

| Differs from `{#await}` on a task | A load |
|---|---|
| The settled part | It follows the cache: `set`, `update` and a reload change the holes that read `u`. The elements stay, with the text of an input and the focus |
| A new key | The settled part is a new one |
| The part goes | The load goes on and fills the cache |
| `key=` | An error: the load has its key |
| `delay={ms}` | In the first `ms` the pending part is empty. There is no least time |
| Several loads | `{#await { user, projects }.Remote}`, one pending part, and `{:then p}` with `p.user` |

`{:then u}` is read-only: write the cache (`users = user.update(\|v\| { ..v, name: "New" })`). To start a second load early, mount it outside the first: an `{#await}` inside a `{:then}` starts only when the outer one is ready. `boink explain` notes this as LOAD WATERFALL.

### A key that waits

`user.ready()?` in a key is the value of `user`, or it stops the key there. The load is then in the state of `user`, and no request goes out:

```roc
user = users.at(user_id).from(get_user!)
projects = project_lists.at({ user: user.ready()?.id, open }).from(
	|k, io| Http.get("/users/${k.user.to_str()}/projects?open=${Str.inspect(k.open)}").send!(io, Http.as_json({})),
)
```

For a key with no selection, make it `Idle`: with `picked : Try(U64, [None])`, `chosen = users.at(picked ? \|_\| Idle).from(get_user!)`. `Idle` means "there is no key".

### In a script function

A load is a value that depends on the model. In the markup its name is enough; a function has no model but the one that it gets. So pass the state, or pass the model:

| The function needs | Pass | Call |
|---|---|---|
| The value or its state | the state: `f(user)` | `title = \|user\| user.map(\|u\| u.name).ready() ?? "..."`, and `{title(user)}` |
| `loading`, `problem` or `reload` | the model, `f(model)`, with `user(m)` in the function | `busy = \|m\| if user(m).loading() "Loading" else ""`, and `{busy(model)}` |

In a page, a layout or a component there is no `model`: `f({ root, params, open })` takes the place of `f(model)`, with the names that the load reads, also through its parents. A function that only gets the state needs no record, and does not change when the key of the load reads one more field.

`user(m)` starts nothing. A use with no model, `user` in a function, is the error LOAD NAME. In a task, read the key one time at the start, since a later `user(m)` can be another user:

```roc
rename! : Str -> (Io({}), Writer(Model) => Try({}, [Canceled]))
rename! = |name| |io, w| {
	id = w.read!(|m| user(m).key) ? |_| Canceled
	old = w.read!(|m| user(m).ready()) ? |_| Canceled
	set! = |n| w.write!(|m| { ..m, users: m.users.update(id, |u| { ..u, name: n }) })
	set!(name)
	match Http.put("/users/${id.to_str()}/name").body(Codec.text, name).send!(io, Http.as_text) {
		Ok(_) => {}
		Err(_) => set!(old.name)
	}
	w.write!(|m| { ..m, users: m.users.invalidate(id) })
	Ok({})
}
```

The template starts it with `ctx.at(model).run!(rename!("New"))`. This is an optimistic write: `update`, the request, the inverse `update` on failure, then `invalidate`. The `invalidate` is necessary, because the `update` drops the result of a load that runs.

### Pages and layouts

The cache is in a layout, and a page declares its loads on it: `user = root.users.at(params.id).from(Api.get_user!)`. A cache in the page's own model goes with the page, and is the error LOAD CACHE. Two files share a cache, not a load: each declares its own line, and one key is one request. To share the key and the function that loads, put them in a `.roc` module. A layout can give the state of its load to a page with an exported function, `team_state = \|m\| team(m)` in `<script public>`.

A task that must go on when the page goes, such as a save, runs on `ctx.top()`:

```
<button onclick={|_, ctx| ctx.top().at(u: root.users, l: root.project_lists).run!(save!(u.id, u.name, "New"))}>Rename</button>
```

Use `ctx.top()` for a save in a page. A task of `ctx.at` belongs to the page: if the reader leaves before the answer, the task ends there, and the changed value stays in the cache with no undo.

### The cache

| Call | Does |
|---|---|
| `c.at(key)` | The `Remote` of the key: `Ready` when there is a value, also while it loads again and after a failed reload. Else `Failed` when the last load failed. Else `Loading` |
| `c.loading(key)`, `c.problem(key)` | Whether a load of the key runs, and the error of the last load |
| `c.set(key, value, time)` | Puts a value loaded at `time` (Unix ms). The result of a load that runs is not used |
| `c.update(key, f)` | Changes a value that is there. Its age stays. The result of a load that runs is not used |
| `c.invalidate(key)`, `c.invalidate_if(\|k\| ...)` | Marks entries stale: a mounted load loads now, another at its next mount |
| `c.recheck()` | Each mounted load looks at the age of its entry again |
| `c.remove(key)`, `c.remove_if(\|k\| ...)` | Forgets entries. A shown one loads again |
| `c.cancel(key)` | The result of the load that runs is not used. A first load is then `Failed(Canceled)` until `invalidate`, `recheck`, `set` or `remove`. The request goes on to its end |

An entry loads at a mount, at a new key, and after `invalidate`, `recheck` or `remove`, when the entry is not there, is stale, has an error, or is older than `max_age`. A value that gets older while it shows does not load again by itself. A failure shows and does not load again by itself: the next mount, `invalidate` or `recheck` loads it. A load that fails at once does not run again in the next 100 ms.

`keep` is "about": it is a soft limit. A cache can hold up to twice as many entries before it drops the ones that are not shown, and a shown entry stays. `set` and `invalidate` drop nothing: a cache that only gets `set` calls grows, so use `remove_if`.

To load again when the window gains focus, or on a timer, write a subscription with a cache call:

```
<boink:window event="focus" on={|_| users = users.recheck()} />
<boink:every ms="30000" on={|_| users = users.invalidate_if(|_| Bool.True)} />
```

The hosts that have each trigger are in [RECIPES.md](RECIPES.md#load-triggers).

### Keys

A lookup finds the entry whose key is `==` to the given one, so two caches never mix.

| Key | Works |
|---|---|
| Numbers, `Str`, `Bool`, `{}`, tags, records and lists of these | Yes |
| `F64`, `F32` | Do not use a float as a key: two results that look equal can differ, and a NaN never loads |
| A type of your own | With an `is_eq` and a `to_inspect` that agree: equal keys print the same text, others do not |

Do not put a token in a key. The key is printed in the page. Read the token in the function that loads (from a cookie, or from a `Stored` value with `io`), and put the number of the session in the key. Or use a key type that compares and prints only that number:

```roc
Session := { number : U64, token : Str }.{
	is_eq : Session, Session -> Bool
	is_eq = |a, b| a.number == b.number

	to_inspect : Session -> Str
	to_inspect = |s| "session ${s.number.to_str()}"
}
```

A new token with the same number does not load again. A new number does.

### The clock

An entry has the time when its value was loaded. A value that a server render or `set` puts has the time that you give, which in a server render is the clock of the server. The device compares it with its own clock. If the server is ahead, the value stays fresh for longer; if it is behind, the value gets old sooner. If the clock of the device goes back, a failed entry does not load again until the clock is there again, unless you `invalidate` it.

### Static render and hydration

A static render runs no task. A load with no value renders its pending part and loads after the mount. To render a value on the server, `set` it in `init!`: `Loaded.empty(..).set(1, user, time)`. The page then starts with no request for it.

A load runs in a task, so an app with a load needs JSPI on the web ([Tasks](#tasks)).

### Come from `Query`

The first state of a key is now `Loading`, where it was `Idle`. `Idle` now means only that there is no key. A failed reload keeps the value, and `problem` has the error. The [CHANGELOG](../CHANGELOG.md) has the table of the old and the new forms.

### L3

`View.load(lens, of)` is the node of a load in a view. `of` gives the load from the model:

```roc
users : Lens(Model, Loaded(U64, User, Http.Error))
users = Lens.new(|m| m.users, |m, f| { ..m, users: f(m.users) })

user_of : Model -> Loaded.Load(U64, User, Http.Error)
user_of = |m| m.users.entry(m.user_id).from(get_user!)

view =
	el("main", [], [
		View.load(users, user_of),
		text_of(|m| match user_of(m).state() {
			Idle | Loading => "loading"
			Ready(u) => u.name
			Failed(e) => Http.message(e)
		}),
	])
```

The node starts the task on `Ctx.root`, so the load lands also when the node goes first. In the view of an `each` item the lens starts at the item, so the load ends with the item: put the node in the parent, or use a template.

## Storage

`Stored(a)` (`import core.Stored`) is a typed value in the app's storage: its name, its area and its codec. The codec is chosen once where the key is made, so a call site names the key and nothing else. There is no string key API.

```roc
theme : Stored([Light, Dark])
theme = Stored.local("prefs.theme", Codec.json({}))

laps : Stored(List(I64))
laps = Stored.local("prefs.laps", Codec.msgpack({}))
```

| Part | Names | Rule |
|---|---|---|
| Key | `Stored.local(name, codec)`, `Stored.session(name, codec)` | `local` is kept across starts (web `localStorage`, the app's storage file, UserDefaults). `session` is kept until the app quits (web `sessionStorage`: one per tab, copied into a tab opened from it; process memory on native) |
| Codec | `Codec.json({})`, `Codec.msgpack({})`, `Codec.text`, `Codec.or_older(new, older, upgrade)` | `json` and `text` keep readable text. `msgpack` keeps bytes (base64 text in `localStorage`); values that boink 0.0.7 stored still restore. For MessagePack bytes without a key (`MsgPack.encode`, `MsgPack.parse`), the app imports the package [roc-msgpack](https://github.com/Karakatiza666/roc-msgpack). A type with no codec is a compile error |
| Read | `ctx.load!(stored, reply)`, `io.load!(stored)` | `Err(Missing)`, `Err(Invalid(why))` or `Err(Failed(why))`. `Failed` is also the answer when the browser blocks site data (web): each storage operation gives it, and the app goes on |
| Write | `ctx.store!(stored, value, reply)`, `io.store!(stored, value)` | `Err(Quota)` when the store is full, `Err(Unencodable(why))`, `Err(Failed(why))`. Every write has a reply, so a lost write is a choice in the code (`\|_\| \|m\| m`) |
| Others | `ctx.forget!`, `ctx.stored_keys!(area, reply)`, `ctx.clear_stored!(area, reply)`, `ctx.durable_storage!(reply)` | The `io` twins return the `Try` |
| Lock | `io.exclusive!(name, body!)` | Runs `body!` while no other task, tab or process of the app holds the lock `name`: a read-modify-write of a stored value across tabs and processes. It waits (a cancel ends the wait with `Canceled`), and the lock is free when `body!` returns or its task ends. A nested take of the same name in one task is `Err(Failed(why))` at once. On Android the lock works inside the process only. [Recipe](RECIPES.md#exclusive-sections-a-counter-and-a-rename-across-tabs-and-processes) |
| Words | `Stored.describe(problem)` | An English line for a banner or a log |

### Keep a model value: `View.persist`

`View.persist(stored, lens, on_problem)` is a view node that keeps the model value at `lens` in `stored` while the node is mounted:

- At mount it reads the key. A stored value replaces the model's value. A missing key keeps the model's value, so the initial model value is the only default. Nothing is written at mount.
- After each change of the value it stores the new value.
- When another tab changes the key (the web `storage` event), the value goes into the model. When another tab removes the key, `on_problem` gets `Removed`, and the model keeps its value.
- A read or write error goes to `on_problem(problem, model)`.

```roc
view =
	el("main", [], [
		View.persist(Prefs.theme, theme_lens, note_problem),
		View.persist(Prefs.laps, laps_lens, note_problem),
		Stopwatch.view({}),
	])

note_problem : Stored.Problem, Model -> Model
note_problem = |p, m| { ..m, banner: Stored.describe(p) }
```

In a `.boink` template the same node is an element. The `bind:` path gives the lens, as for any bind:

```
<boink:persist stored={Prefs.theme} bind:value={prefs.theme} onproblem={|p| banner = Stored.describe(p)} />
```

The element has no children and takes `stored` (a `Stored` key built once, reading no model or local name), `bind:value` (a path of the model) and `onproblem` (changes the model only, no `Ctx`). Each is required. It goes in the template of an app, not in an `{#each}`, the content of a component use or a part of an `{#await}`: it keeps one model path while it is mounted. Any other use is the error PERSIST.

`persist` runs replies only, so it works where tasks do not (a browser without JSPI). Example: `examples/storage_l3/app.roc`.

| Case | What to do |
|---|---|
| A field is added | Nothing, when the field is optional (`?:`) or `Try(_, [Missing])`. Old values still read |
| A field is removed | Nothing. Both formats skip fields the type does not have |
| A rename, a new tag payload, a new meaning | `Codec.or_older(new, older, upgrade)`: when the new codec does not read the bytes, the older one does and `upgrade` maps the value. The next store writes the new form |
| Bytes that decode with nothing | `Invalid(why)` in a read. `persist` reports `Invalid` and keeps the model's value. The bytes stay until the next store replaces them |
| A new version of the key | A new key name. A value has no version byte |

### Platforms

| Platform | `local` | `session` | Another tab or process |
|---|---|---|---|
| Web | `localStorage` under the prefix `storagePrefix` (the mount option; a site from `boink build` sets `<base>:`), so two apps on one origin do not meet | `sessionStorage` | The `storage` event reaches `persist` |
| Blitz, DVUI | One file, `boink-storage.json`, in the data directory (`$XDG_DATA_HOME/<app name>`). A store replies when the atomic write is done. The two hosts of one app read the same file | Memory until the app quits | The host looks at the file every 200 ms. When another window or process wrote it, the keys whose value differs reach `persist`; the app's own writes do not |
| macOS | UserDefaults: the dictionary `boinkStorage` of the app's defaults, or of the suite that `BOINK_STORAGE_SUITE` names | Memory until the app quits | The host observes the key `boinkStorage` (KVO). A key that another process changed, for example with `defaults write`, reaches `persist`; the app's own writes do not |
| iOS | UserDefaults: the dictionary `boinkStorage` of the app's standard defaults. The host reads it before the app starts and writes each change to the defaults at once | Process memory. iOS can end a suspended app, and the app then starts with an empty session area | None. An app is one process, and the host does not read the defaults again, so a change from outside is not seen |
| Android | One file, `storage.bin`, in the `boink` directory of the app's files directory (`filesDir/boink/storage.bin`). The host reads it before the app starts, and writes the whole file again, atomically, on a background thread after each change. When the app stops, the host waits for the last write (at most 2 s) | Process memory. Android can end a background process: the app then starts with an empty session area | None. The host has one process for each app and does not look at the file again, so a change of the file from outside is not seen |

macOS, iOS and Android have no quota: a store never answers `Quota`. A cookie is not in the store (see [HTTP on each platform](RECIPES.md#http-on-each-platform)).

## Forms

A form is a `Form(Draft, Code)` field of the model. The draft is a record that the inputs bind to. Its `check` method says what is valid, and the form derives the issues from it on every read. In a `.boink` template, `bind:` on a path under `F.draft` is all the wiring a field needs. Example: `examples/form` (a sign-up form with an async name check, a submit that maps a 422 onto its fields, rows with keys and a draft save).

```roc
Draft := { name : Str, email : Str, agree : Bool, rows : List(Row) }.{
	check : Draft -> Checked.Report(User, [Taken])
	check = |d| user.report(d)
	is_eq : _
}

user : Schema(Draft, User, [Taken])
user = Schema.object(
	|d| {
		name: Text.new({}).trim().min_len(2).at("name", d.name),
		email: Text.new({}).trim().email().at("email", d.email),
		agree: Value.new({}).accepted().at("agree", d.agree),
		rows: row.list(|r, _| r.id).at("rows", d.rows),
	}.Checked,
)
```

```
<form onsubmit={|_, ctx| ctx.at(signup).run!(|io, w| Form.submit!(w, io, spec))}>
	<input bind:value={signup.draft.name} />
	<small>{message(signup, "name")}</small>
	<input type="email" bind:value={signup.draft.email} />
	<label><input type="checkbox" bind:checked={signup.draft.agree} /> I agree</label>
	<button type="submit">Save</button>
</form>
```

### Rules: `valid`

The `valid` package (`import valid.Text`, `Num`, `Value`, `Date`, `Time`, `Schema`, `Checked`) builds `check`. A rule list for one field gives its issues and its hint (the native attributes). A record of fields combines with the record builder (`{ ... }.Checked`).

| Module | For | Rules |
|---|---|---|
| `Text` | `Str` | `trim`, `lower`, `required`, `min_len`, `max_len`, `email`, `url`, `one_of`, `check(f, code)`, `rule` |
| `Num` | a number type, as `Bind.Entry(n)` | `min`, `max`, `step`, `check`, `rule`, `optional` |
| `Value` | any type | `accepted` (a checkbox), `one_of`, `check`, `rule` |
| `Date`, `Time` | ISO date and time values | `Date.from_str`, `Time.from_str`, order with `is_lt` |
| `Schema` | a record or a list | `object`, `list(key)`, `min_items`, `max_items`, `map`, `try_map`, `refine`, `parse_with!` |

A field is wrapped with `.at("path", value)`. A row of a list is keyed by its own key (`rows.r2.label`), so an issue stays on its row when rows move. `Checked.en(code, custom)` gives English words for a code; your own reasons go in `Custom(e)`.

### What boink wires

A `bind:` whose path is `F.draft.<rest>` is a form bind. boink adds (the full list: [docs/BOINK_SCHEMA.md](BOINK_SCHEMA.md) 27):

| Addition | Effect |
|---|---|
| `F.edit(key)` after the write | An effect's finding at that field is gone; a 422 that answers an older send does not come back to it |
| `F.touch(key)` on blur (on the change of a choice) | The field's issues show only after the field was visited or the form was submitted |
| `aria-invalid`, `name`, `novalidate` | Set on each field and `<form>`, unless you give them |
| `required`, `minlength`, `maxlength`, `min`, `max`, `step` | The native attributes from the rules, from `F.hint(key)`, on the inputs they mean something on |
| A focus effect | After a refused submit the focus moves to the first invalid field (`[aria-invalid="true"]`) |

Wiring that you write is yours: a handler of the same event as a bind runs with it as one act, the bind's write first.

| Check | When |
|---|---|
| FORM PATH | A literal path in `F.issues("p")`, `hint`, `touch`, `edit` or `Form.check_later!` that is not a field of a form bind of `F` |
| BUTTON TYPE | A `<button>` with no `type` in a form with form binds (it would submit the form) |
| RESET | `type="reset"` in such a form |
| FORM STATE (warning) | Nothing reads `F.state`: a failed submit would show nothing |

### Submit, async checks, server errors

| Need | Code |
|---|---|
| Submit | `Form.submit!(w, io, spec)` in `ctx.at(form).run!(...)`. It checks, runs the async checks, sends, and keeps the outcome in the form. A second submit while one is out does nothing |
| What a submit sends | `Form.Spec`: `send!` takes the checked output and gives `Try({}, Http.Error)`; `later` lists async checks |
| Async check | `later: [{ path: "name", wait: 300, run!: name_free! }]` and `oninput={\|_, ctx\| ctx.at(f).latest!("name", \|io, w\| Form.check_later!(w, io, spec, "name"))}`. `wait` is a debounce in ms. `f.checking.contains("name")` is true while it runs |
| A 422 | A body `{ errors: [{ path, message }] }` becomes `Server(message)` issues at the paths. `pointer` (a JSON pointer such as `#/rows/1/label`) stands for `path`, and `detail` for `message`. A path may use row indexes (`rows.1.label`): the form maps it to the row key |
| Save without a check | `Form.save!(w, io, put_draft!)` (a draft) |
| State | `f.state` is `Editing`, `Sending`, `Sent` or `Failed(problem)`; `f.draft == f.initial` says whether it is clean; `f.submits` and `f.focus` count |
| Show an issue | `f.issues("email")`: the issues under a path, only of visited fields |

### Typed binds

A `bind:` binds the type of the field it names, and the field must hold every value its input can produce. boink reads the field's declared type and picks the conversion, in forms and outside them.

| Input | Field type | Note |
|---|---|---|
| text, `email`, `textarea`, ... | `Str`, or `Bind.Entry(t)` | `Entry(t)` is `Try(t, [Empty, Bad(Str)])`: what the user typed is kept when it is not a value yet |
| `type="number"` | `Bind.Entry(n)`, `n` a number type | A `Str` is the error BIND TYPE: the browser turns bad text into "" |
| date, time, `datetime-local`, `month`, `week` | `Bind.Entry(Date)`, `Bind.Entry(Time)` | |
| `type="range"` | a number type | |
| checkbox | `Bool` | `onchange` gets a `Bool` too |
| `select` | the type of its options' `value={...}` (a tag union, a record, a number) | `select multiple`: `List(t)` |
| radio group, checkbox group (`bind:group`) | the values' type, or `List` of it | |

```
<select bind:value={plan}>
	<option value={Free}>Free</option>
	<option value={Pro}>Pro</option>
</select>
<input type="number" bind:value={qty} />   <!-- qty : Bind.Entry(U8); read it with `qty ?? 1` -->
```

A refused pair is a compile error that names the fix ([docs/BOINK_SCHEMA.md](BOINK_SCHEMA.md) 28 lists them all).

### Platforms and cost

| Platform | Forms |
|---|---|
| Web, Blitz | Everything above. On Blitz the focus effect works, and so does `ctx.focus!` from a task or an effect (it is applied after the task ran). Blitz checks only `required` of the native constraints (on text fields, `textarea`, checkbox and radio) and shows no browser message |
| macOS | Binds with touch on blur, edit, the invalid state of a field, focus on the first invalid field, typed binds, and `maxlength` of a text field from the rules |
| DVUI | Binds with touch on blur (a text input) or on change (`checkbox`, `toggle`, `slider`, `select`, `radio_group`), edit, the invalid state of a field (the error border, and the invalid flag for screen readers on a text field), focus on the first invalid field, and `maxlength` of a text input from the rules. The fields go in a `<form>`: Enter in a text input with no `onsubmit` of its own, or a click of a `<button submit>`, sends `submit` to it. Example `examples/dvui/form` |

`Form.issues` and `Form.hint` run the draft's `check()` on each call. A form with many fields or rows therefore runs `check()` many times per keystroke: about 0.2 ms for 4 fields, 0.6 ms for 10 rows and 5 ms for 50 rows in a release build (a check build is about 4 times slower). Keep very long forms in pages or sections, or call `check` once in your own hole and read the result.

## Routing

A `routes/` directory next to `app.roc` (`src/routes/`) is the route tree. A `routes/` with no file in it, or with hidden files such as `.gitkeep` only, is not a route tree. boink reads it and writes the typed `Route` module and the router template `Routes` into `.boink/<app>/`. `boink new my-app --routes` starts a routed web app; add `--platform=blitz` or `--platform=dvui` for a routed desktop app. Example: `examples/routes` (pages, layouts, a typed parameter, an optional segment, rest segments, a group, a guarded page, data with `{#await}`, typed search, titles). Routed apps run on web, Blitz, DVUI, macOS, Android and iOS. DVUI has no `<a href>` links: move with `Router.push!` ([Routes in a DVUI window](#routes-in-a-dvui-window)).

```
src/app.roc
src/routes/
  Layout.boink                  the root layout; its state is the name `root`
  Page.boink                    /                 -> Index
  about/Page.boink              /about            -> About
  posts/Layout.boink            its state is the name `posts` below it
  posts/Page.boink              /posts            -> Posts
  posts/new/Page.boink          /posts/new        -> PostsNew
  posts/[id=U64]/Page.boink     /posts/42         -> PostsId({ id : U64 })
  posts/[...rest]/Page.boink    /posts/x/y        -> PostsRest({ rest : List(Str) })
  [[lang]]/docs/Page.boink      /docs, /fr/docs   -> LangDocs({ lang : Try(Str, [Missing]) })
  (auth)/Layout.boink           a layout level with no URL segment
  (auth)/login/Page.boink       /login            -> Login
  [...path]/Page.boink          anything else     -> Path({ path : List(Str) })
```

| Rule | Detail |
|---|---|
| Role files | `Page.boink` is a URL. `Layout.boink` wraps what is below it and shows its pages with `{@render children()}`. Any other file in `routes/` is the error ROUTE FILE |
| Segments | `about/` static. `[slug]/` a `Str`. `[id=U64]/` a typed parameter: any integer type, or a type with `from_str` and `to_str`. A segment that `from_str` refuses does not match, and the next pattern is tried. `[[lang]]/` optional, `Try(T, [Missing])`. `[...rest]/` the rest of the path, `List(Str)`, the last directory of its branch. `(group)/` a layout level with no segment |
| Priority | Static, then typed, then `Str`, then optional, then rest. Two pages with one pattern: ROUTE CLASH |
| Names | The tag of a page is its static segments and parameter names in UpperCamel (`posts/[id=U64]` is `PostsId`, `/` is `Index`). A bad or repeated name is ROUTE NAME. A layout's state name is its directory in snake case (`posts`, `auth` for `(auth)`, `root` for the root) |
| Not found | A root `[...path]` page is the app's not-found page. Without one, `Route` has `NotFound(Str)` and boink warns ROUTE FALLBACK |
| `Route` | `Route.parse(url)` and `Route.href(route)`. A link to a missing page, or with a parameter of the wrong type, is a type error. A trailing `/` is ignored by `parse` and never written by `href`. Segments are percent-decoded and encoded |
| One root | A part of an `{#await}` or `{#match}`, in a page as anywhere, is one element or block: two top-level nodes are the error ONE ROOT. Wrap them in an element (a page that wants a title and a body puts both in one `<article>`) |

### A page and a layout

A page is a template. Its names:

| Name | Type | Writable | What |
|---|---|---|---|
| The fields of `Model` | the page's own | yes | Page state. `init : Params -> Model` runs when the route becomes this page or its parameters change. A change of the query or fragment keeps the state |
| `params` | the page's parameter record | no | From the route |
| `route` | `Route` | no | The current route (`class:active={route == About}`) |
| `nav` | `Router.Nav` | no | `nav.url`, `nav.at`, `nav.held`, `Router.can_back(nav)`, `Router.search(nav, codec)` |
| One name per ancestor layout (`root`, `posts`, `auth`) | that layout's `Model` | yes | State of the subtree. `init` runs once, when the app starts, and the state lasts as long as the app: it is the same after the reader leaves the subtree and comes back |

Data has no router loader. A page loads with `{#await}` and `Http`, and the await restarts when `params` change and aborts when the page goes:

```
{#await |io| post!(params.id, io)}
	<boink:title>Loading post {params.id}</boink:title>
	<p>Loading</p>
{:then p}
	<boink:title>{p.title}</boink:title>
	<article><h1>{p.title}</h1><p>{p.body}</p></article>
{:catch err}
	<p>{Http.message(err)}</p>
{/await}
<a href={Route.href(PostsId({ id: params.id + 1 }))}>Next post</a>
<button onclick={|_, ctx| Router.push!(ctx, Route.href(Index))}>Home</button>
```

Work that must outlive the page (save on leave) starts on `ctx.root()` (see Tasks). A layout's await keeps running while a child page changes.

`Router.reset!(ctx, urls)` sets the whole history, the first URL first, and shows the last one: a log-out (`Router.reset!(ctx, [Route.href(Login)])`) or a jump with pages below it. The entries at the start that have the same URL stay; on a phone their screens keep their state. The browser cannot write its history: on the web it is a `Router.replace!` with the last URL.

### One app on several element sets

Web and Blitz (HTML elements), Android and iOS (mobile elements), DVUI and macOS each have their own elements. An app that runs on more than one element set has one app directory for each. The directories import the same Roc modules from a shared package, and each has its own `routes/`.

```
shared/
  main.roc          package [Posts] {}
  Posts.roc         Roc logic for all
web/src/            web and Blitz
  app.roc
  routes/
    Page.boink
    posts/[id=U64]/Page.boink
mobile/src/         Android and iOS
  app.roc
  routes/
    Page.boink
    posts/[id=U64]/Page.boink
```

| Point | Rule |
|---|---|
| Shared code | Each `app.roc` names the package in its header (`shared: "../../shared/main.roc"`), and a page imports a module of it (`import shared.Posts`) |
| `Route` and the URLs | boink makes `Route` from the `routes/` of each directory. Directories with the same names give the same `Route` and the same URLs |
| Guards | A guard is in the page of each directory. Its logic can be a function of the shared package |

### Guards

A page can have a `guard : Params, Layouts -> [Show, Redirect(Route)]` in its `<script>` ([a name that boink knows](#the-names-that-boink-knows)). `Layouts` is the record of the ancestor layout states. The router checks it again after every write it reads: when a log-out makes the verdict `Redirect(Login)`, the URL is replaced with the login, and a guarded page is never shown to a signed-out user.

```roc
guard : {}, { root : RoutesLayout.Model, posts : RoutesPostsLayout.Model } -> [Show, Redirect(Route)]
guard = |_params, layouts| if (layouts.root.user == "") Redirect(Login) else Show
```

### Holding a leave: `<boink:leave>`

`<boink:leave when={draft != ""} holds={Path} />` is in any template, routed or not. (L3: `View.leave(level, |m| bool)`.) While one is mounted with `when` true, the app is guarded:

| Leaving by | What happens |
|---|---|
| An in-app navigation (a link, `Router.push!`, Back) that changes a held part | The host does not do it. `nav.held` is `Held(event)`, and the app shows its own question. `Router.proceed!(ctx, nav)` does the held navigation once. `Router.stay!(ctx, nav)` drops it |
| Closing the tab, a reload, another origin, `Router.load!` (web) | The browser's own `beforeunload` question (its text cannot be changed) |
| The system Back, the back gesture and the bar arrow of a phone | A guarded page holds it: the app shows its own question and answers it with `Router.proceed!` or `Router.stay!`. See "The native stack on a phone" |
| Closing the window, quitting (Blitz) | A "Discard unsaved changes?" dialog with Discard and Cancel, once for each guarded window. A window with an `on_close` handler runs the handler instead: the app decides there |
| Closing the window (DVUI) | A "Discard unsaved changes?" box over the main window with Discard and Cancel (Escape is Cancel); Discard ends the app. A window with an `onclose` handler runs the handler instead. On macOS, Cmd+Q asks too. A signal (`SIGTERM`, `SIGINT`) ends the app |

`holds` is the finest part of the URL whose change counts: `Path` (the default: only the path, so search as you type and query tabs are never held), `Query` (path or query) or `Fragment` (any change). Use `Query` only when a query change discards work. On DVUI the guard holds the router's moves (`Router.push!`, `replace!`, `go!`, `reset!`, Back and Forward) and the close of the window. On macOS (MS-L1) the guard holds the router's moves, shows the edited dot of the main window, and makes the close of the main window and Quit ask "Discard unsaved changes?" first (`platforms/macos/engine/lifecycle.zig`).

### Routes in a DVUI window

A routed DVUI app has the same `routes/` tree, `Route`, guards, `Router` commands and `nav` as a web app. `boink new my-app --routes --platform=dvui` writes one, and `examples/dvui/routes` is an example. The root layout holds the window, and its buttons move between the pages:

```html
<window title="Routes" size="480 320">
	<column pad="16" gap="8">
		<row gap="8">
			<button id="home" disabled={route == Index} onclick={|_, ctx| Router.push!(ctx, Route.href(Index))}>Home</button>
			<button id="about" disabled={route == About} onclick={|_, ctx| Router.push!(ctx, Route.href(About))}>About</button>
		</row>
		{@render children()}
	</column>
</window>
```

| Point | On DVUI |
|---|---|
| Start URL | The first argument of the app when it starts with `/` (`./app /about`, or `boink dev app.roc -- /about`), else `/` |
| Back and Forward | Alt+Left and Alt+Right, and the mouse buttons 4 and 5. A text field that has the focus keeps Alt+Left and Alt+Right for itself |
| History | It lives in the window, and it is gone when the app ends. Back does not restore the scroll position of a page |
| `<boink:title>` | Sets the title of the window |
| `Router.load!` | An `http` or `https` URL opens in the system browser |
| Guarded leave | See [Holding a leave](#holding-a-leave-boinkleave) |
| Not there | `<a href>` links, `--url-scheme`, and the screens, sheets and tabs of a phone |

### The native stack on a phone

In a routed app for `android` or `ios`, each open page is a screen of a stack, with no declaration: `routes/` is all that it takes. The pages are the same files as on the web. On Android the container is Android's own (Navigation 3): a push and a pop play the system transition, and the back gesture shows the page below while the finger moves. On iOS it is UIKit's navigation controller: the system bar, the push transition, the swipe from the left edge and the long press of the Back button (a list of the screens below). The example is `examples/android/routes`; the same `routes/` builds for `ios`.

| On a phone | What |
|---|---|
| A push | The page below stays mounted, with its state, its tasks, its `<boink:every>` and the URL of its own entry. Back shows it as it was: `init` does not run again |
| A replace | The page changes in place, with no transition |
| A push of the URL that is already on top | Ignored |
| `Router.go!(ctx, -3)` | One transition from the top to the target |
| The root layout | Mounted once, around the stack. Keep it thin: a palette, not a header |
| Layouts below the root | Mounted in each screen. Their state is one record, shared by the screens; an `{#await}` in such a layout runs once for each screen |
| The memory | Each open page stays mounted. A write costs the same calls at any depth; a push and a pop cost more on a deep stack |

Each screen has a bar. Its title is the `<boink:title>` of the page, and every screen but the first has a Back arrow. `<bar>` sets the rest, anywhere in the page:

```
<boink:title>Posts</boink:title>
<bar size={Large}>
	<button onclick={|_| shown = 0}>Clear</button>
</bar>
```

| `<bar>` | What |
|---|---|
| Its `<button>` children | The buttons of the bar. A button with a `variant` keeps that look |
| `size={Large}` | The large title bar |
| `<bar hidden />` | This screen has no bar |

The first screen has no bar when it has no title and no bar buttons.

#### Back

The system Back (key, button or gesture) and the arrow of the bar go one screen back, as `Router.go!(ctx, -1)` does. On the first screen the Back leaves the app, as Android does with any app. An app with no routes keeps the system Back as it is.

iOS has no system Back. The Back button of the bar, the swipe from the left edge and VoiceOver's escape gesture go one screen back; a long press of the Back button goes back to the screen that you pick, in one move. Under a `<boink:leave>` draft the swipe does not start, and the Back button asks the page.

A `<boink:leave>` on a stack holds only what drops its page:

| Move | Held |
|---|---|
| A push over a page with a draft | no: the page stays below, with its draft |
| Back from a page with a draft | yes. The gesture shows no preview, and the page asks |
| A Back of several pages over one with a draft | the stack goes back to the topmost page with a draft, and the rest is held there |
| A replace of the page | by the `holds` rule above |
| Back on the first screen | never: no system lets an app refuse to leave. Keep a draft in `<boink:persist>` |

`Router.stay!(ctx, nav)` keeps the page. `Router.proceed!(ctx, nav)` does the held move.

#### What else the host does

| Case | What happens |
|---|---|
| A push | The focus goes and the keyboard closes. Back does not open it again; the text stays |
| A second tap on a button that pushes | Dropped, as each event of a covered screen is |
| The screen turns | The stack, the drafts and the scroll stay |
| The system ended the process in the background | Android: the new process pushes the saved URLs before the first frame, so Back goes through them. iOS: the app starts again at its first page. Page state is made by `init`; keep what must live in `<boink:persist>` |
| A screen reader | It reads only the screen on top, and gets its title as the name of the screen |
| A link to another app | `Router.load!(ctx, url)` opens `http:`, `https:` and `mailto:` links with the system |

#### Links into the app

An Android app can open `notes://posts/3` links. Give the scheme when the APK is made:

```sh
URL_SCHEME=notes sh <platform>/android/apk.sh apk out arm64-v8a=app-arm64.a
adb shell am start -a android.intent.action.VIEW -d notes://posts/3
```

An iOS app gets its scheme when it is linked, and the simulator opens a link with `simctl`:

```sh
scripts/ios.sh link sim app.a Notes.app --scheme notes
xcrun simctl openurl booted notes://posts/3
```

The URL after `NAME://` is the app's URL: `notes://posts/3?x=1` is `/posts/3?x=1`. A link is untrusted input, so one with a user, a port, a space, a control character or a backslash, or over 2 KB, is dropped. An unknown URL shows the not-found page, and a page guard applies as always.

A link opens its page with the pages above it in `routes/` below it, so Back goes up through the app. `notes://posts/3` of `routes/Page.boink`, `routes/posts/Page.boink` and `routes/posts/[id=U64]/Page.boink` gives the screens `/`, `/posts`, `/posts/3`. A directory with no page adds no screen.

| The app | What happens |
|---|---|
| Not running | It starts with these screens, on its first frame |
| Running | The stack becomes these screens, as `Router.reset!`: the screens at the start with the same URL stay, with their state |
| A screen that goes has a `<boink:leave>` draft | The link is held. The stack goes back to that screen, and its page asks |

A router that you write by hand gets a link as the text `link\nURL` on `boink.nav`: `Router.link(e)` reads the URL. Send `Router.reset!` with the URLs you want.

#### Sheets and covers

A page opens as a sheet or a cover when its `<script>` has a `screen` value. A page with none is a push.

```
<!-- routes/compose/Page.boink -->
<script lang="roc">
import mobile.Mobile
screen : Mobile.Screen
screen = { present: HalfSheet }
</script>
```

| `present` | On Android | On iOS |
|---|---|---|
| `Push` | The default: a screen of the stack | The same |
| `Sheet` | A bottom sheet at the full height | A sheet at the large detent |
| `HalfSheet` | A bottom sheet at half the height. The user can drag it up to the full height | A sheet at the medium detent, with a grabber. The user can drag it to the large detent |
| `Cover` | It covers the window and slides in from the bottom. No drag closes it | A full-screen cover. No drag closes it |

A sheet or a cover is an entry of the stack with its own URL, so `Router.push!` opens it and Back closes it. The page below stays mounted, with its state.

| Close | What |
|---|---|
| Back (key, button or gesture), `Router.go!(ctx, -1)` | One screen back. On the first screen of a sheet or a cover, it closes it |
| The close (X) of the bar | Shows in place of the Back arrow on the first screen of a sheet or a cover. A cover always has its bar; `<bar hidden />` removes it, and the page then gives its own way out |
| A drag down, a tap above the sheet | Close the sheet with all the pages pushed in it. On iOS a draft keeps the sheet in place, and the page asks |

A push from a sheet or a cover opens the new page in it, with the push transition. A `<boink:leave>` in a sheet holds each close as it holds a Back: the sheet moves back to its place, and the page asks its question. The first page of the app is always a plain screen, also when its route has a `screen` value. Declare `screen` only in the pages of a phone app: the web targets have no `Mobile` module, and an app for several element sets has one app directory for each ("One app on several element sets"). The example is `examples/android/sheets`.

### Tabs

A routed app for `android` or `ios` gets native tabs when the root layout, `routes/Layout.boink`, has a `tabs` value in its `<script>`. Each entry is the route of the first page of the tab, the title and the icon (`Mobile.Tab(Route)`):

```
<!-- routes/Layout.boink -->
<script lang="roc">
import mobile.Mobile
import Route

tabs : List(Mobile.Tab(Route))
tabs = [
	{ route: Index, title: "Home", icon: "house" },
	{ route: Search, title: "Search", icon: "magnifyingglass" },
	{ route: Profile, title: "Profile", icon: "person" },
]
</script>
<column>
	{@render children()}
</column>
```

The pages do not change. On Android the app shows a Material navigation bar below the pages; on iOS, the system tab bar. Each tab has its own stack, with all the rules of the native stack above. The web targets have no `Mobile` module, so `tabs` is in the mobile app only. The example is `examples/android/tabs`.

A tab owns its root URL and the URLs below it, at a `/`. When two tabs match, the longest root wins. The root `/` owns only itself. With the tabs above, `/profile/edit` is a page of Profile, and `/posts/3` has no owner.

| Move | What happens |
|---|---|
| A tap on another tab | That tab shows, with its pages, their state and their scroll. The first time, it opens its root page |
| A tap on the tab that shows | Nothing |
| A push of a URL that no tab owns | The page opens in the tab that shows |
| A push of a URL of another tab | That tab is selected, and the page is pushed there. If it is on top there already, the tab is only selected |
| Back, or `Router.go!(ctx, -1)`, on the first screen of a tab that is not the first tab | The first tab is selected |
| Back on the first screen of the first tab | The app is left |
| `Router.reset!` and a link into the app | The tab of the last URL of the list is selected, and the list becomes its stack. Pages of other tabs are left out of the list. If no tab owns the last URL, the list goes to the tab that shows |

A `<boink:leave>` belongs to the tab of its page. A change of tab is not held, because the page stays. If a page waits with its question and the tab changes, the held move ends.

After the system ends the process in the background, the app comes back with the stack of each tab and with the same tab selected.

#### Tab icons

`icon` is the `asset` of an `image`. An image of the app with that name is used first (on Android a drawable). Otherwise it is a system symbol: on iOS the SF Symbol of that name, on Android a Material symbol, by its Material name or by the SF Symbol name. Android has these symbols:

| Material name | SF Symbol name |
|---|---|
| `home` | `house` |
| `person` | `person` |
| `search` | `magnifyingglass` |
| `favorite` | `heart` |
| `star` | `star` |
| `list` | `list.bullet` |
| `add` | `plus` |
| `info` | `info.circle` |
| `notifications` | `bell` |
| `settings` | `gearshape` |

A name that is not in the table and is not an image of the app shows no icon. `<image asset="name" />` in a page follows the same rule on Android.

### Images on a phone

`<image>` on `android` and `ios` draws an image of the app (`asset`, see [Tab icons](#tab-icons) for the names) or a remote image (`src`):

```
<image asset="logo" />
<image src={post.photo} placeholder="star" width={Fixed(120)} aria-label="Photo of the post" />
```

| Attribute | What |
|---|---|
| `src` | The URL of the image, `https`. It takes the place of `asset`. An empty `src` shows the placeholder |
| `placeholder` | An asset name. It shows while the image loads. With no `placeholder` the place is empty |
| `width`, `height` | With no size the image has its natural size (one pixel is one dp or point), and it is never wider or higher than its place. With one of them the image keeps its shape |
| `aria-label` | The name of the image for a screen reader |

| State | What shows |
|---|---|
| Loading | The placeholder |
| Loaded | The image |
| Failed (no network, a status that is not 200, more than 16 MB, not an image) | A broken-image mark. The next time that the element is mounted, it loads again |

The host keeps each image in memory and on disk (at most 50 MB, the image with the oldest use goes first, and the system can empty it). The URL is the key: a later load of the same URL, also after a restart of the app, does not ask the server. So give a changed image a new URL. A response with `Cache-Control: no-store` is not written to the disk. A large image is decoded at the size that its box needs. Cookies are not sent. A release build logs no image URL. A debug build (on iOS, an app of the simulator) logs the URL without its query and fragment.

A phone refuses `http` without TLS. Only a debug build of Android permits it, for `127.0.0.1`, `localhost` and `10.0.2.2` (the development computer, seen from the emulator).

### Dialogs

A `<dialog>` shows an alert while it is mounted, so `{#if}` opens and closes it. Its `title` is the title of the alert, the text of its `text` children is the message, and its `button` children are the actions:

```
{#if asked}
	<dialog title="Delete the draft?" onclose={|_| asked = Bool.False}>
		<text>The text that you wrote goes.</text>
		<button role="cancel" onclick={|_| asked = Bool.False}>Keep</button>
		<button role="destructive" onclick={|_| { asked = Bool.False
			draft = "" }}>Delete</button>
	</dialog>
{/if}
```

| Part | On Android | On iOS |
|---|---|---|
| The dialog | Material's `AlertDialog`, a window over all | A `UIAlertController` alert, over all |
| `role="cancel"` | The dismiss button, at the start of the row | The cancel action |
| `role="destructive"` | A button in the error color | A destructive action (red) |
| `role="default"` (the default) | A button in the row | A default action |
| No `button` child | An OK button that sends `close` | An OK action that sends `close` |

A button sends its `click`. Back and a tap outside the dialog send `close` to the dialog (iOS has no tap outside an alert). The dialog stays while it is mounted: each handler takes it away with its state. On iOS the system takes the alert away at each tap, and the host shows it again when the dialog is still mounted after the handler.

| Rule | What |
|---|---|
| One dialog shows | The last mounted `dialog` of the tree that is not in a covered screen, a screen that goes or a tab that does not show. A dialog of a covered screen waits, and shows again when its screen is on top |
| Back goes to the dialog first | While a dialog shows, Back (the key, the gesture, the Back of the bar, a close of a sheet) is its `close`. It never pops the screen, closes the sheet or leaves the app under it |
| The dialog is modal | While it shows, the controls under it send no events |

A dialog is also the question of a `<boink:leave>` guard: show it while the guard holds a move, and give `close` the answer "stay":

```
<boink:leave when={draft != ""} />
{#if holds(nav)}
	<dialog title="Discard the draft?" onclose={|_, ctx| Router.stay!(ctx, nav)}>
		<button role="cancel" onclick={|_, ctx| Router.stay!(ctx, nav)}>Keep</button>
		<button role="destructive" onclick={|_, ctx| { draft = ""
			Router.proceed!(ctx, nav) }}>Discard</button>
	</dialog>
{/if}
```

`holds(nav)` is a function of the page's `<script>`: `Held(_)` of `nav.held` is true, `None` false. Back on the question closes it, and the next Back asks again. `onclick` on a `dialog` is the error VALUE EVENT: a dialog sends `close`, its buttons send `click`. The example is `examples/android/dialog`.

### Scroll position

On the web, a routed app keeps the scroll position of each history entry. A new page starts at the top or at its `#fragment`, and Back and Forward restore the old position, also after a reload. The router restores the window only, unless a box that scrolls on its own has `data-boink-scroll="name"`:

```html
<aside data-boink-scroll="sidebar">...</aside>
```

Each name keeps one position for each history entry, so give two boxes of a page two names. Blitz and the native hosts ignore the attribute.

### Search, title, deep links

`Router.search(nav, Codec.form({}))` reads the query as a typed record when it is needed, so it is never stale. A repeated key is a `List`, a missing key is `Try(_, [Missing])`, and a value that does not decode is `Err(Invalid(why))`. `Router.with_search(href, codec, record)` writes it back. A navigation that changes only the query keeps the page state and the scroll, and an `{#await}` that reads the search restarts on it.

```roc
Search : { q : Try(Str, [Missing]), page : Try(U64, [Missing]) }
search_href : Search -> Str
search_href = |s| Router.with_search(Route.href(Posts), Codec.form({}), s) ?? Route.href(Posts)
```

`<boink:title>text with {holes}</boink:title>` is in any template and any block. The last one mounted in document order shows; when it unmounts the one before shows again; with none, the host keeps its own title. Web: `document.title` (and an `aria-live` announcement). Blitz, DVUI and macOS: the window title. A server render writes it into the shell's `<title>`.

`<boink:head>` holds `<meta>` and `<link>` elements for the `<head>` of a page that is rendered to HTML, with text and `{holes}` in their attributes:

```
<boink:head><meta name="description" content={summary} /></boink:head>
```

`Html.head_of(view, model)` gives them, escaped, one on each line and marked `data-boink-head`; a server puts that text before `</head>` ([RECIPES](RECIPES.md), recipe 3), and [static export](#static-export) does it for each file. The last one wins for the same `name`, `property` or `rel="canonical"`, so a layout can give a default and a page its own. It goes where an element goes, inside the root of the template, and a `{#if}` goes around it, not inside it. It is in the HTML only: the app in the browser (`boink build`, `boink dev`) has nothing of it, so it costs no bytes there and a change of the model changes no tag. A desktop or phone app takes it and does nothing with it. Any other content is the error HEAD ELEMENT: a script goes in `www/index.html`.

A link to a `#fragment` of the page that is open scrolls to the element with that `id`, as in any page: the browser does the move, and the router gives the new entry an index and tells the app (`push`). Back goes to the entry before it with its scroll, Forward comes back to the fragment. A fragment with no element changes the URL only. Under a `<boink:leave holds={Fragment}>` guard the router takes the link itself, so that it can be held. In Hash mode, `#/route` links are routes and any other `#name` keeps the route and adds the fragment. A Back restores the scroll of its entry, and once more one frame later for content that lays out late; a scroll that the visitor makes in between stays.

A deep link is the URL at the start. Web: the page URL, with the base removed. Blitz: `--route=URL` in the arguments, and a link of the app's URL scheme (`boink build --url-scheme=NAME`, RECIPES "Deep links"). Android: a link of the app's URL scheme (`URL_SCHEME=NAME` for `apk.sh`), see "Links into the app". DVUI: the first argument of the app. The Back and Forward keys (Alt+Left, Alt+Right) work on Blitz and DVUI. On Blitz, a spec's staged answers come with the first step, so a page that loads data at mount shows it after that step.

### A router without files

An app can write `Route` (`parse`, `href`) itself and keep `nav : Router.Nav` in the model. It applies `Router.event` on the port `boink.nav`, starts the host with `Router.start!`, and matches on its route. The generated `Routes` text is the reference. L3 apps use `Html.on_port_with("boink.nav", ...)`. `examples/navigation_l3` is this form.

### Deploying routes

`Web.site(dir).base("/app")` in `Build.roc` sets the base path that `Route.href` adds and `parse` strips. `boink build` writes a site: `index.html`, `404.html`, and `x.html` and `x/index.html` for each static route (none for a route with a parameter: the host's fallback answers those). `404.html` is the same shell: a static host that answers an unknown path with it starts the router, which shows the matching page or the not-found page (the host's status is 404). `Web.site(dir).urls(Hash)` puts the route after `#`, so a host needs no fallback at all. A routed page needs absolute `_boink/` URLs, so a site with routes is not the relative-URL site of an app with none. [docs/RECIPES.md](RECIPES.md) has the deploy recipes. A site whose pages must have their text in the HTML: [Static export](#static-export).

## Events

A handler is `on<event>={...}` in a template, or `Html.on_pointer(kind, k)` and its siblings in L3. The pointer events have typed parameters, so there is no event text to parse. The same events work on web, Blitz, macOS and DVUI (the table below says where a field has no source).

| Event | Parameter | Bubbles | L3 |
|---|---|---|---|
| `hover` | `Bool` (true on enter) | no | `Html.on_hover`, `Dvui.on_hover`, `Mac.hover` |
| `pointerdown`, `pointerup`, `pointermove`, `pointercancel` | `Input.PointerEvent` | yes | `Html.on_pointer(Down \| Up \| Move \| Cancel, k)` |
| `click` | `Input.PointerEvent` (`e.clicks` 1, 2, 3; `e.kind` is `Keyboard` for Enter or Space) | yes | `Html.on_click`, `Html.on_pointer(Click, k)` |
| `auxclick` | `Input.PointerEvent` (`e.button` Middle, Back, Forward or Secondary) | yes | `Html.on_pointer(AuxClick, k)` |
| `contextmenu` | `Input.PointerEvent` (the right button, a long press of a finger, the menu key) | yes | `Html.on_pointer(ContextMenu, k)` |
| `wheel` | `Input.WheelEvent` (`dx`, `dy`, `dz` in CSS px, `zoom` for a pinch or Control) | yes | `Html.on_wheel(k)` |
| `lock` | `Bool` (the pointer lock of `\|lock` began or ended) | no | `Html.on_lock` |

`Input.PointerEvent` has `x`, `y`, `local` (the point and the box of the element whose handler runs), `movement`, `button`, `buttons`, `mods`, `kind` (`Mouse`, `Pen`, `Touch`, `Keyboard`), `id`, `is_primary`, `clicks`, `time`, `pressure`, `tangential_pressure`, `tilt`, `twist`, `contact`, `samples` and `predicted`. `dblclick` is `click` with `e.clicks == 2`. `mouse*` and `touch*` names are errors with the pointer event as the fix: on a touch screen a handler of both would run twice. `Input.Pointers` keeps the fingers that are down and gives pinch, rotation and pan in plain Roc.

`core.Input` also has types for parameters that are not about a pointer. All platforms share them.

| Type or function | Value |
|---|---|
| `Input.SortEvent` | `{ column : U64, direction : [Asc, Desc] }`, a click on a column header. `Dvui.SortEvent` is the same type |
| `Input.Reorder` | `{ from : List(U64), to : U64 }`, a drag of rows: the places dragged, and the place before which they go, both before the move. `Dvui.reorder_data(text)` gives it for a DVUI `<reorder>` |
| `Input.apply_reorder(list, r)` | the list after the drag |
| `Input.Size` | `{ width : F64, height : F64 }`, the size of an element |
| `Input.TextSelection` | `{ start : U64, end : U64 }`, in Unicode scalar values |
| `Input.Places` | `List(U64)`, the places of selected rows, from 0 |
| `Lazy.pick(list, places)` | the items at those places, also of rows that a lazy list did not mount |

| Modifier | On | Meaning |
|---|---|---|
| `\|prevent`, `\|stop` | any handler | Prevent the default action; stop the event from reaching handlers above. `onwheel\|prevent` stops the scroll, and `oncontextmenu\|prevent` hides the menu |
| `\|capture` | `onpointerdown` | The element takes the pointer: its moves, up and cancel come to it wherever the pointer goes. The element gets `touch-action: none` unless your CSS sets one. `ctx.release_pointer!(e.id)` ends it early |
| `\|lock` | `onpointerdown` | Pointer lock (3D orbit, games): the cursor hides and `e.movement` keeps coming past the screen edge. Escape or `ctx.unlock_pointer!()` ends it, and `onlock` reports both edges |

A handler that reads `e.samples` or `e.predicted` gets the moves of a frame (ink); other handlers get one move for each frame. L3: `Html.on_pointer_down({ capture, lock, samples }, k)` and `Html.on_pointer_samples(k)` set these options.

```
<div class="pad" onpointerdown|capture={|e| drag = Dragging(e.local.x)} onpointermove={|e| drag = move_to(drag, e.x)} onpointerup={|_| drag = Idle}>
	{drag_text(drag)}
</div>
```

On the web, `|capture`, `|lock`, the samples, the long press of a finger and `ctx.release_pointer!` come from the add-on `pointer.js` (release asset `roc-boink-pointer.js`), which loads at the first pointer handler that needs it. A site from `boink build` has it. A hand-written page passes the mount option `addons: { pointer: () => import('./pointer.js') }`; `Web.single` inlines it.

### Guarantees

An action is one user gesture: a click, a key press, a choice. These hold on every platform.

| # | Guarantee |
|---|---|
| G1 | On a value element, the event that *is* the value change has no handler: compile error naming `onchange`/`bind:` |
| G2 | A `bind:` and a handler of the same event on one element run as one act, the bind's write first |
| G3 | In one action an element's `input` handlers run before its `change` handlers, each seeing the writes before it |
| G4 | Every handler of one action sees the committed value. When a click toggles a checkbox or radio (from the pointer, Space, assistive technology, its label or `el.click()`), the handlers run in this order on every host: the element's `input` handlers, its `change` handlers (each with its binds first), then the `click` handlers on its path. A `range` already behaves this way in browsers. `\|prevent` and `\|stop` act at the real click: a prevented click toggles nothing, fires no `input` or `change`, and its click handlers run at once. A handler whose element an earlier handler of the same action removed does not run. Pass information from the click to the value change the other way around: do the work in the row's `onclick`, which sees both `e.mods` and the new value |
| G5 | A `\|prevent` click handler on the path cancels the toggle or choice: no `input`, no `change`, no bind write; the control shows the model's value |
| G6 | One action, one click: the click the browser forwards from a `label` to its control reaches the handlers once (as the control's click, G4 order), not once per element |
| G7 | A pointer captured with `\|capture` ends in exactly one `pointerup` or `pointercancel` on the capturing element |
| G8 | G1 to G7 hold on web, Blitz, macOS, DVUI and the native runner (DVUI orders a frame's records so that a value widget's `change` comes before the click of a clickable container around it) |

Differences from the raw DOM: a checkbox's handlers run `input`, `change`, then `click` (the DOM order is `click`, `input`, `change`). Nothing is lost: a handler that wants the value from before the toggle reads it from the model, which has not changed yet when the handler of a bind runs, and `onchange` gets the new value.

On a value element, the compile error VALUE EVENT names the handler to use in place of `onclick` or `onchange`: `onclick` on a checkbox, a radio button, a `range`, a `select` and its options, and on a `label` (put the handler on the control). DVUI and macOS refuse `onclick` on their own value widgets (`checkbox`, `slider`, `select`, `text-field` and so on) for the same reason.

### What each platform does

| Capability | API | Web | Blitz | macOS | DVUI |
|---|---|---|---|---|---|
| Position, element-local point, sub-pixel | `e.x`, `e.y`, `e.local` | yes | yes | yes | yes |
| Buttons changed and held, modifiers (with the Apple rule) | `e.button`, `e.buttons`, `e.mods` | yes | yes | yes | yes |
| Device kind, pointer id, primary | `e.kind`, `e.id`, `e.is_primary` | yes | yes | mouse and pen | yes |
| Pressure, tilt, twist | `e.pressure`, `e.tilt`, `e.twist` | yes | touch force; pen from the tablet data | pen; Force Touch as pressure | pen (SDL3) and touch |
| Contact size | `e.contact` | yes | touch, when the OS gives it | 1 x 1 | touch |
| Time of the event, movement since the last | `e.time`, `e.movement` | yes | yes | yes | yes |
| Samples of a move, predicted samples | `e.samples`, `e.predicted` | yes | samples; predicted is empty | samples; predicted is empty | samples; predicted is empty |
| Pointer capture | `\|capture`, `ctx.release_pointer!` | yes | yes | yes | yes |
| Pointer lock | `\|lock`, `onlock`, `ctx.unlock_pointer!()` | yes | yes (a confined cursor where the OS has no lock) | yes | yes (SDL relative mouse mode) |
| Hover | `onhover` | mouse and pen | mouse and pen, not a finger | yes | yes |
| Click, double, triple, key activation | `onclick`, `e.clicks`, `e.kind` | yes | yes | any element | yes |
| Other buttons | `onauxclick` | yes | yes | yes | yes |
| Context menu, long press | `oncontextmenu` | yes (and the iOS long press) | yes (a finger held 500 ms) | right button and Control-click (no touch screen) | right button; a finger held 500 ms |
| Wheel in px, three axes | `e.dx`, `e.dy`, `e.dz` | yes (passive until an `onwheel\|prevent`) | yes, summed for each pass | yes | yes |
| Trackpad pinch | `e.zoom` on `wheel` | Control and wheel | winit pinch | `magnify` | Control or a pinch |
| Multi-touch gestures | `Input.Pointers` | yes | yes | yes | yes |

Not provided: `Touch.rotationAngle` and the Safari `gesture*` events (use `Input.Pointers` for rotation), phases of a wheel gesture (momentum has no web API), `pointerType` strings other than mouse, pen and touch, and drag and drop. A list of recipes: [docs/RECIPES.md](RECIPES.md).

### Events of the window: `<boink:window>`

`<boink:window event="keydown" on={|e| ...} />` listens to the window while its block is mounted. The element draws nothing. `e` is a `Str`.

| Host | `event` | `e` |
|---|---|---|
| Web | Any event that reaches the browser's `window`. `visibilitychange`, `selectionchange`, `readystatechange`, `pointerlockchange` and `fullscreenchange` are taken on `document` | For a key event the name of the key, such as `"Enter"` or `"a"`. For every other event `""`. A key press of an input method's composition is not sent. With a path (`on\|data.text`), that part of the event |
| Blitz | The events of the elements, such as keys, clicks and input. There is no `resize`, `focus` or `online` | As on the web |
| DVUI | `focus` | `"true"` or `"false"`: the OS window has the keyboard focus or not. At the mount and on each change |
| DVUI | `scheme` | `"dark"` or `"light"`, at the mount and on each change |
| DVUI | `appearance` | Three parts with a tab between them: `dark` or `light`, `1` or `0` for reduced motion, and the scale in pixels per logical pixel. For example `dark\t0\t1.5`. At the mount and on each change |
| DVUI | `files` | The paths of files dropped on the window that no element with `on_files` or `on_picked` took, one on each line |
| DVUI | `quit` | `"system"` (an OS quit, such as SIGTERM or logout) or `"window"` (the main window was closed and has no `on_close`), when the app is about to end |

On the web, a path after `on|` reads a part of the event and decodes it to the type that the handler uses: `<boink:window event="message" on|data.text={|t| text = t} />`. A value that does not decode runs no handler, and the console says so.

Other ways to take a fact or a press of the whole page:

| Form | What `on` gets | Targets |
|---|---|---|
| `<boink:status of="online" on={...} />` (also `visible`, `focused`) | `Bool`, at mount and on each change | Web. Blitz: `focused`, `visible`. DVUI: `focused` |
| `<boink:match query="(min-width: 40rem)" on={...} />` | `Bool`: true while the media query holds | Web |
| `onpointerdown\|outside={...}`, `onclick\|outside={...}` on an element | The event of a press or click that is not on the element or in it | Web, Blitz |

A leaving block gets no `|outside` event, and a press in a leaving block runs no `|outside` handler.

macOS, Android and iOS have no window events: the element is the error `SUBSCRIPTION`. In L3 on DVUI, `Dvui.on_window_focus`, `Dvui.on_appearance`, `Dvui.on_quit` and `Dvui.on_files_dropped` give typed values, and `Dvui.on_resize` gives the size of the window, which has no template form.

### Keys

`<boink:key>` takes the keys of the whole page (web, Blitz) or of the window (DVUI), whatever has the focus. It is mounted and unmounted with its block. On macOS it takes shortcuts only (`event="shortcut"`) and lowers to `<shortcut>`, so it belongs to the window that holds it.

| Form | Web, Blitz | DVUI |
|---|---|---|
| `event="keydown"` | `on` gets an `Html.KeyEvent`, as `Html.on_key_down` | `on` gets a `Dvui.KeyEvent` |
| `event="keyup"` | `on` gets an `Html.KeyEvent` | no |
| `event="shortcut" keys="mod+k, mod+shift+p"` | A list of shortcuts, with `repeat` for key repeats. `on` gets the shortcut | One shortcut. `on` gets the keys text |

A shortcut is modifiers (`mod`, `ctrl`, `cmd`, `alt`, `shift`) and one key, with `+` between them. `mod` is Command on Apple and Control elsewhere. On the web:

| Point | Rule |
|---|---|
| Match | The modifiers must be exactly those of the shortcut. A letter is the letter that the key types (the US letter on a non-Latin layout). A digit or punctuation key is the physical key, so it works on every layout |
| Browser | The default action of a match is prevented |
| Text fields | A shortcut with no `mod`, `ctrl`, `cmd` or `alt` does not fire while a text field, a text area or an editable element has the focus |

The site docs have the list of keys: [web events](../site/content/web/events.md).

### Keys on DVUI

A DVUI template takes keys with `<boink:key>`. `event="keydown"` gets each key that no widget took, as `Dvui.on_key_down`; its `on` gets a `Dvui.KeyEvent` (`key`, `ctrl`, `shift` and so on). `event="shortcut"` takes one shortcut in `keys`, as `Dvui.shortcut`; its `on` gets the keys text. The element is mounted and unmounted with its block, so a shortcut can be there for one part of the window only.

```html
<script lang="roc">
import core.Ctx

Model : { last : Str, saves : U64, bold : U64, panel : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { last: "none", saves: 0, bold: 0, panel: Bool.True }
</script>

<window title="Keys">
	<boink:key event="keydown" on={|e| last = e.key} />
	<boink:key event="shortcut" keys="ctrl+s" on={|_| saves = saves + 1} />
	<column pad="8" gap="4">
		<label>{last}</label>
		<label>{saves}</label>
		{#if panel}
			<column>
				<boink:key event="shortcut" keys="ctrl+b" on={|_| bold = bold + 1} />
				<label>{bold}</label>
			</column>
		{/if}
	</column>
</window>
```

`keys` is a fixed text: the modifiers `ctrl`, `shift`, `alt` and `cmd` in any order, then one key: a letter, a digit, `f1` to `f12`, or a name of `Dvui.Key` such as `enter`, `escape`, `space`, `page_up`, `left` or `slash`. A name that is not a key is a boink error. On macOS a template uses `<shortcut>` for this.

## Animation

An animation runs in the host. The app only marks an element, and Boink makes no Roc call for each frame. The examples below are `.boink` files for an Android app. They compile, and `examples/android/motion` shows each word in one app. The last table says which word works on which target.

| Word | What it does |
|---|---|
| `in:kind` | plays when the element comes |
| `out:kind` | plays when the element goes |
| `transition:kind` | both, and the play can turn back |
| `animate:flip` | plays when an item of a keyed `{#each}` moves |
| `pose={...}` | gives the drawn state of an element; the host plays each change (mobile) |
| `play:kind` | plays while the element is there, as a loop if you want one (DVUI, macOS, Android, iOS) |
| `\|always`, `\|global` | after a word: also play under reduced motion; also play when a parent block comes or goes |

A play only draws. It never changes the size of an element.

### Enter and exit

```html
{#if note}
	<text in:rise out:scale={{ start: 0.5, duration: 300 }}>Saved</text>
{/if}
```

| Case | What happens |
|---|---|
| The block comes | The `in:` play runs on the elements that have it |
| The block goes | The element stays on screen while the `out:` play runs, then Boink removes it |
| `transition:` | The same kind is the enter and the exit. A second change turns the play back from where it is drawn |
| Plain word | Plays only when the element's own block comes or goes. `\|global` adds the blocks of its parents |

### Kinds

The options of a kind are a record. Each option has a default, so `in:fade` and `in:fade={{ duration: 200 }}` both work. A length is in logical units (dp on Android). A time is in milliseconds.

| Kind | Options (default) |
|---|---|
| `fade` | `duration` (400), `delay` (0), `easing` (`Linear`) |
| `fly` | `x`, `y` (0), `opacity` (0), `duration` (400), `delay` (0), `timing` (`Curve(OutCubic)`) |
| `scale` | `start` (0), `opacity` (0), `duration` (400), `delay` (0), `timing` (`Curve(OutCubic)`) |
| `custom` | `frame` (required: `|t, u| frame`, with `u = 1 - t`), `duration` (400), `delay` (0), `easing` (`Linear`) |
| `per_os` | `android` and `ios`, each a `MobileAnim` (required) |

An easing is `Linear`, `EaseIn`, `EaseOut`, `EaseInOut`, `OutCubic`, `InOutCubic`, `OutBack` or `Bezier({ x1, y1, x2, y2 })` (`x1` and `x2` from 0 to 1). A frame has `opacity` (1), `dx`, `dy` (0), `sx`, `sy` (1) and `rotate` (0, degrees). A field that you leave out is the own state of the element.

`slide` is an error on the mobile targets: it changes the layout, and the mobile hosts do not animate a size. Use `fly` or `scale`.

Your own kind is a Roc function in the `<script>` that gives a `MobileAnim`. It runs once, when the view is built.

```html
<script lang="roc">
# 26 samples of a function of the progress t (0 to 1) and u = 1 - t.
wobble : {} -> MobileAnim
wobble = |{}| MobileAnim.custom({ duration: 500, frame: |_t, u| { dx: u * u * 40, rotate: u * 30, opacity: 1 - u } })
</script>

<text in:wobble|always out:fade={{ duration: 200 }}>New</text>
```

For two frames, `MobileAnim.between({ closed, open })` is shorter: `closed` is the state before the enter, `open` is the state when shown. `MobileAnim.keyframes({ frames })` takes any list of `(t, frame)`.

### Springs

`fly`, `scale`, `between` and `pose` take `timing: Spring({ mass, stiffness, damping })` in place of a curve. The defaults are 1, 100 and 10: the element overshoots once and settles in about 1.5 s.

```html
<script lang="roc">
# A spring has no duration: it ends when it has settled.
bounce : {} -> MobileAnim
bounce = |{}| MobileAnim.between({ timing: Spring({ stiffness: 300, damping: 20 }), closed: { sx: 0.8, sy: 0.8, opacity: 0 } })
</script>

<text transition:bounce>Popped</text>
```

| Rule | Value |
|---|---|
| `duration` | not used with a spring |
| Longest play | a spring is cut at 10 s |
| `mass`, `stiffness` | at least 1e-9 |
| `damping` | 0 or more |
| `fade`, `custom`, `animate:flip` | a curve only |

### Stagger

`.stagger(ms)` delays each mark by `ms` more than the mark before it. Marks count when they have the same spec in the same change. The delay grows for at most 20 steps. `.stagger(0)` takes it away.

```html
<script lang="roc">
step_in : {} -> MobileAnim
step_in = |{}| MobileAnim.fly({ y: 20 }).stagger(60)
</script>

<column>
	<text transition:step_in>One</text>
	<text transition:step_in>Two</text>
	<text transition:step_in>Three</text>
</column>
```

The enters and the exits of one `transition:` count apart. An element in an inner block plays with its parent only when it has `|global`.

### The state of an element: `pose`

`pose` is on every element. It is the state that the element is drawn in. When a field changes, the host plays from the drawn value to the new one.

```html
<script lang="roc">
sheet_at : Bool -> MobileAnim.Pose
sheet_at = |open| if open { timing: Spring({}) } else { dy: 120, opacity: 0.4, timing: Spring({}) }
</script>

<text pose={sheet_at(sheet)}>Sheet</text>
<text pose={{ dy: 8, rotate: 5, duration: 400, timing: Curve(EaseInOut) }}>Card</text>
```

| Field | Default |
|---|---|
| `opacity` | 1 |
| `dx`, `dy` | 0 |
| `sx`, `sy` | 1 |
| `rotate` | 0 |
| `duration`, `delay` | 300, 0 |
| `timing` | `Curve(OutCubic)` |

| Rule | Reason |
|---|---|
| The first value applies at once, with no play | The element has the state from its start |
| A field plays only when its number changes | A new text with the same numbers starts nothing |
| The timing of a change is the timing of the new `pose` | Each change has its own timing |
| A tap goes to the place where the element is drawn | A moved element takes touch where you see it |
| A `pose` that is taken away (the empty text) puts the element in its own state at once | Write the own state with a timing if it must play |
| It cannot be a literal text: `pose="..."` is the error TYPED ATTRIBUTE | Give a record or a function that gives a `MobileAnim.Pose` |

### One animation for one OS: `per_os`

`MobileAnim.per_os({ android, ios })` holds one spec for each OS. The host plays the part of its OS. A part is a kind of `MobileAnim`, not another `per_os`. `.stagger(ms)`, `.always()` and `.global()` go on the result.

```html
<script lang="roc">
# Android: a short rise. iOS: a push from the right, with a spring.
rise : {} -> MobileAnim
rise = |{}| MobileAnim.per_os({
	android: MobileAnim.fly({ y: 24, duration: 200 }),
	ios: MobileAnim.fly({ x: 390, opacity: 1, timing: Spring({ stiffness: 300, damping: 30 }) }),
})
</script>

<text in:rise>Saved</text>
```

The iOS app host has the same words (see [An iOS app](#an-ios-app)), so a view that uses `per_os` is already shared.

### Reduced motion: `always`

When the user asks for reduced motion, no play runs. An enter shows its end state at once, an exit ends at once, and a `pose` jumps. On Android, an animator duration scale of 0 is the request. Another scale multiplies the times of every play.

On DVUI the request is GNOME's "enable animations" setting (`gsettings get org.gnome.desktop.interface enable-animations`), which the app reads at its start and each time it gets the focus again. A system without that setting does not ask. On Windows the app reads the "show animations" setting of the system. On macOS it reads "Reduce motion" (System Settings, Accessibility, Display). `BOINK_REDUCED_MOTION=1` asks for less motion, and `BOINK_REDUCED_MOTION=0` does not, in place of the system.

A template reads the two system settings with `<boink:media>`, on every target, DVUI included. The handler runs once when the node mounts, then on each change:

```html
<boink:media feature="prefers-reduced-motion" on={|v| calm = v == "reduce"} />
<boink:media feature="prefers-color-scheme" on={|v| dark = v == "dark"} />
```

In Roc code (layer 3) of a DVUI app they are `Dvui.on_reduced_motion` and `Dvui.on_scheme`.

A play that has `|always` runs anyway. Use it only for a play that carries meaning, such as a loader.

```html
<text in:wobble|always>New</text>
```

### When a play is interrupted

An element goes on from where it is drawn. A new play starts there, with no jump, and goes to its own end value. The older plays go on below it, so the newest play wins smoothly: when it ends, the element is at its end value, also if an older and longer play is still running. The same on Android and on iOS.

| Case | What happens |
|---|---|
| An exit starts while an enter runs | The enter goes on during the delay of the exit |
| A block comes back while its exit runs | The exit turns back to the open state with the timing of `out:`, with no delay and no stagger |
| A second `pose` | Each changed field plays from the drawn value to the new value. A field that the new `pose` does not change goes on with its own play |
| An item moves again while it moves | The item goes on from where it is drawn to its new place |

### A leaving view

While an `out:` or `transition:` play runs, the element is still on screen, but it is out of the app.

| For the whole subtree | Result |
|---|---|
| Taps and other touch | none; the element does not change its look (a button does not turn grey) |
| Focus | a focused field loses focus and the keyboard closes |
| Screen readers | the subtree is hidden |
| Place | the element keeps its place until it is removed, with two exceptions on Android (the next table) |
| Time | an exit is cut 10 s after it starts |

| On Android | Where it leaves |
|---|---|
| An item with `animate:flip` | It gives its room up at once. It plays its exit at its old place while the others close the gap |
| A branch of `{:else}`, `{#match}` or `{#key}` that another one replaces | At its old place, under the new branch. Both are visible during the exit, so let the old one fade |
| An `{#if}` that only closes, and a row of a `<list>` | It keeps its place until it is removed |

### Moves in a list: `animate:flip`

`animate:flip` goes on the root element of an item of a keyed `{#each}`. When the places of the items change, each item whose place changed slides from its old place to its new place. It works in a `<column>`, a `<row>` and a `<form>`.

```html
<column>
	{#each items as it (it)}
		<text animate:flip={{ duration: 200, easing: Linear }}>{it}</text>
	{/each}
</column>

<row>
	{#each items as it (it)}
		<text animate:flip|always={{ duration: 250 }}>{it}</text>
	{/each}
</row>
```

| Rule | Result |
|---|---|
| Options | `duration` (400), `delay` (0) and `easing` (`OutCubic`). A move takes a curve, not a spring |
| Starts | only when the place changed |
| Other kinds | `flip` is the only kind of `animate:`. Your own kind calls `MobileAnim.flip` and sets the timing |
| `<list>` | not on the root of a row of a `<list>`: this is an error. Put the word on an item of a `<column>` or a `<row>`, or take it off |
| Reduced motion | the items jump, unless the word has `\|always` |

```html
<script lang="roc">
glide : {} -> MobileAnim
glide = |{}| MobileAnim.flip({ duration: 300, easing: EaseInOut })
</script>

<form>
	{#each rows as r (r.id)}
		<text animate:glide>{r.title}</text>
	{/each}
</form>
```

### Limits and wrong input

| Limit | Value |
|---|---|
| Plays that one batch of changes starts | 256. A play over the limit goes to its end state at once |
| Text of one spec | 64 KiB |
| Frames in a spec | 64 |
| Duration, delay, stagger | 600 000 ms each |
| `x1`, `x2` of a `Bezier` | 0 to 1 |

A spec that does not parse does not play. The host writes one line to its log for it, and the app goes on. A leaving element is still removed. `repeat`, `forever` and `alternate` are for `play:` only. They do not play on `in:`, `out:`, `animate:` or `pose`, and the host writes one line to its log.

The frame of your own kind has no shift. The move of `animate:flip` is made by `MobileAnim.flip` only, so `closed: { mx: 1 }` is a type error.

### A loop on the web is CSS

A loop (a pulse, a skeleton, a spinner) is a CSS animation on the web and on Blitz. These targets have no `play:` word. `play:` on them is the error REFUSED DIRECTIVE, with the CSS way in its text. The same error is in the language server, and `play:` is not in the completion list there.

```html
<script lang="roc">
Model : { busy : Bool }
</script>

{#if busy}
	<p out:fade><span class="animate-pulse motion-reduce:animate-none">Loading</span></p>
{:else}
	<p in:fade>Ready</p>
{/if}
```

| Rule | Result |
|---|---|
| Start | The loop starts with the first style of the element, also in the server render, before any script |
| Reduced motion | `motion-reduce:animate-none` stops it. Put it on the element, as above |
| Exit | A loop that never ends does not hold an `out:` play. A finite one holds it for at most 10 s |
| `in:` on the same element | On Blitz, `in:` writes the inline `animation`, so the loop of the class stops and starts again. Put the loop on an inner element, as above |

Keyframes that play once at each event are `in:` with `keyframes` inside a `{#key}`. A new key makes a new element, and the play starts again.

```html
<script lang="roc">
Model : { tries : U64 }

shake : {} -> Anim
shake = |{}| Anim.keyframes({ duration: 300, frames: [(0.2, "transform: translateX(-6px)"), (0.4, "transform: translateX(6px)"), (0.6, "transform: translateX(-6px)"), (0.8, "transform: translateX(6px)")] })
</script>

<main>
	<button onclick={|_| tries = tries + 1}>Try</button>
	{#key tries}
		{#if tries > 0}<p in:shake|global>Wrong code</p>{/if}
	{/key}
</main>
```

| Target | Text of the error |
|---|---|
| Web, Blitz | Use `animate-*` in `class`, or `@keyframes` in your stylesheet |

### A time line in the model

`core.Timeline` is a play head in the model, for motion that the view reads: a number that counts up, a chart that draws itself, a slider that scrubs. It plays, reverses, seeks and repeats. `import core.Timeline` in the `<script>`, and step it with `<boink:frame>` while it moves (the web, Blitz and DVUI; on DVUI the elements are those of DVUI, such as `label`). Mount it only while something moves: with none mounted, a DVUI window draws nothing until an event comes.

```html
<script lang="roc">
import core.Timeline

Model : { show : Timeline }

bar : Timeline -> Str
bar = |t| "width: ${t.eased(CubicOut, [(0, 0.0), (1, 100.0)]).to_str()}%"
</script>

<main>
	{#if show.moving()}<boink:frame on={|t| show = show.step(t)} />{/if}
	<div style={bar(show)}></div>
	<button onclick={|_| show = show.play()}>Play</button>
	<button onclick={|_| show = show.reverse()}>Back</button>
</main>
```

The model starts with `{ show: Timeline.new({ duration: 600 }) }`. All the calls, and a chart with a scrubber, are in [RECIPES](RECIPES.md#a-time-line-seek-reverse-repeat).

### A loop on a phone is `play:`

A phone has no CSS. On Android and iOS `play:kind` plays from the moment the element is made until it is removed. The kinds and the options are those of `in:`.

```html
<script lang="roc">
Model : { recording : Bool }

pulse : {} -> MobileAnim
pulse = |{}| MobileAnim.between({ duration: 800, timing: Curve(EaseInOut), closed: {}, open: { opacity: 0.4 } }).forever().alternate()
</script>

<column spacing={8}>
	<button onclick={|_| recording = !recording}>Record</button>
	{#if recording}
		<row out:fade><text play:pulse aria-label="Recording">●</text><text>On air</text></row>
	{/if}
	<text play:fade|forever|alternate={{ duration: 800 }}>Loading</text>
</column>
```

| In the markup | On a `MobileAnim` value | Meaning |
|---|---|---|
| `\|forever` | `.forever()` | The passes go on until the element goes |
| | `.repeat(n)` | `n` passes, at least 1 |
| `\|alternate` | `.alternate()` | Each second pass plays back. A pass back counts as one pass |
| `\|always` | `.always()` | Also plays under reduced motion |

| Case | What happens |
|---|---|
| Start | With the first frame of the element, also at the start of the app, where `in:` does not play |
| Delay | Once, before the first pass. In the delay and after the last pass the element has its own look |
| Exit | An `out:` play does not wait for the loop. The loop runs until the element is removed |
| With `in:`, `out:` and `pose` | The loop is a layer on top: opacities and scales multiply, offsets and angles add |
| Reduced motion | The element has its own look, unless `always`. When the setting goes off, an endless loop starts at its first pass |
| The app goes to the background | All plays stop. When the app is in front again, an endless loop starts at its first pass. A play with an end does not come back |
| A row of a `<list>` | The loop ends when the row leaves the mounted range, and starts again when the row is back |
| A value from the model | An error: the value is a constant. Put the element in an `{#if}` or a `{#key}`, or use `pose` |
| A duration of 0, or a spring with more than one pass | Does not play. The host writes one line to its log |

A busy mark is [`<progress indeterminate>`](#busy-and-progress-progress-on-a-phone), not a turning image: it has the look of the system, and a screen reader knows it. Use `play:` for a pulse or a skeleton. While a loop is mounted the phone draws each frame, so take the element away when the work is done.

### A loop on macOS is `play:`

On macOS `play:kind` is the same word, with the kinds and options of `in:` in `MacAnim`. A `MacAnim` value has `.repeat(n)`, `.forever()` and `.alternate()`. Core Animation plays the loop in the render server, so the app does no work for each frame.

```html
<script lang="roc">
Model : { open : Bool }

blink : {} -> MacAnim
blink = |{}| MacAnim.fade({ duration: 100, delay: 20 }).repeat(3).alternate()
</script>

<vstack spacing={8}>
	<text play:fade|forever|alternate={{ duration: 800 }}>Loading</text>
	<button onclick={|_| open = !open}>Toggle</button>
	{#if open}
		<text play:blink out:fade={{ duration: 200 }}>Thrice</text>
	{/if}
</vstack>
```

| Case | What happens |
|---|---|
| Start, delay, end | As on a phone: at the end of the batch that made the element, also at the start of the app; the delay once; the own look in the delay and after the last pass |
| Exit, REVIVE | An `out:` play does not wait for the loop. A revival does not start it again |
| With `in:` and `out:` | The loop is added to the layer: offsets and angles add, scales multiply, and the change of opacity adds to the opacity of the other play |
| Reduced motion | The element has its own look, unless `always`. When the setting goes on, the loops stop; when it goes off, an endless loop starts at its first pass |
| The app in the background | The loop goes on: the windows of a Mac app stay in sight |
| A duration of 0, a spring with more than one pass | Does not play. The host writes one line to its log |
| `row_fade`, `row_slide`, `row_gap`, `swap`, `disclose`, `flip` | An error: these kinds play once, when a row or a child comes or goes |

Use `<progress indeterminate>` for a busy state: it has the look of the system.

### A loop on the desktop with DVUI is `play:`

On DVUI `play:kind` plays from the moment the element is made until it is removed. The kinds and the options are those of `in:`, from `dvui.Tween`. `|forever`, `|alternate`, `|always`, `.forever()`, `.repeat(n)` and `.alternate()` mean what they mean on a phone.

```html
<script lang="roc">
Model : { busy : Bool }
</script>

<column>
	<button onclick={|_| busy = !busy}>Sync</button>
	{#if busy}
		<label play:fade|forever|alternate={{ duration: 800 }}>Working</label>
	{/if}
</column>
```

| Case | What happens |
|---|---|
| Start | With the first frame of the element, also at the start of the app, where `in:` does not play |
| Delay and end | The delay comes once, before the first pass. In the delay and after the last pass the element has its own look |
| With `in:` and `out:` | The loop is a layer on top: opacities and sizes multiply, offsets add. No play stops another. An `out:` play does not wait for the loop |
| Reduced motion | The element has its own look, unless `always`. When the setting goes off, an endless loop starts at its first pass |
| A duration of 0 | Does not play. The app writes one check line |
| Cost | While a loop is there the window draws each frame. A loop with an end, and a removed element, ask for no frame |

In Roc code (layer 3) the same loop is `Dvui.play(Tween.fade({}).forever().alternate())`.

### Which word works on which target

| Word | Web | Blitz | DVUI | macOS | Android | iOS |
|---|---|---|---|---|---|---|
| `in:`, `out:`, `transition:` | yes | yes | yes | yes | yes | yes |
| `animate:flip` | yes | yes | yes | in a `<vstack>` or `<hstack>` | in a `<column>`, `<row>` or `<form>` | yes |
| `\|always`, `\|global` | yes | yes | yes | yes | yes | yes |
| Reduced motion (the OS setting) | yes | yes | Linux (GNOME) and Windows | yes | yes | yes |
| `fade`, `fly`, `custom` | yes | yes | yes | yes | yes | yes |
| `scale` | yes | yes | no | yes | yes | yes |
| `slide` | yes | yes | yes | yes | error | error |
| `blur`, `css` | yes | yes | no | no | no | no |
| `Spring` | no | no | no | yes | yes | yes |
| `stagger` | no | no | no | no | yes | yes |
| `per_os` | no | no | no | no | yes | yes |
| `pose` | error | error | error | error | yes | yes |
| `play:` (a loop) | error: use CSS | error: use CSS | yes | yes | yes | yes |
| Own kind (`between`, `keyframes`, `custom`) | yes | yes | yes | yes | yes | yes |

A loop on the web and on Blitz is CSS: see "A loop on the web is CSS" above. On DVUI, macOS, Android and iOS it is `play:`. The iOS column is the words that the iOS app host accepts (see [An iOS app](#an-ios-app)).

The word `error` is a compile error that names a word to use instead. The web and Blitz kinds are in `html.Anim`, the DVUI kinds in `dvui.Tween`, the macOS kinds in `MacAnim` and the mobile kinds in `MobileAnim`. A value of one engine in a view of another target is a type error. macOS has more kinds for its table rows and stacks (`row_fade`, `row_slide`, `row_gap`, `swap`, `disclose`).

## Writing lists: edit statements

A handler that changes a list of a model field with one of the statements below tells the host what it changed. The host then refreshes only those items, and does not read the keys of the whole list. Any other write of the list (`rows = f(rows)`, `model = ...`) refreshes every item of the `{#each}` that shows it.

| Statement | The host does |
|---|---|
| `xs = xs.append(e)`, `prepend`, `concat(ys)`, `insert(i, e)` | mounts the new items |
| `xs = xs.drop_at(i)`, `drop(x)` in an item | frees the item |
| `xs = xs.swap(i, j)` | moves two items |
| `xs = xs.update(i, f)`, `xs = xs.set(i, e)` | refreshes item `i` |
| `xs = xs.map(f)`, `xs = xs.map_with_index(f)` | refreshes the items that `f` changed, and in them only the holes that read a changed field |
| `xs = xs.keep_if(p)`, `xs = xs.drop_if(p)` | frees the removed items in one pass (a list of 1,000,000 rows too) |
| `xs = []` | frees all items |

Write a map to refresh only the changed rows. "Update every 10th row" of 1,000 rows:

```
<button onclick={|_| rows = rows.map_with_index(|r, i| if i % 10 == 0 { ..r, label: "${r.label} !!!" } else r)}>Update every 10th row</button>
{#each rows as row (row.id)}
	<tr><td>{row.id}</td><td>{row.label}</td></tr>
{/each}
```

The handler calls the `label` hole of the 100 changed rows (about 100 calls, no keys call). The write `model = update_10th(model)` of the same change calls 3 holes of each of the 1,000 rows and the keys hole (3,002 hole calls and 1,000 keys).

| Rule | Detail |
|---|---|
| Where | A handler at the root of the template, not in an item or a component; one list for each handler (a second list in the same handler is a plain write) |
| Which `{#each}` | The host changes single rows only in an `{#each}` over the field itself (`{#each rows as row (row.id)}`), outside other `{#each}` blocks and components. An `{#each rows.keep_if(p)}` places a row by its place among the kept items, not by its index in `rows`, so it gets no report. See "A filtered `{#each}`" below |
| Arguments | The function may not read the list it writes (`rows = rows.map(|r| { ..r, n: rows.len() })` is a plain write) |
| Compared fields | boink compares the old and the new item in the fields that the template reads (holes, attributes, keys, `{#await}` keys, props). A field that no node reads is written and not compared. A change of a field that the key reads reconciles the whole list |
| The item type | A record of numbers, strings, booleans, tags, optional fields, records and lists. A nominal or opaque type (`Cell := ...`) is a plain write; `boink explain` says why, and notes a full write of a list that a map could refresh |
| Cost | 0 bytes for an app that does not use them. A `map` adds its function and a compare function to the app (jsbench: about 1 KB) |

### A filtered `{#each}`

When the only `{#each}` blocks over a list are filtered (`{#each contacts.keep_if(|c| matches(query, c)) as c (c.id)}`, with or without `lazy`), an edit statement is a full write of the list. `boink explain` says so at the statement: `map contacts  a full write: the each at Contacts.boink:17 shows contacts.keep_if(..), not contacts`.

| Write of the list | Calls in an unfiltered `{#each}`, 2 holes in a row | Calls in a filtered one, `n` kept rows |
|---|---|---|
| `map` that changes one row | the holes that read a changed field, in that row | the keys hole and the `2 n` holes of the kept rows (with 1,000 rows, 2,001 calls) |
| `drop_if` | none | the keys hole, which runs the filter over the whole list |

A list that an unfiltered and a filtered `{#each}` both show is reported to the unfiltered one. The filtered one reads its rows again.

`boink explain` prints `map rows  reports the changed items (patch), compares rows.id rows.label` at each statement. Platforms: web, Blitz, macOS and DVUI refresh the named items and holes.

## Reducers: a write through a script function

A handler can give its update to a script function of the template: a reducer, with typed actions, a `match` that Roc checks for all cases, and plain `expect` tests.

```roc
cart_step : Cart, [Add(U64), Coupon(Str), Next] -> Cart
cart_step = |c, a|
	match a {
		Add(n) => { ..c, items: c.items.append(n) }
		Coupon(s) => { ..c, coupon: s }
		Next => { ..c, step: c.step + 1 }
	}
```

```
<button onclick={|_| cart = cart_step(cart, Next)}>Next</button>
```

boink reads the function and finds what its result can change. The handler writes only those paths, so after it only the holes that read them run. The text of the handler and of the function stays as you wrote it.

### Which form to use

| Form | Write set | Use it for |
|---|---|---|
| Statements in the handler (`cart.step = cart.step + 1`) | Exact, and each `if` or `match` branch reports itself | The default |
| `cart = cart_step(cart, Next)` | The branch of `Next`: `cart.step` | Logic that many handlers share, or that `expect` tests |
| `cart = cart_step(cart, act)` | Every field that some branch changes: `cart.items cart.coupon cart.step` | The same, for an action from data |
| A function that boink cannot follow | The whole target: `cart` | When it does not matter |

A reducer with an action from data cannot tell which branch ran, because it returns only its value. When the action is known only at run time and the handler must be fast, write the `match` in the handler.

### A known action

An action written at the call picks its branches when the parameter is the whole subject of the `match` that gives the result (`match a { ... }`).

| Argument | Known |
|---|---|
| A tag: `Next`, `Add(n)`, `Coupon("x")` | Yes |
| A number, a string with no `${}` | Yes |
| A name or a field: `act`, `e.key` | No: all branches count |

| Branch, in order | Counts |
|---|---|
| A pattern with another tag or another literal | No |
| The same tag or literal, a name, `_`, or a form that boink does not compare | Yes |
| After a branch that must match: the same tag with only names or `_` in it, or a name or `_` alone, with no `if` guard | No |

A branch with a guard (`Next if c.locked => c`) does not stop the search. `A | B` counts when one side does.

### What boink follows

| Form | Changes |
|---|---|
| `{ ..c, a: e }` | `a`, and what `e` changes of `c.a`: `{ ..c, pos: { ..c.pos, x: 1 } }` changes `pos.x` |
| `{ a: e, b }` with no `..` | Each field whose value is not the same field of `c` |
| `if`, `match` | The branches that count |
| A block, `{ d = ...; { ..d, b: 2 } }` | Its last expression; a local that is defined one time stands for its expression |
| A call of another script function of the same file | What that function changes |
| `c` itself | Nothing |

These give the whole target: a function with `!`, a `return`, a `?`, a `var`, a `for` or `while` loop, a method call (`c.with_a(1)`), `|>`, a destructured parameter (`|{ a, b }|`), a function of another module, a function that calls itself, and a result that comes from two parameters. A list stays one path: `{ ..m, rows: m.rows.map(f) }` changes `rows`, not the fields of each row. To refresh only the changed rows of a long list, use an [edit statement](#writing-lists-edit-statements).

### See the sets

`boink explain` names the function and the action, or why the write is whole:

```
Shop.boink:31:22  handler  click, no list  writes cart.step (cart_step, Next)
Shop.boink:32:22  handler  click, no list  writes cart.step cart.coupon cart.items (cart_step)
Shop.boink:33:22  handler  click, no list  writes cart (`early` has a `return` at Shop.boink:14:3)
```

In the editor, the hover on the name of the function shows what it reads of each parameter and what its result changes of it: `` `c` reads all and changes `items`, `coupon`, `step` ``.

| Limit | Detail |
|---|---|
| Cost | None at run time: only the sets change |
| Path labels | A file has 64 path labels. When the narrow paths would take the last ones, the file compiles with the whole targets, and `boink explain` prints `note  write inference  off: the 64 path labels of the file are full` |
| `onrange` and subscriptions | Their set holds 28 labels. When a narrow set needs a label past them, the handler keeps the whole target |

## Lazy lists

A lazy list mounts only the rows in view of its scroll box, plus a few rows past each edge. Use it for long lists (1,000 rows and more). The host owns the window: it finds the scroll box, measures the rows, sizes the space of the rows that are not mounted, and keeps the row that has the focus. The model holds no window. In a `.boink` template, write `lazy` after the key of an `{#each}`:

```
<input bind:value={query} />
<div id="contacts" style="height: 240px; overflow-y: auto">
	{#each contacts.keep_if(|c| c.name.contains(query)) as c (c.id) lazy onrange={|r| shown = r}}
		<div class="row" onclick={|_| sel = c.id}>{c.name}</div>
	{:else}
		<p>No contacts</p>
	{/each}
</div>
<p>{(shown.start + 1).to_str()} to {shown.end.to_str()} of {shown.len.to_str()}</p>
<button onclick={|_, ctx| ctx.scroll_to!("#contacts", Key(sel.to_str()), Center)}>Show the selected contact</button>
```

| Part | Rule |
|---|---|
| `lazy` | The bare word: every option has its default. It is an option of the `{#each}` header, after the key. With `select=` and `onrange=`, the options are in any order, each at most once |
| `lazy={{ initial: 100, overscan: 8, stripe: 6 }}` | The options, each optional, whole numbers. `initial` (50): the rows that are mounted before the host knows the layout, and on a host with no layout. `overscan` (4): the rows that are mounted past each edge of the view. `stripe` (2): the host keeps `:nth-child(An+B)` true for each `A` that divides `stripe` (`odd`, `even`, Tailwind `odd:`) |
| `lazy={{ count: total, offset: first, placeholder: blank }}` | A paged list: see "Paged lists" below |
| `onrange={\|r\| shown = r}` | The handler of the rows in view. `r : Lazy.Shown` is `{ start, end, len, pinned }`: places `start` to `end` (exclusive) of `len`, and the place of the row that has the focus. It runs after the range settles, once for each frame at most, and only when one of the four values changed. No handler, no event. `import core.Lazy` for the type |
| Scroll box | On the web and Blitz: the nearest ancestor with `overflow-y` of `auto` or `scroll`, else the document. Give the box a height. Siblings before and after the each are allowed |
| Rows | A row may have any height and more than one root node. The host measures the rows. The rows that it has not measured count with the mean of the measured rows |
| Space | The host adds a top and a bottom spacer (`div`; `tr` in a table; `li` in a `ul` or `ol`; class `boink-spacer`, `aria-hidden`), and zero-height fillers that keep the row stripe. The render law does not count them |
| Focus | The row that has the focus stays mounted while it is out of view |
| `{i}` | The index in the list, not the place among the mounted rows. An index with `keep_if` is an error, as for any `{#each}` |
| `keep_if`, `select=`, `{:else}` | As for any `{#each}`. With `keep_if`, a place is a place among the kept items, and `len` is the number of kept items. A row's item writes and `drop` use its index in the list |
| Place of the each | A component, or another `{#each}`, may hold a lazy each. The each in a template is the only child of its parent on macOS and Android (a `list`) and in a `<scroll>` (or its only `<column>` or `<row>`) on DVUI |
| A scroll in the list | A list write keeps the first row in view where it is on the screen (scroll anchoring) |
| Transitions | A scroll plays no intro, outro or FLIP. After a model write, the rows that stay mounted slide to their new places when the row has `animate:flip`. A row that a model write pushes out of the range or pulls into it, and that stays in the list, plays no outro or intro. A row inserted or removed inside the range plays its intro or outro, local or `\|global` (docs/ANIMATION_DESIGN.md 4.7) |
| First paint, no layout | The first refresh mounts `initial` rows. The host then measures and moves the range before the browser paints. A host with no layout (the test host, the native specs, a render on the server) mounts places `[0, initial)`; the spec step `scroll` sets the range and `expect-range` reads it. A page that the server rendered keeps its rows when it hydrates |
| Dev build | A web dev build logs one line for each `{#each}` that is not lazy and mounts 1,000 rows or more. The DVUI and macOS test hosts log the same line from their dev poll (a release host has no scan) |
| Cost | Every web host carries the lazy slot (one host, no flavor): an app that has no lazy each pays its bytes too. [perf/feature-costs.tsv](../perf/feature-costs.tsv) has the cost of the feature for each host |

Scroll from code with `ctx.scroll_to!(selector, target, align)`. `selector` is a CSS selector (`#contacts`, or an element name on macOS and Android): the first lazy list (on Android and iOS also the first `<scroll>`, see "Phone elements") at or inside the first element that matches. `target` is `Key(k)` (the key of a shown row) or `Index(i)` (the place `i`, at most `len - 1`). `align` is `Start`, `Center`, `End` (the row at the top, middle or bottom of the box) or `Nearest` (the smallest scroll that shows the whole row). A key that is not shown, or a selector with no list, does nothing. The call does not move the focus; `ctx.focus!` after it can. To keep the scroll position of a list, save `r.start` from `onrange` and call `ctx.scroll_to!(box, Index(saved), Start)` after the load.

| Target | What the host does |
|---|---|
| html (web and Blitz) | Mounts the rows in view and `overscan` rows past each edge, between the spacers. Keeps the stripe, the focus pin and the anchor |
| macos | The table of the `list` has one row for each place. A row that is not mounted is an empty placeholder as high as the rows drawn. The host asks the engine for the rows in sight |
| dvui | The walk of the `scroll` draws the rows in view and sizes the leading and trailing space from `len` and the mean row height; the engine holds only the rows that it draws |

| Error | When |
|---|---|
| `LAZY OPTION` | a field of `lazy={{...}}` that is not `initial`, `overscan`, `stripe`, `count`, `offset` or `placeholder`, a field two times, a value of the first three that is not a whole number, `offset` or `placeholder` with no `count`, `count` with no `placeholder`, a `placeholder` that is not the name of a constant, or `count` with `keep_if` or an index |
| `LAZY PLACE` | macOS and Android: the each is not the only child of a `list`. DVUI: the each is not in a `scroll`, `column` or `row`, or its `column` or `row` is not the only child of a `scroll` |
| `LAZY TARGET` | the target has no lazy list (iOS) |
| `EACH` | `onrange=` with no `lazy`, or a second `lazy` or `onrange=` |
| `LAZY HANDLER` | the `onrange` handler writes a model field past the 28th: its write set does not fit the op of the handler |
| `WINDOW GONE` | `window=`: the windowed list was replaced by `lazy` |

### Paged lists

A paged list has more places than the model holds: the app holds one page of rows and loads the page of the places in view. Declare the load in the script on a `Loaded` cache, keyed by the page. The template only mounts it (`{@load page}`) and shows the page:

```
<script lang="roc">
Person : { id : U64, name : Str }

Model : { first : U64, people : Loaded(U64, List(Person), [Canceled, Failed(Str)]) }

nobody : Person
nobody = { id: 0, name: "Loading" }

held : Loaded(U64, List(Person), e), U64 -> List(Person)
held = |cache, at| cache.at(at // 100).ready() ?? []

page = people.at(first // 100).from(load_people!)
</script>

{@load page}
<list id="people">
	{#each held(people, first) as p (p.id) lazy={{ count: 1_000_000, offset: first // 100 * 100, placeholder: nobody }} onrange={|r| first = r.start}}
		<row><text>{p.name}</text></row>
	{/each}
</list>
```

| Part | Rule |
|---|---|
| `count` | The number of places of the list (a Roc expression, it may read the model). `onrange` gets it as `len` |
| `offset` | The place of the first item of the each's list (default 0). Place `p` shows item `p - offset` when the list has it |
| `placeholder` | The name of a constant of the script (or `Module.name`): the item of a row at a place that the list does not have. An item write or `drop` from that row does nothing |
| Loads | `onrange` writes the first place in view; the load of its page starts because its key changed. A page that lands replaces the placeholder rows (they mount again, with no animation) |
| Selection | `onselectionchange` gives places of `[0, count)`. `Lazy.pick_paged(list, offset, places)` gives the items of the page at those places |
| Sort | Put the sort in the key of the load (`(sort, page)`): the source gives the sorted page |
| `scroll_to!` | `Key(k)` finds a row of the page only. `Index(i)` works for every place |
| Render law | `expect-law` renders every place: do not use it with a large `count` |
| L3 | `Lift.each_paged(lens, key, placeholder, Lazy.{ count: \|m\| m.total, offset: \|m\| m.first }, item)` |
| Hosts | The engine and every host see a lazy list of `count` places: no host has its own code for it |

From a windowed list (before 0.0.5):

| Before | Now |
|---|---|
| `window={win}`, a `Lift.Window` field | `lazy`. Delete the field and its `init!` value |
| `Html.list_window(row, height)`, `Mac.list_window(rows)`, `Lift.window` | `Lazy.{ initial: 100 }` (the first rows before the layout is known) |
| `Html.each_window`, `Html.window_rows`, `Mac.each_window` | `Html.each_lazy`, `Mac.each_lazy`, `Dvui.each_lazy`: the app writes its own box |
| `win.top`, `win.height`, `win.focus` read in Roc | `onrange={\|r\| shown = r}`: `r.start`, `r.end`, `r.pinned` |
| a scroll position set by a write of `win.top` | `ctx.scroll_to!` |
| rows of one height, `row` in the window | rows of any height |
| `select=` with `window=` was an error | `select=` with `lazy` works |
| `Ui.table_state(28, 168)`, `Ui.table(labels, id, ...)` | `Ui.table_state`, `Ui.table(id, ...)` |

Examples: `examples/contacts` (10,000 contacts, a search filter, a selection, a detail pane and a button that scrolls to the selection; `examples/macos/contacts` is the macOS twin), `examples/lazy` (100,000 rows), `examples/biglist_l3` (L3, `Html.each_lazy`), `examples/hydrate_lazy_l3` (a server-rendered page that hydrates). The L3 forms are `Html.each_lazy`, `Mac.each_lazy`, `Mobile.each_lazy` (Android) and `Dvui.each_lazy`, with `Mac.each_lazy_kept`, `Mobile.each_lazy_kept` and `Dvui.each_lazy_kept` for a filter. On Android the list is a LazyColumn with one item for each place: a place that is not mounted is a placeholder as high as the last row laid out, the rows near the view are mounted (`overscan`), a text field that has the focus keeps its row mounted, and LazyColumn keeps the first item in view where it is when rows come in above it. `examples/android/rows` is a lazy list. Design and rules: [docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md) 5.13.

## Promises: `{#await}`

An await block shows a pending part while a task runs, then the part for its result. It also takes a load ([`{#await}` on a load](#await-on-a-load)): a load is a value that is shared, cached or changed, and a task is a value that lives in its block and goes with it. A value that follows a key and cancels the old request is a task with `key=`, or a `View.effect` that writes a `Remote` (`examples/dvui/search_l3/search.roc`). In a `.boink` template, write the task after `{#await`, and the parts after `{:then}` and `{:catch}` (from `examples/search`):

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
| No pending flash | `delay={ms}` (a `U64`: a literal, or an expression of the model read at each start): in the first `ms` after a start the await shows what it showed before (nothing on its first mount, the old part on a restart), and a settle in that time shows its part at once. Else the pending part shows at `ms` and stays at least `ms`. `{#await \|io\| search!(query, io) delay={150}}`. The app start gets the delay too, but a server render and the hydration of its page show the pending part at once. A server render, and the hydration of its page, show the pending part at once |

| Limit | Plan row |
|---|---|
| In a settled part, the attribute holes of one element share one read set (the union). Each text hole has its own set, and a handler its write set (AW5) | - |
| The parts of an L3 `Html.await` read all, unless the app puts a `Lift.scope` in the part | - |
| An `{#each}` over a part value (`{:then hits}`, `{#each hits as h (h.id)}`) is read-only: a write to the item, `bind:`, `select=` and a handler with a `Ctx` parameter in the item are the error `AWAIT EACH` (AW6.4) | - |
| In a component on html (AW6.3, `examples/comps`), on macOS and on DVUI (AW6.3d, `examples/dvui/cards`): the task may read the component's state and props, and each use starts its own task. A component's parts read all: the label scope of the use's place gives their labels | AW6 |
| A task that reads an `{#each}` item works on every target with templates, also in an `{:then}` or `{:catch}` part (`examples/rows`). The DVUI details are in [docs/dvui/TEMPLATES.md](dvui/TEMPLATES.md) | AW6 |

The L3 form is `Html.await(key, task!, pending, then, catch)` (`View.await`), and with a delay `View.await_delayed(ms, key, task!, pending, then, catch)` (`ms : s -> U64`). Examples: `examples/search` (template), `examples/settles_l3/app.roc` (L3). Design and rules: [docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md#43-blocks-and-directives) 4.3, [docs/BOINK_TASK_WRITES.md](BOINK_TASK_WRITES.md#4-promises-in-templates-await) 4, results [AW2](BOINK_TASK_WRITES.md#aw2-result-the-await-block-in-the-engine-and-the-hosts) and [AW3](BOINK_TASK_WRITES.md#aw3-result-await-in-boink). Plan rows: [docs/BOINK_CONSOLIDATE.md](BOINK_CONSOLIDATE.md) AW5, AW6.

## Busy and progress: `<progress>` on a phone

`<progress>` is the native busy indicator and the native bar of Android and iOS. The same words are in the macOS target. On the web, use the HTML element `<progress>` or CSS.

```html
{#await |io| load!(page, io)}
	<progress indeterminate aria-label="Loading" />
{:then text}
	<text>{text}</text>
{:catch _}
	<text>Try again</text>
{/await}

<progress value={sent} max={total} indeterminate={total == 0} aria-label="Upload" width={Fill} />
```

| Word | Value | Meaning |
|---|---|---|
| `indeterminate` | none, or a `Bool` in braces | A spinner. `value` and `max` are ignored |
| `value` | any number type, in braces | A bar with the done part of `max`. Not given: 0 |
| `max` | any number type, in braces | The whole. Not given: 100 |

| Case | Result |
|---|---|
| `value` is under 0 or not a number | An empty bar |
| `value` is over `max` | A full bar |
| `max` is 0, under 0 or not a number | An empty bar: a download of unknown length does not look done. Use `indeterminate={total == 0}` for a spinner |
| `value="3"` | The error TYPED ATTRIBUTE: a number goes in braces |
| Screen readers | The role and the value are those of the native view. Give the name in `aria-label` |
| Size | Give a bar `width={Fill}` to have the same width on both systems. A spinner keeps its size and is in the center of a larger `width` |
| Color | `primary` of the nearest `palette` |
| Animation | `in:`, `out:`, `pose` and `animate:flip` work as on each element. A new `value` is drawn at once |
| Battery | A bar asks for no frames. A spinner on Android asks for frames only while it is on the screen |
| Reduced motion | What the system does: with no animations in the Android settings the spinner stands still |

`examples/android/fetch` shows a spinner while a page loads.

## Phone elements: `<scroll>`, `<switch>`, `<slider>` and `<text-field>`

A `column` does not scroll: what is past the end of the screen is cut off. Use `<scroll>` for a page that can be higher than the screen, and `<list>` for many rows of one kind.

```html
<scroll id="settings" spacing={12} padding={All(16)}>
	<switch title="Wi-Fi" bind:checked={wifi} />
	<slider min={0} max={10} bind:value={volume} />
	<text-field bind:value={email} keyboard={Email} autofill={Email} placeholder="Email" />
	<text-field bind:value={password} secure={!show} autofill={Password} placeholder="Password" />
	<text-field bind:value={notes} lines={4} placeholder="Notes" />
	<button onclick={|_, ctx| ctx.scroll_to!("#settings", Index(0), Start)}>Back to top</button>
</scroll>
```

| Element | Rule |
|---|---|
| `<scroll>` | A column that scrolls up and down. It has `spacing`, `padding`, `align` and `palette`, as `<column>`. In a column it takes the room that the other children leave, so a button after it stays on the screen. In it, `height={Fill}` is the natural height, as there is no limit. A `<list>` or a second `<scroll>` in it is at most as high as the window |
| `<switch>` | On or off, with an optional `title`. It sends `change` (`"true"` or `"false"`), and `bind:checked` takes a `Bool`, as for `<checkbox>`. On iOS, `<checkbox>` and `<switch>` look the same |
| `<slider>` | A number from `min` (0) to `max` (100) in steps of `step` (1). It sends `input` at each step of a move. `bind:value` takes a number field. A field of whole numbers needs a whole `min` and `step`. With `step={0}` the slider moves freely |

`<text-field>` also has these attributes:

| Attribute | Value | Meaning |
|---|---|---|
| `secure` | none, or a `Bool` in braces | The text is hidden, for a password. A secure field has one line |
| `keyboard` | `Text` (default), `Number`, `Decimal`, `Email`, `Phone`, `Url` | The keyboard that the system shows. It does not check the text |
| `lines` | a `U32` in braces (default 1) | The rows of the field. With more than 1 the field takes line breaks |
| `autofill` | `Username`, `Password`, `NewPassword`, `OneTimeCode`, `Email`, `Name`, `Phone` | What the system can fill in (a saved password, a one-time code) |

`ctx.scroll_to!` also scrolls a `<scroll>`. The selector names the `<scroll>` or an element around it. `Key(id)` brings the element with that `id` into view, and `Index(i)` the child element `i` of the `<scroll>`. In Roc code without a template, the builders are `Mobile.scroll`, `Mobile.switch` and `Mobile.slider`, and the props `Mobile.secure`, `Mobile.keyboard`, `Mobile.lines`, `Mobile.autofill`, `Mobile.step`, `Mobile.number_of` and `Mobile.on_number`. `examples/android/controls` has each of them.

## Phone elements: `<overlay>`, controls over a picture

The first child of an `<overlay>` fills it. Each other child lies on it at its `anchor`, and a later one is on top of an earlier one. This is the layout of a game: the picture, and its controls on the picture.

```html
<overlay width={Fill} height={Fill} padding={All(12)}>
	<gpu-surface name="game" />
	<row anchor={Top} fill={Rgba(28, 26, 23, 184)} radius={12} padding={All(8)} spacing={8}>
		<text color={Hex(0xffffff)}>{score}</text>
		<button onclick={|_, ctx| Frame.tell!(ctx, "pause")}>Pause</button>
	</row>
	<button anchor={BottomEnd} data-control={3}>Jump</button>
</overlay>
```

| Part | Rule |
|---|---|
| Size | With no `width` or `height` the overlay is as large as its first child |
| `anchor` | On a child: `TopStart` (default), `Top`, `TopEnd`, `Start`, `Center`, `End`, `BottomStart`, `Bottom`, `BottomEnd`. It has no meaning in another parent. A bar along an edge has `width={Fill}` also |
| Blocks | A branch of an `{#if}` has one root, so each child that comes and goes has its own `{#if}` |
| `padding` | On the overlay: the space between its edges and the children on the picture. The first child has no such space |
| `fill`, `radius` | On `column`, `row`, `form` and `scroll`: the background and its round corners. `Rgba(r, g, b, a)` with an `a` under 255 lets the picture through |
| Safe area | The children are in the safe area. In a full screen game only the `<gpu-surface>` goes on to the edges of the screen |
| Touch | A finger on a control, on a `scroll` or on an element with `fill` stays there. A finger on another place, also on a `text` or between the children of a `column`, is on the first child. Each finger is on its own: one can hold a button while another moves in the game |

The same layout on the other targets:

| Target | The layer | The place | A translucent panel |
|---|---|---|---|
| Android, iOS | `<overlay>` | `anchor={BottomEnd}` | `fill={Rgba(0, 0, 0, 160)}` |
| macOS | `<overlay>` | `anchor={BottomTrailing}`, or `horizontal` and `vertical` of the overlay for all | `<box fill={Rgba(0, 0, 0, 160)}>` |
| DVUI | `Dvui.stack`, with a canvas of `width(Fill)` and `height(Fill)` first | `Dvui.anchor(BottomRight)` | `background: rgba(0, 0, 0, 0.6)` |
| Web, Blitz | An element with `position: absolute; inset: 0; pointer-events: none` beside the canvas | CSS | CSS, with `pointer-events: auto` on each panel and control |

On macOS a click obeys the rule of a touch: a `text`, an `image` or a container with no `fill`, no handler and no `data-control` lets it through.

In Roc code without a template, the builders are `Mobile.overlay`, `Mobile.anchor`, `Mobile.fill` and `Mobile.radius`.

## Lists of any value: `{#each}` over `iter`

`{#each SRC as PAT, i (key)}` shows `SRC.iter().with_index()`: `SRC` is any value with `iter` (a `List`, `Dict`, `Set`, a range, an `Iter` chain, the call of a function of the `<script>`), `PAT` is a name, a tuple or a record pattern, and `i : U64` is the position in the shown sequence:

```
{#each users as (id, u), i (id)}
	<li class:odd={i % 2 == 1} onclick={|_| picked = id}>{u.name} ({u.age})</li>
{:else}
	<li>No users</li>
{/each}
{#each tags as t (t)}<span>{t}</span>{/each}
{#each 0..<stars as s (s)}<i>*</i>{/each}
{#each by_age(model) as (id, u) (id)}<p>{u.name}</p>{/each}
{#each rows as { id, label, .. }, i (id)}<p>{i}: {label}</p>{/each}
{#each todos.keep_if(|t| !t.done).iter() as t, i (t.id)}<p>{i}. {t.title}</p>{/each}
```

| Part | Rule |
|---|---|
| A List field | `{#each rows as row (row.id)}` over a List field (or an item's List field), with a plain name, keeps its writable items: `row.done = ...`, `bind:`, `drop(row)` and `select=`. With a pattern its items are read-only; the stored list still reports its edits |
| Any other source | Read-only. On the web, Blitz, macOS and Android the each makes its list one time for each refresh that reaches its source, and its items read from that list: an item read costs O(1). A write that reaches the source refreshes every item. On DVUI the each makes its list from the source each time it reads an item, so an item read costs O(n): there, use it for lists of up to a few hundred items. The O(n) read stays in a `lazy` each (it reads only the items it mounts), in a component module, in the content of a component use, in an `{#await}` part, and in a template whose root is not an element: an each there makes its list for each item read on every host |
| Patterns | A name, a tuple `(id, u)` or a record `{ name, age: years, .. }`, nested, as in a Roc `let`; a record pattern names every field or ends in `..`. A pattern that can fail (a tag, a list, a literal, `\|`, `as`) is the error `EACH PATTERN`: bind a name and `match` in the body, or filter the source |
| The key | Reads the names of the pattern and the template's names, not `i` (`EACH KEY`) |
| Writes | A write to an item of a read-only each (`u.age = 3`, `bind:`, `drop`) or to a name of a pattern is the error `EACH WRITE`; it says how to write the container (`users = users.insert(id, ...)`). `select=` is `EACH WRITE` too: keep the selected key in a field (`picked = id`, `class:selected={picked == id}`). A handler in the item may write other model fields, and its `Ctx` is the root's |
| `keep_if` | `{#each todos.keep_if(f) as t (t.id)}` keeps writable items and takes no index (its env holds the source index); to number the kept items, iterate them: `{#each todos.keep_if(f).iter() as t, i (t.id)}` |
| Order | A `Dict` or `Set` iterates in insertion order until a `remove`, which may reorder it; the rows are keyed and move. For a fixed order, sort in a function of the script (`by_age`). An infinite iterator never ends: take its first `n` (`take_first`) |

Design and rules: [docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md) 5.12a.

## Variants: `{#match}`

A match block shows one case for each tag of a tag union. In a `.boink` template, write the value after `{#match`, and each case after `{:case}`. The pattern is a Roc pattern (from `examples/match`):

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

The file name is the module name, so some names are taken (NAME TAKEN): a Roc builtin (`List`, `Str`, `Bool`, `Box`, `Dict`, `Set`, `Try`, `Iter`, `Stream`, `Range`, `Dec`, the number types, `Json`, `Encoding`, `Crypto`, `Hasher`), a module that every generated module imports (`View`, `Attr`, `Ctx`, `Template`), and `Model` and `Binds`. A name of another module of a package, such as `Form` or `Io`, is free until a template that uses your component needs that module too.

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
| The type of a value prop | The type in `Props` is the type of the value: `level={3}` for `level : U64` is the `U64` 3. A value of another type is a type error at the value in the template. The type can name what the component's `<script>` imports or defines; the parent imports nothing for it |
| Writes | A write in the component calls only the holes that read the path of that bind, also in a component in a component and in slot content |
| Errors (`COMPONENT PROP`) | A `bind:` that is not in `Binds`, a value prop given with `bind:`, a bindable prop given as a value, and a bindable prop that the use does not bind. A bind of the wrong type is roc's type error, at the tag of the use |

## Snippets: typed parameters and recursive snippets

A snippet is a named part of a template. `{#snippet name(a, b)}...{/snippet}` defines it, and `{@render name(x, y)}` shows it. The snippet is expanded where it is rendered. An argument that is a path, such as `draft`, is an alias: a write through the parameter changes the path. Any other argument is a constant.

### Typed parameters

A parameter can have a Roc type after `:`. A parameter with no type stays as it was. Each parameter is typed or not, on its own. The type can be a builtin (`Str`), a type of the `<script>` block, a type of the model module or of an imported module, or a type with a type variable (`List(a)`).

```
<script lang="roc">
import core.Ctx
Row : { id : U64, name : Str }
Model : { draft : Str, rows : List(Row) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { draft: "a", rows: [{ id: 1, name: "x" }] }
</script>

{#snippet line(r : Row, label)}<li>{label}: {r.name}</li>{/snippet}
{#snippet field(value : Str)}<input bind:value={value} />{/snippet}

<main>
	<ul>{#each rows as r (r.id)}{@render line(r, "row")}{/each}</ul>
	{@render field(draft)}
</main>
```

Each argument is checked against the type of its parameter at each render. For the alias `draft`, the type is the type of the field, a `Str`. A wrong argument is a Roc error at the argument in the `.boink` file. The hint names the parameter and its type, for example "The snippet `field` declares the parameter `value : Str`: the argument must have this type." A typed parameter adds no size to a release build: the check is not compiled.

| Rule | What it means |
|---|---|
| Syntax | `name : Type`. A `:` with no type, or a type that is not Roc type syntax, is the error SNIPPET TYPE |
| Render in an `{#await}` part | The argument is not checked there |
| Slot content | A typed parameter on the content of a component's slot is SNIPPET TYPE. The component gives the type of its slot |
| Editor | Hover on a parameter in the body shows its type. Hover on the name in `{@render name(` shows the parameter types. Completion after `:` in `{#snippet` offers the type names. Hover does not work on a parameter in the `{#snippet}` header line |

### Recursive snippets

A snippet can render itself. Use it for data of any depth, such as a tree of files. Every parameter of a snippet that renders itself needs a type. The type tells the function that boink makes from the snippet what it takes. This tree is in `Tree.roc`:

```roc
Tree := [Leaf(Str), Dir(Str, List(Tree))].{
	is_eq : _

	sample : Tree
	sample = Dir("root", [Leaf("a"), Dir("sub", [Leaf("b")])])
}
```

The template renders the tree with the snippet `node`:

```
<script lang="roc">
import Tree
Model : { tree : Tree }
</script>

{#snippet node(n : Tree)}
	{#match n}
		{:case Leaf(name)}<li>{name}</li>
		{:case Dir(name, kids)}<li>{name}<ul>{#each kids as k}{@render node(k)}{/each}</ul></li>
	{/match}
{/snippet}

<ul>{@render node(model.tree)}</ul>
```

Two or more snippets can render each other. Each of them follows the same rules. A snippet that the cycle renders, and that is in no cycle, follows the same rules too.

| Rule | What it means |
|---|---|
| Types | Each parameter of each snippet in the cycle has a type. Without it the error is SNIPPET TYPE, with a hint that shows the type to write |
| No state | A snippet in the cycle has no handler, no `bind:`, no write, no `select=`, no `Ctx` parameter, no `<boink:*>` element, no `{#await}` and no component use. A cycle with one of them is a tree with state, see [A tree that changes](#a-tree-that-changes) |
| `key=` | `key=` on a render of a snippet in the cycle is the error RENDER |
| `{#each}` | No key is needed, as in `{#each kids as k}` above: the items have no state, so nothing tells one from another after a change. A key that you write is not read. Everywhere else, also in a recursive part with state, each `{#each}` needs a key |
| Outside the cycle | The first render from outside the cycle is a view value, as in "A view built from data" below. Its key is its arguments and the names that the cycle reads |
| Depth | The data sets the depth, up to 512 nested elements. A deeper element is left out, and the check build prints a `refused` line for it. The data must end |

Costs: the tree test case `tests/boink/snippet_rec_tree`, as an app in a release build, is 108,932 B. The same view written as a Roc function is 107,715 B, so the recursive snippet adds about 1.2 KB. An app with no recursive snippet gets 0 B.

A recursive snippet with a handler, a write, `bind:` or a component use is in [A tree that changes](#a-tree-that-changes).


## A tree that changes

A snippet or a component can render itself, and each level can have state: handlers that write the node of the level, `bind:` to a node, `{#if}`, `{#each}` and `Ctx` handlers. Use it for data of any depth where each node changes, such as a file tree that opens and closes, a comment thread with a reply box, or a nested form. A level can use other components too.

### A snippet that writes its node

`Tree.roc` is the tree of the earlier sections, with a field `open` for each node:

```roc
Tree := { id : U64, name : Str, open : Bool, kids : List(Tree) }.{
	is_eq : _

	leaf : U64, Str -> Tree
	leaf = |id, name| { id, name, open: Bool.True, kids: [] }

	sample : Tree
	sample = {
		..leaf(1, "project"),
		kids: [
			{ ..leaf(2, "src"), kids: [leaf(4, "main.roc"), { ..leaf(5, "views"), kids: [leaf(6, "Page.boink")] }] },
			leaf(3, "README.md"),
		],
	}
}
```

The page renders the tree with the snippet `node`. Each node has its own button, and each level writes its own node:

```
<script lang="roc">
import core.Ctx
import Tree
Model : { tree : Tree }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { tree: Tree.sample }
</script>

{#snippet node(n : Tree)}
	<li>
		<button onclick={|_| n.open = !n.open}>{n.name}</button>
		<button onclick={|_| n.kids = n.kids.append(Tree.leaf(n.id * 10 + n.kids.len(), "new"))}>add</button>
		{#if n.open}<ul>{#each n.kids as k (k.id)}<span><button onclick={|_| drop(k)}>drop</button>{@render node(k)}</span>{/each}</ul>{/if}
	</li>
{/snippet}

<main><ul>{@render node(tree)}</ul></main>
```

`n.open = !n.open` changes the node that the button is in, at any depth. `n.kids = ...` changes its list, and `drop(k)` removes a kid. The snippet renders the next level in one `{#each}` over `n.kids`. The parameter has a type (`n : Tree`), as each snippet of a recursive part must.

### A component that uses itself

A component can use itself. This is `TreeNode.boink`. Its bind `node` is the node of the level, and its prop `depth` is a constant of each level:

```
<script lang="roc" component>
import Tree
Binds : { node : Tree }
Props : { depth : U64 }
</script>

<li style:padding-left={"${depth.to_str()}rem"}>
	<button onclick={|_| node.open = !node.open}>{node.name}</button>
	{#if node.open}<ul>{#each node.kids as k (k.id)}<TreeNode bind:node={k} depth={depth + 1} />{/each}</ul>{/if}
</li>
```

A page uses it at the root with `<ul><TreeNode bind:node={tree} depth={0} /></ul>`. Each level has its own state, so a toggle at one node does not change another node.

### The rules

| Rule | What it means |
|---|---|
| Types | Each snippet of the part has every parameter typed. A component has its `Binds` and `Props` types |
| One site | The part renders the next level in one `{#each}` over a list of the node, such as `{#each n.kids as k (k.id)}`. A second site, or a site outside such an each, is the error REC EDGE |
| Other arguments | A constant of the next level, such as `depth + 1`, a field of the page, or a parameter that is passed on unchanged. An argument that reads a node of the tree (its parent) is the error REC ARG |
| Writes | A handler writes through its node (`n.open = !n.open`, `n.kids = ...`, `bind:value={n.name}`) or `drop(k)` of an item of the each. A write refreshes the holes of that node only |
| Reads | A node reads its own fields and the places under it. A field of the page that a node reads (`selected == n.id`) makes every level refresh when that field changes |
| Inside a level | A level can use `Ctx` handlers, `{#if}`, `{#each}`, `{#match}`, `{#key}`, `{#await}`, `<boink:*>` elements, other snippets and other components. A component used in a level has the node of that level |
| Not in 0.0.9 | The error REC PLACE for: `select=` or `lazy` on the edge each; slot content or a `{#snippet}` on a component that uses itself; a level in slot content; `drop(n)` of the node itself; `{@render Mod.view at p}` in the part. A module with a recursive part and a plain view, a slot or slot content gets REC PLACE too |
| Two components | Components that use each other are the error COMPONENT CYCLE. It names the files and the uses. Put the components in one file as snippets |

### The cap and the cost

The tree stops at 64 levels, counted from the root. A level past the 64th shows nothing. The empty element has the attribute `data-boink-cap`, which names the cap and the place of the site.

The cost of a recursive part is as follows:

| Part | Cost |
|---|---|
| Code | One body for all levels. The code grows with the number of recursive parts, not with the number of nodes |
| Compile | The body is compiled once for each depth that the data reaches. All the nodes of one depth share it |
| A write | It refreshes the holes of its own node. A write in a deep node does not refresh the nodes above it |
| Exact labels | A write is exact up to a depth that `boink explain` prints. Deeper, a write can refresh a few more holes. The page stays correct |
| An app with no recursive part | No cost |

`boink explain` prints one row for each recursive part. For the snippet page it prints:

```
Page.boink:12:1  recursive part  n  edge n.kids (1 entry per level), cap 64, exact labels to depth 21
```

In an editor, a hover on the place where the next level renders says that it renders the next level, with the cap. Go to definition goes to the snippet, or to the component file.

| Error | When |
|---|---|
| REC EDGE | A snippet of the part has two places where it renders the next level, or a place that is not in an `{#each}` over a list of the node. The message gives the fix |
| REC ARG | A constant argument of the next level reads a node of the tree, or an argument is not passed on unchanged |
| REC PLACE | A form of the table above that is not in 0.0.9. The message names the form |
| COMPONENT CYCLE | Two or more components use each other. The message lists the files and the uses |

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
| Errors (`SLOT`) | At a use: a `{#snippet}` or content for a slot that the component does not have, a slot given two times, a snippet whose number of parameters is not the number of arguments, and more than one root where the slot is the whole body of a block. In content: a write of a slot argument (also `bind:`), and `select=` on an `{#each}` over a slot argument. In the component: a different number of arguments in two renders of one slot, and a slot in a part of an `{#await}`. A slot render without the parentheses (`{@render name}`) is not a slot render: `name` is read as a value, and a slot is not one, so the error is `NOT IN SCOPE` |

The targets: html (web and Blitz), DVUI and macOS. In an editor, the language server gives the type and the source of a slot argument on hover (the component's argument, when it is a path), and goes from the name of a `{#snippet}` at a use to the render of the slot in the component. Examples: `examples/slots`, `examples/slots_nested` (forwarding and nested uses), `examples/slots_args` (arguments). Design and rules: [docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md) 4.6.

## JavaScript components

A `.js` file of the app is a component of a web app, and its name is the tag. `import Chart` finds `Chart.js` beside the template, and `import /lib/ui/Chart` finds `lib/ui/Chart.js` ([Imports by path](#imports-by-path)), as for a `.boink` file. The default export says what the file wraps: a function starts a library, and a text names a web component. The example is `examples/js`.

```js
// Chart.js
export default (node, props, send) => {
  const chart = drawChart(node, props.points);
  chart.onpick = (i) => send({ picked: { Point: i } });
  return { update: (props) => chart.draw(props.points), destroy: () => chart.remove() };
};
```

```js
// Switch.js
customElements.define('my-switch', class extends HTMLElement { /* ... */ });
export default 'my-switch';
```

```
<script lang="roc">
import Chart
import Switch
Model : { points : List({ x : I64, y : F64 }), picked : [None, Point(U64)], dark : Bool }
</script>

<main>
	<Chart points={points} bind:picked={picked}><p>A chart of {points.len().to_str()} points</p></Chart>
	<Switch bind:checked={dark}>Dark</Switch>
</main>
```

| In the template | `Chart.js`, a function | `Switch.js`, a web component |
|---|---|---|
| `name={expr}` | A field of `props` | A property of the element |
| `name="text"` | A field of `props` | An attribute of the element |
| `bind:name={path}` | A field of `props`, and `send({ name: value })` writes it | The property, in and out |
| `id`, `class`, `style`, `data-*`, `aria-*` | On the element around `node` | On the element |
| `on<name>={...}` | Runs when `send({ name: value })` is called | The events of the element |
| Content between the tags | The page shows it until the function has started, and after an error | The content of the element |

### A function

| Part | Rule |
|---|---|
| `node` | An empty `<div>` that only your code changes |
| `props` | An object with the props and the binds. Each `update` gets a new one, and a change that you make to it does not change the model |
| `send({ picked: v, zoom: 2 })` | Writes the binds that it names, in one change of the model. Then runs the handlers `on<name>` of the other names. A name with no bind and no handler does nothing |
| `on<name>={\|v\| ...}`, `{\|v, ctx\| ...}` | For something that happens, not for state. The name has small letters, digits and `_`. The value has the type that the handler uses; a value of another type runs no handler, and the console says so. A name has a bind or a handler, not both (COMPONENT EVENT) |
| `update(props)` | Runs one time after a handler that changes a value in the props, and after `send` has returned. It also gets the values that you sent, so compare before you draw again if that costs much |
| `destroy()` | Runs when the element goes. A move in a keyed `{#each}` keeps the instance |
| An error | The console names the file. Boink calls `destroy` and shows the content between the tags |

`update` and `destroy` are optional. Do not make the function `async`: give the object at once.

### A web component

Boink reads the line `export default 'my-switch';` when it compiles, so write the name as a text, not as a variable. `<Switch>` is then `<my-switch>` in the page. A script in `www/index.html` can define the element too. `Switch.js` then has only this line.

`on<event>|name={|v| ...}` gives a handler the property `name`, and `on<event>|detail.value={|v| ...}` a value in the event's `detail`. The type comes from the use of `v`. The rules are in [docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md), "Values of custom elements".

### Values

Values cross as JSON.

| Roc | JavaScript |
|---|---|
| `Str`, `Bool`, numbers | A string, a boolean, a number. JavaScript rounds integers above 2^53, so send large ids as `Str` |
| A record, a `List` or a tuple | An object, an array |
| `None` | `"None"` |
| `Point(3)`, `Rgb(1, 2, 3)` | `{ Point: 3 }`, `{ Rgb: [1, 2, 3] }` |
| `NaN`, infinity | None: the component keeps the last props, and the console says so |

The type of the bind decides what `send` can write. A value of another type changes nothing, and the console has the line of the template, the file, the name and the reason.

### Files

- A file that imports nothing goes into the site as it is, and needs no other tool. A file that imports a package, another file or CSS is bundled: see [Packages](#packages-in-a-component-file).
- The page loads a file when the first element of it is in the page. `boink build` writes it as `_boink/Chart.<hash>.js`, and `lib/ui/Chart.js` as `_boink/lib-ui-Chart.<hash>.js`. `Web.single` puts it into the one file. There, `export` can only be before a declaration or `default`.
- `boink dev` builds again and reloads the page when you save the file.
- In a static export the page has the content between the tags of a function component. The function starts in the browser.
- Only the web runs JavaScript. Blitz, DVUI, macOS and the phones show the content between the tags, with the warning JS PLATFORM. Without content it is an error.
- A component file of a package works as one of the app: see [Share components in a package](#share-components-in-a-package).

### Packages in a component file

A component file can import npm packages, files of the app, and CSS. It can also be TypeScript, as `Chart.ts`.

```sh
cd src    # the directory of app.roc
npm install uplot
npm install --save-dev esbuild
```

Or name `uplot` in `Build.roc`. Boink then installs it with esbuild ([npm packages from Build.roc](#npm-packages-from-buildroc)).

```js
// Chart.js
import uPlot from 'uplot';
import 'uplot/dist/uPlot.min.css';

export default (node, { data }) => {
  const plot = new uPlot({ width: 600, height: 300, series: [{}, { stroke: 'teal' }] }, data, node);
  return { update: ({ data }) => plot.setData(data), destroy: () => plot.destroy() };
};
```

- Boink bundles with the esbuild in the `node_modules/` beside `app.roc`, or in `.boink/node_modules/` when `Build.roc` has the field `npm`. The esbuild must be inside the directory of the app. Boink starts it without Node.js.
- A package must be in the directory of the app too. One that is only in a `node_modules/` of a directory above is JS IMPORT.
- As soon as one file in use imports something, all component files in use are bundled together. Code that two of them import is in the site one time.
- `boink build` minifies the files and writes them to `_boink/` with a hash in each name. A stylesheet that a file imports loads before the component starts, and its fonts and pictures are files of the site too.
- `Web.single` puts the scripts, the stylesheets and their pictures into the one file. All stylesheets apply from the start.
- `boink dev` builds again when you save a file that a component imports, and when you install a package.
- `boink check` finds a wrong import when the app has esbuild.
- esbuild removes the types of a `.ts` file and does not check them.
- A stylesheet that comes only through `import()` inside a component file does not load. Import it at the top of the file.
- The site has `npm-licenses.txt` with the licences of the packages in the bundle. In `Web.single` they are in the element `#npm-licenses`.

| Message | Cause |
|---|---|
| JS NAME | Two of `Chart.js`, `Chart.ts` and `Chart.boink` are there |
| JS IMPORT | A tag without its `import`, or a plain `import Chart` with `as`. Only an import by path gives another name: `import ./Chart as Plot`. In a component file, a package that is not installed, or a file that is not there |
| NPM TOOL | A component file needs esbuild, and the app has none for this system. The message has the command |
| JS BUNDLE | Another error of esbuild, such as wrong syntax |
| NPM LICENSE (warning) | A package in the bundle has no licence file |
| JS DEFAULT | No default export, or one that is no function and no name of a web component |
| JS TAG (console) | Nothing defines the element that the file names, 5 seconds after the page has loaded |
| JS EVENT, JS PROP | An `on<name>` on a function component whose name `send` cannot give, or with a path. A prop that is no field name, or a name that is there two times |
| COMPONENT EVENT | On a function component: a bind and a handler of one name, or a handler two times |
| JS UNUSED (warning) | An `import` whose tag the file does not use |
| JS MISSING | A template of a package imports a module, and the package has no file of it |
| NPM DEP | A component file of a package imports an npm package that the app did not install |

## The stylesheet of a component

A file `Card.css` beside `Card.boink` is the stylesheet of the component. You write no import and no link. It works for a component of the app and of a package, on the web.

```
Card.boink
Card.css          .card { border: 1px solid #ccc }
```

| Rule | Detail |
|---|---|
| When it is linked | The app uses the component. A component that nothing uses adds no file |
| Order in the page | The stylesheets of packages, then those of the app, then your own (`www/*.css`, or the stylesheets of `www/index.html`). At equal specificity the later one wins |
| Scope | None: the rules apply to the whole page. boink puts `data-css="boink:css/Card.css"` on the outer elements of the component, and `[data-css="boink:css/Card.css"] p` limits a rule to it |
| No element of its own | A component that is only another component gets no link, and the warning CSS UNUSED. Put an element around it |
| `url(...)` and `@import` | The browser reads them as they are written, from `_boink/`. Write the path of a `www/` file from the root: `url(/logo.png)` |
| `boink build` | `_boink/Card.<hash>.css`, of a package `_boink/charts-Card.<hash>.css` |
| `Web.single` | The text is in the `<style>` of the file |
| `boink dev` | A saved stylesheet applies with no build and no reload. A new or removed file is a build |
| Route files | `routes/.../Page.css` and `Layout.css` are not stylesheets of this kind |
| Blitz, DVUI, macOS and phones | boink does not use the file |

## Share components in a package

A Roc package can hold `.boink` templates. boink compiles them for the app's target at each build. One package serves every platform. A package can also hold [JS effects](#js-effects), which run on the web only.

```
charts/
  main.roc          package [Chart] { core: "<roc-boink-core URL>", html: "<roc-boink-html URL>" }
  Chart.boink       a component
  package.toml      optional: boink = "0.0.10"
```

The app names the package in its header, and a script imports the module:

```roc
charts: "https://example.com/charts/1.2.0/HASH.tar.zst",   # or "../charts/main.roc"
```

```html
<script lang="roc">
import charts.Chart
</script>

<Chart title="Sales" />
```

| Rule | Detail |
|---|---|
| Files | In the root of the package, beside `main.roc`, or in directories below it, which a template or a module [imports by path](#imports-by-path) |
| Where boink copies it | `.boink/<app>/_pkg/<key>/`. `<key>` is the name in the header |
| URL package | boink reads it from roc's package cache. When it is not there, boink runs `roc deps` |
| Core | The package and the app must name the same `core`. Else the build stops with CORE MISMATCH |
| Newer boink | With `boink = "<version>"` in `package.toml`, an older boink warns PACKAGE BOINK |
| JavaScript components | A `.js` or `.ts` file beside the templates of the package. See the table below |
| Stylesheets | `Chart.css` beside `Chart.boink`: [The stylesheet of a component](#the-stylesheet-of-a-component) |
| Missing file | A template of the package imports `X`, and the package has no `X.boink`, `X.roc`, `X.js` or `X.ts`: JS MISSING at the import line |

A component file of a package works as one of the app ([JavaScript components](#javascript-components)). boink copies the `.js`, `.ts` and `.css` files of the package into its copy, and the site gets each file in use.

| Part | The app | The package `charts` |
|---|---|---|
| The file | `Chart.js` | `Chart.js` in the package. Two packages can each have a `Chart.js` |
| In the site of `boink build` | `_boink/Chart.<hash>.js` | `_boink/_pkg-charts-Chart.<hash>.js`. A package of a package: `_boink/_pkg-charts-_pkg-ui-Chart.<hash>.js` |
| In `boink dev` | `_boink/js/Chart.js` | `_boink/js/_pkg-charts-Chart.js` |
| npm packages | The app installs them | The app installs them too. A package's file that imports one the app does not have gives NPM DEP, with the line to add |

A package can also hold a [JS effect](#js-effects) module: `Maps.roc` with `Js.call("Maps.geocode")`, and `Maps.js` beside it. boink copies a package with effect declarations too, with or without templates. In the copy, it puts the key of the package before each name. The source does not change.

| Part | The app | The package `maps` |
|---|---|---|
| The name in the source | `Maps.geocode` | `Maps.geocode`. Two packages and the app can each have a `Maps` |
| The name in the copy, in a spec and in a message of the running app | `Maps.geocode` | `maps/Maps.geocode`. A package of a package: `maps/ui/Maps.geocode` |
| In the site of `boink build` | `_boink/fx/Maps.<hash>.js` | `_boink/fx/maps-Maps.<hash>.js` |
| Build check | `JS EFFECT FILE`, `EXPORT` and the others | The same, with the path of the package |
| npm packages | The app installs them | The app installs them too (NPM DEP) |

To make a release, run `boink bundle` in the package folder, or `boink bundle charts` from outside it. Put the archive that it writes on a web server: its URL is the package's version.

| `boink bundle` | Detail |
|---|---|
| Check first | `boink check` of the package, for the html target or for `--target=<name>`. An error stops it |
| Files of the archive | Each `.roc`, `.boink`, `.js`, `.ts`, `.css` file and `package.toml` in the root of the package, and the files below it that an import by path names. Not `Build.roc` |
| Compiled templates | `roc bundle` needs a `.roc` file for each exposed module, so the archive holds the compiled `Chart.roc` of each `Chart.boink`. boink compiles the templates again for each app. You do not write these files |
| Dependencies | Name `core`, `html` and other packages by URL: `roc bundle` refuses a path out of the package |
| Output | The archive in the working folder, or in `--output-dir=DIR`. boink prints its path |

`boink bundle` of a macOS app is [another command](#a-macos-app-bundle). boink packs a package when you give a folder or a `.roc` file with a `package` header, or when the working folder has no `app.roc` and its `main.roc` is a package.

## A view built from data (`{@render e}`)

A template can show a plain Roc view that the app builds from template values: props, items, match payloads and model fields. The view has no state. Use it when the shape of the view comes from data at run time, such as a tree of any depth or a Markdown document. A recursive Roc function gives the view, so no component is needed for each level.

A tree of any depth, in `Tree.roc`. Its view is a recursive function:

```roc
import core.View
import html.Html

Tree := [Leaf(Str), Node(Str, List(Tree))].{
	is_eq : _

	## A tree of any depth: the view is a recursive function, so no component is needed for each level.
	view : Tree -> View({})
	view = |t|
		match t {
			Leaf(s) => Html.el("li", [Html.class("leaf")], [Html.text(s)])
			Node(s, kids) => Html.el("li", [Html.class("node")], [Html.text(s), Html.el("ul", [], List.map(kids, view))])
		}
}
```

A page shows it with `{@render e}`. Here `root` is a prop and `root_id` is a field of the model:

```
<section class="files">
	{@render Tree.view(root) key={root_id}}
</section>
```

Rules of use:

| Rule | What it means |
|---|---|
| Where | Where an element can stand: an app template, a component, a page or a layout, an `{#if}` branch, an `{#each}` item, a `{#match}` case, a `{#key}` block, an `{#await}` part, a snippet or the content of a use. Not in the content of `template`, `noscript`, `iframe`, `xmp`, `noembed` or `noframes` (INERT HOLE) |
| Refresh | The view keeps the values of the names it reads. When one of them changes, the view is built again. When the new value is equal (`==`), nothing happens |
| `key=` | `key={k}` gives the key: the view is built again only when `k` changes. `k` is a `Str`. The option comes after the expression, at most once |
| Equality | Without `key=`, every name the view reads needs an equality (`is_eq`). The tree type above has `is_eq : _` for this; `key=` also removes the need. A function value gives the error VIEW KEY. A nominal type with no `is_eq` gives Roc's `missing method` error ("requires the is_eq method") at the expression, VIEW KEY at the `{@render}`, or both. The arguments of a recursive snippet need `is_eq` too, and a snippet takes no `key=` |
| Handlers | A view with no state cannot write the model, so a handler in it is left out. The check build prints a line that names the attribute, for example `onclick left out: {@render} has no state`. The release build prints no line, and the other attributes stay |
| Security | The view goes through the same escaping and attribute rules as every other view (docs/RECIPES.md, "XSS"). A `script` element of the data is left out, on every target; the check build prints a `refused` line. Tag and attribute names that come from data must come from a list of your own |
| Types | `e` is a `View({})`. A view with state (a `View(Model)` with handlers) is a Roc type error at the `{@render}`, with the hint RENDER TYPE. Use `{@render Mod.view at p}` for that view (see the table below) |

Note on the root of an app template: an expression there that reads no template name, such as `{@render Tree.view(root)}` with `root` a literal, is read as `{@render Mod.view}`, a view with state. A `View({})` value there gives a type error with a hint. Write `{@render View.stateless(e)}` there, or read a template name. In a component or an item, the same expression is the value form.

This form and `{@render Mod.view at p}` differ:

| | `{@render e}` | `{@render Mod.view at p}` |
|---|---|---|
| State | None: the view is `View({})` | A view on a lens of the model |
| Where | Anywhere an element can stand | The root of an app template |
| Names it reads | Template names, as a text hole reads them (props, items, `{@const}`, match payloads, the model) | No template names: the view is built one time |
| Handlers | Left out, with a check-build line | Kept |

Costs:

| Cost | Size or time |
|---|---|
| Release size, first use in an app | About 21 KB of release wasm: the tree view above adds 21,340 B to a copy of the app with a text hole (104,860 B and 83,520 B). An app with no `{@render e}` gets 0 B |
| Run time | Each new shape of the view is built and compiled by the template compiler of the runtime once. The compile is linear in the number of nodes |
| Hydrated page | The data is in the page two times: in the HTML and in the flags. Keep the data small |
| Depth | A view built from data keeps at most 512 nested elements, on the server and in the browser start. A deeper element is left out, and the check build prints a `refused` line for it |
| Browser parser | The HTML parser of the browser keeps 512 open elements in all, and the page elements above the view count. A view nested under N page elements loses its last N levels when the page is read. At hydration the engine finds this and repairs it, and the check build prints a line. The line names the `{@render}` (file, line and column), except for a value in an `{#await}` part, which has no place |

## Share, copy, haptics and the app state on a phone

An Android or iOS app asks the system for these in a handler with `ctx`:

| Call | What the phone does |
|---|---|
| `Mobile.share!(ctx, text)` | opens the share sheet with `text` |
| `Mobile.copy!(ctx, text)` | puts `text` on the clipboard |
| `Mobile.haptic!(ctx, kind)` | gives a short haptic feedback; `kind` is `Tap`, `Success`, `Warning` or `Error` |

`<boink:media feature="app-state" on={...} />` tells the app if it is in front. The handler gets `"active"` or `"background"`: once when the element mounts, then at each change. Use it to pause a game or to store a draft. A turn of the device and a new theme are not a change.

```
<script lang="roc">
import mobile.Mobile
Model : { link : Str, state : Str }
</script>
<column>
	<button onclick={|_, ctx| {
		Mobile.copy!(ctx, link)
		Mobile.haptic!(ctx, Success)
	}}>Copy the link</button>
	<button onclick={|_, ctx| Mobile.share!(ctx, link)}>Share</button>
	<boink:media feature="app-state" on={|s| state = s} />
</column>
```

The system can show no feedback: the user can set haptics off, and a tablet often has no motor. The web targets have no `Mobile` module.

### A game on Android

A game with `main.game` runs in the same APK as any other Android app. `apk.sh` takes four more variables:

| Variable | Value | Default |
|---|---|---|
| `ASSETS` | The folder of the files that `Asset.open!` reads. For an app file `app.roc` with plugins this is `.boink/app/assets` after `boink build` | No files |
| `ORIENTATION` | A value of `android:screenOrientation`, such as `sensorLandscape` | `unspecified` |
| `FULLSCREEN` | `1` hides the bars of the system, and the game is drawn under the camera too. A swipe from the edge shows the bars for a moment | The bars show |
| `FRAME_TIMES` | `1` writes the times of the frames to the log, also in a release APK | No report |

```sh
boink build --target=arm64glibc --opt=speed --output=game.a app.roc
ASSETS=.boink/app/assets ORIENTATION=sensorLandscape FULLSCREEN=1 sh <platform>/android/apk.sh apk out arm64-v8a=game.a
```

An app that reads assets, plays sounds, keeps saves or draws text into images gets the code for this (about 200 KB on arm64). An app that calls `Asset.open!` also gets the decoders of packs, PNG and JPEG (about 230 KB). An app that calls `Audio.open!` also gets the mixer and the decoders of sounds (about 250 KB). Their licenses go to `assets/licenses/` ([The licenses of an app](#the-licenses-of-an-app)). An `<img>` needs none of them. Another app gets nothing of this.

With `FULLSCREEN=1`, a `<gpu-surface>` at the edge of the safe area goes on to the edge of the screen. The other elements of the page stay in the safe area, so no button is under the camera. [`<overlay>`](#phone-elements-overlay-controls-over-a-picture) puts them on the picture. The space around the page has the `palette` of its root element. What the game draws at the edge of its surface can be under the camera or cut by a round corner: put important text in the page, or away from the edge.

With `FRAME_TIMES=1`, `adb logcat -s BoinkTimes` shows a line every 2 seconds. It has the turns for each second and the refreshes of the display that ran no turn because the GPU thread was behind. Each part has three times in ms: the median, the 90th percentile and the longest.

| Part | What it is |
|---|---|
| `turn` | The Roc code of a turn: the steps, the view and the command list |
| `encode`, `write`, `submit` | The GPU thread with the command list: the commands, the copies of the data, the call of the driver |
| `acquire` | The wait for the next image of the window. It is long when the GPU is behind |
| `present` | The copy of the picture to the window |
| `gpu` | The GPU, from the start of the first pass to the end of the last |
| `0: 2048x2048 depth` | The GPU, for each render pass in the order of the list. The passes of a phone overlap, so their sum can be more than `gpu` |

A device without GPU timestamps gives no times of the GPU. The report itself costs one query for each pass. An app without `FRAME_TIMES` has no report.

A finger on the `<gpu-surface>` of the game is a touch in `Frame.Input.controls`, and the first finger is the pointer too. `data-control="N"` on an element of the page makes it the virtual button N. When the app goes to the background, the frame loop and the sound stop, and the saves are on the disk before the system can end the app. When the app comes back, the loop goes on with the same surface, also when the screen has another size. A phone call stops the sound until it ends.

## Launch screen and icon of a phone app

An Android or iOS app starts with the Boink logo on a white launch screen, and the Boink logo is the app icon. To use your own, give the packaging step a PNG file for each:

| Image | Android (`apk.sh`, environment) | iOS (`ios.sh link`, option) |
|---|---|---|
| The icon | `APP_ICON=icon.png`: square, at least 432 x 432 px. The system cuts its corners, to a circle on many phones | `--icon icon.png`: 1024 x 1024 px, no transparency |
| The image of the launch screen | `LAUNCH_IMAGE=launch.png`: square. Keep the art in its middle two thirds (576 x 576 px), because Android 12 and later cuts it to a circle | `--launch-image launch.png`: square. Its size in points is a third of its size in pixels, so 384 x 384 px shows at 128 pt |

```sh
APP_ICON=icon.png LAUNCH_IMAGE=launch.png sh <platform>/android/apk.sh apk out arm64-v8a=app-arm64.a
sh <platform>/ios/ios.sh link sim app.a Notes.app --icon icon.png --launch-image launch.png
```

`boink dev` has no option of its own for these. Its Android build reads the two variables from the environment, and its iOS link shows the Boink logo.

The background colors have no option. On Android the theme is `Theme.Boink.Splash` (the system splash screen of Android 12 and later, a window background on Android 10 and 11), and the colors are the resources `color/boink_splash_background` and `color/ic_launcher_background` of the host project. On iOS the color is `LaunchBackground` in `Assets.xcassets` of the host.

## The limits of memory and time

roc computes the constants of your app while it compiles, and it runs each `expect` of a test. One with a loop that does not end takes more and more memory, or runs for ever. boink then stops roc with the message ROC LIMIT:

```
`roc check` took more than 8.0 GB of memory, so boink stopped it. A constant or an `expect` can have a loop with no end. BOINK_ROC_MEMORY_MB sets another limit.
```

| Limit | Variable | Without the variable |
|---|---|---|
| The memory of roc and its child processes, in MB | `BOINK_ROC_MEMORY_MB` | 8 GB or three quarters of the RAM, whichever is less, but not below 3 GB |
| The time of one run of roc in `boink check`, `build` and `test`, in seconds | `BOINK_ROC_SECONDS` | 1200 |
| The time of one build of `boink dev`, in seconds | `BOINK_DEV_SECONDS` | 300 |

The message names the app, a `.rocl` file, or `Build.roc` with its plugins. roc does not tell which constant it was at. `boink dev` adds the files that changed since the last good build, keeps the running app, and builds again after the next save.

`boink roc` runs roc with the arguments that you give, in the same limits. It is for a program that starts roc. The output and the exit code are those of roc. At a limit the exit code is 1, and the message is on standard error. `--seconds` gives roc less time than `BOINK_ROC_SECONDS`, not more:

```sh
boink roc --seconds=180 check app.roc
```

The app that `boink run` starts has no limit. The limits of a plugin are in [Files and modules from bytes](#files-and-modules-from-bytes).

When boink ends, also after Ctrl+C, it stops roc, the plugins and their child processes. On Linux and macOS they go on when boink itself is killed with SIGKILL, so a program that starts boink ends it with SIGTERM.

## Run a web app in dev mode

`boink dev` builds a web app, serves it and sends each change to the open page. boink serves the page itself, in its own process. The app needs only `boink` and `roc`: no Node.js runs.

```sh
boink new my-app
cd my-app
boink dev                      # or: boink dev -- /about
```

The app file is optional on every host. `boink check`, `build`, `test`, `run`, `dev`, `site`, `bundle` and `plugin pin` follow one rule:

| Arguments | Files in the working directory | What happens |
|---|---|---|
| Name an app file | Any | The command takes that file |
| Name no app file | `app.roc` | The command takes it. The first line is `boink <command>: using app.roc of the working directory` |
| Name no app file | No `app.roc`, but `src/app.roc` | The command takes it. The first line is `boink <command>: using src/app.roc of the working directory` |
| Name no app file | Neither | `boink <command>: no app.roc or src/app.roc in the working directory: give the app file` and exit code 2. `plugin pin` reports a missing `Build.roc` instead |

`main.roc` is not a default.

boink prints the address on stderr at once, before the first build finishes:

```
boink dev: http://127.0.0.1:8788/ (watching /home/you/my-app)
```

The port is 8788 unless you give `--port=N`.

| The port that is in use | What happens |
|---|---|
| The default, 8788 | boink takes the next free port, 8789 to 8807, and says so. The URL line shows the port |
| Each port from 8788 to 8807 | `boink dev: ports 8788 to 8807 are all in use: give a free one with --port=N` and exit code 1 |
| The port of `--port=N` | `boink dev: port N is already in use` and exit code 1. boink does not try another port |

| What you do | What happens |
|---|---|
| Change the markup | The page gets the new markup. No build runs, and the model stays |
| Change the code | boink builds the app, and the page loads again. The model is kept when the new build can read the saved model |
| Change, add or delete a `.roc` file or a template of a local package or platform | boink builds the app, also for a package of a package |
| Change a file in `www/` | The page loads again. No build runs |
| Change the stylesheet of a component | The page gets the new styles. No build runs and the page does not load again |
| Make a compile error | A panel shows the report over the page, under the line "boink dev: the build failed. The page runs the last good build." The page runs on |
| Fix the error | The panel goes away |

The model is saved as JSON. Each type in it needs an `encoder_for` and a `parser_for` method. Records, tag unions, lists and numbers have them. A nominal type of yours declares both:

```roc
Theme := [Light, System, Dark].{
	is_eq : _
	encoder_for : _
	parser_for : _
}
```

With a type that has none, the app starts fresh after each build. boink names the type once, in the terminal and on the page. Roc can also crash on the model: when a type with `encoder_for : _` and another place of the model have the same record, such as `{ id : U64 }` ([roc#14511](https://github.com/roc-lang/roc/issues/14511)). Then the app starts fresh too, and the line names that issue. In a routed app, the page is the one of the browser's address, also when the kept model was on another page. The page state stays only for the same route.

| In the model | After a build |
|---|---|
| A `Form` | Kept when its draft and issue code types have the two methods: values, visited fields, issues and the state. A submit or a check that ran is over, so the state is `Editing` |
| `Remote`, `Loaded`, `Motion`, `Timeline`, `Controls`, GPU handles of core | They have no codec methods, so the app starts fresh |
| A password or another secret | Saved like other text, in the `sessionStorage` of the tab, in dev mode only |

With `Routes.Model` inside a record of your own, the page of the kept route mounts for a moment before the page of the address. Its effects and loads start, and a `Router.push!` of that page leaves one more history entry.

An app with `.export` in `Build.roc` differs: [Static export](#boink-dev).

The server listens on `127.0.0.1` only, so no other computer reaches it. It answers a request only when the `Host` header names `127.0.0.1`, `localhost` or `[::1]`. The port in the header is not checked, so a forwarded port (a devcontainer, `ssh -L`) works. A request of the page that keeps the model also checks `Origin`: the same names, with the `http` scheme. A request with another name gets 403. This stops a web page on another site from reading the dev server through DNS rebinding.

Files in `www/` and `app.wasm` answer one byte range (`Range: bytes=...`, status 206), so a `<video>` in `www/` seeks in `boink dev`. A path with no file extension gets the app's shell, so the routes of the app work after a reload.

boink's dev server sends no `Cross-Origin-Opener-Policy` and no `Cross-Origin-Embedder-Policy` header. No file of the web platform uses `SharedArrayBuffer`, so the page does not need cross-origin isolation. The `Cross-Origin-Embedder-Policy` header would also block cross-origin images and fonts that the page loads. An app that needs `SharedArrayBuffer` needs these headers, and the dev server does not add them.

`--server=PATH` is gone. `boink dev` exits with code 2 and a message when it is given. The 0.0.9 web bundle has no `dev.mjs`, so use boink 0.0.9 with the 0.0.9 bundles. To run the app's own server, name it in `Build.roc` ([Run a full-stack app in dev mode](#run-a-full-stack-app-in-dev-mode)).

## Run a full-stack app in dev mode

### Start a server-rendered app

```sh
boink new my-app --ssr
cd my-app
boink dev
```

`--ssr` writes a web app whose pages a server renders (`--platform=web` only; it includes `--routes`):

| File | What it is |
|---|---|
| `src/app.roc` | The browser half. It takes over the nodes that the server sent |
| `src/server.roc` | The server, on basic-webserver. It renders each page with `Ssr` of the `html` package, and answers 404 for the not-found page |
| `src/Build.roc` | Names `server.roc`, so `boink dev` runs it and `boink build` writes it to `src/build/server` |
| `src/routes/` | The pages and the layout |
| `src/lib/` | Components, functions, types and services |
| `src/specs/home.scm` | A spec of the routes. It runs on the native host with no server |

For production, run `boink build`, then `BOINK_WWW=src/dist src/build/server`. The server reads `HOST`, `PORT` and `BOINK_WWW`. It serves `_boink/`, `favicon.svg` and `favicon.ico`: add the other files of `www/` to `site_files` in `server.roc`.

### The server of an app

An app can have its own server program: a Roc app file in the app directory, on any platform (basic-webserver, basic-cli or your own). Name it in `Build.roc` with the field `server` ([The server and the apps of a project](#the-server-and-the-apps-of-a-project)):

```roc
build : Build
build = Build.{
	server: Server.roc("server.roc").answers(Paths(["/api"])).env([("GREETS_DB", "greets.db")]),
}
```

`boink dev` then builds the server with `boink build`, starts it and sends requests to it. boink's dev server stays in front, on the same port as before:

| Request | `answers(All)` (the default) | `answers(Paths([...]))` |
|---|---|---|
| `/__boink/*` (events, the dev client) | boink | boink |
| `<base>/_boink/*` (runtime, boot, wasm) | boink, from the dev build | boink |
| A path under one of the prefixes | the server | the server |
| Any other path | the server | boink, as without a server |

The server gets these environment variables, and no others:

| Variable | Value |
|---|---|
| `PATH`, `HOME`, `TMPDIR` | boink's own |
| `HOST` | `127.0.0.1` |
| `PORT` | a free port that the system gives. Listen on it: the dev server sends requests there |
| `BOINK_WWW` | the dev site, `<app dir>/.boink/<app>/web/site`: the shell `index.html` and `_boink/` |
| `BOINK_DEV` | `1` |
| The pairs of `.env` | as `Build.roc` gives them. A name that is empty or has `=` stops the start of the server with a message |

The server runs in the app directory. A file that it writes in the app directory itself, in `routes/` or in `www/` is a change that starts a new build. Put its data (a database, uploads) in another subdirectory or outside the app directory. Each line that it writes to stdout or stderr comes to the terminal of `boink dev` with the prefix `server: `.

| What you do | What happens |
|---|---|
| Change the markup | The page gets the new markup with no build, as without a server. boink builds the server again and starts the new one, and the page does not load again |
| Change code that the client and the server use | boink builds both. The page loads again when the new server accepts connections |
| Change a file that only the server uses (`server.roc`, its modules) | boink builds the server again and starts it. The page loads again, and the model is kept |
| Change a file in `www/` | With `answers(All)` the server starts again, because it reads the shell at its start. Then the page loads again |
| Make an error in the server | The panel over the page shows the report, which starts with `server:`. The last good server runs on |
| The server stops by itself | boink prints the exit code and the last 40 lines of the server. The panel shows "the server stopped". The next change starts the server again |

One round of a change: build the client, build the server, stop the old server (SIGTERM, then SIGKILL after 3 s), start the new one, wait until its port accepts a connection (at most 30 s), then load the page again. The builds run one after the other. While the server stops or starts, a request to it waits for at most 20 s; then it gets a page that loads again when the server is ready.

An HTML answer of the server gets the dev client before `</head>`. A compressed HTML answer gets no dev client: do not compress when `BOINK_DEV` is set. When `boink dev` ends, it stops the server.

## Many apps in one project

A project is one site with many bundles, each a web app under a base of its own (`/` for the shop, `/admin` for the admin pages). It is not many apps on one page. The project directory has a `Build.roc` with `apps`, and no `app.roc` of its own (an `app.roc` beside it can be one of the apps):

```roc
build : Build
build = Build.{
	apps: ["shop/app.roc", "admin/app.roc"],
	server: Server.roc("server/main.roc").answers(Paths(["/api"])),
	web: Web.site("dist"),
}
```

```
project/
  Build.roc            apps, server, web (the site of all apps)
  shared/main.roc      a local Boink package: components, Roc modules, CSS
  shared/Card.boink
  www/                 files at the root of the site (favicon, robots.txt)
  shop/app.roc         base /
  shop/routes/
  admin/app.roc        base /admin
  admin/Build.roc      Build.{ web: Web.site("dist").base("/admin") }
  server/main.roc
```

| Rule | Detail |
|---|---|
| An app | A normal app directory with its own `routes/`, `www/` and optional `Build.roc` (plugins, npm, the base). It builds alone too: `boink build shop/app.roc` writes its own `Web.site` directory |
| The base | From the app's own `Web.site(...).base(...)`. In a project the app's own site directory is not used: the app goes to `<project site>/<base>/` |
| Bases | Each app has its own base. One app can be at `/`; no other base is inside the base of an app that is not at `/` (`/admin` and `/admin/x`): `PROJECT BASE` |
| Apps | Each entry of `apps` is a web app with `Web.site`, a `.roc` app file inside the project and not in `.boink`: `PROJECT APP` otherwise |
| Shared code | A local Boink package that each app header names (`shared: "../shared/main.roc"`) ([Share components in a package](#share-components-in-a-package)) |
| Server and root `www/` | Only in the project `Build.roc`. An app `Build.roc` with `server` in a project is `PROJECT SERVER`. A `Paths` prefix of the server must not start with the `_boink` path of any base (`SERVER PATH`) |

| Command in the project directory | What it does |
|---|---|
| `boink build` (or `boink build Build.roc`) | Builds each app in the order of `apps`, one at a time, and writes one site into the `Web.site` directory of the project: each app under its base, the project `www/` at the root. One line for each app (`app: admin/app.roc at /admin (index.html, 404.html)`), then the line of the site and its host configs. Then the server ([The site of a web build](#the-site-of-a-web-build)) |
| `boink check` | Checks each app, then the server |
| `boink build shop/app.roc` | One app alone, as before |
| `boink dev` (or `boink dev Build.roc`) | One dev server for all apps, on one port ([below](#boink-dev-and-boink-test-of-a-project)) |
| `boink dev admin/app.roc` | One app alone, as before |
| `boink test` (or `boink test Build.roc`) | The `expect`s and the specs of each app |

The options of roc go to the build of each app. `--output`, `--headless` and `--export` are for one app, so a project refuses them (exit 2).

The site of the project:

| Path | What it is |
|---|---|
| `<base>/...` | The files of the app, as its own site has them: shells, `404.html`, `_boink/` (each app has its own boot, runtime and wasm), its `www/` |
| `www/` of the project | At the root, as it is. Its `index.html` is a page like any other file (no app shell). A path that two writers have (an app's static route `/admin` and the app at `/admin`, or a project file and an app file) is `WEB CLASH` |
| `404.html` | That of the app at `/`; your `www/404.html` when no app is at `/`; else a plain page of boink's |
| `_redirects`, `_headers`, `staticwebapp.config.json`, `.nojekyll` | At the root only: the rules of each app, the longer bases first, so that a rule of the app at `/` never answers a URL of `/admin` that has a rule of its own. Azure gets one `404`, `/404.html`. The project's `www/hosts/` rules come first |
| `.htaccess` | At the root, that of the app at `/` (or only the 404 page). The `.htaccess` of another app stays in the directory of its base: Apache reads the file of each directory |
| `.boink/project/hosts/` | `vercel.json` and `firebase.json` with the rules of all apps; `nginx.conf` and `Caddyfile` with a block for each app below `/`, which has its own 404 page |

The paths of the last build are in `.boink/project/site-manifest`. Each app keeps its own storage prefix (`<base>:`).

### `boink dev` and `boink test` of a project

`boink dev` in the project directory serves each app under its base (`http://127.0.0.1:8788/`, `http://127.0.0.1:8788/admin/`). It is for web apps: `--host=web` only.

| What | Detail |
|---|---|
| Builds | Each app has its own build directory (`<app dir>/.boink/<app>/`) and its own build number. A change builds the apps whose files changed, one after the other. A change in a shared package builds each app that names it. A line about a build starts with the path of the app (`shop/app.roc: build 2 ok`) |
| Pages | A page hears only of its app: a reload, a markup change or a build report of `admin` does not touch a page of `shop`. Each app keeps its own model over a reload |
| Server | The `server` of the project `Build.roc` runs behind the dev server, as for one app ([Run a full-stack app in dev mode](#run-a-full-stack-app-in-dev-mode)). A `Paths` prefix is from the root of the site. It starts again after a build of an app, and after a change in the directory of the server file or in a local package that it names; then the pages of all apps load again. `BOINK_WWW` is the dev site of the app at `/`, else of the first app |
| Files | `www/` of the project is at the root, beside `www/` of the app at `/`. A change there loads the pages again |
| Restart | After a change of `apps` or of a base, stop `boink dev` and start it again |

`boink test` runs, for each app in the order of `apps`, its `expect`s and then the specs of its `specs/`, under a line `app: shop/app.roc`. Each app uses the default host of its platform unless `--host` names one. `--spec=GLOB` picks specs from all apps: an app with no match runs only its `expect`s, and no match in any app is exit 2. Then boink checks the server file (not with `--specs-only`). All apps run; the exit code is the worst one. `--host=web` starts the server of the project for each app.

Limit: Netlify and Cloudflare Pages apply a rule only where no file matches. A URL of `/admin` that no route of the admin app has (`/admin/nothing`) can get the rewrite of a route of the app at `/` whose first segment is a parameter (`[lang]/[page]` matches `/admin/nothing`), so the root app shows its not-found page with status 200. nginx and Caddy keep each base apart.

## Run a DVUI app in dev mode

`boink dev` builds a DVUI app, opens its window, watches its files and sends each change to the running app. The header of `app.roc` names the release bundle of the platform, as `boink new --platform=dvui` writes it, so it needs only `roc` and `boink`. An app of a checkout of the repository (header `platforms/dvui/main.roc`) also runs, on Linux: boink builds the window host first ([docs/dvui](dvui/README.md#develop-with-boink-dev)).

```sh
boink new my-app --platform=dvui
cd my-app
boink dev                      # or: boink dev -- /about
```

| What you do | What happens |
|---|---|
| Change the markup | The window shows the new markup. No build runs |
| Change the code | boink builds the app. The app restarts and keeps its model |
| Make a compile error | A "Build failed" window shows the report over the app. The app runs on with its last good build |
| Fix the error | The "Build failed" window closes |
| Change the shape of the model | The app starts fresh and shows "Model not kept: REASON" for 5 seconds |
| A rebuild | The main window keeps its size and place. On Wayland it keeps its size only |

## Run a phone app in dev mode

`boink dev` runs an app on an Android phone or emulator, and on the iOS simulator. It builds the app, watches its files and sends each new build to the device. A markup change sends no build, and the model is kept over a build.

```sh
boink dev --host=android    # an Android phone or emulator
boink dev --host=ios        # the iOS simulator, on a Mac with Xcode
```

| What you do | What happens |
|---|---|
| Start the command | boink picks the device, installs the debug host when it is missing or changed, builds the app and starts it |
| Change the markup | The app shows the new markup. No build runs |
| Change a value of a `.rocl` file that the game takes with `live` | The running game has the new value. No build runs. A wrong value shows its line in the banner, and the game keeps the last good one |
| Change the code | boink builds the app. The app restarts and keeps its model |
| Make a compile error | The report shows in a banner at the bottom of the screen. The app keeps running its last good build |
| Fix the error | The next good build removes the banner |
| Press Ctrl-C | The app stops and saves its model. boink ends with exit code 0 |

The first run also builds the debug host. It needs the tools of an Android APK: the SDK (`ANDROID_HOME`), the NDK 27.2.12479018, JDK 21 and Gradle ([DEVELOPING](DEVELOPING.md#an-android-app)).

### Android device

The development app has the id `dev.boink.host`, so a development run does not replace your app on the phone. Each run uses the same development app.

| Case | What boink does |
|---|---|
| One device is listed by `adb devices` | It uses that device |
| Several devices are listed | Give the serial with `--device=SERIAL`, or set `ANDROID_SERIAL` |
| The device is offline or not authorized | boink shows its state and stops |
| No device is listed | Start an emulator (`emulator -avd NAME`), or connect a phone with USB debugging |

boink finds `adb` in `ANDROID_HOME/platform-tools`, else on the `PATH`. It runs arm64-v8a and x86_64 devices.

### iOS simulator

`boink dev --host=ios` runs an app in a booted iOS simulator. It does not run on a device.

| Need | Detail |
|---|---|
| A Mac with Xcode | `xcrun simctl` must run. On another system boink stops with a message |
| A booted simulator | boink uses a booted one. It does not boot one: start it with `xcrun simctl boot NAME`. `xcrun simctl list devices available` lists the names |
| More than one booted simulator | Give the UDID or the name with `--device=ID` |

The simulator app has the bundle id `dev.boink.host`.

## Test an app

`boink test` runs the tests of an app in two parts:

1. The `expect`s of the app, with `roc test`. When `Build.roc` names a server, `boink check` of the server file follows.
2. Each spec in the `specs/` directory of the app, on one host. A spec is a `.scm` file: the steps of a user and the checks after them ([BOINK_SPECS](BOINK_SPECS.md)).

```sh
boink test                       # the expects, then the specs on the host of the app's platform
boink test --spec='counter*'     # only the specs whose file name matches
boink test --specs-only --bless  # write the golden NAME.verdict beside each spec
```

| Option | Meaning |
|---|---|
| `--host=H` | The host of the specs. Without it, the host of the app's platform: `native` for a web app (TestHost, with no browser), `blitz`, `dvui`, `macos` or `android`. `web` runs a web app in headless Chromium; `blitz` and `dvui` run the app on the spec driver of that platform, with no window; `macos` and `android` run it on the test host of that platform. `ios` comes in a later version |
| `--flavor=F` | `web` only: the build that the specs run on. `check` (the default: `expect-law` and the other check steps work) or `release` |
| `--install-browser` | `web` only: download the browser of the web specs into the cache of boink, then stop |
| `--spec=GLOB` | Only the specs whose file name matches. `*` is any text, `?` is one character |
| `--no-specs` | Only the `expect`s |
| `--specs-only` | Only the specs |
| `--bless` | Write the golden of each spec from the lines of the run |
| other options | Options of `roc test`, as `--roc=PATH` |

| Exit code | Meaning |
|---|---|
| 0 | All `expect`s and all specs pass. 2 when `roc test` only warned |
| 1 | An `expect`, the server check or a spec fails. A failed `roc test` or server check stops the command before the specs |
| 2 | A bad command line, a host that cannot run here, or no spec that matches `--spec` |

Every template of `boink new` has a spec in `src/specs/`, beside `app.roc`: the counter has `counter.scm`, the routed templates (`--routes`) have `routes.scm`, and the server-rendered one (`--ssr`) has `home.scm`. `boink test` runs it on the host of the app's platform (the native host for a web app), so a new web, Blitz, DVUI, macOS or Android app passes at once. iOS has no spec host yet: use `--no-specs`. Its spec names no app: the app is the one of the app directory.

A spec, `specs/counter.scm`, for the counter of `boink new`:

```scheme
(test "counter goes up and down"
  (setup)
  (steps
    (click (role button :name "+"))
    (click (role button :name "+"))
    (expect-text (css "b") "2")
    (click (role button :name "-"))
    (expect-text (css "b") "1")))
```

```
$ boink test
specs (native): counter.scm  passed 5 of 5
specs (native): 1 of 1 passed
```

### The rules of a spec in an app

| Rule | Detail |
|---|---|
| The app | A spec with no `(app ...)` tests the app under test. `(app "PATH")` is a path from the app directory. `(app "dvui.roc" dvui)`, `(app "x.roc" macos)` and `(app "y.roc" android)` name the app of the DVUI, macOS and Android hosts. Each host takes the `(app ...)` of its own kind, else the app under test |
| Goldens | Optional. When `NAME.verdict` is beside `NAME.scm`, the lines of the run must be equal to it (the reason after ` # ` and the `react` lines are not compared). Without a golden, the spec passes when all its steps pass |
| A host golden | A host that refuses a step, or that has other steps in an `(only ...)` block, has its golden in `NAME.<host>.verdict`. `--bless` writes it there |
| No silent skip | A host that cannot run a step of the spec gives one `error` line for the whole spec, and the spec fails (unless its golden holds that line). A spec whose `(hosts ...)` does not name the host gives one `skip` line and passes |

### The native host

| Item | Detail |
|---|---|
| Where it runs | x86_64 Linux |
| Which apps | An app on the web platform of a Boink checkout (`platforms/web`), or on the release URL of `roc-boink-web` |
| The spec platform | Of a checkout: `platforms/spec`, and boink builds its host. Of a release: the bundle `roc-boink-spec-platform` of the same release, with its built host. boink reads its URL from `urls.txt` beside the web bundle (downloaded once into `~/.cache/boink/spec/release/`), and Roc downloads the bundle |
| What it needs | zig, to link the spec host: `ZIG`, else `tools/zig/zig` of the checkout, else `zig` on the `PATH`. For a release: curl, for `urls.txt` |
| Its files | `.boink/test/native/` in the app directory: the host object (of a checkout) and one program for each app |
| Time limit | 60 s for each spec |
| What it does not run | Real time (`wait`, `until`), layout and style checks, allocation counts, checks of a served page. Use `role`, `label` and `text` locators for specs that must run on all hosts |

### The Blitz and DVUI hosts

| Item | `--host=blitz` | `--host=dvui` |
|---|---|---|
| Where it runs | x86_64 Linux | x86_64 Linux |
| Which apps | Apps on the web or Blitz platform of a Boink checkout, or on the release URL of `roc-boink-web` or `roc-boink-blitz` | Apps on the DVUI platform of a Boink checkout, or on the release URL of `roc-boink-dvui-platform` |
| What it needs | Of a checkout: `cargo` (`scripts/blitz.sh spec-host` builds the host; the first build takes long). Of a release: curl | zig (of a checkout, `zig build spec-dvui-host` builds the host; a release has it built), and for a release curl |
| Its files | `.boink/test/blitz/` in the app directory | `.boink/test/dvui/` in the app directory |
| Time limit | 60 s for each spec | 60 s for each spec |

### The macOS host

| Item | On x86_64 Linux | On an arm64 Mac |
|---|---|---|
| What runs the spec | The Linux test host: the engine of the macOS platform with a recording sink, no AppKit | The Swift test host, on AppKit views |
| Which apps | Apps on the macOS platform of a Boink checkout, or on the release URL of `roc-boink-macos` | Apps on the macOS platform of a Boink checkout |
| What it needs | zig (of a checkout, `zig build macos-linux` builds the host; a release has it built), and for a release curl | zig and Xcode (`scripts/macos.sh host test` builds the host), and a window server |
| Its files | `.boink/test/macos/` in the app directory | The same |
| Time limit | 60 s for each spec | 120 s for each spec |
| What it does not run | `test-id` locators, checks of a served page, `wait` and `until`, `expect-react` | The same |

On a Mac the test host replaces the host library of the checkout's macOS platform. Run `scripts/macos.sh host` before you build the app for use.

### The Android host

`boink test --host=android` builds the app for x64glibc and links it with the Linux test host of the Android platform: the engine of the Android platform with the recording sink of the macOS Linux test host. There is no device, no emulator and no Kotlin host.

| Item | Detail |
|---|---|
| Where it runs | x86_64 Linux |
| Which apps | Apps on the Android platform of a Boink checkout, or on the release URL of `roc-boink-android` |
| What it needs | zig (of a checkout, `zig build android-linux` builds the host; a release has it built), and for a release curl |
| Its files | `.boink/test/android/` in the app directory |
| Time limit | 60 s for each spec |
| What it does not run | The steps that the macOS host does not run (`test-id` locators, checks of a served page, `wait` and `until`, `expect-react`), `:kind touch` and `long-press` (its pointer is a mouse or a pen), `expect-appkit` |

Use `(only android ...)` for steps that only this host runs.

For an app on a release URL, the Blitz, DVUI, macOS and Android hosts come from the same release, beside the platform bundle: the archive `boink-spec-HOST-x86_64-linux.tar.gz` (the platform to build the app on, and the built host) and the emit tool of `boink-spec-web-x86_64-linux.tar.gz`. boink checks each archive against the release's `SHA256SUMS` and unpacks it into `~/.cache/boink/spec/tools/SHA256/`. These archives are for x86_64 Linux only. On a Mac, the macOS host of a release URL refuses: the Swift test host is in a checkout only.

### The web host

`boink test --host=web` builds the app for the web, serves it with the dev server of boink in test mode, and runs each spec in headless Chromium.

```sh
boink test --host=web --install-browser   # once: the driver and the browser into the cache of boink
boink test --host=web                     # the expects, then the specs in the browser
boink test --host=web --flavor=release    # the specs on the release build
```

| Item | Detail |
|---|---|
| Where it runs | Linux and macOS |
| Which apps | Apps on the web platform of a Boink checkout, or on the release URL of `roc-boink-web` |
| What it needs | The Playwright driver: `BOINK_SPEC_DRIVER_DIR` (a directory with a `playwright` command), else the driver of the checkout (`tools/playwright`, from `scripts/fetch-tools.sh`), else the driver that `--install-browser` puts into the cache of boink. The browser: `BOINK_SPEC_BROWSER_DIR` (a Playwright browsers directory, such as `tools/ms-playwright` of the checkout), else the cache of boink (`~/.cache/boink/spec/VERSION/ms-playwright`, or under `XDG_CACHE_HOME`), which `--install-browser` fills |
| `--install-browser` | Downloads Node 26.15.1, the npm package playwright-core 1.64.0 (the driver) and chromium-headless-shell 156.0.8078.4 (Playwright's revision 1248) into `~/.cache/boink/spec/VERSION/`. boink checks the SHA-256 of each file against its own pins (`zig/boink/src/specrelease.zig`) and does not use a file that differs. It needs curl, tar and unzip. x86_64 Linux and arm64 macOS only |
| The runner of a release | The archive `boink-spec-web-SYSTEM.tar.gz` of the same release (the runner, the emit tool and the test scripts of the page), beside the web bundle. boink checks it against the release's `SHA256SUMS` and unpacks it into `~/.cache/boink/spec/tools/SHA256/`. The page's other scripts are the bundle's `dev/www/` |
| The page | The app is at the root of the test server (or at its base path). The page has no dev client, and it gets the test clock and the other test scripts that a spec needs. A spec needs no `(app ...)` |
| The app server | When `Build.roc` names a server, boink builds it and starts it behind the test server, as in `boink dev` (`BOINK_DEV=1`, `BOINK_WWW` is the test site). A spec with `(setup (page "/PATH"))` opens the page of the server, from the base path of the app. The lines of the server go to `.boink/<app>/test/server.log` |
| Its files | `.boink/test/web/` in the app directory: the runner (tests/spec/web.roc of the checkout, built once; none for a release) and one build for each app |
| Time limit | 180 s for each spec, the browser start included |
| What it does not run | Allocation counts, `expect-tasks` |

A handler that takes a `Ctx` cannot run in an `expect`: an `expect` is pure, and the handler is an effect. A spec on the native host runs it, with the effects recorded ([RECIPES 8](RECIPES.md#8-tests-testhost-and-specs)).

## A macOS app bundle

`boink build` writes one program. `boink bundle` builds an app on the macOS platform and writes it as `NAME.app` in the working directory, which you can open from Finder. It runs on macOS only, because it uses `codesign`, `sips` and `iconutil`.

```sh
boink bundle --id=com.example.notes --version=1.0 --opt=size
```

| Option | Sets | Without it |
|---|---|---|
| `--name=NAME` | The name of the `.app`, of the program and in the menu bar | The name of the app file, or of its directory for `app.roc`, with a capital first letter. For `src/app.roc`, it is the directory above `src/` |
| `--id=ID` | The bundle identifier, a reverse DNS name. macOS keeps the app's storage under it | `dev.boink.NAME` |
| `--icon=PNG` | The icon, a PNG of 1024 x 1024 pixels | `assets/icon.png` of the app, else no icon |
| `--version=V` | The version that users see, one to three numbers with dots | `1.0` |
| `--build=N` | The build number, in the same form | `1` |
| `--url-scheme=S` | The scheme of the app's [deep links](RECIPES.md#deep-links) | No scheme |
| `--sign=IDENTITY` | The identity of `codesign` | An ad-hoc signature |

The other options are those of `boink build`, without `--output`: the output is always `NAME.app`.

The bundle holds the program, `Info.plist`, the icon and a copy of the app's `assets/`. An app that calls `GpuDevice.open!` also gets the two GPU libraries in `Contents/Frameworks`. The [licenses](#the-licenses-of-an-app) of the code in the bundle are in `Contents/Resources/licenses`. An app that uses `Asset`, `TextRaster`, `Audio` or `Saves` gets `libboink_media.dylib` in the same way. One that calls `Asset.open!` also gets `libboink_packs.dylib`, and one that calls `Audio.open!` gets `libboink_audio.dylib`. A second run replaces `NAME.app`. A directory or file of that name that `boink bundle` did not make stays, and the command fails.

### Sign and notarize

An ad-hoc signature is good for your own Mac. A Mac blocks a copy that arrives through a browser, mail or AirDrop. To give the app to others, you need a Developer ID certificate from Apple, and Apple must notarize the app. `boink bundle` signs with your identity, the hardened runtime and a secure timestamp, which notarization requires. It does not notarize.

```sh
boink bundle --id=com.example.notes --sign="Developer ID Application: Your Name (TEAMID)"
ditto -c -k --keepParent Notes.app Notes.zip
xcrun notarytool submit Notes.zip --keychain-profile PROFILE --wait
xcrun stapler staple Notes.app
```

`xcrun notarytool store-credentials PROFILE` stores your Apple account under the name `PROFILE` once. `stapler` attaches Apple's ticket to the app, so make the archive that you give to others after that step. CI builds the bundle on a Mac. The signing with a Developer ID and the notarization have not been run.

## An iOS app

An iOS app uses the platform `ios`, from the release bundle `roc-boink-ios`. The bundle has the Swift host and the engine, so the app needs no Xcode project. It needs a Mac with Xcode 26 or newer. The iOS libraries are arm64 only.

```sh
boink new my-app --platform=ios          # downloads manifest-ios.json (or --urls=FILE)
cd my-app
boink dev --host=ios                     # run in the simulator, see above
boink build --target=arm64mac --output=app.a
sh <roc cache>/<hash>/ios/ios.sh link sim app.a Notes.app
sh <roc cache>/<hash>/ios/ios.sh link device app.a Notes.app --sign "Apple Development: ..."
```

| Step | Result |
|---|---|
| `boink new my-app --platform=ios` | A counter app for iOS. Its next step is `boink dev --host=ios` |
| `boink build --target=arm64mac --output=app.a` | The app archive, the input of `ios.sh link` |
| `ios.sh link sim app.a Notes.app` | An app for the simulator, signed ad hoc, so no Apple account is needed |
| `ios.sh link device app.a Notes.app --sign IDENTITY` | An app for a device, signed with `IDENTITY` |

`<roc cache>/<hash>` is the directory of the unpacked `roc-boink-ios` bundle in the Roc cache. The hash is in the platform URL of `app.roc`. `ios.sh` finds `boink` on the `PATH`, or at the path in `BOINK`.

A device app is signed with the identity that you pass with `--sign`. Xcode makes that identity from your Apple ID, and it makes the provisioning profile that a device needs. The link does not add a profile. Without `--sign`, the device app is not signed. The other options of `link` (`--bundle-id`, `--name`, `--version`, `--build`, `--scheme`) are in the iOS part of [Ship a phone app to a store](#ios).

A game also has these options of `link`:

| Option | Sets | Without it |
|---|---|---|
| `--assets DIR` | The folder of the files that `Asset.open!` reads. For an app file `app.roc` with plugins this is `.boink/app/assets` after `boink build` | No files |
| `--orientation landscape`, `portrait` or `all` | The sides of the phone that can be up | `all`, but not upside down |
| `--fullscreen` | No status bar and no home indicator, and the game is drawn under the camera too | The bars of the system |

An app that calls `GpuDevice.open!`, or that uses `Asset`, `TextRaster`, `Audio` or `Saves`, gets the libraries for them. Another app gets none. The licenses of the code in the app are in its folder [`licenses/`](#the-licenses-of-an-app).

Fingers, `data-control`, the full screen and the pause in the background work as in [a game on Android](#a-game-on-android). In low power mode iOS gives 30 frames each second.

The release bundle holds:

| Part | Content |
|---|---|
| `roc-boink-ios` | The platform: `main.roc`, `Host.roc`, `Worker.roc`, the template for `boink new`, and `ios/`: `ios.sh` (only `link`), the libraries for the simulator and for devices, the headers, the app's `Info.plist` and asset catalog |
| `roc-boink-core`, `roc-boink-mobile` | The packages that the platform names |
| `manifest-ios.json` | The bundle URLs and hashes that `boink new --platform=ios` reads |
| `header-ios.roc` | The header of an iOS app |
| `LICENSE`, `LICENSE-UPL`, `THIRD_PARTY_NOTICES.md`, `THIRD_PARTY_LICENSES.md` | The licenses, with the texts in `licenses/` |

## Ship a phone app to a store

An app has its own identity: an application id, a name, and a version. Two apps with different ids install side by side.

### Android

Build the app archives as for a debug APK (`boink build --target=arm64glibc` and `x64glibc`, see DEVELOPING "An Android app"), then make the file with `apk.sh` of the platform bundle:

```sh
export APP_ID=com.example.notes APP_NAME="Field Notes" VERSION_CODE=1 VERSION_NAME=1.0
export KEYSTORE=$HOME/keys/upload.jks KEY_ALIAS=upload
read -rs KEYSTORE_PASSWORD && export KEYSTORE_PASSWORD
sh <platform>/android/apk.sh bundle  out arm64-v8a=app-arm64.a x86_64=app-x64.a    # out/app-release.aab, for Google Play
sh <platform>/android/apk.sh release out arm64-v8a=app-arm64.a x86_64=app-x64.a    # out/app-release.apk, to install by hand
```

| Variable | Value | Default |
|---|---|---|
| `APP_ID` | The application id, such as `com.example.notes`: two or more parts with dots. A store never lets you change it | `dev.boink.host` |
| `APP_NAME` | The name under the icon | `Boink` |
| `VERSION_CODE` | A whole number from 1. Google Play takes an upload only with a larger number than the last | 1 |
| `VERSION_NAME` | The version that people see, such as `1.2.0` | `0.1` |
| `KEYSTORE` | Your key store file. It signs the release APK and the AAB | none |
| `KEY_ALIAS`, `KEYSTORE_PASSWORD` | The key in the key store, and the password of the store. Both are needed with `KEYSTORE` | none |
| `KEY_PASSWORD` | The password of the key | `KEYSTORE_PASSWORD` |

`bundle` and `release` need the first four. `apk.sh apk` (the debug APK) reads the same variables and signs with the debug key. `boink dev` always uses the id `dev.boink.host`, so a development run does not replace your app on the phone.

Make a key once, and keep the file and its password safe: an app's updates must be signed with the same key.

```sh
keytool -genkeypair -keystore upload.jks -alias upload -keyalg RSA -keysize 2048 -validity 10000
```

Keep the key store and the passwords out of the repository. The identity can live in a script of your app that exports the first four variables and calls `apk.sh`. Without `KEYSTORE`, `bundle` makes an unsigned AAB and `release` makes `app-release-unsigned.apk`, for you to sign.

### iOS

`ios.sh link` takes the identity as options:

```sh
ios.sh link device app.a Notes.app --bundle-id com.example.notes --name "Field Notes" --version 1.0 --build 1 --scheme notes --sign "Apple Distribution: ..."
```

| Option | Value | Default |
|---|---|---|
| `--bundle-id` | The bundle identifier | `dev.boink.app` |
| `--name` | The name under the icon | The name of the `.app` |
| `--version` | The version that people see: one to three numbers with dots | `1.0` |
| `--build` | The build number. It grows with each upload | 1 |
| `--scheme` | The app opens `NAME://...` links, as in "Links into the app" | none |
| `--sign` | The signing identity of your developer account. A device also needs a provisioning profile | unsigned |

## Limits of the engine: rows and block handles

The number of rows that an app shows is bound by memory. The handle spaces of the engine are far larger than any memory.

| Limit | Value |
|---|---|
| Live blocks (the root, each row and each part that has its own block) | 2^32 - 1 (4,294,967,295). One more stops the app with "engine: too many blocks" |
| Rows on the web (wasm32, 4 GiB of address space, about 470 B a row) | about 8 million with the model and the op buffer |
| Rows on a native host (64-bit) | the memory of the machine; about 0.7 to 0.9 KB a row, so a machine with 64 GB holds tens of millions |
| Node handles (u32, one for each DOM node or view that a template makes) | 2^32 divided by the nodes of a row. A row of 3 nodes allows about 1.4 billion rows. A mount that needs more fails with "engine: too many nodes" |
| Uses of one block slot | 2^21 (2,097,152). A slot that freed that often is retired and is never used again |

Use `{#each ... lazy}` (see "Lazy lists") when a list has more rows than a screen shows: only the rows in view are mounted.

### The block handle

A block handle is a `Template.Block`, a `U64`. The engine checks it on each use, so an event, timer, task or reply for a block that is gone does nothing, also when a new block took its slot.

| Bits | Content |
|---|---|
| 0 to 31 | the index of the block (`NONE`, 2^32 - 1, is never a block) |
| 32 to 52 | the generation of the slot (21 bits) |
| 53 to 63 | 0: every handle is below 2^53, so JavaScript holds it as one exact `Number` |

### Handles on each wire

| Surface | Form of a block handle |
|---|---|
| Web op buffer (ON, SUB, UNSUB, LEAVE, LAZY) and the exports `dispatch`, `fire`, `boink_left`, `lazy_*` | two `u32` words: the low word, then the high word (the generation) |
| runtime.js | one `Number`, `low + high * 4294967296`; no `BigInt` |
| macOS, Android and the Linux test hosts | the field `uint64_t block` of the record `boink_op`, and `uint64_t block` in the entries `boink_engine_dispatch`, `fire`, `left` and `lazy_*`; Kotlin `Long`, Swift `UInt64` |
| Blitz and DVUI | `u64` |

The record `boink_op` is 48 bytes, align 8: ten `uint32_t` (`code`, `a`, `b`, `c`, `d`, `s1_off`, `s1_len`, `s2_off`, `s2_len`, `pad`) and `uint64_t block` at byte 40. A record that names a block (CLONE, SUB, UNSUB, LEAVE, REVIVE, LAZY) has it in `block`; every other record has `block` = 0.

The mobile wire (`packages/mobile/boink_mobile.h`, `tests/mobile/wire-v1.json`) is version 1. It has the same record: `BOINK_MOBILE_RECORD_SIZE` 48, `BOINK_MOBILE_RECORD_ALIGN` 8. A host keeps the block whole: the low word alone is a stale handle. Node handles are `uint32_t`; handle 0 is the root and `BOINK_NONE` is no handle.

## The markdown package

The package `roc-boink-markdown` (import name `md`) reads Markdown into a plain tree of Roc values. It has no dependency, so it works in a browser app, in a server and in a tool. The value is a list of blocks, and a block holds inlines: text, with no byte offsets. A view renders it with a recursive Roc function.

```roc
app [main] {
	pf: platform "<roc-boink-web URL>",
	core: "<roc-boink-core URL>",
	html: "<roc-boink-html URL>",
	md: "<roc-boink-markdown URL>",
}

import md.Md
```

`Md.parse(text, opts)` gives `List(Md.Block)`. It never fails: a text that is not Markdown is a paragraph. CommonMark 0.31.2 and the GFM pipe tables are read. Link reference definitions are resolved and removed. Front matter and boink holes are not read.

| Option | Meaning |
|---|---|
| `tables` | GFM pipe tables become `Table` |
| `autolinks` | With `Bool.True`, the GFM extended autolinks in a text become `Link` values: `www.` addresses, `http://` and `https://` addresses, and email addresses (`auto: Extended`). Text in code, in raw HTML, in a link and in an image alt is not changed |
| `ids` | Each heading gets an `id`, the GitHub slug of its text, with `-1`, `-2` for a repeat. With `Bool.False`, `id` is `""` |
| `max_depth` | The most nesting of quotes, lists and items, and of emphasis and links. Deeper content joins the container at `max_depth`, so a render function never recurses deeper |

`Md.default` is `{ tables: Bool.True, autolinks: Bool.True, ids: Bool.True, max_depth: 32 }`.

| Type | Forms |
|---|---|
| `Md.Block` | `Para(inlines)`, `Heading({ level, id, content })`, `Rule`, `Code({ info, text })`, `Html(text)`, `Quote(blocks)`, `List({ ordered, start, tight, items })`, `Table({ aligns, head, rows })` |
| `Md.Inline` | `Text(text)`, `Code(text)`, `Soft`, `Hard`, `Emph(inlines)`, `Strong(inlines)`, `Link({ dest, title, content, auto })`, `Image({ src, title, alt })`, `Html(text)` |
| `Md.Align` | `Plain`, `Left`, `Center`, `Right` |

Both types have `==` and the JSON methods (`Encoding.Json`), so a tree can go from a server to a browser. A table row has one cell for each column. `Soft` is a line end in a paragraph: show a space or a line end. `Html` values are written as in the text, and `dest` and `src` are as written, with escapes and references decoded: the reader decides what is safe (for example, allow only `https`, `http` and `mailto` links).

| Function | Gives |
|---|---|
| `Md.plain(inlines)` | The text of inlines with no markup, for alt text, search and ids |
| `Md.slug(text)` | The GitHub heading slug of a text |

A recursive render function, with `Html.el`:

```roc
inline : Md.Inline -> View(m)
inline = |i|
	match i {
		Text(t) => Html.text(t)
		Code(t) => Html.el("code", [], [Html.text(t)])
		Soft => Html.text(" ")
		Hard => Html.el("br", [], [])
		Emph(xs) => Html.el("em", [], List.map(xs, inline))
		Strong(xs) => Html.el("strong", [], List.map(xs, inline))
		Link(l) => Html.el("a", [Html.attr("href", l.dest)], List.map(l.content, inline))
		Image(im) => Html.el("img", [Html.attr("src", im.src), Html.attr("alt", im.alt)], [])
		Html(_) => Html.text("")
	}

block : Md.Block -> View(m)
block = |b|
	match b {
		Para(xs) => Html.el("p", [], List.map(xs, inline))
		Heading(h) => Html.el("h${h.level.to_str()}", [Html.attr("id", h.id)], List.map(h.content, inline))
		Quote(bs) => Html.el("blockquote", [], List.map(bs, block))
		Code(c) => Html.el("pre", [], [Html.el("code", [], [Html.text(c.text)])])
		List(l) => Html.el(if l.ordered "ol" else "ul", [], List.map(l.items, |item| Html.el("li", [], List.map(item, block))))
		_ => Html.text("")
	}

page = |text| Html.el("article", [], List.map(Md.parse(text, Md.default), block))
```

Size rule: the package has no size limit. The time is linear in the size of the text, and `max_depth` limits the depth. The caller caps its input (a server that reads a user text refuses a text over its own limit before it calls `Md.parse`).

`Block`, `Inline`, `Src`, `Pos`, `Slug` and `Hole` are also exposed. They are for the build plugin (`plugins/markdown`), which keeps byte offsets for its source map, and they are not stable. Use `Md` only.

A template shows a `Md.parse` tree with the same form: write the recursive render function of this section and use `{@render e}` (see [A view built from data](#a-view-built-from-data-render-e)). The markdown plugin is different: it makes build-time templates from `.md` files.

## Plugins

A plugin lets an app use a source format that boink does not read itself (markdown, a data file), or make a module that has no file (a route table). The plugin gives boink template text, and boink compiles it as a `.boink` file, or it gives the text of a Roc module. A plugin can also make asset files and Roc modules from the bytes of files, such as the models and images of a game ([below](#files-and-modules-from-bytes)). Errors in that text, and roc's errors in its holes, are told at the plugin's source file and line.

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

Each field of `Build` is optional:

| Field | What it is | Default |
|---|---|---|
| `plugins` | The plugins of the app | none |
| `npm` | The npm packages of the app and the program that installs them ([Files of npm packages](#files-of-npm-packages)) | none |
| `web` | What a web build writes ([below](#what-a-web-build-writes)) | `Web.site("dist")` |
| `server` | The server program of the app ([below](#the-server-and-the-apps-of-a-project)) | none |
| `apps` | The app files of a project ([below](#the-server-and-the-apps-of-a-project)) | none |
| `macos` | The data of the `.app` of a macOS app (`plugin.MacBundle`, [Bundle data](/docs/macos/bundle)) | `MacBundle.none` |

An app with no checkout of roc-boink names these packages by their release URLs. Copy `header-build.roc` of the release after 0.0.9 to `Build.roc`, remove the plugins that the app does not use, and write `build` below it:

| Alias | Bundle | Plugin |
|---|---|---|
| `pf`, `plugin` | `roc-boink-plugin`, `roc-boink-plugin-api` | The plugin platform and the package `BoinkPlugin` |
| `markdown` | `plugin-markdown` | `Markdown.plugin`: [`.md` files as pages](#the-markdown-plugin) |
| `rocl` | `plugin-rocl` | `Rocl.plugin`: `.rocl` files, the levels of a game |
| `packs` | `plugin-assets` | `Assets.plugin`: the models, pictures and sounds of a game, from [rocconstein](https://github.com/Karakatiza666/rocconstein/tree/main/plugins/assets) |
| `lint` | `plugin-lint` | `Lint.plugin`: warnings about code that copies the lists of a game, from [rocconstein](https://github.com/Karakatiza666/rocconstein/tree/main/plugins/lint) |
| `scenes` | `plugin-scenery` | `Scenes.plugin`: the light, the air and the quality of the picture of a game, from [rocconstein](https://github.com/Karakatiza666/rocconstein/tree/main/plugins/scenery) |

A plugin works with the `roc-boink-plugin-api` that its header names. So the plugins, the plugin platform and `boink` are of one release. A plugin of another author names the same `roc-boink-plugin-api` URL.

An app with a `Build.roc` builds on these systems. boink picks the target of the system that it runs on, and roc links the plugin runner from a host with no C library. No SDK and no C compiler is necessary.

| System | Roc target | The plugin runner |
|---|---|---|
| Linux x64 | x64musl | A static executable |
| Linux arm64 | arm64musl | A static executable |
| macOS x64 | x64mac | Links `libSystem` only |
| macOS arm64 | arm64mac | Links `libSystem` only. It has roc's ad-hoc signature |
| Windows x64 | x64win | `runner.exe`. It imports `kernel32.dll` only |

On Windows, a plugin that is an `Exe` must be a program. Windows cannot start a shell script as a program.

| Kind | What it is | What it can do |
|---|---|---|
| Roc plugin (`BoinkPlugin.use`) | A Roc package that exports a `Plugin(opts, st)` record: `configure`, and the optional hooks `transform`, `load`, `update`, `needs`, `emit` and `join` | Only compute. Its hooks are pure, so it cannot read files, use the network or start processes. boink gives it the bytes it needs, and runs for it the programs that `Build.roc` pins |
| Exe plugin (`Exe`) | Any program of the project that reads and writes one JSON object per line | What the user can do. boink runs it only when its file has the pinned `sha256`, in `.boink/<app>/`, with only `PATH` and `BOINK_*` in its environment. An Exe plugin has the trust of a build dependency |

A path that a plugin names must be inside the app directory, also after boink follows each link. boink does not read a file through a path that breaks this rule. The rule holds for Roc plugins and Exe plugins.

| Path that a plugin names | When it breaks the rule |
|---|---|
| A dependency (`deps`) of `transform` or `load` | PLUGIN PATH: it names the plugin, the file and the path |
| An `import "file"` in the text that the plugin gives | PLUGIN PATH |
| A file that the plugin claims, or a file of its `sources` | An error that names the file |
| The path of an asset that `emit` or `join` gives. The root is the asset directory | PLUGIN PATH |
| An `import "file"` in a module of a plugin package. The root is the package directory, not the app directory | PLUGIN PATH, before boink builds the plugin runner |
| A package that a URL package names: a URL, or a path inside the URL package | PLUGIN PATH, before boink builds the plugin runner |

A package of the plugin runner, local or from a URL, imports files of its own directory only, as `roc bundle` requires. `Build.roc` and the app's own modules have no such limit. So an app gives one of its files to a plugin with an `import` in `Build.roc` and an option of the plugin. A link to a directory in a package, with a name that starts with a capital letter, is refused: a module path can go through it.

An absolute path, a `\`, a drive letter, a `..` that leaves the app directory, a link that leaves it and a link with no target are all refused.

A plugin cannot name a hidden file or directory: a name that starts with a dot, as `.env` or `.git/config`. A link to a hidden file is refused too. A plugin claims no hidden file. The one exception is `.boink/node_modules/` directly in the app directory; a hidden name below it is refused again. pnpm makes each package a link into `node_modules/.pnpm/`. A path through that link can name the files of the package. A plugin name is one directory name: no `/`, no `\` and no `:`.

| Command | Effect |
|---|---|
| `boink build` (also `check`, `test`, `run`, `dev`) | Builds the plugin runner from `Build.roc` when it changed, then runs the plugins before the templates. Outputs are cached under `.boink/<app>/plugins/` |
| `boink plugin pin` | Writes the `sha256` of each Exe plugin and each tool into `Build.roc` |
| `boink build --no-plugins` | Runs no plugin; a file that a plugin claims is an error, and so is a directory that a plugin makes modules and assets from |
| `boink build --verify-plugins` | Runs each plugin two times and fails when the outputs differ |
| `boink explain --app=src/app.roc src/Post.md` (also `emit`) | The explain report (or the module) of a file that a plugin claims, each row at its line in `Post.md` |

In `boink dev`, a prose edit in a file that a plugin claims is a markup swap with no build, as for a `.boink` file. So is a markup change of a virtual module, when a file that its `load` named in `deps` changes. A change of `Build.roc` or of a plugin's code makes a new runner. In the editor, `boink lsp` gives the diagnostics of a file that a plugin claims as you type: the plugin's errors and boink's errors, at the line and column of that file, from the buffer and not from the saved file. On save, it also gives roc's errors in the file's holes. Hover and go to definition work in a hole of that file, at its lines: hover gives the type of a name, and definition goes to its place in the script. When the plugin runner is not built yet, the file shows one note while the runner builds in the background; typing does not wait for it. Example: `examples/plugin` (the Roc plugin `Upper` for `.up` files). How to write a plugin: [docs/RECIPES.md](RECIPES.md) "Plugins". Rules: [docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md) 5.9a.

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
| `.export({})`, `.export({ origin: "https://me.github.io" })` | An HTML file with the text for each URL: [Static export](#static-export) |

An output path outside the app directory, the app directory itself, or inside `.boink`, `www` or `routes` is `WEB PATH`. An app with no `Build.roc` gets `Web.site("dist")` at base `/`. boink asks the runner of `Build.roc` for the value (the request `web`, after `configure`); the other platforms (Blitz, DVUI, macOS) build bundles and ignore `web`.

### The server and the apps of a project

`Build.roc` can name a server program of the app (`server`, the module `plugin.Server`) and the app files of a project of many apps (`apps`). `boink dev` builds and runs the server ([Run a full-stack app in dev mode](#run-a-full-stack-app-in-dev-mode)), and `boink build` and `boink check` build and check it ([The site of a web build](#the-site-of-a-web-build)). `boink build` of a project writes its apps as one site ([Many apps in one project](#many-apps-in-one-project)).

```roc
build : Build
build = Build.{
	server: Server.roc("server.roc").answers(Paths(["/api"])).env([("GREETS_DB", ":memory:")]),
	apps: ["shop/app.roc", "admin/app.roc"],
}
```

| Call | Meaning |
|---|---|
| `Server.roc(file)` | The server: a Roc app file inside the app directory, on any platform (`SERVER FILE`) |
| `.answers(All)` | The server answers every path but those of boink. The default |
| `.answers(Paths(["/api"]))` | The server answers only these prefixes. A prefix starts with `/`, does not end with `/`, and does not start with `/__boink` or `<base>/_boink` (`SERVER PATH`) |
| `.env([(name, value)])` | More environment variables of the server |
| `.output(path)` | Where the server program is written, `"build/server"` by default. It is inside the app directory, not in `www`, `routes` or `.boink`, and does not cross the output of `Web` (`SERVER PATH`) |

Each entry of `apps` is a Roc app file inside the directory of `Build.roc`, not in `.boink` (`PROJECT APP`). The other rules of a project: [Many apps in one project](#many-apps-in-one-project).

### The site of a web build

`boink build` of a web app (without `--output`) builds the wasm (`--target=wasm32`, `--wasm-stack-size=1048576` and `--opt=size` unless you give them) and writes a site into the directory of `Web.site`, with one summary line (`site: dist/ (index.html, 3 static pages, 404.html)`). Any static host serves it.

When `Build.roc` names a `server` ([The server and the apps of a project](#the-server-and-the-apps-of-a-project)):

| Command | What it does with the server |
|---|---|
| `boink build` that writes a site | After the site, builds the server with `boink build` into the file of `.output` and adds the line `server: build/server (server.roc)` |
| `boink check` | After the check of the app, checks the server file too |

The server build has `--opt=speed`. Each `--server-opt=<roc option>` goes to the server build only, for example `--server-opt=--target=x64musl`, or `--server-opt=--opt=size` to replace `--opt=speed`. Of the other options, the server takes `--roc=`, `--no-cache` and `-j`. With `--output`, `boink build` writes only the program of the app, not the server.

The table is a build without export; what `.export` changes: [Static export](#static-export).

| File | What it is |
|---|---|
| `index.html`, `404.html` | The shell: your `www/index.html` (boink adds its tags before `</head>`; it needs one `id="app"` element and no script of its own: WEB SHELL otherwise; what the element holds, such as `Loading`, shows until the app starts), or boink's own with `<title>` the app name and a link for each top-level `www/*.css`. `404.html` has the same bytes, for a URL that no file has |
| `about.html` and `about/index.html` | The same shell, once for each static route of `routes/` (`about/`, `(auth)/login/`, `[[lang]]/docs/` without its value, `posts/[...rest]/` without a rest), so a host that serves `/about` from `about.html` and one that serves it from `about/index.html` both find it. A route with a parameter has no file: its URLs are answered by the host's fallback (`404.html`), and the router shows the page. With `.urls(Hash)` there is only `index.html` |
| `_boink/boot.js` | The boot boink writes, the one stable name: it mounts the app and names the hashed files (the flags are the URL less the base, and the history index; an `id="boink-flags"` element of a server-rendered page wins and hydrates) |
| `_boink/Card.<hash>.css` | The [stylesheet of a component](#the-stylesheet-of-a-component) that the app uses |
| `_boink/runtime.<hash>.js`, `app.<hash>.wasm`, `router.<hash>.js` | The runtime, the wasm and the add-ons. The name has the first 8 hex digits of the SHA-256 of the content, so a deploy never mixes an old runtime with a new wasm: serve `_boink/*` as immutable and the rest with revalidation |
| everything in `www/` | Copied as it is, subdirectories included; dot files are not copied. A file that has a shell's path (`www/about.html`, `www/404.html`) is WEB CLASH, and `www/_boink/` is WEB PATH |

A site with no icon of its own gets the Boink logo as its favicon: boink writes `favicon.svg` and `favicon.ico` at the root and adds two `<link rel="icon">` tags to the shell (a new project from `boink new` has no `www/`, so it gets the logo). An app that has its own keeps it, and boink adds no file and no tag: a `<link rel="icon">` (or `shortcut icon`) in your `www/index.html`, or a `www/favicon.ico` or `www/favicon.svg`. A `Web.single` file gets no default icon. The files are same-origin, so the shell's CSP allows them.

The shells carry `<meta http-equiv="Content-Security-Policy" content="script-src 'self' 'wasm-unsafe-eval'; ...">` (not when your `www/index.html` has its own; an app with `core.Worker` jobs also gets `worker-src blob:`), and preload the runtime and the wasm. The page of a game (an app with a frame loop and no `routes/`) also preloads the add-ons that its load asks for and the index of its asset packs. An app with no `routes/` at base `/` has relative URLs (`_boink/boot.js`), so the site works under any path; a routed app, or a base, has absolute URLs with the base, because one shell answers `/docs/posts/7` and `/docs/about`. The storage prefix is `<base>:`, the same for every build. The paths of the last build are in `.boink/<app>/site-manifest`: the next build removes exactly those, and no file of yours in the directory. When the output path changes, the old output stays, and the build names it in a note. `boink site --wasm=app.wasm app.roc` writes the site of a wasm that was built already (`boink build --output=x.wasm` writes the wasm only, as before).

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

### npm packages from Build.roc

Boink installs the npm packages that `Build.roc` names. The app then needs no `package.json`. This needs boink 0.0.10 or later: an older boink installs nothing and does not say it.

```roc
build : Build
build = Build.{
	npm: Pnpm([
		{ name: "uplot", version: "1.6.32" },
		{ name: "@fontsource/inter", version: "5.2.8" },
	]),
}
```

The tag is the program that installs: `Npm`, `Pnpm`, `Yarn` or `Bun`. It must be on PATH, and npm, pnpm and Yarn need Node.js. The oldest versions are npm 11.10.0, pnpm 10.16.0, Yarn 4.10.0 and bun 1.3.0.

The packages are in `.boink/node_modules/`. A component file imports them by their names (`import uPlot from 'uplot'`). A template and `www/` name a [file](#files-of-npm-packages) of one by its path (`.boink/node_modules/@acme/icons/sun.svg`). When a component file imports something, boink also installs esbuild. To use another version of it, name `esbuild` in `npm`.

The lock file of the program (`package-lock.json`, `pnpm-lock.yaml`, `yarn.lock` or `bun.lock`) is beside `Build.roc`. Commit it: it has the version and the hash of each package, also of those that your packages need.

| When you run `boink check`, `build`, `test`, `run` or `dev` | Boink |
|---|---|
| Nothing has changed since the last install | Starts no program and uses no network |
| The lock file fits `Build.roc`, as in a fresh clone | Installs exactly the lock file. An archive with another hash is an error |
| There is no lock file, or `Build.roc` has changed | Installs, writes the lock file, and prints the new packages with their licences. It takes no version that is younger than 2 days |
| The same, with `--locked` | Stops with NPM LOCK. Use `--locked` in CI |

- A version is exact: `"1.6.32"`, not `"^1.6.0"`.
- No script of a package runs. A package that must build something at its install does not work.
- The registry and its login come from the settings in your home directory (`~/.npmrc`, `~/.yarnrc.yml`, `~/.bunfig.toml`) or from variables such as `NPM_TOKEN`. Settings beside the app or in a directory above it do not count. Boink drops the other settings from variables, such as `npm_config_ignore_scripts` and `NODE_OPTIONS`.
- `boink dev` installs when you save `Build.roc`, and when a lock file changes, as after `git pull`.
- An app with its own `package.json` beside `Build.roc` cannot have the field. Install there with your package manager, and name the files as `node_modules/...`.
- `--no-plugins` does not read `Build.roc`, so it installs nothing.
- When you remove the field, boink deletes the `.boink/node_modules/` that it made. The lock file stays.

| Message | Cause |
|---|---|
| NPM ENTRY | A name that is not one of npm, a version that is not exact, or a package that is in `npm` two times |
| NPM LOCK | `--locked`, and the lock file is not there or does not fit |
| NPM TOOL | The program is not on PATH, or it is too old |
| NPM INSTALL | The program could not install. The message has its main lines |
| NPM OWN | There is a `package.json` beside `Build.roc` |
| NPM LEFT | A warning: the lock file of another program is still there |
| NPM MISSING | A warning in the editor: a package is not in `.boink/node_modules/` yet. `boink check` installs it |

### Files of npm packages

A site can use a picture, a font or a stylesheet of an npm package. Install the package beside `app.roc`, or name it in [`Build.roc`](#npm-packages-from-buildroc), and write the path of the file. Boink copies the file into `_boink/` with a hash in its name and writes its URL in place of the path. No esbuild is needed.

```sh
npm install @acme/icons
```

```html
<img src="node_modules/@acme/icons/sun.svg" alt="">
<img src={if dark "node_modules/@acme/icons/moon.svg" else "node_modules/@acme/icons/sun.svg"} alt="">
```

A relative path with a part `node_modules` names a file on disk, from the directory of the file that has the path. In `routes/about/Page.boink` it starts with `../../node_modules/`. The path must lead to `node_modules/` or `.boink/node_modules/` beside `app.roc`.

| Where | What boink reads |
|---|---|
| A template, and Markdown | `src`, `href`, `poster` and `srcset`, also as props of a component. In `{...}`, each string that is a whole path |
| `www/index.html` | The same attributes. The path starts with `../node_modules/` |
| A `.css` file in `www/` | `url(...)` and `@import` |

- A path in another place stays as it is: in a `<style>` or a `style` attribute, and in a string of the `<script>` or of a `.roc` file.
- A stylesheet of a package brings the files with it that its `url(...)` and `@import` name. They must be in the same package.
- A script is copied as one file. A script that imports others goes into a [component file](#packages-in-a-component-file).
- `Web.single` puts the file into the page as a `data:` URL. Chromium does not load such a URL in `<use href>`.
- `boink dev` shows a changed file at once. It serves only the files that the app names.
- The site has `npm-licenses.txt` with the licences of the packages, as for a [component file](#packages-in-a-component-file).
- A native platform has no URLs of files. There, `import` the file in the `<script>`.

| Message | Cause |
|---|---|
| NPM FILE | The package or the file is not there. It is a warning for a file that a stylesheet of the package names |
| NPM PATH | The path is put together at run time, it is a directory, or it leaves the package, also through a link |
| NPM REMOTE (warning) | A stylesheet of a package loads a file from another host. The browser of each reader asks that host |
| NPM LICENSE (warning) | A package has no licence file |

### Static export

Without export, `boink build` writes the same empty page for each URL, and the text shows only when the app has started. A search engine, a link preview and a reader without JavaScript see nothing. With static export `boink build` writes a complete HTML file for each URL. The app then starts in the browser on top of that HTML. Use it for a site whose pages have text to be read, such as documentation or a blog.

Turn it on in `Build.roc`:

```roc
build : Build
build = Build.{ web: Web.site("dist").base("/docs").export({ origin: "https://me.github.io" }) }
```

`origin` is optional: it is where the site is, with no path and no `/` at its end. The app's code does not change, and you mark nothing as static. The example is `examples/export`. A deploy to GitHub Pages: [RECIPES](RECIPES.md#a-site-on-github-pages).

| Limit | Detail |
|---|---|
| The system | `boink build` exports on Linux x64 and arm64, macOS x64 and arm64, and Windows x64. On another system it stops with EXPORT HOST |
| The shape | `Web.site` with path URLs. Not `Web.single` and not `.urls(Hash)` (EXPORT SITE) |
| Hosts | The files are tested with a local server and Chromium. No export was run on a real GitHub Pages host yet |

#### Which pages get a file

Each route with no parameter gets a file. A page with a parameter gets a file for each value of `pages`, in its `<script>`:

```roc
pages : List({ slug : Str })
pages = Nav.docs.map(|d| { slug: d.slug })
```

The record has the parameters of the page. `pages` is a [name that boink knows](#the-names-that-boink-knows) in a page, also without export: do not use it there for a value of your own. In a page with no parameter nothing reads it, and boink warns ROUTE PAGES. An app with no `routes/` has one page, `index.html`.

A file is `docs/intro.html` and also `docs/intro/index.html`, so both kinds of hosts find it.

The names of these files must work on Linux, macOS and Windows. The export checks this on each system and stops with EXPORT PAGE before it writes a file of the site:

| Refused | Examples |
|---|---|
| Two URLs whose files or directories differ only in upper and lower case | `/about` and `/About`, `/docs/a` and `/Docs/b` |
| One name as a file and as a directory | `/a` and `/a.html` |
| A part with `<` `>` `:` `"` `\|` `?` `*` `\` or a control character | `/a:b`, `/what%3F` |
| A part that ends with a space or a dot | `/a.`, `/a%20` |
| A part that is the name of a Windows device (`CON`, `PRN`, `AUX`, `NUL`, `COM1` to `COM9`, `LPT1` to `LPT9`), with or without an extension, in any case | `/con`, `/nul.txt` |

| URL or page | What is written |
|---|---|
| A value of `pages`, a static route | The page, rendered |
| A value that is not in `pages` | No file. The host answers with `404.html`, and the app shows the not-found page for that URL, also when the router has a route for it. A link to such a URL ends in a page load of `404.html` |
| A page with a parameter and no `pages` | No file. The summary says `not rendered: docs/[slug] (no `pages`; 404.html answers it)`. The hosts that can rewrite answer its URLs with `_boink_shell/index.html`, the empty page of the app, with status 200. `404.html` is then the empty page too, and the not-found page and the root layout stay live |
| A page whose `guard` gives `Redirect` at export | The empty page, so nothing of the guarded page is in the file. The router redirects in the browser. The summary has a note |
| `404.html` | The rendered not-found page, when each page with a parameter has `pages` |

At export a page is rendered as a server renders it: the first model, then one render. `init!` runs but its effects do nothing. An `{#await}` and a load show the pending part; the task starts in the browser. `<boink:effect>`, `<boink:every>` and ports do not run. Stored values, the time and the window size are not known, so the file has the first state; the app repairs what differs when it starts, and the reader may see it change. A crash stops the build (EXPORT CRASH).

#### Head tags, canonical links, sitemap

`<boink:head>` ([Search, title, deep links](#search-title-deep-links)) is written into the file of each page, with the page's `<boink:title>`. A tag of a page takes the place of the tag of `www/index.html` with the same `name` or `property`. It is not in the wasm; after a link the router copies the tags and the title from the file of the new page.

With `origin` each rendered page has `<link rel="canonical">`, and the site has `sitemap.xml` with one line for each rendered page (not the not-found page). The addresses have the origin, the base and the URL, with no `/` at the end; only the home page under a base ends with `/` (`https://me.github.io/docs/`), because hosts answer it there. A canonical link of your own in `<boink:head>` wins. A `www/sitemap.xml` of your own wins too: boink writes none and says so.

#### What is left out of the wasm

The HTML file has the text, so the wasm does not need the text that can never change. An element is left empty in the wasm when its content is the same in the file and in every browser at that URL, whatever the user does:

| The content stays in the wasm when | Example |
|---|---|
| It reads state, a load, or a name that boink does not know | `{count}` |
| It has a handler, `bind:`, a transition, `animate:`, an effect, `{#await}`, a lazy list or a `{@render}` of a value | `<button onclick={..}>` |
| A block on state is around it | An article in `{#if open}` |
| The URL has no HTML file of its own, or the page or a layout of it has a `guard` | A page with no `pages` |
| It is on the not-found page, or in a layout above it, and it reads `params` or `route` | `route == Index` in a menu is fine |
| The element is a form control, a `<button>` or a `<script>` (the element around it may go) | |
| It is a `<select>`, a `<textarea>` or a custom element, or is in one, or is in an element with a transition or `bind:` | |
| It is shorter than 64 bytes of text and tags and has no hole or block | A short heading |
| `app.roc` does not show `Routes.view` as its whole view (a routed app) | |

The largest elements that can go, go. A component is compiled once, so its own content goes only when it can go at every place that uses it. When boink is not sure, the content stays: that costs bytes, and a wrong guess would show old text.

So a live component may stand anywhere, also in the middle of a Markdown article: only its own paragraph stays, not the article. Markdown pages with components: [RECIPES](RECIPES.md#markdown-pages).

The build summary says how much of the text is in the wasm, and names each file with more than 4 kB of it, with the first reason and its place:

```
site: dist/ (168 pages rendered, 404.html, sitemap.xml)
wasm: 114 kB gzip; 8 kB of 602 kB of text is in it
    6 kB  routes/Page.boink  the <article> at 16:2: it is in `{#if open}`: `open` is state (15:2)
```

`boink explain --app=app.roc routes/Page.boink` (in the directory of `app.roc`) has a row for each element: `html` with its size, or `live` with the reason. There is no option that fails a build for this.

#### Links

A link to another page gets the file of that page first. The page on screen stays, with `aria-busy` on the element `id="app"`, which CSS can show. Then in one step the URL changes, the app gets the new route, the static text comes from the file, and the title and head tags change. The app is the same one, so:

| What | After a link |
|---|---|
| The state of the root layout and of a layout that stays | Kept |
| The state of the page | Starts again, as in every routed app |
| The scroll of the window | Top, or the `#fragment`. Back gives the old place |
| A scrolled box in or around static text, such as a sidebar | Keeps its place when its text is the same |

The router keeps the last 20 pages, so Back and Forward need no network. When the file cannot be used (no answer, not status 200, the site was deployed again in between), the browser loads the page. A change of the query or the fragment only gets no file.

A `<script>` element in static text does not run when the reader comes by a link (STATIC SCRIPT). Use a custom element, or put the script in `www/index.html`. A script may change static text freely.

#### `boink dev`

`boink dev` serves the pages as a host does: each URL gets its file, and a URL with no page gets `404.html` with status 404.

| Change | What happens |
|---|---|
| Static text with no hole, in a template or a Markdown file | No build. The open page takes the new text and keeps all of its state |
| A value that only static text uses, such as a title from a list in a `.roc` module | The export program is built again. The open page takes the new text and keeps its state |
| Anything that is in the wasm: code, live markup, short text | A build, and the page loads again. There is no markup swap without a build here |
| A page that crashes at export | The build fails. The last good pages stay |

On a system with no export, `boink dev` says so once and shows the app as without `.export`.

#### `boink build` may leave roc out

The text is in no program. When the code of the app is the same as at the last build, `boink build` writes the site again without roc and says `The code is that of the last build: roc did not run.` `boink build --no-cache app.roc` runs roc.

A file that prints a view itself (`Html.render`, `view.render`) needs all of the text in the program that renders the pages. boink then says `note: ... prints views itself (`.render`)`, and the build takes longer.

#### Messages

| Message | Cause | Cure |
|---|---|---|
| EXPORT HOST | `.export` on a system with no export program (not Linux x64 or arm64, macOS x64 or arm64, Windows x64) | Build on one of these, for example in CI, or remove `.export` |
| EXPORT SITE | `.export` with `Web.single` or `.urls(Hash)` | Use `Web.site` with path URLs |
| WEB ORIGIN | `origin` is not a scheme and a host, for example it has a path or ends with `/` | Write `https://host`. The path is `.base(...)` |
| EXPORT PAGE | A value of `pages` gives the URL of another page, two values give one URL or file, a value cannot be a name of a file (empty, `.`, `..`, with `/`, longer than 200 bytes), or a file name is refused by the table in "Which pages get a file" | Change the values of `pages`, or rename a route |
| ROUTE PAGES (warning) | `pages` in a page whose URL has no parameter. Also without export | Remove it, or rename it if it is a value of your own |
| EXPORT CRASH | The list of pages or the render of a page crashes, or gives no answer in 60 seconds. The message has the URL. No file of the site changes | Fix the code of that page |
| EXPORT TEXT | boink did not find the text of a static part. This is a fault of boink | Report it |
| STATIC SCRIPT (warning) | A `<script>` element in static text | Use a custom element, or put it in `www/index.html` |
| HEAD ELEMENT | `<boink:head>` has something other than `<meta>` and `<link>` with text and holes. Also without export | Put a script in `www/index.html` |

### Files and modules from bytes

A Roc plugin or an Exe plugin with the hook `emit` gets files as bytes and gives assets and Roc modules. The plugin names the directories and the extensions in `sources`, and boink calls `emit` for one batch of these files at a time:

A source directory is a directory of the app, or `.`, the app directory itself, for a plugin that reads the `.roc` files of an app. In `.`, boink follows no link and reads no name that starts with a dot. `boink dev` takes these files as the code that they are: a change of a module runs the plugin with its build, one time. A change of a template that needs no build does not run it. A plugin that has values for a running app (`values`) names the directory of their files too, as `scenery` beside `.`: a change there runs the plugin alone.

| Step | What happens |
|---|---|
| Batches | `split` of the plugin says what a batch is: all files, each directory of a source directory, or each file |
| A change of a file | Only its batch runs again. A build with no change reads no source file and calls no hook |
| `needs` (optional) | The plugin names runs of tools, such as an encoder. boink runs them in parallel and keeps each result |
| `emit` | The plugin gets the batch and the results, and gives assets, Roc modules and warnings |
| `join` (optional) | The plugin gets a text from each batch and gives more modules, such as an index |

boink writes the assets to `.boink/<app>/assets/`. The web build of an app that reads assets (core `Asset`) puts them into `assets/` of its output directory, with the files of the app's own `assets/`.

| Name | Rule |
|---|---|
| A Roc module of a plugin | It cannot have the name of a `.roc` file, a template or another plugin's module. The error names both |
| An asset | Two outputs with one path are the error PLUGIN CLASH, and so is a file of the app's `assets/` with that path. Large and small letters are the same here |

A tool is a program with a path and a `sha256` in the options of the plugin. boink runs it only when its file has that hash and `Build.roc` has the hash in its text; else the error is PLUGIN PIN. So a plugin cannot choose by itself what runs on your system. A tool has the trust of a build dependency, as an Exe plugin has.

| Limit | Value |
|---|---|
| Time of `emit`, `needs` and `join`, and of one run of a tool | 120 s. `BOINK_PLUGIN_TIMEOUT_MS` sets another limit for the hooks |
| Output of one call | 512 MiB |
| Memory of all Roc plugins of an app together | 1 GiB. Split a large source into batches |

In `boink dev`, a change in a source directory runs only the plugins, and a build follows when a module of theirs changed:

| Host | A changed asset | A source that the plugin refuses |
|---|---|---|
| Web, DVUI, Android, iOS simulator | The running app gets the new files (`Asset.changed!`). A native app with no task that waits for them starts again | The app shows the report and goes on with the old files. The next good save needs no build |
| Blitz, macOS | A build, and the app starts again | The build fails, and the app goes on |

On a phone and in the simulator, `boink dev` sends the files of `assets/` before the first start, and after that only the files that changed, also in the next session. The report on the screen names a file of the asset packs that is not there, and the terminal names each other missing file. An APK gets the files with `ASSETS` of `apk.sh`, and an iOS app with `--assets` of `ios.sh link`.

How to write such a plugin: [docs/RECIPES.md](RECIPES.md#a-plugin-for-assets).

### The markdown plugin

The markdown plugin (`plugins/markdown`, a Roc plugin) makes each `.md` file beside `app.roc` a template, and those of a folder with the option `folder` (below), except `README.md`. Add it to `Build.roc` (or [by its URL](#plugins)):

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
| HTML and scripts | Inline and block HTML go into the template. `<script lang="roc">` and `<script public lang="roc">` go into the template as they are |
| A page with no instance script | A component with `Binds : {}`. A parent uses it as `<Intro />` |
| Front matter | A YAML subset between two `---` lines at the start of the file. It becomes the record `meta` of the module (`Intro.meta.title`); the table is in `plugins/markdown/Front.roc` |
| Heading ids | The slug of the heading's text (lower case, `-` for a space, no other punctuation); a slug used before gets `-1`, `-2`. `# Title {#name}` sets the id. A heading with a hole and no `{#name}` has no id |
| Headings as a value | `headings : List({ level : U64, id : Str, text : Str })` of the module (`Intro.headings`): each heading with an id, in order. A page whose own script defines `headings` must rename it |
| Code blocks | `<pre><code class="language-roc">`, with no highlight unless the option `highlight` gives one. A `mermaid` block is a [diagram](#mermaid-diagrams) |
| Errors | The plugin's errors (FRONT MATTER, UNCLOSED HOLE, LINK, HIGHLIGHT, MERMAID), boink's errors and roc's errors in a hole or in a front matter field are told at the line and column of the `.md` file |

The front matter subset:

| Form | Type of the field |
|---|---|
| `title: Guide`, `title: "Guide"`, `title: 'Guide'` | `Str` |
| `draft: true`, `draft: false` | `Bool` |
| `order: 12`, `order: -3` | `I64` |
| `weight: 1.5` | `Dec` |
| `tags: [a, "b c"]`, or `tags:` and then one `- a` line for each item | `List(Str)` |

A key is a lower-case Roc name. Blank lines and `#` comments are allowed. Any other form (a nested map, `null`, a block scalar, an anchor) is the error FRONT MATTER at its line. Example: `examples/docs_md`. Recipe: [docs/RECIPES.md](RECIPES.md) "Markdown pages".

#### Pages in folders

Without an option, the `.md` files beside `app.roc` are pages. `folder` names a directory of the app whose `.md` files are pages too, with its subdirectories:

```roc
build = Build.{ plugins: [BoinkPlugin.use(Markdown.plugin, { holes: Bool.True, folder: "content" })] }
```

The module name is the path in the folder, each word with a capital:

| File | Module |
|---|---|
| `content/boink/getting-started.md` | `BoinkGettingStarted` |
| `content/web/getting-started.md` | `WebGettingStarted` |
| `content/how_to/v1.2 notes.md` | `HowToV12Notes`: `/`, `-`, `_`, `.`, a space and other ASCII punctuation end a word. Digits stay |
| `content/FAQ.md`, `content/webSpecs.md` | `FAQ`, `WebSpecs`: only the first letter of a word changes |
| `content/web/2-setup.md` | `Web2Setup` |
| `content/2-setup.md`, `content/über.md` | An error: a module name starts with a letter and has ASCII letters and digits only |
| `Intro.md` beside `app.roc` | `Intro`, with the option and without it |

| Rule | Detail |
|---|---|
| One module, one file | Two files that give one module name are an error that names both. So is a file of the folder with the name of a component, of a Roc module or of a page beside `app.roc` |
| The folder | A path from the app directory, such as `content` or `docs/content`. Not `..`, not an absolute path, not a name that starts with a dot, and not in `www` or `routes`. It must exist |
| Links | A link to a file of the app is a page. A link that leaves the app directory, or to a directory, is an error |
| Left out | Files and directories whose name starts with a dot |
| Errors | At the path from the app directory: `content/web/getting-started.md:3:8` |

`boink dev` sees a new, moved or removed file and a new directory, and builds.

#### Your own elements, links and highlight

The plugin has three more options. All are optional, and with none of them the HTML is plain tags.

```roc
import "H2.boink" as h2 : Str
import "Tabs.boink" as tabs : Str

build = Build.{
	plugins: [
		BoinkPlugin.use(Markdown.plugin, {
			holes: Bool.True,
			elements: { h2: Static("H2", h2), code_block: Use("Tabs", tabs) },
			link: |to| if (to.starts_with("/")) Ok("/docs${to}") else Ok(to),
			highlight: Tokens.highlight,
		}),
	],
}
```

`elements` names a component of the app for an element of the page. `Static(name, text)` copies the component's markup into each page when the app builds: it costs what plain markup costs. `Use(name, text)` writes a use of the component: each use adds about 1.3 KB of wasm and 0.1 s or more of build time, so keep it for a few parts with behaviour.

| Element | Props that it gives | `{@render children()}` |
|---|---|---|
| `article` | none | the document |
| `h1` to `h6` | `level : U64`, `id : Str` (`""` for none), `text : Str` | the heading with its markup |
| `p`, `ul`, `li` | none | the content |
| `ol` | `start : U64` | the items |
| `blockquote` | `kind : Str`: `note`, `tip`, `important`, `warning`, `caution` for a quote whose first line is `[!NOTE]` and so on, else `""` | the blocks, without that line |
| `table`; `th`, `td` | `columns : U64`; `align : Str` (`left`, `center`, `right` or `""`) | the rows; the cell |
| `a` | `href : Str`, `title : Str` | the text of the link |
| `img`, `hr` | `src : Str`, `alt : Str`, `title : Str`; none | none |
| `code` (in a line) | `text : Str` | the text |
| `code_block` | `lang : Str`, `info : Str` (the rest of the line after the language), `text : Str` | the whole `<pre><code>` |

A component gets the props that its `Props` names, so name only what it uses. HTML that you write in the page (`<a href="...">`) stays as it is.

| A `Static` component may have | Rule |
|---|---|
| `Props` and `import` lines in its script | No other Roc and no `Binds` |
| `{prop}` | In text, as an attribute or in a quoted attribute; not in `on...`, `class:...` or another directive |
| `{#if prop == "x"}`, `!=`, `{:else if}`, `{:else}` | A string or a whole number on the right. The plugin decides them when the app builds. `href` and `src` are compared as the attribute gets them: after the option `link`, with `%20` for a space. A destination with a hole is not known yet: it is compared as its source (`{url}`), so it is never `""` |
| `{@render children()}` | Once on each way through the `{#if}`s. `img` and `hr` have none |
| Other components (`<Badge label={text} />`) | They stay uses, so behaviour can stand in a static element |

Anything else is PLUGIN CONFIG at the plugin's line in `Build.roc`, and the message names the component. An edit of a component that `Build.roc` imports builds the plugin runner again, which takes several seconds.

| Option | Rule |
|---|---|
| `link : Str -> Try(Str, Str)` | Gets the destination of each link and image. `Ok(to)` is written in its place; `Err(text)` is the error LINK at the link. It is not called for `<https://...>` or for a destination with a hole |
| `highlight : Code -> Try(List(Token), Str)` | Gets `{ lang, info, text }` of each code block and gives `{ kind, text }` tokens. A token is `<span class="tok-kind">`, or plain text when `kind` is `""`. The token texts joined must be `text`. If not, or for `Err(text)`, it is the error HIGHLIGHT at the block. A span costs about 130 bytes of wasm, so leave plain names without a kind. A `mermaid` diagram is not given to it |

Recipe: [docs/RECIPES.md](RECIPES.md) "Your own headings and links in a page".

#### Mermaid diagrams

The markdown plugin makes an inline SVG from a fenced code block with the language `mermaid`, and draws it when the app builds. The package [mermaid-diagram](https://github.com/Karakatiza666/mermaid-diagram) draws the diagrams. The plugin has no option for them.

| Item | Rule |
|---|---|
| Kinds | `flowchart` (`graph`), `sequenceDiagram`, `erDiagram`, `classDiagram`, `stateDiagram` and `stateDiagram-v2`, with the syntax that the [`mermaid` package of roc-graph-layout](https://github.com/lukewilliamboswell/roc-graph-layout) reads. Bar and line charts (`xychart`, `xychart-beta`), `pie`, `gantt` and `timeline`, with the syntax and the limits of [mermaid-diagram](https://github.com/Karakatiza666/mermaid-diagram#readme) |
| Not supported | Other kinds, such as `mindmap`. Front matter in a diagram, `%%{...}%%` directives, `click` and links, braces as holes. HTML in labels, except `<br>` in charts |
| Errors | MERMAID at the line in the `.md` file. When no one line is the cause (two faults), it is at the first line of the block, and the message says so. To show the source, give the block another language, such as `text` |
| Name | `accTitle:` is the name of the diagram (`role="img"`), else its kind. `accDescr:` is its description |
| Colors | A white background with the default Mermaid colors, also on a dark page, until the page sets [its own](#colors-of-a-diagram) |
| Size | A diagram is in `<figure class="mermaid">`. A wide one shrinks to the width of the page. To scroll it sideways instead: `figure.mermaid { overflow-x: auto; } figure.mermaid > svg { max-width: none !important; }` |
| Font | Labels are measured with Inter and are not embedded: give the page Inter as a web font, else `sans-serif` is used and a label can be a little wider or narrower |
| Build cost | Every app with the markdown plugin has this cost, also with no diagram. The first build downloads the diagram packages (4.5 MB) once. The plugin runner is about 15 MB and builds in about 25 seconds of CPU time. boink builds it with `--opt=dev`, because the optimized runner of the pinned compiler crashes on some diagrams, so a page of 2,000 lines takes about 0.2 seconds of CPU time to convert |

##### Colors of a diagram

A page sets the colors with CSS custom properties. Set them on the figure or on an element around it. A diagram changes when a property changes, so a switch between a light and a dark theme needs no build.

```css
figure.mermaid {
  --mermaid-background: var(--page);
  --mermaid-node: var(--page);
  --mermaid-border: var(--ink);
  --mermaid-text: var(--ink);
  --mermaid-line: var(--ink);
  --mermaid-label: var(--page);
  --mermaid-group: var(--panel);
  --mermaid-note: var(--panel);
}
```

| Property | What it colors |
|---|---|
| `--mermaid-background` | The background, hollow arrow heads, the numbers of the messages of `autonumber`, shadows, thin borders between the shapes of a chart |
| `--mermaid-node` | The inside of boxes: nodes, participants, entities, classes and states |
| `--mermaid-border` | The outlines of boxes, subgraphs and notes, and the lifelines of a sequence diagram |
| `--mermaid-text` | All text |
| `--mermaid-line` | Edges, messages and relations, with their arrow heads, the frames of `loop` and `alt`, the axes and grid lines of a chart, the line of a timeline |
| `--mermaid-label` | The box behind the text of an edge, and the tab of a `loop` or `alt` frame |
| `--mermaid-group` | The inside of a subgraph, the sections and events of charts, the days off of a `gantt` |
| `--mermaid-note` | The inside of a note |
| `--mermaid-series-1` to `--mermaid-series-8` | The series of an `xychart`, the slices of a pie, the tasks of a `gantt`, the sections and periods of a `timeline` |

- A property that is not set keeps the default color of each part. Some default colors differ from box to box.
- Set the text color together with the inside colors, so that text stays readable.
- A color that the diagram sets (`style`, `classDef`, `linkStyle`) stays as written, in both themes. If you set `fill` there, set `color` too.
- A renderer that does not know `var()`, such as the SVG renderer of Blitz, shows the default colors. So does a page whose Content Security Policy blocks `style` attributes.

The package [mermaid-diagram](https://github.com/Karakatiza666/mermaid-diagram) gives the same drawing as data (`Diagram.draw : Str -> Try(Svg, List(Str))`: the elements and attributes of the SVG), for a view that an app builds with `Html.el`. An element with a color of the theme also has a `style` attribute with its `var()`, and `Diagram.theme_names` lists the names. An app names the package by its URL:

```roc
mermaid_diagram: "https://github.com/Karakatiza666/mermaid-diagram/releases/download/0.1.1/6ECd6oDrN6nNiTLEPtS8dDX96FprFeYtpaHZ4MS6M9Qr.tar.zst",
```

It adds about 2.4 MB (900 KB gzip) to a web app, measured with the five diagrams without the charts. Known fault: with the pinned compiler, an app built with `--opt=speed` or `--opt=size` that calls `Diagram.draw` can crash on a flowchart that joins the same nodes more than once. The plugin does not have this fault. Do not use `Diagram.draw` on text from strangers: the crash ends the program, and in a flowchart or one of the four other diagrams of roc-graph-layout a very long word or deep `loop` blocks take much time or memory.
