# The macOS platform

`main.roc` and `Host.roc` (the Roc interface), `Worker.roc` (the worker API), `engine/` (the Zig engine adapter with the C ABI of `boink_engine.h`), `host/` (the Swift host). Apps are `.boink` templates with the macOS schema (`packages/macos/boink.zon`); L3 apps (hand-written `Mac.roc` builders) are out of scope. Background and state: `docs/BOINK_MACOS_HANDOVER.md`. Upstream: `UPSTREAM.md`. The apps are in `examples/macos/`, the spec files in `examples/macos/APP/specs/`.

You do not need a Mac for most work: the Linux test target (below) runs a real app on the real engine adapter. A Mac, or a GitHub `macos-15` runner, is needed only for the Swift host.

## Workers: what a job may be given

Nothing given to a `Worker` job (its input, or a value captured by the function) may hold a recursive type or a `Box`. This includes such values inside library types and inside captured functions. From the builtins, `Iter` and `Stream` are recursive. From core, `View` is recursive and `Template` holds boxes. Records, `List`, `Str`, `Dict`, `Set`, numbers and tag unions that are not recursive are fine.

Known issue: the compiler can count such values with non-atomic reference counts after they cross to a worker thread (`--opt=speed` and `--opt=size` builds). This was found in the compiled code; no crash has been observed. Upstream issue: https://github.com/roc-lang/roc/issues/13629.

## Linux test target (decision O1, step M0)

A `.boink` macOS app also builds for `x64glibc` (an archive of the app alone). It links with the Linux test host `engine/linux_host.zig`: the same `root.zig`, adapter and engine, with a recording sink in place of the Swift host. The sink keeps the node tree of the records and counts them. It also runs tasks, workers, animation values (`anim_eval.zig`) and drawing scenes (`scene_eval.zig`). Use it for engine, hole-count and dump checks; the runner checks only the Swift layer.

| Command | What it does |
|---|---|
| `tools/zig/zig build macos-engine-test` | the adapter's unit tests, the replay of the T4 scripts, the symbol check of the aarch64-macos library |
| `tools/zig/zig build macos-linux` | the host library into `zig-out/macos-linux/libhost.a` |
| `tools/zig/zig build macos-linux-test` | the apps with a step list (`counter_tpl`, `todos_tpl`, `fade_tpl`, `tasks_tpl`, `about_tpl`, `search_tpl`) built with `boink build --target=x64glibc`, linked with the host, run on `tests/macos/<name>.steps`; the transcript must equal `tests/macos/<name>.out` |
| `tools/zig/zig build macos-linux-test -Dmacos-update` | write the transcripts (read the diff before you commit) |
| `tools/zig/zig build macos-linux-spec` | every spec of `examples/macos/*/specs` (`scripts/spec-macos.sh`); its verdict lines must equal `NAME.verdict`; and a mutant, the counter without its +1 |
| `scripts/macos-upstream-check.sh` | the upstream import: headers, `UPSTREAM.md` rows, licence files |

Run each in a capped scope (`systemd-run --user --scope -p MemoryMax=16G -p MemorySwapMax=0 timeout 600`), one at a time.

By hand: `zig-out/bin/boink build --target=x64glibc --output=app.a examples/macos/counter_tpl/app.roc`, `tools/zig/zig cc -o app zig-out/macos-linux/libhost.a app.a`, `./app tests/macos/counter.steps`.

Step verbs (the header of `linux_host.zig` has the full list): `start`, `click LOC`, `fill LOC "TEXT"`, `toggle LOC`, `choose LOC "TITLE"`, `submit LOC`, `send EVENT LOC "DATA"`, `advance MS` (the fake clock fires due timers), `dump` (the tree as S-expressions, structure only, no sizes: decision O5), `render`, and the later steps (`type`, `select`, `caret`, `scroll`, `left`, and others). After each step the transcript has an `=` line: records by kind, then `views` (elements made and still there at the batch end, C1), `calls` (hole calls) and `blocks` (mounted blocks).

Specs are `.scm` files in the canonical step lines of `packages/spec` (`docs/BOINK_SPECS.md` 6.13); a file whose first line is `test "NAME"` is a spec, any other file is a step list.

## The Swift host (on a Mac)

