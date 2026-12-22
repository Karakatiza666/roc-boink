//! `boink ios-retag sim|device APP.a` (docs/MOBILE_DEV_DESIGN.md 3.1): Roc has no iOS target,
//! so its `arm64mac` objects say macOS and Apple's linker refuses them in an iOS link. This
//! rewrites `LC_BUILD_VERSION` of each Mach-O object of the archive in place: the platform
//! (7 iOS simulator, 2 iOS device) and `minos` and `sdk` 17.0. An object with no
//! `LC_BUILD_VERSION` stays as it is (the linker takes it, with a warning).
const std = @import("std");

pub const usage = "usage: boink ios-retag sim|device APP.a\n";

/// The `PLATFORM_*` numbers of <mach-o/loader.h>.
pub const Slice = enum(u32) { device = 2, sim = 7 };

/// X.Y.Z as `xxxx.yy.zz`.
pub const MINOS: u32 = 17 << 16;

const MH_MAGIC_64: u32 = 0xfeedfacf;
const LC_BUILD_VERSION: u32 = 0x32;

/// `LC_VERSION_MIN_{MACOSX,IPHONEOS,TVOS,WATCHOS}`: the old form, with no platform to rewrite.
fn oldVersion(cmd: u32) bool {
    return cmd == 0x24 or cmd == 0x25 or cmd == 0x2f or cmd == 0x30;
}

pub const Count = struct { objects: usize = 0, tagged: usize = 0 };

pub const Error = error{ NotMachO, BadArchive, BadObject, OldVersionCommand };

/// Retags `data` (an ar archive, or one object) in place. On an error `data` can be partly
/// rewritten: write it back only after success.
pub fn retag(data: []u8, slice: Slice) Error!Count {
    var count: Count = .{};
    if (!std.mem.startsWith(u8, data, "!<arch>\n")) {
        try object(data, slice, &count);
    } else {
        var off: usize = 8;
        while (off + 60 <= data.len) {
            const hdr = data[off..][0..60];
            const size = std.fmt.parseInt(usize, std.mem.trim(u8, hdr[48..58], " "), 10) catch return error.BadArchive;
            if (size > data.len - off - 60) return error.BadArchive;
            var body = data[off + 60 ..][0..size];
            const name = std.mem.trim(u8, hdr[0..16], " ");
            // BSD form: the member's name is at the start of its body.
            if (std.mem.startsWith(u8, name, "#1/")) {
                const n = std.fmt.parseInt(usize, name[3..], 10) catch return error.BadArchive;
                if (n > body.len) return error.BadArchive;
                body = body[n..];
            }
            try object(body, slice, &count);
            off += 60 + size + (size & 1);
        }
    }
    if (count.objects == 0) return error.NotMachO;
    return count;
}

fn word(b: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, b[off..][0..4], .little);
}

/// One member; a member that is no 64-bit Mach-O object (a symbol table) is passed over.
fn object(obj: []u8, slice: Slice, count: *Count) Error!void {
    if (obj.len < 32 or word(obj, 0) != MH_MAGIC_64) return;
    count.objects += 1;
    var off: usize = 32;
    for (0..word(obj, 16)) |_| {
        if (off + 8 > obj.len) return error.BadObject;
        const cmd = word(obj, off);
        const size = word(obj, off + 4);
        if (size < 8 or size > obj.len - off) return error.BadObject;
        if (oldVersion(cmd)) return error.OldVersionCommand;
        if (cmd == LC_BUILD_VERSION) {
            if (size < 24) return error.BadObject;
            std.mem.writeInt(u32, obj[off + 8 ..][0..4], @backingInt(slice), .little);
            std.mem.writeInt(u32, obj[off + 12 ..][0..4], MINOS, .little);
            std.mem.writeInt(u32, obj[off + 16 ..][0..4], MINOS, .little);
            count.tagged += 1;
        }
        off += size;
    }
}

