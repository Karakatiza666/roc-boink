# boink schema: directives from the frontend schema

> Note (0.0.8): `<script module>` in this document is `<script public>` now, and the names that boink reads (`init!` and others) can stand in `<script>`. See [SCRIPT_MODULE_DESIGN.md](SCRIPT_MODULE_DESIGN.md).

Status: decided 2026-11-25 (O1 to O7 in the recommended form, section 8). Steps D1, D2 and D3 done (sections 10, 11 and 12); D4 and D4b done (docs/ANIMATION_DESIGN.md 8.5); D5 done (section 14); `bind:` and `class:` as schema entries done (section 16); targets and the DVUI schema (step T6 of docs/TEMPLATE_TARGETS.md) done (section 17); encoders and words (T7) done (section 18); the animation directives per frontend, the arg search order and the fold templates (step E5 of docs/ANIMATION_ENGINES.md) done (section 19); the view lowering (DL) done (section 20); the macOS schema (T11) done (section 21); the schema field `window` of the windowed list (LW2) done (section 22). Which entry lives in which schema today: 19.0. Since E6 (2026-11-26) `packages/core/Anim.roc` does not exist: the CSS engine is `html.Anim` (`packages/html/Anim.roc`). Summary row 4, section 5 and the D3 to D5 logs name `packages/core/Anim.roc` and the core entries as they were then. This plan replaces step A6 of docs/ANIMATION_DESIGN.md and changes the order of docs/TEMPLATE_TARGETS.md 5.2 (T5 before A6).

Base of the design: master `b4ab9e3`. The `[source: file:line]` labels give the lines at that commit. The probes of section 9 were scratch files (`.tmp/design/schema-probe/`); they are not in the repository.

User requirement: "I was hoping things like `in:`, `out:`, `animate:` etc. would be schema-defined, rather than hardcoded in the parser, so that the frontend system is more modular, and the parser is more general."

Labels: [source: file:line] read in the code or doc; [measured] run in a probe here or in a committed golden; [inferred] reasoning, not checked.

## 0. Summary

| # | Answer |
|---|---|
| 1 | The parser knows one grammar: `prefix:arg|mod|mod[=value]`, plus the `on<ev>` form. A schema entry maps a prefix to a Roc function that returns `Attr(s)`. `in:fade|global={{duration: 200}}` lowers to `Anim.intro(Anim.fade({ duration: 200 }).global())`. In the op list boink wraps it in a generated `boink_static_spec(...)`, so the engine sees the same `STATIC` op as the L3 form, by construction |
| 2 | Schema entries: `style:`, `class:` (section 16), the A6 directives, the `<boink:*>` kinds port, every, window, url, media, frame. Built-in form with schema data: `on<ev>`, `bind:` (its table, section 16), `<boink:task>`. `use:` does not exist |
| 3 | `.zon`, as decided in D5, with two changes: the HTML schema is also a `.zon` (`packages/html/boink.zon`), and a core schema `packages/core/boink.zon` holds the shared entries. Zig reads `.zon` with `@import` at build time, so there is no reader to write [inferred] |
| 4 | `Anim` and its directives go in core (`packages/core/Anim.roc`, `packages/core/boink.zon`). Every frontend schema includes core. The `data-boink-*` names are an engine contract, not HTML. Replaced at E5 and E6 (section 19): each frontend schema has its own engine and directive entries; the CSS engine is `html.Anim` |
| 5 | Gates: goldens and 78 release wasm byte-identical after the move; LSP completion from the schema; `foo:bar` with an unknown prefix is a boink error at its position |
| 6 | Steps D1 to D5 (section 6). The schema move (T5) comes before the animation directives. A6 becomes D3 (with D5 for `animate:`). A7 becomes D4 and changes only Roc and hosts |

## 1. Today: where directives live

| Item | Where | Note |
|---|---|---|
| Attribute kinds `plain, bind, class, style, on` | [source: zig/boink/src/parse.zig:60] | a closed enum in the parser |
| One modifier only, `|shape` or `|full`; `|quiet` is an error | [source: parse.zig:304-310] | `|a|b` gives "Unknown modifier `|a|b`" |
| Prefix match `bind:`, `class:`, `style:`, `on` + lower case | [source: parse.zig:311-326] | any other `x:y` is a plain attribute |
| A modifier on a non-handler is an error | [source: parse.zig:327] | |
| Void elements | [source: parse.zig:91-95, 247] | |
| Tag characters (no `_`) | [source: parse.zig:226] | DVUI break 3 |
| Boolean attributes (kind 13) | [source: zig/boink/src/gen.zig:241-246] | |
| `value` on input, textarea, select is kind 12 | [source: gen.zig:2233] | |
| `bind:value` / `bind:checked`: hole 12 + `input`, hole 13 + `change`, statement `p = <data>` or `p = <data> == "true"` | [source: gen.zig:2197-2210, 629-640, 642-645] | only 2 names in version 1 |
| `bind:` value noted as a read; handler analysed with its event data (`boink_bound` since boink 0.15.0), `ctx` | [source: gen.zig:905-915] | changes the read and write sets |
| `style:x={e}` is `Hole(14, x, boink_str(e))` | [source: gen.zig:2211-2218] | a plain hole |
| `class` + `class:x={c}` join into one hole | [source: gen.zig:2219-2226, 2271-2320] | reads every condition |
| Sub kinds and their argument names | [source: gen.zig:1120, 1133] | |
| `<boink:every ms>` integer, `<boink:media feature>` word list | [source: gen.zig:1153-1162; 15-21] | |
| `<boink:task>`: `key` under a `Switch`, a `Ctx` handler | [source: gen.zig:1176-1184] | |
| Static attribute in the op list: `{ c: 10, a: "name", b: lit }` | [source: gen.zig:3044-3046, 3122] | `b` is any Roc `Str` expression to Roc, a literal today |
| Upper-case tag is a component | [source: zig/boink/src/scope.zig:245-247] | not target data |
| LSP tags, sub arguments, 4 directives, 9 DOM events | [source: zig/boink/src/lsp_analyze.zig:698-700, 722-729, 731-768] | fixed lists |
| LSP hover: names in expressions only, no attribute hover | [source: lsp_analyze.zig:1093-1130] | |
| `Html.transition/intro/outro : Anim -> Attr(s)` = `Static("data-boink-t" / "-in" / "-out", a.text())` | [source: packages/html/Html.roc:474-483] | |
| `Anim :: { spec : Str }`, `Anim.css`, `text` | [source: packages/core/Anim.roc:7-23] | |
| Engine reads the names: `animBits`, global = last token `global` | [source: hostlib/engine/compile.zig:114-125] | `.html` output only [source: compile.zig:1086-1098] |
| `use:` | no match in zig/boink/src [measured: grep] | not a directive today |

Prefix use in the 139 `.boink` files of the tree (`.tmp` excluded): `class:` 89, `bind:` 58, `style:` 3, no other prefix [measured: grep]. So a strict "unknown prefix is an error" rule breaks no tracked template.

## 2. The general directive model (question 1)

### 2.1 What the parser knows

Grammar only. The parser does not know a prefix name.

```
attr      = on_attr | directive | plain
on_attr   = "on" [lower ident] mods [ "=" value ]          (built-in, as today)
directive = prefix ":" arg mods [ "=" value ]
mods      = { "|" ident }
plain     = name [ "=" value ]                             (no ":" and no "|")
```

`parse.Attr` gets `prefix: []const u8`, `arg: Span`, `mods: []Span` in place of `kind` and `mode`. The check "only a handler takes a mode", the `|quiet` error and the mode words move to gen, with the same message text (golden `err_quiet` stays byte-identical). Done in D1; see section 10 for the one added field (`form`).

### 2.2 What a schema entry gives

Two entry forms. A frontend schema has a list of them; each prefix has one entry.

| Field | `static` form (A6 directives) | `hole` form (`style:`) |
|---|---|---|
| `prefix` | `"in"` | `"style"` |
| `call` | Roc function `T -> Attr(s)`, must give `Static` (`"Anim.intro"`) | none |
| `arg` | how the arg becomes `T`: `"Anim.{arg}"` applied to the value | the attribute name: `"{arg}"` |
| `value` | `optional`: no value gives `({})` | `required` |
| `mods` | name and method: `global` -> `.global()`; `local` -> nothing | none |
| `hole_kind`, `wrap` | none | `14`, `"boink_str"` |
| `reads` | `none`: a value that reads a template name is a boink error (2.4) | `any`: an ordinary hole with read sets |
| `place` | `any`, or `each_item_root` (`animate:`) | `any` |
| `doc` | text for LSP completion and hover | the same |

### 2.3 Lowering

| `.boink` | View (`boink_view`) | Op list (`boink_spec_N`) |
|---|---|---|
| `<p in:fade>` | `Anim.intro(Anim.fade({}))` | `boink_static_spec(Anim.intro(Anim.fade({})))` |
| `<p in:fade|global={{duration: 200}}>` | `Anim.intro(Anim.fade({ duration: 200 }).global())` | the same, wrapped |
| `<div transition:css>` | `Anim.transition(Anim.css({}))` | wrapped |
| `<p in:custom={spin}>` (`spin` from `<script>`) | `Anim.intro(Anim.custom(spin))` | wrapped |
| `<li animate:flip>` (D5 step) | `Anim.animate(Anim.flip({}))` | wrapped |
| `style:color={c}` | `Hole(14, "color", ...)` as today | `{ c: 14, a: "color", ... }` as today |

`boink_static_spec : Attr(s) -> { c : U8, n : U32, a : Str, b : Str, i : U64, j : U64 }` is a generated helper, emitted only when a template uses a `static` directive (as `used_join` does for `boink_join` [source: gen.zig:2276]). It matches `Static(name, value)` and crashes on any other variant.

Why this form:

| Need | How it is met |
|---|---|
| Same ops as L3 | boink calls the same Roc function as the L3 author; it does not know `data-boink-in`. [measured: Probe2.roc, `roc test` passes: a top-level spec list with `boink_static_spec(Kinds.intro(Kinds.global(Kinds.fade({ duration: 200 }))))` gives `{ c: 10, a: "data-boink-in", b: "fade duration=200 delay=0 global" }`] |
| One source of truth | the attribute name and the spec text live only in `Anim.roc`; the schema names the function |
| `roc check` types the value at the `.boink` line (A+) | the value text is copied with a mapped run [source: gen.zig:23-43, 532-534]. [measured: Probe.roc, repo roc: a wrong field type inside a call in a top-level spec list is reported at the value's column, `Probe.roc:14:58`]. The committed golden shows the map for a value inside a generated call: `bind:checked={job.title}` -> error at `Jobs.boink:16:58` [measured: tests/boink/check_map/report.txt] |
| A wrong kind is found at its line | Roc reports `Anim.fdae does not exist` with the span of the whole `Anim.fdae`, which starts on the synthesized `Anim.` [measured: Probe3, section 9]. So D3 adds one map entry that maps the generated `Anim.` + arg to the arg's span (a run copy of `fdae` alone is not enough) |
| Defaults with no value | kind functions take a record with optional fields (`{ duration ?: U64, delay ?: U64, easing ?: Str }`). [measured: Probe.roc, repo roc: `fade({})` and `fade({ duration: 300 })` pass; `fade({ duration: "x" })` fails at the value] |
| Modifiers stay typed | `|global` lowers to `.global()`, an `Anim -> Anim` method that puts `global` last (the rule of compile.zig:114-125). An unknown modifier is a boink error from the entry's list |

Alternative considered: a tag argument (`Anim.intro(x, Global)`, as in the brief). It needs every L3 call to pass `Local`, and two modifiers need a list. The method form keeps `Html.intro(Anim.css)` style calls short. Open question O5.

### 2.4 Static values only (version 1)

The L3 functions give `Static`, so the value must be known when the op list is built. A value that reads a model field, an item, an index or a `{@const}` is a boink error ("DIRECTIVE: `in:fade` takes a constant; it cannot read `todo`"). boink already resolves names against its scope [source: gen.zig:905-915 and `usesName`]. Script names and literals are allowed. A later `hole` variant of the A6 entries can lift this if an app needs it (open question O4).

### 2.5 Errors

| Case | Who reports | Where |
|---|---|---|
| Unknown prefix (`fade:in`) | boink, "UNKNOWN DIRECTIVE", lists the schema's prefixes | the attribute name |
| Pass-through prefixes (`xlink:`, `xml:`, `xmlns:` in SVG) | not an error: the HTML schema lists them as plain | - |
| Unknown modifier (`in:fade|glbal`) | boink, lists the entry's modifiers | the modifier |
| Value reads the model | boink (2.4) | the value |
| `animate:` not on an item root | boink, from `place` | the attribute |
| Unknown kind (`in:fdae`) | `roc check`, mapped by the extra map entry of 2.3 | the arg |
| Wrong value type | `roc check`, mapped | the value [measured, above] |

## 3. Each existing directive (question 2)

| Directive | What it does to the analysis | Class |
|---|---|---|
| `on<ev>={\|e\| stmts}`, `\|shape`, `\|full` | a handler: a parameter (boink 0.15.0, TEMPLATES_DESIGN 4.5), statements, write sets, modes, `Ctx` [source: gen.zig:2192-2195, 905-915] | built-in grammar. Schema data: the event names per element (LSP, and an error on non-HTML targets) |
| `bind:x={p}` | a hole and a handler; `p` is read and written; the payload rule [source: gen.zig:629-640, 905-915, 2197-2210] | built-in grammar. Schema data: the bind table (name, hole kind, event, payload `text` or `flag`). DVUI and macOS use the same events [source: docs/TEMPLATE_TARGETS.md:32] |
| `class:x={c}` | joins with `class` into one hole; reads every condition [source: gen.zig:2271-2320] | built-in grammar, schema switch only (`class_join = true`). Changed by section 16: a `hole` entry with `join` |
| `style:x={e}` | one hole, kind 14 [source: gen.zig:2211-2218] | schema entry, `hole` form. Byte-identical: same hole, same `boink_str` |
| boolean attributes, `value` kind 12 | hole kind and wrapper [source: gen.zig:241-246, 2233] | schema data (attributes table, T5) |
| `<boink:port|every|window|url|media>` | `Sub(kind, arg, On)`; checks on the argument [source: gen.zig:1120-1186] | schema entry: `{ kind, arg, check: any | int | words }`. port, every in core; window, url, media in HTML; `media` words from the schema (now gen.zig:15-21) |
| `<boink:task>` | a task node, `key` under a `Switch`, needs a `Ctx` handler [source: gen.zig:1176-1184] | built-in (core); the schema only lists that the host has tasks |
| `<boink:frame>` (A9) | a sub with labels of the motion field (animation doc 4.7) | core schema entry when A9 lands, no parser change |
| `transition:`, `in:`, `out:` (A6) | none: no read set, no handler (animation doc 4.7) | core schema entries, `static` form |
| `animate:` (A8) | none in boink; FLIP bit in the engine | core schema entry, `static` form, `place = each_item_root` |
| `use:` | not present | not proposed. A Svelte action runs host code on mount; boink has no host code per element |

Rule: a directive is a schema entry when its lowering is "one call or one hole, from the value". It needs a compiler hook when it makes a handler, joins with another attribute, or changes a block (bind, class, on, task). Section 16 replaces this rule: for each directive, the cleaner of the two; `class:` is now a schema entry.

## 4. Format and location (question 3)

Decision (O1): keep decision D5 of docs/TEMPLATE_TARGETS.md section 2 (`.zon`), and extend it. In this section and in section 6, "D5 today" and "D5's reason" name that decision, not step D5 of this plan.

| Choice | One source of truth with Roc | boink reads without Roc | LSP reads it | Verdict |
|---|---|---|---|---|
| `.zon` next to the Roc package (`packages/core/boink.zon`, `packages/html/boink.zon`, later `packages/dvui/boink.zon`) | names the Roc functions; a schema golden that uses every entry and runs `roc check` finds a renamed function | Zig `@import("x.zon")` with a typed result: no reader code [inferred; D1 checks] | the LSP is in the same binary (`boink lsp`) | take |
| Fixed-form Roc module (`packages/html/boink.roc`) | one file with the functions | needs a scanner of a Roc subset that must follow Roc syntax across nightlies | same scanner | no: D5's reason [source: docs/TEMPLATE_TARGETS.md:245] |
| Zig value inside boink (D5 for HTML) | far from `Anim.roc` and `Html.roc` | yes | yes | no: the HTML and core entries then live in zig/boink, against the user's aim |

Changes to D5 (the user decides, O1):

| D5 today | Proposed |
|---|---|
| HTML schema is a Zig value in boink | `packages/html/boink.zon`, like the others |
| no core schema | `packages/core/boink.zon`: A6 entries, `port`, `every`, `task`, later `frame` |
| each schema stands alone | `include = .{ "core" }` in each frontend schema; the include is resolved at build time |
| embedded at build time | the same. Run-time load from the package folder is open (O3) |

Schema type sketch (`zig/boink/src/schema.zig`, new):

```zig
pub const Schema = struct {
    name: []const u8, platforms: []const []const u8, include: []const []const u8 = &.{},
    void_elements: []const []const u8 = &.{}, flag_attrs: []const []const u8 = &.{},
    live_value: []const struct { tag: []const u8, attr: []const u8 } = &.{},
    events: []const []const u8 = &.{}, bind: []const Bind = &.{}, class_join: bool = false,
    pass_prefixes: []const []const u8 = &.{}, directives: []const Directive = &.{},
    subs: []const Sub = &.{},
};
```

## 5. Where `Anim` lives (question 4)

Replaced (E5, E6): the table below is the D3 decision. Today `Anim` is `html.Anim` (`packages/html/Anim.roc`) and its directives are in `packages/html/boink.zon` (19.0, 19.1).

| Part | Place | Why |
|---|---|---|
| `Anim` type, kinds (`css`, then A7 `fade`, `fly`, `slide`, `scale`, `blur`, `custom`), `global` | `packages/core/Anim.roc` (there at D3; since E6 `packages/html/Anim.roc`) | the spec text is host-neutral; the engine part (leave, intro, revive, FLIP) is shared [source: docs/TEMPLATE_TARGETS.md:81] |
| `Anim.transition`, `Anim.intro`, `Anim.outro`, `Anim.animate : Anim -> Attr(s)` | move into `Anim.roc`; `Html.transition` etc. stay as one-line aliases [source: Html.roc:474-483] | the `data-boink-*` names are an engine contract [source: compile.zig:114-125], not HTML; DVUI and macOS need the same calls |
| directive entries `transition`, `in`, `out`, `animate` | `packages/core/boink.zon` | each frontend gets them through `include` |
| a kind a host cannot play (`css` on macOS) | the host plays a default (O6) | a schema kind allow-list is possible, but kinds are Roc functions and A7 should not touch a schema |
| engine bits in `.tree` output | not now: `animBits` runs only in `.html` output [source: compile.zig:1086-1098] | T18 (Core Animation) adds them |

## 6. Step plan (question 6)

| ID | Content | Files | Size [inferred] | Gate | Unblocks | Status |
|---|---|---|---|---|---|---|
| D1 | Parser: the general grammar of 2.1. `Attr` gets `prefix`, `arg`, `mods`; mode checks move to gen with the same messages | `zig/boink/src/parse.zig`, `gen.zig`, `lsp_analyze.zig` (field rename) | parse +40/-25, gen +20 | `zig build boink-test`: every golden byte-identical, the error goldens (`err_quiet`, ...) the same text; a parse unit test for `in:fade|global|x={v}` | D2 | done (2026-11-25, section 10) |
| D2 (= T5) | `schema.zig`; `packages/html/boink.zon` and `packages/core/boink.zon` with today's tables: void, flag attributes, live value, bind table, `class_join`, `style` (hole form), events, subs (task stays built-in), media words, pass prefixes. gen, parse and the LSP read them. Unknown prefix is an error | new `schema.zig`, 2 `.zon`, `build.zig` (2 imports), `parse.zig`, `gen.zig`, `lsp_analyze.zig` | Zig +250 to 400, -150; `.zon` about 120 lines | goldens byte-identical; 78 release wasm byte-identical (as A4's method [source: docs/ANIMATION_DESIGN.md:374]); `boink-lsp-test` unchanged; new `tests/boink/err_directive_unknown` (revert check: it passes as a plain attribute without the change); schema lookup unit tests | D3, T6 | done (2026-11-25, section 11) |
| D3 (= A6) | The `static` form: lowering of 2.3, `boink_static_spec`, the static-value rule, modifiers, `boink explain` line. Core: `Anim.intro/outro/transition`, `Anim.global`, `Anim.css({})`; Html aliases. Core schema entries `transition`, `in`, `out`. LSP completes `prefix:` and the modifiers from the schema, and hovers a directive with its `doc` and Roc function | `gen.zig`, `lsp_analyze.zig`, `packages/core/{Anim.roc,boink.zon}`, `packages/html/Html.roc`, 3 tests that use `Anim.css` | gen +120, lsp +60, Roc +30 | new golden `tests/boink/anim_directives` and an L3 twin: decoded op streams equal (`scripts/boink-ops-diff.mjs`); check-map cases: wrong value and wrong kind at the `.boink` column; `err_directive_reads_model`, `err_directive_mod`; all older goldens and wasm byte-identical; each new test fails with its change reverted | A7, A8 boink part | done (2026-11-25, section 12) |
| D4 (= A7) | Built-in kinds and `Anim.custom` in `Anim.roc`, host work as planned | `packages/core/Anim.roc`, hosts | as A7 | A7's gates, and `git diff --stat zig/boink` empty for the step | A10 | shared part done (2026-11-25, docs/ANIMATION_DESIGN.md 8.5: the five built-ins, `.always()`, web host; `git diff zig/boink` empty); desktop half open; `Anim.custom` in D4b |
| D4b (A7 rest) | The modifier `\|always` (one `mods` entry per anim directive, method `always`); `Anim.custom` (`css(t, u)` sampled 26 times, one percent-encoded `frames=` token) and the kind `custom` in the `anim` arg set; every spec value percent-encoded, so `linear()` easings work; web host | `packages/core/{Anim.roc,boink.zon}`, `runtime.js`, tests | Roc +100, `.zon` +4, `runtime.js` +1 KB | Roc expects (the encoding); new golden `tests/boink/anim_always` (`\|always` in both orders with `\|global`, `in:custom={spin}`); `err_directive_mod/messages.txt` made again (the modifier list); `tests/parity/builtin/` scripts; mutants; `git diff zig/boink` empty | desktop half | done (2026-11-25, docs/ANIMATION_DESIGN.md 8.5.7); the LSP tests that list the modifiers or kinds exactly need an update by their owner (8.5.7.5) |
| D5 (A8 boink part) | `animate` entry with `place = each_item_root` (one generic placement check) | `packages/core/boink.zon`, `gen.zig` +30 | small | `err_animate_place`; ops equal to the L3 form | A8 engine | done (2026-11-25, section 14 and docs/ANIMATION_DESIGN.md 8.6): `animate:flip` and `\|always`, the placement check (error `PLACE`), golden `anim_flip`, completion only on a keyed item root |

