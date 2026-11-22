# Our accesskit_atspi_common patches

The rule of `../blitz/README.md` applies: we patch actual bugs and missing features only, and accept the library's own choices.

On Linux the desktop host's windows reach assistive technologies through AccessKit's AT-SPI
adapter: `accesskit_xplat` (from Blitz) → `accesskit_unix` (the D-Bus side) →
`accesskit_atspi_common`, which maps AccessKit nodes to AT-SPI roles, states, attributes and
events. It is built **with these patches applied**, as the Blitz crates and anyrender_vello are
(`../blitz/README.md`, `../anyrender/README.md`): `scripts/desktop.sh blitz` (run by `host`)
unpacks the crate named in `source` (from cargo's registry cache, else from
`https://static.crates.io`, checked against the SHA-256 in `source`, which is crates.io's
checksum of the crate), applies `series` with `git apply` in
`.tmp/desktop/accesskit-src/accesskit_atspi_common`, and stamps it; the host's
`[patch.crates-io]` entry points there.

**Why this crate and not accesskit_unix:** the mapping lives in `accesskit_atspi_common`;
`accesskit_unix` only serves what it computes over D-Bus. **Why a patch and not an upgrade**
(checked 2026-11-23): the versions in use, accesskit 0.25.2, accesskit_consumer 0.39.2,
accesskit_atspi_common 0.21.1, accesskit_unix 0.24.1 (what Blitz's `accesskit_xplat` 0.2.1
needs), are the latest releases on crates.io, and AccessKit's `main` (20ac076, 2026-11-21) has
the same `adapters/atspi-common/src/node.rs`: no release maps these.

**These patches are carried here, not sent upstream** (decided by the user on 2026-11-22). We
open no upstream issue or PR for them; this README documents each one so that it can be carried
through AccessKit updates. Each patch is one self-contained commit (`git format-patch
--zero-commit`; the author line is a placeholder) with its unit tests. **Upstream version they
apply to:** `accesskit_atspi_common 0.21.1`. Checked there: `cargo test` (10 passed, the 3 new
ones each fail without their patch), the host's suites and the a11y check.

The three come from Core-AAM's AT-SPI mappings (<https://www.w3.org/TR/core-aam-1.2/>), which
Chromium and Firefox follow; the AccessKit tree already has the data (Blitz patch 0010).

## 0001 Map aria-expanded to the expandable and expanded states

- **File:** `0001-Map-aria-expanded-to-the-expandable-and-expanded-sta.patch` (+52, 1 file; the
  code +8).
- **Milestone:** desktop work queue Q3 (b).
- **What / why:** AccessKit's `expanded` (`aria-expanded`: a tree item's or a combobox's open
  state) did not reach AT-SPI, so a screen reader could tell neither that a tree item opens nor
  whether it is open. `false` is now `STATE_EXPANDABLE`, `true` `STATE_EXPANDABLE` and
  `STATE_EXPANDED`. A change sends a state-changed event (the adapter diffs the state sets).
- **Without it:** no expandable or expanded state on AT-SPI.
- **Touches:** `src/node.rs` (`NodeWrapper::state`; a test module).
- **Covered by:** unit test `node::tests::expanded_maps_to_expandable_and_expanded`; the a11y
  check (`check_widgets`: tree item src expandable and closed, LICENSE not expandable, the
  select's combo box expandable, expanded once opened). **Measured** (2026-11-23, without the
  series): those checks fail.
- **Rebase risk:** low. A few lines in `state`.
- **Drop when:** upstream maps `expanded`.
- **Look for:** `State::Expandable` in `node.rs`.

## 0002 Map the sort direction to the sort object attribute

- **File:** `0002-Map-the-sort-direction-to-the-sort-object-attribute.patch` (+43 −2, 1 file;
  the code +10 −1).
- **Milestone:** desktop work queue Q3 (b).
- **What / why:** AccessKit's `sort_direction` (`aria-sort` on a column header) did not reach
  AT-SPI, so a screen reader could not say how a table is sorted. AT-SPI has no sort state;
  Core-AAM maps `aria-sort` to the object attribute `sort:ascending`, `sort:descending` or
  `sort:other`, no attribute for none.
