//! Every demo on the documentation site, by the name its pages use. Each file
//! is a program of its own: the site shows it as it is and runs it as it is.
pub const all = .{
    .{ .name = "adaptive", .file = @import("adaptive.zig") },
    .{ .name = "autocomplete", .file = @import("autocomplete.zig") },
    .{ .name = "avatar", .file = @import("avatar.zig") },
    .{ .name = "badge", .file = @import("badge.zig") },
    .{ .name = "banner", .file = @import("banner.zig") },
    .{ .name = "board", .file = @import("board.zig") },
    .{ .name = "breadcrumb", .file = @import("breadcrumb.zig") },
    .{ .name = "button", .file = @import("button.zig") },
    .{ .name = "calendar", .file = @import("calendar.zig") },
    .{ .name = "canvas", .file = @import("canvas.zig") },
    .{ .name = "card", .file = @import("card.zig") },
    .{ .name = "checkbox", .file = @import("checkbox.zig") },
    .{ .name = "color_picker", .file = @import("color_picker.zig") },
    .{ .name = "component", .file = @import("component.zig") },
    .{ .name = "confirm", .file = @import("confirm.zig") },
    .{ .name = "context_menu", .file = @import("context_menu.zig") },
    .{ .name = "counter", .file = @import("counter.zig") },
    .{ .name = "date_picker", .file = @import("date_picker.zig") },
    .{ .name = "dialog", .file = @import("dialog.zig") },
    .{ .name = "disclosure", .file = @import("disclosure.zig") },
    .{ .name = "drag", .file = @import("drag.zig") },
    .{ .name = "drag_drop", .file = @import("drag_drop.zig") },
    .{ .name = "drawing", .file = @import("drawing.zig") },
    .{ .name = "empty_state", .file = @import("empty_state.zig") },
    .{ .name = "enter_exit", .file = @import("enter_exit.zig") },
    .{ .name = "form", .file = @import("form.zig") },
    .{ .name = "gradient", .file = @import("gradient.zig") },
    .{ .name = "grid", .file = @import("grid.zig") },
    .{ .name = "icon_button", .file = @import("icon_button.zig") },
    .{ .name = "layout", .file = @import("layout.zig") },
    .{ .name = "link", .file = @import("link.zig") },
    .{ .name = "list", .file = @import("list.zig") },
    .{ .name = "loop", .file = @import("loop.zig") },
    .{ .name = "menu", .file = @import("menu.zig") },
    .{ .name = "number_field", .file = @import("number_field.zig") },
    .{ .name = "pagination", .file = @import("pagination.zig") },
    .{ .name = "particles", .file = @import("particles.zig") },
    .{ .name = "popover", .file = @import("popover.zig") },
    .{ .name = "progress", .file = @import("progress.zig") },
    .{ .name = "radio_group", .file = @import("radio_group.zig") },
    .{ .name = "range_slider", .file = @import("range_slider.zig") },
    .{ .name = "rich_text", .file = @import("rich_text.zig") },
    .{ .name = "scroll", .file = @import("scroll.zig") },
    .{ .name = "search_field", .file = @import("search_field.zig") },
    .{ .name = "segmented", .file = @import("segmented.zig") },
    .{ .name = "select", .file = @import("select.zig") },
    .{ .name = "shared", .file = @import("shared.zig") },
    .{ .name = "sheet", .file = @import("sheet.zig") },
    .{ .name = "slider", .file = @import("slider.zig") },
    .{ .name = "split", .file = @import("split.zig") },
    .{ .name = "spring", .file = @import("spring.zig") },
    .{ .name = "stepper", .file = @import("stepper.zig") },
    .{ .name = "switch", .file = @import("switch.zig") },
    .{ .name = "table", .file = @import("table.zig") },
    .{ .name = "tabs", .file = @import("tabs.zig") },
    .{ .name = "text", .file = @import("text.zig") },
    .{ .name = "text_area", .file = @import("text_area.zig") },
    .{ .name = "text_field", .file = @import("text_field.zig") },
    .{ .name = "theme", .file = @import("theme.zig") },
    .{ .name = "timer", .file = @import("timer.zig") },
    .{ .name = "toast", .file = @import("toast.zig") },
    .{ .name = "toggle_button", .file = @import("toggle_button.zig") },
    .{ .name = "tooltip", .file = @import("tooltip.zig") },
    .{ .name = "tree", .file = @import("tree.zig") },
    .{ .name = "undo", .file = @import("undo.zig") },
    .{ .name = "virtual_list", .file = @import("virtual_list.zig") },
    .{ .name = "zero", .file = @import("zero.zig") },
};

test "every demo draws, and answers the pointer and the keyboard" {
    const std = @import("std");
    const zer0 = @import("zer0");
    inline for (all) |demo| {
        errdefer std.debug.print("demo: {s}\n", .{demo.name});
        var h = try zer0.testing.Harness(demo.file.App).init(std.testing.allocator, std.testing.io, .init(480, 300));
        defer h.deinit();
        try h.advance(400);
        for (0..8) |_| {
            try h.key(.tab, .{});
            try h.key(.space, .{});
            try h.key(.arrow_down, .{});
            try h.advance(100);
        }
        try h.moveTo(.init(240, 150));
        try h.press(0, .{});
        try h.moveTo(.init(300, 120));
        try h.release(0, .{});
        try h.advance(400);
    }
}
