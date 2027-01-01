//! Keyed sibling reconciliation engine matching spec/04-identity.md:
//! 1. Match common prefix.
//! 2. Match common suffix.
//! 3. Build a key-to-slot hash index for the unmatched middle.
//! 4. Reject duplicate sibling keys with parent path + both source locations.
//! 5. Replace a mount when `ComponentKindId` changes even if key matches.
//! 6. Compute LIS (Longest Increasing Subsequence) to minimize moves on reorder.
const std = @import("std");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const source_loc = @import("source_loc.zig");

pub const ExistingSibling = struct {
    mount: ids.MountId,
    key: ids.Key,
    kind: ids.ComponentKindId,
    loc: source_loc.SourceLoc = .none,
};

pub const DesiredSibling = struct {
    staged_index: u32,
    key: ids.Key,
    kind: ids.ComponentKindId,
    loc: source_loc.SourceLoc = .none,
};

pub const SlotAction = union(enum) {
    /// Existing mount matches key AND kind; keep it (update props/children).
    reuse: struct { old_index: usize, mount: ids.MountId, staged_index: u32, moved: bool },
    /// Existing mount matched key, but kind changed -> dispose old & mount new.
    replace_kind: struct { old_index: usize, old_mount: ids.MountId, staged_index: u32 },
    /// No existing mount matched this key -> allocate & mount new.
    create: struct { staged_index: u32 },
};

pub const ReconcilePlan = struct {
    allocator: std.mem.Allocator,
    common_prefix: usize,
    common_suffix: usize,
    actions: []SlotAction,
    unmount: []ids.MountId,
    moves_count: usize,

    pub fn deinit(self: *ReconcilePlan) void {
        self.allocator.free(self.actions);
        self.allocator.free(self.unmount);
        self.* = undefined;
    }
};

const KeyHashContext = struct {
    pub fn hash(_: KeyHashContext, k: ids.Key) u64 {
        return k.hashOf();
    }
    pub fn eql(_: KeyHashContext, a: ids.Key, b: ids.Key) bool {
        return a.eql(b);
    }
};

pub const KeyMap = std.HashMap(ids.Key, struct { index: usize, loc: source_loc.SourceLoc }, KeyHashContext, std.hash_map.default_max_load_percentage);

