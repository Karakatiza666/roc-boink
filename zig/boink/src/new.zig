//! `boink new <dir> [--platform=<name>] [--routes] [--ssr] [--urls=<file>]`: a new app from a template (BN1).
//!
//! The templates are the directories of templates/new/ (zig/boink/build.zig `newFiles` embeds
//! them): the name of the directory is the `--platform` value. A template names each package by
//! a placeholder `{{<bundle name>}}`; boink fills it with the URL of that bundle from a URL
//! list. A placeholder that the list does not have is an error.
//!
//! The list: boink downloads the asset of its own release (`build_info.version`), `<base>
//! <version>/urls.txt`, or `manifest-macos.json` for the platform macos and `manifest-ios.json`
//! for ios (those bundles are made on the Mac). The base is `release_base`; the environment variable BOINK_RELEASE_BASE
//! replaces it (a test hook: the release check serves the release directory on 127.0.0.1).
//! `--urls FILE` reads the list from a file instead: a urls.txt (`name url` lines) or a
//! manifest.json (`files`: `name`, `url`). A dev build has no release and needs `--urls`.
//! boink copies each URL as it is, so a relative path starts at `src/`, the directory of app.roc.
//!
//! A template has its app in `src/`: `src/app.roc`, `src/routes/` and the directories of
//! `src/lib/`. A directory with no file yet has a `.gitkeep`, so git keeps it.
//!
//! `--routes` (RT4) makes a routed app on a platform that has a routed template, web, Blitz or
//! DVUI: the template `<platform>-routes` (a `src/routes/` tree of a layout, a page, an `about`
//! page and a not-found page, and no Build.roc: the defaults are a site in src/dist/ at / on the
//! web).
//! It is not a `--platform` value. The web and Blitz trees are the same; DVUI has no `<a href>`
//! links, so its tree has buttons that call `Router.push!`. For the other platforms `--routes`
//! names the ones that have a template.
//!
//! `--ssr` makes a web app with a server: the template `web-ssr` (a routed app, server.roc on
//! basic-webserver and a Build.roc that names it). It is not a `--platform` value either, and
//! it includes `--routes`. Its server needs two packages that are no bundle of a Boink release
//! (`third_party`); the release's URL list has their rows.

const std = @import("std");
const Io = std.Io;
const files = @import("new_files");
const build_info = @import("build_info");

/// The release assets of version V are at `<release_base>V/<asset>` (exact tag URLs, no API).
pub const release_base = "https://github.com/Karakatiza666/roc-boink/releases/download/";
/// The time limit of the download, in seconds.
const fetch_seconds = 60;

/// The suffix of the template that `--routes` selects: `<platform>-routes`.
const routes_suffix = "-routes";
/// The app file of a template: the one that gets the `roc:` entry.
const app_file = @import("app_path.zig").src_name;

/// The template that `--ssr` selects.
const ssr_template = "web-ssr";

/// The rows of a release's URL list that are no bundle of the release: the packages of the
/// server of `--ssr`. Their URLs are releases of roc-lang.
const third_party = [_][]const u8{ "basic-webserver", "http" };
const third_party_prefix = "https://github.com/roc-lang/";

/// The template files that start with an app header: their `{{<name>}}` are filled.
const header_files = [_][]const u8{ app_file, "src/server.roc", "src/Build.roc" };

fn isOneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, name, x)) return true;
    return false;
}

/// The `--platform` values, from the embedded template list: `web|blitz|...`; and the ones
/// that have a routed template (`--routes`).
pub const platforms = names(false);
pub const routed_platforms = names(true);

fn names(comptime routed: bool) []const u8 {
    comptime {
        var s: []const u8 = "";
        for (files.templates) |t| {
            if (std.mem.eql(u8, t.platform, ssr_template)) continue;
            const is_routed = std.mem.endsWith(u8, t.platform, routes_suffix);
            if (is_routed != routed) continue;
            const n = if (routed) t.platform[0 .. t.platform.len - routes_suffix.len] else t.platform;
            s = s ++ (if (s.len > 0) "|" else "") ++ n;
        }
        return s;
    }
}

pub const usage_line = "boink new <dir> [--platform=" ++ platforms ++ "] [--routes] [--ssr] [--urls=<file>]";

