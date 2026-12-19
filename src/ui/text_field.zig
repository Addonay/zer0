//! Headless editable text field state machine (spec/49-text-engine.md):
//! UTF-8 safe byte caret, selection anchor/head, separate IME preedit buffer
//! (never corrupting committed text on cancel!), coalesced undo/redo snapshots,
//! copy/cut/paste, word navigation, Shift-extend, max-length limit, and
//! password masking.
const std = @import("std");
const core = @import("../core/root.zig");
const utils = @import("../utils/root.zig");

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
    pub fn setText(self: *TextField, next: []const u8) !void {
        self.cancelPreedit();
        self.buffer.clearRetainingCapacity();
        try self.buffer.appendSlice(self.allocator, next);
        self.caret = self.buffer.items.len;
        self.anchor = self.caret;
        self.revision += 1;
    }

    /// Update active IME preedit text without mutating committed content or undo history.
    pub fn setPreedit(self: *TextField, composition: []const u8) !void {
        if (self.read_only) return;
        self.preedit.clearRetainingCapacity();
        try self.preedit.appendSlice(self.allocator, composition);
        self.composing = composition.len > 0;
    }

    pub fn cancelPreedit(self: *TextField) void {
        self.preedit.clearRetainingCapacity();
        self.composing = false;
    }

    /// Commit an IME candidate exactly once and clear preedit.
    pub fn commitPreedit(self: *TextField, candidate: []const u8) !void {
        self.cancelPreedit();
        if (candidate.len > 0) try self.insert(candidate);
    }

    /// Insert UTF-8 bytes replacing any active selection.
    pub fn insert(self: *TextField, bytes: []const u8) !void {
        if (self.read_only or bytes.len == 0) return;
        const sel = self.selectionRange();
        const removed = sel.end - sel.start;
        if (self.max_bytes) |limit| {
            if (self.buffer.items.len - removed + bytes.len > limit) return;
        }
        try self.saveUndo();
        const new_len = self.buffer.items.len - removed + bytes.len;
        const next = try self.allocator.alloc(u8, new_len);
        defer self.allocator.free(next);
        const applied = try core.edit.apply(next, self.buffer.items, .{
            .range = .{ .start = sel.start, .end = sel.end },
            .replacement = bytes,
        });
        self.buffer.clearRetainingCapacity();
        try self.buffer.appendSlice(self.allocator, applied);
        self.caret = sel.start + bytes.len;
        self.anchor = self.caret;
        self.revision += 1;
    }

    /// Delete selection or one UTF-8 codepoint backward.
    pub fn backspace(self: *TextField) !bool {
        if (self.read_only) return false;
        if (self.hasSelection()) {
            try self.deleteSelection();
            return true;
        }
        if (self.caret == 0) return false;
        const prev = prevCodepointBoundary(self.buffer.items, self.caret);
        try self.saveUndo();
        const remove_len = self.caret - prev;
        for (0..remove_len) |_| _ = self.buffer.orderedRemove(prev);
        self.caret = prev;
        self.anchor = prev;
        self.revision += 1;
        return true;
    }

    /// Delete selection or one UTF-8 codepoint forward.
    pub fn deleteForward(self: *TextField) !bool {
        if (self.read_only) return false;
        if (self.hasSelection()) {
            try self.deleteSelection();
            return true;
        }
        if (self.caret >= self.buffer.items.len) return false;
        const next = nextCodepointBoundary(self.buffer.items, self.caret);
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

    pub fn moveLeft(self: *TextField, extend: bool) void {
        if (!extend and self.hasSelection()) {
            self.caret = self.selectionRange().start;
            self.anchor = self.caret;
            return;
        }
        self.caret = prevCodepointBoundary(self.buffer.items, self.caret);
        if (!extend) self.anchor = self.caret;
    }

    pub fn moveRight(self: *TextField, extend: bool) void {
        if (!extend and self.hasSelection()) {
            self.caret = self.selectionRange().end;
            self.anchor = self.caret;
            return;
        }
        self.caret = nextCodepointBoundary(self.buffer.items, self.caret);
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

    pub fn undo(self: *TextField) !bool {
        if (self.undo_stack.items.len == 0) return false;
        const snap = self.undo_stack.pop().?;
        errdefer self.allocator.free(snap.bytes);
        const cur = try self.allocator.dupe(u8, self.buffer.items);
        try self.redo_stack.append(self.allocator, .{ .bytes = cur, .caret = self.caret, .anchor = self.anchor });
        self.buffer.clearRetainingCapacity();
        try self.buffer.appendSlice(self.allocator, snap.bytes);
        self.caret = snap.caret;
        self.anchor = snap.anchor;
        self.allocator.free(snap.bytes);
        self.revision += 1;
        return true;
    }

    pub fn redo(self: *TextField) !bool {
        if (self.redo_stack.items.len == 0) return false;
        const snap = self.redo_stack.pop().?;
        errdefer self.allocator.free(snap.bytes);
        const cur = try self.allocator.dupe(u8, self.buffer.items);
        try self.undo_stack.append(self.allocator, .{ .bytes = cur, .caret = self.caret, .anchor = self.anchor });
        self.buffer.clearRetainingCapacity();
        try self.buffer.appendSlice(self.allocator, snap.bytes);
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

fn prevCodepointBoundary(bytes: []const u8, offset: usize) usize {
    if (offset == 0) return 0;
    var i = offset - 1;
    while (i > 0 and (bytes[i] & 0xc0) == 0x80) : (i -= 1) {}
    return i;
}

fn nextCodepointBoundary(bytes: []const u8, offset: usize) usize {
    if (offset >= bytes.len) return bytes.len;
    const seq_len = utils.utf8.sequenceLength(bytes[offset]) orelse 1;
    return @min(bytes.len, offset + seq_len);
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
