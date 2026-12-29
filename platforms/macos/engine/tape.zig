//! A tape of core `Tape` in a test run (boink_engine_test.h): hostlib/tape has the order of the replay,
//! tasks.zig asks it at each call of a task, and frame_loop.zig takes the turns from it. The release
//! library has none of it.
const std = @import("std");
const replay = @import("host_tape");
const engine = @import("root.zig");

/// A task that waits for the tape, and its wait (`sched.wakeIf`).
pub const Wait = struct { task: u64, seq: u32 };
pub const Player = replay.Player(Wait);

/// The tape and all that the player keeps.
var arena: std.heap.ArenaAllocator = .init(engine.heap);
var playing: ?Player = null;

/// Null with no tape.
pub fn player() ?*Player {
    return if (playing) |*p| p else null;
}

/// Before the start of the app. False: not a whole tape of this contract.
pub fn load(bytes: []const u8) bool {
    stop();
    const gpa = arena.allocator();
    var contract: u32 = 0;
    const own = gpa.dupe(u8, bytes) catch return false;
    const t = replay.parse(gpa, own, &contract) catch return false;
    if (t.end == .cut or t.end == .damaged) return false;
    playing = Player.init(gpa, t) catch return false;
    return true;
}

pub fn stop() void {
    playing = null;
    _ = arena.reset(.free_all);
}

/// Whether the tape has the limits of this GPU (kind 137).
pub const within = replay.within;
/// The texts of this host's fonts in the boxes of the tape (kind 149).
pub const fit = replay.fit;
