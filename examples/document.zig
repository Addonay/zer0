//! A document editor (`zig build examples`, then `zig-out/bin/zer0-document`):
//! a text area over a generated document of mixed scripts, with a menu bar and
//! a command palette, find with next and previous, an outline of the sections
//! in a split pane, word wrap, a light and a dark theme, and a status bar. It
//! is also a benchmark workload (PLAN part F).
//!
//! The document is generated from a seed, so every run has the same text:
//! English, Hebrew and Arabic lines, combining marks, tabs, and some very
//! long paragraphs. Flags: `--smoke` draws three frames and exits,
//! `--lines=N` (default 10000), `--seed=N`, `--file=PATH` opens a file
//! instead, `--light`, `--size=WxH`, `--trace`.
//!
//! What the library does not report to the app: the caret and selection of a
//! text area. The status bar therefore shows a dash for line and column. Find
//! and the outline select text with `zer0.Ui.selectText`, and the matching
//! tests read the caret from the harness.
const std = @import("std");
const zer0 = @import("zer0");

pub const default_lines = 10_000;
pub const default_seed: u64 = 0x2D0C_5EED;
const max_find = 128;

pub const Options = struct {
    io: std.Io,
    lines: usize = default_lines,
    seed: u64 = default_seed,
    /// Open this file instead of generating a document.
    file: ?[]const u8 = null,
    dark: bool = true,
};

// ---- the generated document ----------------------------------------------

const english = [_][]const u8{ "the", "light", "river", "paper", "window", "quiet", "margin", "design", "layout", "text", "editor", "caret", "line", "column", "word", "measure", "bright", "garden", "signal", "harbour", "ferry", "lantern", "notebook", "sentence", "paragraph", "system", "screen", "memory", "frame", "pixel", "table", "list", "menu", "open", "save", "find", "replace", "scroll", "select" };
const hebrew = [_][]const u8{ "שלום", "עולם", "מסמך", "שורה", "טקסט", "עורך", "קובץ", "חיפוש", "הדפסה", "זמן", "אור", "מים", "ספר", "דף" };
const arabic = [_][]const u8{ "مرحبا", "العالم", "مستند", "سطر", "نص", "محرر", "ملف", "بحث", "طباعة", "وقت", "ضوء", "ماء", "كتاب", "صفحة" };
/// Letters with combining marks already in place, so a word is one grapheme.
const accented = [_][]const u8{ "cafe\u{301}", "nai\u{308}ve", "re\u{301}sume\u{301}", "a\u{30a}ngstro\u{308}m", "pin\u{303}ata", "o\u{302}tel", "e\u{301}clair" };

/// A small deterministic generator (splitmix64), so the seed alone decides the text.
const Rng = struct {
    state: u64,

    fn next(self: *Rng) u64 {
        self.state +%= 0x9E37_79B9_7F4A_7C15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xBF58_476D_1CE4_E5B9;
        z = (z ^ (z >> 27)) *% 0x94D0_49BB_1331_11EB;
        return z ^ (z >> 31);
    }

    fn below(self: *Rng, n: usize) usize {
        return @intCast(self.next() % n);
    }
};

fn sentence(gpa: std.mem.Allocator, out: *std.ArrayList(u8), rng: *Rng, words: []const []const u8, min: usize, max: usize) !void {
    const n = min + rng.below(max - min + 1);
    for (0..n) |w| {
        if (w > 0) try out.append(gpa, ' ');
        try out.appendSlice(gpa, words[rng.below(words.len)]);
        if (rng.below(12) == 0) try out.append(gpa, ',');
    }
    try out.append(gpa, '.');
}

fn line(gpa: std.mem.Allocator, out: *std.ArrayList(u8), rng: *Rng, index: usize) !void {
    if (index % 200 == 0) {
        var buf: [32]u8 = undefined;
        try out.appendSlice(gpa, std.fmt.bufPrint(&buf, "# Section {d}: ", .{index / 200 + 1}) catch unreachable);
        try sentence(gpa, out, rng, &english, 1, 3);
        return;
    }
    // A very long paragraph now and then.
    if (index % 997 == 500) {
        for (0..24) |s| {
            if (s > 0) try out.append(gpa, ' ');
            switch (rng.below(4)) {
                0 => try sentence(gpa, out, rng, &hebrew, 4, 9),
                1 => try sentence(gpa, out, rng, &arabic, 4, 9),
                2 => try sentence(gpa, out, rng, &accented, 4, 9),
                else => try sentence(gpa, out, rng, &english, 8, 16),
            }
        }
        return;
    }
    switch (rng.below(100)) {
        0...2 => {},
        3...54 => try sentence(gpa, out, rng, &english, 5, 12),
        55...64 => try sentence(gpa, out, rng, &hebrew, 4, 9),
        65...74 => try sentence(gpa, out, rng, &arabic, 4, 9),
        75...81 => {
            try sentence(gpa, out, rng, &english, 3, 6);
            try out.append(gpa, ' ');
            try sentence(gpa, out, rng, &hebrew, 2, 4);
            var buf: [16]u8 = undefined;
            try out.appendSlice(gpa, std.fmt.bufPrint(&buf, "\t{d}", .{rng.below(100000)}) catch unreachable);
        },
        82...89 => try sentence(gpa, out, rng, &accented, 4, 9),
        else => {
            try out.append(gpa, '\t');
            try sentence(gpa, out, rng, &english, 4, 10);
        },
    }
}

