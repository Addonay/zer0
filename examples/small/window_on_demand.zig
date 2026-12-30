//! A to-do list in the terminal that opens a window when asked
//! (`zig build run-window-on-demand`). Type `add buy milk`, `list`, `show` or
//! `quit`. The window edits the same list; closing it goes back to the
//! terminal. Until `show` nothing touches the display, so the program also
//! runs where there is none.
const std = @import("std");
const zer0 = @import("zer0");

const Todo = struct { text: []const u8, done: bool = false };

const Todos = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList(Todo) = .empty,

    fn add(self: *Todos, text: []const u8) !void {
        const kept = try self.allocator.dupe(u8, text);
        errdefer self.allocator.free(kept);
        try self.items.append(self.allocator, .{ .text = kept });
    }

    fn deinit(self: *Todos) void {
        for (self.items.items) |t| self.allocator.free(t.text);
        self.items.deinit(self.allocator);
    }
};

const TodoWindow = struct {
    pub const Action = union(enum) { toggle: usize, typed: []const u8, add };

    todos: *Todos,
    ui: ?zer0.Ui(Action) = null,
    typed: [120]u8 = undefined,
    typed_len: usize = 0,
    dirty: bool = false,

    pub fn initWith(_: std.mem.Allocator, _: *zer0.Graph, todos: *Todos) !TodoWindow {
        return .{ .todos = todos };
    }

    pub fn onStart(self: *TodoWindow, ui: zer0.Ui(Action)) !void {
        self.ui = ui;
    }

    pub fn consumeNeedsRebuild(self: *TodoWindow) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn view(self: *TodoWindow, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 12 });
        try page.textField(.new, .{ .placeholder = "Something to do, then Enter", .accessible_name = "New to-do", .width = .fill, .max_bytes = 120, .change = .to(.typed), .submit = .add });
        var list = try page.scroll(.list, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 }, .gap = 8 });
        for (self.todos.items.items, 0..) |t, i| try list.checkbox(i, .{ .label = t.text, .checked = .val(t.done), .activate = .{ .toggle = i } });
    }

    pub fn onAction(self: *TodoWindow, act: Action) !void {
        switch (act) {
            .toggle => |i| self.todos.items.items[i].done = !self.todos.items.items[i].done,
            .typed => |t| {
                self.typed_len = @min(t.len, self.typed.len);
                @memcpy(self.typed[0..self.typed_len], t[0..self.typed_len]);
            },
            .add => if (self.typed_len > 0) {
                try self.todos.add(self.typed[0..self.typed_len]);
                self.typed_len = 0;
                self.ui.?.setText(.new, "");
            },
        }
        self.dirty = true;
    }
};

pub fn main(init: std.process.Init) !void {
    var todos: Todos = .{ .allocator = init.gpa };
    defer todos.deinit();
    var in_buf: [512]u8 = undefined;
    var in = std.Io.File.stdin().reader(init.io, &in_buf);
    std.debug.print("add <text>, list, show or quit\n", .{});
    while (try in.interface.takeDelimiter('\n')) |line| {
        const text = std.mem.trim(u8, line, " \r");
        if (std.mem.startsWith(u8, text, "add ")) {
            try todos.add(std.mem.trim(u8, text[4..], " "));
        } else if (std.mem.eql(u8, text, "list")) {
            for (todos.items.items) |t| std.debug.print("[{s}] {s}\n", .{ if (t.done) "x" else " ", t.text });
        } else if (std.mem.eql(u8, text, "show")) {
            const application = try zer0.Application.init(init.gpa, init.io, .{ .app_id = "zer0-window-on-demand" });
            defer application.deinit();
            _ = try application.open(TodoWindow, &todos, .{ .title = "To do", .app_id = "zer0-window-on-demand", .width = 380, .height = 420 });
            try application.run();
        } else if (std.mem.eql(u8, text, "quit")) {
            return;
        } else if (text.len > 0) std.debug.print("add <text>, list, show or quit\n", .{});
    }
}
