# The plugin runner on macOS, Windows and arm64 Linux

Status: P1 to P11 are built (sections 7.2, 10 and 11 say what differs from the plan). The owner answered the questions of section 13. The two designs of section 12 are not decided.

Request: "Build.roc should work on Windows and MacOS, too". Today an app with a `Build.roc` builds only on x86_64 Linux. boink itself is released for five targets, so on four of them `boink build` stops at the plugin runner.

## 1. Summary

| Point | Proposal |
|---|---|
| Targets | x64mac, arm64mac, x64win, and arm64musl in the same work (section 3) |
| Host | One host source, `platforms/plugin/host/`, built by Zig on Linux for each target. No C library on any target. A small system layer per OS: read stdin, write stdout and stderr, get pages, exit |
| Start code | Zig's own start code (as the boink tool host does), not the hand-written x86_64 `_start` |
| Roc link | roc links the runner with its own linkers, as for the boink tool: static PIE on Linux, `libSystem.tbd` on macOS (no SDK), lld-link `/nodefaultlib` and a shipped `kernel32.lib` on Windows |
| Target pick | A new file `zig/boink/src/roc_target.zig` is the one place that names the Roc target of this system. boink always passes `--target=` to roc |
| Cache | The key gets the Roc target name. The runner file is `runner` (`runner.exe` on Windows) |
| Release | `roc-boink-plugin` holds `targets/<t>/libhost.a` for the five targets, and `kernel32.lib` for x64win |
| Tests | Linux CI: host builds, cross links of a real `Build.roc` for each target, file format checks. Native runs: a new manual workflow (arm64 Linux, Windows) and a new job of `macos.yml` |
| Static export | In this work, step P11 after P7 (section 11). The export hosts are in the normal `roc-boink-web` bundle |

## 2. How it works today

Facts from the source of master 155537bb.

| Part | File | What it does |
|---|---|---|
| API package | `packages/plugin/` (`BoinkPlugin.roc`, `Build.roc`, `Web.roc`) | The types that a `Build.roc` and a plugin use. Pure Roc |
| Platform | `platforms/plugin/main.roc` | `requires { build : Build }`. Its Roc loop reads one request line, answers one reply line (`configure`, `transform`, `load`, `update`, `web`, `finish`). `targets` has `x64musl` only: `inputs: ["libhost.a", app]`, `output: Exe` |
| Hosted functions | `platforms/plugin/Host.roc` | `read_line!`, `write_line!`. Nothing else: no files, no processes, no clock |
| Host | `platforms/plugin/host/main.zig` (309 lines) | No C library. Own `_start` (x86_64 asm), own static PIE relocation (`std.pie.relocate`), own allocator over `mmap` with a 1 GiB cap (`mem_max`), `read(0)`, `write(1)`, `write(2)`, `exit_group`. A comptime check stops any target but x86_64 Linux |
| Host build | `build.zig` step `plugin-host` | A static library for `x86_64-linux-none`, `ReleaseSafe`, `pic`, `strip`, compiler_rt bundled, into `platforms/plugin/targets/x64musl/libhost.a` |
| Runner build | `zig/boink/src/runner.zig` `buildRunner` | Checks that `targets/x64musl/libhost.a` is beside a path platform (line 785). Runs `roc version`, computes the key, then `roc build --specialize=yes --opt=speed --output=<dir>/runner.part Build.roc` under a lock file, then renames `runner.part` to `runner` |
| Runner store | `runner.zig` `key` | `<app dir>/.boink/<app>/runner/<key>/runner`. The key has `Build.roc`, the opt level, roc's version, boink's version and hash, `cpu.arch`, `os.tag`, the header locations, and every source file (each `.roc` and each `libhost.a` under a path package) |
| Runner use | `runner.zig` `Runner` | `std.process.spawn` with three pipes. `Io.File.MultiReader` on stdout and stderr with a deadline per request (10 s), an output cap (64 MiB), `Child.kill` on a limit. The same code runs `Exe` plugins, with a clean environment (`PATH` and `BOINK_*` only) |
| Protocol paths | `folders.zig` `Walk` | The `file` of a request is built with `/` on every OS. Good for Windows already |
| Export host | `platforms/web/host/export.zig`, `platforms/web/export.roc` | The plugin host with the web host's names. x64musl only. `main.zig:1203` `canExport` is true on x86_64 Linux only; `main.zig:2060` adds `--target=x64musl` |
| Release | `scripts/release-plugin.sh` | Reads the target names from `main.roc` `targets`, copies each `libhost.a`, normalizes it, bundles `roc-boink-plugin` and `roc-boink-plugin-api` |

Text that says Linux x64 only: `docs/GUIDE.md` (section Plugins, the paragraph on release URLs), `platforms/plugin/package.toml` (tags `linux`, `static`), the doc comments of `platforms/plugin/host/main.zig`, `platforms/plugin/main.roc` and `build.zig`, `docs/RELEASING.md` (plugin section), `dev.zig` `no_export`.

The host only moves lines. Every hook is pure Roc. So a port of the host is small: memory, three file handles, exit, and the entry.

### What the repository already does for other targets

| Thing | Where | What we can reuse |
|---|---|---|
| boink tool hosts for x64musl, arm64musl, x64mac, arm64mac, x64win | `build.zig` `boink_tool_targets`, step `boink-tool-host` | The target table with Zig queries (macOS minimum 11.0, x64win `abi = .msvc`, `pie` for Linux). The loop that writes `targets/<t>/libhost.a` |
| Windows import libraries | `scripts/boink-tool-win-libs.sh` | Makes `kernel32.lib` and `ntdll.lib` from Zig's mingw-w64 `.def` files with `zig dlltool`. It takes an output directory |
| Windows entry | `platforms/boink-tool/host/main.zig` | roc's lld-link wants `mainCRTStartup`; the host exports it and calls Zig's entry |
| macOS link with no SDK | `scripts/boink-tool-mac.sh` | roc links arm64mac with its own lld and `libSystem.tbd`. The output has a valid ad-hoc signature. The self-test proves this from a link on Linux (`scripts/macho-adhoc-check.py`) |
| PE import check | `scripts/pe-imports.py` | Checks that an `.exe` imports only the named DLLs |
| Native runs | `.github/workflows/boink-tool-targets.yml` (jobs `arm64musl`, `x64win`), `macos.yml` job `boinktool` | Runner setup: the pinned roc for linux_arm64 and Windows, Git Bash, python3, the archived boink of that runner |
| Roc target of a DVUI build | `zig/boink/src/dvuigpu.zig` `target` | A switch on `builtin.os.tag`. It names glibc and mingw targets, because the DVUI host needs a C library. The plugin host does not, so it must not share that switch |

