//! The tests of hostlib/sqlite (`zig build hostlib-sqlite-test`), on the SQLite amalgamation.
//! Each test drives a `Service` as an engine does: it queues requests from this (UI) thread
//! and waits for their completions.
const std = @import("std");
const sqlite = @import("hostsqlite");
const wire = sqlite.wire;
const completion = sqlite.completion;
const Waiter = sqlite.Waiter;
const status = sqlite.status;

const gpa = std.testing.allocator;
const WAIT_MS = 10_000;

/// An answer, copied out of its completion.
const Answer = struct {
    status: u16,
    num: u64,
    text: []u8,
    body: []u8,

    fn deinit(a: Answer) void {
        gpa.free(a.text);
        gpa.free(a.body);
    }
};

const Harness = struct {
    ev: completion.EventFd,
    queue: completion.Queue,
    service: sqlite.Service,
    /// Completions drained but not yet asked for.
    got: std.ArrayList(*completion.Completion) = .empty,
    seq: u32 = 0,

    fn init(h: *Harness, options: sqlite.Options) !void {
        h.* = .{ .ev = try completion.EventFd.init(), .queue = undefined, .service = undefined };
        h.queue = completion.Queue.init(gpa, completion.eventWaker(&h.ev));
        h.service = sqlite.Service.init(gpa, &h.queue, options);
    }

    fn deinit(h: *Harness) void {
        h.service.deinit();
        for (h.got.items) |c| h.queue.destroy(c);
        h.got.deinit(gpa);
        h.queue.deinit();
        h.ev.deinit();
    }

    /// A new wait of `task`.
    fn waiter(h: *Harness, task: u64) Waiter {
        h.seq += 1;
        return .{ .task = task, .seq = h.seq };
    }

    /// The answer for `w`, waiting at most WAIT_MS.
    fn wait(h: *Harness, w: Waiter) !Answer {
        var waited_ms: i32 = 0;
        while (true) {
            for (h.got.items, 0..) |c, n| if (c.waiter.task == w.task and c.waiter.seq == w.seq) {
                _ = h.got.orderedRemove(n);
                defer h.queue.destroy(c);
                const text = try gpa.dupe(u8, c.text);
                errdefer gpa.free(text);
                return .{ .status = c.status, .num = c.num, .text = text, .body = try gpa.dupe(u8, c.body) };
            };
            if (waited_ms >= WAIT_MS) return error.NoAnswer;
            _ = h.ev.wait(50);
            waited_ms += 50;
            var batch = h.queue.drain();
            while (batch.next()) |c| try h.got.append(gpa, c);
        }
    }

    /// True if an answer for `w` came within `ms`.
    fn answered(h: *Harness, w: Waiter, ms: i32) !bool {
        _ = h.ev.wait(ms);
        var batch = h.queue.drain();
        while (batch.next()) |c| try h.got.append(gpa, c);
        for (h.got.items) |c| if (c.waiter.task == w.task and c.waiter.seq == w.seq) return true;
        return false;
    }

    fn open(h: *Harness, task: u64, place: sqlite.Place) !u64 {
        const w = h.waiter(task);
        const id = h.service.open(w, place);
        const a = try h.wait(w);
        defer a.deinit();
        try expectOk(a);
        try std.testing.expectEqual(id, a.num);
        return id;
    }

    fn exec(h: *Harness, task: u64, db: u64, sql: []const u8, params: []const wire.Value) !Answer {
        const w = h.waiter(task);
        const bytes = try encode(params);
        defer gpa.free(bytes);
        _ = h.service.exec(w, db, sql, bytes);
        return h.wait(w);
    }

    /// `exec` that must succeed.
    fn run(h: *Harness, task: u64, db: u64, sql: []const u8, params: []const wire.Value) !void {
        const a = try h.exec(task, db, sql, params);
        defer a.deinit();
        try expectOk(a);
    }

    fn query(h: *Harness, task: u64, db: u64, sql: []const u8, params: []const wire.Value) !Answer {
        const w = h.waiter(task);
        const bytes = try encode(params);
        defer gpa.free(bytes);
        _ = h.service.query(w, db, sql, bytes);
        return h.wait(w);
    }

    fn next(h: *Harness, task: u64, db: u64, cursor: u64) !Answer {
        const w = h.waiter(task);
        _ = h.service.next(w, db, cursor);
        return h.wait(w);
    }

    fn begin(h: *Harness, task: u64, db: u64) !Answer {
        const w = h.waiter(task);
        _ = h.service.begin(w, db);
        return h.wait(w);
    }

    fn end(h: *Harness, task: u64, db: u64, commit: bool) !Answer {
        const w = h.waiter(task);
        _ = h.service.end(w, db, commit);
        return h.wait(w);
    }

    /// The single integer of a one-row, one-column query.
    fn count(h: *Harness, task: u64, db: u64, sql: []const u8) !i64 {
        const a = try h.query(task, db, sql, &.{});
        defer a.deinit();
        try expectOk(a);
        const page = try wire.decodePage(gpa, a.body);
        defer page.deinit(gpa);
        try std.testing.expectEqual(1, page.rows());
        return page.at(0, 0).int;
    }
};

