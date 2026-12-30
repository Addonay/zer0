//! Headless editable text field state machine (spec/49-text-engine.md):
//! UTF-8 safe byte caret, selection anchor/head, separate IME preedit buffer
//! (never corrupting committed text on cancel!), coalesced undo/redo snapshots,
//! copy/cut/paste, word navigation, Shift-extend, max-length limit, and
//! password masking.
const std = @import("std");
const cozmic = @import("cozmic");
const core = @import("../core/root.zig");

const Snapshot = struct {
    bytes: []u8,
    caret: usize,
    anchor: usize,
};

pub const TextField = struct {
    allocator: std.mem.Allocator,
    buffer: std.ArrayList(u8) = .empty,
    caret: usize = 0,
    anchor: usize = 0,
    /// Active IME composition text kept separate from committed text.
    preedit: std.ArrayList(u8) = .empty,
    composing: bool = false,
    /// Undo/redo stacks of owned snapshots.
    undo_stack: std.ArrayList(Snapshot) = .empty,
    redo_stack: std.ArrayList(Snapshot) = .empty,
    max_undo: usize = 64,
    max_bytes: ?usize = null,
    read_only: bool = false,
    password: bool = false,
    revision: u64 = 1,

    pub fn init(allocator: std.mem.Allocator) TextField {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *TextField) void {
        self.clearStack(&self.undo_stack);
        self.clearStack(&self.redo_stack);
        self.undo_stack.deinit(self.allocator);
        self.redo_stack.deinit(self.allocator);
        self.buffer.deinit(self.allocator);
        self.preedit.deinit(self.allocator);
        self.* = undefined;
    }

    fn clearStack(self: *TextField, stack: *std.ArrayList(Snapshot)) void {
        for (stack.items) |snap| self.allocator.free(snap.bytes);
        stack.clearRetainingCapacity();
    }

    fn saveUndo(self: *TextField) !void {
        self.clearStack(&self.redo_stack);
        if (self.undo_stack.items.len >= self.max_undo) {
            const oldest = self.undo_stack.orderedRemove(0);
            self.allocator.free(oldest.bytes);
        }
        const bytes_copy = try self.allocator.dupe(u8, self.buffer.items);
        errdefer self.allocator.free(bytes_copy);
        try self.undo_stack.append(self.allocator, .{
            .bytes = bytes_copy,
            .caret = self.caret,
            .anchor = self.anchor,
        });
    }

    pub fn text(self: *const TextField) []const u8 {
        return self.buffer.items;
    }

    pub fn preeditText(self: *const TextField) []const u8 {
        return self.preedit.items;
    }

    pub fn hasSelection(self: *const TextField) bool {
        return self.caret != self.anchor;
    }

    pub fn selectionRange(self: *const TextField) struct { start: usize, end: usize } {
        return .{
            .start = @min(self.caret, self.anchor),
            .end = @max(self.caret, self.anchor),
        };
    }

    pub fn selectedText(self: *const TextField) []const u8 {
        const r = self.selectionRange();
        return self.buffer.items[r.start..r.end];
    }

    /// Replace committed text directly (e.g. programmatic set).
    /// OOM-atomic: preserves previous text, caret, anchor, preedit, and revision on failure.
    pub fn setText(self: *TextField, next: []const u8) !void {
        try self.buffer.ensureTotalCapacity(self.allocator, next.len);
        self.cancelPreedit();
        self.buffer.clearRetainingCapacity();
        self.buffer.appendSliceAssumeCapacity(next);
        self.caret = self.buffer.items.len;
        self.anchor = self.caret;
        self.revision += 1;
    }

    /// Update active IME preedit text without mutating committed content or undo history.
    /// OOM-atomic: preserves previous preedit on failure.
    pub fn setPreedit(self: *TextField, composition: []const u8) !void {
        if (self.read_only) return;
        try self.preedit.ensureTotalCapacity(self.allocator, composition.len);
        self.preedit.clearRetainingCapacity();
        self.preedit.appendSliceAssumeCapacity(composition);
        self.composing = composition.len > 0;
    }

    pub fn cancelPreedit(self: *TextField) void {
        self.preedit.clearRetainingCapacity();
        self.composing = false;
    }

    /// Commit an IME candidate exactly once and clear preedit.
    /// OOM-atomic: leaves preedit and committed text untouched if insertion fails.
    pub fn commitPreedit(self: *TextField, candidate: []const u8) !void {
        if (candidate.len > 0) try self.insert(candidate);
        self.cancelPreedit();
    }

    fn prepareUndoAndApply(self: *TextField, next_bytes: []const u8, next_caret: usize, next_anchor: usize) !void {
        const undo_copy = try self.allocator.dupe(u8, self.buffer.items);
        errdefer self.allocator.free(undo_copy);
        try self.undo_stack.ensureUnusedCapacity(self.allocator, 1);
        try self.buffer.ensureTotalCapacity(self.allocator, next_bytes.len);

        // All fallible allocations succeeded — commit state atomically.
        self.clearStack(&self.redo_stack);
        if (self.undo_stack.items.len >= self.max_undo) {
            const oldest = self.undo_stack.orderedRemove(0);
            self.allocator.free(oldest.bytes);
        }
        self.undo_stack.appendAssumeCapacity(.{
            .bytes = undo_copy,
            .caret = self.caret,
            .anchor = self.anchor,
        });
        self.buffer.clearRetainingCapacity();
        self.buffer.appendSliceAssumeCapacity(next_bytes);
        self.caret = next_caret;
        self.anchor = next_anchor;
        self.revision += 1;
    }

    /// Insert UTF-8 bytes replacing any active selection.
    /// OOM-atomic: preserves previous text, selection, undo/redo stacks, and revision on failure.
    pub fn insert(self: *TextField, bytes: []const u8) !void {
        if (self.read_only or bytes.len == 0) return;
        const sel = self.selectionRange();
        const removed = sel.end - sel.start;
        if (self.max_bytes) |limit| {
            if (self.buffer.items.len - removed + bytes.len > limit) return;
        }
        const new_len = self.buffer.items.len - removed + bytes.len;
        const next = try self.allocator.alloc(u8, new_len);
        defer self.allocator.free(next);
        const applied = try core.edit.apply(next, self.buffer.items, .{
            .range = .{ .start = sel.start, .end = sel.end },
            .replacement = bytes,
        });
        try self.prepareUndoAndApply(applied, sel.start + bytes.len, sel.start + bytes.len);
    }

    /// Delete selection or one extended grapheme cluster backward.
    pub fn backspace(self: *TextField) !bool {
        if (self.read_only) return false;
        if (self.hasSelection()) {
            try self.deleteSelection();
            return true;
        }
        if (self.caret == 0) return false;
        const prev = prevGraphemeBoundary(self.buffer.items, self.caret);
        try self.saveUndo();
        const remove_len = self.caret - prev;
        for (0..remove_len) |_| _ = self.buffer.orderedRemove(prev);
        self.caret = prev;
        self.anchor = prev;
        self.revision += 1;
        return true;
    }

    /// Delete selection or one extended grapheme cluster forward.
    pub fn deleteForward(self: *TextField) !bool {
        if (self.read_only) return false;
        if (self.hasSelection()) {
            try self.deleteSelection();
            return true;
        }
        if (self.caret >= self.buffer.items.len) return false;
        const next = nextGraphemeBoundary(self.buffer.items, self.caret);
        try self.saveUndo();
        const remove_len = next - self.caret;
        for (0..remove_len) |_| _ = self.buffer.orderedRemove(self.caret);
        self.revision += 1;
        return true;
    }

    pub fn deleteSelection(self: *TextField) !void {
        if (self.read_only or !self.hasSelection()) return;
        const sel = self.selectionRange();
        try self.saveUndo();
        const count = sel.end - sel.start;
        for (0..count) |_| _ = self.buffer.orderedRemove(sel.start);
        self.caret = sel.start;
        self.anchor = sel.start;
        self.revision += 1;
    }

    /// Remove `before` bytes ahead of the selection and `after` bytes behind
    /// it, as input methods ask when they rewrite text around the caret. The
    /// selection itself stays. Counts are clamped and widened to whole
    /// characters. Returns whether anything was removed.
    pub fn deleteSurrounding(self: *TextField, before: usize, after: usize) !bool {
        if (self.read_only) return false;
        const bytes = self.buffer.items;
        const sel = self.selectionRange();
        var start = sel.start - @min(before, sel.start);
        while (start > 0 and bytes[start] & 0xc0 == 0x80) start -= 1;
        var end = sel.end + @min(after, bytes.len - sel.end);
        while (end < bytes.len and bytes[end] & 0xc0 == 0x80) end += 1;
        if (start == sel.start and end == sel.end) return false;
        const next = try std.mem.concat(self.allocator, u8, &.{ bytes[0..start], bytes[sel.start..sel.end], bytes[end..] });
        defer self.allocator.free(next);
        const shift = sel.start - start;
        try self.prepareUndoAndApply(next, self.caret - shift, self.anchor - shift);
        return true;
    }

    /// Copy selected bytes (suppressed when `password == true`).
    pub fn copy(self: *const TextField, allocator: std.mem.Allocator) !?[]u8 {
        if (self.password or !self.hasSelection()) return null;
        return try allocator.dupe(u8, self.selectedText());
    }

    pub fn cut(self: *TextField, allocator: std.mem.Allocator) !?[]u8 {
        if (self.read_only or self.password or !self.hasSelection()) return null;
        const out = try allocator.dupe(u8, self.selectedText());
        errdefer allocator.free(out);
        try self.deleteSelection();
        return out;
    }

    pub fn selectAll(self: *TextField) void {
        self.anchor = 0;
        self.caret = self.buffer.items.len;
    }

    /// Double-click word selection at UTF-8 byte `offset` (selects contiguous
    /// word characters, punctuation, or whitespace run).
    pub fn selectWordAt(self: *TextField, offset: usize) void {
        const bytes = self.buffer.items;
        if (bytes.len == 0) {
            self.anchor = 0;
            self.caret = 0;
            return;
        }
        const pos = @min(offset, bytes.len);
        const probe = if (pos < bytes.len) pos else prevGraphemeBoundary(bytes, pos);
        const cls = byteClass(bytes[probe]);

        var start = probe;
        while (start > 0) {
            const p = prevGraphemeBoundary(bytes, start);
            if (byteClass(bytes[p]) != cls) break;
            start = p;
        }
        var end = nextGraphemeBoundary(bytes, probe);
        while (end < bytes.len) {
            if (byteClass(bytes[end]) != cls) break;
            end = nextGraphemeBoundary(bytes, end);
        }
        self.anchor = start;
        self.caret = end;
    }

    pub fn moveWordLeft(self: *TextField, extend: bool) void {
        const bytes = self.buffer.items;
        var pos = self.caret;
        while (pos > 0) {
            const p = prevGraphemeBoundary(bytes, pos);
            if (byteClass(bytes[p]) != .space) break;
            pos = p;
        }
        if (pos > 0) {
            const cls = byteClass(bytes[prevGraphemeBoundary(bytes, pos)]);
            while (pos > 0) {
                const p = prevGraphemeBoundary(bytes, pos);
                if (byteClass(bytes[p]) != cls) break;
                pos = p;
            }
        }
        self.caret = pos;
        if (!extend) self.anchor = pos;
    }

    pub fn moveWordRight(self: *TextField, extend: bool) void {
        const bytes = self.buffer.items;
        var pos = self.caret;
        while (pos < bytes.len and byteClass(bytes[pos]) == .space) {
            pos = nextGraphemeBoundary(bytes, pos);
        }
        if (pos < bytes.len) {
            const cls = byteClass(bytes[pos]);
            while (pos < bytes.len and byteClass(bytes[pos]) == cls) {
                pos = nextGraphemeBoundary(bytes, pos);
            }
        }
        self.caret = pos;
        if (!extend) self.anchor = pos;
    }

    pub fn deleteWordBackward(self: *TextField) !bool {
        if (self.read_only) return false;
        if (self.hasSelection()) {
            try self.deleteSelection();
            return true;
        }
        if (self.caret == 0) return false;
        const orig = self.caret;
        self.moveWordLeft(true);
        if (self.caret == orig) return false;
        try self.deleteSelection();
        return true;
    }

    pub fn deleteWordForward(self: *TextField) !bool {
        if (self.read_only) return false;
        if (self.hasSelection()) {
            try self.deleteSelection();
            return true;
        }
        if (self.caret >= self.buffer.items.len) return false;
        const orig = self.caret;
        self.moveWordRight(true);
        if (self.caret == orig) return false;
        try self.deleteSelection();
        return true;
    }

    pub fn moveLeft(self: *TextField, extend: bool) void {
        if (!extend and self.hasSelection()) {
            self.caret = self.selectionRange().start;
            self.anchor = self.caret;
            return;
        }
        self.caret = prevGraphemeBoundary(self.buffer.items, self.caret);
        if (!extend) self.anchor = self.caret;
    }

    pub fn moveRight(self: *TextField, extend: bool) void {
        if (!extend and self.hasSelection()) {
            self.caret = self.selectionRange().end;
            self.anchor = self.caret;
            return;
        }
        self.caret = nextGraphemeBoundary(self.buffer.items, self.caret);
        if (!extend) self.anchor = self.caret;
    }

    pub fn moveHome(self: *TextField, extend: bool) void {
        self.caret = 0;
        if (!extend) self.anchor = 0;
    }

    pub fn moveEnd(self: *TextField, extend: bool) void {
        self.caret = self.buffer.items.len;
        if (!extend) self.anchor = self.caret;
    }

    /// OOM-atomic undo: preserves stacks, buffer, caret, anchor, and revision on failure.
    pub fn undo(self: *TextField) !bool {
        if (self.undo_stack.items.len == 0) return false;
        const top_snap = self.undo_stack.items[self.undo_stack.items.len - 1];
        const cur = try self.allocator.dupe(u8, self.buffer.items);
        errdefer self.allocator.free(cur);
        try self.redo_stack.ensureUnusedCapacity(self.allocator, 1);
        try self.buffer.ensureTotalCapacity(self.allocator, top_snap.bytes.len);

        const snap = self.undo_stack.pop().?;
        self.redo_stack.appendAssumeCapacity(.{ .bytes = cur, .caret = self.caret, .anchor = self.anchor });
        self.buffer.clearRetainingCapacity();
        self.buffer.appendSliceAssumeCapacity(snap.bytes);
        self.caret = snap.caret;
        self.anchor = snap.anchor;
        self.allocator.free(snap.bytes);
        self.revision += 1;
        return true;
    }

    /// OOM-atomic redo: preserves stacks, buffer, caret, anchor, and revision on failure.
    pub fn redo(self: *TextField) !bool {
        if (self.redo_stack.items.len == 0) return false;
        const top_snap = self.redo_stack.items[self.redo_stack.items.len - 1];
        const cur = try self.allocator.dupe(u8, self.buffer.items);
        errdefer self.allocator.free(cur);
        try self.undo_stack.ensureUnusedCapacity(self.allocator, 1);
        try self.buffer.ensureTotalCapacity(self.allocator, top_snap.bytes.len);

        const snap = self.redo_stack.pop().?;
        self.undo_stack.appendAssumeCapacity(.{ .bytes = cur, .caret = self.caret, .anchor = self.anchor });
        self.buffer.clearRetainingCapacity();
        self.buffer.appendSliceAssumeCapacity(snap.bytes);
        self.caret = snap.caret;
        self.anchor = snap.anchor;
        self.allocator.free(snap.bytes);
        self.revision += 1;
        return true;
    }

    /// Return true if Enter should submit (false when IME is composing).
    pub fn shouldSubmitOnEnter(self: *const TextField) bool {
        return !self.composing;
    }
};

