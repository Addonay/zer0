const std = @import("std");
const gpu_build = @import("gpu");

pub fn build(b: *std.Build) !void {
    @setEvalBranchQuota(10_000);
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const params = .{ .target = target, .optimize = optimize };
    const wuffs = b.addModule("wuffs", .{
        .root_source_file = b.path("src/images/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const image_tests = b.addTest(.{ .name = "wuffs", .root_module = wuffs });
    const test_images = b.step("test-images", "Run the standalone Wuffs tests");
    test_images.dependOn(&b.addRunArtifact(image_tests).step);
    const wio_mod = try buildWioModule(b, target, optimize);
    const system_fonts = b.option(bool, "system-libs", "Load system FreeType and HarfBuzz at runtime") orelse (target.result.os.tag == .linux);
    const gpu_debug = b.option(bool, "gpu-debug", "GPU validation");
    const hmr_enabled = b.option(bool, "hmr", "Enable Hot Module Reload (HMR) with sculpted error overlay for run steps (default: false)") orelse false;
    const opts = b.addOptions();
    opts.addOption(?bool, "debug", gpu_debug);
    opts.addOption(bool, "validate_non_fatal", false);
    opts.addOption(bool, "bundled_fonts", !system_fonts);
    const gpu_dep = if (gpu_debug) |gd|
        b.dependency("gpu", .{ .target = target, .optimize = optimize, .@"gpu-debug" = gd })
    else
        b.dependency("gpu", .{ .target = target, .optimize = optimize });
    const lib = b.addModule("zer0", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "gpu", .module = gpu_dep.module("gpu") },
            .{ .name = "wuffs", .module = wuffs },
            .{ .name = "wio", .module = wio_mod },
            .{ .name = "zafi", .module = b.dependency("zafi", params).module("zafi") },
            .{ .name = "cozmic", .module = b.dependency("cozmic", .{ .target = target, .optimize = optimize, .@"system-libs" = system_fonts }).module("cozmic") },
        },
    });
    lib.addOptions("build_options", opts);

    // zer0 does not re-export its dependencies. Custom hosts import these two
    // modules from the package (`zer0_dep.module("gpu")`, `zer0_dep.module("wio")`).
    try b.modules.put(b.graph.arena, "gpu", gpu_dep.module("gpu"));
    const host_imports: []const std.Build.Module.Import = &.{
        .{ .name = "zer0", .module = lib },
        .{ .name = "gpu", .module = gpu_dep.module("gpu") },
        .{ .name = "wio", .module = wio_mod },
    };

    // Compile all retained UI and standalone shaders natively from Zig to SPIR-V
    // via `gpu.addZigShaderImport` (zero GLSL, zero precompiled .spv blobs, zero
    // runtime SPIR-V assembly).
    const zer0_shader_specs = [_]struct { import_name: []const u8, file: []const u8, stage: []const u8 }{
        .{ .import_name = "spv_ui_quad_vert", .file = "src/renderer/shaders/ui.zig", .stage = "ui_quad_vert" },
        .{ .import_name = "spv_ui_solid_frag", .file = "src/renderer/shaders/ui.zig", .stage = "ui_solid_frag" },
        .{ .import_name = "spv_ui_gradient_frag", .file = "src/renderer/shaders/ui.zig", .stage = "ui_gradient_frag" },
        .{ .import_name = "spv_ui_shape_frag", .file = "src/renderer/shaders/ui.zig", .stage = "ui_shape_frag" },
        .{ .import_name = "spv_ui_textured_frag", .file = "src/renderer/shaders/ui.zig", .stage = "ui_textured_frag" },
        .{ .import_name = "spv_ui_glyph_frag", .file = "src/renderer/shaders/ui.zig", .stage = "ui_glyph_frag" },
        .{ .import_name = "spv_ui_blur_frag", .file = "src/renderer/shaders/ui.zig", .stage = "ui_blur_frag" },
        .{ .import_name = "spv_ui_downsample_frag", .file = "src/renderer/shaders/ui.zig", .stage = "ui_downsample_frag" },
        .{ .import_name = "spv_ui_foil_frag", .file = "src/renderer/shaders/ui.zig", .stage = "ui_foil_frag" },
        .{ .import_name = "spv_fullscreen_vert", .file = "src/renderer/shaders/standalone.zig", .stage = "fullscreen_vert" },
        .{ .import_name = "spv_card_frag", .file = "src/renderer/shaders/standalone.zig", .stage = "card_frag" },
        .{ .import_name = "spv_solid_color_frag", .file = "src/renderer/shaders/standalone.zig", .stage = "solid_color_frag" },
        .{ .import_name = "spv_rounded_rect_frag", .file = "src/renderer/shaders/standalone.zig", .stage = "rounded_rect_frag" },
        .{ .import_name = "spv_textured_quad_frag", .file = "src/renderer/shaders/standalone.zig", .stage = "textured_quad_frag" },
        .{ .import_name = "spv_blur_frag", .file = "src/renderer/shaders/standalone.zig", .stage = "blur_frag" },
        .{ .import_name = "spv_foil_frag", .file = "src/renderer/shaders/standalone.zig", .stage = "foil_frag" },
    };
    for (zer0_shader_specs) |s| {
        gpu_build.addZigShaderImport(b, lib, s.import_name, .{
            .name = b.fmt("zer0-{s}", .{s.stage}),
            .root_source_file = b.path(s.file),
            .optimize = optimize,
            .stage = s.stage,
        });
    }
    const spv_target = b.resolveTargetQuery(.{
        .cpu_arch = .spirv32,
        .os_tag = .vulkan,
        .abi = .none,
        .ofmt = .spirv,
        .cpu_model = .{ .explicit = &std.Target.spirv.cpu.vulkan_v1_2 },
    });
    const spv_optimize: std.builtin.Optimize = if (optimize == .debug) .fast else optimize;
    const examples = b.step("examples", "Build and install all six standalone examples");
    for ([_]struct { name: []const u8, shader: bool }{
        .{ .name = "liquid-glass", .shader = true },
        .{ .name = "animations", .shader = true },
        .{ .name = "transitions", .shader = true },
        .{ .name = "titlebar", .shader = false },
        .{ .name = "editor", .shader = false },
        .{ .name = "node-editor", .shader = false },
    }) |spec| {
        // Every example is one self-contained file. Shader examples compile it
        // twice: once for the window and once for each SPIR-V fragment stage.
        const is_lg = std.mem.eql(u8, spec.name, "liquid-glass");
        const source = b.fmt("examples/{s}.zig", .{spec.name});
        const root_module = b.createModule(.{
            .root_source_file = b.path(source),
            .target = target,
            .optimize = optimize,
            .imports = host_imports,
        });
        if (spec.shader) {
            const stages: u8 = if (is_lg) 2 else 1;
            for (0..stages) |stage| {
                const frag_mod = b.createModule(.{
                    .root_source_file = b.path(source),
                    .target = spv_target,
                    .optimize = spv_optimize,
                    .strip = true,
                });
                if (is_lg) {
                    const stage_opts = b.addOptions();
                    stage_opts.addOption(u8, "stage", @as(u8, @intCast(stage + 1)));
                    frag_mod.addOptions("shader_stage", stage_opts);
                }
                const frag = b.addObject(.{
                    .name = b.fmt("zer0-{s}-frag{d}", .{ spec.name, stage }),
                    .root_module = frag_mod,
                    .use_llvm = false,
                    .use_lld = false,
                });
                root_module.addAnonymousImport(if (stage == 0) "scene.spv" else "backdrop.spv", .{ .root_source_file = frag.getEmittedBin() });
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
    const exe = b.addExecutable(.{ .name = "zer0", .root_module = b.createModule(.{ .root_source_file = b.path("examples/afterglow.zig"), .target = target, .optimize = optimize, .imports = &.{.{ .name = "zer0", .module = lib }} }) });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the native Afterglow control demo").dependOn(&run.step);

    const counter_exe = b.addExecutable(.{
        .name = "zer0-counter",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/counter.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zer0", .module = lib }},
        }),
    });
    b.installArtifact(counter_exe);
    const run_counter = b.addRunArtifact(counter_exe);
    run_counter.addPassthruArgs();
    const run_counter_step = b.step("run-counter", "Run the native retained Counter example (pass -Dhmr=true for live HMR)");
    if (!hmr_enabled) run_counter_step.dependOn(&run_counter.step);

    const motion_probe_exe = b.addExecutable(.{
        .name = "zer0-motion-probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/probes/motion.zig"),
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
            .root_source_file = b.path("examples/interact.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zer0", .module = lib }},
        }),
    });
    b.installArtifact(interact_exe);
    const run_interact = b.addRunArtifact(interact_exe);
    run_interact.addPassthruArgs();
    b.step("run-interact", "Run the native Scroll & Drag example").dependOn(&run_interact.step);

    const quick_open_exe = b.addExecutable(.{
        .name = "zer0-quick-open",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/quick-open.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zer0", .module = lib }},
        }),
    });
    b.installArtifact(quick_open_exe);
    const run_quick_open = b.addRunArtifact(quick_open_exe);
    run_quick_open.addPassthruArgs();
    b.step("run-quick-open", "Run the native Quick Open example").dependOn(&run_quick_open.step);

    const controls_exe = b.addExecutable(.{
        .name = "zer0-controls",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/controls.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zer0", .module = lib }},
        }),
    });
    b.installArtifact(controls_exe);
    const run_controls = b.addRunArtifact(controls_exe);
    run_controls.addPassthruArgs();
    const run_controls_step = b.step("run-controls", "Run the native Controls & Visuals gallery example (pass -Dhmr=true for live HMR)");
    if (!hmr_enabled) run_controls_step.dependOn(&run_controls.step);

    const os_probe_exe = b.addExecutable(.{
        .name = "zer0-os-probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/probes/os_probe.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ .{ .name = "zer0", .module = lib }, .{ .name = "gpu", .module = gpu_dep.module("gpu") } },
        }),
    });
    b.installArtifact(os_probe_exe);
    const run_os_probe = b.addRunArtifact(os_probe_exe);
    run_os_probe.addPassthruArgs();
    b.step("os-probe", "Open one zer0.os window and print its events").dependOn(&run_os_probe.step);

    // dbus-probe: end-to-end checks of zer0's D-Bus client (scripts/verify_os_dbus.sh).
    const dbus_probe_exe = b.addExecutable(.{
        .name = "zer0-dbus-probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/probes/dbus_probe.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zer0", .module = lib }},
        }),
    });
    const install_dbus_probe = b.addInstallArtifact(dbus_probe_exe, .{});
    const run_dbus_probe = b.addRunArtifact(dbus_probe_exe);
    run_dbus_probe.addPassthruArgs();
    run_dbus_probe.step.dependOn(&install_dbus_probe.step);
    b.step("dbus-probe", "Run zer0's D-Bus end-to-end probe").dependOn(&run_dbus_probe.step);

    const tests = b.addTest(.{
        .name = "zer0",
        .root_module = lib,
        .test_runner = .{ .path = b.path("src/tests/runner.zig"), .mode = .simple },
    });
    const run_tests = b.addRunArtifact(tests);
    run_tests.addPassthruArgs();
    const wio_tests = b.addTest(.{ .name = "wio", .root_module = wio_mod });
    const test_wio = b.step("test-wio", "Run the standalone wio platform unit tests");
    test_wio.dependOn(&b.addRunArtifact(wio_tests).step);
    const test_all = b.step("test", "Run library tests");
    const test_lib = b.step("test-lib", "Run only the zer0 library tests");
    test_lib.dependOn(&run_tests.step);
    test_all.dependOn(test_lib);
    test_all.dependOn(test_images);
    test_all.dependOn(test_wio);
    const check = b.step("check", "Check library, tests and demos");
    check.dependOn(&image_tests.step);
    check.dependOn(&wio_tests.step);
    const chrome = b.addExecutable(.{
        .name = "zer0-chrome-probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/probes/chrome.zig"),
            .target = target,
            .optimize = optimize,
            .imports = host_imports,
        }),
    });
    check.dependOn(&chrome.step);
    b.step("test-chrome", "Exercise a transparent native window on the active display").dependOn(&b.addRunArtifact(chrome).step);
    const platform_probe = b.addExecutable(.{
        .name = "zer0-platform-probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/probes/platform_probe.zig"),
            .target = target,
            .optimize = optimize,
            .imports = host_imports,
        }),
    });
    check.dependOn(&platform_probe.step);
    b.step("test-platform", "Probe live displays, system theme, power, locales, window controls, and read-only clipboard on the active backend").dependOn(&b.addRunArtifact(platform_probe).step);
    check.dependOn(&tests.step);
    check.dependOn(&b.addExecutable(.{ .name = "check", .root_module = exe.root_module }).step);
    check.dependOn(&b.addExecutable(.{ .name = "check-counter", .root_module = counter_exe.root_module }).step);
    check.dependOn(&b.addExecutable(.{ .name = "check-motion-probe", .root_module = motion_probe_exe.root_module }).step);
    check.dependOn(&b.addExecutable(.{ .name = "check-interact", .root_module = interact_exe.root_module }).step);
    check.dependOn(&b.addExecutable(.{ .name = "check-quick-open", .root_module = quick_open_exe.root_module }).step);
    check.dependOn(&b.addExecutable(.{ .name = "check-controls", .root_module = controls_exe.root_module }).step);

    const probe_exe = b.addExecutable(.{
        .name = "vulkan-regression",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/probes/vulkan_regression.zig"),
            .target = target,
            .optimize = optimize,
            .imports = host_imports,
        }),
    });
    const run_probe = b.addRunArtifact(probe_exe);
    b.step("test-vulkan", "Run native Vulkan pixel-readback regression suite").dependOn(&run_probe.step);

    const bench_exe = b.addExecutable(.{
        .name = "list-perf-bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/probes/list_perf_bench.zig"),
            .target = target,
            .optimize = optimize,
            .imports = host_imports,
        }),
    });
    const run_bench = b.addRunArtifact(bench_exe);
    run_bench.addPassthruArgs();
    b.step("bench", "Run retained list performance benchmark (500 and 5000 items)").dependOn(&run_bench.step);

    // ---- Hot Module Reload (HMR) guest SDK, reusable dev host, live dev steps, and .so regression suite ----
    const guest_sdk = b.addModule("zer0_guest", .{
        .root_source_file = b.path("src/guest_root.zig"),
        .target = target,
        .optimize = optimize,
    });
    if (hmr_enabled) {
        // Sentinel module read by `zer0.addApp(b, zer0_dep, ...)` so downstream
        // projects enable HMR simply via `b.dependency("zer0", .{ .hmr = true })`.
        _ = b.addModule("zer0_hmr_enabled", .{
            .root_source_file = b.path("src/guest_root.zig"),
            .target = target,
            .optimize = optimize,
        });
    }

    const hmr_host_exe = b.addExecutable(.{
        .name = "zer0-hmr-host",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/hmr/host_main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zer0", .module = lib }},
        }),
    });
    b.installArtifact(hmr_host_exe);
    check.dependOn(&hmr_host_exe.step);

    const dev_counter_run = addHmrApp(b, target, optimize, guest_sdk, hmr_host_exe, check, .{
        .name = "counter",
        .source_file = "examples/counter.zig",
        .watch_path = "examples/counter.zig",
        .description = "Counter",
    });
    if (hmr_enabled) run_counter_step.dependOn(&dev_counter_run.step);

    const dev_controls_run = addHmrApp(b, target, optimize, guest_sdk, hmr_host_exe, check, .{
        .name = "controls",
        .source_file = "examples/controls.zig",
        .watch_path = "examples/controls.zig",
        .description = "Controls & Visuals",
    });
    if (hmr_enabled) run_controls_step.dependOn(&dev_controls_run.step);

    // End-to-end live dynamic `.so` HMR regression probe (`zig build test-hmr`, chained onto `test` & `check`).
    const hmr_fix_v1 = buildHmrGuestLib(b, target, optimize, guest_sdk, "hmr-fix-v1", "src/hmr/fixtures/guest_v1.zig");
    const hmr_fix_v2 = buildHmrGuestLib(b, target, optimize, guest_sdk, "hmr-fix-v2", "src/hmr/fixtures/guest_v2.zig");
    const hmr_fix_v3 = buildHmrGuestLib(b, target, optimize, guest_sdk, "hmr-fix-v3", "src/hmr/fixtures/guest_v3_migrated.zig");
    const hmr_fix_v4 = buildHmrGuestLib(b, target, optimize, guest_sdk, "hmr-fix-v4", "src/hmr/fixtures/guest_v4_failing.zig");
    const hmr_probe_exe = b.addExecutable(.{
        .name = "hmr-regression",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/probes/hmr_regression.zig"),
            .target = target,
            .optimize = optimize,
            .imports = host_imports,
        }),
    });
    const run_hmr_probe = b.addRunArtifact(hmr_probe_exe);
    run_hmr_probe.addFileArg(hmr_fix_v1.getEmittedBin());
    run_hmr_probe.addFileArg(hmr_fix_v2.getEmittedBin());
    run_hmr_probe.addFileArg(hmr_fix_v3.getEmittedBin());
    run_hmr_probe.addFileArg(hmr_fix_v4.getEmittedBin());
    const test_hmr = b.step("test-hmr", "Run end-to-end live .so Hot Module Reload regression suite");
    test_hmr.dependOn(&run_hmr_probe.step);
    test_all.dependOn(test_hmr);
    check.dependOn(&hmr_probe_exe.step);
    check.dependOn(&hmr_fix_v1.step);
    check.dependOn(&hmr_fix_v2.step);
    check.dependOn(&hmr_fix_v3.step);
    check.dependOn(&hmr_fix_v4.step);
}

