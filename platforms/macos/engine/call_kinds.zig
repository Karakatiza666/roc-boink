//! The kinds of `Host.call!` that `tasks.call` answers only in a task (NH1).
const std = @import("std");

/// The kinds of the in-task switch of `tasks.call`: off a task they stop the app. A kind
/// outside this list has no arm there, so it is `NotHere` (3) on or off a task.
pub fn runsInTask(kind: u32) bool {
    return switch (kind) {
        1...3, 10, 12, 13, 17, 40, 41, 45, 47, 50...56, 78, 80...82 => true,
        120...131, 136...138, 140...146, 149...154, 157...169, 180...188 => true,
        190...198, 200, 210...213, 220...226, 240 => true,
        else => false,
    };
}

test "a kind with no arm is not a task kind, so off a task it answers NotHere" {
    for ([_]u32{ 39, 148, 179, 189, 199, 209, 214, 227, 999 }) |kind| {
        try std.testing.expect(!runsInTask(kind));
    }
}

test "a kind that waits or that a task owns is a task kind" {
    for ([_]u32{ 1, 2, 56, 143, 160, 188, 198, 200, 226, 240 }) |kind| {
        try std.testing.expect(runsInTask(kind));
    }
}
