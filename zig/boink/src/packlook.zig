//! What `boink dev` reads of the pack index (`packs.index`, rocconstein's `Pack`, `format`) to
//! tell whether a running game can take changed packs in place (rocco's `Kit` in `boink dev`).
//! It cannot when the skeleton of a pack differs (`Kit` keeps the old pack), and it cannot for
//! the images of a pack: those that `words` takes are on the pages of the book, and boink
//! cannot tell which they are. Then the page loads again, so no old picture stays.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const FileHash = @import("file_hash.zig").FileHash;

const Pack = struct {
    /// The names of the assets, the models' joints and sockets, the clips' joints.
    layout: u64,
    /// The images, with the stored bytes of each sheet that has one. 0: no image.
    images: u64,
};

/// The packs of one index, by name.
pub const Look = std.StringArrayHashMapUnmanaged(Pack);

/// The version of the index that `look` reads. An index of another one gives `error.OtherFormat`.
pub const format = 6;

const Error = error{ BadIndex, OtherFormat } || Allocator.Error;

const Section = struct { file: u32, at: u64, len: u64 };

const Cursor = struct {
    bytes: []const u8,
    at: usize = 0,

    fn take(c: *Cursor, n: u64) Error![]const u8 {
        if (n > c.bytes.len - c.at) return error.BadIndex;
        defer c.at += @intCast(n);
        return c.bytes[c.at..][0..@intCast(n)];
    }

    fn word(c: *Cursor) Error!u32 {
        return std.mem.readInt(u32, (try c.take(4))[0..4], .little);
    }

    fn long(c: *Cursor) Error!u64 {
        return std.mem.readInt(u64, (try c.take(8))[0..8], .little);
    }

    fn str(c: *Cursor) Error![]const u8 {
        const n: u64 = try c.word();
        return (try c.take((n + 3) / 4 * 4))[0..@intCast(n)];
    }

    fn skip(c: *Cursor, words: u64) Error!void {
        _ = try c.take(words * 4);
    }

    fn section(c: *Cursor) Error!Section {
        const s: Section = .{ .file = try c.word(), .at = try c.long(), .len = try c.long() };
        // The decoded size and the codec.
        try c.skip(3);
        return s;
    }
};

/// The files of a pack are read from the first of `dirs` that has them.
fn openIn(io: Io, dirs: []const []const u8, a: Allocator, name: []const u8) ?Io.File {
    for (dirs) |dir| {
        const path = std.fs.path.join(a, &.{ dir, name }) catch return null;
        return Io.Dir.cwd().openFile(io, path, .{}) catch continue;
    }
    return null;
}

