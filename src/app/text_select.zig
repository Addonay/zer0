//! Selecting text in labels (`selectable = true` on `label` and
//! `richText`) and following links inside rich text. One label in a window
//! holds a selection at a time, as in a document: pressing anywhere else
//! clears it. A drag selects, a double click takes a word, a triple click
//! the paragraph; Ctrl+C copies, and on X11 and Wayland the selection is
//! also the primary selection for middle-click paste.
//!
//! Geometry comes from the label's own shaped buffer through
//! `ui.text_area.Layout`, the same line map the text editor uses.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");

const MountId = ui.ids.MountId;

pub const Selection = struct {
    mount: MountId = MountId.invalid(),
    anchor: usize = 0,
    active: usize = 0,
    selecting: bool = false,
    /// The label's shape the offsets and layout belong to.
    shape_count: u64 = 0,
    layout: ui.text_area.Layout = .{},

    pub fn deinit(self: *Selection, allocator: std.mem.Allocator) void {
        self.layout.deinit(allocator);
        self.* = undefined;
    }

    pub fn range(self: *const Selection) struct { start: usize, end: usize } {
        return .{ .start = @min(self.anchor, self.active), .end = @max(self.anchor, self.active) };
    }

    pub fn isEmpty(self: *const Selection) bool {
        return !self.mount.isValid() or self.anchor == self.active;
    }

    pub fn clear(self: *Selection) void {
        self.mount = MountId.invalid();
        self.anchor = 0;
        self.active = 0;
        self.selecting = false;
    }
};

pub fn isSelectable(tree: *const ui.tree.MountTree, mount: MountId) bool {
    const v = tree.propOf(mount, .selectable) orelse return false;
    return v == .bool_val and v.bool_val;
}

/// The label's shaped text, or null when it has not been shaped.
fn shapedText(rt: anytype, mount: MountId) ?[]const u8 {
    const entry = rt.labels.getPtr(mount) orelse return null;
    return entry.label.text_buf.items;
}

/// Rebuild the selection's layout from the label's current shape. A label
/// whose text was reshaped loses its selection, since the offsets may no
/// longer mean the same text.
pub fn refresh(rt: anytype) !void {
    const sel = &rt.label_selection;
    if (!sel.mount.isValid()) return;
    const entry = rt.labels.getPtr(sel.mount) orelse {
        sel.clear();
        return;
    };
    if (!rt.host.tree.isAlive(sel.mount)) {
        sel.clear();
        return;
    }
    if (entry.label.shape_count == sel.shape_count) return;
    if (sel.shape_count != 0 and !sel.isEmpty()) {
        sel.clear();
        rt.needs_paint = true;
        return;
    }
    sel.shape_count = entry.label.shape_count;
    try sel.layout.fromBuffer(rt.allocator, &entry.label.buffer, entry.label.text_buf.items, entry.label.line_height);
}

/// A press. Returns whether it went to a selectable label. Any press clears
/// the selection of another label.
pub fn pointerDown(rt: anytype, mount: MountId, local: core.geometry.Point, clicks: u8, shift: bool) !bool {
    const sel = &rt.label_selection;
    const on_label = rt.host.tree.isAlive(mount) and isSelectable(&rt.host.tree, mount) and shapedText(rt, mount) != null;
    if (!on_label) {
        if (sel.mount.isValid()) {
            sel.clear();
            rt.needs_paint = true;
        }
        return false;
    }
    if (!sel.mount.eql(mount)) {
        sel.clear();
        sel.mount = mount;
        sel.shape_count = 0;
    }
    try refresh(rt);
    const text = shapedText(rt, mount).?;
    const at = sel.layout.hit(local.x, local.y).offset;
    if (clicks >= 3) {
        const p = sel.layout.paragraphAt(at);
        sel.anchor = p.start;
        sel.active = p.end;
        sel.selecting = false;
        publishPrimary(rt);
    } else if (clicks == 2) {
        const w = ui.text_field.wordAt(text, at);
        sel.anchor = w.start;
        sel.active = w.end;
        sel.selecting = false;
        publishPrimary(rt);
    } else {
        if (!shift) sel.anchor = at;
        sel.active = at;
        sel.selecting = true;
    }
    rt.needs_paint = true;
    return true;
}

/// A drag over the label being selected. Returns whether it changed.
pub fn pointerMove(rt: anytype, local: core.geometry.Point) bool {
    const sel = &rt.label_selection;
    if (!sel.selecting or !sel.mount.isValid()) return false;
    const at = sel.layout.hit(local.x, local.y).offset;
    if (at == sel.active) return false;
    sel.active = at;
    rt.needs_paint = true;
    return true;
}

pub fn pointerUp(rt: anytype) void {
    const sel = &rt.label_selection;
    if (!sel.selecting) return;
    sel.selecting = false;
    publishPrimary(rt);
}

pub fn selectedText(rt: anytype) ?[]const u8 {
    const sel = &rt.label_selection;
    if (sel.isEmpty()) return null;
    const text = shapedText(rt, sel.mount) orelse return null;
    const r = sel.range();
    if (r.end > text.len) return null;
    return text[r.start..r.end];
}

fn publishPrimary(rt: anytype) void {
    const text = selectedText(rt) orelse return;
    if (rt.fields.set_primary_fn) |cb| cb(rt.fields.set_clip_ctx, text);
}

/// Ctrl+C with a label selection: copy it. Returns whether it copied.
pub fn copy(rt: anytype) !bool {
    const text = selectedText(rt) orelse return false;
    rt.fields.clipboard.clearRetainingCapacity();
    try rt.fields.clipboard.appendSlice(rt.allocator, text);
    if (rt.fields.set_clip_fn) |cb| cb(rt.fields.set_clip_ctx, text);
    return true;
}

/// The link text of the rich-text run under `local`, if any.
pub fn linkAt(rt: anytype, mount: MountId, local: core.geometry.Point) ?[]const u8 {
    const np = rt.host.tree.getPropsConst(mount) orelse return null;
    if (!np.rich_text.isValid()) return null;
    const bytes = rt.host.tree.texts.get(np.rich_text) orelse return null;
    const entry = rt.labels.getPtr(mount) orelse return null;
    return ui.rich_text.linkOfTag(bytes, entry.label.tagAt(local.x, local.y));
}

/// Whether the label holds link runs (so a click on it means a link or
/// nothing, never the whole paragraph).
pub fn hasLinks(tree: *const ui.tree.MountTree, mount: MountId) bool {
    const np = tree.getPropsConst(mount) orelse return false;
    if (!np.rich_text.isValid()) return false;
    var r = ui.rich_text.Reader.init(tree.texts.get(np.rich_text) orelse return false);
    while (r.next()) |run| if (run.link != null) return true;
    return false;
}
