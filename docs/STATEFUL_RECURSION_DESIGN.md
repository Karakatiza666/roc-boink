# Stateful recursion: recursive components and recursive snippets with writes (design, Boink 0.0.8)

Row SR0. Source: the TalonRegistry request, version 3 (2026-12-21), section 8 (the outline S1 to S8), 9.2 and 11.2. Base: `next-007` with the 0.0.7 design `docs/RENDER_VALUE_DESIGN.md` (its section 13 leaves room for this design). This document is the design and the plan of rows. It does not change code. The probes of section 17 are in `experiments/stateful-recursion/`. The user reviews this design before any work starts.

| Goal | Example |
| --- | --- |
| A tree whose nodes have props, handlers, `bind:` and state at any depth | A file tree that opens and closes, a comment thread with a reply box, a nested form |
| Two forms, one mechanism | A snippet that renders itself and writes; a component that uses itself |

Summary of the design:

| Point | Decision |
| --- | --- |
| New syntax | None. A snippet or a component that renders itself stops being an error when it follows the rules of section 5 |
| Mechanism | The body of the recursive part is one op list. Its recursive site is a switch whose branch gives the same op list again. The engine compiles it one time for each depth, not for each node |
| Paths of any depth (S1) | Relative labels under a named write base that grows by `kids[]` at each level. Each depth gets exact paths (`tree.kids[].kids[].open`). No pattern label |
| Env depth (S2) | No change to the env: the env already has one index for each item. The kid indexes of the levels are the env entries between the recursion base (static) and the local eaches (static) |
| Fine refresh (S3) | From the existing refresh rule and the exact paths: a write in a node calls the holes of that node only. Probe: 1 hole call for a write at depth 3 of a 40-node tree |
| Code size (S7) | No `Lift` instance at all. One body function, one get, one over, one args function for each recursive part, at any depth |
| Bounds (S8) | A depth cap of 64 levels, or less so that the element depth stays at most 512. At the cap the site shows an inert element with a "refused" line in the check build |
| Engine, runtime.js, core | No change |

## 1. Facts, checked in the code (`next-007`)

### 1.1 The outline's problems (S1 to S8)

| # | Verdict | Where | Note |
| --- | --- | --- | --- |
| S1 | True | `docs/BOINK_WRITES.md` 3.1, 3.7; `hostlib/engine/compile.zig` `overlaps`, `keepsList`, `underScope` | A label is a static path text. The `[]` item segment is left out in `overlaps`, so the index of an item is never in a label. Which item refreshes comes from the origin (the block of the write), not from the label |
| S2 | True | `docs/TEMPLATES_DESIGN.md` 163; `gen.zig` 2051, 2085 to 2087 (`boink_env.get(boink_d + boink_step + k)`) | `k` is static. But the env itself is built at run time: `engine.zig` `setEnv` and `refreshBlock` push one entry for each item block above, at any depth |
| S3 | True, with one more fact | `docs/BOINK_LAYERS_AND_TEMPLATES.md` 6.4; `docs/BOINK_SIGNALS.md` 4.6; `engine.zig` `reconcile` (`same_list`, `hot`, `every`) | With read sets, an each whose keys miss the write refreshes only its hot item (the origin step) and stops. So the cost of a write is the holes on the origin path whose read paths overlap it. Exact per-depth paths make that one node |
| S4 | True | `docs/TEMPLATES_DESIGN.md` 476; `gen.zig` has no check of a component cycle | A self-use today gives a Roc import error, not a boink message [inferred from the module output] |
| S5 | True, with one more fact | `docs/TEMPLATES_DESIGN.md` 499; `engine.zig` `branchTemplate`, `SwitchEntry` | A switch branch compiles at run time, when its key first shows. One entry for each template, slot and key, shared by all blocks of that slot. So a branch that gives the same op list compiles one time for each depth |
| S6 | True | `docs/BOINK_LAYERS_AND_TEMPLATES.md` 4.3; `docs/TEMPLATES_DESIGN.md` 4.6 | A `Scope` is a structural record of closures. A record that wraps the parent's record at each level makes a closure type that grows with the depth |
| S7 | True | `docs/BOINK_SIGNALS.md` 7.2; `docs/BOINK_LAYERS_AND_TEMPLATES.md` 4.2 | Each variant of `View` costs code in each `lift` instance |
| S8 | True | `compile.zig` `MAX_DEPTH` 512 (D11 of 0.0.7) | D11 caps the nesting of one template compile. A recursive part compiles each level alone, so D11 does not bound the depth of the tree |

### 1.2 Other facts that the design uses (G1 to G10)

