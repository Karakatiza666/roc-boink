# Boink benchmarks: one record of sizes and times, and an official benchmark run

Status: design, 2026-11-26. Item 7 of `docs/BOINK_COMPARISONS.md` 2.9: "Record the published sizes and times in the repo, with their conditions." Step prefix: BM (two letters, to avoid collisions with the other design sessions). No code is changed by this file.

## 1. Decision

| Part | Decision |
|---|---|
| Where | One new directory, `perf/`. `perf/sizes.tsv` holds the stable numbers (gated). `perf/runs/` holds one file per timed run (recorded, not gated). `perf/jfb/boink-keyed/` holds the js-framework-benchmark entry |
| Producer | One script, `scripts/perf-record.sh <sizes\|web\|jfb\|blitz\|dvui> [--update]`. No number goes into `perf/` by hand |
| Conditions | Every file starts with the same `# key: value` header: commit (and "dirty"), date, machine, browser, build flavor, compiler versions, runs (section 4) |
| CI gate | `sizes` only: a new `scripts/ci.sh` step. A size over its budget fails. A size that differs from the record also fails ("stale record"), in both directions, as `tests/e2e/alloc_limits.txt` does for allocations |
| Not gated | All times (web, jfb, blitz, DVUI). Hole calls and allocations stay gated where they are today (e2e tests, `alloc_limits.txt`), not copied into `perf/` |
| jfb entry | The template app `examples/jsbench_tpl`, release host (`release-ops`), `--opt=speed`. The L3 `examples/jsbench/app.roc` runs locally as a second column, not as an entry |
| jfb run | Local only, at a pinned jfb commit, headless Chrome, each benchmark group in its own capped scope (section 6.3). Submission upstream is the user's decision (Q1) |
| Comparison with roc-signals | jfb keyed CPU and memory groups, plus shipped bytes, on one machine in one session (section 8) |

## 2. What exists today

| Number | Where and how | Stored? | Gated? |
|---|---|---|---|
| Release wasm sizes (`--opt=size`) | By hand: `roc build` and `stat`, written into doc tables [source: `docs/BOINK_WRITES.md:480-485`; `docs/BOINK_CONSOLIDATE.md` 11.4] | Only in prose and tables of docs | No. The CONSOLIDATE gate word "sizes" is "against the commit before" [source: `docs/BOINK_CONSOLIDATE.md:200`], checked by the agent of each step |
| Byte identity of two builds | `scripts/media-size.sh` (`cmp` of release wasm, for one feature) [source: `scripts/media-size.sh:1-13`] | No | Only in that script |
| `scripts/release.sh` | Bundles packages; it measures no size [source: `scripts/release.sh:1-30`] | No | No |
| `runtime.js` size | 83,219 B raw [measured] | No | No |
| Hole calls | e2e tests (for example `tests/e2e/jsbench_test.roc:74-75`), `scripts/boink-ops-diff.sh`, `scripts/l3-sets.sh` | In the tests | Yes |
| Allocation calls and bytes per update | `tests/e2e/alloc_limits.txt` (96 lines), `tests/blitz/alloc_limits.txt` (69 lines); "change a limit only in a commit that says why" [source: `tests/e2e/alloc_limits.txt:1-10`] | Yes | Yes |
| Web times | `zig build bench` = `scripts/bench.sh` + `scripts/bench.mjs`: 9 jfb operations on the block host, median of 10, "script" and "total" in page `performance.now()` [source: `build.zig`, step `bench`; `scripts/bench.mjs:1-30`] | Printed; one run, against Joy, copied into `docs/BOINK_SIGNALS.md:797-815` (2026-10-12) | No |
| Flavor of the web bench | The default build: the check host, with `?nocheck` [source: `build.zig:33`; `scripts/bench.sh:24`; `platforms/web/www/index.html:19`]. Not the release host that users ship | - | - |
| Desktop times | `tests/blitz/perf/run.sh` (resolve median and p90 per shape and size), `biglist.sh` (wheel: event, resolve, paint), `q5.sh` (`[time]` per step, `frame_bench`); `scripts/blitz.sh perf` [source: `tests/blitz/perf/run.sh:1-17`; `biglist.sh:1-6`; `q5.sh:1-9`; `scripts/blitz.sh:2038`] | Numbers in prose: `docs/gpu/PERF-PASS.md:27-37`, `docs/gpu/blitz-design.md:1820`, `:3390` | Only behaviour tests next to them |
| DVUI | Idle CPU under 2 % in the window tests [source: `tests/dvui/window/run.sh:10`] | No | Yes (idle CPU only) |
| Desktop host size | `libhost.a` bytes printed by `scripts/package-blitz.sh:447-449` | No | No |

