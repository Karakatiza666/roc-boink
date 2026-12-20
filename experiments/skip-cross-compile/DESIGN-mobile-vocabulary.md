# Boink mobile — one vocabulary, Android now and iOS later

Design only. **[inferred]** marks proposals, including all rows and examples under a marked heading. Source citations describe the existing implementation. No Android compiler, link or device result is claimed.

**[inferred]** One frontend, `packages/mobile/{main.roc,boink.zon,Mobile.roc,MobileAnim.roc}`, and two native platforms, `platforms/android/` and `platforms/ios/`. Keep separate platform directories even if the native builds must be maintained independently. Both app shells point at the same templates and model, changing only the platform path. `boink` generates the same Roc `App.{ init!, view, ops }` and the same Zig `.tree` adapter emits a common stream. Android links a PIC app archive, adapter and JNI bridge into `libboink_app.so` per ABI for Kotlin/Jetpack Compose Material 3. Later iOS links native archives into a Swift/SwiftUI app that calls C directly. Skip is outside the Android build. Each applier updates a retained mirror and publishes once per batch. Roc owns the model, reconciliation and continuations; hosts own presentation, input and lifecycle. No changes to `packages/core` or `hostlib/engine`.

The precedent is the separation of syntax, vocabulary and output [source: docs/TEMPLATE_TARGETS.md:36] [source: docs/TEMPLATE_TARGETS.md:152] [source: docs/TEMPLATE_TARGETS.md:205]. Follow the implemented platform, including the Linux recording target [source: docs/BOINK_MACOS_HANDOVER.md:62], and the actual handler-in-template protocol [source: platforms/macos/host/Applier.swift:18], rather than the early sketch with `ON` [source: docs/BOINK_MACOS_HANDOVER.md:32].

## 1. `packages/mobile/boink.zon` [inferred]

### Decision: Shape A — one source schema, two derived targets

Blitz already renders the web's `packages/html` vocabulary. Its platform package block points to the common **core** path so the app, HTML and platform agree on nominal types; it does not import a second frontend. [source: platforms/blitz/main.roc:2] [source: platforms/blitz/main.roc:16-23] `blitz` copies `html` at comptime, sets its own name/path, narrows form behavior and the port word list, and refuses unsupported `select` attributes. [source: zig/boink/src/schema.zig:1064-1092]

Follow that pattern. `mobile` is the resolved union, **not a selectable build target**. `android` and `ios` are shallow comptime copies, not two ZON files. Portable `.boink` uses their intersection and must compile unchanged under both. Shape B would have fewer registrations, but one `refused_attrs` list cannot accept an attribute for one host and reject it for the other: neither a refusal nor the attribute checker takes a host discriminator. Shape A costs two target entries and dual-check CI, but requires no new syntax or generator logic. [source: zig/boink/src/schema.zig:299] [source: zig/boink/src/gen.zig:140]

1. In `zig/boink/build.zig:addModules` add only `.{ "mobile_boink", "packages/mobile/boink.zon" }`. In `zig/boink/src/schema.zig` import `const mobile_file: Schema = @import("mobile_boink")`, add `.{ .name="mobile", .s=mobile_file }` to `files` (include sources), then `pub const mobile: Schema = resolve(mobile_file)`. Like Blitz, neither derived value needs an import or raw file entry. [source: zig/boink/build.zig:49-55] [source: zig/boink/src/schema.zig:1035-1040] [source: zig/boink/src/schema.zig:1058]
2. Define `pub const android: Schema` and `pub const ios: Schema` beside `blitz`. For each start `var s = mobile;`, set `s.name` to `"android"` or `"ios"`, set `s.platforms` to the corresponding singleton `&.{"platforms/android"}` or `&.{"platforms/ios"}`, apply the deltas below and return `s`. Append `&android, &ios` to `targets`, leaving HTML first. Do **not** register `&mobile`: first matching path wins, so the base would shadow a derivative and an override could bypass refusals. [source: zig/boink/src/schema.zig:1317] [source: zig/boink/src/schema.zig:1346]
3. `pf: platform "../../../platforms/android/main.roc"` selects `android`; `../../../platforms/ios/main.roc` selects `ios`. Standalone `boink emit --target=android` and `--target=ios` exercise the corresponding profiles. `boink build --target=x64glibc` or a verified Roc machine target forwards that target while selecting the schema from `pf`. Test `named`, `forApp`, `forFile`, LSP and exact target-name diagnostics. [source: docs/BOINK_SCHEMA.md:762] [source: zig/boink/src/main.zig:1111]
4. For bundles add `.android` and `.ios` recognition for `roc-boink-android-…` and `roc-boink-ios-…` in `zig/boink/src/stage.zig`; map the URL arms to `&android` and `&ios` respectively in `schema.forPlatform`. Add two axis-free `main.roc` platforms in `zig/boink/src/flavor.zig`. Extend `zig/boink/src/main.zig`'s missing-ops check to both; handle the enums explicitly in `zig/boink/src/dev.zig` with an unsupported-host error until a runner exists. No platform branches in parsing or lowering. [source: zig/boink/src/stage.zig:76] [source: zig/boink/src/flavor.zig:28] [source: zig/boink/src/flavor.zig:102] [source: zig/boink/src/main.zig:827] [source: zig/boink/src/dev.zig:139]

### Complete top-level field inventory

This table specifies the resolved v1 schema. Empty lists can be omitted in ZON. Tables below expand the nontrivial fields; do not put table abbreviations into ZON. Field definitions: [source: zig/boink/src/schema.zig:640] [source: zig/boink/src/schema.zig:680] [source: zig/boink/src/schema.zig:705] [source: zig/boink/src/schema.zig:737].

| Field(s) | Value |
|---|---|
| `name`, `platforms`, `include` | `"mobile"`, `.{"platforms/android", "platforms/ios"}`, `.{}` (select subscriptions explicitly) |
| `builder`, `closed`, `custom_events` | `.{ .call = "View.node" }`, `true`, `false` |
| `elements`, `attributes` | Element matrix below; globals `.{"id", "width", "height", "aria-label"}` |
| `void_elements` | `.{"text-field", "text-area", "toggle", "checkbox", "slider", "picker", "image", "progress", "divider", "spacer"}`; write leaves as `<… />` |
| `raw_text`, `raw_content`, `hole_free` | Each `.{}`; text-area edits `value`, not children |
| `holes`, `flag_attrs` | `.{ .attr = 11, .live = 12, .flag = 13 }`, `.{}`; two-valued attributes send words even when false |
| `live_value` | Four `{tag, attr="value"}` records: `text-field`, `text-area`, `slider`, `picker` |
| `events` | `.{"click", "input", "change", "blur", "submit", "select", "scroll", "focusin", "focusout"}` |
| `event_values` | `.{}`; all explicit handlers get `Str`, conversions belong to binds |
| `retired_events`, `key_values`, `key_codes` | Each `.{}` |
| `value_events`, `bind` | Refusals and binding rows below |
| `directives`, `arg_sets`, `refused` | `bind` and five animation directives, two sets and unsupported kinds below |
| `pass_prefixes` | `.{}` |
| `subs`, `refused_subs` | Subscription table below; refuse `leave` with reason “Mobile back has no leave guard yet” |
| `typed` | Encoder table below, one record per attribute or tag override |
| `engine`, `lowering`, `awaits` | `"mobile.MobileAnim"`, `.ops`, `true` in v1; explicitly `false` during bring-up until task/settle gate A6 |
| `window` | `.lift` row-count contract below |
| `handler_mods`, `handler_mods_on` | Both `.{}`; dispatch one control action, no browser propagation or pointer lock |
| `handler_mods_doc` | One `{name,doc}` each for `prevent`, `stop`, `capture`, `lock`: “Native control callbacks have no cancellable propagation or pointer capture here” |
| `script_urls`, `refused_attrs`, `content`, `aria` | `.keep`, `.{}`, `null`, `null`; resource names only for images, no HTML grammar or ARIA validation tables |
| `group`, `form` | `.{ .tag = "column" }` (zero spacing/padding), form wiring below |