| # | Fact | Where |
| --- | --- | --- |
| G1 | A switch branch, a settled await part and a derive child compile in the label context of their slot (LC1): the scope and the write base around the slot | `engine.zig` `addEntry` (`Compiler.SEED`); `engine_context_test.zig` |
| G2 | A write base (op 7, `n` 0, byte 2) with named tokens: a relative name joins to the path of the token of its first segment (`n:/tree` and `n.v` give `tree.v`). A relative base joins to the base around it (`n:n.kids[]` under `n:/tree` gives `n:tree.kids[]`) | `compile.zig` `joinScope`, `joinTok`, `underScope` |
| G3 | Under a plain label scope, a label that is equal to a scope label is not joined (`inScope`): `kids[]` under the scope `kids` stays `kids[]`. A recursive part on plain scopes folds every depth past 0 into one path | `compile.zig` `inScope`; probe mutant M5 (section 17) |
| G4 | A write with an item segment keeps every stored list before it (`keepsList`, W7): `tree.kids[].kids[].v` keeps `tree.kids` and `tree.kids[].kids` | `compile.zig` `keepsList` |
| G5 | 63 read bits for each app. A read path past them shares bit 63, and every write mask has bit 63 (`maskOf` starts from `OVERFLOW`): correct, wider | `compile.zig` `MAXR`, `maskOf` |
| G6 | `underScope` joins into a 256-byte buffer: a longer path is "all". The label context of a slot is at most 512 bytes (`CTX_MAX`): longer, every set in the child is all | `compile.zig` `underScope`, `CTX_MAX` |
| G7 | `View.Switch` holds a function `Str -> View(s)`, so a recursive view is lazy. `render_at` calls the branch of the key; `Template.lower` boxes it | `View.roc` 51, 1008; `Template.roc` |
| G8 | The env of an item is its index, or the index in an indexed key (`"\u(01)<index> <key>"`, `View.item_at`) | `View.roc` 628 |
| G9 | Roc values are not cyclic. A recursion that always goes to an item of a list of the current node ends with the data | Roc semantics |
| G10 | The reactivity counters and `(expect-react ...)` count hole calls on all five spec runners | `docs/BOINK_CONSOLIDATE.md` RT1a, RT1b |

## 2. Terms

| Term | Meaning |
| --- | --- |
| Recursive part | The snippets of one cycle of renders, or one component that uses itself. Its parameter `n` is the node |
| Root render | The render of the part from outside it: `{@render node(tree)}`, or the use of the component by another module. Level 0 |
| Site | The one place in the body of a snippet of the cycle where it renders the cycle (`{@render node(k)}`, `<TreeNode bind:node={k} />`) |
| Edge | The `{#each}` around the site whose item is the next node (`{#each n.kids as k (k.id)}`), and the eaches between the body root and it. `E` is their count: the env entries of one level |
| Recursion base | The env length at the root render: `boink_d + K0` in an app, `boink_d + boink_step + K0` in a component. `K0` is static |
| Level path | The env entries of the levels: from the recursion base to the env length less the local eaches of the hole (static) |
| Level args | The values of the constant parameters at a level (`depth + 1`): one function of the level path |

## 3. The first idea of the request, checked

The request proposed: a run-time path in the env in place of a fixed depth, and write labels matched by a pattern with a repeat (`tree(.kids#)*.open`).

| Part | Options | Verdict | Why |
| --- | --- | --- | --- |
| Run-time path | A: a new list in the env for the path. B: the env as it is (one entry for each item) | B | The env already holds the run-time path (S2 fact). Only the decode is new, and it is generated code: the recursion base and the local each count are static |
| Labels | A: one pattern label for all depths (`tree(.kids[])*.open`), in the engine. B: exact labels for each depth, made by the existing label context (G1, G2) | B | A is one read bit for every depth. Probe mutant M4: a write at depth 3 calls 4 holes (the node and its 3 ancestors on the origin path) where B calls 1; a write at depth 10 of a chain calls 11. S3 asks that no ancestor refreshes. A also needs a new matcher in the engine (bytes in every host). B needs no engine change |
| Label carrier | A: plain label scopes (`kids[]`). B: a named write base (`n:n.kids[]`) | B | A folds the depths when the root label is equal to a field name (G3, probe M5: 4 holes in place of 1). B joins by the parameter name, which boink picks |

## 4. Decisions

| # | Decision | Why |
| --- | --- | --- |
| D1 | No new template syntax. A snippet that renders itself and writes, and a component that uses itself, follow the rules of section 5. Else the errors of section 9 | The user writes the tree as in other frameworks. The rules are checks, not words |
| D2 | One mechanism for both forms: a recursive part lowers to one body op list and one body view function. The site is a switch (op 6, `n` 0) whose branch gives the body again | S5. The engine compiles once per depth (probe Q1: 4 compiles for 40 nodes) |
| D3 | The site is in a write base `\u(2)n:n.kids[]` (the parameter name, the edge path, an item segment). The root render has `\u(2)n:/tree` in an app; a component has the base of its use | S1, G2. Exact paths per depth (probe Q2) |
| D4 | One site for each snippet of the cycle, in an edge: one or more `{#each}` over list paths of the node, with the site's argument the item of the last one | S1. The level path then names the node with no site tag. G9: the recursion ends with the data |
| D5 | The node of a hole: one generated walk from the root place over the level path. The write of a handler: one generated walk that rebuilds the path. No closure for each level | S2, S6 |
| D6 | Constant parameters of the site: one generated function computes them from the root render's values and the level path. The props record of a component is passed down unchanged | S6: one type and one instance at any depth. A props record that wraps its parent's grows its closure type with the depth |
| D7 | The scope rule of an item (6.4, EL1) holds for each level: a node reads its node, its index, the level args and the constants of its blocks. A read of an outer field makes every edge each a watched each (EL1): a write of that field refreshes every node. A level arg that reads a node of the tree is the error REC ARG | S3: the refresh visits only the origin path |
| D8 | A depth cap: 64 levels, or `floor((512 - e0) / e1)` when that is less (`e0` the element depth at the root render, `e1` the element depth of one level). At the cap the site shows the inert element of the schema with a dropped attribute that names the cap and the place (the D8 path of 0.0.7, so the check hosts print a "refused" line) | S8. 512 is the depth cap of the Blink HTML parser and of D11: a server-rendered tree that the parser keeps hydrates with no repair |
| D9 | A component that uses itself is allowed. Two or more components that use each other are the error COMPONENT CYCLE, with the hint to use one file with snippets | S4. A self-use is a recursive function inside one module. A cycle of modules is not legal Roc |
| D10 | No change to the engine, to runtime.js, to the mobile wire or to core. An app with no recursive part gets byte for byte the output of today | Probe: the engine as it is. S7 |
| D11 | P3b (stateless recursive snippets, 0.0.7) stays as it is. A cycle with a write uses this design; a cycle with no write keeps the value form | Each form is best at its case: P3b builds the whole tree again on a change, and costs less code. Open question Q4 |

