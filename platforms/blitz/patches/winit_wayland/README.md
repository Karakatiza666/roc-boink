# Our winit-wayland patch

`winit-wayland` (crates.io; part of winit, <https://github.com/rust-windowing/winit>) is winit's
Wayland backend. The Blitz host builds it **with this patch applied**, as Stylo
(`../stylo/README.md`): `scripts/blitz.sh sources` unpacks the crate named in `source` (cargo's
registry cache, else `https://static.crates.io`, checked against the SHA-256 there, crates.io's
checksum), applies `series` with `git apply` in `.tmp/blitz/winit-src/winit-wayland`, and stamps
it; the host's `[patch.crates-io]` entry points there.

The rule of `../blitz/README.md` (actual bugs and missing features only) has one exception here:
the patch removes code for its license (decided by the user on 2026-12-01).

**Carried here, not sent upstream**, as the other series. One self-contained commit (the author
line is a placeholder). **Upstream version it applies to:** `winit-wayland 0.31.0-beta.4` (the
version that winit `=0.31.0-beta.4` pins).

## 0001 Leave out KWin's blur protocol

- **File:** `0001-Leave-out-KWin-s-blur-protocol.patch` (+1 −28, 3 files).
- **Milestone:** BL1 (`docs/BOINK_CONSOLIDATE.md`).
- **What / why:** `wayland-protocols-plasma` generates its bindings at compile time from
  `plasma-wayland-protocols/src/protocols/blur.xml`, which is LGPL-2.1-or-later, and they were
  linked into `libhost.a`. winit-wayland has no feature that leaves them out. The patch removes
  the KWin half of `BgrEffectManager` and the dependency; `ext-background-effect-v1` stays. The
  host asks for no blur.
- **Without it:** `scripts/blitz-licenses.py` fails (`wayland-protocols-plasma` is in the graph,
  and its interface names are in `libhost.a`).
- **Touches:** `Cargo.toml`, `src/types/bgr_effects.rs`, `src/types/mod.rs`
  (`src/types/kwin_blur.rs` stays in the source and is not compiled).
- **Covered by:** `scripts/package-blitz.sh` (both checks), `tests/release/licenses_test.py`.
- **Rebase risk:** low.
- **Drop when:** upstream has no `wayland-protocols-plasma`, or a feature leaves it out.
- **Look for:** `wayland-protocols-plasma` in winit-wayland's `Cargo.toml`.

## Updating the pin

With winit's (the host's `Cargo.toml`): write the new `name version sha256` into `source`, rebase
the patch, and run `scripts/blitz.sh test` and the window steps. When `series` is empty, delete the
host's `[patch.crates-io]` entry for `winit-wayland`.
