//! Several windows in one app (`zig build run-windows`). The main window opens
//! documents that belong to it. Each has its own state, and one with changes
//! does not close until it is saved.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-windows" });
    defer app.deinit();

    var desk: Desk = .{};
    defer desk.deinit(init.gpa);
    _ = try app.open(&desk, .{ .title = "Windows", .width = 420, .height = 260 });
    try app.run();
}

const Desk = struct {
    const UI = z.UI(Desk);

    window: ?*z.Window = null,
    documents: std.ArrayList(*Document) = .empty,

    fn deinit(self: *Desk, gpa: std.mem.Allocator) void {
        for (self.documents.items) |document| gpa.destroy(document);
        self.documents.deinit(gpa);
    }

    pub fn onOpen(self: *Desk, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(self: *const Desk, ui: *UI) UI.Node {
        const opened = self.documents.items.len;
        return ui.col(.{
            .style = s.fill().p(6).gap(3.5).items(.start),
            .children = &.{
                ui.text(.{
                    .value = "Documents",
                    .heading = 1,
                    .style = s.text(.xl2).font(.semibold),
                }),
                ui.text(.{
                    .value = ui.fmt("Opened so far: {d}", .{opened}),
                    .style = s.fg(.muted),
                }),
                ui.button(.{ .label = "New document", .onClick = UI.attempt(open) }),
                ui.button(.{ .label = "Quit", .variant = .ghost, .onClick = quit }),
            },
        });
    }

    fn open(self: *Desk) !void {
        const app = self.window.?.app;
        const document = try app.gpa.create(Document);
        errdefer app.gpa.destroy(document);
        document.* = .{ .number = self.documents.items.len + 1 };

        try self.documents.ensureUnusedCapacity(app.gpa, 1);
        var buffer: [32]u8 = undefined;
        _ = try app.open(document, .{
            .title = try std.fmt.bufPrint(&buffer, "Document {d}", .{document.number}),
            .width = 360,
            .height = 220,
            .parent = self.window,
        });
        self.documents.appendAssumeCapacity(document);
    }

    fn quit(self: *Desk) void {
        self.window.?.app.quit();
    }
};

const Document = struct {
    const UI = z.UI(Document);

    number: usize,
    window: ?*z.Window = null,
    changes: u32 = 0,

    pub fn onOpen(self: *Document, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(self: *const Document, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().p(6).gap(3.5).items(.start),
            .children = &.{
                ui.text(.{
                    .value = ui.fmt("Unsaved changes: {d}", .{self.changes}),
                }),
                ui.button(.{
                    .label = "Change",
                    .variant = .secondary,
                    .onClick = change,
                }),
                ui.button(.{
                    .label = "Save",
                    .enabled = self.changes > 0,
                    .onClick = save,
                }),
            },
        });
    }

    /// False keeps the window open.
    pub fn onCloseRequested(self: *Document) bool {
        if (self.changes == 0) return true;
        self.window.?.toastWith(self, .{
            .title = "This document has changes",
            .text = "Save it before you close it.",
            .tone = .warning,
            .action = "Save",
            .onAction = save,
        });
        return false;
    }

    fn change(self: *Document) void {
        self.changes += 1;
        self.retitle();
    }

    fn save(self: *Document) void {
        self.changes = 0;
        self.retitle();
    }

    fn retitle(self: *Document) void {
        const mark = if (self.changes > 0) "*" else "";
        var buffer: [32]u8 = undefined;
        const title = std.fmt.bufPrint(&buffer, "{s}Document {d}", .{ mark, self.number });
        self.window.?.setTitle(title catch return);
    }
};