## 5. Syntax and rules

### 5.1 Forms

```
<script lang="roc">
import Tree exposing [Tree]
</script>

{#snippet node(n : Tree)}
	<li>
		<button onclick={|_| n.open = !n.open}>{n.name}</button>
		{#if n.open}<ul>{#each n.kids as k (k.id)}{@render node(k)}{/each}</ul>{/if}
	</li>
{/snippet}
<ul>{@render node(tree)}</ul>
```

```
<!-- TreeNode.boink -->
<script lang="roc" component>
import Tree exposing [Tree]
Binds : { node : Tree }
Props : { depth : U64 }
</script>

<li style:padding-left={"${depth.to_str()}rem"}>
	<button onclick={|_| node.open = !node.open}>{node.name}</button>
	{#if node.open}<ul>{#each node.kids as k (k.id)}<TreeNode bind:node={k} depth={depth + 1} />{/each}</ul>{/if}
</li>
```

| Form | Meaning | Change |
| --- | --- | --- |
| `{@render s(x)}` in the body of `s`, or in a cycle of snippets | A recursive part. With a write in the cycle: this design. With no write: P3b | Was RENDER ("renders itself") with a write; now allowed by the rules below |
| `<C ...>` in `C.boink` | A recursive part with the component's binds and props | Was a Roc import error; now allowed by the rules below |
| `<C ...>` in `D.boink` and `<D ...>` in `C.boink` | Two modules that use each other | Error COMPONENT CYCLE |

### 5.2 Rules

| Id | Rule |
| --- | --- |
| REC1 | Each snippet of the cycle has a type on each parameter (TS4 of 0.0.7). The component form has `Binds` and `Props` types already |
| REC2 | Each snippet of the cycle has one site. In a component the self-use is the one site |
| REC3 | The site is in an edge: an `{#each}` over a list path of the node (`n.kids`), or several nested ones over list paths of the node and of their items (`n.groups` then `g.kids`). The node argument of the site (the snippet parameter, or the bind of the component) is the item of the last one. In a mutual cycle each snippet's site gives the node to the next snippet |
| REC4 | The other parameters at the site: a constant (any expression of the level args, literals, the index of an edge item, `<script>` functions, outer fields by EL1), or an alias passed unchanged (`{@render node(k, sel)}` where `sel` is a parameter of the same name and place). A constant that reads a node of the tree (the parent `n`, a field of it) is REC ARG. A constant may read the kid `k` |
| REC5 | The body may do what an `{#each}` item may do: handlers with and without `Ctx`, `bind:`, `drop(k)` of an edge item, `{#if}`, `{#each}`, `{#match}`, `{#key}`, `{#await}` of a load, `<boink:*>` nodes, uses of other components, `{@render e}` values, other snippets |
| REC6 | Not in 0.0.8 (error REC PLACE, which names the part): `select=` or `lazy` on an edge each; content or `{#snippet}` slots on a self-use; a self-use or site in slot content; `drop(n)` of the node parameter; `{@render Mod.view at p}` in the body (already an error in an item); `{#await}` of a task in the body (its task and parts would get the depth of the root, not of the level) |
| REC7 | Reads: as an item (6.4, EL1). A node reads its node and the paths under it. A read of an outer field (`selected`) is allowed: every edge each becomes a watched each, so a write of that field refreshes every node (`boink explain` says so) |
| REC8 | Writes: a handler writes through the node (`n.open = x`, `n.kids = ...`, `bind:value={n.name}`) or outer fields. Labels are relative to the node (D3). A write of a field of a node keeps the lists above it (G4) |
| REC9 | Depth: D8. The cap counts levels from the root render. `boink explain` prints the cap and the depth to which the labels are exact (section 7.8) |
| REC10 | Root render: a snippet's node argument is a path (an alias) when the cycle writes through the node; a constant node argument with a write is the error of today (a write through a constant) |
| REC11 | A component self-use passes each bind other than the node bind unchanged (`bind:sel={sel}`), and each value prop as a constant (REC4) |
| REC12 | Errors and messages: section 9. RS3 of 0.0.7 ("planned for 0.0.8") is gone: a cycle that breaks a rule names the rule |

