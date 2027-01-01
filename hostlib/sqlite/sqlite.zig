//! hostlib/sqlite: SQLite for the native hosts (design 0010, mac-services 3.9). Module
//! `hostsqlite` (build.zig `hostSqlite`). The engines answer the `Io` kinds 220 to 226 with it.
//!
//! - **Library** (`c.zig`): on Apple the system `libsqlite3.dylib`, loaded at the first open;
//!   on DVUI `libboink_sqlite` beside the app; on the other test hosts the linked amalgamation.
//! - **A thread per database.** `Service.open` starts the thread, which opens the file and then
//!   runs the requests of that database one by one. The UI thread only queues requests and
//!   never waits: each answer is a completion on the host's `completion.Queue`, for the
//!   request's waiter (the task and its wait).
//! - **The transaction lock.** `begin` (kind 224) runs `BEGIN IMMEDIATE` and gives the
//!   database to the task of its waiter (the owner) until `end` (kind 225) runs `COMMIT` or
//!   `ROLLBACK`. While a task holds it, the requests of other tasks stay queued in their
//!   order, so a transaction never mixes with other statements. The holder's own requests
//!   pass. `release` (the task ended or was canceled) rolls the transaction back.
//! - **The statement cache.** `Options.cache_size` (64) prepared statements per database, by
//!   SQL text; the least recently used one is finalized first. A text with more than one
//!   statement (a migration script) is not cached.
//! - **Pages.** A query answers a page of at most `Options.page_rows` (1000) rows or about
//!   `Options.page_bytes` (1 MiB; a page always holds at least one row). With more rows the
//!   answer's `num` is a cursor for `next` (kind 223); 0 means the last page. `wire.zig` has
//!   the page and value forms.
//! - **Migrations.** Core `Sqlite.migrate!` reads `PRAGMA user_version` and runs each newer
//!   script in one transaction with `exec`; `exec` runs every statement of a script.
//!
//! Answers (status, `num`, `text`, `body`):
//!
//! | Request | Done (200) |
//! |---|---|
//! | `open` | `num` the database id (the same id `open` returned) |
//! | `exec` | `num` the changes of the last statement, `body` its last insert row id (8 bytes, `I64`) |
//! | `query`, `next` | `num` the cursor (0: no more rows), `body` the page |
//! | `begin`, `end`, `close` | nothing |
//!
//! Other answers: 2 canceled; 3 no SQLite on this host; 4 no such database or cursor; 6 an
//! error, `text` = class, a tab, SQLite's message. The classes are `busy` (the file is locked
//! by another connection after `Options.busy_timeout_ms`), `constraint`, `sql` (a bad
//! statement or wrong parameters) and `failed` (anything else).
//!
//! Every `Service` function runs on the UI thread. A crash in SQLite is not caught.
const std = @import("std");
pub const completion = @import("hostio").completion;
pub const Waiter = completion.Waiter;
pub const c = @import("c.zig");
pub const wire = @import("wire.zig");

pub const status = struct {
    pub const ok: u16 = 200;
    pub const canceled: u16 = 2;
    pub const not_here: u16 = 3;
    pub const gone: u16 = 4;
    pub const failed: u16 = 6;
};

pub const Options = struct {
    busy_timeout_ms: c_int = 5000,
    cache_size: usize = 64,
    page_rows: usize = 1000,
    page_bytes: usize = 1 << 20,
    /// The path of `libboink_sqlite`, for a host that loads it (`c.load`). It must stay valid.
    library: ?[*:0]const u8 = null,
};

pub const Place = union(enum) {
    memory,
    /// The file's path (the engine resolves `AppData` and `Picked`).
    file: []const u8,
};

/// Counters of one database, for tests.
pub const Stats = struct {
    /// Statements prepared so far (a cache hit prepares none).
    prepared: u64,
    /// Statements in the cache now.
    cached: u64,
};

const DB_STACK = 2 << 20;
/// SQLite calls the progress handler every this many virtual machine steps.
const PROGRESS_OPS = 1000;

