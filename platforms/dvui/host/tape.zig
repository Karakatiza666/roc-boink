//! A tape of core `Tape` in the spec host, for `BOINK_TAPE=FILE`: hostlib/tape has the order of the
//! replay, and tasks.zig asks it at each call of a task and at each turn. The program starts as on the
//! page of the recording, with the flags of the tape, and `host tape-play` plays the tape to its end.

const std = @import("std");
const replay = @import("host_tape");

const gpa = std.heap.c_allocator;

/// A task that waits for the tape, and its wait (`sched.wakeIf`).
pub const Wait = struct { task: u64, seq: u32 };
pub const Player = replay.Player(Wait);

var loaded = false;
var playing: ?Player = null;

/// Null with no tape. A file that is not a whole one ends the program.
pub fn player() ?*Player {
    if (!loaded) {
        loaded = true;
        load();
    }
    return if (playing) |*p| p else null;
}

fn load() void {
    const path = std.c.getenv("BOINK_TAPE") orelse return;
    const bytes = readFile(path) orelse fail(path, "cannot read it", .{});
    var contract: u32 = 0;
    const t = replay.parse(gpa, bytes, &contract) catch |e| switch (e) {
        error.NotATape => fail(path, "not a tape", .{}),
        error.OtherContract => fail(path, "tape contract {d}, this host plays contract 2", .{contract}),
        error.OutOfMemory => fail(path, "out of memory", .{}),
    };
    if (t.end == .cut or t.end == .damaged) fail(path, "the tape is {t} after {d} records", .{ t.end, t.records.items.len });
    playing = Player.init(gpa, t) catch fail(path, "out of memory", .{});
}

fn fail(path: [*:0]const u8, comptime why: []const u8, args: anytype) noreturn {
    std.debug.print("[tape] {s}: " ++ why ++ "\n", .{path} ++ args);
    std.process.exit(2);
}

/// The bytes of a tape, kept for the life of the process: the records borrow them.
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

/// The command list of turn `turn`, which the tape gave.
pub fn check(p: *Player, commands: []const u8, hash: u32) void {
    dump(commands, p.played);
    p.done(commands, hash);
}

/// For `BOINK_TAPE_DUMP=DIR`: the command list of each turn as the file DIR/TURN, to compare with
/// that of another host.
fn dump(commands: []const u8, turn: usize) void {
    const dir = std.c.getenv("BOINK_TAPE_DUMP") orelse return;
    var buf: [4096]u8 = undefined;
    const path = std.fmt.bufPrintSentinel(&buf, "{s}/{d}", .{ std.mem.span(dir), turn }, 0) catch return;
    const file = std.c.fopen(path, "wb") orelse fail(path, "cannot write it", .{});
    defer _ = std.c.fclose(file);
    _ = std.c.fwrite(commands.ptr, 1, commands.len, file);
}

/// Whether the tape has the limits of this GPU (kind 137).
pub const within = replay.within;
pub const fit = replay.fit;
