//! A dialog with a field. Escape closes it, and the button has the focus again.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { open, close };

    open: zer0.Cell(bool),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .open = try .create(graph, false) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const open = try v.read(self.open);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.button(.rename, .{ .label = "Rename", .activate = .open });
        if (open) {
            var dialog = try page.dialog(.dialog, .{ .title = "Rename file", .width = 320, .dismiss = .close });
            try dialog.textField(.name, .{ .initial_text = "notes.txt", .accessible_name = "File name", .width = .fill, .submit = .close });
            var buttons = try dialog.row(.buttons, .{ .gap = 8, .justify_content = .end });
            try buttons.button(.cancel, .{ .label = "Cancel", .variant = .quiet, .activate = .close });
            try buttons.button(.save, .{ .label = "Rename", .activate = .close });
        }
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.open.set(action == .open);
    }
};

pub const main = zer0.entry(App, .{ .title = "Dialog", .width = 480, .height = 300 });
