# taffy (Zig)

A Zig 0.17 port of [Taffy](https://github.com/DioxusLabs/taffy) 0.15.0 (main branch), the
CSS layout engine. It covers block layout, flexbox, CSS grid and absolute positioning. Block
layout includes margin collapsing, floats, clearance and `text-align`/`justify-self`. Grid
covers the full track sizing algorithm, `fr`/`minmax()`/`fit-content()`/`repeat()` (including
`auto-fill` and `auto-fit`), named lines and `grid-template-areas`, auto-placement (including
`dense`), spans, implicit tracks, alignment and baselines. The port also has measure functions,
Taffy's layout cache and rounding.

- Idiomatic Zig. The caller provides the allocator, and nothing is global. Errors are only
  `error.OutOfMemory`.
- Low-level interface: layout runs over **your own retained tree** through a duck-typed
  layout-tree interface, the equivalent of Taffy's `LayoutPartialTree` and its companion
  traits.
- Convenience API: `TaffyTree(Context)` is an owned tree for tests and simple callers.
- Conformance: all 4,688 fixtures of Taffy's `tests/xml` pass: block, flexbox, grid,
  absolute positioning, leaf, `contain` and float (see [Conformance](#conformance)).

## Build

```sh
zig build test     # unit tests + the generated fixture suites (counts are asserted)
zig build test -Dverbose-fixtures=true   # also list failing fixtures by name
zig build bench    # benchmark (ReleaseFast)
python3 -I test/gen_fixtures.py <taffy>/tests/xml test/generated   # regenerate fixtures
```

As a dependency, the module name is `taffy` (`b.dependency("taffy", .{}).module("taffy")`).

## API

### Owned tree

```zig
const taffy = @import("taffy");

var tree = taffy.TaffyTree(MyContext).init(gpa);
defer tree.deinit();
const text = try tree.newLeafWithContext(.{ .display = .block }, my_text);
const root = try tree.newWithChildren(.{
    .display = .flex,
    .flex_direction = .column,
    .size = .{ .width = .px(800), .height = .auto },
    .padding = .{ .left = .px(8), .right = .px(8), .top = .zero, .bottom = .zero },
}, &.{text});

// measure.measure(inputs, node, ?*MyContext, *const Style) LayoutOutput: usually
// taffy.computeLeafLayout(inputs, style, .none, inner) with inner.measure(known, available) Size(f32).
try tree.computeLayoutWithMeasure(root, taffy.style.available_max_content, measure);
const l: *const taffy.Layout = tree.layout(text); // location, size, padding, border, margin, scroll size

tree.setStyle(root, new_style); // marks root and its ancestors dirty
tree.markDirty(text);           // e.g. after the text changed
```

There is also `newLeaf`, `addChild`, `setContext`, `getContext`, `children`, `dirty`,
`unroundedLayout`, `enableRounding` and `disableRounding`, plus `computeLayout`, which uses a
zero-size measure.

### Style

`taffy.Style` is one flat struct. Its defaults are Taffy's, not CSS's: `display = .flex`,
`position = .static`, `flex_shrink = 1`, `box_sizing = .border_box`. Lengths use one tagged
type, `taffy.Length`, which stands in for Taffy's `Dimension`, `LengthPercentage` and
`LengthPercentageAuto`. Its values are:

- `.px(v)`, `.percent(fraction)`, `.auto`, `.zero`
- `.min_content`, `.max_content`, `.fit_content`, `.fitContentPx(v)`, `.fitContentPercent(f)`
- `.stretch`, `.content`
- `.calc(handle)`, which the tree resolves through `resolveCalcValue`

Alignment values are `taffy.AlignItems{ .keyword, .safety }` and `taffy.AlignContent`, with
`null` for `auto` on `align_self` and `justify_self`. Other properties:

- `flex_wrap = .balance` (CSS Flexbox 2 draft) with `flex_line_count`
- `text_align` (`-webkit-*` legacy values)
- `float` and `clear`
- `contain` (layout, paint)
- `overflow` with `scrollbar_width`
- `direction` (LTR/RTL)
- `aspect_ratio`
- `item_is_table`, `item_is_replaced` and `item_is_compressible_replaced`

Grid properties:

```zig
const T = taffy.TrackSizingFunction;
.{
    .display = .grid,
    // [side] 200px [main] repeat(auto-fill, minmax(100px, 1fr)) [end]
    .grid_template_columns = &.{
        .{ .single = T.px(200) },
        .{ .repeat = .{ .count = .auto_fill, .tracks = &.{T.minmax(.px(100), .fr(1))} } },
    },
    .grid_template_column_names = &.{ &.{"side"}, &.{"main"}, &.{"end"} }, // one group per line, or &.{}
    .grid_auto_rows = &.{T.auto},
    .grid_auto_flow = .row_dense,
    .gap = .{ .width = .px(8), .height = .px(8) },
    .grid_template_areas = .{ .areas = &.{.{ .name = "head", .row_start = 1, .row_end = 2, .column_start = 1, .column_end = 3 }}, .row_count = 1, .column_count = 2 },
}
// on an item:
.{ .grid_column = .{ .start = .{ .named_line = .{ .name = "main" } }, .end = .{ .span = 2 } } }
```

`TrackSizingFunction` has `.px`, `.percent`, `.fr`, `.minmax`, `.fitContentPx`,
`.fitContentPercent`, `.auto`, `.min_content` and `.max_content`. `GridPlacement` is `.auto`,
`.{ .line = n }`, `.{ .span = n }`, `.{ .named_line = .{ .name, .index } }` or
`.{ .named_span = .{ .name, .count } }`. `repeat()` takes its own `line_names`
(`tracks.len + 1` groups, or empty). Strings are borrowed: they must outlive the layout.

After layout, `tree.detailedGridInfo(node)` returns the grid's `DetailedGridInfo`: track
positions and sizes, line names, each item's resolved area, and `gridTemplateRows` /
`gridTemplateColumns`, which give the resolved track-list strings (`[a] 10px 20px`).

### Driving layout over your own tree

`taffy.computeRootLayout(tree, root, available_space)` and `taffy.roundLayout(tree, root)`
take a pointer to any type that has these methods:

| Method | Purpose |
|---|---|
| `allocator() Allocator` | Scratch memory, and the memory for cache entries and out-of-flow lists |
| `childCount(node) usize`, `childId(node, i) NodeId` | Children in document order (`NodeId = u64`) |
| `getStyle(node) *const Style` | The computed style |
| `setUnroundedLayout(node, *const Layout)` | Layout output |
| `computeChildLayout(node, LayoutInput) !LayoutOutput` | Usually `taffy.computeChildLayoutDefault(self, node, inputs, null)` |
| `computeLeafLayout(node, LayoutInput) !LayoutOutput` | Childless nodes: call your measure through `taffy.computeLeafLayout` |
| `cacheGet(node, *const LayoutInput) !?LayoutOutput`, `cacheStore(node, *const LayoutInput, *const LayoutOutput) !void`, `cacheClear(node)` | Back these with a `taffy.Cache` per node |
| `clearHoistedChildren(node)`, `addHoistedChildren(node, []const NodeId) !void` | Absolutely positioned descendants whose containing block is `node` |
| `getUnroundedLayout(node) Layout`, `setFinalLayout(node, *const Layout)`, `hoistedChildCount(node)`, `hoistedChildId(node, i)` | Rounding, and hidden (`display: none`) subtrees |
| optional `computeBlockChildLayout(node, inputs, ?*compute.block.BlockContext)` | Forward to `computeChildLayoutDefault(self, node, inputs, ctx)` so that nested blocks share their block formatting context (floats, margin collapsing) |
| optional `resolveCalcValue(handle, basis) f32` | `calc()` values |
| optional `setDetailedGridInfo(node, DetailedGridInfo)`, `getDetailedGridInfo(node) ?*const DetailedGridInfo` | Keep each grid container's track info. The tree owns it: deinit the old value on set and all values on teardown. Without these, absolutely positioned children of a grid ignore `grid-row`/`grid-column` |

`TaffyTree.View` in `src/taffy_tree.zig` is a complete implementation in about 80 lines.

Ownership rule: a `LayoutOutput` may own a list of out-of-flow candidates. Whoever holds a
`LayoutOutput` calls `deinit(gpa)` on it. `Cache.get` returns a copy, and `Cache.store`
copies. Clear a node's `Cache` (`cache.clear(gpa)`) and its ancestors' caches when its style or
content changes. Taffy calls this `mark_dirty`.

The individual algorithms are public too, in `taffy.compute`:

- `block.computeBlockLayout`
- `flexbox.computeFlexboxLayout`
- `grid.computeGridLayout`
- `leaf.computeLeafLayout`
- `oof.computeOofLayout`
- `computeHiddenLayout`
- `computeCachedLayout`

## Scope

| Taffy 0.15 | This port |
|---|---|
| Block layout: margin collapsing, floats, clearance, BFC roots, `text-align`, `justify-self`, `align-content`, tables/replaced flags | Ported |
| Flexbox, including `flex-wrap: balance`, RTL, baselines, scroll gutters, `content` and sizing-keyword `flex-basis` | Ported |
| Absolute/fixed positioning: candidates bubble to the containing block, static positions, hoisted children | Ported |
| Leaf/measure functions, `aspect-ratio`, `box-sizing`, `min`/`max`/`fit-content`/`stretch` sizes | Ported |
| Layout cache (1 final + 9 measure slots, second-chance replacement, cache modes) | Ported |
| Rounding, scrollable overflow (`scroll_width`/`scroll_height`), `contain` | Ported |
| `calc()` | Ported as the resolver hook; parsing is the caller's job, as in Taffy |
| CSS grid: track sizing (intrinsic, flexible, `fit-content`, percentages with re-resolution), `repeat()` with `auto-fill`/`auto-fit` (collapsed tracks), named lines, `grid-template-areas` (implicit `-start`/`-end` lines), auto-placement (sparse and dense), spans, implicit tracks, `grid-auto-rows`/`-columns` cycling, content and self alignment, baselines, RTL, absolutely positioned items placed by grid lines | Ported |
| Detailed grid info (`detailed_layout_info`: track sizes, line names, item areas, the resolved `grid-template-*` strings) | Ported |
| Subgrid, masonry | Not in Taffy 0.15, so not here |
| `TaffyTree` editing (remove, replace, set_children, …), `print_tree`, CSS-string `FromStr` parsers (including `grid-template-areas` strings) | Not ported. The tree is a test helper; the host has its own tree, and the generator has a tiny CSS value parser |

## Conformance

`test/gen_fixtures.py` turns Taffy's XML fixtures into Zig data in `test/generated/` (9.3 MB;
`grid.zig` is 5 MB because several fixtures have `repeat()`s of hundreds of tracks).
It mirrors `build_style` in Taffy's `tests/xml.rs`. `test/fixtures.zig` then runs each fixture
the way `tests/xml.rs` does:

- an owned tree;
- the Ahem text measure from `tests/common`, with its baselines;
- `use-rounding` honoured;
- location, size and (where recorded) scroll size compared with a tolerance of 0.1;
- on grid containers, the resolved `grid-template-rows`/`-columns` track lists (Taffy's
  `detailed_layout_info` check): line names exactly, track sizes within 0.1. The generator
  run-length encodes repeated tokens (`0px*10000`) to keep the data small.

| Suite | Fixtures | Pass | Fail | Skipped |
|---|---|---|---|---|
| block | 1124 | **1124** | 0 | 0 |
| flex | 2760 | **2760** | 0 | 0 |
| blockflex | 52 | **52** | 0 | 0 |
| leaf | 60 | **60** | 0 | 0 |
| contain | 32 | **32** | 0 | 0 |
| float | 192 | **192** | 0 | 0 |
| grid | 2368 | **2368** | 0 | 0 |
| gridflex | 44 | **44** | 0 | 0 |
| blockgrid | 56 | **56** | 0 | 0 |
| **total** | 4688 | **4688** | 0 | 0 |

Absolute positioning has no separate group; it is covered inside these suites. The test asserts
these counts as minimums. It also uses `std.testing.allocator`, so a leak fails the suite.
Taffy's XML driver gives every fixture `grid-template-areas: none`, so areas are covered by a
unit test in `src/compute/grid.zig` instead (areas, implicit area lines, dense placement and an
absolutely positioned item placed by area names). Two deliberate breakages, one to `fr` sizing
and one to the track-list output, each failed hundreds of grid fixtures, which confirms that
the suites exercise the grid code.

## Performance

`zig build bench` builds the tree shapes of Taffy's `benches/benches/flexbox.rs` and
`grid.rs`, using the same styles and the same tree builders. It uses Zig's PRNG instead of
ChaCha8, so the random trees are similar, not identical. It also builds 10k-row lists and a
10k-card dashboard grid. Every sample marks all nodes
dirty and times one full `computeLayout` with rounding, as Taffy's `bench_layout` does.

Numbers are medians of 15 samples, ReleaseFast, on an AMD Ryzen AI 9 HX 370. The Taffy
column is the latest published Taffy numbers (`benches/results-2023-02-08.md`: Taffy 0.3 on an
Apple M1 Pro). This environment has no Rust toolchain, so current Taffy main was not measured
on the same machine. Take the comparison as an order-of-magnitude check only.

| Benchmark | Nodes | Zig port | Taffy 0.3 (M1 Pro, published) |
|---|---|---|---|
| yoga "huge nested" (10k, branching 10) | 9,111 | 3.25 ms | 4.35 ms |
| wide tree, random sizes (2-level, 10k) | 10,000 | 6.42 ms | 8.34 ms |
| absolutely positioned leaves (10k) | 10,001 | 3.89 ms | n/a |
| deep tree, random size (4000, 12-level) | 3,071 | 1.65 ms | 1.74 ms |
| deep tree, random size (10k, 14-level) | 8,191 | 4.33 ms | 4.44 ms |
| deep tree, auto size (4000, 12-level) | 3,071 | 4.47 ms | n/a |
| deep tree, auto size (10k, 14-level) | 8,191 | 11.89 ms | n/a |
| super deep (100 levels × 3) | 301 | 0.38 ms | 0.47 ms (1000-level) |
| list: flex column, 10k rows | 10,001 | 3.11 ms | n/a |
| list: block, 10k rows | 10,001 | 3.14 ms | n/a |
| list: flex column, 10k rows, 1 row dirty | 10,001 | 1.88 ms | n/a |
| list: block, 10k rows, 1 row dirty | 10,001 | 2.08 ms | n/a |
| grid/wide 31×31 | 962 | 0.52 ms | 0.49 ms |
| grid/wide 100×100 | 10,001 | 7.30 ms | 7.07 ms |
| grid/wide 316×316 | 99,857 | 95.3 ms | 104.5 ms |
| grid/deep 2×2, 5 levels | 1,365 | 2.10 ms | 1.66 ms |
| grid/deep 3×3, 4 levels | 7,381 | 11.4 ms | 8.19 ms |
| grid/deep 2×2, 7 levels | 21,845 | 41.0 ms | 32.7 ms |
| grid/superdeep 1×1, 100 levels | 101 | 0.28 ms | 0.17 ms |
| grid/superdeep 1×1, 1000 levels | 1,001 | 3.74 ms | 2.02 ms |
| dashboard grid, 10k cards | 30,001 | 44.2 ms | n/a |
| dashboard grid, 10k cards, 1 card dirty | 30,001 | 11.8 ms | n/a |
| dashboard grid, 10k cards, `row dense` | 30,001 | 113.5 ms | n/a |
| dashboard grid, 10k cards, `row dense`, 1 card dirty | 30,001 | 86.2 ms | n/a |

The grid wide/deep trees use random tracks (`auto`, `min-content`, `max-content`, `1fr`,
`minmax(0, 1fr)`, `40px`, `30%`) with 20×20 leaves and 12000px available space; superdeep uses
max-content, as in Taffy. The grid rows were measured in a later session than the flex rows,
on the same machine under some background load, so they may be a few percent high. The
dashboard is 12 columns of `minmax(0, 1fr)`, 1600px wide, 8px gaps and auto rows. Its 10k
cards are flex columns (header + body) spanning 1–4 columns and 1–2 rows.

**Dense placement is quadratic.** With `grid-auto-flow: dense`, the spec and Taffy restart the
search at the start of the grid for every auto-placed item. That accounts for about 70 ms of the
dense dashboard, and it is paid on every relayout of the container, even when only one card
changed. Use sparse flow for big grids.

A list relayout after one row changes still lays out the container, which positions all 10k
rows, but each row is a cache hit. That costs about 60% of a full layout.

## Divergences from Taffy

- **Grid styles**: `grid-template-areas` is a pre-parsed `GridTemplateAreas` (named
  rectangles plus row and column counts), not a string. Line names are separate
  `grid_template_{row,column}_names` arrays with one group per line; Taffy keeps them inside
  its track lists. An empty names array means "no names between tracks". Names inside
  `repeat()` still count; Taffy's parser always emits every group.
- **Detailed grid info**: Taffy stores it in the tree behind the `detailed_layout_info` feature.
  Here the tree stores it through the optional `setDetailedGridInfo`/`getDetailedGridInfo`
  methods. It is always computed, and the tree owns and frees it.
- **Types**: Taffy's three length types are one `Length`. `Style` is one concrete struct
  instead of the style traits. Lengths are tagged values, not Taffy's pointer-tagged
  `CompactLength`; `calc` is a `usize` handle.
- **Tree interface**: duck-typed `anytype` instead of traits. The block formatting context goes
  through the optional `computeBlockChildLayout` method; Taffy uses a trait method with an
  `Option<&mut BlockContext>`.
- **Memory**: out-of-flow candidate lists and float contexts use the tree's allocator. The
  caller must deinit `LayoutOutput`s it holds; Rust drops them.
- **Not ported**: Taffy's debug-only `cache_mode_change_evictions` assertion and `print_tree`.
- **Test driver**: the fixture runner compares nodes in pre-order and stops at the first
  mismatch in a fixture. Taffy compares whole trees; the pass/fail outcome is the same.
