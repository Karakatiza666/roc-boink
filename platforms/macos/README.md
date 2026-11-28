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
