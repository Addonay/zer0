//! Sorting and searching with explicit comparison functions.
const std = @import("std");

pub fn insertion(
    comptime T: type,
    items: []T,
    context: anytype,
    comptime lessThan: fn (@TypeOf(context), T, T) bool,
) void {
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        const value = items[i];
        var j = i;
        while (j > 0 and lessThan(context, value, items[j - 1])) : (j -= 1) {
            items[j] = items[j - 1];
        }
        items[j] = value;
    }
}

/// Stable merge sort using caller-provided scratch space.
pub fn stable(
    comptime T: type,
    items: []T,
    scratch: []T,
    context: anytype,
    comptime lessThan: fn (@TypeOf(context), T, T) bool,
) void {
    std.debug.assert(scratch.len >= items.len);
    mergeSort(T, items, scratch[0..items.len], context, lessThan);
}

fn mergeSort(
    comptime T: type,
    items: []T,
    scratch: []T,
    context: anytype,
    comptime lessThan: fn (@TypeOf(context), T, T) bool,
) void {
    if (items.len <= 1) return;
    const mid = items.len / 2;
    mergeSort(T, items[0..mid], scratch[0..mid], context, lessThan);
    mergeSort(T, items[mid..], scratch[mid..], context, lessThan);

    var left: usize = 0;
    var right: usize = mid;
    var out: usize = 0;
    while (left < mid and right < items.len) : (out += 1) {
        if (lessThan(context, items[right], items[left])) {
            scratch[out] = items[right];
            right += 1;
        } else {
            scratch[out] = items[left];
            left += 1;
        }
    }
    while (left < mid) : ({
        left += 1;
        out += 1;
    }) scratch[out] = items[left];
    while (right < items.len) : ({
        right += 1;
        out += 1;
    }) scratch[out] = items[right];
    @memcpy(items, scratch[0..items.len]);
}

/// Stable sort that allocates its own scratch space.
pub fn stableAlloc(
    comptime T: type,
    allocator: std.mem.Allocator,
    items: []T,
    context: anytype,
    comptime lessThan: fn (@TypeOf(context), T, T) bool,
) !void {
    const scratch = try allocator.alloc(T, items.len);
    defer allocator.free(scratch);
    stable(T, items, scratch, context, lessThan);
}

pub fn isSorted(
    comptime T: type,
    items: []const T,
    context: anytype,
    comptime lessThan: fn (@TypeOf(context), T, T) bool,
) bool {
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        if (lessThan(context, items[i], items[i - 1])) return false;
    }
    return true;
}

/// First index whose value is not less than `key`.
pub fn lowerBound(
    comptime T: type,
    items: []const T,
    context: anytype,
    comptime lessThan: fn (@TypeOf(context), T, T) bool,
    key: T,
) usize {
    var lo: usize = 0;
    var hi: usize = items.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (lessThan(context, items[mid], key)) lo = mid + 1 else hi = mid;
    }
    return lo;
}

/// First index whose value is greater than `key`.
pub fn upperBound(
    comptime T: type,
    items: []const T,
    context: anytype,
    comptime lessThan: fn (@TypeOf(context), T, T) bool,
    key: T,
) usize {
    var lo: usize = 0;
    var hi: usize = items.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (lessThan(context, key, items[mid])) hi = mid else lo = mid + 1;
    }
    return lo;
}

const ascending = struct {
    fn less(_: void, a: u32, b: u32) bool {
        return a < b;
    }
};

test "stable sort keeps equal elements in order" {
    const Item = struct { rank: u8, tag: u8 };
    const less = struct {
        fn call(_: void, a: Item, b: Item) bool {
            return a.rank < b.rank;
        }
    }.call;
    var items = [_]Item{
        .{ .rank = 2, .tag = 'a' },
        .{ .rank = 1, .tag = 'b' },
        .{ .rank = 2, .tag = 'c' },
        .{ .rank = 1, .tag = 'd' },
    };
    var scratch: [4]Item = undefined;
    stable(Item, &items, &scratch, {}, less);
    try std.testing.expectEqualSlices(u8, &.{ 'b', 'd', 'a', 'c' }, &[_]u8{ items[0].tag, items[1].tag, items[2].tag, items[3].tag });

    var numbers = [_]u32{ 5, 1, 4, 2, 3 };
    insertion(u32, &numbers, {}, ascending.less);
    try std.testing.expect(isSorted(u32, &numbers, {}, ascending.less));
    try std.testing.expectEqualSlices(u32, &.{ 1, 2, 3, 4, 5 }, &numbers);
}

test "bounds find equal ranges" {
    const items = [_]u32{ 1, 3, 3, 3, 7 };
    try std.testing.expectEqual(@as(usize, 1), lowerBound(u32, &items, {}, ascending.less, 3));
    try std.testing.expectEqual(@as(usize, 4), upperBound(u32, &items, {}, ascending.less, 3));
    try std.testing.expectEqual(@as(usize, 0), lowerBound(u32, &items, {}, ascending.less, 0));
    try std.testing.expectEqual(@as(usize, 5), upperBound(u32, &items, {}, ascending.less, 9));
}
