//! Strata, a small palette browser: a custom title bar, components in files of
//! their own, a canvas, and light and dark themes that share a base.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

const palettes = @import("palettes.zig").all;
const sidebar = @import("components/sidebar.zig");
const preview = @import("components/preview.zig");

const base = z.Theme.of(Studio.Custom, @import("themes/base.zon"));
const light = base.with(@import("themes/light.zon"));
const dark = base.with(@import("themes/dark.zon"));

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .theme = &light });
    defer app.deinit();

    var studio = Studio{ .app = &app };
    _ = try app.open(&studio, .{
        .title = "Strata",
        .width = 1000,
        .height = 660,
        .min_width = 840,
        .min_height = 570,
        .titlebar = .custom,
    });

    try app.run();
}

pub const Studio = struct {
    pub const UI = z.UI(Studio);
    pub const Custom = @import("custom.zig").Custom;
    pub const Key = union(enum) {
        appearance,
        copy_css,
        palette: usize,
        swatch: usize,
    };

    pub const Feedback = union(enum) {
        idle,
        copied_css,
        copied_hex: usize,
        unavailable,
    };

    app: *z.Application,
    index: usize = 0,
    feedback: Feedback = .idle,

    pub fn view(self: *const Studio, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().bg(.background),
            .shortcuts = &.{
                .{ .key = .arrow_up, .onPress = previous },
                .{ .key = .arrow_down, .onPress = next },
            },
            .children = &.{
                self.titlebar(ui),
                ui.divider(.horizontal),
                ui.row(.{
                    .style = s.grow(),
                    .children = &.{
                        sidebar.view(ui, self.index),
                        ui.divider(.vertical),
                        preview.view(ui, self.index, self.feedback),
                    },
                }),
            },
        });
    }

    fn titlebar(self: *const Studio, ui: *UI) UI.Node {
        const is_dark = self.app.theme == &dark;

        return ui.titleBar(.{
            .style = s.h(12.5).pl(5).pr(1.5).gap(2.5).items(.center),
            .children = &.{
                ui.svg(.{
                    .src = .bytes(logo),
                    .decorative = true,
                    .style = s.size(6),
                }),
                ui.text(.{
                    .value = "Strata",
                    .style = s.text(.lg).font(.bold),
                }),
                ui.text(.{
                    .value = "Palette studio",
                    .style = s.grow().fg(.muted),
                }),
                ui.button(.{
                    .key = .appearance,
                    .label = if (is_dark) "Light mode" else "Dark mode",
                    .variant = .ghost,
                    .style = s.h(7.5).px(3),
                    .onClick = toggleTheme,
                }),
                ui.divider(.vertical),
                ui.windowControls(.{ .size = .compact }),
            },
        });
    }

    fn toggleTheme(self: *Studio) void {
        self.app.setTheme(if (self.app.theme == &dark) &light else &dark);
        self.dismiss();
    }

    fn previous(self: *Studio) void {
        self.select(if (self.index == 0) palettes.len - 1 else self.index - 1);
    }

    fn next(self: *Studio) void {
        self.select((self.index + 1) % palettes.len);
    }

    pub fn select(self: *Studio, index: usize) void {
        self.index = index;
        self.dismiss();
    }

    pub fn copyHex(self: *Studio, index: usize) void {
        const rgb = palettes[self.index].colors[index];
        var buffer: [7]u8 = undefined;
        const hex = std.fmt.bufPrint(&buffer, "#{X:0>6}", .{rgb}) catch unreachable;
        self.copy(hex, .{ .copied_hex = index });
    }

    pub fn copyCss(self: *Studio) void {
        var buffer: [256]u8 = undefined;
        const css = palettes[self.index].css(&buffer) catch unreachable;
        self.copy(css, .copied_css);
    }

    fn copy(self: *Studio, text: []const u8, success: Feedback) void {
        self.feedback = if (self.app.clipboard.writeText(text))
            success
        else |_|
            .unavailable;

        // A second click restarts the same owner-scoped timer.
        self.app.after(self, .feedback, 1600, dismiss);
    }

    fn dismiss(self: *Studio) void {
        self.feedback = .idle;
    }

    const logo =
        \\<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">
        \\  <path fill="#805278" d="M0 17 12 12 24 17 12 22Z"/>
        \\  <path fill="#E66951" d="M0 12 12 7 24 12 12 17Z"/>
        \\  <path fill="#FFB058" d="M0 7 12 2 24 7 12 12Z"/>
        \\</svg>
    ;
};
