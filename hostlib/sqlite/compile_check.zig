//! Compiles hostlib/sqlite for a target that the build does not run (aarch64-macos: the
//! system library path of `c.zig`). `zig build hostlib-sqlite-test` builds it as an object.
const sqlite = @import("hostsqlite");

comptime {
    @export(&openAll, .{ .name = "boink_sqlite_compile_check" });
}

fn openAll(s: *sqlite.Service, db: u64) callconv(.c) void {
    const w: sqlite.Waiter = .{ .task = 1, .seq = 1 };
    _ = s.open(w, .memory);
    _ = s.exec(w, db, "", "");
    _ = s.query(w, db, "", "");
    _ = s.next(w, db, 1);
    _ = s.begin(w, db);
    _ = s.end(w, db, true);
    s.cancel(db, 1);
    s.release(1);
    s.close(null, db);
    _ = s.stats(db);
    s.deinit();
}
