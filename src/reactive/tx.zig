//! Failure-atomic transactions (`Tx`) with pending write-set overlay,
//! write-back-to-same-value suppression, invariant validation hooks, and
//! deduplicated external command staging per spec/40-reactivity.md.
const std = @import("std");
const ids = @import("ids.zig");
const phase_mod = @import("phase.zig");
const graph_mod = @import("graph.zig");
const value_store = @import("value_store.zig");
const cell_mod = @import("cell.zig");

pub const CommandDestroyFn = *const fn (std.mem.Allocator, *anyopaque) void;
pub const CommandDispatchFn = *const fn (*anyopaque, ids.RequestId) void;

pub const StagedCommand = struct {
    request_id: ids.RequestId,
    payload: *anyopaque,
    dispatch_fn: CommandDispatchFn,
    destroy_fn: CommandDestroyFn,
};

pub const Validator = struct {
    ctx: *anyopaque,
    check_fn: *const fn (*anyopaque, *const Tx) anyerror!void,
};

pub const Savepoint = struct {
    write_count: usize,
    command_count: usize,
    validator_count: usize,
};

const PendingWrite = struct {
    cell_id: ids.CellId,
    box: value_store.Box,
};

/// Atomic mutation batch over a `Graph`. Reads inside `Tx` observe pending
/// writes first. Supports nested `Savepoint` rollback, invariant validators,
/// and deduplicated external commands. If `Tx` is aborted or `deinit` runs
/// before `commit`, every pending write and staged command is dropped cleanly.
pub const Tx = struct {
    graph: *graph_mod.Graph,
    writes: std.ArrayList(PendingWrite) = .empty,
    commands: std.ArrayList(StagedCommand) = .empty,
    validators: std.ArrayList(Validator) = .empty,
    committed: bool = false,
    rolled_back: bool = false,
    prev_phase: phase_mod.Phase = .idle,
    owns_phase: bool = false,
    /// Set for a transaction opened inside an app hook's ambient one: its
    /// commit hands its writes and commands to `parent` instead of publishing.
    parent: ?*Tx = null,

    /// Start a change. `apply` publishes it; without that, `deinit` drops it.
    pub fn begin(graph: *graph_mod.Graph) !Tx {
        if (graph.ambient) |outer| {
            if (graph.phase == .transaction and !outer.committed and !outer.rolled_back) {
                return .{ .graph = graph, .parent = outer };
            }
        }
        if (graph.phase.mustEnqueueAction()) {
            graph.diagnostic.clear();
            graph.diagnostic.kind = .reentrant_commit;
            graph.diagnostic.phase = graph.phase;
            graph.diagnostic.setMessage("effects cannot start synchronous transactions; enqueue an action instead", .{});
            return error.ReentrantCommit;
        }
        if (!graph.phase.canStartTransaction()) {
            graph.diagnostic.recordWriteDuringBuild(graph.active_scope, ids.NodeId.invalid(), graph.phase);
            return error.WriteDuringBuild;
        }
        const prev = graph.phase;
        graph.phase = .transaction;
        return .{
            .graph = graph,
            .prev_phase = prev,
            .owns_phase = true,
        };
    }

    /// Ends the change. What was not applied is dropped.
    pub fn deinit(self: *Tx) void {
        if (!self.committed and !self.rolled_back) {
            self.rollback();
        }
        if (self.owns_phase) {
            self.graph.phase = self.prev_phase;
            self.owns_phase = false;
        }
        self.writes.deinit(self.graph.allocator);
        self.commands.deinit(self.graph.allocator);
        self.validators.deinit(self.graph.allocator);
        self.* = undefined;
    }

    /// Read a cell's latest value, consulting pending writes in this `Tx` first.
    pub fn get(self: *Tx, cell: anytype) !@TypeOf(cell).ValueType {
        const T = @TypeOf(cell).ValueType;
        if (self.rolled_back or self.committed) return error.NotInTransaction;
        var level: ?*const Tx = self;
        while (level) |t| : (level = t.parent) {
            if (t.pendingPtr(T, cell.id)) |p| return (p orelse return error.TypeMismatch).*;
        }
        const rec = self.graph.resolveNodeConst(cell.nodeId()) orelse return error.StaleHandle;
        if (rec.kind != .cell or !rec.has_value) return error.StaleHandle;
        return (rec.value.asConstPtr(T) orelse return error.TypeMismatch).*;
    }

    /// The newest staged value of `id` at this level: null when none is
    /// staged, an inner null when one of another type is.
    fn pendingPtr(self: *const Tx, comptime T: type, id: ids.CellId) ??*const T {
        var i = self.writes.items.len;
        while (i > 0) {
            i -= 1;
            if (self.writes.items[i].cell_id.eql(id)) return self.writes.items[i].box.asConstPtr(T);
        }
        return null;
    }

    /// Stage a write to `cell`. Writing twice keeps only the final value.
    pub fn set(self: *Tx, cell: anytype, value: @TypeOf(cell).ValueType) !void {
        const T = @TypeOf(cell).ValueType;
        if (self.rolled_back or self.committed) return error.NotInTransaction;
        try self.graph.ensureCanWriteCell(cell.nodeId());
        const rec = self.graph.resolveNodeConst(cell.nodeId()) orelse return error.StaleHandle;
        if (rec.kind != .cell or !rec.has_value) return error.StaleHandle;

        var box = try value_store.Box.init(T, self.graph.allocator, value, rec.value.policy);
        errdefer box.deinit(self.graph.allocator);
        if (!box.policy.isValid(box.rawConstPtr())) {
            self.graph.diagnostic.clear();
            self.graph.diagnostic.kind = .non_finite_value;
            self.graph.diagnostic.node = cell.nodeId();
            return error.NonFiniteValue;
        }
        // Append-only write log so savepoints can truncate and roll back in O(1).
        try self.writes.append(self.graph.allocator, .{
            .cell_id = cell.id,
            .box = box,
        });
    }

    /// Read-modify-write helper reading through pending writes first.
    pub fn update(
        self: *Tx,
        cell: anytype,
        ctx: anytype,
        comptime transform: fn (@TypeOf(cell).ValueType, @TypeOf(ctx)) @TypeOf(cell).ValueType,
    ) !void {
        const cur = try self.get(cell);
        try self.set(cell, transform(cur, ctx));
    }

    /// Capture a nested savepoint that can be rolled back without discarding earlier writes.
    pub fn savepoint(self: *const Tx) Savepoint {
        return .{
            .write_count = self.writes.items.len,
            .command_count = self.commands.items.len,
            .validator_count = self.validators.items.len,
        };
    }

    /// Roll back writes, commands, and validators staged after `sp`.
    pub fn rollbackTo(self: *Tx, sp: Savepoint) void {
        if (self.committed or self.rolled_back) return;
        while (self.writes.items.len > sp.write_count) {
            var entry = self.writes.pop().?;
            entry.box.deinit(self.graph.allocator);
        }
        while (self.commands.items.len > sp.command_count) {
            const cmd = self.commands.pop().?;
            cmd.destroy_fn(self.graph.allocator, cmd.payload);
        }
        if (self.validators.items.len > sp.validator_count) {
            self.validators.shrinkRetainingCapacity(sp.validator_count);
        }
    }

    /// Register a pre-commit invariant validator. Returning any error aborts commit.
    pub fn addValidator(
        self: *Tx,
        ctx: anytype,
        comptime check_fn: fn (@TypeOf(ctx), *const Tx) anyerror!void,
    ) !void {
        if (self.rolled_back or self.committed) return error.NotInTransaction;
        const Ctx = @TypeOf(ctx);
        comptime {
            if (@typeInfo(Ctx) != .pointer) @compileError("Tx validator ctx must be a pointer");
        }
        try self.validators.append(self.graph.allocator, .{
            .ctx = @ptrCast(@constCast(ctx)),
            .check_fn = struct {
                fn run(raw: *anyopaque, tx_ptr: *const Tx) anyerror!void {
                    const typed: Ctx = @ptrCast(@alignCast(raw));
                    return check_fn(typed, tx_ptr);
                }
            }.run,
        });
    }

    /// Stage a typed external command deduplicated by `request_id`.
    /// Dropped automatically if the transaction rolls back before `commit`.
    pub fn queueCommand(
        self: *Tx,
        request_id: ids.RequestId,
        payload: anytype,
        comptime dispatch_fn: fn (@TypeOf(payload), ids.RequestId) void,
    ) !void {
        if (self.rolled_back or self.committed) return error.NotInTransaction;
        for (self.commands.items) |existing| {
            if (existing.request_id == request_id) return;
        }
        const P = @TypeOf(payload);
        const boxed = try self.graph.allocator.create(P);
        boxed.* = payload;
        errdefer self.graph.allocator.destroy(boxed);

        try self.commands.append(self.graph.allocator, .{
            .request_id = request_id,
            .payload = @ptrCast(boxed),
            .dispatch_fn = struct {
                fn dispatch(raw: *anyopaque, req_id: ids.RequestId) void {
                    const typed: *P = @ptrCast(@alignCast(raw));
                    dispatch_fn(typed.*, req_id);
                }
            }.dispatch,
            .destroy_fn = struct {
                fn destroy(allocator: std.mem.Allocator, raw: *anyopaque) void {
                    const typed: *P = @ptrCast(@alignCast(raw));
                    allocator.destroy(typed);
                }
            }.destroy,
        });
    }

    /// Drop every staged write and queued command without touching live state.
    pub fn rollback(self: *Tx) void {
        if (self.committed or self.rolled_back) return;
        for (self.writes.items) |*entry| {
            entry.box.deinit(self.graph.allocator);
        }
        self.writes.clearRetainingCapacity();
        for (self.commands.items) |cmd| {
            cmd.destroy_fn(self.graph.allocator, cmd.payload);
        }
        self.commands.clearRetainingCapacity();
        self.validators.clearRetainingCapacity();
        self.rolled_back = true;
        self.graph.stats.tx_rollbacks += 1;
        self.graph.trace.record(.{
            .kind = .tx_rollback,
            .revision = self.graph.revision,
            .node = ids.NodeId.invalid(),
        });
    }

    /// Commit, then update bindings and effects. Ends the transaction, so
    /// nothing else may be staged; `deinit` is still required.
    ///
    /// ```zig
    /// var tx = try zer0.Tx.begin(self.graph);
    /// defer tx.deinit();
    /// try tx.set(self.first, a);
    /// if (changed) try tx.set(self.second, b);
    /// try tx.apply();
    /// ```
    pub fn apply(self: *Tx) !void {
        if (self.parent != null) {
            _ = try self.commit();
            return;
        }
        const result = try self.commit();
        self.graph.phase = self.prev_phase;
        self.owns_phase = false;
        if (result.changed_cells == 0) return;
        _ = try self.graph.flushBindings();
        _ = try self.graph.flushEffects();
    }

    /// Commit result summarizing how many cells actually changed.
    pub const CommitResult = struct {
        revision: u64,
        changed_cells: usize,
        dispatched_commands: usize,
    };

    /// Validate all pending writes, reserve storage, atomically swap values as
    /// one revision, propagate dirty/check marks, and dispatch staged commands
    /// exactly once. Returns `changed_cells == 0` when every write equaled its
    /// committed value (e.g. A=2 -> 5 -> 2).
    pub fn commit(self: *Tx) !CommitResult {
        if (self.rolled_back or self.committed) return error.NotInTransaction;

        // Run pre-commit business invariant validators before swapping any cell.
        for (self.validators.items) |v| {
            try v.check_fn(v.ctx, self);
        }
        if (self.parent) |outer| return self.mergeInto(outer);

        // Deduplicate write log keeping only the latest write per cell_id.
        var final_indices: std.ArrayList(usize) = .empty;
        defer final_indices.deinit(self.graph.allocator);
        try final_indices.ensureTotalCapacity(self.graph.allocator, self.writes.items.len);
        {
            var seen: std.AutoHashMapUnmanaged(ids.CellId, void) = .empty;
            defer seen.deinit(self.graph.allocator);
            try seen.ensureTotalCapacity(self.graph.allocator, @intCast(self.writes.items.len));
            var i = self.writes.items.len;
            while (i > 0) {
                i -= 1;
                if (!seen.getOrPutAssumeCapacity(self.writes.items[i].cell_id).found_existing) final_indices.appendAssumeCapacity(i);
            }
        }

        // First validate handles & reserve changed-list capacity before mutating anything.
        var changed_indices: std.ArrayList(usize) = .empty;
        defer changed_indices.deinit(self.graph.allocator);
        try changed_indices.ensureTotalCapacity(self.graph.allocator, final_indices.items.len);

        const eq_guard = phase_mod.Guard.enter(&self.graph.phase, .equality);
        for (final_indices.items) |write_idx| {
            const entry = &self.writes.items[write_idx];
            const rec = self.graph.resolveNodeConst(ids.toNodeId(entry.cell_id)) orelse {
                eq_guard.exit();
                return error.StaleHandle;
            };
            if (rec.kind != .cell or !rec.has_value) {
                eq_guard.exit();
                return error.StaleHandle;
            }
            if (!rec.value.type_id.eql(entry.box.type_id)) {
                eq_guard.exit();
                return error.TypeMismatch;
            }
            self.graph.stats.eq_calls += 1;
            const same = rec.value.policy.eql(rec.value.rawConstPtr(), entry.box.rawConstPtr());
            if (!same) {
                changed_indices.appendAssumeCapacity(write_idx);
            }
        }
        eq_guard.exit();

        const changed_count = changed_indices.items.len;
        const noop_count = final_indices.items.len - changed_count;
        self.graph.stats.noop_writes += noop_count;

        var rev = self.graph.revision;
        if (changed_count > 0) {
            rev = self.graph.bumpRevision();
            const wave_id = self.graph.nextWave();
            // Swap all changed values together before propagating so every
            // downstream reader observes one coherent committed snapshot.
            for (changed_indices.items) |idx| {
                var entry = &self.writes.items[idx];
                const rec = &self.graph.nodes.items[entry.cell_id.slot];
                const old_inline = rec.value.is_inline;
                const old_storage = rec.value.storage;
                rec.value.is_inline = entry.box.is_inline;
                rec.value.storage = entry.box.storage;
                entry.box.is_inline = old_inline;
                entry.box.storage = old_storage;
                rec.value_rev = rev;
                rec.state = .clean;
                self.graph.stats.cell_writes += 1;
                self.graph.trace.record(.{
                    .kind = .cell_changed,
                    .revision = rev,
                    .node = ids.toNodeId(entry.cell_id),
                });
            }
            for (changed_indices.items) |idx| {
                const cell_id = self.writes.items[idx].cell_id;
                try self.graph.propagateChanged(ids.toNodeId(cell_id), wave_id);
            }
        }

        // Destroy losing boxes (old values for changed cells, staged values for no-ops).
        for (self.writes.items) |*entry| {
            entry.box.deinit(self.graph.allocator);
        }
        self.writes.clearRetainingCapacity();

        // Dispatch committed commands exactly once after state swap.
        const cmd_count = self.commands.items.len;
        self.committed = true;
        if (self.owns_phase) {
            self.graph.phase = self.prev_phase;
            self.owns_phase = false;
        }
        self.graph.stats.tx_commits += 1;
        self.graph.trace.record(.{
            .kind = .tx_commit,
            .revision = rev,
            .node = ids.NodeId.invalid(),
            .aux = changed_count,
        });

        for (self.commands.items) |cmd| {
            cmd.dispatch_fn(cmd.payload, cmd.request_id);
            cmd.destroy_fn(self.graph.allocator, cmd.payload);
        }
        self.commands.clearRetainingCapacity();

        return .{
            .revision = rev,
            .changed_cells = changed_count,
            .dispatched_commands = cmd_count,
        };
    }

    /// A nested commit: the outer transaction takes over every write and
    /// command, so they publish with it or are dropped with it.
    fn mergeInto(self: *Tx, outer: *Tx) !CommitResult {
        const a = self.graph.allocator;
        try outer.writes.ensureUnusedCapacity(a, self.writes.items.len);
        try outer.commands.ensureUnusedCapacity(a, self.commands.items.len);
        const staged = self.writes.items.len;
        outer.writes.appendSliceAssumeCapacity(self.writes.items);
        self.writes.clearRetainingCapacity();
        // Commands the outer transaction already holds keep their request id.
        for (self.commands.items) |cmd| {
            for (outer.commands.items) |existing| {
                if (existing.request_id == cmd.request_id) {
                    cmd.destroy_fn(a, cmd.payload);
                    break;
                }
            } else outer.commands.appendAssumeCapacity(cmd);
        }
        self.commands.clearRetainingCapacity();
        self.committed = true;
        return .{ .revision = self.graph.revision, .changed_cells = staged, .dispatched_commands = 0 };
    }
};

