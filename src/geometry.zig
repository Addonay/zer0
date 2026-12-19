//! Compatibility re-export. Geometry lives in `core/geometry.zig`.
const core = @import("core/geometry.zig");

pub const Point = core.Point;
pub const Size = core.Size;
pub const Rect = core.Rect;
pub const Insets = core.Insets;
pub const Edges = core.Edges;
pub const Corners = core.Corners;
pub const Transform2D = core.Transform2D;
