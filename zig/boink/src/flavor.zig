//! Platform flavors of the web platform (docs/BUILD_FLAVORS.md): a flavor file is the
//! platform's main.roc with the edits of a set of axes. Each axis edit is defined once here;
//! `Text` holds the text it finds. `table` maps (platform, axes) to the file name. Every
//! platform takes `main : App(Model)` (FL1) and reads its optional fields `ops` and `keep`
//! itself, so none has an `ops` or a `keep` flavor; the Blitz, macOS, Android and iOS
//! platforms have no flavors (`appPlatform` knows them for boink's checks: the dev build, the
//! macOS app without template ops). The DVUI platform is not named here: boink has no rule for it.
//! The web keeps three, for what a platform file cannot switch on: the host (targets/), the
//! law package and the export list.
//!
//!   boink flavor --platform=web --axes=release [-o out.roc] main.roc
//!   boink flavor --pick --platform=web --axes=release      prints the file name
//!   boink flavor --list --platform=web                     prints "file axes" rows
//!
//! | Axis    | Edit                                                                      |
//! |---------|---------------------------------------------------------------------------|
//! | dev     | the dev host (targets/dev/) and the `dev_specs` export                    |
//! | release | release law, no debug, stat and keep exports, no keep functions, and no   |
//! |         | static render of a template app (`main.?ops` is `Ok`)                     |
//! | nosets  | the release host without the read and write sets, and the view lowered at |
//! |         | run time also for a template app (test only, scripts/boink-ops-diff.sh)   |
//! | export  | none: export.roc is written by hand, a native platform (static export)    |
//!
//! Only std here: build.zig imports this file.

const std = @import("std");
const stage = @import("stage.zig");

pub const Platform = enum { web, blitz, macos, android, ios };

pub const Axes = struct {
    dev: bool = false,
    release: bool = false,
    nosets: bool = false,
    @"export": bool = false,

    pub fn eql(x: Axes, y: Axes) bool {
        return std.meta.eql(x, y);
    }

    /// From "release,nosets" (any order; "" is no axis).
    pub fn parse(text: []const u8) !Axes {
        var x: Axes = .{};
        var it = std.mem.tokenizeAny(u8, text, ", ");
        outer: while (it.next()) |w| {
            inline for (comptime std.meta.fieldNames(Axes)) |name| {
                if (std.mem.eql(u8, w, name)) {
                    @field(x, name) = true;
                    continue :outer;
                }
            }
            return error.UnknownAxis;
        }
        return x;
    }

    /// "release nosets": the axes in field order, space separated.
    pub fn format(x: Axes, w: *std.Io.Writer) std.Io.Writer.Error!void {
        var first = true;
        inline for (comptime std.meta.fieldNames(Axes)) |name| {
            if (@field(x, name)) {
                if (!first) try w.writeByte(' ');
                try w.writeAll(name);
                first = false;
            }
        }
    }
};

pub const Row = struct { platform: Platform, axes: Axes, file: []const u8 };

/// Every valid flavor. The empty axes are main.roc itself (the check platform); release
/// excludes dev, and export stands alone. The Blitz, macOS, Android and iOS platforms have none but
/// main.roc (`appPlatform`).
pub const table = [_]Row{
    .{ .platform = .web, .axes = .{}, .file = "main.roc" },
    .{ .platform = .web, .axes = .{ .release = true }, .file = "release.roc" },
    .{ .platform = .web, .axes = .{ .release = true, .nosets = true }, .file = "nosets-release.roc" },
    .{ .platform = .web, .axes = .{ .dev = true }, .file = "dev.roc" },
    .{ .platform = .web, .axes = .{ .@"export" = true }, .file = "export.roc" },
};

/// The flavor file name of (platform, axes), or null when the platform has no such flavor.
pub fn pick(p: Platform, x: Axes) ?[]const u8 {
    for (table) |r| if (r.platform == p and r.axes.eql(x)) return r.file;
    return null;
}

