# Our Blitz patches

The desktop host builds Blitz (`blitz-dom`, `blitz-html`, `blitz-paint`, `blitz-traits`, `accesskit_xplat`) from the
git rev pinned in `platforms/desktop/host/Cargo.toml` **with these patches applied**. Nothing is
vendored: `scripts/desktop.sh blitz` (run by `host`, so by `test` and every `ui` run) checks out
that rev in `.tmp/desktop/blitz-src` (from cargo's git database when it has it, else from GitHub),
applies `series` in order with `git apply`, and stamps the checkout with the rev and a hash of the
patches; the host's `[patch."https://github.com/DioxusLabs/blitz"]` section points at it.

Each patch is one commit, written to be sent upstream as one PR (format `git format-patch`; the
author line is a placeholder). None is upstream yet; no upstream issue or PR exists for any of
them (we open none: the user decides). **Upstream versions they apply to:** Blitz `main` at
`6636442d30ebe29289ebfbb8a3bf53ddfd640a0e` (2026-11-20, `0.3.0-beta.4`). Checked there:
`cargo check` of `blitz-dom`, `blitz-shell`, `dioxus-native-dom`, `blitz-vibey-script` with no new
warnings (0001–0005), `cargo test -p blitz-dom` (137 passed, with all eight; with 0009 see M5 in `docs/gpu/blitz-design.md` 12), and the host's suites. 0015–0018 (performance pass, `docs/gpu/blitz-design.md` 12 "Perf pass"):
`cargo test -p blitz-dom --no-default-features --features svg,woff,accessibility` 130 passed and
the same 2 failed as without them (they need system fonts), `cargo check` with `writing-mode` and
`resolve-stats` with no new warnings, and the host's suites with `perf.rs`
(`incremental_matches_fresh`: incremental resolves equal resolves from scratch).

To change a patch: make the change on a branch of `.tmp/desktop/blitz-dev` (a clone at the rev
with the series as commits), then `git format-patch --zero-commit --no-signature -o
platforms/desktop/patches/blitz <rev>..HEAD` and keep `series` in order. To move to a newer rev:
change the rev in `Cargo.toml` (all five crates), run `scripts/desktop.sh blitz`; a patch that no
longer applies is rebased on the branch, one that went upstream is deleted from `series` with its
note below. When `series` is empty, delete the `[patch]` section.

| # | Patch | Size | What / why | Drop when |
|---|---|---|---|---|
| 0001 | `Dispatch-a-cancelable-submit-event-before-submitting` | +47 −7, 6 files | `DomEventData::Submit` (bubbles, cancelable, carries the submitter). A submit button's activation and implicit submission (Enter in a form's only text field) queue it at the form; the form is submitted (navigation) as its default action. Before, Blitz navigated with no event, so an app could not handle a submit. Also maps it in `dioxus-native-dom`. | upstream has a `submit` event; then the router keeps its `Submit` arm only |
| 0002 | `Dispatch-change-events-for-checkboxes-radio-buttons` | +87 −43, 7 files | `DomEventData::Change` (bubbles): after `input` when a checkbox toggles or a radio becomes checked; for a text field on commit (blur, Enter) when its value differs from the one it had when it got the focus, before `blur` / the implicit `submit`, as browsers. `blitz-vibey-script` stops synthesising `change` (it would double). | upstream has `change` |
| 0003 | `Move-the-focus-on-pointerdown-not-in-the-click-s-def` | +28 −6, 1 file | The focus moves in `pointerdown`'s default action (nearest focusable ancestor, else cleared), as browsers on mousedown, not in the click's default action; a prevented pointerdown keeps it. So a field's `change`/`blur` come before a button's `click`/`submit`. A click on a label focuses its control when focusable (a text field). | upstream moves focus on pointerdown |
| 0004 | `Paint-the-placeholder-of-empty-text-inputs` | +42, 3 files | A text input or textarea with a `placeholder` and no text (no preedit either) paints it: laid out once in `create_text_editor` at scale 1 with the input's font, painted scaled in the text colour at 54% opacity (Firefox's `::placeholder`). One line; no `::placeholder` styles. | upstream paints placeholders |
| 0005 | `blitz-shell-enable-IME-with-the-cursor-area-capabili` | +8 −1, 1 file | `BlitzShellProvider::set_ime_enabled` enables IME with the cursor-area capability and an initial area; with no capabilities winit (Wayland text-input) drops every later cursor-area update, so the candidate window sits at the window's corner. **Not used by our host** (we have our own shell, `shell.rs`, which does the same); kept for upstream. | upstream fixes it (our host is unaffected either way) |
| 0006 | `getBoundingClientRect-leave-out-the-element-s-own-sc` | +6 −3, 1 file | `get_client_bounding_rect` subtracted the element's **own** scroll offset (it positions the element's contents, not its box): a list scrolled by 500 px reported its rect 500 px up. Found by the harness (`tests/desktop/m3/scroll.txt`). | upstream fixed |
| 0007 | `Treat-an-element-with-a-disabled-attribute-as-not-fo` | +2 −1, 1 file | `flush_is_focussable` parsed `disabled` as a bool, so `disabled=""` (the usual form) left an input focusable and Tab went to it. Present means disabled. Found by `tabbing.txt`. | upstream fixed |
| 0008 | `Hit-testing-a-point-outside-an-overflow-clip-does-no` | +14 −10, 1 file | Hit testing descended into the in-flow children of an `overflow` clip outside its padding box, so a click above a scrolled list hit the rows scrolled out of view there (in a real window too). The clip that line boxes already had now applies to in-flow children (out-of-flow ones keep their hit tests). Found by `scroll.txt`. | upstream fixed |
| 0009 | `Activate-buttons-checkboxes-and-radio-buttons-from-t` | +65 −4, 3 files | Keyboard activation (M5): Enter on keydown clicks a focused button (`button`, `input type=button|submit|reset|image`), Space on keyup clicks a button, checkbox or radio button whose Space keydown was on it (no Ctrl/Alt/Meta), through the click's default action (submit, toggle). Before, a focused button ignored Enter and Space, so keyboard users could not press one. Found by `tests/desktop/m5/ui-menu.txt` (Enter on the menu button) and `ui-dialog.txt`. | upstream activates controls from the keyboard |
| 0010 | `Map-more-ARIA-states-and-roles-to-AccessKit` | +71 −1, 1 file | Accessibility (M6): `aria-checked`/`aria-pressed` (toggled), `aria-valuenow`/`-valuemin`/`-valuemax`/`-valuetext`, `aria-sort`, `aria-modal`, `aria-activedescendant` (the first element with that id), and the roles `table`, `cell`, `switch`, `searchbox`, `separator`. Before, none was read, so ARIA widgets (`packages/ui`: select, slider, dialog, table) had no state for assistive technologies. | upstream maps them |
| 0011 | `Expose-native-control-state-actions-and-bounds-in-th` | +63 −1, 1 file | A checkbox's/radio's checkedness (toggled), a text field's value, `disabled` on form controls; the actions Focus (focusable nodes), Click (buttons, checkboxes, radios, switches, links, menu items, options, tabs, tree items, summary, colour wells) and Increment/Decrement (sliders, spin buttons, scroll bars); every element's border box as bounds (physical px from the window's corner). Before, an assistive technology could not press a button or see a checked box. | upstream exposes them |
| 0012 | `Name-elements-from-their-content-label-title-or-plac` | +79 −1, 1 file | Accessible names (accname, common cases): a button input's `value`, a form control's `<label>` (`for` or around it), the text of the name-from-content roles, else `title`, else `placeholder`; `aria-label`/`aria-labelledby` still win. accesskit_consumer names a node from labelled-by nodes only when they have the Label role, and Blitz labels with text runs, so buttons, links, options, cells were unnamed. The document node gets the Document role (the tree had two windows). | upstream names elements |
| 0013 | `Give-text-runs-their-character-lengths` | +10 −1, 1 file | Text runs carry `character_lengths`. Without them the first AT-SPI `GetText` (any screen reader) panicked in accesskit_consumer on the adapter's thread, which aborts the app (`panic = "abort"`). Found by `tests/desktop/a11y`. | upstream fixed |
| 0014 | `Give-text-fields-a-text-run-with-their-text-and-sele` | +33 −1, 1 file | A text input or textarea gets a text run child with the editor's text (id: the field's with bit 62 set) and the field the editor's selection, so AccessKit offers Text and EditableText (AT-SPI) for it; before, what was typed could not be read. | upstream represents editor text |
| 0015 | `Count-the-nodes-a-resolve-visits-feature-resolve-sta` | +46, 5 files | Performance pass (D1): with the new `resolve-stats` feature, `BaseDocument::resolve_stats()` gives how many nodes the last resolve visited in box construction, laid out (layout cache misses in `PerformLayout`) and rounded. The host enables it for its counter tests (`perf.rs`: counts, not times, so CI does not depend on the machine). | upstream has resolve counters, or the host's tests time instead |
| 0016 | `Skip-subtrees-with-no-construction-damage-in-resolve` | +13 −2, 1 file | `resolve_layout_children` recursed into every node on each resolve (1.8 ms with no change at 10,000 flex rows, 50,000 nodes). `propagate_damage_flags` stores the union of a subtree's damage on its element, so an element with no construction damage is skipped with its subtree. Anonymous boxes and the document node (which the propagation does not reach) are still visited. | upstream skips clean subtrees in construction |
| 0017 | `Round-only-the-layout-that-changed` | +138 −3, 5 files | `taffy::round_layout` visited every box after each layout pass (10 ms with no change at 10,000 rows, as long after a change of one row). A Blitz copy of it (`layout/round.rs`, non-`writing-mode` build) skips a subtree whose root's layout did not change since its last rounding (`LayoutData::layout_changed`: set when its algorithm runs in `PerformLayout`, by `set_unrounded_layout` with a new value and by `unrounded_layout_mut`) and whose parent did not move (`LayoutData::rounded_parent_pos`). Visited boxes round exactly as Taffy's. | upstream rounds incrementally (or Taffy gets a skip hook) |
| 0018 | `Keep-the-rounded-layout-of-subtrees-moved-by-whole-p` | +10 −3, 1 file | On top of 0017: a subtree whose parent moved by whole pixels in both axes keeps its rounded layout too (rounding commutes with an integral shift; the shifted f32 sums may differ by ulps, which only matters for an edge within an ulp of a half pixel). Inserting a 20 px row in 10,000 rows in 100 groups rounds 156 boxes instead of 15,105. A fractional shift still rounds again. | with 0017; drop alone if upstream wants bit-exact rounding of shifted subtrees |

