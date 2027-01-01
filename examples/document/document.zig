//! The text, where it is kept, and what is in it. Knows nothing of windows.
const std = @import("std");
const sample = @import("sample.zig");

pub const Document = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    text: std.ArrayList(u8) = .empty,
    /// Where the lines that start with "# " are.
    sections: std.ArrayList(usize) = .empty,
    lines: usize = 1,
    path: ?[]const u8 = null,
    is_saved: bool = true,

    pub fn init(gpa: std.mem.Allocator, io: std.Io) Document {
        return .{ .gpa = gpa, .io = io };
    }

    pub fn deinit(self: *Document) void {
        self.text.deinit(self.gpa);
        self.sections.deinit(self.gpa);
        if (self.path) |path| self.gpa.free(path);
    }

    // ---- changing it ----

    pub fn makeUp(self: *Document, lines: usize, seed: u64) !void {
        self.text.clearRetainingCapacity();
        try sample.generate(self.gpa, &self.text, lines, seed);
        try self.scan();
    }

    /// Keeps a copy of what an edit made of it.
    pub fn set(self: *Document, text: []const u8) !void {
        self.text.clearRetainingCapacity();
        try self.text.appendSlice(self.gpa, text);
        try self.scan();
        self.is_saved = false;
    }

    pub fn clear(self: *Document) !void {
        try self.set("");
        if (self.path) |path| self.gpa.free(path);
        self.path = null;
        self.is_saved = true;
    }

    /// Count the lines and find the sections.
    fn scan(self: *Document) !void {
        self.sections.clearRetainingCapacity();
        self.lines = 0;
        var at: usize = 0;
        var all = std.mem.splitScalar(u8, self.text.items, '\n');
        while (all.next()) |line| {
            if (std.mem.startsWith(u8, line, "# ")) try self.sections.append(self.gpa, at);
            at += line.len + 1;
            self.lines += 1;
        }
    }

    // ---- files ----

    pub fn setPath(self: *Document, path: []const u8) !void {
        const copy = try self.gpa.dupe(u8, path);
        if (self.path) |old| self.gpa.free(old);
        self.path = copy;
    }

    pub fn open(self: *Document, path: []const u8) !void {
        const limit: std.Io.Limit = .limited(256 << 20);
        const folder = std.Io.Dir.cwd();
        const bytes = try folder.readFileAlloc(self.io, path, self.gpa, limit);
        defer self.gpa.free(bytes);
        if (!std.unicode.utf8ValidateSlice(bytes)) return error.NotText;
        try self.setPath(path);
        try self.set(bytes);
        self.is_saved = true;
    }

    /// Written beside the file, which it then takes the place of: a failure
    /// half way leaves the old one whole.
    pub fn save(self: *Document) !void {
        const folder = std.Io.Dir.cwd();
        var file = try folder.createFileAtomic(self.io, self.path.?, .{ .replace = true });
        defer file.deinit(self.io);
        try file.file.writeStreamingAll(self.io, self.text.items);
        try file.replace(self.io);
        self.is_saved = true;
    }

    // ---- what is in it ----

    /// The title of the section that starts at `at`.
    pub fn titleAt(self: *const Document, at: usize) []const u8 {
        const rest = self.text.items[at + 2 ..];
        return rest[0 .. std.mem.findScalar(u8, rest, '\n') orelse rest.len];
    }

    /// The number of the line that `at` is in, from 1.
    pub fn lineAt(self: *const Document, at: usize) usize {
        return std.mem.countScalar(u8, self.text.items[0..at], '\n') + 1;
    }

    /// The first match from `from` on, or else the first of all.
    pub fn findFrom(self: *const Document, words: []const u8, from: usize) ?usize {
        if (words.len == 0) return null;
        const text = self.text.items;
        return std.mem.findPos(u8, text, @min(from, text.len), words) orelse
            std.mem.find(u8, text, words);
    }

    /// The last match that ends at `end` or before, or else the last of all.
    pub fn findBefore(self: *const Document, words: []const u8, end: usize) ?usize {
        if (words.len == 0) return null;
        const text = self.text.items;
        return std.mem.findLast(u8, text[0..@min(end, text.len)], words) orelse
            std.mem.findLast(u8, text, words);
    }

    /// How many matches there are, or how many that start before `before`.
    pub fn count(self: *const Document, words: []const u8, before: ?usize) usize {
        if (words.len == 0) return 0;
        var found: usize = 0;
        var from: usize = 0;
        while (std.mem.findPos(u8, self.text.items, from, words)) |at| {
            if (at >= before orelse std.math.maxInt(usize)) break;
            found += 1;
            from = at + 1;
        }
        return found;
    }
};
