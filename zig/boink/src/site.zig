//! The site of a web build (RT16b, `Web.site`): what `boink build` writes after roc made the
//! wasm. A directory that any static host serves:
//!
//!     dist/index.html               the shell (the app's `www/index.html`, or boink's own)
//!     dist/about.html, about/index.html   the same shell, one pair per static route
//!     dist/404.html                 the same shell: the answer for a URL no file has
//!     dist/_boink/boot.js           the boot boink writes (stable name)
//!     dist/_boink/runtime.<h>.js, app.<h>.wasm, router.<h>.js   hashed, immutable
//!     dist/...                      `www/` as it is, subdirectories included
//!
//! Every shell is the same bytes (no prerender); the router decides in the browser. Only
//! static routes get a file of their own: a URL with a parameter value is answered by the
//! host's fallback (`404.html`, or a rewrite). The names under `_boink/` carry the first 8 hex
//! digits of the SHA-256 of their content, so a deploy never mixes an old runtime.js with a
//! new wasm; the boot is the one stable entry and says which names to load.
//!
//! The URLs in a shell are relative (`_boink/boot.js`) for an app with no routes at base `/`:
//! the site then works under any path. Otherwise they are absolute with the base, because the
//! same bytes answer `/docs/posts/7` and `/docs/about`.
//!
//! | Message    | When                                                                                  |
//! |------------|---------------------------------------------------------------------------------------|
//! | WEB SHELL  | the app's `www/index.html` loads runtime.js or calls `mount`, has no `</head>`, or has not one `id="app"` |
//! | WEB PATH   | `www/_boink/` (boink's directory)                                                      |
//! | WEB CLASH  | a `www/` file at the path of a shell, `404.html`, a hashed file or a host config       |
//! | WEB HOSTS  | a `www/hosts/` file that is not a host config boink reads, or a JSON that is not one   |
//!
//! The host configs (RT16g, hosts.zig) are written too: `_redirects`, `_headers`,
//! `staticwebapp.config.json`, `.htaccess` and `.nojekyll` in the site, and `vercel.json`,
//! `firebase.json`, `nginx.conf` and `Caddyfile` in `.boink/<app>/hosts/`. The app's own rules
//! are `www/hosts/<file>`.
//!
//! The paths of the last build are in `.boink/<app>/site-manifest`, so the next build removes
//! exactly those and no file of the user's.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const diagm = @import("diag.zig");
const pluginm = @import("plugin.zig");
const stagem = @import("stage.zig");
const flavor = @import("flavor.zig");
const hostsm = @import("hosts.zig");

/// The directory of boink's files in a site.
pub const boink_dir = "_boink";

/// The add-ons a platform's `www/` may have, by the name the runtime asks for.
const addon_names = [_][]const u8{ "router", "pointer", "stream" };

pub const Addon = struct { name: []const u8, text: []const u8 };

/// The files of the platform that a site holds.
pub const Platform = struct {
    runtime: []const u8,
    addons: []const Addon = &.{},
};

pub const Input = struct {
    /// The app directory and the app's name (the stem of `app.roc`): the title of boink's shell.
    app_dir: []const u8,
    name: []const u8,
    web: pluginm.Web = .{},
    wasm: []const u8,
    platform: Platform,
    /// The URL paths of the static routes; null: the app has no `routes/`.
    statics: ?[]const []const u8 = null,
    /// The patterns of the routes with a parameter (RT16g): the host configs rewrite them to the shell.
    dynamics: []const hostsm.Pattern = &.{},
    /// `boink build --check`: the boot mounts with `check: true`.
    check: bool = false,
    /// `boink dev`: the names under `_boink/` carry no hash (the dev server serves the files of
    /// the platform and the build under them).
    dev: bool = false,
};

pub const File = struct { path: []const u8, data: []const u8 };

pub const Made = struct {
    files: []const File = &.{},
    /// The messages of the site (Roc's format), and how many are errors.
    messages: []const u8 = "",
    errors: u32 = 0,
    /// The static pages written, `/` not among them.
    pages: usize = 0,
    /// The host configs of `.boink/<app>/hosts/` (paths from that directory), the routes that
    /// the site rewrites, what a host cannot express, and the names of the site's host configs.
    hosts: []const File = &.{},
    rewrites: []const []const u8 = &.{},
    notes: []const []const u8 = &.{},
    host_files: []const []const u8 = &.{},
};

