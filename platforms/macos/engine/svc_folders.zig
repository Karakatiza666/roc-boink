//! Folders, remembered files and app files: `Io` kinds 190 to 198 of core `Files`
//! (docs/gpu/DESIGN.md 5.3, design 0010), on macOS and the Linux test host. A folder is a
//! handle of the store, as a picked file is. The work in a folder runs on the IO pool
//! (`hostlib/io/folder.zig`), which lets no path and no link leave it. Kind 199 answers 3.
//!
//! The panel and the bookmarks are the host's (`boink_host_folder`; the Linux test host keeps
//! the path as the bookmark). An app file (198) is written to the app's caches.
//!
//! A test run opens no panel: `host-answer "pick-folder" NAME` picks a folder of the setup
//! (with none staged, the user dismisses the panel), which is written to a temp directory at
//! its first pick. The engine records each request for `expect-host`, on both spec runners.
const std = @import("std");
const builtin = @import("builtin");
const hostio = @import("hostio");
const tasks = @import("tasks.zig");
const engine = @import("root.zig");
const spec_host = @import("spec_host.zig");
const svc_io = @import("svc_io.zig");
const sched_mod = @import("sched");

const TRACE = @hasDecl(@import("root"), "boink_test_entries");
const Answer = tasks.Answer;
const answer = tasks.answer;
const gpa = engine.heap;
const store = &engine.store;

extern fn getenv(name: [*:0]const u8) ?[*:0]u8;

/// Swift (`Folders.swift`): `op` 190 show a panel for a folder, 195 the bookmark of the path
/// `text`, 196 the path of the bookmark `text` as `MOVED\tPATH`, 197 drop the bookmark `text`.
/// The status, with `out` valid until the next call; or 0, and the answer of call `id` comes
/// later through `boink_engine_folder_done`.
extern fn boink_host_folder(id: u32, op: u32, text: [*]const u8, text_len: usize, out: *?[*]const u8, out_len: *usize) u32;

fn oom() noreturn {
    tasks.guard.fatal("folders: out of memory");
}

/// `Host.call!` of this range, in a task.
pub fn call(kind: u32, num: u64, text: []const u8, body: []const u8) Answer {
    if (!svc_io.on) return answer(3, 0, "folders: " ++ tasks.not_here);
    const i = tasks.current() orelse tasks.guard.fatal("folders: a call outside a task");
    // A canceled task picks and changes nothing.
    if (i.canceled) return answer(2, 0, "");
    return switch (kind) {
        190 => pick(i),
        191...194 => inFolder(i, kind, num, text, body),
        195 => remember(i, num),
        196 => recall(i, text),
        197 => forget(i, text),
        198 => makeFile(i, text, body),
        else => answer(3, 0, "folders: " ++ tasks.not_here),
    };
}

fn record(comptime f: []const u8, args: anytype) void {
    if (!TRACE) return;
    const line = std.fmt.allocPrint(gpa, f, args) catch oom();
    defer gpa.free(line);
    spec_host.record(line);
}

// ---------------------------------------------------------------- the work on the pool

/// Run `op` of `folder.zig` on the pool. The answer's strings are the caller's to drop.
fn work(i: *tasks.Info, op: hostio.folder.Op, root: []const u8, rel: []const u8, body: []const u8) Answer {
    return svc_io.folder(i, op, root, rel, body);
}

fn drop(a: *Answer) void {
    a.text.decref(&engine.HOST);
    a.body.decref(&engine.HOST);
}

const Kind = enum { any, folder };

/// A new handle of the file or folder at `path`: 200 with `num` the handle and `text`
/// `prefix` and the name.
fn newHandle(i: *tasks.Info, path: []const u8, want: Kind, prefix: []const u8) Answer {
    var found = work(i, .probe, path, "", "");
    if (found.status != 200) return found;
    defer drop(&found);
    const real = found.text.asSlice();
    const is_folder = std.mem.eql(u8, found.body.items(), "folder");
    if (want == .folder and !is_folder) return answer(6, 0, "not a folder");
    return addHandle(real, std.fs.path.basename(real), is_folder, found.num, prefix);
}

