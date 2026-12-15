# A1 spec: `packages/mobile/` (markers, encoders, builders, animation specs)

Status: implementation spec for work item A1 of `PLAN.md` (section 3). Revision 2 (2026-12-15): the user decided D1 to D6 (section 5). Inputs: `PLAN.md`, `DESIGN-mobile-vocabulary.md` (sections 1 and 2), `DESIGN-android-host.md` (section 1, "Shared attribute grammar"), `A0-REPORT.md`. Precedent: `packages/macos/` and the `blitz` copy of `html` in `zig/boink/src/schema.zig:1066-1092`.

Gate of A1 (PLAN.md section 3): "Roc checks/`expect` tests; wrong-axis prop fails".

## 0. Scope

| In A1 | Not in A1 (owner) |
|---|---|
| `packages/mobile/main.roc`, `Mobile.roc`, `MobileAnim.roc` | `packages/mobile/boink.zon` and its registration in `schema.zig` (A2) |
| Roc `expect` tests in those files | `packages/mobile/boink_mobile.h`, `tests/mobile/wire-v1.json`, the default palette table (P1) |
| `tests/mobile/typing/` negative checks, `tests/mobile/mutants.py` | `platforms/android/`, glue, example apps, `.steps` files (A3, A4) |
| `tests/mobile/check.sh` and its `zig build mobile-check` step | Kotlin or Swift decoders and theme code (A7, I1) |
| The fmt gate for `packages/mobile` in `scripts/ci.sh` | Subscriptions, window, form wiring rows of the schema (A2) |

Rule from the design (`DESIGN-mobile-vocabulary.md:200`): templates call `View.node` and the encoders directly. The builders are a type-checked reference for L3 code and for the tests. So A2 depends on the encoders and `MobileAnim`, not on the builders.

### 0.1 Effect of A0

A0 passed (`A0-REPORT.md`): the macOS `counter`, `todos` and `tasks` apps, built as app-only archives and linked with the macOS Linux test host by NDK clang, give the same transcript as `tests/macos/*.out` on the x86_64 emulator; aarch64 builds and links, but the aarch64 run of the fiber scheduler is unproven. Effect on A1: none on the API or the tests. A1 has no toolchain dependency. A0 confirms that the twin apps of 2.1 and their `.steps` files are a good A4 target, because the same Linux host already runs on Android.

## 1. Files and public API

### 1.1 File list

| Path | Slice | Content | macOS twin |
|---|---|---|---|
| `packages/mobile/main.roc` | S1 (done) | package header | `packages/macos/main.roc:1-11` |
| `packages/mobile/Mobile.roc` | S1 (done), S2, S4, S7 | look types, encoders, `Prop`, markers, builders, props, palette, expects | `packages/macos/Mac.roc` |
| `packages/mobile/MobileAnim.roc` | S1, S3 (done) | animation spec type, constructors, attach functions, expects | `packages/macos/MacAnim.roc` |
| `tests/mobile/typing/check.sh` | S5 | runs the negative and positive typing cases | `tests/dvui/typing/check.sh` |
| `tests/mobile/typing/bad_*.roc`, `ok_*.roc` | S5 | one module per case | `tests/dvui/typing/*.roc` |
| `tests/mobile/mutants.py` | S6 | code mutants that must make a check fail | `tests/unit/valid_mutants.py` |
| `tests/mobile/check.sh` | S1 (done; S5, S6 extend it) | `roc check`, `roc test`, `roc fmt --check`, typing, mutants | `tests/dvui/check.sh` |
| `build.zig` (one step) | S1 (done) | `zig build mobile-check` runs `tests/mobile/check.sh` | `build.zig:901-903` (`dvui-check`) |
| `scripts/ci.sh` | S1 (done) | `mobile-check` in `STEPS`; `packages/mobile` in the fmt gate | `scripts/ci.sh:403`, `:777` |

### 1.2 `main.roc` (done in S1)

`package [Mobile, MobileAnim] { core: "../core/main.roc", roc: "nightly-2026-11-30-67e986d" }`. The Roc pin must be equal to `packages/macos/main.roc:10`.

### 1.3 `Mobile.roc`

Line 1 is the provenance line (decision D6, done in S1). Imports: `core.View`, `core.Attr`, `core.TestHost`, `core.Lens`, `core.Lift` (the last three for tests). Layout copies `Mac.roc`: one `Mobile :: [].{ ... }` block, then the private `flat`, then the expects.

#### Look types (S2)

```roc
Length : [Wrap, Fill, Fixed(U32), AtLeast(U32), AtMost(U32)]
Edges := { start : U32 ?? 0, top : U32 ?? 0, end : U32 ?? 0, bottom : U32 ?? 0 }
Insets : [Zero, All(U32), Axes({ horizontal : U32, vertical : U32 }), Each(Edges)]
HorizontalAlign : [Start, Center, End]
VerticalAlign : [Top, Center, Bottom]
Color : [Primary, OnPrimary, Surface, OnSurface, Secondary, Error, Outline, Transparent, Hex(U32)]
TextStyle : [DisplayLarge, HeadlineMedium, TitleLarge, BodyLarge, BodyMedium, LabelLarge, LabelSmall]
ButtonVariant : [Filled, Tonal, Outlined, Text, Elevated]
```

I checked on the pinned Roc that a record field named `end` and a tag `Text` beside a nominal marker `Text` compile and pass `roc test` (`MacAnim.roc:112` and `:195` already have `Fade` as a type and a tag).

#### Encoders (S2)

