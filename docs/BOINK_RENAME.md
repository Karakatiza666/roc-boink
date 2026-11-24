# Rename to Boink

Status: plan, 2026-11-24. Not started.

Decided by the user: the project is "Boink, the Shpadoinkle architecture in Roc". The CLI is `boink`. Templates are "Boink templates" in `.boink` files. There is no separate template-language name.

## 1. Scope (measured 2026-11-24, tracked files only)

| Item | Count |
|---|---|
| Tracked files | 1,435 |
| Paths that contain `shp` | 173 (36 `.shp` files, 7 `*_shp` examples, `zig/shpc`, `platforms/shpadoinkle`, `editors/*shp*`, `tests/shpc/*`, 7 docs) |
| Files whose content contains `shp` | ~600 (134 `.roc`, 61 `.patch`, 56 `.txt`, 49 `.zig`, 45 `.md`, 40 `.rs`, 34 `.sh`, others) |
| Bare words | `shp` 2,073, `shpc` 1,175, `shpadoinkle` 506, `Shpadoinkle` 124 |
| Prefixed names | `shp_*` (generated Roc, Zig exports `shp_engine_*`), 69 distinct `SHP_*` environment variables, crates `shp-desktop-host`, `shp-sched` |
| Absolute paths with `roc-shpadoinkle` | 19 (README, Zed extension, `scripts/release.sh`, sched `notes` tests) |
| Lines that credit the original (`shpadoinkle.org`, Haskell) | 2 |
| Names in the release host wasm | 0. App wasm has only the `shpc:` messages, `*.shp` file names and the jsbench title |

No remote, and no users. So there are no aliases, no deprecation period and no `shpc` shim.

## 2. Decisions

The defaults are below. Change a row before step R1 starts.

| # | Decision | Default | Reason |
|---|---|---|---|
| D1 | Short prefix | `boink_`, `BOINK_`, `boink-` everywhere, no abbreviation | One rule. Release wasm keeps no Roc or Zig names, so the length costs nothing |
| D2 | `shpc` | `boink` (CLI, `zig/boink/`, build step `boink`) | Decided |
| D3 | `platforms/shpadoinkle/` | `platforms/web/` | It sits beside `platforms/desktop/` and `platforms/dvui/`. `platforms/boink/` says nothing |
| D4 | Release bundles | `boink` (core), `boink-html`, `boink-signals` | Same layers as now |
| D5 | Example suffix `_shp` (`todomvc_shp`) | `_tpl` | The suffix means "written as a template". `_boink` would say nothing |
| D6 | Docs | `SHPADOINKLE_X.md` to `BOINK_X.md`, `ROC_SHPADOINKLE_WITH_SIGNALS.md` to `BOINK_SIGNALS.md`, `SHPC_DESIGN.md` to `TEMPLATES_DESIGN.md`, `SHPC_TARGETS.md` to `TEMPLATE_TARGETS.md` | A mechanical `BOINK_DESIGN.md` would read as the framework design |
| D7 | Build steps that collide | `e2e-shp` to `e2e-web`, `e2e-shp-port` to `e2e-web-port`, `e2e-shpc` to `e2e-templates`, `shpc-test` to `boink-test`, `shpc-lsp-test` to `boink-lsp-test`, `shp-release` to `boink-release` | `e2e-shp` and `e2e-shpc` would both become `e2e-boink` |
| D8 | Where "Shpadoinkle" stays | The README tagline and credit, section 1 of the signals doc, `reference/cont/` (it is about the idea) | The architecture keeps its name |
| D9 | `CHANGELOG.md` | Old entries stay as they are. A new top entry tells of the rename | History is a record |
| D10 | `dist/0.0.1/` | Stays as it is. The next release, 0.1.0, is the first Boink release | It was released under the old names |
| D11 | Repository directory `roc-shpadoinkle` | `roc-boink`, as the last step (R6), done by the user | It moves the Claude memory folder, worktrees and editor workspaces |

## 3. Name map

Apply the rows in this order, the most specific first, case-sensitive. The script is `scripts/rename-boink.py` (written in R0). It reads this table, so the table is the only source of the map.

| Order | Old | New |
|---|---|---|
| 1 | Doc names of D6, build steps of D7 | As in D6, D7 |
| 2 | `ROC_SHPADOINKLE_WITH_SIGNALS` | `BOINK_SIGNALS` |
| 3 | `SHPADOINKLE`, `Shpadoinkle`, `shpadoinkle` | `BOINK`, `Boink`, `boink` (except the lines of D8) |
| 4 | `platforms/shpadoinkle` (already `platforms/boink` after row 3) | `platforms/web` |
| 5 | `<name>_shp` example directories | `<name>_tpl` |
| 6 | `SHPC`, `Shpc`, `shpc` | `BOINK`, `Boink`, `boink` |
| 7 | `.shp` (extension) | `.boink` |
| 8 | `SHP_`, `shp_`, `shp-`, `libshp_` | `BOINK_`, `boink_`, `boink-`, `libboink_` |
| 9 | Bare word `shp` left over (language id, `tree-sitter-shp`, the Roc header alias if any) | `boink`, one by one, from the list the script prints |
| - | `roc-shpadoinkle` (absolute paths) | Not changed until R6 |

