const std = @import("std");
const gpu_build = @import("gpu");

pub fn build(b: *std.Build) !void {
    @setEvalBranchQuota(10_000);
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const system_fonts = b.option(bool, "system-libs", "Load system FreeType and HarfBuzz at runtime") orelse (target.result.os.tag == .linux);
    const gpu_debug = b.option(bool, "gpu-debug", "GPU validation");
    const options: LibraryOptions = .{
        .target = target,
        .optimize = optimize,
        .system_fonts = system_fonts,
        .gpu_debug = gpu_debug,
    };
    const lib = b.addModule("zer0", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    const gpu = addLibraryImports(b, lib, options);

    // zer0 does not re-export its dependencies: not as modules here, and not as
    // names in `src/root.zig`. A project that needs one depends on it itself, as
    // the examples do.
    const project: Project = .{
        .b = b,
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "zer0", .module = lib },
            .{ .name = "gpu", .module = gpu },
            .{ .name = "wuffz", .module = lib.import_table.get("wuffz").? },
        },
    };

    // The library with its engine in sight, for hot reload and for the probes
    // and tests that look inside. Nothing outside this file can get at it.
    const open_lib = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    var open_options = options;
    open_options.hosted = true;
    const inside: Project = .{
        .b = b,
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "zer0", .module = open_lib },
            .{ .name = "gpu", .module = addLibraryImports(b, open_lib, open_options) },
            .{ .name = "wuffz", .module = open_lib.import_table.get("wuffz").? },
        },
    };

    const check = b.step("check", "Compile everything, and run the quick tests");
    const test_all = b.step("test", "Run the library and hot reload tests");
    // The library without its engine: what an app is compiled against when the
    // window is in another program. It compiles in a moment.
    const guest = b.addModule("zer0_guest", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    guest.addOptions("build_options", buildOptions(b, open_options));
    const reload_host = b.addExecutable(.{
        .name = "zer0-hmr-host",
        .root_module = inside.module("src/hmr/host_main.zig"),
    });
    b.installArtifact(reload_host);
    check.dependOn(&reload_host.step);

    addExamples(project, check);
    addProbes(inside, check);

    const tests = b.addTest(.{
        .name = "zer0",
        .root_module = lib,
        .test_runner = .{ .path = b.path("src/tests/runner.zig"), .mode = .simple },
        .filters = b.option(
            []const []const u8,
            "test-filter",
            "Only library tests with this in their name",
        ) orelse &.{},
    });
    const run_tests = b.addRunArtifact(tests);
    run_tests.addPassthruArgs();
    const test_lib = b.step("test-lib", "Run only the zer0 library tests");
    test_lib.dependOn(&run_tests.step);
    test_all.dependOn(test_lib);
    check.dependOn(&tests.step);

    // Pixel goldens: harness apps rendered by Vulkan offscreen, compared with
    // PNGs (`ZER0_UPDATE_GOLDENS=1` rewrites them). Skipped without a driver.
    const goldens = b.addTest(.{
        .name = "goldens",
        .root_module = inside.module("src/tests/goldens.zig"),
    });
    const run_goldens = b.addRunArtifact(goldens);
    run_goldens.setCwd(b.path("."));
    run_goldens.has_side_effects = true;
    b.step(
        "test-goldens",
        "Compare rendered frames with the PNG goldens (Vulkan, e.g. lavapipe)",
    ).dependOn(&run_goldens.step);
    check.dependOn(&goldens.step);

    // The spec's reference models (spec/checks), which import nothing of zer0.
    const contracts = b.addTest(.{
        .name = "contracts",
        .root_module = project.module("spec/checks/contracts.zig"),
    });
    b.step("test-contracts", "Run the specification's reference-model checks")
        .dependOn(&b.addRunArtifact(contracts).step);
    check.dependOn(&contracts.step);

    const bench = b.addExecutable(.{
        .name = "zer0-bench",
        .root_module = project.module("src/probes/bench.zig"),
    });
    const install_bench = b.addInstallArtifact(bench, .{});
    const run_bench = b.addRunArtifact(bench);
    run_bench.step.dependOn(&install_bench.step);
    run_bench.addPassthruArgs();
    b.step("bench", "Time the frames of a few apps, best with -Doptimize=fast")
        .dependOn(&run_bench.step);
    check.dependOn(&bench.step);

    // The documentation, for work on zer0 itself: it is not part of the package.
    if (b.dep_prefix.len == 0) {
        check.dependOn(@import("docs/build.zig").addSteps(b, target, optimize, lib));
    }

    const regression = b.addExecutable(.{
        .name = "hmr-regression",
        .root_module = inside.module("src/probes/hmr_regression.zig"),
    });
    check.dependOn(&regression.step);
    const run_regression = b.addRunArtifact(regression);
    for ([_][]const u8{
        "guest_v1", "guest_v2", "guest_v3_migrated", "guest_v4_failing", "guest_v5_hooks",
    }) |name| {
        const fixture = addGuest(b, guest, name, project.module(
            b.fmt("src/hmr/fixtures/{s}.zig", .{name}),
        ));
        run_regression.addFileArg(fixture.getEmittedBin());
        check.dependOn(&fixture.step);
    }
    const test_hmr = b.step("test-hmr", "Reload a library into a running app, and look at what it keeps");
    test_hmr.dependOn(&run_regression.step);
    test_all.dependOn(test_hmr);
}

