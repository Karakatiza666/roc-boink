# T1 and T2: a DVUI counter as a `.boink` template

Probes T1 and T2 of `docs/TEMPLATE_TARGETS.md` section 5. Date 2026-11-25, base `cf2805b`. boink is built from that tree (`zig build boink --prefix .tmp/t12/zo`) and uses `schemam.current`, which is the HTML schema until T6. No file of boink, `packages/dvui`, `platforms/dvui`, `tests/dvui` or `examples/dvui` was changed. All builds and runs went through `flock .tmp/heavy.lock .tmp/run.sh` (16 GB cap). No job hit its cap.

Evidence labels: [measured] a command was run; [source: file:line] read in the code.

## 1. Files

| Path | What |
|---|---|
| `Counter.boink`, `app.roc` | T1: `window`, `column`, `label`, two `button onclick`, `checkbox bind:checked`; `view = Counter.view` |
| `twin/app.roc` | the same view with `Dvui.roc` (the size reference and the dump reference) |
| `counter.txt` | the scripted run (clicks, toggles, three `expect html` dumps, `expect law`) for both apps |
| `probes/input_bind/` | `<text_input bind:value={name} />` |
| `probes/input_value/` | `<text_input value={name} oninput={name = event} />` |
| `probes/pick/` | `<select selected={pick} onchange={pick = event}>` with two `option`s |
| `probes/typo/` | break 4: `<colum>`, `font_siz=`, `weight="bold"` |
| `probes/input.txt`, `probes/typo.txt` | scripts of the probes |
| `t2/src/Form.boink` | T2: one `text_input` (written `textinput`, see 3.1) and one `select`, each with a label |
| `t2/src/*.emitted.roc` | boink's output, unedited (`boink emit`) |
| `t2/src/Form.renamed.roc`, `t2/src/Form.kindonly.roc`, `t2/src/Form.value11.roc` | the module after edit 1, after edit 2, and the kind 11 control (3.2) |
| `t2/src/FormInput.boink`, `t2/src/FormHtml.boink` | `Form.boink` with `<input>`; and with `<input>` and `value` on the select (3.3) |
| `t2/Form.roc`, `t2/app.roc`, `t2/form.txt` | the hand-edited module, its app and its script |
| `t2/tag.diff`, `t2/kind.diff`, `t2/wrap.diff` | the three hand edits, in order |
| `t2/tagonly.diff`, `t2/numbers.diff` | the same template with only the tag changed (`textinput` to `input`); and with HTML's `value` on the select |

Commands (from the repository root; `B=.tmp/t12/zo/bin/boink`):

```sh
$B build --roc=tools/roc/roc --no-cache -j1 --target=x64glibc --opt=speed --output=$PWD/.tmp/t12/boink-counter.a experiments/boink-targets/dvui-counter/app.roc
$B gen experiments/boink-targets/dvui-counter      # Counter.roc for the roc build of dvui-test
zig build dvui-test --prefix .tmp/t12/zo -Dapp=experiments/boink-targets/dvui-counter/app.roc -Dscript=experiments/boink-targets/dvui-counter/counter.txt
zig build dvui-test --prefix .tmp/t12/zo -Dapp=experiments/boink-targets/dvui-counter/twin/app.roc -Dscript=experiments/boink-targets/dvui-counter/counter.txt
$B check --roc=tools/roc/roc experiments/boink-targets/dvui-counter/probes/<probe>/app.roc
```

`dvui-test` runs the headless engine host (`platforms/dvui/host/main.zig`): the engine, the retained tree, the tree checks and the render law, no window.

## 2. T1 result

