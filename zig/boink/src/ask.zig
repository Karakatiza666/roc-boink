//! `boink ask APP ...`: a question to the game that `boink dev` runs, and its answer.
//!
//! | Ask | Answer | Needs a yes |
//! | --- | --- | --- |
//! | `state [PATH]` | the model as text, or a part of it (value.zig). A large part is an outline | |
//! | `picture FILE` | the window as a PNG file, on the web the canvas of the game | |
//! | `pause`, `go` | the frame loop stands still, or goes on | |
//! | `step [N]` | N frames of a game that stands still, each 1/60 s | yes |
//! | `tape start` | the page starts again and records what the game reads (core `Tape`). Web only | yes |
//! | `tape save FILE` | the tape since that start | |
//!
//! On a phone each ask needs a yes. An ask without it gets a question and an id, with exit code 3. The caller
//! shows the question to the person, and asks again with `--yes=ID`. An id counts once, for the same words, for 5
//! minutes. boink cannot see who answered: a server for a language model must put the question to the person.
//!
//! Who can ask. `boink dev` listens on a Unix socket in a folder of the user (mode 0700), and each side checks that
//! the other one is a process of the same user. There is no port, so no web page and no other machine can
//! ask. Windows has no such check, so there `boink ask` is not on.
//!
//! On the socket. The ask is one line of JSON (`Ask`). The answer is one line of JSON (`Head`), then `bytes` bytes.
//!
//! To the game. `ask N WORDS`: an event to the pages (devserve.zig), or the file `dev-ask` beside the state file of the
//! app. The answer in the file `dev-answer`: `N ok` or `N error`, a line end, and the bytes.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const value = @import("value.zig");
const devserve = @import("devserve.zig");
const devremote = @import("devremote.zig");

pub const has_sockets = builtin.os.tag != .windows;
/// The largest answer of a host.
pub const max_answer = 32 << 20;
/// How long a host has for an answer.
const max_wait_ms = 5000;
const max_line = 4096;
const max_connections = 8;
const yes_ms = 5 * std.time.ms_per_min;
const default_limit = 32 << 10;
/// Frames of one `step`: 2 s.
const max_steps = 120;

/// What a host said.
pub const Reply = union(enum) { good: []const u8, bad: []const u8 };

/// How an ask reaches the game.
pub const Via = union(enum) {
    web: *devserve.Server,
    /// The folder of the state file of a desktop app.
    folder: []const u8,
    device: *const devremote.Remote,
};

const Ask = struct { words: []const []const u8, yes: []const u8 = "", limit: usize = default_limit };
/// `status` is the exit code of `boink ask`.
const Head = struct { status: u8, bytes: usize };
const Answer = struct { status: u8 = 0, text: []const u8 };

const Kind = enum { state, picture, pause, go, step, tape_start, tape_save };

/// An ask that has the right words. `line`: what the host gets.
const Checked = struct { kind: Kind, line: []const u8, path: []const u8 = "", frames: u32 = 0 };

fn check(a: std.mem.Allocator, words: []const []const u8) !union(enum) { ok: Checked, bad: []const u8 } {
    const bad = "asks: state [PATH], picture, pause, go, step [N], tape start, tape save";
    if (words.len == 0 or words.len > 2) return .{ .bad = bad };
    const first = words[0];
    const arg: ?[]const u8 = if (words.len == 2) words[1] else null;
    if (std.mem.eql(u8, first, "tape")) {
        if (std.mem.eql(u8, arg orelse "", "start")) return .{ .ok = .{ .kind = .tape_start, .line = "tape start" } };
        if (std.mem.eql(u8, arg orelse "", "save")) return .{ .ok = .{ .kind = .tape_save, .line = "tape save" } };
        return .{ .bad = bad };
    }
    const kind = std.meta.stringToEnum(Kind, first) orelse return .{ .bad = bad };
    switch (kind) {
        .state => return .{ .ok = .{ .kind = kind, .line = first, .path = arg orelse "" } },
        .step => {
            const n = std.fmt.parseInt(u32, arg orelse "1", 10) catch 0;
            if (n == 0 or n > max_steps) return .{ .bad = std.fmt.comptimePrint("step takes 1 to {d} frames", .{max_steps}) };
            return .{ .ok = .{ .kind = kind, .line = try std.fmt.allocPrint(a, "step {d}", .{n}), .frames = n } };
        },
        .picture, .pause, .go => return if (arg == null) .{ .ok = .{ .kind = kind, .line = first } } else .{ .bad = bad },
        .tape_start, .tape_save => return .{ .bad = bad },
    }
}

