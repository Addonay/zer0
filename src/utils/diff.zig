//! Sequence diffing with common prefix/suffix trimming and Myers O(ND)
//! shortest edit scripts. Used for keyed list reconciliation and incremental
//! derived sequences without whole-list equality heuristics.
const std = @import("std");

pub const EditKind = enum {
    /// Element at `old_index` was kept and maps to `new_index`.
    keep,
    /// Element at `old_index` was removed from the source sequence.
    remove,
    /// Element at `new_index` was inserted into the target sequence.
    insert,
};

pub const EditOp = struct {
    kind: EditKind,
    old_index: usize,
    new_index: usize,
};

/// A compact edit range describing a contiguous change in the sequence.
pub const ChangeRange = struct {
    old_start: usize,
    old_end: usize,
    new_start: usize,
    new_end: usize,

    pub fn removedCount(self: ChangeRange) usize {
        return self.old_end - self.old_start;
    }

    pub fn insertedCount(self: ChangeRange) usize {
        return self.new_end - self.new_start;
    }
};

pub const DiffResult = struct {
    allocator: std.mem.Allocator,
    ops: []EditOp,
    common_prefix: usize,
    common_suffix: usize,
    distance: usize,

    pub fn deinit(self: *DiffResult) void {
        self.allocator.free(self.ops);
        self.* = undefined;
    }

    pub fn isIdentical(self: DiffResult) bool {
        return self.distance == 0;
    }

    /// Collect contiguous non-`keep` edit ops into coarse `ChangeRange` hunks.
    pub fn collectRanges(self: DiffResult, allocator: std.mem.Allocator) ![]ChangeRange {
        var ranges: std.ArrayList(ChangeRange) = .empty;
        errdefer ranges.deinit(allocator);

        var i: usize = 0;
        while (i < self.ops.len) {
            if (self.ops[i].kind == .keep) {
                i += 1;
                continue;
            }
            const first = self.ops[i];
            var old_start = first.old_index;
            var old_end = first.old_index;
            var new_start = first.new_index;
            var new_end = first.new_index;
            switch (first.kind) {
                .remove => old_end = first.old_index + 1,
                .insert => new_end = first.new_index + 1,
                .keep => unreachable,
            }
            i += 1;
            while (i < self.ops.len and self.ops[i].kind != .keep) : (i += 1) {
                const op = self.ops[i];
                switch (op.kind) {
                    .remove => {
                        if (old_end == old_start) old_start = op.old_index;
                        old_end = op.old_index + 1;
                    },
                    .insert => {
                        if (new_end == new_start) new_start = op.new_index;
                        new_end = op.new_index + 1;
                    },
                    .keep => unreachable,
                }
            }
            try ranges.append(allocator, .{
                .old_start = old_start,
                .old_end = old_end,
                .new_start = new_start,
                .new_end = new_end,
            });
        }
        return ranges.toOwnedSlice(allocator);
    }
};

pub fn eqlDefault(comptime T: type) fn (T, T) bool {
    return struct {
        fn eql(a: T, b: T) bool {
            return std.meta.eql(a, b);
        }
    }.eql;
}

/// Compute a shortest edit script between `old` and `new` using `eql`.
/// Common prefixes and suffixes are skipped before running Myers' algorithm.
/// Caller owns the returned `DiffResult` and must call `deinit()`.
pub fn diff(
    comptime T: type,
    allocator: std.mem.Allocator,
    old: []const T,
    new: []const T,
    comptime eql: fn (T, T) bool,
) !DiffResult {
    var prefix: usize = 0;
    const min_len = @min(old.len, new.len);
    while (prefix < min_len and eql(old[prefix], new[prefix])) : (prefix += 1) {}

    var suffix: usize = 0;
    while (suffix < min_len - prefix and eql(old[old.len - 1 - suffix], new[new.len - 1 - suffix])) : (suffix += 1) {}

    const mid_old = old[prefix .. old.len - suffix];
    const mid_new = new[prefix .. new.len - suffix];

    var ops: std.ArrayList(EditOp) = .empty;
    errdefer ops.deinit(allocator);
    try ops.ensureTotalCapacity(allocator, old.len + new.len);

    // Emit common prefix keeps.
    for (0..prefix) |i| {
        ops.appendAssumeCapacity(.{ .kind = .keep, .old_index = i, .new_index = i });
    }

    var distance: usize = 0;
    if (mid_old.len == 0) {
        for (0..mid_new.len) |j| {
            ops.appendAssumeCapacity(.{
                .kind = .insert,
                .old_index = prefix,
                .new_index = prefix + j,
            });
        }
        distance = mid_new.len;
    } else if (mid_new.len == 0) {
        for (0..mid_old.len) |i| {
            ops.appendAssumeCapacity(.{
                .kind = .remove,
                .old_index = prefix + i,
                .new_index = prefix,
            });
        }
        distance = mid_old.len;
    } else {
        var mid_ops: std.ArrayList(EditOp) = .empty;
        defer mid_ops.deinit(allocator);
        distance = try myers(T, allocator, mid_old, mid_new, prefix, eql, &mid_ops);
        try ops.appendSlice(allocator, mid_ops.items);
    }

    // Emit common suffix keeps.
    const old_suffix_start = old.len - suffix;
    const new_suffix_start = new.len - suffix;
    for (0..suffix) |k| {
        ops.appendAssumeCapacity(.{
            .kind = .keep,
            .old_index = old_suffix_start + k,
            .new_index = new_suffix_start + k,
        });
    }

    return .{
        .allocator = allocator,
        .ops = try ops.toOwnedSlice(allocator),
        .common_prefix = prefix,
        .common_suffix = suffix,
        .distance = distance,
    };
}

