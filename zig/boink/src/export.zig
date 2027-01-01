//! Static export (E5, docs/design/static-export-design.md 4.1, 7.1, 8): `boink build` of an app
//! with `.export` asks the export program (platforms/web/export.roc) for each page, and site.zig
//! writes a complete HTML file for each URL. Here: the talk with the program (`run`), the checks
//! of the URLs, the shell with a page in it (`Shell`), and the pattern of the URLs that have a
//! file (`pagesRe`). The program is built by a second boink beside the wasm (main.zig
//! `startExport`).
//!
//! | Message      | When                                                                         |
//! |--------------|------------------------------------------------------------------------------|
//! | EXPORT PAGE  | a value of `pages` whose URL is another page's, is there two times, or cannot be a file; two URLs whose file names are one on a system that does not tell upper from lower case; a name that Windows cannot hold |
//! | EXPORT CRASH | the render of a page crashes, or takes longer than `Options.time_ms`           |
//! | EXPORT TEXT  | a placeholder is left in a page (statichtml.zig `expand`): a fault of boink    |
//!
//! After a message no file of the site is written. EXPORT SITE and EXPORT HOST are in main.zig and
//! runner.zig: they are about `Build.roc`.

const std = @import("std");
const Io = std.Io;
const limitm = @import("limit.zig");
const Allocator = std.mem.Allocator;
const diagm = @import("diag.zig");
const hostsm = @import("hosts.zig");
const pluginm = @import("plugin.zig");
const statichtml = @import("statichtml.zig");
const routesm = @import("routes.zig");
const app_pathm = @import("app_path.zig");

/// A page as the program lists it (core `App.export`): its URL without the base, the directory
/// of its route, its value of `pages` as text, and the directory of the page that the URL opens.
pub const Listed = struct { url: []const u8, page: []const u8 = "", value: []const u8 = "", opens: []const u8 = "" };

/// The parts of a page's file. `title` is plain text, `head` and `body` are HTML.
pub const Rendered = struct { title: []const u8 = "", head: []const u8 = "", body: []const u8 = "" };

pub const Page = struct {
    at: Listed,
    /// The URL's path as names of files: `docs/a b` for `/docs/a%20b`; "" for `/`.
    path: []const u8,
    html: Rendered = .{},
    /// Where a guard sends the app: the file is the empty shell. "": the page shows.
    moved: []const u8 = "",
};

pub const Exported = struct {
    pages: []const Page,
    /// The not-found page, for `404.html`; null: `404.html` is the empty shell.
    lost: ?Rendered = null,
    /// The boot says which URLs have no file (routes.zig `pinned`).
    pinned: bool = false,
};

pub const Options = struct {
    /// The export program.
    exe: []const u8,
    app_dir: []const u8,
    /// Render the not-found page: the app has routes, and each with a parameter has `pages`.
    lost: bool = false,
    pinned: bool = false,
    /// The static text that the program does not have.
    parts: statichtml.Parts = .{},
    /// The time limit of one reply.
    time_ms: i64 = 60_000,
};

const Reply = struct {
    ok: bool,
    pages: []const Listed = &.{},
    title: []const u8 = "",
    head: []const u8 = "",
    body: []const u8 = "",
    moved: []const u8 = "",
    crash: ?[]const u8 = null,
    @"error": ?[]const u8 = null,
};

const Program = struct {
    a: Allocator,
    io: Io,
    child: std.process.Child,
    buf: Io.File.MultiReader.Buffer(2) = undefined,
    mr: Io.File.MultiReader = undefined,
    time_ms: i64,

    /// The reply to one request; `crash` also when the program gives none.
    fn ask(p: *Program, req: anytype) !Reply {
        p.child.stdin.?.writeStreamingAll(p.io, try pluginm.encode(p.a, req)) catch {};
        const deadline: Io.Timeout = (Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(p.time_ms), .clock = .awake } }).toDeadline(p.io);
        const out = p.mr.reader(0);
        while (true) {
            const have = out.buffered();
            if (std.mem.indexOfScalar(u8, have, '\n')) |nl| {
                const r = pluginm.decode(Reply, p.a, have[0..nl]) catch return .{ .ok = false, .crash = try std.fmt.allocPrint(p.a, "the export program gave no reply but\n\n    {s}", .{have[0..@min(nl, 200)]}) };
                out.toss(nl + 1);
                if (!r.ok and r.crash == null) return .{ .ok = false, .crash = r.@"error" orelse "" };
                return r;
            }
            p.mr.fill(64 << 10, deadline) catch |e| switch (e) {
                error.Timeout => return .{ .ok = false, .crash = try std.fmt.allocPrint(p.a, "no answer in {d} s", .{@divTrunc(p.time_ms, 1000)}) },
                error.EndOfStream => return .{ .ok = false, .crash = try std.fmt.allocPrint(p.a, "the export program ended with no answer. {s}", .{std.mem.trim(u8, p.mr.reader(1).buffered(), " \n")}) },
                else => return e,
            };
        }
    }
};