const HmrAppSpec = struct {
    name: []const u8,
    source_file: []const u8,
    watch_path: []const u8,
    description: []const u8,
};

fn buildHmrGuestLib(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
    guest_sdk: *std.Build.Module,
    lib_name: []const u8,
    source_file: []const u8,
) *std.Build.Step.Compile {
    return b.addLibrary(.{
        .name = lib_name,
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path(source_file),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "zer0", .module = guest_sdk }},
        }),
    });
}

/// Options for building a `zer0` application in a downstream project with
/// optional Hot Module Reload (`zer0.addApp`).
pub const AppOptions = struct {
    name: []const u8,
    root_source_file: std.Build.LazyPath,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize = .debug,
    imports: []const std.Build.Module.Import = &.{},
    /// Override HMR mode explicitly. When `null` (default), inherits `.hmr`
    /// from `b.dependency("zer0", .{ .hmr = ... })` (which defaults to `false`).
    hmr: ?bool = null,
    /// Pass `-fincremental` to the background `zig build --watch` daemon in Debug mode.
    incremental: bool = true,
    /// Optional directory containing `.spv` shaders to hot-reload live.
    watch_spv_dir: ?[]const u8 = null,
    /// Optional extra arguments forwarded to the background `zig build hmr-<name>` process
    /// (for example `&.{ "-Dhmr=true" }` if your `build.zig` toggles `.hmr` from a CLI option).
    hmr_build_args: []const []const u8 = &.{},
};

