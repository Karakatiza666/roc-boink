//! What the host checks of the app's grants (core `App.grants`): the elements that take
//! files, and the redirects of an HTTP request. The guard in Roc (`Grant.guard`) checks the
//! host calls. `Host.grants!` gives the text once, before `init!`: a line for each grant
//! name, then a line `SCHEME://HOST:PORT` for each granted origin of HTTP. An app without
//! `grants` gives nothing, and everything is allowed.
//!
//! The host reads the text from any thread after it is set; an old copy (a dev reload
//! sets it again) is never freed, so a reader never sees freed memory.
const std = @import("std");

const gpa = std.heap.page_allocator;

var lines: ?[]const u8 = null;
var origin_lines: []const u8 = "";

pub fn set(text: []const u8) void {
    const copy = gpa.dupe(u8, text) catch @panic("oom");
    lines = copy;
    // The names have no "://", so the origins are the tail from the first line that has one.
    const scheme_at = std.mem.indexOf(u8, copy, "://") orelse {
        origin_lines = "";
        return;
    };
    const line_start = if (std.mem.lastIndexOfScalar(u8, copy[0..scheme_at], '\n')) |nl| nl + 1 else 0;
    origin_lines = copy[line_start..];
}

pub fn reset() void {
    lines = null;
    origin_lines = "";
}

fn granted(name: []const u8) bool {
    var it = std.mem.splitScalar(u8, lines orelse return true, '\n');
    while (it.next()) |line| if (std.mem.eql(u8, line, name)) return true;
    return false;
}

/// True when element `name` (the schema's name, or `boink:paste` and `boink:open`) takes
/// files and the grants do not list `files`: the host stops the app at its mount.
pub fn elementRefused(name: []const u8) bool {
    for ([_][]const u8{ "file-button", "drop-zone", "drag-source", "boink:paste", "boink:open" }) |e| {
        if (std.mem.eql(u8, name, e)) return !granted("files");
    }
    return false;
}

/// The granted origins of HTTP, a line each ("" for none).
pub fn origins() []const u8 {
    return origin_lines;
}

/// True when the app has no grants, or `url` is in a granted origin (`Grant.http`).
pub fn redirectAllowed(url: []const u8) bool {
    if (lines == null) return true;
    var buf: [512]u8 = undefined;
    const origin = originOf(url, &buf) orelse return false;
    var it = std.mem.splitScalar(u8, origin_lines, '\n');
    while (it.next()) |line| if (std.mem.eql(u8, line, origin)) return true;
    return false;
}

/// `SCHEME://HOST:PORT` of an http(s) URL in lower case, with the default port of the
/// scheme, as `Grant.origins` writes it; null when the URL has no such origin. The user
/// part of the authority is dropped.
fn originOf(url: []const u8, buf: []u8) ?[]const u8 {
    const sep = std.mem.indexOf(u8, url, "://") orelse return null;
    var scheme_buf: [5]u8 = undefined;
    if (sep > scheme_buf.len) return null;
    const scheme = std.ascii.lowerString(&scheme_buf, url[0..sep]);
    const default_port: u16 = if (std.mem.eql(u8, scheme, "https")) 443 else if (std.mem.eql(u8, scheme, "http")) 80 else return null;
    const rest = url[sep + 3 ..];
    const end = std.mem.indexOfAny(u8, rest, "/?#") orelse rest.len;
    var authority = rest[0..end];
    if (std.mem.lastIndexOfScalar(u8, authority, '@')) |at| authority = authority[at + 1 ..];
    // A port follows the last colon that is not inside the brackets of an IPv6 host.
    const bracket = std.mem.lastIndexOfScalar(u8, authority, ']') orelse 0;
    var host = authority;
    var port = default_port;
    if (std.mem.lastIndexOfScalar(u8, authority[bracket..], ':')) |colon| {
        host = authority[0 .. bracket + colon];
        port = std.fmt.parseInt(u16, authority[bracket + colon + 1 ..], 10) catch return null;
    }
    if (host.len == 0 or host.len > 400) return null;
    var host_buf: [400]u8 = undefined;
    return std.fmt.bufPrint(buf, "{s}://{s}:{d}", .{ scheme, std.ascii.lowerString(&host_buf, host), port }) catch null;
}

test "no grants: everything is allowed" {
    reset();
    try std.testing.expect(!elementRefused("file-button"));
    try std.testing.expect(redirectAllowed("https://anywhere.example/"));
    try std.testing.expectEqualStrings("", origins());
}

test "elements that take files need files" {
    defer reset();
    set("sqlite");
    try std.testing.expect(elementRefused("file-button"));
    try std.testing.expect(elementRefused("drop-zone"));
    try std.testing.expect(elementRefused("drag-source"));
    try std.testing.expect(elementRefused("boink:paste") and elementRefused("boink:open"));
    try std.testing.expect(!elementRefused("button"));
    set("sqlite\nfiles");
    try std.testing.expect(!elementRefused("file-button") and !elementRefused("drag-source"));
    set("");
    try std.testing.expect(elementRefused("drop-zone"));
}

test "a redirect stays in a granted origin" {
    defer reset();
    set("http\nfiles\nhttps://api.example.com:443\nhttp://[::1]:3000");
    try std.testing.expectEqualStrings("https://api.example.com:443\nhttp://[::1]:3000", origins());
    try std.testing.expect(redirectAllowed("https://API.example.com/next?x=1"));
    try std.testing.expect(redirectAllowed("https://user@api.example.com:443#a"));
    try std.testing.expect(redirectAllowed("http://[::1]:3000/x"));
    try std.testing.expect(!redirectAllowed("http://api.example.com/"));
    try std.testing.expect(!redirectAllowed("https://api.example.com:8443/"));
    try std.testing.expect(!redirectAllowed("https://api.example.com.evil.com/"));
    try std.testing.expect(!redirectAllowed("https://api.example.com@evil.com/"));
    try std.testing.expect(!redirectAllowed("ftp://api.example.com/"));
    try std.testing.expect(!redirectAllowed("not a url"));
}

test "grants with no http origin allow no redirect" {
    defer reset();
    set("files");
    try std.testing.expect(!redirectAllowed("https://api.example.com/"));
}
