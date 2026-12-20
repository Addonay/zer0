//! zer0 desktop UI foundation.
const geo = @import("geometry.zig");
pub const core = @import("core/root.zig");
pub const utils = @import("utils/root.zig");
pub const reactive = @import("reactive/root.zig");
pub const ui = @import("ui/root.zig");
pub const motion = @import("motion/root.zig");
pub const scene = @import("scene/root.zig");
pub const spirv = @import("spirv/root.zig");
pub const gpu = @import("gpu/root.zig");
pub const renderer = @import("renderer/root.zig");
pub const app = @import("app.zig");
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
    _ = Text;
    _ = Center;
    _ = Spring;
    _ = @import("gpu/root.zig");
}
