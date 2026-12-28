//! Tests of saves.zig in a temporary folder.

const std = @import("std");
const saves = @import("saves.zig");
const sys = @import("sys.zig");
const fuzz_rounds = @import("options").fuzz_rounds;
const Saves = saves.Saves;
const testing = std.testing;
const gpa = testing.allocator;

const Folder = struct {
    tmp: testing.TmpDir,
    buf: [200]u8 = undefined,
    len: usize = 0,

    /// A path of two folders that are not there yet.
    fn init() !Folder {
        var f: Folder = .{ .tmp = testing.tmpDir(.{ .iterate = true }) };
        f.len = (try std.fmt.bufPrint(&f.buf, ".zig-cache/tmp/{s}/app/saves", .{f.tmp.sub_path})).len;
        return f;
    }

    fn path(f: *const Folder) []const u8 {
        return f.buf[0..f.len];
    }

    fn count(f: *const Folder) !usize {
        var names = try sys.Names.open(f.path());
        defer names.close();
        var n: usize = 0;
        while (names.next()) |name| if (name[0] != '.') {
            n += 1;
        };
        return n;
    }
};

fn expectValue(s: *Saves, name: []const u8, want: []const u8) !void {
    const got = try s.read(name);
    defer gpa.free(got);
    try testing.expectEqualStrings(want, got);
}

/// The lines of the list without their times.
fn expectList(s: *Saves, want: []const u8) !void {
    const text = try s.list();
    defer gpa.free(text);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| if (line.len > 0) {
        const last = std.mem.findScalarLast(u8, line, '\t').?;
        const ms = try std.fmt.parseInt(u64, line[last + 1 ..], 10);
        try testing.expect(sys.dateMs() - ms < 60_000);
        try out.print(gpa, "{s};", .{line[0..last]});
    };
    try testing.expectEqualStrings(want, out.items);
}

test "write, read, list and remove" {
    var dir = try Folder.init();
    defer dir.tmp.cleanup();
    var s: Saves = .{ .gpa = gpa, .folder = dir.path() };
    try testing.expectError(error.NotFound, s.read("slot"));
    try testing.expectError(error.NotFound, s.remove("slot"));
    try expectList(&s, "");
    try s.write("slot", "hello");
    try expectValue(&s, "slot", "hello");
    try s.write("slot", "a longer value");
    try expectValue(&s, "slot", "a longer value");
    try s.write("empty", "");
    try expectValue(&s, "empty", "");
    try expectList(&s, "empty\t0;slot\t14;");
    // Another process sees the same.
    var other: Saves = .{ .gpa = gpa, .folder = dir.path() };
    try expectValue(&other, "slot", "a longer value");
    try s.remove("slot");
    try testing.expectError(error.NotFound, other.read("slot"));
    try expectList(&other, "empty\t0;");
    try testing.expectEqual(1, try dir.count());
}

test "names that are no file names are saves of their own" {
    var dir = try Folder.init();
    defer dir.tmp.cleanup();
    var s: Saves = .{ .gpa = gpa, .folder = dir.path() };
    const long = "\u{1f600}" ++ "\u{1f600}\u{1f600}\u{1f600}" ++ "x";
    const names = [_][]const u8{ "a", "A", ".", "..", "CON", "a:b", "a b", "tmp-1-1", "\u{ff5e}", "\u{1f600}", long, "x.save" };
    for (names) |name| try s.write(name, name);
    for (names) |name| try expectValue(&s, name, name);
    // The order of the UTF-8 bytes, which is not that of UTF-16 for the last three.
    try expectList(&s, ".\t1;..\t2;A\t1;CON\t3;a\t1;a b\t3;a:b\t3;tmp-1-1\t7;x.save\t6;\u{ff5e}\t3;\u{1f600}\t4;" ++ long ++ "\t17;");
}

test "which names are refused" {
    var hundred: [400]u8 = undefined;
    for (0..100) |i| hundred[4 * i ..][0..4].* = "\u{1f600}".*;
    try testing.expect(saves.isName(&hundred));
    try testing.expect(!saves.isName(&hundred ++ "x"));
    try testing.expect(saves.isName("a"));
    for ([_][]const u8{ "", "a/b", "a\\b", "a\tb", "a\nb", "a\rb", "\xff" }) |name| try testing.expect(!saves.isName(name));
}

test "a process that is killed during a write leaves the old or the new value" {
    var dir = try Folder.init();
    defer dir.tmp.cleanup();
    var s: Saves = .{ .gpa = gpa, .folder = dir.path() };
    try s.write("slot", "old");
    for ([_]@TypeOf(s.die_at){ .half_written, .written }) |step| {
        var killed: Saves = .{ .gpa = gpa, .folder = dir.path(), .count = 100 + s.count, .die_at = step };
        try testing.expectError(error.Failed, killed.write("slot", "new value"));
        try testing.expectEqual(2, try dir.count());
        try expectValue(&s, "slot", "old");
        try expectList(&s, "slot\t3;");
        // The next process removes the rest at its first write.
        var next: Saves = .{ .gpa = gpa, .folder = dir.path(), .count = 200 };
        try next.write("slot", "old");
        try testing.expectEqual(1, try dir.count());
    }
    var killed: Saves = .{ .gpa = gpa, .folder = dir.path(), .count = 300, .die_at = .renamed };
    try testing.expectError(error.Failed, killed.write("slot", "new value"));
    try expectValue(&s, "slot", "new value");
}