const Maker = struct {
    a: Allocator,
    io: Io,
    in: Input,
    files: std.ArrayList(File) = .empty,
    names: std.StringHashMapUnmanaged(void) = .empty,
    out: std.ArrayList(u8) = .empty,
    errors: u32 = 0,
    /// The app's own rules, `www/hosts/`.
    app_hosts: hostsm.AppRules = .{},

    fn fail(m: *Maker, file: []const u8, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        var d: diagm.Diag = .{ .gpa = m.a, .file = file, .src = "" };
        if (d.report(0, title, fmt, args) == error.OutOfMemory) return error.OutOfMemory;
        try m.out.appendSlice(m.a, d.out.items);
        m.errors += 1;
    }

    fn put(m: *Maker, path: []const u8, data: []const u8, from: []const u8) !void {
        if (m.names.contains(path)) {
            var d: diagm.Diag = .{ .gpa = m.a, .file = from, .src = "" };
            if (d.report(0, "WEB CLASH", "boink writes `{s}` in the site, and so does this file: a file of `www/` cannot have the path of a shell, `404.html` or a hashed file of `_boink/`. Rename it.", .{path}) == error.OutOfMemory) return error.OutOfMemory;
            try m.out.appendSlice(m.a, d.out.items);
            m.errors += 1;
            return;
        }
        try m.names.put(m.a, path, {});
        try m.files.append(m.a, .{ .path = path, .data = data });
    }
};

/// The first 8 hex digits of the SHA-256 of `data`.
fn hash8(a: Allocator, data: []const u8) ![]const u8 {
    var sum: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &sum, .{});
    return try std.fmt.allocPrint(a, "{x}", .{sum[0..4]});
}

/// `stem.<h>.ext`.
fn hashed(a: Allocator, stem: []const u8, data: []const u8, ext: []const u8) ![]const u8 {
    return try std.fmt.allocPrint(a, "{s}.{s}.{s}", .{ stem, try hash8(a, data), ext });
}

/// Where the URLs of a shell start: `` (relative) or the base with its `/`.
fn prefixOf(a: Allocator, in: Input) ![]const u8 {
    if (in.statics == null and std.mem.eql(u8, in.web.base, "/")) return "";
    if (std.mem.eql(u8, in.web.base, "/")) return "/";
    return try std.fmt.allocPrint(a, "{s}/", .{in.web.base});
}