Collision guard: for each file, the script lists the old names that become the same new name, and the new names that already exist in that file. The run stops if this list is not empty. Example: a Zig file with both `shp` and `shpc` as names. The rows of D7 came from this check. Before the rename, no tracked file contains `boink`, `templates_design`, `template_targets`, `e2e-web` or `_tpl`.

## 4. Steps

Each step is one commit. Run every build and test in a capped scope (`systemd-run --user --scope -p MemoryMax=16G -p MemorySwapMax=0 timeout 600 ...`; a Roc compiler build `-p MemoryMax=40G`), one heavy job at a time, with `TMPDIR=.tmp/tmp`.

| Step | Work | Gate |
|---|---|---|
| R0 | Freeze. Every session commits or stashes its work, and stops. Remove `.claude/worktrees/agent-*` and `.tmp/d2-head` when they hold nothing new. Record the baseline: the output of `zig build test`, `shpc-test`, `shpc-lsp-test`, `e2e`, the desktop and parity suites, the tree-sitter tests, and the size of each release wasm, into `.tmp/rename/before/`. Write `scripts/rename-boink.py` with a dry-run mode | Clean `git status`. The baseline passes |
| R1 | Paths: `git mv` of the 173 paths by the map. No content changes | `git log --follow` works on 5 sample files |
| R2 | Content: the script on all tracked text files except `platforms/desktop/patches/**`. The patch series stays byte-exact: its only `shp` is the author line `From: shp <shp@localhost>` in all 61 patches. Desktop: the C ABI names `shp_engine_*` and the `shp_left` block change on both sides together (`platforms/desktop/engine/engine.zig`, `host/src/hosted.rs`); the env vars `SHP_SCRIPT_CALLS`, `SHP_UI_TIMES`, `SHP_ENGINE_GATES`, `SHP_PERF_FIELD` change in `host/src`, `build.rs`, `scripts/desktop.sh` and `tests/desktop`; check that `SCHED_CALLS` in `scripts/desktop.sh` and `tests/desktop/alloc_limits.txt` still match after the change. Then `zig fmt`, `roc fmt`, `cargo fmt`. Regenerate `editors/tree-sitter-boink/src/parser.c` (`tree_sitter_shp` becomes `tree_sitter_boink`) and `Cargo.lock` | Collision guard is empty. `zig build` and `cargo build` pass |
| R3 | Gates and goldens. Run every suite of R0, and all 7 desktop CI steps of `scripts/desktop.sh` (`desktop-test`, `-window`, `-windows`, `-dev-window`, `-a11y`, `-cross`, `-release-smoke`). Regenerate the goldens (`tests/boink/*`, `*.expected`, `*.roc.map`). Map check: the script applied to each old golden must give exactly the new golden, byte for byte. Any other difference is a defect | All suites pass. Map check has no difference. Each wasm size changes only by the length change of its strings (`shpc:` to `boink:` is +1 byte for each message). The size tables in the docs get the new numbers and a note |
| R4 | Prose: restore the lines of D8, add the CHANGELOG entry, rewrite the README header ("Boink, the Shpadoinkle architecture in Roc", credit link to shpadoinkle.org), and read every changed `.md` heading. Update the Zed extension (`extension.toml` id, language name, `.boink` suffix) and the LSP language id | `grep -ri shp` over tracked files gives only the lines of D8, D9, D10 and `roc-shpadoinkle` |
| R5 | Release dry run: `zig build release` into `.tmp/`, with bundles `boink`, `boink-html`, `boink-signals` | Bundles build. An example app builds against them |
| R6 | User: rename the directory to `roc-boink`, move `~/.claude/projects/-home-george-dev-Karakatiza666-roc-shpadoinkle/` to the new project key, then change the 19 absolute paths | `zig build test` and the sched `notes` tests pass in the new directory |

After R5, tell all sessions the new names: a table of old and new paths, docs, build steps and CI step names (`scripts/ci.sh`), and that `docs/BOINK_WRITES.md` holds the work queue. After R6, tell them the new directory.

Leftovers that R0 may remove only after the D4a cherry-pick lands on master: `.claude/worktrees/agent-a73bfcf955f818a26` and its branch.

## 5. Risks

| Risk | Check |
|---|---|
| A word that contains `shp` but is not ours (for example `shpinx`, or a hash) | The dry run prints every bare and partial match outside the map rows. Read it before R2 |
| A patch file changes | R2 skips `platforms/desktop/patches/**`. R3 checks that `git diff --stat` shows no file there |
| A test asserts on a name length or column (`Features.shp:36:3`) | The map check of R3 finds it. The line and column numbers stay the same, because only the file name changes |
| Long lines after `shp_` becomes `boink_` | The formatters in R2. Goldens come from shpc output, so R3 regenerates them |
| Another session works during the rename | R0 freeze. The rename runs in one session only |
