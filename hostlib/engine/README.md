# hostlib/engine: the shared engine

One engine in Zig for every Boink host. A host gives it a comptime type `H`; the engine gives the host a stream of node operations. The web host, the Blitz desktop adapter and the DVUI adapter use it.

| File | Lines | Content |
|---|---|---|
| `engine.zig` | 2,636 | Blocks, cells, precompiled hole tracking, refresh, gates, handler modes, debug check. `H` interface in the header (lines 14 to 44) |
| `compile.zig` | 1,539 | Template compiler: the flat ops of `packages/core/Template.roc` to templates, `.html` or `.tree` output; read and write sets (`pathSet` line 477, `writeMask` line 499) |
| `keyed.zig` | 150 | Keyed reconcile plan for an `each` |
| `lis.zig` | 46 | Longest increasing subsequence |
| `root.zig` | 17 | Module entry |
| `compile_html_test.zig`, `compile_tree_test.zig` | 817 | Tests of the two outputs |

## Precompiled hole tracking

A hole is a dynamic part of a template.

Definition: a handler's write is known by the places it can touch (its lens scope, and the labels that the boink template compiler derives), and only the holes that can read those places are called again; there are no signal objects.

Signals track reads at run time. Precompiled hole tracking tracks writes by place, mostly at compile time. A place is a dotted path of field names ([docs/BOINK_WRITES.md](../../docs/BOINK_WRITES.md) 3.1, "Labels are names of places").

### Three stages

Before a handler runs, the engine knows which places the handler can write. After the handler runs, the engine visits only the parts of the view that read those places. Signals do the opposite: they record at run time what each part reads.

| Stage | When | Who | What it makes |
|---|---|---|---|
| 1a. Static analysis | Build time | `boink` compiler | Labels: a read set of model paths for each hole (for example `todos[].done`), and a write set for each handler. The generated module keeps them in `boink_labels` (`zig/boink/src/gen.zig:3198`). Hand-written L3 code gives labels with `Html.scope` and `.writes` ([docs/BOINK_WRITES.md](../../docs/BOINK_WRITES.md) 3.1, 3.2) |
| 1b. Types | Build time | Roc type checker | Lens scope: an `each` item handler is `item -> item`, so it cannot write other items. No analysis is necessary |
| 2. Precalculation | One time, when a template loads (a `switch` branch loads when its key first shows) | `hostlib/engine/compile.zig` | Every path is kept once, with no cap (`PTEXT`). Each read path gets one bit of a `u64` (`pathSet`); past 63 read paths they share bit 63. A write set is a list of path ids with a set id (`writeSet`; the acts of one event: `joinSets`); as a `u64` it is 0 (nothing), `ALL` or the id + 1, opaque to the hosts, which make only 0 and `ALL` themselves (BOINK_CONSOLIDATE 12, H1). A handler's arm tables (`#b` and `#` tokens, BOINK_RUN_WRITES 3.3, V1) are a record of set ids too, and an equal record is kept once. A write set becomes the mask of the read bits that its paths overlap (`writeMask`). The engine makes this mask at each write from the paths that it kept until then (BOINK_WRITES 3.1, "Late templates") |
| 3. Run time | Each event | `hostlib/engine/engine.zig` | The origin block of the write (`writeFrom`, line 1442), `DEPS` = the mask of the handler (lines 1137 and 1164), then one top-down pass (`refreshAll`, line 1473) |

What the pass does at each scope and hole:

| Check | Cost | Where |
|---|---|---|
| Is the scope on the origin path, or does the rule table let it through? If not, skip the subtree | path compare | `engine.zig` 762 to 785 (origin path), 852 (keyed scope), 1002 (`each` item) |
| Gate (`Lift.each_eq`, `focus_eq`; DVUI only since C3): is the part `==` to the model before the write? If yes, skip | one `==` | `engine.zig` 1051 |
| Is `h.deps & DEPS == 0`? If yes, skip. The engine does not call the hole | one AND | `engine.zig` 647 (hole), 810 (`show`, `switch`) |
| Call the hole, compare the result with its cell, write only a change | one call, one compare | `runHole`, `engine.zig` 643 |

Without labels, the update is coarser but never wrong. Plain L3 code with no scope has `DEPS` = `ALL`, and more than 63 read paths share the last bit (every write of something wakes it; a write is never all because of the number of paths, H1). Then the lens scope, the hints, the gates and the cell compare make the update smaller. Most of the precision comes from build time. The run-time work is bit masks and value compares, with no subscriber lists.