| Signature | Wire output |
|---|---|
| `bool_word : Bool -> Str` | `true`, `false` |
| `length_word : Mobile.Length -> Str` | `wrap`, `fill`, `fixed:N`, `min:N`, `max:N` |
| `insets_word : Mobile.Insets -> Str` | four U32 joined by one space: start, top, end, bottom |
| `horizontal_align_word : Mobile.HorizontalAlign -> Str` | `start`, `center`, `end` |
| `vertical_align_word : Mobile.VerticalAlign -> Str` | `top`, `center`, `bottom` |
| `color_word : Mobile.Color -> Str` | `primary`, `on-primary`, `surface`, `on-surface`, `secondary`, `error`, `outline`, `transparent`; `Hex(n)` is `#rrggbb` (1.5) |
| `hex6 : U32 -> Str` | six lowercase hex digits of the low 24 bits; copy `Mac.roc:1008-1014` |
| `text_style_word : Mobile.TextStyle -> Str` | `display-large`, `headline-medium`, `title-large`, `body-large`, `body-medium`, `label-large`, `label-small` |
| `button_variant_word : Mobile.ButtonVariant -> Str` | `filled`, `tonal`, `outlined`, `text`, `elevated` |
| `choices_word : List(Str) -> Str` | titles joined by `\n`; each CR or LF inside a title becomes one space; `[]` is `""` |

Rule: PascalCase tag to lower-kebab word, in the order of the type. `Axes({ horizontal: h, vertical: v })` is `"h v h v"`. Each encoder is a `match` with one arm per tag, as `Mac.roc:848-910`.

#### `Prop` (done in S1)

`Prop(s, w) := List(Attr(s)).{ attrs, one, static, all }` and the private `flat`, as `Mac.roc:341-357` and `:1321-1322`.

#### Markers (S4)

Each marker is `Name := [].{ accepts_x : Name -> {} ... }`, as `Mac.roc:361-372`. Its methods are never called.

| Marker (tag) | spacing | padding | align_x | align_y | submit | text | ink | press | control | field | edit | check | choose | palette |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `Column` (`column`) | x | x | x | | | | | | | | | | | x |
| `Row` (`row`) | x | x | | x | | | | | | | | | | x |
| `ListBox` (`list`) | x | x | | | | | | | | | | | | x |
| `Form` (`form`) | x | x | x | | x | | | | | | | | | x |
| `Text` (`text`) | | | | | | x | x | | | | | | | |
| `Button` (`button`) | | | | | | | | x | x | | | | | |
| `TextField` (`text-field`) | | | | | | | | | x | x | x | | | |
| `Checkbox` (`checkbox`) | | | | | | | | | x | | | x | | |
| `Choice` (`picker`) | | | | | | | | | x | | | | x | |

A column `x` is the method `accepts_<column>`. This table is the "wrong-axis" rule: `align_x` only on `Column`, `Form`; `align_y` only on `Row`. The `palette` column is added in S7; S4 leaves it out.

#### Builders (S4)

| Signature | Node |
|---|---|
| `column : List(Mobile.Prop(s, Mobile.Column)), List(View(s)) -> View(s)` | `View.node("column", flat(props), children)` |
| `row : List(Mobile.Prop(s, Mobile.Row)), List(View(s)) -> View(s)` | `"row"` |
| `list : List(Mobile.Prop(s, Mobile.ListBox)), List(View(s)) -> View(s)` | `"list"`; each child is one row |
| `form : List(Mobile.Prop(s, Mobile.Form)), List(View(s)) -> View(s)` | `"form"` |
| `text : List(Mobile.Prop(s, Mobile.Text)), List(View(s)) -> View(s)` | `"text"` |
| `button : List(Mobile.Prop(s, Mobile.Button)), List(View(s)) -> View(s)` | `"button"` |
| `submit_button : List(Mobile.Prop(s, Mobile.Button)), List(View(s)) -> View(s)` | `"button"` with `[Static("submit", "")].concat(flat(props))` |
| `text_field : List(Mobile.Prop(s, Mobile.TextField)) -> View(s)` | `View.node("text-field", flat(props), [])` |
| `checkbox : List(Mobile.Prop(s, Mobile.Checkbox)) -> View(s)` | `View.node("checkbox", flat(props), [])`; plain title (decision D3) |
| `picker : List(Str), List(Mobile.Prop(s, Mobile.Choice)) -> View(s)` | `View.node("picker", [Static("choices", choices_word(cs))].concat(flat(props)), [])`; copy `Mac.roc:655-656` (`dropdown`) |

#### Props (S4)

Every prop returns `Mobile.Prop(s, w)`. "where X" means `where [w.accepts_X : w -> {}]`.

| Signature (argument types only) | Restriction | Attr emitted |
|---|---|---|
| `width : Mobile.Length` | none | `Static("width", length_word(l))` |
| `height : Mobile.Length` | none | `Static("height", ...)` |
| `id : Str` | none | `Static("id", t)` |
| `aria_label : Str` | none | `Static("aria-label", t)` |
| `aria_label_of : (s -> Str)` | none | `Hole(11, "aria-label", ...)` |
| `spacing : U32` | where spacing | `Static("spacing", n.to_str())` |
| `padding : Mobile.Insets` | where padding | `Static("padding", insets_word(i))` |
| `align_x : Mobile.HorizontalAlign` | where align_x | `Static("align", horizontal_align_word(a))` |
| `align_y : Mobile.VerticalAlign` | where align_y | `Static("align", vertical_align_word(a))` |
| `text_style : Mobile.TextStyle` | where text | `Static("text-style", ...)` |
| `color : Mobile.Color` | where ink | `Static("color", color_word(c))` |
| `color_of : (s -> Mobile.Color)` | where ink | `Hole(11, "color", ...)` |
| `variant : Mobile.ButtonVariant` | where press | `Static("variant", ...)` |
| `enabled_of : (s -> Bool)` | where control | `Hole(11, "enabled", bool_word)` |
| `placeholder : Str` | where field | `Static("placeholder", t)` |
| `value_of : (s -> Str)` | where edit | `Hole(12, "value", ...)` (live) |
| `title : Str` | where check | `Static("title", t)` |
| `title_of : (s -> Str)` | where check | `Hole(11, "title", ...)` |
| `checked_of : (s -> Bool)` | where check | `Hole(11, "checked", bool_word)` |
| `selected_of : (s -> Str)` | where choose | `Hole(12, "value", ...)` (live; the selected title) |
| `on_click : (s -> s)` | where press | `On("click", 0, Pure(...))` |
| `on_input : (Str, s -> s)` | where edit | `On("input", 0, ...)`, payload is the full text |
| `on_toggle : (Bool, s -> s)` | where check | `On("change", 0, ...)`, decode `ev == "true"` |
| `on_change : (Str, s -> s)` | where choose | `On("change", 0, ...)`, payload is the selected title |
| `on_submit : (s -> s)` | where submit | `On("submit", 0, ...)` |

