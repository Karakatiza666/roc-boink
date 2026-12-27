# CPU physics: data layout, warm start, broad phase, islands, and a parallel step

Status: design, not built. Rows W12 (stage 1) and W13 (stage 2) of the perf-010 review, finding P3 (a) to (e).

Date: 2026-12-26. Nothing was built, run or measured. No timing claim in this document is a measurement.

Trees: `R` = rocconstein at `/workspaces/roc-boink-skip/.tmp/wt/rocco-repo` (main 2cc4e50). `B` = roc-boink. Line numbers are those of `R` at 2cc4e50.

## 1. Goals and limits

| Goal | Measure of done |
| --- | --- |
| Stage 1: more bodies on one core | the same scenes, more bodies a step on one core (measured later, see section 11) |
| Stage 1: no copy of world state | `CpuWorld.run` makes 0 allocations a step after warm-up, at 1,000 and 4,000 bodies (T1 of the review) |
| Stage 1: ready for a parallel step | narrow phase and island solve are pure functions of byte chunks that give the same bits in any chunking |
| Stage 2: more than one core | the narrow phase and the island solve run as Worker fork and join jobs |
| Determinism stays `Exact` | the same bits on x86_64, aarch64 and wasm32; `tests/determinism/golden.txt` changes once (stage 1), with the reason in the commit and the changelog; stage 2 does not change it |

| Limit | Why |
| --- | --- |
| Pure Roc, no host code in `phys-cpu` | the world is the same `run` for `Inline`, a Worker service and a server (`R/packages/phys-cpu/main.roc:1-3`) |
| No time-based or core-count-based choice in the step | a choice that depends on time or on the core count breaks `Exact` |
| The wire format of `phys` does not change | `Wire`, `Snapshot`, `Phys.Caps` stay as they are; only the private snapshot block of `phys-cpu` changes, with `CpuWorld.version` 1 to 2 (`CpuWorld.roc:120-122`) |
| Stage 2 uses only a pure split, work, join shape | the fork and join API is designed in `docs/design/perf/worker-fork-join.md` (W11). Section 8 says the least that this design needs from it |

## 2. The world today

| Part | Today (evidence) | Cost |
| --- | --- | --- |
| Body record | one `Slot` record of 34 fields (`CpuWorld.roc:49-83`), about 230 bytes. Every loop does `get` of the whole record and `set` of the whole record: `prepare` (794-847), `integrate` (1279-1311), `take_velocities` (1134-1147), `build_solv` (1013-1033), `wake_around` (536-551) | memory traffic of 230 bytes a body a loop, for loops that read 2 to 6 fields |
| Drives | 13 drive fields in each slot (`force` to `cut_n`, 72-82), cleared on every live body every step (1306) | a write of 13 fields to every body, also to bodies with no drive |
| Loops over dead and sleeping slots | the tables have `capacity` rows (`read_batch` 589-594); most loops go over all rows and test `live` | cost of capacity, not of live bodies |
| Broad phase | insertion sort of all slots by low x (`sort_order` 851-882), then a sweep on x only (`sweep` 895-939) | O(n) for a nearly sorted order, O(n^2) when much moves; pairs tested = pairs that overlap on x: a pile or a wall of bodies with the same x makes many |
| Other scans of all bodies | characters: `slide` tests every body, 3 passes times up to 8 parts (`characters` 694-743, `slide` 746-780); bullets: every body (`bullets` 1152-1188); asks: every body (`write_answers` 1442-1476); `wake_around` (536-551) | O(characters times n), O(bullets times n), O(asks times n) |
| Mesh narrow phase | each pair with a mesh tests the bounds of every triangle (`Collide.roc` `with_mesh`, about 500-520) | O(triangles) a pair; the golden floor has 512 triangles (`Golden.roc` `hills`) |
| Contacts | made new each step, `jn`, `jt1`, `jt2` start at 0 (`meet` 963-986); the list is cleared each step (238) | no warm start: the solver starts from zero each step |
| Solver | sequential impulses, 8 passes over all contacts of the world in their order (`solve` 1089-1128, `passes` 379-380) | 8 passes are needed with no warm start; one order for the whole world, so it cannot be split |
| Sleep | each dynamic body sleeps on its own after 60 slow steps (`integrate` 1295-1297); a contact with a moving body wakes it (`meet` 960-962) | a body in a pile can sleep while its neighbours move, then wake again |
| Cores | one; a service steps one message at a time (review P4) | |
| Backend choice | `phys-auto` sends a world above 1,024 bodies to the GPU because the Worker misses frames at 2,000 (`R/packages/phys-auto/Choose.roc:42-50`, test 130-131) | the exact world is not used for bigger games |

What is good today and stays:

| Practice | Evidence |
| --- | --- |
| The world is updated in place: lists are reused with `clear`, made once with `with_capacity` | `CpuWorld.new` 160-167, `once` 231-238 |
| The world record is taken apart before its lists change, then built again | `again` 201-213, `once` 230-252 |
| A comment names the copy trap of the `Err` arm | `keep_batch` 1526-1529, `keep_poses` 1541-1555 |
| Narrow phase functions append to the list that they get, so they make no list | `Collide.roc:1-4` |

## 3. Practice of other engines

| Topic | Box2D v3 | Jolt | Rapier | Bepu v2 | This design |
| --- | --- | --- | --- | --- | --- |
| Body data | a small solver state per body (32 bytes in 2D) apart from the rest of the body | body data apart from motion properties; solver works on a body index list of the island | sets of arrays per body attribute | SoA bundles for the solver, body sets for awake and sleeping | hot lists by field group, cold lists, a solver body record per step |
| Broad phase | dynamic AABB trees (by body type), fat bounds and a move buffer | quad trees by broad phase layer | a BVH in recent versions; earlier a hierarchical grid with sweep and prune | two trees (active and static), refined a bit each step | a uniform hashed grid for moving bodies, a static BVH for static bodies |
| Contacts | persistent contacts, warm start | a contact cache keyed by body pair and sub-shapes, warm start, at most 4 points a manifold | persistent contact manifolds, warm start | persistent pairs, warm start | a pair cache sorted by key, point ids, warm start, at most 4 points |
| Islands | persistent islands, used for sleep only; solve by graph colours | islands built each step (union find), a large island is split into batches | islands for sleep and solve | no islands in the solve: constraint batches (no two share a body); sleep by sets | islands built each step (union find), sleep by island, solve by island |
| Iterations | soft step: substeps with one iteration and a relax pass | 10 velocity steps, 2 position steps (defaults) | a few iterations with substeps | substeps with one iteration each | a fixed pass count, lowered after warm start (section 6.5) |
| Determinism | the same bits for any thread count: contacts in a fixed order in an island, state changes ordered by a bit array | a deterministic mode that sorts constraints | a cross-platform deterministic build option | `Deterministic` flag sorts constraints, with a small cost | the step order is a pure function of the state; chunks are a pure function of the state; joins are in chunk order |

