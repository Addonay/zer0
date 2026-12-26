//! Differential reference oracle and randomized property tests matching
//! spec/07-invalidation.md and spec/53-internals.md. Replays identical seeded
//! streams of cell writes, multi-write transactions, write-back no-ops, and
//! dynamic conditional branch flips against both the incremental `Graph` and a
//! brute-force full-recompute model, asserting bit-exact equality at every step.
const std = @import("std");
const utils = @import("../utils/root.zig");
const graph_mod = @import("graph.zig");
const reads_mod = @import("reads.zig");
const cell_mod = @import("cell.zig");
const memo_mod = @import("memo.zig");
const tx_mod = @import("tx.zig");

const CellCount = 6;
const BoolCount = 3;

/// Dead-simple brute-force model evaluated from scratch on every assertion.
const ReferenceModel = struct {
    nums: [CellCount]i64,
    flags: [BoolCount]bool,

    fn b0(self: *const ReferenceModel) i64 {
        return self.nums[0] + self.nums[1];
    }

    fn b1(self: *const ReferenceModel) i64 {
        return if (self.flags[0]) self.nums[2] * 2 else self.nums[3] - 1;
    }

    fn b2(self: *const ReferenceModel) i64 {
        return if (self.flags[1]) self.b0() + self.nums[4] else self.nums[5];
    }

    fn b3(self: *const ReferenceModel) i64 {
        return self.b1() +% self.b2();
    }

    fn b4(self: *const ReferenceModel) i64 {
        // Diamond reading both b0 and b2 (which depends on b0 when flags[1] is true).
        return (self.b0() * 3) +% self.b2();
    }

    fn top(self: *const ReferenceModel) i64 {
        return if (self.flags[2]) self.b3() +% self.b4() else self.b1() -% self.b0();
    }
};

fn buildReactiveMirrors(
    g: *graph_mod.Graph,
    nums: [CellCount]cell_mod.Cell(i64),
    flags: [BoolCount]cell_mod.Cell(bool),
) !struct {
    b0: memo_mod.Memo(i64),
    b1: memo_mod.Memo(i64),
    b2: memo_mod.Memo(i64),
    b3: memo_mod.Memo(i64),
    b4: memo_mod.Memo(i64),
    top: memo_mod.Memo(i64),
} {
    const B0 = struct {
        n0: cell_mod.Cell(i64),
        n1: cell_mod.Cell(i64),
        fn run(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            return (try r.get(c.n0)) + (try r.get(c.n1));
        }
    };
    const b0 = try memo_mod.Memo(i64).create(g, B0{ .n0 = nums[0], .n1 = nums[1] }, B0.run);

    const B1 = struct {
        f0: cell_mod.Cell(bool),
        n2: cell_mod.Cell(i64),
        n3: cell_mod.Cell(i64),
        fn run(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            if (try r.get(c.f0)) return (try r.get(c.n2)) * 2;
            return (try r.get(c.n3)) - 1;
        }
    };
    const b1 = try memo_mod.Memo(i64).create(g, B1{ .f0 = flags[0], .n2 = nums[2], .n3 = nums[3] }, B1.run);

    const B2 = struct {
        f1: cell_mod.Cell(bool),
        b0: memo_mod.Memo(i64),
        n4: cell_mod.Cell(i64),
        n5: cell_mod.Cell(i64),
        fn run(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            if (try r.get(c.f1)) return (try r.get(c.b0)) + (try r.get(c.n4));
            return r.get(c.n5);
        }
    };
    const b2 = try memo_mod.Memo(i64).create(g, B2{ .f1 = flags[1], .b0 = b0, .n4 = nums[4], .n5 = nums[5] }, B2.run);

    const B3 = struct {
        b1: memo_mod.Memo(i64),
        b2: memo_mod.Memo(i64),
        fn run(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            return (try r.get(c.b1)) +% (try r.get(c.b2));
        }
    };
    const b3 = try memo_mod.Memo(i64).create(g, B3{ .b1 = b1, .b2 = b2 }, B3.run);

    const B4 = struct {
        b0: memo_mod.Memo(i64),
        b2: memo_mod.Memo(i64),
        fn run(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            return ((try r.get(c.b0)) * 3) +% (try r.get(c.b2));
        }
    };
    const b4 = try memo_mod.Memo(i64).create(g, B4{ .b0 = b0, .b2 = b2 }, B4.run);

    const Top = struct {
        f2: cell_mod.Cell(bool),
        b0: memo_mod.Memo(i64),
        b1: memo_mod.Memo(i64),
        b3: memo_mod.Memo(i64),
        b4: memo_mod.Memo(i64),
        fn run(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            if (try r.get(c.f2)) return (try r.get(c.b3)) +% (try r.get(c.b4));
            return (try r.get(c.b1)) -% (try r.get(c.b0));
        }
    };
    const top = try memo_mod.Memo(i64).create(g, Top{ .f2 = flags[2], .b0 = b0, .b1 = b1, .b3 = b3, .b4 = b4 }, Top.run);

    return .{ .b0 = b0, .b1 = b1, .b2 = b2, .b3 = b3, .b4 = b4, .top = top };
}