pub const Url = struct { name: []const u8, url: []const u8 };

/// The rows of a URL list: a manifest (JSON with `files`) or urls.txt lines.
pub fn parseUrls(a: std.mem.Allocator, text: []const u8) ![]const Url {
    var rows: std.ArrayList(Url) = .empty;
    const trimmed = std.mem.trim(u8, text, " \t\r\n");
    if (trimmed.len > 0 and trimmed[0] == '{') {
        const M = struct { files: []const struct { name: []const u8, url: []const u8 } };
        const m = std.json.parseFromSliceLeaky(M, a, trimmed, .{ .ignore_unknown_fields = true }) catch return error.BadUrls;
        for (m.files) |f| try rows.append(a, .{ .name = f.name, .url = f.url });
        return rows.items;
    }
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        var words = std.mem.tokenizeAny(u8, line, " \t");
        const name = words.next() orelse continue;
        const url = words.next() orelse return error.BadUrls;
        if (words.next() != null) return error.BadUrls;
        try rows.append(a, .{ .name = name, .url = url });
    }
    return rows.items;
}

pub const Missing = struct { name: []const u8 = "" };

/// `text` with each `{{name}}` replaced by the URL of `name`; error.Missing (its name in
/// `missing`) for a name that `urls` does not have, error.Unclosed for a `{{` with no `}}`.
pub fn fill(a: std.mem.Allocator, text: []const u8, urls: []const Url, missing: *Missing) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, text, at, "{{")) |open| {
        const close = std.mem.indexOfPos(u8, text, open + 2, "}}") orelse return error.Unclosed;
        const name = text[open + 2 .. close];
        const url = for (urls) |u| {
            if (std.mem.eql(u8, u.name, name)) break u.url;
        } else {
            missing.name = name;
            return error.Missing;
        };
        try out.appendSlice(a, text[at..open]);
        try out.appendSlice(a, url);
        at = close + 2;
    }
    try out.appendSlice(a, text[at..]);
    return out.items;
}

/// `text` (an app.roc) with the entry `roc: "<version>"` as the last entry of its header.
pub fn pinRoc(a: std.mem.Allocator, text: []const u8, version: []const u8) ![]const u8 {
    const end = std.mem.indexOf(u8, text, "\n}\n") orelse return error.NoHeader;
    return std.fmt.allocPrint(a, "{s}\n\troc: \"{s}\",{s}", .{ text[0..end], version, text[end..] });
}

fn say(io: Io, comptime fmt: []const u8, args: anytype) void {
    var buf: [4096]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, fmt, args) catch fmt;
    Io.File.stderr().writeStreamingAll(io, s) catch {};
}

/// The asset of the URL list of `platform`.
fn assetOf(platform: []const u8) []const u8 {
    if (std.mem.eql(u8, platform, "macos")) return "manifest-macos.json";
    return if (std.mem.eql(u8, platform, "ios")) "manifest-ios.json" else "urls.txt";
}

test assetOf {
    try std.testing.expectEqualStrings("manifest-ios.json", assetOf("ios"));
    try std.testing.expectEqualStrings("manifest-macos.json", assetOf("macos"));
    for ([_][]const u8{ "web", "blitz", "dvui", "android" }) |p| try std.testing.expectEqualStrings("urls.txt", assetOf(p));
}

/// curl's name: `curl.exe` on Windows, so that a PowerShell alias or a curl.bat is never run.
const curl = if (@import("builtin").os.tag == .windows) "curl.exe" else "curl";

/// A base on the local test server: exactly `http://127.0.0.1:` or `http://127.0.0.1/` at the
/// start, so `http://127.0.0.1.example.com/` is not one (it gets HTTPS only).
pub fn localBase(base: []const u8) bool {
    return std.mem.startsWith(u8, base, "http://127.0.0.1:") or std.mem.startsWith(u8, base, "http://127.0.0.1/");
}

test localBase {
    try std.testing.expect(localBase("http://127.0.0.1:8080/"));
    try std.testing.expect(localBase("http://127.0.0.1/x/"));
    try std.testing.expect(!localBase("http://127.0.0.1.example.com/"));
    try std.testing.expect(!localBase("http://127.0.0.10/"));
}