/// What the programs in this repository are built with.
const Project = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
    imports: []const std.Build.Module.Import,

    fn module(self: Project, source: []const u8) *std.Build.Module {
        return self.b.createModule(.{
            .root_source_file = self.b.path(source),
            .target = self.target,
            .optimize = self.optimize,
            .imports = self.imports,
        });
    }

    /// A program with a step that runs it.
    fn program(
        self: Project,
        name: []const u8,
        step: []const u8,
        about: []const u8,
        root: *std.Build.Module,
    ) *std.Build.Step.Compile {
        const b = self.b;
        const exe = b.addExecutable(.{ .name = name, .root_module = root });
        const run = b.addRunArtifact(exe);
        run.addPassthruArgs();
        b.step(step, about).dependOn(&run.step);
        return exe;
    }
};

/// The programs of `examples`.
const example_names = [_]struct {
    name: []const u8,
    /// Has a shader in `examples/shaders`.
    shader: bool = false,
    /// A folder with a `main.zig`, not one file.
    folder: bool = false,
}{
    .{ .name = "afterglow", .shader = true },
    .{ .name = "counter" },
    .{ .name = "controls" },
    .{ .name = "interact" },
    .{ .name = "quick-open" },
    .{ .name = "liquid-glass", .shader = true },
    .{ .name = "animations", .shader = true },
    .{ .name = "transitions", .shader = true },
    .{ .name = "titlebar" },
    .{ .name = "editor" },
    .{ .name = "node-editor" },
    .{ .name = "windows" },
    .{ .name = "widgets", .folder = true },
    .{ .name = "gallery" },
    .{ .name = "desktop" },
    .{ .name = "motion-lab" },
    .{ .name = "document", .folder = true },
    .{ .name = "drawing", .shader = true },
    .{ .name = "strata", .folder = true },
};

