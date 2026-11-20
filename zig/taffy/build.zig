const std = @import("std");

// zig build test    unit tests and the generated Taffy fixture suites (test/generated/)
// zig build bench   layout benchmark (ReleaseFast unless -Doptimize is given)
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("taffy", .{
        .root_source_file = b.path("src/root.zig"),
    });

    const unit = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    const test_step = b.step("test", "Run the unit tests and the fixture suites");
    test_step.dependOn(&b.addRunArtifact(unit).step);

    const options = b.addOptions();
    options.addOption(bool, "verbose", b.option(bool, "verbose-fixtures", "List each failing fixture") orelse false);
    const fixtures = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test/fixtures.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "taffy", .module = mod },
            .{ .name = "options", .module = options.createModule() },
        },
    }) });
    test_step.dependOn(&b.addRunArtifact(fixtures).step);

    const bench = b.addExecutable(.{
        .name = "taffy-bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("bench/bench.zig"),
            .target = target,
            .optimize = if (b.user_input_options.contains("optimize")) optimize else .ReleaseFast,
            .imports = &.{.{ .name = "taffy", .module = mod }},
        }),
    });
    const run_bench = b.addRunArtifact(bench);
    b.step("bench", "Run the layout benchmark").dependOn(&run_bench.step);
}
