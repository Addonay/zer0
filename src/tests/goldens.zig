//! Pixel goldens: small apps driven by `zer0.testing.Harness`, rendered by the
//! real Vulkan renderer offscreen and compared with PNGs in `goldens/`.
//!
//! `zig build test-goldens` runs them. They need a Vulkan driver; lavapipe
//! works headless (`VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.x86_64.json`).
//! Without one they are skipped. `ZER0_UPDATE_GOLDENS=1` rewrites the PNGs;
//! look at every rewritten picture before committing it.
//!
//! Text is drawn with the font in `fonts/`, so the pictures do not depend on
//! what the machine has installed; the tolerance absorbs antialiasing.
const std = @import("std");
const zer0 = @import("zer0").engine;
const gpu = @import("gpu");

const golden_dir = "src/tests/goldens/";

pub const fonts: []const zer0.FontFace = &.{.{ .family = "Roboto", .bytes = @embedFile("fonts/Roboto-Regular.ttf") }};

pub const Gpu = struct {
    ctx: gpu.vulkan.Context,
    dev: *gpu.Device,

    pub fn init(allocator: std.mem.Allocator) !Gpu {
        var ctx = gpu.vulkan.Context.init(.headless, .any) catch |err| {
            // A driver that was asked for by name has to be there.
            if (std.c.getenv("VK_ICD_FILENAMES") != null or std.c.getenv("VK_DRIVER_FILES") != null) return err;
            return error.SkipZigTest;
        };
        errdefer ctx.deinit();
        const dev = try allocator.create(gpu.Device);
        errdefer allocator.destroy(dev);
        dev.* = try gpu.Device.init(allocator, .{ .backend = ctx.device_options(), .defaults = .{ .color_format = .rgba8, .depth_format = .depth } });
        return .{ .ctx = ctx, .dev = dev };
    }

    pub fn deinit(self: *Gpu, allocator: std.mem.Allocator) void {
        self.ctx.wait_idle();
        self.dev.deinit();
        allocator.destroy(self.dev);
        self.ctx.deinit();
    }
};

pub fn expectGolden(h: anytype, name: []const u8) !void {
    const a = std.testing.allocator;
    var img = try h.capture(a);
    defer img.deinit(a);
    var path_buf: [256]u8 = undefined;
    const path = try std.fmt.bufPrint(&path_buf, golden_dir ++ "{s}.png", .{name});
    try zer0.testing.golden.expectMatches(a, std.testing.io, std.Io.Dir.cwd(), path, img, .{});
}

const Buttons = struct {
    pub const Action = union(enum) { go };
    pub const ui_fonts = fonts;

    pub fn init(_: *zer0.Graph) !Buttons {
        return .{};
    }

    pub fn view(_: *Buttons, v: *zer0.View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(16), .gap = 12, .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .background = .theme(.background) });
        var a = try root.row(.a, .{ .gap = 8 });
        try a.button(.primary, .{ .label = "Primary", .activate = .go });
        try a.button(.secondary, .{ .label = "Secondary", .variant = .secondary, .activate = .go });
        try a.button(.quiet, .{ .label = "Quiet", .variant = .quiet, .activate = .go });
        try a.button(.danger, .{ .label = "Delete", .variant = .destructive, .activate = .go });
        var b = try root.row(.b, .{ .gap = 8, .align_items = .center });
        try b.button(.hovered, .{ .label = "Hovered", .variant = .secondary, .activate = .go });
        try b.button(.focused, .{ .label = "Focused", .variant = .quiet, .activate = .go });
        try b.button(.off, .{ .label = "Disabled", .enabled = .val(false), .activate = .go });
        try b.iconButton(.icon, .{ .glyph = .close, .accessible_name = "Close", .variant = .quiet });
        var c = try root.row(.c, .{ .gap = 6, .align_items = .center });
        const glyphs = [_]zer0.ui.widget.Glyph{ .check, .chevron_down, .chevron_right, .close, .plus, .minus, .search, .menu, .more, .calendar, .info, .warning, .copy, .refresh, .arrow_up, .arrow_left };
        for (glyphs, 0..) |g, i| try c.glyph(i, g, .{ .size = 16, .color = .theme(.foreground) });
    }

    pub fn onAction(_: *Buttons, _: Action) !void {}
};

