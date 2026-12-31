//! `boink lsp`: the language server of `.boink` templates (docs/TEMPLATES_DESIGN.md
//! 12.2), the Language Server Protocol over stdio.
//!
//!   boink lsp [--in-process] [--debounce=<ms>] [--check-timeout=<ms>]
//!
//! What it gives:
//!   - diagnostics as you type: boink's passes on the open buffer (the messages of
//!     section 7, from `Diag.items`), debounced, no roc run; and each use of a
//!     sibling component checked against its `Props`;
//!   - across files: an edit of a component (`Counter.boink`) diagnoses again, with
//!     the same debounce, the open templates that use it (each document keeps the
//!     components its last parse used, `scope.componentsUsed`); its save checks the
//!     whole app directory, users included;
//!   - diagnostics on save: `boink check` of the app directory in a child process
//!     with a time limit, roc's report mapped to the `.boink` lines (5.9), published
//!     for each file it names; typing never waits for it;
//!   - a file that a plugin claims (PL1b: `Post.md` in an app directory with a
//!     `Build.roc`): as you type, `boink emit --app= --stdin --no-build` on the
//!     buffer in a child process (the stored runner, as `boink build` keys it), its
//!     messages at the claimed file's lines through the plugin's map; on save, the
//!     `boink check` above, roc's report mapped to the claimed file. A runner that is
//!     not stored yet gives one Information diagnostic ("building the plugin
//!     runner"), and one build runs in the background; the file's diagnostics come
//!     when it ends. Typing never waits for a plugin;
//!   - completion (model and item fields after a dot, names in scope, block and
//!     directive names, components and their props), go to definition, and hover
//!     (the type P3 knows; the read or write set from `boink explain`) (lsp_analyze.zig).
//!
//! Text sync is incremental (`TextDocumentSyncKind.Incremental`): the server
//! applies each range edit to its copy. The questions about a template run in
//! a child process, `boink lsp --worker`, with a time and a memory limit: a parser
//! that crashes or loops on a half-typed buffer costs a diagnostic, not the
//! server. (The loop that first showed the need, a bare `<` in P2, is fixed in
//! boink 0.10; the guard stays because boink's passes change often and a panic in
//! ReleaseSafe ends the process; it costs about 1 to 10 ms a question.)
//! `--in-process` answers them in the server itself (lsp_analyze.zig is pure, so
//! either works).
//!
//! What the editor sends is validated, never asserted: a message it cannot
//! frame ends the server, one it can frame but not read is skipped (as roux's
//! `roux lsp`, whose framing and positions this follows).

const std = @import("std");
const app_pathm = @import("app_path.zig");
const builtin = @import("builtin");
const Io = std.Io;
const limitm = @import("limit.zig");
const Allocator = std.mem.Allocator;
const analyze = @import("lsp_analyze.zig");
const srcmap = @import("srcmap.zig");
const foldersm = @import("folders.zig");

const message_bytes_max = 64 << 20;
const header_lines_max = 8;

pub const Config = struct {
    /// The boink that `check` runs (this executable when it is boink).
    boink: []const u8,
    /// `--roc=` for `boink check`; null: boink's own default ($ROC, else roc).
    roc: ?[]const u8 = null,
    /// This executable, for `--worker`.
    self_exe: []const u8,
    in_process: bool = false,
    debounce_ms: i64 = 150,
    worker_timeout_ms: i64 = 3000,
    check_timeout_ms: i64 = 180_000,
    /// Tests: wait for the reader at the end (the real server exits the process).
    await_reader: bool = false,
    /// boink's environment, for the children that run plugins (null: inherit).
    env: ?*const std.process.Environ.Map = null,
    /// $BOINK_LSP_TRACE: a log line for each message and each worker run.
    trace: bool = false,
};

/// `boink lsp ...`: serve on stdio until `exit`, or run one worker job.
pub fn main(io: Io, env: *std.process.Environ.Map, args: []const [:0]const u8) !u8 {
    const gpa = std.heap.smp_allocator;
    for (args) |x| if (std.mem.eql(u8, x, "--worker")) return worker(gpa, io);
    const self_exe = try std.process.executablePathAlloc(io, gpa);
    var cfg: Config = .{ .boink = env.get("BOINK") orelse self_exe, .self_exe = self_exe, .roc = env.get("ROC"), .trace = env.get("BOINK_LSP_TRACE") != null, .env = env };
    for (args) |x| {
        if (std.mem.eql(u8, x, "--in-process")) cfg.in_process = true;
        if (std.mem.startsWith(u8, x, "--debounce=")) cfg.debounce_ms = std.fmt.parseInt(i64, x[11..], 10) catch cfg.debounce_ms;
        if (std.mem.startsWith(u8, x, "--check-timeout=")) cfg.check_timeout_ms = std.fmt.parseInt(i64, x[16..], 10) catch cfg.check_timeout_ms;
    }
    var in_buf: [64 << 10]u8 = undefined;
    var out_buf: [64 << 10]u8 = undefined;
    var log_buf: [4 << 10]u8 = undefined;
    var in = Io.File.stdin().readerStreaming(io, &in_buf);
    var out = Io.File.stdout().writerStreaming(io, &out_buf);
    var log = Io.File.stderr().writerStreaming(io, &log_buf);
    const code = serve(gpa, io, cfg, &in.interface, &out.interface, &log.interface) catch |e| blk: {
        note(&log.interface, "stopped: {s}", .{@errorName(e)});
        break :blk 1;
    };
    // The reader may still wait on stdin: end the process, not the thread.
    limitm.end(io);
    std.process.exit(code);
}

// ---- the worker: one question in, one answer out ----

/// `boink lsp --worker`: a `Request` as JSON on stdin, its answer on stdout.
fn worker(gpa: Allocator, io: Io) !u8 {
    if (builtin.os.tag == .linux) {
        // A runaway parser stops here, not at the machine's memory.
        const lim: std.posix.rlimit = .{ .cur = 2 << 30, .max = 2 << 30 };
        std.posix.setrlimit(.AS, lim) catch {};
    }
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var in_buf: [64 << 10]u8 = undefined;
    var in = Io.File.stdin().readerStreaming(io, &in_buf);
    const body = try in.interface.allocRemaining(a, .limited(message_bytes_max));
    const req = std.json.parseFromSliceLeaky(analyze.Request, a, body, .{ .ignore_unknown_fields = true }) catch return 2;
    const json = try analyze.answer(a, io, req);
    try Io.File.stdout().writeStreamingAll(io, json);
    return 0;
}

// ---- a child process with a time limit ----

/// `stdout`: stdout, then stderr; `stderr`: stderr only.
const Ran = struct { stdout: []u8, stderr: []u8 = "", term: ?std.process.Child.Term, timed_out: bool };

/// Run `argv` (in `cwd`, with `env` when it is not null), give it `input` on stdin, and
/// read its stdout until it ends or `timeout_ms` pass. Then it is killed, with its children.
fn runChild(a: Allocator, io: Io, argv: []const []const u8, cwd: ?[]const u8, input: ?[]const u8, timeout_ms: i64) !Ran {
    return runChildEnv(a, io, argv, cwd, input, timeout_ms, null);
}

fn runChildEnv(a: Allocator, io: Io, argv: []const []const u8, cwd: ?[]const u8, input: ?[]const u8, timeout_ms: i64, env: ?*const std.process.Environ.Map) !Ran {
    var child = try limitm.spawn(io, .{ .name = "boink" }, .{
        .argv = argv,
        .environ_map = env,
        .cwd = if (cwd) |c| .{ .path = c } else .inherit,
        .stdin = if (input != null) .pipe else .ignore,
        .stdout = .pipe,
        .stderr = .pipe,
    });
    if (input) |bytes| {
        child.stdin.?.writeStreamingAll(io, bytes) catch {};
        child.stdin.?.close(io);
        child.stdin = null;
    }
    const deadline: Io.Timeout = (Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(timeout_ms), .clock = .awake } }).toDeadline(io);
    var mr_buf: Io.File.MultiReader.Buffer(2) = undefined;
    var mr: Io.File.MultiReader = undefined;
    mr.init(a, io, mr_buf.toStreams(), &.{ child.stdout.?, child.stderr.? });
    // The kill first: on Windows `deinit` waits for the reads of a live program (after the time limit).
    defer {
        limitm.kill(io, &child);
        mr.deinit();
    }
    var timed_out = false;
    while (mr.fill(4096, deadline)) |_| {
        if (mr.reader(0).buffered().len > message_bytes_max) break;
    } else |e| switch (e) {
        error.EndOfStream => {},
        error.Timeout => timed_out = true,
        else => return e,
    }
    if (timed_out) return .{ .stdout = "", .term = null, .timed_out = true };
    const term = limitm.wait(io, &child) catch null;
    const stdout = try mr.toOwnedSlice(0);
    const stderr = try mr.toOwnedSlice(1);
    // `boink check` prints roc's report on both streams.
    return .{ .stdout = try std.mem.concat(a, u8, &.{ stdout, stderr }), .stderr = stderr, .term = term, .timed_out = false };
}

// ---- the server ----

const Event = union(enum) {
    message: []u8, // owned by the server's gpa
    checked: Checked,
    claimed: ClaimedRun,
    eof,
};

/// The end of a run of `boink emit --app=` on a claimed document's text (`seq`: the run's
/// number; a result older than the document's last run is not shown). `build`: the run
/// may build the plugin runner. `code`: boink's exit status; 255: no status (a time
/// limit, or it did not start). `text`: the document's text that the run read; `out`: the
/// plugin's text and map (`boink emit --parts`; empty unless `code` is 0). All owned by the
/// server's gpa.
const ClaimedRun = struct { uri: []u8, app: []u8, seq: u64, build: bool, code: u8, report: []u8, text: []u8, out: []u8 };