Sources are listed in section 14. Graph colouring (Box2D, Bepu) and large island splitting (Jolt) are not in stage 1 or 2: section 8.6 says why.

## 4. Copies in Roc: what forces them, and the rules of this design

A list is changed in place when its reference count is 1 at the change (`set`, `append`, `clear`, `replace`, `swap`). A change of a shared list makes a new list and copies all of it. The patterns below make a list shared. Each rule applies to every list of the world.

| Id | Pattern that copies | Example | Rule |
| --- | --- | --- | --- |
| C1 | A field of a record is changed while the record is still used later: `{ ..w, p: w.p.set(i, x) }`, or `w.p.set(...)` and then `w` again | (not in the code; the reason for the style of `again` 201) | Take the record apart into all its fields first, change the lists, build the record again. Do it for nested records too |
| C2 | The old list is used after a change | `b = list.set(i, x)`, then `list.get(j)` | After a change, use only the new name. With `var $l`, write `$l = $l.set(...)` |
| C3 | A list is named in another arm of a `match` on a value made from it | `keep_batch` 1528, `keep_poses` 1554 (comments) | In the other arm, give `[]` or a value that does not name the list |
| C4 | A lambda that names the list is alive while the list changes | `pick = \|k\| $grid.get(...)` in `Golden.roc:95` (test scene, read only, so no copy today) | No lambda names a world list in the step. Use `while` loops and plain functions with the list as an argument |
| C5 | A slice shares the allocation: `sublist`, `drop_first`, `take_first`, `split_at` | `run` 183 makes a `sublist` of the batch (read only, no copy today) | Never change a list that is a slice or has a slice alive. Keep index ranges `(start, len)` in place of slices |
| C6 | A list is kept in two places of the state | `out.bytes()` kept across `out.clear()` (review T8 mutant); `Service.step` gives `answer` and keeps `out2` (`R/packages/phys-worker/Service.roc:48-55`, the host drops the answer before the next step) | One holder for each list. A list that is given out is not cleared or changed until the receiver drops it |
| C7 | Functions that always make a new list: `map`, `map_with_index`, `keep_if`, `concat` of two lists, `List.repeat`, `sort_with` | `read_batch` 591-593 (only on a `Setup` record, so not in the steady state) | Not in the step. Use `while` loops that `set` into a list that the world keeps |
| C8 | An `if` or `match` expression as an argument that names lists in its branches | the "rays form" mutant of the review (T8) | Bind the chosen value to a name first, then pass the name |
| C9 | Not a reference count copy, but a value copy: `get` of a big record copies all its fields, and `set` writes all of them | `Slot` (49-83) in every loop | Hot data in lists of small records (12 to 16 bytes) or scalars; a loop reads only the lists that it needs |
| C10 | A new list each step: `[]` or `List.with_capacity` in the step, or a list that grows past its capacity | `Wire.Writer.new(4096)` in tests only | Every scratch list lives in the world, is cleared with `clear` and keeps its capacity. A list that grows grows once (amortized), then stays |

How the tests catch these: T1 (allocation count of `CpuWorld.run` after warm-up, equal at two body counts) and the mutants of T8 (`R/tests/mutants/`). Section 10 adds mutants for C1 and C4 on the new lists.

## 5. Data layout (stage 1)

### 5.1 Body tables

All body tables are indexed by slot (the wire slot id, 0 to `capacity` - 1), as today. A table has `capacity` rows. Loops that do not need every row go over an index list (5.2).

Hot lists: read by the step loops every step.

| List | Element | Bytes | Read by | Written by |
| --- | --- | --- | --- | --- |
| `p` | `Vec3` | 12 | prepare, narrow phase, integrate, poses, hash | integrate, characters, `Place` |
| `q` | `Quat` | 16 | the same | integrate, `Place` |
| `v` | `Vec3` | 12 | prepare, narrow phase (speculative gap), solver build | prepare, solver write back, integrate, drives |
| `w` | `Vec3` | 12 | prepare, solver build, integrate | prepare, solver write back, integrate |
| `lo`, `hi` | `Vec3` each | 24 | broad phase, `wake_around`, queries | prepare, characters, `Place` |
| `flags` | `U8` bit set: `live`, `act`, `asleep`, `report`, `bullet`, `dynamic`, `moving` (dynamic or kinematic or character) | 1 | every loop (the first test) | spawn, remove, prepare, sleep |
| `layer`, `mask` | `U32` each, or one record `{ layer, mask }` | 8 | broad phase filter | spawn |

Cold lists: read on spawn, in the narrow phase per pair, in snapshots, or rarely.

| List | Element | Read by |
| --- | --- | --- |
| `gen` | `U32` | events, drives, snapshot, hash |
| `kind` | `U32` | prepare, `meet`, snapshot |
| `shape` | `Phys.Shape` (no heap payload, `R/packages/phys/Phys.roc:33`) | bounds, narrow phase, queries |
| `material` | `U32` | snapshot |
| `inv_m`, `inv_i` | `F32`, `Vec3` | solver build, drives |
| `still` | `U32` | sleep |

Character table: a short list `chars : List({ slot : U32, ground : Bool, fall : F32, walk : Vec3, jump : Bool })`, one row per live character, in slot order. Today these fields are in every slot (68-69, 76-77).

Drive table: `drives : List(Drive)`, cleared each step, filled by `read_batch`, in record order, with the kicks last (as today, 577-650):

| Drive row | Fields | Replaces |
| --- | --- | --- |
| `Push` | slot, force | `force` |
| `Aim` | slot, aim, max force | `aim`, `aim_force`, `aiming` |
| `Place` of a kinematic body | slot, goal pose | `placed`, `goal_p`, `goal_q` |
| bullet cut | slot, cut, normal | `cut`, `cut_n` (filled by `bullets`) |

