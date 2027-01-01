# Dev mode level 3: the model kept over a build (D4 probe, 2026-11-22)

This is the probe of step D4 of `docs/TEMPLATES_DESIGN.md` 12.1: "The L3 TodoMVC keeps its todos over an edit of its view". 12.1 lists three ways to probe, in order: a copy by layout identity, app functions `save`/`load`, and replay. This doc gives the facts, the probes and a recommendation. Nothing here is built; the probes are throwaway, under `.tmp/d4/`.

Labels: [source] read in code or docs; [measured] run here; [inferred] reasoned, not run. Compiler: `tools/roc/roc`, nightly-2026-11-15-f25da45. Roux: https://github.com/Eldhus/roux at `e147f21`, read only.

## 1. Summary

- The recommendation is way 2, with the compiler's derived JSON codec doing the work. The app gives `keep = { save, load }`. `boink dev` writes those two lines into its build copy when the app has none, so most apps write no code.
- The new build runs `init!` as on a fresh start. Then `load(saved_text, fresh_model)` gives the model that the view mounts with. The model is kept when the new build can read the saved text. Otherwise the app starts fresh, and one line says why.
- Do not build the layout copy or replay. Use no fallback chain. Section 6 gives the reasons.

## 2. Facts

### 2.1 How each host holds the model

| Fact | Label |
|---|---|
| The platform sees `Model` as a rigid type variable (`[Model : model] for init! ...`). The host holds one `Box(Model)` and never knows its layout. | [source] `platforms/blitz/main.roc:9`, signals doc 6.7 ("the host does not know the layout of the model") |
| Web: `E.MODEL = roc_init(flags)` in `start`, one wasm instance per page. | [source] `platforms/web/host/host.zig:359-363` |
| Desktop: `E.MODEL = abi.roc_init(...)` in the Zig engine inside the Rust host, one process per build. | [source] `platforms/blitz/engine/engine.zig:403` |
| The desktop glue describes the model as `Box(rigid)`. | [source] `platforms/blitz/host/src/roc_platform_abi.rs:1568` |
| Level 1 on desktop: boink sends SIGTERM (or creates `<state>.quit`). The loop's turn writes `BOINK_DEV_STATE` (one record per line, `key value...`; unknown keys are ignored), and the app exits 0. A failed build writes `dev-error`, which is shown over the windows. | [source] `platforms/blitz/host/src/dev.rs:1-35`, `parse` at `:93` |
| The web dev server (D1) is not built yet. `boink` has no `dev` command yet. `tests/blitz/dev/run.sh` imitates its loop. | [source] `zig/boink/src/main.zig` usage, `tests/blitz/dev/run.sh:1-20` |
| `boink` already builds a copy of the app in `<app dir>/.boink/<app>/`, with the header paths rewritten. | [source] `zig/boink/src/main.zig:227` (`Stage`) |
| An app may expose a value that the platform does not require. The Blitz platform reads optional fields of `main` (`main.?ops`, `main.?keep`, `main.?dev`) and drops the code for fields not given. | [source] `examples/blitz/todomvc/app.roc:12-17` |

### 2.2 Roux

| Fact | Label |
|---|---|
| Roux never keeps Roc state over a Roc build. A markup edit is reread by the running process, which is why "the app keeps its state". An edit to a hole's Roc or to a contract rebuilds and restarts the app. "Roc hot reload" is on its not-done list. | [source] roux `docs/templates.md:196-200`, `README.md:68` |
| Its layout identity is a Wyhash of the glue spec, the roc version, the contract types as text and the template names. It does not hash the layout itself. | [source] roux `tools/rocstache/generate.zig:866-871` |
| It gets layouts from a throwaway platform that has one hosted function per contract, which takes the concrete type, and its own glue spec (`Layout.roc`). | [source] roux `tools/rocstache/layout.zig:1-10`, `Layout.roc` |
| The host refuses a program made for other layouts (`ContractsChanged`). The identity guards one process that reads records by offset. It does not guard a copy between processes. | [source] roux `host/templates.zig:440-442` |

