//! Windows placed on each display (`zig build run-window-position`): one in
//! every corner and one in the middle, each naming its display. X11 lets an
//! app place its windows; Wayland does not, and the compositor puts them
//! where it likes.
pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-window-position" });
    defer app.deinit();

    const displays = app.displays();
    const windows = try init.gpa.alloc(Placed, displays.len * corners.len);
    defer init.gpa.free(windows);
    for (displays, 0..) |display, i| {
        for (corners, windows[i * corners.len ..][0..corners.len]) |corner, *window| {
            window.* = .at(display, corner);
        }
    }
    for (windows) |*window| _ = try app.open(window, .{
        .title = window.corner.name,
        .width = width,
        .height = height,
    });
    try app.run();
}

const width = 260;
const height = 150;
const margin = 24;

/// Where in the room there is, from 0 to 1.
const Corner = struct { name: []const u8, x: f32, y: f32 };
const corners = [_]Corner{
    .{ .name = "Top left", .x = 0, .y = 0 },
    .{ .name = "Top right", .x = 1, .y = 0 },
    .{ .name = "Middle", .x = 0.5, .y = 0.5 },
    .{ .name = "Bottom left", .x = 0, .y = 1 },
    .{ .name = "Bottom right", .x = 1, .y = 1 },
};

const Placed = struct {
    const UI = z.UI(Placed);

    corner: Corner,
    display: z.Display,
    x: f32,
    y: f32,
    window: ?*z.Window = null,

    fn at(display: z.Display, corner: Corner) Placed {
        // Without panels and docks, when the desktop says where they are.
        const area = if (display.work_area.width > 0) display.work_area else display.bounds;
        return .{
            .corner = corner,
            .display = display,
            .x = area.x + margin + corner.x * (area.width - width - 2 * margin),
            .y = area.y + margin + corner.y * (area.height - height - 2 * margin),
        };
    }

    pub fn onOpen(self: *Placed, window: *z.Window) void {
        self.window = window;
        window.moveTo(self.x, self.y);
    }

    pub fn view(self: *const Placed, ui: *UI) UI.Node {
        const named = self.display.name.len > 0;
        const bounds = self.display.bounds;
        const plain = s.fg(.muted);
        return ui.col(.{ .style = s.fill().p(4).gap(1.5).items(.start), .children = &.{
            ui.text(.{ .value = self.corner.name, .style = s.text(.lg).font(.semibold) }),
            ui.text(.{
                .value = ui.fmt("{s}, {d:.0} x {d:.0}", .{
                    if (named) self.display.name else "Display",
                    bounds.width,
                    bounds.height,
                }),
                .style = plain,
            }),
            ui.text(.{
                .value = ui.fmt("Asked for {d:.0}, {d:.0}", .{ self.x, self.y }),
                .style = plain,
            }),
            ui.button(.{ .label = "Close all", .variant = .ghost, .onClick = quit }),
        } });
    }

    fn quit(self: *Placed) void {
        self.window.?.app.quit();
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;
