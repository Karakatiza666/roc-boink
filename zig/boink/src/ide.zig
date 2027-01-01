//! `boink ide`: questions of the program `atlas` to the open IDE of a game (rocconstein, docs/design/world-files-design.md 7.7).
//!
//! | Command | Who runs it | Standard input | Standard output |
//! | --- | --- | --- | --- |
//! | `boink ide listen GAME` | the IDE, as long as GAME is open | `N ANSWER`, one line for each answer | `ready`, or `off WHY` and the end. Then `N QUESTION`, one line for each question |
//! | `boink ide ask [--wait=S] GAME` | `atlas`, for each question | the question | the answer |
//!
//! GAME is the folder of the game. A question and an answer are JSON, which boink does not read.
//!
//! | Exit code of `ask` | Meaning |
//! | --- | --- |
//! | 0 | the answer is on standard output |
//! | 1 | no IDE has GAME open |
//! | 2 | an IDE has it open and gave no answer, or the check of the other side failed. The reason is on standard error |
//!
//! The socket has the rules of ask.zig: a folder of mode 0700, and each side checks the user of the other. On it: a line
//! with the wait in milliseconds, a line with the question, and back a line with the exit code, then the answer.

const std = @import("std");
const Io = std.Io;
const askm = @import("ask.zig");

const default_wait_s = 5;
const max_wait_s = 60;
/// The largest question or answer.
const max_line = 32 << 20;

const usage_text =
    \\usage: boink ide listen GAME | boink ide ask [--wait=SECONDS] GAME
    \\GAME is a folder. `ask` reads a question from standard input. Exit code 1: no IDE has GAME open.
    \\
;

pub fn main(a: std.mem.Allocator, io: Io, env: *std.process.Environ.Map, args: []const [:0]const u8) !u8 {
    const err = Io.File.stderr();
    var wait_s: u32 = default_wait_s;
    var words: std.ArrayList([]const u8) = .empty;
    for (args) |x| {
        if (std.mem.startsWith(u8, x, "--wait=")) {
            wait_s = std.fmt.parseInt(u32, x[7..], 10) catch 0;
        } else try words.append(a, x);
    }
    const w = words.items;
    const listens = w.len == 2 and std.mem.eql(u8, w[0], "listen");
    if (wait_s == 0 or wait_s > max_wait_s or !(listens or (w.len == 2 and std.mem.eql(u8, w[0], "ask")))) {
        try err.writeStreamingAll(io, usage_text);
        return 2;
    }
    const out = Io.File.stdout();
    var question: []const u8 = "";
    // Before each exit, so that the writer of the question never meets a closed pipe.
    if (!listens) {
        var buf: [4096]u8 = undefined;
        var in = Io.File.stdin().readerStreaming(io, &buf);
        question = try in.interface.allocRemaining(a, .limited(max_line));
    }
    if (!askm.has_sockets) {
        if (listens) try out.writeStreamingAll(io, "off boink cannot check on Windows who asks\n");
        return 1;
    }
    const game = Io.Dir.cwd().realPathFileAlloc(io, w[1], a) catch {
        try err.writeStreamingAll(io, try std.fmt.allocPrint(a, "boink ide: there is no folder {s}\n", .{w[1]}));
        return 2;
    };
    if (!listens) {
        const got = try ask(a, io, env, game, question, wait_s * std.time.ms_per_s);
        switch (got) {
            .answer => |text| {
                try out.writeStreamingAll(io, text);
                try out.writeStreamingAll(io, "\n");
                return 0;
            },
            .closed => return 1,
            .fault => |why| {
                try err.writeStreamingAll(io, try std.fmt.allocPrint(a, "boink ide: {s}\n", .{why}));
                return 2;
            },
        }
    }
    const gpa = std.heap.smp_allocator;
    const l = Listener.open(gpa, io, env, game, out) catch |e| {
        try out.writeStreamingAll(io, try std.fmt.allocPrint(a, "off {s}\n", .{switch (e) {
            error.AddressInUse => "another IDE has this folder open",
            else => @errorName(e),
        }}));
        return 1;
    };
    defer l.stop();
    try l.say("ready\n");
    var buf: [4096]u8 = undefined;
    var in = Io.File.stdin().readerStreaming(io, &buf);
    // The IDE closes the input when it ends, also when it crashes.
    while (try readLine(gpa, &in.interface)) |line| l.answer(line);
    return 0;
}

