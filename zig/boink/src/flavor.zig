//! Platform flavors (docs/BUILD_FLAVORS.md): a flavor file is the platform's main.roc with
//! the edits of a set of axes. Each axis edit is defined once here; `Text` holds the
//! per-platform text it finds. `table` maps (platform, axes) to the file name.
//!
//!   boink flavor --platform=web|desktop --axes=ops,keep [-o out.roc] main.roc
//!   boink flavor --pick --platform=web|desktop --axes=ops,keep     prints the file name
//!   boink flavor --list --platform=web|desktop                     prints "file axes" rows
//!
//! | Axis    | Edit                                                                      |
//! |---------|---------------------------------------------------------------------------|
//! | ops     | requires `ops`; `view_for_host` calls it in place of `Template.lower*`    |
//! | gates   | provides `roc_drop_diff` and its stub (web)                               |
//! | keep    | requires `keep`; the two keep stubs call it                               |
//! | dev     | the dev host (targets/dev/); web: the `dev_specs` export                  |
//! | release | release law, no debug, stat and keep exports, no keep stubs (web)         |
//! | nosets  | the release host without the read and write sets (web, test only)         |
//!
//! Only std here: build.zig imports this file.

const std = @import("std");

pub const Platform = enum { web, desktop };

pub const Axes = struct {
    ops: bool = false,
    gates: bool = false,
    keep: bool = false,
    dev: bool = false,
    release: bool = false,
    nosets: bool = false,

    pub fn eql(x: Axes, y: Axes) bool {
        return std.meta.eql(x, y);
    }

    /// From "ops,keep" (any order; "" is no axis).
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

    /// "ops keep dev": the axes in field order, space separated.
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

/// Every valid flavor. The empty axes are main.roc itself. Web: gates excludes ops (a
/// template app has no gates flavor); dev needs ops; release excludes keep and dev.
/// Desktop: no gates and no release axis (one host links every app).
pub const table = [_]Row{
    .{ .platform = .web, .axes = .{}, .file = "main.roc" },
    .{ .platform = .web, .axes = .{ .gates = true }, .file = "gates.roc" },
    .{ .platform = .web, .axes = .{ .release = true }, .file = "release.roc" },
    .{ .platform = .web, .axes = .{ .gates = true, .release = true }, .file = "gates-release.roc" },
    .{ .platform = .web, .axes = .{ .release = true, .nosets = true }, .file = "nosets-release.roc" },
    .{ .platform = .web, .axes = .{ .ops = true }, .file = "ops.roc" },
    .{ .platform = .web, .axes = .{ .ops = true, .release = true }, .file = "release-ops.roc" },
    .{ .platform = .web, .axes = .{ .keep = true }, .file = "keep.roc" },
    .{ .platform = .web, .axes = .{ .gates = true, .keep = true }, .file = "gates-keep.roc" },
    .{ .platform = .web, .axes = .{ .ops = true, .keep = true }, .file = "ops-keep.roc" },
    .{ .platform = .web, .axes = .{ .ops = true, .dev = true }, .file = "dev.roc" },
    .{ .platform = .web, .axes = .{ .ops = true, .keep = true, .dev = true }, .file = "dev-keep.roc" },
    .{ .platform = .desktop, .axes = .{}, .file = "main.roc" },
    .{ .platform = .desktop, .axes = .{ .ops = true }, .file = "ops.roc" },
    .{ .platform = .desktop, .axes = .{ .keep = true }, .file = "keep.roc" },
    .{ .platform = .desktop, .axes = .{ .ops = true, .keep = true }, .file = "ops_keep.roc" },
    .{ .platform = .desktop, .axes = .{ .ops = true, .dev = true }, .file = "ops_dev.roc" },
    .{ .platform = .desktop, .axes = .{ .ops = true, .keep = true, .dev = true }, .file = "ops_keep_dev.roc" },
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
/// `platforms/web/<file>` or `platforms/desktop/<file>` with a file of `table`.
/// Null: another platform (a URL, a test platform).
pub fn appPlatform(src: []const u8) ?Row {
    const key = "platform \"";
    const at = std.mem.indexOf(u8, src, key) orelse return null;
    const start = at + key.len;
    const end = std.mem.indexOfScalarPos(u8, src, start, '"') orelse return null;
    const path = src[start..end];
    const file = std.fs.path.basenamePosix(path);
    const dir = std.fs.path.dirnamePosix(path) orelse return null;
    const top = std.fs.path.dirnamePosix(dir) orelse return null;
    if (!std.mem.eql(u8, std.fs.path.basenamePosix(top), "platforms")) return null;
    const p = std.meta.stringToEnum(Platform, std.fs.path.basenamePosix(dir)) orelse return null;
    return rowOf(p, file);
}

/// The text of main.roc that an edit finds, per platform. Null: the platform has no such text.
const Text = struct {
    /// keep: the `requires` line that `keep` follows; null puts `keep` last.
    keep_after: ?[]const u8,
    /// ops: the view of the plain flavor.
    lower: []const u8,
    /// dev: the export that `dev_specs` goes before.
    dev_export: ?[]const u8,
    /// release: the debug, stat and keep exports.
    debug_exports: ?[]const u8,
};

const web_text: Text = .{
    .keep_after = "\t\t[Model : model] for init! : Str, Ctx(Model) => Model,\n",
    .lower = "view_for_host = |{}| Template.lower(view, ctx_for)\n",
    .dev_export = "\"start\", ",
    .debug_exports = "\"debug_on\", \"debug_report\", \"heap_live\", \"live_templates\", \"stat_compiles\", \"stat_probes\", \"stat_allocs\", \"stat_alloc_bytes\", \"stat_all\", \"stat_keys\", \"keep_save\", \"keep_put\", \"keep_status\", ",
};

const desktop_text: Text = .{
    .keep_after = null,
    .lower = "view_for_host = |{}| Template.lower_checked(view, ctx_for)\n",
    .dev_export = null,
    .debug_exports = null,
};

fn textOf(p: Platform) Text {
    return switch (p) {
        .web => web_text,
        .desktop => desktop_text,
    };
}

const Edit = union(enum) {
    /// `old` occurs once and becomes `new`.
    swap: struct { old: []const u8, new: []const u8 },
    /// A new entry of `requires { ... }`: after the line `after` (with a comma), or last.
    require: struct { entry: []const u8, after: ?[]const u8 },
    /// The lines `first` to `last` (each once) go, with the comment lines above `first`
    /// and the blank line above them.
    cut: struct { first: []const u8, last: []const u8 },
};

const Step = struct { axis: []const u8, edit: Edit };

const keep_save_stub = "keep_save_for_host = |_| Err(\"no keep\")\n";
const keep_load_stub = "keep_load_for_host = |_, _| Err(\"no keep\")\n";

/// The edits of `x` on platform `p`, in order. Each axis edit is written once here.
fn steps(a: std.mem.Allocator, p: Platform, x: Axes) ![]Step {
    const t = textOf(p);
    var s: std.ArrayList(Step) = .empty;
    // The host directory: one edit, its value from the axes.
    const dir: []const u8 = if (x.nosets) "nosets-release/" else if (x.dev) "dev/" else if (x.gates and x.release) "gates-release/" else if (x.gates) "gates/" else if (x.release) "release/" else "";
    if (dir.len > 0) try s.append(a, .{ .axis = "targets", .edit = .{ .swap = .{ .old = "inputs_dir: \"targets/\"", .new = try std.fmt.allocPrint(a, "inputs_dir: \"targets/{s}\"", .{dir}) } } });
    if (x.ops) {
        try s.append(a, .{ .axis = "ops", .edit = .{ .require = .{ .entry = "ops : (U32 -> Ctx(Model)) -> Template(Model)", .after = null } } });
        try s.append(a, .{ .axis = "ops", .edit = .{ .swap = .{ .old = t.lower, .new = "view_for_host = |{}| ops(ctx_for)\n" } } });
    }
    if (x.keep) {
        try s.append(a, .{ .axis = "keep", .edit = .{ .require = .{ .entry = "keep : Ctx.Keep(Model)", .after = t.keep_after } } });
        try s.append(a, .{ .axis = "keep", .edit = .{ .swap = .{ .old = keep_save_stub, .new = "keep_save_for_host = |b| (keep.save)(Box.unbox(b))\n" } } });
        try s.append(a, .{ .axis = "keep", .edit = .{ .swap = .{ .old = keep_load_stub, .new = "keep_load_for_host = |text, b| (keep.load)(text, Box.unbox(b)).map_ok(|m| Box.box(m))\n" } } });
    }
    if (x.dev) if (t.dev_export) |e| {
        try s.append(a, .{ .axis = "dev", .edit = .{ .swap = .{ .old = e, .new = try std.mem.concat(a, u8, &.{ "\"dev_specs\", ", e }) } } });
    };
    if (x.gates) {
        try s.append(a, .{ .axis = "gates", .edit = .{ .swap = .{ .old = "\t\t\"roc_drop_hole\": drop_hole_for_host,\n", .new = "\t\t\"roc_drop_diff\": drop_diff_for_host,\n\t\t\"roc_drop_hole\": drop_hole_for_host,\n" } } });
        try s.append(a, .{ .axis = "gates", .edit = .{ .swap = .{ .old = "# drop_diff_for_host (gates flavor)\n", .new = "drop_diff_for_host : Box((Template.Pair(Model) -> List(Bool))) -> {}\ndrop_diff_for_host = |_| {}\n" } } });
    }
    if (x.release) {
        try s.append(a, .{ .axis = "release", .edit = .{ .swap = .{ .old = "law: \"./law/check/main.roc\"", .new = "law: \"./law/release/main.roc\"" } } });
        try s.append(a, .{ .axis = "release", .edit = .{ .swap = .{ .old = t.debug_exports orelse return error.NoSuchFlavor, .new = "" } } });
        try s.append(a, .{ .axis = "release", .edit = .{ .swap = .{ .old = "\t\t\"roc_keep_load\": keep_load_for_host,\n\t\t\"roc_keep_save\": keep_save_for_host,\n", .new = "" } } });
        try s.append(a, .{ .axis = "release", .edit = .{ .cut = .{ .first = "keep_save_for_host : ", .last = keep_load_stub } } });
    }
    if (x.ops and x.release) {
        // No static render in a release build, so the app's `view` is not built.
        try s.append(a, .{ .axis = "ops release", .edit = .{ .swap = .{ .old = "render_for_host = |b| Law.render(view, Box.unbox(b))\n", .new = "render_for_host = |_b| \"\"\n" } } });
    }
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
        .require => |e| {
            if (e.after) |line| {
                const i = try once(src, line, st.axis, fail) + line.len;
                return std.mem.concat(a, u8, &.{ src[0..i], "\t\t", e.entry, ",\n", src[i..] });
            }
            const head = "\trequires {\n";
            const r = try once(src, head, st.axis, fail);
            const i = std.mem.indexOfPos(u8, src, r, "\n\t}") orelse {
                fail.* = .{ .axis = st.axis, .text = "\n\t}" };
                return error.Anchor;
            };
            return std.mem.concat(a, u8, &.{ src[0..i], ",\n\t\t", e.entry, src[i..] });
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
/// that names `from` and the axes. error.NoSuchFlavor: not in `table`; error.Anchor:
/// main.roc changed (see `fail`).
pub fn make(a: std.mem.Allocator, p: Platform, src: []const u8, from: []const u8, x: Axes, fail: *Fail) ![]u8 {
    if (pick(p, x) == null or x.eql(.{})) return error.NoSuchFlavor;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const ta = arena.allocator();
    var out: []const u8 = src;
    for (try steps(ta, p, x)) |st| out = try apply(ta, out, st, fail);
    // `fail.text` is an anchor, and every anchor is static, so it outlives the arena.
    return std.fmt.allocPrint(a, "# Generated by boink flavor from {s} (axes: {f}). Do not edit.\n{s}", .{ from, x, out });
}

const usage =
    \\usage: boink flavor --platform=web|desktop --axes=ops,keep [-o out.roc] main.roc
    \\       boink flavor --pick --platform=web|desktop --axes=ops,keep
    \\       boink flavor --list --platform=web|desktop
    \\axes: ops gates keep dev release nosets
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

const test_main = "platform \"\"\n" ++
    "\trequires {\n" ++
    "\t\t[Model : model] for init! : Str, Ctx(Model) => Model,\n" ++
    "\t\tview : View(Model)\n" ++
    "\t}\n" ++
    "\ttargets: {\n" ++
    "\t\tinputs_dir: \"targets/\",\n" ++
    "\t}\n" ++
    "\n" ++
    "view_for_host = |{}| Template.lower_checked(view, ctx_for)\n" ++
    "\n" ++
    "# The stubs.\n" ++
    "keep_save_for_host : Box(Model) -> Try(Str, Str)\n" ++
    "keep_save_for_host = |_| Err(\"no keep\")\n" ++
    "\n" ++
    "keep_load_for_host : Str, Box(Model) -> Try(Box(Model), Str)\n" ++
    "keep_load_for_host = |_, _| Err(\"no keep\")\n" ++
    "\n";

test "pick: the table and the invalid points" {
    try std.testing.expectEqualStrings("dev-keep.roc", pick(.web, .{ .ops = true, .keep = true, .dev = true }).?);
    try std.testing.expectEqualStrings("ops_keep_dev.roc", pick(.desktop, try Axes.parse("dev,keep,ops")).?);
    try std.testing.expectEqualStrings("nosets-release.roc", pick(.web, try Axes.parse("release,nosets")).?);
    try std.testing.expect(pick(.web, .{ .ops = true, .gates = true }) == null);
    try std.testing.expect(pick(.web, .{ .release = true, .keep = true }) == null);
    try std.testing.expect(pick(.desktop, .{ .gates = true }) == null);
    try std.testing.expectError(error.UnknownAxis, Axes.parse("ops,kep"));
    // The platform line of an app header.
    const web = appPlatform("app [Model] {\n\tpf: platform \"../../platforms/web/gates.roc\",\n}\n").?;
    try std.testing.expect(web.platform == .web and web.axes.eql(.{ .gates = true }));
    const desk = appPlatform("app [Model] { pf: platform \"../platforms/desktop/main.roc\" }").?;
    try std.testing.expect(desk.platform == .desktop and desk.axes.eql(.{}));
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"https://x/y.tar.zst\" }") == null);
    try std.testing.expect(appPlatform("app [Model] { pf: platform \"../tests/pf/main.roc\" }") == null);
    // One row per (platform, axes).
    for (table, 0..) |r, i| for (table[i + 1 ..]) |q| try std.testing.expect(!(r.platform == q.platform and r.axes.eql(q.axes)));
}

test "make: desktop ops, keep and dev in one requires block" {
    const a = std.testing.allocator;
    var fail: Fail = .{};
    const got = try make(a, .desktop, test_main, "main.roc", .{ .ops = true, .keep = true, .dev = true }, &fail);
    defer a.free(got);
    try std.testing.expect(std.mem.startsWith(u8, got, "# Generated by boink flavor from main.roc (axes: ops keep dev). Do not edit.\n"));
    try std.testing.expect(std.mem.indexOf(u8, got, "\t\tview : View(Model),\n\t\tops : (U32 -> Ctx(Model)) -> Template(Model),\n\t\tkeep : Ctx.Keep(Model)\n\t}\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "inputs_dir: \"targets/dev/\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "view_for_host = |{}| ops(ctx_for)\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "Err(\"no keep\")") == null);
}

test "make: a missing anchor names the axis" {
    const a = std.testing.allocator;
    var fail: Fail = .{};
    // The web text has `Template.lower`, not `lower_checked`.
    try std.testing.expectError(error.Anchor, make(a, .web, test_main, "main.roc", .{ .ops = true }, &fail));
    try std.testing.expectEqualStrings("ops", fail.axis);
    try std.testing.expectEqual(@as(usize, 0), fail.count);
    try std.testing.expectError(error.NoSuchFlavor, make(a, .desktop, test_main, "main.roc", .{ .release = true }, &fail));
}