| Check | Result |
|---|---|
| `boink build` of `app.roc` on the DVUI platform | pass: `0 errors and 0 warnings` [measured] |
| `boink check` of `app.roc` | pass |
| Scripted run, `.boink` app | `PASS`, 18 steps, 7 events, law after each [measured] |
| Scripted run, `Dvui.roc` twin | `PASS`; the step lines are the same as for the `.boink` app (only the roc build time differs) [measured] |
| Tree dumps | the three `expect html` dumps are equal for both apps, for example `<window title="Counter" size="320 200"><column pad="16" gap="8" align="center"><button id="dec">-</button><label font_size="24" weight="700">1</label><button id="inc">+</button><checkbox id="fast" checked>fast</checkbox></column></window>` |
| Hole calls | 2 per event in both apps (mount: 2 hole calls, 7 tree ops, 1 block, 10 nodes) |

The dump reference is the twin, not `examples/dvui/counter_l3/counter.roc`: T1 asks for `column` and `checkbox`, and `counter.roc` has `row` and no checkbox. The twin is `counter.roc` with `column` and the checkbox added; the counter part of the dumps (attributes, label, buttons) has the form of `tests/dvui/scripts/counter.txt`.

### 2.1 Sizes [measured]

Archive of `roc build --target=x64glibc --opt=speed` (`size -t`, bytes):

| App | app object | static data object | text | data | bss |
|---|---|---|---|---|---|
| `Counter.boink` (`app.roc`) | 119,600 | 8,080 | 69,262 | 4,816 | 16 |
| `Dvui.roc` twin (`twin/app.roc`) | 115,712 | 8,080 | 67,810 | 4,816 | 16 |
| `examples/dvui/counter_l3/counter.roc` (no checkbox) | 111,096 | 6,992 | 65,242 | 3,968 | 8 |
| T2 `Form.roc` (hand-edited) | 120,064 | 8,440 | 70,063 | 5,064 | 0 |

The `.boink` counter is 1,452 B (2.1 %) more text than its `Dvui.roc` twin; data is the same. The generated module also has `ops` (the template op spec), which the DVUI platform does not call (it lowers `view` with `Template.lower_checked`, D7).

### 2.2 What fails

| Probe | Stage | Message [measured] | Break |
|---|---|---|---|
| `<text_input bind:value={name} />` | boink: none; `boink check`: none; run: mount | `tree check: unknown tag <text>` and `<text>: unknown prop _input` | 3 |
| `<text_input value={name} oninput=...>` | the same | the same | 3 (hides 2) |
| `<menu_item id="m">Open</menu_item>` (`boink emit`) | boink | `TAG MISMATCH`: `` `</menu_item>` is here, but `<menu>` from Menu.boink:4:9 has no `</menu>`. `` | 3 |
| `<select selected={pick} ...>` | `boink check` and `boink build` | `type mismatch` at `Pick.boink:6:31`: `This argument has the type: Str. But boink_flag needs the first argument to be: Bool` | 1 |
| `<colum>`, `font_siz="24"`, `weight="bold"` | boink: none; `roc check`: none; run: mount | `tree check: unknown tag <colum>`, `<label>: unknown prop font_siz`, `<label> weight: bad value "bold"` | 4 |

Notes:

- Break 3 has two forms. In a self-closing tag the scanner stops at `_` [source: zig/boink/src/parse.zig:228], so `<text_input .../>` is the element `text` with an empty attribute `_input` (`Static("_input", "")`). boink and `roc check` accept it; only the host's tree check sees it. With an end tag, boink reports `TAG MISMATCH`.
- `roc build` writes the archive also when it reports the type error of the `pick` probe (`1 error ... while successfully building`), and exits 1.
- Break 1 is a type error and not a wrong kind only: a flag hole wraps its expression in `boink_flag : Bool -> Str`, and `selected` is a `Str` in DVUI.

## 3. T2 result: the hole numbers

### 3.1 The hand edits

`t2/src/Form.boink` has `<textinput>` in place of `<text_input>`, so that boink parses it (break 3); edit 1 renames it. The other edits change the kinds.