- **Without it:** no `sort` attribute.
- **Touches:** `src/node.rs` (`NodeWrapper::attributes`; imports; a test).
- **Covered by:** unit test `node::tests::sort_direction_maps_to_the_sort_attribute`; the a11y
  check (no `sort` on the column headers before a sort, City `ascending` after a press, then
  `descending`). **Measured** (2026-11-23, without the series): those checks fail. No
  `object:attributes-changed` event is sent when it changes (the adapter has none); screen
  readers read attributes when they reach the header.
- **Rebase risk:** low.
- **Drop when:** upstream maps `sort_direction`.
- **Look for:** `"sort"` in `node.rs`'s `attributes`.

## 0003 Announce a new active descendant from its container

- **File:** `0003-Announce-a-new-active-descendant-from-its-container.patch` (+80, 1 file; the
  code +19).
- **Milestone:** desktop work queue Q3 (b).
- **What / why:** With `aria-activedescendant` the DOM focus stays on the container (a combobox,
  a list box, a tree) while the active item changes. `accesskit_consumer` already treats the
  active descendant as the focused node, so it gets the focused state and its focus events, and
  the container loses its focused state (this was in place; M6 deviation (3) missed it). Core-AAM
  also has the container send `object:active-descendant-changed` naming the new item, which
  screen readers follow; the adapter sent it only from the root on window activation.
  `focus_moved` now sends it from the focused node when the newly focused node is its active
  descendant.
- **Without it:** no `object:active-descendant-changed` from widgets.
- **Touches:** `src/adapter.rs` (`AdapterChangeHandler::focus_moved`; a test).
- **Covered by:** unit test `adapter::tests::a_new_active_descendant_is_announced_by_its_container`;
  the a11y check (the select focused over AT-SPI, then opened: option Pear focused, the combo box
  not, and an `object:active-descendant-changed` from the combo box naming Pear). **Measured**
  (2026-11-23, without the series): the event check fails; the focused-state check passes (it is
  AccessKit's own), and fails without Blitz 0010's `aria-activedescendant` line.
- **Rebase risk:** low.
- **Drop when:** upstream sends the event from containers.
- **Look for:** `ActiveDescendantChanged` in `focus_moved`.

## Updating the pin

The version is pinned in `source` (`name version sha256`); the host's `Cargo.toml` names no
version of this crate (it comes through `accesskit_xplat` → `accesskit_unix`). Move it when
Blitz's `accesskit_xplat` moves to an `accesskit_unix` that needs another
`accesskit_atspi_common` (`cargo tree -i accesskit_atspi_common` in `platforms/desktop/host`
after "Updating the pin" of `../blitz/README.md`), or on purpose. Run builds and tests
memory-capped, one at a time.

1. **Find the new version's checksum**: the `cksum` of that version in
   `https://index.crates.io/ac/ce/accesskit_atspi_common`.
2. **Rebase the patches** in `.tmp/desktop/accesskit-dev` as in `../anyrender/README.md` step 2,
   with this directory's `series` (`base` is the old crate, `new` the new one). If upstream maps
   a state, drop its patch (see each "Look for").
3. **Write them back**: `git -C $R format-patch --zero-commit --no-signature -o
   "$ROOT/platforms/desktop/patches/accesskit" new..ours`, replacing the old files; keep
   `series`. Run the crate's own tests in the dev repository (`cargo test`).
4. **Move the pin**: the new `name version sha256` into `source`.
5. **Apply and test**: `scripts/desktop.sh host` (applies the series), `scripts/desktop.sh test`,
   then with a display `scripts/desktop.sh a11y`.
6. **Update this README**: the "Upstream version" sentence, the patches' Size and Touches.

`scripts/desktop.sh` touches the unpacked files, so cargo rebuilds the crate when the series
shrinks (the crate's own file times are older than any build). When `series` is empty, delete
the host's `[patch.crates-io]` entry for `accesskit_atspi_common` and this directory.
