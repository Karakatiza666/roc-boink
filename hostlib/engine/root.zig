//! The engine shared by the block host (platforms/web/host/host.zig) and the
//! desktop engine (platforms/dvui/host/engine/engine.zig): the template compiler,
//! the keyed reconcile plan with its LIS, and the engine itself. Each host instantiates
//! it with its own comptime parameters (the Roc ABI, the output, the options), so
//! neither carries the other's code. The web hosts get it through `hostlib`
//! (`lib.engine`); the desktop builds it as its own module (`boink_engine`, native).

pub const compile = @import("compile.zig");
pub const keyed = @import("keyed.zig");
pub const lis = @import("lis.zig");
pub const style = @import("style.zig");
pub const names = @import("names.zig");
pub const Engine = @import("engine.zig").Engine;

test {
    _ = compile;
    _ = keyed;
    _ = lis;
    _ = @import("engine_dev_test.zig");
    _ = @import("engine_recursion_test.zig");
    _ = @import("keyed_fuzz_test.zig");
    _ = @import("keyed_test.zig");
}