/// Convenience wrapper using `std.meta.eql`.
pub fn diffDefault(
    comptime T: type,
    allocator: std.mem.Allocator,
    old: []const T,
    new: []const T,
) !DiffResult {
    return diff(T, allocator, old, new, eqlDefault(T));
}

/// Reconstruct the target slice from `old`, `new` and a `DiffResult`.
/// Useful for verifying edit scripts and applying staged patches.
pub fn reconstruct(
    comptime T: type,
    allocator: std.mem.Allocator,
    old: []const T,
    new: []const T,
    result: DiffResult,
) ![]T {
    var out: std.ArrayList(T) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, new.len);
    for (result.ops) |op| {
        switch (op.kind) {
            .keep => out.appendAssumeCapacity(old[op.old_index]),
            .insert => out.appendAssumeCapacity(new[op.new_index]),
            .remove => {},
        }
    }
    return out.toOwnedSlice(allocator);
}

fn myers(
    comptime T: type,
    allocator: std.mem.Allocator,
    old: []const T,
    new: []const T,
    base: usize,
    comptime eql: fn (T, T) bool,
    out: *std.ArrayList(EditOp),
) !usize {
    const n = old.len;
    const m = new.len;
    const max_d = n + m;
    const stride = 2 * max_d + 1;
    const offset: isize = @intCast(max_d);

    const v = try allocator.alloc(isize, stride);
    defer allocator.free(v);
    @memset(v, -1);

    // Save a snapshot of `v` for the active band `[-d..d]` at each edit step.
    var trace: std.ArrayList([]isize) = .empty;
    defer {
        for (trace.items) |row| allocator.free(row);
        trace.deinit(allocator);
    }

    v[@intCast(offset + 1)] = 0;

    var found_d: usize = max_d;
    outer: for (0..max_d + 1) |d| {
        const di: isize = @intCast(d);
        const snap = try allocator.alloc(isize, 2 * d + 1);
        errdefer allocator.free(snap);
        for (0..2 * d + 1) |idx| {
            const k: isize = -di + @as(isize, @intCast(idx));
            snap[idx] = v[@intCast(k + offset)];
        }
        try trace.append(allocator, snap);

        var k: isize = -di;
        while (k <= di) : (k += 2) {
            const x_start: isize = if (k == -di or (k != di and v[@intCast(k - 1 + offset)] < v[@intCast(k + 1 + offset)]))
                v[@intCast(k + 1 + offset)]
            else
                v[@intCast(k - 1 + offset)] + 1;

            var x = x_start;
            var y = x - k;
            while (x < @as(isize, @intCast(n)) and y < @as(isize, @intCast(m)) and
                eql(old[@intCast(x)], new[@intCast(y)]))
            {
                x += 1;
                y += 1;
            }
            v[@intCast(k + offset)] = x;
            if (x >= @as(isize, @intCast(n)) and y >= @as(isize, @intCast(m))) {
                found_d = d;
                break :outer;
            }
        }
    }

    // Backtrack from (n, m) to (0, 0).
    var rev: std.ArrayList(EditOp) = .empty;
    defer rev.deinit(allocator);
    try rev.ensureTotalCapacity(allocator, n + m);

    var x: isize = @intCast(n);
    var y: isize = @intCast(m);
    var d_idx = found_d;
    while (true) {
        const di: isize = @intCast(d_idx);
        const k = x - y;
        const snap = trace.items[d_idx];
        const snapAt = struct {
            fn get(row: []const isize, d_val: isize, diag: isize) isize {
                const idx = diag + d_val;
                if (idx < 0 or idx >= @as(isize, @intCast(row.len))) return -1;
                return row[@intCast(idx)];
            }
        }.get;

        const prev_k: isize = if (d_idx == 0)
            0
        else if (k == -di or (k != di and snapAt(snap, di, k - 1) < snapAt(snap, di, k + 1)))
            k + 1
        else
            k - 1;

        const prev_x: isize = if (d_idx == 0) 0 else snapAt(snap, di, prev_k);
        const prev_y: isize = if (d_idx == 0) 0 else prev_x - prev_k;

        while (x > prev_x and y > prev_y) {
            x -= 1;
            y -= 1;
            rev.appendAssumeCapacity(.{
                .kind = .keep,
                .old_index = base + @as(usize, @intCast(x)),
                .new_index = base + @as(usize, @intCast(y)),
            });
        }

        if (d_idx == 0) break;

        if (x == prev_x) {
            y -= 1;
            rev.appendAssumeCapacity(.{
                .kind = .insert,
                .old_index = base + @as(usize, @intCast(x)),
                .new_index = base + @as(usize, @intCast(y)),
            });
        } else {
            x -= 1;
            rev.appendAssumeCapacity(.{
                .kind = .remove,
                .old_index = base + @as(usize, @intCast(x)),
                .new_index = base + @as(usize, @intCast(y)),
            });
        }
        d_idx -= 1;
    }

    try out.ensureUnusedCapacity(allocator, rev.items.len);
    var i = rev.items.len;
    while (i > 0) {
        i -= 1;
        out.appendAssumeCapacity(rev.items[i]);
    }
    return found_d;
}