/// The subcommand: `args` are the words after `ios-retag`. The exit code; messages go to `err`.
pub fn main(gpa: std.mem.Allocator, io: std.Io, err: *std.ArrayList(u8), args: []const [:0]const u8) !u8 {
    const slice: ?Slice = if (args.len != 2) null else std.meta.stringToEnum(Slice, args[0]);
    if (slice == null) {
        try err.appendSlice(gpa, usage);
        return 2;
    }
    const path = args[1];
    const data = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(1 << 30)) catch |e| {
        try err.print(gpa, "boink ios-retag: cannot read {s}: {s}\n", .{ path, @errorName(e) });
        return 1;
    };
    defer gpa.free(data);
    _ = retag(data, slice.?) catch |e| {
        const why = switch (e) {
            error.NotMachO => "no 64-bit Mach-O object (give the archive of `boink build --target=arm64mac`)",
            error.BadArchive => "a damaged archive",
            error.BadObject => "a damaged Mach-O object",
            error.OldVersionCommand => "an object has LC_VERSION_MIN, which cannot be rewritten",
        };
        try err.print(gpa, "boink ios-retag: {s}: {s}\n", .{ path, why });
        return 1;
    };
    std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = data }) catch |e| {
        try err.print(gpa, "boink ios-retag: cannot write {s}: {s}\n", .{ path, @errorName(e) });
        return 1;
    };
    return 0;
}

const t = std.testing;

/// A Mach-O header with one load command of `cmd` (24 bytes: platform 1, minos 11.0, sdk 0).
fn testObject(cmd: u32) [56]u8 {
    var o: [56]u8 = @splat(0);
    for ([_][2]u32{ .{ 0, MH_MAGIC_64 }, .{ 16, 1 }, .{ 32, cmd }, .{ 36, 24 }, .{ 40, 1 }, .{ 44, 11 << 16 } }) |w| std.mem.writeInt(u32, o[w[0]..][0..4], w[1], .little);
    return o;
}

/// The archive member of `body` with the header name `name`.
fn member(gpa: std.mem.Allocator, out: *std.ArrayList(u8), name: []const u8, body: []const u8) !void {
    try out.print(gpa, "{s: <16}{s: <32}{d: <10}`\n", .{ name, "0", body.len });
    try out.appendSlice(gpa, body);
    if (body.len & 1 == 1) try out.append(gpa, '\n');
}

test "every tagged object of an archive gets the platform and the version" {
    var ar: std.ArrayList(u8) = .empty;
    defer ar.deinit(t.allocator);
    try ar.appendSlice(t.allocator, "!<arch>\n");
    try member(t.allocator, &ar, "__.SYMDEF", "odd"); // no object, and an odd size
    try member(t.allocator, &ar, "a.o", &testObject(LC_BUILD_VERSION));
    try member(t.allocator, &ar, "#1/4", "b.o\x00" ++ testObject(LC_BUILD_VERSION));
    try member(t.allocator, &ar, "c.o", &testObject(0x19)); // untagged
    const count = try retag(ar.items, .sim);
    try t.expectEqual(Count{ .objects = 3, .tagged = 2 }, count);
    var seen: usize = 0;
    var from: usize = 0;
    while (std.mem.indexOfPos(u8, ar.items, from, &.{ 0x32, 0, 0, 0, 24, 0, 0, 0 })) |at| : (from = at + 8) {
        try t.expectEqual(@as(u32, 7), word(ar.items, at + 8));
        try t.expectEqual(MINOS, word(ar.items, at + 12));
        try t.expectEqual(MINOS, word(ar.items, at + 16));
        seen += 1;
    }
    try t.expectEqual(@as(usize, 2), seen);
    _ = try retag(ar.items, .device);
    try t.expectEqual(@as(u32, 2), word(ar.items, std.mem.indexOf(u8, ar.items, &.{ 0x32, 0, 0, 0 }).? + 8));
}

test "what cannot be retagged is an error" {
    var old = testObject(0x24);
    try t.expectError(error.OldVersionCommand, retag(&old, .sim));
    var short = testObject(LC_BUILD_VERSION);
    std.mem.writeInt(u32, short[36..][0..4], 200, .little);
    try t.expectError(error.BadObject, retag(&short, .sim));
    var text = "no object".*;
    try t.expectError(error.NotMachO, retag(&text, .sim));
    var cut = "!<arch>\n".* ++ "a.o             0                               99        `\n".*;
    try t.expectError(error.BadArchive, retag(&cut, .sim));
}
