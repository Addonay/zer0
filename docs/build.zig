//! The documentation steps, for `build.zig` at the root of the repository.
const std = @import("std");
const root = @import("../build.zig");

/// Adds `docs`, `docs-site`, `docs-inline` and `test-demos`. Returns the last,
/// for `check`.
pub fn addSteps(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.Optimize, lib: *std.Build.Module) *std.Build.Step {
    const demo_tests = b.addRunArtifact(b.addTest(.{ .name = "demo-tests", .root_module = b.createModule(.{
        .root_source_file = b.path("docs/demos/all.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zer0", .module = lib }},
    }) }));
    const test_demos = b.step("test-demos", "Run every demo of the documentation site without a window");
    test_demos.dependOn(&demo_tests.step);

    const site = addSite(b);
    const install = b.addInstallDirectory(.{ .source_dir = site, .install_dir = .prefix, .install_subdir = "docs" });
    b.step("docs-site", "Build the documentation site into zig-out/docs").dependOn(&install.step);
    b.step("docs", "Build the documentation site and show it (-- --port 4173)").dependOn(serve(b, site));

    // Zig's own viewer for the comments in the source.
    const reference = b.addLibrary(.{ .name = "zer0", .root_module = lib }).getEmittedDocs();
    const install_reference = b.addInstallDirectory(.{ .source_dir = reference, .install_dir = .prefix, .install_subdir = "docs-inline" });
    const inline_docs = b.step("docs-inline", "Show the reference made from the comments in the source");
    inline_docs.dependOn(&install_reference.step);
    inline_docs.dependOn(serve(b, reference));
    return test_demos;
}

fn tool(b: *std.Build, comptime name: []const u8) *std.Build.Step.Run {
    return b.addRunArtifact(b.addExecutable(.{ .name = "docs-" ++ name, .root_module = b.createModule(.{
        .root_source_file = b.path("docs/gen/" ++ name ++ ".zig"),
        .target = b.graph.host,
        .optimize = .debug,
    }) }));
}

fn serve(b: *std.Build, dir: std.Build.LazyPath) *std.Build.Step {
    const run = tool(b, "serve");
    run.addDirectoryArg(dir);
    run.addPassthruArgs();
    run.stdio = .inherit;
    return &run.step;
}

/// The pages, the files they use, and the demos.
fn addSite(b: *std.Build) std.Build.LazyPath {
    // A copy of what the generator reads, so that it runs again when any of it
    // changes.
    const input = b.addWriteFiles();
    for ([_][]const u8{ "src", "docs/pages", "docs/demos" }) |dir| {
        _ = input.addCopyDirectory(b.path(dir), dir, .{ .include_extensions = &.{ ".zig", ".md", ".txt", ".html" } });
    }
    const gen = tool(b, "main");
    gen.addDirectoryArg(input.getDirectory());
    const pages = gen.addOutputDirectoryArg("pages");

    const site = b.addWriteFiles();
    _ = site.addCopyDirectory(pages, "", .{});
    _ = site.addCopyDirectory(b.path("docs/assets"), "", .{ .exclude_extensions = &.{".ttf"} });
    const module = addWeb(b).getEmittedBin();
    b.step("docs-wasm", "Build only the demos' WebAssembly module").dependOn(&b.addInstallFile(module, "docs/zer0.wasm").step);
    _ = site.addCopyFile(module, "zer0.wasm");
    return site.getDirectory();
}

