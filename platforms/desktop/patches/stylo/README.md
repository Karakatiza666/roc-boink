# Our Stylo patches

The rule of `../blitz/README.md` applies: we patch actual bugs and missing features only, and accept the library's own choices.

Blitz styles documents with Stylo (crates.io `stylo`, Servo's and Firefox's CSS engine; upstream
is <https://github.com/servo/stylo>), built in its `servo` mode. The desktop host builds it
**with these patches applied**, as the Blitz crates, anyrender_vello and accesskit_atspi_common
are (`../blitz/README.md`, `../anyrender/README.md`, `../accesskit/README.md`):
`scripts/desktop.sh blitz` (run by `host`) unpacks the crate named in `source` (from cargo's
registry cache, else from `https://static.crates.io`, checked against the SHA-256 in `source`,
which is crates.io's checksum of the crate), applies `series` with `git apply` in
`.tmp/desktop/stylo-src/stylo`, and stamps it; the host's `[patch.crates-io]` entry points
there. Besides `stylo`, only `stylo_atoms` is patched (`../stylo_atoms/README.md`: one atom
that 0002 names); `stylo_traits` and the other `stylo_*` crates stay as published.

**These patches are carried here, not sent upstream** (decided by the user on 2026-11-22). We
open no upstream issue or PR for them; this README documents each one so that it can be carried
through Stylo updates. Each patch is one self-contained commit (`git format-patch
--zero-commit`; the author line is a placeholder). **Upstream version they apply to:**
`stylo 0.24.0` (the version Blitz `6636442` uses). Checked there: `cargo test --lib` of the
crate (8 passed), Blitz's tests with the crate patched in (`../blitz/README.md`, 0033), and the
host's suites. 0002 and 0003 (desktop work queue Q8, 2026-11-23): `cargo test --lib` of the
crate with `stylo_atoms` patched in (8 passed, no new warnings), Blitz's tests (470 passed, the
same 2 failed; `../blitz/README.md`, 0035–0037) and the host's suites.

## 0001 Enable accent-color for Servo

- **File:** `0001-Enable-accent-color-for-Servo.patch` (+1 −1, 1 file).
- **Milestone:** desktop work queue Q4 (`docs/gpu/blitz-design.md` 12).
- **What / why:** CSS UI 4 7.1 defines `accent-color` (`auto | <color>`, all elements,
  inherited, computed "the keyword auto or a computed color", animation "by computed value
  type"). Stylo built it for Gecko only (`properties/longhands.toml`: `engine = "gecko"`), so
  in Servo mode the property did not parse and Blitz could not read it (a missing feature).
  The patch drops the engine line, so both engines build it, with the type, computed value and
  animation Stylo already has for Gecko (`ColorOrAuto`, like `caret-color`), and gives it
  `servo_restyle_damage = "repaint"` (a change repaints, as `caret-color`; the default would
  rebuild the box).
- **Without it:** `accent-color` is dropped at parse time (its computed value reads ""), and
  Blitz patch 0033 does not compile (`InheritedUI` has no `accent_color`).
- **Touches:** `properties/longhands.toml` (`[accent-color]`).
- **Covered by:** `tests/desktop/queue/accent.txt` (its `expect css` lines read the computed
  `accent-color` of an input, an inherited one and Tailwind's `accent-primary`; its pixel
  golden needs Blitz 0033 too). **Measured** (2026-11-23): with an empty `series` (and 0033
  removed, which needs it) the `expect css` lines fail with "" and 2,892 pixels of the golden
  differ; with 0033 kept the host does not build. blitz-tests `accent_color` (Blitz 0033).
- **Rebase risk:** low (two lines of a table).
- **Drop when:** upstream builds `accent-color` for Servo.
- **Look for:** `[accent-color]` in `properties/longhands.toml` without `engine = "gecko"`.

## 0002 Add prefers-reduced-motion for Servo

- **File:** `0002-Add-prefers-reduced-motion-for-Servo.patch` (+46 −1, 2 files).
- **Milestone:** desktop work queue Q8 (step A1 of `docs/ANIMATION_DESIGN.md`).
- **What / why:** [Media Queries 5](https://drafts.csswg.org/mediaqueries-5/#prefers-reduced-motion)
  §12.1: `prefers-reduced-motion` "is used to detect if the user has requested the system
  minimize the amount of non-essential motion it uses", values `no-preference | reduce`;
  `no-preference` "Indicates that the user has made no preference known to the system. This
  keyword value evaluates as false in the boolean context." Servo's media feature list
  (`servo/media_features.rs`) did not have it, so `(prefers-reduced-motion: reduce)` and
  `(prefers-reduced-motion: no-preference)` both evaluated false and Tailwind's
  `motion-safe:` and `motion-reduce:` never applied (a missing feature). The patch adds a
  `prefers_reduced_motion: bool` to Servo's `MediaData` (the device's media-query state), a
  setter and a getter on `Device`, and the feature with Gecko's evaluator (the same enum
  and logic as `gecko/media_features.rs`).
- **Without it:** both queries are false (measured below); Blitz 0035 does not compile
  (`MediaData` has no such field).
- **Needs:** `stylo_atoms` 0001 (the feature's static atom; `atom!` does not compile
  without it).
- **Touches:** `device/servo.rs` (`MediaData`, `Device::set_prefers_reduced_motion`,
  `prefers_reduced_motion`), `servo/media_features.rs` (`PrefersReducedMotion`,
  `eval_prefers_reduced_motion`, the table: 15 to 16 entries).
- **Covered by:** `tests/desktop/queue/anim_motion.txt` (plain `@media` rules and Tailwind's
  `motion-safe:`/`motion-reduce:` in both modes). **Measured** (2026-11-23): with the
  feature's table entry removed from the patched source, every line fails (`#rm` and the
  Tailwind paragraph stay black). blitz-tests `reduced_motion` (Blitz 0035).
