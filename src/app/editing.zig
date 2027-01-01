//! Retained editable text field registry uniting `ui.text_field.TextField`
//! with Cozmic `ShapedLabel` caret/hit measurement, IME preedit isolation,
//! clipboard, undo/redo, horizontal caret reveal, and safe mount disposal.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const renderer_mod = @import("../renderer/root.zig");

pub const FieldKeyOutcome = enum {
    ignored,
    handled,
    changed,
    submit,
    cancel,
    nav_up,
    nav_down,
    consumed_ime,
    clipboard_copy,
    clipboard_cut,
    clipboard_paste_request,
};

/// The room at each side of a field's text.
pub fn sidePadding(tree: *const ui.tree.MountTree, mount: ui.ids.MountId) f32 {
    return if (tree.propOf(mount, .padding)) |p| p.insets.left else 10;
}

pub const FieldEntry = struct {
    field: ui.text_field.TextField,
    scroll_x: f32 = 0,
    /// From one line to the next, in font sizes.
    leading: f32 = 1.25,
    preedit_cursor: [2]u16 = .{ 0, 0 },
    selecting: bool = false,
    initialized_from_mount: bool = false,
    placeholder_buf: [128]u8 = undefined,
    placeholder_len: usize = 0,
    display_buf: std.ArrayList(u8) = .empty,
    display_preedit_start: usize = 0,
    display_preedit_end: usize = 0,
    display_revision: u64 = 0,
    display_had_preedit: bool = false,
    display_preedit_len: usize = 0,
    display_password: bool = false,
    shaped: ?renderer_mod.ShapedLabel = null,
    caret_x: f32 = 0,
    pad_x: f32 = 10.0,
    last_inner_w: f32 = 160.0,
    caret_visible: bool = true,
    clipboard_dirty: bool = false,

    // Multi-line editing (`View.textArea`).
    /// Visual lines of the display text, rebuilt after every reshape.
    layout: ui.text_area.Layout = .{},
    /// The `shape_count` of `shaped` that `layout` was built from, zero for none.
    layout_shape: u64 = 0,
    /// Soft-wrap at the field's width; off, long lines scroll sideways.
    soft_wrap: bool = true,
    /// Tab types a tab character instead of moving focus.
    tab_inserts: bool = false,
    /// Enter submits and Shift+Enter breaks the line, as in a chat box.
    submit_on_enter: bool = false,
    pad_y: f32 = 8.0,
    scroll_y: f32 = 0,
    last_inner_h: f32 = 80.0,
    caret_y: f32 = 0,
    caret_h: f32 = 20.0,
    /// The column Up, Down, PageUp and PageDown aim for, kept across a run
    /// of them so the caret returns to it after passing short lines.
    goal_x: ?f32 = null,
    /// What the caret, text and size were when the view was last scrolled
    /// to the caret. The view only follows the caret when one changes, so
    /// the wheel can scroll away from it.
    reveal_stamp: u64 = 0,
    /// Caret, anchor and text revision last sent to the `caret` action.
    reported: ?[3]u64 = null,

    pub fn deinit(self: *FieldEntry, allocator: std.mem.Allocator) void {
        if (self.shaped) |*sh| sh.deinit();
        self.layout.deinit(allocator);
        self.display_buf.deinit(allocator);
        self.field.deinit();
    }

    pub fn isMultiline(self: *const FieldEntry) bool {
        return self.field.multiline;
    }

    /// The caret in the field's own coordinates.
    pub fn caretBox(self: *const FieldEntry, field_h: f32) struct { x: f32, y: f32, height: f32 } {
        if (self.field.multiline) return .{
            .x = self.pad_x + self.caret_x - self.scroll_x,
            .y = self.pad_y + self.caret_y - self.scroll_y,
            .height = self.caret_h,
        };
        const h = if (self.shaped) |sh| @max(14.0, sh.measured_height - 2.0) else @max(14.0, field_h - 14.0);
        return .{ .x = self.pad_x + self.caret_x - self.scroll_x, .y = (field_h - h) * 0.5, .height = h };
    }

    /// Map a display-text offset (preedit spliced in) back to committed text.
    fn committedFromDisplay(self: *const FieldEntry, disp: usize) usize {
        const pre_len = self.display_preedit_end - self.display_preedit_start;
        if (self.field.composing and disp >= self.display_preedit_start) {
            if (disp <= self.display_preedit_end) return self.field.caret;
            return @min(disp - pre_len, self.field.text().len);
        }
        return @min(disp, self.field.text().len);
    }

    /// The caret as a display offset with its affinity, for the layout.
    fn displayCaret(self: *const FieldEntry) ui.text_area.Caret {
        if (self.field.composing) return .{ .offset = self.display_preedit_end };
        return .{ .offset = self.displayOffsetFor(self.field.caret), .affinity = self.field.affinity };
    }

    /// The committed caret under a point in the field's own coordinates.
    pub fn hitAt(self: *const FieldEntry, local_x: f32, local_y: f32) ui.text_area.Caret {
        if (!self.field.multiline) return .{ .offset = self.byteOffsetFromLocalX(local_x) };
        const c = self.layout.hit(local_x - self.pad_x + self.scroll_x, local_y - self.pad_y + self.scroll_y);
        return .{ .offset = self.committedFromDisplay(c.offset), .affinity = c.affinity };
    }

    /// Follow the caret inside a multi-line field `inner_w` by `inner_h`.
    pub fn revealCaretArea(self: *FieldEntry, inner_w: f32, inner_h: f32) void {
        self.last_inner_w = @max(inner_w, 16.0);
        self.last_inner_h = @max(inner_h, 8.0);
        const r = self.layout.caretRect(self.displayCaret());
        self.caret_x = r.x;
        self.caret_y = r.y;
        self.caret_h = r.height;
        var h = std.hash.Wyhash.init(0);
        h.update(std.mem.asBytes(&.{ self.field.revision, self.field.caret, self.field.anchor, self.display_preedit_end, @as(u32, @bitCast(self.last_inner_w)), @as(u32, @bitCast(self.last_inner_h)) }));
        h.update(std.mem.asBytes(&self.field.composing));
        const stamp = h.final();
        if (stamp != self.reveal_stamp) {
            self.reveal_stamp = stamp;
            if (r.y < self.scroll_y) self.scroll_y = r.y;
            if (r.y + r.height > self.scroll_y + self.last_inner_h) self.scroll_y = r.y + r.height - self.last_inner_h;
            const margin: f32 = 4.0;
            if (r.x - self.scroll_x < margin) self.scroll_x = @max(0, r.x - margin);
            if (r.x - self.scroll_x > self.last_inner_w - margin) self.scroll_x = r.x - self.last_inner_w + margin;
        }
        self.clampScroll();
    }

    fn clampScroll(self: *FieldEntry) void {
        self.scroll_y = std.math.clamp(self.scroll_y, 0, @max(0, self.layout.height - self.last_inner_h));
        const wide = if (self.soft_wrap) 0 else @max(0, self.layout.width - self.last_inner_w + 4.0);
        self.scroll_x = std.math.clamp(self.scroll_x, 0, wide);
    }

    /// Scroll a multi-line field by a wheel step. Returns whether it moved,
    /// so a field at its end lets the page scroll instead.
    pub fn scrollBy(self: *FieldEntry, dx: f32, dy: f32) bool {
        if (!self.field.multiline) return false;
        const before = .{ self.scroll_x, self.scroll_y };
        self.scroll_y += dy;
        self.scroll_x += dx;
        self.clampScroll();
        return before[0] != self.scroll_x or before[1] != self.scroll_y;
    }

    /// Up/Down (`lines`) or PageUp/PageDown (`page`) in a multi-line field.
    fn moveVertical(self: *FieldEntry, lines: isize, page: ?bool, extend: bool) void {
        const here = self.displayCaret();
        const goal = self.goal_x orelse self.layout.caretX(here);
        const next = if (page) |down| self.layout.movePage(here, goal, self.last_inner_h, down) else self.layout.moveVertical(here, goal, lines);
        self.field.moveTo(self.committedFromDisplay(next.offset), next.affinity, extend);
        self.goal_x = goal;
    }

    /// Home and End on the visual line, Ctrl for the whole text.
    fn moveLineEdge(self: *FieldEntry, end: bool, extend: bool) void {
        const here = self.displayCaret();
        const to = if (end) self.layout.lineEnd(here) else self.layout.lineStart(here);
        self.field.moveTo(self.committedFromDisplay(to.offset), to.affinity, extend);
    }

    pub fn placeholder(self: *const FieldEntry) []const u8 {
        return self.placeholder_buf[0..self.placeholder_len];
    }

    /// The text around the caret for the input method, at most `max` bytes
    /// cut at character boundaries, with caret and anchor as offsets into it.
    /// Nothing when a selection does not fit; never for passwords.
    pub fn surroundingText(self: *const FieldEntry, max: usize) struct { text: []const u8 = "", caret: usize = 0, anchor: usize = 0 } {
        if (self.field.password) return .{};
        const bytes = self.field.text();
        const sel = self.field.selectionRange();
        if (sel.end - sel.start > max) return .{};
        const spare = (max - (sel.end - sel.start)) / 2;
        var start = sel.start - @min(spare, sel.start);
        while (start < sel.start and bytes[start] & 0xc0 == 0x80) start += 1;
        var end = @min(bytes.len, start + max);
        while (end > sel.end and end < bytes.len and bytes[end] & 0xc0 == 0x80) end -= 1;
        return .{ .text = bytes[start..end], .caret = self.field.caret - start, .anchor = self.field.anchor - start };
    }

    /// Rebuild `display_buf` combining committed text (masked if `password`) and
    /// inline IME preedit spliced strictly for rendering — never mutating
    /// committed `field.buffer`.
    pub fn ensureDisplayText(self: *FieldEntry, allocator: std.mem.Allocator) ![]const u8 {
        const pre = self.field.preeditText();
        const needs = self.display_revision != self.field.revision or
            self.display_had_preedit != self.field.composing or
            self.display_preedit_len != pre.len or
            self.display_password != self.field.password or
            self.display_buf.items.len == 0 and (self.field.text().len > 0 or pre.len > 0);
        if (!needs) return self.display_buf.items;

        self.display_buf.clearRetainingCapacity();
        const committed = self.field.text();
        const caret = @min(self.field.caret, committed.len);

        if (self.field.password) {
            try appendMasked(allocator, &self.display_buf, committed[0..caret]);
            self.display_preedit_start = self.display_buf.items.len;
            try self.display_buf.appendSlice(allocator, pre);
            self.display_preedit_end = self.display_buf.items.len;
            try appendMasked(allocator, &self.display_buf, committed[caret..]);
        } else {
            try self.display_buf.appendSlice(allocator, committed[0..caret]);
            self.display_preedit_start = self.display_buf.items.len;
            try self.display_buf.appendSlice(allocator, pre);
            self.display_preedit_end = self.display_buf.items.len;
            try self.display_buf.appendSlice(allocator, committed[caret..]);
        }
        self.display_revision = self.field.revision;
        self.display_had_preedit = self.field.composing;
        self.display_preedit_len = pre.len;
        self.display_password = self.field.password;
        return self.display_buf.items;
    }

    fn appendMasked(allocator: std.mem.Allocator, out: *std.ArrayList(u8), bytes: []const u8) !void {
        var view = std.unicode.Utf8View.initUnchecked(bytes);
        var it = view.iterator();
        while (it.nextCodepoint()) |_| {
            try out.appendSlice(allocator, "\u{2022}");
        }
    }

    /// Map committed byte offset to display byte offset (shifts past preedit if
    /// `offset > caret`, masks codepoints if `password`).
    pub fn displayOffsetFor(self: *const FieldEntry, committed_offset: usize) usize {
        const committed = self.field.text();
        const clamped = @min(committed_offset, committed.len);
        const base = if (self.field.password) blk: {
            var bytes: usize = 0;
            var view = std.unicode.Utf8View.initUnchecked(committed[0..clamped]);
            var it = view.iterator();
            while (it.nextCodepoint()) |_| bytes += "\u{2022}".len;
            break :blk bytes;
        } else clamped;
        if (self.field.composing and clamped > self.field.caret) {
            return base + (self.display_preedit_end - self.display_preedit_start);
        }
        return base;
    }

    /// Map a click/drag local X coordinate to a committed UTF-8 byte offset
    /// using the shaped Cozmic glyph run.
    pub fn byteOffsetFromLocalX(self: *const FieldEntry, local_x: f32) usize {
        const sh = if (self.shaped) |*s| s else return self.field.caret;
        const text_x = local_x + self.scroll_x - self.pad_x;
        const raw_disp = sh.byteOffsetForX(text_x);
        const pre_len = self.display_preedit_end - self.display_preedit_start;
        if (self.field.composing and raw_disp >= self.display_preedit_start) {
            if (raw_disp <= self.display_preedit_end) return self.field.caret;
            return @min(raw_disp - pre_len, self.field.text().len);
        }
        return @min(raw_disp, self.field.text().len);
    }

    /// Keep the active caret (including IME end when composing) visible within
    /// the clipped inner text rectangle `[0, inner_w]`.
    pub fn revealCaret(self: *FieldEntry, inner_w: f32) void {
        self.last_inner_w = @max(inner_w, 16.0);
        const sh = if (self.shaped) |*s| s else {
            self.caret_x = 0;
            self.scroll_x = 0;
            return;
        };
        const target_disp = if (self.field.composing)
            self.display_preedit_end
        else
            self.displayOffsetFor(self.field.caret);
        self.caret_x = sh.caretXForByteOffset(target_disp);
        const margin: f32 = 4.0;
        if (self.caret_x - self.scroll_x < margin) {
            self.scroll_x = @max(0.0, self.caret_x - margin);
        } else if (self.caret_x - self.scroll_x > self.last_inner_w - margin) {
            self.scroll_x = @max(0.0, self.caret_x - self.last_inner_w + margin);
        }
        const max_scroll = @max(0.0, sh.measured_width - self.last_inner_w + margin);
        self.scroll_x = std.math.clamp(self.scroll_x, 0.0, max_scroll);
    }
};