`prepare` sums the `Push` rows of one slot in record order, so the float sums are those of today (`drive` 659 adds each push to `force` in order). `integrate` no longer clears 13 fields on every body (1306); it clears one list.

A body that has two `Aim` records in one step: today the last one wins (661). The drive table keeps that rule: `prepare` uses the last `Aim` row of a slot.

### 5.2 Index lists

| List | Content | Built | Used by |
| --- | --- | --- | --- |
| `alive` | live slots, ascending | changed on spawn and remove (insert and remove keep the order) | poses, hash, snapshot, keep_poses, asks |
| `awake` | live slots that are not asleep and not static, ascending | each step, from `alive` and `flags` | prepare, solver build, integrate, sleep |
| `statics` | static slots, ascending | on spawn, remove, `Place` of a static | static BVH |

An ascending slot order keeps the order of the float operations of today in each loop, so step S1 of the plan keeps the bits.

### 5.3 Solver tables (made each step, kept in the world for their capacity)

| Table | Element | Bytes | Note |
| --- | --- | --- | --- |
| `solv` | `{ v, w, inv_m, ii : Sym }` per solver body | 52 | as today (`Solv`, 89). The solver reads all fields of a body together, so AoS is right here (as the 32-byte body state of Box2D) |
| `local` | `U32` per slot: the solver body index of the slot | 4 | static, kinematic, asleep: an index of a body with infinite mass |
| `points` | the solver contact of today (`Contact`, 94-109) with `a`, `b` as solver body indices, plus `id : U32` | about 116 | the solver reads all fields of a point together |

### 5.4 Pair and contact cache

| Table | Element | Sorted by | Note |
| --- | --- | --- | --- |
| `pairs` | `{ key : U64, ga : U32, gb : U32, first : U32, count : U32, flags : U8 }`; `key = a << 32 \| b`, a below b | `key` | flags: touching, report, solver (one body dynamic) |
| `points` | 5.3 | pair, then the order of `Collide` | `first`, `count` of the pair |
| `old_pairs`, `old_points` | the tables of the step before | `key` | swapped with `pairs`, `points` each step, as `touch` and `fresh` are today (252) |

The pair table replaces `fresh` and `touch` (`Touch`, 112): a touch is a pair with the touching flag. `write_events` (1398-1437) then merges `old_pairs` and `pairs`, both sorted by `(a, b)`, as today. `carry` (998-1009) stays: a pair of two resting bodies is not tested, so its row is copied from `old_pairs` with its points (their impulses stay for the warm start).

### 5.5 Broad phase tables

| Table | Element | Note |
| --- | --- | --- |
| `cell_of` | `U32` per entry: the hash of a cell | entries are (slot, cell) for each cell that the bounds of a moving body touch |
| `counts` | `U32` per hash bucket | bucket count: a power of two, at least 2 times the moving body count |
| `cells` | `U32` slots, grouped by bucket (counting sort) | made from `counts` by a prefix sum |
| `found` | `U64` pair keys | then a radix sort and a pass that drops equal keys |
| `radix` | `U64` scratch of the same size | for the sort |
| `nodes` | static BVH: `{ lo, hi, start : U32, count : U32, right : U32 }` | rebuilt only when `statics` changes |
| `leaves` | `U32` static slots in BVH order | |

All of these live in one record `broad` in the world, taken apart and built again in the step (rule C1).

### 5.6 Island tables

| Table | Element | Note |
| --- | --- | --- |
| `parent` | `U32` per solver body | union find, root = the lowest index |
| `island_of` | `U32` per solver body | island index, in the order of their lowest slot |
| `island_points` | `U32` point indices, grouped by island | counting sort: inside an island, points keep the pair order |
| `island_bodies` | `U32` solver bodies, grouped by island | ascending slot |
| `islands` | `{ bodies_at, bodies, points_at, points, still_min }` | |

### 5.7 The world record

```roc
CpuWorld :: {
	setup : Wire.Setup,
	meshes : Mesh.Table,
	step : U64,
	hot : Hot,          # p, q, v, w, lo, hi, flags, layer, mask
	cold : Cold,        # gen, kind, shape, material, inv_m, inv_i, still
	chars : List(Char),
	drives : List(Drive),
	index : Index,      # alive, awake, statics
	broad : Broad,      # 5.5
	pairs : Pairs,      # pairs, points, old_pairs, old_points
	solver : Solver,    # solv, local, 5.6
	scratch : List(Collide.Contact),
	asks : List({ id : U32, ask : Phys.Ask }),
	kept : List({ step : U64, batch : List(U8) }),
	past : List({ step : U64, bodies : List(CpuWorld.Past) }),
}
```

Each step function takes the sub-records that it needs and gives them back (as `read_batch` and `sweep` do today, 566, 895). A function never takes the whole world when it changes one list.

## 6. The step pipeline (stage 1)

| # | Phase | Reads | Writes | Order | Bits vs today |
| --- | --- | --- | --- | --- | --- |
| 1 | `read_batch`: records, spawn, remove, drives, asks | batch | cold, hot, chars, drives, index | record order, kicks last | same |
| 2 | `characters`: move and slide | chars, hot, grid of the step before for candidates | hot (p, v, lo, hi), chars | slot order; candidates sorted by slot | same (6.1) |
| 3 | `prepare`: velocities from gravity and drives, bounds with margin and motion, `act` | awake, drives | hot | slot order | same |
| 4 | broad phase: grid of moving bodies, static BVH, pair keys, sort, drop equal | hot (lo, hi, flags, layer, mask) | `found` | key order | new order (6.2) |
| 5 | narrow phase: `meet` per pair | found, hot, cold, meshes | pairs, points (with ids), wake flags | key order | new contact order |
| 6 | match points with `old_points`, carry resting pairs | pairs, old pairs | points (warm impulses), pairs | key order | new (6.3) |
| 7 | apply wake flags | wake flags | flags, still | key order | same rule as today (960-962), later in the step |
| 8 | solver bodies and islands | awake, pairs | solv, local, island tables | island order | new (6.4) |
| 9 | warm start and solve, island by island | islands, points | solv, points | island order, then point order | new (6.5) |
| 10 | write back velocities | solv | hot (v, w) | slot order | same |
| 11 | `bullets`: sphere casts | hot, grid and static BVH for candidates | drives (cut rows) | slot order; candidates by slot | same |
| 12 | `integrate`, sleep by island | hot, drives, islands | hot, cold.still, flags | slot order | new sleep rule (6.6) |
| 13 | events, poses, answers, hash, history, snapshot | pairs, old pairs, hot | writer | slot and key order | events same rule |