/// The question to the person, or null when the ask needs no yes.
fn question(a: std.mem.Allocator, c: Checked, app: []const u8, on_device: bool) !?[]const u8 {
    const where = if (on_device) " on the phone" else "";
    return switch (c.kind) {
        .step => try std.fmt.allocPrint(a, "Run {d} frames of {s}{s}?", .{ c.frames, app, where }),
        .tape_start => try std.fmt.allocPrint(a, "Start {s} again{s} and record its input? Its state now is lost.", .{ app, where }),
        else => if (!on_device) null else switch (c.kind) {
            .state => try std.fmt.allocPrint(a, "Read the state of {s} on the phone?", .{app}),
            .picture => try std.fmt.allocPrint(a, "Take a picture of the window of {s} on the phone?", .{app}),
            .pause => try std.fmt.allocPrint(a, "Stop the frames of {s} on the phone?", .{app}),
            .go => try std.fmt.allocPrint(a, "Let {s} go on on the phone?", .{app}),
            else => try std.fmt.allocPrint(a, "Read the tape of {s} on the phone?", .{app}),
        },
    };
}

/// The ids of the questions that wait for a yes.
const Questions = struct {
    list: [8]One = @splat(.{}),
    next: usize = 0,

    const One = struct { id: [16]u8 = @splat(0), words: u64 = 0, until: i64 = 0 };

    fn put(q: *Questions, id: [16]u8, words: u64, now_ms: i64) void {
        q.list[q.next % q.list.len] = .{ .id = id, .words = words, .until = now_ms + yes_ms };
        q.next += 1;
    }

    /// Whether `id` is the yes to `words`. It is gone after that.
    fn take(q: *Questions, id: []const u8, words: u64, now_ms: i64) bool {
        for (&q.list) |*o| {
            if (o.until < now_ms or o.words != words or !std.mem.eql(u8, &o.id, id)) continue;
            o.* = .{};
            return true;
        }
        return false;
    }
};

fn hashOf(words: []const []const u8) u64 {
    var h: std.hash.XxHash64 = .init(0);
    for (words) |w| {
        h.update(w);
        h.update("\x00");
    }
    return h.final();
}