const Got = union(enum) { answer: []const u8, closed, fault: []const u8 };

fn ask(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, game: []const u8, question: []const u8, ms: u32) !Got {
    const path = askm.socketPath(a, io, env, game, "ide", false) catch return .closed;
    const stream = (try Io.net.UnixAddress.init(path)).connect(io) catch |e| switch (e) {
        // A socket with no listener is of an IDE that was killed.
        error.FileNotFound, error.ConnectionRefused => return .closed,
        else => return .{ .fault = @errorName(e) },
    };
    defer stream.close(io);
    if (!askm.isOurs(stream)) return .{ .fault = "another user has the socket of the IDE" };
    var write_buf: [4096]u8 = undefined;
    var writer = stream.writer(io, &write_buf);
    const no_answer: Got = .{ .fault = "the IDE closed before it gave an answer" };
    writer.interface.print("{d}\n", .{ms}) catch return no_answer;
    writer.interface.writeAll(try oneLine(a, question)) catch return no_answer;
    writer.interface.writeAll("\n") catch return no_answer;
    writer.interface.flush() catch return no_answer;
    var read_buf: [4096]u8 = undefined;
    var reader = stream.reader(io, &read_buf);
    const head = (readLine(a, &reader.interface) catch null) orelse return no_answer;
    const text = (readLine(a, &reader.interface) catch null) orelse return no_answer;
    return if (std.mem.eql(u8, head, "0")) .{ .answer = text } else .{ .fault = text };
}

/// JSON has a line end only between its tokens.
fn oneLine(a: std.mem.Allocator, text: []const u8) ![]const u8 {
    const line = try a.dupe(u8, std.mem.trim(u8, text, " \r\n\t"));
    for (line) |*c| if (c.* == '\n' or c.* == '\r') {
        c.* = ' ';
    };
    return line;
}

/// The next line without its end, in `gpa`. Null at the end of the input, also when it is inside a line.
fn readLine(gpa: std.mem.Allocator, r: *Io.Reader) !?[]const u8 {
    var out: Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    _ = try r.streamDelimiterLimit(&out.writer, '\n', .limited(max_line));
    const end = r.takeByte() catch |e| switch (e) {
        error.EndOfStream => return null,
        else => return e,
    };
    if (end != '\n') return error.StreamTooLong;
    return try out.toOwnedSlice();
}

