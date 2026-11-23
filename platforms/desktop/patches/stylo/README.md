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
there. Only `stylo` is patched; `stylo_traits`, `stylo_atoms` and the other `stylo_*` crates
stay as published.

**These patches are carried here, not sent upstream** (decided by the user on 2026-11-22). We
open no upstream issue or PR for them; this README documents each one so that it can be carried
through Stylo updates. Each patch is one self-contained commit (`git format-patch
--zero-commit`; the author line is a placeholder). **Upstream version they apply to:**
`stylo 0.24.0` (the version Blitz `6636442` uses). Checked there: `cargo test --lib` of the
crate (8 passed), Blitz's tests with the crate patched in (`../blitz/README.md`, 0033), and the
host's suites.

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
2. **Rebase the patch** as in `../anyrender/README.md` step 2, in
   `.tmp/desktop/stylo-dev/repo`, with this directory's `series`. If upstream now builds
   `accent-color` for Servo, drop 0001 (see "Look for").
3. **Write it back**: `git -C $R format-patch --zero-commit --no-signature -o
   "$ROOT/platforms/desktop/patches/stylo" new..ours`, replacing the old file; keep `series`.
4. **Move the pin**: write the new `name version sha256` into `source`.
5. **Apply and test**: `scripts/desktop.sh blitz`, `scripts/desktop.sh test` (`ui
   queue/accent`), and Blitz's tests with the patched crate (`../blitz/README.md`, 0033).
6. **Update this README**: the "Upstream version" sentence, the patch's Size and Touches.

When `series` is empty, delete the host's `[patch.crates-io]` entry for `stylo`.