Bodies copy the twin in `Mac.roc:685-838` (for example `on_toggle` is `Mac.roc:830-831`, `on_change` is `:827-828`, `selected_of` is `:795-796`).

#### Palette (S7)

```roc
## One custom color: the same in light and dark mode, or one for each.
Swatch : [Same(U32), LightDark({ light : U32, dark : U32 })]

## Overrides of the semantic colors for a subtree. A field that is not given keeps the
## value of the nearest ancestor palette, or of the host default.
Palette := {
	primary : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
	on_primary : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
	surface : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
	on_surface : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
	secondary : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
	error : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
	outline : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
}

palette_word : Mobile.Palette -> Str
palette : Mobile.Palette -> Mobile.Prop(s, w) where [w.accepts_palette : w -> {}]
palette_of : (s -> Mobile.Palette) -> Mobile.Prop(s, w) where [w.accepts_palette : w -> {}]
```

`palette` emits `Static("palette", palette_word(p))`; `palette_of` emits `Hole(11, "palette", ...)`. `transparent` is not in a palette: it is always fully clear. If the record form with `??` defaults on a tag union does not compile on the pinned Roc, S7 uses `Palette : List((Mobile.PaletteToken, Mobile.Swatch))` with `PaletteToken : [Primary, OnPrimary, Surface, OnSurface, Secondary, Error, Outline]` and keeps the same wire.

### 1.4 `MobileAnim.roc` (done in S3)

The wire is the shared `AnimSpec` grammar, byte-equal to `MacAnim` for the same arguments. Units: `dx`, `dy` are logical units (1 dp, 1 pt); durations are milliseconds.

| Item | Signature | macOS twin |
|---|---|---|
| type | `MobileAnim :: { spec : Str }.{ ... }` | `MacAnim.roc:22` |
| `Easing`, `easing_wire` | `[Linear, EaseIn, EaseOut, EaseInOut, OutCubic, InOutCubic, OutBack, Bezier({ x1 : Dec, y1 : Dec, x2 : Dec, y2 : Dec })]`; `Easing -> Str` | `:26-38` |
| `Timing`, `timing_wire` | `[Curve(Easing)]` (no `Spring` in V1); `U64, U64, Timing -> Str` | `:52-61` |
| `Frame`, `frame_wire` | `:= { opacity : Dec ?? 1, dx : Dec ?? 0, dy : Dec ?? 0, mx : Dec ?? 0, my : Dec ?? 0, sx : Dec ?? 1, sy : Dec ?? 1, rotate : Dec ?? 0 }`; `Frame -> Str` | `:68-81` |
| `Keyframes`, `keyframes` | `:= { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? Linear, frames : List((Dec, Frame)) }`; `Keyframes -> MobileAnim` | `:84-88` |
| `Between`, `between` | `:= { duration : U64 ?? 400, delay : U64 ?? 0, timing : Timing ?? Curve(Linear), closed : Frame, open : Frame ?? {} }`; `Between -> MobileAnim` | `:92-100` |
| `Fade`, `fade` | `:= { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? Linear }`; `Fade -> MobileAnim` | `:112-116` |
| `Flip`, `flip` | `:= { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? OutCubic }`; `Flip -> MobileAnim` | `:150-155` |
| `always`, `global`, `text` | `MobileAnim -> MobileAnim`; `MobileAnim -> Str` | `:244-253` |
| `transition`, `intro`, `outro`, `animate` | `MobileAnim -> Attr(s)`; attributes `data-boink-t`, `-in`, `-out`, `-animate` | `:256-269` |

### 1.5 Color: semantic names, palette, hex (decision D4)

| Form | Template | Roc | Wire | Resolved by |
|---|---|---|---|---|
| semantic name | `color={Primary}` or `color="primary"` | `Mobile.color(Primary)` | `primary` | the host, at render time, through the active palette, light or dark |
| hex | `color={Hex(0x6750a4)}` | `Mobile.color(Hex(0x6750a4))` | `#6750a4` | the host; the same in light and dark mode |
| palette override | `<column palette={{ primary: Set(LightDark({ light: 0x6750a4, dark: 0xd0bcff })) }}>` | `Mobile.palette({ primary: Set(Same(0x006a6a)) })` | `primary=#6750a4/#d0bcff` | the host, for the subtree of that element |

Hex rules:

| Input | Result | When |
|---|---|---|
| `Hex(n)`, `0 <= n <= 0xFFFFFF` (for example `0x0a0b0c`) | `#0a0b0c`: `#` and six lowercase digits, leading zeros kept | always legal |
| `Hex("#ff0000")` | `roc check` error "This string literal is being used where a non-string type is needed", type `U32` | compile time (probed on the pinned Roc) |
| `Hex(-1)` | `roc check` error "This number literal does not fit in the inferred type", `U32` | compile time (probed) |
| `Hex(1.5)`, a field of another type | `roc check` type error | compile time |
| `Hex(0x1000000)` and above | no compile error (probed: a `U32` takes it); the encoder keeps the low 24 bits, as `Mac.hex6` (`Mac.roc:1008-1014`), so `0x1abcdef` is `#abcdef` | runtime, deterministic; documented in the `Hex` doc comment |
| static `color="#ff0000"` in a template | boink error at the `.boink` place: not one of the color `.words` | boink time (A2 test) |

