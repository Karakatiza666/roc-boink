# boink targets: templates for frontends that are not HTML

Status: design, 2026-11-24. Nothing here is built. Base: commit `0885c66` and the working tree of that day. Research: a read of the tree and of roc-native-macos `main` at `15f3a0e` (source copies were in `.tmp/boink-frontends/macos/`, not committed), and a comparison of the two macOS architectures (section 1.5; report in `.tmp/macos-arch/comparison.md`, not committed). Section 2 records the decisions of the user of 2026-11-24, Q1, Q2 and Q4 included. Section 5 is the plan. The Mac developer's brief is `docs/BOINK_MACOS_HANDOVER.md`.

| Short name | Document |
|---|---|
| boink doc | `docs/TEMPLATES_DESIGN.md` |
| writes doc | `docs/BOINK_WRITES.md` (its work queue) |
| animation doc | `docs/ANIMATION_DESIGN.md` |
| freeze note | `docs/gpu/DVUI-FROZEN.md` |
| blitz doc | `docs/gpu/blitz-design.md` |
| upstream | https://github.com/lukewilliamboswell/roc-native-macos (UPL 1.0) |

Evidence labels: [source: file:lines] read in the named code or doc; [measured] counted or run; [inferred] reasoning, not checked.

A target is one frontend that boink compiles `.boink` templates for: its element vocabulary, its attributes and their value types, its events, and the host that shows the result. Today boink has one target, HTML (web and the Blitz desktop). This document adds DVUI and macOS.

## 1. Findings

### 1.1 What in boink is HTML

The language (blocks, holes, handlers, scopes, sets, edits, components) and the engine (op list, blocks, keyed reconcile, subscriptions, tasks; gates in DVUI only, F22) are not HTML. The HTML knowledge is in about ten fixed tables.

| Layer | Item | Where | HTML? |
|---|---|---|---|
| Syntax | tag characters: alphanumeric, `-`, `:` (no `_`) | [source: zig/boink/src/parse.zig:226] | no, but `_` is missing |
| Syntax | void elements | [source: zig/boink/src/parse.zig:91, 247] | yes |
| Syntax | `bind:` `class:` `style:` `on<ev>` prefixes | [source: zig/boink/src/parse.zig:313-326] | `on` is generic; `class:` and `style:` are CSS |
| Syntax | `<boink:...>` kinds: port, every, task are generic; window, url are web | [source: zig/boink/src/gen.zig:1112, 1125] | partly |
| Syntax | an upper-case tag is a component | [source: zig/boink/src/scope.zig:246] | no |
| Semantics | hole kind: `value` on input, textarea, select is 12; a boolean attribute is 13; else 11 | [source: zig/boink/src/gen.zig:233, 2206-2213] | yes |
| Semantics | `bind:value` is kind 12 and `input`; `bind:checked` is kind 13 and `change` with `"true"` | [source: zig/boink/src/gen.zig:2172-2184, 624] | partly: DVUI uses the same event names [source: packages/dvui/Dvui.roc:982, 1026], and so does upstream (docs/architecture.adoc:62-64) |
| Semantics | class join, `style:` kind 14, pre/textarea whitespace, table to tbody, `View.el` | [source: zig/boink/src/gen.zig:2186-2199, 2332, 2545, 2627, 3082-3094; packages/core/View.roc:72-79] | yes |
| Semantics | `event : Str`, each, if, key, components, snippets, tasks, sets, edits, modes | boink doc 4.3 to 4.7; writes doc | no |
| Semantics | transitions: the engine part is generic, the host contract is CSS | animation doc 4, 5 | host only |
| Engine | op codes 1 to 27: a tag string and attributes | [source: packages/core/Template.roc:20-42] | no |
| Engine | `.html` output (HTML string, paths, VOID) and `.tree` output (node prototypes), chosen at compile time | [source: hostlib/engine/compile.zig:1-30, 262, 1144] | `.html` only |
| Engine | a host is a comptime parameter `H` with its own output | [source: hostlib/engine/engine.zig:14-30] | no |
| Engine | desktop op buffer: TEMPLATE carries HTML | [source: platforms/desktop/engine/ops.zig:1-21; engine.zig:172-173] | needs a tree flavor |
| Tooling | LSP: tags are components and `boink:*`; attributes are 4 directives and 9 fixed DOM events | [source: zig/boink/src/lsp_analyze.zig:698-700, 722-728, 756-765] | yes (events) |
| Tooling | diagnostics, explain, check line map | boink doc 5.9 | no |

### 1.2 Hosts today

| Host | Vocabulary | Engine output | `.boink`? |
|---|---|---|---|
| Web | `Html` | `.html` | yes (`ops`, `release-ops`) |
| Desktop (Blitz) | `Html` and CSS | `.html` to the op buffer, then Blitz | yes [inferred] |
| DVUI | `Dvui.roc`: `View.node` and phantom-typed props, erased to string attributes [source: packages/dvui/Dvui.roc:15-34]; encoders such as `Style.size_wire` [source: packages/dvui/Dvui.roc:560] | `.tree`, a comptime sink into `tree.zig` [source: platforms/dvui/host/engine/engine.zig:111] | no; run-time `Template.lower_checked(view)` [source: platforms/dvui/main.roc:77] |
| `packages/ui` | `Html` and `ui.css` | web and Blitz only | not for DVUI |

### 1.3 DVUI as a target

A template fits now: the host keeps a retained tree and draws it each frame. The 4 breaks [inferred from the sources above]:

| # | Break | Why |
|---|---|---|
| 1 | `selected={e}` gets hole kind 13; DVUI needs 12 | DVUI puts `value` and `selected` (kind 12) in the value cell [source: platforms/dvui/host/tree.zig:16-19] |
| 2 | `value={e}` on `text_input` gets kind 11; DVUI needs 12 | gen.zig:2208 knows only input, textarea, select |
| 3 | `<text_input>` stops the tag scanner at `_` | parse.zig:226 |
| 4 | no typed props: a wrong prop name or value is a run-time check line only | the types of `Dvui.roc` are erased; boink writes strings |

The freeze note says DVUI gets bug fixes only [source: docs/gpu/DVUI-FROZEN.md:5]. Section 2 records the exception for this work.

### 1.4 roc-native-macos at `15f3a0e`

| Topic | Fact |
|---|---|
| Model | retained AppKit views; the engine is roc-signals (pure Roc, signals and stores), one turn per event [source: upstream docs/architecture.adoc:8-26] |
| Wire | roc-signals protocol 23: ELEM, ATTR, TEXTNODE, LISTEN, SETTEXT, MOVE, REMOVE, CLEAR, TEMPLATE/INST with holes, FX, STORAGE and more [source: upstream host/Host.swift:173-367] |
| Widgets | 22 `ui-*` elements, one AppKit view each [source: upstream docs/architecture.adoc:67-97; host/Views.swift:191-275] |
| Props | one string attribute each with a fixed grammar; one `*_word` encoder per type [source: upstream platform/Ui.roc:890-1122] |
| Layout | NSStackView and Auto Layout, and a frame fast path for fixed-size stacks [source: upstream docs/architecture.adoc:258-284] |
| Lists | NSTableView rows follow the node tree, with lazy template rows and windowing [source: upstream docs/architecture.adoc:286-326] |
| ABI | the Swift host calls Roc through a generated glue (`glue/SwiftGlue.roc`) [source: upstream docs/architecture.adoc:670-713] |
| Link | no Apple SDK files: `.tbd` stubs from a reviewed catalog, so an app links on any system [source: upstream docs/architecture.adoc:715-750; README.md "Getting started"] |
| Licence | UPL 1.0; the engine modules come from roc-signals, UPL 1.0 [source: upstream README.md:117-121] |

