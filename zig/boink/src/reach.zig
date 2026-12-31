//! The pages of a folder with several programs. A folder can have a program for each platform, such as `app.roc`
//! and `android.roc`, and a page for one of them has elements that another platform does not have.
const std = @import("std");

/// A file of the app directory. `module`: its name in an import.
pub const File = struct { module: []const u8, src: []const u8 };

/// Whether the text of a `.roc` file is a program and not a module.
pub fn isApp(src: []const u8) bool {
    return std.mem.startsWith(u8, src, "app ") or std.mem.indexOf(u8, src, "\napp [") != null;
}

/// Whether the build of `app` leaves `page` out: another program of the folder uses it, and `app` does not. A page
/// that no program uses stays, so boink tells its mistakes before the first import.
/// `others`: the other programs. `files`: the pages and modules of the folder.
pub fn isForeign(a: std.mem.Allocator, app: []const u8, others: []const []const u8, files: []const File, page: []const u8) !bool {
    if (try reaches(a, app, files, page)) return false;
    for (others) |other| if (try reaches(a, other, files, page)) return true;
    return false;
}

/// Whether `page` is in the text `app` or in a file that it leads to. A module name anywhere in a text counts: a
/// template uses a component without an import.
fn reaches(a: std.mem.Allocator, app: []const u8, files: []const File, page: []const u8) !bool {
    const seen = try a.alloc(bool, files.len);
    @memset(seen, false);
    var texts: std.ArrayList([]const u8) = .empty;
    try texts.append(a, app);
    var i: usize = 0;
    while (i < texts.items.len) : (i += 1) for (files, seen) |f, *s| {
        if (s.* or !names(texts.items[i], f.module)) continue;
        if (std.mem.eql(u8, f.module, page)) return true;
        s.* = true;
        try texts.append(a, f.src);
    };
    return false;
}

/// Whether the word `module` is in `src`, not counting the lines that are comments.
fn names(src: []const u8, module: []const u8) bool {
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, std.mem.trimStart(u8, line, " \t"), "#")) continue;
        var from: usize = 0;
        while (std.mem.indexOfPos(u8, line, from, module)) |at| {
            from = at + module.len;
            if ((at == 0 or !isWord(line[at - 1])) and (from == line.len or !isWord(line[from]))) return true;
        }
    }
    return false;
}

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

test "a page of another program is foreign, and a page of no program is not" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const web = "app [main] {}\nimport Page\n";
    const phone = "app [main] {}\n# Not Page\nimport Screen\n";
    const files = [_]File{
        .{ .module = "Page", .src = "import Game\n<main><Panel /></main>" },
        .{ .module = "Panel", .src = "<progress></progress>" },
        .{ .module = "Phone", .src = "<column><Shared /></column>" },
        .{ .module = "Shared", .src = "" },
        .{ .module = "Screen", .src = "import Phone\nPages : I64\n" },
        .{ .module = "Game", .src = "Shared.x" },
        .{ .module = "Draft", .src = "<colum></colum>" },
    };
    for ([_]struct { page: []const u8, web: bool, phone: bool }{
        .{ .page = "Page", .web = false, .phone = true },
        .{ .page = "Panel", .web = false, .phone = true },
        .{ .page = "Phone", .web = true, .phone = false },
        .{ .page = "Shared", .web = false, .phone = false },
        .{ .page = "Draft", .web = false, .phone = false },
    }) |c| {
        try std.testing.expectEqual(c.web, try isForeign(arena.allocator(), web, &.{phone}, &files, c.page));
        try std.testing.expectEqual(c.phone, try isForeign(arena.allocator(), phone, &.{web}, &files, c.page));
    }
}
