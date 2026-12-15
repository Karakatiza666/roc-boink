# A0 report: Roc app code on Android (bionic) by Fallback 1

Date 2026-12-15. Roc nightly-2026-11-30-67e986d, Zig 0.17.0, NDK 27.2.12479018, API 28.
Method: app-only archive from a glibc Roc target, host built by Zig for Android, final link by NDK clang.
No Roc patch. Work was done in a scratch worktree of HEAD f19dcd52.

## Verdict

| App | ABI | Build app (.a) | Build host | Link exe (PIE) | Link .so (-z defs) | Run: exe output equals tests/macos/APP.out |
|---|---|---|---|---|---|---|
| counter | x86_64 | PASS | PASS | PASS | PASS | PASS (emulator, native) |
| todos | x86_64 | PASS | PASS | PASS | PASS | PASS (emulator, native) |
| tasks | x86_64 | PASS | PASS | PASS | PASS | PASS (emulator, native, fibers and threads) |
| counter | aarch64 | PASS | PASS (needs fiber patch) | PASS | PASS | PASS (emulator, through ndk_translation, not real hardware) |
| todos | aarch64 | PASS | PASS | PASS | PASS | PASS (same caveat) |
| tasks | aarch64 | PASS | PASS | PASS | PASS | FAIL on emulator (translator run). Real Pixel 8 Pro: hangs without the guard fix, PASS with it (see A0 on Pixel 8 Pro) |

Gate A0 verdict: PASS for x86_64. PASS for aarch64 build and link. aarch64 run: PASS on a Pixel 8 Pro, with one fix in guard.zig (see below). The fiber switch is correct.
The negative control works: a steps file with a bad verb gives exit 2 and a different transcript.

## Commands

```
# 1. platforms/macos/main.roc: add arm64glibc next to x64glibc (diff below)
# 2. app archives (boink built first with: tools/zig/zig build boink)
zig-out/bin/boink build --roc=$PWD/tools/roc/roc --no-cache -j1 --target=arm64glibc --opt=speed \
  --output=OUT/counter-arm64glibc.a examples/macos/counter_tpl/app.roc      # also x64glibc, todos_tpl, tasks_tpl
# 3. host (aarch64 needs the fiber patch; x86_64 needs -fno-stack-check)
tools/zig/zig build-lib -static -OReleaseSafe -lc [-fno-stack-check] -target ARCH-linux-android.28 \
  --libc /tmp/opencode/gate/libc_ARCH.txt --name host-ARCH -femit-bin=OUT/libhost-ARCH.a \
  --dep boink_engine --dep sched --dep store -Mroot=platforms/macos/engine/linux_host.zig \
  -Mboink_engine=hostlib/engine/root.zig -Msched=platforms/dvui/host/sched.zig -Mstore=hostlib/store.zig
# 4. link (NDK clang, no zig cc needed)
NDK/.../bin/aarch64-linux-android28-clang -pie -o X.exe libhost-aarch64.a X-arm64glibc.a -lm -ldl
NDK/.../bin/aarch64-linux-android28-clang -shared -Wl,-z,defs -Wl,-z,text -o X.so \
  -Wl,--whole-archive libhost-aarch64.a -Wl,--no-whole-archive X-arm64glibc.a -lm -ldl
# 5. run
emulator -avd skip-api36 -no-window -no-audio -no-snapshot -no-boot-anim
adb push X.exe tests/macos/X.steps /data/local/tmp/ ; adb shell 'cd /data/local/tmp && ./X.exe X.steps' > X.out ; diff tests/macos/X.out X.out
```

ARCH is aarch64 or x86_64. The app target is arm64glibc or x64glibc.
The emulator was started by this run and was stopped after (`adb emu kill`).

## Patches (all in the scratch worktree, not in the main repo)