Sizes [measured, by line count]: the Swift views to keep (Views, Frames, Lists, Keys, Hover) are 1,991 lines (T11 count at `15f3a0e`; this line said about 2,500 before). At `1b4142f` (T10; 107 commits later) the 5 taken files (Views, Frames, Lists, Hover, Assets) are 2,005 lines and `Host.swift` is 532 lines (docs/BOINK_MACOS_HANDOVER.md 1.4). `Host.apply` (in a 468-line file) and the roc-signals engine are replaced. Estimates [inferred]: Swift applier 400 to 700 lines; Zig adapter 300 to 600; ABI glue 500 to 1,000; effects 1,000 to 3,000.

What carries over to boink: the views, the stacks and their frame fast path, the NSTableView lists, the encoders. The keys do not carry over as they are: upstream `Keys` decodes roc-signals keymaps (PROP rows 4 and 5, prevent, document handlers) [source: upstream docs/architecture.adoc:348-365; host/Host.swift:393-399], and boink has no keymaps. Keys need a new design (C4 in 1.5). What carries over from boink: templates, cells, keyed LIS, sets, tasks, the render law (gates are DVUI only, F22). `each_window` carries over only with a table form (C3). The animation engine part (INTRO, LEAVE, REVIVE, FLIP) carries over; the host part would use Core Animation (T18) [inferred].

### 1.5 The macOS stack against roc-native-macos

Question: is the stack of 3.5 a valid alternative to the upstream architecture, or is the boink engine only added on top? Upstream `main` was still `15f3a0e` on 2026-11-24 (0 commits ahead).

Verdict: a valid alternative, with the conditions C1 to C6. The engine replaces roc-signals at the same seam: one engine call per turn gives one batch, and Swift applies it to retained AppKit views. Upstream has the same three layers: engine state, a Swift node mirror, AppKit views [source: upstream host/Model.swift:56-60; host/Host.swift:173-386]. The AppKit costs (Auto Layout, the window fit, NSTableView) are the same in both, and larger than the engine costs [inferred].

One turn:

| Step | roc-native-macos | boink on macOS |
|---|---|---|
| Event in | AppKit action, `Host.dispatch`, a binary payload per kind [source: host/Host.swift:132-150] | AppKit action, `boink_engine_dispatch(block, handler, Str)` (3.5) |
| Crossings | 1 (Swift to Roc) [source: host/Engine.swift:47-54] | Swift to Zig, Zig to Roc (handler), 1 native call per hole called again; Swift reads the op array and arena in place [source: platforms/desktop/engine/ops.zig:1-5] |
| Diff | pushed signals; an attribute is written only when its text changes [source: docs/architecture.adoc:122-127] | static read and write sets pick dirty scopes; holes called again, changed cells written; keyed LIS; edit reports [source: hostlib/engine/engine.zig:1-12] |
| Batch to Swift | bytes copied into `[UInt8]`, read byte by byte [source: host/Host.swift:183; host/Model.swift:7-45] | fixed 36-byte records and an arena, no copy [source: platforms/desktop/engine/ops.zig:36-50] |
| Apply | a switch over 31 codes, dirty marks, one sync [source: host/Views.swift:842-880] | the same sync; 11 codes (TEMPLATE, CLONE, TEXT, ATTR, PROP, BOOL, ON, MOVE, REMOVE, SUB, UNSUB) |
| Retained trees besides AppKit | 2 | 2 [inferred] |

Lists on NSTableView:

| boink output | NSTableView call | Fit |
|---|---|---|
| keyed reconcile (LIS) | one `moveRow` per MOVE | good |
| W5 Append, Insert / Remove / Swap | `insertRows` in one `beginUpdates` / `removeRows` / 2 `moveRow` | good |
| more than 64 changes, CLEAR | `reloadData`, as upstream [source: host/Lists.swift:146-152] | good |
| an item with 2 top-level elements | 2 table rows | bad: a schema error (T11) |
| `each_window` | pixel spacers and filler rows [source: packages/core/Lift.roc:250-290] | `Html.each_window`: bad (C3). `Mac.each_window` (T13b): `list-gap` children with a `rows` count, no px, no filler: good |

Conditions:

| # | Condition | Why | Step |
|---|---|---|---|
| C1 | The applier makes Nodes at CLONE, and makes views and constraints only at batch end, or when the table first asks for a row | CLONE gives the static attributes and the mount ATTR ops follow; views made at CLONE make constraints and then replace them. Upstream INST carries the hole values [source: host/Host.swift:190-240; platforms/desktop/engine/engine.zig:245-256] | T14 (T4 counts the ops) |
| C2 | Lazy list rows are addressed by a handle range (a row is `base..base+protos.len` [source: hostlib/engine/compile.zig:16-18]). TEXT and ATTR to a row that is not shown go to a values array and make no Node | keeps "views only for the rows in sight" [source: docs/architecture.adoc:309-318] | T13 (record the layout), T14 |
| C3 | Windowed lists use a table form of `each_window`: a start index and a row count, no px spacers or fillers. T13b: `Mac.each_window` (A4, no core change): a `list-gap` child with `rows` = n is n rows not mounted, so the first gap gives the start index, the `row` children the count, the sum the row count. LW3 (2026-11-27): the `.boink` form `{#each xs as x (x.id) window={win}}` (docs/TEMPLATES_DESIGN.md 5.13) lowers from the schema's `window` entry (docs/BOINK_SCHEMA.md 22), with no target name in gen. LW4 (2026-11-27): the macos entry gives the C3 form (`list-gap` spacers with a `rows` hole, no `px`, no fillers, no pin). Golden `tests/boink/target_macos_window` (its expects give the gaps of the `Mac.each_window` expects and the same render as `Mac.each_window`); `adapter_test.zig` replays the op list of that golden on the adapter for the T13b steps, with the same table checks as T13b | NSTableView needs a row count and a start index; fillers become false rows [source: docs/architecture.adoc:320-340] | T4w, T13b |
| C4 | Keys get a new design: a schema attribute, or `onkeydown` with a prevent rule. Do not copy upstream `Keys` as it is | upstream keys are roc-signals keymaps (1.4) | T10, T11 |
| C5 | The macOS adapter folds ON into CLONE (the block handle in field d; the template has the handlers) | today each mounted block emits one ON per handler [source: hostlib/engine/engine.zig:687-691]: 3,000 ops for 1,000 rows with 3 handlers. Upstream puts listeners in the TEMPLATE [source: host/Templates.swift:33-38] | T13 (adapter only, no `hostlib/engine` change) |
| C6 | The applier skips a value write equal to the field's current `stringValue`, and classifies paint-only attributes so that a paint-only batch skips the sync | no caret reset when the engine echoes a typed value; keeps the paint-only fast path [source: docs/architecture.adoc:302-303] | T14 |

What each stack gives:

| boink | roc-native-macos |
|---|---|
| `.boink` templates, A+ typed attributes, the `boink check` line map, LSP, dev mode | worker instances with crash containment |
| sets and labels (hole calls -23 % to -39 %), edit reports | handlers that return their writes |
| allocation gates, render law, debug check | keymaps with prevent and document handlers |
| one engine and core for web, desktop, DVUI, macOS | HTTP, files, storage, `.tbd` linking, working now |
| a small hand-written C header, no Roc glue in Swift | a working windowed list (`bench/rows`, flat to 1,000,000 rows) |

Threads: both run Roc on the main thread only [source: hostlib/engine/engine.zig:46; docs/architecture.adoc:399-431]. Upstream runs long work in worker instances with their own heaps [source: docs/architecture.adoc:536-688]; boink runs tasks as fibers on the main thread (desktop `tasks.rs`, 8 MiB stacks), not yet run on macOS [source: docs/gpu/blitz-design.md:1195-1205]. Size: no native arm64 number for either stack; the Mac benchmark (5.5) measures it.

