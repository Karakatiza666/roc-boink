# Improvements, area B: styling, layout, widgets, prop typing, theming

Date: 2026-11-20. This is a design proposal. It changes no tracked file.

## Scope

This proposal follows `comparison-terracotta-roc-gui.md` (called "the report" below). It covers area B:
- per-widget prop typing,
- styles and the status-aware style function,
- theme tokens and palettes,
- widget and overlay breadth,
- helpers and prop verbosity,
- layout expressiveness,
- other findings in this area from the rivals' code.

Areas A (model and reactivity) and C (effects, tests, tooling, capabilities) are mentioned only where they touch area B (section 8).

## 0. What I did and what was verified

**What I read.**
- Ours: `packages/dvui/Dvui.roc`, `packages/core/Attr.roc` and `View.roc`, `packages/html/Html.roc`, the 12 `examples/desktop/*.roc`, `platforms/desktop/host/props.zig` and `walk.zig`, DESIGN.md 4.9 and 6.10–6.13, and `round2-ui.md` 2–3.
- Terrocotta (`d497a06`) and roc-gui (`1281c0f`), cloned read-only into `.tmp/improve-B/rivals/`. All their code quoted below comes from these clones.
- DVUI, read-only from `zig-pkg/dvui-0.6.0-dev-AQFJ…/src`.

**The stub.** The proposal's own package is at `.tmp/improve-B/stub/dvui2/` (about 1100 lines of Roc):
- `Color.roc`: a typed color with roles and hex literals.
- `Theme.roc`: seed themes with derived roles.
- `Style.roc`: a style record, its fluent builder and status sampling.
- `Prop.roc`: the phantom-typed prop, with chainable methods.
- `Dvui.roc`: widget markers, every current widget and prop, and the new widgets.

The stub uses the real `packages/core` and the real desktop platform, so `View`, `Ctx` and `Io` are the same nominal types the platform uses.

**What was checked.** Everything below was run with `tools/roc/roc check` / `roc test` (nightly a520eed) in a `systemd-run` scope capped at 16G, with `TMPDIR=.tmp/tmp`:

