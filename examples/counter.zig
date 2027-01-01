//! A counter (`zig build run-counter`). `zig build dev-counter` runs it and
//! reloads it whenever this file is saved, and the count stays.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-counter" });
    defer app.deinit();

    var counter: Counter = .{};
    _ = try app.open(&counter, .{ .title = "Counter", .width = 480, .height = 360 });
    try app.run();
}

const Counter = struct {
    const UI = z.UI(Counter);

    count: i64 = 0,

    pub fn view(self: *const Counter, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center(),
            .children = &.{ui.col(.{
                .style = s.p(7).gap(5).items(.center).rounded(.xl2)
                    .bg(.surface).border(.border).shadow(.lg),
                .children = &.{
                    ui.text(.{
                        .value = "Counter",
                        .heading = 1,
                        .style = s.text(.xl2).font(.semibold),
                    }),
                    ui.text(.{
                        .value = "Tab to focus · Space or Enter to press",
                        .style = s.text(.sm).fg(.muted),
                    }),
                    ui.number(.{
                        .value = self.count,
                        .style = s.textPx(56).tabular(),
                    }),
                    self.controls(ui),
                },
            })},
        });
    }

    fn controls(self: *const Counter, ui: *UI) UI.Node {
        return ui.row(.{ .style = s.gap(3), .children = &.{
            ui.iconButton(.{
                .icon = .minus,
                .label = "Less",
                .variant = .secondary,
                .size = .lg,
                .onClick = decrement,
            }),
            ui.iconButton(.{
                .icon = .plus,
                .label = "More",
                .variant = .primary,
                .size = .lg,
                .onClick = increment,
            }),
            ui.button(.{
                .label = "Reset",
                .variant = .ghost,
                .size = .lg,
                .enabled = self.count != 0,
                .onClick = reset,
            }),
        } });
    }

    fn increment(self: *Counter) void {
        self.count += 1;
    }

    fn decrement(self: *Counter) void {
        self.count -= 1;
    }

    fn reset(self: *Counter) void {
        self.count = 0;
    }
};