const Checked = struct { app_dir: []u8, report: []u8, status: []u8 };

const Inbox = struct {
    gpa: Allocator,
    mutex: Io.Mutex = .init,
    cond: Io.Condition = .init,
    items: std.ArrayList(Event) = .empty,

    fn put(ib: *Inbox, io: Io, ev: Event) void {
        ib.mutex.lockUncancelable(io);
        defer ib.mutex.unlock(io);
        ib.items.append(ib.gpa, ev) catch {};
        ib.cond.signal(io);
    }

    /// The events so far; waits for one, at most `wait_ns` (null: no limit).
    fn take(ib: *Inbox, io: Io, a: Allocator, wait_ns: ?i96) ![]Event {
        ib.mutex.lockUncancelable(io);
        defer ib.mutex.unlock(io);
        if (ib.items.items.len == 0) {
            if (wait_ns) |ns| {
                if (ns > 0) ib.cond.waitTimeout(io, &ib.mutex, .{ .duration = .{ .raw = .fromNanoseconds(ns), .clock = .awake } }) catch {};
            } else ib.cond.waitUncancelable(io, &ib.mutex);
        }
        const out = try a.dupe(Event, ib.items.items);
        ib.items.clearRetainingCapacity();
        return out;
    }
};

var trace_reader = false;

fn readLoop(io: Io, gpa: Allocator, input: *Io.Reader, inbox: *Inbox, log: *Io.Writer) void {
    while (true) {
        const body = readMessage(gpa, input, log) catch null orelse break;
        inbox.put(io, .{ .message = body });
        if (trace_reader) note(log, "read {d} bytes at {d} ms", .{ body.len, @divTrunc(Io.Clock.awake.now(io).toNanoseconds(), std.time.ns_per_ms) });
    }
    inbox.put(io, .eof);
}

/// A message's body, or null when the editor's end of the pipe closed.
fn readMessage(gpa: Allocator, input: *Io.Reader, log: *Io.Writer) !?[]u8 {
    for (0..5) |_| {
        const length = readHeaders(input) catch |e| switch (e) {
            error.EndOfStream => return null,
            else => return e,
        };
        if (length <= message_bytes_max) {
            const body = try gpa.alloc(u8, length);
            input.readSliceAll(body) catch {
                gpa.free(body);
                return null;
            };
            return body;
        }
        note(log, "a message of {d} bytes, skipped", .{length});
        input.discardAll(length) catch return null;
    }
    return error.HeaderInvalid;
}

fn readHeaders(input: *Io.Reader) !usize {
    var length: ?usize = null;
    for (0..header_lines_max) |_| {
        const line = std.mem.trimEnd(u8, try input.takeDelimiterInclusive('\n'), "\r\n");
        if (line.len == 0) return length orelse error.HeaderInvalid;
        const name = "content-length:";
        if (line.len > name.len and std.ascii.startsWithIgnoreCase(line, name))
            length = std.fmt.parseInt(usize, std.mem.trim(u8, line[name.len..], " \t"), 10) catch return error.HeaderInvalid;
    }
    return error.HeaderInvalid;
}

fn note(log: *Io.Writer, comptime fmt: []const u8, args: anytype) void {
    log.print("boink lsp: " ++ fmt ++ "\n", args) catch {};
    log.flush() catch {};
}

/// The plugin's output for a claimed document's text: the text, the `.boink` text made from
/// it, and the map of the `.boink` text to the text (srcmap.zig), all owned by the gpa.
const Last = struct {
    text: []u8,
    boink: []u8,
    map: []u8,
    /// The module of the file: its name, or the one of its path in a folder of the plugin.
    module: []u8,

    fn free(l: Last, gpa: Allocator) void {
        gpa.free(l.module);
        gpa.free(l.text);
        gpa.free(l.boink);
        gpa.free(l.map);
    }
};

const Document = struct {
    uri: []u8,
    path: []u8,
    text: []u8,
    /// The last text whose markup parsed (completion while the buffer is broken).
    good: ?[]u8 = null,
    /// When the diagnostics are due (debounce), on the awake clock; null: done.
    due: ?i96 = null,
    /// The typing diagnostics, a JSON array.
    typing: []u8,
    /// The components (sibling modules) its last text that parsed uses.
    uses: [][]u8 = &.{},
    /// PL1b: a file a plugin may claim (not `.boink` or `.roc`, beside a `Build.roc` and an
    /// app file, or below them): the app file. Its typing diagnostics are boink's, through the plugin.
    app: ?[]u8 = null,
    /// The number of its last plugin run; the state of its runs (one at a time: an edit
    /// during a run gives one more run after it).
    seq: u64 = 0,
    run: enum { idle, running, again } = .idle,
    /// PL1c: the last run that gave a module: the text it read, and the plugin's `.boink`
    /// text and map (`boink emit --parts`); hover and definition ask with them.
    last: ?Last = null,

    fn setLast(d: *Document, gpa: Allocator, l: ?Last) void {
        if (d.last) |x| x.free(gpa);
        d.last = l;
    }

    fn freeUses(d: *Document, gpa: Allocator) void {
        for (d.uses) |u| gpa.free(u);
        gpa.free(d.uses);
        d.uses = &.{};
    }

    fn usesModule(d: *const Document, name: []const u8) bool {
        for (d.uses) |u| if (std.mem.eql(u8, u, name)) return true;
        return false;
    }
};