No alpha in V1 (`#rrggbbaa` is slice V2 if an app needs it). A host that reads a malformed color word (not a known name, not `#` plus six hex digits) reports it in debug and uses `on-surface` in release (design rule, `DESIGN-mobile-vocabulary.md:155`).

Palette wire: entries `TOKEN=VALUE` joined by `;`, in the field order of `Palette`, only the `Set` fields. `TOKEN` is the color word. `VALUE` is `#rrggbb` (`Same`) or `#rrggbb/#rrggbb` (`LightDark`, light first). All `Inherit` gives `""`, which means "no override".

Where the palette lives:

| Layer | Where | How to change it |
|---|---|---|
| Wire meaning of the seven tokens | `color_word` and `palette_word` in `Mobile.roc` | not changeable; part of wire v1 |
| Default palette (light and dark RGB per token) | normative table in `packages/mobile/boink_mobile.h` and `tests/mobile/wire-v1.json` (P1); A1 proposes Material 3 baseline values in the P1 hand-off | change of wire version |
| Host default | Android: a `BoinkColors` object that maps the P1 table to a Material `ColorScheme` in `platforms/android/host/` (A7); iOS: the same table in `platforms/ios/host/` (I1) | a host shell may replace the default at build time (for example Android dynamic color, or a brand theme in `MainActivity.kt`); it must give all seven tokens in light and dark |
| App override | the `palette` attribute on `column`, `row`, `list` or `form`; scoped to that subtree, nearest ancestor wins per token; `palette_of` follows the model | app code or template, at runtime |

Hosts map a subtree palette to a Compose `CompositionLocal` (`MaterialTheme(colorScheme = ...)`) and to a SwiftUI environment value. This needs no new op and no new engine function.

### 1.6 Checkbox title (decision D3)

| Case | Form | V1 |
|---|---|---|
| plain unstyled title | `title="Done"`, `title={todo.title}`; builder props `title`, `title_of` | yes |
| styled title content | children of the same tag: `<checkbox bind:checked={x}><text color={Primary}>Done</text></checkbox>`; builder `checkbox_labeled : List(Mobile.Prop(s, Mobile.Checkbox)), List(View(s)) -> View(s)` | no: slice V2 |

Why children: both native controls take a label view (SwiftUI `Toggle(isOn:) { label }`; Compose `Row(Modifier.toggleable) { Checkbox; content }`), and a tap on the label toggles. It needs no new attribute, event or op. Rule for V2: when a checkbox has children, the host draws them as the label and ignores `title`; A2 then reports `title` together with children as an error. To keep V2 additive, A2 does not put `checkbox` in `void_elements` in V1 (a self-closed `<checkbox ... />` stays legal). The smaller design (a `row` of an untitled checkbox and a `text`) was rejected: a tap on the text does not toggle and the accessible name needs a separate `aria-label`.

### 1.7 Deviations from `packages/macos`

| # | macOS | mobile | Why |
|---|---|---|---|
| X1 | `vstack`, `hstack` | `column`, `row`; `row` is also a list row | design matrix, `DESIGN-mobile-vocabulary.md:95-117` |
| X2 | `Length` has `Auto`, `FillAtLeast`, `Between`; words `auto`, `at-least:N` | `Wrap`; words `wrap`, `min:N`, `max:N` | design `:129` |
| X3 | `Edges` top, leading, bottom, trailing | `start`, `top`, `end`, `bottom`, wire in that order | design `:130`, `:217` |
| X4 | `HorizontalAlign` has `Leading`, `Trailing`, `Fill`; `VerticalAlign` has `FirstBaseline`, `Fill` | `Start`, `End`; no fill, no baseline | design `:134-135` |
| X5 | AppKit colors plus `Adaptive({ light, dark })`, wire `adaptive:rrggbb:rrggbb` | eight Material tokens plus `Hex(U32)`, wire `#rrggbb`; light and dark custom colors go through `Palette` | decision D4 |
| X6 | `Bezel`, `ButtonRole` | `ButtonVariant` | no window default or cancel button on mobile |
| X7 | `aria_label` needs `accepts_name` | `id`, `aria_label`, `aria_label_of` on every marker | design `:30`, `:202` |
| X8 | `checkbox : Str, List(Prop) -> View(s)` | `checkbox : List(Prop) -> View(s)` with `title`, `title_of` | decision D3 |
| X9 | `submit_button` adds `role="default"` and `submit=""` | adds `submit=""` only | no role (X6) |
| X10 | `text_style` needs `accepts_ink` | needs `accepts_text` | V1 has no image |
| X11 | `dropdown`, `segmented` | one `picker` (marker `Choice`) | design `:113` |
| X12 | `MacAnim` has `row_*`, `swap`, `disclose`, `Spring` | none in V1 | AppKit-only kinds; `Spring`, `fly`, `slide`, `scale`, `custom` go to V6 |
| X13 | no palette | `Palette`, `palette`, `palette_of` | decision D4 |

## 2. V1 vocabulary (first slice only)

### 2.1 Proof of sufficiency: the three twin apps

V1 must express the mobile twins of `examples/macos/counter_tpl/Counter.boink:13-20`, `examples/macos/todos_tpl/Todos.boink:42-57` and `examples/macos/fade_tpl/Fade.boink:34-47`. A3 and A4 own the real files; these sketches fix the vocabulary.

