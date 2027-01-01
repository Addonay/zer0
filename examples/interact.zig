//! Scrolling and dragging (`zig build run-interact`). One list holds another,
//! and the wheel goes on in the outer one where the inner one ends. Tab
//! scrolls to what gets the focus. The handles can be dragged, and Escape puts
//! one back where it was.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-interact" });
    defer app.deinit();

    var interact: Interact = .{};
    _ = try app.open(&interact, .{
        .title = "Scroll and drag",
        .width = 520,
        .height = 480,
    });
    try app.run();
}

const Interact = struct {
    const UI = z.UI(Interact);

    picked: []const u8 = "Nothing",
    clicks: u32 = 0,
    outside: Handle = .{ .reach = 120 },
    inside: Handle = .{ .reach = 100 },

    pub fn view(self: *const Interact, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().p(5).gap(3.5),
            .children = &.{
                ui.row(.{ .style = s.gap(6).justify(.center), .children = &.{
                    fact(ui, "Picked", self.picked),
                    fact(ui, "Clicks", ui.fmt("{d}", .{self.clicks})),
                    fact(ui, "Dragged", ui.fmt("{d:.0}", .{self.outside.x})),
                } }),
                self.outerList(ui),
                track(ui, "Drag or click", self.outside.x, dragOutside),
            },
        });
    }

    fn fact(ui: *UI, name: []const u8, value: []const u8) UI.Node {
        return ui.col(.{ .style = s.w(28).items(.center), .children = &.{
            ui.text(.{ .value = name, .style = s.text(.xs).fg(.muted) }),
            ui.text(.{ .value = value, .style = s.text(.xl2).tabular() }),
        } });
    }

    fn outerList(self: *const Interact, ui: *UI) UI.Node {
        const names = [_][]const u8{
            "Item 1", "Item 2", "Item 3", "Item 4",
            "Item 5", "Item 6", "Item 7", "Item 8",
        };
        var list = ui.beginScroll(.{
            .style = s.grow().p(2).gap(2).rounded(.lg).bg(.surface).border(.border),
        });
        for (names) |name| list.append(item(ui, name, .secondary));
        list.append(track(ui, "Drag in a list", self.inside.x, dragInside));
        list.append(innerList(ui));
        return list.end();
    }

    fn innerList(ui: *UI) UI.Node {
        var list = ui.beginScroll(.{
            .style = s.h(24).p(1.5).gap(1.5).rounded(.lg).bg(.background).border(.border),
        });
        for ([_][]const u8{ "Inner 1", "Inner 2", "Inner 3", "Inner 4" }) |name| {
            list.append(item(ui, name, .ghost));
        }
        return list.end();
    }

    fn item(ui: *UI, name: []const u8, variant: z.Variant) UI.Node {
        return ui.button(.{
            .label = name,
            .variant = variant,
            .onClick = ui.bind(pick, name),
            .style = s.wFull().rigid(),
        });
    }

    fn track(
        ui: *UI,
        label: []const u8,
        x: f32,
        onDrag: *const fn (*Interact, z.DragEvent) void,
    ) UI.Node {
        return ui.row(.{
            .style = s.h(14).center().rigid().rounded(.lg).bg(.background).border(.border),
            .children = &.{ui.button(.{
                .label = label,
                .onClick = click,
                .onDrag = onDrag,
                .style = s.offsetPx(x, 0).cursor(.grab),
            })},
        });
    }

    fn pick(self: *Interact, name: []const u8) void {
        self.picked = name;
    }

    fn click(self: *Interact) void {
        self.clicks += 1;
    }

    fn dragOutside(self: *Interact, drag: z.DragEvent) void {
        self.outside.apply(drag);
    }

    fn dragInside(self: *Interact, drag: z.DragEvent) void {
        self.inside.apply(drag);
    }
};

/// Something that moves to the side. A click that hardly moves is no drag.
const Handle = struct {
    reach: f32,
    x: f32 = 0,
    /// Where it was before the drag.
    start: f32 = 0,

    fn apply(self: *Handle, drag: z.DragEvent) void {
        switch (drag.phase) {
            .begin => self.start = self.x,
            .update => self.x = std.math.clamp(
                self.start + drag.total_dx,
                -self.reach,
                self.reach,
            ),
            .commit => {},
            .cancel => self.x = self.start,
        }
    }
};