/// The side of `boink dev`.
pub const Listener = struct {
    gpa: std.mem.Allocator,
    io: Io,
    app: []const u8,
    via: Via,
    path: []const u8,
    server: Io.net.Server,
    group: Io.Group = .init,
    conns: std.atomic.Value(u32) = .init(0),
    /// One ask at a time. Guards the fields below.
    mutex: Io.Mutex = .init,
    questions: Questions = .{},
    seq: u32 = 0,

    /// Null, with a line in the terminal, when nothing can ask in this session. `gpa` must be thread-safe.
    /// `app` and `stage` as for `socketPath`; they and `via` live as long as the listener.
    pub fn start(gpa: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, stage: []const u8, host: []const u8, app: []const u8, via: Via) ?*Listener {
        if (!has_sockets) return null;
        return open(gpa, io, env, stage, host, app, via) catch |e| {
            say(io, "boink dev: `boink ask` is off: {s}\n", .{switch (e) {
                error.AddressInUse => "another `boink dev` of this app answers it",
                else => @errorName(e),
            }});
            return null;
        };
    }

    fn open(gpa: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, stage: []const u8, host: []const u8, app: []const u8, via: Via) !*Listener {
        var at = try listen(gpa, io, env, stage, host);
        errdefer gpa.free(at.path);
        errdefer at.server.deinit(io);
        const l = try gpa.create(Listener);
        errdefer gpa.destroy(l);
        l.* = .{ .gpa = gpa, .io = io, .app = app, .via = via, .path = at.path, .server = at.server };
        try l.group.concurrent(io, accept, .{l});
        return l;
    }

    pub fn stop(l: *Listener) void {
        const gpa = l.gpa;
        l.group.cancel(l.io);
        l.server.deinit(l.io);
        Io.Dir.cwd().deleteFile(l.io, l.path) catch {};
        gpa.free(l.path);
        gpa.destroy(l);
    }

    fn accept(l: *Listener) Io.Cancelable!void {
        const io = l.io;
        while (true) {
            const stream = l.server.accept(io) catch |e| switch (e) {
                error.Canceled => return error.Canceled,
                else => {
                    try io.sleep(.fromMilliseconds(10), .awake);
                    continue;
                },
            };
            if (l.conns.load(.seq_cst) >= max_connections or !isOurs(stream)) {
                stream.close(io);
                continue;
            }
            _ = l.conns.fetchAdd(1, .seq_cst);
            l.group.concurrent(io, conn, .{ l, stream }) catch {
                _ = l.conns.fetchSub(1, .seq_cst);
                stream.close(io);
            };
        }
    }

    fn conn(l: *Listener, stream: Io.net.Stream) Io.Cancelable!void {
        const io = l.io;
        defer _ = l.conns.fetchSub(1, .seq_cst);
        defer stream.close(io);
        var arena: std.heap.ArenaAllocator = .init(l.gpa);
        defer arena.deinit();
        const a = arena.allocator();
        var read_buf: [max_line]u8 = undefined;
        var reader = stream.reader(io, &read_buf);
        const line = reader.interface.takeDelimiterExclusive('\n') catch return;
        const got = l.handle(a, line) catch |e| switch (e) {
            error.Canceled => return error.Canceled,
            else => Answer{ .status = 1, .text = @errorName(e) },
        };
        var write_buf: [4096]u8 = undefined;
        var writer = stream.writer(io, &write_buf);
        std.json.Stringify.value(Head{ .status = got.status, .bytes = got.text.len }, .{}, &writer.interface) catch return;
        writer.interface.writeAll("\n") catch return;
        writer.interface.writeAll(got.text) catch return;
        writer.interface.flush() catch return;
    }

    fn handle(l: *Listener, a: std.mem.Allocator, line: []const u8) !Answer {
        const io = l.io;
        const asked = std.json.parseFromSliceLeaky(Ask, a, line, .{}) catch return .{ .status = 1, .text = "the ask is not of this version of boink" };
        const c = switch (try check(a, asked.words)) {
            .ok => |c| c,
            .bad => |why| return .{ .status = 1, .text = why },
        };
        try l.mutex.lock(io);
        defer l.mutex.unlock(io);
        if (try question(a, c, l.app, l.via == .device)) |text| {
            const words = hashOf(asked.words);
            if (!l.questions.take(asked.yes, words, now(io))) {
                var random: [8]u8 = undefined;
                try io.randomSecure(&random);
                const id = std.fmt.bytesToHex(random, .lower);
                l.questions.put(id, words, now(io));
                return .{ .status = 3, .text = try std.fmt.allocPrint(a, "{s}\nyes id: {s}\n", .{ text, id }) };
            }
        }
        l.seq += 1;
        const reply = try l.toHost(a, c);
        const text = switch (reply) {
            .bad => |why| {
                say(io, "boink dev: ask: {s}: {s}\n", .{ c.line, why });
                return .{ .status = 1, .text = why };
            },
            .good => |text| text,
        };
        var out: Answer = .{ .text = text };
        if (c.kind == .state) out = switch (try value.find(a, text, c.path)) {
            .no => |why| .{ .status = 1, .text = why },
            .part => |part| .{ .text = try value.fit(a, part, std.math.clamp(asked.limit, 256, 1 << 20)) },
        };
        say(io, "boink dev: ask: {s} ({d} bytes)\n", .{ c.line, out.text.len });
        return out;
    }

    fn toHost(l: *Listener, a: std.mem.Allocator, c: Checked) !Reply {
        const ms = max_wait_ms + 20 * @as(i64, c.frames);
        switch (l.via) {
            .web => |s| return s.ask(a, l.seq, c.line, ms),
            .device => |r| {
                const bytes = try r.ask(a, l.seq, c.line, ms) orelse return .{ .bad = "the app on the device gave no answer" };
                return parse(bytes, l.seq) orelse .{ .bad = "the app on the device gave no answer" };
            },
            .folder => |dir| return askFolder(a, l.io, dir, l.seq, c.line, ms),
        }
    }
};