fn addHandle(path: []const u8, name: []const u8, is_folder: bool, size: u64, prefix: []const u8) Answer {
    const id = if (is_folder) store.addFolder(path, name) else store.addPath(path, name, "", size);
    if (id == 0) return answer(6, 0, "too many files and folders are open: release one");
    const text = std.mem.concat(gpa, u8, &.{ prefix, name }) catch oom();
    defer gpa.free(text);
    return answer(200, id, text);
}

/// Kinds 191 to 194: the folder `num`.
fn inFolder(i: *tasks.Info, kind: u32, num: u64, text: []const u8, body: []const u8) Answer {
    const stored = store.folderPath(num) catch |e| return switch (e) {
        error.Gone => answer(4, 0, ""),
        error.NotAFolder => answer(6, 0, "not a folder"),
    };
    // Owned: the handle may go while the pool works.
    const root = gpa.dupe(u8, stored) catch oom();
    defer gpa.free(root);
    const name = std.fs.path.basename(root);
    // `WHAT\tPATH` of 192 and 194; 191 and 193 have no WHAT.
    var parts = std.mem.splitScalar(u8, text, '\t');
    const what = parts.first();
    const path = parts.rest();
    switch (kind) {
        191 => {
            record("list {s}", .{name});
            return work(i, .list, root, "", "");
        },
        192 => {
            const is_folder = std.mem.eql(u8, what, "folder");
            if (!is_folder and !std.mem.eql(u8, what, "file")) return answer(6, 0, "folders: a bad request");
            record("{s}-in {s}/{s}", .{ what, name, path });
            var found = work(i, if (is_folder) .open_folder else .open_file, root, path, "");
            if (found.status != 200) return found;
            defer drop(&found);
            const base = std.fs.path.basename(std.mem.trimEnd(u8, path, "/"));
            return addHandle(found.text.asSlice(), base, is_folder, found.num, "");
        },
        193 => {
            record("write {s}/{s}", .{ name, text });
            return done(work(i, .write, root, text, body));
        },
        else => {
            const op: hostio.folder.Op = if (std.mem.eql(u8, what, "delete")) .delete else if (std.mem.eql(u8, what, "make")) .make else return answer(6, 0, "folders: a bad request");
            record("{s} {s}/{s}", .{ if (op == .delete) "delete" else "make-folder", name, path });
            return done(work(i, op, root, path, ""));
        },
    }
}

/// The answer of a change: the status and a reason.
fn done(a: Answer) Answer {
    var r = a;
    r.num = 0;
    return r;
}

// ---------------------------------------------------------------- the panel and the bookmarks

const Ask = struct { id: u32, op: u32, text: []const u8, status: u32 = 0, out: ?[*]const u8 = null, out_len: usize = 0 };

fn askOnMain(ctx: *anyopaque) void {
    const a: *Ask = @ptrCast(@alignCast(ctx));
    a.status = boink_host_folder(a.id, a.op, a.text.ptr, a.text.len, &a.out, &a.out_len);
}

/// The host's answer; `text` is owned (`gpa`).
const Got = struct { status: u16, text: []u8 };

const Wait = struct { id: u32, task: sched_mod.TaskId, seq: u32, done: bool = false, status: u16 = 0, text: []u8 = &.{} };
var waits: std.ArrayList(Wait) = .empty;
var serial: u32 = 0;

