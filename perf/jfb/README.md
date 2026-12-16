# js-framework-benchmark: the Boink entry and the results

`boink-keyed/` (`perf/jfb/boink-keyed/`) is a keyed entry for [js-framework-benchmark](https://github.com/krausest/js-framework-benchmark) (jfb). The entry is the template app `examples/jsbench_tpl`, as a release build at `--opt=speed` with the release `runtime.js`. The jfb harness is not in the repository: `scripts/jfb.sh` fetches it at the pinned commit `0f4e789` into `.tmp/jfb/`. Every run is local. The entry is not sent to the jfb repository.

All paths in this file are from the root of the repository.

## Results

The full table gives the median of the runs of the harness (15 for each CPU benchmark, 25 for the row selection). A smaller number is better. The slowdown is the geometric mean of a framework divided by the geometric mean of the fastest time of each benchmark in the table, as in the result table of jfb; 1.00 is a framework that is the fastest in each benchmark. The compressed page size is the transfer size that the harness measures for all the files of the page. These runs are different from the official jfb runs: the browser is headless, and the startup group is not run. Compare the numbers of one table only with each other. `docs/DEVELOPING.md` has the short table: the means, the slowdown and the compressed page size of this table. `scripts/jfb-table.mjs` stops when a mean does not agree with the rows of this table, and the ci step `jfb` fails when one of the two tables is not the table of the newest run file.

<!-- jfb-full-table:begin -->
The run of 2026-12-06 at commit 1d1ae377:

| Benchmark | boink (commit 1d1ae37) | vanillajs | elm 0.19.1-6 | leptos 0.7.0 | solid 1.9.3 | react-hooks 19.2.0 |
|---|---:|---:|---:|---:|---:|---:|
| Create 1,000 rows (ms) | 59.9 | 47.7 | 64.9 | 49.4 | 51.5 | 60.1 |
| Replace all 1,000 rows (ms) | 53.6 | 54.7 | 74.8 | 54.4 | 59.7 | 71.2 |
| Update each 10th row of 1,000 (16 times) (ms) | 36.9 | 29.2 | 51.6 | 33.7 | 32.5 | 40.9 |
| Select a row (ms) | 7.6 | 6.4 | 10.7 | 7.5 | 7.7 | 10.7 |
| Swap 2 rows of 1,000 (ms) | 38.3 | 33.2 | 43.6 | 36.7 | 38.7 | 174.9 |
| Remove a row (ms) | 28.9 | 26.3 | 33.1 | 27.6 | 29.4 | 30.8 |
| Create 10,000 rows (ms) | 544.5 | 415.9 | 574.2 | 502.5 | 449.9 | 600.9 |
| Append 1,000 rows to 1,000 (ms) | 56.7 | 58.2 | 71.3 | 51.9 | 59.6 | 56.8 |
| Clear 1,000 rows (8 times) (ms) | 30.8 | 17.5 | 25.2 | 32.5 | 24.5 | 37.5 |
| Geometric mean of the 9 times above (ms) | 46.1 | 38.4 | 54.1 | 43.7 | 43.6 | 61.7 |
| Slowdown: that mean against the mean of the fastest time of each benchmark | 1.22 | 1.02 | 1.43 | 1.16 | 1.15 | 1.63 |
| Memory after the page load (MB) | 2.02 | 0.58 | 0.70 | 1.79 | 0.60 | 1.20 |
| Memory with 1,000 rows (MB) | 4.15 | 1.87 | 3.64 | 5.41 | 2.68 | 4.41 |
| Memory after 5 cycles of create and clear (MB) | 4.24 | 0.66 | 0.95 | 4.58 | 0.79 | 1.98 |
| Geometric mean of the 3 memory results above (MB) | 3.29 | 0.90 | 1.34 | 3.54 | 1.08 | 2.19 |
| Page size, not compressed (kB) | 186.0 | 11.3 | 31.7 | 189.6 | 11.5 | 190.3 |
| Page size, compressed (kB) | 57.8 | 2.5 | 10.4 | 48.8 | 4.5 | 51.4 |
| First paint (ms) | 263.1 | 79.0 | 100.2 | 358.2 | 82.2 | 330.4 |

| Condition | Value |
|---|---|
| Date | 2026-12-06 |
| Commit | 1d1ae377 |
| Machine | AMD Ryzen AI 9 HX 370 w/ Radeon 890M (x64), 24 threads, 91 GiB, Ubuntu 26.04.1 LTS, Linux 7.0.0-44-generic, governor powersave |
| Browser | Google Chrome for Testing 149.0.7827.55, headless, feature SpareRendererForSitePerProcess disabled |
| Harness | krausest/js-framework-benchmark at 0f4e789, its Puppeteer runner, 15 runs for each time (25 for the row selection), the median |
| Boink entry | examples/jsbench_tpl, release build, --opt=speed, roc nightly-2026-11-30-67e986d |
| Boink files | app.wasm 112,390 B (39,071 B with Brotli), runtime.js 77,681 B (19,711 B with Brotli) |
| Load | one session; each run held all 6 job slots of the machine (scripts/job.sh --slots heavy=4,medium=2) |
<!-- jfb-full-table:end -->

The row "Update each 10th row of 1,000" is the statement `rows = rows.map_with_index(...)` in `examples/jsbench_tpl/Bench.boink`: the engine refreshes the label hole of the 100 changed rows (100 hole calls, no keys call, `tests/e2e/jsbench_test.roc`). A write of the whole list (`model = update_10th(model)`) calls 3 holes of each of the 1,000 rows and the keys hole: 3,002 hole calls and 1,000 keys calls.

## Entry and commands

| File of the entry | Content |
|---|---|
| `package.json` | The `js-framework-benchmark` fields (`frameworkVersion` is the boink version) and `build-prod`, which checks that `dist/` is built |
| `package-lock.json` | No dependencies. The harness does not list an entry that has no lock file |
| `index.html` | The style sheet of jfb, and a module script that mounts `dist/app.wasm` with `dist/runtime.js` |
| `dist/` (built, not in git) | `app.wasm` and `runtime.js` |

| Command | Result |
|---|---|
| `scripts/jfb.sh fetch` | The harness at the pinned commit, with its dependencies, in `.tmp/jfb/src`, and its entries of the frameworks below. It needs the network one time |
| `scripts/jfb.sh frameworks [NAME...]` | `npm ci` and `npm run build-prod` in the harness's entry of each `NAME` (default: `elm`, `leptos`, `solid`, `react-hooks`). Give one `NAME` to a call, so that each build is one capped job |
| `scripts/jfb.sh build` | `dist/` of the entry |
| `scripts/jfb.sh check` | The entry in the harness, in a headless browser: `isKeyed` of jfb (the HTML of a row, and keyed behavior for create, remove and swap), then the smoke run of jfb (each benchmark one time, no result files) |
| `scripts/jfb.sh ci` | `table --check --from` the newest run file of `perf/runs/`, then `fetch`, `build` and `check` with the headless shell of `tools/ms-playwright`. This is the ci step `jfb` |
| `scripts/jfb.sh browser` | The Chromium that the harness pins, in `.tmp/jfb/browsers` (about 400 MB). `bench` uses it when it is there |
| `scripts/jfb.sh bench [--frameworks LIST] ID...` | The benchmarks whose id contains an `ID`, for each framework of the list. The result files stay in `.tmp/jfb/src/webdriver-ts/results` |
| `scripts/jfb.sh table [--frameworks LIST] [--readme\|--check] [--from FILE]` | The table of the result files, and `perf/runs/<date>-jfb-<commit>.tsv` with the conditions of the run. `--readme` also writes the short table into `docs/DEVELOPING.md` and the full table into this file. `--from FILE` makes the tables from the run file `FILE` of `perf/runs/`, not from the result files: it needs no harness and writes no run file. `--check` writes nothing into the two files: it fails when a table there is not the table of the run |

`LIST` is names of `frameworks/keyed/` in the harness, with commas between them (`--frameworks boink,vanillajs`). The default list:

| Name | Framework | Entry |
|---|---|---|
| `boink` | Boink | `perf/jfb/boink-keyed/` |
| `vanillajs` | No framework: the baseline of jfb | The harness's own entry at the pinned commit, as each entry below |
| `elm` | Elm | Built by `frameworks` |
| `leptos` | Leptos | The harness has its built files; `build-prod` builds nothing |
| `solid` | SolidJS | Built by `frameworks` |
| `react-hooks` | React | Built by `frameworks` |

The harness server listens on a free port that `scripts/free-port.sh` finds (20000 to 29899), as the browser steps of `scripts/ci.sh` do. It does not use 8080, the default port of jfb.

No run opens a window. The harness does not start the browser itself: it starts a wrapper that `scripts/jfb.sh` writes (`.tmp/jfb/headless-chrome`). The wrapper puts `--headless=new` first in the browser's arguments and removes `DISPLAY`, `WAYLAND_DISPLAY`, `DBUS_SESSION_BUS_ADDRESS`, `XAUTHORITY` and `SSH_AUTH_SOCK` from its environment.

The browser runs with the Chrome feature `SpareRendererForSitePerProcess` disabled. With a spare renderer, the trace of a run can contain the page load and the warmup clicks from before the start of the trace, and the harness then stops the benchmark. The wrapper adds the feature to the `--disable-features` list of the harness.

| Benchmark ids | Group | Browser |
|---|---|---|
| `01_` to `09_` | CPU: the time from the click to the end of the paint | The headless shell or a full Chrome |
| `21_`, `22_`, `25_` | Memory | A full Chrome only: the headless shell has no `performance.measureUserAgentSpecificMemory` |
| `40_` | Page size and first paint | The headless shell or a full Chrome |
| `30_` | Startup (Lighthouse) | Not run: its runner uses the fixed port 9999 |

A full Chrome makes a socket in `TMPDIR`, and the path of a socket has a maximum of 107 characters. Thus `TMPDIR` can have 62 characters at most: `.tmp/tmp` of a checkout whose path has 53 characters or less. `scripts/jfb.sh` stops with a message when `TMPDIR` is longer.

## Record a run

1. Commit the tree. `bench` refuses a tree with changes, and `table` refuses result files of a different commit.
2. Run `fetch`, `browser`, `build` and `frameworks NAME` for each name, each in a capped job (`scripts/job.sh heavy -- scripts/jfb.sh build`).
3. Run each group in a job that holds all the job slots, so that no other job of the machine runs at the same time: `scripts/job.sh --slots heavy=4,medium=2 --timeout 600 -- scripts/jfb.sh bench 01_`. Do this for each id from `01_` to `09_`, then for `21_ 22_ 25_`, then for `40_`. One CPU benchmark takes approximately 30 to 50 s for each framework. If a job comes near 600 s, divide the framework list (`--frameworks`) between two jobs: the result files of all jobs of one commit go into one table.
4. Run `scripts/jfb.sh table --readme`, and commit `docs/DEVELOPING.md`, `perf/jfb/README.md` and the new file in `perf/runs/`.
