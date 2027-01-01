//! The reader of a tape of core `Tape` (packages/core/Tape.roc has the layout), and the replay that
//! the spec hosts in Zig share: DVUI and the engines of macOS, iOS and Android. No Roc, window or
//! thread here. platforms/web/www/test-tape.js and platforms/blitz/host/src/tape.rs do the same.
//!
//! A replay keeps the order of the tape. A host with fibers uses `Player` so:
//!
//! ```
//! const number = player.ask(kind);                       a call of a task begins
//! if (player.form(number) != .taped) own = the call;     only then the host makes the call
//! const a = player.now(number) orelse {
//!     player.wait(number, token);
//!     park the task until `player.wake()` gives the token
//!     player.answer(number)
//! };                                                     what the task gets (`Answer.form` says how)
//! ... when no task can run: while (player.wake()) |token| run that task until it parks again;
//! if (player.turn()) |t| { roc_frame with t; player.done(command list); }
//! ```
//!
//! platforms/dvui/host/tasks.zig `tapedCall` does so.
const std = @import("std");

pub const word_count = 200;
const base_words = 37;
const frame_ns = 16_666_667;

/// How a replay answers a call: with its own answer, with that of the tape after it made the call, or
/// with that of the tape and no call.
pub const Form = enum(u8) { own, both, taped };

pub const Turn = struct {
    arrival: bool,
    /// 37 or 200: the words that the host of the recording gave. The others are 0.
    words: u32,
    fixed: [word_count]u32,
    /// `events`, `readbacks` and `mail`.
    lists: [3][]const u8,
    /// Of the command list.
    hash: u32,
};

pub const Answer = struct {
    number: u32,
    status: u16,
    form: Form,
    /// Of the own answer of the host of the recording, with `form` `own` (`hashOf`).
    hash: u32 = 0,
    num: u64 = 0,
    text: []const u8 = "",
    body: []const u8 = "",
};

pub const Record = union(enum) {
    turn: Turn,
    /// A call of a task, with its kind of `Io`.
    ask: u32,
    answer: Answer,
    /// A handler of the page ran.
    page,
};

/// `open`: whole, but the game stopped while it recorded.
pub const End = enum { whole, open, cut, damaged };

pub const Tape = struct {
    host: []const u8 = "",
    code: []const u8 = "",
    holds: u64 = 0,
    flags: []const u8 = "",
    records: std.ArrayList(Record) = .empty,
    end: End = .open,
};

const Reader = struct {
    b: []const u8,
    at: usize = 0,

    const Error = error{ Cut, Damaged };

    fn take(r: *Reader, n: u64) Error![]const u8 {
        if (n > r.b.len - r.at) return error.Cut;
        defer r.at += @intCast(n);
        return r.b[r.at..][0..@intCast(n)];
    }
    fn byte(r: *Reader) Error!u8 {
        return (try r.take(1))[0];
    }
    fn word(r: *Reader) Error!u32 {
        return std.mem.readInt(u32, (try r.take(4))[0..4], .little);
    }
    /// An unsigned LEB128 number of at most 10 bytes.
    fn number(r: *Reader) Error!u64 {
        var x: u64 = 0;
        for (0..10) |k| {
            const b = try r.byte();
            x |= std.math.shl(u64, b & 127, 7 * k);
            if (b < 128) return x;
        }
        return error.Damaged;
    }
    fn small(r: *Reader) Error!u32 {
        return std.math.cast(u32, try r.number()) orelse error.Damaged;
    }
    fn list(r: *Reader) Error![]const u8 {
        return r.take(try r.number());
    }
};

