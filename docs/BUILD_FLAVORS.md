# Build flavors of the platforms

The web platform has four flavor files (section 2.1); Blitz has one `main.roc` (section 2.2). Both take `main : App(Model)` (FL1, core's `App`) and read the app's optional fields `ops` and `keep` themselves, so `ops` and `keep` are no axes since FL1 F4. A flavor file is a platform's `main.roc` with a set of edits. Roc has no optional `requires`
(`docs/DEV-MODEL-KEEP.md`), so each real combination of the axes below is a file. This
document holds the flavor table, the duplication that the review of 2026-11-24 found, the
design that removes it, and the steps S1 to S8.

## 1. Axes

| Axis | Letter | Edit | Platforms |
|---|---|---|---|
| ops | O | Gone since FL1 F4: the platform reads `main.?ops`. Before it: requires `ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)`; `view_for_host` calls it in place of `Template.lower` (web) or `Template.lower_checked` (desktop). The second argument is the settle of an `{#await}` part: it lowers the part with `Template.settled_await` (web) or `Template.settled_await_checked` (desktop) and calls `settle_for!` (AW3) | web, desktop |
| gates | G | Gone since C3 (`docs/BOINK_CONSOLIDATE.md`; `boink flavor` gives `error.UnknownAxis`). It provided `roc_drop_diff` and its stub, with a host in `targets/gates/` | (none) |
| keep | K | Gone since FL1 F4: the check and dev flavors read `main.?keep`. Before it: requires `keep : Ctx.Keep(Model)`; the two keep stubs call it | (none) |
| dev | D | host in `targets/dev/`; web also exports `dev_specs` | web |
| release | R | release `law`, no debug, stat and keep exports, no keep functions (so `keep` is never read); host in `targets/release/`; `render_for_host` and `page_for_host` give `""` when `main.?ops` is `Ok` (no static render of a template app, so its `view` is not built) | web |
| nosets | N | the release host without the read and write sets (`targets/nosets-release/`), and `view` lowered at run time also for a template app (the baseline of `scripts/boink-ops-diff.sh`), test only | web |

Valid points. Web since FL1 F4: R excludes D; N needs R. Before F4: D needs O, R excludes K and D (before C3 also: G excludes O). Desktop (before F2 and F3): no
R (one prebuilt host links every app). So the file count is
the product of the real axes, and no file can go.

## 2. Flavor table

`boink flavor --list --platform=web|blitz` prints this table from `zig/boink/src/flavor.zig`.

### 2.1 Web (`platforms/web/`)

Since S2 and S3, zig build makes every web flavor below with flavor.zig, and
`scripts/roc-build-app.sh` picks the file with `boink flavor --pick`. Since S4,
`scripts/release.sh` makes the main.roc of its bundles with `boink flavor`. Since FL1 F4
the web has four rows: main.roc, release.roc, nosets-release.roc and dev.roc.
`scripts/migrate-app-main.py` moved the web apps to `main = App.{ ... }`.

A release has one web bundle, `roc-boink-web` (FL1 F6), for plain and template apps: the
release flavor at its root (so `roc build app.roc` is the production build), and the check
flavor (main.roc) and the dev flavor as whole platform directories in `check/` and `dev/`.
An app names one platform, a path or the URL, at every stage; boink picks the stage
(`zig/boink/src/stage.zig`) with `roc --replace-dep OLD NEW`:

| Command | Stage | Path platform (this repository) | URL platform (`roc-boink-web`) |
|---|---|---|---|
| `roc build` | release | the file the header names (`scripts/roc-build-app.sh release` replaces main.roc with release.roc) | the bundle root |
| `boink check`, `boink build --check` | check | main.roc beside the named file | `check/main.roc` |
| `boink dev`, a template app | dev | dev.roc beside the named file | `dev/main.roc` |
| `boink dev`, any other app | check | main.roc beside the named file | `check/main.roc` |

For a URL, OLD is the URL as the app writes it and NEW is in roc's package cache,
`${XDG_CACHE_HOME:-$HOME/.cache}/roc/packages/<hash>/`, where the hash is the bundle file's
name without `.tar.zst` and without the name before its last `-`; boink runs `roc deps`
first when that directory is missing. roc refuses an OLD that no dependency declares
("unused dependency replacement"), so a wrong URL cannot pass silently. A user's own
`--replace-dep` turns the pick off.
The table keeps the removed rows and the generators before S2, for the record.

| File | Axes | Made by (before S2) | Selected by (before S5; since S5 also `pick`) |
|---|---|---|---|
| main.roc | (none) | by hand | the app header |
| gates.roc (gone since C3) | G | build.zig `platformFlavor` | the app header (`platforms/web/gates.roc`) |
| release.roc | R | build.zig `platformFlavor` | `scripts/roc-build-app.sh` `release` |
| gates-release.roc (gone since C3) | G R | build.zig `platformFlavor` | `scripts/roc-build-app.sh` |
| nosets-release.roc | R N | build.zig `platformFlavorDir` | `scripts/roc-build-app.sh` `release-nosets` |
| ops.roc (gone since FL1 F4) | O | sed in `scripts/roc-build-app.sh`, each template app build | `scripts/roc-build-app.sh` (template app) |
| release-ops.roc (gone since FL1 F4) | O R | sed in `scripts/roc-build-app.sh` from release.roc | `scripts/roc-build-app.sh` |
| keep.roc (gone since FL1 F4) | K | build.zig `keepFlavor` | boink `keepPlan`; since S7 `scripts/roc-build-app.sh` only with its `keep` word (test only) |
| gates-keep.roc (gone since C3) | G K | build.zig `keepFlavor(platformFlavor(..))` | `scripts/roc-build-app.sh`, boink `keepPlan` |
| ops-keep.roc (gone since FL1 F4) | O K | sed in `scripts/roc-build-app.sh`, each template app build with `keep` | boink `keepPlan`; since S7 `scripts/roc-build-app.sh` only with its `keep` word (test only) |
| dev.roc | D (O D before FL1 F4) | build.zig `devPlatform` | `zig/boink/src/stage.zig` (`boink dev` of a template app; `zig/boink/src/dev.zig` before FL1 F6) |
| dev-keep.roc (gone since FL1 F4) | O D K | build.zig `keepFlavor(devPlatform)` | boink `keepPlan` swap |
| the release bundle `roc-boink-web`: root, `check/`, `dev/` (Roc enters a URL platform only through main.roc of its bundle, so the stages are directories; before FL1 F6 four bundles, `roc-boink-web`, `-check`, `-templates`, `-templates-check`, one flavor each) | R; (none); D | `scripts/release.sh` `platform()`, its own edits | the root: the app header; `check/` and `dev/`: boink (`stage.zig`) |

### 2.2 Desktop (`platforms/blitz/`)

Blitz has no flavors. `platforms/blitz/main.roc` is the one platform file, with `main : App(Model)` (core's `App`). An app writes `app [Model, main] { ... }` and `main = App.{ init!, view }`, and adds `ops` (a template app: boink generates the op list, and the app names it in the literal) and `keep` (the dev mode level 3 codec) when it has them: `main = App.{ init!, view, ops, keep }`. The platform reads the optional fields with `main.?ops`, `main.?keep` and `main.?dev`, and the compiler drops the code for a field that is not given.

Dev mode (level 1 state, overlay and quit file; level 2 markup swap through `dev-specs`; level 3 kept model) is in the one host (`host/src/devimpl.rs`) behind a table of function pointers in `host/src/dev.rs`. Only the exported `roc_dev` (the hosted `Host.dev!`) fills the table, and the platform calls `Host.dev!` only when `main` has the field `dev`. `boink dev` (and `BOINK_DEV=1 scripts/blitz.sh build`, `BOINK_DEV=1 bin/boink-build` in the SDK) writes `dev: {}` into the `App.{ ... }` literal of the staged copy (`.boink/<app>/`), and a generated `keep` when the app gives none. A record update `App.{ ..main, dev: {} }` is refused by roc for a nominal type, so boink edits the literal; if `main` is not an `App.{ ... }` literal, boink says so and the build has no dev mode.

A production build never names `roc_dev`, so the linker (`--gc-sections`) drops all of dev mode, and `keep` is read only under `main.?dev`, so production drops `keep` and its JSON codec too (todos with `keep` is byte-identical in size to todos without). `BOINK_DEV_STATE` does nothing in a production executable. The state file `.boink/<app>.keep` says `on main` for a Blitz dev build. `scripts/package-blitz.sh smoke` checks this (`dev_free`: no `devimpl`, `dev_swap` or `roc_dev` symbol and no `dev: ` text in the production counter, todos and todomvc_tpl; stripped sizes within `tests/blitz/release-sizes.txt`; todos equal to todos without `keep`). The SDK ships one host. `scripts/migrate-app-main.py` rewrites an old header `app [Model, init!, view(, ops)(, keep)]` to this form.

| File | Use |
|---|---|
| main.roc | the platform, for every app and build |
| edits_mutant.roc | test mutant (`scripts/blitz.sh`, own python), edits test only |

## 3. Duplication found (review of 2026-11-24)

| # | What | Where (count) | Needless? |
|---|---|---|---|
| 1 | keep edit (`keep` in `requires`, the 2 stubs) | build.zig, roc-build-app.sh (sed), blitz.sh (python) (3) | Yes. Per platform only the place in `requires` differs |
| 2 | ops edit (`ops` in `requires`, `view_for_host = ops(ctx_for, settle)`; the settle argument since AW3) | roc-build-app.sh, build.zig, blitz.sh (3) | Yes. Per platform: `Template.lower` against `Template.lower_checked` |
| 3 | release strip (law, debug exports, keep provides, keep stubs) | build.zig, release.sh (2) | Yes. The stub comment of main.roc is copied into both, so a comment edit in main.roc breaks two generators |
| 4 | gates edit (`roc_drop_diff` provide and stub) | build.zig, release.sh (2) | Yes |
| 5 | dev edit (`inputs_dir: "targets/dev/"`) | build.zig, blitz.sh (2) | The shape is shared; the web `dev_specs` export is per platform |
| 6 | "the app exposes keep" test | keep.zig `exposes`, roc-build-app.sh regex, blitz.sh regex, SDK `boink-build` `case` (4) | Yes. Four parsers of the app header that can disagree |
| 7 | flavor choice | roc-build-app.sh, dev.zig, main.zig `keepPlan`, blitz.sh `flavor_of` and `build_app`, SDK `boink-build`, tests/blitz/dev/keep_stage.zig (6) | Partly. Plain builds need O and R; only `boink dev` needs K and D |
| 8 | keep chosen in plain builds | roc-build-app.sh, blitz.sh `flavor_of`, SDK `boink-build` | Yes after the boink side of D3: an app that exposes `keep` builds the same on a platform that does not require it |
| 9 | names | web `gates-keep`, `dev-keep`, `release-ops`; desktop `ops_keep_dev` | Cosmetic; the table maps them |
| 10 | chained headers | dev-keep.roc, gates-keep.roc, ops-keep.roc have two "Generated by" headers | Cosmetic; generators that run on the output of other generators |

Latent bug: `scripts/roc-build-app.sh` writes `ops.roc` and `ops-keep.roc` through a fixed
temporary name on each template app build, and zig build runs app builds in parallel. S3
removes it. `boink flavor -o` writes through a unique temporary name and a rename.

## 4. Necessary differences (they stay per platform)

| Difference | Why it stays |
|---|---|
| R on the web only; the R flavors have no keep stubs and exports | The release wasm must stay byte-identical (`docs/DEV-MODEL-KEEP.md`) |
| The desktop plain flavor keeps the stubs; no desktop R | One prebuilt `libhost.a` links every app |
| No G since C3 | The desktop main.roc has `roc_drop_diff` always (one host); its engine builds without gates unless `BOINK_ENGINE_GATES=1` (`platforms/blitz/host/build.rs:13`) |
| The texts that the edits find (`Template.lower` against `lower_checked`, the `law` package, the export list, `dev_specs`, the place of `keep` in `requires`) | Different platform sources. They are one `Text` row per platform in flavor.zig, not separate generators |
| release.sh bundle edits (core URL, `law` as a module) | Bundling only; they run after the shared generator |
| nosets-release (other `targets/` directory) | Test baseline (`scripts/boink-ops-diff.sh`, `l3-sets.sh`) |

## 5. Design

| Part | Design |
|---|---|
| Generator | `zig/boink/src/flavor.zig`: `make(allocator, platform, main_text, from, axes, &fail)`. One edit list per axis. The text each edit finds comes from a `Text` row per platform. Each text must occur once, else `error.Anchor` names the axis and the text. Only std, so build.zig can import it |
| Header | One line: `# Generated by boink flavor from main.roc (axes: ops keep dev). Do not edit.` |
| Command | `boink flavor --platform=web\|blitz --axes=ops,keep [-o out.roc] main.roc`; `-o` writes only a change, through a unique temporary name and a rename |
| Choice | `pick(platform, axes)` and `boink flavor --pick --platform=P --axes=A`: one table (`table` in flavor.zig) with web and desktop rows. `--list` prints it |
| Uses (after S2 to S6) | build.zig imports flavor.zig for every web file; blitz.sh, release.sh and the SDK packaging call `boink flavor` |
| When | All valid points at zig build (web) and `blitz.sh flavors` (desktop). No flavor is written during an app build |
| Header parse | `keep.zig` `exposes` (and a twin for `ops`) is the only parser of the app header |
| Plain builds | Choose O and R only (G is gone since C3). K and D are chosen by `boink dev` only (S7) |
| Names | Today's names stay. One scheme is optional and last (S8) |

Not proposed: markers in main.roc in place of the texts the edits find. They change main.roc
and every generated file; do it only if the texts keep breaking.

## 6. Steps

Each step keeps the old files as the oracle: generate with the new code, compare with `cmp`
against the old file (the header lines excepted), then switch.

| Step | Change | Gate | Owner | Status |
|---|---|---|---|---|
| S1 | `flavor.zig` and `boink flavor` (generate, `--pick`, `--list`) | The 11 web and 5 desktop files of the old generators equal flavor.zig's output except the header (`tests/boink/flavor/run.sh`); `zig build boink-test` | web/boink session (zig/boink) | Done 2026-11-24 |
| S2 | build.zig uses `flavor.zig` for every web file; delete `platformFlavor`, `platformFlavorDir`, `devPlatform`, `keepFlavor`, `keep_stubs` | The generated files equal; release wasm of every example byte-identical (`-Dboink-release`, cmp); `zig build keep-test` | web/boink (build.zig) | Done 2026-11-24 |
| S3 | zig build also makes ops.roc, ops-keep.roc, release-ops.roc; roc-build-app.sh only maps its flavor word to a name (no sed) | Every app wasm equal to S2 (check and release); keep-test; parallel `zig build apps` twice | web/boink (build.zig, scripts/roc-build-app.sh) | Done 2026-11-24 |
| S4 | release.sh calls `boink flavor` for G and R and keeps only its bundle edits | The 4 staged main.roc files equal to before; bundle names (content hashes) unchanged | web/boink (scripts/release.sh) | Done 2026-11-24 |
| S5 | `keepPlan` and dev.zig use `pick`; desktop rows give `keep`, `ops_keep`, `ops_keep_dev` | tests/boink/dev_keep; tests/e2e/dev_web.mjs; `.boink/<app>.keep` lines unchanged for the web cases | web/boink (zig/boink) | Done 2026-11-24 (6.6) |
| S6 | blitz.sh `flavor` and `flavor_of` call `boink flavor`; `flavors` writes all 5; SDK packaging ships `ops_dev`, `ops_keep_dev` and the dev host (D3b) | The 5 files equal; blitz-test, sets test, `blitz.sh dev` keep tests | desktop session (scripts/blitz.sh, platforms/blitz, scripts/package-blitz.sh) | Done 2026-11-24 (0b2fc36, 6.7) |
| S7 | After `boink dev --host=blitz` exists: plain builds stop choosing K (roc-build-app.sh keep block, blitz.sh `flavor_of` keep part, SDK `boink-build`); tests that need K pass the flavor or use `boink build --dev-keep`; delete tests/blitz/dev/keep_stage.zig | keep-test, desktop keep tests through boink; release wasm unchanged | both (each its own files) | Done 2026-11-25 (desktop session; 6.8) |
| S8 (optional) | One naming scheme | All of the above | both, one commit per platform | |

### 6.1 S1 result (2026-11-24)

| Item | Result |
|---|---|
| Oracle | The 8 build.zig files of `platforms/web/` (made by zig build after the last change of build.zig and main.roc), ops.roc, release-ops.roc and ops-keep.roc made again with the sed lines of `scripts/roc-build-app.sh` (equal to the tree), and the 5 desktop files made again with the `flavor` function of `scripts/blitz.sh` in `.tmp/` (equal to the tree) |
| Golden | `tests/boink/flavor/<platform>/main.roc` (a snapshot) and one `<flavor>.diff` per flavor: the old file without its header lines, as `diff -u` against the snapshot. `run.sh` checks that flavor.zig gives the same diff, the header line, `--pick` for each row, and that each flavor of the live `platforms/<platform>/main.roc` is made |
| Header | The old files have 2 or 4 header lines (a chained generator adds 2). flavor.zig writes 1 line. A release wasm does not depend on comments; S2 checks it with cmp |
| Release strip | The keep stubs go as a block (the comment above them and the blank line above it), so the stub comment of main.roc is no longer copied into a generator |

### 6.2 S2 result (2026-11-24)

| Item | Result |
|---|---|
| Change | build.zig imports `zig/boink/src/flavor.zig` (`flavor_gen`) and writes each web row of `flavor_gen.table` through `webFlavor` (a panic names the axis and the text when main.roc changed). `platformFlavor`, `platformFlavorDir`, `devPlatform`, `keepFlavor` and `keep_stubs` are gone (-102 lines). `boinkTargets` stays for the host directories |
| Flavor files | The 8 files (gates, release, gates-release, nosets-release, keep, gates-keep, dev, dev-keep) equal the S1 oracle, the header lines excepted |
| App wasm | `zig build apps` before (master 115bd42) and after, with `-Dboink-release` and without: 78 of 78 wasm files byte-identical each time (build/speed, reference/joy/build/speed, the calculator; todomvc, todomvc_tpl, jsbench, jsbench_tpl, subs, gates among them). So the new header does not change a wasm |
| keep-test | ok |

### 6.3 S3 result (2026-11-24)

| Item | Result |
|---|---|
| Change | build.zig also makes ops.roc, ops-keep.roc and release-ops.roc (every web row of the table). `scripts/roc-build-app.sh` turns its flavor word (`""`, `ops`, `release`, `release-ops`, `release-nosets`), the gates header and an exposed `keep` into axes, asks `boink flavor --pick`, and passes `--replace-dep` when the file is not the app's own platform. No sed, no file written, so the race of two template app builds on `ops.roc.tmp` is gone. A flavor word now needs boink (`BOINK` or `zig-out/bin/boink`); zig build sets `BOINK` for every app |
| Flavor files | ops.roc, ops-keep.roc, release-ops.roc equal the S1 oracle, the header lines excepted |
| App wasm | Release, check, and check again (`zig build apps` twice, parallel app steps): 78 of 78 equal to S2 each time; no failure, no `*.tmp` file left in platforms/web/ |
| keep-test | ok |

### 6.4 S4 result (2026-11-24)

| Item | Result |
|---|---|
| Change | `platform()` in `scripts/release.sh` takes main.roc from `boink flavor --axes=gates`, `release` or `gates,release` (the check bundle copies main.roc). The bundle edits that stay: no header line, `inputs_dir` back to `targets/` (the bundle has its host in `targets/wasm32/`), the core URL, the `law` package entry removed and `import Law` (law as a module). Its copies of the gates and release edits and of the stub comment are gone. `zig build release` depends on boink and sets `BOINK` |
| Staged main.roc | The 4 files in `.tmp/release/0.0.1/boink-signals*/` equal those of master |
| Bundle names | `dist/0.0.1/urls.txt` equal to master (all six content hashes) |


### 6.5 Checks after S2 to S4 (2026-11-25)

Each step ran alone, under the memory cap and the time limit of a job, with the commands of scripts/ci.sh.

| Step | Result | Time |
|---|---|---|
| boink-test | pass | 10 s |
| boink-lsp-test | pass | 58 s |
| keep-test | pass | 16 s |
| dev-web | pass | 138 s |
| e2e-web-1 | pass | 299 s |
| e2e-web-2 | pass | 421 s |
| l3-sets | pass | 409 s |
| parity-web | pass | 527 s |
| release | pass, urls.txt unchanged | 125 s |

### 6.6 S5 result (2026-11-24)

| Item | Result |
|---|---|
| Choice | `keepPlan` (zig/boink/src/main.zig) and dev.zig take the platform and its axes from the app's platform line (flavor.zig `appPlatform`: `platforms/web/<file>` or `platforms/blitz/<file>`, a file of `table`), or from the flavor that `--replace-dep` puts in its place (`rowOf`), add `ops` when the app exposes it (keep.zig `exposesName`, the twin of `exposes`) and `keep`, and ask `pick`. No per-platform if-chain. dev.zig's level 2 flavor is `pick` of the line's axes with `ops` and `dev` (web dev.roc, desktop ops_dev.roc; a gates app has none: level 1) |
| keep.zig | `exposes`, `defines` and `add` unchanged (tests/blitz/dev/keep_stage.zig); `exposesName` is new |
| Desktop rows | `boink check --dev-keep`: examples/blitz/todos.roc gets `on .../platforms/blitz/keep.roc` and checks; with `--replace-dep main.roc ops_dev.roc`, `on .../ops_keep_dev.roc`; examples/blitz/todomvc_tpl (no `keep`) gets the generated `keep` and `on .../ops_keep.roc`, and checks (tests/boink/dev_keep cases 4 and 5) |
| Web `.keep` lines | The same as boink of master (c79d3a5) for todomvc, jsbench (the hash too) and own; dev-web: `on .../keep.roc` (L3) and `on .../dev-keep.roc` (template) |
| Revert check | The `ops_keep_dev` row of `table` naming `ops_keep.roc`: dev_keep fails (case 4, dev flavor) |
| build.zig | Each web flavor goes through a WriteFile in the cache and `addCopyFileToSource` (Zig's `updateFile`: a copy only when size or mtime differ), so a second `zig build host` leaves the 11 files and their mtimes (shown: 22:32:29.233827473 before and after the second build, the same bytes) |
| Checks | boink-test pass (dev_keep 17 of 17); dev-web pass (47 checks) |

### 6.8 S7 result (2026-11-25, desktop session)

| Item | Result |
|---|---|
| Web | `scripts/roc-build-app.sh` has no keep block and no gates branches (C3 leftovers). The flavor word `keep` (test only) chooses `keep.roc`, or `ops-keep.roc` for a template app. `tests/keep/run.sh` passes it, and builds the `keep` copy of todomvc with no word: `keep_test.mjs` wants "no keep" both ways there. Revert check: the old keep block put back, that case fails |
| Desktop | `scripts/blitz.sh` `flavor_of` adds K only with `BOINK_DEV_KEEP=1`. The keep tests (`keep_test`, `keep_window`, `specs_window`) and the loop of `tests/blitz/dev/run.sh` (it imitates `boink dev`) set it. `keep_test` checks that a plain build of todos chooses no flavor |
| D4e | `tests/blitz/dev/run.sh --selftest-keep-tpl` runs `boink dev --host=blitz` itself; `--keep-stage` and `tests/blitz/dev/keep_stage.zig` are gone (`docs/DEV-MODEL-KEEP.md` 8, D4e) |
| SDK | `platforms/blitz/sdk/boink-build` adds K only with `BOINK_DEV_KEEP=1`. The smoke test (`scripts/package-blitz.sh smoke`, blitz-release-smoke) builds todos with it (the model kept over a restart) and without it (the plain platform: `model not saved: no keep`, no model file). Revert check: the old `boink-build` in the SDK, the second case fails |
| Release wasm | 77 of 77 byte-identical to HEAD (8992efc) |

### 6.7 S6 result (2026-11-24, desktop session, 0b2fc36)

| Item | Result |
|---|---|
| Change | `scripts/blitz.sh` `flavor`, `flavors` and `flavor_of` call `boink flavor` (`--list`, `-o`, `--pick`) |
| Flavor files | The 5 files cmp-equal to the old python's output apart from the header |
| SDK | Ships `targets/dev/x64glibc`, `ops_dev.roc` and `ops_keep_dev.roc`; its smoke test swaps markup with the SDK's boink |
| D3c | Desktop save to paint: median 27 ms, p90 50 ms over 30 writes, so the 50 ms poll stays |
