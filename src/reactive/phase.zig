//! Execution phase state machine enforcing read/write rules from
//! spec/39-authoring.md and spec/40-reactivity.md.
const std = @import("std");
const core = @import("../core/root.zig");

/// Runtime phase governing which graph operations are legal.
pub const Phase = enum(u8) {
    idle,
    transaction,
    prepare,
    build,
    measure,
    layout,
    paint,
    composite,
    present,
    effect,
    cleanup,
    equality,

    /// Whether writing directly to a model `Cell` is allowed.
    pub fn canWriteCell(self: Phase) bool {
        return self == .transaction;
    }

    /// Whether starting a synchronous top-level transaction is allowed.
    pub fn canStartTransaction(self: Phase) bool {
        return self == .idle;
    }

    /// Whether reading a signal (tracked or untracked) is allowed.
    pub fn canReadGraph(self: Phase) bool {
        return self != .equality;
    }

    /// Whether the phase is a view/derived evaluation where writes are forbidden.
    pub fn isDerivedOrView(self: Phase) bool {
        return switch (self) {
            .prepare, .build, .measure, .layout, .paint, .composite, .present => true,
            else => false,
        };
    }

    /// Whether actions must be enqueued for a later turn instead of committed immediately.
    pub fn mustEnqueueAction(self: Phase) bool {
        return self == .effect or self == .cleanup;
    }

    /// Map a reactive phase to its corresponding `core.flags.Phase` if present.
    pub fn toCorePhase(self: Phase) ?core.flags.Phase {
        return switch (self) {
            .build => .build,
            .measure => .measure,
            .layout => .layout,
            .paint => .paint,
            .composite => .composite,
            .present => .present,
            else => null,
        };
    }
};

/// Stack guard helper to enter and restore a phase safely.
pub const Guard = struct {
    slot: *Phase,
    previous: Phase,

    pub fn enter(slot: *Phase, next: Phase) Guard {
        const previous = slot.*;
        slot.* = next;
        return .{ .slot = slot, .previous = previous };
    }

    pub fn exit(self: Guard) void {
        self.slot.* = self.previous;
    }
};

test "phase rules enforce transaction, build, equality, and effect boundaries" {
    try std.testing.expect(Phase.transaction.canWriteCell());
    try std.testing.expect(!Phase.build.canWriteCell());
    try std.testing.expect(!Phase.prepare.canWriteCell());
    try std.testing.expect(!Phase.effect.canWriteCell());

    try std.testing.expect(Phase.idle.canStartTransaction());
    try std.testing.expect(!Phase.effect.canStartTransaction());
    try std.testing.expect(Phase.effect.mustEnqueueAction());
    try std.testing.expect(!Phase.equality.canReadGraph());
    try std.testing.expect(Phase.build.isDerivedOrView());
    try std.testing.expectEqual(@as(?core.flags.Phase, .layout), Phase.layout.toCorePhase());

    var p: Phase = .idle;
    const g1 = Guard.enter(&p, .prepare);
    const g2 = Guard.enter(&p, .equality);
    try std.testing.expectEqual(Phase.equality, p);
    g2.exit();
    try std.testing.expectEqual(Phase.prepare, p);
    g1.exit();
    try std.testing.expectEqual(Phase.idle, p);
}
