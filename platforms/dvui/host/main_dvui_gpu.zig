//! The DVUI GPU host (`window-gpu/libhost.a`): `main_dvui.zig` for an app that uses core
//! `GpuDevice`. DVUI draws through `wgpu-native` on the device of `gpu.zig` (the backend
//! `gpu_backend.zig`), and a GPU canvas is a texture of the same pass: no frame buffer
//! read-back. gpu.zig is in the program; `wgpu-native` is loaded at the start, beside the
//! program (`$BOINK_WGPU_LIB` first). A machine with no Vulkan, Direct3D 12 or Metal adapter
//! gets one stderr line and exit code 1 (hostlib/gpu/start.zig).
const host = @import("main.zig");
const dvui = @import("dvui");
const gpu_export = @import("gpu_export");
const gpu_api = @import("gpu_api");

comptime {
    _ = @import("hosted.zig");
}

pub const use_dvui = true;
pub const has_window = true;
pub const loop = @import("loop.zig");
pub const main = host.main;
pub const fiber = host.fiber;
pub const guard = host.guard;
pub const os = host.os;
/// gpu.zig loads wgpu-native by `dlopen` (step 1 of the start).
pub const boink_wgpu_dynamic = true;

/// The GPU kinds of `tasks.zig` in this host: the table of gpu.zig in the program, frame lists
/// through the gate of P.
pub const gpu_host = struct {
    pub fn table() *const gpu_api.Api {
        return &gpu_export.boink_gpu_api;
    }

    /// Before the first `start` of the table: the folder of the pipeline cache (hostlib/gpu/pipe_file.zig).
    pub fn keepPipelines(folder: []const u8, app_version: u64) void {
        gpu_export.options.cache_folder = folder;
        gpu_export.options.app_version = app_version;
    }

    pub fn frameList(list: []const u8, frame: u64, arrival: bool) !void {
        return dvui.backend.frameList(list, frame, arrival);
    }

    /// `frameList` with no copy: the GPU thread calls `held.release` when it no longer reads `list`.
    pub const Held = dvui.backend.Held;

    pub fn frameListHeld(list: []const u8, frame: u64, arrival: bool, held: Held) !void {
        return dvui.backend.frameListHeld(list, frame, arrival, held);
    }

    pub fn stopPresent() void {
        dvui.backend.stopPresent();
    }
};
