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

/// Which of the two screen places a byte offset at a soft wrap means:
/// `upstream` is the end of the upper line, `downstream` the start of the
/// lower one (spec/49-text-engine.md).
pub const Affinity = enum { upstream, downstream };

/// What the last edit was, for merging typing into one undo step.
const Group = enum { none, typing, deleting_back, deleting_forward };

/// A field's caret, as `onCaret` sends it. The offsets are bytes
/// of its text; they are the same when nothing is selected.
pub const TextCaret = extern struct {
    /// The end of the selection that moves.
    caret: u32 = 0,
    /// The end that stays.
    anchor: u32 = 0,
    /// Counted from 1, by line breaks and not by wrapping.
    line: u32 = 1,
    /// Counted from 1, in characters as people see them.
    column: u32 = 1,
};

pub const TextField = struct {
    allocator: std.mem.Allocator,
    buffer: std.ArrayList(u8) = .empty,
    /// The active end of the selection: where the caret is drawn and what
    /// Shift+arrow moves. Kept apart from `anchor`, so reversing a selection
    /// changes which end the next extension moves.
    caret: usize = 0,
    /// The fixed end of the selection.
    anchor: usize = 0,
    /// Which line the caret is drawn on when it sits at a soft wrap.
    affinity: Affinity = .downstream,
    /// Line breaks are text. Off, pasted breaks become spaces.
    multiline: bool = false,
    /// Typing merged into the newest undo step, and where it ended.
    group: Group = .none,
    group_end: usize = 0,
    group_revision: u64 = 0,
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

    /// Forget what could be undone or redone.
    pub fn clearHistory(self: *TextField) void {
        self.clearStack(&self.undo_stack);
        self.clearStack(&self.redo_stack);
        self.group = .none;
    }

    /// Where the caret is, for a status bar.
    pub fn caretInfo(self: *const TextField) TextCaret {
        const before = self.buffer.items[0..self.caret];
        const start = if (std.mem.findScalarLast(u8, before, '\n')) |nl| nl + 1 else 0;
        var column: u32 = 1;
        var at = start;
        while (at < self.caret) : (column += 1) at = nextGraphemeBoundary(self.buffer.items, at);
        return .{
            .caret = @intCast(self.caret),
            .anchor = @intCast(self.anchor),
            .line = @intCast(std.mem.countScalar(u8, before[0..start], '\n') + 1),
            .column = column,
        };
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
        self.affinity = .downstream;
        self.group = .none;
        self.revision += 1;
    }

    /// Take text the app set while someone edits: the caret, the other end of
    /// the selection and text being composed stay with the characters they
    /// were next to, wherever the change moved those.
    /// OOM-atomic, as `setText`.
    pub fn rebase(self: *TextField, next: []const u8) !void {
        const old = self.buffer.items;
        const shortest = @min(old.len, next.len);
        var head: usize = 0;
        while (head < shortest and old[head] == next[head]) head += 1;
        var tail: usize = 0;
        while (tail < shortest - head and old[old.len - 1 - tail] == next[next.len - 1 - tail]) tail += 1;
        const caret = mapOffset(self.caret, old.len, next, head, tail);
        const anchor = mapOffset(self.anchor, old.len, next, head, tail);
        try self.buffer.ensureTotalCapacity(self.allocator, next.len);
        self.buffer.clearRetainingCapacity();
        self.buffer.appendSliceAssumeCapacity(next);
        self.caret = caret;
        self.anchor = anchor;
        self.affinity = .downstream;
        self.group = .none;
        self.revision += 1;
    }

    /// Where offset `at` of the old text is in `next`, which shares its first
    /// `head` and last `tail` bytes.
    fn mapOffset(at: usize, old_len: usize, next: []const u8, head: usize, tail: usize) usize {
        if (at <= head and !(at == old_len and tail == 0)) return at;
        if (at >= old_len - tail) return next.len - (old_len - at);
        var to = @min(at, next.len - tail);
        while (to > 0 and to < next.len and next[to] & 0xc0 == 0x80) to -= 1;
        return to;
    }

    /// End the current undo group, so the next edit is a step of its own.
    /// Called on caret jumps, focus changes, pastes and commits.
    pub fn breakUndoGroup(self: *TextField) void {
        self.group = .none;
    }

    /// The selection with both ends kept apart.
    pub fn selection(self: *const TextField) struct { anchor: usize, active: usize, affinity: Affinity } {
        return .{ .anchor = self.anchor, .active = self.caret, .affinity = self.affinity };
    }

    /// Put the active end at `offset`, keeping the anchor when `extend`.
    pub fn moveTo(self: *TextField, offset: usize, affinity: Affinity, extend: bool) void {
        self.group = .none;
        self.caret = @min(offset, self.buffer.items.len);
        self.affinity = affinity;
        if (!extend) self.anchor = self.caret;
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
        self.group = .none;
    }

    fn prepareUndoAndApply(self: *TextField, next_bytes: []const u8, next_caret: usize, next_anchor: usize) !void {
        return self.applyEdit(next_bytes, next_caret, next_anchor, true);
    }

    /// Replace the text. `push_undo` false merges the edit into the newest
    /// undo step (continued typing).
    fn applyEdit(self: *TextField, next_bytes: []const u8, next_caret: usize, next_anchor: usize, push_undo: bool) !void {
        const undo_copy: []u8 = if (push_undo) try self.allocator.dupe(u8, self.buffer.items) else &.{};
        errdefer if (push_undo) self.allocator.free(undo_copy);
        if (push_undo) try self.undo_stack.ensureUnusedCapacity(self.allocator, 1);
        try self.buffer.ensureTotalCapacity(self.allocator, next_bytes.len);

        // All fallible allocations succeeded — commit state atomically.
        self.clearStack(&self.redo_stack);
        if (push_undo) {
            if (self.undo_stack.items.len >= self.max_undo) {
                const oldest = self.undo_stack.orderedRemove(0);
                self.allocator.free(oldest.bytes);
            }
            self.undo_stack.appendAssumeCapacity(.{
                .bytes = undo_copy,
                .caret = self.caret,
                .anchor = self.anchor,
            });
        }
        self.buffer.clearRetainingCapacity();
        self.buffer.appendSliceAssumeCapacity(next_bytes);
        self.caret = next_caret;
        self.anchor = next_anchor;
        self.affinity = .downstream;
        self.group = .none;
        self.revision += 1;
    }

    /// Insert UTF-8 bytes replacing any active selection.
    /// OOM-atomic: preserves previous text, selection, undo/redo stacks, and revision on failure.
    pub fn insert(self: *TextField, bytes: []const u8) !void {
        return self.insertGrouped(bytes, false);
    }

    /// Insert text the user typed: consecutive typing at the caret becomes
    /// one undo step, broken at the start of each new word and at line
    /// breaks, so undo takes back a word at a time.
    pub fn typeText(self: *TextField, bytes: []const u8) !void {
        return self.insertGrouped(bytes, true);
    }

    fn insertGrouped(self: *TextField, raw: []const u8, typed: bool) !void {
        if (self.read_only or raw.len == 0) return;
        var clean_buf: std.ArrayList(u8) = .empty;
        defer clean_buf.deinit(self.allocator);
        var bytes = raw;
        if (std.mem.indexOfAny(u8, raw, "\r\n") != null) {
            try sanitizeBreaks(self.allocator, &clean_buf, raw, self.multiline);
            bytes = clean_buf.items;
        }
        const sel = self.selectionRange();
        const removed = sel.end - sel.start;
        if (self.max_bytes) |limit| {
            const room = limit -| (self.buffer.items.len - removed);
            // Keep as much as fits, cut at a character boundary.
            if (bytes.len > room) bytes = bytes[0..graphemeFloor(bytes, room)];
        }
        if (bytes.len == 0) return;
        const continues = typed and self.group == .typing and removed == 0 and
            self.caret == self.group_end and self.group_revision == self.revision and
            !startsNewWord(self.buffer.items[0..self.caret], bytes);
        const new_len = self.buffer.items.len - removed + bytes.len;
        const next = try self.allocator.alloc(u8, new_len);
        defer self.allocator.free(next);
        const applied = try core.edit.apply(next, self.buffer.items, .{
            .range = .{ .start = sel.start, .end = sel.end },
            .replacement = bytes,
        });
        try self.applyEdit(applied, sel.start + bytes.len, sel.start + bytes.len, !continues);
        if (typed and std.mem.indexOfScalar(u8, bytes, '\n') == null) {
            self.group = .typing;
            self.group_end = self.caret;
            self.group_revision = self.revision;
        }
    }

    /// Backspace from the keyboard: a run of them is one undo step.
    pub fn backspaceTyped(self: *TextField) !bool {
        if (self.read_only) return false;
        if (self.hasSelection()) {
            try self.deleteSelection();
            return true;
        }
        if (self.caret == 0) return false;
        const prev = prevGraphemeBoundary(self.buffer.items, self.caret);
        const continues = self.group == .deleting_back and self.caret == self.group_end and self.group_revision == self.revision;
        try self.removeRange(prev, self.caret, prev, !continues);
        self.group = .deleting_back;
        self.group_end = self.caret;
        self.group_revision = self.revision;
        return true;
    }

    /// Delete from the keyboard: a run of them is one undo step.
    pub fn deleteForwardTyped(self: *TextField) !bool {
        if (self.read_only) return false;
        if (self.hasSelection()) {
            try self.deleteSelection();
            return true;
        }
        if (self.caret >= self.buffer.items.len) return false;
        const next = nextGraphemeBoundary(self.buffer.items, self.caret);
        const continues = self.group == .deleting_forward and self.caret == self.group_end and self.group_revision == self.revision;
        try self.removeRange(self.caret, next, self.caret, !continues);
        self.group = .deleting_forward;
        self.group_end = self.caret;
        self.group_revision = self.revision;
        return true;
    }

    fn removeRange(self: *TextField, start: usize, end: usize, caret: usize, push_undo: bool) !void {
        const bytes = self.buffer.items;
        const next = try std.mem.concat(self.allocator, u8, &.{ bytes[0..start], bytes[end..] });
        defer self.allocator.free(next);
        try self.applyEdit(next, caret, caret, push_undo);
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
        self.buffer.replaceRangeAssumeCapacity(prev, remove_len, &.{});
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
        self.buffer.replaceRangeAssumeCapacity(self.caret, remove_len, &.{});
        self.revision += 1;
        return true;
    }

    pub fn deleteSelection(self: *TextField) !void {
        if (self.read_only or !self.hasSelection()) return;
        const sel = self.selectionRange();
        try self.saveUndo();
        const count = sel.end - sel.start;
        self.buffer.replaceRangeAssumeCapacity(sel.start, count, &.{});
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
        self.group = .none;
        self.affinity = .downstream;
        self.anchor = 0;
        self.caret = self.buffer.items.len;
    }

    /// Double-click word selection at UTF-8 byte `offset` (selects contiguous
    /// word characters, punctuation, or whitespace run).
    pub fn selectWordAt(self: *TextField, offset: usize) void {
        self.group = .none;
        self.affinity = .downstream;
        const w = wordAt(self.buffer.items, offset);
        self.anchor = w.start;
        self.caret = w.end;
    }

    pub fn moveWordLeft(self: *TextField, extend: bool) void {
        self.group = .none;
        self.affinity = .downstream;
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
        self.group = .none;
        self.affinity = .downstream;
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
        self.group = .none;
        self.affinity = .downstream;
        if (!extend and self.hasSelection()) {
            self.caret = self.selectionRange().start;
            self.anchor = self.caret;
            return;
        }
        self.caret = prevGraphemeBoundary(self.buffer.items, self.caret);
        if (!extend) self.anchor = self.caret;
    }

    pub fn moveRight(self: *TextField, extend: bool) void {
        self.group = .none;
        self.affinity = .downstream;
        if (!extend and self.hasSelection()) {
            self.caret = self.selectionRange().end;
            self.anchor = self.caret;
            return;
        }
        self.caret = nextGraphemeBoundary(self.buffer.items, self.caret);
        if (!extend) self.anchor = self.caret;
    }

    pub fn moveHome(self: *TextField, extend: bool) void {
        self.group = .none;
        self.affinity = .downstream;
        self.caret = 0;
        if (!extend) self.anchor = 0;
    }

    pub fn moveEnd(self: *TextField, extend: bool) void {
        self.group = .none;
        self.affinity = .downstream;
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
        self.group = .none;
        self.affinity = .downstream;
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
        self.group = .none;
        self.affinity = .downstream;
        self.revision += 1;
        return true;
    }

    /// Return true if Enter should submit (false when IME is composing).
    pub fn shouldSubmitOnEnter(self: *const TextField) bool {
        return !self.composing;
    }
};

