//! The region formats: `Io` kinds 200 to 209 (docs/gpu/DESIGN.md 5.3, design 0010).
//! No service is here yet, so each kind answers status 3.
const tasks = @import("tasks.zig");

/// `Host.call!` of this range, in a task.
pub fn call(_: u32, _: u64, _: []const u8, _: []const u8) tasks.Answer {
    return tasks.answer(3, 0, "region: " ++ tasks.not_here ++ " yet");
}
