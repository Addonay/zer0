//! Multi-format clipboard service abstraction supporting plain text, arbitrary
//! MIME-tagged payloads, primary vs system selection targets, change revision
//! tracking, and bounded copy history for testing and paste-history UX.
const std = @import("std");

pub const Target = enum(u8) {
    system,
    primary,
};

pub const Item = struct {
    mime: []u8,
    bytes: []u8,
};

pub const ClipboardSlot = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList(Item) = .empty,
    revision: u64 = 0,

    pub fn init(allocator: std.mem.Allocator) ClipboardSlot {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *ClipboardSlot) void {
        self.clear();
        self.items.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn clear(self: *ClipboardSlot) void {
        for (self.items.items) |it| {
            self.allocator.free(it.mime);
            self.allocator.free(it.bytes);
        }
        self.items.clearRetainingCapacity();
    }

    pub fn setFormat(self: *ClipboardSlot, mime: []const u8, bytes: []const u8) !void {
        for (self.items.items) |*it| {
            if (std.mem.eql(u8, it.mime, mime)) {
                const next = try self.allocator.dupe(u8, bytes);
                self.allocator.free(it.bytes);
                it.bytes = next;
                self.revision += 1;
                return;
            }
        }
        const m = try self.allocator.dupe(u8, mime);
        errdefer self.allocator.free(m);
        const b = try self.allocator.dupe(u8, bytes);
        errdefer self.allocator.free(b);
        try self.items.append(self.allocator, .{ .mime = m, .bytes = b });
        self.revision += 1;
    }

    pub fn getFormat(self: *const ClipboardSlot, mime: []const u8) ?[]const u8 {
        for (self.items.items) |it| {
            if (std.mem.eql(u8, it.mime, mime)) return it.bytes;
        }
        return null;
    }

    pub fn hasFormat(self: *const ClipboardSlot, mime: []const u8) bool {
        return self.getFormat(mime) != null;
    }
};

pub const Clipboard = struct {
    allocator: std.mem.Allocator,
    system: ClipboardSlot,
    primary: ClipboardSlot,
    history: std.ArrayList([]u8) = .empty,
    max_history: usize = 16,

    pub fn init(allocator: std.mem.Allocator) Clipboard {
        return .{
            .allocator = allocator,
            .system = ClipboardSlot.init(allocator),
            .primary = ClipboardSlot.init(allocator),
        };
    }

    pub fn deinit(self: *Clipboard) void {
        for (self.history.items) |h| self.allocator.free(h);
        self.history.deinit(self.allocator);
        self.primary.deinit();
        self.system.deinit();
        self.* = undefined;
    }

    fn slot(self: *Clipboard, target: Target) *ClipboardSlot {
        return switch (target) {
            .system => &self.system,
            .primary => &self.primary,
        };
    }

    fn slotConst(self: *const Clipboard, target: Target) *const ClipboardSlot {
        return switch (target) {
            .system => &self.system,
            .primary => &self.primary,
        };
    }

    pub fn writeText(self: *Clipboard, target: Target, text: []const u8) !void {
        const s = self.slot(target);
        s.clear();
        try s.setFormat("text/plain", text);
        if (target == .system and text.len > 0) {
            try self.pushHistory(text);
        }
    }

    pub fn writeRich(self: *Clipboard, target: Target, plain_text: []const u8, html: []const u8) !void {
        const s = self.slot(target);
        s.clear();
        try s.setFormat("text/plain", plain_text);
        try s.setFormat("text/html", html);
        if (target == .system and plain_text.len > 0) {
            try self.pushHistory(plain_text);
        }
    }

    pub fn readText(self: *const Clipboard, target: Target) ?[]const u8 {
        return self.slotConst(target).getFormat("text/plain");
    }

    pub fn readFormat(self: *const Clipboard, target: Target, mime: []const u8) ?[]const u8 {
        return self.slotConst(target).getFormat(mime);
    }

    pub fn revision(self: *const Clipboard, target: Target) u64 {
        return self.slotConst(target).revision;
    }

    fn pushHistory(self: *Clipboard, text: []const u8) !void {
        if (self.max_history == 0) return;
        // Deduplicate consecutive identical copies.
        if (self.history.items.len > 0 and std.mem.eql(u8, self.history.items[self.history.items.len - 1], text)) {
            return;
        }
        if (self.history.items.len >= self.max_history) {
            const oldest = self.history.orderedRemove(0);
            self.allocator.free(oldest);
        }
        const dup = try self.allocator.dupe(u8, text);
        errdefer self.allocator.free(dup);
        try self.history.append(self.allocator, dup);
    }
};

test "clipboard stores multi-format payloads, separates primary/system, and tracks history" {
    var cb = Clipboard.init(std.testing.allocator);
    defer cb.deinit();
    cb.max_history = 2;

    try cb.writeText(.primary, "sel");
    try cb.writeRich(.system, "hello", "<b>hello</b>");
    try cb.writeText(.system, "hello"); // deduped in history
    try cb.writeText(.system, "world");
    try cb.writeText(.system, "zer0");

    try std.testing.expectEqualStrings("sel", cb.readText(.primary).?);
    try std.testing.expectEqualStrings("zer0", cb.readText(.system).?);
    try std.testing.expect(cb.readFormat(.system, "text/html") == null);
    try std.testing.expectEqual(@as(usize, 2), cb.history.items.len);
    try std.testing.expectEqualStrings("world", cb.history.items[0]);
    try std.testing.expectEqualStrings("zer0", cb.history.items[1]);
    try std.testing.expect(cb.revision(.system) > cb.revision(.primary));
}
