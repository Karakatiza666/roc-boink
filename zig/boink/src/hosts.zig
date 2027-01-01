//! The host configs of a site (RT16g): what each static host needs to answer the URLs of a
//! routed app the way the router expects (docs: GUIDE "Deploy a site").
//!
//! Three answers per URL: a static route has its shell file (200); a URL of a route with a
//! parameter (`/posts/7`, `/fr/docs`, `/docs/guide/x`) is answered with the shell by a rewrite
//! (200), and the router decides in the browser; anything else is `404.html` with status 404.
//! The patterns come from the route table (`routes.Tree.dynamics`), after the base.
//!
//! In the site (the host reads them from the deployed directory): `_redirects` (Netlify,
//! Cloudflare Pages, GitLab Pages), `_headers` (Netlify, Cloudflare Pages),
//! `staticwebapp.config.json` (Azure Static Web Apps), `.htaccess` (Apache) and `.nojekyll`
//! (GitHub Pages). In `.boink/<app>/hosts/` (the host reads them from the project, so the user
//! merges them): `vercel.json`, `firebase.json`, `nginx.conf` and `Caddyfile`.
//!
//! The app's own rules are in `www/hosts/<file>` (`_redirects`, `_headers`, `.htaccess`,
//! `staticwebapp.config.json`): written before boink's rules (JSON: merged, the app's routes
//! first).
//!
//! With a static export (`.export`) `/` is the rendered home page, so a rewrite goes to the empty
//! shell in a directory of its own (`Input.shell`), and the routes whose `pages` are exported
//! have none (site.zig leaves them out): another value is a 404.
//!
//! `.urls(Hash)` has no rewrite rules: one `index.html` answers every route. The caching rules
//! (the hashed files of `_boink/` immutable, `boot.js` and the shells revalidated) and the 404
//! page are still written.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// One segment of the pattern of a route with a parameter: a static word, a parameter (`name`)
/// or the rest of the path (last).
pub const Seg = struct {
    kind: enum { static, param, rest },
    text: []const u8,
    /// A parameter: what its text can be, for the pages of the router (export.zig `pagesRe`).
    re: []const u8 = "[^/]+",
};

/// A route pattern after the base, and its route as the user wrote it (`posts/[...rest]`) for
/// the summary. `exported`: a static export writes a file for each URL of the route, so another
/// URL is a 404 and has no rewrite.
pub const Pattern = struct { segs: []const Seg, label: []const u8 = "", exported: bool = false };

pub const File = struct { path: []const u8, data: []const u8 };

/// The app's own rules (`www/hosts/`); null where the app has none.
pub const AppRules = struct {
    redirects: ?[]const u8 = null,
    headers: ?[]const u8 = null,
    htaccess: ?[]const u8 = null,
    azure: ?[]const u8 = null,
};

/// The names of the host configs that boink writes in a site: a file of `www/` with one of them
/// is WEB CLASH (the app's rules go in `www/hosts/`).
pub const site_names = [_][]const u8{ "_redirects", "_headers", "staticwebapp.config.json", ".htaccess" };

pub const Input = struct {
    /// `/` or `/docs`.
    base: []const u8 = "/",
    hash: bool = false,
    /// The directory of the site, as the user wrote it (`dist`): firebase's `public`.
    site_path: []const u8 = "dist",
    /// The URL paths of the static routes (`/about`).
    statics: []const []const u8 = &.{},
    patterns: []const Pattern = &.{},
    /// The routes with a parameter whose pages have files (a static export).
    rendered: []const Pattern = &.{},
    /// The directory of the shell that a rewrite answers with, from the site: "" or `x/`.
    shell: []const u8 = "",
    /// The hashed files of `_boink/`, as paths of the site (`_boink/runtime.3f9a1c07.js`).
    hashed: []const []const u8 = &.{},
    app: AppRules = .{},
};

pub const Out = struct {
    /// Files of the site, and files of `.boink/<app>/hosts/` (paths from that directory).
    site: []const File = &.{},
    project: []const File = &.{},
    /// The routes that get a rewrite (labels, once each), and what a host cannot express.
    rewrites: []const []const u8 = &.{},
    notes: []const []const u8 = &.{},
    /// Why the app's `staticwebapp.config.json` is not usable; null: fine.
    azure_error: ?[]const u8 = null,
};

const immutable = "public, max-age=31536000, immutable";
const revalidate = "no-cache";

const Style = enum { netlify, vercel };

const C = struct {
    a: Allocator,
    in: Input,
    /// `` for base `/`, else the base.
    pre: []const u8,
    /// `/` or `/docs/`: the directory of the site.
    root: []const u8,
    /// The target of a rewrite: `root`, or the directory of `Input.shell` in it.
    shell: []const u8 = "",
    pats: []const Pattern,
};

/// The patterns of `in`, each shape once (two routes with the same shape and other names or
/// types ask one rule).
fn distinct(a: Allocator, pats: []const Pattern) ![]const Pattern {
    var out: std.ArrayList(Pattern) = .empty;
    for (pats) |p| {
        const dup = for (out.items) |q| {
            if (q.segs.len != p.segs.len) continue;
            const same = for (q.segs, p.segs) |x, y| {
                if (x.kind != y.kind) break false;
                if (x.kind == .static and !std.mem.eql(u8, x.text, y.text)) break false;
            } else true;
            if (same) break true;
        } else false;
        if (!dup) try out.append(a, p);
    }
    return out.items;
}

fn context(a: Allocator, in: Input) !C {
    const pre: []const u8 = if (std.mem.eql(u8, in.base, "/")) "" else in.base;
    return .{
        .a = a,
        .in = in,
        .pre = pre,
        .root = if (pre.len == 0) "/" else try std.fmt.allocPrint(a, "{s}/", .{pre}),
        .shell = try std.fmt.allocPrint(a, "{s}/{s}", .{ pre, in.shell }),
        .pats = if (in.hash) &.{} else try distinct(a, in.patterns),
    };
}