/// Run a transaction closure, committing on success and rolling back on error.
pub fn transact(
    graph: *graph_mod.Graph,
    ctx: anytype,
    comptime body: fn (*Tx, @TypeOf(ctx)) anyerror!void,
) !Tx.CommitResult {
    var tx = try Tx.begin(graph);
    defer tx.deinit();
    try body(&tx, ctx);
    return tx.commit();
}

test "transaction overlays writes, suppresses write-back no-op, and rolls back" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    const a = try cell_mod.Cell(i64).create(&g, 2);

    // A=2 -> 5 -> 2 produces zero observable change.
    var tx1 = try Tx.begin(&g);
    defer tx1.deinit();
    try tx1.set(a, 5);
    try std.testing.expectEqual(@as(i64, 5), try tx1.get(a));
    try tx1.set(a, 2);
    const r1 = try tx1.commit();
    try std.testing.expectEqual(@as(usize, 0), r1.changed_cells);
    try std.testing.expectEqual(@as(?u64, 1), a.revision(&g));

    // Rollback drops writes and queued commands.
    var fired: usize = 0;
    const Cmd = struct {
        hits: *usize,
        fn run(self: @This(), _: ids.RequestId) void {
            self.hits.* += 1;
        }
    };
    var tx2 = try Tx.begin(&g);
    try tx2.set(a, 99);
    try tx2.queueCommand(101, Cmd{ .hits = &fired }, Cmd.run);
    tx2.rollback();
    tx2.deinit();
    try std.testing.expectEqual(@as(i64, 2), try a.peek(&g));
    try std.testing.expectEqual(@as(usize, 0), fired);

    // Duplicate RequestId dispatches exactly once.
    var tx3 = try Tx.begin(&g);
    defer tx3.deinit();
    try tx3.set(a, 4);
    try tx3.queueCommand(7, Cmd{ .hits = &fired }, Cmd.run);
    try tx3.queueCommand(7, Cmd{ .hits = &fired }, Cmd.run);
    const r3 = try tx3.commit();
    try std.testing.expectEqual(@as(usize, 1), r3.changed_cells);
    try std.testing.expectEqual(@as(usize, 1), r3.dispatched_commands);
    try std.testing.expectEqual(@as(usize, 1), fired);
}

