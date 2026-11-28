# macOS benchmark: counts and times (step M17)

The specs `examples/macos/bench_rows_tpl/specs/rows.scm` and
`examples/macos/bench_grid_tpl/specs/grid.scm` (docs/BOINK_MACOS_HANDOVER.md 3.3) check the
counts; the times are printed with them and recorded here, not judged. A time is the sum of the
turns of one action: engine (the engine call and its tasks), apply (the batch applied to the
views), layout (`sync`, Auto Layout and frames). Counters and times exist in test builds only
(0 B in release).

Conditions of the run below: GitHub run 46113062135 (branch
`macos-ci-m17`), runner image `macos-15-arm64` 20261123.0558.1, Xcode 26.3, the test build of
the host (`scripts/macos.sh host test`, not a release build), one pass, a shared VM with no
power adapter or display: do not compare these times with a release build on a Mac.

## bench_rows_tpl (a table of 1,000 rows, a windowed table of 100,000)

| Action | makeView | constraints | insertRows | removeRows | moveRow | reload | stringValue | ops | engine ms | apply ms | layout ms |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Create 1,000 rows | 26 | 52 | 0 | 0 | 0 | 1 | | 3001 | 1.06 | 2.52 | 14.58 |
| Type 1 character | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 1 | 0.24 | 0.04 | 1.69 |
| Replace all 1,000 | 26 | | 0 | 0 | | 1 | | 4000 | 0.80 | 4.03 | 15.29 |
| Update every 10th | 0 | 0 | 0 | 0 | 0 | 0 | 2 | 100 | 0.61 | 0.03 | 1.86 |
| Swap two rows | 4 | | 0 | 0 | 2 | 0 | | 2 | 0.46 | 0.04 | 8.04 |
| Remove one row | 0 | | 0 | 1 | | 0 | | 2 | 0.35 | 0.02 | 2.24 |
| Filter: 500 rows go | | | | 0 | | 1 | | | 0.91 | 5.60 | 18.51 |
| Filter: 500 rows return | | | 0 | | | 1 | | | 0.48 | 1.84 | 11.73 |
| Clear | 0 | | | | | 1 | | | 0.21 | 7.40 | 3.79 |
| Window 100,000 rows | 28 | 56 | | | | 1 | | 159 | 0.40 | 0.16 | 15.38 |

An empty cell was not read by the spec. With 1,000 rows the table holds 13 cell views (26 views
made: a row and its text), and `numberOfRows` is 1,000 (C1, C2, C3). A batch of more than 64 row
changes is one reload (Replace, the filter, Clear), a swap is two `moveRow`, a removal one
`removeRows`. The 100,000-row list mounts 19 rows and holds 14 views. HANDLER records: 0 for the
1,000 rows, 2 for the first windowed list (the templates', not per row) (C5).

## bench_grid_tpl (a 100 by 100 grid, 10,000 hover boxes)

| Action | makeView | constraints | stringValue | handler | ops | engine ms | apply ms | layout ms |
|---|---|---|---|---|---|---|---|---|
| Build the grid | 20,100 | 60,000 | 1 | 1 | 60,201 | 11.74 | 329.26 | 2845.40 |
| Hover a cell (enter) | 0 | 0 | 0 | 0 | 1 | 5.50 | 0.18 | 0.00 |
| Move to the next cell | 0 | 0 | | | 2 | 5.15 | 0.10 | 0.00 |
| Move to a far cell | 0 | 0 | | | 2 | 5.11 | 0.06 | 0.00 |

## Findings (reported, not blockers: handover 3.3 "On a fail")

- Engine time of a hover is 5 ms at 10,000 cells, with 9 hole and key calls per turn (the same
  9 at 100 cells, so the work does not grow with the grid). The engine writes `cell.hot`
  through two nested lists, which likely copies a line and the list of lines; the per-turn engine time
  is what the "engine plus apply under 2 ms" rule would flag at this size. Cause not yet
  measured; a flat list of cells with one item write would show whether the nested lens write
  is it.
- The grid mount activates 3 constraints per view (60,000 for 20,100 views) and lays out in
  2.8 s: the cells are placed by Auto Layout, not by the frame fast path of Frames.swift
  (upstream's grid README says its fixed-size cells avoid Auto Layout). The `hover` wrapper
  and the box's `spacer` child are the likely reason the frame plan does not apply.
- 1,000 rows: engine plus apply is 3.6 ms on this VM (rule: under 2 ms on the Mac).

## Upstream

Upstream's bench specs (`bench/rows/tests/specs`, `bench/grid/tests/specs`) bound the work, not
the time: a mount creates at most 150 rows, a selection emits at most one command, and three
hovers emit three commands and create no element. Ours: a hover is 1 record and 0 views made,
0 constraints, so the grid's hover count matches; the rows' 26 views for 13 rows in sight are the
same order as one window. Upstream was not run on the runner, and its AppKit counters (3.3: a
local patch of the upstream checkout on a Mac) are not recorded here.