### Native rendering matrix

The portable surface includes controls built by composition where there is no direct native equivalent. These are proposed mappings, not evidence of device execution. Target iOS 16+ for NavigationStack. `navigation` presents the current route, not a second source of navigation state: drive the shared router via `boink.nav`, translate system Back or a navigation-bar back action to `boink_engine_nav_go(-1)`, and only leave the app screen if it reports no history. Do not mirror a second independently mutable stack. [source: platforms/macos/engine/boink_engine.h:190]

| Element | Android / Compose Material 3 | iOS / SwiftUI |
|---|---|---|
| `navigation` | Scaffold + TopAppBar + Column | NavigationStack + VStack + navigationTitle |
| `column` | Column | VStack |
| `row` | Row | HStack |
| `box` | Box | ZStack |
| `scroll` | Column + verticalScroll | vertical ScrollView + VStack |
| `list` | LazyColumn with keyed items | ScrollView + LazyVStack + keyed ForEach; geometry preferences report viewport |
| `form` | Column + focus/IME handling | VStack + FocusState + onSubmit; avoid Form's implicit scroll |
| `text` | Text | Text |
| `button` | Button, FilledTonalButton, OutlinedButton, TextButton, ElevatedButton | Button with corresponding ButtonStyle |
| `text-field` | TextField / OutlinedTextField, singleLine | TextField / SecureField; use UIKit-backed editor if marked-text preservation requires it |
| `text-area` | multiline TextField | TextEditor with placeholder overlay |
| `toggle` | Switch + label | Toggle with switch style |
| `checkbox` | Checkbox + label | Toggle with custom checkmark ToggleStyle, retaining accessibility state |
| `slider` | Slider | Slider with step 1 |
| `picker` | ExposedDropdownMenuBox + DropdownMenuItem | Picker with menu style and title tags |
| `image` | Image + painterResource | Image from asset catalog |
| `progress` | LinearProgressIndicator (a value), CircularProgressIndicator (busy) | ProgressView(value:), ProgressView(); see "`progress`" below |
| `divider` | HorizontalDivider | Rectangle of specified thickness |
| `spacer` | Spacer | Color.clear with explicit frame, zero intrinsic size |

### `progress`

A native busy indicator and a native bar with a value (0.0.6, Q4 of `docs/KEYFRAMES_DESIGN.md`).

```html
<progress indeterminate aria-label="Loading" />
<progress value={sent} max={total} aria-label="Upload" width={Fill} />
```

| Word | Type | Meaning | macOS |
|---|---|---|---|
| `indeterminate` | no value, or a `Bool` in braces | Busy: the length of the work is not known. `value` and `max` are ignored. `indeterminate={total == 0}` changes a spinner to a bar when the length is known | The same word, with no value. There `value={1}` also starts it |
| `value` | any number type, in braces | The done part of `max`. Not given: 0 | The same word |
| `max` | any number type, in braces | The whole. Not given: 100 | The same word and default; there only `I64` |

| State | Android | iOS | Why this shape |
|---|---|---|---|
| Busy | `CircularProgressIndicator` | `ProgressView()` | The spinner is the one busy indicator that both have. SwiftUI has no busy bar on iOS |
| A value | `LinearProgressIndicator` | `ProgressView(value:)` | The bar is the one indicator of a value that both have. SwiftUI has no ring on iOS |

The part that is drawn, the same in both hosts (`Props.fraction`, the table `progress` of `tests/mobile/wire-v1.json`):

| Input | Drawn |
|---|---|
| `value` from 0 to `max` | `value / max` |
| `value` under 0, or not a number | 0: an empty bar |
| `value` over `max` | 1: a full bar |
| `max` is 0, under 0, or not a number (an infinity is not a number here) | 0: an empty bar. A download of unknown length has a total of 0, and its bar must not look done |
| A literal: `value="3"`, `indeterminate="true"` | The errors TYPED ATTRIBUTE (a number goes in braces) and UNKNOWN VALUE |

| Subject | Rule |
|---|---|
| Wire | Tag `progress`; `value` and `max` are ATTR (kind 11) with the text of an F64; `indeterminate` is the static value "" or BOOL (kind 13), both a presence. A text that is no number is no wire error, because a running app can make a NaN |
| Accessibility | Role, range and value are those of the native view. The name is `aria-label`; the host gives no name of its own |
| Reduced motion | What the OS does. Android with an animator scale of 0 draws a spinner that stands still and asks for no frames. iOS keeps its spinner, as Apple's apps do. The host has no rule of its own |
| Frames | The host has no loop. The spinner of Compose runs while it is composed and the Activity is started, so it ends when its block is gone, when its row leaves a lazy list, and in the background. The bar asks for no frame: a new `value` is drawn at once, with no play |
| Other words | `in:`, `out:`, `transition:`, `animate:`, `pose`, `id`, `width`, `height` as on each element. A leaving spinner turns until its exit ends |
| Color | `primary` of the nearest `palette`. On Android the rest of the bar is the same color at 24 %, because the Material color for it is not in a palette |
| Size | The native size: 40 dp and 240 dp on Android; on iOS about 20 pt, and a bar as wide as the room. A bar has the same width on both with `width`. A spinner keeps its size in a larger `width` or `height` and is in the center, so a busy bar with `width={Fill}` is a small spinner in the middle. A `width` and `height` under 40 dp make it smaller on Android only |

Not in it: a busy bar and a ring with a value (one OS has each of them not), `color` and `size`, a second value (buffered), a play between two values, and a text beside the bar (put a `<text>` there). The builder `Mobile.progress` takes a fixed `max`, and `Mobile.busy` is always busy: in a template both can follow the model.

### Platform-only escape hatches

Use ordinary optional props from the base union in a **host-specific shell**. Compose only: `<button compose-ripple-color="primary">Add</button>`. SwiftUI only: `<image asset="heart" ios-symbol="heart.fill" />`. The portable equivalents are `<button>Add</button>` and `<image asset="heart" />`. Compose customizes Material ripple color; SwiftUI uses `Image(systemName:)` with the asset as fallback when unavailable. These are native API choices, not claims that similar visuals are impossible elsewhere. There is no runtime conditional: a shared file must omit both extensions. A `{#if}` cannot conceal a rejected prop because the checker visits every arm. [source: zig/boink/src/gen.zig:169]