/// Every page of the program. Null after a message in `err`.
pub fn run(a: Allocator, io: Io, err: *std.ArrayList(u8), o: Options) !?Exported {
    var p: Program = .{ .a = a, .io = io, .time_ms = o.time_ms, .child = undefined };
    // A path with no `/` is looked up in PATH.
    const exe = try std.fs.path.resolveAlloc(a, &.{ try std.process.currentPathAlloc(io, a), o.exe });
    p.child = limitm.spawn(io, .{ .name = "the export program", .file = app_pathm.name }, .{ .argv = &.{exe}, .stdin = .pipe, .stdout = .pipe, .stderr = .pipe }) catch |e| {
        try err.print(a, "boink: cannot start the export program {s}: {s}\n", .{ o.exe, @errorName(e) });
        return null;
    };
    p.mr.init(a, io, p.buf.toStreams(), &.{ p.child.stdout.?, p.child.stderr.? });
    // It has nothing to save, so it needs no word to end. The kill comes first: on Windows
    // `deinit` waits for the reads of a live program, and they end only when it ends.
    defer {
        limitm.kill(io, &p.child);
        p.mr.deinit();
    }
    const say = struct {
        fn f(al: Allocator, ioo: Io, e: *std.ArrayList(u8), opt: Options, page: []const u8, title: []const u8, text: []const u8) !void {
            const file = if (page.len == 0) app_pathm.name else try std.fmt.allocPrint(al, "{s}/Page.boink", .{page});
            const src = Io.Dir.cwd().readFileAlloc(ioo, try std.fs.path.join(al, &.{ opt.app_dir, file }), al, .limited(16 << 20)) catch "";
            var d: diagm.Diag = .{ .gpa = al, .file = try routesm.shown(al, opt.app_dir, file), .src = src };
            // The values come from `pages`; a crash has no place.
            const at = if (std.mem.eql(u8, title, "EXPORT PAGE")) std.mem.indexOf(u8, src, "\npages") else null;
            if (d.report(if (at) |k| k + 1 else 0, title, "{s}", .{text}) == error.OutOfMemory) return error.OutOfMemory;
            try e.appendSlice(al, d.out.items);
        }
    }.f;
    const list = try p.ask(.{ .op = "pages" });
    if (list.crash) |text| {
        try say(a, io, err, o, "", "EXPORT CRASH", try std.fmt.allocPrint(a, "The list of the pages: {s}", .{text}));
        return null;
    }
    const pages = try a.alloc(Page, list.pages.len);
    for (list.pages, pages) |l, *g| g.* = .{ .at = l, .path = "" };
    var bad = false;
    for (try check(a, pages)) |x| {
        try say(a, io, err, o, x.page, "EXPORT PAGE", x.text);
        bad = true;
    }
    if (bad) return null;
    for (pages) |*g| {
        const r = try p.ask(.{ .op = "render", .url = g.at.url });
        if (r.crash) |text| {
            try say(a, io, err, o, g.at.page, "EXPORT CRASH", try std.fmt.allocPrint(a, "{s}: {s}", .{ g.at.url, text }));
            return null;
        }
        g.moved = r.moved;
        g.html = .{ .title = r.title, .head = r.head, .body = try o.parts.expand(a, r.body) orelse {
            try say(a, io, err, o, g.at.page, "EXPORT TEXT", try std.fmt.allocPrint(a, "{s}: {s}", .{ g.at.url, no_text }));
            return null;
        } };
    }
    var out: Exported = .{ .pages = pages, .pinned = o.pinned };
    if (o.lost) {
        const r = try p.ask(.{ .op = "not_found", .url = "/404" });
        if (r.crash) |text| {
            try say(a, io, err, o, "", "EXPORT CRASH", try std.fmt.allocPrint(a, "The not-found page, for 404.html: {s}", .{text}));
            return null;
        }
        // A guard of the root layout: the empty shell.
        if (r.moved.len == 0) out.lost = .{ .title = r.title, .head = r.head, .body = try o.parts.expand(a, r.body) orelse {
            try say(a, io, err, o, "", "EXPORT TEXT", "The not-found page, for 404.html: " ++ no_text);
            return null;
        } };
    }
    return out;
}

const no_text = "boink did not find the text of a static part of the page, so it would be published without it. This is a fault of boink: please report it.";

const Problem = struct { page: []const u8, text: []const u8 };

/// A file or directory of the site, as the page `page` needs it.
const Claim = struct { name: []const u8, is_file: bool, page: *const Page };

