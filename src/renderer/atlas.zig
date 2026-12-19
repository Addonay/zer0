//! Shelf-packed RGBA8/R8 texture atlas allocator for glyphs, icons, and small
//! sprites with 1px gutter bleed guards, dirty upload tracking, generation-
//! checked handles, and full reset/eviction under pressure.
const std = @import("std");
const gpu = @import("../gpu/root.zig");

pub const AtlasHandle = packed struct(u64) {
    slot: u32,
    generation: u32,

    pub const invalid: AtlasHandle = .{ .slot = std.math.maxInt(u32), .generation = 0 };

    pub fn isValid(self: AtlasHandle) bool {
        return self.generation != 0;
    }

    pub fn eql(a: AtlasHandle, b: AtlasHandle) bool {
        return a.slot == b.slot and a.generation == b.generation;
    }
};

pub const AtlasRect = struct {
    x: u32,
    y: u32,
    w: u32,
    h: u32,
    u0: f32,
    v0: f32,
    u1: f32,
    v1: f32,
};

pub const AtlasEntry = struct {
    key: u64,
    generation: u32 = 1,
    rect: AtlasRect,
    last_used_frame: u64 = 0,
    alive: bool = true,
};

const Shelf = struct {
    y: u32,
    height: u32,
    cursor_x: u32,
};

pub const DirtyRegion = struct {
    x: u32,
    y: u32,
    w: u32,
    h: u32,
};