## 2. Decisions (user, 2026-11-24)

| Option | Cost | Decision | Reason |
|---|---|---|---|
| A. HTML-like syntax with a schema per target | boink about 300 to 600 lines; engine 0 | taken | one language; the target changes only the tables of 1.1 |
| A+. The schema names a Roc encoder per typed attribute (`width={AtLeast(320)}` gives `Mac.length_word(AtLeast(320))`) | small, on top of A | taken | `roc check` types each value at its `.boink` line |
| B. XML namespaces (`mac:vstack`) | small | rejected | it exists only to mix element sets in one template; the user does not want that |
| C. One neutral element set for all hosts | a schema and a mapping in every host | rejected | the user does not want to reuse elements across platforms on purpose; it is also a lowest common denominator |
| D. Component-only tags (L3 builders as tags) | a new call form | rejected | each target has its own element vocabulary, not components; it is the L3 route (+15 to 20 % size) and loses sets and edits |
| E. boink emits roc-signals code | a second back end | rejected | a different reactive model; the shared boink core and engine stay the one engine |

Other decisions:

| # | Decision |
|---|---|
| D1 | Each target has its own element vocabulary. A template uses the elements of one target only. |
| D2 | The user authorizes target work on DVUI, as an exception to the freeze note. The scope is what the target needs (section 3.4). Everything else in the freeze note stays frozen. |
| D3 | macOS: dissect upstream (its latest commit when the work starts) into this repository: a frontend (`platforms/macos`, `packages/macos` with its vocabulary and schema) and a backend (the Swift host: an applier of the boink op list over the upstream AppKit views, and effects). The shared boink core and engine replace roc-signals. Record the commit used; keep the UPL 1.0 notice. This answers Q3. |
| D4 | The macOS frontend is built on this Ubuntu machine and is not compiled or run here. Its acceptance here is "it makes sense", as the checks of 5.3 define. A developer on a Mac then takes the handoff package of 5.4. |
| D5 (Q1, 2026-11-24) | The schema is a `.zon` file per vocabulary package (`packages/dvui/boink.zon`, `packages/macos/boink.zon`), embedded in boink at build time (`@embedFile`). The HTML schema is a Zig value in boink. The encoders stay in Roc; the `.zon` names them. |
| D6 (Q2, 2026-11-24) | The target comes from the platform line of `app.roc`: each schema lists its platform paths and release names. `--target=<name>` overrides it. No match means HTML. The language server uses the same rule. |
| D7 (Q4, 2026-11-24) | macOS uses the `ops` export from the start. DVUI keeps `Template.lower_checked(view)`. Note (step DL, 2026-11-26): D7 stays; boink writes the labels into the view of a DVUI template (label scopes and handler labels, `.lowering = .view` in `packages/dvui/boink.zon`), and no `ops`. Inside 3.4: no change to `Dvui.roc`, `packages/core`, the engine or the platform. |

## 3. Design

### 3.1 The schema

One schema per target. It replaces the fixed tables of 1.1.

| Field | Content | Replaces |
|---|---|---|
| `elements` | name; children allowed (void); keeps whitespace; builder (`View.el` with the tbody rule, or `View.node`) | parse.zig:91; gen.zig:2332, 2545, 2627, 3082 |
| `attributes` | per element and global: name; hole kind 11 to 14; encoder (A+); allowed words for a static value | gen.zig:233, 2206-2213 |
| `events` | per element: event names; the `bind:` table (attribute, hole kind, event, payload rule) | gen.zig:2172-2184, 624; lsp_analyze.zig:756-765 |
| `directives` | `class`, `class:`, `style:` on or off | parse.zig:313-326 |
| `subscriptions` | the `<boink:...>` kinds the host has | gen.zig:1112; lsp_analyze.zig:722-728 |
| `imports` | the vocabulary module the generated code imports (for the encoders) | none |

Rules:

- The HTML schema is compiled into boink. With it, every golden of `tests/boink/` and every release wasm stays byte-identical.
- An element or attribute that is not in the schema is a boink error at its `.boink` position (break 4). HTML keeps today's open attribute set (a `data-*` or an unknown attribute stays a plain attribute).
- Hole numbers, handler numbers and the spec records (boink doc 5.10) do not depend on the target. Only the hole kind and the hole code change.

### 3.2 A+: typed attributes

The schema gives a typed attribute an encoder, a Roc function from the value type to `Str`. boink writes the hole as the encoder applied to the user's expression, so a wrong value is a `roc check` error inside the copied user text, and the line map (boink doc 5.9) puts it at the `.boink` line.

| `.boink` | Generated hole (sketch) | Wrong value |
|---|---|---|
| `<vstack width={AtLeast(320)}>` | `boink_str(Mac.length_word(AtLeast(320)))` | `width={320}`: a type mismatch at the `.boink` line |
| `<column width={Fill}>` (DVUI) | `boink_str(Style.size_wire(Fill))` | the same |
| `<vstack align="center">` (static) | the word, checked against the allowed words | `align="middle"`: a boink error |

The encoders exist: upstream `*_word` with their `expect`s, and DVUI's `Style.*_wire`. The vocabulary package must expose them.

### 3.3 Target selection

boink selects the schema per app (one app, one target; D1), by the rule of D6.

### 3.4 DVUI target: the scope under the freeze exception

| In scope | Out of scope (stays frozen) |
|---|---|
| `packages/dvui/boink.zon` (the schema, D5) | new widgets, CSS M4, the deprecation removals |
| expose the `Style.*_wire` encoders the schema names | the `ops` flavor for DVUI (Q4) |
| a `.boink` example and its CI step (`dvui-tpl`) | ports to other OSes |
| fixes that the probes T1 and T2 show the host needs for templates | the renderer, motion, accessibility gaps |
| labels in the view lowering (step DL): the line `.lowering = .view` of the schema; boink writes the scopes into `view` | - |

**Widened 2026-11-26 (user decision, relayed by session 06; step E8.0):** E8, animation on DVUI, is in scope as a proof of the architecture: that the `html.Anim` model and the engine's animation bits carry to a host that is neither the web nor Blitz. Scope: `dvui.Tween` (packages/dvui/Tween.roc), the schema's `.engine = "dvui.Tween"`, the engine animation bits for the `.tree` output, a host tween player (outro, revival, reduced motion), FLIP, and the `expect tween` / `expect leaving` test verbs (design .tmp/design/e8-dvui-tween.md, BOINK_CONSOLIDATE rows E8a to E8e). Parity scripts stay proportionate to a proof: each Anim kind, revival and FLIP once. Everything else in the freeze note stays frozen.

### 3.5 macOS target

```
app.roc + *.boink --boink (macOS schema)--> Roc modules (packages/macos encoders)
        |
        v
Roc app object --- ops / holes / handlers ---> Zig engine adapter (hostlib/engine, .tree output)
                                                   | op buffer: TEMPLATE(prototypes) CLONE TEXT ATTR
                                                   | PROP BOOL ON MOVE REMOVE SUB UNSUB
                                                   v
                                     Swift backend: Applier.swift over the upstream views
                                     (Views, Frames, Lists, Keys, Hover) <--- AppKit events
                                                   | event name + Str payload
                                                   +---> boink_engine_dispatch / fire
```