pub const AppBuild = struct {
    /// Standalone executable when `hmr_enabled == false`, or guest shared library
    /// when `hmr_enabled == true`.
    artifact: *std.Build.Step.Compile,
    /// Ready-to-attach run step (`b.step("run", ...).dependOn(&app.run.step)`).
    /// Runs the static binary when `hmr_enabled == false`, or launches `zer0-hmr-host`
    /// with live `--watch -fincremental` + sculpted Error Overlay when `hmr_enabled == true`.
    run: *std.Build.Step.Run,
    hmr_enabled: bool,
    install_guest: ?*std.Build.Step.InstallArtifact = null,
};

/// Build a `zer0` app in a downstream project.
///
/// By default (`.hmr = false`), `zig build run` builds and runs a normal standalone
/// executable with zero HMR overhead. When you pass `.hmr = true` to
/// `b.dependency("zer0", .{ .target = target, .optimize = optimize, .hmr = true })`
/// (or `.hmr = true` in `options`), `zig build run` automatically runs with live
/// Hot Module Reload, state preservation, and the sculpted Error Overlay!
pub fn addApp(
    b: *std.Build,
    zer0_dep: *std.Build.Dependency,
    options: AppOptions,
) AppBuild {
    const use_hmr = options.hmr orelse zer0_dep.builder.modules.contains("zer0_hmr_enabled");

    if (!use_hmr) {
        const mod = b.createModule(.{
            .root_source_file = options.root_source_file,
            .target = options.target,
            .optimize = options.optimize,
        });
        mod.addImport("zer0", zer0_dep.module("zer0"));
        for (options.imports) |imp| mod.addImport(imp.name, imp.module);

        const exe = b.addExecutable(.{
            .name = options.name,
            .root_module = mod,
        });
        const run = b.addRunArtifact(exe);
        run.addPassthruArgs();
        return .{
            .artifact = exe,
            .run = run,
            .hmr_enabled = false,
        };
    }

    const guest_sdk = zer0_dep.module("zer0_guest");
    const user_mod = b.createModule(.{
        .root_source_file = options.root_source_file,
        .target = options.target,
        .optimize = options.optimize,
    });
    user_mod.addImport("zer0", guest_sdk);
    for (options.imports) |imp| user_mod.addImport(imp.name, imp.module);

    const wf = b.addWriteFiles();
    const entry_src = wf.add("zer0_hmr_guest_entry.zig",
        \\const user_root = @import("user_app");
        \\const zer0 = @import("zer0");
        \\comptime {
        \\    if (@hasDecl(user_root, "zer0_hmr_entry")) {
        \\        _ = &user_root.zer0_hmr_entry;
        \\    } else if (@hasDecl(user_root, "App")) {
        \\        const opts: zer0.WindowOptions = if (@hasDecl(user_root, "window_options")) user_root.window_options else .{};
        \\        zer0.hmr.exportApp(user_root.App, opts);
        \\    } else if (@hasDecl(user_root, "main")) {
        \\        _ = &user_root.main;
        \\    } else {
        \\        @compileError("zer0 HMR guest requires `pub const main = zer0.entry(MyApp, .{ ... });`, `pub const App = MyApp;`, or `zer0.hmr.exportApp(...)`.");
        \\    }
        \\}
        \\
    );

    const guest_lib_name = b.fmt("{s}-hmr", .{options.name});
    const guest_lib = b.addLibrary(.{
        .name = guest_lib_name,
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = entry_src,
            .target = options.target,
            .optimize = options.optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "user_app", .module = user_mod },
                .{ .name = "zer0", .module = guest_sdk },
            },
        }),
    });

    const install_guest = b.addInstallArtifact(guest_lib, .{});
    const hot_step_name = b.fmt("hmr-{s}", .{options.name});
    const hot_step = b.step(hot_step_name, b.fmt("Build hot-reloadable guest .so for {s}", .{options.name}));
    hot_step.dependOn(&install_guest.step);

    const hmr_host_exe = zer0_dep.artifact("zer0-hmr-host");
    const run_dev = b.addRunArtifact(hmr_host_exe);
    run_dev.step.dependOn(&install_guest.step);
    run_dev.addArg("--lib");
    run_dev.addArg(b.fmt("zig-out/lib/{s}", .{guest_lib.out_filename}));
    run_dev.addArg("--zig");
    run_dev.addArg(b.graph.zig_exe);
    run_dev.addArg("--build-step");
    run_dev.addArg(hot_step_name);
    for (options.hmr_build_args) |ba| {
        run_dev.addArg("--build-arg");
        run_dev.addArg(ba);
    }
    if (options.watch_spv_dir) |spv_dir| {
        run_dev.addArg("--watch-spv");
        run_dev.addArg(spv_dir);
    }
    if (!options.incremental or options.optimize != .debug) {
        run_dev.addArg("--no-incremental");
    }
    run_dev.addPassthruArgs();

    return .{
        .artifact = guest_lib,
        .run = run_dev,
        .hmr_enabled = true,
        .install_guest = install_guest,
    };
}

