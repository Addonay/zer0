//! The runtime's side of accessibility beyond the semantic snapshot itself:
//! requests from assistive technologies that edit text or select rows, the
//! active descendant of a combobox whose list is open, and the spoken
//! announcements that live regions (`alert`, `status`, `View.liveRegion`)
//! produce when they appear or change. Every function takes the
//! `UiRuntime` it works for.
const std = @import("std");
const ui = @import("../ui/root.zig");
const os = @import("../os/root.zig");
const widget_host = @import("widget_host.zig");

const MountId = ui.ids.MountId;
const SemanticNode = ui.semantics.SemanticNode;
const HotNode = ui.hot_node.HotNode;
const none_slot = ui.hot_node.none_slot;

/// Point assistive technologies at the marked row of the list a focused
/// combobox opened. An autocomplete keeps focus in its field while Up and
/// Down move the mark, so without this a screen reader hears nothing.
pub fn syncActiveDescendant(rt: anytype) void {
    const focus = &rt.host.focus;
    const cur = focus.current();
    var target = MountId.invalid();
    if (cur.isValid()) if (rt.host.tree.getPropsConst(cur)) |p| if (p.role == .combobox) {
        var i = rt.portal_records.items.len;
        while (i > 0) {
            i -= 1;
            const rec = rt.portal_records.items[i];
            // A list that leaves focus in its field records no opener, but
            // it keeps the field's widget state open.
            const owner = if (rec.opener_focus.isValid()) rec.opener_focus else if (rec.state) |st| rt.host.tree.findPath(st) orelse continue else continue;
            if (!owner.eql(cur)) continue;
            // The row Enter would choose, else the chosen one.
            target = widget_host.findHighlighted(&rt.host.tree, rec.mount) orelse findSelected(&rt.host.tree, rec.mount) orelse MountId.invalid();
            break;
        }
    };
    if (!focus.activeDescendant().eql(target)) focus.setActiveDescendant(target);
}

fn findSelected(tree: *const ui.MountTree, mount: MountId) ?MountId {
    const hn = tree.resolveConst(mount) orelse return null;
    if (!hn.isVisible()) return null;
    if ((hn.flags & HotNode.flag_selected) != 0) return mount;
    var slot = hn.first_child;
    while (slot != none_slot) {
        const n = tree.hot.items[slot];
        if (findSelected(tree, MountId.init(slot, n.generation))) |m| return m;
        slot = n.next_sibling;
    }
    return null;
}

/// Queue an announcement for every live region that appeared or whose text
/// changed in the snapshot just published. A region present in the very
/// first snapshot is part of the window and is read with it, not announced.
pub fn queueLiveChanges(rt: anytype, patches: []const ui.semantics.SemanticPatch) !void {
    if (rt.host.a11y.snapshot_version <= 1) return;
    const nodes = rt.host.a11y.currentNodes();
    var announced: [8]MountId = undefined;
    var count: usize = 0;
    for (patches) |p| {
        switch (p.group) {
            .added, .name_changed, .value_changed => {},
            else => continue,
        }
        const at = indexOf(nodes, p.mount) orelse continue;
        const region = liveAncestor(nodes, at) orelse continue;
        const mount = nodes[region].mount;
        const seen = for (announced[0..count]) |m| {
            if (m.eql(mount)) break true;
        } else false;
        if (seen) continue;
        if (count == announced.len) break;
        announced[count] = mount;
        count += 1;
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(rt.allocator);
        try regionText(rt, nodes, region, &text);
        if (text.items.len == 0) continue;
        try rt.queueAnnouncement(text.items, nodes[region].live == .assertive);
    }
}

fn indexOf(nodes: []const SemanticNode, mount: MountId) ?usize {
    for (nodes, 0..) |n, i| if (n.mount.eql(mount)) return i;
    return null;
}

