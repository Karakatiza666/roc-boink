# Styling the desktop with CSS and Tailwind: architecture and plan

Status: design record, 2026-11-20 (HEAD 59a59b9), revised after the user's decisions. Implemented
since: M1 (DESIGN.md "CSS M1: engine core"), M2 (DESIGN.md "CSS M2: Tailwind"; the build flow
is in docs/desktop/COOKBOOK.md, "Styling with Tailwind"), M3 (DESIGN.md "CSS M3: Taffy layout",
grid included) and, on 2026-11-21, the CSS layout as the default of every window (DESIGN.md "CSS
layout default"; the model for app authors is docs/desktop/CONCEPTS.md, "Layout"). DVUI's layout
(`Dvui.layout(Dvui)`, `BOINK_LAYOUT=dvui`) is deprecated for one release; the emulations of 6.2 are
deleted with it. M4 remains.

The question (the user's words): "Currently the styling options are basically proprietary Dvui styling
options. What if we wanted a desktop experience styled using CSS? ... Styling with CSS is not uncommon for
desktop apps, and it trumps any proprietary styling in DevX."

**The user's decisions (this revision).**

1. **Layout:** port Taffy to Zig (flexbox and grid, plus block where needed). Its results place DVUI's
   widgets through `Options.rect`. DVUI keeps painting and input.
2. **Experience:**
   - Inline CSS on elements: `Dvui.style("display: flex; gap: 8px")`.
   - Tailwind classes: `Dvui.class("flex items-center gap-2 hover:bg-slate-50 dark:bg-slate-800")`.
   - Coverage need not be total.
3. **Pipeline: Tailwind → CSS → our CSS engine → layout and renderer.**
   - Tailwind is never a special case resolved straight to style fields. It goes through the general CSS
     support: selectors, specificity, the cascade, custom properties, pseudo-classes and media queries.
   - Inline styles are declarations at inline specificity.

**The bar** (unchanged from the first round):
- Some GPU acceleration, as today: DVUI tessellates on the CPU, and SDL_Renderer rasterizes on GL or Vulkan.
- No option that rasterizes entirely on the CPU.
- Performance at least comparable to today.
- The renderer upgrades in `RENDERER-OPTIONS.md` are optional and independent of this plan.

Evidence labels:
- **[verified]**: read in our source or a pinned dependency, or run here.
- **[source]**: a cited page (list at the end).
- **[inferred]**: reasoning, not checked.

Prototypes, all throwaway, in `.tmp/css-design/` (not tracked):

| Path | What it is |
|---|---|
| `cascade.zig`, `results.txt` | Cascade cost model (section 4.9) |
| `css/Css.roc` | A typed-CSS sketch in Roc. Type-checked; it is the appendix's option 2 |
| `tw-bin/`, `tw3-bin/` | The Tailwind v4.3.5 and v3.4.17 standalone CLIs, downloaded |
| `tw-sample/` | `.roc` sources with class strings, and the real Tailwind output (`out.css`, `out2.css`, `out-theme.css`, `out3.css`) |
| `taffy-src/taffy-main/` | Taffy's source (0.15.0, MIT) for line and fixture counts |

---

## 1. Summary

```
 .roc sources ──(literal class strings)──► Tailwind v4 CLI (build time, dev tool, not shipped)
                                                │
 app.css (@import "tailwindcss"; @theme ...) ──►│──► tw.css (plain CSS: layers, @property, oklch, color-mix,
                                                         calc, var, :where/:is/:not, nesting, @media, @supports)
                                                           │  import "tw.css" as tw : Str (compiled into the app)
 Dvui.stylesheet(tw)  Dvui.style("gap: 8px")  Dvui.pad(16)  Theme ─► --boink-* custom properties on each window
                 │             │ inline decls     │ typed props = inline decls
                 ▼             ▼                  ▼
 ┌──────────────── host (Zig, renderer-agnostic) ───────────────────────────────────────────────┐
 │ css/parse: tokenizer, rules, nesting, at-rules ─► Sheet (rules indexed by rightmost key)     │
 │ css/cascade: match on the retained Tree (tags, classes, ids, attrs, states, position)       │
 │   origins + @layer + specificity + order + inline + !important ─► winning declarations       │
 │ css/values: var() + @property initials, calc(), units, colors (oklch, color-mix ...)         │
 │   ─► ComputedStyle = LayoutStyle (Taffy's Style) + PaintStyle; shared/interned               │
 │ invalidation: class/attr/state/structure/media/var changes ─► which nodes re-cascade         │
 └───────────────────────────────────────────────────────────────────────────────────────────────┘
                 │ LayoutStyle                                   │ PaintStyle
                 ▼                                               │
 layout/ (Zig port of Taffy: block, flexbox, grid; measure fns:  │
   text via dvui.Font, widget intrinsics via dvui.minSizeGet)    │
   ─► rects, only on layout-dirty frames, only walked nodes      │
                 │ Options.rect                                  ▼
 walk.zig ─► dvui.Options { rect, padding, border, corners, color_fill/Gradient, box_shadow, font, ... }
         ─► DVUI widgets draw and take input ─► SDL_Renderer (GL/Vulkan) on the GPU, as today
```

- **The CSS engine** is general. It runs at structural events, not per frame. Hover and focus re-cascade
  only the nodes whose rules depend on them.
  - Measured on a model of it: a full cascade of 20,000 todo-list nodes takes 0.30 ms with style sharing
    and 1.0 ms without (section 4.9).
- **Tailwind:** the real Tailwind v4 standalone CLI runs at build time and in a `--watch` dev loop, and
  scans our `.roc` files. The CSS it emits goes through the engine like any stylesheet.
  - Verified here: v4.3.5, a 109 MB single binary (no Node), MIT. It found every class literal in a `.roc`
    sample, including strings inside `class_of` lambdas. Output was 12.8 KB unminified (10.8 KB minified)
    in 19 ms.
  - Dynamic class names built by interpolation are not seen, the same rule as on the web. A safelist
    (`@source inline(...)`, brace expansion verified) covers them. A dev check line names any class on a
    node that no rule mentions.
  - The same class strings get the same CSS on the web (`packages/html`) from the same CLI run.
- **Layout:** a Zig port of Taffy 0.15:
  - Size: `compute/flexbox.rs` is 3,590 lines, `block.rs` 1,951, grid ~8,200, style types ~6,900.
  - Conformance: Taffy's 6,688 generated XML layout tests (2,760 flex, 2,368 grid, 1,124 block, …; CSS
    properties as attributes and Chrome's expected boxes) run through our own CSS value parser.
  - DVUI widgets are placed by `Options.rect`. The source shows it skips DVUI's own layout [verified].
- **Typed props and `Style`** stay. They become inline declarations (`Dvui.pad(16)` ≡ `style("padding:
  16px")`).
- **Theme roles** become `--boink-*` custom properties on each window. A shipped Tailwind `@theme` maps
  `bg-primary` to them, so theme switches and `theme_auto` keep working.

**Milestones** (detail in section 10):

| # | Milestone | Demo | Effort [inferred] |
|---|---|---|---|
| M1 | CSS engine core: parser, selectors, cascade, inline style, custom properties, the core values, the paint properties, approximate layout through today's DVUI path | `todos.roc` styled by `style(...)` and a small hand-written sheet; goldens equal to today's | ~1.5–2 batches |
| M2 | Tailwind through the general path: the v4 features (layers, `@property`, nesting, `@supports`, range media, `:is/:where/:not`, oklch, color-mix, logical properties), build and watch integration, the theme bridge, diagnostics | `todos-tw.roc` with Tailwind classes; the same class strings in an `Html` todomvc page | ~1 batch |
| M3 | Taffy port (block and flexbox) plus `Options.rect` placement, measure functions, culling | Taffy's flex and block fixtures pass in `zig test`; todos and widgets laid out by Taffy; `.rects` re-baselined once | ~3–4 batches (the pure port can start in parallel with M1) |
| M4 | Grid port, transitions and `@keyframes` on the motion system, `:has()`, gradients, multiple shadows, the rest | Grid fixtures; a dashboard in `grid` Tailwind classes; `animate-*` | ~3 batches |

---

## 2. Where we are (what the plan builds on) [verified]

- **The retained tree.**
  - Every node has `id` and `class` attributes and a parsed `props.Style` (`tree.zig`).
  - Static props are parsed once per template prototype and copied into each node at `clone`. A hole
    re-applies one field (`attr`), or rebuilds the style (`restyle`, for the packed `style` hole).
  - Unknown props and bad values are check lines, never crashes.
  - Dirty flags `layout`/`paint`/`state` propagate with `subtree`.
- **The walk** (`walk.zig` `options`) maps `props.Style` to `dvui.Options` every frame.
  - It resolves theme tokens against the window's table.
  - It composes host states (hover < focused < pressed < disabled) with no Roc call.
  - Transitions run in `widgets3.blendOptions`.
- **Layout today is DVUI's.** A one-pass immediate layout: last frame's min sizes, `expand` weight 1,
  `gravity`. The host emulates `gap`, `justify`, `grid`/`grid_cols` and flow justify. There is no shrink,
  basis, real grid tracks or absolute positioning.
- **The `Options.rect` hook** (`dvui-0.6.0-dev` `src/Options.zig`): "If non-null, child widget is choosing
  its own place … should not call rectFor or minSizeForChild."
  - `WidgetData.init` uses the given rect.
  - `minSizeReportToParent` skips the parent, but the widget still records its own min size for the next
    frame (`minSizeSetAndRefresh`), which gives a measure function.
- **Paint that DVUI can draw:**

  | DVUI feature | CSS it maps to |
  |---|---|
  | `color_fill` as `ColorOrGradient` | `Gradient.linear` (angle, stops) and `.radial` |
  | `border: Rect` | per-side widths, one `color_border` |
  | `corners: CornerRect` | per-corner radii |
  | `box_shadow` | offset, fade (blur), shrink (negative spread), alpha |
  | `margin`, `padding` | the same |
  | `Font` | family, `size` (**the cap-M height**, not the em size: `FontCache.em_height` "height of M"), `line_height_factor`, `normal\|bold`, `normal\|italic`, `underline`, `strike` |
  | `BlurBackdrop` | `backdrop-filter: blur()` |
  | `Ninepatch` | `border-image` |
  | `rotation` | labels and icons only |
  | window alpha | `opacity` |

- **`File.watch!`** exists (`watch.zig`) and is used for the dev hot-reload loop.
- **Assets.** Release apps load nothing from the file system. Bytes come from compile-time `import ... :
  List(U8)` / `: Str` ("Desktop: embedded assets").
- **The web frontend** already styles with real CSS: `Html.class`, `class_of`, `style_of` (hole kind 14),
  and a linked stylesheet (`examples/todomvc_l3/www/style.css`).

---

## 3. What app code looks like

### 3.1 Tailwind classes plus inline style (the target experience)

```roc
import "tw.css" as tw : Str        # generated by the Tailwind CLI from app.css (section 5)

view =
	Dvui.window([Dvui.stylesheet(tw), Dvui.title_of(..), Dvui.size(480, 640), Dvui.theme_auto(Theme.light, Theme.dark)], [
		Dvui.column([Dvui.class("flex flex-col h-full p-4 gap-2 bg-surface")], [
			Dvui.row([Dvui.class("flex gap-2")], [
				Dvui.text_input([Dvui.class("flex-1"), Dvui.placeholder("What needs to be done?"),
					Dvui.value_of(|m| m.draft), Dvui.on_input(|v, m| { ..m, draft: v }).quiet(),
					Dvui.on_submit(|_, m| add(m)).keeps_items()]),
				Dvui.button([Dvui.class("px-3 rounded bg-primary text-on-primary hover:bg-primary-hover"),
					Dvui.on_click(|m| { ..m, dark: !m.dark })], [Dvui.text("Theme")]),
			]),
			Dvui.scroll(Vertical, [Dvui.class("flex-1")], [
				Dvui.column([Dvui.class("flex flex-col gap-1")], [Dvui.each(todos_lens, |t| t.id, item)]),
			]),
			Dvui.label([Dvui.class("text-sm text-muted")], [Dvui.text_of(|m| "${left(m).to_str()} left")]),
		]),
	])

item =
	Dvui.row([Dvui.class("group flex items-center gap-2 px-2 py-1 rounded hover:bg-primary-weak")], [
		Dvui.checkbox([Dvui.checked_of(|t| t.done), Dvui.on_toggle(|b, t| { ..t, done: b })], []),
		Dvui.label([Dvui.class_of(|t| if t.done "flex-1 line-through text-muted" else "flex-1"), Dvui.wrap(Words)],
			[Dvui.text_of(|t| t.title)]),
		Dvui.button([Dvui.class("opacity-0 group-hover:opacity-100 text-danger transition-opacity"), Dvui.on_click_remove({})],
			[Dvui.text("x")]),
	])
```

### 3.2 Inline style only (no Tailwind, no sheet)

```roc
Dvui.row([Dvui.style("display: flex; align-items: center; gap: 8px; padding: 4px 8px; border-radius: 4px")], [..])
Dvui.label([Dvui.style_of(|t| if t.done "text-decoration: line-through; color: var(--boink-text-muted)" else "")], [..])
```

### 3.3 Typed props and `Style` (today's code keeps working)

`examples/desktop/todos.roc` as it is today (`Dvui.style(page)`, `Dvui.styled(row_style)`, `Dvui.gap(8)`)
compiles and looks the same. Every typed prop is an inline declaration (section 6). Mixing is allowed:
`[Dvui.class("flex gap-2"), Dvui.width(Fill)]`.

### 3.4 The same classes on the web

```roc
Html.el("li", [Html.class("group flex items-center gap-2 px-2 py-1 rounded hover:bg-primary-weak")], [..])
```

One Tailwind run scans both the `Dvui` and the `Html` sources. The browser and our engine read the same
generated CSS. The type selectors (`li` vs `row`) differ, but Tailwind is class-based, so it does not
depend on them.

---

## 4. The CSS engine (host, Zig, renderer-agnostic)

Placement: a new `platforms/desktop/host/css/` directory next to `tree.zig`, in the ~12,700-line
renderer-agnostic part of the host (`RENDERER-OPTIONS.md`). Nothing in it imports DVUI. Only the final
mapping (4.7) lives in the renderer layer (`walk.zig`).

### 4.1 Parser

- **Tokenizer:** CSS Syntax Level 3, covering:
  - identifiers with escapes (`.w-1\/2`, `.grid-cols-\[120px_1fr_auto\]`, `.md\:p-8`, all in real
    Tailwind output [verified]);
  - strings, numbers, dimensions, percentages, hashes, functions, `url()`, comments, `<!--`/`-->`.
- **Rules:**
  - style rules with selector lists;
  - **CSS Nesting**: Tailwind v4 nests `@supports` inside a style rule, and `@media` inside `@media`
    [verified]. `&` is supported.
  - **At-rules:**
    - `@layer` (statement and block), `@media`, `@supports`;
    - `@property` (syntax, inherits, initial-value);
    - `@keyframes`, `@font-face` (mapped to `Asset` fonts by family name; `src: url()` is a check line);
    - `@import` (only between sheets the app passes; no file access).
  - An unknown at-rule is skipped, with a check line.
- **Error recovery** per spec: a bad declaration drops only itself, a bad selector drops its rule. Each
  drop is one check line with `sheet:line:col`.
- **When:** once per sheet value, at mount or when a `stylesheet_of` hole changes. An inline `style`
  attribute is parsed as a declaration list once per prototype (static) or per hole change.
- **Output:** a `Sheet`:
  - rules with selectors compiled to a compact form;
  - declarations with **pre-parsed values**: a token list plus a fast-path parsed value when there is no
    `var()`;
  - a rule index by the rightmost compound's id, else a class, else a tag, else a universal list;
  - the set of every class and attribute name used in any selector (for invalidation and the
    unknown-class diagnostic);
  - the layer order;
  - the registered properties;
  - the keyframes.

### 4.2 Selectors and matching on the retained tree

- **What an element is.** Every element node of the `Tree` matches by:
  - **type:** our tag names (`window`, `column`, `row`, `flow`, `stack`, `grid`, `scroll`, `label`,
    `button`, `text_input`, `checkbox`, … from `tree.zig` `kindOfTag`);
  - `#id`, `.class`;
  - **attributes:** `[name]`, `[name=v]`, `~=`, `|=`, `^=`, `$=`, `*=` over the node's static and hole
    attributes. `[hidden]`, `[title]` and `[type=...]` appear in Tailwind's preflight.
- Text nodes are not elements. Subscription and task nodes are invisible to selectors (they are not
  `drawn` in the walk).
- **Combinators:** descendant, `>`, `+`, `~` (`peer-*` uses `~` [verified]).
- **Pseudo-classes:**

  | Kind | Pseudo-classes |
  |---|---|
  | State, from host flags | `:hover`, `:active` (pressed), `:focus`, `:focus-visible` (focus reached by keyboard; DVUI knows how focus moved, [inferred]), `:focus-within`, `:disabled` / `:enabled`, `:checked`, `:placeholder-shown` |
  | Structural | `:root` (the window node of each OS window, where theme variables live), `:first-child`, `:last-child`, `:only-child`, `:nth-child(An+B [of S])`, `:nth-last-child`, `:empty` |
  | Logical | `:is()`, `:where()`, `:not()` with full selector lists, including complex selectors (Tailwind's custom dark variant emits `:where(.dark, .dark *)` [verified]) |
  | Relational | `:has()`, M4, limited to descendant and child arguments (Tailwind `has-checked:` emits `:has(:checked)` [verified]) |
  | Never match | `:host` and `:visited` (`:host` appears in the preflight with `:root`) |

- **Pseudo-elements** (`::before`, `::after`, `::backdrop`, `::placeholder`, `::selection`,
  `::file-selector-button`) parse but match nothing, except two:
  - `::placeholder` maps to the entry's placeholder color (M4);
  - `::selection` maps to the theme selection color (M4).
  A declaration that wins only through an unsupported pseudo-element is silent: it applies to nothing.
- **Matching:**
  - Right to left over the bucket candidates, as browsers do.
  - A **Bloom filter of ancestor ids, classes and tags**, kept during the cascade walk, rejects most
    descendant selectors without walking up [inferred: the standard technique; not in the prototype].

### 4.3 Origins, layers, specificity, the cascade

Precedence, lowest first. `!important` declarations reverse the origin and layer order, per spec.

1. The **UA sheet**: our widget defaults, written as CSS:
   - `button { padding: 4px 8px; ... }`, `text_input { ... }`;
   - `row { display: flex; flex-direction: row }`, `column { display: flex; flex-direction: column }`,
     `flow { display: flex; flex-wrap: wrap }`, `grid { display: grid }`, `stack`, `scroll`.
   This replaces `widgetDefaults` and the per-kind layout code.
2. **Author sheets**, in the order given:
   - layered rules in `@layer` declaration order. Tailwind declares
     `properties, theme, base, components, utilities` [verified];
   - then unlayered rules.
   Within a layer: specificity `(ids, classes/attrs/pseudo-classes, types)`, then source order.
   `:where()` adds 0, and `:is()`/`:not()`/`:has()` take their most specific argument.
3. **Inline declarations** on the node: `Dvui.style(..)`, `style_of`, and every typed prop (section 6).
   Static ones come first, then holes in attribute order.
4. **Animations:** a running `@keyframes` value overrides the normal cascade.
5. `!important` reversal.
6. **Transitions:** a running transition's value is on top.

Inheritance: the CSS inherited properties (`color`, `font-*`, `line-height`, `text-align`, `white-space`,
`visibility`, `cursor`, `letter-spacing`, custom properties unless `@property ... inherits: false`) come from
the parent's computed style. The keywords `inherit`, `initial`, `unset`, `revert` and `revert-layer` are
supported.

### 4.4 Values

- **Custom properties.**
  - Stored per computed style as a small table plus a hash. They inherit (unless registered with
    `inherits: false`).
  - `@property` initial values apply when a property is never set. Tailwind relies on this:
    `box-shadow: var(--tw-inset-shadow), var(--tw-inset-ring-shadow), ..., var(--tw-shadow)` needs the
    unset ones to be `0 0 #0000` [verified in the output].
  - Tailwind's `@layer properties` fallback sets the same values under a browser-sniffing `@supports`. It
    evaluates false for us (4.5), which is correct, because we support `@property`.
- **`var(--x, fallback)`:**
  - substitution at computed-value time, recursive, with cycle detection;
  - an empty fallback (`var(--tw-ring-inset, )`, [verified]) and the guaranteed-invalid value;
  - a declaration invalid at computed-value time becomes `unset`, per spec, with a dev check line.
- **`calc()`, `min()`, `max()`, `clamp()`:** full arithmetic over lengths, percentages, numbers and times.
  Tailwind emits `calc(var(--spacing) * 2)`, `calc(1 / 2 * 100%)` and nested `calc` [verified].
  - A `calc` containing `%` stays symbolic until layout. Taffy's `calc` support is an extension point we
    keep: Taffy 0.15 has `CompactLength` with a calc tag [verified in `src/style/compact_length.rs`].
- **Units:**
  - lengths `px`, `rem` (root font size, 16px default, overridable by `:root { font-size }`), `em`, `%`;
  - viewport `vw`/`vh`/`vmin`/`vmax`/`dvh`/`svh`/`lvh` (all = the window's logical size);
  - `ch` and `ex` from the font's metrics;
  - `pt`, `cm`, `mm`, `in` by the CSS ratios;
  - times `ms`/`s`; angles `deg`/`rad`/`turn`; `fr` for grid.
- **Colors:**
  - `#rgb[a]`, `#rrggbb[aa]`, named colors, `transparent`, `currentcolor`;
  - `rgb()`/`rgba()`/`hsl()`/`hwb()` in legacy and space-separated syntax;
  - `lab()`/`lch()`/`oklab()`/`oklch()`;
  - `color-mix(in <space>, a p%, b)` for the srgb, srgb-linear, oklab, oklch, lab and lch spaces;
  - relative colors (`rgb(from red r g b)`): M4.
  - Tailwind v4's whole palette is `oklch(...)`, and opacity modifiers are `color-mix(in oklab, ...)` with
    a `color-mix(in srgb, ...)` fallback [verified].
  - Colors convert to sRGB 8-bit with gamut clipping at computed time. DVUI draws sRGB. Wide gamut is lost,
    as it is in an sRGB browser window.
- **Theme tokens as colors.**
  - A role is `var(--boink-primary)`. Its value is a literal color set on each window node from the window's
    `Theme` (section 6.3), so `color-mix` over it works.
  - A theme switch changes those custom properties, which re-cascades that window (one full cascade of its
    nodes: measured ≤ 1 ms for 20,000 list nodes).
  - This replaces today's draw-time token lookup for CSS-styled nodes. Typed `Token(Primary)` props keep
    working: the wire `@primary` is read as `var(--boink-primary)`.
- **Fonts:**
  - `font-family` lists pick the first family registered in the window (`font_face` assets), with generic
    names (`sans-serif`, `serif`, `monospace`, `ui-monospace`, `system-ui`) mapped to `@sans`/`@serif`/`@mono`.
  - `font-weight` 100–900: ≥ 600 is bold. Others snap, with a check line once per value. DVUI has two
    weights.
  - **`font-size` is converted from the em size to DVUI's cap-M size** with the face's own ratio (the
    `em_height` DVUI measures vs its units per em), so `text-sm` (14px) renders at the size a browser
    would [inferred: verify with a screenshot against Chromium in M1].

### 4.5 `@media` and `@supports`

- **`@media`** is evaluated per OS window.
  - Media features:
    - `width`/`height` and their `min-`/`max-` forms, plus the **range syntax** (`(width >= 48rem)`, which
      Tailwind v4 emits [verified]);
    - `orientation`, `aspect-ratio`, `resolution` (the window's scale);
    - `prefers-color-scheme` (the same `Walker.dark` that `theme_auto` uses: the driver's `scheme`, else
      `BOINK_COLOR_SCHEME`, else SDL's system theme);
    - `prefers-reduced-motion` (the `on_appearance` source: `BOINK_REDUCED_MOTION` or the driver);
    - `prefers-contrast` (no-preference);
    - `hover: hover` and `pointer: fine` (true on desktop: Tailwind wraps every `hover:` in
      `@media (hover: hover)` [verified]);
    - `any-hover`, `any-pointer`.
  - Media types: `screen` and `all` match, `print` does not.
  - Combinators: `and`, `or`, `not`, `,`.
- **`@supports`** answers from what the engine really implements:
  - `(color: color-mix(in lab, red, red))` → true (Tailwind uses this to choose oklab [verified]);
  - `(-webkit-hyphens: none)` → false;
  - `selector(...)`.
  - The answer table is generated from the property parser itself, so it cannot drift.

### 4.6 Computed style: one struct, two halves

`ComputedStyle` (interned, shared) has two halves:
- **Layout half: `LayoutStyle`**, the Zig port of Taffy's `Style`:
  - `display` (`block`, `flex`, `grid`, `none`, `contents`); `position` (`relative`, `absolute`);
    `inset`; `box_sizing`; `overflow` x/y;
  - `size`, `min_size`, `max_size`, `aspect_ratio`; `margin` (with `auto`), `padding`, `border` widths;
  - `flex_direction`, `flex_wrap`, `flex_grow`, `flex_shrink`, `flex_basis`;
  - `align_items/self/content`, `justify_items/self/content`, `gap`;
  - `grid_template_rows/columns` (tracks, `repeat()`, `minmax()`, `fr`, named lines), `grid_auto_*`,
    `grid_row/column` placement.
- **Paint half: `PaintStyle`:**
  - background color or gradient;
  - border colors and styles, corner radii;
  - box shadows (list), opacity, visibility;
  - text color, font (family, size, weight, style, line height), `text-align`, `text-decoration-line`,
    `white-space`, `text-overflow`;
  - `cursor`, `accent-color`, `caret-color`, `outline`;
  - transition and animation specs, `pointer-events`.
- **Logical properties** (`padding-inline`, `padding-block`, `margin-block-start`, `inset-inline`; Tailwind
  v4 emits them [verified]) resolve left-to-right at computed time (no RTL in DVUI). `direction: rtl` is a
  check line.
- `props.Style` and the `props.apply` name table remain the wire format of typed props (section 6). The
  mapping into `ComputedStyle` is the inline origin.

### 4.7 From computed style to DVUI (renderer layer, `walk.zig`)

| Computed | DVUI | Fidelity |
|---|---|---|
| layout box from Taffy (border box, content box) | `Options.rect` (relative to the parent's content rect), `padding`, `border` | exact (after M3). Until M3, today's DVUI mapping: flex row and column, `gap`, `align`, `justify`, `flex: 1` → `Fill`, `%` → `Pct`; check lines for shrink, basis, weights and grid tracks |
| `background-color`, gradients | `color_fill` / `Gradient.linear\|radial` | exact for linear and radial. `conic-gradient`: no |
| border widths, colors, `border-style: solid\|none` | `border: Rect`, `color_border` | per-side widths exact. **One** border color: different side colors are a check line. `dashed`/`dotted`/`double`: drawn solid, with a check line |
| `border-radius` (4 corners) | `corners: CornerRect` | exact for circular radii. Elliptical (`10px / 20px`): no |
| `box-shadow` list | `box_shadow` (one) | transparent layers (`0 0 #0000`) are dropped, so Tailwind's 5-layer list usually leaves 1 or 2. M1–M3 draw the strongest outer shadow, and more than one visible layer is a check line ("approximated"). M4: extra shadow rects drawn by the host. `inset`: check line. Rings (`0 0 0 Npx color`) become an outline drawn as a border-like stroke outside the box (M4) |
| `opacity` | window alpha around the widget | exact |
| `color`, font properties | `color_text`, `Font` | see 4.4 for weights and the em conversion |
| `text-decoration-line` | `Font.underline`, `strike` | color and style of the line: no |
| `white-space`, `text-overflow` | `wrap` (Words/Clip/Ellipsis) | `pre`, `pre-wrap`: M4 |
| `cursor` | `cursor` | the common keywords |
| `visibility: hidden` | walked for layout, not drawn | exact |
| `display: none` | not walked, out of layout | exact |
| `overflow: hidden` | clip to the box (DVUI clips to the parent by default) | `overflow: auto/scroll` on a non-`scroll` node: check line. Use `Dvui.scroll` (scrolling is a widget) |
| `transform` | `rotation` on labels and icons; otherwise a check line | translate, scale and skew: no |
| `filter`, `mix-blend-mode`, `clip-path`, `mask` | | check line |
| `backdrop-filter: blur()` | `BlurBackdrop` on overlays | M4 |
| `accent-color` | the checkbox, radio, slider and progress fill color | M2 |
| `transition-*` | `widgets3` motion: per-property easing over `transition-duration`, `transition-timing-function` (`cubic-bezier()`, `ease*`, `linear`, `steps()` via `easing.zig`) | colors, opacity, and (after M3) lengths through relayout |
| `@keyframes` + `animation-*` | the motion system: a keyframe track per node, frames via `dvui.timer` while running, 0 frames when none runs; reduced motion sets durations to 0 | properties as for transitions. `animate-spin` (rotate) works on icons only |

### 4.8 Incremental restyle: which change invalidates what

Every computed style records two kinds of flags:
- what its rules depended on: state flags, position, the classes and attributes used in non-subject
  compounds, custom properties read;
- whether the node is "position-sensitive" or "state-sensitive". These bits are set while matching, when a
  candidate rule's outcome depended on that input.

| Change | Re-cascade | Then |
|---|---|---|
| a node's `class`/`id`/attribute (a `class_of` hole, `attr_of`) | the node. Its subtree only if the changed name occurs in some non-subject compound (the Sheet keeps that set: Blink's "invalidation sets") | layout-dirty only if the computed `LayoutStyle` changed; else paint-dirty |
| a state flag (hover, active, focus, focus-visible, disabled, checked) | only nodes marked state-sensitive for that flag. The subtree when an ancestor compound used it (`group-hover:`). The later siblings for `peer-*` (`~`/`+`) | the same diff rule: `hover:bg-*` is paint only, `hover:p-4` relayouts |
| insert, remove or move of children (`each` splices) | the new and removed nodes' siblings that are position-sensitive (`:first-child`, `:last-child`, `:nth-child`, `:not(:last-child)`, which Tailwind's `space-y-*` and `divide-y` use [verified]); `:has()` ancestors (M4) | |
| a media change (scheme, a width breakpoint crossed, reduced motion) | the window's nodes whose rule set depends on that media query (rules record the queries they sit under; a full window re-cascade is the simple version) | |
| a custom property change (theme switch, an inline `--x`) | the subtree of the node that defines it, but only nodes that read that property (the computed style keeps a small "reads" bitset of hashed names) | |
| an inline `style`/typed prop hole | the node. Its subtree if it set an inherited property or a custom property | |
| a sheet change (`stylesheet_of`, dev hot reload) | everything in that window | |
| a window resize | no re-cascade unless a width/height media query flips. Layout runs (the root size changed) | |

**Style sharing.** Interned computed styles are keyed by:
- the parent's computed style;
- tag, id, classes and the relevant attributes;
- the state bits;
- the position bits (only when the sheet has positional selectors that could match).

A sibling with the same key gets the same `ComputedStyle` pointer without matching. This is the browsers'
style-sharing cache.

### 4.9 Cost [measured on a model; not the final engine]

`.tmp/css-design/cascade.zig` models the core: a parser for a subset, the rightmost-key buckets,
right-to-left matching, the sort by specificity, a value parse per declaration, interning and the sharing
cache. Built with `zig test -OReleaseFast`, Zig 0.17.0, capped with `systemd-run` at 16 GB; best of 5 runs;
this machine:

| Tree | Nodes | Rules | Full cascade, no sharing | With sharing |
|---|---|---|---|---|
| todo list | 2,000 | 62 / 512 | 0.10 ms | 0.03 ms |
| todo list | 20,000 | 62 / 512 | 1.00 / 1.03 ms | **0.30 ms** (19,984 hits, 10 distinct styles) |
| random tree, 34 classes, random states (pessimistic) | 20,000 | 62 / 512 | 2.8 / 5.5 ms | 2.3 / 5.6 ms |

- Parsing a 17 KB sheet (512 rules) takes 70–140 µs. Tailwind's output for a small app is 11–13 KB
  [verified].
- **Per frame: 0** when nothing changes. Idle stays 0 frames and 0 CPU.
- **Hover moving over a list:** 2 node re-cascades per change (sub-microsecond), plus an incremental
  relayout only if a layout property changed.
- **Mounting 10,000 rows:** the cascade adds ~0.2–1 ms once [inferred from the table].
- **Mounting a theme switch:** about one full window cascade, ≤ 1 ms for 20,000 list nodes.
- **The model's gaps:** the real engine adds `var()` substitution, `calc`, color conversion and layers. All
  of those are per **distinct** computed style, not per node, once sharing hits. Expect the shared numbers
  to hold and the unshared ones to rise maybe 2× [inferred]. M1's exit check measures the real engine.
- **Memory:**
  - The sheet: tens of KB.
  - One pointer per node to its interned `ComputedStyle`. Interned styles are few: 10 for the todo list.
  - Layout data per **walked** node (M3): Taffy's per-node `Layout` and cache, a few hundred bytes
    [inferred]. Culled rows keep only their last measured size, as `cull.zig` does today.

### 4.10 Diagnostics: never silently wrong

Check lines (the existing mechanism: printed by debug builds, failing every test driver run) for:

- **Parse errors:** `tw.css:812:5: bad declaration "colr: red"`.
- **Unsupported but valid CSS, only when it matters.** A declaration is reported when it **wins the
  cascade on a real node** and we cannot render it:
  `unsupported "letter-spacing: 0.05em" on <label.title> (tw.css:640)`, once per (property, value, rule).
  - Tailwind's preflight is full of declarations for HTML elements and features we ignore
    (`-webkit-text-size-adjust`, `tab-size`, `font-feature-settings` on `html`). They never apply to our
    nodes, so they never print.
  - Vendor-prefixed properties are ignored silently, as in browsers.
- **Approximations:** `box-shadow: 2 visible layers, drawing 1`, `font-weight: 500 drawn as 400`,
  `border-style: dashed drawn solid`.
- **Unknown classes:** `class "bg-teal-450" on <row#n12> is in no stylesheet`, once per class.
  - This catches typos and dynamic classes the Tailwind scanner never saw (section 5.4).
  - Classes used only as hooks (`todo`, `remove`) can be listed in an `@source inline(...)`, or silenced
    with a `boink-` prefix [open question 3].
- **A `cascade` debug dump** (driver command `cascade SEL`): the matched rules in order, the winning
  declaration per property, and the computed values. This is the devtools "Computed" pane in text form.

---

## 5. Tailwind: where it runs

### 5.1 Facts [verified here unless marked]

- **Tailwind v4.3.5** is the latest release. GitHub's `releases/latest` redirects to the v4.3.5 tag.
- The **standalone CLI** `tailwindcss-linux-x64`:
  - 108,967,904 bytes, one dynamically linked ELF (libc only), no Node needed;
  - `tailwindcss -i in.css -o out.css [--watch] [-m]`, plus `canonicalize`;
  - **MIT**;
  - binaries for linux-x64/arm64 (glibc and musl), macos-x64/arm64 and windows-x64, 84–111 MB each, with
    a `sha256sums.txt` (GitHub release API, published 2026-11-06; the linux-x64 one was downloaded and
    run).
- **Scanning `.roc` files works.**
  - v4 detects sources automatically: it scans the working directory, respecting `.gitignore`. `@source
    "./dir"` adds paths, and `source(none)` turns auto-detection off.
  - It extracts class candidates from any text file by a heuristic tokenizer, not by language.
  - On `tw-sample/app/todos.roc` it emitted **every** Tailwind class in the file, including those inside
    `Dvui.class_of(|m| if m.done "line-through text-slate-400" else "text-slate-900")`. Only the non-Tailwind
    words (`todo`, `remove`, `x`) were skipped.
  - `y = |c| "bg-${c}-500"` produced nothing (expected).
  - `@source inline("bg-{red,green}-500")` produced `.bg-red-500` and `.bg-green-500` (brace expansion
    works).
- **Speed and size.** 19–47 ms for the samples. 12,825 bytes unminified, 10,784 minified, including the
  preflight (`out.css`, `out.min.css`).
- **Theme bridge.** `@theme { --color-primary: var(--boink-primary); ... }` produces
  `.bg-primary { background-color: var(--color-primary) }` and `.hover\:bg-primary-hover:hover` with the
  `var(--boink-...)` chain kept (`out-theme.css`). Our roles flow through the general `var()` path.
- **Dark mode.**
  - The default `dark:` is `@media (prefers-color-scheme: dark)` [verified]. It follows `theme_auto`'s
    scheme source.
  - `@custom-variant dark (&:where(.dark, .dark *));` gives a class-driven dark mode instead: put
    `class_of(|m| if m.dark "dark" else "")` on the window. The output is
    `.dark\:bg-slate-800:where(.dark, .dark *)` [verified].
- **CSS features in real v4 output** (from `out.css` and `out2.css`; every one must be in the engine for
  Tailwind to work):
  - `@layer` statement and blocks with a declared order (`properties, theme, base, components, utilities`);
  - `:root, :host`, `*`, `::before`/`::after`/`::backdrop`/`::file-selector-button`, HTML type selectors in
    the preflight, `abbr:where([title])`;
  - `@property` with `syntax`, `inherits: false` and `initial-value`, which the shadows and rings rely on;
  - the `@layer properties` fallback under `@supports ((-webkit-hyphens: none) and (not (margin-trim:
    block))) or (...)`: `and`, `or`, `not` in `@supports`;
  - **CSS Nesting**: `@supports (color: color-mix(in lab, red, red)) { ... }` inside a style rule;
    `@media (hover: hover)` inside `@media (prefers-color-scheme: dark)`;
  - `@media (width >= 48rem)` (range syntax), `(hover: hover)`, `(prefers-color-scheme: dark)`,
    `(prefers-reduced-motion: reduce)`;
  - escaped class selectors: `\/`, `\[`, `\]`, `\:`;
  - `:where()`, `:is()` (with complex selectors inside), `:not(:last-child)`, `:first-child`, `:hover`,
    `:focus-visible`, `:disabled`, `:checked`, `:has(:checked)`;
  - combinators `>`, descendant, and `~` (`peer-checked:`);
  - `var()` with fallbacks, including an empty fallback and `var()` in fallbacks;
  - `calc()` with nesting, `var()` and division; `rem`, `px`, `%`, `vh`, `ms`, `fr`, `deg`;
    `cubic-bezier()`;
  - colors: `oklch(L% C H)`, `#fff`/`#000`, `rgb(0 0 0 / 0.1)`, `color-mix(in oklab|srgb, c p%,
    transparent)`, `currentcolor`;
  - `opacity: 0%` (percent opacity);
  - logical properties (`padding-inline`, `padding-block`, `margin-block-start/end`) and shorthand
    `padding`/`margin`/`border-*`;
  - multi-layer `box-shadow`;
  - `@keyframes spin { to { transform: rotate(360deg) } }`, `animation: var(--animate-spin)`;
  - `transition-property/-timing-function/-duration` with `var()`;
  - grid: `grid-template-columns: 120px 1fr auto`.

### 5.2 The three options

| | (a) Real Tailwind v4 CLI at build time | (b) Tailwind v3 CLI (simpler CSS) | (c) Our own Tailwind-to-CSS generator (Zig at run time, or Roc) |
|---|---|---|---|
| Output | v4 CSS (5.1) | Flat rules: no `@layer` (resolved), no `@property`, no nesting, no oklch or color-mix; `rgb(r g b / var(--tw-*-opacity, 1))`, rem literals, `.space-y-2 > :not([hidden]) ~ :not([hidden])` (`out3.css` [verified]) | CSS text that we choose, run through the same parser and cascade (never special-cased) |
| Engine work | the most features (5.1), all of which a "general CSS support" claim needs anyway | less: no layers, no `@property`, no nesting, no oklch, no color-mix | the least, until users expect parity |
| Parity with the web | **exact**: the same CLI run serves `Html` | only if the web also stays on v3 | none: a reimplementation drifts |
| Status | current (v4 since early 2025; 4.3.5 now) | legacy; the config is JavaScript (the 43 MB v3 binary embeds a JS runtime to load `tailwind.config.js`) [verified size] | ours to maintain: hundreds of utilities and variants plus theme handling, several thousand lines in Tailwind itself [inferred] |
| Dynamic classes | literal strings only (the documented Tailwind rule), plus a safelist (`@source inline`), plus the unknown-class check line | same | **any** string at run time |
| Build | a pinned 109 MB dev-only binary per host platform; not shipped in apps or the SDK runtime | 43 MB binary plus a JS config | nothing extra |

**Decision: (a), the real Tailwind v4 CLI.**
- It is the only one that is really "Tailwind → CSS". The user's pipeline rule makes our engine the place
  where general CSS is implemented, so v4's features are work we want anyway.
- It gives exact web parity with zero drift. Tailwind's own docs and the IDE plugin work unchanged.
- It costs us nothing to maintain.

Not (b): legacy, and still CSS we must parse. Not (c): a maintenance burden and silent divergence from
Tailwind's real output.

Run-time-generated class strings are rare in Tailwind practice: the community rule is "never build class
names dynamically". For them:
- a literal `if` chooses between complete strings: the scanner finds both (verified);
- `@source inline("bg-{red,green,amber}-500")` safelists families;
- the unknown-class check line names anything missed.

### 5.3 Build integration and the dev loop

- **Input file**, `app.css`, next to the app:
  ```css
  @import "tailwindcss" source(none);
  @source "./";                                   /* the app's .roc files */
  @import "boink-dvui/theme.css";           /* the @theme bridge to --boink-* roles (6.3) */
  @custom-variant dark (&:where(.dark, .dark *)); /* optional: model-driven dark mode */
  ```
- **Release build:** `tailwindcss -i app.css -o tw.css -m`, then `roc build`. The app has
  `import "tw.css" as tw : Str`, so the CSS is compiled into the binary and nothing is loaded from disk.
  - `roc build` has no pre-build hook, so the step lives in the repo's `build.zig` for our examples, and in
    `scripts/package-desktop.sh` for SDK users.
  - The CLI is a pinned, hash-checked fetch, like the other `zig-pkg` deps, never a system `npm`.
- **Dev loop (hot reload, no rebuild):**
  - `tailwindcss -i app.css -o tw.css --watch` regenerates on every `.roc` save.
  - The dev build of the app reads `tw.css` with `File.watch!` and stores the text in the model behind
    `Dvui.stylesheet_of(|m| m.css)`.
  - The host re-parses and re-cascades the window: about 0.1 ms to parse and ≤ 1 ms to re-cascade. Styles
    change without restarting, and model state survives.
  - A small `Dev.stylesheet!` helper in the platform packages this pattern. Release builds use the
    imported constant.
- **The web:** the same `app.css` with `@source` also covering the `Html` app, or one shared file. The
  browser gets `tw.css` via `<link>`.

### 5.4 What one stylesheet can and cannot share between web and desktop

- **Shared:** every class-based Tailwind utility the engine supports, custom properties (the `--boink-*`
  bridge exists on both sides: on the web the theme writes them on `:root`), media queries, states.
- **Not shared:**
  - type selectors (`li` vs `row`);
  - HTML-only features: `::before` content, forms' native look, text selection styling until M4;
  - the unsupported list in 4.7 (desktop check lines tell you).

---

## 6. Typed props, `Style`, themes

### 6.1 Typed props are inline declarations

Every typed prop and `Style` field becomes a declaration in the **inline origin**, in order:
- `Dvui.pad(16)` → `padding: 16px`;
- `Dvui.width(Fill)` → `flex: 1` on the parent's main axis (or `align-self: stretch` on the cross axis);
- `Dvui.bg(Token(Primary))` → `background-color: var(--boink-primary)`;
- `Dvui.hover(Dvui.bg(..))` → a node-scoped `:hover` declaration at inline specificity. CSS has no inline
  pseudo-classes, so this is our extension. `styled` sampling uses the same mechanism.

The host keeps parsing today's wire names (`props.apply`). A small table turns each into declarations, so
the Roc side and the 20+ typing tests are unchanged.

Precedence follows the user's rule: inline beats the sheet. `!important` in a sheet beats inline, as in
browsers.

**What stays recommended:**
- `class` for looks (Tailwind);
- `style(..)` for one-offs;
- typed props for values from the model with compile-time checking (`width_of`, `bg_of`, `style_of` with a
  `Style`);
- the typed `Css` module (appendix A, option 2) for teams that want compile-time-checked rules.

**Nothing is retired in M1–M4.** Retiring the typed look props (`bg`, `pad`, ...) in favour of `class`/`style`
is a later documentation and API choice (open question 1).

### 6.2 Layout props after M3

`Dvui.row` and `Dvui.column` stay as widgets. Their UA-sheet defaults are `display: flex` with a direction,
and a class or inline style may override them (`row` with `flex-col` is legal CSS). `grid_cols`, `equal`,
`justify` and `align` become declarations. The host-side emulations (`walkSeq` spacers, `gapMargin`,
`walkGrid`, `widgets.gridCols`, `widgets3.flowJustify`) are deleted when Taffy places the nodes.

As built (DESIGN.md "CSS layout default"): the typed defaults stay distinct from CSS's initial values. A
typed `row`/`column` is `align-items: flex-start` (DVUI's meaning), while a box whose `display` comes from
the author's CSS keeps `align-items: normal` (stretch). Making the typed containers stretch too was
considered and rejected: it would change the look of every typed view (buttons as wide as their column),
while the current rule already gives Tailwind views a browser's layout. The emulations stay until DVUI's
layout path is removed, one release after the switch.

### 6.3 Themes as custom properties

- A window's `theme`/`theme_of`/`theme_auto` writes the 29 roles plus the extras as custom properties on
  that window node: `--boink-surface`, `--boink-primary`, `--boink-primary-hover`, `--boink-text-muted`, ...,
  `--boink-x-<name>` for `Custom`.
- Per-window themes come free: inheritance stops at each window.
- `packages/dvui/theme.css` (shipped) is a Tailwind `@theme` block mapping `--color-surface`,
  `--color-primary`, `--color-text-muted`, … to them. Apps get `bg-surface`, `text-muted`, `bg-primary`,
  `hover:bg-primary-hover`, `ring-focus`, and Tailwind's whole palette besides.
- The built-in DVUI widget colors still come from the window's DVUI theme (`buildTheme`), so DVUI-drawn
  parts (a checkbox's mark, a slider's track) match the roles.

---

## 7. Layout: the Zig port of Taffy, placed with `Options.rect`

### 7.1 What to port [verified from `taffy-src/taffy-main`, version 0.15.0, MIT]

| Taffy part | Rust lines | Port |
|---|---|---|
| `src/compute/flexbox.rs` | 3,590 | M3 |
| `src/compute/block.rs` | 1,951 | M3 (`display: block`, margins; Tailwind's default for a plain `column` without `flex` would be block) |
| `src/compute/leaf.rs`, `common/*`, `mod.rs` | ~1,180 | M3 |
| `src/compute/grid/**` | ~8,170 | M4 |
| `src/compute/float.rs`, `oof.rs` (out-of-flow) | 891, 974 | `oof` (absolute) in M3; floats: no |
| `src/style/*` (types, `CompactLength` with calc, alignment, grid types) | 6,936 | the subset needed, M3/M4 |
| Tree traits, caching (`LayoutPartialTree`, `Cache`) | | redone over our `Tree` handles |

Lines include doc comments and some unit tests. A Rust → Zig port is roughly 1:1 in lines [inferred]. M3
is ~6–8k Zig lines, M4 ~6k more.

### 7.2 Conformance fixtures [verified]

`tests/xml/**` has **6,688 generated tests**: flex 2,760, grid 2,368, block 1,124, plus blockflex,
blockgrid, gridflex, float, leaf and contain.
- They are generated from `test_fixtures/*.html` laid out by Chrome (`scripts/gentest`).
- Each XML test lists the input tree with CSS properties as attributes
  (`<div display="grid" grid-template-columns="1fr 1fr" box-sizing="content-box" direction="rtl" ...>`)
  and the expected boxes (x, y, width, height).
- Most tests have four variants (border and content box, ltr and rtl).

Our Zig test driver:
- parses the XML;
- **runs the attribute values through our own CSS value parser** (one conformance suite for both);
- lays out with the port;
- compares with Taffy's tolerance.

`<text>HH</text>` nodes use the fixtures' fixed-size glyph measure. RTL variants are skipped (no RTL).
Taffy's license is MIT, and the fixtures and the port keep its notice.

### 7.3 Placing DVUI widgets

- **The tree for layout** is the walked subtree of each window:
  - culled `each` rows are replaced by `cull.zig`'s spacer heights;
  - overlays (dialog, popover, menus: DVUI floating windows) are separate layout roots;
  - a `scroll` lays out its content with an unbounded available size on its axis;
  - composite DVUI widgets (text entry, select, tabs body, split panes, the table's internals) are leaves,
    or roots of their own content.
- **Measure functions** for leaves:
  - **Text:** `dvui.Font.textSize` with the node's font and the available width (exact, same frame;
    wrapping text gets its height for a width).
  - **Widgets:** the widget's own min size from DVUI's last frame (`dvui.minSizeGet(id)`; the widget
    records it even under `Options.rect` [verified]). A widget shown for the first time settles one frame
    later, as everything does today.
- **When layout runs:** only when the tree is layout-dirty (existing flags), the window size changed, or a
  measured leaf size changed. Taffy's per-node cache skips clean subtrees. Paint-only frames (hover color,
  a transition of a color) run no layout.
- **The walk** passes each node's rect (relative to the parent's content rect) as `Options.rect`, and its
  padding, border and corners as today.
- **What goes:** `expand`, `gravity`, `gap` margins, `justify` spacers, `equal_space`, the host grid code.
  Focus, input, IME, accessibility (`Options.label`) and the culling logic stay.
- **A per-window switch** `layout: "css" | "dvui"` keeps both paths runnable while the goldens move. CSS
  becomes the default at the end of M3. (Done 2026-11-21: CSS is the default; `dvui` is deprecated.)
- **Risks** [inferred; the M3 spike checks them first, 2–3 days]:
  - widgets that size internal parts from `rectFor` under a fixed rect;
  - the scroll area's content size when its child is placed by rect;
  - DVUI's own `min_size` feedback and Taffy's `min-content` disagreeing by one frame;
  - HiDPI snapping (DVUI snaps glyph advances to physical pixels, so text measured at layout may differ
    by a pixel from text drawn);
  - culling's measured heights.
- **Cost:**
  - layout only on layout-dirty frames, over walked nodes only (a 10k-row culled list lays out ~30 rows);
  - Taffy's flexbox on a few hundred to a few thousand nodes runs in well under a frame budget
    [inferred; not measured here: no Rust toolchain on this machine]. M3's exit includes a timing line;
  - today DVUI lays out inside every frame's walk anyway.

---

## 8. What is not supported, and how it is reported

Not supported (check line when it wins on a node; section 4.10):
- `transform` other than rotation on labels and icons;
- `filter`, `mix-blend-mode`, `clip-path`, `mask`;
- `conic-gradient`, elliptical radii, dashed/dotted/double borders, per-side border colors, inset shadows;
- more than one visible shadow (before M4);
- `letter-spacing`, `word-spacing`, `text-transform` (could be done in the host for ASCII), `text-shadow`,
  `text-indent`, `font-variant`, `font-feature-settings`;
- shaped text (ligatures, complex scripts, bidi; DVUI uses stb_truetype) and `direction: rtl`;
- `float`, multi-column layout, `table` display (our `table` widget stays), `position: sticky` and `fixed`
  (fixed = absolute to the window: maybe later);
- `overflow: auto/scroll` on non-scroll nodes;
- `::before`/`::after` with `content` (generated content), `counter-*`, `list-style`;
- `@container` queries, `@scope`, `@font-face src: url()` (fonts come from `Asset`s), `@import url()`;
- `:visited`, `:target`, `:lang`, `:dir`;
- relative colors (until M4) and wide gamut (clipped to sRGB);
- `zoom`, `writing-mode`, `scroll-snap-*`, `scroll-behavior` (DVUI's scrolling), `content-visibility`
  (culling is automatic).

Supported with a documented approximation (always a check line): font weights other than 400 and 700,
multi-layer shadows, and `space-around` (once Taffy runs, it is exact).

---

## 9. Testing

- **Unit tests (`zig test`, no DVUI):**
  - tokenizer and parser, including error recovery and nesting;
  - selector matching over a fixture tree;
  - specificity, layers, origins, `!important`, inline;
  - inheritance, `var()`/`@property`, `calc()`, color conversion (oklch and color-mix golden values
    computed with a reference implementation [inferred: e.g. the CSS Color 4 sample code]);
  - media and supports;
  - every row of the invalidation table (4.8) as "change X → these nodes re-cascaded".
- **A cascade fixture suite:** a few hundred small cases `(tree, sheet) → computed values`, in a text format
  like the window driver's.
  - Seed it from real Tailwind output (`tw-sample/*.css`, checked in as fixtures with the CLI version).
  - Optionally cross-check against Chromium: our todomvc e2e environment already runs Chromium, so a
    script can dump `getComputedStyle` for the same tree written as HTML with the same classes
    [inferred: worth it for the color math and the cascade order].
- **Layout:** Taffy's 6,688 XML tests (7.2), run in `zig test` (pure, fast). The flex and block subsets
  are the M3 gate; grid is the M4 gate.
- **Goldens:**
  - The existing `.styles` (options as drawn) and `.rects` goldens cover the end-to-end path.
  - **M1 exit:** `todos.roc` restyled with `style(...)` and a sheet gives byte-identical goldens to today.
  - **M2:** a `todos-tw.roc` with Tailwind classes gets new goldens, and its window screenshot is compared
    by eye with the same classes in Chromium (the `Html` todomvc page).
  - **M3** re-baselines every `.rects` once, with the diff reviewed.
- **Diagnostics tests:** expected check lines for unsupported properties, approximations and unknown
  classes, using the window driver's existing `checks "..."` line.
- **Timing lines** in `desktop-test-dvui`:
  - full cascade of 10k mounted rows under 1 ms;
  - a hover change re-cascades ≤ 2 nodes;
  - layout runs 0 times on paint-only frames.

---

## 10. Phased plan

| # | Milestone | Content | Exit evidence | Effort [inferred] |
|---|---|---|---|---|
| **M1** | CSS engine core | `css/` parse (tokenizer, rules, declarations, `@media`, error recovery), selectors (type, class, id, attribute, compound, descendant, child, `:hover :active :focus :focus-visible :disabled :checked :first-child :last-child :not :is :where`), origins, specificity, order, inline style (`Dvui.style`, `style_of`, typed props as inline declarations), inheritance, custom properties with `var()` fallbacks, `calc()`, px/rem/em/%/vw/vh, hex/rgb/hsl colors, the theme as `--boink-*`, `prefers-color-scheme`, width media, the paint properties of 4.7 onto today's `props.Style` and DVUI's existing layout mapping (flex row/column, gap, align, justify, `flex: 1`, padding, sizes), the invalidation of 4.8 for classes, states, structure and theme, sharing, check lines, the `cascade` dump | `todos.roc` (typed props) gives today's goldens byte for byte through the engine; a variant styled by `style(...)` plus a small hand-written sheet gives the same goldens; unit and fixture tests; timing lines (4.9 shapes) | **1.5–2 batches** (~3.5k Zig: parser ~1,000, selectors and matching ~700, cascade, layers and inline ~500, values ~900, mapping ~400) |
| **M2** | Tailwind via the general path | `@layer`, `@property`, nesting, `@supports`, range media and `hover`/`pointer`/`reduced-motion` media, `:has` stub (check line), `~`/`+`, oklch/oklab/lab/lch, color-mix, logical properties, percent opacity, multi-layer shadow reduction, `accent-color`; `packages/dvui/theme.css` (`@theme` bridge); the pinned CLI in `build.zig` and the packaging script; `Dev.stylesheet!` hot reload; the unknown-class check | `todos-tw.roc` (section 3.1) builds from `app.css` and runs with no check lines; the same classes in an `Html` page in Chromium look the same by eye (screenshots side by side); hot reload of a class change without a restart; Tailwind fixture tests from real v4.3.5 output | **1 batch** |
| **M3** | Taffy port (block, flexbox, absolute) and `Options.rect` | M3a (can start in parallel with M1: pure Zig, no host dependency): the port and the XML fixture driver. M3b: the 2–3 day placement spike on todos and widgets. M3c: measure functions, culling, overlays, the per-window `layout` switch, deleting the emulations | flex and block fixtures pass (ltr); todos, widgets and the window-driver suite pass on `layout: css`; `.rects` re-baselined with a reviewed diff; layout timing line; idle 0 frames | **3–4 batches** (port 2, integration 1–2) |
| **M4** | The rest | grid port (fixtures), `@keyframes`/`animation` and full `transition` on the motion system, `:has()`, gradients, extra shadow layers and rings, `::placeholder`/`::selection`, `backdrop-filter`, relative colors, `white-space: pre*` | grid fixtures pass; a dashboard laid out with `grid grid-cols-*`; `animate-spin` on an icon, `animate-pulse`; idle 0 frames after animations end | **~3 batches** |

**Order rationale.** The engine first: everything else feeds it, and M1 is demonstrable without changing
layout. Tailwind second: it is mostly engine features, and it is the user-visible win. The Taffy port is the
largest and most independent piece, so M3a can run in parallel from the start. The integration (M3b and
M3c) waits until the engine produces `LayoutStyle`.

**Gained:**
- CSS and Tailwind DevX with web-identical class strings and a hot-reload loop;
- the look out of view code;
- web-true layout (M3);
- one theme for both frontends;
- the host's ad-hoc layout emulations deleted.

**Lost or at risk:**
- Load-time diagnostics replace compile-time checks for class and CSS strings (typed props and the typed
  `Css` module keep compile-time checking for those who want it).
- A 109 MB dev-tool download per developer platform.
- One re-baseline of every rect golden.
- The CSS that DVUI cannot draw (section 8) stays out until a renderer change. The renderer is independent:
  the DVUI SDF fast path in `RENDERER-OPTIONS.md` would draw the same `Options` faster, and the
  GPUI/Blitz-style swap there would reuse the engine and the port, since both sit below the renderer layer.

---

## 11. Open questions for the user

1. **Typed look props.** Keep them documented as an equal way (inline declarations), or steer docs to
   `class`/`style` and keep typed props for model-driven values only?
2. **Element names in selectors.** Ours only (`row`, `text_input`), or also HTML aliases (`div`, `input`) so
   that copied web CSS with type selectors works? Tailwind does not need aliases.
3. **Hook classes and the unknown-class check.** Report every unknown class (strict; hooks then go in
   `@source inline`), or only classes that look like Tailwind utilities (contain `-` or `:`)?
4. **The CLI fetch.** It is fine to pin and fetch a 109 MB binary per developer platform, isn't it? The
   alternative is "bring your own `tailwindcss` on PATH", with a version check.
5. **RTL.** Taffy's fixtures include RTL. It is out of scope for now (DVUI has no bidi text); confirm.

---

## Appendix A. Alternatives considered (first round, condensed)

| Option | CSS | Rendering (GPU) | Perf vs today | Why not chosen |
|---|---|---|---|---|
| CSS subset onto today's `Style` only (no Taffy) | partial | same | = | Superseded: M1 is this, and M3 adds real layout |
| Typed CSS in Roc (`.tmp/css-design/css/Css.roc`, type-checked) | as M1 | same | = | Kept as an optional front door over the same engine (rule bodies are `Style`) |
| Taffy prebuilt via a C shim | – | – | – | The user chose a Zig port (no Rust in the build). Note: Taffy's C bindings are WIP [source] |
| Yoga (C++, flexbox; grid only in 2026 PRs) / Clay (not CSS) | – | – | – | no grid / not CSS |
| Blitz (Stylo + Taffy + Parley + Vello) | near-browser | wgpu | likely ≥, unmeasured | beta, Rust, no C API, wants to own the loop. A long-term option for running `Html` natively |
| Servo 0.1 embedding | full | WebRender | browser | a whole browser for no gain over a webview |
| Sciter | own dialect | Skia/GL; Cairo (CPU) on GTK | – | closed core; dialect |
| Ultralight | WebKit | GPU driver mode (ours to write) | – | proprietary, revenue-capped |
| litehtml | CSS2+, weak flex | we draw | – | no widgets, no inputs |
| RmlUi 6.x | RCSS, no grid, no flex gap | GL3/Vulkan/DX backends | – | no a11y |
| GTK4 CSS | looks only | GSK Vulkan/GL | – | toolkit swap, no CSS layout |
| Qt Widgets QSS | looks only | **CPU raster** | – | out (CPU) |
| Slint | not CSS | Skia/FemtoVG | – | not CSS |
| System webview + `packages/html` | full | WebView2/WKWebView GPU; WebKitGTK GPU by default since 2.46, driver-dependent | browser-class; more RSS and startup | Replaces Dvui rather than styling it. JSPI (our web tasks) is unconfirmed in WebKitGTK. A separate product option |

## Appendix B. Verified vs inferred

**Verified here:**
- the host pipeline and file references;
- DVUI's `Options.rect` behaviour, paint fields and font size semantics;
- the cascade model's timings;
- the Tailwind v4.3.5 CLI's size, license, help, scanning of `.roc` files, safelist, `@theme` bridge,
  custom dark variant, and its full output for the samples;
- the v3.4.17 output and size;
- Taffy 0.15.0's line counts, fixture counts and the XML format;
- the typed `Css.roc` sketch type-checks.

**From sources:** Tailwind release assets; Taffy's users and its WIP C bindings; JSPI and WebKitGTK facts;
the engines in appendix A.

**Inferred:**
- all effort estimates;
- the real engine's cost relative to the model;
- Taffy's run time on our trees;
- the em-to-cap-height conversion matching browsers;
- the M3 integration risks;
- the Bloom filter and invalidation-set efficiency.

## Sources

- Tailwind CSS v4.3.5 release (standalone CLI assets): https://github.com/tailwindlabs/tailwindcss/releases/tag/v4.3.5
  and its LICENSE (MIT); v3.4.17: https://github.com/tailwindlabs/tailwindcss/releases/tag/v3.4.17
- Taffy: https://github.com/dioxuslabs/taffy (README: block, flexbox, grid; users; "WIP C bindings"), source
  archive `main` (Cargo version 0.15.0)
- Blitz: https://github.com/DioxusLabs/blitz; Servo 0.1.0: https://servo.org/blog/2026/04/13/servo-0.1.0-release/
- Yoga: https://www.yogalayout.dev/blog/announcing-yoga-3.1, https://github.com/facebook/yoga/releases
- RmlUi: https://github.com/mikke89/RmlUi/releases; litehtml: https://github.com/litehtml/litehtml
- Sciter: https://sciter.com/prices/, https://github.com/pravic/rust-sciter; Ultralight: https://ultralig.ht/pricing,
  https://docs.ultralig.ht/docs/using-a-custom-gpudriver
- GTK4 CSS: https://docs.gtk.org/gtk4/css-properties.html, https://download.gnome.org/sources/gtk/4.16/gtk-4.16.0.news
- Slint license: https://raw.githubusercontent.com/slint-ui/slint/HEAD/LICENSE.md
- JSPI: https://web-platform-dx.github.io/web-features-explorer/features/wasm-jspi, https://bugs.webkit.org/show_bug.cgi?id=283054
- WebKitGTK: https://webkitgtk.org/2024/10/04/webkitgtk-2.46.html, https://webkitgtk.org/2026/03/18/webkitgtk-2.52-highlights.html;
  Tauri Linux graphics: https://v2.tauri.app/develop/debug/linux-graphics/
