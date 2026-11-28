# Boink on macOS: handover brief for the Mac developer's agent

Status: brief, 2026-11-24. Revised 2026-11-28 (master `98ae9f0`): the state table of 1.3 has the states of the tree, and section 1.8 lists the features added since 2026-11-24 with what a macOS host must do for each. Written on Linux. T10 to T13 of `docs/TEMPLATE_TARGETS.md` are built; T14 to T16 are not. Step T16 checks the table of 1.3 again before handoff. If a row of 1.3 has no state, ask the repository owner before you start.

Reader: a coding agent (Claude Code or similar) on an Apple silicon Mac, working for a developer who did not take part in the Linux work. This file stands alone. Read it all before you plan.

Evidence labels: [source: file:lines] read in the named code or doc; [measured] counted or run; [inferred] reasoning, not checked.

## 1. Purpose and context

### 1.1 What boink is

| Item | Fact |
|---|---|
| Name | Boink: the Shpadoinkle architecture in Roc. "Shpadoinkle" names only the architecture; every package, tool and symbol is `boink` [source: README.md:3, :9] |
| Model | A view is a pure function of one model; a handler is a continuation (`Model -> Model`); no `Msg`, no `update` [source: README.md:9] |
| Layers | 1: platform (block runtime, host); 2: core (`packages/core`: `View`, `Lift`, `Lens`, `Ctx`, `Await`, `Io`, `Writer`, `Template`); 3: frontend vocabulary (`packages/html` for the web, `packages/macos` here) [source: README.md:13-19] |
| Engine | One shared engine in Zig (`hostlib/engine`): op list, blocks, keyed reconcile (LIS), subscriptions, tasks, leaving blocks, derived values (op 16), await blocks (op 17). Its update method is "precompiled hole tracking": write sets against the read sets of the holes, as H1 set ids (`u32`), narrowed at run time by arm reports (V). A host is a comptime parameter `H`; the output is `.html` or `.tree` [source: hostlib/engine/engine.zig:14-61; hostlib/engine/compile.zig:1-30, :51-82] |
| Templates | `.boink` files (Svelte-like, with Roc expressions), compiled by `boink` (Zig, `zig/boink/`, version 0.17.0) into Roc modules. `boink build app.roc` compiles the templates, runs `roc build` and maps errors back to `.boink` lines (`docs/TEMPLATES_DESIGN.md` 5.9, 6) |
| L3 | The same apps written by hand in Roc with the builders of a vocabulary package and `Lift`/`View`, with no `boink` |
| Hosts today | web (wasm), desktop (Blitz, Linux), DVUI (frozen; its templates are a freeze exception, `docs/TEMPLATE_TARGETS.md` 3.4). macOS is new |

### 1.2 What the Linux session built for macOS

The design is `docs/TEMPLATE_TARGETS.md`: a schema per target (D5: a `.zon` file per vocabulary package), the target from the platform line of `app.roc` (D6), the `ops` export for macOS (D7), and the macOS stack of its section 3.5:

```
app.roc + *.boink --boink (macOS schema)--> Roc modules (packages/macos encoders)
        |
        v
Roc app --- ops / holes / handlers ---> Zig engine adapter (platforms/macos/engine, .tree output)
                                             | op buffer: TEMPLATE CLONE TEXT ATTR PROP BOOL ON MOVE REMOVE SUB UNSUB
                                             v
                               Swift backend (platforms/macos/host): Applier.swift over the
                               upstream AppKit views  <--- AppKit events ---> boink_engine_dispatch / fire
```

