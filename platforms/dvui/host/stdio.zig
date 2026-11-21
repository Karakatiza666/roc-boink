//! Standard input and output off the UI thread (docs/gpu/DESIGN.md 4.3, kinds 10 and 11).
//!
//! - **stdin**: a reader thread (started by the first `readLine`) reads ahead into a bounded
//!   queue of lines (`max_lines` or `max_bytes`; at the limit it stops reading). `readLine`
//!   never waits: it gives a queued line, `eof`, or registers the waiter, which gets a
//!   `ready` completion when a line (or the end) arrives; the scheduler then calls `readLine`
//!   again. A canceled `read_line!` loses nothing: the line stays queued. Lines come without
//!   their line end (`\n` or `\r\n`); a last line without `\n` still counts.
//! - **stdout/stderr**: `print` appends the text and `\n` to one queue (so lines of both
//!   streams keep their order) and wakes the writer thread; it never waits. A blocked pipe
//!   stalls only the writer thread. `deinit` gives the writer `flush_timeout_ms` to finish.
const std = @import("std");
const completion = @import("completion.zig");
const linux = std.os.linux;
const Waiter = completion.Waiter;

pub const Options = struct {
    stdin_fd: i32 = 0,
    stdout_fd: i32 = 1,
    stderr_fd: i32 = 2,
    max_lines: usize = 1024,
    max_bytes: usize = 1 << 20,
    flush_timeout_ms: u64 = 2_000,
};

pub const Stream = enum { stdout, stderr };

pub const Line = union(enum) {
    /// Owned by the caller: free with `Stdio.freeLine`.
    line: []u8,
    eof,
    wait,
};

const Chunk = struct { fd: i32, bytes: []u8 };

