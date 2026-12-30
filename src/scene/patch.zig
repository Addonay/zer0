//! Transactional scene patch validation, coalescing (preserving observable
//! transition-start events), gap detection, and atomic generation-checked
//! application (`spec/42-present.md`).
const std = @import("std");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const snapshot_mod = @import("snapshot.zig");

pub const PropOp = union(enum) {
    set_pos: struct { x: f32, y: f32 },
    set_size: struct { width: f32, height: f32 },
    set_opacity: f32,
    remove_layer,
    transition_start: u64, // Observable event that must NEVER be coalesced away.
};

pub const PatchEntry = struct {
    target: ids.SceneNodeId,
    op: PropOp,
};

pub const ScenePatch = struct {
    allocator: std.mem.Allocator,
    base_version: ids.SceneVersion,
    dest_version: ids.SceneVersion,
    entries: std.ArrayList(PatchEntry) = .empty,

    pub fn init(allocator: std.mem.Allocator, base: ids.SceneVersion, dest: ids.SceneVersion) ScenePatch {
        return .{
            .allocator = allocator,
            .base_version = base,
            .dest_version = dest,
        };
    }

    pub fn deinit(self: *ScenePatch) void {
        self.entries.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn add(self: *ScenePatch, target: ids.SceneNodeId, op: PropOp) !void {
        try self.entries.append(self.allocator, .{ .target = target, .op = op });
    }

    /// Coalesce redundant property updates targeting the same live generation
    /// (e.g. `set_pos` 91 + `set_pos` 92 -> final `set_pos`) while retaining
    /// every `.transition_start` and `.remove_layer` boundary.
    pub fn coalesceFrom(self: *ScenePatch, newer: *const ScenePatch) errors.Error!void {
        if (!self.dest_version.eql(newer.base_version)) return error.PatchGap;
        self.dest_version = newer.dest_version;

        for (newer.entries.items) |ne| {
            const tag = std.meta.activeTag(ne.op);
            const replaceable = (tag == .set_pos or tag == .set_size or tag == .set_opacity);
            var replaced = false;
            if (replaceable) {
                var i = self.entries.items.len;
                while (i > 0) {
                    i -= 1;
                    const existing = &self.entries.items[i];
                    if (existing.op == .remove_layer and existing.target.eql(ne.target)) break;
                    if (existing.target.eql(ne.target) and std.meta.activeTag(existing.op) == tag) {
                        existing.op = ne.op;
                        replaced = true;
                        break;
                    }
                }
            }
            if (!replaced) try self.entries.append(self.allocator, ne);
        }
    }

    /// Validate base version and every target generation BEFORE mutating live scene.
    pub fn validateAgainst(self: *const ScenePatch, snap: *const snapshot_mod.SceneSnapshot) errors.Error!void {
        if (!snap.version.eql(self.base_version)) return error.PatchGap;
        for (self.entries.items) |entry| {
            if (snap.findLayerConst(entry.target) == null) return error.StaleGeneration;
        }
    }

    /// Apply atomically after scratch validation; never leaves partial mutations.
    pub fn applyTo(self: *const ScenePatch, snap: *snapshot_mod.SceneSnapshot) errors.Error!void {
        try self.validateAgainst(snap);
        for (self.entries.items) |entry| {
            const layer = snap.findLayerMut(entry.target) orelse return error.StaleGeneration;
            switch (entry.op) {
                .set_pos => |p| {
                    layer.x = p.x;
                    layer.y = p.y;
                },
                .set_size => |s| {
                    layer.width = s.width;
                    layer.height = s.height;
                },
                .set_opacity => |a| layer.opacity = std.math.clamp(a, 0.0, 1.0),
                .remove_layer => layer.alive = false,
                .transition_start => {},
            }
        }
        snap.version = self.dest_version;
    }
};

test "scene patch coalesces redundant props, keeps transition_start, and rejects gaps or stale generations" {
    var snap = try snapshot_mod.SceneSnapshot.init(
        std.testing.allocator,
        @fromBackingInt(@intCast(1)),
        .{ .device = 1, .surface = 1, .scene = 90, .sequence = 0 },
        @import("geometry.zig").Rect.init(0, 0, 800, 600),
        1.0,
    );
    defer snap.deinit();
    const lid = try snap.addLayer(.{ .id = ids.SceneNodeId.init(0, 2), .x = 0, .y = 0, .width = 50, .height = 50 });

    var p1 = ScenePatch.init(std.testing.allocator, snap.version, .{ .device = 1, .surface = 1, .scene = 91, .sequence = 0 });
    defer p1.deinit();
    try p1.add(lid, .{ .set_pos = .{ .x = 10, .y = 20 } });
    try p1.add(lid, .{ .transition_start = 77 });

    var p2 = ScenePatch.init(std.testing.allocator, p1.dest_version, .{ .device = 1, .surface = 1, .scene = 92, .sequence = 0 });
    defer p2.deinit();
    try p2.add(lid, .{ .set_pos = .{ .x = 40, .y = 50 } });
    try p2.add(lid, .{ .set_opacity = 0.5 });

    try p1.coalesceFrom(&p2);
    // Expected: coalesced set_pos(40,50), preserved transition_start(77), set_opacity(0.5)
    try std.testing.expectEqual(@as(usize, 3), p1.entries.items.len);
    try p1.applyTo(&snap);
    try std.testing.expectApproxEqAbs(@as(f32, 40), snap.findLayerConst(lid).?.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), snap.findLayerConst(lid).?.opacity, 1e-4);

    // Wrong base version raises PatchGap.
    try std.testing.expectError(error.PatchGap, p2.applyTo(&snap));

    // Stale generation raises StaleGeneration without mutating version.
    var bad = ScenePatch.init(std.testing.allocator, snap.version, .{ .device = 1, .surface = 1, .scene = 93, .sequence = 0 });
    defer bad.deinit();
    try bad.add(ids.SceneNodeId.init(lid.slot, 1), .{ .set_opacity = 0.1 });
    try std.testing.expectError(error.StaleGeneration, bad.applyTo(&snap));
    try std.testing.expectEqual(@as(u64, 92), snap.version.scene);
}
