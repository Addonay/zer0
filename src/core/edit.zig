//! Text edits over byte ranges: applying, composing and mapping offsets.
const std = @import("std");
const range_mod = @import("range.zig");

pub const ByteRange = range_mod.ByteRange;

pub const Edit = struct {
    range: ByteRange,
    replacement: []const u8,

    pub fn init(range: ByteRange, replacement: []const u8) Edit {
        return .{ .range = range, .replacement = replacement };
    }

    pub fn removed(self: Edit) usize {
        return self.range.length();
    }

    pub fn inserted(self: Edit) usize {
        return self.replacement.len;
    }

    pub fn delta(self: Edit) isize {
        return @as(isize, @intCast(self.inserted())) - @as(isize, @intCast(self.removed()));
    }
};

pub const Error = error{ InvalidRange, NoSpaceLeft, OverlappingEdits, UnorderedEdits };

pub const Affinity = enum { before, after };

pub fn validate(source_len: usize, range: ByteRange) Error!void {
    if (range.start > range.end or range.end > source_len) return error.InvalidRange;
}

/// Apply one edit into `buffer`, returning the new text. `source` must not
/// alias `buffer`.
pub fn apply(buffer: []u8, source: []const u8, edit: Edit) Error![]u8 {
    try validate(source.len, edit.range);
    const new_len = source.len - edit.removed() + edit.inserted();
    if (buffer.len < new_len) return error.NoSpaceLeft;
    @memcpy(buffer[0..edit.range.start], source[0..edit.range.start]);
    @memcpy(buffer[edit.range.start..][0..edit.inserted()], edit.replacement);
    const suffix = source[edit.range.end..];
    @memcpy(buffer[edit.range.start + edit.inserted() ..][0..suffix.len], suffix);
    return buffer[0..new_len];
}

/// Apply sorted, non-overlapping edits in one pass.
pub fn applyAll(buffer: []u8, source: []const u8, edits: []const Edit) Error![]u8 {
    var new_len = source.len;
    var previous_end: usize = 0;
    for (edits, 0..) |edit, i| {
        try validate(source.len, edit.range);
        if (i != 0 and edit.range.start < edits[i - 1].range.start) return error.UnorderedEdits;
        if (edit.range.start < previous_end) return error.OverlappingEdits;
        std.debug.assert(new_len >= edit.removed());
        new_len = new_len - edit.removed() + edit.inserted();
        previous_end = edit.range.end;
    }
    if (buffer.len < new_len) return error.NoSpaceLeft;

    var in_pos: usize = 0;
    var out_pos: usize = 0;
    for (edits) |edit| {
        const unchanged = edit.range.start - in_pos;
        @memcpy(buffer[out_pos..][0..unchanged], source[in_pos..][0..unchanged]);
        out_pos += unchanged;
        in_pos = edit.range.start;
        @memcpy(buffer[out_pos..][0..edit.inserted()], edit.replacement);
        out_pos += edit.inserted();
        in_pos = edit.range.end;
    }
    const rest = source.len - in_pos;
    @memcpy(buffer[out_pos..][0..rest], source[in_pos..]);
    out_pos += rest;
    return buffer[0..out_pos];
}

pub fn splice(buffer: []u8, source: []const u8, range: ByteRange, replacement: []const u8) Error![]u8 {
    return apply(buffer, source, .{ .range = range, .replacement = replacement });
}

/// Translate an offset in the original text into the edited text. Offsets
/// inside a replaced range resolve according to `affinity`.
pub fn mapOffset(edit: Edit, offset: usize, affinity: Affinity) usize {
    if (offset < edit.range.start) return offset;
    if (offset > edit.range.end) {
        const delta = edit.delta();
        return if (delta >= 0)
            offset + @as(usize, @intCast(delta))
        else
            offset - @as(usize, @intCast(-delta));
    }
    return switch (affinity) {
        .before => edit.range.start,
        .after => edit.range.start + edit.inserted(),
    };
}

test "single edits rewrite the middle" {
    var buffer: [32]u8 = undefined;
    const source = "hello world";
    const result = try apply(&buffer, source, Edit.init(.{ .start = 6, .end = 11 }, "there"));
    try std.testing.expectEqualStrings("hello there", result);
    const inserted = try apply(&buffer, source, Edit.init(.{ .start = 5, .end = 5 }, ","));
    try std.testing.expectEqualStrings("hello, world", inserted);
    const deleted = try apply(&buffer, source, Edit.init(.{ .start = 0, .end = 6 }, ""));
    try std.testing.expectEqualStrings("world", deleted);
}

test "edits reject invalid and overlapping ranges" {
    var buffer: [8]u8 = undefined;
    try std.testing.expectError(error.InvalidRange, apply(&buffer, "abc", Edit.init(.{ .start = 2, .end = 4 }, "x")));
    try std.testing.expectError(error.NoSpaceLeft, apply(buffer[0..2], "abc", Edit.init(.{ .start = 1, .end = 2 }, "long")));
    const edits = [_]Edit{
        .{ .range = .{ .start = 1, .end = 3 }, .replacement = "x" },
        .{ .range = .{ .start = 2, .end = 4 }, .replacement = "y" },
    };
    try std.testing.expectError(error.OverlappingEdits, applyAll(&buffer, "abcdef", &edits));
}

test "multiple edits apply in one pass" {
    var buffer: [32]u8 = undefined;
    const edits = [_]Edit{
        .{ .range = .{ .start = 0, .end = 2 }, .replacement = "AB" },
        .{ .range = .{ .start = 3, .end = 4 }, .replacement = "CDE" },
        .{ .range = .{ .start = 5, .end = 6 }, .replacement = "" },
    };
    const result = try applyAll(&buffer, "0123456", &edits);
    try std.testing.expectEqualStrings("AB2CDE46", result);
}

test "offsets map across an edit" {
    const edit = Edit.init(.{ .start = 4, .end = 7 }, "xy");
    try std.testing.expectEqual(@as(usize, 2), mapOffset(edit, 2, .before));
    try std.testing.expectEqual(@as(usize, 8), mapOffset(edit, 9, .before));
    try std.testing.expectEqual(@as(usize, 4), mapOffset(edit, 5, .before));
    try std.testing.expectEqual(@as(usize, 6), mapOffset(edit, 5, .after));
    const insertion = Edit.init(.{ .start = 3, .end = 3 }, "ab");
    try std.testing.expectEqual(@as(usize, 3), mapOffset(insertion, 3, .before));
    try std.testing.expectEqual(@as(usize, 5), mapOffset(insertion, 3, .after));
}
