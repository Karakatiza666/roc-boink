# taffy (Zig)

A Zig 0.17 port of [Taffy](https://github.com/DioxusLabs/taffy) 0.15.0 (main branch), the
CSS layout engine. It covers block layout, flexbox and absolute positioning. Block layout
includes margin collapsing, floats, clearance and `text-align`/`justify-self`. The port also
has measure functions, Taffy's layout cache and rounding. CSS grid is milestone M4.

- Idiomatic Zig. The caller provides the allocator, and nothing is global. Errors are only
  `error.OutOfMemory`.
- Low-level interface: layout runs over **your own retained tree** through a duck-typed
  layout-tree interface, the equivalent of Taffy's `LayoutPartialTree` and its companion
  traits.
- Convenience API: `TaffyTree(Context)` is an owned tree for tests and simple callers.
- Conformance: all 4,180 generated block, flexbox, absolute-positioning, leaf, `contain` and
  float fixtures from Taffy's `tests/xml` pass (see [Conformance](#conformance)).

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

`TaffyTree.View` in `src/taffy_tree.zig` is a complete implementation in about 70 lines.

Ownership rule: a `LayoutOutput` may own a list of out-of-flow candidates. Whoever holds a
`LayoutOutput` calls `deinit(gpa)` on it. `Cache.get` returns a copy, and `Cache.store`
copies. Clear a node's `Cache` (`cache.clear(gpa)`) and its ancestors' caches when its style or
content changes. Taffy calls this `mark_dirty`.

The individual algorithms are public too, in `taffy.compute`:

- `block.computeBlockLayout`
- `flexbox.computeFlexboxLayout`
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
| CSS grid | **M4.** The structure is ready: `Display.grid` exists, the dispatcher has its arm, and `Style` has room for the grid fields |
| `TaffyTree` editing (remove, replace, set_children, …), `print_tree`, detailed grid info, CSS-string `FromStr` parsers | Not ported. The tree is a test helper; the host has its own tree, and the generator has a tiny CSS value parser |

## Conformance

`test/gen_fixtures.py` turns Taffy's XML fixtures into Zig data in `test/generated/` (4.2 MB).
It mirrors `build_style` in Taffy's `tests/xml.rs`. `test/fixtures.zig` then runs each fixture
the way `tests/xml.rs` does:

- an owned tree;
- the Ahem text measure from `tests/common`, with its baselines;
- `use-rounding` honoured;
- location, size and (where recorded) scroll size compared with a tolerance of 0.1.

| Suite | Fixtures | Generated | Pass | Fail | Skipped (need grid, M4) |
|---|---|---|---|---|---|
| block | 1124 | 1116 | **1116** | 0 | 8 |
| flex | 2760 | 2736 | **2736** | 0 | 24 |
| blockflex | 52 | 52 | **52** | 0 | 0 |
| leaf | 60 | 60 | **60** | 0 | 0 |
| contain | 32 | 32 | **32** | 0 | 0 |
| float | 192 | 184 | **184** | 0 | 8 |
| **total** | 4220 | 4180 | **4180** | 0 | 40 |

Absolute positioning has no separate group; it is covered inside these suites. Taffy's grid,
gridflex and blockgrid suites (2,468 fixtures) wait for M4. The test asserts these counts as
minimums. It also uses `std.testing.allocator`, so a leak fails the suite.

## Performance

`zig build bench` builds the tree shapes of Taffy's `benches/benches/flexbox.rs`, using the
same styles and the same tree builders. It uses Zig's PRNG instead of ChaCha8, so the random
trees are similar, not identical. It also builds 10k-row lists. Every sample marks all nodes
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

A list relayout after one row changes still lays out the container, which positions all 10k
rows, but each row is a cache hit. That costs about 60% of a full layout.

## Divergences from Taffy

- **Grid** (M4): `display: grid` lays out as `flow-root` (block) for now.
- **Types**: Taffy's three length types are one `Length`. `Style` is one concrete struct
  instead of the style traits. Lengths are tagged values, not Taffy's pointer-tagged
  `CompactLength`; `calc` is a `usize` handle.
- **Tree interface**: duck-typed `anytype` instead of traits. The block formatting context goes
  through the optional `computeBlockChildLayout` method; Taffy uses a trait method with an
  `Option<&mut BlockContext>`.
- **Memory**: out-of-flow candidate lists and float contexts use the tree's allocator. The
  caller must deinit `LayoutOutput`s it holds; Rust drops them.
- **Not ported**: Taffy's debug-only `cache_mode_change_evictions` assertion, `print_tree` and
  `detailed_layout_info`.
- **Test driver**: the fixture runner compares nodes in pre-order and stops at the first
  mismatch in a fixture. Taffy compares whole trees; the pass/fail outcome is the same.