Phases 4, 5 and 9 are the parts that stage 2 runs in parallel.

### 6.1 Queries with the same results as a full scan

Characters (`slide` 746-780), bullets (1152-1188), asks (1442-1476) and `wake_around` (536-551) scan every body in slot order. In stage 1 they ask the grid and the static BVH for the slots whose bounds touch the query bounds (or the cast path), sort those slots, and run the same test in slot order. The set of tested bodies is a superset of those that pass the bounds test, and the order is the slot order, so the bits do not change. Characters run before `prepare` (235-236), so they use the grid of the step before, grown by the motion of the character (at most `walk * dt` plus the fall), or a small grid query built for them. The simplest correct choice: rebuild the moving grid in phase 2 from the bounds of the step before; phase 4 rebuilds it. The plan (section 9) starts with the simple choice.

### 6.2 Broad phase

Moving bodies (dynamic, kinematic, character, awake or asleep) go into a uniform hashed grid. Static bodies go into a static BVH.

| Choice | Value | Why |
| --- | --- | --- |
| Cell size | the smallest power of two at or above the mean of the largest bounds extent of the moving bodies (sum in slot order) | power of two: exact float arithmetic for the cell index; the sum in slot order is deterministic |
| Big moving body | a body that touches more than 8 cells per axis goes to a short `big` list, tested against all moving bodies | a few big bodies do not fill the grid |
| Cell index | `floor(x / size)` as I32 per axis | |
| Bucket | `(ix * 73856093) xor (iy * 19349663) xor (iz * 83492791)`, wrapping, masked to the bucket count | the usual spatial hash; collisions give extra tests, not wrong results |
| Build | count per bucket, prefix sum, fill (counting sort); bodies in slot order | O(n), no allocation after warm-up, no sort of floats |
| Pairs in a bucket | every two bodies of a bucket that pass `act`, the layer and mask filter and the bounds test (917) | as today |
| Equal pairs | a pair can come from two buckets; the radix sort of keys puts equal keys together and one pass drops them | no hash set |
| Static pairs | each moving body that is `act` asks the static BVH with its bounds | statics rarely change; the BVH is rebuilt only then |
| Static BVH build | median split on the longest axis, slots sorted by (centre, slot) with a stable merge sort into a scratch list; leaves of at most 4 bodies | deterministic; meshes and big walls are at the top |
| Pair order | the sorted key `a << 32 \| b` | a pure function of the pair set, not of the grid or of the thread count |

The kinematic tree of Box2D and the quad trees of Jolt keep a structure from step to step and refit it. A refit tree in pure Roc needs node lists that change in place every step and a rebalance; a rebuilt grid is simpler, has no bad case when much moves (the insertion sort of today has one, 851-882), and is a better fit for counting sorts in flat lists. The cost of the grid: very different body sizes. The `big` list and the static BVH take the large bodies out.

### 6.3 Contact cache and warm start

| Step | What |
| --- | --- |
| Point id | `Collide.Contact` gets `id : U32`, a feature id. Sphere-sphere, sphere-box, capsule-sphere, capsule-capsule: 0. `capsule_box`: 0, 1, 2 for the two ends and the middle sphere (Collide 296-304). `boxes`: face axis: `axis << 8 \| clip index`, edge axis: `0x8000 \| edge pair` (Collide 317-480). Mesh: `triangle index << 2 \| sub` (`with_mesh`, 487-520). |
| Match | a merge of `pairs` and `old_pairs` by key (both sorted). For a pair in both, with the same `ga`, `gb`: each new point takes `jn` and the tangent impulse of the old point with the same id; a point with no match starts at 0 |
| Tangent impulse | stored in world space, `jt = jt1 * t1 + jt2 * t2`. A new point takes the parts of the old `jt` along its new `t1`, `t2` | the tangent basis comes from the normal (968); a new normal gives a new basis |
| Warm start | before the passes of an island, each point applies `jn * n + jt` to its two bodies (the `apply` of 1072-1085) | as Box2D, Jolt, Rapier |
| Clamp | the first pass clamps as today: `jn` at or above 0, `jt` within `friction * jn` | |
| Snapshot | the private block (`snapshot` 262-297, `restore` 301-347) also holds the pairs with their points: key, gens, id, `jn`, `jt`. `CpuWorld.version` goes to 2. A block of version 1 or of another backend is ignored, as today: the next contacts start new | the expect "a snapshot restores to the same bits" (1964-1972) needs the impulses |

Contact count: `clip_face` can give up to 8 points a box pair; a mesh pair gives points for every triangle near the body. After warm start lands, reduce each pair to at most 4 points: the deepest, the furthest from it, the one that makes the biggest triangle with those two, the one that makes the biggest quad (the method of Jolt and of Box2D in 3D). This is a separate step (S6) with its own check in conformance, because it changes the results of stacks and of bodies on meshes.

### 6.4 Islands

| Choice | Value |
| --- | --- |
| Nodes | awake dynamic bodies |
| Edges | pairs with solver points where both bodies are dynamic. Static, kinematic and character bodies do not join islands (as Box2D, Jolt) |
| Build | union find on the solver body index; union keeps the lower index as the root; path halving. A body woken in phase 7 is in the graph |
| Order | islands by their lowest slot; bodies of an island by slot; points of an island in pair order (counting sort keeps it) |
| Cost | O(n + pairs) a step, no allocation after warm-up |

Box2D keeps persistent islands and splits them only when a sleep is near. A rebuild each step is simpler, has no split logic, and has no state to put in a snapshot. Jolt and Rapier build islands each step.

### 6.5 Solve and pass count

The solver solves one island, then the next. In an island it does the warm start, then `passes` passes over the points of the island, with the same math as `solve` today (1089-1128). Two islands share no dynamic body, so the order of the islands does not change the result of an island. This makes stage 2 exact: an island solved in a job gives the same bits as in the serial step.

