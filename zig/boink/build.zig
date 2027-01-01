const std = @import("std");

// The one build of boink (BK1). The root build.zig and every script that builds boink use it:
//   zig build              boink into zig-out/bin/boink
//   zig build test         unit tests (scanner, markup, script scan); -Dtest-filter=<text> runs
//                          only the tests whose name holds the text
//   zig build specs-tool   tests/blitz/dev/specs.zig (the markup module) into zig-out/bin/specs-tool
// Options: -Dtarget, -Dcpu, -Doptimize (default ReleaseSafe), -Dstrip, -Dsrc=<dir> (main.zig
// from another copy of src/, for the mutants of scripts/dev-blitz.sh).
// -Dversion=<X.Y.Z>: the text of `boink --version` (default "dev"). Only the root build.zig can
// @import build.zig.zon, so the scripts that make release artifacts pass
// -Dversion="$(scripts/zon-version.sh)"; scripts/release-tools.sh checks it. The scripts call it
// with `zig build --build-file zig/boink/build.zig ... --prefix <dir>`.
// tests/ci/boink_build_test.sh checks that no script builds zig/boink sources itself.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.option(std.builtin.OptimizeMode, "optimize", "The optimize mode (default ReleaseSafe)") orelse .safe;
    const strip = b.option(bool, "strip", "Strip the debug info") orelse false;
    const src: std.Build.LazyPath = if (b.option([]const u8, "src", "The directory of main.zig (default src/)")) |d|
        .{ .cwd_relative = d }
    else
        b.path("src");
    const version = b.option([]const u8, "version", "The version of `boink --version` (default dev; scripts/zon-version.sh)") orelse "dev";
    const mod = b.createModule(.{ .root_source_file = src.path(b, "main.zig"), .target = target, .optimize = optimize, .strip = strip });
    addModules(b, mod, "../../", version);
    const exe = b.addExecutable(.{ .name = "boink", .root_module = mod });
    b.installArtifact(exe);
    const test_filter = b.option([]const u8, "test-filter", "Run only the unit tests whose name holds this text");
    const unit = b.addTest(.{ .root_module = mod, .filters = if (test_filter) |f| b.dupeStrings(&.{f}) else &.{} });
    const unit_run = b.addRunArtifact(unit);
    // The test of the CSP hash in docs/RECIPES.md reads that file.
    unit_run.addFileInput(b.path("../../docs/RECIPES.md"));
    b.step("test", "Run the unit tests").dependOn(&unit_run.step);

    // The dev-specs tool of the Blitz tests: it encodes markup with boink's markup.zig.
    const markup = b.createModule(.{ .root_source_file = src.path(b, "markup.zig"), .target = target, .optimize = optimize, .strip = strip });
    addModules(b, markup, "../../", version);
    const specs = b.addExecutable(.{ .name = "specs-tool", .root_module = b.createModule(.{
        .root_source_file = b.path("../../tests/blitz/dev/specs.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .imports = &.{.{ .name = "markup", .module = markup }},
    }) });
    b.step("specs-tool", "Build tests/blitz/dev/specs.zig").dependOn(&b.addInstallArtifact(specs, .{}).step);
}

/// The modules that boink's sources import by name: the frontend schemas (src/schema.zig,
/// docs/BOINK_SCHEMA.md 4), each `.zon` a module so `@import("html_boink")` reads it at build
/// time, the URL rule of the web hosts, hostlib/urls.zig, as `urls` (JU1), and their rule of names,
/// hostlib/engine/names.zig, as `names`. `root` is the repository root, relative to the build root
/// of `b` ("" for the root build.zig). `version` is the `.version` of build.zig.zon. `new_files` is the templates of `boink new` (newFiles).
/// This is the one list: add a new module here only.
pub fn addModules(b: *std.Build, m: *std.Build.Module, root: []const u8, version: []const u8) void {
    const modules = [_][2][]const u8{
        .{ "core_boink", "packages/core/boink.zon" },
        .{ "html_boink", "packages/html/boink.zon" },
        .{ "dvui_boink", "packages/dvui/boink.zon" },
        .{ "macos_boink", "packages/macos/boink.zon" },
        .{ "mobile_boink", "packages/mobile/boink.zon" },
        .{ "urls", "hostlib/urls.zig" },
        // What `libboink_packs` of this checkout reads (media.zig).
        .{ "pack_formats", "hostlib/pack/formats.zig" },
        // The names a page refuses, and the tables of the printer's rules (statichtml.zig; tests).
        .{ "names", "hostlib/engine/names.zig" },
        .{ "names_table", "hostlib/test/names.txt" },
        .{ "markup_table", "hostlib/test/markup.txt" },
        .{ "static_table", "hostlib/test/static.txt" },
        .{ "sound_pins", "hostlib/opus/pins.zon" },
        .{ "default_icons", "assets/icons/default_icons.zig" },
    };
    for (modules) |e| m.addAnonymousImport(e[0], .{ .root_source_file = b.path(b.fmt("{s}{s}", .{ root, e[1] })) });
    // `boink --version` (TL1): the `.version` of the repository's build.zig.zon, the one
    // version text of a release.
    const opts = b.addOptions();
    opts.addOption([]const u8, "version", version);
    m.addOptions("build_info", opts);
    m.addImport("new_files", newFiles(b, root));
}

