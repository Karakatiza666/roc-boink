//! The site of a web build (RT16b, `Web.site`): what `boink build` writes after roc made the
//! wasm. A directory that any static host serves:
//!
//!     dist/index.html               the shell (the app's `www/index.html`, or boink's own)
//!     dist/about.html, about/index.html   the same shell, one pair per static route
//!     dist/404.html                 the same shell: the answer for a URL no file has
//!     dist/_boink/boot.js           the boot boink writes (stable name)
//!     dist/_boink/runtime.<h>.js, app.<h>.wasm, router.<h>.js   hashed, immutable
//!     dist/assets/...               `assets/` and the assets that plugins made, for an app of core Asset
//!     dist/...                      `www/` as it is, subdirectories included
//!
//! Every shell is the same bytes (no prerender); the router decides in the browser. Only
//! static routes get a file of their own: a URL with a parameter value is answered by the
//! host's fallback (`404.html`, or a rewrite). The names under `_boink/` carry the first 8 hex
//! digits of the SHA-256 of their content, so a deploy never mixes an old runtime.js with a
//! new wasm; the boot is the one stable entry and says which names to load.
//!
//! With `.export` (static export, export.zig) the file of a URL is the page itself in the shell:
//! each route with no parameter, and each value of `pages`. `404.html` is then the not-found page,
//! or the empty shell when a route with a parameter has no `pages`; the host configs rewrite the
//! URLs of such a route to `_boink_shell/index.html`, the empty shell, because `/` has a page.
//! With its `origin` each rendered page has a canonical link and the site has `sitemap.xml`
//! (sitemap.zig), unless `www/` has one.
//!
//! The URLs in a shell are relative (`_boink/boot.js`) for an app with no routes at base `/`:
//! the site then works under any path. Otherwise they are absolute with the base, because the
//! same bytes answer `/docs/posts/7` and `/docs/about`.
//!
//! | Message    | When                                                                                  |
//! |------------|---------------------------------------------------------------------------------------|
//! | WEB SHELL  | the app's `www/index.html` loads runtime.js or calls `mount`, has no `</head>`, or has not one `id="app"` |
//! | WEB PATH   | `www/_boink/` (boink's directory)                                                      |
//! | WEB CLASH  | a `www/` file at the path of a shell, `404.html`, a hashed file, an asset or a host config |
//! | WEB ASSETS | a file of `assets/` that boink cannot read                                             |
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
const sortm = @import("sort.zig");
const bundlem = @import("bundle.zig");
const jsfilem = @import("jsfile.zig");
const portsm = @import("ports.zig");
const jsfxm = @import("jsfx.zig");
const pkgfilem = @import("pkgfile.zig");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const devserve = @import("devserve.zig");
const diagm = @import("diag.zig");
const pluginm = @import("plugin.zig");
const stagem = @import("stage.zig");
const flavor = @import("flavor.zig");
const hostsm = @import("hosts.zig");
const mediam = @import("media.zig");
const noticesm = @import("notices.zig");
const exportm = @import("export.zig");
const sitemapm = @import("sitemap.zig");
const default_icons = @import("default_icons");

/// The directory of boink's files in a site.
pub const boink_dir = "_boink";

/// The directory of the empty shell of a static export. Not in `_boink/`: a host that sees the URL
/// after the rewrite would send it with the caching of the hashed files.
const shell_dir = "_boink_shell/";

/// The add-ons a platform's `www/` may have, by the name the runtime asks for.
pub const addon_names = [_][]const u8{ "router", "pointer", "stream", "locks", "gpu", "jobs", "game", "send", "render", "controls", "devices", "assets", "pictures", "packs", "blocks", "text", "audio", "saves", "tape", "observe", "media", "region", "paste", "pages", "effects", "js" };

/// The other files of an add-on in `www/`, `<add-on>.<rest>`. In a site each has the hash of the
/// `.js` file in its name (`audio.<h>.js`, `audio.<h>.mixer.wasm`), so the add-on can make its URL
/// from its own.
pub const addon_parts = [_][]const u8{ "audio.mixer.wasm", "audio.decode.js", "audio.decode.wasm", "audio.opus.js", "audio.opus.wasm", "packs.decode.wasm", "packs.heights.wasm" };

/// The add-ons that only some apps need. A site has such an add-on when its wasm holds one of the
/// marks. A mark is a text that a module of packages/core sends to the host.
/// tests/unit/core_marks.py checks that the compiler keeps each mark.
const MarkedAddon = struct { name: []const u8, marks: []const []const u8 };
const marked_addons = [_]MarkedAddon{
    // gpu.js runs the frame loop of an app with a `game` with game.js, which also answers
    // `Gpu.submit!`. So either mark gives both, and a page loads game.js only when it needs it.
    .{ .name = "gpu", .marks = &.{ "boink:core.GpuDevice.open!", "boink:core.Frame.loop" } },
    .{ .name = "game", .marks = &.{ "boink:core.GpuDevice.open!", "boink:core.Frame.loop" } },
    // game.js loads it at the first `Gpu.send!`.
    .{ .name = "send", .marks = &.{"boink:core.GpuDevice.open!"} },
    // Core Render, `GpuDevice.sampler!` and `GpuDevice.target!`.
    .{ .name = "render", .marks = &.{"boink:core.Render"} },
    .{ .name = "jobs", .marks = &.{"boink:core.Worker.submit!"} },
    .{ .name = "media", .marks = &.{media_mark} },
    // `Region.current!` and the SUB kind of `<boink:region>` (packages/core/Region.roc, packages/html/boink.zon).
    .{ .name = "region", .marks = &.{"boink:core.Region"} },
    // The text that `Files.pasted` keeps in a program with a `<boink:paste>` (packages/core/Files.roc).
    .{ .name = "paste", .marks = &.{"boink:core.Files.pasted"} },
    .{ .name = "effects", .marks = &.{effects_mark} },
    // The mark of `devices` contains this one, so an app that reads a gamepad gets both.
    .{ .name = "controls", .marks = &.{"boink:core.Controls"} },
    .{ .name = "devices", .marks = &.{ "boink:core.Controls+devices", "boink:core.Facts" } },
    // The pixels of `TextRaster` are a file that `Asset.upload!` reads.
    .{ .name = "assets", .marks = &.{ asset_mark, "boink:core.TextRaster" } },
    // assets.js loads it at the first picture or mip level.
    .{ .name = "pictures", .marks = &.{ asset_mark, "boink:core.TextRaster" } },
    // assets.js loads it at the first packed slice.
    .{ .name = "packs", .marks = &.{asset_mark} },
    // And at the first packed picture for a texture with blocks.
    .{ .name = "blocks", .marks = &.{asset_mark} },
    .{ .name = "text", .marks = &.{"boink:core.TextRaster"} },
    .{ .name = "audio", .marks = &.{"boink:core.Audio.open!"} },
    .{ .name = "saves", .marks = &.{"boink:core.Saves"} },
    // The recorder of an app that calls `Tape.take!`. The runtime does not ask for it: the boot code
    // loads it before `mount`.
    .{ .name = "tape", .marks = &.{"boink:core.Tape.take!"} },
};

/// The site of an app with this mark also gets the assets (`assetDirs`).
const asset_mark = "boink:core.Asset.open!";

/// The index of the asset packs of a game, which its load reads first.
const pack_index = assets_dir ++ "/packs.index";

/// The files that the load of a game asks for one after another. The page of a game loads them beside
/// the wasm. With no pack index the add-ons of `for_packs` have no work.
const Early = struct { addon: []const u8, part: []const u8 = "", for_packs: bool = false };
const early_files = [_]Early{
    .{ .addon = "gpu" },
    .{ .addon = "game" },
    .{ .addon = "render" },
    .{ .addon = "controls" },
    .{ .addon = "devices" },
    .{ .addon = "assets" },
    .{ .addon = "text" },
    .{ .addon = "audio" },
    .{ .addon = "audio", .part = "mixer.wasm" },
    .{ .addon = "packs", .for_packs = true },
    .{ .addon = "packs", .part = "decode.wasm", .for_packs = true },
    .{ .addon = "blocks", .for_packs = true },
};

/// The text that core Media sends with its kinds (media.js).
pub const media_mark = "boink:core.Media";

/// The text of the calls of core Js (effects.js). Only then does the boot have the table of the effect modules (`fx`).
const effects_mark = "boink:core.Js";

/// The links to `early_files` for an app whose first page is a game: it has the frame loop and no routes.
/// `names` are the files of the add-ons.
fn earlyLinks(a: Allocator, io: Io, in: Input, prefix: []const u8, names: []const Addon) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    if (in.statics != null or std.mem.indexOf(u8, in.wasm, "boink:core.Frame.loop") == null) return "";
    const has_packs = std.mem.indexOf(u8, in.wasm, asset_mark) != null and for (try assetDirs(a, in.app_dir, in.name)) |dir| {
        Io.Dir.cwd().access(io, try std.fs.path.join(a, &.{ dir, std.fs.path.basename(pack_index) }), .{}) catch continue;
        break true;
    } else false;
    for (early_files) |early| {
        if (early.for_packs and !has_packs) continue;
        for (in.platform.addons, names) |ad, file| if (std.mem.eql(u8, ad.name, early.addon)) {
            if (early.part.len == 0) {
                try out.print(a, "<link rel=\"modulepreload\" href=\"{s}{s}/{s}\">\n", .{ prefix, boink_dir, file.text });
            } else for (ad.parts) |part| if (std.mem.eql(u8, part.path, early.part)) {
                try out.print(a, fetch_link, .{ prefix, try std.fmt.allocPrint(a, "{s}/{s}.{s}", .{ boink_dir, file.text[0 .. file.text.len - ".js".len], part.path }) });
            };
        };
    }
    if (has_packs) try out.print(a, fetch_link, .{ prefix, pack_index });
    return out.items;
}

const fetch_link = "<link rel=\"preload\" href=\"{s}{s}\" as=\"fetch\" crossorigin>\n";

fn hasMark(wasm: []const u8, name: []const u8) bool {
    for (marked_addons) |m| if (std.mem.eql(u8, m.name, name)) {
        for (m.marks) |mark| if (std.mem.indexOf(u8, wasm, mark) != null) return true;
        return false;
    };
    return true;
}

/// `in` with the add-ons that its wasm can ask for (`marked_addons`).
/// `pages` (pages.js) is for a site with `.export` whose boot has the option `pages`. `js` (js.js) is for an
/// app that uses a component of a `.js` file, and the boot loads it (`startJs`).
fn usedAddons(a: Allocator, io: Io, in: Input) !Input {
    var keep: std.ArrayList(Addon) = .empty;
    const components = try usedComponents(a, io, in);
    for (in.platform.addons) |ad| {
        const used = if (std.mem.eql(u8, ad.name, "pages")) try pagesOf(a, in) != null else if (std.mem.eql(u8, ad.name, "js")) components.len > 0 else hasMark(in.wasm, ad.name);
        if (used) try keep.append(a, ad);
    }
    var out = in;
    out.components = components;
    out.platform.addons = keep.items;
    if (try portsm.find(a, io, in.app_dir)) |p| out.ports = .{ .name = "ports", .mark = "", .file = p.file, .text = p.text };
    return out;
}

/// The component files of the app and of the package copies of this build: the `.js` and `.ts` files whose
/// mark is in the wasm.
fn usedComponents(a: Allocator, io: Io, in: Input) ![]const Component {
    var out: std.ArrayList(Component) = .empty;
    for (try jsfilem.marked(a, .js, &.{in.wasm})) |path| for (jsfilem.extensions) |ext| {
        const file = try jsfilem.fileOf(a, in.name, path, ext);
        const text = try readIn(a, io, in.app_dir, file) orelse continue;
        try out.append(a, .{ .name = try jsfilem.flatName(a, file, '-'), .mark = try jsfilem.mark(a, .js, path), .file = file, .text = text });
        break;
    };
    return out.items;
}

/// The text of `file` in the app directory; null when there is no such file.
fn readIn(a: Allocator, io: Io, app_dir: []const u8, file: []const u8) !?[]const u8 {
    return Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ app_dir, file }), a, .limited(16 << 20)) catch |e| switch (e) {
        error.FileNotFound, error.NotDir => null,
        else => e,
    };
}

/// The copy of a package in the copy of the app.
pub const PackageDir = struct {
    /// `maps`, or `maps/ui` for the package `ui` of `maps`.
    package: []const u8,
    /// From the app directory.
    dir: []const u8,
};

/// The copy of each package that the build of the app `name` staged (`.boink/<name>/_pkg/<package>/`,
/// nested ones below it), in name order.
pub fn packageDirs(a: Allocator, io: Io, app_dir: []const u8, name: []const u8) ![]const PackageDir {
    var out: std.ArrayList(PackageDir) = .empty;
    var todo: std.ArrayList(PackageDir) = .empty;
    try todo.append(a, .{ .package = "", .dir = try std.fs.path.join(a, &.{ ".boink", name }) });
    while (todo.pop()) |parent| {
        const packages = try std.fs.path.join(a, &.{ parent.dir, jsfilem.packages_dir });
        var dir = Io.Dir.cwd().openDir(io, try std.fs.path.join(a, &.{ app_dir, packages }), .{ .iterate = true }) catch continue;
        defer dir.close(io);
        var it = dir.iterate();
        while (try it.next(io)) |e| {
            if (e.kind != .directory) continue;
            const package = if (parent.package.len == 0) try a.dupe(u8, e.name) else try std.fmt.allocPrint(a, "{s}/{s}", .{ parent.package, e.name });
            const d: PackageDir = .{ .package = package, .dir = try std.fmt.allocPrint(a, "{s}/{s}", .{ packages, e.name }) };
            try out.append(a, d);
            try todo.append(a, d);
        }
    }
    std.mem.sort(PackageDir, out.items, {}, struct {
        fn lt(_: void, x: PackageDir, y: PackageDir) bool {
            return std.mem.lessThan(u8, x.package, y.package);
        }
    }.lt);
    return out.items;
}

/// The directory of the component files in the site of `boink dev`.
pub const dev_js_dir = boink_dir ++ "/js";

/// The same for the component stylesheets (jsfile.zig "the stylesheet of a component").
pub const dev_css_dir = boink_dir ++ "/css";

/// A stylesheet `Card.css` of a component that the app uses.
const Sheet = struct {
    /// jsfile.zig `markPath`.
    path: []const u8,
    /// From the app directory.
    file: []const u8,
    text: []const u8,
};

/// The stylesheets of the components that are in the app, in the order of the page: those of a
/// package before those of the package that uses it, and the app's last, so it wins at equal
/// specificity. A component is in the app when its mark is in the wasm, or in an exported page (a
/// component of static content only has nothing in the wasm).
fn usedSheets(a: Allocator, io: Io, in: Input) ![]const Sheet {
    var texts: std.ArrayList([]const u8) = .empty;
    try texts.append(a, in.wasm);
    if (in.exported) |x| {
        for (x.pages) |p| try texts.append(a, p.html.body);
        if (x.lost) |r| try texts.append(a, r.body);
    }
    var out: std.ArrayList(Sheet) = .empty;
    for (try jsfilem.marked(a, .css, texts.items)) |path| {
        const file = try jsfilem.fileOf(a, in.name, path, ".css");
        const text = try readIn(a, io, in.app_dir, file) orelse continue;
        try out.append(a, .{ .path = path, .file = file, .text = text });
    }
    std.mem.sort(Sheet, out.items, {}, struct {
        fn lt(_: void, x: Sheet, y: Sheet) bool {
            const depth = jsfilem.depthOf(x.path);
            const other = jsfilem.depthOf(y.path);
            return if (depth != other) depth > other else std.mem.lessThan(u8, x.path, y.path);
        }
    }.lt);
    return out.items;
}

/// Put the component stylesheets into the site; their `<link>` tags.
fn placeSheets(m: *Maker, prefix: []const u8) ![]const u8 {
    const a = m.a;
    var links: std.ArrayList(u8) = .empty;
    for (try usedSheets(a, m.io, m.in)) |s| {
        const stem = try jsfilem.flatName(a, s.file, '-');
        const name = if (m.in.dev) try std.fmt.allocPrint(a, "css/{s}.css", .{stem}) else try hashed(a, stem, s.text, "css");
        const path = try std.fmt.allocPrint(a, "{s}/{s}", .{ boink_dir, name });
        try m.put(path, s.text, s.file);
        try links.print(a, "<link rel=\"stylesheet\" href=\"{s}{s}\">\n", .{ prefix, path });
    }
    return links.items;
}

/// Where the component stylesheets go in a template: before its first stylesheet, so the app's own
/// CSS wins at equal specificity; else at the end of the head.
fn sheetsAt(t: []const u8) usize {
    const end = ifind(t, "</head>", 0).?;
    var from: usize = 0;
    while (std.mem.indexOfScalarPos(u8, t[0..end], from, '<')) |p| : (from = p + 1) {
        if (std.ascii.startsWithIgnoreCase(t[p..], "<style")) return p;
        const close = std.mem.indexOfScalarPos(u8, t, p, '>') orelse break;
        if (std.ascii.startsWithIgnoreCase(t[p..], "<link") and ifind(t[p..close], "stylesheet", 0) != null) return p;
    }
    return end;
}

/// The directory of `Made.npm` in the site of `boink dev`. Not the place of its URLs.
pub const dev_npm_dir = "packages";

/// A component of a `.js` file (jsfile.zig), the ports file, or an effect module (jsfx.zig).
pub const Component = struct {
    /// The name in the site before the hash: `Chart` for the file `Chart.js`, `lib-ui-Chart` for
    /// `lib/ui/Chart.js`. Of an effect module, its id: `maps/Maps`.
    name: []const u8,
    /// The path from the app directory: `Chart.js`, or `.boink/app/_pkg/charts/Chart.js`.
    file: []const u8,
    /// The value of `data-js` on its elements.
    mark: []const u8,
    text: []const u8,
    /// The URLs below `_boink/`, with a version in `boink dev` (`placeComponents`).
    js: []const u8 = "",
    css: ?[]const u8 = null,
};

fn needsBundle(a: Allocator, components: []const Component) !bool {
    for (components) |c| if (try jsfilem.needsBundle(a, c.file, c.text)) return true;
    return false;
}

/// The components and then the ports file: what the site holds as JavaScript modules of the app.
fn appModules(a: Allocator, in: Input) ![]Component {
    var all: std.ArrayList(Component) = .empty;
    try all.appendSlice(a, in.components);
    if (in.ports) |p| try all.append(a, p);
    return all.items;
}

/// The messages of the build check of the ports file (ports.zig).
fn checkPorts(m: *Maker) !void {
    const p = m.in.ports orelse return;
    const said = try portsm.check(m.a, m.io, m.in.app_dir, m.in.web.path, .{ .file = p.file, .text = p.text });
    try m.out.appendSlice(m.a, said.text);
    m.errors += said.errors;
}

