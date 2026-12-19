//! High-precision linear premultiplied CPU visual oracle implementing
//! `spec/15-rendering.md` and `spec/45-render-plan.md`:
//! - Renders isolated opacity groups offscreen so two overlapping opaque red
//!   children inside a 0.5-opacity group over black produce 0.5 linear red
//!   (catching the classic per-child 0.75 bug!).
//! - Executes exact separable truncated Gaussian blur with edge clamping for
//!   impulse/stripe profile verification.
const std = @import("std");
const color_space = @import("color_space.zig");
const geometry = @import("geometry.zig");
const paint_record = @import("paint_record.zig");
const blur_plan = @import("blur_plan.zig");

pub const Surface = struct {
    allocator: std.mem.Allocator,
    width: u32,
    height: u32,
    pixels: []color_space.LinearPremul,

    pub fn init(allocator: std.mem.Allocator, width: u32, height: u32, clear_color: color_space.LinearPremul) !Surface {
        const count = @as(usize, width) * @as(usize, height);
        const pixels = try allocator.alloc(color_space.LinearPremul, count);
        @memset(pixels, clear_color);
        return .{ .allocator = allocator, .width = width, .height = height, .pixels = pixels };
    }

    pub fn deinit(self: *Surface) void {
        self.allocator.free(self.pixels);
        self.* = undefined;
    }

    pub fn clear(self: *Surface, col: color_space.LinearPremul) void {
        @memset(self.pixels, col);
    }

    pub fn get(self: *const Surface, x: u32, y: u32) color_space.LinearPremul {
        const cx = @min(x, self.width - 1);
        const cy = @min(y, self.height - 1);
        return self.pixels[@as(usize, cy) * self.width + cx];
    }

    pub fn set(self: *Surface, x: u32, y: u32, col: color_space.LinearPremul) void {
        if (x >= self.width or y >= self.height) return;
        self.pixels[@as(usize, y) * self.width + x] = col;
    }

    pub fn blendRect(
        self: *Surface,
        rect: geometry.Rect,
        radii: geometry.CornerRadii,
        src: color_space.LinearPremul,
        mode: color_space.BlendMode,
    ) void {
        const x0: u32 = @intFromFloat(@max(0.0, @floor(rect.origin.x)));
        const y0: u32 = @intFromFloat(@max(0.0, @floor(rect.origin.y)));
        const x1: u32 = @intFromFloat(@min(@as(f32, @floatFromInt(self.width)), @ceil(rect.right())));
        const y1: u32 = @intFromFloat(@min(@as(f32, @floatFromInt(self.height)), @ceil(rect.bottom())));
        const rr: geometry.RoundedRect = .{ .rect = rect, .radii = radii };
        const has_radii = !radii.isZero();

        var y = y0;
        while (y < y1) : (y += 1) {
            var x = x0;
            while (x < x1) : (x += 1) {
                if (has_radii) {
                    const cx = @as(f32, @floatFromInt(x)) + 0.5;
                    const cy = @as(f32, @floatFromInt(y)) + 0.5;
                    if (!rr.containsPoint(geometry.Point.init(cx, cy))) continue;
                }
                const idx = @as(usize, y) * self.width + x;
                self.pixels[idx] = color_space.blend(mode, src, self.pixels[idx]);
            }
        }
    }

    pub fn compositeFrom(self: *Surface, layer: *const Surface, opacity: f32, mode: color_space.BlendMode) void {
        const n = @min(self.pixels.len, layer.pixels.len);
        for (0..n) |i| {
            const src = layer.pixels[i].scaleAlpha(opacity);
            self.pixels[i] = color_space.blend(mode, src, self.pixels[i]);
        }
    }

    /// Separable truncated Gaussian blur with window-edge clamping (`spec/17-effects.md`).
    pub fn applyGaussianBlur(self: *Surface, sigma_px: f64) !void {
        const kernel = try blur_plan.gaussianKernel(self.allocator, sigma_px);
        defer self.allocator.free(kernel.weights);
        if (kernel.radius == 0) return;

        var temp = try Surface.init(self.allocator, self.width, self.height, color_space.LinearPremul.transparent);
        defer temp.deinit();
        const r: isize = @intCast(kernel.radius);
        const w: isize = @intCast(self.width);
        const h: isize = @intCast(self.height);

        // Horizontal pass.
        var y: isize = 0;
        while (y < h) : (y += 1) {
            var x: isize = 0;
            while (x < w) : (x += 1) {
                var acc: color_space.LinearPremul = .{};
                var k: isize = -r;
                while (k <= r) : (k += 1) {
                    const sx: u32 = @intCast(std.math.clamp(x + k, 0, w - 1));
                    const wt = kernel.weights[@intCast(k + r)];
                    const px = self.get(sx, @intCast(y));
                    acc.r += px.r * wt;
                    acc.g += px.g * wt;
                    acc.b += px.b * wt;
                    acc.a += px.a * wt;
                }
                temp.set(@intCast(x), @intCast(y), acc);
            }
        }

        // Vertical pass back into `self`.
        y = 0;
        while (y < h) : (y += 1) {
            var x: isize = 0;
            while (x < w) : (x += 1) {
                var acc: color_space.LinearPremul = .{};
                var k: isize = -r;
                while (k <= r) : (k += 1) {
                    const sy: u32 = @intCast(std.math.clamp(y + k, 0, h - 1));
                    const wt = kernel.weights[@intCast(k + r)];
                    const px = temp.get(@intCast(x), sy);
                    acc.r += px.r * wt;
                    acc.g += px.g * wt;
                    acc.b += px.b * wt;
                    acc.a += px.a * wt;
                }
                self.set(@intCast(x), @intCast(y), acc);
            }
        }
    }
};

