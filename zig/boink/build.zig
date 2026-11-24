const std = @import("std");

// zig build         shpc into zig-out/bin/shpc
// zig build test    unit tests (scanner, markup, script scan)
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const mod = b.createModule(.{ .root_source_file = b.path("src/main.zig"), .target = target, .optimize = optimize });
    const exe = b.addExecutable(.{ .name = "shpc", .root_module = mod });
    b.installArtifact(exe);
    const unit = b.addTest(.{ .root_module = mod });
    b.step("test", "Run the unit tests").dependOn(&b.addRunArtifact(unit).step);
}