pub fn make(a: Allocator, in: Input) !Out {
    const c = try context(a, in);
    const pre = c.pre;
    var site: std.ArrayList(File) = .empty;
    if (try redirects(c)) |t| try site.append(a, .{ .path = "_redirects", .data = t });
    try site.append(a, .{ .path = "_headers", .data = try headers(c) });
    var azure_error: ?[]const u8 = null;
    var notes: std.ArrayList([]const u8) = .empty;
    const azure = try azureConfig(c, &notes, &azure_error);
    try site.append(a, .{ .path = "staticwebapp.config.json", .data = azure });
    try site.append(a, .{ .path = ".htaccess", .data = try htaccess(c) });
    try site.append(a, .{ .path = ".nojekyll", .data = "" });
    const project = try a.dupe(File, &.{
        .{ .path = "vercel.json", .data = try vercel(c) },
        .{ .path = "firebase.json", .data = try firebase(c) },
        .{ .path = "nginx.conf", .data = try nginx(c) },
        .{ .path = "Caddyfile", .data = try caddy(c) },
    });
    var labels: std.ArrayList([]const u8) = .empty;
    for (c.pats) |p| {
        const seen = for (labels.items) |l| {
            if (std.mem.eql(u8, l, p.label)) break true;
        } else false;
        if (!seen) try labels.append(a, p.label);
    }
    if (pre.len > 0) try notes.append(a, try std.fmt.allocPrint(a, "base {s}: move _redirects and _headers to the published root", .{in.base}));
    return .{ .site = site.items, .project = project, .rewrites = labels.items, .notes = notes.items, .azure_error = azure_error };
}

/// The host configs of a project of many apps (web-tooling 3.4.2), one `Input` for each app at its own
/// base: one set at the root of the site. `own`: the project's own rules (its `www/hosts/`), first.
///
/// | File | Merge |
/// |---|---|
/// | `_redirects`, `_headers`, Azure `routes`, Vercel and Firebase `rewrites` and `headers` | the rules of each app, the longer bases first: a host takes the first rule that matches, so a rule of the app at `/` never answers the URL of another app that has a rule |
/// | Azure `responseOverrides` | one for the site: `404` is `/404.html` |
/// | `.htaccess` | only that of the root: Apache reads the `.htaccess` of each directory, so the file of another app stays in the directory of its base |
/// | `nginx.conf`, `Caddyfile` | the app at a base other than `/` has its locations in a block of its own, with its own 404 page |
pub fn makeMany(a: Allocator, apps: []const Input, own: AppRules, site_path: []const u8) !Out {
    const sorted = try a.dupe(Input, apps);
    std.mem.sort(Input, sorted, {}, struct {
        fn lt(_: void, x: Input, y: Input) bool {
            return x.base.len > y.base.len;
        }
    }.lt);
    const cs = try a.alloc(C, sorted.len);
    for (sorted, cs) |in, *c| c.* = try context(a, in);
    var root: ?C = null;
    for (cs) |c| if (c.pre.len == 0) {
        root = c;
    };

    var site: std.ArrayList(File) = .empty;
    var red: std.ArrayList(u8) = .empty;
    for (cs) |c| if (try redirects(c)) |t| try red.appendSlice(a, try merged(a, t, ""));
    if (own.redirects != null or red.items.len > 0) try site.append(a, .{ .path = "_redirects", .data = try merged(a, own.redirects, red.items) });
    var hd: std.ArrayList(u8) = .empty;
    for (cs) |c| try hd.appendSlice(a, try headers(c));
    try site.append(a, .{ .path = "_headers", .data = try merged(a, own.headers, hd.items) });

    var notes: std.ArrayList([]const u8) = .empty;
    var azure_error: ?[]const u8 = null;
    var azures: std.ArrayList([]const u8) = .empty;
    if (own.azure) |t| try azures.append(a, t);
    // Before the apps: the 404 of another app's base is not that of the site.
    try azures.append(a, "{\"routes\": [], \"responseOverrides\": {\"404\": {\"rewrite\": \"/404.html\", \"statusCode\": 404}}}");
    for (cs) |c| try azures.append(a, try azureConfig(c, &notes, &azure_error));
    try site.append(a, .{ .path = "staticwebapp.config.json", .data = try mergeJson(a, azures.items, &.{ "routes", "responseOverrides" }, &azure_error) });
    if (root) |c| {
        var with_own = c;
        with_own.in.app.htaccess = if (own.htaccess) |t| try merged(a, t, c.in.app.htaccess orelse "") else c.in.app.htaccess;
        try site.append(a, .{ .path = ".htaccess", .data = try htaccess(with_own) });
    } else try site.append(a, .{ .path = ".htaccess", .data = try merged(a, own.htaccess, "# boink: Apache. The 404 page of the site; each app has its own .htaccess in the directory of its base.\nErrorDocument 404 /404.html\n") });
    try site.append(a, .{ .path = ".nojekyll", .data = "" });

    var vercels: std.ArrayList([]const u8) = .empty;
    var firebases: std.ArrayList([]const u8) = .empty;
    for (cs) |c| {
        try vercels.append(a, try vercel(c));
        var at_site = c;
        at_site.in.site_path = site_path;
        try firebases.append(a, try firebase(at_site));
    }
    var json_error: ?[]const u8 = null;
    var ng: std.ArrayList(u8) = .empty;
    try nginxHead(a, &ng, "");
    for (cs) |c| try nginxApp(c, &ng, c.pre.len > 0);
    try ng.appendSlice(a, "error_page 404 /404.html;\n");
    const project = try a.dupe(File, &.{
        .{ .path = "vercel.json", .data = try mergeJson(a, vercels.items, &.{ "rewrites", "headers" }, &json_error) },
        .{ .path = "firebase.json", .data = try mergeJson(a, firebases.items, &.{ "hosting.rewrites", "hosting.headers" }, &json_error) },
        .{ .path = "nginx.conf", .data = ng.items },
        .{ .path = "Caddyfile", .data = try caddyMany(a, cs) },
    });
    // boink wrote those, so they parse.
    std.debug.assert(json_error == null);

    var labels: std.ArrayList([]const u8) = .empty;
    for (cs) |c| for (c.pats) |p| try labels.append(a, try std.fmt.allocPrint(a, "{s}{s}", .{ c.root, p.label }));
    return .{ .site = site.items, .project = project, .rewrites = labels.items, .notes = notes.items, .azure_error = azure_error };
}