/// GET `url` with curl, as an argv (no shell): redirects followed (GitHub answers 302 to its
/// object store), HTTPS only (also after a redirect; http too only for a base on 127.0.0.1, the
/// test server), a time limit of `fetch_seconds`, the status after the body. curl is on
/// Windows 10 1803 and later, macOS, and most Linux systems, and uses the certificate store of
/// the system. std.http.Client would add 640 to 750 KB to boink (BN1 measure), curl 2 KB.
pub fn fetch(a: std.mem.Allocator, io: Io, url: []const u8, local: bool) !Fetched {
    const proto = if (local) "=http,https" else "=https";
    const res = std.process.run(a, io, .{ .argv = &.{ curl, "-fsSL", "--max-time", std.fmt.comptimePrint("{d}", .{fetch_seconds}), "--proto", proto, "--proto-redir", proto, "-w", "\n%{http_code}", url } }) catch |e| {
        if (e == error.OutOfMemory) return error.OutOfMemory;
        return .{ .problem = try std.fmt.allocPrint(a, "cannot run {s} to download {s} ({s}). curl is part of Windows 10 1803 and later and of macOS; on Linux, install the curl package", .{ curl, url, @errorName(e) }) };
    };
    const nl = std.mem.lastIndexOfScalar(u8, res.stdout, '\n') orelse 0;
    const code = std.mem.trim(u8, res.stdout[nl..], "\n");
    const ok = res.term == .exited and res.term.exited == 0;
    if (ok and code.len == 3 and code[0] == '2') return .{ .body = res.stdout[0..nl] };
    return .{ .problem = if (std.mem.eql(u8, code, "404"))
        try std.fmt.allocPrint(a, "{s} is not there (404): the release {s} is not published yet", .{ url, build_info.version })
    else if (code.len == 0 or std.mem.eql(u8, code, "000"))
        try std.fmt.allocPrint(a, "cannot download {s} ({s}): check the network", .{ url, std.mem.trim(u8, res.stderr, " \r\n") })
    else
        try std.fmt.allocPrint(a, "{s} answered HTTP {s}", .{ url, code }) };
}

/// The body, or why there is none.
pub const Fetched = union(enum) { body: []const u8, problem: []const u8 };

/// A downloaded list must be the release's: every URL starts with `prefix` (the GitHub
/// download URL of this version), so an HTML page or another release never makes a header.
fn checkPrefix(io: Io, urls: []const Url, source: []const u8, prefix: []const u8) bool {
    if (urls.len == 0) {
        say(io, "boink new: {s} has no `name url` row (an error page?): pass --urls FILE\n", .{source});
        return false;
    }
    for (urls) |u| if (!std.mem.startsWith(u8, u.url, if (isOneOf(u.name, &third_party)) third_party_prefix else prefix)) {
        say(io, "boink new: {s} is not the URL list of the release {s}: the row {s} has the URL {s}, not one under {s}. Pass --urls FILE\n", .{ source, build_info.version, u.name, u.url, prefix });
        return false;
    };
    return true;
}

/// The command after `cd <dir>`: `boink dev`, with `--host` for a phone app. It takes
/// `src/app.roc` by itself (app_path.zig).
fn nextStep(platform: []const u8) []const u8 {
    if (std.mem.eql(u8, platform, "ios")) return "boink dev --host=ios";
    return if (std.mem.eql(u8, platform, "android")) "boink dev --host=android" else "boink dev";
}

test nextStep {
    for ([_][]const u8{ "web", "blitz", "dvui", "macos" }) |p| try std.testing.expectEqualStrings("boink dev", nextStep(p));
    try std.testing.expectEqualStrings("boink dev --host=android", nextStep("android"));
    try std.testing.expectEqualStrings("boink dev --host=ios", nextStep("ios"));
}

fn hasTemplate(platform: []const u8) bool {
    for (files.templates) |t| if (std.mem.eql(u8, t.platform, platform) and !std.mem.endsWith(u8, t.platform, routes_suffix)) return true;
    return false;
}

