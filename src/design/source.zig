//! Where files come from, and fonts.
const std = @import("std");
const ui = @import("../ui/root.zig");

/// A file an app uses: a picture, an SVG or a font.
///
/// ```zig
/// const hills = z.Source.file("assets/hills.png");
/// const logo = z.Source.embed(@embedFile("logo.svg"));
/// ```
pub const Source = union(enum) {
    path: []const u8,
    data: []const u8,
    embedded: []const u8,
    /// Pixels from `Window.setTexture`, by the id they were given.
    texture: u32,

    /// A file on disk, read in the background the first time it is shown.
    pub fn file(path: []const u8) Source {
        return .{ .path = path };
    }

    /// Bytes in memory. They are copied, so a buffer that changes is fine.
    pub fn bytes(data: []const u8) Source {
        return .{ .data = data };
    }

    /// Bytes that never change or go away, such as an `@embedFile`. Cheaper
    /// than `bytes` for large files: they are used where they are.
    pub fn embed(data: []const u8) Source {
        return .{ .embedded = data };
    }

    /// As the engine takes it.
    pub fn toImage(self: Source) ui.view.ImageSource {
        return switch (self) {
            .path => |p| .{ .path = p },
            .data => |b| .{ .bytes = b },
            .embedded => |b| .{ .static_bytes = b },
            .texture => |id| .{ .texture = id },
        };
    }

    pub fn copy(self: Source, arena: std.mem.Allocator) !Source {
        return switch (self) {
            .path => |p| .{ .path = try arena.dupe(u8, p) },
            .data => |b| .{ .data = try arena.dupe(u8, b) },
            .embedded, .texture => self,
        };
    }
};

/// The kind of letters, for when an app has no font of its own.
pub const Family = enum { sans, mono, serif };

/// A font for `Style.face` and `Theme.base`.
///
/// ```zig
/// const lilex = z.Font{ .source = .embed(@embedFile("Lilex.ttf")) };
/// ui.text(.{ .value = "fn main", .style = s.face(lilex) });
/// ```
pub const Font = struct {
    /// What the system offers, when neither `name` nor `source` is set.
    family: Family = .sans,
    /// A font that is installed, by name.
    name: []const u8 = "",
    /// A TrueType or OpenType file the app brings. It is loaded the first
    /// time it is used and must stay around.
    source: ?Source = null,

    pub const sans: Font = .{};
    pub const mono: Font = .{ .family = .mono };
    pub const serif: Font = .{ .family = .serif };

    /// A font that is installed: `.named("Inter")`.
    pub fn named(name: []const u8) Font {
        return .{ .name = name };
    }

    /// One of the system's own.
    pub fn system(family: Family) Font {
        return .{ .family = family };
    }
};