/// The row of the flavor file `file` (a base name) of platform `p`.
pub fn rowOf(p: Platform, file: []const u8) ?Row {
    for (table) |r| if (r.platform == p and std.mem.eql(u8, r.file, file)) return r;
    return null;
}

/// The flavor that an app header names: its `platform "..."` path ends in
/// `platforms/web/<file>` with a file of `table`, or `platforms/<p>/main.roc` of the Blitz,
/// macOS, Android or iOS platform (no axes; the macOS SDK's `<SDK>/platforms/macos/main.roc`
/// too), or the release URL of one of these bundles (stage.zig `urlPlatform`; the web
/// bundle's stages are `check/` and `dev/`). Null: another platform (DVUI, a package or an
/// unknown URL, a test platform).
pub fn appPlatform(src: []const u8) ?Row {
    const path = stage.platformString(src) orelse return null;
    if (stage.isUrl(path)) return switch (stage.urlPlatform(path) orelse return null) {
        .web => .{ .platform = .web, .axes = .{}, .file = "main.roc" },
        .blitz => .{ .platform = .blitz, .axes = .{}, .file = "main.roc" },
        .macos => .{ .platform = .macos, .axes = .{}, .file = "main.roc" },
        .android => .{ .platform = .android, .axes = .{}, .file = "main.roc" },
        .ios => .{ .platform = .ios, .axes = .{}, .file = "main.roc" },
        .dvui => null,
    };
    const file = std.fs.path.basenamePosix(path);
    const dir = std.fs.path.dirnamePosix(path) orelse return null;
    const top = std.fs.path.dirnamePosix(dir) orelse return null;
    if (!std.mem.eql(u8, std.fs.path.basenamePosix(top), "platforms")) return null;
    const p = std.meta.stringToEnum(Platform, std.fs.path.basenamePosix(dir)) orelse return null;
    if (p != .web) return if (std.mem.eql(u8, file, "main.roc")) .{ .platform = p, .axes = .{}, .file = "main.roc" } else null;
    return rowOf(p, file);
}

/// The text of the web main.roc that an edit finds.
const Text = struct {
    /// dev: the export that `dev_specs` goes before.
    dev_export: []const u8,
    /// release: the debug, stat and keep exports.
    debug_exports: []const u8,
    /// release: the provides of the keep functions.
    keep_provides: []const u8,
    /// release: the first and the last line of the keep functions.
    keep_first: []const u8,
    keep_last: []const u8,
    /// release: the static render and the page render of the check platform.
    render: []const u8,
    page: []const u8,
    /// nosets: the view of the check platform, `ops` when the app gives it.
    view: []const u8,
    /// nosets: the view lowered at run time, also for a template app.
    lowered: []const u8,
};

const web_text: Text = .{
    .dev_export = "\"start\", ",
    .debug_exports = "\"debug_on\", \"debug_report\", \"heap_live\", \"live_templates\", \"stat_compiles\", \"stat_probes\", \"stat_allocs\", \"stat_alloc_bytes\", \"stat_all\", \"stat_list\", \"stat_keys\", \"keep_save\", \"keep_put\", \"keep_status\", \"keep_text\", \"render_page\", \"anchor_places\", ",
    .keep_provides = "\t\t\"roc_keep_load\": keep_load_for_host,\n\t\t\"roc_keep_save\": keep_save_for_host,\n\t\t\"roc_keep_text\": keep_text_for_host,\n",
    .keep_first = "keep_save_for_host : ",
    .keep_last = "keep_text_for_host = |b| Str.inspect(Box.unbox(b))\n",
    .render = "render_for_host = |b| Law.render(main.view, Box.unbox(b))\n",
    .page = "page_for_host = |b| Law.page(main.view, Box.unbox(b))\n",
    .view = "view_for_host = |{}|\n\tmatch main.?ops {\n\t\tOk(ops) => ops(ctx_for, |block, part| settle_for!(block, Template.settled_await(part, ctx_for, settle_for!, Law.settle_roots)))\n\t\tErr(MissingField) => Template.lower_await(main.view, ctx_for, settle_for!, Law.settle_roots)\n\t}\n",
    .lowered = "view_for_host = |{}| Template.lower_await(main.view, ctx_for, settle_for!, Law.settle_roots)\n",
};

