//! Preferences in a file of the user's config folder.
const std = @import("std");
const log = std.log.scoped(.zer0);

pub const SettingsOptions = struct {
    /// A folder to use in the place of the user's, for a portable app.
    dir: ?[]const u8 = null,
    /// The name of the file.
    file: []const u8 = "settings.json",
};

/// A struct kept as JSON in `~/.config/<app>/settings.json`, or where
/// `XDG_CONFIG_HOME` says. Its fields need defaults: those the file lacks
/// take them, and what the file has more is ignored. Keep text in a
/// `TextBuffer`.
///
/// ```zig
/// const Prefs = struct { wrap: bool = true, size: f32 = 14 };
///
/// var prefs: zer0.Settings(Prefs) = try .load(init.gpa, init.io, "my-app", .{});
/// defer prefs.deinit(); // saves it
/// ```
///
/// Change `value` as you like. `save` writes only when something is new, so it
/// can be called often: `app.after(self, .save, 500, save)`.
pub fn Settings(comptime T: type) type {
    return struct {
        const Self = @This();

        value: T,
        gpa: std.mem.Allocator,
        io: std.Io,
        dir: []u8,
        path: []u8,
        /// What the file has in it, as this writes it.
        written: []u8,
        /// Owns what the file said, for fields that point to something.
        read: ?std.json.Parsed(T) = null,
        /// There was a file and it made no sense. It stays until `save`.
        failed: bool = false,

        /// A file that cannot be read is reported, and the defaults are used.
        pub fn load(
            gpa: std.mem.Allocator,
            io: std.Io,
            app_name: []const u8,
            options: SettingsOptions,
        ) !Self {
            const dir = if (options.dir) |dir|
                try gpa.dupe(u8, dir)
            else
                try configDir(gpa, app_name);
            errdefer gpa.free(dir);
            const path = try std.fs.path.join(gpa, &.{ dir, options.file });
            errdefer gpa.free(path);
            var self: Self = .{
                .value = .{},
                .gpa = gpa,
                .io = io,
                .dir = dir,
                .path = path,
                .written = &.{},
            };
            self.readFile() catch |err| if (err != error.FileNotFound) {
                self.failed = true;
                log.warn("cannot read {s}: {s}", .{ path, @errorName(err) });
            };
            errdefer if (self.read) |read| read.deinit();
            self.written = try self.json();
            return self;
        }

        /// Saves what is not saved yet.
        pub fn deinit(self: *Self) void {
            self.save() catch |err|
                log.warn("cannot save {s}: {s}", .{ self.path, @errorName(err) });
            if (self.read) |read| read.deinit();
            self.gpa.free(self.written);
            self.gpa.free(self.path);
            self.gpa.free(self.dir);
            self.* = undefined;
        }

        /// Write the file if something changed. A crash leaves either the old
        /// file or the new one, never half of it.
        pub fn save(self: *Self) !void {
            const next = try self.json();
            errdefer self.gpa.free(next);
            if (std.mem.eql(u8, next, self.written)) return self.gpa.free(next);

            const cwd = std.Io.Dir.cwd();
            const beside = try std.mem.concat(self.gpa, u8, &.{ self.path, ".tmp" });
            defer self.gpa.free(beside);
            try cwd.createDirPath(self.io, self.dir);
            try cwd.writeFile(self.io, .{ .sub_path = beside, .data = next });
            try cwd.rename(beside, cwd, self.path, self.io);
            self.gpa.free(self.written);
            self.written = next;
        }

        fn json(self: *const Self) ![]u8 {
            return std.json.Stringify.valueAlloc(self.gpa, self.value, .{
                .whitespace = .indent_2,
            });
        }

        fn readFile(self: *Self) !void {
            const limit: std.Io.Limit = .limited(1 << 22);
            const cwd = std.Io.Dir.cwd();
            const text = try cwd.readFileAlloc(self.io, self.path, self.gpa, limit);
            defer self.gpa.free(text);
            self.read = try std.json.parseFromSlice(T, self.gpa, text, .{
                .ignore_unknown_fields = true,
                .allocate = .alloc_always,
            });
            self.value = self.read.?.value;
        }
    };
}

fn configDir(gpa: std.mem.Allocator, app_name: []const u8) ![]u8 {
    if (std.c.getenv("XDG_CONFIG_HOME")) |set| {
        const base = std.mem.span(set);
        if (std.fs.path.isAbsolute(base)) return std.fs.path.join(gpa, &.{ base, app_name });
    }
    const home = std.mem.span(std.c.getenv("HOME") orelse return error.NoHomeDirectory);
    return std.fs.path.join(gpa, &.{ home, ".config", app_name });
}

test "settings come back, also from a file with other fields" {
    const t = std.testing;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(t.allocator, ".zig-cache/tmp/{s}/app", .{tmp.sub_path});
    defer t.allocator.free(dir);
    const file = try std.fmt.allocPrint(t.allocator, "{s}/settings.json", .{dir});
    defer t.allocator.free(file);

    const Prefs = struct {
        name: @import("text_buffer.zig").TextBuffer(16) = .init("nobody"),
        size: f32 = 14,
        wrap: bool = true,
    };
    const Saved = Settings(Prefs);
    const cwd = std.Io.Dir.cwd();
    {
        var prefs: Saved = try .load(t.allocator, t.io, "unused", .{ .dir = dir });
        defer prefs.deinit();
        try prefs.save();
        // Nothing changed, so nothing was written.
        try t.expectError(error.FileNotFound, cwd.access(t.io, file, .{}));
        prefs.value.name.set("Ada");
        prefs.value.size = 18;
    }
    {
        var prefs: Saved = try .load(t.allocator, t.io, "unused", .{ .dir = dir });
        defer prefs.deinit();
        try t.expectEqualStrings("Ada", prefs.value.name.text());
        try t.expectEqual(18, prefs.value.size);
    }
    try cwd.writeFile(t.io, .{ .sub_path = file, .data = "{\"wrap\":false,\"extra\":1}" });
    {
        var prefs: Saved = try .load(t.allocator, t.io, "unused", .{ .dir = dir });
        defer prefs.deinit();
        try t.expect(!prefs.value.wrap and !prefs.failed);
        try t.expectEqual(14, prefs.value.size);
    }
    try cwd.writeFile(t.io, .{ .sub_path = file, .data = "{not json" });
    {
        var prefs: Saved = try .load(t.allocator, t.io, "unused", .{ .dir = dir });
        defer prefs.deinit();
        try t.expect(prefs.failed and prefs.value.wrap);
    }
}