| Part | Where | From | Notes |
|---|---|---|---|
| Vocabulary | `packages/macos/Mac.roc` | upstream `platform/Ui.roc` (builders as `View.node`, encoders kept with their `expect`s) | typed props with markers, as `Dvui.roc` does |
| Schema | `packages/macos/boink.zon` | upstream docs/architecture.adoc:67-97 and the `*_word` grammars | element names without the `ui-` prefix [proposal; there is no HTML in a macOS template] |
| Roc platform | `platforms/macos/main.roc` | `platforms/desktop/main.roc` and its `ops` flavor | `requires { Model, init!, view }`; target `arm64mac` |
| Engine adapter | `platforms/macos/engine/` | `platforms/desktop/engine/` (op buffer, C ABI `boink_engine_*`) | a new comptime `H` with `.tree` output; TEMPLATE carries prototypes. Expected: no change in `hostlib/engine` [inferred from hostlib/engine/engine.zig:14-30 and the DVUI sink]. The adapter also owns the Roc runtime symbols (`hostlib/alloc.zig`, `roc.zig`), so Swift calls only the engine's C ABI [proposal] |
| Swift backend | `platforms/macos/host/` | upstream `host/` views; new `Applier.swift` in place of `Host.apply`; a hand-written C header for `boink_engine_*` | no roc-signals wire, no `SwiftGlue.roc`, no workers |
| Effects, stage 1 | Swift | upstream timers | `<boink:every>`, `Timer`; enough for counter and todos |
| Effects, stage 2 | after handoff (T17) | open: Swift from upstream (URLSession, files, storage) or the desktop's Rust scheduler, which is cross-built for `aarch64-apple-darwin` [source: docs/gpu/blitz-design.md:1198-1203] | the desktop `Task` model needs fibers; the Mac probe T4f comes first |
| Keys | `packages/macos` schema and the Swift backend | new design (C4) | upstream `Keys.swift` is not copied as it is. T11: a `shortcut` element with a typed `keys` attribute and a `key` event (docs/BOINK_SCHEMA.md 21.2) |
| Animation host part | Swift, Core Animation | new (T18) | upstream ignores TRANSITION too [source: upstream host/Host.swift:350-351] |

### 3.6 Licence and provenance

| Item | Rule |
|---|---|
| `platforms/macos/LICENSE-UPL` | the upstream `LICENSE` (UPL 1.0) as it is, with its copyright line |
| `platforms/macos/THIRD_PARTY_LICENSES.md` | the upstream file, less the entries of parts not copied |
| `platforms/macos/UPSTREAM.md` | the upstream commit used; a table: file here, upstream path, kept, changed or dropped |
| each copied file | a first comment line: `From roc-native-macos <commit>, UPL 1.0 (see platforms/macos/LICENSE-UPL)` |

## 4. Open questions: answers

The user confirmed the proposed defaults of Q1, Q2 and Q4 on 2026-11-24 (D5, D6, D7). No question of this table is open.

| # | Question | Answer (decided 2026-11-24) | Why |
|---|---|---|---|
| Q1 | Schema format: a `.zon` file, or a Roc module of fixed form that boink scans? | Decided (D5). A `.zon` file next to its vocabulary package (`packages/dvui/boink.zon`, `packages/macos/boink.zon`), embedded into boink at build time (`@embedFile`). The HTML schema is a Zig value in boink. The encoders stay in Roc; the `.zon` names them. A golden that uses every typed attribute, then `roc check`, catches a renamed encoder. | Zig reads `.zon` with no new parser; a Roc scanner must follow Roc syntax across nightlies, which is why boink is Zig (boink doc 2). T3 measures the reader size; if T3 shows that `.zon` cannot carry the schema, tell the user before T5. |
| Q2 | How does an app select its target? | Decided (D6). boink infers it from the platform line of `app.roc`: each schema lists its platform paths (`platforms/dvui/main.roc`) and release names. `--target=<name>` overrides. No match: HTML. The language server uses the same inference. | boink reads the app header already (staged copy, boink doc 6). No new file, no line in each `.boink`, and today's apps and goldens do not change. |
| Q3 | New `platforms/macos` or a fork of upstream? | Decided (D3): dissect upstream into this repository. | |
| Q4 | Does macOS need the `ops` export, or is run-time `Template.lower` enough? | Decided (D7). macOS: `ops` from the start, as web and desktop do since boink 0.14.0 (boink doc 5.10). DVUI: keep `Template.lower_checked(view)` (out of the freeze exception). | `ops` carries the labels and the read and write sets of W1 to W7; the `View` tree is not built. A new platform has no reason to take the older path. |

## 5. Plan

### 5.1 Place in the queue

This is a new item after item 6 (animation) of the writes doc queue. Items 4 (D1 to D4, dev mode), 5 (L, the language server) and 6 (A4 to A10) are ahead of it. Reasons:

- T5 to T7 change the same boink tables (parse.zig, gen.zig) that A6 to A10 change for `transition:` and `animate:`. They wait for the boink part of A4 to A10.
- T9 changes `lsp_analyze.zig`; it waits for what is left of item 5.
- The probes T1 to T4 and T4w change no shared file. They may run earlier, when a session is free, as D1 did.
- T4f needs a Mac. It may run whenever a Mac developer is free; its result decides effects stage 2 (3.5, T17).
- T18 waits for A10 of the animation doc.

### 5.2 Steps

Phase a: probes. Phase b: DVUI as the first target. Phase c: macOS. Phase d: acceptance here. Phase e: handoff. Phase f: after the Mac report.

Changes from docs/BOINK_SCHEMA.md (decided 2026-11-25):

| Step | Change |
|---|---|
| T5 | Comes before A6 now: T5 is steps D1 and D2 of BOINK_SCHEMA.md (the general parser, then the schema as `.zon` files, HTML and core). A6 is D3 after them. The "animation boink steps" need of T5 is gone. D1 is done. D2 is done (2026-11-25): T5 is done (BOINK_SCHEMA.md section 11) |
| T3 | The format question is closed: `.zon`, decision D5 (BOINK_SCHEMA.md section 4). T3 keeps only the A+ hand edit and may run any time |
| T9 | The HTML part (completion of prefixes, modifiers and hover from the schema) moves to D2 and D3. T9 keeps target selection in the language server |

