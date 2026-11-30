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

The findings of the M17 run above, measured and explained in step M17p (branch
`macos-ci-perf`). The M17 tables are kept as the "before" numbers; the M17p sections below
have the conditions and the numbers after.

- Grid hover, 5 ms of engine time at 10,000 cells: the shared engine's convention check
  (`verify`, hostlib/engine/engine.zig), which runs after every select write while
  `BOINK_START_CHECK` is on. A spec run turns it on; a release run never does. It calls
  every hole of the grid again, so it is O(cells); the turn itself is not. Fixed in the
  measurement: test builds time the check apart (`boink_engine_test_check_ns`, 0 B of code
  in the release library) and print it after the engine time.
- Grid mount, 60,000 constraints and 2.8 s of layout: the template's boxes each held a
  `<spacer />`. A box with a child view pins it with 4 constraints and keeps its own
  autoresizing constraints, so 10,000 boxes stayed in Auto Layout although their stacks
  were framed (Frames.swift `placeByFrame`: only a box with no child leaves Auto Layout).
  Upstream's box holds a timer site, which has no view. Fixed in the template (a box with no
  child); the host's rule is upstream's and stays.
- Rows, engine 1.06 plus apply 2.52 ms at 1,000 rows: apply is per-record work in the node
  mirror, mostly CLONE (about 1.5 µs a row: three `Node` objects, their `attrs` and
  `listeners` dictionaries, the `nodes` dictionary), not a quadratic step and not mostly the
  counters. Engine plus apply stays over 2 ms on this VM.

## Step M17p: conditions

GitHub runs 46115045599, 46115641827 and 46115968896 (branch `macos-ci-perf`), runner image
`macos-15-arm64`, Xcode 26.3. Each number below is one pass; three passes in one job are given
as low / middle / high. Times on this shared VM are noisy (a pass can be 2 to 15 times the
others): compare within a row, not across runs.

The Linux numbers are the macOS Linux target (`zig build macos-linux`, ReleaseSafe; the app
`--opt=speed`), a grid template at 10, 32 and 100 cells a side, 11 hovers each, with
`BOINK_TIME=1` (the Linux test host prints each event's engine and check µs) and
`BOINK_NOCHECK=1` (no convention check). The cause was found by a gdb sampling of 150 hovers
at 10,000 cells: 198 of 200 samples were in `verify`, `verifyBlock`, `verifySlot`, `callText`.

## Grid hover (finding 1)

| Cells | engine µs, check on | of which the check | engine µs, check off |
|---|---|---|---|
| 100 (Linux) | 61 to 68 | 59 | 2 to 8 |
| 1,024 (Linux) | 384 to 627 | 592 to 633 | 3 to 14 |
| 10,000 (Linux) | 3,886 to 6,315 | 3,886 to 4,432 | 5 to 31 |
| 10,000 (Mac, spec) | 2.2 to 19.7 ms | the same | 0.03 to 0.23 ms |

Hole calls stay 9 a hover at every size. The turn is O(1) in the cells; the check is O(cells)
and is test-only. No shared-engine change is needed. Proposal (for the engine's owner, not
done): the check could verify only the blocks a select write could have changed, as a debug
option, if spec runs of large apps get slow.

## Grid mount (finding 2)

| | makeView | constraints | engine ms | check ms | apply ms | layout ms |
|---|---|---|---|---|---|---|
| M17 (a spacer in each box) | 20,100 | 60,000 | 11.74 | (in engine) | 329.26 | 2845.40 |
| M17p spec, 3 passes | 10,100 | 20,000 | 6.42 / 7.07 / 7.33 | 2.42 / 2.48 / 2.55 | 176.47 / 205.82 / 253.51 | 93.28 / 95.03 / 112.97 |
| M17p launch, release, 3 passes | | | 7.30 / 10.58 / 11.97 | 0 | 181.64 / 201.39 / 219.89 | 97.60 / 99.86 / 115.32 |

The 20,000 constraints are each box's width and height, activated when the view is made and
deactivated when its framed stack places it (upstream's code, so the same count as
upstream). Apply is now mostly the batch end (`finishBatch`: making 10,100 views, 141 to 147
ms of 174 to 181 with `BOINK_SPLIT`); CLONE is 10 ms and ATTR 17 ms. A launch is the mount
at start (`bench_grid_tpl build`, `scripts/macos.sh timing`): the same grid plus the rest of
the window.

## Rows (finding 3)

Create 1,000 rows in the spec (test build), apply split by record code (`BOINK_SPLIT=1`,
which adds two clock reads a record):

| Pass | engine ms | check ms | apply ms | CLONE | TEXT | ATTR | batch end |
|---|---|---|---|---|---|---|---|
| 1 | 0.50 | 0.15 | 2.34 | 1.47 | 0.19 | 0.36 | 0.08 |
| 2 | 1.52 | 0.19 | 2.69 | 1.71 | 0.20 | 0.38 | 0.11 |
| 3 | 0.45 | 0.13 | 2.24 | 1.45 | 0.18 | 0.31 | 0.07 |

Replace all 1,000: REMOVE 1.40 to 1.84 ms of 3.7 to 4.5; Clear: REMOVE 1.39 to 1.50 ms.

What the test build's counters cost (one job, run 46115641827, apply of Create):

| Counters | apply ms, 3 passes |
|---|---|
| on (spec) | 1.79 / 2.07 / 2.40 |
| off (`BOINK_NO_COUNTERS=1`; its count checks then fail) | 1.64 / 1.75 / 1.93 |

So the counters are about 0.3 ms of 2 ms. A release build cannot run the spec (no step mode);
its timed launch (`bench_rows_tpl create`: 1,000 rows at mount, with the rest of the window,
3,096 records) gave apply 5.56 / 12.79 / 20.50 ms against 6.03 / 6.40 / 9.25 ms for the test
build in the same job: the spread of the launches is larger than any difference, so the
release apply of Create is not separated from the noise.

Changes tried, each measured in one job against its parent commit (apply of Create, 3 passes):

| Change | before | after |
|---|---|---|
| Node finds a child from both ends, a REMOVE takes its range out in one step, a table's batch model copied once (O(n²) to O(n) per batch) | 1.82 / 1.88 / 2.15 | 1.98 / 2.03 / 2.04 |
| A proto's static attributes made once per TEMPLATE | 2.31 / 2.45 / 8.26 | 2.29 / 2.57 / 3.00 |

Neither changed the time within the noise: at 1,000 rows the quadratic searches cost little
(pointer compares), and the dictionary of a row's statics is small. They stay as the cleaner
code. Engine plus apply is about 2.5 ms (0.5 + 2.0) on this VM. Proposal: a mirror with
`nodes` as an array by handle and `attrs` as an array by ATTRDEF index (no `String` keys)
would remove most of CLONE's cost; it is a host-only change of the applier and every view
file that reads `attrs` by name, so not done here.

## Upstream

Upstream's bench specs (`bench/rows/tests/specs`, `bench/grid/tests/specs`) bound the work, not
the time: a mount creates at most 150 rows, a selection emits at most one command, and three
hovers emit three commands and create no element. Ours: a hover is 1 record and 0 views made,
0 constraints, so the grid's hover count matches; the rows' 26 views for 13 rows in sight are the
same order as one window. Upstream was not run on the runner, and its AppKit counters (3.3: a
local patch of the upstream checkout on a Mac) are not recorded here.