| Edit | Diff | Lines changed | `roc check` |
|---|---|---|---|
| 1. tag: `"textinput"` to `"text_input"` | `t2/tag.diff` | 2 (the view, the spec) | - |
| 2. kinds: `value` 11 to 12; `selected` 13 to 12 | `t2/kind.diff` | 4 (2 in the view, 2 in the spec) | fails: `type mismatch` at `Form.roc:44:15`, `boink_flag(pick)`: `Str`, but `boink_flag` needs `Bool` [measured] |
| 3. hole code: `boink_flag(pick)` to `boink_str(pick)` | `t2/wrap.diff` | 1 | pass [measured] |

So for `value` only the kind number changes. For `selected` the kind and the hole code change: kind 13 has the wrap `boink_flag`, kind 12 has `boink_str` [source: zig/boink/src/gen.zig:2417-2425]. This agrees with the rule of `docs/TEMPLATE_TARGETS.md` 3.1 ("only the hole kind and the hole code change"), but the T2 gate "only the kind numbers changed" is true for `value` only.

### 3.2 The scripted run

`zig build dvui-test -Dapp=experiments/boink-targets/dvui-counter/t2/app.roc -Dscript=experiments/boink-targets/dvui-counter/t2/form.txt`: `PASS`, 14 steps, 3 events, law after each [measured]. `type #name "roc"` and `pick select#fruit kiwi` change the model (`expect model = "{ name: \"rocket\", pick: \"kiwi\" }"`), the labels and the `value` and `selected` cells; the dump after the steps is `<window title="Form"><column pad="16" gap="8"><text_input id="name" value="rocket"></text_input><label>rocket</label><select id="fruit" selected="kiwi">...</select><label>kiwi</label></column></window>`.

Control: the same module with kind 11 kept for `value` (`t2/src/Form.value11.roc`, run as `t2/app.roc` from a copy in `.tmp/t12/v11/`; edits 1 and 3 and the `selected` part of 2): the same script also passes, with the same step lines [measured]. On the DVUI host, kind 11 and kind 12 behave the same today: the engine branches only on the flag and style kinds [source: hostlib/engine/engine.zig:853, 875], and the tree puts `value` and `selected` in the value cell by name [source: platforms/dvui/host/props.zig:788-793; tree.zig:414-423]. So break 2 shows no fault on DVUI; kind 12 is needed to agree with `Dvui.value_of` (`Hole(12, ...)`) and with the meaning of kind 12 on the web.

### 3.3 Do numbers depend on the tag?

| Comparison | What differs [measured] |
|---|---|
| `textinput` against `input`, nothing else changed (`t2/tagonly.diff`) | the tag string (view, spec), the kind 11/12 (view, spec), the columns in two comments, the source hash. No hole, handler or spec index changes |
| `selected={pick}` (flag) against `value={pick}` on `select` (`t2/numbers.diff`) | the hole numbers change: the flag hole `boink_flag(pick)` is hole 1 and the label `{pick}` is hole 2; with `value` both are `boink_str(pick)` and share hole 1 |

So:

- The tag selects the kind only (`live_value` is per tag and attribute [source: zig/boink/src/schema.zig:148-151]). No hole, handler or spec number depends on the tag.
- A hole number can depend on the kind. `addArm` merges two holes whose code is the same text [source: zig/boink/src/gen.zig:1520-1538]. The code has the wrap, and the wrap comes from the kind. When T6 makes `selected` a live value, `selected={pick}` and `{pick}` become one hole. The T6 golden `tests/boink/target_dvui` made by boink will then have 2 holes where the hand module `t2/Form.roc` has 3. Both are correct; the golden cannot be the T2 module byte for byte.

## 4. T6 schema needs

"Data" means an entry in a DVUI `.zon` with the `Schema` fields that exist now [source: zig/boink/src/schema.zig:113-140]. "Code" means a change in boink.