## 6. Generated code

### 6.1 Analysis

| Step | What |
| --- | --- |
| Cycle graph | The graph of renders of P3b (RV10), with the self-use of a component as an edge. A part with a write (handler, `bind:`, `select=`, a `Ctx` parameter, a task with writers) takes this design |
| Site and edge | REC2, REC3: the site, the eaches of the edge and `E`, the walk step (the field path of each each) |
| Level args | REC4: the constant parameters as expressions of the parent's level args and of the kid |
| Labels | The body's label table has relative names (`n.open`, `n.kids`); an outer read is `/selected` |
| Static depths | `K0` at the root render; for each hole, its local each depth `k`; `e0`, `e1` and the cap (D8) |

### 6.2 Emit (sketch for the snippet example in an app)

```roc
# ---- recursive part 0: node (Tree.boink:5:1), edge n.kids, 1 env entry per level ----
# The level path: the env entries after the recursion base, less the local eaches `k` of the hole.
boink_rec_0_path = |boink_env, boink_base, boink_k| boink_env.sublist({ start: boink_base, len: boink_env.len() - boink_base - boink_k })

# The node of a hole (D5): the root place, then one walk step per level.
boink_rec_0_node = |boink_m, boink_env, boink_d, boink_k|
	boink_rec_0_path(boink_env, boink_d, boink_k).fold(boink_m.tree, |n, i| n.kids.get(i) ?? crash "boink: stale each index (Tree.boink:8:19)")

# The write of a handler (D5): one walk that rebuilds the path, in place when unique.
boink_rec_0_over = |boink_m, boink_env, boink_d, boink_k, boink_f| { ..boink_m, tree: boink_rec_0_walk(boink_m.tree, boink_rec_0_path(boink_env, boink_d, boink_k), boink_f) }
boink_rec_0_walk = |n, path, f|
	match path.first() {
		Err(_) => f(n)
		Ok(i) => { ..n, kids: n.kids.update(i, |k| boink_rec_0_walk(k, path.drop_first(1), f)) }
	}

# The site key: "" at the cap (D8). Its read set is the empty mask: it is never called again.
# Here K0 is 0 and E is 1, so the level of the next node is the env length less the base.
boink_rec_0_key = |_, boink_env, boink_d| if boink_env.len() - boink_d >= 64 "" else "r"
```

| Output | What boink writes |
| --- | --- |
| Op specs | One table `boink_rec_0_ops` with the body's specs (its own label table first). At the root render: op 7 `\u(2)n:/tree`, then the site. At the site: op 7 `\u(2)n:n.kids[]` in the edge item, then op 6 with `n` 0, `b` the empty mask, `text` the key, `branch` `\|_\| boink_rec_0_table(...)` (the body table, or the cap table for "") |
| Holes, handlers | In the hole and act tables of the module, as today. A hole of the body reads `n` with `boink_rec_0_node(boink_m, boink_env, boink_d + K0, k)` |
| The view (`boink_view`: server render, the law, DVUI) | `boink_rec_0_view = \|key\| if key == "" boink_rec_0_cap else View.el(...)`, recursive through `Switch(0, boink_rec_0_key, boink_rec_0_view)` in the edge item, and `Keyed("\u(2)n:n.kids[]", ...)` around it |
| A component | The same, with `boink_step, boink_props` in front; the node is `(boink_props.node.get)(...)` walked; the write is `(boink_props.node.over)(...)` with the walk; the base of the site is `\u(2)node:node.kids[]`, joined to the use's named base. A self-use passes `boink_props` unchanged; a value prop reads `boink_rec_0_args(...)` (D6) |
| Explain | `Tree.boink:5:1  recursive part node: edge n.kids (1 entry per level), cap 64, exact labels to depth 20` |

An app or component with no recursive part gets none of this.

## 7. The problems S1 to S8

### 7.1 S1: paths of unknown depth

| | |
| --- | --- |
| Found | A label is a static path text. Read sets and write sets are paths of the template's label table, resolved and interned by the engine when a template compiles (G1 to G6) |
| Options | A: a pattern label with a repeat, matched by a new engine rule. B: exact paths per depth, from relative labels joined at each run-time compile (G1). C: one label for the whole tree (`tree`): every write in the tree wakes every node on the origin path and every list |
| Decision | B, with a named write base (D3) |
| Why | No engine change. Exact: probe Q2 (`tree.kids[].kids[].kids[].v` at depth 3) and Q3 (1 hole). A and C refresh the ancestors (probe M4). Limits: G5 and G6, section 7.8 |

### 7.2 S2: env depth

| | |
| --- | --- |
| Found | Generated code reads an item index with `env.get(d + step + k)`, `k` static. The engine pushes one env entry for each item block above the hole, at any depth |
| Options | A: a new env field with the path. B: decode the env as it is (D5) |
| Decision | B |
| Why | The recursion base and the local depth of each hole are static; the levels are between them. `E` entries per level (REC3). Probe (Roc): the node and the write from an env with a base of 0 and of 2 |

### 7.3 S3: a write deep in the tree refreshes only its node