pub const Service = struct {
    gpa: std.mem.Allocator,
    queue: *completion.Queue,
    options: Options,
    dbs: std.ArrayList(*Db) = .empty,
    next_db: u64 = 1,
    next_request: u64 = 1,

    /// `gpa` must be thread-safe. Answers are allocated with `queue.gpa`.
    pub fn init(gpa: std.mem.Allocator, queue: *completion.Queue, options: Options) Service {
        return .{ .gpa = gpa, .queue = queue, .options = options };
    }

    /// Cancel every queued request, stop running statements, close each database and join
    /// its thread.
    pub fn deinit(s: *Service) void {
        for (s.dbs.items) |db| {
            db.lock.lock();
            const queued = db.takeQueued();
            if (db.running) |_| db.interrupt();
            if (!db.closing) {
                db.closing = true;
                db.todo.append(s.gpa, &db.close_request) catch unreachable; // room kept at open
            }
            db.lock.unlock();
            db.signal.notify();
            for (queued) |r| s.finish(r, status.canceled, 0, "", "");
            s.gpa.free(queued);
        }
        for (s.dbs.items) |db| s.freeDb(db);
        s.dbs.deinit(s.gpa);
    }

    /// Start a database thread that opens `place` (kind 220). Its id, which the answer repeats;
    /// 0 if it could not start (answered).
    pub fn open(s: *Service, waiter: Waiter, place: Place) u64 {
        s.reap();
        const id = s.next_db;
        const db = s.startDb(id, waiter, place) catch {
            s.queue.postOrStatus(waiter, status.failed, 0, "failed\tthe database thread did not start", "");
            return 0;
        };
        s.next_db += 1;
        s.dbs.append(s.gpa, db) catch {
            // Without a list entry nobody can reach it: close it at once.
            s.stopDb(db);
            s.freeDb(db);
            return 0;
        };
        return id;
    }

    /// Run `sql` with `params` (wire values) to its end (kind 221). The request id, for
    /// `cancel`; 0 if it was answered at once.
    pub fn exec(s: *Service, waiter: Waiter, db: u64, sql: []const u8, params: []const u8) u64 {
        return s.submit(db, .{ .waiter = waiter, .task = waiter.task, .kind = .exec }, sql, params);
    }

    /// Run the query `sql` and answer its first page (kind 222).
    pub fn query(s: *Service, waiter: Waiter, db: u64, sql: []const u8, params: []const u8) u64 {
        return s.submit(db, .{ .waiter = waiter, .task = waiter.task, .kind = .query }, sql, params);
    }

    /// The next page of `cursor` (kind 223).
    pub fn next(s: *Service, waiter: Waiter, db: u64, cursor: u64) u64 {
        return s.submit(db, .{ .waiter = waiter, .task = waiter.task, .kind = .next, .cursor = cursor }, "", "");
    }

    /// Take the transaction lock and run `BEGIN IMMEDIATE` (kind 224).
    pub fn begin(s: *Service, waiter: Waiter, db: u64) u64 {
        return s.submit(db, .{ .waiter = waiter, .task = waiter.task, .kind = .begin }, "", "");
    }

    /// `COMMIT` (or `ROLLBACK`) and give the lock back (kind 225).
    pub fn end(s: *Service, waiter: Waiter, db: u64, commit: bool) u64 {
        return s.submit(db, .{ .waiter = waiter, .task = waiter.task, .kind = .end, .commit = commit }, "", "");
    }

    /// Close the database after the requests queued before this (kind 226); the requests
    /// that still wait for the lock answer 4. The answer goes to `waiter` if there is one.
    pub fn close(s: *Service, waiter: ?Waiter, id: u64) void {
        s.reap();
        const db = s.find(id) orelse {
            if (waiter) |w| s.queue.postOrStatus(w, status.gone, 0, "", "");
            return;
        };
        db.lock.lock();
        defer db.lock.unlock();
        if (db.closing) {
            if (waiter) |w| s.queue.postOrStatus(w, status.gone, 0, "", "");
            return;
        }
        db.closing = true;
        db.close_request.waiter = waiter;
        db.todo.append(s.gpa, &db.close_request) catch unreachable; // room kept at open
        db.signal.notify();
    }

    /// Cancel a request: a queued one answers 2 now, a running statement is interrupted
    /// (and answers 2). Unknown ids are ignored.
    pub fn cancel(s: *Service, db_id: u64, request: u64) void {
        const db = s.find(db_id) orelse return;
        db.lock.lock();
        for (db.todo.items, 0..) |r, n| if (r.id == request) {
            _ = db.todo.orderedRemove(n);
            db.lock.unlock();
            s.finish(r, status.canceled, 0, "", "");
            return;
        };
        if (db.running) |r| if (r.id == request) db.interrupt();
        db.lock.unlock();
    }

    /// The task `owner` ended (or was canceled): its queued requests answer 2, its running
    /// statement stops, and on every database its cursors end and its transaction rolls back.
    pub fn release(s: *Service, owner: u64) void {
        for (s.dbs.items) |db| {
            db.lock.lock();
            var canceled: std.ArrayList(*Request) = .empty;
            var n: usize = 0;
            while (n < db.todo.items.len) {
                const r = db.todo.items[n];
                // A rollback that an earlier release queued stays.
                if (r.task == owner and r.kind != .close and r.kind != .release) {
                    _ = db.todo.orderedRemove(n);
                    canceled.append(s.gpa, r) catch {};
                } else n += 1;
            }
            if (db.running) |r| if (r.task == owner) db.interrupt();
            const queued = if (db.closing) false else blk: {
                const r = s.newRequest(.{ .waiter = null, .task = owner, .kind = .release }, "", "") catch break :blk false;
                db.todo.append(s.gpa, r) catch {
                    s.freeRequest(r);
                    break :blk false;
                };
                break :blk true;
            };
            db.lock.unlock();
            if (queued) db.signal.notify();
            for (canceled.items) |r| s.finish(r, status.canceled, 0, "", "");
            canceled.deinit(s.gpa);
        }
    }

    pub fn stats(s: *Service, id: u64) ?Stats {
        const db = s.find(id) orelse return null;
        return .{ .prepared = db.prepared.load(.monotonic), .cached = db.cached.load(.monotonic) };
    }

    fn find(s: *Service, id: u64) ?*Db {
        for (s.dbs.items) |db| if (db.id == id and !db.exited.load(.acquire)) return db;
        return null;
    }

    fn submit(s: *Service, id: u64, fields: Request, sql: []const u8, params: []const u8) u64 {
        s.reap();
        const db = s.find(id) orelse return s.answerNow(fields.waiter, status.gone, "");
        const r = s.newRequest(fields, sql, params) catch return s.answerNow(fields.waiter, status.failed, "failed\tOutOfMemory");
        db.lock.lock();
        if (db.closing) {
            db.lock.unlock();
            s.freeRequest(r);
            return s.answerNow(fields.waiter, status.gone, "");
        }
        db.todo.append(s.gpa, r) catch {
            db.lock.unlock();
            s.freeRequest(r);
            return s.answerNow(fields.waiter, status.failed, "failed\tOutOfMemory");
        };
        db.lock.unlock();
        db.signal.notify();
        return r.id;
    }

    fn answerNow(s: *Service, waiter: ?Waiter, st: u16, text: []const u8) u64 {
        if (waiter) |w| s.queue.postOrStatus(w, st, 0, text, "");
        return 0;
    }

    fn newRequest(s: *Service, fields: Request, sql: []const u8, params: []const u8) !*Request {
        const r = try s.gpa.create(Request);
        errdefer s.gpa.destroy(r);
        r.* = fields;
        r.id = s.next_request;
        r.sql = try s.gpa.dupe(u8, sql);
        errdefer s.gpa.free(r.sql);
        r.params = try s.gpa.dupe(u8, params);
        s.next_request += 1;
        return r;
    }

    fn freeRequest(s: *Service, r: *Request) void {
        s.gpa.free(r.sql);
        s.gpa.free(r.params);
        s.gpa.destroy(r);
    }

    /// Answer `r` (if it has a waiter) and free it.
    fn finish(s: *Service, r: *Request, st: u16, num: u64, text: []const u8, body: []const u8) void {
        if (r.waiter) |w| s.queue.postOrStatus(w, st, num, text, body);
        if (r.kind != .close) s.freeRequest(r);
    }

    fn startDb(s: *Service, id: u64, waiter: Waiter, place: Place) !*Db {
        const db = try s.gpa.create(Db);
        errdefer s.gpa.destroy(db);
        const path = switch (place) {
            .memory => try s.gpa.dupeSentinel(u8, ":memory:", 0),
            .file => |p| try s.gpa.dupeSentinel(u8, p, 0),
        };
        errdefer s.gpa.free(path);
        db.* = .{ .id = id, .service = s, .path = path, .is_memory = place == .memory, .open_waiter = waiter };
        // Room for the close request, so `close` and `deinit` cannot fail.
        try db.todo.ensureTotalCapacity(s.gpa, 8);
        errdefer db.todo.deinit(s.gpa);
        db.thread = try std.Thread.spawn(.{ .stack_size = DB_STACK }, Db.main, .{db});
        return db;
    }

    fn stopDb(s: *Service, db: *Db) void {
        db.lock.lock();
        db.closing = true;
        db.todo.append(s.gpa, &db.close_request) catch unreachable;
        db.lock.unlock();
        db.signal.notify();
    }

    /// Join the thread of `db` and free it.
    fn freeDb(s: *Service, db: *Db) void {
        db.thread.join();
        db.todo.deinit(s.gpa);
        s.gpa.free(db.path);
        s.gpa.destroy(db);
    }

    /// Free the databases whose threads have ended (closed, or the open failed).
    fn reap(s: *Service) void {
        var n: usize = 0;
        while (n < s.dbs.items.len) {
            const db = s.dbs.items[n];
            if (db.exited.load(.acquire)) {
                _ = s.dbs.swapRemove(n);
                s.freeDb(db);
            } else n += 1;
        }
    }
};