/// The site of `in`: the files and the messages. `.errors > 0` writes nothing.
pub fn make(a: Allocator, io: Io, in: Input) !Made {
    var m: Maker = .{ .a = a, .io = io, .in = in };
    const rel = in.statics == null and std.mem.eql(u8, in.web.base, "/");
    const prefix = try prefixOf(a, in);

    // The hashed files of `_boink/`.
    const runtime_name = if (in.dev) "runtime.js" else try hashed(a, "runtime", in.platform.runtime, "js");
    const wasm_name = if (in.dev) "app.wasm" else try hashed(a, "app", in.wasm, "wasm");
    var addon_files: std.ArrayList(Addon) = .empty;
    for (in.platform.addons) |ad| try addon_files.append(a, .{ .name = ad.name, .text = if (in.dev) try std.fmt.allocPrint(a, "{s}.js", .{ad.name}) else try hashed(a, ad.name, ad.text, "js") });

    // `www/`: the files copied as they are, the CSS links, the template.
    var template: ?[]const u8 = null;
    var www: std.ArrayList(File) = .empty;
    const www_dir = if (std.mem.eql(u8, in.app_dir, ".")) "www" else try std.fs.path.join(a, &.{ in.app_dir, "www" });
    try walkWww(&m, www_dir, "", &template, &www);

    // The shell.
    const shell: []const u8 = blk: {
        const boot_url = try std.fmt.allocPrint(a, "{s}{s}/boot.js", .{ prefix, boink_dir });
        const tags = try tagsOf(a, prefix, runtime_name, wasm_name, boot_url, template);
        if (template) |t| {
            const shown = try std.fs.path.join(a, &.{ www_dir, "index.html" });
            break :blk (try spliceTemplate(&m, shown, t, tags)) orelse "";
        }
        var css: std.ArrayList(u8) = .empty;
        for (www.items) |f| if (std.mem.indexOfScalar(u8, f.path, '/') == null and std.mem.endsWith(u8, f.path, ".css"))
            try css.print(a, "<link rel=\"stylesheet\" href=\"{s}{s}\">\n", .{ prefix, f.path });
        break :blk try std.fmt.allocPrint(a,
            \\<!DOCTYPE html>
            \\<html lang="en">
            \\<head>
            \\<meta charset="utf-8">
            \\<meta name="viewport" content="width=device-width, initial-scale=1">
            \\{s}<title>{s}</title>
            \\{s}{s}</head>
            \\<body><div id="app"></div></body>
            \\</html>
            \\
        , .{ tags.csp, in.name, tags.links, try std.mem.concat(a, u8, &.{ css.items, tags.script }) });
    };
    if (m.errors > 0) return .{ .messages = m.out.items, .errors = m.errors };

    // The files, shells first so that a clash names the `www/` file.
    try m.put("index.html", shell, "");
    try m.put("404.html", shell, "");
    var pages: usize = 0;
    // Hash URLs: one index.html answers every route; there is nothing to find by path.
    if (in.statics) |sp| if (in.web.urls != .hash) for (sp) |p| {
        const path = p[1..];
        try m.put(try std.fmt.allocPrint(a, "{s}.html", .{path}), shell, "");
        try m.put(try std.fmt.allocPrint(a, "{s}/index.html", .{path}), shell, "");
        pages += 1;
    };
    const boot = try bootText(a, in, prefix, rel, runtime_name, wasm_name, addon_files.items);
    try m.put(try std.fmt.allocPrint(a, "{s}/boot.js", .{boink_dir}), boot, "");
    try m.put(try std.fmt.allocPrint(a, "{s}/{s}", .{ boink_dir, runtime_name }), in.platform.runtime, "");
    try m.put(try std.fmt.allocPrint(a, "{s}/{s}", .{ boink_dir, wasm_name }), in.wasm, "");
    for (in.platform.addons, addon_files.items) |ad, name| try m.put(try std.fmt.allocPrint(a, "{s}/{s}", .{ boink_dir, name.text }), ad.text, "");
    var hosts_made: hostsm.Out = .{};
    {
        var hashed_files: std.ArrayList([]const u8) = .empty;
        for (m.files.items) |f| if (std.mem.startsWith(u8, f.path, boink_dir ++ "/") and !std.mem.eql(u8, f.path, boink_dir ++ "/boot.js")) try hashed_files.append(a, f.path);
        hosts_made = try hostsm.make(a, .{
            .base = in.web.base,
            .hash = in.web.urls == .hash,
            .site_path = in.web.path,
            .statics = in.statics orelse &.{},
            .patterns = in.dynamics,
            .hashed = hashed_files.items,
            .app = m.app_hosts,
        });
        if (hosts_made.azure_error) |why| try m.fail(try std.fs.path.join(a, &.{ www_dir, "hosts", "staticwebapp.config.json" }), "WEB HOSTS", "{s}: boink merges its routes into it.", .{why});
        for (hosts_made.site) |f| try m.put(f.path, f.data, "");
    }
    for (www.items) |f| try m.put(f.path, f.data, try std.fs.path.join(a, &.{ www_dir, f.path }));
    if (m.errors > 0) return .{ .messages = m.out.items, .errors = m.errors };
    std.mem.sort(File, m.files.items, {}, struct {
        fn lt(_: void, x: File, y: File) bool {
            return std.mem.lessThan(u8, x.path, y.path);
        }
    }.lt);
    var host_files: std.ArrayList([]const u8) = .empty;
    for (hosts_made.site) |f| try host_files.append(a, f.path);
    const project = try a.alloc(File, hosts_made.project.len);
    for (hosts_made.project, project) |h, *f| f.* = .{ .path = h.path, .data = h.data };
    return .{
        .files = m.files.items,
        .messages = m.out.items,
        .pages = pages,
        .hosts = project,
        .rewrites = hosts_made.rewrites,
        .notes = hosts_made.notes,
        .host_files = host_files.items,
    };
}

fn isHostName(name: []const u8) bool {
    for (hostsm.site_names) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}