/// The pages whose URL cannot be a file of its own, and `path` of the others. The answer is the
/// same on each system: a site that Linux can hold and macOS or Windows cannot is refused too.
fn check(a: Allocator, pages: []Page) ![]const Problem {
    var out: std.ArrayList(Problem) = .empty;
    // Each file and directory of the pages before, by `foldCase` of its path.
    var claims: std.StringHashMapUnmanaged(Claim) = .empty;
    next: for (pages) |*p| {
        const l = p.at;
        const what = if (l.value.len == 0) "This page" else try std.fmt.allocPrint(a, "The value `{s}` of `pages`", .{l.value});
        if (!std.mem.eql(u8, l.page, l.opens)) {
            try out.append(a, .{ .page = l.page, .text = if (l.opens.len == 0)
                try std.fmt.allocPrint(a, "{s} has the URL {s}, which no page answers.", .{ what, l.url })
            else
                try std.fmt.allocPrint(a, "{s} has the URL {s}, which is the page {s}.", .{ what, l.url, l.opens }) });
            continue;
        }
        p.path = (try filePath(a, l.url)) orelse {
            try out.append(a, .{ .page = l.page, .text = try std.fmt.allocPrint(a, "{s} has the URL {s}, which cannot be the name of a file: a segment is empty, `.` or `..`, has a `/` or a DEL character, or is longer than 200 bytes.", .{ what, l.url }) });
            continue;
        };
        var segments = std.mem.splitScalar(u8, std.mem.trimStart(u8, l.url, "/"), '/');
        while (segments.next()) |seg| if (try windowsRefusal(a, std.Uri.percentDecodeInPlace(try a.dupe(u8, seg)))) |why| {
            try out.append(a, .{ .page = l.page, .text = try std.fmt.allocPrint(a, "{s} has the URL {s}, whose part `{s}` cannot be a file name on Windows: {s}. Change the value or rename the route.", .{ what, l.url, seg, why }) });
            continue :next;
        };
        for (try sitePaths(a, p.path)) |f| {
            var end: usize = 0;
            while (end < f.len) : (end += 1) {
                end = std.mem.indexOfScalarPos(u8, f, end, '/') orelse f.len;
                const new: Claim = .{ .name = f[0..end], .is_file = end == f.len, .page = p };
                const got = try claims.getOrPut(a, try foldCase(a, new.name));
                if (!got.found_existing) {
                    got.value_ptr.* = new;
                    continue;
                }
                const old = got.value_ptr.*;
                const same_name = std.mem.eql(u8, old.name, new.name);
                // Pages share their directories.
                if (same_name and !old.is_file and !new.is_file) continue;
                const q = old.page.at;
                const kind = if (new.is_file) "file" else "directory";
                const old_kind = if (old.is_file) "file" else "directory";
                try out.append(a, .{ .page = l.page, .text = if (std.mem.eql(u8, q.url, l.url))
                    try std.fmt.allocPrint(a, "{s} has the URL {s}, and so has the value `{s}`. Give each URL one time.", .{ what, l.url, q.value })
                else if (!same_name)
                    try std.fmt.allocPrint(a, "{s} has the URL {s}, whose {s} {s} differs only in case from the {s} {s} of {s}. macOS and Windows take them for one name. Rename one of them.", .{ what, l.url, kind, new.name, old_kind, old.name, q.url })
                else if (old.is_file and new.is_file)
                    try std.fmt.allocPrint(a, "{s} has the URL {s}, whose file {s} is the file of {s}. Rename one of them.", .{ what, l.url, new.name, q.url })
                else
                    try std.fmt.allocPrint(a, "{s} has the URL {s}, whose {s} {s} is a {s} of {s}. One name cannot be both. Rename one of them.", .{ what, l.url, kind, new.name, old_kind, q.url }) });
                continue :next;
            }
        }
    }
    return out.items;
}

/// `/docs/a%20b` as a path of files: `docs/a b`. Null: a segment cannot be a name on any system.
fn filePath(a: Allocator, url: []const u8) !?[]const u8 {
    if (std.mem.eql(u8, url, "/")) return "";
    var o: std.ArrayList(u8) = .empty;
    var it = std.mem.splitScalar(u8, if (url.len > 0 and url[0] == '/') url[1..] else url, '/');
    while (it.next()) |seg| {
        const name = std.Uri.percentDecodeInPlace(try a.dupe(u8, seg));
        if (name.len == 0 or name.len > 200 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return null;
        for (name) |c| if (c == 0x7f or c == '/') return null;
        if (o.items.len > 0) try o.append(a, '/');
        try o.appendSlice(a, name);
    }
    return o.items;
}

const windows_devices = [_][]const u8{ "CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9" };

/// Why Windows cannot hold a file or directory of this name; null: it can.
fn windowsRefusal(a: Allocator, name: []const u8) !?[]const u8 {
    if (!std.unicode.utf8ValidateSlice(name)) return "it is not UTF-8";
    for (name) |c| {
        if (c < 0x20) return "it has a control character";
        if (std.mem.indexOfScalar(u8, "<>:\"|?*\\", c) != null) return try std.fmt.allocPrint(a, "it has the character `{c}`", .{c});
    }
    if (std.mem.endsWith(u8, name, " ")) return "it ends with a space";
    if (std.mem.endsWith(u8, name, ".")) return "it ends with a dot";
    // A device name stays one with an extension, and with spaces before it: `nul .txt`.
    const stem = std.mem.trimEnd(u8, name[0 .. std.mem.indexOfScalar(u8, name, '.') orelse name.len], " ");
    for (windows_devices) |device| if (std.ascii.eqlIgnoreCase(stem, device)) return try std.fmt.allocPrint(a, "{s} is the name of a device", .{device});
    return null;
}

/// A path (UTF-8) with each character in upper case, by the table of NTFS that Zig's std has:
/// two names that are equal here are one file on Windows and on a usual macOS disk.
fn foldCase(a: Allocator, path: []const u8) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    var it = std.unicode.Utf8View.initUnchecked(path).iterator();
    while (it.nextCodepoint()) |c| {
        const upper: u21 = if (c <= std.math.maxInt(u16)) std.os.windows.toUpperWtf16(@intCast(c)) else c;
        var bytes: [4]u8 = undefined;
        const n = std.unicode.wtf8Encode(upper, &bytes) catch unreachable;
        try o.appendSlice(a, bytes[0..n]);
    }
    return o.items;
}

/// The files of a page: hosts look for `x.html` or for `x/index.html`.
pub fn sitePaths(a: Allocator, path: []const u8) ![]const []const u8 {
    if (path.len == 0) return try a.dupe([]const u8, &.{"index.html"});
    return try a.dupe([]const u8, &.{ try std.fmt.allocPrint(a, "{s}.html", .{path}), try std.fmt.allocPrint(a, "{s}/index.html", .{path}) });
}

