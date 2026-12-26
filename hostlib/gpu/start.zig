//! The start checks of the DVUI GPU host (`window-gpu`, platforms/dvui/host/gpu_backend.zig): the
//! one stderr line of each failed step and when the host also shows an error dialog. No SDL, no
//! DVUI, no wgpu in this file (tests: start_test.zig).
//!
//! | Step | Check | The line |
//! | --- | --- | --- |
//! | 1 | `wgpu-native` loads (`$BOINK_WGPU_LIB` first, else beside the program) | `wgpu-native is missing` |
//! | 2 | the GPU thread starts and makes the device (adapter with no surface, then device) | `no adapter`, `no device` |
//! | 3 | SDL starts, the window (hidden) gets its surface on P | `no surface on the window` |
//! | 4 | the first frame is handed to P | the window shows |
//!
//! A failed step exits with code 1 before a window shows.
const std = @import("std");

pub const prefix = "[host] this app draws with the GPU";
pub const needs = " and needs Vulkan (Linux), Direct3D 12 (Windows) or Metal (macOS)";

pub const Step = union(enum) {
    /// Step 1: the path tried and the loader's message.
    library: struct { path: []const u8, why: []const u8 },
    /// Step 2: the backends tried and the message of wgpu-native or of the adapter filter.
    adapter: struct { backends: []const u8, why: []const u8 },
    /// Step 2: the adapter and the message of wgpu-native.
    device: struct { adapter: []const u8, why: []const u8 },
    /// Step 2: the GPU thread did not start (no memory or no thread).
    thread: []const u8,
    /// Step 3: the SDL video driver ("none" when SDL did not start) and why.
    surface: struct { driver: []const u8, why: []const u8 },
};

/// The stderr line of a failed step, with its newline.
pub fn line(buf: []u8, step: Step) []const u8 {
    return switch (step) {
        .library => |x| fmt(buf, prefix ++ ": wgpu-native is missing ({s}: {s})\n", .{ x.path, x.why }),
        .adapter => |x| if (x.why.len > 0)
            fmt(buf, prefix ++ needs ++ ": no adapter ({s}; {s})\n", .{ x.backends, x.why })
        else
            fmt(buf, prefix ++ needs ++ ": no adapter ({s})\n", .{x.backends}),
        .device => |x| fmt(buf, prefix ++ needs ++ ": no device ({s}; {s})\n", .{ x.adapter, x.why }),
        .thread => |why| fmt(buf, prefix ++ ": the GPU thread did not start ({s})\n", .{why}),
        .surface => |x| fmt(buf, prefix ++ ": no surface on the window ({s}: {s})\n", .{ x.driver, x.why }),
    };
}

fn fmt(buf: []u8, comptime f: []const u8, args: anytype) []const u8 {
    return std.fmt.bufPrint(buf, f, args) catch {
        // Too long: cut it, keep the newline.
        const n = buf.len - 1;
        _ = std.fmt.bufPrint(buf[0..n], f, args) catch {};
        buf[n] = '\n';
        return buf;
    };
}

pub const Dialog = struct {
    /// `BOINK_CHECK` is set or the run has `--input` (checks, specs, CI).
    check: bool,
    /// `BOINK_NO_DIALOG=1`.
    no_dialog: bool,
    /// SDL has a video driver (else step 3 failed in `SDL_Init`, and a dialog cannot show).
    video: bool,
};

/// The error dialog shows only for a person: never in checks, specs or CI.
pub fn dialogWanted(d: Dialog) bool {
    return !d.check and !d.no_dialog and d.video;
}

/// Software adapters (lavapipe, SwiftShader, WARP) only with `BOINK_GPU_FALLBACK=1` (CI).
pub fn softwareAllowed(fallback: ?[]const u8) bool {
    return if (fallback) |v| std.mem.eql(u8, v, "1") else false;
}