const Edit = union(enum) {
    /// `old` occurs once and becomes `new`.
    swap: struct { old: []const u8, new: []const u8 },
    /// The lines `first` to `last` (each once) go, with the comment lines above `first`
    /// and the blank line above them.
    cut: struct { first: []const u8, last: []const u8 },
};

const Step = struct { axis: []const u8, edit: Edit };

/// The release form of the render line `line` (`name = |b| call\n`): "" for a template app
/// (`main.?ops` is `Ok`), so a template app's `view` is not built in a release wasm.
fn noTemplateRender(a: std.mem.Allocator, line: []const u8) ![]const u8 {
    const sep = " = |b| ";
    const eq = std.mem.indexOf(u8, line, sep).?;
    const call = line[eq + sep.len .. line.len - 1];
    return std.fmt.allocPrint(a, "{s} = |b|\n\tmatch main.?ops {{\n\t\tOk(_) => \"\"\n\t\tErr(MissingField) => {s}\n\t}}\n", .{ line[0..eq], call });
}

/// The edits of `x` on the web platform, in order. Each axis edit is written once here.
fn steps(a: std.mem.Allocator, x: Axes) ![]Step {
    const t = web_text;
    var s: std.ArrayList(Step) = .empty;
    // The host directory: one edit, its value from the axes.
    const dir: []const u8 = if (x.nosets) "nosets-release/" else if (x.dev) "dev/" else if (x.release) "release/" else "";
    if (dir.len > 0) try s.append(a, .{ .axis = "targets", .edit = .{ .swap = .{ .old = "inputs_dir: \"targets/\"", .new = try std.fmt.allocPrint(a, "inputs_dir: \"targets/{s}\"", .{dir}) } } });
    if (x.dev) try s.append(a, .{ .axis = "dev", .edit = .{ .swap = .{ .old = t.dev_export, .new = try std.mem.concat(a, u8, &.{ "\"dev_specs\", ", t.dev_export }) } } });
    if (x.release) {
        try s.append(a, .{ .axis = "release", .edit = .{ .swap = .{ .old = "law: \"./law/check/main.roc\"", .new = "law: \"./law/release/main.roc\"" } } });
        try s.append(a, .{ .axis = "release", .edit = .{ .swap = .{ .old = t.debug_exports, .new = "" } } });
        try s.append(a, .{ .axis = "release", .edit = .{ .swap = .{ .old = t.keep_provides, .new = "" } } });
        try s.append(a, .{ .axis = "release", .edit = .{ .cut = .{ .first = t.keep_first, .last = t.keep_last } } });
        try s.append(a, .{ .axis = "release", .edit = .{ .swap = .{ .old = t.render, .new = try noTemplateRender(a, t.render) } } });
        try s.append(a, .{ .axis = "release", .edit = .{ .swap = .{ .old = t.page, .new = try noTemplateRender(a, t.page) } } });
    }
    // The baseline of scripts/boink-ops-diff.sh: a template app's view lowered at run time.
    if (x.nosets) try s.append(a, .{ .axis = "nosets", .edit = .{ .swap = .{ .old = t.view, .new = t.lowered } } });
    return s.toOwnedSlice(a);
}

/// Why `make` failed: the axis and the text it did not find once.
pub const Fail = struct { axis: []const u8 = "", text: []const u8 = "", count: usize = 0 };

/// The one place of `needle` in `hay`, else error.Anchor with `fail` set.
fn once(hay: []const u8, needle: []const u8, axis: []const u8, fail: *Fail) !usize {
    const n = std.mem.count(u8, hay, needle);
    if (n != 1) {
        fail.* = .{ .axis = axis, .text = needle, .count = n };
        return error.Anchor;
    }
    return std.mem.indexOf(u8, hay, needle).?;
}