The AppKit views come from roc-native-macos (https://github.com/lukewilliamboswell/roc-native-macos, UPL 1.0). Its engine (roc-signals) is not used: the shared boink core and engine replace it.

| Step (TEMPLATE_TARGETS 5.2) | Content | Runs on Linux? |
|---|---|---|
| T4, T4w | recording-host probes: op stream of counter and todos; table form of `each_window` | yes |
| T10 | import of the upstream Swift views, encoders, licence files, `platforms/macos/UPSTREAM.md` | copy only |
| T11 | `packages/macos`: `Mac.roc` (builders, typed props, encoders) and `boink.zon` | `roc test`, `roc check` |
| T12 | `platforms/macos/main.roc` and `Host.roc` (Roc platform, `ops` path, target `arm64mac`); `examples/macos/counter_tpl`, `todos_tpl`, `counter` (L3) | `boink check`, `roc check`, `roc test`; no host, no link |
| T13 | Zig engine adapter `platforms/macos/engine/`, `zig build macos-engine` | replay test; cross-build of `libboink_engine.a` |
| T14 | Swift backend: `Applier.swift`, event routing, C header, timers; `scripts/macos.sh` | read only (no AppKit on Linux) |
| T15 | acceptance on Linux: TEMPLATE_TARGETS 5.3 | yes |
| T16 | this brief and `platforms/macos/README.md` | yes |

`{#await}` (docs/TEMPLATES_DESIGN.md 4.3) works on macOS since step M10 (AW6 step 6.5b, 2026-11-28): `.awaits = true` in `packages/macos/boink.zon`; `platforms/macos/main.roc` passes `ops` a settle that lowers the part (`Template.settled_await_checked`, the desktop ops flavor) and hands its table to `Host.settle!` (`roc_settle`); the engine adapter's `startAwait` hook makes the pending part's block the owner of the await's task (a freed block cancels it, R6), and `tasks.zig` `settle` swaps the part in on the main stack (`Engine.settle`). The static render is in law mode, with `lawPage`. Tests: goldens `tests/boink/target_macos_await` and `target_macos_await_each` (roc check, roc test), `examples/macos/search_tpl` with `tests/macos/search.steps` and `specs/search.scm`. Before M10 an `{#await}` was the error `AWAIT TARGET` (AW6.5a).

### 1.3 State at handoff

The states below are those of master `98ae9f0` (2026-11-28), read from the tree and `git log`. T16 checks them again. Trust this table over the plan: the plan may be ahead of the tree.

| Part | Path | State | Commit | Note |
|---|---|---|---|---|
| Schema support in boink (T5 to T7) | `zig/boink/src/` | done | `eb61650` (T5 = D2), `72bd06c` (T6), `55cd2f4` (T7) | |
| T4 op-count numbers (C1, C5 evidence) | TEMPLATE_TARGETS 5.2 T4 | done | `a973ffd` | probes in `experiments/boink-targets/macos-ops` |
| T4w windowed-list form (C3) | `packages/macos/Mac.roc` (`each_window`), the T13b and LW4 tests in `platforms/macos/engine/adapter_test.zig`, the `.boink` form (`tests/boink/target_macos_window`), the app `examples/macos/contacts_tpl` (LW7) | done on Linux | `a973ffd` (T4w), `7180aaf` (T13b), `417afa5` (LW4), `f2d69fa` (LW7) | the Swift side (T14) is not written |
| Upstream import, upstream commit used | `platforms/macos/UPSTREAM.md` | done | `85b8dbe` | upstream `1b4142f`; CI step `macos-upstream` checks it |
| Vocabulary and schema | `packages/macos/Mac.roc`, `packages/macos/boink.zon` | done | `e4c7295` (T11) | `awaits = false` since `c85b9e8`; `window` entry since `417afa5` |
| Key design (C4) | `packages/macos/boink.zon` | done (design and schema) | `e4c7295` | the applier part is T14 |
| Roc platform | `platforms/macos/main.roc` | done (stage 1) | `b582e68` (T12) | `ops` takes the settle argument since `94cd394` (AW3) |
| Zig engine adapter, ON folded into CLONE (C5) | `platforms/macos/engine/` | done (stage 1) | `f87a085` (T13a), `7180aaf` (T13b) | CI step `macos-engine`; no animation or await hooks (1.8) |
| Swift backend | `platforms/macos/host/` | partial | `85b8dbe` | only the 5 upstream files of 1.4; no `Applier.swift`, no event routing (T14) |
| Build script | `scripts/macos.sh` | not started | | T14 |
| Example `counter_tpl`, `todos_tpl` | `examples/macos/` | done (`boink check`, `roc check` on Linux) | `b582e68` | also `counter` (L3) and `contacts_tpl` (`f2d69fa`); never run |
| Guide | `platforms/macos/README.md` | not started | | T16 |
| Effects stage 2 (HTTP, files, storage) | none | not started | | decided by T4f (5.2) |
| Tasks and `{#await}` on macOS | `platforms/macos/engine/tasks.zig`, `adapter.zig` `startAwait` | done (M9 tasks, M10 awaits) | | R9 snapshots, `<boink:effect>` task nodes open |
| Animation host part (T18) | none | not started | | A10 is done (`f6a6820`); T18 waits for T17 (TEMPLATE_TARGETS 5.2). E8a (`2b6780c`) gives the `.tree` templates their animation bits |

### 1.4 Not tested: never compiled on a Mac

| Item | Why it may fail |
|---|---|
| Swift compile of `platforms/macos/host/` | written on Linux with no Swift compiler with AppKit |
| Link of the app (Zig engine, Roc app object, Swift, frameworks) | the Linux link stops at libobjc and the frameworks [source: docs/gpu/blitz-design.md:1203] |
| Every run: window, events, lists, timers | no AppKit on Linux |
| Roc calls on aarch64-macos | the same engine calls are built for `aarch64-apple-darwin` in the desktop host, but not run [source: docs/gpu/blitz-design.md:1198-1205] |
| Fibers (the desktop task model) under the AppKit run loop | never run on macOS (probe T4f) |
| Upstream changes after `1b4142f` | T10 imported `1b4142f` (2026-11-25), 107 commits after `15f3a0e`, the commit of the design (`platforms/macos/UPSTREAM.md`); upstream may be ahead again (table below) |

Line counts of the upstream host files [measured, `wc -l`]:

| Upstream file | At `15f3a0e` (design) | At `1b4142f` (T10) | Here |
|---|---|---|---|
| `host/Views.swift` | 1,058 | 1,106 | taken, kept |
| `host/Frames.swift` | 275 | 275 | taken, kept |
| `host/Lists.swift` | 329 | 338 | taken, changed (one comment) |
| `host/Hover.swift` | 99 | 99 | taken, kept |
| `host/Assets.swift` | 176 | 187 | taken, kept |
| `host/Keys.swift` | 230 | 230 | dropped (C4) |
| `host/Host.swift` | 468 | 532 | not taken: `Applier.swift` replaces `Host.apply` (T14) |
| The 5 taken files | 1,937 | 2,005 | |

### 1.5 Read these first

| Document | Sections | Why |
|---|---|---|
| `docs/TEMPLATE_TARGETS.md` | 1.4, 1.5 (comparison, C1 to C6), 2 (decisions D1 to D7), 3.5, 3.6, 5.2 (T4f, T13, T14, T17, T18), 5.5 (benchmark) | the design you finish |
| `docs/TEMPLATES_DESIGN.md` | 4 (the language; 4.3 `{#await}`, 4.5 handler statements, 4.8 task writers), 5.9 (line map), 5.10 (ops export), 5.13 (windowed list), 6 (build) | `.boink` and `boink` |
| `docs/BOINK_SCHEMA.md` | 20.1 (`awaits`), 21 (the macOS schema), 22 (`window`) | the schema fields of `packages/macos/boink.zon` |
| `docs/BOINK_WRITES.md` | 3 (labels, write descriptors, edit reports), 7 (steps) | sets and edits, which the macOS engine uses as is |
| `docs/BOINK_RUN_WRITES.md` | 3 (arms and arm reports) | run-time write sets; they reach the engine through `roc_edit` |
| `docs/BOINK_TASK_WRITES.md` | 3 (writers: `io : Io({})`, `Writer(T)`, `ctx.at`), 4.3 (await in engine and core), "User decisions after Y0, Y0b and AW0b" | what tasks and `{#await}` need from a host (T17, AW6) |
| `docs/BOINK_SPECS.md` | 1, 3, 6.2 | the `.scm` spec format and the four runners; a macOS runner is planned (T17s, O10) |
| `docs/ANIMATION_DESIGN.md` | 4 (engine and ops), 5 (host contract) | for T18 only; A10 is done, but T18 comes after T17: do not start it in this PR |
| `docs/ANIMATION_ENGINES.md` | 6.4 (macOS fit) | for T18 only: the `MacAnim` engine module and the Core Animation players |
| `platforms/macos/UPSTREAM.md` | all | which upstream file became which file here |
| upstream `docs/architecture.adoc` | views, layout, lists, keys | how the views work |

### 1.6 The Roc platform interface (T12)

`platforms/macos/main.roc` and `platforms/macos/Host.roc` are the authority. The host (T13 adapter and T14 Swift) must define each hosted symbol and may call each provided symbol.

| Kind | Symbol | Roc side | Note |
|---|---|---|---|
| requires | `init!`, `ops`, `view` | the app | `ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)` is the op list (D7): `Foo.ops` of a `.boink` module, or `\|c, _\| Template.lower_checked(view, c)` in an L3 app. An app without `ops` fails `roc check` [source: platforms/macos/main.roc:18-22] |
| provides | `roc_init` | `init!` of the app with the `Ctx` of block 0 | gives `Box(Model)` |
| provides | `roc_view` | `ops(ctx_for, \|_, _\| {})` | the template ops; the `View` tree is not built. The second argument is the settle of an `{#await}` part (AW3); the macOS platform has no await yet, so it settles nothing [source: platforms/macos/main.roc:79] |
| provides | `roc_render` | `View.render(view, model)` | the static markup, for the T13 replay and scripted runs |
| provides | `roc_inspect` | `Str.inspect(model)` | for `expect model` in test scripts |
| provides | `roc_drop_hole`, `roc_drop_diff`, `roc_drop_keys`, `roc_drop_model`, `roc_drop_str` | no work | as on the desktop: their types make the glue emit the layouts of `Template.Call` and `Template.Pair` |
| hosted | `roc_timer` | `Host.timer!(block, key, ms, reply)` | `ctx.after!`, `now!`, `debounce!`; a new timer with the same key replaces the old one |
| hosted | `roc_cancel` | `Host.cancel!(key)` | `ctx.cancel!` |
| hosted | `roc_log` | `Host.log!(text)` | `ctx.log!` |
| hosted | `roc_edit` | `Host.edit!(name, numbers)` | the edit report of the running handler (W5) and its `arm <mask>` report (V2), for the engine (`Ctx.say!` kind 10, main.roc:111). Keep passing kind 10: DVUI drops it and loses the run-time sets |
| hosted | `roc_fail` | `Host.fail!(block, reply)` | HTTP, digest and URL effects in stage 1: the host calls the reply after the turn with status 0 |
| target | `arm64mac` | `libhost.a`, the app, `libobjc.tbd`, `AppKit.tbd`, `CoreFoundation.tbd`, `CoreGraphics.tbd`, `Foundation.tbd`, `QuartzCore.tbd` | in `platforms/macos/targets/arm64mac/` (git-ignored); the Swift runtime stubs are not in the list yet: add them when the link first runs (T14, O3) |

A reply is a boxed function, as on the web platform: the host calls it with `{ model, env, status, headers, body, time, value }` and keeps the model it gives. There are no fibers in stage 1: `Task` (`ctx.run!`, `ctx.at(...).run!`, task nodes such as `<boink:effect>`) and `Ctx.access!` crash with a message [source: platforms/macos/main.roc:104, :117]. Effects stage 2 (T17) adds hosted functions here. The web, desktop and DVUI platforms also host `roc_settle` (AW2); `scripts/hosted-check.py` checks that their hosts define it. The macOS platform does not declare it yet (1.8).

### 1.7 The engine adapter (T13)

`platforms/macos/engine/` is the Zig engine adapter: the shared engine (`hostlib/engine`, not changed) with `.tree` output, built as `libboink_engine.a`. `boink_engine.h` is the C ABI; the Swift backend (T14) imports it. `ops.zig` and `root.zig` are the source of the header.

| Part | File | Content |
|---|---|---|
| Adapter | `adapter.zig` | `Adapter(R)`, generic over the Roc ABI: the engine options, the op buffer writes, C5, the replies of stage 1 |
| Library | `root.zig` | `Adapter` over the glue; the Roc runtime symbols (`roc_alloc` and the others, over libSystem `malloc`); the hosted functions of `Host.roc`; the C entries |
| Records | `ops.zig`, `boink_engine.h` | the 36-byte `boink_op` and its codes |
| Glue | `roc_platform_abi.zig` | `roc glue platforms/desktop/glue/ZigGlue.roc` of `platforms/macos/main.roc` |
| Tests | `adapter_test.zig`, `nm_check.zig` | the T4 replay on the adapter with a fake Roc; the symbol check of the aarch64-macos library |

Engine options: sets on, gates off, the convention check a start flag (`BOINK_START_CHECK`), no style groups, no animation hooks (T18; since M14 they are there), no `startAwait` hook (AW6.5b; since M10 it is there), and a mount does not write a false boolean [source: platforms/macos/engine/adapter.zig:25-28, :113-125]. The leftover `hint_quiet` option is removed (2026-11-28; the engine has read none since C4c).

| Entry | Use |
|---|---|
| `boink_engine_start(flags, len, start_flags)` | once: `roc_init`, `roc_view`, compile, mount the root |
| `boink_engine_dispatch(block, handler, data, len)` | an event: the block handle of the node's CLONE, the index of its HANDLER record |
| `boink_engine_fire(block, sub, data, len)` | a subscription (a SUB record) |
| `boink_engine_timer(id, now_ms)` | a TIMER record is due |
| `boink_engine_ops`, `boink_engine_arena`, `boink_engine_ops_clear` | the batch of the last entry |
| `boink_engine_render` | `View.render` of the model (scripted runs, the replay law) |
| `boink_engine_check_report`, `boink_engine_live`, `boink_engine_live_blocks`, `boink_engine_deinit` | the check, liveness, the end |
| `boink_host_fatal`, `boink_host_log` | the two host callbacks Swift defines |

| Condition | What the records give |
|---|---|
| C1 | a CLONE makes nodes from the template's PROTO and ATTRDEF records; the mount writes follow; the applier makes views at the batch end (T14) |
| C2 | a SLOT with d=1 names a list's child template; a row is a CLONE of it, the handle range base .. base + n protos - 1; MOVE and REMOVE of a row stay in its range |
| C5 | no ON record: CLONE d is the block handle, the template's HANDLER records name the handlers |
| SLOT kinds | `boink_engine.h:136-146` names kinds 0, 1, 2, 4, 5, 6, 16 (`BOINK_SLOT_DERIVE`) and 17 (`BOINK_SLOT_AWAIT`, named 2026-11-28; a test pins the values to the engine's). The engine's slot kinds 16 (a derived value, K1 and K2) and 17 (an await block) reach the SLOT records too slot kinds 16 (a derived value, K1 and K2) and 17 (an await block), which reach the SLOT records too [source: hostlib/engine/compile.zig:1284-1285]. The applier must accept them as anchors with no view (1.8); use the names, not the numbers |
| C3 | a windowed list (`Mac.each_window`, T13b): the `list` children are `row` and `list-gap` elements; a `list-gap` with `rows` = n is n table rows not mounted (no view). The first gap's `rows` is the start index, the `row` children after it are the rows in sight, the last gap's `rows` is the rows after them; `numberOfRows` is the sum. No value is in points |

Commands: `tools/zig/zig build macos-engine` (default target `aarch64-macos.11.0`; `-Dtarget` and `-Dmacos-optimize` change it) and `tools/zig/zig build macos-engine-test` (on any machine).

Windowed lists (C3, T13b). `Mac.each_window(props, lens, key, win, item)` with `Mac.list_window(rows)` in the model: `Lift.each_window` with `row` 1 and `stripe` 1, so the spacers count rows and there is no filler. The adapter code did not change. What the Swift applier (T14) must do:

| Part | What to do |
|---|---|
| `list-gap` | make no view; keep its `rows` as a run of rows not mounted |
| table index | walk the list children: a gap adds its `rows`, a `row` is the next index |
| a CLONE of a place | a template with one anchor (no view); the `row` or `list-gap` is the CLONE of a switch branch before it |
| `scroll` | send "FIRST COUNT": the first row in sight and the number of rows in sight; send it again after the row count changes (A5) |
| insert or remove outside the window | `noteNumberOfRowsChanged` and a reload of the rows in sight, or `reloadData` above 64 changes (A6) |
| focus | a row sends `focusin` and `focusout`, so the focused row stays mounted when it scrolls out |

Records of the T13b test (100,000 rows, 30 rows in sight, overscan 4) [measured]:

| Step | start | rows in sight | len | Records | CLONE | REMOVE | ATTR | TEXT | gaps |
|---|---|---|---|---|---|---|---|---|---|
| mount | 0 | 35 | 100,000 | 131 | 71 | 0 | 2 | 35 | 2 |
| scroll 50000 | 49,996 | 39 | 100,000 | 154 | 78 | 35 | 2 | 39 | 2 |
| scroll 50001 (1 row) | 49,997 | 39 | 100,000 | 6 | 2 | 1 | 2 | 1 | 2 |
| scroll 50005 (4 rows) | 50,001 | 39 | 100,000 | 18 | 8 | 4 | 2 | 4 | 2 |
| scroll 99970 (end) | 99,966 | 34 | 100,000 | 143 | 68 | 39 | 2 | 34 | 2 |
| insert above | 99,966 | 35 | 100,001 | 3 | 2 | 0 | 0 | 1 | 2 |
| remove above | 99,966 | 35 | 100,001 | 1 | 0 | 1 | 0 | 0 | 2 |
| pin, scroll back | 49,996 | 39 + 1 | 100,000 | 158 | 80 | 33 | 3 | 39 | 3 |
| unpin | 49,996 | 39 | 100,000 | 3 | 0 | 2 | 1 | 0 | 2 |
| filter: every 3rd row | 33,334 | 0 | 33,334 | 41 | 0 | 39 | 2 | 0 | 2 |

The CLONE count is 2 for each row (the place's anchor and its `row`) plus the root at mount. Every step: 0 ON, 0 STYLE, 0 values in points.

The `.boink` form (LW4, docs/TEMPLATES_DESIGN.md 5.13). A `.boink` app writes the windowed list as a keyed each with `window=` in a `list`, and keeps a `Mac.ListWindow` in the model:

```
<list>
	{#each contacts as c (c.id) window={win}}
		<row><text>{c.name}</text></row>
	{/each}
</list>
```

| Part | Rule |
|---|---|
| Model | `win : Mac.ListWindow`, set in `init!` with `Mac.list_window(rows)` |
| Place | the each is the only child of a `list` (`WINDOW PLACE` if not) |
| Output | the C3 form of `Mac.each_window`: a top `list-gap`, the rows each (a switch of the item and a gap `list-gap`), a bottom `list-gap`; each gap has a `rows` hole (kind 11) with no unit. The `list` has the scroll handler (mode 4, it writes only the window) |
| Not in the form | fillers (`fill` is false), (the focus pin: the macos schema entry has `pin`, `focusin` and `focusout` on the item's root `row`, since M6) |
| Tests | golden `tests/boink/target_macos_window` (`roc test`: the gaps of the `Mac.each_window` expects, parity with `Mac.each_window`); `zig build macos-engine-test`: the two LW4 tests replay the op list of that golden's `Rows.roc` (read when the test compiles) for the T13b steps, with the same table checks; a one-row scroll is 6 records, as T13b [measured] |
| `keep_if` (LW6) | `{#each contacts.keep_if(\|c\| matches(query, c)) as c (c.id) window={win}}`: the window counts the kept rows; a scroll runs the filter 3 times over the list (keys, top, bottom) [measured, the adapter test] |
| App (LW7) | `examples/macos/contacts_tpl`: 10,000 contacts, a `text-field` search (`bind:value={query}`), the windowed list in a `list` (`Mac.list_window(30)`), a row `onselect` selection (an outer field `sel`), a detail pane with a rename field. `zig build boink-test` runs `boink check` on it (with `roc check`); the window steps of the Swift side (T14: `list-gap` makes no view, the `list` sends `scroll` in rows) are not checked on Linux. The web twin `examples/contacts_tpl` runs in the browser suite |

### 1.8 Features added since 2026-11-24, and what a macOS host does for each

The shared parts changed a lot after the first version of this brief. Most changes need nothing from the macOS host: the adapter takes the shared engine as it is. The table says, per feature, what the macOS host must do, what it may skip, and where the plan is. "Must" is for the PR of section 4. "Later" is a plan row after it.

| Feature | Plan row, doc | State on macOS | macOS host |
|---|---|---|---|
| Consolidation: `focus_keyed`, the `each_with` fingerprint, the `Html` gates and `quiet` are gone | C1 to C5, `docs/BOINK_CONSOLIDATE.md` | nothing to port: the adapter has gates off and no quiet path | Must: nothing. `BOINK_MODE_QUIET` (2) stays valid with UP only (`on_select`) [source: hostlib/engine/compile.zig:117-128] |
| DVUI labels (the view lowering writes label scopes) | DL, `docs/BOINK_SCHEMA.md` 20 | not used: macOS takes the op list (`lowering` is the default `ops`) | Must: nothing |
| Write-set ids: handler write sets are `u32` set ids (`writeSet`, `joinSets`), no ABI change | H1 | in the engine; a reply keeps its set as a `u64` (`Reply.deps`) [source: platforms/macos/engine/adapter.zig:325] | Must: keep `deps` opaque. Later: read pages (H3, not built) change the engine only |
| Run-time write sets: an `arm <mask>` report narrows the set of a handler | V0 to V4, `docs/BOINK_RUN_WRITES.md` 3 | works: `Ctx.say!` kind 10 reaches `roc_edit` and the engine | Must: keep `roc_edit` as it is |
| Explicit handler parameter: `onclick={\|_\| ...}`, `oninput={\|e\| ...}`; no implicit `event` | HP, `docs/TEMPLATES_DESIGN.md` 4.5 | the macOS examples use it | Must: write every new handler this way; a handler without `\|...\|` is the boink error `HANDLER PARAMETER` |
| Handler bodies are Roc blocks (`match`, `if`, `for`, `var`); boink rewrites only the write leaves | R0, R1, `docs/BOINK_HANDLER_BODIES.md` 3, 9 | boink only | Must: nothing in the host. Use `match` freely in `.boink` handlers |
| Derived values: op 16, a slot of kind 16 holding its table; `View.computed` (L3) mounts a child that the engine compiles at run time | K1, K2 (done); K3 `{@derived}` in boink (not built), `docs/BOINK_CONSOLIDATE.md` 11 | in the shared engine; no macOS test runs one. Only an L3 app with `View.computed` makes one today | Must: accept a SLOT of kind 16 as an anchor with no view; a run-time template comes as a TEMPLATE record before its first CLONE, as any other [inferred: hostlib/engine/engine.zig:186-190, :942] |
| Await blocks: `{#await}`, op 17, `View.Await`, `ops` takes the settle argument | AW0 to AW7, `docs/BOINK_TASK_WRITES.md` 4.3 | boink error `AWAIT TARGET` (`awaits = false`) | Must: accept a SLOT of kind 17 if an L3 app builds `View.Await` (its pending part stays). Later (AW6 step 6.5b, after T17): `startAwait(bh, f, arg)` in the adapter, so the pending block owns the task; a hosted `roc_settle` (`Host.settle! : U32, Box(Template(a)) => {}`) that hands the table to `Engine.settle`; `roc_view` as `Template.lower_await_checked(view, ctx_for, settle_for!, settle_roots)`, as on the desktop; then `awaits = true` [source: hostlib/engine/engine.zig:57-61, :1046, :1073; platforms/desktop/main.roc:49, :115-132; platforms/dvui/host/engine/engine.zig:229-234] |
| Task writers: a task gets `io : Io({})` and one opaque `Writer(T)` per written place (`ctx.at(p).run!(\|io, w\| ...)`); no `Io(T)` task form | X2, X2b, Y0, Y0b; `docs/BOINK_TASK_WRITES.md` 3 and its user decisions | no tasks in stage 1: the first task start crashes (1.6) | Later (T17): the host's `access` maps `mode >> 8` (writer tag) to the writer's set id; a task keeps one `u64` (a set id, or its writer list in bits 32 and up); a child task keeps its parent's list. The desktop and DVUI `Host.write!` are the models (`docs/BOINK_TASK_WRITES.md` 3.3) |
| Animation bits in the `.tree` output: a template knows its `ANIM_*` bits | E8a (done), `hostlib/engine/compile.zig:137-141, :473-475` | ready; unused (no `leave` hook) | Must: nothing; the engine removes every block at once without `leave`. Later (T18): the hooks `intro`, `leave`, `revive`, `flip`, `onLeave` and a `left` entry (`Engine.left`, engine.zig:678), records for them (`docs/ANIMATION_DESIGN.md` 4.6), `packages/macos/MacAnim.roc` and `.engine` in the schema (`docs/ANIMATION_ENGINES.md` 6.4). The DVUI adapter (E8c, E8e) is the reference: `platforms/dvui/host/engine/engine.zig:195-215`. A windowed each plays no animation (`docs/ANIMATION_DESIGN.md` 4.7) |
| `.scm` specs: one spec format and four runners (native TestHost, web, desktop, DVUI) | SP0 to SP3 (done), SP3b to SP6, `docs/BOINK_SPECS.md` | no macOS runner yet; plan row T17s (user decision 2026-11-28) | May: port upstream's `tests/specs/*.scm` as scripted runs (3, "Should"). The planned runner reads the canonical step lines of `Emit.driver` (T17s, O10) |
| Size record: `perf/sizes.tsv`, CI step `sizes` | BM0, BM1, BM1r, `docs/BOINK_BENCHMARKS.md` 3, 4 | no macOS row; web wasm only | Must, for a shared-part change: the `sizes` step passes (4.2). A macOS row is not planned |
| Windowed list in `.boink`: `{#each ... window={win}}`, `keep_if` | LW1 to LW7, `docs/TEMPLATES_DESIGN.md` 5.13 | done on Linux (1.7) | Must: the Swift side of 1.7 |

## 2. Your role and working method

The repository owner asks for this method. Follow it.

- You act as a manager. You plan, dispatch subagents, coordinate, review and integrate. You do not implement large parts yourself.
- Use the expensive model sparingly: Opus 5.5 at medium effort (model id `claude-opus-5-5`), only for design decisions, hard debugging and the final review of each PR part.
- Give routine work to cheaper models: `claude-sonnet-5-5` for implementation, `claude-haiku-5-5` for search and mechanical edits.

| Work | Model | Examples |
|---|---|---|
| Plan, design decisions | `claude-opus-5-5`, medium effort | the key design (C4), effects stage 2 after T4f, a change to the shared engine |
| Hard debugging | `claude-opus-5-5`, medium effort | a crash across Swift, Zig and Roc; a layout loop |
| Final review of each PR part | `claude-opus-5-5`, medium effort | the applier against C1, C2, C6; each engine change |
| Implementation | `claude-sonnet-5-5` | Swift applier and views, an example as `.boink`, a test driver, a benchmark counter |
| Search, mechanical edits | `claude-haiku-5-5` | find an upstream API, licence header lines, `UPSTREAM.md` rows, log triage |

Good practice:

| Rule | How |
|---|---|
| One heavy job at a time | one `zig build`, `swift build` or `roc build` at a time; no parallel builds from subagents |
| A time limit on every test driver and run | `timeout` (GNU coreutils `gtimeout` on macOS) around each run; a step limit in each scripted driver, so an endless loop cannot grow memory |
| Measure before you change | record the number (ms, op count, AppKit call count) before a performance change, and after |
| A test that fails without each change | for each fix, revert it once and show that its test fails; say so in the PR |
| Temporary files | in the repository's `.tmp/` (it is in `.gitignore`), not in system temp directories |
| Small commits | one part per commit; each commit builds |
| Brief each subagent fully | paths, the C-condition it serves, the gate, what not to touch (1.5, 4.2) |

## 3. Success criteria (definition of done)

All of these, or a deviation explained in the PR.

| # | Criterion |
|---|---|
| S1 | Every example of roc-native-macos, at the latest upstream commit when you start, is written again for the boink macOS platform with `.boink` templates (3.1). Logic may stay in `.roc` files; not all code has to be in `.boink` |
| S2 | One or two examples use the L3 form instead: hand-written Roc views (`Mac.roc` builders with `Lift`/`View`, no `boink`). This proves that the macOS frontend works without `boink` |
| S3 | The Mac benchmark (3.3) runs and the PR reports its numbers. A failed pass rule is a finding in the PR; the PR does not block on it |
| S4 | Conditions C1 to C6 (3.4) are met, or a deviation is explained |
| S5 | Each example opens its window and does what its upstream version does (its upstream specs `tests/specs/*.scm` say what; `demo.scm` is the demo) |

Should, not a blocker: a scripted run per example, ported from upstream's specs `tests/specs/*.scm` (for example `(click (button "+"))`, `(expect-visible (text "2"))`, `(expect-dump (window ...))`), with a step and time limit, and its expected dump in the repository. Upstream moved its tests from `tests/*.script` and `.expected` files to these specs after `15f3a0e`.

### 3.1 The examples

Upstream at `15f3a0e` (2026-11-24) had 9 examples and 2 benchmarks [source: gh api repos/lukewilliamboswell/roc-native-macos/git/trees/15f3a0e]. At `1b4142f` (2026-11-25, the commit of T10) it has 12 examples and the same 2 benchmarks: `player`, `starter` and `visualizer` are new [measured: a clone at `1b4142f`]. Check the list again at the latest upstream commit when you start (`gh api repos/lukewilliamboswell/roc-native-macos/contents/examples`, and `.../contents/bench`), and add a row for each new example.

| Upstream | Here | Form | Main features | Needs |
|---|---|---|---|---|
| `examples/counter` | `examples/macos/counter_tpl` | `.boink` | one state, 3 buttons | stage 1 (first app) |
| `examples/todos` | `examples/macos/todos_tpl` | `.boink` | add, toggle, filter (segmented), delete, count; a keyed list | stage 1; benchmark app |
| `examples/about` | `examples/macos/about` | L3 | `asset_image` (PNG and PDF from `assets/`), segmented control, text styles, the app icon | assets in the bundle |
| `examples/stopwatch` | `examples/macos/stopwatch` | L3 | an interval only while running (`<boink:every>` under a condition in the `.boink` form), laps list, monospaced digits, default button; a reload test | timers; storage for the reload test [inferred] |
| `examples/gallery` | `examples/macos/gallery_tpl` | `.boink` | tabs over 4 pages, dropdown, slider, text area, symbols, progress bars, text styles, semantic colours named under the pointer (hover), Command-N and Command-K shortcuts | keys (C4), hover |
| `examples/contacts` | `examples/macos/contacts_tpl` | `.boink` | 10,000 contacts in a windowed `table_list`, search filter, selection, detail pane | windowed list (C2, C3). The template exists (LW7, `boink check` on Linux): the `.boink` window form with `keep_if`; T14 makes it run |
| `examples/http-fetch` | `examples/macos/http_fetch_tpl` | `.boink` | URL field, Fetch and Cancel, a new Fetch supersedes the old one, timeout, status, size and start of body | HTTP (stage 2), task cancel |
| `examples/file-inspector` | `examples/macos/file_inspector_tpl` | `.boink` | open panel, Finder drop, file handles (not bytes), SHA-256 digest, preview, save panel | files (stage 2), drop |
| `examples/workers` | `examples/macos/workers_tpl` | `.boink` | off-main-thread jobs (Mandelbrot bands), cancel, crash containment, timeout, `on_cancel: Finish`, file read, a kept preparation | long tasks; expect a deviation (3.4 note) |
| `examples/player` (new at `1b4142f`) | `examples/macos/player_tpl` | `.boink` | play a chosen, dropped or bundled audio file; transport, a 10-band equalizer, levels; the host's `Audio` session through ports | audio (`host/Audio*.swift`, not taken in T10); expect a deviation |
| `examples/starter` (new at `1b4142f`) | `examples/macos/starter_tpl` | `.boink` | a music starter app: playback, lyrics over reactive visuals (Command-L), an export worker; app logic in `logic/` | audio, drawing surfaces (`ui-surface`, `ui-overlay`, not taken in T10), workers; expect a deviation |
| `examples/visualizer` (new at `1b4142f`) | `examples/macos/visualizer_tpl` | `.boink` | drawing at the display's pace: scope, echo trail, bands, Metal shaders and their errors, audio and picture sync | drawing surfaces and Metal (`host/Drawing.swift`, `host/Surface*.swift`, not taken in T10), audio; expect a deviation |
| `bench/rows` | `examples/macos/bench_rows_tpl` | `.boink` | N rows (100,000 and more) in a windowed list or a full list, search, selection, a 100 ms tick on a few rows; N from storage at launch | benchmark app; windowed list; storage at boot |
| `bench/grid` | `examples/macos/bench_grid_tpl` | `.boink` | N by N fixed-size boxes, hover makes a cell hot, a one-shot timer per cell cools it; the frame fast path | benchmark app; hover; many timers |

Why L3 for `about` and `stopwatch`: they are small, so the L3 size cost (+15 to 20 %) does not matter, and together they cover assets, a control with choices, a conditional timer and a list.

Note on `workers`: upstream runs each job in a worker instance with its own heap and a crash guard [source: upstream docs/architecture.adoc:536-688]. Boink runs tasks as fibers on the main thread [source: docs/gpu/blitz-design.md:1195-1205]. Crash containment and true parallel work are probably not possible without new engine work. Port what fits and explain the rest as a deviation.

### 3.2 L3 rules

- The L3 apps import `packages/macos` and `packages/core` only. No `.boink`, no `boink` in their build.
- They use the same platform (`platforms/macos/main.roc`) as the `.boink` apps.
- Record the app object size of each L3 app beside a `.boink` version of the same app, if you write one [measured].

### 3.3 Mac benchmark

From `docs/TEMPLATE_TARGETS.md` 5.5.

| Item | Content |
|---|---|
| Apps | upstream `bench/rows`, `bench/grid`, `examples/todos`; here the `.boink` versions of 3.1 |
| Split per turn | engine ms, apply ms, layout ms, on both stacks (upstream: `ROC_BENCH=1` [source: upstream host/Host.swift:160-171]) |
| Counters, both stacks | `makeView`, constraint activations, `insertRows`, `removeRows`, `moveRow`, `stringValue` sets |
| Scenarios | mount 1,000 rows; type 1 character in a field in a 1,000-row list; swap 2 rows; toggle a filter; scroll a windowed list of 100,000 rows; the 10k frame grid |
| Also | time to first window, RSS, binary size |
| Pass rule | AppKit mutation counts equal or lower than upstream; total per turn at most 1.2 times upstream; engine plus apply under 2 ms at 1,000 rows |
| Runs | same Mac, release builds, power adapter on, 5 runs per scenario, report the median and the spread |
| On a fail | a finding in the PR with the numbers and the likely cause; not a blocker |

Add the upstream counters in a local patch of your upstream checkout only; do not send that patch upstream as part of this work.

### 3.4 Conditions C1 to C6

Full text and sources: `docs/TEMPLATE_TARGETS.md` 1.5.

| # | Condition | Check on the Mac |
|---|---|---|
| C1 | Nodes at CLONE; views and constraints at batch end, or when the table first asks for the row | `makeView` count equals the views in sight; constraint activations per mounted row do not grow with the hole count |
| C2 | Lazy rows addressed by a handle range; writes to rows not in sight go to a values array, no Node | 100,000 rows mount with views only for the rows in sight |
| C3 | Windowed lists use a start index and a row count, no px spacers or filler rows | `numberOfRows` equals the list length; no filler row in the table |
| C4 | Keys have a new design. T11 chose the schema attribute: a `shortcut` element with a typed `keys` attribute and a `key` event (docs/BOINK_SCHEMA.md 21.2); the applier matches each key event against it before AppKit does | gallery: Command-N and Command-K work; a field still gets its normal keys |
| C5 | ON is folded into CLONE in the macOS adapter | 0 ON ops for a 1,000-row mount |
| C6 | An equal value write is skipped; paint-only batches skip the sync | typing in a field: the caret does not move, the focus stays |

## 4. Deliverable: one PR

### 4.1 Content

One PR to roc-shpadoinkle with:

| Part | Paths |
|---|---|
| Frontend | `packages/macos`: the vocabulary (`Mac.roc`), the schema (`boink.zon`), the encoders and their `expect`s |
| Platform | `platforms/macos`: Roc platform (`main.roc`), Zig adapter (`engine/`), Swift backend (`host/`), licence files, `UPSTREAM.md`, `README.md`; `scripts/macos.sh` |
| Examples | `examples/macos/...` (3.1) and their scripted runs |
| Benchmark | the benchmark driver and its results table (in the PR description, and in `platforms/macos/README.md`) |

### 4.2 Changes to shared parts

A change to `hostlib/engine`, `packages/core`, `packages/html`, `platforms/web`, `platforms/desktop` or `zig/boink` goes in the same PR. Keep such changes few and small. For each one, the PR description gives:

| Field | Content |
|---|---|
| Why | the macOS need, and why the macOS adapter cannot do it alone |
| Web host | what changes for it (normally nothing) |
| Desktop host | what changes for it (normally nothing) |
| Evidence | `zig build boink-test` passes (every HTML golden unchanged, or each change explained); `zig build test` passes; the CI step `sizes` passes (`scripts/perf-record.sh sizes`: every web size within its budget in `perf/sizes.tsv`; an intended change under budget updates the record in the same commit, over budget goes to the repository owner first: rule BM1r). For a change that must not touch web output, also give the SHA-256 of the release wasm of TodoMVC, jsbench and stress before and after |

`scripts/ci.sh` uses `systemd-run` and runs on Linux only. Say in the PR which checks you ran on the Mac; the reviewer runs `scripts/ci.sh` on Linux.

Do not change `docs/BOINK_WRITES.md` or the DVUI parts.

### 4.3 PR description template

```markdown
## macOS frontend and platform (POC)

Upstream roc-native-macos commit used: <sha> (date)
Base of this branch: <sha>

### What is in it
| Part | Paths | State |
|---|---|---|
| Frontend | packages/macos | |
| Platform | platforms/macos, scripts/macos.sh | |
| Examples | examples/macos/... | |

### Success criteria
| # | Criterion | Result | Evidence |
|---|---|---|---|
| S1 | every upstream example as a .boink app | | |
| S2 | L3 apps: about, stopwatch | | |
| S3 | benchmark | pass / fail (finding) | table below |
| S4 | C1 to C6 | | |
| S5 | each example does what upstream does | | |

### Examples
| Upstream | Here | Form | Runs | Scripted run | Deviation |
|---|---|---|---|---|---|

### Conditions C1 to C6
| # | Met? | How | Deviation and reason |
|---|---|---|---|

### Benchmark (median of 5, same Mac: <model, macOS version>)
| Scenario | Upstream engine/apply/layout ms | Here engine/apply/layout ms | AppKit counts upstream / here | Pass? |
|---|---|---|---|---|
Time to first window, RSS, binary size: ...

### Changes to shared parts
| File | Why | Web host | Desktop host | Evidence (goldens, wasm SHA-256 before/after) |
|---|---|---|---|---|

### Probe T4f (fibers under the AppKit run loop)
Result, numbers, and the effects stage 2 decision.

### Open questions answered
(the list of section 6.2, one answer each)

### Feedback
(the checklist of section 6.1)

### Tests that fail without their change
| Test | Change | Shown to fail when reverted? |
|---|---|---|
```

## 5. Steps

### 5.1 Environment on the Mac

| Tool | Version | How |
|---|---|---|
| macOS | 11 or later, Apple silicon | |
| Xcode command line tools | current (Swift 5.9 or later [inferred]) | `xcode-select --install`; check `swiftc --version` |
| Zig | 0.17.0 (`build.zig.zon` `minimum_zig_version`; `scripts/fetch-tools.sh` ZIG_VERSION) | `scripts/fetch-tools.sh` is Linux only; download `zig-aarch64-macos-0.17.0` from ziglang.org into `tools/zig`, or extend the script for Darwin (a change in the PR) |
| Roc | nightly `2026-11-15-f25da45` (`.roc-version`) | from https://github.com/roc-lang/nightlies/releases, the macOS Apple silicon asset of that tag, into `tools/roc` |
| GNU coreutils | for `gtimeout` | `brew install coreutils` |
| gh | any | to read upstream |

If `.roc-version` changed after this brief, use the value in the file.

### 5.2 Build and run

The macOS commands come from T14 and T16. Check them against `platforms/macos/README.md` and the state table (1.3).

| Action | Command |
|---|---|
| Build boink | `tools/zig/zig build boink` (gives `zig-out/bin/boink`) |
| boink tests (HTML goldens) | `tools/zig/zig build boink-test` |
| Encoders | `tools/roc/roc test packages/macos` |
| Engine adapter | `tools/zig/zig build macos-engine` (on the Mac, native) |
| Engine adapter tests (any machine) | `tools/zig/zig build macos-engine-test` (CI step `macos-engine`) |
| Upstream import check | `scripts/macos-upstream-check.sh` (CI step `macos-upstream`) |
| Host (Swift and engine into `platforms/macos/targets/arm64mac/libhost.a`) | `scripts/macos.sh host` |
| Check an app | `zig-out/bin/boink check examples/macos/counter_tpl/app.roc` |
| Build an app | `zig-out/bin/boink build examples/macos/counter_tpl/app.roc` |
| Run an app | `scripts/macos.sh run counter_tpl` |
| L3 app | `tools/roc/roc build examples/macos/about/app.roc`, then `scripts/macos.sh run about` |

Wrap each run in `gtimeout` while you test.

### 5.3 Order of work

| # | Work | Gate | Model |
|---|---|---|---|
| 1 | Read 1.5; check 1.3 and 1.8; check upstream for new commits and examples (3.1) | a plan with one row per example | Opus |
| 2 | Probe T4f: one fiber task that yields across a `Timer` callback in a running `NSApplication`, then resumes and ends (TEMPLATE_TARGETS 5.2 T4f) | 100 runs, no crash; stack size and switch cost [measured]; the effects stage 2 decision | Sonnet builds, Opus decides |
| 3 | Make the host build: Swift compile, Zig engine, link | `scripts/macos.sh host` passes | Sonnet; Opus for link or ABI failures |
| 4 | Counter (`counter_tpl`) | window opens; +, -, reset work; scripted run passes | Sonnet |
| 5 | Todos (`todos_tpl`) | add, toggle, filter, delete, keyed moves; a field keeps focus and caret (C6) | Sonnet; Opus reviews C1, C5, C6 |
| 6 | Benchmark apps (`bench_rows_tpl`, `bench_grid_tpl`) and the counters on both stacks | C2, C3 checks of 3.4; the benchmark table (3.3) | Sonnet; Opus reviews the numbers |
| 7 | L3 apps: `about`, `stopwatch` | S2 | Sonnet |
| 8 | Effects stage 2 as decided in step 2: storage, HTTP, files; tasks in the writer form (`io : Io({})`, `Writer(T)`, 1.8) | `http_fetch_tpl`, `file_inspector_tpl` run | Opus designs, Sonnet builds |
| 9 | The rest: `gallery_tpl` (keys, C4; hover), `contacts_tpl`, `workers_tpl` | S1, S5; deviations written | Sonnet; Opus for C4 |
| 10 | Final review of each PR part; shared-part evidence (4.2); PR description (4.3) | every criterion of 3 has a result | Opus |

Stop and ask the repository owner if a step needs a change to the shared engine that changes the web or desktop output.

## 6. Feedback

### 6.1 Checklist (put the answers in the PR)

| Item | Answer |
|---|---|
| Host builds (yes or no; the log of the first failure) | |
| Fixes needed to compile the Swift written on Linux (count and kind) | |
| Counter runs | |
| Todos runs: add, toggle, filter, delete, keyed moves | |
| A text field keeps focus and caret while typing | |
| A list of 1,000 rows scrolls; a windowed list of 100,000 rows scrolls | |
| One wrong typed attribute gives a `roc check` error at the `.boink` line | |
| One unknown element or attribute gives a `boink` error at the `.boink` line | |
| Time to first window | |
| Crashes, with their logs | |
| What in this brief or in `platforms/macos/README.md` was wrong or hard | |

### 6.2 Open questions to answer in the PR

| # | Question |
|---|---|
| O1 | T4f: do fibers work under the AppKit run loop? Which route for effects stage 2 (the desktop fiber scheduler, or Swift effects from upstream)? |
| O2 | C4: T11 chose a schema attribute (`<shortcut keys={[Cmd(N)]} onkey={...} />`, docs/BOINK_SCHEMA.md 21.2). Did it work as designed? What did the applier need for it? |
| O3 | Linking: Xcode SDK, or upstream's `.tbd` stubs (an app links on any system)? |
| O4 | Element names without the `ui-` prefix (TEMPLATE_TARGETS 3.5): keep them? |
| O5 | `workers`: what was ported, what was not, and what engine work would close the gap? |
| O6 | Benchmark: did the pass rule hold? If not, where does the time go (engine, apply, layout)? |
| O7 | Did the shared engine, core or boink change? If yes, the evidence of 4.2 |
| O8 | Did upstream change after the commit in `UPSTREAM.md`? What did you take from it? |
| O9 | Binary size and time to first window against upstream |
| O10 | Can the upstream specs (`tests/specs/*.scm`, with `expect-dump`) run on this platform as they are, or is a new dump format better? Boink now has its own `.scm` format (roc-signals syntax plus Boink checks, `docs/BOINK_SPECS.md` 1, 3) with four runners. **Answered yes (user, 2026-11-28):** a fifth runner on the engine adapter, as the DVUI driver (`platforms/dvui/host/specsteps.zig`) reads the canonical step lines from `Emit.driver`; plan row T17s of `docs/TEMPLATE_TARGETS.md` (after T17 and SP3b). |
| O11 | What did T18 (animation) and AW6 step 6.5b (`{#await}`) need from the adapter, beyond 1.8? Only if you started them |

## 7. Licence

roc-native-macos is under the Universal Permissive License (UPL) 1.0; its engine modules come from roc-signals, also UPL 1.0 [source: upstream README.md:117-121]. The rules of `docs/TEMPLATE_TARGETS.md` 3.6 apply:

| Item | Rule |
|---|---|
| `platforms/macos/LICENSE-UPL` | the upstream `LICENSE` as it is, with its copyright line |
| `platforms/macos/THIRD_PARTY_LICENSES.md` | the upstream file, less the entries of parts not copied |
| `platforms/macos/UPSTREAM.md` | the upstream commit; per file: path here, upstream path, kept, changed or dropped |
| Every file taken from upstream (copied or changed) | keep its notice; first comment line `From roc-native-macos <commit>, UPL 1.0 (see platforms/macos/LICENSE-UPL)` |
| A file taken from upstream after handoff | the same rules; add its row to `UPSTREAM.md` |