// ---- the shell ----

/// The mark of a file that the host sends for a URL with no file: `404.html` and the page of a
/// rewrite. The boot reads it (site.zig `bootText`).
pub const lost_mark = "<meta name=\"boink-404\">\n";

/// Where a page's parts go in a shell.
pub const Shell = struct {
    text: []const u8,
    /// The text of `<title>`, and the content of the element with `id="app"`.
    title: ?[2]usize,
    app: [2]usize,
    /// The `</head>`.
    head: usize,

    /// Null: the element with `id="app"` has no end tag.
    pub fn of(text: []const u8) ?Shell {
        const head = std.ascii.findIgnoreCasePos(text, 0, "</head>") orelse return null;
        const title: ?[2]usize = blk: {
            const open = tagAt(text[0..head], 0, "<title") orelse break :blk null;
            const from = (std.mem.indexOfScalarPos(u8, text, open, '>') orelse break :blk null) + 1;
            break :blk .{ from, std.ascii.findIgnoreCasePos(text[0..head], from, "</title") orelse break :blk null };
        };
        const id = std.mem.indexOf(u8, text, "id=\"app\"") orelse std.mem.indexOf(u8, text, "id='app'") orelse return null;
        const open = std.mem.lastIndexOfScalar(u8, text[0..id], '<') orelse return null;
        var e = open + 1;
        while (e < text.len and (std.ascii.isAlphanumeric(text[e]) or text[e] == '-')) e += 1;
        const name = text[open + 1 .. e];
        if (name.len == 0) return null;
        const from = tagEnd(text, id) orelse return null;
        // The end tag of the same depth.
        var depth: usize = 1;
        var at = from;
        while (std.mem.indexOfScalarPos(u8, text, at, '<')) |p| {
            if (std.mem.startsWith(u8, text[p..], "<!--")) {
                at = (std.mem.indexOfPos(u8, text, p + 4, "-->") orelse return null) + 3;
                continue;
            }
            at = p + 1;
            const close = at < text.len and text[at] == '/';
            const n = at + @intFromBool(close);
            if (n + name.len > text.len or !std.ascii.eqlIgnoreCase(text[n .. n + name.len], name)) continue;
            if (n + name.len < text.len and (std.ascii.isAlphanumeric(text[n + name.len]) or text[n + name.len] == '-')) continue;
            if (!close) {
                depth += 1;
                continue;
            }
            depth -= 1;
            if (depth == 0) return .{ .text = text, .title = title, .app = .{ from, p }, .head = head };
        }
        return null;
    }

    /// The shell for pages with these `heads`: a tag of the shell that one of them replaces has
    /// `data-boink-head` too, as theirs. The router takes the tags with that mark out and puts those
    /// of the next page's file in, so a page with no description of its own gets the shell's back.
    pub fn sharing(s: Shell, a: Allocator, heads: []const []const u8) !Shell {
        var theirs: std.StringHashMapUnmanaged(void) = .empty;
        for (heads) |h| for (try headTags(a, h)) |t| try theirs.put(a, t.key, {});
        var o: std.ArrayList(u8) = .empty;
        var at: usize = 0;
        for (try headTags(a, s.text[0..s.head])) |t| if (theirs.contains(t.key)) {
            // After the name of the element.
            const e = t.from + (if (t.link) "<link".len else "<meta".len);
            try o.appendSlice(a, s.text[at..e]);
            try o.appendSlice(a, " data-boink-head");
            at = e;
        };
        if (at == 0) return s;
        try o.appendSlice(a, s.text[at..]);
        return of(o.items).?;
    }

    /// The file of a page. Without a title of its own it has the shell's, and so with each tag of the
    /// head: a `<meta>` of the page takes the place of the shell's one with the same name.
    pub fn page(s: Shell, a: Allocator, r: Rendered, marked: bool) ![]const u8 {
        const own = try headTags(a, r.head);
        // What goes from the head of the shell, in its order: replaced tags, and the title's text.
        var cuts: std.ArrayList([2]usize) = .empty;
        for (try headTags(a, s.text[0..s.head])) |t| for (own) |x| if (std.mem.eql(u8, t.key, x.key)) {
            // Its line too, when nothing else is on it.
            const line = (t.from == 0 or s.text[t.from - 1] == '\n') and s.text[t.to] == '\n';
            try cuts.append(a, .{ t.from, t.to + @intFromBool(line) });
            break;
        };
        const titled = r.title.len > 0 and s.title != null;
        if (titled) {
            var k: usize = 0;
            while (k < cuts.items.len and cuts.items[k][0] < s.title.?[0]) k += 1;
            try cuts.insert(a, k, s.title.?);
        }
        var o: std.ArrayList(u8) = .empty;
        var at: usize = 0;
        for (cuts.items) |c| {
            try o.appendSlice(a, s.text[at..c[0]]);
            if (titled and c[0] == s.title.?[0]) try escape(a, &o, r.title);
            at = c[1];
        }
        try o.appendSlice(a, s.text[at..s.head]);
        if (r.title.len > 0 and s.title == null) {
            try o.appendSlice(a, "<title>");
            try escape(a, &o, r.title);
            try o.appendSlice(a, "</title>\n");
        }
        if (r.head.len > 0) {
            try o.appendSlice(a, r.head);
            if (r.head[r.head.len - 1] != '\n') try o.append(a, '\n');
        }
        if (marked) try o.appendSlice(a, lost_mark);
        try o.appendSlice(a, s.text[s.head..s.app[0]]);
        try o.appendSlice(a, r.body);
        try o.appendSlice(a, s.text[s.app[1]..]);
        return o.items;
    }

    /// The shell with no page, for a host's answer to a URL with no file.
    pub fn empty(s: Shell, a: Allocator, marked: bool) ![]const u8 {
        if (!marked) return s.text;
        return std.mem.concat(a, u8, &.{ s.text[0..s.head], lost_mark, s.text[s.head..] });
    }

    /// The title of the shell as text ("" for none): the router shows it on a page that has none.
    pub fn ownTitle(s: Shell, a: Allocator) ![]const u8 {
        const t = s.title orelse return "";
        return unescape(a, std.mem.trim(u8, s.text[t[0]..t[1]], " \t\r\n"));
    }
};