/// The files `dev-ask` and `dev-answer` in `dir`.
pub fn askFolder(a: std.mem.Allocator, io: Io, dir: []const u8, seq: u32, line: []const u8, ms: i64) !Reply {
    const cwd = Io.Dir.cwd();
    const to = try std.fs.path.join(a, &.{ dir, "dev-ask" });
    const new = try std.mem.concat(a, u8, &.{ to, ".tmp" });
    const from = try std.fs.path.join(a, &.{ dir, "dev-answer" });
    cwd.deleteFile(io, from) catch {};
    defer cwd.deleteFile(io, from) catch {};
    defer cwd.deleteFile(io, to) catch {};
    try cwd.writeFile(io, .{ .sub_path = new, .data = try std.fmt.allocPrint(a, "ask {d} {s}\n", .{ seq, line }) });
    try cwd.rename(new, cwd, to, io);
    const until = now(io) + ms;
    while (now(io) < until) {
        try io.sleep(.fromMilliseconds(10), .awake);
        const bytes = cwd.readFileAlloc(io, from, a, .limited(max_answer)) catch |e| switch (e) {
            error.FileNotFound => continue,
            error.StreamTooLong => return .{ .bad = "the answer is too large" },
            else => return e,
        };
        if (parse(bytes, seq)) |r| return r;
    }
    return .{ .bad = "the app gave no answer: it does not run, or it is busy" };
}

/// The answer to ask `seq` in the bytes of `dev-answer`.
fn parse(bytes: []const u8, seq: u32) ?Reply {
    const end = std.mem.indexOfScalar(u8, bytes, '\n') orelse return null;
    var words = std.mem.tokenizeScalar(u8, bytes[0..end], ' ');
    if ((std.fmt.parseInt(u32, words.next() orelse "", 10) catch return null) != seq) return null;
    const rest = bytes[end + 1 ..];
    return if (std.mem.eql(u8, words.next() orelse "", "ok")) .{ .good = rest } else .{ .bad = rest };
}

/// Listens on the socket of `socketPath`. `path` is in `gpa`.
pub fn listen(gpa: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, stage: []const u8, host: []const u8) !struct { path: []const u8, server: Io.net.Server } {
    const path = try socketPath(gpa, io, env, stage, host, true);
    errdefer gpa.free(path);
    const address: Io.net.UnixAddress = try .init(path);
    if (address.connect(io)) |other| {
        other.close(io);
        return error.AddressInUse;
    } else |_| {}
    // The socket of a session that was killed.
    Io.Dir.cwd().deleteFile(io, path) catch {};
    return .{ .path = path, .server = try address.listen(io, .{}) };
}

/// The socket of the session for the app with the build folder `stage` (absolute) on `host`. `make`: the folder too.
pub fn socketPath(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, stage: []const u8, host: []const u8, make: bool) ![]const u8 {
    const name = try std.fmt.allocPrint(a, "{x:0>16}.sock", .{hashOf(&.{ stage, host })});
    defer a.free(name);
    for ([_]?[]const u8{ env.get("XDG_RUNTIME_DIR"), env.get("TMPDIR"), "/tmp" }) |given| {
        const base = given orelse continue;
        const dir = try std.fmt.allocPrint(a, "{s}/boink-{d}", .{ std.mem.trimEnd(u8, base, "/"), uid() });
        defer a.free(dir);
        // The system takes 104 bytes on macOS and 108 on Linux, with a 0 at the end.
        if (dir.len + 1 + name.len > 103) continue;
        if (make) {
            const cwd = Io.Dir.cwd();
            cwd.createDir(io, dir, .fromMode(0o700)) catch |e| switch (e) {
                error.PathAlreadyExists => {},
                error.FileNotFound, error.AccessDenied, error.ReadOnlyFileSystem => continue,
                else => return e,
            };
            // A folder of another user cannot get a mode from us.
            var d = try cwd.openDir(io, dir, .{ .follow_symlinks = false, .iterate = true });
            defer d.close(io);
            try d.setPermissions(io, .fromMode(0o700));
        } else Io.Dir.cwd().access(io, base, .{}) catch continue;
        return std.fs.path.join(a, &.{ dir, name });
    }
    return error.NoFolderForTheSocket;
}

fn uid() u32 {
    return if (builtin.os.tag == .linux) std.os.linux.getuid() else std.c.getuid();
}

extern "c" fn getpeereid(fd: c_int, uid: *u32, gid: *u32) c_int;

