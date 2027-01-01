//! Runs the small examples: `zer0-small NAME`, or `zig build run-NAME`. Each
//! file beside this one is a whole program with its own `main`. They share one
//! executable because forty of them would take forty times the disk and
//! minutes to build.
const std = @import("std");
const names = @import("names.zig");

const mains = .{
    @import("anchors.zig"),
    @import("bottom_list.zig"),
    @import("composition.zig"),
    @import("data_table.zig"),
    @import("deep_tree.zig"),
    @import("drag_drop.zig"),
    @import("focus_ring.zig"),
    @import("gif.zig"),
    @import("gradients.zig"),
    @import("grid_layout.zig"),
    @import("hello_world.zig"),
    @import("image_loading.zig"),
    @import("images.zig"),
    @import("menus.zig"),
    @import("move_between_windows.zig"),
    @import("notifications.zig"),
    @import("opacity.zig"),
    @import("painting.zig"),
    @import("patterns.zig"),
    @import("photo_grid.zig"),
    @import("popovers.zig"),
    @import("pressure.zig"),
    @import("quit_on_close.zig"),
    @import("scrolling.zig"),
    @import("shadows.zig"),
    @import("shared_state.zig"),
    @import("spinners.zig"),
    @import("springs.zig"),
    @import("tab_order.zig"),
    @import("testing.zig"),
    @import("text_input.zig"),
    @import("text_layout.zig"),
    @import("text_wrap.zig"),
    @import("typography.zig"),
    @import("uniform_list.zig"),
    @import("vector_icon.zig"),
    @import("window_kinds.zig"),
    @import("window_moving.zig"),
    @import("window_on_demand.zig"),
    @import("window_position.zig"),
    @import("window_shadow.zig"),
};

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    if (args.next()) |wanted| {
        inline for (names.all, mains) |name, example| {
            if (std.mem.eql(u8, name, wanted)) return example.main(init);
        }
        if (!std.mem.eql(u8, wanted, "--list")) {
            std.debug.print("There is no example called \"{s}\". There are:\n", .{wanted});
        }
    } else std.debug.print("Name an example to run:\n", .{});
    for (names.all) |name| std.debug.print("{s}\n", .{name});
}

test {
    // Their `main` too, so that every example is compiled.
    inline for (mains) |example| _ = &example.main;
}
