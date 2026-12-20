//! A small monospaced scratchpad. Byte positions stay on grapheme boundaries.
const std = @import("std");
const z = @import("zer0");
const canvas = @import("canvas");
const Canvas = canvas.Canvas;
const file_name = "zer0-note.txt";
const top = 74;
const left = 74;
const line_height = 26;
const ink = 0x28332e;
const accent = 0x266554;
const paper = 0xf8f7f2;
const sample = "Field notes\n\nThe light changed just after five.\nAcross the water, the old ferry made a slow turn.\n\nStart typing here, or press Ctrl+A to replace this note.";

const Editor = struct {
    field: z.ui.TextField,
    first: usize = 0,
    horizontal: usize = 0,
    dragging: bool = false,
    saved: u64 = 0,
    failure: bool = false,
    owns_file: bool = false,
    paste_revision: u64 = 0,

    fn save(self: *Editor, io: std.Io) !void {
        var af = try std.Io.Dir.cwd().createFileAtomic(io, file_name, .{ .replace = self.owns_file });
        defer af.deinit(io);
        try af.file.writeStreamingAll(io, self.field.text());
        if (self.owns_file) try af.replace(io) else try af.link(io);
        self.owns_file = true;
        self.saved = self.field.revision;
        self.failure = false;
    }

    fn paste(raw: ?*anyopaque, bytes: []const u8) void {
        const self: *Editor = @ptrCast(@alignCast(raw.?));
        if (self.field.revision != self.paste_revision or !std.unicode.utf8ValidateSlice(bytes)) return;
        self.field.insert(bytes) catch {
            self.failure = true;
        };
    }

    fn row(self: *Editor) usize {
        return std.mem.countScalar(u8, self.field.text()[0..self.field.caret], '\n');
    }

    fn start(self: *Editor, n: usize) usize {
        const t = self.field.text();
        var pos: usize = 0;
        for (0..n) |_| pos = (std.mem.findScalarPos(u8, t, pos, '\n') orelse return t.len) + 1;
        return pos;
    }

    fn end(self: *Editor, pos: usize) usize {
        const t = self.field.text();
        return std.mem.findScalarPos(u8, t, pos, '\n') orelse t.len;
    }

    fn column(self: *Editor) usize {
        return (z.Text.init(self.field.text()[self.start(self.row())..self.field.caret]) catch unreachable).count();
    }

    fn at(self: *Editor, n: usize, col: usize) usize {
        const pos = self.start(n);
        const limit = self.end(pos);
        const line = z.Text.init(self.field.text()[pos..limit]) catch unreachable;
        return pos + line.byteAtColumn(col);
    }

    fn moveTo(self: *Editor, pos: usize, extend: bool) void {
        self.field.caret = pos;
        if (!extend) self.field.anchor = pos;
    }

    fn visible(c: *Canvas) usize {
        return @intFromFloat(@max(1, @floor((c.height - top - 36) / line_height)));
    }

    fn cols(c: *Canvas) !usize {
        return @intFromFloat(@max(1, @floor((c.width - left - 18) / try c.measure(16, "M"))));
    }

    fn point(self: *Editor, c: *Canvas, extend: bool) !void {
        const n: usize = @intFromFloat(@max(0, @floor((c.my - top) / line_height)));
        const col: usize = @intFromFloat(@max(0, @round((c.mx - left) / try c.measure(16, "M"))));
        self.moveTo(self.at(self.first + n, self.horizontal + col), extend);
    }

    pub fn event(self: *Editor, c: *Canvas, e: canvas.Event) !void {
        const f = &self.field;
        switch (e) {
            .down => {
                if (c.hit(c.width - 122, 12, 96, 32)) {
                    self.save(c.io) catch {
                        self.failure = true;
                    };
                    return;
                }
                if (c.my >= top and c.my < c.height - 32) {
                    self.dragging = true;
                    try self.point(c, c.shift);
                }
            },
            .move => if (self.dragging) {
                try self.point(c, true);
            } else return,
            .up, .leave, .blur => {
                self.dragging = false;
                return;
            },
            .wheel => |dy| {
                const last = std.mem.countScalar(u8, f.text(), '\n') + 1 -| visible(c);
                self.first = if (dy > 0) @min(last, self.first + 3) else self.first -| 3;
                return;
            },
            .character => |ch| {
                var buf: [4]u8 = undefined;
                const len = try std.unicode.utf8Encode(ch, &buf);
                try f.insert(buf[0..len]);
            },
            .key => |k| if (c.ctrl) {
                switch (k) {
                    .a => f.selectAll(),
                    .c, .x => if (f.hasSelection()) {
                        c.window.setClipboardText(f.selectedText());
                        if (k == .x) try f.deleteSelection();
                    },
                    .v => {
                        self.paste_revision = f.revision;
                        c.window.getClipboardText(.{ .function = paste, .data = self });
                    },
                    .s => self.save(c.io) catch {
                        self.failure = true;
                    },
                    .z => _ = if (c.shift) try f.redo() else try f.undo(),
                    .y => _ = try f.redo(),
                    else => {},
                }
            } else switch (k) {
                .escape => c.close = true,
                .enter => try f.insert("\n"),
                .delete => _ = try f.deleteForward(),
                .backspace => _ = try f.backspace(),
                .left => f.moveLeft(c.shift),
                .right => f.moveRight(c.shift),
                .home => self.moveTo(self.start(self.row()), c.shift),
                .end => self.moveTo(self.end(f.caret), c.shift),
                .up => self.moveTo(self.at(self.row() -| 1, self.column()), c.shift),
                .down => self.moveTo(self.at(self.row() + 1, self.column()), c.shift),
                else => {},
            },
        }
        const row_idx = self.row();
        const col = self.column();
        self.first = @min(row_idx, @max(self.first, row_idx + 1 -| visible(c)));
        self.horizontal = @min(col, @max(self.horizontal, col + 1 -| try cols(c)));
    }
    pub fn draw(self: *Editor, c: *Canvas) !void {
        var buf: [96]u8 = undefined;
        const f = &self.field;
        const sel = f.selectionRange();
        try c.rect(0, 0, c.width, c.height, 0, paper);
        try c.rect(0, 0, c.width, 56, 0, 0xedece5);
        try c.dot(28, 28, 5, if (self.saved == f.revision) accent else 0xd69046);
        try c.text(46, 17, 16, ink, file_name);
        try c.rect(c.width - 122, 12, 96, 32, 7, accent);
        try c.text(c.width - 106, 19, 13, paper, "Save  ^S");
        const current = self.row();
        const start_col = self.horizontal;
        const ncols = try cols(c);
        const total = std.mem.countScalar(u8, f.text(), '\n') + 1;
        for (self.first..@min(total, self.first + visible(c))) |i| {
            const y: f32 = top + @as(f32, @floatFromInt(i - self.first)) * line_height;
            const a = self.at(i, start_col);
            const b = self.at(i, start_col + ncols);
            if (i == current) try c.rect(12, y - 2, c.width - 24, 26, 4, 0xebece4);
            try c.text(25, y + 2, 13, if (i == current) accent else 0x989b94, try std.fmt.bufPrint(&buf, "{d: >3}", .{i + 1}));
            if (sel.start < b and sel.end > a) {
                const sx = try c.measure(16, f.text()[a..@max(a, sel.start)]);
                const ex = try c.measure(16, f.text()[a..@min(b, sel.end)]);
                try c.rect(left + sx, y, ex - sx, 22, 1, 0xb9dbce);
            }
            try c.text(left, y, 16, ink, f.text()[a..b]);
            if (i == current and f.caret >= a and f.caret <= b) {
                const cx = try c.measure(16, f.text()[a..f.caret]);
                try c.rect(left + cx, y, 1.8, 22, 0, accent);
            }
        }
        try c.rect(0, c.height - 32, c.width, 32, 0, 0xe3e7de);
        try c.text(23, c.height - 25, 13, accent, if (self.failure) "Operation failed" else if (self.saved == f.revision) "Saved" else "Unsaved edits");
        if (c.width > 400) try c.text(c.width - 215, c.height - 25, 13, ink, try std.fmt.bufPrint(&buf, "Ln {d}   Col {d}    UTF-8", .{ current + 1, self.column() + 1 }));
    }
};
pub fn main(init: std.process.Init) !void {
    var editor: Editor = .{ .field = z.ui.TextField.init(init.gpa) };
    defer editor.field.deinit();
    editor.field.max_bytes = 65536;
    const bytes = std.Io.Dir.cwd().readFileAlloc(init.io, file_name, init.gpa, .limited(65536)) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    defer if (bytes) |b| init.gpa.free(b);
    _ = try z.Text.init(bytes orelse sample);
    try editor.field.setText(bytes orelse sample);
    editor.owns_file = bytes != null;
    if (editor.owns_file) editor.saved = editor.field.revision;
    editor.field.moveHome(false);
    try canvas.run(init, &editor, .{ .title = "Field notes", .width = 800, .height = 500, .typing = true, .mono = true });
}