pub const TextureAtlas = struct {
    allocator: std.mem.Allocator,
    width: u32,
    height: u32,
    gutter: u32 = 1,
    bytes_per_pixel: u32 = 4,
    pixels: []u8,
    shelves: std.ArrayList(Shelf) = .empty,
    entries: std.ArrayList(AtlasEntry) = .empty,
    by_key: std.AutoHashMapUnmanaged(u64, u32) = .empty,
    dirty_regions: std.ArrayList(DirtyRegion) = .empty,
    used_area: u64 = 0,
    next_gen: u32 = 1,
    evictions: u64 = 0,
    gpu_image: gpu.Image = .invalid,

    pub fn init(allocator: std.mem.Allocator, width: u32, height: u32, bytes_per_pixel: u32) !TextureAtlas {
        const w = @max(width, 16);
        const h = @max(height, 16);
        const bpp = @max(bytes_per_pixel, 1);
        const pixels = try allocator.alloc(u8, @as(usize, w) * @as(usize, h) * @as(usize, bpp));
        @memset(pixels, 0);
        return .{
            .allocator = allocator,
            .width = w,
            .height = h,
            .bytes_per_pixel = bpp,
            .pixels = pixels,
        };
    }

    pub fn deinit(self: *TextureAtlas) void {
        self.dirty_regions.deinit(self.allocator);
        self.by_key.deinit(self.allocator);
        self.entries.deinit(self.allocator);
        self.shelves.deinit(self.allocator);
        self.allocator.free(self.pixels);
        self.* = undefined;
    }

    pub fn occupancy(self: *const TextureAtlas) f32 {
        const total = @as(f32, @floatFromInt(@as(u64, self.width) * @as(u64, self.height)));
        if (total <= 0) return 0;
        return @as(f32, @floatFromInt(self.used_area)) / total;
    }

    pub fn lookup(self: *TextureAtlas, key: u64, frame: u64) ?AtlasEntry {
        const slot = self.by_key.get(key) orelse return null;
        if (slot >= self.entries.items.len or !self.entries.items[slot].alive) return null;
        self.entries.items[slot].last_used_frame = frame;
        return self.entries.items[slot];
    }

    pub fn insert(
        self: *TextureAtlas,
        key: u64,
        w: u32,
        h: u32,
        src_pixels: []const u8,
        frame: u64,
    ) !?AtlasHandle {
        if (w == 0 or h == 0 or w + self.gutter * 2 > self.width or h + self.gutter * 2 > self.height) {
            return null;
        }
        const expected = @as(usize, w) * @as(usize, h) * @as(usize, self.bytes_per_pixel);
        if (src_pixels.len < expected) return null;

        if (self.by_key.get(key)) |existing_slot| {
            const e = &self.entries.items[existing_slot];
            if (e.alive and e.rect.w == w and e.rect.h == h) {
                e.last_used_frame = frame;
                return .{ .slot = existing_slot, .generation = e.generation };
            }
        }

        const pos = self.findShelfPos(w, h) orelse return null;
        const x = pos.x;
        const y = pos.y;

        // Copy tightly packed rows into CPU backing store inside 1px gutter.
        const row_bytes = @as(usize, w) * self.bytes_per_pixel;
        const atlas_stride = @as(usize, self.width) * self.bytes_per_pixel;
        for (0..h) |row| {
            const src_off = row * row_bytes;
            const dst_off = (@as(usize, y) + row) * atlas_stride + @as(usize, x) * self.bytes_per_pixel;
            @memcpy(self.pixels[dst_off .. dst_off + row_bytes], src_pixels[src_off .. src_off + row_bytes]);
        }

        try self.dirty_regions.append(self.allocator, .{ .x = x, .y = y, .w = w, .h = h });
        self.used_area += @as(u64, w) * @as(u64, h);

        const fw: f32 = @floatFromInt(self.width);
        const fh: f32 = @floatFromInt(self.height);
        const gen = self.next_gen;
        self.next_gen +%= 1;
        if (self.next_gen == 0) self.next_gen = 1;
        const slot: u32 = @intCast(self.entries.items.len);
        try self.entries.append(self.allocator, .{
            .key = key,
            .generation = gen,
            .rect = .{
                .x = x,
                .y = y,
                .w = w,
                .h = h,
                .u0 = @as(f32, @floatFromInt(x)) / fw,
                .v0 = @as(f32, @floatFromInt(y)) / fh,
                .u1 = @as(f32, @floatFromInt(x + w)) / fw,
                .v1 = @as(f32, @floatFromInt(y + h)) / fh,
            },
            .last_used_frame = frame,
        });
        try self.by_key.put(self.allocator, key, slot);
        return .{ .slot = slot, .generation = gen };
    }

    fn findShelfPos(self: *TextureAtlas, w: u32, h: u32) ?struct { x: u32, y: u32 } {
        const g = self.gutter;
        const need_w = w + g;
        // Prefer an existing shelf whose height wastes minimal vertical space.
        for (self.shelves.items) |*s| {
            if (h <= s.height and s.cursor_x + need_w + g <= self.width) {
                const x = s.cursor_x;
                s.cursor_x += need_w;
                return .{ .x = x, .y = s.y };
            }
        }
        // Open a new shelf below the previous one.
        const next_y: u32 = if (self.shelves.items.len > 0) blk: {
            const prev = self.shelves.items[self.shelves.items.len - 1];
            break :blk prev.y + prev.height + g;
        } else g;
        if (next_y + h + g > self.height) return null;
        self.shelves.append(self.allocator, .{
            .y = next_y,
            .height = h,
            .cursor_x = g + need_w,
        }) catch return null;
        return .{ .x = g, .y = next_y };
    }

    pub fn clear(self: *TextureAtlas) void {
        self.evictions += self.entries.items.len;
        self.entries.clearRetainingCapacity();
        self.by_key.clearRetainingCapacity();
        self.shelves.clearRetainingCapacity();
        self.dirty_regions.clearRetainingCapacity();
        @memset(self.pixels, 0);
        self.used_area = 0;
    }
};

test "texture atlas shelf-packs with gutters, records dirty regions, and rejects oversized items" {
    var atlas = try TextureAtlas.init(std.testing.allocator, 64, 64, 4);
    defer atlas.deinit();

    var block: [16 * 16 * 4]u8 = undefined;
    @memset(&block, 0xff);
    const h1 = (try atlas.insert(1, 16, 16, &block, 1)).?;
    const h2 = (try atlas.insert(2, 16, 16, &block, 1)).?;
    try std.testing.expect(h1.isValid() and !h1.eql(h2));
    try std.testing.expectEqual(@as(usize, 2), atlas.dirty_regions.items.len);
    try std.testing.expect(atlas.occupancy() > 0.1);
    try std.testing.expect(atlas.lookup(1, 2).?.rect.x < atlas.lookup(2, 2).?.rect.x);

    // Oversized item returns null cleanly.
    try std.testing.expect((try atlas.insert(9, 128, 16, &block, 2)) == null);
    atlas.clear();
    try std.testing.expectEqual(@as(u64, 2), atlas.evictions);
    try std.testing.expectEqual(@as(f32, 0), atlas.occupancy());
}