pub const FieldRegistry = struct {
    allocator: std.mem.Allocator,
    entries: std.AutoHashMapUnmanaged(ui.ids.MountId, FieldEntry) = .empty,
    clipboard: std.ArrayList(u8) = .empty,
    preedit_buf: std.ArrayList(u8) = .empty,
    /// Optional platform clipboard push/pull hooks (set by `runWindow`).
    set_clip_ctx: ?*anyopaque = null,
    set_clip_fn: ?*const fn (?*anyopaque, []const u8) void = null,
    request_clip_fn: ?*const fn (?*anyopaque) void = null,
    set_primary_fn: ?*const fn (?*anyopaque, []const u8) void = null,
    request_primary_fn: ?*const fn (?*anyopaque) void = null,
    /// How much larger than asked for text is drawn (the theme's text scale).
    text_scale: f32 = 1,

    pub fn init(allocator: std.mem.Allocator) FieldRegistry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *FieldRegistry) void {
        var it = self.entries.valueIterator();
        while (it.next()) |e| e.deinit(self.allocator);
        self.entries.deinit(self.allocator);
        self.clipboard.deinit(self.allocator);
        self.preedit_buf.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn get(self: *FieldRegistry, mount: ui.ids.MountId) ?*FieldEntry {
        return self.entries.getPtr(mount);
    }

    pub fn getConst(self: *const FieldRegistry, mount: ui.ids.MountId) ?*const FieldEntry {
        return self.entries.getPtr(mount);
    }

    /// Ensure a retained `FieldEntry` exists for `mount` and sync read-only /
    /// password / max_bytes / placeholder properties from `MountTree`.
    pub fn ensureField(self: *FieldRegistry, tree: *ui.tree.MountTree, mount: ui.ids.MountId) !*FieldEntry {
        const gop = try self.entries.getOrPut(self.allocator, mount);
        if (!gop.found_existing) {
            gop.value_ptr.* = .{ .field = ui.text_field.TextField.init(self.allocator) };
        }
        errdefer if (!gop.found_existing) {
            gop.value_ptr.deinit(self.allocator);
            _ = self.entries.remove(mount);
        };
        const entry = gop.value_ptr;

        var ro = false;
        var pw = false;
        var max_b: ?usize = null;
        var multi = false;
        var wrap = true;
        var tabs = false;
        var enter_submits = false;
        if (tree.getPropsConst(mount)) |np| {
            for (np.items.items) |prop| {
                switch (prop.tag) {
                    .read_only => if (prop.value == .bool_val) {
                        ro = prop.value.bool_val;
                    },
                    .password => if (prop.value == .bool_val) {
                        pw = prop.value.bool_val;
                    },
                    .max_bytes => if (prop.value == .u32_val) {
                        max_b = @intCast(prop.value.u32_val);
                    },
                    .multiline => if (prop.value == .u32_val) {
                        multi = true;
                        const bits = prop.value.u32_val;
                        wrap = bits & ui.props.multiline_no_wrap == 0;
                        tabs = bits & ui.props.multiline_tab_inserts != 0;
                        enter_submits = bits & ui.props.multiline_enter_submits != 0;
                    },
                    else => {},
                }
            }
            entry.placeholder_len = 0;
            const ph_id = if (np.placeholder_text.isValid()) np.placeholder_text else np.accessible_name_text;
            if (ph_id.isValid()) {
                if (tree.texts.get(ph_id)) |ph| {
                    const n = @min(ph.len, entry.placeholder_buf.len);
                    @memcpy(entry.placeholder_buf[0..n], ph[0..n]);
                    entry.placeholder_len = n;
                }
            }
            if (!entry.initialized_from_mount) {
                if (np.label_text.isValid()) {
                    if (tree.texts.get(np.label_text)) |init_txt| {
                        try entry.field.setText(init_txt);
                        // A text area opens at its beginning, a line of text at its end.
                        if (multi) entry.field.moveTo(0, .downstream, false);
                    }
                }
                entry.initialized_from_mount = true;
            }
        }
        if (tree.propOf(mount, .controlled) != null) sync: {
            const np = tree.getPropsConst(mount) orelse break :sync;
            const want = if (np.label_text.isValid()) tree.texts.get(np.label_text) orelse "" else "";
            const have = entry.field.text();
            if (std.mem.eql(u8, want, have)) break :sync;
            // "1." is still on its way to "1.5": the number is the same.
            if (tree.propOf(mount, .slider_step) != null and ui.widget.sameNumber(want, have)) break :sync;
            try entry.field.rebase(want);
        }
        entry.field.read_only = ro;
        entry.field.password = pw and !multi;
        entry.field.max_bytes = max_b;
        entry.field.multiline = multi;
        entry.soft_wrap = wrap;
        entry.tab_inserts = tabs;
        entry.submit_on_enter = enter_submits;
        return entry;
    }

    pub fn pruneDead(self: *FieldRegistry, tree: *const ui.tree.MountTree) void {
        while (true) {
            var dead: ?ui.ids.MountId = null;
            var it = self.entries.keyIterator();
            while (it.next()) |kp| {
                if (!tree.isAlive(kp.*)) {
                    dead = kp.*;
                    break;
                }
            }
            if (dead) |dm| {
                if (self.entries.fetchRemove(dm)) |kv| {
                    var e = kv.value;
                    e.deinit(self.allocator);
                }
            } else break;
        }
        core.table.tidy(&self.entries);
    }

    pub fn cancelAllPreeditExcept(self: *FieldRegistry, keep: ui.ids.MountId) void {
        var it = self.entries.iterator();
        while (it.next()) |kv| {
            if (!kv.key_ptr.eql(keep)) {
                kv.value_ptr.field.cancelPreedit();
                kv.value_ptr.selecting = false;
            }
        }
    }

    /// Encode a Unicode codepoint from Wio `.char` as UTF-8 and insert exactly once.
    pub fn handleChar(self: *FieldRegistry, tree: *ui.tree.MountTree, mount: ui.ids.MountId, codepoint: u21) !bool {
        if (codepoint < 0x20 or codepoint == 0x7f) return false;
        const hn = tree.resolveConst(mount) orelse return false;
        if (!hn.isEnabled() or hn.kindId() != .input) return false;
        const entry = try self.ensureField(tree, mount);
        if (entry.field.read_only) return false;
        var buf: [4]u8 = undefined;
        const len = std.unicode.utf8Encode(codepoint, &buf) catch return false;
        entry.field.cancelPreedit();
        entry.goal_x = null;
        try entry.field.typeText(buf[0..len]);
        _ = try tree.setLabel(mount, entry.field.text());
        return true;
    }

    /// Whether Tab belongs to the field (a text area that types tabs)
    /// rather than to focus movement. Ctrl+Tab always moves focus.
    pub fn wantsTab(self: *FieldRegistry, mount: ui.ids.MountId, shift: bool, ctrl: bool) bool {
        const entry = self.entries.getPtr(mount) orelse return false;
        return entry.field.multiline and entry.tab_inserts and !shift and !ctrl and !entry.field.read_only;
    }

    /// Scroll the multi-line field under the pointer (or one of its
    /// ancestors' children: `mount` is the hit node). True when it scrolled.
    pub fn scrollBy(self: *FieldRegistry, mount: ui.ids.MountId, dx: f32, dy: f32) bool {
        const entry = self.entries.getPtr(mount) orelse return false;
        return entry.scrollBy(dx, dy);
    }

    pub fn handlePreeditReset(self: *FieldRegistry, mount: ui.ids.MountId) void {
        self.preedit_buf.clearRetainingCapacity();
        if (self.entries.getPtr(mount)) |entry| {
            entry.field.cancelPreedit();
            entry.preedit_cursor = .{ 0, 0 };
        }
    }

    pub fn handlePreeditChar(self: *FieldRegistry, tree: *ui.tree.MountTree, mount: ui.ids.MountId, codepoint: u21) !void {
        const hn = tree.resolveConst(mount) orelse return;
        if (!hn.isEnabled() or hn.kindId() != .input) return;
        const entry = try self.ensureField(tree, mount);
        if (entry.field.read_only) return;
        var buf: [4]u8 = undefined;
        const len = std.unicode.utf8Encode(codepoint, &buf) catch return;
        try self.preedit_buf.appendSlice(self.allocator, buf[0..len]);
        try entry.field.setPreedit(self.preedit_buf.items);
    }

    pub fn handlePreeditCursor(self: *FieldRegistry, mount: ui.ids.MountId, cursor: [2]u16) void {
        if (self.entries.getPtr(mount)) |entry| {
            entry.preedit_cursor = cursor;
        }
    }

    pub fn setPreeditText(self: *FieldRegistry, tree: *ui.tree.MountTree, mount: ui.ids.MountId, text: []const u8) !void {
        const hn = tree.resolveConst(mount) orelse return;
        if (!hn.isEnabled() or hn.kindId() != .input) return;
        const entry = try self.ensureField(tree, mount);
        try entry.field.setPreedit(text);
    }

    pub fn commitPreeditText(self: *FieldRegistry, tree: *ui.tree.MountTree, mount: ui.ids.MountId, text: []const u8) !bool {
        const hn = tree.resolveConst(mount) orelse return false;
        if (!hn.isEnabled() or hn.kindId() != .input) return false;
        const entry = try self.ensureField(tree, mount);
        if (entry.field.read_only) return false;
        self.preedit_buf.clearRetainingCapacity();
        try entry.field.commitPreedit(text);
        _ = try tree.setLabel(mount, entry.field.text());
        return true;
    }

    pub fn deleteSurrounding(self: *FieldRegistry, tree: *ui.tree.MountTree, mount: ui.ids.MountId, before: usize, after: usize) !bool {
        const hn = tree.resolveConst(mount) orelse return false;
        if (!hn.isEnabled() or hn.kindId() != .input) return false;
        const entry = try self.ensureField(tree, mount);
        if (!try entry.field.deleteSurrounding(before, after)) return false;
        _ = try tree.setLabel(mount, entry.field.text());
        return true;
    }

    pub fn pasteText(self: *FieldRegistry, tree: *ui.tree.MountTree, mount: ui.ids.MountId, text: []const u8) !bool {
        const hn = tree.resolveConst(mount) orelse return false;
        if (!hn.isEnabled() or hn.kindId() != .input) return false;
        const entry = try self.ensureField(tree, mount);
        if (entry.field.read_only or text.len == 0) return false;
        entry.field.cancelPreedit();
        entry.goal_x = null;
        try entry.field.insert(text);
        _ = try tree.setLabel(mount, entry.field.text());
        return true;
    }

    pub fn handleKey(
        self: *FieldRegistry,
        tree: *ui.tree.MountTree,
        mount: ui.ids.MountId,
        code: ui.input_router.KeyCode,
        shift: bool,
        ctrl: bool,
    ) !FieldKeyOutcome {
        const hn = tree.resolveConst(mount) orelse return .ignored;
        if (!hn.isEnabled() or hn.kindId() != .input) return .ignored;
        const entry = try self.ensureField(tree, mount);

        // Guard Enter / Escape while IME composition is active!
        if (entry.field.composing) {
            if (code == .escape) {
                self.preedit_buf.clearRetainingCapacity();
                entry.field.cancelPreedit();
                return .consumed_ime;
            }
            if (code == .enter) {
                const copy = try self.allocator.dupe(u8, entry.field.preeditText());
                defer self.allocator.free(copy);
                self.preedit_buf.clearRetainingCapacity();
                try entry.field.commitPreedit(copy);
                _ = try tree.setLabel(mount, entry.field.text());
                return .changed;
            }
        }

        const vertical = code == .arrow_up or code == .arrow_down or code == .page_up or code == .page_down;
        if (!vertical) entry.goal_x = null;
        if (entry.field.multiline) {
            if (try self.handleMultilineKey(tree, mount, entry, code, shift, ctrl)) |outcome| return outcome;
        }

        if (ctrl) {
            switch (code) {
                .key_a => {
                    entry.field.selectAll();
                    self.publishPrimarySelection(entry);
                    return .handled;
                },
                .arrow_left => {
                    entry.field.moveWordLeft(shift);
                    if (shift) self.publishPrimarySelection(entry);
                    return .handled;
                },
                .arrow_right => {
                    entry.field.moveWordRight(shift);
                    if (shift) self.publishPrimarySelection(entry);
                    return .handled;
                },
                .backspace => {
                    const ok = try entry.field.deleteWordBackward();
                    if (ok) _ = try tree.setLabel(mount, entry.field.text());
                    return if (ok) .changed else .handled;
                },
                .delete => {
                    const ok = try entry.field.deleteWordForward();
                    if (ok) _ = try tree.setLabel(mount, entry.field.text());
                    return if (ok) .changed else .handled;
                },
                .key_c => {
                    if (try entry.field.copy(self.allocator)) |copied| {
                        defer self.allocator.free(copied);
                        self.clipboard.clearRetainingCapacity();
                        try self.clipboard.appendSlice(self.allocator, copied);
                        if (self.set_clip_fn) |cb| cb(self.set_clip_ctx, copied);
                    }
                    return .clipboard_copy;
                },
                .key_x => {
                    if (try entry.field.cut(self.allocator)) |cut_bytes| {
                        defer self.allocator.free(cut_bytes);
                        self.clipboard.clearRetainingCapacity();
                        try self.clipboard.appendSlice(self.allocator, cut_bytes);
                        if (self.set_clip_fn) |cb| cb(self.set_clip_ctx, cut_bytes);
                        _ = try tree.setLabel(mount, entry.field.text());
                        return .changed;
                    }
                    return .clipboard_cut;
                },
                .key_v => {
                    if (self.request_clip_fn) |req| {
                        req(self.set_clip_ctx);
                        return .clipboard_paste_request;
                    }
                    if (self.clipboard.items.len > 0) {
                        const changed = try self.pasteText(tree, mount, self.clipboard.items);
                        return if (changed) .changed else .handled;
                    }
                    return .handled;
                },
                .key_z => {
                    const ok = if (shift) try entry.field.redo() else try entry.field.undo();
                    if (ok) _ = try tree.setLabel(mount, entry.field.text());
                    return if (ok) .changed else .handled;
                },
                .key_y => {
                    const ok = try entry.field.redo();
                    if (ok) _ = try tree.setLabel(mount, entry.field.text());
                    return if (ok) .changed else .handled;
                },
                else => {},
            }
        }

        switch (code) {
            .backspace => {
                const ok = try entry.field.backspaceTyped();
                if (ok) _ = try tree.setLabel(mount, entry.field.text());
                return if (ok) .changed else .handled;
            },
            .delete => {
                const ok = try entry.field.deleteForwardTyped();
                if (ok) _ = try tree.setLabel(mount, entry.field.text());
                return if (ok) .changed else .handled;
            },
            .arrow_left => {
                entry.field.moveLeft(shift);
                if (shift) self.publishPrimarySelection(entry);
                return .handled;
            },
            .arrow_right => {
                entry.field.moveRight(shift);
                if (shift) self.publishPrimarySelection(entry);
                return .handled;
            },
            .home => {
                entry.field.moveHome(shift);
                if (shift) self.publishPrimarySelection(entry);
                return .handled;
            },
            .end => {
                entry.field.moveEnd(shift);
                if (shift) self.publishPrimarySelection(entry);
                return .handled;
            },
            .arrow_up => return .nav_up,
            .arrow_down => return .nav_down,
            .enter => return .submit,
            .escape => return .cancel,
            .space => {
                if (entry.field.read_only) return .handled;
                // NOTE: On Wio `.char` sends ' ' when text input is enabled; in
                // headless/key-only tests Space also inserts a space safely via
                // `handleChar` caller policy rather than double-inserting!
                return .ignored;
            },
            else => return .ignored,
        }
    }

    /// Keys whose meaning differs in a multi-line field. Null leaves the key
    /// to the single-line handling (characters, Left/Right, clipboard, undo).
    fn handleMultilineKey(
        self: *FieldRegistry,
        tree: *ui.tree.MountTree,
        mount: ui.ids.MountId,
        entry: *FieldEntry,
        code: ui.input_router.KeyCode,
        shift: bool,
        ctrl: bool,
    ) !?FieldKeyOutcome {
        switch (code) {
            .enter => {
                if (ctrl or (entry.submit_on_enter and !shift)) return .submit;
                if (entry.field.read_only) return .handled;
                try entry.field.typeText("\n");
                _ = try tree.setLabel(mount, entry.field.text());
                return .changed;
            },
            .tab => {
                if (entry.field.read_only or ctrl or shift) return null;
                try entry.field.typeText("\t");
                _ = try tree.setLabel(mount, entry.field.text());
                return .changed;
            },
            .arrow_up, .arrow_down => {
                if (ctrl) return null;
                entry.moveVertical(if (code == .arrow_up) -1 else 1, null, shift);
            },
            .page_up, .page_down => entry.moveVertical(0, code == .page_down, shift),
            .home, .end => {
                if (ctrl) {
                    if (code == .home) entry.field.moveHome(shift) else entry.field.moveEnd(shift);
                } else entry.moveLineEdge(code == .end, shift);
            },
            else => return null,
        }
        if (shift) self.publishPrimarySelection(entry);
        return .handled;
    }

    fn publishPrimarySelection(self: *const FieldRegistry, entry: *const FieldEntry) void {
        if (entry.field.password or !entry.field.hasSelection()) return;
        const sel = entry.field.selectedText();
        if (sel.len == 0) return;
        if (self.set_primary_fn) |cb| cb(self.set_clip_ctx, sel);
    }

    pub fn requestPrimaryPaste(self: *const FieldRegistry) bool {
        if (self.request_primary_fn) |req| {
            req(self.set_clip_ctx);
            return true;
        }
        return false;
    }

    pub fn handlePointerDown(self: *FieldRegistry, tree: *ui.tree.MountTree, mount: ui.ids.MountId, local_x: f32, shift: bool) !bool {
        return self.handlePointerDownClicks(tree, mount, local_x, shift, 1);
    }

    pub fn handlePointerDownClicks(
        self: *FieldRegistry,
        tree: *ui.tree.MountTree,
        mount: ui.ids.MountId,
        local_x: f32,
        shift: bool,
        clicks: u8,
    ) !bool {
        const hn = tree.resolveConst(mount) orelse return false;
        return self.handlePointerDownAt(tree, mount, local_x, hn.rect.size.height * 0.5, shift, clicks);
    }

    /// A press at a point in the field's own coordinates. One click places
    /// the caret (Shift extends), two select a word, three the paragraph of
    /// a multi-line field or all of a single-line one.
    pub fn handlePointerDownAt(
        self: *FieldRegistry,
        tree: *ui.tree.MountTree,
        mount: ui.ids.MountId,
        local_x: f32,
        local_y: f32,
        shift: bool,
        clicks: u8,
    ) !bool {
        const hn = tree.resolveConst(mount) orelse return false;
        if (!hn.isEnabled() or hn.kindId() != .input) return false;
        const entry = try self.ensureField(tree, mount);
        entry.field.cancelPreedit();
        entry.goal_x = null;
        const at = entry.hitAt(local_x, local_y);
        if (clicks >= 3) {
            if (entry.field.multiline) {
                const p = entry.layout.paragraphAt(entry.displayOffsetFor(at.offset));
                entry.field.moveTo(entry.committedFromDisplay(p.start), .downstream, false);
                entry.field.moveTo(entry.committedFromDisplay(p.end), .downstream, true);
            } else entry.field.selectAll();
            entry.selecting = false;
            self.publishPrimarySelection(entry);
        } else if (clicks == 2) {
            entry.field.selectWordAt(at.offset);
            entry.selecting = false;
            self.publishPrimarySelection(entry);
        } else {
            entry.field.moveTo(at.offset, at.affinity, shift);
            entry.selecting = true;
        }
        return true;
    }

    pub fn handlePointerMove(self: *FieldRegistry, mount: ui.ids.MountId, local_x: f32) bool {
        const entry = self.entries.getPtr(mount) orelse return false;
        return self.handlePointerMoveAt(mount, local_x, entry.pad_y + entry.caret_y - entry.scroll_y + entry.caret_h * 0.5);
    }

    /// Drag-select to a point in the field's own coordinates.
    pub fn handlePointerMoveAt(self: *FieldRegistry, mount: ui.ids.MountId, local_x: f32, local_y: f32) bool {
        const entry = self.entries.getPtr(mount) orelse return false;
        if (!entry.selecting) return false;
        const at = entry.hitAt(local_x, local_y);
        entry.field.moveTo(at.offset, at.affinity, true);
        return true;
    }

    pub fn handlePointerUp(self: *FieldRegistry, mount: ui.ids.MountId) void {
        if (self.entries.getPtr(mount)) |entry| {
            const was_selecting = entry.selecting;
            entry.selecting = false;
            if (was_selecting) self.publishPrimarySelection(entry);
        }
    }

    pub fn shapeField(
        self: *FieldRegistry,
        text_engine: *renderer_mod.TextEngine,
        tree: *ui.tree.MountTree,
        mount: ui.ids.MountId,
        usual_family: ?[]const u8,
        asked_size: f32,
        inner_w: f32,
    ) !bool {
        const family = tree.familyOf(mount) orelse usual_family;
        const font_size = asked_size * self.text_scale;
        const entry = try self.ensureField(tree, mount);
        entry.leading = if (tree.propOf(mount, .line_height)) |p| p.f32_val else 1.25;
        if (tree.propOf(mount, .padding)) |p| {
            entry.pad_x = p.insets.left;
            entry.pad_y = p.insets.top;
        }
        const weight: u16 = if (entry.field.text().len > 0)
            400
        else if (tree.propOf(mount, .placeholder_weight)) |p|
            @intCast(@min(p.u32_val, 1000))
        else
            400;
        const disp = try entry.ensureDisplayText(self.allocator);
        // Before its first layout a text area has no width to wrap at. It is
        // shaped once it has one, see `reflow`.
        if (entry.field.multiline and entry.shaped == null) {
            if (tree.resolveConst(mount)) |hn| if (hn.rect.size.width <= 0) return false;
        }
        if (entry.shaped == null) {
            entry.shaped = try renderer_mod.ShapedLabel.init(self.allocator, font_size, font_size * entry.leading);
        }
        const txt = if (disp.len > 0) disp else entry.placeholder();
        if (entry.field.multiline) {
            const hn = tree.resolveConst(mount);
            const inner_h = if (hn) |n| n.rect.size.height - entry.pad_y * 2 else entry.last_inner_h;
            const reshaped = try entry.shaped.?.update(text_engine, multilineConfig(entry, txt, family, font_size, inner_w));
            if (reshaped or entry.layout.lines.items.len == 0) try buildLayout(self.allocator, entry, disp, font_size);
            entry.revealCaretArea(inner_w, inner_h);
            return reshaped;
        }
        const reshaped = try entry.shaped.?.update(text_engine, .{
            .text = txt,
            .font_size = font_size,
            .line_height = font_size * entry.leading,
            .max_width = null,
            .wrap = .none,
            .family = family,
            .weight = weight,
        });
        entry.revealCaret(inner_w);
        return reshaped;
    }

    /// Fit the text of fields whose box changed size in the layout that just
    /// ran, since the shaping before it could only guess the width. Multi-line
    /// fields wrap again; the others only scroll. Returns whether any reshaped.
    pub fn reflow(self: *FieldRegistry, text_engine: *renderer_mod.TextEngine, tree: *ui.tree.MountTree, family: ?[]const u8) !bool {
        var any = false;
        var it = self.entries.iterator();
        while (it.next()) |kv| {
            const entry = kv.value_ptr;
            const hn = tree.resolveConst(kv.key_ptr.*) orelse continue;
            if (!hn.isVisible()) continue;
            const inner_w = @max(hn.rect.size.width - entry.pad_x * 2, 16.0);
            if (!entry.field.multiline) {
                if (inner_w != entry.last_inner_w) entry.revealCaret(inner_w);
                continue;
            }
            const inner_h = @max(hn.rect.size.height - entry.pad_y * 2, 8.0);
            if (inner_w == entry.last_inner_w and inner_h == entry.last_inner_h) continue;
            const explicit: ?f32 = if (tree.propOf(kv.key_ptr.*, .font_size)) |p| p.f32_val else null;
            const fs = @import("scene_prep.zig").defaultFontSizeFor(.body, explicit);
            _ = try self.shapeField(text_engine, tree, kv.key_ptr.*, family, fs, inner_w);
            any = true;
        }
        return any;
    }

    /// How a multi-line field's text is shaped: wrapped at its width unless
    /// wrapping is off, and never cut off at the bottom.
    pub fn multilineConfig(entry: *const FieldEntry, txt: []const u8, family: ?[]const u8, font_size: f32, inner_w: f32) renderer_mod.text_system.LabelConfig {
        return .{
            .text = txt,
            .font_size = font_size,
            .line_height = font_size * entry.leading,
            .max_width = if (entry.soft_wrap) @max(inner_w, 16.0) else null,
            .wrap = if (entry.soft_wrap) .word_or_glyph else .none,
            .family = family,
            .max_height = null,
        };
    }

    /// Rebuild the visual lines from the shaped display text. While the
    /// placeholder shows, the text is empty: one empty line.
    pub fn buildLayout(allocator: std.mem.Allocator, entry: *FieldEntry, disp: []const u8, font_size: f32) !void {
        const lh = font_size * entry.leading;
        if (disp.len == 0) {
            entry.layout.clear();
            entry.layout_shape = 0;
            entry.layout.line_height = lh;
            try entry.layout.appendLine(allocator, .{ .start = 0, .end = 0, .top = 0, .height = lh, .hard = true }, &.{.{ .offset = 0, .x = 0 }});
            return;
        }
        const shaped = &entry.shaped.?;
        const follows = entry.layout_shape != 0 and entry.layout_shape + 1 == shaped.shape_count;
        entry.layout_shape = 0;
        switch (shaped.change) {
            .lines => |c| if (follows and entry.layout.line_height == lh) {
                try entry.layout.replaceLines(allocator, &shaped.buffer, c.first, c.old_end, c.new_end);
            } else try entry.layout.fromBuffer(allocator, &shaped.buffer, disp, lh),
            .all => try entry.layout.fromBuffer(allocator, &shaped.buffer, disp, lh),
        }
        entry.layout_shape = shaped.shape_count;
    }
};

test "surrounding text is a window of whole characters around the caret" {
    var e: FieldEntry = .{ .field = .init(std.testing.allocator) };
    defer e.deinit(std.testing.allocator);
    try e.field.setText("ääääbbbb");
    var s = e.surroundingText(100);
    try std.testing.expectEqualStrings("ääääbbbb", s.text);
    try std.testing.expectEqual(12, s.caret);
    e.field.caret = 8;
    e.field.anchor = 8;
    s = e.surroundingText(6);
    try std.testing.expectEqualStrings("äbbbb", s.text);
    try std.testing.expectEqual(2, s.caret);
    e.field.anchor = 0;
    try std.testing.expectEqualStrings("", e.surroundingText(6).text);
    e.field.password = true;
    try std.testing.expectEqualStrings("", e.surroundingText(100).text);
}
