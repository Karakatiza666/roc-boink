# Our Blitz patches

The desktop host builds Blitz (`blitz-dom`, `blitz-html`, `blitz-paint`, `blitz-traits`, `accesskit_xplat`) from the
git rev pinned in `platforms/blitz/host/Cargo.toml` **with these patches applied**. Nothing is
vendored: `scripts/blitz.sh sources` (run by `host`, so by `test` and every `ui` run) checks out
that rev in `.tmp/blitz/blitz-src` (from cargo's git database when it has it, else from GitHub),
applies `series` in order with `git apply`, and stamps the checkout with the rev and a hash of the
patches; the host's `[patch."https://github.com/DioxusLabs/blitz"]` section points at it.

**What we patch** (the user, 2026-11-23): only actual bugs (Blitz does something the specs, HTML or CSS, say it must not, or crashes) and missing features (something the specs define that Blitz does not do yet). Where Blitz made a choice of its own, or browsers differ among themselves, we accept Blitz's choice and do not patch it to our preference. Patches made before this rule stay.

**These patches are carried here, not sent upstream** (decided by the user on 2026-11-22). We
open no upstream issue or PR for them; this README documents each one so that it can be carried
through Blitz updates. Each patch is still one self-contained commit (format `git format-patch`;
the author line is a placeholder): a rebase then handles one change at a time, and a patch can be
dropped alone when upstream gets the same fix. **Upstream versions they apply to:** Blitz `main` at
`6636442d30ebe29289ebfbb8a3bf53ddfd640a0e` (2026-11-20, `0.3.0-beta.4`). Checked there:
`cargo check` of `blitz-dom`, `blitz-shell`, `dioxus-native-dom`, `blitz-vibey-script` with no new
warnings (0001–0005), `cargo test -p blitz-dom` (137 passed, with all eight; with 0009 see M5 in `docs/gpu/blitz-design.md` 12), and the host's suites. 0015–0018 (performance pass, `docs/gpu/blitz-design.md` 12 "Perf pass"):
`cargo test -p blitz-dom --no-default-features --features svg,woff,accessibility` 130 passed and
the same 2 failed as without them (they need system fonts), `cargo check` with `writing-mode` and
`resolve-stats` with no new warnings, and the host's suites with `perf.rs`
(`incremental_matches_fresh`: incremental resolves equal resolves from scratch). 0019–0022
(desktop work queue Q1 and Q2, `docs/gpu/blitz-design.md` 12): `cargo test -p blitz-tests --test
all` 400 passed and the same 2 failed as without them (`inline_svg_restyle`), with the 15 new
tests (each fails without its patch); `cargo test -p blitz-dom --no-default-features --features
svg,woff,accessibility` 130 passed, the same 2 failed; `cargo check` of `blitz-dom` (with
`writing-mode,resolve-stats`), `blitz-paint`, `blitz-shell`, `dioxus-native-dom`,
`blitz-vibey-script` with no new warnings. 0023–0024 (desktop work queue Q2d and Q3,
`docs/gpu/blitz-design.md` 12): `cargo test -p blitz-tests --test all` 411 passed and the same 2
failed (`inline_svg_restyle`), with the 11 new tests; `cargo test -p blitz-dom
--no-default-features --features svg,woff,accessibility` 131 passed and the same 1 failed as
without them (`hover_styles_apply_and_clear`; these counts are with the `fontique` line below);
`cargo check` of the same crates with no new warnings (`blitz-paint`'s unused `Intrinsic` under
`blitz-shell` is upstream's). 0025–0027 (desktop work queue Q2b and Q2c,
`docs/gpu/blitz-design.md` 12): `cargo test -p blitz-tests --test all` 424 passed and the same 2
failed (`inline_svg_restyle`), with the 13 new tests of `clip_chain`; `cargo test -p blitz-dom
--no-default-features --features svg,woff,accessibility` 131 passed and the same 1 failed;
`cargo test -p blitz-paint` 12 passed; `cargo check` of `blitz-dom` (with
`writing-mode,resolve-stats`), `blitz-paint`, `blitz-shell`, `dioxus-native-dom`,
`blitz-vibey-script` with no new warnings. 0028–0032 (desktop work queue Q2e, Q2f, Q2h, Q3a,
Q3b, `docs/gpu/blitz-design.md` 12): `cargo test -p blitz-tests --test all` 445 passed and the
same 2 failed (`inline_svg_restyle`), with the 21 new tests; `cargo test -p blitz-dom
--no-default-features --features svg,woff,accessibility` 131 passed and the same 1 failed;
`cargo test -p blitz-paint` 12 passed; `cargo check` of the same crates with no new warnings.
0033 (desktop work queue Q4, `docs/gpu/blitz-design.md` 12) needs Stylo's `accent-color` for
Servo (`../stylo/README.md`); in the dev checkout pass `--config
'patch.crates-io.stylo.path="<repo>/.tmp/blitz/stylo-src/stylo"'` to cargo (`scripts/blitz.sh
blitz` makes that source): `cargo test -p blitz-tests --test all` 451 passed and the same 2
failed (`inline_svg_restyle`), with the 6 new tests; `cargo test -p blitz-dom
--no-default-features --features svg,woff,accessibility` 131 passed and the same 1 failed;
`cargo test -p blitz-paint` 12 passed; `cargo check` of the same crates with no new warnings.
0034 (desktop work queue Q4a, `docs/gpu/blitz-design.md` 12), the same way: `cargo test -p
blitz-tests --test all` 455 passed and the same 2 failed (`inline_svg_restyle`), with the 4 new
tests of `accent_color` (2 fail without 0034); `cargo test -p blitz-dom --no-default-features
--features svg,woff,accessibility` 131 passed and the same 1 failed; `cargo test -p
blitz-paint` 12 passed; `cargo check` of the same crates with no new warnings.
0035–0037 (desktop work queue Q8, `docs/gpu/blitz-design.md` 12) need the Stylo series 0002 and
0003 and `stylo_atoms` 0001 (`../stylo/README.md`, `../stylo_atoms/README.md`); in the dev
checkout also pass `--config 'patch.crates-io.stylo_atoms.path="<repo>/.tmp/blitz/stylo-src/stylo_atoms"'`:
`cargo test -p blitz-tests --test all` 470 passed and the same 2 failed (`inline_svg_restyle`),
with the 15 new tests of `reduced_motion`, `starting_style` and `animation_events`; `cargo
test -p blitz-dom --no-default-features --features svg,woff,accessibility` 131 passed and the
same 1 failed; `cargo test -p blitz-paint` 12 passed; `cargo check` of `blitz-dom` (with
`writing-mode,resolve-stats`), `blitz-paint`, `blitz-shell`, `dioxus-native-dom`,
`blitz-vibey-script` with no warnings.
0038 (desktop work queue Q4b, `docs/gpu/blitz-design.md` 12), with the Stylo series to 0006 and
`stylo_atoms` patched in: `cargo test -p blitz-tests --test all` 475 passed and the same 2
failed (`inline_svg_restyle`), with the 5 new tests of `accent_color` (4 fail without 0038);
`cargo test -p blitz-dom --no-default-features --features svg,woff,accessibility` 131 passed
and the same 1 failed; `cargo test -p blitz-paint` 12 passed; `cargo check` of the same crates
with no code warnings.
0039–0041 (desktop work queue Q5, `docs/gpu/blitz-design.md` 12), the same way and with the
`fontique` line: `cargo test -p blitz-tests --test all` 475 passed and the same 2 failed
(`inline_svg_restyle`); `cargo test -p blitz-dom --no-default-features --features
svg,woff,accessibility` 131 passed and the same 1 failed; `cargo test -p blitz-paint` 12 passed;
`cargo check` of `blitz-dom` (with `writing-mode,resolve-stats`), `blitz-paint`, `blitz-shell`,
`dioxus-native-dom`, `blitz-vibey-script` with no code warnings (cargo's manifest lint
"unused dependency `thread_local`" of `blitz-dom` is upstream's). Their tests are the host's
(`perf.rs`: `list_markers_follow_the_change`, `a11y_tree_follows_the_change`).
0042 (desktop work queue Q5a, `docs/gpu/blitz-design.md` 12), the same way: `cargo test -p
blitz-tests --test all` 475 passed and the same 2 failed (`inline_svg_restyle`); `cargo test -p
blitz-dom --no-default-features --features svg,woff,accessibility` 131 passed and the same 1
failed; `cargo test -p blitz-paint` 12 passed; `cargo check` of the same crates with no code
warnings (`thread_local` and `blitz-paint`'s unused `Intrinsic` are upstream's). Its tests are
the host's (`perf.rs`: `a11y_updates_match_the_whole_tree`, `a11y_updates_follow_the_change`).
0043–0044 and the amended 0042 (desktop work queue Q5c, `docs/gpu/blitz-design.md` 12), the
same way: `cargo test -p blitz-tests --test all` 475 passed and the same 2 failed
(`inline_svg_restyle`); `cargo test -p blitz-dom --no-default-features --features
svg,woff,accessibility` 131 passed and the same 1 failed; `cargo test -p blitz-paint` 12
passed; `cargo check` of `blitz-dom` (with `writing-mode,resolve-stats`), `blitz-paint`,
`blitz-shell`, `dioxus-native-dom`, `blitz-vibey-script` with no code warnings. Their tests
are the host's (`perf.rs`: `a11y_label_lookup_walks_no_document`,
`a11y_inline_box_beside_blocks_moves`, the label steps of `a11y_updates_match_the_whole_tree`).
0045–0047 (desktop work queue Q8e, Q8f and Q5d, `docs/gpu/blitz-design.md` 12), the same
way and with Stylo 0008: `cargo test -p blitz-tests --test all` 483 passed and the same 2
failed (`inline_svg_restyle`), with the 7 new tests of `animation_events` and
`inline_rects_dropped_nodes`; `cargo test -p blitz-dom --no-default-features --features
svg,woff,accessibility` 131 passed and the same 1 failed; `cargo test -p blitz-paint` 12
passed; `cargo check` of `blitz-dom` (with `writing-mode,resolve-stats`) with no code warnings.
0048–0050 (desktop work queue Q3g, `docs/gpu/blitz-design.md` 12), the same way: `cargo test
-p blitz-tests --test all` 499 passed and the same 2 failed (`inline_svg_restyle`), with the 16
new tests of `outset_ink`, `clip_path_hit` and `focus_rendered_inert`; `cargo test -p blitz-dom
--no-default-features --features svg,woff,accessibility` 131 passed and the same 1 failed;
`cargo test -p blitz-paint` 12 passed; `cargo check` of `blitz-dom` (with
`writing-mode,resolve-stats`), `blitz-paint`, `blitz-shell`, `dioxus-native-dom`,
`blitz-vibey-script` with no code warnings.
0051 (desktop work queue Q3h, `docs/gpu/blitz-design.md` 12), the same way: `cargo test -p
blitz-tests --test all` 507 passed and the same 2 failed (`inline_svg_restyle`), with the 8
new tests of `viewport_scrollbars`; `cargo test -p blitz-dom --no-default-features --features
svg,woff,accessibility` 131 passed and the same 1 failed (also with `scrollbars`);
`cargo test -p blitz-paint` 12 passed; `cargo check` of `blitz-dom` (with
`writing-mode,resolve-stats`), `blitz-paint` (with `scrollbars`), `blitz-shell`,
`dioxus-native-dom`, `blitz-vibey-script` with no code warnings.
0052 (step A4, `docs/ANIMATION_DESIGN.md` 8.3), the same way: `cargo test -p blitz-tests
--test all` 508 passed and the same 2 failed (`inline_svg_restyle`), with the new test
`get_animations_gives_the_end_time` (it fails with `end_time` 0, measured 2026-11-25).
0053 (desktop work queue Q3i, `docs/gpu/blitz-design.md` 12), the same way: `cargo test -p
blitz-tests --test all` 512 passed and the same 2 failed (`inline_svg_restyle`), with the 4 new
tests of `button_fit_content` (2 fail without 0053, measured 2026-11-26); `cargo test -p
blitz-dom --no-default-features --features svg,woff,accessibility` 131 passed and the same 1
failed; `cargo check` of `blitz-dom` (with `writing-mode,resolve-stats`) and `stylo_taffy`
(with `writing-mode`) with no code warnings.
0054 (BOINK_CONSOLIDATE SV1), the same way: `cargo test -p blitz-tests --test all` 525 passed
and the same 2 failed (`inline_svg_restyle`), with the 13 new tests of `inline_svg_css` (all 13
fail without 0054, measured 2026-12-01); `cargo test -p blitz-dom --no-default-features
--features svg,woff,accessibility` 131 passed and the same 1 failed; `cargo test -p
blitz-paint` 12 passed; `cargo check` of `blitz-dom` without `svg` with no code warnings. Give
each dev checkout its own cargo target directory: with a shared one cargo can take the other
checkout's build for fresh, and the tests then run the wrong code.
0055 (BOINK_CONSOLIDATE LK1), the same way: `cargo test -p blitz-tests --test all` 519 passed
and the same 2 failed (`inline_svg_restyle`), with the 7 new tests of `link_keyboard` (5 fail
without 0055, measured 2026-12-01, on the series to 0053).
0056 and 0057 (BOINK_CONSOLIDATE UR1, `docs/gpu/blitz-design.md` 12 "UR1"), the same way: `cargo
test -p blitz-tests --test all` 517 passed and the same 2 failed (`inline_svg_restyle`), with the
5 new tests of `text_undo`; `cargo test -p blitz-dom --no-default-features --features
svg,woff,accessibility --lib` 153 passed and the same 1 failed, with the 22 new tests of `text_history` and
`events::keyboard` (they need a font).
0055 with KB1 and LB1 (BOINK_CONSOLIDATE KB1, LB1), the same way: `cargo test -p blitz-tests
--test all` 549 passed and the same 2 failed (`inline_svg_restyle`), with the 7 tests of
`file_input_keyboard` (5 fail without the file input change), the 5 of `summary_keyboard` (4
fail without the summary change) and the 5 of `label_control_click` (3 end in a stack overflow
without the label change, run one by one; measured 2026-12-02, on the series to 0055;
with 0056 and 0057 on top, 554 passed and the same 2 failed);
`cargo test -p blitz-dom --no-default-features --features svg,woff,accessibility` 131 passed
and the same 1 failed.
0058 (BOINK_CONSOLIDATE KB2, KB9, `docs/gpu/blitz-design.md` 12 "KB2, KB9"), the same way:
`cargo test -p blitz-tests --test all` 545 passed and the same 2 failed (`inline_svg_restyle`),
with the 8 new tests of `implicit_submission` (7 fail without 0058, and each of 21 mutants of
its code fails one, measured 2026-12-02); `cargo test -p blitz-dom --no-default-features
--features svg,woff,accessibility --lib` 153 passed and the same 1 failed; `cargo check` of
`blitz-dom` (with `writing-mode,resolve-stats`) with no code warnings.
0059 (BOINK_CONSOLIDATE PS1, IM1, `docs/gpu/blitz-design.md` 12 "PS1, IM1"), the same way: `cargo
test -p blitz-tests --test all` 542 passed and the same 2 failed (`inline_svg_restyle`), with the
5 new tests of `text_paste` (all 5 fail without 0059, measured 2026-12-02); `cargo test -p
blitz-dom --lib node::` 38 passed, with the 3 new tests in `node::text`.
0060 (BOINK_CONSOLIDATE JF1d), the same way: `cargo test -j6 -p blitz-tests --test all text_undo`
6 passed, with the new `end_history_forgets_the_steps` (2026-12-02).
0061 (BOINK_CONSOLIDATE KB4, `docs/gpu/blitz-design.md` 12 "KB4"), the same way: `cargo test -p
blitz-tests --test all` 579 passed and the same 2 failed (`inline_svg_restyle`), with the 12 new
tests of `keyboard_scroll` (11 fail without 0061, on the series to 0059; each of 30 mutants of
its code fails one, measured 2026-12-03).
0062 (BOINK_CONSOLIDATE KB8, KB10, `docs/gpu/blitz-design.md` 12 "KB8, KB10"), the same way:
`cargo test -p blitz-tests --test all` 595 passed and the same 2 failed (`inline_svg_restyle`,
which fail on the series to 0061 too), with the 18 new tests of `radio_group_keys` (9),
`autofocus_candidates` (7) and `keyboard_scroll` (2) (14 fail without 0062, on the series to
0061; each of 22 mutants of its code fails one, measured 2026-12-03); `cargo test -p blitz-dom
--no-default-features --features svg,woff,accessibility --lib` 156 passed and the same 1 failed;
`cargo check` of `blitz-dom` with default features and with `autofocus,writing-mode,resolve-stats`
with no code warnings.
0063 (BOINK_CONSOLIDATE DF3, `docs/gpu/blitz-design.md` 12 "DF3"), the same way: `cargo test -p
blitz-tests --test all` 612 passed and the same 2 failed (`inline_svg_restyle`), with the 15 new
tests of `range_input` (14 fail without 0063, on the series to 0062; each of 36 mutants of its
code fails one, measured 2026-12-03); `cargo test -p blitz-dom --no-default-features --features
svg,woff,accessibility --lib` 158 passed (with the 2 of `range::tests`) and the same 1 failed;
`cargo check` of `blitz-dom` with default features and with `autofocus,writing-mode,resolve-stats`,
and of `blitz-paint`, with no code warnings.
0064 (BOINK_CONSOLIDATE DF6, `docs/gpu/blitz-design.md` 12 "DF6"), the same way: `cargo test -p
blitz-tests --test all` 624 passed and the same 2 failed (`inline_svg_restyle`), with the 26 new
tests of `modal_dialog` (none builds on the series to 0062, which has no `show_modal`; each of
21 mutants of its code fails one, measured 2026-12-03); `cargo test -p blitz-dom
--no-default-features --features svg,woff,accessibility --lib` 156 passed and the same 1 failed;
`cargo check` of `blitz-dom` (default features and `autofocus,writing-mode,resolve-stats`),
`blitz-paint`, `blitz-shell` and `dioxus-native-dom` with no code warnings.
0065 (BOINK_CONSOLIDATE DF1, `docs/gpu/blitz-design.md` 12 "DF1"), the same way: `cargo test -p
blitz-tests --test all` 655 passed and the same 2 failed (`inline_svg_restyle`), with the 16 new
tests of `select_element` (none builds on the series to 0064, which has no select API; each of
35 mutants of its code fails one, measured 2026-12-03); `cargo test -p blitz-dom
--no-default-features --features svg,woff,accessibility --lib` 160 passed (with the 2 of
`select::tests`) and the same 1 failed; `cargo check` of `blitz-dom` (default features and
`autofocus,writing-mode,resolve-stats`), `blitz-paint`, `blitz-shell` and `dioxus-native-dom`
with no code warnings.
0067 (BOINK_CONSOLIDATE DF8), the same way: `cargo test -p blitz-tests --test all` 661 passed and
the same 2 failed (`inline_svg_restyle`), with the 5 new tests of `anonymous_table_cell` (4 fail
with its wrapping off, measured 2026-12-09; the fifth, white space alone, guards rule 1).
0068 (BOINK_CONSOLIDATE KT7b), the same way: `cargo test -p blitz-tests --test all` 662 passed
and the same 2 failed (`inline_svg_restyle`), with the new test of `text_undo` (it fails
without 0068, measured 2026-12-09); `cargo test -p blitz-dom --no-default-features --features
svg,woff,accessibility --lib` 161 passed and the same 1 failed, with 22 of `text_history` (one new).
Not checked with `rustfmt` (not installed here).
0069 (BOINK_CONSOLIDATE LK2): not run as a Blitz suite (a default method and one call); the host's `links::tests::every_other_scheme_is_refused` and `tests/blitz/links/links.scm` fail without it.
0070 to 0075: `cargo test -p blitz-tests --test all` 664 passed, none failed (the 2
`inline_svg_restyle` failures that earlier notes name are fixed by 0075). The checkout has no `[patch]` for our Stylo and no fontconfig headers, so
the run adds, for its time only, the `stylo` and `stylo_atoms` paths to the workspace and
`fontique`'s `fontconfig-dlopen` to `blitz-tests`.

To change a patch: make the change on a branch of `.tmp/blitz/blitz-dev` (a clone at the rev
with the series as commits; step 2 of "Updating the pin" makes one), then `git format-patch --zero-commit --no-signature -o
platforms/blitz/patches/blitz <rev>..HEAD` and keep `series` in order. To move to a newer rev:
follow "Updating the pin" below. A patch that no longer applies is rebased on the branch; one that
went upstream is deleted from `series` with its note below. When `series` is empty, delete the
`[patch]` section.

## Overview

The patches stack: later ones were written on top of earlier ones and their diffs carry the
earlier ones' lines as context. Rebase them in `series` order. The chains are 0001 → 0002 → 0003
(events), 0010 → 0014 → 0024 → 0042 → 0044 (all in `accessibility.rs`; 0042 also edits 0041's lines
in `stylo/traversal.rs` and `layout/mod.rs`; 0044 edits 0042's `a11y_changes.rs` and its
mutator hooks), 0015 → 0017 → 0018 (0017's context has
0015's counter lines) and 0019 → 0020 → 0021 (0020 edits 0019's `offset_from_root`; 0021 uses
0020's `Node::is_root_element_box`). 0022 is independent in code, but its line in
`tests/blitz-tests/tests/all.rs` has 0019's as context. 0023 edits lines of 0007
(`flush_is_focussable`), 0011 (the disabled flag in `accessibility.rs`) and 0022
(`is_in_disabled_form_control`). 0019 → 0025 → 0026 → 0027 (clips: 0025 edits 0019's module
docs in `paint_tree.rs` and its cull in `render_element`, and reads its
`PAINTS_ADOPTED_BOXES`; 0026 replaces 0008's `clips_point` in `hit_inner` and edits 0019's and
0020's lines there; 0027 edits 0025's effect layers; all three add to `clip_chain.rs`). 0028
moves lines next to 0027's opacity layer in `render_element`; 0030 edits 0025's
`add_clip_node`; 0029 edits 0025's `content_clip_axes` and 0019's `is_paint_layer_root`. 0031
edits 0007/0023's `flush_is_focussable` and 0011's Focus action line; 0032 uses 0031's
`is_focusable_area`. 0028–0032 each add a line to `tests/blitz-tests/tests/all.rs`. 0033
depends on the Stylo series (`../stylo/README.md`: without it `blitz-paint` does not compile);
drop or rebase them together. 0034 edits 0033's lines in `draw_input` and adds tests to its
`accent_color.rs`. 0035 and 0036 depend on the Stylo series (0035 sets the `MediaData` field
of Stylo 0002 and does not compile without it; 0036's pref only has an effect with Stylo
0003). 0035, 0036 and 0037 each add a line to `tests/blitz-tests/tests/all.rs`, so they stack
there. 0038 edits 0034's lines in `draw_input` and adds tests to 0033's `accent_color.rs`.
0037 → 0045 → 0046 (`animations.rs`, `resolve_stylist`'s animation loop and
`animation_events.rs`; 0045 lists the finished animations that Stylo 0008 keeps). 0047 adds
a line to `tests/blitz-tests/tests/all.rs` after 0037's. 0048 edits 0028's lines in
`render_element` (the backdrop-filter branch) and moves 0028's `outset_ink_rect` in
`box_shadow.rs`; 0049 moves blitz-paint's `render/clip_path.rs` shape code to
`blitz-dom/src/clip_path.rs` and adds a check after 0019's `to_hit_coordinates` call in
`hit_inner`; 0050 edits 0031's `set_focus_to`, 0032's `run_focus_fixup`, 0003's
`focus_on_pointerdown`, 0031's Focus action line and the start of `resolve_stylist`.
0048–0050 each add a line to `tests/blitz-tests/tests/all.rs`, in that order.
0051 adds one after them; it moves the code of upstream's `scrollbars` feature
(`node/scrollbar.rs`, `draw_scrollbars` in `render.rs`), which no earlier patch touches. 0052
adds a field to 0037's `AnimationInfo` and sets it in 0045's `get_animations`, and a test
and a class of `PAGE` to 0037's `animation_events.rs`. 0055 edits 0009's `handle_activation_key`
(with 0022's line as context) and upstream's label branch of `handle_click`; its lines in
`tests/blitz-tests/tests/all.rs` are in name order (beside upstream's `link_cursor`,
`fieldset_disabled`, `lang_attribute` and `style_property_invalidation`), not at the end.
0056 → 0057: 0057 uses 0056's `shortcut_letter`, edits `edit_by_key` next to 0056's lines and
adds a test to its `text_history.rs`; 0056 adds a line to `tests/blitz-tests/tests/all.rs`
after 0053's. 0056 and 0057 have 0055's lines in `keyboard.rs` and `all.rs` as context.
0058 replaces 0001's `implicit_form_submission` (`events/keyboard.rs`) and edits 0001's
`request_form_submit` (`form.rs`) and the submit-button arm of `handle_click`; its hook is a
line after 0009's `handle_activation_key` call in `handle_dom_event`, and its line in
`tests/blitz-tests/tests/all.rs` is after 0056's. 0059
edits 0056's `edit` and `edit_by_ime` and 0057's `edit_by_key` in `node/text.rs`, adds tests
after 0056's in that file, and adds a line to `tests/blitz-tests/tests/all.rs` before 0056's.
0060 adds a function after 0056's `end_answer` and a test at the end of 0056's `text_undo.rs`.
after 0056's in that file, and adds a line to `tests/blitz-tests/tests/all.rs` before 0056's. 0061
edits 0031's and 0050's `set_focus_to`, `run_focus_fixup` and `focus_on_pointerdown`, 0055's
label and summary focus in `handle_click`, puts its keydown line after 0058's and its line in
`tests/blitz-tests/tests/all.rs` after 0058's. 0062 replaces upstream's `toggle_radio` and
`node_to_autofocus`, edits 0061's `is_sequentially_focusable` (its first operand) and
`takes_scroll_key`, puts its keydown line after 0061's and its lines in `all.rs` after 0061's,
and adds two tests to 0061's `keyboard_scroll.rs`.
0063 puts its keydown line after 0062's, its line in `tests/blitz-tests/tests/all.rs` after
0062's, and moves 0033's accent lines in `draw_input` into a method of their own.
0064 edits 0050's `is_inert` and 0058's `Submit` arm, calls
`keyboard::handle_escape_key` first in the `KeyDown` arm (it leaves the arm's other lines and
the `use keyboard` list as they are), puts that function before 0062's
`handle_radio_arrow_key` in `keyboard.rs`, and its line in `all.rs` after
`focus_rendered_inert`.
0065 puts its keydown line after 0063's, its line in `all.rs` at the end, and edits 0064's
`modal_blocker` (the topmost modal entry, not the topmost entry), `is_inert` (one operand:
a node above the blocker in a popover), `hit_top_layer` (no backdrop for an entry that is not
modal) and the top-layer skip in `render_element` (an entry of the top layer, not a modal
dialog).
0066 edits 0002's `input` and `change` lines in the radio arm of `handle_click` (0062's
`check_radio` call as context) and 0009's `handle_activation_key` (one flag and the keyup arm),
and adds a test and a `click` helper to 0062's `radio_group_keys.rs`.
0068 rewrites 0056's `TextHistory` (`record`, `answer`, `step`; `Snapshot` goes) and its
callers in `node/text.rs` (`set_text`, `edit`, `undo_or_redo`), with 0059's lines in `edit` as
context, edits 0056's tests and the caps test of `text_history.rs` and adds one at the end of
0060's `text_undo.rs`. Drop or rebase it with 0056.

| # | Short name | Milestone | Covered by | Rebase risk |
|---|---|---|---|---|
| 0001 | `submit` event | M3 | host build; `m2/events`, `m3/signup`, `m3/todos` | medium |
| 0002 | `change` event | M3 | host build; `m2/events`, `m3/focus`, `m3/radio`, `m3/textarea`, `m3/todos` | high |
| 0003 | focus on pointerdown | M3 | `m2/events`, `m3/focus` | medium |
| 0004 | placeholder painting | M3 | `m3/placeholder` (`expect ink`; measured: fails without it) | medium |
| 0005 | blitz-shell IME capability | M3 | no automated test | low |
| 0006 | `getBoundingClientRect` scroll | M3 | `m3/scroll` | low |
| 0007 | `disabled=""` not focusable | M3 | `m3/tabbing` | low |
| 0008 | hit test respects overflow clip | M3 | `m3/scroll` | medium |
| 0009 | keyboard activation | M5 | `m5/ui-menu`, `m5/ui-dialog` (Enter), `m5/space` (Space; measured: fails without it) | low |
| 0010 | ARIA states and roles | M6 | a11y check (widgets) | medium |
| 0011 | native state, actions, bounds | M6 | a11y check (counter, todos) | medium |
| 0012 | accessible names | M6 | a11y check (all four apps) | medium |
| 0013 | text run character lengths | M6 | a11y check (any `GetText`) | low |
| 0014 | text field text run | M6 | a11y check (todos entry) | medium |
| 0015 | `resolve-stats` counters | Perf pass | host build; `perf::tests::resolve_visits_follow_the_change` | medium |
| 0016 | skip clean subtrees in construction | Perf pass | `perf::tests::resolve_visits_follow_the_change`, `incremental_matches_fresh` | medium |
| 0017 | round only what changed | Perf pass | `perf::tests::resolve_visits_follow_the_change`, `incremental_matches_fresh` | high |
| 0018 | keep rounding after whole-pixel moves | Perf pass | `perf::tests::resolve_visits_follow_the_change`, `incremental_matches_fresh` | low |
| 0019 | out-of-flow boxes in their stacking context | Q1 | `queue/fixed` (measured); blitz-tests `fixed_in_stacking_context` | high |
| 0020 | fixed boxes stay in a scrolled viewport | Q1 | `queue/fixed` (measured: its pixel golden); blitz-tests `fixed_viewport_scroll` | low |
| 0021 | `getBoundingClientRect` with transforms | Q1 | `queue/fixed` (measured); blitz-tests `bounding_rect_transform` | medium |
| 0022 | no click on disabled controls | Q2 | `queue/disabled`, `m3/textsync` (measured); blitz-tests `disabled_click` | low |
| 0023 | disabled `fieldset` | Q2d | `queue/fieldset` (measured); blitz-tests `fieldset_disabled` | medium |
| 0024 | no comment or unknown-role nodes in the AccessKit tree | Q3 | a11y check (widgets; measured); blitz-tests `accessibility_generic` | low |
| 0025 | paint clips by the containing-block chain | Q2b | `queue/clips` (measured); blitz-tests `clip_chain` | high |
| 0026 | hit-test clips by the containing-block chain | Q2b | `queue/clips` (measured); blitz-tests `clip_chain` | medium |
| 0027 | opacity group not clipped to its border box | Q2c | `queue/clips` (measured: its pixel goldens); blitz-tests `clip_chain` | medium |
| 0028 | outline and outer shadow inside the effect layers | Q2e | `queue/effects` (measured: its pixel golden); blitz-tests `outset_effects` | medium |
| 0029 | body/root `overflow` applied to the viewport | Q2f | `queue/body` (measured); blitz-tests `overflow_propagation` | medium |
| 0030 | one-axis `overflow: clip` | Q2h | `queue/effects` (measured: its pixel golden); blitz-tests `one_axis_clip` | low |
| 0031 | focusable area apart from sequentially focusable; `set_focus_to` checks it | Q3a | `queue/focus` (measured); blitz-tests `focusable_area` | low |
| 0032 | focus fixup | Q3b | `queue/focus` (measured); blitz-tests `focus_fixup` | low |
| 0033 | checkbox and radio accent from `accent-color` | Q4 | `queue/accent` (measured: its pixel golden), `m3/todos-look`; blitz-tests `accent_color` | low |
| 0034 | tick and radio gap keep contrast with the accent | Q4a | `queue/accent` (measured: its pixel golden, 214 pixels differ without it); blitz-tests `accent_color` | low |
| 0035 | `prefers-reduced-motion` from the viewport | Q8 | `parity/anim/anim_motion` (measured); blitz-tests `reduced_motion`; host build | low |
| 0036 | `@starting-style` enabled | Q8 | `parity/anim/anim_starting` (measured); blitz-tests `starting_style` | low |
| 0037 | transition and animation events; `get_animations` | Q8 | `parity/anim/anim_events` (measured); blitz-tests `animation_events`; host build | medium |
| 0038 | a translucent accent pre-composed over Canvas | Q4b | `queue/accent` (measured: its pixel golden); blitz-tests `accent_color` | low |
| 0045 | `get_animations`: the relevant animations (Web Animations 1) | Q8e | `parity/anim/anim_events`, `anim_mix`, `anim_starting`; blitz-tests `animation_events` (measured) | low |
| 0046 | animation events in scheduled time and composite order | Q8f | `parity/anim/anim_starting`, `anim_clock`; blitz-tests `animation_events` (measured) | medium |
| 0047 | no panic on dropped nodes in an inline element's client rects | Q5d | blitz-tests `inline_rects_dropped_nodes` (measured); host `a11y_updates_match_the_whole_tree` | low |
| 0048 | outline or shadow alone in view painted; a backdrop-filter box's outset takes its opacity | Q3g | blitz-tests `outset_ink` (measured) | medium |
| 0049 | `clip-path` hit-tested | Q3g | blitz-tests `clip_path_hit` (measured) | medium |
| 0050 | focus only a rendered element that is not inert; inert not hit | Q3g | blitz-tests `focus_rendered_inert` (measured); `queue/focus`, `m3/tabbing`, `m5/ui-dialog` | medium |
| 0051 | the viewport's overlay scrollbars | Q3h | blitz-tests `viewport_scrollbars` (measured); host `perf::tests::scrollbars_show_on_scroll_and_fade` (measured) | medium |
| 0052 | `get_animations`: the end time of each entry | A4 | blitz-tests `get_animations_gives_the_end_time` (measured); `queue/leave` (measured); host build | low |
| 0053 | a button's `auto` width is fit-content in block layout | Q3i | blitz-tests `button_fit_content` (measured); `queue/buttons` (measured) | low |
| 0054 | the CSS of an inline `svg` reaches usvg as presentation attributes | SV1 | blitz-tests `inline_svg_css` (measured); `queue/svg_style` (measured) | medium |
| 0055 | Enter follows a focused link; Enter and Space press a file input and a details' summary; a label does not click its control again | LK1, KB1, LB1 | blitz-tests `link_keyboard`, `file_input_keyboard`, `label_control_click`, `summary_keyboard` (measured); `links/enter` (measured), `parity/file_keys`, `parity/details`; host `links::tests::enter_is_a_click`; the link check of `scripts/blitz.sh window` (measured) and the files check of `scripts/blitz.sh a11y` | low |
| 0056 | undo and redo in text inputs | UR1 | blitz-dom `text_history`, blitz-tests `text_undo`; `m3/undo` (measured); host build | medium |
| 0057 | copy, cut and paste under caps lock and in other scripts; Ctrl+Shift+V pastes | UR1 | blitz-dom `copy_cut_and_paste_in_every_layout`; `m3/undo` | low |
| 0058 | implicit submission as HTML says; `required` blocks a submit | KB2, KB9 | blitz-tests `implicit_submission` (measured); `parity/submit_enter`, `parity/submit_required` (measured), `m3/signup` | medium |
| 0059 | a paste as the field takes it (line breaks, a number), scrolled into view; a canceled composition over a selection is an `input` | PS1, IM1 | blitz-dom `user_text_as_chromium_takes_it` and 2 more, blitz-tests `text_paste` (measured); `m3/paste` (measured) | low |
| 0060 | the embedder ends a text input's undo history | JF1d | blitz-tests `text_undo` `end_history_forgets_the_steps`; `edits/u9` (measured); host build | low |
| 0061 | the keys scroll the page and a box; the focused element scrolled into view; a scroller with no focusable child a Tab stop | KB4 | blitz-tests `keyboard_scroll` (measured); `parity/key_scroll` (measured) | medium |
| 0062 | the arrows move through a radio group (and scroll only on a radio button alone in it); one Tab stop per group; a group is its name and form owner; `autofocus` as HTML's candidates | KB8, KB10 | blitz-tests `radio_group_keys`, `autofocus_candidates`, two of `keyboard_scroll` (measured); `parity/radio_keys`, `parity/autofocus` (measured); `blitz-a11y` keys | medium |
| 0063 | `<input type=range>`: HTML's value, Chromium's keys, pointer, look and size; the accessible value | DF3 | blitz-tests `range_input` (measured), blitz-dom `range::tests`; `parity/range` (measured); `blitz-a11y` keys | low |
| 0064 | modal dialogs: `showModal` and `close`, a top layer painted and hit-tested above the document, the page inert, Escape's `cancel`, the dialog form, `:modal`, `::backdrop`'s colour | DF6 | blitz-tests `modal_dialog` (measured); `parity/modal_dialog`, `parity/modal_jfp`, `modal` (measured); `blitz-a11y` dialog | medium |
| 0065 | `<select>`: HTML's selectedness, the box with its label and arrow, Chromium's keys and typeahead, the list asked of the embedder, the accessible combo box; popovers in the top layer | DF1 | blitz-tests `select_element` (measured), blitz-dom `select::tests`; `parity/select`, `blitz/select/mount`, `blitz/select/refused` (measured); `blitz-a11y` keys | medium |
| 0066 | a radio button fires `input` and `change` only when it becomes checked; Space on a checked one does nothing | RC1 | blitz-tests `radio_group_keys` `input_and_change_only_when_the_checkedness_changes` (measured); `parity/radio_checked_click` (measured) | low |
| 0067 | a table, row group or row child that is not a table part (text, an inline or block box) gets an anonymous cell (and row), CSS 2.1 17.2.1 rule 2 | DF8 | blitz-tests `anonymous_table_cell` (measured); `parity/misplaced`, `parity/misplaced_tpl` step 10 (measured) | medium |
| 0068 | a text input's history by differences (no copy of the text at each key); an edit through `with_text_input` is an undo step | KT7b | blitz-dom `text_history` (`a_set_value_is_a_step`), blitz-tests `text_undo` `a_set_value_through_with_text_input_is_a_step` (measured); `m3/undo`, `edits/` | medium |
| 0069 | `NavigationProvider::unparsable_link(href)`, called when a clicked link's `href` does not parse as a URL | LK2 | host `links::tests::every_other_scheme_is_refused`; `links/links` | low |
| 0070 | number, date, month, week, time, datetime-local, color and unknown `input` types are text fields | Blitz bugs | `queue/fields` | low |
| 0071 | `progress` and `meter` are drawn, with their accessible values | Blitz bugs | `queue/gauges` | low |
| 0072 | an SVG background or mask image repeats | Blitz bugs | `queue/svg_tiles` | low |
| 0073 | a password field paints bullets | Blitz bugs | `queue/password` | medium |
| 0074 | the shell learns that the focused field is a password | Blitz bugs | host build, `queue/password` | low |
| 0075 | an inline svg follows a change of its colour | Blitz bugs | `queue/svg_color`, blitz-tests | low |

Harness scripts are `tests/blitz/NAME.txt`, run by `scripts/blitz.sh ui [NAME]` (and by
`test`). The host's unit tests run with `cargo test` in `platforms/blitz/host` (and by `test`).
The a11y check is `tests/blitz/a11y/check.py`, run only through `scripts/blitz.sh a11y`
(needs a display; CI step `blitz-a11y`, on a hidden one). "Host build" means the host does not compile without
the patch, because it uses an item the patch adds. "blitz-tests" are Blitz's own integration
tests (`tests/blitz-tests`, one binary `all`) that a patch adds; run them in the dev checkout
with `cargo test -j6 -p blitz-tests --test all NAME` (they need fontconfig: pkg-config, or for
the run only a line `fontique = { version = "0.13.0", features = ["fontconfig-dlopen"] }` in
`packages/blitz-dom/Cargo.toml`, not committed; the same line lets `cargo check` of the default
features build without pkg-config).

How "Covered by" was found (2026-11-22): by reading the tests and grepping for what they use.
Where a test is marked "found by it" or "measured", it failed before the patch existed or without
it (recorded in `docs/gpu/blitz-design.md` 12). The other entries were not re-run with the patch
removed; they follow from what the script expects.

## Updating the pin

Do these steps in order when moving Blitz to a newer rev. `OLD` is the rev pinned now, `NEW` the
target. Run every build and test in a memory-capped scope, one at a time, for example
`systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 600 scripts/blitz.sh test`.

1. **Pick `NEW`**: a commit of Blitz `main`. Note its date and version.
2. **Make a dev branch with the series as real commits** (keeps each patch's message):

   ```sh
   D=.tmp/blitz/blitz-dev
   [ -d $D ] || git clone -q https://github.com/DioxusLabs/blitz $D
   git -C $D fetch -q https://github.com/DioxusLabs/blitz OLD NEW
   git -C $D checkout -q -B ours OLD
   for p in $(cat platforms/blitz/patches/blitz/series); do
     git -C $D am -q "$PWD/platforms/blitz/patches/blitz/$p"
   done
   ```

3. **See what upstream changed under our patches**: `git -C $D log --oneline OLD..NEW -- <files>`,
   with the files from each patch's **Touches** line. Read those commits against the patch's
   **Look for** line (see "Has upstream landed it?" below).
4. **Rebase**: `git -C $D rebase NEW ours`. Fix conflicts one patch at a time, in order. If
   upstream already has a patch's change, drop that commit (`git rebase --skip`).
5. **Write the series back.** Keep the old numbers: the notes below, code comments (`router.rs`,
   `perf.rs`, `a11y.rs`) and test scripts refer to patches by number. Write each commit with
   `git -C $D format-patch --zero-commit --no-signature -o "$PWD/platforms/blitz/patches/blitz"
   --start-number N -1 <commit>`, delete the files of dropped patches, and update
   `series`.
6. **Move the pin**: change the rev in `platforms/blitz/host/Cargo.toml` for all five crates
   (`blitz-dom`, `blitz-html`, `blitz-paint`, `blitz-traits`, `accesskit_xplat`). Check that
   `blitz-dom` still has the features the host enables (`resolve-stats` comes from 0015).
7. **Check anyrender_vello**: `git -C $D show NEW:Cargo.toml | grep anyrender_vello`. Blitz at
   `6636442` uses `0.16.0`. If the new rev uses another version, move our
   anyrender_vello pin too (`../anyrender/README.md`, "Updating the pin").
8. **Apply**: `scripts/blitz.sh sources`. It checks out `NEW` fresh and stops at the first patch
   that does not apply.
9. **Test Blitz itself**, in `.tmp/blitz/blitz-src` with `-j6`:
   - `cargo test -p blitz-dom --no-default-features --features svg,woff,accessibility`: 130
     passed at `6636442`; 2 fail without system fonts, with and without our patches.
   - `cargo check -p blitz-dom --features writing-mode,resolve-stats`: no new warnings.
   - `cargo check -p blitz-shell -p dioxus-native-dom -p blitz-vibey-script`: the host does not
     build these crates, but 0001, 0002 and 0005 change them.
   - `cargo test -p blitz-tests --test all`: 400 passed at `6636442` with the series, 2 failed
     (`inline_svg_restyle`, with and without our patches); it runs the tests of 0019–0022
     (424 passed with 0023–0027, 445 with 0028–0032).
     Fontconfig as in "Overview" above.
10. **Test the host**: `scripts/blitz.sh test`. It builds the host (fails to compile if 0001,
    0002 or 0015 is missing or changed shape), runs the host's unit tests (including
    `perf::tests::resolve_visits_follow_the_change` and `perf::tests::incremental_matches_fresh`;
    after a conflict in 0016–0018 also run it once with `BOINK_PERF_SEEDS=20`), and runs every
    harness script.
11. **With a display**: `scripts/blitz.sh windows` and `scripts/blitz.sh a11y` (0010–0014 and
    the anyrender patches).
12. **By hand**, for what no test checks: 0005, only if someone uses `blitz-shell`. (0004 and
    0009's Space path have tests since 2026-11-22: `m3/placeholder`'s `expect ink` lines and
    `m5/space`.)
13. **Optional**: `scripts/blitz.sh perf`, compared with the table in `docs/gpu/blitz-design.md`
    12 "Perf pass".
14. **Update this README**: the "Upstream versions" sentence (rev, date, version, test counts),
    the Size and Touches of every patch that changed, and remove the section of each dropped
    patch (say in its commit message which upstream commit replaced it).

### Has upstream landed it?

- **Exact change upstream**: on a clean checkout of `NEW`, `git apply --check -R <patch>`
  succeeds. Drop the patch.
- **Upstream's own version of the fix**: the patch conflicts, or applies but the build fails with
  a duplicate item, or a test sees a doubled event (two `submit` or two `change`). Compare with
  the patch's **Look for** line. Also try `git -C $D log --oneline OLD..NEW --grep=<keyword>`
  (for example `submit`, `change`, `focus`, `placeholder`, `aria`, `round`).
- **Confirm a drop**: remove the patch from `series`, run `scripts/blitz.sh sources` and the
  patch's **Covered by** tests. They must pass. For a patch with no automated test, do its check
  by hand. If upstream's version differs in shape (a renamed variant, another event order), adapt
  the host (`router.rs`, `a11y.rs`, `perf.rs`) in the same change.

## The patches

### 0001 Dispatch a cancelable submit event before submitting

- **File:** `0001-Dispatch-a-cancelable-submit-event-before-submitting.patch` (+47 −7, 6 files).
- **Milestone:** M3.
- **What / why:** `DomEventData::Submit` (bubbles, cancelable, carries the submitter). A submit
  button's activation and implicit submission (Enter in a form's only text field) queue it at the
  form; the form is submitted (navigation) as its default action. Before, Blitz navigated with no
  event, so an app could not handle a submit. Also maps it in `dioxus-native-dom`.
- **Without it:** an app's submit handler never runs; Blitz navigates at once.
- **Touches:** `blitz-traits/src/events.rs` (`DomEventKind` and its `FromStr`; `DomEventData`
  and its `name`, `kind`, `cancelable`, `bubbles`; new struct `BlitzSubmitEvent`).
  `blitz-dom/src/form.rs` (new `BaseDocument::request_form_submit`).
  `blitz-dom/src/events/keyboard.rs` (`implicit_form_submission`, now `&mut`; the `Submit` arm of
  `apply_generated_text_input_event`). `blitz-dom/src/events/pointer.rs` (`handle_click`, the
  submit-button arm). `blitz-dom/src/events/mod.rs` (`map_dom_event_to_ui_event`;
  `handle_dom_event`, new `Submit` arm calling `submit_form`).
  `dioxus-native-dom/src/dioxus_document.rs` (`DioxusEventHandler::handle_event`).
- **Covered by:** host build (`platforms/blitz/host/src/router.rs` matches
  `DomEventData::Submit`). `tests/blitz/m2/events.scm` (`submit ab` from Enter and from the
  button), `tests/blitz/m3/signup.scm` (button click and implicit submit start the task),
  `tests/blitz/m3/todos.scm` (Enter adds a todo).
- **Rebase risk:** medium. Upstream adds event variants often, and each needs the same arms in
  `events.rs`; the conflicts are mechanical.
- **Drop when:** upstream has a `submit` event; then the router keeps its `Submit` arm only.
- **Look for:** a `Submit` variant in `DomEventData` and `DomEventKind`;
  `implicit_form_submission` and `handle_click` no longer call `submit_form` directly.

### 0002 Dispatch change events for checkboxes, radio buttons and text fields

- **File:** `0002-Dispatch-change-events-for-checkboxes-radio-buttons-.patch` (+87 −43, 7 files).
- **Milestone:** M3.
- **What / why:** `DomEventData::Change` (bubbles): after `input` when a checkbox toggles or a
  radio becomes checked; for a text field on commit (blur, Enter) when its value differs from the
  one it had when it got the focus, before `blur` / the implicit `submit`, as browsers.
  `blitz-vibey-script` stops synthesising `change` (it would double).
- **Without it:** no `change` events, so `on_change` handlers never run.
- **Touches:** `blitz-traits/src/events.rs` (`DomEventKind::Change`, `FromStr`;
  `DomEventData::Change` and its `name`, `kind`, `cancelable`, `bubbles`).
  `blitz-dom/src/document.rs` (`BaseDocument` field `committed_text_input_value` and `new`; new
  `text_input_value` and `commit_text_input_value`; `clear_focus`; `set_focus_to`).
  `blitz-dom/src/events/keyboard.rs` (`apply_generated_text_input_event`, `Submit` arm).
  `blitz-dom/src/events/pointer.rs` (`handle_click`, checkbox and radio arms).
  `blitz-dom/src/events/mod.rs` (`map_dom_event_to_ui_event`, `handle_dom_event`).
  `blitz-vibey-script/src/runtime/events.rs` (`dispatch_dom_event`; `target_is_checkbox_or_radio`
  deleted). `dioxus-native-dom/src/dioxus_document.rs` (`handle_event`).
- **Covered by:** host build (`router.rs` matches `DomEventData::Change`).
  `tests/blitz/m2/events.scm` (`change ab`, `agree true|agree false`),
  `tests/blitz/m3/focus.scm` (`change x` before `blur x`), `tests/blitz/m3/radio.scm`,
  `tests/blitz/m3/textarea.scm` (`notes change one\ntwo`), `tests/blitz/m3/todos.scm`
  (toggles).
- **Rebase risk:** high. It is the largest patch and changes the focus code in `document.rs`,
  the checkbox and radio arms of `handle_click`, and `blitz-vibey-script`; all three change
  upstream often.
- **Drop when:** upstream has `change`.
- **Look for:** a `Change` variant in `DomEventData`; text fields remember their value at focus;
  `blitz-vibey-script` no longer synthesises `change` (if it still does after upstream adds
  `change`, scripts get two).

### 0003 Move the focus on pointerdown, not in the click's default action

- **File:** `0003-Move-the-focus-on-pointerdown-not-in-the-click-s-def.patch` (+28 −6, 1 file).
- **Milestone:** M3.
- **What / why:** The focus moves in `pointerdown`'s default action (nearest focusable ancestor,
  else cleared), as browsers on mousedown, not in the click's default action; a prevented
  pointerdown keeps it. So a field's `change`/`blur` come before a button's `click`/`submit`. A
  click on a label focuses its control when focusable (a text field).