const Server = struct {
    gpa: Allocator,
    io: Io,
    cfg: Config,
    output: *Io.Writer,
    log: *Io.Writer,
    docs: std.ArrayList(Document) = .empty,
    /// The check diagnostics of each file (URI -> JSON array), from the last
    /// check of its app directory.
    checked: std.StringHashMapUnmanaged([]u8) = .empty,
    /// URIs each app directory's last check published.
    check_uris: std.StringHashMapUnmanaged([][]u8) = .empty,
    /// The app directories with a check running, and those saved again meanwhile.
    running: std.StringHashMapUnmanaged(bool) = .empty,
    checks: std.ArrayList(Io.Future(void)) = .empty,
    /// PL1b: the plugin runs not ended yet, and the app directories whose runner is building,
    /// or whose last build (its report) did not give a runner.
    claimed_runs: u32 = 0,
    runners: std.StringHashMapUnmanaged(RunnerState) = .empty,
    inbox: *Inbox,
    shutdown: bool = false,

    fn deinit(s: *Server) void {
        for (s.docs.items) |*d| {
            s.gpa.free(d.uri);
            s.gpa.free(d.path);
            s.gpa.free(d.text);
            s.gpa.free(d.typing);
            if (d.good) |g| s.gpa.free(g);
            if (d.app) |x| s.gpa.free(x);
            d.setLast(s.gpa, null);
            d.freeUses(s.gpa);
        }
        s.docs.deinit(s.gpa);
        var rn = s.runners.iterator();
        while (rn.next()) |e| {
            s.gpa.free(e.key_ptr.*);
            switch (e.value_ptr.*) {
                .building => {},
                .tried => |r| s.gpa.free(r),
            }
        }
        s.runners.deinit(s.gpa);
        var it = s.checked.iterator();
        while (it.next()) |e| {
            s.gpa.free(e.key_ptr.*);
            s.gpa.free(e.value_ptr.*);
        }
        s.checked.deinit(s.gpa);
        var cu = s.check_uris.iterator();
        while (cu.next()) |e| {
            for (e.value_ptr.*) |u| s.gpa.free(u);
            s.gpa.free(e.value_ptr.*);
            s.gpa.free(e.key_ptr.*);
        }
        s.check_uris.deinit(s.gpa);
        var ru = s.running.iterator();
        while (ru.next()) |e| s.gpa.free(e.key_ptr.*);
        s.running.deinit(s.gpa);
        s.checks.deinit(s.gpa);
    }

    fn now(s: *const Server) i96 {
        return Io.Clock.awake.now(s.io).toNanoseconds();
    }

    fn find(s: *const Server, uri: []const u8) ?*Document {
        for (s.docs.items) |*d| if (std.mem.eql(u8, d.uri, uri)) return d;
        return null;
    }

    // -- output --

    fn send(s: *Server, json: []const u8) void {
        s.output.print("Content-Length: {d}\r\n\r\n", .{json.len}) catch |e| return note(s.log, "write: {s}", .{@errorName(e)});
        s.output.writeAll(json) catch |e| return note(s.log, "write: {s}", .{@errorName(e)});
        s.output.flush() catch |e| return note(s.log, "write: {s}", .{@errorName(e)});
        if (s.cfg.trace) note(s.log, "-> {d} bytes at {d} ms", .{ json.len, @divTrunc(s.now(), std.time.ns_per_ms) });
    }

    fn respondRaw(s: *Server, a: Allocator, id: std.json.Value, result_json: []const u8) void {
        const idj = std.json.Stringify.valueAlloc(a, id, .{}) catch return;
        s.send(std.fmt.allocPrint(a, "{{\"jsonrpc\":\"2.0\",\"id\":{s},\"result\":{s}}}", .{ idj, result_json }) catch return);
    }

    fn respond(s: *Server, a: Allocator, id: std.json.Value, result: anytype) void {
        const r = std.json.Stringify.valueAlloc(a, result, .{ .emit_null_optional_fields = false }) catch return;
        s.respondRaw(a, id, r);
    }

    fn refuse(s: *Server, a: Allocator, id: std.json.Value, code: i32, text: []const u8) void {
        const idj = std.json.Stringify.valueAlloc(a, id, .{}) catch return;
        const tj = std.json.Stringify.valueAlloc(a, text, .{}) catch return;
        s.send(std.fmt.allocPrint(a, "{{\"jsonrpc\":\"2.0\",\"id\":{s},\"error\":{{\"code\":{d},\"message\":{s}}}}}", .{ idj, code, tj }) catch return);
    }

    /// The diagnostics of `uri`: typing and check, both JSON arrays.
    fn publish(s: *Server, a: Allocator, uri: []const u8) void {
        const typing: []const u8 = if (s.find(uri)) |d| d.typing else "[]";
        const checked: []const u8 = s.checked.get(uri) orelse "[]";
        const t_in = std.mem.trim(u8, typing[1 .. typing.len - 1], " ");
        const c_in = std.mem.trim(u8, checked[1 .. checked.len - 1], " ");
        const sep: []const u8 = if (t_in.len > 0 and c_in.len > 0) "," else "";
        const uj = std.json.Stringify.valueAlloc(a, uri, .{}) catch return;
        s.send(std.fmt.allocPrint(a, "{{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/publishDiagnostics\",\"params\":{{\"uri\":{s},\"diagnostics\":[{s}{s}{s}]}}}}", .{ uj, t_in, sep, c_in }) catch return);
    }

    // -- questions about a template --

    /// The answer of lsp_analyze for `req`, from the worker (or in-process);
    /// null when the worker crashed or ran out of time.
    fn ask(s: *Server, a: Allocator, req: analyze.Request) ?[]const u8 {
        if (s.cfg.in_process) return analyze.answer(a, s.io, req) catch null;
        const json = std.json.Stringify.valueAlloc(a, req, .{}) catch return null;
        const t0 = s.now();
        defer if (s.cfg.trace) note(s.log, "worker {s}: {d} ms", .{ req.op, @divTrunc(s.now() - t0, std.time.ns_per_ms) });
        const ran = runChild(a, s.io, &.{ s.cfg.self_exe, "lsp", "--worker" }, null, json, s.cfg.worker_timeout_ms) catch |e| {
            note(s.log, "worker: {s}", .{@errorName(e)});
            return null;
        };
        if (ran.timed_out) {
            note(s.log, "worker: no answer in {d} ms for {s} of {s}", .{ s.cfg.worker_timeout_ms, req.op, req.path });
            return null;
        }
        const ok = if (ran.term) |t| t == .exited and t.exited == 0 else false;
        if (!ok) {
            note(s.log, "worker: failed on {s} of {s}", .{ req.op, req.path });
            return null;
        }
        return ran.stdout;
    }

    fn openDocs(s: *const Server, a: Allocator) []const analyze.Doc {
        const out = a.alloc(analyze.Doc, s.docs.items.len) catch return &.{};
        for (s.docs.items, out) |d, *o| o.* = .{ .path = d.path, .text = d.text };
        return out;
    }

    /// The open `.boink` buffers beside `d` (its components' text wins over their files).
    fn siblingDocs(s: *const Server, a: Allocator, d: *const Document) []const analyze.Doc {
        var out: std.ArrayList(analyze.Doc) = .empty;
        const dir = std.fs.path.dirname(d.app orelse d.path) orelse ".";
        for (s.docs.items) |o| {
            if (o.path.ptr == d.path.ptr or !std.mem.endsWith(u8, o.path, ".boink")) continue;
            if (!std.mem.eql(u8, std.fs.path.dirname(o.path) orelse ".", dir)) continue;
            out.append(a, .{ .path = o.path, .text = o.text }) catch return out.items;
        }
        return out.items;
    }

    /// `path` (a component, say) changed: the open templates beside it that use it
    /// get their diagnostics at `due` (or sooner, if theirs were due before).
    fn dueUsers(s: *Server, path: []const u8, due: i96) void {
        if (!std.mem.endsWith(u8, path, ".boink")) return;
        const name = std.fs.path.stem(path);
        const dir = std.fs.path.dirname(path) orelse ".";
        for (s.docs.items) |*u| {
            if (std.mem.eql(u8, u.path, path) or !u.usesModule(name)) continue;
            if (!std.mem.eql(u8, std.fs.path.dirname(u.path) orelse ".", dir)) continue;
            u.due = if (u.due) |x| @min(x, due) else due;
        }
    }

    fn diagnoseDoc(s: *Server, a: Allocator, d: *Document) void {
        d.due = null;
        if (d.app != null) return s.startClaimed(d, false);
        const answer = s.ask(a, .{ .op = "diagnose", .path = d.path, .text = d.text, .open = s.siblingDocs(a, d) });
        var typing: []const u8 = "[]";
        if (answer) |json| {
            const Diagnosed = struct { parsed: bool, diagnostics: std.json.Value, uses: []const []const u8 = &.{} };
            if (std.json.parseFromSliceLeaky(Diagnosed, a, json, .{ .ignore_unknown_fields = true })) |r| {
                typing = std.json.Stringify.valueAlloc(a, r.diagnostics, .{}) catch "[]";
                if (r.parsed) {
                    if (d.good) |g| s.gpa.free(g);
                    d.good = s.gpa.dupe(u8, d.text) catch null;
                    // The map of users: what this text uses (a broken text keeps the last).
                    d.freeUses(s.gpa);
                    d.uses = dupeAll(s.gpa, r.uses) catch &.{};
                }
            } else |_| {}
        } else {
            typing = std.json.Stringify.valueAlloc(a, &[_]analyze.Diagnostic{.{
                .range = .{ .start = .{ .line = 0, .character = 0 }, .end = .{ .line = 0, .character = 0 } },
                .severity = 1,
                .code = "BOINK",
                .message = "boink stopped on this text (a crash, or past its time limit): a boink bug. The server is still running; `boink emit` on the file shows the same.",
            }}, .{}) catch "[]";
        }
        s.gpa.free(d.typing);
        d.typing = s.gpa.dupe(u8, typing) catch return;
        s.publish(a, d.uri);
    }

    /// Diagnostics of the documents whose debounce has passed; the time until
    /// the next one is due.
    fn runDue(s: *Server, a: Allocator) ?i96 {
        const t = s.now();
        var next: ?i96 = null;
        for (s.docs.items) |*d| {
            const due = d.due orelse continue;
            if (due <= t) {
                s.diagnoseDoc(a, d);
            } else next = if (next) |n| @min(n, due - t) else due - t;
        }
        return next;
    }

    // -- messages --

    const Message = struct {
        id: ?std.json.Value = null,
        method: ?[]const u8 = null,
        params: std.json.Value = .null,
    };

    /// One message; the exit status when it is `exit`.
    fn handle(s: *Server, a: Allocator, body: []const u8) ?u8 {
        const opts: std.json.ParseOptions = .{ .ignore_unknown_fields = true };
        const m = std.json.parseFromSliceLeaky(Message, a, body, opts) catch {
            note(s.log, "a message that is not JSON-RPC, skipped", .{});
            return null;
        };
        const method = m.method orelse return null; // a response: the server asks nothing
        if (s.cfg.trace) note(s.log, "<- {s} at {d} ms", .{ method, @divTrunc(s.now(), std.time.ns_per_ms) });
        const id = m.id;
        if (std.mem.eql(u8, method, "initialize")) {
            s.initialize(a, m.params);
            if (id) |i| s.respond(a, i, initialize_result);
        } else if (std.mem.eql(u8, method, "initialized")) {} else if (std.mem.eql(u8, method, "shutdown")) {
            s.shutdown = true;
            if (id) |i| s.respondRaw(a, i, "null");
        } else if (std.mem.eql(u8, method, "exit")) {
            return if (s.shutdown) 0 else 1;
        } else if (std.mem.eql(u8, method, "textDocument/didOpen")) {
            s.didOpen(a, m.params) catch note(s.log, "didOpen unreadable, skipped", .{});
        } else if (std.mem.eql(u8, method, "textDocument/didChange")) {
            s.didChange(a, m.params) catch note(s.log, "didChange unreadable, skipped", .{});
        } else if (std.mem.eql(u8, method, "textDocument/didSave")) {
            s.didSave(a, m.params) catch note(s.log, "didSave unreadable, skipped", .{});
        } else if (std.mem.eql(u8, method, "textDocument/didClose")) {
            s.didClose(a, m.params) catch note(s.log, "didClose unreadable, skipped", .{});
        } else if (std.mem.eql(u8, method, "workspace/didChangeWatchedFiles")) {
            s.didChangeWatchedFiles(a, m.params) catch note(s.log, "didChangeWatchedFiles unreadable, skipped", .{});
        } else if (std.mem.eql(u8, method, "textDocument/completion")) {
            const i = id orelse return null;
            s.respondRaw(a, i, s.question(a, "complete", m.params) orelse "[]");
        } else if (std.mem.eql(u8, method, "textDocument/hover")) {
            const i = id orelse return null;
            s.respondRaw(a, i, s.question(a, "hover", m.params) orelse "null");
        } else if (std.mem.eql(u8, method, "textDocument/definition")) {
            const i = id orelse return null;
            s.respondRaw(a, i, s.definition(a, m.params) orelse "[]");
        } else if (id) |i| {
            s.refuse(a, i, -32601, "method not found");
        }
        return null;
    }

    const initialize_result = .{
        .capabilities = .{
            .positionEncoding = "utf-16",
            // Incremental: the editor sends the edited ranges, the server applies them.
            .textDocumentSync = .{ .openClose = true, .change = 2, .save = .{ .includeText = false } },
            // A hole, a field's dot, a tag, a block tag: where a list helps before a word.
            .completionProvider = .{ .triggerCharacters = [_][]const u8{ "{", ".", "<", "#", ":", "/", "@" } },
            .definitionProvider = true,
            .hoverProvider = true,
        },
        .serverInfo = .{ .name = "boink lsp" },
    };

    fn initialize(s: *Server, a: Allocator, params: std.json.Value) void {
        const Init = struct {
            initializationOptions: ?struct {
                roc: ?[]const u8 = null,
                boink: ?[]const u8 = null,
                debounceMs: ?i64 = null,
                checkTimeoutMs: ?i64 = null,
            } = null,
        };
        const p = std.json.parseFromValueLeaky(Init, a, params, .{ .ignore_unknown_fields = true }) catch return;
        const o = p.initializationOptions orelse return;
        if (o.roc) |r| s.cfg.roc = s.gpa.dupe(u8, r) catch s.cfg.roc;
        if (o.boink) |r| s.cfg.boink = s.gpa.dupe(u8, r) catch s.cfg.boink;
        if (o.debounceMs) |v| s.cfg.debounce_ms = v;
        if (o.checkTimeoutMs) |v| s.cfg.check_timeout_ms = v;
    }

    const TextDocument = struct { uri: []const u8 };
    const At = struct { textDocument: TextDocument, position: analyze.Position };

    fn didOpen(s: *Server, a: Allocator, params: std.json.Value) !void {
        const P = struct { textDocument: struct { uri: []const u8, text: []const u8 } };
        const p = try std.json.parseFromValueLeaky(P, a, params, .{ .ignore_unknown_fields = true });
        const path = try pathOf(s.gpa, p.textDocument.uri);
        if (s.find(p.textDocument.uri)) |d| {
            s.gpa.free(path);
            s.gpa.free(d.text);
            d.text = try s.gpa.dupe(u8, p.textDocument.text);
            d.due = s.now();
            s.dueUsers(d.path, s.now());
            return;
        }
        try s.docs.append(s.gpa, .{
            .uri = try s.gpa.dupe(u8, p.textDocument.uri),
            .path = path,
            .text = try s.gpa.dupe(u8, p.textDocument.text),
            .typing = try s.gpa.dupe(u8, "[]"),
            .due = s.now(),
            .app = claimedApp(s.gpa, s.io, path),
        });
        // Its buffer may differ from its file, which its users read until now.
        s.dueUsers(path, s.now());
    }

    fn didChange(s: *Server, a: Allocator, params: std.json.Value) !void {
        const Change = struct { range: ?analyze.Range = null, text: []const u8 };
        const P = struct { textDocument: TextDocument, contentChanges: []const Change };
        const p = try std.json.parseFromValueLeaky(P, a, params, .{ .ignore_unknown_fields = true });
        const d = s.find(p.textDocument.uri) orelse return error.NotOpen;
        for (p.contentChanges) |c| {
            const text = if (c.range) |r| blk: {
                const st = analyze.offsetOf(d.text, r.start);
                const en = @max(st, analyze.offsetOf(d.text, r.end));
                break :blk try std.mem.concat(s.gpa, u8, &.{ d.text[0..st], c.text, d.text[en..] });
            } else try s.gpa.dupe(u8, c.text);
            s.gpa.free(d.text);
            d.text = text;
        }
        // The check's lines were of the old text.
        if (s.checked.fetchRemove(d.uri)) |kv| {
            s.gpa.free(kv.key);
            s.gpa.free(kv.value);
        }
        d.due = s.now() + @as(i96, s.cfg.debounce_ms) * std.time.ns_per_ms;
        // A component's edit: its users again, with the same debounce.
        s.dueUsers(d.path, d.due.?);
    }

    fn didClose(s: *Server, a: Allocator, params: std.json.Value) !void {
        const P = struct { textDocument: TextDocument };
        const p = try std.json.parseFromValueLeaky(P, a, params, .{ .ignore_unknown_fields = true });
        for (s.docs.items, 0..) |d, k| if (std.mem.eql(u8, d.uri, p.textDocument.uri)) {
            var gone = s.docs.swapRemove(k);
            s.publishEmpty(a, gone.uri);
            // Its users read its file from now on.
            s.dueUsers(gone.path, s.now());
            s.gpa.free(gone.uri);
            s.gpa.free(gone.path);
            s.gpa.free(gone.text);
            s.gpa.free(gone.typing);
            if (gone.good) |g| s.gpa.free(g);
            if (gone.app) |x| s.gpa.free(x);
            gone.setLast(s.gpa, null);
            gone.freeUses(s.gpa);
            return;
        };
    }

    /// A file changed on the disk (an editor that watches `*.boink`): the open
    /// templates that use it, if it is a component and not open.
    fn didChangeWatchedFiles(s: *Server, a: Allocator, params: std.json.Value) !void {
        const P = struct { changes: []const struct { uri: []const u8 } };
        const p = try std.json.parseFromValueLeaky(P, a, params, .{ .ignore_unknown_fields = true });
        for (p.changes) |c| {
            const path = pathOf(a, c.uri) catch continue;
            s.forgetRunners();
            if (s.find(c.uri) != null) continue; // its buffer wins over the file
            s.dueUsers(path, s.now() + @as(i96, s.cfg.debounce_ms) * std.time.ns_per_ms);
        }
    }

    fn publishEmpty(s: *Server, a: Allocator, uri: []const u8) void {
        const uj = std.json.Stringify.valueAlloc(a, uri, .{}) catch return;
        s.send(std.fmt.allocPrint(a, "{{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/publishDiagnostics\",\"params\":{{\"uri\":{s},\"diagnostics\":[]}}}}", .{uj}) catch return);
    }

    /// A completion (or other point question) answered by lsp_analyze.
    fn question(s: *Server, a: Allocator, op: []const u8, params: std.json.Value) ?[]const u8 {
        const p = std.json.parseFromValueLeaky(At, a, params, .{ .ignore_unknown_fields = true }) catch return null;
        const d = s.find(p.textDocument.uri) orelse return null;
        if (d.app != null and std.mem.eql(u8, op, "hover")) return s.claimedHover(a, d, p);
        return s.ask(a, .{ .op = op, .path = d.path, .text = d.text, .good = d.good, .position = p.position, .open = s.openDocs(a) });
    }

    fn definition(s: *Server, a: Allocator, params: std.json.Value) ?[]const u8 {
        if (std.json.parseFromValueLeaky(At, a, params, .{ .ignore_unknown_fields = true })) |p| {
            if (s.find(p.textDocument.uri)) |d| if (d.app != null) return s.claimedDefinition(a, d, p);
        } else |_| return null;
        const json = s.question(a, "define", params) orelse return null;
        const locs = std.json.parseFromSliceLeaky([]const analyze.Location, a, json, .{ .ignore_unknown_fields = true }) catch return null;
        const Loc = struct { uri: []const u8, range: analyze.Range };
        const out = a.alloc(Loc, locs.len) catch return null;
        for (locs, out) |l, *o| o.* = .{ .uri = uriOf(a, l.path) catch return null, .range = l.range };
        return std.json.Stringify.valueAlloc(a, out, .{}) catch null;
    }

    // -- hover and definition in a claimed document (PL1c) --

    /// The answer of lsp_analyze to `op` on the plugin's `.boink` text of `d`'s last good run,
    /// at the position of `p` mapped through the run's map. Null when there is no run, when
    /// the line of `p` is not the line that the run read, or when no run of the map copies
    /// the position (text that the plugin wrote).
    fn claimedAsk(s: *Server, a: Allocator, d: *Document, op: []const u8, p: At, gen: []const u8) ?[]const u8 {
        const l = d.last orelse return null;
        if (!std.mem.eql(u8, lineText(d.text, p.position.line), lineText(l.text, p.position.line))) return null;
        const map = (srcmap.parse(a, l.map) catch return null) orelse return null;
        const lc = lineCol(l.text, p.position);
        const at = map.inverse(lc.line, lc.col) orelse return null;
        const pos = posOf(l.boink, at.line, at.col) orelse return null;
        return s.ask(a, .{ .op = op, .path = gen, .text = l.boink, .position = pos, .open = s.siblingDocs(a, d) });
    }

    fn claimedHover(s: *Server, a: Allocator, d: *Document, p: At) ?[]const u8 {
        const gen = generatedPath(a, d) orelse return null;
        const json = s.claimedAsk(a, d, "hover", p, gen) orelse return null;
        var h = (std.json.parseFromSliceLeaky(?analyze.Hover, a, json, .{ .ignore_unknown_fields = true }) catch return null) orelse return null;
        const l = d.last.?;
        const map = (srcmap.parse(a, l.map) catch return null) orelse return null;
        if (h.range) |r| h.range = unmapRange(map, l, r);
        return std.json.Stringify.valueAlloc(a, h, .{ .emit_null_optional_fields = false }) catch null;
    }

    fn claimedDefinition(s: *Server, a: Allocator, d: *Document, p: At) ?[]const u8 {
        const gen = generatedPath(a, d) orelse return null;
        const json = s.claimedAsk(a, d, "define", p, gen) orelse return null;
        const locs = std.json.parseFromSliceLeaky([]const analyze.Location, a, json, .{ .ignore_unknown_fields = true }) catch return null;
        const l = d.last.?;
        const map = (srcmap.parse(a, l.map) catch return null) orelse return null;
        const Loc = struct { uri: []const u8, range: analyze.Range };
        var out: std.ArrayList(Loc) = .empty;
        for (locs) |x| {
            // A place in the generated text is told at the claimed file; another file as it is.
            const here = std.mem.eql(u8, x.path, gen);
            const range = if (here) unmapRange(map, l, x.range) orelse continue else x.range;
            const uri = uriOf(a, if (here) d.path else x.path) catch return null;
            out.append(a, .{ .uri = uri, .range = range }) catch return null;
        }
        return std.json.Stringify.valueAlloc(a, out.items, .{}) catch null;
    }

    // -- the save check --

    fn didSave(s: *Server, a: Allocator, params: std.json.Value) !void {
        const P = struct { textDocument: TextDocument };
        const p = try std.json.parseFromValueLeaky(P, a, params, .{ .ignore_unknown_fields = true });
        const path = try pathOf(a, p.textDocument.uri);
        s.forgetRunners();
        // A claimed file is checked as a template is: roc's report through the plugin's map.
        const app = if (s.find(p.textDocument.uri)) |d| d.app else null;
        if (!std.mem.endsWith(u8, path, ".boink") and app == null) return;
        const dir = std.fs.path.dirname(app orelse path) orelse return;
        try s.startCheck(dir);
    }

    // -- a file a plugin claims (PL1b) --

    /// A run of the plugin on `d`'s text, in the background; one at a time for a document.
    fn startClaimed(s: *Server, d: *Document, build: bool) void {
        if (d.run != .idle) {
            d.run = .again;
            return;
        }
        d.seq += 1;
        const job: ClaimedJob = .{
            .uri = s.gpa.dupe(u8, d.uri) catch return,
            .path = s.gpa.dupe(u8, d.path) catch return,
            .app = s.gpa.dupe(u8, d.app.?) catch return,
            .text = s.gpa.dupe(u8, d.text) catch return,
            .seq = d.seq,
            .build = build,
        };
        d.run = .running;
        s.claimed_runs += 1;
        const fut = s.io.concurrent(claimedTask, .{ s.io, s.gpa, s.cfg, job, s.inbox }) catch {
            claimedTask(s.io, s.gpa, s.cfg, job, s.inbox);
            return;
        };
        s.checks.append(s.gpa, fut) catch {};
    }

    fn claimed_(s: *Server, a: Allocator, r: ClaimedRun) void {
        defer {
            s.gpa.free(r.uri);
            s.gpa.free(r.app);
            s.gpa.free(r.report);
            s.gpa.free(r.text);
            s.gpa.free(r.out);
        }
        s.claimed_runs -= 1;
        const app_dir = std.fs.path.dirname(r.app) orelse ".";
        if (r.build) {
            // The build ended: its report stands for the runner until a file changes; the
            // other documents of the app run again.
            const rep_ = s.gpa.dupe(u8, r.report) catch return;
            if (s.runners.getPtr(app_dir)) |st| {
                if (st.* == .tried) s.gpa.free(st.tried);
                st.* = .{ .tried = rep_ };
            } else s.runners.put(s.gpa, s.gpa.dupe(u8, app_dir) catch return, .{ .tried = rep_ }) catch {};
            for (s.docs.items) |*o| if (o.app) |x| if (std.mem.eql(u8, x, r.app) and !std.mem.eql(u8, o.uri, r.uri)) {
                o.due = s.now();
            };
        }
        const d = s.find(r.uri) orelse return;
        const stale = r.seq != d.seq or d.run == .again;
        d.run = .idle;
        if (stale) {
            d.due = s.now();
            return;
        }
        if (r.code == 0) s.keepLast(a, d, r);
        var typing: []const u8 = "[]";
        if (r.code == 3) {
            if (s.runners.get(app_dir)) |st| switch (st) {
                .building => typing = building_json,
                // A build ran and the runner is still not there: its report.
                .tried => |rep_| typing = claimedJson(a, rep_, 1, d.path, d.text) catch "[]",
            } else {
                s.runners.put(s.gpa, s.gpa.dupe(u8, app_dir) catch return, .building) catch return;
                typing = building_json;
                s.startClaimed(d, true);
            }
        } else if (r.code != 4) typing = claimedJson(a, r.report, r.code, d.path, d.text) catch "[]";
        s.gpa.free(d.typing);
        d.typing = s.gpa.dupe(u8, typing) catch return;
        s.publish(a, d.uri);
    }

    /// The plugin's output of a run that gave a module: `d`'s last good pair.
    fn keepLast(s: *Server, a: Allocator, d: *Document, r: ClaimedRun) void {
        const Out = struct { boink: []const u8, kind: []const u8 = "boink", map: []const u8, module: []const u8 };
        const o = std.json.parseFromSliceLeaky(Out, a, r.out, .{}) catch return;
        // Hover and definition analyze a template. The plugin gave a Roc module.
        if (!std.mem.eql(u8, o.kind, "boink")) return d.setLast(s.gpa, null);
        const text = s.gpa.dupe(u8, r.text) catch return;
        const boink = s.gpa.dupe(u8, o.boink) catch return;
        const map = s.gpa.dupe(u8, o.map) catch return;
        const module = s.gpa.dupe(u8, o.module) catch return;
        d.setLast(s.gpa, .{ .text = text, .boink = boink, .map = map, .module = module });
    }

    /// A file was saved or changed: a run that does not find the runner builds it again
    /// (the key may be new: `Build.roc`, a plugin's module, roc).
    fn forgetRunners(s: *Server) void {
        while (true) {
            var it = s.runners.iterator();
            const key = while (it.next()) |e| {
                if (e.value_ptr.* == .tried) break e.key_ptr.*;
            } else return;
            const kv = s.runners.fetchRemove(key).?;
            s.gpa.free(kv.value.tried);
            s.gpa.free(kv.key);
        }
    }

    fn startCheck(s: *Server, dir: []const u8) !void {
        if (s.running.getPtr(dir)) |again| {
            again.* = true; // saved during the check: once more after it
            return;
        }
        const key = try s.gpa.dupe(u8, dir);
        try s.running.put(s.gpa, key, false);
        const fut = s.io.concurrent(checkTask, .{ s.io, s.gpa, s.cfg, key, s.inbox }) catch {
            // No concurrency here: check now (typing waits, only in this case).
            checkTask(s.io, s.gpa, s.cfg, key, s.inbox);
            return;
        };
        try s.checks.append(s.gpa, fut);
    }

    fn checked_(s: *Server, a: Allocator, c: Checked) void {
        defer {
            s.gpa.free(c.report);
            s.gpa.free(c.status);
        }
        if (c.status.len > 0) note(s.log, "check of {s}: {s}", .{ c.app_dir, c.status });
        const diags = reportDiagnostics(a, c.report) catch &.{};
        // Group by file.
        var by: std.StringArrayHashMapUnmanaged(std.ArrayList(FileDiag)) = .empty;
        for (diags) |fd| {
            const abs = std.fs.path.resolve(a, &.{ c.app_dir, fd.file }) catch continue;
            const gop = by.getOrPut(a, abs) catch continue;
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            gop.value_ptr.append(a, fd) catch {};
        }
        if (c.status.len > 0) {
            // No full report (roc missing or dead, time limit): say so on the app file.
            const app = findApp(a, s.io, c.app_dir) orelse app_pathm.name;
            const abs = std.fs.path.resolve(a, &.{ c.app_dir, app }) catch c.app_dir;
            if (by.getOrPutValue(a, abs, .empty)) |of_app| {
                of_app.value_ptr.append(a, .{ .file = app, .line = 1, .col = 1, .len = 0, .severity = 1, .title = "BOINK CHECK", .body = c.status }) catch {};
            } else |_| {}
        }
        // Clear what the last check of this directory published.
        if (s.check_uris.fetchRemove(c.app_dir)) |kv| {
            for (kv.value) |u| {
                if (s.checked.fetchRemove(u)) |old| {
                    s.gpa.free(old.key);
                    s.gpa.free(old.value);
                }
                if (!by.contains(pathOfOrEmpty(a, u))) s.publish(a, u);
                s.gpa.free(u);
            }
            s.gpa.free(kv.value);
            s.gpa.free(kv.key);
        }
        var uris: std.ArrayList([]u8) = .empty;
        var it = by.iterator();
        while (it.next()) |e| {
            const uri = uriOf(s.gpa, e.key_ptr.*) catch continue;
            const json = diagnosticsJson(a, e.value_ptr.items, s.textOf(e.key_ptr.*), "boink check") catch continue;
            if (s.checked.fetchRemove(uri)) |old| {
                s.gpa.free(old.key);
                s.gpa.free(old.value);
            }
            s.checked.put(s.gpa, uri, s.gpa.dupe(u8, json) catch continue) catch continue;
            uris.append(s.gpa, s.gpa.dupe(u8, uri) catch continue) catch {};
            s.publish(a, uri);
        }
        s.check_uris.put(s.gpa, s.gpa.dupe(u8, c.app_dir) catch return, uris.toOwnedSlice(s.gpa) catch return) catch {};
        // Saved during the check: run it again.
        if (s.running.fetchRemove(c.app_dir)) |kv| {
            const again = kv.value;
            s.gpa.free(kv.key);
            if (again) s.startCheck(c.app_dir) catch {};
        }
        s.gpa.free(c.app_dir);
    }

    fn textOf(s: *const Server, path: []const u8) ?[]const u8 {
        for (s.docs.items) |d| if (std.mem.eql(u8, d.path, path)) return d.text;
        return null;
    }
};