fn apply(a: std.mem.Allocator, src: []const u8, st: Step, fail: *Fail) ![]const u8 {
    switch (st.edit) {
        .swap => |e| {
            const i = try once(src, e.old, st.axis, fail);
            return std.mem.concat(a, u8, &.{ src[0..i], e.new, src[i + e.old.len ..] });
        },
        .cut => |e| {
            var i = try once(src, e.first, st.axis, fail);
            const j = try once(src, e.last, st.axis, fail) + e.last.len;
            // The comment lines above, then one blank line.
            while (i > 0) {
                const prev = std.mem.lastIndexOfScalar(u8, src[0 .. i - 1], '\n');
                const start = if (prev) |q| q + 1 else 0;
                if (!std.mem.startsWith(u8, src[start..i], "#")) break;
                i = start;
            }
            if (i < 2 or src[i - 1] != '\n' or src[i - 2] != '\n') {
                fail.* = .{ .axis = st.axis, .text = "a blank line above the cut block" };
                return error.Anchor;
            }
            i -= 1;
            return std.mem.concat(a, u8, &.{ src[0..i], src[j..] });
        },
    }
}

/// The flavor (platform `p`, axes `x`) of main.roc text `src`, with a one-line header
/// that names `from` and the axes. error.NoSuchFlavor: not in `table`, or export.roc, which is
/// no edit of main.roc; error.Anchor:
/// main.roc changed (see `fail`).
pub fn make(a: std.mem.Allocator, p: Platform, src: []const u8, from: []const u8, x: Axes, fail: *Fail) ![]u8 {
    if (pick(p, x) == null or x.eql(.{}) or x.@"export") return error.NoSuchFlavor;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const ta = arena.allocator();
    var out: []const u8 = src;
    for (try steps(ta, x)) |st| out = try apply(ta, out, st, fail);
    // `fail.text` is an anchor, and every anchor is static, so it outlives the arena.
    return std.fmt.allocPrint(a, "# Generated by boink flavor from {s} (axes: {f}). Do not edit.\n{s}", .{ from, x, out });
}

const usage =
    \\usage: boink flavor --platform=web --axes=release [-o out.roc] main.roc
    \\       boink flavor --pick --platform=web --axes=release
    \\       boink flavor --list --platform=web
    \\axes: dev release nosets (export: --pick only)
    \\
;

fn say(io: std.Io, comptime f: []const u8, args: anytype) void {
    var buf: [4096]u8 = undefined;
    const text = std.fmt.bufPrint(&buf, f, args) catch f;
    std.Io.File.stderr().writeStreamingAll(io, text) catch {};
}

