//! A window with a title bar of its own (`zig build run-titlebar`). The bar
//! moves the window, a double click on it makes the window fill the screen and
//! a right click shows the menu of the window. It holds a button of the app
//! next to the usual three. A click on a colour copies it.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-titlebar" });
    defer app.deinit();

    var swatches: Swatches = .{ .app = &app };
    _ = try app.open(&swatches, .{
        .title = "Swatches",
        .width = 740,
        .height = 460,
        .titlebar = .custom,
    });
    try app.run();
}

const Palette = struct { name: []const u8, colors: [5]u24 };

const palettes = [_]Palette{
    .{
        .name = "Persimmon",
        .colors = .{ 0x4b2024, 0x9d3337, 0xe35b3f, 0xffa45e, 0xffe0ab },
    },
    .{
        .name = "Blue hour",
        .colors = .{ 0x131c43, 0x283b81, 0x5267cb, 0x9daeff, 0xe4e7fc },
    },
    .{
        .name = "Glasshouse",
        .colors = .{ 0x132e2a, 0x236b55, 0x5a9770, 0xbada90, 0xf5f6c7 },
    },
};

const Swatches = struct {
    const UI = z.UI(Swatches);

    app: *z.Application,
    index: usize = 0,
    copied: ?usize = null,

    pub fn view(self: *const Swatches, ui: *UI) UI.Node {
        const palette = palettes[self.index];
        return ui.col(.{
            .style = s.fill(),
            .shortcuts = &.{.{ .key = .key_n, .ctrl = true, .onPress = next }},
            .children = &.{
                bar(ui),
                ui.col(.{
                    .style = s.grow().p(8).gap(4),
                    .children = &.{
                        self.heading(ui, palette.name),
                        self.colors(ui, palette),
                    },
                }),
            },
        });
    }

    fn bar(ui: *UI) UI.Node {
        return ui.titleBar(.{
            .style = s.h(10).pl(3).gap(3).items(.center).bg(.surface),
            .children = &.{
                ui.text(.{
                    .value = "Swatches",
                    .style = s.text(.sm).font(.semibold),
                }),
                ui.button(.{
                    .label = "Next palette",
                    .variant = .ghost,
                    .size = .sm,
                    .tip = "Show the next palette (Ctrl+N)",
                    .onClick = next,
                }),
                ui.spacer(),
                ui.windowControls(.{}),
            },
        });
    }

    fn heading(self: *const Swatches, ui: *UI, name: []const u8) UI.Node {
        const place = ui.fmt("{d} of {d}", .{ self.index + 1, palettes.len });
        return ui.row(.{ .style = s.items(.center), .children = &.{
            ui.text(.{
                .value = name,
                .heading = 1,
                .style = s.grow().text(.xl3).font(.semibold),
            }),
            ui.text(.{ .value = place, .style = s.text(.sm).fg(.muted) }),
        } });
    }

    fn colors(self: *const Swatches, ui: *UI, palette: Palette) UI.Node {
        var row = ui.beginRow(.{ .style = s.grow().gap(2) });
        for (palette.colors, 0..) |rgb, i| row.append(self.swatch(ui, rgb, i));
        return row.end();
    }

    fn swatch(self: *const Swatches, ui: *UI, rgb: u24, i: usize) UI.Node {
        const hex = ui.fmt("#{X:0>6}", .{rgb});
        return ui.button(.{
            .label = hex,
            .variant = .bare,
            .onClick = ui.bind(copy, i),
            .style = s.grow().hFull().p(3).rounded(.lg).bg(.hex(rgb))
                .fg(if (i < 2) .white else .black).items(.start).justify(.end),
            .content = ui.text(.{
                .value = if (self.copied == i) "Copied!" else hex,
                .style = s.text(.sm),
            }),
        });
    }

    fn next(self: *Swatches) void {
        self.index = (self.index + 1) % palettes.len;
        self.copied = null;
    }

    fn copy(self: *Swatches, i: usize) void {
        var buffer: [7]u8 = undefined;
        const rgb = palettes[self.index].colors[i];
        const hex = std.fmt.bufPrint(&buffer, "#{X:0>6}", .{rgb}) catch unreachable;
        self.app.clipboard.writeText(hex) catch return;
        self.copied = i;
    }
};