/// The JSON objects `texts` as one. At a path of `lists` (`hosting.rewrites`) an array has the items
/// of every text in order, and an object each key of every text once, the first. Any other key is
/// that of the first text with it. On a text that is not such an object, `bad` gets the reason and
/// the result is the texts before it.
fn mergeJson(a: Allocator, texts: []const []const u8, lists: []const []const u8, bad: *?[]const u8) error{OutOfMemory}![]const u8 {
    const J = std.json;
    var out: J.Value = .{ .object = .empty };
    for (texts) |t| {
        const v = J.parseFromSliceLeaky(J.Value, a, t, .{}) catch {
            bad.* = "this file is not valid JSON";
            break;
        };
        if (v != .object) {
            bad.* = "this file is not a JSON object";
            break;
        }
        try mergeObject(a, &out.object, v.object, lists, "", bad);
    }
    var w: std.Io.Writer.Allocating = .init(a);
    J.Stringify.value(out, .{ .whitespace = .indent_2 }, &w.writer) catch return error.OutOfMemory;
    w.writer.writeByte('\n') catch return error.OutOfMemory;
    return w.written();
}

fn mergeObject(a: Allocator, into: *std.json.ObjectMap, from: std.json.ObjectMap, lists: []const []const u8, at: []const u8, bad: *?[]const u8) error{OutOfMemory}!void {
    var it = from.iterator();
    while (it.next()) |e| {
        const key = e.key_ptr.*;
        const path = if (at.len == 0) key else try std.fmt.allocPrint(a, "{s}.{s}", .{ at, key });
        const listed = for (lists) |l| {
            if (std.mem.eql(u8, l, path)) break true;
        } else false;
        const inside = for (lists) |l| {
            if (std.mem.startsWith(u8, l, path) and l.len > path.len and l[path.len] == '.') break true;
        } else false;
        const old = into.getPtr(key);
        if (listed) switch (e.value_ptr.*) {
            .array => |items| if (old) |o| {
                if (o.* == .array) try o.array.appendSlice(items.items);
            } else {
                var copy: std.json.Array = .init(a);
                try copy.appendSlice(items.items);
                try into.put(a, key, .{ .array = copy });
            },
            // Each key once: that of the first text with it.
            .object => |keys| {
                if (old == null) try into.put(a, key, .{ .object = .empty });
                const o = into.getPtr(key).?;
                if (o.* != .object) continue;
                var ks = keys.iterator();
                while (ks.next()) |k| if (!o.object.contains(k.key_ptr.*)) try o.object.put(a, k.key_ptr.*, k.value_ptr.*);
            },
            else => bad.* = try std.fmt.allocPrint(a, "`{s}` is not an array or an object", .{path}),
        } else if (inside and e.value_ptr.* == .object) {
            if (old == null) try into.put(a, key, .{ .object = .empty });
            const o = into.getPtr(key).?;
            if (o.* == .object) try mergeObject(a, &o.object, e.value_ptr.object, lists, path, bad);
        } else if (old == null) try into.put(a, key, e.value_ptr.*);
    }
}

/// The `Caddyfile` of a project: each app at a base other than `/` in a `handle` of its own, the
/// longer bases first, and the app at `/` in the last `handle`; a 404 page for each.
fn caddyMany(a: Allocator, cs: []const C) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try caddyHead(a, &o, "");
    var errors: std.ArrayList(u8) = .empty;
    for (cs) |c| {
        const id = try matcherId(a, c.pre);
        if (c.pre.len > 0) {
            try o.print(a, "@app{s} path {s} {s}*\nhandle @app{s} {{\n", .{ id, c.pre, c.root, id });
            try errors.print(a, "    @missing{s} {{\n        expression {{err.status_code}} == 404\n        path {s} {s}*\n    }}\n    handle @missing{s} {{\n        rewrite * {s}404.html\n        file_server\n    }}\n", .{ id, c.pre, c.root, id, c.root });
        } else try o.appendSlice(a, "handle {\n");
        try caddyRules(c, &o, "    ", id);
        try o.appendSlice(a, "    try_files {path} {path}.html {path}/index.html\n");
        try caddyHeaders(c, &o, "    ");
        try o.appendSlice(a, "    file_server\n}\n");
    }
    try o.print(a, "handle_errors {{\n{s}    @missing expression {{err.status_code}} == 404\n    handle @missing {{\n        rewrite * /404.html\n        file_server\n    }}\n}}\n", .{errors.items});
    return o.items;
}

/// `_admin` for the base `/admin`, `_docs_v1` for `/docs/v1`: a part of a Caddy matcher name.
fn matcherId(a: Allocator, pre: []const u8) ![]const u8 {
    const id = try a.dupe(u8, pre);
    for (id) |*ch| if (!std.ascii.isAlphanumeric(ch.*)) {
        ch.* = '_';
    };
    return id;
}

// ---- the patterns ----

/// `/docs/posts/:id` (Netlify, Cloudflare Pages, GitLab Pages), `/docs/posts/*` for a rest; for
/// Vercel the rest is `:rest+`.
fn pathOf(c: C, p: Pattern, style: Style) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(c.a, c.pre);
    for (p.segs) |s| switch (s.kind) {
        .static => try o.print(c.a, "/{s}", .{s.text}),
        .param => try o.print(c.a, "/:{s}", .{s.text}),
        .rest => if (style == .netlify) try o.appendSlice(c.a, "/*") else try o.print(c.a, "/:{s}+", .{s.text}),
    };
    return o.items;
}

fn escRe(a: Allocator, s: []const u8, o: *std.ArrayList(u8)) !void {
    for (s) |ch| {
        if (std.mem.indexOfScalar(u8, "\\.+*?()|[]{}^$", ch) != null) try o.append(a, '\\');
        try o.append(a, ch);
    }
}

/// The regex of a pattern: from the root (`^/docs/posts/[^/]+/?$`) or, for a `.htaccess`, from
/// its directory (`^posts/[^/]+/?$`).
fn regexOf(c: C, p: Pattern, from_dir: bool) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try o.append(c.a, '^');
    if (!from_dir) try escRe(c.a, c.pre, &o);
    var rest = false;
    for (p.segs, 0..) |s, k| {
        if (k > 0 or !from_dir) try o.append(c.a, '/');
        switch (s.kind) {
            .static => try escRe(c.a, s.text, &o),
            .param => try o.appendSlice(c.a, "[^/]+"),
            .rest => {
                try o.appendSlice(c.a, ".+");
                rest = true;
            },
        }
    }
    if (!rest) try o.appendSlice(c.a, "/?");
    try o.append(c.a, '$');
    return o.items;
}