/// The nearest place at or before `offset` where a character surely starts:
/// after a line feed, or between two printable ASCII bytes. Searching from
/// there keeps moving the caret as quick at the end of a long text.
fn knownBoundary(bytes: []const u8, offset: usize) usize {
    var i = offset;
    while (i > 0) : (i -= 1) {
        if (bytes[i - 1] == '\n') break;
        if (i < bytes.len and std.ascii.isPrint(bytes[i - 1]) and std.ascii.isPrint(bytes[i])) break;
    }
    return i;
}

fn prevGraphemeBoundary(bytes: []const u8, offset: usize) usize {
    if (offset == 0) return 0;
    const clamped = @min(offset, bytes.len);
    const from = knownBoundary(bytes, clamped - 1);
    return from + cozmic.unicode.prevGraphemeStart(bytes[from..], clamped - from);
}

fn nextGraphemeBoundary(bytes: []const u8, offset: usize) usize {
    if (offset >= bytes.len) return bytes.len;
    const from = knownBoundary(bytes, offset);
    return from + cozmic.unicode.nextGraphemeEnd(bytes[from..], offset - from);
}

/// The run of word characters, punctuation or white space around byte
/// `offset`, whole graphemes, as a double click selects it.
pub fn wordAt(bytes: []const u8, offset: usize) struct { start: usize, end: usize } {
    if (bytes.len == 0) return .{ .start = 0, .end = 0 };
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
    return .{ .start = start, .end = end };
}