- **Rebase risk:** low (the struct gains a field: a new upstream field or constructor of
  `MediaData` conflicts).
- **Drop when:** upstream Servo-mode Stylo lists `prefers-reduced-motion`.
- **Look for:** `prefers-reduced-motion` in `servo/media_features.rs`.

## 0003 Use the starting style for Servo's transitions

- **File:** `0003-Use-the-starting-style-for-Servo-s-transitions.patch` (+19 −9, 1 file).
- **Milestone:** desktop work queue Q8 (step A2).
- **What / why:** [CSS Transitions 2](https://drafts.csswg.org/css-transitions-2/#defining-before-change-style)
  §3.3: "Define starting style for an element as the after-change style with
  @starting-style rules applied in addition." "If an element does not have a before-change
  style for a given style change event, the starting style is used instead of the
  before-change style to compare with the after-change style to start transitions", that is
  for "elements that were not rendered or part of the DOM during the previous style change
  event". Stylo resolved the starting style only for Gecko (`maybe_resolve_starting_style`
  was `cfg(feature = "gecko")`); Servo's `process_animations_for_style` compared with the old
  style alone and started nothing for a new element (a missing feature). The function is now
  built for both engines (its "display changed from none" check written inline, as the
  helper it used is Gecko-only), and the Servo path uses its result as the before-change
  style of the element: for `might_need_transitions_update` and
  `update_transitions_for_new_style`. The rule's parsing stays behind
  `layout.css.starting-style-at-rules.enabled` (Blitz 0036 sets it).
- **Without it:** a new element with a `@starting-style` shows its final value at once
  (measured below).
- **Touches:** `matching.rs` (`maybe_resolve_starting_style`, Gecko's `process_transitions`
  call, Servo's `process_animations_for_style`).
- **Covered by:** `tests/desktop/queue/anim_starting.txt` (plain CSS and Tailwind v4's
  `starting:opacity-0`: 0, 0.5 at 500 ms, 1; and again after a re-show). **Measured**
  (2026-11-23): without 0003 in `series` every value is 1. blitz-tests `starting_style`
  (Blitz 0036).
- **Limits:** pseudo-elements get no starting style (Servo's per-pseudo path is not given
  one; Gecko resolves it for the element only too).
- **Rebase risk:** medium (`process_animations_for_style` is a busy function).
- **Drop when:** upstream uses the starting style in the Servo path.
- **Look for:** a call of `maybe_resolve_starting_style` in Servo's
  `process_animations_for_style`.

## Updating the pin

The version is pinned by Blitz: `style = { version = "0.24.0", package = "stylo" }` in Blitz's
workspace `Cargo.toml`, and in our `source` (`name version sha256`). Move `source` when Blitz
moves to another Stylo (step 7 of `../blitz/README.md`, "Updating the pin": check
`git -C $D show NEW:Cargo.toml | grep stylo`). A `[patch.crates-io]` path entry only applies
while its version matches what Blitz asks for; a mismatch makes cargo warn that the patch was
not used, and Blitz 0033 then fails to compile. Run builds and tests memory-capped, one at a
time, as in that README.

1. **Find the new version's checksum**: the `cksum` of that version in
   `https://index.crates.io/st/yl/stylo`. It equals the SHA-256 of the `.crate` file.
2. **Rebase the patches** as in `../anyrender/README.md` step 2, in
   `.tmp/desktop/stylo-dev/repo`, with this directory's `series`. Drop a patch whose "Look
   for" is upstream. Move `../stylo_atoms` to the same version (0002 needs its atom).
3. **Write it back**: `git -C $R format-patch --zero-commit --no-signature -o
   "$ROOT/platforms/desktop/patches/stylo" new..ours`, replacing the old file; keep `series`.
4. **Move the pin**: write the new `name version sha256` into `source`.
5. **Apply and test**: `scripts/desktop.sh blitz`, `scripts/desktop.sh test` (`ui
   queue/accent`), and Blitz's tests with the patched crate (`../blitz/README.md`, 0033).
6. **Update this README**: the "Upstream version" sentence, the patch's Size and Touches.

When `series` is empty, delete the host's `[patch.crates-io]` entry for `stylo`.