Pass count policy:

| Rule | Why |
| --- | --- |
| A fixed count, a named constant (`passes`, 379) | a count from time or from a measure of the machine breaks `Exact` |
| No early stop in stage 1 | an early stop by a residual is deterministic, but each island then has its own count, and stage 2 chunk sizes are harder to plan. It is a later option |
| Lower the count only with warm start | today 8 is needed because each step starts at 0 |
| Try 6, then 4 | after S5 and S7, run the unit expects and the conformance claims with 8, 6 and 4; keep the lowest count with which all of them pass; write the result in the commit. Rapier and Box2D use about 4 with warm start; Jolt uses 10 velocity steps |
| No change of `friction`, `push_back`, `slop`, `ahead` | these change the claims of conformance; they are not part of this work |

The claims that are most at risk from fewer passes: the stack (`Conformance.roc` 168-171), the slope creep below 0.0001 (362-370), the heap at rest (138-150), the friction slide of the unit tests (`CpuWorld.roc` 2107-2114), the character on a box (2167-2173).

### 6.6 Sleep by island

An island sleeps when every body in it has been slow for `sleep_steps` steps (the minimum of `still` in the island). Then all its bodies sleep in the same step. A body touched by a moving body of another island wakes, as today (960-962), and joins that island. This is the rule of Box2D, Jolt and Rapier. It changes the results (a body in a moving pile no longer sleeps alone), so it is part of the golden change. The expects "sleep" (1733-1741), "a ball that falls onto a sleeping box wakes it" (2122-2128), and the event expect (2014-2028, `asleep` after 200 steps) must still pass.

## 7. What changes in tests, conformance and the golden file (stage 1)

| Item | Change | Why |
| --- | --- | --- |
| `Golden.roc:176-181` (three hashes of the small scene) | new values, once | contact order (key order), warm start, islands, sleep by island, fewer passes |
| `tests/determinism/golden.txt` | words 433 to 822 (small scene 90, large scene 300) change; words 1 to 432 (math) do not | the same |
| Procedure | `KEEP=<dir> tests/determinism/run.sh x64`, look at the difference, copy the words, then `run.sh arm64 wasm32` must agree (`run.sh:8-10`). Run when the machine is free (review rules) | |
| Reason text | "phys-cpu 2: contacts in pair key order, warm start, islands, sleep by island, `passes` N" in the commit, in `CHANGELOG.md` of rocconstein, and in the comment of `Golden.roc:176` | the reason is documented once |
| `CpuWorld.version` | 1 to 2 (120-122) | it counts changes of results; part of the lockstep handshake and of the private block |
| `CpuWorld.caps.capacity` | 4,096 to 16,384 (135), `R/packages/phys-cpu/README.md:9`, `R/packages/phys-worker/README.md:10` | the grid removes the O(n^2) parts; only after a measurement (section 11) |
| `CpuWorld.roc` header table (6-14) and README solver row | broad phase, contacts, solver, sleep rows | |
| `phys-conformance` `same_in_worker`, `auto_is` | no change: `Inline` and `Port` run the same world | they must still pass |
| `phys-conformance` claims on the CPU world (`Conformance.roc` 167-318) | no change of the bounds; each must still pass | a claim that fails is a bug, or a reason to stop at a higher pass count |
| `phys-conformance` comparisons with the GPU world (`Compare.rigid`, `contact`, `same_events`, 122-165) | no change of `Compare.tolerance` (`Compare.roc:112-113`) | if one fails, report it; do not raise a tolerance without the user |
| `Scenes.gaps` and the `Crowd` expect (`Conformance.roc:397`) | no change expected: one Begin per ball on the floor | pairs stay per body pair |
| `CpuWorld.roc` expects (1673-2179) | all stay; new expects of section 10 | |
| `Golden.large` (`Golden.roc:22-23`) | add a third size, about 4,000 bodies, used only by a later measure, not in golden.txt | to measure capacity on one core |

## 8. Stage 2: a parallel step over Worker fork and join

### 8.1 What this design needs from the fork and join API

The API is designed in `docs/design/perf/worker-fork-join.md` (W11, not written yet at the date of this document). The review proposes `split : st, msg -> (st, List(List(U8)))`, `work : List(U8) -> List(U8)`, `join : st, List(List(U8)) -> (st, List(U8))` (review P4). This design needs:

| Need | Why | If the API does not have it |
| --- | --- | --- |
| N1: `join` gets the parts in the order of `split`, whatever order the jobs end in | the deterministic merge | this design cannot be exact; do not build stage 2 |
| N2: more than one fork in one message: `join` can give a new set of parts (for example `join : st, List(List(U8)) -> (st, [Fork(List(List(U8))), Done(List(U8))])`) | a step has two forks (narrow phase, then island solve); a `Correct` batch runs several steps in one message (`again` 191-224) | only the narrow phase runs in parallel (one fork a step, the solve in `join`); a `Correct` batch runs its replay steps serially |
| N3: `split` can give no parts, and then the step is done in `split` or `join` with no trip to the pool | small worlds and steps with few pairs must not pay the fork cost | the service decides before the fork; then N3 is free |
| N4: a constant context for the jobs of a service: bytes given once (for example at the service start), kept by each pool worker, given to `work` with each part | the meshes (`Mesh.Table`) are needed by the narrow phase; to send them with each part costs their size times the parts each step | send the meshes in each narrow phase part that has a mesh pair (works, costs bytes) |
| N5: the parts and the answer are moved, not copied, where the host can | parts are large (section 8.4) | more copies; measure |

`work` must be a pure function of its bytes (and of the context of N4). The same `work` runs serially in `Inline` and in tests (8.5), so all backends give the same bits.

### 8.2 The step with forks

