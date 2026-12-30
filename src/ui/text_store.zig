//! Immutable retained text pool. Every label passed during transient view
//! construction is copied into owned storage so stack/scratch buffers can never
//! dangle after the build returns (spec/39-authoring.md).
const std = @import("std");
const core = @import("../core/root.zig");
const utils = @import("../utils/root.zig");
const ids = @import("ids.zig");

const TextEntry = struct {
    generation: u32 = 1,
    ref_count: u32 = 0,
    bytes: []u8 = &.{},
    hash: u64 = 0,
    alive: bool = false,
    next_free: u32 = invalid_slot,

    const invalid_slot: u32 = std.math.maxInt(u32);
};

/// Ref-counted generational text store owning heap copies of retained strings.
/// Deduplicates identical strings so repeated labels share one immutable buffer.
pub const TextStore = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(TextEntry) = .empty,
    by_text: std.StringHashMap(u32),
    /// Entries removed since `by_text` was last tidied.
    removed: u32 = 0,
    free_head: u32 = TextEntry.invalid_slot,
    live_bytes: usize = 0,
    live_count: usize = 0,

    pub fn init(allocator: std.mem.Allocator) TextStore {
        return .{
            .allocator = allocator,
            .by_text = std.StringHashMap(u32).init(allocator),
        };
    }

    pub fn deinit(self: *TextStore) void {
        for (self.entries.items) |*entry| {
            if (entry.alive) self.allocator.free(entry.bytes);
        }
        self.by_text.deinit();
        self.entries.deinit(self.allocator);
        self.* = undefined;
    }

    /// Copy `bytes` (or increment ref-count if an identical string is live).
    /// Safe even when `bytes` points into a reused stack buffer.
    pub fn retain(self: *TextStore, bytes: []const u8) !ids.TextId {
        if (self.by_text.get(bytes)) |existing_slot| {
            const entry = &self.entries.items[existing_slot];
            std.debug.assert(entry.alive);
            entry.ref_count += 1;
            return ids.TextId.init(existing_slot, entry.generation);
        }

        const owned = try self.allocator.dupe(u8, bytes);
        errdefer self.allocator.free(owned);
        const h = utils.hash.fnv1a64(owned);

        var slot: u32 = undefined;
        var generation: u32 = 1;
        var reused = false;
        if (self.free_head != TextEntry.invalid_slot) {
            reused = true;
            slot = self.free_head;
            const entry = &self.entries.items[slot];
            self.free_head = entry.next_free;
            generation = entry.generation;
            entry.* = .{
                .generation = generation,
                .ref_count = 1,
                .bytes = owned,
                .hash = h,
                .alive = true,
            };
        } else {
            slot = @intCast(self.entries.items.len);
            try self.entries.append(self.allocator, .{
                .generation = 1,
                .ref_count = 1,
                .bytes = owned,
                .hash = h,
                .alive = true,
            });
        }
        errdefer {
            const entry = &self.entries.items[slot];
            entry.alive = false;
            entry.bytes = &.{};
            if (reused) {
                entry.next_free = self.free_head;
                self.free_head = slot;
            } else {
                _ = self.entries.pop();
            }
        }
        try self.by_text.put(owned, slot);
        self.live_bytes += owned.len;
        self.live_count += 1;
        return ids.TextId.init(slot, generation);
    }

    pub fn addRef(self: *TextStore, id: ids.TextId) bool {
        const entry = self.resolveMut(id) orelse return false;
        entry.ref_count += 1;
        return true;
    }

    pub fn release(self: *TextStore, id: ids.TextId) void {
        const entry = self.resolveMut(id) orelse return;
        std.debug.assert(entry.ref_count > 0);
        entry.ref_count -= 1;
        if (entry.ref_count != 0) return;

        _ = self.by_text.remove(entry.bytes);
        self.removed += 1;
        if (self.removed > self.by_text.capacity() / 16) {
            self.removed = 0;
            core.table.tidy(&self.by_text);
        }
        self.live_bytes -= entry.bytes.len;
        self.live_count -= 1;
        self.allocator.free(entry.bytes);
        entry.bytes = &.{};
        entry.alive = false;
        if (entry.generation == std.math.maxInt(u32)) {
            entry.next_free = TextEntry.invalid_slot;
        } else {
            entry.generation += 1;
            entry.next_free = self.free_head;
            self.free_head = id.slot;
        }
    }

    pub fn get(self: *const TextStore, id: ids.TextId) ?[]const u8 {
        if (!id.isValid() or id.slot >= self.entries.items.len) return null;
        const entry = &self.entries.items[id.slot];
        if (!entry.alive or entry.generation != id.generation) return null;
        return entry.bytes;
    }

    fn resolveMut(self: *TextStore, id: ids.TextId) ?*TextEntry {
        if (!id.isValid() or id.slot >= self.entries.items.len) return null;
        const entry = &self.entries.items[id.slot];
        if (!entry.alive or entry.generation != id.generation) return null;
        return entry;
    }
};

test "text store copies reused stack buffers and deduplicates live strings" {
    var store = TextStore.init(std.testing.allocator);
    defer store.deinit();

    var scratch: [16]u8 = undefined;
    const s1 = try std.fmt.bufPrint(&scratch, "Row {d}", .{1});
    const t1 = try store.retain(s1);
    const s2 = try std.fmt.bufPrint(&scratch, "Row {d}", .{2});
    const t2 = try store.retain(s2);
    // Scribble over stack buffer after retaining.
    @memset(&scratch, 'X');

    try std.testing.expectEqualStrings("Row 1", store.get(t1).?);
    try std.testing.expectEqualStrings("Row 2", store.get(t2).?);
    try std.testing.expectEqual(@as(usize, 2), store.live_count);

    // Retaining identical content bumps ref-count instead of duplicating.
    const t1_dup = try store.retain("Row 1");
    try std.testing.expect(t1.eql(t1_dup));
    try std.testing.expectEqual(@as(usize, 2), store.live_count);

    store.release(t1);
    try std.testing.expectEqualStrings("Row 1", store.get(t1_dup).?);
    store.release(t1_dup);
    try std.testing.expect(store.get(t1) == null);
    store.release(t2);
    try std.testing.expectEqual(@as(usize, 0), store.live_count);
    try std.testing.expectEqual(@as(usize, 0), store.live_bytes);
}
