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
| `tools/zig/zig build macos-linux-test` | the apps with a step list (`counter`, `todos`, `fade`, `tasks`, `about`, `search`) built with `boink build --target=x64glibc`, linked with the host, run on `tests/macos/<name>.steps`; the transcript must equal `tests/macos/<name>.out` |
| `tools/zig/zig build macos-linux-test -Dmacos-update` | write the transcripts (read the diff before you commit) |
| `tools/zig/zig build macos-linux-spec` | every spec of `examples/macos/*/specs` (`scripts/spec-macos.sh`); its verdict lines must equal `NAME.verdict`; and a mutant, the counter without its +1 |
| `scripts/macos-upstream-check.sh` | the upstream import: headers, `UPSTREAM.md` rows, licence files |

Run each in a capped scope (`systemd-run --user --scope -p MemoryMax=16G -p MemorySwapMax=0 timeout 600`), one at a time.

By hand: `zig-out/bin/boink build --target=x64glibc --output=app.a examples/macos/counter/app.roc`, `tools/zig/zig cc -o app zig-out/macos-linux/libhost.a app.a`, `./app tests/macos/counter.steps`.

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
| `scripts/macos.sh app APP` | the test host's step mode: `tests/macos/APP.steps`, the transcript diffed with `APP.out`, and a screenshot `.tmp/macos/APP.png` |
| `scripts/macos.sh spec APP NAME` | a spec in the spec mode, the verdict lines diffed with `NAME.verdict` (the Linux host's golden); the dumps and the log in `.tmp/macos/APP.NAME.err` |
| `scripts/macos.sh live APP` | live HTTP of the app against a `python3 -m http.server` on 127.0.0.1 |
| `scripts/macos.sh timing APP FLAGS` | a timed launch with `BOINK_TIMING=1` (the benchmark, `tests/macos/bench.md`) |
| `scripts/macos.sh media` | `tests/macos/devices` on the test host: files, sounds, saves, text and the devices of a game, with `libboink_media.dylib` of `zig build macos-media` |
| `scripts/macos.sh bundle APP` | `.tmp/macos/NAME.app`: `Info.plist`, the icon, `assets/`; ad-hoc signed and file-checked (`bundle-check`) |

The test build has the step mode (`BOINK_STEPS=FILE`), the spec mode, and counters; the release build has none of it (0 B). Environment of the test build: `BOINK_APPEARANCE=dark`, `BOINK_SHOT=FILE` (a PNG of the window), `BOINK_NO_COUNTERS=1`, `BOINK_SPLIT`. Any build: `BOINK_TIMING=1` (each turn's engine, apply and layout times on stderr), `BOINK_WORKERS=N` (the worker pool limit). `ROC_ASSETS` names the assets folder of an app outside a bundle.

## Games: devices, files, sounds, saves and text

An app with a `main.game` gets the keyboard, the mouse, gamepads and the names of the keys (core `Controls`): `host/Devices.swift` and `host/Pads.swift` give them to the engine through `boink_engine_input` and `boink_engine_pads`. `host/Parts.swift` gives the engine the folders of the assets and of the saves, and the text engine of `host/TextEngine.swift` (core `TextRaster`). `engine/boink_engine.h` has the contract, which the iOS and Android hosts share.

Core `Asset`, `Audio`, `Saves` and `TextRaster` need `libboink_media.dylib` in `Contents/Frameworks` or beside the program. `scripts/macos.sh bundle` puts it there for an app that uses one of them. No other app has it. An app that calls `Asset.open!` also needs `libboink_packs.dylib` in the same folder, and one that calls `Audio.open!` needs `libboink_audio.dylib`. Their licence texts are in `hostlib/media/`. Without the library the calls answer `unsupported`. The saves are in `~/Library/Application Support/BUNDLE_ID/saves`.

GameController and CoreHaptics are loaded when a game starts, so the link inputs of an app do not name them.

## Build an app from the release URL

The macOS platform is one Roc bundle, `roc-boink-macos`, named by its release URL as the other platforms are. It holds the prebuilt `libhost.a` (the release build) and the `.tbd` link stubs of the libraries the host calls. You need:

- an Apple silicon Mac with macOS 15 or later to run an app;
- `roc` `nightly-2026-12-31-c54e76d` on PATH.

Linking needs no Xcode and no Command Line Tools. The stubs in the bundle are generated from the names `libhost.a` references, and roc links with its own `ld64.lld` and its own `libSystem.tbd`, so it reads no SDK. The stub probe linked and ran `counter` and `swap` that way under `env -i DEVELOPER_DIR=/nonexistent`, with no `SDKROOT` and `PATH=/usr/bin:/bin`, and every spec passed. The release check builds `counter` and `todos` from the bundle URLs in the same environment.

An app names the platform, `core` and the controls (`roc-boink-appkit`) by their release URLs, which `manifest-macos.json` of the release lists:

```roc
app [Model, main] {
	core: "<roc-boink-core URL>",
	macos: "<roc-boink-appkit URL>",
	pf: platform "<roc-boink-macos URL>",
}
```

and one value, `main = App.{ init!, view, ops }` (`import core.App`). Name core by exactly the release's URL: the platform names it so, and two spellings of core are two packages.

An app with `.boink` templates builds with `boink build --output=build/MyApp myapp/app.roc`. `boink` for macOS comes from the release's tools archive `boink-VERSION-aarch64-macos.tar.gz`. boink reads the platform from the bundle's name in the URL (`roc-boink-macos-HASH.tar.zst`). A hand-written app that lowers its view (`ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)`) builds with `roc build`. The first build downloads the bundles; after that Roc's cache serves them. The link reads `libhost.a` and the stubs from the bundle's `targets/arm64mac/` and signs the program ad-hoc. It runs no `ld`, `swiftc` or `xcrun`. `boink bundle app.roc` builds an app and writes it as `NAME.app` (`docs/GUIDE.md`, "A macOS app bundle"). In a checkout, `scripts/macos.sh bundle APP` does so for an example.

Gatekeeper: apps are signed ad-hoc, not with a Developer ID, and not notarized. An app you build on your own Mac runs. A copy sent to another Mac through a browser, mail or AirDrop is quarantined and blocked: on that Mac, run `xattr -dr com.apple.quarantine MyApp.app`, or use System Settings, Privacy & Security, Open Anyway. Roc downloads the bundle itself, which sets no quarantine flag.

`scripts/release-macos.sh bundle VERSION` makes the bundle on a Mac (after `scripts/macos.sh host`): it bundles `roc-boink-core` and `roc-boink-appkit` as `scripts/release.sh` does, generates the stubs into the platform's `targets/arm64mac/` with `scripts/macos-stub-gen.py` (never committed), checks them with `scripts/macos-overlay-check.sh`, and writes `manifest-macos.json`. `scripts/release-macos.sh check DIR` builds `counter` from those bundles with no SDK. `scripts/release-check-macos.sh manifest.json manifest-macos.json` checks that the two halves of a release name the same bundles. `scripts/release-macos.sh self-test` runs the bundling on Linux against a fake host.

## The runner job

The workflow `.github/workflows/macos.yml` runs on a push to `macos-ci`, `macos-ci-*` or `ios-ci-*`, or by hand (not for a docs-only push or a commit message with `[skip mac]`). It has one macOS job, `mac`, which runs the selected sections one after the other on one runner: GitHub has few macOS runners, and a run waits for one only. `ci/macos-jobs` selects the sections, one name per line: `engine`, `check`, `typecheck`, `probe`, `host`, `app NAME`, `spec APP NAME`, `bundle APP`, `live APP`, `timings`, `release-bundle`, `axprobe`, the iOS sections and more. The header of that file says what each runs. Use few: one push per real attempt, the smallest list, `typecheck` before a full build. The time of a run is the sum of its sections, and the job ends at 6 hours. Artifacts are public, so they hold no program, bundle or library: `scripts/macos-artifacts-check.py` (the step `macos-artifacts` of `scripts/ci.sh`; no Mac) fails when an upload path could match one; the log of the `specs` section (its bundles step) has each bundle's files, `Info.plist` and signature. A spec is written and passes on the Linux test host first.

A line `os macos-26` runs the job on that runner image in place of `macos-15` (the artifacts are named `apps-macos-26`, and so on). The runners are arm64 only: the host is built for `arm64-apple-macos15.0`, so the Intel runners (`macos-15-intel`) cannot run it. Read a result as "built for macOS 15.0, tested on 15.8 and 26.x": 15.0 to 15.7 are not run, and the compiler refuses an API newer than 15.0 with no availability check, so the API side is checked when the host is built.

## Runner checks of the release build

The `releases` section (`release APP` and `shot APP` lines) builds the release host, which has no test hooks, bundles each listed app with `scripts/macos.sh bundle` and reads it from outside with `scripts/macos-release.sh`: `open` with `BOINK_TIMING=1` (the app quits after its first turn, so the exit status and the `boink-timing:` line are the launch smoke), `defaults read`, System Events (`osascript`), `screencapture` and the unified log. An example with no `assets/icon.png` gets the About icon in the job's checkout so that it can be bundled. It checks:

| Check | What it reads |
|---|---|
| UserDefaults | `stopwatch`: Start, Lap, Cmd-Q, `defaults read dev.boink.Stopwatch`, a second launch shows `Lap 1`; a value written with `defaults write` shows at the start; Reset removes it |
| App Transport Security | `http_fetch`: the plist has no `NSAppTransportSecurity`. A fetch of `http://127.0.0.1:PORT` (an IP literal, which ATS allows) and of `http://boink-ats.test:PORT` (a name in `/etc/hosts`) against a local `python3 -m http.server`; the badge and the status are read |
| Storage of another process | `sync`: `defaults write` of the app's domain, and of the suite named by `BOINK_STORAGE_SUITE`, while the app runs; the text of the key changes at once, and both keys of one write change; a block removed and mounted again still hears it |
| Lock files | `sync`: `Hold` takes the lock `k` as a `flock` file under `~/Library/Application Support/boink-app/boink-locks`; another process cannot take it; a waiter that is canceled while it polls takes nothing; the lock is free after `Release` |
| Deep links | `nav` bundled with `URL_SCHEME=boinknav`: LaunchServices lists the scheme; `open boinknav://posts/3?x=1` starts the app at that route; a second link while it runs is a push the app hears; a link with a user in it is dropped |
| Quarantine | `about` copied, `xattr -w com.apple.quarantine`, then `spctl --assess` and `open`: does the app start, and what does the log say |

Each command returns 1 when its result is wrong or missing (an app that was never built is missing). The builds, the launch smoke and the UserDefaults check gate the job; App Transport Security, quarantine, the storage, lock and deep link checks and the captures give a `::warning` and do not fail the job. All of them run even when an earlier one failed, and a step that times out counts as failed (`scripts/macos-outcomes.sh`). What they saw is in the job summary. Artifacts hold logs and screenshots only (7 days). A check that cannot prove something on a hosted runner (a TCC prompt, a file panel, audio) is not a check here.

### What the runner checks do not cover

The checks drive the release app from outside (System Events, `osascript`, `pbpaste`) and the test build from inside. They read what the app exposes, not what a person sees. Four things are not verified by a person: how the menu bar renders, focus rings, live window drags, and IME input (marked text and the candidate window).

## Runner check of an outside user's build

The `outside` section builds the release host in the checkout with Xcode, copies only what a user would get (the platform with its `libhost.a`, `packages/`, two examples, the `boink` and `roc` binaries, the sysroot script; no `.git`, tests, `.tmp` or docs) into a directory outside the checkout, selects the Command Line Tools with `xcode-select`, and builds `counter` and `stopwatch` there (`scripts/macos-outside.sh`). Variant (a) makes the `.tbd` stubs and the sysroot in that directory from the CLT SDK. Variant (b) uses no Apple tools (a clean environment, `DEVELOPER_DIR` pointing nowhere) and takes the stubs from the checkout's build: it is measured only, since a release that ships stubs of one SDK is a decision for the release. It also runs `scripts/macos.sh typecheck` with the CLT's Swift, which shows whether the host compiles with the older compiler. Variant (a) gates the job; variant (b) and the typecheck give a `::warning`.

This section measures what a checkout's own files give. The `release-bundle` section builds `counter` from the platform bundle alone, with no SDK (`scripts/release-macos.sh check`). A `boink` or `roc` binary downloaded with a browser is quarantined and not notarized, so Gatekeeper blocks it in Terminal.

## Runner check of Safari (the web examples)

The `safari` section runs the web `hydrate` and `await` examples in the Safari of the runner image, which is the Safari half of row BR1. It runs `sudo safaridriver --enable`, builds the web host and the two apps (as `scripts/spec-web.sh` does), writes the canonical step lines of `examples/hydrate_l3/specs/hydrate.scm` and `examples/await_l3/specs/await.scm` with `tests/spec/emit.roc --host web`, serves the apps with `platforms/web/www/serve.mjs`, and runs the lines through W3C WebDriver (`scripts/safari-spec.py`: plain `urllib`, no pip; the same client can drive geckodriver with `--browser firefox`). It compares the verdict lines with the specs' `.verdict` goldens with `scripts/spec-verdict.sh`, as the other runners do. Playwright is not used because its WebKit is not Safari. The job summary shows the Safari version and the result of the feature check: `typeof WebAssembly.Suspending` and `typeof WebAssembly.promising` with no flag set (JSPI is on by default in Safari 27 by the documentation; this shows it). SafariDriver has no console-log endpoint, so a page error is not read; the runtime's own checks (`expect-law`, `expect-hydrated`) are in the specs. Only the steps of those two specs are implemented, and a step the client lacks fails the spec with "not implemented". The driver's start and both verdicts gate the job; JSPI off or absent is printed, not a failure.
