//! What every host in Zig shares of the frame loop of core `Frame`: the time of a turn, the 200
//! words of `Frame.Raw.fixed`, the devices behind the input words, and the way of a command list.
//! No Roc, GPU, window or thread here, and no allocation. The web (platforms/web/www/game.js,
//! controls.js, devices.js) and Blitz (platforms/blitz/host/src) have code of their own.
//!
//! The vectors in tests/unit hold them all to the same words: `input_block.txt` (the block),
//! `frame_time.txt` (the time of the turns) and `frame_route.txt` (the lists).
//!
//! A turn of a host:
//!
//! ```
//! const time = clock.turn(source_ns, vsync, present_ns);
//! if (vsync) devices.readPads(&pads, time.now_ns);
//! var block: frame.Block = @splat(0);
//! frame.header(&block, .{ .time = time, ... });
//! devices.fill(&block, vsync, time.now_ns, view);
//! media.audio_state(media, time.now_ns, frame.audioWords(&block));
//! ... roc_frame ...
//! if (frame.route(list, !vsync, &sink)) the list goes to the GPU thread;
//! ```
pub const Clock = @import("clock.zig").Clock;
pub const Time = @import("clock.zig").Time;

pub const Block = fixed.Block;
pub const Header = fixed.Header;
pub const header = fixed.header;
pub const audioWords = fixed.audioWords;
pub const putBytes = fixed.putBytes;
pub const fixed = @import("fixed.zig");

pub const Devices = input.Devices;
pub const input = @import("input.zig");

pub const route = @import("route.zig").route;
pub const host_port = @import("route.zig").host_port;
pub const max_held = @import("route.zig").max_held;

/// For the tests of the hosts.
pub const vectors = @import("vectors.zig");

test {
    _ = @import("clock.zig");
    _ = fixed;
    _ = input;
    _ = @import("route.zig");
    _ = @import("vectors_test.zig");
}
