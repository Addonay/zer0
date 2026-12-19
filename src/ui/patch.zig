//! Granular reconciliation patch records emitted when diffing staged vs
//! retained mounts (useful for inspectors, tests, and incremental renderers).
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");

pub const PatchKind = enum(u8) {
    mount,
    unmount,
    reorder,
    replace_kind,
    update_props,
    update_text,
    update_semantics,
    dirty_mark,
    begin_exit,
};

pub const PatchOp = struct {
    kind: PatchKind,
    mount: ids.MountId = ids.MountId.invalid(),
    parent: ids.MountId = ids.MountId.invalid(),
    dirty: core.flags.DirtySet = .empty,
};

pub const PatchLog = struct {
    allocator: std.mem.Allocator,
    ops: std.ArrayList(PatchOp) = .empty,
    enabled: bool = true,

    pub fn init(allocator: std.mem.Allocator) PatchLog {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *PatchLog) void {
        self.ops.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn clear(self: *PatchLog) void {
        self.ops.clearRetainingCapacity();
    }

    pub fn record(self: *PatchLog, op: PatchOp) !void {
        if (!self.enabled) return;
        try self.ops.append(self.allocator, op);
    }

    pub fn countKind(self: *const PatchLog, kind: PatchKind) usize {
        var total: usize = 0;
        for (self.ops.items) |op| {
            if (op.kind == kind) total += 1;
        }
        return total;
    }

    pub fn summaryDirty(self: *const PatchLog) core.flags.DirtySet {
        var mask = core.flags.DirtySet.empty;
        for (self.ops.items) |op| {
            mask = mask.unionWith(op.dirty);
        }
        return mask;
    }
};

test "patch log records operations and aggregates dirty masks" {
    var log = PatchLog.init(std.testing.allocator);
    defer log.deinit();

    try log.record(.{ .kind = .mount, .mount = ids.MountId.init(1, 1) });
    try log.record(.{ .kind = .update_props, .mount = ids.MountId.init(1, 1), .dirty = core.flags.DirtySet.initOne(.paint) });
    try log.record(.{ .kind = .reorder, .parent = ids.MountId.init(0, 1) });

    try std.testing.expectEqual(@as(usize, 1), log.countKind(.mount));
    try std.testing.expectEqual(@as(usize, 1), log.countKind(.reorder));
    try std.testing.expect(log.summaryDirty().contains(.paint));
    try std.testing.expect(!log.summaryDirty().contains(.layout));
}