/// Reconcile `old_siblings` against `new_siblings` under `parent`.
/// Rejects duplicate keys in `new_siblings` deterministically via `diagnostic`.
pub fn plan(
    allocator: std.mem.Allocator,
    parent: ids.MountId,
    old_siblings: []const ExistingSibling,
    new_siblings: []const DesiredSibling,
    diagnostic: *errors.Diagnostic,
) errors.Error!ReconcilePlan {
    // Validate uniqueness of all desired sibling keys first so duplicate errors
    // report exact source locations before mutating any state.
    var seen_new = KeyMap.init(allocator);
    defer seen_new.deinit();
    for (new_siblings) |ds| {
        if (ds.key == .none) continue;
        const gop = try seen_new.getOrPut(ds.key);
        if (gop.found_existing) {
            diagnostic.recordDuplicateKey(parent, ds.key, gop.value_ptr.loc, ds.loc);
            return error.DuplicateKey;
        }
        gop.value_ptr.* = .{ .index = ds.staged_index, .loc = ds.loc };
    }

    var actions = try allocator.alloc(SlotAction, new_siblings.len);
    errdefer allocator.free(actions);

    const min_len = @min(old_siblings.len, new_siblings.len);

    // 1. Common prefix match (key AND kind must match to stay in prefix).
    var prefix: usize = 0;
    while (prefix < min_len and
        old_siblings[prefix].key.eql(new_siblings[prefix].key) and
        old_siblings[prefix].kind == new_siblings[prefix].kind) : (prefix += 1)
    {
        const os = old_siblings[prefix];
        const ns = new_siblings[prefix];
        actions[prefix] = .{ .reuse = .{
            .old_index = prefix,
            .mount = os.mount,
            .staged_index = ns.staged_index,
            .moved = false,
        } };
    }

    // 2. Common suffix match (key AND kind must match to stay in suffix).
    var suffix: usize = 0;
    while (suffix < min_len - prefix and
        old_siblings[old_siblings.len - 1 - suffix].key.eql(new_siblings[new_siblings.len - 1 - suffix].key) and
        old_siblings[old_siblings.len - 1 - suffix].kind == new_siblings[new_siblings.len - 1 - suffix].kind) : (suffix += 1)
    {
        const oi = old_siblings.len - 1 - suffix;
        const ni = new_siblings.len - 1 - suffix;
        const os = old_siblings[oi];
        const ns = new_siblings[ni];
        actions[ni] = .{ .reuse = .{
            .old_index = oi,
            .mount = os.mount,
            .staged_index = ns.staged_index,
            .moved = false,
        } };
    }

    const old_mid_end = old_siblings.len - suffix;
    const new_mid_end = new_siblings.len - suffix;
    const old_mid_len = old_mid_end - prefix;
    const new_mid_len = new_mid_end - prefix;

    // Fast zero-allocation path when every sibling matched in prefix or suffix.
    if (old_mid_len == 0 and new_mid_len == 0) {
        return .{
            .allocator = allocator,
            .common_prefix = prefix,
            .common_suffix = suffix,
            .actions = actions,
            .unmount = try allocator.alloc(ids.MountId, 0),
            .moves_count = 0,
        };
    }

    var used_old = try allocator.alloc(bool, old_mid_len);
    defer allocator.free(used_old);
    @memset(used_old, false);

    // 3. Build key-to-old-index map for unmatched middle.
    var old_index_map = KeyMap.init(allocator);
    defer old_index_map.deinit();
    for (old_siblings[prefix..old_mid_end], prefix..) |os, oi| {
        if (os.key == .none) continue;
        try old_index_map.put(os.key, .{ .index = oi, .loc = os.loc });
    }

    // Collect reused old indices to compute LIS for minimal move count.
    var matched_old_seq: std.ArrayList(usize) = .empty;
    defer matched_old_seq.deinit(allocator);
    var matched_new_pos: std.ArrayList(usize) = .empty;
    defer matched_new_pos.deinit(allocator);

    for (new_siblings[prefix..new_mid_end], prefix..) |ns, ni| {
        if (ns.key != .none) {
            if (old_index_map.get(ns.key)) |hit| {
                const oi = hit.index;
                used_old[oi - prefix] = true;
                const os = old_siblings[oi];
                if (os.kind == ns.kind) {
                    actions[ni] = .{ .reuse = .{
                        .old_index = oi,
                        .mount = os.mount,
                        .staged_index = ns.staged_index,
                        .moved = true,
                    } };
                    try matched_old_seq.append(allocator, oi);
                    try matched_new_pos.append(allocator, ni);
                } else {
                    actions[ni] = .{ .replace_kind = .{
                        .old_index = oi,
                        .old_mount = os.mount,
                        .staged_index = ns.staged_index,
                    } };
                }
                continue;
            }
        }
        actions[ni] = .{ .create = .{ .staged_index = ns.staged_index } };
    }

    // Mark LIS members as unmoved so only out-of-order siblings move.
    const lis_flags = try longestIncreasingSubsequence(allocator, matched_old_seq.items);
    defer allocator.free(lis_flags);
    var moves_count: usize = 0;
    for (lis_flags, 0..) |in_lis, k| {
        const ni = matched_new_pos.items[k];
        if (in_lis) {
            actions[ni].reuse.moved = false;
        } else {
            moves_count += 1;
        }
    }

    // 4. Gather removed old mounts.
    var unmount_list: std.ArrayList(ids.MountId) = .empty;
    errdefer unmount_list.deinit(allocator);
    for (used_old, prefix..) |was_used, oi| {
        if (!was_used) try unmount_list.append(allocator, old_siblings[oi].mount);
    }

    return .{
        .allocator = allocator,
        .common_prefix = prefix,
        .common_suffix = suffix,
        .actions = actions,
        .unmount = try unmount_list.toOwnedSlice(allocator),
        .moves_count = moves_count,
    };
}

