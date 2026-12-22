# Boink, next phase: a write says what it touched

Status: design, 2026-11-22, revised after an independent review against roc-signals (section 11). W0 to W3 are built and measured (section 7); the rest is design. Base: boink M4, the limits E1 to E11, and the reading of roc-signals at `e23f5c6`. Every step has a probe or a measurement as its first gate, as boink M0 had.

| Short name | Document |
|---|---|
| signals doc | `docs/BOINK_SIGNALS.md` (E1 to E11 are the rows of its 8.1) |
| boink doc | `docs/TEMPLATES_DESIGN.md` (M4 is its 5.10 to 5.12) |
| layers doc | `docs/BOINK_LAYERS_AND_TEMPLATES.md` (L1 to L4 are its 4.1) |

Evidence labels: **[source]** read in the named code or doc, **[inferred]** reasoning, not checked.

## Work queue

This is the one queue of next work for the shared engine, `Lift`, `Html`, boink and the hosts. Take the items in this order; each names its design and its gate. Items 1 and 2 and steps W1 to W4 are done (2026-11-22); the rest is not started. L1 and L2 (grammar, `boink lsp`) are taken by the desktop session; hover (L3) and D1 stay with the shared-files session. The perf pass (`docs/gpu/PERF-PASS.md`) keeps only its desktop rows D3 to D6; they are not in this queue.