/// The files of `www/` (`rel` from it), but `index.html` (the template) and dot files.
fn walkWww(m: *Maker, www_dir: []const u8, rel: []const u8, template: *?[]const u8, out: *std.ArrayList(File)) !void {
    const a = m.a;
    const dir_path = if (rel.len == 0) www_dir else try std.fs.path.join(a, &.{ www_dir, rel });
    var d = Io.Dir.cwd().openDir(m.io, dir_path, .{ .iterate = true }) catch return;
    defer d.close(m.io);
    const Ent = struct { name: []const u8, kind: Io.File.Kind };
    var names: std.ArrayList(Ent) = .empty;
    var it = d.iterate();
    while (try it.next(m.io)) |e| {
        // A dot file is not copied; `.htaccess` is looked at (it is a host config), and so is
        // every file of `www/hosts/`.
        if (e.name.len == 0) continue;
        if (e.name[0] == '.' and !(std.mem.eql(u8, rel, "hosts") or (rel.len == 0 and std.mem.eql(u8, e.name, ".htaccess")))) continue;
        try names.append(a, .{ .name = try a.dupe(u8, e.name), .kind = e.kind });
    }
    std.mem.sort(Ent, names.items, {}, struct {
        fn lt(_: void, x: Ent, y: Ent) bool {
            return std.mem.lessThan(u8, x.name, y.name);
        }
    }.lt);
    for (names.items) |e| {
        const sub = if (rel.len == 0) e.name else try std.fmt.allocPrint(a, "{s}/{s}", .{ rel, e.name });
        switch (e.kind) {
            .directory => {
                if (rel.len == 0 and std.mem.eql(u8, e.name, boink_dir)) {
                    var dg: diagm.Diag = .{ .gpa = a, .file = try std.fs.path.join(a, &.{ www_dir, e.name }), .src = "" };
                    if (dg.report(0, "WEB PATH", "`_boink/` is the directory of boink's own files in a site (the boot, the runtime, the wasm). Rename this directory.", .{}) == error.OutOfMemory) return error.OutOfMemory;
                    try m.out.appendSlice(a, dg.out.items);
                    m.errors += 1;
                    continue;
                }
                if (std.mem.eql(u8, rel, "hosts")) {
                    try m.fail(try std.fs.path.join(a, &.{ www_dir, sub }), "WEB HOSTS", "`www/hosts/` holds the app's own rules for a host config that boink writes (`_redirects`, `_headers`, `.htaccess`, `staticwebapp.config.json`), no directory.", .{});
                    continue;
                }
                try walkWww(m, www_dir, sub, template, out);
            },
            .file, .sym_link => {
                const data = d.readFileAlloc(m.io, e.name, a, .limited(1 << 30)) catch continue;
                if (std.mem.eql(u8, rel, "hosts")) {
                    if (std.mem.eql(u8, e.name, "_redirects")) {
                        m.app_hosts.redirects = data;
                    } else if (std.mem.eql(u8, e.name, "_headers")) {
                        m.app_hosts.headers = data;
                    } else if (std.mem.eql(u8, e.name, ".htaccess")) {
                        m.app_hosts.htaccess = data;
                    } else if (std.mem.eql(u8, e.name, "staticwebapp.config.json")) {
                        m.app_hosts.azure = data;
                    } else try m.fail(try std.fs.path.join(a, &.{ www_dir, sub }), "WEB HOSTS", "boink reads `_redirects`, `_headers`, `.htaccess` and `staticwebapp.config.json` here: the app's own rules for the host config of that name, which boink writes before its own. Move or remove this file.", .{});
                    continue;
                }
                if (rel.len == 0 and isHostName(e.name)) {
                    try m.fail(try std.fs.path.join(a, &.{ www_dir, sub }), "WEB CLASH", "boink writes `{s}` in the site (the rules of the routes, the 404 page and caching), so a file of `www/` cannot have its name: one of the two rule sets would silently win. Put the app's own rules in `www/hosts/{s}`: boink writes them before its own.", .{ e.name, e.name });
                    continue;
                }
                if (rel.len == 0 and std.mem.eql(u8, e.name, "index.html")) {
                    template.* = data;
                } else try out.append(a, .{ .path = sub, .data = data });
            },
            else => {},
        }
    }
}

const Tags = struct {
    /// The CSP meta (empty when the template has its own), the preloads, and the boot script.
    csp: []const u8,
    links: []const u8,
    script: []const u8,
};

fn tagsOf(a: Allocator, prefix: []const u8, runtime_name: []const u8, wasm_name: []const u8, boot_url: []const u8, template: ?[]const u8) !Tags {
    const own_csp = if (template) |t| hasCsp(t) else false;
    return .{
        .csp = if (own_csp) "" else "<meta http-equiv=\"Content-Security-Policy\" content=\"script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'\">\n",
        .links = try std.fmt.allocPrint(a, "<link rel=\"modulepreload\" href=\"{s}{s}/{s}\">\n<link rel=\"preload\" href=\"{s}{s}/{s}\" as=\"fetch\" crossorigin>\n", .{ prefix, boink_dir, runtime_name, prefix, boink_dir, wasm_name }),
        .script = try std.fmt.allocPrint(a, "<script type=\"module\" src=\"{s}\"></script>\n", .{boot_url}),
    };
}

/// `needle` in `h` from `from`, ignoring ASCII case.
fn ifind(h: []const u8, needle: []const u8, from: usize) ?usize {
    return std.ascii.findIgnoreCasePos(h, from, needle);
}

fn hasCsp(t: []const u8) bool {
    var at: usize = 0;
    while (ifind(t, "http-equiv", at)) |p| : (at = p + 1) {
        const rest = t[p + "http-equiv".len ..];
        const end = @min(rest.len, 60);
        if (ifind(rest[0..end], "content-security-policy", 0) != null) return true;
    }
    return false;
}

