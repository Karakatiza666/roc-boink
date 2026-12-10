const std = @import("std");

// The one build of boink (BK1). The root build.zig and every script that builds boink use it:
//   zig build              boink into zig-out/bin/boink
//   zig build test         unit tests (scanner, markup, script scan)
//   zig build specs-tool   tests/blitz/dev/specs.zig (the markup module) into zig-out/bin/specs-tool
// Options: -Dtarget, -Dcpu, -Doptimize (default ReleaseSafe), -Dstrip, -Dsrc=<dir> (main.zig
// from another copy of src/, for the mutants of scripts/dev-blitz.sh).
// The scripts call it with `zig build --build-file zig/boink/build.zig ... --prefix <dir>`.
// tests/ci/boink_build_test.sh checks that no script builds zig/boink sources itself.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.option(std.builtin.OptimizeMode, "optimize", "The optimize mode (default ReleaseSafe)") orelse .safe;
    const strip = b.option(bool, "strip", "Strip the debug info") orelse false;
    const src: std.Build.LazyPath = if (b.option([]const u8, "src", "The directory of main.zig (default src/)")) |d|
        .{ .cwd_relative = d }
    else
        b.path("src");
    const mod = b.createModule(.{ .root_source_file = src.path(b, "main.zig"), .target = target, .optimize = optimize, .strip = strip });
    addModules(b, mod, "../../");
    const exe = b.addExecutable(.{ .name = "boink", .root_module = mod });
    b.installArtifact(exe);
    const unit = b.addTest(.{ .root_module = mod });
    b.step("test", "Run the unit tests").dependOn(&b.addRunArtifact(unit).step);

    // The dev-specs tool of the Blitz tests: it encodes markup with boink's markup.zig.
    const markup = b.createModule(.{ .root_source_file = src.path(b, "markup.zig"), .target = target, .optimize = optimize, .strip = strip });
    addModules(b, markup, "../../");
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
/// time, and the URL rule of the web hosts, hostlib/urls.zig, as `urls` (JU1). `root` is the
/// repository root, relative to the build root of `b` ("" for the root build.zig). This is the
/// one list: add a new module here only.
pub fn addModules(b: *std.Build, m: *std.Build.Module, root: []const u8) void {
    const modules = [_][2][]const u8{
        .{ "core_boink", "packages/core/boink.zon" },
        .{ "html_boink", "packages/html/boink.zon" },
        .{ "dvui_boink", "packages/dvui/boink.zon" },
        .{ "macos_boink", "packages/macos/boink.zon" },
        .{ "urls", "hostlib/urls.zig" },
    };
    for (modules) |e| m.addAnonymousImport(e[0], .{ .root_source_file = b.path(b.fmt("{s}{s}", .{ root, e[1] })) });
    // `boink --version` (TL1): the `.version` of the repository's build.zig.zon, the one
    // version text of a release.
    const opts = b.addOptions();
    opts.addOption([]const u8, "version", zonVersion(b, root));
    m.addOptions("build_info", opts);
}

/// The `.version = "X.Y.Z"` text of `<root>build.zig.zon`.
fn zonVersion(b: *std.Build, root: []const u8) []const u8 {
    const path = b.root.joinString(b.allocator, b.fmt("{s}build.zig.zon", .{root})) catch @panic("OOM");
    const text = std.Io.Dir.cwd().readFileAlloc(b.graph.io, path, b.allocator, .limited(1 << 20)) catch |e|
        std.debug.panic("cannot read {s}: {t}", .{ path, e });
    const key = ".version = \"";
    const at = std.mem.indexOf(u8, text, key) orelse std.debug.panic("{s} has no .version", .{path});
    const rest = text[at + key.len ..];
    return rest[0 .. std.mem.indexOfScalar(u8, rest, '"') orelse std.debug.panic("{s}: .version has no end", .{path})];
}