| ID | Content | Gate | Owner | Needs |
|---|---|---|---|---|
| T1 | Probe: DVUI `Counter.boink`, no boink change. `experiments/boink-targets/dvui-counter/`: `window`, `column`, `label`, `button onclick`, `checkbox bind:checked`; `app.roc` has `view = Counter.view`. Also try `<text_input bind:value>` and `selected={e}` and record what fails | builds with `boink build` on the DVUI platform; a scripted DVUI run (clicks, toggle) gives the same tree dump as `examples/dvui/counter.roc` for the same steps; the two failures are recorded with their messages; app object size beside the `Dvui.roc` version [measured]. Done 2026-11-25 (cf2805b): `experiments/boink-targets/dvui-counter/RESULTS.md`. Builds and passes: the scripted run gives the same tree dumps as a `Dvui.roc` twin (`counter.roc` with `column` and the checkbox). Text +1,452 B (2.1 %) beside the twin [measured]. Failures: `<text_input .../>` is the tag `text` with an attribute `_input`, with no boink error, and a run-time tree check (`unknown tag <text>`); with an end tag, `TAG MISMATCH`. `selected={pick}` is a `roc check` type mismatch (`boink_flag` needs `Bool`) at the `.boink` line. The table "T6 schema needs" is in RESULTS.md section 4 | this session | - |
| T2 | Probe: hole numbers. Edit the generated module of T1 by hand: kind 12 for `value` on a text input and for `selected`. Confirm that no hole, handler or spec number depends on the tag | a scripted run types into the text input and selects an item, and the model follows; a diff of the generated module shows only the kind numbers changed. Done 2026-11-25 (cf2805b): `experiments/boink-targets/dvui-counter/RESULTS.md` section 3. The scripted run passes (type, pick; the model follows); it passes with kind 11 for `value` too, as the DVUI host treats `value` by name. `value`: only the kind changes. `selected`: the kind and the hole code change (`boink_flag` to `boink_str`), else `roc check` fails. No hole, handler or spec number depends on the tag. A hole number can depend on the kind: boink merges holes with the same code, so from boink (T6) `selected={pick}` and `{pick}` are one hole, and the golden differs from the hand module | this session | T1 |
| T3 | Probe: schema format and A+. Write the DVUI schema as `.zon` and as a fixed-form Roc module; count the reader code of each. Edit one hole by hand to `boink_str(Style.size_wire(e))`, and give it a wrong value | the reader line counts of both forms [measured] confirm D5 (if not, tell the user before T5); `boink check` reports the wrong value at the `.boink` line (the `tests/boink/check_map` method) | this session | T1 |
| T4 | Probe: macOS op stream on Linux. A Zig test instantiates `hostlib/engine` with `.tree` output and a recording `H` that writes op records (TEMPLATE with prototypes), runs counter and todos ops (fixtures as in `hostlib/engine/compile_tree_test.zig`), and replays the records into a canonical dump. It also counts the ops per mount of one todos row and of 1,000 rows (evidence for C1 and C5) | the dump equals `View.render` after each step; the op counts are recorded [measured]; no file of `hostlib/engine` changes (if one must, the desktop session is told first). Done 2026-11-25 (cf2805b): `experiments/boink-targets/macos-ops/` (`ops_test.zig`, `RESULTS.md`). The replay equals a Zig reference render (not Roc `View.render`; that is T13). 1,000 todos rows: 7,000 records = 1,000 CLONE + 3,000 hole writes + 3,000 ON [measured]. C1 and C5 confirmed; both fold in the adapter, no `hostlib/engine` change | this session | - |
| T4w | Probe: the table form of `each_window` (C3). A recording `H` on Linux over a windowed list of 100,000 rows: scroll, insert, remove, filter. Design the op form: a start index and a row count, no px spacers and no filler elements | the records give a start index and a count after each step, and no px value; the replayed rows equal the rows in sight of `View.render`; the change to `packages/core/Lift.roc` (if any) leaves the web and desktop output of `each_window` byte-identical, or the desktop session agrees first. Done 2026-11-25 (cf2805b): `experiments/boink-targets/macos-ops/RESULTS.md` section 4. Today: no (px in STYLE holes, filler and gap elements, no start index) [measured]. With `row = 1`, `stripe = 1` and scroll events in rows, the spacers give the start index and the rows after, with a `px` suffix, no core change (A4). The strict form needs E1 in `Lift.roc` (desktop/core session first). LW1 (2026-11-27, for the `.boink` windowed each): `Lift.each_window` and `Lift.window_scroll` are built on exported helpers, one for each part of the plan: `window_keys`, `window_fill_keys`, `window_top`, `window_bottom` (sizes in rows times `row`, no unit), `window_is_gap`, `window_gap`, `window_scrolled`, `window_pinned`, `window_unpinned`. The plan arithmetic is unchanged, so the output of `Html.each_window`, `Html.window_rows`, `Mac.each_window` and the desktop apps is unchanged (the existing expects and tests pass unchanged) | this session | T4 |
| T4f | Mac probe: fibers under the AppKit run loop. One fiber task (the desktop task model: own stack, yield, resume) that yields across a `Timer` callback in a running `NSApplication`, then resumes and ends | on a Mac: the task resumes and ends, the run loop keeps going, no crash in 100 runs; the stack size and the switch cost are recorded [measured]. If it fails: the log, and effects stage 2 takes the Swift route (3.5)  Done 2026-11-28 on the runner (M5, `c5165fb`, job `probe`): `fiber.zig` has an aarch64-macos switch and `platforms/macos/probe/` runs 100 tasks under a running `NSApplication` across `NSTimer` callbacks. Effects stage 2 takes the Zig scheduler route (M9, `809dd73`): the DVUI scheduler runs under the adapter on the main thread and Swift only performs I/O. | the Mac developer (handover doc, first step) | a Mac |
| T5 | boink: a schema type; today's HTML tables become the HTML schema. No new behaviour | `zig build boink-test`: every golden byte-identical; release wasm of TodoMVC, jsbench and stress byte-identical; new unit tests of the schema lookups | this session | T3; animation boink steps |
| T6 | boink: target selection (Q2) and the DVUI schema (`packages/dvui/boink.zon`). Fixes breaks 1 to 4: `_` in tags, kind 12 for `value` and `selected`, an unknown element or prop is a boink error | new golden `tests/boink/target_dvui` (the T2 module, now from boink) fails before the change; new `tests/boink/err_target_prop`; HTML goldens and wasm byte-identical. Done 2026-11-26 (docs/BOINK_SCHEMA.md 17): the target comes from the platform line (`schema.forFile`, `forApp`; `--target=<name>` overrides; no match: HTML); `packages/dvui/boink.zon` is a closed vocabulary (49 elements, 75 attributes, 13 events, a bind entry per element, `window` events) with `View.node`; `_` is a tag character for every schema; an unknown DVUI element, attribute or event is a boink error at its line. `target_dvui` has 2 holes where the T2 module has 3 (RESULTS.md 3.3). HTML: goldens byte-identical | this session | T5 |
| T7 | boink: A+ encoders and allowed words. DVUI: expose the `Style.*_wire` encoders the schema names | new check-map case: a wrong typed value fails `roc check` at the `.boink` line (fails without the change); a wrong static word is a boink error; HTML byte-identical. Done 2026-11-26 (docs/BOINK_SCHEMA.md 18): a schema entry `typed` gives an attribute a hole pattern (`value` with `{value}`, as the `hole` directives of section 16, so no new gen form) and allowed `words`. The DVUI schema has 30 entries; 22 props get an encoder: `width`, `height` (`Style.size_wire`), `pad` (`Style.edges_wire`), `align`, `align_self`, `justify`, `weight` (`Style.*_wire`), `bg`, `fg` (`Color.to_wire`), the number props (`U32.to_str`, `U8.to_str`, `U16.to_str`), `open`, `branch` (Bool); 14 have words (`weight="bold"` is `UNKNOWN VALUE` at the value). No exposing change was needed: `Style` and `Color` are exported and the encoders are their methods. New cases `check_map_typed`, `err_target_word`, `target_dvui_typed` (every typed prop; `roc check`; a scripted DVUI run). HTML has no `typed` entry: its output does not change | this session | T6 |
| T8 | DVUI adjust (D2 scope): `examples/dvui_tpl/` (counter and todos as `.boink`), CI step `dvui-tpl`, a short note in `docs/dvui/` and the freeze note | the scripted runs of the two apps pass; CI green; nothing outside 3.4 changed. Done 2026-11-26 (docs/dvui/TEMPLATES.md): `examples/dvui_tpl/counter` and `todos` (`app.roc`, `Counter.boink`, `Todos.boink`, a script each). The scripts have every step and expect of `tests/dvui/scripts/counter.txt` and `todos.txt`; the counter's `expect html` dumps are the same; only the `expect calls` values of todos differ. Typed props: static words (`align`, `weight`, `wrap`, `axis`); `bind:value` on `text_input`, `bind:checked` on `checkbox`. Hole calls [measured]: counter 6 in 6 events, as `Dvui.roc`; todos 131 in 19 events against 76 (typing 5 against 1, toggle 7 against 6, remove 5 against 4, theme 9 against 2). Labels and sets cannot be used: DVUI lowers `view` (D7), and boink writes labels only into `ops`, so every template hole reads all. Build step and CI step `dvui-tpl` (`boink build` of each app, the headless host, `--boink-test`, 60 s each). boink fix: `bind:value` on an element with no DVUI bind entry printed `version 1 has .`; it now names the elements (`tests/boink/err_target_bind`). Schema: typed entries for `wrap`, `axis`, `text_align`, `cursor`, `fit`, `placement`, `layout`, `motion` (the `Style.*_wire` encoders of d185d1c; `layout` keeps the word `auto`, which the host accepts), in `tests/boink/target_dvui_typed`. Mutants: a handler in the counter, `bind:checked` in todos, the `motion` encoder: each fails its test | this session | T7 |
| T9 | Language server: tags, attributes, events and words from the schema of the app's target | `zig build boink-lsp-test`: new checks for DVUI completions (DVUI tags, no DOM events) fail without the change; HTML checks unchanged | desktop session (server); this session (schema API) | T6; item 5 |
| T10 | macOS import: take upstream's latest commit; copy the views, stacks, lists, hover and assets Swift files and the `*_word` encoders; do not copy `Keys` as it is (C4: mark it "dropped" or "rewritten" in `UPSTREAM.md`); add the licence files and `UPSTREAM.md` (3.6) | `UPSTREAM.md` names the commit and lists every file; licence files present; no roc-signals name in the copied code (grep). Done 2026-11-26 (platforms/macos/UPSTREAM.md): upstream `1b4142f6f5ceea9915662bfb3568bdb12b0230c9` (2026-11-25), 107 commits after `15f3a0e`. Taken: 5 Swift files to `platforms/macos/host/` (Views 1,106 lines, Frames 275, Lists 338, Hover 99, Assets 187; 4 kept, Lists changed: one comment named the op `INST`); `packages/macos/Words.roc` (changed, from `platform/Ui.roc`: 22 look types, 22 view `*_word` encoders and `hex6`, 5 `expect`s; `roc check` no errors, `roc test` 5 of 5 pass); `LICENSE-UPL` (kept), `THIRD_PARTY_LICENSES.md` (changed: every upstream entry is about a part not taken, so no entry is left). Dropped: `host/Keys.swift` (C4: roc-signals keymaps), the 4 surface encoders (`space_word`, `pacing_word`, `trail_word`, `number_word`; `ui-surface` is not in T10). Check: `scripts/macos-upstream-check.sh` (CI step `macos-upstream`): the commit line, a header line and an `UPSTREAM.md` row for each taken file, the licence files, and no roc-signals name (the engine API, the wire op codes that boink does not have, keymaps, the glue). Mutants: `INST` put back in Lists.swift, `import Engine` in Words.roc, Keys.swift taken as it is, no LICENSE-UPL, no Hover row, a wrong commit in a header: each fails the check | this session | T4 |
| T11 | `packages/macos`: `Mac.roc` (`View.node` builders, typed props, encoders) and `boink.zon`, with the key design of C4 (a schema attribute, or `onkeydown` with a prevent rule). In a list (`{#each}` in a table element), an item with 2 top-level elements is a schema error | `roc test packages/macos` (the ported `expect`s) passes on Linux; the schema golden `tests/boink/target_macos` uses every element and typed attribute and passes `roc check`; new `tests/boink/err_target_item_roots` (an item with 2 top-level elements) fails without the change. Done 2026-11-26 (docs/BOINK_SCHEMA.md 21): `Mac.roc` replaces `Words.roc` (types, encoders, `View.node` builders for 22 elements, typed props with markers, shortcut keys; 10 `expect`s), `main.roc`, `boink.zon` (target `macos`, closed, 37 typed entries; a typed entry can name a `tag`, so `align` and `bezel` have one type per element). C4: the schema attribute, a `shortcut` element with a typed `keys` and a `key` event, because a Roc handler cannot return "prevent" and a prevent rule needs a static key list anyway (21.2). The table rule: `.table = true` on `list`, `TABLE ROW` (21.3). Gates: `roc test packages/macos` (40 of 40), `target_macos`, `err_target_item_roots` (fails with the boink of master and with the rule off), `zig build boink-test`, `boink-lsp-test`; every other golden byte-identical | this session | T7, T10 |
| T12 | `platforms/macos/main.roc`: the Roc platform with the `ops` path (Q4), target `arm64mac` | `boink check` of `examples/macos/counter_tpl` and `todos_tpl` has no errors on Linux; an L3 counter passes `roc check` | Done 2026-11-26: `platforms/macos/main.roc` requires `init!`, `ops` and `view`; `roc_view` is `ops(ctx_for)` (D7), `roc_render` is `View.render` (for the T13 replay), `roc_inspect`, and the drop functions of the desktop (`roc_drop_hole`, `roc_drop_diff`, `roc_drop_keys`, `roc_drop_model`, `roc_drop_str`). `platforms/macos/Host.roc`, stage 1 in the web form (a reply is a boxed function, no fibers): `roc_timer`, `roc_cancel`, `roc_log`, `roc_edit`, and `roc_fail` (a failed reply for HTTP, digest and URL until T17). `Task` and `access!` crash (no tasks until T4f, T17). Target `arm64mac`: `libhost.a`, the app, libobjc and 5 framework stubs from the Mac's SDK; the Swift runtime stubs are for T14. Examples: `examples/macos/counter_tpl`, `todos_tpl` (`.boink`), `counter` (L3, `ops = |c| Template.lower_checked(view, c)`). Gates: `boink check` of both templates and `roc check` and `roc test` of the L3 counter (in `scripts/boink-test.sh`, which now also reads `examples/macos/*/`); `tests/boink/target_macos` checks on `platforms/macos` (21.8 point 1) and has a new step: an app without `ops` fails `roc check`. Mutants: no platform file (all 4 checks fail); the platform without `ops` (it lowers `view`): killed only by the new step. `zig build boink-test` passes; `scripts/perf-record.sh sizes` not run (permission denied; T12 changes no web app, core or host code). Not checked on Linux: the link, the host symbols, any run | this session | T11 |
| T13a | Zig engine adapter `platforms/macos/engine/` (the T4 sink made real, C ABI as `boink_engine_*`) and a build step `macos-engine`; C5 and its 1,000-row gate are in it too | the T4 replay test runs on the adapter (x86_64, Linux) for counter and todos scripts; C2: the record layout gives each list row as a handle range, written in the C header; C5: ON is folded into CLONE, and the replay of 1,000 todos rows with 3 handlers has 0 ON ops (it fails without the fold); `zig build macos-engine -Dtarget=aarch64-macos.15.0` gives `libboink_engine.a`; its undefined symbols are only Roc entry points, the host callbacks and libSystem names; `hostlib/engine` unchanged. Done 2026-11-26 (docs/BOINK_MACOS_HANDOVER.md 1.7): `adapter.zig` (`Adapter(R)`, generic over the Roc ABI), `root.zig` (the glue ABI, the Roc runtime symbols over libSystem `malloc`, the hosted functions of `Host.roc`, 12 C entries), `ops.zig` and `boink_engine.h` (36-byte `boink_op`: TEMPLATE with PROTO, ATTRDEF, HANDLER, SLOT; CLONE with the block handle in d; TEXT, ATTR, PROP, BOOL, STYLE, SUB, UNSUB, MOVE, REMOVE; TIMER, TIMER_CANCEL), `roc_platform_abi.zig` (ZigGlue of `platforms/macos/main.roc`). Gates: `zig build macos-engine-test` (CI step `macos-engine`): the replay of counter and todos equals the reference after every step, events routed only by HANDLER records and the CLONE block handle; C2: 1,001 rows, each the handle range of its CLONE, MOVE and REMOVE in range; C5: 1,000 rows give 3,000 records (1,000 CLONE, 1,000 ATTR, 1,000 TEXT) and 0 ON [measured] (T4: 7,000 with 3,000 ON); stage 1 timers by key and failed replies; the aarch64-macos library has 15 undefined names: 4 Roc entry points, 2 host callbacks (`boink_host_fatal`, `boink_host_log`), 9 libSystem names [measured, `nm_check.zig`, a Mach-O `nm -u` in Zig: GNU nm reads no Mach-O]. Mutants: an ON record per handler (C5 count fails), no block handle in CLONE (routing fails), no list flag in SLOT (C2 fails), an extra undefined name (`getenv`, the symbol check fails). `hostlib/engine` unchanged. The fake Roc of T4 is the reference, not Roc `View.render` (a Linux build of a macOS app is not possible: the platform has the target `arm64mac` only) | this session | T4, T12 |
| T13b | The windowed-list form of T4w on the adapter (C3) | C3: the T4w replay passes on the adapter (a start index and a row count, no px value). Done 2026-11-26 (docs/BOINK_MACOS_HANDOVER.md 1.7): A4, with no change to `packages/core`, `hostlib/engine` or the adapter code. `packages/macos/Mac.roc`: `Mac.ListWindow` (`Lift.Window` in rows), `Mac.list_window(rows)` (`row` 1, `stripe` 1: no filler), `Mac.each_window(props, lens, key, win, item)`: a `list` with `Lift.window_scroll` (the event is "FIRST COUNT" in rows) over `Lift.each_window`, whose spacers are `list-gap` elements with a `rows` hole (kind 11): Lift's spacer text without its `px` suffix. So the records give the start index (the first gap's `rows`), the row count (the `row` children after it) and the rows after (the last gap's `rows`); no value is in points. The record form is in `boink_engine.h` (C3). Gates: `zig build macos-engine-test` has 2 new tests in `adapter_test.zig` (the `Mac.each_window` fixture, the T4w plan): 100 rows (the gap strings of the Mac.roc expects) and 100,000 rows (the T4w steps: mount, 4 scrolls, insert and remove above and in sight, pin and scroll back, unpin, filter). After each step the replay equals the reference render, and the table read from the records alone (gaps plus mounted rows) has the list length, the plan's start index and row count, each mounted row at its index, 0 values that end in `px`, 0 STYLE records, at most 3 gaps [measured]. A one-row scroll is 6 records: 2 CLONE (the place's anchor and its `row` branch), 1 TEXT, 1 REMOVE, 2 ATTR (the gaps) [measured] (T4w variant: 9 records, 2 of them ON). `roc test packages/macos`: 2 new expects (the gaps in rows, no `px`; the pinned row), with the render law. Mutants (each capped): the fixture writes `px` after the count (both C3 tests fail on the px count); the fixture with `stripe` 2 (fillers: both C3 tests fail, on the gap strings and the gap count); Mac.roc without the `px` strip, and Mac.roc with `stripe` 2 (each: 2 of 53 expects fail). `zig build macos-engine -Dtarget=aarch64-macos.15.0` and the symbol check pass (15 names). `zig build boink-test` not run: no schema or golden changes. `scripts/perf-record.sh sizes` not run (permission denied); T13b changes no web app, core or host code. E1 not taken: it changes the `Lift.each_window` spacer contract for web, desktop and DVUI to remove a 2-byte suffix that Mac.roc removes in one line. Not done: the Swift side (T14: `list-gap` makes no view; the list sends `scroll` in rows, A5 and A6; rows send `focusin` and `focusout`). The `.boink` form of a windowed list is LW4 (C3 row); the app `examples/macos/contacts_tpl` (3.1 of the handover) exists since step LW7 (`boink check` on Linux) | this session | T13a |
| T14 | Swift backend: `Applier.swift` (each op of T13), event routing (event name and `Str` payload into `boink_engine_dispatch` and `boink_engine_fire`), the C header, stage 1 effects (timers), and `scripts/macos.sh` (`host`, `build`, `run`; it stops with a message on Linux) | the review of 5.3 row 5, and: C1 (Nodes at CLONE, views and constraints at batch end or on the table's first request for the row); C2 (writes to a row not in sight go to a values array, no Node); C6 (an equal value write is skipped; paint-only attributes are classified and a paint-only batch skips the sync); events that come while a batch applies are queued, as upstream does [source: upstream host/Host.swift:99-130]  Done 2026-11-28 on the runner (macos-ci, no Mac developer): `host/Applier.swift` (M2, `f8a755d`), `App.swift`, `Host.swift` (`6b509a2`), events queued while a batch applies, timers, `scripts/macos.sh` (`host`, `build`, `nm`, then `app`, `spec`, `live`, `timing`, `bundle`; there is no `run` command: `build` gives an executable). C1, C2 and C6 are checked by the specs (counters `views`, `expect-views`, the steps `type`, `select`, `caret`). Gates: the typecheck, host, apps and specs jobs of `.github/workflows/macos.yml`. | this session | T13 |
| T15 | Acceptance here: the checks of 5.3 | all rows of 5.3 pass, with their outputs in the commit message | this session | T14 |
| T16 | Handoff: the package of 5.4. Fill the "state at handoff" table of `docs/BOINK_MACOS_HANDOVER.md` section 1.3 | the guide's commands are checked against the tree by a script (as `scripts/cookbook-files.py` does for the DVUI cookbook); every row of the state table has a state  Done 2026-11-28 (step M20b): `docs/BOINK_MACOS_HANDOVER.md` 1.3 to 1.3b (state, the way to work, what is left) and `platforms/macos/README.md`; `scripts/macos-upstream-check.sh` passes. | this session | T15 |
| T17 | The Mac POC: the Mac developer's agent works to the brief `docs/BOINK_MACOS_HANDOVER.md` (T4f first; then the examples, the benchmark of 5.5 and effects stage 2) and sends one PR | the success criteria of the handover doc section 3; the PR reviewed here  Done in part 2026-11-28 by the Linux sessions with GitHub runners, not by a Mac developer (user decision). Built: M0 `d8d8c40`, M1 `6b509a2`, M2 `f8a755d`, M3 `e59c2d0`, M4 `e6e4620`, M5 `c5165fb`, M6 `ddf8466`, M7 `2049d0a`, M8 `f8628eb`, M9 `809dd73`, M10 `273f05b`, M12 `b1dd20a`, M14 and M15 `87a6716`, M16 `59ec2dc`, M17 `3460f74`, M18 `bb4e626` (fixes `de14d79`), M19 a and c `f75afa6`, M20a `83129d6` (the state table of the handover, 1.3). Scope: `.boink` templates only; L3 for macOS is out of scope (S2 removed). Open: M11 (storage, `stopwatch_tpl`), M13 (files, `file_inspector_tpl`), M19 b and d (audio, ports, starter, player), Metal (D12); the benchmark pass rule of 5.5 is judged on a Mac, and the runner records counts and times (`tests/macos/bench.md`). | the Mac developer; this session reviews | T16 |
| T17s | (user decision 2026-11-28, O10 answered yes; BOINK_MACOS_HANDOVER 1.8) A macOS `.scm` spec runner, so one spec runs on every host: it reads the canonical step lines of `packages/spec` `Emit.driver` as the desktop and DVUI drivers do (docs/BOINK_SPECS.md 6.2, SP3, SP3b), with role locators through the macOS accessibility roles | the macOS host (the Swift backend or a Zig driver on the engine adapter, as `platforms/dvui/host/specsteps.zig`), `scripts/` | the counter spec (`examples/counter/specs/counter.scm`) prints verdict lines equal to `examples/counter/specs/counter.verdict`  Done 2026-11-28, step M3 (`e59c2d0`): the Linux test host and the Swift test host read the canonical lines (host `macos`); 31 specs in 15 apps by M20a (the paragraph below, `docs/BOINK_SPECS.md` 6.3). | the Mac developer, or a later session | T17, SP3b |
| T18 | Core Animation host part: INTRO, LEAVE, REVIVE, FLIP over layer-backed views (in a table: `removeRows(withAnimation:)`, then `boink_left` at once); non-CSS spec kinds (fade, slide, scale, with a duration) in the macOS schema; reduced motion from NSWorkspace | on a Mac: the animation tests of the animation doc that have a macOS form pass; an interrupted LEAVE revives from the presentation-layer value; HTML goldens and wasm byte-identical  Done 2026-11-28: T18a hooks and records and T18b `MacAnim` with the schema (M14, M15, `87a6716`); T18c the Core Animation player `host/Anim.swift` and T18d `fade_tpl` (M16, `59ec2dc` to `4d2daa3`). Values at fixed times are checked on a fake clock (`expect-anim`, `expect-leaving`; the Linux evaluator `anim_eval.zig`, the layer's `timeOffset` on the runner; `fade.verdict` has 47 checks), with a revive, a FLIP of a keyed each and reduced motion (duration 0). Open: the rotation sign and the FLIP axis direction are checked by ratios only; the rule that a windowed each emits no animation record for rows mounted by scrolling (user decision 2026-11-28) is not built (handover 1.3b). | the Mac developer, or a later session | A10, T17 |

T17s, step M3 (2026-11-28; the runner grew with each later step, and docs/BOINK_SPECS.md 6.13 is the whole description): built as docs/BOINK_SPECS.md 6.3 says (the Linux test host and the Swift test host read the canonical lines, host `macos`; `zig build macos-linux-spec`, `scripts/macos.sh spec APP NAME`). The counter spec cannot run unchanged: the macOS tree has no `div`, so its macOS twin is `examples/macos/counter_tpl/specs/counter.scm`.

Shared-engine rules for every step: the HTML target keeps every golden and every release wasm byte-identical; any change in `hostlib/engine`, `packages/core` or the op codes is told to the desktop session before it lands.

### 5.3 Acceptance on this machine ("it makes sense")

| # | Check | Command (sketch) | Expected | Runs here |
|---|---|---|---|---|
| 1 | Generated code for macOS types | `boink check examples/macos/counter_tpl/app.roc`, the same for `todos_tpl` | no errors; `roc check` needs no host binary [inferred] | yes |
| 2 | Encoders | `roc test packages/macos` | the ported `expect`s pass | yes |
| 3 | Op stream | the T13 replay test | the dump equals `View.render` after every step | yes |
| 4 | Cross-compile | `zig build macos-engine -Dtarget=aarch64-macos.15.0` | expected to work: a static library needs no SDK, and the same engine is already built for `aarch64-apple-darwin` inside the desktop `libhost.a` [source: docs/gpu/blitz-design.md:1198-1203] | yes |
| 5 | Swift review | a read of `platforms/macos/host/` | every op code of T13 has a case; every schema element has a view in `makeView`; every schema event is sent by its view; all UI work on the main thread; ownership of each string from the op arena is clear; no roc-signals name; licence lines present | yes (read only: no AppKit on Linux) |
| 6 | Guide | the T16 script | each command and path in the guide exists | yes |
| - | Compile Swift, link the app, run it | `scripts/macos.sh build` | not possible here: no Swift with AppKit. The desktop link also stops at libobjc and the frameworks [source: docs/gpu/blitz-design.md:1203] | no |

### 5.4 Handoff package

The brief for the Mac developer's agent is `docs/BOINK_MACOS_HANDOVER.md`. It holds the success criteria of the macOS POC (its section 3: every upstream example as a boink app, one or two in L3 form, the benchmark of 5.5, C1 to C6), the deliverable (one PR), the steps and the feedback checklist. The table below lists what T16 adds to the tree for it.

| Part | Content |
|---|---|
| Brief | `docs/BOINK_MACOS_HANDOVER.md`; T16 fills its "state at handoff" table |
| Guide | `platforms/macos/README.md`: requirements (Apple silicon, macOS 15 or later, Xcode command line tools, the pinned Roc and Zig), the repository layout, how the parts fit (3.5) |
| Commands | `scripts/macos.sh host` (Swift and the Zig engine into `platforms/macos/targets/arm64mac/libhost.a`); `boink build examples/macos/counter_tpl/app.roc`; `scripts/macos.sh run counter_tpl`; the same for `todos_tpl`; how to write a new `.boink` app |
| Expected results | per app: the window, what each click changes, the console lines; a screenshot list to send back |
| Untested | everything of 5.3 row "no": the Swift build, the link, every run; T4f; stage 2 effects are not built; animation (T18), accessibility and dev mode are not done for macOS |
| Feedback checklist | in the handover doc, section 6 |

### 5.5 Mac benchmark (acceptance on the Mac)

Run on the Mac by the T17 agent. Both stacks run on the same Mac, with the same per-turn split: engine ms, apply ms, layout ms (upstream has `ROC_BENCH=1` [source: upstream host/Host.swift:160-171]).

| Item | Content |
|---|---|
| Apps | upstream `bench/rows`, `bench/grid` and `examples/todos`, each written again as a `.boink` app |
| Scenarios | mount 1,000 rows; type 1 character in a field in a 1,000-row list; swap 2 rows; toggle a filter; scroll a windowed list of 100,000 rows; the 10k frame grid; time to first window; RSS; binary size |
| Counters (both stacks) | `makeView`, constraint activations, `insertRows`, `removeRows`, `moveRow`, `stringValue` sets |
| Pass rule | AppKit mutation counts equal or lower than upstream; total per turn at most 1.2 times upstream; engine plus apply under 2 ms at 1,000 rows |
| On a fail | a finding in the PR with the numbers; it does not block the PR |

## 6. Risks

| Risk | Effect | Answer |
|---|---|---|
| The schema refactor changes HTML output | goldens or wasm change | T5 is a pure move, gated on byte-identity |
| Upstream changes between `15f3a0e` and the import | the line counts and file names of 1.4 move | T10 records the commit used and lists the files |
| Roc's ABI on aarch64-macos differs from x86_64 Linux for the engine's Roc calls | crashes on the Mac only | the desktop engine already uses the same calls on that target [source: docs/gpu/blitz-design.md:1203]; the feedback checklist asks for the first crash log |
| Nobody runs the Swift before handoff | errors found late | small stage 1 (counter, todos, timers); a review checklist; the Mac report is a gate (T17) |
| DVUI work grows past the target | the freeze is broken in effect | the scope table of 3.4; T8 gate |
| Mount churn: views and constraints made at CLONE, then replaced by the mount ATTR ops | slow mounts | C1; T4 counts the ops; T14 review |
| One ON per handler per block | 3,000 ops for 1,000 rows | C5; T13 gate |
| `each_window` sends px spacers and fillers | false table rows | C3; T4w; T13b (`Mac.each_window`) |
| Keys copied as they are | dead code that expects roc-signals keymaps | C4; T10, T11 |
| The engine echoes a typed value | the caret jumps | C6; T14 review; the Mac checklist "keeps focus and cursor" |
| Fibers do not run under the AppKit run loop | the desktop task model does not carry over | T4f, early on the Mac; else effects stage 2 in Swift |
| The animation host contract is CSS | no macOS animation | T18 after A10 |
| The macOS stack is slower than upstream | the alternative is not worth it | the Mac benchmark (5.5): numbers in the PR |