| Check | Result |
|---|---|
| `roc test` on the stub modules | `Color` 3/3, `Theme` 5/5, `Style` 6/6, `Dvui` 28/28 expects pass (including `View.render` of typed and styled props) |
| After-versions in `.tmp/improve-B/apps/`: `todos.roc`, `signup.roc`, `widgets.roc` (every new widget), `card.roc` (roc-gui's counter card ported), `poly.roc` | all "No errors found" |
| The 12 current desktop examples, unchanged, against the stub (`apps/mig/`) | **10 of 12 type-check unchanged**. `signup.roc` (2 errors) and `todos.roc` (5 errors) fail only on string tokens and the old `Dvui.Theme` list type, both intended breaks |
| Wrong-prop cases `apps/bad1.roc` … `bad6.roc` | each is a compile error; the messages are quoted in section 1 |

**What was not checked.**
- I built no binaries and ran no host. Every host-side cost is an estimate from reading `props.zig`, `walk.zig` and DVUI.
- I did no size or speed measurements.
- The `mig/` checks need extra pass-through functions (`task`, `load`, `on_*_with`, …) that I added to the stub; they are one-line copies of today's functions.

---

## 1. B1: typed props per widget (report #2)

### Problem

`Attr(s)` is one type for every widget. These compile today and silently do nothing:
- `Dvui.button([Dvui.on_slide(..)], ..)`
- `Dvui.label([Dvui.checked_of(..)], ..)`
- `Dvui.button([Dvui.gap(4)], ..)`
- `Dvui.hover(Dvui.radius(2))`. The last one gets one check line from the host (`props.zig` `applyState` returns `.unknown`).

### What the rivals do

Both put the props in a closed nominal record, so an unknown field is a compile error:
- roc-gui: one props type per widget (`ButtonProps(a) :=` at `platform/Elem.roc:799`, `CheckboxProps`, …).
- Terrocotta: `BoxAttr(msg) := { id ?? Auto, style ?: .., events ?: .. }` at `package/Element.roc:426`, and `BoxConfig :=` at `Element.roc:199`.

The cost is verbosity, which section 5 looks at.

### Options considered

| Option | Verdict |
|---|---|
| A. `Attr(s, w)` in **core** | **No.** `View(s)` holds `List(Attr(s))`, so `w` would leak into `View`, `Lift`, `Html` and the block platform, or would have to be erased by a wrapper anyway |
| B. A phantom **tag union** in Dvui: `on_submit : .. -> Prop(s, [TextInput])`, `button : List(Prop(s, [Button])) -> ..` | **Fragile.** It catches `on_submit` on a button, but only because return-position unions are open (`exp1/tags.roc`). A prop that several widgets take (`value_of` on `TextInput` and `TextArea`) cannot be written so that it passes on both and fails on others, and the errors print whole tag unions |
| **C. A phantom marker type plus capability methods** (`where` clauses) | **Chosen.** Exact per widget, readable errors, zero runtime cost. Verified |

### Proposal (option C)

**The types.** A prop is a Dvui-local nominal wrapper over core attributes, and `w` is a phantom:

```roc
# packages/dvui/Prop.roc
Prop(s, w) := List(Attr(s)).{
	attrs : Prop(s, w) -> List(Attr(s))       # erased when the view is built
	all : List(Prop(s, w)) -> Prop(s, w)      # a group of props as one prop
	# chainable copies of the generic props (section 2)
	pad : Prop(s, w), U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	bg : Prop(s, w), Color -> Prop(s, w) where [w.accepts_paint : w -> {}]
	...
}
```

**The markers.** Each widget kind is a marker type whose methods name what it accepts. The markers live in `Dvui` and are never called:

```roc
Dvui :: [].{
	Button := [].{
		accepts_box : Button -> {}
		accepts_box = |_| {}
		accepts_paint : Button -> {}
		accepts_paint = |_| {}
		accepts_click : Button -> {}
		accepts_click = |_| {}
		accepts_font : Button -> {}
		accepts_font = |_| {}
		accepts_focus : Button -> {}
		accepts_focus = |_| {}
	}
	# Container (column, row, flow, stack, grid, scroll), Window, Label, TextInput, TextArea,
	# Checkbox, Slider, Select, Image, State (hover/pressed/focused), Overlay, MenuItem,
	# Tabs, Split, Canvas, Table, Span: 18 markers in the stub (`stub/dvui2/markers.txt`)

	# A where alias, so app helpers can name a capability briefly (verified)
	w.Clickable : where [w.accepts_click : w -> {}]
	...
}
```

**The capabilities:**

| Capability | Props |
|---|---|
| `box` | size, pad, radius, min/max |
| `paint` | bg, fg, border, shadow, opacity |
| `children` | gap, align, justify, equal |
| `click` | `on_click*`, `on_click_remove` |
| `font` | font, font_size, weight, italic |
| `text_flow` | wrap, selectable, text_align |
| `edit` | value_of, `on_input*`, placeholder |
| `submit` | `on_submit*`, password |
| `check` | checked_of, on_toggle |
| `slide` | number_of, on_slide, step |
| `pick` | selected_of, on_pick |
| `focus` | disabled_of, `on_focus*`, tab_index, autofocus |
| `window`, `overlay`, `split`, `pointer`, `sort` | their own props |

Props that every widget takes keep a free `w`: `id`, `class`, `tooltip`, `anchor`, `align_self`, `cursor`, `on_hover`, `on_with`.

**The signatures.** From the stub; all type-check:

```roc
pad : U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
gap : U32 -> Prop(s, w) where [w.accepts_children : w -> {}]
bg : Color -> Prop(s, w) where [w.accepts_paint : w -> {}]
on_click : (s -> s) -> Prop(s, w) where [w.accepts_click : w -> {}]
on_slide : (F64, s -> s) -> Prop(s, w) where [w.accepts_slide : w -> {}]
value_of : (s -> Str) -> Prop(s, w) where [w.accepts_edit : w -> {}]
hover : Prop(s, Dvui.State) -> Prop(s, w)          # State accepts only `paint`
button : List(Prop(s, Dvui.Button)), List(View(s)) -> View(s)
button = |props, children| View.node("button", props.join_map(|p| p.attrs()), children)
```

### Error messages (real output, from `apps/bad*.roc`)

```
── ✗ missing method ── bad1.roc
A where clause requires the accepts_slide method here, but the type being used doesn't have that method.
view = Dvui.window([], [Dvui.button([Dvui.on_slide(|v, m| { ..m, n: v })], [Dvui.text("x")])])
                                    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
The value's type, which does not have a method named accepts_slide, is:
    Dvui.Button
```

The other wrong-prop cases give the same message shape:

| File | Code | The error names |
|---|---|---|
| `bad2` | `checked_of` on a label | `accepts_check` on `Dvui.Label` |
| `bad3` | `Dvui.hover(Dvui.radius(2))` | `accepts_box` on `Dvui.State` (today: a check line at run time) |
| `bad6` | `Dvui.pad(8).gap(4)` on a button | `accepts_children` on `Dvui.Button` |

An app helper that uses a widget-specific prop without naming the capability gets a hint: "Did you forget to specify accepts_click in the type annotation?" (`nowhere.roc`). Without an annotation, inference adds the constraint (`noann.roc`). With the alias the annotation is short (`alias.roc`):

```roc
log_click : Str -> Prop(Model, w) where [w.Dvui.Clickable]
log_click = |what| Dvui.on_click(|m| { ..m, log: m.log.append(what) })
```

### Before and after

App code that uses only correct props does not change. Ten of the 12 desktop examples type-check against the stub unchanged.

### Cost

**Run time.** The wire output is identical: the stub's `View.render` expects give the same strings as today's `Dvui.roc`. The host is unchanged. The only extra work is one `join_map` per widget when the view is **built** (once). Per event and per frame the cost is zero. The markers' methods are never called, so they produce no code.

**Compile time.** The checks took 24–104 ms against the stub and 40 ms for today's `todos.roc`, which is noise.

### Compatibility

- **Html (web) is not touched.** `Html` keeps core `Attr(s)`, and core does not change.
  - The same design could later give `Html.Prop(s, w)` with a few families (form controls, media, any), because HTML is open-ended.
  - I recommend not doing that now: the web frontend takes arbitrary names (`Html.attr`), so it would type only a small part.
- **Apps that annotate `Attr(Model)` in Dvui code** must write `Prop(Model, w)`. None of the 12 examples does.
- **A prop value cannot be shared across widget kinds.** An unannotated top-level `shared = Dvui.pad(16).radius(8)` used on a column and a button fails with `List(Prop(s, Dvui.Container))` vs `List(Prop(s, Dvui.Button))` (`poly.roc` before the fix). A non-function value cannot be polymorphic. Three fixes:
  - use a `Style` constant, which is not generic (section 2, `poly.roc` after the fix);
  - annotate one widget kind (`card : Prop(Model, Dvui.Container)` in `widgets.roc`);
  - make it a function of `{}`.

### Risk

- **Compiler exposure.** Phantom parameters on nominal types and `where` clauses on them are newer compiler paths. Our record of bugs (`roc-compiler-bugs.md`) argues for building all examples at `--opt=speed` before adopting. Nothing crashed in `check`/`test`.
- **Shadowing warnings.** A method named like a `Dvui` function gives a "duplicate definition" warning when `Prop` is nested inside `Dvui` (`exp2`). That is why `Prop` is its own module.
- **Reserved words.** `and` and `with` are reserved and cannot be method names.

### Recommendation

**Do now, priority 1.** It is cheap (Roc only, about 250 lines in `packages/dvui`), has zero runtime cost, leaves the host untouched, and breaks no correct app. It also gives the style work (section 2) its typed chain.

---

## 2. B2: styles: a fluent builder, a style record, and status-aware styles

### Problem

**Repeated prop lists.**
- Styling is a list of positional props, repeated per widget: `[Dvui.pad(16), Dvui.gap(8), Dvui.bg(Token("surface"))]`.
- A shared look must be a function or a `List(Attr)` concatenated by hand.

**Per-state styling is clumsy.**
- Hover, press and focus are three wrapper calls, and each takes only `bg`, `fg` or `border`.
- `signup.roc`: `Dvui.pressed(Dvui.bg(Token("primary_dark")))`.
- There is no disabled state for styling.
- A style that depends on the model needs one `*_of` hole per field (`bg_of`, `fg_of`).

### What the rivals do

**Terrocotta** builds a style fluently over a concrete record, `BoxConfig :=` (`package/Element.roc:199-366`). A widget's style is a function of its status (`Element.BoxStatus` at `Element.roc:131`: hovered, pressed, focused, disabled). From `package/widgets/Button.roc:29-56`, condensed:

```roc
style: |status| {
	var $box_style = style.width(Fit({})).height(Fit({})).background(colors.fill)
		.radius(theme.radius).pad(theme.gap / 2, theme.gap, theme.gap / 2, theme.gap)
		.border({ color: theme.palette.edge.control, left: 1, right: 1, top: 1, bottom: 1 })
	$box_style = if status.focused $box_style.border({ color: theme.palette.edge.focus, .. }) else $box_style
	if disabled $box_style else if status.pressed $box_style.background(theme.palette.pressed(colors).fill)
	else if status.hovered $box_style.background(theme.palette.hovered(colors).fill) else $box_style
}
```

`style` is a plain value (`Element.roc:462`), because `BoxConfig` has no type parameters, so any widget can share it. The status function runs **every frame** (immediate mode).

**roc-gui** has two styling surfaces:
- A flat `Style :=` record with about 40 `??` defaults (`platform/Style.roc`), copied into every props type.
- Modifier methods on elements: `with_style : Elem(a), (Style -> Style) -> Elem(a)` (`Elem.roc:1413`) and `card.width(Fill).grow(True)` (`examples/counter_l3/main.roc:23`).

State colours are separate fields: `hover_bg`, `active_bg`, `disabled_bg`, `disabled_fg`, `focus_color`.

### Proposal

**One concrete style type, three ways to apply it.** All are verified in the stub.

The style type is plain data, so it can be a constant and can be shared, compared or stored:

```roc
# packages/dvui/Style.roc: plain data, no model, no widget type
Style := {
	width : Style.Size ?? Fit, height : Style.Size ?? Fit, min_width : U32 ?? 0, max_width : U32 ?? 0,
	pad : Style.Edges ?? Same(0), gap : U32 ?? 0, align : Style.Align ?? Auto, justify : Style.Justify ?? Start,
	bg : Color ?? Default, fg : Color ?? Default, border : U32 ?? 0, border_color : Color ?? Default,
	radius : U32 ?? 0, shadow : Style.Shadow ?? NoShadow, opacity : U8 ?? 100,
	font_size : U32 ?? 0, weight : Style.Weight ?? Inherit, text_align : Style.TextAlign ?? Start,
}.{
	Status : { hovered : Bool, pressed : Bool, focused : Bool, disabled : Bool }
	new : Style                                   # a plain value: shareable everywhere
	pad : Style, U32 -> Style                     # one builder method per field
	bg : Style, Color -> Style
	...
	to_wire : Style -> List((Str, Str))           # only fields that differ from the default
	sampled : (Style.Status -> Style) -> List((Str, Str))
}
```

The ways to apply it:

```roc
# Dvui: apply a style
style : Style -> Prop(s, w) where [w.accepts_box : w -> {}, w.accepts_paint : w -> {}]
styled : (Style.Status -> Style) -> Prop(s, w) where [..same..]
style_of : (s -> Style) -> Prop(s, w) where [..same..]
styled_of : (s, Style.Status -> Style) -> Prop(s, w) where [..same..]
style_if : (s -> Bool), Style, Style -> Prop(s, w) where [..same..]      # proposed, not in the stub

# Prop: every generic prop is also chainable
Dvui.pad(16).gap(8).bg(Token(Surface))          # one Prop
```

**How `styled` works.** `styled` keeps Terrocotta's elegance without a Roc call per frame.
- It calls the function **once, when the view is built**, at five points: none, hovered, focused, pressed (with hovered), and disabled.
- It writes the base props, plus the props that differ at each point, under the state prefixes the host already has (`hover:bg`, …).
- Pressed is diffed against the hovered sample, because the host applies states in the order hover < focused < pressed (`walk.zig` `stateOf`).

So the look is host state, as today: no handler runs, and the model does not change. The stub test proves the output:

```roc
expect View.render(Dvui.button([Dvui.styled(|st| Style.new.radius(6).bg(if st.hovered Token(PrimaryWeak) else Token(Primary)))], []), {})
	== "<button bg=\"@primary\" radius=\"6\" hover:bg=\"@primary_weak\"></button>"
```

**How the model-dependent forms work.**
- `style_of` and `styled_of` are **one packed hole** (`Hole(11, "style", ..)`): `name\tvalue` lines, built by `Style.pack`.
- This keeps the fine-grained model: the hole runs only when its scope refreshes, the engine writes only a changed cell, and one node costs one cell instead of up to 15.
- `styled_of` calls `f` five times per refresh.
- `style_if(cond, a, b)` encodes both styles once when the view is built. Its hole only picks one of two constant strings, so a selected-row highlight costs one Bool hole.

### Host work

| Item | Host change | Estimate |
|---|---|---|
| `style` and `styled` with `bg`/`fg`/`border` per state | none (existing props and state props) | 0 |
| `disabled:` state prefix (`Status.disabled`) | `applyState` gets a fourth `StateProps`, applied when `flags.disabled` | ~15 lines Zig |
| States changing `radius`, `shadow` or `opacity` | `StateProps` grows those three (paint only, no relayout). Today a state style that changes them is dropped with a check line | ~40 lines |
| Packed `style` hole | `apply("style", v)`: reset the node's style to its static base (kept per node that has a style hole), then `apply` each line through the existing table | ~40 lines |
| `""` value = Default (reset) | `props.color("")` gives `.none` | ~3 lines |

### Before and after (`signup.roc`, type-checked in `apps/signup.roc`)

Before:

```roc
Dvui.button([Dvui.id("submit"), Dvui.bg(Token("primary")), Dvui.radius(6),
	Dvui.pressed(Dvui.bg(Token("primary_dark"))),          # an undefined token: silently no colour
	Dvui.disabled_of(|m| !valid(m)), Dvui.on_click_with(submit!)], [Dvui.text("Sign up")])
```

After:

```roc
primary : Style.Status -> Style
primary = |st|
	Style.new.radius(6).pad_xy(16, 8).fg(Token(PrimaryText))
		.bg(if st.disabled Token(Control) else if st.pressed Token(PrimaryStrong)
			else if st.hovered Token(PrimaryWeak) else Token(Primary))

Dvui.button([Dvui.id("submit"), Dvui.styled(primary), Dvui.disabled_of(|m| !valid(m)), Dvui.on_click_with(submit!)], [Dvui.text("Sign up")])
```

`todos.roc` after:

```roc
page : Style
page = Style.new.pad(16).gap(8).bg(Token(Surface))
row_style = |st| Style.new.gap(8).align(Center).pad_xy(8, 4).radius(4).bg(if st.hovered Token(PrimaryWeak) else Default)
Dvui.column([Dvui.style(page)], [..])
Dvui.row([Dvui.class("todo"), Dvui.styled(row_style)], [..])
```

### Which form, when

| Need | Use | Cost |
|---|---|---|
| A look shared by many widgets | a `Style` constant + `Dvui.style` | build time only |
| A one-off look | the chain `Dvui.pad(8).radius(4)` or list props | build time only |
| A look per hover/press/focus/disabled | `Dvui.styled(f)` | build time only |
| A look that depends on the theme | **tokens** (section 3), not `style_of` | 0 holes (one theme hole per window) |
| A two-way switch (selected / not) | `style_if` | 1 Bool hole, no encoding per refresh |
| A look computed from the model | `style_of` / `styled_of` | 1 hole; `f` 1×/5× per refresh |

### Compatibility

The list props stay, so this adds API and breaks nothing. `Style` field names reuse the prop names, so moving between the forms is mechanical.

### Risk

- `styled` samples five points. A function that treats focused+hovered specially (and not as the host composes them) is approximated; the doc must say so.
- `Style` has about 20 fields, and a field compare on each refresh of `style_of` is cheap.

### Recommendation

**Do now, priority 2:**
- `Style`, `style`, `styled`, and the chainable `Prop` methods: Roc only.
- `disabled:` and the `""` reset: about 20 lines of host.

**Later, priority 4:** `style_of`/`styled_of`/`style_if` with the packed hole, and the extra state fields.

**No:** a per-frame status callback in the Terrocotta style. It would put a Roc call per node into every frame and break the "host state, no Roc call" rule (DESIGN 6.10).

---

## 3. B3: typed theme tokens, palette roles, seed themes

### Problem

**Tokens are strings.**
- `Token("primary_dark")` in `signup.roc` names a token that **no theme defines**. The walk resolves it to nothing (`walk.zig` `resolve` → `wellKnown` → null), so the pressed colour silently never shows. This is the report's risk, live in a shipped example.
- A typo is the same silent failure.

**Themes are lists, and app-defined.**
- A theme is a list of `(Str, Color)` that every app writes by hand (`todos.roc` `light`/`dark`).
- Each app picks its own token names (`muted`, `card`, `accent` in `tests/desktop/apps/layout.roc`).
- There is no shared vocabulary for widget authors, no derived hover/press shades, no built-in themes, no hex literals, and no system light/dark.

### What the rivals do

**Terrocotta** derives a theme from six seeds:
- `Seed : { background, text, primary, success, warning, danger }` (`package/Palette.roc:15`).
- `Palette.from_seed` derives **35 colours in typed roles**: `surface.{base, subtle, inverse}` × `{fill, content}`, `text.{base, muted}`, `edge.{border, control, focus}`, and `primary/success/warning/danger` × `{weak, base, strong}` × `{fill, content}`.
- Text on each fill is chosen by WCAG contrast (`minimum_text_contrast = 4.5`).
- State layers are computed: `hovered`, `focused`, `pressed`, `selected`, `disabled_content`, `scrim` (`Palette.roc:53-66`).
- Six built-ins: light, dark, Atom One light/dark, Dracula, Solarized dark (`Theme.roc`).
- Widgets get the theme as an argument: `button(theme, Primary, False, "+", ..)`.

**roc-gui** types colours and follows the system scheme:
- `Color := [Default, Rgb(U32), Adaptive({ light, dark })]` with `from_numeral`, so `bg: 0x24404b` is a literal (`platform/Color.roc:8`).
- `Gui.adaptive(light, dark)`: the host picks by the window's appearance, and "a change of appearance repaints without rendering the application again".
- `Appearance.prefer!(System|Light|Dark)` and `Motion : [Full, Reduced]` (`Appearance.roc:15,37`).
- Apps write a nominal `Theme` module of named colours (`examples/observatory/Theme.roc`: `paper = Gui.adaptive(0xf6f7f8, 0x121519)`).

### Proposal (verified in `stub/dvui2/Color.roc`, `Theme.roc`)

**Typed colours with roles:**

```roc
Color := [Default, Rgb(U8, U8, U8), Rgba(U8, U8, U8, U8), Token(Color.Role)].{
	Role : [Surface, SurfaceSubtle, SurfaceInverse, Text, TextMuted, TextInverse, Border, Control, ControlText,
		Focus, Selection, Primary, PrimaryText, PrimaryWeak, PrimaryStrong, Success, SuccessText,
		Warning, WarningText, Danger, DangerText, Custom(Str)]
	from_numeral : Numeral -> Try(Color, [InvalidNumeral(Str)])   # Dvui.bg(0x2864dc)
	alpha : Color, U8 -> Color
	mix : Color, Color, U8 -> Color
	to_wire : Color -> Str
}
```

**Seed themes:**

```roc
Theme := {
	background : Color, text : Color, primary : Color,
	success : Color ?? 0x12664f, warning : Color ?? 0xb77e33, danger : Color ?? 0xc3423f,
	extra : List((Str, Color)) ?? [],                 # app tokens: Token(Custom("chart"))
	overrides : List((Color.Role, Color)) ?? [],      # pin any derived role
}.{
	light : Theme
	dark : Theme
	roles : Theme -> List((Color.Role, Color))        # all 21 roles + extras, derived in Roc
	to_wire : Theme -> Str
}
```

**Applying a theme:**

```roc
# Dvui
theme : Theme -> Prop(s, w) where [w.accepts_window : w -> {}]
theme_of : (s -> Theme) -> Prop(s, w) where [w.accepts_window : w -> {}]
theme_auto : Theme, Theme -> Prop(s, w) where [w.accepts_window : w -> {}]   # follows the system scheme
```

**How it works.**
- Roles are derived **in Roc**, once per theme value (a `theme_of` hole runs only when its value changes). The host still gets a resolved `name=#rrggbbaa` table, so the walk is unchanged.
- A theme switch is still one hole, and every token in the window follows it with **no per-node hole**. That is better than roc-gui's per-colour `Adaptive` (no app re-render, but every colour is a pair) and better than Terrocotta (a theme passed to every widget call).
- The stub derives with fixed mix amounts and a luma test. The real version should port Terrocotta's contrast-ratio search (`Palette.roc:121-186`, about 60 lines) and add `Theme.validate : Theme -> List(Str)`, so a test can `expect Theme.validate(brand) == []`.

### Further role and theme ideas

- **State shades as roles.** Add `PrimaryHover`, `PrimaryPress`, `SurfaceHover`, `SurfacePress`, `DangerHover` and `DangerPress`, derived like Terrocotta's `hovered`/`pressed` layers. `styled` functions can then use them without picking colours, and built-in widgets get matching state colours (the host already clears DVUI's derived `fill_hover`/`fill_press` in `buildTheme`).
- **Built-in themes.** Light and dark in the stub. Port Terrocotta's six seed sets plus DVUI's bundled themes (`src/themes/`: Adwaita, Dracula, Gruvbox, Jungle, win98, OpenDyslexic, Tech) as Roc seed constants. No host cost.
- **`theme_auto(light, dark)`.**
  - The wire is `light|dark`.
  - The host picks by `SDL_GetSystemTheme()` and re-picks on `SDL_EVENT_SYSTEM_THEME_CHANGED`. That is about 30 lines in the window loop (phase 14), with no Roc call.
  - A `Dvui.on_scheme : ([Light, Dark], s -> s) -> View(s)` subscription covers app logic that needs the scheme. Reduced motion (roc-gui `Motion`) can wait until we animate (section 4).