/// The messages of the build check of the effect modules (jsfx.zig), and, for a wasm that calls
/// them, their files (`Input.effects`).
fn effectModules(m: *Maker) !void {
    const said = try jsfxm.check(m.a, m.io, m.in.app_dir, m.in.web.path, m.in.name);
    try m.out.appendSlice(m.a, said.text);
    m.errors += said.errors;
    if (said.errors > 0 or said.modules.len == 0 or std.mem.indexOf(u8, m.in.wasm, effects_mark) == null) return;
    if (addonOf(m.in.platform, "effects") == null) try m.fail(said.modules[0].file, "JS PLATFORM", "The web platform of this app has no effects.js, which runs JS effects. Use a newer release of the platform.", .{});
    const effects = try m.a.alloc(Component, said.modules.len);
    for (said.modules, effects) |x, *c| c.* = .{ .name = x.id, .mark = "", .file = x.file, .text = x.text };
    m.in.effects = effects;
}

/// Add the files of `modules` to the sources that `boink dev` watches.
fn watchFiles(m: *Maker, modules: []const Component) !void {
    var all: bundlem.Names = .{};
    for (m.sources) |f| try all.add(m.a, f);
    for (modules) |c| try all.add(m.a, c.file);
    m.sources = all.sorted();
}

/// The name of the effect module `c` in the directory of the component files, without the hash and the
/// extension: `fx/maps-Maps` in a site.
fn fxStem(m: *Maker, c: Component) ![]const u8 {
    const stem = try m.a.dupe(u8, c.name);
    if (!m.in.dev) std.mem.replaceScalar(u8, stem, '/', '-');
    return std.fmt.allocPrint(m.a, "{s}/{s}", .{ jsfilem.fxDir(m.in.dev), stem });
}

/// Run esbuild on `modules` (bundle.zig), all of them, so that a file that two of them import is
/// in the site one time. The last `effects` modules go to `jsfile.fxDir`. Null after an error, which `m` has.
fn bundled(m: *Maker, modules: []const Component, effects: usize, mode: bundlem.Mode) !?bundlem.Made {
    const names = try m.a.alloc([]const u8, modules.len - effects);
    for (modules[0..names.len], names) |c, *n| n.* = c.file;
    const fx = try m.a.alloc(bundlem.Fx, effects);
    for (modules[names.len..], fx) |c, *e| e.* = .{ .out = try fxStem(m, c), .file = c.file };
    const b = try bundlem.run(m.a, m.io, .{ .app_dir = m.in.app_dir, .name = m.in.name, .files = names, .fx = fx, .mode = mode, .npm = m.in.build_npm });
    try m.out.appendSlice(m.a, b.messages);
    m.errors += b.errors;
    m.sources = b.sources;
    m.bundled = b.packages;
    return if (b.errors > 0) null else b;
}

/// The text of `npm-licenses.txt`, for the packages in the bundle and those of the files that the app
/// names; null when there is no package.
fn licensesOf(m: *Maker) !?[]const u8 {
    const packages = try m.npm.packages(m.bundled);
    if (packages.len == 0) return null;
    const l = try bundlem.licenses(m.a, m.io, m.in.app_dir, packages);
    try m.out.appendSlice(m.a, l.messages);
    return l.text;
}

/// Put the component files, the ports file and the effect modules (in `jsfile.fxDir`) into the site and
/// set their URLs. A file that imports nothing goes in as it is, so an app with only such files
/// needs no esbuild.
fn placeComponents(m: *Maker) !void {
    const a = m.a;
    const dir = if (m.in.dev) dev_js_dir else boink_dir;
    const app = try appModules(a, m.in);
    const modules = try std.mem.concat(a, Component, &.{ app, m.in.effects });
    defer {
        m.in.components = modules[0..m.in.components.len];
        if (m.in.ports != null) m.in.ports = modules[app.len - 1];
        m.in.effects = modules[app.len..];
    }
    if (!try needsBundle(a, modules)) {
        for (modules, 0..) |*c, k| {
            const stem = if (k < app.len) c.name else try fxStem(m, c.*);
            const name = if (m.in.dev) try std.fmt.allocPrint(a, "{s}.js", .{stem}) else try hashed(a, stem, c.text, "js");
            c.js = try componentUrl(m, name, c.text);
            try m.put(try std.fmt.allocPrint(a, "{s}/{s}", .{ dir, name }), c.text, "");
        }
        try watchFiles(m, modules[app.len..]);
        return;
    }
    const b = try bundled(m, modules, modules.len - app.len, if (m.in.dev) .dev else .site) orelse return;
    for (b.files) |f| try m.put(try std.fmt.allocPrint(a, "{s}/{s}", .{ dir, f.path }), f.data, "");
    for (modules, b.entries) |*c, e| {
        c.js = try componentUrl(m, e.js, dataOf(b.files, e.js));
        if (e.css) |css| c.css = try componentUrl(m, css, dataOf(b.files, css));
    }
}

const licenses_file = "npm-licenses.txt";

/// Put the files of `licenses/` for `part` into the site. Null: those of each site. No page links them.
fn putNotices(m: *Maker, part: ?[]const u8) !void {
    for (m.in.platform.notices) |n| {
        const wanted = if (n.part) |p| part != null and std.mem.eql(u8, p, part.?) else part == null;
        if (wanted) try m.put(try noticePath(m.a, n), n.text, "");
    }
}

fn noticePath(a: Allocator, n: Notice) ![]const u8 {
    return try std.fmt.allocPrint(a, "{s}/{s}", .{ noticesm.dir, n.name });
}

fn dataOf(files: []const bundlem.File, path: []const u8) []const u8 {
    for (files) |f| if (std.mem.eql(u8, f.path, path)) return f.data;
    unreachable;
}

/// `boink dev`: the text of the boot tells a new version of a file, which has no hash in its name.
fn componentUrl(m: *Maker, name: []const u8, data: []const u8) ![]const u8 {
    return if (m.in.dev) try std.fmt.allocPrint(m.a, "js/{s}?v={s}", .{ name, try hash8(m.a, data) }) else name;
}

fn addonOf(platform: Platform, name: []const u8) ?usize {
    for (platform.addons, 0..) |ad, k| if (std.mem.eql(u8, ad.name, name)) return k;
    return null;
}

/// The start of js.js, which loads a component file when an element of it is in the page.
fn startJs(a: Allocator, o: *std.ArrayList(u8), in: Input, here: []const u8, js_name: []const u8) !void {
    const has_css = for (in.components) |c| {
        if (c.css != null) break true;
    } else false;
    // The stylesheet comes first, because a library may measure its element at the start.
    if (has_css) try o.appendSlice(a,
        \\const css = (path) => new Promise((done) => {
        \\  const link = Object.assign(document.createElement('link'), { rel: 'stylesheet', href: new URL(path, import.meta.url), onload: done, onerror: done });
        \\  document.head.append(link);
        \\});
        \\
    );
    try o.print(a, "(await import('{s}{s}')).start(document.getElementById('app'), {{\n", .{ here, js_name });
    for (in.components) |c| {
        try o.print(a, "  '{s}': ", .{c.mark});
        if (c.css) |css| try o.print(a, "async () => (await css('{s}{s}'), import('{s}{s}')),\n", .{ here, css, here, c.js }) else try o.print(a, "() => import('{s}{s}'),\n", .{ here, c.js });
    }
    try o.appendSlice(a, "});\n");
}

pub const Addon = struct {
    name: []const u8,
    text: []const u8,
    /// Its other files (`addon_parts`); `path` is the name without the add-on's: `mixer.wasm`.
    parts: []const File = &.{},
    /// The path of a file of `addon_parts` that `zig build host` makes and this checkout does not have.
    missing: ?[]const u8 = null,
};

/// The files of the platform that a site holds.
pub const Platform = struct {
    runtime: []const u8,
    addons: []const Addon = &.{},
    /// The files of `licenses/` in a site (notices.zig). Empty: a release before them.
    notices: []const Notice = &.{},
};

/// A file of `licenses/`. `part`: the site has it with this file of `addon_parts` only.
const Notice = struct { name: []const u8, text: []const u8, part: ?[]const u8 = null };

/// The license lists of the decoders: beside a release's main.roc, and in a checkout.
const part_notices = [_]struct { part: []const u8, name: []const u8, bundled: []const u8, in_repo: []const u8 }{
    .{ .part = "audio.decode.wasm", .name = "boink-audio.md", .bundled = "media/AUDIO-LICENSES.md", .in_repo = "../../hostlib/media/AUDIO-LICENSES.md" },
    .{ .part = "audio.opus.wasm", .name = "boink-opus.md", .bundled = "media/OPUS-LICENSE.md", .in_repo = "../../hostlib/opus/LICENSE.md" },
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
    /// The pages of a static export; null: each file is the shell.
    exported: ?*const exportm.Exported = null,
    /// The components of `.js` files that the wasm uses (`usedAddons`).
    components: []const Component = &.{},
    /// `ports.js` or `ports.ts` of the app (`usedAddons`): the boot gives it to `mount`.
    ports: ?Component = null,
    /// The JS files of the effect modules, for a wasm that calls them (`effectModules`).
    effects: []const Component = &.{},
    /// The files of npm packages that the templates name (pkgfile.zig). Null: none, or `Web.single`,
    /// whose templates have the files themselves.
    npm: ?*pkgfilem.Store = null,
    /// boink installs the packages of the app (`npm` in `Build.roc`).
    build_npm: bool = false,
};

pub const File = struct { path: []const u8, data: []const u8 };

pub const Made = struct {
    files: []const File = &.{},
    /// The messages of the site (Roc's format), and how many are errors.
    messages: []const u8 = "",
    errors: u32 = 0,
    /// The files of the app in the bundle of its components (`bundle.Made.sources`), for `boink dev`.
    sources: []const []const u8 = &.{},
    /// The static pages written, `/` not among them.
    pages: usize = 0,
    /// The host configs of `.boink/<app>/hosts/` (paths from that directory), the routes that
    /// the site rewrites, what a host cannot express, and the names of the site's host configs.
    hosts: []const File = &.{},
    rewrites: []const []const u8 = &.{},
    notes: []const []const u8 = &.{},
    host_files: []const []const u8 = &.{},
    /// A static export: `pages` counts the rendered pages (`/` among them), `unrendered` has the
    /// URLs and routes that have none, with the reason, and `empty_404` says what `404.html` is.
    exported: bool = false,
    unrendered: []const []const u8 = &.{},
    empty_404: bool = false,
    /// boink wrote `sitemap.xml` (the `origin` of `.export`).
    sitemap: bool = false,
    /// The files of npm packages, and those of `www/` that name one: `boink dev` serves them from here.
    npm: []const []const u8 = &.{},
    /// What the host configs were made of: a project merges them (`mergeProject`).
    host_input: hostsm.Input = .{},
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
    /// A `Web.single` file: no host configs, so `www/hosts/` and the names of host configs are files like any.
    single: bool = false,
    sources: []const []const u8 = &.{},
    /// The packages of the bundle.
    bundled: []const []const u8 = &.{},
    npm: *pkgfilem.Store,

    /// The Maker of `in`, whose files of packages are `mode`.
    fn of(a: Allocator, io: Io, in: Input, mode: pkgfilem.Mode) !Maker {
        const npm = in.npm orelse try a.create(pkgfilem.Store);
        if (in.npm == null) npm.* = .{ .a = a, .io = io, .app_dir = in.app_dir, .mode = mode };
        return .{ .a = a, .io = io, .in = in, .npm = npm };
    }

    fn told(m: *Maker) !void {
        const said = m.npm.take();
        try m.out.appendSlice(m.a, said.text);
        m.errors += said.errors;
    }

    /// What `boink dev` watches: the files of the bundle and of packages.
    fn watched(m: *Maker) ![]const []const u8 {
        var all: std.ArrayList([]const u8) = .empty;
        try all.appendSlice(m.a, m.sources);
        for (m.npm.files.items) |f| try all.append(m.a, f.path);
        return all.items;
    }

    fn fail(m: *Maker, file: []const u8, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        var d: diagm.Diag = .{ .gpa = m.a, .file = file, .src = "" };
        if (d.report(0, title, fmt, args) == error.OutOfMemory) return error.OutOfMemory;
        try m.out.appendSlice(m.a, d.out.items);
        m.errors += 1;
    }

    fn put(m: *Maker, path: []const u8, data: []const u8, from: []const u8) !void {
        if (m.names.contains(path)) {
            var d: diagm.Diag = .{ .gpa = m.a, .file = from, .src = "" };
            if (d.report(0, "WEB CLASH", "boink writes `{s}` in the site, and so does this file: a file of `www/` cannot have the path of a shell, `404.html`, a hashed file of `_boink/` or a file of `assets/`. Rename it.", .{path}) == error.OutOfMemory) return error.OutOfMemory;
            try m.out.appendSlice(m.a, d.out.items);
            m.errors += 1;
            return;
        }
        try m.names.put(m.a, path, {});
        try m.files.append(m.a, .{ .path = path, .data = data });
    }
};

/// The policy of boink's pages lets jobs.js (core `Worker`) make its workers from a blob URL, and
/// audio.js and packs.js make theirs from their own files, which a single file does not have.
fn workerSrc(platform: Platform, single: bool) []const u8 {
    const jobs = addonOf(platform, "jobs") != null;
    const own = !single and (addonOf(platform, "audio") != null or addonOf(platform, "packs") != null);
    if (jobs and own) return " worker-src 'self' blob:;";
    if (own) return " worker-src 'self';";
    return if (jobs) " worker-src blob:;" else "";
}

/// The first 8 hex digits of the SHA-256 of `data`.
pub fn hash8(a: Allocator, data: []const u8) ![]const u8 {
    var sum: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &sum, .{});
    return try std.fmt.allocPrint(a, "{x}", .{sum[0..4]});
}

/// `stem.<h>.ext`.
fn hashed(a: Allocator, stem: []const u8, data: []const u8, ext: []const u8) ![]const u8 {
    return try std.fmt.allocPrint(a, "{s}.{s}.{s}", .{ stem, try hash8(a, data), ext });
}

/// The name of the `.js` file of an add-on. Its hash covers the text and the parts.
fn addonFile(a: Allocator, ad: Addon, dev: bool) ![]const u8 {
    if (dev) return try std.fmt.allocPrint(a, "{s}.js", .{ad.name});
    if (ad.parts.len == 0) return try hashed(a, ad.name, ad.text, "js");
    var all: std.ArrayList(u8) = .empty;
    try all.appendSlice(a, ad.text);
    for (ad.parts) |p| try all.appendSlice(a, p.data);
    return try hashed(a, ad.name, all.items, "js");
}

/// Where the URLs of a shell start: `` (relative) or the base with its `/`.
pub fn prefixOf(a: Allocator, web: pluginm.Web, routed: bool) ![]const u8 {
    if (std.mem.eql(u8, web.base, "/")) return if (routed) "/" else "";
    return try std.fmt.allocPrint(a, "{s}/", .{web.base});
}

/// The files of `www/` with the URLs of the files of packages that a stylesheet or the template names. Gives
/// the paths of the stylesheets that changed. `prefix`: where the URLs of the shell start.
fn nameFiles(m: *Maker, prefix: []const u8, template: *?[]const u8, www: []File) ![]const []const u8 {
    const a = m.a;
    var changed: std.ArrayList([]const u8) = .empty;
    for (www) |*f| if (std.mem.endsWith(u8, f.path, ".css") and pkgfilem.mayName(f.data)) {
        // Relative URLs, which are right under each base.
        var up: std.ArrayList(u8) = .empty;
        for (f.path) |c| if (c == '/') try up.appendSlice(a, "../");
        const css = try m.npm.css(try bundlem.cat(a, &.{ "www/", f.path }), f.data, try bundlem.cat(a, &.{ up.items, boink_dir, "/" }), null);
        if (css.ptr != f.data.ptr) try changed.append(a, f.path);
        f.data = css;
    };
    if (template.*) |t| if (pkgfilem.mayName(t)) {
        template.* = try pkgfilem.html(m.npm, "www/index.html", t, try bundlem.cat(a, &.{ prefix, boink_dir, "/" }));
    };
    try m.told();
    return changed.items;
}

/// `boink check`: the messages about the files of packages that `www/index.html` and the stylesheets of
/// `www/` name.
pub fn checkWww(a: Allocator, io: Io, app_dir: []const u8) !pkgfilem.Store.Messages {
    var m: Maker = try .of(a, io, .{ .app_dir = app_dir, .name = "", .wasm = "", .platform = .{ .runtime = "" } }, .site);
    var www: std.ArrayList(File) = .empty;
    var template: ?[]const u8 = null;
    try walkWww(&m, try std.fs.path.join(a, &.{ app_dir, "www" }), "", &template, &www);
    // The build tells the messages of the walk.
    m.out = .empty;
    m.errors = 0;
    _ = try nameFiles(&m, "", &template, www.items);
    return .{ .text = m.out.items, .errors = m.errors };
}

