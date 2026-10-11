//! Monorepo build. Steps:
//!   zig build           build the Zig host into platform/platform/targets/wasm32/host.wasm
//!   zig build apps      build every app to wasm (Joy examples, Joy test apps, apps/*)
//!   zig build test      roc expects, then the platform's node harnesses
//!   zig build e2e       the platform's browser suite (Playwright, headless Chromium)
//! Options: -Dopt=speed|size|dev (roc), -Dsmall-buffers (host), -Droc=<path>,
//! -De2e-port=<port>.

const std = @import("std");

pub fn build(b: *std.Build) void {
    const opt = b.option([]const u8, "opt", "Roc optimization level for apps: speed, size or dev") orelse "speed";
    const small_buffers = b.option(bool, "small-buffers", "Tiny initial host buffers, so every render tests buffer growth") orelse false;
    const roc = b.option([]const u8, "roc", "Path to the roc compiler") orelse "tools/roc/roc";
    const e2e_port = b.option([]const u8, "e2e-port", "Port of the dev server for zig build e2e") orelse "8787";

    // Host: one relocatable wasm object that roc links with each app.
    const options = b.addOptions();
    options.addOption(bool, "small_buffers", small_buffers);
    const host_mod = b.createModule(.{
        .root_source_file = b.path("platform/host/host.zig"),
        .target = b.resolveTargetQuery(.{
            .cpu_arch = .wasm32,
            .os_tag = .freestanding,
            .cpu_features_add = std.Target.wasm.featureSet(&.{.simd128}),
        }),
        .optimize = .ReleaseSmall,
        .pic = true,
    });
    host_mod.addOptions("build_options", options);
    const host = b.addObject(.{ .name = "host", .root_module = host_mod });
    host.link_function_sections = true;
    host.link_data_sections = true;
    const place_host = b.addUpdateSourceFiles();
    place_host.addCopyFileToSource(host.getEmittedBin(), "platform/platform/targets/wasm32/host.wasm");
    const host_step = b.step("host", "Build the Zig host into platform/platform/targets/wasm32/host.wasm");
    host_step.dependOn(&place_host.step);
    b.getInstallStep().dependOn(host_step);

    // Apps. The lists come from the directories, so new apps need no edit here.
    const apps_step = b.step("apps", "Build every app to wasm");
    const joy_out = b.fmt("platform/build/{s}", .{opt});
    for ([_][]const u8{ "platform/examples", "platform/tests/apps" }) |dir| {
        for (rocFiles(b, dir)) |name| {
            const stem = name[0 .. name.len - ".roc".len];
            addApp(b, apps_step, host_step, roc, opt, b.fmt("{s}/{s}", .{ dir, name }), b.fmt("{s}/{s}.wasm", .{ joy_out, stem }));
        }
    }
    addApp(b, apps_step, host_step, roc, opt, "platform/examples/todomvc/app.roc", b.fmt("{s}/todomvc.wasm", .{joy_out}));
    for (subDirs(b, "apps")) |app| {
        addApp(b, apps_step, host_step, roc, opt, b.fmt("apps/{s}/app.roc", .{app}), b.fmt("apps/{s}/www/app.wasm", .{app}));
    }

    // Tests: roc expects of the platform and the package, then the node harnesses.
    const test_step = b.step("test", "Run roc expects and the platform's node harnesses");
    const roc_test_platform = b.addSystemCommand(&.{ roc, "test", "platform/platform/main.roc" });
    const roc_test_package = b.addSystemCommand(&.{ roc, "test", "package/main.roc" });
    const harness = b.addSystemCommand(&.{ "node", "--test", "tests/check_*.mjs" });
    harness.setCwd(b.path("platform"));
    harness.setEnvironmentVariable("JOY_OPT", opt);
    harness.step.dependOn(apps_step);
    for ([_]*std.Build.Step.Run{ roc_test_platform, roc_test_package, harness }) |run| {
        run.has_side_effects = true;
        test_step.dependOn(&run.step);
    }
    // An app's own harness, when it has one: apps/<name>/check.mjs.
    for (subDirs(b, "apps")) |app| {
        const check = b.fmt("apps/{s}/check.mjs", .{app});
        b.root.root_dir.handle.access(b.graph.io, check, .{}) catch continue;
        const run = b.addSystemCommand(&.{ "node", "--test", check });
        run.has_side_effects = true;
        run.step.dependOn(apps_step);
        test_step.dependOn(&run.step);
    }

    // Browser suite: platform/tests/e2e/*_test.roc and examples/todomvc/tests/.
    const e2e = b.addSystemCommand(&.{ "scripts/e2e.sh", roc, opt, e2e_port });
    e2e.has_side_effects = true;
    e2e.step.dependOn(apps_step);
    b.step("e2e", "Run the platform's browser suite in headless Chromium").dependOn(&e2e.step);
}

fn addApp(b: *std.Build, apps_step: *std.Build.Step, host_step: *std.Build.Step, roc: []const u8, opt: []const u8, src: []const u8, out: []const u8) void {
    const run = b.addSystemCommand(&.{ "scripts/roc-build-app.sh", roc, opt, src, out });
    run.has_side_effects = true;
    run.step.dependOn(host_step);
    apps_step.dependOn(&run.step);
}

/// Names of the `.roc` files directly in `dir`, sorted.
fn rocFiles(b: *std.Build, dir: []const u8) []const []const u8 {
    return listDir(b, dir, .file, ".roc");
}

/// Names of the subdirectories of `dir` that hold an `app.roc`, sorted.
fn subDirs(b: *std.Build, dir: []const u8) []const []const u8 {
    var with_app: std.ArrayList([]const u8) = .empty;
    for (listDir(b, dir, .directory, "")) |name| {
        const app = b.fmt("{s}/{s}/app.roc", .{ dir, name });
        b.root.root_dir.handle.access(b.graph.io, app, .{}) catch continue;
        with_app.append(b.allocator, name) catch @panic("OOM");
    }
    return with_app.items;
}

fn listDir(b: *std.Build, dir: []const u8, kind: std.Io.File.Kind, suffix: []const u8) []const []const u8 {
    // Reading the source tree at configure time: reconfigure on every run.
    b.graph.poisonCache();
    const io = b.graph.io;
    var d = b.root.root_dir.handle.openDir(io, dir, .{ .iterate = true }) catch return &.{};
    defer d.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    var it = d.iterate();
    while (it.next(io) catch null) |entry| {
        if (entry.kind != kind or !std.mem.endsWith(u8, entry.name, suffix)) continue;
        names.append(b.allocator, b.dupe(entry.name)) catch @panic("OOM");
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lt);
    return names.items;
}