### The Roc pin (nightly 12-16)

`roc build --help` of the pin lists `x64musl`, `arm64musl`, `x64mac`, `arm64mac`, `x64win`, `arm64win`, `x64mingw`, `arm64mingw` and more. "Defaults to native target with musl". The boink tool links on all five of our targets with this pin (TL1, 0.0.9). `docs/gpu/roc-compiler-bugs.md` has no row for a macOS or Windows link bug. Known points:

| Point | Source | Effect here |
|---|---|---|
| roc fails on `\\?\` cache paths on Windows | `docs/RELEASING.md` (Talon 0.0.5) | boink must give roc plain paths: no `\\?\` prefix from a real-path call |
| `--opt=speed` segfault of the runner that draws Mermaid diagrams (plugins/markdown) | `runner.zig` `runnerOpt` | The same work-around on every target. Must be tested on each, because a codegen bug can differ per arch |
| roc's lld-link makes a console executable | `docs/gpu/blitz-design.md` | Good for us: the runner is a console program with pipes |

## 3. Targets

| Target | Zig query | roc link | Inputs of `main.roc` | Group |
|---|---|---|---|---|
| x64musl | x86_64-linux-none, pie | static PIE | `libhost.a`, app | today |
| x64mac | x86_64-macos 11.0 | lld, `libSystem.tbd` | `libhost.a`, app | asked |
| arm64mac | aarch64-macos 11.0 | lld, `libSystem.tbd`, ad-hoc signature by roc | `libhost.a`, app | asked |
| x64win | x86_64-windows-msvc | lld-link `/nodefaultlib` | `libhost.a`, app, `kernel32.lib` | asked |
| arm64musl | aarch64-linux-none, pie | static PIE | `libhost.a`, app | same gap, in this work |

arm64musl is the same work as x64musl plus one arch. It costs one row and one CI job. The request did not name it. The owner put it in this work (Q1).

Not in scope: arm64win, x64mingw, BSD. boink is not released for them. The design leaves a row in the table for each, so a later step adds them with no new structure.

x64win or x64mingw: the boink tool uses x64win, and its host links with no C library there. x64mingw would let roc bring Zig's mingw files, so `kernel32.lib` would not ship, but nothing in the repo links a no-libc host on x64mingw yet. Decided: x64win (Q2).

## 4. The host per target

### 4.1 Structure

| File | Content |
|---|---|
| `platforms/plugin/host/main.zig` | The Roc ABI (`roc_alloc`, `roc_dealloc`, `roc_realloc`, `roc_dbg`, `roc_expect_failed`, `roc_crashed`), the line buffer, `roc_read_line`, `roc_write_line`, `fail`, the allocator over pages. No OS call. `pub fn main` for Zig's start code |
| `platforms/plugin/host/sys.zig` | `read(buf) isize`, `write(stream, bytes)`, `pages(len) ?[*]u8`, `unpages(p, len)`, `exit(code) noreturn`, `stackLimit() ?usize`, `runThread(size, f) bool`. A `switch (builtin.os.tag)` to one of the three files below. `runThread` is `std.Thread` on Linux and macOS; Windows has its own |
| `platforms/plugin/host/sys_linux.zig` | `std.os.linux` syscalls, as today |
| `platforms/plugin/host/sys_macos.zig` | `extern "c"` `read`, `write`, `mmap`, `munmap`, `_exit`, `getrlimit` from libSystem (roc links `libSystem.tbd`). Zig links libc on macOS in all cases, so these are the declarations of `std.c` |
| `platforms/plugin/host/sys_windows.zig` | kernel32: `GetStdHandle`, `ReadFile`, `WriteFile`, `GetLastError`, `VirtualAlloc`, `VirtualFree`, `ExitProcess`, `CreateThread`, `WaitForSingleObject`. `ERROR_BROKEN_PIPE` from `ReadFile` is the end of the input |

The protocol, the memory cap (1 GiB) and the exit codes (0, 3 crash, 4 memory) stay the same on every target.

### 4.2 Start code

Today the host has its own `_start` in x86_64 asm and applies its own relocations. That is one more asm block per arch and nothing for macOS or Windows.

| Option | Per target work | Risk | Proposal |
|---|---|---|---|
| A: keep own entry | asm `_start` for aarch64; `main` for macOS; `mainCRTStartup` for Windows | Three hand-written entries, no TLS set up, so no thread | no |
| B: Zig's start code, as `platforms/boink-tool/host/main.zig` | `pub fn main` in the library root; `pie = true` on Linux; on Windows an own `mainCRTStartup` (P6: see below) | Proven on all five targets by the boink tool with the same pin | yes |

With B the host does not need `relocate` and the naked `entry`. The comptime check for x86_64 Linux goes away. A test binary still has the test runner's entry.

Windows (found in P6): Zig's Windows start code (`WinStartup` in `std/start.zig`) ends with `ntdll.RtlExitUserProcess`, and `std.Thread` on Windows calls `NtCreateThreadEx`. The boink tool imports ntdll, so it can use them; the runner must import kernel32 only. So on Windows the host exports its own `mainCRTStartup`, which starts the Roc thread with kernel32 `CreateThread`. A root declaration `wWinMainCRTStartup` stops `std/start.zig` from exporting its entry. The host has no `threadlocal` variable, so it does not need Zig's TLS directory (`os/windows/tls.zig`).

### 4.3 The stack

| OS | Main thread stack |
|---|---|
| Linux | the soft `ulimit -s`, usually 8 MiB |
| macOS | 8 MiB |
| Windows | 64 MiB reserved (`SizeOfStackReserve` 0x4000000 in the runners that roc links; found in P6) |

A plugin with deep recursion (the markdown parser, mermaid) can overflow on Windows where it passes on Linux. Decided (Q3): the host runs `roc_plugin_main` on one thread with a stack of at least 8 MiB on every target, so all OSes have the same lower limit. 8 MiB keeps today's Linux limit. Zig's start code sets up TLS, so `std.Thread` works with no C library on Linux. A stack overflow ends the runner with no reply; boink already reports that as PLUGIN CRASH with the exit status.

| Point | Rule (P2, and the stack fix after P4) |
|---|---|
| Size | `stackSize` in `main.zig`: the larger of 8 MiB and the soft `RLIMIT_STACK`, when that limit is finite (Linux, macOS). `ulimit -s unlimited` gives 8 MiB. Windows has no such limit: 8 MiB |
| Why the soft limit | The old runner ran Roc on the main thread, so `ulimit -s 65536` gave 64 MiB. A user who sets a large limit for a deep plugin keeps it |
| Thread | Linux: `std.Thread` (an `mmap` stack, one guard page). macOS: `std.Thread` over `pthread_create` of libSystem. Windows: kernel32 `CreateThread` with the size as a reservation (no ntdll, section 4.4) |
| Guard | One guard page is enough: Roc 12-16 emits stack probes. Seen in the disassembly of linked runners: `--opt=speed` (LLVM) has inline probes (`sub rsp,0x1000` and a store, on x86_64; `sub sp, sp, #1, lsl #12` and `str xzr` on aarch64), and `--opt=dev` has a probe loop in each frame over 4 KiB. So a large frame never jumps over the guard page. Windows code has `__chkstk` from LLVM in any case |
| Tested by hand (x64musl, a plugin with recursion that is not a tail call) | depth 400,000 passes at 8 MiB; depth 1,000,000 ends with SIGSEGV (exit 139) at `ulimit -s 8192` and passes at `ulimit -s 65536`; depth 2,000,000 passes at 64 MiB |
| Zig's start code | `std_options` turns off the segfault handler and the signal stack (`enable_segfault_handler = false`, `signal_stack_size = null`). `platforms/web/host/export.zig` re-exports `std_options` and `main` |