/// The module `new_files` of `boink new` (BN1, zig/boink/src/new.zig): each directory of
/// templates/new/ is a template (its name is the `--platform` value), with every file in it
/// (a file in a subdirectory is named `dir/file`). The files are copied into a generated directory and embedded from there, so only their
/// content counts. They are the one source of the template text. `roc_version` is the text of
/// .roc-version.
fn newFiles(b: *std.Build, root: []const u8) *std.Build.Module {
    const Cache = struct {
        var owner: ?*std.Build = null;
        var mod: *std.Build.Module = undefined;
    };
    if (Cache.owner == b) return Cache.mod;
    // Reading the source tree at configure time: reconfigure on every run.
    b.graph.poisonCache();
    const wf = b.addWriteFiles();
    var src: std.ArrayList(u8) = .empty;
    const w = struct {
        fn put(list: *std.ArrayList(u8), bb: *std.Build, text: []const u8) void {
            list.appendSlice(bb.allocator, text) catch @panic("OOM");
        }
    };
    w.put(&src, b, "//! Generated by zig/boink/build.zig newFiles: the templates of templates/new/.\n");
    w.put(&src, b, "pub const File = struct { name: []const u8, text: []const u8 };\n");
    w.put(&src, b, "pub const Template = struct { platform: []const u8, files: []const File };\n");
    w.put(&src, b, "pub const templates = [_]Template{\n");
    const top = b.fmt("{s}templates/new", .{root});
    for (sortedNames(b, top, .directory)) |p| {
        w.put(&src, b, b.fmt("    .{{ .platform = \"{s}\", .files = &.{{\n", .{p}));
        for (templateFiles(b, b.fmt("{s}/{s}", .{ top, p }), "")) |f| {
            _ = wf.addCopyFile(b.path(b.fmt("{s}/{s}/{s}", .{ top, p, f })), b.fmt("t/{s}/{s}", .{ p, f }));
            w.put(&src, b, b.fmt("        .{{ .name = \"{s}\", .text = @embedFile(\"t/{s}/{s}\") }},\n", .{ f, p, f }));
        }
        w.put(&src, b, "    } },\n");
    }
    w.put(&src, b, "};\n");
    // The Roc version of the release: `boink new` writes it as the `roc:` entry of the app header.
    _ = wf.addCopyFile(b.path(b.fmt("{s}.roc-version", .{root})), "roc-version.txt");
    w.put(&src, b, "pub const roc_version = @import(\"std\").mem.trim(u8, @embedFile(\"roc-version.txt\"), \" \\t\\r\\n\");\n");
    const file = wf.add("new_files.zig", src.items);
    Cache.owner = b;
    Cache.mod = b.createModule(.{ .root_source_file = file });
    return Cache.mod;
}

/// The files under the directory `dir` (relative to the build root) as paths from `dir` with `/`,
/// in sorted order: the files of `dir` first, then each subdirectory's.
fn templateFiles(b: *std.Build, dir: []const u8, prefix: []const u8) []const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (sortedNames(b, dir, .file)) |f| out.append(b.allocator, b.fmt("{s}{s}", .{ prefix, f })) catch @panic("OOM");
    for (sortedNames(b, dir, .directory)) |d| {
        const sub = templateFiles(b, b.fmt("{s}/{s}", .{ dir, d }), b.fmt("{s}{s}/", .{ prefix, d }));
        out.appendSlice(b.allocator, sub) catch @panic("OOM");
    }
    return out.items;
}

/// The names of the entries of `kind` in the directory `dir` (relative to the build root), sorted.
fn sortedNames(b: *std.Build, dir: []const u8, kind: std.Io.File.Kind) []const []const u8 {
    const io = b.graph.io;
    var d = b.root.root_dir.handle.openDir(io, dir, .{ .iterate = true }) catch std.debug.panic("cannot open {s}", .{dir});
    defer d.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    var it = d.iterate();
    while (it.next(io) catch null) |e| {
        if (e.kind == kind) names.append(b.allocator, b.dupe(e.name)) catch @panic("OOM");
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lt);
    return names.items;
}