/// Exactly `lines` lines separated by `\n`, the same for the same seed.
pub fn generate(gpa: std.mem.Allocator, out: *std.ArrayList(u8), lines: usize, seed: u64) !void {
    var rng: Rng = .{ .state = seed };
    for (0..lines) |i| {
        if (i > 0) try out.append(gpa, '\n');
        try line(gpa, out, &rng, i);
    }
}

// ---- the app ---------------------------------------------------------------

const Heading = struct { offset: usize, len: usize };

pub const DocumentApp = struct {
    pub const Action = union(enum) {
        new_doc,
        open_file,
        opened: zer0.FileDialogResult,
        save,
        save_as,
        saved_as: zer0.FileDialogResult,
        select_all,
        find_focus,
        find_next,
        find_prev,
        query: []const u8,
        edited: []const u8,
        goto: usize,
        undo,
        redo,
        caret: zer0.TextCaret,
        /// Go on with what would lose unsaved changes, or do not.
        discard,
        keep,
        toggle_wrap,
        toggle_outline,
        toggle_theme,
    };

    allocator: std.mem.Allocator,
    io: std.Io,
    ui: ?zer0.Ui(Action) = null,
    /// What the text area shows, copied from its changes: the app's own copy,
    /// for saving, finding and the outline.
    text: std.ArrayList(u8) = .empty,
    /// The text area is new, so the next build gives it the text.
    fresh: bool = true,
    /// What to do once the user agrees to lose the changes.
    asking: ?enum { new_doc, open_file } = null,
    caret: zer0.TextCaret = .{ .caret = 0, .anchor = 0, .line = 1, .column = 1 },
    headings: std.ArrayList(Heading) = .empty,
    lines: usize = 1,
    path: [std.Io.Dir.max_path_bytes]u8 = undefined,
    path_len: usize = 0,
    dirty: bool = false,
    message: [256]u8 = undefined,
    message_len: usize = 0,
    find_buf: [max_find]u8 = undefined,
    find_len: usize = 0,
    /// Byte offset where the current match starts, if one is selected.
    match: ?usize = null,
    matches: usize = 0,
    wrap: bool = true,
    outline: bool = true,
    dark: bool,
    needs_view: bool = true,

    pub fn initWith(allocator: std.mem.Allocator, _: *zer0.Graph, options: Options) !DocumentApp {
        var self: DocumentApp = .{ .allocator = allocator, .io = options.io, .dark = options.dark };
        errdefer self.deinit();
        if (options.file) |p| {
            try self.readPath(p);
        } else {
            try generate(allocator, &self.text, options.lines, options.seed);
            try self.scan();
        }
        return self;
    }

    pub fn deinit(self: *DocumentApp) void {
        self.text.deinit(self.allocator);
        self.headings.deinit(self.allocator);
    }

    pub fn onStart(self: *DocumentApp, handle: zer0.Ui(Action)) !void {
        self.ui = handle;
        var buf: [96]u8 = undefined;
        self.say(std.fmt.bufPrint(&buf, "{d} lines, {d} bytes.", .{ self.lines, self.text.items.len }) catch "Ready.");
    }

    pub fn consumeNeedsRebuild(self: *DocumentApp) bool {
        defer self.needs_view = false;
        return self.needs_view;
    }

    fn say(self: *DocumentApp, text: []const u8) void {
        self.message_len = @min(text.len, self.message.len);
        @memcpy(self.message[0..self.message_len], text[0..self.message_len]);
    }

    fn sayFmt(self: *DocumentApp, comptime fmt: []const u8, args: anytype) void {
        var buf: [256]u8 = undefined;
        self.say(std.fmt.bufPrint(&buf, fmt, args) catch "Message too long.");
    }

    fn pathSlice(self: *const DocumentApp) []const u8 {
        return self.path[0..self.path_len];
    }

    fn query(self: *const DocumentApp) []const u8 {
        return self.find_buf[0..self.find_len];
    }

    /// Recount the lines and find the section headings in one pass.
    fn scan(self: *DocumentApp) !void {
        self.headings.clearRetainingCapacity();
        const t = self.text.items;
        var lines: usize = 1;
        var start: usize = 0;
        while (std.mem.findScalarPos(u8, t, start, '\n')) |end| {
            if (std.mem.startsWith(u8, t[start..end], "# ")) try self.headings.append(self.allocator, .{ .offset = start, .len = @min(end - start, 64) });
            lines += 1;
            start = end + 1;
        }
        if (std.mem.startsWith(u8, t[start..], "# ")) try self.headings.append(self.allocator, .{ .offset = start, .len = @min(t.len - start, 64) });
        self.lines = lines;
    }

    fn readPath(self: *DocumentApp, path: []const u8) !void {
        const bytes = try std.Io.Dir.cwd().readFileAlloc(self.io, path, self.allocator, .limited(256 << 20));
        defer self.allocator.free(bytes);
        if (!std.unicode.utf8ValidateSlice(bytes)) return error.NotUtf8;
        self.text.clearRetainingCapacity();
        try self.text.appendSlice(self.allocator, bytes);
        self.setPath(path);
        self.dirty = false;
        self.match = null;
        try self.scan();
    }

    /// `path` may be the one already set, when saving again.
    fn setPath(self: *DocumentApp, path: []const u8) void {
        self.path_len = @min(path.len, self.path.len);
        @memmove(self.path[0..self.path_len], path[0..self.path_len]);
    }

    fn newDocument(self: *DocumentApp) !void {
        self.text.clearRetainingCapacity();
        try self.scan();
        self.path_len = 0;
        self.dirty = false;
        self.match = null;
        self.say("New document.");
        if (self.ui) |ui| ui.loadText(.doc, "");
    }

    fn askForFile(self: *DocumentApp) void {
        if (self.ui) |ui| ui.showFileDialog(.{ .title = "Open document", .filters = fileFilters() }, .to(.opened));
    }

    /// Written beside the file and moved over it, so a failure half way
    /// leaves the old one whole.
    fn writeFile(self: *DocumentApp, path: []const u8) !void {
        const cwd = std.Io.Dir.cwd();
        const tmp = try std.fmt.allocPrint(self.allocator, "{s}.saving", .{path});
        defer self.allocator.free(tmp);
        errdefer cwd.deleteFile(self.io, tmp) catch {};
        try cwd.writeFile(self.io, .{ .sub_path = tmp, .data = self.text.items });
        try cwd.rename(tmp, cwd, path, self.io);
    }

    fn writeTo(self: *DocumentApp, path: []const u8) void {
        self.writeFile(path) catch {
            self.sayFmt("Could not save {s}.", .{path});
            if (self.ui) |ui| ui.toast(.{ .title = "Not saved", .body = path, .kind = .failure });
            return;
        };
        self.setPath(path);
        self.dirty = false;
        self.sayFmt("Saved {s}.", .{path});
        if (self.ui) |ui| ui.toast(.{ .title = "Saved", .body = path, .kind = .success, .duration_ms = 3000 });
    }

    fn select(self: *DocumentApp, at: usize, len: usize) void {
        self.match = at;
        if (self.ui) |ui| {
            ui.selectText(.doc, at, at + len);
            ui.focus(.doc);
        }
        var n: usize = 1;
        var pos: usize = 0;
        while (std.mem.findScalarPos(u8, self.text.items, pos, '\n')) |nl| : (pos = nl + 1) {
            if (nl >= at) break;
            n += 1;
        }
        self.sayFmt("Found on line {d}, {d} of {d} matches.", .{ n, self.countMatchesBefore(at) + 1, self.matches });
    }

    fn countMatchesBefore(self: *const DocumentApp, at: usize) usize {
        const q = self.query();
        var n: usize = 0;
        var pos: usize = 0;
        while (std.mem.findPos(u8, self.text.items, pos, q)) |m| {
            if (m >= at) break;
            n += 1;
            pos = m + 1;
        }
        return n;
    }

    fn findNext(self: *DocumentApp) void {
        const q = self.query();
        if (q.len == 0) return self.say("Type something to find.");
        const t = self.text.items;
        const from = if (self.match) |m| m + 1 else @max(self.caret.caret, self.caret.anchor);
        const at = (if (from < t.len) std.mem.findPos(u8, t, from, q) else null) orelse std.mem.find(u8, t, q) orelse
            return self.sayFmt("No match for \"{s}\".", .{q});
        self.select(at, q.len);
    }

    fn findPrev(self: *DocumentApp) void {
        const q = self.query();
        if (q.len == 0) return self.say("Type something to find.");
        const t = self.text.items;
        // A match that ends before this one's does, or before the caret.
        const end = @min(t.len, if (self.match) |m| m + q.len - 1 else @min(self.caret.caret, self.caret.anchor));
        const at = std.mem.findLast(u8, t[0..end], q) orelse std.mem.findLast(u8, t, q) orelse
            return self.sayFmt("No match for \"{s}\".", .{q});
        self.select(at, q.len);
    }

    fn countMatches(self: *DocumentApp) usize {
        const q = self.query();
        if (q.len == 0) return 0;
        var n: usize = 0;
        var pos: usize = 0;
        while (std.mem.findPos(u8, self.text.items, pos, q)) |m| {
            n += 1;
            pos = m + 1;
        }
        return n;
    }

    fn lineNumber(self: *const DocumentApp, offset: usize) usize {
        return std.mem.countScalar(u8, self.text.items[0..offset], '\n') + 1;
    }

    fn fileFilters() []const zer0.os.FileFilter {
        return &.{
            .{ .name = "Text", .globs = &.{ "*.txt", "*.md" }, .mimes = &.{"text/plain"} },
            .{ .name = "Everything", .globs = &.{"*"} },
        };
    }

    pub fn view(self: *DocumentApp, root: *zer0.View(Action)) !void {
        var themed = try root.theme(.themed, if (self.dark) zer0.dark_theme else zer0.light_theme);
        var page = try themed.column(.page, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .background = .theme(.background) });

        // Commands first: the menus and the palette refer to them by key.
        try page.command(.cmd_new, .{ .name = "New document", .shortcut = "Ctrl+N", .action = .new_doc });
        try page.command(.cmd_open, .{ .name = "Open…", .shortcut = "Ctrl+O", .action = .open_file });
        try page.command(.cmd_save, .{ .name = "Save", .shortcut = "Ctrl+S", .action = .save });
        try page.command(.cmd_save_as, .{ .name = "Save as…", .shortcut = "Ctrl+Shift+S", .action = .save_as });
        try page.command(.cmd_select_all, .{ .name = "Select all", .shortcut = "Ctrl+A", .action = .select_all });
        try page.command(.cmd_find, .{ .name = "Find", .shortcut = "Ctrl+F", .action = .find_focus });
        try page.command(.cmd_find_next, .{ .name = "Find next", .shortcut = "F3", .action = .find_next, .in_text_fields = true });
        try page.command(.cmd_find_prev, .{ .name = "Find previous", .shortcut = "Shift+F3", .action = .find_prev, .in_text_fields = true });
        try page.command(.cmd_wrap, .{ .name = "Word wrap", .shortcut = "Alt+Z", .action = .toggle_wrap });
        try page.command(.cmd_outline, .{ .name = "Outline", .shortcut = "Ctrl+Shift+O", .action = .toggle_outline });
        try page.command(.cmd_theme, .{ .name = "Light or dark theme", .shortcut = "Ctrl+Shift+T", .action = .toggle_theme });

        var bar = try page.menuBar(.menus, .{ .accessible_name = "Menus", .container = .{ .padding = .symmetric(8, 4), .background = .theme(.surface), .flex_shrink = 0 } });
        if (try bar.menu(.file_menu, .{ .label = "File" })) |m| {
            var menu = m;
            try menu.commandItem(.file_new, .cmd_new);
            try menu.commandItem(.file_open, .cmd_open);
            try menu.menuDivider(.line_a);
            try menu.commandItem(.file_save, .cmd_save);
            try menu.commandItem(.file_save_as, .cmd_save_as);
        }
        if (try bar.menu(.edit_menu, .{ .label = "Edit" })) |m| {
            var menu = m;
            try menu.menuItem(.edit_undo, .{ .label = "Undo", .shortcut = "Ctrl+Z", .activate = .undo });
            try menu.menuItem(.edit_redo, .{ .label = "Redo", .shortcut = "Ctrl+Shift+Z", .activate = .redo });
            try menu.menuDivider(.line_c);
            try menu.commandItem(.edit_select_all, .cmd_select_all);
            try menu.menuDivider(.line_b);
            try menu.commandItem(.edit_find, .cmd_find);
            try menu.commandItem(.edit_find_next, .cmd_find_next);
            try menu.commandItem(.edit_find_prev, .cmd_find_prev);
        }
        if (try bar.menu(.view_menu, .{ .label = "View" })) |m| {
            var menu = m;
            try menu.menuItem(.view_wrap, .{ .label = "Word wrap", .shortcut = "Alt+Z", .checked = self.wrap, .activate = .toggle_wrap });
            try menu.menuItem(.view_outline, .{ .label = "Outline", .shortcut = "Ctrl+Shift+O", .checked = self.outline, .activate = .toggle_outline });
            try menu.menuItem(.view_theme, .{ .label = "Dark theme", .shortcut = "Ctrl+Shift+T", .checked = self.dark, .activate = .toggle_theme });
        }

        // Find row.
        var find = try page.row(.find_row, .{ .gap = 8, .align_items = .center, .padding = .symmetric(12, 6), .background = .theme(.surface), .flex_shrink = 0 });
        try find.searchField(.find, .{ .placeholder = "Find", .value = self.query(), .accessible_name = "Find", .width = .{ .px = 260 }, .change = .to(.query), .submit = .find_next });
        try find.button(.find_prev_button, .{ .label = "Previous", .variant = .quiet, .activate = .find_prev });
        try find.button(.find_next_button, .{ .label = "Next", .variant = .quiet, .activate = .find_next });
        var count_buf: [48]u8 = undefined;
        try find.label(.matches, if (self.find_len == 0) "" else std.fmt.bufPrint(&count_buf, "{d} matches", .{self.matches}) catch "", .{ .color = .theme(.muted), .font_size = 13 });

        // Outline and editor, side by side.
        const editor_fn = struct {
            fn run(app: *DocumentApp, area: *zer0.View(Action)) !void {
                // The area keeps the text itself, so hand it over only when
                // the area is new.
                const initial = if (app.fresh) app.text.items else "";
                app.fresh = false;
                try area.textArea(.doc, .{
                    .accessible_name = "Document",
                    .initial_text = initial,
                    .wrap = app.wrap,
                    .rows = 30,
                    .font_size = 15,
                    .width = .{ .percent = 1 },
                    .flex_grow = 1,
                    .change = .to(.edited),
                    .caret = .to(.caret),
                });
            }
        };
        if (self.outline) {
            var panes = try page.split(.panes, .{ .axis = .horizontal, .initial = 240, .min_first = 160, .min_second = 320, .accessible_name = "Outline and document" });
            var side = try panes.first.scroll(.outline, .{ .flex_grow = 1, .padding = .all(8), .gap = 2, .background = .theme(.surface) });
            try side.heading(.outline_title, "Outline", .{ .font_size = 13, .weight = 600, .color = .theme(.muted) });
            var sections = try side.tree(.sections, .{ .accessible_name = "Sections" });
            for (self.headings.items, 0..) |h, i| {
                const name = std.mem.trimStart(u8, self.text.items[h.offset .. h.offset + h.len], "# ");
                _ = try sections.treeItem(@as(u32, @intCast(i)), .{ .label = name, .activate = .{ .goto = h.offset } });
            }
            try editor_fn.run(self, &panes.second);
        } else try editor_fn.run(self, &page);

        // Status bar.
        var status = try page.row(.status, .{ .gap = 18, .align_items = .center, .padding = .symmetric(12, 6), .background = .theme(.surface), .flex_shrink = 0 });
        var lines_buf: [48]u8 = undefined;
        try status.label(.lines, std.fmt.bufPrint(&lines_buf, "Lines {d}", .{self.lines}) catch "", .{ .font_size = 13 });
        var bytes_buf: [48]u8 = undefined;
        try status.label(.bytes, std.fmt.bufPrint(&bytes_buf, "{d} bytes", .{self.text.items.len}) catch "", .{ .font_size = 13 });
        var caret_buf: [48]u8 = undefined;
        try status.label(.caret, std.fmt.bufPrint(&caret_buf, "Ln {d}, Col {d}", .{ self.caret.line, self.caret.column }) catch "", .{ .font_size = 13, .color = .theme(.muted) });
        try status.label(.state, if (self.dirty) "Modified" else "Saved", .{ .font_size = 13, .color = .theme(.muted) });
        try status.label(.message, self.message[0..self.message_len], .{ .font_size = 13, .flex_grow = 1, .overflow = .ellipsis, .color = .theme(.muted) });

        try page.commandPalette(.palette, .{});
        if (self.asking != null) try page.confirm(.discard, .{
            .title = "Discard the changes?",
            .message = "This document has changes that are not saved.",
            .confirm_label = "Discard",
            .danger = true,
            .initial_focus = .cancel,
            .confirm = .discard,
            .cancel = .keep,
        });
    }

    pub fn onAction(self: *DocumentApp, action: Action) !void {
        self.needs_view = true;
        const ui = self.ui;
        switch (action) {
            .new_doc => if (self.dirty) {
                self.asking = .new_doc;
            } else try self.newDocument(),
            .open_file => if (self.dirty) {
                self.asking = .open_file;
            } else self.askForFile(),
            .discard => if (self.asking) |what| {
                self.asking = null;
                switch (what) {
                    .new_doc => try self.newDocument(),
                    .open_file => self.askForFile(),
                }
            },
            .keep => self.asking = null,
            .undo => if (ui) |h| h.undoText(.doc),
            .redo => if (ui) |h| h.redoText(.doc),
            .caret => |c| {
                self.caret = c;
                // Find goes on from a match only while it is still selected.
                if (self.match) |m| if (@min(c.caret, c.anchor) != m) {
                    self.match = null;
                };
            },
            .opened => |r| switch (r.status) {
                .accepted => if (r.paths.len > 0) {
                    const path = r.paths[0];
                    if (self.readPath(path)) {
                        if (ui) |h| h.loadText(.doc, self.text.items);
                        self.sayFmt("Opened {s}.", .{path});
                    } else |_| self.sayFmt("Could not open {s} as UTF-8 text.", .{path});
                },
                .cancelled => {},
                .failed => self.say("No file dialog on this desktop."),
            },
            .save => if (self.path_len > 0) {
                const path = self.path[0..self.path_len];
                self.writeTo(path);
            } else if (ui) |h| h.showFileDialog(.{ .kind = .save, .title = "Save document", .file_name = "untitled.txt", .accept_label = "_Save", .filters = fileFilters() }, .to(.saved_as)),
            .save_as => if (ui) |h| h.showFileDialog(.{ .kind = .save, .title = "Save document as", .file_name = "untitled.txt", .accept_label = "_Save", .filters = fileFilters() }, .to(.saved_as)),
            .saved_as => |r| switch (r.status) {
                .accepted => if (r.paths.len > 0) self.writeTo(r.paths[0]),
                .cancelled => {},
                .failed => self.say("No file dialog on this desktop."),
            },
            .select_all => if (ui) |h| {
                h.selectText(.doc, 0, self.text.items.len);
                h.focus(.doc);
            },
            .find_focus => if (ui) |h| h.focus(.find),
            .find_next => self.findNext(),
            .find_prev => self.findPrev(),
            .query => |t| {
                self.find_len = @min(t.len, self.find_buf.len);
                @memcpy(self.find_buf[0..self.find_len], t[0..self.find_len]);
                self.match = null;
                self.matches = self.countMatches();
            },
            .edited => |t| {
                self.text.clearRetainingCapacity();
                try self.text.appendSlice(self.allocator, t);
                try self.scan();
                self.dirty = true;
                self.match = null;
            },
            .goto => |offset| if (ui) |h| {
                h.selectText(.doc, offset, offset);
                h.focus(.doc);
            },
            .toggle_wrap => self.wrap = !self.wrap,
            .toggle_outline => {
                // The area moves to another parent, which makes a new one.
                self.outline = !self.outline;
                self.fresh = true;
            },
            .toggle_theme => self.dark = !self.dark,
        }
    }
};

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    var trace = false;
    var options: Options = .{ .io = init.io };
    var width: u16 = 1180;
    var height: u16 = 800;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) {
            smoke = true;
        } else if (std.mem.eql(u8, arg, "--trace")) {
            trace = true;
        } else if (std.mem.eql(u8, arg, "--light")) {
            options.dark = false;
        } else if (std.mem.startsWith(u8, arg, "--lines=")) {
            options.lines = try std.fmt.parseInt(usize, arg["--lines=".len..], 10);
        } else if (std.mem.startsWith(u8, arg, "--seed=")) {
            options.seed = try std.fmt.parseInt(u64, arg["--seed=".len..], 10);
        } else if (std.mem.startsWith(u8, arg, "--file=")) {
            options.file = arg["--file=".len..];
        } else if (std.mem.startsWith(u8, arg, "--size=")) {
            var it = std.mem.splitScalar(u8, arg["--size=".len..], 'x');
            width = try std.fmt.parseInt(u16, it.next() orelse "", 10);
            height = try std.fmt.parseInt(u16, it.next() orelse return error.UnknownOption, 10);
        } else return error.UnknownOption;
    }
    try zer0.runWith(DocumentApp, init.gpa, init.io, options, .{
        .title = "zer0  /  Document",
        .app_id = "zer0-document",
        .width = width,
        .height = height,
        .frame_limit = if (smoke) 3 else null,
        .trace = trace,
    });
}