/// The packs of `index`, whose files are in `dirs` (the first that has a file wins).
pub fn look(a: Allocator, io: Io, index: []const u8, dirs: []const []const u8) Error!Look {
    var c: Cursor = .{ .bytes = index };
    // "RPAK", the version, the length.
    if (try c.word() != 0x4B415052) return error.BadIndex;
    if (try c.word() != format) return error.OtherFormat;
    if (try c.word() != index.len) return error.BadIndex;
    var out: Look = .empty;
    var packs = try c.word();
    while (packs > 0) : (packs -= 1) {
        var layout: FileHash = .init(0);
        var images: FileHash = .init(0);
        const name = try c.str();
        layout.update(std.mem.asBytes(&try c.word()));
        try c.skip(try c.word());
        var files: std.ArrayList([]const u8) = .empty;
        var n = try c.word();
        while (n > 0) : (n -= 1) {
            try c.skip(1);
            try files.append(a, try c.str());
            try c.skip(2);
        }
        // Blocks: pool, count, section.
        try c.skip(@as(u64, try c.word()) * 10);
        const Sheet = struct { size: []const u8, layers: []const Section, forms: []const u8 };
        var sheets: std.ArrayList(Sheet) = .empty;
        n = try c.word();
        while (n > 0) : (n -= 1) {
            const size = try c.take(12);
            var layers: std.ArrayList(Section) = .empty;
            var forms: std.ArrayList(u8) = .empty;
            var variants = try c.word();
            while (variants > 0) : (variants -= 1) {
                // Variant, format, levels.
                try forms.appendSlice(a, try c.take(12));
                var count = try c.word();
                while (count > 0) : (count -= 1) try layers.append(a, try c.section());
            }
            try sheets.append(a, .{ .size = size, .layers = layers.items, .forms = forms.items });
        }
        n = try c.word();
        while (n > 0) : (n -= 1) {
            // cx, cy, cz, radius, extent, kind, sheet, first vertex.
            try c.skip(8);
            const skinned = try c.word();
            // casts, first material, first joint.
            try c.skip(3);
            const joints = try c.word();
            // Reach and tint of the hero skin.
            try c.skip(2);
            // Levels of detail: first index, count, error, count of hero skin.
            try c.skip(@as(u64, try c.word()) * 4);
            const sockets = try c.word();
            try c.skip(@as(u64, sockets) * 8);
            for ([_]u32{ skinned, joints, sockets }) |x| layout.update(std.mem.asBytes(&x));
        }
        const count = try c.word();
        var used: std.ArrayList(u32) = .empty;
        n = count;
        while (n > 0) : (n -= 1) {
            const image = try c.take(24);
            images.update(image);
            const sheet = std.mem.readInt(u32, image[0..4], .little);
            if (std.mem.indexOfScalar(u32, used.items, sheet) == null) try used.append(a, sheet);
        }
        for (used.items) |k| {
            if (k >= sheets.items.len) return error.BadIndex;
            const sheet = sheets.items[k];
            images.update(sheet.size);
            images.update(sheet.forms);
            for (sheet.layers) |s| {
                if (s.file >= files.items.len or s.len > 1 << 28) return error.BadIndex;
                const file = openIn(io, dirs, a, files.items[s.file]) orelse return error.BadIndex;
                defer file.close(io);
                const bytes = try a.alloc(u8, @intCast(s.len));
                defer a.free(bytes);
                const got = file.readPositionalAll(io, bytes, s.at) catch return error.BadIndex;
                if (got != bytes.len) return error.BadIndex;
                images.update(bytes);
            }
        }
        // Sounds: section, length, mode.
        try c.skip(@as(u64, try c.word()) * 11);
        // Fonts.
        try c.skip(@as(u64, try c.word()) * 8);
        n = try c.word();
        while (n > 0) : (n -= 1) {
            // Seconds, loops.
            try c.skip(2);
            const joints = try c.word();
            layout.update(std.mem.asBytes(&joints));
            // Keys per second, first key, samples, extent.
            try c.skip(4);
            var markers = try c.word();
            while (markers > 0) : (markers -= 1) {
                _ = try c.str();
                try c.skip(1);
            }
        }
        // Data.
        try c.skip(@as(u64, try c.word()) * 8);
        try out.put(a, try a.dupe(u8, name), .{ .layout = layout.final(), .images = if (count == 0) 0 else images.final() });
    }
    if (c.at != index.len) return error.BadIndex;
    return out;
}

/// Why a game with `old` cannot take `new` in place: the pack and the reason. Null: it can.
pub fn reason(a: Allocator, old: *const Look, new: *const Look) Allocator.Error!?[]const u8 {
    for (old.keys(), old.values()) |name, before| {
        const after = new.get(name) orelse return try std.fmt.allocPrint(a, "pack {s} is gone", .{name});
        if (after.layout != before.layout) return try std.fmt.allocPrint(a, "pack {s}: its names, a skeleton or a socket differ", .{name});
        if (after.images != before.images) return try std.fmt.allocPrint(a, "pack {s}: its images differ, and those that `words` takes are not swapped in place", .{name});
    }
    // A new pack has nothing to swap.
    return null;
}