```zig
// android: append to mobile.refused_attrs (empty in v1)
s.refused_attrs = &.{.{ .tag = "image", .attr = "ios-symbol",
    .doc = "SF Symbols require SwiftUI. Use asset on a shared image." }};
// ios: instead append this row
s.refused_attrs = &.{.{ .tag = "button", .attr = "compose-ripple-color",
    .doc = "Material ripple color requires Compose. Use the native button feedback." }};
```

* **Close the dynamic-value gap.** `refused_attrs` only diagnoses flags and literal text, skipping expressions and mixed strings. For each unconditional refusal above, also copy the `elements` slice at comptime and filter the matching `.attrs` in the derived copy, plus that tag's `.typed` row. Freeze the arrays before taking slices as Blitz does for `subs`. This removes invalid completions and makes a hole an unknown attribute under `.closed=true`. Test both diagnostics; keep the base unmodified. Do not filter an attribute when only an `.over` threshold is refused. [source: zig/boink/src/gen.zig:135] [source: zig/boink/src/gen.zig:160] [source: zig/boink/src/gen.zig:12106] [source: zig/boink/src/schema.zig:381]
* `refused` is for directive arguments, not attributes. Keep the common list (e.g. `.{ .arg="row_gap", .doc="AppKit table effects are not mobile transitions. Use in:fade." }`). Android can additionally diagnose `.{ .prefix="in", .arg="symbol_bounce", .doc="SwiftUI symbol effects are unavailable on Android. Use in:scale." }` **only if** the corresponding iOS constructor and spec are added later; do not advertise it in v1. Keep `refused_subs` for unsupported subscription kinds, `handler_mods_on` for event-specific restrictions. If withdrawing a supported sub, remove its `subs` row too. No new schema fields. [source: zig/boink/src/schema.zig:169] [source: zig/boink/src/schema.zig:294] [source: zig/boink/src/schema.zig:356]
* Both derivatives narrow the base port row exactly as Blitz does: copy `mobile.subs`, find `x.word() == "port"` by string equality, set `.check=.words`, `.words=&.{.{ .name="boink.nav", .values=&.{} }}`, give a router-only doc string and assign the frozen slice. No other mobile port producer is specified. All other portable fields stay identical. [source: zig/boink/src/schema.zig:1075]

### Elements, props and events

Each row gives `.name`, builder/marker, `.attrs` **in addition to globals**, and the host event contract. Put the native meaning in `.doc`; only `list` sets `.table = true`. A `row` is also an ordinary horizontal layout outside lists. Use `list` as the single LazyColumn spelling. `id` is a test/semantics identifier, not a reconciliation key; `aria-label` overrides the spoken name. `—` means none.

| Tag → Compose | Builder / marker | Local attributes | Event → payload |
|---|---|---|---|
| `navigation` → Scaffold, body Column consuming inner padding once | `navigation` / `Navigation` | `title`, `background` | — |
| `column` → Column | `column` / `Column` | `spacing`, `padding`, `align`, `arrangement` | — |
| `row` → Row | `row` / `Row` | `spacing`, `padding`, `align`, `arrangement` | `select` → empty on row activation; `focusin`, `focusout` → empty for window pinning |
| `box` → Box, overlay in child order | `box` / `Surface` | `padding`, `fill`, `radius`, `placement` | — |
| `scroll` → vertically scrollable Column | `scroll` / `Scroll` | `spacing`, `padding`, `align` | — |
| `list` → LazyColumn | `list` / `ListBox` | `spacing`, `padding`, `row-height` | `scroll` → `FIRST COUNT` in rows |
| `form` → Column with submit scope | `form` / `Form` | `spacing`, `padding`, `align` | `submit` → empty |
| `text` → Text of joined text children | `text` / `Text` | `text-style`, `font-size`, `weight`, `color`, `text-align`, `max-lines`, `overflow` | — |
| `button` → Material button with child content | `button` / `Button` | `variant`, `enabled`, `submit`, `compose-ripple-color` (Android only) | `click` → empty |
| `text-field` → single-line TextField | `text_field` / `TextField` | `value`, `label`, `placeholder`, `enabled`, `invalid`, `field-style`, `keyboard`, `maxlength` | `input` → full text; `blur` → empty |
| `text-area` → multiline TextField | `text_area` / `TextArea` | `value`, `label`, `placeholder`, `enabled`, `invalid`, `field-style`, `max-lines`, `maxlength` | `input` → full text; `blur` → empty |
| `toggle` → Switch | `toggle` / `Toggle` | `title`, `checked`, `enabled`, `invalid` | `change` → `true` or `false` |
| `checkbox` → Checkbox | `checkbox` / `Checkbox` | `title`, `checked`, `enabled`, `invalid` | `change` → `true` or `false` |
| `slider` → Slider | `slider` / `Slider` | `min`, `max`, `value`, `enabled`, `invalid` | `input` → rounded base-10 whole number |
| `picker` → ExposedDropdownMenuBox | `picker` / `Choice` | `choices`, `values`, `value`, `label`, `enabled`, `invalid` | `change` → selected title |
| `image` → Image, packaged drawable | `image` / `Image` | `asset`, `scaling`, `ios-symbol` (iOS only) | — |
| `progress` → Linear/CircularProgressIndicator | `progress`, `busy` / `Progress` | `value`, `max`, `indeterminate` (built in 0.0.6; see "`progress`" below) | — |
| `divider` → HorizontalDivider | `divider` / `Divider` | `thickness`, `color` | — |
| `spacer` → Spacer | `spacer` / `Spacer` | — | — |

Use `title` for an optional navigation bar or toggle label. Defaults: wrap size, start/top alignment, no gaps, native theme colors/typography, enabled, unchecked, valid, filled controls, slider 0–100, linear progress 0/100, image fit. Apply size, rounded clip/background, then content padding; `spacing` only for packed arrangements. No implicit weights. A submit button dispatches its own click if present, then submits the still-mounted enclosing form once; single-line IME Done submits, multiline Return inserts a newline. A child action must not also select its row.

`events` is a global name list, **not** a per-element allow-list. Use `value_events` as a negative list: one `.{ .tag = "…", .events = .{"click"}, .doc = "…" }` for each of the six editable tags, naming its actual event and bind. Other known but misplaced events are not guaranteed diagnostics. `event_values` cannot make `change` globally Bool because picker titles also use it. [source: zig/boink/src/schema.zig:667] [source: packages/macos/boink.zon:103]

### A+ and wire grammar

For `foo_word` below emit `.value = "Mobile.foo_word({value})", .module = "mobile.Mobile"`. Use `.tag` for the indicated overrides. Enumerations list **all** `.words`; map PascalCase constructors to the listed lower-kebab words (`SpaceBetween` → `space-between`). For open numeric/compound grammars require braces via `.static = false` rather than accepting unchecked literals. Plain strings (`id`, `aria-label`, `title`, `label`, `placeholder`, `asset`, text and picker `value`) use normal string lowering. `values` is a bind companion, not an encoded list sent to Kotlin. The compiler already maps expression errors and checks static words [source: docs/BOINK_SCHEMA.md:887] [source: packages/macos/boink.zon:401].