pub const Stdio = struct {
    gpa: std.mem.Allocator,
    queue: *completion.Queue,
    opts: Options,

    // stdin (under `in_lock`)
    in_lock: completion.Lock = .{},
    lines: std.ArrayList([]u8) = .empty,
    lines_head: usize = 0,
    lines_bytes: usize = 0,
    in_eof: bool = false,
    in_waiter: ?Waiter = null,
    in_paused: bool = false,
    in_stop: bool = false,
    reader: ?std.Thread = null,
    in_efd: completion.EventFd,

    // stdout/stderr (under `out_lock`)
    out_lock: completion.Lock = .{},
    chunks: std.ArrayList(Chunk) = .empty,
    out_stop: bool = false,
    writer: std.Thread = undefined,
    writer_done: std.atomic.Value(bool) = .init(false),
    out_efd: completion.EventFd,
    /// Bytes the writer could not write (a closed pipe), for tests.
    dropped: std.atomic.Value(u64) = .init(0),

    /// `s` must not move afterwards. `gpa` must be thread-safe.
    pub fn init(s: *Stdio, gpa: std.mem.Allocator, queue: *completion.Queue, opts: Options) !void {
        s.* = .{ .gpa = gpa, .queue = queue, .opts = opts, .in_efd = try .init(), .out_efd = undefined };
        errdefer s.in_efd.deinit();
        s.out_efd = try .init();
        errdefer s.out_efd.deinit();
        s.writer = try std.Thread.spawn(.{ .stack_size = 1 << 20 }, writerMain, .{s});
    }

    /// Stop the reader, give the writer `flush_timeout_ms` to write what is queued, free.
    pub fn deinit(s: *Stdio) void {
        s.in_lock.lock();
        s.in_stop = true;
        s.in_lock.unlock();
        s.in_efd.signal();
        if (s.reader) |t| t.join();

        s.out_lock.lock();
        s.out_stop = true;
        s.out_lock.unlock();
        s.out_efd.signal();
        const until = nowMs() + s.opts.flush_timeout_ms;
        while (!s.writer_done.load(.acquire) and nowMs() < until) _ = s.in_efd.wait(10);
        if (s.writer_done.load(.acquire)) s.writer.join() else s.writer.detach(); // stuck in write(): leak it
        if (s.writer_done.load(.acquire)) {
            for (s.chunks.items) |c| s.gpa.free(c.bytes);
            s.chunks.deinit(s.gpa);
            s.out_efd.deinit();
        }
        for (s.lines.items[s.lines_head..]) |l| s.freeLine(l);
        s.lines.deinit(s.gpa);
        s.in_efd.deinit();
    }

    // ---------------------------------------------------------------- stdin

    /// The next line, `eof`, or `wait` (then `waiter` gets a `ready` completion). Never waits.
    pub fn readLine(s: *Stdio, waiter: Waiter) !Line {
        s.in_lock.lock();
        defer s.in_lock.unlock();
        if (s.reader == null and !s.in_eof) s.reader = try std.Thread.spawn(.{ .stack_size = 1 << 20 }, readerMain, .{s});
        if (s.lines_head < s.lines.items.len) {
            const l = s.lines.items[s.lines_head];
            s.lines_head += 1;
            s.lines_bytes -= l.len;
            if (s.lines_head == s.lines.items.len) {
                s.lines.clearRetainingCapacity();
                s.lines_head = 0;
            }
            if (s.in_paused and !s.fullLocked()) s.in_efd.signal();
            return .{ .line = l };
        }
        if (s.in_eof) return .eof;
        s.in_waiter = waiter;
        return .wait;
    }

    pub fn cancelRead(s: *Stdio) void {
        s.in_lock.lock();
        s.in_waiter = null;
        s.in_lock.unlock();
    }

    pub fn freeLine(s: *Stdio, l: []u8) void {
        if (l.len != 0) s.gpa.free(l);
    }

    fn fullLocked(s: *Stdio) bool {
        return s.lines.items.len - s.lines_head >= s.opts.max_lines or s.lines_bytes >= s.opts.max_bytes;
    }

    fn wakeLocked(s: *Stdio) void {
        if (s.in_waiter) |w| {
            s.in_waiter = null;
            s.queue.postOrStatus(w, completion.status.ready, 0, "", "");
        }
    }

    fn pushLine(s: *Stdio, raw: []const u8) !void {
        var l = raw;
        if (l.len != 0 and l[l.len - 1] == '\r') l = l[0 .. l.len - 1];
        const copy: []u8 = if (l.len == 0) &.{} else try s.gpa.dupe(u8, l);
        s.in_lock.lock();
        defer s.in_lock.unlock();
        s.lines.append(s.gpa, copy) catch |e| {
            s.freeLine(copy);
            return e;
        };
        s.lines_bytes += copy.len;
        s.wakeLocked();
    }

    fn readerMain(s: *Stdio) void {
        var partial: std.ArrayList(u8) = .empty;
        defer partial.deinit(s.gpa);
        var buf: [64 << 10]u8 = undefined;
        while (true) {
            s.in_lock.lock();
            const stop = s.in_stop;
            const full = s.fullLocked();
            s.in_paused = full;
            s.in_lock.unlock();
            if (stop) return;
            var fds = [_]linux.pollfd{
                .{ .fd = s.opts.stdin_fd, .events = if (full) 0 else linux.POLL.IN, .revents = 0 },
                .{ .fd = s.in_efd.fd, .events = linux.POLL.IN, .revents = 0 },
            };
            const prc = linux.poll(&fds, 2, -1);
            if (linux.errno(prc) != .SUCCESS) continue;
            if (fds[1].revents != 0) s.in_efd.consume();
            if (full or fds[0].revents == 0) continue;
            const rc = linux.read(s.opts.stdin_fd, &buf, buf.len);
            const e = linux.errno(rc);
            if (e == .INTR or e == .AGAIN) continue;
            if (e != .SUCCESS or rc == 0) break; // the end (or an error: the same for the app)
            var rest: []const u8 = buf[0..rc];
            while (std.mem.indexOfScalar(u8, rest, '\n')) |nl| {
                if (partial.items.len != 0) {
                    partial.appendSlice(s.gpa, rest[0..nl]) catch return s.endInput();
                    s.pushLine(partial.items) catch return s.endInput();
                    partial.clearRetainingCapacity();
                } else s.pushLine(rest[0..nl]) catch return s.endInput();
                rest = rest[nl + 1 ..];
            }
            partial.appendSlice(s.gpa, rest) catch return s.endInput();
        }
        if (partial.items.len != 0) s.pushLine(partial.items) catch {};
        s.endInput();
    }

    fn endInput(s: *Stdio) void {
        s.in_lock.lock();
        s.in_eof = true;
        s.wakeLocked();
        s.in_lock.unlock();
    }

    // ---------------------------------------------------------------- stdout, stderr

    /// Queue `text` and a line end. Never waits.
    pub fn print(s: *Stdio, stream: Stream, text: []const u8) !void {
        const bytes = try s.gpa.alloc(u8, text.len + 1);
        @memcpy(bytes[0..text.len], text);
        bytes[text.len] = '\n';
        const fd = switch (stream) {
            .stdout => s.opts.stdout_fd,
            .stderr => s.opts.stderr_fd,
        };
        s.out_lock.lock();
        s.chunks.append(s.gpa, .{ .fd = fd, .bytes = bytes }) catch |e| {
            s.out_lock.unlock();
            s.gpa.free(bytes);
            return e;
        };
        s.out_lock.unlock();
        s.out_efd.signal();
    }

    fn writerMain(s: *Stdio) void {
        defer s.writer_done.store(true, .release);
        var batch: std.ArrayList(Chunk) = .empty;
        defer batch.deinit(s.gpa);
        while (true) {
            s.out_lock.lock();
            std.mem.swap(std.ArrayList(Chunk), &batch, &s.chunks);
            const stop = s.out_stop;
            s.out_lock.unlock();
            for (batch.items) |c| {
                writeAll(c.fd, c.bytes) catch {
                    _ = s.dropped.fetchAdd(c.bytes.len, .monotonic);
                };
                s.gpa.free(c.bytes);
            }
            const had = batch.items.len != 0;
            batch.clearRetainingCapacity();
            if (stop and !had) return;
            if (!had) _ = s.out_efd.wait(-1);
        }
    }
};

