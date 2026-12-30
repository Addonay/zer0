//! zer0 core foundation: domain types, math, geometry, time, identity,
//! versioning, and visual primitives shared by every higher layer.
pub const math = @import("math.zig");
pub const fixed = @import("fixed.zig");
pub const vec = @import("vec.zig");
pub const geometry = @import("geometry.zig");
pub const units = @import("units.zig");
pub const range = @import("range.zig");
pub const ids = @import("ids.zig");
pub const version = @import("version.zig");
pub const time = @import("time.zig");
pub const flags = @import("flags.zig");
pub const color = @import("color.zig");
pub const easing = @import("easing.zig");
pub const bezier = @import("bezier.zig");
pub const edit = @import("edit.zig");
pub const keys = @import("keys.zig");
pub const table = @import("table.zig");

pub const Point = geometry.Point;
pub const Size = geometry.Size;
pub const Rect = geometry.Rect;
pub const Insets = geometry.Insets;
pub const Transform2D = geometry.Transform2D;
pub const Scale = units.Scale;
pub const Dp = units.Dp;
pub const Px = units.Px;
pub const Duration = time.Duration;
pub const Instant = time.Instant;

test {
    @import("std").testing.refAllDecls(@This());
}