/// The site of `in`: the files and the messages. `.errors > 0` writes nothing.
pub fn make(a: Allocator, io: Io, all: Input) !Made {
    var m: Maker = try .of(a, io, try usedAddons(a, io, all), .site);
    try checkPorts(&m);
    try effectModules(&m);
    try placeComponents(&m);
    const in = m.in;
    const rel = in.statics == null and std.mem.eql(u8, in.web.base, "/");
    const prefix = try prefixOf(a, in.web, in.statics != null);

    // The hashed files of `_boink/`.
    const runtime_name = if (in.dev) "runtime.js" else try hashed(a, "runtime", in.platform.runtime, "js");
    const wasm_name = if (in.dev) "app.wasm" else try hashed(a, "app", in.wasm, "wasm");
    var addon_files: std.ArrayList(Addon) = .empty;
    for (in.platform.addons) |ad| try addon_files.append(a, .{ .name = ad.name, .text = try addonFile(a, ad, in.dev) });

    if (in.components.len > 0 and addonOf(in.platform, "js") == null) try m.fail(in.components[0].file, "JS PLATFORM", "The web platform of this app has no js.js, which starts the component. Use a newer release of the platform.", .{});

    for (in.platform.addons) |ad| if (ad.missing) |path| {
        const repo = std.fs.path.dirname(std.fs.path.dirname(std.fs.path.dirname(std.fs.path.dirname(path) orelse "") orelse "") orelse "") orelse ".";
        try m.fail(path, "WEB HOST", "The app needs this file, and the checkout has not built it. Run `zig build host` in {s}, then build the app again.", .{repo});
    };

    // `www/`: the files copied as they are, the CSS links, the template.
    var template: ?[]const u8 = null;
    var www: std.ArrayList(File) = .empty;
    const www_dir = if (std.mem.eql(u8, in.app_dir, ".")) "www" else try std.fs.path.join(a, &.{ in.app_dir, "www" });
    try walkWww(&m, www_dir, "", &template, &www);
    var npm: std.ArrayList([]const u8) = .empty;
    try npm.appendSlice(a, try nameFiles(&m, prefix, &template, www.items));
    for (m.npm.files.items) |f| {
        const path = try bundlem.cat(a, &.{ boink_dir, "/", f.name });
        // Two packages can have the same file.
        if (f.name.len == 0 or m.names.contains(path)) continue;
        try m.put(path, f.data, "");
        try npm.append(a, path);
    }
    if (!in.dev and m.errors == 0) if (try licensesOf(&m)) |text| try m.put(licenses_file, text, "");
    if (!in.dev) try putNotices(&m, null);

    const sheet_links = try placeSheets(&m, prefix);

    // The shell.
    const shell: []const u8 = blk: {
        const boot_url = try std.fmt.allocPrint(a, "{s}{s}/boot.js", .{ prefix, boink_dir });
        var tags = try tagsOf(a, prefix, runtime_name, wasm_name, boot_url, template, workerSrc(in.platform, false));
        tags.links = try std.mem.concat(a, u8, &.{ tags.links, try earlyLinks(a, io, in, prefix, addon_files.items) });
        if (!ownIcon(template, www.items)) {
            tags.links = try std.fmt.allocPrint(a, "<link rel=\"icon\" href=\"{s}favicon.svg\" type=\"image/svg+xml\">\n<link rel=\"icon\" href=\"{s}favicon.ico\" sizes=\"any\">\n{s}", .{ prefix, prefix, tags.links });
            try m.put("favicon.svg", default_icons.svg, "");
            try m.put("favicon.ico", default_icons.ico, "");
        }
        if (template) |t| {
            const shown = try std.fs.path.join(a, &.{ www_dir, "index.html" });
            break :blk (try spliceTemplate(&m, shown, t, sheet_links, tags)) orelse "";
        }
        var css: std.ArrayList(u8) = .empty;
        try css.appendSlice(a, sheet_links);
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
    if (m.errors > 0) return .{ .messages = m.out.items, .errors = m.errors, .sources = try m.watched() };

    // A route whose `pages` a static export writes has no rewrite: another value is a 404.
    var dynamics: std.ArrayList(hostsm.Pattern) = .empty;
    var rendered: std.ArrayList(hostsm.Pattern) = .empty;
    for (in.dynamics) |p| try (if (p.exported) &rendered else &dynamics).append(a, p);
    // The files, shells first so that a clash names the `www/` file.
    var pages: usize = 0;
    var unrendered: std.ArrayList([]const u8) = .empty;
    var own_title: []const u8 = "";
    var sitemap = false;
    var own_sitemap = false;
    if (in.exported) |x| {
        const plain = exportm.Shell.of(shell) orelse {
            try m.fail(try std.fs.path.join(a, &.{ www_dir, "index.html" }), "WEB SHELL", "The element with `id=\"app\"` has no end tag: boink writes each page into it.", .{});
            return .{ .messages = m.out.items, .errors = m.errors };
        };
        const listed = if (in.web.origin.len > 0) try sitemapm.withCanonical(a, in.web.origin, in.web.base, x.pages) else x.pages;
        const heads = try a.alloc([]const u8, listed.len + 1);
        for (listed, heads[1..]) |p, *h| h.* = if (p.moved.len > 0) "" else p.html.head;
        heads[0] = if (x.lost) |r| r.head else "";
        const sh = try plain.sharing(a, heads);
        own_title = try sh.ownTitle(a);
        const lost = if (x.lost) |r| try sh.page(a, r, x.pinned) else try sh.empty(a, x.pinned);
        try m.put("404.html", lost, "");
        if (dynamics.items.len > 0) try m.put(shell_dir ++ "index.html", try sh.empty(a, x.pinned), "");
        for (listed) |p| {
            const data = if (p.moved.len > 0) try sh.empty(a, false) else try sh.page(a, p.html, false);
            const from = if (p.at.page.len == 0) "" else try std.fs.path.join(a, &.{ in.app_dir, p.at.page, "Page.boink" });
            for (try exportm.sitePaths(a, p.path)) |f| try m.put(f, data, from);
            if (p.moved.len > 0) try unrendered.append(a, try std.fmt.allocPrint(a, "{s} (its guard redirects to {s})", .{ p.at.url, p.moved })) else pages += 1;
        }
        // No page has the URL `/`.
        if (!m.names.contains("index.html")) try m.put("index.html", lost, "");
        // A `sitemap.xml` of `www/` is the app's own, as a favicon is.
        if (in.web.origin.len > 0) {
            own_sitemap = for (www.items) |f| {
                if (std.mem.eql(u8, f.path, "sitemap.xml")) break true;
            } else false;
            if (!own_sitemap) if (try sitemapm.sitemap(a, in.web.origin, in.web.base, listed)) |data| {
                try m.put("sitemap.xml", data, "");
                sitemap = true;
            };
        }
    } else {
        try m.put("index.html", shell, "");
        try m.put("404.html", shell, "");
    }
    // Hash URLs: one index.html answers every route; there is nothing to find by path.
    if (in.exported == null) if (in.statics) |sp| if (in.web.urls != .hash) for (sp) |p| {
        const path = p[1..];
        try m.put(try std.fmt.allocPrint(a, "{s}.html", .{path}), shell, "");
        try m.put(try std.fmt.allocPrint(a, "{s}/index.html", .{path}), shell, "");
        pages += 1;
    };
    const boot = try bootText(a, in, prefix, rel, runtime_name, wasm_name, addon_files.items, own_title);
    try m.put(try std.fmt.allocPrint(a, "{s}/boot.js", .{boink_dir}), boot, "");
    try m.put(try std.fmt.allocPrint(a, "{s}/{s}", .{ boink_dir, runtime_name }), in.platform.runtime, "");
    try m.put(try std.fmt.allocPrint(a, "{s}/{s}", .{ boink_dir, wasm_name }), in.wasm, "");
    // devserve.zig serves these folders directly.
    if (!in.dev and std.mem.indexOf(u8, in.wasm, asset_mark) != null) for (try assetDirs(a, in.app_dir, in.name)) |dir| try putAssets(&m, dir, "");
    const opus = for (m.files.items) |f| {
        if (std.mem.startsWith(u8, f.path, assets_dir ++ "/") and std.mem.indexOf(u8, f.data, mediam.opus_mark) != null) break true;
    } else false;
    for (in.platform.addons, addon_files.items) |ad, name| {
        try m.put(try std.fmt.allocPrint(a, "{s}/{s}", .{ boink_dir, name.text }), ad.text, "");
        const stem = name.text[0 .. name.text.len - ".js".len];
        for (ad.parts) |p| {
            // The decoder of Opus sounds.
            if (!opus and std.mem.startsWith(u8, p.path, "opus.")) continue;
            try m.put(try std.fmt.allocPrint(a, "{s}/{s}.{s}", .{ boink_dir, stem, p.path }), p.data, "");
            if (!in.dev) try putNotices(&m, try std.fmt.allocPrint(a, "{s}.{s}", .{ ad.name, p.path }));
        }
    }
    var hosts_made: hostsm.Out = .{};
    var host_input: hostsm.Input = .{};
    {
        var hashed_files: std.ArrayList([]const u8) = .empty;
        for (m.files.items) |f| if (std.mem.startsWith(u8, f.path, boink_dir ++ "/") and !std.mem.eql(u8, f.path, boink_dir ++ "/boot.js")) try hashed_files.append(a, f.path);
        host_input = .{
            .base = in.web.base,
            .hash = in.web.urls == .hash,
            .site_path = in.web.path,
            .statics = in.statics orelse &.{},
            .patterns = dynamics.items,
            .rendered = rendered.items,
            .shell = if (in.exported != null and dynamics.items.len > 0) shell_dir else "",
            .hashed = hashed_files.items,
            .app = m.app_hosts,
        };
        hosts_made = try hostsm.make(a, host_input);
        if (hosts_made.azure_error) |why| try m.fail(try std.fs.path.join(a, &.{ www_dir, "hosts", "staticwebapp.config.json" }), "WEB HOSTS", "{s}: boink merges its routes into it.", .{why});
        for (hosts_made.site) |f| try m.put(f.path, f.data, "");
    }
    for (www.items) |f| try m.put(f.path, f.data, try std.fs.path.join(a, &.{ www_dir, f.path }));
    if (m.errors > 0) return .{ .messages = m.out.items, .errors = m.errors, .sources = try m.watched() };
    sortm.unique(File, "path", m.files.items);
    var host_files: std.ArrayList([]const u8) = .empty;
    for (hosts_made.site) |f| try host_files.append(a, f.path);
    const project = try a.alloc(File, hosts_made.project.len);
    for (hosts_made.project, project) |h, *f| f.* = .{ .path = h.path, .data = h.data };
    if (in.exported != null) for (hosts_made.rewrites) |r| try unrendered.append(a, try std.fmt.allocPrint(a, "{s} (no `pages`; 404.html answers it)", .{r}));
    return .{
        .files = m.files.items,
        .messages = m.out.items,
        .sources = try m.watched(),
        .npm = npm.items,
        .exported = in.exported != null,
        .unrendered = unrendered.items,
        .empty_404 = if (in.exported) |x| x.lost == null else true,
        .pages = pages,
        .hosts = project,
        .rewrites = hosts_made.rewrites,
        .notes = if (own_sitemap) try std.mem.concat(a, []const u8, &.{ hosts_made.notes, &.{"the site has your www/sitemap.xml; boink wrote none"} }) else hosts_made.notes,
        .sitemap = sitemap,
        .host_files = host_files.items,
        .host_input = host_input,
    };
}

/// The folder of the assets in a site.
pub const assets_dir = "assets";

/// Where the assets of the app `name` are: its own folder, and what its plugins made
/// (plugin_emit.zig).
fn assetDirs(a: Allocator, app_dir: []const u8, name: []const u8) ![2][]const u8 {
    return .{ try std.fs.path.join(a, &.{ app_dir, assets_dir }), try std.fs.path.join(a, &.{ app_dir, ".boink", name, assets_dir }) };
}

/// Put the files of the folder `rel` of `root` into the site, without dot files. A path that the
/// site already has is WEB CLASH.
fn putAssets(m: *Maker, root: []const u8, rel: []const u8) !void {
    const a = m.a;
    const dir_path = try std.fs.path.join(a, &.{ root, rel });
    var d = Io.Dir.cwd().openDir(m.io, dir_path, .{ .iterate = true }) catch |e| switch (e) {
        error.FileNotFound => return,
        else => return m.fail(dir_path, "WEB ASSETS", "boink cannot read this folder: {s}.", .{@errorName(e)}),
    };
    defer d.close(m.io);
    var it = d.iterate();
    while (try it.next(m.io)) |e| {
        if (e.name.len == 0 or e.name[0] == '.') continue;
        const sub = if (rel.len == 0) try a.dupe(u8, e.name) else try std.fmt.allocPrint(a, "{s}/{s}", .{ rel, e.name });
        const shown = try std.fs.path.join(a, &.{ root, sub });
        switch (e.kind) {
            .directory => try putAssets(m, root, sub),
            .file, .sym_link => {
                const data = d.readFileAlloc(m.io, e.name, a, .limited(1 << 30)) catch |why| {
                    try m.fail(shown, "WEB ASSETS", "boink cannot read this file: {s}.", .{@errorName(why)});
                    continue;
                };
                try m.put(try std.fmt.allocPrint(a, "{s}/{s}", .{ assets_dir, sub }), data, shown);
            },
            else => {},
        }
    }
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
        if (e.name[0] == '.' and !(!m.single and (std.mem.eql(u8, rel, "hosts") or (rel.len == 0 and std.mem.eql(u8, e.name, ".htaccess"))))) continue;
        try names.append(a, .{ .name = try a.dupe(u8, e.name), .kind = e.kind });
    }
    sortm.unique(Ent, "name", names.items);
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
                if (!m.single and std.mem.eql(u8, rel, "hosts")) {
                    try m.fail(try std.fs.path.join(a, &.{ www_dir, sub }), "WEB HOSTS", "`www/hosts/` holds the app's own rules for a host config that boink writes (`_redirects`, `_headers`, `.htaccess`, `staticwebapp.config.json`), no directory.", .{});
                    continue;
                }
                try walkWww(m, www_dir, sub, template, out);
            },
            .file, .sym_link => {
                const data = d.readFileAlloc(m.io, e.name, a, .limited(1 << 30)) catch continue;
                if (!m.single and std.mem.eql(u8, rel, "hosts")) {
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
                if (!m.single and rel.len == 0 and isHostName(e.name)) {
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

/// The default icon of a site, for an app with none of its own.
pub const icon_names = [_][]const u8{ "favicon.svg", "favicon.ico" };

pub fn isIcon(path: []const u8) bool {
    for (icon_names) |n| if (std.mem.eql(u8, path, n)) return true;
    return false;
}

/// Whether the app has its own favicon: an icon link in its shell, or a `www/favicon.ico` or
/// `www/favicon.svg`. Then boink adds no default icon (the boink logo) to the site.
fn ownIcon(template: ?[]const u8, www: []const File) bool {
    for (www) |f| if (std.mem.eql(u8, f.path, "favicon.ico") or std.mem.eql(u8, f.path, "favicon.svg")) return true;
    const t = template orelse return false;
    var from: usize = 0;
    while (ifind(t, "<link", from)) |at| : (from = at + 5) {
        const end = std.mem.indexOfScalarPos(u8, t, at, '>') orelse t.len;
        var r = at;
        while (ifind(t[0..end], "rel=", r)) |p| : (r = p + 4) {
            var v = p + 4;
            if (v < end and (t[v] == '"' or t[v] == '\'')) v += 1;
            var e = v;
            while (e < end and t[e] != '"' and t[e] != '\'') e += 1;
            var words = std.mem.tokenizeAny(u8, t[v..e], " \t\r\n");
            while (words.next()) |w| if (std.ascii.eqlIgnoreCase(w, "icon")) return true;
        }
    }
    return false;
}

const Tags = struct {
    /// The CSP meta (empty when the template has its own), the preloads, and the boot script.
    csp: []const u8,
    links: []const u8,
    script: []const u8,
};

fn tagsOf(a: Allocator, prefix: []const u8, runtime_name: []const u8, wasm_name: []const u8, boot_url: []const u8, template: ?[]const u8, workers: []const u8) !Tags {
    const own_csp = if (template) |t| hasCsp(t) else false;
    return .{
        .csp = if (own_csp) "" else try std.fmt.allocPrint(a, "<meta http-equiv=\"Content-Security-Policy\" content=\"script-src 'self' 'wasm-unsafe-eval';{s} object-src 'none'; base-uri 'none'\">\n", .{workers}),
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

/// The app's `www/index.html` with boink's tags before `</head>`, and the links of the component
/// stylesheets at `sheetsAt`; null after a WEB SHELL message.
fn spliceTemplate(m: *Maker, shown: []const u8, t: []const u8, sheet_links: []const u8, tags: Tags) !?[]const u8 {
    if (!try checkTemplate(m, shown, t)) return null;
    const at = sheetsAt(t);
    const close = ifind(t, "</head>", 0).?;
    return try std.mem.concat(m.a, u8, &.{ t[0..at], sheet_links, t[at..close], tags.csp, tags.links, tags.script, t[close..] });
}

/// Whether the template may be a shell: false after a WEB SHELL message.
fn checkTemplate(m: *Maker, shown: []const u8, t: []const u8) !bool {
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
        return false;
    }
    return true;
}

/// Whether `p` is in a `<script ...>` tag's attributes (the page loads runtime.js).
fn scriptAround(t: []const u8, p: usize) bool {
    const open = std.mem.lastIndexOfScalar(u8, t[0..p], '<') orelse return false;
    return std.ascii.startsWithIgnoreCase(t[open..], "<script") or std.ascii.startsWithIgnoreCase(t[open..], "<link");
}

/// The mount option `pages` of a static export, in JavaScript; null for none: no page is rendered.
/// An app with no `routes/` gives the path of its one file, only to fill the static parts from it.
fn pagesOf(a: Allocator, in: Input) !?[]const u8 {
    const x = in.exported orelse return null;
    const root = std.mem.eql(u8, in.web.base, "/");
    if (in.statics == null) return try std.fmt.allocPrint(a, "'{s}/'", .{if (root) "" else in.web.base});
    const re = try exportm.pagesRe(a, if (root) "" else in.web.base, x.pages, in.dynamics) orelse return null;
    return try std.fmt.allocPrint(a, "/{s}/", .{re});
}

/// The size of `data` as a host sends it.
pub fn gzipSize(a: Allocator, data: []const u8) !usize {
    const flate = std.compress.flate;
    const window = try a.alloc(u8, flate.max_window_len);
    var out: Io.Writer.Allocating = try .initCapacity(a, data.len / 2 + 64);
    var c: flate.Compress = try .init(&out.writer, window, .gzip, .default);
    try c.writer.writeAll(data);
    try c.finish();
    return out.written().len;
}

/// The `flags` of a routed app's boot are a getter: runtime.js reads `flags` again at a restart
/// after a trap, and the fresh instance has to get the address that the browser shows then.
const flags_note = "  // Read at each mount: a restart after a trap gets the address of now.\n";
/// The URL of an app with `urls(Hash)`, in a JavaScript template string.
const hash_url = "${location.hash.slice(1) || '/'}";

/// The URL of an app with path URLs (`base`, then the path, query and fragment), likewise.
fn pathUrl(a: Allocator, base: []const u8) ![]const u8 {
    const cut = if (std.mem.eql(u8, base, "/")) 0 else base.len;
    return std.fmt.allocPrint(a, "${{location.pathname.slice({d}) || '/'}}${{location.search}}${{location.hash}}", .{cut});
}

/// `title`: the shell's own, for the pages of a static export that have none.
fn bootText(a: Allocator, in: Input, prefix: []const u8, rel: bool, runtime_name: []const u8, wasm_name: []const u8, addons: []const Addon, title: []const u8) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    // In the file itself (`_boink/boot.js`) a relative name is a name beside it.
    const here: []const u8 = if (rel) "./" else try std.fmt.allocPrint(a, "{s}{s}/", .{ prefix, boink_dir });
    const routed = in.statics != null;
    const hash = in.web.urls == .hash;
    try o.print(a, "import {{ mount }} from '{s}{s}';\n", .{ here, runtime_name });
    if (addonOf(in.platform, "tape")) |k| try o.print(a, "import '{s}{s}';\n", .{ here, addons[k].text });
    if (in.ports) |p| {
        try o.print(a, "import * as ports from '{s}{s}';\n", .{ here, p.js });
        if (p.css) |css| try cssLink(a, &o, here, css);
    }
    for (in.effects) |c| if (c.css) |css| try cssLink(a, &o, here, css);
    if (in.exported) |x| {
        try o.appendSlice(a, "const root = document.getElementById('app');\n");
        // ` 404` after the history index: the host has no file for this URL (`exportm.lost_mark`,
        // routes.zig `pinned`). The mark is of the URL that the page was loaded with.
        if (routed and x.pinned) try o.appendSlice(a, "const lost = document.querySelector('meta[name=\"boink-404\"]') && location.pathname.replace(/\\/$/, '');\n");
    } else if (routed) try o.appendSlice(a,
        \\const f = document.getElementById('boink-flags');
        \\const served = f ? JSON.parse(f.textContent) : '';
        \\let booted = false;
        \\
    );
    try o.appendSlice(a, "window.app = await mount({\n");
    if (rel) {
        try o.print(a, "  wasm: new URL('{s}{s}', import.meta.url).href,\n", .{ here, wasm_name });
    } else try o.print(a, "  wasm: '{s}{s}',\n", .{ here, wasm_name });
    try o.appendSlice(a, if (in.exported != null) "  root,\n" else "  root: document.getElementById('app'),\n");
    const url = if (!routed) "" else if (hash) hash_url else try pathUrl(a, in.web.base);
    if (in.exported) |x| {
        // The page is in the file. In the empty shell there is nothing, or what the author wrote there:
        // hydration takes that out.
        const mark = if (x.pinned) "${location.pathname.replace(/\\/$/, '') === lost ? ' 404' : ''}" else "";
        if (routed) try o.print(a, flags_note ++ "  get flags() {{\n    return `{s}\\n${{history.state?.i ?? 0}}{s}`;\n  }},\n", .{ url, mark }) else try o.appendSlice(a, "  flags: '',\n");
        try o.appendSlice(a, "  hydrate: root.hasChildNodes(),\n");
        if (try pagesOf(a, in)) |re| try o.print(a, "  pages: {s},\n", .{re});
        try o.print(a, "  title: {s},\n", .{try std.json.Stringify.valueAlloc(a, title, .{})});
    } else if (!routed) {
        try o.appendSlice(a, "  flags: '',\n");
    } else {
        // A server's flags (the URL, the index, then the root layout's text) are the first mount's.
        // After a restart the URL and the index are those of now, and the server's text stays.
        try o.print(a, flags_note ++
            \\  get flags() {{
            \\    if (f && !booted) return (booted = true), served;
            \\    return [`{s}`, history.state?.i ?? 0, ...served.split('\n').slice(2)].join('\n');
            \\  }},
            \\  hydrate: !!f,
            \\
        , .{url});
    }
    try o.print(a, "  check: {s},\n", .{if (in.check) "true" else "false"});
    try fxOption(a, &o, in, here, rel);
    try mountOptions(a, &o, in);
    // `<base>:`; the same for every build of the app, whatever the hashes of the files.
    try o.print(a, "  storagePrefix: '{s}:',\n", .{if (hash) "/" else in.web.base});
    const js = addonOf(in.platform, "js");
    // js.js is the last one, and the runtime does not ask for it.
    const asked = addons[0 .. js orelse addons.len];
    if (asked.len > 0) {
        try o.appendSlice(a, "  addons: { ");
        for (asked, 0..) |ad, k| try o.print(a, "{s}{s}: () => import('{s}{s}')", .{ if (k == 0) "" else ", ", ad.name, here, ad.text });
        try o.appendSlice(a, " },\n");
    }
    try o.appendSlice(a, "});\n");
    if (js) |k| try startJs(a, &o, in, here, addons[k].text);
    return o.items;
}

fn cssLink(a: Allocator, o: *std.ArrayList(u8), here: []const u8, css: []const u8) !void {
    try o.print(a, "document.head.append(Object.assign(document.createElement('link'), {{ rel: 'stylesheet', href: new URL('{s}{s}', import.meta.url) }}));\n", .{ here, css });
}

/// The option `fx` of `mount`: the URL of each effect module, which the runtime imports at its
/// first call. The key is `Module`, or `key/Module` of a package (jsfx.zig). A module's CSS is in the page from the start.
fn fxOption(a: Allocator, o: *std.ArrayList(u8), in: Input, here: []const u8, rel: bool) !void {
    if (in.effects.len == 0) return;
    try o.appendSlice(a, "  fx: {\n");
    for (in.effects) |c| {
        if (rel) try o.print(a, "    '{s}': new URL('{s}{s}', import.meta.url).href,\n", .{ c.name, here, c.js }) else try o.print(a, "    '{s}': '{s}{s}',\n", .{ c.name, here, c.js });
    }
    try o.appendSlice(a, "  },\n");
}

/// The options of `mount` that a site has only in some builds. `warn`: the runtime tells of a
/// selector with no match and a port with no handler.
fn mountOptions(a: Allocator, o: *std.ArrayList(u8), in: Input) !void {
    if (in.ports != null) try o.appendSlice(a, "  ports,\n");
    if (in.check or in.dev) try o.appendSlice(a, "  warn: true,\n");
}

// ---- Web.single: one HTML file (RT16c) ----

/// A module of the platform for the inline script: its text with the `export` keywords of
/// its top-level declarations removed, and what it exported.
const Stripped = struct { text: []const u8, names: []const []const u8 };

/// `text` is a module of the shape the platform's `www/` files have: no `import`, and each export
/// a declaration at the start of a line (`export async function mount`, `export const leave`).
/// Null after a WEB SINGLE message.
fn stripExports(m: *Maker, file: []const u8, text: []const u8) !?Stripped {
    const a = m.a;
    var o: std.ArrayList(u8) = .empty;
    var names: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var first = true;
    while (lines.next()) |line| {
        if (!first) try o.append(a, '\n');
        first = false;
        if (std.mem.startsWith(u8, line, "import ")) {
            try m.fail(file, "WEB SINGLE", "`{s}` has an `import`: a file of the platform is one module with no import, so it can be a function of the one file.", .{file});
            return null;
        }
        if (!std.mem.startsWith(u8, line, "export ")) {
            try o.appendSlice(a, line);
            continue;
        }
        var rest = line["export ".len..];
        const rest0 = rest;
        if (std.mem.startsWith(u8, rest, "async ")) rest = rest["async ".len..];
        var ok = false;
        for ([_][]const u8{ "function", "const", "let", "class" }) |kw| {
            if (std.mem.startsWith(u8, rest, kw) and rest.len > kw.len and (rest[kw.len] == ' ' or rest[kw.len] == '*')) {
                rest = std.mem.trimStart(u8, rest[kw.len..], " *");
                ok = true;
                break;
            }
        }
        var end: usize = 0;
        while (end < rest.len and (std.ascii.isAlphanumeric(rest[end]) or rest[end] == '_' or rest[end] == '$')) end += 1;
        if (!ok or end == 0) {
            try m.fail(file, "WEB SINGLE", "`{s}` has an `export` that is not `export function NAME`, `export async function NAME` or `export const NAME`: boink makes the module a function of the one file.", .{file});
            return null;
        }
        try names.append(a, rest[0..end]);
        try o.appendSlice(a, rest0);
    }
    return .{ .text = o.items, .names = names.items };
}

/// `text` with each `needle` written `with`.
pub fn replaceAll(a: Allocator, text: []const u8, needle: []const u8, with: []const u8) ![]const u8 {
    if (std.mem.indexOf(u8, text, needle) == null) return text;
    var o: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, text, at, needle)) |p| {
        try o.appendSlice(a, text[at..p]);
        try o.appendSlice(a, with);
        at = p + needle.len;
    }
    try o.appendSlice(a, text[at..]);
    return o.items;
}

/// `data:` URL of a file of `www/`.
pub fn dataUrl(a: Allocator, f: File) ![]const u8 {
    const enc = std.base64.standard.Encoder;
    const buf = try a.alloc(u8, enc.calcSize(f.data.len));
    return try std.fmt.allocPrint(a, "data:{s};base64,{s}", .{ devserve.mimeType(f.path), enc.encode(buf, f.data) });
}

/// The index of the `www/` file a reference names (a relative path, `./` and `?query` or
/// `#fragment` dropped), or null: an absolute path, a URL and a missing file name none.
fn wwwIndex(files: []const File, ref: []const u8) ?usize {
    var r = ref;
    while (std.mem.startsWith(u8, r, "./")) r = r[2..];
    if (std.mem.indexOfAny(u8, r, "?#")) |q| r = r[0..q];
    if (r.len == 0 or r[0] == '/') return null;
    for (files, 0..) |f, k| if (std.mem.eql(u8, f.path, r)) return k;
    return null;
}

/// The reference `ref` of a file in the directory `dir` of `www/` ("": `www/` itself), from
/// `www/`. An absolute path, a URL and a `#fragment` stay as they are.
fn fromWww(a: Allocator, dir: []const u8, ref: []const u8) ![]const u8 {
    if (dir.len == 0 or ref.len == 0 or ref[0] == '/' or ref[0] == '#' or std.mem.indexOfScalar(u8, ref, ':') != null) return ref;
    return std.fs.path.resolvePosix(a, &.{ dir, ref[0 .. std.mem.indexOfAny(u8, ref, "?#") orelse ref.len] });
}

/// A stylesheet of the directory `dir` of `www/` ("": `www/` itself) with each `url(x)` that
/// names a file of `www/` written as a `data:` URL.
fn inlineCss(a: Allocator, css: []const u8, dir: []const u8, files: []const File, used: []bool) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, css, at, "url(")) |p| {
        const close = std.mem.indexOfScalarPos(u8, css, p, ')') orelse break;
        const arg = std.mem.trim(u8, css[p + 4 .. close], " \t\r\n\"'");
        try o.appendSlice(a, css[at..p]);
        if (wwwIndex(files, try fromWww(a, dir, arg))) |k| {
            used[k] = true;
            try o.print(a, "url(\"{s}\")", .{try dataUrl(a, files[k])});
        } else try o.appendSlice(a, css[p .. close + 1]);
        at = close + 1;
    }
    try o.appendSlice(a, css[at..]);
    return o.items;
}