/// Azure's route: wildcards are only at the end, so the route is the static words before the
/// first parameter and `/*`. Null (with the reason) when a static word follows a parameter, or
/// no static word comes before it (`/*` would answer every URL, `_boink/` included).
fn azureRoute(c: C, p: Pattern) !?[]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(c.a, c.pre);
    var words: usize = 0;
    var open = false;
    for (p.segs) |s| switch (s.kind) {
        .static => {
            if (open) return null;
            try o.print(c.a, "/{s}", .{s.text});
            words += 1;
        },
        .param, .rest => open = true,
    };
    if (words == 0) return null;
    try o.appendSlice(c.a, "/*");
    return o.items;
}

// ---- text helpers ----

fn jq(a: Allocator, o: *std.ArrayList(u8), s: []const u8) !void {
    try o.append(a, '"');
    for (s) |ch| switch (ch) {
        '"' => try o.appendSlice(a, "\\\""),
        '\\' => try o.appendSlice(a, "\\\\"),
        '\n' => try o.appendSlice(a, "\\n"),
        else => try o.append(a, ch),
    };
    try o.append(a, '"');
}

/// `{ "source": ..., "headers": [{ "key": "Cache-Control", "value": ... }] }`.
fn jsonHeader(a: Allocator, o: *std.ArrayList(u8), indent: []const u8, source: []const u8, value: []const u8) !void {
    try o.print(a, "{s}{{ \"source\": ", .{indent});
    try jq(a, o, source);
    try o.appendSlice(a, ", \"headers\": [{ \"key\": \"Cache-Control\", \"value\": ");
    try jq(a, o, value);
    try o.appendSlice(a, " }] }");
}

/// The URL paths of the shells (revalidated): `/docs`, `/docs/`, `/docs/about`, ...
/// The pages of a static export are one pattern for each route. `slash`: also each with its
/// trailing `/`.
fn shellUrls(c: C, slash: bool, style: enum { netlify, vercel, glob }) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    const pre = c.pre;
    if (pre.len == 0) {
        try out.append(c.a, "/");
    } else {
        if (slash) try out.append(c.a, c.root) else try out.append(c.a, pre);
    }
    try out.append(c.a, try std.fmt.allocPrint(c.a, "{s}/index.html", .{pre}));
    try out.append(c.a, try std.fmt.allocPrint(c.a, "{s}/404.html", .{pre}));
    for (c.in.statics) |s| {
        try out.append(c.a, try std.fmt.allocPrint(c.a, "{s}{s}", .{ pre, s }));
        if (slash) try out.append(c.a, try std.fmt.allocPrint(c.a, "{s}{s}/", .{ pre, s }));
    }
    for (c.in.rendered) |p| {
        const rest = p.segs[p.segs.len - 1].kind == .rest;
        // `/*` is also the hashed files.
        if (rest and p.segs[0].kind != .static) continue;
        var u: std.ArrayList(u8) = .empty;
        if (style == .glob) {
            try u.appendSlice(c.a, pre);
            for (p.segs) |s| try u.print(c.a, "/{s}", .{switch (s.kind) {
                .static => s.text,
                .param => "*",
                .rest => "**",
            }});
        } else try u.appendSlice(c.a, try pathOf(c, p, if (style == .netlify) .netlify else .vercel));
        try out.append(c.a, u.items);
        if (slash and !rest) try out.append(c.a, try std.fmt.allocPrint(c.a, "{s}/", .{u.items}));
    }
    return out.items;
}

/// `<app text, ends in a newline>` then `ours`.
fn merged(a: Allocator, app: ?[]const u8, ours: []const u8) ![]const u8 {
    const t = app orelse return ours;
    if (t.len == 0) return ours;
    const nl: []const u8 = if (t[t.len - 1] == '\n') "" else "\n";
    return try std.mem.concat(a, u8, &.{ t, nl, ours });
}

// ---- the files of the site ----

/// Netlify, Cloudflare Pages and GitLab Pages: a rewrite with status 200 for each route with a
/// parameter. A rule applies only where no file matches, so the shells and `_boink/` are never
/// rewritten. The target is the directory of the base (Cloudflare redirects `.../index.html` to
/// `.../`, and a rewrite onto a path that redirects is what its loop check refuses). Null when
/// there is nothing to write.
fn redirects(c: C) !?[]const u8 {
    var o: std.ArrayList(u8) = .empty;
    if (c.pats.len > 0) {
        try o.appendSlice(c.a, "# boink: the routes with a parameter answer with the shell (200); the router shows the page.\n# An unknown URL has no rule: it gets 404.html with status 404.\n");
        for (c.pats) |p| {
            const path = try pathOf(c, p, .netlify);
            try o.print(c.a, "{s}  {s}  200\n", .{ path, c.shell });
            if (p.segs[p.segs.len - 1].kind != .rest) try o.print(c.a, "{s}/  {s}  200\n", .{ path, c.shell });
        }
    }
    if (c.in.app.redirects == null and o.items.len == 0) return null;
    return try merged(c.a, c.in.app.redirects, o.items);
}

/// Netlify and Cloudflare Pages: the hashed files are immutable, `boot.js` and the shells are
/// revalidated.
fn headers(c: C) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(c.a, "# boink: the hashed files of _boink/ never change; the boot and the shells are revalidated.\n");
    for (c.in.hashed) |h| try o.print(c.a, "{s}/{s}\n  Cache-Control: {s}\n", .{ c.pre, h, immutable });
    try o.print(c.a, "{s}/_boink/boot.js\n  Cache-Control: {s}\n", .{ c.pre, revalidate });
    for (try shellUrls(c, true, .netlify)) |u| try o.print(c.a, "{s}\n  Cache-Control: {s}\n", .{ u, revalidate });
    return try merged(c.a, c.in.app.headers, o.items);
}