| Name(s) | Roc type → encoder | Wire / static words |
|---|---|---|
| `width`, `height` | `Length` → `length_word` | `Wrap`, `Fill`, `Fixed(U32)`, `AtLeast(U32)`, `AtMost(U32)` → `wrap`, `fill`, `fixed:N`, `min:N`, `max:N`; static `wrap`, `fill` only |
| `padding` | `Insets` → `insets_word` | `All(n)`, `Axes({horizontal,vertical})`, `Each({start,top,end,bottom})` → four space-separated U32 logical units in start/top/end/bottom order |
| `spacing`, `radius`, `thickness`, `row-height` | `U32` → `unit_word` | decimal logical units; row-height positive |
| `font-size` | `U32` → `font_unit_word` | positive decimal scalable units |
| `maxlength`, `max-lines` | `U32` → `count_word` | decimal count; positive line count; empty maxlength means unlimited |
| `align` on `column`, `form`, `scroll` | `HorizontalAlign` → `horizontal_align_word` | `start`, `center`, `end` |
| `align` on `row` | `VerticalAlign` → `vertical_align_word` | `top`, `center`, `bottom` |
| `arrangement` | `Arrangement` → `arrangement_word` | `start`, `center`, `end`, `space-between`, `space-around`, `space-evenly` |
| `placement` | `Placement` → `placement_word` | `top-start`, `center`, `bottom-end` |
| `fill`, `background`, `color` | `Color` → `color_word` | `primary`, `on-primary`, `surface`, `on-surface`, `secondary`, `error`, `outline`, `transparent` |
| `compose-ripple-color` on `button` | `Color` → `color_word` | same words as `color`; Android extension |
| `ios-symbol` on `image` | `Str` → `symbol_word` | exact nonempty UTF-8 system symbol name; literal or expression; iOS extension |
| `text-style` | `TextStyle` → `text_style_word` | `display-large`, `headline-medium`, `title-large`, `body-large`, `body-medium`, `label-large`, `label-small` |
| `weight` | `Weight` → `weight_word` | `normal`, `medium`, `semi-bold`, `bold` |
| `text-align` | `TextAlign` → `text_align_word` | `start`, `center`, `end`, `justify` |
| `overflow` | `Overflow` → `overflow_word` | `clip`, `ellipsis` |
| `variant` | `ButtonVariant` → `button_variant_word` | `filled`, `tonal`, `outlined`, `text`, `elevated` |
| `field-style` | `FieldStyle` → `field_style_word` | `filled`, `outlined` |
| `keyboard` | `Keyboard` → `keyboard_word` | `text`, `number`, `email`, `phone`, `password` (also obscure display) |
| `enabled`, `checked`, `invalid` | `Bool` → `bool_word` | `true`, `false`; `invalid` expression-only to match form wiring |
| `submit` | presence only, `.words = .{""}` | bare `submit` |
| `indeterminate` | presence, or a `Bool` hole (`flag_attrs`, kind 13) | bare `indeterminate` |
| `min`, `max`, `value` on `slider` | `I64` → `number_word` | signed decimal; kind 12. Require min < max |
| `max`, `value` on `progress` | any number type → `amount_word` | the text of an F64; kind 11; expression only. The rules of the drawn part are in "`progress`" below |
| `choices` | `List(Str)` → `choices_word` | newline-joined unique nonempty titles without CR/LF; empty string = empty list |
| `scaling` | `ImageScaling` → `image_scaling_word` | `fit`, `crop`, `fill-bounds`, `inside` |

Example expansion: `.{ .name = "align", .tag = "row", .module = "mobile.Mobile", .value = "Mobile.vertical_align_word({value})", .words = .{"top", "center", "bottom"}, .doc = "Mobile.VerticalAlign" }`. `<row align={Top}>` calls that encoder; `<row align="start">` is an unknown value. Validate semantic ranges and cross-attribute constraints after the batch, not halfway through a sequence of `ATTR`s. Report malformed input in debug, use safe defaults in release. Keep slider bounds within exactly representable Float integers for v1.

### `bind`, `form`, `window`

Expand one row per tag. Patterns below use literal schema substitutions. Mirror the order and `.types` specializations of [source: packages/macos/boink.zon:248] and the choice/title encoding [source: packages/macos/Mac.roc:1224].

| `.tag` / `.name` | `.hole`, `.event` | `.value` → `.decode` and extras |
|---|---|---|
| `text-field`, `text-area` / `value` | 12, `input` | default Str, identity both ways |
| `slider` / `value` | 12, `input` | `.types=.{.number}`, `{value}.to_str()` → `Bind.value({ev}, {value})`; `import core.Bind`; refuse `.str,.entry,.value,.bool,.list` with a number-field diagnostic. Bind uses its own encode path, independent of one-way I64 props |
| `picker` / `value` | 12, `change` | default Str title, identity |
| `picker` / `value` | 12, `change` | `.types=.{.value,.number,.bool}`, `.attr="values"`, `.options_attr="choices"`, `import core.Bind`; `Bind.choice_title({options}, {attr}, {value})` → `Bind.choice({ev}, {options}, {attr}, {value})`; equal list lengths; refuse `.entry,.list` |
| `toggle`, `checkbox` / `checked` | **11**, `change` | `if ({value}) "true" else "false"` → `{ev} == "true"` |
| any / `group` | refusal | suggest picker for single choice, checked for independent flags |

`live_value` controls receive PROP on dynamic edits. Keep `checked` an ATTR, including `"false"`; it is never a presence flag. On equal PROP echoes preserve IME composition, selection and cursor; reconcile any changed value without dispatching another edit. [source: packages/macos/boink.zon:89] [source: packages/macos/Mac.roc:788]

* `form`: `.blur="blur"`, `.invalid="invalid"`, `.focus="[invalid]"`, `.container="form"`, `.choice` tag records for `toggle`, `checkbox`, `slider`, `picker`. Copy the `maxlength` constraint expression with `.on` for both text controls. Map `invalid="true"` to error semantics; run the requested first-invalid focus after layout. A draft edit touches a choice immediately and a text field on blur. [source: packages/macos/boink.zon:266]
* `window`: `.mode=.lift`, `.spacers=.{.{.tag="list-gap", .hole=11, .name="rows"}}`, `.scroll="scroll"`, `.pin=.{.in="focusin", .out="focusout"}`, `.parents=.{"list"}`, `.types=.{"Lift.Window", "Mobile.ListWindow"}`. A keyed windowed each is the only child; one element per item, conventionally `row`. Internal `list-gap` is not a public tag. A gap contributes N logical slots, including between a pinned row and the viewport. Use equal-height placeholders (`row-height`, default 56 logical units in window mode), not N allocated nodes. Coalesce changed `FIRST COUNT` after layout. Ordinary LazyColumn can use variable-height children and mounts all logical blocks; windowing additionally bounds Roc blocks. [source: packages/macos/boink.zon:465] [source: platforms/macos/engine/boink_engine.h:96] [source: zig/boink/src/gen.zig:9619]

### Directives and subscriptions

`directives`: `.{ .prefix="bind", .form=.bind }`; all others `.form=.static`, `.arg="MobileAnim.{arg}"`, with `.call`, `.attr`, `.arg_set` as below. Options must not depend on model state. [source: packages/macos/boink.zon:290]

| Prefix | Call | Attribute | Set / modifiers |
|---|---|---|---|
| `transition` | `MobileAnim.transition` | `data-boink-t` | `anim`: local (default), global, always |
| `in` | `MobileAnim.intro` | `data-boink-in` | same |
| `out` | `MobileAnim.outro` | `data-boink-out` | same |
| `animate` | `MobileAnim.animate` | `data-boink-animate` | `animate`: always; `.place=.each_item_root` |
| `play` | `MobileAnim.play` | `data-boink-play` | `anim`: forever, alternate, always |