/// The app's `www/index.html` with boink's tags before `</head>`; null after a WEB SHELL
/// message.
fn spliceTemplate(m: *Maker, shown: []const u8, t: []const u8, tags: Tags) !?[]const u8 {
    const a = m.a;
    var d: diagm.Diag = .{ .gpa = a, .file = shown, .src = t };
    const why: ?struct { at: usize, text: []const u8 } = blk: {
        var from: usize = 0;
        while (std.mem.indexOfPos(u8, t, from, "runtime")) |p| : (from = p + 1) {
            if (scriptAround(t, p)) break :blk .{ .at = p, .text = "This page loads runtime.js. boink writes the boot of a site (`_boink/boot.js`, with the runtime, the wasm and the options): remove the script." };
        }
        if (std.mem.indexOf(u8, t, "mount(")) |p| break :blk .{ .at = p, .text = "This page calls `mount`. boink writes the boot of a site (`_boink/boot.js`, with the runtime, the wasm and the options): remove the script." };
        if (ifind(t, "</head>", 0) == null) break :blk .{ .at = 0, .text = "This page has no `</head>`: boink adds its tags (the CSP, the preloads and the boot script) before it." };
        const n = std.mem.count(u8, t, "id=\"app\"") + std.mem.count(u8, t, "id='app'");
        if (n != 1) break :blk .{ .at = 0, .text = "This page has to have one element with `id=\"app\"`: the app mounts there." };
        break :blk null;
    };
    if (why) |w| {
        if (d.report(w.at, "WEB SHELL", "{s}", .{w.text}) == error.OutOfMemory) return error.OutOfMemory;
        try m.out.appendSlice(a, d.out.items);
        m.errors += 1;
        return null;
    }
    const close = ifind(t, "</head>", 0).?;
    return try std.mem.concat(a, u8, &.{ t[0..close], tags.csp, tags.links, tags.script, t[close..] });
}

/// Whether `p` is in a `<script ...>` tag's attributes (the page loads runtime.js).
fn scriptAround(t: []const u8, p: usize) bool {
    const open = std.mem.lastIndexOfScalar(u8, t[0..p], '<') orelse return false;
    return std.ascii.startsWithIgnoreCase(t[open..], "<script") or std.ascii.startsWithIgnoreCase(t[open..], "<link");
}

fn bootText(a: Allocator, in: Input, prefix: []const u8, rel: bool, runtime_name: []const u8, wasm_name: []const u8, addons: []const Addon) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    // In the file itself (`_boink/boot.js`) a relative name is a name beside it.
    const here: []const u8 = if (rel) "./" else try std.fmt.allocPrint(a, "{s}{s}/", .{ prefix, boink_dir });
    const routed = in.statics != null;
    const hash = in.web.urls == .hash;
    try o.print(a, "import {{ mount }} from '{s}{s}';\n", .{ here, runtime_name });
    if (routed) try o.appendSlice(a, "const f = document.getElementById('boink-flags');\n");
    if (routed and !hash) {
        const cut = if (std.mem.eql(u8, in.web.base, "/")) 0 else in.web.base.len;
        try o.print(a, "const at = location.pathname.slice({d}) || '/';\n", .{cut});
    }
    try o.appendSlice(a, "window.app = await mount({\n");
    if (rel) {
        try o.print(a, "  wasm: new URL('{s}{s}', import.meta.url).href,\n", .{ here, wasm_name });
    } else try o.print(a, "  wasm: '{s}{s}',\n", .{ here, wasm_name });
    try o.appendSlice(a, "  root: document.getElementById('app'),\n");
    if (!routed) {
        try o.appendSlice(a, "  flags: '',\n");
    } else if (hash) {
        try o.appendSlice(a, "  flags: f ? JSON.parse(f.textContent) : `${location.hash.slice(1) || '/'}\\n${history.state?.i ?? 0}`,\n  hydrate: !!f,\n");
    } else {
        try o.appendSlice(a, "  flags: f ? JSON.parse(f.textContent) : `${at}${location.search}${location.hash}\\n${history.state?.i ?? 0}`,\n  hydrate: !!f,\n");
    }
    try o.print(a, "  check: {s},\n", .{if (in.check) "true" else "false"});
    // `<base>:`; the same for every build of the app, whatever the hashes of the files.
    try o.print(a, "  storagePrefix: '{s}:',\n", .{if (hash) "/" else in.web.base});
    if (addons.len > 0) {
        try o.appendSlice(a, "  addons: { ");
        for (addons, 0..) |ad, k| try o.print(a, "{s}{s}: () => import('{s}{s}')", .{ if (k == 0) "" else ", ", ad.name, here, ad.text });
        try o.appendSlice(a, " },\n");
    }
    try o.appendSlice(a, "});\n");
    return o.items;
}

// ---- the files on disk ----

/// The manifest of the last build: `.boink/<name>/site-manifest`.
pub fn manifestPath(a: Allocator, app_dir: []const u8, name: []const u8) ![]const u8 {
    return std.fs.path.join(a, &.{ app_dir, ".boink", name, "site-manifest" });
}

