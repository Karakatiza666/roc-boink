//! The shape of `refuses` is adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
//! The URLs a page refuses, for the check host's console line (platforms/web/host/host.zig).
//! The page's rule is `refuses` of runtime.js and `View.refuses`; test/urls.txt holds all three.

const std = @import("std");

/// Whether a page must not have attribute `name` with value `v`: a `javascript:` URL, read as
/// the URL parser reads it (tabs and newlines dropped, leading controls and spaces stripped).
pub fn refuses(name: []const u8, v: []const u8) bool {
    for ([_][]const u8{ "href", "src", "action", "formaction", "xlink:href", "data" }) |n| {
        if (std.ascii.eqlIgnoreCase(n, name)) break;
    } else return false;
    const scheme = "javascript:";
    var k: usize = 0;
    for (v) |c| {
        if (c == 9 or c == 10 or c == 13 or (k == 0 and c <= 32)) continue;
        if (std.ascii.toLower(c) != scheme[k]) return false;
        k += 1;
        if (k == scheme.len) return true;
    }
    return false;
}

pub const Attribute = struct { name: []const u8, value: []const u8 };

/// The attributes with a value in the HTML of a template, as the engine writes it
/// (`name="value"`, no `"` or `>` in a value; a value keeps its escapes).
pub const Attributes = struct {
    html: []const u8,
    i: usize = 0,
    in_tag: bool = false,

    pub fn next(it: *Attributes) ?Attribute {
        while (it.i < it.html.len) : (it.i += 1) switch (it.html[it.i]) {
            '<' => it.in_tag = true,
            '>' => it.in_tag = false,
            '"' => if (it.in_tag) {
                const end = std.mem.indexOfScalarPos(u8, it.html, it.i + 1, '"') orelse return null;
                const value = it.html[it.i + 1 .. end];
                const before = std.mem.trimEnd(u8, it.html[0..it.i], "=");
                const space = std.mem.lastIndexOfAny(u8, before, " <") orelse 0;
                it.i = end + 1;
                return .{ .name = before[@min(space + 1, before.len)..], .value = value };
            },
            else => {},
        };
        return null;
    }
};

pub fn attributes(html: []const u8) Attributes {
    return .{ .html = html };
}

test "refuses: the table" {
    var lines = std.mem.tokenizeScalar(u8, @embedFile("test/urls.txt"), '\n');
    var n: usize = 0;
    while (lines.next()) |line| {
        if (line[0] == '#') continue;
        var f = std.mem.splitScalar(u8, line, ' ');
        const want = std.mem.eql(u8, f.next().?, "refuse");
        const name = f.next().?;
        var buf: [256]u8 = undefined;
        const value = std.Uri.percentDecodeBackwards(&buf, f.next() orelse "");
        std.testing.expectEqual(want, refuses(name, value)) catch |e| {
            std.debug.print("line: {s}\n", .{line});
            return e;
        };
        n += 1;
    }
    try std.testing.expect(n > 60);
}

test "attributes: those of the tags" {
    var it = attributes("<p>a=\"b\" <a href=\"x y\" hidden title=\"\">t</a><br id=\"k\">");
    for ([_][2][]const u8{ .{ "href", "x y" }, .{ "title", "" }, .{ "id", "k" } }) |w| {
        const a = it.next().?;
        try std.testing.expectEqualStrings(w[0], a.name);
        try std.testing.expectEqualStrings(w[1], a.value);
    }
    try std.testing.expectEqual(null, it.next());
}