| # | Where | What |
| --- | --- | --- |
| 1 | `split` | phases 1 to 4 of section 6 (records, characters, prepare, broad phase). If `found` has fewer pairs than `fork_pairs` (a constant, first 512): phases 5 to 13 serially, `Done` |
| 2 | `split` | cut `found` into narrow phase chunks (8.3); encode each chunk; `Fork(parts)` |
| 3 | `work` | decode a narrow phase chunk, run `meet` for each pair, encode the points (with ids), the touching flag and the solver flag of each pair |
| 4 | `join` | decode the parts in part order, append the pairs and points in key order (the order of the chunks is the key order). Then phases 6 to 8 (cache match, wake, islands). If the islands have fewer points than `fork_points` (first 1,024), or there is one island: phases 9 to 13 serially, `Done` |
| 5 | `join` | cut the islands into solve chunks (8.3); encode; `Fork(parts)` |
| 6 | `work` | decode a solve chunk; for each island in it, warm start and `passes` passes; encode the velocities of its dynamic bodies and the impulses of its points |
| 7 | `join` | decode in part order; write velocities and impulses back; phases 10 to 13 serially; `Done(results)` |

Jobs of two kinds share one `work`: the first byte of a part names the kind (narrow or solve).

### 8.3 Chunks are a pure function of the state

The number of chunks and their bounds never depend on the core count or on time.

| Chunks | Rule |
| --- | --- |
| Narrow phase | walk `found` in key order; add a pair weight (1 for a convex pair, 1 + the triangles in the bounds of the body for a mesh pair, counted in the mesh BVH of S4, or 8 before S4); close a chunk at a weight of `narrow_chunk` (first 256); at most `max_parts` chunks (first 64): when there are more, grow the chunk weight |
| Island solve | walk the islands in island order; add islands to a chunk until it has `solve_chunk` points (first 512); an island is never cut |

The narrow phase of a pair does not depend on the other pairs, and the merge is in key order, so any chunking gives the bits of the serial step. The solve of an island does not depend on other islands (6.5), and the write back is in island order, so any chunking gives the same bits. The test of 10.3 checks this with forced chunk counts.

### 8.4 Bytes of a part

| Part | Content | Bytes, about |
| --- | --- | --- |
| Narrow, in | kind, dt, then a body table of the bodies of the chunk (slot, kind, shape, p, q, v, report: 64 bytes), then the pairs as two body table indices and the key | 64 per body + 16 per pair |
| Narrow, out | per pair: flags, point count; per point: point, normal, depth, id | 4 + 32 per point |
| Solve, in | kind, passes, lock, friction; solver bodies (v, w, inv_m, ii: 52 bytes, infinite mass bodies too, read only); points (`ra`, `rb`, `n`, `t1`, `t2`, `vmin`, `jn`, `jt`, local indices: about 96 bytes) | 52 per body + 96 per point |
| Solve, out | v, w per dynamic body; `jn`, `jt` per point | 24 per body + 16 per point |

A static body or a kinematic body that touches two chunks is sent in both; it is read only, so this is exact. Encoding uses the word writers of `phys.Wire`; the review notes that each word is 4 byte appends today (review section 1, "Where it copies"). A faster bulk writer for F32 lists is a separate item. Whether the parallel step is faster than the serial step depends on these bytes against the work; section 11 lists what to measure, and `fork_pairs`, `fork_points` are set from that measure.

### 8.5 Code layout for stage 2

| Module | Content |
| --- | --- |
| `phys-cpu/Narrow.roc` | `meet` and its chunk codec: `encode_narrow`, `run_narrow : List(U8) -> List(U8)`, `merge_narrow` |
| `phys-cpu/Solve.roc` | island solve and its chunk codec: `encode_solve`, `run_solve`, `merge_solve` |
| `phys-cpu/CpuWorld.roc` | `run` as today; new `split_step`, `join_step` with the shape of 8.1; `once` becomes `split_step` and `join_step` with a serial runner that calls `run_narrow`, `run_solve` in a loop over the parts |
| `phys-worker/Service.roc` | the service with `split`, `work`, `join` (names from W11), on `CpuWorld.split_step`, `join_step`, and one `work` that picks `run_narrow` or `run_solve` by the first byte |
| `phys-worker/Fake.roc` | a fake host that runs the parts in a shuffled order and gives them to `join` in part order (for tests) |
| `B/packages/rocco/RoccoWorker.roc` | `phys` made with the fork and join service constructor of W11 (`RoccoWorker.roc:22-23` today) |

`Inline` (`R/packages/phys-cpu/Inline.roc`) runs the serial runner, so it does not need the pool and gives the same bits.

### 8.6 What stage 2 does not do

| Not done | Why | Later option |
| --- | --- | --- |
| Parallel solve inside one island | one pile is one island. Box2D and Bepu solve one island in parallel by graph colours (constraint batches): a fork per colour per pass, 8 passes times 10 to 20 colours, is too many forks for jobs that move bytes. It also changes the order of the solve, so the golden would change again | graph colours inside a job with shared memory, if a host ever gives shared memory to Roc jobs; or the large island split of Jolt |
| Parallel broad phase | the grid build is O(n) with counting sorts; it is a small part next to the narrow phase | chunks by bucket range |
| Parallel characters, bullets, asks | few of them | |

### 8.7 Next extension when needed: graph colouring inside a large island

User decision (2026-12-26): stage 2 uses islands only. Graph colouring is the next extension, done only when a measurement shows that one large island limits the step. It is not planned now.

| Item | Rule |
| --- | --- |
| When to start | A measured scene where the largest island holds most of the step time on a pool of 4 or more threads (for example a large pile), after S14 |
| What it does | Give each contact constraint of a large island a colour, so that no two constraints of one colour share a dynamic body. The constraints of one colour solve in parallel; the colours solve one after another, in each pass |
| Determinism | Colours are given in a fixed order (constraint key order, a<<32\|b), with a fixed colour count and one overflow set that solves on one thread. The result must not depend on the thread count |
| Threshold | Only islands above a size bound get colours; smaller islands keep the fork per island of 8.2 |
| Cost on the fork API | One barrier per colour per pass. With message-based jobs that is too many forks (8.6). It fits a host with shared memory for Roc jobs (docs/design/perf/web-shared-memory.md on the web; native lanes), or the large island split of Jolt as a coarser form |
| Golden file | The solve order changes, so the golden changes once more, with the reason recorded as in section 7 |
| Prior art | Box2D v3 (constraint graph colours with an overflow set), Bepu (constraint batches), Jolt (large island splitter) |
| Not chosen | Spatial domain decomposition (regions with ghost borders): the method of simulation across processes or machines. On one machine it adds border copies and makes results harder to keep deterministic. Record only, for a server that splits a world across processes |

## 9. Implementation plan

