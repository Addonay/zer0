//! zer0 Hot Module Reload (HMR) subsystem:
//! - Comptime ABI-verified C-ABI guest/host boundary (`abi`, `guest.exportApp`).
//! - Host-owned `StateBag` with automatic comptime `Cell(T)` & POD field
//!   preservation + schema-change migration + optional `saveHmrState`/`loadHmrState`.
//! - Versioned `dlopen` loader (`GuestModule`) with safe transactional rollback.
//! - Zero-CPU Linux `inotify` watcher (`FileWatcher`) integrated into `wio.wait()`.
//! - Live SPIR-V shader hot reload + single-worker async `zig build` runner +
//!   in-window frosted-glass compile-error overlay & reload status toast.
const std = @import("std");
const platform_mod = @import("../app/platform.zig");
const runtime_mod = @import("../app/runtime.zig");

pub const state = @import("state.zig");
pub const abi = @import("abi.zig");
pub const guest = @import("guest.zig");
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
pub const ExportOptions = guest.ExportOptions;
pub const exportApp = guest.exportApp;
pub const GuestModule = loader.GuestModule;
pub const FileWatcher = watcher.FileWatcher;
pub const HostConfig = host.HostConfig;
pub const HmrStats = host.HmrStats;
pub const HmrHostApp = host.HmrHostApp;
pub const DiagnosticKind = diagnostics.DiagnosticKind;
pub const HmrDiagnostic = diagnostics.HmrDiagnostic;
pub const DiagnosticList = diagnostics.DiagnosticList;
pub const ErrorOverlayState = error_overlay.ErrorOverlayState;

/// Launch a native Linux Wayland/X11 window hosting a hot-reloadable guest `.so`.
/// Reads initial window hints (title, size, clear color, chrome flags) directly
/// from the guest's exported `GuestVTable`!
pub fn runHmrHost(
    init: std.process.Init,
    config: HostConfig,
    overrides: struct {
        frame_limit: ?usize = null,
        trace: bool = false,
    },
) !void {
    // Peek window hints from the guest `.so` before opening the OS window.
    var peek = try loader.GuestModule.load(init.gpa, config.lib_path, 0, null, null);
    const hints = peek.vtable.window_hints;
    const title_copy = try init.gpa.dupe(u8, hints.title());
    defer init.gpa.free(title_copy);
    const win_opts: runtime_mod.WindowOptions = .{
        .title = title_copy,
        .width = hints.width,
        .height = hints.height,
        .transparent = hints.transparent,
        .custom_chrome = hints.custom_chrome,
        .escape_quits = hints.escape_quits,
        .frame_limit = overrides.frame_limit,
        .trace = overrides.trace,
        .clear_color = .{
            .r = hints.clear_r,
            .g = hints.clear_g,
            .b = hints.clear_b,
            .a = hints.clear_a,
        },
    };
    peek.unload();

    try platform_mod.runWindowWith(HmrHostApp, init.gpa, init.io, host.InitCtx{
        .io = init.io,
        .config = config,
    }, win_opts);
}