/// Azure Static Web Apps: the first matching route answers, so `boot.js` comes before `_boink/*`.
fn azureConfig(c: C, notes: *std.ArrayList([]const u8), bad: *?[]const u8) ![]const u8 {
    const a = c.a;
    var routes: std.ArrayList(u8) = .empty;
    var n: usize = 0;
    var unwritable: std.ArrayList(u8) = .empty;
    const sep = struct {
        fn at(k: usize) []const u8 {
            return if (k == 0) "\n" else ",\n";
        }
    };
    try routes.print(a, "{s}    {{ \"route\": \"{s}/_boink/boot.js\", \"headers\": {{ \"cache-control\": \"{s}\" }} }}", .{ sep.at(n), c.pre, revalidate });
    n += 1;
    try routes.print(a, "{s}    {{ \"route\": \"{s}/_boink/*\", \"headers\": {{ \"cache-control\": \"{s}\" }} }}", .{ sep.at(n), c.pre, immutable });
    n += 1;
    var seen: std.ArrayList([]const u8) = .empty;
    for (c.pats) |p| {
        const route = (try azureRoute(c, p)) orelse {
            if (unwritable.items.len > 0) try unwritable.appendSlice(a, ", ");
            try unwritable.appendSlice(a, p.label);
            continue;
        };
        const was = for (seen.items) |s| {
            if (std.mem.eql(u8, s, route)) break true;
        } else false;
        if (was) continue;
        try seen.append(a, route);
        try routes.print(a, "{s}    {{ \"route\": \"{s}\", \"rewrite\": \"{s}index.html\" }}", .{ sep.at(n), route, c.shell });
        n += 1;
    }
    if (unwritable.items.len > 0) try notes.append(a, try std.fmt.allocPrint(a, "Azure cannot rewrite {s} (a parameter before a static segment, or no static segment before it): 404 there", .{unwritable.items}));
    const ours = try std.fmt.allocPrint(a,
        \\{{
        \\  "routes": [{s}
        \\  ],
        \\  "responseOverrides": {{
        \\    "404": {{ "rewrite": "{s}/404.html", "statusCode": 404 }}
        \\  }}
        \\}}
        \\
    , .{ routes.items, c.pre });
    const app = c.in.app.azure orelse return ours;
    return mergeAzure(a, app, ours, bad);
}

/// The app's `staticwebapp.config.json` and boink's: the app's routes first, the app's
/// `responseOverrides` win, any other key is the app's.
fn mergeAzure(a: Allocator, app_text: []const u8, ours_text: []const u8, bad: *?[]const u8) error{OutOfMemory}![]const u8 {
    const J = std.json;
    const app = J.parseFromSliceLeaky(J.Value, a, app_text, .{}) catch {
        bad.* = "this file is not valid JSON";
        return ours_text;
    };
    if (app != .object) {
        bad.* = "this file is not a JSON object";
        return ours_text;
    }
    const ours = J.parseFromSliceLeaky(J.Value, a, ours_text, .{}) catch unreachable;
    // routes: the app's, then ours.
    var routes: J.Array = .init(a);
    if (app.object.get("routes")) |r| {
        if (r != .array) {
            bad.* = "`routes` is not an array";
            return ours_text;
        }
        try routes.appendSlice(r.array.items);
    }
    try routes.appendSlice(ours.object.get("routes").?.array.items);
    // responseOverrides: the app's, and ours where the app has no entry.
    var ro: J.ObjectMap = .empty;
    if (app.object.get("responseOverrides")) |r| {
        if (r != .object) {
            bad.* = "`responseOverrides` is not an object";
            return ours_text;
        }
        var it = r.object.iterator();
        while (it.next()) |e| try ro.put(a, e.key_ptr.*, e.value_ptr.*);
    }
    var mine = ours.object.get("responseOverrides").?.object.iterator();
    while (mine.next()) |e| if (!ro.contains(e.key_ptr.*)) try ro.put(a, e.key_ptr.*, e.value_ptr.*);
    // The app's other keys, in its order; `routes` and `responseOverrides` after them.
    var out: J.ObjectMap = .empty;
    var all = app.object.iterator();
    while (all.next()) |e| {
        const k = e.key_ptr.*;
        if (std.mem.eql(u8, k, "routes") or std.mem.eql(u8, k, "responseOverrides")) continue;
        try out.put(a, k, e.value_ptr.*);
    }
    try out.put(a, "routes", .{ .array = routes });
    try out.put(a, "responseOverrides", .{ .object = ro });
    var w: std.Io.Writer.Allocating = .init(a);
    J.Stringify.value(J.Value{ .object = out }, .{ .whitespace = .indent_2 }, &w.writer) catch return error.OutOfMemory;
    w.writer.writeByte('\n') catch return error.OutOfMemory;
    return w.written();
}

/// Apache with `AllowOverride` (shared hosting). Every rewrite has its own file-exists guard (a
/// condition holds for the next rule only), so a file is never shadowed by the shell.
fn htaccess(c: C) ![]const u8 {
    const a = c.a;
    var o: std.ArrayList(u8) = .empty;
    try o.print(a,
        \\# boink: Apache. The 404 page, the routes with a parameter (the shell, 200) and caching.
        \\ErrorDocument 404 {s}/404.html
        \\<IfModule mod_negotiation.c>
        \\Options -MultiViews
        \\</IfModule>
        \\<IfModule mod_rewrite.c>
        \\RewriteEngine On
        \\# /about is about.html
        \\RewriteCond %{{REQUEST_FILENAME}} !-f
        \\RewriteCond %{{REQUEST_FILENAME}}.html -f
        \\RewriteRule ^(.+[^/])$ $1.html [L]
        \\
    , .{c.pre});
    for (c.pats) |p| {
        try o.print(a, "RewriteCond %{{REQUEST_FILENAME}} !-f\nRewriteCond %{{REQUEST_FILENAME}} !-d\nRewriteRule {s} {s}index.html [L]\n", .{ try regexOf(c, p, true), c.in.shell });
    }
    try o.print(a,
        \\</IfModule>
        \\<IfModule mod_headers.c>
        \\<FilesMatch "\.html$">
        \\Header set Cache-Control "{s}"
        \\</FilesMatch>
        \\<If "%{{REQUEST_URI}} =~ m#^{s}/_boink/#">
        \\Header set Cache-Control "{s}"
        \\</If>
        \\<If "%{{REQUEST_URI}} == '{s}/_boink/boot.js'">
        \\Header set Cache-Control "{s}"
        \\</If>
        \\</IfModule>
        \\
    , .{ revalidate, c.pre, immutable, c.pre, revalidate });
    return try merged(a, c.in.app.htaccess, o.items);
}

// ---- the files of the project (.boink/<app>/hosts/) ----