/// Whether a head has a canonical `<link>`.
pub fn hasCanonical(a: Allocator, head: []const u8) !bool {
    for (try headTags(a, head)) |t| if (std.mem.eql(u8, t.key, "canonical")) return true;
    return false;
}

const HeadTag = struct { from: usize, to: usize, link: bool, key: []const u8 };

/// The `<meta>` with a `name` or a `property`, and the canonical `<link>`, of a head. The key is
/// that of `View.head_of` (packages/core/View.roc `head_tag`): one tag of a key is in a page.
fn headTags(a: Allocator, t: []const u8) ![]const HeadTag {
    var o: std.ArrayList(HeadTag) = .empty;
    var at: usize = 0;
    next: while (std.mem.indexOfScalarPos(u8, t, at, '<')) |p| {
        at = p + 1;
        if (std.mem.startsWith(u8, t[p..], "<!--")) {
            at = (std.mem.indexOfPos(u8, t, p + 4, "-->") orelse break) + 3;
            continue;
        }
        // Text with a `<` in it.
        for ([_][2][]const u8{ .{ "<script", "</script" }, .{ "<style", "</style" }, .{ "<title", "</title" } }) |x| if (tagAt(t[0..@min(t.len, p + x[0].len + 1)], p, x[0]) == p) {
            at = std.ascii.findIgnoreCasePos(t, p, x[1]) orelse break :next;
            continue :next;
        };
        const link = tagAt(t[0..@min(t.len, p + 6)], p, "<link") == p;
        if (!link and tagAt(t[0..@min(t.len, p + 6)], p, "<meta") != p) continue;
        const end = tagEnd(t, p) orelse break;
        const attrs = t[p + 5 .. end - 1];
        at = end;
        const key = if (link)
            (if (std.ascii.eqlIgnoreCase(try attr(a, attrs, "rel"), "canonical")) "canonical" else continue)
        else blk: {
            const name = try attr(a, attrs, "name");
            if (name.len > 0) break :blk try std.fmt.allocPrint(a, "name {s}", .{try std.ascii.allocLowerString(a, name)});
            const property = try attr(a, attrs, "property");
            if (property.len == 0) continue;
            break :blk try std.fmt.allocPrint(a, "property {s}", .{property});
        };
        try o.append(a, .{ .from = p, .to = end, .link = link, .key = key });
    }
    return o.items;
}

/// The value of an attribute of a start tag, "" for none.
fn attr(a: Allocator, t: []const u8, name: []const u8) ![]const u8 {
    var i: usize = 0;
    while (true) {
        while (i < t.len and (std.ascii.isWhitespace(t[i]) or t[i] == '/')) i += 1;
        if (i >= t.len) return "";
        const n = i;
        i += 1;
        while (i < t.len and !std.ascii.isWhitespace(t[i]) and t[i] != '=' and t[i] != '/') i += 1;
        const got = t[n..i];
        var v = i;
        while (v < t.len and std.ascii.isWhitespace(t[v])) v += 1;
        var value: []const u8 = "";
        if (v < t.len and t[v] == '=') {
            v += 1;
            while (v < t.len and std.ascii.isWhitespace(t[v])) v += 1;
            if (v < t.len and (t[v] == '"' or t[v] == '\'')) {
                const e = std.mem.indexOfScalarPos(u8, t, v + 1, t[v]) orelse return "";
                value = t[v + 1 .. e];
                i = e + 1;
            } else {
                i = v;
                while (i < t.len and !std.ascii.isWhitespace(t[i])) i += 1;
                value = t[v..i];
            }
        }
        if (std.ascii.eqlIgnoreCase(got, name)) return unescape(a, value);
    }
}

/// `open` (`<title`) as a whole tag name, ignoring case.
fn tagAt(t: []const u8, from: usize, open: []const u8) ?usize {
    var at = from;
    while (std.ascii.findIgnoreCasePos(t, at, open)) |p| : (at = p + 1) {
        const e = p + open.len;
        if (e < t.len and (t[e] == '>' or std.ascii.isWhitespace(t[e]))) return p;
    }
    return null;
}

/// After the `>` of the tag that `at` is in. A `>` in quotes is of a value; `at` is not in quotes.
fn tagEnd(t: []const u8, at: usize) ?usize {
    var quote: u8 = 0;
    for (t[at..], at..) |c, k| {
        if (quote != 0) {
            if (c == quote) quote = 0;
        } else if (c == '"' or c == '\'') {
            quote = c;
        } else if (c == '>') return k + 1;
    }
    return null;
}