/// Pair of indices matching unchanged or moved keyed items across a reorder.
pub const KeyMatch = struct {
    old_index: usize,
    new_index: usize,
};

/// Result of keyed sequence matching: common prefix/suffix count plus the
/// matched/inserted/removed index lists for the unmatched middle region.
pub const KeyedPlan = struct {
    allocator: std.mem.Allocator,
    common_prefix: usize,
    common_suffix: usize,
    /// Matched pairs inside the middle window, ordered by `new_index`.
    moved: []KeyMatch,
    /// Indices from `old` inside the middle window that are no longer present.
    removed: []usize,
    /// Indices from `new` inside the middle window that did not exist in `old`.
    inserted: []usize,

    pub fn deinit(self: *KeyedPlan) void {
        self.allocator.free(self.moved);
        self.allocator.free(self.removed);
        self.allocator.free(self.inserted);
        self.* = undefined;
    }
};

/// Build a keyed reconciliation plan between unique `old_keys` and `new_keys`.
/// Matches common prefix and suffix first, then hashes the remaining `old` keys
/// for O(N) middle matching. Returns `error.DuplicateKey` if a key repeats.
pub fn planKeyed(
    comptime K: type,
    allocator: std.mem.Allocator,
    old_keys: []const K,
    new_keys: []const K,
) !KeyedPlan {
    var prefix: usize = 0;
    const min_len = @min(old_keys.len, new_keys.len);
    while (prefix < min_len and std.meta.eql(old_keys[prefix], new_keys[prefix])) : (prefix += 1) {}

    var suffix: usize = 0;
    while (suffix < min_len - prefix and
        std.meta.eql(old_keys[old_keys.len - 1 - suffix], new_keys[new_keys.len - 1 - suffix])) : (suffix += 1)
    {}

    const old_end = old_keys.len - suffix;
    const new_end = new_keys.len - suffix;

    var old_map = std.AutoHashMap(K, usize).init(allocator);
    defer old_map.deinit();
    var seen_new = std.AutoHashMap(K, void).init(allocator);
    defer seen_new.deinit();

    // Check duplicate keys in prefix/suffix as well.
    for (0..prefix) |i| {
        if ((try seen_new.fetchPut(new_keys[i], {})) != null) return error.DuplicateKey;
    }
    for (new_end..new_keys.len) |i| {
        if ((try seen_new.fetchPut(new_keys[i], {})) != null) return error.DuplicateKey;
    }
    for (old_keys[prefix..old_end], prefix..) |key, old_idx| {
        if (seen_new.contains(key)) return error.DuplicateKey;
        const gop = try old_map.getOrPut(key);
        if (gop.found_existing) return error.DuplicateKey;
        gop.value_ptr.* = old_idx;
    }

    var used_old = try allocator.alloc(bool, old_end - prefix);
    defer allocator.free(used_old);
    @memset(used_old, false);

    var moved: std.ArrayList(KeyMatch) = .empty;
    errdefer moved.deinit(allocator);
    var inserted: std.ArrayList(usize) = .empty;
    errdefer inserted.deinit(allocator);
    var removed: std.ArrayList(usize) = .empty;
    errdefer removed.deinit(allocator);

    for (new_keys[prefix..new_end], prefix..) |key, new_idx| {
        if ((try seen_new.fetchPut(key, {})) != null) return error.DuplicateKey;
        if (old_map.get(key)) |old_idx| {
            used_old[old_idx - prefix] = true;
            try moved.append(allocator, .{ .old_index = old_idx, .new_index = new_idx });
        } else {
            try inserted.append(allocator, new_idx);
        }
    }

    for (used_old, prefix..) |was_used, old_idx| {
        if (!was_used) try removed.append(allocator, old_idx);
    }

    return .{
        .allocator = allocator,
        .common_prefix = prefix,
        .common_suffix = suffix,
        .moved = try moved.toOwnedSlice(allocator),
        .removed = try removed.toOwnedSlice(allocator),
        .inserted = try inserted.toOwnedSlice(allocator),
    };
}