| | |
| --- | --- |
| Found | Refresh starts at the root (4.6). A hole runs when its read set meets the write. A stored each whose keys miss the write (or whose list an item label keeps, G4) refreshes only its hot item (the origin step) and stops there |
| Options | A: a new refresh that starts at the origin. B: the existing rule with exact paths |
| Decision | B |
| Why | Probe: a write of `v` at depth 3, 1, 0 of a 40-node tree calls 1 hole and 0 keys holes each time; the debug check (every hole called again) finds nothing stale. A write of a node's whole `kids` list calls the holes and keys of that node's subtree only (Q6: 4 holes, 5 keys calls). D7 keeps the precondition: a node reads only its node, or an outer field through EL1 |

### 7.4 S4: module cycles

| | |
| --- | --- |
| Found | A component is a Roc module. boink has no cycle check; a self-use is a Roc import error |
| Options | A: self-use only, as a recursive function in its own module; cross-module cycles an error. B: merge the modules of a cycle into one generated module. C: refuse all component recursion; snippets only |
| Decision | A (D9) |
| Why | A covers the request's examples. B changes module names, imports and the route scan for a rare case. C forces a component tree into one file. The COMPONENT CYCLE message names the files and the fix (snippets in one file) |

### 7.5 S5: templates are compiled at build time

| | |
| --- | --- |
| Found | A template is a fixed op list; the item template of an each is inline in it. A switch branch is a boxed function, called when its key first shows, cached for each template, slot and key |
| Options | A: a new op "mount template by id". B: a derive for each level (loses S3: a new value builds the subtree again). C: a switch site whose branch gives the body again (D2) |
| Decision | C |
| Why | No new op. One compile for each depth, shared by all nodes of that depth (probe Q1: 4 compiles for 40 nodes; mutant M3, one key per node: 40). A new depth later compiles one more template (Q7). Unused depths are freed by the existing `UNUSED_MAX` rule |

### 7.6 S6: `bind:` and `Scope(s, a)` at each level

| | |
| --- | --- |
| Found | A `Scope` is a record of `get` and `over` closures. A use builds one for each bind from the parent's names |
| Options | A: a new `Scope` at each level that wraps the parent's (`get = \|m, env, d\| parent.get(m, ...).kids.get(i)`). B: one `Scope` for the whole part that walks the level path (D5, D6) |
| Decision | B |
| Why | A makes a closure type that grows with the depth: Roc cannot type it as one instance. B is one function at one type: the Roc probe type-checks the body at two state types with no polymorphic recursion, and writes the right node from the env |

### 7.7 S7: code size

| | |
| --- | --- |
| Found | Each `lift` instance costs code; each `View` variant costs code in each instance |
| Decision | No `Lift` instance: the part is template ops and a view built with `View` constructors, as boink output is today. One body function, one node walk, one over walk, one args function (when there are level args) for each recursive part. No new `View` variant |
| Check | The golden of section 11 counts one `boink_rec_0_*` of each kind; `sizes` records the example (section 12) |

### 7.8 S8: bounds, server render, hydration, the render law

| Item | Design |
| --- | --- |
| Runaway recursion | None: REC3 makes each level an item of a list of the parent node, and Roc values are not cyclic (G9) |
| Depth cap | D8. The site key is "" at the cap; the branch for "" is the cap element: `<template>` on html schemas (allowed in any HTML parent, shows nothing, hydrates), the neutral group of the schema on the tree targets. It has the static attribute `depth cap 64 reached: {@render node} at Tree.boink:8:19`, whose name is not a name: every printer leaves it out, and every check host prints its "refused" line (D8 and D15 of 0.0.7). Release: the element only |
| Exact labels | Exact while the app has at most 63 read paths and each path is under 256 bytes (G5, G6). Past them: correct and wider (probe chain, 3 read paths for each level: exact to depth 19; from depth 20 a write wakes the subtree past the 63rd path; from depth 36, every write of that depth wakes all). The design's site key reads nothing (the empty mask), so a level of that chain has 2 read paths, not 3. `boink explain` prints the depth to which the labels are exact: `floor((63 - p0) / p1)`, `p0` the read paths outside the part, `p1` those of one level |
| Server render | `View.render_page` walks the view: each level is a switch region in an each region, as an `{#if}` in an `{#each}` today. Lazy through the switch branch (G7). Pure Roc, no DOM |
| Hydration | runtime.js adopts the switch and each regions by their markers, as today. The engine mounts each level from the flags; the cache gives one compile per depth. No new marker |
| Render law | The check host and TestHost compare the live tree with `View.render` after each write, as today. The body view and the body ops come from the same analysis |

## 8. Targets

| Target | Path | Change |
| --- | --- | --- |
| web (browser, server render) | ops, HTML output | None beyond the generator |
| Blitz | ops, HTML output | None |
| DVUI | `view` lowered at run time; the switch branch is lowered when it shows | None. The cap element is the neutral group |
| macOS, Android, iOS | ops, tree output, the mobile wire | None: switch, each and write base exist; no new record or slot kind, so the wire lock does not change |

## 9. Errors

