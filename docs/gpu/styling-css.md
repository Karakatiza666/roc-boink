# Styling the desktop with CSS: options and a recommendation

Status: design record, 2026-11-20 (HEAD 59a59b9). Nothing here is scheduled.

The question (the user's words): "Currently the styling options are basically proprietary Dvui styling
options. What if we wanted a desktop experience styled using CSS? What are our options, including more
radical ones? Styling with CSS is not uncommon for desktop apps, and it trumps any proprietary styling in
DevX."

The bar (the user's, via the coordinator):
- Every option must keep some GPU acceleration, as today's path does. Today DVUI tessellates on the CPU and
  SDL_Renderer rasterizes on the GPU (GL or Vulkan).
- Options that rasterize and composite entirely on the CPU are out.
- Performance must be at least comparable to today.
- A GPU renderer upgrade (`RENDERER-OPTIONS.md`) is optional and separate. This document says how each option
  would combine with it, but the recommendation does not depend on it.

Evidence labels used below:
- **[verified]**: read in our source or in a dependency's source at the pinned version, or measured here.
- **[source]**: from a cited web page (list at the end).
- **[inferred]**: reasoning, not checked.

Prototypes for this document are in `.tmp/css-design/` (throwaway, not tracked):
- `cascade.zig`: the cost of a CSS-subset cascade over a tree shaped like ours, with the results in
  `results.txt`.
- `css/Css.roc` with `css/main.roc`: a typed-CSS module in Roc, type-checked and tested with
  `tools/roc/roc test`.

---

## 0. Answer first

| # | Option | Real CSS? | GPU today | DevX | Effort | Verdict |
|---|---|---|---|---|---|---|
| 1 | A CSS subset compiled onto today's DVUI path (stylesheet, selectors, cascade in the host) | Selectors, cascade, variables, media, states, the paint properties. Layout is approximate | Same as today | Plain `.css` files, classes on nodes | S–M | **Primary, part 1** |
| 2 | Typed CSS in Roc (the same engine, rules built in Roc) | Same subset, type-checked | Same | Compile-time errors, no strings | S (on top of 1) | **Primary, part 2** |
| 3 | A real CSS layout engine (flex and grid) under the DVUI widgets, placed with `Options.rect` | Adds true flexbox and grid | Same | CSS layout as written | M–L | **Primary, part 3** (after 1 and 2) |
| 4a | Blitz (Stylo + Taffy + Parley + Vello), Rust | Near-browser CSS | wgpu (Vulkan, Metal, D3D12) | Real CSS, but a Rust host part | L | Long-term candidate. Beta, no C API |
| 4b | Servo embedding | Full browser | GPU (WebRender) | Real web | L | Too heavy for this |
| 4c | Sciter | Its own CSS dialect, good coverage | Skia on OpenGL, or CPU | CSS with dialect | M | Proprietary binary, Linux GPU path only via Skia/GL |
| 4d | Ultralight | WebKit CSS | GPU driver mode (we implement it) | Real CSS | M–L | Proprietary, revenue-capped free tier |
| 4e | litehtml | CSS2 plus some CSS3, partial flex and grid | None of its own; we would draw through DVUI | CSS, but no widgets | M–L | Layout only; weak flex and grid |
| 4f | RmlUi | RCSS (close to CSS2 plus flexbox, no grid, no flex `gap`) | Our render interface (GL3, Vulkan and others shipped) | HTML/CSS-like | L | Game UI. Weak a11y |
| 4g | GTK4 CSS | Paint properties only; layout belongs to the widgets | GSK Vulkan or GL | Real CSS for looks | XL (another toolkit) | Same layout gap as option 1, plus a toolkit swap |
| 4h | Qt Widgets QSS | CSS2-like, paint only | **CPU raster** (QWidget backing store) | | XL | **Out** (CPU) |
| 4i | Slint | Not CSS (own `.slint` DSL) | Skia, FemtoVG (GPU) or CPU | Not CSS | XL | Out of scope (not CSS) |
| 4j | System webview (Tauri/wry-style shell) running `packages/html` and the block platform | Full CSS | WebView2 and WKWebView: GPU. WebKitGTK: GPU by default since 2.46, driver-dependent | Best (it is the web) | M | **Strong product option, not a DVUI fix**. Gated by JSPI in WebKitGTK and Linux GPU quality |
| 5a | One CSS-in-Roc for both `Html` and `Dvui` (option 2 emitting real CSS for the web) | As 2 | As 1 | One style source, two frontends | S on top of 2 | Do it with 2 |
| 5b | `Html`'s DOM ops rendered natively by Blitz (no browser) | Near-browser | wgpu | Write `Html` once, run natively | L–XL | The most radical. Spike only after Blitz has a C API or we accept a Rust host part |

**Recommendation.**

The primary path is **one CSS engine in the host, fed two ways** (options 1 and 2):
- **A `.css` text** compiled into the app with `import "app.css" as css : Str`.
- **A typed `Css` module in Roc** that builds the same rules from today's `Style` record.

Both run on today's DVUI path, and the existing props become "inline styles". It ships in three phases:
- M1: selectors, cascade, variables, `prefers-color-scheme`, and the states, onto today's `Style`.
- M2: the typed module, `class_of` restyles, gradients, per-corner and per-side boxes.
- M3: true CSS flex and grid under DVUI's widgets through `Options.rect`.

**Fallback:** if M3 (CSS layout under DVUI) proves intractable, use the renderer swap that
`RENDERER-OPTIONS.md` option 2 already describes, to a Taffy-based engine (GPUI or Blitz). The cascade and
the computed style carry over unchanged, because they sit below the renderer layer.

**A separate product option** for apps that want the web exactly: `packages/html` in a system webview (4j).
It needs no DVUI at all and is the cheapest route to full CSS. On Linux, though, it is gated by WebKitGTK's
JSPI support (our web tasks use JSPI) and by its GPU-driver variability.

---

## 1. Where we are

### 1.1 How a look reaches DVUI today [verified]

1. **Roc.** `packages/dvui` builds props (`Dvui.pad(16)`, `.bg(Token(Surface))`) or a `Style` record
   (`Style.new.pad(16).gap(8)`).
   - `Style.to_wire` turns a style into `(name, value)` attribute pairs. `styled` samples a status function
     at five points into `hover:`/`focused:`/`pressed:`/`disabled:` props.
   - `style_of` makes one packed `style` hole (`name\tvalue` lines).
   - Typed props: `Prop(s, w)` with phantom widget markers, so a prop on the wrong widget is a compile
     error (DESIGN 4.9).
2. **Engine and tree.** Templates arrive at the host. `Tree.template` (`tree.zig`) parses each prototype's
   static props once into a `props.Style` (`props.apply`, a name table).
   - `clone` copies that `Style` into every node. A hole changes one field (`attr`), or rebuilds the
     node's style from the prototype plus its holes (`restyle`, for a `style` hole).
   - Unknown props and bad values are check lines, never crashes.
3. **Walk.** Every frame `walk.zig` turns each node's `props.Style` into `dvui.Options`.
   - That covers `options`, `applyState`, the token resolution against the window's theme table, and the
     state composition hover < focused < pressed < disabled from host flags, with no Roc call.
   - `widgets3.blendOptions` runs the transitions.
4. **Identity.** `id` and `class` are already attributes on every node. The test driver has a selector
   matcher, `Tree.matches`, with `tag#id.class` compounds and descendant combinators (`tree.zig` 749–812).
   It is used only by scripts today.

So the host already has a retained tree, classes, and a parsed per-node style that the walk maps to
`dvui.Options`. A stylesheet is "another source of `props.Style` fields, chosen by selectors". The
architecture is ready for option 1.

### 1.2 What DVUI's `Options` can express (the paint side) [verified, `zig-pkg/dvui-0.6.0-dev-*/src/Options.zig`]

DVUI's `Options` can express more than our `Style` exposes:

| CSS concept | DVUI | Our `Style` today |
|---|---|---|
| `background-color` | `color_fill` (+ `_hover`, `_press`) | `bg` |
| `linear-gradient()`, `radial-gradient()` | `ColorOrGradient` with `Gradient.linear` (angle, stops), `.radial` (shape, extent, position, focal). The source comments map them to CSS (`Gradient.zig`) | no |
| `color` | `color_text` | `fg` |
| `border-width` per side | `border: Rect` (4 sides) | one width |
| `border-color` | `color_border` (one color) | one |
| `border-radius` per corner | `corners: CornerRect` | one radius |
| `box-shadow` (one, outer) | `box_shadow`: color, offset, fade (blur), shrink (negative spread), alpha, corners | one `Drop` |
| `padding`, `margin` | `padding`, `margin` (no collapsing) | `pad`. Margins are used internally for `gap` |
| `min-*`/`max-*` | `min_size_content`, `max_size_content` | yes |
| `font-*` | `Font`: family, size, `line_height_factor`, weight `normal \| bold`, style `normal \| italic`, `underline`, `strike` | family, size, bold, italic, line height |
| `backdrop-filter: blur()` | `BlurBackdrop` (dual-Kawase, cached) | no |
| `border-image` | `Ninepatch` fill, hover and press | no |
| `opacity` | window alpha | `opacity` |
| `transform: rotate()` | `rotation` (labels and icons only) | no |

Missing in DVUI: dashed and dotted borders, per-side border colors, multiple or inset shadows, filters other
than the backdrop blur, general transforms, letter-spacing, text shaping (no ligatures, complex scripts or
bidi), and weights other than regular and bold.

### 1.3 DVUI's layout model vs CSS [verified, `BoxWidget.zig`, `WidgetData.zig`; DESIGN 4.9, round2-ui 2.1]

DVUI's layout is immediate mode in one pass:
- A widget asks its parent for a rect (`parent.rectFor(id, min_size, expand, gravity)`), using **its own min
  size from the last frame** (`dvui.minSizeGet(id)`), and reports its new min size up at `deinit`.
- A box packs children in one direction. `expand` shares the free space, each child with weight 1.
  `gravity` places a child on the cross axis.
- `FlexBoxWidget` wraps lines, with `justify_content` set to `start | center` only. `OverlayWidget` stacks
  its children.
- There is no flex-basis or shrink, no weights other than 1, no grid tracks (our `grid_cols` is host code),
  and no `position: absolute` (only `stack` + `anchor`). A size settles one frame late (`Pct`, `Fit`
  columns).

The host emulates the rest:
- `gap` and `justify` (spacers, `walkSeq`), `grid` and `grid_cols`, and border-box sizes.
- Flow `justify` End/Between/Evenly (`widgets3.flowJustify`, measured from the frame before).

Not promised (DESIGN 4.9, last line): "CSS. No percent sizes [since added], no weights other than 1, no
flex-basis or shrink, no absolute position except `stack`, no text shaping."

**The escape hatch exists** [verified]: `Options.rect`.
- "If non-null, child widget is choosing its own place … should not call rectFor or minSizeForChild."
  `WidgetData.init` then uses the rect as given (expanding to the parent's content on an `expand` axis).
- `minSizeReportToParent` is skipped. The widget still records its own min size for the next frame.
- An external layout engine can therefore place every DVUI widget and still read each widget's intrinsic
  size from DVUI. That is option 3.

### 1.4 The web frontend [verified]

`packages/html/Html.roc` styles with real CSS:
- Classes and attributes: `Html.class`, `class_of`, `attr`.
- Inline properties: `style_of(name, f)`, hole kind 14.
- A stylesheet linked from the page (`examples/todomvc/www/index.html` → `style.css`, 268 lines).

The engine is shared (`hostlib/engine/`), so the template, hole and keyed-list machinery is identical on
both hosts. Only the vocabulary differs: `li.todo` on the web, `row.todo` on the desktop.

### 1.5 The same screen today (`examples/desktop/todos.roc`, abridged) [verified]

```roc
view =
	Dvui.window([Dvui.title_of(..), Dvui.size(480, 640), Dvui.theme_of(|m| if (m.dark) Theme.dark else Theme.light)], [
		Dvui.column([Dvui.style(page)], [
			Dvui.row([Dvui.gap(8)], [
				Dvui.text_input([Dvui.id("new"), Dvui.width(Fill), Dvui.placeholder("What needs to be done?"),
					Dvui.value_of(|m| m.draft), Dvui.on_input(|v, m| { ..m, draft: v }).quiet(),
					Dvui.on_submit(|_, m| add(m)).keeps_items()]),
				Dvui.button([Dvui.id("theme"), Dvui.on_click(|m| { ..m, dark: !m.dark })], [Dvui.text("Theme")]),
			]),
			Dvui.scroll(Vertical, [Dvui.height(Fill)], [Dvui.column([Dvui.gap(4)], [Dvui.each(todos_lens, |t| t.id, item)])]),
			Dvui.label([Dvui.fg(Token(TextMuted))], [Dvui.text_of(|m| "${left(m).to_str()} left")]),
		]),
	])

page = Style.new.pad(16).gap(8).bg(Token(Surface))
row_style = |st| Style.new.gap(8).align(Center).pad_xy(8, 4).radius(4).bg(if st.hovered Token(PrimaryWeak) else Default)

item =
	Dvui.row([Dvui.class("todo"), Dvui.styled(row_style)], [
		Dvui.checkbox([Dvui.checked_of(|t| t.done), Dvui.on_toggle(|b, t| { ..t, done: b })], []),
		Dvui.label([Dvui.width(Fill), Dvui.wrap(Words)], [Dvui.text_of(|t| t.title)]),
		Dvui.button([Dvui.class("remove"), Dvui.on_click_remove({})], [Dvui.text("x")]),
	])
```

What the existing styling does well:
- It is type-checked per widget.
- It needs no Roc call per hover.
- Themes are typed seed themes with 29 derived roles, and a switch is one hole.

What a CSS user misses:
- Selectors and the cascade: "every `.todo` row".
- Familiar property names and units.
- Copy-paste from the web, and one place for the look instead of looks scattered through view code.
- Designer-owned files, and hot reload.

---

## 2. Option 1: a CSS subset compiled onto today's DVUI path

### 2.1 The app's side

```css
/* todos.css: imported at compile time; the theme's roles are custom properties */
.page            { padding: 16px; gap: 8px; background: var(--surface); }
.page > row      { gap: 8px; }
#new             { flex: 1; }
.todo            { gap: 8px; align-items: center; padding: 4px 8px; border-radius: 4px;
                   transition: background-color 120ms; }
.todo:hover      { background: var(--primary-weak); }
.todo > label    { flex: 1; white-space: normal; }
.todo .remove    { color: var(--danger); }
.list            { gap: 4px; }
.count           { color: var(--text-muted); }
@media (prefers-color-scheme: dark) {
  .todo:hover    { background: var(--primary-strong); }
}
```

```roc
import "todos.css" as todos_css : Str

view =
	Dvui.window([Dvui.stylesheet(todos_css), Dvui.title_of(..), Dvui.size(480, 640), Dvui.theme_of(..)], [
		Dvui.column([Dvui.class("page")], [
			Dvui.row([], [
				Dvui.text_input([Dvui.id("new"), Dvui.placeholder(".."), Dvui.value_of(..), Dvui.on_input(..).quiet(), Dvui.on_submit(..).keeps_items()]),
				Dvui.button([Dvui.on_click(|m| { ..m, dark: !m.dark })], [Dvui.text("Theme")]),
			]),
			Dvui.scroll(Vertical, [Dvui.height(Fill)], [Dvui.column([Dvui.class("list")], [Dvui.each(todos_lens, |t| t.id, item)])]),
			Dvui.label([Dvui.class("count")], [Dvui.text_of(..)]),
		]),
	])

item = Dvui.row([Dvui.class("todo")], [
	Dvui.checkbox([Dvui.checked_of(..), Dvui.on_toggle(..)], []),
	Dvui.label([], [Dvui.text_of(|t| t.title)]),
	Dvui.button([Dvui.class("remove"), Dvui.on_click_remove({})], [Dvui.text("x")]),
])
```

How the pieces fit:
- **The view has structure and behaviour, the sheet has the look.** Typed props remain and win over the
  sheet, as inline `style=""` wins in a browser. That is the migration path: existing apps are unchanged.
- **Files.** The sheet comes from Roc's compile-time file import, so release apps load nothing from the file
  system, as the assets policy requires ("Desktop: embedded assets"). `Dvui.stylesheet` is a window prop.
- **Model-dependent sheets.** `Dvui.stylesheet_of(|m| ..)` is one hole: a theme pack, or a user's custom CSS.
- **Hot reload in development** needs no new host feature. A dev build watches the file with the existing
  `File.watch!` (`watch.zig`), reads it, and stores the text in the model behind `stylesheet_of`.
- **Type selectors are our tag names:** `window`, `column`, `row`, `flow`, `stack`, `grid`, `scroll`,
  `label`, `button`, `text_input`, `checkbox`, ... (`tree.zig` `kindOfTag`). Aliases for HTML names
  (`input`, `div`) are an open question (section 10).

### 2.2 The host's side (design)

A new renderer-agnostic module pair goes next to `tree.zig`:
- `css.zig`: a tokenizer and parser for the subset, with errors as check lines naming the line and column.
- `cascade.zig`: rule indexing, matching and computed styles.

The output is the **existing `props.Style`**, so the walk, the states, the transitions and the goldens'
machinery are unchanged.

1. **Parse once per sheet value** (at mount, and when a `stylesheet_of` hole changes).
   - Selectors are type, `.class`, `#id`, `*`, compounds, descendant ` ` and child `>`, and lists `,`.
   - Pseudo-classes are `:hover :focus :focus-within :active :disabled :checked`. Later:
     `:first-child :last-child :nth-child(an+b) :not()` and the sibling combinators `+` and `~`.
   - At-rules: `@media (prefers-color-scheme: dark|light)`, `(prefers-reduced-motion)`, and
     `(min-width|max-width: Npx)` of the window.
   - Custom properties `--x` and `var(--x, fallback)`.
   - Each declaration's value is converted to today's wire value once (`16px` → `pad 16`, `#2864dc` →
     `#2864dcff`, `var(--primary)` → token `@primary`) and then goes through `props.apply` unchanged.
     A property we cannot express is a check line, once per sheet.
2. **Index the rules** by the rightmost compound's id, else its first class, else its type, else
   universal, as browsers do.
3. **Compute at structural events, not per frame:**
   - at `clone` (mount);
   - when a `class`/`id` hole changes (`class_of`);
   - when an ancestor's classes change (subtree);
   - when the sheet or the media state changes (window scheme, size breakpoint, reduced motion);
   - when a keyed `move` changes a node's parent (in practice never: a keyed list keeps its parent).
   The order is UA defaults (`widgetDefaults`) < sheet in specificity and order < the node's own static
   props < its prop holes.
   - This replaces `n.style = p.style` in `clone` and the base of `restyle` with "the cascaded base, then
     the prototype's props".
   - Today the prototype's statics are parsed into `Proto.style` once. With a sheet they become a short
     list of `(name, value)` pairs applied after the cascaded base: a few `props.apply` calls at mount.
4. **Pseudo-classes on the subject compound cost nothing per frame.**
   - `.todo:hover { background: .. }` is written into the node's `hover` `StateProps`. The walk already
     composes `hover < focused < pressed < disabled` from the host flags each frame.
   - That is exactly the `styled` mechanism today, minus the Roc sampling.
   - The same limit applies: a state can change `bg`, `fg`, `border`, `radius`, `shadow` and `opacity`
     (paint). A layout property in a state (`.x:hover { padding: .. }`) is a check line. Browsers allow it,
     but it would mean relayout on hover.
5. **Pseudo-classes on an ancestor** (`.todo:hover .remove { opacity: 1 }`): the rule is flagged
   state-dependent. When the walk flips `hovered`/`focused`/`pressed` on a node that some flagged rule's
   compound can match, it re-cascades that node's subtree. This is rare, bounded by the subtree, and
   happens only on a state change (M2).
6. **Style sharing.**
   - Computed bases are interned. Nodes with the same parent base, tag, id, classes and state share one
     base: the "style sharing cache" of browsers.
   - A keyed `each` of 10,000 rows computes the cascade a handful of times, not 10,000 times (measured in
     2.4).
   - Positional selectors (`:nth-child`) defeat sharing and force a re-cascade of the siblings on a splice.
     They are M2 and documented as costly.
7. **Inheritance.**
   - `color`, the `font-*` properties, `line-height`, `text-align` and the custom properties inherit.
     Today `color` and the font already flow through `Ctx` (`childCtx`, `fontOf`).
   - Custom properties are stored per computed base, as a small table and its hash.

**Themes as custom properties.**
- Every `Color.Role` is predefined as a custom property naming the token: `--surface` → `@surface`,
  `--primary-weak` → `@primary_weak`, and `Custom("chart")` → `--x-chart`.
- The value stays a token, so the walk resolves it against the window's theme table each frame. A theme
  switch is still one hole with zero re-cascade, and per-window themes keep working.
- A sheet may also define its own literal variables (`--accent: #e0a`).
- `@media (prefers-color-scheme: dark)` reads the same `Walker.dark` that `theme_auto` uses: the input
  driver's `scheme`, `SHP_COLOR_SCHEME`, or `SDL_GetSystemTheme()`.

### 2.3 What maps, what does not

| CSS | Maps to | Status |
|---|---|---|
| `background`/`background-color` (color, `var()`) | `bg` | M1 |
| `linear-gradient()`, `radial-gradient()` | DVUI `Gradient` (new `Style` field) | M2 |
| `color`, `opacity` | `fg`, `opacity` | M1 |
| `border`, `border-width`, `border-color`, `border-style: solid\|none` | `border` | M1. Per-side widths M2. Dashed, dotted and per-side colors: no |
| `border-radius` (1–4 values) | `radius` (per corner M2) | M1 (uniform) |
| `box-shadow` (one, outer) | `shadow` (+ spread → `shrink`) | M1. Multiple and inset: no |
| `padding` (1–4 values) | `pad` | M1 |
| `margin` | DVUI `margin` | M2 (no collapsing, and it adds to `gap`) |
| `width`/`height`: `Npx`, `N%`, `auto`; `min-*`, `max-*` | `Px`, `Pct` (one-frame lag), `Fit` | M1 |
| `flex: 1` / `flex-grow: 1` | `Fill` on the parent's main axis | M1. `flex-grow` other than 0 or 1, `flex-shrink`, `flex-basis`: check line until M3 |
| `display: flex; flex-direction: row\|column` | the box's direction (`row`/`column` differ only in `dir`, `walkContainer`) | M2 (the host picks the direction from the style) |
| `flex-wrap: wrap` | `flow` (`FlexBoxWidget`) | M2 |
| `display: grid; grid-template-columns: 120px 1fr auto 20%` | `grid_cols` (Px, Fill, Fit, Pct) | M2. `fr` other than 1, rows, areas and spans: M3 |
| `display: none` | skip the node in the walk | M1 (cheap) |
| `gap` / `row-gap` / `column-gap` | `gap` | M1 (one value; two values on `flow` only) |
| `align-items`, `align-self`, `justify-content` (start, center, end, stretch, space-between, space-evenly) | `align`, `align_self`, `justify` | M1. `space-around` is approximated |
| `position: absolute; inset` | `stack` + `anchor` only | M3 |
| `overflow: auto\|scroll` | needs a `scroll` widget (kinds are fixed) | No: use `Dvui.scroll` |
| `font-family`, `font-size`, `font-style`, `line-height`, `text-align` | `font`, `font_size`, `italic`, `line_height`, `text_align` | M1 |
| `font-weight` | 400 and 700 only (others snap, with a check line) | M1 |
| `text-decoration: underline\|line-through` | DVUI `Font.underline`, `strike` | M2 |
| `white-space`, `text-overflow: ellipsis` | `wrap` (Words / Clip / Ellipsis) | M1 |
| `letter-spacing`, `text-transform`, `text-shadow`, `font-variant` | | No |
| `cursor` | `cursor` | M1 |
| `transition: <props> <ms> [timing]` | `transition` (ease-out cubic; colors and opacity) | M1 (duration). Timing functions M2 (DVUI has `easing.zig`) |
| `@keyframes`, `animation` | | Later. Each needs frames while it runs (`dvui.timer`), and idle must stay at 0 frames when nothing runs |
| `transform`, `filter` | | No. Only `rotation` on labels and icons |
| `backdrop-filter: blur()` | `BlurBackdrop` on overlays | M2 |
| `outline` (focus ring) | the theme's `focus` color | M2 |
| Selectors `+ ~ :not() :nth-child() :is() :where()`, attribute selectors | | M2 for `:not`, `:nth-child`, `:first-child`, `:last-child`. Others are cheap later |
| `!important`, `@layer`, `@import`, `@supports`, `@container` | | `!important` M2. The others: no |

**What the CSS subset cannot fix on DVUI's layout** (until M3): weights, shrink and basis, real grid tracks
and spans, absolute positioning, and the one-frame settle of `%`/`Fit`. Each is a check line ("`flex: 2`:
DVUI gives every growing child the same share"), never a silent difference.

### 2.4 Performance [measured]

`.tmp/css-design/cascade.zig` models the design above:
- a CSS parser with the subset's selectors, custom properties and `var()`;
- buckets by the rightmost key;
- right-to-left matching;
- a sort by specificity;
- per declaration, a value parse into a style struct;
- interning, and the sharing cache.

Built with `zig test -OReleaseFast` (Zig 0.17.0), capped at 16 GB with `systemd-run`, on this machine (AMD
Ryzen with a Radeon 890M). The best of 5 runs, for a **full** cascade of every node:

| Tree | Nodes | Rules | No sharing | With sharing |
|---|---|---|---|---|
| Todo list (realistic) | 2,000 | 62 / 512 | 0.10 ms / 0.10 ms | 0.03 ms / 0.03 ms |
| Todo list | 20,000 | 62 / 512 | 1.00 ms / 1.03 ms | **0.30 ms / 0.30 ms** (19,984 hits) |
| Random tree, 34 classes, random states (pessimistic) | 20,000 | 62 / 512 | 2.8 ms / 5.5 ms | 2.3 ms / 5.6 ms |

- Parsing a 17 KB sheet with 512 rules takes 70–140 µs.
- A random tree with 2–15 candidate rules per node costs 50–300 ns per node uncached.
- None of this runs per frame:
  - The cascade runs only at the structural events of 2.2.3.
  - Hover, focus and press stay host flags composed in the walk, as today, so they add 0 per frame.
  - A `class_of` toggle on one row re-cascades that row's subtree: about 4 nodes, under a microsecond.
- Mounting 10,000 rows (`?n=10000`) adds roughly 0.15–0.5 ms once, inside a mount that is far costlier
  already (blocks, cells) [inferred from the table].
- The per-frame render cost is exactly today's: the same `dvui.Options`.
- Memory:
  - Every node already holds a `props.Style`, so there is no new per-node style.
  - New is the sheet: rules plus declarations, a few tens of KB for 500 rules.
  - The interned bases are one `props.Style` each, for each distinct (parent base, tag, classes, state):
    10 for the todo list, about 1,250 for the random tree.

### 2.5 Effort, size, risk

- **Effort** [inferred from comparable batches]:
  - M1 is ~1,200–1,800 Zig lines: the tokenizer and parser ~600, the cascade and sharing ~400, value
    conversion ~300, and the `clone`/`restyle` changes ~100. Plus ~60 Roc lines (`stylesheet`,
    `stylesheet_of`, token custom properties) and tests. About one batch.
  - M2 is about one batch.
- **Binary size:** about +40–80 KB on a 9.6 MB stripped counter [inferred: comparable to `decor.zig`'s
  +32 KB for ~600 lines]. No new dependency.
- **Risks:**
  - Users expect browser CSS. Every unsupported property must be a check line, documented in one table.
    The check host and the window driver already fail tests on check lines.
  - Two styling surfaces (props and CSS): the docs should lead with one (CSS for looks, props for
    one-offs).
  - Layout semantics differ from the web until M3.
- **Testing:**
  - The existing `.styles` goldens dump the options as drawn, so a sheet is covered by the same goldens.
    `todos.roc` rewritten with `todos.css` must give **byte-identical** `.styles` and `.rects` goldens.
    That is the M1 exit check.
  - New parser unit tests (`zig test`), cascade unit tests (specificity, order, inheritance, states,
    `var()`, media), and a `cascade` debug dump line ("node n12 matched `.todo` `.todo:hover`") for app
    authors.
- **Typed props vs CSS strings:**
  - Props stay type-checked at compile time.
  - CSS text is checked when the host loads the sheet: every unknown property, bad value or unsupported
    selector is a check line, which a debug build prints and every test run fails on.
  - Option 2 gives compile-time safety for teams that want it.
- **Web:**
  - A sheet that uses only classes, ids and custom properties can be shared with `Html` apps.
  - Type selectors (`row` vs `div`) and layout semantics (until M3) cannot.
- **Renderer roadmap:** independent. The cascade produces `props.Style`, so the DVUI SDF fast path
  (`RENDERER-OPTIONS.md` option 1) changes only how `Rect.fill` draws what the options say. With a
  GPUI/Blitz-style swap (option 2 there), the cascade stays in the renderer-agnostic layer and feeds the new
  renderer's style objects.

---

## 3. Option 2: typed CSS in Roc

The same host engine is fed with rules built in Roc, so selectors and properties are checked at compile
time. The rule body **is today's `Style`**, so there is one property vocabulary and no new names to learn
for existing users.

Verified sketch (`.tmp/css-design/css/Css.roc`; `tools/roc/roc test .tmp/css-design/css/main.roc` passes,
16 tests):

```roc
Css := { rules : List({ sel : Css.Sel, body : Style }) }.{
	Kind : [Any, Window, Column, Row, Label, Button, TextInput, Checkbox, Scroll]
	State : [Hover, Focus, Pressed, Disabled]
	Sel := { steps : List((Css.Step, [Desc, Child])) }.{
		kind : Css.Kind -> Css.Sel
		class : Str -> Css.Sel
		id : Str -> Css.Sel
		hover : Css.Sel -> Css.Sel          ## .todo:hover
		disabled : Css.Sel -> Css.Sel
		child : Css.Sel, Css.Sel -> Css.Sel   ## .todo > label
		inside : Css.Sel, Css.Sel -> Css.Sel  ## .todo .remove
		to_str : Css.Sel -> Str
	}
	sheet : List({ sel : Css.Sel, body : Style }) -> Css
	to_wire : Css -> Str                    ## "selector\tname\tvalue" lines, today's wire values
}

expect {
	todo = Css.Sel.class("todo")
	s = Css.sheet([
		{ sel: todo, body: Style.new.gap(8).pad_xy(8, 4).radius(4) },
		{ sel: todo.hover(), body: Style.new.bg(Token(PrimaryWeak)) },
		{ sel: todo.child(Css.Sel.kind(Label)), body: Style.new.width(Fill) },
	])
	s.to_wire().contains(".todo:hover\tbg\t@primary_weak")
}
# dbg output:  .todo  pad 8 4 8 4 / .todo gap 8 / .todo radius 4 / .todo:hover bg @primary_weak / .todo > label width fill
```

The todos screen in option 2:

```roc
sheet : Css
sheet = {
	todo = Css.Sel.class("todo")
	Css.sheet([
		{ sel: Css.Sel.class("page"), body: Style.new.pad(16).gap(8).bg(Token(Surface)) },
		{ sel: todo, body: Style.new.gap(8).align(Center).pad_xy(8, 4).radius(4) },
		{ sel: todo.hover(), body: Style.new.bg(Token(PrimaryWeak)) },
		{ sel: todo.child(Css.Sel.kind(Label)), body: Style.new.width(Fill).wrap(Words) },
		{ sel: todo.inside(Css.Sel.class("remove")), body: Style.new.fg(Token(Danger)) },
	])
}
# view: Dvui.window([Dvui.sheet(sheet), ..], ..) and the same class-only view as in 2.1
```

Compared with option 1:
- **Pro:** a misspelled property, color role or alignment is a compile error with a "Maybe ... should be"
  hint, as typed tokens are today. Selectors cannot be malformed. Values are typed (`Px`, `Fill`, `Token`),
  and a sheet can be computed (`Css.sheet(rules.concat(dark_overrides))`).
- **Con:**
  - It is not text that designers can paste, and not shareable with web tools.
  - `:hover` and the other states only accept what states can take. That is enforceable by type: a
    `StateStyle` record with only paint fields. Today's `Style` record does not enforce it, so the sketch
    does not either.
- **Pro over today's `Style` builder:** the look leaves the view code. One rule styles every `.todo`
  wherever it is, instead of `Dvui.styled(row_style)` on each node.
- **Cost:** ~150–300 Roc lines (the module, the media and state variants, `to_wire`, `to_css` for 5a). The
  host only needs a second entry point that takes pre-parsed `selector\tname\tvalue` lines and skips the
  value conversion of option 1. Its selector parser is shared.
- **Compile-time cost:** a sheet is a top-level constant, built at start like the view (one more
  `Str.join_with` over a few hundred lines) [inferred: negligible next to template lowering].

Both front doors produce the same `Rule` list in the host, so an app can use a `.css` file, a `Css` value,
or both (for example a typed base sheet plus a user's custom CSS from settings).

---

## 4. Option 3: a real CSS layout engine under the DVUI widgets

**Goal.** `display: flex|grid|block`, `flex-grow/shrink/basis`, grid tracks, spans, areas, `fr`, `auto`,
`minmax()`, `position: absolute`, and `%`, all computed by a CSS layout algorithm. DVUI then draws each
widget and handles its input at the rect we give it.

**Mechanism** [verified that the hook exists; the rest is design]:
1. **Layout pass before the walk.** It runs only when something is layout-dirty (the tree's `dirty.layout`
   with `subtree` propagation already exists), when the window resizes, or when a leaf's intrinsic size
   changed. It runs over the **walked** nodes only: culled list rows stay out, and `cull.zig` keeps feeding
   spacers.
2. **Intrinsic sizes ("measure functions").**
   - Text uses `dvui.Font.textSize` with the node's font (exact, no frame lag).
   - Widgets with internal layout (button chrome, checkbox, slider, text entry, select, image) use DVUI's
     own recorded min size from the last frame (`dvui.minSizeGet(id)`): one settle frame on first show, as
     today.
3. **The walk passes `Options.rect`** (relative to the parent's content rect) instead of
   `expand`/`gravity`/`min_size_content`. DVUI then skips `rectFor` and `minSizeForChild` (`WidgetData.init`,
   `minSizeReportToParent`).
   - Our host code for `gap`, `justify`, `grid` and `grid_cols`, and `flowJustify` goes away: the engine
     does it.
4. **Boundaries.**
   - Overlays (dialog, popover, menus, which are DVUI floating windows) are separate layout roots.
   - A `scroll` is a container whose content box the engine sizes on the scroll axis with an unbounded
     available size.
   - Text entries and DVUI's own composite widgets (tabs body, split panes, tables) are leaves, or roots
     of their own content.

**Engine choices.**

| Engine | Language, license | Algorithms | Fit | Notes |
|---|---|---|---|---|
| **Taffy** | Rust, MIT [source] | Block, Flexbox, CSS Grid [source] | Prebuilt static lib with a C ABI, linked like `libaccesskit.a` today | C bindings are "WIP" [source], so we would write a ~300-line C-ABI shim crate. Used by Servo, Blitz, Bevy, Zed (GPUI), Slint, Lapce [source]. A Rust toolchain in our build or a prebuilt per-target archive (no `cargo` on this machine today [verified]) |
| **Yoga** | C++ with a C API, MIT | Flexbox. Grid is in open PRs (Feb–Apr 2026), not released [source] | Zig compiles C++ | Flexbox only for now. Mature (React Native) |
| **Clay** | C single header, zlib or MIT [source] | Its own flex-like model, no wrap, no grid | Trivial to link | Not CSS. No |
| **Our own in Zig** (port of Taffy's flexbox and grid) | Zig, ours | Flexbox and grid as needed | No dependency, our allocator and test style | ~3–5k lines [inferred: Taffy's flexbox and grid modules are of that order]. Taffy's spec fixtures could be reused for conformance [inferred] |

**Feasibility and risks.**
- **DVUI's immediate mode is not an obstacle**, because `Options.rect` is a supported mode (the "Scroll
  Canvas" demo uses it) [verified]. The risk is in the details:
  - widgets that assume they are packed (some size their content from `rectFor`);
  - `expand` combined with `rect`;
  - our `equal`, `stack` + `anchor` and `flow` paths;
  - the culling math, which measures rows by DVUI rects today.
- **Goldens:** every `.rects` golden would be re-baselined once (sub-pixel differences at least). Use a
  per-window switch (`layout: css`) during the transition, so both layouts run in the test suite.
- **Performance:**
  - Layout runs only on layout-dirty frames, not on hover or paint frames, and only over walked nodes (a
    culled list of 10k rows lays out ~30 rows plus spacers).
  - Taffy and Yoga cache per node. A full relayout of a few thousand walked nodes should be well under
    1 ms [inferred, not measured here: no Rust toolchain]. The M3 spike measures it with
    `desktop-test-dvui`'s timing.
  - Today, DVUI does its own layout every frame inside the walk anyway.
- **Effort:**
  - With Taffy: a prebuilt lib, the shim, the measure plumbing, the walk changes and the goldens. About 2
    batches. The build gains a pinned prebuilt Rust archive per target, which the AccessKit precedent
    covers.
  - With our own Zig port: about 3 batches, no foreign dependency.
- **Binary size:** Taffy, about +0.3–1 MB stripped [inferred]. A Zig port is smaller.

**How it composes:**
- Option 3 is option 1's missing half. The cascade computes `display`, `flex-*` and `grid-*`, and the layout
  engine consumes them.
- The renderer is unchanged: the same DVUI widgets, the same SDL_Renderer GPU path.
- If the renderer is ever swapped (`RENDERER-OPTIONS.md` option 2, GPUI), GPUI already lays out with Taffy,
  so a Taffy-based M3 means identical layout across that swap.

---

## 5. Option 4: existing CSS-styled native engines

Each row: license, size, maturity, platforms, CSS coverage, rendering, a11y and IME, and fit with our host
boundary. The fit is measured against the retained tree in, event records out, the renderer never calling
Roc during a frame, and Roc on the main thread (`RENDERER-OPTIONS.md`, "The renderer boundary").

### 4a. Blitz (DioxusLabs): Stylo + Taffy + Parley + Vello

- **What it is** [source]: a modular HTML/CSS engine.
  - `blitz-dom` (DOM, style resolution with Servo's **Stylo**, layout with **Taffy**, text with **Parley**,
    events), `blitz-paint` (to AnyRender), a Vello (wgpu) renderer.
  - `blitz-shell` (winit, **AccessKit**, muda menus). `blitz-html` (html5ever).
- **Status** [source]: "beta". blitz-html 0.3.0-alpha.4 (May 2026). Dioxus Native 0.8.0-alpha.
  - The README goals include flexbox, grid, table, block, inline, absolute/fixed, complex selectors, media
    queries and CSS variables.
  - Form controls are a goal. There are **no bindings for other languages yet**.
- **License:** MIT or Apache-2.0, with `stylo_taffy` MPL-2.0 [source]. Stylo itself is MPL-2.0.
- **Rendering:**
  - Vello is a GPU compute renderer on wgpu (Vulkan, Metal, D3D12).
  - `vello_hybrid` (CPU path processing, GPU fine raster) and `vello_cpu` are alternatives [source].
  - Text is shaped (Parley: ligatures, complex scripts, bidi). That beats DVUI's stb_truetype.
  - Meets the GPU bar.
- **Performance:** no published frame-time numbers found [source search came up empty].
  - Stylo is the Firefox style engine (parallel, with a sharing cache). Taffy is cached.
  - Expected to be at least comparable to today on dense UIs [inferred]. This needs a spike.
- **Fit:**
  - Blitz-dom has a Rust DOM mutation API. Our engine's sink ops (template, clone, attr, text, move,
    remove) map naturally onto DOM mutations [inferred].
  - Events come back as DOM events, and form controls are Blitz's own.
  - But Blitz wants to own the loop (winit), and it is a Rust dependency tree of hundreds of crates:
    a large build, a toolchain, a prebuilt archive [inferred].
- **IME and text editing:** Parley has an editor, but IME integration in Blitz's inputs is not documented
  [source: README silent].
- **Size:** tens of MB of Rust [inferred: Stylo alone is large].
- **Verdict:** the most credible "real CSS on the GPU without a browser". This is option 5b's engine.
  Long-term; not now (beta, no C API, a loop owner, a Rust toolchain).

### 4b. Servo embedding

- **Facts** [source]: `servo` 0.1.0 on crates.io (2026-04-13), with an embedding API around `WebView`,
  `ServoBuilder` and pixel readback. Later work grafts the accessibility tree into the embedder's.
  Companion crates reached 0.5 by August 2026.
- **It is a whole browser:** JS engine (SpiderMonkey), WebRender (GPU), Stylo, Taffy.
- **Fit:** it would run `packages/html` with our wasm block platform inside it, like a webview. JSPI depends
  on SpiderMonkey, which has had it since Firefox 153 [source].
- **Cost:** a full browser's size and build (C++ and Rust, a SpiderMonkey build), MPL-2.0.
- **Verdict:** no gain over a system webview (4j) for our use, at a much higher build cost.

### 4c. Sciter

- **Facts** [source]:
  - A proprietary engine with a free binary tier ("use Sciter in binary form as it is published") and paid
    source access: Indie+ $620 for Windows, macOS and Linux; Business+ $2,720.
  - A compact single library ("4–8 MB").
  - Its own CSS dialect: `flow: horizontal|vertical|grid()`, flex units, plus `display: flex` in newer
    versions.
- **Rendering** [source]: backends are Direct2D (Windows), CoreGraphics (macOS), Cairo (GTK on Linux), and
  Skia on OpenGL on all platforms.
  - **On Linux only the Skia/OpenGL path meets the GPU bar.** The Cairo path is CPU.
- **Fit:**
  - Sciter owns the window and loop, and its scripting is JS (Sciter.JS).
  - A host could drive its DOM through the C API. Our engine's ops map to DOM calls, and its events come
    back through C callbacks [inferred].
- **Accessibility:** a11y on Windows (UIA). Linux a11y is not documented [inferred].
- **Verdict:** a closed-source core is a poor fit for an open SDK. The CSS dialect is not the web's (DevX is
  "CSS-like").

### 4d. Ultralight

- **Facts** [source]:
  - WebKit-based HTML/CSS/JS renderer.
  - Pricing: free under $200K turnover and $200K funding, with no JIT and 60 FPS cap in the free build;
    Indie $395 per title; Pro $4,500 per title.
- **Rendering** [source]: CPU mode (SIMD, the default) or a **GPUDriver** we implement (D3D, Metal, OpenGL
  ...). The GPU driver mode meets the bar.
- **Fit:** an off-screen view whose rendering we composite. We would implement the GPU driver over SDL_GPU
  or OpenGL [inferred].
- **Verdict:** proprietary and revenue-capped. Out for an open SDK whose users ship their own apps.

### 4e. litehtml

- **Facts** [source]:
  - BSD-3-Clause. "Lightweight HTML rendering engine with CSS2/CSS3 support". Parsing and layout only.
  - The host implements `document_container` (draw text, images, borders, load fonts).
  - Grid is partial. Flexbox is only partly documented (downstream projects report "basic flexbox works").
- **Rendering:** none of its own. We would draw through DVUI's primitives on the GPU (meets the bar).
- **Fit:**
  - It is a document engine, with no widgets, no text input and no IME. Our widgets would have to be placed
    over its boxes.
  - It answers "CSS layout", not "CSS-styled widgets", and worse than option 3's Taffy.
- **Verdict:** no.

### 4f. RmlUi

- **Facts** [source]:
  - MIT. C++. RCSS, which follows CSS2 plus flexbox.
  - Known gaps: no flex `gap`, no `flex-basis: content`, no CSS grid.
  - Box shadows, gradients, filters and backdrop-filter since 6.0. Variables in animations, `@font-face`
    and SDL-backend IME in 6.3. Data bindings.
- **Rendering:** through a render interface. Shipped backends include GL3, Vulkan, DirectX 11 and 12, and
  SDL [source]. Meets the bar. The 6.0 effects need the GL3 renderer [source].
- **Fit:**
  - RmlUi is retained, so our sink ops would mutate its DOM.
  - It needs C++ in our build (Zig compiles it) and a C shim [inferred].
- **Accessibility:** none found [source: releases silent]. That is a regression from today's AccessKit
  support.
- **Verdict:** a solid game UI. The missing grid, missing `gap` and missing a11y make it worse than option
  1 + 3 for desktop apps.

### 4g. GTK4 CSS

- **Facts** [source]:
  - GTK4 styles widgets with real CSS selectors on "CSS nodes" and supports the paint properties: colors,
    fonts, text decoration and shadow, `box-shadow`, borders and `border-image`, outline, backgrounds,
    transitions, `@keyframes` animations, `filter`, `transform`, margin and padding, `min-width`/`height`.
  - **No `display`, `flex`, `grid`, `width` or `height`, `position`.** Layout belongs to the layout managers
    (`GtkBoxLayout`, `GtkGridLayout`).
- **Rendering** [source]: GSK. Vulkan is the default on Wayland since 4.16, NGL elsewhere. There are driver
  regressions on some hardware (NVIDIA 470, Raspberry Pi). GPU: meets the bar.
- **Fit:**
  - A whole toolkit swap, with its own loop and widgets, LGPL.
  - Even then, CSS covers only the looks. That is the same ceiling as option 1 without option 3.
  - It also brings native a11y (AT-SPI) and IME, which we already have through DVUI and AccessKit, and GNOME
    look by default.
- **Verdict:** no. All the cost of a toolkit swap for the CSS coverage option 1 gives.

### 4h. Qt Widgets QSS

- **Facts:** Qt Style Sheets give CSS2 selectors and the box model for QWidget looks. Layout is QLayout.
  QWidgets paint with the raster engine into a backing store [inferred from Qt's architecture, well known].
  QML (GPU scene graph) does not use QSS.
- **Verdict:** **out.** It is CPU-rasterized for the widget path that QSS styles, it is a toolkit swap, and
  it is LGPL or commercial.

### 4i. Slint

- **Facts** [source]: GPL-3.0, royalty-free (desktop, with attribution) or commercial. GPU renderers (Skia,
  FemtoVG) or software. Styling is its own `.slint` language with themes, and layout uses Taffy internally
  [source: Taffy README].
- **Verdict:** not CSS. Out of scope.

### 4j. A system webview: the `Html` frontend as-is in a desktop shell

**What it is.** Package `packages/html` plus the block platform's wasm and `runtime.js` (they already run in
browsers) inside a native window with the OS webview:
- **WebView2** (Chromium) on Windows.
- **WKWebView** on macOS.
- **WebKitGTK** on Linux.

These are the engines Tauri/wry use. A small native shell (Zig, or wry through a C ABI) provides what the
browser does not.

**DevX.** Full CSS (it is a browser): devtools, the same app code as on the web. The `examples/todomvc` app
runs unchanged:

```roc
Html.el("li", [Html.class_of(|t| if t.done "completed" else "")], [
	Html.el("div", [Html.class("view")], [
		Html.el("input", [Html.class("toggle"), Html.attr("type", "checkbox"), Html.bool_of("checked", |t| t.done), Html.on("change", toggle)], []),
		Html.el("label", [], [Html.text_of(|t| t.title)]),
		Html.el("button", [Html.class("destroy"), Html.on_click_remove({})], []),
	]),
])
```

**What fits and what does not.**
- **In-browser already:** the UI engine, `Io` tasks, `pf.Task` and `WebSocket` (phase 18, over JSPI and the
  browser's WebSocket), and HTTP via `fetch`. The model, the view and the DOM patches live in one process.
  **No IPC per frame or per event.**
- **Needs IPC to the shell:** stdio, files and `File.watch!`, raw TCP/TLS, native dialogs and menus, child
  OS windows (one webview each, with shared state through IPC), and CORS-free HTTP (a custom scheme origin
  hits CORS; the shell proxies) [inferred].
- **JSPI** is required by our web tasks (`Io`, `Task`, `load`) [verified: phase 18 notes].
  - WebView2 has had it since Chromium 137 (2025-05). WKWebView should have it with Safari 27 (2026-09)
    [source; WKWebView = Safari's engine, inferred].
  - **WebKitGTK: unconfirmed.** The WebKit JSPI bug was still NEW in Dec 2025 even as Safari 27 shipped it.
    WebKitGTK 2.52 sources contain JSPI gate code, but its release notes do not list it [source].
  - Without JSPI, task-based apps do not run on Linux. That is the gating risk.
- **GPU and performance:**
  - WebView2 and WKWebView are GPU-composited and GPU-rasterized.
  - WebKitGTK has used Skia with GPU rendering by default since 2.46, and GPU tile workers since 2.48
    [source]. But Tauri documents Linux graphics workarounds (`WEBKIT_DISABLE_DMABUF_RENDERER=1`, which
    "degrades renderer performance"; forcing Skia CPU rasterization on 2.52 for some drivers) [source].
  - So Linux GPU quality varies by driver. It meets the bar where the GPU path works, and falls back to
    CPU raster where it does not.
  - Dense UIs are browser-class (fast style and layout, GPU compositing). 10k-row lists need virtualization
    in the app or `content-visibility: auto`, because our `Html` `each` is not virtualized as `cull.zig` is
    [inferred].
  - Startup and memory: a multi-process webview, roughly 100–200 MB RSS and a few hundred ms to first paint
    [inferred]. Today's host idles at 0 % CPU and 0 frames.
- **Size:** small binary with the system webview (Tauri apps are a few MB) [inferred]. Bundling Chromium
  (CEF, Electron) is 100+ MB but removes the WebKitGTK risk.
- **Accessibility and IME:** the browser's, which are mature.
- **Testing:** our `.styles` and `.rects` goldens do not apply. Html has its own tests (render law, e2e).
- **What we lose:** the DVUI desktop host's native widgets, its retained-tree culling, the window driver,
  and its idle-0 guarantees. The two frontends (`Html` vs `Dvui`) remain separate vocabularies.

**Verdict.** It is a real product option for "a web app on the desktop with full CSS", and cheap: a shell
plus IPC for host-only I/O, about 1–2 batches [inferred]. **It does not make `Dvui` styled by CSS.** It
replaces Dvui for apps that choose it. Gate it on JSPI in the WebKitGTK of current distros, which a 30-minute
spike can check.

---

## 6. Option 5: other radical ideas

### 5a. One CSS-in-Roc for both frontends

Option 2's `Css` value gets a second emitter, `to_css : Css -> Str`, real CSS text that an `Html` app puts in
a `<style>`.
- Class rules, ids, states (`:hover`) and custom properties map 1:1.
- Theme roles become `--surface: #...` on `:root`, from `Theme.roles` (already computed in Roc).
- Type selectors need a mapping: `Kind.Row` → `.shp-row` with `display: flex`, or the app uses classes only.

**What it buys:**
- One design-token source (a `Theme`) and one class vocabulary across web and desktop.
- A component library (`card`, `badge`, `primary`) written once.

**What it does not buy:** shared views. `Html.el("li", ..)` and `Dvui.row(..)` are different vocabularies.
A shared component needs a third, common vocabulary (`Ui.row`, `Ui.button`) that lowers to either. That is a
larger design, and only worth it if the user wants one app source for both. See question 4.

Cost: ~100 Roc lines on top of option 2. Low risk.

### 5b. `Html`'s DOM ops rendered natively by Blitz, with no browser

**Idea:**
- The engine's sink ops (template, clone, attr, text, move, remove) already drive two backends: the DOM
  (web) and our `Tree` (desktop).
- A third backend could drive **blitz-dom**: the `Html` app runs natively with Stylo CSS, Taffy layout,
  Parley text and a Vello GPU renderer. No browser, no JSPI (tasks run on our desktop host's fibers, as
  `Dvui` apps do today), no IPC.
- Html events (`click`, `input`) map to our event records.
- This makes `packages/html` a desktop frontend with full CSS.

**Why not now:**
- Blitz is beta and has no C API (we would write the Rust shim).
- It wants winit to own the loop, while our host's loop, scheduler, completion queue and fibers must own
  the main thread. Inverting the loop is the same cost `RENDERER-OPTIONS.md` lists for GPUI.
- Form controls and IME maturity are unclear.
- It brings a Rust dependency tree.

**Why it is attractive:**
- Write the UI once in `Html`, ship it on the web (browser) and on the desktop (native GPU) with **the same
  stylesheet**.
- It reuses all 12,700 renderer-agnostic host lines.

**Next step if wanted:** a 2–3 day spike. A Rust static lib wrapping blitz-dom with ~10 C functions, driven
from a Zig test with the todomvc template ops, rendering one frame to a PNG with Vello. Measure restyle and
layout for 10k rows.

### 5c. RmlUi or litehtml as the `Html` backend, drawn by DVUI

The same idea as 5b with a C/C++ engine. RmlUi has no grid and no a11y, and litehtml has no inputs. Both are
worse than 5b. Not recommended.

---

## 7. Comparison table

Legend for "Perf": the expected per-frame CPU cost on dense UIs (10k-row culled lists, long text, many
shadows, 120 Hz scrolling), relative to today.

| Option | CSS fidelity: selectors/cascade, states, variables, media, flex, grid, box/borders/shadows, transitions/animations, fonts/text | Rendering (GPU path) | Perf vs today | Restyle cost | DevX | Typed safety | Web sharing | Effort | Binary size | Risk | Tests (goldens) | A11y / IME |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Today (`Style`, props) | none / states via `styled` / tokens / scheme via `theme_auto` / DVUI approx / `grid_cols` / one radius, shadow / color transitions / 2 weights, no shaping | DVUI CPU tessellation → SDL_Renderer GL/Vulkan | = | hole-level, ~0 | proprietary, typed | compile time | none | – | 9.6 MB counter | – | `.styles`, `.rects` | AccessKit; DVUI IME |
| **1. CSS subset on DVUI** | yes (subset) / yes, 0 cost per frame / yes / scheme, width, reduced motion / approx (check lines) / approx / mostly (M2: gradients, per-corner, per-side) / transitions, no keyframes / same | same | = (cascade 0 per frame; 0.3 ms per 20k-node full cascade with sharing [measured]) | at mount or class change | CSS files, hot reload in dev | load-time check lines | classes and vars | M1 ~1 batch, M2 ~1 | +40–80 KB [inf] | low | same goldens; M1 byte-identical | unchanged |
| **2. Typed CSS in Roc** | as 1 | same | = | as 1 | typed rules, one vocabulary with `Style` | compile time | via 5a | +~0.5 batch | ~0 | low | as 1 | unchanged |
| **3. CSS layout under DVUI** | adds real flex, grid, absolute, % | same | ≈ (layout only on layout-dirty frames, walked nodes only [inferred]) | layout-dirty frames | layout as written | as 1/2 | layout semantics match the web | 2–3 batches | Taffy +0.3–1 MB [inf], Zig port less | medium | `.rects` re-baselined once | unchanged |
| 4a Blitz | near-browser (Stylo) | Vello on wgpu (Vulkan, Metal, D3D12), shaped text | likely ≥ [inferred, unmeasured] | Stylo incremental | real CSS | strings | full (with 5b) | L | tens of MB [inf] | high (beta, Rust, loop owner) | new goldens | AccessKit; IME unclear |
| 4b Servo | full | WebRender GPU | browser-class | browser | real web | strings | full | L | very large | high | new | partial |
| 4c Sciter | own dialect, broad | Skia/GL (Linux GPU), Cairo CPU fallback | browser-class [inf] | engine | CSS-like | strings | partial | M | 4–8 MB | high (closed core) | new | Windows a11y; Linux unknown |
| 4d Ultralight | WebKit CSS | GPU driver (ours to write) or CPU | browser-class [inf] | engine | real CSS | strings | high | M–L | large | high (license) | new | weak |
| 4e litehtml | CSS2+, weak flex, partial grid | we draw via DVUI (GPU) | ≈ | engine | CSS, no widgets | strings | partial | M–L | small | high (no inputs) | new | none |
| 4f RmlUi | RCSS: CSS2 + flex, no grid, no flex gap | GL3, Vulkan, DX, SDL backends | game-class, good [inf] | engine | HTML/CSS-like | strings | partial | L | ~MBs [inf] | medium | new | **none**; IME on SDL |
| 4g GTK4 CSS | looks only, no layout | GSK Vulkan/GL | toolkit-class | engine | real CSS for looks | strings | partial | XL | system libs | high | new | AT-SPI, IME |
| 4h Qt QSS | CSS2 looks | **CPU raster (out)** | – | | | | | XL | | | | |
| 4i Slint | not CSS | Skia/FemtoVG/CPU | | | DSL | typed | none | XL | | | | |
| **4j System webview + `Html`** | full | WebView2/WKWebView GPU; WebKitGTK GPU by default, driver-dependent (CPU fallback) | browser-class; startup and RSS worse [inf] | browser | **best** (devtools) | strings | **same app** | 1–2 batches [inf] | small (system webview) or 100+ MB (CEF) | medium (JSPI on WebKitGTK, Linux GPU) | Html's tests | browser a11y and IME |
| 5a CSS-in-Roc for both | as 2 | as 1 | = | as 1 | one token and class source | compile time | **tokens and classes** | +0.3 batch | ~0 | low | as 1 | – |
| 5b `Html` → Blitz natively | near-browser | Vello/wgpu | likely ≥ [inf] | Stylo | write once, web and native | strings | **same app and sheet** | L–XL | tens of MB | high | new | AccessKit |

---

## 8. Recommendation

### Primary: one host CSS engine, two front doors, on today's DVUI path (options 1 + 2, then 3)

**Why this path:**
- It answers the DevX request directly: `.css` files with selectors, the cascade, variables, media queries
  and states, for the app type the platform is built for.
- It keeps everything that works:
  - the tested engine, scheduler and networking;
  - typed props, which become inline styles;
  - themes, which become custom properties with zero-cost switching;
  - AccessKit, the IME guard, culling, idle at 0 CPU, and the goldens.
- It costs nothing per frame (measured).
- It needs no foreign dependency until M3, and M3 can still avoid one (a Zig port).
- It is independent of the renderer roadmap. DVUI's SDF fast path makes the same options cheaper to draw,
  and a GPUI or Blitz swap would reuse the cascade.

**Phased plan:**

| Milestone | Content | Exit evidence | Effort [inferred] |
|---|---|---|---|
| **M1: `todos.css`** | `css.zig` (tokenizer, parser, subset), `cascade.zig` (index, match, specificity, inheritance, sharing); `Dvui.stylesheet`, `stylesheet_of`; type, class, id, compound, descendant and child selectors; `:hover :focus :active :disabled` on the subject (into `StateProps`); `--role` custom properties as theme tokens; `var()`; `@media (prefers-color-scheme)`; the M1 rows of the table in 2.3; check lines for the rest | `examples/desktop/todos.roc` restyled by a `todos.css` with the same `.styles`/`.rects` goldens byte for byte; a scheme flip restyles with 0 Roc calls; parser and cascade unit tests; a check-line test for unsupported properties; a cascade timing line in `desktop-test-dvui` (10k mounted rows under 1 ms) | 1 batch, ~1.5k Zig + ~60 Roc lines |
| **M2: typed and richer** | `Css` module (option 2) with `to_wire` and `to_css` (5a); `class_of` restyles; ancestor-state selectors; `:not :first-child :last-child :nth-child`; gradients, per-corner radius, per-side border widths, `text-decoration`, `margin`, `display: none\|flex` direction, `flex-wrap`, grid columns to `grid_cols`, transition timing functions, `backdrop-filter`; a `cascade` debug dump; dev hot reload recipe (`File.watch!` → `stylesheet_of`) | `widgets.roc` "Data" tab restyled by CSS; typing tests for `Css` (bad property, bad state property); the 5a CSS output used by an `Html` example's tokens | 1 batch |
| **M3: CSS layout** | A spike first (2–3 days): DVUI widgets placed by `Options.rect` from a flexbox pass for the todos and widgets apps, with the culled scroll. Then the engine: a Zig port of Taffy's flexbox and grid (preferred: no Rust in the build) or a prebuilt Taffy with a C shim; measure functions; a `layout: css` window switch; the old `gap`/`justify`/`grid_cols`/`flowJustify` code retired after the switch becomes the default | Taffy-derived conformance fixtures pass; all `.rects` goldens re-baselined once with a reviewed diff; 10k-row culled scroll at 120 Hz within today's frame time | 2–3 batches |

**What we gain:**
- CSS DevX: selectors, cascade, shared sheets, designer-owned files, dev hot reload.
- Less view noise: no `Dvui.styled(row_style)` on every node.
- With M3, web-true layout.
- With 5a, one token and class source for both frontends.

**What we lose or risk:**
- The text path trades some compile-time checking for load-time check lines (option 2 restores it for
  those who want it).
- Two ways to style, which the docs must order.
- Until M3, layout properties are approximations with check lines.
- CSS that DVUI cannot draw (dashed borders, multiple shadows, transforms, filters, letter-spacing, shaped
  text) stays unsupported until a renderer change.

### Fallback

If the M3 spike shows that placing DVUI widgets by `Options.rect` breaks too much, the next step is the
renderer swap that `RENDERER-OPTIONS.md` already describes (option 2: GPUI, which lays out with Taffy and
has a CSS-shaped style struct), or a Blitz-based renderer layer:
- Problems that would trigger it: composite widgets, culling, focus and scroll, IME placement.
- The swap keeps the ~12,700 renderer-agnostic lines plus M1 and M2's cascade: the parsed sheet and the
  computed styles become the new renderer's style input.
- That is a larger step, taken for layout fidelity, not as a prerequisite.

### Separately

For "a web app on the desktop with full CSS", the system-webview shell (4j) is a valid, cheap, independent
product. Run its JSPI-on-WebKitGTK spike before promising it on Linux. Option 5b (Html natively on Blitz) is
the long-term "one app, one stylesheet, web and native" idea, worth a spike once Blitz leaves beta.

---

## 9. Verified vs inferred, in one place

**Verified (source read or measured here):**
- The host pipeline (`props.zig`, `tree.zig` `template`/`clone`/`attr`/`restyle`, `walk.zig` `options`,
  state composition, the test selector matcher).
- DVUI's `Options` fields, `Gradient`, `CornerRect`, per-side `border`, `box_shadow`, `BlurBackdrop`,
  `Font.underline`/`strike`, `rotation` (labels and icons).
- `Options.rect` skipping `rectFor` and `minSizeReportToParent`.
- `Html`'s class, attribute and style holes, and the todomvc stylesheet.
- The cascade timings (2.4).
- The typed `Css` sketch type-checks and its test passes with the pinned compiler.
- No `cargo` on this machine.

**From sources (section 11):**
- Versions and licenses of Blitz, Taffy, Yoga, Clay, litehtml, RmlUi, Sciter, Ultralight, Servo and Slint.
- GTK4's CSS property list and renderers.
- JSPI support per browser.
- WebKitGTK's Skia GPU default and Tauri's Linux graphics workarounds.

**Inferred (not checked):**
- Every effort estimate and every binary size other than today's.
- Blitz, Sciter, Ultralight and RmlUi frame costs.
- Taffy relayout cost on our trees.
- WKWebView having JSPI with Safari 27.
- Webview RSS and startup.
- How cleanly DVUI composite widgets behave under `Options.rect` (the M3 spike's job).

---

## 10. Open questions for the user

1. **Selectors' type names:** our tag names (`row`, `column`, `text_input`) or HTML-like aliases (`div`,
   `input`)? Aliases help web users but blur that `row` and `column` are different widgets.
2. **Precedence:** should typed props keep winning over the sheet ("inline styles"), or should the sheet win
   unless a prop is marked important? The first is the web's rule and keeps existing apps unchanged.
3. **M3 engine:** a Zig port of Taffy's algorithms (no Rust in the build, more of our code) or a prebuilt
   Taffy with a C shim (less code, a pinned Rust artifact per target like AccessKit)?
4. **One app for web and desktop:** is a shared component vocabulary (5a's extension) or `Html` running
   natively (5b) a goal? It changes whether to invest in `Dvui`+CSS long-term or in `Html` everywhere.
5. **The webview shell (4j):** is it wanted as a separate product option? If so, which Linux distros must
   it support? That decides the WebKitGTK version, and with it JSPI.

---

## 11. Sources

- Blitz README and crates: https://github.com/DioxusLabs/blitz (README via
  https://raw.githubusercontent.com/DioxusLabs/blitz/main/README.md), https://lib.rs/crates/blitz-html,
  https://docs.rs/dioxus-native/=0.8.0-alpha.3/, https://www.mintlify.com/DioxusLabs/dioxus/platforms/native
- Taffy: https://github.com/dioxuslabs/taffy (README), https://docs.rs/crate/taffy/0.14.0
- Yoga: https://www.yogalayout.dev/blog/announcing-yoga-3.1, https://github.com/facebook/yoga/releases
  (CSS Grid PR series, 2026)
- Clay: https://github.com/nicbarker/clay
- litehtml: https://github.com/litehtml/litehtml
- RmlUi: https://github.com/mikke89/RmlUi, https://github.com/mikke89/RmlUi/releases,
  https://mikke89.github.io/RmlUiDoc/pages/rcss/flexboxes.html
- Sciter: https://sciter.com/prices/, https://github.com/pravic/rust-sciter,
  https://docs.rs/sciter-rs/latest/sciter/enum.GFX_LAYER.html, https://docs.sciter.com/docs/intro
- Ultralight: https://ultralig.ht/pricing, https://docs.ultralig.ht/docs/using-a-custom-gpudriver
- Servo: https://servo.org/blog/2026/04/13/servo-0.1.0-release/, https://servo.org/blog/2026/04/30/march-in-servo
- GTK4 CSS: https://docs.gtk.org/gtk4/css-properties.html, https://download.gnome.org/sources/gtk/4.16/gtk-4.16.0.news,
  https://blog.gtk.org/2024/01/28/new-renderers-for-gtk/
- Slint license: https://raw.githubusercontent.com/slint-ui/slint/HEAD/LICENSE.md
- JSPI support: https://web-platform-dx.github.io/web-features-explorer/features/wasm-jspi,
  https://caniuse.com/wf-wasm-jspi, https://bugs.webkit.org/show_bug.cgi?id=283054
- WebKitGTK: https://webkitgtk.org/2024/10/04/webkitgtk-2.46.html, https://webkitgtk.org/2025/04/08/webkitgtk-2.48.html,
  https://webkitgtk.org/2026/03/18/webkitgtk-2.52-highlights.html
- Tauri on Linux: https://v2.tauri.app/develop/debug/linux-graphics/, https://v2.tauri.app/reference/webview-versions/
- Vello: https://docs.rs/crate/vello/latest, https://lib.rs/crates/vello_hybrid