Svelte 3 and 4 also use dirty bits, but they set them when an assignment runs (`$$invalidate`). Boink knows the mask before the handler runs, from its write set.

### Flow of one write

```
 event --> handler  s -> s        (lifted by a lens; writes the one model in place)
              |
              v
          places it can touch      origin block (lens scope) + write labels
              |                    -> write mask (compile.zig:499)
              v
          dirty scopes and holes   rule 4.6, then h.deps & DEPS (engine.zig:851)
              |
              v
          one top-down pass        refreshAll (engine.zig:1473)
          call hole -> compare with cell -> keep or write
          each: keys hole -> keyed reconcile, one LIS (engine.zig:976)
              |
              v
          op stream                clone, writeHole, move, remove, on, sub ...
              |
              v
          host applier             DOM, Blitz tree, DVUI tree
```

### Update rule (condensed from [docs/BOINK_SIGNALS.md](../../docs/BOINK_SIGNALS.md) 4.6)

| Scope after a write | Refresh? |
|---|---|
| Origin, its descendants, its ancestors up to the root | Yes |
| Other items of the same `each` | No: an item reads only its own item (the lens types make this true) |
| Sibling unkeyed `focus` | Yes: two lenses can overlap |
| `each` after a select write (`on_select`) | Only the item on the origin path; no keys call |
| `each` after a `shape` write (`keeps_items`) | Keys call and reconcile; kept items not refreshed |
| Gated `each_eq` / `focus_eq` after a full write | Only parts that are not `==` to the model before the write |
| A hole whose read set misses the write set | Not called (`engine.zig:851`, `runHole`; `DEPS` at 1117) |

How the places get narrower:

| Source | Gives | Where |
|---|---|---|
| Lens scope | the write origin block | `Lift`, `Html.focus`, `Html.each` |
| Hints | `keeps_items` (shape) mode bit; the quiet hint is gone (W7, C4c): labels give it (BOINK_WRITES 3.3) | `packages/core/Attr.roc:42` to `47`; BOINK_SIGNALS 4.6 |
| Gates | `==` of the part before and after the write | `engine.zig:875` (`gateOn`) |
| Labels | static read and write sets, from boink or `Html.scope` | BOINK_WRITES 3.1, 3.3; `compile.zig:477` to `535` |

No glitches (inferred from the design): one top-down pass after each write calls each dirty hole one time, with the model after the write. There is no diamond problem and no scheduler.

### Limits of precompiled hole tracking

| Limit | Kind | Note |
|---|---|---|
| Dependencies are static | real | Read sets come from boink or from lens scopes. Roc has no macros, so nothing records reads at run time |
| No free-standing cells | by design | One model. A value lives in the model or in a hole's cell |
| Dirty state belongs to mounted blocks | by design | A value that no mounted hole reads is not computed |
| `computed` has no user constructor | engine built, API not built | K1 (`5eec6e2`) built the derive: op 16, its table and readers, the place joined into the write (`runDerives`, `joinWrite` in `engine.zig`; [examples/derived_l3/app.roc](../../examples/derived_l3/app.roc)). `View.computed` and `Html.computed` are step K2 ([docs/BOINK_CONSOLIDATE.md:224](../../docs/BOINK_CONSOLIDATE.md)) |
| Writers of a task: engine and core built, no boink syntax yet | X2b built; `ctx.at(...)` is X2 | `View.effect(key, task!)` (X1): a keyed task node that cancels and restarts when the key changes, op 6 with `n` 2: one template for all keys, its task writes the label scope around the switch (`BRANCH_REPLY`). X2b: writer tokens (`>path`, `>a+b`, `>/`) among a handler's labels or leading a task node's `b` give its tasks a writer list (`writerSet`) and the empty own set; each write through a core `Writer` has its writer's set (`mode >> 8`). L3 writes the tokens and `Writer.of(io, k, lens)` apart, a promise (`examples/writers_l3/app.roc`; [docs/BOINK_TASK_WRITES.md](../../docs/BOINK_TASK_WRITES.md) 3.3) |

## The `H` interface

All that a host differs in. Source: `engine.zig` lines 14 to 44.