### 2.3 Layout from glue

| Fact | Label |
|---|---|
| `roc glue` takes platform files only: "is not a platform file". | [measured] |
| Roux's trick works. A throwaway platform with `dump! : Model => {}` gives the full table, recursively: size, alignment, field offsets, tag discriminants and payload offsets, list elements, boxes, and both pointer widths. Recursive unions show as boxed payloads. `Dict` and `Set` show their inner record (`buckets`, `entries`). A closure field is opaque (`closure size=8`). | [measured] `.tmp/d4/layout/Dump.roc`, `out*/layouts.txt` |
| A hosted function cannot take a record with an unboxed closure field ("Host-visible functions ... must be boxed"). | [measured] |
| The table is the same on a rerun. One glue run takes 0.8 to 1.0 s and 300 MB. | [measured] |
| Tags are numbered in name order, so adding `Archived` to `[All, Active, Completed]` moves `Completed` from 2 to 3. | [measured] `lay3/out/layouts.txt` |
| To use the trick for an app, boink must write the `Model` type and every type it names into the throwaway platform. Those types are in `app.roc` (which cannot be imported), in app modules, and in packages. | [inferred] |

### 2.4 The derived codec

| Fact | Label |
|---|---|
| The compiler derives `encoder_for`/`parser_for` for records, tag unions, lists, `Dict`, `Set`, `Box`, tuples, integers and `Dec`. `Encoding.Json.to_str`/`to_str_try`/`parse` use them. A record is an object, and a tag is its name. | [source] roc-syntax `json` topic; [measured] in `.tmp/d4/codec` |
| No codec for `Try` (a missing method), for a function or a boxed function, or for a nominal or opaque type without `encoder_for : _`. `F64` needs `to_str_try` (NaN). | [measured] |
| A platform cannot call the codec on its rigid `Model`: "missing method encoder_for ... model". The `requires` header takes no `where` clause (a parse error, in two places). | [measured] |
| An optional field in `requires` (`keep ?: ...`) does not let an app leave it out: a type mismatch. | [measured] `.tmp/d4/keep/opt/` |
| So the codec call must be in the app. `keep = { save: \|m\| Json.to_str(m), load: \|s\| Json.parse(s).map_err(Str.inspect) }` type-checks for a concrete `Model`. So does a `keep` that saves part of the model and merges it into the fresh one. | [measured] `app.roc`, `app_merge.roc` |
| A generic `load` helper in a package module (`load : Str -> Try(m, [InvalidJson(Str), ..errs]) where [m.Json.Parseable(...)]`) fails to type-check. The error shows the same type twice. A generic `save` helper type-checks. | [measured] `.tmp/d4/keep/kp/Keep.roc`; likely a checker bug |
| An app that exposes `keep` while its platform does not require it builds byte-identical (`--opt=size`) to the same app without `keep`. | [measured] `.tmp/d4/keep/nk/` |
| Of the 59 example app roots that check today (`.boink` copies left out), 49 derive the codec for their `Model` with no change. 10 do not: `WebSocket.Conn` (chat, dvui/chat, sockets), `Random.Seed` (jsbench, jsbench), `Try` (review), nominal types without opt-in (`Remote` in dvui/lookup and dvui/search, `Color` in dvui/widgets), and `F64` with `to_str` (dvui/signup; `to_str_try` fixes it). | [measured] `.tmp/d4/survey/survey.txt` |

## 3. Probes

### 3.1 Two ways across a process boundary

`.tmp/d4/keep/`: a platform that is generic over `Model` (`pf/main.roc`), a Zig host (`host.zig`, about 430 lines) and a TodoMVC-like model with a list of records, nested lists, a tag union, a tag with a payload and a `Dict`. Each build of the app is a separate executable. `host save` runs `init!`, applies the events and writes two files:

- `.json`, from `roc_save`, which is the app's `keep.save`;
- `.img`, from a walk of the model by the glue table of 2.3. The image has no pointers: the scalars, then each string and list with its length, each tag with its discriminant. `load-img` rebuilds the model with fresh allocations (refcount 1, element counts in the list header).

