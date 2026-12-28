//! The player of a tape of core `Tape` in the spec host, for `BOINK_TAPE=FILE`, as
//! platforms/blitz/host/src/tape.rs. The app takes no turn until `host tape-play`, so that the tasks
//! of its start end first. Then each turn takes the input of the next turn of the tape, and the hash
//! of its command list must be that of the tape. platforms/web/www/test-tape.js records a tape and
//! documents what it does not hold.

const std = @import("std");
const word_count = @import("host_frame").fixed.word_count;

const gpa = std.heap.c_allocator;

const magic = 0x6570_6174;
const head_bytes = 28;

pub const Turn = struct {
    fixed: [word_count]u32,
    /// `events`, `readbacks` and `mail`, in the bytes of the tape.
    lists: [3][]const u8,
    hash: u32,
};

var turns: std.ArrayList(Turn) = .empty;
var loaded = false;
var active = false;
var playing = false;
var given: usize = 0;
var played: usize = 0;
/// The first turn whose command list differs.
var differs: ?usize = null;

/// Whether there is a tape. A file that is not one ends the program.
pub fn present() bool {
    if (loaded) return active;
    loaded = true;
    const path = std.c.getenv("BOINK_TAPE") orelse return false;
    const bytes = readFile(path) orelse fail(path, "cannot read it");
    parse(bytes, &turns) catch fail(path, "not a whole tape of contract 1");
    active = true;
    return true;
}

fn fail(path: [*:0]const u8, why: []const u8) noreturn {
    std.debug.print("[tape] {s}: {s}\n", .{ path, why });
    std.process.exit(2);
}

/// The bytes of a tape, kept for the life of the process: the turns borrow them.
fn readFile(path: [*:0]const u8) ?[]const u8 {
    const file = std.c.fopen(path, "rb") orelse return null;
    defer _ = std.c.fclose(file);
    var all: std.ArrayList(u8) = .empty;
    var chunk: [1 << 16]u8 = undefined;
    while (true) {
        const n = std.c.fread(&chunk, 1, chunk.len, file);
        if (n == 0) return all.items;
        all.appendSlice(gpa, chunk[0..n]) catch return null;
    }
}

fn word(b: []const u8, at: usize) error{Cut}!u32 {
    if (at + 4 > b.len) return error.Cut;
    return std.mem.readInt(u32, b[at..][0..4], .little);
}

/// The turns of the tape `b`. A turn keeps the input words that it does not change.
pub fn parse(b: []const u8, out: *std.ArrayList(Turn)) !void {
    if (try word(b, 0) != magic or try word(b, 4) != 1) return error.NotATape;
    var at: usize = try word(b, 8);
    var fixed: [word_count]u32 = @splat(0);
    while (at < b.len) {
        const size: usize = try word(b, at);
        if (size < head_bytes or size > b.len - at) return error.Cut;
        const turn = b[at..][0..size];
        const changes: usize = try word(turn, 4);
        var p: usize = head_bytes;
        for (0..changes) |_| {
            const i = try word(turn, p);
            if (i >= word_count) return error.NoSuchWord;
            fixed[i] = try word(turn, p + 4);
            p += 8;
        }
        var lists: [3][]const u8 = undefined;
        for (&lists, 0..) |*list, k| {
            const n: usize = try word(turn, 8 + 4 * k);
            if (p > size or n > size - p) return error.Cut;
            list.* = turn[p..][0..n];
            p += std.mem.alignForward(usize, n, 4);
        }
        if (p != size) return error.Cut;
        try out.append(gpa, .{ .fixed = fixed, .lists = lists, .hash = try word(turn, 20) });
        at += size;
    }
}

/// The input of the next turn. Null: the tape does not play yet, or is at its end, and the app
/// takes no turn.
pub fn next() ?*const Turn {
    if (!playing or given == turns.items.len) return null;
    given += 1;
    return &turns.items[given - 1];
}

/// The command list of a turn that the tape gave.
pub fn check(commands: []const u8, hash: u32) void {
    dump(commands);
    if (std.hash.Fnv1a_32.hash(commands) != hash and differs == null) {
        std.debug.print("[tape] turn {d}: the command list differs\n", .{played});
        differs = played;
    }
    played += 1;
}

/// For `BOINK_TAPE_DUMP=DIR`: the command list of each turn as the file DIR/TURN, to compare with
/// that of another host.
fn dump(commands: []const u8) void {
    const dir = std.c.getenv("BOINK_TAPE_DUMP") orelse return;
    var buf: [4096]u8 = undefined;
    const path = std.fmt.bufPrintSentinel(&buf, "{s}/{d}", .{ std.mem.span(dir), played }, 0) catch return;
    const file = std.c.fopen(path, "wb") orelse fail(path, "cannot write it");
    defer _ = std.c.fclose(file);
    _ = std.c.fwrite(commands.ptr, 1, commands.len, file);
}

/// `host tape-play`. False with no tape.
pub fn play() bool {
    playing = present();
    return playing;
}

/// `host tape-turns N`: why it fails, or null.
pub fn expect(want: usize, buf: []u8) ?[]const u8 {
    if (!present()) return "no tape (BOINK_TAPE)";
    if (differs) |t| return std.fmt.bufPrint(buf, "turn {d} of the tape: the command list differs", .{t}) catch "a turn differs";
    if (played != want) return std.fmt.bufPrint(buf, "{d} turns of the tape were played, not {d}", .{ played, want }) catch "another count of turns";
    return null;
}

test "a turn keeps the words that it does not change, and a cut tape is refused" {
    var tape: std.ArrayList(u8) = .empty;
    defer tape.deinit(std.testing.allocator);
    const words = [_]u32{ magic, 1, 16, 0 } ++ [_]u32{ 44, 2, 0, 0, 0, 3, 0, 0, 1, 30, 7 } ++ [_]u32{ 36, 1, 0, 0, 0, 4, 0, 30, 9 };
    try tape.appendSlice(std.testing.allocator, std.mem.sliceAsBytes(&words));
    var out: std.ArrayList(Turn) = .empty;
    defer out.deinit(gpa);
    try parse(tape.items, &out);
    try std.testing.expectEqual(2, out.items.len);
    try std.testing.expectEqual(1, out.items[1].fixed[0]);
    try std.testing.expectEqual(9, out.items[1].fixed[30]);
    out.clearRetainingCapacity();
    try std.testing.expectError(error.Cut, parse(tape.items[0 .. tape.items.len - 1], &out));
}