pub fn main(a: std.mem.Allocator, io: Io, env: *std.process.Environ.Map, args: []const [:0]const u8) !u8 {
    var platform: []const u8 = "web";
    var urls_path: ?[]const u8 = null;
    var routes = false;
    var ssr = false;
    var dir: ?[]const u8 = null;
    var k: usize = 0;
    while (k < args.len) : (k += 1) {
        const x: []const u8 = args[k];
        if (std.mem.startsWith(u8, x, "--platform=")) {
            platform = x["--platform=".len..];
        } else if (std.mem.eql(u8, x, "--platform") and k + 1 < args.len) {
            k += 1;
            platform = args[k];
        } else if (std.mem.eql(u8, x, "--routes")) {
            routes = true;
        } else if (std.mem.eql(u8, x, "--ssr")) {
            ssr = true;
        } else if (std.mem.startsWith(u8, x, "--urls=")) {
            urls_path = x["--urls=".len..];
        } else if (std.mem.eql(u8, x, "--urls") and k + 1 < args.len) {
            k += 1;
            urls_path = args[k];
        } else if (!std.mem.startsWith(u8, x, "-") and dir == null) {
            dir = x;
        } else {
            say(io, "boink new: unknown argument `{s}`\nusage: {s}\n", .{ x, usage_line });
            return 2;
        }
    }
    const target = dir orelse {
        say(io, "boink new: no directory\nusage: {s}\n", .{usage_line});
        return 2;
    };
    if (ssr and !std.mem.eql(u8, platform, "web")) {
        say(io, "boink new: --ssr makes a web app with a server: use --platform=web, not {s}\n", .{platform});
        return 2;
    }
    if (ssr) routes = true;
    const wanted = if (ssr) ssr_template else if (routes) try std.fmt.allocPrint(a, "{s}{s}", .{ platform, routes_suffix }) else platform;
    const template = for (files.templates) |t| {
        const hidden = !ssr and std.mem.eql(u8, t.platform, ssr_template) or !routes and std.mem.endsWith(u8, t.platform, routes_suffix);
        if (std.mem.eql(u8, t.platform, wanted) and !hidden) break t;
    } else {
        if (routes and hasTemplate(platform)) {
            say(io, "boink new: --routes makes a routed app on --platform={s}, not a {s} app (its routed apps are written by hand, with Router.push!)\n", .{ routed_platforms, platform });
            return 2;
        }
        say(io, "boink new: no platform `{s}`: the platforms are {s}\n", .{ platform, platforms });
        return 2;
    };
    const cwd = Io.Dir.cwd();
    // Check the directory before the download.
    if (!try isEmpty(io, target)) return 1;
    var source: []const u8 = undefined;
    const urls_text = if (urls_path) |p| blk: {
        source = p;
        break :blk cwd.readFileAlloc(io, p, a, .limited(1 << 20)) catch |e| {
            say(io, "boink new: cannot read {s}: {s}\n", .{ p, @errorName(e) });
            return 1;
        };
    } else blk: {
        if (std.mem.eql(u8, build_info.version, "dev")) {
            say(io, "boink new: this boink is a dev build (version dev), with no release to download the URLs of: pass --urls FILE\n", .{});
            return 1;
        }
        const base = env.get("BOINK_RELEASE_BASE") orelse release_base;
        source = try std.fmt.allocPrint(a, "{s}{s}{s}/{s}", .{ base, if (std.mem.endsWith(u8, base, "/")) "" else "/", build_info.version, assetOf(platform) });
        switch (try fetch(a, io, source, localBase(base))) {
            .body => |body| break :blk body,
            .problem => |problem| {
                say(io, "boink new: {s}. Pass --urls FILE\n", .{problem});
                return 1;
            },
        }
    };
    const urls = parseUrls(a, urls_text) catch {
        say(io, "boink new: {s} is not a urls.txt (`name url` lines) or a manifest.json (an error page?): pass --urls FILE\n", .{source});
        return 1;
    };
    if (urls_path == null and !checkPrefix(io, urls, source, try std.fmt.allocPrint(a, "{s}{s}/", .{ release_base, build_info.version }))) return 1;
    // Every file first, so a missing URL writes nothing.
    const out = try a.alloc([]const u8, template.files.len);
    for (template.files, out) |f, *o| {
        // Rule 1 of the template convention: placeholders are only in an app header.
        if (!isOneOf(f.name, &header_files)) {
            o.* = f.text;
            continue;
        }
        var missing: Missing = .{};
        o.* = fill(a, f.text, urls, &missing) catch |e| switch (e) {
            error.Missing => {
                say(io, "boink new: {s} has no URL of {s} (the {s} template's {s}): pass --urls {s}\n", .{ source, missing.name, platform, f.name, assetOf(platform) });
                return 1;
            },
            error.Unclosed => {
                say(io, "boink new: the {s} template's {s} has a `{{{{` with no `}}}}`\n", .{ platform, f.name });
                return 1;
            },
            else => return e,
        };
        // One pin for the app: in the header of src/app.roc.
        if (!std.mem.eql(u8, f.name, app_file)) continue;
        o.* = pinRoc(a, o.*, files.roc_version) catch {
            say(io, "boink new: the {s} template's {s} has no header end\n", .{ platform, f.name });
            return 1;
        };
    }
    if (!try isEmpty(io, target)) return 1;
    try cwd.createDirPath(io, target);
    for (template.files, out) |f, text| {
        const path = try std.fs.path.join(a, &.{ target, f.name });
        if (std.fs.path.dirname(path)) |parent| try cwd.createDirPath(io, parent);
        try cwd.writeFile(io, .{ .sub_path = path, .data = text });
    }
    // The folder of the site's own files, beside the app (`www/` is copied into the site as it is).
    const web = std.mem.eql(u8, platform, "web");
    if (routes and web) try cwd.createDirPath(io, try std.fs.path.join(a, &.{ target, "src/www" }));
    var msg: std.ArrayList(u8) = .empty;
    const kind = if (ssr) "server-rendered " else if (routes) "routed " else "";
    try msg.print(a, "boink new: a {s}{s} app in {s}. Next:\n  cd {s} && {s}\n", .{ kind, platform, target, target, nextStep(platform) });
    if (ssr) {
        try msg.appendSlice(a, "  boink build writes the site into src/dist/ and the server into src/build/server (start it with BOINK_WWW=src/dist)\n");
    } else if (routes and web) try msg.appendSlice(a, "  boink build writes the site into src/dist/ (RECIPES, \"Deploy a site\": the base path, the fallback and Web.single)\n");
    try Io.File.stdout().writeStreamingAll(io, msg.items);
    return 0;
}