| Run | JSON | Image |
|---|---|---|
| Same build, new process | Kept; `Dict` lookups work | Kept; `Dict` lookups work |
| Live allocations at exit | 0 | 0 |
| E1: logic edit only (same `Model`) | Kept | Kept |
| E2: new optional field `notes ?: Str` | Kept (`notes: <missing>`) | Table differs: must refuse |
| E3: new tag in `Filter` | Kept | Table differs: must refuse |
| E4: field renamed (`draft` to `text`) | Refused: `Missing field: text` | Table differs |
| E5: field type changed (`id : U64` to `Str`) | Refused: `Invalid JSON` (no path) | Table differs |
| E6: field removed | Kept (the extra key is skipped) | Table differs |
| E5, E6 with the old table (no identity check) | n/a | Segfault in `roc_inspect` / `incref` |

All [measured]. Times, with the dev backend (`roc build` default), in microseconds:

| Todos | JSON bytes | save | load | Image bytes | save | load |
|---|---|---|---|---|---|---|
| 1,000 | 57 KB | 136 | 770 | 43 KB | 209 | 193 |
| 10,000 | 585 KB | 1,395 | 9,023 | 439 KB | 2,019 | 1,871 |
| 100,000 | 6.0 MB | 15,803 | 83,311 | 4.5 MB | 20,192 | 18,958 |

Both are fast enough for dev mode. JSON loads about 4 times slower.

### 3.2 Not probed

- The web. Both ways are the same there: pure Roc for JSON, and the 32-bit table for the image. The page would carry the bytes between two instances [inferred].
- Replay. It needs a recorder on each host. Section 4.3 rules it out from the code.

## 4. Options

### 4.1 Copy by layout identity

| Cost or failure | Label |
|---|---|
| boink must write a throwaway platform with the model's type text and every type it names. Templates name their model alias (P3). L3 apps spread types over `app.roc`, modules and packages. A wrong copy of a type means wrong offsets and memory corruption | [inferred]; corruption [measured] (3.1) |
| A walker in each host's engine (one in `hostlib/engine` could serve web and desktop), plus one glue run of about 1 s on each model type change | [measured] (probe walker, glue time) |
| Any change to the `Model` type loses the model: a new tag, a new field, a removed field. These are the common edits while an app grows | [measured] E2, E3, E6 |
| A nightly that changes a layout or `Dict`'s internals: the identity must hash the compiler version (as roux does), so every bump loses the model once | [source] roux; [inferred] |
| Closures cannot be copied (code addresses differ per build) | [inferred] |
| Live handles (`WebSocket.Conn`, a file or process id) copy as numbers that point at nothing in the new process. The copy succeeds silently | [inferred] |
| Upside: no app code; opaque package types copy | [measured] (`Random.Seed` is plain data) |

### 4.2 `save` and `load` from the app (derived JSON)

| Cost or failure | Label |
|---|---|
| The app exposes `keep`. boink can generate it: two lines in the staged `app.roc` | [measured] (it checks); generation [inferred] |
| No codec: `Try`, closures, live handles, opaque package types (`Random.Seed`), nominal types without `encoder_for : _`. Each is a compile error that names the type. boink can turn it into a fresh start plus that line | [measured] (survey) |
| More edits keep the model: a new optional field, a new tag, a removed field | [measured] E2, E3, E6 |
| A rename or a type change refuses cleanly. The `Invalid JSON` message for a type change has no path | [measured] E4, E5 |
| The worst case is a refused load. It cannot corrupt memory | [inferred] from `parse` returning `Try` |
| It fits apps that already persist their model: their codec is the `keep` | [inferred] |
| `load(text, fresh)` lets an app keep part of its model and take handles, closures and connections from the new `init!` | [measured] `app_merge.roc` checks |
| Nothing reaches a release build: the plain platforms ignore `keep` | [measured] (byte-identical archive) |

### 4.3 Replay