/// Whether the other end is a process of this user.
pub fn isOurs(stream: Io.net.Stream) bool {
    const fd = stream.socket.handle;
    if (builtin.os.tag == .linux) {
        const linux = std.os.linux;
        // struct ucred: pid, uid, gid.
        var cred: [3]u32 = @splat(std.math.maxInt(u32));
        var len: linux.socklen_t = @sizeOf(@TypeOf(cred));
        if (linux.errno(linux.getsockopt(fd, linux.SOL.SOCKET, linux.SO.PEERCRED, std.mem.asBytes(&cred), &len)) != .SUCCESS) return false;
        return len == @sizeOf(@TypeOf(cred)) and cred[1] == uid();
    }
    var user: u32 = 0;
    var group: u32 = 0;
    return getpeereid(fd, &user, &group) == 0 and user == uid();
}

fn now(io: Io) i64 {
    return Io.Clock.awake.now(io).toMilliseconds();
}

fn say(io: Io, comptime fmt: []const u8, args: anytype) void {
    var buf: [1024]u8 = undefined;
    var w = devserve.terminal().writerStreaming(io, &buf);
    w.interface.print(fmt, args) catch return;
    w.interface.flush() catch {};
}

const usage_text =
    \\usage: boink ask [--host=web|blitz|dvui|macos|android|ios] [--yes=ID] [--limit=BYTES] APP.roc ASK
    \\ASK: state [PATH] | picture FILE.png | pause | go | step [N] | tape start | tape save FILE
    \\`boink dev APP.roc` must run. Exit code 3: a person must say yes. Ask again with the id of the question.
    \\
;

/// `boink ask`.
pub fn main(a: std.mem.Allocator, io: Io, env: *std.process.Environ.Map, args: []const [:0]const u8) !u8 {
    const err = Io.File.stderr();
    if (!has_sockets) {
        try err.writeStreamingAll(io, "boink ask: not on Windows: boink cannot check there who asks\n");
        return 1;
    }
    var ask: Ask = .{ .words = &.{} };
    var host: ?[]const u8 = null;
    var words: std.ArrayList([]const u8) = .empty;
    for (args) |x| {
        if (std.mem.startsWith(u8, x, "--host=")) {
            host = x[7..];
        } else if (std.mem.startsWith(u8, x, "--yes=")) {
            ask.yes = x[6..];
        } else if (std.mem.startsWith(u8, x, "--limit=")) {
            ask.limit = std.fmt.parseInt(usize, x[8..], 10) catch 0;
        } else if (std.mem.startsWith(u8, x, "-")) {
            words.clearRetainingCapacity();
            break;
        } else try words.append(a, x);
    }
    if (words.items.len < 2 or ask.limit == 0) {
        try err.writeStreamingAll(io, usage_text);
        return 2;
    }
    const app = words.orderedRemove(0);
    const w = words.items;
    // The file is of this side: the answer has its bytes.
    var file: ?[]const u8 = null;
    if ((w.len == 2 and std.mem.eql(u8, w[0], "picture")) or (w.len == 3 and std.mem.eql(u8, w[0], "tape"))) file = words.pop();
    if (file == null and (std.mem.eql(u8, w[0], "picture") or (w.len == 2 and std.mem.eql(u8, w[1], "save")))) {
        try err.writeStreamingAll(io, usage_text);
        return 2;
    }
    ask.words = words.items;
    const cwd = try std.process.currentPathAlloc(io, a);
    const stage = try std.fs.path.resolveAlloc(a, &.{ cwd, std.fs.path.dirname(app) orelse ".", ".boink", std.fs.path.stem(app) });
    var found: ?Io.net.Stream = null;
    const all = [_][]const u8{ "web", "blitz", "macos", "dvui", "android", "ios" };
    for (if (host) |*h| h[0..1] else &all) |h| {
        const path = socketPath(a, io, env, stage, h, false) catch continue;
        const stream = (Io.net.UnixAddress.init(path) catch continue).connect(io) catch continue;
        if (!isOurs(stream)) {
            stream.close(io);
            continue;
        }
        if (found) |other| {
            other.close(io);
            stream.close(io);
            try err.writeStreamingAll(io, "boink ask: `boink dev` runs this app on more than one host: give --host=\n");
            return 1;
        }
        found = stream;
    }
    const stream = found orelse {
        try err.writeStreamingAll(io, try std.fmt.allocPrint(a, "boink ask: no `boink dev` runs {s}\n", .{app}));
        return 1;
    };
    defer stream.close(io);
    var write_buf: [max_line]u8 = undefined;
    var writer = stream.writer(io, &write_buf);
    try std.json.Stringify.value(ask, .{}, &writer.interface);
    try writer.interface.writeAll("\n");
    try writer.interface.flush();
    var read_buf: [max_line]u8 = undefined;
    var reader = stream.reader(io, &read_buf);
    const line = reader.interface.takeDelimiterExclusive('\n') catch {
        try err.writeStreamingAll(io, "boink ask: `boink dev` ended\n");
        return 1;
    };
    const head = try std.json.parseFromSliceLeaky(Head, a, line, .{});
    reader.interface.toss(1);
    if (head.bytes > max_answer) return error.AnswerTooLarge;
    const bytes = try reader.interface.readAlloc(a, head.bytes);
    if (head.status == 0) if (file) |path| {
        try Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = bytes });
        try Io.File.stdout().writeStreamingAll(io, try std.fmt.allocPrint(a, "{s} ({d} bytes)\n", .{ path, bytes.len }));
        return 0;
    };
    const out = if (head.status == 1) err else Io.File.stdout();
    try out.writeStreamingAll(io, bytes);
    if (!std.mem.endsWith(u8, bytes, "\n")) try out.writeStreamingAll(io, "\n");
    return head.status;
}