### 4.4 Windows details

| Point | Rule |
|---|---|
| Entry | `mainCRTStartup` of the host (section 4.2), not Zig's start code. The runner is a console program (Subsystem CUI) |
| Imports | `kernel32.dll` only. `zig build plugin-host` makes `platforms/plugin/targets/x64win/kernel32.lib` with `scripts/boink-tool-win-libs.sh <dir> kernel32` (P6 added the list of libraries; with no list it makes kernel32 and ntdll, as before). build.zig makes one for each `.lib` input of an enabled row |
| Symbols that MSVC-ABI code can need | `__chkstk` (big stack frames) and `_fltused` (float code) come from the compiler_rt that the host bundles. compiler_rt exports a weak `_fltused` for Windows with no C library (`lib/compiler_rt.zig`), so the host does not export one. P6: `examples/docs_md` (markdown and mermaid, with `F64`) links for x64win at `--opt=dev` and at `--opt=speed`, and imports kernel32.dll only |
| Line ends | The host calls `ReadFile` and `WriteFile`, no C runtime, so no text mode and no CR is added. A line ends at `\n`. boink writes `\n` only |
| A `Build.roc` with CRLF | `headerLocations`, `pinSites`, `useAt`, `webAt` split on `\n`. Each must ignore a `\r` at the end of a line. Unit tests with CRLF text. P7: only `pinSites` had a fault (`quoted` did not skip a `\r` between `sha256:` and its value on the next line); the others already gave the same results |
| Paths to roc | Plain absolute or relative paths, never `\\?\`. A path from `realPathFileAlloc` is not given to roc. P7: `runner.zig` `rocPath` removes a `\\?\` prefix (`\\?\UNC\` becomes `\\`) from the two paths of `roc build` (`Build.roc` and `--output=`) |
| Exe suffix | The runner is `runner.exe` (`roc_target.zig` `runnerName`). roc gets `--output=<dir>\runner-part.exe`, then boink renames it to `runner.exe`. `std.process.spawn` then gets a name with `.exe`, so no `PATHEXT` search. On Linux and macOS the part file is now `runner-part` (it was `runner.part`) |
| Rename | A virus scanner can hold a new `.exe` for a short time. On Windows the rename tries again every 50 ms for up to 2 s on `AccessDenied` and on `FileBusy` (Zig's error for a sharing violation, after its own short retries; found in P7). Then one line names both files and the error, and the build stops |
| Lock file | `createFile(.lock = .exclusive)` works on Windows in Zig. The lock goes with the process, as on Linux |
| A runner in use | Windows cannot delete a running `.exe`. A new key has a new directory, so a build never writes over a running runner. Any later clean-up of old keys must skip a file it cannot delete |
| Long paths | The runner path is `<app>\.boink\<app>\runner\<16 hex>\runner.exe`, about 50 characters more than the app directory. Zig uses NT paths, so boink is not limited. roc's lld-link and the roc cache can be. A test with a deep app directory (200 characters) on the Windows runner |
| Kill | `Child.kill` is `TerminateProcess`. Same messages |
| Plugin paths (`plugin_path.zig`) | The text rules stay: a plugin path has `/` only, no `\`, no drive letter. The app directory on Windows is a real path such as `C:\a\app`. `resolve` joins with `std.fs.path` (the separator of the system) and goes up with `dirname`, so it works there. `under` (is a real path below the app?) took `\` as a separator only where `std.fs.path.isSep` does; P7 made it `underOn(windows, ...)`, so its unit tests for Windows paths (drive, drive root, UNC, a `/` from a join) and for POSIX paths (`\` is a character of a name) run on Linux. The real paths both come from the system, so the compare keeps the case |
| Pipes and the deadline | `Io.File.MultiReader` with a deadline uses `Io.Batch`; Zig 0.17 has Windows pipe support in `Io.Threaded`. Not yet used by boink on Windows with a timeout: the unit test "runner errors" skips Windows (it uses `/bin/sh`). The native smoke test (section 7) must cover a time limit |
| Exe plugins | Out of the host, but on the same path. The clean environment has `PATH` and `BOINK_*` only. Many Windows programs fail without `SystemRoot`. Decided (Q4): on Windows also keep `SystemRoot`, `WINDIR`, `TEMP`, `TMP`, `PATHEXT`. P7: on Windows the names are compared with no case (Windows often has `Path`, not `PATH`; `keepVar` in `runner.zig`). An `Exe` entry names one file and one `sha256`, so a `Build.roc` with an `Exe` plugin is not portable across OSes. That stays a limit in this design |

### 4.5 macOS details

| Point | Rule |
|---|---|
| Link | roc links with its own lld and `libSystem.tbd`, no Xcode, no SDK (proven by `scripts/boink-tool-mac.sh`) |
| arm64 signature | Apple silicon stops an arm64 executable with no signature. roc's linker writes an ad-hoc signature (the boink tool self-test checks it with `macho-adhoc-check.py`). boink does not sign. The rename of `runner-part` to `runner` keeps the bytes, so the signature holds |
| Quarantine | The runner is made on the user's Mac by roc, not downloaded, so it has no `com.apple.quarantine` attribute and Gatekeeper does not check it. `libhost.a` comes in a Roc bundle; it is an input of the link, not run |
| Notarization | Not needed for a local executable that has no quarantine attribute. No Apple account is needed for the release |
| x64mac | Runs on an Intel Mac or under Rosetta. Same host source |
| Minimum macOS | 11.0, as the boink tool host (`os_version_min` in the Zig query, and the `minos` that roc writes) |
| Entry | Zig's start code exports `main`; roc's lld writes `LC_MAIN`. libSystem calls `main` |
| Checks of P5 (`plugin-cross.sh`) | Both runners of both apps link. Mach-O cpu type, `MH_EXECUTE`, `LC_MAIN`, and `/usr/lib/libSystem.B.dylib` the only dylib. arm64mac: `macho-adhoc-check.py` passes. The disassembly of the arm64mac `docs_md` runner has the stack probes of section 4.3 |

### 4.6 Linux arm64

The Linux system layer is generic in `std.os.linux`. With Zig's start code (option B) nothing is x86_64 only. The runner is a static PIE, as on x64musl.

## 5. How boink picks the target

A new file, `zig/boink/src/roc_target.zig`, in the form of `app_path.zig`: one place, its own unit tests, and a mutants test. It is the only file of `zig/boink/src` that may name a plugin host target.

| Name | What it gives |
|---|---|
| `Row` | `{ name, os, arch, exe_suffix, inputs }`. The table has the five rows of section 3 |
| `host() ?Row` | The row of the system boink runs on (comptime from `builtin.os.tag` and `builtin.cpu.arch`). Null on any other system |
| `runnerName(row)` | `runner` or `runner.exe` |
| `hostPath(a, platform_dir, row)` | `<platform_dir>/targets/<name>/libhost.a` |
| `targetArg(a, row)` | `--target=<name>` |

Users:

| Place | Change |
|---|---|
| `runner.zig` `buildRunner` (line 785) | `hostPath` in place of `targets/x64musl/libhost.a`. `targetArg` added to the `roc build` arguments. `runnerName` for the file in the store. On a system with no row: one line, "boink: the plugin runner has no host for <os> <arch>", and the build stops |
| `runner.zig` `key` | The row name in the key, beside `cpu.arch` and `os.tag` (so a host ABI change of the table gives new keys) |
| `runner.zig` `rocFiles` | Hashes `targets/<own target>/libhost.a` only, not the hosts of other targets, so a new host of x64win does not rebuild the runner on Linux |
| `main.zig:2060` (export) | P1: the literal moves to `roc_target.zig` as `export_target`. P11: `targetArg(host())` in place of it (section 11) |
| `build.zig` | The plugin host loop reads the same table (`@import("zig/boink/src/roc_target.zig")`, data only, no `builtin` of the build machine). So a target added to the table is built and checked |

Tests against a local regression:

| Test | What it catches |
|---|---|
| Unit tests of `roc_target.zig` | Each row: name, suffix, inputs. `host()` on the test machine is x64musl in CI |
| `tests/boink/roc_target_mutants.py` (as `app_path_mutants.py`) | Each mutant (a wrong suffix, a row left out, `host()` that always gives x64musl) must fail the unit tests |
| A source check in the same script | No file of `zig/boink/src` but `roc_target.zig` holds `targets/x64musl` or `--target=x64musl` |
| A check of `platforms/plugin/main.roc` | Its `targets` names are the table's names, and each lists the table's inputs |

## 6. Cache of runners per target

| Point | Rule |
|---|---|
| Store | `<app dir>/.boink/<app>/runner/<key>/runner` (`runner.exe` on Windows) |
| Key | As today plus the Roc target name. One app directory that two systems share (a checkout on a network drive, WSL and Windows) gets two keys, never a runner of the other system |
| Lock | One build per key at a time, as today |
| The transform cache | It names the runner key (main.zig), so outputs of a plugin are stored per target. A plugin is pure, so outputs should be equal on each target. `--verify-plugins` checks it on one system only. A cross-target compare is a test (section 7), not a run-time rule |
| Old keys | No change. No clean-up is added by this design |

## 7. Tests

### 7.1 On Linux CI (each push)

| Test | Command (new or changed) | What it proves |
|---|---|---|
| Host builds | `zig build plugin-host` builds the five `libhost.a` and `kernel32.lib` | Each target compiles; the host unit test runs on the build machine |
| Cross links | `scripts/plugin-cross.sh` (new), step `plugin-cross` of `scripts/ci.sh`: `roc build --target=<t>` of the `Build.roc` of `examples/plugin` and of `examples/docs_md` (markdown, with float code) for each target. The opt level is boink's (`runnerOpt`): `--opt=dev` for `examples/docs_md`, which uses `plugins/markdown` | roc links each runner with the shipped inputs only. Missing symbols (`_fltused`, `__chkstk`) show here |
| Formats | the same script: ELF machine and no `PT_INTERP` (Linux), Mach-O cpu type and `macho-adhoc-check.py` (arm64mac), PE machine and `pe-imports.py <exe> kernel32.dll` (x64win) | The runner is the right kind of file and has only the imports we ship |
| x64musl run | `tests/plugin/run.sh` as today | No change on Linux x64 |
| CRLF and target unit tests | `zig build boink-test` (unit tests of `runner.zig`, `roc_target.zig`, mutants) | Section 4.4 and section 5 |

Not on Linux CI: wine (it does not prove a real Windows), qemu-user for aarch64 (not on the runners; the arm64 runner is free).

### 7.2 On GitHub runners (manual, `workflow_dispatch`)

| Job | Runner | Where | Steps |
|---|---|---|---|
| `hosts` | ubuntu-latest | new workflow `.github/workflows/plugin-targets.yml` | `zig build plugin-host`; the archived boink of arm64 Linux and x86_64 Windows (`scripts/release-tools.sh build-one`); upload |
| `arm64musl` | ubuntu-24.04-arm | same workflow | the pinned roc for linux_arm64; `scripts/plugin-smoke.sh` |
| `x64win` | windows-latest, Git Bash | same workflow | the pinned roc for Windows, python3; `scripts/plugin-smoke.sh`; a deep app directory case |
| `plugin` | macos-15 (arm64) | `macos.yml`, a name `plugin` in `ci/macos-jobs` | the hosts from Linux or built on the Mac; `scripts/plugin-smoke.sh` for arm64mac; x64mac under Rosetta when present, else link only |

`scripts/plugin-smoke.sh BOINK ROC OUT` (new, bash that runs on Linux, macOS and Git Bash):

| Case | Expected |
|---|---|
| `boink build` of a copy of `examples/plugin` | the wasm; one runner in the store, with the right name |
| the same again | the runner is used, not built (no `roc build` in the log) |
| a copy of `examples/docs_md` | its pages, equal byte for byte to the files that the Linux x64 job made (artifact) |
| a `Build.roc` with CRLF line ends | same result |
| a plugin that crashes | PLUGIN CRASH at the file |
| a plugin that loops (`BOINK_PLUGIN_TIMEOUT_MS=500`) | PLUGIN LIMIT, the runner is gone (no process left) |
| a plugin over the memory cap | PLUGIN LIMIT memory |
| deep recursion under the stack limit | passes on every OS (section 4.3) |

macOS runners are scarce: the `plugin` job runs only when `ci/macos-jobs` names it, as the other Mac jobs.

As built (P8):

| Point | As built | Difference from the plan above |
|---|---|---|
| Script | `scripts/plugin-smoke.sh`, with no arguments; `BOINK`, `BANNER`, `SMOKE_PREBUILT` and `SMOKE_REF` in the environment; output in `build/plugin-smoke/` | It builds boink and the hosts itself on Linux and macOS |
| Exe plugin | `tests/plugin/exe/banner.zig`, a program. `tests/plugin/run.sh` keeps the shell script | Windows cannot start a shell script as a program |
| Path refusal | A plugin package that imports a file outside it (`PLUGIN PATH`), and a plugin that names the folder `../x` | Added |
| Stack | `tests/plugin/bad` has `deep N`: 100,000 calls pass, 4,000,000 calls end in `PLUGIN CRASH` | The plan had the pass only |
| Jobs of `plugin-targets` | `hosts`, `x64musl` (the control, it makes the reference pages), `arm64musl`, `x64win`. No inputs | `x64musl` added. Only Windows takes the files of `hosts` |
| macOS | Jobs `plugin-pages` (Linux x64) and `plugin` (macos-15) of `macos.yml`. No x64 runner: x64mac runs under Rosetta when present, else it links only | `plugin-pages` added for the byte compare |
| Run so far | Linux x64 on the development machine | arm64, macOS and Windows wait for the manual runs |

### 7.3 Release checks

`scripts/release-platforms.sh check` today builds a plugin copy on the release URLs on Linux x64. Add: for each other target, `roc build --target=<t>` of the same copy from the bundle (a link from an empty Roc cache) and the format checks of 7.1. Native runs of the release bundle stay in the manual workflow.

## 8. Release packaging

| Item | Change |
|---|---|
| `roc-boink-plugin` | `targets/{x64musl,arm64musl,x64mac,arm64mac,x64win}/libhost.a`, `targets/x64win/kernel32.lib`. `release-plugin.sh` already reads the targets from `main.roc`; it must also copy the extra inputs of a target (the `.lib` files) |
| Normalization | `release-normalize.py` handles ELF archives today. Mach-O and COFF members of a static library: as for the boink tool hosts (`release-boink-tool.sh` stages and normalizes all five) |
| Notices | `kernel32.lib` comes from mingw-w64 `.def` files: the notice that `roc-boink-tool` has for it. The host has no musl: the `musl` notice of `release-plugin.sh` can stay or go (Zig's compiler_rt ports) |
| Size | `libhost.a` with Zig's start code (local build, before normalization): x64musl 449,476 B and arm64musl 458,370 B at P3; 449,532 B and 458,418 B after the stack fix; x64mac 301,000 B and arm64mac 305,408 B at P5. At P6: x64musl 449,644 B, arm64musl 458,458 B, x64mac 301,472 B, arm64mac 305,464 B, x64win 623,964 B, `kernel32.lib` 376,510 B. Before P2 x64musl was 432,548 B. Estimate: the bundle grows about four times in raw size. Not measured. The growth is accepted (Q7). P9 adds a `perf/sizes.tsv` row for the bundle with no budget. The roc per-package default limit is 10 MB decompressed; the estimate is far under it |
| `package.toml` | tags: drop `linux`; add `macos`, `windows` |
| URLs and manifest | No change of form: one platform bundle for all targets, as `roc-boink-tool` |
| Build steps | `release-platforms.sh` `plugin_steps` stays `tools/zig/zig build plugin-host` (it builds all targets) |

## 9. Risks

| Risk | Effect | Check or plan |
|---|---|---|
| `_fltused` or another MSVC symbol is needed by plugin code | x64win link fails | Cross link of `examples/docs_md` in 7.1; the host exports `_fltused` |
| Windows 1 MiB stack | crash on Windows only | Section 4.3: own thread with a fixed stack |
| `MultiReader` deadline on Windows pipes not tried | time limit does not work, or a hang | The loop case of `plugin-smoke.sh` on the Windows runner. If it fails: a reader thread per pipe on Windows |
| roc on Windows and long or `\\?\` paths | roc fails to read or link | No `\\?\` from boink; the deep directory case |
| A codegen bug of the pin on aarch64 or Windows | a runner crash on that target only | The byte compare of `docs_md` pages against Linux x64 in 7.2 |
| arm64mac signature | the runner is killed at start (SIGKILL, no reply) | `macho-adhoc-check.py` on each cross link; the native job runs it |
| Virus scanner holds `runner.exe` | rename or first start fails | Retry for 2 s; then the message names the file |
| Bundle size | a bigger download for each app with a `Build.roc` on a release URL | Measure at P9; a `perf/sizes.tsv` row with no budget (Q7) |
| `Exe` plugins on Windows | a program fails with a clean environment | Keep the five Windows variables (Q4) |

## 10. Step plan

Each step is one commit on its own branch, sized for one agent. Lines are guesses, tests included.

| Step | What | Files | Lines | Needs | Test |
|---|---|---|---|---|---|
| P1 | `roc_target.zig`, its use in `runner.zig` (host path, `--target=`, key, `rocFiles`, runner name) and the export literal moved there. No new target yet: behaviour on Linux x64 is the same, except that roc now gets `--target=x64musl`, which is its default here | `zig/boink/src/roc_target.zig` (new), `zig/boink/src/runner.zig` (`buildRunner`, `key`, `rocFiles`), `zig/boink/src/main.zig` (line 2060 only), `tests/boink/roc_target_mutants.py` (new), `build.zig` (run the mutants in boink-test) | 250 | none | `zig build boink-test`, `zig build plugin-e2e` |
| P2 | Host split: `main.zig` without OS calls, `sys.zig`, `sys_linux.zig`; Zig start code; the fixed stack thread. Still x64musl only | `platforms/plugin/host/main.zig`, `platforms/plugin/host/sys.zig` (new), `platforms/plugin/host/sys_linux.zig` (new), `build.zig` (plugin-host: `pie`), `platforms/web/host/export.zig` (if a name moves) | 200 | P1 | `zig build plugin-host plugin-e2e boink-test` (export tests too) |
| P3 | arm64musl: the table row, `main.roc` target, host loop over the table in `build.zig` | `zig/boink/src/roc_target.zig`, `platforms/plugin/main.roc` (`targets` block only), `build.zig` (plugin-host loop) | 60 | P2 | host builds; cross link by hand |
| P4 | `scripts/plugin-cross.sh` and the ci step `plugin-cross` (for the targets that exist at that time) | `scripts/plugin-cross.sh` (new), `scripts/ci.sh`, `build.zig` (step `plugin-cross`) | 150 | P3 | the step passes for x64musl and arm64musl |
| P5 | macOS: `sys_macos.zig`, rows x64mac and arm64mac, `main.roc` targets | `platforms/plugin/host/sys_macos.zig` (new), `platforms/plugin/host/sys.zig`, `zig/boink/src/roc_target.zig`, `platforms/plugin/main.roc` (`targets`), `scripts/plugin-cross.sh` (Mach-O checks) | 120 | P4 | `plugin-cross` with Mach-O and signature checks |
| P6 | Windows host: `sys_windows.zig`, `mainCRTStartup`, `_fltused`, `kernel32.lib` from `boink-tool-win-libs.sh`, row x64win, `main.roc` target | `platforms/plugin/host/sys_windows.zig` (new), `platforms/plugin/host/sys.zig`, `platforms/plugin/host/main.zig`, `scripts/boink-tool-win-libs.sh` (only if it needs a lib list argument), `build.zig` (plugin-host makes the lib), `zig/boink/src/roc_target.zig`, `platforms/plugin/main.roc` (`targets`), `scripts/plugin-cross.sh` (PE checks) | 180 | P4 | `plugin-cross` with PE checks |
| P7 | Windows in boink: `runner.exe`, the rename retry, no `\\?\` to roc, CRLF in the `Build.roc` scanners, the Windows environment of `Exe` plugins (Q4) | `zig/boink/src/runner.zig` (`buildRunner`, `headerLocations`, `pinSites`, `useAt`, `webAt`, `exeEnv`), `zig/boink/src/plugin_path.zig` (`under`, found in P7), `tests/boink/plugin_path_mutants.py` | 150 | P1, P6 | unit tests with CRLF text and Windows paths; `boink-test` |
| P8 | Native runs: `scripts/plugin-smoke.sh`, `.github/workflows/plugin-targets.yml`, the `plugin` job of `macos.yml` and its name in `ci/macos-jobs` | `scripts/plugin-smoke.sh` (new), `.github/workflows/plugin-targets.yml` (new), `.github/workflows/macos.yml`, `ci/macos-jobs` | 300 | P5, P6, P7 | the workflow and the Mac job pass (manual runs) |
| P9 | Release: extra inputs per target in `release-plugin.sh`, normalization of Mach-O and COFF members, notices, `package.toml` tags, cross links in the release check, the `perf/sizes.tsv` row (no budget) | `scripts/release-plugin.sh`, `scripts/release-platforms.sh` (check part), `platforms/plugin/package.toml`, `scripts/release-normalize.py` (only if needed), `perf/sizes.tsv` | 120 | P5, P6 | `ci.sh release`; bundle sizes recorded in the report |
| P11 | Static export on every target (section 11) | section 11 | 270 | P7 | `boink-test`, `plugin-cross` with an export app, export cases of `plugin-smoke.sh` |
| P10 | Docs: GUIDE (Plugins), RELEASING (plugin section, size), CHANGELOG, doc comments of the host and `main.roc` | `docs/GUIDE.md`, `docs/RELEASING.md`, `CHANGELOG.md`, `platforms/plugin/host/main.zig` (doc comment), `platforms/plugin/main.roc` (comment) | 80 | P9 | none |

As built (P9):

| Item | As built | Difference from the plan above |
|---|---|---|
| Inputs | `plugin_targets` of `scripts/release-lib.sh` reads the enabled rows of `roc_target.zig`. `release-plugin.sh` stages the inputs of each row | The source is the table, not `main.roc`. `plugin_bundle_check` also checks that `main.roc` names each row |
| Normalization | `release-normalize.py` as it was: ELF, Mach-O and COFF members; `kernel32.lib` keeps its size | No change of the script |
| Notices | The `mingw-w64` section and `licenses/boink/mingw-w64-COPYING`; the musl section stays | none |
| Tags | `boink`, `plugins`, `build`, `linux`, `macos`, `windows` | `linux` stays, because Linux is a target. `static` is out: a macOS runner links `libSystem` |
| Release check | `plugin_bundle_check` and `plugin_cross_check` in `release-platforms.sh check` and `tests/release/platform_check_test.sh`, with mutants (a bundle without one file) | Not in `release-stages.sh`: it checks the web bundle only, and the plugin bundle is made after it |
| Size | 490,383 B compressed, 2,517,768 B expanded; row `bundle/roc-boink-plugin.tar.zst` of `perf/sizes.tsv`, recorded by hand. `perf-record.sh` keeps `bundle/*` rows | none |
| Mac job | Job `releases` of `macos.yml` also runs `scripts/macos-release.sh bundle-cli` (step `bundle-cli`, when `about` is selected; its gate step reads it) | Not a part of the plugin plan |

As built (P10): GUIDE (Plugins: the table of systems), RELEASING (plugin platform) and CHANGELOG. P11 was built after it (section 11).

Order: P1, P2, P3, P4 in a row. Then P5 and P6 can run in parallel (they touch the same `sys.zig` switch and the `targets` block: a small merge). P7 after P6. P8 needs P5 to P7. P11 after P7; its native cases go in `plugin-smoke.sh` of P8. P9, P10 last. Without arm64musl, P3 only adds the `build.zig` loop.

Total about 1900 lines, most of it tests and scripts. The host itself grows by about 250 lines.

## 11. Static export on the same plan (step P11)

Decided (Q5): static export is in this work, as step P11 after P7. Its hosts are in the normal `roc-boink-web` bundle.

Static export (`.export`) builds the app with `platforms/web/export.roc`, whose host (`platforms/web/host/export.zig`) is the plugin host plus stub names. Before P11 it was x86_64 Linux only: `EXPORT HOST` at `main.zig:1212`, `canExport` at `main.zig:1203`, the export target of `roc_target.zig`, the line `no_export` in `dev.zig:880`, and the `build.zig` step `export-host`.

| Part | Work after P2 to P6 | Files | Lines |
|---|---|---|---|
| Host | None in the source: `export.zig` imports the plugin host. `build.zig` `export-host` loops over the table | `build.zig` | 30 |
| Platform | `platforms/web/export.roc` `targets`: the four rows; `kernel32.lib` for x64win in `targets/export/x64win/` | `platforms/web/export.roc` | 30 |
| boink | `canExport` = `roc_target.host() != null`; `--target=` from `roc_target`; the export program `export` or `export.exe` (`main.zig:1199` `export_exe`); `EXPORT HOST` and `no_export` text for a system with no row | `zig/boink/src/main.zig` (`canExport`, `startExport`, line 2060), `zig/boink/src/dev.zig` (`no_export`) | 60 |
| Tests | `tests/boink/export_build` cases in `plugin-smoke.sh` for each native job; cross link of an export app in `plugin-cross.sh` | `scripts/plugin-smoke.sh`, `scripts/plugin-cross.sh` | 100 |
| Release | `roc-boink-web` gets `targets/export/<t>/libhost.a` for four more targets | `scripts/release.sh` (web bundle) | 30 |
| Docs | GUIDE (static export), the `EXPORT HOST` text | `docs/GUIDE.md` | 20 |

Cost: about 270 lines.

### An app without `.export` pays nothing in its output

The model of the owner: export is like a config option of SvelteKit. It is in the normal web platform artifacts, and a build that does not ask for it removes it at compile time.

| Point | How it holds |
|---|---|
| Link | Only a build with `.export` gives roc the export platform (`export/main.roc` of the bundle). Only that platform names `targets/export/<t>/libhost.a`. The app build of the wasm does not read these files |
| Shipped files | An export host is an input of a program that runs at build time on the developer's machine. It is not copied into the site |
| Output | For an app without `.export`, the output is the same as without these hosts |
| Cost | One download of the `roc-boink-web` package to the developer's machine. roc keeps it in its cache |

### Download size

| Item | Bytes | Source |
|---|---|---|
| `roc-boink-web` of 0.0.9 (`.tar.zst`, level 19), with the x64musl export host | 421,861 | the release build |
| x64musl export `libhost.a`, raw | 433,500 | local build, not normalized |
| The same, `zstd -19` (the level of `roc bundle` in the release) | 119,033 | measured on that file |
| Four more hosts, compressed | about 480,000 | estimate: four times the x64musl host |

So the download grows from about 0.4 MB to about 0.9 MB. The other four hosts are not built yet, so this is an estimate.

Measured at P11: the four new hosts and `kernel32.lib` add about 361 kB compressed and 2.06 MB expanded. The bundle is 904,547 B compressed (`perf/sizes.tsv`, row `bundle/roc-boink-web.tar.zst`). The CLI grew 384 B (6,360,040 B, budget 6,406,336 B).

A later option, if the download becomes important: put the export hosts in a bundle of their own, and fetch it at the first use of `.export`. That is more release work (about 150 lines). It is not in this work.

### As built (P11)

| Part | As built | Difference from the plan above |
|---|---|---|
| Hosts | `build.zig` `export-host` loops over the enabled rows of `roc_target.zig`; `placeImportLibs` makes `kernel32.lib` for both platforms. `export.zig` re-exports `wWinMainCRTStartup`, so the start code, the 8 MiB Roc thread and the system layer are those of the plugin host | none |
| Platform | `export.roc` has the five targets. `roc_target_mutants.py` checks its targets and inputs against the table | none |
| boink | `canExport` is `roc_target.host() != null`; `--target=` is that row; the program is `export` or `export.exe`. `export_target` is gone | none |
| Cross links | `plugin-cross.sh` also links the export program of `tests/boink/export_build/plain` for each target with `boink build --export --target=`, and checks its format | It takes boink as a second argument |
| Native cases | `plugin-smoke.sh`: `export` (the replies are `routes.txt`, a crash ends with 3), `site` (`boink build` of `tests/boink/site_export/app`) and `names` (the refusal of file names). The HTML files of `site` go into `pages.txt`, so they are compared with Linux x64 | `export_build/run.sh` itself does not run there (`ldd`, `timeout`) |
| Release | `release.sh` puts the inputs of each target into `export/targets/`, normalizes them (x64musl too) and runs `export_bundle_check`; `release-platforms.sh check` runs it again. `tests/release/platform_check_test.sh` has its mutants. The bundle has `licenses/boink/mingw-w64-COPYING` | The check is new in two places |

Not checked: no export program of a new target was run. A native run of the workflow and the Mac job does that. On macOS and Windows the file systems usually do not tell upper case from lower case. `export.zig` refuses, on each system, two URLs whose files differ only in case and a name that Windows cannot hold (EXPORT PAGE, `docs/design/static-export-design.md` section 8).

## 12. Coordination with open designs

The designs in this section are not decided. Their interfaces can change.

| Design | Where | State |
|---|---|---|
| Icons | `docs/design/icons-design.md`, branch `icon-font-design`, commit 05042be2a, section 3 | Undecided. It replaces the icon font design. `Need` and `Asked` are gone |
| npm packages | `docs/design/npm-packages-design.md`, branch `npm-packages-design`, fdb7b7e0a, and `js-components-design.md` (not written yet) | Undecided and open. This design does not plan on `boink npm pin` or `.boink/node_modules` |

The current proposal of the icons design:

| Point | Content |
|---|---|
| Hook | One optional hook `styles`, which runs after all templates |
| Types | `words` in `Config` and `Input`; `kind: Css` |
| All plugins | A second run of a hook in the same build when `deps` names a new file; `missing`; `warnings`; a rule for the paths that a plugin names |

A separate branch, `plugin-deps-path`, adds the path rule now (`zig/boink/src/plugin_path.zig`, `claimInput` in `main.zig`). This design does not touch these.

These changes are in what the runner says, not in how it is built or started. The host only moves lines, so a new request works on every target with no host change.

| File | This design | Icons | Conflict |
|---|---|---|---|
| `platforms/plugin/main.roc` | `targets` block only (P3, P5, P6) | new op in the loop | none: other parts of the file |
| `platforms/plugin/host/*.zig` | all (P2, P5, P6) | none | none |
| `packages/plugin/BoinkPlugin.roc` | none | `styles`, `words`, `kind`, `missing`, `warnings` | none |
| `zig/boink/src/runner.zig` | `buildRunner`, `key`, `rocFiles`, the `Build.roc` scanners, `exeEnv` (P1, P7) | `Runner` requests, `load` | low: other functions. Land P1 first, as it is small |
| `zig/boink/src/main.zig` | the export target (P1); `canExport`, `startExport` (P11) | a phase after the templates, CSS in the site, `claimInput` (`plugin-deps-path`) | low: other functions |
| `build.zig` | plugin-host block (P2, P3, P6), boink-test (P1) | none expected | none expected |
| `docs/GUIDE.md`, `CHANGELOG.md` | targets, one line | a new hook | text merge only |

P1 and P2 can land before or after these designs. When `styles` lands, `plugin-smoke.sh` of P8 gets a case for it, so the new hook runs on every target.

## 13. Decisions of the owner

| # | Question | Decision |
|---|---|---|
| Q1 | arm64musl in the same work, or later? | Same work |
| Q2 | x64win (as the boink tool, ships `kernel32.lib`) or x64mingw? | x64win |
| Q3 | Run Roc on a thread with a fixed stack on every target? Which size? | Yes, 8 MiB |
| Q4 | On Windows, give `Exe` plugins `SystemRoot`, `WINDIR`, `TEMP`, `TMP`, `PATHEXT` too? | Yes |
| Q5 | Static export on the same plan (section 11)? Where are its hosts? | Yes, step P11 after P7. In the normal `roc-boink-web` bundle |
| Q6 | Native runs in a new manual workflow `plugin-targets.yml`, or as jobs of `boink-tool-targets.yml`? | New workflow |
| Q7 | Accept the growth of `roc-boink-plugin`? Add a size row? | Accept. Add a `perf/sizes.tsv` row with no budget |

## 14. Not verified

- No runner of a new target was run. P8 added the script and the jobs (section 7.2); they are not run yet. P3, P5 and P6 built each host and linked each runner on Linux.
- `_fltused` and other MSVC symbols in plugin code: tried at link time only (P6). Not run.
- `Io.File.MultiReader` with a deadline on Windows pipes: read in Zig 0.17's source only.
- Whether roc's default target on macOS and Windows is the one we want: not tried. boink passes `--target=` so it does not matter.
- `roc-boink-plugin` from its GitHub release URL: the check uses a local server and the Roc cache.
