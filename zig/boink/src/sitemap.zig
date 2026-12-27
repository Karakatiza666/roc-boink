//! The `origin` of a static export (E8, docs/design/static-export-design.md 2, 4.1, 4.7): the
//! canonical link of each rendered page and `sitemap.xml`. Both name a page by its full URL: the
//! origin, the base and the URL, with no trailing slash (but the root of a host, which is `/`).

const std = @import("std");
const Allocator = std.mem.Allocator;
const exportm = @import("export.zig");

/// `pages` with a canonical link at the end of each head that has none of its own. site.zig then
/// treats it as a head tag of the page: it takes the place of the shell's, and the router swaps it.
pub fn withCanonical(a: Allocator, origin: []const u8, base: []const u8, pages: []const exportm.Page) ![]const exportm.Page {
    const out = try a.dupe(exportm.Page, pages);
    for (out) |*p| {
        if (p.moved.len > 0 or try exportm.hasCanonical(a, p.html.head)) continue;
        var o: std.ArrayList(u8) = .empty;
        try o.appendSlice(a, p.html.head);
        if (o.items.len > 0 and o.items[o.items.len - 1] != '\n') try o.append(a, '\n');
        try o.appendSlice(a, "<link rel=\"canonical\" href=\"");
        try address(a, &o, origin, base, p.at.url);
        try o.appendSlice(a, "\" data-boink-head>\n");
        p.html.head = o.items;
    }
    return out;
}

/// `sitemap.xml`: each rendered page once (export.zig lets no URL be there two times). Null for
/// none: a sitemap with no URL is not valid.
pub fn sitemap(a: Allocator, origin: []const u8, base: []const u8, pages: []const exportm.Page) !?[]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n");
    var n: usize = 0;
    for (pages) |p| {
        if (p.moved.len > 0) continue;
        try o.appendSlice(a, "<url><loc>");
        try address(a, &o, origin, base, p.at.url);
        try o.appendSlice(a, "</loc></url>\n");
        n += 1;
    }
    if (n == 0) return null;
    try o.appendSlice(a, "</urlset>\n");
    return o.items;
}

/// The full URL of the page `url` (no base, percent-encoded by `Route.href`), ready for XML and
/// for an attribute in `"`.
fn address(a: Allocator, o: *std.ArrayList(u8), origin: []const u8, base: []const u8, url: []const u8) !void {
    const pre = if (std.mem.eql(u8, base, "/")) "" else base;
    // The home page of a site under a base is the base itself.
    const path = if (pre.len > 0 and std.mem.eql(u8, url, "/")) "" else url;
    try escape(a, o, origin);
    for ([_][]const u8{ pre, path }) |part| for (part) |c| {
        // What a path can have as it is; `%` starts an escape that is there already.
        if (std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "-._~!$&'()*+,;=:@/%", c) != null) {
            try escape(a, o, &.{c});
        } else try o.print(a, "%{X:0>2}", .{c});
    };
}

fn escape(a: Allocator, o: *std.ArrayList(u8), text: []const u8) !void {
    for (text) |c| switch (c) {
        '&' => try o.appendSlice(a, "&amp;"),
        '<' => try o.appendSlice(a, "&lt;"),
        '>' => try o.appendSlice(a, "&gt;"),
        '"' => try o.appendSlice(a, "&quot;"),
        '\'' => try o.appendSlice(a, "&apos;"),
        else => try o.append(a, c),
    };
}

// ---- tests ----

const testing = std.testing;

test "sitemap: the full URL of each rendered page, escaped, with no trailing slash" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const pages = [_]exportm.Page{
        .{ .at = .{ .url = "/" }, .path = "" },
        .{ .at = .{ .url = "/docs/a%20b%C3%BC&c'd" }, .path = "" },
        .{ .at = .{ .url = "/members" }, .path = "", .moved = "/login" },
    };
    try testing.expectEqualStrings(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n" ++
            "<url><loc>https://a.b/</loc></url>\n<url><loc>https://a.b/docs/a%20b%C3%BC&amp;c&apos;d</loc></url>\n</urlset>\n",
        (try sitemap(a, "https://a.b", "/", &pages)).?,
    );
    const based = (try sitemap(a, "http://a.b:8080", "/my docs/ü", &pages)).?;
    try testing.expect(std.mem.indexOf(u8, based, "<loc>http://a.b:8080/my%20docs/%C3%BC</loc>") != null);
    try testing.expect(std.mem.indexOf(u8, based, "<loc>http://a.b:8080/my%20docs/%C3%BC/docs/a%20b") != null);
    try testing.expect(try sitemap(a, "https://a.b", "/", pages[2..]) == null);
}

test "sitemap: the canonical link of a page, but not over its own one and not of a guarded page" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const own = "<link rel=\"Canonical\" href=\"/mine\" data-boink-head>\n";
    const meta = "<meta name=\"d\" content=\"<link rel=canonical>\" data-boink-head>\n";
    const got = try withCanonical(a, "https://a.b", "/s", &.{
        .{ .at = .{ .url = "/" }, .path = "" },
        .{ .at = .{ .url = "/x" }, .path = "", .html = .{ .head = meta } },
        .{ .at = .{ .url = "/y" }, .path = "", .html = .{ .head = own } },
        .{ .at = .{ .url = "/z" }, .path = "", .moved = "/x" },
    });
    try testing.expectEqualStrings("<link rel=\"canonical\" href=\"https://a.b/s\" data-boink-head>\n", got[0].html.head);
    try testing.expectEqualStrings(meta ++ "<link rel=\"canonical\" href=\"https://a.b/s/x\" data-boink-head>\n", got[1].html.head);
    try testing.expectEqualStrings(own, got[2].html.head);
    try testing.expectEqualStrings("", got[3].html.head);
}