fn askHost(i: *tasks.Info, op: u32, text: []const u8) Got {
    serial += 1;
    var a: Ask = .{ .id = serial, .op = op, .text = text };
    // AppKit runs on the main stack, not the task's fiber.
    tasks.sched.callOnMain(&askOnMain, &a);
    if (a.status != 0) {
        const out: []const u8 = if (a.out) |p| p[0..a.out_len] else "";
        return .{ .status = @intCast(@min(a.status, std.math.maxInt(u16))), .text = gpa.dupe(u8, out) catch oom() };
    }
    // The host answers in a later turn, so the wait is in place before its answer.
    const seq = tasks.sched.beginWait() orelse return .{ .status = 2, .text = &.{} };
    const id = a.id;
    waits.append(gpa, .{ .id = id, .task = i.id, .seq = seq }) catch oom();
    const ok = tasks.sched.endWait();
    const n = for (waits.items, 0..) |w, k| {
        if (w.id == id) break k;
    } else tasks.guard.fatal("folders: a wait without its entry");
    const w = waits.swapRemove(n);
    if (ok and w.done) return .{ .status = w.status, .text = w.text };
    gpa.free(w.text);
    return .{ .status = 2, .text = &.{} };
}

const Done = struct { id: u32, status: u16, text: []const u8 };

fn doDone(ctx: *anyopaque) void {
    const d: *Done = @ptrCast(@alignCast(ctx));
    for (waits.items) |*w| if (w.id == d.id and !w.done) {
        w.done = true;
        w.status = d.status;
        w.text = gpa.dupe(u8, d.text) catch oom();
        tasks.sched.wakeIf(w.task, w.seq);
        return;
    };
}

/// `boink_engine_folder_done`: an entry of the main thread, then the tasks run. An answer
/// for a task that was canceled, or a second answer, is dropped.
pub fn hostDone(id: u32, status: u16, text: []const u8) void {
    var d: Done = .{ .id = id, .status = status, .text = text };
    engine.A.external("boink_engine_folder_done", &doDone, &d);
}

/// Kind 190.
fn pick(i: *tasks.Info) Answer {
    if (TRACE) {
        record("pick-folder", .{});
        const staged = spec_host.take("pick-folder") orelse return answer(7, 0, "");
        if (staged.status != 200) return answer(staged.status, 0, staged.text);
        const path = setupFolder(staged.text) orelse return answer(6, 0, "no such folder in the spec's setup");
        defer gpa.free(path);
        return newHandle(i, path, .folder, "");
    }
    const got = askHost(i, 190, "");
    defer gpa.free(got.text);
    if (got.status != 200) return answer(got.status, 0, got.text);
    return newHandle(i, got.text, .folder, "");
}

/// Kind 195: the token of the handle `num`.
fn remember(i: *tasks.Info, num: u64) Answer {
    const f = store.find(num) orelse return answer(4, 0, "");
    if (f.bytes != null) return answer(6, 0, "a file of a spec's setup has no place to remember");
    record("remember {s}", .{f.name});
    const path = gpa.dupe(u8, f.path) catch oom();
    defer gpa.free(path);
    const got = askHost(i, 195, path);
    defer gpa.free(got.text);
    return answer(got.status, 0, got.text);
}

/// Kind 196: a new handle of what `token` stands for.
fn recall(i: *tasks.Info, token: []const u8) Answer {
    record("recall", .{});
    const got = askHost(i, 196, token);
    defer gpa.free(got.text);
    if (got.status != 200) return answer(got.status, 0, got.text);
    var parts = std.mem.splitScalar(u8, got.text, '\t');
    const moved = std.mem.eql(u8, parts.first(), "1");
    return newHandle(i, parts.rest(), .any, if (moved) "1\t" else "0\t");
}

/// Kind 197.
fn forget(i: *tasks.Info, token: []const u8) Answer {
    record("forget", .{});
    const got = askHost(i, 197, token);
    defer gpa.free(got.text);
    return answer(got.status, 0, got.text);
}

// ---------------------------------------------------------------- app files and spec folders

/// Kind 198: a file of the app with the content `body`, as a handle.
fn makeFile(i: *tasks.Info, name: []const u8, body: []const u8) Answer {
    record("make-file {s}", .{name});
    const base = appFilesDir() orelse return answer(6, 0, "no place for the app's files");
    var made = work(i, .make_file, base, name, body);
    if (made.status != 200) return made;
    defer drop(&made);
    return addHandle(made.text.asSlice(), name, false, made.num, "");
}