/// The input block, which most turns change by a rule: the frame, the times and the kind of the turn.
const Block = struct {
    words: [word_count]u32 = @splat(0),
    /// The gap of the last vsync turn that had one.
    vsync: u64 = 0,

    fn wide(b: *const Block, i: usize) u64 {
        return b.words[i] | @as(u64, b.words[i + 1]) << 32;
    }
    fn setWide(b: *Block, i: usize, x: u64) void {
        b.words[i] = @truncate(x);
        b.words[i + 1] = @truncate(x >> 32);
    }
    fn step(b: *Block, words: u32, gap: u64, arrival: bool) void {
        if (!arrival and gap > 0) b.vsync = gap;
        const now = b.wide(4) +% gap;
        b.words[0] = 1;
        b.words[1] = words;
        if (!arrival) b.setWide(2, b.wide(2) +% 1);
        b.setWide(4, now);
        b.setWide(6, now +% if (b.vsync > 0) b.vsync else frame_ns);
        b.setWide(8, gap);
        b.words[13] = if (arrival) b.words[13] +% 1 else 0;
    }
};

/// `mail` of contract 3: its own bytes, which are runs of those of the last `mail` and new ones, and
/// between them the bodies of answers as hex text.
const Mail = struct {
    gpa: std.mem.Allocator,
    /// Of each call: the body of its answer, until a `mail` refers to it.
    bodies: std.ArrayList(?[]const u8) = .empty,
    old: []const u8 = "",

    const Ref = struct { place: u64, body: []const u8 };

    fn read(m: *Mail, r: *Reader) (Reader.Error || error{OutOfMemory})![]const u8 {
        var refs: std.ArrayList(Ref) = .empty;
        defer refs.deinit(m.gpa);
        var left = try r.number();
        while (left > 0) : (left -= 1) {
            const place = try r.number();
            const after = try r.number();
            if (after >= m.bodies.items.len) return error.Damaged;
            const slot = &m.bodies.items[m.bodies.items.len - 1 - @as(usize, @intCast(after))];
            try refs.append(m.gpa, .{ .place = place, .body = slot.* orelse return error.Damaged });
            slot.* = null;
        }
        const size = try r.number();
        var own: std.ArrayList(u8) = .empty;
        while (own.items.len < size) {
            const at = own.items.len;
            const same = try r.number();
            if (same > @min(size, m.old.len) -| at) return error.Damaged;
            try own.appendSlice(m.gpa, m.old[@min(at, m.old.len)..][0..@intCast(same)]);
            const more = try r.number();
            if (more > size - own.items.len) return error.Damaged;
            try own.appendSlice(m.gpa, try r.take(more));
        }
        m.old = own.items;
        if (refs.items.len == 0) return own.items;
        var out: std.ArrayList(u8) = .empty;
        var rest: []const u8 = own.items;
        for (refs.items) |ref| {
            if (ref.place > rest.len) return error.Damaged;
            try out.appendSlice(m.gpa, rest[0..@intCast(ref.place)]);
            rest = rest[@intCast(ref.place)..];
            for (ref.body) |b| try out.appendSlice(m.gpa, &std.fmt.hex(b));
        }
        try out.appendSlice(m.gpa, rest);
        return out.items;
    }
};

const Flags = packed struct(u8) { arrival: bool, wide: bool, words: bool, events: bool, readbacks: bool, mail: bool, _: u2 };

/// The tape in `bytes`, which it borrows. `gpa` also has each `mail` of contract 3, until the end of `gpa`. `contract` gets the contract of a tape that has another one.
pub fn parse(gpa: std.mem.Allocator, bytes: []const u8, contract: *u32) error{ NotATape, OtherContract, OutOfMemory }!Tape {
    if (bytes.len < 8 or !std.mem.eql(u8, bytes[0..4], "tape")) return error.NotATape;
    contract.* = std.mem.readInt(u32, bytes[4..8], .little);
    if (contract.* != 2 and contract.* != 3) return error.OtherContract;
    var t: Tape = .{};
    read(gpa, bytes, contract.* == 3, &t) catch |e| switch (e) {
        error.Cut => t.end = .cut,
        error.Damaged => t.end = .damaged,
        error.OutOfMemory => return error.OutOfMemory,
    };
    return t;
}