/// The demos as one WebAssembly module.
fn addWeb(b: *std.Build) *std.Build.Step.Compile {
    const target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .wasi, .cpu_features_add = std.Target.wasm.featureSet(&.{ .simd128, .bulk_memory }) });
    const optimize: std.builtin.Optimize = .small;
    const lib = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = target, .optimize = optimize, .link_libc = true });
    const gpu = root.addLibraryImports(b, lib, .{
        .target = target,
        .optimize = optimize,
        .wuffs = b.createModule(.{ .root_source_file = b.path("src/images/root.zig"), .target = target, .optimize = optimize }),
        .system_fonts = false,
    });
    adaptTextLibraries(b, lib.import_table.get("cozmic").?);
    adaptLayout(b, lib.import_table.get("zafi").?);

    const demos = b.createModule(.{
        .root_source_file = b.path("docs/demos/all.zig"),
        .imports = &.{.{ .name = "zer0", .module = lib }},
    });
    const host = b.addExecutable(.{ .name = "zer0-docs", .root_module = b.createModule(.{
        .root_source_file = b.path("docs/web/host.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .strip = true,
        .imports = &.{
            .{ .name = "zer0", .module = lib },
            .{ .name = "gpu", .module = gpu },
            .{ .name = "demos", .module = demos },
        },
    }) });
    host.root_module.addAnonymousImport("sans.ttf", .{ .root_source_file = b.path("docs/assets/fonts/sans.ttf") });
    host.root_module.addAnonymousImport("mono.ttf", .{ .root_source_file = b.path("docs/assets/fonts/mono.ttf") });
    host.wasi_exec_model = .reactor;
    host.rdynamic = true;
    host.stack_size = 4 * 1024 * 1024;
    return host;
}

/// HarfBuzz and FreeType, as cozmic builds them, expect threads and setjmp.
fn adaptTextLibraries(b: *std.Build, cozmic: *std.Build.Module) void {
    for ([_][]const u8{ "freetype", "harfbuzz" }) |name| {
        if (cozmic.import_table.get(name)) |module| adaptLinked(b, module);
    }
}

fn adaptLinked(b: *std.Build, binding: *std.Build.Module) void {
    for (binding.link_objects.items) |object| {
        const library = switch (object) {
            .other_step => |step| step,
            else => continue,
        };
        const module = library.root_module;
        if (std.mem.eql(u8, library.name, "cozmic_harfbuzz")) {
            module.addCMacro("HB_NO_MT", "1");
            // Its stand-in for errno clashes with the C library's own.
            for (module.c_macros.items, 0..) |macro, i| if (std.mem.startsWith(u8, macro, "-DHB_NO_ERRNO")) {
                _ = module.c_macros.orderedRemove(i);
                break;
            };
        } else if (std.mem.eql(u8, library.name, "cozmic_freetype")) {
            module.include_dirs.insert(b.graph.arena, 0, .{ .path = b.path("docs/web/libc") }) catch @panic("OOM");
            for (module.c_macros.items) |*macro| if (std.mem.startsWith(u8, macro.*, "-DFT_CONFIG_OPTIONS_H")) {
                macro.* = "-DFT_CONFIG_OPTIONS_H=<zer0_ftoption.h>";
            };
        }
    }
}

/// zafi keeps a pointer in 64 bits and takes it back without a cast, which a
/// 32-bit target refuses. Build a copy with the cast.
fn adaptLayout(b: *std.Build, zafi: *std.Build.Module) void {
    const file = "src/style/compact_length.zig";
    const wrong = "@ptrFromInt(self.bits & payload_mask)";
    const right = "@ptrFromInt(@as(usize, @intCast(self.bits & payload_mask)))";
    const from = zafi.owner;
    const root_dir = from.root;
    const path = b.pathJoin(&.{ root_dir.sub_path, file });
    const source = root_dir.root_dir.handle.readFileAlloc(b.graph.io, path, b.graph.arena, .limited(1 << 20)) catch @panic("cannot read zafi");
    if (std.mem.find(u8, source, wrong) == null) return; // Fixed there.
    const copy = b.addWriteFiles();
    _ = copy.addCopyDirectory(from.path("src"), "src", .{ .exclude_extensions = &.{"compact_length.zig"} });
    _ = copy.add(file, std.mem.replaceOwned(u8, b.graph.arena, source, wrong, right) catch @panic("OOM"));
    zafi.root_source_file = copy.getDirectory().path(b, "src/root.zig");
}