// ---- tests -----------------------------------------------------------------

const Harness = zer0.testing.Harness(DocumentApp);

fn countOf(text: []const u8, needle: u8) usize {
    return std.mem.countScalar(u8, text, needle);
}

fn textNow(h: *Harness) ![]const u8 {
    return (try h.rt.fieldTextOf(.doc)) orelse "";
}

test "generation is deterministic, exact in line count, and has every kind of line" {
    const gpa = std.testing.allocator;
    var a: std.ArrayList(u8) = .empty;
    defer a.deinit(gpa);
    var b: std.ArrayList(u8) = .empty;
    defer b.deinit(gpa);
    var c: std.ArrayList(u8) = .empty;
    defer c.deinit(gpa);
    try generate(gpa, &a, 2000, 7);
    try generate(gpa, &b, 2000, 7);
    try generate(gpa, &c, 2000, 8);
    try std.testing.expectEqualSlices(u8, a.items, b.items);
    try std.testing.expect(!std.mem.eql(u8, a.items, c.items));
    try std.testing.expectEqual(1999, countOf(a.items, '\n'));
    try std.testing.expect(std.mem.find(u8, a.items, "\t") != null);
    try std.testing.expect(std.mem.find(u8, a.items, "שלום") != null);
    try std.testing.expect(std.mem.find(u8, a.items, "مرحبا") != null);
    try std.testing.expect(std.mem.find(u8, a.items, "\u{301}") != null);
    try std.testing.expect(std.mem.find(u8, a.items, "# Section 1: ") != null);
    try std.testing.expect(std.mem.find(u8, a.items, "\n\n") != null);
    try std.testing.expect(std.unicode.utf8ValidateSlice(a.items));
    // A very long line, the kind the layout has to wrap.
    var longest: usize = 0;
    var it = std.mem.splitScalar(u8, a.items, '\n');
    while (it.next()) |l| longest = @max(longest, l.len);
    try std.testing.expect(longest > 1000);
}