fn prevGraphemeBoundary(bytes: []const u8, offset: usize) usize {
    if (offset == 0) return 0;
    const clamped = @min(offset, bytes.len);
    return cozmic.unicode.prevGraphemeStart(bytes, clamped);
}

fn nextGraphemeBoundary(bytes: []const u8, offset: usize) usize {
    if (offset >= bytes.len) return bytes.len;
    return cozmic.unicode.nextGraphemeEnd(bytes, offset);
}

const CharClass = enum { word, space, punct };

fn byteClass(b: u8) CharClass {
    if (b == ' ' or b == '\t' or b == '\n' or b == '\r') return .space;
    if (std.ascii.isAlphanumeric(b) or b == '_' or b >= 0x80) return .word;
    return .punct;
}

test "text field supports UTF-8 editing, IME preedit, undo/redo, selection, and masking" {
    var tf = TextField.init(std.testing.allocator);
    defer tf.deinit();

    try tf.insert("café");
    try std.testing.expectEqualStrings("café", tf.text());

    // IME composition stays separate from committed text and blocks submit.
    try tf.setPreedit("ひら");
    try std.testing.expect(!tf.shouldSubmitOnEnter());
    try std.testing.expectEqualStrings("café", tf.text());
    try tf.commitPreedit("開");
    try std.testing.expect(tf.shouldSubmitOnEnter());
    try std.testing.expectEqualStrings("café開", tf.text());

    // Backspace deletes full multi-byte UTF-8 codepoint.
    try std.testing.expect(try tf.backspace());
    try std.testing.expectEqualStrings("café", tf.text());
    try std.testing.expect(try tf.backspace());
    try std.testing.expectEqualStrings("caf", tf.text());

    // Undo restores both steps cleanly.
    try std.testing.expect(try tf.undo());
    try std.testing.expectEqualStrings("café", tf.text());
    try std.testing.expect(try tf.redo());
    try std.testing.expectEqualStrings("caf", tf.text());

    // Password mode blocks copy/cut.
    tf.selectAll();
    tf.password = true;
    try std.testing.expect((try tf.copy(std.testing.allocator)) == null);
    tf.password = false;
    const copied = (try tf.copy(std.testing.allocator)).?;
    defer std.testing.allocator.free(copied);
    try std.testing.expectEqualStrings("caf", copied);
}