- **Host token table.** The new role names map to DVUI theme fields in `wellKnown`/`buildTheme`: `primary_text` → `highlight.text`, `danger_text` → `err.text`, `text_muted` stays app-only. That is about 20 lines.

### Before and after (`todos.roc`)

Before:

```roc
light : Dvui.Theme
light = [("surface", Rgb(255, 255, 255)), ("text", Rgb(20, 20, 20)), ("muted", Rgb(120, 120, 120)), ("primary", Rgb(40, 100, 220))]
dark : Dvui.Theme
dark = [("surface", Rgb(24, 24, 28)), ("text", Rgb(230, 230, 230)), ("muted", Rgb(140, 140, 140)), ("primary", Rgb(90, 150, 255))]
Dvui.theme_of(|m| if (m.dark) dark else light)
Dvui.label([Dvui.fg(Token("muted"))], ..)
```

After:

```roc
Dvui.theme_of(|m| if m.dark Theme.dark else Theme.light)        # or Dvui.theme_auto(Theme.light, Theme.dark)
Dvui.label([Dvui.fg(Token(TextMuted))], ..)
brand_theme = { background: 0xfbfaf6, text: 0x1f1c17, primary: 0x9b4a32, extra: [("chart", 0x1f5f8b)] }
```

The errors are real compile errors:
- `Token("primary")`: "This string literal is being used where a non-string type is needed", followed by the list of roles (`bad4.roc`).
- `Token(Primry)`: "Hint: Maybe Primry should be Primary?" (`bad5.roc`).

