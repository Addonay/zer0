//! Ultra-lightweight `zer0` guest SDK root module (`zer0_guest`) for blazing-fast
//! HMR `.so` rebuilds.
//!
//! Lives at `src/guest_root.zig` alongside `src/root.zig` so all pure-Zig core
//! modules (`core`, `utils`, `reactive`, `ui`, `motion`, `scene`, `hmr`) live
//! inside the module path WITHOUT pulling in `gpu`, Vulkan, `wio` C translate-c,
//! FreeType/HarfBuzz, Wuffs, Zafi, or the 16 SPIR-V shader targets.
pub const core = @import("core/root.zig");
pub const utils = @import("utils/root.zig");
pub const reactive = @import("reactive/root.zig");
pub const motion = @import("motion/root.zig");
pub const scene = @import("scene/root.zig");

pub const ui = struct {
    pub const ids = @import("ui/ids.zig");
    pub const errors = @import("ui/errors.zig");
    pub const source_loc = @import("ui/source_loc.zig");
    pub const props = @import("ui/props.zig");
    pub const semantics = @import("ui/semantics.zig");
    pub const descriptor = @import("ui/descriptor.zig");
    pub const custom_paint = @import("ui/custom_paint.zig");
    pub const input_router = @import("ui/input_router.zig");
    pub const style_tokens = @import("ui/style_tokens.zig");
    pub const view = @import("ui/view.zig");
    pub const View = view.View;
    pub const Input = view.Input;
};

pub const wio = struct {
    pub const SystemTheme = enum(u8) { unknown = 0, light = 1, dark = 2 };
    pub const PenTool = enum(u8) { unknown = 0, pen = 1, eraser = 2, brush = 3, pencil = 4, airbrush = 5, finger = 6, mouse = 7, lens = 8 };
    pub const PenEventKind = enum(u8) { proximity_in = 0, proximity_out = 1, down = 2, up = 3, motion = 4, button_down = 5, button_up = 6 };
    pub const PenEvent = struct {
        pen_id: u32 = 0,
        tool: PenTool = .pen,
        kind: PenEventKind = .motion,
        x: f32 = 0,
        y: f32 = 0,
        pressure: f32 = 0,
        tilt_x: f32 = 0,
        tilt_y: f32 = 0,
        rotation: f32 = 0,
        distance: f32 = 0,
        button: u8 = 0,
        in_proximity: bool = false,
        tip_down: bool = false,
        eraser: bool = false,
    };
};

pub const app = struct {
    pub const dark_theme = ui.ids.ThemeId.init(0, 1);
    pub const light_theme = ui.ids.ThemeId.init(1, 1);

    pub const DragPhase = enum(u8) {
        begin,
        update,
        commit,
        cancel,
    };

    pub const DragEvent = struct {
        phase: DragPhase,
        gesture_id: u64,
        total_dx: f32,
        total_dy: f32,
        dx: f32,
        dy: f32,
    };

    pub const OsDropEvent = union(enum) {
        begin,
        position: core.geometry.Point,
        file: []const u8,
        text: []const u8,
        end,
    };

    pub const TouchEventKind = enum(u8) {
        down,
        move,
        up,
        cancel,
    };

    pub const TouchEvent = struct {
        id: u8,
        kind: TouchEventKind,
        position: core.geometry.Point,
    };

    pub const GestureEvent = union(enum) {
        zoom: f32,
        rotate: f32,
        commit,
        cancel,
    };

    pub const MotionRequest = struct {
        key: ui.ids.Key,
        channel: motion.ids.ChannelId,
        initial: f64,
        target: f64,
        params: motion.spring_params.SpringParams = motion.spring_presets.sheet,
        priority: motion.ids.SourcePriority = .transition,
        user_key: u64 = 0,
    };

    pub const WindowOptions = struct {
        transparent: bool = false,
        custom_chrome: bool = false,
        linear_blending: bool = true,
        system_fallback: bool = true,
        title: []const u8 = "zer0",
        app_id: [:0]const u8 = "zer0",
        width: u16 = 520,
        height: u16 = 400,
        min_width: ?u16 = null,
        min_height: ?u16 = null,
        max_width: ?u16 = null,
        max_height: ?u16 = null,
        resizable: bool = true,
        bordered: bool = true,
        always_on_top: bool = false,
        opacity: f32 = 1.0,
        accept_drops: bool = true,
        frame_limit: ?usize = null,
        trace: bool = false,
        reduce_motion: bool = false,
        escape_quits: bool = true,
        initial_motions: []const MotionRequest = &.{},
        clear_color: scene.color_space.LinearPremul = .{ .r = 0.014, .g = 0.017, .b = 0.026, .a = 1.0 },
    };

    /// Stubbed no-op in guest `.so` builds (only `main()` calls these when compiled as `.Exe`).
    pub fn runWindow(comptime _: type, _: anytype, _: anytype, _: WindowOptions) !void {}
    pub fn runWindowWith(comptime _: type, _: anytype, _: anytype, _: anytype, _: WindowOptions) !void {}
};

pub const hmr = struct {
    pub const abi = @import("hmr/abi.zig");
    pub const state = @import("hmr/state.zig");
    pub const guest = @import("hmr/guest.zig");
    pub const ExportOptions = guest.ExportOptions;
    pub const exportApp = guest.exportApp;
    pub const StateWriter = state.StateWriter;
    pub const StateReader = state.StateReader;
};

/// Zero-boilerplate unified app entrypoint (mirrors `zer0.entry` in `src/root.zig`
/// without pulling in Vulkan/Wio/Cozmic in lightweight guest `.so` builds).
pub fn entry(comptime App: type, comptime options: hmr.ExportOptions) fn (@import("std").process.Init) anyerror!void {
    const std = @import("std");
    const builtin = @import("builtin");
    const Holder = struct {
        comptime {
            if (builtin.output_mode == .Lib) {
                hmr.exportApp(App, options);
            }
        }
        fn main(_: std.process.Init) anyerror!void {}
    };
    return Holder.main;
}