```html
<!-- counter (Counter.boink:13-20) -->
<column spacing={12} padding={All(20)} align={Center}>
	<text text-style={DisplayLarge}>{count}</text>
	<row spacing={8}>
		<button onclick={|_| count = count - 1}>-</button>
		<button onclick={|_| count = 0}>Reset</button>
		<button variant={Filled} onclick={|_| count = count + 1}>+</button>
	</row>
</column>

<!-- rows (Todos.boink:42-57) -->
<column spacing={8} padding={All(16)} width={Fill}>
	<form spacing={8} onsubmit={|_| model = add(model)}>
		<text-field bind:value={draft} placeholder="What needs to be done?" width={Fill} />
		<button submit variant={Filled}>Add</button>
	</form>
	<picker choices={["All", "Active", "Done"]} bind:value={filter} />
	<list width={Fill} height={Fill}>
		{#each todos.keep_if(|t| shows(filter, t)) as todo (todo.id)}
			<row spacing={8} align={Center}>
				<checkbox title={todo.title} bind:checked={todo.done} width={Fill} />
				<button variant={Text} onclick={|_| todos = todos.drop_if(|t| t.id == todo.id)}>Delete</button>
			</row>
		{/each}
	</list>
	<text color={Secondary}>{left(todos)} left</text>
</column>

<!-- fade (Fade.boink:34-47): spin = |{}| MobileAnim.keyframes({ duration: 200, easing: Linear, frames: [(0, { rotate: 90 }), (1, {})] }) -->
<column spacing={8} padding={All(16)}>
	<button onclick={|_| open = !open}>toggle</button>
	{#if open}<text in:fade={{ duration: 200 }} out:fade={{ duration: 200 }}>hello</text>{/if}
	<button onclick={|_| items = rotate(items)}>rotate</button>
	{#each items as t (t)}<text animate:flip={{ duration: 200, easing: Linear }}>{t}</text>{/each}
	<button onclick={|_| turn = !turn}>turn</button>
	{#if turn}<text in:spin>turned</text>{/if}
</column>
```

`tests/macos/counter.steps`, `todos.steps` and `fade.steps` all stay in scope. In the mobile copy of `todos.steps:24-28`, `choose segmented "X"` becomes `choose picker "X"`; A4 adds `picker` to the tag lists of the Linux host (`platforms/macos/engine/linux_host.zig:2033`, `:2115`; verb `choose` at `:2486`).

### 2.2 V1 element matrix

| Tag | Local attributes (globals `id`, `width`, `height`, `aria-label` too) | Events | Payload |
|---|---|---|---|
| `column` | `spacing`, `padding`, `align` (horizontal), `palette` | none | |
| `row` | `spacing`, `padding`, `align` (vertical), `palette` | none | |
| `list` | `spacing`, `padding`, `palette` | none | |
| `form` | `spacing`, `padding`, `align` (horizontal), `palette` | `submit` | empty |
| `text` | `text-style`, `color` | none | |
| `button` | `variant`, `enabled`, `submit` | `click` | empty |
| `text-field` | `value` (live, kind 12), `placeholder`, `enabled` | `input` | full text |
| `checkbox` | `title`, `checked` (kind 11, words), `enabled` | `change` | `true` or `false` |
| `picker` | `choices`, `values` (bind companion, not sent), `value` (live, kind 12), `enabled` | `change` | selected title |

Animation attributes `data-boink-t`, `-in`, `-out`, `-animate` are on any element.

### 2.3 Contract that A2 writes into `boink.zon` (frozen by S2, S3, S7)

A2 owns the file. These values must match the Roc code exactly. Module is `mobile.Mobile` for each `Mobile.*` value.

| `.typed` row | `.value` | `.words` |
|---|---|---|
| `width`, `height` | `Mobile.length_word({value})` | `wrap`, `fill` |
| `spacing` | `U32.to_str({value})` | none |
| `padding` | `Mobile.insets_word({value})` | none |
| `align`, `.tag` `column` and `form` | `Mobile.horizontal_align_word({value})` | `start`, `center`, `end` |
| `align`, `.tag` `row` | `Mobile.vertical_align_word({value})` | `top`, `center`, `bottom` |
| `color` | `Mobile.color_word({value})` | the eight color words (hex only as an expression) |
| `palette` | `Mobile.palette_word({value})`, `.static = false` | none |
| `text-style` | `Mobile.text_style_word({value})` | the seven style words |
| `variant` | `Mobile.button_variant_word({value})` | the five variant words |
| `choices` | `Mobile.choices_word({value})` | none |
| `enabled`, `checked` | `if ({value}) "true" else "false"` | `true`, `false` |
| `submit` | none | `""` |

| Other field | V1 value |
|---|---|
| `.engine` | `"mobile.MobileAnim"` |
| `.events` | `click`, `input`, `change`, `submit` |
| `.live_value` | `{ text-field, value }`, `{ picker, value }` |
| `.bind` | `value` on `text-field` (hole 12, `input`); `checked` on `checkbox` (hole 11, `change`, as `packages/macos/boink.zon:263`); `value` on `picker`: Str title (hole 12, `change`, as `:257`), typed with `values` (as `:259`), refusal of `.entry, .list` (as `:261`); `group` refused |
| `.value_events` | `click` on `checkbox`, `text-field`, `picker` |
| `.void_elements` | `text-field`, `picker` (not `checkbox`: 1.6) |
| `.directives` | `bind`; `transition`, `in`, `out`, `animate` with `.call = "MobileAnim.<name>"`, `.arg = "MobileAnim.{arg}"` |
| `.arg_sets` | `anim` = `fade`; `animate` = `flip` |
| `.group` | `.{ .tag = "column" }` |

### 2.4 Deferred slices