fn read(gpa: std.mem.Allocator, bytes: []const u8, refers: bool, t: *Tape) (Reader.Error || error{OutOfMemory})!void {
    var r: Reader = .{ .b = bytes, .at = 8 };
    t.host = try r.list();
    t.code = try r.list();
    t.holds = try r.number();
    t.flags = try r.list();
    var block: Block = .{};
    var turns: u64 = 0;
    // Whether each call has its answer.
    var answered: std.ArrayList(bool) = .empty;
    defer answered.deinit(gpa);
    var mail: Mail = .{ .gpa = gpa };
    defer mail.bodies.deinit(gpa);
    while (r.at < bytes.len) {
        const tag = try r.byte();
        switch (tag) {
            0...63 => {
                try t.records.append(gpa, .{ .turn = try readTurn(&r, &block, @bitCast(tag), if (refers) &mail else null) });
                turns += 1;
            },
            128 => {
                const kind = try r.small();
                try answered.append(gpa, false);
                try mail.bodies.append(gpa, null);
                try t.records.append(gpa, .{ .ask = kind });
            },
            129 => {
                const after = try r.number();
                if (after >= answered.items.len) return error.Damaged;
                const number = answered.items.len - 1 - @as(usize, @intCast(after));
                if (answered.items[number]) return error.Damaged;
                const status = std.math.cast(u16, try r.number()) orelse return error.Damaged;
                var a: Answer = .{ .number = @intCast(number), .status = status, .form = switch (try r.byte()) {
                    0 => .own,
                    1 => .both,
                    2 => .taped,
                    else => return error.Damaged,
                } };
                if (a.form == .own) a.hash = try r.word() else {
                    a.num = try r.number();
                    a.text = try r.list();
                    a.body = try r.list();
                }
                answered.items[number] = true;
                if (a.form != .own) mail.bodies.items[number] = a.body;
                try t.records.append(gpa, .{ .answer = a });
            },
            130 => try t.records.append(gpa, .page),
            131 => {
                if (try r.number() != turns or r.at < bytes.len) return error.Damaged;
                t.end = .whole;
            },
            else => return error.Damaged,
        }
    }
}

fn readTurn(r: *Reader, block: *Block, flags: Flags, mail: ?*Mail) (Reader.Error || error{OutOfMemory})!Turn {
    const gap = try r.number();
    const words: u32 = if (flags.wide) word_count else base_words;
    block.step(words, gap, flags.arrival);
    if (flags.words) {
        var i: u64 = 0;
        for (0..try r.small()) |_| {
            i +|= try r.number();
            if (i >= word_count) return error.Damaged;
            const zigzag = try r.small();
            block.words[@intCast(i)] +%= (zigzag >> 1) ^ (0 -% (zigzag & 1));
            i += 1;
        }
    }
    return .{
        .arrival = flags.arrival,
        .words = words,
        .fixed = block.words,
        .lists = .{
            if (flags.events) try r.list() else "",
            if (flags.readbacks) try r.list() else "",
            if (!flags.mail) "" else if (mail) |m| try m.read(r) else try r.list(),
        },
        .hash = try r.word(),
    };
}

/// The hash of an own answer: its body, then its text.
pub fn hashOf(text: []const u8, body: []const u8) u32 {
    var h: std.hash.Fnv1a_32 = .init();
    h.update(body);
    h.update(text);
    return h.final();
}

