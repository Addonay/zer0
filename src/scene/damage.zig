//! Damage region tracking supporting conservative union of previous & new ink
//! bounds, filter-halo expansion for backdrop blur intersections (spec/45-render-plan.md),
//! unknown-ink full-redraw fallback, nonpreserved swapchain policy, and separate
//! `pixels_recomputed` vs `pixels_presented` accounting.
const std = @import("std");
const geometry = @import("geometry.zig");

pub const DamagePlan = struct {
    full_redraw: bool,
    recompute_rect: geometry.Rect,
    present_rect: geometry.Rect,
    pixels_recomputed: u64,
    pixels_presented: u64,
};

pub const DamageTracker = struct {
    allocator: std.mem.Allocator,
    regions: std.ArrayList(geometry.Rect) = .empty,
    force_full_redraw: bool = false,
    swapchain_preserved: bool = true,

    pub fn init(allocator: std.mem.Allocator) DamageTracker {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *DamageTracker) void {
        self.regions.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn clear(self: *DamageTracker) void {
        self.regions.clearRetainingCapacity();
        self.force_full_redraw = false;
    }

    pub fn addMoved(self: *DamageTracker, prev_ink: geometry.InkBounds, next_ink: geometry.InkBounds) !void {
        if (prev_ink.unknown or next_ink.unknown) {
            self.force_full_redraw = true;
            return;
        }
        const u = prev_ink.unionWith(next_ink);
        if (u.rect.size.width > 0 and u.rect.size.height > 0) {
            try self.regions.append(self.allocator, u.rect);
        }
    }

    /// Expand damage when moving ink intersects an expanded backdrop-blur input
    /// footprint (movement 10px outside border still invalidates blur!).
    pub fn propagateBackdropBlur(self: *DamageTracker, panel_rect: geometry.Rect, sigma_logical: f64, scale: f64) !void {
        if (self.force_full_redraw) return;
        const halo = geometry.InkBounds.blurHaloPx(sigma_logical, scale);
        const expanded_input = panel_rect.inset(@import("../core/root.zig").geometry.Insets.all(-halo));
        var hit = false;
        for (self.regions.items) |r| {
            const inter = r.intersect(expanded_input) orelse continue;
            if (inter.size.width > 0 and inter.size.height > 0) {
                hit = true;
                break;
            }
        }
        if (hit) {
            try self.regions.append(self.allocator, expanded_input);
        }
    }

    pub fn resolve(self: *const DamageTracker, viewport_px: geometry.Rect) DamagePlan {
        const full_pixels = areaPx(viewport_px);
        if (self.force_full_redraw) {
            return .{
                .full_redraw = true,
                .recompute_rect = viewport_px,
                .present_rect = viewport_px,
                .pixels_recomputed = full_pixels,
                .pixels_presented = full_pixels,
            };
        }
        if (self.regions.items.len == 0) {
            return .{
                .full_redraw = !self.swapchain_preserved,
                .recompute_rect = if (self.swapchain_preserved) geometry.Rect.zero else viewport_px,
                .present_rect = if (self.swapchain_preserved) geometry.Rect.zero else viewport_px,
                .pixels_recomputed = if (self.swapchain_preserved) 0 else full_pixels,
                .pixels_presented = if (self.swapchain_preserved) 0 else full_pixels,
            };
        }
        var u = geometry.InkBounds.fromRect(self.regions.items[0]);
        for (self.regions.items[1..]) |r| u = u.unionWith(geometry.InkBounds.fromRect(r));
        const clipped = u.rect.intersect(viewport_px) orelse geometry.Rect.zero;
        const recomputed = if (!self.swapchain_preserved) full_pixels else areaPx(clipped);
        return .{
            .full_redraw = !self.swapchain_preserved,
            .recompute_rect = if (!self.swapchain_preserved) viewport_px else clipped,
            .present_rect = viewport_px, // Final copy can be full-screen even for small damage.
            .pixels_recomputed = recomputed,
            .pixels_presented = full_pixels,
        };
    }

    fn areaPx(r: geometry.Rect) u64 {
        if (r.size.width <= 0 or r.size.height <= 0) return 0;
        const w: u64 = @intFromFloat(@ceil(r.size.width));
        const h: u64 = @intFromFloat(@ceil(r.size.height));
        return w *| h;
    }
};

test "damage tracker expands blur halos, disables fine damage on unknown ink, and distinguishes nonpreserved swapchains" {
    var dt = DamageTracker.init(std.testing.allocator);
    defer dt.deinit();
    const vp = geometry.Rect.init(0, 0, 2880, 1800);
    const panel = geometry.Rect.init(500, 500, 720, 240);
    // Card moves 10 px outside panel right edge — still inside 48 px halo (sigma=8, scale=2)!
    try dt.addMoved(
        geometry.InkBounds.fromRect(geometry.Rect.init(1230, 520, 40, 40)),
        geometry.InkBounds.fromRect(geometry.Rect.init(1235, 520, 40, 40)),
    );
    try dt.propagateBackdropBlur(panel, 8.0, 2.0);
    const plan = dt.resolve(vp);
    try std.testing.expect(!plan.full_redraw);
    try std.testing.expect(plan.recompute_rect.origin.x <= 452.1); // expanded left by 48 px
    try std.testing.expect(plan.pixels_recomputed < plan.pixels_presented);

    // Nonpreserved swapchain forces full redraw.
    dt.swapchain_preserved = false;
    try std.testing.expect(dt.resolve(vp).full_redraw);

    // Unknown ink disables fine damage even on preserved swapchain.
    dt.swapchain_preserved = true;
    try dt.addMoved(geometry.InkBounds.unknown_bounds, geometry.InkBounds.fromRect(panel));
    try std.testing.expect(dt.resolve(vp).full_redraw);
}
