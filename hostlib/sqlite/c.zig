//! The C functions of SQLite that hostlib/sqlite calls, as one table of function pointers.
//!
//! - Apple (macOS, later iOS): the table is filled at the first `load` from the system
//!   library (`dlopen` of `/usr/lib/libsqlite3.dylib`, then `dlsym` of each name). An app
//!   that never opens a database loads nothing, and the app ships no SQLite.
//! - Every other target (the Linux test host, DVUI, later Android): the table points at the
//!   functions of the SQLite amalgamation, which the build links (`build.zig`
//!   `sqliteAmalgamation`). Only a module that calls `load` references them.
//!
//! The field names are the C names, so one list gives both the `dlsym` names and the
//! `@extern` declarations.
const std = @import("std");
const builtin = @import("builtin");
const completion = @import("hostio").completion;

pub const Db = opaque {};
pub const Stmt = opaque {};

/// The system library on Apple targets.
pub const system_path = "/usr/lib/libsqlite3.dylib";
pub const uses_system = builtin.os.tag.isDarwin();

pub const Api = struct {
    sqlite3_libversion: *const fn () callconv(.c) [*:0]const u8,
    sqlite3_open_v2: *const fn (filename: [*:0]const u8, db: *?*Db, flags: c_int, vfs: ?[*:0]const u8) callconv(.c) c_int,
    sqlite3_close_v2: *const fn (db: ?*Db) callconv(.c) c_int,
    sqlite3_extended_errcode: *const fn (db: *Db) callconv(.c) c_int,
    sqlite3_errmsg: *const fn (db: *Db) callconv(.c) [*:0]const u8,
    sqlite3_busy_timeout: *const fn (db: *Db, ms: c_int) callconv(.c) c_int,
    sqlite3_progress_handler: *const fn (db: *Db, ops: c_int, callback: ?*const fn (ctx: ?*anyopaque) callconv(.c) c_int, ctx: ?*anyopaque) callconv(.c) void,
    sqlite3_get_autocommit: *const fn (db: *Db) callconv(.c) c_int,
    sqlite3_changes64: *const fn (db: *Db) callconv(.c) i64,
    sqlite3_last_insert_rowid: *const fn (db: *Db) callconv(.c) i64,
    sqlite3_prepare_v2: *const fn (db: *Db, sql: [*]const u8, len: c_int, stmt: *?*Stmt, tail: *?[*]const u8) callconv(.c) c_int,
    sqlite3_finalize: *const fn (stmt: ?*Stmt) callconv(.c) c_int,
    sqlite3_reset: *const fn (stmt: *Stmt) callconv(.c) c_int,
    sqlite3_clear_bindings: *const fn (stmt: *Stmt) callconv(.c) c_int,
    sqlite3_step: *const fn (stmt: *Stmt) callconv(.c) c_int,
    sqlite3_bind_parameter_count: *const fn (stmt: *Stmt) callconv(.c) c_int,
    sqlite3_bind_null: *const fn (stmt: *Stmt, i: c_int) callconv(.c) c_int,
    sqlite3_bind_int64: *const fn (stmt: *Stmt, i: c_int, v: i64) callconv(.c) c_int,
    sqlite3_bind_double: *const fn (stmt: *Stmt, i: c_int, v: f64) callconv(.c) c_int,
    sqlite3_bind_text64: *const fn (stmt: *Stmt, i: c_int, v: [*]const u8, len: u64, destructor: ?*const anyopaque, encoding: u8) callconv(.c) c_int,
    sqlite3_bind_blob64: *const fn (stmt: *Stmt, i: c_int, v: [*]const u8, len: u64, destructor: ?*const anyopaque) callconv(.c) c_int,
    sqlite3_bind_zeroblob: *const fn (stmt: *Stmt, i: c_int, len: c_int) callconv(.c) c_int,
    sqlite3_column_count: *const fn (stmt: *Stmt) callconv(.c) c_int,
    sqlite3_column_name: *const fn (stmt: *Stmt, i: c_int) callconv(.c) ?[*:0]const u8,
    sqlite3_column_type: *const fn (stmt: *Stmt, i: c_int) callconv(.c) c_int,
    sqlite3_column_int64: *const fn (stmt: *Stmt, i: c_int) callconv(.c) i64,
    sqlite3_column_double: *const fn (stmt: *Stmt, i: c_int) callconv(.c) f64,
    sqlite3_column_text: *const fn (stmt: *Stmt, i: c_int) callconv(.c) ?[*]const u8,
    sqlite3_column_blob: *const fn (stmt: *Stmt, i: c_int) callconv(.c) ?[*]const u8,
    sqlite3_column_bytes: *const fn (stmt: *Stmt, i: c_int) callconv(.c) c_int,
};

// Result codes, flags and types of sqlite3.h.
pub const OK = 0;
pub const ERROR = 1;
pub const BUSY = 5;
pub const LOCKED = 6;
pub const NOMEM = 7;
pub const INTERRUPT = 9;
pub const CONSTRAINT = 19;
pub const ROW = 100;
pub const DONE = 101;

pub const OPEN_READWRITE = 0x00000002;
pub const OPEN_CREATE = 0x00000004;
pub const OPEN_MEMORY = 0x00000080;
pub const OPEN_EXRESCODE = 0x02000000;

pub const INTEGER = 1;
pub const FLOAT = 2;
pub const TEXT = 3;
pub const BLOB = 4;
pub const NULL = 5;

pub const UTF8: u8 = 1;
/// `SQLITE_TRANSIENT`: SQLite copies a bound text or blob before the bind returns.
pub const TRANSIENT: ?*const anyopaque = @ptrFromInt(std.math.maxInt(usize));

/// The primary result code of an extended one.
pub fn primary(rc: c_int) c_int {
    return rc & 0xff;
}

const State = enum(u8) { unloaded, loaded, missing };

var state: std.atomic.Value(State) = .init(.unloaded);
var load_lock: completion.Lock = .{};
var table: Api = undefined;

/// The table, loaded at the first call (any thread). Null: the system library is missing
/// or lacks a function (Apple only; a linked amalgamation always loads).
pub fn load() ?*const Api {
    switch (state.load(.acquire)) {
        .loaded => return &table,
        .missing => return null,
        .unloaded => {},
    }
    load_lock.lock();
    defer load_lock.unlock();
    if (state.load(.acquire) == .unloaded) {
        const found: ?Api = if (uses_system) loadSystem() else linked();
        if (found) |t| table = t;
        state.store(if (found == null) .missing else .loaded, .release);
    }
    return if (state.load(.acquire) == .loaded) &table else null;
}

fn loadSystem() ?Api {
    const handle = std.c.dlopen(system_path, .{ .NOW = true, .LOCAL = true }) orelse return null;
    var t: Api = undefined;
    inline for (@typeInfo(Api).@"struct".field_names) |name| {
        const sym = std.c.dlsym(handle, name) orelse return null;
        @field(t, name) = @ptrCast(@alignCast(sym));
    }
    // The handle stays open for the life of the process: statements outlive any caller.
    return t;
}

fn linked() Api {
    var t: Api = undefined;
    const info = @typeInfo(Api).@"struct";
    inline for (info.field_names, info.field_types) |name, T| {
        @field(t, name) = @extern(T, .{ .name = name });
    }
    return t;
}
