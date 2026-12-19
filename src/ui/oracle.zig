//! Differential UI reconciliation oracle (spec/07-invalidation.md):
//! replays identical seeded event streams (insert, remove, reorder, kind swap,
//! label/prop edit) twice — once with incremental reconciliation and once with
//! full rebuild — asserting bit-exact topology, order, keys, kinds, labels,
//! and invariants after every event.
const std = @import("std");
const utils = @import("../utils/root.zig");
const reactive = @import("../reactive/root.zig");
const ids = @import("ids.zig");
const descriptor = @import("descriptor.zig");
const tree_mod = @import("tree.zig");
const reconciler_mod = @import("reconciler.zig");

const ItemSpec = struct {
    id: u64,
    kind: ids.ComponentKindId,
    label_num: u32,
};

fn emitList(staged: *descriptor.StagedTree, items: []const ItemSpec) !void {
    try staged.text_bytes.ensureTotalCapacity(staged.allocator, items.len * 32 + 64);
    for (items) |item| {
        const idx = try staged.appendNode(0, ids.Key.item(item.id), item.kind, .none);
        var buf: [24]u8 = undefined;
        const text = try std.fmt.bufPrint(&buf, "item-{d}", .{item.label_num});
        staged.nodes.items[idx].label_slice = try staged.copyString(text);
    }
}

fn assertTreesEqual(a: *const tree_mod.MountTree, b: *const tree_mod.MountTree) !void {
    var ca: std.ArrayList(ids.MountId) = .empty;
    defer ca.deinit(std.testing.allocator);
    var cb: std.ArrayList(ids.MountId) = .empty;
    defer cb.deinit(std.testing.allocator);
    try a.childrenOf(a.root_id, &ca);
    try b.childrenOf(b.root_id, &cb);
    try std.testing.expectEqual(ca.items.len, cb.items.len);

    for (ca.items, cb.items) |ma, mb| {
        try std.testing.expect(a.keyOf(ma).eql(b.keyOf(mb)));
        try std.testing.expectEqual(a.resolveConst(ma).?.kind, b.resolveConst(mb).?.kind);
        const la = a.labelOf(ma) orelse "";
        const lb = b.labelOf(mb) orelse "";
        try std.testing.expectEqualStrings(la, lb);
    }
    a.verifyInvariants();
    b.verifyInvariants();
}

pub fn runDifferentialUiOracle(seed: u64, steps: usize) !void {
    var rng = utils.rng.SplitMix64.init(seed);

    var g_inc = reactive.Graph.init(std.testing.allocator);
    defer g_inc.deinit();
    var s_inc = reactive.ScopeTree.init(&g_inc);
    defer s_inc.deinit();
    var t_inc = try tree_mod.MountTree.init(std.testing.allocator, 1, &g_inc, &s_inc);
    defer t_inc.deinit();
    var r_inc = reconciler_mod.Reconciler.init(&t_inc);
    defer r_inc.deinit();

    var g_full = reactive.Graph.init(std.testing.allocator);
    defer g_full.deinit();
    var s_full = reactive.ScopeTree.init(&g_full);
    defer s_full.deinit();
    var t_full = try tree_mod.MountTree.init(std.testing.allocator, 2, &g_full, &s_full);
    defer t_full.deinit();
    var r_full = reconciler_mod.Reconciler.init(&t_full);
    defer r_full.deinit();

    var staged = descriptor.StagedTree.init(std.testing.allocator);
    defer staged.deinit();

    var items: std.ArrayList(ItemSpec) = .empty;
    defer items.deinit(std.testing.allocator);
    var next_id: u64 = 1;

    for (0..steps) |_| {
        const op = rng.next() % 5;
        switch (op) {
            0 => { // insert at random position
                if (items.items.len < 24) {
                    const pos = if (items.items.len == 0) 0 else @as(usize, @intCast(rng.next() % (items.items.len + 1)));
                    const kind: ids.ComponentKindId = if ((rng.next() & 1) == 0) .label else .button;
                    try items.insert(std.testing.allocator, pos, .{
                        .id = next_id,
                        .kind = kind,
                        .label_num = @intCast(rng.next() % 100),
                    });
                    next_id += 1;
                }
            },
            1 => { // remove random element
                if (items.items.len > 0) {
                    const pos: usize = @intCast(rng.next() % items.items.len);
                    _ = items.orderedRemove(pos);
                }
            },
            2 => { // swap two random elements
                if (items.items.len >= 2) {
                    const i: usize = @intCast(rng.next() % items.items.len);
                    const j: usize = @intCast(rng.next() % items.items.len);
                    std.mem.swap(ItemSpec, &items.items[i], &items.items[j]);
                }
            },
            3 => { // mutate label
                if (items.items.len > 0) {
                    const i: usize = @intCast(rng.next() % items.items.len);
                    items.items[i].label_num = @intCast(rng.next() % 100);
                }
            },
            else => { // replace component kind on same key
                if (items.items.len > 0) {
                    const i: usize = @intCast(rng.next() % items.items.len);
                    items.items[i].kind = if (items.items[i].kind == .label) .button else .label;
                }
            },
        }

        try staged.begin(r_inc.nextEpoch());
        try emitList(&staged, items.items);
        staged.end();

        try r_inc.commit(&staged);
        try r_full.fullRebuild(&staged);
        try assertTreesEqual(&t_inc, &t_full);
    }
}

test "differential UI oracle matches full rebuild across 600 randomized events" {
    try runDifferentialUiOracle(0xcafe_babe_0001_2026, 300);
    try runDifferentialUiOracle(0x9876_5432_10fe_dcba, 300);
}
