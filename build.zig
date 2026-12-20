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
    const canvas = b.createModule(.{
        .root_source_file = b.path("examples/canvas.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "zer0", .module = lib }, .{ .name = "wio", .module = wio.module("wio") } },
    });
    const spv_target = b.resolveTargetQuery(.{
        .cpu_arch = .spirv32,
        .os_tag = .vulkan,
        .abi = .none,
        .ofmt = .spirv,
        .cpu_model = .{ .explicit = &std.Target.spirv.cpu.vulkan_v1_2 },
    });
    const spv_optimize: std.builtin.Optimize = if (optimize == .debug) .fast else optimize;
    const shader_math = b.createModule(.{
        .root_source_file = b.path("examples/shader.zig"),
        .target = spv_target,
        .optimize = spv_optimize,
    });
    const lg_layout_host = b.createModule(.{
        .root_source_file = b.path("examples/liquid-glass/layout.zig"),
        .target = target,
        .optimize = optimize,
    });
    const lg_layout_spv = b.createModule(.{
        .root_source_file = b.path("examples/liquid-glass/layout.zig"),
        .target = spv_target,
        .optimize = spv_optimize,
    });
    const examples = b.step("examples", "Build and install all six standalone examples");
    for ([_]struct { name: []const u8, shader: bool }{
        .{ .name = "liquid-glass", .shader = true },
        .{ .name = "animations", .shader = true },
        .{ .name = "transitions", .shader = true },
        .{ .name = "titlebar", .shader = false },
        .{ .name = "editor", .shader = false },
        .{ .name = "node-editor", .shader = false },
    }) |spec| {
        const is_lg = std.mem.eql(u8, spec.name, "liquid-glass");
        const root_module = b.createModule(.{
            .root_source_file = b.path(b.fmt("examples/{s}/main.zig", .{spec.name})),
            .target = target,
            .optimize = optimize,
            .imports = if (is_lg)
                &.{
                    .{ .name = "zer0", .module = lib },
                    .{ .name = "wio", .module = wio.module("wio") },
                    .{ .name = "layout", .module = lg_layout_host },
                }
            else
                &.{ .{ .name = "zer0", .module = lib }, .{ .name = "canvas", .module = canvas } },
        });
        if (spec.shader) {
            const frag_mod = b.createModule(.{
                .root_source_file = b.path(b.fmt("examples/{s}/scene.zig", .{spec.name})),
                .target = spv_target,
                .optimize = spv_optimize,
                .strip = true,
                .imports = if (is_lg)
                    &.{ .{ .name = "shader", .module = shader_math }, .{ .name = "layout", .module = lg_layout_spv } }
                else
                    &.{.{ .name = "shader", .module = shader_math }},
            });
            const frag = b.addObject(.{
                .name = b.fmt("zer0-{s}-frag", .{spec.name}),
                .root_module = frag_mod,
                .use_llvm = false,
                .use_lld = false,
            });
            root_module.addAnonymousImport("scene.spv", .{ .root_source_file = frag.getEmittedBin() });
            if (is_lg) {
                const bg_mod = b.createModule(.{
                    .root_source_file = b.path("examples/liquid-glass/backdrop.zig"),
                    .target = spv_target,
                    .optimize = spv_optimize,
                    .strip = true,
                    .imports = &.{ .{ .name = "shader", .module = shader_math }, .{ .name = "layout", .module = lg_layout_spv } },
                });
                const bg = b.addObject(.{
                    .name = "zer0-liquid-glass-backdrop",
                    .root_module = bg_mod,
                    .use_llvm = false,
                    .use_lld = false,
                });
                root_module.addAnonymousImport("backdrop.spv", .{ .root_source_file = bg.getEmittedBin() });
            }
        }
        const example = b.addExecutable(.{
            .name = b.fmt("zer0-{s}", .{spec.name}),
            .root_module = root_module,
        });
        const launch = b.addRunArtifact(example);
        launch.addPassthruArgs();
        b.step(b.fmt("run-{s}", .{spec.name}), b.fmt("Run {s}", .{spec.name})).dependOn(&launch.step);
        examples.dependOn(&b.addInstallArtifact(example, .{}).step);
    }
    const exe = b.addExecutable(.{ .name = "zer0", .root_module = b.createModule(.{ .root_source_file = b.path("src/main.zig"), .target = target, .optimize = optimize, .imports = &.{.{ .name = "zer0", .module = lib }} }) });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the native Afterglow control demo").dependOn(&run.step);

    const counter_exe = b.addExecutable(.{
        .name = "zer0-counter",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/counter_main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zer0", .module = lib }},
        }),
    });
    b.installArtifact(counter_exe);
    const run_counter = b.addRunArtifact(counter_exe);
    run_counter.addPassthruArgs();
    b.step("run-counter", "Run the native retained Counter example").dependOn(&run_counter.step);

    const motion_probe_exe = b.addExecutable(.{
        .name = "zer0-motion-probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/motion_probe_main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zer0", .module = lib }},
        }),
    });
    b.installArtifact(motion_probe_exe);
    const run_motion_probe = b.addRunArtifact(motion_probe_exe);
    run_motion_probe.addPassthruArgs();
    b.step("run-motion-probe", "Run the native motion-routing probe").dependOn(&run_motion_probe.step);

    const interact_exe = b.addExecutable(.{
        .name = "zer0-interact",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/interact_main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zer0", .module = lib }},
        }),
    });
    b.installArtifact(interact_exe);
    const run_interact = b.addRunArtifact(interact_exe);
    run_interact.addPassthruArgs();
    b.step("run-interact", "Run the native Scroll & Drag example").dependOn(&run_interact.step);

    const tests = b.addTest(.{
        .name = "zer0",
        .root_module = lib,
        .test_runner = .{ .path = b.path("src/test_runner.zig"), .mode = .simple },
    });
    const run_tests = b.addRunArtifact(tests);
    run_tests.addPassthruArgs();
    b.step("test", "Run library tests").dependOn(&run_tests.step);
    const check = b.step("check", "Check library, tests and demos");
    check.dependOn(&tests.step);
    check.dependOn(&b.addExecutable(.{ .name = "check", .root_module = exe.root_module }).step);
    check.dependOn(&b.addExecutable(.{ .name = "check-counter", .root_module = counter_exe.root_module }).step);
    check.dependOn(&b.addExecutable(.{ .name = "check-motion-probe", .root_module = motion_probe_exe.root_module }).step);
    check.dependOn(&b.addExecutable(.{ .name = "check-interact", .root_module = interact_exe.root_module }).step);

    const probe_exe = b.addExecutable(.{
        .name = "vulkan-regression",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/probes/vulkan_regression.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zer0", .module = lib }},
        }),
    });
    const run_probe = b.addRunArtifact(probe_exe);
    b.step("test-vulkan", "Run native Vulkan pixel-readback regression suite").dependOn(&run_probe.step);
}
