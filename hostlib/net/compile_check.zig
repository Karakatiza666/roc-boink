//! Compiles hostlib/net for targets that the build does not run (aarch64-macos, x86_64-windows).
//! `zig build hostlib-tcp-test` builds it as an object.
const tcp = @import("hostnet").tcp;

comptime {
    @export(&openAll, .{ .name = "boink_tcp_compile_check" });
}

fn openAll(s: *tcp.Service, conn: u64) callconv(.c) void {
    const w: tcp.Waiter = .{ .task = 1, .seq = 1 };
    _ = s.connect(w, .{ .host = "localhost", .port = 1, .tls = true });
    s.read(w, conn);
    s.write(w, conn, "");
    s.cancel(conn, w);
    s.release(1);
    s.close(null, conn);
    s.deinit();
}