const testing = std.testing;

test "a yes counts once, for the same words, for 5 minutes" {
    var q: Questions = .{};
    const step = hashOf(&.{ "step", "2" });
    q.put("0123456789abcdef".*, step, 1000);
    try testing.expect(!q.take("0123456789abcdef", hashOf(&.{ "step", "3" }), 1000));
    try testing.expect(!q.take("", step, 1000));
    try testing.expect(!q.take("0123456789abcdef", step, 1001 + yes_ms));
    try testing.expect(q.take("0123456789abcdef", step, 1000 + yes_ms));
    try testing.expect(!q.take("0123456789abcdef", step, 1000));
}

test "which asks need a yes" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]struct { []const []const u8, bool }{
        .{ &.{"state"}, false }, .{ &.{ "state", "kit.game" }, false }, .{ &.{"picture"}, false },        .{ &.{"pause"}, false },
        .{ &.{"go"}, false },    .{ &.{"step"}, true },                 .{ &.{ "tape", "start" }, true }, .{ &.{ "tape", "save" }, false },
    }) |case| {
        const c = (try check(a, case[0])).ok;
        try testing.expectEqual(case[1], try question(a, c, "app", false) != null);
        try testing.expect(try question(a, c, "app", true) != null);
    }
    for ([_][]const []const u8{ &.{}, &.{"run"}, &.{ "step", "0" }, &.{ "step", "121" }, &.{ "pause", "now" }, &.{"tape"}, &.{"tape_start"} }) |words|
        try testing.expect(try check(a, words) == .bad);
}

test "an app of files answers an ask of the same number" {
    try testing.expectEqualStrings("a\nb", parse("7 ok\na\nb", 7).?.good);
    try testing.expectEqualStrings("no", parse("7 error\nno", 7).?.bad);
    try testing.expect(parse("6 ok\n", 7) == null);
    try testing.expect(parse("7 ok", 7) == null);
}

test "a process of the same user can ask, over a socket that only it can open" {
    if (!has_sockets) return error.SkipZigTest;
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const stage = try std.fmt.allocPrint(a, "/stage/{s}", .{&tmp.sub_path});
    var env: std.process.Environ.Map = .init(a);
    const l = try Listener.open(std.heap.page_allocator, io, &env, stage, "dvui", "app", .{ .folder = "/none" });
    defer l.stop();
    const dir = try Io.Dir.cwd().statFile(io, std.fs.path.dirname(l.path).?, .{});
    try testing.expectEqual(0o700, dir.permissions.toMode() & 0o777);
    try testing.expectError(error.AddressInUse, Listener.open(std.heap.page_allocator, io, &env, stage, "dvui", "app", .{ .folder = "/none" }));
    const stream = try (try Io.net.UnixAddress.init(l.path)).connect(io);
    defer stream.close(io);
    try testing.expect(isOurs(stream));
    var buf: [256]u8 = undefined;
    var writer = stream.writer(io, &buf);
    try writer.interface.writeAll("{\"words\":[\"step\"]}\n");
    try writer.interface.flush();
    var read_buf: [512]u8 = undefined;
    var reader = stream.reader(io, &read_buf);
    const head = try std.json.parseFromSliceLeaky(Head, a, try reader.interface.takeDelimiterExclusive('\n'), .{});
    try testing.expectEqual(3, head.status);
}