What is missing: a stored size record, a size gate in CI, conditions next to any number, a run against another framework with a common driver, and memory numbers.

## 3. The record (`perf/`)

| File | Content | Gated |
|---|---|---|
| `perf/sizes.tsv` | Header (section 4), then `<key>\t<bytes>\t<budget>` lines | Yes |
| `perf/runs/<date>-<kind>-<commit7>.tsv` | Header, then `<case>\t<metric>\t<value>\t<unit>` lines. `<kind>`: `web`, `jfb`, `blitz`, `dvui` | No |
| `perf/jfb/boink-keyed/` | The jfb entry (section 6.2); `dist/` is built, and ignored by the existing `dist/` line of `.gitignore` | - |

Keys of `perf/sizes.tsv`:

| Key | Measure | Why |
|---|---|---|
| `web/size/<app>.wasm` for counter, jsbench, todomvc, stress, shared, outer_tpl, widgets | Raw bytes, release flavor, `--opt=size` | The CONSOLIDATE gate word "sizes" [source: `docs/BOINK_CONSOLIDATE.md:200`] |
| `web/size/jsbench_tpl.wasm`, `web/size/todomvc_tpl.wasm` | The same | The template apps, the user's tool for apps |
| `web/speed/jsbench_tpl.wasm` | Raw bytes, release, `--opt=speed` | The jfb entry |
| `web/size/parts_tpl.wasm` | Raw bytes, release, `--opt=size`; budget `-` (recorded, not gated; `NOBUDGET` in `scripts/perf-record.sh`) | The components app: the cost of the component interface (docs/BOINK_TASK_WRITES.md "AW6.3a result") |
| `web/size/slots_nested_tpl.wasm` | As `parts_tpl` | Component children: content in component parents, forwarded through two components, with a component use in the content (docs/BOINK_WRITES.md "Slot mark") |
| `web/runtime.js.raw`, `web/runtime.js.br` | Raw, and Brotli quality 11 through Node's `zlib`, of the runtime.js a release ships: without its comments (`scripts/strip-js-comments.mjs`, BOINK_CONSOLIDATE SJ1) | The script every app loads. Gzip is printed, not stored: Node's gzip output depends on its zlib build [source: RS `scripts/src/Sizes.roc:6-13`] |

The gate:

| Case | Result |
|---|---|
| measured = recorded, and recorded <= budget | Pass |
| measured > budget | FAIL "over budget". `--update` refuses to write it; raise the budget by hand in a commit that says why |
| measured != recorded, under budget | FAIL "stale record: run `scripts/perf-record.sh sizes --update`, say why in the commit" |
| A key with no line, or a line with no app | FAIL |

Exact equality (tolerance 0): a release build with one compiler and one tree is byte-identical, which `scripts/media-size.sh` already depends on [source: `scripts/media-size.sh:1-10`]. The compiler is pinned (`.roc-version`: `nightly-2026-11-30-67e986d`). A nightly change updates the record in its own commit, as for `alloc_limits.txt`. Budget at creation: recorded + 1 % rounded up to 64 B (Q2). A step with its own budget in its CONSOLIDATE row sets the line's budget to recorded + that budget in the same commit.

## 4. Conditions header