fn dupeAll(gpa: Allocator, xs: []const []const u8) ![][]u8 {
    const out = try gpa.alloc([]u8, xs.len);
    var n: usize = 0;
    errdefer {
        for (out[0..n]) |x| gpa.free(x);
        gpa.free(out);
    }
    for (xs) |x| {
        out[n] = try gpa.dupe(u8, x);
        n += 1;
    }
    return out;
}

const RunnerState = union(enum) { building, tried: []u8 };

const building_json =
    \\[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"severity":3,"code":"BOINK PLUGIN","source":"boink","message":"building the plugin runner from Build.roc (once for each change of the plugins); the diagnostics of this file come when it is built"}]
;

/// The app of a file that a plugin may claim: not `.boink` or `.roc`, in a directory with a
/// `Build.roc` and an app file, or below it, where a folder of a plugin may be (`boink emit` says
/// whether it is; `www/` and `routes/` have none). Null: not such a file.
fn claimedApp(gpa: Allocator, io: Io, path: []const u8) ?[]u8 {
    const ext = std.fs.path.extension(path);
    if (ext.len < 2 or std.mem.eql(u8, ext, ".boink") or std.mem.eql(u8, ext, ".roc")) return null;
    var dir = std.fs.path.dirname(path) orelse return null;
    var buf: [4096]u8 = undefined;
    var below: []const u8 = "";
    while (true) {
        const build = std.fmt.bufPrint(&buf, "{s}/Build.roc", .{dir}) catch return null;
        if (Io.Dir.cwd().access(io, build, .{})) |_| break else |_| {}
        below = std.fs.path.basename(dir);
        if (below.len == 0 or below[0] == '.') return null;
        dir = std.fs.path.dirname(dir) orelse return null;
    }
    if (below.len > 0 and foldersm.problem(below) != null) return null;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const app = findApp(arena.allocator(), io, dir) orelse return null;
    return std.fs.path.join(gpa, &.{ dir, app }) catch null;
}

