//! Building a page out of pieces of your own (`zig build run-composition`). A
//! piece is a function that takes a `View`; one that keeps state of its own
//! is a `component`. Here: a titled section, a caret readout and a field that
//! can hide what is typed.
const std = @import("std");
const zer0 = @import("zer0");

const Composition = struct {
    pub const Action = union(enum) {
        caret_name: zer0.TextCaret,
        caret_notes: zer0.TextCaret,
        flip: zer0.Cell(bool),
    };
    const View = zer0.View(Action);

    name: zer0.Cell(zer0.TextCaret),
    notes: zer0.Cell(zer0.TextCaret),

    pub fn init(graph: *zer0.Graph) !Composition {
        const start: zer0.TextCaret = .{ .caret = 0, .anchor = 0, .line = 1, .column = 1 };
        return .{ .name = try .create(graph, start), .notes = try .create(graph, start) };
    }

    pub fn view(self: *Composition, v: *View) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 22 });

        var fields = try section(&page, .fields, "A field, and where its caret is");
        var row = try fields.row(.row, .{ .gap = 12, .align_items = .center });
        try row.textField(.name, .{ .initial_text = "editable", .accessible_name = "Name", .width = .{ .px = 280 }, .caret = .to(.caret_name) });
        try row.scope(.readout, .{}, &self.name, caretReadout);

        var secrets = try section(&page, .secrets, "Two of the same piece, each with its own state");
        try secrets.component(.password, .{}, self, secretField);
        try secrets.component(.pin, .{}, self, secretField);

        var areas = try section(&page, .areas, "The same readout beside a text area");
        var below = try areas.row(.row, .{ .gap = 12, .align_items = .start });
        try below.textArea(.notes, .{ .initial_text = "more than\none line", .accessible_name = "Notes", .rows = 3, .width = .{ .px = 280 }, .caret = .to(.caret_notes) });
        try below.scope(.readout, .{}, &self.notes, caretReadout);
    }

    /// A title with room under it, which it returns.
    fn section(parent: *View, key: anytype, title: []const u8) !View {
        var box = try parent.column(key, .{ .gap = 8 });
        try box.label(.title, title, .{ .font_size = 13, .color = .theme(.muted) });
        return box.column(.body, .{ .gap = 8 });
    }

    /// Reads its cell in a scope, so moving the caret builds only this again.
    fn caretReadout(cell: *zer0.Cell(zer0.TextCaret), v: *View) anyerror!void {
        const caret = try v.read(cell.*);
        var buf: [32]u8 = undefined;
        try v.label(.at, try std.fmt.bufPrint(&buf, "line {d}, column {d}", .{ caret.line, caret.column }), .{ .font_size = 13, .color = .theme(.muted) });
    }

    /// Whether the text is hidden is remembered here, not in the app.
    fn secretField(_: *Composition, v: *View, owner: zer0.Owner) anyerror!void {
        const hidden = try owner.remember(.hidden, bool, true);
        const hide = try v.read(hidden);
        var row = try v.row(.row, .{ .gap = 8 });
        try row.textField(.field, .{ .password = hide, .placeholder = "Secret", .accessible_name = "Secret", .width = .{ .px = 200 } });
        try row.button(.flip, .{ .label = if (hide) "Show" else "Hide", .variant = .quiet, .activate = .{ .flip = hidden } });
    }

    pub fn onAction(self: *Composition, act: Action) !void {
        switch (act) {
            .caret_name => |c| try self.name.set(c),
            .caret_notes => |c| try self.notes.set(c),
            .flip => |cell| try cell.set(!try cell.get()),
        }
    }
};

pub const main = zer0.entry(Composition, .{ .title = "Composition", .app_id = "zer0-composition", .width = 520, .height = 440 });

test "each secret field has its own state" {
    var h = try zer0.testing.Harness(Composition).init(std.testing.allocator, std.testing.io, .init(520, 440));
    defer h.deinit();
    try h.click(.{ .password, .flip });
    try std.testing.expectEqualStrings("Hide", try h.textOf(.{ .password, .flip }));
    try std.testing.expectEqualStrings("Show", try h.textOf(.{ .pin, .flip }));
}
