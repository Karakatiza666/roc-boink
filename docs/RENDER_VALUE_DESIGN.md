# `{@render e}`: a plain view value in a template (design, Boink 0.0.7)

Row RV0 of the 0.0.7 release. Source: the TalonRegistry request, version 3 (2026-12-21), sections 1.2, 5 (P2), 6 (P3a, P3b), 9.1 steps 5 and 7 to 9, 11.1. This document is the design and the plan of rows. It does not change code. Revision 2 (RV0b) applies the user's answers of 2026-12-21 (section 18): every target takes the value form in 0.0.7 (Q2), and the check build's repair line names the `{@render}` place (Q4). The probe of section 17 is in `experiments/render-value/`.

| Part | Priority | This document |
| --- | --- | --- |
| P2: `{@render e}`, a stateless plain view value in any template place | 1 | Sections 2 to 10 |
| P3a: typed snippet parameters | 2 | Section 11 |
| P3b: stateless recursive snippets | 2 | Section 12 |
| Stateful recursion (0.0.8) | not in 0.0.7 | Section 13: how this design leaves room for it. Built in 0.0.8: `docs/STATEFUL_RECURSION_DESIGN.md` |

## 1. Facts, checked in the code (Boink 0.0.6, base of `next-007`)

### 1.1 The facts of the request (T1 to T9)

| # | Verdict | Where in the code | Note |
| --- | --- | --- | --- |
| T1 | True | `docs/TEMPLATES_DESIGN.md` 476; a component is a generated Roc module | Docs only; not changed by this design |
| T2 | True | `zig/boink/src/gen.zig` `pushSnippet` (4541): "`x` renders itself: snippets cannot be recursive"; golden `tests/boink/err_snippet` | |
| T3 | True, but too narrow | `gen.zig` `renderKind` (4519 to 4535), lowering (10325) | The R3 path takes any expression, not only `Mod.view`: at the root of an app template (not in an `{#each}`, not in a component, not in the content of a use), with no read of a template name. Example: `{@render people_table}` in `examples/table/Table.boink` 41 (a `<script>` value). It is allowed in an `{#if}` at the root. See D2 |
| T4 | True | `parse.zig` `atTag` (880): only `{@render}` and `{@const}`; `{@html}` is UNKNOWN TAG. The language server offers `{@html expr} (not yet in boink)` (`lsp_analyze.zig` 901) | |
| T5 | True | `View.roc` 85 (`Derive`), 345 (`computed`), 713 (`derive_of`), 944 (`render_at` prints the child); `Template.roc` 208 (op 16, `n` 0), 279 (`derive_box`); `hostlib/engine/engine.zig` 1985 to 2094 (`deriveChild`, `sameShape`) | `sameShape` compares `a` and `b` of each op of the child: a static text that changes is a new shape, so the child mounts again |
| T6 | True | Probe (section 17): a recursive `Tree -> View({})` 32 deep and with 5,000 elements renders | |
| T7 | True | `View.roc` `keeps_name`, `tag_of`, `without_refused` in `render_at`; runtime.js `refuses` in the template markup parser (276); `hostlib/urls.zig` | A derive child is compiled from the same markup as any template, so it gets every XS1 rule |
| T8 | True | `docs/TEMPLATES_DESIGN.md` 1039, 1069; `content.zig` runs on template markup only | |
| T9 | True, with one more fact | `gen.zig` `renderKind` (4491) | In a component, a `name(args)` that is not a snippet is always a slot (else SLOT). A plain view is never reached there. The slot list comes from the renders themselves (`scope.zig` `slotsIn`) |

### 1.2 Other facts that the design uses (F1 to F12)

| # | Fact | Where |
| --- | --- | --- |
| F1 | Hydration adopts a derive child by place: a derive slot has no region marker, and its blocks are adopted from the current server node | runtime.js 175 to 178 (`MARKED` has no derive), 1837 to 1842 (`adoptNode`, the `!kk` path) |
| F2 | No hydration test has a derive today. `examples/hydrate_l3` has none | `examples/hydrate_l3/app.roc`, `specs/*.scm` |
| F3 | The engine uses the read set `b` of op 16 with `n` 0: the derive runs only for a write that meets it. `Template.lower` gives `b` "" (all) | `hostlib/engine/compile.zig` 1867 to 1886 |
| F4 | A hole in a derive child with no labels reads `DERIVE_PLACE`: a write that does not change the value calls none of them | `engine.zig` 1985 to 1993; `compile.zig` 1372 |
| F5 | "At most 15 derives in a template" applies to the reader form (`n` 1) only. The child form (`n` 0) has no such limit | `compile.zig` 81, 1898 |
| F6 | The template compiler recurses once for each level of element nesting. The web wasm stack is 1 MiB. No depth limit is written | `compile.zig` `node` (1612, 2111); `scripts/roc-build-app.sh` 72 |
| F7 | A release web build of a template app does not build `view` (no static render), so `View.render_at` is not in it | `platforms/web/main.roc` 149 to 151; `docs/BUILD_FLAVORS.md` 1.1 |
| F8 | `boink check` maps Roc's reports to the `.boink` file by position only. No report gets a boink title or hint | `main.zig` P9 (675 and on); goldens `tests/boink/check_map*` |
| F9 | `boink explain` prints no line for a snippet or a snippet render | All `tests/boink/*/*.explain.txt` |
| F10 | The HE1 walk (INERT HOLE) already includes `{@render}` | `gen.zig` 516 |
| F11 | The check host prints a line for each name that the engine leaves out ("boink: refused attribute ...") | `platforms/web/host/host.zig` 1893; `compile.zig` 2152 |
| F12 | The Roc 12-16 checker refuses a recursive walk `View({}) -> View(s)` whose type variable is only in its result ("polymorphic recursion"). A parameter that carries `s` (`s -> {}`) makes it pass | Probe, section 17 |

## 2. Decisions