fn vercel(c: C) ![]const u8 {
    const a = c.a;
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, "{\n  \"cleanUrls\": true,\n  \"trailingSlash\": false,\n  \"rewrites\": [");
    for (c.pats, 0..) |p, k| {
        try o.appendSlice(a, if (k == 0) "\n    { \"source\": " else ",\n    { \"source\": ");
        try jq(a, &o, try pathOf(c, p, .vercel));
        try o.appendSlice(a, ", \"destination\": ");
        // `cleanUrls`: a directory has no `/` at its end.
        try jq(a, &o, if (c.in.shell.len == 0) c.shell else c.shell[0 .. c.shell.len - 1]);
        try o.appendSlice(a, " }");
    }
    try o.appendSlice(a, if (c.pats.len > 0) "\n  ],\n  \"headers\": [" else "],\n  \"headers\": [");
    var n: usize = 0;
    for (c.in.hashed) |h| {
        try o.appendSlice(a, if (n == 0) "\n" else ",\n");
        n += 1;
        try jsonHeader(a, &o, "    ", try std.fmt.allocPrint(a, "{s}/{s}", .{ c.pre, h }), immutable);
    }
    try o.appendSlice(a, if (n == 0) "\n" else ",\n");
    try jsonHeader(a, &o, "    ", try std.fmt.allocPrint(a, "{s}/_boink/boot.js", .{c.pre}), revalidate);
    for (try shellUrls(c, false, .vercel)) |u| {
        try o.appendSlice(a, ",\n");
        try jsonHeader(a, &o, "    ", u, revalidate);
    }
    try o.appendSlice(a, "\n  ]\n}\n");
    return o.items;
}

fn firebase(c: C) ![]const u8 {
    const a = c.a;
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, "{\n  \"hosting\": {\n    \"public\": ");
    try jq(a, &o, c.in.site_path);
    try o.appendSlice(a, ",\n    \"cleanUrls\": true,\n    \"trailingSlash\": false,\n    \"rewrites\": [");
    for (c.pats, 0..) |p, k| {
        try o.appendSlice(a, if (k == 0) "\n      { \"regex\": " else ",\n      { \"regex\": ");
        try jq(a, &o, try regexOf(c, p, false));
        try o.print(a, ", \"destination\": \"{s}index.html\" }}", .{c.shell});
    }
    try o.appendSlice(a, if (c.pats.len > 0) "\n    ],\n    \"headers\": [" else "],\n    \"headers\": [");
    var n: usize = 0;
    for (c.in.hashed) |h| {
        try o.appendSlice(a, if (n == 0) "\n" else ",\n");
        n += 1;
        try jsonHeader(a, &o, "      ", try std.fmt.allocPrint(a, "{s}/{s}", .{ c.pre, h }), immutable);
    }
    try o.appendSlice(a, if (n == 0) "\n" else ",\n");
    try jsonHeader(a, &o, "      ", try std.fmt.allocPrint(a, "{s}/_boink/boot.js", .{c.pre}), revalidate);
    for (try shellUrls(c, false, .glob)) |u| {
        try o.appendSlice(a, ",\n");
        try jsonHeader(a, &o, "      ", u, revalidate);
    }
    try o.appendSlice(a, "\n    ]\n  }\n}\n");
    return o.items;
}

fn nginx(c: C) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try nginxHead(c.a, &o, c.pre);
    try nginxApp(c, &o, false);
    try o.print(c.a, "error_page 404 {s}404.html;\n", .{c.root});
    return o.items;
}

/// The first two lines of `nginx.conf`, for a site whose root is the directory of `pre`.
fn nginxHead(a: Allocator, o: *std.ArrayList(u8), pre: []const u8) !void {
    const where: []const u8 = if (pre.len == 0) "the site directory itself" else try std.fmt.allocPrint(a, "the directory that holds the site as {s}/", .{pre});
    try o.print(a,
        \\# boink: nginx. Put these locations in the `server {{ }}` block that serves the site; `root` is {s}.
        \\# A file is served as it is; a route with a parameter gets the shell (200); the rest is 404.html (404).
        \\
    , .{where});
}

/// The locations of one app. `nested`: an app of a project below another app's base. Its regex
/// locations are inside its own `^~` location, so that no regex of the app at `/` answers one of its
/// URLs, and it has its own 404 page.
fn nginxApp(c: C, o: *std.ArrayList(u8), nested: bool) !void {
    const a = c.a;
    if (nested) {
        try o.print(a, "location = {s} {{\n    return 301 {s};\n}}\nlocation ^~ {s} {{\n    try_files $uri $uri.html $uri/ =404;\n    error_page 404 {s}404.html;\n", .{ c.pre, c.root, c.root, c.root });
        for (c.pats) |p| {
            try o.print(a, "    location ~ {s} {{\n        try_files $uri $uri.html {s}index.html;\n    }}\n", .{ try regexOf(c, p, false), c.shell });
        }
        try o.appendSlice(a, "}\n");
    } else {
        try o.print(a, "location {s} {{\n    try_files $uri $uri.html $uri/ =404;\n}}\n", .{c.root});
        for (c.pats) |p| {
            try o.print(a, "location ~ {s} {{\n    try_files $uri $uri.html {s}index.html;\n}}\n", .{ try regexOf(c, p, false), c.shell });
        }
    }
    try o.print(a,
        \\location ^~ {s}_boink/ {{
        \\    add_header Cache-Control "{s}";
        \\}}
        \\location = {s}/_boink/boot.js {{
        \\    add_header Cache-Control "{s}";
        \\}}
        \\
    , .{ c.root, immutable, c.pre, revalidate });
}

fn caddy(c: C) ![]const u8 {
    const a = c.a;
    var o: std.ArrayList(u8) = .empty;
    try caddyHead(a, &o, c.pre);
    try caddyRules(c, &o, "", "");
    try o.appendSlice(a, "try_files {path} {path}.html {path}/index.html\n");
    try caddyHeaders(c, &o, "");
    try o.print(a,
        \\handle_errors {{
        \\    @missing expression {{err.status_code}} == 404
        \\    handle @missing {{
        \\        rewrite * {s}404.html
        \\        file_server
        \\    }}
        \\}}
        \\file_server
        \\
    , .{c.root});
    return o.items;
}

fn caddyHead(a: Allocator, o: *std.ArrayList(u8), pre: []const u8) !void {
    const where: []const u8 = if (pre.len == 0) "the site directory itself" else try std.fmt.allocPrint(a, "the directory that holds the site as {s}/", .{pre});
    try o.print(a,
        \\# boink: Caddy. Put these lines in the site block, after `root *` ({s}).
        \\# A file is served as it is; a route with a parameter gets the shell (200); the rest is 404.html (404).
        \\
    , .{where});
}

