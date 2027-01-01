//! Pictures (`zig build run-images`): a file inside the program, one given by
//! its path, one whose EXIF note says it is upside down, and how a picture
//! fits a box of another shape. Pass a path to see your own.
pub fn main(init: std.process.Init) !void {
    var images: Images = .{};
    var args = init.minimal.args.iterate();
    _ = args.next();
    while (args.next()) |arg| {
        if (std.mem.findScalar(u8, arg, '/') != null) images.path = arg;
    }

    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-images" });
    defer app.deinit();
    _ = try app.open(&images, .{ .title = "Images", .width = 760, .height = 580 });
    try app.run();
}

const hills: z.Source = .embed(@embedFile("assets/hills.png"));
const upside_down: z.Source = .embed(@embedFile("assets/upside-down.jpg"));

const Images = struct {
    const UI = z.UI(Images);

    /// Without one there is no such file, and a mark takes its place.
    path: []const u8 = "/no/such/picture.png",

    pub fn view(self: *const Images, ui: *UI) UI.Node {
        const wide = s.wPx(210).hPx(140);
        const square = s.wPx(118).hPx(118);
        const row = s.gap(5).rigid();
        var fits = ui.beginRow(.{ .style = row });
        inline for (.{ .fill, .contain, .cover, .none, .scale_down }) |fit| {
            fits.append(picture(ui, @tagName(fit), .{
                .src = hills,
                .fit = fit,
                .style = square.rounded(.lg),
            }));
        }
        return ui.scroll(.{ .style = s.fill().p(6).gap(5), .children = &.{
            ui.row(.{ .style = row, .children = &.{
                picture(ui, "Inside the program", .{ .src = hills, .style = wide }),
                picture(ui, "Turned by its EXIF note", .{ .src = upside_down, .style = wide }),
                picture(ui, self.path, .{ .src = .file(self.path), .style = wide }),
            } }),
            fits.end(),
            ui.row(.{ .style = row, .children = &.{
                picture(ui, "A circle", .{
                    .src = hills,
                    .fit = .cover,
                    .style = square.rounded(.full),
                }),
                picture(ui, "Its shape alone", .{
                    .src = hills,
                    .tint = .primary,
                    .style = square,
                }),
                picture(ui, "A part of it", .{
                    .src = hills,
                    .part = .{ 0.55, 0.12, 0.27, 0.4 },
                    .style = square,
                }),
            } }),
        } });
    }

    fn picture(ui: *UI, name: []const u8, options: UI.PictureOptions) UI.Node {
        var named = options;
        named.alt = name;
        return ui.col(.{ .style = s.gap(1.5), .children = &.{
            ui.image(named),
            ui.text(.{ .value = name, .style = s.text(.xs).fg(.muted).maxW(52).truncate() }),
        } });
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;