| # | Decision | Why |
| --- | --- | --- |
| D1 | The spelling is `{@render e}`. The fallback `{@view e}` is not needed | Section 3: boink tells R1 to R4 apart from names and places that it knows before the types |
| D2 | R3 keeps its rule of today (any expression at the app root that reads no template name, or with `at`), not only `Mod.view` | `examples/table` uses `{@render people_table}`; a narrower R3 breaks it |
| D3 | `{@render Mod.view}` (no `at`) in a component or an item is the value form, not an error. `{@render Mod.view at p}` there stays the error RENDER, with the new hint | Without `at`, it reads no template name, so it is a constant value: the value form gives the correct result. A view with state (`View(Model)`) is a Roc type error at the `{@render}`, with a boink hint (D9). Deviation from the request, R3 row: open question Q1 |
| D4 | Core gets `View.stateless : View({}) -> View(s)` and `View.value`, and `Template` gets `value_branch`. No new `View` variant, no new op code, no new host op | Request 5.1. The engine has the child form of op 16 |
| D5 | `View.stateless` is its own walk, not a `Lift` instance. It keeps elements, texts, static attributes, holes and blocks; it removes handlers, subscriptions and tasks | One instance for each state type (one in a routed app). A `Lift.lift` instance would keep handlers that write nothing, and a `Ctx` handler could still run effects |
| D6 | The value is one op 16 (`n` 0) with the read set of a text hole of the same expression in `b`, and the place (`Page.boink:12:5`) in `a` | F3: the engine calls the derive only for a write that meets the read set |
| D7 | The key of the value (PV4) is the tuple of the values of its read entries (the paths that the read set names; a `{@const}`, a payload, a slot argument or a constant snippet argument by its name). With `key={k}`, the key is `k` | The test with `==` reads only what `e` reads. `Str.inspect` (the `{#await}` default key) allocates a text of the whole value on each write. The key holds the parts of the model that it names (a `List`, a `Str`), and the view from data holds the ones it shows: the next write to such a part copies it one time. A new key builds the view again, which costs as much as the copy or more. The check host's capture check counts the tables of child derives (the table in the slot and the tables of the entries compiled for the child) as allowed holders (docs/BOINK_SIGNALS.md 6.7), so the render law holds after such a write. A copy of the key at each refresh costs the same and needs a deep copy that Roc does not have; a hash of the key can be equal for two keys |
| D8 | A dropped handler becomes a static attribute whose name has a space (`onclick left out: {@render} has no state`). Every printer and host leaves it out by the XS1 name rule, and the check host prints its "refused" line (F11). The tree output of the engine (DVUI, macOS, Android, iOS) gets the same name rule (D15) | One console line in the check build. Release: no line, a few bytes of text in core |
| D9 | One new mechanism in `boink check`: report notes. The generator writes, in the `.roc.map`, a title and a hint for a range of generated code. The mapper puts them on a Roc report whose position is in that range | VIEW KEY, the type of `e` (RENDER TYPE hint) and ARGUMENT TYPE (P3a) are Roc type errors that boink cannot see before the types (F8) |
| D10 | Every target takes the value form in 0.0.7: web (browser, server render), Blitz, DVUI, macOS, Android, iOS. There is no VIEW TARGET error and no schema flag | User decision Q2. Section 8: the derive child form is in the shared engine, and the mobile wire already has slot kind 16 |
| D11 | The engine template compiler gets a nesting cap of 512 elements. A deeper element is left out, with a "refused" line in the check host | PV9: a deep view must not crash. 512 is the depth cap of the Blink HTML parser. Open question Q3 |
| D12 | P3a: a typed parameter adds one unused top-level check function at each render site. Roc type-checks it and does not compile it | TS3: the error is at the argument; 0 B in a release build |
| D14 | The check build's hydration repair line names the `{@render}` place (`... in {@render} at Package.boink:14:21`). The place is the `a` of op 16; a check-only export gives it to runtime.js | User decision Q4. Section 6.1 |
| D15 | The engine's tree output leaves out a static attribute whose name is not a name (`names.isName`), as the HTML output does, and tells `refused`. The tree hosts set `compile.refused` to their log line in a check or debug build | D8 on DVUI, macOS, Android, iOS: without it, the dropped-handler attribute goes to the native host as a prop (DVUI prints "unknown prop"; the macOS and mobile appliers get an attribute they do not know) |
| D13 | P3b: each snippet of a cycle becomes a Roc function that gives `View({})`, with hidden parameters `boink_m, boink_env, boink_d` (and `boink_step, boink_props` in a component) in front of its own. The first render from outside the cycle is the value form | RS2. The hidden parameters let the body read model names as a hole does |

## 3. Syntax and resolution (5.2)

### 3.1 Parse

`{@render e}` and `{@render e key={k}}`. The parser (`atTag`) reads the hole as today, then splits it at the top level:

| Token sequence at depth 0, after the first expression token | Meaning |
| --- | --- |
| `key` `=` `{...}` | the option `key=` (a Roc expression never has a name and `=` after an expression at depth 0) |
| any other `name` `=` | an unknown option: RENDER |
| `at` (as today) | R3 `at` |

Errors at parse (RENDER): no expression; `key=` with no braces, or empty braces; an option two times; an unknown option. `key=` on R1, R2 or R3 is RENDER at the generator (the generator knows the form).

### 3.2 Resolution (in `Gen.renderKind`, before the types)

The generator knows these name sets at the render: the snippets of the template, the slots of a component (from its renders), the `<script>` definitions (`script_names`), the values of the imports (`imported`), and the template names in scope (`resolve`).

| Step | Test | Form |
| --- | --- | --- |
| 1 | `name(args)`, `name` a snippet of the template | R1 |
| 2 | In a component: `name(args)`, `name` not a snippet, not a `<script>` definition, not an imported value, not a template name | R2 (slot) |
| 3 | Has `at p` | R3. In a component, an item or the content of a use: RENDER, with the hint of D3 |
| 4 | No `key=`; at the root of an app template (no `{#each}`, no component, no content of a use); reads no template name | R3, as today |
| 5 | Any other | R4, the value form |

A snippet or slot name that is also a `<script>` definition or an imported value is NAME CLASH, at the `{#snippet}` (snippet) or at the render (slot). `scope.zig` (`slotsIn`) must use the same exclusion as step 2, so the language server and the use-site checks see the same slots: it gets the script and import names of the file it scans.

Why no case is left that needs types:

