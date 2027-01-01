//! A panel fading in and out over other content (`zig build run-opacity`).
//! Opacity takes everything in the panel along: text, icons, shadows and
//! pictures.
const Opacity = struct {
    const UI = z.UI(Opacity);

    shown: bool = true,

    pub fn view(self: *const Opacity, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().p(6).gap(4), .children = &.{
            ui.button(.{
                .label = if (self.shown) "Fade out" else "Fade in",
                .onClick = toggle,
                .style = s.place(.start),
            }),
            ui.stack(.{
                .style = s.grow().wFull().center().rounded(.lg).bg(.hex(0x2a3350)),
                .children = &.{
                    ui.col(.{
                        .style = s.absolute(.{ .left = 0, .top = 0, .right = 0, .bottom = 0 })
                            .center(),
                        .children = &.{ui.text(.{
                            .value = "Behind the panel",
                            .style = s.textPx(50).font(.bold).fg(.hex(0x7f95e0)),
                        })},
                    }),
                    self.panel(ui),
                },
            }),
        } });
    }

    fn panel(self: *const Opacity, ui: *UI) UI.Node {
        var icons = ui.beginRow(.{ .style = s.gap(2.5) });
        for ([_]z.Icon{ .search, .calendar, .check, .copy, .refresh }) |icon| {
            icons.append(ui.iconWith(.{
                .icon = icon,
                .style = s.textPx(20).fg(.hex(0x3e63dd)),
            }));
        }
        return ui.col(.{
            .style = s.wPx(300).p(5).gap(2.5).rounded(.xl).bg(.hex(0xf4f5fa))
                .shadow(.xl).opacity(if (self.shown) 0.92 else 0),
            .motion = .{ .animate = .{ .curve = .{ .tween = .{
                .duration_ms = 700,
                .ease = .in_out_cubic,
            } } } },
            .children = &.{
                ui.text(.{ .value = "Everything fades together", .style = s.fg(.black) }),
                ui.image(.{
                    .src = .embed(@embedFile("assets/hills.png")),
                    .alt = "Hills",
                    .fit = .cover,
                    .style = s.wFull().hPx(150).rounded(.md),
                }),
                icons.end(),
            },
        });
    }

    fn toggle(self: *Opacity) void {
        self.shown = !self.shown;
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-opacity" });
    defer app.deinit();

    var opacity: Opacity = .{};
    _ = try app.open(&opacity, .{ .title = "Opacity", .width = 560, .height = 460 });
    try app.run();
}