fn writeAll(fd: i32, bytes: []const u8) !void {
    var off: usize = 0;
    while (off < bytes.len) {
        const rc = linux.write(fd, bytes[off..].ptr, bytes.len - off);
        switch (linux.errno(rc)) {
            .SUCCESS => off += rc,
            .INTR => continue,
            .AGAIN => {
                var fds = [_]linux.pollfd{.{ .fd = fd, .events = linux.POLL.OUT, .revents = 0 }};
                _ = linux.poll(&fds, 1, 1000);
            },
            else => return error.WriteFailed,
        }
    }
}

fn nowMs() u64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * 1000 + @as(u64, @intCast(ts.nsec)) / std.time.ns_per_ms;
}

test "stdin lines through a pipe, backpressure, cancel keeps the line; prints keep order" {
    const gpa = std.testing.allocator;
    var ev = try completion.EventFd.init();
    defer ev.deinit();
    var q = completion.Queue.init(gpa, ev.waker());
    defer q.deinit();

    var in_pipe: [2]i32 = undefined;
    var out_pipe: [2]i32 = undefined;
    try std.testing.expectEqual(@as(usize, 0), linux.pipe2(&in_pipe, .{ .CLOEXEC = true }));
    try std.testing.expectEqual(@as(usize, 0), linux.pipe2(&out_pipe, .{ .CLOEXEC = true }));
    defer _ = linux.close(in_pipe[0]);
    defer _ = linux.close(out_pipe[0]);

    var s: Stdio = undefined;
    try s.init(gpa, &q, .{ .stdin_fd = in_pipe[0], .stdout_fd = out_pipe[1], .stderr_fd = out_pipe[1], .max_lines = 3 });

    // Nothing yet: wait. Then a canceled wait: the line stays.
    try std.testing.expect(try s.readLine(.{ .task = 1, .seq = 1 }) == .wait);
    s.cancelRead();
    _ = linux.write(in_pipe[1], "a\r\nb\nc\nd\ne\nlast", 15);
    _ = linux.close(in_pipe[1]);
    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(gpa);
    var steps: usize = 0;
    while (true) : (steps += 1) {
        if (steps > 1000) return error.Timeout;
        switch (try s.readLine(.{ .task = 1, .seq = 2 })) {
            .line => |l| {
                try got.appendSlice(gpa, l);
                try got.append(gpa, '|');
                s.freeLine(l);
            },
            .eof => break,
            .wait => {
                _ = ev.wait(1000);
                var b = q.drain();
                while (b.next()) |c| q.destroy(c);
            },
        }
    }
    try std.testing.expectEqualStrings("a|b|c|d|e|last|", got.items);

    for (0..100) |i| {
        var buf: [16]u8 = undefined;
        try s.print(if (i % 2 == 0) .stdout else .stderr, try std.fmt.bufPrint(&buf, "{d}", .{i}));
    }
    s.deinit();
    _ = linux.close(out_pipe[1]);
    var out: [1024]u8 = undefined;
    var n: usize = 0;
    while (true) {
        const rc = linux.read(out_pipe[0], out[n..].ptr, out.len - n);
        if (rc == 0 or linux.errno(rc) != .SUCCESS) break;
        n += rc;
    }
    var want: std.ArrayList(u8) = .empty;
    defer want.deinit(gpa);
    for (0..100) |i| {
        var buf: [16]u8 = undefined;
        try want.appendSlice(gpa, try std.fmt.bufPrint(&buf, "{d}\n", .{i}));
    }
    try std.testing.expectEqualStrings(want.items, out[0..n]);
}
