//! An animated GIF (`zig build run-gif`). wuffz decodes it frame by
//! frame, and a timer puts the next one in a texture when its time is up. Pass
//! a path to play your own.
const std = @import("std");
const wuffz = @import("wuffz");
const zer0 = @import("zer0");

const Gif = struct {
    pub const Action = enum { next, toggle };

    const texture = 1;

    allocator: std.mem.Allocator,
    bytes: []const u8,
    frames: wuffz.Image.Decoder,
    ui: ?zer0.Ui(Action) = null,
    playing: zer0.Cell(bool),

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, bytes: []const u8) !Gif {
        return .{ .allocator = allocator, .bytes = bytes, .frames = try wuffz.Image.frames(allocator, bytes, .rgba8), .playing = try .create(graph, true) };
    }

    pub fn deinit(self: *Gif) void {
        self.frames.deinit();
    }

    pub fn onStart(self: *Gif, ui: zer0.Ui(Action)) !void {
        self.ui = ui;
        try self.show();
    }

    /// Put the next frame on the screen and come back when it has been seen.
    fn show(self: *Gif) !void {
        const frame = try self.frames.nextFrame() orelse blk: {
            // The end: start again.
            const again = try wuffz.Image.frames(self.allocator, self.bytes, .rgba8);
            self.frames.deinit();
            self.frames = again;
            break :blk try self.frames.nextFrame() orelse return error.EmptyGif;
        };
        try self.ui.?.setTexture(texture, frame.image.width, frame.image.height, frame.image.pixels);
        _ = self.ui.?.after(@max(frame.duration_ms, 20), .next);
    }

    pub fn view(self: *Gif, v: *zer0.View(Action)) !void {
        const playing = try v.read(self.playing);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 14, .align_items = .center });
        try page.image(.picture, .{ .texture = texture }, .{ .flex_grow = 1, .width = .fill, .fit = .contain, .accessible_name = "The animation" });
        try page.button(.toggle, .{ .label = if (playing) "Pause" else "Play", .activate = .toggle });
    }

    pub fn onAction(self: *Gif, act: Action) !void {
        switch (act) {
            .next => if (try self.playing.get()) try self.show(),
            .toggle => {
                const play = !try self.playing.get();
                try self.playing.set(play);
                if (play) try self.show();
            },
        }
    }
};

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var file: ?[]u8 = null;
    defer if (file) |f| init.gpa.free(f);
    while (args.next()) |arg| {
        if (file == null and std.mem.indexOfScalar(u8, arg, '/') != null) file = try std.Io.Dir.cwd().readFileAlloc(init.io, arg, init.gpa, .limited(64 << 20));
    }
    const bytes: []const u8 = file orelse @embedFile("assets/ball.gif");
    try zer0.runWith(Gif, init.gpa, init.io, bytes, .{ .title = "GIF", .app_id = "zer0-gif", .width = 420, .height = 380 });
}
