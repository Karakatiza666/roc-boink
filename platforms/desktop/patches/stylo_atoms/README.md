# Our stylo_atoms patch

The rule of `../blitz/README.md` applies: we patch actual bugs and missing features only, and accept the library's own choices.

`stylo_atoms` (crates.io; part of Servo's Stylo, <https://github.com/servo/stylo>) is the
static atom table of Stylo in its `servo` mode: `static_atoms.txt`, made into the `atom!`
macro at build time. The desktop host builds it **with this patch applied**, as Stylo
(`../stylo/README.md`): `scripts/desktop.sh blitz` unpacks the crate named in `source` (cargo's
registry cache, else `https://static.crates.io`, checked against the SHA-256 there, crates.io's
checksum), applies `series` with `git apply` in `.tmp/desktop/stylo-src/stylo_atoms`, and stamps
it; the host's `[patch.crates-io]` entry points there.

**Carried here, not sent upstream** (decided by the user on 2026-11-22), as the other series.
One self-contained commit (`git format-patch --zero-commit`; the author line is a placeholder).
**Upstream version it applies to:** `stylo_atoms 0.24.0` (with `stylo 0.24.0`, the version Blitz
`6636442` uses). Checked there: `cargo test --lib` of `stylo` with this crate patched in (8
passed), Blitz's tests (`../blitz/README.md`, 0035) and the host's suites.

## 0001 Add the prefers-reduced-motion atom

- **File:** `0001-Add-the-prefers-reduced-motion-atom.patch` (+1, 1 file).
- **Milestone:** desktop work queue Q8 (`docs/gpu/blitz-design.md` 12; step A1 of
  `docs/ANIMATION_DESIGN.md`).
- **What / why:** Media Queries 5 defines `prefers-reduced-motion` (Stylo patch 0002 adds it
  for Servo, a missing feature). Servo's media feature table (a `static` array) names each
  feature with a static atom (`atom!("prefers-color-scheme")`), and the atom list had no
  `prefers-reduced-motion` (Gecko's features use Gecko's own atoms). The patch adds the line
  after `prefers-color-scheme`.
- **Without it:** Stylo 0002 does not compile (`atom!` has no such atom).
- **Touches:** `static_atoms.txt`.
- **Covered by:** the host build (Stylo 0002 uses it); through 0002,
  `tests/desktop/queue/anim_motion.txt`.
- **Rebase risk:** low (one line in a sorted list).
- **Drop when:** upstream's list has `prefers-reduced-motion`.
- **Look for:** `prefers-reduced-motion` in `static_atoms.txt`.

## Updating the pin

With Stylo's (`../stylo/README.md`, "Updating the pin"): this crate's version follows Stylo's.
Write the new `name version sha256` into `source` (the checksum from
`https://index.crates.io/st/yl/stylo_atoms`), rebase the patch in
`.tmp/desktop/stylo-dev/atoms` (a git repository of the unpacked crate), write it back with
`git format-patch --zero-commit --no-signature`, and run `scripts/desktop.sh test`. When
`series` is empty, delete the host's `[patch.crates-io]` entry for `stylo_atoms`.