test "diff identifies empty and identical sequences" {
    var same = try diffDefault(u8, std.testing.allocator, "abc", "abc");
    defer same.deinit();
    try std.testing.expect(same.isIdentical());
    try std.testing.expectEqual(@as(usize, 3), same.common_prefix);
    try std.testing.expectEqual(@as(usize, 3), same.ops.len);

    var ins = try diffDefault(u8, std.testing.allocator, "", "xyz");
    defer ins.deinit();
    try std.testing.expectEqual(@as(usize, 3), ins.distance);
    const built = try reconstruct(u8, std.testing.allocator, "", "xyz", ins);
    defer std.testing.allocator.free(built);
    try std.testing.expectEqualStrings("xyz", built);

    var del = try diffDefault(u8, std.testing.allocator, "xyz", "");
    defer del.deinit();
    try std.testing.expectEqual(@as(usize, 3), del.distance);
    const empty = try reconstruct(u8, std.testing.allocator, "xyz", "", del);
    defer std.testing.allocator.free(empty);
    try std.testing.expectEqualStrings("", empty);
}

test "diff produces shortest edit script and reconstructs" {
    const cases = [_][2][]const u8{
        .{ "abcdef", "azced" },
        .{ "kitten", "sitting" },
        .{ "ABCABBA", "CBABAC" },
        .{ "prefix-old-suffix", "prefix-new-item-suffix" },
        .{ "aaaa", "aa" },
    };
    for (cases) |pair| {
        var result = try diffDefault(u8, std.testing.allocator, pair[0], pair[1]);
        defer result.deinit();
        const rebuilt = try reconstruct(u8, std.testing.allocator, pair[0], pair[1], result);
        defer std.testing.allocator.free(rebuilt);
        try std.testing.expectEqualStrings(pair[1], rebuilt);
    }

    var r = try diffDefault(u8, std.testing.allocator, "prefix-old-suffix", "prefix-new-suffix");
    defer r.deinit();
    try std.testing.expectEqual(@as(usize, 7), r.common_prefix);
    try std.testing.expectEqual(@as(usize, 7), r.common_suffix);
    const hunks = try r.collectRanges(std.testing.allocator);
    defer std.testing.allocator.free(hunks);
    try std.testing.expectEqual(@as(usize, 1), hunks.len);
    try std.testing.expectEqual(@as(usize, 7), hunks[0].old_start);
    try std.testing.expectEqual(@as(usize, 10), hunks[0].old_end);
    try std.testing.expectEqual(@as(usize, 7), hunks[0].new_start);
    try std.testing.expectEqual(@as(usize, 10), hunks[0].new_end);
}

test "keyed plan matches reorder, insert, remove and rejects duplicates" {
    const old_keys = [_]u32{ 1, 2, 3, 4, 5 };
    const new_keys = [_]u32{ 1, 4, 6, 2, 5 };
    var plan = try planKeyed(u32, std.testing.allocator, &old_keys, &new_keys);
    defer plan.deinit();

    try std.testing.expectEqual(@as(usize, 1), plan.common_prefix);
    try std.testing.expectEqual(@as(usize, 1), plan.common_suffix);
    try std.testing.expectEqual(@as(usize, 2), plan.moved.len);
    try std.testing.expectEqual(@as(usize, 3), plan.moved[0].old_index);
    try std.testing.expectEqual(@as(usize, 1), plan.moved[0].new_index);
    try std.testing.expectEqual(@as(usize, 1), plan.moved[1].old_index);
    try std.testing.expectEqual(@as(usize, 3), plan.moved[1].new_index);
    try std.testing.expectEqualSlices(usize, &.{2}, plan.removed);
    try std.testing.expectEqualSlices(usize, &.{2}, plan.inserted);

    const dup = [_]u32{ 1, 2, 2 };
    try std.testing.expectError(error.DuplicateKey, planKeyed(u32, std.testing.allocator, &old_keys, &dup));
}