test "transaction savepoint rolls back nested edits and validators abort commit" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    const a = try cell_mod.Cell(i64).create(&g, 10);
    const b = try cell_mod.Cell(i64).create(&g, 20);

    var tx = try Tx.begin(&g);
    defer tx.deinit();
    try tx.set(a, 15);
    const sp = tx.savepoint();
    try tx.set(a, 999);
    try tx.set(b, 888);
    tx.rollbackTo(sp);
    try std.testing.expectEqual(@as(i64, 15), try tx.get(a));
    try std.testing.expectEqual(@as(i64, 20), try tx.get(b));
    const r = try tx.commit();
    try std.testing.expectEqual(@as(usize, 1), r.changed_cells);
    try std.testing.expectEqual(@as(i64, 15), try a.peek(&g));
    try std.testing.expectEqual(@as(i64, 20), try b.peek(&g));

    // Pre-commit validator rejects invalid state atomically.
    const Check = struct {
        target: cell_mod.Cell(i64),
        fn mustBePositive(self: *const @This(), t: *const Tx) anyerror!void {
            const mut_tx: *Tx = @constCast(t);
            if ((try mut_tx.get(self.target)) < 0) return error.InvalidBusinessState;
        }
    };
    const checker = Check{ .target = a };
    var bad_tx = try Tx.begin(&g);
    defer bad_tx.deinit();
    try bad_tx.set(a, -5);
    try bad_tx.addValidator(&checker, Check.mustBePositive);
    try std.testing.expectError(error.InvalidBusinessState, bad_tx.commit());
    bad_tx.rollback();
    try std.testing.expectEqual(@as(i64, 15), try a.peek(&g));
}

