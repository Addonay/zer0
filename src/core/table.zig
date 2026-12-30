//! Upkeep of `std` hash tables that live as long as the window.
const std = @import("std");

/// Clear the markers removed entries leave behind, once there are enough to
/// matter. A lookup has to walk over them, so without this a table whose
/// entries come and go gets slower for as long as the window is open. Call it
/// after removing: it moves the entries, so pointers into the table go stale.
pub fn tidy(map: anytype) void {
    const Map = @TypeOf(map.*);
    if (@hasField(Map, "unmanaged")) return tidyWith(&map.unmanaged, map.ctx);
    const Context = @FieldType(Map.Managed, "ctx");
    comptime std.debug.assert(@sizeOf(Context) == 0);
    tidyWith(map, @as(Context, .{}));
}

fn tidyWith(map: anytype, ctx: anytype) void {
    const cap = map.capacity();
    if (cap == 0) return;
    if (markers(map) > cap / 16) map.rehash(ctx);
}

fn markers(map: anytype) usize {
    var n: usize = 0;
    for (map.metadata.?[0..map.capacity()]) |m| n += @intFromBool(m.isTombstone());
    return n;
}

test "entries coming and going leave no trail" {
    const a = std.testing.allocator;
    var map: std.AutoHashMapUnmanaged(u64, u64) = .empty;
    defer map.deinit(a);
    for (0..40) |i| try map.put(a, i, i * 3);
    const cap = map.capacity();
    for (40..5000) |i| {
        try std.testing.expect(map.remove(i - 40));
        try map.put(a, i, i * 3);
        tidy(&map);
        try std.testing.expect(markers(&map) <= cap / 16);
    }
    try std.testing.expectEqual(cap, map.capacity());
    try std.testing.expectEqual(40, map.count());
    for (4960..5000) |i| try std.testing.expectEqual(i * 3, map.get(i).?);

    var empty: std.AutoHashMapUnmanaged(u64, u64) = .empty;
    tidy(&empty);
    var named: std.StringHashMap(u8) = .init(a);
    defer named.deinit();
    try named.put("a", 1);
    tidy(&named);
    try std.testing.expectEqual(1, named.get("a").?);
}
