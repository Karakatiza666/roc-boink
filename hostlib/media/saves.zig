//! The saves of packages/core/Saves.roc on native hosts: one file for each name, in one folder.
//!
//! A write replaces the whole value or changes nothing, also when the process is killed: the bytes go
//! into a temporary file, onto the disk, and then the file gets the name of the save. So two processes
//! of a game can write at once, and one whole value wins.
//!
//! The name of a file is the SHA-256 of the name of the save, because names like `CON`, `a:b`, `..` or
//! 100 letters of 4 bytes are no file names, and some systems take `A` and `a` for one name. The file:
//!
//! | Bytes | Content |
//! | --- | --- |
//! | 8 | `BOINKSV1` |
//! | 4 | CRC-32 of the rest of the header and the name |
//! | 4 | CRC-32 of the value |
//! | 8 | the time of the write, milliseconds since 1970 UTC |
//! | 8 | the length of the value |
//! | 4 | the length of the name |
//! | | the name, then the value |
//!
//! Numbers are little-endian. One thread calls everything here.

const std = @import("std");
const sys = @import("sys.zig");
const Allocator = std.mem.Allocator;

/// The words of saves.js for a name that is refused. A spec compares them.
pub const bad_name = "core.Saves: a name is 1 to 100 characters, without a slash, backslash, tab or line break";

const magic = "BOINKSV1";
const header_len = 36;
const max_name = 4 * 100;
const extension = ".save";
const temporary = "tmp-";

pub const Error = sys.FileError || error{ NoFolder, Damaged };

pub fn message(e: Error) []const u8 {
    return switch (e) {
        error.NoFolder => "core.Saves: no folder for the saves",
        error.Damaged => "the file of the save is damaged",
        error.OutOfMemory => "out of memory",
        error.NoAccess => "no access to the files of the saves",
        error.NoSpace => "the disk is full",
        error.Busy => "another program uses the file of the save",
        error.NotFound, error.Exists, error.Failed => "the file of the save failed",
    };
}

pub fn isName(name: []const u8) bool {
    const count = std.unicode.utf8CountCodepoints(name) catch return false;
    return count >= 1 and count <= 100 and std.mem.findAny(u8, name, "/\\\t\r\n") == null;
}

pub const Saves = struct {
    gpa: Allocator,
    /// Null: the host has no place for saves.
    folder: ?[]const u8,
    count: u32 = 0,
    prepared: bool = false,
    /// For tests: a write stops before this step, as in a killed process.
    die_at: enum { never, half_written, written, renamed } = .never,

    pub fn read(s: *Saves, name: []const u8) Error![]u8 {
        const f = try s.open(name);
        defer f.close();
        var head: Head = undefined;
        try head.read(f);
        if (!std.mem.eql(u8, head.name(), name)) return error.Damaged;
        const value = try s.gpa.alloc(u8, @intCast(head.len));
        errdefer s.gpa.free(value);
        if (try f.readAt(value, header_len + head.name_len) != value.len) return error.Damaged;
        if (std.hash.Crc32.hash(value) != head.value_crc) return error.Damaged;
        return value;
    }

    pub fn write(s: *Saves, name: []const u8, value: []const u8) Error!void {
        const folder = s.folder orelse return error.NoFolder;
        try s.prepare(folder);
        var path_buf: [4096]u8 = undefined;
        const path = try pathOf(&path_buf, folder, name);
        var head: [header_len + max_name]u8 = undefined;
        const head_bytes = Head.write(&head, name, value);

        // Another process can take the name of a temporary file, or remove a file that has no lock yet.
        var tries: u32 = 0;
        while (true) : (tries += 1) {
            s.count += 1;
            var temporary_buf: [4096]u8 = undefined;
            const temporary_path = std.fmt.bufPrint(&temporary_buf, "{s}/" ++ temporary ++ "{d}-{d}", .{ folder, sys.processId(), s.count }) catch return error.Failed;
            const f = sys.File.create(temporary_path) catch |e| {
                if (e == error.Exists and tries < 100) continue;
                return e;
            };
            s.fill(f, head_bytes, value) catch |e| {
                if (e != error.Died) sys.remove(temporary_path) catch {};
                return if (e == error.Died) error.Failed else @errorCast(e);
            };
            replace(temporary_path, path) catch |e| {
                sys.remove(temporary_path) catch {};
                if (e == error.NotFound and tries < 100) continue;
                return e;
            };
            break;
        }
        if (s.die_at == .renamed) return error.Failed;
        try sys.syncFolder(folder);
    }

    fn fill(s: *Saves, f: sys.File, head: []const u8, value: []const u8) (sys.FileError || error{Died})!void {
        defer f.close();
        try f.write(head);
        if (s.die_at == .half_written) {
            try f.write(value[0 .. value.len / 2]);
            return error.Died;
        }
        try f.write(value);
        if (s.die_at == .written) return error.Died;
        try f.sync();
    }

    pub fn remove(s: *Saves, name: []const u8) Error!void {
        const folder = s.folder orelse return error.NoFolder;
        var buf: [4096]u8 = undefined;
        try sys.remove(try pathOf(&buf, folder, name));
        try sys.syncFolder(folder);
    }

    /// The text of `list!`: `NAME TAB BYTES TAB SAVED_MS` on each line, in the order of the bytes of the
    /// names. It leaves out damaged files.
    pub fn list(s: *Saves) Error![]u8 {
        const folder = s.folder orelse return error.NoFolder;
        var lines: std.ArrayList([]u8) = .empty;
        defer {
            for (lines.items) |line| s.gpa.free(line);
            lines.deinit(s.gpa);
        }
        var names = sys.Names.open(folder) catch |e| return if (e == error.NotFound) s.gpa.alloc(u8, 0) else e;
        defer names.close();
        while (names.next()) |file| {
            if (!std.mem.endsWith(u8, file, extension)) continue;
            var buf: [4096]u8 = undefined;
            const path = std.fmt.bufPrint(&buf, "{s}/{s}", .{ folder, file }) catch return error.Failed;
            // Another process can remove it now.
            const f = sys.File.open(path) catch continue;
            defer f.close();
            var head: Head = undefined;
            head.read(f) catch continue;
            // A copy of a file under another name is not a save.
            if (!std.mem.eql(u8, file, &fileOf(head.name()))) continue;
            const line = try std.fmt.allocPrint(s.gpa, "{s}\t{d}\t{d}", .{ head.name(), head.len, head.saved_ms });
            lines.append(s.gpa, line) catch |e| {
                s.gpa.free(line);
                return e;
            };
        }
        std.mem.sort([]u8, lines.items, {}, nameIsLess);
        return std.mem.join(s.gpa, "\n", lines.items);
    }

    fn open(s: *Saves, name: []const u8) Error!sys.File {
        const folder = s.folder orelse return error.NoFolder;
        var buf: [4096]u8 = undefined;
        return sys.File.open(try pathOf(&buf, folder, name));
    }

    /// Before the first write: make the folder, and remove what killed processes left in it.
    fn prepare(s: *Saves, folder: []const u8) Error!void {
        if (s.prepared and sys.isFolder(folder)) return;
        sys.makeFolders(folder) catch |e| return switch (e) {
            error.NoSpace, error.OutOfMemory => e,
            else => error.NoFolder,
        };
        var names = try sys.Names.open(folder);
        defer names.close();
        while (names.next()) |file| {
            if (!std.mem.startsWith(u8, file, temporary)) continue;
            var buf: [4096]u8 = undefined;
            sys.removeUnused(std.fmt.bufPrint(&buf, "{s}/{s}", .{ folder, file }) catch continue);
        }
        s.prepared = true;
    }
};