fn encode(values: []const wire.Value) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    for (values) |v| try wire.writeValue(&out, gpa, v);
    return out.toOwnedSlice(gpa);
}

fn expectOk(a: Answer) !void {
    if (a.status != status.ok) {
        std.debug.print("expected status 200, got {d} \"{s}\"\n", .{ a.status, a.text });
        return error.TestUnexpectedStatus;
    }
}

/// `a` failed with status 6 and the error class `class`.
fn expectClass(a: Answer, class: []const u8) !void {
    try std.testing.expectEqual(status.failed, a.status);
    const tab = std.mem.indexOfScalar(u8, a.text, '\t') orelse return error.TestNoClass;
    try std.testing.expectEqualStrings(class, a.text[0..tab]);
}

/// A database file path in the temp folder, unique for the process and `n`; removed by `drop`.
fn tempPath(buf: []u8, n: u32) ![:0]u8 {
    const dir = if (std.c.getenv("TMPDIR")) |d| std.mem.span(d) else "/tmp";
    return std.fmt.bufPrintSentinel(buf, "{s}/boink-sqlite-{d}-{d}.db", .{ dir, std.c.getpid(), n }, 0);
}

fn drop(path: [:0]const u8) void {
    _ = std.c.unlink(path);
    var buf: [600]u8 = undefined;
    for ([_][]const u8{ "-journal", "-wal", "-shm" }) |suffix| {
        const side = std.fmt.bufPrintSentinel(&buf, "{s}{s}", .{ path, suffix }, 0) catch continue;
        _ = std.c.unlink(side);
    }
}

const NOTE = "CREATE TABLE note (id INTEGER PRIMARY KEY, text TEXT NOT NULL UNIQUE)";

test "open, exec and query: changes, the last row id and the page" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const db = try h.open(1, .memory);
    try h.run(1, db, NOTE, &.{});

    const a = try h.exec(1, db, "INSERT INTO note (text) VALUES (?), (?)", &.{ .{ .text = "a" }, .{ .text = "b" } });
    defer a.deinit();
    try expectOk(a);
    try std.testing.expectEqual(2, a.num);
    try std.testing.expectEqual(2, std.mem.readInt(i64, a.body[0..8], .little));

    const q = try h.query(1, db, "SELECT id, text FROM note ORDER BY id", &.{});
    defer q.deinit();
    try expectOk(q);
    try std.testing.expectEqual(0, q.num);
    const page = try wire.decodePage(gpa, q.body);
    defer page.deinit(gpa);
    try std.testing.expectEqual(2, page.names.len);
    try std.testing.expectEqualStrings("id", page.names[0]);
    try std.testing.expectEqualStrings("text", page.names[1]);
    try std.testing.expectEqual(2, page.rows());
    try std.testing.expectEqualDeep(wire.Value{ .text = "b" }, page.at(1, 1));
}