| Cost or failure | Label |
|---|---|
| Handlers are closures `s -> s`. There is no message type to record. An event is a handler by its place in the view: `fire(block, index, data)` | [source] signals doc 4.2, 5.2 |
| The gate's edit (a view edit) moves those places, so a recorded click can hit another handler or none. Elm can replay because its `Msg` is data. Boink would have to give up `s -> s` to get that | [inferred] |
| Replies, timers, `now!` and task results must be recorded and fed back in order. A new build that asks for other effects diverges | [inferred] |
| Real IO (desktop `Io` tasks on fibers: files, processes, HTTP POST) runs again, or must be mocked from the log | [inferred] |
| The log grows with the session, and a replay costs the whole history | [inferred] |
| Upside: no model access; closures and handles are no problem | [inferred] |

## 5. Template apps and L3 apps

One answer serves both. Level 2 (markup without a build) never touches the model, and that does not change. Level 3 runs after a build of either kind. boink stages both kinds (`.boink/<app>/`), so it can add the generated `keep` to both. A template's model alias is in its script block, and `app.roc` names it (`Model : TodoMvc.Model`), so the two lines are the same [source] `examples/todomvc/app.roc`.

## 6. Recommendation

Way 2 with the derived JSON codec. One rule: **the model is kept when the new build can read the saved text**. Otherwise the app starts fresh, and one line names the reason.

Reasons:

1. It keeps the model over more real edits (4 of the 6 edit kinds in 3.1, against 1 for the layout copy). Model changes are frequent while an app is written.
2. Its worst case is a clean refusal. The layout copy's worst case is memory corruption, and it rests on boink copying type text exactly.
3. It keeps Boink's identity. There is still one model and handlers `s -> s`. Replay would need events as data.
4. No app code in 49 of 59 examples. The other 10 get a compile-time reason. Each has a small fix (`encoder_for : _`, `to_str_try`, a hand-written `keep` that merges into the fresh model) or stays at level 1.
5. One mechanism per host, and pure Roc, so web and desktop share it with no layout code in any host.
6. `load(text, fresh)` handles closures and live handles in the model: the new `init!` makes them, and `load` puts the saved data around them.

Why no fallback chain (codec, then layout, then replay): the user could not predict which way ran, or why an edit kept the state once and not the next time. Each way would cost code on every host. The layout step is the one that can corrupt memory, and it would only serve models without a codec, which can get one in a line. The one rule above is easy to state and to test.

Why `init!` runs first: it is what level 1 does, so level 3 is level 1 plus putting the saved model in. Tasks start and connections open as on a fresh start. Replies from `init!`'s tasks are applied to the kept model later (the root block, handle 0) [inferred]. Tasks that were still running when the old build stopped are lost, and the app should not count on them [inferred].

## 7. Interfaces

### 7.1 Per layer

