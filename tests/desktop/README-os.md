# Desktop platform tests on macOS and Windows

Milestone M7 (`docs/gpu/blitz-design.md` 12, M7) made the host build for macOS and Windows,
but no Mac or Windows machine was available: these runs have **never been done**. Each is
one command. Report what fails; a failing harness script leaves its output next to the
expected one.

## macOS (Apple Silicon or Intel, macOS 11 or later)

Needs: the Xcode command line tools (`xcode-select --install`, for the SDK's `.tbd` stubs),
rustup with the stable toolchain (`rustup component add llvm-tools` for the crt check),
python3, git, and this repository with `tools/roc/roc` and `tools/zig/zig` in place: the
macOS builds of the pinned versions (Roc nightly in `.roc-version`, Zig 0.17.0; see
`scripts/fetch-tools.sh`, which downloads the Linux ones only).

```sh
# The M3 headless suite and the rest of `test` (the host, the Rust unit tests incl. the
# scheduler's fibers and stack guard, the M0 scripts, the crt check, sched, fiberpf,
# scripted, the harness scripts against their expected outputs and goldens, net, real):
scripts/desktop.sh test

# The window smoke checks (a window opens, paints, closes itself; nothing is injected):
scripts/desktop.sh window
scripts/desktop.sh windows

# Accessibility over the macOS Accessibility API (System Events from JXA). The terminal
# needs System Settings > Privacy & Security > Accessibility first:
scripts/desktop.sh a11y
```

By hand, once: Cmd+Q in `scripts/desktop.sh run examples/desktop/windows.roc prefs` must run
the main window's `on_close` (the "closes" count goes up, the app stays), and in the counter
must end the app. Also try a live resize of a window with a running timer (the todos
example): no crash, and the exit line reports no deferred entries.

## Windows (x86_64, Windows 10 1809 or later)

Nothing to install. On Linux:

```sh
rustup target add x86_64-pc-windows-gnullvm
scripts/desktop.sh windows-bundle
```

That writes `.tmp/desktop/boink-desktop-windows-tests.zip`. Copy it to the Windows machine,
unzip it, and in PowerShell in the unzipped `boink-desktop-windows-tests` folder:

```powershell
# All steps: the scheduler's unit tests, the headless harness scripts (the M3 suite and
# later), the window smoke checks and the UI Automation check:
powershell -ExecutionPolicy Bypass -File run.ps1

# One step: sched, ui, window or uia
powershell -ExecutionPolicy Bypass -File run.ps1 -Step ui
```

Failures leave output in `out\` (a harness script's stdout and stderr; pixel goldens'
actual images in `out\actual\`). Send back `out\` and the console text.

## AArch64 Linux

```sh
scripts/desktop.sh test && scripts/desktop.sh windows && scripts/desktop.sh a11y
```

`scripts/desktop.sh cross aarch64-unknown-linux-gnu` on x86_64 Linux links the counter
(`.tmp/desktop/cross/aarch64-unknown-linux-gnu/counter`) and the scheduler's tests
(`boink-sched-tests` there) to copy over and run, if building on the device is too slow.

## Not covered by these runs

Clipboard and file dialogs (the harness fakes them), processes with real children on
Windows (`real` is part of `test`, which runs on macOS only), file watches (polled off
Linux), and arm64 Windows (not built: corosensei has no support yet).