test "every value type round trips, with the Int64 limits and an empty blob" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const db = try h.open(1, .memory);
    try h.run(1, db, "CREATE TABLE v (x)", &.{});
    const values = [_]wire.Value{
        .null,
        .{ .int = std.math.minInt(i64) },
        .{ .int = std.math.maxInt(i64) },
        .{ .real = 1.5e300 },
        .{ .text = "naïve" },
        .{ .text = "" },
        .{ .blob = &.{ 0, 1, 255 } },
        .{ .blob = "" },
    };
    for (values) |v| try h.run(1, db, "INSERT INTO v VALUES (?)", &.{v});
    const q = try h.query(1, db, "SELECT x FROM v ORDER BY rowid", &.{});
    defer q.deinit();
    try expectOk(q);
    const page = try wire.decodePage(gpa, q.body);
    defer page.deinit(gpa);
    try std.testing.expectEqual(values.len, page.rows());
    for (values, 0..) |want, row| try std.testing.expectEqualDeep(want, page.at(row, 0));
}

test "NaN, a wrong parameter count and bad parameter bytes are refused" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const db = try h.open(1, .memory);
    try h.run(1, db, "CREATE TABLE v (x)", &.{});

    const nan = try h.exec(1, db, "INSERT INTO v VALUES (?)", &.{.{ .real = std.math.nan(f64) }});
    defer nan.deinit();
    try expectClass(nan, "sql");

    const few = try h.exec(1, db, "INSERT INTO v VALUES (?)", &.{});
    defer few.deinit();
    try expectClass(few, "sql");

    const w = h.waiter(1);
    _ = h.service.exec(w, db, "INSERT INTO v VALUES (?)", &.{ 3, 9, 0, 0, 0 });
    const bad = try h.wait(w);
    defer bad.deinit();
    try expectClass(bad, "failed");

    try std.testing.expectEqual(0, try h.count(1, db, "SELECT count(*) FROM v"));
}

test "a query gives pages of at most page_rows rows, then a cursor" {
    var h: Harness = undefined;
    try h.init(.{ .page_rows = 1000 });
    defer h.deinit();
    const db = try h.open(1, .memory);
    try h.run(1, db, "CREATE TABLE n (i INTEGER)", &.{});
    try h.run(1, db, "WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 2500) INSERT INTO n SELECT i FROM c", &.{});

    var seen: i64 = 0;
    var pages: usize = 0;
    var cursor: u64 = 0;
    while (pages == 0 or cursor != 0) {
        const a = if (pages == 0) try h.query(1, db, "SELECT i FROM n ORDER BY i", &.{}) else try h.next(1, db, cursor);
        defer a.deinit();
        try expectOk(a);
        pages += 1;
        cursor = a.num;
        const page = try wire.decodePage(gpa, a.body);
        defer page.deinit(gpa);
        try std.testing.expect(page.rows() <= 1000);
        for (0..page.rows()) |row| {
            seen += 1;
            try std.testing.expectEqual(seen, page.at(row, 0).int);
        }
    }
    try std.testing.expectEqual(2500, seen);
    try std.testing.expectEqual(3, pages);
}

test "a page ends after page_bytes, but holds at least one row" {
    var h: Harness = undefined;
    try h.init(.{ .page_bytes = 100 });
    defer h.deinit();
    const db = try h.open(1, .memory);
    try h.run(1, db, "CREATE TABLE b (x BLOB)", &.{});
    try h.run(1, db, "INSERT INTO b VALUES (zeroblob(500)), (zeroblob(500))", &.{});
    const a = try h.query(1, db, "SELECT x FROM b", &.{});
    defer a.deinit();
    try expectOk(a);
    try std.testing.expect(a.num != 0);
    const page = try wire.decodePage(gpa, a.body);
    defer page.deinit(gpa);
    try std.testing.expectEqual(1, page.rows());
}

