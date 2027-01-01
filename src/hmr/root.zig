//! Hot reload: the app runs as a library in a window of this program, which
//! loads it again when it was compiled anew and gives it back its state.
const std = @import("std");
const platform_mod = @import("../app/platform.zig");

pub const state = @import("state.zig");
pub const abi = @import("abi.zig");
pub const loader = @import("loader.zig");
pub const watcher = @import("watcher.zig");
pub const diagnostics = @import("diagnostics.zig");
pub const error_overlay = @import("error_overlay.zig");
pub const host = @import("host.zig");

pub const StateBag = state.StateBag;
pub const StateWriter = state.StateWriter;
pub const StateReader = state.StateReader;
pub const OpaqueAction = abi.OpaqueAction;
pub const GuestVTable = abi.GuestVTable;
pub const GuestModule = loader.GuestModule;
pub const FileWatcher = watcher.FileWatcher;
pub const HostConfig = host.HostConfig;
pub const HmrStats = host.HmrStats;
pub const HmrHostApp = host.HmrHostApp;
pub const DiagnosticKind = diagnostics.DiagnosticKind;
pub const HmrDiagnostic = diagnostics.HmrDiagnostic;
pub const DiagnosticList = diagnostics.DiagnosticList;
pub const ErrorOverlayState = error_overlay.ErrorOverlayState;

/// Open the window the app asks for and keep it up to date.
pub fn runHmrHost(
    init: *const std.process.Init,
    config: HostConfig,
    overrides: struct {
        frame_limit: ?usize = null,
        trace: bool = false,
    },
) !void {
    var ctx: host.InitCtx = .{ .process = init, .config = config };
    const first = try HmrHostApp.startFirst(init.gpa, ctx);
    ctx.guest = first;

    var hints: abi.WindowHints = undefined;
    first.module.vtable.window_hints(first.app, &hints);
    const title = try init.gpa.dupe(u8, hints.title);
    defer init.gpa.free(title);
    try platform_mod.runWindowWith(HmrHostApp, init.gpa, init.io, ctx, .{
        .title = title,
        .width = hints.width,
        .height = hints.height,
        .custom_chrome = hints.custom_chrome,
        .escape_quits = hints.escape_quits,
        .transparent = hints.transparent,
        .blur_behind = hints.blur_behind,
        .corner_radius = hints.corner_radius,
        .linear_blending = hints.linear_blending,
        .inspector = hints.inspector,
        .frame_limit = overrides.frame_limit,
        .trace = overrides.trace,
        .clear_color = hints.clear_color,
    });
}