| Layer | Change |
|---|---|
| core | A `Keep(m)` alias: `{ save : m -> Try(Str, Str), load : Str, m -> Try(m, Str) }`, and docs. A generic `Keep.load` helper waits for the checker issue in 2.4. Until then the two lines live in the app or in boink's generated code. `Keep(s)` is `Ctx.Keep` (a type module cannot export an alias; apps import Ctx already). Apps write `keep : Ctx.Keep(Model)` |
| html | None |
| boink | `dev` stages every app (L3 too). If the app does not define `keep`, it adds the generated `keep` and puts it in the `App.{ ... }` literal of `main` in the copy. If roc's check fails only in those lines (no codec), it drops them, builds without them, and prints the type and the missing method once. `.boink/<app>.keep` holds that verdict with a hash of the roc program and of the type declarations and imports of all files that roc reads (`rebuild.typesKey`), so a change of a type asks roc again. The generated `Route` declares both codec methods. In a routed web app (`Model : Routes.Model`), the generated `load` takes `nav` and `route` from the fresh model, and keeps `page` only for the same route (`keep.keepAddress`). For any other model, `dev-client.js` sends the address of the load to the router as a `popstate` after `keep.load`, with the same result. That needs no knowledge of where `Routes.Model` is in the model, but the page of the kept route mounts first. That page starts its effects, loads and guards: what they write to the server or to state outside the page stays, and a `push` leaves one more history entry. An exported page then logs that it "is shown without its static content". On Blitz, macOS and DVUI it also writes `dev: {}` there (DVUI also `ops`); there is no keep flavor on either platform (if `main` is not such a literal, boink says so and the build has no dev mode). It prints one line per reload: `kept (N bytes)` or `not kept: <reason>; fresh start`. The web page tells a "not kept" once per cause (a build with no `keep`: per reason; else per build and reason) |
| platforms (web, desktop) | Both take `main : App(Model)` (FL1): `keep` is a field of `main` (`main = App.{ init!, view, keep }`). On Blitz there is one platform file, which reads `keep` only under `main.?dev`, so a production build drops `keep` and its codec; the dev host (`host/src/devimpl.rs`, behind a table in `host/src/dev.rs` that only the exported `roc_dev` fills) saves and loads the model. On the web the check and dev flavors provide `roc_keep_save : Box(Model) -> Try(Str, Str)` and `roc_keep_load : Str, Box(Model) -> Try(Box(Model), Str)`, which call the app's `keep` (`match main.?keep`) or return `Err("no keep")`. The web release flavor (`release.roc`) leaves them out, so `keep` is never read there and an app with `keep` has the same release wasm as without it |
| dvui | A full target (D8, 2026-12-22). It takes the desktop's file protocol (TEMPLATES_DESIGN 12.1) |

### 7.2 Per host

| Host | Save | Load |
|---|---|---|
| Desktop | On SIGTERM or `<state>.quit`, in the loop's turn (no Roc on the signal): `roc_keep_save` writes `<state>.model` (temporary file and rename) before the state file. The state file gets `model <bytes>`, which older hosts ignore as an unknown key. The quit file is still deleted after both are written | With `BOINK_DEV_STATE` set and `<state>.model` present: `init!`, then `roc_keep_load(text, fresh)` before the first mount. stderr: `[host] dev: model kept (N bytes)` or `[host] dev: model not kept: <reason>`. boink relays the line boink side done 2026-11-25 (fd74f16): `boink dev --host=blitz` stages the app with `--dev-keep` (the `keep`, `ops_keep` or `ops_keep_dev` flavor, flavor.zig `pick`), restarts it on each good build with SIGTERM (Windows: `<state>.quit`), and prints the host's `[host] dev: model kept (N bytes)` line in its terminal (`scripts/dev-blitz.sh`: 251 bytes over a handler edit of the template TodoMVC). |
| Web | The dev server's event stream says "reload" (0.0.9: boink's own server, `devserve.zig`). `runtime.js` reads `keep_save` from the old instance, as a string in JS | The new instance gets the text through an export (for example `keep_put(ptr, len)`) before `start`. `start` runs `init!`, then `roc_keep_load`, then mounts. A "not kept" reason goes over the page like `dev-error`. Optional: keep the text in `sessionStorage`, so a browser reload in dev mode keeps it too |

`BOINK_DEV_STATE`, SIGTERM, `<state>.quit` and `dev-error` keep their meaning. Level 3 only adds one file and one key.

## 8. Steps (they replace D4's row in `docs/TEMPLATES_DESIGN.md` 12.1)

