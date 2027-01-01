//! An animated GIF (`zig build run-gif`). wuffz decodes it frame by frame, and
//! a timer puts the next one in a texture when its time is up. Pass a path to
//! play your own.
const wuffz = @import("wuffz");

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var file: ?[]u8 = null;
    defer if (file) |bytes| init.gpa.free(bytes);
    while (args.next()) |arg| {
        if (file != null or std.mem.findScalar(u8, arg, '/') == null) continue;
        const cwd = std.Io.Dir.cwd();
        file = try cwd.readFileAlloc(init.io, arg, init.gpa, .limited(64 << 20));
    }

    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-gif" });
    defer app.deinit();
    var gif: Gif = try .load(init.gpa, file orelse @embedFile("assets/ball.gif"));
    defer gif.frames.deinit();
    _ = try app.open(&gif, .{ .title = "GIF", .width = 420, .height = 380 });
    try app.run();
}

const Gif = struct {
    const UI = z.UI(Gif);
    const Error = anyerror;
    const texture = 1;

    gpa: std.mem.Allocator,
    bytes: []const u8,
    frames: wuffz.Image.Decoder,
    window: ?*z.Window = null,
    playing: bool = true,

    fn load(gpa: std.mem.Allocator, bytes: []const u8) !Gif {
        return .{
            .gpa = gpa,
            .bytes = bytes,
            .frames = try wuffz.Image.frames(gpa, bytes, .rgba8),
        };
    }

    pub fn onOpen(self: *Gif, window: *z.Window) void {
        self.window = window;
        window.app.after(self, .next, 0, UI.attempt(next));
    }

    pub fn view(self: *const Gif, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().p(5).gap(3.5).items(.center), .children = &.{
            ui.image(.{
                .src = .{ .texture = texture },
                .alt = "The animation",
                .style = s.grow().wFull(),
            }),
            ui.button(.{
                .label = if (self.playing) "Pause" else "Play",
                .onClick = UI.attempt(toggle),
            }),
        } });
    }

    /// Put the next frame on the screen and come back when it has been seen.
    fn next(self: *Gif) Error!void {
        if (!self.playing) return;
        const window = self.window.?;
        const frame = try self.frames.nextFrame() orelse blk: {
            // The end: start again.
            const again = try wuffz.Image.frames(self.gpa, self.bytes, .rgba8);
            self.frames.deinit();
            self.frames = again;
            break :blk try self.frames.nextFrame() orelse return error.EmptyGif;
        };
        const image = frame.image;
        try window.setTexture(texture, image.width, image.height, image.pixels);
        const ms = @max(frame.duration_ms, 20);
        window.app.after(self, .next, ms, UI.attempt(next));
    }

    fn toggle(self: *Gif) Error!void {
        self.playing = !self.playing;
        try self.next();
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;
