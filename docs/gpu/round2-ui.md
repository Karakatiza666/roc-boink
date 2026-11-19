# GPU desktop Shpadoinkle, round 2: the `Ui` frontend and the host tree on DVUI

Status: design, 2026-11-19. Inputs: `round1-architecture.md` (core reuse, `packages/ui`, Sink split, retained Zig tree, `x64glibc` Archive build) and `round1-libraries.md` (DVUI + SDL3, immediate mode, host walks its tree each frame). The concurrency design (`round2-concurrency.md`) is being written in parallel; this document assumes tasks run as fibers on the UI thread, a view node `task(key, task!)` may exist, and I/O completions wake the loop with `dvui.refresh(win, ...)`. Section 6.4 is the seam.

DVUI: `.tmp/gpu-libs/dvui` at `9fa2a3f1` (0.6.0-dev). File references below are into that clone. "Verified" means built and run here; "read" means from source only.

## 0. Summary

| Question | Answer |
|---|---|
| Does the round-1 `Ui` vocabulary map onto DVUI? | Mostly. Changed: `Size` loses `Grow(n)` and `Pct(n)` (DVUI's box has no weights or percents); `Justify.Around` becomes `Evenly`; `Weight` is `Regular \| Bold` (DVUI fonts have two weights); `Wrap` is `Clip \| Ellipsis \| Words`; `on_pointer_down` is deferred. New: `equal` (children share the main axis equally, DVUI's `equal_space`), `flow` (a wrapping row, DVUI's flexbox), `anchor` (where a child of a `stack` sits), `align_self`, `min_/max_width/height`, `pad_each`, `separator`, `text_area`, `password`, `step`, `icon`, `tooltip`, `opacity`, `italic`, `selectable`, `tab_index`, `no_tab`, `autofocus`, `on_focus`, `on_hover`, `shortcut`, `font_face`, `min_size`. Checked: `.tmp/gpu-ui2/ui/Ui.roc`, `roc check` and `roc test` pass, and the round-1 Counter, Todos and Form probes pass on it (24 expects) |
| Layout | DVUI lays out, not the host. Round 1's own layout engine (old phase 4) is dropped. The host turns props into `dvui.Options` and implements 5 things itself: `gap` (a margin before each child), `justify` (expanding spacers), `grid` (rows of `equal_space` boxes), border-box sizes (subtract padding and border), and zero default margins |
| Widgets | Button with any children (`ButtonWidget` driven by hand), text input (`TextEntryWidget` with the **host's** buffer as its `.array_list` backing), checkbox, slider, dropdown, image, icon (entypo), tooltip, scroll area, `text_area`. DVUI has no disabled state: the host grays, removes from tab order, and drops events |
| Controlled text input | The buffer is host memory; DVUI edits it in place. A model-driven `value` is written only when the kind-12 cell changed **and** differs from the buffer, as a minimal splice (common prefix and suffix kept) with the caret mapped through the splice. **Verified** headless: the model upper-cases what is typed, the user moves the caret into the middle and types, and the caret stays in place |
| Events | Widget results in the walk become `(node, block, handler, event, data)` records in a queue. The queue runs after the walk, before `win.end`; then the host calls `dvui.refresh` for one more frame. The innermost widget wins (a button inside a clickable row takes the press). **Verified** headless and in an SDL window |
| Culling | An `each` slot inside a `scroll` is virtualized: the host walks only the visible items, with spacers for the rest, from cached item heights and a prefix sum. Culling never unmounts. DVUI frees the per-id state of widgets it did not see in a frame, so all semantic state lives in the host tree |
| Invalidation | No partial redraw: DVUI repaints the window on each frame, and frames happen only on input, `dvui.refresh`, timers or animations. The host calls `refresh` after a dispatch, and the loop runs a frame after any out-of-frame tree write (fiber write, completion). Idle CPU is 0 (round 1) |
| Windows | The first mounted `window` node is the main SDL window. Every other mounted `window` node is a child OS window (`dvui.osWindow`, created on first walk, closed when no longer walked). Title per frame; size is the initial size only |
| Prototype | `.tmp/poc/dvui-tree/src/ui_tree.zig` (host tree, walk, dispatch, value sync), `proto_test.zig` (headless, DVUI `testing` backend: **passes**), `proto_main.zig` (SDL3 window under X11 with scripted input: **runs**, same dispatch log) |
| Plan | 10 phases (section 11). The headless host now uses DVUI's own `testing` backend, so the scripted tests click and type into real DVUI widgets with no window and no GPU |

## 1. What was verified

All builds ran under `systemd-run --user --scope -p MemoryMax=16G -p MemorySwapMax=0 timeout 600` with `TMPDIR=.tmp/tmp`. No build came near the cap.

| Item | Command | Result |
|---|---|---|
| Revised `Ui` package | `roc check main.roc`, `roc test main.roc` in `.tmp/gpu-ui2/ui` | pass, 17 tests (3 new render expects) |
| Round-1 app probes on the revised `Ui` | `roc test main.roc` in `.tmp/gpu-ui2/tests` (Counter, Todos, Form; one change: `weight(Medium)` to `weight(Bold)`) | 24 tests pass |
| Prototype, headless | `zig build proto-test` in `.tmp/poc/dvui-tree` (DVUI `.backend = .testing`, `tree-sitter` and `tiny-file-dialogs` off) | 1/1 test passes: 7 checks (section 10) |
| Prototype, window | `zig build -Doptimize=ReleaseSafe`, then `SDL_VIDEO_DRIVER=x11 PROTO_SECONDS=4 timeout 20 ./zig-out/bin/ui-proto` under a 4 GB cap | Runs, prints the expected dispatch log; 31 frames, average frame 3.6 ms (begin to end, including the render), maximum 15.9 ms |
| Not verified | Wayland (not run this round; round 1 ran it with the cairo libdecor plugin), IME composition, child OS windows, dropdown, slider, image, tooltip, culling of a keyed list with item moves, any screenshot or visual check | Read from source only |

## 2. Layout

### 2.1 What DVUI's layout is (read)

| Fact | Source |
|---|---|
| A `BoxWidget` packs children in one direction. Each child asks `rectFor(min_size, expand, gravity)`. Sizes are **from the previous frame**: the box splits its free space using last frame's `min_space_taken` and `total_weight` | `src/widgets/BoxWidget.zig:80-130` |
| `expand` in the box's direction gives the child weight **1**; there are no other weights. The extra space per weight is added **on top of the child's min size** (flex-grow 1 from the content size, not `flex: 1` from zero) | `BoxWidget.zig:133-138, 185-199` |
| `equal_space: true` gives every packed child the same slot | `BoxWidget.zig:20, 168-183` |
| `gravity` in `[0, 1]` places a child on the cross axis. On the main axis, a gravity strictly between 0 and 1 takes the child **out of packing** (an overlay), and gravity 1 packs from the end (in reverse order) | `BoxWidget.zig:122-129, 220-236` |
| A first frame and any min-size change call `dvui.refresh`, so a mount or a text change costs one extra frame while the layout settles | `src/WidgetData.zig:350-362`, `BoxWidget.zig:286-306` |
| `min_size_content`, `max_size_content`, `padding`, `border`, `margin`, `corners`, `background`, `box_shadow`, `color_*` are per-widget `Options`. Padding, border and margin are added outside `min_size_content` (content box) | `src/Options.zig` |
| `FlexBoxWidget` wraps children into rows; `justify_content` is `start` or `center`; `border_collapse` shifts each child left/up (a negative value is a gap) | `src/widgets/FlexBoxWidget.zig` |
| `GridWidget` is a data table (headers, sorting, its own scroll); `layout_only: true` turns it into a cell layout | `src/widgets/GridWidget.zig:1-40` |
| `OverlayWidget` gives every child the whole rect; children place themselves by gravity | `src/widgets/OverlayWidget.zig:37` |
| Widget defaults carry margins (text entry 4, button and checkbox their own) | `TextEntryWidget.zig:23-33` |

### 2.2 Prop to DVUI mapping

`ctx` is what the parent passes down in the walk (its direction, `align`, `gap`, inherited font and color).

| `Ui` prop (wire value) | DVUI | Done by |
|---|---|---|
| `column` / `row` | `BoxWidget{ .dir = .vertical / .horizontal }` | DVUI |
| `equal` (`equal=""`) | `BoxWidget.InitOptions.equal_space = true` | DVUI |
| `flow` | `FlexBoxWidget`; `gap` as `border_collapse = -gap` on both axes; `justify(Start\|Center)` | DVUI (read) |
| `stack` | `OverlayWidget`; each child's `anchor("gx gy")` is its `gravity_x/y` | DVUI |
| `grid(cols)` | Host: a vertical box of horizontal `equal_space` boxes, `cols` children per row; `gap` as in a row and a column | Host |
| `scroll(axis)` | `ScrollAreaWidget` with an app-owned `ScrollInfo` kept in the node (`vertical`/`horizontal` = `.auto` or `.none`) | DVUI + host state |
| `spacer` | `dvui.spacer` with `expand` along the parent's direction | DVUI |
| `separator` | `dvui.separator`, `expand` across the parent's direction | DVUI |
| `width(Px(n))` / `height(Px(n))` | `min_size_content = max_size_content = n - 2*(pad + border)` on that axis (border box) | Host computes |
| `width(Fill)` / `height(Fill)` | `expand` on that axis (main axis: a share of the free space on top of the content size; cross axis: stretch) | DVUI |
| `width(Fit)` | nothing (default) | DVUI |
| `min_width` / `max_width` / `min_height` / `max_height` | `min_size_content` / `max_size_content` on one axis, minus padding and border | Host computes |
| `pad(n)`, `pad_xy`, `pad_each` (`"l t r b"`) | `padding: Rect` | DVUI |
| `gap(n)` | Each child but the first gets `margin.y = n` (column) or `margin.x = n` (row). All other margins are 0 for every widget, so DVUI's default margins never leak into `Ui` layout | Host (**verified**) |
| `align(Start\|Center\|End\|Stretch)` | Each child gets cross-axis `gravity` 0 / 0.5 / 1, or `expand` on the cross axis for `Stretch` | Host sets, DVUI places (**verified** for Center) |
| `align_self` | The same, for one child, over the parent's `align` | Host sets |
| `justify(Start)` | nothing | |
| `justify(Center\|End\|Between\|Evenly)` | The host inserts expanding `spacer`s: before and after (Center), before (End), between (Between), before, between and after (Evenly). The spacer ids are the parent's handle plus a slot number. Has no effect when a child is `Fill` (the check host says so) | Host |
| `wrap(Clip)` | `LabelWidget` with `ellipsize = false` | DVUI |
| `wrap(Ellipsis)` (default) | `LabelWidget` (`ellipsize = true`) | DVUI |
| `wrap(Words)`, `selectable` | `TextLayoutWidget` (`break_lines = true`); selection and copy come with it | DVUI |
| `opacity(p)` | `dvui.alpha(p / 100)` around the node's subtree, restored after | DVUI |
| HiDPI | Props are logical pixels; DVUI scales by the window's content scale | DVUI |

Dropped from round 1 and why:

| Dropped | Reason | Instead |
|---|---|---|
| `Size.Grow(n)` | Every expanded child has weight 1 (`BoxWidget.zig:133`) | `Fill`, or `equal` for equal shares |
| `Size.Pct(n)` | No percent sizes; sizes come from last frame | `equal`, `grid`, `Px` |
| `Justify.Around` | Needs half-size end spaces | `Evenly` (equal spaces everywhere) |
| `Weight.Medium` | `Font.Weight` is `normal \| bold` (`src/Font.zig:35`) | `Regular` or `Bold` |
| `Wrap.Chars` | `TextLayoutWidget` breaks on spaces only (or any character when narrower than 10 Ms) | `Words` |
| `on_pointer_down` | Not needed by the examples; DVUI gives pointer events per widget, so it can come back later as `x\ty\tbutton` relative to the node | later |

What is **not** promised: CSS. There is no `flex-basis`, no shrink below the content size (a too-small parent clips, `ran_off` in `BoxWidget`), no `position: absolute` except `stack`, no percent, no margin collapse, no `z-index` except `stack` order, no text wrapping of mixed fonts within one paragraph.

## 3. Widgets

### 3.1 Widget table

| `Ui` node | DVUI call in the walk | State owner | Events (data) |
|---|---|---|---|
| `text` (static or hole) | `labelNoFmt(text, .{}, opts)` | host (text cell) | |
| `label(props, texts)` | One `labelNoFmt` (or `textLayout` for `Words`/`selectable`) of its direct text children joined (frame arena), so `[text("n: "), text_of(count)]` is one run | host | |
| `button(props, children)` | `ButtonWidget.init`, `processEvents`, `drawBackground`, walk children (centered, with `bw.style()` text color), `drawFocus`, `clicked()`, `deinit` | DVUI (hover, press, focus) | `click` ("") |
| clickable `row`/`column` (`on_click`) | `BoxWidget.init`, background with last frame's hover, walk children, **then** `dvui.clicked(b.data(), .{ .hovered })`, `deinit` | host (`hovered`) | `click` ("") |
| `text_input` | `TextEntryWidget.init(.{ .text = .{ .array_list = .{ .backing = &node.edit } } })`, value sync (3.2), `processEvents`, `draw`, read `text_changed`, `enter_pressed`, `deinit` | **host buffer** `node.edit`; DVUI keeps caret and selection per id | `input` (whole text, at most once per frame), `submit` ("") |
| `text_area` | the same with `multiline = true`, `break_lines = true` | same | `input` |
| `password` | `password_char = "•"` | same | |
| `placeholder` | `InitOptions.placeholder` | static | |
| `checkbox(props, [text])` | `dvui.checkbox(&copy, label, opts)` on a **copy** of the `checked` cell | model | `change` ("true"/"false") |
| `slider(lo, hi)` | `dvui.slider(.{ .fraction = &f })`, `f = (v - lo)/(hi - lo)` from a copy of the `value` cell; `step` rounds before dispatch | model | `change` (decimal) |
| `select(props, options)` | `dvui.dropdown(entries, .{ .choice = &index })`; `entries` are the captions of its `option` children (frame arena); `index` from the `selected` cell's key | model | `change` (option key) |
| `image(src)` | `dvui.image(.{ .source = .{ .imageFile = .{ .bytes, .name = src } } })`; bytes read once per path (I/O thread), a placeholder box until then; `width`/`height` scale it, `shrink = .ratio` | host cache | |
| `icon(name)` | `dvui.icon(name, tvg_bytes, .{}, opts)`; `tvg_bytes` from a comptime name table over `dvui.entypo` (an unknown name is a check-host line); size from `font_size`, color from `fg` | static | |
| `tooltip(t)` (any node) | After the widget: `dvui.tooltip(@src(), .{ .active_rect = wd.borderRectScale().r }, "{s}", .{t}, .{})`; the `WidgetData` comes from `Options.data_out` | DVUI | |
| `scroll` | `ScrollAreaWidget` with `scroll_info = &node.scroll_info` | host (offset survives culling and moves) | later: `on_scroll` |
| `disabled_of` | Button: `grayed = true`; all: `tab_index = 0`, results dropped; `text_input`: drawn as a `textLayout` in an entry-styled box (read-only, still selectable) | model | none |
| `tab_index`, `no_tab` | `Options.tab_index` (0 = not by keyboard) | DVUI | |
| `autofocus` | `dvui.focusWidget(id)` in the first walk of the node | host | |
| `on_focus` | After the walk: `dvui.focusedWidgetId()` against the node's widget id, compared with last frame | host | `focus` ("true"/"false") |
| `on_hover` | The node's `hovered` (from `clicked(.hovered)` or `ButtonWidget.hovered()`) compared with last frame | host | `hover` ("true"/"false") |

Children of `checkbox` and `option` are text only: their text is the label. `text_input` takes no children.

### 3.2 Controlled text input: keeping a model-driven value without caret jumps

How DVUI's text entry owns text (read, `TextEntryWidget.zig:39-66, 113-160, 536-620`): the caller chooses the storage. `.internal` keeps it in DVUI's per-id data store (freed when the widget is not drawn for a frame); `.array_list` edits a caller's `std.ArrayList(u8)` in place. Caret and selection live in the inner `TextLayoutWidget`'s per-id data. `textSet` selects all and replaces (the caret goes to the end); `textTyped` replaces the selection. After `processEvents`, `text_changed` says the user edited this frame and `enter_pressed` says Enter.

The host's rules:

| Rule | Why |
|---|---|
| The buffer is `node.edit`, host memory, passed as `.array_list` | The text survives culling, `show`, a frame where DVUI did not see the widget, and keyed moves |
| The `value` hole (kind 12) is a separate cell `node.value`. A PROP op for it sets `value_dirty` | The engine emits the op only when the cell changed, so a value that the model echoes unchanged writes nothing |
| In the walk, between `init` and `processEvents`: if `value_dirty` and `value != edit`, splice | Before this frame's events, so a typed key lands on the model's text |
| The splice keeps the common prefix `p` and suffix `s`, replaces the middle (`selection = [p, len - s]`, `textTyped(middle)`), then maps the old caret and selection: an index `<= p` stays, an index `>= len - s` shifts by the length change, an index inside the replaced middle goes to its end | A model that rewrites part of the text (upper-casing, a formatter, a trim) leaves the caret where the user was typing |
| After the splice: `scroll_to_cursor_next_frame = false` and `text_changed = false` | A model write must not scroll the field and must not come back as an `input` event (no echo; DVUI reads `text_changed` only for tree-sitter, which we build without) |
| `input` is dispatched once per frame with the whole buffer, after the walk | Several key events in one frame are one write, as the DOM's input event per key would give the same final model |
| IME: SDL's `TEXT_EDITING` arrives as a `.text` event with `selected = true` and the preedit sits in the buffer as the selection (`src/backends/sdl.zig:1794`). While the entry is composing (the last text event for it was `selected` and the selection is not empty), the host sends no `input` and does no splice; the commit sends one `input` | The model never sees preedit text (the DOM's `isComposing`). Not verified (no IME on the test machine) |
| A `value` hole whose cell did not change writes nothing, even if the buffer differs (the handler ignored the input) | Same as the DOM's `value` property (round 1, hole kind 12), and the law check sees only cells |

**Verified** (`proto_test.zig`, steps 2 to 5): typing `hello` dispatches `input #name hello`; the model stores `HELLO`; the buffer becomes `HELLO`. Two Left keys put the caret before `LO`; typing `x` dispatches `HELxLO`, the model gives `HELXLO`, the splice replaces `x` by `X` and keeps the caret after it; typing `y` dispatches `HELXyLO`, and the final text is `HELXYLO` (a caret that jumped to the end would give `HELXLOY`). 4 splices for 4 changed cells, no echo. Enter dispatches `submit`; the model clears the draft; the buffer becomes empty.

### 3.3 Styling

| `Ui` prop | DVUI `Options` | Note |
|---|---|---|
| `bg(c)` | `color_fill`, `background = true` | |
| `fg(c)` | `color_text`; inherited by descendant text (the walk passes it down) | |
| `border(px, c)` | `border = .all(px)`, `color_border` | |
| `radius(px)` | `corners = .all(px)` | |
| `shadow(x, y, blur, c)` | `box_shadow = .{ .offset = (x, y), .fade = blur, .color = c, .alpha = 1 }` | |
| `font(family)`, `font_size`, `weight`, `italic` | `font = Font.theme(.body).withFamily().withSize().withWeight(.bold).withStyle(.italic)`; inherited | A family must be loaded: DVUI's embedded fonts or `font_face`. No fontconfig lookup |
| `font_face(family, path)` (window) | `dvui.addFont(family, bytes, gpa)` once | Bold and italic need their own files under the same family (read) |
| `hover(bg/fg)` | Widgets: `color_fill_hover`, `color_text_hover`. Containers: the host draws the background with `hover:bg` when `node.hovered` (last frame's) | **Verified** for a row |
| `pressed(bg/fg)` | Widgets: `color_fill_press`, `color_text_press`. Containers: `dvui.captured(id)` | |
| `focused(bg/border)` | Containers only (`focusedWidgetId() == id`); inputs draw DVUI's focus ring in the theme's `focus` color | |
| `hover/pressed/focused(border)` | Containers only | DVUI has no `color_border_hover` |
| `theme(tokens)` | The host resolves `Token(name)` itself, and builds one `dvui.Theme` per window from the well-known tokens (table below), so built-in widgets match | A theme switch is one hole; the walk reads resolved colors, so a switch costs one frame |

| Token | `dvui.Theme` field |
|---|---|
| `surface` | `fill`, `window.fill`; `dark` from its luminance |
| `text` | `text` |
| `border` | `border` |
| `primary` | `highlight.fill` (checkmarks, slider bar, menu selection), `focus` (unless `focus` is given) |
| `control`, `control_text` | `control.fill`, `control.text` (buttons) |
| `danger` | `err.fill` |
| `focus` | `focus` |
| `selection` | `text_select` |

## 4. The host tree

Round 1's `Node` (3.3) changes: no layout result of our own (DVUI lays out), no measure/layout dirty classes, more host-only widget state.

```zig
const NodeId = u32; // index; with `gen` it is the block handle style of today's host

const Node = struct {
    kind: Kind,             // window, column, row, flow, stack, grid, scroll, spacer, separator,
                            // text, label, button, text_input, text_area, checkbox, slider,
                            // select, option, image, icon, anchor (slot or text-hole marker:
                            // the walk skips it), task (concurrency: the walk skips it)
    gen: u32,               // mixed into the DVUI id: a reused slot gets fresh widget state
    parent: NodeId, first: NodeId, last: NodeId, prev: NodeId, next: NodeId, // O(1) splice
    tag: ?[]const u8,       // `Ui.id`; also the DVUI `tag` (tests, focus by name)
    style: Style,           // parsed props, colors still as ColorRef (token or rgba)
    text: Bytes,            // text cell, or the `value` cell (kind 12) of an input
    edit: std.ArrayList(u8),// text_input: the buffer DVUI edits in place
    flags: packed struct {
        value_dirty: bool,  // the engine wrote `value` since the last walk
        checked: bool,      // kind 13 cells
        disabled: bool,
        hovered: bool,      // host-only, last frame
        focused: bool,      // host-only, last frame (for on_focus and focused:*)
        composing: bool,    // IME preedit in `edit`
        mounted_now: bool,  // first walk pending (autofocus)
    },
    number: f64,            // slider value cell
    scroll_info: ?*dvui.ScrollInfo, // scroll: offset and viewport, host-owned
    handlers: HandlerSpan,  // (event, block handle, handler index)
    measured: f32,          // last walked main-axis size of an `each` item's first node (culling)
};

const Style = struct {
    width: Size, height: Size, min: [2]f32, max: [2]f32,   // Size = fit | fill | px
    pad: [4]f32, gap: f32, align_items: Align, align_self: ?Align, justify: Justify,
    equal: bool, anchor: ?[2]f32, cols: u16, axis: Axis,
    bg: ?ColorRef, fg: ?ColorRef, border: f32, border_color: ?ColorRef, radius: ?f32,
    shadow: ?Shadow, opacity: f32,
    font: ?FontRef, font_size: ?f32, bold: bool, italic: bool, wrap: Wrap, selectable: bool,
    states: StateProps,     // hover:/pressed:/focused: bg, fg, border
    tooltip: ?[]const u8, tab_index: ?u16, autofocus: bool,
    placeholder: ?[]const u8, password: bool, lo: f64, hi: f64, step: ?f64, src: ?[]const u8,
};
```

The Sink calls of round 1 (3.1) stay: `template`, `clone`, `text`, `prop`, `on`, `move`, `remove`, `sub`, `unsub`. A `prop` parses by name through a comptime table (`name -> field, parser`); hover/pressed/focused prefixes go to `states`. The canonical dump for the render law (round 1, 3.6) reads `text`, `style` sources and flags, never `edit`, `hovered` or `scroll_info`.

Widget identity: a DVUI id is `hash(parent widget id, @src(), id_extra)` (`VirtualParentWidget.zig:21`, `Options.id_extra`). The walk has one call site per node kind and passes `id_extra = gen << 32 | index`. So an item moved by keyed reconcile inside its slot keeps its parent widget and its id: its caret, focus and animations move with it (read, not run). An item that is removed and mounted again gets a new handle and fresh state.

## 5. The walk and the dispatch

### 5.1 One walk

```
walk(node, ctx):                                  # ctx: dir, align, gap, inherited fg and font
  match node.kind
    anchor, task          -> nothing
    column, row           -> b = BoxWidget.init(dir, options(node, ctx))
                             draw background (hover:/pressed:/focused: from last frame)
                             justify spacers around the children
                             for each child: walk(child, childCtx) (first child: no gap margin)
                             if on_click or hover/on_hover: clicked(b, .hovered) -> queue click;
                                hovered changed -> node.hovered, refresh
                             b.deinit()
    scroll                -> scrollArea(&node.scroll_info); culled walk of an `each` slot (7)
    text, label           -> one label of the joined text runs
    button                -> ButtonWidget by hand (3.1); clicked -> queue click
    text_input            -> TextEntry with node.edit; splice if value_dirty (3.2);
                             text_changed and not composing -> queue input(edit);
                             enter_pressed -> queue submit
    checkbox, slider, select -> the widget on a copy of the cell; changed -> queue change(data)
  tooltip(node) if any; focus and hover bookkeeping for on_focus / on_hover
```

`options(node, ctx)` builds `dvui.Options` as in 2.2 and 3.3: `id_extra`, `tag`, `margin` (0 or the gap lead), sizes, `expand`, cross-axis gravity from `ctx.align`, padding, border, corners, colors, font. The prototype's `options` in `ui_tree.zig` is the seed (about 60 lines).

The walk never runs Roc and never writes the tree. It only reads cells and writes host-only state (`hovered`, `focused`, `composing`, `measured`, the buffer through DVUI).

### 5.2 After the walk: dispatch

```
queue: [(node, block, handler, event, data)]      # data copied into the frame arena
for each record, in walk order:
  if the block is still live (a previous record may have removed it): engine.dispatch(block, handler, data)
     -> Roc handler -> refresh (4.6) -> Sink calls -> tree writes
key events: for each dvui.events() key event (down/repeat) that no widget handled,
  match the `shortcut` subs of that window, else the `on_key_down` subs -> engine.fire(block, sub, data)
focus/hover changes collected in the walk -> dispatch `focus` / `hover`
if anything ran: dvui.refresh(null)               # one more frame shows the new tree
```

Records run in walk order, which is tree order. At most one `input` per text input per frame. A record for a block that an earlier record removed is dropped (the engine's `liveBlock` check, as for replies).

Event payloads (strings, as round 1, parsed by `Ui`):

| Event | From | Data |
|---|---|---|
| `click` | `ButtonWidget.clicked`, `dvui.clicked` on a container | `""` |
| `input` | `TextEntryWidget.text_changed` (not composing) | the whole text |
| `submit` | `enter_pressed` (single line) | `""` (`on_submit` reads the model's value) |
| `change` | checkbox / slider / select result | `"true"`/`"false"`, a decimal, an option key |
| `focus` | `focusedWidgetId()` changed | `"true"`/`"false"` |
| `hover` | `hovered` changed | `"true"`/`"false"` |
| `keydown` (sub) | unhandled `.key` event | `key\tcode\tflags` (as `Html`; `key` and `code` from DVUI's `Key` tag name) |
| `resize` (sub) | `.window` event or a size change seen at `begin` | `w\th` |
| `close` | the window's `open_flag` went false | `""` |

Bubbling: none for pointer events. In DVUI the first widget that handles a press owns it, and a container checks for clicks after its children, so the innermost widget wins (**verified**: a button inside a clickable row fires only the button; a click on the row's own area fires the row). Keys go to the focused widget, then to window subscriptions.

Hover and focus are host state, as in the DOM: no Roc call unless the node has `on_hover` or `on_focus`.

### 5.3 Shortcuts

`Ui.shortcut("ctrl+s", k)` is `Sub("key", "shortcut\nctrl+s")`. The host parses the string once into `{ key, ctrl, shift, alt, cmd }` (`dvui.enums.Keybind` shape) and matches unhandled key-down events of its window. A focused text input handles its own keys first (typing, arrows, Home/End, cut/copy/paste/select-all through DVUI's keybinds `src/Window.zig:292-330`), so `ctrl+c` in an input copies and does not reach a `ctrl+c` shortcut; `ctrl+s` is not taken by the input and does. Tab and Shift-Tab move focus (DVUI `next_widget`/`prev_widget`) and do not reach subscriptions.

### 5.4 The frame turn, and the concurrency seam

```
loop:
  1. wait: backend.waitEventTimeout(min(win.waitTime(end), next timer, 0 if tree_dirty or fibers ready))
     I/O threads post a completion, then dvui.refresh(win, @src(), null)   # SDL_PushEvent, thread-safe
  2. outside the frame: drain completions and due timers -> resume ready fibers (budget)
     -> their writes -> engine refresh -> Sink -> tree writes; tree_dirty = false
  3. win.begin(); backend.addAllEvents(&win)
  4. walk(main window); walk each child window inside its dvui.osWindow (8)
  5. dispatch the queue (5.2); handlers may start fibers (queued, not run here)
  6. win.end(); child windows end in their deinit
```

| Seam rule | Reason |
|---|---|
| Roc never runs during step 4 | Handlers and fiber writes mutate the tree that the walk is reading |
| Fibers resume in step 2 only (or a step 5b after dispatch, before `win.end`) | One place where the tree changes outside handlers; the next walk sees all writes |
| A `task(key, task!)` view node is a `task` kind in the tree: zero size, skipped by the walk; the engine starts its fiber on mount and cancels it on unmount | The walk stays pure; culling (7) never cancels a task, because culling does not unmount |
| An out-of-frame write sets `tree_dirty`, and step 1 then waits 0 | DVUI does not know the tree changed; the loop just runs the next frame |

## 6. Invalidation and frame cost

| Topic | Design |
|---|---|
| When a frame runs | On input events, `dvui.refresh` (from any thread), DVUI timers and animations (`waitTime`), and `tree_dirty`. Never on a schedule. Round 1 measured 0 CPU when idle |
| When the host calls `refresh` | After a dispatch that ran any handler; after a hover change on a container that draws `hover:`; after a culled list's measured heights change. DVUI calls it itself for clicks, text edits, first frames and min-size changes |
| One extra frame per change | Handler results show in the next frame (the click frame was already drawn). A mount or a size change costs one more frame while DVUI's sizes settle (`WidgetData.zig:350`). Both frames come right after each other (wait 0), so the user sees about 1 to 2 vsyncs of latency |
| Repaint | The whole window each frame (DVUI has no damage regions). The cost is the walk plus the draw of visible widgets |
| Walk cost | Round 1: about 1.4 µs per node walked (ReleaseFast); with culling the frame stays near 1 ms for 100k rows. The prototype: 13 nodes per frame, average frame 3.6 ms including render and present (ReleaseSafe, X11) |
| Static heavy subtrees (later) | `dvui.cache` (`CacheWidget`) renders a subtree to a texture until invalidated. Our tree knows exactly when a subtree changed (any Sink write below it), so the host can invalidate it correctly: a `dirty_epoch` per node, bubbled up on write |

## 7. Culling of `each` lists in scroll areas (virtualization)

| Step | Detail |
|---|---|
| Which lists | An `each` slot that is the content of a `scroll` (directly, or the only child of the scroll's column or row; other siblings are walked normally). Elsewhere a long `each` is walked fully (the check host warns over 1,000 items) |
| Data per slot | The engine already keeps the slot's items in order (keyed reconcile). The host adds per item `measured` (the main-axis size of its top-level node(s) when last walked, plus the gap) and a prefix-sum array rebuilt lazily after the slot changed (O(n), about 0.1 ms for 100k items) |
| Unknown sizes | Items never walked use the running mean of measured items (first frame: 50 items are walked, as `GridWidget.rowsVisible` does) |
| Per frame | Viewport `y, h` from the node's `ScrollInfo` (last frame). Binary search the prefix sums for the first item whose end is past `y`; walk items until their start passes `y + h`, plus 1 item before and after (overscan, so arrow keys and Tab can reach a neighbour). A leading spacer of `prefix[first]` and a trailing spacer of `total - prefix[last]` keep the scroll size |
| Size corrections | When a walked item measures differently, update its `measured`, rebuild the sums and keep the first visible item anchored (shift `scroll_info.viewport.y` by the change above it), then `refresh` |
| Keyed moves | `measured` lives in the node and travels with it |
| What culling does not do | It never unmounts: culled items keep their blocks, their holes still update cells, their subscriptions and `task` nodes keep running |
| DVUI state of culled widgets | DVUI frees per-id data not used in a frame (`src/Data.zig:242`), so a culled item loses its DVUI-only state (caret, hover fade, an inner scroll offset kept by DVUI). The text, checked state, the outer scroll offset and focus by node are in the host, so nothing semantic is lost. Focus: DVUI keeps the focused id; while that item is culled, keys reach no widget; scrolling it back restores it |
| Horizontal lists | The same on x |

Round 1's PoC already measured the method (1.08 ms at 10k rows, 3.2 ms at 100k with an O(n) sibling count, which the slot length removes). Not yet verified: variable heights, anchoring, keyed moves under culling (phase 6).

## 8. Windows

| Topic | Design | Source |
|---|---|---|
| Main window | The first mounted `window` node; the host creates it with `SDLBackend.initWindow(title, size)` before the first frame | PoC |
| More windows | Each other mounted `window` node is walked inside `dvui.osWindow(@src(), .{ .title, .size, .min_size }, .{ .id_extra = handle, .open_flag = &node.open })`, inside the main window's frame. DVUI creates the OS window the first time and closes it when a frame does not call it (`TrackingAutoHashMap`), which is exactly "open while mounted". The host hoists window nodes found anywhere in the tree and walks them after the main tree | `src/widgets/OsWindowWidget.zig:93-160` (read) |
| Limit | DVUI caps child OS windows at 5 (`max_os_windows`); the host raises it | `OsWindowWidget.zig:166` |
| Title | `title`/`title_of`: passed each frame for child windows (DVUI sets it); for the main window the host calls the backend's `title` only when the cell changed | `src/backends/sdl.zig:749` |
| Size | Initial size only (DVUI notes child sizes do not override remembered geometry: `OsWindowWidget.zig:64`). `persist_window_geometry = false` for determinism. A size hole is kind 12 and is ignored after creation | read |
| Close | The OS close sets the window's `open_flag` false. With `on_close`: dispatch `close`; the model decides (unmount closes it). Main window without `on_close`: exit. Child window without `on_close`: the host keeps it open (the model says it is mounted) and the check host reports it | |
| Events per window | SDL events carry a window id; each `dvui.Window` gets its own (`src/backends/sdl.zig:2312`). Key subscriptions match the window of their node | read |
| Theme | Per window: a `dvui.Theme` built from that window's tokens | |
| Wayland | libdecor-gtk can abort on GNOME (round 1); the host sets `LIBDECOR_PLUGIN_DIR` to prefer the cairo plugin, or the X11 driver | round 1 |

## 9. The final `Ui` vocabulary

Checked with the compiler: `.tmp/gpu-ui2/ui/Ui.roc` (`roc check`, `roc test`), used by the round-1 probes (`.tmp/gpu-ui2/tests`, 24 expects pass). Signatures:

```roc
Ui :: [].{
	Size : [Px(U32), Fill, Fit]
	Color : [Rgb(U8, U8, U8), Rgba(U8, U8, U8, U8), Token(Str)]
	Align : [Start, Center, End, Stretch]
	Justify : [Start, Center, End, Between, Evenly]
	Anchor : [TopLeft, Top, TopRight, Left, Center, Right, BottomLeft, Bottom, BottomRight]
	Weight : [Regular, Bold]
	Wrap : [Clip, Ellipsis, Words]
	Axis : [Vertical, Horizontal, Both]
	Theme : List((Str, Ui.Color))
	KeyEvent : { key : Str, code : Str, ctrl : Bool, shift : Bool, alt : Bool, meta : Bool, repeat : Bool }

	# windows
	window : List(Attr(s)), List(View(s)) -> View(s)
	title : Str -> Attr(s)
	title_of : (s -> Str) -> Attr(s)
	size : U32, U32 -> Attr(s)
	min_size : U32, U32 -> Attr(s)
	font_face : Str, Str -> Attr(s)                       # family, file path
	theme : Ui.Theme -> Attr(s)
	theme_of : (s -> Ui.Theme) -> Attr(s)
	on_close : (s -> s) -> Attr(s)

	# containers
	column : List(Attr(s)), List(View(s)) -> View(s)
	row : List(Attr(s)), List(View(s)) -> View(s)
	flow : List(Attr(s)), List(View(s)) -> View(s)
	stack : List(Attr(s)), List(View(s)) -> View(s)
	grid : U32, List(Attr(s)), List(View(s)) -> View(s)
	scroll : Ui.Axis, List(Attr(s)), List(View(s)) -> View(s)
	spacer : {} -> View(s)
	separator : {} -> View(s)

	# layout
	width : Ui.Size -> Attr(s)
	height : Ui.Size -> Attr(s)
	width_of : (s -> Ui.Size) -> Attr(s)
	height_of : (s -> Ui.Size) -> Attr(s)
	min_width : U32 -> Attr(s)
	max_width : U32 -> Attr(s)
	min_height : U32 -> Attr(s)
	max_height : U32 -> Attr(s)
	pad : U32 -> Attr(s)
	pad_xy : U32, U32 -> Attr(s)
	pad_each : U32, U32, U32, U32 -> Attr(s)              # left, top, right, bottom
	gap : U32 -> Attr(s)
	align : Ui.Align -> Attr(s)
	align_self : Ui.Align -> Attr(s)
	justify : Ui.Justify -> Attr(s)
	equal : {} -> Attr(s)
	anchor : Ui.Anchor -> Attr(s)

	# text
	text : Str -> View(s)
	text_of : (s -> Str) -> View(s)
	label : List(Attr(s)), List(View(s)) -> View(s)
	font : Str -> Attr(s)
	font_size : U32 -> Attr(s)
	weight : Ui.Weight -> Attr(s)
	italic : {} -> Attr(s)
	wrap : Ui.Wrap -> Attr(s)
	selectable : {} -> Attr(s)

	# inputs
	button : List(Attr(s)), List(View(s)) -> View(s)
	text_input : List(Attr(s)) -> View(s)
	text_area : List(Attr(s)) -> View(s)
	password : {} -> Attr(s)
	placeholder : Str -> Attr(s)
	checkbox : List(Attr(s)), List(View(s)) -> View(s)
	slider : F64, F64, List(Attr(s)) -> View(s)
	step : F64 -> Attr(s)
	select : List(Attr(s)), List(View(s)) -> View(s)
	option : Str, Str -> View(s)                          # key, caption
	image : Str, List(Attr(s)) -> View(s)
	icon : Str, List(Attr(s)) -> View(s)
	value_of : (s -> Str) -> Attr(s)                      # kind 12
	number_of : (s -> F64) -> Attr(s)                     # kind 12
	checked_of : (s -> Bool) -> Attr(s)                   # kind 13
	selected_of : (s -> Str) -> Attr(s)                   # kind 12
	disabled_of : (s -> Bool) -> Attr(s)                  # kind 13

	# style
	id : Str -> Attr(s)
	class : Str -> Attr(s)
	class_of : (s -> Str) -> Attr(s)
	bg : Ui.Color -> Attr(s)
	bg_of : (s -> Ui.Color) -> Attr(s)
	fg : Ui.Color -> Attr(s)
	fg_of : (s -> Ui.Color) -> Attr(s)
	border : U32, Ui.Color -> Attr(s)
	radius : U32 -> Attr(s)
	shadow : I32, I32, U32, Ui.Color -> Attr(s)
	opacity : U8 -> Attr(s)                               # percent
	tooltip : Str -> Attr(s)
	tooltip_of : (s -> Str) -> Attr(s)
	hover : Attr(s) -> Attr(s)                            # of bg, fg, border
	pressed : Attr(s) -> Attr(s)
	focused : Attr(s) -> Attr(s)
	tab_index : U16 -> Attr(s)
	no_tab : {} -> Attr(s)
	autofocus : {} -> Attr(s)

	# events
	on_click : (s -> s) -> Attr(s)
	on_click_with : (s, Ctx(s) => s) -> Attr(s)           # its successor comes from round2-concurrency
	on_click_shape : (s -> s) -> Attr(s)
	on_click_remove : {} -> Attr(s)
	on_input : (Str, s -> s) -> Attr(s)
	on_input_at : Lens(s, a), (Str, a -> a) -> Attr(s)
	on_submit : (Str, s -> s) -> Attr(s)
	on_submit_shape : (Str, s -> s) -> Attr(s)
	on_toggle : (Bool, s -> s) -> Attr(s)
	on_slide : (F64, s -> s) -> Attr(s)
	on_pick : (Str, s -> s) -> Attr(s)
	on_focus : (Bool, s -> s) -> Attr(s)
	on_hover : (Bool, s -> s) -> Attr(s)

	# structure (core combinators, as in Html)
	each : Lens(s, List(a)), (a -> Str), View(a) -> View(s)
	focus : Lens(s, a), View(a) -> View(s)
	show : (s -> Bool), View(s) -> View(s)
	switch : (s -> Str), (Str -> View(s)) -> View(s)

	# subscriptions
	every : U64, (I64, s -> s) -> View(s)
	on_key_down : (Ui.KeyEvent, s -> s) -> View(s)
	shortcut : Str, (s -> s) -> View(s)                   # "ctrl+s", "ctrl+shift+z", "escape"
	on_resize : (U32, U32, s -> s) -> View(s)
}
```

Notes on Roc: props without an argument (`equal`, `italic`, `password`, ...) are functions of `{}` because a non-function value cannot be polymorphic in `s` (the compiler's value restriction; checked). The concurrency design adds `task(key, task!)` and the successor of `on_click_with`; `Ui` re-exports them.

Wire rules for the host parser: sizes `"120" | "fill" | "fit"`; colors `"#rrggbbaa" | "@token"`; `pad` is one number or `"l t r b"`; `anchor` is `"gx gy"`; `weight` `"400" | "700"`; booleans present as `""`.

## 10. Prototype

`.tmp/poc/dvui-tree/` (gitignored), next to round 1's benchmark:

| File | What |
|---|---|
| `src/ui_tree.zig` (about 500 lines) | `Node`, `Style`, `Host` (tree as the Sink would build it: `add`, `on`, `setText`, `setValue`), `walk` (column, row, text, button with children, text input, checkbox; gap, align, Px/Fill, padding, colors, radius, font, `hover:bg` on a container, container `on_click`), the dispatch queue, `dispatchQueued` (log line plus a fake engine standing in for Roc: count, upper-casing name, submit clears, toggle), and `syncValue` (3.2) |
| `src/proto_test.zig` | Headless test on DVUI's `testing` backend: `dvui.testing.moveTo(tag)`, `click`, `writeText`, `pressKey`, `settle` |
| `src/proto_main.zig` | The same tree in an SDL3 window with the host-owned loop; a script injects the same input through `win.addEvent*` (no human needed); prints the dispatch log, the model and the stats |
| `build.zig` | `zig build` (both executables), `zig build proto-test` (headless) |

The tree:

```
column#root [pad 12, gap 8, Fill x Fill]
  text#title "Shpadoinkle on DVUI" [bold, 16]
  row#bar [gap 8, align center]
    button#inc [on_click] ( text "+1" )
    text#count  (cell: "count N")
  text_input#name [width Fill, value cell, on_input, on_submit]
  text#greet  (cell: "hello NAME")
  checkbox#agree [checked cell, on_toggle] ( text "I agree" )
  row#card [pad 8, gap 8, radius 6, bg, hover:bg, fg, on_click]
    text "clickable row"
    button#inner [on_click] ( text "inner" )
```

Headless checks (all pass): (1) click `#inc` gives exactly `click #inc`, the count cell becomes `count 1`; (2) typing gives one `input #name hello`, the model upper-cases and the buffer follows; (3) caret kept through two model rewrites (`HELXYLO`, 3.2); (4) exactly 4 splices, no `input` echo; (5) Enter gives `submit #name`, the buffer empties; (6) the checkbox gives `change #agree true` then `false`, from the model's cell; (7) the inner button fires only `click #inner`, the row's own area fires `click #card`. Totals: 31 frames, 403 node visits, 9 dispatches.

Window run (X11, ReleaseSafe, 4 s): dispatch log `click #inc`, `input #name hello`, `input #name HELLO world`, `submit #name`, `change #agree true`, `click #inner`, `click #card`; final model `count=1 name="" submitted="HELLO WORLD" agree=true`, buffer empty. The second `input` shows the splice at work in the real backend: the model's `HELLO` was in the buffer before ` world` was typed.

A finding from the test: a DVUI tag rect includes the widget's margin, so with `gap` the top edge of a tag rect is outside the widget. Scripted tests click at the center (as `dvui.testing.moveTo` does) or inside the bottom edge.

## 11. Risks

| Risk | Note |
|---|---|
| Layout is DVUI's, from the previous frame | Every mount or size change takes 2 frames; a one-frame jump may be visible on mount (not inspected). `Fill` is grow-from-content, not `flex: 1`; apps that want equal shares use `equal`. Tests compare rects only after `settle` |
| Text: no shaping (no HarfBuzz), fonts by name only, 2 weights, no fontconfig | Latin and CJK with the right font files; no ligatures, Arabic, Indic, bidi. `font_face` loads files. Later: HarfBuzz in DVUI's font path, or a fontconfig lookup in the host |
| IME composition | Designed (3.2) from the SDL backend source, not tested. Needs a manual test with ibus or fcitx |
| No disabled state in DVUI | Host emulation (gray, no tab, drop events, read-only text). A disabled text input still shows a caret if it was focused before (minor) |
| Culling loses DVUI-only state | By design all semantic state is host-side; a culled focused input loses its caret position |
| Tab order into culled items | DVUI tabs only among drawn widgets; overscan of 1 item helps arrow and Tab at the edges, not a jump to an item far away |
| `hover:border`, `focused:` on widgets | Not in DVUI `Options`; containers only |
| Child OS windows | Read only; DVUI marks size handling FIXME; the max is 5 by default |
| DVUI API churn | Pin the commit (round 1). The walk touches `BoxWidget`, `ButtonWidget`, `TextEntryWidget` fields (`text_changed`, `enter_pressed`, `textLayout.selection`, `scroll_to_cursor_next_frame`); a DVUI update must rerun `proto-test`-style tests |
| Per-frame cost with many visible nodes | About 1.4 µs per walked node; a dense screen of 3,000 visible nodes is about 4 ms. `CacheWidget` with host-driven invalidation is the fallback (6) |
| One frame of latency per handler | Inherent in immediate mode (round 1); measured as back-to-back frames, not visible in practice. Not measured with a high-speed camera |

## 12. Revised implementation plan (rendering side, merged with round 1 section 5)

Each phase ends with its test. Commands under the memory cap; DVUI pinned in `build.zig.zon` as a lazy dependency with two instances: `.backend = .sdl3` (the app) and `.backend = .testing` (tests), both with `tree-sitter = false`.

| Phase | Work | Test |
|---|---|---|
| 0 | Build seam (round 1 phase 0) plus the DVUI dependency and an empty SDL3 window host linked with the app archive | `zig build gpu-smoke`: ops of the counter as in round 1; the host opens and closes a hidden window under the testing backend |
| 1 | Core C1 to C4 (round 1, unchanged) | as round 1 |
| 2 | `packages/ui` from `.tmp/gpu-ui2/ui/Ui.roc` (this vocabulary); examples counter, todos, form; `TestHost` expects | `roc test`: the 24 probe expects and per-event hole counts |
| 3 | Headless native host: engine fork, `TreeSink` (section 4), canonical dump and law check, script driver that addresses widgets by `#id` through **DVUI's testing backend** (`moveTo`, `click`, `writeText`, `pressKey`, `settle`), step limit and timeout. Walk v1 = the prototype's kinds (column, row, text, label, button, text_input, checkbox, spacer) | `zig build gpu-test`: each example runs its script; the law holds after each step; hole counts equal phase 2's |
| 4 | Props and styling: the full prop table (2.2, 3.3), border-box sizes, gap, justify spacers, `equal`, `grid`, `flow`, `stack`/`anchor`, colors, radius, border, shadow, fonts, `hover:`/`pressed:` states, tokens resolved from `theme` | Golden rect dumps from `dvui.tagGet` after `settle` at fixed window sizes; one golden per container kind; a theme switch rewrites only token-colored nodes (counted) |
| 5 | The real window: SDL3 main loop (5.4) with dispatch after the walk, `refresh` rules (6), idle sleep, scripted run as in `proto_main.zig` | Manual run; the scripted run prints the same log as the headless test; idle CPU 0 over 5 s |
| 6 | Widgets 2: `text_area`, `password`, slider, select, image, icon, tooltip, scroll and culling (7), disabled, focus and tab (`tab_index`, `no_tab`, `autofocus`, `on_focus`), `on_hover`, key subscriptions and shortcuts, the IME composing guard | Headless scripts per widget; culling: 100k-item keyed list, insert, remove and move while scrolled, anchor kept, frame under 2 ms; manual IME check |
| 7 | Effects and concurrency on native per `round2-concurrency.md`: fibers resumed outside the walk (5.4 step 2), `task` nodes skipped by the walk, completions wake with `dvui.refresh(win)` | The form example against a local HTTP server; a write from a fiber shows within one frame; a reply to a removed item is dropped |
| 8 | Many windows (`osWindow`, hoisting, `on_close`), per-window themes and `dvui.Theme` from tokens, `font_face`, HiDPI | Headless: open and close a second window from the model (testing backend permitting; else manual); theme switch restyles built-in widgets |
| 9 | Release: path B (prebuilt host, `roc build` alone); `CacheWidget` for static subtrees if phase 6 numbers need it; web options of round 1 4.5 | as round 1 |

Changes against round 1's plan: old phase 4 (our own layout engine and its rect dumps) is gone; DVUI lays out and the rect goldens come from DVUI. Old phase 5's software-GL smoke test is replaced by DVUI's testing backend, which needs no GPU. Widget work is split into a first set (phase 3, with the engine) and a second set (phase 6).