fn replace(from: []const u8, to: []const u8) sys.FileError!void {
    // Windows: another process that reads the save, or a virus scanner, stops the rename for a moment.
    for (0..20) |_| {
        sys.rename(from, to) catch |e| {
            if (!sys.windows or (e != error.Busy and e != error.NoAccess)) return e;
            sys.sleepMs(25);
            continue;
        };
        return;
    }
    return sys.rename(from, to);
}

fn nameIsLess(_: void, a: []u8, b: []u8) bool {
    return std.mem.lessThan(u8, a[0..std.mem.findScalar(u8, a, '\t').?], b[0..std.mem.findScalar(u8, b, '\t').?]);
}

const FileName = [64 + extension.len]u8;

fn fileOf(name: []const u8) FileName {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(name, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower) ++ extension.*;
}

fn pathOf(buf: []u8, folder: []const u8, name: []const u8) Error![]const u8 {
    return std.fmt.bufPrint(buf, "{s}/{s}", .{ folder, &fileOf(name) }) catch error.Failed;
}

const Head = struct {
    value_crc: u32,
    saved_ms: u64,
    len: u64,
    name_len: u32,
    name_buf: [max_name]u8,

    fn name(h: *const Head) []const u8 {
        return h.name_buf[0..h.name_len];
    }

    fn write(out: *[header_len + max_name]u8, for_name: []const u8, value: []const u8) []const u8 {
        out[0..8].* = magic.*;
        std.mem.writeInt(u32, out[12..16], std.hash.Crc32.hash(value), .little);
        std.mem.writeInt(u64, out[16..24], sys.dateMs(), .little);
        std.mem.writeInt(u64, out[24..32], value.len, .little);
        std.mem.writeInt(u32, out[32..36], @intCast(for_name.len), .little);
        @memcpy(out[header_len..][0..for_name.len], for_name);
        const all = out[0 .. header_len + for_name.len];
        std.mem.writeInt(u32, out[8..12], std.hash.Crc32.hash(all[12..]), .little);
        return all;
    }

    /// The header of a file whose length fits it.
    fn read(h: *Head, f: sys.File) Error!void {
        var bytes: [header_len + max_name]u8 = undefined;
        const n = try f.readAt(&bytes, 0);
        if (n < header_len or !std.mem.eql(u8, bytes[0..8], magic)) return error.Damaged;
        h.value_crc = std.mem.readInt(u32, bytes[12..16], .little);
        h.saved_ms = std.mem.readInt(u64, bytes[16..24], .little);
        h.len = std.mem.readInt(u64, bytes[24..32], .little);
        h.name_len = std.mem.readInt(u32, bytes[32..36], .little);
        if (h.name_len > n - header_len or h.name_len > max_name) return error.Damaged;
        if (std.hash.Crc32.hash(bytes[12 .. header_len + h.name_len]) != std.mem.readInt(u32, bytes[8..12], .little)) return error.Damaged;
        if (try f.size() -| (header_len + h.name_len) != h.len) return error.Damaged;
        @memcpy(h.name_buf[0..h.name_len], bytes[header_len..][0..h.name_len]);
        if (!isName(h.name())) return error.Damaged;
    }
};
