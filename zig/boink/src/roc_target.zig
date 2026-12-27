//! The Roc targets of the plugin runner (docs/design/plugin-hosts-design.md, section 5): the
//! only file of zig/boink/src that names one. boink always passes `--target=` to roc. It
//! imports only `std` and `builtin`, so tests/boink/roc_target_mutants.py compiles it alone.

const std = @import("std");
const builtin = @import("builtin");

pub const Row = struct {
    /// The Roc target name.
    name: []const u8,
    os: std.Target.Os.Tag,
    arch: std.Target.Cpu.Arch,
    /// The end of the name of a program.
    exe_suffix: []const u8 = "",
    /// The files of `targets/<name>/` that the link needs, as platforms/plugin/main.roc lists
    /// them beside `app`.
    inputs: []const []const u8 = &.{"libhost.a"},
    /// False until the step of the design that builds this host: `find` gives no such row.
    enabled: bool = false,
};

pub const rows = [_]Row{
    .{ .name = "x64musl", .os = .linux, .arch = .x86_64, .enabled = true },
    .{ .name = "arm64musl", .os = .linux, .arch = .aarch64, .enabled = true },
    .{ .name = "x64mac", .os = .macos, .arch = .x86_64, .enabled = true },
    .{ .name = "arm64mac", .os = .macos, .arch = .aarch64, .enabled = true },
    .{ .name = "x64win", .os = .windows, .arch = .x86_64, .exe_suffix = ".exe", .inputs = &.{ "libhost.a", "kernel32.lib" }, .enabled = true },
};

/// The target of the export program (platforms/web/export.roc), until static export has the
/// targets of the runner (step P11).
pub const export_target = "x64musl";

/// The row of a system; null when boink has no plugin host for it.
pub fn find(os: std.Target.Os.Tag, arch: std.Target.Cpu.Arch) ?Row {
    for (rows) |row| if (row.enabled and row.os == os and row.arch == arch) return row;
    return null;
}

/// The row of the system boink runs on.
pub fn host() ?Row {
    return find(builtin.os.tag, builtin.cpu.arch);
}

/// The file name of the plugin runner in its store.
pub fn runnerName(a: std.mem.Allocator, row: Row) ![]const u8 {
    return std.mem.concat(a, u8, &.{ "runner", row.exe_suffix });
}

/// The host library of the plugin platform in `platform_dir`.
pub fn hostPath(a: std.mem.Allocator, platform_dir: []const u8, row: Row) ![]const u8 {
    return std.fs.path.join(a, &.{ platform_dir, "targets", row.name, "libhost.a" });
}

/// The argument of `roc build` for `row`.
pub fn targetArg(a: std.mem.Allocator, row: Row) ![]const u8 {
    return std.mem.concat(a, u8, &.{ "--target=", row.name });
}

/// Whether the file `rel` of a package is `targets/<t>/libhost.a` of a target of the table
/// that is not `own`: the build of the runner does not read it.
pub fn foreignHost(rel: []const u8, own: ?Row) bool {
    const mine = own orelse return false;
    if (!std.mem.eql(u8, std.fs.path.basename(rel), "libhost.a")) return false;
    const dir = std.fs.path.dirname(rel) orelse return false;
    const above = std.fs.path.dirname(dir) orelse return false;
    if (!std.mem.eql(u8, std.fs.path.basename(above), "targets")) return false;
    const t = std.fs.path.basename(dir);
    for (rows) |row| if (std.mem.eql(u8, row.name, t)) return !std.mem.eql(u8, t, mine.name);
    return false;
}

test "rows: each name, system, suffix and inputs" {
    const want = [_]struct { []const u8, std.Target.Os.Tag, std.Target.Cpu.Arch, []const u8, usize }{
        .{ "x64musl", .linux, .x86_64, "", 1 },
        .{ "arm64musl", .linux, .aarch64, "", 1 },
        .{ "x64mac", .macos, .x86_64, "", 1 },
        .{ "arm64mac", .macos, .aarch64, "", 1 },
        .{ "x64win", .windows, .x86_64, ".exe", 2 },
    };
    // A slice that is not comptime-known: a wrong table fails here, not in the compile.
    var got: []const Row = &rows;
    _ = &got;
    try std.testing.expectEqual(want.len, got.len);
    for (want, got) |w, row| {
        try std.testing.expectEqualStrings(w[0], row.name);
        try std.testing.expectEqual(w[1], row.os);
        try std.testing.expectEqual(w[2], row.arch);
        try std.testing.expectEqualStrings(w[3], row.exe_suffix);
        try std.testing.expectEqual(w[4], row.inputs.len);
        try std.testing.expectEqualStrings("libhost.a", row.inputs[0]);
    }
    try std.testing.expectEqualStrings("kernel32.lib", got[got.len - 1].inputs[1]);
    try std.testing.expectEqualStrings("x64musl", export_target);
}

test "find: the enabled rows" {
    try std.testing.expectEqualStrings("x64musl", find(.linux, .x86_64).?.name);
    const arm = find(.linux, .aarch64) orelse return error.NoArm64Row;
    try std.testing.expectEqualStrings("arm64musl", arm.name);
    const mac = find(.macos, .x86_64) orelse return error.NoX64MacRow;
    try std.testing.expectEqualStrings("x64mac", mac.name);
    const arm_mac = find(.macos, .aarch64) orelse return error.NoArm64MacRow;
    try std.testing.expectEqualStrings("arm64mac", arm_mac.name);
    const win = find(.windows, .x86_64) orelse return error.NoX64WinRow;
    try std.testing.expectEqualStrings("x64win", win.name);
    try std.testing.expect(find(.windows, .aarch64) == null);
    try std.testing.expect(find(.freebsd, .x86_64) == null);
    try std.testing.expect(find(.linux, .riscv64) == null);
}

test "runnerName, hostPath and targetArg" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var got: []const Row = &rows;
    _ = &got;
    const win = got[got.len - 1];
    try std.testing.expectEqualStrings("runner", try runnerName(a, rows[0]));
    try std.testing.expectEqualStrings("runner.exe", try runnerName(a, win));
    const want = try std.fs.path.join(a, &.{ "p", "targets", "x64musl", "libhost.a" });
    try std.testing.expectEqualStrings(want, try hostPath(a, "p", rows[0]));
    const other = try std.fs.path.join(a, &.{ "p", "targets", "x64win", "libhost.a" });
    try std.testing.expectEqualStrings(other, try hostPath(a, "p", win));
    try std.testing.expectEqualStrings("--target=x64musl", try targetArg(a, rows[0]));
    try std.testing.expectEqualStrings("--target=x64mac", try targetArg(a, rows[2]));
}

test "foreignHost: the hosts of the other targets of the table only" {
    const own = rows[0];
    try std.testing.expect(!foreignHost("targets/x64musl/libhost.a", own));
    try std.testing.expect(foreignHost("targets/x64win/libhost.a", own));
    try std.testing.expect(foreignHost("p/targets/arm64mac/libhost.a", own));
    try std.testing.expect(!foreignHost("targets/wasm32/libhost.a", own));
    try std.testing.expect(!foreignHost("x64win/libhost.a", own));
    try std.testing.expect(!foreignHost("other/x64win/libhost.a", own));
    try std.testing.expect(!foreignHost("targets/x64win/A.roc", own));
    try std.testing.expect(!foreignHost("libhost.a", own));
    try std.testing.expect(!foreignHost("targets/x64win/libhost.a", null));
}
