//! What an application offers to others through the clipboard or a drag:
//! one set of MIME types with bytes, given up front or made on request.
//! Backends keep a `Payload` for as long as other clients may ask for it.
const std = @import("std");
const types = @import("types.zig");

/// Every name plain text goes by. Offering one offers them all.
pub const text_aliases = [_][]const u8{ types.text_mime, "text/plain", "UTF8_STRING", "STRING", "TEXT" };

pub fn isText(mime: []const u8) bool {
    if (std.mem.startsWith(u8, mime, "text/plain")) return true;
    for (text_aliases[2..]) |m| if (std.mem.eql(u8, mime, m)) return true;
    return false;
}

pub const Payload = struct {
    gpa: std.mem.Allocator,
    /// The offered types. Each is allocated with a zero sentinel.
    mimes: std.ArrayList([]const u8) = .empty,
    /// The blob behind each type; aliases share one.
    index: std.ArrayList(usize) = .empty,
    blobs: std.ArrayList(Blob) = .empty,
    provider: ?types.DataProvider = null,

    const Blob = struct {
        /// The type to ask the provider for.
        mime: []const u8,
        bytes: ?[]const u8,
    };

    /// Copies `items` and takes `provider` over: it is released by `deinit`,
    /// or right here when this fails.
    pub fn init(gpa: std.mem.Allocator, items: []const types.ClipboardItem, provider: ?types.DataProvider) !Payload {
        var self: Payload = .{ .gpa = gpa, .provider = provider };
        errdefer self.deinit();
        var text: ?usize = null;
        for (items, 0..) |it, i| {
            if (self.find(it.mime) != null) continue;
            const blob = for (items[0..i]) |prev| {
                const same = it.bytes != null and prev.bytes != null and prev.bytes.?.ptr == it.bytes.?.ptr and prev.bytes.?.len == it.bytes.?.len;
                if (same) break self.index.items[self.exact(prev.mime).?];
            } else blk: {
                const copy = if (it.bytes) |b| try gpa.dupe(u8, b) else null;
                errdefer if (copy) |c| gpa.free(c);
                try self.blobs.append(gpa, .{ .mime = "", .bytes = copy });
                break :blk self.blobs.items.len - 1;
            };
            const name = try self.add(it.mime, blob);
            if (self.blobs.items[blob].mime.len == 0) self.blobs.items[blob].mime = name;
            if (text == null and isText(it.mime)) text = blob;
        }
        if (text) |blob| for (text_aliases) |m| if (self.exact(m) == null) {
            _ = try self.add(m, blob);
        };
        return self;
    }

    fn add(self: *Payload, mime: []const u8, blob: usize) ![]const u8 {
        const copy = try self.gpa.dupeSentinel(u8, mime, 0);
        errdefer self.gpa.free(copy);
        try self.index.ensureUnusedCapacity(self.gpa, 1);
        try self.mimes.append(self.gpa, copy);
        self.index.appendAssumeCapacity(blob);
        return copy;
    }

    pub fn deinit(self: *Payload) void {
        for (self.blobs.items) |b| if (b.bytes) |held| self.gpa.free(held);
        for (self.mimes.items) |m| self.gpa.free(m.ptr[0..m.len :0]);
        self.blobs.deinit(self.gpa);
        self.mimes.deinit(self.gpa);
        self.index.deinit(self.gpa);
        if (self.provider) |p| if (p.release) |release| release(p.context);
        self.* = .{ .gpa = self.gpa };
    }

    fn exact(self: *const Payload, mime: []const u8) ?usize {
        for (self.mimes.items, 0..) |m, i| if (std.mem.eql(u8, m, mime)) return i;
        return null;
    }

    /// The offered type serving `mime`; any text type serves a text request.
    pub fn find(self: *const Payload, mime: []const u8) ?usize {
        if (self.exact(mime)) |i| return i;
        if (isText(mime)) for (self.mimes.items, 0..) |m, i| if (isText(m)) return i;
        return null;
    }

    /// The bytes of the type at `i`, asking the provider the first time.
    /// Null when it has none to give.
    pub fn bytes(self: *Payload, i: usize) ?[]const u8 {
        const blob = &self.blobs.items[self.index.items[i]];
        if (blob.bytes == null) if (self.provider) |p| {
            blob.bytes = p.provide(p.context, self.gpa, blob.mime);
        };
        return blob.bytes;
    }

    pub fn get(self: *Payload, mime: []const u8) ?[]const u8 {
        return self.bytes(self.find(mime) orelse return null);
    }
};

const TestProvider = struct {
    asked: usize = 0,
    released: bool = false,

    fn provide(ctx: ?*anyopaque, gpa: std.mem.Allocator, mime: []const u8) ?[]const u8 {
        const self: *TestProvider = @ptrCast(@alignCast(ctx.?));
        self.asked += 1;
        if (std.mem.eql(u8, mime, "image/png")) return null;
        return gpa.dupe(u8, mime) catch null;
    }

    fn release(ctx: ?*anyopaque) void {
        const self: *TestProvider = @ptrCast(@alignCast(ctx.?));
        self.released = true;
    }
};

test "payload shares bytes, offers text aliases and asks a provider once" {
    var tp: TestProvider = .{};
    var p: Payload = try .init(std.testing.allocator, &.{
        .{ .mime = "text/html", .bytes = "<b>x</b>" },
        .{ .mime = "text/plain" },
        .{ .mime = "image/png" },
    }, .{ .context = &tp, .provide = TestProvider.provide, .release = TestProvider.release });
    try std.testing.expectEqual(@as(usize, 7), p.mimes.items.len);
    try std.testing.expectEqualStrings("<b>x</b>", p.get("text/html").?);
    try std.testing.expectEqual(@as(usize, 0), tp.asked);
    try std.testing.expectEqualStrings("text/plain", p.get("UTF8_STRING").?);
    try std.testing.expectEqualStrings("text/plain", p.get(types.text_mime).?);
    try std.testing.expectEqual(@as(usize, 1), tp.asked);
    try std.testing.expect(p.get("image/png") == null);
    try std.testing.expect(p.get("audio/ogg") == null);
    p.deinit();
    try std.testing.expect(tp.released);
}

/// Encode absolute paths as a `text/uri-list`. Caller frees.
pub fn uriList(gpa: std.mem.Allocator, paths: []const []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    for (paths) |path| {
        try out.appendSlice(gpa, "file://");
        for (path) |c| {
            if (std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "/-._~!$&'()*+,;=:@", c) != null) {
                try out.append(gpa, c);
            } else try out.print(gpa, "%{X:0>2}", .{c});
        }
        try out.appendSlice(gpa, "\r\n");
    }
    return out.toOwnedSlice(gpa);
}

test "uri list encodes paths" {
    const list = try uriList(std.testing.allocator, &.{ "/tmp/a b.txt", "/é#1" });
    defer std.testing.allocator.free(list);
    try std.testing.expectEqualStrings("file:///tmp/a%20b.txt\r\nfile:///%C3%A9%231\r\n", list);
}