test "a large transaction keeps the last write to each cell" {
    var graph = graph_mod.Graph.init(std.testing.allocator);
    defer graph.deinit();
    var cells: [500]cell_mod.Cell(u32) = undefined;
    for (&cells) |*c| c.* = try cell_mod.Cell(u32).create(&graph, 0);
    var tx = try Tx.begin(&graph);
    defer tx.deinit();
    for (0..3) |pass| for (cells, 0..) |c, i| try tx.set(c, @intCast(pass * 1000 + i));
    const result = try tx.commit();
    try std.testing.expectEqual(@as(usize, 500), result.changed_cells);
    for (cells, 0..) |c, i| try std.testing.expectEqual(@as(u32, @intCast(2000 + i)), try c.peek(&graph));
}

test "an ambient transaction gathers cell writes and nested transactions" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    const a = try cell_mod.Cell(i64).create(&g, 1);
    const b = try cell_mod.Cell(i64).create(&g, 2);

    {
        var outer = try Tx.begin(&g);
        defer outer.deinit();
        g.ambient = &outer;
        defer g.ambient = null;
        try a.set(10);
        try std.testing.expectEqual(@as(i64, 10), try a.get());
        // Nothing is published yet.
        g.ambient = null;
        const committed_a = blk: {
            const saved = g.phase;
            g.phase = .idle;
            defer g.phase = saved;
            break :blk try a.get();
        };
        g.ambient = &outer;
        try std.testing.expectEqual(@as(i64, 1), committed_a);
        {
            var inner = try Tx.begin(&g);
            defer inner.deinit();
            try std.testing.expect(inner.parent == &outer);
            try inner.set(b, 20);
            try std.testing.expectEqual(@as(i64, 10), try inner.get(a));
            try inner.apply();
        }
        try std.testing.expectEqual(@as(i64, 20), try b.get());
        g.ambient = null;
        const res = try outer.commit();
        try std.testing.expectEqual(@as(usize, 2), res.changed_cells);
    }
    try std.testing.expectEqual(@as(i64, 10), try a.get());
    try std.testing.expectEqual(@as(i64, 20), try b.get());

    // A failure drops every write, the nested ones too.
    {
        var outer = try Tx.begin(&g);
        defer outer.deinit();
        g.ambient = &outer;
        defer g.ambient = null;
        try a.set(99);
        var inner = try Tx.begin(&g);
        defer inner.deinit();
        try inner.set(b, 99);
        try inner.apply();
    }
    try std.testing.expectEqual(@as(i64, 10), try a.get());
    try std.testing.expectEqual(@as(i64, 20), try b.get());
}
