//! Subtree presentation context inherited down the mount tree without turning
//! views into a global service locator (spec/51-composition.md).
const std = @import("std");
const ids = @import("../../ui/ids.zig");
const style_tokens = @import("../../ui/style_tokens.zig");

pub const TextDirection = enum(u8) { ltr, rtl };
pub const ContrastMode = enum(u8) { normal, high };
pub const MotionPreference = enum(u8) { full, reduced };

/// Inherited presentation values passed down a subtree.
pub const Presentation = struct {
    theme: ids.ThemeId = ids.ThemeId.invalid(),
    density: style_tokens.Density = .comfortable,
    direction: TextDirection = .ltr,
    contrast: ContrastMode = .normal,
    motion: MotionPreference = .full,
    font_scale: f32 = 1.0,
    locale: []const u8 = "en-US",
    read_only: bool = false,

    pub fn eql(a: Presentation, b: Presentation) bool {
        return a.theme.eql(b.theme) and
            a.density == b.density and
            a.direction == b.direction and
            a.contrast == b.contrast and
            a.motion == b.motion and
            a.font_scale == b.font_scale and
            std.mem.eql(u8, a.locale, b.locale) and
            a.read_only == b.read_only;
    }

    pub fn withTheme(self: Presentation, theme_id: ids.ThemeId) Presentation {
        var copy = self;
        copy.theme = theme_id;
        return copy;
    }

    pub fn withDensity(self: Presentation, density: style_tokens.Density) Presentation {
        var copy = self;
        copy.density = density;
        return copy;
    }

    pub fn withReducedMotion(self: Presentation, reduced: bool) Presentation {
        var copy = self;
        copy.motion = if (reduced) .reduced else .full;
        return copy;
    }

    pub fn withScale(self: Presentation, scale: f32) Presentation {
        var copy = self;
        copy.font_scale = @max(0.5, @min(scale, 4.0));
        return copy;
    }

    /// Combine application motion preference with OS reduced-motion setting
    /// (spec/46-membership.md).
    pub fn shouldReduceMotion(self: Presentation, os_reduced: bool) bool {
        return os_reduced or self.motion == .reduced;
    }
};

/// Stack of scoped presentation overrides used during view traversal.
pub const ContextStack = struct {
    allocator: std.mem.Allocator,
    stack: std.ArrayList(Presentation) = .empty,

    pub fn init(allocator: std.mem.Allocator, root: Presentation) !ContextStack {
        var stack: std.ArrayList(Presentation) = .empty;
        try stack.append(allocator, root);
        return .{ .allocator = allocator, .stack = stack };
    }

    pub fn deinit(self: *ContextStack) void {
        self.stack.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn current(self: *const ContextStack) Presentation {
        return self.stack.items[self.stack.items.len - 1];
    }

    pub fn push(self: *ContextStack, next: Presentation) !void {
        try self.stack.append(self.allocator, next);
    }

    pub fn pop(self: *ContextStack) void {
        std.debug.assert(self.stack.items.len > 1);
        _ = self.stack.pop();
    }
};

test "presentation context inherits, overrides per subtree, and combines motion prefs" {
    var cs = try ContextStack.init(std.testing.allocator, .{});
    defer cs.deinit();

    const t1 = ids.ThemeId.init(0, 1);
    try cs.push(cs.current().withTheme(t1).withDensity(.compact));
    try std.testing.expect(cs.current().theme.eql(t1));
    try std.testing.expectEqual(style_tokens.Density.compact, cs.current().density);
    try std.testing.expect(cs.current().shouldReduceMotion(true));
    try std.testing.expect(!cs.current().shouldReduceMotion(false));

    cs.pop();
    try std.testing.expect(!cs.current().theme.isValid());
    try std.testing.expectEqual(style_tokens.Density.comfortable, cs.current().density);
}