/// The rewrite of the routes with a parameter, each line after `indent`; `name` makes the matcher's
/// name one of its own (`@boink_dynamic_admin`).
fn caddyRules(c: C, o: *std.ArrayList(u8), indent: []const u8, name: []const u8) !void {
    const a = c.a;
    if (c.pats.len == 0) return;
    try o.print(a, "{s}@boink_dynamic{s} {{\n{s}    path_regexp ^", .{ indent, name, indent });
    try escRe(a, c.pre, o);
    try o.appendSlice(a, "(?:");
    for (c.pats, 0..) |p, k| {
        if (k > 0) try o.append(a, '|');
        // The pattern's regex without its `^` and `$`, grouped.
        const full = try regexOf(c, p, true);
        try o.appendSlice(a, "/");
        try o.appendSlice(a, full[1 .. full.len - 1]);
    }
    try o.print(a, ")$\n{s}    not file\n{s}}}\n{s}rewrite @boink_dynamic{s} {s}index.html\n", .{ indent, indent, indent, name, c.shell });
}

fn caddyHeaders(c: C, o: *std.ArrayList(u8), indent: []const u8) !void {
    try o.print(c.a, "{s}header {s}_boink/* Cache-Control \"{s}\"\n{s}header {s}/_boink/boot.js Cache-Control \"{s}\"\n", .{ indent, c.root, immutable, indent, c.pre, revalidate });
}

// ---- tests ----

fn testIn() Input {
    const st = &[_]Seg{ .{ .kind = .static, .text = "users" }, .{ .kind = .param, .text = "id" } };
    const lang = &[_]Seg{ .{ .kind = .param, .text = "lang" }, .{ .kind = .static, .text = "guide" } };
    const rest = &[_]Seg{ .{ .kind = .static, .text = "posts" }, .{ .kind = .rest, .text = "rest" } };
    return .{
        .base = "/docs",
        .statics = &.{ "/about", "/guide" },
        .patterns = &.{ .{ .segs = st, .label = "users/[id=U64]" }, .{ .segs = lang, .label = "[[lang]]/guide" }, .{ .segs = rest, .label = "posts/[...rest]" } },
        .hashed = &.{"_boink/app.0a1b2c3d.wasm"},
    };
}

fn has(h: []const u8, n: []const u8) bool {
    return std.mem.indexOf(u8, h, n) != null;
}

test "hosts: a pattern is a placeholder, a regex, an Azure wildcard and an Apache rule" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const in = testIn();
    const c: C = .{ .a = a, .in = in, .pre = "/docs", .root = "/docs/", .pats = in.patterns };
    try std.testing.expectEqualStrings("/docs/users/:id", try pathOf(c, in.patterns[0], .netlify));
    try std.testing.expectEqualStrings("/docs/posts/*", try pathOf(c, in.patterns[2], .netlify));
    try std.testing.expectEqualStrings("/docs/posts/:rest+", try pathOf(c, in.patterns[2], .vercel));
    try std.testing.expectEqualStrings("/docs/:lang/guide", try pathOf(c, in.patterns[1], .netlify));
    try std.testing.expectEqualStrings("^/docs/users/[^/]+/?$", try regexOf(c, in.patterns[0], false));
    try std.testing.expectEqualStrings("^/docs/posts/.+$", try regexOf(c, in.patterns[2], false));
    try std.testing.expectEqualStrings("^[^/]+/guide/?$", try regexOf(c, in.patterns[1], true));
    try std.testing.expectEqualStrings("/docs/users/*", (try azureRoute(c, in.patterns[0])).?);
    try std.testing.expectEqualStrings("/docs/posts/*", (try azureRoute(c, in.patterns[2])).?);
    try std.testing.expect((try azureRoute(c, in.patterns[1])) == null);
    // A dot in a word is a literal dot.
    const dot = Pattern{ .segs = &.{ .{ .kind = .static, .text = "v1.2" }, .{ .kind = .param, .text = "x" } } };
    try std.testing.expectEqualStrings("^/docs/v1\\.2/[^/]+/?$", try regexOf(c, dot, false));
}

test "hosts: every file of the site and of the project" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const out = try make(a, testIn());
    var names: std.ArrayList(u8) = .empty;
    for (out.site) |f| try names.print(a, "{s} ", .{f.path});
    try std.testing.expectEqualStrings("_redirects _headers staticwebapp.config.json .htaccess .nojekyll ", names.items);
    const red = out.site[0].data;
    try std.testing.expect(has(red, "/docs/users/:id  /docs/  200\n"));
    try std.testing.expect(has(red, "/docs/:lang/guide/  /docs/  200\n"));
    try std.testing.expect(has(red, "/docs/posts/*  /docs/  200\n"));
    try std.testing.expect(!has(red, "/docs/posts/*/"));
    // The immutable rule is for the hashed file, the shell is revalidated.
    const hd = out.site[1].data;
    try std.testing.expect(has(hd, "/docs/_boink/app.0a1b2c3d.wasm\n  Cache-Control: public, max-age=31536000, immutable\n"));
    try std.testing.expect(has(hd, "/docs/index.html\n  Cache-Control: no-cache\n"));
    // Every Apache rule has its guard.
    const ht = out.site[3].data;
    try std.testing.expectEqual(std.mem.count(u8, ht, "RewriteRule ^"), std.mem.count(u8, ht, "RewriteCond %{REQUEST_FILENAME} !-f\n"));
    try std.testing.expect(has(ht, "RewriteRule ^users/[^/]+/?$ index.html [L]"));
    // Azure: the parameter before a static word is a note, the rest are routes.
    try std.testing.expect(has(out.site[2].data, "\"/docs/users/*\""));
    try std.testing.expect(!has(out.site[2].data, "lang"));
    try std.testing.expectEqual(@as(usize, 1), out.notes.len - 1);
    try std.testing.expect(has(out.notes[0], "[[lang]]/guide"));
    try std.testing.expectEqual(@as(usize, 3), out.rewrites.len);
    // The JSON files of the project parse.
    for (out.project) |f| {
        if (!std.mem.endsWith(u8, f.path, ".json")) continue;
        _ = try std.json.parseFromSliceLeaky(std.json.Value, a, f.data, .{});
    }
    _ = try std.json.parseFromSliceLeaky(std.json.Value, a, out.site[2].data, .{});
}