test "a cursor of another task, or after the release of its task, is gone" {
    var h: Harness = undefined;
    try h.init(.{ .page_rows = 1 });
    defer h.deinit();
    const db = try h.open(1, .memory);
    const first = try h.query(1, db, "SELECT 1 UNION ALL SELECT 2 UNION ALL SELECT 3", &.{});
    defer first.deinit();
    try expectOk(first);
    try std.testing.expect(first.num != 0);

    const other = try h.next(2, db, first.num);
    defer other.deinit();
    try std.testing.expectEqual(status.gone, other.status);

    h.service.release(1);
    const after = try h.next(1, db, first.num);
    defer after.deinit();
    try std.testing.expectEqual(status.gone, after.status);
}

test "a constraint error has the class constraint; a bad statement the class sql" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const db = try h.open(1, .memory);
    try h.run(1, db, NOTE, &.{});
    try h.run(1, db, "INSERT INTO note (text) VALUES ('same')", &.{});

    const twice = try h.exec(1, db, "INSERT INTO note (text) VALUES ('same')", &.{});
    defer twice.deinit();
    try expectClass(twice, "constraint");
    try std.testing.expect(std.mem.indexOf(u8, twice.text, "UNIQUE") != null);

    const bad = try h.query(1, db, "SELEC 1", &.{});
    defer bad.deinit();
    try expectClass(bad, "sql");

    const two = try h.query(1, db, "SELECT 1; SELECT 2", &.{});
    defer two.deinit();
    try expectClass(two, "sql");
}

test "the statement cache prepares a text once and keeps at most cache_size" {
    var h: Harness = undefined;
    try h.init(.{ .cache_size = 2 });
    defer h.deinit();
    const db = try h.open(1, .memory);
    const start = h.service.stats(db).?.prepared;

    for (0..3) |_| _ = try h.count(1, db, "SELECT 1");
    try std.testing.expectEqual(start + 1, h.service.stats(db).?.prepared);

    _ = try h.count(1, db, "SELECT 2");
    _ = try h.count(1, db, "SELECT 3"); // evicts "SELECT 1", the least recently used
    try std.testing.expectEqual(2, h.service.stats(db).?.cached);
    _ = try h.count(1, db, "SELECT 3");
    try std.testing.expectEqual(start + 3, h.service.stats(db).?.prepared);
    _ = try h.count(1, db, "SELECT 1");
    try std.testing.expectEqual(start + 4, h.service.stats(db).?.prepared);
}

test "the transaction lock keeps another task's statement waiting until the commit" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const db = try h.open(1, .memory);
    try h.run(1, db, NOTE, &.{});

    const b = try h.begin(1, db);
    defer b.deinit();
    try expectOk(b);

    // Task 2's statement waits while task 1 holds the lock; task 1's own statements pass.
    const w2 = h.waiter(2);
    _ = h.service.exec(w2, db, "INSERT INTO note (text) VALUES ('two')", "");
    try h.run(1, db, "INSERT INTO note (text) VALUES ('one')", &.{});
    try std.testing.expect(!try h.answered(w2, 100));

    const e = try h.end(1, db, true);
    defer e.deinit();
    try expectOk(e);
    const two = try h.wait(w2);
    defer two.deinit();
    try expectOk(two);

    const q = try h.query(3, db, "SELECT text FROM note ORDER BY id", &.{});
    defer q.deinit();
    const page = try wire.decodePage(gpa, q.body);
    defer page.deinit(gpa);
    try std.testing.expectEqual(2, page.rows());
    try std.testing.expectEqualDeep(wire.Value{ .text = "one" }, page.at(0, 0));
    try std.testing.expectEqualDeep(wire.Value{ .text = "two" }, page.at(1, 0));
}

