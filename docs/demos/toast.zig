//! Toasts come from the app's handle, not from the view.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { saved, delete, undo };

    ui: ?zer0.Ui(Action) = null,

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn onStart(self: *App, handle: zer0.Ui(Action)) !void {
        self.ui = handle;
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.row(.page, .{ .width = .fill, .height = .fill, .gap = 8, .justify_content = .center, .padding = .all(28) });
        try page.button(.save, .{ .label = "Save", .activate = .saved });
        try page.button(.delete, .{ .label = "Delete", .variant = .secondary, .activate = .delete });
    }

    pub fn onAction(self: *App, action: Action) !void {
        const ui = self.ui orelse return;
        switch (action) {
            .saved => ui.toast(.{ .title = "Saved", .body = "Your changes are safe.", .kind = .success, .duration_ms = 3000 }),
            .delete => ui.toast(.{ .title = "File deleted", .button = .{ .label = "Undo", .action = .undo } }),
            .undo => ui.toast(.{ .title = "It is back", .duration_ms = 2000 }),
        }
    }
};

pub const main = zer0.entry(App, .{ .title = "Toast", .width = 480, .height = 300 });