/// The node itself or its nearest ancestor that is a live region.
fn liveAncestor(nodes: []const SemanticNode, at: usize) ?usize {
    var i = at;
    while (true) {
        if (nodes[i].live != .off) return i;
        const parent = nodes[i].parent;
        if (!parent.isValid()) return null;
        // Pre-order: the parent is earlier.
        i = while (i > 0) {
            i -= 1;
            if (nodes[i].mount.eql(parent)) break i;
        } else return null;
    }
}

/// What a region says: its own name, then its descendants' in reading order.
fn regionText(rt: anytype, nodes: []const SemanticNode, region: usize, out: *std.ArrayList(u8)) !void {
    try appendName(rt, nodes[region], out);
    var i = region + 1;
    while (i < nodes.len and isInside(nodes, i, region)) : (i += 1) try appendName(rt, nodes[i], out);
}

fn isInside(nodes: []const SemanticNode, i: usize, region: usize) bool {
    var parent = nodes[i].parent;
    var j = i;
    while (parent.isValid()) {
        if (parent.eql(nodes[region].mount)) return true;
        j = while (j > region) {
            j -= 1;
            if (nodes[j].mount.eql(parent)) break j;
        } else return false;
        parent = nodes[j].parent;
    }
    return false;
}

fn appendName(rt: anytype, n: SemanticNode, out: *std.ArrayList(u8)) !void {
    var buf: [32]u8 = undefined;
    const name: []const u8 = if (n.name.isValid())
        rt.host.tree.texts.get(n.name) orelse ""
    else if (n.numeric_value) |v|
        std.fmt.bufPrint(&buf, "{d}", .{v}) catch ""
    else
        "";
    if (name.len == 0) return;
    if (out.items.len > 0) try out.append(rt.allocator, ' ');
    try out.appendSlice(rt.allocator, name);
}

/// Hand queued announcements to the screen-reader bridge, or drop them when
/// there is none: nobody would hear them later either.
pub fn flushAnnouncements(rt: anytype, bridge: ?*os.Accessibility, window: os.WindowId) void {
    for (rt.announcements.items) |an| {
        if (bridge) |b| b.announce(window, an.text, if (an.urgent) .assertive else .polite);
        rt.allocator.free(an.text);
    }
    rt.announcements.clearRetainingCapacity();
}

/// Carry out a text or selection request on `mount`. The snapshot was
/// validated by the caller. Offsets are byte offsets into the text the
/// bridge was given, which for a password field is one bullet per
/// character; they are mapped back onto the real text here.
pub fn handleRequest(rt: anytype, mount: MountId, action: os.AccessRequest.Action) !void {
    switch (action) {
        .scroll_to => _ = try rt.revealMount(mount),
        .select => |on| {
            const hn = rt.host.tree.resolveConst(mount) orelse return;
            const selected = (hn.flags & HotNode.flag_selected) != 0;
            // Rows choose themselves when activated; deselecting is up to
            // the app, so only a change towards selected is acted on.
            if (on and !selected) _ = try rt.dispatchAction(mount, .activate);
        },
        .set_caret => |off| {
            const entry = rt.fields.get(mount) orelse return;
            const b = realOffset(&entry.field, off);
            rt.selectFieldText(mount, b, b);
        },
        .set_selection => |r| {
            const entry = rt.fields.get(mount) orelse return;
            rt.selectFieldText(mount, realOffset(&entry.field, r.start), realOffset(&entry.field, r.end));
        },
        .set_text => |text| {
            if (!editable(rt, mount)) return;
            try rt.replaceFieldText(mount, text);
            try rt.dispatchTextChange(mount);
        },
        .insert_text => |ins| {
            if (!editable(rt, mount)) return;
            const entry = rt.fields.get(mount) orelse return;
            const b = realOffset(&entry.field, ins.offset);
            rt.selectFieldText(mount, b, b);
            try entry.field.insert(ins.text);
            try edited(rt, mount);
        },
        .delete_text => |r| {
            if (!editable(rt, mount)) return;
            const entry = rt.fields.get(mount) orelse return;
            rt.selectFieldText(mount, realOffset(&entry.field, r.start), realOffset(&entry.field, r.end));
            if (!entry.field.hasSelection()) return;
            try entry.field.deleteSelection();
            try edited(rt, mount);
        },
        .copy_text, .cut_text => |r| {
            const entry = rt.fields.get(mount) orelse return;
            // A password is never copied, as with the keyboard.
            if (entry.field.password) return;
            rt.selectFieldText(mount, realOffset(&entry.field, r.start), realOffset(&entry.field, r.end));
            try clipboardKey(rt, mount, if (action == .cut_text) .key_x else .key_c);
        },
        .paste_text => |off| {
            if (!editable(rt, mount)) return;
            const entry = rt.fields.get(mount) orelse return;
            const b = realOffset(&entry.field, off);
            rt.selectFieldText(mount, b, b);
            try clipboardKey(rt, mount, .key_v);
        },
        .activate, .focus, .set_value => unreachable,
    }
}

