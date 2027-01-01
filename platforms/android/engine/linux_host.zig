//! The Linux recording sink of the Android platform (experiments/skip-cross-compile PLAN.md A4).
//!
//! build.zig stages this file as `android_linux_host.zig` beside the Android root
//! (`android_root.zig`) and the macOS recording sink (`linux_host.zig`), and builds it as the
//! root of the test host. An Android app (`examples/android/*`, `--target=x64glibc`) runs on
//! the same adapter, scheduler and step verbs as `zig build macos-linux-test`.
const sink = @import("linux_host.zig");
const android = @import("android_root.zig");

/// The router history is the mobile one: a pop drops the entries after it (nav.zig).
pub const boink_nav_mobile = true;
/// The GPU kinds as on Android (tasks.zig); android-gpu-test links `libboink_gpu.a` and gives
/// the wgpu-native of `$BOINK_WGPU_LIB`.
pub const boink_gpu = true;
/// The frame loop as on Android: the steps `frame`, `frame-visible`, `frame-state`, `await-frame`.
pub const boink_frames = true;
/// The shared root exports the test entries.
pub const boink_test_entries = true;
/// No microphone or camera, as on Android: kinds 160 to 179 answer 3 (svc_media.zig).
pub const boink_no_media = true;
/// Zig panics go to `boink_host_fatal`, as in the library.
pub const panic = android.panic;

comptime {
    _ = sink;
    _ = android;
}