fn addExamples(project: Project, check: *std.Build.Step) void {
    const b = project.b;
    const examples = b.step("examples", "Build and install the examples");
    for (example_names) |spec| {
        const source = if (spec.folder)
            b.fmt("examples/{s}/main.zig", .{spec.name})
        else
            b.fmt("examples/{s}.zig", .{spec.name});
        const root = project.module(source);
        if (spec.shader) addShader(project, root, spec.name);
        const exe = project.program(
            b.fmt("zer0-{s}", .{spec.name}),
            b.fmt("run-{s}", .{spec.name}),
            b.fmt("Run {s}", .{spec.name}),
            root,
        );
        examples.dependOn(&b.addInstallArtifact(exe, .{}).step);
        check.dependOn(&exe.step);
        if (std.mem.eql(u8, spec.name, "afterglow")) {
            const run = b.addRunArtifact(exe);
            run.addPassthruArgs();
            b.step("run", "Run Afterglow, an example").dependOn(&run.step);
        }
        for ([_][]const u8{ "counter", "controls", "strata" }) |name| {
            if (!std.mem.eql(u8, spec.name, name)) continue;
            const live = addHotReload(b, .{ .app = exe });
            b.step(
                b.fmt("dev-{s}", .{name}),
                b.fmt("Run {s} and reload it when its source changes", .{name}),
            ).dependOn(&live.step);
        }
    }

    // The small examples share one executable, see `examples/small/main.zig`.
    const small = project.module("examples/small/main.zig");
    const exe = b.addExecutable(.{ .name = "zer0-small", .root_module = small });
    examples.dependOn(&b.addInstallArtifact(exe, .{}).step);
    for (@import("examples/small/names.zig").all) |name| {
        const run = b.addRunArtifact(exe);
        run.addArg(name);
        run.addPassthruArgs();
        b.step(b.fmt("run-{s}", .{name}), b.fmt("Run {s}", .{name})).dependOn(&run.step);
    }
    const small_tests = b.addRunArtifact(b.addTest(.{
        .name = "small-example-tests",
        .root_module = small,
    }));
    b.step("test-small", "Run the tests kept in the small examples")
        .dependOn(&small_tests.step);
    check.dependOn(&small_tests.step);

    // The document editor keeps its model and tests in the example itself.
    const document = b.addTest(.{
        .name = "document-tests",
        .root_module = project.module("examples/document/main.zig"),
    });
    const document_tests = b.addRunArtifact(document);
    b.step("test-document", "Run the tests of the document editor")
        .dependOn(&document_tests.step);
    check.dependOn(&document_tests.step);
}

/// Compile a shader for the graphics card. The program embeds it by the name of
/// its file: `@embedFile("afterglow.spv")`.
fn addShader(project: Project, root: *std.Build.Module, name: []const u8) void {
    const b = project.b;
    const shader = b.addObject(.{
        .name = b.fmt("zer0-{s}-shader", .{name}),
        .root_module = b.createModule(.{
            .root_source_file = b.path(b.fmt("examples/shaders/{s}.zig", .{name})),
            .target = b.resolveTargetQuery(.{
                .cpu_arch = .spirv32,
                .os_tag = .vulkan,
                .abi = .none,
                .ofmt = .spirv,
                .cpu_model = .{ .explicit = &std.Target.spirv.cpu.vulkan_v1_2 },
            }),
            .optimize = if (project.optimize == .debug) .fast else project.optimize,
            .strip = true,
        }),
        .use_llvm = false,
        .use_lld = false,
    });
    root.addAnonymousImport(b.fmt("{s}.spv", .{name}), .{
        .root_source_file = shader.getEmittedBin(),
    });
}

/// Programs that look at one part of the engine, by hand or from `scripts`.
fn addProbes(inside: Project, check: *std.Build.Step) void {
    const b = inside.b;
    for ([_]struct { file: []const u8, step: []const u8, about: []const u8, installed: bool }{
        .{
            .file = "motion",
            .step = "run-motion-probe",
            .about = "Run the motion-routing probe",
            .installed = true,
        },
        .{
            .file = "os_probe",
            .step = "os-probe",
            .about = "Open one zer0.os window and print its events",
            .installed = true,
        },
        .{
            .file = "dbus_probe",
            .step = "dbus-probe",
            .about = "Run zer0's D-Bus end-to-end probe",
            .installed = true,
        },
        .{
            .file = "a11y_probe",
            .step = "a11y-probe",
            .about = "Run zer0's AT-SPI2 client probe",
            .installed = true,
        },
        .{
            .file = "chrome",
            .step = "test-chrome",
            .about = "Open a transparent window on the active display",
            .installed = false,
        },
        .{
            .file = "platform_probe",
            .step = "test-platform",
            .about = "Show what the desktop says: displays, theme, power, clipboard",
            .installed = false,
        },
        .{
            .file = "vulkan_regression",
            .step = "test-vulkan",
            .about = "Run native Vulkan pixel-readback regression suite",
            .installed = false,
        },
    }) |spec| {
        const exe = inside.program(
            probeName(b, spec.file),
            spec.step,
            spec.about,
            inside.module(b.fmt("src/probes/{s}.zig", .{spec.file})),
        );
        if (spec.installed) b.installArtifact(exe);
        check.dependOn(&exe.step);
    }
}