/// A run of the plugin on a claimed document (Server.startClaimed). Owned by the task.
const ClaimedJob = struct { uri: []u8, path: []u8, app: []u8, text: []u8, seq: u64, build: bool };

/// `boink emit --app=<app> --stdin [--no-build] <path>` on the document's text, its report
/// (stderr) posted to the inbox. Without `--no-build` it may build the runner: the time
/// limit of a check; else that of the worker, and each plugin request has less.
fn claimedTask(io: Io, gpa: Allocator, cfg: Config, job: ClaimedJob, inbox: *Inbox) void {
    defer gpa.free(job.path);
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var argv: std.ArrayList([]const u8) = .empty;
    argv.appendSlice(a, &.{ cfg.boink, "emit", std.fmt.allocPrint(a, "--app={s}", .{job.app}) catch "", "--stdin", "--parts" }) catch {};
    if (cfg.roc) |r| argv.append(a, std.fmt.allocPrint(a, "--roc={s}", .{r}) catch "") catch {};
    if (!job.build) argv.append(a, "--no-build") catch {};
    argv.append(a, job.path) catch {};
    const timeout = if (job.build) cfg.check_timeout_ms else cfg.worker_timeout_ms;
    var env: ?std.process.Environ.Map = if (cfg.env) |e| e.clone(a) catch null else null;
    if (env) |*e| if (!job.build) e.put("BOINK_PLUGIN_TIMEOUT_MS", std.fmt.allocPrint(a, "{d}", .{@max(100, timeout - 500)}) catch "2500") catch {};
    var code: u8 = 255;
    var report: []const u8 = "";
    var out: []const u8 = "";
    if (runChildEnv(a, io, argv.items, null, job.text, timeout, if (env) |*e| e else null)) |ran| {
        if (ran.timed_out) {
            report = std.fmt.allocPrint(a, "boink: the plugin gave no output for this text in {d} ms: stopped.", .{timeout}) catch "";
        } else {
            report = ran.stderr;
            if (ran.term) |t| if (t == .exited) {
                code = t.exited;
                if (code == 0) out = ran.stdout[0 .. ran.stdout.len - ran.stderr.len];
            };
        }
    } else |e| report = std.fmt.allocPrint(a, "boink: cannot run `{s} emit`: {s}", .{ cfg.boink, @errorName(e) }) catch "";
    inbox.put(io, .{ .claimed = .{ .uri = job.uri, .app = job.app, .seq = job.seq, .build = job.build, .code = code, .report = gpa.dupe(u8, report) catch @constCast(&[_]u8{}), .text = job.text, .out = gpa.dupe(u8, out) catch @constCast(&[_]u8{}) } });
}