| Case | How it is decided |
| --- | --- |
| R1 or R2 against R4 with a call | By the name sets above. NAME CLASH removes the overlap |
| R3 against R4 | By place, `at`, `key=` and the read set, not by type. The two forms give the same result for an expression that reads no template name, except the type: R3 needs `View(Model)` (or a free `View(s)`), R4 needs `View({})` |
| An expression at the app root that reads no template name and has the type `View({})` (an annotated constant) | Step 4 makes it R3, so Roc reports a type mismatch at the `{@render}`, with the hint of D9: write `{@render View.stateless(e)}` |

## 4. Core helpers (PV2)

| Function | Module | Type | Meaning |
| --- | --- | --- | --- |
| `stateless` | `View` (public) | `View({}) -> View(s)` | The view with no state, at any state type. Rules in 4.1 |
| `value` | `View` (public, for generated code) | `(s, List(U64), U64 -> k), (s, List(U64), U64 -> View({})) -> View(s) where [k.is_eq : k, k -> Bool]` | A `Derive` that reads the key with the model, the env and the depth (as an item hole). An equal key (`==`): `Err(Same)`, and the build function is not called. Else the child `stateless(build(m, env, d))` and the next derive |
| `value_branch` | `Template` (public, for generated code) | `View(s), (Template.Block -> Ctx(s)) -> Box((Template.Call(s) -> Template(s)))` | The `branch` of op 16 for a `View.value` node: `derive_box` of its function (the code of `lower_node` that `Template.lower` already has) |

The build function is a separate closure (not `k -> View({})`) so that the generated code evaluates `e` with the same prelude as a hole and does not rebuild `e` from the key. The probe (section 17) uses the form `k -> View({})`; both forms type-check.

### 4.1 Rules of `View.stateless`

| Node of `View({})` | Result in `View(s)` |
| --- | --- |
| `Text`, `El` with `Static` attributes | The same |
| `TextOf`, `Hole` attribute | A hole that calls the old one with `{}` and the env and depth of its block |
| `On`, `RemoveIf`, `OnList`, `Select` attribute | D8: `Static("on<event> left out: {@render} has no state", "")` |
| `Each`, `EachBy`, `Show`, `Switch`, `Keyed` | The same block, its holes read `{}` and their own env |
| `Gate` | Its child |
| `Sub` (subscription, task node) | `Text("")` |
| `Derive` | A derive that calls the old one with `{}` |
| `Await` | Its pending part (the task does not run) |

Each hole of the result reads `{}`, so no write of the template state wakes it except through the derive (F4).

## 5. Generated code (PV1 to PV5)

### 5.1 Analysis

| Step | What |
| --- | --- |
| Read set | As a text hole with the code of `e` (and of `k`): `Gen.note`. The each around it watches the outer names as for a text hole |
| Key entries | Without `key=`: the read entries (D7), in the order that `boink explain` prints them. No entry: the key is `{}`, so the value is built once, at mount. With `key=`: `k`, a `Str` |
| Writes | None. The value form is no writer: it adds nothing to a write set, a label or a mask |
| Place checks | HE1 (INERT HOLE) as for any `{@render}` (F10). A slot or block rule that wants one root: the value form is one root |
| Explain | One line: `Page.boink:12:5  view  {@render} value  reads p.readme` (with `key=`: `{@render} value, key=  reads ...`). R1 to R3 print nothing new, so their goldens stay the same |

### 5.2 Emit

One table for the values of a module, with the parameters of its hole tables (in a component: `boink_step, boink_props`):

```roc
# ---- values ----
boink_value = |boink_step, boink_props, boink_i|
	match boink_i {
		# Package.boink:14:21 {@render}
		0 => View.value(
			|boink_m, boink_env, boink_d| {
				p = (boink_props.p.get)(boink_m, boink_env, boink_d)
				# the prelude of the case's payload, as for a hole
				doc
			},
			|boink_m, boink_env, boink_d| {
				p = (boink_props.p.get)(boink_m, boink_env, boink_d)
				ReadmeView.view(doc)
			},
		)
		_ => View.text("")
	}
```

| Output | What boink writes |
| --- | --- |
| The view (`boink_view`; DVUI, the render law, `Html.render`) | `boink_value(boink_step, boink_props, 0)` at the node's place |
| The op specs | `{ c: 16, n: 0, a: "Package.boink:14:21", b: <read set>, i: 0, j: 0 }` |
| `boink_op` | one arm: `16 => { code: 16, n: 0, a: boink_o.a, b: boink_o.b, text: boink_st.text, keys: boink_st.keys, act: boink_st.act, branch: Template.value_branch(boink_value(boink_step, boink_props, boink_o.i), boink_cx) }` |
| The source map | `e` and `k` map to the `.boink` text, as a hole does. A report note (D9) on the key tuple (VIEW KEY) and on the build closure (RENDER TYPE hint) |

An app with no value form gets none of this: no table, no arm, no import. So its output is byte for byte the output of today.

### 5.3 Places (PV1)

| Place | Rule | Note |
| --- | --- | --- |
| App template, component, page, layout | Yes | |
| `{#if}`, `{#each}` item, `{#match}` case, `{#key}`, `{#await}` part | Yes | An item reads its item through the env as a hole does. A payload or a part value is a key entry by its name |
| Snippet body | Yes | Expanded in place: each render has its own value, with the snippet's arguments as key entries |
| Slot content | Yes | The op is in the content's op list, as a text hole of content; the content's scope and labels |
| Content of `template`, `noscript`, `iframe`, `xmp`, `noembed`, `noframes` | INERT HOLE | F10 |

### 5.4 Handlers and effects in `e` (PV5)

`e` has the type `View({})`. A handler there can only write `{}`. `View.stateless` removes it (D8). A `Ctx` effect, a subscription and a task are removed the same way. Blocks and holes in `e` stay: they read `{}` and their own env, so they cost one hole call each at a refresh of the child. Writes from a plain view in a template are 0.0.8 work.

## 6. Server render and hydration (PV6, PV7)