| Key | Source |
|---|---|
| `commit` | `git rev-parse --short HEAD`, plus `dirty` when `git status --porcelain` is not empty. `jfb` and `web` runs refuse a dirty tree without `--allow-dirty` |
| `date` | UTC, ISO 8601 |
| `machine` | CPU model and cores (`lscpu`), RAM (`/proc/meminfo`), kernel (`uname -r`), CPU governor, load average at start |
| `browser` | Name and `--version` of the binary used; `headless` or `headed` |
| `driver` | `bench.mjs` or `js-framework-benchmark@<commit>`, runs, warmup, CPU throttle per group |
| `flavor` | Platform flavor (`release-ops`, `release`, check) and `--opt` |
| `tools` | `.roc-version`, `tools/zig/zig version`, `node --version`, boink version |
| `frameworks` | `jfb` runs only: the frameworks of the run in table order, each with its version when the result files give one |

## 5. Web times (`perf-record.sh web`)

| Change to `scripts/bench.mjs` | Reason |
|---|---|
| Two columns: Boink L3 release, Boink template release (`release-ops`) | Today it measures the check host [source: `build.zig:33`] |
| Selectors as jfb's (`td:nth-of-type(2)>a`, `td:nth-of-type(3)>a>span`) in place of `a.lbl`, `a.remove` [source: `scripts/bench.mjs:24`, `:26`] | The entry drops those classes (6.2) |
| Output: a `perf/runs/*-web-*.tsv` file with the header, and the table on stdout | One record |

It stays a quick local check (about 1 minute [inferred]). It does not replace jfb: it times only the click in the page, not the paint in the Chrome timeline.

## 6. js-framework-benchmark

### 6.1 What an entry needs (pinned: krausest/js-framework-benchmark `0f4e789`, 2026-11-22)

