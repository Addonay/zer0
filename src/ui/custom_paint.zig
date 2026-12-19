//! Custom paint leaf contract (`CanvasSpec`, `PaintList`, `PaintCommand`,
//! `HitTestResult`) allowing imperative drawing without blocking IO or leaked
//! closures in the renderer (spec/51-composition.md).
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");

pub const PaintCommand = union(enum) {
    fill_rect: struct { rect: core.geometry.Rect, color: core.color.Rgba, radius: f32 = 0 },
    stroke_rect: struct { rect: core.geometry.Rect, color: core.color.Rgba, width: f32 = 1 },
    line: struct { from: core.geometry.Point, to: core.geometry.Point, color: core.color.Rgba, width: f32 = 1 },
    push_clip: core.geometry.Rect,
    pop_clip,
};

/// Flat recording surface passed to custom canvas `record` callbacks.
pub const PaintList = struct {
    allocator: std.mem.Allocator,
    clip_bounds: core.geometry.Rect,
    scale: f32,
    commands: std.ArrayList(PaintCommand) = .empty,
    clip_depth: usize = 0,

    pub fn init(allocator: std.mem.Allocator, clip_bounds: core.geometry.Rect, scale: f32) PaintList {
        return .{ .allocator = allocator, .clip_bounds = clip_bounds, .scale = scale };
    }

    pub fn deinit(self: *PaintList) void {
        self.commands.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn fillRect(self: *PaintList, rect: core.geometry.Rect, color: core.color.Rgba, radius: f32) !void {
        try self.commands.append(self.allocator, .{ .fill_rect = .{ .rect = rect, .color = color, .radius = radius } });
    }

    pub fn strokeRect(self: *PaintList, rect: core.geometry.Rect, color: core.color.Rgba, width: f32) !void {
        try self.commands.append(self.allocator, .{ .stroke_rect = .{ .rect = rect, .color = color, .width = width } });
    }

    pub fn line(self: *PaintList, from: core.geometry.Point, to: core.geometry.Point, color: core.color.Rgba, width: f32) !void {
        try self.commands.append(self.allocator, .{ .line = .{ .from = from, .to = to, .color = color, .width = width } });
    }

    pub fn pushClip(self: *PaintList, rect: core.geometry.Rect) !void {
        try self.commands.append(self.allocator, .{ .push_clip = rect });
        self.clip_depth += 1;
    }

    pub fn popClip(self: *PaintList) !void {
        std.debug.assert(self.clip_depth > 0);
        try self.commands.append(self.allocator, .pop_clip);
        self.clip_depth -= 1;
    }
};

pub const HitTestResult = struct {
    hit: bool = false,
    logical_range_start: u64 = 0,
    logical_range_end: u64 = 0,
    mount: ids.MountId = ids.MountId.invalid(),
};

/// Pure callback bundle describing a custom-painted leaf node.
pub const CanvasSpec = struct {
    measure_fn: ?*const fn (ctx: ?*anyopaque, available: core.geometry.Size) core.geometry.Size = null,
    record_fn: ?*const fn (ctx: ?*anyopaque, paint: *PaintList) anyerror!void = null,
    hit_fn: ?*const fn (ctx: ?*anyopaque, local_pt: core.geometry.Point) HitTestResult = null,
    accessible_name: []const u8 = "",
    ctx: ?*anyopaque = null,
};

test "paint list records commands and tracks clip depth" {
    var list = PaintList.init(std.testing.allocator, core.geometry.Rect.init(0, 0, 200, 100), 2.0);
    defer list.deinit();

    try list.pushClip(core.geometry.Rect.init(10, 10, 80, 40));
    try list.fillRect(core.geometry.Rect.init(10, 10, 80, 40), core.color.Rgba.white, 4);
    try list.line(core.geometry.Point.init(0, 50), core.geometry.Point.init(200, 50), core.color.Rgba.black, 1);
    try list.popClip();

    try std.testing.expectEqual(@as(usize, 0), list.clip_depth);
    try std.testing.expectEqual(@as(usize, 4), list.commands.items.len);
}
