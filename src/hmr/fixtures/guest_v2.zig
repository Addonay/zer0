//! Hot reload fixture: the same fields, with another view and other sums.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();
    var fixture: Fixture = .{ .gpa = init.gpa, .note = try init.gpa.dupe(u8, "init-v2") };
    defer init.gpa.free(fixture.note);
    _ = try app.open(&fixture, .{ .title = "Hot reload fixture", .width = 480, .height = 360 });
    try app.run();
}

const Fixture = struct {
    const UI = z.UI(Fixture);
    pub const Key = enum {
        banner,
        count,
        derived,
        note,
        increment,
        editor,
        scroller,
    };

    gpa: std.mem.Allocator,
    /// On the heap, so that it is only kept because `saveState` says so.
    note: []u8,
    count: i64 = 5,
    unused: bool = true,
    text: z.TextBuffer(64) = .init("seed"),

    pub fn view(self: *const Fixture, ui: *UI) UI.Node {
        var rows = ui.beginScroll(.{ .key = .scroller, .style = s.w(60).h(20).gap(1) });
        for (0..12) |i| {
            rows.append(ui.text(.{ .value = ui.fmt("Row {d}", .{i}), .style = s.rigid() }));
        }
        return ui.col(.{ .style = s.fill().p(3).gap(2), .children = &.{
            ui.text(.{ .key = .banner, .value = "v2-hot-reloaded" }),
            ui.text(.{ .key = .count, .value = ui.fmt("{d}", .{self.count}) }),
            ui.text(.{ .key = .derived, .value = ui.fmt("{d}", .{self.count * 3}) }),
            ui.text(.{ .key = .note, .value = self.note }),
            ui.button(.{ .key = .increment, .label = "Increment", .onClick = increment }),
            ui.input(.{
                .key = .editor,
                .label = "Note",
                .value = self.text.text(),
                .onChange = write,
            }),
            rows.end(),
        } });
    }

    fn increment(self: *Fixture) void {
        self.count += 10;
    }

    fn write(self: *Fixture, text: []const u8) void {
        self.text.set(text);
        const copy = self.gpa.dupe(u8, text) catch return;
        self.gpa.free(self.note);
        self.note = copy;
    }

    pub fn saveState(self: *Fixture, to: *z.StateWriter) !void {
        try to.putBytes("note", self.note);
    }

    pub fn loadState(self: *Fixture, from: *const z.StateReader) !void {
        const copy = try self.gpa.dupe(u8, from.getBytes("note") orelse return);
        self.gpa.free(self.note);
        self.note = copy;
    }
};