Each step is one commit or a few. Stage 1 steps S2 to S8 change no golden word until S9 is ready: they are on one branch, and each commit that changes bits updates `Golden.roc` and `golden.txt` with an x64 run so that each commit is green; the branch goes to main as one unit, so main sees one golden change. If the machine cannot run the three targets, the branch does not merge.

| Step | What | Files | Bits |
| --- | --- | --- | --- |
| S0 | Guard: T1 copy harness covers `CpuWorld.run` and `Service.step` (W0) | `R/tests/copies/*` (W0) | none |
| S1 | Hot and cold lists, index lists, character table, drive table; `once` and every loop moved to them; snapshot and restore on the new tables | `phys-cpu/CpuWorld.roc` (split: new `phys-cpu/Bodies.roc` for `Hot`, `Cold`, `Char`, `Drive`, spawn and the loops over bodies), `phys-cpu/Inline.roc` (only if a field name changes) | none: golden unchanged is the test |
| S2 | Static BVH and moving grid as query structures for `slide`, `bullets`, `write_answers`, `wake_around` (6.1); the sweep stays | new `phys-cpu/Broad.roc`, `CpuWorld.roc` | none |
| S3 | Mesh mid phase: a BVH over the triangles of each mesh, built in `Mesh.data`; `with_mesh` and `mesh_ray`, `mesh_overlap` ask it, then visit the triangles in index order | `phys-cpu/Mesh.roc`, `phys-cpu/Collide.roc`, `CpuWorld.roc` (1212-1275) | none |
| S4 | Broad phase pairs from the grid and the static BVH, key sort, pair table replaces `fresh` and `touch` | `Broad.roc`, `CpuWorld.roc` (`sort_order`, `sweep`, `meet`, `carry`, `impulses`, `sorted`, `write_events`), `Golden.roc` and `golden.txt` (x64) | change |
| S5 | Point ids in `Collide`, contact cache, warm start, snapshot private block 2, `version` 2 | `Collide.roc`, new `phys-cpu/Pairs.roc`, `CpuWorld.roc` (`solve`, `snapshot`, `restore`), golden files | change |
| S6 | At most 4 points a pair (6.3) | `Collide.roc` or `Pairs.roc` | change |
| S7 | Islands, solve by island, sleep by island | new `phys-cpu/Islands.roc`, new `phys-cpu/Solve.roc`, `CpuWorld.roc` (`integrate`), golden files | change |
| S8 | Pass count policy (6.5): 8, 6, 4; keep the lowest that passes | `CpuWorld.roc` or `Solve.roc` (`passes`), golden files | change |
| S9 | Golden on x64, arm64 and wasm32; docs: header table, README rows; rocconstein `CHANGELOG.md` with the reason; `caps.capacity` only after the S10 measure | `Golden.roc`, `tests/determinism/golden.txt`, `phys-cpu/README.md`, `phys-worker/README.md`, `CpuWorld.roc:6-14` | the one golden change on main |
| S10 | Measure (section 11); set `caps.capacity`; set `Choose.worker_bodies` from the measure | `CpuWorld.roc:135`, `phys-auto/Choose.roc:42-50` and tests 130-131, `phys-auto/README.md` | none |
| S11 | Stage 2 code layout with the serial runner: `Narrow.roc`, `Solve.roc` codecs, `split_step`, `join_step`; `once` runs through them | `phys-cpu/*` | none: golden unchanged is the test |
| S12 | Fork and join service (needs W11 built) | `phys-worker/Service.roc`, `phys-worker/Fake.roc`, `phys-worker/README.md`, `B/packages/rocco/RoccoWorker.roc` | none |
| S13 | Chunk tests (10.3), service state test (T4) | `phys-cpu/CpuWorld.roc` or `Narrow.roc` expects, `phys-worker` expects, `R/tests/phys` | none |
| S14 | Measure the parallel step; set `fork_pairs`, `fork_points`, chunk sizes; set `Choose.worker_bodies` again | `Service.roc`, `Choose.roc` | none |

Effort: S1 to S9 about 2 weeks; S11 to S14 about 1 week after W11 is built. These are estimates, not measures.

## 10. Test plan

### 10.1 Stage 1 unit expects (Roc `expect`, in the module of each part)

| Test | Check |
| --- | --- |
| Grid pairs | random scenes (fixed seeds) of 1 to 300 bodies of mixed sizes: the pair keys of the grid and the static BVH equal the pair keys of a brute force test of all pairs, after the sort |
| Static BVH | queries equal a brute force scan, also after a static body is removed and placed |
| Equal keys | a body in 8 buckets gives each of its pairs once |
| Key sort | the radix sort equals a sort by key on random keys |
| Queries keep the order | `slide`, `bullets`, asks give the same results with the grid as with the scan (S2 keeps both functions until S2 is checked, then the scan goes) |
| Islands | union find islands equal the components of a breadth first search; island order by lowest slot |
| Warm start | a resting box has `jn` above 0 at the first pass of step 2; a stack of 6 boxes settles with `passes` 4 within the bound of the 3-box stack expect today (1701-1705) |
| Point ids | a box at rest on a box keeps the same 4 ids for 60 steps |
| Snapshot | the expect of 1964-1972 also compares the pairs and impulses after `restore`; a version 1 private block restores the bodies and no contacts |
| Correction | the expect of 1933-1944 holds |
| Sleep by island | two boxes on a slab, one pushed every step: the other does not sleep while it touches the first; both sleep when the push stops |

### 10.2 Copy guards (T1, T8)

| Test | Check |
| --- | --- |
| T1 `CpuWorld.run` | after 120 warm-up steps of the golden scene, 100 steps make 0 allocations and 0 bytes, at 1,000 and 4,000 bodies (equal counts) |
| T1 `Service.step` | the same, with the answer dropped as the host does |
| Mutant C1 | in `prepare`, `{ ..hot, v: hot.v.set(...) }` with `hot` used later: T1 fails |
| Mutant C4 | a lambda that names `hot.p` alive across the `integrate` loop: T1 fails |
| Mutant C10 | `List.with_capacity` for `found` in the step: T1 fails |
| Mutant C6 | `old_points` kept in the world after the swap and also given to `write_events`: T1 fails |

### 10.3 Stage 2