/// The attribute values `href="x"` and `src="x"` of a tag, with the ones that name a file of
/// `www/` written as `data:` URLs.
fn inlineAttrs(a: Allocator, tag: []const u8, files: []const File, used: []bool) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    var i: usize = 0;
    while (i < tag.len) : (i += 1) {
        if (i == 0 or !std.ascii.isWhitespace(tag[i - 1])) continue;
        const name: []const u8 = if (std.ascii.startsWithIgnoreCase(tag[i..], "href=")) "href=" else if (std.ascii.startsWithIgnoreCase(tag[i..], "src=")) "src=" else continue;
        const q = i + name.len;
        if (q >= tag.len or (tag[q] != '"' and tag[q] != '\'')) continue;
        const end = std.mem.indexOfScalarPos(u8, tag, q + 1, tag[q]) orelse break;
        if (wwwIndex(files, tag[q + 1 .. end])) |k| {
            used[k] = true;
            try o.appendSlice(a, tag[at .. q + 1]);
            try o.appendSlice(a, try dataUrl(a, files[k]));
            at = end;
        }
        i = end;
    }
    try o.appendSlice(a, tag[at..]);
    return o.items;
}

/// The ` media="..."` of a tag, else "".
fn mediaOf(a: Allocator, tag: []const u8) ![]const u8 {
    const m = (ifind(tag, " media=", 0) orelse return "") + " media=".len;
    if (m >= tag.len or (tag[m] != '"' and tag[m] != '\'')) return "";
    const e = std.mem.indexOfScalarPos(u8, tag, m + 1, tag[m]) orelse return "";
    return std.fmt.allocPrint(a, " media={s}", .{tag[m .. e + 1]});
}

/// The template with its tags that name a file of `www/` inlined: a stylesheet link of a top-level
/// `.css` goes (its text is in the `<style>`), one of a subdirectory becomes a `<style>` in its
/// place, `href` and `src` become `data:` URLs.
fn inlineTemplate(a: Allocator, t: []const u8, files: []const File, used: []bool) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    while (std.mem.indexOfScalarPos(u8, t, at, '<')) |p| {
        const close = std.mem.indexOfScalarPos(u8, t, p, '>') orelse break;
        const tag = t[p .. close + 1];
        try o.appendSlice(a, t[at..p]);
        at = close + 1;
        if (std.ascii.startsWithIgnoreCase(tag, "<link") and ifind(tag, "stylesheet", 0) != null) {
            if (ifind(tag, "href=", 0)) |h| {
                const q = h + 5;
                if (q < tag.len and (tag[q] == '"' or tag[q] == '\'')) if (std.mem.indexOfScalarPos(u8, tag, q + 1, tag[q])) |e| {
                    if (wwwIndex(files, tag[q + 1 .. e])) |k| if (std.mem.endsWith(u8, files[k].path, ".css")) {
                        const dir = std.fs.path.dirnamePosix(files[k].path) orelse {
                            // The line break after it goes too.
                            if (at < t.len and t[at] == '\n') at += 1;
                            continue;
                        };
                        used[k] = true;
                        const css = try inlineCss(a, files[k].data, dir, files, used);
                        try o.print(a, "<style{s}>\n{s}\n</style>", .{ try mediaOf(a, tag), try replaceAll(a, css, "</style", "<\\/style") });
                        continue;
                    };
                };
            }
        }
        try o.appendSlice(a, try inlineAttrs(a, tag, files, used));
    }
    try o.appendSlice(a, t[at..]);
    return o.items;
}

/// The one file of `Web.single` (RT16c): `Made.files[0]` has it, at `web.path`. The files after it are
/// those of `licenses/`, for the folder of the page.
///
///     <!DOCTYPE html>
///     <html lang="en"><head> ... the CSP meta (the SHA-256 of the module), <style> ... </style></head>
///     <body><div id="app"></div>
///     <script type="application/octet-stream" id="boink-wasm">BASE64</script>
///     <script type="module">runtime.js without `export`; the add-ons as functions; the boot</script>
///
/// A script of another `type` is never run and the CSP does not apply to it: the wasm is its
/// text. The module decodes it and gives the bytes to `mount`. The add-ons are inlined as
/// functions that run when runtime.js asks for them (the first time an op needs one).
pub fn makeSingle(a: Allocator, io: Io, all: Input) !Made {
    const in = try usedAddons(a, io, all);
    var m: Maker = try .of(a, io, in, .single);
    m.single = true;
    var template: ?[]const u8 = null;
    var www: std.ArrayList(File) = .empty;
    const www_dir = if (std.mem.eql(u8, in.app_dir, ".")) "www" else try std.fs.path.join(a, &.{ in.app_dir, "www" });
    try walkWww(&m, www_dir, "", &template, &www);
    const own_files = www.items.len;
    _ = try nameFiles(&m, "", &template, www.items);
    // A stylesheet that the template names becomes a `<style>` as one of `www/` does.
    for (m.npm.files.items) |f| if (f.name.len > 0) try www.append(a, .{ .path = try bundlem.cat(a, &.{ boink_dir, "/", f.name }), .data = f.data });
    if (template) |t| _ = try checkTemplate(&m, try std.fs.path.join(a, &.{ www_dir, "index.html" }), t);
    const runtime = try stripExports(&m, "runtime.js", in.platform.runtime);
    if (runtime != null and std.mem.indexOf(u8, runtime.?.text, "async function mount(") == null)
        try m.fail("runtime.js", "WEB SINGLE", "runtime.js has no `export async function mount`.", .{});
    var adds: std.ArrayList(Stripped) = .empty;
    for (in.platform.addons) |ad| {
        const file = try std.fmt.allocPrint(a, "{s}.js", .{ad.name});
        if (try stripExports(&m, file, ad.text)) |s| try adds.append(a, s);
    }
    try checkPorts(&m);
    try effectModules(&m);
    for (m.in.effects) |c| try m.fail(c.file, "JS SINGLE", "`{s}` cannot go into the one file: JS effects need `Web.site`.", .{c.file});
    var bodies: std.ArrayList([]const u8) = .empty;
    var bundle: ?bundlem.Made = null;
    const modules = try appModules(a, in);
    if (try needsBundle(a, modules)) {
        bundle = try bundled(&m, modules, 0, .single);
        for (modules) |c| try bodies.append(a, try std.fmt.allocPrint(a, "return " ++ bundlem.single_name ++ ".{s}();\n", .{try jsfilem.flatName(a, c.file, '$')}));
    } else for (modules, 0..) |c, k| {
        var named: std.ArrayList([]const u8) = .empty;
        // The ports file has named exports too; a component has its default only.
        if (k == in.components.len) for (try portsm.exportsOf(a, c.text) orelse &.{}) |x| try named.append(a, x.name);
        var why: []const u8 = "";
        if (try jsfilem.moduleBody(a, c.text, named.items, &why)) |body| try bodies.append(a, body) else try m.fail(c.file, "WEB SINGLE", "`{s}` cannot go into the one file: {s}.", .{ c.file, why });
    }
    if (in.components.len > 0 and addonOf(in.platform, "js") == null) try m.fail("js.js", "WEB SINGLE", "The web platform of this app has no js.js, which starts the components of `.js` files. Use a newer release of the platform.", .{});
    if (m.errors > 0) return .{ .messages = m.out.items, .errors = m.errors, .sources = m.sources };

    // The CSS of `www/`, in name order, and the files that it and the template name.
    const used = try a.alloc(bool, www.items.len);
    @memset(used, false);
    var css: std.ArrayList(u8) = .empty;
    // The component stylesheets first, so the app's own CSS wins.
    for (try usedSheets(a, io, in)) |s| {
        try css.appendSlice(a, s.text);
        if (!std.mem.endsWith(u8, css.items, "\n")) try css.append(a, '\n');
    }
    for (www.items, 0..) |f, k| if (std.mem.indexOfScalar(u8, f.path, '/') == null and std.mem.endsWith(u8, f.path, ".css")) {
        used[k] = true;
        try css.appendSlice(a, try inlineCss(a, f.data, "", www.items, used));
        if (!std.mem.endsWith(u8, css.items, "\n")) try css.append(a, '\n');
    };
    var licenses: []const u8 = "";
    if (bundle) |x| {
        for (x.files) |f| if (std.mem.eql(u8, f.path, bundlem.single_css)) try css.appendSlice(a, f.data);
    }
    if (try licensesOf(&m)) |text| licenses = try std.fmt.allocPrint(a, "<script type=\"text/plain\" id=\"npm-licenses\">\n{s}</script>\n", .{try replaceAll(a, text, "</script", "<\\/script")});
    const style = if (css.items.len == 0) "" else try std.fmt.allocPrint(a, "<style>\n{s}</style>\n", .{try replaceAll(a, css.items, "</style", "<\\/style")});
    const page: ?[]const u8 = if (template) |t| try inlineTemplate(a, t, www.items, used) else null;

    // The module.
    var js: std.ArrayList(u8) = .empty;
    try js.appendSlice(a, runtime.?.text);
    if (!std.mem.endsWith(u8, js.items, "\n")) try js.append(a, '\n');
    try js.appendSlice(a, "{\n");
    try js.appendSlice(a, "const lazy = (f) => {\n  let v;\n  return async () => (v ??= f());\n};\n");
    try js.appendSlice(a, "const addons = {\n");
    for (in.platform.addons, adds.items) |ad, s| {
        try js.print(a, "  {s}: lazy(() => {{\n", .{ad.name});
        try js.appendSlice(a, s.text);
        if (!std.mem.endsWith(u8, s.text, "\n")) try js.append(a, '\n');
        try js.appendSlice(a, "    return { ");
        for (s.names, 0..) |n, k| try js.print(a, "{s}{s}", .{ if (k == 0) "" else ", ", n });
        try js.appendSlice(a, " };\n  }),\n");
    }
    try js.appendSlice(a, "};\n");
    // Before the boot, which waits for the ports file.
    if (bundle) |x| try js.appendSlice(a, dataOf(x.files, bundlem.single_js));
    if (in.ports != null) try js.print(a, "const ports = await (async () => {{\n{s}}})();\n", .{bodies.items[in.components.len]});
    try js.appendSlice(a, try bootSingle(a, in));
    if (in.components.len > 0) {
        try js.appendSlice(a, "(await addons.js()).start(document.getElementById('app'), {\n");
        for (in.components, bodies.items[0..in.components.len]) |c, body| try js.print(a, "  '{s}': async () => {{\n{s}  }},\n", .{ c.mark, body });
        try js.appendSlice(a, "});\n");
    }
    try js.appendSlice(a, "}\n");
    const module = try replaceAll(a, js.items, "</script", "<\\/script");

    // The CSP: the SHA-256 of the module's exact text.
    var sum: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(module, &sum, .{});
    const enc = std.base64.standard.Encoder;
    var hb: [enc.calcSize(32)]u8 = undefined;
    const own_csp = if (template) |t| hasCsp(t) else false;
    const csp: []const u8 = if (own_csp) "" else try std.fmt.allocPrint(a, "<meta http-equiv=\"Content-Security-Policy\" content=\"script-src 'sha256-{s}' 'wasm-unsafe-eval';{s} object-src 'none'; base-uri 'none'\">\n", .{ enc.encode(&hb, &sum), workerSrc(in.platform, true) });
    const wb = try a.alloc(u8, enc.calcSize(in.wasm.len));
    const scripts = try std.fmt.allocPrint(a, "<script type=\"application/octet-stream\" id=\"boink-wasm\">{s}</script>\n<script type=\"module\">{s}</script>\n{s}", .{ enc.encode(wb, in.wasm), module, licenses });

    const html: []const u8 = if (page) |t| blk: {
        const head = ifind(t, "</head>", 0).?;
        const body = std.mem.lastIndexOf(u8, t, "</body>") orelse (std.mem.lastIndexOf(u8, t, "</html>") orelse t.len);
        break :blk try std.mem.concat(a, u8, &.{ t[0..head], csp, style, t[head..body], scripts, t[body..] });
    } else try std.fmt.allocPrint(a,
        \\<!DOCTYPE html>
        \\<html lang="en"><head><meta charset="utf-8">
        \\<meta name="viewport" content="width=device-width, initial-scale=1">
        \\{s}<title>{s}</title>
        \\{s}</head><body><div id="app"></div>
        \\{s}</body></html>
        \\
    , .{ csp, in.name, style, scripts });

    // What the file does not hold: `www/` files that no CSS or template names.
    var rest: std.ArrayList(u8) = .empty;
    var n_rest: usize = 0;
    for (www.items[0..own_files], used[0..own_files]) |f, u| if (!u) {
        try rest.print(a, "{s}`{s}`", .{ if (n_rest == 0) "" else ", ", f.path });
        n_rest += 1;
    };
    if (n_rest > 0) {
        var d: diagm.Diag = .{ .gpa = a, .file = www_dir, .src = "" };
        try d.warn(0, "WEB SINGLE ASSETS", "These files of `www/` are not in the file: {s}. A page of one file reads a file only where the CSS or the page names it (`url(img/x.png)`, `<link rel=\"icon\" href=\"favicon.ico\">`). Reference them by a full URL, or use Web.site.", .{rest.items});
        try m.out.appendSlice(a, d.out.items);
    }
    var files: std.ArrayList(File) = .empty;
    try files.append(a, .{ .path = in.web.path, .data = html });
    // This shape writes no decoder files (`addon_parts`), so it needs no license of them.
    for (in.platform.notices) |n| if (n.part == null) try files.append(a, .{ .path = try noticePath(a, n), .data = n.text });
    return .{ .files = files.items, .messages = m.out.items };
}