fn editable(rt: anytype, mount: MountId) bool {
    const hn = rt.host.tree.resolveConst(mount) orelse return false;
    if (hn.kindId() != .input or !hn.isEnabled()) return false;
    const entry = rt.fields.get(mount) orelse return false;
    return !entry.field.read_only;
}

fn edited(rt: anytype, mount: MountId) !void {
    const entry = rt.fields.get(mount) orelse return;
    _ = try rt.host.tree.setLabel(mount, entry.field.text());
    rt.ime_area_dirty = true;
    rt.needs_paint = true;
    try rt.dispatchTextChange(mount);
}

/// Run the field's own Ctrl+C, Ctrl+X or Ctrl+V so the clipboard, undo and
/// the platform's clipboard hooks behave exactly as with the keyboard.
fn clipboardKey(rt: anytype, mount: MountId, code: ui.input_router.KeyCode) !void {
    const outcome = try rt.fields.handleKey(&rt.host.tree, mount, code, false, true);
    if (outcome == .changed) try rt.dispatchTextChange(mount);
    rt.ime_area_dirty = true;
    rt.needs_paint = true;
}

/// A byte offset into what the bridge saw, as a byte offset into the
/// field's text, on a character boundary.
fn realOffset(field: anytype, off: u32) usize {
    const text = field.text();
    if (!field.password) return snapBack(text, @min(off, text.len));
    // One three-byte bullet per character.
    var chars = off / 3;
    var i: usize = 0;
    while (i < text.len and chars > 0) : (chars -= 1) {
        i += std.unicode.utf8ByteSequenceLength(text[i]) catch 1;
    }
    return @min(i, text.len);
}

fn snapBack(text: []const u8, off: usize) usize {
    var i = off;
    while (i > 0 and i < text.len and (text[i] & 0xC0) == 0x80) i -= 1;
    return i;
}

/// Changes whenever a scroll offset does, so the published bounds follow
/// scrolling that changes nothing else.
pub fn scrollStamp(rt: anytype) u64 {
    var sum: u64 = 0;
    inline for (.{ &rt.scroll.offsets, &rt.scroll.offsets_x }, 0..) |map, axis| {
        var it = map.iterator();
        while (it.next()) |e| {
            const parts = .{ e.key_ptr.slot, e.key_ptr.generation, @as(u32, @bitCast(e.value_ptr.*)), @as(u32, axis) };
            sum +%= std.hash.Wyhash.hash(0, std.mem.asBytes(&parts));
        }
    }
    return sum;
}

test "password offsets map back onto characters" {
    const F = struct {
        t: []const u8,
        password: bool,
        fn text(f: *const @This()) []const u8 {
            return f.t;
        }
    };
    const plain: F = .{ .t = "héllo", .password = false };
    try std.testing.expectEqual(@as(usize, 1), realOffset(&plain, 2));
    try std.testing.expectEqual(@as(usize, 3), realOffset(&plain, 3));
    try std.testing.expectEqual(@as(usize, 6), realOffset(&plain, 99));
    const secret: F = .{ .t = "héllo", .password = true };
    try std.testing.expectEqual(@as(usize, 3), realOffset(&secret, 6));
    try std.testing.expectEqual(@as(usize, 6), realOffset(&secret, 60));
}
