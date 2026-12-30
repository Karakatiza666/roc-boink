//! The desktop host's IO layer (docs/gpu/DESIGN.md 6.1, 6.2, 6.7, 6.8, 4.3): one module so
//! that the tests (and later the host) import a single copy of each file.
pub const completion = @import("hostio").completion;
pub const http = @import("http.zig");
pub const jar = @import("jar");
pub const transport = @import("hostnet").transport;
pub const ws = @import("ws.zig");
pub const stdio = @import("stdio.zig");

test {
    _ = completion;
    _ = http;
    _ = jar;
    _ = transport;
    _ = ws;
    _ = stdio;
    _ = @import("os.zig");
}
