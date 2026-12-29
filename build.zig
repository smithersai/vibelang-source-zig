const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const lib = b.addModule("vibelang_source", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    lib.addImport("platform_shared", b.dependency("platform_shared", .{ .target = target, .optimize = optimize }).module("platform"));
    const tests = b.addTest(.{ .root_module = lib });
    b.step("check", "Type-check tests for the target").dependOn(&tests.step);
    b.step("test", "Run unit tests").dependOn(&b.addRunArtifact(tests).step);

    const demo = b.addExecutable(.{
        .name = "vibelang_source-demo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/demo.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "vibelang_source", .module = lib }},
        }),
    });
    b.installArtifact(demo);
    b.step("example", "Detect source directives").dependOn(&b.addRunArtifact(demo).step);

    const runner = b.addExecutable(.{
        .name = "vibelang_source-batch",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/parity.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "vibelang_source", .module = lib }},
        }),
    });
    const compare = b.addSystemCommand(&.{ "node", "tests/parity.mjs" });
    compare.addArtifactArg(runner);
    b.step("parity", "Compare against all three pinned vibelang packages").dependOn(&compare.step);
}