test "the document app opens with the generated lines and the status bar says so" {
    var h = try Harness.initWith(std.testing.allocator, std.testing.io, .init(1100, 800), Options{ .io = std.testing.io, .lines = 300, .seed = 3 });
    defer h.deinit();
    try std.testing.expectEqual(300, h.app().lines);
    try std.testing.expectEqualStrings("Lines 300", try h.textOf(.lines));
    try std.testing.expectEqualStrings("Saved", try h.textOf(.state));
    try std.testing.expectEqualStrings(h.app().text.items, try textNow(&h));
    // At its beginning, with the status bar in the window.
    try std.testing.expectEqualStrings("Ln 1, Col 1", try h.textOf(.caret));
    const status = try h.rectOf(.status);
    try std.testing.expect(status.origin.y + status.size.height <= 800);
    const editor = h.rt.fields.get(try h.find(.doc)).?;
    try std.testing.expectEqual(0, editor.scroll_y);
}

fn expectInserted(before: []const u8, after: []const u8, at: usize, ins: []const u8) !void {
    try std.testing.expectEqual(before.len + ins.len, after.len);
    try std.testing.expectEqualStrings(before[0..at], after[0..at]);
    try std.testing.expectEqualStrings(ins, after[at .. at + ins.len]);
    try std.testing.expectEqualStrings(before[at..], after[at + ins.len ..]);
}

