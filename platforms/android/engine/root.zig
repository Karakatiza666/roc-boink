//! `libboink_engine.a` of the Android platform (experiments/skip-cross-compile PLAN.md A4).
//!
//! build.zig (`androidStage`) stages this file as `android_root.zig` in one directory with the
//! macOS engine adapter (platforms/macos/engine: `root.zig`, `adapter.zig`, `ops.zig`,
//! `nav.zig`, `tasks.zig`, `workers.zig`, `dev.zig`, `boink_engine.h`) and the Android glue
//! (`roc_platform_abi.zig`, the same bytes as the macOS glue: `scripts/glue.sh --check
//! android`). So the C ABI `boink_engine_*` and the 48-byte op are the macOS ones.
//!
//! This root adds no entry. It selects the shared root and checks the target: arm64-v8a or
//! x86_64 (bionic), or x86_64 glibc for the recording sink (`linux_host.zig` here). The task
//! backend is the real scheduler (fiber, guard: A5).
const std = @import("std");
const builtin = @import("builtin");
const shared = @import("root.zig");

comptime {
    // The glue layouts are for 64-bit little-endian targets on a Linux kernel.
    if (@sizeOf(usize) != 8 or builtin.cpu.arch.endian() != .little) @compileError("android engine: 64-bit little-endian targets only");
    if (builtin.os.tag != .linux) @compileError("android engine: Linux kernels only (bionic, or glibc for the recording sink)");
    if (builtin.cpu.arch != .aarch64 and builtin.cpu.arch != .x86_64) @compileError("android engine: arm64-v8a or x86_64 only");
    _ = shared;
}

/// The services of a Mac (svc_io.zig) are off in this library on glibc too: a JVM test has no host for them.
pub const boink_android = true;

/// The router history is the mobile one: a pop drops the entries after it (nav.zig).
pub const boink_nav_mobile = true;

/// The GPU kinds 120 to 131 (tasks.zig) through the table of `libboink_gpu.a`, linked into an app
/// that calls core GpuDevice (hostlib/gpu/export.zig: wgpu-native loaded at the first GPU kind).
pub const boink_gpu = true;

/// The frame loop of `main.game` (frame_loop.zig), as on macOS; jni.zig gives its clock.
pub const boink_frames = true;

/// Zig keeps the signal stack of a thread (256 KiB of zeros) in the file, and the guard and bionic have their own. Stack
/// traces and the network of `std.Io` have no use in an app.
pub const std_options: std.Options = .{ .signal_stack_size = null, .allow_stack_tracing = false, .networking = false };

/// Zig panics go to `boink_host_fatal`, as in the macOS library.
pub const panic = shared.panic;