`arg_sets`: `anim` = `fade`, `fly`, `slide`, `scale`; `animate` = `flip` (set `.no_row` explaining that lazy list moves use stable keys and native placement). `global` and `always` invoke same-named methods. `refused`: one `.arg` + explanatory `.doc` per `css`, `draw`, `blur`, `crossfade`, `fold`, `row_fade`, `row_slide`, `row_gap`, `swap`, `disclose`; suggest `fade` or keyed placement. Sets are completion data, not a guarantee of exhaustive checking. [source: packages/macos/boink.zon:354] [source: packages/macos/boink.zon:386]

`subs` expands the following records, retaining core order numbers. Do not automatically include future core subscriptions. [source: packages/macos/boink.zon:485]

| `.kind` | `.order` | Other fields / ownership |
|---|---:|---|
| `port` | 1 | `.arg="name", .event=.arg`; both target copies restrict to `boink.nav` |
| `every` | 2 | `.arg="ms", .check=.int, .unit="milliseconds"`; host schedules recurring fire and cancels on UNSUB |
| `task` | 5 | `.tag="effect", .arg="name", .task=true`; adapter-owned, no host SUB. Enable at A6 |
| `media` | 6 | `.arg="feature", .check=.words`, one word `prefers-color-scheme` with `.values=.{"dark","light"}`; initial and changed value |
| `title` | 8 | `.text=true`; last mounted title sets screen title, independent of navigation bar |

## 2. `packages/mobile/` vocabulary [inferred]

`main.roc` exports `[Mobile, MobileAnim]`, imports `core: "../core/main.roc"` and pins the same Roc nightly as the platform. The app names the package `mobile`. Keep the builders as a type-checked reference for template output; templates use `View.node` and encoders directly. [source: packages/macos/main.roc:6] [source: packages/macos/Mac.roc:25]

* `Mobile :: [].{ … }`: define the look types and public encoder methods exactly as in §1. `Prop(s,w) := List(Attr(s))` exposes `attrs`, `one`, `static`, `all`; `flat` concatenates attrs in order. Every marker in the matrix is an opaque empty kind. Give markers only their allowed methods, e.g. `accepts_align_x` on Column/Form/Scroll, `accepts_align_y` on Row, `accepts_field` on TextField/TextArea, `accepts_check` on Toggle/Checkbox, `accepts_control` on all enabled controls. Use `where [w.accepts_spacing : w -> {}]` etc.; `width`, `height`, `id`, `aria_label` are unrestricted. [source: packages/macos/Mac.roc:341] [source: packages/macos/Mac.roc:697]
* In the matrix, builders through `button` take `(List(Mobile.Prop(s, Marker)), List(View(s))) -> View(s)`, emit `View.node(tag, flat(props), children)`. Leaves take just the typed props and pass `[]` for children. Convenience builders `submit_button(props, children)`, `busy(props)` add static `submit=""`, `indeterminate="true"` respectively. Prop functions are the snake_case spelling of attributes except `align_x`, `align_y`, `min_value`, `max_value`, `slider_value`, `progress_value`, `field_value`, `selected`; use `choices` for titles and keep typed lookup in Roc. Provide `enabled_of`, `checked_of`, `invalid_of`, `value_of`, `selected_of`, `number_of`, `progress_of`, `color_of`, `aria_label_of` using `Hole` and `View.str_fn`; event helpers `on_click`, `on_input`, `on_change`, `on_blur`, `on_submit`, `on_select` preserve the Str contract. [source: packages/macos/Mac.roc:555] [source: packages/macos/Mac.roc:780]
* `ListWindow : Lift.Window`, `list_window(rows) = { ..Lift.window(1, rows), stripe: 1 }`; `each_window(props, lens, key, win, item)` uses `Lift.window_scroll`, `Lift.each_window` and a `list-gap` builder stripping the synthetic `px` suffix. [source: packages/macos/Mac.roc:587]
* `MobileAnim :: { spec : Str }` provides `text`, `intro`, `outro`, `transition`, `animate`, `always`, `global`, and the five public constructors in §1. Use the Mac keyframe subset: milliseconds, logical-unit offsets, unitless opacity/scale, percent-escaped frames; `fade` linear, other defaults OutCubic, duration 400 and delay 0. `slide` scales one axis without relayout. `flip` uses relative shift. Reduced motion completes immediately unless `always`. [source: packages/macos/MacAnim.roc:22] [source: packages/macos/MacAnim.roc:282] [source: packages/macos/MacAnim.roc:338]
* `expect` every encoder branch against literal words, including `length_word(Fixed(48)) == "fixed:48"`, `insets_word(Axes({ horizontal: 8, vertical: 4 })) == "8 4 8 4"`, `choices_word(["Low", "High"]) == "Low\nHigh"`, `bool_word(Bool.False) == "false"`. Assert `MobileAnim.fade({}).text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0}"`, modifier idempotence and emitted Static names. Use `View.render` and TestHost for typed prop erasure, toggles, gap counts and pinned rows; negative checks for wrong marker/axis. [source: packages/macos/Mac.roc:1463] [source: packages/macos/Mac.roc:1561]

## 3. Shared wire and `platforms/android/engine/` [inferred]

### Normative `packages/mobile/boink_mobile.h` v1

Install this header next to the unmodified `boink_engine.h` for **both** SDKs. It includes that header, defines `BOINK_MOBILE_WIRE_VERSION 1`, declares no new engine functions and documents §1's complete tag, grammar, event, subscription and animation tables as normative protocol comments plus constants for names, enum tokens, units and defaults. Use one checked-in set of conformance vectors `tests/mobile/wire-v1.json` (tag, name, wire bytes, decoded semantic value or error). Check schema coverage, Roc encoder outputs, Kotlin and Swift decoding against it. Carry version in the build manifest and fixture header, never as an extra op. Require matching versions at packaging; change version and vectors together for incompatible semantics. The engine header remains authoritative for record bytes and lifetime. [source: platforms/macos/engine/boink_engine.h:31]