| Slice | Adds | Needs |
|---|---|---|
| V2 layout, text, label, alpha | `arrangement`, `box` (`fill`, `radius`, `placement`), `scroll`, `navigation`, `spacer`, `divider`, `image`; text `font-size`, `weight`, `text-align`, `max-lines`, `overflow`; `checkbox_labeled` (1.6); hex with alpha | V1 |
| V3 controls | `toggle`, `slider`, `text-area`, `progress`, `busy`; `label`, `keyboard`, `field-style`; `on_slide`, `number_of`, `progress_of`; `number_word`, `count_word` | V1 |
| V4 forms | `invalid`, `maxlength`, `blur`, `on_blur`, `invalid_of`, the `.form` wiring | V3 |
| V5 window | `ListWindow`, `list_window`, `each_window`, `list-gap`, `row-height`; `scroll`, `focusin`, `focusout`, `select`; `on_select` | V1 |
| V6 motion | `fly`, `slide`, `scale`, `custom`; `Spring` | V1 |
| V7 host extensions | `compose-ripple-color`, `ios-symbol` and their refusals | A2, V2 |
| none (schema only) | subscriptions `port`, `every`, `task`, `media`, `title` | A2 |

## 3. Test coverage

### 3.1 `expect` tests

`Attr` has no `is_eq`, so a test never compares `List(Attr)` with `==`. It uses `match` on the list (as the S1 expect, `Mobile.Prop.all`), or a helper that maps each `Attr` to a comparable `Try`: `static_of : Attr({}) -> Try((Str, Str), [NotStatic])` (as `MacAnim.roc`, done in S3) and `hole_of : Attr(s) -> Try((U8, Str), [NotHole])` with arm `Hole(k, n, _) => Ok((k, n))`. Strings from `View.render` and `TestHost.html` compare with `==`.

"Mutant" is the edit that must make `roc test` fail; S6 automates each one.

| ID | Slice | What it asserts | Bad behavior it catches | Mutant |
|---|---|---|---|---|
| E1 | S2 | `[Wrap, Fill, Fixed(48), AtLeast(8), AtMost(400)]` map `length_word` is `wrap`, `fill`, `fixed:48`, `min:8`, `max:400` | macOS words copied in, lost number | `AtLeast(n) => "at-least:${n.to_str()}"` |
| E2 | S2 | `insets_word` of `Zero`, `All(12)`, `Axes({ horizontal: 8, vertical: 4 })`, `Each({ top: 4 })`, `Each({ start: 1, end: 3 })` is `0 0 0 0`, `12 12 12 12`, `8 4 8 4`, `0 4 0 0`, `1 0 3 0` | macOS order, start and end swapped | swap `start` and `top` in the joined list |
| E3 | S2 | each enum encoder over all tags, joined by a space, equals the word list of 1.3; `bool_word` both values | a word the host does not know | `OnSurface => "on_surface"` |
| E4 | S2 | hex: `color_word` of `Hex(0xff0000)`, `Hex(0)`, `Hex(0x0a0b0c)`, `Hex(0xABCDEF)`, `Hex(0x1abcdef)` is `#ff0000`, `#000000`, `#0a0b0c`, `#abcdef`, `#abcdef` | leading zeros lost, upper case, no `#`, decimal output, no mask | (a) `hex6` uses `value.to_str()`; (b) digits `"0123456789ABCDEF"`; (c) drop the `#`; (d) remove `% 16` |
| E5 | S2 | `choices_word(["Low", "High"]) == "Low\nHigh"`, `choices_word([]) == ""`, `choices_word(["a\nb", "c\rd"]) == "a b\nc d"` | a title with a line break splits into two choices | remove the CR and LF replace |
| E6 | S4 | `View.render` of the counter twin built with builders is one exact string (tags `column`, `row`, `text`, `button`; `align="center"`, `padding="20 20 20 20"`, `text-style="display-large"`, `variant="filled"`) | wrong tag or attribute name, wrong prop order | `column` builder emits `"vstack"` |
| E7 | S4 | `View.render` of the rows twin (form, text field, `submit_button`, picker, list, row, checkbox with `title_of`, `checked_of` false) contains `submit=""`, `value="Ada"`, `choices="All\nActive\nDone"`, `checked="false"` | `checked` sent as a flag; `submit` or `choices` missing | `submit_button` drops `Static("submit", "")` |
| E8 | S4 | `hole_of` over `value_of`, `selected_of`, `checked_of`, `title_of`, `enabled_of`, `color_of`, `aria_label_of` is `Ok((12, "value"))`, `Ok((12, "value"))`, `Ok((11, "checked"))`, `Ok((11, "title"))`, `Ok((11, "enabled"))`, `Ok((11, "color"))`, `Ok((11, "aria-label"))` | live value not kind 12 (the host overwrites IME text or the open menu) | `selected_of` uses kind 11 |
| E9 | S4 | `align_x(End)` on a column and `align_y(Bottom)` on a row render attribute `align` with `end` and `bottom`; `color(Hex(0x112233))` renders `color="#112233"` | an axis prop writes another name | `align_y` emits `"valign"` |
| E10 | S4 | TestHost counter: `fire_on("button", 2, "click", "")` three times and `("button", 0, ...)` once gives count 2; button 1 gives 0; `lawful()` each time | handler on the wrong event name | `on_click` uses `"tap"` |
| E11 | S4 | TestHost rows over `Lift.each`: `input` on `text-field` sets the draft; `submit` on `form` appends; `change` `"true"` then `"false"` on `checkbox` 0 sets `done`; `change` `"Done"` on `picker` 0 sets the filter and the mounted rows follow it; `lawful()` | wrong decode or event name of a control | (a) `on_toggle` decodes `ev == "1"`; (b) `on_change` uses `"input"` |
| E12 | S7 | `palette_word` of the empty palette is `""`; `{ primary: Set(Same(0x006a6a)) }` is `primary=#006a6a`; `{ outline: Set(Same(1)), primary: Set(LightDark({ light: 0x6750a4, dark: 0xd0bcff })) }` is `primary=#6750a4/#d0bcff;outline=#000001` | wrong order, wrong separator, `Inherit` sent, dark before light | (a) join with `,`; (b) swap light and dark |
| E13 | S7 | `View.render` of `Mobile.column([Mobile.palette({ error: Set(Same(0xb3261e)) })], [])` is `<column palette="error=#b3261e"></column>`; `hole_of` of `palette_of` is `Ok((11, "palette"))` | wrong attribute name or kind | `palette` emits `"theme"` |
| A1 to A7 | S3 (done) | see `MobileAnim.roc`; the literals equal `MacAnim.roc`: fade default `:282`, flip default `:286`, fade options `:313`, flip options `:318`, `between` transform order `:323`, easing words, modifiers, attach functions | grammar drift from the macOS host evaluator | as listed in S3 |