const Listener = struct {
    gpa: std.mem.Allocator,
    io: Io,
    path: []const u8,
    server: Io.net.Server,
    out: Io.File,
    group: Io.Group = .init,
    /// Guards the fields below, and `out`.
    mutex: Io.Mutex = .init,
    changed: Io.Condition = .init,
    seq: u32 = 0,
    waits: [8]Wait = @splat(.{}),

    /// A question to the IDE. `n` is 0 when the place is free. `text` is in `gpa`.
    const Wait = struct { n: u32 = 0, text: ?[]const u8 = null };

    fn open(gpa: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, game: []const u8, out: Io.File) !*Listener {
        const at = try askm.listen(gpa, io, env, game, "ide");
        const l = try gpa.create(Listener);
        l.* = .{ .gpa = gpa, .io = io, .path = at.path, .server = at.server, .out = out };
        try l.group.concurrent(io, accept, .{l});
        return l;
    }

    fn stop(l: *Listener) void {
        l.group.cancel(l.io);
        l.server.deinit(l.io);
        Io.Dir.cwd().deleteFile(l.io, l.path) catch {};
        for (l.waits) |w| if (w.text) |t| l.gpa.free(t);
        l.gpa.free(l.path);
        l.gpa.destroy(l);
    }

    fn accept(l: *Listener) Io.Cancelable!void {
        while (true) {
            const stream = l.server.accept(l.io) catch |e| switch (e) {
                error.Canceled => return error.Canceled,
                else => {
                    try l.io.sleep(.fromMilliseconds(10), .awake);
                    continue;
                },
            };
            l.group.concurrent(l.io, conn, .{ l, stream }) catch stream.close(l.io);
        }
    }

    fn conn(l: *Listener, stream: Io.net.Stream) Io.Cancelable!void {
        defer stream.close(l.io);
        if (!askm.isOurs(stream)) return;
        var arena: std.heap.ArenaAllocator = .init(l.gpa);
        defer arena.deinit();
        const a = arena.allocator();
        var read_buf: [4096]u8 = undefined;
        var reader = stream.reader(l.io, &read_buf);
        const ms = std.fmt.parseInt(u32, (readLine(a, &reader.interface) catch return) orelse return, 10) catch return;
        const question = (readLine(a, &reader.interface) catch return) orelse return;
        const got = l.toIde(a, question, @min(ms, max_wait_s * std.time.ms_per_s)) catch |e| switch (e) {
            error.Canceled => return error.Canceled,
            else => Got{ .fault = @errorName(e) },
        };
        var write_buf: [4096]u8 = undefined;
        var writer = stream.writer(l.io, &write_buf);
        switch (got) {
            .answer => |text| writer.interface.print("0\n{s}\n", .{text}) catch return,
            .fault => |why| writer.interface.print("2\n{s}\n", .{why}) catch return,
            .closed => unreachable,
        }
        writer.interface.flush() catch return;
    }

    fn toIde(l: *Listener, a: std.mem.Allocator, question: []const u8, ms: u32) !Got {
        try l.mutex.lock(l.io);
        defer l.mutex.unlock(l.io);
        const w = for (&l.waits) |*w| {
            if (w.n == 0) break w;
        } else return .{ .fault = "too many questions wait for the IDE" };
        l.seq += 1;
        w.n = l.seq;
        defer {
            if (w.text) |t| l.gpa.free(t);
            w.* = .{};
        }
        try l.out.writeStreamingAll(l.io, try std.fmt.allocPrint(a, "{d} {s}\n", .{ w.n, question }));
        const deadline = (Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(ms), .clock = .awake } }).toDeadline(l.io);
        while (w.text == null) l.changed.waitTimeout(l.io, &l.mutex, deadline) catch |e| switch (e) {
            error.Timeout => return .{ .fault = "the IDE is open and gave no answer" },
            error.Canceled => return error.Canceled,
        };
        return .{ .answer = try a.dupe(u8, w.text.?) };
    }

    /// A line of the IDE, in `gpa`. An answer that nobody waits for is dropped.
    fn answer(l: *Listener, line: []const u8) void {
        defer l.gpa.free(line);
        const at = std.mem.indexOfScalar(u8, line, ' ') orelse return;
        const n = std.fmt.parseInt(u32, line[0..at], 10) catch return;
        l.mutex.lockUncancelable(l.io);
        defer l.mutex.unlock(l.io);
        for (&l.waits) |*w| if (n != 0 and w.n == n and w.text == null) {
            w.text = l.gpa.dupe(u8, line[at + 1 ..]) catch return;
            l.changed.broadcast(l.io);
        };
    }

    fn say(l: *Listener, text: []const u8) !void {
        l.mutex.lockUncancelable(l.io);
        defer l.mutex.unlock(l.io);
        try l.out.writeStreamingAll(l.io, text);
    }
};

const testing = std.testing;