```diff
--- a/platforms/macos/main.roc
+++ b/platforms/macos/main.roc
@@ x64glibc: {
 			inputs: [app],
 			output: Archive,
 		},
+		arm64glibc: {
+			inputs: [app],
+			output: Archive,
+		},
--- a/platforms/dvui/host/fiber.zig
+++ b/platforms/dvui/host/fiber.zig
@@ -24,7 +24,7 @@ comptime {
     const ok = (builtin.cpu.arch == .x86_64 and builtin.os.tag == .linux) or
-        (builtin.cpu.arch == .aarch64 and builtin.os.tag.isDarwin());
+        (builtin.cpu.arch == .aarch64 and (builtin.os.tag.isDarwin() or builtin.os.tag == .linux));
```

The `arm64glibc` key is accepted by the pinned Roc. Zig builds the host for x86_64 only with `-fno-stack-check`
(otherwise `ld.lld: undefined symbol: __zig_probe_stack`). In build.zig this is `.stack_check = false` on the module.

## Findings: app archive (counter; todos and tasks have the same shape)

| Check | arm64glibc | x64glibc |
|---|---|---|
| Members | 1 PIC object + static data object | same |
| Undefined symbols | only `roc_alloc roc_realloc roc_dealloc roc_dbg roc_crashed roc_expect_failed` and the `roc__*` entry points (supplied by the host) | same |
| libc or glibc symbols | none (no versioned symbols, no `__libc_*`, no `gnu_get_libc_version`) | none |
| TLS (.tdata/.tbss/TLS symbols) | none | none |
| Relocations | CALL26, JUMP26, ADR_PREL_PG_HI21, ADR_GOT_PAGE, ABS64 (37) | PLT32, PC32, GOTPCREL, 64 (37) |
| Linked .so with `-z text` | no text relocations; only RELATIVE, JUMP_SLOT and 4 ABS64 (host) | same |

The Roc app code is libc-free. This is why the glibc label does not matter.

## Findings: linked output

| Check | Result |
|---|---|
| exe: ELF type, interpreter | PIE, `/system/bin/linker64`, "for Android 28" |
| NEEDED | libm.so, libdl.so, libc.so (no glibc names such as libc.so.6) |
| Undefined versioned symbols | only `__libc_init@LIBC` from NDK crtbegin (normal) |
| `-z defs` on .so | PASS, no undefined symbols |
| Host archive undefined (before link) | all in bionic API 28. `__emutls_get_address` comes from clang compiler-rt (host TLS is emulated on Android) and resolved with NDK clang. |
| Size | exe about 3.7 MB (aarch64) and 4.0 MB (x86_64), with debug info |

Note: a `-shared` link without `--whole-archive` makes a 5 KB empty .so, because nothing references the host. A real JNI library must reference or export the host entry points.

## Open risks

| Risk | Detail | Next step |
|---|---|---|
| aarch64 fiber scheduler | tasks hangs under ndk_translation. Cause unknown: either the translator (custom context-switch assembly, stack switching) or a real fault in `std.Io.fiber` on aarch64 Linux/bionic (x18 is the Android shadow-call-stack register). counter and todos pass on aarch64, so the plain engine path works. | Run `tasks-aarch64.exe` on the real Pixel 8 Pro (not attached). If it hangs there, debug the fiber switch with lldb. |
| fiber.zig gate relax | The 1-line relax lets aarch64 Linux compile. It is not proven correct at run time (see above). The gate should keep a separate aarch64 Android check. | Decide after the device run. |
| Host runs a recording sink | This run proves the engine adapter plus Roc app code, not a Compose host or JNI. | A2/A3 work. |
| Roc runtime ABI on bionic | Roc allocator, `roc_dbg` and crash paths run through the host. Not tested for a crash path on Android. | Add a crash step to the device run (see tests/boink/macos_no_ops). |
| Pinned-version coupling | `arm64glibc` is a spelling of the pinned nightly. A new nightly may change target keys. | Keep the pin. Re-run this gate on a bump. |
| Static data and PIC | Verified for these three apps only. | Re-run the symbol checks per app in CI. |
| `-fno-stack-check` on x86_64 | Needed because Zig compiler-rt is not linked in the NDK link. Stack probes for large frames are off. Fibers use their own guarded stacks. | Or link Zig's compiler-rt, or set the NDK stack probe. |