/// Writes the site into `out_dir`: the files of the last manifest are removed first (and their
/// empty directories), then `files` are written and the manifest says which.
pub fn write(a: Allocator, io: Io, out_dir: []const u8, manifest: []const u8, files: []const File) !void {
    const cwd = Io.Dir.cwd();
    if (cwd.readFileAlloc(io, manifest, a, .limited(16 << 20))) |old| {
        var lines = std.mem.splitScalar(u8, old, '\n');
        var dirs: std.ArrayList([]const u8) = .empty;
        while (lines.next()) |l| {
            if (l.len == 0 or std.mem.indexOf(u8, l, "..") != null or l[0] == '/') continue;
            const p = try std.fs.path.join(a, &.{ out_dir, l });
            cwd.deleteFile(io, p) catch {};
            var up = std.fs.path.dirname(l);
            while (up) |u| : (up = std.fs.path.dirname(u)) try dirs.append(a, try std.fs.path.join(a, &.{ out_dir, u }));
        }
        // Deepest first; a directory with a file of the user's stays.
        std.mem.sort([]const u8, dirs.items, {}, struct {
            fn lt(_: void, x: []const u8, y: []const u8) bool {
                return x.len > y.len;
            }
        }.lt);
        for (dirs.items) |dp| cwd.deleteDir(io, dp) catch {};
    } else |_| {}
    try cwd.createDirPath(io, out_dir);
    var list: std.ArrayList(u8) = .empty;
    for (files) |f| {
        const p = try std.fs.path.join(a, &.{ out_dir, f.path });
        if (std.fs.path.dirname(p)) |dir| try cwd.createDirPath(io, dir);
        try cwd.writeFile(io, .{ .sub_path = p, .data = f.data });
        try list.print(a, "{s}\n", .{f.path});
    }
    try cwd.createDirPath(io, std.fs.path.dirname(manifest).?);
    try cwd.writeFile(io, .{ .sub_path = manifest, .data = list.items });
}

/// The build summary: `site: dist/ (index.html, 3 static pages, 404.html; 200 rewrites for
/// posts/[id=U64])`, the host configs written, the files to merge and what a host cannot do.
pub fn summary(a: Allocator, out_dir: []const u8, hosts_dir: []const u8, made: Made) ![]const u8 {
    const dir = if (std.mem.startsWith(u8, out_dir, "./")) out_dir[2..] else out_dir;
    var o: std.ArrayList(u8) = .empty;
    try o.print(a, "site: {s}/ (index.html, ", .{dir});
    if (made.pages > 0) try o.print(a, "{d} static page{s}, ", .{ made.pages, if (made.pages == 1) "" else "s" });
    try o.appendSlice(a, "404.html");
    if (made.rewrites.len > 0) {
        try o.appendSlice(a, "; 200 rewrites for ");
        for (made.rewrites, 0..) |r, k| try o.print(a, "{s}{s}", .{ if (k == 0) "" else ", ", r });
    }
    try o.appendSlice(a, ")\n");
    try o.appendSlice(a, "hosts: ");
    for (made.host_files, 0..) |f, k| try o.print(a, "{s}{s}/{s}", .{ if (k == 0) "" else ", ", dir, f });
    try o.appendSlice(a, "\nmerge: ");
    const hd = if (std.mem.startsWith(u8, hosts_dir, "./")) hosts_dir[2..] else hosts_dir;
    try o.print(a, "{s}/{{", .{hd});
    for (made.hosts, 0..) |f, k| try o.print(a, "{s}{s}", .{ if (k == 0) "" else ",", f.path });
    try o.appendSlice(a, "} (see RECIPES \"Deploy a site\")\n");
    for (made.notes) |n| try o.print(a, "note: {s}\n", .{n});
    return o.items;
}

/// The host configs that the user merges: `.boink/<app>/hosts/`, written again by each build.
pub fn writeHosts(a: Allocator, io: Io, dir: []const u8, files: []const File) !void {
    const cwd = Io.Dir.cwd();
    try cwd.createDirPath(io, dir);
    for (files) |f| try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ dir, f.path }), .data = f.data });
}

/// `.boink/<app>/hosts`.
pub fn hostsPath(a: Allocator, app_dir: []const u8, name: []const u8) ![]const u8 {
    return std.fs.path.join(a, &.{ app_dir, ".boink", name, "hosts" });
}

// ---- the platform's files ----

