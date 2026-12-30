//! hostlib/io: blocking host work off the UI thread for the native hosts. Module `hostio`
//! (build.zig `hostIo`); the DVUI host uses it now.
//!
//! | File | Content |
//! |---|---|
//! | `os.zig` | The OS layer: raw POSIX calls on Linux, macOS and Windows, clocks, futex, wake fd, stat, directory entries |
//! | `completion.zig` | The completion queue that worker threads post to and the UI thread drains; `Lock`, `Signal`, `Cancel` |
//! | `pool.zig` | The IO pool: files, picked files (ranges, digests, copies), child processes |
//! | `folder.zig` | The work in a picked folder: list, open, write, delete, make; no link leads out |
pub const os = @import("os.zig");
pub const completion = @import("completion.zig");
pub const pool = @import("pool.zig");
pub const folder = @import("folder.zig");

test {
    _ = os;
    _ = completion;
    _ = pool;
    _ = folder;
}