## Artifacts

Scratch worktree: /tmp/claude-1000/s/751649886254/scratchpad/wt. Outputs: /tmp/claude-1000/s/751649886254/scratchpad/out (archives, libhost-*.a, exe, so, transcripts).
Diff: /tmp/claude-1000/s/751649886254/scratchpad/a0.diff.

## A0 on Pixel 8 Pro

Device: Pixel 8 Pro, Android 16, arm64-v8a. Files were in /data/local/tmp/a0/ (removed after the run).

| App | Build | Exit code | Output equals tests/macos/APP.out |
|---|---|---|---|
| counter | as in the table above | 0 | PASS |
| todos | as in the table above | 0 | PASS |
| tasks | without the fix | 124 (timeout 60) | FAIL, 0 bytes |
| tasks | with the guard.zig fix | 0 | PASS |
| tasks | fix reverted (control) | 124 (timeout 20) | FAIL, 0 bytes (hang comes back) |

The hang is real. It is not a translator fault.

### Cause

| Item | Finding |
|---|---|
| Evidence | The process spins at 100 percent CPU on one thread. `simpleperf record -g` shows time in `roc__...fast` (deep recursion in tasks), `guard.onSegv` and `os.linux.aarch64.restore_rt`. |
| Meaning | The task test overflows its fiber stack on purpose. The guard page faults. The SIGSEGV handler runs, returns, and the same fault repeats without end. |
| Root cause | `UContext` in platforms/dvui/host/guard.zig:159 is the x86_64 Linux layout. On aarch64 the handler wrote `gregs[15]` and `gregs[16]` inside the signal mask, not `sp` and `pc`. `sigreturn` resumed at the faulting instruction. |
| Fiber switch | Not at fault. `std.Io.fiber.contextSwitch` saves sp, fp, pc and marks x19 to x28, lr and d8 to d15 as clobbered, so the compiler spills them. counter and todos use no fiber overflow and pass. |
| x18 | Not involved. The host does not use shadow call stack and the switch never needs x18 on this device. |
| Why the emulator also hung | Same bug. The translator was not the cause. |

### Fix (scratch worktree only; file /tmp/claude-1000/s/751649886254/scratchpad/a0-guard.diff)

Layout of aarch64 Linux `ucontext_t`: sigmask is 128 bytes, mcontext starts at offset 176 (fault_address, regs[31], sp, pc), so `pc` is at 440. A comptime check enforces this.