| Test | Check |
| --- | --- |
| Chunk invariance | the golden scene (small and a 2,000-body size) with the serial runner and forced chunk counts 1, 2, 3, 7 and 64: the same hash at every step |
| Order of the end of jobs | `Fake.roc` runs the parts in a shuffled order (fixed seed), gives them to `join` in part order: the same hashes. Mutant: `join` in the order of the end: the test fails |
| Golden | `tests/determinism` unchanged after S11 and S12 |
| `same_in_worker`, `auto_is` | unchanged, with the fork and join service in `Rig.port` |
| T4 service state | 0 allocations per `Service.step` in steady state apart from host-made input; the heap of the service flat over 10,000 steps |
| No fork below the bounds | a world of 50 bodies makes no part (`split` gives `Done`) |

### 10.4 Commands (when the machine is free)

| What | Command |
| --- | --- |
| Unit expects of phys-cpu | `nice -n 10 roc test R/packages/phys-cpu/main.roc` |
| Conformance | `nice -n 10 roc test R/packages/phys-conformance/main.roc` |
| Determinism | `nice -n 10 R/tests/determinism/run.sh x64`, then `arm64`, `wasm32` |
| Copies | the `run.sh` of `R/tests/copies` (W0) |

## 11. Raising the 1,024 body bound of phys-auto

`Choose.worker_bodies` (`Choose.roc:49-50`) is a measured bound: at 1,000 bodies 8 of 1,000 steps missed their frame in the Worker, at 2,000 bodies 109 (`Choose.roc:42-48`). The new bound must come from the same measure, not from this design.

| When | Measure | Then |
| --- | --- | --- |
| After S9 (stage 1) | the same web scene (2D balls in a pile, `Fixed(1)`, 60 Hz), 1,000 steps at 1,000, 2,000, 4,000, 8,000 bodies, steps that miss their frame in the Worker; also the 3D golden scene at 1,000 and 4,000 on x64 native (time a step) | `worker_bodies` = the largest count with at most 8 misses in 1,000 (the bar of today); `caps.capacity` up to 16,384 if 8,000 runs; tests 130-131 move to the new bound |
| After S14 (stage 2) | the same, on a machine with at least 4 pool threads | `worker_bodies` again. If the gain depends on the core count, a later change can give the count to `Choose` (an open question) |

Until a measure exists, the bound stays 1,024.

## 12. Risks

| Risk | Effect | What to do |
| --- | --- | --- |
| The golden change hides a bug | wrong physics with new hashes | land S1, S2, S3, S11, S12 with the golden unchanged (pure refactors are proved by equal bits); the bit changes are only in S4 to S8, each with its own unit and conformance checks |
| Fewer passes fail a conformance claim | slope creep, stack drift | stop at the lowest pass count that passes all; never raise a tolerance without the user |
| A GPU comparison fails (`Compare.rigid`, `contact`) | the CPU world moved away from the GPU world | report; the tolerance is not raised; look at contact reduction (S6) first, which can be left out |
| Island sleep changes the game feel | bodies in a slowly moving pile never sleep | this is the rule of the other engines; a body in a big island costs more; measure |
| Grid with very different sizes | many cells for a big body | the `big` list and the static BVH; a test with a 40 m slab and 0.1 m balls |
| Float order | a sum in another order gives other bits on one target | every sum in a fixed order (slot or key); no reduction tree that depends on chunking; the three-target run of `tests/determinism` |
| Cost of bytes in stage 2 | the parallel step is slower than the serial step for small worlds | `fork_pairs`, `fork_points` bounds, set from a measure; N3 (no parts) |
| A large single island | no parallel solve for one pile | documented (8.6); the narrow phase is still parallel |
| W11 has no N2 (one fork a message) | only the narrow phase is parallel | the fallback of 8.1 |
| Snapshot size | the private block grows by about 24 bytes a point | the `Correct` path of `Sim` keeps snapshots; check its buffer sizes in `phys` |
| A record of many lists is copied whole by a missed rule C1 | a copy of a list each step | T1 and the mutants of 10.2 |
| The Roc nightly segfaults with threads at `--specialize=yes` (`run.sh:31`) | build failures | keep `-j1` as in `run.sh` |

## 13. Open questions for the user

| # | Question | Default of this design |
| --- | --- | --- |
| Q1 | Is one golden change at the end of stage 1 the right unit, or one golden change per step (S4, S5, S7, S8) on main? | one change on main, the branch merged as one unit |
| Q2 | Can the island sleep rule change the game feel of current examples (a body in a moving pile stays awake)? | yes, as other engines |
| Q3 | Contact reduction to 4 points (S6): in or out of stage 1? | in, if conformance passes; else left out |
| Q4 | Must the fork and join API (W11) give N2 (more than one fork a message) and N4 (a constant job context for the meshes)? | ask W11 for both; fallbacks in 8.1 |
| Q5 | Should `Choose` get the pool size, so that the Worker bound depends on cores? | no until S14 shows a gain that depends on the core count |
| Q6 | May `caps.capacity` of the CPU world go to 16,384 after the S10 measure? | yes, if 8,000 bodies run within the bar |

## 14. Sources

| Engine | Source |
| --- | --- |
| Box2D v3 | release post: https://box2d.org/posts/2024/08/releasing-box2d-3.0 ; solver study: https://box2d.org/posts/2024/02/solver2d/ ; source `constraint_graph.c`, `contact.c`, `island.c` of v3 (https://github.com/erincatto/box2d) |
| Jolt | `PhysicsSettings` (10 velocity steps, 2 position steps, warm start): https://jrouwe.github.io/JoltPhysics/struct_physics_settings.html ; contact constraints and the 4-point manifold: https://jrouwe.github.io/JoltPhysics/class_contact_constraint_manager.html ; overview: https://jrouwe.github.io/JoltPhysics |
| Rapier | changelog (broad phase changes): https://github.com/dimforge/rapier/blob/master/CHANGELOG.md ; source `broad_phase_bvh.rs` (https://github.com/dimforge/rapier) |
| Bepu v2 | changelog (substepping solver): https://github.com/bepu/bepuphysics2/blob/master/Documentation/changelog.md ; discussion of order and determinism: https://github.com/bepu/bepuphysics2/discussions/327 |

Two facts are not checked in a primary source: the version of Rapier in which the BVH broad phase became the default, and the details of the large island splitter of Jolt. The design does not depend on them.
