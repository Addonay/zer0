//! What screen readers get from a running app (PLAN D.7): names tied to
//! captions, positions in sets, live regions and announcements, the active
//! row of an open combobox, scrolled bounds, and text edits requested by an
//! assistive technology. Driven through `zer0.testing.Harness`.
const std = @import("std");
const testing = @import("../testing.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const app_mod = @import("../app.zig");
const os = @import("../os/root.zig");
const runtime_mod = @import("../app/runtime.zig");

const View = ui.View;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const a = std.testing.allocator;
const io = std.testing.io;

const Form = struct {
    pub const Action = union(enum) { typed: []const u8, picked: usize, notes: []const u8, ping, poll };
    rev: reactive.Cell(u32),
    problem: []const u8 = "",
    status: []const u8 = "Idle",
    text: [64]u8 = undefined,
    text_len: usize = 0,
    size: ?usize = null,
    ui: ?app_mod.Ui(Action) = null,

    pub fn init(graph: *reactive.Graph) !Form {
        return .{ .rev = try reactive.Cell(u32).create(graph, 0) };
    }

    pub fn onStart(self: *Form, handle: app_mod.Ui(Action)) !void {
        self.ui = handle;
    }

    pub fn view(self: *Form, v: *View(Action)) !void {
        _ = try v.read(self.rev);
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        try root.heading(.title, "Account", .{ .heading_level = 2 });
        var field = try root.formField(.name_field, .{ .label = "Name", .help = "As on your passport", .problem = self.problem });
        try field.textField(.name, .{ .placeholder = "Your name", .value = self.text[0..self.text_len], .change = .to(.typed) });
        try root.select(.size, .{ .options = &.{ "Small", "Medium", "Large" }, .selected = self.size, .change = .to(.picked), .accessible_name = "Size" });
        var group = try root.row(.group, .{ .gap = 4 });
        try group.radio(.r1, .{ .label = "One" });
        try group.radio(.r2, .{ .label = "Two" });
        try group.radio(.r3, .{ .label = "Three" });
        try root.textArea(.notes, .{ .accessible_name = "Notes", .change = .to(.notes) });
        try root.label(.status_text, self.status, .{});
        try root.liveRegion(.polite);
        var list = try root.scroll(.list, .{ .height = .{ .px = 60 }, .width = .{ .px = 200 } });
        for (0..20) |i| try list.button(i, .{ .label = "Row", .activate = .ping });
    }

    pub fn onAction(self: *Form, act: Action) !void {
        switch (act) {
            .typed => |t| {
                self.text_len = @min(t.len, self.text.len);
                @memcpy(self.text[0..self.text_len], t[0..self.text_len]);
            },
            .picked => |i| self.size = i,
            else => {},
        }
        try self.rev.set(try self.rev.get() +% 1);
    }

    fn bump(self: *Form) !void {
        try self.rev.set(try self.rev.get() +% 1);
    }
};

fn nodeById(nodes: []const os.AccessNode, id: u64) ?os.AccessNode {
    for (nodes) |n| if (n.id == id) return n;
    return null;
}

test "a form field's caption names its control and its help describes it" {
    var h = try testing.Harness(Form).init(a, io, .init(500, 700));
    defer h.deinit();
    const field = try h.accessOf(.{ .root, .name_field, .control, .name });
    try expectEqualStrings("Name", field.name);
    try expectEqualStrings("As on your passport", field.description);
    const nodes = try h.accessTree();
    const caption = nodeById(nodes, field.labelled_by).?;
    try expectEqualStrings("Name", caption.name);
    try expectEqual(os.AccessRole.label, caption.role);
    try expectEqualStrings("As on your passport", nodeById(nodes, field.described_by).?.name);

    // A problem replaces the help, describes the field and is announced at once.
    h.app().problem = "Required";
    try h.app().bump();
    try h.frame();
    const after = try h.accessOf(.{ .root, .name_field, .control, .name });
    try expectEqualStrings("Required", after.description);
    const problem = nodeById(try h.accessTree(), (try h.accessOf(.{ .root, .name_field, .control, .name })).described_by).?;
    try expectEqual(os.AccessRole.alert, problem.role);
    try expectEqual(os.AccessNode.Live.assertive, problem.live);
    const said = h.rt.announcements.items;
    try expect(said.len >= 1);
    try expectEqualStrings("Required", said[said.len - 1].text);
    try expect(said[said.len - 1].urgent);
}

test "headings, sets and text areas say what they are" {
    var h = try testing.Harness(Form).init(a, io, .init(500, 700));
    defer h.deinit();
    const title = try h.accessOf(.{ .root, .title });
    try expectEqual(os.AccessRole.heading, title.role);
    try expectEqual(@as(u8, 2), title.level);
    const two = try h.accessOf(.{ .root, .group, .r2 });
    try expectEqual(@as(u32, 2), two.pos_in_set);
    try expectEqual(@as(u32, 3), two.set_size);
    const notes = try h.accessOf(.{ .root, .notes });
    try expect(notes.states.multi_line);
    try expect(!(try h.accessOf(.{ .root, .name_field, .control, .name })).states.multi_line);

    // Options of an open list are numbered among themselves.
    try h.click(.{ .root, .size });
    var options: u32 = 0;
    for (try h.accessTree()) |n| if (n.role == .option) {
        options += 1;
        try expectEqual(options, n.pos_in_set);
        try expectEqual(@as(u32, 3), n.set_size);
    };
    try expectEqual(@as(u32, 3), options);
}

test "a live region is read out when its text changes, not when the window opens" {
    var h = try testing.Harness(Form).init(a, io, .init(500, 700));
    defer h.deinit();
    try expectEqual(@as(usize, 0), h.rt.announcements.items.len);
    h.app().status = "Saved";
    try h.app().bump();
    try h.frame();
    const said = h.rt.announcements.items;
    try expectEqual(@as(usize, 1), said.len);
    try expectEqualStrings("Saved", said[0].text);
    try expect(!said[0].urgent);
    // Ui.announce queues text directly.
    h.app().ui.?.announce("Upload finished", true);
    try h.frame();
    try expectEqualStrings("Upload finished", h.rt.announcements.items[1].text);
}

test "bounds follow scrolling" {
    var h = try testing.Harness(Form).init(a, io, .init(500, 700));
    defer h.deinit();
    const before = (try h.accessOf(.{ .root, .list, 3 })).bounds;
    const stamp = h.rt.accessStamp();
    try h.scroll(.{ .root, .list }, 1);
    try h.frame();
    const after = (try h.accessOf(.{ .root, .list, 3 })).bounds;
    try expect(after.y < before.y);
    try expectEqual(before.x, after.x);
    try expect(h.rt.accessStamp() != stamp);
    const r = try h.rectOf(.{ .root, .list, 3 });
    try expectEqual(r.origin.y, after.y);
}

test "assistive technologies edit text, move the caret and select" {
    var h = try testing.Harness(Form).init(a, io, .init(500, 700));
    defer h.deinit();
    const path = .{ .root, .name_field, .control, .name };
    try h.click(path);
    const id = runtime_mod.accessId(try h.find(path));
    const Req = os.AccessRequest.Action;
    const send = struct {
        fn f(hh: anytype, node: u64, action: Req) !void {
            const verdict = try hh.rt.handleAccessibilityRequest(.{ .node = node, .snapshot = hh.rt.host.a11y.snapshot_version, .action = action });
            try expectEqual(ui.accessibility_bridge.A11yActionResult.accepted, verdict);
            try hh.frame();
        }
    }.f;
    try send(&h, id, .{ .set_text = "hello world" });
    try expectEqualStrings("hello world", h.app().text[0..h.app().text_len]);
    // The text is the field's value; its name stays the caption's.
    try expectEqualStrings("Name", (try h.accessOf(path)).name);
    try send(&h, id, .{ .insert_text = .{ .offset = 5, .text = "," } });
    try expectEqualStrings("hello, world", try h.textOf(path));
    try send(&h, id, .{ .delete_text = .{ .start = 0, .end = 7 } });
    try expectEqualStrings("world", h.app().text[0..h.app().text_len]);
    try send(&h, id, .{ .set_caret = 2 });
    var n = try h.accessOf(path);
    try expectEqual(@as(u32, 2), n.text.?.caret);
    try send(&h, id, .{ .set_selection = .{ .start = 1, .end = 4 } });
    n = try h.accessOf(path);
    try expectEqual(@as(u32, 1), n.text.?.selection_start);
    try expectEqual(@as(u32, 4), n.text.?.selection_end);
    // Copy and paste go through the field's own clipboard.
    try send(&h, id, .{ .copy_text = .{ .start = 0, .end = 3 } });
    try send(&h, id, .{ .paste_text = 5 });
    try expectEqualStrings("worldwor", h.app().text[0..h.app().text_len]);
    try send(&h, id, .{ .cut_text = .{ .start = 5, .end = 8 } });
    try expectEqualStrings("world", h.app().text[0..h.app().text_len]);
    // A stale snapshot is refused.
    try expectEqual(ui.accessibility_bridge.A11yActionResult.stale_snapshot, try h.rt.handleAccessibilityRequest(.{ .node = id, .snapshot = 1, .action = .{ .set_text = "x" } }));
}

const Choosing = struct {
    pub const Action = union(enum) { typed: []const u8, chose: usize };
    rev: reactive.Cell(u32),
    text: [32]u8 = undefined,
    text_len: usize = 0,

    pub fn init(graph: *reactive.Graph) !Choosing {
        return .{ .rev = try reactive.Cell(u32).create(graph, 0) };
    }

    pub fn view(self: *Choosing, v: *View(Action)) !void {
        _ = try v.read(self.rev);
        var root = try v.column(.root, .{ .padding = .all(8), .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        const opts: []const []const u8 = if (self.text_len > 0) &.{ "Oslo", "Osaka", "Ottawa" } else &.{};
        try root.autocomplete(.city, .{ .options = opts, .value = self.text[0..self.text_len], .change = .to(.typed), .choose = .to(.chose), .accessible_name = "City" });
    }

    pub fn onAction(self: *Choosing, act: Action) !void {
        if (act == .typed) {
            self.text_len = @min(act.typed.len, self.text.len);
            @memcpy(self.text[0..self.text_len], act.typed[0..self.text_len]);
        }
        try self.rev.set(try self.rev.get() +% 1);
    }
};

test "an open autocomplete points readers at its marked row" {
    var h = try testing.Harness(Choosing).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.click(.{ .root, .city });
    try expectEqual(@as(u64, 0), (try h.accessOf(.{ .root, .city })).active_descendant);
    try h.typeText("O");
    var field = try h.accessOf(.{ .root, .city });
    try expectEqual(runtime_mod.accessId(try h.find(.{ .root, 0 })), field.active_descendant);
    try h.key(.arrow_down, .{});
    field = try h.accessOf(.{ .root, .city });
    try expectEqual(runtime_mod.accessId(try h.find(.{ .root, 1 })), field.active_descendant);
    try h.key(.escape, .{});
    try expectEqual(@as(u64, 0), (try h.accessOf(.{ .root, .city })).active_descendant);
}

const Files = struct {
    pub const Action = union(enum) { open: usize };
    pub fn init(_: *reactive.Graph) !Files {
        return .{};
    }

    fn row(_: *Files, v: *View(Action), i: usize) anyerror!void {
        var r = try v.tableRow(i, .{ .columns = &.{ .{ .title = "Name" }, .{ .title = "Size" } }, .index = i, .activate = .{ .open = i }, .selected = i == 2 });
        try r.text("file");
        try r.text("1 KB");
    }

    pub fn view(self: *Files, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        try root.table(.files, .{ .columns = &.{ .{ .title = "Name" }, .{ .title = "Size" } }, .count = 500, .accessible_name = "Files" }, self, row);
    }

    pub fn onAction(_: *Files, _: Action) !void {}
};

test "a table's rows know their place among rows not built, and layout groups stay out" {
    var h = try testing.Harness(Files).init(a, io, .init(400, 300));
    defer h.deinit();
    const nodes = try h.accessTree();
    var rows: usize = 0;
    var table_id: u64 = 0;
    for (nodes) |n| {
        // Plain rows and columns and the row's inner box are not published.
        try expect(n.role != .group and n.role != .unknown);
        if (n.role == .table) {
            table_id = n.id;
            try expectEqual(@as(u32, 500), n.set_size);
        }
        if (n.role == .table_row and n.pos_in_set > 0 and n.set_size == 500) {
            rows += 1;
            try expectEqual(table_id, n.parent);
        }
        // Cells hang straight off their row.
        if (n.role == .table_cell) try expectEqual(os.AccessRole.table_row, nodeById(nodes, n.parent).?.role);
    }
    try expect(rows >= 3 and rows < 500);
    const third = try h.accessOf(.{ .root, .files, 2 });
    try expectEqual(@as(u32, 3), third.pos_in_set);
    try expect(third.states.selected);
}

const Nested = struct {
    pub const Action = union(enum) { none };

    pub fn init(_: *reactive.Graph) !Nested {
        return .{};
    }

    pub fn view(_: *Nested, v: *ui.View(Action)) !void {
        var tree = try v.tree(.files, .{ .accessible_name = "Files" });
        if (try tree.treeItem(.src, .{ .label = "src", .expandable = true, .initially_open = true })) |u| {
            var under = u;
            for (0..3) |i| _ = try under.treeItem(i, .{ .label = "file" });
        }
        _ = try tree.treeItem(.readme, .{ .label = "README" });
    }

    pub fn onAction(_: *Nested, _: Action) !void {}
};

test "tree items count within their own level" {
    var h = try testing.Harness(Nested).init(a, io, .init(300, 300));
    defer h.deinit();
    const want = [_][2]u32{ .{ 1, 2 }, .{ 1, 3 }, .{ 2, 3 }, .{ 3, 3 }, .{ 2, 2 } };
    var at: usize = 0;
    for (try h.accessTree()) |n| if (n.role == .tree_item) {
        try expectEqual(want[at], [2]u32{ n.pos_in_set, n.set_size });
        at += 1;
    };
    try expectEqual(want.len, at);
}
