//! A document editor (`zig build run-document`): menus and a command palette,
//! find with next and previous, an outline beside the text, and a status bar.
//! Without `--file=PATH` it makes up a document of 10,000 lines in several
//! scripts, or `--lines=N` of them.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

const Document = @import("document.zig").Document;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{
        .app_id = "zer0-document",
        .theme = &z.dark,
    });
    defer app.deinit();

    var editor: Editor = .{ .app = &app, .document = .init(init.gpa, init.io) };
    defer editor.document.deinit();
    try readArguments(&editor.document, init.minimal.args);
    _ = try app.open(&editor, .{ .title = "Document", .width = 1180, .height = 800 });
    try app.run();
}

fn readArguments(document: *Document, all: std.process.Args) !void {
    var lines: usize = 10_000;
    var args = all.iterate();
    _ = args.next();
    while (args.next()) |arg| {
        if (std.mem.cutPrefix(u8, arg, "--file=")) |path| return document.open(path);
        const count = std.mem.cutPrefix(u8, arg, "--lines=") orelse
            return error.UnknownOption;
        lines = try std.fmt.parseInt(usize, count, 10);
    }
    try document.makeUp(lines, 1);
}

pub const Editor = struct {
    pub const Key = union(enum) {
        text,
        find,
        outline,
        section: usize,
        status,
        lines,
        caret,
        state,
    };
    const UI = z.UI(Editor);

    app: *z.Application,
    window: ?*z.Window = null,
    document: Document,
    /// What to do once the user agrees to lose the changes.
    asking: ?enum { new, open } = null,
    caret: z.Caret = .{},
    query: z.TextBuffer(128) = .{},
    /// Where the match that is selected starts.
    match: ?usize = null,
    matches: usize = 0,
    wraps: bool = true,
    has_outline: bool = true,
    message: z.TextBuffer(256) = .{},

    pub fn onOpen(self: *Editor, window: *z.Window) void {
        self.window = window;
        window.focus(.text);
    }

    /// What a menu, the palette and a shortcut all do.
    const Deed = struct {
        name: []const u8,
        keys: []const u8 = "",
        run: UI.Click,
        in_text_fields: bool = false,

        fn item(deed: Deed) UI.MenuItem {
            return .{ .label = deed.name, .shortcut = deed.keys, .onClick = deed.run };
        }

        fn ticked(deed: Deed, on: bool) UI.MenuItem {
            var made = deed.item();
            made.checked = on;
            return made;
        }

        fn command(deed: Deed) UI.Command {
            return .{
                .name = deed.name,
                .shortcut = deed.keys,
                .in_text_fields = deed.in_text_fields,
                .onRun = deed.run,
            };
        }
    };

    const do = struct {
        const new: Deed = .{
            .name = "New document",
            .keys = "Ctrl+N",
            .run = UI.attempt(askNew),
        };
        const open: Deed = .{ .name = "Open", .keys = "Ctrl+O", .run = askOpen };
        const save: Deed = .{
            .name = "Save",
            .keys = "Ctrl+S",
            .run = UI.attempt(saveAgain),
        };
        const save_as: Deed = .{
            .name = "Save as",
            .keys = "Ctrl+Shift+S",
            .run = saveAs,
        };
        const select_all: Deed = .{
            .name = "Select all",
            .keys = "Ctrl+A",
            .run = selectAll,
        };
        const find: Deed = .{ .name = "Find", .keys = "Ctrl+F", .run = focusFind };
        const find_next: Deed = .{
            .name = "Find next",
            .keys = "F3",
            .run = findNext,
            .in_text_fields = true,
        };
        const find_previous: Deed = .{
            .name = "Find previous",
            .keys = "Shift+F3",
            .run = findPrevious,
            .in_text_fields = true,
        };
        const wrap: Deed = .{ .name = "Word wrap", .keys = "Alt+Z", .run = toggleWrap };
        const outline: Deed = .{
            .name = "Outline",
            .keys = "Ctrl+Shift+O",
            .run = toggleOutline,
        };
        const theme: Deed = .{
            .name = "Dark theme",
            .keys = "Ctrl+Shift+T",
            .run = toggleTheme,
        };
    };

    // ---- what it shows ----

    pub fn view(self: *const Editor, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill(), .children = &.{
            self.menus(ui),
            self.findRow(ui),
            if (self.has_outline) ui.split(.{
                .label = "Outline and document",
                .initial = 240,
                .min_first = 160,
                .min_second = 320,
                .first = self.outline(ui),
                .second = self.page(ui),
            }) else self.page(ui),
            self.status(ui),
            ui.commandPalette(.{ .commands = &.{
                do.new.command(),
                do.open.command(),
                do.save.command(),
                do.save_as.command(),
                do.select_all.command(),
                do.find.command(),
                do.find_next.command(),
                do.find_previous.command(),
                do.wrap.command(),
                do.outline.command(),
                do.theme.command(),
            } }),
            if (self.asking == null) .empty else ui.confirm(.{
                .title = "Discard the changes?",
                .text = "This document has changes that are not saved.",
                .action = "Discard",
                .danger = true,
                .onConfirm = UI.attempt(discard),
                .onCancel = keep,
            }),
        } });
    }

    fn menus(self: *const Editor, ui: *UI) UI.Node {
        return ui.menuBar(.{
            .style = s.px(2).py(1).rigid().bg(.surface),
            .menus = &.{
                .{ .label = "File", .items = &.{
                    do.new.item(),
                    do.open.item(),
                    .divider,
                    do.save.item(),
                    do.save_as.item(),
                } },
                .{ .label = "Edit", .items = &.{
                    .{ .label = "Undo", .shortcut = "Ctrl+Z", .onClick = undo },
                    .{ .label = "Redo", .shortcut = "Ctrl+Shift+Z", .onClick = redo },
                    .divider,
                    do.select_all.item(),
                    .divider,
                    do.find.item(),
                    do.find_next.item(),
                    do.find_previous.item(),
                } },
                .{ .label = "View", .items = &.{
                    do.wrap.ticked(self.wraps),
                    do.outline.ticked(self.has_outline),
                    do.theme.ticked(self.isDark()),
                } },
            },
        });
    }

    fn findRow(self: *const Editor, ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.px(3).py(1.5).gap(2).items(.center).rigid().bg(.surface),
            .children = &.{
                ui.search(.{
                    .key = .find,
                    .label = "Find",
                    .value = self.query.text(),
                    .placeholder = "Find",
                    .onChange = setQuery,
                    .onSubmit = findNext,
                }),
                ui.button(.{
                    .label = "Previous",
                    .variant = .secondary,
                    .onClick = findPrevious,
                }),
                ui.button(.{
                    .label = "Next",
                    .variant = .secondary,
                    .onClick = findNext,
                }),
                if (self.query.text().len == 0) .empty else ui.text(.{
                    .value = ui.fmt("{d} matches", .{self.matches}),
                    .style = s.text(.sm).fg(.muted),
                }),
            },
        });
    }

    fn outline(self: *const Editor, ui: *UI) UI.Node {
        var sections = ui.nodes();
        for (self.document.sections.items, 0..) |at, i| sections.append(ui.treeItem(.{
            .key = .{ .section = i },
            .label = self.document.titleAt(at),
            .onClick = ui.bind(goTo, at),
        }));
        return ui.scroll(.{
            .key = .outline,
            .style = s.fill().p(2).gap(0.5).bg(.surface),
            .children = &.{
                ui.text(.{
                    .value = "Outline",
                    .heading = 2,
                    .style = s.px(2).py(1).text(.sm).font(.semibold).fg(.muted),
                }),
                ui.tree(.{ .label = "Sections", .children = sections.all() }),
            },
        });
    }

    fn page(self: *const Editor, ui: *UI) UI.Node {
        return ui.textArea(.{
            .key = .text,
            .label = "Document",
            .value = self.document.text.items,
            .wrap = self.wraps,
            .onChange = UI.attempt(edit),
            .onCaret = moved,
            .style = s.grow().wFull().textPx(15).rounded(.none),
        });
    }

    fn status(self: *const Editor, ui: *UI) UI.Node {
        const caret = .{ self.caret.line, self.caret.column };
        return ui.row(.{
            .key = .status,
            .style = s.px(3).py(1.5).gap(4.5).items(.center).rigid().bg(.surface)
                .text(.sm).fg(.muted),
            .children = &.{
                ui.text(.{
                    .key = .lines,
                    .value = ui.fmt("Lines {d}", .{self.document.lines}),
                }),
                ui.text(.{
                    .value = ui.fmt("{d} bytes", .{self.document.text.items.len}),
                }),
                ui.text(.{ .key = .caret, .value = ui.fmt("Ln {d}, Col {d}", caret) }),
                ui.text(.{
                    .key = .state,
                    .value = if (self.document.is_saved) "Saved" else "Modified",
                }),
                ui.text(.{
                    .value = self.message.text(),
                    .style = s.grow().truncate(),
                }),
            },
        });
    }

    // ---- files ----

    fn askNew(self: *Editor) !void {
        if (self.document.is_saved) return self.startNew();
        self.asking = .new;
    }

    fn askOpen(self: *Editor) void {
        if (self.document.is_saved) return self.chooseFile();
        self.asking = .open;
    }

    fn keep(self: *Editor) void {
        self.asking = null;
    }

    fn discard(self: *Editor) !void {
        const what = self.asking orelse return;
        self.asking = null;
        switch (what) {
            .new => try self.startNew(),
            .open => self.chooseFile(),
        }
    }

    fn startNew(self: *Editor) !void {
        try self.document.clear();
        self.show();
        self.message.set("A new document");
    }

    /// The text is another, which cannot be undone into the last.
    fn show(self: *Editor) void {
        self.match = null;
        self.window.?.loadText(.text, self.document.text.items);
    }

    const filters = [_]z.FileFilter{
        .{
            .name = "Text",
            .globs = &.{ "*.txt", "*.md" },
            .mimes = &.{"text/plain"},
        },
        .{ .name = "Everything", .globs = &.{"*"} },
    };

    fn chooseFile(self: *Editor) void {
        self.window.?.askForFile(self, .{
            .title = "Open document",
            .filters = &filters,
        }, opened);
    }

    fn opened(self: *Editor, result: z.FileResult) void {
        const path = self.pathIn(result) orelse return;
        self.document.open(path) catch {
            return self.say("{s} could not be opened as text", .{path});
        };
        self.show();
        self.say("Opened {s}", .{path});
    }

    fn saveAgain(self: *Editor) !void {
        const path = self.document.path orelse return self.saveAs();
        try self.document.save();
        self.say("Saved {s}", .{path});
    }

    fn saveAs(self: *Editor) void {
        self.window.?.askForFile(self, .{
            .kind = .save,
            .title = "Save document",
            .file_name = "untitled.txt",
            .accept_label = "_Save",
            .filters = &filters,
        }, UI.attempt(chosen));
    }

    fn chosen(self: *Editor, result: z.FileResult) !void {
        const path = self.pathIn(result) orelse return;
        try self.document.setPath(path);
        try self.saveAgain();
    }

    fn pathIn(self: *Editor, result: z.FileResult) ?[]const u8 {
        if (result.status == .failed) self.message.set("This desktop has no file dialog");
        if (result.status != .accepted or result.paths.len == 0) return null;
        return result.paths[0];
    }

    /// What a failed save ends up in.
    pub fn onError(self: *Editor, err: anyerror) void {
        self.window.?.toastWith(self, .{
            .title = "That did not work",
            .text = @errorName(err),
            .tone = .danger,
        });
    }

    fn say(self: *Editor, comptime words: []const u8, args: anytype) void {
        var buffer: [256]u8 = undefined;
        self.message.set(std.fmt.bufPrint(&buffer, words, args) catch "");
    }

    // ---- editing ----

    fn edit(self: *Editor, text: []const u8) !void {
        try self.document.set(text);
        self.match = null;
    }

    fn moved(self: *Editor, caret: z.Caret) void {
        self.caret = caret;
        // Find goes on from a match only while it is selected.
        const match = self.match orelse return;
        if (@min(caret.caret, caret.anchor) != match) self.match = null;
    }

    fn undo(self: *Editor) void {
        self.window.?.undoText(.text);
    }

    fn redo(self: *Editor) void {
        self.window.?.redoText(.text);
    }

    fn select(self: *Editor, start: usize, end: usize) void {
        self.window.?.selectText(.text, start, end);
        self.window.?.focus(.text);
    }

    fn selectAll(self: *Editor) void {
        self.select(0, self.document.text.items.len);
    }

    fn goTo(self: *Editor, at: usize) void {
        self.select(at, at);
    }

    // ---- finding ----

    fn focusFind(self: *Editor) void {
        self.window.?.focus(.find);
    }

    fn setQuery(self: *Editor, query: []const u8) void {
        self.query.set(query);
        self.match = null;
        self.matches = self.document.count(self.query.text(), null);
    }

    fn findNext(self: *Editor) void {
        const query = self.query.text();
        const caret = @max(self.caret.caret, self.caret.anchor);
        const from = if (self.match) |at| at + 1 else caret;
        self.found(self.document.findFrom(query, from));
    }

    fn findPrevious(self: *Editor) void {
        const query = self.query.text();
        const caret = @min(self.caret.caret, self.caret.anchor);
        const before = if (self.match) |at| at + query.len -| 1 else caret;
        self.found(self.document.findBefore(query, before));
    }

    fn found(self: *Editor, match: ?usize) void {
        const query = self.query.text();
        const at = match orelse return self.say("No match for \"{s}\"", .{query});
        self.match = at;
        self.select(at, at + query.len);
        self.say("Line {d}, match {d} of {d}", .{
            self.document.lineAt(at), self.document.count(query, at) + 1, self.matches,
        });
    }

    // ---- how it looks ----

    fn isDark(self: *const Editor) bool {
        return self.app.theme == &z.dark;
    }

    fn toggleTheme(self: *Editor) void {
        self.app.setTheme(if (self.isDark()) &z.light else &z.dark);
    }

    fn toggleWrap(self: *Editor) void {
        self.wraps = !self.wraps;
    }

    fn toggleOutline(self: *Editor) void {
        self.has_outline = !self.has_outline;
    }
};

test {
    _ = @import("tests.zig");
}