/// The boot of the module: the wasm from the data block, the flags, the options and the add-ons.
fn bootSingle(a: Allocator, in: Input) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    const routed = in.statics != null;
    const urls_hash = in.web.urls == .hash;
    if (addonOf(in.platform, "tape") != null) try o.appendSlice(a, "await addons.tape();\n");
    try o.appendSlice(a, "const b64 = document.getElementById('boink-wasm').textContent;\n");
    try o.appendSlice(a, "window.app = await mount({\n");
    try o.appendSlice(a, "  wasm: Uint8Array.fromBase64 ? Uint8Array.fromBase64(b64) : Uint8Array.from(atob(b64), (c) => c.charCodeAt(0)),\n");
    try o.appendSlice(a, "  root: document.getElementById('app'),\n");
    if (!routed) {
        try o.appendSlice(a, "  flags: '',\n");
    } else {
        // A page opened from disk keeps its route in the fragment (router.js says so once).
        const url = if (urls_hash) hash_url else try std.fmt.allocPrint(a, "${{location.protocol === 'file:' ? location.hash.slice(1) || '/' : `{s}`}}", .{try pathUrl(a, in.web.base)});
        try o.print(a, flags_note ++ "  get flags() {{\n    return `{s}\\n${{history.state?.i ?? 0}}`;\n  }},\n", .{url});
    }
    try o.print(a, "  check: {s},\n", .{if (in.check) "true" else "false"});
    try mountOptions(a, &o, in);
    // The file's name: Chromium gives every `file:` page one storage, so two files need two prefixes.
    try o.print(a, "  storagePrefix: '{s}:',\n", .{std.fs.path.stem(in.web.path)});
    if (in.platform.addons.len > 0) try o.appendSlice(a, "  addons,\n");
    try o.appendSlice(a, "});\n");
    return o.items;
}

/// The build summary of a single file.
pub fn singleSummary(a: Allocator, path: []const u8, bytes: usize) ![]const u8 {
    const p = if (std.mem.startsWith(u8, path, "./")) path[2..] else path;
    return try std.fmt.allocPrint(a, "single: {s} ({d} bytes: the wasm, the runtime, the add-ons and the CSS in one file)\n", .{ p, bytes });
}

// ---- the files on disk ----

/// The file name of the manifest in `.boink/<name>/`.
pub const manifest_name = "site-manifest";

/// The manifest of the last build: `.boink/<name>/site-manifest`.
pub fn manifestPath(a: Allocator, app_dir: []const u8, name: []const u8) ![]const u8 {
    return std.fs.path.join(a, &.{ app_dir, ".boink", name, manifest_name });
}

/// A manifest line with a `..` part: it could leave the output directory.
fn hasDotDot(line: []const u8) bool {
    var it = std.mem.tokenizeAny(u8, line, "/\\");
    while (it.next()) |part| if (std.mem.eql(u8, part, "..")) return true;
    return false;
}

/// A manifest's first line is `/ <dir>`, the output directory from the app directory. (No file
/// of a site starts with `/`, and a boink before 0.0.10 skips such a line.)
const dir_mark = "/ ";

/// `dist` of `./dist/`; `.` of an empty path.
fn plainDir(dir: []const u8) []const u8 {
    var d = std.mem.trimEnd(u8, dir, "/");
    while (std.mem.startsWith(u8, d, "./")) d = std.mem.trimStart(u8, d[2..], "/");
    return if (d.len == 0) "." else d;
}

/// Writes the files of a build into `dir` of the app directory: the files of the last manifest are
/// removed first (and their empty directories), then `files` are written and the manifest says
/// which. When the last build wrote to another directory, its files stay, because the user may
/// keep them; the result names them for a note (null: nothing is left).
pub fn write(a: Allocator, io: Io, app_dir: []const u8, dir: []const u8, manifest: []const u8, files: []const File) !?[]const u8 {
    const cwd = Io.Dir.cwd();
    const out_dir = try std.fs.path.join(a, &.{ app_dir, dir });
    var left: ?[]const u8 = null;
    if (cwd.readFileAlloc(io, manifest, a, .limited(16 << 20))) |old| {
        var lines = std.mem.splitScalar(u8, old, '\n');
        var olds: std.ArrayList([]const u8) = .empty;
        // The files that are not in `licenses/`.
        var pages: usize = 0;
        var old_dir: ?[]const u8 = null;
        while (lines.next()) |l| {
            if (std.mem.startsWith(u8, l, dir_mark)) old_dir = plainDir(l[dir_mark.len..]);
            if (l.len == 0 or l[0] == '/' or l[0] == '\\' or hasDotDot(l)) continue;
            try olds.append(a, l);
            pages += @intFromBool(!std.mem.startsWith(u8, l, noticesm.dir ++ "/"));
        }
        if (old_dir == null or std.mem.eql(u8, old_dir.?, plainDir(dir))) {
            try removeOld(a, io, out_dir, olds.items);
        } else for (olds.items) |l| {
            const p = if (std.mem.eql(u8, old_dir.?, ".")) l else try std.fs.path.join(a, &.{ old_dir.?, l });
            cwd.access(io, try std.fs.path.join(a, &.{ app_dir, p }), .{}) catch continue;
            // The page of `Web.single` by its name, because its directory can be that of the app. A site by its directory.
            left = if (pages == 1) p else try std.fmt.allocPrint(a, "{s}/", .{old_dir.?});
            break;
        }
    } else |_| {}
    try cwd.createDirPath(io, out_dir);
    var list: std.ArrayList(u8) = .empty;
    try list.print(a, "{s}{s}\n", .{ dir_mark, plainDir(dir) });
    for (files) |f| {
        const p = try std.fs.path.join(a, &.{ out_dir, f.path });
        if (std.fs.path.dirname(p)) |d| try cwd.createDirPath(io, d);
        try cwd.writeFile(io, .{ .sub_path = p, .data = f.data });
        try list.print(a, "{s}\n", .{f.path});
    }
    try cwd.createDirPath(io, std.fs.path.dirname(manifest).?);
    try cwd.writeFile(io, .{ .sub_path = manifest, .data = list.items });
    return left;
}

/// Removes the files `olds` of `out_dir`, then their directories that are empty.
fn removeOld(a: Allocator, io: Io, out_dir: []const u8, olds: []const []const u8) !void {
    const cwd = Io.Dir.cwd();
    var dirs: std.ArrayList([]const u8) = .empty;
    for (olds) |l| {
        cwd.deleteFile(io, try std.fs.path.join(a, &.{ out_dir, l })) catch {};
        var up = std.fs.path.dirname(l);
        while (up) |u| : (up = std.fs.path.dirname(u)) try dirs.append(a, try std.fs.path.join(a, &.{ out_dir, u }));
    }
    // Deepest first; a directory with a file of the user's stays.
    std.sort.heap([]const u8, dirs.items, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return x.len > y.len;
        }
    }.lt);
    for (dirs.items) |dp| cwd.deleteDir(io, dp) catch {};
}

/// The files `names` of `files` in the directory `dir`, which has nothing else: a file that is as it was
/// is not written, and one that is not in `names` goes.
pub fn writeChanged(a: Allocator, io: Io, dir: []const u8, files: []const File, names: []const []const u8) !void {
    const cwd = Io.Dir.cwd();
    var want: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (files) |f| try want.put(a, f.path, f.data);
    var keep: std.StringHashMapUnmanaged(void) = .empty;
    try cwd.createDirPath(io, dir);
    for (names) |n| {
        const data = want.get(n) orelse continue;
        if ((try keep.getOrPut(a, n)).found_existing) continue;
        const p = try std.fs.path.join(a, &.{ dir, n });
        if (cwd.readFileAlloc(io, p, a, .limited(1 << 30))) |old| {
            if (std.mem.eql(u8, old, data)) continue;
        } else |_| if (std.fs.path.dirname(p)) |d| try cwd.createDirPath(io, d);
        // Whole or not at all, for a request that comes now.
        const tmp = try std.fmt.allocPrint(a, "{s}.tmp", .{p});
        try cwd.writeFile(io, .{ .sub_path = tmp, .data = data });
        try cwd.rename(tmp, cwd, p, io);
    }
    try sweep(a, io, dir, "", &keep);
}

fn sweep(a: Allocator, io: Io, dir: []const u8, rel: []const u8, keep: *const std.StringHashMapUnmanaged(void)) !void {
    var gone: std.ArrayList([]const u8) = .empty;
    var d = try Io.Dir.cwd().openDir(io, try std.fs.path.join(a, &.{ dir, rel }), .{ .iterate = true });
    defer d.close(io);
    var it = d.iterate();
    while (try it.next(io)) |e| {
        const name = if (rel.len == 0) try a.dupe(u8, e.name) else try std.fmt.allocPrint(a, "{s}/{s}", .{ rel, e.name });
        if (e.kind == .directory) {
            try sweep(a, io, dir, name, keep);
            // Only an empty one goes.
            try gone.append(a, name);
        } else if (!keep.contains(name)) try gone.append(a, name);
    }
    for (gone.items) |n| {
        const p = try std.fs.path.join(a, &.{ dir, n });
        Io.Dir.cwd().deleteFile(io, p) catch Io.Dir.cwd().deleteDir(io, p) catch {};
    }
}

/// The build summary: `site: dist/ (index.html, 3 static pages, 404.html; 200 rewrites for
/// posts/[id=U64])`, with `.export` `site: dist/ (168 pages rendered, 404.html)` and a line for each
/// page that is not rendered; the host configs written, the files to merge and what a host cannot do.
pub fn summary(a: Allocator, out_dir: []const u8, hosts_dir: []const u8, made: Made) ![]const u8 {
    const dir = if (std.mem.startsWith(u8, out_dir, "./")) out_dir[2..] else out_dir;
    var o: std.ArrayList(u8) = .empty;
    try o.print(a, "site: {s}/ (", .{dir});
    try contents(a, &o, made);
    try o.appendSlice(a, ")\n");
    try hostLines(a, &o, dir, hosts_dir, made);
    return o.items;
}

/// The line of an app in the build of a project (`projectSummary` follows the apps):
/// `app: admin/app.roc at /admin (index.html, 404.html)`.
pub fn appLine(a: Allocator, path: []const u8, base: []const u8, made: Made) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try o.print(a, "app: {s} at {s} (", .{ path, base });
    try contents(a, &o, made);
    try o.appendSlice(a, ")\n");
    return o.items;
}

/// The summary of the site of a project: `site: dist/ (2 apps: / and /admin)`, then the lines of the
/// host configs as `summary` has them.
pub fn projectSummary(a: Allocator, out_dir: []const u8, hosts_dir: []const u8, apps: []const ProjectApp, made: Made) ![]const u8 {
    const dir = if (std.mem.startsWith(u8, out_dir, "./")) out_dir[2..] else out_dir;
    var o: std.ArrayList(u8) = .empty;
    try o.print(a, "site: {s}/ ({d} app{s}: ", .{ dir, apps.len, if (apps.len == 1) "" else "s" });
    for (apps, 0..) |x, k| try o.print(a, "{s}{s}", .{ if (k == 0) "" else if (k + 1 == apps.len) " and " else ", ", x.base });
    try o.appendSlice(a, ")\n");
    try hostLines(a, &o, dir, hosts_dir, made);
    return o.items;
}

/// What is inside the parentheses of the line of a site.
fn contents(a: Allocator, o: *std.ArrayList(u8), made: Made) !void {
    if (made.exported) {
        try o.print(a, "{d} page{s} rendered, ", .{ made.pages, if (made.pages == 1) "" else "s" });
    } else try o.appendSlice(a, "index.html, ");
    if (!made.exported and made.pages > 0) try o.print(a, "{d} static page{s}, ", .{ made.pages, if (made.pages == 1) "" else "s" });
    try o.appendSlice(a, if (made.exported and made.empty_404) "404.html is the empty page" else "404.html");
    if (made.sitemap) try o.appendSlice(a, ", sitemap.xml");
    if (made.rewrites.len > 0) {
        try o.appendSlice(a, "; 200 rewrites for ");
        for (made.rewrites, 0..) |r, k| try o.print(a, "{s}{s}", .{ if (k == 0) "" else ", ", r });
    }
}

/// The pages that are not rendered, the host configs written, the files to merge and what a host cannot do.
fn hostLines(a: Allocator, o: *std.ArrayList(u8), dir: []const u8, hosts_dir: []const u8, made: Made) !void {
    const most = 12;
    for (made.unrendered[0..@min(most, made.unrendered.len)]) |u| try o.print(a, "not rendered: {s}\n", .{u});
    if (made.unrendered.len > most) try o.print(a, "not rendered: {d} more\n", .{made.unrendered.len - most});
    try o.appendSlice(a, "hosts: ");
    for (made.host_files, 0..) |f, k| try o.print(a, "{s}{s}/{s}", .{ if (k == 0) "" else ", ", dir, f });
    try o.appendSlice(a, "\nmerge: ");
    const hd = if (std.mem.startsWith(u8, hosts_dir, "./")) hosts_dir[2..] else hosts_dir;
    try o.print(a, "{s}/{{", .{hd});
    for (made.hosts, 0..) |f, k| try o.print(a, "{s}{s}", .{ if (k == 0) "" else ",", f.path });
    try o.appendSlice(a, "} (see RECIPES \"Deploy a site\")\n");
    for (made.notes) |n| try o.print(a, "note: {s}\n", .{n});
}

// ---- a project of many apps (web-tooling 3.4) ----

/// One app of a project, built: its path in `apps`, its base, and its site.
pub const ProjectApp = struct { path: []const u8, base: []const u8, made: Made };

pub const Project = struct {
    /// The project directory (that of its `Build.roc`), and the path of its site from there.
    dir: []const u8,
    site_path: []const u8,
    apps: []const ProjectApp,
};

