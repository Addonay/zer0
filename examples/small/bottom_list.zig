//! A list that starts at its end and stays there as rows arrive, like a chat
//! (`zig build run-bottom-list`). Rows have different heights, measured when
//! they first come into sight. Scroll up and new rows no longer move it.
const words =
    "The quick brown fox jumps over the lazy dog, then stops for a rest by " ++
    "the river and watches the boats go past until the sun is down.";

const BottomList = struct {
    pub const Key = enum { rows };
    const UI = z.UI(BottomList);

    window: ?*z.Window = null,
    count: usize = 40,
    shown: z.ListRange = .{},

    pub fn onOpen(self: *BottomList, window: *z.Window) void {
        self.window = window;
        window.app.after(self, .start, 0, toEnd);
    }

    pub fn view(self: *const BottomList, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill(), .children = &.{
            ui.list(.{
                .key = .rows,
                .count = self.count,
                .row_height = 60,
                .measured = true,
                .follow_end = true,
                .onVisible = show,
                .row = row,
                .style = s.grow().wFull(),
            }),
            ui.row(.{ .style = s.p(3).gap(3).items(.center).bg(.surface), .children = &.{
                ui.button(.{ .label = "Add a row", .onClick = add }),
                ui.text(.{
                    .value = ui.fmt("Rows {d} to {d} are in sight", .{
                        self.shown.start + 1,
                        self.shown.end,
                    }),
                    .style = s.fg(.muted),
                }),
            } }),
        } });
    }

    fn row(_: *const BottomList, ui: *UI, index: usize) UI.Node {
        const shown = words[0 .. 20 + (index * 37) % (words.len - 20)];
        return ui.row(.{ .style = s.wFull().gap(3).px(3.5).py(2.5), .children = &.{
            ui.number(.{ .value = index + 1, .style = s.w(8).fg(.muted) }),
            ui.text(.{ .value = shown, .style = s.wrap().grow().minW(0).maxW(85) }),
        } });
    }

    fn toEnd(self: *BottomList) void {
        self.window.?.scrollToRow(.rows, self.count - 1, .end);
    }

    fn add(self: *BottomList) void {
        self.count += 1;
    }

    fn show(self: *BottomList, range: z.ListRange) void {
        self.shown = range;
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-bottom-list" });
    defer app.deinit();

    var bottomList: BottomList = .{};
    _ = try app.open(&bottomList, .{ .title = "Bottom list", .width = 440, .height = 520 });
    try app.run();
}