test "typing at the start, in the middle and at the end" {
    var h = try Harness.initWith(std.testing.allocator, std.testing.io, .init(1100, 800), Options{ .io = std.testing.io, .lines = 120, .seed = 11 });
    defer h.deinit();
    h.handle().focus(.doc);
    try h.frame();
    try std.testing.expect(h.rt.isInputFocused());

    // Start.
    try h.key(.home, .{ .ctrl = true });
    var before = try std.testing.allocator.dupe(u8, try textNow(&h));
    defer std.testing.allocator.free(before);
    try h.typeText("Start ");
    try expectInserted(before, try textNow(&h), 0, "Start ");

    // Middle: the caret goes to the middle of line 60 by the app's own selection.
    const t = try textNow(&h);
    const mid = std.mem.findScalarPos(u8, t, std.mem.findScalarPos(u8, t, 0, '\n').? + 1, '\n').? + 1;
    allocCopy(&before, t);
    h.handle().selectText(.doc, mid, mid);
    try h.frame();
    try h.typeText("Mid ");
    try expectInserted(before, try textNow(&h), mid, "Mid ");

    // End.
    try h.key(.end, .{ .ctrl = true });
    allocCopy(&before, try textNow(&h));
    try h.typeText("End");
    try expectInserted(before, try textNow(&h), before.len, "End");
    try std.testing.expect(h.app().dirty);
    try std.testing.expectEqualStrings("Modified", try h.textOf(.state));
}