/// The diagnostics of a claimed document from boink's report on it: a message at the
/// document where it is; one at another file (`Build.roc`: CONFIG, KIND, PIN) at 1:1 with
/// its place; a failure with no message (`boink: ...` lines) as one diagnostic at 1:1.
fn claimedJson(a: Allocator, report: []const u8, code: u8, path: []const u8, text: []const u8) ![]const u8 {
    var fds: std.ArrayList(FileDiag) = .empty;
    for (try reportDiagnostics(a, report)) |fd| {
        if (std.mem.eql(u8, try std.fs.path.resolve(a, &.{fd.file}), path)) {
            try fds.append(a, fd);
        } else {
            var o = fd;
            o.body = try std.fmt.allocPrint(a, "At {s}:{d}:{d}:\n{s}", .{ fd.file, fd.line, fd.col, fd.body });
            o.line = 1;
            o.col = 1;
            o.len = 0;
            try fds.append(a, o);
        }
    }
    if (fds.items.len == 0 and code != 0) {
        const t = std.mem.trim(u8, report, " \t\r\n");
        try fds.append(a, .{ .file = path, .line = 1, .col = 1, .len = 0, .severity = 1, .title = "BOINK PLUGIN", .body = if (t.len > 0) t else "boink stopped on this file with no message." });
    }
    return diagnosticsJson(a, fds.items, text, "boink");
}

/// The path that lsp_analyze reads for the plugin's text of a claimed file: the module's
/// `.boink` file beside the app, where its components are. Null before its first good run.
fn generatedPath(a: Allocator, d: *const Document) ?[]const u8 {
    const l = d.last orelse return null;
    const dir = std.fs.path.dirname(d.app orelse return null) orelse ".";
    return std.fmt.allocPrint(a, "{s}/{s}.boink", .{ dir, l.module }) catch null;
}

/// The offset where line `line` (0-based) of `text` starts; null: no such line.
fn lineBegin(text: []const u8, line: u32) ?usize {
    var at: usize = 0;
    for (0..line) |_| at = (std.mem.indexOfScalarPos(u8, text, at, '\n') orelse return null) + 1;
    return at;
}

fn lineText(text: []const u8, line: u32) []const u8 {
    const b = lineBegin(text, line) orelse return "";
    return text[b .. std.mem.indexOfScalarPos(u8, text, b, '\n') orelse text.len];
}

/// A position of the protocol as the line and byte column of srcmap.zig (both 1-based).
fn lineCol(text: []const u8, pos: analyze.Position) struct { line: u32, col: u32 } {
    const off = analyze.offsetOf(text, pos);
    const b = lineBegin(text, pos.line) orelse text.len;
    return .{ .line = pos.line + 1, .col = @intCast(off -| b + 1) };
}

fn posOf(text: []const u8, line: u32, col: u32) ?analyze.Position {
    const b = lineBegin(text, line -| 1) orelse return null;
    return analyze.positionOf(text, b + col - 1);
}

/// A range of the plugin's text as a range of the claimed text that it copies (a run of
/// `map` covers each end; the end is the column after the last byte); null otherwise.
fn unmapRange(map: srcmap.Map, l: Last, r: analyze.Range) ?analyze.Range {
    const s0 = lineCol(l.boink, r.start);
    const start = map.run(s0.line, s0.col) orelse return null;
    const e0 = lineCol(l.boink, r.end);
    const end = map.run(e0.line, @max(e0.col, 2) - 1) orelse return null;
    return .{ .start = posOf(l.text, start.line, start.col) orelse return null, .end = posOf(l.text, end.line, end.col + 1) orelse return null };
}

fn pathOfOrEmpty(a: Allocator, uri: []const u8) []const u8 {
    return pathOf(a, uri) catch "";
}

/// `boink check <app>` in the app directory, its report posted to the inbox.
fn checkTask(io: Io, gpa: Allocator, cfg: Config, app_dir: []const u8, inbox: *Inbox) void {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var status: []const u8 = "";
    var report: []const u8 = "";
    if (findApp(a, io, app_dir)) |app| {
        var argv: std.ArrayList([]const u8) = .empty;
        argv.appendSlice(a, &.{ cfg.boink, "check" }) catch {};
        if (cfg.roc) |r| argv.append(a, std.fmt.allocPrint(a, "--roc={s}", .{r}) catch "") catch {};
        argv.append(a, app) catch {};
        if (runChild(a, io, argv.items, app_dir, null, cfg.check_timeout_ms)) |ran| {
            report = ran.stdout;
            if (ran.timed_out) {
                status = std.fmt.allocPrint(a, "`boink check {s}` gave no report in {d} ms: stopped.", .{ app, cfg.check_timeout_ms }) catch "";
            } else status = checkFailure(a, ran, app) catch "";
        } else |e| {
            status = std.fmt.allocPrint(a, "cannot run `{s} check`: {s}", .{ cfg.boink, @errorName(e) }) catch "";
        }
    } else status = "no app file (app.roc, main.roc) in this directory: nothing to check.";
    inbox.put(io, .{ .checked = .{
        .app_dir = gpa.dupe(u8, app_dir) catch return,
        .report = gpa.dupe(u8, report) catch return,
        .status = gpa.dupe(u8, status) catch return,
    } });
}

