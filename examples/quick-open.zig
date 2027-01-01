//! A box that finds files as you type (`zig build run-quick-open`). The arrow
//! keys move through what was found while you go on typing, Enter opens one,
//! and Ctrl+Shift+P lists everything the app can do.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-quick-open" });
    defer app.deinit();

    var project: Project = .init(init.gpa);
    defer project.deinit();
    for (0..500) |_| try project.add();
    _ = try app.open(&project, .{ .title = "Quick open", .width = 780, .height = 520 });
    try app.run();
}

const File = struct {
    id: u64,
    folder: []const u8,
    lines: u32,

    const folders = [_][]const u8{
        "ui", "reactive", "scene", "gpu", "renderer", "core",
    };

    fn make(id: u64) File {
        return .{
            .id = id,
            .folder = folders[id % folders.len],
            .lines = @intCast(40 + id * 37 % 620),
        };
    }

    fn path(self: File, buffer: []u8) []const u8 {
        return std.fmt.bufPrint(buffer, "src/{s}/part_{d}.zig", .{
            self.folder, self.id,
        }) catch unreachable;
    }
};

const Project = struct {
    pub const Key = union(enum) { search, file: u64 };
    const UI = z.UI(Project);

    gpa: std.mem.Allocator,
    window: ?*z.Window = null,
    files: std.ArrayList(File) = .empty,
    next_id: u64 = 1,
    query: z.TextBuffer(128) = .init(""),
    /// The files that match, by their place in `files`.
    found: std.ArrayList(u32) = .empty,
    /// One of `found`.
    selected: usize = 0,
    opened: ?File = null,

    fn init(gpa: std.mem.Allocator) Project {
        return .{ .gpa = gpa };
    }

    fn deinit(self: *Project) void {
        self.files.deinit(self.gpa);
        self.found.deinit(self.gpa);
    }

    pub fn onOpen(self: *Project, window: *z.Window) void {
        self.window = window;
        window.focus(.search);
    }

    fn current(self: *const Project) ?File {
        if (self.selected >= self.found.items.len) return null;
        return self.files.items[self.found.items[self.selected]];
    }

    // ---- what it shows ----

    pub fn view(self: *const Project, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().p(5).gap(3), .children = &.{
            self.toolbar(ui),
            ui.row(.{ .style = s.grow().gap(4).items(.stretch), .children = &.{
                self.results(ui),
                self.details(ui),
            } }),
            self.commands(ui),
        } });
    }

    fn toolbar(self: *const Project, ui: *UI) UI.Node {
        return ui.row(.{ .style = s.gap(2.5).items(.center), .children = &.{
            ui.input(.{
                .key = .search,
                .label = "Search files",
                .placeholder = "Search files",
                .value = self.query.text(),
                .onChange = search,
                .onSubmit = open,
                .onUp = previous,
                .onDown = next,
                .style = s.grow(),
            }),
            ui.button(.{
                .label = "Add",
                .variant = .secondary,
                .onClick = UI.attempt(add),
            }),
            ui.button(.{
                .label = "Delete",
                .variant = .secondary,
                .enabled = self.current() != null,
                .onClick = delete,
            }),
            ui.button(.{
                .label = "Turn around",
                .variant = .ghost,
                .onClick = turnAround,
            }),
        } });
    }

    fn results(self: *const Project, ui: *UI) UI.Node {
        const look = s.grow().rounded(.lg).border(.border).bg(.surface);
        if (self.found.items.len == 0) return ui.emptyState(.{
            .title = "No such file",
            .text = "Type less, or something else.",
            .icon = .search,
            .style = look,
        });
        return ui.list(.{
            .label = "Files",
            .count = self.found.items.len,
            .row_height = 34,
            .selected = self.selected,
            .row = row,
            .style = look.p(1.5),
        });
    }

    fn row(self: *const Project, ui: *UI, index: usize) UI.Node {
        const file = self.files.items[self.found.items[index]];
        var buffer: [64]u8 = undefined;
        return ui.button(.{
            .key = .{ .file = file.id },
            .label = file.path(&buffer),
            .variant = .ghost,
            .size = .sm,
            .selected = index == self.selected,
            .tab_stop = false,
            .onClick = ui.bind(select, index),
            .style = s.wFull().h(8).justify(.start).text(.sm)
                .selected(s.bg(z.ThemeColor.primary.alpha(0.16))),
        });
    }

    fn details(self: *const Project, ui: *UI) UI.Node {
        var column = ui.beginCol(.{
            .style = s.w(70).p(4.5).gap(2.5).rigid().rounded(.lg)
                .border(.border).bg(.surface).text(.sm),
        });
        column.append(ui.text(.{
            .value = ui.fmt("{d} of {d} files", .{
                self.found.items.len, self.files.items.len,
            }),
            .heading = 1,
            .style = s.text(.lg).font(.semibold),
        }));
        var buffer: [64]u8 = undefined;
        if (self.current()) |file| {
            column.append(ui.text(.{
                .value = file.path(&buffer),
                .style = s.fg(.primary),
            }));
            column.append(ui.text(.{
                .value = ui.fmt("{d} lines", .{file.lines}),
                .style = s.fg(.muted),
            }));
        }
        column.append(ui.divider(.horizontal));
        column.append(ui.text(.{
            .value = "Opened last",
            .style = s.fg(.muted),
        }));
        const last = if (self.opened) |file| file.path(&buffer) else "Nothing yet";
        column.append(ui.text(.{ .value = last }));
        return column.end();
    }

    fn commands(self: *const Project, ui: *UI) UI.Node {
        const some = self.current() != null;
        return ui.commandPalette(.{ .commands = &.{
            .{ .name = "Open", .shortcut = "Ctrl+O", .enabled = some, .onRun = open },
            .{ .name = "Go to the first", .enabled = some, .onRun = first },
            .{ .name = "Add a file", .shortcut = "Ctrl+N", .onRun = UI.attempt(add) },
            .{ .name = "Delete", .enabled = some, .onRun = delete },
            .{ .name = "Turn the list around", .onRun = turnAround },
        } });
    }

    // ---- what can happen ----

    fn search(self: *Project, query: []const u8) void {
        self.query.set(query);
        self.filter();
        self.selected = 0;
    }

    /// `add` made room for all files.
    fn filter(self: *Project) void {
        self.found.clearRetainingCapacity();
        for (self.files.items, 0..) |file, i| {
            var buffer: [64]u8 = undefined;
            const path = file.path(&buffer);
            if (std.ascii.findIgnoreCase(path, self.query.text()) == null) continue;
            self.found.appendAssumeCapacity(@intCast(i));
        }
        self.selected = @min(self.selected, self.found.items.len -| 1);
    }

    fn add(self: *Project) !void {
        try self.found.ensureTotalCapacity(self.gpa, self.files.items.len + 1);
        try self.files.append(self.gpa, .make(self.next_id));
        self.next_id += 1;
        self.filter();
    }

    fn delete(self: *Project) void {
        if (self.current() == null) return;
        _ = self.files.orderedRemove(self.found.items[self.selected]);
        self.filter();
    }

    fn turnAround(self: *Project) void {
        std.mem.reverse(File, self.files.items);
        self.filter();
    }

    fn select(self: *Project, index: usize) void {
        self.selected = index;
    }

    fn first(self: *Project) void {
        self.selected = 0;
    }

    fn previous(self: *Project) void {
        self.selected -|= 1;
    }

    fn next(self: *Project) void {
        self.selected = @min(self.selected + 1, self.found.items.len -| 1);
    }

    fn open(self: *Project) void {
        self.opened = self.current() orelse return;
    }
};