/// `os_probe` is `zer0-os-probe`, and `motion` is `zer0-motion-probe`.
fn probeName(b: *std.Build, file: []const u8) []const u8 {
    const name = b.fmt("zer0-{s}", .{file});
    std.mem.replaceScalar(u8, @constCast(name), '_', '-');
    return if (std.mem.endsWith(u8, name, "-probe")) name else b.fmt("{s}-probe", .{name});
}

pub const LibraryOptions = struct {
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
    /// Load FreeType and HarfBuzz from the system instead of building them.
    system_fonts: bool,
    gpu_debug: ?bool = null,
    /// Its windows are those of the program it lives in: a web page, or the
    /// host of hot reload.
    hosted: bool = false,
};

/// Give `lib` (`src/root.zig`) what it imports: its packages, its options and
/// its shaders. Returns the `gpu` module it uses.
pub fn addLibraryImports(b: *std.Build, lib: *std.Build.Module, options: LibraryOptions) *std.Build.Module {
    const target = options.target;
    const optimize = options.optimize;
    const gpu_dep = if (options.gpu_debug) |gd|
        b.dependency("gpu", .{ .target = target, .optimize = optimize, .@"gpu-debug" = gd })
    else
        b.dependency("gpu", .{ .target = target, .optimize = optimize });
    const gpu_module = gpu_dep.module("gpu");
    lib.addImport("gpu", gpu_module);
    // Pictures are decoded on a thread, which a page does not have.
    const web = target.result.cpu.arch.isWasm();
    if (!web) for ([_][]const u8{ "wuffz", "zvg" }) |name| {
        lib.addImport(name, b.dependency(name, .{ .target = target, .optimize = optimize }).module(name));
    };
    lib.addImport("zafi", b.dependency("zafi", .{ .target = target, .optimize = optimize }).module("zafi"));
    // Bitmap emoji need libpng, which needs setjmp, which WebAssembly lacks.
    lib.addImport("cozmic", b.dependency("cozmic", .{
        .target = target,
        .optimize = optimize,
        .@"system-libs" = options.system_fonts,
        .@"color-bitmaps" = !web,
    }).module("cozmic"));
    lib.addOptions("build_options", buildOptions(b, options));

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
        .{ .import_name = "spv_ui_material_foil_frag", .file = "src/renderer/shaders/ui.zig", .stage = "ui_material_foil_frag" },
        .{ .import_name = "spv_fullscreen_vert", .file = "src/renderer/shaders/standalone.zig", .stage = "fullscreen_vert" },
        .{ .import_name = "spv_solid_color_frag", .file = "src/renderer/shaders/standalone.zig", .stage = "solid_color_frag" },
        .{ .import_name = "spv_rounded_rect_frag", .file = "src/renderer/shaders/standalone.zig", .stage = "rounded_rect_frag" },
        .{ .import_name = "spv_textured_quad_frag", .file = "src/renderer/shaders/standalone.zig", .stage = "textured_quad_frag" },
        .{ .import_name = "spv_blur_frag", .file = "src/renderer/shaders/standalone.zig", .stage = "blur_frag" },
        .{ .import_name = "spv_foil_frag", .file = "src/renderer/shaders/standalone.zig", .stage = "foil_frag" },
    };
    // WebGL has shaders of its own and finds them by these, which is all that
    // stands in for the SPIR-V there. See `shaders/glsl.zig`.
    const stand_ins = if (web) b.addWriteFiles() else null;
    for (zer0_shader_specs) |s| {
        if (stand_ins) |files| {
            lib.addAnonymousImport(s.import_name, .{ .root_source_file = files.add(s.import_name, s.stage) });
            continue;
        }
        gpu_build.addZigShaderImport(b, lib, s.import_name, .{
            .name = b.fmt("zer0-{s}", .{s.stage}),
            .root_source_file = b.path(s.file),
            .optimize = optimize,
            .stage = s.stage,
        });
    }
    return gpu_module;
}