test "golden: button variants and states" {
    const a = std.testing.allocator;
    var g = try Gpu.init(a);
    defer g.deinit(a);
    var h = try zer0.testing.Harness(Buttons).initOn(a, std.testing.io, g.dev, .init(480, 150), {});
    defer h.deinit();
    try h.click(.hovered);
    try h.key(.tab, .{});
    try h.expectFocused(.focused);
    try h.hover(.hovered);
    // Let the hover colour finish its transition.
    try h.advance(200);
    try expectGolden(&h, "buttons");
}

const Menus = struct {
    pub const Action = union(enum) { go, wrap };
    pub const ui_fonts = fonts;
    wrap: bool = true,

    pub fn init(_: *zer0.Graph) !Menus {
        return .{};
    }

    pub fn view(self: *Menus, v: *zer0.View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .background = .theme(.background) });
        var bar = try root.menuBar(.bar, .{});
        if (try bar.menu(.file, .{ .label = "File", .chevron = false })) |menu| {
            var m = menu;
            try m.menuHeading(.heading, "Document");
            try m.menuItem(.open, .{ .label = "Open…", .shortcut = "Ctrl+O", .activate = .go });
            try m.menuItem(.wrap, .{ .label = "Word wrap", .checked = self.wrap, .keep_open = true, .activate = .wrap });
            _ = try m.submenu(.recent, .{ .label = "Open recent" });
            try m.menuDivider(.line);
            try m.menuItem(.quit, .{ .label = "Quit", .danger = true, .activate = .go });
            try m.menuItem(.off, .{ .label = "Print", .enabled = false });
        }
        _ = try bar.menu(.edit, .{ .label = "Edit", .chevron = false });
    }

    pub fn onAction(self: *Menus, act: Action) !void {
        if (act == .wrap) self.wrap = !self.wrap;
    }
};

test "golden: an open menu" {
    const a = std.testing.allocator;
    var g = try Gpu.init(a);
    defer g.deinit(a);
    var h = try zer0.testing.Harness(Menus).initOn(a, std.testing.io, g.dev, .init(320, 260), {});
    defer h.deinit();
    try h.click(.file);
    try h.expectShown(.open);
    try h.key(.arrow_down, .{});
    try h.advance(300);
    try expectGolden(&h, "menu_open");
}

const Table = struct {
    pub const Action = union(enum) { row: usize, sort: usize };
    pub const ui_fonts = fonts;
    selected: usize = 2,

    pub fn init(_: *zer0.Graph) !Table {
        return .{};
    }

    const columns = [_]zer0.ui.widgets.Column{
        .{ .title = "Name", .sortable = true },
        .{ .title = "Kind", .width = .{ .px = 70 } },
        .{ .title = "Size", .width = .{ .px = 70 }, .alignment = .end },
    };

    fn row(self: *Table, v: *zer0.View(Action), i: usize) anyerror!void {
        var r = try v.tableRow(i, .{ .columns = &columns, .striped = true, .index = i, .selected = i == self.selected, .activate = .{ .row = i } });
        var buf: [16]u8 = undefined;
        try r.text(std.fmt.bufPrint(&buf, "file-{d}.txt", .{i}) catch "");
        try r.text(if (i % 3 == 0) "Folder" else "Text");
        try r.text(std.fmt.bufPrint(&buf, "{d} KB", .{i * 7 + 1}) catch "");
    }

    pub fn view(self: *Table, v: *zer0.View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .background = .theme(.background) });
        try root.table(.table, .{ .columns = &columns, .count = 50, .sort = .{ .column = 0 }, .sort_change = .to(.sort) }, self, row);
    }

    pub fn onAction(_: *Table, _: Action) !void {}
};

