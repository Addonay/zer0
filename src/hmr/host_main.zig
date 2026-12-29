//! Reusable `zer0` HMR dev host executable (`zer0-hmr-host`).
//!
//! Compiled ONCE with the full engine (`zer0.os`, Vulkan, `GpuRenderer`, Cozmic,
//! Zafi, Wuffs) and dynamically loads/reloads any lightweight guest `.so`
//! exported via `zer0.hmr.exportApp(...)`.
const std = @import("std");
const zer0 = @import("zer0");

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();

    var lib_path: ?[]const u8 = null;
    var watch_source: ?[]const u8 = null;
    var watch_spv_dir: ?[]const u8 = null;
    var zig_exe: ?[]const u8 = null;
    var build_step: ?[]const u8 = null;
    var build_args: [16][]const u8 = undefined;
    var build_args_len: usize = 0;
    var incremental = true;
    var debounce_ms: u32 = 15;
    var show_overlay = true;
    var verbose = true;
    var smoke = false;
    var trace = false;

    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--lib")) {
            lib_path = args.next() orelse return error.MissingArgValue;
        } else if (std.mem.eql(u8, arg, "--watch")) {
            watch_source = args.next() orelse return error.MissingArgValue;
        } else if (std.mem.eql(u8, arg, "--watch-spv")) {
            watch_spv_dir = args.next() orelse return error.MissingArgValue;
        } else if (std.mem.eql(u8, arg, "--zig")) {
            zig_exe = args.next() orelse return error.MissingArgValue;
        } else if (std.mem.eql(u8, arg, "--build-step")) {
            build_step = args.next() orelse return error.MissingArgValue;
        } else if (std.mem.eql(u8, arg, "--build-arg")) {
            const val = args.next() orelse return error.MissingArgValue;
            if (build_args_len < build_args.len) {
                build_args[build_args_len] = val;
                build_args_len += 1;
            }
        } else if (std.mem.eql(u8, arg, "--no-incremental")) {
            incremental = false;
        } else if (std.mem.eql(u8, arg, "--debounce")) {
            const raw = args.next() orelse return error.MissingArgValue;
            debounce_ms = try std.fmt.parseInt(u32, raw, 10);
        } else if (std.mem.eql(u8, arg, "--no-overlay")) {
            show_overlay = false;
        } else if (std.mem.eql(u8, arg, "--quiet")) {
            verbose = false;
        } else if (std.mem.eql(u8, arg, "--smoke")) {
            smoke = true;
        } else if (std.mem.eql(u8, arg, "--trace")) {
            trace = true;
        } else {
            std.debug.print("unknown option: {s}\n", .{arg});
            return error.UnknownOption;
        }
    }

    const lib = lib_path orelse {
        std.debug.print(
            "usage: zer0-hmr-host --lib <path.so> [--watch <src>] [--zig <zig>] [--build-step <step>] [--watch-spv <dir>] [--smoke] [--trace]\n",
            .{},
        );
        return error.MissingLibPath;
    };

    try zer0.hmr.runHmrHost(init, .{
        .lib_path = lib,
        .watch_source = watch_source,
        .watch_spv_dir = watch_spv_dir,
        .zig_exe = zig_exe,
        .build_step = build_step,
        .build_args = build_args[0..build_args_len],
        .incremental = incremental,
        .debounce_ms = debounce_ms,
        .show_overlay = show_overlay,
        .verbose = verbose,
    }, .{
        .frame_limit = if (smoke) 3 else null,
        .trace = trace,
    });
}