Because A1 to A7 use the same literals as `MacAnim.roc`, A4 can reuse `platforms/macos/engine/anim_eval.zig` for mobile specs.

### 3.2 Negative and positive typing checks (decision D2: staged packages, no platform)

Each case is one module file in `tests/mobile/typing/`. Its first line is `# expect: TEXT | TEXT`; every text must be in the `roc check` output. Each body is `Case :: [].{ view : View({ n : I64, s : Str }) ... }`.

| ID | Slice | Body (the `view` value) | Expected texts | Mutant that must make the case check clean |
|---|---|---|---|---|
| N1 | S5 | `Mobile.row([Mobile.align_x(Center)], [])` | `accepts_align_x`, `Mobile.Row` | add `accepts_align_x` to `Row` |
| N2 | S5 | `Mobile.column([Mobile.align_y(Top)], [])` | `accepts_align_y`, `Mobile.Column` | add `accepts_align_y` to `Column` |
| N3 | S5 | `Mobile.column([Mobile.align_x(Top)], [])` | `type mismatch`, `Mobile.HorizontalAlign` | add `Top` to `HorizontalAlign` |
| N4 | S5 | `Mobile.row([Mobile.align_y(Start)], [])` | `type mismatch`, `Mobile.VerticalAlign` | add `Start` to `VerticalAlign` |
| N5 | S5 | `Mobile.button([Mobile.placeholder("x")], [])` | `accepts_field`, `Mobile.Button` | add `accepts_field` to `Button` |
| N6 | S5 | `Mobile.text([Mobile.on_click(...)], [])` | `accepts_press`, `Mobile.Text` | add `accepts_press` to `Text` |
| N7 | S5 | `Mobile.text_field([Mobile.checked_of(...)])` | `accepts_check`, `Mobile.TextField` | add `accepts_check` to `TextField` |
| N8 | S5 | `Mobile.checkbox([Mobile.value_of(...)])` | `accepts_edit`, `Mobile.Checkbox` | add `accepts_edit` to `Checkbox` |
| N9 | S5 | `Mobile.text([Mobile.spacing(4)], [])` | `accepts_spacing`, `Mobile.Text` | add `accepts_spacing` to `Text` |
| N10 | S5 | `Mobile.column([Mobile.on_submit(...)], [])` | `accepts_submit`, `Mobile.Column` | add `accepts_submit` to `Column` |
| N11 | S5 | `Mobile.column([Mobile.width(320)], [])` | `non-number` | change `width` to take `U32` |
| N12 | S5 | `Mobile.text([Mobile.color(Label)], [])` | `Mobile.Color` | add `Label` to `Color` |
| N13 | S5 | `Mobile.text([Mobile.Prop.one(MobileAnim.intro(MobileAnim.fade({ duraton: 200 })))], [])` | `MobileAnim.Fade` | make `Fade` an open record |
| N14 | S5 | `Mobile.checkbox([Mobile.on_change(...)])` | `accepts_choose`, `Mobile.Checkbox` | add `accepts_choose` to `Checkbox` |
| N15 | S5 | `Mobile.picker(["A"], [Mobile.on_toggle(...)])` | `accepts_check`, `Mobile.Choice` | add `accepts_check` to `Choice` |
| N16 | S5 | `Mobile.picker("A", [])` | `type mismatch`, `List(Str)` | change `picker` to take `Str` |
| N17 | S5 | `Mobile.text([Mobile.color(Hex("#ff0000"))], [])` | `string literal`, `U32` | change `Hex(U32)` to `Hex(Str)` |
| N18 | S5 | `Mobile.text([Mobile.color(Hex(-1))], [])` | `does not fit`, `U32` | change `Hex(U32)` to `Hex(I64)` |
| N19 | S5 | `Mobile.text([Mobile.palette({})], [])` | `accepts_palette`, `Mobile.Text` | add `accepts_palette` to `Text` |
| N20 | S5 | `Mobile.column([Mobile.palette({ primary: Set(Same(0x1)), label: Inherit })], [])` | `Mobile.Palette` | make `Palette` an open record |
| O1 | S5 | every prop on every marker that 1.3 allows; a helper `pad : U32 -> Mobile.Prop(s, w) where [w.accepts_padding : w -> {}]` used on `Column`, `Row`, `ListBox`, `Form`; `palette` on all four | checks clean | remove `accepts_padding` from `ListBox` |
| O2 | S5 | the spin kind; `Mobile.Prop.one(MobileAnim.intro(MobileAnim.fade({})))` on a `text`; `color(Hex(0x0a0b0c))` | checks clean | rename `MobileAnim.intro` |

N1 to N4 are the gate "wrong-axis prop fails". I probed the mechanism on the pinned Roc with `Mac.hstack([Mac.align_x(Center)], [])` and `Mac.vstack([Mac.align_x(Top)], [])`, and the N17, N18 texts with a `[Hex(U32)]` type: each exits 1 in about 0.5 s. `Hex(0x1000000)` checks clean (the gap of 1.5, covered by E4).

### 3.3 Harness

`tests/mobile/typing/check.sh ROC` copies the loop of `tests/dvui/typing/check.sh:10-38` with no platform. For each case it makes `.tmp/mobile-typing/<case>/`, writes `main.roc` as

```roc
package [Case] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
}
```