/// The runtime and the add-ons of the app's web platform: the `www/` of the release bundle
/// (stripped of comments), or the `www/` beside a platform file of this repository, whose
/// files `node scripts/strip-js-comments.mjs` strips when it can. Null with the reason.
pub fn loadPlatform(a: Allocator, io: Io, env: *const std.process.Environ.Map, app_dir: []const u8, app_src: []const u8, stage_dir: []const u8) !union(enum) { ok: Platform, fail: []const u8 } {
    const spec = stagem.platformString(app_src) orelse return .{ .fail = "the app names no platform" };
    var www: []const u8 = undefined;
    var repo = false;
    if (stagem.isUrl(spec)) {
        const hash = stagem.urlHash(spec) orelse return .{ .fail = "the platform URL has no content hash" };
        const dir = try stagem.cacheDir(a, env, hash) orelse return .{ .fail = "neither XDG_CACHE_HOME nor HOME is set: roc's package cache is unknown" };
        www = try std.fs.path.join(a, &.{ dir, "www" });
    } else {
        const cwd = try std.process.currentPathAlloc(io, a);
        const file = try std.fs.path.resolveAlloc(a, &.{ cwd, app_dir, spec });
        www = try std.fs.path.join(a, &.{ std.fs.path.dirname(file) orelse ".", "www" });
        repo = true;
    }
    const runtime_path = try std.fs.path.join(a, &.{ www, "runtime.js" });
    const runtime = try readJs(a, io, env, www, "runtime.js", repo, stage_dir) orelse
        return .{ .fail = try std.fmt.allocPrint(a, "the platform has no {s}", .{runtime_path}) };
    var ads: std.ArrayList(Addon) = .empty;
    for (addon_names) |name| {
        const file = try std.fmt.allocPrint(a, "{s}.js", .{name});
        if (try readJs(a, io, env, www, file, repo, stage_dir)) |text| try ads.append(a, .{ .name = name, .text = text });
    }
    return .{ .ok = .{ .runtime = runtime, .addons = ads.items } };
}

/// `www/<file>`; in this repository (`repo`) without its comments when node and the script
/// are there (the release bundle's file has none).
fn readJs(a: Allocator, io: Io, env: *const std.process.Environ.Map, www: []const u8, file: []const u8, repo: bool, stage_dir: []const u8) !?[]const u8 {
    const path = try std.fs.path.join(a, &.{ www, file });
    const text = Io.Dir.cwd().readFileAlloc(io, path, a, .limited(16 << 20)) catch return null;
    if (!repo) return text;
    const script = try std.fs.path.join(a, &.{ www, "..", "..", "..", "scripts", "strip-js-comments.mjs" });
    Io.Dir.cwd().access(io, script, .{}) catch return text;
    try Io.Dir.cwd().createDirPath(io, stage_dir);
    const out = try std.fs.path.join(a, &.{ stage_dir, file });
    const res = std.process.run(a, io, .{ .argv = &.{ env.get("NODE") orelse "node", script, path, out } }) catch return text;
    if (res.term != .exited or res.term.exited != 0) return text;
    return Io.Dir.cwd().readFileAlloc(io, out, a, .limited(16 << 20)) catch text;
}

/// Whether the app is a web app: its platform line is the web platform (a path or the release URL).
pub fn isWeb(app_src: []const u8) bool {
    const row = flavor.appPlatform(app_src) orelse return false;
    return row.platform == .web;
}

// ---- tests ----

fn listOf(a: Allocator, files: []const File) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (files) |f| try o.print(a, "{s}\n", .{f.path});
    return o.items;
}

fn fileOf(files: []const File, path: []const u8) []const u8 {
    for (files) |f| if (std.mem.eql(u8, f.path, path)) return f.data;
    return "";
}

fn testIn(statics: ?[]const []const u8, web: pluginm.Web) Input {
    return .{
        .app_dir = "/nonexistent-boink-site-test",
        .name = "app",
        .web = web,
        .wasm = "wasm-bytes",
        .platform = .{ .runtime = "export const mount = 1;", .addons = &.{.{ .name = "router", .text = "export const router = 1;" }} },
        .statics = statics,
    };
}

test "site: an app with no routes at base / has relative URLs, index.html and 404.html" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const s = try make(a, std.testing.io, testIn(null, .{}));
    try std.testing.expectEqual(@as(u32, 0), s.errors);
    try std.testing.expectEqual(@as(usize, 0), s.pages);
    try std.testing.expect(std.mem.startsWith(u8, try listOf(a, s.files), ".htaccess\n.nojekyll\n404.html\n_boink/app."));
    const index = fileOf(s.files, "index.html");
    try std.testing.expect(std.mem.indexOf(u8, index, "<link rel=\"modulepreload\" href=\"_boink/runtime.") != null);
    try std.testing.expect(std.mem.indexOf(u8, index, "<script type=\"module\" src=\"_boink/boot.js\"></script>") != null);
    try std.testing.expectEqualStrings(index, fileOf(s.files, "404.html"));
    const boot = fileOf(s.files, "_boink/boot.js");
    try std.testing.expect(std.mem.indexOf(u8, boot, "flags: '',") != null);
    try std.testing.expect(std.mem.indexOf(u8, boot, "storagePrefix: '/:',") != null);
}

