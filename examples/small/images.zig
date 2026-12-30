//! Pictures (`zig build run-images`): a file inside the program, one given by
//! its path, one whose EXIF note says it is upside down, and how a picture
//! fits a box of another shape. Pass a path to see your own.
const std = @import("std");
const zer0 = @import("zer0");

const hills: zer0.ImageSource = .{ .static_bytes = @embedFile("assets/hills.png") };
const upside_down: zer0.ImageSource = .{ .static_bytes = @embedFile("assets/upside-down.jpg") };

const Images = struct {
    pub const Action = enum { none };
    const View = zer0.View(Action);

    path: ?[]const u8,

    pub fn initWith(_: std.mem.Allocator, _: *zer0.Graph, path: ?[]const u8) !Images {
        return .{ .path = path };
    }

    pub fn view(self: *Images, v: *View) !void {
        var page = try v.scroll(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 20 });
        var first = try page.row(.first, .{ .gap = 20, .flex_shrink = 0 });
        try picture(&first, .embedded, "Inside the program", hills, .{ .width = .{ .px = 210 }, .height = .{ .px = 140 } });
        try picture(&first, .turned, "Turned by its EXIF note", upside_down, .{ .width = .{ .px = 210 }, .height = .{ .px = 140 } });
        if (self.path) |p| {
            try picture(&first, .file, p, .{ .path = p }, .{ .width = .{ .px = 210 }, .height = .{ .px = 140 }, .fit = .contain });
        } else {
            // A file that is not there: the placeholder and a mark.
            try picture(&first, .file, "A path with no file", .{ .path = "/no/such/picture.png" }, .{ .width = .{ .px = 210 }, .height = .{ .px = 140 } });
        }
        var fits = try page.row(.fits, .{ .gap = 20, .flex_shrink = 0 });
        inline for (.{ .fill, .contain, .cover, .none, .scale_down }) |fit| {
            try picture(&fits, fit, @tagName(fit), hills, .{ .width = .{ .px = 118 }, .height = .{ .px = 118 }, .fit = fit, .corner_radius = 10 });
        }
        var shapes = try page.row(.shapes, .{ .gap = 20, .flex_shrink = 0 });
        try picture(&shapes, .round, "A circle", hills, .{ .width = .{ .px = 118 }, .height = .{ .px = 118 }, .fit = .cover, .corner_radius = 59 });
        try picture(&shapes, .tinted, "Tinted", hills, .{ .width = .{ .px = 177 }, .height = .{ .px = 118 }, .tint = .val(.rgbHex(0x9db4ff, 1)) });
        try picture(&shapes, .part, "A part of it", hills, .{ .width = .{ .px = 118 }, .height = .{ .px = 118 }, .source_uv = .init(0.55, 0.12, 0.27, 0.4) });
    }

    fn picture(row: *View, key: anytype, name: []const u8, source: zer0.ImageSource, opts: zer0.ui.view.ImageOptions) !void {
        var box = try row.column(key, .{ .gap = 6 });
        var o = opts;
        o.accessible_name = name;
        try box.image(.picture, source, o);
        try box.label(.name, name, .{ .font_size = 12, .color = .theme(.muted), .max_width = opts.width, .overflow = .ellipsis });
    }

    pub fn onAction(_: *Images, _: Action) !void {}
};

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var path: ?[]const u8 = null;
    while (args.next()) |arg| {
        if (std.mem.indexOfScalar(u8, arg, '/') != null) path = arg;
    }
    try zer0.runWith(Images, init.gpa, init.io, path, .{ .title = "Images", .app_id = "zer0-images", .width = 760, .height = 580 });
}