| Title | When | Found by | Golden |
| --- | --- | --- | --- |
| SNIPPET TYPE | A parameter of a snippet in a cycle has no type (TS4) | gen | `err_snippet_rec_untyped` (0.0.7) |
| REC EDGE | A snippet of the cycle has two sites; a site not in an `{#each}` over a list path of the node; the node argument is not the edge item. The message: "`node` renders itself from 2 places (lines 6 and 9): a node can render the next level from one `{#each}` over a list of the node, such as `{#each n.kids as k (k.id)}`" | gen | `err_rec_edge` |
| REC ARG | A constant argument of the site reads a node of the tree (the parent); an alias argument that is not passed unchanged | gen | `err_rec_arg` |
| REC PLACE | REC6, one message for each part | gen | `err_rec_place` (one file, three parts) |
| COMPONENT CYCLE | Two or more components use each other. The message lists the files and says: "a component can use itself; for components that use each other, put them in one file as snippets" | gen (the use graph of the build) | `err_component_cycle` |
| RENDER | A recursive snippet with a write that P3b refused in 0.0.7: no longer an error when the rules hold. Its 0.0.7 golden `err_snippet_rec_write` changes to the passing golden `rec_snippet_tree`, and a new error golden takes a cycle that breaks REC2 | gen | CHANGELOG line |
| Depth cap (run time) | D8: one "refused" line for each node at the cap, in the check build | the check hosts | spec H2 |

## 10. Tools

| Tool | What |
| --- | --- |
| `boink explain` (text, `--json`) | The line of 6.2 for each recursive part; for each hole of the body, its relative read set; for each handler, its relative write set |
| Language server | Hover on the site: "renders the next level of `node` (recursive part, cap 64)"; go to definition of the site goes to the `{#snippet}` or the component file. The scope check of `boink explain` against `scope.zig` covers the body |

## 11. Tests

Each rule has the smallest test that fails when the rule breaks. Goldens run in `zig build boink-test`; engine tests in `zig build test` (hostlib); specs in `spec-web`, `e2e-deploy`, `spec-blitz`.

| Test | Where | Step | Rule | Mutants it must kill |
| --- | --- | --- | --- | --- |
| E1 engine recursion | `hostlib/engine/engine_recursion_test.zig`, from the probe: Q1 to Q7 and the chain | `test` | S1, S3, S5 | M1 the edge base without `[]` (Q2, Q3 fail); M3 one key per node (40 compiles); M4 folded labels (4 holes); M5 plain scopes (4 holes) |
| G1 `rec_snippet_tree` | `tests/boink/rec_snippet_tree` (the 5.1 snippet, a 3-level tree, toggle, add a kid, `drop(k)`) | `boink-test` | REC1 to REC8 | the level path off by one (TestHost html after a deep toggle differs); the over walk writes the parent; the site base without `[]` (golden differs); the cap key with no base (`boink_env.len() >= 64`: H2 differs) |
| G2 `rec_component_tree` | `tests/boink/rec_component_tree` (TreeNode.boink with `depth + 1` and a pass-through bind `sel`) | `boink-test` | REC4, REC11, D6 | the self-use builds a new props record (closure chain: `roc check` fails or the golden differs); the args function ignores the level (padding wrong in TestHost html) |
| G3 `rec_mutual` | two snippets, `E` 1 and 2 (an each over groups, then kids) | `boink-test` | REC3 | one `E` for both snippets (TestHost html at depth 2 differs) |
| G4 `rec_outer_read` | a node shows `selected == n.id` | `boink-test`, spec H1 | REC7 | the edge each not watched: a write of `selected` leaves a deep node stale (law fails in H1) |
| G5 `rec_ctx` | a node with a `Ctx` handler | `boink-test` | REC5 | the zoom of the `Ctx` handler not walked (the reply writes the root node) |
| E2 to E6 | `err_rec_edge`, `err_rec_arg`, `err_rec_place`, `err_component_cycle`, the new REC2 golden in place of `err_snippet_rec_write` | `boink-test` | section 9 | each check removed in turn |
| G0 unchanged | every golden of today byte for byte, the P3b goldens too | `boink-test` | D10, D11 | a recursive table written for a module with no recursive part |
| H1 web tree | `tests/spec/rec_tree` (the component tree, depth 32, and a wide tree of 5,000 nodes): server render, hydration (`expect-hydrated`, `expect-adopted`, no repair line), `expect-law`; a toggle at depth 30 with `(expect-react ...)` of 1 hole; an add and a drop at depth 12 | `spec-web`, `e2e-deploy` | S3, S8 | the site key reads all (react count > 1); a region marker missing around a level (repair line) |
| H2 depth cap | the same app with a chain of 80: 64 levels shown, the cap element, `expect-log` of the refused line with the place, no repair line | `spec-web` | D8 | the cap off (80 levels; with a deep enough chain, a repair line from the parser cap) |
| H3 Blitz | H1 without server render on the Blitz driver | `spec-blitz` | targets | none new |
| T1 DVUI | `tests/boink/target_dvui_rec` and its `dvui-tpl` script: toggle, add, cap | `boink-test`, `dvui-tpl` | targets | the view's site not lazy (the lowering does not end: the step's time limit) |
| T2 macOS, Android, iOS | `examples/macos/rec` on the Linux test host; the Android twin and the parity corpus (lock refreshed in place, no wire version bump) | `macos-linux-test`, `android-linux-test`, `mobile-parity`, `ios-core-test` | targets | none new (transcripts) |
| L1 tools | `tests/lsp` hover on a site; the explain line in G1 | `boink-lsp-test-1..3` | section 10 | the explain entry left out |
| S1 size | `sizes`: every app of today byte for byte; `examples/tree` recorded | `sizes` | section 12 | a recursive table written for an app with none |

