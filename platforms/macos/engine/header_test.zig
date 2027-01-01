//! The structs and constants of boink_engine.h that the host gives to the engine are those of
//! parts.zig, controls.zig, text.zig and the opener of hostlib/media.
const std = @import("std");
const c = @import("c");
const parts = @import("parts.zig");
const controls = @import("controls.zig");
const text = @import("text.zig");
const media_api = @import("media_api");
const tt = std.testing;

fn sameLayout(comptime C: type, comptime Z: type) !void {
    try tt.expectEqual(@sizeOf(C), @sizeOf(Z));
    try tt.expectEqual(@alignOf(C), @alignOf(Z));
    const names = @typeInfo(Z).@"struct".field_names;
    try tt.expectEqual(@typeInfo(C).@"struct".field_names.len, names.len);
    inline for (names) |name| {
        try tt.expectEqual(@offsetOf(C, name), @offsetOf(Z, name));
        try tt.expectEqual(@sizeOf(@FieldType(C, name)), @sizeOf(@FieldType(Z, name)));
    }
}

test "the structs have one layout" {
    try sameLayout(c.boink_host_parts, parts.Parts);
    try sameLayout(c.boink_text, text.Host);
    try sameLayout(c.boink_font, text.Font);
    try sameLayout(c.boink_opener, media_api.Opener);
    try sameLayout(c.boink_pad, controls.Pad);
}

test "the kinds of an input event" {
    inline for (std.enums.values(controls.What)) |what| {
        const name = comptime name: {
            var upper: [@tagName(what).len]u8 = undefined;
            break :name std.ascii.upperString(&upper, @tagName(what))[0..].*;
        };
        try tt.expectEqual(@field(c, "BOINK_INPUT_" ++ &name), @backingInt(what));
    }
    try tt.expectEqual(c.BOINK_HOST_PADS, parts.flag_pads);
    try tt.expectEqual(c.BOINK_NO_TIME, std.math.maxInt(u64));
}
