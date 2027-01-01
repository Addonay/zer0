//! Every kind of motion in one window (`zig build run-motion-lab`).
//!
//! - Toggle: the card follows a spring in size, colour and opacity.
//! - Shuffle, Add and Remove: rows glide to their places, come in as a wave
//!   and leave to the side.
//! - Open: the small picture flies into the large one.
//! - Play: a few movements one after the other.
//! - Burst: dots from a fountain.
//! - The sheet on the right is thrown between three stops, and the arrow keys
//!   move it too. The long list rests on a row.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-motion-lab" });
    defer app.deinit();

    var lab: Lab = .{};
    _ = try app.open(&lab, .{ .title = "Motion", .width = 760, .height = 640 });
    try app.run();
}

const cool: z.ThemeColor = .hex(0x5b8def);
const warm: z.ThemeColor = .hex(0xef8a5b);

const Lab = struct {
    pub const Key = union(enum) { card, sparks, row: usize };
    const UI = z.UI(Lab);

    window: ?*z.Window = null,
    big: bool = false,
    turned: usize = 0,
    rows: usize = 4,
    opened: bool = false,
    stop: u8 = 0,

    pub fn onOpen(self: *Lab, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(self: *const Lab, ui: *UI) UI.Node {
        return ui.row(.{ .style = s.fill().p(5).gap(5), .children = &.{
            ui.col(.{ .style = s.grow().gap(3.5), .children = &.{
                self.buttons(ui),
                self.card(ui),
                self.list(ui),
                self.stage(ui),
                long(ui),
            } }),
            self.sheet(ui),
        } });
    }

    fn buttons(self: *const Lab, ui: *UI) UI.Node {
        return ui.row(.{ .style = s.gap(2), .children = &.{
            ui.button(.{ .label = "Toggle", .onClick = toggle }),
            plain(ui, "Shuffle", shuffle),
            plain(ui, "Add", add),
            plain(ui, "Remove", remove),
            plain(ui, if (self.opened) "Close" else "Open", open),
            plain(ui, "Play", play),
            plain(ui, "Burst", burst),
        } });
    }

    fn plain(ui: *UI, label: []const u8, onClick: *const fn (*Lab) void) UI.Node {
        return ui.button(.{
            .label = label,
            .variant = .secondary,
            .onClick = onClick,
        });
    }

    /// What changes in the style is a movement.
    fn card(self: *const Lab, ui: *UI) UI.Node {
        const look = s.h(17.5).p(3.5).rounded(.xl).fg(.white);
        return ui.box(.{
            .key = .card,
            .style = if (self.big)
                look.wPx(360).bg(warm).scale(1.04)
            else
                look.wPx(220).bg(cool).opacity(0.75),
            .motion = .{ .animate = .{ .curve = .bouncy, .size = true } },
            .children = &.{ui.text(.{
                .value = if (self.big) "Big and warm" else "Small and cool",
            })},
        });
    }

    fn list(self: *const Lab, ui: *UI) UI.Node {
        var out = ui.beginCol(.{ .style = s.gap(1.5) });
        for (0..self.rows) |n| {
            const i = (n + self.turned) % self.rows;
            const enter: z.Enter = .{ .opacity = 0, .x = -20, .duration_ms = 220 };
            out.append(ui.row(.{
                .key = .{ .row = i },
                .style = s.h(7.5).px(2.5).items(.center).rounded(.md).bg(.surface),
                .motion = .{
                    .layout = .snappy,
                    .enter = enter.staggered(i, self.rows, .{ .step_ms = 40 }),
                    .exit = .{ .opacity = 0, .x = 30, .duration_ms = 240 },
                },
                .children = &.{ui.text(.{ .value = ui.fmt("Row {d}", .{i + 1}) })},
            }));
        }
        return out.end();
    }

    /// Boxes with the same `.shared` name are one box to the eye.
    fn stage(self: *const Lab, ui: *UI) UI.Node {
        const art: z.Motion = .{ .shared = "art" };
        return ui.row(.{ .style = s.hPx(140).gap(3).items(.start), .children = &.{
            if (self.opened) ui.box(.{
                .style = s.wPx(260).hPx(130).p(3.5).rounded(.xl2).bg(warm),
                .motion = art,
                .children = &.{ui.text(.{
                    .value = "The same picture",
                    .style = s.text(.lg).fg(.white),
                })},
            }) else ui.box(.{
                .style = s.size(12).rounded(.lg).bg(warm),
                .motion = art,
            }),
            ui.box(.{
                .style = s.size(4.5).rounded(.full).bg(cool),
                .motion = .{ .loop = .{
                    .channel = .scale,
                    .from = 0.7,
                    .to = 1.2,
                    .period_ms = 1200,
                    .wave = .sine,
                } },
            }),
            ui.particles(.{
                .key = .sparks,
                .rate = 0,
                .from = warm,
                .style = s.size(30),
            }),
        } });
    }

    fn long(ui: *UI) UI.Node {
        var items = ui.beginScroll(.{
            .style = s.grow().gap(1),
            .scrolling = .{ .motion = .{ .snap = .children } },
        });
        for (1..41) |n| items.append(ui.text(.{
            .value = ui.fmt("Item {d}", .{n}),
            .style = s.h(7),
        }));
        return items.end();
    }

    fn sheet(self: *const Lab, ui: *UI) UI.Node {
        return ui.box(.{
            .style = s.w(35).hFull().rounded(.xl).bg(.surface).clip(),
            .children = &.{ui.box(.{
                .label = "Sheet",
                .style = s.wFull().h(30).p(3).rounded(.xl).bg(cool).fg(.white),
                .motion = .{ .drag = .{
                    .axis = .y,
                    .min = 0,
                    .max = 260,
                    .stops = &.{ 0, 130, 260 },
                    .stop = self.stop,
                } },
                .onSettle = settle,
                .children = &.{ui.text(.{ .value = "Throw me" })},
            })},
        });
    }

    fn toggle(self: *Lab) void {
        self.big = !self.big;
    }

    fn shuffle(self: *Lab) void {
        self.turned += 1;
    }

    fn add(self: *Lab) void {
        self.rows = @min(self.rows + 1, 8);
    }

    fn remove(self: *Lab) void {
        self.rows -|= 1;
    }

    fn open(self: *Lab) void {
        self.opened = !self.opened;
    }

    fn settle(self: *Lab, stop: u8) void {
        self.stop = stop;
    }

    fn burst(self: *Lab) void {
        self.window.?.burst(.sparks, 40);
    }

    fn play(self: *Lab) void {
        _ = self.window.?.play(self, &.{
            .{ .key = .card, .channel = .rotation, .keyframes = &.{
                .{ .at_ms = 0, .value = 0, .ease = .out_cubic },
                .{ .at_ms = 120, .value = 0.08, .ease = .in_out_sine },
                .{ .at_ms = 260, .value = -0.08, .ease = .in_out_sine },
                .{ .at_ms = 400, .value = 0 },
            } },
            .{
                .key = .card,
                .channel = .translate_x,
                .to = 40,
                .curve = .snappy,
                .after_previous = true,
            },
            .{
                .key = .card,
                .channel = .translate_x,
                .to = 0,
                .curve = .gentle,
                .after_previous = true,
            },
        }, .{});
    }
};
