# H0: many places, today's hole calls

Step H0 of `docs/BOINK_CONSOLIDATE.md` (6.2). Synthetic L3 apps with 1,000 and 10,000
places, a script of 100 writes for each, and the hole calls of today's engine. The
result is in `docs/BOINK_CONSOLIDATE.md` 9.13. It is the evidence for H1 to H3.

## The shapes

| Shape | Model | Read paths | Holes |
|---|---|---|---|
| `wide1k` | `rows` and `c0` to `c49`, each a component of 20 `I64` fields | `rows`, `rows[].n`, `c7.f3` | 1,000 places, 10 row holes, 1 keys hole |
| `deep1k` | `rows` and `r0` to `r9`, each 10 groups `m0` to `m9` of 10 fields (depth 3, fan-out 10) | `rows`, `rows[].n`, `r3.m7.f2` | 1,000 places, 10 row holes, 1 keys hole |
| `wide10k` | `rows` and `c0` to `c499`, each 20 fields | as `wide1k` | 10,000 places, 10 row holes, 1 keys hole |

On 2026-11-25 `wide10k` did not build: the 1,500 s timeout killed `roc build` at 10.4 GB
(9.13). Its numbers in 9.13 are the models of `analyze.py`, which give the measured
calls of both 1,000 shapes exactly.

"Deep" is moderate on purpose: a Roc expression nested 1,000 levels deep can hit the
compiler's deep nesting limits (Roc issue 11698), so the depth is 3 with fan-out 10.

Each place is the pattern of `examples/stress_l3/app.roc`: `scope("c7", focus(lens, comp))`
around a shared component view, and in it `scope("f3", el("span", [], [text_of(...),
button]))`. The "+" button has no labels, so it writes the scope around it (`c7.f3`). A
"0" button per component (wide) or root (deep) writes that root field (`c7`, `r3`). Each
row of `rows` has a "+" with `.writes("[].n")`.

The script (`script.json`, seed 7): 100 writes, 70 field writes, 15 item writes and 15
root field writes. For each write the ideal is the number of holes whose read path
overlaps the written path: 1 for a field or an item, 20 (wide) or 100 (deep) for a root
field.

## Files

| File | What |
|---|---|
| `gen.py` | Writes `<out>/<shape>/app.roc` and `script.json` |
| `drive.mjs` | Loads one app in headless Chromium on the check host, clicks the 100 writes, reads `app.stats.calls` after each, and `h0_probe` when the host has it |
| `analyze.py` | Measured calls against the ideal; a model of today's bits (must give the measured calls) and of H-lite (5.1), applied to the same writes |
| `probe.patch` | Scratch worktree only. `h0_probe(k)` on the check host (`platforms/web/main.roc` exports it): 0 distinct read paths, 1 those that got bit 63, 2 `NREAD`, 3 kept paths, 4 write paths that are all, 5 ops in the op list, 6 ops the root template used, 7 its holes, 8 its HTML bytes, 1000+i op i. It also turns off the in-place growth of large blocks in `hostlib/alloc.zig` (`H0_GROW`): with it on, an op list of more than about 1,450 ops loses its tail (see the finding in 9.13) |
| `run.sh` | All of it, for each shape |

## How to run

Never in the main tree: the apps and the probe go in a clean worktree.

```sh
git worktree add --detach .tmp/wt-h0 HEAD
ln -s ../../tools .tmp/wt-h0/tools
git -C .tmp/wt-h0 apply "$PWD/experiments/h0-places/probe.patch"   # needed: see the alloc note
(cd .tmp/wt-h0 && flock ../heavy.lock systemd-run --user --scope --quiet -p MemoryMax=16G \
  -p MemorySwapMax=0 timeout 600 tools/zig/zig build host boink)
experiments/h0-places/run.sh .tmp/wt-h0 8931            # or: ... 8931 wide1k deep1k
git worktree remove --force .tmp/wt-h0
```

`run.sh` puts its logs and results in `.tmp/h0/` (`time-<shape>.txt`: build time and peak
memory; `run-<shape>.jsonl`: the driver line; `result-<shape>.json`: the table row). Each
build and each driver run is in the shared lock and in a scope capped at 16 GB and
600 s (the machine rule; wide1k builds in 85 s, deep1k in 281 s, wide10k needs more than 1,500 s). A build that fails or hits its cap is logged and its shape stops. Do not raise
the caps.

`analyze.py <script.json>` alone gives the two models with no run. Shape `tiny` (2
components of 3 fields) is a smoke test of the pipeline (2 s build).
