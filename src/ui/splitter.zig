//! Multi-pane resizable split-view layout solver supporting weighted ratios,
//! minimum/maximum constraints, collapse snapping, reset defaults, and
//! deterministic container resize redistribution.
const std = @import("std");

pub const Orientation = enum(u8) { horizontal, vertical };

pub const PaneSpec = struct {
    min_size: f32 = 40.0,
    max_size: f32 = 1.0e9,
    default_ratio: f32 = 0.5,
    collapsible: bool = false,
    collapse_threshold: f32 = 24.0,
    priority: u8 = 0,
};

pub const PaneState = struct {
    spec: PaneSpec,
    size: f32 = 0,
    collapsed: bool = false,
    saved_size: f32 = 0,
};

pub const SplitView = struct {
    allocator: std.mem.Allocator,
    orientation: Orientation = .horizontal,
    divider_size: f32 = 4.0,
    panes: std.ArrayList(PaneState) = .empty,
    container_size: f32 = 0,

    pub fn init(allocator: std.mem.Allocator, orientation: Orientation, divider_size: f32) SplitView {
        return .{
            .allocator = allocator,
            .orientation = orientation,
            .divider_size = divider_size,
        };
    }

    pub fn deinit(self: *SplitView) void {
        self.panes.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn addPane(self: *SplitView, spec: PaneSpec) !usize {
        const idx = self.panes.items.len;
        try self.panes.append(self.allocator, .{ .spec = spec });
        return idx;
    }

    fn totalDividerSpace(self: *const SplitView) f32 {
        if (self.panes.items.len <= 1) return 0;
        return self.divider_size * @as(f32, @floatFromInt(self.panes.items.len - 1));
    }

    pub fn availableSpace(self: *const SplitView) f32 {
        return @max(0.0, self.container_size - self.totalDividerSpace());
    }

    /// Initialize or reset all pane sizes from their `default_ratio` weights.
    pub fn reset(self: *SplitView, container_size: f32) void {
        self.container_size = @max(0.0, container_size);
        const avail = self.availableSpace();
        var sum_ratio: f32 = 0;
        for (self.panes.items) |p| sum_ratio += @max(0.0, p.spec.default_ratio);
        if (sum_ratio <= 0) sum_ratio = @floatFromInt(@max(self.panes.items.len, 1));
        for (self.panes.items) |*p| {
            p.collapsed = false;
            const share = (@max(0.0, p.spec.default_ratio) / sum_ratio) * avail;
            p.size = std.math.clamp(share, p.spec.min_size, p.spec.max_size);
            p.saved_size = p.size;
        }
        self.reconcileOverflow(avail);
    }

    /// Proportionally adapt pane sizes when the outer container resizes.
    pub fn resizeContainer(self: *SplitView, new_size: f32) void {
        const clamped_new = @max(0.0, new_size);
        if (self.panes.items.len == 0) {
            self.container_size = clamped_new;
            return;
        }
        if (self.container_size <= 0) {
            self.reset(clamped_new);
            return;
        }
        self.container_size = clamped_new;
        const avail = self.availableSpace();
        var live_sum: f32 = 0;
        for (self.panes.items) |p| {
            if (!p.collapsed) live_sum += @max(0.0, p.size);
        }
        if (live_sum <= 0) {
            self.reset(clamped_new);
            return;
        }
        for (self.panes.items) |*p| {
            if (p.collapsed) {
                p.size = 0;
                continue;
            }
            const next = (p.size / live_sum) * avail;
            p.size = std.math.clamp(next, p.spec.min_size, p.spec.max_size);
        }
        self.reconcileOverflow(avail);
    }

    fn reconcileOverflow(self: *SplitView, avail: f32) void {
        var total: f32 = 0;
        for (self.panes.items) |p| total += p.size;
        var diff = avail - total;
        if (@abs(diff) < 0.01) return;

        // First pass: distribute slack among uncollapsed panes without violating bounds.
        var passes: usize = 0;
        while (@abs(diff) >= 0.01 and passes < 4) : (passes += 1) {
            var adjustable: usize = 0;
            for (self.panes.items) |p| {
                if (p.collapsed) continue;
                if ((diff > 0 and p.size < p.spec.max_size) or (diff < 0 and p.size > p.spec.min_size)) {
                    adjustable += 1;
                }
            }
            if (adjustable == 0) break;
            const share = diff / @as(f32, @floatFromInt(adjustable));
            var applied: f32 = 0;
            for (self.panes.items) |*p| {
                if (p.collapsed) continue;
                const candidate = std.math.clamp(p.size + share, p.spec.min_size, p.spec.max_size);
                applied += candidate - p.size;
                p.size = candidate;
            }
            if (@abs(applied) < 0.001) break;
            diff -= applied;
        }
    }

    /// Drag divider `divider_idx` (between pane `i` and pane `i+1`) by `delta_px`.
    /// Returns the actual applied delta after respecting min/max and collapse snap.
    pub fn dragDivider(self: *SplitView, divider_idx: usize, delta_px: f32) f32 {
        if (divider_idx + 1 >= self.panes.items.len or !std.math.isFinite(delta_px)) return 0;
        var left = &self.panes.items[divider_idx];
        var right = &self.panes.items[divider_idx + 1];
        const pair_total = left.size + right.size;

        // Handle collapsing left pane when dragged past threshold.
        const raw_left = left.size + delta_px;
        if (left.spec.collapsible and raw_left < left.spec.collapse_threshold) {
            if (!left.collapsed) {
                left.saved_size = @max(left.size, left.spec.min_size);
                left.collapsed = true;
            }
            const actual = -left.size;
            left.size = 0;
            right.collapsed = false;
            right.size = pair_total;
            return actual;
        }
        if (right.spec.collapsible and (pair_total - raw_left) < right.spec.collapse_threshold) {
            if (!right.collapsed) {
                right.saved_size = @max(right.size, right.spec.min_size);
                right.collapsed = true;
            }
            const actual = right.size;
            right.size = 0;
            left.collapsed = false;
            left.size = pair_total;
            return actual;
        }

        const min_l = if (left.collapsed) left.spec.min_size else left.spec.min_size;
        const max_l = @min(left.spec.max_size, pair_total - right.spec.min_size);
        const min_r_bound = @max(0.0, pair_total - right.spec.max_size);
        const lo = @max(min_l, min_r_bound);
        const hi = @max(lo, max_l);
        const next_left = std.math.clamp(raw_left, lo, hi);
        const actual = next_left - left.size;
        left.collapsed = false;
        right.collapsed = false;
        left.size = next_left;
        right.size = pair_total - next_left;
        return actual;
    }

    pub fn toggleCollapse(self: *SplitView, pane_idx: usize) bool {
        if (pane_idx >= self.panes.items.len) return false;
        const p = &self.panes.items[pane_idx];
        if (!p.spec.collapsible) return false;
        const neighbor_idx = if (pane_idx + 1 < self.panes.items.len) pane_idx + 1 else if (pane_idx > 0) pane_idx - 1 else return false;
        const neighbor = &self.panes.items[neighbor_idx];
        if (!p.collapsed) {
            p.saved_size = @max(p.size, p.spec.min_size);
            neighbor.size += p.size;
            p.size = 0;
            p.collapsed = true;
        } else {
            const restore = std.math.clamp(p.saved_size, p.spec.min_size, @min(p.spec.max_size, neighbor.size - neighbor.spec.min_size));
            p.size = restore;
            neighbor.size -= restore;
            p.collapsed = false;
        }
        return true;
    }

    pub fn dividerOffset(self: *const SplitView, divider_idx: usize) f32 {
        var pos: f32 = 0;
        for (self.panes.items, 0..) |p, i| {
            pos += p.size;
            if (i == divider_idx) return pos;
            pos += self.divider_size;
        }
        return pos;
    }
};

test "split view distributes weights, clamps drags, collapses panes, and resizes cleanly" {
    var sv = SplitView.init(std.testing.allocator, .horizontal, 4.0);
    defer sv.deinit();

    const nav = try sv.addPane(.{ .min_size = 120, .max_size = 320, .default_ratio = 0.25, .collapsible = true, .collapse_threshold = 40 });
    const main = try sv.addPane(.{ .min_size = 200, .default_ratio = 0.75 });
    sv.reset(1004); // 1000 available after 4px divider.
    try std.testing.expectApproxEqAbs(@as(f32, 250), sv.panes.items[nav].size, 0.1);
    try std.testing.expectApproxEqAbs(@as(f32, 750), sv.panes.items[main].size, 0.1);

    // Respects max_size clamp on nav.
    _ = sv.dragDivider(0, 200);
    try std.testing.expectApproxEqAbs(@as(f32, 320), sv.panes.items[nav].size, 0.1);
    try std.testing.expectApproxEqAbs(@as(f32, 680), sv.panes.items[main].size, 0.1);

    // Dragging below collapse threshold snaps collapsed and hands space to neighbor.
    _ = sv.dragDivider(0, -300);
    try std.testing.expect(sv.panes.items[nav].collapsed);
    try std.testing.expectApproxEqAbs(@as(f32, 1000), sv.panes.items[main].size, 0.1);

    // Toggle restores saved width.
    try std.testing.expect(sv.toggleCollapse(nav));
    try std.testing.expect(!sv.panes.items[nav].collapsed);
    try std.testing.expectApproxEqAbs(@as(f32, 320), sv.panes.items[nav].size, 0.1);

    // Resizing container preserves min bounds and fills exact available space.
    sv.resizeContainer(604);
    try std.testing.expectApproxEqAbs(@as(f32, 600), sv.panes.items[nav].size + sv.panes.items[main].size, 0.1);
    try std.testing.expect(sv.panes.items[nav].size >= 120);
}