fn buildOptions(b: *std.Build, options: LibraryOptions) *std.Build.Step.Options {
    const out = b.addOptions();
    out.addOption(?bool, "debug", options.gpu_debug);
    out.addOption(bool, "validate_non_fatal", false);
    out.addOption(bool, "bundled_fonts", !options.system_fonts);
    out.addOption(bool, "hosted", options.hosted);
    return out;
}

pub const HotReloadOptions = struct {
    /// The program as it is built otherwise. Its `main` is used as it is.
    app: *std.Build.Step.Compile,
    /// zer0, from `b.dependency`.
    zer0: ?*std.Build.Dependency = null,
    /// A folder with compiled shaders to load again when they change.
    shaders: ?[]const u8 = null,
    /// For the `zig build` that runs in the background, such as the options
    /// this one was called with.
    build_args: []const []const u8 = &.{},
};

/// Run an app in a window that stays when its source changes: the app is
/// compiled again and takes its place, and its fields keep their values.
///
/// ```zig
/// const zer0 = @import("zer0");
///
/// const live = zer0.addHotReload(b, .{ .app = exe, .zer0 = dependency });
/// b.step("dev", "Run, and reload when the source changes").dependOn(&live.step);
/// ```
pub fn addHotReload(b: *std.Build, options: HotReloadOptions) *std.Build.Step.Run {
    const source = options.app.root_module;
    const owner = if (options.zer0) |dependency| dependency.builder else b;
    const lib = owner.modules.get("zer0").?;
    const guest = owner.modules.get("zer0_guest").?;

    const app = b.createModule(.{
        .root_source_file = source.root_source_file,
        .target = source.resolved_target,
        .optimize = source.optimize,
    });
    var imports = source.import_table.iterator();
    while (imports.next()) |import| {
        const module = import.value_ptr.*;
        app.addImport(import.key_ptr.*, if (module == lib) guest else module);
    }
    const library = addGuest(b, guest, options.app.name, app);
    const install = b.addInstallArtifact(library, .{});
    const step_name = b.fmt("hot-{s}", .{options.app.name});
    b.step(step_name, b.fmt("Compile {s} to be reloaded", .{options.app.name}))
        .dependOn(&install.step);

    const run = b.addRunArtifact(hostOf(owner));
    run.step.dependOn(&install.step);
    run.addArgs(&.{
        "--lib",        b.fmt("zig-out/lib/{s}", .{library.out_filename}),
        "--zig",        b.graph.zig_exe,
        "--build-step", step_name,
    });
    for (options.build_args) |arg| run.addArgs(&.{ "--build-arg", arg });
    if (options.shaders) |folder| run.addArgs(&.{ "--watch-spv", folder });
    if (source.optimize != null and source.optimize.? != .debug) run.addArg("--no-incremental");
    run.addPassthruArgs();
    return run;
}

/// An app as the library `hmr/host.zig` loads.
fn addGuest(
    b: *std.Build,
    guest: *std.Build.Module,
    name: []const u8,
    app: *std.Build.Module,
) *std.Build.Step.Compile {
    app.addImport("zer0", guest);
    const entry = b.addWriteFiles().add("zer0_guest.zig",
        \\comptime {
        \\    @import("zer0").engine.exportMain(@import("app").main);
        \\}
        \\
    );
    return b.addLibrary(.{
        .name = b.fmt("{s}-hot", .{name}),
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = entry,
            .target = app.resolved_target,
            .optimize = app.optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "app", .module = app },
                .{ .name = "zer0", .module = guest },
            },
        }),
    });
}

/// The program with the window.
fn hostOf(zer0: *std.Build) *std.Build.Step.Compile {
    for (zer0.install_tls.step.dependencies.items) |step| {
        const install = step.cast(std.Build.Step.InstallArtifact) orelse continue;
        if (std.mem.eql(u8, install.artifact.name, "zer0-hmr-host")) return install.artifact;
    }
    @panic("zer0-hmr-host is not built");
}