| Wire rule | Required interpretation on both hosts |
|---|---|
| Syntax | Exact case-sensitive ASCII names/tokens, UTF-8 content without normalization, base-10 integers with optional leading minus only for signed values, no separators, `true`/`false` only. Absent uses defaults; empty is distinct (e.g. `submit` presence). Same decoder for static ATTRDEF and dynamic ATTR/PROP. Never parse locale-formatted numbers. |
| Geometry | One logical unit = 1 dp / 1 pt. `fixed:48` sets both bounds, `min:48` or `max:48` sets one. `fill` expands only on a bounded axis; otherwise wrap. `padding="4 8 4 8"` is start, top, end, bottom; start/end follow reading direction. `spacing=8` inserts 8 units between packed children, no outer gap. `align` is cross-axis; `arrangement` main-axis; divide free space for between/around/evenly with end gaps 0, half interior, or full interior respectively. |
| Text | One scalable unit = 1 sp / 1 Dynamic-Type-scaled point. `weight` is font weight only: normal 400, medium 500, semi-bold 600, bold 700. Style words in table order map to Material displayLarge/headlineMedium/titleLarge/bodyLarge/bodyMedium/labelLarge/labelSmall and SwiftUI largeTitle/title/title2/body/callout/headline/caption. Explicit size and weight override style. `maxlength` counts Unicode scalar values after composition commit, never truncate inside a scalar. |
| Color | Resolve semantic tokens at render time in light/dark mode. In table order use Material primary/onPrimary/surface/onSurface/secondary/error/outline/transparent; on iOS accent/contrasting accent foreground/systemBackground/label/secondaryLabel/systemRed/separator/clear. Use a contrast-tested foreground for the chosen accent. No platform color objects on the wire. |
| Images and controls | Shared `asset` key maps via packaged drawable/asset manifest. `fit` preserves aspect, `crop` fills and clips, `fill-bounds` stretches, `inside` fits without upscaling. Picker wire is the title; slider rounds ties toward positive infinity. Empty action payload = zero bytes. Equal text PROP must preserve marked text. Progress `indeterminate=true` ignores the fraction. |
| Collections and motion | Row counts, pinning, handler tokens, leave acknowledgement and keyframe units follow §§1–3. Both hosts receive the original `column`, `row`, etc. tags with no AppKit `ui-` prefix. Motion settings can change playback but never remove the obligation to acknowledge LEAVE. |

Parity means identical encoded commands and semantic state for identical inputs, not identical native fonts, measured pixels or animation timing.

### Reuse boundary

| Part | Decision |
|---|---|
| `platforms/macos/engine/{adapter.zig,ops.zig,nav.zig,boink_engine.h}` | Reuse byte-for-byte. Stage these files into the Android engine build directory with Zig `addWriteFiles` alongside Android sources, preserving relative imports and one Zig identity per file. Install the same header for JNI. `Adapter(Real)` and `Adapter(Fake)` use the same `boink_engine` module from `hostlib/engine/root.zig`. No Swift module map, new op or separate Android protocol. [source: platforms/macos/engine/adapter.zig:5] [source: platforms/macos/engine/adapter.zig:45] |
| `root.zig` | Android-owned adaptation. Retain `Real`, comptime ABI checks, erased calls, model/drop ownership, hosted exports, single-thread/non-reentry guard, C exports and test-entry switch. Replace Darwin assumptions and connect local tasks, worker and dev implementations. [source: platforms/macos/engine/root.zig:28] [source: platforms/macos/engine/root.zig:39] [source: platforms/macos/engine/root.zig:636] |
| `roc_platform_abi.zig` | Regenerate from Android `main.roc` with pinned ZigGlue; register `android` in `scripts/glue.sh` table and platform validation. Check regeneration diff in CI. Follow generated release rules, including owned lists, boxes and replies. [source: scripts/glue.sh:25] [source: platforms/macos/engine/roc_platform_abi.zig:6] |
| `tasks.zig`, `workers.zig`, `dev.zig` | Adapt locally; tasks import local ABI/root and `sched`, `store`, nav and workers. Reuse task ownership, cancellation, writers, deferred writes, timer wake, pending-block settlement. Start with worker refusal (job id 0, release closure), dev off. No assumption that Darwin pthread declarations or desktop file polling work in an APK. [source: platforms/macos/engine/tasks.zig:54] [source: platforms/macos/engine/workers.zig:74] [source: platforms/macos/Host.roc:81] |
| `linux_host.zig`, `adapter_test.zig`, `nm_check.zig` | Adapt test driver/fixtures and assertions for mobile tags and ELF. Linux exercises the Android root with Linux libc; actual Android cross-link is a separate gate. [source: platforms/macos/engine/linux_host.zig:1] [source: build.zig:649] |

**Scheduler blocker:** current `platforms/dvui/host/fiber.zig` explicitly permits x86_64 Linux or aarch64 Darwin only; the Linux guard has architecture-specific contexts. [source: platforms/dvui/host/fiber.zig:23] [source: platforms/dvui/host/guard.zig:159] [source: platforms/macos/engine/tasks.zig:2] For Linux tests use the existing scheduler module. For Android supply an Android-local `sched` module staging the compatible scheduler with local `fiber.zig`/`guard.zig`. Validate context switch and preserved registers (including Android arm64 reserved x18), dynamic page size, stack/canary, suspend/resume and cancellation on both ABIs. Do not install a desktop process-wide signal handler over ART. Start with guarded stacks and checked host entry; keep JNI calls off alternate stacks by queueing callbacks until return. A build that only links a synchronous stub must set `.awaits=false` and omit the effect sub. A6 requires real scheduling; no silent task success. No edit to DVUI or shared engine.

**Runtime:** define `roc_alloc`, `roc_dealloc`, `roc_realloc`, `roc_dbg`, `roc_expect_failed`, `roc_crashed` and ZigGlue `RocHost` helpers once. Link Android bionic via the NDK sysroot, not libSystem or glibc. Verify 16-byte alignment for both heaps and after realloc on both LP64 targets; honor requested alignment, use tracked aligned allocation/copy/free if the guarantee is insufficient. Check OOM, panic and fatal paths; log with length-aware conversion and terminate on fatal. Use NDK declarations for clocks/pthreads. [source: platforms/macos/engine/root.zig:66] [source: platforms/macos/engine/root.zig:100] [source: platforms/macos/engine/root.zig:186] [source: platforms/macos/engine/roc_platform_abi.zig:24]

### C/JNI handoff contract

* Each record is nine native-endian `uint32_t`s, size 36, alignment 4: `code,a,b,c,d,s1_off,s1_len,s2_off,s2_len` at offsets 0 through 32 in steps of four. `0` is root, `0xffffffff` NONE. Strings are UTF-8 **byte** slices, not JNI modified UTF-8 or NUL-terminated strings. Use byte arrays or bounded direct buffers, unsigned bounds arithmetic, and copy retained data before clear. [source: platforms/macos/engine/ops.zig:7] [source: platforms/macos/engine/boink_engine.h:107]
* On the main thread call `boink_engine_start`, then for each turn exactly one mutation (`dispatch`, `fire`, `timer`, `left`, navigation or completion), read `boink_engine_ops(&count)` and `boink_engine_arena(&bytes)`, apply in order, `boink_engine_ops_clear`, then process queued events. Never retain native pointers across turns. Serialize one live engine; detach/reattach the mirror across Activity recreation, cancel scheduled callbacks on final teardown and call `boink_engine_deinit` once. [source: platforms/macos/engine/boink_engine.h:8] [source: platforms/macos/engine/boink_engine.h:181] [source: platforms/macos/engine/boink_engine.h:226]
* TEMPLATE gives prototype/handler/slot counts. Read each PROTO with its ATTRDEFs, then HANDLERs then SLOTs. CLONE `(template,base,before,block)` instantiates `base+proto`; dispatch `(block, HANDLER.b, payload, len)` by proto and event, **no ON**. Apply TEXT/ATTR/PROP/BOOL before publishing; MOVE/REMOVE operate on sibling ranges and subtrees, not contiguous numeric handle intervals. Keep offscreen values. Use stable row identities across MOVE, invalidate stale events on removal/reuse. [source: platforms/macos/engine/ops.zig:12] [source: platforms/macos/engine/boink_engine.h:55]
* SUB/UNSUB keyed by `(block,index)` use `fire`; TIMER/TIMER_CANCEL keyed by id use `timer` (reassemble low/high ms; reserve `0xfffff` for tasks). `boink_host_now` returns Unix epoch ms. Adapter starts effect tasks itself; settlement emits ordinary tree records. INTRO/LEAVE/REVIVE/FLIP retain leaving nodes until `left(block)` after completion, even for skipped animations (queue immediately); cancel completion on revival. [source: platforms/macos/engine/adapter.zig:24] [source: platforms/macos/engine/adapter.zig:53] [source: platforms/macos/engine/ops.zig:32] [source: platforms/macos/engine/boink_engine.h:298]
* JNI shim supplies `boink_host_{fatal,log,now,http_start,http_cancel,work_wake,storage_write,save,pointer}` as required by the header. Start with log/time and timers; unsupported HTTP/save requests complete with documented failure outside the active turn, storage explicitly session-only, worker wake and pointer operations unreachable until supported. Never leave a waiting reply hanging. Android Back may use `boink_engine_nav_go(-1)` and fall through when it returns 0. [source: platforms/macos/engine/boink_engine.h:190] [source: platforms/macos/engine/boink_engine.h:289] [source: platforms/macos/Host.roc:29]

