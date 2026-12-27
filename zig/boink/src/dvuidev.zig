//! `boink dev` of a DVUI app on a checkout's `platforms/dvui/`. That platform makes only the app's
//! archive (the release bundle carries the built host), so dev mode first builds the window host and
//! stages a platform with it (`scripts/package-dvui.sh dev-platform`, as `scripts/blitz.sh host` is
//! for Blitz), and builds the app on that platform.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const stage = @import("stage.zig");

const staged_main = "zig-out/dvui-dev-platform/main.roc";
const bundle_hint = "Or name the release bundle of the platform in the app's header (as `boink new --platform=dvui` writes it)";

pub const Pick = union(enum) {
    /// The `--replace-dep` of the app's builds.
    dep: stage.Dep,
    /// Why there is none, for the terminal.
    fail: []const u8,
};

/// The replacement of the app's platform line `spec` (a path to `platforms/dvui/main.roc`, from
/// `app_dir`) with the staged platform. `should_build` false (`--no-host-build`): the platform
/// that an earlier run staged.
pub fn platform(a: std.mem.Allocator, io: Io, app_dir: []const u8, spec: []const u8, should_build: bool) !Pick {
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    const old = try std.fs.path.resolve(a, &.{ cwd_abs, app_dir, spec });
    const root = try std.fs.path.resolve(a, &.{ old, "..", "..", ".." });
    const new = try std.fs.path.join(a, &.{ root, staged_main });
    if (should_build) {
        if (builtin.os.tag != .linux) return .{ .fail = "a DVUI app on the checkout's platforms/dvui runs in dev mode on Linux only. " ++ bundle_hint };
        const script = try std.fs.path.join(a, &.{ root, "scripts", "package-dvui.sh" });
        Io.Dir.cwd().access(io, script, .{}) catch return .{ .fail = try std.fmt.allocPrint(a, "there is no {s} to build the host of {s}. " ++ bundle_hint, .{ script, spec }) };
        var child = std.process.spawn(io, .{ .argv = &.{ script, "dev-platform" }, .stdout = .ignore }) catch |e|
            return .{ .fail = try std.fmt.allocPrint(a, "cannot run {s}: {s}", .{ script, @errorName(e) }) };
        const term = try child.wait(io);
        if (!(term == .exited and term.exited == 0)) return .{ .fail = "scripts/package-dvui.sh dev-platform failed. " ++ bundle_hint };
    }
    Io.Dir.cwd().access(io, new, .{}) catch return .{ .fail = try std.fmt.allocPrint(a, "there is no {s}: run once without --no-host-build", .{new}) };
    return .{ .dep = .{ .old = old, .new = new } };
}

test "platform: with no build, the staged platform of an earlier run, else why" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const io = std.testing.io;
    const root = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const app_dir = try std.fs.path.join(a, &.{ root, "apps" });
    const spec = "../platforms/dvui/main.roc";

    const none = try platform(a, io, app_dir, spec, false);
    try std.testing.expect(std.mem.indexOf(u8, none.fail, "run once without --no-host-build") != null);

    try tmp.dir.createDirPath(io, "zig-out/dvui-dev-platform");
    try tmp.dir.writeFile(io, .{ .sub_path = staged_main, .data = "platform \"\"\n" });
    const some = try platform(a, io, app_dir, spec, false);
    try std.testing.expect(std.mem.endsWith(u8, some.dep.old, "platforms/dvui/main.roc"));
    try std.testing.expect(std.mem.endsWith(u8, some.dep.new, staged_main));
}