/// An IDE in the test: what it writes is in the file `out`.
const Desk = struct {
    arena: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    env: std.process.Environ.Map,
    game: []const u8,
    out: Io.File,
    l: *Listener,

    fn open(d: *Desk) !void {
        d.arena = .init(std.heap.page_allocator);
        const a = d.arena.allocator();
        d.tmp = testing.tmpDir(.{});
        d.env = .init(a);
        d.game = try std.fmt.allocPrint(a, "/game/{s}", .{&d.tmp.sub_path});
        d.out = try d.tmp.dir.createFile(testing.io, "out", .{});
        d.l = try Listener.open(std.heap.smp_allocator, testing.io, &d.env, d.game, d.out);
    }

    fn close(d: *Desk) void {
        d.l.stop();
        d.out.close(testing.io);
        d.tmp.cleanup();
        d.arena.deinit();
    }

    fn asked(d: *Desk, question: []const u8, ms: u32) Io.Future(anyerror!Got) {
        return testing.io.concurrent(askAny, .{ d, question, ms }) catch unreachable;
    }

    fn askAny(d: *Desk, question: []const u8, ms: u32) anyerror!Got {
        return ask(std.heap.page_allocator, testing.io, &d.env, d.game, question, ms);
    }

    /// Wait until the IDE has these lines.
    fn has(d: *Desk, lines: []const u8) !void {
        for (0..500) |_| {
            const text = try d.tmp.dir.readFileAlloc(testing.io, "out", d.arena.allocator(), .limited(1 << 20));
            if (std.mem.eql(u8, text, lines)) return;
            try testing.io.sleep(.fromMilliseconds(10), .awake);
        }
        return error.NotThere;
    }

    fn reply(d: *Desk, line: []const u8) void {
        d.l.answer(std.heap.smp_allocator.dupe(u8, line) catch unreachable);
    }
};

test "each question gets the answer with its number" {
    if (!askm.has_sockets) return error.SkipZigTest;
    var d: Desk = undefined;
    try d.open();
    defer d.close();
    var one = d.asked("{\n\"do\": 1 }\n", 5000);
    try d.has("1 { \"do\": 1 }\n");
    var two = d.asked("{\"do\":2}", 5000);
    try d.has("1 { \"do\": 1 }\n2 {\"do\":2}\n");
    d.reply("3 no");
    d.reply("2 {\"b\":2}");
    d.reply("2 late");
    try testing.expectEqualStrings("{\"b\":2}", (try two.await(testing.io)).answer);
    d.reply("1 {\"a\":1}");
    try testing.expectEqualStrings("{\"a\":1}", (try one.await(testing.io)).answer);
}

test "an IDE that gives no answer, a second IDE, and no IDE" {
    if (!askm.has_sockets) return error.SkipZigTest;
    var d: Desk = undefined;
    try d.open();
    try testing.expectEqualStrings("the IDE is open and gave no answer", (try d.askAny("{}", 30)).fault);
    try testing.expectError(error.AddressInUse, Listener.open(std.heap.smp_allocator, testing.io, &d.env, d.game, d.out));
    var waits = d.asked("{}", 5000);
    try d.has("1 {}\n2 {}\n");
    d.l.stop();
    // Never `closed`: then atlas would write to the disk.
    try testing.expect((try waits.await(testing.io)) == .fault);
    try testing.expect((try d.askAny("{}", 30)) == .closed);
    d.l = try Listener.open(std.heap.smp_allocator, testing.io, &d.env, d.game, d.out);
    d.close();
}

test "a line of 1 MB" {
    if (!askm.has_sockets) return error.SkipZigTest;
    var d: Desk = undefined;
    try d.open();
    defer d.close();
    const long: []const u8 = try d.arena.allocator().alloc(u8, 1 << 20);
    @memset(@constCast(long), 'x');
    var got = d.asked("{}", 5000);
    try d.has("1 {}\n");
    d.reply(try std.fmt.allocPrint(d.arena.allocator(), "1 {s}", .{long}));
    try testing.expectEqualStrings(long, (try got.await(testing.io)).answer);
}