/// The replay of a tape. `Token` names a parked task to the host.
pub fn Player(comptime Token: type) type {
    return struct {
        const Self = @This();

        gpa: std.mem.Allocator,
        tape: Tape,
        /// The next record.
        next: usize = 0,
        /// The calls on the tape before `next`, and those that the game made.
        passed: u32 = 0,
        asked: u32 = 0,
        given: usize = 0,
        played: usize = 0,
        waits: std.ArrayList(struct { number: u32, token: Token }) = .empty,
        /// Of each call on the tape: its kind and its answer.
        kinds: std.ArrayList(u32) = .empty,
        answers: std.ArrayList(?Answer) = .empty,
        /// Why the replay differs, or empty.
        differs: []const u8 = "",
        notes: std.ArrayList([]const u8) = .empty,
        page_at: ?usize = null,
        /// The turns that the tape gives before it stands still. Null: all.
        until: ?usize = null,
        /// The record of the last `looks`.
        looked: ?usize = null,
        /// The calls whose tasks are canceled.
        canceled: std.AutoHashMapUnmanaged(u32, void) = .empty,
        /// The files that the game opened: their id and path.
        paths: std.AutoHashMapUnmanaged(u64, []const u8) = .empty,

        pub fn init(gpa: std.mem.Allocator, tape: Tape) error{OutOfMemory}!Self {
            var p: Self = .{ .gpa = gpa, .tape = tape };
            for (tape.records.items) |r| switch (r) {
                .ask => |kind| {
                    try p.kinds.append(gpa, kind);
                    try p.answers.append(gpa, null);
                },
                .answer => |a| p.answers.items[a.number] = a,
                else => {},
            };
            return p;
        }

        fn say(p: *Self, comptime fmt: []const u8, args: anytype) []const u8 {
            return std.fmt.allocPrint(p.gpa, fmt, args) catch "out of memory";
        }

        pub fn differ(p: *Self, comptime fmt: []const u8, args: anytype) void {
            if (p.differs.len == 0) p.differs = p.say(fmt, args);
        }

        /// Something else that is not as in the recording. `why` told what differs lists each once.
        pub fn note(p: *Self, comptime fmt: []const u8, args: anytype) void {
            const text = p.say(fmt, args);
            for (p.notes.items) |n| if (std.mem.eql(u8, n, text)) return;
            p.notes.append(p.gpa, text) catch {};
        }

        /// Whether the calls of `kind` are on a tape. The recorder has the same list
        /// (platforms/web/www/tape.js `forms`).
        pub fn has(kind: u32) bool {
            return switch (kind) {
                1, 2, 5, 18, 19, 20...28, 70...82, 84, 105...109, 120...126, 128...138, 141, 143...146, 148, 149, 150, 152, 153, 154, 157, 158, 159 => true,
                else => false,
            };
        }

        /// The number of a call that begins.
        pub fn ask(p: *Self, kind: u32) u32 {
            defer p.asked += 1;
            if (p.asked < p.kinds.items.len and p.kinds.items[p.asked] != kind)
                p.differ("call {d} of the game is of kind {d}, on the tape of kind {d}", .{ p.asked, kind, p.kinds.items[p.asked] });
            return p.asked;
        }

        /// Null: the tape ends before the answer, so the call waits for ever.
        pub fn answer(p: *const Self, number: u32) ?Answer {
            return if (number < p.answers.items.len) p.answers.items[number] else null;
        }

        pub fn form(p: *const Self, number: u32) Form {
            return if (p.answer(number)) |a| a.form else .taped;
        }

        /// The task of call `number` parks. The host has its own answer, if the call needs one.
        pub fn wait(p: *Self, number: u32, token: Token) void {
            p.waits.append(p.gpa, .{ .number = number, .token = token }) catch p.differ("out of memory", .{});
        }

        /// The task of call `number` was canceled and waits no more.
        pub fn forget(p: *Self, number: u32) void {
            p.canceled.put(p.gpa, number, {}) catch p.differ("out of memory", .{});
            for (p.waits.items, 0..) |w, i| if (w.number == number) {
                _ = p.waits.swapRemove(i);
                return;
            };
        }

        /// Pass the marks of the page and the calls that the game has made.
        fn pass(p: *Self) ?*const Record {
            const records = p.tape.records.items;
            while (p.next < records.len) : (p.next += 1) switch (records[p.next]) {
                .page => p.page_at = p.given,
                .answer => |a| if (!p.canceled.contains(a.number)) return &records[p.next],
                .ask => {
                    // The records hold no numbers: a call that was passed is one less to make.
                    if (p.passed == p.asked) return &records[p.next];
                    p.passed += 1;
                },
                else => return &records[p.next],
            };
            return null;
        }
        /// The task that gets its answer next. The host calls it only when no task can run, so that
        /// a task goes on to its next call before anything else happens.
        pub fn wake(p: *Self) ?Token {
            const r = p.pass() orelse return null;
            if (r.* != .answer) return null;
            for (p.waits.items, 0..) |w, i| if (w.number == r.answer.number) {
                p.next += 1;
                return p.waits.swapRemove(i).token;
            };
            return null;
        }

        /// Whether the tape is at a call that no task has made, once for each such call. A task in `when!`
        /// may have to make it: the host of the recording also wakes those tasks at updates with no write.
        pub fn looks(p: *Self) bool {
            const r = p.pass() orelse return false;
            if (r.* != .ask or p.looked == p.next) return false;
            p.looked = p.next;
            return true;
        }

        /// The answer to call `number` when it is next: the task then goes on with no wait. A call
        /// that cannot wait has only this.
        pub fn now(p: *Self, number: u32) ?Answer {
            if (p.pass()) |r| if (r.* == .answer and r.answer.number == number) {
                p.next += 1;
                return r.answer;
            };
            return null;
        }

        /// The next turn, when all before it has happened. `done` ends it.
        pub fn turn(p: *Self) ?*const Turn {
            if (p.differs.len > 0 or p.played == p.until) return null;
            const r = p.pass() orelse return null;
            if (r.* != .turn) return null;
            p.next += 1;
            p.given += 1;
            return &r.turn;
        }

        /// Whether the tape stands still at `until`, with each answer before that turn given. The host
        /// can then click in the page or read the picture.
        pub fn stands(p: *Self) bool {
            if (p.played != p.until) return false;
            const r = p.pass() orelse return true;
            return r.* != .answer;
        }

        pub fn done(p: *Self, commands: []const u8, hash: u32) void {
            if (std.hash.Fnv1a_32.hash(commands) != hash) p.differ("turn {d}: the command list differs", .{p.played});
            p.played += 1;
        }

        /// The own answer `status`, `num`, `text`, `body` of call `number` of `kind`, whose arguments
        /// were `asked_num` and `asked_text`. It looks for files that are not those of the recording.
        pub fn own(p: *Self, number: u32, kind: u32, asked_num: u64, asked_text: []const u8, status: u16, num: u64, text: []const u8, body: []const u8) void {
            if (kind != 143 and kind != 144) return;
            const path = if (kind == 144) p.paths.get(asked_num) orelse return else std.mem.sliceTo(asked_text, '\t');
            if (path.len == 0) return;
            if (kind == 143 and status == 200) p.paths.put(p.gpa, num, p.gpa.dupe(u8, path) catch return) catch {};
            const a = p.answer(number) orelse return;
            if (a.form == .own and (a.status != status or a.hash != hashOf(text, body))) p.note("the asset {s} is not that of the recording", .{path});
        }

        /// The record that the replay waits for, for a message.
        pub fn waitsFor(p: *Self) []const u8 {
            const r = p.pass() orelse return "the end of the tape";
            return switch (r.*) {
                .ask => |kind| p.say("call {d}, of kind {d}", .{ p.asked, kind }),
                .answer => |a| p.say("the answer to call {d}, of kind {d}", .{ a.number, p.kinds.items[a.number] }),
                else => "the next turn",
            };
        }

        /// Why the replay is not the recording with `turns` turns, or null.
        pub fn why(p: *Self, turns: usize) ?[]const u8 {
            if (p.differs.len == 0 and p.played == turns) return null;
            var out: std.ArrayList(u8) = .empty;
            const first = if (p.differs.len > 0) p.differs else p.say("{d} turns of the tape were played, not {d}: it waits for {s}", .{ p.played, turns, p.waitsFor() });
            out.appendSlice(p.gpa, first) catch return first;
            for (p.notes.items) |n| out.appendSlice(p.gpa, p.say("; {s}", .{n})) catch return first;
            if (p.page_at) |t| out.appendSlice(p.gpa, p.say("; a handler of the page ran before turn {d}: a page changes the game with Frame.tell!", .{t})) catch return first;
            return out.items;
        }
    };
}

