//! hostlib/net: raw connections of the native hosts. Module `hostnet` (build.zig `hostNet`).
//!
//! | File | Content |
//! |---|---|
//! | `tcp.zig` | TCP and TLS connections with a thread each, for core `Tcp` (kinds 210 to 213) |
//! | `transport.zig` | A nonblocking byte stream on a connected socket, plain or TLS (also the DVUI host's WebSockets) |
pub const tcp = @import("tcp.zig");
pub const transport = @import("transport.zig");

test {
    _ = tcp;
    _ = transport;
}
