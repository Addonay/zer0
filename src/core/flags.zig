//! Enum sets and zer0's invalidation categories.
const std = @import("std");

/// Re-exported with a shorter name. Handles non-exhaustive enums and gaps.
pub fn EnumSet(comptime E: type) type {
    return std.enums.EnumSet(E);
}

/// The narrowest conservative description of work a change requires.
pub const Dirty = enum {
    /// Style inputs that do not affect measurement.
    style,
    /// Text shaping or font fallback.
    text,
    /// Intrinsic size may have changed.
    measure,
    /// Children need placement again.
    layout,
    /// Paint records or GPU instances.
    paint,
    /// Transform, clip or opacity composition.
    composite,
    /// Hit-test geometry.
    hit,
    /// Accessibility tree.
    semantics,
    /// Visibility or occlusion.
    visibility,
    /// Dependencies or subscriptions changed.
    subscription,
    /// External resources, images or fonts.
    resource,
};

pub const DirtySet = EnumSet(Dirty);

pub const Phase = enum {
    build,
    measure,
    layout,
    paint,
    composite,
    present,
};

pub const PhaseSet = EnumSet(Phase);

/// A dirty mask plus the scope it applies to. The scope is a caller-defined
/// handle, usually a mount or window identity.
pub const Invalidation = struct {
    dirty: DirtySet = .empty,
    scope: ?u64 = null,

    pub fn add(self: *Invalidation, what: Dirty) void {
        self.dirty.insert(what);
    }

    pub fn needs(self: Invalidation, what: Dirty) bool {
        return self.dirty.contains(what);
    }

    pub fn isEmpty(self: Invalidation) bool {
        return self.dirty.count() == 0;
    }

    pub fn merge(a: Invalidation, b: Invalidation) Invalidation {
        return .{
            .dirty = a.dirty.unionWith(b.dirty),
            .scope = if (a.scope) |s| s else b.scope,
        };
    }

    /// Whether any change affects geometry, and therefore hit testing.
    pub fn touchesGeometry(self: Invalidation) bool {
        return self.needs(.measure) or self.needs(.layout) or self.needs(.hit);
    }

    /// Whether a repaint is required.
    pub fn touchesPaint(self: Invalidation) bool {
        return self.needs(.paint) or self.needs(.composite) or self.needs(.text) or self.needs(.style);
    }
};

test "enum sets hold independent flags" {
    var set = DirtySet.empty;
    try std.testing.expectEqual(@as(usize, 0), set.count());
    set.insert(.layout);
    set.insert(.paint);
    set.insert(.layout);
    try std.testing.expectEqual(@as(usize, 2), set.count());
    try std.testing.expect(set.contains(.layout));
    set.remove(.layout);
    try std.testing.expect(!set.contains(.layout));
    try std.testing.expect(set.contains(.paint));

    const other = DirtySet.initOne(.semantics);
    const both = set.unionWith(other);
    try std.testing.expectEqual(@as(usize, 2), both.count());
}

test "invalidation merges and classifies" {
    var a = Invalidation{ .scope = 7 };
    a.add(.layout);
    var b = Invalidation{ .scope = 9 };
    b.add(.paint);
    const merged = Invalidation.merge(a, b);
    try std.testing.expectEqual(@as(?u64, 7), merged.scope);
    try std.testing.expect(merged.touchesGeometry());
    try std.testing.expect(merged.touchesPaint());
    try std.testing.expect(!merged.isEmpty());

    var text_only = Invalidation{};
    text_only.add(.text);
    try std.testing.expect(!text_only.touchesGeometry());
    try std.testing.expect(text_only.touchesPaint());
}