/// Why the output of a `boink check` is no full report: it or roc died. "" for a full one.
fn checkFailure(a: Allocator, ran: Ran, app: []const u8) ![]const u8 {
    const code: ?u8 = if (ran.term) |t| (if (t == .exited) t.exited else null) else null;
    const has_end = std.mem.indexOf(u8, ran.stdout, "boink: roc stopped before") == null;
    if (code) |c| if (c == 0 or (c <= 2 and has_end and (try reportDiagnostics(a, ran.stdout)).len > 0)) return "";
    return std.fmt.allocPrint(a, "`boink check {s}` did not come to its end, so there can be more errors.\n{s}", .{ app, std.mem.trim(u8, ran.stderr, " \r\n") });
}

/// The app file of a directory: `app.roc`, `main.roc`, else a `.roc` file
/// whose header is `app`.
fn findApp(a: Allocator, io: Io, dir_path: []const u8) ?[]const u8 {
    var dir = Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return null;
    defer dir.close(io);
    for ([_][]const u8{ app_pathm.name, "main.roc" }) |n| {
        dir.access(io, n, .{}) catch continue;
        return n;
    }
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if (!std.mem.endsWith(u8, e.name, ".roc")) continue;
        const text = dir.readFileAlloc(io, e.name, a, .limited(1 << 20)) catch continue;
        var t = std.mem.trimStart(u8, text, " \t\r\n");
        while (std.mem.startsWith(u8, t, "#")) t = std.mem.trimStart(u8, t[(std.mem.indexOfScalar(u8, t, '\n') orelse t.len)..], " \t\r\n");
        if (std.mem.startsWith(u8, t, "app ") or std.mem.startsWith(u8, t, "app[")) return a.dupe(u8, e.name) catch null;
    }
    return null;
}

// ---- roc's report (through `boink check`) as diagnostics ----

pub const FileDiag = struct {
    file: []const u8, // as the report names it, from the app directory
    line: u32, // 1-based
    col: u32,
    len: u32,
    severity: u8,
    title: []const u8,
    body: []const u8,
};

const dash = "\u{2500}"; // ─

/// The blocks of a report: `── ✗ title ──── file:line:col`, then its text up
/// to the next header. The summary line (`── 4 errors and 0 warnings ── app.roc`)
/// has no line and column, and is not a diagnostic.
pub fn reportDiagnostics(a: Allocator, report: []const u8) ![]FileDiag {
    var out: std.ArrayList(FileDiag) = .empty;
    var lines: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, report, '\n');
    while (it.next()) |l| try lines.append(a, std.mem.trimEnd(u8, l, "\r"));
    const ls = lines.items;
    var k: usize = 0;
    while (k < ls.len) : (k += 1) {
        const h = parseHeader(ls[k]) orelse continue;
        var j = k + 1;
        while (j < ls.len and !std.mem.startsWith(u8, ls[j], dash ++ dash ++ " ")) j += 1;
        var b0 = k + 1;
        var b1 = j;
        while (b0 < b1 and std.mem.trim(u8, ls[b0], " \t").len == 0) b0 += 1;
        while (b1 > b0 and std.mem.trim(u8, ls[b1 - 1], " \t").len == 0) b1 -= 1;
        const body = try std.mem.join(a, "\n", ls[b0..b1]);
        var carets: u32 = 1;
        for (ls[b0..b1]) |l| {
            const t = std.mem.trim(u8, l, " \t");
            if (t.len > 0 and std.mem.count(u8, t, "^") == t.len) {
                carets = @intCast(t.len);
                break;
            }
        }
        try out.append(a, .{ .file = h.file, .line = h.line, .col = h.col, .len = carets, .severity = h.severity, .title = h.title, .body = body });
        k = j - 1;
    }
    return out.items;
}

const Header = struct { file: []const u8, line: u32, col: u32, title: []const u8, severity: u8 };

fn parseHeader(line: []const u8) ?Header {
    if (!std.mem.startsWith(u8, line, dash ++ dash ++ " ")) return null;
    const t = std.mem.trimEnd(u8, line, " ");
    const sp = std.mem.lastIndexOfScalar(u8, t, ' ') orelse return null;
    const loc = t[sp + 1 ..];
    var parts = std.mem.splitBackwardsScalar(u8, loc, ':');
    const col = std.fmt.parseInt(u32, parts.next() orelse return null, 10) catch return null;
    const ln = std.fmt.parseInt(u32, parts.next() orelse return null, 10) catch return null;
    const file = parts.rest();
    if (file.len == 0) return null;
    // `── ✗ title ────`: the mark, then the title up to the dashes.
    var rest = t[(dash ++ dash ++ " ").len..sp];
    rest = std.mem.trimEnd(u8, rest, " ");
    while (std.mem.endsWith(u8, rest, dash)) rest = rest[0 .. rest.len - dash.len];
    rest = std.mem.trim(u8, rest, " ");
    const mark_end = std.mem.indexOfScalar(u8, rest, ' ') orelse return null;
    const mark = rest[0..mark_end];
    const title = std.mem.trim(u8, rest[mark_end..], " ");
    // `✗` is an error. `●` is a boink error (an upper-case code, `MATCH WRITE`) or a Roc
    // warning (a lower-case title, `redundant pattern`).
    const boink_code = title.len > 0 and std.ascii.isUpper(title[0]);
    return .{
        .file = file,
        .line = ln,
        .col = col,
        .title = title,
        .severity = if (std.mem.eql(u8, mark, "\u{2717}") or (std.mem.eql(u8, mark, "\u{25cf}") and boink_code)) 1 else 2,
    };
}

fn diagnosticsJson(a: Allocator, fds: []const FileDiag, text: ?[]const u8, source: []const u8) ![]const u8 {
    const out = try a.alloc(analyze.Diagnostic, fds.len);
    for (fds, out) |fd, *o| {
        const line = fd.line -| 1;
        var start: analyze.Position = .{ .line = line, .character = fd.col -| 1 };
        if (text) |src| {
            // Roc's column counts bytes; the protocol counts UTF-16 units.
            const ls = analyze.offsetOf(src, .{ .line = line, .character = 0 });
            start = analyze.positionOf(src, @min(src.len, ls + (fd.col -| 1)));
        }
        o.* = .{
            .range = .{ .start = start, .end = .{ .line = start.line, .character = start.character + fd.len } },
            .severity = fd.severity,
            .code = fd.title,
            .source = source,
            .message = fd.body,
        };
    }
    return std.json.Stringify.valueAlloc(a, out, .{});
}

// ---- URIs ----

/// The path a `file://` URI names, its `%XX` escapes decoded.
pub fn pathOf(gpa: Allocator, uri: []const u8) ![]u8 {
    const scheme = "file://";
    if (!std.mem.startsWith(u8, uri, scheme)) return error.Invalid;
    const enc = uri[scheme.len..];
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var i: usize = 0;
    while (i < enc.len) {
        if (enc[i] == '%' and i + 2 < enc.len + 1 and i + 3 <= enc.len) {
            try out.append(gpa, std.fmt.parseInt(u8, enc[i + 1 .. i + 3], 16) catch return error.Invalid);
            i += 3;
        } else {
            try out.append(gpa, enc[i]);
            i += 1;
        }
    }
    return out.toOwnedSlice(gpa);
}

pub fn uriOf(a: Allocator, path: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "file://");
    for (path) |c| {
        if (std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "/-._~", c) != null) {
            try out.append(a, c);
        } else try out.print(a, "%{X:0>2}", .{c});
    }
    return out.toOwnedSlice(a);
}

// ---- the loop ----

/// Serve `input` until `exit` (status 0 after `shutdown`, else 1) or its end (1).
pub fn serve(gpa: Allocator, io: Io, cfg: Config, input: *Io.Reader, output: *Io.Writer, log: *Io.Writer) !u8 {
    var inbox: Inbox = .{ .gpa = gpa };
    var s: Server = .{ .gpa = gpa, .io = io, .cfg = cfg, .output = output, .log = log, .inbox = &inbox };
    trace_reader = cfg.trace;
    var reader = try io.concurrent(readLoop, .{ io, gpa, input, &inbox, log });
    var eof = false;
    var wait: ?i96 = null;
    const code: u8 = loop: while (true) {
        var arena_state = std.heap.ArenaAllocator.init(gpa);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const events = try inbox.take(io, a, if (eof) @as(?i96, 0) else wait);
        for (events, 0..) |ev, k| {
            switch (ev) {
                .message => |body| {
                    defer gpa.free(body);
                    if (s.handle(a, body)) |c| {
                        // `exit`: what came after it is not read.
                        for (events[k + 1 ..]) |rest| inbox.put(io, rest);
                        break :loop c;
                    }
                },
                .checked => |c| s.checked_(a, c),
                .claimed => |r| s.claimed_(a, r),
                .eof => eof = true,
            }
            // What is due runs between messages too: a burst read at once still debounces.
            wait = s.runDue(a);
        }
        wait = s.runDue(a);
        if (eof and wait == null and s.running.count() == 0 and s.claimed_runs == 0) break :loop 1;
        if (eof and wait == null) wait = 50 * std.time.ns_per_ms; // a check still runs
    };
    // After `exit` nobody reads the report of a check that still runs.
    if (!eof) limitm.end(io);
    if (cfg.await_reader or eof) reader.await(io);
    for (s.checks.items) |*f| f.await(io);
    s.deinit();
    // Events the loop did not take (after `exit`).
    for (inbox.items.items) |ev| switch (ev) {
        .message => |body| gpa.free(body),
        .checked => |c| {
            gpa.free(c.app_dir);
            gpa.free(c.report);
            gpa.free(c.status);
        },
        .claimed => |r| {
            gpa.free(r.uri);
            gpa.free(r.app);
            gpa.free(r.report);
        },
        .eof => {},
    };
    inbox.items.deinit(gpa);
    return code;
}