| Group | Members |
|---|---|
| Roc types | `RocStr`, `Callable`, `EnvList`, `KeyList`, `BoolList`, `CallArg`, `PairArg`, `RocTemplate`, `Op`, `Model`, `no_model`, `no_ev`, `roc_host`, `gpa` |
| Roc calls | `box`, `increfModel`, `slice`, `strOf`, `rocStr`, `dropStr`, `dropKeys`, `callErased` |
| Errors | `oom()`, `fail(msg)` (noreturn) |
| Options | `output`, `gates`, `debug`, `check_default`, `style_groups`, `mount_writes_false`, `empty_str`, `hint_shape`, `hint_gate` |
| Output calls | `sendTemplate`, `clone`, `writeHole`, `writeStyle`, `on`, `sub`, `unsub`, `move`, `remove` |
| Hooks | `lowered`, `onFree`, `onWriteFrom`, `gateReady`, `increfBefore`, `beforeModel`, `actStart`, `actEnd`, `refreshed`, `checked`, `startAwait` (the start of an await's task, owned by its pending block) |

Empty or inline hooks cost nothing. One engine per process.

## Outputs

| Output | Template form | Used by |
|---|---|---|
| `.html` | An HTML string and node paths; matches `View.render` | web (`platforms/web/host/host.zig:126`), Blitz desktop (`platforms/blitz/engine/engine.zig:173`) |
| `.tree` | Node prototypes in pre-order for a retained tree | DVUI (`platforms/dvui/host/engine/engine.zig:111`) |

Source: `compile.zig` header, lines 1 to 31.

## Add a target

| Step | Work | Smallest example: DVUI (499 lines) |
|---|---|---|
| 1 | Choose `.html` (the target parses markup) or `.tree` (a retained native tree) | `.tree` |
| 2 | Write `H` and instantiate `Engine(H)` | `platforms/dvui/host/engine/engine.zig:87` to `130` |
| 3 | Write an applier: the output calls to native nodes | the DVUI sink (`platforms/dvui/host/tree.zig`, its own tree) |
| 4 | Route events: native event to block handle and handler, then `runActs` | `platforms/dvui/host/engine/engine.zig:240` to `255` |
| 5 | Effects: the hosted functions (network, files, timers, tasks) | the largest part |
| 6 | A vocabulary package (as `packages/html/`) and a template schema for boink | [docs/TEMPLATE_TARGETS.md](../../docs/TEMPLATE_TARGETS.md) 3.1 |
| 7 | Check the target against `View.render` and `TestHost` (the render law) | planned replay probe T4, TEMPLATE_TARGETS 5.2 |

The next target is macOS (AppKit), TEMPLATE_TARGETS 3.5. Its estimates (TEMPLATE_TARGETS 1.4, inferred):

| Part | Lines |
|---|---|
| Swift applier | 400 to 700 |
| Zig adapter | 300 to 600 |
| ABI glue | 500 to 1,000 |
| Effects | 1,000 to 3,000 |

## What a target gets for free

| Feature | Where |
|---|---|
| Templates compiled one time | `compile.zig` |
| Precompiled hole tracking and the one-pass refresh | `engine.zig:1473` |
| Keyed reconcile with one LIS | `keyed.zig`, `lis.zig` |
| Gates and handler modes (`up`, select, `shape`) | `engine.zig` header, lines 9 to 12 |
| Subscriptions and task nodes bound to their block | `engine.zig:690` (`H.sub`), `503` (`H.unsub`) |
| Await blocks (op 17): the pending part, its task owned by the pending block (a new key or a free cancels it), the settled part swapped in by `settle` (only its holes called), a stale settle dropped and reported, the render law of settled parts (`lawPage`) | `awaitKey`, `settle`, `lawPage` in `engine.zig`; [docs/BOINK_TASK_WRITES.md](../../docs/BOINK_TASK_WRITES.md) "AW2 result" |
| Handles with a generation: a late reply to a removed block is dropped | `engine.zig:408` to `459` |
| Debug check of the conventions (keys, hints, gates) | `engine.zig:1842` (`verify`) |
| One meaning on all targets: `View.render` and `TestHost` are the reference | `packages/core/View.roc`, `packages/core/TestHost.roc` |

Not in the engine yet: the engine side of animation (leaving blocks) is a design, [docs/ANIMATION_DESIGN.md](../../docs/ANIMATION_DESIGN.md).

## Limits of the engine

| Limit | Note |
|---|---|
| A node tree with string attributes | Op codes in `packages/core/Template.roc` (lines 20 to 54). Fits DOM, Blitz, DVUI, AppKit. Not a canvas or game target with no tree |
| Typed properties | Pass as strings, through encoders (TEMPLATE_TARGETS 3.2) |
| One thread | Roc runs on the main thread only ([docs/BOINK_SIGNALS.md](../../docs/BOINK_SIGNALS.md) 8.1, E11) |
