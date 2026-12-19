//! Logical (`Dp`) and physical (`Px`) lengths plus the backing scale that
//! converts between them. Mixing units is a type error by construction.
const std = @import("std");
const geo = @import("geometry.zig");

/// Device-independent logical length.
pub const Dp = struct {
    value: f32,

    pub const zero: Dp = .{ .value = 0 };

    pub fn init(value: f32) Dp {
        return .{ .value = value };
    }

    pub fn add(a: Dp, b: Dp) Dp {
        return .{ .value = a.value + b.value };
    }

    pub fn sub(a: Dp, b: Dp) Dp {
        return .{ .value = a.value - b.value };
    }

    pub fn mul(a: Dp, factor: f32) Dp {
        return .{ .value = a.value * factor };
    }

    pub fn div(a: Dp, divisor: f32) Dp {
        return .{ .value = a.value / divisor };
    }

    pub fn neg(a: Dp) Dp {
        return .{ .value = -a.value };
    }

    pub fn clamp(a: Dp, lo: Dp, hi: Dp) Dp {
        return .{ .value = std.math.clamp(a.value, lo.value, hi.value) };
    }

    pub fn eql(a: Dp, b: Dp) bool {
        return a.value == b.value;
    }
};

/// Physical device pixels.
pub const Px = struct {
    value: f32,

    pub const zero: Px = .{ .value = 0 };

    pub fn init(value: f32) Px {
        return .{ .value = value };
    }

    pub fn add(a: Px, b: Px) Px {
        return .{ .value = a.value + b.value };
    }

    pub fn sub(a: Px, b: Px) Px {
        return .{ .value = a.value - b.value };
    }

    pub fn mul(a: Px, factor: f32) Px {
        return .{ .value = a.value * factor };
    }

    pub fn div(a: Px, divisor: f32) Px {
        return .{ .value = a.value / divisor };
    }

    pub fn neg(a: Px) Px {
        return .{ .value = -a.value };
    }

    pub fn eql(a: Px, b: Px) bool {
        return a.value == b.value;
    }
};

/// Physical pixels per logical point on each axis. Display servers can report
/// fractional scales and independent axes, so this is not a single number.
pub const Scale = struct {
    x: f32 = 1,
    y: f32 = 1,

    pub const one: Scale = .{};

    pub fn uniform(value: f32) Scale {
        return .{ .x = value, .y = value };
    }

    pub fn init(x: f32, y: f32) Scale {
        return .{ .x = x, .y = y };
    }

    /// Derive the scale from a logical and a physical size.
    pub fn fromSizes(logical: geo.Size, physical: geo.Size) Scale {
        return .{
            .x = if (logical.width == 0) 1 else physical.width / logical.width,
            .y = if (logical.height == 0) 1 else physical.height / logical.height,
        };
    }

    pub fn isValid(self: Scale) bool {
        return self.x > 0 and self.y > 0 and std.math.isFinite(self.x) and std.math.isFinite(self.y);
    }

    pub fn pxX(self: Scale, dp: Dp) Px {
        return .{ .value = dp.value * self.x };
    }

    pub fn pxY(self: Scale, dp: Dp) Px {
        return .{ .value = dp.value * self.y };
    }

    pub fn dpX(self: Scale, px: Px) Dp {
        return .{ .value = px.value / self.x };
    }

    pub fn dpY(self: Scale, px: Px) Dp {
        return .{ .value = px.value / self.y };
    }

    /// Round to the nearest device pixel and return logical coordinates.
    pub fn snapX(self: Scale, dp: Dp) Dp {
        return .{ .value = @round(dp.value * self.x) / self.x };
    }

    pub fn snapY(self: Scale, dp: Dp) Dp {
        return .{ .value = @round(dp.value * self.y) / self.y };
    }

    pub fn toPhysicalSize(self: Scale, size: geo.Size) geo.Size {
        return .{ .width = size.width * self.x, .height = size.height * self.y };
    }

    pub fn toLogicalSize(self: Scale, size: geo.Size) geo.Size {
        return .{ .width = size.width / self.x, .height = size.height / self.y };
    }

    pub fn toPhysicalPoint(self: Scale, p: geo.Point) geo.Point {
        return .{ .x = p.x * self.x, .y = p.y * self.y };
    }

    pub fn toLogicalPoint(self: Scale, p: geo.Point) geo.Point {
        return .{ .x = p.x / self.x, .y = p.y / self.y };
    }

    pub fn toPhysicalRect(self: Scale, r: geo.Rect) geo.Rect {
        return .{ .origin = self.toPhysicalPoint(r.origin), .size = self.toPhysicalSize(r.size) };
    }

    pub fn toLogicalRect(self: Scale, r: geo.Rect) geo.Rect {
        return .{ .origin = self.toLogicalPoint(r.origin), .size = self.toLogicalSize(r.size) };
    }
};

test "logical and physical units do not mix accidentally" {
    const s = Scale.init(1.5, 2);
    const length = Dp.init(10);
    try std.testing.expect(s.pxX(length).eql(Px.init(15)));
    try std.testing.expect(s.pxY(length).eql(Px.init(20)));
    try std.testing.expect(s.dpX(Px.init(15)).eql(length));
    try std.testing.expect(!Dp.init(3).eql(Dp.init(4)));
}

test "fractional scales snap shared edges consistently" {
    const s = Scale.uniform(1.25);
    const a = s.snapX(Dp.init(5.3));
    const b = s.snapX(Dp.init(5.3 + 3));
    try std.testing.expect(@abs(a.value * s.x - @round(a.value * s.x)) < 1e-6);
    try std.testing.expect(@abs(b.value * s.x - @round(b.value * s.x)) < 1e-6);
    const size = s.toPhysicalSize(.{ .width = 100, .height = 50 });
    try std.testing.expectEqual(@as(f32, 125), size.width);
    try std.testing.expectEqual(@as(f32, 50), s.toLogicalSize(size).height);
}
