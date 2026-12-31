//! A field that greets whoever is named in it.
const std = @import("std");
const zer0 = @import("zer0");

/// The text a field sends is borrowed, so this keeps a copy.
const Text = struct {
    bytes: [40]u8 = @splat(0),
    len: usize = 0,

    fn of(text: []const u8) Text {
        var t: Text = .{ .len = @min(text.len, 40) };
        @memcpy(t.bytes[0..t.len], text[0..t.len]);
        return t;
    }
};

pub const App = struct {
    pub const Action = union(enum) { name: []const u8, clear };

    name: zer0.Cell(Text),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .name = try .create(graph, .{}) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const name = try v.read(self.name);
        var buf: [64]u8 = undefined;
        const greeting = if (name.len == 0) "Who is there?" else try std.fmt.bufPrint(&buf, "Hello, {s}.", .{name.bytes[0..name.len]});

        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.label(.greeting, greeting, .{ .font_size = 22 });
        try page.textField(.name, .{
            .placeholder = "Your name",
            .accessible_name = "Your name",
            .value = name.bytes[0..name.len],
            .max_bytes = 40,
            .width = .{ .px = 260 },
            .change = .to(.name),
            .cancel = .clear,
        });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.name.set(switch (action) {
            .name => |text| .of(text),
            .clear => .{},
        });
    }
};

pub const main = zer0.entry(App, .{ .title = "Text field", .width = 480, .height = 300 });