test "site: dev (boink dev) names the files under _boink/ without a hash, under the base" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var in = testIn(&.{"/about"}, .{ .base = "/docs" });
    in.dev = true;
    in.check = true;
    const s = try make(a, std.testing.io, in);
    try std.testing.expectEqual(@as(u32, 0), s.errors);
    const boot = fileOf(s.files, "_boink/boot.js");
    try std.testing.expect(std.mem.indexOf(u8, boot, "from '/docs/_boink/runtime.js'") != null);
    try std.testing.expect(std.mem.indexOf(u8, boot, "wasm: '/docs/_boink/app.wasm',") != null);
    try std.testing.expect(std.mem.indexOf(u8, boot, "router: () => import('/docs/_boink/router.js')") != null);
    try std.testing.expect(std.mem.indexOf(u8, boot, "check: true,") != null);
    try std.testing.expect(std.mem.indexOf(u8, fileOf(s.files, "index.html"), "href=\"/docs/_boink/runtime.js\"") != null);
}

test "site: static routes get x.html and x/index.html, a base goes in every URL, the hash names follow the content" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const s = try make(a, std.testing.io, testIn(&.{ "/about", "/docs/api" }, .{ .base = "/docs" }));
    try std.testing.expectEqual(@as(usize, 2), s.pages);
    const list = try listOf(a, s.files);
    for ([_][]const u8{ "about.html\n", "about/index.html\n", "docs/api.html\n", "docs/api/index.html\n", "index.html\n", "404.html\n" }) |p|
        try std.testing.expect(std.mem.indexOf(u8, list, p) != null);
    try std.testing.expect(std.mem.indexOf(u8, list, "posts") == null);
    try std.testing.expect(std.mem.indexOf(u8, fileOf(s.files, "about.html"), "src=\"/docs/_boink/boot.js\"") != null);
    const boot = fileOf(s.files, "_boink/boot.js");
    try std.testing.expect(std.mem.indexOf(u8, boot, "location.pathname.slice(5) || '/'") != null);
    try std.testing.expect(std.mem.indexOf(u8, boot, "storagePrefix: '/docs:',") != null);
    try std.testing.expect(std.mem.indexOf(u8, boot, "addons: { router: () => import('/docs/_boink/router.") != null);
    // The boot names the hashed files that the site has.
    var it = std.mem.splitScalar(u8, list, '\n');
    while (it.next()) |p| {
        if (!std.mem.startsWith(u8, p, "_boink/") or std.mem.eql(u8, p, "_boink/boot.js")) continue;
        try std.testing.expect(std.mem.indexOf(u8, boot, p["_boink/".len..]) != null);
    }
    // Another wasm: another name, in the boot too.
    var in2 = testIn(&.{"/about"}, .{ .base = "/docs" });
    in2.wasm = "other-bytes";
    const s2 = try make(a, std.testing.io, in2);
    try std.testing.expect(!std.mem.eql(u8, fileOf(s2.files, "_boink/boot.js"), boot));
}

test "site: hash URLs read the route from the fragment" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const s = try make(a, std.testing.io, testIn(&.{}, .{ .urls = .hash }));
    const boot = fileOf(s.files, "_boink/boot.js");
    try std.testing.expect(std.mem.indexOf(u8, boot, "location.hash.slice(1) || '/'") != null);
    try std.testing.expect(std.mem.indexOf(u8, boot, "const at") == null);
}

test "site: the template gets boink's tags before </head>, its own CSP is kept, a script of its own is WEB SHELL" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var m: Maker = .{ .a = a, .io = std.testing.io, .in = testIn(null, .{}) };
    const tags = try tagsOf(a, "", "runtime.x.js", "app.y.wasm", "_boink/boot.js", null);
    const ok = (try spliceTemplate(&m, "www/index.html", "<html><head><title>T</title></head><body><div id=\"app\"></div></body></html>", tags)).?;
    try std.testing.expect(std.mem.indexOf(u8, ok, "<title>T</title><meta http-equiv=\"Content-Security-Policy\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, ok, "boot.js\"></script>\n</head>") != null);
    const own = "<html><head><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'self'\"></head><body><div id=\"app\"></div></body></html>";
    try std.testing.expect(hasCsp(own));
    try std.testing.expect(!hasCsp("<meta http-equiv=\"refresh\" content=\"5\"><p>text text text text text text text text</p>Content-Security-Policy"));
    for ([_][]const u8{
        "<head><script type=\"module\" src=\"./runtime.js\"></script></head><div id=\"app\"></div>",
        "<head></head><div id=\"app\"></div><script type=\"module\">await mount({})</script>",
        "<head></head><div id=\"x\"></div>",
        "<div id=\"app\"></div>",
    }) |bad| {
        try std.testing.expect(try spliceTemplate(&m, "www/index.html", bad, tags) == null);
    }
    try std.testing.expectEqual(@as(u32, 4), m.errors);
    try std.testing.expect(std.mem.indexOf(u8, m.out.items, "── ● WEB SHELL ── www/index.html") != null);
}