Order changes:

| Document | Today | New |
|---|---|---|
| TEMPLATE_TARGETS 5.1 | T5 to T7 wait for the animation boink steps [source: docs/TEMPLATE_TARGETS.md:256] | reversed: T5 (= D1 + D2) comes first, then A6 (= D3) |
| TEMPLATE_TARGETS T3 | probe `.zon` versus Roc module | the format part is closed by D5; D2 records the `@import` result. T3 keeps the A+ hand edit for DVUI and may run any time |
| TEMPLATE_TARGETS T5 | HTML schema as a Zig value | `.zon` files (section 4); gate unchanged |
| TEMPLATE_TARGETS T6 | DVUI schema | after D2; it includes core, so DVUI gets the A6 directives as text (the DVUI host plays none, no `intro` hook [source: docs/ANIMATION_DESIGN.md:385]) |
| TEMPLATE_TARGETS T9 | LSP from schema, after T6 | the HTML part moves into D2 and D3; T9 keeps target selection in the LSP |
| ANIMATION_DESIGN A6 | parser and generator directives | "A6 = D3, after T5 (D1, D2)"; A7 and A8 need no parser change |

## 7. Gates (question 5)

| Gate | Step | How |
|---|---|---|
| All current goldens byte-identical | D1, D2, D3 | `zig build boink-test` (goldens, map files, explain files) |
| Release wasm byte-identical | D2, D3 | the 78-app build of A4 (`-Dboink-release`, `--opt=speed`) |
| Directive ops equal L3 ops | D3, D5 | decoded op streams of a `.boink` app and its L3 twin |
| LSP completion and hover from the schema | D2, D3 | `zig build boink-lsp-test`: new checks for `in:`, `|global` and a hover; a revert of the schema read fails them |
| Unknown directive is a boink error at its position | D2 | `tests/boink/err_directive_unknown` |
| Typed values and wrong kinds at the `.boink` line | D3 | check-map cases, as `tests/boink/check_map`; the wrong-kind case fails without the extra map entry |
| A7 needs no boink change | D4 | empty `git diff --stat zig/boink` |

## 8. Decisions

The user can still change a decision. Each row is "decided (recommended form, 2026-11-25)".

| # | Question | Decision | State |
|---|---|---|---|
| O1 | Change D5: HTML schema as `packages/html/boink.zon` (not a Zig value), plus a core schema that frontends include? | yes: it puts the HTML and animation entries next to their Roc functions, which is the aim of the requirement | decided (recommended form, 2026-11-25) |
| O2 | Kinds as functions of an options record, so `Anim.css` becomes `Anim.css({})` (3 test files and the `Html` expect change; no app uses it [measured: grep])? | yes: one rule for every kind (`in:fade` and `in:fade={{...}}`); the other way needs two names per kind | decided (recommended form, 2026-11-25) |
| O3 | Schemas embedded at build time (D5), or loaded at run time from the package folder, so a third-party frontend needs no boink rebuild? | embedded now (stable goldens, no file search); run-time load later, with the same `Schema` type, if a package outside this repository needs it | decided (recommended form, 2026-11-25) |
| O4 | Directive values that read the model: an error (L3 parity), or a hole with only the side bits (the global bit is lost, compile.zig:114-125)? | an error in version 1 | decided (recommended form, 2026-11-25) |
| O5 | Modifier lowering: method (`.global()`) or tag argument (`Anim.intro(x, Global)`)? | method | decided (recommended form, 2026-11-25) |
| O6 | A kind a host cannot play (`css` on macOS): a schema allow-list error, or a host default (a short fade)? | host default, decided at T18; keeps A7 free of schema edits | decided (recommended form, 2026-11-25) |
| O7 | Keep Svelte's names (`transition:`, `in:`, `out:`, `animate:`) in core for every frontend? | yes (decision 1 of animation doc 8.1); a frontend cannot rename a core prefix | decided (recommended form, 2026-11-25) |

## 9. Probes (design, 2026-11-25)

| File | Command | Result |
|---|---|---|
| `Probe.roc` | `roc check` (tools/roc/roc, capped) | `fade({})` passes; `fade({ duration: "x" })` in a top-level spec list fails at `14:58`, the value [measured] |
| `Probe2.roc` | `roc test` | an `Attr`-like nominal with a free type parameter converts to a spec record in a top-level list; the expect passes [measured] |
| `Probe3.roc` | `roc check` with the roc-syntax MCP compiler (the repo run waited on `.tmp/heavy.lock`, held by another job, and was stopped) | `Kinds.fdae does not exist` at `9:10`: the span starts at `Kinds.`, not at `fdae` [measured, other roc build] |

## 10. D1 result (2026-11-25)

### 10.1 What changed

| File | Change |
|---|---|
| `zig/boink/src/parse.zig:62-83` | `Form` (`plain`, `on`, `directive`); `Attr` has `form`, `prefix`, `arg`, `mods` in place of `kind`, `base`, `mode` |
| `zig/boink/src/parse.zig:307-342` | `splitName`: grammar only. `on` + a lower-case letter (or `on` alone) is the `on` form, else the first `:` makes a directive, else a plain name. `|` starts the modifiers |
| `zig/boink/src/gen.zig:23-73` | `kindOf` (the prefixes `bind`, `class`, `style`; any other prefix is a plain attribute, as before), `modeOf`, `checkMods` (the moved checks, same titles and texts) |
| `zig/boink/src/gen.zig:3556` | `checkMods` runs right after the parse, before the model checks, in source order |
| `zig/boink/src/scope.zig:195, 211` | `gen.kindOf(at)` in place of `at.kind` |
| `zig/boink/src/lsp_analyze.zig` | no change: it reads no attribute kind |

### 10.2 Where the code differs from 2.1

| Point | Design | Code | Why |
|---|---|---|---|
| `form` field | `prefix`, `arg`, `mods` only | also `form` | `onclick` (the built-in form) and `on:click` (a directive with prefix `on`, a plain attribute today) need different meanings, and the prefix text `on` is the same |
| `on` form precedence | `on_attr` takes `on` + an identifier | `on` + any lower-case letter wins over a `:` (`onx:y` is the `on` form with arg `x:y`) | the same result as before D1 |
| Error order | not stated | a file with a modifier error and a later syntax error now reports the syntax error | the parser reads to the end before gen checks the modifiers. No golden has two errors; probe `mod_then_syntax` shows it |

### 10.3 Gate

| Check | Result |
|---|---|
| `boink emit`, `boink explain`, `boink explain --json` and `boink gen` (`.roc`, `.roc.map`) of the 39 templates in `tests/` and `examples/`, `b4ab9e3` against D1 | byte-identical (462 files compared) |
| The same for 24 probe templates (modifier errors in elements, blocks, snippets, components and subscriptions; `on:click`, `xlink:href`, `:odd`, `once:x`, `onfoo:bar`; `bind`, `class`, `style` errors) | byte-identical, except `mod_then_syntax` (10.2) |
| Unit tests | parse: `prefix`, `arg`, `mods` of 8 names; gen: the 4 moved messages, their places, the first in source order, valid modes |
| Mutants of the new fields (5) | all killed by the unit tests |

## 11. D2 result (2026-11-25)

### 11.1 What changed

| File | Change |
|---|---|
| `zig/boink/src/schema.zig` (new) | the `Schema` type, `resolve` (the `include` merge at comptime, with compile errors for duplicates), the lookups, `current` (the HTML schema until T6 adds target selection), unit tests |
| `packages/core/boink.zon` (new) | subscriptions `port`, `every`, `task` |
| `packages/html/boink.zon` (new) | `include = .{"core"}`; void and raw-text elements, hole kinds, flag attributes, live values, events, `bind` table, directives, pass prefixes, subscriptions `window`, `url`, `media` |
| `build.zig` | `addSchemas`: each `.zon` is an anonymous module (`core_boink`, `html_boink`) of boink, its unit tests and the lsp unit tests |
| `zig/boink/src/parse.zig` | `Parser.schema`; the void elements come from it |
| `zig/boink/src/gen.zig` | `Options.schema`; `kindOf` looks up the prefix; `checkMods` also rejects an unknown prefix (`UNKNOWN DIRECTIVE`); `bind:`, `class:`, the `hole` form, the plain attribute holes, raw text and `lowerSub` read the schema. `media_features` and `bool_attrs` are gone |
| `zig/boink/src/lsp_analyze.zig` | `Request.schema`; the `<boink:*>` tags and their attributes, the directives, the events, the media features and the void elements come from it |
| `zig/boink/src/scope.zig` | `gen.kindOf(schemam.current, at)` |
| `scripts/dev-blitz.sh` | the `--mutant` build passes the two schema modules |
| `tests/boink/err_directive_unknown` (new) | `fade:in` is an error at its column; `xmlns:xlink` and `xlink:href` in the same file pass |

### 11.2 Schema format as built

| Field | Type | Meaning |
|---|---|---|
| `name`, `platforms`, `include` | text, text list, text list | `include` names another schema; its lists come first |
| `void_elements`, `raw_text` | text lists | elements without an end tag; elements whose text keeps its white space |
| `holes` | `.{ .attr, .live, .flag }` | hole kinds of a plain attribute with an expression |
| `flag_attrs`, `live_value` | text list; `.{ .tag, .attr }` list | attributes with hole `flag` (`boink_flag`) or `live` |
| `events` | text list | the `on<event>` names: the language server completes them, and an `on<event>` whose event is not in the list is a boink error, on every target (XS1), except a custom element event where `custom_events` is true |
| `custom_events` | bool (default false) | CE1: a lower-case `on<name>` handler whose event is not in `events` compiles when the tag or the name has a hyphen, and the name is lower-case letters, digits and `-` (`<sl-input onsl-change={...}>`, `<div onsl-change={...}>`, `<my-list onpicked={...}>`). The html schema sets it: its runtime listens to any event type. A frontend's own field (docs/TEMPLATES_DESIGN.md 4.5) |
| `custom_elements` | record or null (default null) | CE2: how a tag with a hyphen gets values. `import` is the module of the expressions. `attributes` are the names that are always attributes (`data-*` is each name that starts with `data-`). `text`, `flag`, `number` and `json` are the expressions for a `Str`, a `Bool`, a number and any other type. `read` is a `Try` of the event text for `on<event>\|name`. `bind` has one row for each kind of field type, with `{name}` in `prop` and `event`, and the last row takes any type. A value is the hole `.<name>`. A bind has the event `.<name>` (the runtime sends JSON) or `'<name>` (it sends the text) |
| `bind` | `.{ .name, .hole, .event, .payload = .text or .flag, .doc }` list | the `bind:` table |
| `directives` | `.{ .prefix, .form = .hole or .bind or .class_join, .hole, .wrap, .attr, .doc }` list | each prefix the schema knows |
| `pass_prefixes` | text list | prefixes that stay plain attributes |
| `subs` | `.{ .kind, .order, .arg, .check = .any or .int or .words, .unit, .words, .event = .kind or .arg, .task, .doc }` list | the `<boink:kind>` elements |

`packages/core/boink.zon` (part):

```zig
.subs = .{
    .{ .kind = "port", .order = 1, .arg = "name", .event = .arg, .doc = "a port subscription: name, on" },
    .{ .kind = "every", .order = 2, .arg = "ms", .check = .int, .unit = "milliseconds", .doc = "a timer: ms, on" },
    .{ .kind = "task", .order = 5, .arg = "name", .task = true, .doc = "a task node: name or key, on" },
},
```

`packages/html/boink.zon` (part):

```zig
.include = .{"core"},
.holes = .{ .attr = 11, .live = 12, .flag = 13 },
.bind = .{
    .{ .name = "value", .hole = 12, .event = "input", .payload = .text, .doc = "two-way: the value and an input handler" },
    .{ .name = "checked", .hole = 13, .event = "change", .payload = .flag, .doc = "two-way: checked and a change handler" },
},
.directives = .{
    .{ .prefix = "bind", .form = .bind },
    .{ .prefix = "class", .form = .class_join, .attr = "class", .doc = "class:name={cond}" },
    .{ .prefix = "style", .form = .hole, .hole = 14, .wrap = "boink_str", .doc = "style:property={expr}" },
},
.pass_prefixes = .{ "xlink", "xml", "xmlns" },
```

### 11.3 Where the code differs from the design

| Point | Design (section 4) | Code | Why |
|---|---|---|---|
| `bind:` and `class:` prefixes | built-in names; `class_join: bool` | directive entries with `form = .bind` and `form = .class_join` (with `attr = "class"`) | no prefix name is in gen; the hook is fixed, its name is schema data |
| hole kinds | not listed | `holes` record and `hole` fields | the kinds 11 to 14 were numbers in gen |
| `raw_text` | not listed | `pre`, `textarea` | a fixed HTML list in gen |
| subscription order | not stated | `order` field; `resolve` sorts by it | core and HTML entries interleave (`task` between `url` and `media`), and the messages and completion keep the old order |
| `task` | built-in, schema says the host has tasks | a core entry with `task = true` | the same, as one flag |
| `.zon` load | `@import` | `@import` of a named module; zig cannot import a file outside the module's directory | build.zig names the modules; `scripts/dev-blitz.sh --mutant` too |
| Messages of `bind:`, `class:`, `style:`, `<boink:*>` | not stated | built from the schema (prefix, names); the same text for the HTML schema | no message names a fixed prefix |
| `on:click`, `:odd` | pass as plain (D1) | `UNKNOWN DIRECTIVE` | the strict rule; no template in the tree uses them |

### 11.4 Gates