| Step | Gate |
|---|---|
| D4a: the platform side on web and desktop (7.1 platforms row); the `Keep(m)` alias in core | A TodoMVC model goes through `roc_keep_save` and `roc_keep_load` in a unit test of each platform. The web release wasm is byte-identical to one built before D4a. An app without `keep` builds and runs on every flavor **Desktop: done (2026-11-23)**: every flavor provides both; `keep.roc` and `ops_keep.roc` generated by `scripts/blitz.sh`; the TodoMVC model goes through both in the harness case `tests/blitz/dev/keep-todomvc-*.txt` (ops_keep); `docs/gpu/blitz-design.md` 12, "Dev mode level 3". The record type was written out with a `TODO(core.Keep)` until core had the alias (D4c-2 replaced it). Web and core: done (2026-11-24). `Ctx.Keep` in core. Every web check flavor provides both functions (stubs Err("no keep")). roc-build-app.sh makes keep.roc, ops-keep.roc and gates-keep.roc for an app that exposes keep. The release flavors (build.zig, release.sh) leave them out. The check host exports keep_save, keep_put and keep_status; start runs init!, then keep.load. The test is tests/keep/run.sh (zig build keep-test). The release wasm is byte-identical to 0885c66. |
| D4b: boink dev staging of `keep` (7.1 boink row) | `tests/boink` cases: `examples/todomvc_l3` gets `keep`; `examples/jsbench_l3/app.roc` builds without it, with one line naming `Random.Seed`; an app's own `keep` is left as it is **Done (2026-11-24)**: `boink build --dev-keep` (passed by `boink dev`) stages every app, adds `keep` to the copy's header and a comment and two lines at its end (`keep : Ctx.Keep(Model)`, the JSON codec `keep`; the record type written out when the app does not import `Ctx`), and builds on `keep.roc`, `gates-keep.roc` or `dev-keep.roc` (now made by `zig build`, `build.zig` `keepFlavor`). Errors only in those lines: built without them, one line names the type, once for each type text (`.boink/<app>.keep`: `on <flavor>` or `off <hash> <reason>`). Errors there and in the app, or a roc crash: built without them, no line. `zig/boink/src/keep.zig`; `tests/boink/dev_keep/run.sh` in `zig build boink-test`; `docs/TEMPLATES_DESIGN.md` 12.1, "D4b result" (bc8ef59) |
| D4c: desktop host (7.2) | `tests/blitz/dev`: `examples/blitz/todos_l3/todos.roc` with 3 todos; a class edit in its view; after the reload the 3 todos are there and the window keeps its place. A field rename gives a fresh start and the "not kept" line. The same with `--quit-file` **Done (2026-11-23)**: `tests/blitz/dev/run.sh --selftest-keep [--quit-file]` and the `keep-*.txt` cases of `scripts/blitz.sh dev`; `docs/gpu/blitz-design.md` 12, "Dev mode level 3" |
| D4c-1 (follow-up): a crash in the app's `keep.save` or `keep.load` (for example an `F64` NaN) ends the desktop app, because it runs on the main stack. Run both on a fiber, as tasks run, so a crash becomes "model not saved" or "model not kept: crashed" | A test app whose `load` crashes gets a fresh start and the notice; one whose `save` crashes still writes the state file and exits 0 **Done (2026-11-23)**: both run on a fiber of their own (`boink_sched::sched::run_alone`); `tests/blitz/dev/keep_crash.roc` and the `keep-crash-*.txt` cases of `scripts/blitz.sh dev` (a crashing save, a crashing load, a load that overflows its stack); `docs/gpu/blitz-design.md` 12, "Q0, D4c-1 and Q3e" |
| D4c-2 (follow-up, after core.Keep lands): the desktop flavors use `core.Keep` in place of the written-out record (`TODO(core.Keep)` in `scripts/blitz.sh` `flavor`) | The flavors require `keep : Keep(Model)`; every keep test passes **Done (2026-11-24)**: `flavor` in `scripts/blitz.sh` requires `keep : Ctx.Keep(Model)`; `examples/blitz/todos_l3/todos.roc`, `tests/blitz/dev/keep_init.roc`, `tests/blitz/dev/keep_crash.roc` and the TodoMVC copy of `keep_test` write `keep : Ctx.Keep(Model)` |
| D4d: web host and dev server (7.2), after D1 | The gate of 12.1: `examples/todomvc_l3` keeps its todos over an edit of its view in the browser. A field rename gives a fresh start and the reason over the page |
| D4e: templates | `examples/todomvc` keeps its todos over a handler edit in `TodoMvc.boink`, on web and desktop **Desktop: done (2026-11-24; through boink since S7, 2026-11-25)**: `tests/blitz/dev/run.sh --selftest-keep-tpl` (in `scripts/blitz.sh dev`, `keep_test`) runs `boink dev --host=blitz` on a copy of `examples/blitz/todomvc` (no `keep`; boink stages it, `on .../ops_keep_dev.roc`). Build 1 types 3 todos, 500x400. A markup edit (the h1 and the "All" link's handler, `filter = "completed"`) is level 2: no build, the 3 todos stay, the new handler runs. A code edit of `new_todo` (which `add_key` calls) is build 2: `model kept (254 bytes)`, 500x400, a new todo is "new!". `next_id` renamed: build 3, `model not kept` and the notice. 33 s. Mutant: a boink whose `keep.zig` `add` adds nothing: 6 checks fail (`model not saved: no keep`, build 2 has 0 todos). The imitated loop with `--keep-stage` and `tests/blitz/dev/keep_stage.zig` are gone (`docs/BUILD_FLAVORS.md` S7; `docs/gpu/blitz-design.md` 12, "D4e on the desktop" and "S7: one keep path"). Web part: Done 2026-11-25 (7d9c81b). `tests/e2e/dev_web.mjs` part 7 (run by `scripts/dev-web.sh`): in `boink dev`, after todos are added in the browser, a code edit of `new_todo` (a function the `add_key` handler calls) in the copy of `TodoMvc.boink` runs one build and loads the page again. The todos stay, a new todo has the new title (`new!`), and the terminal says `kept (N bytes)`. An edit of the handler text in the markup is level 2 (a markup swap with no build), so it is not a build case. Mutant: `keep_put` not called in `dev.mjs`. Part 7 alone (`DEV_WEB_PART=7`) fails 3 of 5 checks (the todos stay, the new title, the `kept` line); the full run fails 8. |
| D4f (recorded, not filed) | Compiler findings for the user, who decides about upstream reports: `Try` has no derived codec; the generic `load` helper of 2.4 does not type-check (the error shows the same type twice); `Invalid JSON` for a type mismatch names no path; roc crashes (SIGSEGV in `monotype`) on a template with a type error in a hole when the generated `keep` is in the app (boink builds again without it) |

12.1's line "Kept when the model type is the same" becomes "Kept when the new build reads the saved model".

## 8.1 Decisions (2026-11-23)

Taken by the desktop manager session under the user's standing instruction (best long-term behaviour, keep Boink's identity, decide with the design agents' recommendations):

| Question | Decision | Why |
|---|---|---|
| Who writes `keep` | `boink dev` adds the two lines to its staged copy when the app has none; an app's own `keep` wins | Most apps write nothing; the app's source is not touched; an app that persists its model already keeps control |
| What runs on a kept reload | `init!` runs as on a fresh start, then `load(text, fresh)` gives the model the view mounts with | Closures and live handles in the model are made again by `init!`; tasks and connections start as after any start, so a reload behaves like a start with old data |
| A model with no codec | A fresh start and one line naming the type and the fix (`encoder_for : _` and `parser_for : _`, or a hand-written `keep`) | One rule ("kept when the new build can read the saved text"); no layout walker on every host and no memory-corruption risk |
| Web `sessionStorage` | Yes: the dev page also keeps the saved text there, so a browser refresh in dev mode keeps the model | Cheap, dev mode only |

## 9. Probe files

| Path | What |
|---|---|
| `.tmp/d4/layout/Dump.roc`, `pf/` | The glue spec that prints every type's layout; the throwaway platforms |
| `.tmp/d4/keep/pf/main.roc`, `host.zig`, `app*.roc`, `lay*/` | The JSON and image probe; the edit variants E1 to E6; the layout tables |
| `.tmp/d4/keep/opt/`, `nk/`, `kp/` | The optional `requires` field; the unrequired `keep` byte-identity check; the package helper |
| `.tmp/d4/codec/t.roc` | Which types derive a codec |
| `.tmp/d4/survey/run.sh`, `survey.txt` | The codec check over all example apps |
