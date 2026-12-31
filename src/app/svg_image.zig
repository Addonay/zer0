//! SVG pictures for the image cache: telling them from other files, parsing
//! them once, and drawing them at the size they are shown, with zvg.
const std = @import("std");
const builtin = @import("builtin");
/// A web page decodes no pictures, see `image_cache.can_decode`.
const zvg = if (builtin.cpu.arch.isWasm()) struct {
    const Tree = struct {
        fn deinit(_: *Tree) void {}
    };
    const FontDb = void;
} else @import("zvg");

/// A parsed SVG, shared by the cache and the workers that draw it.
pub const Doc = struct {
    allocator: std.mem.Allocator,
    tree: *zvg.Tree,
    refs: std.atomic.Value(u32) = .init(1),
    /// Its own size in logical pixels.
    width: u32,
    height: u32,

    /// `folder` is where pictures the SVG names are read from; null for bytes
    /// that came from somewhere else, whose pictures are left out.
    pub fn parse(allocator: std.mem.Allocator, io: std.Io, bytes: []const u8, folder: ?[]const u8) !*Doc {
        var files: zvg.FileImages = .{ .io = io, .folder = folder orelse "." };
        var options: zvg.Options = .{};
        if (folder != null) options.images = files.resolver();
        const with_text = usesFonts(bytes);
        if (with_text) options.fonts = fonts.acquire(io);
        const tree = blk: {
            defer if (with_text) fonts.release(io);
            break :blk try zvg.parse(allocator, bytes, &options);
        };
        errdefer tree.deinit();
        const self = try allocator.create(Doc);
        self.* = .{ .allocator = allocator, .tree = tree, .width = whole(tree.size.width), .height = whole(tree.size.height) };
        return self;
    }

    pub fn ref(self: *Doc) *Doc {
        _ = self.refs.fetchAdd(1, .monotonic);
        return self;
    }

    pub fn unref(self: *Doc) void {
        if (self.refs.fetchSub(1, .acq_rel) != 1) return;
        self.tree.deinit();
        self.allocator.destroy(self);
    }

    /// Premultiplied RGBA, stretched to `width` by `height`.
    pub fn draw(self: *const Doc, width: u32, height: u32) ![]u8 {
        const pixmap = try zvg.renderAlloc(self.allocator, self.tree, .{ .width = width, .height = height });
        return pixmap.data;
    }
};

fn whole(side: f32) u32 {
    return std.math.lossyCast(u32, @max(1, @ceil(side)));
}

/// XML, or gzip (`.svgz`): no other picture zer0 reads starts like either.
pub fn isSvg(bytes: []const u8) bool {
    if (std.mem.startsWith(u8, bytes, "\x1f\x8b")) return true;
    const text = std.mem.trimStart(u8, if (std.mem.startsWith(u8, bytes, "\xef\xbb\xbf")) bytes[3..] else bytes, " \t\r\n");
    return std.mem.startsWith(u8, text, "<");
}

/// Whether it may have text. A compressed one, or one inside a `data:` link,
/// cannot be told without unpacking it.
fn usesFonts(bytes: []const u8) bool {
    return std.mem.startsWith(u8, bytes, "\x1f\x8b") or
        std.mem.indexOf(u8, bytes, "<text") != null or
        std.mem.indexOf(u8, bytes, ":text") != null or
        std.mem.indexOf(u8, bytes, "image/svg") != null;
}

/// The system's fonts and the app's, found the first time an SVG has text and
/// then kept for the whole process: trees point into them.
pub const Fonts = struct {
    mutex: std.Io.Mutex = .init,
    db: ?zvg.FontDb = null,
    /// The app's own fonts, which live as long as the program.
    own: std.ArrayList([]const u8) = .empty,

    const allocator = std.heap.smp_allocator;

    /// Holds the lock until `release`: finding a font changes the database.
    fn acquire(self: *Fonts, io: std.Io) zvg.FontResolver {
        self.mutex.lockUncancelable(io);
        if (self.db == null) {
            self.db = .init(allocator);
            for (self.own.items) |bytes| self.db.?.loadFontData(bytes) catch {};
            self.db.?.loadSystemFonts(io) catch {};
        }
        self.db.?.io = io;
        return self.db.?.resolver();
    }

    fn release(self: *Fonts, io: std.Io) void {
        self.mutex.unlock(io);
    }

    /// Let SVG text use a font of the app's. A font is only added once.
    pub fn add(self: *Fonts, io: std.Io, bytes: []const u8) void {
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        for (self.own.items) |have| if (have.ptr == bytes.ptr and have.len == bytes.len) return;
        self.own.append(allocator, bytes) catch return;
        if (self.db) |*db| db.loadFontData(bytes) catch {};
    }
};

pub var fonts: Fonts = .{};

test isSvg {
    try std.testing.expect(isSvg("<svg/>"));
    try std.testing.expect(isSvg("\xef\xbb\xbf\n  <?xml version='1.0'?><svg/>"));
    try std.testing.expect(isSvg("\x1f\x8b\x08"));
    try std.testing.expect(!isSvg("\x89PNG\r\n\x1a\n"));
    try std.testing.expect(!isSvg("BM<svg"));
    try std.testing.expect(!isSvg(""));
}