test "the temporary file of a write that runs stays" {
    var dir = try Folder.init();
    defer dir.tmp.cleanup();
    try sys.makeFolders(dir.path());
    var buf: [300]u8 = undefined;
    const path = try std.fmt.bufPrint(&buf, "{s}/tmp-7-1", .{dir.path()});
    const f = try sys.File.create(path);
    var s: Saves = .{ .gpa = gpa, .folder = dir.path() };
    try s.write("slot", "x");
    try testing.expectEqual(2, try dir.count());
    f.close();
    var next: Saves = .{ .gpa = gpa, .folder = dir.path() };
    try next.write("slot", "x");
    try testing.expectEqual(1, try dir.count());
}

/// The one file in the folder.
fn onlyFile(dir: *const Folder, buf: []u8) ![]const u8 {
    var names = try sys.Names.open(dir.path());
    defer names.close();
    while (names.next()) |name| if (name[0] != '.') return std.fmt.bufPrint(buf, "{s}/{s}", .{ dir.path(), name });
    return error.TestNoFile;
}

fn overwrite(path: []const u8, bytes: []const u8) !void {
    sys.remove(path) catch {};
    const f = try sys.File.create(path);
    defer f.close();
    try f.write(bytes);
}

test "a damaged file is an error of a read, and not in the list" {
    var dir = try Folder.init();
    defer dir.tmp.cleanup();
    var s: Saves = .{ .gpa = gpa, .folder = dir.path() };
    try s.write("slot", "0123456789");
    var buf: [400]u8 = undefined;
    const path = try onlyFile(&dir, &buf);
    var bytes: [100]u8 = undefined;
    const f = try sys.File.open(path);
    const len = try f.readAt(&bytes, 0);
    f.close();
    for (0..len) |n| {
        try overwrite(path, bytes[0..n]);
        try testing.expectError(error.Damaged, s.read("slot"));
        try expectList(&s, "");
    }
    try overwrite(path, bytes[0 .. len + 1]);
    try testing.expectError(error.Damaged, s.read("slot"));
    for (0..len) |i| {
        bytes[i] ^= 0x20;
        defer bytes[i] ^= 0x20;
        try overwrite(path, bytes[0..len]);
        try testing.expectError(error.Damaged, s.read("slot"));
    }
    // A write repairs it.
    try s.write("slot", "good");
    try expectValue(&s, "slot", "good");
}

test "random files in the folder do no harm" {
    var dir = try Folder.init();
    defer dir.tmp.cleanup();
    var s: Saves = .{ .gpa = gpa, .folder = dir.path() };
    try s.write("slot", "0123456789");
    var buf: [400]u8 = undefined;
    const path = try onlyFile(&dir, &buf);
    var good: [100]u8 = undefined;
    const f = try sys.File.open(path);
    const len = try f.readAt(&good, 0);
    f.close();
    var prng: std.Random.DefaultPrng = .init(3);
    const random = prng.random();
    for (0..fuzz_rounds / 20) |_| {
        var bytes = good;
        for (0..random.intRangeAtMost(usize, 1, 5)) |_| bytes[random.uintLessThan(usize, len)] = random.int(u8);
        // Repair the checksum of the header, so the numbers in it are read.
        const name_len = std.mem.readInt(u32, bytes[32..36], .little);
        if (name_len <= len - 36) std.mem.writeInt(u32, bytes[8..12], std.hash.Crc32.hash(bytes[12 .. 36 + name_len]), .little);
        try overwrite(path, bytes[0..random.uintAtMost(usize, bytes.len)]);
        if (s.read("slot")) |value| gpa.free(value) else |_| {}
        gpa.free(try s.list());
    }
}

test "no folder, and a folder that cannot be made" {
    var none: Saves = .{ .gpa = gpa, .folder = null };
    try testing.expectError(error.NoFolder, none.read("a"));
    try testing.expectError(error.NoFolder, none.write("a", ""));
    try testing.expectError(error.NoFolder, none.remove("a"));
    try testing.expectError(error.NoFolder, none.list());
    var blocked: Saves = .{ .gpa = gpa, .folder = "/dev/null/saves" };
    try testing.expectError(error.NoFolder, blocked.write("a", ""));
    try testing.expectError(error.NotFound, blocked.read("a"));
}

const Writer = struct {
    folder: []const u8,
    letter: u8,
    failed: bool = false,

    fn run(w: *Writer) void {
        var s: Saves = .{ .gpa = sys.heap, .folder = w.folder, .count = @as(u32, w.letter) * 1000 };
        const value = sys.heap.alloc(u8, 100_000 * @as(usize, w.letter - 'a' + 1)) catch return;
        defer sys.heap.free(value);
        @memset(value, w.letter);
        for (0..40) |_| s.write("slot", value) catch {
            w.failed = true;
        };
    }
};

test "two writers at once: each read is one whole value" {
    var dir = try Folder.init();
    defer dir.tmp.cleanup();
    var s: Saves = .{ .gpa = gpa, .folder = dir.path() };
    try s.write("slot", "first");
    var writers = [_]Writer{ .{ .folder = dir.path(), .letter = 'a' }, .{ .folder = dir.path(), .letter = 'b' } };
    var threads: [2]sys.Thread = undefined;
    for (&threads, &writers) |*t, *w| t.* = try .spawn(Writer, Writer.run, w);
    for (0..200) |_| {
        const value = try s.read("slot");
        defer gpa.free(value);
        if (std.mem.eql(u8, value, "first")) continue;
        try testing.expectEqual(100_000 * @as(usize, value[0] - 'a' + 1), value.len);
        try testing.expect(std.mem.allEqual(u8, value, value[0]));
    }
    for (threads) |t| t.join();
    for (writers) |w| try testing.expect(!w.failed);
    try testing.expectEqual(1, try dir.count());
}
