//! A to-do list in the terminal that opens a window when asked
//! (`zig build run-window-on-demand`). Type `add buy milk`, `list`, `show` or
//! `quit`. The window edits the same list; closing it goes back to the
//! terminal. Until `show` nothing touches the display, so the program also
//! runs where there is none.
pub fn main(init: std.process.Init) !void {
    var todos: Todos = .{ .gpa = init.gpa };
    defer todos.deinit();
    var buffer: [512]u8 = undefined;
    var in = std.Io.File.stdin().reader(init.io, &buffer);
    help();
    while (try in.interface.takeDelimiter('\n')) |line| {
        const text = std.mem.trim(u8, line, " \r");
        if (std.mem.startsWith(u8, text, "add ")) {
            try todos.add(std.mem.trim(u8, text[4..], " "));
        } else if (std.mem.eql(u8, text, "list")) {
            todos.print();
        } else if (std.mem.eql(u8, text, "show")) {
            try show(init.gpa, &todos);
        } else if (std.mem.eql(u8, text, "quit")) {
            return;
        } else if (text.len > 0) help();
    }
}

fn help() void {
    std.debug.print("add <text>, list, show or quit\n", .{});
}

/// Returns when the window is closed.
fn show(gpa: std.mem.Allocator, todos: *Todos) !void {
    var app = z.Application.init(gpa, .{ .app_id = "zer0-window-on-demand" });
    defer app.deinit();
    _ = try app.open(todos, .{ .title = "To do", .width = 380, .height = 420 });
    try app.run();
}

const Todo = struct { text: []const u8, done: bool = false };

const Todos = struct {
    const UI = z.UI(Todos);

    gpa: std.mem.Allocator,
    items: std.ArrayList(Todo) = .empty,
    typed: z.TextBuffer(120) = .{},

    fn deinit(self: *Todos) void {
        for (self.items.items) |todo| self.gpa.free(todo.text);
        self.items.deinit(self.gpa);
    }

    fn add(self: *Todos, text: []const u8) !void {
        const kept = try self.gpa.dupe(u8, text);
        errdefer self.gpa.free(kept);
        try self.items.append(self.gpa, .{ .text = kept });
    }

    fn print(self: *const Todos) void {
        for (self.items.items) |todo| {
            std.debug.print("[{s}] {s}\n", .{ if (todo.done) "x" else " ", todo.text });
        }
    }

    pub fn view(self: *const Todos, ui: *UI) UI.Node {
        var list = ui.beginScroll(.{ .style = s.grow().gap(2) });
        for (self.items.items, 0..) |todo, i| list.append(ui.checkbox(.{
            .label = todo.text,
            .on = todo.done,
            .onClick = ui.bind(toggle, i),
        }));
        return ui.col(.{ .style = s.fill().p(5).gap(3), .children = &.{
            ui.input(.{
                .label = "New to-do",
                .placeholder = "Something to do, then Enter",
                .value = self.typed.text(),
                .onChange = type_,
                .onSubmit = UI.attempt(submit),
                .style = s.wFull(),
            }),
            list.end(),
        } });
    }

    fn toggle(self: *Todos, index: usize) void {
        const todo = &self.items.items[index];
        todo.done = !todo.done;
    }

    fn type_(self: *Todos, text: []const u8) void {
        self.typed.set(text);
    }

    fn submit(self: *Todos) !void {
        if (self.typed.text().len == 0) return;
        try self.add(self.typed.text());
        self.typed.clear();
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;