/// Whether `dir` is missing or empty; a message when it is not.
fn isEmpty(io: Io, dir: []const u8) !bool {
    var d = Io.Dir.cwd().openDir(io, dir, .{ .iterate = true }) catch |e| switch (e) {
        error.FileNotFound => return true,
        else => {
            say(io, "boink new: cannot open {s}: {s}\n", .{ dir, @errorName(e) });
            return false;
        },
    };
    defer d.close(io);
    var it = d.iterate();
    if (try it.next(io) != null) {
        say(io, "boink new: {s} is not empty\n", .{dir});
        return false;
    }
    return true;
}

test "fill: each placeholder by its bundle's URL; an unknown one is an error" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const urls = [_]Url{ .{ .name = "roc-boink-web", .url = "https://x/w.tar.zst" }, .{ .name = "roc-boink-core", .url = "https://x/c.tar.zst" } };
    var m: Missing = .{};
    try std.testing.expectEqualStrings("pf: \"https://x/w.tar.zst\", core: \"https://x/c.tar.zst\"", try fill(arena.allocator(), "pf: \"{{roc-boink-web}}\", core: \"{{roc-boink-core}}\"", &urls, &m));
    try std.testing.expectError(error.Missing, fill(arena.allocator(), "{{roc-boink-html}}", &urls, &m));
    try std.testing.expectEqualStrings("roc-boink-html", m.name);
    try std.testing.expectError(error.Unclosed, fill(arena.allocator(), "{{roc-boink-web", &urls, &m));
}

test "pinRoc: the roc entry is the last entry of the header, with the version of .roc-version" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const out = try pinRoc(arena.allocator(), "app [Model, main] {\n\tpf: platform \"u\",\n\tcore: \"c\",\n}\n\nimport core.App\n", "nightly-1");
    try std.testing.expectEqualStrings("app [Model, main] {\n\tpf: platform \"u\",\n\tcore: \"c\",\n\troc: \"nightly-1\",\n}\n\nimport core.App\n", out);
    try std.testing.expect(std.mem.startsWith(u8, files.roc_version, "nightly-"));
    try std.testing.expectError(error.NoHeader, pinRoc(arena.allocator(), "x", "v"));
}

