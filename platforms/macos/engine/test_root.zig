//! The root of the test variant of `libboink_engine.a` (`zig build macos-engine
//! -Dmacos-test-entries`): `root.zig` with its test entries (`boink_engine_test.h`), for the
//! Swift host's step mode (`scripts/macos.sh host test`, platforms/macos/host/test/). The
//! release library's root is `root.zig` itself, so the test entries cost it 0 B.
const engine = @import("root.zig");

/// `root.zig` exports the test entries.
pub const boink_test_entries = true;
/// Zig panics go to `boink_host_fatal`, as in the release library.
pub const panic = engine.panic;

comptime {
    _ = engine;
}