| # | Need | Data or code | Place |
|---|---|---|---|
| 1 | `selected` is a live value (kind 12, `boink_str`), not a flag | data: `live_value = .{ .{ .tag = "select", .attr = "selected" }, ... }`; leave `selected` out of `flag_attrs` | `packages/dvui/boink.zon`; read at gen.zig:2419 (`isLive` before `isFlag`) |
| 2 | `value` on `text_input`, `text_area`, `slider` is kind 12 (no fault on the DVUI host today, 3.2) | data: `live_value` entries per tag | `packages/dvui/boink.zon`; gen.zig:2419 |
| 3 | `_` in tags (`text_input`, `text_area`, `menu_item`, `table_head`, ...) | code: the tag scanner. A `.zon` field cannot change it, because the parser reads the tag before it knows the element. Allowing `_` for every schema is enough (no HTML tag has `_`) | parse.zig:228; also lsp_analyze.zig:275 and 946 (the server's tag scanners) |
| 4a | an unknown element or attribute is a boink error at its `.boink` place | code: new `Schema` fields (an element list, attributes per element and global, a "closed" flag so that HTML keeps its open set), and a check in the pre-pass that already walks every element | schema.zig:113 (the struct), `resolve` (the `include` merge); gen.zig:56 `checkMods`; the vocabulary itself is data in `packages/dvui/boink.zon` |
| 4b | typed values (A+): `width={Fill}` through `Style.size_wire` | code (T7): an `encoder` field per attribute and the hole code `boink_str(<encoder>(e))`; data: the encoder names | schema.zig (attribute entry); gen.zig:2417-2425 (the hole wrap); `imports` (the vocabulary module) |
| 4c | allowed words of a static value (`weight="bold"` against `700`) | code (T7): a `words` list per attribute and a check of static values | schema.zig; gen.zig `lowerAttrs` (2357) or `checkMods` |
| 5 | the bind table: `bind:checked` (13, `change`, `"true"`) and `bind:value` (12, `input`) are the same as HTML; DVUI adds `bind:selected` (12, `change`, text) | data | `packages/dvui/boink.zon` `.bind` |
| 6 | `bind:value` on `slider`: DVUI sends `change` (not `input`) and the model value is `F64` | code: `Bind` is looked up by name only (`bindOf`); it needs a tag field or a payload expression such as the `value` field of a `Sub` (A9) | schema.zig:18 (`Bind`), 164 (`bindOf`); gen.zig:735-757 |
| 7 | `View.node`, not `View.el`, for DVUI elements; no `tbody` rule for DVUI `table` | code: a builder field (the `elements` field of `docs/TEMPLATE_TARGETS.md` 3.1); today the call name and the `table` rule are fixed | gen.zig:2756, 2838 (`View.el`), 3338 (`tableKids`) |
| 8 | no HTML void, `raw_text` or `raw_content` elements, no `style:` directive (kind 14 is CSS) | data: leave them out | `packages/dvui/boink.zon` |
| 9 | events to complete: `click`, `input`, `change`, `submit`, `focus`, `hover`, `keydown`, `close`, `dismiss`, `open`, `reorder`, `files`, ... [source: packages/dvui/Dvui.roc `On(...)` names] | data | `.events` |
| 10 | subscriptions: `window` with the DVUI args (`files`, `scheme`, ...), no `url`, `media`, `frame` | data | `.subs` (the `core` include gives `port`, `every`, `task`) |
| 11 | target selection: the DVUI app gets the DVUI schema | code (Q2, D6): `current` is HTML; a lookup by the platform line of `app.roc`; build.zig embeds the new `.zon` | schema.zig:211; build.zig:1259 `addSchemas` |

Summary: breaks 1 and 2 are data only (break 2 has no visible fault on DVUI today). Break 3 is code (a one-character rule in three scanners). Break 4 is code for the check, the encoders and the words, with the vocabulary as data. Needs 6 and 7 are new code needs that T1 and T2 found.

## 5. Other findings

| # | Finding |
|---|---|
| 1 | A self-closing `<text_input/>` gives no boink error and no `roc check` error (2.2). Until T6, a DVUI template with `_` in a tag fails only at run time. |
| 2 | The DVUI tree stores `value` and `selected` by name, not by hole kind [source: platforms/dvui/host/props.zig:788-793; tree.zig:398-423]. A kind 13 hole named `selected` is the check line `unknown flag selected` [source: tree.zig:404-408]. |
| 3 | The working tree at the start had changes to `packages/dvui/Dvui.roc` and `packages/dvui/Prop.roc` (the `.quiet()` hint removed) and to three `packages/core` files. They are not mine (another session). The builds above used them as they were. |
| 4 | The shared lock was busy for most of the run (CI and other sessions): about 1 h of wall time for about 5 min of jobs. |

## 6. T6: the probe with the DVUI schema (2026-11-26)

boink now picks the DVUI schema (`packages/dvui/boink.zon`) from the platform line of `app.roc` (docs/BOINK_SCHEMA.md 17). No file of this directory changed for it. The same commands as in section 1, with the T6 boink (`zig/boink`, `zig build`):

| Check | Result [measured] |
|---|---|
| `boink build ... --target=x64glibc ... app.roc` (roc's `--target` passes through) | `0 errors and 0 warnings` |
| `boink gen experiments/boink-targets/dvui-counter` | `Counter.roc` with `View.node` (6 elements) in place of `View.el`; the holes, handlers and spec rows are as before |
| `zig build dvui-test -Dapp=.../app.roc -Dscript=.../counter.txt` | `PASS`, 7 events, law after each; the same step lines and dumps as in section 2 |
| `tests/boink/target_dvui` (the T2 form with `<text_input>`), `zig build dvui-test -Dscript=tests/boink/target_dvui/form.txt` | `PASS`, 3 events (type, pick); 2 holes (section 3.3) |

The probes of section 2.2 with the T6 boink:

| Probe | Before (section 2.2) | Now |
|---|---|---|
| `probes/input_bind`, `probes/input_value` | `unknown tag <text>` at run time | compile: `text_input` is one tag; `value` is kind 12 |
| `probes/pick` | `roc check`: `boink_flag` needs `Bool` | compile: `selected` is kind 12 (`boink_str`) |
| `probes/typo` | check lines at run time | boink: `UNKNOWN ELEMENT` at `Typo.boink:6:3`: `` `<colum>`: the dvui target has no element `colum`. Did you mean `<column>`? `` |
| `t2/src/Form.boink` (`textinput`) | compiled (HTML) | boink: `UNKNOWN ELEMENT` (`t2/app.roc` is a DVUI app). `t2/src/FormInput.boink` and `FormHtml.boink` (`<input>`): the same. These were T2 stand-ins; the T6 form is `tests/boink/target_dvui/Form.boink` |

## 7. T7: typed values and allowed words (2026-11-26)

Needs 4b and 4c of section 4 are done (docs/BOINK_SCHEMA.md 18). No file of this directory changed for it.

| Check | Result [measured] |
|---|---|
| `Counter.boink` (`pad="16" gap="8" align="center"`, `font_size="24" weight="700"`) | the same `Counter.roc`: static values give `Static(...)` as before; `align="center"` and `weight="700"` are allowed words |
| `zig build dvui-test` with `counter.txt` | `PASS`, 7 events, law after each |
| `probes/typo` (`<colum>`, `font_siz=`, `weight="bold"`) | the first error is still `UNKNOWN ELEMENT`; `weight="bold"` alone is now `UNKNOWN VALUE`: "The values are `400` and `700`" (golden `tests/boink/err_target_word`) |
| need 4b, `width={Fill}` | `Style.size_wire(Fill)`; `width={320}` is a `roc check` type mismatch at the `.boink` line (golden `tests/boink/check_map_typed`) |