test "Backspace at the start of a paragraph joins it to the one before" {
    var h = try Harness.initWith(std.testing.allocator, std.testing.io, .init(1100, 800), Options{ .io = std.testing.io, .lines = 40, .seed = 5 });
    defer h.deinit();
    h.handle().focus(.doc);
    try h.frame();
    const t = try textNow(&h);
    // The start of line 5 (index 4), so the newline before it is removed.
    var at: usize = 0;
    for (0..4) |_| at = std.mem.findScalarPos(u8, t, at, '\n').? + 1;
    const before = try std.testing.allocator.dupe(u8, t);
    defer std.testing.allocator.free(before);
    const lines_before = h.app().lines;
    h.handle().selectText(.doc, at, at);
    try h.frame();
    try h.key(.backspace, .{});
    const after = try textNow(&h);
    try std.testing.expectEqualStrings(before[0 .. at - 1], after[0 .. at - 1]);
    try std.testing.expectEqualStrings(before[at..], after[at - 1 ..]);
    try std.testing.expectEqual(before.len - 1, after.len);
    try std.testing.expectEqual(lines_before - 1, h.app().lines);
    try std.testing.expectEqual(lines_before - 1, countOf(after, '\n') + 1);
    try std.testing.expectEqualStrings("Lines 39", try h.textOf(.lines));
}