/// The 404 page of a project with no app at `/` and no `www/404.html`.
const plain_404 =
    \\<!DOCTYPE html>
    \\<html lang="en">
    \\<head>
    \\<meta charset="utf-8">
    \\<meta name="viewport" content="width=device-width, initial-scale=1">
    \\<title>Not found</title>
    \\</head>
    \\<body><h1>Not found</h1><p>No page has this address.</p></body>
    \\</html>
    \\
;

/// The site of a project: the files of each app under its base, the project's `www/` at the root, and
/// one set of host configs for all (hosts.zig `makeMany`; the project's `www/hosts/` rules first).
/// Two files at one path are WEB CLASH. `.errors > 0` writes nothing.
pub fn mergeProject(a: Allocator, io: Io, in: Project) !Made {
    var m: Maker = try .of(a, io, .{ .app_dir = in.dir, .name = "", .wasm = "", .platform = .{ .runtime = "" } }, .site);
    var template: ?[]const u8 = null;
    var www: std.ArrayList(File) = .empty;
    const www_dir = try std.fs.path.join(a, &.{ in.dir, "www" });
    try walkWww(&m, www_dir, "", &template, &www);
    // At the root of a project `www/index.html` is a page like any: no app has it as its shell.
    if (template) |t| try www.append(a, .{ .path = "index.html", .data = t });

    var owners: std.StringHashMapUnmanaged([]const u8) = .empty;
    var inputs: std.ArrayList(hostsm.Input) = .empty;
    var has_root = false;
    for (in.apps) |app| {
        const root = std.mem.eql(u8, app.base, "/");
        if (root) has_root = true;
        for (app.made.files) |f| {
            // The root of the site has the merged host configs; the `.htaccess` of another app stays
            // in the directory of its base, where Apache reads it.
            if (isHostName(f.path) and (root or !std.mem.eql(u8, f.path, ".htaccess"))) continue;
            if (std.mem.eql(u8, f.path, ".nojekyll")) continue;
            const path = if (root) f.path else try bundlem.cat(a, &.{ app.base[1..], "/", f.path });
            try putOwned(&m, &owners, path, f.data, try std.fmt.allocPrint(a, "the app `{s}`", .{app.path}));
        }
        try inputs.append(a, app.made.host_input);
    }
    const own_404 = for (www.items) |f| {
        if (std.mem.eql(u8, f.path, "404.html")) break true;
    } else false;
    if (!has_root and !own_404) try putOwned(&m, &owners, "404.html", plain_404, "boink");
    const hosts_made = try hostsm.makeMany(a, inputs.items, m.app_hosts, in.site_path);
    if (hosts_made.azure_error) |why| try m.fail(try std.fs.path.join(a, &.{ www_dir, "hosts", "staticwebapp.config.json" }), "WEB HOSTS", "{s}: boink merges the routes of the apps into it.", .{why});
    for (hosts_made.site) |f| try putOwned(&m, &owners, f.path, f.data, "boink");
    for (www.items) |f| try putOwned(&m, &owners, f.path, f.data, try std.fmt.allocPrint(a, "`{s}`", .{try std.fs.path.join(a, &.{ www_dir, f.path })}));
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
        .hosts = project,
        .rewrites = hosts_made.rewrites,
        .notes = hosts_made.notes,
        .host_files = host_files.items,
    };
}

/// `path` of the site of a project, written by `owner`; WEB CLASH when another wrote it.
fn putOwned(m: *Maker, owners: *std.StringHashMapUnmanaged([]const u8), path: []const u8, data: []const u8, owner: []const u8) !void {
    if (owners.get(path)) |first| {
        try m.fail(path, "WEB CLASH", "{s} and {s} both write `{s}` in the site of the project. Give the apps bases that do not cross a page, or rename the file.", .{ first, owner, path });
        return;
    }
    try owners.put(m.a, path, owner);
    try m.names.put(m.a, path, {});
    try m.files.append(m.a, .{ .path = path, .data = data });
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
/// files jsstrip.zig strips. Null with the reason.
pub fn loadPlatform(a: Allocator, io: Io, env: *const std.process.Environ.Map, app_dir: []const u8, app_src: []const u8) !union(enum) { ok: Platform, fail: []const u8 } {
    const spec = stagem.platformString(app_src) orelse return .{ .fail = "the app names no platform" };
    var www: []const u8 = undefined;
    var repo = false;
    if (stagem.isUrl(spec)) {
        const hash = stagem.urlHash(spec) orelse return .{ .fail = "the platform URL has no content hash" };
        const dir = try stagem.cacheDir(a, env, hash) orelse return .{ .fail = stagem.no_cache_dir };
        www = try std.fs.path.join(a, &.{ dir, "www" });
    } else {
        const cwd = try std.process.currentPathAlloc(io, a);
        const file = try std.fs.path.resolveAlloc(a, &.{ cwd, app_dir, spec });
        www = try std.fs.path.join(a, &.{ std.fs.path.dirname(file) orelse ".", "www" });
        repo = true;
    }
    const runtime_path = try std.fs.path.join(a, &.{ www, "runtime.js" });
    const runtime = try readJs(a, io, www, "runtime.js", repo) orelse
        return .{ .fail = try std.fmt.allocPrint(a, "the platform has no {s}", .{runtime_path}) };
    var ads: std.ArrayList(Addon) = .empty;
    for (addon_names) |name| {
        const file = try std.fmt.allocPrint(a, "{s}.js", .{name});
        const text = try readJs(a, io, www, file, repo) orelse continue;
        var parts: std.ArrayList(File) = .empty;
        var missing: ?[]const u8 = null;
        for (addon_parts) |part| {
            if (!std.mem.startsWith(u8, part, name) or part[name.len] != '.') continue;
            const is_script = std.mem.endsWith(u8, part, ".js");
            const data = (if (is_script) try readJs(a, io, www, part, repo) else Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ www, part }), a, .limited(16 << 20)) catch null) orelse {
                // A release has the parts that its scripts ask for.
                if (repo and missing == null) missing = try std.fs.path.join(a, &.{ www, part });
                continue;
            };
            try parts.append(a, .{ .path = part[name.len + 1 ..], .data = data });
        }
        try ads.append(a, .{ .name = name, .text = text, .parts = parts.items, .missing = missing });
    }
    // A boink that is older than the files leaves a new add-on out of the site, and the page then fails.
    for (0..ads.items.len + 1) |k| if (newAddon(if (k == 0) runtime else ads.items[k - 1].text)) |name|
        return .{ .fail = try std.fmt.allocPrint(a, "this boink is older than the web files in {s}: it does not know their add-on {s}.js. Build boink again (`zig build boink`), or use the boink of that release", .{ www, name }) };
    return .{ .ok = .{ .runtime = runtime, .addons = ads.items, .notices = try loadNotices(a, io, std.fs.path.dirname(www).?, repo) } };
}

/// The files of `licenses/` from the folder `dir` of the platform's main.roc.
fn loadNotices(a: Allocator, io: Io, dir: []const u8, repo: bool) ![]const Notice {
    const cwd = Io.Dir.cwd();
    const file = try noticesm.ofPlatform(a, io, dir) orelse return &.{};
    var out: std.ArrayList(Notice) = .empty;
    try out.append(a, .{ .name = noticesm.own, .text = try cwd.readFileAlloc(io, file, a, .limited(16 << 20)) });
    for (part_notices) |n| {
        const path = try std.fs.path.join(a, &.{ dir, if (repo) n.in_repo else n.bundled });
        try out.append(a, .{ .name = n.name, .text = try cwd.readFileAlloc(io, path, a, .limited(16 << 20)), .part = n.part });
    }
    return out.items;
}

/// The first add-on that the script `text` asks for (`addon('NAME')`) and `addon_names` lacks.
fn newAddon(text: []const u8) ?[]const u8 {
    const ask = "addon('";
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, text, at, ask)) |k| {
        at = k + ask.len;
        const name = text[at .. std.mem.indexOfScalarPos(u8, text, at, '\'') orelse return null];
        for (addon_names) |known| {
            if (std.mem.eql(u8, known, name)) break;
        } else return name;
    }
    return null;
}

test "newAddon: a script that asks for an add-on this boink does not know" {
    try std.testing.expectEqual(@as(?[]const u8, null), newAddon("await addon('router'); env.addon('pictures')"));
    try std.testing.expectEqualStrings("later", newAddon("await addon('router'); (await env.addon('later')).x('y')").?);
    try std.testing.expectEqual(@as(?[]const u8, null), newAddon("const addon = (name) => addons[name]; addon('"));
}

/// `www/<file>`; in this repository (`repo`) without its comments (jsstrip.zig; the release
/// bundle's file has none). A file that cannot be stripped stays as it is, with a warning.
fn readJs(a: Allocator, io: Io, www: []const u8, file: []const u8, repo: bool) !?[]const u8 {
    const path = try std.fs.path.join(a, &.{ www, file });
    const text = Io.Dir.cwd().readFileAlloc(io, path, a, .limited(16 << 20)) catch return null;
    if (!repo) return text;
    var why: []const u8 = "";
    return @import("jsstrip.zig").strip(a, text, &why) catch |e| switch (e) {
        error.Strip => {
            const note = try std.fmt.allocPrint(a, "boink: {s}: the comments stay: {s}\n", .{ path, why });
            Io.File.stderr().writeStreamingAll(io, note) catch {};
            return text;
        },
        error.OutOfMemory => return e,
    };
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

test "isIcon: the names that make puts for an app with no icon" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var in = testIn(&.{}, .{});
    in.dev = true;
    const s = try make(arena.allocator(), std.testing.io, in);
    var n: usize = 0;
    for (s.files) |f| n += @intFromBool(isIcon(f.path));
    try std.testing.expectEqual(icon_names.len, n);
}

test "ownIcon: a link with rel icon, or a favicon file, is the app's own" {
    const none = [_]File{.{ .path = "style.css", .data = "" }};
    const ico = [_]File{.{ .path = "favicon.ico", .data = "" }};
    try std.testing.expect(!ownIcon(null, &none));
    try std.testing.expect(ownIcon(null, &ico));
    try std.testing.expect(!ownIcon("<head><link rel=\"stylesheet\" href=\"icon.css\"></head>", &none));
    try std.testing.expect(!ownIcon("<head><link rel=\"apple-touch-icon\" href=\"a.png\"></head>", &none));
    try std.testing.expect(ownIcon("<head><LINK href=\"a.ico\" rel=\"shortcut icon\"></head>", &none));
    try std.testing.expect(ownIcon("<head><link rel='icon' href='a.svg'></head>", &none));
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
    var m: Maker = try .of(a, std.testing.io, testIn(null, .{}), .site);
    const tags = try tagsOf(a, "", "runtime.x.js", "app.y.wasm", "_boink/boot.js", null, "");
    const ok = (try spliceTemplate(&m, "www/index.html", "<html><head><title>T</title></head><body><div id=\"app\"></div></body></html>", "", tags)).?;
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
        try std.testing.expect(try spliceTemplate(&m, "www/index.html", bad, "", tags) == null);
    }
    try std.testing.expectEqual(@as(u32, 4), m.errors);
    try std.testing.expect(std.mem.indexOf(u8, m.out.items, "── ● WEB SHELL ── www/index.html") != null);
}

test "single: the wasm is a data block, the module has no export, the CSP is the SHA-256 of the module" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var in = testIn(&.{"/about"}, .{ .shape = .single, .path = "out/app.html", .base = "/docs" });
    in.platform = .{
        .runtime = "export async function mount(o) {\n  return o;\n}\n",
        .addons = &.{.{ .name = "router", .text = "export const leave = 1;\nexport function router() {}\n" }},
    };
    const s = try makeSingle(a, std.testing.io, in);
    try std.testing.expectEqual(@as(u32, 0), s.errors);
    try std.testing.expectEqualStrings("out/app.html", s.files[0].path);
    const html = s.files[0].data;
    try std.testing.expect(std.mem.indexOf(u8, html, "<script type=\"application/octet-stream\" id=\"boink-wasm\">d2FzbS1ieXRlcw==</script>") != null);
    try std.testing.expect(std.mem.indexOf(u8, html, "export") == null);
    try std.testing.expect(std.mem.indexOf(u8, html, "async function mount(o) {") != null);
    try std.testing.expect(std.mem.indexOf(u8, html, "return { leave, router };") != null);
    try std.testing.expect(std.mem.indexOf(u8, html, "location.pathname.slice(5) || '/'") != null);
    try std.testing.expect(std.mem.indexOf(u8, html, "storagePrefix: 'app:',") != null);
    const open = "<script type=\"module\">";
    const from = std.mem.indexOf(u8, html, open).? + open.len;
    const module = html[from..std.mem.indexOfPos(u8, html, from, "</script>").?];
    var sum: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(module, &sum, .{});
    var b: [44]u8 = undefined;
    const want = try std.fmt.allocPrint(a, "script-src 'sha256-{s}' 'wasm-unsafe-eval'", .{std.base64.standard.Encoder.encode(&b, &sum)});
    try std.testing.expect(std.mem.indexOf(u8, html, want) != null);
}

test "site and single: the add-on jobs and its policy only when the wasm holds the mark of Worker.submit!" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var in = testIn(null, .{});
    in.platform = .{ .runtime = "export async function mount(o) {\n  return o;\n}\n", .addons = &.{.{ .name = "jobs", .text = "export function jobs() {}\n" }} };
    var single = in;
    single.web = .{ .shape = .single, .path = "app.html" };
    const plain = try make(a, std.testing.io, in);
    const plain1 = try makeSingle(a, std.testing.io, single);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, plain.files), "_boink/jobs.") == null);
    try std.testing.expect(std.mem.indexOf(u8, fileOf(plain.files, "index.html"), "worker-src") == null);
    try std.testing.expect(std.mem.indexOf(u8, plain1.files[0].data, "jobs: lazy(") == null);
    try std.testing.expect(std.mem.indexOf(u8, plain1.files[0].data, "worker-src") == null);
    in.wasm = "wasm boink:core.Worker.submit! bytes";
    single.wasm = in.wasm;
    const used = try make(a, std.testing.io, in);
    const used1 = try makeSingle(a, std.testing.io, single);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, used.files), "_boink/jobs.") != null);
    try std.testing.expect(std.mem.indexOf(u8, fileOf(used.files, "index.html"), "worker-src blob:;") != null);
    try std.testing.expect(std.mem.indexOf(u8, used1.files[0].data, "jobs: lazy(") != null);
    try std.testing.expect(std.mem.indexOf(u8, used1.files[0].data, "worker-src blob:;") != null);
}

test "site and single: the add-on gpu only when the wasm holds the mark of GpuDevice.open!" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var in = testIn(null, .{});
    in.platform = .{
        .runtime = "export async function mount(o) {\n  return o;\n}\n",
        .addons = &.{ .{ .name = "router", .text = "export function router() {}\n" }, .{ .name = "gpu", .text = "export function gpu() {}\n" } },
    };
    // No mark: no gpu file, no gpu in the boot or in the single file.
    const plain = try make(a, std.testing.io, in);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, plain.files), "_boink/gpu.") == null);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, plain.files), "_boink/router.") != null);
    try std.testing.expect(std.mem.indexOf(u8, fileOf(plain.files, "_boink/boot.js"), "gpu:") == null);
    var single = in;
    single.web = .{ .shape = .single, .path = "app.html" };
    const plain1 = try makeSingle(a, std.testing.io, single);
    try std.testing.expectEqual(@as(u32, 0), plain1.errors);
    try std.testing.expect(std.mem.indexOf(u8, plain1.files[0].data, "gpu: lazy(") == null);
    // The mark: the gpu file, its import in the boot, its function in the single file.
    in.wasm = "wasm boink:core.GpuDevice.open! bytes";
    const used = try make(a, std.testing.io, in);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, used.files), "_boink/gpu.") != null);
    try std.testing.expect(std.mem.indexOf(u8, fileOf(used.files, "_boink/boot.js"), "gpu: () => import('./gpu.") != null);
    single.wasm = in.wasm;
    const used1 = try makeSingle(a, std.testing.io, single);
    try std.testing.expect(std.mem.indexOf(u8, used1.files[0].data, "gpu: lazy(") != null);
}

test "site: the add-on render only when the wasm holds the mark of core Render" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var in = testIn(null, .{});
    in.platform = .{
        .runtime = "export async function mount(o) {\n  return o;\n}\n",
        .addons = &.{ .{ .name = "game", .text = "export function game() {}\n" }, .{ .name = "render", .text = "export function game() {}\n" } },
    };
    // A compute game: game.js and no render.js.
    in.wasm = "wasm boink:core.Frame.loop boink:core.GpuDevice.open! bytes";
    const compute = try make(a, std.testing.io, in);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, compute.files), "_boink/game.") != null);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, compute.files), "_boink/render.") == null);
    in.wasm = "wasm boink:core.GpuDevice.open! boink:core.Render bytes";
    const drawn = try make(a, std.testing.io, in);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, drawn.files), "_boink/render.") != null);
    try std.testing.expect(std.mem.indexOf(u8, fileOf(drawn.files, "_boink/boot.js"), "render: () => import('./render.") != null);
}

test "site: the add-on controls only when the wasm holds the mark of core Controls" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var in = testIn(null, .{});
    in.platform = .{
        .runtime = "export async function mount(o) {\n  return o;\n}\n",
        .addons = &.{ .{ .name = "game", .text = "export function game() {}\n" }, .{ .name = "controls", .text = "export function controls() {}\n" } },
    };
    // A game that reads no fact: game.js and no controls.js.
    in.wasm = "wasm boink:core.Frame.loop bytes";
    const plain = try make(a, std.testing.io, in);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, plain.files), "_boink/game.") != null);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, plain.files), "_boink/controls.") == null);
    in.wasm = "wasm boink:core.Frame.loop boink:core.Controls";
    const read = try make(a, std.testing.io, in);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, read.files), "_boink/controls.") != null);
    try std.testing.expect(std.mem.indexOf(u8, fileOf(read.files, "_boink/boot.js"), "controls: () => import('./controls.") != null);
}

test "site: the add-on region only when the wasm holds the mark of core Region" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var in = testIn(null, .{});
    in.wasm = "wasm bytes";
    in.platform = .{
        .runtime = "export async function mount(o) {\n  return o;\n}\n",
        .addons = &.{.{ .name = "region", .text = "export function region() {}\n" }},
    };
    const without = try make(a, std.testing.io, in);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, without.files), "_boink/region.") == null);
    in.wasm = "wasm boink:core.Region bytes";
    const with = try make(a, std.testing.io, in);
    try std.testing.expect(std.mem.indexOf(u8, fileOf(with.files, "_boink/boot.js"), "region: () => import('./region.") != null);
}