| Check | Result |
|---|---|
| emit, explain, explain --json, gen `.roc` and `.roc.map` of the templates in `tests/` and `examples/`, `d6a2de5` against D2 (`.tmp/d2/snap.sh`) | byte-identical; only the new golden `err_directive_unknown` differs (an error now) |
| 43 probe templates (the 23 of D1 and 20 new: subscriptions, holes, bind, class, task, media errors) | byte-identical, except the 7 with an unknown prefix (`on:click`, `:odd`, `fade:in`, `in:fade`, on a component), which are `UNKNOWN DIRECTIVE` now |
| `boink lsp`: completion and hover at 6,814 points of the 40 templates | 13,625 of 13,628 answers byte-identical; the 3 others are hovers in the new error golden |
| Release wasm of 78 apps (`-Dboink-release`, worktrees at `d6a2de5` with and without D2, A5's `apps.sh`) | 78 of 78 byte-identical |
| Suites | `zig build boink-test`, `boink-lsp-test`, `test`, `e2e-templates`: pass |

### 11.5 Mutants

Each mutant ran the boink and lsp unit tests (time limit 500 s each).

| Mutant | Killed by |
|---|---|
| html: `br` not void | schema: lookups |
| html: `style` hole 14 to 15 | schema: lookups |
| html: `bind:checked` payload `flag` to `text` | schema: lookups |
| html: `xlink` not a pass prefix | gen: D1 checks, D2 unknown prefix; schema: lookups |
| core: no `every` entry | schema: subscriptions |
| core: `task` order 5 to 7 | schema: subscriptions (the order) |
| gen: `kindOf` reads the HTML schema, not `Options.schema` | gen: another schema |
| parse: void elements from the HTML schema, not `Parser.schema` | gen: another schema |
| lsp: events from the HTML schema, not `Request.schema` | lsp: lists from the schema |
| gen: hole kind of the `hole` form fixed at 14 | gen: another schema |


## 12. D3 result (2026-11-25)

### 12.1 What changed

| File | Change |
|---|---|
| `zig/boink/src/schema.zig` | form `static`; `Mod`, `Arg`, `ArgSet`, `Place` (`any`); `Directive` fields `call`, `arg`, `module`, `arg_set`, `mods`, `place`; `Schema.arg_sets`; `splitArg`, `argsOf`, `Directive.mod`; compile errors for a static entry without `call` or `{arg}`, an unknown arg set, two modifiers with one name. A frontend's own directives come before the included ones |
| `packages/core/boink.zon` | entries `transition`, `in`, `out` (`static`), each with `|local` and `|global`; arg set `anim` with `css` |
| `zig/boink/src/gen.zig` | `AttrKind.static`; `checkMod` checks the entry's modifiers; `checkStatic` (the value rule, O4); `staticCall` (the call, with one map entry at the arg); `AttrIR.call`; the op `boink_static_spec(...)` with its runs (`spec_bufs`); helper `boink_static_spec`; the import of the entry's `module`; explain rows `static`. Also: `state=x` without braces on a component is an error, not a panic (found by the lsp cut-out sweep on the new golden; the panic is in `eb61650` too) |
| `zig/boink/src/lsp_analyze.zig` | completion of the static prefixes, of the args after `in:`, of the modifiers after `in:css|`; hover of a directive name (`directiveHover`); explain rows `static` are not shown as parts |
| `zig/boink/build.zig` | the two schema modules, so `cd zig/boink && zig build` works (broken since D2) |
| `packages/core/Anim.roc` | `css : {} -> Anim` (O2), `global : Anim -> Anim` (idempotent), `transition`, `intro`, `outro : Anim -> Attr(s)`; 3 expects |
| `packages/html/Html.roc` | `transition`, `intro`, `outro` are aliases of the `Anim` calls; the expect uses `Anim.css({})` and `.global()` |
| `tests/boink/` | new: `anim_directives` (golden, explain, `roc test` against an L3 twin), `check_map_anim`, `err_directive_reads_model`, `err_directive_mod`, `err_directive_component`. Changed: `err_directive_unknown/messages.txt` (the list of directives) |

### 12.2 The static entry

```zig
.{
    .prefix = "in",
    .form = .static,
    .call = "Anim.intro",       // T -> Attr(s); it must give Static
    .arg = "Anim.{arg}",        // the expression of T; {arg} is the attribute's arg
    .module = "core.Anim",      // gen adds `import core.Anim`
    .arg_set = "anim",          // the args the language server completes
    .mods = .{
        .{ .name = "local", .doc = "..." },                     // no method
        .{ .name = "global", .method = "global", .doc = "..." }, // `.global()`
    },
    // .place = .any (the default): any element, not a component or `<boink:*>`
    .doc = "the intro of the element: in:kind|global={options}",
},
.arg_sets = .{ .{ .name = "anim", .args = .{ .{ .name = "css", .doc = "..." } } } },
```

| `.boink` | View | Op list |
|---|---|---|
| `<div transition:css>` | `Anim.transition(Anim.css({}))` | `boink_static_spec(Anim.transition(Anim.css({})))` |
| `<p in:css|global>` | `Anim.intro(Anim.css({}).global())` | the same, wrapped |
| `<p out:css|local={quiet}>` (`quiet` from `<script>`) | `Anim.outro(Anim.css(quiet))` | the same, wrapped |

Lowering rule: `call(` + `arg` with the arg + `(` value or `{}` + `)` + one `.method()` per modifier that has one, in source order + `)`.

### 12.3 Where the code differs from the design

| Point | Design | Code | Why |
|---|---|---|---|
| Fields | `arg`, `value`, `mods`, `reads`, `place`, `doc` | no `value` and `reads` fields; added `module` and `arg_set` | the value is always optional and must not read the model (O4) in version 1; the generated module needs the import; kinds are Roc functions, so the server gets its completion list from the schema |
| `place` | `any` or `each_item_root` | `any` only (D5 adds `each_item_root`, section 14) | `each_item_root` is D5. A directive on a component is already an error (`COMPONENT`, `err_directive_component`) |
| Directive order | included lists first | a frontend's own directives first, then core's | messages and completion keep `bind:`, `class:`, `style:` first |
| Errors | `roc check` reports a wrong kind or value once | two times, at the same `.boink` place | the call is in the view and in the op list; both copies are mapped (`check_map_anim/report.txt`) |
| Callers of `Anim.css` (O2) | 3 test files change | not changed by D3 | the five callers (`tests/blitz/queue/{leave,guard,revive}.roc`, `tests/parity/dialog/dialog_{web,desktop}.roc`) are owned by another session; each needs `Anim.css` to become `Anim.css({})`. Until then they do not compile |
| Release wasm | all 78 byte-identical | 77 of 78; `parts` has the same size (136,324 B) and 8 bytes in a different order | the Roc compiler orders two index pairs differently when `Anim.roc` imports `Attr` (a build of `Anim.roc` without the import and the three calls is byte-identical). `parts` does not use `Anim` |
| Language server | completion of `prefix:` and modifiers | also the args (`in:css`) and a hover of the directive name | from `arg_sets`; the explain row of a directive has no part to show |

### 12.4 Gates

| Check | Result |
|---|---|
| emit, explain, explain --json, gen of the 40 templates in `tests/` and `examples/` and 43 probes, `eb61650` against D3 (`.tmp/sd3/snap.sh`) | byte-identical, except the `UNKNOWN DIRECTIVE` text (it lists `transition:`, `in:`, `out:`) in `err_directive_unknown` and 6 probes, and the probe `in:fade`, which compiles now |
| Op identity: `tests/boink/anim_directives/Dialog.boink` and its L3 twin, decoded op streams over 3 toggles (check host, the A5 `ops-log.mjs` method) | 15 lines, byte-identical (`TEMPLATE` with the `data-boink-*` attributes, `INTRO`, `LEAVE`, `REMOVE`) |
| `roc test` of `tests/boink/anim_directives/app.roc` | the static ops equal the L3 twin's; `Dialog.ops` has the codes and names of `Template.lower` of the twin |
| Boink twin of the dialog parity app (`.tmp/sd3/dialogb/`), `tests/e2e/parity.mjs` with `dialog_motion`, `dialog_open`, `dialog_revive` | all pass; without `transition:css`, 24 checks fail |
| Release wasm of 78 apps (worktrees at `eb61650` with and without D3) | 77 byte-identical; `parts` see 12.3 |
| Suites | `zig build test`, `boink-test`, `e2e-templates`, `e2e-web-1`, `e2e-web-2`, `l3-sets`: pass. `parity-web`: pass with `PARITY_DIALOG_DIR` at a copy of `tests/parity/dialog` with `Anim.css({})`. `boink-lsp-test`: one check fails, the exact list of `tests/lsp/client.py` (it now has `transition:`, `in:`, `out:` after `style:`) |

### 12.5 Mutants

Each mutant ran the boink and lsp unit tests (time limit 500 s each).

| Mutant | Killed by |
|---|---|
| core: no `in` entry | gen: D2 unknown prefix, D3 lowering; schema: static directives |
| core: `Anim.intro` to `Anim.intra` | gen: D3 lowering; schema: static directives |
| core: `|global` without its method | gen: D3 lowering; schema: static directives |
| gen: the value rule off | gen: D3 errors |
| gen: no map entry at the arg | gen: D3 lowering (the map) |
| gen: the op not wrapped in `boink_static_spec` | gen: D3 lowering |
| lsp: args from the HTML schema, not the request's | lsp: D3 |
| lsp: hover from the HTML schema, not the request's | lsp: D3 |

## 13. Fixes after D3 (2026-11-25)

### 13.1 Raw content: `<style>` and `<script>`

Before this fix, boink read `{ }` in a `<style>` as holes, and the Roc compiler then stopped with a segfault (in `boxy_lowering`).

| Point | Rule |
|---|---|
| Schema field | `raw_content` in `packages/html/boink.zon`: `style`, `script`. Lookup `Schema.isRawContent` (`zig/boink/src/schema.zig`). `include` merges it as `raw_text` |
| `raw_text` (not changed) | `pre`, `textarea`: the text keeps its white space; holes and markup are permitted |
| Parser (`parse.zig` `rawContent`) | after the start tag, the contents up to `</tag>` (followed by `>` or white space) are one text node. A `{`, `<` or `</styles>` inside is text. No end tag: `UNCLOSED TAG` |
| `<script>` | in an element, with no `lang="roc"`: a raw-content element (`parse.zig` `rawScript`). At the top level: always the Roc script, as before |
| gen (`gen.zig` `rawKids`) | the text is static and verbatim: no entity decode, no white-space collapse. `$`, `"` and `\` are escaped in the Roc string as for all text |
| Language server (`lsp_analyze.zig` `scanTag`) | no completion inside a raw-content element (context `none`) |
| Render | `View.render` and `TestHost` already write `style` and `script` text without escapes (`View.is_raw_text`) |

### 13.2 Duplicate check errors

| Point | Result |
|---|---|
| Cause | a static directive call is in the view and in the op list; both copies have a map entry, so `boink check` shows each `roc check` error two times at one `.boink` place (12.3) |
| Map one copy only (gen) | not usable: `translate` (`main.zig`) shows an unmapped error as code that boink wrote, or as a boink bug. It is a second report, not one report |
| Dedupe in the check output | done. `translate` (`zig/boink/src/main.zig`) gives its text to `dedupe`: the text is cut into blocks at each `── ` line; a block equal to an earlier block (the same header, so the same `.boink` place, and the same text) is dropped. Two errors with different text at one place stay (`check_map`). `recount` writes the summary line again with the dropped count less, at the same width. Unit test `dedupe: equal reports once, the summary recounted at its width` |
| `check_map_anim/report.txt` | 2 blocks (`does not exist` at `Sheet.boink:14:9`, `type mismatch` at `Sheet.boink:15:15`) and `2 errors and 0 warnings`; was 4 blocks and `4 errors`. `check_map/report.txt`: byte-identical |
| `check_map_builtin/report.txt` (D4) | made again: 1 block (`type mismatch` at `Sheet.boink:15:19`) and `1 error and 0 warnings`; was 2 blocks and `2 errors` |
| Mutants | `dedupe` not called in `translate`: `check_map_anim` fails. `recount` off: the `dedupe` unit test fails. LSP completion with the arg-set lookup bypassed: the "static directives (D3)" unit test fails |

### 13.3 Gates

| Check | Result |
|---|---|
| emit, explain, explain --json, gen of all templates in `tests/` and `examples/` and the 43 probes of `.tmp/sd3/probes`, boink of `c03351d` against the fix (`.tmp/bfix/snap.sh`) | byte-identical, except the new golden `raw_content` (`c03351d` gives `SCRIPT` for its `<script>` in an element) |
| Golden `tests/boink/raw_content` | `<style>` with CSS braces, `>`, `{name}`, `&amp;`, `$`, `<b>`; `<script type="module">` with `{ }`, `<` and `${a}`; an empty `<style>`. All static (`View.text`, op code 2); `roc check` and `roc test` (the HTML of `TestHost`, the op list equals `Template.lower`) |

### 13.4 Mutants

| Mutant | Killed by |
|---|---|
| `packages/html/boink.zon`: no `style` in `raw_content` | unit: schema lookups, parse raw content; golden `raw_content/Raw.roc` |
| gen: raw content lowered as plain text (decode, collapse) | golden `raw_content/Raw.roc` |
| parse: no raw content | unit: parse raw content |
| lsp: no raw-content skip | unit: lsp context of a point |

### 13.5 Suites

| Suite | Result |
|---|---|
| `zig build test` | pass |
| `zig build boink-test` | pass (80 PASS lines, with `raw_content`) |
| `zig build e2e-templates` | pass |
| `zig build boink-lsp-test` | pass (after the dedupe fix, 13.2): all unit tests, also "static directives (D3)", which now checks the kinds after `out:` by label (`out:css` is in the list, `out:nope` is not), not by an exact count; `tests/lsp/run.sh`: 0 failed in both server modes |

## 14. D5 result (2026-11-25)

`animate:` and the placement rule. The engine, web host and Roc parts are step A8 (docs/ANIMATION_DESIGN.md 8.6).

| File | Change |
|---|---|
| `packages/core/boink.zon` | entry `animate` (`static`, `call = "Anim.animate"`, `arg = "Anim.{arg}"`, arg set `animate` with `flip`, modifier `\|always`, `place = .each_item_root`) |
| `zig/boink/src/schema.zig` | `Place` is `any` or `each_item_root` |
| `zig/boink/src/gen.zig` | `checkMods` knows whether its nodes are the body of a keyed each; `itemRoot` gives the one element of such a body (white space text and `{@const}` lines next to it are allowed). A `static` directive whose entry has `place = each_item_root` on any other element is the error `PLACE` at the attribute. No animation name in gen |
| `zig/boink/src/lsp_analyze.zig` | completion offers a directive with `place = each_item_root` only in the start tag of a keyed each item's root (`itemRootAt`: the last element that opens before the point, with `gen.itemRoot`) |

`place` in one line: the schema says where a `static` directive may stand; `any` is every element, `each_item_root` is the root element of a keyed `{#each}` item, which is what FLIP needs (the engine marks the item template, and the host measures the item roots, which are the siblings before the each's anchor).

| Gate | Result |
|---|---|
| Lowering | `<li animate:flip={{ duration: 200, easing: "linear" }} out:fade>` is `Anim.animate(Anim.flip({ duration: 200, easing: "linear" }))` and `Anim.outro(Anim.fade({}))`; `animate:flip\|always` is `Anim.animate(Anim.flip({}).always())` (golden `tests/boink/anim_flip`, its `roc test`: the static ops equal the L3 twin's) |
| Errors | golden `tests/boink/err_animate_place`; gen unit cases: no each, an each without a key, inside the item root, a second element, in an `{#if}` of the item, in `{:else}`; `\|global` is an unknown modifier of `animate:` |
| Ops of a `.boink` app and its L3 twin | decoded op streams over 6 clicks (reverse, drop, back, reverse, reset, reverse) on the check host: 73 lines each, byte-identical, 12 `FLIP` ops (`.tmp/d5/twin.sh`) |
| Exact lists | `err_directive_unknown/messages.txt` now lists `animate:`; the gen unit test of that message checks every directive by name |

## 15. A9: `<boink:frame>` (2026-11-25)

The frame clock of step A9 (docs/ANIMATION_DESIGN.md 8.7) is one more `subs` entry of `packages/html/boink.zon`. Its `event` is a number, so the `Sub` entry has two new fields. gen and the language server read them; no kind name is in their code.

| Field | Default | Meaning |
|---|---|---|
| `value` | `""` (the text) | a Roc expression of the event text `{ev}` that the handler's parameter is: `frame` has `F64.from_str({ev}) ?? 0` |
| `value_type` | `"Str"` | the type of the handler's parameter, for completion and hover |

```zig
.{ .kind = "frame", .order = 7, .value = "F64.from_str({ev}) ?? 0", .value_type = "F64", .doc = "each frame while mounted: on (event: the time in ms, F64)" },
```

| Gate | Result |
|---|---|
| Golden | `tests/boink/frame`: `Frame.boink`, its `Frame.roc` (`e = F64.from_str(ev) ?? 0`; `event = ...` before boink 0.15.0), and `app.roc` with the L3 twin: the same HTML after the same events, the same `Sub` ops (`(8, 0, "frame", "")` twice), `Frame.ops` equal to `Template.lower` |
| Unit | gen: the `value` of the schema gives `event`, another schema gives another value, an unknown kind is `SUBSCRIPTION`; schema: the subscriptions by label, the `frame` entry; lsp: the tag, its attributes, `event : F64` |
| Exact lists | the Zig unit tests check the `boink:*` list by label; `tests/lsp/client.py` still checks the six of before (8.7.4 of the animation design) |


## 16. bind and class as schema entries (2026-11-25)

User requirement: "Make bind: and class: schema entries too. [...] noone cares about byte-identical from change to change, just keep the overall cleaner solution." Then: "If it's convenient or clean to use schema for that - then use it; my concern was simply not having to use a data-driven (schema) approach for a directive when it may be better implemented without one."

Rule (replaces the rule of section 3): for each directive, take the cleaner implementation. A schema entry when the lowering is data (a hole or a call). Built-in code when a data form would be forced, and keep its per-frontend names and values as schema data.

### 16.1 The choice for each directive

| Directive | Choice | Reason |
|---|---|---|
| `class:x={c}` | schema entry, `hole` form with `join` | Its lowering is one Roc expression per part (`if (c) "x" else ""`) in the hole of one attribute. Only "parts of one attribute name are one hole" is code, and that rule names no directive. Not engine reactivity: the engine sees one `Hole(11, "class", ...)`, as before |
| `style:x={e}` | schema entry, `hole` form | one hole from the value (as since D2); now with the same `name` and `value` fields as `class:` |
| `transition:`, `in:`, `out:`, `animate:` | schema entries, `static` form | a Roc call that gives a `Static` (sections 12, 14) |
| `bind:x={p}` | built-in form `bind`, its table is schema data | It is a hole and a handler, and the path is read and written: the read set, the write set, the labels and the mode inference must see it. A data form for "a handler with a write" would be a second handler grammar. Every planned frontend (HTML, DVUI, macOS) has it. The table gives what differs per frontend (16.3) |
| `on<event>` | built in (not a directive) | the handler grammar: statements, write sets, modes, `Ctx`. The schema gives the event names (completion and the UNKNOWN EVENT check). A name that is `on` and a letter in another case (`onClick`, `onkeyDown`) is the error EVENT CASE (XS1, CE1). With `custom_events`, a custom element event passes (`onsl-change`). A text value or no value on such a name that is not in `events` is the error ON ATTRIBUTE (CE1) |
| `<boink:effect>` (before step X2: `<boink:task>`) | built in (`task = true` on a `subs` entry; `tag = "effect"`, the op kind stays `task`) | a task node under a `Switch` with a `Ctx` handler (section 11.3); its `ctx.at` writers lead its argument (docs/TEMPLATES_DESIGN.md 4.8) |

### 16.2 What gen still knows

| Item | Before (D2) | After |
|---|---|---|
| Directive forms | `hole`, `bind`, `class_join`, `static` | `hole`, `bind`, `static` |
| Directive names in gen | none (the forms are switched by the schema) | none |
| `class_join` code | `classHole`: the prefix's plain attribute `attr`, the part `if (c) "x" else ""` written in Zig | `joinHole`: any `hole` entry with `join`; the part is the entry's `value` |
| hole form value | `wrap(e)`, `wrap` only `boink_str` or `boink_flag` | the entry's `value`, a Roc expression with `{value}` (the attribute's expression, mapped) and `{arg}` |
| hole form attribute name | the arg | the entry's `name`, default `{arg}` (`class:` has `class`) |
| `bind:` hole value | `boink_str` or `boink_flag` from `payload` | the entry's `value` (default `boink_str({value})`) |
| `bind:` write | `p = event` or `p = event == "true"` from `payload` | `p = ` the entry's `decode` with `{ev}` = the event data (empty: the data; boink 0.15.0 binds it to the internal name `boink_bound`), as `Sub.value` (section 15) |
| `bind:` lookup | by name | by tag and name: an entry with a `tag` wins over the entry without one |
| Generated helpers | `boink_str`, `boink_flag` marked by the wrap name | marked when a schema pattern names them (`boink_str(`, `boink_flag(`) |

### 16.3 The schema entries, before and after

```zig
// before (packages/html/boink.zon, D2)
.bind = .{
    .{ .name = "value", .hole = 12, .event = "input", .payload = .text, .doc = "..." },
    .{ .name = "checked", .hole = 13, .event = "change", .payload = .flag, .doc = "..." },
},
.directives = .{
    .{ .prefix = "bind", .form = .bind },
    .{ .prefix = "class", .form = .class_join, .attr = "class", .doc = "class:name={cond}" },
    .{ .prefix = "style", .form = .hole, .hole = 14, .wrap = "boink_str", .doc = "style:property={expr}" },
},
// after
.bind = .{
    .{ .name = "value", .hole = 12, .event = "input", .doc = "..." },
    .{ .name = "checked", .hole = 13, .value = "boink_flag({value})", .event = "change", .decode = "{ev} == \"true\"", .doc = "..." },
},
.directives = .{
    .{ .prefix = "bind", .form = .bind },
    .{ .prefix = "class", .form = .hole, .hole = 11, .name = "class", .value = "if ({value}) \"{arg}\" else \"\"", .join = true, .doc = "class:name={cond}" },
    .{ .prefix = "style", .form = .hole, .hole = 14, .doc = "style:property={expr}" },
},
```

| Field | Form | Default | Meaning |
|---|---|---|---|
| `hole` | `hole` | 0 | the hole kind |
| `name` | `hole` | `{arg}` | the attribute name of the hole |
| `value` | `hole` | `boink_str({value})` | the Roc expression of the hole (one `{value}`; checked at comptime) |
| `join` | `hole` | false | the parts of this attribute name on one element, with the plain attribute of that name, are one hole: `boink_join([...])` (spaces, empty parts dropped) |
| `names` | `hole` | `.any` | the rule of the arg (XS1): `.css_property` takes one CSS property name (`color`, `-webkit-mask`, `--gap`), else the error STYLE |
| `known` | `hole` | `.{}` | names that the arg is compared with: a name of 4 letters or more that is one typo (one letter, or two exchanged) from one of them, and is none of them, is the warning STYLE. html `style:` has the common CSS properties; custom properties and vendor prefixes are not compared |
| `closed` | `static` | false | the kinds of `arg_set` are all the built-in ones (`animate:flip`): another built-in is the error DIRECTIVE; a function of the app is taken |
| `Bind.tag` | `bind` | `""` (any element) | the element of the entry |
| `Bind.tags` | `bind` | `.{}` (any element) | the elements of an entry without `tag`, and custom elements: in the html target `value` is for `<input>`, `<textarea>` and `<select>`, `checked` for `<input>` |
| `Bind.value` | `bind` | `boink_str({value})` | the hole's Roc expression of the bound path |
| `Bind.decode` | `bind` | `""` (the event text) | the written value, a Roc expression of the event text `{ev}` |

Removed: `Payload`, `Directive.wrap`, `Directive.attr`, `Form.class_join`, `Schema.classJoin`.

### 16.4 DVUI (findings of the T1 and T2 probe, `experiments/boink-targets/dvui-counter/RESULTS.md` 4)

| Need | Data in a DVUI schema |
|---|---|
| `bind:selected` (kind 12, `change`, `boink_str`) | `.{ .name = "selected", .hole = 12, .event = "change" }` |
| `bind:checked`, `bind:value` as in HTML | the two HTML entries |
| `bind:value` on `slider`: `change`, an F64 | `.{ .name = "value", .tag = "slider", .hole = 12, .event = "change", .decode = "F64.from_str({ev}) ?? 0" }`; `boink_str` gives the text of an F64 (`to_str`) |

The gen unit test "bind and hole entries (16)" compiles a template with these three entries: `{ ..m, f: F64.from_str(boink_bound) ?? 0 }`, `Hole(12, "selected", boink_str(s))`, and the message for a name the tag does not have lists only that tag's names.

### 16.5 Output

| Check | Result |
|---|---|
| emit, explain, explain --json and gen (`.roc`, `.roc.map`) of every `.boink` in `tests/` and `examples/` and the 43 probes of `.tmp/sd3/probes`, `7bd2e80` against the change (682 files, `.tmp/bc/snap.sh`) | byte-identical for `tests/` and `examples/`: the HTML entries give the same Roc text as the old Zig code. 5 probes differ, in one message each (16.6) |
| Goldens (`tests/boink/`) | no change |
| Release wasm of the 78 apps (`-Dboink-release`), against `7bd2e80` | 78 of 78 byte-identical |
| Hole calls (`l3-sets`, the allocation limits of `blitz-test`) | no change: the same generated code |

### 16.6 Messages that changed

| Probe | Before | After |
|---|---|---|
| `<p class:on>` | `` `class:on` needs a condition: `class:on={c}`. `` | `` `class:on` needs an expression in braces: `class:name={cond}`. `` |
| `<p class:b="x">` | `` `class:b` takes an expression in braces. `` | `` `class:b` needs an expression in braces: `class:name={cond}`. `` |
| `<p style:color>`, `<p style:color="red">` | `` `style:color` needs an expression: `style:color={e}`. `` | `` `style:color` needs an expression in braces: `style:property={expr}`. `` |
| `<p class="a {note}" class:b={c}>` | ``Use `class="a b"` with `class:x={c}` directives, not holes in the class text.`` | ``Use `class="a b"` with the directives that join with it, not holes in the class text.`` |

The hint comes from the entry's `doc`, so a frontend gives its own.

### 16.7 Gates

| Gate | Result |
|---|---|
| `zig build boink-test` | pass (90 PASS lines; unit tests with the new "bind and hole entries (16)" and "schema: bind entries by tag") |
| `zig build boink-lsp-test` | pass (`tests/lsp/run.sh`: 0 failed; the exact lists of `tests/lsp/client.py` do not change) |
| `scripts/ci.sh --only test,e2e-web-1,e2e-web-2,l3-sets,parity-web,blitz-test-1,blitz-test-2` | all pass (`blitz-test-1` builds the desktop host; run then as the one step `blitz-test`, split in CI1) |
| `zig build e2e-templates` (roc shim of `ci.sh`) | 19 passed, 0 failed |
| `scripts/roc-test.sh` of `packages/html/main.roc` | pass |

### 16.8 Mutants

Each ran `zig build boink-test` (the last one `boink-lsp-test`) in a 16 GB scope with a 600 s limit.

| Mutant | Killed by |
|---|---|
| html: `bind:checked` without `decode` | schema: lookups |
| html: `class:` without `join` | gen: bind and hole entries (16) |
| schema: `bindOf` does not prefer the tag's entry | gen: bind and hole entries (16) |
| gen: the bind's `decode` not used | gen: bind and hole entries (16) |
| gen: `joinHole` without the plain attribute | gen: bind and hole entries (16) |
| gen: a pattern does not mark `boink_flag` as used | golden `check_map` (the report differs) |
| lsp: no one-item-per-name rule for `bind:` | lsp: the lists come from the schema (D2) |

### 16.9 General fields of a bind row

A row of the `bind` table can have a condition on the element, write another attribute, read an attribute of the element, or refuse a name. These fields are general: gen has no bind name and no code for one bind. `bind:group` is an example of them.

| Field | Default | Meaning | Comptime check |
|---|---|---|---|
| `Bind.when` | `.{}` (no condition) | `.{ .attr = "type", .text = "radio" }`: the element must have the static attribute `attr` with the decoded text `text`; with no `text`, the attribute with any text (`multiple`, section 28) | `text` needs `attr` |
| `Bind.prop` | `""` (the `name`) | the attribute that the hole writes | with a `tag` in a closed schema, `prop` (or `name`) is an attribute of the tag |
| `Bind.attr` | `""` | the attribute of the element that `value` and `decode` read as `{attr}` | `{attr}` in `value` or `decode` needs `attr` |
| `Bind.refuse` | `""` | not a binding: the error text (title `BIND`) for this name on this element | a refuse row has no `hole`, `value`, `event`, `decode`, `attr` or `prop` |
| `Bind.hole`, `Bind.event` | `0`, `""` | as before; the defaults make a refuse row short | a row that does not refuse has both |
| `Bind.decode` | `""` (the event text) | also takes `{value}`, the path (the handler reads its old value), and `{attr}` | none new |

`{attr}` is one of these:

| `attr` on the element | `{attr}` | Error (title `BIND`, at the `bind:` name) |
|---|---|---|
| static text, `value="s"` | the decoded text as a Roc `Str` literal; `value=""` is the empty `Str` | none |
| one hole, `value={e}` | the expression `e` | none |
| missing, or no text (`value`) | | ``bind:group` needs `value` on this `<input type="radio">`: static text (`value="s"`) or one hole (`value={x}`).`` |
| text with holes, `value="a {x}"` | | ``bind:group`: `value` is static text or one hole, not text with holes.`` |

Static text stays a static attribute of the element. A hole that a row reads is not a DOM attribute: boink does not write it to the element. The names in `e` are checked in the scope of the element, so `value={ctx}` is the same error as `<p title={ctx}>`. Item names, props and constants mean the same in the hole and in the handler.

The lookup has the element's static attributes. The order:

| Rank | Row |
|---|---|
| 1 | a row for the tag with a `when` that matches |
| 2 | a row for the tag |
| 3 | a row for any element with a `when` that matches |
| 4 | the row for any element |

A refuse row takes part in the lookup. Two rows with the same `name`, `tag` and `when` are a comptime error.

The source map. The hole and the handler splice the pattern: each `{value}` and `{attr}` piece is copied with its place in the `.boink` file, and the handler's reads of template names in a piece map to that place too. So `roc check` reports a type error in `e`, in the static text or in the path at the `.boink` column, in the hole and in the handler (golden `check_map`: a `List(U64)` path with `value="rice"`).

The HTML rows of `bind:group`:

```zig
.{ .name = "group", .tag = "input", .when = .{ .attr = "type", .text = "radio" }, .hole = 13, .prop = "checked", .attr = "value",
   .value = "boink_flag({value} == {attr})", .event = "change", .decode = "{attr}" },
.{ .name = "group", .tag = "input", .when = .{ .attr = "type", .text = "checkbox" }, .hole = 13, .prop = "checked", .attr = "value",
   .value = "boink_flag({value}.contains({attr}))", .event = "change",
   .decode = "{value}.drop_if(|boink_x| boink_x == {attr}).concat(if {ev} == \"true\" [{attr}] else [])" },
.{ .name = "value", .tag = "input", .when = .{ .attr = "type", .text = "radio" }, .refuse = "..." },
.{ .name = "checked", .tag = "input", .when = .{ .attr = "type", .text = "radio" }, .refuse = "..." },
```

| Source | Hole (kind 13, `checked`) | Handler (`change`, pure) |
|---|---|---|
| `<input type="radio" value="s" bind:group={size} />` | `boink_flag(size == "s")` | `size = "s"`. The decode does not read the event text: a radio sends `change` only when it becomes checked |
| `<input type="radio" value={Size.M} bind:group={shape} />` | `boink_flag(shape == Size.M)` | `shape = Size.M` |
| `<input type="checkbox" value="rice" bind:group={fillings} />` | `boink_flag(fillings.contains("rice"))` | `fillings = fillings.drop_if(\|boink_x\| boink_x == "rice").concat(if boink_bound == "true" ["rice"] else [])` |
| `<input type="checkbox" value={t.id} bind:group={picked} />` in `{#each toppings as t (t.id)}` | `boink_flag(picked.contains(t.id))` | the same form with `t.id`; the handler reads the item as any item handler does |
| `bind:group={o.extras}`, `o` an item | `boink_flag(o.extras.contains("salt"))` | an item update, as for `bind:checked` |

The model types: a radio group binds a path of any type with `is_eq` (a `Str` for static text, a tag union for `value={Size.M}`). A checkbox group binds a `List(T)`, with `T` that has `is_eq`. A check removes each equal item and appends the value, so the list keeps the order of the checks; an uncheck removes each equal item. boink has no type check for these: `roc check` types the hole and the decode at the `.boink` column. A `List(U64)` path with `value="rice"` is a type mismatch at `"rice"`.

The DOM `value`: `value={expr}` is not written to the DOM `value` attribute. So a native form submit or `FormData` sends no value for it, even when `expr` is a `Str`. Use a static `value="..."` when the form is posted natively.

The other names on a radio:

| Source | Result |
|---|---|
| `bind:value` on `<input type="radio">` | refuse row: ``bind:value` on `<input type="radio">`: a radio picks one value of a group. Write `bind:group={p}` and a `value` on each radio of the group.`` |
| `bind:checked` on `<input type="radio">` | refuse row: ``bind:checked` on `<input type="radio">`: a radio that becomes unchecked sends no event, so the path goes stale. Write `bind:group={p}` and a `value` on each radio of the group.`` |
| `bind:value` or `bind:checked` on `<input type="checkbox">` | the row for any element, as before |

No row found: one general message. It names the `when` of the rows for this tag, else the names that the element has:

| Case | Message (title `BIND`) |
|---|---|
| `<input bind:group>`, no static `type` | ``bind:group` is on `<input type="radio">` and `<input type="checkbox">`: this `<input>` has no static `type`.`` |
| `<input type="text" bind:group>` | ``bind:group` is on `<input type="radio">` and `<input type="checkbox">`, not on `type="text"`.`` |
| `<select bind:group={s}>` | ``bind:group`: version 1 has `bind:value` and `bind:checked`. `bind:group` is on `<input type="radio">` and `<input type="checkbox">`.`` |

The dvui and macos schemas have one refuse row `group` for any element. Its text names the controls of the target:

| Target | The text names |
|---|---|
| dvui | `<radio_group bind:selected={p}>`, `<select bind:selected={p}>`, `<checkbox bind:checked={p}>` |
| macos | `<segmented bind:value={p}>`, `<dropdown bind:value={p}>`, `<checkbox bind:checked={p}>` |

Components. The table describes primitives: a hole kind and a host event. A component binds by its place (`bind:name={path}`, a `Scope` with `get`, `over` and `modes`), so it declares no rows: a component's bind table is its `Binds` record. `bind:group` inside a component works as in a root template: the path is a bindable prop of its `Binds`, and `value={label}` can read a prop. Its handler is pure. `bind:group` on a component tag is the error `COMPONENT`. A component that wraps a group takes `bind:choice={choice}` and puts `bind:group={choice}` on its own radios.

The language server gives one `bind:group` completion item and no item for a refuse row. Goldens: `tests/boink/bind_group/` (its `app.roc` passes `roc check`), `err_bind_group_*`, `err_target_bind_group`, `check_map`.

## 17. Targets and the DVUI schema (T6, 2026-11-26)

Step T6 of docs/TEMPLATE_TARGETS.md: target selection (decision D6) and the DVUI schema `packages/dvui/boink.zon`, from the "T6 schema needs" table of `experiments/boink-targets/dvui-counter/RESULTS.md` section 4. Typed encoders (A+) and allowed words are T7. Target selection in the language server is T9; the server can call the same functions (17.1).

### 17.1 Target selection

| Step | Rule | Code |
|---|---|---|
| 1 | `--target=<name>` (gen, emit, explain, check, build, test, run) gives the schema of that name. For check, build, test and run, a value that is not a boink target is roc's and goes to roc (`--target=x64glibc`). For gen, emit and explain, an unknown name is an error that lists the targets | `zig/boink/src/main.zig` `run`, `rocCmd`; `schema.zig` `named` |
| 2 | Else, the platform string of the app header (`pf: platform "<it>"`). For check, build, test and run, the app is the `.roc` file of the command. For gen, emit and explain, it is `app.roc` in the directory of the template, else in the nearest parent directory that has one, up to a directory with `.git` | `schema.zig` `platformOf`, `forApp`, `forFile` |
| 3 | A path: the target whose `platforms` has the directory of the platform file (`../../platforms/dvui/main.roc` is in `platforms/dvui`; a flavor such as `platforms/web/ops.roc` too). A URL: the platform of the release bundle's name, `roc-boink-<name>-<hash>.tar.zst` (`web` is HTML, `blitz`, `macos`, `dvui-platform`; any other name: HTML) | `schema.zig` `forPlatform` |
| 4 | No match (no app, a test platform, a bundle named by its hash): the first target, HTML | `schema.zig` `targets` |

| Platform string | Target |
|---|---|
| `../../../platforms/dvui/main.roc` | dvui |
| `../platforms/web/release.roc` | html |
| `../../platforms/blitz/main.roc` | blitz (NV1b) |
| `./pf/main.roc`, `https://.../<hash>.tar.zst`, no `app.roc` | html (no match) |
| `https://.../roc-boink-blitz-<hash>.tar.zst`, `-macos-`, `-dvui-platform-` | blitz, macos, dvui (the bundle's name) |
| `https://.../roc-boink-web-<hash>.tar.zst`, `roc-boink-core-<hash>.tar.zst` | html |

The schema API for the language server (T9): `schema.forFile(a, io, path)` for a template file, `schema.forApp(src)` for an app text, `schema.named(name)` for an override, `schema.targets` for the list.

### 17.2 Schema format additions

| Field | Type | Default | Meaning |
|---|---|---|---|
| `name` | text | - | also the target name of `--target=` |
| `platforms` | text list | empty | platform directories (`platforms/dvui`); was free text (`"web"`) |
| `builder` | `.{ .call, .rows }` | `.{ .call = "View.node" }` | the Roc call that makes an element; `rows = .{ .parent, .row, .group }`: the `row` runs of a `parent` go in a `group` element, as the call does it (HTML: `View.el`, `table`, `tr`, `tbody`) |
| `closed` | bool | false | a closed vocabulary: an element, an attribute or an `on<event>` not in the schema is a boink error |
| `elements` | `.{ .name, .attrs, .doc }` list | empty | the elements; `attrs`: the attributes of that element besides `attributes` |
| `attributes` | text list | empty | the attributes of every element |

`include` merges `elements` and `attributes` (the included first). `builder`, `closed`, and `platforms` are the schema's own. Compile errors (`resolve`): two elements with one name; a tag name with a character that is not a tag character; a `rows` rule with an empty name; in a closed schema, no `elements`, or a live value, flag, `bind:` entry or void or raw element that is not in its vocabulary, or a `bind:` event that is not in `events`.

The HTML schema gets `platforms = .{"platforms/web"}` and `builder = .{ .call = "View.el", .rows = .{ .parent = "table", .row = "tr", .group = "tbody" } }`. It stays open.

### 17.3 Code changes

| Item | Before | After |
|---|---|---|
| Tag characters | letters, digits, `-`, `:` | also `_`, for every schema (`schema.isTagChar`; parse.zig `element`, lsp_analyze.zig `scanTag`, `innermostOpen`). No HTML tag has `_` |
| Element call | `View.el` fixed in gen | `builder.call` |
| Row rule | `table` and `tr` in gen (`tableKids`) | `builder.rows` (`builtKids`); none for DVUI |
| Closed vocabulary | none | `checkVocab` in the pre-pass of gen (`checkMods`); not on a component or a `<boink:*>` node |
| Schema of a compile | `schema.current` (HTML) | `Options.schema` from the target; `scope.checkUses` and the parser take it too; `schema.current` is gone |
| Language server | HTML | unchanged default (HTML); `diagnoseUses`, the explain hover and `checkUses` use `Request.schema` |

Messages of a closed vocabulary (golden `tests/boink/err_target_prop`, gen unit test "targets (T6): a closed vocabulary"):

| Case | Title | Message |
|---|---|---|
| `<colum>` | `UNKNOWN ELEMENT` | `` `<colum>`: the dvui target has no element `colum`. Did you mean `<column>`? `` |
| `font_siz="24"` on `label` | `UNKNOWN ATTRIBUTE` | `` `font_siz` is not an attribute of `<label>` in the dvui target. Did you mean `font_size`? `` |
| `label="Plot"` on `surface` (macos) | `UNKNOWN ATTRIBUTE` | `` `label` is not an attribute of `<surface>` in the macos target. Did you mean `aria-label`? `` |
| `hover:bgg` | `UNKNOWN ATTRIBUTE` | the arg of a pass prefix must be an attribute: `` Did you mean `bg`? `` |
| `onkeyup` | `UNKNOWN EVENT` | `` `onkeyup`: the dvui target sends no event `keyup`. The events are `onclick`, ... `` |
| `style:color` | `UNKNOWN DIRECTIVE` | as before (DVUI has no `style:` entry) |

The hint names the nearest known name, at most 2 edits away and fewer than half the letters of the word. For an attribute `x`, when the element takes `aria-x`, the hint names `aria-x` (AX4, golden `tests/boink/err_target_label`).

### 17.4 The DVUI schema

| Need (RESULTS.md 4) | Data in `packages/dvui/boink.zon` |
|---|---|
| 1, 2: `selected`, `value` are live values (kind 12, `boink_str`) | `live_value`: `value` on `text_input`, `text_area`, `slider`, `split`, `color_picker`, `range`; `selected` on `select`, `radio_group`, `tabs`. `flag_attrs`: `checked`, `disabled` only |
| 3: `_` in tags | code (17.3) |
| 4a: unknown element or attribute | `closed = true`; 49 `elements` (the tags of `platforms/dvui/host/tree.zig`); 75 `attributes` (the prop table of `props.zig`, `disabled`, the packed `style` hole); per element: `value`, `selected` or `checked` |
| 5, 6: the bind table | one entry per element: `bind:value` on `text_input`, `text_area` (`input`); on `slider` (`change`, `decode = "F64.from_str({ev}) ?? 0"`); `bind:checked` on `checkbox`, `toggle` (13, `change`, `{ev} == "true"`); `bind:selected` on `select`, `radio_group`, `tabs` (12, `change`) |
| 7: `View.node`, no `tbody` | `builder = .{ .call = "View.node" }` |
| 8: no HTML void, raw or `style:` entries | left out. `class:` joins with `class` as in HTML (the host's stylesheet hooks) |
| 9: events | `click`, `input`, `change`, `submit`, `focus`, `hover`, `close`, `dismiss`, `open`, `files`, `picked`, `suggest`, `reorder`, and the pointer events `pointerdown`, `pointerup`, `pointermove`, `pointercancel`, `auxclick`, `contextmenu`, `wheel`, `lock` on every container, canvas, plot, button and label (`keydown` is a `key` subscription in DVUI, not an element event) |
| 10: subscriptions | `window` with `check = .words`: `files`, `scheme`, `focus`, `appearance`, `quit`; `port`, `every`, `task` from core |
| 11: target selection | code (17.1); build.zig `addSchemas` adds the module `dvui_boink` |
| pass prefixes | `hover`, `pressed`, `focused`, `disabled`: the state props (`hover:bg="@accent"`) |

T2 against T6 (`tests/boink/target_dvui/Form.roc` against `experiments/boink-targets/dvui-counter/t2/Form.roc`):

| Difference | Why |
|---|---|
| 2 holes, not 3: `selected={pick}` and `{pick}` are hole 1 | kind 12 has the code `boink_str(pick)`, the same as the text hole, and `addArm` merges equal code (RESULTS.md 3.3) |
| no `boink_flag` helper | no flag hole |
| `View.node`, not `View.el` | the DVUI builder |
| columns after `text_input` in the comments shift by 1 | the hand module came from `textinput` |

### 17.5 Gates

| Gate | Result |
|---|---|
| `tests/boink/target_dvui` (`run.sh`): the app's platform line gives `Form.roc` and `Form.roc.map`; no app gives HTML; `--target=dvui` with no app gives the same files; `--target=html` overrides the app; explain; `roc check` | pass; with the boink of `5993961` it fails [measured] |
| `tests/boink/err_target_prop` (`run.sh`): `Prop.boink` and `Element.boink` fail with exactly `prop.txt` and `element.txt`; with `--target=html` both compile | pass; with the boink of `5993961` it fails |
| `zig build dvui-test -Dapp=tests/boink/target_dvui/app.roc -Dscript=tests/boink/target_dvui/form.txt` | `PASS`, 3 events, law after each |
| DVUI counter probe (`experiments/boink-targets/dvui-counter/RESULTS.md` 6): `boink build`, `boink gen`, `zig build dvui-test` with `counter.txt` | `PASS`, 7 events, the same dumps as before |
| HTML output: emit, explain, explain `--json`, gen (`.roc`, `.roc.map`) of every `.boink` in `tests/` and `examples/`, boink of `5993961` against T6 (`.tmp/t6/snap.sh`) | byte-identical, except the two new DVUI cases. So the release wasm of the HTML apps does not change. No HTML golden changes |
| Unit tests | new: parse "tag names: `_` in a tag"; schema "target selection from the platform line (D6)", "dvui is closed; ..."; gen "targets (T6): ..." (2); lsp context with `_` tags |
| Suites (each in a 16 GB, 600 s scope) | `zig build test`, `boink-test`, `boink-lsp-test` (`tests/lsp/client.py`: no list changes), `e2e-templates` (19 passed), `e2e-web-1` (26 passed), `e2e-web-2`, `l3-sets` (21 passed), `dvui-check`, `dvui-test` (`examples/dvui/search_l3/search.roc`): pass |

### 17.6 Mutants

Each mutant ran the boink unit tests, the lsp unit tests and the two T6 cases, in a 16 GB scope with time limits (`.tmp/t6/mutant-one.sh`).

| Mutant | Killed by |
|---|---|
| schema: a platform path matches no target (`forPlatform`) | boink unit, lsp unit, `target_dvui`, `err_target_prop` |
| main: `--target=` ignored for gen, emit, explain | `target_dvui`, `err_target_prop` |
| parse: `_` is not a tag character | boink unit, lsp unit, `target_dvui` |
| gen: the closed check off (`checkVocab`) | boink unit, lsp unit, `err_target_prop` |
| dvui: no live value `selected` on `select` (kind 12 entry) | boink unit, lsp unit, `target_dvui` |
| dvui: `bind:value` on `slider` without its F64 `decode` | boink unit, lsp unit |
| dvui: builder `View.el` | boink unit, lsp unit, `target_dvui` |
| lsp: `_` is not a tag character in `scanTag` | lsp unit |
| html: no `rows` rule (`tbody`) | boink unit, lsp unit |

### 17.7 Open points

| # | Point | For |
|---|---|---|
| 1 | Done (E5, section 19): the animation directives are in `packages/html/boink.zon`, not in core. On DVUI `in:fade` is a boink error with the "no engine" hint | - |
| 2 | `boink emit` and `explain` find only an app file named `app.roc`; for another name, use `--target` | - |
| 3 | A bundle URL names its platform by the bundle's name (`roc-boink-blitz-HASH.tar.zst`, stage.zig `urlPlatform`); a URL named by its hash alone gives HTML | - |
| 4 | The language server uses the HTML schema; `schema.forFile` is ready for it | T9 |
| 5 | The props of a closed schema are per element only for the live state (`value`, `selected`, `checked`); the other props are on every element, as in the host's prop table. `Dvui.roc` limits them per widget with capabilities | T7 if wanted |

## 18. Encoders and words (T7, 2026-11-26)

Step T7 of docs/TEMPLATE_TARGETS.md: A+ (a typed attribute names a Roc encoder) and the allowed words of a static value. Option A+ of TEMPLATE_TARGETS.md 2 and needs 4b and 4c of `experiments/boink-targets/dvui-counter/RESULTS.md` 4.

### 18.1 The form

An encoder is a hole pattern, as the `value` of a `hole` directive (16.3): a Roc expression with one `{value}`. So an encoder is schema data, and gen has no new form.

| `.boink` (DVUI) | Hole code | Wrong value |
|---|---|---|
| `<column width={Fill}>` | `Style.size_wire(Fill)` | `width={320}`: `roc check`, type mismatch at the value's `.boink` line |
| `<label font_size={size}>` | `U32.to_str(size)` | `size : Str`: the same |
| `<button hover:bg={Token(PrimaryHover)}>` | `Color.to_wire(Token(PrimaryHover))` (a pass prefix takes its arg's entry) | - |
| `<expander open={o}>` | `if (o) "true" else "false"` | `o : Str`: the same |
| `<column align="center">` (static) | `Static("align", "center")`, checked against the words | `align="centre"`: boink, `UNKNOWN VALUE`, "Did you mean `center`?" |
| `<label weight="bold">` (static) | - | boink, `UNKNOWN VALUE`: "The values are `400` and `700`. Or a typed value in braces: ..." |

### 18.2 Schema field `typed`

| Field | Default | Meaning |
|---|---|---|
| `name` | - | the attribute (the arg of a pass prefix: `bg` for `hover:bg`) |
| `value` | `boink_str({value})` | the hole's Roc expression, one `{value}` (the attribute's expression, mapped to the `.boink` text) |
| `module` | `""` | the module the generated code imports when `value` is used (`dvui.Style`), as `Directive.module` (12) |
| `words` | empty (any text) | the allowed static values; `name` with no value is the word `""` |
| `doc` | `""` | the value type, for the message and for completion |

`include` merges `typed` (the included first). Compile errors (`resolve`): two entries with one name; `value` without one `{value}`; an entry for a flag or a live value (they have their own holes); in a closed schema, a name that is not in `attributes`.

The lookup order of a plain attribute with an expression: a live value (kind 12), a flag (kind 13), a typed entry (kind 11 with its `value`), else `boink_str` (kind 11). A text with holes (`width="{w}px"`) is not typed (open point 18.7).

### 18.3 The DVUI entries (`packages/dvui/boink.zon`)

| Attributes | `value` | `words` (from `props.zig` `apply`) |
|---|---|---|
| `width`, `height` | `Style.size_wire({value})` | - (a number, `fill`, `fit`, `n%`) |
| `pad` | `Style.edges_wire({value})` | - |
| `align`, `align_self` | `Style.align_wire({value})` | `start center end stretch` |
| `justify` | `Style.justify_wire({value})` | `start center end between evenly` |
| `weight` | `Style.weight_wire({value})` | `400 700` |
| `bg`, `fg` | `Color.to_wire({value})` | - |
| `gap`, `radius`, `font_size`, `min_width`, `max_width`, `min_height`, `max_height`, `transition`, `indent` | `U32.to_str({value})` (the type of `Prop.roc` and `Dvui.roc`) | - |
| `opacity` | `U8.to_str({value})` | - |
| `tab_index` | `U16.to_str({value})` | - |
| `open`, `branch` | `if ({value}) "true" else "false"` (as `Dvui.open_of`) | `true false` |
| `wrap`, `axis`, `text_align`, `cursor`, `fit`, `motion`, `placement`, `layout` | T7: `boink_str` (no encoder was exposed). Since T8: `Style.<name>_wire({value})` (18.7 point 2) | the host's enum names |

Not typed: `border` and `shadow` (their encoders take 2 and 4 arguments), `style` (the packed hole), the text props.

Nothing new is exposed in `packages/dvui`: `Style` and `Color` are in the package's export list, and `size_wire`, `edges_wire`, `align_wire`, `justify_wire`, `weight_wire` and `to_wire` are methods of those nominal types, so `Style.size_wire(x)` works from an app module that imports `dvui.Style` [measured: `tests/boink/target_dvui_typed`, `roc check`]. The generated module imports `dvui.Style` and `dvui.Color`, so the app needs the package alias `dvui` (as the core directives need `core`).

### 18.4 Code changes

| File | Change |
|---|---|
| `zig/boink/src/schema.zig` | `Typed`, `Schema.typed`, `typedOf`; the `include` merge and the compile errors of 18.2 |
| `zig/boink/src/gen.zig` | the plain hole: a typed entry gives `pattern(value)` and its import; `checkWord` in the pre-pass (`checkMods`): `UNKNOWN VALUE` at the value, with the hint of T6 (`didYouMean`) or the list; `plainName` (the arg of a pass prefix) |
| `zig/boink/src/lsp_analyze.zig` | in a quoted value, the words of the attribute's typed entry (pass prefixes too); the detail is the entry's `doc` |
| `packages/dvui/boink.zon` | the `typed` list of 18.3 |

HTML has no `typed` entry: its output does not change.

### 18.5 Gates

| Gate | Result |
|---|---|
| `tests/boink/check_map_typed` (`report.txt`): `width={320}` and `font_size={size}` (`size : Str`) fail `roc check`, mapped to `Sheet.boink:8:17` and `Sheet.boink:9:21` | pass; with the boink of `72bd06c`, `boink check` gives 0 errors (2 warnings), so the case fails [measured] |
| `tests/boink/err_target_word` (`run.sh`): `weight="bold"` (the list) and `justify="evently"` (the hint) are `UNKNOWN VALUE` at the value; with `--target=html` both compile | pass; with the boink of `72bd06c` both compile, so the case fails |
| `tests/boink/target_dvui_typed` (`run.sh`): every encoder, `Typed.roc` and `Typed.roc.map`, explain, `roc check` | pass; with the boink of `72bd06c` it fails (the generated files have `boink_str` in place of the encoders) |
| `zig build dvui-test -Dapp=tests/boink/target_dvui_typed/app.roc -Dscript=.../typed.txt` | `PASS`: the host parses each encoder's value (12 `expect attr`, law) |
| `tests/boink/target_dvui` (golden and `form.txt` run) | pass, no golden change (`pad="16" gap="8"` are static values) |
| DVUI counter probe: `boink gen`, `zig build dvui-test` with `counter.txt` | `PASS`, 7 events; `Counter.roc` does not change (static values only) |
| HTML | no `typed` entry; no HTML golden changed; `tests/lsp/client.py` lists unchanged |
| Suites (each in a 16 GB, 600 s scope, worktree at `72bd06c`) | `zig build boink-test`, `boink-lsp-test`, `test`, `e2e-templates` (19 passed), `e2e-web-1` (26 passed), `e2e-web-2` (26 passed), `dvui-check`, `dvui-test` (`examples/dvui/search_l3/search.roc`): pass |

### 18.6 Mutants

Each mutant ran the boink unit tests, the lsp unit tests (that binary also runs the gen tests) and the three T7 cases, in a 16 GB scope with time limits (`.tmp/t7/mutant.sh`). A baseline run with a comment edit fails nothing.

| Mutant | Killed by |
|---|---|
| dvui: `width` without its encoder | boink unit, lsp unit, `target_dvui_typed`, `check_map_typed` |
| gen: the word check off (`checkWord` not called) | boink unit, lsp unit, `err_target_word` |
| dvui: wrong word list (`weight`: `400`, `800`) | boink unit, lsp unit, `err_target_word`, `target_dvui_typed` |
| gen: no map entry for the typed value (`mapped = false`) | boink unit, lsp unit, `target_dvui_typed` (the map), `check_map_typed` (the error is no longer at the `.boink` line) |
| lsp: no word completion | lsp unit |
| gen: a pass prefix does not take its arg's entry | boink unit, lsp unit, `target_dvui_typed` |
| gen: the encoder's import not added | boink unit, lsp unit, `target_dvui_typed`, `check_map_typed` |

### 18.7 Open points

| # | Point | For |
|---|---|---|
| 1 | A text with holes in a typed attribute (`width="{w}px"`) is a `boink_str` hole with no type check. It could be an error ("use `width={Px(w)}`") | T8 if an example needs it |
| 2 | Done (T8, `0316343`): `wrap`, `axis`, `text_align`, `cursor`, `fit`, `placement`, `layout` and `motion` have encoders (`Style.wrap_wire({value})` and the others, module `dvui.Style`), so each is a typed hole with its words | - |
| 3 | The language server uses the HTML schema until T9; the word completion is in place for the DVUI schema (unit test) | T9 |
| 4 | A static `width`, `pad` or number prop is not checked (no word list fits a number). A `check = .int`-like kind per entry could do it | if wanted |

## 19. Animation directives per frontend (E5, 2026-11-26)

Step E5 of docs/ANIMATION_ENGINES.md (sections 5, 6 and 14 there). Section 12 is the D3 form; this section gives what changed.

### 19.0 Overview: what each schema holds (after E6, DL and E8d)

| Field or entry | `core` (`packages/core/boink.zon`) | `html` (`packages/html/boink.zon`) | `dvui` (`packages/dvui/boink.zon`) | Section |
|---|---|---|---|---|
| `include` | - | `core` | `core` | 4 |
| `platforms` | - | `platforms/web` | `platforms/dvui` | 17.1 |
| `builder` | - | `View.el`, rows `table`, `tr`, `tbody` | `View.node` | 17.2 |
| `closed` | - | false | true (`elements`, `attributes`) | 17.2, 17.4 |
| `custom_events` (CE1) | - | true | false | 11.2 |
| `custom_elements` (CE2) | - | the module `Js` of core (Blitz: null) | null | 11.2 |
| `lowering` | - (an included schema cannot set it) | `ops` (the default) | `view` | 20.1 |
| `engine` | - | `html.Anim` | `dvui.Tween` (E8d) | 19.2 |
| `bind:` table | - | `value`, `checked` | one entry per element | 16 |
| `class:`, `style:` | - | both | `class:` only | 16 |
| `transition:`, `in:`, `out:`, `animate:` | - | 4 `static` entries with `attr`, no `module` (the `engine` gives it) | the same 4 entries with `Tween.*` calls (E8d) | 19.1, 19.4 |
| arg sets | - | `anim` (`css`, `fade`, `fly`, `slide`, `scale`, `blur`, `custom`), `animate` (`flip`); `fold` templates of module `html.Anim` | `anim` (`fade`, `fly`, `slide`, `custom`), `animate` (`flip`); no `fold` (no dev level 2) | 19.3 |
| `typed` | - | none | 30 entries (encoders, words) | 18 |
| `pass_prefixes` | - | `xlink`, `xml`, `xmlns` | `hover`, `pressed`, `focused`, `disabled` | 17.4 |
| `<boink:*>` subs | `port`, `every`, `task` | `window`, `url`, `media`, `frame` | `window` (word list) | 15, 17.4 |

| Rule | Result |
|---|---|
| The engine is per frontend | one line (`.engine = "html.Anim"`) names the module of the animation directives and of their fold templates. Core has no engine and no animation entry |
| A fold template is per engine module | `.fold = .{ .{ .module = "html.Anim", .spec = "..." } }`; `markup.zig foldStatic` takes the template of the directive's module. A later engine adds its own templates |
| A new engine (E8, DVUI) | its `.zon` gets `engine`, the 4 directive entries and its arg sets; `fold` templates only when the platform has dev level 2 (DVUI has none). The engine module is Roc in the frontend's package. No boink code change [measured: E8d, `tests/boink/target_dvui_anim`] |
| `lowering` and `engine` are separate | `lowering` says what the platform lowers (op list or view); `engine` says which Roc module the animation directives call |

### 19.1 The entries per frontend

| Schema | `engine` | Animation directives |
|---|---|---|
| `packages/core/boink.zon` | - | none (it had `transition`, `in`, `out`, `animate` from D3 and D5) |
| `packages/html/boink.zon` | `html.Anim` (the CSS engine) | `transition`, `in`, `out`, `animate`, with the arg sets `anim` and `animate` |
| `packages/dvui/boink.zon` | `dvui.Tween` (E8d) | `transition`, `in`, `out`, `animate`, with the arg sets `anim` (`fade`, `fly`, `slide`, `custom`) and `animate` (`flip`), no `fold`. `in:fade` lowers to `Tween.intro(Tween.fade({}))` and the module imports `dvui.Tween` (`tests/boink/target_dvui_anim`) |

The four entries keep their D3 and D5 fields (`call`, `arg`, `arg_set`, `mods`, `place`, `doc`). They lose `module`: the schema's `engine` gives it. So `.boink` templates on the web and the desktop lower to `html.Anim` (`import html.Anim`, the `keyframes` specs of docs/ANIMATION_ENGINES.md 13.2), and another engine module is one line of the `.zon`.

### 19.2 Schema fields

| Field | On | Default | Meaning |
|---|---|---|---|
| `engine` | `Schema` | `""` | the animation engine of the frontend (docs/ANIMATION_ENGINES.md 2.3): `resolve` gives each `static` directive with no `module` this module. Empty: the frontend has no engine. `include` takes the included schema's engine when the schema has none |
| `attr` | `Directive` | `""` | the attribute name of the `Static` that `call` gives (`data-boink-in`), for dev level 2. A directive with fold templates must have it (compile error) |
| `fold` | `Arg` | empty | the fold templates of the kind, one per engine module: `.{ .module = "html.Anim", .spec = "keyframes duration=${duration:int=400} ..." }` |
| `inert` | `Arg` | empty | the modifiers that do not change the kind's spec (`always` on `css`). Each must be a modifier of the directive (compile error) |

Helpers: `Schema.isEngine(d)` (a `static` directive whose module is the engine), `Schema.argOf(d, name)`, `Arg.foldFor(module)`, `holeAt(spec, at)`.

### 19.3 Fold templates

A template is the spec text of the module (encoded, as the host reads it) with a hole for each option:

| Hole | Option literal | Text |
|---|---|---|
| `${name:int=400}` | a U64: `200`, `2_000` | the digits |
| `${name:dec=0}` | a Dec: `-1.50`, `20.0` | as `AnimSpec.num`: `-1.5`, `20` |
| `${name:css=linear}` | a string with no interpolation | `encode(tight(s))` |

The default is in the option's form. A `$` that does not start a valid hole is a compile error. A `css` default goes through the same rule as a given value.

| Kind | `html.Anim` template (`T` is `duration=${duration:int=400} delay=${delay:int=0} easing=${easing:css=E}`) |
|---|---|
| `css` | `css` (`inert`: `always`) |
| `fade` | `keyframes T frames=0%25{opacity:0}`, `E` = `linear` |
| `fly` | `keyframes T frames=0%25{transform:translate(${x:dec=0}px,${y:dec=0}px);opacity:${opacity:dec=0}}` |
| `slide` | `keyframes T frames=...` with the 7 `y` longhands at `0px` and at `var(--boink-m-...)`; no `axis` hole |
| `scale` | `keyframes T frames=0%25{transform:scale(${start:dec=0});opacity:${opacity:dec=0}}` |
| `blur` | `keyframes T frames=0%25{filter:blur(${amount:dec=5}px);opacity:${opacity:dec=0}}`, `E` = `cubic-bezier(0.65, 0, 0.35, 1)` |
| `flip` | `keyframes T frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}` |
| `custom` | none |

`E` is `cubic-bezier(0.33, 1, 0.68, 1)` where the row does not say otherwise.

`markup.zig foldStatic` finds the directive by its `call` in a target's schema, checks that the generated file imports the directive's module, and expands the template of that module. The modifiers follow the token rules of `AnimSpec` (`always` before `global`, each once), by their `method`. markup.zig names no kind.

| Value | Result |
|---|---|
| `Anim.fade({ duration: 90 })`, `Anim.flip({}).always()` | level 2, the expanded template |
| `spin({})`, `Spin.spin({})`, `Sheet.spin({})` (a user name) | level 1: "a static directive with a user name (a <script> function, an import or a qualified name)" |
| `Anim.custom({ ... })` | level 1: "a static directive whose kind has no fold template (Anim.custom)" |
| `Anim.fade(slow)`, `Anim.fade({ duration: d })`, an option with no hole (`slide` with `axis`) | level 1: "a static directive whose value boink cannot compute (a <script> name, a computed option)" |
| a call of a module that the file does not import | level 1 |

### 19.4 The arg of a static directive: search order

| # | The arg is | Lowering of `in:spin` | `boink explain` |
|---|---|---|---|
| 1 | a top-level name of the `<script>` | `Anim.intro(spin({}))` | `(<script>)` |
| 1b | a name of the `<script module>` | `Anim.intro(Sheet.spin({}))` (a member of the generated module) | `(<script module>)` |
| 2 | a name in an `import X exposing [spin]` line of a script | `Anim.intro(spin({}))` | `(import X)` |
| 3 | qualified (`in:Spin.spin`) | `Anim.intro(Spin.spin({}))` | `(qualified)` |
| 4 | else | the entry's `arg` pattern: `Anim.intro(Anim.spin({}))` | the module (`(html.Anim)`), or `(schema)` |

The rule is for every `static` directive (`gen.resolveArg`), not only the animation ones. A script name shadows a built-in of the same name. The value rule of 2.4 (no template names) does not change. The map has one entry at the arg in each case, so roc's message ("`html.Anim.spinn` does not exist", "`Sheet.spun` does not exist", a type mismatch for a function of another engine's type, a local `Tween` since E6) points at the arg (`tests/boink/check_map_user`).

Unknown directive on a target with no engine (`gen.noEngineHint`): when another target has the prefix as an animation directive, the message gets one more sentence. Since E8d the dvui target has an engine; the macOS target has none until T18. The gen unit test "no animation engine" uses a test schema with no engine (before E8d: `tests/boink/err_anim_no_engine`, removed). On the macOS target (`<text in:fade>`):

```
`in:fade`: there is no directive `in:`. The directives are `bind:`. The macos target has no
animation engine: `in:` is an animation directive of the html target (html.Anim),
docs/ANIMATION_ENGINES.md 6.
```

### 19.5 Language server

| Request | Result |
|---|---|
| completion after `in:` | the arg set in schema order, then each name of the template's scripts whose annotation gives the engine's type (`spin : {} -> Anim` for `html.Anim`), once. A script name that shadows a built-in replaces its detail (`fade : {} -> Anim (<script>)`). Names with no annotation, or of another type (`bump : U64 -> U64`), are not offered |
| hover of `in:spin` | the call as gen lowers it (`Anim.intro(spin({}))`) and "`spin`: from <script>, a function of an options record" |

The lists of `tests/lsp/client.py` do not change: `Features.boink` has no function of type `Anim`.

## 20. The view lowering: labels in a DVUI view (DL, 2026-11-26)

Since 0.0.8 (D9 of `docs/TEMPLATE_TARGETS.md`) no shipped schema uses the view lowering: DVUI draws from the op list in every build. The lowering stays in boink, tested with the schema `dvui_view`; this section records it.

The DVUI platform lowers the `view` of a template at run time (`Template.lower_checked`, decision D7 of `docs/TEMPLATE_TARGETS.md`); the web and desktop platforms take the module's op list. Before DL boink wrote the read and write sets only into the op list, so each hole of a DVUI template read all. The View IR can carry the labels: a label scope is `Keyed("\u(1)labels", child)` (`Lift.scope`), and a handler's labels follow its event after a space (`Attr.writes`). The DVUI host compiles both with sets. So boink writes the labels into the view, and nothing changes in `Dvui.roc`, `packages/core`, the engine or the platform.

### 20.1 Schema field `lowering`

| Field | Type | Default | Meaning |
|---|---|---|---|
| `lowering` | `ops` or `view` | `ops` | what the platform lowers. `ops`: boink writes the op list with masks (`ops = boink_template`) and no labels in the view (HTML). `view`: boink writes label scopes and handler labels into the view and writes no op list, no spec lists and no `ops` (DVUI) |
| `awaits` (AW6.5a, 2026-11-27) | bool | `true` | the platform settles an `{#await}` part. `false`: `{#await}` is the error `AWAIT TARGET`. `packages/macos/boink.zon` set `false` until macOS step M10 (2026-11-28) and sets `true` since (the adapter's `startAwait`, `Host.settle!`); `packages/dvui/boink.zon` sets `true` (AW6.1a). A frontend's own field: an included schema cannot set it |

`lowering` is the schema's own. An included schema cannot set it (a compile error in `resolve`). No shipped `.zon` sets it.

### 20.2 What boink writes

| Node | Output | Labels |
|---|---|---|
| an element with attribute holes or text holes as direct children | `boink_scope("<labels>", View.node(...))` | the union of the read sets of those holes (one set for the element). When those holes do not all read one set, the union of the attribute holes only (SC1) |
| a direct text hole of an element whose holes do not all read one set (SC1) | `boink_scope("<labels>", TextOf(...))` | its read set |
| a text hole that is not a direct child of an element (the root of a show child or an item) | `boink_scope("<labels>", TextOf(...))` | its read set |
| an each | `boink_scope("<keys>", Each(...))`; inside it `boink_scope("=", ...)` for a stored list (the W5 mark) | the keys set |
| an each with `select=` or outer fields (`EachBy` kind 0 or 1) | a pair scope `"/keys\|/hole"` | the keys set and the hole's set; a side that is all gives one plain scope of both |
| a show, `{#key}` (`Switch` 1), `{#if}` with `{:else}` (`Switch` 0) | a scope around it; a branch root starts at the root again (a branch compiles alone) | the hole's read set |
| a subscription | a scope around the `Sub` (a subscription op has no labels of its own) | its write set |
| a task with `key=` | a scope of the key hole around the `Switch`, a scope of the write set around the `Sub` in the branch | the two sets |
| a component use, a plain view | a scope around it | its place (`c.labels`, `b.labels`, as web op 7 `n` 1) |
| a handler | `boink_on("change /todos[].done", 0, 3)`; `=` in front of an edit list (`click =/rows /next_id`) | its write set; a handler that writes all states `/` inside a scope |

Rules:

| Rule | Why |
|---|---|
| Each label is absolute (`/todos /dark`; `/` alone is all) | a scope inside another does not join with it, so each set equals the web mask |
| A scope only where its labels differ from the scope in effect; the root is all | no op for a scope that changes nothing |
| Inside a scope each handler states its labels | a handler with no labels writes only its scope: too narrow, it breaks the render law |
| A component module has no scopes and no labels | as on the web: the place of the component gives them |
| `boink_scope = \|l, v\| Keyed("\u(1)${l}", v)` is a local helper | the generated module imports only `core.View` and `core.Attr` (no `core.Template`, and `core.Ctx` only when a handler takes one) |

A hole of the view has no set of its own: it reads the set of its scope. So the attribute holes of one element share one set (a read set per attribute hole is row SC1b). A direct text hole is a View node, so it can have its own scope: boink writes one when the holes of its element do not all read one set (SC1), as in a part view (AW5). `boink explain` shows an element whose holes share a set: `Todos.boink:31:1  scope  <window>  reads todos dark (title and theme share it)` (JSON: `"kind": "scope"`, `"reads"`, `"note"`).

### 20.3 Code changes

| File | Change |
|---|---|
| `zig/boink/src/schema.zig` | `Lowering`, the field `lowering`, the include check, a test |
| `zig/boink/src/gen.zig` | `viewScope` (the labels of a node), `scopeFor` (only where they differ), `emitTree` and `flat` wrap a node in `boink_scope`, `emitBranch` (a branch starts at the root), `viewEvent` (the handler labels), `subText` (a keyed task), `emit` (the helper; no op list, no `ops`, no `Template` import for `.view`), `explainReport` (the `note` of a row). `VNode.el` has its position. HTML output is the same byte for byte |
| `packages/dvui/boink.zon` | `.lowering = .view` |
| `examples/dvui/todos` | R1: `left : List(Todo) -> U64` and `{left(todos)}`; `expect calls` after each of the 19 events |

### 20.4 Gates and results

| Gate | Result |
|---|---|
| todos hole calls, 19 events (`examples/dvui/todos/todos.txt`) | 73 [measured], against 131 before DL and 76 for `Dvui.roc`. Per event: typing 1, add 7, empty add 5, toggle 5, remove 4, theme 2. The keys hole does not run on a toggle (the item label `todos[].done`), as the design inferred |
| counter (`counter.txt`) | 6, not changed |
| `tests/boink/target_dvui_labels` | golden, explain golden, `roc check`; `labels.txt` (headless): 10 events, law after each, the hole calls of each part (element with 2 holes 2, show 3, `{#key}` 2, item write 2, drop self 1, select under the pair scope 2) |
| goldens | `target_dvui` and `target_dvui_typed` change (scopes, labels, no op list); every HTML golden is byte-identical |

DL1: the headless host ticks `every` under `advance` (the simulation's virtual clock), so `labels.txt` checks the scope of the subscription too: a tick runs 1 hole call (the ticks label). The three DVUI target scripts (form, typed, labels) run in CI (`dvui-tpl`).

### 20.5 Mutants

| Mutant | Gate | Result |
|---|---|---|
| no handler labels inside a scope | `zig build dvui-tpl` | fails: todos, `key enter` (the add writes only the scope of the text input; the render law) |
| the first hole's labels for an element, not the union | `zig build dvui-tpl` | fails: todos, `click #theme` (the theme hole does not run; the render law) |
| relative labels (no `/`) | `zig build dvui-tpl` | fails: todos, the first `expect calls 1` (5: the nested scopes join) |
| no scope around an each | `zig build dvui-tpl` | fails: todos, `expect calls 2` after the theme button (3: the keys hole reads the window's set) |
| `.lowering = .view` applied to HTML | `scripts/boink-test.sh` | fails: 44 HTML goldens differ (the gen unit test "view lowering (DL)" fails too) |

## 21. The macOS schema (T11, 2026-11-26)

Step T11 of docs/TEMPLATE_TARGETS.md: `packages/macos` (`Mac.roc`, `main.roc`, `boink.zon`), the key design of C4, and the table rule (an item of an `{#each}` in a table element is one element). The vocabulary is that of the upstream views taken in T10 (`platforms/macos/UPSTREAM.md`): Views, Frames, Lists, Hover, Assets.

### 21.1 What changed

| File | Change |
|---|---|
| `packages/macos/Mac.roc` | replaces `Words.roc` (T10): the look types and `*_word` encoders, merged into one vocabulary module `Mac`, with `View.node` builders, typed props (markers and capabilities, as `Dvui.roc`), the shortcut types and encoders (21.2), `FieldBezel`, `choices_word`; 10 `expect`s (5 from upstream, 5 new) |
| `packages/macos/main.roc` | the package (`[Mac]`, with `core`); apps import it as `macos` |
| `packages/macos/boink.zon` | the schema (21.4) |
| `zig/boink/src/schema.zig` | `Typed.tag` and `typedOf(tag, name)` (21.5); `Element.table` and `isTable`; the `macos` schema and target; tests |
| `zig/boink/src/gen.zig` | the table rule (`checkTableItem`, 21.3); the typed lookups by tag; a test |
| `zig/boink/src/lsp_analyze.zig` | the word completion by tag; a test |
| `build.zig`, `zig/boink/build.zig`, `scripts/blitz.sh` (boink and `specs_app`), `scripts/dev-blitz.sh`, `scripts/package-blitz.sh`, `tests/blitz/dev/run.sh` | the module `macos_boink` beside the other schemas |
| `platforms/macos/UPSTREAM.md` | the `Mac.roc` row in place of `Words.roc` |

Why one module and not `Words.roc` imported by `Mac.roc`: the schema names the encoders as `Mac.length_word(...)` (TEMPLATE_TARGETS.md 3.2), an app imports one module for the types, the encoders and the builders, and upstream also has them in one module (`Ui.roc`). With two modules, `Mac.roc` would repeat 22 encoder names or the schema would name a second module.

Names: an element is the upstream element without `ui-` (`text-field` for `ui-text-field`), and an attribute has the upstream name (`text-style`, `title-display`, `opening-height`). So the Swift views of T10 read the names as they are, with no mapping table in the applier (T14 adds the `ui-` prefix or matches without it).

### 21.2 Keys (C4): a schema attribute

The choice: a `shortcut` element with a typed attribute `keys` and an event `key`.

```
<shortcut keys={[Cmd(N), CmdShift(Z), Plain(Escape)]} onkey={|k| heard = k} />
```

| Part | Rule |
|---|---|
| `keys` | a typed attribute: `Mac.keys_word({value})`, a `List(Mac.Shortcut)`; a misspelled key or modifier is a `roc check` error at the `.boink` line |
| `Mac.Shortcut` | `Plain(key)`, `Cmd(key)`, `CmdShift(key)`, `With(List(Modifier), key)`; `Modifier : [Control, Option, Shift, Command]`; `Key`: A to Z, Digit0 to Digit9, F1 to F12, Return, Escape, Space, Tab, Delete, ForwardDelete, Home, End, PageUp, PageDown, Up, Down, Left, Right, Minus, Equal, Comma, Period, Slash |
| Wire | the shortcuts split by a space; one shortcut is its modifiers in the order `ctrl`, `option`, `shift`, `cmd`, each with `+`, then the key name: `cmd+n shift+cmd+z escape` |
| `key` event | the text is the word of the shortcut that the host heard (`cmd+n`); `Mac.shortcut_word(Cmd(N))` gives the same text for a compare |
| Prevent rule (host, M7: `platforms/macos/host/Shortcuts.swift`) | the host matches each key event against the listed shortcuts before AppKit sees it, and takes a match: AppKit does not get it. Other keys go to AppKit as usual |
| Text entry (host, M7) | a shortcut with no Command and no Control key does not match while a text field or text area edits text, so the field keeps its keys (`Plain(Escape)` still matches outside a field; spec `examples/macos/focus/specs/text-entry.scm`) |
| Place | window-level: the `shortcut` element has no view; each mounted `shortcut` adds its list. The L3 form is `Mac.shortcut(keys, handler)` |

`<boink:key event="shortcut">` (web-apis 3.8) lowers to this element (`Sub.element`): the shortcuts of `keys` in the words above, `no-repeat` unless it has `repeat` (the host then takes a key repeat and sends nothing), and a `key` handler that turns the word back into the canonical form. It takes no `keydown` or `keyup` (`Sub.events_refusal`), and no `shift` with a digit or punctuation key, whose character Shift changes.

The typed key event of the html schema (section 25) does not apply here: the `key` event of `<shortcut onkey>` is the word of the declared shortcut that fired, which the macOS host matches before AppKit. It is not an `Html.KeyEvent`, and the host key rule of the web and Blitz hosts does not change it. `packages/macos` has no `.event_values`.

Why not `onkeydown` with a prevent rule:

| Point | `shortcut keys` (taken) | `onkeydown` and a prevent rule |
|---|---|---|
| Prevent | static: the host knows the set before the event and decides at once, with no turn | a Roc handler cannot return "prevent" (it returns the model). A rule would need a static key list anyway, so it would be the same schema attribute beside the handler |
| Cost | only the listed shortcuts reach Roc | every key event of a focused element is a turn |
| Field keys | the rule for plain keys is in the host, one place | each handler must leave the field's keys alone |
| Types | the keys are typed (`Mac.Key`), checked by `roc check` | the handler compares strings |
| Upstream | the same shape as `Ui.shortcut` (`ui-shortcut`, a document key handler) | the DOM model, which AppKit's responder chain does not have |

DVUI has the same choice in another form: `Dvui.shortcut([Ctrl], S, k)` is a key subscription with typed keys, not an element event (17.4, need 9).

### 21.3 The table rule

A table element shows each child as one table row. On macOS that is `list` (an NSTableView; NSTableView rows follow the node tree, TEMPLATE_TARGETS.md 1.5). So each item of an `{#each}` that is a child of a table element must be one element: one row. The schema marks such an element with `.table = true`.

| Body of an item (or of the each's `{:else}`) | Result |
|---|---|
| one element, with white space and `{@const}` lines beside it | passes; a component counts as one element |
| a second element | `TABLE ROW` at the second: `` `<divider>`: a second top-level element in an item of an `{#each}` in `<list>`. Each item in a table element is one table row, so its body is one element: put the elements of the item in one element. `` |
| another node: `{#if}`, `{#each}`, `{#key}`, `{@render}`, text, `{expr}` | `TABLE ROW` at it: an item "is one table row, so its body is one element, with only white space and `{@const}` lines beside it. This is not an element." |
| no element | `TABLE ROW` at the `{#each}` |

The check is in the pre-pass of gen (`checkMods`), before other checks of the item. Without it, 2 top-level elements still fail later with `ONE ROOT` (the version 1 rule of every target, which allows one element or one block); the table rule gives the table reason, and also refuses the one block (an `{#if}` can give no row).

### 21.4 The macOS schema (`packages/macos/boink.zon`)

| Field | Value |
|---|---|
| `platforms` | `platforms/macos` (T12 writes the platform there) |
| `builder`, `lowering` | `View.node`; `ops` (decision D7) |
| `closed` | true: each element of `elements` has its attributes (`attrs`), and each element has `width`, `height`, `squeeze`, `id` and `tooltip` |
| Elements | `vstack`, `hstack`, `form`, `box`, `scroll`, `list` (table), `row`, `text`, `button`, `link`, `meter`, `group-box`, `disclosure`, `tabs`, `tab`, `date-picker`, `time-picker`, `color-picker`, `text-field`, `text-area`, `search-field`, `combo-box`, `token-field`, `editable-text`, `checkbox`, `radio`, `slider`, `stepper`, `switch`, `dropdown`, `segmented`, `image`, `asset-image`, `progress`, `shortcut`, `divider`, `spacer`, `hover`; since M19 `surface` (a drawing surface: `aria-label`, `scene`, `space`, `background`, `pacing`, `trail`, `reset`, `shader-warp`, `shader-composite`, `shader-params`) and `overlay` (`horizontal`, `vertical`, `padding`; its first child is the background, its second the foreground), and `gpu-surface` (`name`; an NSView with a CAMetalLayer, the surface of core `GpuDevice.surface!(name)`). The other elements are in `elements` of `packages/macos/boink.zon` |
| `live_value` (kind 12) | `value` of `text-field`, `text-area`, `search-field`, `combo-box`, `token-field`, `editable-text`, `slider`, `stepper`, `dropdown`, `segmented` |
| Flags | none: `checked` and `enabled` are the words `true` and `false` of the upstream grammar (typed, `if (e) "true" else "false"`) |
| `events` | `click`, `input`, `change`, `submit`, `select`, `hover` (text `enter` or `leave`), `key` (21.2), `shader` (M19: a surface's shader status, read by `Mac.shader_status`) |
| `bind` | `value` on `editable-text` (`change`) and `token-field` (`change`, `Mac.tokens({ev})`, a `List` field), `text-field`, `text-area`, `search-field`, `combo-box` (`input`), `slider` (`input`, `I64.from_str({ev}) ?? 0`), `dropdown`, `segmented` (`change`); `checked` on `checkbox` (kind 11, `change`, `{ev} == "true"`); `open` on `disclosure` (`toggle`); `group` on `radio` and `checkbox` (kind 11, `change`) |
| `directives` | `bind:` only; no `class:` or `style:` |
| `subs` | no `include` of core (MC9): core's `<boink:every>` and `<boink:effect>` are copied into the file, and `<boink:port>` is left out (the macOS host runs no port), so a port is the boink error SUBSCRIPTION at its tag; `<boink:media>` with the feature `prefers-color-scheme` (M20a); `<boink:notification on={\|r\| ...}>`, the click on a notification of core `Notify` (`r : Notify.Response`), which the html, DVUI and mobile schemas refuse (`refused_subs`); `<boink:paste>` and `<boink:open>` (next section) |
| `typed` | 37 entries: every look attribute with its `Mac.*_word` encoder (module `macos.Mac`) and the words of its grammar; `spacing`, `radius`, `opening-height` are `U32`, `min` and `max` `I64`; `choices` a `List(Str)`; `submit` and `indeterminate` take no value (word `""`) |
| Tag entries | `align` on `vstack` and `form`: `Mac.HorizontalAlign`; on `hstack` and `row`: `Mac.VerticalAlign`. `bezel` on `button`: `Mac.Bezel`; on `text-field`: `Mac.FieldBezel`. M19: `horizontal` and `vertical` on `overlay`: `Mac.HorizontalAlign`, `Mac.OverlayVertical` |
| `secure`, `autofill` | on `text-field`: `secure` with no value is an `NSSecureTextField`; `secure={Bool}` is a word `true` or `false`, and the host swaps the field's kind (`platforms/macos/host/Fields.swift`). `autofill` is `Mac.autofill_word` of a `Mac.Autofill` and sets the field's `contentType`. Golden `tests/boink/target_macos_controls` |
| `switch`, `stepper`, `step` | `switch` is an `NSSwitch` beside its `title` (`change`, `bind:checked`); `stepper` an `NSStepper` with `min`, `max`, `step` (`I64`) and `wraps` (`input`, `bind:value` of a number type); a `slider` with a `step` takes only the values `min`, `min` + `step`, ... (`platforms/macos/host/Choices.swift`). Golden `tests/boink/target_macos_controls` |
| `shadow`, `material`, `gradient`, `border` sides, `FillAtMost` | on `box`, typed by `Mac.shadow_word`, `Mac.material_word`, `Mac.gradient_word` and `Mac.border_word` (`sides:`); `width` and `height` take `FillAtMost(n)` (`fill-at-most:n`). `platforms/macos/host/Looks.swift`. Golden `tests/boink/target_macos_looks` |
| `tint`, `design`, `face` | `tint` (`Mac.color_word`) on `button`, `link`, `checkbox`, `radio`, `slider`, `segmented`, `meter`; `design` (`Mac.design_word`, with `rounded` and `serif`) and `face` (`Mac.face_word`: `system`, `packaged:NAME`) on `text`, `text-field`, `text-area`, `button`, `link`. `platforms/macos/host/Looks.swift`; `Assets.swift` registers `assets/fonts/`. Golden `tests/boink/target_macos_looks` |
| `radio`, `group` | `radio` is a radio `NSButton` titled by its text. `bind:group` is html's (16.9): on `radio` it writes the `value`, on `checkbox` it adds or drops it from a `List`. `vstack` and `hstack` take `aria-label`, which makes them a group to VoiceOver |
| `token-field`, `editable-text`, `selection` | `token-field` is an `NSTokenField`; its `value` is one token a line (`Mac.choices_word`), and `change` sends them (`platforms/macos/host/TokenInput.swift`). `editable-text` is a label that becomes a field and sends `change` once on commit (`EditableText.swift`). `selection` on `text-field` and `text-area` is `Mac.selection_word` of an `Input.TextSelection`; `selectionchange` is `Mac.text_selection` (`Selection.swift`). Golden `tests/boink/target_macos_controls` |
| `search-field`, `combo-box` | `search-field` is an `NSSearchField`; Return sends its own `submit`, not its form's. `combo-box` is an `NSComboBox` with `completes` and `choices` (`Mac.choices_word`); a pick sends `input` then `change`. Both bind `value` (`platforms/macos/host/Fields.swift`) |
| `link`, `meter`, `spinner` | `link` is a borderless `NSButton`; an `href` from `/` is a router push after its `click`, another one opens with the system. `meter` is an `NSLevelIndicator` with html's `min`, `max`, `value`, `low`, `high`, `optimum` (`F64` on `meter`, tag entries), `kind` (`Mac.meter_kind_word`) and `editable` (`change`). `progress spinner` is the spinning style (`platforms/macos/host/Groups.swift`). Golden `tests/boink/target_macos_controls` |
| `group-box`, `disclosure` | `group-box` is an `NSBox` with a `title` and `padding` around one child. `disclosure` is a disclosure `NSButton` with its `title` and one child, hidden (and mounted) while closed; a click sends `toggle`, and `bind:open` binds a `Bool` (`platforms/macos/host/Groups.swift`) |
| `list`, `column` (MC-S18) | a `list` with `column` children is a table with a header; a row's children are its cells, in column order. `column` has `title`, `width` (`Mac.length_word`: `fixed:n` is the opening width, the others share the room), `text-align`, `sortable` and `resizable` (`Bool`), `tooltip`, `id` (the autosave key); it has no view. On `list`: `sort` (`Mac.sort_state_word` of a `Mac.SortState`: `none`, `asc:N`, `desc:N`), `autosave` (text), event `sort` (`Mac.sort_event`, an `Input.SortEvent`, the column's place in the template). `nest`: `column` goes in `list` with `first`; `lazy.beside` lets the columns be beside a lazy each. `onclick` on a `column` is VALUE EVENT (`platforms/macos/host/Tables.swift`). Goldens `tests/boink/target_macos_table`, `tests/boink/err_target_column_macos` |
| `list selection`, `row selected` (MC-S19) | `selection` on `list`: `Mac.list_selection_word` of a `Mac.Selection` (`none`, `single`, `multiple`). `selected` on `row`: `Bool`. Event `selectionchange` on `list` is `Mac.places` (an `Input.Places`, the places with a space between two), a tag entry over the text field's `Mac.text_selection`; `activate` on `row` is text (empty) (`platforms/macos/host/Lists.swift`). Golden `tests/boink/target_macos_table` |
| `outline`, `row depth branch open` (MC-S21) | `outline` is a table element (`table`) with `opening-height`, `aria-label`, `sort`, `autosave`, `selection` and the events `sort` and `selectionchange` of `list` (tag entries). On `row`: `depth` (`U32.to_str`), `branch` (`Bool`), `open` (the untagged `Bool` entry), and `bind:open` (event `toggle`, `Bool`). `column` goes in `list` or `outline` (`nest`). `reorder` on `outline` is REFUSED ATTRIBUTE in any form (`any_value`): an outline drop can go into a row, which `Input.Reorder` cannot say (`platforms/macos/host/Outline.swift`). Golden `tests/boink/target_macos_table` |
| `tiles` (MC-S22) | `tiles` is a table element (`table`): an `NSCollectionView` with a flow layout, each child `row` one tile. Attributes `opening-height`, `aria-label`, `selection` (as on `list`), `tile-width` and `tile-height` (`U32.to_str`, points), `spacing`; event `selectionchange` (`Mac.places`, a tag entry). `nest`: each child of `tiles` is a `row`. The `lazy` entry takes `tiles` as a parent too. `reorder` on `tiles` is REFUSED ATTRIBUTE in any form: no drag of tiles yet (`platforms/macos/host/Tiles.swift`). Golden `tests/boink/target_macos_table` |
| `list reorder` (MC-S20) | `reorder` on `list`: no value. Event `reorder` on `list` is `Mac.reorder_event` (an `Input.Reorder`: the places dragged with a space between two, a tab, the place before which they go) (`platforms/macos/host/Tables.swift`). Golden `tests/boink/target_macos_table` |
| `tabs`, `tab` | `tabs` is an `NSTabView`; `value` is the selected title (`change`, `bind:value`). A `tab` has a `title` and one child. The `nest` rules (section 30) keep `tab` a child of `tabs` and `tabs` to `tab` children (`platforms/macos/host/Groups.swift`). Golden `tests/boink/err_target_tab_parent_macos` |
| `date-picker`, `time-picker`, `color-picker` | `NSDatePicker` (`look` is `Mac.date_look_word`, `seconds`) and `NSColorWell` (`alpha`). The value is the web `input`'s text (`YYYY-MM-DD`, `HH:MM[:SS]`, `#rrggbb[aa]`); `min` and `max` of the date and time pickers are tag entries of `Str`. They send `change` and bind `value` (`platforms/macos/host/Pickers.swift`) |
| `window` (MS-W1) | `size`, `min-size`, `max-size`: `Mac.size_word` of a `Mac.Size`; `position`: `Mac.window_position_word`; `title-bar`: `Mac.title_bar_word`; `state`: `Mac.window_state_word`; `resizable`, `visible`, `edited`: `Bool`. `title`, `subtitle` and `remember` are text. Events `close` (`Mac.close_reason`, `Mac.CloseReason`), `activate` (`Bool`), `state` (`Mac.window_state`, `Mac.WindowState`). `width`, `height` and `squeeze` on it are REFUSED ATTRIBUTE in any form (`any_value`). It goes only at the root (`nest`); several windows at the root go in the implicit `app` element (`roots`, 32) |
| Drawing (M19) | `scene` is `Mac.scene_word` of a `List(Mac.Mark)` (upstream's marks, one a line), `space` `Mac.space_word`, `pacing` `Mac.pacing_word`, `trail` `Mac.trail_word`, `background` `Mac.color_word`, `reset` `U64`, `shader-params` `Mac.params_word` of `List((Str, Mac.Number))`; `shader-warp` and `shader-composite` are text (upstream's one `shader` prop is three attributes here). Golden `tests/boink/target_macos_surface` |
| Shaders | `shader-warp`, `shader-composite` and `shader-params` are in the schema, but the host draws with Core Graphics and reports `Fallback`. The Metal renderer of upstream stays out by decision (design 0010). Custom pixel work uses `gpu-surface` |
| `flow`, `grid` | lines that wrap, and equal columns: `spacing`, `line-spacing`, `align`, `padding`, `columns` (`Mac.columns_word`: `fixed:n`, `at-least:n`). `platforms/macos/host/Layouts.swift` |
| `form-grid`, `form-row` | an `NSGridView`: `spacing` and `padding` as on a stack. A `form-row` has no view, goes only in a `form-grid` (`nest`), and `width`, `height`, `squeeze` and `tooltip` on it are REFUSED ATTRIBUTE. `platforms/macos/host/Layouts.swift` |

Not typed: `value` (a live value, or the text of a `progress` value), `title`, `placeholder`, `symbol`, `asset`, `src`, `aria-label`: text.

`src` (design 0010, MC-S17) is on `asset-image`: a `file://` URL of `file_url!`, for a picked, pasted or opened file. It wins over `asset`. `platforms/macos/host/Assets.swift` reads it off the main thread; a URL that is not `file://`, or a file that is no image, shows nothing and writes one log line. In a view: `Mac.src` and `Mac.src_of`. Golden `tests/boink/target_macos_files`; spec `examples/macos/file_inspector/specs/preview.scm`.

`aria-label` (AX4) is the accessible name, static or with a hole (kind 11), on `text-field`, `text-area`, `slider`, `dropdown`, `segmented`, `asset-image`, `surface`, `image`, `progress`, `list`, `button`, `checkbox` and `file-button`: `<slider min={0} max={100} bind:value={gain} aria-label={channel} />`. In a view: `Mac.aria_label("Name")` and `Mac.aria_label_of(|m| m.channel)` (`file-button` has no builder). The host sets it as the accessibility label of the view and of its cell (of the `NSTextView` of a `text-area`, of the `NSTableView` of a `list`). As on web and Blitz, it wins over the element's own name: a button's text, a checkbox's `title`, an `image`'s SF Symbol name (`<image symbol="star.fill" aria-label="Favorite" />` is "Favorite"). An empty name, or a removed attribute, is no name: an `image` is then named by its symbol, an `asset-image` is decorative. A `placeholder` is a hint, not a name. Example: `examples/macos/names`.

### 21.5 Schema format additions

| Field | Type | Default | Meaning |
|---|---|---|---|
| `Typed.tag` | text | `""` | the element of the entry; empty: any element. An entry for the tag wins over the entry with no tag, as in `bind` (16). `typedOf(tag, name)` |
| `Element.table` | bool | false | a table element: the table rule (21.3) |

Compile errors (`resolve`): two typed entries with one name and one tag; in a closed schema, a tagged entry whose name is not an attribute of its tag, or whose tag is not an element; an entry with no tag whose name is not in `attributes` or in an element's `attrs` (before T11: not in `attributes`).

### 21.6 Gates

Worktree on master `c4a1137`; each job in a 16 GB, 600 s scope.

| Gate | Result |
|---|---|
| `roc test packages/macos/main.roc` | 40 of 40 pass: the 10 of `Mac.roc` (5 ported, 5 new) and those of `packages/core`. A first run found a wrong expected text in a new `expect` (`cmd+shift+z`; the order is `shift+cmd+z`), fixed |
| `tests/boink/target_macos` (`run.sh`) | pass: `Gallery.roc` and `Gallery.roc.map` with `--target=macos` and with the platform line of `platforms/macos`; explain; `roc check` (on the web platform, 21.8 point 1) |
| `tests/boink/err_target_item_roots` (`run.sh`) | pass. With the boink of master it fails (`Roots.boink` gives `ONE ROOT` of the html target, `Block.boink` compiles) |
| Unit tests | `zig/boink` `zig build test` and `zig build boink-lsp-test` pass, with the new tests: schema "macos (T11)", "typed entries by tag win over the entry with no tag"; gen "targets (T11)"; lsp "the words of a typed attribute by element (T11)" |
| `zig build boink-test` | pass (on `4ad54f9` and again after the move to `c4a1137`) |
| Byte identity | gen (`.roc`, `.roc.map`), emit, explain and explain `--json`, with their messages and exit status, of the 77 tracked `.boink` files of master: the boink of master and the T11 boink give the same bytes for all 77. So no HTML or DVUI golden changes |
| `scripts/perf-record.sh sizes` | pass: every size equals the record of `c4a1137` |
| `scripts/blitz.sh` `specs_app` tool (`tests/blitz/dev/specs.zig` with `markup.zig` and the 4 schema modules) | builds |
| `scripts/macos-upstream-check.sh` | pass (6 taken files) |

### 21.7 Mutants

Each mutant ran in a copy (`.tmp/t11/mutant.sh`): boink and its unit tests (`main.zig`, `lsp.zig`) and the two T11 cases (`target_macos` with a stub roc, so its gen, map and explain steps decide). Each in a 16 GB, 600 s scope.

| Mutant | Killed by |
|---|---|
| gen: the table rule off (`checkTableItem` not called) | boink unit, lsp unit, `err_target_item_roots` |
| schema: `typedOf` takes a tagged entry for any element | boink unit, lsp unit, `target_macos` |
| schema: `typedOf` ignores the tag (the first entry of the name) | compile (the unused tag; in effect the same as the row above) |
| macos: `list` without `.table = true` | boink unit, lsp unit, `err_target_item_roots` |
| macos: `keys` without its encoder | boink unit, lsp unit, `target_macos` |
| lsp: the word completion without the tag | lsp unit |
| macos: wrong platform directory (`platforms/mac`) | boink unit, lsp unit, `err_target_item_roots`, `target_macos` |

### 21.8 Open points

| # | Point | For |
|---|---|---|
| 1 | Done (T12): `tests/boink/target_macos/app.roc` checks on `platforms/macos/main.roc` and exposes `ops`; before T12 it checked on the web platform | T12 |
| 2 | The host part of 21.2 (match before AppKit, the text entry rule) and of the `key` event is for the applier | T14 |
| 3 | A static `width`, `padding`, `color` or `keys` text is not checked (no word list fits the grammar), as 18.7 point 4 | if wanted |
| 4 | `tabs` (a segmented control above a switch of pages), `busy` and `submit_button` have no element of their own: in a template they are `segmented` with `{#if}`, `<progress indeterminate>` and `<button submit role="default">`. `Mac.roc` has `busy` and `submit_button` as builders | if an example needs it |
| 5 | The lazy list is in the schema (section 22); gen reads it | WN2 |
| 6 | The language server uses the HTML schema; its word completion by tag works with the macOS schema (unit test) | T9 |

## 22. The lazy list: schema field `lazy` (WN2, 2026-12-16)

The template form `{#each xs as x (x.id) lazy}` (the template form of `Lift.each_lazy`). The host mounts only the rows in view and owns the window, so the schema holds only the place rule and the hover. The windowed list and its schema field `window` (LW2) are gone: `window=` is the error WINDOW GONE.

### 22.1 Schema field `lazy`

`lazy : ?Lazy`, default null. A schema with no entry makes `lazy` the error LAZY TARGET: boink never gives a lazy each (op 18) to a host that does not know the op. The entry is the frontend's own: an included schema cannot set it (a compile error in `resolve`, as `lowering`, 20.1). Core has none.

| Field | Type | Default | Meaning |
|---|---|---|---|
| `parents` | list of tags | empty (any) | the allowed parents of a lazy each |
| `only` | bool | false | the each is the only child of its parent (white space and `{@const}` aside) |
| `beside` | list of tags | empty | with `only`: the elements that can be children of the parent beside the each (macOS: `column`, MC-S18) |
| `within` | tag | `""` | a parent in `parents` other than this tag must be the only child of an element with this tag (DVUI: a `column` or `row` in a `scroll`) |
| `doc` | text | `""` | the language server hover of `lazy` |

### 22.2 The entries

| | html | blitz | macos | dvui | mobile, android | ios | core |
|---|---|---|---|---|---|---|---|
| entry | yes | the html entry | yes | yes | yes | none | none |
| `parents` | any | any | `list` | `scroll`, `column`, `row` | `list` | | |
| `only` | no | no | yes | no | yes | | |
| `beside` | | | `column` | | | | |
| `within` | | | | `scroll` | | | |

The `ios` target drops the entry of `mobile` (`schema.zig`): the SwiftUI host has no LAZY hook yet.

### 22.3 Compile errors (`resolve`, `lazyError`)

| Check | Message |
|---|---|
| no `doc` | a `lazy` needs `doc` (the hover of `lazy`) |
| an empty `parents` name | an empty name in the `parents` of `lazy` |
| `within` with no `parents` | the `within` of `lazy` needs `parents` |
| `beside` with no `only` | the `beside` of `lazy` needs `only` |
| a closed schema: a `parents` tag, the `within` tag or a `beside` tag is not an element | the lazy parent `T` is not an element; the `within` element `T` of `lazy` is not an element; the `beside` element `T` of `lazy` is not an element |

### 22.4 What gen reads

gen reads the entry for `{#each xs as x (x.id) lazy}` (docs/TEMPLATES_DESIGN.md 5.13). There is no target name in the lowering. The lowering is the same for every target: `EachBy` kind 3 (op 18).

| Field | Use |
|---|---|
| no entry | `LAZY TARGET` at the word `lazy` |
| `parents` | `LAZY PLACE` when the parent of the each is not in it, or the each is at the root of the template |
| `only` | `LAZY PLACE` when the each has a sibling that is not an element of `beside` |
| `within` | a `column` or `row` parent needs to be the only child of the `within` element, else `LAZY PLACE` |
| `doc` | the language server hover of `lazy` |

| Part | Rule |
|---|---|
| Options | `lazy={{ initial, overscan, stripe }}`: whole numbers, each optional, each at most once (`LAZY OPTION`). The `on_range` field of the L3 type is not an option of the template (`onrange=`) |
| Paged (MC-S23) | `count` and `offset`: Roc expressions that the keys and header holes read (`Lift.lazy_paged_keys`, `lazy_paged_header`); `placeholder`: a constant name, the item accessor's value past the page. `count` needs `placeholder`; not with `keep_if` or an index; no stored mark (`LAZY OPTION`) |
| `onrange=` | a handler with `r : Lazy.Shown`; only with `lazy` (`EACH`); its write set must fit the op (`LAZY HANDLER`) |
| `window=` | `WINDOW GONE` at the word, with the text that tells to write `lazy` |

Tests: the unit tests "the lazy entries (WN2, WN4)" and "the lazy checks (WN2), one bad entry each" of `schema.zig`, the gen unit tests of the lowering and of the errors, the goldens `lazy*`, `target_macos_lazy`, `target_dvui_lazy`, `err_lazy_*` and `err_window_gone`.

## 23. Handler modifiers: schema fields `handler_mods` and `handler_mods_doc` (JF4, 2026-12-03)

`onclick|prevent={...}` and `onclick|stop={...}` (user decision 2026-11-30). A handler takes at most one mode word (`|shape` or `|full`) and each of `|prevent` and `|stop` once, in any order.

### 23.1 The bits

| Layer | prevent | stop | Writer |
|---|---|---|---|
| `On(Str, U16, h)` mode | bit 32 | bit 64 | gen.zig `hrefEvent` |
| Op `n` of codes 20 to 27 | bit 4 | bit 8 | gen.zig `handlerSpec`; `Template.lower_attr` (mode / 8) |
| Component | the `modes` of the binds a handler writes mask the write modes only: a handler with a modifier gets `U8.bitwise_or(U8.bitwise_and(MODE, boink_props.x.modes), FLAGS)` in place of `boink_on(...)` | same | gen.zig `hrefEvent` |

A handler with no modifier gives the same Roc as before. The pointer modifiers of 23.6 use the next bits.

### 23.2 Schema fields

| Field | Type | Default | Meaning |
|---|---|---|---|
| `handler_mods` | list of words | empty | the handler modifiers that the target's hosts honor (`prevent`, `stop`) |
| `handler_mods_doc` | list of `{ name, doc }` | empty | the reason in the MODIFIER message when the target refuses that modifier (no period). A modifier with no entry gets "its host has no prevent or stop" |

| `handler_mods_on` | list of `{ name, on, doc }` | empty | the events a modifier is allowed on, for a modifier that is not for every handler (`capture` and `lock`: `pointerdown` only; macOS `prevent`: `wheel` and `contextmenu` only). On another event the modifier is the error MODIFIER, and `doc` (when given) is its reason |

All three are the frontend's own: an included schema cannot set them (a compile error in `resolve`, as `lazy`, 22.1).

| Target | `handler_mods` | `handler_mods_doc` |
|---|---|---|
| html, blitz | `prevent`, `stop`, `capture`, `lock` (23.5, 23.6) | none |
| dvui | `capture`, `lock` (EV5: the pointer modifiers only) | `prevent`: its host sends an event to one handler and has no default action to prevent; `stop`: its host sends an event to one handler only |
| macos | `stop` (JF4m, user decision 2026-12-04), `prevent` on `wheel` and `contextmenu` only (the host's event monitor takes the event), `capture`, `lock`: its host sends an event to the nearest node with a handler only (Host.swift `dispatch`), so the event already stops there. The engine reads the flag (`n` 8) into `Handler.stop`, and the macOS adapter does not send it; no host code changes | `prevent`: its controls do their action before the event gets to the handler, so there is no default action to prevent. Refused for good |

### 23.3 MODIFIER messages

All are `MODIFIER` (gen.zig `checkMod`). The word checks come before the subscription and target checks, so `onclick|prevnt` on dvui is "Unknown modifier".

| Case | Position | Message |
|---|---|---|
| Unknown word on a handler (`onclick\|prevnt`) | its bar | Unknown modifier `\|prevnt`: the modifiers of a handler are `\|shape`, `\|full`, `\|prevent` and `\|stop`. Did you mean `\|prevent`? |
| Two mode words (`onclick\|shape\|full`) | the second bar | `onclick\|shape\|full`: a handler takes one mode modifier, `\|shape` or `\|full`. |
| A word twice (`onclick\|stop\|stop`) | the second bar | `onclick\|stop\|stop`: `\|stop` is written twice. |
| `\|prevent` or `\|stop` not on a handler (`class:x\|prevent`) | the name | Only a handler (`on...`) takes `\|prevent`. |
| `\|shape` or `\|full` not on a handler | the name | Only a handler (`on...`) takes a mode modifier. |
| The `on` of a subscription (`<boink:window ... on\|prevent=...>`) | the bar | `on\|prevent`: the handler of a subscription takes no `\|prevent` or `\|stop`. For a key, `Html.keyboard` has its own `prevent`. |
| The target refuses (`onclick\|prevent` on dvui) | the bar | `onclick\|prevent`: the dvui target cannot honor `\|prevent`: its host sends an event to one handler and has no default action to prevent. Remove `\|prevent`. |
| `\|quiet` | its bar | QUIET IS GONE (unchanged) |

### 23.4 Tests

| Test | Kind |
|---|---|
| gen.zig "handler modifiers (JF4)" | the messages above on html, dvui and macos; accepted on html: `boink_on("click", 32, ...)`, `n: 4`, `n: 8`, `n: 12`, the explain text, a handler with a `Ctx` (`boink_on_with("click", 96, ...)`, `n: 12`, `j: 1`), and a component with an await part; accepted on macos: `\|stop` and `\|shape\|stop` give `boink_on("click", 64, ...)`, `boink_on("click", 68, ...)` and `n: 8` |
| gen.zig "modifier checks moved from the parser (D1)" | the new "Unknown modifier" text |
| tests/boink/err_handler_mod | messages.txt, html: two mode words |
| tests/boink/err_target_mod_dvui | run.sh: the dvui refusal of `\|stop` |
| compile_html_test.zig "a handler prevents (stops) ..." | the engine ORs `n` 4 and 8 over the acts of one event; `Handler.wire` |
| tests/parity/specs/mods_*.scm | web and Blitz, one verdict each: a plain element, a component, a handler with a `Ctx`, a link, `\|prevent\|stop` together, `\|prevent` around a checkbox, `\|stop` beside a `bind:value`; the mutants of 23.5 |
| tests/boink/err_target_mod_macos | run.sh: the macos refusal of `\|prevent` (mod.txt); a macos template with `onclick\|stop` compiles to Stop.roc |

### 23.5 The engine and the hosts (html)

The engine (hostlib/engine/compile.zig) gives `Handler` two booleans, `prevent` and `stop`: an act of the event has `n` bit 4 (`PREVENT_N`) or 8 (`STOP_N`); they are ORed over the acts of one event, as one element's handlers of one event are one handler. The wire is the handler word of the ON op (`Handler.wire`): the handler index in bits 0 to 26 (`WIRE_INDEX`), `|lock` in bit 27, a samples reader in bit 28, `|capture` in bit 29, `|prevent` in bit 30 (`WIRE_PREVENT`), `|stop` in bit 31 (`WIRE_STOP`); no new op (the mask of the index is `0x07ffffff`). Only the web host (platforms/web/host/host.zig) and the Blitz engine adapter (platforms/blitz/engine/engine.zig) send them (bits 27 to 29 only with `Options.pointer`); the DVUI and macOS adapters send the index alone and read the pointer bits from the mode of the handler record (23.6). The ops lists in platforms/web/host/ops.zig, platforms/blitz/engine/ops.zig and runtime.js say so.

| Host | `\|prevent` | `\|stop` | Mutant (killed by `mods_plain.scm`) |
|---|---|---|---|
| web (`runtime.js` `handle`) | the flags of the handlers on the path are ORed; then `preventDefault` before the handlers run | no handler above the element of a `\|stop` handler runs (the runtime's delegated walk up the path is the bubbling; it goes on only to find a leaving block; the root listener does not call `stopPropagation`, so subscriptions still get the event) | `spec-web.sh` served mutants: the `preventDefault` call removed (at `expect-text`, the checkbox's `change`), the stop test removed (at `expect-text`, the handler around) |
| Blitz (`router.rs` `Router::record`) | `EventState::prevent_default`, while the driver runs: Blitz runs a click's toggle, link and submit after the handlers, when not canceled | the chain ends after that listener's node (also `ui::element_event` and `opdom` `handlers_for`) | `spec-driver.sh` host mutants `modifier-prevent-dropped`, `modifier-stop-dropped` |

### 23.6 The pointer modifiers (EV1, EV2, EV3)

`|capture` and `|lock` are on `onpointerdown` only (`handler_mods_on`). A handler that reads `e.samples` or `e.predicted` (`Html.on_pointer_samples`, `on_pointer_down({ samples: Bool.True, ... }, k)`) is a samples reader: it gets the moves of a frame, other handlers get one move.

| Layer | `\|capture` | samples reader | `\|lock` |
|---|---|---|---|
| `On(Str, U16, h)` mode | bit 128 | bit 256 | bit 512 |
| Op `n` of codes 20 to 27 (`CAPTURE_N`, `SAMPLES_N`, `LOCK_N`) | bit 16 | bit 32 | bit 64 |
| Wire: handler word of the ON op (`WIRE_CAPTURE`, `WIRE_SAMPLES`, `WIRE_LOCK`) | bit 29 | bit 28 | bit 27 |

| Part | What |
|---|---|
| The port | The wire of the events and of the commands `ctx.release_pointer!` (call kind 13) and `ctx.unlock_pointer!()` (kind 14) goes through the port `boink.pointer`. On the web, `runtime.js` loads the add-on `pointer.js` at the first handler that needs it (`withPointer`); the platform's `main.roc` sends kinds 13 and 14 to `Host.port!("boink.pointer", ...)` |
| The root | `|capture` sets the style `touch-action: none` (the attribute `data-boink-pointer`) unless the page's CSS sets `touch-action` |
| macOS | The `HANDLER` record's mode carries the bits (`|prevent` 32, `|stop` 64, `|capture` 128, samples 256, `|lock` 512), read by `Pointer.swift` |
| DVUI | The walk reads the mode bits of its handler record |

## 24. Markup checks of the html schema

The html schema holds the data of boink's checks of HTML markup. DVUI and macOS do not set these fields, so they get none of the checks. Each field is the frontend's own: an included schema cannot set it (a compile error in `resolve`, as `lazy`, 22.1).

### 24.1 `hole_free` (HE1)

| Field | Type | Default | Meaning |
|---|---|---|---|
| `hole_free` | list of `{ tag, why, hint }` | empty | elements whose content takes no hole. `why`: `detached` (the content is not in the document: `template`) or `text` (the HTML parser reads the content as text: `noscript`, `iframe`, `xmp`, `noembed`, `noframes`). `hint`: a sentence after the message |

A hole in the content, at any depth, is the error INERT HOLE (docs/TEMPLATES_DESIGN.md 7): gen.zig `checkHoleFree` runs after `checkMods`, reports every such hole, then stops the compile. The element's own attributes can be holes. Text holes in `textarea` and `title` work in all four hosts (XS1), so these elements are not in the list.

### 24.2 `script_urls` (JU1)

| Field | Type | Default | Meaning |
|---|---|---|---|
| `script_urls` | `keep` or `refuse` | `keep` | `refuse`: a literal attribute value that `refuses(name, value)` of `hostlib/urls.zig` refuses is the error SCRIPT URL (docs/TEMPLATES_DESIGN.md 7) |

The rule has one source: boink imports `hostlib/urls.zig` (std only) as the module `urls` (build.zig `addSchemas`). runtime.js, View.roc and urls.zig keep their own lists, and the table `hostlib/test/urls.txt` keeps them equal; the boink test "SCRIPT URL (JU1)" in gen.zig reads the same table. gen.zig `checkScriptUrls` runs after `checkHoleFree`, reports every such attribute, then stops the compile.

### 24.3 `content` (MW1)

| Field | Type | Meaning |
|---|---|---|
| `table` | list of `{ parent, kids }` | the children that a table element keeps; text and other elements are TABLE CONTENT |
| `parts` | list of `{ tag, parents }` | a table part outside its parents is TABLE PART |
| `nesting` | list of `{ rule, tags, in, stop, stop_special, pass, stop_at_tags, direct }` | an element of `tags` with an ancestor of `in` is IMPLIED END, NESTED ELEMENT or FOREIGN CONTENT (`rule`). The walk up starts at the parent and stops, with no warning, at a tag of `stop`, at a `special` element not in `pass` when `stop_special`, at a tag of `tags` when `stop_at_tags`, or after the parent when `direct` |
| `special` | list of tags | the HTML parser's special elements (HTML 13.2.4.3) |
| `foreign`, `integration` | lists of tags | `svg` and `math`, and the HTML integration points in them: an element is foreign when it is `svg` or `math`, or its parent is foreign and not an integration point |
| `ignored` | list of tags | IGNORED ELEMENT |
| `text_only` | list of tags | RCDATA and RAWTEXT elements: TEXT ELEMENT (HTML elements only) |
| `rest_is_text` | list of tags | `plaintext`: TEXT ELEMENT |
| `newline` | list of tags | LEADING NEWLINE |
| `renamed` | list of `{ from, to }` | `image` to `img`: FOLDED NAME |

The check is `content.zig` `check`; main.zig runs it after `checkFocus` (warnings, `d.warn`), and lsp_analyze.zig `diagnoseUses` at the same point (severity 2), in the same order, so `messages.txt` holds for both.

### 24.4 `aria` (KT5)

| Field | Type | Meaning |
|---|---|---|
| `globals` | list of names | the global states and properties of WAI-ARIA 1.2, valid on every role (with the deprecated `aria-dropeffect` and `aria-grabbed`) |
| `unchecked` | list of names | known names that no role check covers (ARIA 1.3 drafts: `aria-description`) |
| `refs` | list of names | the id references: each word of a static value is checked against the template's ids |
| `abstract` | list of roles | the abstract roles: UNKNOWN ROLE |
| `modules` | list of prefixes | roles of other modules (`doc-`, `graphics-`), not checked |
| `roles` | list of `{ name, attrs, prohibited }` | each concrete role: its own and inherited states and properties besides the globals, and the ones it prohibits |

The check is `aria.zig` `check`; main.zig runs it after the content check (24.3), and lsp_analyze.zig at the same point.

## 25. Typed events and key values: schema fields `event_values` and `key_values` (KE1)

The html schema types the parameter of a key handler. In `onkeydown` and `onkeyup` the parameter is an `Html.KeyEvent`, not the event text:

```html
<input onkeydown={|e| if e.key == "s" and e.mods == { ..Html.no_mods, primary: Bool.True } { saved = saved + 1 }} />
```

`Html.KeyEvent : { key : Str, code : Str, mods : Html.Mods, repeat : Bool }` and `Html.Mods : { primary : Bool, shift : Bool, alt : Bool, secondary : Bool }`. `Html.no_mods` has no modifier down, so `{ ..Html.no_mods, primary: Bool.True }` is exactly Primary. The hosts make the event with one key rule (docs/RECIPES.md, "Keyboard shortcuts").

### 25.1 `event_values`

| Field | Type | Meaning |
|---|---|---|
| `events` | list of event names | the element events that the entry types (`keydown`, `keyup`) |
| `value` | Roc expression with `{ev}` | the whole value from the event text (`Html.key_data({ev})`) |
| `tag`, `types` | element, list of static `type` texts | only on that element with one of those types (`input` of type `checkbox`, `radio`: a `Bool`, section 28); a row for the element wins over one for any element |
| `value_type` | Roc type | the type of the parameter (`Html.KeyEvent`): the language server shows it in hover and completion |
| `import` | Roc import line | the import that the generated module needs when the body reads the parameter (`import html.Html`) |
| `doc` | text | the meaning, for the language server |
| `fields` | list of `{ name, ty, check, subfields, doc }` | the record fields. `ty`: its type; `check`: string literals compared with the field are key values (25.2); `subfields`: `{ name, ty, doc }` of a record field (`mods`), for completion after `e.mods.` |

A handler that reads its parameter gets `e = Html.key_data(boink_ev)`: one decoder for every body (KE2). Subscriptions (`<boink:...>`) and `bind:` handlers are not typed by this field.

The parameter is a record, so a compare with a string is an error. `e == "Enter"`, `e != "Enter"`, `"Enter" == e` and a `match e` with string patterns give the error KEY EVENT with the rewrite: `` `e` is an `Html.KeyEvent`, not a `Str`: compare its key: `e.key == "Enter"`. ``

### 25.2 `key_values` and the key-name check

| Field | Type | Meaning |
|---|---|---|
| `key_values` | list of names | the named key values of the W3C Recommendation "UI Events KeyboardEvent key Values" of 22 April 2025 (https://www.w3.org/TR/2025/REC-uievents-key-20250422/): 284 names, `Unidentified` to `ZoomToggle` |

`scripts/gen-key-values.py PAGE` writes the field from a saved copy of that page. Run it by hand when W3C publishes a new version; the build does not run it.

In a key handler, a string literal compared with a field that has `check` (`e.key == "Entr"`, `"Entr" == e.key`, an arm of `match e.key`) that has more than one character must be a key value. Else boink gives the error KEY VALUE with the nearest name: `` `"Entr"` is not a key value; did you mean `"Enter"`? `` One character is not checked: it is the character that the key gives (`"s"`, `"&"`, `"ы"`). The families `F` and digits and `Soft` and digits pass (the list names `F1` to `F12` and `Soft1` to `Soft4`; higher numbers have the same form). `e.code` literals are not checked.

DVUI and macOS do not set these fields: their key events do not change.

## 26. The neutral group: schema field `group` (RT3)

| Field | Type | Default | Meaning |
|---|---|---|---|
| `group` | `{ tag, attrs }` | none | an element that holds siblings with no box of its own, with its literal attributes as markup: the root of the router template that the route scan writes (`Routes.boink`, docs/TEMPLATES_DESIGN.md 4.6), which holds the port `boink.nav`, the guard's effect and the root layout. html: `div` with `style="display: contents"`, so the app's CSS sees the root layout's element (a strict CSP needs the hash of that attribute: docs/RECIPES.md "CSP", which a boink test keeps equal to the real text); macOS: `vstack`; DVUI: `column` |

It is the frontend's own: an included schema cannot set it, and in a closed vocabulary `tag` is one of its elements (compile errors in `resolve`).

## 27. Forms: schema field `form` and the typed ARIA states (FM3)

A `bind:` whose path is `F.draft.<rest>`, where `F` is declared `Form(...)` (core `Form`: a model field, an item's field, a component's bindable prop; through snippet path arguments), is a form bind. boink wires it (`boink explain` lists each addition in a `form` row, and the language server's hover shows it):

| Addition | Where |
|---|---|
| The key: `<rest>`, with each `{#each}` item on the way replaced by `<list>.<each key>` (`rows.${r.id}.label`, written `Str.join_with(["rows", boink_str(r.id), "label"], ".")`) | every target with `form` |
| `F = F.edit(key)` in the bind's own act, after its write (FM2's one act) | every target with `form` |
| `F = F.touch(key)`: in the bind's act for a choice (`choice`), else on `blur`, merged into the element's own handler of that event (the touch first) | `choice`, `blur` |
| `aria-invalid={!F.issues(key).is_empty()}` (`invalid`), unless the element has it | `invalid` |
| `name="<key>"` (a hole for a key with an each key), unless given (`name`) | `name` |
| `novalidate` on each `<form>` (`container`) with form binds (`novalidate`), unless given | `container` |
| The native constraint attributes of the field's rules, from `F.hint(key)` (`constraints`), each only on the elements it means something on and unless the element has it: `required` (a flag) on inputs, `select`, `textarea`; `minlength`, `maxlength` (the empty text when the rule has none) on text inputs and `textarea`; `min`, `max`, `step` on number, range, date and time inputs | `constraints` |
| One task node per form in that container, keyed on `F.focus`: when it changes (not at the start, `focus` 0), `ctx.focus!(focus)` moves the focus to the first invalid field | `focus` |

| Field of `form` | Type | html | macOS |
|---|---|---|---|
| `choice` | `{ tag, types }` list | `select`; `input` of type `checkbox`, `radio`, `range` | `checkbox`, `dropdown`, `segmented`, `slider` |
| `blur` | event | `blur` | `blur`: the host sends it when a text field stops editing |
| `invalid` | attribute | `aria-invalid` | `invalid` (the `AXInvalid` flag and the error ring) |
| `name` | attribute | `name` | none |
| `container`, `novalidate` | element, flag | `form`, `novalidate` | `form`, none |
| `focus` | selector | `[aria-invalid="true"]` | `[invalid]` |
| `button` | element | `button` (BUTTON TYPE, RESET) | none |
| `constraints` | `{ attr, flag, value, on }` list (`value` is Roc over `{hint}`, the `Form.Hint` of the key; `on` is `{ tag, types }`, `""` in `types` meaning no `type`) | `required`, `minlength`, `maxlength`, `min`, `max`, `step` | `maxlength` on `text-field` |

A rule with no bound gives an attribute with the empty text (`maxlength=""` has no effect in a browser), so the markup has the same attributes whatever the rules say. Which constraints a host honors:

| Host | Honors |
|---|---|
| Web | all of them (the browser's constraint validation; the form is `novalidate`, so only the attributes and the pseudo-classes work, never a bubble) |
| Blitz | `required` on text fields, `textarea`, checkbox and radio. The others are in the markup and not checked |
| macOS | `maxlength` of a `text-field`, as the limit of the typing |

It is the frontend's own: an included schema cannot set it. DVUI has no entry: a DVUI template calls `touch` and `edit` itself, as an L3 view does.

The checks (each with an error or warning golden in `tests/boink/`):

| Check | When |
|---|---|
| FORM PATH (error) | A literal path in `F.issues("p")`, `F.hint("p")`, `F.touch("p")`, `F.edit("p")`, `Form.issues(F, "p")` (and `hint`, `touch`, `edit`) or `Form.check_later!(w, io, spec, "p")` in a `ctx.at(F)` task that is not a key, or a group above a key, of a form bind of `F` (`*` matches an each key; `""` is the whole form) |
| BUTTON TYPE (error) | A `<button>` with no `type` in a `<form>` with form binds: it would submit the form |
| RESET (error) | `type="reset"` in such a form: the browser resets the fields without input events |
| FORM STATE (warning) | Nothing in the template reads `F.state`: a failed submit would show nothing |
| DUPLICATE (warning) | An element's own handler calls `F.edit(key)`, or `F.touch(key)` where boink touches it (the blur handler, or any handler of a choice), with the element's own key |

The typed ARIA states (schema field `typed`, entries with `static = false`): `aria-invalid`, `aria-busy`, `aria-disabled`, `aria-required`, `aria-expanded` and `aria-pressed` take a `Bool` in braces (`"true"` or `"false"` on the wire). Static text, even `"false"`, is the error TYPED ATTRIBUTE, which names `{Bool.False}`; a `Str` hole is a type error of `roc check` at its line.

## 28. Typed binds: schema fields `types`, `import` and `options` of a bind row (FM10)

One rule for every app, in forms and outside them: **a `bind:` binds the type of the field it names, and the field must hold every value its input can produce.** boink reads the field's declared type (the Model and the script's aliases, an `{#each}` item's type) and picks the row of that kind of type. A path whose type boink cannot read (no declared type, a type variable) takes the rows without `types`, which bind text as before.

| Input (html) | It can produce | Field type | Hole (model to screen) | Handler (screen to model) |
|---|---|---|---|---|
| checkbox, `bind:checked` | on or off | `Bool` | `checked` | `{ev} == "true"` |
| text, search, email, `textarea`, ... | any text | `Str`, or `Bind.Entry(t)` | the text; `Bind.entry_text(p)` | the text; `Bind.entry(ev)` |
| `type="number"` | "", a number, or bad text that the browser hides | `Bind.Entry(n)`, `n` a number type | `Bind.entry_text(p)` | `Bind.entry(ev)`; the web runtime's bad-input marker gives `Err(Bad(""))` |
| date, time, datetime-local, month, week | "" or an ISO value | `Bind.Entry(t)`, `t` with ISO `from_str` and `to_str` (valid's `Date`, `Time`) | as above | as above |
| `type="range"` | always a number | `U8` to `I128`, `F32`, `F64`, `Dec` | `p.to_str()` | `Bind.value(ev, p)`: the old value stays on text the type does not read |
| `type="color"` | always `#rrggbb` | `Str`, or a type with `from_str` and `to_str` | `p.to_str()` | `Bind.value(ev, p)` |
| `select` | one of its options | the type of the options' `value={...}`: a tag union, a record, a number; `Str` for static texts | `Bind.option_key(options, p)` | `Bind.option(ev, options, p)` |
| `select multiple` | some of its options | `List(t)` of the options' type | each option `selected={p.contains(v)}` | `Bind.options(ev, options)`: the chosen ones in option order |
| radio group, checkbox group (`bind:group`) | one or some of the values | the values' type, `List` of it | as in 16.9 | as in 16.9 |

`Bind.Entry(t) : Try(t, [Empty, Bad(Str)])` (core `Bind`): `""` is `Err(Empty)`, text that `t.from_str` reads is `Ok(v)`, and other text is `Err(Bad(text))`, so what the user typed is kept and still shown. Outside a form a read is plain Roc (`qty ?? 1`), a write `qty = Ok(5)`. A form's check turns it into the plain value (valid's `Num`: `Required` for `Empty`, `Malformed` for `Bad`).

Options. A typed select's options are Roc values written in the template: `<option value={Pro}>`, `{#each tiers as t (t.name)}<option value={t.plan}>{t.name}</option>{/each}`. boink collects them in template order, through elements around them (`optgroup`) and `{#each}` blocks: `List.join([[Free, Pro], tiers.join_map(|boink_o0| [boink_o0.plan])])`. Each option's DOM value is its place in that list (`Bind.option_key(options, v)`), so the type needs only `is_eq`, not `from_str`. Static `value="free"` is the `Str` `"free"`. A `Str` select keeps its texts as DOM values (no place keys). The web runtime sends a `select multiple`'s chosen DOM values joined by `,`.

The fields of a row:

| Field | Default | Meaning | Comptime check |
|---|---|---|---|
| `Bind.read` | `""` | in place of `decode`: a `Try(_, [InvalidJson(Str)])` of `{ev}`. On `Err` the field keeps its value and the console has the reason (CE2) | none |
| `Bind.types` | `.{}` (any) | the kinds of field type the row is for: `str`, `bool`, `number` (`U8` to `I128`, `F32`, `F64`, `Dec`), `entry` (`Bind.Entry(t)`, `Checked.Entry(t)`, `Try(t, [Empty, Bad(Str)])`), `list`, `value` (any other type) | two rows with the same `name`, `tag` and `when` share no kind |
| `Bind.refuse` with `types` | | the error BIND TYPE, at the path; `{type}` is the declared type | as 16.9 |
| `Bind.import` | `""` | the import that `value` and `decode` need (`import core.Bind`) | none |
| `Bind.options` | `""` | the child elements whose `value`s are the field's values (`option`); `{options}` in `value` and `decode` is their list | `{options}` needs `options` |
| `Bind.option_value` | `""` | each option's DOM `value` (`{option}`: its value) | with `options`, has `{option}` and `{options}` |
| `Bind.option_prop`, `Bind.option_flag` | `""` | a flag hole on each option (`selected`), `{value}` the path; the row has no hole of its own (`hole` 0) | both or neither, with `options` |
| `Bind.when` with no `text` | | the attribute with any text, a flag attribute (`multiple`) | `text` needs `attr` |

The lookup (16.9) ranks a row for the tag first, then a row for the field's kind, then one with a `when`. The refused pairs (BIND TYPE names the fix in each message):

| Pair | Why | The fix |
|---|---|---|
| a number type on a text-entry input or `textarea` | the input can hold "" or text that is no number: the model would keep a stale value | `Bind.Entry(n)` |
| another type (`value`) on a text-entry input | the input can hold text that is not one | `Bind.Entry(t)`, or `Str` |
| `Str` on `type="number"` | the browser turns bad text into "", which a `Str` calls empty | `Bind.Entry(n)` |
| anything but a number type on `type="range"` | a duplicate of the typed form | a number type |
| `Str` or a plain type on a date or time input | a duplicate of the typed form | `Bind.Entry(Date)`, `Bind.Entry(Time)` |
| `List(t)` on a select without `multiple`; anything but a `List` on `select multiple` | it picks one; it picks any number | the option type; `List(t)` |
| an option of a typed select without `value`, or in a block other than an element or an `{#each}` (an `{#if}`, a snippet), or in an `{#each}` with an index | its place cannot be known | `value={...}`; the options in an `{#each}` |

Typed checkbox and radio events (`event_values` fields `tag` and `types`, section 25): on `<input type="checkbox">` and `<input type="radio">` the parameter of `onchange` and `oninput` is a `Bool`, whether the control is checked: `onchange={|on| todos = todos.map(|t| { ..t, done: on })}`. A row for the element (its `tag` and static `type`) wins over a row for any element. An `<input>` whose `type` is a hole keeps the event text.

Goldens: `tests/boink/bind_types` (each row on html, with TestHost expects), `err_bind_types`; gen.zig's test "typed binds" has every refused pair. macOS and DVUI (FM11, FM13) keep their rows until their hosts take typed sliders and `values`.

## 29. Title, leave and persist: schema fields `text`, `leave` and `persist` of a sub (RT10, RT11, ST8)

Three entries of the core schema (`packages/core/boink.zon`, `subs`) are elements that show nothing:

| Field | Type | Meaning |
|---|---|---|
| `text` | bool | `<boink:title>`: the argument is the text of the element, with holes. It has no handler and no attributes. The last one mounted in document order shows (`View.title`) |
| `leave` | bool | `<boink:leave when={Bool} holds={Path \| Query \| Fragment} />`: it lowers to a `Show` of a `Sub` whose argument is the level (`0`, `1`, `2`); no handler |
| `persist` | bool | `<boink:persist stored={key} bind:value={path} onproblem={\|p\| ...} />`: it lowers to `View.persist(key, <lens of the path>, <onproblem as a function of the problem and the model>)`. `value_type` is `Stored.Problem`, the type of `p`. The path has the type of the key's `Stored(a)`, any `a` that its codec carries (a record, a tag union, a list): it is not the `bind:value` of an input, so the typed-bind entries do not read it. No children |

`when` is a `Bool` expression, and `holds` is one of the three tags, written as it is (static). The errors:

| Error | When |
|---|---|
| LEAVE HOLDS | `holds` is not `Path`, `Query` or `Fragment` written as it is (a hole, a string, another word) |
| PERSIST | `<boink:persist>` has children, lacks `stored`, `bind:value` or `onproblem`, has another attribute, is in an `{#each}`, the content of a component use or a part of an `{#await}`; `stored` reads the model or a local name; `bind:value` is not a model path; `onproblem` takes a `Ctx` |
| SUBSCRIPTION | `when` is missing or is not an expression; another attribute on `<boink:leave>`; the kind on a target that refuses it (the message gives the `doc` of the refusing entry as the reason) |

A frontend refuses an included kind with an entry of its own in `subs` that has only a `kind` and a `doc`. The host counts the mounted guards of each level, so no Roc runs on a navigation ([docs/GUIDE.md](GUIDE.md) "Routing"). The web host is `router.js` with `runtime.js`; Blitz has its own count and the close dialog.

## 30. Nesting rules: schema field `nest`

A platform can say where its elements go. A template that breaks a rule is the boink error NESTING at the tag. The language server shows the same message. The macOS schema has rules for these: `window` is only a root, `tab` is a child of `tabs`, `tabs` holds only `tab`, `column` is a child of `list` before its rows, and the menu elements (`menu-bar`, `menu`, `menu-item`, `context-menu`, `menu-button`) say where they go and what they hold. `dialog` holds `text` and 1 to 3 `button`, and a `sheet` is not in a `sheet`.

```zig
.nest = .{
    .{ .tag = "menu-item", .parents = .{ "menu", "context-menu" }, .doc = "A menu item is a choice of a menu." },
    .{ .tag = "menu-bar", .kids = .{"menu"}, .doc = "A menu bar holds menus." },
    .{ .tag = "window", .parents = .{}, .doc = "A window is not a child of a view." },
    .{ .tag = "sheet", .not_within = .{ "sheet", "popover" }, .doc = "A sheet opens on a window." },
},
```

| Field | Meaning |
|---|---|
| `tag` | The element of the rule. One rule for each element |
| `parents` | The elements that `tag` can be a child of. Empty: only the root of the template. Not set: any place |
| `first` | The `tag` children of an element come before its other children (MC-S18: a `column` before the rows of a `list`). A `tag` child after another child (not white space, `{@const}` or a snippet) is NESTING: `` `<column>` after another child of `<list>`: DOC It goes before the other children. `` Needs `parents` |
| `not_within` | The elements that `tag` cannot be inside of, at any depth |
| `kids` | The elements that can be children of `tag`. Then `tag` takes no text and no text hole. Not set: any child |
| `count` | `.{ .tag, .min, .max }`: how many `tag` children the element takes. Out of range is the warning CHILD COUNT: more than `max` written, or fewer than `min` with no block or component in the element. The host checks the count at run time |
| `doc` | The reason, one sentence with its period. The message shows it, with the allowed elements |

A rule needs `doc` and at least one of `parents`, `not_within` and `kids`. In a closed schema, each name must be an element. The rules of an included schema apply too.

The check reads the template as follows.

| Part | Parent that the rules see |
|---|---|
| `{#if}`, `{#each}`, `{#key}`, `{#await}`, `{#match}` | The element around the block |
| `{@render}` of a snippet | The element around the render |
| The body of a snippet, at its definition | Not known |
| The root of a component file or of a route file | Not known |
| The root nodes of a component, at its use | The element around the use. The error is at the use |
| The content between the tags of a use | Not known. `not_within` still sees the elements around the use |
| `<boink:...>` nodes | Not checked |

A parent that is not known breaks no `parents` or `kids` rule. Only the root nodes of a component are checked at its use: a `not_within` rule does not see an element deeper in a component.

## 31. Shortcut attributes: schema fields `check` and `keys_form` of `typed` (MS-K1)

A `typed` entry with `check = .keys` makes its attribute one shortcut in the grammar of `zig/boink/src/shortcut.zig` ([Key syntax](../site/content/boink/keys.md)). The entry's `value` and `words` do not apply. The macOS `<menu-item keys>` has such an entry (`apple_word`). The tests of gen.zig add a test element `chord` in the `canonical` form.

| `keys_form` | Output for `Mod+Shift+K` | For |
|---|---|---|
| `canonical` (default) | `mod+shift+k` | a host that reads the grammar itself |
| `apple_word` | `shift+cmd+k` | the macOS host: the words of `Shortcuts.swift` and `Mac.key_word` |

`apple_word` rules:

| Topic | Rule |
|---|---|
| Modifiers | Order `ctrl`, `option`, `shift`, `cmd`. `mod` and `cmd` are `cmd`; `alt` is `option` |
| Keys with another word | `enter` is `return`, `backspace` is `delete`, `delete` is `forward-delete`, `page_up` is `page-up`, `page_down` is `page-down`, `bracket_left` is `bracket-left`, `bracket_right` is `bracket-right` |
| `insert` | A Mac keyboard has no such key: error `KEYS` |
| Words that the host does not read yet | `semicolon`, `quote`, `backquote`, `backslash`, `bracket-left`, `bracket-right`: `Shortcuts.swift` and `Mac.Key` do not have them. The host of the menu items must turn them into key equivalents |

The error `KEYS` is at the attribute:

| When |
|---|
| The text is not a shortcut: an unknown name, a repeated modifier, no key, two keys, `mod` with `ctrl` or `cmd` |
| The form has no word for the key |
| The text is a list (`mod+k, mod+p`) |
| The value is an expression or a text with holes |

`<boink:key>` does not use this field. Its errors stay under the title `SUBSCRIPTION`.

Three more fields of a `keys` entry (MS-M2, macOS `<menu-item keys>`):

| Field | Meaning |
|---|---|
| `reserved` | The shortcuts of the standard items of the host: `{ keys, owner, declared }`. An element with one of them is the error MENU KEY, because the standard item has the key first. `declared = true`: only while the template has an element whose `owner_attr` is `owner` (macOS Settings, `mod+comma`) |
| `owner_attr` | The attribute that names the standard item of the element (`standard`). An element whose `owner_attr` is the entry's `owner` may have its keys. A value in braces counts when it is one tag (`{HideOthers}` is `hide-others`); another expression is not checked |
| `shadowed_by` | An element that hears a key first (macOS `shortcut`). When it has the same shortcut in the same template, as a `List(Mac.Shortcut)` literal (`keys={[Cmd(N)]}`), the attribute gets the warning MENU KEY SHADOWED |
## 32. Several root nodes: schema field `roots`

A template has one root node, or one block (version 1). A frontend whose app holds several top-level elements says which ones in `roots`. Then a template can have several root nodes, when each element among them, seen through blocks, is one of `tags` or a `<boink:...>` node. boink lowers them as the children of one element `tag`, which has no view. A template cannot write `tag`: it is not an element of the schema.

```zig
.roots = .{ .tag = "app", .tags = .{"window"}, .doc = "Only top-level elements (windows) can be root nodes beside each other." },
```

| Field | Meaning |
|---|---|
| `tag` | The implicit element that holds the root nodes. It must not be an element of the schema |
| `tags` | The top-level elements. In a closed schema, each must be an element |
| `doc` | One sentence with its period, for the message |

| Template | Result |
|---|---|
| One root node | As before: no implicit element |
| Several root nodes, each a top-level element, a block of them or a `<boink:...>` node | One `tag` element with the root nodes as its children |
| Several root nodes and another element, text or a text hole among them | ONE ROOT at that node, with `doc` and the top-level elements that take any child (not those with a `kids` rule in `nest`) |
| A component or a route file with several root nodes | ONE ROOT, as before |

The macOS schema has `roots` with `tag` `app` and `tags` `window` and `menu-bar` (design 0010 mac-shell 3.7). A later step adds `status-item` and `dock-tile` to `tags`.

A `refused_attrs` entry with `any_value = true` refuses the attribute also with a hole value (`<window width={...}>`).
## 33. Browser forms: `|outside`, observers, status, match, path reads, media binds (WA-T2)

The compile side of `.tmp/design-0010/web-apis.md` 3.4, 3.6, 3.7 and 3.9. The web runtime runs them in its steps R2, R4 and R5.

### 30.1 Schema fields

| Field | Of | Meaning |
|---|---|---|
| `check = .media_query` | sub | The argument is a media query: not empty, with balanced parentheses. The browser checks the rest |
| `refused_words` | sub | Words of a `words` argument that the target refuses, each with its reason (`name`, `doc`). The error SUBSCRIPTION gives the reason and the target's words |
| `read` | sub | A path after `on\|` reads that part of the event: the `Try` of `{ev}` that decodes it (`Js.read({ev})`). Empty: no path reads |
| `read_import` | sub | The import that `read` needs |
| `no_read` | sub | With no `read`: why the target reads no part of the event. It is the reason of the error MODIFIER |
| `hole = 15` | bind row | A media hole. The host gives the value to its media code (`set(el, name, value)`), not to an attribute. A static render writes no attribute for it |

### 30.2 The forms

| Form | Lowers to | Targets |
|---|---|---|
| `onpointerdown\|outside={...}`, `onclick\|outside={...}` | The handler with mode bit 1024 in the view, `n` bit 128 in the op, bit 26 of the handler word (`Handler.wire`). With a handler of the same event without it on one element: MODIFIER | html, Blitz. DVUI, macOS and mobile: MODIFIER with the reason of `handler_mods_doc` |
| `onsize={\|s\| ...}` | `Html.size_data({ev})`, an `Input.Size` (CSS px, wire `WIDTH HEIGHT`) | html. Blitz, DVUI and mobile: UNKNOWN EVENT with the reason of `retired_events` |
| `onvisible={\|on\| ...}` | `{ev} == "true"`, a `Bool` | html. Blitz, DVUI and mobile: UNKNOWN EVENT with a reason |
| `onloadedmetadata={\|i\| ...}` | `Media.info({ev})`, a `Media.Info` (wire `DURATION\tWIDTH\tHEIGHT`) | html |
| `<boink:status of="online" on={\|on\| ...} />` | `Sub("status", "online", ...)`, a `Bool` | html: `online`, `visible`, `focused`. Blitz: `focused`, `visible`. DVUI: `focused`. macOS, mobile: refused |
| `<boink:region on={\|r\| ...} />` | `Sub("boink:core.Region", "", ...)`, a `Region` (`Region.of_text({ev})`). The kind is also the mark of the add-on `region.js` | html, macOS. Blitz: refused. DVUI, mobile: no entry |
| `<boink:paste on={\|p\| ...} />` | `Sub("paste", "", ...)`, a `Files.Pasted` (`Files.pasted({ev})`) | html, macOS. On the web paste.js listens. Blitz, DVUI, mobile: refused |
| `<boink:open on={\|got\| ...} />` | `Sub("open", "", ...)`, `Ctx.picked({ev})` | macOS. html, Blitz, DVUI, mobile: refused |
| `<boink:match query="(min-width: 40rem)" on={\|on\| ...} />` | `Sub("match", QUERY, ...)`, a `Bool` | html only |
| `<boink:media feature="pointer">` | as before, with more features | html: 9 features. Blitz: the first 2, the rest in `refused_words` |
| `<boink:window event="message" on\|data.text={\|t\| ...} />` | `Sub("window", "message\|data.text", ...)`; the handler decodes `Js.read(boink_ev)` to the type of its use | html. Blitz: MODIFIER with `no_read`. DVUI: MODIFIER |
| `bind:paused`, `bind:muted` (`Bool`); `bind:time`, `bind:volume`, `bind:rate` (a number) on `<audio>` and `<video>` | A hole of kind 15 with `Media.bind_text(...)`, and a handler on the event of the bind's name | html. Blitz: BIND (no media). Other schemas have no playback element |

`Media.bind_text` and `Media.info` hold the mark `boink:core.Media`, so a site with a media bind or an `onloadedmetadata` handler gets the add-on `media.js`.

### 30.3 The playback contract

`schema.zig` `media_binds` lists the five names. The test "media bind contract" checks each target: a schema with playback binds has each name once, with hole 15, the event of its name, and the decoder of its type (`{ev} == "true"` or `Bind.value({ev}, {value})`). A field of another type is the error BIND TYPE (`bind:time` of a `Str` field).

## 34. JS streams: `<boink:listen>`, schema field `stream` of a sub (JE-T1)

The compile side of `<boink:listen>` (`.tmp/design-0010/js-effects.md` 3.7). The web runtime runs the `js` subscription in its step JE-R2.

| Field | Of | Meaning |
|---|---|---|
| `stream` | sub | The tag takes `to={events}` (required), `args={value}` (default `{}`), `on` (required), `onfail` and `onend`. It has no children |
| `read` | sub with `stream` | The decode of an event text. `{to}` is the endpoint of `to`: `Js.Events.read_event({to}, {ev})` |
| `read_import` | sub with `stream` | The import that `read` needs |

| Part | Lowers to |
|---|---|
| The node | `Sub("js", Js.Events.sub_arg(to, args), On)`, keyed by that text: other `args` start the stream again |
| `on`, `onfail`, `onend` | One act: a `match` on `read`, with the arms `Value(v)`, `Stopped(Err(err))` and `Stopped(Ok(_))` |
| No `onfail` | The act has a `Ctx` and logs `Js.message(err)` with the file and line |

| Error | When |
|---|---|
| SUBSCRIPTION | No `to` or `on`, an attribute that the tag does not take, a `to` or `args` that is not in braces, children, a `to` that reads a value of the template |
| PLACE | `ctx.at` in `onfail` or `onend` |
| SUBSCRIPTION (refusal) | Blitz, DVUI, macOS, Android, iOS: `refused_subs`, "it runs JS effects, which only the web has" |