test "undo takes back a typed run, and redo puts it back" {
    var h = try Harness.initWith(std.testing.allocator, std.testing.io, .init(1100, 800), Options{ .io = std.testing.io, .lines = 30, .seed = 9 });
    defer h.deinit();
    h.handle().focus(.doc);
    try h.frame();
    const original = try std.testing.allocator.dupe(u8, try textNow(&h));
    defer std.testing.allocator.free(original);
    try h.key(.end, .{ .ctrl = true });
    try h.typeText(" added words");
    const edited = try std.testing.allocator.dupe(u8, try textNow(&h));
    defer std.testing.allocator.free(edited);
    try std.testing.expect(!std.mem.eql(u8, original, edited));
    // Undo steps back by word, so keep undoing until the first text is back.
    var steps: usize = 0;
    while (steps < 20 and !std.mem.eql(u8, original, try textNow(&h))) : (steps += 1) {
        try h.key(.key_z, .{ .ctrl = true });
    }
    try std.testing.expectEqualStrings(original, try textNow(&h));
    try std.testing.expectEqualStrings(original, h.app().text.items);
    try h.key(.key_z, .{ .ctrl = true, .shift = true });
    try std.testing.expect(!std.mem.eql(u8, original, try textNow(&h)));
}

test "find next and previous move the selection to each match, and wrap" {
    var h = try Harness.initWith(std.testing.allocator, std.testing.io, .init(1100, 800), Options{ .io = std.testing.io, .lines = 80, .seed = 21 });
    defer h.deinit();
    h.handle().focus(.doc);
    try h.frame();
    // Put one unique word at the end, then at a second place near the start.
    try h.key(.end, .{ .ctrl = true });
    try h.typeText("\nzqneedle one");
    try h.key(.home, .{ .ctrl = true });
    try h.typeText("zqneedle two ");
    try h.frame();
    // Finding starts at the caret.
    try h.key(.home, .{ .ctrl = true });

    h.handle().focus(.find);
    try h.frame();
    try h.typeText("zqneedle");
    try h.frame();
    try std.testing.expectEqual(2, h.app().matches);

    try h.key(.f3, .{});
    const e = h.rt.fields.get(try h.find(.doc)).?;
    const first = e.field.anchor;
    try std.testing.expectEqualStrings("zqneedle", h.app().text.items[first .. first + 8]);
    try std.testing.expectEqual(first + 8, e.field.caret);
    try std.testing.expectEqual(0, first);

    try h.key(.f3, .{});
    const second = e.field.anchor;
    try std.testing.expect(second > first);
    try std.testing.expectEqualStrings("zqneedle", h.app().text.items[second .. second + 8]);

    // Past the last match, it wraps to the first again.
    try h.key(.f3, .{});
    try std.testing.expectEqual(first, e.field.anchor);

    // Previous goes back the other way.
    try h.key(.f3, .{ .shift = true });
    try std.testing.expectEqual(second, e.field.anchor);
}

test "the outline pane goes to a section and the menus and palette are there" {
    var h = try Harness.initWith(std.testing.allocator, std.testing.io, .init(1100, 800), Options{ .io = std.testing.io, .lines = 450, .seed = 2 });
    defer h.deinit();
    try std.testing.expect(h.app().headings.items.len >= 3);
    const second = h.app().headings.items[1];
    h.handle().send(.{ .goto = second.offset });
    try h.frame();
    try h.frame();
    const e = h.rt.fields.get(try h.find(.doc)).?;
    try std.testing.expectEqual(second.offset, e.field.caret);
    try std.testing.expect(h.rt.isInputFocused());
    try h.expectShown(.menus);
}