### Cost

- **Run time.** Roc derives about 21 roles (a few hundred integer operations) when a theme value changes. The theme string is about 600 bytes per window instead of about 100. The host is unchanged except for the optional token-table update and `theme_auto`.
- **Compatibility.**
  - `Token("x")` becomes `Token(Role)` or `Token(Custom("x"))`.
  - `Dvui.Theme` (a list) becomes `Theme` (a record).
  - The breaks are in `signup.roc` (2), `todos.roc` (5) and `tests/desktop/apps/layout.roc` (about 10 lines, and its golden output changes). Html is unaffected.
  - `Rgb(..)`/`Rgba(..)` keep working, since tag literals become the nominal `Color`.

### Recommendation

**Do now, priority 3.** It is Roc only, it fixes a real silent bug class (already present in `signup.roc`), and widgets need it (overlays and menus read roles).

`theme_auto` comes with phase 14 (window loop), **priority 6**.

---

## 4. B4: widget and overlay breadth (report #5)

### General rules for new widgets

Each new widget follows these rules:
- Open state is **model-owned** where the user can see it (open dialog, selected tab, split ratio), using `show` or a `*_of` hole. It is host state where it is incidental (hover popover, menu navigation, scroll).
- A widget adds one tag to the walk, its props to `props.zig`, one marker type, and its events to dispatch.
- Signatures are from the stub (`stub/dvui2/Dvui.roc`) and type-check in `apps/widgets.roc`.