test "lsp: URIs and report headers" {
    const a = std.testing.allocator;
    const p = try pathOf(a, "file:///a/b%20c/T.boink");
    defer a.free(p);
    try std.testing.expectEqualStrings("/a/b c/T.boink", p);
    const u = try uriOf(a, "/a/b c/T.boink");
    defer a.free(u);
    try std.testing.expectEqualStrings("file:///a/b%20c/T.boink", u);
    const h = parseHeader("── ✗ type mismatch ────────────────────── Jobs.boink:16:17").?;
    try std.testing.expectEqualStrings("Jobs.boink", h.file);
    try std.testing.expectEqualStrings("type mismatch", h.title);
    try std.testing.expectEqual(@as(u32, 16), h.line);
    try std.testing.expectEqual(@as(u8, 1), h.severity);
    try std.testing.expect(parseHeader("── 4 errors and 0 warnings ───── app.roc") == null);
    // `●`: a Roc warning, or a boink error.
    try std.testing.expectEqual(@as(u8, 2), parseHeader("── ● redundant pattern ───── Bad.boink:22:9").?.severity);
    try std.testing.expectEqual(@as(u8, 1), parseHeader("── ● MATCH WRITE ── Bad.boink:18:22").?.severity);
}

test "lsp: the app of a file that a plugin may claim: beside it, and below it" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "x/content/web");
    for ([_][]const u8{ "x/Build.roc", "x/app.roc" }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f, .data = "" });
    const top = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(top);
    inline for ([_]struct { []const u8, bool }{ .{ "x/Page.md", true }, .{ "x/content/web/a.md", true }, .{ "x/content/routes/a.md", true }, .{ "x/content/A.boink", false }, .{ "x/www/a.css", false }, .{ "x/routes/a/b.md", false }, .{ "x/.git/a.md", false }, .{ "a.md", false } }) |c| {
        const path = try std.fs.path.join(gpa, &.{ top, c[0] });
        defer gpa.free(path);
        const app = claimedApp(gpa, io, path);
        defer if (app) |p| gpa.free(p);
        try std.testing.expectEqual(c[1], app != null);
        if (app) |p| try std.testing.expect(std.mem.endsWith(u8, p, "/x/app.roc"));
    }
}

test "lsp: a claimed file's report (PL1b): at the file, another file at 1:1, a bare failure" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const text = "a\nb {x\n";
    const report = "── ● UNCLOSED HOLE ── /x/Post.md:2:3\n\n2 | b {x\n      ^\n\nNo `}`.\n\n── ● PLUGIN CONFIG ── /x/Build.roc:4:2\n\nBad option.\n";
    const json = try claimedJson(a, report, 1, "/x/Post.md", text);
    const ds = try std.json.parseFromSliceLeaky([]const analyze.Diagnostic, a, json, .{});
    try std.testing.expectEqual(@as(usize, 2), ds.len);
    try std.testing.expectEqualStrings("UNCLOSED HOLE", ds[0].code);
    try std.testing.expectEqual(@as(u32, 1), ds[0].range.start.line);
    try std.testing.expectEqual(@as(u32, 2), ds[0].range.start.character);
    try std.testing.expectEqual(@as(u32, 0), ds[1].range.start.line);
    try std.testing.expect(std.mem.startsWith(u8, ds[1].message, "At /x/Build.roc:4:2:\n"));
    const bare = try std.json.parseFromSliceLeaky([]const analyze.Diagnostic, a, try claimedJson(a, "boink: the runner did not build\n", 1, "/x/Post.md", text), .{});
    try std.testing.expectEqualStrings("BOINK PLUGIN", bare[0].code);
    try std.testing.expectEqualStrings("boink: the runner did not build", bare[0].message);
    try std.testing.expectEqualStrings("[]", try claimedJson(a, "", 0, "/x/Post.md", text));
}

test {
    _ = analyze;
}

test "lsp: a session in-process: opened, broken, fixed, completed, shut down" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const uri = "file:///x/T.boink";
    const msgs = [_][]const u8{
        \\{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}
        ,
        \\{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file:///x/T.boink","languageId":"boink","version":1,"text":"<script lang=\"roc\">\nModel : { n : U64 }\n</script>\n\n<p>{n}</p>\n"}}}
        ,
        // Incremental: `</p>` becomes `</b>` (a tag mismatch), then back.
        \\{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file:///x/T.boink","version":2},"contentChanges":[{"range":{"start":{"line":4,"character":8},"end":{"line":4,"character":9}},"text":"b"}]}}
        ,
        \\{"jsonrpc":"2.0","id":2,"method":"textDocument/completion","params":{"textDocument":{"uri":"file:///x/T.boink"},"position":{"line":4,"character":4}}}
        ,
        \\{"jsonrpc":"2.0","id":3,"method":"textDocument/rename","params":{}}
        ,
        \\{"jsonrpc":"2.0","id":4,"method":"shutdown"}
        ,
        \\{"jsonrpc":"2.0","method":"exit"}
        ,
    };
    var input_bytes: std.ArrayList(u8) = .empty;
    for (msgs) |m| try input_bytes.print(arena, "Content-Length: {d}\r\n\r\n{s}", .{ m.len, m });
    var input: Io.Reader = .fixed(input_bytes.items);
    var output: Io.Writer.Allocating = .init(arena);
    var log: Io.Writer.Allocating = .init(arena);
    const cfg: Config = .{ .boink = "boink", .self_exe = "boink", .in_process = true, .debounce_ms = 0, .await_reader = true };
    const status = try serve(std.testing.allocator, std.testing.io, cfg, &input, &output.writer, &log.writer);
    try std.testing.expectEqual(@as(u8, 0), status);
    const out = output.written();
    try std.testing.expect(std.mem.indexOf(u8, out, "\"change\":2") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "\"id\":2,\"result\":[{\"label\":\"n\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "\"id\":3,\"error\":{\"code\":-32601") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "\"id\":4,\"result\":null") != null);
    // The open's diagnostics are empty; the change's have the mismatch (or, when both
    // edits were read before the debounce ran, only the last state is published).
    try std.testing.expect(std.mem.indexOf(u8, out, "\"uri\":\"" ++ uri ++ "\",\"diagnostics\":") != null);
}

test "lsp: an edit of a component diagnoses the open templates that use it again" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const counter = "<script lang=\"roc\" component>\nBinds : { count : I64 }\n\nProps : { label : Str }\n</script>\n\n<b>{label}: {count}</b>\n";
    const shop = "<script lang=\"roc\">\nimport Counter\n\nModel : { total : I64 }\n</script>\n\n<main><Counter bind:count={total} label=\"Total\" /></main>\n";
    const open_ = struct {
        fn msg(a: Allocator, uri: []const u8, text: []const u8) ![]const u8 {
            const t = try std.json.Stringify.valueAlloc(a, text, .{});
            return std.fmt.allocPrint(a, "{{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/didOpen\",\"params\":{{\"textDocument\":{{\"uri\":\"{s}\",\"languageId\":\"boink\",\"version\":1,\"text\":{s}}}}}}}", .{ uri, t });
        }
    };
    // Line 3 of Counter.boink, `Props : { label : Str }`: `label` (characters 10 to 15) becomes `title`, then back.
    const edit = "{{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/didChange\",\"params\":{{\"textDocument\":{{\"uri\":\"file:///x/Counter.boink\",\"version\":{d}}},\"contentChanges\":[{{\"range\":{{\"start\":{{\"line\":3,\"character\":10}},\"end\":{{\"line\":3,\"character\":15}}}},\"text\":\"{s}\"}}]}}}}";
    const msgs = [_][]const u8{
        \\{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}
        ,
        try open_.msg(arena, "file:///x/Counter.boink", counter),
        try open_.msg(arena, "file:///x/Shop.boink", shop),
        try std.fmt.allocPrint(arena, edit, .{ 2, "title" }),
        try std.fmt.allocPrint(arena, edit, .{ 3, "label" }),
        \\{"jsonrpc":"2.0","id":4,"method":"shutdown"}
        ,
        \\{"jsonrpc":"2.0","method":"exit"}
        ,
    };
    var input_bytes: std.ArrayList(u8) = .empty;
    for (msgs) |m| try input_bytes.print(arena, "Content-Length: {d}\r\n\r\n{s}", .{ m.len, m });
    var input: Io.Reader = .fixed(input_bytes.items);
    var output: Io.Writer.Allocating = .init(arena);
    var log: Io.Writer.Allocating = .init(arena);
    const cfg: Config = .{ .boink = "boink", .self_exe = "boink", .in_process = true, .debounce_ms = 0, .await_reader = true };
    try std.testing.expectEqual(@as(u8, 0), try serve(std.testing.allocator, std.testing.io, cfg, &input, &output.writer, &log.writer));
    // Shop's diagnostics, in order: none (opened), the missing prop (Counter's edit), none (fixed).
    var shop_runs: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitSequence(u8, output.written(), "Content-Length: ");
    while (it.next()) |m| if (std.mem.indexOf(u8, m, "\"uri\":\"file:///x/Shop.boink\"")) |_| try shop_runs.append(arena, m);
    try std.testing.expectEqual(@as(usize, 3), shop_runs.items.len);
    try std.testing.expect(std.mem.indexOf(u8, shop_runs.items[0], "\"diagnostics\":[]") != null);
    try std.testing.expect(std.mem.indexOf(u8, shop_runs.items[1], "takes the prop `title : Str`") != null);
    try std.testing.expect(std.mem.indexOf(u8, shop_runs.items[2], "\"diagnostics\":[]") != null);
}