| Item | What happens | Change |
| --- | --- | --- |
| `Html.render` (`View.render_page`) | `render_at` calls the derive from nothing and prints its child at its place, with the escaping and the refusals of every view. No marker for the derive. Pure Roc: it works with no DOM | None |
| Hydration | The engine mounts the derive child from the same model (the flags). runtime.js adopts the child's nodes by place (F1). No marker is needed: the server printed the same nodes in the same order | None in the adoption |
| A view that breaks the content model | The HTML parser moves nodes; adoption repairs (T8). The check host prints its repair lines and the law check prints its nesting line | D14: the repair line names the `{@render}` place (6.1) |
| Text next to a value (`{name}{@render v}`) | The server text is one node; adoption splits it (runtime.js 1826 to 1832) | None |
| Client navigation to another page | A normal mount of the derive child | None |

Risk: F2. No test covers derive adoption today. The spec of section 14 (H1) is the first.

### 6.1 The place in the repair line (D14, Q4)

| Part | Change |
| --- | --- |
| Generator (RV3) | Op 16 of a value has `a` = the place, `Package.boink:14:21` (already in 5.2) |
| Engine (`hostlib/engine/engine.zig`) | `pub fn anchorPlaces(out)`: for each live block and each slot of kind DERIVE whose op `a` is not empty, the anchor handle, then the pointer and the length of `a`. Generic code; only the web check host calls it, so no other host links it |
| Web check host (`platforms/web/host/host.zig`, `platforms/web/main.roc`) | An export `anchor_places(fill)` in the form of `anchor_kinds`: `[count, anchor, ptr, len, ...]`, `fill` 0 frees it. Only the check flavor's export list (`main.roc` line 54) names it; `release.roc` does not, so the release wasm has none of it |
| runtime.js `hydrateFrom` | In check mode, when `x.anchor_places` exists: a `Map` anchor to place text, in `hy.places`. `adoptNode`, in the branch of a slot with no region kind (`make \|\| !kk`): when `hy.places` has the anchor, push its place on `hy.at` (a stack of its own, not `hy.stack`, so the J6 control rule does not change) before the blocks are adopted, and pop it after |
| runtime.js `repair` | `globalThis.boinkRepair?.(kind, n, root, hy.at?.at(-1))`: the innermost place |
| `check-repairs.js` | A line with a place gets ` in {@render} at <place>` at its end. Kind 4 (the root rebuilt) has no place |
| Byte cost | Release wasm: 0 B. Check wasm: the export and the walk. runtime.js (one file for every web app): estimate 200 to 300 B before compression, about 100 B with Brotli. RV12 measures it and records `runtime.js` and `runtime.js.br` in `perf/sizes.tsv` (a budget raise needs the manager's brief) |

## 7. Security, size and depth (PV8, PV9)

| Rule | How it holds |
| --- | --- |
| PV8 | The child is lowered by `Template` and compiled by the engine from template markup, as a switch branch. `Html.render` prints it with `render_at`. Both have every XS1 rule. P2 adds no `innerHTML`, no raw text path |
| PV9 size | No limit in Boink. Cost of a new value: one run-time template compile of the child, linear in its nodes. Each new value is a new shape when a static text changes (T5), so the child mounts again. A hydrated page has the data two times (HTML and flags) |
| PV9 depth | D11: the engine template compiler leaves out an element deeper than 512 levels, with one "refused" line in the check host. `render_at` and `View.stateless` recurse in Roc: tested at depth 32 (probe) and in the web runner (section 14) |

## 8. Targets (PV10)

Every target takes the value form (D10). The app writes `e` with the builders of its target (`Html` on web and Blitz, `Dvui`, `Mac`, `Mobile`): `View.stateless` is target-neutral, and boink cannot check the tags of a Roc value. A wrong tag is a run-time check of the host (DVUI prints "unknown tag").

What each path does with a value, checked in the code:

| Target | Lowering | Derive child of op 16 | Change for 0.0.7 | Smallest test here | Runs on a real device or OS |
| --- | --- | --- | --- | --- | --- |
| web, server render | ops, HTML output | Run-time template (sections 5, 6) | None beyond rows RV3, RV12 | Section 14, H1 to H5 | Headless Chromium here |
| Blitz | ops, HTML output, `misplaced` set (`platforms/blitz/engine/engine.zig` 487) | As web | None | H6 (`spec-blitz`) | Here |
| DVUI | `view` at run time (`Template.lower_await_checked`); the value is a `Derive` node of the view, lowered with `lower_attr_checked` | The shared engine, tree output (`platforms/dvui/host/engine/engine.zig`) | D15 (else the dropped handler is an "unknown prop" line in `tree.zig` 429) | T1, T2 | DVUI headless host here (`dvui-tpl`) |
| macOS | ops, tree output, through the adapter (`platforms/macos/engine/adapter.zig`) | The adapter sends the child as TEMPLATE records, as a switch branch; the Swift applier has `BOINK_SLOT_DERIVE` (an anchor with no view, `Applier.swift` 283, 337) | D15; `compile.refused` set in the adapter's check build | T1, T3 (Linux test host) | AppKit only on a GitHub macOS runner: needs the user's approval to push (T5) |
| Android | ops, tree output, the staged macOS adapter, mobile wire v1 | Slot kind 16 is in `Wire.SLOT_KINDS` (`Wire.kt` 54); TEMPLATE, PROTO, SLOT records exist. No wire change, so the wire version stays | D15 through the adapter | T1, T4 (Linux recording sink, Kotlin replay) | Emulator or device: the A9 checklist, run by the user (no adb on this machine) |
| iOS | As Android | Slot kind 16 is in `Wire.slotKinds` (`platforms/ios/host/Core/Wire.swift` 53) | As Android | T1, T4 (Swift core replay on Linux) | SwiftUI host only on a GitHub macOS runner (T5) |

Facts behind the table:

| # | Fact | Where |
| --- | --- | --- |
| F13 | The derive child form (`n` 0) has run only on the HTML output: `engine_derive_test.zig` uses `Output.html` (170, 590). No tree host test has a derive | `hostlib/engine/engine_derive_test.zig` |
| F14 | The tree output passes every static attribute name to the host; only the HTML output applies `names.isName` | `hostlib/engine/compile.zig` 1963 (HTML), 2005 to 2012 (tree) |
| F15 | DVUI reports an unknown prop name as a check line | `platforms/dvui/host/tree.zig` 429 |
| F16 | The mobile wire is locked: a new record or slot kind would bump it. The value form needs neither | `packages/mobile/boink_mobile.h`; `zig build mobile-parity` |

Risk: F13. The tree path of `deriveChild` (mount, `sameShape`, remount of a new shape, `dropPart`) is generic code that no tree test runs today. T1 runs it first, on the recording output that the macOS, Android and iOS adapters share.

## 9. Errors (PV12)

| Title | When | Found by | Golden |
| --- | --- | --- | --- |
| RENDER | Parse (3.1); `key=` on R1 to R3; `at` in a component, an item or content (with the hint: "for a view built from values, write `{@render Mod.view(x)}`") | parse, gen | `err_render_parse`, `err_render_stateful_place` |
| NAME CLASH | A snippet or slot name that is also a `<script>` definition or an imported value | gen | `err_render_clash` |
| INERT HOLE | The value form in inert content | gen (HE1) | `err_render_inert` |
| VIEW KEY | A key entry whose type has no `is_eq`, without `key=` | Roc, with a report note (D9) | `err_render_key` (report.txt) |
| Roc type error, hint RENDER TYPE | `e` is not `View({})` (a `View(Model)` with handlers). The hint: "`{@render e}` takes a view with no state, `View({})`; a view with state goes at the root of an app: `{@render Mod.view at p}`" | Roc, report note | `err_render_type` (report.txt) |

A report note is a line in the `.roc.map`: a generated range, a title and a hint. The mapper of `boink check` uses the title in place of Roc's, keeps Roc's text, and adds the hint. Maps with no note do not change, so the `.roc.map` goldens of today do not change.

## 10. Tools (PV11)

| Tool | What it gives for the value form |
| --- | --- |
| `boink explain` (text and `--json`) | The line of 5.1 (form, read set, key) |
| Language server, hover on `{@render` | "a view value (`View({})`), built again when its reads change", then the read set and the key from the explain JSON (the path `explainAt` uses for holes). For a call of a function whose annotation P3 knows (`ReadmeView.view : Doc -> View({})`), the annotation. The server has no Roc type inference, so it does not show an inferred type |
| Language server, completion in `e` | As in a hole (`exprItems`); the `@` completion text names the three forms |
| Scope check (`boink explain` against `scope.zig`) | The same resolution of 3.2 in both |

## 11. P3a: typed snippet parameters (TS1 to TS7)

| Rule | Design |
| --- | --- |
| TS1 | `parse.Snippet` gets a type span for each parameter (or none). Today a `:` is the error SNIPPET "A snippet parameter is a name" (`parse.zig` 693) |
| TS2 | No change in alias or constant: the argument decides, as today |
| TS3 | For each render of a snippet with a typed parameter, one unused top-level function, `boink_check_N = \|boink_m, boink_env, boink_d\| { <prelude>; boink_arg_N_r : Row; boink_arg_N_r = <argument>; {} }` (in a component, with `boink_step, boink_props` first). Type variables in the annotation are written as `_`. Roc checks it and does not compile it (D12). The expansion of the body does not change |
| TS4 | A snippet in a recursive cycle with an untyped parameter: SNIPPET TYPE (with P3b only; without P3b the error of today stays) |
| TS5 | Hover on a parameter: its type, or "inferred at each use". Hover on the name in `{@render name(`: the snippet with its parameter types. Completion in the annotation: the type names that P3 knows (script, model module, imports) |
| TS6 | `boink explain` prints one line for each snippet with a typed parameter (its parameter types) and, for each of its renders, alias or constant for each argument. Untyped snippets print nothing new (F9), so the goldens of today stay the same |
| TS7 | SNIPPET TYPE (parse: `:` with no type, a type that does not parse at depth 0); ARGUMENT TYPE: a report note (D9) on `boink_arg_N_r`, the hint names the parameter and its type at the `{#snippet}` |

## 12. P3b: stateless recursive snippets (RS1 to RS5)

| Rule | Design |
| --- | --- |
| Cycle | Before lowering, a graph of snippet renders (a render in a snippet body, also in a nested block). A strongly connected part with a self edge or two or more snippets is a cycle |
| RS1 | Each snippet of a cycle: every parameter typed (else SNIPPET TYPE); no handler, `bind:`, write, `select=`, `Ctx` parameter, `<boink:*>` node, `{#await}`, component use. The first one found is the error RENDER (RS3) |
| RS2 | Each snippet of the cycle becomes `boink_rec_<name> : _, List(U64), U64, T1, ... -> View({})` (D13). The body lowers to `View.el`, `View.text` (a text hole is the text of its value), static attributes (an attribute hole and a `class:` or `style:` directive give a static value), `if` for `{#if}`, `List.map` for `{#each}` (so a key is not needed, and one that is written is not read), `match` for `{#match}`, a local for `{@const}`, the body for `{#key}`. A render in the cycle is a call; a render of a snippet outside the cycle is expanded in place by the same lowering. The first render from outside the cycle is the value form (5.2): its key entries are its arguments and the read entries of the whole cycle |
| RS3 | Message: "`node` renders itself, so it becomes a Roc function with no state: the handler at line 4 stops it. In 0.0.8 a cycle with state is a recursive part (`docs/STATEFUL_RECURSION_DESIGN.md`)." |
| RS4 | The data bounds the recursion; D11 bounds the nesting |
| RS5 | A snippet that is in no cycle is expanded as today |

Golden `tests/boink/err_snippet` changes when P3b lands: its untyped recursive snippet gets SNIPPET TYPE in place of the message of today (a CHANGELOG line).

## 13. Room for stateful recursion (0.0.8)

| 0.0.8 problem (request section 8) | What this design leaves open |
| --- | --- |
| S1, S6 paths of unknown depth | The value form writes nothing and adds no label. The read set format does not change, so a later pattern with a repeat (`tree(.kids#)*.open`) is free |
| S2 env depth | The child of op 16 reads its env from its block at run time, not from a fixed depth. A run-time path list in the env fits the same op |
| S3 fine refresh | Not in 0.0.7: a new value builds the child again. A stateful design can keep op 16 for a whole tree, or use a new switch kind, with no change to the value form |
| S4, S5 module cycles, build-time templates | P3b already lowers a cycle to Roc functions in one module (D13). 0.0.8 can lower a stateful cycle to functions that give `View(s)` with a run-time path, and swap the RS1 refusal for that lowering |
| S7 code size | `View.stateless` is one instance for each state type, never one for each depth. 0.0.8 must keep that rule |
| Syntax | `{@render e at p}` in a component stays an error (D3), so a later "value with state on a lens" form is free |

## 14. Tests

Each rule has the smallest test that fails when the rule breaks. Goldens run in `zig build boink-test` (`scripts/boink-test.sh`): the generated module and map byte for byte, then `roc check` and `roc test` of `app.roc` with TestHost expects. Specs run in `zig build spec-web` (`scripts/spec-web.sh`, apps from `spec-web-build`) and `zig build e2e-deploy` (examples/ssr).

| Test | Where | Step | Request | Mutants it must kill |
| --- | --- | --- | --- | --- |
| Core expects: `stateless` (a handler goes, a hole reads `{}`, blocks stay), `value` (an equal key is `Same`, the build is not called; a new key builds), `value_branch` (op 16 with the child) | `packages/core/View.roc`, `Template.roc` | `test-roc` | PV2, PV4 | `stateless` keeps `On`; `value` never gives `Same`; `value` calls build before the key test |
| G1 `render_value_basic` | `tests/boink/render_value_basic` (app, `{#if}`, `{#key}`, an await part) | `boink-test` | PV1, PV3, PV4 | the op 16 `b` written as "" (TestHost `evals` count for a write of another field grows); the key reads the model in place of the entries |
| G2 `render_value_component` | `tests/boink/render_value_component` (a page with `Props`, a `{#match}` payload) | `boink-test` | PV1, PV3 | `boink_step, boink_props` left out of the value table (roc check fails) |
| G3 `render_value_each` | `tests/boink/render_value_each` | `boink-test` | PV3 (items) | the item prelude left out; the env depth off by one (TestHost html after a reorder) |
| G4 `render_value_match`, G5 `render_value_slot` | `tests/boink/...` | `boink-test` | PV1 | content op left out of the slot list |
| G6 `render_value_key` | `tests/boink/render_value_key` | `boink-test` | PV4 `key=` | the key option ignored (a change that keeps `k` builds again: counter in the build) |
| G7 R1 to R3 unchanged | every golden of today (`snippet_names`, `slots*`, `l3_*`, `examples/table`) | `boink-test` | 5.2 | step 4 of 3.2 removed (`table` becomes R4 and fails `boink check`) |
| E1 to E4 | `err_render_parse`, `err_render_clash`, `err_render_inert`, `err_render_stateful_place` (messages.txt) | `boink-test` | PV12 | each check removed in turn |
| E6, E7 | `err_render_key`, `err_render_type` (report.txt) | `boink-test` | PV12, D9 | the report note not written; the mapper drops the hint |
| H1 hydration | `examples/ssr`: one more page with the value form in the page and in a `{#match}` case; specs `ssr_render_value.scm` (`expect-hydrated`, `expect-adopted`, no repair line, `expect-law`, then a navigation to a second value) | `e2e-deploy` | PV6, PV7 | `render_at` with a region marker around a derive (adoption repairs); a derive child mounted fresh at hydration |
| H2 recursion | `tests/spec/render_value_tpl` (a recursive `Tree`, depth 32 and 5,000 elements): server render, mount and hydration, each with a time limit | `spec-web` | PV9 | none (a size test); the probe expects cover the Roc side |
| H3 stateless check | the same app: a view value with a handler; `expect-log` of the refused line; a click does nothing; the page works | `spec-web` | PV5, D8 | `stateless` keeps the handler |
| H4 security | the same app: `href="javascript:alert(1)"`, `onclick`, `ONERROR`, tag `script`, a tag name with a space and `onerror=x`, the text `<script>` from data, in `Html.render` (a Roc expect in `examples/ssr`) and in the browser | `spec-web`, `test-roc` | PV8 | `render_at` of a derive child with `urls` false (the server prints `onclick`); `stateless` that turns a handler into `Static("on<event>", ...)` with a valid name |
| H5 content model and place | a `div` in a `p` from data: the page works; `expect-log` of a repair line that ends in ` in {@render} at <file>:<line>:<col>`, and of the nesting line | `spec-web` | PV7, T8, D14 | `anchor_places` not exported (no place); `hy.at` not popped (the next repair outside the value gets its place); the place pushed on `hy.stack` (a dirty control next to the value is reset, `hydrate_fields` specs) |
| H6 Blitz | H1's app without SSR on the Blitz driver: mount, a write, a new value | `spec-blitz` | PV10 | none new |
| T1 tree derive (all tree targets) | new `hostlib/engine/engine_derive_tree_test.zig`: the engine with `Output.tree` and a recording `H` (as `compile_tree_test.zig`). A derive child: mount (TEMPLATE, CLONE), a write that keeps the key (no record), a new value of the same shape (hole records only), a new shape (REMOVE, then a new TEMPLATE and CLONE), the block freed (no leak in the record counts); the D15 rule: the static attribute `onclick left out: ...` is not recorded and `refused` is told | `test` (engine unit tests) | PV4, PV10, D15 | `sameShape` always false (the same-shape step records a REMOVE); the D15 rule off (the attribute is recorded) |
| T2 DVUI | `tests/boink/target_dvui_value` (golden, a `Dvui` recursive view in a page) and its script in `dvui-tpl`: the first tree dump, a write of a read name (new dump), a write of another field (`expect calls` unchanged), the dropped handler line, no "unknown prop" line | `boink-test`, `dvui-tpl` | PV1, PV10 | the value node left out of the DVUI view (dump differs); D15 off ("unknown prop" line) |
| T3 macOS | `examples/macos/value` (a `Mac` recursive view), `tests/macos/value.steps` and `value.out` on the Linux test host | `macos-linux-test` | PV10 | the derive slot not routed by the adapter (transcript differs) |
| T4 Android and iOS | `examples/android/value` with `tests/android/value.out` and the parity with the macOS twin (`parity.py`); a corpus `tests/mobile/parity/value` (recorded op bytes, the lock refreshed in place, no version bump), replayed by Kotlin and by the Swift core | `android-linux-test`, `mobile-parity`, `android-batch-replay`, `ios-core-test` | PV10 | slot kind 16 taken out of `Wire.SLOT_KINDS` (Kotlin replay fails) and of `Wire.slotKinds` (Swift replay fails) |
| T5 real OS (not here) | The macOS workflow jobs (AppKit specs) and the iOS host build on a GitHub macOS runner with T3's app; the Android A9 device checklist with T4's app | GitHub `macos.yml`; `android-device` | PV10 | none new; needs the user's approval to push, and the user's device |
| D1 depth cap | `hostlib/engine` test: a template 600 levels deep compiles, the levels above 512 are left out, `refused` is told | `test` (engine unit tests) | PV9, D11 | the cap removed (the test overflows its stack guard or finds 600 levels) |
| L1 tools | `tests/lsp`: hover on `{@render` shows the read set; explain golden line in G1 | `boink-lsp-test-1..3`, `boink-test` | PV11 | the explain entry left out |
| P3a goldens | `snippet_typed`, `snippet_typed_alias`, `err_snippet_arg_type` (report.txt, ARGUMENT TYPE at the argument), `err_snippet_type_parse`; LSP hover test | `boink-test`, `boink-lsp-test` | 6.1 | the check function not written; the note not written; the `.boink` position not mapped |
| P3b goldens | `snippet_rec_tree`, `snippet_rec_mutual`, `err_snippet_rec_write`, `err_snippet_rec_untyped`; H1 with a recursive snippet | `boink-test`, `e2e-deploy` | 6.2 | the cycle graph off: the render is expanded as today and gives the RENDER error of today, so `snippet_rec_tree` fails |
| Size | `perf/sizes.tsv`: every app of today byte for byte; `render_value` and one typed-snippet example recorded | `sizes` (perf-record.sh) | costs, 6.1 | a value table written for an app with no value form |

## 15. Costs

| Item | Cost | Basis |
| --- | --- | --- |
| An app with no value form and no typed snippet | Generated code and Roc: 0 B (no generated code changes; the new core functions are not referenced, so Roc drops them). runtime.js: about 100 B with Brotli for D14 (6.1), in every web app. Engine host: D11 adds one depth compare to the template compiler, a few bytes in every host, recorded | Goldens byte for byte; `sizes` |
| First value form in an app (release wasm) | Estimate 6 to 15 KB: one `View.stateless` instance, the run-time lowering (`lower_node` and its boxes; about 5 KB for one body, `Template.roc` 297), one `View.value` instance for each key type | To measure in row RV3 on `render_value`, and to record in CHANGELOG |
| Each more value form | The two closures and one table arm: estimate under 1 KB | RV3 |
| Run time | A write that meets the read set: the key reads and one `==` on the key. A new key: `e`, `stateless`, the run-time lowering and the template compile of the child, linear in its nodes | PV9 |
| P3a check functions | 0 B in a release build | Measured in RV9 on one example |
| P3b | One Roc function for each snippet of a cycle, plus the value form | RV10 |

## 16. Implementation rows

Order: RV1, RV2, RV4 and RV6 can start at once. RV3 needs RV1 and RV2. RV5, RV7 and RV8 need RV3. RV9 can start with RV3 (other functions of `gen.zig`). RV10 needs RV3 and RV9. Revision 2: RV13 can start now (after RV6 is merged: both change `compile.zig`). RV12 can start now; its spec check is in RV5. RV14, RV15 need RV3 and RV13; RV16 needs RV15 (the macOS twin). RV17 waits for the user's approval.

| Row | Work | Files | Checks | Size | Implementer |
| --- | --- | --- | --- | --- | --- |
| RV1 | Core: `View.stateless` (the walk with the `s -> {}` parameter, F12), `View.value`, `Template.value_branch`, their docs and expects | `packages/core/View.roc`, `Template.roc` | `test-roc`; core mutants of section 14; `sizes` unchanged | S | Sonnet |
| RV2 | Parse and resolution: `key=` parse, R1 to R4 (3.2), NAME CLASH, RENDER messages and the D3 hint; `scope.zig` slot exclusion; the `@` completion text | `zig/boink/src/parse.zig`, `gen.zig` (`renderKind`), `scope.zig`, `lsp_analyze.zig` | `boink` unit tests; `boink-test` (all goldens of today unchanged); E1, E2, E4 | M | Opus (parse, generator, scope and server must agree) |
| RV3 | Generator: analysis (5.1), emit (5.2) in the view, the op specs and `boink_op` (with the place in `a`), components, items, content, await parts; the same output for every schema (no VIEW TARGET, no schema flag); explain line | `gen.zig`, `tests/boink/render_value_*`, `err_render_inert` | `boink-test`; G1 to G7, E3; size of `render_value` | L | Opus |
| RV4 | Report notes (D9): the `.roc.map` note line, the mapper; VIEW KEY and RENDER TYPE notes from the generator | `srcmap.zig`, `main.zig`, `gen.zig` (a small hook) | `boink-test`: E6, E7, `check_map*` unchanged | M | Sonnet |
| RV5 | Web tests: the SSR page and specs, the recursion, stateless, security and content model specs, the Blitz spec | `examples/ssr/`, `tests/spec/render_value_tpl/`, `tests/spec/specs/render_value*.scm` | `e2e-deploy`, `spec-web`, `spec-blitz`; H1 to H6 | M | Sonnet |
| RV6 | Engine nesting cap (D11) and its test (in progress; it does not take Q4, which is RV12) | `hostlib/engine/compile.zig`, its test | `test`; D1; `sizes` (wasm delta recorded) | S | Sonnet |
| RV7 | Tools: hover and completion for the value form | `lsp_analyze.zig`, `tests/lsp/` | `boink-lsp-test-1..3`; L1 | S | Sonnet |
| RV8 | Docs of P2: TEMPLATES_DESIGN (R1 to R4 table, the row of the value form, PV rules), GUIDE section "A view built from data (`{@render e}`)" with a recursive tree and the PV9 costs, RECIPES "XSS" line, CHANGELOG | `docs/`, `CHANGELOG.md` | review against this document | S | Haiku |
| RV9 | P3a (section 11): parse of types, check functions, ARGUMENT TYPE note, explain lines, LSP hover and completion | `parse.zig`, `gen.zig`, `lsp_analyze.zig`, goldens | `boink-test`, `boink-lsp-test`; P3a goldens; size of one example in CHANGELOG | M | Sonnet |
| RV10 | P3b (section 12): cycle graph, RS1 checks, lowering to functions, outer value form, `err_snippet` message change | `gen.zig`, goldens, the H1 recursive snippet | `boink-test`, `e2e-deploy`; P3b goldens | L | Opus |
| RV12 | Q4 (D14, 6.1): `anchorPlaces` in the engine, the check-only export `anchor_places`, runtime.js `hy.places` and `hy.at`, `check-repairs.js` | `hostlib/engine/engine.zig`, `platforms/web/host/host.zig`, `platforms/web/main.roc` (check export list only), `platforms/web/www/runtime.js`, `check-repairs.js` | `test`, `spec-web` (`hydrate*` specs unchanged), H5 with RV5; `sizes` (runtime.js, runtime.js.br, check and release wasm) | S | Sonnet |
| RV13 | Tree output: D15 name rule in the tree branch of the compiler; `compile.refused` set by the DVUI host and the macOS adapter (the mobile adapter is staged from it) in a check or debug build; test T1 | `hostlib/engine/compile.zig`, new `engine_derive_tree_test.zig`, `platforms/dvui/host/engine/engine.zig`, `platforms/macos/engine/adapter.zig` | `test`, `macos-engine-test`, `dvui-tpl`, `android-linux-test` (transcripts of today unchanged); T1 mutants | M | Sonnet (Opus if T1 finds a bug in the tree path of `deriveChild`) |
| RV14 | DVUI test T2 | `tests/boink/target_dvui_value/`, its script, `build.zig` (`dvui-tpl` list) | `boink-test`, `dvui-tpl` | S | Sonnet |
| RV15 | macOS test T3 | `examples/macos/value/`, `tests/macos/value.steps`, `value.out`, `build.zig` (`macos-linux-test` list) | `macos-linux-test`, `boink-test` (examples check) | S | Sonnet |
| RV16 | Android and iOS test T4: the app, the transcript and parity, the parity corpus and its lock (refreshed in place, wire version unchanged) | `examples/android/value/`, `tests/android/value.out`, `tests/mobile/parity/value/`, `build.zig` lists | `android-linux-test`, `mobile-parity`, `android-batch-replay`, `ios-core-test` | M | Sonnet |
| RV17 | Real OS runs (T5): push for the macOS and iOS jobs on GitHub runners; the Android A9 device run | none (CI and device runs) | GitHub `macos.yml`; `android-device` | S | the user (approval to push; the device) |
| RV11 | Docs of P3a and P3b: TEMPLATES_DESIGN snippet rows and TS, RS rules; GUIDE typed parameters and a recursive tree; CHANGELOG (with "stateful recursion is planned for 0.0.8") | `docs/`, `CHANGELOG.md` | checklist 11.1 | S | Haiku |

## 17. Probe

`experiments/render-value/app.roc` (on the web platform, compiler nightly-2026-12-16, the pin). It writes `stateless` and `value` outside core and checks them with four expects.

| Check | Result |
| --- | --- |
| `roc check app.roc` | No errors, no warnings |
| `roc test app.roc` | All pass (264, with the expects of core) |
| Test of the test: three expects changed to a wrong value (the expected HTML, the `Same` result, the op codes) | 3 failed, 261 passed; then restored |
| A walk `View({}) -> View(s)` with no `s` in a parameter | Refused: "polymorphic recursion" (F12). With a parameter `w : s -> {}` passed through unchanged: passes |
| `View.render_page` of the value at depth 2 | The child at its place, no derive marker, no handler attribute |
| Depth 32, 5,000 elements | Render as expected |
| The derive keeps its value | An equal tree: `Same`; another tree: a new child |
| `Template.lower` of the page | Op codes `[1, 10, 1, 16]`: the value is one op 16, its child is not in the static list |

Not probed: the browser hydration of a derive child (F2). It is the first spec of RV5 (H1).

## 18. Open questions

The user answered all ten on 2026-12-21: Q1, Q3 and Q5 to Q10 as recommended; Q2 and Q4 not as recommended (see their rows).

| # | Question | To | Recommendation |
| --- | --- | --- | --- |
| Q1 | `{@render Mod.view}` (no `at`) in a component or an item: the value form (D3) or the error that the request's R3 row asks? | TalonRegistry, user | Answered 2026-12-21: as recommended. The value form. It is a constant there, so the result is correct; a view with state gets a Roc type error with the RENDER TYPE hint. `{@render Mod.view at p}` there stays RENDER |
| Q2 | DVUI, macOS, Android, iOS: VIEW TARGET in 0.0.7? | user | Answered 2026-12-21: no. Every target takes the value form (D10, section 8, rows RV13 to RV17) |
| Q3 | A nesting cap of 512 in the engine template compiler (D11)? | user | Yes: 512 is the depth cap of the Blink HTML parser, so no page loses what a browser keeps |
| Q4 | The `{@render}` place in the check build's repair line (PV7) costs a few bytes in the one runtime.js of every web app. Take it, or keep the DOM path of the line of today? | user | Answered 2026-12-21: take it (D14, 6.1, row RV12) |
| Q5 | A dropped handler gives a "refused attribute" line with the text "left out: {@render} has no state" (D8), not a line of its own | user | Yes: no host code, the line names the event |
| Q6 | Talon asked for `View.stateless`; it is public in `View`. Is a public `View.value` (for generated code) acceptable in the stable API? | user | Yes, documented as the form that `{@render e}` writes |
| Q7 | P3b: no component use in a recursive cycle in 0.0.7 | user | Yes: a component use needs state and props functions; it came with stateful recursion in 0.0.8 (`docs/STATEFUL_RECURSION_DESIGN.md`) |
| Q8 | `err_snippet` changes its message (SNIPPET TYPE) when P3b lands | user | Yes, with a CHANGELOG line |
| Q9 | The fallback `{@view e}` is not needed (D1) | TalonRegistry | Tell Talon: the spelling is `{@render e}` |
| Q10 | Keep nodes when only the text of the value changes (`stateless` could make static texts into holes, so `sameShape` holds) | user | Not in 0.0.7: it costs a hole call for each text at each refresh; measure after Talon ships |
