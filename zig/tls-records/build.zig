const std = @import("std");

// zig build test   unit tests (offline, no sockets)
// zig build wire   wire checks against Python `ssl` and `openssl s_server` on 127.0.0.1
//                  (Linux; needs python3 and openssl): test/wire.sh
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // The module for dependents: target, optimize and sanitizers come from the importer.
    const mod = b.addModule("tls_records", .{
        .root_source_file = b.path("src/root.zig"),
    });

    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    b.step("test", "Run the unit tests").dependOn(&b.addRunArtifact(tests).step);

    const wire = b.addExecutable(.{
        .name = "tls-records-wire",
        .root_module = b.createModule(.{
            .root_source_file = b.path("test/wire.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "tls_records", .module = mod }},
        }),
    });
    const n = b.option([]const u8, "wire-messages", "Messages per echo run of the wire step (default 2000)") orelse "2000";
    const run = b.addSystemCommand(&.{"sh"});
    run.addFileArg(b.path("test/wire.sh"));
    run.addArtifactArg(wire);
    run.addFileArg(b.path("test/echo_server.py"));
    run.addArg(n);
    run.has_side_effects = true;
    run.stdio = .inherit;
    b.step("wire", "Wire checks: echo over TLS 1.2 and 1.3, KeyUpdate and renegotiation against openssl s_server (local only)").dependOn(&run.step);
}
