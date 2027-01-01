//! The kinds of window an app can open (`zig build run-window-kinds`): plain,
//! belonging to another, on top of all others, of a fixed size, without a
//! frame, see-through, and opened hidden to be shown later.
pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-window-kinds" });
    defer app.deinit();

    var start: Start = .{};
    defer start.deinit(init.gpa);
    _ = try app.open(&start, .{ .title = "Window kinds", .width = 560, .height = 340 });
    try app.run();
}

const Kind = enum {
    normal,
    dialog,
    on_top,
    fixed,
    no_frame,
    see_through,
    hidden,

    fn name(kind: Kind) []const u8 {
        return switch (kind) {
            .normal => "Normal",
            .dialog => "Belongs to this one",
            .on_top => "Always on top",
            .fixed => "Fixed size",
            .no_frame => "Own title bar",
            .see_through => "See-through",
            .hidden => "Shown after 2 seconds",
        };
    }
};

const Start = struct {
    const UI = z.UI(Start);

    window: ?*z.Window = null,
    asking: bool = false,
    opened: std.ArrayList(*Child) = .empty,

    fn deinit(self: *Start, gpa: std.mem.Allocator) void {
        for (self.opened.items) |child| gpa.destroy(child);
        self.opened.deinit(gpa);
    }

    pub fn onOpen(self: *Start, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(self: *const Start, ui: *UI) UI.Node {
        var kinds = ui.beginRow(.{ .style = s.gap(2.5).wrap() });
        for (std.enums.values(Kind)) |kind| kinds.append(ui.button(.{
            .label = kind.name(),
            .variant = .secondary,
            .onClick = ui.bind(open, kind),
        }));
        const title = s.text(.lg).font(.semibold);
        return ui.col(.{ .style = s.fill().p(6).gap(4), .children = &.{
            ui.text(.{ .value = "Open a window", .heading = 1, .style = title }),
            kinds.end(),
            ui.text(.{ .value = "This window", .heading = 1, .style = title }),
            ui.row(.{ .style = s.gap(2.5), .children = &.{
                ui.button(.{
                    .label = "Swap width and height",
                    .variant = .secondary,
                    .onClick = turn,
                }),
                ui.button(.{
                    .label = "Ask something",
                    .variant = .secondary,
                    .onClick = ask,
                }),
            } }),
            if (self.asking) ui.confirm(.{
                .title = "Are you sure?",
                .text = "Nothing happens either way.",
                .onConfirm = answer,
                .onCancel = answer,
            }) else .empty,
        } });
    }

    fn open(self: *Start, kind: Kind) !void {
        const window = self.window.?;
        const gpa = window.app.gpa;
        const child = try gpa.create(Child);
        child.* = .{ .kind = kind };
        self.opened.append(gpa, child) catch |err| {
            gpa.destroy(child);
            return err;
        };
        _ = try window.app.open(child, .{
            .title = kind.name(),
            .width = 300,
            .height = 220,
            .parent = if (kind == .dialog) window else null,
            .always_on_top = kind == .on_top,
            .resizable = kind != .fixed,
            .titlebar = if (kind == .no_frame) .custom else .system,
            .transparent = kind == .see_through,
            .visible = kind != .hidden,
        });
    }

    fn turn(self: *Start) void {
        const size = self.window.?.size();
        self.window.?.resize(@trunc(size.height), @trunc(size.width));
    }

    fn ask(self: *Start) void {
        self.asking = true;
    }

    fn answer(self: *Start) void {
        self.asking = false;
    }
};

const Child = struct {
    const UI = z.UI(Child);

    kind: Kind,
    window: ?*z.Window = null,

    pub fn onOpen(self: *Child, window: *z.Window) void {
        self.window = window;
        if (self.kind == .hidden) window.app.after(self, .show, 2000, show);
    }

    pub fn view(self: *const Child, ui: *UI) UI.Node {
        const glass = z.ThemeColor.hex(0x3e63dd).alpha(0.45);
        const back = s.fill().bg(if (self.kind == .see_through) glass else .background);
        return ui.col(.{ .style = back, .children = &.{
            if (self.kind == .no_frame) bar(ui) else .empty,
            ui.col(.{ .style = s.grow().p(5).gap(3).items(.start), .children = &.{
                ui.text(.{ .value = self.kind.name(), .style = s.font(.semibold) }),
                ui.button(.{ .label = "Close", .onClick = close }),
            } }),
        } });
    }

    fn bar(ui: *UI) UI.Node {
        return ui.titleBar(.{ .style = s.h(9).pl(3).bg(.surface), .children = &.{
            ui.text(.{ .value = "Own title bar", .style = s.grow() }),
            ui.windowControls(.{}),
        } });
    }

    fn show(self: *Child) void {
        self.window.?.setVisible(true);
    }

    fn close(self: *Child) void {
        self.window.?.close();
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;