test "light and dark theme, and word wrap, are toggled by their commands" {
    var h = try Harness.initWith(std.testing.allocator, std.testing.io, .init(1100, 800), Options{ .io = std.testing.io, .lines = 20, .seed = 4 });
    defer h.deinit();
    try std.testing.expect(h.app().dark);
    try std.testing.expect(h.app().wrap);
    h.handle().focus(.doc);
    try h.frame();
    try h.key(.key_t, .{ .ctrl = true, .shift = true });
    try std.testing.expect(!h.app().dark);
    try h.key(.key_z, .{ .alt = true });
    try std.testing.expect(!h.app().wrap);
}

test "saving without a file goes through the save dialog, and the document shows as saved" {
    var h = try Harness.initWith(std.testing.allocator, std.testing.io, .init(1100, 800), Options{ .io = std.testing.io, .lines = 10, .seed = 6 });
    defer h.deinit();
    h.handle().focus(.doc);
    try h.frame();
    try h.typeText("x");
    try std.testing.expectEqualStrings("Modified", try h.textOf(.state));
    try std.testing.expectEqual(0, h.app().path_len);
}

/// Copy `src` into `dst`, freeing what was there. Test helper for the offsets.
fn allocCopy(dst: *[]u8, src: []const u8) void {
    std.testing.allocator.free(dst.*);
    dst.* = std.testing.allocator.dupe(u8, src) catch unreachable;
}

test "the text survives hiding the outline, and the status bar follows the caret" {
    var h = try Harness.initWith(std.testing.allocator, std.testing.io, .init(1100, 800), Options{ .io = std.testing.io, .lines = 30, .seed = 6 });
    defer h.deinit();
    const before = try std.testing.allocator.dupe(u8, try textNow(&h));
    defer std.testing.allocator.free(before);
    h.handle().send(.toggle_outline);
    try h.frame();
    try h.frame();
    try std.testing.expectEqualStrings(before, try textNow(&h));
    h.handle().focus(.doc);
    try h.frame();
    try h.key(.home, .{ .ctrl = true });
    try h.typeText("ab");
    try h.key(.enter, .{});
    try h.typeText("e\u{301}x");
    try h.frame();
    try h.frame();
    try std.testing.expectEqualStrings("Ln 2, Col 3", try h.textOf(.caret));
}

test "the Edit menu undoes, and an opened document cannot be undone into the last" {
    var h = try Harness.initWith(std.testing.allocator, std.testing.io, .init(1100, 800), Options{ .io = std.testing.io, .lines = 10, .seed = 6 });
    defer h.deinit();
    h.handle().focus(.doc);
    try h.frame();
    const before = try std.testing.allocator.dupe(u8, try textNow(&h));
    defer std.testing.allocator.free(before);
    try h.typeText("word");
    h.handle().send(.undo);
    try h.frame();
    try h.frame();
    try std.testing.expectEqualStrings(before, h.app().text.items);
    h.handle().send(.redo);
    try h.frame();
    try h.frame();
    try std.testing.expect(!std.mem.eql(u8, before, h.app().text.items));
    // Unsaved, so it asks first.
    h.handle().send(.new_doc);
    try h.frame();
    try h.frame();
    try std.testing.expect(h.app().text.items.len > 0);
    h.handle().send(.discard);
    try h.frame();
    try h.frame();
    try std.testing.expectEqualStrings("", try textNow(&h));
    h.handle().undoText(.doc);
    try h.frame();
    try std.testing.expectEqualStrings("", try textNow(&h));
}

test "saving again to the same file" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const path = try std.fmt.bufPrint(&buf, ".zig-cache/tmp/{s}/note.txt", .{tmp.sub_path});
    var h = try Harness.initWith(std.testing.allocator, io, .init(1100, 800), Options{ .io = io, .lines = 5, .seed = 6 });
    defer h.deinit();
    h.app().writeTo(path);
    h.handle().focus(.doc);
    try h.frame();
    try h.typeText("more");
    h.handle().send(.save);
    try h.frame();
    try h.frame();
    try std.testing.expect(!h.app().dirty);
    try std.testing.expectEqualStrings(path, h.app().pathSlice());
    const saved = try tmp.dir.readFileAlloc(io, "note.txt", std.testing.allocator, .limited(1 << 20));
    defer std.testing.allocator.free(saved);
    try std.testing.expectEqualStrings(h.app().text.items, saved);
}

test "a long outline scrolls, and the status bar stays in the window" {
    var h = try Harness.initWith(std.testing.allocator, std.testing.io, .init(1180, 800), Options{ .io = std.testing.io, .lines = 6000, .seed = 1 });
    defer h.deinit();
    const status = try h.rectOf(.status);
    try std.testing.expect(status.origin.y + status.size.height <= 800);
    const first = try h.rectOf(.{ .sections, 0 });
    const side = try h.rectOf(.outline);
    try std.testing.expect(first.origin.x + first.size.width <= side.origin.x + side.size.width);
    const name = try h.rectOf(.{ .sections, 0, .text });
    try std.testing.expect(name.origin.x + name.size.width <= side.origin.x + side.size.width);
}