/// Compute boolean membership mask for a Longest Increasing Subsequence in O(N log N).
fn longestIncreasingSubsequence(allocator: std.mem.Allocator, seq: []const usize) ![]bool {
    const n = seq.len;
    const in_lis = try allocator.alloc(bool, n);
    errdefer allocator.free(in_lis);
    @memset(in_lis, false);
    if (n == 0) return in_lis;

    var tails: std.ArrayList(usize) = .empty;
    defer tails.deinit(allocator);
    var prev = try allocator.alloc(?usize, n);
    defer allocator.free(prev);
    @memset(prev, null);

    for (seq, 0..) |val, i| {
        // Binary search for first tail >= val.
        var lo: usize = 0;
        var hi: usize = tails.items.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (seq[tails.items[mid]] < val) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if (lo > 0) prev[i] = tails.items[lo - 1];
        if (lo == tails.items.len) {
            try tails.append(allocator, i);
        } else {
            tails.items[lo] = i;
        }
    }

    var curr: ?usize = tails.items[tails.items.len - 1];
    while (curr) |idx| {
        in_lis[idx] = true;
        curr = prev[idx];
    }
    return in_lis;
}

test "keyed reconciliation handles prefix/suffix, reorder via LIS, kind replace, and duplicates" {
    var diag: errors.Diagnostic = .{};
    const parent = ids.MountId.init(0, 1);

    // Reorder A/B/C -> C/A/B keeps A and B unmoved (LIS length 2), moves only C!
    const old_abc = [_]ExistingSibling{
        .{ .mount = ids.MountId.init(1, 1), .key = ids.Key.name("a"), .kind = .label },
        .{ .mount = ids.MountId.init(2, 1), .key = ids.Key.name("b"), .kind = .input },
        .{ .mount = ids.MountId.init(3, 1), .key = ids.Key.name("c"), .kind = .label },
    };
    const new_cab = [_]DesiredSibling{
        .{ .staged_index = 10, .key = ids.Key.name("c"), .kind = .label },
        .{ .staged_index = 11, .key = ids.Key.name("a"), .kind = .label },
        .{ .staged_index = 12, .key = ids.Key.name("b"), .kind = .input },
    };
    var p = try plan(std.testing.allocator, parent, &old_abc, &new_cab, &diag);
    defer p.deinit();
    try std.testing.expectEqual(@as(usize, 1), p.moves_count);
    try std.testing.expect(p.actions[0].reuse.moved);
    try std.testing.expect(!p.actions[1].reuse.moved);
    try std.testing.expect(!p.actions[2].reuse.moved);
    try std.testing.expectEqual(@as(usize, 0), p.unmount.len);

    // Kind mismatch replaces mount even with identical key.
    const changed_kind = [_]DesiredSibling{
        .{ .staged_index = 10, .key = ids.Key.name("a"), .kind = .label },
        .{ .staged_index = 11, .key = ids.Key.name("b"), .kind = .button }, // was .input!
        .{ .staged_index = 12, .key = ids.Key.name("c"), .kind = .label },
    };
    var pk = try plan(std.testing.allocator, parent, &old_abc, &changed_kind, &diag);
    defer pk.deinit();
    try std.testing.expectEqual(@as(usize, 1), pk.common_prefix);
    try std.testing.expectEqual(@as(usize, 1), pk.common_suffix);
    try std.testing.expect(pk.actions[1] == .replace_kind);

    // Duplicate sibling key reports both source locations.
    const dup = [_]DesiredSibling{
        .{ .staged_index = 1, .key = ids.Key.name("x"), .kind = .label, .loc = .{ .file = "a.zig", .line = 5 } },
        .{ .staged_index = 2, .key = ids.Key.name("x"), .kind = .label, .loc = .{ .file = "a.zig", .line = 12 } },
    };
    try std.testing.expectError(error.DuplicateKey, plan(std.testing.allocator, parent, &.{}, &dup, &diag));
    try std.testing.expectEqual(errors.DiagnosticKind.duplicate_key, diag.kind);
}
