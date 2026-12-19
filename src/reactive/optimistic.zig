//! Optimistic action state with local sequence tracking and reconciliation
//! per spec/41-async.md. A late error from an older operation never rolls back
//! a newer local optimistic edit.
const std = @import("std");

pub const LocalSeq = u64;

pub fn PendingOp(comptime T: type) type {
    return struct {
        seq: LocalSeq,
        value: T,
    };
}

/// Tracks authoritative committed state alongside ordered optimistic writes.
pub fn OptimisticState(comptime T: type) type {
    return struct {
        allocator: std.mem.Allocator,
        committed: T,
        next_seq: LocalSeq = 1,
        pending: std.ArrayList(PendingOp(T)) = .empty,

        const Self = @This();

        pub fn init(allocator: std.mem.Allocator, initial: T) Self {
            return .{
                .allocator = allocator,
                .committed = initial,
            };
        }

        pub fn deinit(self: *Self) void {
            self.pending.deinit(self.allocator);
            self.* = undefined;
        }

        /// Currently visible value (latest optimistic op if any, else committed).
        pub fn current(self: *const Self) T {
            if (self.pending.items.len > 0) {
                return self.pending.items[self.pending.items.len - 1].value;
            }
            return self.committed;
        }

        pub fn committedValue(self: *const Self) T {
            return self.committed;
        }

        pub fn hasPending(self: *const Self) bool {
            return self.pending.items.len > 0;
        }

        /// Apply an optimistic edit immediately and return its local sequence ID.
        pub fn applyOptimistic(self: *Self, next_value: T) !LocalSeq {
            const seq = self.next_seq;
            self.next_seq +%= 1;
            if (self.next_seq == 0) self.next_seq = 1;
            try self.pending.append(self.allocator, .{ .seq = seq, .value = next_value });
            return seq;
        }

        /// Accept server acknowledgment for `seq`. Commits that value and clears
        /// all pending ops up through `seq`. Returns `false` if `seq` is stale.
        pub fn acknowledge(self: *Self, seq: LocalSeq, authoritative: T) bool {
            const idx = self.findSeq(seq) orelse return false;
            self.committed = authoritative;
            // Remove ops <= seq while preserving any newer local optimistic edits.
            const remaining = self.pending.items.len - (idx + 1);
            if (remaining > 0) {
                std.mem.copyForwards(PendingOp(T), self.pending.items[0..remaining], self.pending.items[idx + 1 ..]);
            }
            self.pending.shrinkRetainingCapacity(remaining);
            return true;
        }

        /// Handle failure for `seq`. If a newer local edit exists, the failure
        /// MUST NOT roll back the newer edit; only removes the failed op from
        /// the pending queue. Returns `true` if visible state rolled back.
        pub fn reject(self: *Self, seq: LocalSeq) bool {
            const idx = self.findSeq(seq) orelse return false;
            const was_latest = idx == self.pending.items.len - 1;
            _ = self.pending.orderedRemove(idx);
            return was_latest;
        }

        /// Reconcile against an authoritative server snapshot, clearing local
        /// pending edits only when `clear_pending` is true.
        pub fn reconcile(self: *Self, authoritative: T, clear_pending: bool) void {
            self.committed = authoritative;
            if (clear_pending) self.pending.clearRetainingCapacity();
        }

        fn findSeq(self: *const Self, seq: LocalSeq) ?usize {
            for (self.pending.items, 0..) |op, i| {
                if (op.seq == seq) return i;
            }
            return null;
        }
    };
}

test "optimistic state prevents late older errors from rolling back newer edits" {
    var fav = OptimisticState(bool).init(std.testing.allocator, false);
    defer fav.deinit();

    // User toggles true (seq 1), then toggles false (seq 2).
    const s1 = try fav.applyOptimistic(true);
    try std.testing.expectEqual(true, fav.current());
    const s2 = try fav.applyOptimistic(false);
    try std.testing.expectEqual(false, fav.current());

    // Old request s1 fails: visible value MUST stay false (newer local edit).
    try std.testing.expect(!fav.reject(s1));
    try std.testing.expectEqual(false, fav.current());
    try std.testing.expect(fav.hasPending());

    // Newer request s2 succeeds with authoritative false.
    try std.testing.expect(fav.acknowledge(s2, false));
    try std.testing.expect(!fav.hasPending());
    try std.testing.expectEqual(false, fav.committedValue());
}
