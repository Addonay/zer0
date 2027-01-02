//! An app's own keys, as the engine knows them: by a name that starts with a
//! dot, so that none is the same as one the library gives to its own parts.
const std = @import("std");
const ids = @import("../ui/ids.zig");

/// For an app that declares no `Key`: a name or a number.
pub const AnyKey = union(enum) {
    /// The id of the thing it shows: `.item(project.id)`.
    id: u64,
    text: []const u8,

    pub fn item(id: u64) AnyKey {
        return .{ .id = id };
    }

    pub fn name(text: []const u8) AnyKey {
        return .{ .text = text };
    }
};

/// The key type of `App`: its `Key`, when it has one.
pub fn KeyOf(comptime App: type) type {
    return if (@hasDecl(App, "Key")) App.Key else AnyKey;
}

/// `.save` becomes ".save" and `.{ .swatch = 3 }` becomes ".swatch:3". The name
/// is made in `arena` when it is not a constant.
pub fn encode(arena: std.mem.Allocator, key: anytype) !ids.Key {
    const T = @TypeOf(key);
    if (T == AnyKey) return switch (key) {
        .id => |id| numbered(id),
        .text => |text| .name(try std.mem.concat(arena, u8, &.{ ".", text })),
    };
    switch (@typeInfo(T)) {
        .@"enum" => return switch (key) {
            inline else => |tag| comptime .name("." ++ @tagName(tag)),
        },
        .@"union" => switch (key) {
            inline else => |value, tag| {
                const name = "." ++ @tagName(tag);
                if (@TypeOf(value) == void) return comptime .name(name);
                return .name(try format(arena, name, value));
            },
        },
        else => @compileError("a Key is an enum or a union(enum), not " ++ @typeName(T)),
    }
}

/// As `encode`, also for an enum literal such as `.save` and for the engine's
/// own keys.
pub fn encodeAny(arena: std.mem.Allocator, key: anytype) !ids.Key {
    return switch (@typeInfo(@TypeOf(key))) {
        .@"enum", .@"union" => if (@TypeOf(key) == ids.Key) key else encode(arena, key),
        .enum_literal => comptime .name("." ++ @tagName(key)),
        .int, .comptime_int => numbered(key),
        else => encode(arena, AnyKey.name(key)),
    };
}

/// The library counts its own parts from 0.
fn numbered(id: u64) ids.Key {
    return .item(id ^ 1 << 63);
}

fn format(arena: std.mem.Allocator, tag: []const u8, value: anytype) ![]const u8 {
    const T = @TypeOf(value);
    return switch (@typeInfo(T)) {
        .int => {
            // Every row of a list has one, each time the view runs.
            var digits: [48]u8 = undefined;
            const count = std.fmt.printInt(&digits, value, 10, .lower, .{});
            const out = try arena.alloc(u8, tag.len + 1 + count);
            @memcpy(out[0..tag.len], tag);
            out[tag.len] = ':';
            @memcpy(out[tag.len + 1 ..], digits[0..count]);
            return out;
        },
        .@"enum" => std.fmt.allocPrint(arena, "{s}:{s}", .{ tag, @tagName(value) }),
        .bool => std.fmt.allocPrint(arena, "{s}:{}", .{ tag, value }),
        .pointer => std.fmt.allocPrint(arena, "{s}:{s}", .{ tag, value }),
        .@"struct" => |info| {
            var out = tag;
            inline for (info.field_names) |name| {
                out = try format(arena, out, @field(value, name));
            }
            return out;
        },
        else => @compileError("a key holds numbers, enums, text and structs of them, not " ++
            @typeName(T)),
    };
}

test "keys become names" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Key = union(enum) { save, row: u64, cell: struct { x: u8, y: u8 } };
    try std.testing.expect((try encode(a, Key.save)).eql(.name(".save")));
    try std.testing.expect((try encode(a, Key{ .row = 7 })).eql(.name(".row:7")));
    try std.testing.expect((try encode(a, Key{ .row = 1234567890 })).eql(.name(".row:1234567890")));
    const Signed = union(enum) { at: i32 };
    try std.testing.expect((try encode(a, Signed{ .at = -12 })).eql(.name(".at:-12")));
    const cell = try encode(a, Key{ .cell = .{ .x = 1, .y = 2 } });
    try std.testing.expect(cell.eql(.name(".cell:1:2")));
    try std.testing.expect((try encode(a, AnyKey.item(4))).eql(.item(4)) == false);
    try std.testing.expect((try encodeAny(a, .save)).eql(try encode(a, Key.save)));
    try std.testing.expect((try encodeAny(a, 4)).eql(try encode(a, AnyKey.item(4))));
}