/// `boink flavor`.
pub fn main(a: std.mem.Allocator, io: std.Io, args: []const [:0]const u8) !u8 {
    var platform: ?Platform = null;
    var axes: Axes = .{};
    var mode: enum { make, pick, list } = .make;
    var out_path: ?[]const u8 = null;
    var in_path: ?[]const u8 = null;
    var k: usize = 0;
    while (k < args.len) : (k += 1) {
        const arg: []const u8 = args[k];
        if (std.mem.startsWith(u8, arg, "--platform=")) {
            platform = std.meta.stringToEnum(Platform, arg["--platform=".len..]) orelse {
                say(io, "boink flavor: unknown platform {s}\n{s}", .{ arg, usage });
                return 2;
            };
        } else if (std.mem.startsWith(u8, arg, "--axes=")) {
            axes = Axes.parse(arg["--axes=".len..]) catch {
                say(io, "boink flavor: unknown axis in {s}\n{s}", .{ arg, usage });
                return 2;
            };
        } else if (std.mem.eql(u8, arg, "--pick")) {
            mode = .pick;
        } else if (std.mem.eql(u8, arg, "--list")) {
            mode = .list;
        } else if (std.mem.eql(u8, arg, "-o") and k + 1 < args.len) {
            k += 1;
            out_path = args[k];
        } else if (in_path == null and !std.mem.startsWith(u8, arg, "-")) {
            in_path = arg;
        } else {
            say(io, "boink flavor: unknown argument {s}\n{s}", .{ arg, usage });
            return 2;
        }
    }
    const p = platform orelse {
        say(io, "boink flavor: give --platform\n{s}", .{usage});
        return 2;
    };
    const stdout = std.Io.File.stdout();
    switch (mode) {
        .list => {
            var o: std.ArrayList(u8) = .empty;
            for (table) |r| if (r.platform == p) try o.print(a, "{s} {f}\n", .{ r.file, r.axes });
            try stdout.writeStreamingAll(io, o.items);
            return 0;
        },
        .pick => {
            const name = pick(p, axes) orelse {
                say(io, "boink flavor: the {s} platform has no flavor with the axes {f}\n", .{ @tagName(p), axes });
                return 1;
            };
            try stdout.writeStreamingAll(io, try std.mem.concat(a, u8, &.{ name, "\n" }));
            return 0;
        },
        .make => {},
    }
    const path = in_path orelse {
        say(io, "boink flavor: give main.roc\n{s}", .{usage});
        return 2;
    };
    if (axes.eql(.{})) {
        say(io, "boink flavor: no axes: the plain flavor is main.roc itself\n", .{});
        return 2;
    }
    const cwd = std.Io.Dir.cwd();
    const src = cwd.readFileAlloc(io, path, a, .limited(16 << 20)) catch |e| {
        say(io, "boink flavor: cannot read {s}: {s}\n", .{ path, @errorName(e) });
        return 1;
    };
    var fail: Fail = .{};
    const text = make(a, p, src, std.fs.path.basename(path), axes, &fail) catch |e| switch (e) {
        error.NoSuchFlavor => {
            say(io, "boink flavor: the {s} platform has no flavor with the axes {f}\n", .{ @tagName(p), axes });
            return 1;
        },
        error.Anchor => {
            const line = fail.text[0 .. std.mem.indexOfScalar(u8, fail.text, '\n') orelse fail.text.len];
            say(io, "boink flavor: {s} changed: the {s} edit (zig/boink/src/flavor.zig) finds {d} times, not once: {s}\n", .{ path, fail.axis, fail.count, line });
            return 1;
        },
        else => return e,
    };
    const dest = out_path orelse {
        try stdout.writeStreamingAll(io, text);
        return 0;
    };
    try writeOut(a, io, dest, text);
    return 0;
}

/// `text` into `dest` only when it changes (mtimes and roc's cache stay), through a unique
/// temporary name and a rename, so two builds that write the same flavor never read half a file.
pub fn writeOut(a: std.mem.Allocator, io: std.Io, dest: []const u8, text: []const u8) !void {
    const cwd = std.Io.Dir.cwd();
    if (cwd.readFileAlloc(io, dest, a, .limited(16 << 20))) |old| {
        if (std.mem.eql(u8, old, text)) return;
    } else |_| {}
    var rnd: [8]u8 = undefined;
    io.random(&rnd);
    const tmp = try std.fmt.allocPrint(a, "{s}.{x}.tmp", .{ dest, std.mem.readInt(u64, &rnd, .little) });
    try cwd.writeFile(io, .{ .sub_path = tmp, .data = text });
    cwd.rename(tmp, cwd, dest, io) catch |e| {
        cwd.deleteFile(io, tmp) catch {};
        return e;
    };
}