fn escape(a: Allocator, o: *std.ArrayList(u8), text: []const u8) !void {
    for (text) |c| switch (c) {
        '&' => try o.appendSlice(a, "&amp;"),
        '<' => try o.appendSlice(a, "&lt;"),
        '>' => try o.appendSlice(a, "&gt;"),
        else => try o.append(a, c),
    };
}

/// The usual references of a hand-written title; another one stays as it is written.
fn unescape(a: Allocator, text: []const u8) ![]const u8 {
    const names = [_][2][]const u8{ .{ "&lt;", "<" }, .{ "&gt;", ">" }, .{ "&quot;", "\"" }, .{ "&#39;", "'" }, .{ "&nbsp;", "\u{a0}" }, .{ "&amp;", "&" } };
    var o: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    next: while (at < text.len) {
        for (names) |n| if (std.mem.startsWith(u8, text[at..], n[0])) {
            try o.appendSlice(a, n[1]);
            at += n[0].len;
            continue :next;
        };
        try o.append(a, text[at]);
        at += 1;
    }
    return o.items;
}

// ---- the URLs that have a file ----

/// The regex (JavaScript, between its `/`) of the paths that have a rendered file, with the base
/// `pre` ("" or `/docs`): the pattern of each route with `pages`, else the URL itself. The slugs
/// are in no file that every page loads. Null: no page is rendered.
pub fn pagesRe(a: Allocator, pre: []const u8, pages: []const Page, patterns: []const hostsm.Pattern) !?[]const u8 {
    var o: std.ArrayList(u8) = .empty;
    const used = try a.alloc(bool, patterns.len);
    @memset(used, false);
    var n: usize = 0;
    next: for (pages) |p| {
        if (p.moved.len > 0) continue;
        for (patterns, used) |pat, *u| if (pat.exported and matches(pat, p.at.url)) {
            if (u.*) continue :next;
            u.* = true;
            if (n > 0) try o.append(a, '|');
            n += 1;
            for (pat.segs) |s| {
                try o.appendSlice(a, "\\/");
                switch (s.kind) {
                    .static => try escapeRe(a, &o, s.text),
                    .param => try o.appendSlice(a, s.re),
                    .rest => try o.appendSlice(a, ".+"),
                }
            }
            continue :next;
        };
        if (n > 0) try o.append(a, '|');
        n += 1;
        // `/` is the base itself.
        if (pre.len == 0 or p.at.url.len > 1) try escapeRe(a, &o, p.at.url);
    }
    if (n == 0) return null;
    var full: std.ArrayList(u8) = .empty;
    try full.append(a, '^');
    try escapeRe(a, &full, pre);
    try full.print(a, "({s})$", .{o.items});
    return full.items;
}

fn matches(p: hostsm.Pattern, url: []const u8) bool {
    var it = std.mem.tokenizeScalar(u8, url, '/');
    for (p.segs) |s| {
        const x = it.next() orelse return false;
        switch (s.kind) {
            .static => if (!std.mem.eql(u8, x, s.text)) return false,
            .param => if (std.mem.indexOf(u8, s.re, "\\d") != null and std.mem.indexOfNone(u8, x, "-0123456789") != null) return false,
            .rest => return true,
        }
    }
    return it.next() == null;
}

fn escapeRe(a: Allocator, o: *std.ArrayList(u8), text: []const u8) !void {
    for (text) |c| {
        if (std.mem.indexOfScalar(u8, "/\\.+*?()|[]{}^$", c) != null) try o.append(a, '\\');
        try o.append(a, c);
    }
}

// ---- tests ----

const testing = std.testing;

fn has(text: []const u8, part: []const u8) !void {
    if (std.mem.indexOf(u8, text, part) == null) {
        std.debug.print("no `{s}` in:\n{s}\n", .{ part, text });
        return error.TestUnexpectedResult;
    }
}

test "export: a page in the shell: the title escaped, head and body as they are, the author's page kept" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const text = "<!DOCTYPE html>\n<HEAD><title lang=en>Mine &amp; yours</title></HEAD><body><p>x</p><main data-x=\"a>b\" id=\"app\" class='>'>" ++
        "<!-- </main> --><main>Wait</main></main><footer>f</footer>";
    const s = Shell.of(text).?;
    try testing.expectEqualStrings("Mine & yours", try s.ownTitle(a));
    try testing.expectEqualStrings("<!-- </main> --><main>Wait</main>", text[s.app[0]..s.app[1]]);
    try testing.expectEqualStrings(
        "<!DOCTYPE html>\n<HEAD><title lang=en>A &lt;b&gt; &amp; \"c\"</title><meta name=\"d\">\n</HEAD><body><p>x</p><main data-x=\"a>b\" id=\"app\" class='>'><p>$& \\1</p></main><footer>f</footer>",
        try s.page(a, .{ .title = "A <b> & \"c\"", .head = "<meta name=\"d\">", .body = "<p>$& \\1</p>" }, false),
    );
    try has(try s.page(a, .{ .body = "<p>y</p>" }, true), "<title lang=en>Mine &amp; yours</title><meta name=\"boink-404\">\n</HEAD>");
    try testing.expectEqualStrings(text, try s.empty(a, false));
    try has(try s.empty(a, true), "</title><meta name=\"boink-404\">\n</HEAD>");
    // No title in the shell; a `<title>` of an SVG in the body is not the page's.
    const bare = Shell.of("<head></head><svg><title>s</title></svg><div id='app'></div>").?;
    try testing.expectEqualStrings("", try bare.ownTitle(a));
    try testing.expectEqualStrings("<head><title>T</title>\n</head><svg><title>s</title></svg><div id='app'>b</div>", try bare.page(a, .{ .title = "T", .body = "b" }, false));
    // No end tag, and one of another element whose name starts the same.
    try testing.expect(Shell.of("<head></head><div id=\"app\"><p>x</p>") == null);
    try testing.expect(Shell.of("<head></head><p id=\"app\"></pre>") == null);
}

