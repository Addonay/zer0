//! zer0 desktop UI foundation.
pub const desktop = @import("desktop.zig");
pub const cozmic = @import("cozmic");
pub const wuffs = @import("wuffs");
pub const wio = @import("wio");
/// High-level platform capabilities facade (displays/monitors, system theme,
/// power, locale, multi-MIME clipboard, multi-click, keyboard/mouse/pen state).
pub const platform = struct {
    pub const DisplayId = wio.DisplayId;
    pub const invalid_display_id = wio.invalid_display_id;
    pub const DisplayRect = wio.DisplayRect;
    pub const DisplayOrientation = wio.DisplayOrientation;
    pub const DisplayMode = wio.DisplayMode;
    pub const DisplayHdr = wio.DisplayHdr;
    pub const DisplayChangeKind = wio.DisplayChangeKind;
    pub const DisplayChange = wio.DisplayChange;
    pub const DisplayInfo = wio.DisplayInfo;
    pub const DisplayList = wio.DisplayList;
    pub const SystemTheme = wio.SystemTheme;
    pub const PowerState = wio.PowerState;
    pub const PowerInfo = wio.PowerInfo;
    pub const TextInputPurpose = wio.TextInputPurpose;
    pub const ScrollSource = wio.ScrollSource;
    pub const ScrollMeta = wio.ScrollMeta;
    pub const MousePosition = wio.MousePosition;
    pub const MouseButtons = wio.MouseButtons;
    pub const Modifiers = wio.Modifiers;
    pub const KeyboardState = wio.KeyboardState;
    pub const MultiClickTracker = wio.MultiClickTracker;
    pub const PenId = wio.PenId;
    pub const PenTool = wio.PenTool;
    pub const PenEventKind = wio.PenEventKind;
    pub const PenEvent = wio.PenEvent;
    pub const ClipboardTarget = wio.ClipboardTarget;
    pub const ClipboardItem = wio.ClipboardItem;
    pub const ClipboardData = wio.ClipboardData;
    pub const ClipboardUpdate = wio.ClipboardUpdate;
    pub const ClipboardProvider = wio.ClipboardProvider;
    pub const ClipboardStore = wio.ClipboardStore;
    pub const getDisplays = wio.getDisplays;
    pub const getPrimaryDisplayId = wio.getPrimaryDisplayId;
    pub const getSystemTheme = wio.getSystemTheme;
    pub const getPowerInfo = wio.getPowerInfo;
    pub const getPreferredLocales = wio.getPreferredLocales;
    pub const freeStringList = wio.freeStringList;
    pub const isKeyDown = wio.isKeyDown;
    pub const getModifiers = wio.getModifiers;
    pub const getKeyboardState = wio.getKeyboardState;
    pub const getMouseButtons = wio.getMouseButtons;
    pub const getMousePosition = wio.getMousePosition;
    pub const getLastClickCount = wio.getLastClickCount;
    pub const getLastScrollMeta = wio.getLastScrollMeta;
    pub const setDoubleClickConfig = wio.setDoubleClickConfig;
};
const geo = @import("geometry.zig");
pub const core = @import("core/root.zig");
pub const utils = @import("utils/root.zig");
pub const reactive = @import("reactive/root.zig");
pub const ui = @import("ui/root.zig");
pub const motion = @import("motion/root.zig");
pub const scene = @import("scene/root.zig");
/// Compatibility namespace. Generic tooling lives in gpu.spirv.
pub const spirv = struct {
    pub const spec = gpu.spirv.spec;
    pub const types = gpu.spirv.types;
    pub const module = gpu.spirv.module;
    pub const validator = gpu.spirv.validator;
    pub const reflect = gpu.spirv.reflect;
    pub const disasm = gpu.spirv.disasm;
    pub const Op = gpu.spirv.Op;
    pub const Capability = gpu.spirv.Capability;
    pub const ExecutionModel = gpu.spirv.ExecutionModel;
    pub const StorageClass = gpu.spirv.StorageClass;
    pub const Decoration = gpu.spirv.Decoration;
    pub const BuiltIn = gpu.spirv.BuiltIn;
    pub const GlslStd450 = gpu.spirv.GlslStd450;
    pub const ModuleBuilder = gpu.spirv.ModuleBuilder;
    pub const ModuleReflection = gpu.spirv.ModuleReflection;
    pub const shaders = @import("renderer/shaders.zig");
};
pub const gpu = @import("gpu");
pub const renderer = @import("renderer/root.zig");
pub const app = @import("app.zig");
pub const hmr = @import("hmr/root.zig");

/// Zero-boilerplate unified app entrypoint for both normal executables (`.hmr = false`)
/// and live Hot Module Reload guests (`.hmr = true`).
///
/// Usage:
/// ```zig
/// pub const main = zer0.entry(MyApp, .{ .title = "My App", .width = 800, .height = 600 });
/// ```
pub fn entry(comptime App: type, comptime options: hmr.ExportOptions) fn (@import("std").process.Init) anyerror!void {
    const std = @import("std");
    const builtin = @import("builtin");
    const Holder = struct {
        comptime {
            if (builtin.output_mode == .Lib) {
                hmr.exportApp(App, options);
            }
        }
        fn main(init: std.process.Init) anyerror!void {
            if (builtin.output_mode == .Exe) {
                var args = init.minimal.args.iterate();
                _ = args.next();
                var smoke = false;
                var trace = false;
                while (args.next()) |arg| {
                    if (std.mem.eql(u8, arg, "--smoke")) {
                        smoke = true;
                    } else if (std.mem.eql(u8, arg, "--trace")) {
                        trace = true;
                    } else {
                        return error.UnknownOption;
                    }
                }
                try app.runWindow(App, init.gpa, init.io, .{
                    .title = options.title,
                    .width = options.width,
                    .height = options.height,
                    .transparent = options.transparent,
                    .custom_chrome = options.custom_chrome,
                    .escape_quits = options.escape_quits,
                    .frame_limit = if (smoke) 3 else null,
                    .trace = trace,
                    .clear_color = .{
                        .r = options.clear_r,
                        .g = options.clear_g,
                        .b = options.clear_b,
                        .a = options.clear_a,
                    },
                });
            }
        }
    };
    return Holder.main;
}
pub const Point = geo.Point;
pub const Size = geo.Size;
pub const Rect = geo.Rect;
pub const Text = @import("text.zig").Text;
pub const Center = @import("layout.zig").Center;
pub const Spring = @import("motion.zig").Spring;
pub const SurfaceEvent = @import("desktop.zig").Event;
pub const SurfaceOptions = @import("desktop.zig").Options;
pub const runSurface = @import("desktop.zig").run;
test {
    _ = geo;
    _ = core;
    _ = utils;
    _ = reactive;
    _ = ui;
    _ = motion;
    _ = scene;
    _ = spirv;
    _ = renderer;
    _ = app;
    _ = @import("app_routing_test.zig");
    _ = @import("app_structural_test.zig");
    _ = @import("app_audit_test.zig");
    _ = @import("app_api_breadth_test.zig");
    _ = @import("platform_input_test.zig");
    _ = @import("hmr_test.zig");
    _ = Text;
    _ = Center;
    _ = Spring;
    _ = gpu;
    _ = wio;
}