/// A cut-down web main.roc with every anchor of `web_text`.
const test_main = "platform \"\"\n" ++
    "\tprovides {\n" ++
    "\t\t\"roc_init\": init_for_host!,\n" ++
    web_text.keep_provides ++
    "\t}\n" ++
    "\tpackages {\n" ++
    "\t\tlaw: \"./law/check/main.roc\",\n" ++
    "\t}\n" ++
    "\ttargets: {\n" ++
    "\t\tinputs_dir: \"targets/\",\n" ++
    "\t\twasm32: { exports: [" ++ web_text.debug_exports ++ "\"start\", \"dispatch\"] },\n" ++
    "\t}\n" ++
    "\n" ++
    web_text.view ++
    "\n" ++
    web_text.render ++
    "\n" ++
    web_text.page ++
    "\n" ++
    "# The keep functions.\n" ++
    "keep_save_for_host : Box(Model) -> Try(Str, Str)\n" ++
    "keep_save_for_host = |b|\n" ++
    "\tmatch main.?keep {\n" ++
    "\t\tOk(keep) => (keep.save)(Box.unbox(b))\n" ++
    "\t\tErr(MissingField) => Err(\"no keep\")\n" ++
    "\t}\n" ++
    "\n" ++
    "keep_load_for_host : Str, Box(Model) -> Try(Box(Model), Str)\n" ++
    "keep_load_for_host = |text, b|\n" ++
    "\tmatch main.?keep {\n" ++
    "\t\tOk(keep) => (keep.load)(text, Box.unbox(b)).map_ok(|m| Box.box(m))\n" ++
    "\t\tErr(MissingField) => Err(\"no keep\")\n" ++
    "\t}\n" ++
    "\n" ++
    "keep_text_for_host : Box(Model) -> Str\n" ++
    web_text.keep_last ++
    "\n" ++
    "apply = 1\n";

test "pick: the table and the invalid points" {
    // Five web rows (FL1 F4, and export.roc): `ops` and `keep` are fields of `main`, not axes.
    try std.testing.expectEqual(@as(usize, 5), table.len);
    try std.testing.expectEqualStrings("export.roc", pick(.web, try Axes.parse("export")).?);
    try std.testing.expect(pick(.web, .{ .@"export" = true, .release = true }) == null);
    try std.testing.expectEqualStrings("dev.roc", pick(.web, .{ .dev = true }).?);
    try std.testing.expectEqualStrings("nosets-release.roc", pick(.web, try Axes.parse("release,nosets")).?);
    try std.testing.expect(pick(.web, .{ .release = true, .dev = true }) == null);
    try std.testing.expectError(error.UnknownAxis, Axes.parse("ops"));
    try std.testing.expectError(error.UnknownAxis, Axes.parse("keep"));
    try std.testing.expectError(error.UnknownAxis, Axes.parse("gates"));
    // The Blitz platform has no flavors (one main.roc, `main : App(Model)`).
    try std.testing.expect(pick(.blitz, try Axes.parse("dev")) == null);
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"../platforms/blitz/ops.roc\" }") == null);
    // The platform line of an app header.
    const web = appPlatform("app [Model, main] {\n\tpf: platform \"../../platforms/web/release.roc\",\n}\n").?;
    try std.testing.expect(web.platform == .web and web.axes.eql(.{ .release = true }));
    // The removed flavors are no platform.
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"../platforms/web/release-ops.roc\" }") == null);
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"../platforms/web/ops-keep.roc\" }") == null);
    const desk = appPlatform("app [Model] { pf: platform \"../platforms/blitz/main.roc\" }").?;
    try std.testing.expect(desk.platform == .blitz and desk.axes.eql(.{}));
    // The macOS platform (FL1 F5: boink's check of an app without `ops`), in the tree or an SDK.
    const mac = appPlatform("app [Model, main] {\n\tpf: platform \"../../../platforms/macos/main.roc\",\n}\n").?;
    try std.testing.expect(mac.platform == .macos and mac.axes.eql(.{}));
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"/opt/boink-macos-0.0.2/platforms/macos/main.roc\" }").?.platform == .macos);
    try std.testing.expect(pick(.macos, .{}) == null and pick(.macos, .{ .dev = true }) == null);
    for ([_]Platform{ .android, .ios }) |p| {
        const name = @tagName(p);
        var buf: [128]u8 = undefined;
        const path = try std.fmt.bufPrint(&buf, "app [Model] {{ pf: platform \"../../platforms/{s}/main.roc\" }}", .{name});
        try std.testing.expect(appPlatform(path).?.platform == p);
        const url = try std.fmt.bufPrint(&buf, "app [Model] {{ pf: platform \"https://x/roc-boink-{s}-H.tar.zst\" }}", .{name});
        try std.testing.expect(appPlatform(url).?.platform == p);
        try std.testing.expect(pick(p, .{}) == null);
    }
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"../platforms/android/ops.roc\" }") == null);
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"../platforms/dvui/main.roc\" }") == null);
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"https://x/y.tar.zst\" }") == null);
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"https://x/roc-boink-blitz-H.tar.zst\" }").?.platform == .blitz);
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"https://x/roc-boink-macos-H.tar.zst\" }").?.platform == .macos);
    const wu = appPlatform("app [Model] { pf: platform \"https://x/roc-boink-web-H.tar.zst\" }").?;
    try std.testing.expect(wu.platform == .web and std.mem.eql(u8, wu.file, "main.roc"));
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"https://x/roc-boink-dvui-platform-H.tar.zst\" }") == null);
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"https://x/roc-boink-core-H.tar.zst\" }") == null);
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"../tests/pf/main.roc\" }") == null);
    // One row per (platform, axes).
    for (table, 0..) |r, i| for (table[i + 1 ..]) |q| try std.testing.expect(!(r.platform == q.platform and r.axes.eql(q.axes)));
}