```diff
diff --git a/platforms/dvui/host/guard.zig b/platforms/dvui/host/guard.zig
index c7cef13f..36386995 100644
--- a/platforms/dvui/host/guard.zig
+++ b/platforms/dvui/host/guard.zig
@@ -156,15 +156,45 @@ fn writeErr(s: []const u8) void {
 
 /// x86_64 Linux `ucontext_t`: uc_flags, uc_link, uc_stack (24 bytes), then
 /// mcontext's gregs[23] (REG_RSP 15, REG_RIP 16). Only the prefix is declared.
-const UContext = extern struct {
+const UContext = if (builtin.cpu.arch == .aarch64) extern struct {
+    // aarch64 Linux: uc_sigmask is 128 bytes and mcontext is 16-aligned (offset 176):
+    // fault_address, regs[31], sp, pc.
+    flags: u64,
+    link: ?*anyopaque,
+    stack: linux.stack_t,
+    sigmask: [128]u8,
+    mc_pad: [8]u8,
+    fault_address: u64,
+    regs: [31]u64,
+    sp: u64,
+    pc: u64,
+} else extern struct {
     flags: u64,
     link: ?*anyopaque,
     stack: linux.stack_t,
     gregs: [23]u64,
 };
+comptime {
+    if (builtin.cpu.arch == .aarch64 and builtin.os.tag == .linux and @offsetOf(UContext, "pc") != 440) @compileError("aarch64 ucontext layout");
+}
 const REG_RSP = 15;
 const REG_RIP = 16;
 
+/// Make `sigreturn` land in `pc` on the stack whose top is `top` (16-aligned).
+fn redirect(uc: *UContext, top: usize, pc: usize) void {
+    if (builtin.cpu.arch == .aarch64) {
+        uc.sp = top;
+        uc.pc = pc;
+        uc.regs[29] = 0;
+    } else {
+        uc.gregs[REG_RSP] = top - 8; // as right after a call
+        uc.gregs[REG_RIP] = pc;
+    }
+}
+fn ucPc(uc: *UContext) u64 {
+    return if (builtin.cpu.arch == .aarch64) uc.pc else uc.gregs[REG_RIP];
+}
+
 var altstack: [64 * 1024]u8 align(16) = undefined;
 var abandon_stack: [64 * 1024]u8 align(16) = undefined;
 var installed = false;
@@ -193,13 +223,12 @@ fn onSegv(sig: linux.SIG, info: *const linux.siginfo_t, uctx_raw: ?*anyopaque) c
             if (in_host != 0) fatal("stack overflow inside host code on a task (the canary should have caught it)");
             guard_hits += 1;
             const t = (@intFromPtr(&abandon_stack) + abandon_stack.len) & ~@as(usize, 15);
-            uc.gregs[REG_RSP] = t - 8; // as right after a call
-            uc.gregs[REG_RIP] = @intFromPtr(&abandonTrampoline);
+            redirect(uc, t, @intFromPtr(&abandonTrampoline));
             return;
         }
     }
     var buf: [160]u8 = undefined;
-    writeErr(std.fmt.bufPrint(&buf, "[host] SIGSEGV at 0x{x} (rip 0x{x}), not in a task's stack guard\n", .{ addr, uc.gregs[REG_RIP] }) catch "[host] SIGSEGV\n");
+    writeErr(std.fmt.bufPrint(&buf, "[host] SIGSEGV at 0x{x} (rip 0x{x}), not in a task's stack guard\n", .{ addr, ucPc(uc) }) catch "[host] SIGSEGV\n");
     const dfl: linux.Sigaction = .{ .handler = .{ .handler = linux.SIG.DFL }, .mask = linux.sigemptyset(), .flags = 0 };
     _ = linux.sigaction(.SEGV, &dfl, null);
 }
@@ -302,8 +331,7 @@ fn onAlarm(sig: linux.SIG, info: *const linux.siginfo_t, uctx_raw: ?*anyopaque)
     pure_loop_stops += 1;
     const uc: *UContext = @ptrCast(@alignCast(uctx_raw.?));
     const t = (@intFromPtr(&abandon_stack) + abandon_stack.len) & ~@as(usize, 15);
-    uc.gregs[REG_RSP] = t - 8;
-    uc.gregs[REG_RIP] = @intFromPtr(&pureLoopTrampoline);
+    redirect(uc, t, @intFromPtr(&pureLoopTrampoline));
 }
 
 fn pureLoopTrampoline() callconv(.c) noreturn {
```

### Checks

| Check | Result |
|---|---|
| aarch64 tasks with fix on the phone | exit 0, output equals tasks.out |
| Fix reverted, same build commands | hang returns (exit 124) |
| x86_64 host with the fix | builds; the x86_64 branch is the old code through `redirect` and `ucPc`. Not re-run on an emulator. |
| Main repo | not changed (only this report) |

Port note: the macOS aarch64 path uses its own Darwin handler, so only Linux aarch64 (Android) needed this fix. Keep the fiber.zig gate relax from the Patches section.
