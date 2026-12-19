//! Error set and rich diagnostic payloads for the reactive engine.
//! Mirrors the failure diagnostics contract in spec/39-authoring.md and
//! spec/40-reactivity.md.
const std = @import("std");
const ids = @import("ids.zig");
const phase_mod = @import("phase.zig");

pub const Error = error{
    /// A derived node attempted to read itself directly or indirectly.
    CycleDetected,
    /// A cell write was attempted during view construction or derived evaluation.
    WriteDuringBuild,
    /// An equality comparator attempted to read from or mutate the reactive graph.
    GraphAccessInEquality,
    /// An effect attempted to synchronously restart the current commit transaction.
    ReentrantCommit,
    /// A transaction write was attempted outside an active `Tx`.
    NotInTransaction,
    /// A handle refers to a disposed, retired, or wrong-kind node.
    StaleHandle,
    /// A scope handle is disposed or invalid.
    InvalidScope,
    /// Keyed `remember` requested an existing slot with a different value type.
    TypeMismatch,
    /// Duplicate sibling or scoped key declared under one owner.
    DuplicateKey,
    /// Nonfinite float rejected by geometry/value validation policy.
    NonFiniteValue,
    /// External store churn exceeded the per-turn retry budget.
    RetryLimitExceeded,
    /// Bounded delivery, command, or action queue is saturated.
    QueueFull,
    /// Resource request was superseded or cancelled before delivery.
    ResourceSuperseded,
    /// Allocation failure during staging or commit (state rolled back).
    OutOfMemory,
};

pub const DiagnosticKind = enum {
    none,
    cycle_detected,
    write_during_build,
    graph_access_in_equality,
    reentrant_commit,
    stale_handle,
    type_mismatch,
    duplicate_key,
    non_finite_value,
    retry_limit_exceeded,
};

/// Human- and test-inspectable details recorded whenever a reactive contract
/// violation occurs. Owned strings live inside the embedded fixed buffer so
/// diagnostics never fail to record due to OOM.
pub const Diagnostic = struct {
    kind: DiagnosticKind = .none,
    phase: phase_mod.Phase = .idle,
    node: ids.NodeId = ids.NodeId.invalid(),
    scope: ids.ScopeId = ids.ScopeId.invalid(),
    cycle_nodes: [max_cycle_depth]ids.NodeId = undefined,
    cycle_len: usize = 0,
    expected_type: []const u8 = "",
    actual_type: []const u8 = "",
    retries: u32 = 0,
    message_buf: [256]u8 = undefined,
    message_len: usize = 0,

    pub const max_cycle_depth = 32;

    pub fn clear(self: *Diagnostic) void {
        self.kind = .none;
        self.phase = .idle;
        self.node = ids.NodeId.invalid();
        self.scope = ids.ScopeId.invalid();
        self.cycle_len = 0;
        self.expected_type = "";
        self.actual_type = "";
        self.retries = 0;
        self.message_len = 0;
    }

    pub fn message(self: *const Diagnostic) []const u8 {
        return self.message_buf[0..self.message_len];
    }

    pub fn setMessage(self: *Diagnostic, comptime fmt: []const u8, args: anytype) void {
        const rendered = std.fmt.bufPrint(&self.message_buf, fmt, args) catch {
            const fallback = "diagnostic message truncated";
            @memcpy(self.message_buf[0..fallback.len], fallback);
            self.message_len = fallback.len;
            return;
        };
        self.message_len = rendered.len;
    }

    pub fn recordCycle(self: *Diagnostic, path: []const ids.NodeId, active_phase: phase_mod.Phase) void {
        self.clear();
        self.kind = .cycle_detected;
        self.phase = active_phase;
        const count = @min(path.len, max_cycle_depth);
        @memcpy(self.cycle_nodes[0..count], path[0..count]);
        self.cycle_len = count;
        if (path.len > 0) self.node = path[path.len - 1];
        self.setMessage("reactive cycle detected (length {d})", .{path.len});
    }

    pub fn cyclePath(self: *const Diagnostic) []const ids.NodeId {
        return self.cycle_nodes[0..self.cycle_len];
    }

    pub fn recordWriteDuringBuild(
        self: *Diagnostic,
        scope: ids.ScopeId,
        target: ids.NodeId,
        active_phase: phase_mod.Phase,
    ) void {
        self.clear();
        self.kind = .write_during_build;
        self.phase = active_phase;
        self.scope = scope;
        self.node = target;
        self.setMessage(
            "cell write disallowed during {s} phase (node slot {d}, scope slot {d})",
            .{ @tagName(active_phase), target.slot, scope.slot },
        );
    }

    pub fn recordTypeMismatch(
        self: *Diagnostic,
        scope: ids.ScopeId,
        expected: []const u8,
        actual: []const u8,
    ) void {
        self.clear();
        self.kind = .type_mismatch;
        self.scope = scope;
        self.expected_type = expected;
        self.actual_type = actual;
        self.setMessage("scope remember type mismatch: expected {s}, found {s}", .{ expected, actual });
    }
};

test "diagnostic records cycle path and formatted message" {
    var diag: Diagnostic = .{};
    const path = [_]ids.NodeId{
        ids.NodeId.init(1, 1),
        ids.NodeId.init(2, 1),
        ids.NodeId.init(1, 1),
    };
    diag.recordCycle(&path, .prepare);
    try std.testing.expectEqual(DiagnosticKind.cycle_detected, diag.kind);
    try std.testing.expectEqual(@as(usize, 3), diag.cyclePath().len);
    try std.testing.expect(diag.message().len > 0);

    diag.recordWriteDuringBuild(ids.ScopeId.init(5, 1), ids.NodeId.init(9, 2), .build);
    try std.testing.expectEqual(DiagnosticKind.write_during_build, diag.kind);
    try std.testing.expectEqual(phase_mod.Phase.build, diag.phase);
}