Not patched (see `docs/gpu/blitz-design.md` 12, M3):

- **`accent-color`**: Stylo ships `accent-color` for Gecko only (`longhands.toml`: `engine = "gecko"`),
  so Blitz cannot read it; the fix is in Stylo (enable it for Servo), then `blitz-paint`'s checkbox
  (which paints with `color` today, with a TODO for this). Until then: give checkboxes and radios a
  `color` (Tailwind: `text-primary` next to `accent-primary`).
- **Fixed boxes inside a z-indexed fixed box** (M5): Blitz hoists a `position: fixed` box into the
  stacking context of its containing block (the viewport, so the root's), not of its nearest
  ancestor stacking context. A `position: fixed; z-index: 20` layer with a fixed backdrop (z-index
  10) inside is then hit (and painted) as one unit above the backdrop: a click on the backdrop hits
  the layer. Not a small patch (paint-tree ownership of out-of-flow boxes, `layout/paint_tree.rs`);
  `packages/ui` avoids the shape (the dialog's backdrop and box are siblings, no wrapping layer).
- **A transformed fixed box** (M5): a `position: fixed; top: 50%; left: 50%; transform:
  translate(-50%, -50%)` dialog paints centred, but hit testing finds its buttons elsewhere (a
  click on the painted OK button hit the backdrop). Not investigated further; `packages/ui`
  centres the dialog by its width (`--ui-dialog-width`) instead.
- **Resolve costs left after 0016–0018** (performance pass): a change still costs one pass over
  the children of every element on its path (Taffy's block, flex or grid algorithm over their
  cached layouts, the style traversal, damage propagation, construction, transforms, the paint
  tree): about 2 ms for a change in a list of 10,000 siblings. Construction damage
  (`CONSTRUCT_BOX`) propagates to every ancestor (`propagate_damage_flags` forwards all bits), so
  each ancestor collects its layout children again, and one with anonymous blocks (inline content
  beside blocks) deallocates and rebuilds them, with their inline layouts. A table cell's content
  change rebuilds and lays out the whole table (30 ms at 10,000 rows of 3 cells). The
  `writing-mode` build rounds every box (`physicalise_and_round_layout`; 0017 does the default
  build). Each is a larger upstream change than these patches.
- **Clicks on disabled controls**: Blitz dispatches `click` to a disabled button (it only skips the
  default action); browsers dispatch none. Our router drops them (`router.rs`); a small upstream fix.