const Sample = struct {
    out: std.ArrayList(u8) = .empty,

    fn words(s: *Sample, a: Allocator, list: []const u32) !void {
        for (list) |x| {
            var le: [4]u8 = undefined;
            std.mem.writeInt(u32, &le, x, .little);
            try s.out.appendSlice(a, &le);
        }
    }

    /// One pack `p` with one file `t`, one sheet of one layer (4 bytes at 0 of `t`), one model
    /// of `joints` joints, `images` images, one sound, one clip.
    fn index(a: Allocator, joints: u32, images: u32, sound_at: u32) ![]const u8 {
        var s: Sample = .{};
        const p = std.mem.readInt(u32, "p\x00\x00\x00", .little);
        const t = std.mem.readInt(u32, "t\x00\x00\x00", .little);
        try s.words(a, &.{ 0x4B415052, format, 0, 1 });
        // Name, ids, no needs, one file, no blocks.
        try s.words(a, &.{ 1, p, 7, 0, 1, 0, 1, t, 4, 0, 0 });
        // Sheets.
        try s.words(a, &.{ 1, 2, 2, 1, 1, 0, 0, 1, 1, 0, 0, 0, 4, 0, 4, 0, 0 });
        // Models: one, with one level of detail and no socket.
        try s.words(a, &.{ 1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 0, joints, 0, 0, 1, 0, 3, 0, 3, 0 });
        try s.words(a, &.{images});
        for (0..images) |_| try s.words(a, &.{ 0, 0, 0, 0, 2, 2 });
        // Sounds, no fonts, one clip with no marker, no data.
        try s.words(a, &.{ 1, 0, sound_at, 0, 4, 0, 4, 0, 0, 0, 0, 0 });
        try s.words(a, &.{ 0, 1, 0, 1, joints, 0, 0, 1, 0, 0, 0 });
        std.mem.writeInt(u32, s.out.items[8..12], @intCast(s.out.items.len), .little);
        return s.out.items;
    }
};

test "look and reason: images and skeletons are not swapped, sounds are" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dirs: []const []const u8 = &.{try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path})};
    try tmp.dir.writeFile(io, .{ .sub_path = "t", .data = "aaaa" });
    const base = try look(a, io, try Sample.index(a, 4, 1, 0), dirs);
    try std.testing.expect(try reason(a, &base, &base) == null);
    const sound = try look(a, io, try Sample.index(a, 4, 1, 9), dirs);
    try std.testing.expect(try reason(a, &base, &sound) == null);
    const bone = try look(a, io, try Sample.index(a, 5, 1, 0), dirs);
    try std.testing.expectEqualStrings("pack p: its names, a skeleton or a socket differ", (try reason(a, &base, &bone)).?);
    try tmp.dir.writeFile(io, .{ .sub_path = "t", .data = "aaab" });
    const pixel = try look(a, io, try Sample.index(a, 4, 1, 0), dirs);
    try std.testing.expect(std.mem.startsWith(u8, (try reason(a, &base, &pixel)).?, "pack p: its images differ"));
    // A sheet that no image names: the texture of a model, which `Kit` swaps.
    const plain = try look(a, io, try Sample.index(a, 4, 0, 0), dirs);
    try tmp.dir.writeFile(io, .{ .sub_path = "t", .data = "aaac" });
    const texture = try look(a, io, try Sample.index(a, 4, 0, 0), dirs);
    try std.testing.expect(try reason(a, &plain, &texture) == null);
    var none: Look = .empty;
    try std.testing.expectEqualStrings("pack p is gone", (try reason(a, &base, &none)).?);
    try std.testing.expect(try reason(a, &none, &base) == null);
    const newer = try a.dupe(u8, try Sample.index(a, 4, 1, 0));
    newer[4] += 1;
    try std.testing.expectError(error.OtherFormat, look(a, io, newer, dirs));
    // A file that is not there, a cut index.
    const whole = try Sample.index(a, 4, 1, 0);
    try std.testing.expectError(error.BadIndex, look(a, io, whole, &.{}));
    try std.testing.expectError(error.BadIndex, look(a, io, whole[0 .. whole.len - 4], dirs));
}