/// Whether each limit of `taped` ("NAME NUMBER" on each line) is one of the device with `own_limits`
/// too, so that the answer of the tape to kind 137 fits this device.
pub fn within(taped: []const u8, own_limits: []const u8) bool {
    var lines = std.mem.splitScalar(u8, taped, '\n');
    while (lines.next()) |line| {
        const name = std.mem.sliceTo(line, ' ');
        if (limit(own_limits, name) < limit(taped, name)) return false;
    }
    return true;
}

fn limit(lines: []const u8, name: []const u8) u64 {
    var it = std.mem.splitScalar(u8, lines, '\n');
    while (it.next()) |line| {
        const cut = std.mem.findScalar(u8, line, ' ') orelse continue;
        if (std.mem.eql(u8, line[0..cut], name)) return std.fmt.parseInt(u64, line[cut + 1 ..], 10) catch 0;
    }
    return 0;
}

/// The pixels of a sheet of core `TextRaster` with each text in its box of the tape. `own` and `taped`
/// are the sheets, `pixels` those of `own`, `px` the bytes of a pixel. Null: a damaged sheet.
pub fn fit(gpa: std.mem.Allocator, own: []const u8, pixels: []const u8, taped: []const u8, px: usize) error{OutOfMemory}!?[]u8 {
    const a = Sheet.of(own) orelse return null;
    const b = Sheet.of(taped) orelse return null;
    if (pixels.len != px * a.width * a.height) return null;
    const out = try gpa.alloc(u8, px * b.width * b.height);
    @memset(out, 0);
    for (0..@min(a.count, b.count)) |i| {
        const from = a.box(i);
        const to = b.box(i);
        for (0..to.h) |y| for (0..to.w) |x| {
            // Both boxes are measured from the pen, with y up.
            const sx = @as(i64, @intCast(x)) + to.left - from.left;
            const sy = @as(i64, @intCast(y)) + from.top - to.top;
            if (sx < 0 or sy < 0 or sx >= from.w or sy >= from.h) continue;
            const s = px * (a.width * (from.y + @as(usize, @intCast(sy))) + from.x + @as(usize, @intCast(sx)));
            const d = px * (b.width * (to.y + y) + to.x + x);
            if (s + px > pixels.len or d + px > out.len) continue;
            @memcpy(out[d..][0..px], pixels[s..][0..px]);
        };
    }
    return out;
}