| # | Item | Design | Gate | Needs |
|---|---|---|---|---|
| 1 | W0: the probe by hand, and the size of a `Str` field in `Attr.On`. Done 2026-11-22: hole calls -23 % (TodoMVC) and -39 % (stress), the field +1,872 bytes, so labels go ahead and travel in the event name (section 7, `experiments/w0-labels/`) | Section 7 | Hole calls fall by 10 % or more | - |
| 2 | Allocation counters in the check host, and a committed limit for each scenario with a hole count gate. Done 2026-11-22: `stat_allocs`, `stat_alloc_bytes`, `tests/e2e/alloc_limits.txt` (boink doc 12.3) | boink doc 12.3 | The limits of the state before W1 are committed and pass | - |
| 3 | W1 to W6: labels, scopes, boink paths, `=` marks, edit reports, sets as the default. W1 done 2026-11-22 (its size gate missed and accepted, section 7). W2 done 2026-11-22 with `Html.scope` in place of `Lens.named` (the user's choice after a size probe; section 7). W3 done 2026-11-22 (boink 0.10.0). W4 done 2026-11-22: W4a (drop self, the keys range; boink 0.11.0), W4b (`@local`/`@shared`, no fingerprint call for a labelled `each_with` on a host with sets). W5 done 2026-11-23/24. W6 done 2026-11-24 and accepted after the W7 shrink (section 7, W6 result and W6 accept) | Section 7 | The row of each step, plus the allocation limits of item 2 | 1, 2 |
| 4 | D1 to D4: dev mode (`boink dev`): reload after a build for L3 and templates on every host, markup without a build for templates, then the kept model. D3's level 1 on the desktop done 2026-11-22. D1 done 2026-11-24: `boink dev app.roc` on the web host (`zig/boink/src/dev.zig`, `platforms/web/www/dev.mjs` and `dev-client.js`; the gate `scripts/dev-web.sh`, CI step `dev-web`; boink doc 12.1, D1 result). D2 done 2026-11-24: level 2 on the web host, markup edits of a template with no build and the model kept (`zig/boink/src/markup.zig`, the engine's `devSwap`, the dev host `platforms/web/host/dev_host.zig`; save to paint median 48 ms; release wasm byte-identical; boink doc 12.1, D2 result). The D4 probe is done (2026-11-23, `docs/DEV-MODEL-KEEP.md`): `save`/`load` through the derived JSON codec, `init!` then `load`, no layout copy; D4 is its steps D4a to D4e (D4a core alias and web platform side, D4b, D4d: boink session; D4a desktop platform side, D4c: desktop session; D4e both). D4b done 2026-11-24: `boink dev` stages every app and adds the generated `keep` to its copy when the app has none, builds on the keep flavor (`keep.roc`, `gates-keep.roc`, `dev-keep.roc` from `zig build`), and for a model with no codec builds without it and prints one line naming the type (`zig/boink/src/keep.zig`, `--dev-keep` in `main.zig`; the gate `tests/boink/dev_keep/run.sh` in `zig build boink-test`; boink doc 12.1, D4b result). D4d done 2026-11-24: the web page keeps the model over a build and a browser refresh (`keep_save` when the page goes, `sessionStorage`, `keep_put` before `start` through the dev server's `runtime.js`), one terminal line per reload (`kept (N bytes)` or `not kept: <reason>; fresh start`) and a notice over the page for "not kept" (`platforms/web/www/dev-client.js`, `dev.mjs`, `zig/boink/src/dev.zig`; the gate `scripts/dev-web.sh`; boink doc 12.1, D4d result). D4e web done 2026-11-25: the template keeps its todos over a code edit of a handler (`tests/e2e/dev_web.mjs` part 7, `scripts/dev-web.sh`; boink doc 12.1, D4e web result). Build flavors (`docs/BUILD_FLAVORS.md`): one generator and one (platform, axes) table for the keep, ops, dev, gates and release flavors in steps S1 to S8; S1 done 2026-11-24: `zig/boink/src/flavor.zig` and `boink flavor` (`--pick`, `--list`), golden `tests/boink/flavor/`; S2 to S4 done 2026-11-24: build.zig makes all 11 web flavors with flavor.zig, `scripts/roc-build-app.sh` only picks the file (`boink flavor --pick`), `scripts/release.sh` takes its bundle flavors from `boink flavor`; every app wasm and the release bundle names unchanged; S5 done 2026-11-24: `keepPlan` and dev.zig pick every flavor from the table (desktop rows `keep`, `ops_keep`, `ops_keep_dev`); S6 done by the desktop session (0b2fc36). D3 boink side done 2026-11-24: `boink dev --host=blitz` (one `Msg` in `zig/boink/src/dev.zig`, written as JSON lines for the web and as `dev-specs`, `dev-error` and a restart for the desktop; the gate `scripts/dev-blitz.sh`; boink doc 12.1, D3 boink side result) | boink doc 12.1, `docs/DEV-MODEL-KEEP.md` 8, `docs/BUILD_FLAVORS.md` 6 | Its rows there | W1 (the label table is spec data). D1 alone needs nothing and may come earlier |
| 5 | L1 to L3: the grammar and the language server (`boink lsp`). L1 and L2 started 2026-11-23 by the desktop session, in parallel with W3 (new files `zig/boink/src/lsp.zig`, `editors/`). L3's editor side (hover in the server) also moved to the desktop session after W3; the data it shows (`boink explain --json`) stays with the boink session. L1, L2 and hover done 2026-11-23 (`fd86fb7`). Left, in order: (a) boink exposes the bindings in scope at an offset, so `lsp_analyze.zig` drops its own scope walk of 4.4 (one implementation of the scope rules); (b) diagnostics across files: an edit of a component checks the templates that use it again. boink's part of (a) and (b) done 2026-11-23: `zig/boink/src/scope.zig` has `scopeAt` (the template names at an offset: kind, where bound, the expression, the `{#each}` of an item) and `componentsUsed` (the component tags of a template, so a server inverts them over the siblings); `boink explain` checks both against the generator, and `scripts/boink-test.sh` runs it on every case and example. The server's part of (a) and (b) done 2026-11-23: `lsp_analyze.zig` takes the names in scope from `scope.scopeAt` (its own walk of 4.4 removed; `selected` comes from boink), and the typing diagnostics check each use of a sibling component against its `Props` (a missing prop an error, an unknown one a warning); an edit, open or close of a component diagnoses again, with the same debounce, the open templates that use it (`componentsUsed` of each one's last parse), and its save checks the app directory, users included. Tests: `zig build boink-lsp-test` 60 checks with the worker and 57 in-process (new: `selected` in a `select=` body, 3; an edit of a component's props that breaks a user and its fix, 4), 17 unit tests (new: 3). Left: (c) hover types beyond what P3 knows, and the explain part while boink rejects the buffer; (d) the Zed extension's `repository`/`rev` once the repository is pushed; (e) later: a VS Code extension, workspace symbols, rename, formatting Follow-up (f), done 2026-11-24 (boink 0.12.0): `scope.checkUses(a, src, nodes, comps)` checks each component use against its `Tag.boink` `Props` (`componentProps`): a missing prop is an error at the tag, an unknown attribute a warning, both titled COMPONENT PROP; `scope.Use` carries its element (`el`). boink runs the check for every template it compiles, golden `tests/boink/err_component_props`; the server uses it with source "boink" (it was `source: "boink lsp"`, in the server); move it into boink (a `checkUses` beside `componentsUsed`, also run by `boink check` and `explain`'s SCOPE CHECK), so the rule has one implementation; `Use` may then carry its element. | boink doc 12.2 | Its rows there | W3 (`boink explain` as data) for hover; L1 and L2 need nothing |
| 6 | Animation: Svelte-like transitions (`transition:`/`in:`/`out:` on elements and blocks, outros that keep a node until they end), `animate:` for keyed lists (FLIP), tweened and spring values, and Tailwind's `transition-*`, `duration-*`, `ease-*`, `animate-*` working as on the web, on web and desktop. Scheduled 2026-11-23 by the user. Design done (`docs/ANIMATION_DESIGN.md`, decisions in 8.1): CSS runs every animation (no Roc call per frame), leaving blocks in the engine, Tailwind via `transition:css`. Steps A0-A3 are desktop only and run now (desktop queue Q8); A4-A10 (engine, core, boink, web, then both hosts) come after W6 | `docs/ANIMATION_DESIGN.md` 8 | The gate of each step A0-A10 | A4 onward: W6 |
| 7 | boink targets: templates for DVUI and macOS (a schema per target; A+ typed attributes through Roc encoders; macOS dissected from roc-native-macos onto the shared core and engine, then handed off to a Mac developer). Decided 2026-11-24 (`docs/TEMPLATE_TARGETS.md` 2). Probes T1 to T4 change no shared file and may run earlier when a session is free; T5 to T7 wait for the boink part of A4 to A10 (same `parse.zig` and `gen.zig` tables); T9 waits for what is left of item 5 | `docs/TEMPLATE_TARGETS.md` 5 | The row of each step T1 to T17; HTML goldens and release wasm byte-identical; the desktop session is told of any engine or core change | T5 onward: 6 (boink part); T9: 5 |

The desktop items that are not steps of this queue (browser-equal hit testing, disabled clicks, accessibility gaps, `accent-color`, large documents, Wayland window creation, the deferred macOS and Windows runs) are the desktop work queue Q1 to Q7 in `docs/gpu/blitz-design.md` 12; the desktop session works them in parallel, and does the desktop part of a step here first when that step lands.

Item 2 is before W1 and not after W6, because it is a gate of W1 to W6. Items 4 and 5 are important features and not optional follow-ups; section 12 says what the W steps must keep for them.

## 1. The finding

| Fact | Where |
|---|---|
| A handler is `s -> s`. For the host it is opaque, so most of the engine finds out after the write what changed: scopes by origin, the `quiet` and `shape` promises, the keys call and reconcile, gates on the old model, fingerprints, string compares | signals doc 4.6, 4.7 |
| Each new case got its own combinator. `Html` has 10 forms of `each` and 7 of `focus` (`each`, `each_computed`, `each_eq`, `each_policy`, `each_sel`, `each_shared`, `each_with`, `each_shared_eq`, `each_with_eq`, `each_window`; `focus`, `focus_keyed`, `focus_eq`, `focus_policy`, `focus_shared`, `focus_with`, `focus_try`) and 4 handler forms that differ only in what they promise (`on`, `on_at`, `on_shape`, `on_list`) | [source: `packages/html/Html.roc`] |
| roc-signals has one rule in place of these: every write says what it touched. Its `State` is a lens with what a read listens to and what a write reports. It pays with three kinds of state, context types in every signature, and an engine in Roc | [source: roc-signals `design.md:57-64`, `:635-647`] |
| boink M4 already has the mechanism: a set of root fields for each hole and each handler, as bits in the op's `b`, and a host that skips a hole when the sets do not meet. Only template apps use it | [source: boink doc 5.11, `hostlib/engine/engine.zig:555`] |
| A lens already limits what its part can reach, by its type: a hole under `focus(lens, ...)` gets only the part, and so does a handler | signals doc 4.3 |

So the phase is one idea: **the read and write sets of M4 become the main way the host learns what changed, in every layer.** The origin rule for items, `each_sel` and the opt-in gates stay beside it. A lens carries its label (L3), boink infers the labels (L4), plain code gives "all" (as now). The Boink model does not change: one model, a handler is `s -> s`, parts compose through lenses. A lens only gets a name.

## 2. Goals and limits

| Goal | Measure |
|---|---|
| The core idea stays out of the way | No new state kind, no handler type change, no context types, no change to the user's model type |
| Nothing breaks before the cleanup | Until step W6, an app that uses none of this builds and runs as now. W6 removes forms, with aliases for one release |
| Fewer concepts than now, and far fewer than roc-signals | L3 gains `Html.scope`, `.writes(...)` and `on_edit` (`Lens.named` was the plan; W2 replaced it, 3.2), `.quiet()` becomes `.writes(...)`, and `Html` loses the 6 forms of section 5 |
| L3 gets a part of what boink got in M4 | Only holes under a `focus` of a named lens can be skipped; a plain root hole (`text_of(\|m\| ...)`) stays "all". So the 25 % to 30 % of boink doc 5.11 does not carry over to L3. W0 measures what does |
| A promise always has a check | Templates: exact by construction, with no promise. L3: two promises (labels fit, `on_shape`), both checked by the check host (3.6), and only there: a wrong label in a release build is a stale page |
| Size | The release hosts without sets stay as they are until the sets cost is measured: 1,458 bytes of host code (boink doc 5.11) plus the names |

Not goals: a signal graph, local state, a table with incremental views, workers. Section 8 says why.

## 3. Design

### 3.1 Labels are names of places

A label is a dotted path of field names: `draft`, `todos`, `settings.theme`. Two labels overlap when they are equal, or when one is a prefix of the other at a dot. A read or a write with no label is "all".

| Source | Label |
|---|---|
| L4, boink | The path boink already resolves (boink doc 5.5), kept to the depth it knows: `todos.done`, not only `todos` |
| L3, a label scope (W2) | `Html.scope("todos", view)`: the labels of all that `view` reads and writes, relative to the scope around it (`scope("settings", ... scope("theme", ...))` is `settings.theme`). Its holes, lists and the handlers without `.writes` get them. The design first put the name on the lens (`lens.named("todos")`); W0-style measurement in W2 found that a `Str` in `Lens` costs 14.9 KB in the L3 TodoMVC (23.6 KB in stress) with no lens named, so the user chose the scope |
| L3, an `each` | The labels of the scope around it, for its keys and its items. The rule that an item reads only its item stays (signals doc 4.6). The keys read the whole list, because the key function is opaque |
| L3, an `each_sel` | A pair scope around it: `scope("rows|sel", each_sel(...))`. Its keys read the left side, its selected-key hole the right; a select handler writes the right side, an `on_list` the left; the items read both unless a scope in them says less (W2, `examples/stress_l3/app.roc`) |
| L3, a part not in a scope, a plain `text_of(\|m\| ...)` or `on_click(\|m\| ...)` at the root | all, as now |
| A component or a plain view placed at a path (`<Child bind:x={p}>`, `{@render Plain.view at plain}`) | the path of its place, one for each bind (boink doc 5.11) |

How the labels travel:

| Part | Form |
|---|---|
| Token | The `b` of a hole, each, switch and handler op is a list of tokens split by a space. A token that starts with a digit is a mask, a decimal number as in M4, over the label table around the op. Any other token is a name. "" is all |
| Label table | Op 7 with `n` 2: `a` is the names of the mask bits, in bit order. It has one child and makes no node and no slot. boink puts one around the root of every template it writes, branch templates too (one constant in the module). A write base under it ends it (EM1): the base is where a component's ops start in its parent's op list (op 100 splices them right after it), so the masks under it read the component's own table, its first op, and never the parent's names. A mask with no table around it reads all, and the debug check reports it (`broken promise: label table: N mask(s) with no label table around them on the op list: they read all`): boink always writes the table, so only a malformed or hand-written op list has one |
| Label scope | Op 7 with `n` 1: `a` is the labels of the part. With a `\|`, it is a pair: the labels of the part, then those of its shared state (`cart\|session`, section 5). All that is under it is relative to it: a name, a table, an inner scope. A name joins to every label of the scope (`done` under `todos filter` is `todos.done filter.done`: wider, never wrong), except a name that is one of the scope's labels or a path under one: it stays as it is (`todos` under `todos filter` is `todos`; W2, so a wide scope around a `show` can hold narrower scopes). A name that starts with `/` is a path from the root in any scope (`/filter`; `/` alone is the root, all). L3 writes it as op 7 with `n` 0 and `a` byte 1 then the labels (`Lift.scope`), which the hosts read as `n` 1. Directly under a pair, `@local` and `@shared` pick a side; `@shared` with no pair around is the field `shared`, which is what `Lens.shared({})` reads there. A host without sets must test `n` and treat this scope as a plain scope: the skip rule of `focus_keyed` (`n` 0) would skip `settings.theme` next to `settings` |
| Write base | Op 7 with `n` 0 and `a` byte 2 then its paths (AW14 D2; `compile.zig` `BASE_MARK`). One child; no node and no slot. Under it a relative name joins to the base, not to the label scope, for a read as for a write (rule R, AW14b): the tokens of a handler's write labels, a hole's or key's relative label and the labels of a plain label scope. A component's handlers name the paths of its own state (`click n k`), its holes the paths they read (`n`; a scope in the view lowering, a label table of relative paths and masks in the op list, AW14b), and its use gives the base, one named path for each bind (`Keyed("\u(2)n:/rows[].c.n k:/rows[].c.k", Tally.view(...))`, in the op list an op 7 `n` 0 before op 100). A relative name joins to the path of the bind that is its first segment (`n` and `n.x` join to `/rows[].c.n`). A name with no bind of that name joins to every path of the base (the safe, wide set). The empty label (a hole, key or reply with no labels, a handler with no labels) keeps the label scope; `/path`, `@local` and `@shared` are as without a base. Under a base a switch branch and a settled await part are bounded (LC1b): their empty label is the scope around the slot, not all. A derive child keeps its value as its empty label. A relative base (`sub`, a component in a component) joins to the base around it, else to the label scope. The base crosses into a switch branch, a settled await part and a derive child with the label context (LC1: the context text is `scope 0 base`). A host without sets reads it as a plain scope. With an id after a 0 byte (`\u(2)md\u(0)P`, JF7) the base also keeps a frame: the label scope, the base and the frames around it, before the base applies. The id is the name of the module that writes the use. With an id and no paths (`\u(2)\u(0)P`, a use with no binds) the base around it stays |
| Recursive part (0.0.8) | A site of a recursive part has the write base `n:n.kids[]` (op 7 `n` 0, `a` byte 2), and the root render has `n:/tree`. The relative labels of its body (`n.open`) join to the base of their level, so each level has exact paths (`tree.kids[].kids[].open`), with no pattern label. A write in one node calls the holes of that node only. A component use in the part gets the base of its own node. Design: `docs/STATEFUL_RECURSION_DESIGN.md` D3 |
| Slot mark | Op 7 with `n` 0 and `a` byte 3 then the id of the module that wrote the content (JF7; `compile.zig` `SLOT_MARK`). One child; no node and no slot. Content of a component parent is written in its owner's scope but mounted in the tree of the component that gets it, so its child compiles in the label scope and the write base of the nearest frame with that id around it, with no label table and no pair. The frames inside that frame go; the frames outside it stay. A forwarded slot (op 102 in content) puts the other owner's roots next to the content's roots, so each root has its own mark and finds its own owner by id. The frames cross into a switch branch, a settled await part and a derive child with the label context (`scope 0 base`, then each frame as `1 id 0 scope 0 base`). No frame with the id, or a context longer than 512 bytes: every set in the child is all (wide, never stale). boink writes the owner's label table right after the mark. A host without sets reads it as a plain scope |
| Other tokens | `*` in a handler: all other places. `=` in front of a list label: the stored list itself (3.3) |
| Handler | Its write labels follow its event name after a space: `On("input draft", mode, function)`. `Template.lower` keeps the event as it is; `compile.zig` splits it at the first space, the event before it and the labels after it in place of `b` (W0: a `Str` field in `Attr.On` cost 1,872 bytes in the L3 TodoMVC). `.writes(labels)` (`Attr.writes`) appends them. Under a label scope they are relative to the scope; no labels is the labels of the scope, or all at the root. The hosts get the event alone (`Handler.name`), also TestHost. A reply or a task write that a handler starts has the labels of the scope around the handler, or all (W2, web host) |
| Host | `hostlib/engine/compile.zig`, shared by web, desktop and dvui, resolves every token to a full path and interns the paths (built in W1: `pathSet`, `writeMask`). Each distinct read path gets a bit. A write path gets the bits of every read path it overlaps. More than 63 paths in one app: the read paths past them share the last bit, and a write of one of them is a write of all; coarser but never wrong. The refresh test of M4 (`h.deps & DEPS`) does not change |
| Late templates | A `switch` branch compiles when its key first shows, so it can bring a new read path after a handler was compiled. A handler keeps the set of paths it writes, not a mask; `writeMask` makes the mask at each write from the read paths kept by then (W1: at most 63 short path compares for each written path, and less code than a mask kept up to date) |

Who writes which token:

| Producer | Tokens | Count |
|---|---|---|
| boink | Masks, and one table for each template. The ops keep their M4 form; a bit is now a path at its known depth, not a root field. More than 64 paths in one template: boink folds the deepest into their prefixes, and `boink explain` says so | One short number for each hole |
| `Lift` and `Template.lower` | Names | One label scope (op 7, `n` 0, `a` byte 1 then the labels: `Lift.scope` costs no code of its own) for each `Html.scope`, and labels after the event of each handler with `.writes`. Never one for a hole |
| boink, view lowering (`.lowering = .view` in the schema; step DL; no shipped target since 0.0.8, DVUI draws from `ops`) | Names, each absolute (`/todos /dark`; `/` alone: all) | The platform lowers `view` (decision D7), so boink writes the labels into the view: a label scope (`boink_scope`, as `Lift.scope`) around an element with holes (the union of the sets of its attribute holes and direct text holes: they share one set), a text hole that is not a direct child of an element, a show, a switch and a `{#key}` (its hole's set; a branch root starts at the root again), an each (its keys set; a pair `/keys\|/hole` with `select=` or outer fields; then the stored mark `=`), a subscription (its write set) and a component or plain view (its place). A scope only where its labels differ from the scope in effect. Each handler states its labels after its event (`change /todos[].done`; `=` in front of an edit list: `=/rows`); a handler that writes all states `/` inside a scope. A component module (AW14b) has relative scopes (`boink_scope("n", ...)`), which the engine joins to the use's write base (rule R): a node that reads all (a prop, `model`, an index) has none and reads the use's scope, and a node that holds such a node gets none either (the nesting rule); a part node that reads only part values has `/@part`; its each has one plain scope, never a pair; its handlers write relative labels under the same base (AW14 D2). No op list |

| Choice | Reason |
|---|---|
| Masks from boink, names from L3, one grammar | A name for each hole is too much text: a template has a hole in most ops, and a `Str` over 11 bytes is not a small string on wasm32 [inferred], so a path like `settings.theme` costs a constant and its code. L3 has few label sites, and Roc code that numbers names would cost bytes in every app. Both forms end in the same table of the host, so a template and a plain view mix in one app |
| A table for each template, not for each app | A component is compiled alone and placed by a lens. Its table is relative to the scope of its place, so `<Child bind:x={p}>` needs no renumbering |
| A bit is a read path, not a root field | A write to `todos.draft` (typing in a todo's edit field) does not wake a hole that reads only `todos.done` (`todos.all(\|t\| t.done)` of the toggle-all box). With root-field bits it does, and that hole is O(n) (E4). This needs a new rule in boink (W3): today `xs.op(...)` reads all of `xs` (boink doc 5.5) |
| No new read function in L3 | `focus(lens, view)` is already how a view reads a part |
| The handler's labels travel in its event name (decided by W0) | The label belongs to the handler, as its mode does. Three carriers were looked at. A scope around the element is wrong, not only slow: it would also label the element's holes, which read the model of the place, so they would be skipped after other writes. A `Str` field in `Attr.On` was the first choice, but W0 measured it at 1,872 bytes in the L3 TodoMVC (1,776 in stress, 252 in jsbench), over the 300 of the gate: the field is moved in each `lift` instance. The event name (`"input draft"`) costs no field; `TestHost` and `Dvui` compare event names in Roc and split them at the first space |
| The carrier also serves handlers with no lens | `on_click(\|m\| ...).writes("draft todos")` (3.2) appends to the event name in the same way. It takes the place of `.quiet()` |

Size check in W0 (done): the `Str` in `On` is moved in each `lift` instance and cost 1,872 bytes in the L3 TodoMVC, over the 300 of the gate, so the event name carrier above is the design. Its split is in `compile.zig`, `TestHost` and `Dvui`.

### 3.2 What the user writes

L3:

```roc
view = el("div", [], [
	el("input", [prop_of(...), on_input_at(draft, |ev, _| ev).writes("draft")], []),   # writes: draft
	scope("todos", el("span", [], [text_of(|m| "${left(m)} left")])),                  # reads: todos
	el("ul", [], [scope("todos", each(todos, |t| t.id, todo_item))]),                  # reads: todos
])
```

(As built in W2: `examples/todomvc_l3/app.roc`, `examples/stress_l3/app.roc`.)

| Point | Rule |
|---|---|
| What is new | `Html.scope(labels, view)` (`Lift.scope`) around a part of a view, and `.writes(labels)` on a handler (`Attr.writes`). Lenses do not change |
| A handler with no labels | In a scope, it writes the scope's labels; at the root, all. `on_keydown(\|ev, m\| add(ev, m)).writes("draft todos")` names what it writes. A promise, checked as a scope is (3.6) |
| What to put in a scope | A part that reads and writes one field, or a few: a list, a count, a group of controls. A node whose children read other fields cannot be in a scope with its children: a scope labels all under it (a `show` on `todos.is_empty()` whose child reads `filter`) |
| The labels | The field names, by convention. A wrong label is never a compile error (3.6 has the check) |
| Typing in the field | Skips the holes in scopes of other fields. The holes outside any scope are "all" and still run |
| Other root fields | A part in a scope that also reads or writes another root field names it from the root: `scope("draft", input [..., on_keydown(add).writes("draft /todos /next_id")])`, `scope("todos", show(..., [scope("/filter", switch(...))]))` |
| A `switch` | Its branches compile alone, when their key first shows: the scope around a switch covers its key; a branch puts its own scopes inside (`scope("/rows sel", el("li", ...))` in `examples/stress_l3/app.roc`). Without them a branch reads and writes all. Its names are those of the scope around the switch (LC1): `.writes("n")` in a branch under `scope("box", ...)` writes `box.n`, as outside a switch; only the empty label (a hole or handler with no labels, a reply) is all at the branch root. The same for a settled `await` part and a `View.computed` child (there the empty label of a hole is the value). A `View.effect` branch is bounded by the scope: its task writes it. A write base (AW14 D2) crosses with the scope, so a component's relative `click k` in its `{#if}` branch or `{:then}` part writes under its use's base; under a base a switch branch and a settled part are bounded too (LC1b), so their empty label reads the use's scope, not all. A slot right in an item under a pair scope (no scope between) keeps no context: its child reads at the root, as before |
| The limit | A label is a string: `scope("draft", focus(todos, ...))` compiles. Only the check host finds it |

L4: nothing. boink writes the labels from the expressions.

Seeing what the labels do:

| Tool | Output |
|---|---|
| Check host, at mount | One line for each app: the count of holes and handlers that are "all", and for L3 the first few with their place in the view (`div > ul`), so the user sees where a name would pay |
| `boink explain Foo.boink` | For each hole its read labels, for each handler its write labels and the edits it reports, with `Foo.boink:line:col`, and the reason when a handler fell back to `shape` or "all" |

### 3.3 The write descriptor: labels, and what a handler says about a list

Today's mode bits (up, quiet, shape):

| Today | Becomes |
|---|---|
| quiet (`on_at`, `.quiet()`): "writes no list an `each` shows" | Not a mode (W6). It follows from the labels: an `each` whose labels miss the write is not reconciled, and an item label (`rows[].n`, 3.7) keeps the list. With sets the engine clears the quiet bit of a handler or task that states its set, except `on_select`; a template's view flavor (no sets in its ops) keeps boink's inferred mode 2. `Attr.quiet` stays for DVUI, undocumented |
| shape (`on_shape`, `.keeps_items()`): "changes no kept item" | Stays a mode: one keys call and a reconcile; kept items stay |
| up (`on_list`, `on_select`) | Stays: it says where the origin is, not what changed |

What a handler op says before it runs:

| In the op | Meaning |
|---|---|
| `b` | Its write labels (3.1) |
| `=` in front of one list label | The handler changes that list only by edits it reports while it runs (3.4). A run with no report left the list as it was |
| `n` 1 | Drop self: the handler removes its own item, or nothing (`remove_if`, boink's `drop(x)` in the item of `x`). `n` is free in a handler op [source: `packages/core/Template.roc`, `Op`] |
| Mode shape | As today |

What an each op says:

| In the op | Meaning |
|---|---|
| `=` in front of its list label | It shows the stored list, index for index. `each`, `each_sel` and `each_with` over a list lens have it |
| No `=` | The list is computed: `each_computed`, `each_window`, a `Lens.filtered`, a derived list of boink (boink doc 5.12). An edit of the source list is not an edit at the same indexes here, and an update can change which items show. Every write that overlaps the label is a keys call and a reconcile, as now |
| An index mark before it (IX1) | A label scope whose token 0 is `#`, right before the stored mark (or the each): `# /rows#`, `# /rows.tags# ^`, `# ^`. A label names the index read path of the each (`rows#`, a path with its own bit that no write overlaps): holes of its items read the item's index through it (boink's `{i}`). `^`: its items read the index of an each around it. The engine (`compile.zig` `Slot.ix`, `engine.zig` `refreshMoved`) marks each item whose index changed in a refresh (`Block.moved`: a drop self, an edit report, a full or shape reconcile) and then refreshes that item with the mask narrowed to the index bit, so only the index holes run (and, with `^`, those of the inner items). An each with no mark keeps its old behaviour: a drop self or an edit report leaves the env index of the kept items changed but calls no hole, which is right only when no hole reads it. boink emits the mark when a hole, a show, a switch, an await key or a component prop reads the index (not a handler: it reads the env when it runs) |

Two small host rules make the exact cases work with no new hole and no new field:

| Rule | How |
|---|---|
| Keys of some items | The host can ask a keys hole for a range: it adds a start and a count after the env entries of the each. `Lift` and boink read them when they are there. So the host gets the keys of new items, and of one item, without the n keys of the list. An item key hole would need a field: the `text` of an `each_sel` op holds the selected key |
| Drop self | After the handler, the host reads the key at the writer's index (a range of 1). A different key, or no item there, means the item is gone: free its block. O(1), and right for a conditional handler (`remove_if` on a keydown that removes only on Enter) |

As built (W4): the handler op's `n` 1 carries the whole promise, so drop self needs no `=` mark on the each. Only a zoom of a stored list gives it: `Ctx.Zoom` has `drop_self`, true in `each`, `each_sel` and `each_with` and false in `each_computed`, `each_policy` and `each_window`, and `Lift` makes a `remove_if` mode bit 8 there, which `Template` lowers to `n` 1. boink gives it to a handler whose statements only `drop` the item of the innermost `{#each}` over a path, not a derived list. The range is two env entries after those of the each (`range_of` in `Lift`, `boink_range` in boink); only a drop self asks for one. The `=` mark of the each op is left to W5, where an edit report needs the list to be stored. The host still reconciles a gated each in full. The keys a refresh read are `stat_keys` on the web host (`app.stats.keys`). The items after the dropped one move up: on an each with the index mark (IX1) the host then calls their index holes (`{i}`), so a drop self of row 0 of 4 calls the range key and 3 index holes for each `{i}` of the item (`examples/index`, `examples/dvui/index`).

### 3.4 Edit reports

`swap(i, j)`, `keep_if(f)`, "append the 1,000 rows I just built", "add a todo when the key is Enter": where a list changed, and if it changed at all, is known only when the handler ran.

| Way to tell the host | Verdict |
|---|---|
| A `Keyed(k, v)` type that wraps the list and keeps a log | Rejected for core: it changes the user's model type, its `==` and its encoding, and every list function must be given again on the wrapper |
| An adjacent field in the model (`todos_edits : List(U64)`) | Rejected: the user keeps two fields in step in every handler, or boink adds a field to the user's `Model` (boink doc 5.12 rejected a derived field for this) |
| A fixed edit kind in the op (`append`, `clear`) | Rejected as the general form: wrong for a handler with a condition, and it has no count |
| A second pure function called before the write (the index hole of the first draft) | Rejected: the work runs two times, it sees only the old model, it needs a field in `Attr` to carry the function, and a handler that edits and also writes other fields does not fit |
| **A report while the handler runs** | **Chosen.** The code that edits the list tells the host what it did, one time, through the channel that exists: `Ctx.say!`, the effects with no reply, gets kind 10 (9 is `focus!`) [source: `packages/core/Ctx.roc:20-23`]. The `act` of a handler op is already effectful in its type. The user's function stays pure: the library (L3) or boink (L4) writes the code that reports |

| Report (`a`) | Numbers (`b`) | Host work, with no keys call for the list |
|---|---|---|
| `append`, `prepend` | count | mount that many blocks at the end or the start (their keys by a range) |
| `insert` | index, count | mount them there |
| `remove` | indexes | free those blocks: one pass over the list, O(n + k) for k indexes of n, in any order |
| `keep` | the indexes that stay | free every other block, the same one pass; no index: free all (keep nothing) |
| `swap` | i, j | move two blocks |
| `move` | from, to | move one block |
| `update` | indexes | refresh those items only |
| `patch` | mask, indexes | refresh those items only, and in them only the holes that read a field of the mask. No index: every item |
| `clear` | | free all blocks |

| Rule | Reason |
|---|---|
| Several reports in one run are applied in order; the indexes of each are those of the list at that moment | A sequence `s1; s2` on one list is an edit script. No limit to the old model |
| A report that mounts (`append`, `prepend`, `insert`) must be the last that inserts, removes or moves (an `update` may follow); else the each reconciles in full, checked before any report applies (`applyEdits`, ED1). `rows.drop_at(0); rows.insert(1, r)` and `rows.swap(0, 1); rows.append(r)` apply; `rows.append(a); rows.prepend(b)` reconciles in full | The new item's keys (a range call at its report's place) and holes read the model after the handler, which has only the final list. A later report that shifts the list leaves another row at that place: an append then a prepend mounted the appended row with the key and fields of the row before it (on DVUI the check reported "a key of an each changed from "5" to "7""). Composing the reports into final places was built and measured: correct, but +322 B on every web row (3 over budget); the check is +61 B and costs only on this rare path. One report stays O(1) |
| A handler that edits two or more lists: boink reports the edits of one list only, the first in source order (`editLists`, ED1b). That list gets the `=` label and applies its reports; the edits of the other lists are plain writes, and those lists reconcile in full | A report does not name its list, so each stored each would apply the reports of the other list too (ED1). One list keeps the O(1) path at 0 B in the app and the engine. A report that names its list is row ED1c (deferred) |
| Reports on two or more `=` lists in one handler (`=/rows =/cols`, only from a hand-written `Ctx.edit!` or joined `Html.on_edit` acts): none apply; those lists reconcile in full (`Handler.edits` 0, compile.zig) | The guard behind the rule above. The full reconcile is correct |
| No report: the list did not change | A condition that did not hold costs nothing |
| Every host passes kind 10 to the engine while the handler runs: web `roc_edit`, desktop `boink_engine_add_edit`, the macOS adapter's `addEdit`, DVUI `Host.edit!` (`roc_edit`, since SW1) | A host that drops it reads as "no report": a stored each keeps its old items. The DVUI platform's `say!` dropped it until SW1, so `rows = rows.swap(0, 1)` left the rows in place and the check reported "a key of an each changed from 1 to 2"; `examples/dvui/swap` (`dvui-tpl`) runs the edit statements there |
| `patch` names its changed fields by a mask: bit k is entry k of the field table of the stored mark (`= rows[].id rows[].label`: the label of the mark, then one write label for each field, in bit order, at most 58). The host wakes the read bits of the named fields in the items it refreshes (`Slot.fields`, `EDIT_DEPS`), as in the keys of a stored each (`keysMask`): an item label (`rows[].label`) keeps the list, so it does not wake the list's own read; a key field or the whole item is a plain path (`rows.id`, `rows`), which does. boink writes the table so (PF3, docs/TEMPLATES_DESIGN.md 4.5) | The mask of one report is one mask for all its items; two `patch` reports in one run refresh with the union. A `patch` and an `update` in one run refresh all the named items with the full set |
| A `patch` whose fields meet the keys of the each (a key field changed), whose mask has a bit past the table, or an each with no field table (a mark that is `=` alone, as the L3 `each` writes it, or a view flavor): the each reconciles in full | The keys call sees the new keys. Correct, no gain on those eaches |
| `patch`, `keep` and `remove` with an index past the end: the each reconciles in full | As for the other reports |
| A report with more than half of the list (`patch <mask>` for every item, `keep` when fewer items stay than go) is the form of the code that reports: the engine applies what it is given | The text of the report stays short for a large list (the count of indexes of the other form is at most half) |
| A write of the list by a reply or a task write | Replies are pure `s -> s` functions, so they cannot report: shape or "all", as now |
| `TestHost` ignores reports and refreshes in full | It is the reference that the check host compares with |
| Items whose place an edit changes (a swap, a prepend, a remove before them) get their index holes called when the each has the index mark (IX1, 3.3) | Their env index changed; their other holes read nothing the edit changed |

L4: boink writes the edit and its report in one function, so they cannot differ.

| Statement | Report |
|---|---|
| `xs = xs.append(e)`, `xs = xs.concat(ys)` | `append 1`, `append ys.len()` |
| `xs = xs.keep_if(f)`, `xs = xs.drop_if(f)` | `remove`, with the indexes found in the same pass |
| `xs = xs.swap(a, b)`, `xs = xs.drop_at(i)`, `xs = []` | `swap`, `remove`, `clear` |
| `drop(x)` in the item of `x` | None: drop self (3.3) |
| Any of these under an `if` | The same; no report when the branch does not run |
| `model = f(model)`, `xs = f(xs)` with an opaque `f` | None: "all" or shape, as now. The jsbench template is written this way today (`examples/jsbench/Bench.boink:88-97`) and gains only when its handlers are statements |

L3: one function gives the edit as data and the model with its other fields changed. The library applies the edit through the lens and reports it.

```roc
Edit(a) : [Keep, Append(List(a)), Prepend(List(a)), Insert(U64, List(a)), Remove(List(U64)), Swap(U64, U64), Move(U64, U64), Update(List(U64), (a -> a))]

on_edit : Lens(s, List(a)), Str, (Str, s -> (Edit(a), s)) -> Attr(s)

on_edit(rows, "click", |_, m| {
	(new, seed) = build(1000, m.next_id, m.seed)
	(Append(new), { ..m, next_id: m.next_id + 1000, seed })
}).writes("next_id seed")

on_edit(todos, "keydown", |key, m|
	if key == "Enter" and !m.draft.trim().is_empty() {
		(Append([new_todo(m.next_id, m.draft.trim())]), { ..m, draft: "", next_id: m.next_id + 1 })
	} else {
		(Keep, m)
	}
).writes("draft next_id")
```

| Point | Rule |
|---|---|
| The function | Pure, runs one time, reads the whole model of its place |
| Its labels | `=list *` by default: the list by reports, and all other places. `.writes(...)` puts the other places for the `*` |
| The model it gives back | Has the list as it was; the edit is the only write of the list. This is a part of the labels promise (3.6), not a new one |
| Carrier | An `On` with a `With` function, which exists. No new `Attr` variant and no new field beside the labels |
| This is the Elm form | An action as data, used only for the structure of a list, where it pays |

Still static: the write labels of a handler. A keydown handler that adds a todo only on Enter has the labels `draft`, `todos` and `next_id` on every key. In roc-signals the handler gives its writes back, so a key that changes nothing wakes nothing. Section 8 has the row for this.

### 3.5 Replies, subscriptions and tasks (E2)

| Write | Today | Change |
|---|---|---|
| A subscription handler in a template (`<boink:every>` with statements) | all | its write labels, as for any handler |
| A reply or a task write of a handler under a named lens, in an item or in a component | all | the label of its zoom. `Ctx.zoom` already lifts the reply with the lens of the handler (signals doc 5.1); the host keeps the labels with the pending reply |
| A reply at the root, written in plain Roc | all | all: it is an opaque `s -> s` at the root type |

### 3.6 Checks

| Layer | Promise | Check host |
|---|---|---|
| L3 | Labels fit: the labels of a lens cover all that its `get` reads and its `over` writes, and the labels of `.writes(...)` cover all that the handler writes. So lenses whose parts overlap have labels that overlap. A library lens made with an opaque function of the whole model (`Lens.filtered`, whose `keep` gets the model) has no name until the user gives one that covers it: `.named("todos filter")` | After a refresh that skipped a hole by its labels, call the hole; a changed value is a broken promise line. This is the `verify` of M4 (`read set: ...`) [source: `engine.zig:1071`, `:1208`] |
| L3 | `on_shape` changes no kept item (as today, signals doc 4.7) | As today |
| L3 `on_edit` | The model it gives back has the list as it was (a case of "labels fit") | After the reports are applied, run the full keys call, compare the block list, and verify the items no report named |
| L4 | None | The same engine check as for `on_edit` |

The `quiet` and `focus_keyed` promises of signals doc 4.7 went away with their forms in W6 (section 5); the engine path of `focus_keyed` went in C1 (`docs/BOINK_CONSOLIDATE.md`). The fingerprint went in C2: an `each_with` that is not labelled (no pair scope, no set in its op) watches all, so every write refreshes all its items, and the check host has no fingerprint to compare. `Prop.quiet` (DVUI) stays until C4c, but changes nothing since C4b: the DVUI host has sets, so `compile.zig` clears the quiet bit there too.

Where this leaves soundness: a template cannot say a wrong label. Hand-written L3 can, at each `.named` and each `.writes`, and the check host sees it only on the paths the tests run. This is the class of promise that `focus_keyed` had until W6, now at more places. roc-signals has no such promise, because its lenses are generated. The guarantee of this design belongs to L4; section 8 has the row that would close the gap for L3.

### 3.7 Item writes: labels that change no list (W6)

Status: built in W6 (2026-11-24; section 7, W6 result). The text below is the design and the prototype's measurements; the result lists where the build differs: boink kept its automatic mode 2 for the view flavor until W7 removed both, an item's replies and task writes get a narrow form (`scope("@local", ...)`), and the fingerprint stays for an unlabelled `each_with`.

**The gap.** W6 removes the quiet mode (`Attr.quiet`, `.quiet()`, the promise of the `on_at` family, `MODE_QUIET`). A label can say *which* field a handler writes, but not that the write leaves a list as it is. The "+10" button in a row of `examples/stress_l3/app.roc` writes `n` of its own row. Its label `/rows.n` overlaps the read path `rows` of the keys of both lists of the rows (3.1: a prefix at a dot), so each refresh calls their keys holes and reconciles them. Quiet skipped those calls. On the 360 steps of `scripts/boink-ops-diff.mjs`, stress calls 2,032 holes with quiet, 2,060 with the hand label (18 steps wider, one keys call for each list of the rows on the page), and 2,112 with no label (W6 probe, `.tmp/w6/`).

**The form.** One more kind of path segment: `[]`, "an item of". `rows[].n` names field `n` in items of the list `rows`, and it says the list itself stays: its length, its order and every key. `rows[]` alone names whole items, and keeps the same promise. The form nests: `rows[].tags[].x` keeps `rows` and each row's `tags`. A label that starts with `[]` is relative to its scope, as a name is (3.1), and joins with no dot: `[].n` under `scope("/rows", ...)` is `rows[].n`. So an item view such as `row_body : View(Row)` does not need to know the name of its list.

```roc
el("button", [class("ten"), on_click_at(n_lens, |n| n + 10).writes("[].n")], [text("+10")])
```

Three forms were weighed:

| Candidate | For | Against | Verdict |
|---|---|---|---|
| **A. An item segment in the write label: `rows[].n`, relative `[].n`** | It is the quiet promise, made narrower: it applies to one list, not to every list, and nesting is part of the path. It moves 1:1 onto each quiet use. Read labels keep their rule that wider is never wrong (below). jq writes `.rows[].n` with the same meaning | It is a promise, like quiet, in L3 code: the key function is opaque, so only the check host can see a write of a key field | **Chosen** |
| B. The keys of a list read only their key fields (`rows.id`), so the plain label `rows.n` already misses them | No new write form. In boink it would be exact | L3 cannot know the fields an opaque key function reads, so each list needs a new key label. A key label narrower than its function would be a read label that is wrong, not only wide. Until every list has one, L3 gains nothing | Rejected for L3. A later refinement for boink (open questions) |
| C. A token that means "no list" for the whole write (`~`, a `quiet` label) | Simplest to parse | It is quiet under another name: global, not per list, and with no nesting | Rejected |

**Semantics in the path and overlap model** (`hostlib/engine/compile.zig`):

| Rule | How |
|---|---|
| As a place | `[]` is left out: `rows[].n` overlaps what `rows.n` overlaps (`overlaps` drops the item segments of both paths). So it wakes every hole, flag, switch key and watched hole whose read path is `rows`, `rows.n` or under `rows.n`, in or out of the items: a root hole that sums `n`, the switch key of a row (`n % 2`), an item text |
| The promise | For every *stored* each (the `=` mark of 3.3, W5) at item depth `d` whose keys read exactly the list before the `[]` number `d` of the path, the write is not a write of its keys (`keepsList(w, r, d)`). Depth is the count of item blocks above the each (the length of `ENV` in `reconcile`). `rows[].n` keeps `rows` at depth 0; `rows[].tags[].x` keeps `rows` at 0 and `rows.tags` at 1. W7 dropped the depth: the promise is that no list before a `[]` changes its structure, which holds wherever an each reads that list, so `keepsList(w, r)` and one `KDEPS` for all depths (narrower at depth 1 and past 3, never wrong) |
| Keys mask | `writeMask` gives `DEPS` as now. When a handler's write set has a path with `[]`, the host also makes `KDEPS[d]` for depths 0 to 3 (`keysMask`): `DEPS` less the read bits that the item paths keep at depth `d`, unless another path of the write wakes them. A stored each tests its keys against `KDEPS[d]`, every other slot against `DEPS`. Past depth 3, `DEPS`. With no item path, `KDEPS[d]` is `DEPS` and nothing changes |
| Same list, write from outside the items | A stored list whose keys miss `KDEPS` but whose read path is in `DEPS`, written by a handler outside its items (a root button writes `rows[].n` of every row): no keys call, and every item block is visited; each skips its holes by their read sets. Without this rule the `same_list` branch of `reconcile` returns at once (it assumed that keys that miss the write mean items that miss it), and the page goes stale |
| Same list, write from an item | Only the writer's item refreshes, by the origin rule (signals doc 4.6), as after quiet. In L3 an item handler gets only its item through its zoom, so it cannot write another item |

What it overlaps and what not, for the write `rows[].n`:

| Reader | Woken | Why |
|---|---|---|
| An item hole that reads `n` (`rows.n`) or the whole item (`rows`) | Yes | Overlap as `rows.n` |
| A root hole over the rows (`rows`), such as a sum or the "mode b N" count | Yes | Same. A count does not change, but the host cannot know that a hole reads only the length |
| The keys of `each`, `each_sel`, `each_with` over `rows` (stored) | No | The promise |
| The keys of an `each_computed` or `each_window` over `rows` (no stored mark): a filter or sort by `n` | Yes | Its keys read `rows`; the promise covers stored lists only |
| The keys of a stored list whose key function reads `n` (`\|r\| r.n.to_str()`) | No, and that is a broken promise | The check host reports it (below) |
| The keys of an inner stored list in a row, labelled `rows.tags` | No | No overlap at all |
| The keys of an inner stored list labelled only by the scope around it (`rows`, depth 1) | Yes | `rows` is kept at depth 0, not 1. A coarse read label stays wide, never wrong |
| `rows.tags`, `sel`, other fields | No | No overlap |

**Soundness and the check host.** The promise is the quiet promise, narrowed to the named list and its items: "this write changes no stored list at or above the `[]`: no length, no order, no key". `verify` needs no new walk: after a refresh that skipped anything (`DBG_SKIP`), it already calls the keys hole of every each and compares the keys and indexes with the blocks, and it calls every hole of the items that were not visited. One new reason, `.items`, takes the place of `.quiet`: a stored list whose keys `DEPS` woke but `KDEPS` did not, and whose keys or count changed, prints `broken promise: item label: the "click" handler, whose labels keep the list rows (rows[].n), changed it: ...`. A template states the form only where it is exact (below), so for L4 the check tests boink and is not a promise. A host without sets (TestHost, the dvui host) ignores labels: wider, never wrong.

**Migration of every quiet use** (`grep -rn 'quiet\|on_[a-z_]*_at'`, 2026-11-24). `on_at`, `on_input_at` and `on_click_at` stay as short forms of a handler through a lens, with mode 0; only their promise goes. On a host with sets, a handler's labels already decide what it wakes, so a quiet handler that is already labelled and writes no list loses nothing.

| Use | Today | After W6 | Cost on a sets host |
|---|---|---|---|
| `examples/stress_l3/app.roc` "+10" (item) | `on_click_at(n_lens, ...)`, quiet | `.writes("[].n")`, and `scope("[].tags", each(tags_lens, ...))` around the tags of a row, so their keys read `rows.tags` | As quiet: 2,032 (measured) |
| `examples/stress_l3/app.roc` note input (root) | `on_input_at(note_lens, ...).writes("note")` | `.writes("note")` stays | None: no list reads `note` |
| `examples/stress_l3/app.roc` "+tag", "+", "open" (items; not quiet today) | Full writes of `rows` | `.writes("[].tags [].tn")`, `.writes("[].n")`, `.writes("[].open")` | Narrower: 1,900 (measured) |
| `examples/blocks_l3/app.roc` "+10" (item) and note input (root) | `on_click_at`, `on_input_at`, no scopes | `scope("items", each(items_lens, ...))`; `.writes("[].n")` on "+10", `scope("[].tags", ...)` around the tags; `.writes("/note")` on the input | As quiet [inferred, not built]: `blocks_l3_test` QuietCalls should stay 9 (8 root holes, which read all, and the shown part). Without the scope the keys would read all and every item would refresh |
| `examples/copies_l3/app.roc` "at" (root) | `on_click_at(big_lens, bump)` | `.writes("big")`, scopes `groups`, `picks\|sel`, `extra` around the three lists | As quiet [inferred]. `copies_test` counts copies, not calls |
| `examples/hydrate_l3/app.roc`, `examples/svg_l3/app.roc` name input (root) | `on_input_at(name_lens, ...)` | `.writes("name")`, a scope around each list (`items`, `tags`, `points`) | As quiet [inferred]. Their tests count no hole calls |
| `examples/todomvc_l3/app.roc` draft input and filter links | `on_input_at`, `on_click_at` in `scope("draft")`, `scope("/filter")` | No change in the code but the promise: the scopes give `draft` and `filter`, which no stored list reads | None [inferred]: `l3-sets` TodoMVC stays 159. The todo list is computed from `filter`, so a filter click calls its keys, with or without quiet |
| `examples/shared_l3/app.roc` currency buttons | `on_click_at(currency, ...).writes("shared.currency")` | The same, mode 0 | None: the list keys read `products` |
| `examples/promises_l3/app.roc` "quiet" (a wrong promise on purpose) | `on_click_at(items_lens, append)`: quiet, but it adds an item | `on_click(\|m\| { ..m, items: m.items.append(...) }).writes("items[]")`: an item label, but it adds an item | `promises_test` expects the `item label` line in place of the `quiet handler` line |
| `tests/unit/TodoMvc.roc` (TestHost) | `on_input_at`, `on_click_at`; two cost expects count 11 holes | The same forms. TestHost has no sets, so the writes are full: the two cost expects go (they measure a mode that is gone), and `l3-sets` keeps the counts on the sets check host | - |
| `tests/unit/SharedTests.roc` (TestHost) | `on_click_at(tag, ...)`, "a quiet root write of the shared state refreshes all rows" | The same form, a full write; the expect holds as it is (`writes() == 3`) | - |
| `tests/unit/TestHostTests.roc` | Three expects of `on_input_at` (lines 90-117) and the `.quiet()` part of the gate expect (200-208) | The three go; the gate expect keeps `h` and `h3`. TestHost's `Quiet` write kind goes, `Shape` stays. `blocks_l3_test` on the sets check host takes over the "no keys call, no item" check | - |
| `packages/core/Template.roc` expects (`.quiet()` on ops) | Mode bits 2 and 6 | Bit 4 only, and the `.writes` expect | - |
| `on_select` (code 23: up and quiet) | Quiet by kind | Not a promise: `Select` writes only the selection, by construction in `Lift`. Under a pair scope its labels are the selection side and miss the keys. Without a pair (jsbench, copies) the engine keeps the old refresh for this code alone (`Write.select`, today's `.quiet` path), so jsbench's select is unchanged | None |
| DVUI (frozen): `Prop.quiet`, `.quiet()` in `examples/dvui/` and `tests/unit/dvui/` | Core `Attr.quiet` sets mode bit 2; the dvui host had no sets (it has since C4b, `docs/BOINK_CONSOLIDATE.md`) | `Attr.quiet` stays in core, undocumented and not in `Html`, for `Prop.quiet` only. The engine honours bit 2 only on a host without sets (`compile.zig` clears it in a handler's mode when `sets` is on, except for code 23). The dvui host and its apps build and refresh as now, and no dvui file changes. Since C4b the DVUI host has sets, so bit 2 is cleared there too and `Prop.quiet` changes nothing. C4c removed `Attr.quiet`, `Prop.quiet` and every `.quiet()`; the engine now clears bit 2 without bit 1 on every host | None |

**boink.** In boink's 5.6 table the automatic mode 2 goes. A root handler that writes no `{#each}` source and no key field gets mode 0 with its masks; its masks already miss every keys read set, so on a sets host it is what quiet was. `|quiet` is accepted for one release with the warning "QUIET IS GONE: the labels say what the handler writes" and is then an error. The component `modes` mask loses bit 2 (7 becomes 5). New: a write through an item binding, `t.f = e` or `t = { ..t, f: e }` in `{#each xs as t (key)}`, where `xs` is stored (the `=` mark of W5) and `f` is not a key field (`key_fields`), gets the label `xs[].f`. For a nested list it is `xs[].ys[].f`. These are write names in the template's label table, beside the read path `xs.f`. That costs one table entry for each, and the 64 limit of the table holds. A write of a key field, of the whole item with no `..t`, or through a derived list keeps the plain path. So boink states the form only where it is exact. The key fields are those of every stored each of the module, not only of the writer's each (IL1): when a stored each over the same list has a key that reads the written path (`{#each todos as o (o.title)}`, `(Str.concat(o.id.to_str(), o.title))`, or a function of the whole item, `(title_of(o))`), the write `t.title = ..` in an item of another each keeps the plain path `todos.title`, so that each's keys are called. Before IL1 the label `todos[].title` kept that each's keys, and the check host reported `broken promise: item label: ... a key of an each changed`. This holds for a writer in a nested each, in a snippet (also through a snippet parameter) and in a component whose state is the item, and for a keyed each in a snippet. The cost is only for a write of a path that another each reads in its key: it calls that each's keys. The same holds for the edit reports of 3.4 at the root: the host applies an `update` report with no keys call, so `xs = xs.update(i, |t| { ..t, f: e })` reports only when no stored each over `xs` reads `f` in its key or has a key of the whole item, and `xs = xs.set(i, x)`, or an `update` with another function, reports only when no stored each shows `xs`. Otherwise the statement is a plain write and the keys are called. Before IL1, `ka = ka.update(1, |t| { ..t, title: "U" })` with `{#each ka as o (o.title)}` left the key `B` in place of `U`.

**Expected and measured effect** (prototype, `.tmp/w6q/`: `compile.zig` and `engine.zig` copied from HEAD and changed; the hosts built from the copy; the stress steps of `scripts/boink-ops-diff.mjs` with a DOM-only diff driver, against `examples/stress_l3/app.roc` with quiet on the same base host):

| Build | Hole calls on the 360 steps | Steps wider than quiet |
|---|---|---|
| `examples/stress_l3/app.roc` (quiet), HEAD engine | 2,032 | - |
| `examples/stress_l3/app.roc` (quiet), prototype engine | 2,032 | 0 (no change for apps without item labels) |
| W6 probe, hand label `/rows.n` (either engine) | 2,060 | 18 |
| `.writes("[].n")` on "+10", `scope("/rows.tags")` on the tags | 2,032 | 0 |
| also `[]` labels on "+tag", "+", "open" | 1,900 | 0 |

The reasoning, from the code: on a "+10" click from row `r`, the label gives the write set `{rows[].n}`. `DEPS` holds the read bits of `rows` and `rows.n`. `KDEPS[0]` lacks the bit of `rows`, because `keepsList("rows[].n", "rows", 0)` holds. Both lists of the rows are stored eaches at depth 0 whose keys read `rows`, so `same_list` holds for both, as `WRITE == .quiet` did. `hot` is `r` in both (the origin step is matched by key), so only row `r` refreshes in each, and its holes that read `rows` run in both builds. The tags list of row `r` reads `rows.tags`, which misses `rows.n`, so its keys are not called; quiet did not visit them either. So every hole call is the same as under quiet. With `/rows.n`, the two keys calls come back (one for each list on the page), and so do the 28 calls.

On the check host (sets, the `ops` flavor) `tests/e2e/stress_l3_test.roc` passes with the prototype: on HEAD's stress, and on both item-label variants (400 random clicks with no broken promise, the leak cycles, the render law). The allocation line `stress.inc` is 136 in the variant with "+10" only and 135 in the variant with all four labels, against the limit of 134. HEAD's engine with the probe's stress also gives 136, so the +2 comes from the extra `scope("/rows.tags")` that the branch compiles, not from the engine: W6 raises that limit or finds the allocations. A mutant whose "+10" also renames the row (`.writes("[].n [].id")`) fails `stress_l3_test` at its first fuzz step: `broken promise: read set: after the "click" handler, ... the item count of an each changed from "4" to "4"`. The keys changed and the count did not; the prototype prints the old reason `.deps` and the shared "item count" text. Step 2's `.items` reason, with a "keys" text for this case, is what makes that line clear.

Size: the prototype adds 1,211 bytes to stress at `--opt=size` on release-ops (149,580 -> 150,791). It is unshrunk: `overlaps` copies each path into a stack buffer to drop `[]`, where a loop that skips the segment in place would do. Only hosts with sets pay it, and W6 removes code (the quiet test in `reconcile`, `verify` and `runActs`, TestHost's `Quiet`, the fingerprint).

**Steps, and the test that fails without each:**

| Step | Work | Fails without it |
|---|---|---|
| 1 | `compile.zig`: `[]` in `overlaps`; `inScope` and the scope join accept `[` as a boundary; `keepsList`, `hasItems`, `keysMask`. Clear `MODE_QUIET` in a handler's mode when `sets` is on, except for code 23 | Unit tests: `rows[].n` overlaps `rows`, `rows.n`, `rows.n.x`, and not `rows.tags` or `sel`; `keepsList` at depths 0 and 1 (`rows[].tags[].x`); `.writes("[].n")` under `scope("rows")` resolves to the path `rows[].n`; a quiet handler with labels has mode 0 on a sets compiler and mode 2 without sets |
| 2 | `engine.zig`: `WPATHS`, `KDEPS`, the test of a stored each against `KDEPS[depth]`; the visit of all items for an item write from outside the items; the reason `.items` in `verify`; `Write.quiet` kept for a host without sets and for code 23 (`Write.select`) | `scripts/l3-sets.sh` with the migrated stress: the limit 2,032, and the diff driver's "no step wider" (2,060 and 18 wider steps without `KDEPS`). A new root button in `examples/scopes_l3/app.roc` (or `edits.roc`), "+1 to every row" with `.writes("rows[].n")`, on the check host: every row shows the new value and no promise breaks (without the visit, `reconcile` returns at the `same_list` branch and the check reports a stale item hole) |
| 3 | `Html`, `Attr`, `Lift`, TestHost: `.quiet()` out of `Html` and its docs, `on_at` with mode 0, TestHost without `Quiet`; the migrations of the table | `blocks_l3_test` QuietCalls 9 on the sets check host (wider without the scopes and labels); `promises_test` with the `item label` line; `copies_test` unchanged |
| 4 | boink: no automatic mode 2, `\|quiet` warns, `xs[].f` for item writes, component modes 5 | Golden `tests/boink/edits` (its `\|quiet` handler) and a new golden with an item write, a key field write (plain path) and a derived list (plain path); `boink explain` shows `todos[].done`; the template stress diff of `scripts/boink-ops-diff.sh` no wider than 4,055 |
| 5 | The rows of this doc: 3.3 (quiet), 3.6, section 5, the W6 row of section 7; the signals doc 8.1 (E9) | - |

**Open questions:**

| Question | Note |
|---|---|
| The spelling `[]` or `*` (`rows.*.n`) | `[]` reads as "an item of" and cannot be confused with the handler token `*` (3.1); `*.n` would start like that token |
| A reply or task write of an item handler gets the labels of its zoom (`rows`), not `rows[]` | A reply through the item zoom could still write the key field, so it keeps the full label. A reply form with an item label would need its own promise |
| `each_computed` and `each_window` stay woken by every item write of their source | With form B in boink (key and filter fields as read paths), a filter that does not read `n` would miss `rows[].n`. Later, for boink only |
| Depth: `KDEPS` has 4 entries | Deeper stored lists fall back to `DEPS` (wider). No app in the tree nests stored lists past depth 1 |
| A dead item label: `[]` on a path that no stored each shows | The check host could print it with the "all" report at mount |
| The 2 allocations of `stress.inc` that the tags scope adds when a branch compiles | Find them in `joinScope` and `pathSet`, or raise the limit to 136 |

### 3.8 `boink check` of L3 labels (L1)

Step L1 of `docs/BOINK_CONSOLIDATE.md` (2026-11-26). `boink check app.roc` reads the labels of hand-written L3 before it runs roc: each word of a `scope("...", view)` (`Html.scope`, `Dvui.scope`) and of a `.writes("...")` must name a path of the app's `Model`. The code is `zig/boink/src/labels.zig`. The paths come from `typewalk.zig` (the script scan, shared with the language server).

The paths:

| Type text | Paths |
|---|---|
| A record `{ a : T, b ?: U, c : V ?? d }` | `a`, `b`, `c` (optional and default fields by their names) |
| `List(T)` | the list, its items `xs[]`, and the paths of `T` under `xs[]` |
| An alias: in the app, in a sibling module (`Auth.State`, also in a type block `Auth :: [].{ State : ... }`), in a package module (`core.Mod`, the path from the app header), exposed by an import | the paths of its body |
| `Str`, `Bool`, a number | a path with no fields |
| A nominal or opaque type (`:=`, `::`), a tag union, a type variable, a tuple, a function, `Dict` and the other builtins, a type or module it cannot find | a leaf it does not open |

The labels:

| Rule | As in |
|---|---|
| A label of a list field names its items too: `rows.n` is `rows[].n`; `[]` must follow a list | 3.7 |
| `/x` is from the root; `/` alone is the root | 3.1 |
| Any other word is under the scope around it: joined to each scope label (`[].n` joins with no dot), or as it is when it names a scope label or a path under one | 3.1, `compile.zig` `underScope`, `scopeText` |
| `a\|b` is a pair; `@local` and `@shared` are its sides; `@shared` with no pair is the field `shared` | 3.1 |
| `=x` is checked as `x`; `*`, `=` and `@local` name no new path | 3.1, 3.3 |
| The branches of a `switch`, a settled `await` part and a `View.computed` child take the names of the scopes around their slot, but at their root the empty label is all (they compile alone; LC1, `compile.zig` `context`, `SEED`) | 3.2 |

The scope of a label is found in the source, with no type check:

| Place | Scope |
|---|---|
| The provided `view` | the root |
| A label in a definition | the label scopes around it in the definition, after the scope at each place that uses the definition (`each(lens, key, item)`, `Counter.view` of a local module, `Mod.view` of a type block) |
| A call `f(v)` of `f = \|..., x\| scope("lit", x)` | the scope `lit` around `v` |
| A call of another function that makes a scope or a switch | not followed |

The definitions that the check reads (L1b, 2026-11-26):

| Definition | Where | A use that names it |
|---|---|---|
| `name = ...` at column 0 | the top level of the app or of a local module | `name` in the same file; `Mod.name` from a file that imports `Mod` |
| `name = ...` at the indent of a type block (`Mod :: [].{` or `Mod := [...].{`, to `}` at column 0), as in `examples/biglist_l3/BigList.roc` | a type block of the app or of a local module | `name` in the same type block (a definition of the block first, then one at the top level); `Mod.name` in the same file; `Mod.name` from a file that imports `Mod` (the block that has the name of the file) |
| A definition in a type block inside a type block | not read | none |

A definition in a type block ends at the next line at the indent of the block that starts a name, or at the next line at a smaller indent (the `}` of the block). A definition at the top level ends at the next line at column 0 that starts a name.

Verdicts:

| Case | Verdict |
|---|---|
| One of the joined paths is a path of the model | passes |
| No joined path is a path: a field that is not there (with "Did you mean"), `[]` on a path that is not a list, a field of a scalar | `UNKNOWN LABEL`, an error at the word in the label. The check stops before roc, exit 1 |
| Under a leaf the scan does not open; a label that is not a string literal; a scope it does not know (a definition no place uses, a scope label that does not check); in a call it does not follow | `NOT CHECKED`, a note (the `○` form). roc runs |
| A definition with more than one place | each place is checked; the label passes if one place gives a path |

The path set is behind one function, `typewalk.modelPaths`. Another source, such as a `roc glue` run (section 13 of `docs/BOINK_CONSOLIDATE.md`), can give the same `Paths` in its place.

### 3.9 `boink check` of L3 lenses and handler writes (L2)

Step L2 of `docs/BOINK_CONSOLIDATE.md` (2026-11-26). `boink check app.roc` also reads two common shapes of hand-written L3, with no type check. The code is in `zig/boink/src/labels.zig`, after the label check of 3.8. It uses the same label scopes (3.8) and the same path set (`typewalk.modelPaths`). Only `check` runs it. There is no new syntax, and boink makes no lenses or scopes for L3.

The shapes:

| Shape | What boink reads | Rule |
|---|---|---|
| `Lens.new(\|m\| m.a.b, \|m, f\| { ..m, a: { ..m.a, b: f(m.a.b) } })` | the getter path; the fields that the modifier writes; the value it gives `f` | The modifier writes only the getter path, and gives `f` the getter path |
| A use of a lens: a definition `x = Lens.new(...)`, or `Lens.new(...)` in the view | the lens path; the label scope at the use (or the `.writes(...)` of the handler call that holds it) | The lens path is under the labels |
| A handler call `on_x(..., \|v, m\| { ..m, f: ... }, ...)`, with an optional `.writes("...")` in the chain of calls after it | the fields that the record updates of a parameter write (`{ ..m, a: { ..m.a, b: x } }` writes `a.b`) | Each written field is under the `.writes(...)` labels; with no `.writes(...)`, under the label scope around the handler |

The forms of a lens that boink reads:

| Part | Forms |
|---|---|
| Getter | `\|m\| m` (the identity), `\|m\| m.a.b` |
| Modifier | `\|m, f\| f(m)` (the identity), `\|m, f\| { ..m, a: f(m.a) }`, nested updates `{ ..m, a: { ..m.a, b: f(m.a.b) } }`, a whole new record `{ a: f(m.a) }` (a field `b: m.b` there is a copy) |

The place of a lens use or a write:

| Case | Place |
|---|---|
| A definition in a type block | as a definition at the top level: the place of each use (3.8, L1b) |
| A lens use | an argument at a view place: not in the body of a function, not a part of `compose` (`x.compose(y)`: the path of the whole is not the path of a part) |
| A record update | of a parameter of a function that is a direct argument of the handler call; not in a function inside it that binds the same name; an update inside another update is not read again |
| The labels | the label scope at the place (3.8), or the words of `.writes("...")` as in 3.8: `/x`, `=x`, `@local`, `@shared`; `*` and `/` are all paths |

The part at the place (the model, an item, a pair) is not known. The rule for a path `p` (a lens path or a written path):

| Step | Rule |
|---|---|
| 1 | Find each path of the model whose field names end with `p` (`rows[].n` ends with `n`). A leaf that boink does not open (3.8) also counts when its names end with the start of `p` |
| 2 | In a pair scope (`a\|b`), `local.x` is `x` under the side `a`, and `shared.x` is `x` under the side `b` |
| 3 | The path passes when one of these paths is a label or under a label |

Verdicts:

| Case | Verdict |
|---|---|
| The getter and the modifier name different fields, or the modifier gives `f` another path | `LENS MISMATCH`, an error at the field of the modifier |
| No path of step 1 is under the labels | `LENS OUTSIDE SCOPE`, `LENS OUTSIDE LABELS`, `WRITE OUTSIDE SCOPE` or `WRITE OUTSIDE LABELS`, an error at the lens or at the written field. The check stops before roc, exit 1 |
| A lens of another form; a record update that it cannot read | `NOT CHECKED`, a note |
| A scope that it does not know (no use from the view, a call of a function that makes a scope it does not follow) | `NOT CHECKED`, a note |
| No path of the model ends with `p` (a part that it cannot find) | `NOT CHECKED`, a note |
| A whole value of a path whose parts the labels name (`{ ..m, rows: m.rows.map(...) }` with `.writes("rows[].n")`, 3.7) | `NOT CHECKED`, a note: boink cannot tell which parts change |
| A label word that the label check (3.8) does not pass | no L2 verdict (3.8 gives the message) |
| A handler that calls a function (`on_click(add)`, `\|m\| add(m)`) | not read, no note: it is not one of the shapes |
| A definition with more than one place | as in 3.8: the best verdict of its places |

Limits:

| Limit | Effect |
|---|---|
| The rule of step 1 does not know the part | A wrong write can pass when another path ends with the same names (a root `title` in a scope `todos`, where `todos[].title` exists). It gives no false error |
| A `Lens.new` in a package is not read | `Html.Sel.lens`, `Lens.shared` and others are not checked |

## 4. Layers

The layer map of the layers doc (4.1) stays.

| Layer | Change |
|---|---|
| L1 runtime (`hostlib/engine`, hosts) | Resolve and intern labels, compute overlaps; label scopes and tables (op 7, `n` 1 and 2); the `=` marks; a range for keys calls; drop self; edit reports (`say!` kind 10) in `reconcile`; labels kept with a pending reply; the "all" report. The sets option, which only the web host has today (`build.zig:85-96`), in the desktop and dvui hosts too |
| L2a core IR | No new variant and no new op field. `Attr.On` gets one field, its write labels. `Template.Op.b` holds masks or names; a handler op's `n` 1 is drop self. `Ctx.say!` gets kind 10 |
| L2b lifting (`Lens`, `Lift`) | `Lens` gets a name (a `Str`, "" for none) and `named`; `with_shared` gives the pair of the names of its lenses; `filtered` drops the name. `focus` of a named lens wraps its view in a label scope; `each`, `each_sel` and `each_with` put their labels in the each op and read a range in their keys hole; `Ctx.zoom` passes the label to replies |
| L3 `Html` | `on_edit` and `Edit`, `.writes(...)`. The forms of section 5 become aliases, then go |
| L4 boink | A label table for each template; masks over paths at their known depth, with the fields a lambda literal reads; the place of a component or plain view; subscription labels; `=` marks; statements with reports; `boink explain`. No `EachBy` fingerprint |

## 5. What goes away

The audit of the forms is done [source: `packages/core/Lift.roc`, `packages/html/Html.roc`, `packages/core/Lens.roc`]. Two facts decide it:

| Fact | Result |
|---|---|
| `focus_with(local, sh, view)` is `focus(Lens.with_shared(local, sh), view)` | It is a lens, not a view form. The lens carries a pair of labels |
| An item of an `each_with` reads its item and the shared state, and its handler is an opaque function of both. The fingerprint exists to find out, after the write, if the handler changed the shared state | The item handler says it before the write: `Lens.local({})` and `Lens.shared({})`, which the library gives for a `Shared` part, have the names `@local` and `@shared` |

| Form | Verdict | Becomes |
|---|---|---|
| `focus_keyed(key, lens, view)` | Gone (W6) | `scope(labels, focus(lens, view))` |
| `.quiet()`, and the quiet promise of `on_at` | Gone (W6; `on_at`, `on_input_at`, `on_click_at` removed too) | `.writes(labels)`; an item field `.writes("[].f")` (3.7) |
| boink's inferred mode 2, `\|quiet`, and the template's view flavor | Gone (W7, boink 0.14.0; `\|quiet` is the error "QUIET IS GONE") | The template's read and write sets: a template app is built on its op list (`ops`, `release-ops`) by default |
| The quiet bit on a host with sets | Gone (W7): only `on_select` (code 23, up and quiet) keeps it, as the select refresh | Labels. The DVUI host kept the bit for `Prop.quiet` until C4b gave it sets; C4c removed `Prop.quiet` and `Attr.quiet`, and the engine clears bit 2 without bit 1 on every host (`selectMode`) |
| `focus_with`, `focus_shared` | Gone (W6) | `focus(local.with_shared(sh), view)`. The scope has a pair: `local\|shared` |
| `each_shared(lens, key, item)` | Gone (W6, also from `Lift`) | `scope("xs\|shared", each_with(lens, key, Lens.shared({}), item))` |
| `each_with_eq`, `each_shared_eq` | Left `Html` (W6) | `each_with` needs no gate after a labelled write. `Lift.each_with_eq` stays while the DVUI gate engine stays (C4d, C4f) |
| The `EachBy` fingerprint (E7) | Not called for a labelled `each_with` on a host with sets (W4); gone for an unlabelled one too (C2) | Labels. An unlabelled `each_with` (an L3 `each_with` with no pair scope) watches all, so every write refreshes all its items; a template's `{#each}` has its set in its op (W7), and its watched hole is `""` (boink 0.14.1) |

Stay:

| Form | Why |
|---|---|
| `each_with` | The item type differs (`Shared(a, b)`, not `a`), so it cannot be `each` with another lens |
| `focus_policy` | It is `focus` of a lens whose `over` runs the policy, but that lens is not given to the user: it breaks the lens laws (`packages/core/Lens.roc:7-12`), Its scope has no name, so what is under it has the label of the scope around: wide, never wrong |
| `each_policy` | Its zoom is its own: an effectful handler reads its item in place, and the policy gets the key of the writer. Its item handlers have the label of the scope around (the `up_all` of today), and its gate stays: for an opaque `s -> s` over the list a compare is the only way. Left `Html` in C3 (`docs/BOINK_CONSOLIDATE.md`); `Lift.each_policy` and `Dvui.each_policy` stay |
| `each_eq`, `focus_eq`, `memo` | Left `Html` in C3 (the workaround for root replies is in the `Html.scope` docs). `Lift` keeps them for `Dvui` (`Dvui.each`, `Dvui.focus`, `Dvui.memo`): gates are DVUI only; the desktop engine builds without them by default (`BOINK_ENGINE_GATES`) |
| `each_sel` | A selection wakes two items, finer than a label of the selection field |
| `on_shape`, `remove_if` | The shape mode, and drop self |
| `on_list`, `each_computed`, `each_window`, `focus_try` | Not about what a write touched |

How a write in a `Shared` part refreshes:

| Handler in the item | Write labels | Refresh |
|---|---|---|
| `on_at(Lens.local({}), ...)`, or any handler under `focus(Lens.local({}), ...)` | The item | The writer's row, as in an `each` |
| `on_at(Lens.shared({}), ...)` | The shared state | Every hole that reads it, in every list and scope |
| A plain handler on the whole part | Both | The same as a write of the shared state. Sound, but wider than today, where the fingerprint finds that the shared state is the same |

Three cases get wider when the old forms go. The "all" report of the check host has a line for each, and W6 has a gate on them:

| Case | Today | After |
|---|---|---|
| `on_at` with a lens that has no name, at the root | Quiet: 11 holes in TodoMVC | "all": 412 holes (signals doc 7.1) |
| `each_with` whose shared lens has no name | The fingerprint finds no change | Every write refreshes every item |
| A plain handler on a `Shared` part | The fingerprint finds no change | All readers of the shared state |

Count: `Html` goes from 10 forms of `each` to 7 and from 7 forms of `focus` to 4, and loses 3 promises (quiet, `focus_keyed`, the fingerprint rule). The library gains `Lens.named` and `on_edit`, and `.writes(...)` takes the place of `.quiet()`.

Condition: the fingerprint, the quiet mode and the `focus_keyed` rule are what a host without sets has. They go only when every host is built with sets, so W6 started with that decision (1,458 bytes of host code at boink doc 5.11; after W6 step 1 the sets cost +6.8 to +7.6 KB per app, section 7). Done in W6: every web host has sets; a test-only release host without them (`targets/nosets-release/`, flavor `release-nosets`) is the baseline of the ops diffs. DVUI got sets in C4b (`docs/BOINK_CONSOLIDATE.md`). The fingerprint went in C2, the `focus_keyed` engine path in C1; DVUI's `Prop.quiet` changes nothing since C4b (sets clear the quiet bit) and goes in C4c.

## 6. Effect on the limits

| Row | After this phase |
|---|---|
| E1 conservative sets | Finer: paths, not root fields, and the fields a lambda literal reads. A call of a `<script>` function reads what the function reads of its argument (since DS1, TEMPLATES_DESIGN 5.5); a call of another function reads the whole path of its argument |
| E2 code with no write set | L3 handlers with a named lens or `.writes(...)`, subscriptions, and replies under a lens or scope have one. Root replies in plain Roc stay "all" |
| E3 root write to some rows | An `update` report: only the named rows refresh, with no gate and no copy. A `map` with an opaque function stays O(n) |
| E4 derived values from nothing | Stays, but runs only after a write to a path it reads |
| E5 keys on each list refresh | Gone for reported edits and drop self on a stored list. Stays for sorts, whole new lists, replies, and every computed list: the TodoMVC list is `todos.keep_if(...)`, so it keeps its keys call |
| E7 fingerprint | Gone (C2): a write that reaches an `each_with` refreshes all its items; labels keep the write narrow |
| E9 modes are promises | Templates: none. L3: labels fit, and `on_shape`; both checked, in the check host only |
| E6, E10, E11 | Not in this phase |
| E8 | Done (`ecdc97f`) |
| D1 to D6 (desktop) | Not in this phase. D1 and D2 are done in the perf pass (`docs/gpu/blitz-design.md` 12, Perf pass). This phase touches the desktop host in three places: the sets option (W1), `say!` kind 10 (W5), and the gate default (W6) |

## 7. Steps

Each step: a probe or a measurement first, a test that fails without it, and the signals doc (8.1) updated.

| Step | Work | Gate |
|---|---|---|
| W0 | Probe by hand: the L3 TodoMVC and stress with labels written into the ops, on the sets host of M4, with their views put under a `focus` of a named lens where the view allows. Measure the size of a `Str` field in `Attr.On` (3.1) | Hole calls fall by 10 % or more; no broken promise in the browser suites. Under 10 %: L3 gets no labels, and W2 is only `.writes(...)`. The field over 300 bytes: the event name carrier |
| W1 | The token grammar; the label table (op 7, `n` 2); `compile.zig` resolves, interns and computes overlaps, and makes a handler's mask again when read paths were added; boink writes a table of root fields (the sets of today); the sets option in the desktop and dvui hosts | `scripts/boink-ops-diff.sh`: the same ops plus one table op; each of the three template apps within 300 bytes; the count of read paths of stress under 64; a test with a `switch` branch that brings a new read path after the handler was compiled |
| W2 | `Lens.named`; label scopes; the labels field of `On`, `.writes(...)`; replies keep the label of their zoom; the "all" report | The hole counts W0 measured; `copies_test` unchanged; a mutant with wrong names fails; on a host without sets, scopes `settings` and `settings.theme` side by side both refresh |
| W3 | boink: paths at their known depth; a lambda literal given to a list function reads the item fields it names (`todos.all(\|t\| t.done)` reads `todos.done`); components and plain views at their place; subscription labels; `boink explain` | Typing in a todo's edit field does not call the toggle-all hole or the "clear completed" `{#if}`. `left(model)` is still called: it is a named function. Goldens `m2`, `m3` |
| W4 | The `=` marks; a range for keys calls; drop self; `EachBy` and the fingerprint out of boink. L3 on the same engine path: pair scopes, `@local` and `@shared`, `each_with` as a plain each | jsbench remove row, L3 and template: no keys call (`jsbench_l3_test` counts); a `remove_if` whose test is false frees nothing; `shared_l3_test` and `SharedTests` pass with no fingerprint call on a sets host; `packages/ui/Ui.roc` and the ticker with `on_at(Lens.local({}), ...)` call no more holes than today |
| W5 | Edit reports: `say!` kind 10 in the hosts; boink statements with reports; L3 `on_edit` | jsbench append, swap and "update every 10th row", in L3 with `on_edit` and in the template with its handlers as statements: no keys call, hole calls only for the named rows. A report under an `if` that does not run changes nothing. The stress fuzz under the check host. The size of one `on_edit` in the L3 jsbench |
| W6 | Decide sets as the default of every host; then remove the forms of section 5 (aliases for one release); update the docs and the dvui and desktop apps; decide the desktop gate default by measuring with gates off | All suites; a shorter `Html` export list; no app larger; in every example and in `Ui.roc`, no handler and no `each_with` that is wider than before (the three cases of section 5) |
| W7 | The user's W6 follow-ups (2026-11-24): the op list is the default (and only) build of a template app, and quiet goes entirely (boink's mode 2, `\|quiet`, the engine's quiet bit with sets but `on_select`'s); a task or reply started by a subscription writes the subscription's set (taken back by EF0: it writes the label scope, see the result); then a shrink pass for W6's growth | `outer_test` and `parts_test` hole calls at the ops numbers or lower; `scripts/boink-e2e.sh` passes; goldens at boink 0.14.0; no template app larger than its ops build at 788231a; every app at or below its size at 2faaf36 (release, `--opt=size`), or the rest explained; hole calls and allocations unchanged or lower |

W0 result (2026-11-22, `experiments/w0-labels/`, its README has the tables): the L3 TodoMVC and stress with the labels a named-lens view would give, written by hand as M4 masks, on the sets host. TodoMVC: 218 -> 167 hole calls over the 12 steps of `scripts/boink-ops-diff.mjs` (-23 %), an add 16 -> 13. Stress: 5,706 -> 3,498 over its 363 steps (-39 %). Same DOM and counters after each step; the 15 TodoMVC tests and `stress_l3_test.roc` pass on the check host with sets, and one wrong label fails `stress_l3_test` with a broken promise. Left at all: the TodoMVC `switch` on the filter (its branches read the whole model) and the stress mode branch, and subscriptions. The `Str` field in `Attr.On`: +1,872 bytes (TodoMVC), +1,776 (stress), +252 (jsbench) at `--opt=size`. So L3 gets labels, and they travel in the event name (3.1).

W1 result (2026-11-22): built as in 3.1, with two changes from the text above. A write keeps its path set and gets its mask at each write (Late templates). Op 7 with any `n` other than 0 is no `focus_keyed` scope: `n` 2 is the table, and a label scope (`n` 1, or a kind the host does not know) is a plain scope whose sets are all until W2 joins scope labels (the desktop's `tests/blitz/sets/labels.roc` found that every op 7 was a `focus_keyed` scope). boink 0.9.0 puts the table (`boink_labels`, the root fields) around the root of each template, branch and task lists too; a component gets none (its sets are all). Gates: `scripts/boink-ops-diff.sh` gives the hole calls of M4 (TodoMVC 200 -> 149, jsbench 12,027 -> 12,020, stress 6,202 -> 4,071) with the same DOM; the read paths of stress are its 8 root fields (boink writes no names yet); the unit tests in `hostlib/engine/compile_html_test.zig` include a branch that brings a read path after the handler was compiled, overlap at a dot, a label scope, and more than 63 paths. **The size gate is missed**: +1,388 bytes (TodoMVC, jsbench) and +1,599 (stress) at `--opt=size` on release-ops, against 300. It is the host code that resolves tokens and interns paths (about 1.5 KB of wasm after shrinking it from 3.3 KB: a plain tokenizer, one function for read and write paths, the overlap work at write time, no error unions in the walk). Only the hosts with sets pay it; the release hosts without sets are unchanged. Accepted by the user on 2026-11-22: W2 and W3 need the host interning anyway (names from L3, paths at depth, components placed by a lens).

W2 result (2026-11-22): built with three changes from the text above, all in L3's surface. (1) **No `Lens.named`.** A probe put a `name : Str` in `Lens` and a label scope in `focus`: +14,942 bytes in the L3 TodoMVC and +23,557 in stress at `--opt=size`, with no lens named (every lens and every closure that holds one carries the string). The user chose a scope that wraps any part of a view: `Html.scope(labels, view)` (`Lift.scope`, a `Keyed` whose key is byte 1 then the labels, so it has no code of its own), and `.writes(labels)` on a handler (`Attr.writes`, the labels after the event name). (2) **Root paths.** In a root view, relative labels cannot say "this input writes `draft`, and its Enter handler also writes `todos`" (in `scope("draft")`, `todos` means `draft.todos`). A label that starts with `/` is a path from the root, in any scope; a label that names a label of its scope (or a path under one) stays as it is. (3) **The pair of 3.1 for `each_sel`.** `scope("rows|sel", each_sel(...))`: the keys of the each read `rows`, its selection `sel`, a select handler writes `sel`, an `on_list` writes `rows`, all else reads both; an each further inside leaves the pair. A switch branch compiles alone, so the scope around a switch covers its key only: a branch says what it reads in its own scopes. Also built: `compile.zig` gives the hosts the event without its labels (`Handler.name`; web, dvui, TestHost; the desktop is told); a write wakes the holes with no labels too (`writeMask` sets their bit, a fix to W1, where a labelled write skipped them); a reply or task write has the labels of the scope around its handler, its zoom, as 3.5 says (web host, `Handler.reply`, `Reply.deps`; outside a scope, all). A first version gave it the handler's write set: the boink stress template broke its promises on the check host, because a template's write set covers the handler's statements and not its replies. The host keeps the write set (paths) with the pending reply and makes the mask when the reply is applied, so a read path that a branch brought between the handler and its reply is woken (found by the desktop session after 412db89; `examples/scopes_l3/app.roc` and `tests/e2e/scopes_l3_test.roc` fail with the mask made at the handler); the "all" report (`stat_all`, one `labels NAME: ...` line from `add_test`, `stress_l3_test`, `jsbench_l3_test`, `outer_test`). Gates: the L3 TodoMVC and stress labelled with scopes (`examples/todomvc_l3/app.roc`, `examples/stress_l3/app.roc`, which now expose `ops` for the sets flavors; free in the release build) give, against the same apps on the release host, TodoMVC 218 -> 159 hole calls (W0 by hand: 167) and stress 5,706 -> 3,440 (W0 on the W1 engine: 3,486), the same DOM and counters after each step; on the check host with sets the 15 TodoMVC tests and `stress_l3_test` pass (the add calls 12 holes there, 16 without sets); a mutant (the pick button labelled `/rows`, not `/sel`) fails `stress_l3_test` with "broken promise: read set"; `copies_test` and the allocation limits pass unchanged; on a host without sets, scopes `settings` and `settings.theme` side by side both refresh (`packages/html/Html.roc` expect, which fails without the TestHost rule). `scripts/l3-sets.sh` (CI step `l3-sets`) runs these gates on every CI run: the hole calls against release with a limit for each app, and the TodoMVC suite, `stress_l3_test` and `scopes_l3_test` on the check host with sets (allocation limits `l3-sets-*`). Its effect clicks in the stress steps of `scripts/boink-ops-diff.mjs` are now one step: a snapshot between them could see a reply on one page and not the other (about one run in five). On those steps stress is 5,664 -> 3,416 (its limit there), and the template stress of `scripts/boink-ops-diff.sh` 6,154 -> 4,055 (W1 measured 6,202 -> 4,071 on the old steps). Size at `--opt=size`, release host: +492 bytes of host code for every app (the event split; the pair and scope code is only in hosts with sets), so jsbench, with no scope, +624; the labelled TodoMVC +1,075 and stress +2,547 over the start of W2. Not built: labels for `on_at` from a lens (no name to take), and the place in the view of each "all" hole in the report (it gives counts).

W3 result (2026-11-22, boink 0.10.0): built as in the row, in `zig/boink/src/gen.zig`. (1) **Paths at depth**: a bit of the label table is a path in order of first use (`pathBit`, 64 at most; past that the root field's bit, or all); an item's place is its list's path and the item's field chain (`todo.draft` in `{#each todos as todo}` is `todos.draft`; all items are one path); a binding keeps the field chain of each of its uses. (2) **Lambda literals**: `xs.f(|t| ...)` with `f` an item function reads `xs.a` for each `t.a` in the lambda; `t` used whole, or a lambda called on the result, reads all of `xs`. (3) **Places**: a component or plain view gets a label scope (op 7, `n` 1) around its ops: its place, the lists around it, and what the component's props read (its holes may show them); its own sets stay "" (all), which the host reads as the scope. (4) **Subscriptions**: a write set that does not fit in the 28 bits of `n` gets a label scope instead, and `compile.zig` gives a subscription without bit 3 the labels of its scope (all at the root), as for a handler; so L3 subscriptions in an `Html.scope` write the scope too (L3 stress 3,416 -> 3,106 hole calls). (5) **`boink explain [--json] Foo.boink`**: each hole, keys hole, handler and label scope with `Foo.boink:line:col`, its labels and why a set is all (boink doc 5.11). Gates: typing in a todo's edit field on the template TodoMVC with sets calls 10 holes, 12 with W1's root fields, 16 without sets: the toggle-all hole and the "clear completed" `{#if}` (`todos.done`) are skipped, `left(model)` still runs (`edit_test`, `TODOMVC_EDIT_CALLS`; with the boink of 6f2da3f the count is 12); goldens `m2`, `m3`, `m4`, `features`, `todomvc` regenerated, `wide` (a subscription past bit 27) and explain goldens new; `examples/parts` with `tests/e2e/parts_test.roc`: a counter component whose prop reads a parent field, one in each item, and a plain view, on both boink flavors; a write elsewhere calls 1 hole with sets, 6 without; a mutant whose component scope leaves out what the props read fails it (the counter keeps "Total: 0"). The template diff of `scripts/boink-ops-diff.sh` is unchanged (TodoMVC 200 -> 149, jsbench 12,027 -> 12,020, stress 6,154 -> 4,055): its steps do not type in an edit field. Also, asked by the desktop session for the language server: `Diag.items` keeps each message as data (kind, place, title, body; `out` is printed from them), and a bare `<` in markup text is the error "BARE <" (it looped and grew memory; `tests/boink/err_bare_lt`).

W4a result (2026-11-22, boink 0.11.0): drop self and the keys range, as in 3.3 with the change noted there (the handler op carries the promise; the each's `=` mark moves to W5). Engine: `dropSelf` runs after the acts of a handler whose ops all have `n` 1: one keys call with the writer's index and a count of 1 after the env entries, then, when the key there is another or none, the block is freed and the indexes after it move up; `reconcile` calls no keys hole for that list and visits none of its items, and the check host's `verify` compares the whole list (a broken promise is a "drop self" line). L3: `Ctx.Zoom.drop_self`, `Lift.range_of` in the keys of `each`, `each_sel` and `each_with`, mode bit 8 lowered to `n` 1. boink: `drop(x)` of the innermost item over a path is drop self (`boink explain` says "drop self"), and the keys hole of a stored list reads the range (`boink_range`). Gates: the remove row of jsbench reads 1 key, not 999, with 1 DOM op, on L3 (2 calls: that read and the selected-key hole) and on the template (2 calls plain, 1 with sets) (`jsbench_l3_test`, `app.stats.keys`, a check-host stat); `examples/drops_l3/app.roc` with `tests/e2e/drops_l3_test.roc` on the plain and the sets check hosts: a locked row's `remove_if` (test false) reads 1 key and makes no DOM op, a removal reads 1 key, the rows after it write their new index, an inner list's range sits after the row's env entry; without `dropSelf` both tests fail (7 and 999 keys). The hole counts of `scripts/boink-ops-diff.sh` and `scripts/l3-sets.sh` are unchanged (a range read is one call, as the keys call was). Size: release (no sets) jsbench 69,925 -> 71,401 bytes (+1,476) and TodoMVC 101,868 -> 103,191 (+1,323) at `--opt=size`: `dropSelf` is 825 bytes of it after replacing `std.mem.indexOfScalar` (vector code, 788 bytes), the rest the Roc side (`range_of`, the zoom field). No gate in the row; W6 removes code (the fingerprint, the quiet rule).

W4b result (2026-11-22): on a host with sets an `each_with` (op 9, `n` 1) whose watched set is labelled decides "all items refresh" from the write's labels and calls no fingerprint, at mount, refresh or in `verify`. Labelled (`Slot.labelled` in `compile.zig`): directly under a pair scope (its second side), or with a set in its op's `b` (boink's outer fields, under its label table), and that set resolved. Not labelled, it keeps the fingerprint, so nothing gets wider: `packages/ui/Ui.roc` (its `each_with` lenses come from the user) and every app without a pair scope; the dvui host has no sets, so the dvui ticker is unchanged; `SharedTests` runs on `TestHost` and passes unchanged. Under a pair `@local` is its first side and `@shared` its second; without a pair `@shared` is the field `shared` and `@local` the scope (`compile.zig`, `underScope`). `examples/shared_l3` has pair scopes (`products|shared`, `profile|shared`), `.writes("@local")` on "+" and the note, `.writes("shared.currency")` on the currency buttons, and `ops`; `scripts/l3-sets.sh` runs `shared_l3_test` on the sets check host. Gates: "buy" (a write of the shared state from a row) calls 20 holes there, 21 with the fingerprint (`SHARED_BUY_CALLS`); the template list of `examples/outer` refreshes its rows after a write of `marks` with 100 calls, 101 with the fingerprint (`Str.inspect` of 10,000 strings; `OUTER_MARK_CALLS` on the ops flavor); unit test in `compile_html_test.zig`. The fingerprint stays in boink's output and in the engine for hosts without sets, as section 5's condition says: W6 removes it when every host has sets. The design's `EachBy` "out of boink" is so far "never called on a host with sets".

W5 result (2026-11-23, engine and L3; boink's statements are in its own result): built as in 3.4, with the report as `say!` kind 10 (9 is `focus!`). Op format: `Lift.each`, `each_sel` and `each_with` put a stored mark (`Keyed("\u(1)=", ...)`, a label scope whose labels are `=`) before their op, and `compile.zig` sets `Slot.stored` on the each after it (read before the items are compiled, or an inner each's mark took the outer one's place); a handler label `=path` gives `Handler.edits`, and the path is in its write set too. The host keeps the reports of the running handler (`addEdit`, numbers parsed by hand: wasm32 has no `__multi3`), and `reconcile` applies them to each stored, ungated each whose keys read an edited list (`applyEdits`: append, prepend, insert with one range call for the new keys, remove, swap, move, update, clear). A report that does not fit (an index past the end, a range of another count) makes that each reconcile in full from its blocks as they are; no report leaves the list as it was. The reports are of the outermost such each: in its items `EDITS` is cleared, so an inner list, whose keys read the outer list too, refreshes as for any write (without this an update of rows was also applied to each row's tags and lost a row's refresh). L3: `Html.on_edit(lens, event, f)` with `Html.Edit(s, a)`, whose tags carry the model as well as the edit (`Append(model, rows)`): when `f` gave a tuple or a record of the edit and the model, the model kept a second reference to the list, and jsbench's swap copied its 1,000 rows (3 allocations, 36,064 bytes, not 2 and 12,056; measured with variants: a known function or one edit kind did not copy, a function argument returning several kinds did). The plain host (no sets) ignores the reports and refreshes as before until W6. Gates, on the check host with sets (`scripts/l3-sets.sh` now builds jsbench and `examples/edits_l3/app.roc` there): jsbench's "update every 10th row" calls 301 holes and reads no key (3,002 and 1,000 without sets), the swap 1 call and 2 DOM ops (2 calls), the append reads the 1,000 new keys (2,000); allocations of the swap 1 and 48 bytes (2 and 12,056 without sets, as before W5). `tests/e2e/edits_l3_test.roc` steps append, prepend, insert, remove, swap, move, update, clear, a run whose `if` does not report (the click count changes, no key read), an insert past the end and a second report past the end (full refreshes), with a three-tag inner list in each row: labels, tags, keys read and the render law after each step (and the plain host with no key counts, in `e2e-web`). Without the suspension in the items it fails at the update (a row not refreshed); with `move` disabled in `applyEdits` it fails at the move (32 keys). `examples/stress_l3/app.roc`'s add, front, rotate, drop and clear are `on_edit`s, so the stress fuzz runs the reports on the check host, on two lists of the same rows: hole calls on the steps of `scripts/boink-ops-diff.mjs` 5,664 -> 2,032 with sets (the gate was 3,106), `stress.add` 20 allocations with sets. Allocation limits: `stress.inc` 132 -> 134 in every L3 build (the stored marks of the branch's eaches), `stress.add` 53 -> 54 without sets (the one-row list of `Append`). Size, release jsbench at `--opt=size`: 71,394 -> 81,248 bytes. The host and core part is 217 bytes (jsbench of HEAD on the new tree: 71,611). The first `on_edit` costs 866 bytes, as the other edit kinds are folded away; with a second edit kind the whole body is there, 5.5 KB (+5,533), and the third, the update with its index list, 3,238 more. `List.sort_with` for `Remove` was 62 KB of it; `Remove` now marks and keeps in one pass.

W5 result, boink (2026-11-24, boink 0.12.0): boink puts the stored mark (op 7, `n` 1, `a` "=") before each `{#each}` over a model field at depth 0 whose keys read only it. A root handler whose writes of that list are all edit statements (`xs = xs.append/prepend/concat/drop_at/swap/insert/update/set(...)`, `xs = []`) reports each edit with `Ctx.edit!` where the statement runs, and carries `=xs` in its labels; an `if` that does not run and an out-of-range index report nothing (`swap`, `insert`, `update`, `set` check their bounds and write through `boink_edited`, no copy). jsbench template on the check host with sets: swap 0 calls (2 before) and no keys call, allocations 1 and 48 bytes; append 1,000 keys (2,000 before) and 3,001 calls. "Update every 10th" is no statement form (no loop statement; TEMPLATES_DESIGN 4.5 proposes `for`) and is unchanged at 1,000 keys and 3,002 calls. Golden `tests/boink/edits`; a mutant that reports `append 0` fails it and jsbench on the ops flavor.

W6 result (2026-11-24, commits 2faaf36, 29f8322, 001b33e, 75bbf8f, fdee684, cb8fdde): (1) **Sets on every web host.** build.zig builds the check, release, gates and gates-release hosts with sets; `targets/nosets-release/` (`platforms/web/nosets-release.roc`, flavor `release-nosets`) is a test-only host without them, the baseline of `scripts/boink-ops-diff.sh` and `scripts/l3-sets.sh`; `ops`/`release-ops` only swap a template's view for its op list; an L3 app needs no `ops` export. DVUI stays without sets. Test defaults are the sets values (TodoMVC add 12 calls, `shared` buy 20, jsbench update 301 calls / 0 keys, swap 1, append 1,000 keys). (2) **Item labels** (3.7): `rows[].n`, `[].n` under a scope, nested; `KDEPS` for stored eaches, a root item write visits every item, the check host's `item label` line. Test: "+10 to every row" in `examples/scopes_l3/app.roc`; mutants without the visit or `KDEPS` fail `scopes_l3_test`. (3) **Removed from `Html`** with no alias: `on_at`, `on_input_at`, `on_click_at`, `focus_keyed`, `focus_shared`, `focus_with`, `each_shared`, `each_shared_eq`, `each_with_eq` (77 -> 68 exports); `Lift.each_shared`; TestHost's `Quiet`. `Attr.quiet` stays for DVUI, undocumented; with sets the engine clears the quiet bit of a handler or task that states its set (labels, a `b`, a label scope), except `on_select`. (4) **Narrow item writes under a pair**: `scope("@local", ...)` in an item of an `each_with` under `rows|shared` makes its handlers, their replies and task writes write the item's side (the desktop ticker's case 3, 233 -> 310 hole calls with the pair alone): `examples/shared_l3`'s "later" reply calls 8 holes like "+" (20 without the scope; 13 and 13 on the host without sets, with the fingerprint). (5) **`Lift.each_eq`** emits gate, stored mark, each, so on a host without the gate engine the edit reports apply (`examples/edits_l3/app.roc` "eqappend": 21 keys, 24 without the mark). (6) **The fingerprint**: an unlabelled `each_with` watches all (under a plain label scope it used to watch only that scope and missed a write of the shared part) and keeps its fingerprint; removing it too made the template view flavor (no labels) refresh every row: `outer_test`'s note 3 -> 202 hole calls. (7) **boink 0.13.0**: `xs[].f` for an item write whose field the key does not read, on a list that is not derived; `|quiet` warns and is inferred; the inferred mode 2 stays, as the view flavor's only hint (without it `outer_test`'s note is 204 calls). TodoMVC's toggle stays `todos.done`: its list is `todos.keep_if(visible)`, whose filter reads `done`. Hole calls: L3 stress 2,032 -> 1,876 on the steps of `scripts/boink-ops-diff.mjs`, no step wider against master (TodoMVC 159, unchanged); template stress 4,055 -> 3,948, TodoMVC 149, jsbench 12,027 -> 12,015. `blocks_l3_test`: a labelled root write 9 -> 7 calls, an item write 15 -> 13, the scope `a` 29 -> 8 (it skips the items now), a shape item write 14 -> 12. Allocations: `stress.inc` 134 -> 135 calls (28,681 bytes, was 29,864): the row's `scope("[].tags", ...)` joins and interns `rows[].tags` when the branch compiles. **Size gate missed** ("no app larger" than release-ops at 2faaf36, `--opt=size`): counter 64,777 -> 66,361, jsbench 88,629 -> 90,267, TodoMVC 110,237 -> 111,557, stress 138,928 -> 139,400 (the release host without sets: 57,899, 81,218, 103,101, 130,305). Of stress's +472, the item labels in the engine are +950 (29f8322), the migration -714 (stress has no quiet lenses now); of counter's, the hosts of W6 with item labels, `@local` and the quiet rule. The user chose to shrink, then accept (W6 accept, below).

W6 accept (2026-11-24): the user chose "shrink, then accept". The shrink (W7, commit b9c3732) brought only stress back to its 2faaf36 size. The size gate of W6 is accepted as missed for counter, jsbench and TodoMVC. Sizes in bytes (release, `--opt=size`; "no sets" is the release host without sets):

| App | No sets | 2faaf36 | 788231a | b9c3732 |
|---|---|---|---|---|
| counter | 57,929 | 64,777 | 66,361 | 65,452 |
| jsbench | 81,248 | 88,629 | 90,267 | 89,358 |
| TodoMVC | 103,442 | 110,237 | 111,557 | 110,648 |
| stress | 131,297 | 138,928 | 139,400 | 138,653 |

The remaining ~780 bytes are W6's own logic (`maskOf`, `relate`/`pastItems`, `refreshBlock`, `refreshAll`, `node`, `runAct`); going further needs a redesign (for example, paths stored without `[]` and kept lists stored as prefix lengths).

W7 result (2026-11-24, commits 6a6a386, 7dae2ea and the shrink commit after them): (1) **A subscription's tasks and replies** write the subscription's set (`runActs`: `ACT_DEPS` is `t.subs[n].deps`, not all): a task node in `scope("@local", ...)` refreshes only its item (`examples/shared_l3` "auto": 9 hole calls, 23 without; the desktop ticker 286 -> 202). **Taken back in part** (EF0, 0.0.8; docs/EFFECT_DESIGN.md 2): the set of the handler's own statements is too narrow for its replies and tasks, which may write another field, and the holes of that field went stale. They now write `Sub.reply` (the writer list, else the label scope, or all at the root), as `Handler.reply`; a label scope such as `@local` still bounds them. `Sub.deps` stays the set of the handler's own write. A subscription past bit 27 whose handler has a `ctx` gets no label scope: its `n` is the mode alone. In the view flavor (DVUI) the label scope is the one set of a subscription, so with a `ctx` and no writer list it is all. (2) **Templates build on their op list** by default (`ops`, `release-ops`); the view flavor is gone, the `View` stays for the render law and the `release-nosets` baseline of `scripts/boink-ops-diff.sh`. (3) **Quiet is gone**: boink 0.14.0 rejects `|quiet` and infers no mode 2 (`no list`, mode 0); with sets the engine keeps the quiet bit only for `on_select`. Hole calls unchanged: template TodoMVC 149, jsbench 12,015, stress 3,948; `outer_test` note 2, mark 100; `parts_test` 1; L3 TodoMVC 159, stress 1,876. (4) **Shrink pass** (release host, `--opt=size`), each change measured alone and kept only when it paid: `Slot` gets back a byte (`fold`), so it is 56 bytes like `Handler` and the linker folds their list code again (W6 had removed `labelled` and split it: -370 bytes per app); the item-label promise has no depth (`keepsList(w, r)`, one `KDEPS` made in `refreshAll`, -128 with the first lazy form); `WPATHS` is every handler's write set, so `runActs` does not test it for item paths (-88); `writeMask` and `keysMask` are one loop (`maskOf`, -168); the root item-write visit of `reconcile` is the item loop's (-62); no `KDEPS` reset (-10). Tried and dropped: `keysMask` noinline (+15), skipping bracket bytes in `relate` (+40), `@local` by its first bytes (-3, not worth the looser rule). Sizes against the sets host at 2faaf36: counter 64,777 / 66,361 (788231a) / 65,452, jsbench 88,629 / 90,267 / 89,358, TodoMVC 110,237 / 111,557 / 110,648, stress 138,928 / 139,400 / 138,653. **Gate partly missed**: stress is under its 2faaf36 size; counter (+675), jsbench (+729) and TodoMVC (+411) are not. What is left is W6's code itself, 780 bytes of host code over 2faaf36: `maskOf` +63 over the old `writeMask`, `relate` and `pastItems` +211 (the `[]` segment in every overlap), `refreshBlock` +134 (the item visit and the keys test), `refreshAll` +105, `node` +173 (`@local`, the `each_with` rule), `runAct` +50 (the subscription's set). Going further needs a redesign, for example paths kept without `[]` and their kept lists as prefix lengths. Template apps are smaller than their ops build at 788231a (TodoMVC 93,802 -> 92,893, jsbench 77,508 -> 76,599, stress 109,050 -> 108,302, outer 69,003 -> 68,094, parts 101,224 -> 100,315).

Allocation gate (from W1 on; `docs/TEMPLATES_DESIGN.md` 12.3): each scenario with a hole count gate also has a committed limit of allocation calls and requested bytes for the update. A count over its limit fails the step; time is reported and does not fail it.

W0 to W2 give L3 what it can get. W3 to W5 are boink and the engine, plus `on_edit`. W6 makes the library smaller. The phase covers steps 3 to 5 of `docs/gpu/PERF-PASS.md` (E3, E2 and the cheap rows); the desktop rows stay there.

## 8. Not in this phase, and why

| Idea | Why not now | When |
|---|---|---|
| Generated lenses for L3: a tool writes a named lens for each field of the model type, so a name cannot be wrong | It would close the soundness gap of 3.6 for most L3 code, as roc-signals does. It needs a generator that reads the model type; boink has the parser | First candidate after W2, if the check host finds wrong names in real use |
| Write labels at run time: a handler reports what it wrote, as it reports list edits, so a key that changes nothing wakes nothing | The channel of 3.4 could carry it, but a pure user handler cannot say it; only boink could, for its statements | After W5, if a profile shows no-op handlers |
| Local state held by the host outside the root model (more roots) | It splits the one model, and a part with its own model type inside a `View(s)` needs a type the language cannot hide. Its own design | Not planned in this phase |
| A keyed table with sorted and filtered views kept up to date in O(changes) (the roc-signals `Table`) | Reports give exact edits on a stored `List`; a computed list still pays a keys call | When an app shows a list over 100k items through `each_window`. Then as a package, not in core |
| One Roc call for each event, with all affected holes computed together (the full "derivative" form) | It changes the call layout of every host, and the cost it removes (one boxed call for each hole) is not measured | After a profile shows boxed calls over 20 % of an update |
| Incremental folds (a count kept by +1 and -1) | Only boink could do it, for a fixed list of folds; W3 already stops the recompute after unrelated writes | If a profile of a real app shows a fold |
| A path hole with no Roc call: the host reads the field at its offset in the model (roux does this for its templates, with `roc glue` layouts). With it the host could also compare scalar fields before and after a handler, with no labels | The host does not know the layout of the model, and a lens writes a list in place, so a pointer compare does not see the change. It ties the host to the compiler's layout | A probe after W6, for scalar fields only, if boxed hole calls show in a profile |
| A signal graph, context types | They are what roc-signals pays | Not planned |
| Workers (E11) | Separate from change tracking | Its own design |

## 9. Risks and open questions

| Risk or question | Plan |
|---|---|
| A wrong label gives a stale page in a release build | The check host line (3.6) on every path the tests run: the exposure of `focus_keyed` today, at more places. Template apps are not exposed. Generated lenses (section 8) are the fix if it bites |
| L3 gains little, because most holes of a hand-written view are plain root lambdas | W0 measures it first, with a stop rule |
| Labels cost size: one table for each template, one name for each L3 label site, the resolve and intern code of the host | W1 gate (300 bytes for each template app). The ops of boink keep their M4 form, so the risk is the host code |
| `Lens` and `Attr.On` each get a `Str` field, so the code of each `lift` instance grows | W0 measures the L3 TodoMVC before W2. Fallback for `On`: the event name carrier (3.1) |
| `on_edit` is an effectful handler, and its code (apply an `Edit`, write the report) is made again for each list type | W5 measures one `on_edit` in the L3 jsbench |
| A host that does not know `say!` kind 10, or a `TestHost` run | The report is dropped and the refresh is a shape refresh or full: slower, never wrong. The host must then not trust the `=` mark: W5 adds the kind to every host before boink writes the mark |
| A plain handler on a `Shared` part, an `on_at` with no name and an `each_with` with no name get wider (section 5) | The "all" report; the W4 and W6 gates |
| Sets do not become the default of a release host | The forms of section 5 stay on that host; the gains of W1 to W5 hold where sets are on |
| More than 64 read paths in an app, or in one template | App: the rest share a bit. Template: boink folds paths into prefixes. W1 counts the paths of stress |

## 10. Open questions of the architecture

These are larger than this phase. They are here so that the steps do not hide them.

| Question | State |
|---|---|
| The role of L3. Every gain of this phase is full for templates and partial for hand-written views: L3 keeps promises, its plain root holes stay "all", and it needs hints | Not decided: is L3 a first-class way to write an app, or mainly the layer that templates compile to? The answer decides if generated lenses (section 8) are built. W0 gives the first number |
| Async writes. A reply or a task write at the root is an opaque `s -> s`: "all" | Only replies under a lens or a scope get a label (3.5) |
| Computed lists and derived values. A filtered or sorted list pays a keys call; a derived value is computed again from nothing (E4) | Not in this phase (section 8). The TodoMVC list is filtered |
| Write labels are fixed for a handler | Section 8, the run-time row |
| Private state of a component needs a field in the root model | Section 8, the local state row |

One cause is behind the second, third and fourth: the host cannot see into a pure function. Only a compiler (boink) or a report at run time can.

What keeps this design Boink and not roc-signals: one model, a handler is `s -> s`, parts compose by lens, and no type of the framework in a user's signature. The run-time rule ("a write says what it touched") is the one roc-signals has; the difference is where the knowledge comes from. There the user builds it through the API. Here it comes from the lenses or from boink, and plain code runs without it. Local state as more roots, write sets in user code, or cells would cross that line.

## 11. Review against roc-signals (2026-11-21)

An independent review read this design, the code, and roc-signals at `e23f5c6`. It built and ran nothing. Its verdict: this design, built as written, is better for some uses, not overall. The flaws it found in the first draft are fixed above (edit reports for the index hole, the `=` mark for computed lists, the keys range, drop self by one key, the pair in a scope, no `Lens.policy`, the narrower L3 claim).

| Axis | Better | Why |
|---|---|---|
| Templates | This design | No lenses, no labels to write, exact by construction |
| Composition | This design | `focus(lens, view)`, against context types and `where` clauses on each view function |
| Size and cost | This design, on what is recorded | The engine is in the Zig host and measured. roc-signals compiles its engine (13k lines of Roc) into each app and records no wasm sizes |
| Exact edits of a stored list | This design, when built | Their plain `each` compares O(n) items, and their own benchmark app uses it |
| Soundness of hand-written code | roc-signals | Its lenses are generated and its write set is the handler's answer; here a label is a promise |
| Writes that depend on what the handler did | roc-signals | Labels here are fixed for a handler |
| Replies at the root | roc-signals | Exact there; "all" here |
| Local state | roc-signals | A non-goal here |
| Large sorted or filtered lists | roc-signals | Its tables; here a computed list pays a keys call |
| Maturity | roc-signals | Built, with specs and fuzz targets. In shipping builds its table and local state writes copy (roc-lang/roc#12957, #13012) |

## 12. Tools beside this phase (2026-11-22)

A comparison with roux (rocstache templates) and Terrocotta found three gaps that this phase does not close. Their design is in `docs/TEMPLATES_DESIGN.md` section 12. Their place in the order of work is the work queue at the top of this doc. They are important features, not side items: dev mode and the language server are milestones M5 and M6 there.

| Item | What | What this phase must keep for it |
|---|---|---|
| Dev mode (`boink dev`, BOINK 12.1) | Reload on any edit, for L3 and templates, on the web, desktop and dvui hosts. A markup edit of a template without a build, the model kept. The model kept over a build is open (a probe) | The label table (op 7, `n` 2), the masks and the `=` marks are spec data, never code, so a markup edit can change them without a build. A hole, keys call and handler stays named by a number in the spec. Label scopes of L3 (op 7, `n` 1) are made by Roc code: an L3 edit is always a build |
| Language server (`boink lsp`, BOINK 12.2) | Diagnostics, completion, hover, go to definition, a grammar | `boink explain` (W3) gives the read and write set of a hole or handler as data, for hover |
| Allocation gate (BOINK 12.3) | A committed limit of allocation calls and bytes for each measured update | Section 7: it is a gate of W1 to W6 |

Dev mode and L3: an L3 view is Roc code, so there is no reload without a build for it. L3 gets the reload after a build and, when the probe finds a way, the kept model.