/// Run a deterministic seeded differential test comparing incremental evaluation
/// against the brute-force reference oracle for `steps` randomized transactions.
pub fn runDifferentialOracle(allocator: std.mem.Allocator, seed: u64, steps: usize) !void {
    var rng = utils.rng.SplitMix64.init(seed);
    var model: ReferenceModel = .{
        .nums = .{ 1, 2, 3, 4, 5, 6 },
        .flags = .{ true, false, true },
    };

    var g = graph_mod.Graph.init(allocator);
    defer g.deinit();

    var nums: [CellCount]cell_mod.Cell(i64) = undefined;
    for (&nums, 0..) |*slot, i| slot.* = try cell_mod.Cell(i64).create(&g, model.nums[i]);
    var flags: [BoolCount]cell_mod.Cell(bool) = undefined;
    for (&flags, 0..) |*slot, i| slot.* = try cell_mod.Cell(bool).create(&g, model.flags[i]);

    const m = try buildReactiveMirrors(&g, nums, flags);

    for (0..steps) |step| {
        var tx = try tx_mod.Tx.begin(&g);
        defer tx.deinit();

        const writes = 1 + @as(usize, @intCast(rng.next() % 4));
        const sp = tx.savepoint();
        for (0..writes) |_| {
            const pick = rng.next() % (CellCount + BoolCount);
            if (pick < CellCount) {
                const idx: usize = @intCast(pick);
                const val: i64 = @rem(@as(i64, @bitCast(rng.next())), 500);
                try tx.set(nums[idx], val);
            } else {
                const idx: usize = @intCast(pick - CellCount);
                const val = (rng.next() & 1) == 1;
                try tx.set(flags[idx], val);
            }
        }

        // Occasionally roll back to savepoint to verify oracle stays in sync.
        if ((step % 11) == 0) {
            tx.rollbackTo(sp);
            _ = try tx.commit();
        } else {
            // Mirror committed writes into the reference model before commit.
            for (0..CellCount) |i| model.nums[i] = try tx.get(nums[i]);
            for (0..BoolCount) |i| model.flags[i] = try tx.get(flags[i]);
            _ = try tx.commit();
        }

        // Randomly query subset or all derived nodes to stress lazy `.check` skipping.
        if ((step & 1) == 0) {
            try std.testing.expectEqual(model.top(), try m.top.peek(&g));
        } else {
            try std.testing.expectEqual(model.b0(), try m.b0.peek(&g));
            try std.testing.expectEqual(model.b1(), try m.b1.peek(&g));
            try std.testing.expectEqual(model.b2(), try m.b2.peek(&g));
            try std.testing.expectEqual(model.b3(), try m.b3.peek(&g));
            try std.testing.expectEqual(model.b4(), try m.b4.peek(&g));
            try std.testing.expectEqual(model.top(), try m.top.peek(&g));
        }

        g.verifyInvariants();
    }
}

test "differential oracle agrees across 1500 randomized transactions and flips" {
    try runDifferentialOracle(std.testing.allocator, 0xdead_beef_cafe_0001, 750);
    try runDifferentialOracle(std.testing.allocator, 0x1234_5678_9abc_def0, 750);
}

test "differential oracle catches deliberately corrupted revision via invariant" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    const a = try cell_mod.Cell(i64).create(&g, 10);
    const Ctx = struct {
        a: cell_mod.Cell(i64),
        fn run(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            return (try r.get(c.a)) + 1;
        }
    };
    const m = try memo_mod.Memo(i64).create(&g, Ctx{ .a = a }, Ctx.run);
    try std.testing.expectEqual(@as(i64, 11), try m.peek(&g));

    // Deliberately inject a stale observed_rev on the edge to verify detection.
    const edge_id = g.edges.depsOf(m.nodeId().slot)[0];
    g.edges.edgeAtMut(edge_id).observed_rev = 999;
    g.resolveNode(m.nodeId()).?.state = .check;
    // Checking must notice observed_rev mismatch (1 != 999) and recompute cleanly!
    try std.testing.expectEqual(@as(i64, 11), try m.peek(&g));
    try std.testing.expectEqual(@as(u64, 1), g.edges.edgeAt(edge_id).observed_rev);
}