test "export: a tag of a page takes the place of the shell's one, which comes back on a page with none" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const text = "<head>\n<!-- <meta name=\"description\"> -->\n<META content='a > b' Name=Description>\n<title>S</title>\n" ++
        "<meta property=\"og:title\" content=\"o\"><meta name=\"viewport\" content=\"w\">\n<link rel=\"canonical\" href=\"/x\">\n<link rel=\"icon\" href=\"i\">\n</head><body><div id=\"app\"></div>";
    const head = "<meta name=\"description\" content=\"mine\" data-boink-head>\n<link rel=\"canonical\" href=\"/y\" data-boink-head>";
    const s = try Shell.of(text).?.sharing(a, &.{ "", head });
    // Only the tags that some page replaces have the mark.
    try testing.expectEqualStrings("<head>\n<!-- <meta name=\"description\"> -->\n<META data-boink-head content='a > b' Name=Description>\n<title>S</title>\n" ++
        "<meta property=\"og:title\" content=\"o\"><meta name=\"viewport\" content=\"w\">\n<link data-boink-head rel=\"canonical\" href=\"/x\">\n<link rel=\"icon\" href=\"i\">\n</head><body><div id=\"app\"></div>", try s.page(a, .{}, false));
    try testing.expectEqualStrings("<head>\n<!-- <meta name=\"description\"> -->\n<title>T</title>\n" ++
        "<meta property=\"og:title\" content=\"o\"><meta name=\"viewport\" content=\"w\">\n<link rel=\"icon\" href=\"i\">\n" ++ head ++ "\n</head><body><div id=\"app\">b</div>", try s.page(a, .{ .title = "T", .head = head, .body = "b" }, false));
    // No page has such a tag: the shell is as it was.
    try testing.expectEqualStrings(text, (try Shell.of(text).?.sharing(a, &.{""})).text);
}

fn testPages(a: Allocator, ls: []const Listed) ![]Page {
    const out = try a.alloc(Page, ls.len);
    for (ls, out) |l, *p| p.* = .{ .at = l, .path = "" };
    return out;
}

test "export: the files of the URLs, and each EXPORT PAGE" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const d = "routes/docs/[slug]";
    const good = try testPages(a, &.{ .{ .url = "/", .page = "routes", .opens = "routes" }, .{ .url = "/docs/a%20b.c%C3%BC", .page = d, .opens = d, .value = "v" } });
    try testing.expectEqual(@as(usize, 0), (try check(a, good)).len);
    try testing.expectEqualStrings("", good[0].path);
    try testing.expectEqualStrings("docs/a b.cü", good[1].path);
    try testing.expectEqualStrings("docs/a b.cü.html", (try sitePaths(a, good[1].path))[0]);
    const cases = [_]struct { ls: []const Listed, text: []const u8 }{
        .{ .ls = &.{.{ .url = "/docs/new", .page = d, .value = "{ slug: \"new\" }", .opens = "routes/docs/new" }}, .text = "The value `{ slug: \"new\" }` of `pages` has the URL /docs/new, which is the page routes/docs/new." },
        .{ .ls = &.{.{ .url = "/docs/x", .page = d, .value = "v", .opens = "" }}, .text = "which no page answers" },
        .{ .ls = &.{ .{ .url = "/docs/a", .page = d, .opens = d, .value = "v" }, .{ .url = "/docs/a", .page = d, .opens = d, .value = "v" } }, .text = "The value `v` of `pages` has the URL /docs/a, and so has the value `v`." },
        .{ .ls = &.{ .{ .url = "/", .page = "routes", .opens = "routes" }, .{ .url = "/index", .page = "routes/[s]", .opens = "routes/[s]", .value = "v" } }, .text = "whose file index.html is the file of /." },
        .{ .ls = &.{.{ .url = "/docs/..", .page = d, .opens = d, .value = "v" }}, .text = "cannot be the name of a file" },
        .{ .ls = &.{.{ .url = "/docs/%2E%2E", .page = d, .opens = d, .value = "v" }}, .text = "cannot be the name of a file" },
        .{ .ls = &.{.{ .url = "/docs/..%2F..%2Fx", .page = d, .opens = d, .value = "v" }}, .text = "cannot be the name of a file" },
        .{ .ls = &.{.{ .url = "/docs//x", .page = d, .opens = d, .value = "v" }}, .text = "cannot be the name of a file" },
    };
    for (cases) |c| {
        const got = try check(a, try testPages(a, c.ls));
        try testing.expectEqual(@as(usize, 1), got.len);
        try has(got[0].text, c.text);
    }
}