test "end without commit rolls back; end or a second begin out of turn fails" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const db = try h.open(1, .memory);
    try h.run(1, db, NOTE, &.{});

    const no_lock = try h.end(1, db, true);
    defer no_lock.deinit();
    try expectClass(no_lock, "sql");

    const b = try h.begin(1, db);
    defer b.deinit();
    try expectOk(b);
    const again = try h.begin(1, db);
    defer again.deinit();
    try expectClass(again, "sql");
    try h.run(1, db, "INSERT INTO note (text) VALUES ('gone')", &.{});
    const e = try h.end(1, db, false);
    defer e.deinit();
    try expectOk(e);
    try std.testing.expectEqual(0, try h.count(1, db, "SELECT count(*) FROM note"));
}

test "the release of a canceled task rolls its transaction back and lets others go" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const db = try h.open(1, .memory);
    try h.run(1, db, NOTE, &.{});
    const b = try h.begin(1, db);
    defer b.deinit();
    try expectOk(b);
    try h.run(1, db, "INSERT INTO note (text) VALUES ('canceled')", &.{});

    const w2 = h.waiter(2);
    _ = h.service.query(w2, db, "SELECT count(*) FROM note", "");
    try std.testing.expect(!try h.answered(w2, 50));
    h.service.release(1);

    const a = try h.wait(w2);
    defer a.deinit();
    try expectOk(a);
    const page = try wire.decodePage(gpa, a.body);
    defer page.deinit(gpa);
    try std.testing.expectEqual(0, page.at(0, 0).int);
}

test "a release after the close keeps the queued rollback" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const db = try h.open(1, .memory);
    try h.run(1, db, NOTE, &.{});
    const b = try h.begin(1, db);
    defer b.deinit();
    try expectOk(b);
    // The database thread is busy, so the first rollback is still queued at the second release.
    const slow = h.waiter(1);
    _ = h.service.exec(slow, db, "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n) SELECT count(*) FROM n", "");
    const w2 = h.waiter(2);
    _ = h.service.query(w2, db, "SELECT count(*) FROM note", "");
    try std.testing.expect(!try h.answered(w2, 50));
    // An engine releases a canceled task at the cancel; then the end of its scope closes the
    // database, and the task's end releases it again.
    h.service.release(1);
    h.service.close(null, db);
    h.service.release(1);

    const a = try h.wait(w2);
    defer a.deinit();
    try expectOk(a);
}

test "cancel: a queued request answers 2 at once, a running statement stops with 2" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const db = try h.open(1, .memory);

    // A statement that runs for minutes unless interrupted.
    const long = "WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c) SELECT count(*) FROM c";
    const w_long = h.waiter(1);
    const long_id = h.service.query(w_long, db, long, "");
    const w_queued = h.waiter(2);
    const queued_id = h.service.query(w_queued, db, "SELECT 1", "");

    h.service.cancel(db, queued_id);
    const q = try h.wait(w_queued);
    defer q.deinit();
    try std.testing.expectEqual(status.canceled, q.status);

    try std.testing.expect(!try h.answered(w_long, 50));
    h.service.cancel(db, long_id);
    const l = try h.wait(w_long);
    defer l.deinit();
    try std.testing.expectEqual(status.canceled, l.status);

    // The database still answers.
    try std.testing.expectEqual(1, try h.count(1, db, "SELECT 1"));
}

test "a busy database answers the class busy after the busy timeout" {
    var buf: [512]u8 = undefined;
    const path = try tempPath(&buf, 1);
    drop(path);
    defer drop(path);

    var h: Harness = undefined;
    try h.init(.{ .busy_timeout_ms = 20 });
    defer h.deinit();
    const first = try h.open(1, .{ .file = path });
    const second = try h.open(2, .{ .file = path });
    try h.run(1, first, NOTE, &.{});

    const b = try h.begin(1, first);
    defer b.deinit();
    try expectOk(b);
    const busy = try h.exec(2, second, "INSERT INTO note (text) VALUES ('x')", &.{});
    defer busy.deinit();
    try expectClass(busy, "busy");

    const e = try h.end(1, first, true);
    defer e.deinit();
    try expectOk(e);
    try h.run(2, second, "INSERT INTO note (text) VALUES ('x')", &.{});
}

