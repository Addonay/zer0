//! Building a page out of pieces of your own (`zig build run-composition`). A
//! piece is a function that returns a node; one that keeps state of its own is
//! a struct with a `view`. Here: a titled section, a caret readout and a field
//! that can hide what is typed.
const Composition = struct {
    const UI = z.UI(Composition);

    name: z.TextBuffer(64) = .init("editable"),
    notes: z.TextBuffer(1024) = .init("more than\none line"),
    in_name: z.Caret = start,
    in_notes: z.Caret = start,
    password: SecretField = .{ .label = "Password" },
    pin: SecretField = .{ .label = "Pin" },

    const start: z.Caret = .{ .caret = 0, .anchor = 0, .line = 1, .column = 1 };

    pub fn view(self: *const Composition, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().p(6).gap(5.5), .children = &.{
            section(ui, "A field, and where its caret is", &.{beside(
                ui,
                ui.input(.{
                    .label = "Name",
                    .value = self.name.text(),
                    .onChange = rename,
                    .onCaret = moveInName,
                    .style = s.w(70),
                }),
                self.in_name,
            )}),
            section(ui, "Two of the same piece, each with its own state", &.{
                ui.component(&self.password),
                ui.component(&self.pin),
            }),
            section(ui, "The same readout beside a text area", &.{beside(
                ui,
                ui.textArea(.{
                    .label = "Notes",
                    .value = self.notes.text(),
                    .rows = 3,
                    .onChange = write,
                    .onCaret = moveInNotes,
                    .style = s.w(70),
                }),
                self.in_notes,
            )}),
        } });
    }

    /// A title with things under it.
    fn section(ui: *UI, title: []const u8, children: []const UI.Node) UI.Node {
        return ui.col(.{ .style = s.gap(2), .children = &.{
            ui.text(.{ .value = title, .style = s.text(.sm).fg(.muted) }),
            ui.col(.{ .style = s.gap(2), .children = children }),
        } });
    }

    fn beside(ui: *UI, field: UI.Node, caret: z.Caret) UI.Node {
        return ui.row(.{ .style = s.gap(3).items(.center), .children = &.{
            field,
            ui.text(.{
                .value = ui.fmt("line {d}, column {d}", .{ caret.line, caret.column }),
                .style = s.text(.sm).fg(.muted),
            }),
        } });
    }

    fn rename(self: *Composition, text: []const u8) void {
        self.name.set(text);
    }

    fn write(self: *Composition, text: []const u8) void {
        self.notes.set(text);
    }

    fn moveInName(self: *Composition, caret: z.Caret) void {
        self.in_name = caret;
    }

    fn moveInNotes(self: *Composition, caret: z.Caret) void {
        self.in_notes = caret;
    }
};

/// Whether the text is hidden is known here, and not in the app.
const SecretField = struct {
    const UI = z.UI(SecretField);

    label: []const u8,
    hidden: bool = true,
    text: z.TextBuffer(64) = .{},

    pub fn view(self: *const SecretField, ui: *UI) UI.Node {
        return ui.row(.{ .style = s.gap(2), .children = &.{
            ui.input(.{
                .label = self.label,
                .placeholder = self.label,
                .value = self.text.text(),
                .password = self.hidden,
                .onChange = change,
                .style = s.w(50),
            }),
            ui.button(.{
                .label = if (self.hidden) "Show" else "Hide",
                .variant = .ghost,
                .onClick = flip,
            }),
        } });
    }

    fn change(self: *SecretField, text: []const u8) void {
        self.text.set(text);
    }

    fn flip(self: *SecretField) void {
        self.hidden = !self.hidden;
    }
};

test "each secret field has its own state" {
    var page: Composition = .{};
    page.password.flip();
    try std.testing.expect(!page.password.hidden);
    try std.testing.expect(page.pin.hidden);
}
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-composition" });
    defer app.deinit();

    var composition: Composition = .{};
    _ = try app.open(&composition, .{ .title = "Composition", .width = 520, .height = 440 });
    try app.run();
}