- **Without it:** a button's `click` and `submit` come before the field's `change` and `blur`,
  so a submit handler sees the field still focused and uncommitted.
- **Touches:** `blitz-dom/src/events/pointer.rs`: `handle_pointerdown` (the `match click_target`
  calls the new `focus_on_pointerdown`), `handle_click` (the label arm focuses its control; the
  final "nothing matched: clear the focus" is removed).
- **Covered by:** `tests/blitz/m2/events.scm` (`blur ab|focus false|submit ab`),
  `tests/blitz/m3/focus.scm` (`down|change x|blur x|focus false|click`; a label click focuses
  `#first`).
- **Rebase risk:** medium. `handle_pointerdown` and `handle_click` are long functions that
  upstream edits often; its context also includes 0002's lines.
- **Drop when:** upstream moves focus on pointerdown.
- **Look for:** `handle_pointerdown` sets or clears the focus; `handle_click` no longer clears it
  when nothing matched.

### 0004 Paint the placeholder of empty text inputs

- **File:** `0004-Paint-the-placeholder-of-empty-text-inputs.patch` (+42, 3 files).
- **Milestone:** M3.
- **What / why:** A text input or textarea with a `placeholder` and no text (no preedit either)
  paints it: laid out once in `create_text_editor` at scale 1 with the input's font, painted
  scaled in the text colour at 54% opacity (Firefox's `::placeholder`). One line; no
  `::placeholder` styles.
- **Without it:** empty fields show no placeholder.
- **Touches:** `blitz-dom/src/layout/construct.rs` (`create_text_editor`).
  `blitz-dom/src/node/text.rs` (`TextInputData` field `placeholder`; `TextInputData::new`).
  `blitz-paint/src/render.rs` (`ElementCx::draw_text_input_text`).
- **Covered by:** `tests/blitz/m3/placeholder.scm`, the lines `expect ink #name 120`,
  `#email 240`, `#notes 80` on the empty fields and `#email 240` after its text is deleted
  again (`expect ink SEL MIN`: pixels of the element's content box that differ by more than 32
  from the box's most common colour; measured with the patch 250, 495, 168 and 520, the last
  with the caret; without it 0, 0, 0 and 32, the caret). **Measured** (2026-11-22, a build with
  0004 and 0009 left out of `series`): the four `ink` lines fail and the pixel golden
  `placeholder-empty.png` still passes (its tolerance, 5 per mille of 480x400 = 960 pixels, is
  larger than the placeholders' 913), so the goldens alone do not cover this patch.
- **Rebase risk:** medium. `draw_text_input_text` and `create_text_editor` change with
  upstream's text and IME work.
- **Drop when:** upstream paints placeholders.
- **Look for:** a placeholder field on `TextInputData`, or placeholder painting in
  `draw_text_input_text`.

### 0005 blitz-shell: enable IME with the cursor-area capability

- **File:** `0005-blitz-shell-enable-IME-with-the-cursor-area-capabili.patch` (+8 −1, 1 file).
- **Milestone:** M3.
- **What / why:** `BlitzShellProvider::set_ime_enabled` enables IME with the cursor-area
  capability and an initial area; with no capabilities winit (Wayland text-input) drops every
  later cursor-area update, so the candidate window sits at the window's corner. **Not used by
  our host** (we have our own shell, `shell.rs`, which does the same); kept for upstream.
- **Without it:** in `blitz-shell` apps on Wayland, the IME candidate window stays at the
  window's corner. Our host is unaffected.
- **Touches:** `blitz-shell/src/lib.rs` (`BlitzShellProvider::set_ime_enabled`; uses winit's
  `ImeEnableRequest`, `ImeCapabilities`, `ImeRequestData`).
- **Covered by:** no automated test. The host does not build `blitz-shell`; only
  `cargo check -p blitz-shell` (step 9) compiles it. `tests/blitz/manual/ime.sh` checks our own
  shell, not this code.
- **Rebase risk:** low. Eight lines in one function; a winit IME API change would also break
  `shell.rs`, which we would fix the same way.
- **Drop when:** upstream fixes it (our host is unaffected either way). It could also be dropped
  now, since nothing of ours uses it.
- **Look for:** `set_ime_enabled` passes `ImeCapabilities::new().with_cursor_area()`.

### 0006 getBoundingClientRect: leave out the element's own scroll offset

- **File:** `0006-getBoundingClientRect-leave-out-the-element-s-own-sc.patch` (+6 −3, 1 file).
- **Milestone:** M3.
- **What / why:** `get_client_bounding_rect` subtracted the element's **own** scroll offset (it
  positions the element's contents, not its box): a list scrolled by 500 px reported its rect
  500 px up. Found by the harness (`tests/blitz/m3/scroll.scm`).
- **Without it:** a scrolled container's rect is off by its scroll offset; the harness's
  pointer and wheel at its centre miss it, and pointer event data (`OX OY`) is wrong.
- **Touches:** `blitz-dom/src/document.rs` (`BaseDocument::get_client_bounding_rect`).
- **Covered by:** `tests/blitz/m3/scroll.scm` (found by it: `wheel #scroller -10000` after
  scrolling to 500 aims at the rect's centre and checks the hit).
- **Rebase risk:** low. A few lines in one function.
- **Drop when:** upstream fixed.
- **Look for:** `get_client_bounding_rect` adds back, or never subtracts, the node's own
  `scroll_offset()`.

### 0007 Treat an element with a disabled attribute as not focusable

- **File:** `0007-Treat-an-element-with-a-disabled-attribute-as-not-fo.patch` (+2 −1, 1 file).
- **Milestone:** M3.
- **What / why:** `flush_is_focussable` parsed `disabled` as a bool, so `disabled=""` (the usual
  form) left an input focusable and Tab went to it. Present means disabled. Found by
  `tabbing.txt`.
- **Without it:** Tab moves the focus to disabled inputs.
- **Touches:** `blitz-dom/src/node/element.rs` (`ElementData::flush_is_focussable`).
- **Covered by:** `tests/blitz/m3/tabbing.scm` (found by it: Tab from `#c` must skip the
  disabled `#off` and reach `#e`).
- **Rebase risk:** low. One line.
- **Drop when:** upstream fixed.
- **Look for:** `flush_is_focussable` checks that `disabled` is present, not its value.

### 0008 Hit testing: a point outside an overflow clip does not hit in-flow children

- **File:** `0008-Hit-testing-a-point-outside-an-overflow-clip-does-no.patch` (+14 −10, 1 file).
- **Milestone:** M3.
- **What / why:** Hit testing descended into the in-flow children of an `overflow` clip outside
  its padding box, so a click above a scrolled list hit the rows scrolled out of view there (in a
  real window too). The clip that line boxes already had now applies to in-flow children
  (out-of-flow ones keep their hit tests). Found by `scroll.txt`.
- **Without it:** a click just above a scrolled list hits a hidden row.
- **Touches:** `blitz-dom/src/node/node.rs` (`Node::hit_inner`).
- **Covered by:** `tests/blitz/m3/scroll.scm` (found by it: `expect visible #wrap` checks that
  the centre of the paragraph above the scrolled list hits the paragraph).
- **Rebase risk:** medium. Hit testing is under active upstream work (paint tree, stacking
  contexts; see "Not patched").
- **Drop when:** upstream fixed.
- **Look for:** `hit_inner` skips in-flow children when the point is outside an overflow clip.
  0026 generalises this check (every clip of a child's containing-block chain); rebase 0008 and
  0026 together.

### 0009 Activate buttons, checkboxes and radio buttons from the keyboard

- **File:** `0009-Activate-buttons-checkboxes-and-radio-buttons-from-t.patch` (+65 −4, 3 files).
- **Milestone:** M5.
- **What / why:** Keyboard activation (M5): Enter on keydown clicks a focused button (`button`,
  `input type=button|submit|reset|image`), Space on keyup clicks a button, checkbox or radio
  button whose Space keydown was on it (no Ctrl/Alt/Meta), through the click's default action
  (submit, toggle). Before, a focused button ignored Enter and Space, so keyboard users could not
  press one. Found by `tests/blitz/m5/ui-menu.scm` (Enter on the menu button) and
  `ui-dialog.txt`.
- **Without it:** Enter and Space on a focused button do nothing.
- **Touches:** `blitz-dom/src/document.rs` (`BaseDocument` field `space_activation` and `new`).
  `blitz-dom/src/events/keyboard.rs` (new `handle_activation_key`; imports).
  `blitz-dom/src/events/mod.rs` (`handle_dom_event`: the `KeyDown` and `KeyUp` arms call it).
- **Covered by:** `tests/blitz/m5/ui-menu.scm` (found by it: `key Enter` on `#file-button`
  opens the menu) and `tests/blitz/m5/ui-dialog.scm` (`key Enter` on `#open-dialog`): the
  Enter path. `tests/blitz/m5/space.scm` (on `tests/blitz/m3/forms.roc`): the Space path,
  Space on a button (`#inc`, and `#inner` whose click bubbles to its card), a checkbox
  (`#agree`, its `change` fires) and a radio button (`#green` after Tab); Ctrl+Space activates
  none; a keydown on the checkbox and the keyup on the next button (the harness lines
  `keydown` and `keyup`, Tab between) activate neither. **Measured** (2026-11-22, a build with
  0004 and 0009 left out of `series`): 10 of its lines fail (Space does nothing). Its Ctrl and
  moved-focus lines check the other side: that the patch does not activate too much.
- **Rebase risk:** low. Most of it is a new function; the hooks are two lines in
  `handle_dom_event`.
- **Drop when:** upstream activates controls from the keyboard.
- **Look for:** keyboard activation in `events/keyboard.rs` (Enter or Space producing a click on
  a focused button). If upstream has it and this patch stays, a button gets two clicks.

### 0010 Map more ARIA states and roles to AccessKit

- **File:** `0010-Map-more-ARIA-states-and-roles-to-AccessKit.patch` (+71 −1, 1 file).
- **Milestone:** M6.
- **What / why:** Accessibility (M6): `aria-checked`/`aria-pressed` (toggled),
  `aria-valuenow`/`-valuemin`/`-valuemax`/`-valuetext`, `aria-sort`, `aria-modal`,
  `aria-activedescendant` (the first element with that id), and the roles `table`, `cell`,
  `switch`, `searchbox`, `separator`. Before, none was read, so ARIA widgets (`packages/ui`:
  select, slider, dialog, table) had no state for assistive technologies.
- **Without it:** assistive technologies see no value on sliders, no modal dialog, no
  separators.
- **Touches:** `blitz-dom/src/accessibility.rs` (`build_accessibility_node`; `role_from_name`;
  new `toggled_from_aria`; imports).
- **Covered by:** the a11y check, `check_widgets` in `tests/blitz/a11y/check.py`: slider
  Volume value 40 and range 0..100, separator "Resize Name" value 180, the dialog's `modal`
  state; since Q3 (with `../accesskit` 0002 and 0003) `aria-sort` (the column headers' `sort`
  attribute, none, then ascending and descending on City) and `aria-activedescendant` (the open
  select's option Pear is focused, not the combobox, and the combobox sends
  `object:active-descendant-changed` naming it). **Measured** (2026-11-23, with those two
  mappings removed from 0010): the sort and active-descendant checks fail.
- **Rebase risk:** medium. 0010 to 0014 all edit `build_accessibility_node`; one upstream change
  there conflicts with all five.
- **Drop when:** upstream maps them.
- **Look for:** `aria-valuenow`, `aria-modal`, `aria-checked` in `accessibility.rs`;
  `separator`, `switch`, `searchbox` in `role_from_name`.

### 0011 Expose native control state, actions and bounds in the accessibility tree

- **File:** `0011-Expose-native-control-state-actions-and-bounds-in-th.patch` (+63 −1, 1 file).
- **Milestone:** M6.
- **What / why:** A checkbox's/radio's checkedness (toggled), a text field's value, `disabled`
  on form controls; the actions Focus (focusable nodes), Click (buttons, checkboxes, radios,
  switches, links, menu items, options, tabs, tree items, summary, colour wells) and
  Increment/Decrement (sliders, spin buttons, scroll bars); every element's border box as bounds
  (physical px from the window's corner; since 0042 relative to the parent's box through
  `transform`, its bounds code moved there). Before, an assistive technology could not press a
  button or see a checked box.
- **Without it:** an assistive technology cannot press a button or see a checked box.
- **Touches:** `blitz-dom/src/accessibility.rs` (`build_accessibility_node`; new
  `is_clickable`; imports).
- **Covered by:** the a11y check: `check_counter` (`+` is focusable), `check_todos` (check box
  milk is checkable, then checked after a press).
- **Rebase risk:** medium. Same function as 0010 to 0014.
- **Drop when:** upstream exposes them.
- **Look for:** `set_toggled` for native checkboxes, `add_action(Action::Click)`, `set_bounds`
  in `build_accessibility_node`.

### 0012 Name elements from their content, label, title or placeholder

- **File:** `0012-Name-elements-from-their-content-label-title-or-plac.patch` (+79 −1, 1 file).
- **Milestone:** M6.
- **What / why:** Accessible names (accname, common cases): a button input's `value`, a form
  control's `<label>` (`for` or around it), the text of the name-from-content roles, else
  `title`, else `placeholder`; `aria-label`/`aria-labelledby` still win. accesskit_consumer names
  a node from labelled-by nodes only when they have the Label role, and Blitz labels with text
  runs, so buttons, links, options, cells were unnamed. The document node gets the Document role
  (the tree had two windows).
- **Without it:** buttons, links, options and cells have no name; the tree has two windows.
- **Touches:** `blitz-dom/src/accessibility.rs` (`build_accessibility_node`; new
  `BaseDocument::accessible_name` and `name_from_content`).
- **Covered by:** the a11y check, every app: push buttons `+`, `-`, `Theme`, `File`, `Done`,
  `Quit` (names from content), entry "What needs to be done?" (from its placeholder), table cell
  "Ada 0", and the "document frame" whose text the counter check reads.
- **Rebase risk:** medium. Same function as 0010 to 0014.
- **Drop when:** upstream names elements.
- **Look for:** name computation from `<label>`, `title` and `placeholder` in
  `accessibility.rs`; `Role::Document` for the document node. Since 0044 the `<label for>`
  is found through `label_for` (an index), not `query_selector`.

### 0013 Give text runs their character lengths

- **File:** `0013-Give-text-runs-their-character-lengths.patch` (+10 −1, 1 file).
- **Milestone:** M6.
- **What / why:** Text runs carry `character_lengths`. Without them the first AT-SPI `GetText`
  (any screen reader) panicked in accesskit_consumer on the adapter's thread, which aborts the
  app (`panic = "abort"`). Found by `tests/blitz/a11y`.
- **Without it:** the app aborts on a screen reader's first `GetText`.
- **Touches:** `blitz-dom/src/accessibility.rs` (`build_accessibility_node`, the text-run
  branch).
- **Covered by:** the a11y check (found by it): `check_counter` reads the document text first.
- **Rebase risk:** low. A few lines in the text-run branch.
- **Drop when:** upstream fixed.
- **Look for:** `set_character_lengths` on text runs.

### 0014 Give text fields a text run with their text and selection

- **File:** `0014-Give-text-fields-a-text-run-with-their-text-and-sele.patch` (+33 −1, 1 file).
- **Milestone:** M6.
- **What / why:** A text input or textarea gets a text run child with the editor's text (id: the
  field's with bit 62 set) and the field the editor's selection, so AccessKit offers Text and
  EditableText (AT-SPI) for it; before, what was typed could not be read.
- **Without it:** an assistive technology cannot read or set what is typed in a field.
- **Touches:** `blitz-dom/src/accessibility.rs` (`build_accessibility_tree`, after
  `build_accessibility_node`; new constant `TEXT_FIELD_RUN`).
- **Covered by:** the a11y check, `check_todos`: `SetTextContents "bread"` on the entry, then
  its text must read "bread".
- **Rebase risk:** medium. The node-id scheme (bit 62) breaks if upstream starts using high
  bits of node ids; it also edits the loop of `build_accessibility_tree`.
- **Drop when:** upstream represents editor text.
- **Look for:** text inputs get a `TextRun` child, or `set_text_selection` on text fields.

### 0015 Count the nodes a resolve visits (feature resolve-stats)

- **File:** `0015-Count-the-nodes-a-resolve-visits-feature-resolve-sta.patch` (+46, 5 files).
- **Milestone:** Performance pass (D1).
- **What / why:** Performance pass (D1): with the new `resolve-stats` feature,
  `BaseDocument::resolve_stats()` gives how many nodes the last resolve visited in box
  construction, laid out (layout cache misses in `PerformLayout`) and rounded. The host enables
  it for its counter tests (`perf.rs`: counts, not times, so CI does not depend on the machine).
- **Without it:** the host does not build (it enables the feature), and nothing can count a
  resolve's work.
- **Touches:** all behind `#[cfg(feature = "resolve-stats")]`. `blitz-dom/Cargo.toml` (feature
  `resolve-stats`). `blitz-dom/src/document.rs` (struct `ResolveStats` after `DocumentEvent`;
  `BaseDocument` field `resolve_stats` and `new`; new `resolve_stats()` next to
  `set_incremental_layout`). `blitz-dom/src/lib.rs` (re-export). `blitz-dom/src/resolve.rs`
  (`resolve` resets the counters; `resolve_layout_children_recursive` counts).
  `blitz-dom/src/layout/mod.rs` (`compute_child_layout_in_current_wm` counts layout runs;
  `RoundTree::set_final_layout` counts rounding).
- **Covered by:** host build (`platforms/blitz/host/Cargo.toml` enables `resolve-stats`;
  `perf.rs` calls `resolve_stats()`). `perf::tests::resolve_visits_follow_the_change` in
  `platforms/blitz/host/src/perf.rs`.
- **Rebase risk:** medium. Each hunk is tiny but they sit in hot files (`resolve.rs`,
  `layout/mod.rs`, `document.rs`); 0017 has its lines as context.
- **Drop when:** upstream has resolve counters, or the host's tests time instead.
- **Look for:** a counter API on `BaseDocument`. Dropping it means changing `perf.rs`,
  removing `resolve-stats` from the host's `Cargo.toml`, and rebasing 0017.

### 0016 Skip subtrees with no construction damage in resolve_layout_children

- **File:** `0016-Skip-subtrees-with-no-construction-damage-in-resolve.patch` (+13 −2, 1 file).
- **Milestone:** Performance pass (D1).
- **What / why:** `resolve_layout_children` recursed into every node on each resolve (1.8 ms with
  no change at 10,000 flex rows, 50,000 nodes). `propagate_damage_flags` stores the union of a
  subtree's damage on its element, so an element with no construction damage is skipped with its
  subtree. Anonymous boxes and the document node (which the propagation does not reach) are
  still visited.
- **Without it:** every resolve visits every node in construction (30,207 at 10,000 rows).
- **Touches:** `blitz-dom/src/resolve.rs` (`resolve_layout_children_recursive`: an early
  return; `NodeData` import).
- **Covered by:** `perf::tests::resolve_visits_follow_the_change` (measured: without 0016 and
  0017 the no-change resolve constructs 30,207 nodes, limit 2). `perf::tests::incremental_matches_fresh`
  guards correctness: a broken skip (one that skipped the document node) failed it at step 0.
- **Rebase risk:** medium. Textually small, but correct only while `propagate_damage_flags`
  stores the subtree's damage union on each element. If upstream changes damage propagation, the
  skip can go silently wrong; `incremental_matches_fresh` is the guard.
- **Drop when:** upstream skips clean subtrees in construction.
- **Look for:** an early return for nodes without `CONSTRUCT_DESCENDENT` in
  `resolve_layout_children_recursive`.

### 0017 Round only the layout that changed

- **File:** `0017-Round-only-the-layout-that-changed.patch` (+138 −3, 5 files).
- **Milestone:** Performance pass (D1).
- **What / why:** `taffy::round_layout` visited every box after each layout pass (10 ms with no
  change at 10,000 rows, as long after a change of one row). A Blitz copy of it (`layout/round.rs`,
  non-`writing-mode` build) skips a subtree whose root's layout did not change since its last
  rounding (`LayoutData::layout_changed`: set when its algorithm runs in `PerformLayout`, by
  `set_unrounded_layout` with a new value and by `unrounded_layout_mut`) and whose parent did not
  move (`LayoutData::rounded_parent_pos`). Visited boxes round exactly as Taffy's.
- **Without it:** every resolve rounds every box (30,206 at 10,000 rows; about 10 ms).
- **Touches:** new `blitz-dom/src/layout/round.rs` (`LayoutPassState::round_layout`,
  `round_layout_inner`, `round_box`: a copy of `taffy::round_layout`'s arithmetic).
  `blitz-dom/src/layout/mod.rs` (`mod round`, non-`writing-mode` only;
  `compute_child_layout_in_current_wm` sets `layout_changed`;
  `LayoutPartialTree::set_unrounded_layout`). `blitz-dom/src/node/element.rs` (`LayoutData`
  fields `layout_changed`, `rounded_parent_pos`; `LayoutData::new`). `blitz-dom/src/node/node.rs`
  (`Node::unrounded_layout_mut`). `blitz-dom/src/resolve.rs` (`resolve_layout` calls
  `state.round_layout` instead of `taffy::round_layout`).
- **Covered by:** `perf::tests::resolve_visits_follow_the_change` (measured: without 0017 the
  no-change resolve rounds 30,206 boxes, limit 0). `perf::tests::incremental_matches_fresh`
  (boxes and pixels equal a fresh document's). Every harness rect and pixel golden also checks
  the rounded layout.
- **Rebase risk:** high. `round_box` copies Taffy's rounding. A Taffy update that changes
  rounding or adds `Layout` fields makes the copy differ silently, and new writes to
  `unrounded_layout` that bypass `set_unrounded_layout` and `unrounded_layout_mut` would miss the
  flag. After a Taffy or layout change, compare `round_box` with `taffy::round_layout` and run
  `incremental_matches_fresh` with more seeds.
- **Drop when:** upstream rounds incrementally (or Taffy gets a skip hook).
- **Look for:** a changed flag on `LayoutData`, or `taffy::round_layout` with a way to skip
  subtrees; `resolve_layout` no longer calling `taffy::round_layout` on the whole tree.

### 0018 Keep the rounded layout of subtrees moved by whole pixels

- **File:** `0018-Keep-the-rounded-layout-of-subtrees-moved-by-whole-p.patch` (+10 −3, 1 file).
- **Milestone:** Performance pass (D1).
- **What / why:** On top of 0017: a subtree whose parent moved by whole pixels in both axes keeps
  its rounded layout too (rounding commutes with an integral shift; the shifted f32 sums may
  differ by ulps, which only matters for an edge within an ulp of a half pixel). Inserting a
  20 px row in 10,000 rows in 100 groups rounds 156 boxes instead of 15,105. A fractional shift
  still rounds again.
- **Without it:** inserting a row rounds again every following row with its subtree.
- **Touches:** `blitz-dom/src/layout/round.rs` (`round_layout_inner`; our file from 0017).
- **Covered by:** `perf::tests::resolve_visits_follow_the_change` (measured: without 0018 the
  insert rounds 15,105 boxes, limit 400). `perf::tests::incremental_matches_fresh` (half its
  runs use rows of a fractional height).
- **Rebase risk:** low. It only changes our own file.
- **Drop when:** with 0017; drop alone if upstream wants bit-exact rounding of shifted subtrees.
- **Look for:** nothing separate: it goes with 0017.

### 0019 Paint and hit-test an out-of-flow box in the stacking context it is in

- **File:** `0019-Paint-and-hit-test-an-out-of-flow-box-in-the-stackin.patch` (+391 −33, 5 files;
  the code +234 −33, the rest its test).
- **Milestone:** desktop work queue Q1.
- **What / why:** An out-of-flow box was painted and hit-tested by its containing block. CSS 2.1
  Appendix E paints it in its nearest ancestor stacking context, so where a stacking context lies
  between the box and its containing block the box left it: a `position: fixed` backdrop inside
  a fixed, z-indexed modal layer was hoisted to the root's stacking context, under the layer (a
  click on the backdrop hit the layer) and competing with the layer's siblings by its own
  z-index; an absolute box inside an `opacity` group painted without the opacity. Now that
  stacking context *adopts* the box (`BaseDocument::stacking_context_between`): its layout
  parent's pass lists it for the stacking context (z-index 0 at the positioned paint level in
  tree order, other z-indices in its z-sorted list; `HoistedPaintChild::adopted` keeps a z-index-0
  entry from being lifted into a positioned box on the way) and the containing block skips it.
  Its offset is the difference of the two boxes' offsets from the root (`hoisted_child_position`,
  new `offset_from_root`): no transformed box lies between them, as a transformed box contains
  every positioned descendant. A node that paints an adopted box, or paints one that does, gets
  `NodeFlags::PAINTS_ADOPTED_BOXES`; the box lies outside its overflow, so `hit_inner` and the
  paint cull (`blitz-paint` `render_element`) do not stop at its bounds. `hit_inner` places an
  out-of-flow paint child by `lifted_paint_offset` when its containing block is not the painter.
- **Without it:** the modal layer shape (fixed z-indexed layer, fixed backdrop and box inside)
  takes every click on its backdrop and box; a fixed child's z-index escapes its layer.
- **Touches:** `blitz-dom/src/layout/paint_tree.rs` (module docs; `hoisted_child_position`; new
  `offset_from_root`; `HoistedPaintChild` field `adopted`; `build_paint_tree_impl`: the adopted
  branch of the children loop, the containing block's filter, the layer-root lift, the flag;
  `attach_hoisted_past_parent`; new `build_out_of_flow`, `take_adopted`,
  `stacking_context_between`, `Node::is_adopted_by`). `blitz-dom/src/node/node.rs` (`NodeFlags`
  bit `PAINTS_ADOPTED_BOXES` and `paints_adopted_boxes`; `hit_inner`: the early-out and the
  out-of-flow child offset). `blitz-paint/src/render.rs` (`render_element`, the cull).
  `tests/blitz-tests/tests/fixed_in_stacking_context.rs` (new), `all.rs`.
- **Covered by:** `tests/blitz/queue/fixed.scm` on `tests/blitz/queue/shapes.roc` (`expect
  visible #layer-ok`, a click on it and a `pointer` on `#layer-backdrop`). **Measured**
  (2026-11-23, a build without 0019–0022): they fail (the centre of `#layer-ok` hits `div#layer`).
  blitz-tests `fixed_in_stacking_context` (7 tests; 4 fail without it: the layer's hits, a fixed
  box above its layer's sibling, the opacity group).
- **Rebase risk:** high. `build_paint_tree_impl` and `hit_inner` are under active upstream work
  (incremental paint tree, stacking contexts), and the adopted entries must replay through
  `sc_contribution_cache` like any other.
- **Drop when:** upstream paints out-of-flow boxes in their nearest stacking context.
- **Look for:** in `paint_tree.rs`, out-of-flow boxes no longer owned by their containing block
  alone (a check for a stacking context between the box and its containing block).
- **Limits:** clips were not adjusted here (an adopted box was clipped by the clips of the
  stacking context that paints it) and an opacity group was clipped to its border box: 0025–0027
  fix both. The flag's walk is conservative: an ancestor of an adopting stacking context may be
  flagged too (only hit testing, culling and, since 0025, a few clip layers pushed again cost).

### 0020 Keep fixed boxes in the viewport when the document scrolls

- **File:** `0020-Keep-fixed-boxes-in-the-viewport-when-the-document-s.patch` (+81 −5, 5 files;
  the code +12 −3).
- **Milestone:** desktop work queue Q1 (found while testing 0019).
- **What / why:** Painting and hit testing cancel the viewport scroll for a fixed box contained by
  the root element, but they recognised the root element as the box without a containing block;
  its layout parent is the document node. So a z-indexed fixed box scrolled away with the
  document when painted, and every fixed box was hit at its unscrolled place: on a scrolled
  page a click on a fixed header missed it. New `Node::is_root_element_box` (its containing block
  is the document node, or it has none) decides it in `hoisted_child_position`, 0019's
  `offset_from_root` and `hit_inner`. Upstream's
  `fixed_boxes_scroll_only_with_a_non_viewport_containing_block` passed client coordinates to
  the hit test after a viewport scroll (which matched the old behaviour only); hit testing takes
  page coordinates, as pointer events give them, so the test adds the scroll.
- **Without it:** on a scrolled page, z-indexed fixed boxes scroll away and fixed boxes are hit
  where they would be unscrolled.
- **Touches:** `blitz-dom/src/node/node.rs` (new `Node::is_root_element_box`; `hit_inner`).
  `blitz-dom/src/layout/paint_tree.rs` (`hoisted_child_position`, `offset_from_root`).
  `tests/blitz-tests/tests/fixed_viewport_scroll.rs` (new), `paint_tree_incremental.rs`
  (the last two assertions of the test above), `all.rs`.
- **Covered by:** `tests/blitz/queue/fixed.scm`: the pixel golden `goldens/fixed-scrolled.png`
  (the blue bar at the top after `wheel #tall 300`). **Measured** (2026-11-23, without 0020 and
  0021): the golden fails (12,023 pixels differ: the bar scrolled away); the click on `#bar-btn`
  passes there only because 0021's old rect and the old hit test are wrong by the same scroll.
  blitz-tests `fixed_viewport_scroll` (3 tests, all fail without it).
- **Rebase risk:** low. Four call sites of one predicate.
- **Drop when:** upstream keeps fixed boxes in a scrolled viewport for hit testing and z-indexed
  painting.
- **Look for:** the root-element test in `hoisted_child_position` and `hit_inner` no longer
  `containing_block().is_none()`. `blitz-paint`'s `debug_overlay.rs` has the same test (not
  changed: a debug overlay).

### 0021 getBoundingClientRect: apply transforms, keep fixed boxes in the viewport

- **File:** `0021-getBoundingClientRect-apply-transforms-keep-fixed-bo.patch` (+176 −23, 3
  files; the code +91 −23).
- **Milestone:** desktop work queue Q1 (the "transformed fixed box" of M5).
- **What / why:** `get_client_bounding_rect` summed the offsets on the containing-block chain and
  ignored CSS transforms: a dialog centred with `top: 50%; left: 50%; transform:
  translate(-50%, -50%)` reported its box and its buttons' half its size down and right of
  where it paints. Hit testing was right (it applies transforms); everything that aims at the
  rect missed: the harness's click at an element's centre (the M5 symptom: "a click on the
  painted OK button hit the backdrop"), AccessKit bounds, pointer event offsets (`OX OY`), a
  popup placed beside an element. CSSOM View defines the rect as the bounding box of the border
  box with transforms applied. New `BaseDocument::border_box_to_document` composes the offsets
  between the transformed boxes on the chain with their transforms (stored in device pixels:
  the translation is scaled back to CSS pixels); `get_client_bounding_rect` and the inline
  fragment rects (`node_client_rects`) give the bounding box of the mapped rect. Without
  transforms the result is unchanged. A fixed box contained by the root element stays in the
  viewport (as painting and hit testing keep it, 0020): its rect no longer moves up by the
  viewport scroll.
- **Without it:** a transformed element's (or a transformed element's descendant's) rect is
  off; a fixed box's rect moves with the viewport scroll.
- **Touches:** `blitz-dom/src/document.rs` (new `border_box_origin`, `border_box_to_document`,
  `client_bounding_box`; `get_client_bounding_rect`; `inline_fragment_rects`).
  `tests/blitz-tests/tests/bounding_rect_transform.rs` (new), `all.rs`.
- **Covered by:** `tests/blitz/queue/fixed.scm` (`expect rect #centred 78 97.5 244 105`, the
  clicks on `#centred-ok` and `#centred-cancel`, `expect rect #bar 0 0 400 32` after the
  scroll). **Measured** (2026-11-23, without 0021): the rect is `200 150` (untransformed) and
  the centre of `#centred-ok` hits `div#centred-backdrop`. blitz-tests `bounding_rect_transform`
  (4 tests, all fail without it).
- **Rebase risk:** medium. `get_client_bounding_rect` and `physical_unrounded_geometry` (which
  it uses, both builds) change with upstream's writing-mode work.
- **Drop when:** upstream's `get_client_bounding_rect` applies transforms.
- **Look for:** transforms in `get_client_bounding_rect`.

### 0022 Dispatch no click to a disabled form control or inside one

- **File:** `0022-Dispatch-no-click-to-a-disabled-form-control-or-insi.patch` (+153 −5, 5 files;
  the code +28 −5).
- **Milestone:** desktop work queue Q2.
- **What / why:** Blitz dispatched `click` to a disabled button and to what is inside it (it only
  skipped the default action), so an app's click handler ran; browsers dispatch none (HTML: a
  disabled form control prevents click events queued on the user interaction task source from
  being dispatched on it; browsers apply it to its descendants too). New
  `BaseDocument::is_in_disabled_form_control`: the target or an ancestor is a `button`, `input`,
  `select` or `textarea` with a `disabled` attribute (what `:disabled` matches, the same set as
  0007's focusability). `handle_pointerup` queues no click for such a target, so no activation
  behaviour and no `dblclick`; pointer events are still dispatched, as in browsers. 0009's
  keyboard activation uses the same test (before: the target's own attribute; a focused control
  cannot be disabled with 0007, unless it was disabled after it got the focus). This replaces
  the router's workaround (`router.rs` dropped `click`/`dblclick` on such a chain), removed.
- **Without it:** a disabled button's click handler (and its ancestors') runs.
- **Touches:** `blitz-dom/src/form.rs` (new `BaseDocument::is_in_disabled_form_control`).
  `blitz-dom/src/events/pointer.rs` (`handle_pointerup`). `blitz-dom/src/events/keyboard.rs`
  (`handle_activation_key`, from 0009). `tests/blitz-tests/tests/disabled_click.rs` (new),
  `all.rs`.
- **Covered by:** `tests/blitz/queue/disabled.scm` (the disabled button, its text, a double
  click, a disabled checkbox; the clickable card around them) and `tests/blitz/m3/textsync.scm`
  step 7. **Measured** (2026-11-23, without 0022): both fail (`off|card` logged; `count 101`).
  blitz-tests `disabled_click` (4 tests; 3 fail without it, the fourth guards the keyboard
  path).
- **Rebase risk:** low. One condition in `handle_pointerup`, one helper.
- **Drop when:** upstream suppresses clicks on disabled controls.
- **Look for:** a disabled check before `queue_ua_event(target, DomEventData::Click(..))` in
  `handle_pointerup`. If upstream has it and the router still had a workaround, nothing would
  double; with neither, `queue/disabled` fails.
- **Fieldsets:** 0023 makes a control in a disabled `fieldset` disabled; this test then reads
  its state, so it gets no click either.

### 0023 Disable the form controls inside a disabled fieldset

- **File:** `0023-Disable-the-form-controls-inside-a-disabled-fieldset.patch` (+477 −31, 8
  files; the code +215 −31).
- **Milestone:** desktop work queue Q2d.
- **What / why:** HTML: a form control is disabled when it has a `disabled` attribute or is
  inside a `fieldset` with one, except inside that fieldset's first `legend` child; such a
  fieldset, and a fieldset inside it, is a disabled fieldset (`:disabled`). Blitz disabled a
  control by its own attribute only, so a control in a disabled fieldset matched `:enabled`,
  took the focus (Tab, a click, which also moved its caret) and got clicks. The element state
  (`ElementState::DISABLED`/`ENABLED`, what Stylo's `:disabled`/`:enabled` match) is now the one
  record of "actually disabled", kept for `button`, `input`, `select`, `textarea` and `fieldset`
  (`ElementData::has_disabled_state`, `is_actually_disabled`). New
  `BaseDocument::update_disabled_states` recomputes it for a subtree from the attributes and the
  disabled fieldsets above (`is_disabled_by_fieldset`), snapshotting each changed element in the
  document first, so Stylo restyles only what depends on the state. The mutator calls it where
  the state can change: a `disabled` attribute set or removed (a fieldset's: its subtree), a
  node inserted, moved or removed under a disabled fieldset or a `legend` child of one (its
  first legend may change; `disabled_scope`, read before and after the move, keeps the walk to
  the nodes involved: one ancestor walk per inserted node), a clone. Everything else reads the
  state: focusability (`flush_is_focussable`, so 0007's attribute test is now the state: a
  `disabled` attribute on a `div` no longer makes it unfocusable, as in browsers), the
  pointerdown's click target (no focus, caret or selection), click suppression (0022; the
  fieldset itself is no such control, its other content gets clicks, as in browsers), the
  AccessKit disabled flag (0011's line) and form submission (disabled controls are left out).
- **Without it:** a control in a disabled fieldset is enabled for everything; the router's
  removed workaround (Q2) had disabled clicks on anything inside one, which browsers do not.
- **Touches:** `blitz-dom/src/form.rs` (`is_in_disabled_form_control`; new `DisabledScope`,
  `is_disabled_by_fieldset`, `update_disabled_states`, `disabled_scope`,
  `update_disabled_scope`; the disabled test of form submission). `blitz-dom/src/mutator.rs`
  (`deep_clone_node`, `set_attribute`, `clear_attribute`, `remove_node`,
  `remove_and_drop_node_with`, `add_children_to_parent`). `blitz-dom/src/node/element.rs`
  (`ElementData::new`: the state is set before the focusability; `can_be_disabled` beside the
  new `has_disabled_state` and `is_actually_disabled`; `flush_is_focussable`).
  `blitz-dom/src/node/node.rs` (`disable`, `enable`). `blitz-dom/src/events/pointer.rs`
  (`handle_pointerdown`, `ClickTarget::Disabled`). `blitz-dom/src/accessibility.rs` (the
  disabled flag). `tests/blitz-tests/tests/fieldset_disabled.rs` (new), `all.rs`.
- **Covered by:** `tests/blitz/queue/fieldset.scm` (app `queue/fieldset.roc`): `:disabled` on
  the controls and the fieldset, the legend's button enabled, no click on a disabled button, no
  focus from a click on a disabled field, Tab skips them, a button inserted while the fieldset is
  disabled is disabled, the fieldset enabled from the model (`:enabled`, click, focus, Tab) and
  disabled again. **Measured** (2026-11-23, without 0023 and 0024): the script fails at its first line
  (`#in-btn` is `rgb(0, 90, 0)`, `:enabled`), and a click on it logs `in|fs`. blitz-tests
  `fieldset_disabled` (7 tests; without the patch 6 fail, the seventh (a clone) guards the
  clone path).
- **Rebase risk:** medium. The hooks sit in `add_children_to_parent`, `remove_node` and the
  attribute functions of `mutator.rs`, which upstream edits often; the rest is new code.
- **Drop when:** upstream disables the controls of a disabled fieldset.
- **Look for:** `fieldset` and `legend` in `form.rs` or `mutator.rs`; `:disabled` on a control
  inside `<fieldset disabled>` in upstream's tests.
- **Not covered:** `optgroup` and `option` (an option in a disabled `optgroup`): Blitz has no
  `<select>` popup; the AccessKit flag of a disabled `option` still reads its own attribute.

### 0024 Leave comments out of the AccessKit tree; elements with no role are generic

- **File:** `0024-Leave-comments-out-of-the-AccessKit-tree-elements-wi.patch` (+114 −36, 5
  files; the code +9 −2).
- **Milestone:** desktop work queue Q3 (a).
- **What / why:** Every DOM node that was neither an element nor a text node, so every comment,
  became an AccessKit node of role `Unknown`, and so did every element with no role of its own
  (`span`, `body`, `html`, custom elements). AccessKit's adapters keep `Unknown` nodes: AT-SPI
  showed an "unknown" object for each (29 in the widgets app), and a culled list, whose rows
  have comment markers between them, read as rows and unknown objects in turn. These were the
  "unknown nodes" that M6 deviation (4) took for the `aria-hidden` spacers. A comment now has no
  node; an element with no role is `GenericContainer` (HTML-AAM: `generic`, or no corresponding
  role), which AccessKit's filter leaves out, giving its children to its parent, as browsers
  do. `aria-hidden="true"` needed no change: upstream Blitz sets the hidden flag,
  and `accesskit_consumer::common_filter`, which every adapter uses, leaves the subtree out
  (checked: the spacers never reached AT-SPI). Three upstream tests found a hidden `div` by its
  role (no node of role `GenericContainer`); they find it by id now, since `html` and `body` are
  generic containers too. The roles test expects no `Unknown` element.
- **Without it:** junk "unknown" objects on AT-SPI around and between real ones.
- **Touches:** `blitz-dom/src/accessibility.rs` (`build_accessibility_tree`'s visit;
  `build_accessibility_node`'s role fallback). `tests/blitz-tests/tests/accessibility_generic.rs`
  (new), `accessibility_hidden.rs`, `accessibility_roles.rs`, `all.rs`.
- **Covered by:** the a11y check (widgets: no object of role unknown; the table's children are
  table rows only, so neither its comments nor its `aria-hidden` spacers). **Measured**
  (2026-11-23, without 0023 and 0024): 29 unknown objects, the table's children alternate rows and
  unknown objects. blitz-tests `accessibility_generic` (4 tests; 3 fail without it, the fourth
  guards the hidden flag).
- **Rebase risk:** low. Two lines; the upstream tests it edits may change.
- **Drop when:** upstream skips comments and maps role-less elements to a generic role.
- **Look for:** the `unwrap_or(Role::Unknown)` in `build_accessibility_node`; a `Comment` test
  in `build_accessibility_tree`.

### 0025 Clip a box by the clips of its containing-block chain when painting

- **File:** `0025-Clip-a-box-by-the-clips-of-its-containing-block-chai.patch` (+716 −99, 7
  files; the code +548 −99, much of it `render_element` reshaped and docs; the rest its test).
- **Milestone:** desktop work queue Q2b.
- **What / why:** Blitz pushed an overflow clip as a layer around the contents of the box that
  clips, so a box was clipped by the clips of the boxes that paint it. A browser clips a box by
  the boxes on its containing-block chain that clip their contents (CSS Overflow 3; the clip
  trees of Chromium and Gecko). They differ wherever the paint tree leaves that chain: since
  0019 a fixed backdrop in a small fixed layer that clips was cut to the layer, and a z-indexed
  box in a static box that clips escaped the clip (the root's stacking context paints it; also
  before 0019). Now the painter keeps a stack of the layers it pushed (`blitz-paint`'s new
  `clips.rs`, `ClipStack`): overflow clips, each named by the box that clips, and effects
  (opacity, filters, masks, clip paths, blending, the `clip` property). Before it paints a box it
  pops and pushes clips until the clips in force are exactly the box's chain
  (`blitz_dom::next_clip` from the box's containing block, stopping at the painter, whose
  contents' clips it knows); a child laid out against its painter shares them at no cost. An
  effect applies to all its box paints, so the clips below it stay in force inside it: a box
  with `PAINTS_ADOPTED_BOXES` pops the clips above the enclosing effect before pushing an effect,
  and they are pushed again inside where needed (an adopted box's chain is a prefix of its
  painter's, so nothing else needs this). The visible region used for culling follows the same
  chain (`ClipRef`). A box that clips and is not painted yet when a box lifted past it needs its
  clip (z-index −1) is placed as its painter places hoisted children (no transform can lie
  between them). `Node::content_clip_axes` / `clips_contents` (new, `paint_tree.rs`) are the one
  rule of which boxes clip, used by painting (`should_clip_node`) and hit testing (0026).
- **Without it:** a fixed backdrop or dropdown inside a small layer that clips is cut to the
  layer; a `relative z-10` box inside an `overflow-hidden` card overflows the card.
- **Touches:** `blitz-dom/src/layout/paint_tree.rs` (module docs; new `ClipStep`, `next_clip`,
  `Node::content_clip_axes`, `Node::clips_contents`), `blitz-dom/src/lib.rs` (exports).
  `blitz-paint/src/clips.rs` (new), `lib.rs`. `blitz-paint/src/render.rs` (`BlitzDomPainter`
  field `clips`; `paint_scene`; new `clip_target`, `clip_on_chain`, `add_clip_node`,
  `enter_effect`, `with_effect_layer`, `push_effect_layer`, `pop_effect_layer`;
  `should_clip_node`; `render_element`: the clip argument, the content clip, every effect layer
  and the overflow clip layer; `render_node`; `draw_children`).
  `tests/blitz-tests/tests/clip_chain.rs` (new), `all.rs`.
- **Covered by:** `tests/blitz/queue/clips.scm` on `queue/clips.roc` (the pixel goldens
  `clips.png`, `clips-layer.png`). **Measured** (2026-11-23, without 0025–0027): the backdrop
  is cut to the layer (117,500 pixels of `clips-layer.png` differ), the z-indexed box overflows
  its clip. blitz-tests `clip_chain` (6 paint tests, all fail without it: the layer's backdrop,
  the z-indexed box with z-index 1 and −1, an adopted box below a static clip, and a clip, a
  transform and a scroll container on the containing-block chain).
- **Rebase risk:** high. `render_element` is upstream's busiest paint function; every new layer
  upstream adds there must be pushed through `push_effect_layer` (or it would trap clips under
  it), and a new place that draws must set the clips first.
- **Drop when:** upstream clips by the containing-block chain (a clip tree or clip chains).
- **Look for:** `render_element` no longer pushing the overflow clip around `draw_children`; a
  per-item clip (chain) in `blitz-paint`.
- **Limits:** the clip region is the padding box (rounded) on both axes when both clip (one
  axis since 0030; hit testing clips per axis). (Body's `overflow` is propagated to the viewport since 0029.) Splitting a clip layer around an escaping box (pop, paint it, push again)
  splits Vello's clip group, so a later `mix-blend-mode` sibling blends only with what was
  painted since (Vello clip layers isolate their content anyway).

### 0026 Hit testing: clip a box by the clips of its containing-block chain

- **File:** `0026-Hit-testing-clip-a-box-by-the-clips-of-its-containin.patch` (+236 −31, 3
  files; the code +168 −31).
- **Milestone:** desktop work queue Q2b.
- **What / why:** Hit testing clipped only line boxes and in-flow children (0008); out-of-flow
  children and z-indexed boxes were never clipped, so a point outside a box that clips hit an
  absolute box it contains (a `relative overflow-hidden` card's cut-off dropdown, a carousel's
  hidden slides) or a z-indexed box inside it, where nothing is painted. A box is now hit only
  where the point is inside every clip of its containing-block chain, the rule painting follows
  (0025): `hit_inner` carries `clipped` (the point is outside a clip of this node); a child laid
  out against the node shares the node's contents' answer; for any other child `HitClips` walks
  the chain (`next_clip`) and maps the point into each box that clips once per hit test
  (`point_in`, down the containing-block chain as hit testing places boxes, a fixed box against
  the viewport kept in place). A clipped node is still tested for the adopted boxes it paints.
  The clip is the padding box on the axes of `content_clip_axes`, so `contain: paint`, images
  and text inputs clip hits too, and the root element does not.
- **Without it:** clicks land on clipped, invisible parts of absolute and z-indexed boxes.
- **Touches:** `blitz-dom/src/node/node.rs` (`hit`, `hit_inner`: the early return, the
  scrollbar and self tests, the three child loops, the inline test; new `to_hit_coordinates`,
  `clips_hit_point`, `HitClips`). `blitz-dom/src/document.rs` (`hit_with_scrollbar`).
  `tests/blitz-tests/tests/clip_chain.rs`.
- **Covered by:** `tests/blitz/queue/clips.scm` (the `pointer` lines outside each clip).
  **Measured** (2026-11-23, without 0026–0027): the z-indexed box and the absolute box in a
  positioned box that clips log clicks outside their clips. blitz-tests `clip_chain` (4 hit
  tests; 3 fail without it, `fixed_backdrop_is_hit_outside_its_layers_clip` guards 0019's hits).
- **Rebase risk:** medium. `hit_inner` is under upstream work (0008, 0019, 0020 edit it too).
- **Drop when:** upstream hit-tests with the clips of the containing-block chain.
- **Look for:** `HitClips`; out-of-flow children tested against the clips of their chain.

### 0027 Paint an opacity group without clipping it to its border box

- **File:** `0027-Paint-an-opacity-group-without-clipping-it-to-its-bo.patch` (+131 −12, 4
  files; the code +54 −10).
- **Milestone:** desktop work queue Q2c.
- **What / why:** The layer of an `opacity` (or `filter`) group was clipped to the border box
  (an upstream TODO), so what the group paints outside its box was lost: in-flow overflow, and
  the boxes its stacking context adopts (0019) outside it. A browser applies opacity and filters
  to all the group paints. The layer now covers the border box, the scrollable overflow and the
  boxes the stacking context lifts (`hoisted_content_bbox`), within the visible region under
  the clips in force; for a box with `PAINTS_ADOPTED_BOXES`, the whole visible region (in
  scene coordinates, as the blend layer already did). The clips are set to the effect's base
  (0025) before the bounds are taken. A backdrop filter keeps the border box (it filters the
  backdrop there).
- **Without it:** an absolute box escaping an opacity group, or content overflowing it, is not
  painted.
- **Touches:** `blitz-paint/src/render.rs` (`render_element`, the opacity/filter layer),
  `blitz-paint/src/clips.rs` (`innermost_rect`). `tests/blitz-tests/tests/clip_chain.rs`,
  `fixed_in_stacking_context.rs` (a comment).
- **Covered by:** `tests/blitz/queue/clips.scm`: the escaped box in the pixel goldens.
  **Measured** (2026-11-23, without 0027): 3,600 pixels of each golden differ (the box is
  missing). blitz-tests `clip_chain` (3 tests; 2 fail without it, the third guards that a group
  inside a clip stays clipped).
- **Rebase risk:** medium (the same lines as 0025).
- **Drop when:** upstream's TODO in `render_element` ("allow layers with opacity to be
  unclipped") is done.
- **Look for:** the opacity layer's shape no longer `effect_layer_clip` of the border box.
- **Limits:** outlines and outer box shadows are inside the opacity layer since 0028.

### 0028 Paint the outline and the outer box shadow inside the effect layers

- **File:** `0028-Paint-the-outline-and-the-outer-box-shadow-inside-th.patch` (+129 −8, 4 files;
  the code +45 −8).
- **Milestone:** desktop work queue Q2e.
- **What / why:** Blitz drew a box's outline and outer box shadow before it pushed the
  clip-path, mask, opacity and filter layers, so none applied to them: an `opacity: 0.5`
  card's shadow was painted at full strength, a `clip-path` did not clip the outline or the
  shadow. CSS Color 4 (`opacity`: the element rendered offscreen and blended as a whole) and CSS
  Masking 1 (§1.1: clipping applies to the element's "content, background, borders, text
  decoration, outline and visible scrolling mechanism ... and those of its descendants"; §2: the
  element is drawn on a temporary canvas, then filter effects, clipping, masking and opacity
  apply) put them inside. They are now drawn first inside the opacity and filter layer (under
  the box's own clips, before the background); its bounds grow by `outset_ink_rect` (the
  outline width, each outer shadow's offset, spread and three standard deviations of blur).
  The mask hides a shadow outside the mask painting area (the border box), as the default
  `mask-clip` says. The CSS `clip` and blend layers already wrapped them.
- **Without it:** translucent cards with full-strength shadows; shadows and focus outlines
  escape `clip-path` and masks.
- **Touches:** `blitz-paint/src/render.rs` (`render_element`: `draw_outset`, the effect
  layer's bounds and closure). `blitz-paint/src/render/box_shadow.rs` (new
  `outset_ink_rect`). `tests/blitz-tests/tests/outset_effects.rs` (new), `all.rs`.
- **Covered by:** `tests/blitz/queue/effects.scm` (app `queue/effects.roc`, the pixel golden
  `goldens/effects.png`: the faded card's shadow and outline at half strength, the clipped and
  masked cards without them). **Measured** (2026-11-23, without 0028's code): 8,052 pixels of
  the golden differ. blitz-tests `outset_effects` (5 tests; 4 fail without it, one guards the
  plain shadow and outline).
- **Rebase risk:** medium (`render_element`, the same lines as 0025 and 0027).
- **Drop when:** upstream draws the outline and outer shadow inside the effect layers.
- **Look for:** `draw_outline` / `draw_outset_box_shadow` called after the opacity layer push.
- **Limits:** with a `backdrop-filter` the layer is the border box (it filters the backdrop
  there), so that box's outline and shadow stay outside it, without its opacity and filter
  (inside its clip path and mask); an element whose shadow alone is in view is still culled
  by its border box and overflow (upstream's cull). Both fixed by 0048.

### 0029 Apply the root's or the body's overflow to the viewport

- **File:** `0029-Apply-the-root-s-or-the-body-s-overflow-to-the-viewp.patch` (+251 −26, 8
  files; the code +146 −26).
- **Milestone:** desktop work queue Q2f.
- **What / why:** CSS Overflow 3 §3.1.4 ("overflow viewport propagation"): "UAs must apply the
  overflow values set on the root element to the viewport"; when the root is an HTML `html`
  element with `visible` on both axes and a `body` child that is not `display: none`, "user
  agents must instead apply the overflow values of the first such child element to the
  viewport. The element from which the value is propagated must then have a used overflow
  value of visible"; `visible` on the viewport is `auto`; containment on `html` or `body`
  turns the body case off. Blitz did none of it: `body { overflow: hidden }` clipped at the
  body's box (since 0025 also its z-indexed boxes), the body was a scroll container, and the
  viewport scrolled by wheel whatever the root's or body's `overflow`.
  `Node::propagates_overflow_to_viewport` (which element), `Node::used_overflow` (`visible` for
  it), read by `content_clip_axes` (painting and hit testing), `is_paint_layer_root`, scroll
  ranges, `is_scroll_container`, scrollbars, touch panning and Taffy
  (`StyleFlags::OVERFLOW_PROPAGATED` in `stylo_taffy`'s wrapper). The viewport's scroll range
  follows `BaseDocument::viewport_overflow`: `hidden` by program only, `clip` not at all.
- **Without it:** a body with `overflow: hidden` cuts its content (and its z-indexed boxes) at
  its own height; the window scrolls by wheel when the app said `hidden`.
- **Touches:** `blitz-dom/src/node/node.rs` (`layout_style`, `is_scroll_container`; new
  `used_overflow`, `propagates_overflow_to_viewport`). `blitz-dom/src/layout/paint_tree.rs`
  (`content_clip_axes`, `is_paint_layer_root`). `blitz-dom/src/scrolling.rs`
  (`node_scroll_range`, `scroll_state`; new `viewport_overflow`). `blitz-dom/src/node/
  scrollbar.rs` (`wants_scrollbar`). `blitz-dom/src/events/pointer.rs` (touch-action panning).
  `stylo_taffy/src/wrapper.rs` (`StyleFlags::OVERFLOW_PROPAGATED`, `overflow`).
  `tests/blitz-tests/tests/overflow_propagation.rs` (new), `all.rs`.
- **Covered by:** `tests/blitz/queue/body.scm` (app `queue/body.roc`: a 100 px body with
  `overflow: hidden`; its boxes hit and painted below it, golden `goldens/body.png`).
  **Measured** (2026-11-23, without 0029's code): no hits (`#tall` hits nothing), 19,361
  pixels of the golden differ. Its wheel line is a guard (the body's own `hidden` also stopped
  that wheel before). blitz-tests `overflow_propagation` (5 tests; 3 fail without it: the
  body's clip and hits, user scrolling of a `hidden` viewport from the body and from the root,
  `clip` against programmatic scrolls; 2 guard: a `visible` viewport scrolls, a contained
  body keeps its clip).
- **Rebase risk:** medium. Every new reader of `overflow` upstream must use `used_overflow`.
- **Drop when:** upstream propagates overflow to the viewport.
- **Look for:** `body` in `scrolling.rs` or a used-overflow helper; a viewport overflow.
- **Limits:** the viewport draws no scrollbars (Blitz's overlay scrollbars are per box,
  behind its `scrollbars` feature), as before (see "Not patched"). A change of the root's
  `overflow` or `contain` alone that moves the propagation does lay the body out again (the
  root's damage reaches it; measured 2026-11-24 in Q3g with `hidden`, `clip`, `contain:
  paint` and back): an earlier note here said it did not.

### 0030 Paint overflow: clip on one axis clipped in that axis only

- **File:** `0030-Paint-overflow-clip-on-one-axis-clipped-in-that-axis.patch` (+75 −0, 3 files;
  the code +10).
- **Milestone:** desktop work queue Q2h.
- **What / why:** CSS Overflow 3 §3.1: `overflow-x` is "the handling of overflow in the
  horizontal axis (i.e., overflow from the left and right sides of the box)", `overflow-y` the
  vertical; `visible` computes to `auto` only "if the other axis specifies a scrollable value",
  so `overflow-x: clip; overflow-y: visible` stays as specified and clips horizontally only.
  Blitz painted the (rounded) padding box clip on both axes when either clipped (hit testing
  was per axis already). The clip of a box that clips on one axis is now its padding box grown
  by 1e7 px along the other axis (within f32 geometry), not rounded; the visible region used
  for culling follows.
- **Without it:** a one-axis `overflow: clip` (a carousel row, a sticky trap) cuts the other
  axis too.
- **Touches:** `blitz-paint/src/render.rs` (`add_clip_node`). `tests/blitz-tests/tests/
  one_axis_clip.rs` (new), `all.rs`.
- **Covered by:** `tests/blitz/queue/effects.scm` (the two blue boxes in
  `goldens/effects.png`). **Measured** (2026-11-23, without 0030's code): 6,000 pixels differ.
  blitz-tests `one_axis_clip` (3 tests; 2 fail without it, one guards both axes).
- **Rebase risk:** low (one branch in `add_clip_node`).
- **Drop when:** upstream clips per axis when painting.
- **Look for:** `content_clip_axes` (or overflow per axis) read in `add_clip_node`.
- **Limits:** `overflow-clip-margin` is still not supported (upstream).

### 0031 Focus from code only a focusable area; tell it from sequentially focusable

- **File:** `0031-Focus-from-code-only-a-focusable-area-tell-it-from-s.patch` (+140 −25, 6
  files; the code +63 −25).
- **Milestone:** desktop work queue Q3a.
- **What / why:** HTML has two notions: a *focusable area* (among its criteria: "the element's
  tabindex value is non-null, or the element is determined by the user agent to be focusable"
  and "the element is not actually disabled") and a *sequentially focusable* one (also in the
  Tab order). The focusing steps (run by `focus()`): "If new focus target is not a focusable
  area, then set new focus target to the result of getting the focusable area for new focus
  target ... If new focus target is null: ... return." Blitz had one flag, `is_focussable`
  ("in the Tab order"), and `set_focus_to` checked nothing: `Ctx.focus!` and AccessKit's Focus
  action focused a disabled control, and only Tab-order elements offered the Focus action (not
  a `tabindex="-1"` dialog box). `ElementData::is_focusable_area` is kept by
  `flush_is_focussable` beside `is_focussable` (a sub-document and a custom widget, which take
  the focus on pointerdown, are focusable areas; a custom widget is not in the Tab order);
  `set_focus_to` returns false and changes nothing for a node that is not one; the AccessKit
  Focus action follows it. Tab, and which element a click focuses (the nearest sequentially
  focusable one; "click focusable" is the user agent's to decide in HTML), are unchanged.
- **Without it:** `Ctx.focus!("#save")` on a disabled Save button focuses it; a screen reader
  cannot focus a `tabindex="-1"` element.
- **Touches:** `blitz-dom/src/node/element.rs` (`ElementData::is_focusable_area`, its `Debug`,
  `Clone`, `new`; `flush_is_focussable`). `blitz-dom/src/node/node.rs` (new
  `Node::is_focusable_area`). `blitz-dom/src/document.rs` (`set_focus_to`).
  `blitz-dom/src/accessibility.rs` (the Focus action). `tests/blitz-tests/tests/
  focusable_area.rs` (new), `all.rs`.
- **Covered by:** `tests/blitz/queue/focus.scm` (app `queue/focus.roc`: `Ctx.focus!` on a
  disabled button and on a disabled field does nothing; on a `tabindex="-1"` box it focuses).
  **Measured** (2026-11-23, without 0031–0032's code): the disabled button and the disabled
  field take the focus. blitz-tests `focusable_area` (3 tests; 2 fail without it, the third
  guards `tabindex="-1"` and Tab). The host: `ui.rs` (`focus_node`, `apply_focus`) already went
  through `set_focus_to`; a refusal changes nothing and sends no event, and `Ctx.focus!` has no
  reply, as `focus()` returns nothing on the web.
- **Rebase risk:** low (one flag beside `is_focussable`, one check).
- **Drop when:** upstream separates the two notions and checks in its focusing path.
- **Look for:** a second focusability flag in `ElementData`; a check in `set_focus_to`.
- **Limits:** "being rendered" and "inert" are not checked (fixed by 0050). `autofocus` still
  needs a sequentially focusable element (fixed by 0062).

### 0032 Move the focus away from an element that stops being focusable

- **File:** `0032-Move-the-focus-away-from-an-element-that-stops-being.patch` (+118 −0, 4 files;
  the code +22).
- **Milestone:** desktop work queue Q3b.
- **What / why:** HTML, "update the rendering": "For each doc of docs, if the focused area of
  doc is not a focusable area, then run the focusing steps for doc's viewport ... It might
  also happen to an input element when the element gets disabled. This will usually fire blur
  events, and possibly change events." Blitz kept the focus on a control disabled while
  focused (or put in a disabled fieldset, or whose `tabindex` was removed). New
  `BaseDocument::run_focus_fixup` clears the focus of a node that is not a focusable area
  (0031), queueing `change` (an edited text field), `blur` and `focusout`;
  `DocumentMutator::flush` runs it after each batch of mutations, where focusability changes.
  A removed focused element still loses the focus at once without events (HTML's synchronous
  fixup). The host dispatches what Blitz queued while ops were applied after the events
  already queued (`ui.rs` `flush_queued_events`), so the `blur` does not wait for the next
  input event.
- **Without it:** a field the app disables keeps the focus, the caret and the keys.
- **Touches:** `blitz-dom/src/document.rs` (new `run_focus_fixup`). `blitz-dom/src/
  mutator.rs` (`flush`). `tests/blitz-tests/tests/focus_fixup.rs` (new), `all.rs`.
- **Covered by:** `tests/blitz/queue/focus.scm` (Enter disables the focused field: `nofocus`,
  the app's `blur` handler runs, after the `change` Enter commits, with only the key's down
  sent). **Measured** (2026-11-23): without 0032's code the field keeps the focus and no
  `blur` reaches the app; with the host's `flush_queued_events` calls removed (a mutant) the
  `blur` does not arrive with the update. blitz-tests `focus_fixup` (5 tests; 4 fail without
  it, one guards changes that keep focusability).
- **Rebase risk:** low.
- **Drop when:** upstream runs a focus fixup.
- **Look for:** a focusability check of the focused node in `resolve` or the mutator.
- **Limits:** run at mutation time, not at the next rendering update as HTML words it (the
  same frame for an embedder; focusability only changes by mutations in Blitz).

### 0033 Paint checkboxes and radio buttons with accent-color

- **File:** `0033-Paint-checkboxes-and-radio-buttons-with-accent-color.patch` (+95 −2, 3 files;
  the code +9 −2).
- **Milestone:** desktop work queue Q4.
- **What / why:** CSS UI 4 7.1, `accent-color: auto | <color>`: "`<color>` Specifies the
  color to be used as the accent color", and "The UA should use the specified accent-color to
  draw whichever parts of the element's control(s) would have otherwise been styled with an
  accent color." Blitz painted the accent of a checkbox and a radio button (the checked fill,
  the checked radio's ring and dot, an unchecked checkbox's border) in the element's `color`,
  with a TODO: Stylo built `accent-color` for Gecko only. With the Stylo series
  (`../stylo/README.md`) the accent is now `accent-color`, resolved against `color`
  (`currentcolor`). Blitz's own choices stay: `auto` ("a UA-chosen color") is still `color`,
  which parts use the accent, the gray of a disabled control, the white tick. Blitz paints no
  other accented control (no native range, progress or meter).
- **Without it:** Tailwind's `accent-*` does nothing on the desktop; the accent is `color`.
- **Touches:** `blitz-paint/src/render/form_controls.rs` (`draw_input`).
  `tests/blitz-tests/tests/accent_color.rs` (new), `all.rs`.
- **Covered by:** `tests/blitz/queue/accent.scm` (app `queue/accent.roc`: `auto`, on the
  input, inherited, `currentcolor`, Tailwind's `accent-primary` from `examples/blitz/todos_l3/tw.css`,
  disabled; pixel golden `queue/goldens/accent.png`; its `expect css` lines check the Stylo
  patch). **Measured** (2026-11-23): without 0033 (the Stylo patch kept) 2,892 pixels of the
  golden differ; without both also the `expect css` lines fail (`accent-color` is ""); 0033
  without the Stylo patch does not compile. `m3/todos-look`'s goldens (re-blessed: the done
  item's checkbox is the theme's primary blue). blitz-tests `accent_color` (6 tests; 3 fail
  without it, 3 guard `auto`, `currentcolor` and disabled).
- **Rebase risk:** low (one expression).
- **Drop when:** upstream reads `accent-color` (it needs Stylo's property for Servo first).
- **Look for:** `accent_color` in `form_controls.rs`.
- **Limits:** the tick's contrast on a light accent is 0034's.

### 0034 Keep the checkbox tick and the radio gap legible on a light accent

- **File:** `0034-Keep-the-checkbox-tick-and-the-radio-gap-legible-on-.patch` (+86 −4, 2 files;
  the code +37 −4).
- **Milestone:** desktop work queue Q4a.
- **What / why:** CSS UI 4 7.1: "The UA must maintain contrast for legibility of the control,
  and in order to do so may adjust the luminance or brightness of the color or make color
  substitutions in other parts of the control (e.g. switching an overlaid glyph from using
  color to using background-color)." Blitz drew the tick of a checked checkbox and the gap
  between a checked radio button's ring and dot always white, so on a light `accent-color` they
  vanished (white on `#ffeb3b`: contrast 1.2). They are now white unless white's WCAG 2
  contrast ratio with the accent is under 3 and black's is higher (`on_accent_color`): the rule
  of Chromium's `ThemePainterDefault` (`CalculateColorSchemeForAccentColor` with
  `kMinimumVisibleContrastRatio` 3, for the checked, enabled checkbox and radio button; it
  flips the part drawn over the accent to its dark colour). A disabled control keeps Blitz's
  gray and white (Chromium does not adjust disabled controls either). Blitz's other choices
  stay: which parts carry the accent, the shapes.
- **Without it:** a light accent hides the checked state (a yellow box with a near-invisible
  white tick).
- **Touches:** `blitz-paint/src/render/form_controls.rs` (`draw_input`, `draw_checkbox`,
  `draw_radio_button`, new `relative_luminance`, `contrast_ratio`, `on_accent_color`).
  `tests/blitz-tests/tests/accent_color.rs`.
- **Covered by:** `tests/blitz/queue/accent.scm` (rows `light`, `#ffeb3b`: black tick and
  gap, and `dark`, `#1a237e`: white). **Measured** (2026-11-23): without 0034, 214 pixels of
  the golden differ (the golden allows 1 per mille, 56 pixels; the default 5 per mille would
  have hidden them); the six rows of Q4 are pixel-identical with and without it (their accents
  have contrast 3 or more with white), and `m3/todos-look` passes unchanged. blitz-tests
  `accent_color` (4 more: 2 fail without it, 2 guard dark and medium accents and disabled).
- **Rebase risk:** low.
- **Drop when:** upstream keeps the tick legible on its own.
- **Look for:** `on_accent_color` in `form_controls.rs`.
- **Limits:** the unchecked checkbox's border is the accent too (Blitz's choice of accented
  parts), so a light accent also gives a faint unchecked border (a follow-up in
  `docs/gpu/blitz-design.md` 12, "Q4a and Q6a"). A translucent accent: 0038.

### 0035 Evaluate prefers-reduced-motion from the viewport

- **File:** `0035-Evaluate-prefers-reduced-motion-from-the-viewport.patch` (+61 −0, 5 files; the
  code +12).
- **Milestone:** desktop work queue Q8 (step A1 of `docs/ANIMATION_DESIGN.md`).
- **What / why:** Media Queries 5 §12.1 `prefers-reduced-motion` ("is used to detect if the
  user has requested the system minimize the amount of non-essential motion it uses"); Stylo
  0002 adds the feature for Servo, and its value has to come from the embedder (a missing
  feature). `Viewport` gets `reduced_motion: bool` (false, no preference, by default; next
  to `color_scheme`, the other user preference it carries), `make_media_data` passes it to
  the device, a change of it is a new `DeviceChanges::REDUCED_MOTION` (so the media queries
  are evaluated again and what they select restyles), and subdocuments take their parent's.
- **Without it:** nothing sets the preference; the host does not compile (it sets
  `Viewport::reduced_motion`).
- **Touches:** `blitz-traits/src/shell.rs` (`Viewport`), `blitz-dom/src/stylo/device.rs`
  (`DeviceChanges`, `make_media_data`), `blitz-dom/src/resolve.rs` (subdocuments).
  `tests/blitz-tests/tests/reduced_motion.rs` (new), `all.rs`.
- **Covered by:** `tests/parity/specs/anim_motion.scm` (`motion reduce|no-preference`).
  **Measured** (2026-11-23): with `make_media_data` passing `false` (a mutant) the `reduce`
  lines fail. blitz-tests `reduced_motion` (3 tests; 1 fails with that mutant, 2 guard the
  default and a change back).
- **Rebase risk:** low.
- **Drop when:** upstream carries the preference to Stylo's device.
- **Look for:** `reduced_motion` in `Viewport`.

### 0036 Enable @starting-style

- **File:** `0036-Enable-starting-style.patch` (+79 −0, 3 files; the code +2).
- **Milestone:** desktop work queue Q8 (step A2).
- **What / why:** [CSS Transitions 2](https://drafts.csswg.org/css-transitions-2/#defining-before-change-style)
  §3.3: "The @starting-style rule is a grouping rule. The style rules inside it are used to
  establish styles to transition from, if the previous style change event did not establish
  a before-change style for the element whose styles are being computed." Stylo parses the
  rule only with the pref `layout.css.starting-style-at-rules.enabled`, which Blitz did not
  set among its prefs (`stylo/prefs.rs`), so the rule was dropped (a missing feature). The
  patch sets it; Stylo 0003 makes the Servo path use the starting style. Tailwind v4's
  `starting:` variant is this rule.
- **Without it:** `@starting-style` is dropped at parse time; a new element shows its final
  value at once.
- **Touches:** `blitz-dom/src/stylo/prefs.rs`. `tests/blitz-tests/tests/starting_style.rs`
  (new), `all.rs`.
- **Covered by:** `tests/parity/specs/anim_starting.scm`. **Measured** (2026-11-23): with the
  pref line removed every value is 1. blitz-tests `starting_style` (4 tests; 2 fail without
  the pref, 2 guard an element without a starting style and a later restyle).
- **Rebase risk:** low.
- **Drop when:** upstream sets the pref.
- **Look for:** `starting-style-at-rules` in `stylo/prefs.rs`.

### 0037 Fire transition and animation events; add get_animations

- **File:** `0037-Fire-transition-and-animation-events-add-get_animati.patch` (+634 −3, 9 files;
  the code +464 −3).
- **Milestone:** desktop work queue Q8 (step A3).
- **What / why:** [CSS Transitions 2](https://drafts.csswg.org/css-transitions-2/#event-dispatch)
  §5.1 dispatches `transitionrun`, `transitionstart`, `transitionend` and `transitioncancel`
  on the changes of a transition's phase ("For every transitionrun event there will be a
  exactly one transitionend or transitioncancel and never both"; "The target for a
  transition event is the transition's owning element"), with elapsed times "interval
  start" = max(min(-start delay, active duration), 0) and "interval end". [CSS Animations
  1](https://drafts.csswg.org/css-animations-1/#events) §5.2: "The animationstart event
  occurs at the start of the animation", "The animationend event occurs when the animation
  finishes", "The animationiteration event occurs at the end of each iteration of an
  animation, except when an animationend event would fire at the same time", "The
  animationcancel event occurs when the animation stops running in a way that does not fire
  an animationend event"; each "Bubbles: Yes", "Cancelable: No". Blitz fired none (a missing
  feature: Servo fires them from its script thread, which Blitz does not have).
  [Web Animations 1](https://drafts.csswg.org/web-animations-1/#dom-animatable-getanimations)
  §6.8 `getAnimations(options)`: "If options is passed with subtree set to true, then return
  the set of relevant animations for a subtree of target"; Blitz had no such query.
  - `blitz-traits`: `DomEventData` (and `DomEventKind`) get the eight events, with
    `BlitzTransitionEvent { property_name, elapsed_time, pseudo_element }` and
    `BlitzAnimationEvent { animation_name, elapsed_time, pseudo_element }`; they bubble and
    are not cancelable.
  - `blitz-dom/src/animations.rs` (new): `resolve_stylist` collects the events from the
    state changes it makes before the traversal (pending to running: `transitionstart`,
    `animationstart`; an iteration: `animationiteration`; running to finished:
    `transitionend`, `animationend`) and from what the traversal made (a new transition:
    `transitionrun`, and `transitionstart` at once when its delay is over, the spec's "idle
    → active"; a new animation past its delay: `animationstart`; canceled ones:
    `transitioncancel`, `animationcancel`, before Blitz clears them). They are queued on the
    document as user-agent events, sorted by node (deterministic), after the traversal
    (since 0046 in the order of Web Animations 1).
  - `BaseDocument::get_animations(node, subtree)`: the pending, running and paused
    transitions and animations of an element and its pseudo-elements (and its descendants'
    with `subtree`), read-only, as `AnimationInfo { node, pseudo_element, kind, state }`.
  - The exhaustive matches of `events/mod.rs` and `dioxus-native-dom` get the variants (no
    default action; Dioxus has no data type for them yet: not forwarded there).
  - `MAX_PENDING_EVENTS` moves to module level so the animation events use the same bound.
- **Without it:** no such event reaches an app (measured below); the host does not compile
  (`get_animations`).
- **Touches:** `blitz-traits/src/events.rs`, `blitz-dom/src/animations.rs` (new),
  `blitz-dom/src/stylo/traversal.rs` (`resolve_stylist`), `blitz-dom/src/document.rs`,
  `blitz-dom/src/events/mod.rs`, `blitz-dom/src/lib.rs`,
  `dioxus-native-dom/src/dioxus_document.rs`. `tests/blitz-tests/tests/animation_events.rs`
  (new), `all.rs`.
- **Covered by:** `tests/parity/specs/anim_events.scm` (the app's `transitionend`,
  `transitioncancel`, `animationstart`, `animationend` handlers, a `transitionrun` handler
  on the parent: the events bubble; `expect animations`). **Measured** (2026-11-23): with the
  queueing call removed (a mutant) the log stays empty. blitz-tests `animation_events` (8
  tests; 7 fail with that mutant, `get_animations_reports_the_running_ones` covers the
  query).
- **Limits:**
  - An element removed from the document fires no cancel event (its node is dropped; Blitz
    drops events of dropped nodes).
  - Stylo's `iterate_if_necessary` moves one iteration per resolve, so a resolve after a
    long pause gives one `animationiteration`, not one per missed iteration.
  - A finished animation that still fills (`forwards`) was not listed by `get_animations`;
    since 0045 and Stylo 0008 it is (desktop work queue Q8e).
- **Rebase risk:** medium (`resolve_stylist`'s animation loop).
- **Drop when:** upstream fires these events.
- **Look for:** `TransitionEnd` in `DomEventData`.

### 0038 Pre-compose a translucent accent-color over Canvas

- **File:** `0038-Pre-compose-a-translucent-accent-color-over-Canvas.patch` (+95 −4, 2 files;
  the code +38 −3).
- **Milestone:** desktop work queue Q4b.
- **What / why:** [CSS UI 4](https://drafts.csswg.org/css-ui-4/#widget-accent) §7.1: "If the
  color supplied is partially or fully transparent, the user agent must first pre-compose it
  over the Canvas system color and use the resulting (now opaque) color as the accent color."
  Blitz painted a translucent `accent-color` as is (a bug against a "must"): over the input's
  own background, or the page where that is transparent; over a white background where the
  used scheme is dark; and 0034 chose the tick's colour from the accent without its alpha
  (black at 10% kept a white tick on a near-white box). `draw_input` now composites the
  specified accent over the element's Canvas color (`over_canvas`, source-over, giving an
  opaque color) before anything uses it. Canvas is Stylo's: `Device::system_color` gives
  `rgb(255, 255, 255)` light and `rgb(30, 30, 30)` dark, for the scheme
  `is_dark_color_scheme` picks (dark when `color-scheme` allows dark only, light when light
  only, else the document's preference). Both are private to Stylo, so `canvas_color` (new)
  computes the same from the element's `color-scheme` and the viewport's scheme. `auto`
  keeps Blitz's choice (the element's `color`, which the sentence about "the color
  supplied" does not cover), and a disabled control its gray.
- **Without it:** a translucent accent lets the background through and is lighter than
  specified on a dark scheme; a light result can keep a white tick.
- **Touches:** `blitz-paint/src/render/form_controls.rs` (`draw_input`, new `canvas_color`,
  `over_canvas`). `tests/blitz-tests/tests/accent_color.rs`.
- **Covered by:** `tests/blitz/queue/accent.scm` (row `half`: red at 50% on a blue row with
  transparent input backgrounds: an opaque pink accent and black tick and gap; `expect css`
  of its `accent-color`). **Measured** (2026-11-23): with 0038 reversed in the patched source, 928 of the golden's
  62,640 pixels differ (it allows 1 per mille, 62), all in row `half`; the rows above are
  unchanged by it. blitz-tests `accent_color`
  (5 more: 4 fail without 0038 (a blue page through the checkbox and the radio ring, a
  transparent accent, the dark Canvas, the tick of black at 10%); 1 guards an opaque accent).
- **Rebase risk:** low.
- **Drop when:** upstream pre-composes the accent.
- **Look for:** `over_canvas` (or a Canvas composite) in `form_controls.rs`.
- **Limits:** the dark Canvas value follows Stylo's table by hand; when Stylo's values
  change, `canvas_color` must follow (or use a public Stylo API if one appears).

### 0039 Count the elements a resolve styles and time its phases (resolve-stats)

- **File:** `0039-Count-the-elements-a-resolve-styles-and-time-its-pha.patch` (+57, 4 files).
- **Milestone:** desktop work queue Q5 (large documents). Test support, as 0015.
- **What / why:** 0015's counters (construction, layout, rounding) do not show work done in
  the style traversal or per visited node. Behind the same `resolve-stats` feature,
  `ResolveStats` also gives `style_traversed` and `styled` (Stylo's per-thread
  `elements_traversed` and `elements_styled`, summed per element in `process_preorder`),
  `markers_built` (list item markers built by construction) and `phase_us` (the time of each
  resolve phase: style, damage, construction, layout, transforms, paint tree, damage
  clearing). The host's tests bound the counts; `perf::tests::frame_bench` and the harness's
  `BOINK_UI_TIMES=1` lines print them.
- **Without it:** the host's tests and benchmarks do not build (they read the fields).
- **Touches:** `blitz-dom/src/document.rs` (`ResolveStats`), `resolve.rs` (phase clock),
  `stylo/traversal.rs` (counts), `layout/list.rs` (`markers_built`).
- **Covered by:** `list_markers_follow_the_change` (reads `markers_built`), `frame_bench`.
- **Rebase risk:** low. **Drop when:** never needed upstream; drop with 0015.

### 0040 Keep a list item's marker when its list is constructed again

- **File:** `0040-Keep-a-list-item-s-marker-when-its-list-is-construct.patch` (+40 −6, 5
  files).
- **Milestone:** desktop work queue Q5. **Patch rule:** a performance defect (work that
  grows with the document for a local change, removed without a change of behaviour).
- **What / why:** construction damage reaches every ancestor, so a list is constructed again
  after any change inside it, and `collect_list_item_children` built every item's marker
  again, shaping each outside marker with Parley. One text change in a `<ul>` of 10,000
  items (`tests/blitz/sets/edits.roc` at 10,000 rows) cost 27 ms of construction. A
  marker is now kept (`ItemMarker::Keep`) when its text (which follows the item's index) is
  the same, the item's primary style is the same object (`Arc::ptr_eq`, the Arc held in
  `ListItemLayout::built_from` so that it cannot be reused for another style) and the
  document's `inline_generation` (bumped by `invalidate_inline_contexts`: a font loaded, the
  scale changed) is the same: everything the marker's layout is built from.
- **Without it:** the edits app's resolve after a one-row change is 30–31 ms (construction
  27 ms); with it 7–8 ms (construction 2 ms).
- **Touches:** `blitz-dom/src/layout/list.rs`, `node/element.rs` (`built_from`),
  `document.rs` (`inline_generation`), `layout/damage.rs`; `blitz-paint/src/render.rs` (a
  `..` in a pattern).
- **Covered by:** host test `list_markers_follow_the_change` (a text, class or `style` change
  of one item of 10,000 builds at most 2 markers; an insert in the middle builds the 5,000
  renumbered ones): fails without 0040 (10,000 built). `incremental_matches_fresh` now has an
  ordered-list shape (boxes, texts and pixels equal a fresh build after random updates).
- **Rebase risk:** low. **Drop when:** upstream keeps markers (or stops reconstructing lists).
- **Look for:** `ItemMarker::Keep` in `layout/list.rs`.

### 0041 Mark the accessibility tree out of date when a box moves, scrolls, transforms or changes visibility

- **File:** `0041-Mark-the-accessibility-tree-out-of-date-when-a-box-m.patch` (+27 −2, 5
  files).
- **Milestone:** desktop work queue Q5. **Patch rule:** a bug in what our 0011 added (the
  tree holds bounds in viewport coordinates, so a scroll or relayout without a DOM change
  left Blitz's own shell sending stale bounds), and it lets the host stop rebuilding the
  tree on frames that cannot change it (a per-frame cost of the whole document).
- **What / why:** `has_changes` ("the accessibility tree is out of date") was set by DOM
  mutations and focus changes only. It is now also set when a node's or the viewport's
  scroll offset changes, when layout rounds a box again (`set_final_layout`), when a node's
  resolved transform changes, and when the style traversal changes an element's
  `visibility`. A restyle that changes only colours leaves it clear.
- **Without it:** the host would skip the tree after a scroll, a resize, a hover transform
  or a hover visibility change (stale bounds and hidden nodes).
- **Touches:** `blitz-dom/src/document.rs` (`set_viewport_scroll`, doc of `has_changes`),
  `scrolling.rs`, `layout/mod.rs`, `resolve.rs` (`resolve_transforms`),
  `stylo/traversal.rs`.
- **Covered by:** host test `a11y_tree_follows_the_change` (idle and colour-only hovers leave
  the tree; a transform hover, a visibility hover, a scroll and a resize mark it): fails
  without 0041 ("a hover that transforms a box left the tree").
- **Rebase risk:** low. **Drop when:** upstream tracks bounds in `has_changes` (or
  incremental accessibility updates replace it).

### 0042 Update the accessibility tree incrementally, with boxes relative to their parents

- **File:** `0042-Update-the-accessibility-tree-incrementally-with-box.patch` (+569 −132, 13
  files; about 300 of the lines in `accessibility.rs` are the builder of 0010–0024 split into
  one node at a time). Amended in Q5c (+5): an anonymous block that moves also marks the
  inline elements in its `children` (an inline root has no layout children), so an inline
  element among block siblings (a `<label>` between rows) no longer keeps its old box.
- **Milestone:** desktop work queue Q5a. **Patch rule:** a perf defect (work that grows with
  the document for a local change): `build_accessibility_tree` walks the whole document, and
  with 0011's window-relative bounds a scroll or a move changed every node below it, so a
  shell keeping an assistive technology's tree current rebuilt and resent every node after
  any change (25 ms at 10,000 list rows, 45 ms for the edits app).
- **What / why:** `accessibility_update` gives the whole tree the first time (and after a
  scale change), then the nodes whose data changed, each complete, with the parent of a node
  whose children changed (AccessKit's rules). `A11yChanges` (new `a11y_changes.rs`) records,
  once a tree was built, what changed: the mutator (a node's attribute; a text or child list
  change: the node, its ancestors named from content and a `<label>`'s controls; an inserted
  or moved node: its subtree; a removed `<label for>`: its control), the style traversal
  (`display` or `visibility` changed: subtree and parent; replaces 0041's flag), layout (an
  unrounded box moved or resized; an anonymous box: its boxes; an inline root laid out again:
  its inline boxes), a changed transform (subtree), scrolls (the node; the viewport: the root
  element), the disabled state, the default actions of input events (editor, checkbox, radio
  group) and the focus. Nodes with `aria-labelledby`/`-describedby`/`-activedescendant` are
  built at each update; an absolutely positioned or fixed box when a box between it and its
  containing block changed. Each node's `transform` is now its coordinate space's offset
  (border box corner minus scroll offset) from the nearest ancestor with a box, its `bounds`
  its border box in that space (reworks 0011's window-relative bounds): a scroll changes one
  node, a move the moved boxes. An element with no box of its own (`display: contents`, SVG
  children, an inline with no fragment) gets no bounds (0011 gave it a box at its containing
  block's corner). `mark_accessibility_node` (the host's Click action follows its listeners),
  `invalidate_accessibility_tree`, `stop_accessibility_changes`, `has_accessibility_changes`.
- **Without it:** every DOM change, scroll or key sends the whole tree (16–47 ms at 10,000
  rows); the host does not build (it calls `accessibility_update`).
- **Touches:** `blitz-dom/src/accessibility.rs` (the builder), `a11y_changes.rs` (new),
  `document.rs`, `mutator.rs`, `stylo/traversal.rs`, `layout/mod.rs`
  (`set_unrounded_layout`), `layout/inline/layout.rs`, `resolve.rs`, `scrolling.rs`,
  `form.rs`, `events/mod.rs`, `events/pointer.rs`, `lib.rs`.
- **Covered by:** host tests `a11y_inline_box_beside_blocks_moves` (the Q5c amendment; fails
  without it, as does the gate's List seed 1), `a11y_updates_match_the_whole_tree` (an `accesskit_consumer::Tree`
  fed the updates equals one built from the whole tree after each of 60 seeded random steps,
  six documents of about 1,000 nodes) and `a11y_updates_follow_the_change` (10,000 rows: a
  row's text or class sends at most 6 nodes, a scroll 1, a key 2, a swap at most 16). Each of
  nine mutants fails them: no names from content, no inline boxes, no out-of-flow rule, no
  event marks, no inserted subtrees, no child list marks, no display/visibility marks,
  absolute bounds, the whole tree each update.
- **Rebase risk:** medium (the builder moved; the hooks are one or two lines each). **Drop
  when:** upstream updates the tree incrementally.

### 0043 Count the DOM steps of Stylo's tree walks (resolve-stats)

- **File:** `0043-Count-the-DOM-steps-of-Stylo-s-tree-walks-resolve-st.patch` (+25, 3 files).
- **Milestone:** desktop work queue Q5c. Test support, as 0015 and 0039.
- **What / why:** `blitz_dom::dom_steps()` gives the calls of `first_child` and
  `next_sibling` made through Stylo's `TNode` on this thread (the style traversal,
  `query_selector`). A thread-local, so the parallel traversal shares no cache line. With
  `resolve-stats` only.
- **Without it:** the host's tests do not build.
- **Touches:** `blitz-dom/src/stylo/dom.rs`, `stylo/mod.rs`, `lib.rs`.
- **Covered by:** host build; `perf::tests::a11y_updates::a11y_label_lookup_walks_no_document`.
- **Rebase risk:** low. **Drop when:** 0044 is dropped (no other test reads it).

### 0044 Find a control's `<label for>` through an index of labels by `for`

- **File:** `0044-Find-a-control-s-label-for-through-an-index-of-label.patch` (+94 −18, 5 files).
- **Milestone:** desktop work queue Q5c. **Patch rule:** a perf defect in our own 0012
  (work that grows with the document for a local change): 0012 named a form control with an
  id by `query_selector("label[for=\"id\"]")`, a walk of the document up to the label, and
  since 0042 sends only changed nodes that walk was the whole cost of a key typed in such a
  field: 10.4–10.8 ms per key below 10,000 app rows, 13–15 ms in the frame bench (the
  update itself 0.008–0.013 ms without a label).
- **What / why:** the document keeps `labels_by_for` (the `<label>` elements in it by their
  non-empty `for`), updated where the mutator keeps the id map: a subtree inserted or
  removed, `for` set or cleared on a label in the document. `label_for(id)` gives the first
  label in tree order (`compare_document_order` among the labels with that `for`), as the
  selector did. An id with a quote or a backslash, which 0012 left out of its selector, now
  finds its label. A label's change (`for`, text, insert, remove) marks every element with
  the id it names (0042 marked the first only; each takes the label's name).
- **Without it:** each key typed in a labelled field walks the document (the count test sees
  100,018 DOM steps at 10,000 rows, two per node: `first_child` and `next_sibling`).
- **Touches:** `blitz-dom/src/document.rs` (`labels_by_for`), `query_selector.rs`
  (`label_for`, the map helpers), `mutator.rs` (`set_attribute`, `clear_attribute`,
  `process_added_subtree`, `process_removed_subtree`), `accessibility.rs`
  (`accessible_name`), `a11y_changes.rs` (`a11y_label_controls`).
- **Covered by:** host tests `a11y_label_lookup_walks_no_document` (10,000 rows: a key typed
  in the labelled field sends it with its label's name and takes fewer than 100 DOM steps;
  fails without 0044) and `a11y_updates_match_the_whole_tree` (label steps: a label added
  before or after the others or removed, `for` and text changed, a control's id changed,
  two controls with one id; each control's name equals the one `query_selector` finds).
  Mutants, each fails a test: without 0044 (the count test, 100,018 steps; the gate, a
  second control with the id kept its old name), a label's change marking the first control
  only (the gate), `label_for` giving the last label (the name check), a `for` set but not
  indexed (the name check).
- **Rebase risk:** low (the hooks sit next to the id map's). **Drop when:** upstream names
  controls from their labels without a document query.

### 0045 List the relevant animations in get_animations, as Web Animations 1 defines them

- **File:** `0045-List-the-relevant-animations-in-get_animations-as-We.patch` (+83 −10, 3
  files; the code +29 −9).
- **Milestone:** desktop work queue Q8e (found by the parity check A3w,
  `docs/ANIMATION_DESIGN.md` 8.2). **Patch rule:** a bug in our own 0037 against the spec.
- **What / why:** [Web Animations 1](https://drafts.csswg.org/web-animations-1/#dom-animatable-getanimations)
  §6.8: "If options is passed with subtree set to true, then return the set of relevant
  animations for a subtree of target. Otherwise, return the set of relevant animations for
  target." The target is the element, so without `subtree` its pseudo-elements' animations
  are not listed; 0037 listed every set of the element, pseudo-elements too. §4.6.7: an
  animation is relevant if "its associated effect is current or in effect"; a finished CSS
  animation with `animation-fill-mode: forwards` (or `both`) is in effect, so it is listed,
  with the new play state `Finished`. A completed transition is not (its fill is backwards).
  `resolve_stylist` does not restyle, on each resolve, an element whose animations and
  transitions are all finished (Stylo 0008 now keeps such sets; their fill does not change
  over time).
- **Without it:** `parity/anim/anim_events` (`expect animations #boxes 1 subtree` gives 0),
  `anim_mix` and `anim_starting` (`expect animations #m3 0` and `#s3 0` give 1) fail.
- **Touches:** `blitz-dom/src/animations.rs` (`AnimationPlayState::Finished`,
  `get_animations`), `blitz-dom/src/stylo/traversal.rs` (`resolve_stylist`).
  `tests/blitz-tests/tests/animation_events.rs`.
- **Covered by:** blitz-tests `get_animations_leaves_out_pseudo_elements_without_subtree`,
  `get_animations_keeps_a_finished_animation_that_fills`, `a_forwards_fill_survives_a_later_restyle`
  (Stylo 0008); the three parity scripts above. **Measured** (2026-11-24): see "Q8e, Q8f,
  Q8g, Q14, Q15 and Q5d" in `docs/gpu/blitz-design.md` 12.
- **Rebase risk:** low. **Drop when:** upstream has `get_animations` with these semantics.

### 0046 Dispatch animation events in scheduled time and composite order

- **File:** `0046-Dispatch-animation-events-in-scheduled-time-and-comp.patch` (+211 −22, 3
  files; the code +131 −21).
- **Milestone:** desktop work queue Q8f. **Patch rule:** a bug in our own 0037 against the
  spec.
- **What / why:** [Web Animations 1](https://drafts.csswg.org/web-animations-1/#update-animations-and-send-events)
  §4.4 step 6: "Perform a stable sort of the animation events in events to dispatch as
  follows: Sort the events by their scheduled event time such that events that were
  scheduled to occur earlier sort before events scheduled to occur later ... Within events
  with equal scheduled event times, sort by their composite order." [CSS Transitions
  2](https://drafts.csswg.org/css-transitions-2/#animation-composite-order) §4.1: "CSS
  Transitions have an earlier composite order that CSS Animations"; "if the owning element
  of A and B differs, sort A and B by tree order of their corresponding owning elements"
  (element, `::marker`, `::before`, other pseudo-elements by name, `::after`, element
  children); "if A and B have different transition generation values, sort by their
  corresponding transition generation in ascending order"; then by the property name.
  [CSS Animations 2](https://drafts.csswg.org/css-animations-2/#animation-composite-order)
  §2.2: animations "based on their position in the computed value of the animation-name
  property", canceled ones first. 0037 sorted by node id (the order of allocation). Each
  collected event now has its scheduled time (a transition: created at its start time minus
  its delay, started at the interval start, ended at start time plus duration; an
  animation: from its first iteration's start, its iteration start, its end; a cancel: now)
  and the keys of its animation; `queue` sorts stably by time, then by the composite order
  (tree order from the child indices of the owning element). `get_animations` returns its
  list in the composite order too (§6.8).
- **Without it:** blitz-tests `transition_events_come_before_animation_events_of_the_same_time`,
  `events_sort_by_their_scheduled_time_first`, `events_of_one_time_follow_tree_order_not_node_ids`
  and `a_pseudo_element_comes_after_its_element` fail (measured, 2026-11-24).
- **Touches:** `blitz-dom/src/animations.rs`, `blitz-dom/src/stylo/traversal.rs` (the
  animation's index). `tests/blitz-tests/tests/animation_events.rs`.
- **Limits:** the transition generation is the time the transition was created (two
  style changes in one resolve share it; then the property name decides).
- **Rebase risk:** medium (the same functions as 0037). **Drop when:** upstream fires these
  events in this order.

### 0047 Skip dropped nodes in the client rects of an inline element

- **File:** `0047-Skip-dropped-nodes-in-the-client-rects-of-an-inline-.patch` (+55 −1, 3
  files; the code +3 −1).
- **Milestone:** desktop work queue Q5d. **Patch rule:** a crash (a bug in upstream code).
- **What / why:** between a DOM mutation and the next `resolve`, the text layout of an inline
  root can still hold glyph runs of a node the mutation dropped. `inline_fragment_boxes`
  walked up from each run with `Node::with`, which panics on a dropped node. The hover
  dispatch of a pointer move asks for the hovered element's client rect
  (`adjust_element_coords`), so a pointer move after a `<label>` among block rows was
  removed, and before the next resolve, crashed. The window can deliver that move: the
  host applies ops when a handler, a timer or a task updates the model, and resolves only
  at the next redraw, while winit delivers input events first (`ui::deliver` applies
  pending ops and dispatches at once). Upstream already skips dropped nodes in the hit test
  for this gap (`hit_test_dropped_nodes.rs`). A run of a dropped node is now not in the
  target (the target is in the tree).
- **Without it:** blitz-tests `inline_rects_skip_dropped_nodes` panics at
  `node.rs` (`Node::with`, measured 2026-11-24); the host's
  `a11y_updates_match_the_whole_tree` needed a resolve after each label removal (removed
  with this patch).
- **Touches:** `blitz-dom/src/node/node.rs` (`inline_fragment_boxes`).
  `tests/blitz-tests/tests/inline_rects_dropped_nodes.rs` (new), `all.rs`.
- **Rebase risk:** low. **Drop when:** upstream does not panic there.

### 0048 Paint a box whose outline or shadow alone is in view; give a backdrop-filter box's outline and shadow its opacity and filter

- **File:** `0048-Paint-a-box-whose-outline-or-shadow-alone-is-in-view.patch` (+151 −23, 4 files;
  the code +56 −23).
- **Milestone:** desktop work queue Q3g (items 2 and 3, the limits of 0028). **Patch rule:**
  bugs against the specs.
- **What / why:** (1) CSS Color 4 `opacity`: the element is rendered offscreen and blended as
  a whole; Filter Effects 1 applies `filter` to all the element paints. With a
  `backdrop-filter`, 0028 kept the effect layer at the border box (the backdrop is filtered
  there) and drew the outline and the outer box shadow before it, without the opacity and
  the filter. They are now drawn in a layer of their own with the element's opacity and
  filter (bounds: `outset_ink_rect` grown by the filter's expansion, in the visible region).
  The backdrop filter stays in the border box: WPT
  `css/filter-effects/backdrop-filter-box-shadow.html` ("backdrop-filter should not extend
  into box-shadow area"). Filter Effects 2 is a First Public Working Draft without
  consensus and says nothing about the outline or the shadow. (2) A cull is an optimization:
  `render_element` culled an element by its border box and overflow, and skipped a
  clipping box of zero area, so an outline or a shadow that alone was in view was not
  painted. Both tests now take `outset_ink_rect` (now a free function of the styles, so the
  cull does not build the element's context).
- **Without it:** a translucent glass card (`backdrop-filter` and `opacity`) paints its
  shadow at full strength; the shadow of a box scrolled just out of view is cut where the
  box ends.
- **Touches:** `blitz-paint/src/render.rs` (`render_element`: the cull, the zero-area test,
  the backdrop-filter branch). `blitz-paint/src/render/box_shadow.rs` (`outset_ink_rect`
  free function). `tests/blitz-tests/tests/outset_ink.rs` (new), `all.rs`.
- **Covered by:** blitz-tests `outset_ink` (6 tests; 4 fail without it, measured 2026-11-24:
  the shadow and the outline alone in view, the shadow of an empty clipping box, the opacity
  of a backdrop-filter box's shadow and outline; 2 guard). The filter half has no test: the
  CPU renderer of blitz-tests and the host's Vello renderer apply no filters
  (`anyrender_vello` and `anyrender_vello_cpu` ignore them; probe 2026-11-24).
- **Rebase risk:** medium (`render_element`, the lines of 0025, 0027 and 0028).
- **Drop when:** upstream culls by the ink area and paints the outset of a backdrop-filter
  box with its opacity.
- **Look for:** `outset` or `box_shadow` in the cull of `render_element`.
- **Limits:** with a `filter` and a `backdrop-filter`, the outset and the box are filtered
  apart (the same as one group for per-pixel filters; a blur differs at the border edge).
  `outline-offset` is not supported (upstream), so the ink area leaves it out.

### 0049 Hit-test clip-path

- **File:** `0049-Hit-test-clip-path.patch` (+542 −439, 6 files; the code +31 new, and the
  shape code moved: +457 in blitz-dom, −442 in blitz-paint).
- **Milestone:** desktop work queue Q3g (item 6). **Patch rule:** missing feature.
- **What / why:** CSS Masking 1 §1.1: "Clipping does affect hit testing; there are no hits
  outside the clip region, only inside." §5.1: "By default, pointer-events must not be
  dispatched on the clipped-out (non-visible) regions of a shape." Blitz clipped the
  painting only. The basic-shape code of `blitz-paint/src/render/clip_path.rs` moves to
  `blitz-dom/src/clip_path.rs` as `clip_path_shape(style, layout)` (CSS pixels, from the
  layout; the reference boxes from the layout's border and padding), and blitz-paint calls
  it. `hit_inner` returns no hit for a point outside the element's clip path: not the
  element, not its descendants, not the boxes its stacking context paints (the clip-path
  layer clips those too, "Q2g" in `docs/gpu/blitz-design.md` 12).
- **Without it:** a round avatar or a clipped badge takes clicks in its corners; the box
  below does not get them.
- **Touches:** `blitz-dom/src/clip_path.rs` (new: the moved code), `blitz-dom/src/lib.rs`
  (`pub use clip_path::clip_path_shape`). `blitz-dom/src/node/node.rs` (`hit_inner`; new
  `clips_out_by_clip_path`). `blitz-paint/src/render/clip_path.rs` (`clip_path_shape` calls
  blitz-dom; `css_clip_rect` stays). `tests/blitz-tests/tests/clip_path_hit.rs` (new),
  `all.rs`.
- **Covered by:** blitz-tests `clip_path_hit` (3 tests; 2 fail without it, measured
  2026-11-24; 1 guards `clip-path: none`). The paint side: `queue/effects` (its golden has a
  card with `clip-path: inset(0)`) and blitz-tests `outset_effects`.
- **Rebase risk:** medium (upstream edits to the moved code must be moved with it).
- **Drop when:** upstream hit-tests `clip-path`.
- **Look for:** `clip_path` in `hit_inner`, or the shape code in blitz-dom.
- **Limits:** `clip-path: url()` is not supported (upstream), neither painted nor hit. The
  `fill-rule` of `polygon()` is ignored in both (nonzero). The `clip` property is not
  hit-tested (Q3f).

### 0050 Focus only an element that is being rendered and is not inert

- **File:** `0050-Focus-only-an-element-that-is-being-rendered-and-is-.patch` (+235 −12, 8
  files; the code +118 −12).
- **Milestone:** desktop work queue Q3g (item 1, the limits of 0031). **Patch rule:** bugs
  against the specs and a missing feature (`inert`).
- **What / why:** HTML, [focusable area](https://html.spec.whatwg.org/multipage/interaction.html#focusable-area):
  "the element is not inert"; "the element is either being rendered, delegating its
  rendering to its children, or being used as relevant canvas fallback content". CSS
  Display 4 §5: invisible boxes "cannot be interacted with (and behave as if they had
  pointer-events: none), are removed from navigation (similar to display: none)"; WPT
  `html/interaction/focus/processing-model/focus-fixup-rule-one-no-dialogs.html` expects the
  fixup for `hidden` and for `visibility: hidden`. HTML, inert subtrees: "Hit-testing must
  act as if the 'pointer-events' CSS property were set to 'none'." Blitz checked none of
  these, and had no `inert`. New: `Node::is_inert` (the `inert` attribute on the node or a
  DOM ancestor), `Node::is_rendered_for_focus` (styles, no `display: none` on the node or an
  ancestor, `visibility: visible`; `display: contents` counts),
  `Node::can_take_focus`, `BaseDocument::styles_are_current`. `set_focus_to`, Tab and
  click focusing first bring the styles up to date (`update_styles_for_focus`: a style
  pass at the time of the last one), as browsers do before the focusing steps (an app that
  shows a dialog and focuses its field in one update gets the focus). The focus fixup
  (0032) checks the new conditions too, and also runs after the style pass of `resolve`
  (an element hidden while focused loses the focus there, with `blur` and `focusout`; a
  second style pass then updates `:focus`). The AccessKit Focus action leaves out inert
  nodes. An inert element and its text are not hit.
- **Without it:** `Ctx.focus!` focuses a hidden field; Tab goes into a `display: none` menu;
  a field hidden while focused keeps the keys; `inert` does nothing.
- **Touches:** `blitz-dom/src/node/node.rs` (new `is_inert`, `is_rendered_for_focus`,
  `can_take_focus`; `hit_inner`). `blitz-dom/src/document.rs` (new field `last_style_time`,
  new `styles_are_current`, `update_styles_for_focus`; `focus_next_node`, `focus_prev_node`,
  `run_focus_fixup`, `set_focus_to`). `blitz-dom/src/events/pointer.rs`
  (`focus_on_pointerdown`). `blitz-dom/src/accessibility.rs` (the Focus action).
  `blitz-dom/src/resolve.rs` (`resolve`: the fixup after the style pass).
  `blitz-dom/src/stylo/traversal.rs` (`resolve_stylist` keeps its time).
  `tests/blitz-tests/tests/focus_rendered_inert.rs` (new), `all.rs`.
- **Covered by:** blitz-tests `focus_rendered_inert` (7 tests; 5 fail without it, measured
  2026-11-24: focus from code, Tab, `inert` set while focused, hidden while focused, the
  inert cover; 2 guard: `display: contents`, show and focus in one update). The host's
  scripts that focus from code (`queue/focus`, `m3/tabbing`, `m5/ui-dialog`) pass with it.
- **Rebase risk:** medium (the focusing paths of 0003, 0031, 0032; a style pass outside
  `resolve`).
- **Drop when:** upstream checks rendering and `inert` in its focusing steps.
- **Look for:** `inert` in blitz-dom; a style flush in `set_focus_to`.
- **Limits:** `inert` is not applied to text selection or editing (HTML: `user-select: none`,
  not editable) and does not take nodes out of the AccessKit tree. Modal dialogs (which make
  the rest of the document inert) are not supported (upstream). While render-blocking
  resources load no style pass runs, so the rendering conditions wait for the fixup after
  the first `resolve`.

### 0051 Paint the viewport's overlay scrollbars

- **File:** `0051-Paint-the-viewport-s-overlay-scrollbars.patch` (+535 −190, 8 files; the
  code +369 −189, of which about 180 lines move: the thumb math in `node/scrollbar.rs`, the
  body of `draw_scrollbars` in `render.rs`; the test +165).
- **Milestone:** desktop work queue Q3h. **Patch rule:** missing feature (of Blitz's opt-in
  `scrollbars` feature, which the host enables since Q3h).
- **What / why:** [CSS Overflow 3](https://drafts.csswg.org/css-overflow-3/#overflow-properties),
  `scroll`: "if the user agent uses a scrolling mechanism that is visible on the screen
  (such as a scroll bar or a panner), that mechanism should be displayed whether or not any
  of its content is clipped"; `auto`: "that mechanism will only be displayed if there is
  overflow". The viewport takes the `overflow` applied to it ("overflow viewport
  propagation"; 0029). [CSS Scrollbars 1](https://drafts.csswg.org/css-scrollbars-1/):
  "User agents must apply the scrollbar-color value set on the root element to the
  viewport", and the same for `scrollbar-width`. With `scrollbars` Blitz paints overlay
  thumbs on scroll containers (they show on scroll and fade out; hover, drag,
  `scrollbar-width`, `scrollbar-color`), but none on the viewport. The thumb math moves to
  free functions (`thumb_rect`, `drag_ratio`) that `Node` and the viewport share. New
  `BaseDocument::viewport_wants_scrollbar`, `viewport_scrollbar_thumb`,
  `is_viewport_scrollbar`, `scrollbar_drag_ratio(ScrollbarRef)`. A `ScrollbarRef` of the
  root element names the viewport's thumbs: the root's used `overflow` is `visible`, so it
  has none of its own, and `scrollbar_activity`, hover, drag and opacity work as for a box.
  A viewport scroll shows them (`write_scroll_offset`). `hit_with_scrollbar` tests them
  after the tree, so they win over a box's thumb below. A drag scrolls the viewport and
  reads the pointer in client coordinates (`scrollbar_pointer_pos`): the viewport moves
  under the pointer, so page coordinates would feed the scroll back into the drag.
  `paint_scene` draws them after the root, unscrolled, with `draw_overlay_scrollbars` (the
  old `draw_scrollbars` body, now shared with boxes).
- **Without it:** with `scrollbars` on, a scroll container shows a thumb when it scrolls,
  the window's page shows none.
- **Touches:** `blitz-dom/src/node/scrollbar.rs` (`thumb_rect`, `drag_ratio`; `impl
  BaseDocument` for the viewport). `blitz-dom/src/document.rs` (`hit_with_scrollbar`).
  `blitz-dom/src/scrolling.rs` (`write_scroll_offset`). `blitz-dom/src/events/pointer.rs`
  (the thumb drag in `handle_pointermove` and its start in `handle_pointerdown`).
  `blitz-paint/src/render.rs` (`paint_scene`; `draw_overlay_scrollbars`, `draw_scrollbars`).
  `tests/blitz-tests/tests/viewport_scrollbars.rs` (new), `all.rs`;
  `fragment_navigation.rs` (`fragment_link_uses_auto_scroll_behavior_from_root_style` told
  an instant scroll by `!is_animating()`, which the thumb's fade now makes true for 700 ms;
  it checks that the offset moved at once).
- **Covered by:** blitz-tests `viewport_scrollbars` (8 tests; 6 fail without it, measured
  2026-11-25; 2 guard what must stay unpainted: at rest, `overflow: hidden`). With only
  `scrollbar_pointer_pos` reverted to page coordinates,
  `viewport_thumb_drag_follows_the_pointer_in_client_coordinates` fails (900, not 582). The host's
  `perf::tests::scrollbars_show_on_scroll_and_fade` (its `Doc` case fails without it,
  measured; its `List` case fails without the host's `scrollbars` feature).
- **Rebase risk:** medium (the moved code: upstream edits to the thumb math or to
  `draw_scrollbars` must be moved with it).
- **Drop when:** upstream paints the viewport's scrollbars.
- **Look for:** `viewport` in `node/scrollbar.rs`, or scrollbars drawn in `paint_scene`.
- **Limits:** what Blitz's overlay thumbs do, the viewport does too: no thumb at rest (they
  show on scroll, also for `overflow: scroll`), no track click, no arrow buttons, no
  keyboard or AccessKit scrollbar (Blitz exposes none for boxes either). `scrollbar-gutter`
  is not parsed by Stylo for Servo (Gecko only); for overlay scrollbars CSS Overflow 3 says
  "Overlay scrollbars do not consume space", so it would change nothing here.

### 0052 Give the end time of each entry of get_animations

- **File:** `0052-Give-the-end-time-of-each-entry-of-get_animations.patch` (+23 −0, 2 files;
  the code +6).
- **Milestone:** step A4, the desktop half (`docs/ANIMATION_DESIGN.md` 8.3). **Patch rule:**
  missing feature (of our own 0037 query).
- **What / why:** [Web Animations 1](https://drafts.csswg.org/web-animations-1/#end-time),
  the end time of an animation effect: "the result of evaluating max(start delay + active
  duration + end delay, 0)"; a page reads it as `getComputedTiming().endTime`. The host
  waits for the end of the animations under a leaving block (an outro) and, as `runtime.js`
  does with `endTime`, leaves the infinite ones aside: a spinner in a dialog must not hold
  the dialog's leave until the 10 s guard. `AnimationInfo` gets `end_time` (seconds): the
  delay and duration of a transition, the delay and active duration (duration times
  iterations) of an animation, infinite for infinite iterations.
- **Without it:** the host cannot tell an infinite animation from a long one; the leave of a
  block with an infinite animation under it waits for the guard.
- **Touches:** `blitz-dom/src/animations.rs` (`AnimationInfo::end_time`, `get_animations`).
  `tests/blitz-tests/tests/animation_events.rs`.
- **Covered by:** blitz-tests `get_animations_gives_the_end_time` (measured); the host's
  `queue/leave` (the leave of `#pa`, with an infinite animation under it, ends after its
  200 ms fade; measured); host build.
- **Rebase risk:** low. **Drop when:** upstream's animation query gives the end time.
- **Look for:** `end_time` or `endTime` in blitz-dom's animation API.

### 0053 Use a button's auto inline size as fit-content in block layout

- **File:** `0053-Use-a-button-s-auto-inline-size-as-fit-content-in-bl.patch` (+124 −3, 4
  files; the code +38 −3).
- **Milestone:** desktop work queue Q3i. **Patch rule:** bug against the HTML rendering rules.
- **What / why:** HTML, [button layout](https://html.spec.whatwg.org/multipage/rendering.html#button-layout)
  (15.5.3; 15.5.4: the `button` element "is expected to depict a button and to use button
  layout"; 15.5.12: so is an `input` in the Submit Button, Reset Button or Button state): "If
  the computed value of 'inline-size' is 'auto', then the used value is the fit-content
  inline size." ("expected" here has the force of "must", 15.1.) Its `display` rule maps
  `block` to `flow-root`, so the rule holds for a `display: block` button. Blitz gave a
  block-level button the stretch width of block layout, so it filled its container.
  `stylo_taffy` gets the flag `AUTO_INLINE_SIZE_FITS_CONTENT`: with it, `size()` gives
  `fit-content` for an `auto` inline size (the box's own writing mode), which Taffy's block
  algorithm resolves as for an author's `width: fit-content`. blitz-dom sets it on a button
  (`IS_BUTTON` or `IS_BUTTON_INPUT`) in `get_block_child_style` only
  (`block_child_layout_style`). Flex and grid items keep `auto`: their alignment stretches
  them, as Chromium does (a button in a column flexbox or a grid cell is 300 px in a 300 px
  container). An absolutely positioned button keeps Taffy's sizing: the spec's "act as if
  the element is a replaced element" would shrink one with `left: 0; right: 0`, but Chromium
  stretches it (measured 2026-11-26), so browsers differ and Blitz's choice stands. An inline
  button (`inline-block`) already shrinks to fit.
- **Without it:** `<button style="display:block">` is as wide as its container; Chromium
  makes it as wide as its label, and `margin: 0 auto` centres it.
- **Touches:** `stylo_taffy/src/wrapper.rs` (`StyleFlags::AUTO_INLINE_SIZE_FITS_CONTENT`,
  `CoreStyle::size`). `blitz-dom/src/layout/mod.rs` (new `block_child_layout_style`;
  `get_block_child_style`). `tests/blitz-tests/tests/button_fit_content.rs` (new), `all.rs`.
- **Covered by:** blitz-tests `button_fit_content` (4 tests; 2 fail without it, measured
  2026-11-26: a block `button` and a block `input type=submit` at their inline twin's width,
  auto margins centre one; 2 guard: a set width, and flex and grid items stretched; a
  mutant that sets the flag for every child style fails the flex and grid guard). The host's
  `queue/buttons` (Chromium gives the same rects).
- **Rebase risk:** low. **Drop when:** upstream sizes a block-level button to fit its content.
- **Look for:** `fit_content` near `IS_BUTTON` in `stylo_taffy`, or a button flag in
  `get_block_child_style`.
- **Limits:** a table cell or caption that is a button (`display: table-cell`) goes through
  `to_taffy_style`, which reads no flags, so it is not changed. A float is already
  shrink-to-fit.

### 0054 Write the CSS of an inline svg for usvg as presentation attributes

- **File:** `0054-Write-the-CSS-of-an-inline-svg-for-usvg-as-presentat.patch` (6 files).
- **What:** an inline `<svg>` is serialized to SVG text for usvg, and usvg reads the `style`
  attributes and `<style>` elements in it with simplecss, which does not follow CSS Syntax 3: a
  value ends at a term it does not know, a function at its first `)`. `svg_source` now writes no
  CSS. The new `stylo/svg_style.rs` takes the declarations Stylo parsed for the `style` attribute
  (also those set with `set_style_property`), reads the rules of the `<style>` elements in the
  svg with cssparser, matches them with Stylo's selectors, cascades (specificity, order,
  `!important`; the style attribute after the rules of its importance), and the result is written as presentation
  attributes in place of the element's own attributes of those names. `currentColor` is replaced
  by the element's color in them.
- **Values:** a property Stylo knows has the value Stylo parsed, so an invalid declaration is
  dropped, as in browsers. A property Stylo has for Gecko only (`stop-color`, `marker`,
  `text-anchor`, `paint-order`, ...) and the ones whose values Servo's Stylo does not all parse
  or writes in another case (`USVG_VALUES`: `filter`, `image-rendering`, `stroke-linejoin`,
  `text-rendering`) are found by cssparser and written as they are: usvg reads that value as it
  reads the attribute of that name. usvg takes `mix-blend-mode`, `isolation`, `font-kerning` and
  some `image-rendering` values from CSS only; these are written in a `style` attribute, as
  keywords of a fixed list, never as text of the document.
- **Other names:** usvg takes a `style` element or attribute by its local name, so `xlink:style`
  was CSS too. None is written. Only `style` elements in the SVG or HTML namespace give rules.
- **Root:** the `transform` and `opacity` that CSS gives the root are painted by its CSS box
  alone (usvg applied them again), and no `background-color` is written.
- **Selectors:** at-rules, and selectors with a pseudo-class for a state (`:hover`) or with a
  nested list (`:not()`, `:is()`), match nothing: the source is a snapshot. usvg left them out too.
- **Without it:** `style="fill: blue *stroke:#ff0000"` on an svg child sets its stroke, though
  no browser takes it for a declaration. A style hole then sets a second property.
- **Touches:** `blitz-dom/src/stylo/svg_style.rs` (new), `stylo/mod.rs`, `node/mod.rs`,
  `node/serialize.rs` (`SerializeOpts`, `svg_source`, `write_outer_html_in_style`, one expected
  string of its tests). `tests/blitz-tests/tests/inline_svg_css.rs` (new), `all.rs`.
- **Covered by:** blitz-tests `inline_svg_css` (13 tests, all fail without it). The host's
  `queue/svg_style`: 11 checks fail without it, and its 2 pixel goldens are the ones of the host
  without it.
- **Rebase risk:** medium: `PROPERTIES` is usvg's `AId::is_presentation`; compare them when usvg
  moves, and the properties it ignores as attributes (`parse_svg_element`) with `style_only`.
- **Drop when:** usvg reads CSS by CSS Syntax 3, or Blitz hands it computed styles.
- **Look for:** `svg_source`, `resolve_current_color`, `DeclarationTokenizer` in usvg.
- **Limits:** a rule that depends on an element outside the svg is matched when the svg is built;
  a later class change out there does not build it again (the `inline_svg_restyle` failures are
  the same limit for `currentColor`). A CSS `transform` with units (`rotate(45deg)`) and a value
  with `var()` are not read by usvg, as before. Blitz itself takes `xlink:style` for the style
  attribute (`ElementData::attr` and the mutator compare local names): Stylo reads its text. A CSS `filter`, `clip-path` or `mask` of the
  root is applied by its CSS box and by usvg, as before.
### 0055 Follow a focused link with Enter

- **File:** `0055-Follow-a-focused-link-with-Enter.patch` (+938 −8, 7 files; the code +37 −8).
- **Milestone:** BOINK_CONSOLIDATE LK1, KB1 (file input), LB1 (label). **Patch rule:** missing
  feature (LK1, KB1); bug, a crash (LB1).
- **What / why:** 0009 gives buttons, checkboxes and radio buttons their keyboard activation; a
  focused link had none, so a keyboard user could not follow it. Enter on keydown now queues the
  same synthetic click for a focused `a` with an `href`. The click's handlers run, and its
  default action (`handle_click`) scrolls to a fragment or calls the `NavigationProvider`, as
  for a pointer click; there is no second way to a navigation. As in Chromium 156 (measured
  2026-12-01, real key presses):
  - an auto-repeated keydown does not click a link (a button it does, as before), so a held
    Enter opens one page;
  - any modifier, Ctrl, Alt and Meta too (a button takes Shift only, as before);
  - Space, and Enter's keyup, do nothing; nor does Enter at an `a` with no `href` or at another
    focused element inside a link (a button in one is a button: its click reaches the link);
  - a prevented keydown gives no click, a prevented click no navigation; the `href` and the
    focus are read after the keydown's handlers.
- **KB1, file input:** a focused `input type=file` (the type in any ASCII case) is pressed as a
  button: Enter clicks it on keydown, at each auto-repeat too, Space on keyup after a Space
  keydown on it, with Shift alone of the modifiers; the host opens its file chooser at the click
  (`router.rs`, `FILE_CLICKS`). As Chromium 156 (measured 2026-12-01, real key presses), but for
  Ctrl, Alt or Meta with Space, which Chromium takes and Blitz does not (as for a button).
- **KB1, summary:** the first `summary` of a `details` (also when it is not the first child) is
  pressed the same way; the click's default action (upstream's summary branch of
  `handle_click`) toggles the details' `open`. Another summary, and a summary outside a
  `details`, take no key (Chromium 156: such a summary is not even focusable; on Blitz every
  summary is, a Tab-order difference left as it is).
- **LB1, label:** upstream's label branch of `handle_click` gives the click to the label's
  control. For a click that came from the control (or from inside it), the walk up from the
  control reaches the label again; a control that no branch takes (a file input without the
  `file-input` feature, which the host and blitz-tests build without; an `input type=button`)
  was given the click again without end: a stack overflow at a click on such a control in its
  label, and at a click on the label itself (measured 2026-12-02). Now the label does nothing
  when the control is the click's target or one of its ancestors (HTML, the label element's
  activation behavior). Key clicks (LK1, KB1) take the same default action.
- **Without it:** Enter on a focused link does nothing; Enter and Space on a focused file input
  or a details' summary do nothing; a click on a file input or a button input inside its label, or on that label,
  aborts the app.
- **Touches:** `blitz-dom/src/events/keyboard.rs` (`handle_activation_key`, from 0009),
  `blitz-dom/src/events/pointer.rs` (`handle_click`, the label branch).
  `tests/blitz-tests/tests/link_keyboard.rs`, `file_input_keyboard.rs`,
  `label_control_click.rs`, `summary_keyboard.rs` (new), `all.rs`.
- **Covered by:** blitz-tests `link_keyboard` (7 tests; 5 fail without it, 2 check that it does
  not activate too much). The host's `links/enter` (fails without it at its first Enter) and the
  link check in a real window (a press, a refused scheme, Space, and an Enter held through 21
  repeats: one call of the opener). `file_input_keyboard` (7 tests; 5 fail without the keyboard
  change, 2 check that it does not activate too much; the uppercase type is killed by a mutant
  that compares the type with its case, and the label test ends in a stack overflow without
  the label change). `label_control_click` (5 tests; the 3 clicks on a control in its label or
  on the label end in a stack overflow without the label change; a label that never clicks its
  control fails the 2 others: a checkbox in its label, labels with `for`). `summary_keyboard`
  (5 tests; 4 fail without the summary change; a mutant that takes every summary fails
  `another_summary_takes_no_key`, one that takes only a first child fails
  `the_first_summary_need_not_be_the_first_child`). The specs
  `tests/parity/specs/file_keys.scm` and `details.scm` (web and Blitz) and the files check of `scripts/blitz.sh
  a11y` (Return and space on the focused file input, real keys).
- **Rebase risk:** low. Two conditions in a function of ours and one guard in upstream's label
  branch. **Drop when:** upstream follows a focused link on Enter, presses a focused file input
  and a details' summary from the keyboard and stops the label's click at its own control (each
  part on its own).
- **Look for:** as 0009. If upstream has it and this patch stays, a link is followed twice. If
  upstream's label branch changes, keep a test that clicks a file input in its label.
- **Limits:** a modifier is in the click's `mods`, which `handle_click` does not read (nor for a
  pointer click): a new tab or window is the browser's. A link inside a disabled button gets no
  click (0022), and a link with a `disabled` attribute of its own gets one that does not follow
  it, as with a pointer (`handle_click`); Chromium follows both. `handle_click` knows no `area`.
  A window that gets the input focus while Enter is held gets keydowns that are not
  auto-repeats (winit-x11: its synthetic press, then the first real one), and each follows the
  focused link: two calls of the opener per focus-in (measured 2026-12-01). A click on a label
  runs its control's default action only (no `click` event at the control), so a click on the
  label of a file input opens no chooser (docs/RECIPES.md, recipe 5).

### 0056 Undo and redo in text inputs

- **File:** `0056-Undo-and-redo-in-text-inputs.patch` (+1325 −2, 9 files).
- **Milestone:** UR1 (from KT7's 0054). **Patch rule:** missing feature (UI Events and Input
  Events name `historyUndo` and `historyRedo`; every browser has them).
- **What / why:** neither Blitz nor parley keeps a text history. `TextInputData` gets one per
  field (`node/text_history.rs`), an `Option<Box<TextHistory>>` made at the first edit (8 bytes
  in a field nobody edits): steps of the replaced range with its old and new text and the
  selection before and after; at most 1000 steps and 1 MiB of text per field, its largest step
  not counted (so one large paste drops no step). `undo_key`: Ctrl+Z, and Ctrl+Shift+Z and
  Ctrl+Y (macOS: Cmd+Z and Cmd+Shift+Z); the letter by `shortcut_letter` (`util.rs`): the key's
  own letter in a Latin layout, the `code` in a layout of another script. The one entry is
  `BaseDocument::undo_or_redo_text_input` (`events/keyboard.rs`): nothing in a disabled or
  `readonly` field or while composing; else one step, one `input` event, the caret scrolled
  into view and the accessibility node marked. `edit` wraps the key, Apple command and IME
  edits: it compares the text before and after, so every edit is recorded. **Grouping:**
  adjacent typing is one step, adjacent Backspaces one, adjacent Deletes one; a caret move, a
  pointer press, a blur, Enter, each word delete, a cut, a paste, an IME composition or a
  replaced selection is a step of its own or starts one; a pause does not. A composition is one
  step from before its first preedit to its commit; an empty preedit (winit sends one before
  the commit) keeps it open, and the next edit of another kind, an undo, a pointer press or a
  blur closes it. **Writes of the value:** `set_text` with another text ends the history,
  unless it comes between `begin_answer` and `end_answer`, which the host calls around the
  updates that answer the field's own edit (undo and redo included). Then the text between the
  top undo and the top redo step becomes the written one: the edit and its answer are one step,
  and a rewritten undo or redo keeps the steps on both sides; the selection the write left is
  the step's selection after. A step applies only where its text stands; else the history
  ends.
- **Without it:** the keys do nothing; the host does not compile.
- **Touches:** `node/text.rs` (`set_text`, `begin_answer`, `end_answer`, `edit`, `undo_or_redo`,
  the three `apply_*`), new `node/text_history.rs`, `node/mod.rs`, `node/node.rs` (`blur`),
  `events/keyboard.rs` (`handle_key_or_input_event`, `undo_or_redo_text_input`),
  `events/pointer.rs` (`handle_pointerdown`), `util.rs` (`shortcut_letter`),
  `tests/blitz-tests/tests/text_undo.rs` (new), `all.rs`.
- **Covered by:** blitz-dom `text_history` (20 tests) and `events::keyboard::tests` (1), and
  blitz-tests `text_undo` (5); the Blitz
  mutants of UR1 (`docs/gpu/blitz-design.md` 12 "UR1"). The host's `m3/undo` fails at its first
  undo without it (measured).
- **Rebase risk:** medium (`apply_keypress_event`, `apply_apple_standard_keybinding` and
  `apply_ime_event` get a wrapper). **Drop when:** upstream has an undo history. Keep
  `begin_answer` in mind then: a history that does not know the app's answers gives texts
  nobody wrote.
- **Look for:** `undo` in `blitz-dom` or parley's `PlainEditor`.
- **Limits:** Blitz edits a `readonly` field by typing (as before). No `undo:` or `redo:`
  selector of macOS is handled. (A program's edit through `with_text_input` was not recorded,
  and each key copied the whole text: 0068.)

### 0057 Copy, cut and paste under caps lock

- **File:** `0057-Copy-cut-and-paste-under-caps-lock.patch` (+65 −11, 3 files).
- **Milestone:** UR1 (from KT7's 0055). **Patch rule:** bug.
- **What / why:** Ctrl+C, X and V in a text input matched the lower-case letter only, and these,
  Ctrl+A and Ctrl+C of the document's selection had no letter in a layout of another script.
  All use 0056's `shortcut_letter`. In a text input Ctrl+Shift+C and X do nothing, under caps
  lock too (there the letter is the lower-case one), and Ctrl+Shift+V pastes as Ctrl+V does.
- **Without it:** copy, cut and paste do nothing under caps lock, nor in a Cyrillic or Greek
  layout; Ctrl+Shift+V does nothing.
- **Touches:** `node/text.rs` (`edit_by_key`, next to 0056's lines), `events/keyboard.rs`, a test in
  `text_history.rs`.
- **Covered by:** blitz-dom `copy_cut_and_paste_in_every_layout`; `m3/undo`. The document copy
  has no test.
- **Rebase risk:** low. **Drop when:** upstream matches the letters without regard to case.
- **Look for:** `"c" | "x" | "v"` in `text.rs`.

### 0058 Submit a form implicitly as HTML says, and block a submit on a missing required value

- **File:** `0058-Submit-a-form-implicitly-as-HTML-says-and-block-a-su.patch` (+477 −40, 6 files;
  the code +246 −40).
- **Milestone:** BOINK_CONSOLIDATE KB2 and KB9. **Patch rule:** bug (implicit submission) and
  missing feature (constraint validation of `required`).
- **What / why:** Enter in a form control is HTML's implicit submission
  (`BaseDocument::submit_implicitly`). The form's default button, its first submit button in
  tree order (one outside the form by its `form` attribute too), gets a synthetic click, whose
  activation behaviour submits the form; a disabled default button submits nothing. A form with
  no submit button is submitted only from its one field that blocks implicit submission. An
  `input` with no `type`, an unknown one or one in another case is in the Text state
  (`input_type_state`). Enter in an `input` with no text editor (a checkbox, a radio button, a
  range, a date) does the same (`handle_enter_in_form_control`), not with Ctrl, Alt or Meta, and
  not in a button, file or color input; as in Chromium, it submits no form that has no submit
  button. Before, Blitz submitted at once with no click, also past a disabled button, counted no
  untyped field (two of them submitted), and Enter in a checkbox, radio, range or date did
  nothing. A click on an `input type=image` submits its form now, as on any submit button
  (`is_submit_button`, shared by the click and the default button).
  `request_form_submit` validates first, unless the form has `novalidate` or the submitter
  `formnovalidate`: a control that is suffering from being missing (`required` on an empty text
  field or `textarea`, on an unchecked checkbox, on a radio group with no checked button; a
  disabled or `readonly` control is barred) blocks the submit, and the first such control in
  tree order takes the focus. All cases measured against the web runner's Chromium (`tests/parity/specs`,
  the same verdict lines on the web).
- **Without it:** the cases above as before; an empty `required` field does not block a submit.
- **Touches:** `blitz-dom/src/form.rs` (`request_form_submit`; new `submit_implicitly`,
  `controls_of`, `first_control_of`, `default_button`, `no_validate`, `first_missing_control`,
  `is_value_missing`, `input_type_state`, `is_submit_button`, `is_checked`).
  `blitz-dom/src/events/keyboard.rs` (`implicit_form_submission` replaced by
  `handle_enter_in_form_control`; the `Submit` arm of `apply_generated_text_input_event`).
  `blitz-dom/src/events/mod.rs` (`handle_dom_event`, the `KeyDown` arm).
  `blitz-dom/src/events/pointer.rs` (`handle_click`, the submit-button arm).
  `tests/blitz-tests/tests/implicit_submission.rs` (new), `all.rs`.
- **Covered by:** blitz-tests `implicit_submission` (8 tests; all fail without it but
  `what_is_not_missing_a_value`, which checks that it does not block too much). The host's
  `tests/parity/specs/submit_enter.scm` and `submit_required.scm` (fail without it), and
  `m3/signup` (Enter with a disabled submit button).
- **Rebase risk:** medium. It edits 0001's lines; upstream may change `form.rs`.
  **Drop when:** upstream submits implicitly through the default button and validates
  `required`.
- **Look for:** a default button or `requestSubmit` validation in `form.rs`. If upstream has
  them and this patch stays, a default button gets two clicks or a submit is checked twice.
- **Limits:** no `invalid` event and no message; only `required` (not `pattern`, `min`, `max`,
  `step`, `minlength`, `maxlength`, the `email` and `url` formats, a custom validity), and not on
  a `select` or a file input (0061 scrolls the invalid control into view). With a disabled
  first submit button, Enter in a checkbox submits nothing (Chromium clicks the next enabled
  one; the spec says nothing). `docs/RECIPES.md` recipe 5.

### 0059 Paste as a field takes it; a canceled composition is an input

- **File:** `0059-Paste-as-a-field-takes-it-a-canceled-composition-is-.patch` (+320 −7, 6 files).
- **Milestone:** PS1, IM1. **Patch rule:** bug (HTML: the value of a text, search, password,
  email, tel or url field has no line break, a number field's is a number; Input Events: a
  composition that changes the text sends `input`).
- **What / why:** a paste (`UiEvent::Paste`) went to the field as an IME commit and nothing
  more: a one-line field kept the line breaks, a number field took any text, the caret was not
  scrolled into view and the accessibility node was not marked. `BaseDocument::paste_text`
  (`events/ime.rs`) inserts it, then scrolls and marks as for a key. `user_text` (`node/text.rs`)
  is what a field takes of typed, pasted or committed text, measured in Chromium 156: a one-line
  field drops the line breaks at the end and makes each other one (CR LF, CR or LF) a space; a
  textarea makes CR LF and CR an LF; a number field (`TextInputData::is_number`, set in
  `create_text_editor`) keeps 0 to 9, `.`, `e`, `E`, `+` and `-`. Text with nothing the field
  takes deletes the selection and inserts nothing; at a caret it changes nothing. A composition
  over a selection that ends with no commit (an empty preedit, the IME disabled) left the text
  without the selection and sent no `input`; `edit` sends one when a composition ends and the
  text differs from the text before its first preedit.
- **Without it:** `"a\nb"` pasted into a one-line field and its model, `"12abc"` in a number
  field; the caret out of view after a long paste; a stale accessible value; after a canceled
  composition over a selection the model keeps the old text.
- **Touches:** `node/text.rs` (`TextInputData::is_number`, `edit`, `edit_by_key`,
  `edit_by_ime`, `user_text`, tests), `events/ime.rs` (`paste_text`), `events/driver.rs`
  (`UiEvent::Paste`), `layout/construct.rs` (`create_text_editor`),
  `tests/blitz-tests/tests/text_paste.rs` (new), `all.rs`.
- **Covered by:** blitz-dom `node::text` (3 tests), blitz-tests `text_paste` (5 tests, each
  fails without 0059); the host's `m3/paste` (measured).
- **Rebase risk:** low. **Drop when:** upstream filters inserted text by the field's type and
  sends `input` at a canceled composition.
- **Look for:** `UiEvent::Paste` in `driver.rs`; `clear_compose` in `text.rs`.
- **Limits:** the value is the text shown (no value sanitization: Chromium gives `3` for `+3`
  and an empty value for `..` in a number field, and trims an email field's value). The
  `type` attribute is read when the field's box is built. macOS `insertLineBreak:` still inserts a
  line break in a one-line field.

### 0060 Let the embedder end a text input's undo history

- **File:** `0060-Let-the-embedder-end-a-text-input-s-undo-history.patch` (+28, 2 files).
- **Milestone:** JF1d. **Patch rule:** feature for the host.
- **What / why:** `TextInputData::end_history` forgets the undo and redo steps, as a write of
  the value outside an answer does. The host holds the app's value back while an input method
  composes (behavior I1) and drops it at the commit, so the text stays the composed one; that
  write answers nothing, so no undo may go back behind it (behavior section 7, point 3).
- **Without it:** after a commit over a held write, Ctrl+Z undoes the commit (the host does not
  build: it calls `end_history`).
- **Touches:** `node/text.rs` (next to 0056's `end_answer`), a test in `text_undo.rs`.
- **Covered by:** blitz-tests `end_history_forgets_the_steps`; the spec
  `tests/blitz/edits/u9-write-then-commit-ends.scm`.
- **Rebase risk:** low. **Drop when:** upstream has a way to end a field's history.
- **Look for:** `end_history` in `text.rs`.

### 0061 Scroll by keys, scroll the focus into view, scrollers are Tab stops

- **File:** `0061-Scroll-by-keys-scroll-the-focus-into-view-scrollers-.patch` (+765 −13, 8 files).
- **Milestone:** KB4. **Patch rule:** missing features (HTML: the focusing steps of `focus()`
  scroll the element into view; the user agent scrolls by keys; CSS Overflow: a scroll container
  is scrollable by the keyboard) and a bug (Tab left the focused element out of view). Each rule
  is Chromium 156's, measured (`docs/gpu/blitz-design.md` 12 "KB4").
- **What / why:** no key scrolled the page or a box, the element that Tab or `focus()` focused
  stayed out of view, and a box with no focusable child could not be reached by the keyboard.
  Keys: `handle_scroll_key` (`events/keyboard.rs`, the keydown's default action) and
  `BaseDocument::scroll_by_key` (`scrolling.rs`): an arrow 40 px, Page Up and Down, Space and
  Shift+Space `floor(0.875 * scrollport)`, Home and End (also with Ctrl) to the start and the
  end; none with Alt, Meta, Shift (but Shift+Space) or Ctrl (but Home and End); from the focused
  element, else `mousedown_node_id`, the first box up its DOM parents that can still move that
  way, else the viewport; at once. The focused element keeps the keys it takes
  (`takes_scroll_key`). Focus: `set_focus_to` keeps the element in `focus_reveal`, and `resolve`
  scrolls it into view after layout (`scroll_focus_into_view`, Chromium's `CenterIfNeeded`:
  each scroll container on the containing block chain, then the viewport, with the rect each box
  shows passed on). A focus that a pointer gives does not (`focus_to(.., false)` in
  `pointer.rs` and `events/mod.rs`). Tab stop: `is_focusable_scroller`, asked by the Tab walk
  (`is_sequentially_focusable`), `set_focus_to` and the focus fixup (`can_focus_now`), not by the
  pointer's focus.
- **Without it:** no key scrolls; Tab to an element below the fold leaves the page where it
  was; Tab passes over a scrolling box of text.
- **Touches:** `scrolling.rs` (`KeyScrollStep`, `border_box_origin`, `clip`, `reveal_delta`,
  `scroll_focus_into_view`, `is_focusable_scroller`, `overflows_for_keys`,
  `has_keyboard_focusable_descendant`, `scroll_by_key`, `KEY_LINE_STEP`), `document.rs`
  (`focus_reveal`, `is_sequentially_focusable`, `can_focus_now`, `focus_to`; the filters of
  `focus_next_node` and `focus_prev_node`, `set_focus_to`, `run_focus_fixup`),
  `events/keyboard.rs` (`handle_scroll_key`, `takes_scroll_key`), `events/mod.rs` (the keydown
  arm; the sub-document and custom widget focus), `events/pointer.rs` (each pointer focus),
  `resolve.rs` (after `clamp_scroll_animation`), `tests/blitz-tests/tests/keyboard_scroll.rs`
  (new), `all.rs`.
- **Covered by:** blitz-tests `keyboard_scroll` (12 tests, 11 fail without 0061; the 12th,
  `a_prevented_key_does_not_scroll`, checks that nothing scrolls), 30 mutants of its code each
  killed by them; the host's `tests/parity/specs/key_scroll.scm` (web and Blitz, the same verdict;
  fails without 0061) and its app mutants in `scripts/spec-parity-mutants.txt`.
- **Rebase risk:** medium. It edits 0031's and 0050's `set_focus_to`, `run_focus_fixup` and
  `focus_on_pointerdown`, 0055's label and summary focus in `handle_click`, and 0058's keydown
  arm. 0062 (KB8) adds its radio rule to the first operand of `is_sequentially_focusable` and
  the arrows of a radio button in a group to `takes_scroll_key`. **Drop when:** upstream scrolls by keys, scrolls the focus into
  view and makes scrollers keyboard-focusable.
- **Look for:** a keydown arm for arrows or Page Down in `events/mod.rs` or `keyboard.rs`; a
  scroll into view in `set_focus_to`; a scroller test in `flush_is_focussable` or the Tab walk.
  If upstream has them and this patch stays, a key scrolls twice or a box is two Tab stops.
- **Limits:** the keys scroll at once (Chrome animates them by default); no caret reveal when a
  key moves the caret of a text field that is out of view; a `textarea` keeps Page Up and Page Down also with the caret on its
  first or last line, where Chromium scrolls the page; a box with `scroll-behavior: smooth`
  moves at once for the focus (a radio button with others in its group keeps the arrows since
  0062; a range uses its keys since 0063, a `select` since 0065). `docs/RECIPES.md` recipe 5.

### 0062 Move through a radio group with the arrow keys and Tab to it once; autofocus as HTML says

- **File:** `0062-Move-through-a-radio-group-with-the-arrow-keys-and-T.patch` (+613 −56, 10
  files; the code +210 −56).
- **Milestone:** BOINK_CONSOLIDATE KB8 and KB10. **Patch rule:** bug (a radio button group is
  its name and form owner; `autofocus` takes the first candidate, once) and missing feature
  (the arrow keys and the Tab stop of a group, which HTML leaves to the user agent: Chromium's
  rules, measured in Chromium 156: 102 radio cases, 15 autofocus cases, 53 cases of the
  arrows' scroll and the scroll into view).
- **What / why:** a radio button group (HTML: the same non-empty name, compared
  case-sensitively, and the same form owner; `BaseDocument::in_same_radio_group`,
  `radio_group`) is what a check unchecks (`check_radio`, from `handle_click`; before,
  `toggle_radio` unchecked every element of that name in the document, in other forms and
  checkboxes too). The arrow keys on a focused radio button of a group
  (`handle_radio_arrow_key`, in `handle_dom_event`'s `KeyDown` arm): ArrowDown and ArrowRight
  move the focus to the next radio button of the group in tree order, ArrowUp and ArrowLeft to
  the previous one (Left and Right swap under `direction: rtl`), past the end to the other end,
  skipping one that cannot take the focus (disabled, not rendered, inert); the one reached gets
  a synthetic click, which checks it with `input` and `change`, and is scrolled into view
  (`set_focus_to`, 0061), as in Chromium. Not with Ctrl, Alt or Meta. A radio button keeps an
  arrow only when the arrow moves the selection (`radio_arrow_target`, asked by 0061's
  `takes_scroll_key`): alone in its group, or when no other radio button of the group can take
  the focus, the arrow scrolls the page, as in Chromium (measured: a disabled or hidden partner
  too). Tab: the rule is in the first operand of 0061's `BaseDocument::is_sequentially_focusable`,
  the Tab walk's test, beside its scroller clause; a group has one Tab stop
  (`is_radio_tab_stop`): its checked radio button when that one is sequentially focusable, else
  its first sequentially focusable one in tree order, in both directions. Before, the arrows
  did nothing and Tab stopped at every radio button. `autofocus` (feature `autofocus`, off in
  Blitz's defaults; the host turns it on): HTML's autofocus candidates
  (`DocumentMutator::flush_autofocus_candidates`, `BaseDocument::autofocus_processed`): the first
  inserted element with the attribute that can take the focus takes it, any focusable area;
  once one took it, or when the focus was already on an element at the flush, later ones are
  ignored; it is scrolled into view (`set_focus_to`), as in Chromium. Before, the last one inserted in a mutation took it, only a sequentially focusable
  one, and every later insertion of one took the focus again.
- **Without it:** the cases above as before; in the host, `autofocus` does nothing (the
  feature is off).
- **Touches:** `blitz-dom/src/form.rs` (new `radio_group_name`, `in_same_radio_group`,
  `radio_group`, `is_radio_tab_stop`, `check_radio`). `blitz-dom/src/document.rs`
  (`is_sequentially_focusable`, its first operand; `toggle_radio` removed; the field
  `autofocus_processed`). `blitz-dom/src/events/keyboard.rs` (new `handle_radio_arrow_key`,
  `radio_arrow_target`; `handle_scroll_key`, `takes_scroll_key`: it takes the document and the
  focused node's id). `blitz-dom/src/events/mod.rs` (`handle_dom_event`, the `KeyDown`
  arm, after `handle_scroll_key`). `blitz-dom/src/events/pointer.rs` (`handle_click`, the radio arm).
  `blitz-dom/src/mutator.rs` (`autofocus_candidates` in place of `node_to_autofocus`;
  `flush`, `process_added_subtree`, new `flush_autofocus_candidates`).
  `tests/blitz-tests/tests/radio_group_keys.rs`, `autofocus_candidates.rs` (new), `all.rs`,
  `keyboard_scroll.rs` (two tests).
- **Covered by:** blitz-tests `radio_group_keys` (9 tests; all fail without it but
  `arrows_with_control_alt_or_meta_do_nothing`, which checks that it does not do too much),
  `autofocus_candidates` (7 tests; 4 fail without it; `the_autofocus_element_is_scrolled_into_view`
  passes with the old autofocus code too) and `keyboard_scroll`'s
  `a_radio_button_keeps_the_arrows_only_in_a_group` and
  `the_radio_button_an_arrow_reaches_is_scrolled_into_view` (both fail without it), each of 22
  mutants of the code killed by one of them. `tests/blitz/m5/space.scm` reached the second radio button of a group by Tab; it
  moves the focus there with the spec step `focus` now. The host's `tests/parity/specs/radio_keys.scm` and `autofocus.scm` (the same
  verdict on the web runner's Chromium), and the `keys` check of `blitz-a11y` (real keys in a
  window: the first key in the autofocus field, ArrowDown on a radio button).
- **Rebase risk:** medium. It edits 0061's `is_sequentially_focusable`, `takes_scroll_key` and
  keydown arm; upstream may change `focus_next_node` or the `autofocus` code.
  **Drop when:** upstream groups radio buttons by form owner, moves through a group with the
  arrows, stops once per group, and keeps HTML's autofocus candidates.
- **Look for:** an arrow-key arm for radio buttons in `keyboard.rs`; a group test in the Tab
  walk; `node_to_autofocus` replaced upstream. If upstream has the arrows and this patch stays,
  an arrow moves two radio buttons.
- **Limits:** radio buttons with no name (or an empty one) are in no group, as HTML says: the
  arrows scroll the page on them (Chromium moves among those of the same form and checks one
  without unchecking the other). `autofocus="false"` is ignored, Blitz's choice for Dioxus (HTML and
  Chromium focus it). No `dialog` focusing steps (Blitz has no `showModal`). Each Tab and
  arrow key walks the document once per radio button it meets.

### 0063 Give input type=range its value, keys, pointer, paint and accessible value

- **File:** `0063-Give-input-type-range-its-value-keys-pointer-paint-a.patch` (+916 −23, 13
  files; the code +500 −23).
- **Milestone:** BOINK_CONSOLIDATE DF3. **Patch rule:** missing feature (HTML's Range state:
  the value's sanitization, the step base, the default value; the keys, the pointer and the
  look, which HTML leaves to the user agent: Chromium's, measured in Chromium 156 on 197 cases).
- **What / why:** a range was an empty inline box (the input's border, no size of its own)
  with the Slider role and nothing else: no value, no key, no pointer. `blitz-dom/src/range.rs`
  (new): `RangeInput::of` reads the bounds, the step and the value on every read: the user's
  value (`SpecialElementData::RangeValue`) since the `value` attribute was last written, else
  the attribute, sanitized as HTML says (the middle when it is no number; clamped to `min`,
  default 0, and `max`, default 100 and at least the minimum; on a step of `step`, default 1,
  none with `any`, from the step base: `min`, else the `value` attribute; of two steps the
  greater; a step over the maximum goes one back), rounded to 15 significant digits (Chromium's
  decimal arithmetic). A write of the `value` attribute takes the user's value's place
  (`ElementData::forget_range_value`, from the mutator's `set_attribute` and
  `clear_attribute`), as a write of a text field's value does; the user's changes do not write
  the attribute, so an embedder's render law sees the attribute it wrote.
  `BaseDocument::set_range_value` (public: an embedder's accessibility action uses it) and
  `input_range_value` (with `input`), `commit_range_value` (`change` when the value is not the
  one before). Keys (`handle_range_key`, in `handle_dom_event`'s `KeyDown` arm after the radio
  arrows): ArrowUp and ArrowRight add the step (a hundredth of the range with `any`), ArrowDown
  and ArrowLeft take it away (Left and Right swap under `direction: rtl`), Page Up and Page
  Down a tenth of the range, at least the step, Home and End the ends; any modifier; `input`
  then `change`; nothing when the value stays or the range is disabled. 0061's
  `takes_scroll_key` already keeps those keys on a range. Pointer (`pointer.rs`): a main-button
  press on a range off its 16 px thumb puts the thumb's centre at the pointer (half a thumb from
  each end of the content box is an end; from the right under rtl) with `input`, then the focus
  moves; `DragMode::Range` makes the thumb follow the pointer, also outside the range, an
  `input` per change; the release sends `change` when the value is not the one before the
  press, then the click (the one drag that ends with a click). Another button only focuses.
  Paint (`blitz-paint`, `draw_range` from `draw_input`): Chromium's 8 px track with round ends
  2 px in from each end of the content box, the accent up to the thumb and `#efefef` with a
  `#b2b2b2` edge after it, and a 16 px thumb in the accent; gray when disabled. The accent is
  0033's rule, now `ElementCx::accent_color` (`accent-color`, else `color`). UA sheet:
  `input[type="range" i]` 129 x 16 px, a 2 px margin, no border, padding or background.
  Accessibility: the numeric value, minimum, maximum and step (before `aria-valuenow` and its
  friends, which take their place, as in Chromium), and the SetValue action when not disabled.
- **Without it:** a range shows nothing, takes no key and no pointer, and has no value for an
  embedder or an assistive technology.
- **Touches:** `blitz-dom/src/range.rs` (new), `lib.rs` (the module, `RangeInput`,
  `format_range_value`, `RANGE_THUMB_SIZE`), `node/element.rs` (`SpecialElementData::RangeValue`
  and its `Clone`, `Debug`), `mutator.rs` (`set_attribute`, `clear_attribute`, the drop
  match), `document.rs` (`drag_references_node`), `events/keyboard.rs` (new
  `handle_range_key`), `events/mod.rs` (its call), `events/pointer.rs` (`RangeDragState`,
  `DragMode::Range`, `handle_pointerdown`'s `ClickTarget::Range`, `handle_pointermove`,
  `handle_pointerup`, new `range_geometry`, `move_range_thumb`), `accessibility.rs`,
  `assets/default.css`; `blitz-paint/src/render/form_controls.rs` (`draw_input`, new
  `accent_color` from its lines, new `draw_range`). `tests/blitz-tests/tests/range_input.rs`
  (new), `all.rs`.
- **Covered by:** blitz-tests `range_input` (15 tests; 14 fail without it, measured on the
  series to 0062: `a_disabled_range_takes_no_key_and_no_pointer` checks that nothing happens),
  blitz-dom `range::tests` (2), each of 36 mutants of the code killed by one of them. The
  host's `tests/parity/specs/range.scm` (the same verdict on the web runner's Chromium) and the
  `keys` check of `blitz-a11y` (the AT-SPI Value interface, `SetCurrentValue`, a real key).
- **Rebase risk:** low. New code, and one arm or line in `handle_dom_event`,
  `handle_pointerdown`, `handle_pointermove`, `handle_pointerup`, `set_attribute`,
  `clear_attribute` and `draw_input`. **Drop when:** upstream has a range control with
  HTML's value; compare the keys, the pointer and the events with the tests.
- **Look for:** `type=range` or `Slider` in `layout/construct.rs`, `events/`, `blitz-paint`. If
  upstream has the keys and this patch stays, a key moves the value twice.
- **Limits:** no vertical range (`writing-mode`), no `list` tick marks, no pointer capture (the
  `pointerup` and `click` of a drag released outside the range go to the element under the
  pointer; Chromium's go to the range), the thumb 16 px for any box height.

### 0064 Modal dialogs: showModal and close, the top layer, inertness, Escape

- **File:** `0064-Modal-dialogs-showModal-and-close-the-top-layer-iner.patch` (+1107 −21, 19 files; the code +498 −21; 64,755 B).
- **Milestone:** BOINK_CONSOLIDATE DF6. **Patch rule:** missing feature (HTML's `showModal()`,
  `close()`, the top layer, the inertness of a document blocked by a modal dialog, the close
  request of Escape with `cancel` and `close`, the `dialog` form method, `:modal` and
  `::backdrop`), with Chromium 156 as the reference where HTML leaves a choice (60 cases
  measured in the sandbox; `docs/gpu/blitz-design.md` 12 "DF6" has the table); and a crash
  (`Node::absolute_position` unwrapped a containing block that was gone).
- **What / why:** `BaseDocument::show_modal` adds `open`, pushes the dialog on the top layer
  (`NodeTree::top_layer`) with the `MODAL` element state, which `:modal` now matches (it never
  did, so the UA sheet's `dialog:modal` rules never applied), and runs the dialog focusing
  steps (`dialog_focus_delegate`: the first descendant with `autofocus` that can take the
  focus, else the first that can, else the dialog; `set_focus_to`, so it is scrolled into
  view). A modal dialog that is modal already is left as it is; an open one that is not modal
  is refused (`ShowModalError::OpenNotModal`). `close_dialog` removes `open`, takes it out
  of the top layer, gives the focus back to the element that had it before (`focus_to`, not
  scrolled; refused when that one is inert) and queues `close`. Escape (a keydown nothing
  canceled; `handle_escape_key`) queues a cancelable `cancel` at the topmost modal dialog with
  `open`; its default action closes it. A `<form method="dialog">` (or `formmethod`) closes
  its dialog as its submission (`is_dialog_submission`, `submit_to_dialog`). While the top
  layer has a modal dialog, `Node::is_inert` (0050) is true for every node outside the
  topmost one, so the hit test, `can_focus_now` (focus by code, the focus fixup, `autofocus`),
  0061's Tab walk and scroller stop, 0062's radio arrows, a click's focus and the AccessKit
  Focus action pass over the page; a modal dialog is a focusable area and gets the modal state
  in the accessibility tree, which is built again when the top layer changes. `paint_scene`
  paints the top layer after the document, each dialog over a viewport rectangle of its
  `::backdrop`'s `background-color` (`resolve_backdrops`, computed lazily after the style
  pass), placed as the root element places a box it hoists and clipped to the viewport only;
  `hit_with_scrollbar` asks the top layer first (`hit_top_layer`): the topmost dialog with a
  box answers with its content, or with itself for its backdrop. A flush of the mutator drops
  a dialog that left the document (`prune_top_layer`, no `close`). `DomEventData::Cancel` and
  `Close` are new events (neither bubbles; `cancel` is cancelable). `Node::absolute_position`
  stops at a containing block that is no longer in the tree, as `hoisted_child_position`
  does: a dialog's content keeps the layout of its last open (its anonymous blocks are gone
  after the close), and the focus events of the next `show_modal` asked for its position
  before the next layout.
- **Without it:** `:modal` never matches; no top layer, no inert page, Escape does nothing
  to a dialog, a dialog form submits as a `get` form; `dioxus-native` and the host have no way
  to show a modal dialog.
- **Touches:** `blitz-dom/src/dialog.rs` (new: `show_modal`, `close_dialog`, `is_modal`,
  `request_dialog_close`, `prune_top_layer`, `set_modal`, `dialog_focus_delegate`,
  `backdrop_color`, `hit_top_layer`, `has_box`). `blitz-dom/src/tree.rs` (`top_layer`,
  `modal_blocker`). `blitz-dom/src/node/node.rs` (`is_modal`, `is_inert`,
  `is_focusable_area`, `absolute_position`; `to_hit_coordinates` pub(crate)).
  `blitz-dom/src/document.rs` (fields `dialog_return_focus`, `backdrops`; `can_focus_now`
  pub(crate); `hit_with_scrollbar`). `blitz-dom/src/stylo/dom.rs` (`NonTSPseudoClass::Modal`).
  `blitz-dom/src/stylo/traversal.rs` (new `resolve_backdrops`), `resolve.rs` (its call after
  the focus fixup's restyle). `blitz-dom/src/mutator.rs` (`flush`: `prune_top_layer` before the
  focus fixup). `blitz-dom/src/events/keyboard.rs` (new `handle_escape_key`, before 0062's
  `handle_radio_arrow_key`), `events/mod.rs` (the first line of the `KeyDown` arm; the
  `Submit`, `Cancel` and `Close` arms), `events/pointer.rs` (`focus_on_pointerdown`: a modal
  dialog takes a click's focus). `blitz-dom/src/form.rs` (new `is_dialog_submission`,
  `submit_to_dialog`). `blitz-dom/src/accessibility.rs` (`set_modal` for a modal dialog).
  `blitz-dom/src/animations.rs` (`is_inclusive_descendant` pub(crate)). `blitz-dom/src/lib.rs`
  (`mod dialog`, `ShowModalError`). `blitz-paint/src/render.rs` (`paint_scene`, the top-layer
  pass; `render_element` skips a modal dialog outside it). `blitz-traits/src/events.rs`
  (`DomEventKind` and `DomEventData` `Cancel`, `Close`). `dioxus-native-dom/src/dioxus_document.rs`
  (no Dioxus event for them). `tests/blitz-tests/tests/modal_dialog.rs` (new), `all.rs`.
- **Covered by:** blitz-tests `modal_dialog` (26 tests; none builds on the series to 0062,
  which has no `show_modal`), each of 21 mutants of the code killed by one of them. The
  host's `tests/parity/specs/modal_dialog.scm`, `modal_jfp.scm` and
  `examples/modal_l3/specs/modal.scm` (the same verdict on the web runner's Chromium), and the
  `dialog` check of `blitz-a11y` (the dialog role and modal state over AT-SPI, the page's
  button not focusable while the dialog is open).
- **Rebase risk:** medium. It edits 0050's `is_inert`, 0061's and 0062's keydown arm and
  0058's `Submit` arm, and adds a pass to `paint_scene` and `hit_with_scrollbar`; upstream may
  add a top layer of its own (popover, fullscreen).
  **Drop when:** upstream has `showModal`, a top layer that paints and hit-tests above the
  document, and inertness for a blocked document.
- **Look for:** `top_layer` in `tree.rs`, `NonTSPseudoClass::Modal` not `false` in
  `stylo/dom.rs`; `PseudoElement::Backdrop` computed in blitz-dom; a `Cancel` event in
  `blitz-traits`. If upstream has a top layer and this patch stays, a dialog paints twice.
- **Limits:** `::backdrop` paints only its `background-color` (no gradient, image, border or
  filter). A transformed or filtered ancestor stays the dialog's containing block, and its
  transform is not applied in the top layer. Chromium's anti-abuse rule (a third canceled
  `cancel` in a row without a user activation closes the dialog) is not taken. `returnValue`
  is not kept, and `requestClose()` and `closedby` are not there. A held Escape's repeats are
  each a close request. The top layer holds modal dialogs only (no popover, no fullscreen).

### 0065 Select elements: selectedness, the box, keys, the list request and the popover top layer

- **File:** `0065-Select-elements-selectedness-the-box-keys-the-list-r.patch` (+1400 −10, 21 files; the code +769 −10; 81,226 B).
- **Milestone:** BOINK_CONSOLIDATE DF1. **Patch rule:** missing feature (HTML's `select`
  element: its selectedness, value and `:checked` options, its box, its keys and its picker;
  the accessible combo box), with Chromium 156 on Linux as the reference where HTML leaves a
  choice (measured in the sandbox; `docs/gpu/blitz-design.md` 12 "DF1" has the table).
- **What / why:** `blitz-dom/src/select.rs` (new). The selected option is read on every read
  (`selected_in`): the user's choice since the `value` attribute was last written
  (`SpecialElementData::SelectChoice`), else the first option whose value is the `value`
  attribute (none when no option has it: value `""`, an empty box), else the last option with
  `selected` (the first for a list box), else the first that is not disabled. An embedder that
  keeps the value in a model writes the `value` attribute, so the order of the value and the
  options does not matter. The mutator syncs a select at its flush when its value, `multiple`,
  `size`, its options or their `value`, `label`, `selected` or `disabled` change, or options
  come or go (`note_select_attribute`, `maybe_record_node`): the selected option gets the
  `CHECKED` state (`:checked`), and the box and its accessible node are damaged. A write of the
  select's `value` or of an option's `selected` forgets the choice. The box: `construct.rs` makes
  a select an inline root with no layout children; `build.rs` gives it the selected option's
  label (a zero width space when none, for the line's height) and measures every option's
  label, so `TextLayout::control_width` (new) keeps it as wide as the widest option and the
  arrow (`SELECT_ARROW_SPACE`, 16 px); the UA sheet gives Chromium's border, radius, padding,
  background and the disabled colours; `draw_select` in `blitz-paint` paints the chevron. Keys
  (`handle_select_key`, after 0063's range keys): on the focused, closed select, the arrows,
  Home, End, Page Up and Down (Chromium's `NextValidIndex` with a skip of 3) and typeahead
  (`Typeahead`: Chromium's cycle and prefix modes, 1 s) choose an option past disabled ones and
  group labels, and queue `input`, then `change`; Space (outside a typeahead word), Enter,
  Alt+ArrowDown, Alt+ArrowUp and F4 open the list, as a press of the main button does
  (`ClickTarget::Select` in `pointer.rs`). Opening is `show_picker`: it asks the embedder
  (`ShellProvider::open_select`, new in `blitz-traits`, with the select's rect, its rows as
  `SelectItem`s and the selected row); the embedder draws the list, calls
  `choose_select_option` and fires the events, and says whether the list is open
  (`set_select_open`: the expanded state, Expand or Collapse). Accessibility: the combo box's
  value is the selected option's label. Popovers: `show_popover` and `hide_popover` put an
  element on 0064's top layer; `modal_blocker` is the topmost modal entry, a node in a popover
  above it is not inert (`is_above_modal_blocker`), `hit_top_layer` takes a popover with no
  backdrop, and `render.rs` paints each top-layer entry in the top-layer pass (the backdrop for
  a modal dialog only), so an embedder's list is over the page and over a modal dialog.
- **Without it:** a select is an empty inline box (its options are not shown or laid out), it
  takes no key and no press, `:checked` never matches an option, and an embedder has no way to
  show its list.
- **Touches:** `blitz-dom/src/select.rs` (new). `blitz-dom/src/node/element.rs`
  (`SpecialElementData::SelectChoice`). `blitz-dom/src/mutator.rs` (`select_nodes`,
  `note_select_attribute`, the flush, `maybe_record_node`, `process_added_subtree`).
  `blitz-dom/src/document.rs` (fields `open_select`, `select_typeahead`).
  `blitz-dom/src/layout/construct.rs`, `layout/inline/build.rs`, `layout/inline/layout.rs`,
  `node/text.rs` (`control_width`). `blitz-dom/src/events/mod.rs` (the keydown line after
  0063's), `events/pointer.rs` (`ClickTarget::Select`). `blitz-dom/src/accessibility.rs`.
  `blitz-dom/src/dialog.rs` (`show_popover`, `hide_popover`; `hit_top_layer` skips the backdrop
  of an entry that is not modal), `tree.rs` (`modal_blocker`, `is_above_modal_blocker`),
  `node/node.rs` (`is_inert`: one operand). `blitz-dom/src/lib.rs` (`mod select`, its exports).
  `blitz-dom/assets/default.css`. `blitz-paint/src/render.rs` (the top-layer skip and pass),
  `render/form_controls.rs` (`draw_select`). `blitz-traits/src/shell.rs` (`SelectItem`,
  `SelectRequest`, `open_select`). `tests/blitz-tests/tests/select_element.rs` (new), `all.rs`.
- **Covered by:** blitz-tests `select_element` (16 tests; none builds on the series to 0064,
  which has no select API), each of 35 mutants of the code killed by one of them (a 36th, the
  disabled check in `handle_select_key`, lived: the focus fixup takes the focus from a select
  that is disabled, so the check was dropped); blitz-dom `select::tests` (2). The host's
  `tests/parity/specs/select.scm` (the same verdict on the web runner's Chromium),
  `tests/blitz/select/mount.scm` and `refused.scm`, and the select of the `keys` check of
  `blitz-a11y`.
- **Rebase risk:** medium. It edits four of 0064's functions (`modal_blocker`, `is_inert`,
  `hit_top_layer`, the paint skip), adds a keydown line after 0063's, and adds a branch to box
  construction and inline building; upstream's select PR (opened 2026-10-28) would replace most
  of it.
  **Drop when:** upstream has a select with a box, keys and a picker an embedder can draw.
- **Look for:** a `select` branch in `construct.rs`; `open_select` or a picker in
  `blitz-traits`; a popover in the top layer. If upstream has them and this patch stays, a select
  has two boxes or opens two lists.
- **Limits:** `multiple` and `size` over 1 are not list boxes (the embedder shows the same
  drop-down list; `is_list_box_select` tells it); the list is the embedder's; Chromium's `click`
  after a choice is not sent; `required` is not checked on a select; option styles (colour,
  background) do not reach the list.

### 0066 Fire input and change on a radio button only when it becomes checked

- **File:** `0066-Fire-input-and-change-on-a-radio-button-only-when-it.patch` (+52 −12, 3 files;
  the code +16 −10).
- **Milestone:** BOINK_CONSOLIDATE RC1. **Patch rule:** bug (HTML 4.10.5.1.16, the radio
  button's activation behavior: `input` and `change` fire only when the checkedness changed),
  with Chromium 156 as the reference for Space, which HTML leaves to the user agent.
- **What / why:** a click on a radio button that is already checked queued `input` (upstream's
  TODO "make input event conditional on value actually changing"; 0002 had made `change`
  conditional only). The radio arm of `handle_click` now queues `input` and `change` only when
  the radio button was not checked before. Space on a focused checked radio button no longer
  clicks it (`handle_activation_key`: the keyup ends the activation with no click), as
  Chromium's `RadioInputType::HandleKeyupEvent` does; on an unchecked one it still clicks and
  checks it. The arrows always reach another radio button (0062), so they are unchanged.
- **Without it:** a click or Space on the checked radio button gives the app `click` and
  `input(true)`; Chromium gives `click` alone for the click and nothing for Space.
- **Touches:** `blitz-dom/src/events/pointer.rs` (`handle_click`, the radio arm; the TODO
  removed). `blitz-dom/src/events/keyboard.rs` (`handle_activation_key`, `is_checked_radio`).
  `tests/blitz-tests/tests/radio_group_keys.rs` (a test, `Page::click`).
- **Covered by:** blitz-tests `input_and_change_only_when_the_checkedness_changes` (fails
  without it); the host's `tests/parity/specs/radio_checked_click.scm` (the same verdict on the
  web runner's Chromium; Blitz failed it at step 4 without it).
- **Rebase risk:** low. **Drop when:** upstream fires the radio button's events only on a change
  and leaves a checked one alone on Space.
- **Look for:** the TODO gone from the radio arm of `handle_click`. If upstream fixed it and this
  patch stays, nothing doubles: the patch only drops events.

### 0067 Wrap table children that are not table parts in anonymous cells

- **File:** `0067-Wrap-table-children-that-are-not-table-parts-in-anon.patch` (+284 −10, 5 files;
  the code +148 −10).
- **Milestone:** BOINK_CONSOLIDATE DF8. **Patch rule:** missing feature (CSS 2.1 17.2.1,
  anonymous table objects).
- **What / why:** a run of children of a table, a row group or a row that are not table parts
  (text, inline-level and block-level boxes, `display: table` included) goes into one anonymous
  cell; a run in a table or a row group also gets an anonymous row (the cell stands for it, with
  no box of its own). The cell is an anonymous block (`LayoutChildren::create_anonymous_block`)
  that `collect_table_cells` lays out as a cell; the table lists it in its `anonymous_blocks`.
  A comment, a `display: none` or an out-of-flow child does not end a run; a run of collapsible
  white space alone gets no cell (rule 1). `refresh_anonymous_block_styles` restyles an
  anonymous box from its parent when that is not its owner (a cell of a row inherits from the row).
- **Covered by 17.2.1:** rule 1 for white-space-only runs; rule 2, the cell around a row's
  non-cell children and the row and cell around a table's or row group's non-row children.
  **Left out:** rule 2's row around a `table-cell` directly in a table or row group (Blitz places
  it as before), rule 3 (missing parents: a row or cell outside a table, an anonymous table
  around them), whitespace removal next to table parts inside a run, captions (still ignored),
  and a `display: contents` child of a table part (its children are not wrapped).
- **Without it:** such children are in the DOM with no box: not painted, not hit.
- **Touches:** `blitz-dom/src/layout/table.rs` (`build_table_context`, `collect_table_cells`,
  `wrap_in_anonymous_cells`, `start_anonymous_row`), `layout/construct.rs` (the table arm passes
  `anonymous_blocks`; `create_anonymous_block` is `pub(crate)`), `layout/damage.rs`
  (`refresh_anonymous_block_styles`), `tests/blitz-tests/tests/anonymous_table_cell.rs`, `all.rs`.
- **Rebase risk:** medium (upstream's table code moves). **Drop when:** upstream makes anonymous
  table boxes.
- **Look for:** "anonymous table" in `layout/table.rs` or `construct.rs` (the comment near the
  table arm that says Blitz does not yet generate them gone).

### 0068 Keep a text input's history by differences, and record edits through with_text_input

- **File:** `0068-Keep-a-text-input-s-history-by-differences-and-recor.patch` (+266 −123, 4 files).
- **Milestone:** BOINK_CONSOLIDATE KT7b. **Patch rule:** follows 0056 (its cost and a gap in it).
- **What / why:** 0056 copied the field's whole text before each edit to find what changed,
  copied it again to join an edit to the top step, and compared the two texts character by
  character: about 1 ms of each key in a 1 MiB textarea (measured, release). Now the history
  keeps one copy of the field's text, where the top undo and redo steps meet
  (`TextHistory::text`, made at the first edit), and patches it in place with each step. An
  edit compares it with the new text in 64-byte chunks from both ends (`common_prefix`,
  `common_suffix`); joining an edit to the top step (`Step::then`) reads only the range the
  two cover; undo and redo apply the step to the copy and set the field's text from it. A
  step is still the range with its old and new text and the selections; the grouping by kind
  of edit and the rules for writes of the value (`begin_answer`, `end_answer`, `end_history`)
  are 0056's. The copy costs one more text per edited field; the caps (1000 steps, 1 MiB of
  steps) do not count it. If the field's text is not the copy at an undo, the history ends
  (as 0056's check of the step's text did). `BaseDocument::with_text_input` (a program's edit,
  for example an assistive technology's set-value) runs through
  `TextInputData::program_edit`: a change of the text is an undo step of its own; a change of
  the selection alone is none; during a composition the change joins the composition's step.
  A separate patch, not a new 0056: 0057 to 0067 keep their context, and 0056 stays the
  reviewed UR1 patch.
- **Without it:** each key in a large field copies the text; Ctrl+Z after a set-value through
  `with_text_input` ends the history (0056's limit).
- **Touches:** `node/text_history.rs` (`Step`, `TextHistory`), `node/text.rs` (`set_text`,
  `edit`, `program_edit`, `undo_or_redo`), `document.rs` (`with_text_input`),
  `tests/blitz-tests/tests/text_undo.rs`.
- **Covered by:** blitz-dom `text_history` (`steps_are_the_differing_range` with `then` and the
  chunks, `a_set_value_is_a_step`, and 0056's tests), blitz-tests `text_undo`
  `a_set_value_through_with_text_input_is_a_step` (fails without 0068). Mutants (KT7b): the
  set-value not recorded, undo at an offset one byte early, undo that does not restore the
  removed text; each fails these tests.
- **Rebase risk:** medium (with 0056). **Drop when:** upstream has an undo history (with 0056).
- **Look for:** as 0056.
- **Limits:** an edit still compares the whole text once (memcmp speed; about 0.1 ms a key at
  1 MiB, parley's own layout of the key about 110 ms). The host's AccessKit `SetValue` of a
  text field goes through `with_text_input` (`platforms/blitz/host/src/a11y.rs`), so an
  assistive technology's set-value is one undo step too (covered by `tests/blitz/a11y/check.py`
  `check_keys`: SetTextContents, then Ctrl+Z restores the text).

### 0070 Edit number, date, time and color inputs, and unknown types, as text fields

- **File:** `0070-Edit-number-date-time-and-color-inputs-and-unknown-t.patch`.
- **Patch rule:** actual bug and missing feature (HTML, the `input` element: an unknown `type`
  is the Text state; a number input is a text field).
- **What / why:** `is_text_field_state` lists the states that are one line of text, for box
  construction and for layout, and both match the `type` without case. A number input had an
  editor but no intrinsic size. The date, month, week, time, datetime-local, color and unknown
  types had neither. There is no picker: the value is the typed text, and nothing checks it.
- **Without it:** a number input with no CSS size is a box of a few pixels that shows no text.
- **Touches:** `form.rs`, `layout/construct.rs`, `layout/mod.rs`, `events/keyboard.rs`
  (Enter in a color field does not implicitly submit).
- **Covered by:** `tests/blitz/queue/fields.scm` (fails without it), blitz-tests
  `implicit_submission` (the color rule).

### 0071 Draw progress and meter elements

- **File:** `0071-Draw-progress-and-meter-elements.patch`.
- **Patch rule:** missing feature (HTML, the `progress` and `meter` elements).
- **What / why:** `gauge.rs` derives the values from the attributes as HTML says. The UA sheet
  gives both elements Chromium's size, construction gives their fallback children no box, and
  blitz-paint draws the track and the bar. The accessibility node gets the value (none for an
  indeterminate progress), the minimum and the maximum. An indeterminate bar does not move, so
  an idle window draws no frames for it.
- **Without it:** both are inline elements that show their fallback text.
- **Touches:** `gauge.rs`, `lib.rs`, `range.rs`, `accessibility.rs`, `layout/construct.rs`,
  `assets/default.css`, `blitz-paint/src/render/form_controls.rs`.
- **Covered by:** `tests/blitz/queue/gauges.scm` (fails without it).

### 0072 Repeat an SVG background and mask image

- **File:** `0072-Repeat-an-SVG-background-and-mask-image.patch`.
- **Patch rule:** actual bug (CSS Backgrounds 3, `background-repeat`; CSS Masking 1,
  `mask-repeat`).
- **What / why:** `draw_svg_image_layer` places its tiles as the gradient layer does
  (`gradient_axis_tiling`) and draws the tree at each, in one layer (`draw_svg_tiles`). A layer
  of more than 10000 tiles is not drawn (`MAX_SVG_TILES`).
- **Without it:** an SVG layer is drawn once. A PNG layer repeats.
- **Touches:** `blitz-paint/src/render/background.rs`, `render.rs`.
- **Covered by:** `tests/blitz/queue/svg_tiles.scm` (fails without it).

### 0073 Mask a password field

- **File:** `0073-Mask-a-password-field.patch`.
- **Patch rule:** actual bug (HTML: the Password state obscures the value).
- **What / why:** Parley's `PlainEditor` lays out its own buffer and has no display transform.
  The editor of an `input` of type password keeps the value and takes a font family built in
  the engine (`mask_font.rs`): a cmap of format 13 maps every code point to one bullet glyph.
  Caret, selection, hit testing, scrolling and preedit are those of that layout. Copy and cut
  do nothing, the text is one word, and the accessibility tree gets bullets
  (`accessible_text`). A combining mark that does not compose with its base gets a bullet of
  its own, above or on the base's.
- **Without it:** a password field shows its characters.
- **Touches:** `mask_font.rs` (new), `lib.rs`, `document.rs`, `node/text.rs`,
  `events/pointer.rs`, `layout/construct.rs`, `accessibility.rs`.
- **Covered by:** `tests/blitz/queue/password.scm` (fails without it).

### 0074 Tell the shell that the focused field is a password

- **File:** `0074-Tell-the-shell-when-the-focused-text-field-holds-a-p.patch`.
- **Patch rule:** missing feature (the input method's purpose).
- **What / why:** `ShellProvider::set_ime_password`, sent when a text field gets the focus and
  when the focused field's `type` changes. The host gives winit the `Password` purpose with the
  hints for hidden and sensitive text (`shell.rs`, `ime_content`). In winit 0.31.0-beta.4 only
  the Wayland backend sends them to the system.
- **Without it:** an input method may show or learn what is typed in a password field.
- **Touches:** `blitz-traits/src/shell.rs`, `node/node.rs`, `layout/construct.rs`.
- **Covered by:** the host build, `tests/blitz/queue/password.scm` (`expect ime-purpose`).

### 0075 Rebuild an inline svg whose colour changed

- **File:** `0075-Rebuild-an-inline-svg-whose-colour-changed.patch`.
- **Patch rule:** actual bug, of our patch 0016.
- **What / why:** `propagate_damage_flags` marks a damaged inline `<svg>` `CONSTRUCT_BOX`, so
  that it is parsed again with its computed `currentColor`. It gives the parent
  `CONSTRUCT_DESCENDENT` too, without which 0016's traversal does not reach the `<svg>`.
- **Without it:** an inline `<svg>` keeps its old colour when a class or an inherited colour
  changes.
- **Touches:** `layout/damage.rs`.
- **Covered by:** `tests/blitz/queue/svg_color.scm` and blitz-tests `inline_svg_restyle` (both
  fail without it).

## Not patched

See `docs/gpu/blitz-design.md` 12, M3.

- **The `clip` property on descendants painted elsewhere** (desktop work queue Q2g): Blitz
  applies `clip` as an effect layer around what its box paints, so a fixed descendant (its
  containing block the viewport) and a z-indexed descendant, painted by an ancestor stacking
  context (an element with `clip` and no z-index makes none), are not clipped. CSS Masking 1
  §1.1 clips the element's descendants, and the WPT reftest
  `css/css-masking/clip/clip-fixed-pos-transform-descendant-001.html` expects a fixed
  descendant clipped by `clip`: a bug, left for now as large (see
  `docs/gpu/blitz-design.md` 12, "Q2e to Q3c"). `clip-path` (a stacking context, which
  adopts such boxes since 0019) clips them, as specified. No app here uses `clip`.
- **An absolutely positioned button with both insets** (desktop work queue Q3i): HTML,
  button layout, says to act as if the element is a replaced element and to use the
  fit-content inline size, which would shrink `<button style="position:absolute; left:0;
  right:0">` to its label. Chromium stretches it to the insets (measured 2026-11-26), so
  browsers differ; Blitz stretches it too, accepted (0053 changes block layout only).
- **Scrollbar style preferences** (desktop work queue Q3h): Blitz's overlay thumbs show on
  scroll and fade after 700 ms, also for `overflow: scroll`; they have no track click or
  arrow buttons, and they are not in the AccessKit tree. CSS Overflow 3 lets the UA choose
  its scrolling mechanism ("if the user agent uses a scrolling mechanism that is visible
  on the screen"), so these are Blitz's choices, accepted (0051 gives the viewport the same
  thumbs). `scrollbar-gutter` is a Gecko-only property in Stylo; with overlay scrollbars it
  has no effect ("Overlay scrollbars do not consume space").
- **Resolve costs left after 0016–0018** (performance pass): a change still costs one pass over
  the children of every element on its path (Taffy's block, flex or grid algorithm over their
  cached layouts, the style traversal, damage propagation, construction, transforms, the paint
  tree): about 2 ms for a change in a list of 10,000 siblings. Construction damage
  (`CONSTRUCT_BOX`) propagates to every ancestor (`propagate_damage_flags` forwards all bits), so
  each ancestor collects its layout children again, and one with anonymous blocks (inline content
  beside blocks) deallocates and rebuilds them, with their inline layouts. A table cell's content
  change rebuilds and lays out the whole table (30 ms at 10,000 rows of 3 cells: construction
  7–9 ms, Taffy's grid over the 30,000 cells 19–23 ms; measured in Q5; a list's markers were
  rebuilt the same way until 0040). The
  `writing-mode` build rounds every box (`physicalise_and_round_layout`; 0017 does the default
  build). Each is a larger upstream change than these patches.