test "migrate: scripts above user_version run in one transaction; twice is a no-op" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const db = try h.open(1, .memory);
    const scripts = [_][]const u8{
        NOTE,
        "ALTER TABLE note ADD COLUMN done INTEGER NOT NULL DEFAULT 0; CREATE INDEX note_done ON note (done)",
    };
    for (0..2) |_| try migrate(&h, 1, db, &scripts);
    try std.testing.expectEqual(2, try h.count(1, db, "PRAGMA user_version"));
    try h.run(1, db, "INSERT INTO note (text, done) VALUES ('m', 1)", &.{});
    try std.testing.expectEqual(1, try h.count(1, db, "SELECT count(*) FROM note WHERE done = 1"));
}

test "a failing migration script rolls the whole migration back" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const db = try h.open(1, .memory);
    const scripts = [_][]const u8{ NOTE, "CREATE TABLE broken (" };
    try std.testing.expectError(error.MigrationFailed, migrate(&h, 1, db, &scripts));
    try std.testing.expectEqual(0, try h.count(1, db, "PRAGMA user_version"));
    try std.testing.expectEqual(0, try h.count(1, db, "SELECT count(*) FROM sqlite_schema WHERE name = 'note'"));
}

/// The steps of core `Sqlite.migrate!`.
fn migrate(h: *Harness, task: u64, db: u64, scripts: []const []const u8) !void {
    const b = try h.begin(task, db);
    defer b.deinit();
    try expectOk(b);
    const version: usize = @intCast(try h.count(task, db, "PRAGMA user_version"));
    for (scripts[@min(version, scripts.len)..], version + 1..) |script, n| {
        const a = try h.exec(task, db, script, &.{});
        defer a.deinit();
        if (a.status != status.ok) {
            const e = try h.end(task, db, false);
            e.deinit();
            return error.MigrationFailed;
        }
        var buf: [40]u8 = undefined;
        try h.run(task, db, try std.fmt.bufPrint(&buf, "PRAGMA user_version = {d}", .{n}), &.{});
    }
    const e = try h.end(task, db, true);
    defer e.deinit();
    try expectOk(e);
}

test "after close, requests answer 4; an unknown database answers 4" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const db = try h.open(1, .memory);
    const w = h.waiter(1);
    h.service.close(w, db);
    const closed = try h.wait(w);
    defer closed.deinit();
    try expectOk(closed);

    const after = try h.query(1, db, "SELECT 1", &.{});
    defer after.deinit();
    try std.testing.expectEqual(status.gone, after.status);
    const unknown = try h.query(1, 999, "SELECT 1", &.{});
    defer unknown.deinit();
    try std.testing.expectEqual(status.gone, unknown.status);
}

test "close waits for the lock holder's queue; the requests left behind answer 4" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const db = try h.open(1, .memory);
    const b = try h.begin(1, db);
    defer b.deinit();
    try expectOk(b);
    const w2 = h.waiter(2);
    _ = h.service.query(w2, db, "SELECT 1", "");
    h.service.close(null, db);
    const left = try h.wait(w2);
    defer left.deinit();
    try std.testing.expectEqual(status.gone, left.status);
}

test "a file that cannot be opened answers 6" {
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const w = h.waiter(1);
    _ = h.service.open(w, .{ .file = "/nonexistent-folder-of-boink/x.db" });
    const a = try h.wait(w);
    defer a.deinit();
    try expectClass(a, "failed");
}

test "deinit cancels queued requests and stops a running statement" {
    var h: Harness = undefined;
    try h.init(.{});
    const db = try h.open(1, .memory);
    const long = "WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c) SELECT count(*) FROM c";
    _ = h.service.query(h.waiter(1), db, long, "");
    _ = h.service.query(h.waiter(2), db, "SELECT 1", "");
    h.deinit();
}

test {
    _ = sqlite;
}