test "hosts: a rewrite goes to the shell of a static export" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var in = testIn();
    in.shell = "_boink_shell/";
    const out = try make(a, in);
    try std.testing.expect(has(out.site[0].data, "/docs/users/:id  /docs/_boink_shell/  200\n"));
    in.rendered = in.patterns;
    const own = try make(a, in);
    try std.testing.expect(has(own.site[1].data, "/docs/users/:id\n  Cache-Control: no-cache\n/docs/users/:id/\n"));
    try std.testing.expect(has(own.project[0].data, "\"source\": \"/docs/users/:id\", \"headers\""));
    try std.testing.expect(has(own.project[1].data, "\"source\": \"/docs/users/*\", \"headers\""));
    try std.testing.expect(has(out.site[2].data, "\"rewrite\": \"/docs/_boink_shell/index.html\""));
    try std.testing.expect(has(out.site[3].data, "RewriteRule ^users/[^/]+/?$ _boink_shell/index.html [L]"));
    try std.testing.expect(has(out.project[0].data, "\"destination\": \"/docs/_boink_shell\""));
    for (out.project[1..]) |f| try std.testing.expect(has(f.data, "/docs/_boink_shell/index.html") and !has(f.data, " /docs/index.html;"));
}

test "hosts: the app's rules come first; a hash site has no rewrite rules; nothing to write is no _redirects" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var in = testIn();
    in.app = .{ .redirects = "/old  /new  301", .azure = "{\"routes\":[{\"route\":\"/x\",\"redirect\":\"/y\"}],\"globalHeaders\":{\"x\":\"1\"}}" };
    const out = try make(a, in);
    try std.testing.expect(std.mem.startsWith(u8, out.site[0].data, "/old  /new  301\n# boink"));
    const az = out.site[2].data;
    try std.testing.expect(out.azure_error == null);
    try std.testing.expect(std.mem.indexOf(u8, az, "\"/x\"").? < std.mem.indexOf(u8, az, "\"/docs/_boink/boot.js\"").?);
    try std.testing.expect(has(az, "globalHeaders"));
    in.app.azure = "{ nope";
    try std.testing.expect((try make(a, in)).azure_error != null);
    var hash = testIn();
    hash.hash = true;
    const h = try make(a, hash);
    try std.testing.expectEqualStrings("_headers", h.site[0].path);
    try std.testing.expectEqual(@as(usize, 0), h.rewrites.len);
    try std.testing.expect(!has(h.site[2].data, "rewrite\": \"/docs/index.html"));
}

test "hosts: the configs of a project: the longer bases first, one 404 page, a block for each app" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const slug = &[_]Seg{.{ .kind = .param, .text = "slug" }};
    const user = &[_]Seg{ .{ .kind = .static, .text = "users" }, .{ .kind = .param, .text = "id" } };
    const shop: Input = .{ .patterns = &.{.{ .segs = slug, .label = "[slug]" }}, .hashed = &.{"_boink/app.11111111.wasm"} };
    const admin: Input = .{ .base = "/admin", .patterns = &.{.{ .segs = user, .label = "users/[id]" }}, .hashed = &.{"_boink/app.22222222.wasm"} };
    const out = try makeMany(a, &.{ shop, admin }, .{ .redirects = "/old  /new  301" }, "dist");
    var names: std.ArrayList(u8) = .empty;
    for (out.site) |f| try names.print(a, "{s} ", .{f.path});
    try std.testing.expectEqualStrings("_redirects _headers staticwebapp.config.json .htaccess .nojekyll ", names.items);
    const before = struct {
        fn f(h: []const u8, x: []const u8, y: []const u8) bool {
            const i = std.mem.indexOf(u8, h, x) orelse return false;
            const j = std.mem.indexOf(u8, h, y) orelse return false;
            return i < j;
        }
    }.f;
    // The project's own rules, then /admin, then /.
    const red = out.site[0].data;
    try std.testing.expect(std.mem.startsWith(u8, red, "/old  /new  301\n"));
    try std.testing.expect(before(red, "/admin/users/:id  /admin/  200\n", "/:slug  /  200\n"));
    try std.testing.expect(before(out.site[1].data, "/admin/_boink/app.22222222.wasm\n", "/_boink/app.11111111.wasm\n"));
    // Azure: one 404, that of the site, and the routes of /admin first.
    const az = try std.json.parseFromSliceLeaky(std.json.Value, a, out.site[2].data, .{});
    try std.testing.expectEqualStrings("/404.html", az.object.get("responseOverrides").?.object.get("404").?.object.get("rewrite").?.string);
    const routes = az.object.get("routes").?.array.items;
    try std.testing.expectEqualStrings("/admin/_boink/boot.js", routes[0].object.get("route").?.string);
    try std.testing.expectEqualStrings("/admin/users/*", routes[2].object.get("route").?.string);
    try std.testing.expect(has(out.site[3].data, "ErrorDocument 404 /404.html\n"));
    try std.testing.expect(has(out.site[3].data, "RewriteRule ^[^/]+/?$ index.html [L]"));
    // The hosts that read the project's files.
    const vercel_json = try std.json.parseFromSliceLeaky(std.json.Value, a, out.project[0].data, .{});
    const rewrites = vercel_json.object.get("rewrites").?.array.items;
    try std.testing.expectEqual(@as(usize, 2), rewrites.len);
    try std.testing.expectEqualStrings("/admin/users/:id", rewrites[0].object.get("source").?.string);
    const fb = try std.json.parseFromSliceLeaky(std.json.Value, a, out.project[1].data, .{});
    try std.testing.expectEqual(@as(usize, 2), fb.object.get("hosting").?.object.get("rewrites").?.array.items.len);
    const ng = out.project[2].data;
    try std.testing.expect(before(ng, "location ^~ /admin/ {\n    try_files $uri $uri.html $uri/ =404;\n    error_page 404 /admin/404.html;\n    location ~ ^/admin/users/[^/]+/?$ {", "location / {\n"));
    try std.testing.expect(std.mem.endsWith(u8, ng, "error_page 404 /404.html;\n"));
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, ng, "\nerror_page"));
    const cd = out.project[3].data;
    try std.testing.expect(before(cd, "@app_admin path /admin /admin/*\nhandle @app_admin {\n    @boink_dynamic_admin {", "handle {\n    @boink_dynamic {"));
    try std.testing.expect(before(cd, "handle @missing_admin {\n        rewrite * /admin/404.html", "handle @missing {\n        rewrite * /404.html"));
    try std.testing.expectEqual(@as(usize, 2), out.rewrites.len);

    // No app at `/`: the root `.htaccess` has only the 404 page.
    const alone = try makeMany(a, &.{admin}, .{}, "dist");
    try std.testing.expect(std.mem.endsWith(u8, alone.site[3].data, "ErrorDocument 404 /404.html\n"));
    try std.testing.expect(!has(alone.site[3].data, "RewriteRule"));
}