`scripts/macos.sh` needs Xcode (AppKit has no Linux SDK); `scripts/macos.sh versions` prints what it uses. The commands:

| Command | What it does |
|---|---|
| `scripts/macos.sh typecheck` | `swiftc -typecheck` of the host and its test build, with no Zig and no link (the cheap loop, about 1 minute) |
| `scripts/macos.sh host [test]` | `libhost.a` in `platforms/macos/targets/arm64mac/` (the Zig engine and the Swift host) and the `.tbd` stubs and sysroot from the Mac's SDK. `test`: the test build (the engine's test entries, `host/test/*.swift`, the step and spec modes); `targets/arm64mac/variant` says which build it is |
| `scripts/macos.sh build APP` | `boink build` of `examples/macos/APP/app.roc` against that host, into `.tmp/macos/APP` (run it to see the window) |
| `scripts/macos.sh nm EXE` | no undefined symbol without a library |
| `scripts/macos.sh app APP` | the test host's step mode: `tests/macos/NAME.steps` (NAME: APP less `_tpl`), the transcript diffed with `NAME.out`, and a screenshot `.tmp/macos/APP.png` |
| `scripts/macos.sh spec APP NAME` | a spec in the spec mode, the verdict lines diffed with `NAME.verdict` (the Linux host's golden); the dumps and the log in `.tmp/macos/APP.NAME.err` |
| `scripts/macos.sh live APP` | live HTTP of the app against a `python3 -m http.server` on 127.0.0.1 |
| `scripts/macos.sh timing APP FLAGS` | a timed launch with `BOINK_TIMING=1` (the benchmark, `tests/macos/bench.md`) |
| `scripts/macos.sh bundle APP` | `.tmp/macos/NAME.app`: `Info.plist`, the icon, `assets/`; ad-hoc signed and file-checked (`bundle-check`) |

The test build has the step mode (`BOINK_STEPS=FILE`), the spec mode, and counters; the release build has none of it (0 B). Environment of the test build: `BOINK_APPEARANCE=dark`, `BOINK_SHOT=FILE` (a PNG of the window), `BOINK_NO_COUNTERS=1`, `BOINK_SPLIT`. Any build: `BOINK_TIMING=1` (each turn's engine, apply and layout times on stderr), `BOINK_WORKERS=N` (the worker pool limit). `ROC_ASSETS` names the assets folder of an app outside a bundle.

## Build an app from the SDK

The release SDK `roc-boink-macos-VERSION-arm64-macos.tar.gz` holds the platform with a prebuilt `libhost.a` (the release build), `bin/boink`, `bin/boink-macos-stubs`, `bin/boink-macos-bundle` and `examples/counter_tpl`. You need an Apple silicon Mac with macOS 15 or newer, the Command Line Tools (`xcode-select --install`; Xcode is not needed) and `roc` `nightly-2026-11-30-67e986d` on PATH. The host is built with Swift 6.1.2 (Xcode 16.4). The release check links, launches and bundles an app with the Command Line Tools 16.4 (SDK 15.5, the oldest checked) and 26 (SDK 26.5), and with the SDK 26.2 of Xcode 26.3.

```sh
curl -LO https://github.com/Karakatiza666/roc-boink/releases/download/0.0.1/roc-boink-macos-0.0.1-arm64-macos.tar.gz   # curl sets no quarantine flag
curl -LO https://github.com/Karakatiza666/roc-boink/releases/download/0.0.1/SHA256SUMS && shasum -a 256 -c SHA256SUMS --ignore-missing
mkdir -p ~/sdk && tar -C ~/sdk -xzf roc-boink-macos-0.0.1-arm64-macos.tar.gz
SDK=~/sdk/roc-boink-macos-0.0.1
$SDK/bin/boink-macos-stubs          # once: Apple's .tbd stubs from your SDK into $SDK/platforms/macos/targets/
```

An app names the platform by its path in the SDK, and `core` and the controls (`roc-boink-appkit`) by their release URLs. The SDK's `README.md` and `examples/counter_tpl/app.roc` have the exact URLs:

```roc
app [Model, init!, ops, view] {
	core: "<roc-boink-core URL>",
	macos: "<roc-boink-appkit URL>",
	pf: platform "../sdk/roc-boink-macos-0.0.1/platforms/macos/main.roc",
}
```

<!-- mkdir: bx1: boink creates it; remove this line -->

```sh
mkdir -p build
$SDK/bin/boink build --output=build/MyApp myapp/app.roc     # roc build, with the link
$SDK/bin/boink-macos-bundle --exe build/MyApp --app myapp --id com.example.myapp --version 1.0.0 [--icon myapp/assets/icon.png]
open build/MyApp.app
```

The link is part of `roc build`: it reads `libhost.a` and the stubs from `targets/arm64mac/` and the sysroot from `targets/macos-sysroot/`, links with roc's own `ld64.lld` and signs ad-hoc. It runs no `ld`, `swiftc` or `xcrun`. `boink-macos-bundle` requires `--id` (`CFBundleIdentifier`) and `--version` (`CFBundleShortVersionString`; `--build N` sets `CFBundleVersion`, by default the same). `--app DIR` copies `DIR/assets/` into the bundle, `--icon` makes `AppIcon.icns` from a 1024 px PNG, `--name` and `--out` set the bundle's name and directory. It signs the bundle ad-hoc and checks it with `codesign --verify --strict`.

Gatekeeper: apps are signed ad-hoc, not with a Developer ID, and not notarized. An app you build on your own Mac runs. A copy sent to another Mac through a browser, mail or AirDrop is quarantined and blocked: on that Mac, run `xattr -dr com.apple.quarantine MyApp.app`, or use System Settings, Privacy & Security, Open Anyway. The same holds for the SDK when a browser downloads it: use `curl`, or run `xattr -dr com.apple.quarantine` on the unpacked directory.

`scripts/package-macos.sh sdk VERSION` makes the SDK on a Mac (after `scripts/macos.sh host`; it builds `bin/boink` itself, for macOS 15.0 and the baseline CPU); `--dry-run` stages it on any OS without the host. It bundles `roc-boink-core` and `roc-boink-appkit` as `scripts/release.sh` does and writes `manifest-macos.json`; `scripts/release-check-macos.sh manifest.json manifest-macos.json` checks that the two halves of a release name the same bundles.

## Runner jobs

The workflow `.github/workflows/macos.yml` runs on a push to `macos-ci` or `macos-ci-*` (not for a docs-only push or a commit message with `[skip mac]`). `ci/macos-jobs` selects the jobs, one name per line: `engine`, `check`, `typecheck`, `probe`, `host`, `app NAME`, `spec APP NAME`, `bundle APP`, `live APP`, `timings`, `release-sdk`, `axprobe`. The header of that file says what each runs. Use few: one push per real attempt, the smallest job list, `typecheck` before a full build, each job under 15 minutes (`releases`: 30, `axprobe` and `keysprobe`: 30). Artifacts are public, so they hold no program, bundle or library: `scripts/macos-artifacts-check.py` (the step `macos-artifacts` of `scripts/ci.sh`; no Mac) fails when an upload path could match one; the log of the `specs` job (its bundles step) has each bundle's files, `Info.plist` and signature. A spec is written and passes on the Linux test host first.

A line `os macos-26` runs the `apps`, `specs` (with the bundles) and `releases` jobs on that runner version as well (a matrix over `macos-15` and it; their artifacts are named `apps-macos-15`, `apps-macos-26`, and so on). The runners are arm64 only: the host is built for `arm64-apple-macos15.0`, so the Intel runners (`macos-15-intel`) cannot run it. Read a result as "built for macOS 15.0, tested on 15.8 and 26.x": 15.0 to 15.7 are not run, and the compiler refuses an API newer than 15.0 with no availability check, so the API side is checked when the host is built.

## Runner checks of the release build

The `releases` job (`release APP` and `shot APP` lines) builds the release host, which has no test hooks, bundles each listed app with `scripts/macos.sh bundle` and reads it from outside with `scripts/macos-release.sh`: `open` with `BOINK_TIMING=1` (the app quits after its first turn, so the exit status and the `boink-timing:` line are the launch smoke), `defaults read`, System Events (`osascript`), `screencapture` and the unified log. An example with no `assets/icon.png` gets the About icon in the job's checkout so that it can be bundled. It checks:

| Check | What it reads |
|---|---|
| UserDefaults | `stopwatch_tpl`: Start, Lap, Cmd-Q, `defaults read dev.boink.Stopwatch`, a second launch shows `Lap 1`; a value written with `defaults write` shows at the start; Reset removes it |
| App Transport Security | `http_fetch_tpl`: the plist has no `NSAppTransportSecurity`. A fetch of `http://127.0.0.1:PORT` (an IP literal, which ATS allows) and of `http://boink-ats.test:PORT` (a name in `/etc/hosts`) against a local `python3 -m http.server`; the badge and the status are read |
| Quarantine | `about_tpl` copied, `xattr -w com.apple.quarantine`, then `spctl --assess` and `open`: does the app start, and what does the log say |

Each command returns 1 when its result is wrong or missing (an app that was never built is missing). The builds, the launch smoke and the UserDefaults check gate the job; App Transport Security, quarantine and the captures give a `::warning` and the job stays green. All of them run even when an earlier one failed, and a step that times out counts as failed (`scripts/macos-outcomes.sh`). What they saw is in the job summary, and the run's summary table has the number of warnings per job. Artifacts hold logs and screenshots only (7 days). A job that cannot prove something on a hosted runner (a TCC prompt, a file panel, audio) is not a check here.

### What the runner checks do not cover

The checks drive the release app from outside (System Events, `osascript`, `pbpaste`) and the test build from inside. They read what the app exposes, not what a person sees. Four things are not verified by a person: how the menu bar renders, focus rings, live window drags, and IME input (marked text and the candidate window).

## Runner check of an outside user's build

The `outside` job builds the release host in the checkout with Xcode, copies only what a user would get (the platform with its `libhost.a`, `packages/`, two examples, the `boink` and `roc` binaries, the sysroot script; no `.git`, tests, `.tmp` or docs) into a directory outside the checkout, selects the Command Line Tools with `xcode-select`, and builds `counter_tpl` and `stopwatch_tpl` there (`scripts/macos-outside.sh`). Variant (a) makes the `.tbd` stubs and the sysroot in that directory from the CLT SDK. Variant (b) uses no Apple tools (a clean environment, `DEVELOPER_DIR` pointing nowhere) and takes the stubs from the checkout's build: it is measured only, since a release that ships stubs of one SDK is a decision for the release. It also runs `scripts/macos.sh typecheck` with the CLT's Swift, which shows whether the host compiles with the older compiler. Variant (a) gates the job; variant (b) and the typecheck give a `::warning`.

This job measures what a checkout's own files give. The `release-sdk` job makes the same build from the SDK archive alone, with the Command Line Tools 16.4 and 26 and with the SDK of Xcode 26.3 (`scripts/package-macos.sh user-build`). A `boink` or `roc` binary downloaded with a browser is quarantined and not notarized, so Gatekeeper blocks it in Terminal.

## Runner check of Safari (the web examples)

The `safari` job runs the web `hydrate` and `await` examples in the Safari of the runner image, which is the Safari half of row BR1. It runs `sudo safaridriver --enable`, builds the web host and the two apps (as `scripts/spec-web.sh` does), writes the canonical step lines of `examples/hydrate/specs/hydrate.scm` and `examples/await/specs/await.scm` with `tests/spec/emit.roc --host web`, serves the apps with `platforms/web/www/serve.mjs`, and runs the lines through W3C WebDriver (`scripts/safari-spec.py`: plain `urllib`, no pip; the same client can drive geckodriver with `--browser firefox`). It compares the verdict lines with the specs' `.verdict` goldens with `scripts/spec-verdict.sh`, as the other runners do. Playwright is not used because its WebKit is not Safari. The job summary shows the Safari version and the result of the feature check: `typeof WebAssembly.Suspending` and `typeof WebAssembly.promising` with no flag set (JSPI is on by default in Safari 27 by the documentation; this shows it). SafariDriver has no console-log endpoint, so a page error is not read; the runtime's own checks (`expect-law`, `expect-hydrated`) are in the specs. Only the steps of those two specs are implemented, and a step the client lacks fails the spec with "not implemented". The driver's start and both verdicts gate the job; JSPI off or absent is printed, not a failure.