const Kind = enum { exec, query, next, begin, end, release, close };

const Request = struct {
    id: u64 = 0,
    /// Null: nobody waits for the answer (close at the end of a scope).
    waiter: ?Waiter,
    /// The task of the request (the waiter's; the ended task of a release).
    task: ?u64 = null,
    kind: Kind,
    /// Owned (the service's allocator).
    sql: []u8 = &.{},
    params: []u8 = &.{},
    cursor: u64 = 0,
    commit: bool = false,
};

/// The failure of the last statement of a database thread, as its answer. A function that
/// fails sets `Db.last` and returns `error.Fail`.
const Failure = struct {
    status: u16,
    /// Empty: the answer is the status alone.
    class: []const u8,
    message: []const u8,
};

const Fail = error{Fail};

const Cached = struct {
    /// Owned.
    sql: []u8,
    stmt: *c.Stmt,
    used: u64,
};

const Cursor = struct {
    id: u64,
    task: ?u64,
    /// Owned: the key of the cache when the cursor ends.
    sql: []u8,
    /// On a row that the next page starts with.
    stmt: *c.Stmt,
};

const Db = struct {
    id: u64,
    service: *Service,
    thread: std.Thread = undefined,
    /// Owned, the file name for `sqlite3_open_v2`.
    path: [:0]u8,
    is_memory: bool,
    open_waiter: Waiter,

    // Shared with the UI thread, under `lock`.
    lock: completion.Lock = .{},
    signal: completion.Signal = .{},
    todo: std.ArrayList(*Request) = .empty,
    running: ?*Request = null,
    closing: bool = false,
    close_request: Request = .{ .waiter = null, .kind = .close },
    exited: std.atomic.Value(bool) = .init(false),
    /// Set to stop the running request: SQLite's progress handler sees it and interrupts.
    /// `take` clears it for the next request.
    stop_running: std.atomic.Value(bool) = .init(false),
    prepared: std.atomic.Value(u64) = .init(0),
    cached: std.atomic.Value(u64) = .init(0),

    // The database thread's own (`api` and `conn` are set before the first request runs).
    api: *const c.Api = undefined,
    conn: *c.Db = undefined,
    /// The task that holds the transaction lock.
    holder: ?u64 = null,
    cache: std.ArrayList(Cached) = .empty,
    tick: u64 = 0,
    cursors: std.ArrayList(Cursor) = .empty,
    next_cursor: u64 = 1,
    last: Failure = undefined,
    /// The message of `last` (SQLite's text changes with the next call).
    last_message: [256]u8 = undefined,

    fn gpa(db: *Db) std.mem.Allocator {
        return db.service.gpa;
    }

    /// Under `lock`: stop the running request. (Not `sqlite3_interrupt`: a statement that has
    /// not started yet would clear its flag and run on.)
    fn interrupt(db: *Db) void {
        db.stop_running.store(true, .release);
    }

    /// SQLite's progress handler: nonzero interrupts the running statement.
    fn progress(ctx: ?*anyopaque) callconv(.c) c_int {
        const db: *Db = @ptrCast(@alignCast(ctx.?));
        return @intFromBool(db.stop_running.load(.acquire));
    }

    /// Under `lock`: remove the queued requests (not the close request).
    fn takeQueued(db: *Db) []*Request {
        var out: std.ArrayList(*Request) = .empty;
        var n: usize = 0;
        while (n < db.todo.items.len) {
            const r = db.todo.items[n];
            if (r.kind == .close) {
                n += 1;
                continue;
            }
            out.append(db.gpa(), r) catch {
                n += 1;
                continue;
            };
            _ = db.todo.orderedRemove(n);
        }
        return out.toOwnedSlice(db.gpa()) catch &.{};
    }

    fn main(db: *Db) void {
        defer db.exited.store(true, .release);
        if (!db.openConnection()) {
            db.lock.lock();
            db.closing = true;
            db.lock.unlock();
            return;
        }
        while (true) {
            const r = db.take();
            if (r.kind == .close) return db.closeConnection(r);
            db.run(r);
            db.lock.lock();
            db.running = null;
            db.lock.unlock();
            db.service.freeRequest(r);
        }
    }

    /// The first queued request that may run now: any, if no task holds the lock; else the
    /// holder's own, a release or the close.
    fn take(db: *Db) *Request {
        db.lock.lock();
        defer db.lock.unlock();
        while (true) {
            for (db.todo.items, 0..) |r, n| {
                const may_run = db.holder == null or r.kind == .release or r.kind == .close or r.task == db.holder;
                if (!may_run) continue;
                _ = db.todo.orderedRemove(n);
                db.running = r;
                db.stop_running.store(false, .release);
                return r;
            }
            const seen = db.signal.current();
            db.lock.unlock();
            db.signal.wait(seen, null);
            db.lock.lock();
        }
    }

    fn openConnection(db: *Db) bool {
        const q = db.service.queue;
        const w = db.open_waiter;
        db.api = c.load(db.service.options.library) orelse {
            const missing = if (c.uses_system) "the system library " ++ c.system_path ++ " is missing" else "the boink_sqlite library is not in this app";
            q.postOrStatus(w, status.not_here, 0, "SQLite: " ++ missing, "");
            return false;
        };
        var conn: ?*c.Db = null;
        var flags: c_int = c.OPEN_READWRITE | c.OPEN_CREATE | c.OPEN_EXRESCODE;
        if (db.is_memory) flags |= c.OPEN_MEMORY;
        const rc = db.api.sqlite3_open_v2(db.path.ptr, &conn, flags, null);
        if (conn) |x| {
            db.conn = x;
        } else {
            q.postOrStatus(w, status.failed, 0, "failed\tout of memory", "");
            return false;
        }
        if (rc != c.OK) {
            db.sqlFail(rc) catch {};
            postFailure(q, w, db.last);
            _ = db.api.sqlite3_close_v2(db.conn);
            return false;
        }
        _ = db.api.sqlite3_busy_timeout(db.conn, db.service.options.busy_timeout_ms);
        db.api.sqlite3_progress_handler(db.conn, PROGRESS_OPS, &progress, db);
        db.execScript("PRAGMA foreign_keys = ON") catch {
            postFailure(q, w, db.last);
            _ = db.api.sqlite3_close_v2(db.conn);
            return false;
        };
        q.postOrStatus(w, status.ok, db.id, "", "");
        return true;
    }

    fn closeConnection(db: *Db, r: *Request) void {
        for (db.cursors.items) |cur| db.endCursor(cur);
        db.cursors.deinit(db.gpa());
        if (db.holder != null) db.rollback();
        for (db.cache.items) |e| {
            _ = db.api.sqlite3_finalize(e.stmt);
            db.gpa().free(e.sql);
        }
        db.cache.deinit(db.gpa());
        _ = db.api.sqlite3_close_v2(db.conn);
        db.lock.lock();
        const left = db.takeQueued();
        db.running = null;
        db.lock.unlock();
        for (left) |x| db.service.finish(x, status.gone, 0, "", "");
        db.gpa().free(left);
        if (r.waiter) |w| db.service.queue.postOrStatus(w, status.ok, 0, "", "");
    }

    fn run(db: *Db, r: *Request) void {
        const done = switch (r.kind) {
            .exec => db.runExec(r),
            .query => db.runQuery(r),
            .next => db.runNext(r),
            .begin => db.runBegin(r),
            .end => db.runEnd(r),
            .release => db.runRelease(r.task),
            .close => unreachable,
        };
        done catch if (r.waiter) |w| postFailure(db.service.queue, w, db.last);
    }

    fn answer(db: *Db, r: *Request, num: u64, body: []const u8) void {
        if (r.waiter) |w| db.service.queue.postOrStatus(w, status.ok, num, "", body);
    }

    fn answerOwned(db: *Db, r: *Request, num: u64, body: []u8) void {
        const q = db.service.queue;
        const w = r.waiter orelse return q.free(body);
        q.postOwned(w, status.ok, num, &.{}, body) catch {
            q.free(body);
            q.postOrStatus(w, status.failed, 0, "failed\tOutOfMemory", "");
        };
    }

    /// Set `last` and fail.
    fn setFail(db: *Db, st: u16, class: []const u8, message: []const u8) Fail {
        const n = @min(message.len, db.last_message.len);
        @memcpy(db.last_message[0..n], message[0..n]);
        db.last = .{ .status = st, .class = class, .message = db.last_message[0..n] };
        return error.Fail;
    }

    /// Fail with the class of `rc` and SQLite's message.
    fn sqlFail(db: *Db, rc: c_int) Fail {
        const f = classify(rc);
        return db.setFail(f.status, f.class, std.mem.span(db.api.sqlite3_errmsg(db.conn)));
    }

    fn outOfMemory(db: *Db) Fail {
        return db.setFail(status.failed, "failed", "OutOfMemory");
    }

    // Requests ------------------------------------------------------------------------

    fn runExec(db: *Db, r: *Request) Fail!void {
        try db.execAll(r.sql, r.params);
        var row_id: [8]u8 = undefined;
        std.mem.writeInt(i64, &row_id, db.api.sqlite3_last_insert_rowid(db.conn), .little);
        db.answer(r, @bitCast(db.api.sqlite3_changes64(db.conn)), &row_id);
    }

    fn runQuery(db: *Db, r: *Request) Fail!void {
        const stmt = try db.prepareOnly(r.sql);
        db.bindAll(stmt, r.params) catch |e| {
            db.putBack(r.sql, stmt);
            return e;
        };
        try db.answerPage(r, stmt, db.api.sqlite3_step(stmt), r.sql);
    }

    fn runNext(db: *Db, r: *Request) Fail!void {
        const n = for (db.cursors.items, 0..) |cur, n| {
            if (cur.id == r.cursor and cur.task == r.task) break n;
        } else return db.setFail(status.gone, "", "");
        const cur = db.cursors.swapRemove(n);
        defer db.gpa().free(cur.sql);
        try db.answerPage(r, cur.stmt, c.ROW, cur.sql);
    }

    /// Answer `r` with a page of `stmt`, whose last step gave `first`. With rows left the
    /// statement becomes a cursor; at the end it goes back to the cache; on a failure it is
    /// finalized.
    fn answerPage(db: *Db, r: *Request, stmt: *c.Stmt, first: c_int, sql: []const u8) Fail!void {
        const qa = db.service.queue.gpa;
        var page: std.ArrayList(u8) = .empty;
        const more = db.writePage(stmt, first, &page) catch |e| {
            page.deinit(qa);
            _ = db.api.sqlite3_finalize(stmt);
            return e;
        };
        if (!more) {
            db.putBack(sql, stmt);
            const body = page.toOwnedSlice(qa) catch {
                page.deinit(qa);
                return db.outOfMemory();
            };
            return db.answerOwned(r, 0, body);
        }
        db.keepCursor(r.task, sql, stmt) catch {
            page.deinit(qa);
            _ = db.api.sqlite3_finalize(stmt);
            return db.outOfMemory();
        };
        const body = page.toOwnedSlice(qa) catch {
            page.deinit(qa);
            return db.outOfMemory(); // the cursor stays until the task's release
        };
        db.answerOwned(r, db.next_cursor - 1, body);
    }

    /// The column names, then rows from `stmt` (whose last step gave `first`) until the end
    /// or a full page. True: rows are left, and `stmt` is on the first of them.
    fn writePage(db: *Db, stmt: *c.Stmt, first: c_int, page: *std.ArrayList(u8)) Fail!bool {
        const opts = db.service.options;
        try db.writeNames(stmt, page);
        var rc = first;
        var rows: usize = 0;
        while (rc == c.ROW) {
            try db.writeRow(stmt, page);
            rows += 1;
            rc = db.api.sqlite3_step(stmt);
            const is_full = rows >= opts.page_rows or page.items.len >= opts.page_bytes;
            if (rc == c.ROW and is_full) return true;
        }
        if (rc != c.DONE) return db.sqlFail(rc);
        return false;
    }

    fn keepCursor(db: *Db, task: ?u64, sql: []const u8, stmt: *c.Stmt) error{OutOfMemory}!void {
        const key = try db.gpa().dupe(u8, sql);
        errdefer db.gpa().free(key);
        try db.cursors.append(db.gpa(), .{ .id = db.next_cursor, .task = task, .sql = key, .stmt = stmt });
        db.next_cursor += 1;
    }

    fn runBegin(db: *Db, r: *Request) Fail!void {
        if (db.holder != null) return db.setFail(status.failed, "sql", "a transaction is already open");
        try db.execAll("BEGIN IMMEDIATE", "");
        db.holder = r.task;
        db.answer(r, 0, "");
    }

    fn runEnd(db: *Db, r: *Request) Fail!void {
        if (db.holder == null or db.holder != r.task) return db.setFail(status.failed, "sql", "no transaction is open");
        db.holder = null;
        if (!r.commit) {
            db.rollback();
            return db.answer(r, 0, "");
        }
        db.execAll("COMMIT", "") catch |e| {
            // `last` keeps the message of COMMIT: the rollback's own failure is not reported.
            const why = db.last;
            db.rollback();
            db.last = why;
            return e;
        };
        db.answer(r, 0, "");
    }

    fn runRelease(db: *Db, task: ?u64) Fail!void {
        var n: usize = 0;
        while (n < db.cursors.items.len) {
            if (db.cursors.items[n].task == task) db.endCursor(db.cursors.swapRemove(n)) else n += 1;
        }
        if (db.holder != null and db.holder == task) {
            db.holder = null;
            db.rollback();
        }
    }

    fn endCursor(db: *Db, cur: Cursor) void {
        db.putBack(cur.sql, cur.stmt);
        db.gpa().free(cur.sql);
    }

    /// `ROLLBACK`, if SQLite has not already rolled back (some errors end a transaction).
    /// It does not change `last`.
    fn rollback(db: *Db) void {
        if (db.api.sqlite3_get_autocommit(db.conn) != 0) return;
        const why = db.last;
        db.execScript("ROLLBACK") catch {};
        db.last = why;
    }

    // Statements ----------------------------------------------------------------------

    /// Run every statement of `sql`. Parameters bind to a text of one statement only.
    fn execAll(db: *Db, sql: []const u8, params: []const u8) Fail!void {
        const first = try db.prepareFirst(sql);
        const stmt = first.stmt orelse return;
        if (first.rest_is_empty) {
            defer db.putBack(sql, stmt);
            try db.bindAll(stmt, params);
            const rc = db.stepToEnd(stmt);
            if (rc != c.DONE) return db.sqlFail(rc);
            return;
        }
        defer _ = db.api.sqlite3_finalize(stmt);
        if (params.len > 0) return db.setFail(status.failed, "sql", "parameters need a text of one statement");
        const rc = db.stepToEnd(stmt);
        if (rc != c.DONE) return db.sqlFail(rc);
        try db.execScript(first.rest);
    }

    /// Run each statement of a script with no parameters (not cached).
    fn execScript(db: *Db, script: []const u8) Fail!void {
        var rest = script;
        while (true) {
            const p = try db.prepareRaw(rest);
            const stmt = p.stmt orelse return;
            defer _ = db.api.sqlite3_finalize(stmt);
            const rc = db.stepToEnd(stmt);
            if (rc != c.DONE) return db.sqlFail(rc);
            rest = p.rest;
        }
    }

    fn stepToEnd(db: *Db, stmt: *c.Stmt) c_int {
        while (true) {
            const rc = db.api.sqlite3_step(stmt);
            if (rc != c.ROW) return rc;
        }
    }

    const Prepared = struct {
        /// Null: the text has no statement (only spaces or comments).
        stmt: ?*c.Stmt,
        rest: []const u8,
        rest_is_empty: bool,
    };

    /// The first statement of `sql`, from the cache when `sql` is one statement.
    fn prepareFirst(db: *Db, sql: []const u8) Fail!Prepared {
        if (db.takeCached(sql)) |stmt| return .{ .stmt = stmt, .rest = "", .rest_is_empty = true };
        return db.prepareRaw(sql);
    }

    /// A query: exactly one statement.
    fn prepareOnly(db: *Db, sql: []const u8) Fail!*c.Stmt {
        const p = try db.prepareFirst(sql);
        const stmt = p.stmt orelse return db.setFail(status.failed, "sql", "the text has no statement");
        if (!p.rest_is_empty) {
            _ = db.api.sqlite3_finalize(stmt);
            return db.setFail(status.failed, "sql", "a query must be one statement");
        }
        return stmt;
    }

    fn prepareRaw(db: *Db, sql: []const u8) Fail!Prepared {
        if (sql.len == 0) return .{ .stmt = null, .rest = "", .rest_is_empty = true };
        const len = std.math.cast(c_int, sql.len) orelse return db.setFail(status.failed, "sql", "the text is too long");
        var stmt: ?*c.Stmt = null;
        var tail: ?[*]const u8 = null;
        const rc = db.api.sqlite3_prepare_v2(db.conn, sql.ptr, len, &stmt, &tail);
        if (rc != c.OK) return db.sqlFail(rc);
        if (stmt != null) _ = db.prepared.fetchAdd(1, .monotonic);
        const used = if (tail) |t| @intFromPtr(t) - @intFromPtr(sql.ptr) else sql.len;
        const rest = sql[used..];
        return .{ .stmt = stmt, .rest = rest, .rest_is_empty = isBlank(rest) };
    }

    fn takeCached(db: *Db, sql: []const u8) ?*c.Stmt {
        for (db.cache.items, 0..) |e, n| if (std.mem.eql(u8, e.sql, sql)) {
            _ = db.cache.swapRemove(n);
            db.gpa().free(e.sql);
            _ = db.cached.fetchSub(1, .monotonic);
            return e.stmt;
        };
        return null;
    }

    /// Reset `stmt` and keep it in the cache under `sql`, or finalize it when the cache
    /// cannot take it.
    fn putBack(db: *Db, sql: []const u8, stmt: *c.Stmt) void {
        _ = db.api.sqlite3_reset(stmt);
        _ = db.api.sqlite3_clear_bindings(stmt);
        if (db.service.options.cache_size == 0) {
            _ = db.api.sqlite3_finalize(stmt);
            return;
        }
        if (db.cache.items.len >= db.service.options.cache_size) db.evictOldest();
        const key = db.gpa().dupe(u8, sql) catch {
            _ = db.api.sqlite3_finalize(stmt);
            return;
        };
        db.tick += 1;
        db.cache.append(db.gpa(), .{ .sql = key, .stmt = stmt, .used = db.tick }) catch {
            db.gpa().free(key);
            _ = db.api.sqlite3_finalize(stmt);
            return;
        };
        _ = db.cached.fetchAdd(1, .monotonic);
    }

    fn evictOldest(db: *Db) void {
        var oldest: usize = 0;
        for (db.cache.items, 0..) |e, n| {
            if (e.used < db.cache.items[oldest].used) oldest = n;
        }
        const e = db.cache.swapRemove(oldest);
        _ = db.api.sqlite3_finalize(e.stmt);
        db.gpa().free(e.sql);
        _ = db.cached.fetchSub(1, .monotonic);
    }

    fn bindAll(db: *Db, stmt: *c.Stmt, params: []const u8) Fail!void {
        // Check the whole list first: a bad list binds nothing.
        var count: usize = 0;
        var check: wire.Reader = .{ .bytes = params };
        while (true) {
            const v = (check.next() catch return db.setFail(status.failed, "failed", "the parameters are not in the wire form")) orelse break;
            count += 1;
            if (v == .real and std.math.isNan(v.real)) return db.setFail(status.failed, "sql", "NaN is not a value of SQLite");
        }
        if (count != @as(usize, @intCast(db.api.sqlite3_bind_parameter_count(stmt))))
            return db.setFail(status.failed, "sql", "the number of parameters differs from the statement's");
        var r: wire.Reader = .{ .bytes = params };
        var i: c_int = 1;
        while (r.next() catch unreachable) |v| : (i += 1) {
            const rc = switch (v) {
                .null => db.api.sqlite3_bind_null(stmt, i),
                .int => |n| db.api.sqlite3_bind_int64(stmt, i, n),
                .real => |x| db.api.sqlite3_bind_double(stmt, i, x),
                .text => |s| db.api.sqlite3_bind_text64(stmt, i, s.ptr, s.len, c.TRANSIENT, c.UTF8),
                // A null pointer would bind NULL: an empty blob is a zero blob.
                .blob => |s| if (s.len == 0) db.api.sqlite3_bind_zeroblob(stmt, i, 0) else db.api.sqlite3_bind_blob64(stmt, i, s.ptr, s.len, c.TRANSIENT),
            };
            if (rc != c.OK) return db.sqlFail(rc);
        }
    }

    fn writeNames(db: *Db, stmt: *c.Stmt, page: *std.ArrayList(u8)) Fail!void {
        const qa = db.service.queue.gpa;
        const count: u32 = @intCast(db.api.sqlite3_column_count(stmt));
        wire.writeInt(page, qa, u32, count) catch return db.outOfMemory();
        for (0..count) |n| {
            const name = if (db.api.sqlite3_column_name(stmt, @intCast(n))) |p| std.mem.span(p) else "";
            wire.writeSized(page, qa, name) catch return db.outOfMemory();
        }
    }

    fn writeRow(db: *Db, stmt: *c.Stmt, page: *std.ArrayList(u8)) Fail!void {
        const qa = db.service.queue.gpa;
        const count = db.api.sqlite3_column_count(stmt);
        var n: c_int = 0;
        while (n < count) : (n += 1) {
            const v: wire.Value = switch (db.api.sqlite3_column_type(stmt, n)) {
                c.INTEGER => .{ .int = db.api.sqlite3_column_int64(stmt, n) },
                c.FLOAT => .{ .real = db.api.sqlite3_column_double(stmt, n) },
                c.TEXT => .{ .text = db.columnBytes(stmt, n, db.api.sqlite3_column_text(stmt, n)) },
                c.BLOB => .{ .blob = db.columnBytes(stmt, n, db.api.sqlite3_column_blob(stmt, n)) },
                else => .null,
            };
            wire.writeValue(page, qa, v) catch |e| return switch (e) {
                error.OutOfMemory => db.outOfMemory(),
                error.TooLong => db.setFail(status.failed, "failed", "a value is over 4 GiB"),
            };
        }
    }

    /// The bytes of a text or blob column (its size is read after its pointer, as SQLite asks).
    fn columnBytes(db: *Db, stmt: *c.Stmt, n: c_int, ptr: ?[*]const u8) []const u8 {
        const p = ptr orelse return "";
        return p[0..@intCast(db.api.sqlite3_column_bytes(stmt, n))];
    }
};

/// True if `text` holds no more SQL (spaces and semicolons only).
fn isBlank(text: []const u8) bool {
    return std.mem.trim(u8, text, " \t\r\n;").len == 0;
}

/// The answer status and class of a SQLite result code.
fn classify(rc: c_int) Failure {
    return switch (c.primary(rc)) {
        c.INTERRUPT => .{ .status = status.canceled, .class = "", .message = "" },
        c.BUSY, c.LOCKED => .{ .status = status.failed, .class = "busy", .message = "" },
        c.CONSTRAINT => .{ .status = status.failed, .class = "constraint", .message = "" },
        c.ERROR => .{ .status = status.failed, .class = "sql", .message = "" },
        else => .{ .status = status.failed, .class = "failed", .message = "" },
    };
}

fn postFailure(q: *completion.Queue, w: Waiter, f: Failure) void {
    if (f.class.len == 0) return q.postOrStatus(w, f.status, 0, "", "");
    var buf: [300]u8 = undefined;
    const text = std.fmt.bufPrint(&buf, "{s}\t{s}", .{ f.class, f.message }) catch unreachable; // class + 256
    q.postOrStatus(w, f.status, 0, text, "");
}

test {
    _ = wire;
}