/// Register a lightweight hot-reloadable guest `.so` step (`hot-<name>`) and a
/// single-command live dev step (`dev-<name>`) using the reusable `zer0-hmr-host`.
fn addHmrApp(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
    guest_sdk: *std.Build.Module,
    hmr_host_exe: *std.Build.Step.Compile,
    check: *std.Build.Step,
    spec: HmrAppSpec,
) *std.Build.Step.Run {
    const guest_lib_name = b.fmt("zer0-hot-{s}", .{spec.name});
    const guest_lib = buildHmrGuestLib(b, target, optimize, guest_sdk, guest_lib_name, spec.source_file);
    const install_guest = b.addInstallArtifact(guest_lib, .{});
    const hot_step_name = b.fmt("hot-{s}", .{spec.name});
    const hot_step = b.step(hot_step_name, b.fmt("Build hot-reloadable guest .so for {s}", .{spec.description}));
    hot_step.dependOn(&install_guest.step);
    check.dependOn(&guest_lib.step);

    const run_dev = b.addRunArtifact(hmr_host_exe);
    run_dev.step.dependOn(&install_guest.step);
    run_dev.addArg("--lib");
    run_dev.addArg(b.fmt("zig-out/lib/{s}", .{guest_lib.out_filename}));
    run_dev.addArg("--watch");
    run_dev.addArg(spec.watch_path);
    run_dev.addArg("--zig");
    run_dev.addArg(b.graph.zig_exe);
    run_dev.addArg("--build-step");
    run_dev.addArg(hot_step_name);
    if (optimize != .debug) run_dev.addArg("--no-incremental");
    run_dev.addPassthruArgs();
    b.step(b.fmt("dev-{s}", .{spec.name}), b.fmt("Run {s} with live Hot Module Reload", .{spec.description})).dependOn(&run_dev.step);
    return run_dev;
}