/// The largest grapheme boundary at or below `limit`.
fn graphemeFloor(bytes: []const u8, limit: usize) usize {
    if (limit >= bytes.len) return bytes.len;
    return prevGraphemeBoundary(bytes, limit + 1);
}

/// Turn every line break (CR LF, CR, LF) into LF, or into a space for a
/// single-line field.
fn sanitizeBreaks(allocator: std.mem.Allocator, out: *std.ArrayList(u8), bytes: []const u8, multiline: bool) !void {
    try out.ensureTotalCapacity(allocator, bytes.len);
    var i: usize = 0;
    while (i < bytes.len) : (i += 1) {
        const b = bytes[i];
        if (b == '\r' or b == '\n') {
            if (b == '\r' and i + 1 < bytes.len and bytes[i + 1] == '\n') i += 1;
            out.appendAssumeCapacity(if (multiline) '\n' else ' ');
        } else out.appendAssumeCapacity(b);
    }
}

/// Typing `next` after `before` starts a new word: a word character after
/// a space or a break. Undo groups end there.
fn startsNewWord(before: []const u8, next: []const u8) bool {
    if (before.len == 0 or next.len == 0) return false;
    const prev_space = byteClass(before[before.len - 1]) == .space;
    return prev_space and byteClass(next[0]) != .space;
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

test "text set under a composition keeps the caret by its neighbours" {
    var f = TextField.init(std.testing.allocator);
    defer f.deinit();
    try f.setText("one three");
    f.caret = 4;
    f.anchor = 4;
    try f.setPreedit("two");
    // Text added before and after the caret.
    try f.rebase("zero one three four");
    try std.testing.expectEqualStrings("two", f.preeditText());
    try std.testing.expect(f.composing);
    try f.setText("one three");
    f.caret = 4;
    f.anchor = 0;
    try f.rebase("(one three");
    try std.testing.expectEqual(@as(usize, 5), f.caret);
    // Text put in right at an end goes after it.
    try std.testing.expectEqual(@as(usize, 0), f.anchor);
    // The end stays the end, and a caret inside a change stays on a character.
    f.caret = f.text().len;
    f.anchor = f.caret;
    try f.rebase("(ONE");
    try std.testing.expectEqual(f.text().len, f.caret);
    try f.setText("abc");
    f.caret = 1;
    f.anchor = 1;
    try f.rebase("ééé");
    try std.testing.expect(std.unicode.utf8ValidateSlice(f.text()[0..f.caret]));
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

test "typing groups into one undo step per word; deletes group by direction" {
    var f = TextField.init(std.testing.allocator);
    defer f.deinit();
    for ("hello world") |ch| try f.typeText(&.{ch});
    try std.testing.expectEqualStrings("hello world", f.text());
    try std.testing.expect(try f.undo());
    try std.testing.expectEqualStrings("hello ", f.text());
    try std.testing.expect(try f.undo());
    try std.testing.expectEqualStrings("", f.text());
    try std.testing.expect(!try f.undo());
    try std.testing.expect(try f.redo());
    try std.testing.expectEqualStrings("hello ", f.text());

    // A caret move breaks the group even when typing goes on at the same place.
    try f.setText("ab");
    try f.typeText("c");
    f.moveLeft(false);
    f.moveRight(false);
    try f.typeText("d");
    try std.testing.expect(try f.undo());
    try std.testing.expectEqualStrings("abc", f.text());

    // Three backspaces, then two deletes: two undo steps.
    try f.setText("0123456");
    f.caret = 4;
    f.anchor = 4;
    for (0..3) |_| _ = try f.backspaceTyped();
    for (0..2) |_| _ = try f.deleteForwardTyped();
    try std.testing.expectEqualStrings("06", f.text());
    try std.testing.expect(try f.undo());
    try std.testing.expectEqualStrings("0456", f.text());
    try std.testing.expect(try f.undo());
    try std.testing.expectEqualStrings("0123456", f.text());
    try std.testing.expectEqual(4, f.caret);

    // A line break ends a group in a multi-line field.
    f.multiline = true;
    try f.setText("");
    try f.typeText("a");
    try f.typeText("\n");
    try f.typeText("b");
    try std.testing.expect(try f.undo());
    try std.testing.expectEqualStrings("a\n", f.text());
}

test "line breaks follow the field kind; the limit cuts at a character" {
    var f = TextField.init(std.testing.allocator);
    defer f.deinit();
    try f.insert("a\r\nb\rc\nd");
    try std.testing.expectEqualStrings("a b c d", f.text());
    f.multiline = true;
    try f.setText("");
    try f.insert("a\r\nb\rc\nd");
    try std.testing.expectEqualStrings("a\nb\nc\nd", f.text());

    // Six bytes left: "é" (2) and "e\u{301}" (3) fit, the next does not.
    f.max_bytes = 6;
    try f.setText("x");
    try f.insert("ée\u{301}e\u{301}");
    try std.testing.expectEqualStrings("xée\u{301}", f.text());
    try f.insert("z");
    try std.testing.expectEqualStrings("xée\u{301}", f.text());
}

test "editing at both ends with combining marks and emoji" {
    var f = TextField.init(std.testing.allocator);
    defer f.deinit();
    // The spec's fixture: A, U+1F600, e, U+0301, Z.
    try f.setText("A\u{1F600}e\u{301}Z");
    f.moveHome(false);
    try std.testing.expect(!try f.backspaceTyped());
    f.moveRight(false);
    try std.testing.expectEqual(1, f.caret);
    f.moveRight(false);
    try std.testing.expectEqual(5, f.caret);
    f.moveRight(false);
    try std.testing.expectEqual(8, f.caret); // never 6, inside the accent
    f.moveEnd(false);
    try std.testing.expect(!try f.deleteForwardTyped());
    try std.testing.expect(try f.backspaceTyped());
    try std.testing.expect(try f.backspaceTyped());
    try std.testing.expectEqualStrings("A\u{1F600}", f.text());
    try std.testing.expect(try f.backspaceTyped());
    try std.testing.expectEqualStrings("A", f.text());
    f.moveHome(false);
    try f.typeText("\u{1F600}");
    try std.testing.expectEqualStrings("\u{1F600}A", f.text());
    try std.testing.expectEqual(4, f.caret);

    // The active end and the anchor stay apart; reversing changes what
    // Shift+arrow moves.
    try f.setText("abcd");
    f.moveTo(1, .downstream, false);
    f.moveTo(3, .downstream, true);
    try std.testing.expectEqual(1, f.selection().anchor);
    try std.testing.expectEqual(3, f.selection().active);
    f.moveLeft(true);
    try std.testing.expectEqual(2, f.caret);
    try std.testing.expectEqual(1, f.anchor);
}

test "moving by character finds the same places as a search from the start" {
    var prng = std.Random.DefaultPrng.init(7);
    const rng = prng.random();
    const pieces = [_][]const u8{ "a", " ", "\n", "\r", "\r\n", "\t", "e\u{301}", "\u{301}", "\u{5e9}", "\u{65e5}", "1\u{fe0f}\u{20e3}", "\u{1f1eb}", "\u{1f468}\u{200d}\u{1f469}", "\u{200d}", "\u{600}" };
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(std.testing.allocator);
    for (0..300) |_| {
        text.clearRetainingCapacity();
        for (0..rng.uintAtMost(usize, 14)) |_| try text.appendSlice(std.testing.allocator, pieces[rng.uintLessThan(usize, pieces.len)]);
        for (0..text.items.len + 1) |at| {
            const next = if (at == text.items.len) at else cozmic.unicode.nextGraphemeEnd(text.items, at);
            try std.testing.expectEqual(next, nextGraphemeBoundary(text.items, at));
            try std.testing.expectEqual(cozmic.unicode.prevGraphemeStart(text.items, at), prevGraphemeBoundary(text.items, at));
        }
    }
}