const GroupFrame = struct {
    surface: Surface,
    opacity: f32,
};

/// Execute a flattened `PaintOp` stream with full group isolation into `dst`.
pub fn rasterize(allocator: std.mem.Allocator, dst: *Surface, ops: []const paint_record.PaintOp) !void {
    var stack: std.ArrayList(GroupFrame) = .empty;
    defer {
        for (stack.items) |*f| f.surface.deinit();
        stack.deinit(allocator);
    }

    for (ops) |op| {
        const target: *Surface = if (stack.items.len > 0)
            &stack.items[stack.items.len - 1].surface
        else
            dst;

        switch (op.kind) {
            .group_push => {
                const layer = try Surface.init(allocator, dst.width, dst.height, color_space.LinearPremul.transparent);
                try stack.append(allocator, .{ .surface = layer, .opacity = op.group_opacity });
            },
            .group_pop => {
                var frame = stack.pop() orelse continue;
                defer frame.surface.deinit();
                const parent: *Surface = if (stack.items.len > 0)
                    &stack.items[stack.items.len - 1].surface
                else
                    dst;
                parent.compositeFrom(&frame.surface, frame.opacity, .source_over);
            },
            .rect => target.blendRect(op.local_bounds, .zero, op.color, op.blend_mode),
            .rounded_rect => target.blendRect(op.local_bounds, op.radii, op.color, op.blend_mode),
            .backdrop_blur => try target.applyGaussianBlur(op.blur_sigma),
            else => {},
        }
    }
}

test "oracle renders overlapping opaque red inside 0.5 group as 0.5 linear red (not 0.75)" {
    const ids = @import("ids.zig");
    var surf = try Surface.init(std.testing.allocator, 32, 32, color_space.LinearPremul.black_opaque);
    defer surf.deinit();

    const tid = ids.TransformId.init(0, 1);
    const cid = ids.ClipId.init(0, 1);
    const eid = ids.EffectId.init(0, 1);
    const red = color_space.LinearPremul.fromLinearStraight(1, 0, 0, 1);
    const ops = [_]paint_record.PaintOp{
        .{ .kind = .group_push, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.zero, .ink_bounds = .{ .rect = geometry.Rect.zero }, .group_opacity = 0.5 },
        .{ .kind = .rect, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.init(4, 4, 16, 16), .ink_bounds = geometry.InkBounds.fromRect(geometry.Rect.init(4, 4, 16, 16)), .color = red },
        .{ .kind = .rect, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.init(8, 8, 16, 16), .ink_bounds = geometry.InkBounds.fromRect(geometry.Rect.init(8, 8, 16, 16)), .color = red },
        .{ .kind = .group_pop, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.zero, .ink_bounds = .{ .rect = geometry.Rect.zero }, .group_opacity = 0.5 },
    };
    try rasterize(std.testing.allocator, &surf, &ops);

    const single = surf.get(5, 5);
    const overlap = surf.get(12, 12);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), single.r, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), overlap.r, 1e-5);
}

test "oracle Gaussian blur of 1px vertical stripe is symmetric and clamps at edges" {
    var surf = try Surface.init(std.testing.allocator, 33, 5, color_space.LinearPremul.black_opaque);
    defer surf.deinit();
    for (0..5) |y| surf.set(16, @intCast(y), color_space.LinearPremul.white_opaque);
    try surf.applyGaussianBlur(2.0);
    const left = surf.get(13, 2).r;
    const right = surf.get(19, 2).r;
    const center = surf.get(16, 2).r;
    try std.testing.expectApproxEqAbs(left, right, 1e-5);
    try std.testing.expect(center > left and left > 0);
}