test "every template has its app in src/ and every directory of the layout" {
    for (files.templates) |t| {
        for ([_][]const u8{ app_file, "src/routes/", "src/lib/components/", "src/lib/functions/", "src/lib/types/", "src/lib/services/" }) |want| {
            const has = for (t.files) |f| {
                if (std.mem.startsWith(u8, f.name, want)) break true;
            } else false;
            try std.testing.expect(has);
        }
        const ignored = for (t.files) |f| {
            if (std.mem.eql(u8, f.name, ".gitignore")) break f.text;
        } else "";
        try std.testing.expect(std.mem.startsWith(u8, ignored, ".boink/\n"));
        // Nothing of the app is at the top of the project.
        for (t.files) |f| try std.testing.expect(std.mem.startsWith(u8, f.name, "src/") or std.mem.eql(u8, f.name, ".gitignore"));
    }
}

test "parseUrls: urls.txt lines and a manifest" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const t = try parseUrls(arena.allocator(), "roc-boink-core https://x/c\n\nroc-boink-web https://x/w\n");
    try std.testing.expectEqual(@as(usize, 2), t.len);
    try std.testing.expectEqualStrings("https://x/w", t[1].url);
    const m = try parseUrls(arena.allocator(), "{\"version\": \"1\", \"files\": [{\"name\": \"roc-boink-macos\", \"kind\": \"platform\", \"url\": \"https://x/m\"}]}");
    try std.testing.expectEqualStrings("roc-boink-macos", m[0].name);
}

test "every template keeps the template rules (RELEASING.md, template/ in a platform bundle)" {
    for (files.templates) |t| for (t.files) |f| {
        // Rule 5: no filled URL. Rule 2: no roc: entry (boink new writes it).
        try std.testing.expect(std.mem.indexOf(u8, f.text, "https://") == null);
        try std.testing.expect(std.mem.indexOf(u8, f.text, ".tar.zst") == null);
        try std.testing.expect(std.mem.indexOf(u8, f.text, "\troc:") == null);
        // Rule 1: placeholders only in an app header (up to the first line `}`).
        const header_end = if (isOneOf(f.name, &header_files)) std.mem.indexOf(u8, f.text, "\n}\n") orelse return error.NoHeader else 0;
        try std.testing.expect(std.mem.indexOfPos(u8, f.text, header_end, "{{") == null);
        // Rule 3: each key is a bundle name.
        var at: usize = 0;
        while (std.mem.indexOfPos(u8, f.text, at, "{{")) |open| {
            const close = std.mem.indexOfPos(u8, f.text, open, "}}") orelse return error.Unclosed;
            const key = f.text[open + 2 .. close];
            try std.testing.expect(std.mem.startsWith(u8, key, "roc-boink-") or isOneOf(key, &third_party));
            at = close + 2;
        }
    };
}

test "a routed template has the platform's template and the route files of the web one; the platform lists leave -routes out" {
    try std.testing.expectEqualStrings("blitz|dvui|web", routed_platforms);
    try std.testing.expect(std.mem.indexOf(u8, platforms, "routes") == null);
    try std.testing.expect(std.mem.indexOf(u8, platforms, "ssr") == null);
    for (files.templates) |t| {
        if (!std.mem.endsWith(u8, t.platform, routes_suffix)) continue;
        try std.testing.expect(hasTemplate(t.platform[0 .. t.platform.len - routes_suffix.len]));
        // The same route files on each platform; the same text too where there are links (not DVUI).
        for (files.templates) |w| {
            if (!std.mem.eql(u8, w.platform, "web-routes")) continue;
            for (t.files) |f| {
                if (!std.mem.startsWith(u8, f.name, "src/routes/")) continue;
                // DVUI has no `<a href>`: its pages have their own elements, so only the name counts.
                const text_too = !std.mem.eql(u8, t.platform, "dvui-routes");
                const same = for (w.files) |g| {
                    if (std.mem.eql(u8, g.name, f.name)) break !text_too or std.mem.eql(u8, g.text, f.text);
                } else false;
                try std.testing.expect(same);
            }
        }
    }
}