## 4. Roc platform and native linking [inferred]

Mirror the **current** `App` contract, not the historical separate requirements. [source: platforms/macos/main.roc:7] [source: platforms/macos/main.roc:25] [source: platforms/macos/main.roc:38] [source: platforms/macos/main.roc:51]

| `platforms/android/main.roc` section | Contents |
|---|---|
| header | `platform ""`, `requires { [Model : model] for main : App(model) }`, `exposes [Worker]`; carry `Worker.roc` for the same public shape |
| `packages` | `core: "../../packages/core/main.roc"`, `roc: "nightly-2026-11-30-67e986d"` (advance with repo pin). App imports this same nominal core and `mobile: "../../../packages/mobile/main.roc"` |
| `provides` | For each of `drop_diff, drop_hole, drop_keys, drop_model, drop_str, inspect, keep_load, keep_save, render, view`, map `"roc_NAME": NAME_for_host`; also `"roc_init": init_for_host!` |
| `hosted` | For each of `call, cancel, cancel_key, dev, edit, env, fail, log, model, settle, start, timer, work, work_take, write`, map `"roc_NAME": Host.NAME!` |

`Host.roc` mirrors `Host :: [].{ … }` signatures exactly: boxed model/env replies for timer/fail, `call!` returns `{status:U16,num:U64,text:Str,body:List(U8)}`, `write!` takes block, mode and boxed writer, `start!` owns its boxed task, `settle! : U32, Box(Template(a)) => {}`. Preserve `ctx_for`, `await_for`, static `roc_render`, `Template.settled_await_checked`, and the `ops` requirement. No Java objects cross the Roc ABI. [source: platforms/macos/Host.roc:21] [source: platforms/macos/Host.roc:48] [source: platforms/macos/Host.roc:74] [source: platforms/macos/main.roc:16]

**Later iOS:** `platforms/ios/{main.roc,Host.roc,Worker.roc}` uses every section above unchanged except `targets:`. Retain `x64glibc` for parity and add app-only Archive rows for verified iOS device and simulator tokens (logical targets arm64 iOS and arm64 iOS Simulator). Regenerate iOS ZigGlue separately. Stage the same adapter, ops, nav and headers; use a Darwin runtime root verified against iOS rather than importing AppKit. Swift reads the C buffers in `platforms/ios/host/Applier.swift` on MainActor, follows the reference's handler lookup and batch ordering, and publishes an observable SwiftUI mirror. No second encoder, schema, template or navigation model. iOS must pass the shared tasks, forms, windowing and animation gates before claiming v1 support. [source: platforms/macos/host/Applier.swift:1] [source: platforms/macos/host/Applier.swift:12]

**Provisional Android `targets:` sketch, not validated Roc identifiers.** First two keys are logical triples pending the independent Roc probe; replace with verified compiler tokens in both platform and script. Preserve the archive-only Linux target even when Android entries cannot yet parse. [source: platforms/macos/main.roc:67] [source: platforms/macos/main.roc:79]

```text
targets: {
    inputs_dir: "targets/",
    aarch64-linux-android: { inputs: [app], output: Archive },
    x86_64-linux-android:  { inputs: [app], output: Archive },
    x64glibc:             { inputs: [app], output: Archive },
}
```

| Zig target | NDK Clang `--target` (API 26 proposal) | Gradle `jniLibs` directory |
|---|---|---|
| `aarch64-linux-android` | `aarch64-linux-android26` | `arm64-v8a` |
| `x86_64-linux-android` | `x86_64-linux-android26` | `x86_64` |

Roc produces only PIC app objects in an archive. Zig builds a PIC static `libboink_engine.a` per target. NDK Clang links JNI objects and both archives as a group with `-shared -Wl,-z,defs -Wl,-z,max-page-size=16384 -llog` and SONAME `libboink_app.so`; use the same minimum API as Gradle. Check ELF machine, LOAD alignment, no TEXTREL, bionic-only compatible dependencies, required JNI/engine exports, no unresolved Roc/host symbols and no test entries. Kotlin loads `boink_app` once. No Darwin stubs or executable link.

**If Roc cannot target Android:** keep `targets:` Linux-only for development. Probe a matching-architecture PIC freestanding app object/archive from Roc, inspect relocations, calling convention, TLS and undefined symbols, and accept it only after NDK link and real runtime tests on that ABI. Never relabel a glibc executable. If that fails, gate shipping on Roc backend support; Linux recording, adapter cross-build and JNI fixture replay remain independently useful.

## 5. Tests, tooling and CI [inferred]

The reference registers engine and Linux steps separately, tests the actual app archive, and diffs recorded transcripts. [source: build.zig:618] [source: build.zig:645] [source: build.zig:695] [source: build.zig:737] [source: scripts/macos.sh:26] [source: .github/workflows/macos.yml:118]