test "export: URLs whose files are one without regard to case, and a file that is a directory" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_]struct { urls: [2][]const u8, text: []const u8 }{
        .{ .urls = .{ "/about", "/About" }, .text = "has the URL /About, whose file About.html differs only in case from the file about.html of /about." },
        // Letters that are not ASCII.
        .{ .urls = .{ "/%C3%BCber", "/%C3%9Cber" }, .text = "whose file Über.html differs only in case from the file über.html" },
        // Two directories: one on macOS, two on Linux.
        .{ .urls = .{ "/docs/a", "/Docs/b" }, .text = "whose directory Docs differs only in case from the directory docs of /docs/a." },
        .{ .urls = .{ "/a.html", "/A" }, .text = "whose file A.html differs only in case from the directory a.html of /a.html." },
        .{ .urls = .{ "/a.html/x", "/A" }, .text = "whose file A.html differs only in case from the directory a.html" },
        .{ .urls = .{ "/a.html", "/a" }, .text = "whose file a.html is a directory of /a.html. One name cannot be both." },
        .{ .urls = .{ "/a", "/a.html" }, .text = "whose directory a.html is a file of /a." },
        .{ .urls = .{ "/", "/INDEX" }, .text = "whose file INDEX.html differs only in case from the file index.html of /." },
    };
    for (cases) |c| {
        const got = try check(a, try testPages(a, &.{ .{ .url = c.urls[0] }, .{ .url = c.urls[1] } }));
        try testing.expectEqual(@as(usize, 1), got.len);
        try has(got[0].text, c.text);
    }
    // One directory for two pages, and names that only look alike.
    const good = try testPages(a, &.{ .{ .url = "/docs" }, .{ .url = "/docs/a" }, .{ .url = "/docs/b" }, .{ .url = "/u" }, .{ .url = "/%C3%BC" } });
    try testing.expectEqual(@as(usize, 0), (try check(a, good)).len);
}

test "export: names that Windows cannot hold" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const bad = [_][2][]const u8{
        .{ "a<", "it has the character `<`" },           .{ "a>", "it has the character `>`" },
        .{ "a:b", "it has the character `:`" },          .{ "a\"b", "it has the character `\"`" },
        .{ "a|b", "it has the character `|`" },          .{ "a?", "it has the character `?`" },
        .{ "a*", "it has the character `*`" },           .{ "a\\b", "it has the character `\\`" },
        .{ "a\x00", "it has a control character" },      .{ "\x1f", "it has a control character" },
        .{ "a ", "it ends with a space" },               .{ "a.", "it ends with a dot" },
        .{ "a\xff", "it is not UTF-8" },                 .{ "con", "CON is the name of a device" },
        .{ "Prn.txt", "PRN is the name of a device" },   .{ "AUX.tar.gz", "AUX is the name of a device" },
        .{ "nul .txt", "NUL is the name of a device" },  .{ "com1", "COM1 is the name of a device" },
        .{ "Com9.log", "COM9 is the name of a device" }, .{ "lpt1", "LPT1 is the name of a device" },
        .{ "LpT9", "LPT9 is the name of a device" },
    };
    for (bad) |b| try testing.expectEqualStrings(b[1], (try windowsRefusal(a, b[0])).?);
    for ([_][]const u8{ "", "a b.c", ".a", "console", "com0", "com10", "lpt", "a.con", "é!#$%&'()+,;=@[]^`{}~-_" }) |name|
        try testing.expectEqual(@as(?[]const u8, null), try windowsRefusal(a, name));
    // In a URL: the part is shown as the URL has it.
    const got = try check(a, try testPages(a, &.{ .{ .url = "/docs/a%3Ab/c" }, .{ .url = "/nul" }, .{ .url = "/x%20/y" } }));
    try testing.expectEqual(@as(usize, 3), got.len);
    try has(got[0].text, "has the URL /docs/a%3Ab/c, whose part `a%3Ab` cannot be a file name on Windows: it has the character `:`.");
    try has(got[1].text, "whose part `nul` cannot be a file name on Windows: NUL is the name of a device.");
    try has(got[2].text, "whose part `x%20` cannot be a file name on Windows: it ends with a space.");
}

test "export: the pattern of the URLs with a file" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const pats = [_]hostsm.Pattern{
        .{ .segs = &.{ .{ .kind = .static, .text = "v1.2" }, .{ .kind = .param, .text = "slug" } }, .exported = true },
        .{ .segs = &.{ .{ .kind = .static, .text = "n" }, .{ .kind = .param, .text = "id", .re = "\\d+" } }, .exported = true },
        .{ .segs = &.{ .{ .kind = .static, .text = "u" }, .{ .kind = .param, .text = "id" } } },
    };
    const ls = [_]Listed{ .{ .url = "/" }, .{ .url = "/about" }, .{ .url = "/v1.2/a" }, .{ .url = "/v1.2/b" }, .{ .url = "/n/7" }, .{ .url = "/n/new" } };
    const pages = try testPages(a, &ls);
    try testing.expectEqualStrings("^(\\/|\\/about|\\/v1\\.2\\/[^/]+|\\/n\\/\\d+|\\/n\\/new)$", (try pagesRe(a, "", pages, &pats)).?);
    try testing.expectEqualStrings("^\\/a\\.b(|\\/about|\\/v1\\.2\\/[^/]+|\\/n\\/\\d+|\\/n\\/new)$", (try pagesRe(a, "/a.b", pages, &pats)).?);
    // A page that its guard hides has no file; a pattern goes with its last page.
    for (pages[0..4]) |*p| p.moved = "/login";
    try testing.expectEqualStrings("^(\\/n\\/\\d+|\\/n\\/new)$", (try pagesRe(a, "", pages, &pats)).?);
    for (pages) |*p| p.moved = "/login";
    try testing.expect(try pagesRe(a, "", pages, &pats) == null);
}