## 12. Size budget

| Item | Budget | Basis |
| --- | --- | --- |
| An app with no recursive part | 0 B: generated code byte for byte; no change in engine, runtime.js, core, hosts | G0, S1 |
| Engine (every host) | 0 B | D10 |
| One recursive part | Not more than the same app with the part unrolled to 3 levels by hand (row SR8 builds the unrolled twin once, measures both, and keeps the twin out of the tree) | S7 |
| `examples/tree` release wasm and `.br` | Measured in SR8, recorded in `perf/sizes.tsv`; budget = measured + 1 %, rounded up to 64 B | rules.md |
| Run time | A hole of a node: one walk of `level` list gets. A write: the holes on the origin path whose paths meet it. A new depth: one template compile | Section 7 |

## 13. Implementation rows

Order: SR1 first. SR2 and SR3 need SR1. SR4 can start at once (a test of the engine as it is). SR5 to SR7 need SR2. SR8 needs SR2 and SR3. SR9 last.

| Row | Work | Files | Checks | Size | Implementer |
| --- | --- | --- | --- | --- | --- |
| SR1 | Analysis: cycle graph with writes and self-uses (on RV10's graph), site and edge (REC2, REC3), level args (REC4), REC5 to REC7 checks, errors of section 9 (but COMPONENT CYCLE) | `zig/boink/src/gen.zig`, `scope.zig`, error goldens | `boink` unit tests, `boink-test` (G0, E2 to E4) | L | Opus |
| SR2 | Emit: the path, node, over, args, key functions; the body op table with its label table; the bases; the site op; the recursive view; components (props passed down); explain line | `gen.zig`, goldens G1 to G5 | `boink-test`; G mutants | L | Opus |
| SR3 | COMPONENT CYCLE: the use graph of the build (routes too), the message; self-use resolution to the site | `zig/boink/src/main.zig`, `gen.zig`, `routes.zig` (scan only), `err_component_cycle` | `boink-test` | M | Sonnet |
| SR4 | Engine test E1 from the probe, with its mutants | `hostlib/engine/engine_recursion_test.zig`, `root.zig` (test import) | `test`; M1, M3, M4, M5 | S | Sonnet |
| SR5 | Web specs H1, H2, H3 and the example app | `examples/tree/`, `tests/spec/rec_tree/`, `tests/spec/specs/rec_*.scm` | `spec-web`, `e2e-deploy`, `spec-blitz` | M | Sonnet |
| SR6 | Targets T1, T2 | `tests/boink/target_dvui_rec/`, `examples/macos/rec/`, `examples/android/rec/`, `tests/mobile/parity/rec/`, `build.zig` lists | `dvui-tpl`, `macos-linux-test`, `android-linux-test`, `mobile-parity`, `android-batch-replay`, `ios-core-test` | M | Sonnet |
| SR7 | Tools L1 | `lsp_analyze.zig`, `tests/lsp/` | `boink-lsp-test-1..3` | S | Sonnet |
| SR8 | Sizes: the unrolled twin measure, `perf/sizes.tsv`, CHANGELOG numbers | `perf/sizes.tsv` | `sizes` | S | Sonnet |
| SR9 | Docs: TEMPLATES_DESIGN (the component and snippet rows, REC rules, the errors), GUIDE section "A tree that changes" (the 5.1 examples, the cap, the cost), BOINK_WRITES 3.1 (the named base in a recursive part), CHANGELOG | `docs/`, `CHANGELOG.md` | checklist 14 | S | Haiku |
| SR10 | Real OS runs (macOS and iOS jobs on GitHub runners, the Android device checklist) | none | GitHub `macos.yml`; `android-device` | S | the user |

## 14. Release checklist (0.0.8)

- [ ] The user approved this design (request 11.2).
- [ ] E1, G0 to G5, E2 to E6, H1 to H3, T1, T2, L1 pass; each mutant of section 11 recorded as killed.
- [ ] Every golden of today is byte for byte the same (G0); `perf/sizes.tsv` shows 0 B for every app of today.
- [ ] `examples/tree` is not larger than its 3-level unrolled twin; its size is in CHANGELOG.
- [ ] A server-rendered tree 32 deep hydrates with no repair line; a toggle at depth 30 calls one hole (`expect-react`).
- [ ] The depth cap line names the place; the cap is in GUIDE and in `boink explain`.
- [ ] The mobile wire version is unchanged (`mobile-parity`, lock refreshed in place only).
- [ ] Docs of SR9; CHANGELOG under `## Unreleased`: New (recursive components, recursive snippets with writes), Changed (`err_snippet_rec_write` is now a passing form; the RS3 message), Tests and tools.
- [ ] `core`, `html`, the platforms and `boink` build with the release nightly with 0 warnings.
- [ ] The user approved the release.

## 15. Fit with 0.0.7

| 0.0.7 part | Relation |
| --- | --- |
| `{@render e}` (P2) | Unchanged. A view value can stand in a node (REC5) |
| P3a typed parameters | Required for the snippets of a cycle (REC1) |
| P3b stateless cycles | Unchanged (D11). The cycle graph is shared; the lowering is chosen by "the cycle writes" |
| D8 and D15 (the dropped-attribute line) | Reused for the cap line |
| D11 (512 nesting in one compile) | Still holds for each level; D8 of this design bounds the whole tree |

## 16. Not in 0.0.8

| Item | Why | Later path |
| --- | --- | --- |
| Two or more sites in one snippet (a binary tree `left`, `right`) | The level path has no site tag; and with exact labels each chain of sites is its own template (a full binary tree compiles one template for each node) | A site tag in the env through indexed keys (G8, `"\u(01)<i * S + j> <key>"`), no engine change; measure the compiles first |
| A direct site with no each (`{@render node(n.next)}`) | No env entry, so the level is not in the env | The site key carries the level (the branch gets its key), or a one-item each |
| Components that use each other | S4 | Merge the modules of a cycle (7.4 B) |
| `select=`, `lazy` on an edge, slots on a self-use | Each needs its own rule for the hot item and the frames across levels | One row each, with a probe |
| A depth option (`depth={n}`) | The fixed cap covers the known cases | Q2 |

## 17. Probe

`experiments/stateful-recursion/` (`run.sh` runs both). The riskiest assumption is the refresh: that the engine as it is gives exact per-depth paths through run-time compiled branches, so a deep write calls the holes of one node, with one compile per depth.

Engine side, `probe_test.zig` (the shared engine with a fake host, as `engine_context_test.zig`; compiler zig 0.17.0 of `tools/`):

| Check | Result |
| --- | --- |
| Q1: a tree of 3 kids, 4 levels (40 nodes) mounts | 40 hole calls; 4 branch compiles (one for each depth) |
| Q2: the read set of a node's hole | depth 0 `tree.v`, depth 1 `tree.kids[].v`, depth 3 `tree.kids[].kids[].kids[].v` |
| Q3 to Q5: a write of `v` at depth 3, 1, 0 | 1 hole call, 0 keys calls each; the debug check finds nothing stale |
| Q6: a kid added at depth 2 (a write of the whole `kids`) | the node's subtree only: 4 holes, 5 keys calls; no compile |
| Q7: a kid added past the mounted depth | 1 compile; its path `tree.kids[].kids[].kids[].kids[].v` |
| Chain of 48 (3 read paths for each level: `v`, `kids`, the site key) | exact to depth 19 (1 hole at depth 10, 15, 19); 20 to 35: 27 or 28 holes (the subtree past the 63rd read path); 36 and deeper: all 48 (paths over 256 bytes). The debug check is clean at every depth. 106 read paths |
| Mutant M1: the edge base without `[]` | killed (Q2) |
| Mutant M3: one switch key per node | killed (Q1: 40 compiles) |
| Mutant M4: folded labels (`/tree.v` at every depth, the pattern idea) | killed: 4 holes at depth 3 (the ancestors); 11 at depth 10 of the chain |
| Mutant M5: plain label scopes with the root label `kids` | killed: depth 1 and depth 3 both read `kids[].v`; 4 holes |

Roc side, `app.roc` (web platform, compiler nightly-2026-12-16, the pin): the code of section 6.2 by hand, generic in the state type.

| Check | Result |
| --- | --- |
| `roc check` | No errors, no warnings |
| `roc test` | 104 passed (6 of the probe, the rest of core) |
| The body at two state types (`Model`, a nested `ModelB`) | Type-checks; same HTML. No polymorphic recursion error: the recursion is at one state type |
| The node and the write from the env, with a base of 0 and of 2 | The node at path `[1, 0]` toggles, its sibling does not |
| The cap (6 in the probe) on a chain of 10 | 6 levels |
| `Template.lower` of the view | Finite: the body past level 0 is in branches |
| Test of the test: the cap off, the write without the base, the node path off by one | each kills at least one expect (1, 1 and 3 failed); restored |

Not probed: the browser hydration of nested switch regions at depth 32 (spec H1 is the first), and the generator itself.

## 18. Open questions

| # | Question | To | Recommendation |
| --- | --- | --- | --- |
| Q1 | One site for each snippet (D4, REC2): a binary tree with `left` and `right` is refused in 0.0.8 | user | Yes. Lists cover the request's examples; two sites cost one template for each node (section 16) |
| Q2 | The depth cap: 64 levels fixed (D8), or a `depth={n}` option on the root render | user | 64 fixed in 0.0.8. Add the option when an app asks |
| Q3 | Components that use each other: an error (D9), or merge their modules | user | Error, with the hint to use snippets in one file |
| Q4 | P3b cycles with no write keep the value form (D11), or move to this lowering (fine refresh for read-only trees too) | user | Keep: less code, and a read-only tree changes as a whole |
| Q5 | An outer read in a node (`selected`) refreshes every node on a write of that field (REC7) | user | Accept, as for `{#each}` items today; `boink explain` says so |
| Q6 | A level arg that reads the parent node is an error (REC ARG) | user | Yes: it breaks S3 (the kid would miss the parent's write). The kid reads its own fields |
| Q7 | Exact labels only to about 63 read paths in the app (G5); deeper levels refresh wider | user | Accept for 0.0.8 and print the exact depth in `boink explain`. A later engine row can give a recursive part its own bit pool |