| Rule [source: jfb `README.md` 4.1 to 4.4 at `0f4e789`] | `examples/jsbench_tpl` today |
|---|---|
| `frameworks/keyed/<name>/` with `package.json` (`js-framework-benchmark`: `frameworkVersion`, `frameworkHomeURL`, `repoURL`, `language`), `package-lock.json`, `npm install` and `npm run build-prod` | Missing. RS's adapter is a model: `build-prod` only checks that `dist/` exists [source: RS `benchmarks/js-framework-benchmark/roc-signals-keyed/package.json`, `README.md`] |
| `index.html` with `/css/currentStyle.css` | Missing (the app is served by `platforms/web/www/serve.mjs` with the default page) |
| Button ids `run`, `runlots`, `add`, `update`, `clear`, `swaprows`; table classes; preload icon | Yes [source: `examples/jsbench_tpl/Bench.boink:84-117`] |
| HTML identical to vanillajs, with `aria-hidden` (issue #634). Vanillajs row: `<a>` and `<span class='glyphicon glyphicon-remove'>` with no other class [source: jfb `frameworks/keyed/vanillajs/src/Main.js:8-9`] | No: `<a class="lbl">`, `<a class="remove">`, `<span class="remove glyphicon ...">` [source: `Bench.boink:110-111`]. `isKeyed` checks only tags and contained classes [source: jfb `webdriver-ts/src/isKeyed.ts` `checkTRcorrect`], so it passes, but a reviewer applies #634. Also to check: the `class` attribute of an unselected `<tr>` (`class:danger`, `:108`) |
| ids start at 1 and grow until reload | Yes (`next_id: 1`) [source: `examples/jsbench_tpl/app.roc`] |
| Selection kept once in the state (else note #800) | Yes (`selected : Str`) |
| No explicit event delegation in app code (#801); no rAF tricks (#796) | Yes: delegation is in the framework (`runtime.js:1924`), rAF only for frame subscriptions (`runtime.js:1091`) |
| Keyed: `npm run isKeyed` passes | Not run yet; the list is keyed by `row.id` |
| Idiomatic code, not over-optimized | The template is the documented way to write a Boink app |

Operations and counts are those of jfb (`webdriver-ts/src/benchmarksCommon.ts`): 01 to 09 CPU with 3 to 5 warmup runs and CPU throttle 4x on 03, 04, 05, 09 and 2x on 06; 2x memory groups; startup and size groups.

### 6.2 The entry (`perf/jfb/boink-keyed/`)

| File | Content |
|---|---|
| `package.json` | `frameworkVersion`: the boink version; `language`: `WebAssembly`; `build-prod`: `test -f dist/app.wasm` |
| `package-lock.json` | No dependencies; must exist, or the jfb server skips the directory [source: RS adapter `README.md`] |
| `index.html` | `currentStyle.css`, `<div id="app">`, a module script that calls `mount({ wasm: './dist/app.wasm', root, check: false })` from `./dist/runtime.js` [source: `platforms/web/www/runtime.js:228`] |
| `dist/` (built, ignored) | `app.wasm` (release-ops, `--opt=speed`), `runtime.js`. No `.gz` files (jfb rule) |

App changes, in both jsbench apps (they share DOM and seed): drop `lbl` and `remove`; no `class` attribute on an unselected row if the engine writes `class=""`. `tests/e2e/jsbench_test.roc:21-67` and `scripts/bench.mjs` move to the jfb selectors. Hole and allocation counts must not change (the classes are static text).

### 6.3 Running it here, under the machine rules

| Stage | Command shape (all under `flock .tmp/heavy.lock systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 600`) |
|---|---|
| Fetch | `git clone` jfb into `.tmp/jfb/`, `git checkout 0f4e789`; `npm ci`, `npm run install-server`, `npm ci` and `npm run compile` in `webdriver-ts`. No global install |
| Entries | Copy `perf/jfb/boink-keyed` (built) and a local-only `boink-l3-keyed` into `frameworks/keyed/`. `vanillajs` is the baseline; RS's adapter when it builds (8, Q4) |
| Server | `npm start` (port 8080) as a background job with its own `timeout`, killed at the end |
| Check | `npm run isKeyed -- keyed/boink` must print no `ERROR`; else stop |
| Bench | One invocation per group, so each stays under 600 s: `npm run bench -- --headless --chromeBinary /usr/bin/google-chrome --framework keyed/boink keyed/boink-l3 keyed/vanillajs --benchmark 01_` (then `02_` to `09_`, memory `2`, startup and size `3`). Chrome runs inside the scope, so the 16 G cap covers it |
| Record | Read `webdriver-ts/results/*.json` (min, max, median, mean, values); write `perf/runs/<date>-jfb-<commit7>.tsv` with the header and the jfb commit |

TMPDIR is `.tmp/tmp`; npm's cache goes to `.tmp/npm` (`npm_config_cache`). A group that dies at its cap or timeout is recorded as a finding, not retried with a higher cap. Headless is a known difference from official runs (they keep a visible window [source: jfb `README.md` 2.4]); it is in the header.

### 6.4 As built (JB1, 2026-12-05)

| Design (6.1 to 6.3) | As built | Reason |
|---|---|---|
| `scripts/perf-record.sh jfb` | `scripts/jfb.sh` (`fetch`, `browser`, `build`, `check`, `ci`, `bench`, `table`); `perf-record.sh jfb` names it | `perf-record.sh` caps each of its builds itself; a jfb run is one job that its caller caps, with all slots held |
| The apps drop `lbl` and `remove` (6.2, BM3) | Not done: the apps are as they were | `isKeyed` at the pin passes with the classes. Rule #634 matters for a submission only (Q1: no submission) |
| `npm ci` at the jfb root, `npm run install-server`, `npm start`, `npm run isKeyed`, `npm run bench` | `npm ci --ignore-scripts` in `server/` and `webdriver-ts/`, `tsc`, then `node --import tsx index.ts` and `node dist/isKeyed.js`, `node dist/benchmarkRunner.js` | The root package is only `cross-env` and lint tools. `--ignore-scripts` stops the downloads of chromedriver and browsers |
| A full clone | A sparse, blobless clone with `frameworks/keyed/vanillajs` only | 56 MB of sources in place of every framework |
| Server on port 8080 | A free port from `scripts/free-port.sh 1 auto` (`PORT`, which the server and the runner of the pin read) | No clash with another run or another server |
| `--chromeBinary /usr/bin/google-chrome` | The headless shell of `tools/ms-playwright` for the ci step; for a recorded run the Chromium that the harness pins (`scripts/jfb.sh browser`, into `.tmp/jfb/browsers`) | The headless shell has no `performance.measureUserAgentSpecificMemory`, so the memory group fails on it. The user's Chrome is not used |
| CPU throttle 4x and 2x (6.1) | None | The pin has no throttle; it repeats the operation (`03_update10th1k_x16`, `08_create1k-after1k_x2`, `09_clear1k_x8`) |
| Startup group | Not run | The Lighthouse runner of the pin takes the fixed port 9999 |
| Entries `boink-l3-keyed`, RS's adapter | Not made | Out of the JB1 row |
| Frameworks: boink, boink-l3, vanillajs | `--frameworks LIST` of `bench` and `table`; default boink, vanillajs, elm, leptos, solid, react-hooks, the last four from the harness's own entries (`scripts/jfb.sh frameworks`) | User decision 2026-12-05 |
| - | The elm entry's `build-prod` calls `elm-tooling`, which its package.json does not have: `frameworks` installs `elm-tooling@1.15.1` into `.tmp/jfb/tools` | The entry is not changed |
| Headless by the runner's `--headless` | Also a wrapper around the browser (`.tmp/jfb/headless-chrome`): `--headless=new` first, and no `DISPLAY`, `WAYLAND_DISPLAY`, `DBUS_SESSION_BUS_ADDRESS`, `XAUTHORITY`, `SSH_AUTH_SOCK` | No window, whatever the harness passes |
| A dirty tree: `--allow-dirty` for `jfb` and `web` | `bench --allow-dirty`; `table` refuses result files of a commit that is not HEAD | The same rule |
| - | The wrapper adds `SpareRendererForSitePerProcess` to the harness's `--disable-features` | With a spare renderer, a trace held the page load and the warmup clicks from before its start, and the harness stopped the benchmark ("at most one mousedown event is expected": `07_create10k` for all six frameworks, 2026-12-06). With the feature disabled, 45 of 45 probe runs passed |
| - | A full Chrome needs a `TMPDIR` of 62 characters or less | Its `SingletonSocket` is under `TMPDIR`, and a socket path has 107 characters at most; `jfb.sh` stops with a message |
| The table in README.md | Two tables (JB2, 2026-12-06). README.md, between the `jfb-table` marks: for each framework the geometric mean of the CPU times, the slowdown, the geometric mean of the memory results, and the compressed page size. `perf/jfb/README.md`, between the `jfb-full-table` marks: each row, the means, and the conditions; that file also has the commands and the steps to record a run. `table --readme` writes the two | User decision 2026-12-06: a short section in README.md |
| - | `scripts/jfb-table.mjs` makes the tables from the text of the run file, and `table --from FILE` reads a run file of `perf/runs/` in place of the result files. The header line `# frameworks:` gives the columns and the versions | The result files of a run are in the cache only. The run file is the record |
| - | The script computes each mean and slowdown again from the rows as the full table prints them, and stops when one is not in the rounding tolerance | The short table cannot disagree with the full table |

## 7. Desktop and DVUI (`perf-record.sh blitz|dvui`)

| Host | Record | From |
|---|---|---|
| Desktop (Blitz) | Resolve median, p90 per shape, size, kind | `tests/blitz/perf/run.sh` `[perf]` lines |
| Desktop | Wheel step event, resolve, paint: median, p90, max at 100k culled, 10k and 1k mounted | `tests/blitz/perf/biglist.sh` `[bench]` lines |
| Desktop | Per step Roc+engine, op apply, resolve, paint, AccessKit at 10k rows; `frame_bench` medians | `tests/blitz/perf/q5.sh` |
| Desktop | Peak RSS of each app run (`/usr/bin/time -f %M`), new | the same runs |
| Desktop | Stripped `libhost.a` bytes | `scripts/package-blitz.sh:447-449` |
| DVUI | Idle CPU per window script; peak RSS per script, new | `tests/dvui/window/run.sh` (needs a display; skipped without one) |
| DVUI | Prebuilt host bytes | `zig build dvui-release` output |

All recorded, none gated in BM0 to BM5: the Rust and window builds take minutes and the times move with the load (`docs/gpu/blitz-design.md:3390` gives "load 5-6"). Frame time per step for DVUI does not exist yet; it is out of scope (Q5).

## 8. Comparison with roc-signals (`.tmp/roc-signals` at `57a4137`)

| What RS records | Where |
|---|---|
| Brotli 11 sizes of platform JS, gated with a tolerance of 16 B in both directions | RS `scripts/src/runtime-sizes.tsv`, `scripts/src/Sizes.roc:16`, `:50-56` |
| Example wasm sizes: reported by the site build, not stored | RS `scripts/site.roc:83` |
| jfb adapter, DOM checks only, no times | RS `benchmarks/js-framework-benchmark/roc-signals-keyed/README.md` |

Fair common subset:

| Measure | Boink | RS | Fair because |
|---|---|---|---|
| jfb 01 to 09 (CPU), 2x (memory) | `boink-keyed` | `roc-signals-keyed` | Same driver, jfb commit, Chrome, machine, session; both `--opt=speed`, both release |
| Shipped bytes: runtime JS (Brotli 11) + entry wasm (raw, Brotli 11) | `perf/sizes.tsv` + entry `dist/` | Their `dist/` | Same compressor (Node `zlib`); jfb group 3x adds total byte weight |
| Not compared | Hole calls, allocations | - | RS has no such counter |

## 9. Alternatives rejected

| Alternative | Reason |
|---|---|
| L3 `jsbench.roc` as the entry | The user chose templates as the tool for apps (`docs/BOINK_COMPARISONS.md` 2.9, row 2); the template build is also smaller (76,599 against 89,358 B before W7 [source: `docs/BOINK_CONSOLIDATE.md:860` W7 note]) |
| The check host with `?nocheck` (today's bench) | Not what users ship; the release host has no debug check |
| Only `bench.mjs` | No other framework uses it; it misses paint, which jfb counts |
| Gate times in CI | Noise of 0.5 ms and more, and whole-run shifts from the machine [source: `docs/BOINK_SIGNALS.md` 7.3 findings] |
| Copy hole calls and allocations into `perf/` | They are gated next to their scenarios; two copies would drift |
| A size tolerance, as RS | Builds are byte-identical for one compiler; a tolerance hides small growth |
| Gate gzip | Node's gzip differs by zlib build [source: RS `Sizes.roc:9-13`] |
| Run the whole jfb suite in one call | Exceeds the 600 s cap of a job [inferred: 9 CPU groups of 15 to 25 runs for 3 or more frameworks] |
| Size tables only in docs | Hand-made, stale, no conditions |

## 10. Steps

| Step | Work | Files | Owner | Gate | Depends on |
|---|---|---|---|---|---|
| BM0 | `scripts/perf-record.sh sizes [--update]`; `perf/sizes.tsv` with the header and the keys of 3; budgets (Q2) | `scripts/perf-record.sh`, `perf/sizes.tsv` | desktop session | Runs within 300 s [inferred, measure in BM0]; mutants: one byte added to `runtime.js` gives "stale"; a budget lowered under the size gives "over budget"; a removed line fails; `--update` then passes | - |
| BM1 | `ci.sh` step `sizes` after `release`; CONSOLIDATE gate word "sizes" points to the script | `scripts/ci.sh` | desktop session | `ci.sh --only sizes` green; the BM0 mutants fail it | BM0 |
| BM2 | Run file format and header (4) in the script; `bench.mjs` gets the release columns, jfb selectors, TSV output; `perf-record.sh web` | `scripts/bench.mjs`, `scripts/bench.sh`, `scripts/perf-record.sh`, `perf/runs/` | desktop session | One `web` run file committed; the 9 operations pass their row checks | BM0 |
| BM3 | jfb entry: drop `lbl`/`remove`, unselected-row `class` check, `perf/jfb/boink-keyed/`, its build in the script | `examples/jsbench_tpl/Bench.boink`, `examples/jsbench.roc`, `tests/e2e/jsbench_test.roc`, `perf/jfb/` | desktop session | web (jsbench_test with the same `JSBENCH_*` call counts); allocs unchanged; sizes record updated with the reason | BM2 |
| BM4 | First local jfb run (6.3): `isKeyed`, CPU, memory, startup and size groups for boink, boink-l3, vanillajs, and RS when it builds | `perf/runs/`, `scripts/perf-record.sh` | desktop session | `isKeyed` with no `ERROR`; every group finishes under its cap; the run file with its conditions committed | BM3 |
| BM5 | `perf-record.sh blitz` and `dvui` around the existing perf scripts, plus peak RSS and host bytes | `scripts/perf-record.sh`, `perf/runs/` | desktop session | One run file each committed; existing perf scripts unchanged in output | BM2 |
| BM6 | Docs: `docs/BOINK_SIGNALS.md` 7.3 and `docs/BOINK_COMPARISONS.md` 2.7 point to `perf/`; CHANGELOG | docs | desktop session | Links and line numbers checked | BM4 |

No step touches `zig/boink` or `hostlib/engine`. `Bench.boink` is an example; its compiled output changes only in static class text.

## 11. Open questions for the user

| # | Question | Default |
|---|---|---|
| Q1 | Submit `boink-keyed` to krausest/js-framework-benchmark? | No. Local runs only. **User decision (2026-11-26): do not submit anything to krausest/js-framework-benchmark** |
| Q2 | Budget at creation of `perf/sizes.tsv` | Recorded + 1 %, rounded up to 64 B; a step's CONSOLIDATE budget replaces it for that step |
| Q3 | Headless or headed jfb runs | Headless (no display needed, works under the scope); recorded in the header |
| Q4 | RS's adapter needs its `blueprint jfb` build. Spend time to build it here? | One bounded attempt in BM4 (one capped job); if it fails, compare with vanillajs only and say so |
| Q5 | DVUI frame times (no tool today) | Out of scope; idle CPU and peak RSS only |
| Q6 | Gate the desktop and DVUI host bytes too | No: recorded only, as their builds are long; revisit when they are in CI |

## 12. For BOINK_CONSOLIDATE.md

Rows for 6.2 (after the E1 row):

```
| BM0 | Size record: `scripts/perf-record.sh sizes [--update]`, `perf/sizes.tsv` (web release wasm of the "sizes" apps, jsbench_tpl and todomvc_tpl at `--opt=size`, jsbench_tpl at `--opt=speed`, runtime.js raw and Brotli 11), with the conditions header (`docs/BOINK_BENCHMARKS.md` 3, 4) | `scripts/perf-record.sh`, `perf/sizes.tsv` | Runs within 300 s; mutants: stale record, over budget, missing line fail; `--update` passes | - |
| BM1 | `scripts/ci.sh` step `sizes`; the gate word "sizes" means `perf-record.sh sizes` | `scripts/ci.sh` | `ci.sh --only sizes` green; BM0 mutants fail it | BM0 |
| BM2 | Run files `perf/runs/` with conditions; `scripts/bench.mjs`: release L3 and template columns, jfb selectors, TSV output | `scripts/bench.mjs`, `bench.sh`, `perf-record.sh` | One web run file committed | BM0 |
| BM3 | jfb entry `perf/jfb/boink-keyed/` (template jsbench, release-ops, `--opt=speed`); jsbench apps drop `lbl`/`remove` (jfb #634) | `examples/jsbench_tpl/`, `examples/jsbench.roc`, `tests/e2e/jsbench_test.roc`, `perf/jfb/` | web; allocs unchanged; sizes updated with reason | BM2 |
| BM4 | First local jfb run at jfb `0f4e789`, capped per group (`docs/BOINK_BENCHMARKS.md` 6.3); no upstream submission | `perf/runs/` | `isKeyed` clean; every group under its cap; run file committed | BM3 |
| BM5 | Desktop and DVUI run files (existing perf scripts, peak RSS, host bytes) | `perf-record.sh`, `perf/runs/` | One run file each | BM2 |
| BM6 | Docs point to `perf/`; CHANGELOG | docs | Links checked | BM4 |
```

Row for 6.1:

```
| any (BM0, BM1 early) | BM0 to BM6 | desktop | No held file. BM0 and BM1 before K1, so the "sizes" gates of K1, H1 and later steps use the record. BM3 to BM4 any time after BM2 |
```