/// Build the integrated windowing module directly from `src/platform/wio`
/// (replaces the old `vendor/wio` sub-package).
fn buildWioModule(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
) !*std.Build.Module {
    const module = b.addModule("wio", .{
        .root_source_file = b.path("src/platform/wio/wio.zig"),
        .target = target,
        .optimize = optimize,
    });

    const unix_backends = b.option([]const u8, "unix_backends", "Enabled Unix wio backends (default: x11,wayland)") orelse "x11,wayland";
    var enable_x11 = false;
    var enable_wayland = false;
    var backend_iter = std.mem.tokenizeScalar(u8, unix_backends, ',');
    while (backend_iter.next()) |backend| {
        if (std.mem.eql(u8, backend, "x11")) {
            enable_x11 = true;
        } else if (std.mem.eql(u8, backend, "wayland")) {
            enable_wayland = true;
        } else {
            @panic("option 'unix_backends' is invalid");
        }
    }

    const system_integration = b.systemIntegrationOption("wio", .{});
    const options = b.addOptions();
    options.addOption(bool, "drop", true);
    options.addOption(bool, "framebuffer", false);
    options.addOption(bool, "opengl", false);
    options.addOption(bool, "vulkan", false);
    options.addOption(bool, "joystick", false);
    options.addOption(bool, "audio", false);
    options.addOption(bool, "x11", enable_x11);
    options.addOption(bool, "wayland", enable_wayland);
    options.addOption(bool, "system_integration", system_integration);
    module.addOptions("build_options", options);

    switch (target.result.os.tag) {
        .windows => {
            if (b.lazyImport(@This(), "rc")) |rc| {
                const rc_dep = b.dependency("rc", .{});
                var rc_compiler: rc.Compiler = .init(rc_dep, .{
                    .rc_files = &.{b.path("src/platform/wio/win32.rc")},
                    .target = target,
                    .optimize = optimize,
                });
                module.addObjectFile(rc_compiler.getObjectFile());
            }
            const win32 = try b.dependencyLazy("win32", .{ .target = target, .optimize = optimize });
            module.addImport("win32", win32.module("win32"));
            module.linkSystemLibrary("user32", .{});
            module.linkSystemLibrary("shell32", .{});
        },
        .macos => {
            const macos_sdk_path = b.option([]const u8, "macos_sdk_path", "Path to the macOS SDK");
            if (b.lazyImport(@This(), "translate_c")) |translate_c| {
                const translate_c_dep = b.dependency("translate_c", .{});
                const translator: translate_c.Translator = .init(translate_c_dep, .{
                    .c_source_file = b.addWriteFiles().add("wio_cimport.c",
                        \\#include <CoreGraphics/CoreGraphics.h>
                        \\#include <OpenGL/OpenGL.h>
                        \\#include <dlfcn.h>
                        \\#include <IOKit/hid/IOHIDLib.h>
                        \\#include <CoreAudio/CoreAudio.h>
                        \\#include <AudioUnit/AudioUnit.h>
                        \\#include <AudioToolbox/AudioToolbox.h>
                        \\
                    ),
                    .target = target,
                    .optimize = optimize,
                    .default_init = true,
                });
                if (macos_sdk_path) |sdk| {
                    translator.addSystemFrameworkPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "System", "Library", "Frameworks" }) });
                }
                module.addImport("c", translator.mod);
            }
            module.addCSourceFile(.{ .file = b.path("src/platform/wio/macos.m"), .flags = &.{ "-fobjc-arc", "-Wno-deprecated-declarations" } });
            if (macos_sdk_path) |sdk| {
                module.addSystemFrameworkPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "System", "Library", "Frameworks" }) });
                module.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "usr", "include" }) });
                module.addLibraryPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "usr", "lib" }) });
            }
            module.linkFramework("Cocoa", .{});
        },
        .linux, .openbsd, .netbsd, .freebsd, .dragonfly, .illumos => {
            if (target.result.abi.isAndroid()) {
                if (b.lazyImport(@This(), "translate_c")) |translate_c| {
                    const translate_c_dep = b.dependency("translate_c", .{});
                    const translator: translate_c.Translator = .init(translate_c_dep, .{
                        .c_source_file = b.addWriteFiles().add("wio_cimport.c",
                            \\#include <jni.h>
                            \\#include <android/log.h>
                            \\#include <android/input.h>
                            \\#include <android/native_window_jni.h>
                            \\#include <EGL/egl.h>
                            \\#include <vulkan/vulkan.h>
                            \\#include <vulkan/vulkan_android.h>
                            \\#define _Nullable
                            \\#include <aaudio/AAudio.h>
                            \\
                        ),
                        .target = target,
                        .optimize = optimize,
                        .default_init = true,
                    });
                    module.addImport("c", translator.mod);
                }
                module.linkSystemLibrary("android", .{});
                module.linkSystemLibrary("log", .{});
            } else {
                var cimport: std.ArrayList(u8) = .empty;
                if (enable_x11) {
                    try cimport.appendSlice(b.allocator,
                        \\#include <X11/Xlib.h>
                        \\#include <X11/Xatom.h>
                        \\#include <X11/Xutil.h>
                        \\#include <X11/XKBlib.h>
                        \\#include <X11/extensions/Xrandr.h>
                        \\#include <X11/extensions/Xfixes.h>
                        \\#include <X11/Xcursor/Xcursor.h>
                        \\#include <GL/glx.h>
                        \\
                    );
                }
                if (enable_wayland) {
                    if (!system_integration) {
                        try cimport.appendSlice(b.allocator,
                            \\#include <wayland-client-core.h>
                            \\extern uint32_t (*wio_wl_proxy_get_version)(struct wl_proxy *);
                            \\extern struct wl_proxy *(*wio_wl_proxy_marshal_flags)(struct wl_proxy *, uint32_t, const struct wl_interface *, uint32_t, uint32_t, ...);
                            \\extern int (*wio_wl_proxy_add_listener)(struct wl_proxy *, void (**)(void), void *);
                            \\extern void (*wio_wl_proxy_destroy)(struct wl_proxy *);
                            \\extern void (*wio_wl_proxy_set_user_data)(struct wl_proxy *, void *);
                            \\extern void *(*wio_wl_proxy_get_user_data)(struct wl_proxy *);
                            \\#define wl_proxy_get_version wio_wl_proxy_get_version
                            \\#define wl_proxy_marshal_flags wio_wl_proxy_marshal_flags
                            \\#define wl_proxy_add_listener wio_wl_proxy_add_listener
                            \\#define wl_proxy_destroy wio_wl_proxy_destroy
                            \\#define wl_proxy_set_user_data wio_wl_proxy_set_user_data
                            \\#define wl_proxy_get_user_data wio_wl_proxy_get_user_data
                            \\#include <wayland-protocol.c>
                            \\
                        );
                    }
                    try cimport.appendSlice(b.allocator,
                        \\#include <viewporter-protocol.c>
                        \\#include <fractional-scale-v1-protocol.c>
                        \\#include <text-input-unstable-v3-protocol.c>
                        \\#include <tablet-v2-protocol.c>
                        \\#include <primary-selection-unstable-v1-protocol.c>
                        \\#include <cursor-shape-v1-protocol.c>
                        \\#include <pointer-constraints-unstable-v1-protocol.c>
                        \\#include <relative-pointer-unstable-v1-protocol.c>
                        \\#include <pointer-gestures-unstable-v1-protocol.c>
                        \\#include <xdg-activation-v1-protocol.c>
                        \\#include <wayland-client-protocol.h>
                        \\#include <viewporter-client-protocol.h>
                        \\#include <fractional-scale-v1-client-protocol.h>
                        \\#include <text-input-unstable-v3-client-protocol.h>
                        \\#include <tablet-v2-client-protocol.h>
                        \\#include <primary-selection-unstable-v1-client-protocol.h>
                        \\#include <cursor-shape-v1-client-protocol.h>
                        \\#include <pointer-constraints-unstable-v1-client-protocol.h>
                        \\#include <relative-pointer-unstable-v1-client-protocol.h>
                        \\#include <pointer-gestures-unstable-v1-client-protocol.h>
                        \\#include <xdg-activation-v1-client-protocol.h>
                        \\#include <xkbcommon/xkbcommon.h>
                        \\#include <xkbcommon/xkbcommon-compose.h>
                        \\#include <libdecor.h>
                        \\#include <wayland-egl.h>
                        \\#include <EGL/egl.h>
                        \\
                    );
                }
                if (b.lazyImport(@This(), "translate_c")) |translate_c| {
                    const translate_c_dep = b.dependency("translate_c", .{});
                    const translator: translate_c.Translator = .init(translate_c_dep, .{
                        .c_source_file = b.addWriteFiles().add("wio_cimport.c", cimport.items),
                        .target = target,
                        .optimize = optimize,
                        .default_init = true,
                    });
                    const unix_headers = try b.dependencyLazy("wio_unix_headers", .{});
                    translator.addIncludePath(unix_headers.path("include"));
                    module.addImport("c", translator.mod);
                }
                if (system_integration) {
                    if (enable_x11) {
                        module.linkSystemLibrary("x11", .{});
                        module.linkSystemLibrary("xrandr", .{});
                        module.linkSystemLibrary("xfixes", .{});
                        module.linkSystemLibrary("xcursor", .{});
                    }
                    if (enable_wayland) {
                        module.linkSystemLibrary("wayland-client", .{});
                        module.linkSystemLibrary("xkbcommon", .{});
                        module.linkSystemLibrary("libdecor-0", .{});
                    }
                }
            }
        },
        .haiku => {
            if (b.lazyImport(@This(), "translate_c")) |translate_c| {
                const translate_c_dep = b.dependency("translate_c", .{});
                const translator: translate_c.Translator = .init(translate_c_dep, .{
                    .c_source_file = b.addWriteFiles().add("wio_cimport.c",
                        \\#include <GL/osmesa.h>
                        \\
                    ),
                    .target = target,
                    .optimize = optimize,
                    .default_init = true,
                });
                module.addImport("c", translator.mod);
            }
            module.addCSourceFile(.{ .file = b.path("src/platform/wio/haiku.cpp") });
            module.link_libcpp = true;
            module.linkSystemLibrary("be", .{});
            module.linkSystemLibrary("game", .{});
        },
        else => {
            if (target.result.cpu.arch.isWasm()) {
                module.export_symbol_names = &.{
                    "wioLoop",
                    "wioEvent",
                    "wioClipboardResize",
                    "wioClipboardText",
                };
            }
        },
    }
    return module;
}