test "site: the page of a game loads the files of its first load beside the wasm" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var in = testIn(null, .{});
    in.app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    in.platform = .{
        .runtime = "export async function mount(o) {\n  return o;\n}\n",
        .addons = &.{
            .{ .name = "gpu", .text = "export function gpu() {}\n" },
            .{ .name = "game", .text = "export function game() {}\n" },
            .{ .name = "assets", .text = "export function assets() {}\n" },
            .{ .name = "packs", .text = "export function unpack() {}\n", .parts = &.{.{ .path = "decode.wasm", .data = "unpack" }} },
            .{ .name = "blocks", .text = "export function writeBlocks() {}\n" },
            .{ .name = "saves", .text = "export function saves() {}\n" },
        },
    };
    in.wasm = "boink:core.Frame.loop boink:core.Asset.open! boink:core.Saves";
    // The files that the page names, with no hash.
    const seen = struct {
        fn of(al: Allocator, made: Made) ![]const u8 {
            var out: std.ArrayList(u8) = .empty;
            var lines = std.mem.splitScalar(u8, fileOf(made.files, "index.html"), '\n');
            while (lines.next()) |line| if (std.mem.indexOf(u8, line, "preload\"")) |_| {
                const at = std.mem.indexOf(u8, line, "href=\"").? + 6;
                const path = line[at..std.mem.indexOfScalarPos(u8, line, at, '"').?];
                _ = fileOf(made.files, path);
                const name = std.fs.path.basename(path);
                const is_fetch = std.mem.indexOf(u8, line, "as=\"fetch\"") != null;
                try out.print(al, "{s}{s} ", .{ name[0..std.mem.indexOfScalar(u8, name, '.').?], if (is_fetch) "+" else "" });
            };
            return out.items;
        }
    }.of;
    try std.testing.expectEqualStrings("runtime app+ gpu game assets ", try seen(a, try make(a, io, in)));
    try tmp.dir.createDirPath(io, "assets");
    try tmp.dir.writeFile(io, .{ .sub_path = pack_index, .data = "index" });
    try std.testing.expectEqualStrings("runtime app+ gpu game assets packs packs+ blocks packs+ ", try seen(a, try make(a, io, in)));
    // An app that opens the GPU on some page, and one with routes, load them when they need them.
    in.wasm = "boink:core.GpuDevice.open! boink:core.Asset.open!";
    try std.testing.expectEqualStrings("runtime app+ ", try seen(a, try make(a, io, in)));
    in.wasm = "boink:core.Frame.loop boink:core.Asset.open!";
    in.statics = &.{"/about"};
    try std.testing.expectEqualStrings("runtime app+ ", try seen(a, try make(a, io, in)));
}

test "site: the add-ons of assets, text, audio, devices and saves, their files and the policy" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var in = testIn(null, .{});
    in.platform = .{
        .runtime = "export async function mount(o) {\n  return o;\n}\n",
        .addons = &.{
            .{ .name = "devices", .text = "export function devices() {}\n" },
            .{ .name = "assets", .text = "export function assets() {\n  return import.meta.url;\n}\n" },
            .{ .name = "pictures", .text = "export function pixels() {}\n" },
            .{ .name = "packs", .text = "export function unpack() {}\n", .parts = &.{.{ .path = "decode.wasm", .data = "unpack" }} },
            .{ .name = "blocks", .text = "export function writeBlocks() {}\n" },
            .{ .name = "text", .text = "export function text() {}\n" },
            .{ .name = "audio", .text = "export function audio() {}\n", .parts = &.{.{ .path = "mixer.wasm", .data = "mix" }} },
            .{ .name = "saves", .text = "export function saves() {}\n" },
            .{ .name = "tape", .text = "(() => {})();\n" },
            .{ .name = "jobs", .text = "export function jobs() {}\n" },
        },
    };
    const Case = struct { wasm: []const u8, addons: []const u8, workers: []const u8 = "" };
    for ([_]Case{
        .{ .wasm = "none", .addons = "" },
        .{ .wasm = "boink:core.Controls", .addons = "" },
        .{ .wasm = "boink:core.Controls+devices", .addons = "devices " },
        .{ .wasm = "boink:core.Facts", .addons = "devices " },
        .{ .wasm = "boink:core.Asset.open!", .addons = "assets pictures packs blocks ", .workers = "worker-src 'self';" },
        .{ .wasm = "boink:core.TextRaster", .addons = "assets pictures text " },
        .{ .wasm = "boink:core.Saves", .addons = "saves " },
        .{ .wasm = "boink:core.Tape.take!", .addons = "tape " },
        .{ .wasm = "boink:core.Audio.open!", .addons = "audio ", .workers = "worker-src 'self';" },
        .{ .wasm = "boink:core.Audio.open! boink:core.Worker.submit!", .addons = "audio jobs ", .workers = "worker-src 'self' blob:;" },
    }) |case| {
        in.wasm = case.wasm;
        const made = try make(a, std.testing.io, in);
        var have: std.ArrayList(u8) = .empty;
        for (in.platform.addons) |ad| {
            const start = try std.fmt.allocPrint(a, "_boink/{s}.", .{ad.name});
            if (std.mem.indexOf(u8, try listOf(a, made.files), start) != null) try have.print(a, "{s} ", .{ad.name});
        }
        try std.testing.expectEqualStrings(case.addons, have.items);
        const page = fileOf(made.files, "index.html");
        // The recorder comes before `mount`, and no other app knows of it.
        const taped = std.mem.eql(u8, case.addons, "tape ");
        const boot = for (made.files) |f| {
            if (std.mem.indexOf(u8, f.data, "mount({") != null) break f.data;
        } else unreachable;
        try std.testing.expectEqual(taped, std.mem.indexOf(u8, boot, "tape") != null);
        if (taped) try std.testing.expect(std.mem.indexOf(u8, boot, "import './tape.").? < std.mem.indexOf(u8, boot, "mount({").?);
        try std.testing.expect(std.mem.indexOf(u8, page, case.workers) != null);
        try std.testing.expectEqual(case.workers.len > 0, std.mem.indexOf(u8, page, "worker-src") != null);
    }
    // The wasm of audio.js has the name of its file, and the hash covers both.
    const first = (try make(a, std.testing.io, in)).files;
    const js = for (first) |f| {
        if (std.mem.startsWith(u8, f.path, "_boink/audio.") and std.mem.endsWith(u8, f.path, ".js")) break f.path;
    } else unreachable;
    try std.testing.expectEqualStrings("mix", fileOf(first, try std.fmt.allocPrint(a, "{s}.mixer.wasm", .{js[0 .. js.len - 3]})));
    var single = in;
    single.web = .{ .shape = .single, .path = "app.html" };
    try std.testing.expect(std.mem.indexOf(u8, (try makeSingle(a, std.testing.io, single)).files[0].data, "worker-src blob:;") != null);
    // An add-on that reads its own URL can go into a single file.
    single.wasm = "boink:core.Asset.open!";
    const one = try makeSingle(a, std.testing.io, single);
    try std.testing.expectEqual(@as(u32, 0), one.errors);
    try std.testing.expect(std.mem.indexOf(u8, one.files[0].data, "return import.meta.url;") != null);
}

test "licenses/: the notices of the platform, and those of a decoder only with the decoder" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var in = testIn(null, .{});
    in.app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    in.platform.addons = &.{.{ .name = "audio", .text = "export function audio() {}\n", .parts = &.{ .{ .path = "decode.wasm", .data = "vorbis" }, .{ .path = "opus.js", .data = "js" }, .{ .path = "opus.wasm", .data = "opus" } } }};
    in.platform.notices = &.{ .{ .name = "boink.md", .text = "own" }, .{ .name = "boink-audio.md", .text = "sounds", .part = "audio.decode.wasm" }, .{ .name = "boink-opus.md", .text = "libopus", .part = "audio.opus.wasm" } };
    try tmp.dir.createDirPath(io, "assets");
    const both = "boink:core.Asset.open! boink:core.Audio.open!";
    for ([_]struct { wasm: []const u8, sound: []const u8, want: []const u8 }{
        .{ .wasm = "plain", .sound = mediam.opus_mark, .want = "boink.md" },
        .{ .wasm = both, .sound = "vorbis", .want = "boink-audio.md boink.md" },
        .{ .wasm = both, .sound = mediam.opus_mark, .want = "boink-audio.md boink-opus.md boink.md" },
    }) |case| {
        try tmp.dir.writeFile(io, .{ .sub_path = "assets/s.pack", .data = case.sound });
        in.wasm = case.wasm;
        const made = try make(a, io, in);
        try std.testing.expectEqual(@as(u32, 0), made.errors);
        var got: std.ArrayList(u8) = .empty;
        for (made.files) |f| if (std.mem.startsWith(u8, f.path, "licenses/")) try got.print(a, "{s}{s}", .{ if (got.items.len == 0) "" else " ", f.path["licenses/".len..] });
        try std.testing.expectEqualStrings(case.want, got.items);
    }
    // `makeSingle` writes no decoder files, so this app of sounds gets no license of them.
    in.web = .{ .shape = .single, .path = "app.html" };
    in.platform.runtime = "export async function mount() {}\n";
    const one = try makeSingle(a, io, in);
    try std.testing.expectEqual(@as(u32, 0), one.errors);
    try std.testing.expectEqual(@as(usize, 2), one.files.len);
    try std.testing.expectEqualStrings("licenses/boink.md", one.files[1].path);
}

test "site: the folder assets/ and the assets of plugins, for an app of core Asset" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var in = testIn(null, .{});
    in.app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const made_dir = try std.fmt.allocPrint(a, ".boink/{s}/assets", .{in.name});
    for ([_][]const u8{ "assets/img", made_dir, "www/assets" }) |d| try tmp.dir.createDirPath(io, d);
    for ([_][]const u8{ "assets/a.ogg", "assets/img/b.png", "assets/.hidden", try std.fmt.allocPrint(a, "{s}/c.pack", .{made_dir}) }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f, .data = f });
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, (try make(a, io, in)).files), "assets/") == null);

    in.wasm = "boink:core.Asset.open!";
    const made = try make(a, io, in);
    try std.testing.expectEqualStrings("assets/a.ogg", fileOf(made.files, "assets/a.ogg"));
    try std.testing.expectEqualStrings("assets/img/b.png", fileOf(made.files, "assets/img/b.png"));
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, made.files), "assets/c.pack\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, made.files), "hidden") == null);

    // The decoder of Opus sounds is there when an asset has one.
    in.platform.addons = &.{.{ .name = "audio", .text = "export function audio() {}\n", .parts = &.{ .{ .path = "mixer.wasm", .data = "mix" }, .{ .path = "opus.js", .data = "js" }, .{ .path = "opus.wasm", .data = "wasm" } } }};
    in.wasm = "boink:core.Asset.open! boink:core.Audio.open!";
    for ([_]struct { []const u8, usize }{ .{ "pack" ++ mediam.opus_mark, 2 }, .{ "pack", 0 } }) |case| {
        try tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(a, "{s}/c.pack", .{made_dir}), .data = case[0] });
        const list = try listOf(a, (try make(a, io, in)).files);
        try std.testing.expectEqual(case[1], std.mem.count(u8, list, ".opus."));
        try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, list, ".mixer.wasm"));
    }

    try tmp.dir.writeFile(io, .{ .sub_path = "www/assets/a.ogg", .data = "other" });
    const clash = try make(a, io, in);
    try std.testing.expectEqual(@as(u32, 1), clash.errors);
    try std.testing.expect(std.mem.indexOf(u8, clash.messages, "WEB CLASH") != null);
}

test "site: js.js and the component files that the wasm uses, and the messages of a platform and a file that cannot" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    for ([_][]const u8{ "Chart.js", "MyChart.js", "Unused.js", "build.js" }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f, .data = "export default () => {};\n" });
    var in = testIn(null, .{ .base = "/s" });
    in.app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    in.platform = .{
        .runtime = "export async function mount(o) {\n  return o;\n}\n",
        .addons = &.{ .{ .name = "router", .text = "export function router() {}\n" }, .{ .name = "js", .text = "export function start() {}\n" } },
    };
    const has = struct {
        fn f(text: []const u8, part: []const u8, want: bool) !void {
            std.testing.expectEqual(want, std.mem.indexOf(u8, text, part) != null) catch |e| {
                std.debug.print("`{s}` in:\n{s}\n", .{ part, text });
                return e;
            };
        }
    }.f;
    const plain = try make(a, io, in);
    try has(try listOf(a, plain.files), "_boink/js.", false);
    try has(fileOf(plain.files, "_boink/boot.js"), "start(", false);

    in.wasm = "wasm boink:js/MyChart.js";
    const one = try make(a, io, in);
    try has(try listOf(a, one.files), "_boink/MyChart.", true);
    for ([_][]const u8{ "_boink/Chart.", "_boink/Unused.", "_boink/build." }) |f| try has(try listOf(a, one.files), f, false);
    const boot = fileOf(one.files, "_boink/boot.js");
    try has(boot, "  addons: { router: () => import('/s/_boink/router.", true);
    try has(boot, "js: ()", false);
    try has(boot, "\n(await import('/s/_boink/js.", true);
    try has(boot, ".js')).start(document.getElementById('app'), {\n  'boink:js/MyChart.js': () => import('/s/_boink/MyChart.", true);

    // The dev server: a name with no hash, whose new text is a new boot.
    in.dev = true;
    const dev1 = fileOf((try make(a, io, in)).files, "_boink/boot.js");
    try has(dev1, "import('/s/_boink/js/MyChart.js?v=", true);
    try tmp.dir.writeFile(io, .{ .sub_path = "MyChart.js", .data = "export default () => 1;\n" });
    const dev2 = try make(a, io, in);
    try std.testing.expect(!std.mem.eql(u8, dev1, fileOf(dev2.files, "_boink/boot.js")));
    try std.testing.expectEqualStrings("export default () => 1;\n", fileOf(dev2.files, "_boink/js/MyChart.js"));
    in.dev = false;

    in.web = .{ .shape = .single, .path = "a.html" };
    const single = fileOf((try makeSingle(a, io, in)).files, "a.html");
    try has(single, "(await addons.js()).start(document.getElementById('app'), {\n  'boink:js/MyChart.js': async () => {\nconst boink_default = () => 1;\n", true);
    try tmp.dir.writeFile(io, .{ .sub_path = "MyChart.js", .data = "const f = 1;\nexport { f as default };\n" });
    try has((try makeSingle(a, io, in)).messages, "`MyChart.js` cannot go into the one file: it has an export list", true);

    // Two files of one name in directories.
    try tmp.dir.createDirPath(io, "lib/ui");
    try tmp.dir.createDirPath(io, "lib/misc");
    for ([_][]const u8{ "lib/ui/Chart.js", "lib/misc/Chart.js", "lib/ui/Unused.js" }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f, .data = try std.fmt.allocPrint(a, "export default () => '{s}';\n", .{f}) });
    in.wasm = "boink:js/lib/ui/Chart.js boink:js/lib/misc/Chart.js";
    const inlined = fileOf((try makeSingle(a, io, in)).files, "a.html");
    for ([_][]const u8{ "ui", "misc" }) |d| try has(inlined, try std.fmt.allocPrint(a, "  'boink:js/lib/{s}/Chart.js': async () => {{\nconst boink_default = () => 'lib/{s}/Chart.js';\n", .{ d, d }), true);
    in.web = .{ .base = "/s" };
    const two = try make(a, io, in);
    const both = fileOf(two.files, "_boink/boot.js");
    for ([_][]const u8{ "ui", "misc" }) |d| try has(both, try std.fmt.allocPrint(a, "  'boink:js/lib/{s}/Chart.js': () => import('/s/_boink/lib-{s}-Chart.", .{ d, d }), true);
    try has(try listOf(a, two.files), "_boink/lib-ui-Chart.", true);
    try has(try listOf(a, two.files), "Unused", false);
    in.dev = true;
    try std.testing.expectEqualStrings("export default () => 'lib/ui/Chart.js';\n", fileOf((try make(a, io, in)).files, "_boink/js/lib-ui-Chart.js"));
    in.dev = false;

    in.platform.addons = in.platform.addons[0..1];
    in.web = .{};
    const old = (try make(a, io, in)).messages;
    try has(old, "The web platform of this app has no js.js", true);
    try has(old, "lib/misc/Chart.js:1:1", true);
}