var app_dir_buf: [1024]u8 = undefined;
var app_dir: ?[]const u8 = null;

/// `$HOME/Library/Caches/<$BOINK_APP_NAME or boink-app>/boink-files`; a test run's own temp
/// directory.
pub fn appFilesDir() ?[]const u8 {
    if (app_dir) |d| return d;
    if (TRACE) {
        app_dir = std.fmt.bufPrint(&app_dir_buf, "{s}/boink-spec-app-{d}", .{ tempDir(), hostio.os.monoNs() }) catch null;
    } else {
        const home = getenv("HOME") orelse return null;
        const app = if (getenv("BOINK_APP_NAME")) |n| std.mem.span(n) else "boink-app";
        app_dir = std.fmt.bufPrint(&app_dir_buf, "{s}/Library/Caches/{s}/boink-files", .{ std.mem.span(home), app }) catch null;
    }
    return app_dir;
}

fn tempDir() []const u8 {
    return if (getenv("TMPDIR")) |d| std.mem.span(d) else "/tmp";
}

/// The temp directory of the setup's folders, and the folders written to it. Both live across
/// `reload`, as the disk does.
var spec_root: []const u8 = "";
var written: std.ArrayList([]const u8) = .empty;

/// Test runs: a handle of the setup folder `name` (`files` on a folder `file-button`); 0 when
/// the setup has no such folder or the store is full.
pub fn addSetupFolder(name: []const u8) u32 {
    const path = setupFolder(name) orelse return 0;
    defer gpa.free(path);
    return addPickedFolder(path, name);
}

/// A folder that a `file-button` or a drop gave by its path: its handle, 0 when refused. The
/// calls in a folder start from its real path (`hostio.folder`), as `probe` gives it for a
/// panel's pick: on macOS `/tmp` and the temp directory are links into `/private`.
pub fn addPickedFolder(path: []const u8, name: []const u8) u32 {
    // No folder call runs here (Android, iOS), and the Android library has no `realpath`.
    if (!svc_io.on) return store.addFolder(path, name);
    const linked = gpa.dupeSentinel(u8, path, 0) catch oom();
    defer gpa.free(linked);
    var buf: [4096]u8 = undefined;
    const real = realpath(linked.ptr, &buf) orelse return store.addFolder(path, name);
    return store.addFolder(std.mem.span(real), name);
}

extern "c" fn realpath(path: [*:0]const u8, out: [*]u8) ?[*:0]u8;

/// Test runs: the path of the setup folder `name`, written at its first use; owned (`gpa`).
fn setupFolder(name: []const u8) ?[]u8 {
    var found = false;
    for (spec_host.folder_files.items) |f| found = found or std.mem.eql(u8, f.folder, name);
    if (!found) return null;
    if (spec_root.len == 0) spec_root = std.fmt.allocPrint(gpa, "{s}/boink-spec-folders-{d}", .{ tempDir(), hostio.os.monoNs() }) catch oom();
    const dir = std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ spec_root, name }, 0) catch oom();
    defer gpa.free(dir);
    const is_written = for (written.items) |w| {
        if (std.mem.eql(u8, w, name)) break true;
    } else false;
    if (!is_written) {
        if (hostio.pool.mkdirAll(dir) != null) return null;
        for (spec_host.folder_files.items, 0..) |f, n| {
            if (!std.mem.eql(u8, f.folder, name) or f.path.len == 0) continue;
            const path = std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ dir, f.path }, 0) catch oom();
            defer gpa.free(path);
            const parent = gpa.dupeSentinel(u8, std.fs.path.dirname(path).?, 0) catch oom();
            defer gpa.free(parent);
            if (hostio.pool.mkdirAll(parent) != null) return null;
            if (hostio.pool.writeAtomic(path, n, f.text, "", null) != .ok) return null;
        }
        written.append(gpa, gpa.dupe(u8, name) catch oom()) catch oom();
    }
    return gpa.dupe(u8, dir) catch oom();
}
