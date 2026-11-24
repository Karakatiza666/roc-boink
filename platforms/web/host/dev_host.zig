//! The root of the dev host (platforms/shpadoinkle/targets/dev/, platform dev.roc), for
//! level 2 of `shpc dev` (docs/SHPC_DESIGN.md 12.1, D2): host.zig with `dev` on, and the
//! export `dev_specs`. A separate root, so the other hosts stay byte for byte the same.

const std = @import("std");
const host = @import("host.zig");
const abi = @import("roc_platform_abi.zig");
const lib = @import("hostlib");
const ops = @import("ops.zig");

comptime {
    _ = host;
}

pub const panic = std.debug.no_panic;

const StrOps = lib.roc.StrOf(abi.RocStr);

/// New specs of the root op list from `shpc dev`, in the bytes JS wrote via js_alloc (the
/// engine's `devSwap` has the format). The view mounts again with the model the host
/// holds. Returns 1 when there are ops to apply, 0 when the specs do not fit.
export fn dev_specs(ptr: usize, len: usize) u32 {
    const s = StrOps.fromParts(ptr, len);
    defer abi.roc_drop_str(s);
    const sp = lib.mem.strAt(@intFromPtr(&s));
    // A new root op list of the running build: its functions are those of the first one.
    const view = abi.roc_view();
    if (!host.E.devSwap(@as([*]const u8, @ptrFromInt(sp.p))[0..sp.l], view)) {
        view.decref(&lib.roc.RocHostOf(abi.RocHost).host);
        return 0;
    }
    host.STAT_OPS = ops.count();
    return 1;
}