const Sheet = struct {
    b: []const u8,
    width: usize,
    height: usize,
    count: usize,

    const Box = struct { x: usize, y: usize, w: usize, h: usize, left: i64, top: i64 };

    fn of(b: []const u8) ?Sheet {
        if (b.len < 20) return null;
        const s: Sheet = .{ .b = b, .width = at(b, 0), .height = at(b, 1), .count = at(b, 4) };
        // The host refuses a larger sheet.
        if (s.width > 8192 or s.height > 8192 or s.count > (b.len - 20) / 28) return null;
        return s;
    }
    fn at(b: []const u8, i: usize) u32 {
        return std.mem.readInt(u32, b[4 * i ..][0..4], .little);
    }
    fn box(s: Sheet, i: usize) Box {
        const k = 5 + 7 * i;
        return .{ .x = at(s.b, k), .y = at(s.b, k + 1), .w = @min(at(s.b, k + 2), 8192), .h = @min(at(s.b, k + 3), 8192), .left = pixel(at(s.b, k + 4)), .top = pixel(at(s.b, k + 5)) };
    }
    fn pixel(bits: u32) i64 {
        const f: f32 = @bitCast(bits);
        return if (@abs(f) < 1e6) @intFromFloat(@round(f)) else 0;
    }
};

test {
    _ = @import("tape_test.zig");
}