test "text field deletes whole extended grapheme clusters and stays atomic on OOM" {
    var tf = TextField.init(std.testing.allocator);
    defer tf.deinit();

    // e + U+0301 combining acute accent must delete in a single backspace/delete.
    try tf.setText("e\u{0301}");
    try std.testing.expect(try tf.backspace());
    try std.testing.expectEqualStrings("", tf.text());

    try tf.setText("e\u{0301}cole");
    tf.moveHome(false);
    try std.testing.expect(try tf.deleteForward());
    try std.testing.expectEqualStrings("cole", tf.text());

    // Navigation skips entire combining cluster in one step.
    try tf.setText("Ae\u{0301}Z");
    tf.moveEnd(false);
    tf.moveLeft(false);
    try std.testing.expectEqual(@as(usize, 4), tf.caret);
    tf.moveLeft(false);
    try std.testing.expectEqual(@as(usize, 1), tf.caret);
    tf.moveRight(false);
    try std.testing.expectEqual(@as(usize, 4), tf.caret);

    // OOM atomicity across setText, insert, commitPreedit, undo, redo.
    const Base = struct {
        fn run() !void {
            var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 100 });
            var f = TextField.init(failing.allocator());
            defer f.deinit();
            try f.setText("hello");
            try f.insert(" world");
            try f.setPreedit("IME");

            // Fail the next allocation on setText, insert, commitPreedit, undo, redo.
            const saved_rev = f.revision;
            const saved_caret = f.caret;
            const big: [4096]u8 = @splat('x');
            failing.fail_index = failing.alloc_index;
            try std.testing.expectError(error.OutOfMemory, f.setText(&big));
            try std.testing.expectEqualStrings("hello world", f.text());
            try std.testing.expectEqualStrings("IME", f.preeditText());
            try std.testing.expectEqual(saved_rev, f.revision);
            try std.testing.expectEqual(saved_caret, f.caret);

            failing.fail_index = failing.alloc_index;
            try std.testing.expectError(error.OutOfMemory, f.insert("!"));
            try std.testing.expectEqualStrings("hello world", f.text());
            try std.testing.expectEqual(saved_rev, f.revision);

            failing.fail_index = failing.alloc_index;
            try std.testing.expectError(error.OutOfMemory, f.commitPreedit("?"));
            try std.testing.expectEqualStrings("hello world", f.text());
            try std.testing.expectEqualStrings("IME", f.preeditText());

            failing.fail_index = failing.alloc_index;
            try std.testing.expectError(error.OutOfMemory, f.undo());
            try std.testing.expectEqualStrings("hello world", f.text());
            try std.testing.expectEqual(@as(usize, 1), f.undo_stack.items.len);

            failing.fail_index = 1000;
            try std.testing.expect(try f.undo());
            try std.testing.expectEqualStrings("hello", f.text());
            failing.fail_index = failing.alloc_index;
            try std.testing.expectError(error.OutOfMemory, f.redo());
            try std.testing.expectEqualStrings("hello", f.text());
            try std.testing.expectEqual(@as(usize, 1), f.redo_stack.items.len);
        }
    };
    try Base.run();
}

test "deleteSurrounding keeps the selection and whole characters" {
    var f = TextField.init(std.testing.allocator);
    defer f.deinit();
    try f.setText("héllo wörld");
    f.caret = 7;
    f.anchor = 7;
    // One byte into the two-byte ö takes all of it.
    f.caret = "héllo wö".len;
    f.anchor = f.caret;
    try std.testing.expect(try f.deleteSurrounding(1, 2));
    try std.testing.expectEqualStrings("héllo wd", f.text());
    try std.testing.expectEqual("héllo w".len, f.caret);
    f.anchor = 0;
    f.caret = 1;
    try std.testing.expect(try f.deleteSurrounding(5, 100));
    try std.testing.expectEqualStrings("h", f.text());
    try std.testing.expect(!try f.deleteSurrounding(5, 5));
    try std.testing.expect(try f.undo());
    try std.testing.expectEqualStrings("héllo wd", f.text());
}
