//! A window that draws its own frame, built with the view: the title bar
//! moves the window, a double click maximises it, a right click shows the
//! window menu, and the buttons minimise, maximise and close it. The edges
//! resize it. The bar also holds the app's own control, a palette switcher,
//! and the swatches copy their colour when clicked.
//!
//! `zig build examples`, then run `zig-out/bin/titlebar`. `--smoke` draws a
//! few frames and exits.
const std = @import("std");
const zer0 = @import("zer0");

const Palette = struct { name: []const u8, colors: [5]u24 };
const palettes = [_]Palette{
    .{ .name = "Persimmon", .colors = .{ 0x4b2024, 0x9d3337, 0xe35b3f, 0xffa45e, 0xffe0ab } },
    .{ .name = "Blue hour", .colors = .{ 0x131c43, 0x283b81, 0x5267cb, 0x9daeff, 0xe4e7fc } },
    .{ .name = "Glasshouse", .colors = .{ 0x132e2a, 0x236b55, 0x5a9770, 0xbada90, 0xf5f6c7 } },
};

pub const Swatches = struct {
    pub const Action = union(enum) { next, copy: usize };

    index: usize = 0,
    copied: ?usize = null,
    window: ?*zer0.AppWindow = null,
    maximized: bool = false,
    dirty: bool = false,

    pub fn init(_: *zer0.reactive.Graph) !Swatches {
        return .{};
    }

    pub fn onWindowOpen(self: *Swatches, window: *zer0.AppWindow) !void {
        self.window = window;
    }

    /// The window was maximised or restored: show the right button.
    pub fn onOsEvent(self: *Swatches, event: zer0.os.Event) !void {
        if (event.data == .mode) {
            self.maximized = event.data.mode == .maximized;
            self.dirty = true;
        }
    }

    pub fn consumeNeedsRebuild(self: *Swatches) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn view(self: *Swatches, v: *zer0.View(Action)) !void {
        const palette = palettes[self.index];
        var root = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .background = .theme(.background) });
        var bar = try root.titleBar(.bar, .{ .title = "Swatches", .maximized = self.maximized });
        try bar.button(.next, .{ .label = "Next palette", .variant = .quiet, .height = .{ .px = 30 }, .font_size = 13, .activate = .next });
        try bar.tip("Show the next palette (Space)");

        var body = try root.column(.body, .{ .padding = .all(32), .gap = 16, .flex_grow = 1 });
        var head = try body.row(.head, .{ .align_items = .center });
        try head.heading(.name, palette.name, .{ .font_size = 32, .weight = 600, .flex_grow = 1 });
        var count: [24]u8 = undefined;
        try head.label(.count, std.fmt.bufPrint(&count, "0{d}  /  0{d}", .{ self.index + 1, palettes.len }) catch "", .{ .color = .theme(.muted), .font_size = 13 });

        var row = try body.row(.swatches, .{ .gap = 8, .flex_grow = 1 });
        try row.arrowKeys(.horizontal);
        for (palette.colors, 0..) |rgb, i| {
            var code: [8]u8 = undefined;
            const hex = std.fmt.bufPrint(&code, "#{X:0>6}", .{rgb}) catch "";
            var swatch = try row.interactive(i, .{
                .flex_grow = 1,
                .flex_basis = .{ .px = 0 },
                .corner_radius = 10,
                .padding = .all(12),
                .justify_content = .end,
                .background = .val(zer0.Color.rgbHex(rgb, 1)),
                .states = .{ .focused = .{ .border = .theme(.focus_ring) } },
                .border_width = 2,
                .border_color = .val(.transparent),
            }, .{ .accessible_name = hex, .activate = .{ .copy = i } });
            try swatch.label(.code, if (self.copied == i) "Copied!" else hex, .{ .font_size = 14, .color = .val(if (i < 2) .white else .black), .pointer_transparent = true });
        }
    }

    pub fn onAction(self: *Swatches, act: Action) !void {
        self.dirty = true;
        switch (act) {
            .next => {
                self.index = (self.index + 1) % palettes.len;
                self.copied = null;
            },
            .copy => |i| {
                self.copied = i;
                var code: [8]u8 = undefined;
                const hex = std.fmt.bufPrint(&code, "#{X:0>6}", .{palettes[self.index].colors[i]}) catch return;
                if (self.window) |w| w.application.platform.setClipboardText(.clipboard, hex) catch {};
            },
        }
    }

    pub fn onKeyEvent(self: *Swatches, ev: zer0.KeyEvent) !bool {
        if (!ev.down or ev.code != .space) return false;
        try self.onAction(.next);
        return true;
    }
};

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) smoke = true else return error.UnknownOption;
    }
    try zer0.runWith(Swatches, init.gpa, init.io, {}, .{
        .title = "Swatches",
        .app_id = "zer0-titlebar",
        .width = 740,
        .height = 460,
        .custom_chrome = true,
        .frame_limit = if (smoke) 3 else null,
    });
}