test "site: ports.js goes into the boot with `ports`; `warn` only in check and dev builds; a missing handler stops the site" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "f! = |ctx| ctx.port_send!(\"theme\", \"x\")\n" });
    var in = testIn(null, .{});
    in.app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    in.platform = .{ .runtime = "export async function mount(o) {\n  return o;\n}\n" };

    const plain = fileOf((try make(a, io, in)).files, "_boink/boot.js");
    for ([_][]const u8{ "ports", "warn" }) |f| try std.testing.expect(std.mem.indexOf(u8, plain, f) == null);

    try tmp.dir.writeFile(io, .{ .sub_path = "ports.js", .data = "export function theme(v) {}\nexport default (app) => {};\n" });
    const release = try make(a, io, in);
    const boot = fileOf(release.files, "_boink/boot.js");
    try std.testing.expect(std.mem.indexOf(u8, boot, "import * as ports from './ports.") != null);
    try std.testing.expect(std.mem.indexOf(u8, boot, "  ports,\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, boot, "warn") == null);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, release.files), "_boink/ports.") != null);

    in.check = true;
    try std.testing.expect(std.mem.indexOf(u8, fileOf((try make(a, io, in)).files, "_boink/boot.js"), "  warn: true,\n") != null);
    in.check = false;
    in.dev = true;
    const dev = try make(a, io, in);
    const dev_boot = fileOf(dev.files, "_boink/boot.js");
    try std.testing.expect(std.mem.indexOf(u8, dev_boot, "import * as ports from './js/ports.js?v=") != null);
    try std.testing.expect(std.mem.indexOf(u8, dev_boot, "  warn: true,\n") != null);
    try std.testing.expect(fileOf(dev.files, "_boink/js/ports.js").len > 0);
    in.dev = false;

    in.web = .{ .shape = .single, .path = "a.html" };
    const single = fileOf((try makeSingle(a, io, in)).files, "a.html");
    try std.testing.expect(std.mem.indexOf(u8, single, "const ports = await (async () => {\nfunction theme(v) {}\nconst boink_default = (app) => {};\n\nreturn { theme, default: boink_default };\n})();\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, single, "  ports,\n") != null);
    in.web = .{};

    try tmp.dir.writeFile(io, .{ .sub_path = "ports.js", .data = "export function other() {}\n" });
    const bad = try make(a, io, in);
    try std.testing.expectEqual(@as(u32, 1), bad.errors);
    try std.testing.expectEqual(@as(usize, 0), bad.files.len);
    try std.testing.expect(std.mem.indexOf(u8, bad.messages, "PORT HANDLER") != null);
}

test "single: an import or an export of another shape is WEB SINGLE; a </script in the text is escaped" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var in = testIn(null, .{ .shape = .single, .path = "app.html" });
    in.platform = .{ .runtime = "import x from './x.js';\nexport async function mount() {}\n" };
    const bad = try makeSingle(a, std.testing.io, in);
    try std.testing.expectEqual(@as(u32, 1), bad.errors);
    in.platform = .{ .runtime = "export async function mount() {}\n", .addons = &.{.{ .name = "router", .text = "const a = 1;\nexport { a };\n" }} };
    try std.testing.expectEqual(@as(u32, 1), (try makeSingle(a, std.testing.io, in)).errors);
    in.platform = .{ .runtime = "export async function mount() { return '</script>'; }\n" };
    const ok = try makeSingle(a, std.testing.io, in);
    try std.testing.expect(std.mem.indexOf(u8, ok.files[0].data, "'<\\/script>'") != null);
    try std.testing.expect(std.mem.indexOf(u8, ok.files[0].data, "flags: '',") != null);
}

test "single: url() and href name files of www/, which become data URLs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const files = [_]File{ .{ .path = "img/a.svg", .data = "<svg/>" }, .{ .path = "favicon.ico", .data = "ico" }, .{ .path = "style.css", .data = "" } };
    var used = [_]bool{ false, false, false };
    const css = try inlineCss(a, "a{background:url('img/a.svg') no-repeat}b{background:url(https://x/y.png)}", "", &files, &used);
    try std.testing.expect(std.mem.indexOf(u8, css, "url(\"data:image/svg+xml;base64,PHN2Zy8+\")") != null);
    try std.testing.expect(std.mem.indexOf(u8, css, "url(https://x/y.png)") != null);
    try std.testing.expect(used[0] and !used[1]);
    const t = try inlineTemplate(a, "<head><link rel=\"icon\" href=\"favicon.ico\">\n<link rel=\"stylesheet\" href=\"style.css\">\n<a href=\"/abs\"></a></head>", &files, &used);
    try std.testing.expect(std.mem.indexOf(u8, t, "<link rel=\"icon\" href=\"data:image/x-icon;base64,aWNv\">") != null);
    try std.testing.expect(std.mem.indexOf(u8, t, "stylesheet") == null);
    try std.testing.expect(std.mem.indexOf(u8, t, "href=\"/abs\"") != null);
    try std.testing.expect(used[1]);
}

test "single: a stylesheet of a subdirectory of www/ becomes a <style> in its place, its url() read from its directory" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const files = [_]File{
        .{ .path = "css/print.css", .data = "a{background:url(../img/a.svg?v=1)}b{background:url(b.png)}c{background:url(#g)}d{content:'</style>'}" },
        .{ .path = "img/a.svg", .data = "<svg/>" },
        .{ .path = "css/b.png", .data = "b" },
        .{ .path = "b.png", .data = "other" },
    };
    var used = [_]bool{ false, false, false, false };
    const t = try inlineTemplate(a, "<head>\n<link rel=\"stylesheet\" href=\"./css/print.css\" media=\"print\">\n<title>x</title></head>", &files, &used);
    try std.testing.expectEqualStrings("<head>\n<style media=\"print\">\na{background:url(\"data:image/svg+xml;base64,PHN2Zy8+\")}b{background:url(\"data:image/png;base64,Yg==\")}c{background:url(#g)}d{content:'<\\/style>'}\n</style>\n<title>x</title></head>", t);
    try std.testing.expectEqualSlices(bool, &.{ true, true, true, false }, &used);
}

test "site write: the manifest removes what boink wrote, never a user's file or a file outside the output (B6)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    try tmp.dir.createDirPath(io, "dist/_boink");
    try tmp.dir.createDirPath(io, ".boink/app");
    for ([_][]const u8{ "dist/old.css", "dist/a..b.js", "dist/mine.txt", "dist/_boink/app.1.wasm", "outside.txt" }) |f|
        try tmp.dir.writeFile(io, .{ .sub_path = f, .data = "x" });
    const manifest = try std.fs.path.join(a, &.{ root, ".boink/app/site-manifest" });
    const lines = try std.fmt.allocPrint(a, "old.css\na..b.js\n_boink/app.1.wasm\n../outside.txt\n_boink/../../outside.txt\n{s}/outside.txt\n", .{root});
    try tmp.dir.writeFile(io, .{ .sub_path = ".boink/app/site-manifest", .data = lines });
    try std.testing.expect(try write(a, io, root, "dist", manifest, &.{.{ .path = "index.html", .data = "i" }}) == null);
    for ([_][]const u8{ "dist/old.css", "dist/a..b.js", "dist/_boink/app.1.wasm", "dist/_boink" }) |f|
        try std.testing.expectError(error.FileNotFound, tmp.dir.statFile(io, f, .{}));
    for ([_][]const u8{ "dist/mine.txt", "outside.txt", "dist/index.html" }) |f| _ = try tmp.dir.statFile(io, f, .{});
}

test "writeChanged: a changed page is written, an equal one is not, a page that is gone goes" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/pages", .{tmp.sub_path});
    const one = [_]File{ .{ .path = "a.html", .data = "a" }, .{ .path = "docs/b.html", .data = "b" }, .{ .path = "x.js", .data = "x" } };
    try writeChanged(a, io, dir, &one, &.{ "a.html", "docs/b.html", "none.html" });
    try std.testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "pages/x.js", .{}));
    try std.testing.expectEqualStrings("b", try tmp.dir.readFileAlloc(io, "pages/docs/b.html", a, .limited(9)));
    const inode = (try tmp.dir.statFile(io, "pages/a.html", .{})).inode;
    const two = [_]File{ .{ .path = "a.html", .data = "a" }, .{ .path = "c.html", .data = "c" } };
    try writeChanged(a, io, dir, &two, &.{ "a.html", "c.html" });
    try std.testing.expectEqual(inode, (try tmp.dir.statFile(io, "pages/a.html", .{})).inode);
    try std.testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "pages/docs", .{}));
    try std.testing.expectEqualStrings("c", try tmp.dir.readFileAlloc(io, "pages/c.html", a, .limited(9)));
}

test "site: the origin of an export: canonical links, sitemap.xml, and the app's own sitemap.xml" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "www");
    try tmp.dir.writeFile(io, .{ .sub_path = "www/index.html", .data = "<head><link rel=\"canonical\" href=\"/shell\"></head><body><div id=\"app\"></div></body>" });
    const pages = [_]exportm.Page{
        .{ .at = .{ .url = "/" }, .path = "", .html = .{ .body = "home" } },
        .{ .at = .{ .url = "/own" }, .path = "own", .html = .{ .head = "<link rel=\"canonical\" href=\"/mine\" data-boink-head>\n", .body = "own" } },
        .{ .at = .{ .url = "/members" }, .path = "members", .moved = "/own" },
    };
    const x: exportm.Exported = .{ .pages = &pages, .lost = .{ .body = "lost" } };
    var in = testIn(&.{ "/own", "/members" }, .{ .base = "/s", .exports = true, .origin = "https://a.b" });
    in.app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    in.exported = &x;
    var s = try make(a, io, in);
    const has = struct {
        fn f(text: []const u8, part: []const u8) !void {
            try std.testing.expect(std.mem.indexOf(u8, text, part) != null);
        }
    }.f;
    try has(fileOf(s.files, "index.html"), "<link rel=\"canonical\" href=\"https://a.b/s/\" data-boink-head>");
    try std.testing.expect(std.mem.indexOf(u8, fileOf(s.files, "index.html"), "/shell") == null);
    try has(fileOf(s.files, "own.html"), "href=\"/mine\"");
    try std.testing.expect(std.mem.indexOf(u8, fileOf(s.files, "own.html"), "https://a.b") == null);
    for ([_][]const u8{ "404.html", "members.html" }) |p| {
        try has(fileOf(s.files, p), "<link data-boink-head rel=\"canonical\" href=\"/shell\">");
        try std.testing.expect(std.mem.indexOf(u8, fileOf(s.files, p), "https://a.b") == null);
    }
    try has(fileOf(s.files, "sitemap.xml"), "<loc>https://a.b/s/</loc></url>\n<url><loc>https://a.b/s/own</loc></url>\n</urlset>");
    try has(try summary(a, "dist", "h", s), "site: dist/ (2 pages rendered, 404.html, sitemap.xml)\n");

    try tmp.dir.writeFile(io, .{ .sub_path = "www/sitemap.xml", .data = "mine" });
    s = try make(a, io, in);
    try std.testing.expectEqual(@as(u32, 0), s.errors);
    try std.testing.expectEqualStrings("mine", fileOf(s.files, "sitemap.xml"));
    const told = try summary(a, "dist", "h", s);
    try has(told, "404.html)\n");
    try has(told, "note: the site has your www/sitemap.xml; boink wrote none\n");

    in.web.origin = "";
    s = try make(a, io, in);
    try std.testing.expect(std.mem.indexOf(u8, fileOf(s.files, "index.html"), "https://") == null);
    try std.testing.expect(std.mem.indexOf(u8, try summary(a, "dist", "h", s), "sitemap") == null);
}

test "site write: another output directory keeps its files and the user's, and the old output is named" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    const manifest = try std.fs.path.join(a, &.{ root, ".boink/app/site-manifest" });
    const site = [_]File{ .{ .path = "index.html", .data = "i" }, .{ .path = "about.html", .data = "a" } };
    const one = [_]File{.{ .path = "app.html", .data = "o" }};
    try std.testing.expect(try write(a, io, root, "dist", manifest, &site) == null);
    // `about.html` of `public/` is the user's: the last build wrote one of that name to `dist/`.
    try tmp.dir.createDirPath(io, "public");
    try tmp.dir.writeFile(io, .{ .sub_path = "public/about.html", .data = "mine" });
    try std.testing.expectEqualStrings("dist/", (try write(a, io, root, "public", manifest, site[0..1])).?);
    for ([_][]const u8{ "public/about.html", "dist/about.html" }) |f| _ = try tmp.dir.statFile(io, f, .{});
    // `Web.single`: another name in the same directory, then a site elsewhere.
    _ = try write(a, io, root, "", manifest, &one);
    try std.testing.expect(try write(a, io, root, "./", manifest, &.{.{ .path = "b.html", .data = "o" }}) == null);
    try std.testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "app.html", .{}));
    try std.testing.expectEqualStrings("b.html", (try write(a, io, root, "dist", manifest, &site)).?);
    // Only once: the next build knows only its own files.
    try std.testing.expect(try write(a, io, root, "dist/", manifest, &site) == null);
    // The note names the page, and not the directory of the app.
    _ = try write(a, io, root, "", manifest, &.{ .{ .path = "c.html", .data = "o" }, .{ .path = "licenses/boink.md", .data = "l" } });
    try std.testing.expectEqualStrings("c.html", (try write(a, io, root, "dist", manifest, &site)).?);
}

test "css mark: component links go before the first stylesheet of a template, else at the end of the head" {
    const Case = struct { head: []const u8, at: []const u8 };
    for ([_]Case{
        .{ .head = "<head><title>t</title><link rel=\"stylesheet\" href=\"a.css\"></head>", .at = "<link rel=\"stylesheet\"" },
        .{ .head = "<head><link rel=\"icon\" href=\"a.ico\"><STYLE>b{}</STYLE></head>", .at = "<STYLE>" },
        .{ .head = "<head><link rel=\"icon\" href=\"a.ico\"></head>", .at = "</head>" },
        .{ .head = "<head></head><body><style></style></body>", .at = "</head>" },
    }) |c| try std.testing.expectEqualStrings(c.at, c.head[sheetsAt(c.head)..][0..c.at.len]);
}

test "site: effects: the `fx` table and effects.js only with the mark of core Js; not in one file; a check error stops the site" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "Pdf.roc", .data = "import core.Js\nt = Js.call(\"Pdf.text\")\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "Pdf.js", .data = "export function text() {}\n" });
    var in = testIn(null, .{});
    in.app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    in.platform = .{ .runtime = "export async function mount(o) {\n  return o;\n}\n", .addons = &.{.{ .name = "effects", .text = "export function effects() {}\n" }} };

    const plain = try make(a, io, in);
    try std.testing.expectEqual(@as(u32, 0), plain.errors);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, plain.files), "_boink/effects.") == null);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, plain.files), "_boink/fx/") == null);
    try std.testing.expect(std.mem.indexOf(u8, fileOf(plain.files, "_boink/boot.js"), "fx") == null);

    in.wasm = "wasm boink:core.Js\t bytes";
    const used = try make(a, io, in);
    const boot = fileOf(used.files, "_boink/boot.js");
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, used.files), "_boink/fx/Pdf.") != null);
    try std.testing.expect(std.mem.indexOf(u8, boot, "  fx: {\n    'Pdf': new URL('./fx/Pdf.") != null);
    try std.testing.expect(std.mem.indexOf(u8, boot, "effects: () => import('./effects.") != null);
    try std.testing.expectEqual(@as(usize, 1), used.sources.len);

    in.dev = true;
    const dev = try make(a, io, in);
    try std.testing.expectEqualStrings("export function text() {}\n", fileOf(dev.files, "_boink/js/fx-modules/Pdf.js"));
    try std.testing.expect(std.mem.indexOf(u8, fileOf(dev.files, "_boink/boot.js"), "'Pdf': new URL('./js/fx-modules/Pdf.js?v=") != null);
    in.dev = false;

    var single = in;
    single.web = .{ .shape = .single, .path = "app.html" };
    try std.testing.expect(std.mem.indexOf(u8, (try makeSingle(a, io, single)).messages, "JS SINGLE") != null);

    var no_addon = in;
    no_addon.platform.addons = &.{};
    try std.testing.expect(std.mem.indexOf(u8, (try make(a, io, no_addon)).messages, "has no effects.js") != null);

    try tmp.dir.writeFile(io, .{ .sub_path = "Pdf.js", .data = "export function other() {}\n" });
    const bad = try make(a, io, in);
    try std.testing.expectEqual(@as(u32, 1), bad.errors);
    try std.testing.expectEqual(@as(usize, 0), bad.files.len);
    try std.testing.expect(std.mem.indexOf(u8, bad.messages, "JS EFFECT EXPORT") != null);
}

test "project site: each app under its base, one set of host configs at the root, a clash of two apps" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var shop_in = testIn(&.{ "/about", "/admin2" }, .{});
    shop_in.wasm = "shop wasm";
    const shop = try make(a, io, shop_in);
    const admin = try make(a, io, testIn(&.{"/users"}, .{ .base = "/admin" }));
    try std.testing.expectEqual(@as(u32, 0), shop.errors + admin.errors);
    const both = try mergeProject(a, io, .{ .dir = "/nonexistent-boink-project", .site_path = "dist", .apps = &.{
        .{ .path = "shop/app.roc", .base = "/", .made = shop },
        .{ .path = "admin/app.roc", .base = "/admin", .made = admin },
    } });
    try std.testing.expectEqual(@as(u32, 0), both.errors);
    const list = try listOf(a, both.files);
    for ([_][]const u8{ "index.html\n", "about.html\n", "404.html\n", "admin/index.html\n", "admin/users.html\n", "admin/404.html\n", "admin/.htaccess\n", "_headers\n", "staticwebapp.config.json\n", ".htaccess\n", ".nojekyll\n" }) |want| {
        if (std.mem.indexOf(u8, list, want) == null) {
            std.debug.print("no {s} in:\n{s}", .{ want, list });
            return error.TestUnexpectedResult;
        }
    }
    // An app's own host configs are merged, not copied below its base.
    for ([_][]const u8{ "admin/_headers\n", "admin/_redirects\n", "admin/staticwebapp.config.json\n", "admin/.nojekyll\n" }) |gone| try std.testing.expect(std.mem.indexOf(u8, list, gone) == null);
    try std.testing.expectEqualStrings(fileOf(shop.files, "index.html"), fileOf(both.files, "index.html"));
    try std.testing.expectEqualStrings(fileOf(admin.files, "index.html"), fileOf(both.files, "admin/index.html"));
    const hd = fileOf(both.files, "_headers");
    try std.testing.expect(std.mem.indexOf(u8, hd, "/admin/_boink/boot.js\n").? < std.mem.indexOf(u8, hd, "\n/_boink/boot.js\n").?);
    try std.testing.expectEqual(@as(usize, 4), both.hosts.len);
    const text = try projectSummary(a, "./dist", ".boink/project/hosts", &.{ .{ .path = "shop/app.roc", .base = "/", .made = shop }, .{ .path = "admin/app.roc", .base = "/admin", .made = admin } }, both);
    try std.testing.expect(std.mem.startsWith(u8, text, "site: dist/ (2 apps: / and /admin)\nhosts: dist/_headers, "));
    try std.testing.expectEqualStrings("app: admin/app.roc at /admin (index.html, 1 static page, 404.html)\n", try appLine(a, "admin/app.roc", "/admin", admin));

    // No app at `/`: boink's 404 page.
    const alone = try mergeProject(a, io, .{ .dir = "/nonexistent-boink-project", .site_path = "dist", .apps = &.{.{ .path = "admin/app.roc", .base = "/admin", .made = admin }} });
    try std.testing.expect(std.mem.indexOf(u8, fileOf(alone.files, "404.html"), "<title>Not found</title>") != null);

    // The static route `/admin` of the app at `/` and the app at `/admin` both write `admin/index.html`.
    const clash_in = testIn(&.{"/admin"}, .{});
    const clash = try mergeProject(a, io, .{ .dir = "/nonexistent-boink-project", .site_path = "dist", .apps = &.{
        .{ .path = "shop/app.roc", .base = "/", .made = try make(a, io, clash_in) },
        .{ .path = "admin/app.roc", .base = "/admin", .made = admin },
    } });
    try std.testing.expectEqual(@as(u32, 1), clash.errors);
    try std.testing.expect(std.mem.indexOf(u8, clash.messages, "WEB CLASH") != null);
    try std.testing.expect(std.mem.indexOf(u8, clash.messages, "the app `shop/app.roc` and the app `admin/app.roc` both write `admin/index.html`") != null);
}

test "site: the add-on paste only when the wasm holds the mark of Files.pasted" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var in = testIn(null, .{});
    in.wasm = "wasm bytes";
    in.platform = .{
        .runtime = "export async function mount(o) {\n  return o;\n}\n",
        .addons = &.{.{ .name = "paste", .text = "export function paste() {}\n" }},
    };
    const without = try make(a, std.testing.io, in);
    try std.testing.expect(std.mem.indexOf(u8, try listOf(a, without.files), "_boink/paste.") == null);
    in.wasm = "wasm boink:core.Files.pasted.mark bytes";
    const with = try make(a, std.testing.io, in);
    try std.testing.expect(std.mem.indexOf(u8, fileOf(with.files, "_boink/boot.js"), "paste: () => import('./paste.") != null);
}
