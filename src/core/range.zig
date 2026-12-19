//! Half-open ranges over integers. `start` is included, `end` is not.
const std = @import("std");

pub fn Range(comptime T: type) type {
    return struct {
        start: T = 0,
        end: T = 0,

        const Self = @This();

        pub fn init(start: T, end: T) Self {
            return .{ .start = start, .end = end };
        }

        pub fn fromLen(start: T, len: T) Self {
            return .{ .start = start, .end = start + len };
        }

        pub fn length(r: Self) T {
            return if (r.end > r.start) r.end - r.start else 0;
        }

        pub fn isEmpty(r: Self) bool {
            return r.end <= r.start;
        }

        pub fn contains(r: Self, value: T) bool {
            return value >= r.start and value < r.end;
        }

        pub fn containsRange(r: Self, other: Self) bool {
            return other.start >= r.start and other.end <= r.end;
        }

        pub fn overlaps(a: Self, b: Self) bool {
            return a.start < b.end and b.start < a.end;
        }

        pub fn intersect(a: Self, b: Self) ?Self {
            const start = @max(a.start, b.start);
            const end = @min(a.end, b.end);
            if (end <= start) return null;
            return .{ .start = start, .end = end };
        }

        pub fn unite(a: Self, b: Self) Self {
            if (a.isEmpty()) return b;
            if (b.isEmpty()) return a;
            return .{ .start = @min(a.start, b.start), .end = @max(a.end, b.end) };
        }

        pub fn shift(r: Self, delta: T) Self {
            return .{ .start = r.start + delta, .end = r.end + delta };
        }

        pub fn clamp(r: Self, min: T, max: T) Self {
            const start = std.math.clamp(r.start, min, max);
            const end = std.math.clamp(r.end, start, max);
            return .{ .start = start, .end = end };
        }

        pub fn eql(a: Self, b: Self) bool {
            return a.start == b.start and a.end == b.end;
        }

        pub fn iterator(r: Self) Iterator {
            return .{ .current = r.start, .end = r.end };
        }

        pub const Iterator = struct {
            current: T,
            end: T,

            pub fn next(it: *Iterator) ?T {
                if (it.current >= it.end) return null;
                defer it.current += 1;
                return it.current;
            }
        };
    };
}

pub const ByteRange = Range(usize);
pub const IndexRange = Range(u32);
pub const TextRange = Range(usize);

/// Clamp a byte range into `[0, len]`.
pub fn clampBytes(r: ByteRange, len: usize) ByteRange {
    return r.clamp(0, len);
}

/// A checked subslice. Invalid ranges clamp instead of panicking.
pub fn bytes(data: []const u8, r: ByteRange) []const u8 {
    const c = clampBytes(r, data.len);
    return data[c.start..c.end];
}

test "half-open ranges" {
    const r = ByteRange.init(2, 6);
    try std.testing.expectEqual(@as(usize, 4), r.length());
    try std.testing.expect(r.contains(2) and r.contains(5));
    try std.testing.expect(!r.contains(6) and !r.contains(1));
    try std.testing.expect(r.overlaps(ByteRange.init(5, 9)));
    try std.testing.expect(!r.overlaps(ByteRange.init(6, 9)));
    try std.testing.expect(r.intersect(ByteRange.init(5, 9)).?.eql(ByteRange.init(5, 6)));
    try std.testing.expect(r.intersect(ByteRange.init(6, 9)) == null);
    try std.testing.expect(r.unite(ByteRange.init(5, 9)).eql(ByteRange.init(2, 9)));
}

test "byte range helpers clamp" {
    const data = "hello world";
    try std.testing.expectEqualStrings("ell", bytes(data, .{ .start = 1, .end = 4 }));
    try std.testing.expectEqualStrings("hello world", bytes(data, .{ .start = 0, .end = 100 }));
    try std.testing.expectEqualStrings("", bytes(data, .{ .start = 8, .end = 3 }));
}

test "range iteration" {
    var sum: i32 = 0;
    var it = Range(i32).init(-2, 3).iterator();
    while (it.next()) |v| sum += v;
    try std.testing.expectEqual(@as(i32, 0), sum);
}