copies the case to `Case.roc`, and runs `"$ROC" check $ROC_LOWER --no-cache .tmp/mobile-typing/<case>/main.roc`. A `bad_` case must exit non-zero and show each expected text; an `ok_` case must exit 0.

`tests/mobile/mutants.py` copies the shape of `tests/unit/valid_mutants.py`: a list of `(name, file, old, new, check)`. For each, it applies the edit, runs the check (`roc test packages/mobile/main.roc` for E mutants, `typing/check.sh` for N and O mutants), restores the file, and fails if the check passes or if `old` is not found once.

`tests/mobile/check.sh ROC` (done in S1) runs `roc check`, `roc test`, `roc fmt --check`; S5 adds `typing/check.sh`, S6 adds `mutants.py`. `zig build mobile-check` runs it. It stays out of `test-roc` (decision D5).

### 3.4 Gate mapping

| Gate part | Proven by |
|---|---|
| Roc checks | `roc check packages/mobile/main.roc`; O1, O2 |
| `expect` tests | E1 to E13, A1 to A7 |
| wrong-axis prop fails | N1 to N4 (N5 to N20 for the other markers and types) |
| the tests catch bad behavior | each mutant of 3.1 and 3.2 in `mutants.py` |

## 4. Slices

Each slice is one Sonnet agent. Commands run from the repository root with `ROC=tools/roc/roc`. No slice runs `zig build test-roc` or another heavy step.

The test count that `roc test packages/mobile/main.roc` prints includes the expects of the core modules that the package imports, so it is not the number of mobile expects and it changes when core changes. A done-check looks for `All (N) tests passed` with no failure, never for a fixed N.

| ID | Title | Files | Depends on | Done-check |
|---|---|---|---|---|
| S1 | Skeleton and wiring | `main.roc`, `Mobile.roc` (`Prop`, `flat`), `MobileAnim.roc` stub, `tests/mobile/check.sh`, `build.zig`, `scripts/ci.sh` | none | DONE |
| S3 | Animation specs | `MobileAnim.roc`, A1 to A7 | S1 | DONE |
| S2 | Look types and encoders | `Mobile.roc`: types and encoders of 1.3 (with `Hex`, `hex6`, `choices_word`); E1 to E5 | S1 | `bash tests/mobile/check.sh $ROC` passes; apply each mutant of E1 to E5 by hand, see `roc test` fail, revert |
| S4 | Markers, builders, props | `Mobile.roc`: markers (no palette column), builders with `picker`, props with `selected_of`, `on_change`; E6 to E11 | S2 | as S2, with mutants of E6 to E11 |
| S7 | Palette | `Mobile.roc`: `Swatch`, `Palette`, `palette_word`, `palette`, `palette_of`, `accepts_palette` on four markers; E12, E13; proposed default RGB values go in the S7 report for P1 (no new file) | S4 | as S2, with mutants of E12, E13 |
| S5 | Typing checks | `tests/mobile/typing/check.sh`, N1 to N20, O1, O2; `tests/mobile/check.sh` calls it | S4, S7 | `bash tests/mobile/typing/check.sh $ROC` reports 20 failing cases as expected and exits 0; apply the N1 mutant, see it exit 1, revert |
| S6 | Mutants | `tests/mobile/mutants.py` with every mutant of 3.1 and 3.2; `tests/mobile/check.sh` calls it | S5 | `python3 -I tests/mobile/mutants.py` kills all mutants; `git status --short packages/mobile` is empty after it; `zig build mobile-check` passes |

### 4.1 What A2 needs frozen first

| A2 needs | Frozen by | Why |
|---|---|---|
| Encoder names, look type names, static words, `Hex` (2.3) | S2 | the `.typed` rows call them; `roc check` of the generated code fails if one differs |
| `palette_word`, `Palette` field names | S7 | the `palette` row and its record literal in templates |
| `MobileAnim` names | S3 (done) | the directive rows and `arg_sets` |
| Tags and attribute names (2.2) | this spec | the element matrix of the schema; S4 must not change them |

A2 can write `boink.zon` from this spec at once. It needs S2 merged (S3 is done) before its dual compilation tests, and S7 before it tests `palette`. A2 does not need S4, S5 or S6. A change to 2.3 after S2 or S7 merges needs a matching A2 change.

## 5. Decisions (user, 2026-12-15)

| ID | Decision | Where in this spec |
|---|---|---|
| D1 | `picker` is in V1; `todos.steps:24-28` stay in scope | 1.3 marker `Choice`, `picker`, `selected_of`, `on_change`, `choices_word`; 2.1; 2.3; E5, E7, E8, E11; N14 to N16; slices S2, S4, S5 |
| D2 | Typing checks run as staged packages with no platform | 3.2, 3.3 |
| D3 | Checkbox title is a prop for plain text; styled content uses children of the same tag, in V2 | 1.6; `checkbox` not void in the schema |
| D4 | Semantic names with a configurable palette, and a hex form | 1.5; `Hex(U32)`, `Palette`; E4, E9, E12, E13; N17 to N20; slice S7 |
| D5 | New `mobile-check` step, out of `test-roc` | done in S1; 3.3 |
| D6 | Provenance line in `Mobile.roc` and `MobileAnim.roc` | done in S1 |

Open item for P1 (not for A1): the default RGB values of the seven palette tokens. S7 proposes Material 3 baseline values; P1 freezes them in `boink_mobile.h` and `wire-v1.json`. Done in P1: the Material 3 baseline (the defaults of Compose `lightColorScheme()` and `darkColorScheme()`), in the palette table of `packages/mobile/boink_mobile.h` and in `tests/mobile/wire-v1.json`.

Finding: I did not find a `roc test` of `packages/macos/main.roc` in `build.zig` or `scripts/` (its 155 expects pass in about 3 s). The mobile package does not have that gap: S1 wired `mobile-check`.