test "make: release reads no keep and renders no template app" {
    const a = std.testing.allocator;
    var fail: Fail = .{};
    const out = try make(a, .web, test_main, "main.roc", .{ .release = true }, &fail);
    defer a.free(out);
    try std.testing.expect(std.mem.indexOf(u8, out, "keep") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, "law/release/main.roc") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "inputs_dir: \"targets/release/\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "\"debug_on\"") == null);
    // The check-only anchor_places export is in the check and dev builds, not in the release wasm.
    try std.testing.expect(std.mem.indexOf(u8, out, "anchor_places") == null);
    try std.testing.expect(std.mem.indexOf(u8, web_text.debug_exports, "\"anchor_places\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "render_for_host = |b|\n\tmatch main.?ops {\n\t\tOk(_) => \"\"\n\t\tErr(MissingField) => Law.render(main.view, Box.unbox(b))\n\t}\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "page_for_host = |b|\n\tmatch main.?ops {\n\t\tOk(_) => \"\"\n\t\tErr(MissingField) => Law.page(main.view, Box.unbox(b))\n\t}\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, web_text.view) != null);
    const nosets = try make(a, .web, test_main, "main.roc", .{ .release = true, .nosets = true }, &fail);
    defer a.free(nosets);
    try std.testing.expect(std.mem.indexOf(u8, nosets, web_text.lowered) != null and std.mem.indexOf(u8, nosets, "targets/nosets-release/") != null);
    // The keep functions go with their comment and one blank line.
    try std.testing.expect(std.mem.endsWith(u8, out, "\t}\n\napply = 1\n"));
    const dev = try make(a, .web, test_main, "main.roc", .{ .dev = true }, &fail);
    defer a.free(dev);
    try std.testing.expect(std.mem.indexOf(u8, dev, "\"dev_specs\", \"start\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, dev, "\"anchor_places\", ") != null);
    try std.testing.expect(std.mem.indexOf(u8, dev, "inputs_dir: \"targets/dev/\"") != null);
    // The dev host runs the render law: the check render stays.
    try std.testing.expect(std.mem.indexOf(u8, dev, web_text.render) != null);
}

test "make: the Blitz platform has no flavors" {
    const a = std.testing.allocator;
    var fail: Fail = .{};
    try std.testing.expectError(error.NoSuchFlavor, make(a, .blitz, test_main, "main.roc", .{ .release = true }, &fail));
    try std.testing.expectError(error.NoSuchFlavor, make(a, .blitz, test_main, "main.roc", .{ .dev = true }, &fail));
    // export.roc is written by hand.
    try std.testing.expectError(error.NoSuchFlavor, make(a, .web, test_main, "main.roc", .{ .@"export" = true }, &fail));
}

test "make: a missing anchor names the axis" {
    const a = std.testing.allocator;
    var fail: Fail = .{};
    try std.testing.expectError(error.Anchor, make(a, .web, "platform \"\"\n", "main.roc", .{ .dev = true }, &fail));
    try std.testing.expectEqualStrings("targets", fail.axis);
    try std.testing.expectEqual(@as(usize, 0), fail.count);
}