### Widget table

| Widget | DVUI support (read) | Proposed API | Host cost (estimate) | Priority |
|---|---|---|---|---|
| **dialog** (modal) | `FloatingWindowWidget` with `modal: true`, `modal_alpha` (`widgets/FloatingWindowWidget.zig:36-40`); `dvui.dialog` exists but takes Zig callbacks, so do not use it | `dialog : List(Prop(s, Dvui.Overlay)), List(View(s)) -> View(s)`, mounted with `show`; `on_dismiss : (s -> s) -> Prop(s, w) where [w.accepts_overlay ..]` (Esc, close, scrim click) | walk kind + `floatingWindow(.modal)`, dismiss events: ~70 lines | **1** |
| **popover** / anchored floating layer | `FloatingWidget` (`from`, `from_gravity_x/y`, `stay_above_parent`); `FloatingTooltipWidget` for hover | `popover : List(Prop(s, Dvui.Overlay)), View(s), List(View(s)) -> View(s)` (props, anchor, content); `open_of : (s -> Bool) -> ..`; `placement : [Above, Below, Start, End] -> ..`. Without `open_of`: open on hover rest or focus (host state, roc-gui's semantics) | anchor rect from last frame, placement to gravity, host open state: ~90 lines | **1** |
| **menu bar / menu / item** | `MenuWidget` (horizontal bar, vertical menus), `FloatingMenuWidget` (nested chain, close on choice), `MenuItemWidget`; keyboard navigation built in | `menu_bar : List(View(s)) -> View(s)`; `menu : Str, List(View(s)) -> View(s)`; `menu_item : List(Prop(s, Dvui.MenuItem)), List(View(s)) -> View(s)` (takes `on_click`, `disabled_of`, `shortcut` text) | ~90 lines | **1** (desktop apps expect a menu) |
| **context menu** | `ContextWidget` (right click / long press) | `context_menu : List(View(s)), View(s) -> View(s)` (items, target) | ~30 lines on top of menus | 2 |
| **tabs** | `TabsWidget.addTabLabel(selected, text)` (ARIA tablist, keyboard) | `tabs : List(Prop(s, Dvui.Tabs)), List({ key : Str, title : Str, content : View(s) }) -> View(s)` with `selected_of`/`on_pick`; content is a core `switch`, so a hidden tab's block is freed (tasks cancel) | strip only: ~40 lines. Fallback with zero host cost: a row of styled buttons plus `switch`, buildable today in pure Roc | **1** |
| **split** | `PanedWidget` (`split_ratio: *f32`, `collapsed`, `animateSplit`, `handle_size`) | `split : Dvui.Axis, List(Prop(s, Dvui.Split)), View(s), View(s) -> View(s)`; `ratio_of : (s -> F64)` (kind 12, live state like a slider), `on_split : (F64, s -> s)`; without `ratio_of` the ratio is host state | ratio cell in the node, PanedWidget in the walk: ~60 lines | **1** |
| **canvas** | `Path.Builder` (`addPoint`, `addRect`, `addArc`), `Path.fillConvex`, `stroke`, `fill` (concave); text via the render API | `canvas : List(Prop(s, Dvui.Canvas)), (s -> List(Dvui.Shape)) -> View(s)`; `Shape : [Rect{..}, Line{..}, Circle{..}, Poly{..}, Label{..}]` (retained, as roc-gui's `CanvasPrimitive`); `on_pointer : (Dvui.Pointer, s -> s)` with `{ x, y, phase : [Down, Move, Up, Wheel(F32)], button }` | parse the shapes cell when it changes (a text encoding in the stub; a binary one later), draw each frame from the parsed list, pointer events in the rect: ~180 lines | 2 |
| **table / data grid** | `GridWidget`: headers, `headerSortable` → `SortDirection`, `colWidth`, `cellHovered`, `cellActivated`, `rowsVisible` (virtualized), keyboard navigation (`widgets/GridWidget.zig:1-40, 684-1165`) | `table : Lens(s, List(a)), (a -> Str), List({ title : Str, width : Style.Size, cell : View(a) }), List(Prop(s, Dvui.Table)) -> View(s)`; `on_sort : (U64, [Asc, Desc], s -> s)`. Rows are a keyed `each`, so all the `each` guarantees hold | GridWidget plus our culling (rows are an `each` slot): **~220 lines, the riskiest item**, because two virtualization schemes must agree | 2 (a column-width `grid_cols` first, section 6) |
| **file drop** | SDL delivers `SDL_EVENT_DROP_FILE`; **DVUI's SDL backend ignores it** (`backends/sdl.zig:2024-2028` only logs) | `on_files : (List(Str), s -> s) -> Prop(s, w) where [w.accepts_box ..]` on any node (hit test by the drop position, SDL3 gives x and y); window-level fallback `Dvui.on_files_dropped` subscription | intercept before the backend in the event loop (phase 14 `loop.zig`), hit-test the last frame's rects: ~50 lines | 2 |
| **drag to reorder** | `ReorderWidget` (`reorderable`, `draggable`, `dragStart`, final slot); `dvui.dragging`/`dragName` for custom drags | `each_reorder : Lens(s, List(a)), (a -> Str), View(a) -> View(s)`; the host sends `from\tto`, written as a list write (`OnList` mode) | ~110 lines; must agree with keyed reconcile | 3 |
| **rich text** | `TextLayoutWidget.addText(text, opts)` per run with its own font and colour, `addTextClick` (links), `addTextHover`, `addTextTooltip` (`TextLayoutWidget.zig:548-593`) | inside `label`: `span : List(Prop(s, Dvui.Span)), List(View(s)) -> View(s)` and `link : Str, (s -> s) -> View(s)`. Today's `label` already joins text children; spans keep their props | ~60 lines | **2** (chat, logs, help text) |
| **images** | `dvui.image` from file bytes (today); `ImageInitOptions` has shrink/fit | add `fit : [Contain, Cover, Fill, None] -> ..` (roc-gui `ImageFit`, `Elem.roc:353`); later `image_of : (s -> Str)` for a path that changes; bytes from the model (roc-gui `ImageNode.bytes`) are a big hole, so prefer a host asset store | `fit`: ~15 lines | 3 |
| **icons** | entypo TVG table | keep `icon(name)`, add a generated `Icon` tag union (about 400 entypo names) so a wrong name is a compile error instead of a check line | Roc codegen script only | 3 |
| radio group | `dvui.radio` + `radioGroup` (`FocusGroupWidget`) | `radio_group : List(Prop(s, Dvui.Select)), List(View(s)) -> View(s)` with the same `option`s, `selected_of`, `on_pick` as `select` | ~30 lines | 2 |
| progress / spinner | `dvui.progress`, `dvui.spinner` | `progress_of : (s -> F64) -> View(s)`; `spinner : {} -> View(s)` | ~15 lines | 2 |
| expander | `dvui.expander` | `expander : Str, List(Prop(s, Dvui.Overlay)), List(View(s)) -> View(s)` with optional `open_of` | ~25 lines | 2 |
| combo box / suggestions | `dvui.comboBox`, `SuggestionWidget` on a `TextEntryWidget` | `text_input([.., Dvui.suggest_of(\|m\| List(Str)), Dvui.on_pick(..)])` (a capability on `TextInput`) | ~70 lines (sync with our text-entry buffer, 6.11) | 3 |
| plot / chart | `PlotWidget`, `plotXY` (axes, hover) | `plot : List(Prop(s, Dvui.Canvas)), (s -> List({ label : Str, points : List((F64, F64)), color : Color })) -> View(s)`; `dashboard.roc` would use it | ~80 lines | 3 |
| toast | `dvui.toast` (Zig callbacks) | model-owned instead: `Dvui.toasts(lens, key, item)` = an `each` in a floating corner layer | ~30 lines | 3 |
| tree | `TreeWidget` (with reorder) | later, on top of `each` + `expander` | n/a | 3 |
| colour picker, number entry, docking | `ColorPickerWidget`/`textEntryNumber`/`DockingWidget` | later | n/a | 3+ |
| show/hide transitions | `AnimateWidget` (fade, easing) | `Dvui.animate(Fade, view)` around a `show` | ~40 lines (keep the node walked while fading out) | 3 |

**Order.**
1. dialog, popover, menus, tabs, split (priority 1). Together about 350 lines of host work. This group alone closes the report's "no dialogs, popovers, tabs, split panes" gap against roc-gui.
2. Rich text, canvas, file drop, radio, progress, expander.
3. Table on GridWidget after `grid_cols`.

### Example (type-checked, `apps/widgets.roc`)

```roc
Dvui.menu_bar([Dvui.menu("File", [Dvui.menu_item([log_click("open")], [Dvui.text("Open")])])]),
Dvui.tabs([Dvui.selected_of(|m| m.tab), Dvui.on_pick(|k, m| { ..m, tab: k })],
	[{ key: "files", title: "Files", content: files }, { key: "draw", title: "Draw", content: draw }]),
Dvui.show(|m| m.confirm, Dvui.dialog([Dvui.on_dismiss(|m| { ..m, confirm: False }), Dvui.pad(24)], [..])),
Dvui.split(Horizontal, [Dvui.ratio_of(|m| m.ratio), Dvui.on_split(|r, m| { ..m, ratio: r })], left, right),
Dvui.canvas([Dvui.width(Fill), Dvui.height(Px(240)),
	Dvui.on_pointer(|p, m| if p.phase == Down { ..m, points: m.points.append((p.x, p.y)) } else m)],
	|m| m.points.map(|(x, y)| Circle({ x, y, r: 4, fill: Token(Primary) }))),
Dvui.label([], [Dvui.text("Click to draw; "), Dvui.span([Dvui.weight(Bold)], [Dvui.text("drag")]), Dvui.link(" clear", |m| { ..m, points: [] })]),
```

### Notes

- **Canvas versus Terrocotta.** Terrocotta's `canvas : (frame, bounds => Try({}, error))` (`Element.roc:498`) is an effectful draw call per frame. Ours is retained data from a hole, so it costs nothing on frames where the model did not change, which suits our model. roc-gui's canvas is retained too, and gives each primitive a `key` for gestures and specs (`CanvasRectangle := { key : U64, label : Str, .. }`). We should add a key to `Shape` when `on_pointer` reports which shape was hit.
- **The `tabs` stub reads `selected_of`'s hole back out of the prop list** to build the `switch`. A real version would take the selection function explicitly: `tabs : (s -> Str), (Str, s -> s), List(..)`.

### Recommendation

**Do priority 1 (dialog, popover, menus, tabs, split) with or right after phase 14.** Most of them need the real window, and for the floating ones the per-window subwindow handling of 6.13. Do priority 2 next. Do not start the table before `grid_cols`.

---

## 5. B5: helpers every example rewrites, and prop verbosity

### `lines`

`chat.roc`, `search.roc` and `dashboard.roc` each define the same function:

```roc
lines : (s -> List(Str)) -> View(s)
lines = |f| Dvui.label([Dvui.wrap(Words)], [Dvui.text_of(|m| Str.join_with(f(m), "\n"))])
```

Proposal: move it into `Dvui` unchanged (it is in the stub). Its one hole is right: a list that changes rewrites one text cell. For a list that should keep per-line identity, use `each`. **Do now, priority 1 (trivial).**

### The `arg_or` helper

Eight examples copy a 5-line `arg_or(args, default)` that splits the newline-joined `init!` argument string.

The real fix is the `init!` contract, which belongs to area C: a `List(Str)`, or a platform `Args` module. A stopgap in area B would be a `Dvui` function, but arguments are not a UI concern, so I recommend `pf.Args`:

```roc
first_or : Str, Str -> Str
get : Str, U64 -> Try(Str, [OutOfBounds])
```

**Hand to area C, priority 1 there.**

### Props that take `{}`

`Dvui.equal({})`, `italic({})`, `password({})`, `autofocus({})`, `no_tab({})`, `selectable({})`, `on_click_remove({})` and `spacer({})` exist because a non-function value cannot be polymorphic. Two things soften this:
- With `Style`, the style flags become fields: `Style.{ ... }` gets `italic : Bool ?? False`, `equal : Bool ?? False`.
- With the `Prop` chain they become methods with no argument: `Dvui.pad(8).italic()` compiles as a method of `Prop`.

The free form keeps `{}`. **Later, priority 5:** add the fields and methods, and keep the `{}` functions.

### The `Dvui.` prefix

`counter.roc` already uses `import dvui.Dvui exposing [button, label, ..]`. A short alias, `import dvui.Dvui as D`, is fine. Document both, with no API change.

### Props compared with roc-gui's records

roc-gui's counter card spends **13 fields on one button** (`examples/counter_l3/Counter.roc:36-51`: caption, label, on_press, width, height, padding, font_size, bg, hover_bg, active_bg, fg, border_color, border_width, radius, focus_color). The same card, ported to the proposal, type-checks (`apps/card.roc`):

```roc
control : Style.Status -> Style
control = |st| Style.new.width(Px(56)).height(Px(40)).font_size(20).radius(10)
	.border(1, if st.focused Token(Focus) else Token(Custom("rule")))
	.bg(if st.pressed Token(SurfaceInverse) else if st.hovered Token(SurfaceSubtle) else Token(Surface))

Dvui.button([Dvui.styled(control), Dvui.on_click(|m| { count: m.count - 1 })], [Dvui.text("−")])
```

The look lives in one reusable function. The button keeps only identity and behaviour, and the colours come from the theme (so dark mode is free).

roc-gui does have two things worth taking:
- **A required accessible name** (`label`) on every control, which doubles as the test locator. See section 7.
- **The "parent decides size" idiom** (`share = |card| card.width(Fill).grow(True)`, `examples/counter_l3/main.roc:23`). Ours already allows `Dvui.column([Dvui.width(Fill)], [card])`, at the cost of one wrapper node. A post-hoc `View` modifier would need methods on core's `View`, which `Dvui` cannot add. **No.**

### A form-field helper

`signup.roc` defines `field(caption, input)` (a caption over an input). It is common in forms. Propose `Dvui.field : Str, View(s) -> View(s)`, which also gives the input its accessible name once a11y lands (section 7). **Priority 5.**

---

## 6. B6: layout expressiveness

DVUI's layout limits are in `round2-ui.md` 2.1: weight 1 only, last-frame sizes, and no percent. The table compares ours with Terrocotta, which is a Clay port (`package/Layout.roc`, `Solver.roc`).

| Gap | Terrocotta / roc-gui | Proposal | Host cost | Priority |
|---|---|---|---|---|
| Size with bounds | `Fit({min, max})`, `Grow({min, max})` (`Element.roc:10-21`) | Keep `Px \| Fill \| Fit` plus `min_*`/`max_*`. The `Style` record puts them together (`Style.{ width: Fill, min_width: 120, max_width: 480 }`); no new variant | 0 | done by section 2 |
| Percent | `Percent(F32)` | `Pct(U8)`: the host computes px from the parent's **last-frame** content rect (DVUI's layout is last-frame anyway); one settle frame on a resize | ~25 lines | 4 |
| Weights (`Fill(2)`) | Clay grow is weighted by min/max, not by n; roc-gui has `grow : Bool` | **No**: `BoxWidget` gives every expanded child weight 1. Use `equal`, or `grid_cols` with Px and Fill | n/a | no |
| Grid columns | (none in Terrocotta; GPUI flex in roc-gui) | `grid_cols : List(Style.Size), List(Prop(s, Dvui.Container)), List(View(s)) -> View(s)` on `GridWidget{ layout_only = true }` with per-column `Px`/`Fit`/`Fill`; cell alignment from `align` | ~70 lines | **3** (also the base for `table`) |
| Column spans | none | no | | no |
| Flow justify `End`/`Between` | Clay has no wrapping row | **No**: `FlexBoxWidget.justify_content` is `start \| center`; emulating more needs per-line measurement | n/a | no |
| Text alignment in a wide label | Terrocotta `TextAlign : [Left, Center, Right]`; roc-gui `Align Baseline` | `text_align : Style.TextAlign -> Prop(s, w) where [w.accepts_text_flow ..]` → `LabelWidget.InitOptions.align_x` (`LabelWidget.zig:19`) | ~10 lines | **2** |
| Line height, letter spacing, preserved whitespace, tab size | Terrocotta `TextConfig` (`line_height`, `spacing`, `white_space: PreWrap`, `tab_size`) | `line_height` only if DVUI's `Font.line_height_factor` is per font (it is); the others: no | ~10 lines | 4 |
| Per-axis overflow | Terrocotta `overflow(x, y)`: `Visible \| Hidden \| Scroll`; roc-gui `overflow_x/y` | `scroll(axis)` exists; add `clip : {} -> Prop` (DVUI clips to the parent by default; "visible" overflow is not possible) | ~5 lines | 4 |
| Floating, z-index, attach points | Terrocotta `floating_at(target, z, { element, target })` (`Element.roc:456`), `capture: Capture \| Passthrough` | `popover` + `placement` (section 4), and `stack` for in-flow overlays. A general `float(anchor_id, points, z)` is **later**: a dialog, popover and menu cover the uses in both rivals' examples | | via section 4 |
| Font families | roc-gui `FontFace : [Default, Monospace]`; weights 100–900 | `font : [Sans, Mono, Family(Str)] -> ..` mapping to the bundled Vera / Vera Mono / Hack (`src/fonts/`). DVUI has only regular and bold, so no 100–900 | ~10 lines | **2** (logs and numbers need mono) |
| Pointer cursor | Terrocotta `.cursor(PointingHand)` (`Element.roc:341`) | `cursor : Dvui.Cursor -> Prop(s, w)` → `dvui.cursorSet` when the node is hovered | ~10 lines | **2** |

---

## 7. B7: other findings in the rivals (area B)

| Finding | Where | Proposal | Priority |
|---|---|---|---|
| **Accessible name on every control**, also the test locator | roc-gui `ButtonProps.label`, `docs/specifications.adoc` locators `(role button :name "...")` | DVUI ships **AccessKit** (`src/AccessKit.zig`) and `Options.label`. Add `a11y : Str -> Prop(s, w)` → `Options.label`, and let `TestHost`/scripts select `@name`. Cheap, and a real platform gap (the report notes it) | 3 |
| Colour helpers | Terrocotta `Color.mix`, `lighten`, `darken`, `contrast_ratio`, `pick_readable`, `composite_over` (`package/Color.roc:54-151`) | Put `mix`/`alpha` (in the stub) and `contrast_ratio`/`readable` on our `Color` for literal colours (tokens resolve in the host) | 2 (with section 3) |
| Semantic widget variants | Terrocotta `Shared.Variant : [Primary, Secondary, Success, Warning, Danger]`, `role_pair` | Ship a few `Style.Status -> Style` presets: `Dvui.Styles.primary`, `secondary`, `danger`, `quiet` | 3 |
| Disabled colours per widget | roc-gui `disabled_bg`, `disabled_fg` | the `disabled:` state of section 2 | with section 2 |
| Modal scrim | Terrocotta `Palette.scrim` (50 % black), modal capture | `dialog` uses `FloatingWindowWidget.modal_alpha`; expose `scrim : Color -> ..` on `Overlay` | with dialog |
| Badge, panel, heading widgets | Terrocotta `widgets/Badge.roc`, `Panel.roc`, `Heading.roc`; roc-gui `panel` with `heading` | Not widgets: `Style` presets plus `label`. Document them in a recipes page | 4 |
| Toggle switch, range slider, colour picker | Terrocotta `Toggle.roc`, `Slider.range_slider`, `ColorPicker.roc` | Toggle: a `styled` checkbox is not enough (it is drawn by DVUI), so add `toggle : List(Prop(s, Dvui.Checkbox)) -> View(s)` drawn by the host (~40 lines). Range slider and colour picker later (`dvui.colorPicker` exists) | 4 |
| Focus-scoped shortcuts, focus requests | roc-gui `focus_shortcuts`, `request_focus(serial)` | A shortcut that fires only while focus is inside a node: `shortcut_in : Str, (s -> s) -> Prop(s, w)`. Focus requests are area A/C (`Io.focus`) | 4 |
| Virtual rows by index (`count`, `render_row : U64 -> Elem`) | roc-gui `VirtualRowsProps` (`Elem.roc:1000`) | Ours virtualizes a keyed `each` with measured heights, which is more general. No | no |
| `with_style` post-hoc modifiers | roc-gui `Elem.roc:1413` | No (section 5) | no |
| Terrocotta's controlled text input keeps the cursor in the model | `TodoForm.Model : { value, cursor }` | Ours is better: the host keeps the caret, and the model sees only text (DESIGN 6.11). No | no |
| Image from bytes, image formats, grayscale | roc-gui `ImageNode { bytes, format, fit, grayscale }` | `fit` now (section 4); bytes through a host asset id later; grayscale no | 3 / later |
| Reduced motion | roc-gui `Appearance.Motion` | With `animate` (section 4) | later |

---

## 8. Cross-cutting notes (not area B)

- **Area A.** `styled_of`, `style_of` and `style_if` are holes. They inherit every refresh rule of signals doc 4.6, so `style_if` is the cheap form for a selected-row highlight.
  - Theme-dependent looks should use tokens (0 holes), not holes.
  - The model-owned open state of overlays (`show` + `on_dismiss`) means a dialog's tasks are canceled when it closes (R6/R7): a good fit.
- **Area C.**
  - The `init!` argument contract and `Args` (section 5).
  - `TestHost`/script selectors by accessible name (section 7).
  - `Theme.validate` used in `expect` tests.
  - Typed `shortcut` key strings (today `"ctrl+s"` is unchecked, like the old tokens): the same trick as `Role` would work.
  - The proposal adds 18 marker types and a `where` clause on most `Dvui` functions. Build all examples with `--opt=speed -j1` before adopting (compiler exposure).

---

## 9. Ranked table

**Host** is an estimate of lines of Zig. "Breaks" means existing app code that must change.

| Rank | Item | Section | What | Host | Breaks | Do |
|---|---|---|---|---|---|---|
| 1 | Typed props per widget (`Prop(s, w)` + capability markers + `where` aliases) | 1 | Wrong prop on a widget, or `hover(radius)`, is a compile error naming the widget | 0 | none for correct apps (10/12 examples unchanged) | **now** |
| 2 | `lines` in Dvui | 5 | Remove 3 copies | 0 | none | **now** |
| 3 | `Style` record + fluent builder + `Dvui.style` / `styled` (status function, sampled at build) + chainable `Prop` methods | 2 | Terrocotta's builder and `\|status\|` style, at zero per-frame cost | ~20 (`disabled:`, `""` reset) | none (additive) | **now** |
| 4 | Typed colours: `Token(Role)`, hex literals, seed `Theme` with derived roles, built-in seeds, `Custom` tokens | 3 | Fixes silent unknown tokens (live bug in `signup.roc`) | ~20 (token table) | `Token("x")`, `Dvui.Theme`: signup, todos, `tests/desktop/apps/layout.roc` | **now** |
| 5 | Overlays and panes: dialog, popover, menu bar/menus, tabs, split | 4 | Closes the main breadth gap with roc-gui | ~350 | none | **with or right after phase 14** |
| 6 | `theme_auto` (system light/dark) + state-shade roles (`PrimaryHover`, …) | 3 | Dark mode without app code | ~30 | none | with phase 14 |
| 7 | `text_align`, `font(Mono)`, `cursor` | 6 | Small, frequently needed | ~30 | none | next |
| 8 | Rich text spans + links, radio group, progress/spinner, expander | 4 | Chat, logs, forms | ~130 | none | next |
| 9 | Canvas (retained shapes + `on_pointer`), file drop (`on_files`, intercept SDL) | 4 | Custom drawing, the Terrocotta gap | ~230 | none | next |
| 10 | Model-dependent styles: `style_of`, `styled_of`, `style_if` (one packed `style` hole) + radius/shadow/opacity in state props | 2 | Model-driven looks in one cell | ~80 | none | later |
| 11 | `grid_cols` (per-column sizes on `GridWidget` layout_only), then `table` (headers, sort, virtualized rows) | 6, 4 | Data apps | ~70 + ~220 | none | later (table is the riskiest) |
| 12 | Accessible names (`a11y`, AccessKit) + test selectors by name; semantic style presets; `Dvui.field` | 7, 5 | a11y parity with roc-gui | ~30 | none | later |
| 13 | `Pct(U8)` size, `line_height`, `clip`, toggle switch, `fit` for images, typed `Icon` union | 6, 4, 7 | Polish | ~100 | none | later |
| 14 | Drag to reorder, combo box/suggestions, plot, toasts, animate, tree, colour picker | 4 | Breadth | ~400 | none | later |
| — | `Attr(s, w)` in core; phantom tag unions; per-frame status callbacks; weighted `Fill(n)`; flow `Between`; post-hoc `View` modifiers; per-HTML-element typing | 1, 2, 6, 5 | Rejected (reasons in the sections) | | | **no** |

Stub and evidence: `.tmp/improve-B/stub/dvui2/` (proposed package), `.tmp/improve-B/apps/` (after-apps, error cases, `mig/` = current examples against the stub), `.tmp/improve-B/exp1`, `exp2` (encoding experiments), `.tmp/improve-B/rivals/` (rival clones).
