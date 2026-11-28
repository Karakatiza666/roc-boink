# The macOS platform

`main.roc` and `Host.roc` (the Roc interface), `engine/` (the Zig engine adapter with the C ABI of `boink_engine.h`), `host/` (the Swift backend). Background: `docs/BOINK_MACOS_HANDOVER.md`, `UPSTREAM.md`.

## Linux test target (decision O1, step M0)

A `.boink` macOS app also builds for `x64glibc` (an archive of the app alone). It links with the Linux test host `engine/linux_host.zig`: the same `root.zig`, adapter and engine, with a recording sink in place of the Swift host. The sink keeps the node tree of the records and counts them. Use it for engine, hole-count and dump checks; the Mac runners check only the Swift layer.

| Command | What it does |
|---|---|
| `tools/zig/zig build macos-linux` | the host library into `zig-out/macos-linux/libhost.a` |
| `tools/zig/zig build macos-linux-test` | `counter_tpl` and `todos_tpl` with `boink build --target=x64glibc`, linked with the host, run on `tests/macos/<app>.steps`; the transcript must equal `tests/macos/<app>.out` |
| `tools/zig/zig build macos-linux-test -Dmacos-update` | write the transcripts to `tests/macos/<app>.out` (read the diff before you commit) |

By hand: `zig-out/bin/boink build --target=x64glibc --output=app.a examples/macos/counter_tpl/app.roc`, `tools/zig/zig cc -o app zig-out/macos-linux/libhost.a app.a`, `./app tests/macos/counter.steps`.

Step verbs (the header of `linux_host.zig` has the full list): `start`, `click LOC`, `fill LOC "TEXT"`, `toggle LOC`, `choose LOC "TITLE"`, `submit LOC`, `send EVENT LOC "DATA"`, `advance MS` (the fake clock fires due timers), `dump` (the tree as S-expressions, structure only, no sizes: decision O5), `render`. A locator is `TAG`, `TAG "TEXT"`, with an optional `@N`. After each step the transcript has an `=` line: records by kind, then `views` (elements made and still there at the batch end, C1), `calls` (hole calls) and `blocks` (mounted blocks).

## The Swift host's step mode (step M2)

The test build of the Swift host runs the same step lists on a Mac, on the real AppKit applier (`host/Applier.swift`), and prints the same transcript. `views` there counts the elements made in the step that have an AppKit view at its end (a list row has one once the table has shown it). The release build has none of it: the step mode is `host/test/Steps.swift` and the `#if BOINK_TEST` parts, with the test variant of the engine (`zig build macos-engine -Dmacos-test-entries`: `engine/test_root.zig`, `engine/boink_engine_test.h`).

| Command (on a Mac) | What it does |
|---|---|
| `scripts/macos.sh host test` | the test build of `targets/arm64mac/libhost.a` (`targets/arm64mac/variant` says which build it is) |
| `scripts/macos.sh build counter_tpl` | the app against it |
| `scripts/macos.sh app counter_tpl` | the app with `BOINK_STEPS=tests/macos/counter.steps`: the transcript into `.tmp/macos/counter_tpl.out`, diffed against `tests/macos/counter.out`, and a screenshot `.tmp/macos/counter_tpl.png` (`BOINK_SHOT`; for a person, not compared) |

The workflow's `apps` job runs this for each `app NAME` line of `ci/macos-jobs`.
