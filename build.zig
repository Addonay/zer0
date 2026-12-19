const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const params = .{ .target = target, .optimize = optimize };
    const wio = b.dependency("wio", .{ .target = target, .optimize = optimize, .enable_vulkan = false });
    const system_fonts = b.option(bool, "system-libs", "Load system FreeType and HarfBuzz at runtime") orelse (target.result.os.tag == .linux);
    const opts = b.addOptions();
    opts.addOption(?bool, "debug", b.option(bool, "gpu-debug", "GPU validation"));
    opts.addOption(bool, "validate_non_fatal", false);
    const lib = b.addModule("zer0", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "wio", .module = wio.module("wio") },
            .{ .name = "zafi", .module = b.dependency("zafi", params).module("zafi") },
            .{ .name = "cozmic", .module = b.dependency("cozmic", .{ .target = target, .optimize = optimize, .@"system-libs" = system_fonts }).module("cozmic") },
        },
    });
    lib.addOptions("build_options", opts);
    const exe = b.addExecutable(.{ .name = "zer0", .root_module = b.createModule(.{ .root_source_file = b.path("src/main.zig"), .target = target, .optimize = optimize, .imports = &.{.{ .name = "zer0", .module = lib }} }) });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the native demo").dependOn(&run.step);
    const tests = b.addTest(.{
        .name = "zer0",
        .root_module = lib,
        .test_runner = .{ .path = b.path("src/test_runner.zig"), .mode = .simple },
    });
    const run_tests = b.addRunArtifact(tests);
    run_tests.addPassthruArgs();
    b.step("test", "Run library tests").dependOn(&run_tests.step);
    const check = b.step("check", "Check library, tests and demo");
    check.dependOn(&tests.step);
    check.dependOn(&b.addExecutable(.{ .name = "check", .root_module = exe.root_module }).step);
}