* **Compiler:** `tests/boink/target_mobile` (counter, path selection), `target_mobile_typed` (every tag, encoder and static word), `target_mobile_bind` (typed slider/picker and forms), `target_mobile_window`, `target_mobile_anim`, `target_mobile_await`. Check emitted `.roc`/`.roc.map` byte-for-byte and `roc check`/expects. Add `err_target_mobile_*` with `messages.txt` for foreign tag, bad prop/word/event, click on toggle, bad bind/modifier, multi-root list item, misplaced flip; `check_map_mobile/report.txt` for `width={320}` at original line. Extend `scripts/boink-test.sh` example glob to `examples/android/*/`. Verify existing targets' outputs. [source: scripts/boink-test.sh:4] [source: scripts/boink-test.sh:181]
* **Build graph:** register `addAndroidEngine(b)` and `addAndroidLinux(b, roc)` beside macOS. `android-engine-test` runs native Fake replay (including Android window fixture), header size/offset parity, ZigGlue drift and allocator tests. `android-linux` installs `zig-out/android-linux/libhost.a`; `android-linux-test` builds `examples/android/{counter,controls,rows,fade,tasks}_tpl/app.roc` with `boink build --target=x64glibc`, links the recording host, runs `tests/android/NAME.steps`, diffs `.out` (`-Dandroid-only=NAME`, explicit `-Dandroid-update`). `android-engine -Dandroid-abi=arm64-v8a|x86_64` installs separate archives under `zig-out/android/<abi>/` and the canonical header. Keep NDK discovery lazy so Linux tests need no SDK. [source: build.zig:651] [source: build.zig:710] [source: build.zig:788]
* **Recording sink:** `platforms/android/engine/linux_host.zig` exposes test entries only in tests. Replay `start`, `click`, `fill`, `toggle`, `choose`, `submit`, `send`, `advance`, `select`, `type`, `caret`, `left`, `left late`, `dump`, `render`. Assert static render versus normalized mirror after stable turns, exact op counts and handler destinations; exercise Unicode/NUL bytes, equal-value edits, reorder with pinned focus, subscription teardown, fake-time cancellation, await success/stale settlement and revive-before-left. Export selected raw batches plus expected trees for JVM decoder parity. This proves protocol behavior; IME and actual layout require Compose tests. [source: platforms/macos/engine/linux_host.zig:13] [source: platforms/macos/engine/linux_host.zig:57]
* **Entry points:** `scripts/android.sh versions`, `engine ABI`, `linux-test`, `build APP ABI`, `nm SO`, `apk APP`, `run APP`. Resolve pinned tools, build in `.tmp/android/APP/ABI`, stage verified libraries in generated `jniLibs/<abi>`, invoke Gradle only for APK and adb only for deployment. `templates/new/android/{app.roc,Counter.boink,README.md}` uses `{{roc-boink-android}}`, `{{roc-boink-core}}`, `{{roc-boink-mobile}}` for platform, core and vocabulary; use the type alias `Model : Counter.Model`, `main = App.{ init!, view, ops }`, `ops = Counter.ops`. Use a local manifest fixture until matching bundles exist. Template directories are auto-discovered. [source: zig/boink/build.zig:67] [source: templates/new/macos/app.roc:1] [source: zig/boink/src/new.zig:101]
* **CI:** `.github/workflows/android.yml` Linux steps `android-schema`, `android-glue`, `android-engine-test`, `android-linux-test`, `android-new`; NDK matrix `android-engine`, `android-link`, `android-nm`; JVM `android-batch-replay`, `android-apk`; final `android-emulator` and `android-device`. Archive symbol reports, transcript diffs and APKs. A missing Roc target blocks link/release, not a green synthetic device test.

### One producer, two consumers: `mobile-parity`

1. Add `tests/boink/target_android` and `target_ios` selection fixtures referencing the **same** `tests/boink/target_mobile/Counter.boink`. Stage each in the same relative location with only `pf` changed. Compare generated Roc and maps byte-for-byte. Test path selection now even before the iOS platform links. Do not regenerate separate expected outputs by host.
2. `zig build mobile-parity` records `tests/mobile/parity/<case>/turns.bin` once via Android's real Linux adapter. Use fixed startup flags, model, locale-independent inputs, clock, viewport, media values and completion order. File: ASCII `BMOB`, little-endian u32 version and turn count, then each turn's u32 record count, u32 arena byte length, `count × 36` record bytes and exact arena bytes copied before clear. Store input steps and canonical `state.jsonl` alongside. Compare regenerated bytes to the single golden; require deterministic unused fields. Cover all portable tags, non-ASCII edits, false checked, option mapping, keyed moves, pinned windows, timers, cancelled await, navigation and revival.
3. Android JVM `android-batch-replay` and later Swift `ios-batch-replay` read the **same file and hash**, using production decoders/mirrors with native rendering and clocks detached. Per turn compare ordered logical children, handles, typed attrs, text, handler `(block,index,event)`, subscription/timer sets, pending leaves and outgoing dispatch bytes with `state.jsonl`. Mutate an alignment token and a handler index to prove the gate fails. No screenshot equality test.
4. When iOS exists, run the same app via its Linux archive with identical inputs and compare op bytes too. Require both consumers and the producer diff on every vocabulary, ABI or applier change. Before iOS lands, record its status as pending; JVM replay alone is not cross-host proof. Keep independent native smoke tests for IME, accessibility, layout, animations and Back.
5. Keep extension cases outside the parity corpus. Each of `target_android_ripple` and `target_ios_symbol` succeeds for its owner and has a negative golden for the other host (literal, expression, mixed and inactive branch). Reject non-router ports under both profiles. Assert no derived schema drift except the explicit deltas above. Mark extension vectors in `wire-v1.json` by owner; typed Roc builders cannot infer the host, so check unsupported extension attributes at the applier boundary for hand-built views too.

## 6. Phases and gates [inferred]

Use the dependency/gate convention of [source: docs/TEMPLATE_TARGETS.md:265]. A0 runs alongside frontend work. A1–A8 are Linux work; no device deployment before A9.

| ID | Content | Gate | Owner | Needs |
|---|---|---|---|---|
| A0 | Probe pinned Roc target tokens and archive PIC for both ABIs | Report accepted spellings, ELF/relocation evidence or explicit fallback blocker | Toolchain | — |
| A1 | Mobile package, markers, encoders, builders, animation specs | Roc checks/expect tests, wrong-axis prop fails | Vocabulary | — |
| A2 | Base plus Android/iOS derivatives, selection, matrix, binds, window, animations; awaits off | Dual compilation, extension refusals, line maps, LSP, existing-target regressions pass | Compiler | A1 |
| A3 | Linux-only platform, Host, generated glue, counter, starter | `x64glibc` app archive, clean glue diff, local scaffold checks | Platform | A2 |
| A4 | Stage adapter/header, Android root, Fake tests, Linux real recording sink | `android-engine-test`, `android-linux-test` counter/controls/rows/fade parity | Zig | A3 |
| A5 | Android-local fiber/guard port and bionic runtime | Both Android archives cross-build; context, alignment and cancellation harnesses built; native scheduler replay passes | Runtime | A4 |
| A6 | Task, effect, await and settle integration; turn on final schema | Real Linux pending→settled and cancellation transcripts, stale replies dropped, Android builds include real scheduler; runtime confirmation mandatory at A9 | Runtime + compiler | A5 |
| P1 | Freeze `boink_mobile.h`, vectors, one Linux op corpus and dual-path selection | `mobile-parity` reproduces bytes; handlers and negative mutations checked | Vocabulary + Zig | A4, A6 |
| A7 | JNI contract and Compose mirror handoff | `android-batch-replay` trees, dispatch IDs, lifecycle and arena ownership match Linux | Host + Zig | P1 |
| A8 | NDK link, scripts, template/bundle selection, APK matrix | Verified Roc route, both ELF checks, Gradle assembly, installed APK contents verified offline | Build + host | A0, A6, A7 |
| A9 | Deploy x86_64 emulator then arm64 device | Load/start, ABI and task probes, counter, IME, focus/scroll, animations, rotation, back and teardown; compare scripted outcomes to Linux | Android QA | A8 |
| I1 later | iOS Roc platform, glue, Darwin root and Swift mirror | Same Linux op bytes; `ios-batch-replay` and Android replay both pass against P1; enforce joint CI | iOS + Zig | P1, A9 |
| I2 later | SwiftUI rendering, simulator then device | Shared interaction outcomes plus native accessibility, IME, navigation and lifecycle checks | iOS QA | I1 |