test "golden: a table" {
    const a = std.testing.allocator;
    var g = try Gpu.init(a);
    defer g.deinit(a);
    var h = try zer0.testing.Harness(Table).initOn(a, std.testing.io, g.dev, .init(360, 240), {});
    defer h.deinit();
    try h.frame();
    try expectGolden(&h, "table");
}

test {
    _ = @import("drawing_goldens.zig");
}

test "Vulkan: a packed texture patch lands at the right offset and preserves its neighbours" {
    const Picture = struct {
        pub const Action = enum { none };

        pub fn init(_: *zer0.Graph) !@This() {
            return .{};
        }

        pub fn view(_: *@This(), v: *zer0.View(Action)) !void {
            try v.image(.picture, .{ .texture = 7 }, .{
                .width = .fill,
                .height = .fill,
                .accessible_name = "Patch test",
            });
        }

        pub fn onAction(_: *@This(), _: Action) !void {}
    };

    const a = std.testing.allocator;
    var g = try Gpu.init(a);
    defer g.deinit(a);
    var h = try zer0.testing.Harness(Picture).initOn(
        a,
        std.testing.io,
        g.dev,
        .init(80, 60),
        {},
    );
    defer h.deinit();

    var pixels: [8 * 6 * 4]u8 = @splat(255);
    try h.rt.createRgbaTexture(7, 8, 6, &pixels);
    var before = try h.capture(a);
    defer before.deinit(a);

    const patch = [_]u8{
        255, 0, 0,   255, 0, 255, 0, 255,
        0,   0, 255, 255, 0, 0,   0, 255,
    };
    try h.rt.updateTexturePart(7, .{
        .x = 3,
        .y = 1,
        .width = 2,
        .height = 2,
        .pixels = &patch,
    });
    var actual = try h.capture(a);
    defer actual.deinit(a);
    try std.testing.expect(!std.mem.eql(u8, before.pixels, actual.pixels));

    // Compare the entire output with a full upload, including filtered edges.
    @memcpy(pixels[44..52], patch[0..8]);
    @memcpy(pixels[76..84], patch[8..16]);
    try h.rt.createRgbaTexture(7, 8, 6, &pixels);
    var expected = try h.capture(a);
    defer expected.deinit(a);
    try std.testing.expectEqualSlices(u8, expected.pixels, actual.pixels);
}

test "Vulkan: a picture larger than the staging of a frame, and what is drawn with it" {
    const Large = struct {
        pub const Action = enum { none };

        pub fn init(_: *zer0.Graph) !@This() {
            return .{};
        }

        pub fn view(_: *@This(), v: *zer0.View(Action)) !void {
            try v.image(.picture, .{ .texture = 7 }, .{
                .width = .fill,
                .height = .fill,
                .accessible_name = "Large picture",
            });
        }

        pub fn onAction(_: *@This(), _: Action) !void {}
    };

    const a = std.testing.allocator;
    var g = try Gpu.init(a);
    defer g.deinit(a);
    var h = try zer0.testing.Harness(Large).initOn(a, std.testing.io, g.dev, .init(80, 60), {});
    defer h.deinit();

    // 20 MB, where a frame has 16 MiB ready.
    const width = 2500;
    const height = 2000;
    const pixels = try a.alloc([4]u8, width * height);
    defer a.free(pixels);
    for ([_][4]u8{ .{ 255, 0, 0, 255 }, .{ 0, 0, 255, 255 } }) |color| {
        @memset(pixels, color);
        try h.rt.createRgbaTexture(7, width, height, @ptrCast(pixels));
        var shown = try h.capture(a);
        defer shown.deinit(a);
        const middle = (30 * 80 + 40) * 4;
        try std.testing.expectEqualSlices(u8, &color, shown.pixels[middle..][0..4]);
    }
}
