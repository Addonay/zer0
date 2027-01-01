//! What came in from month to month, with one month marked.
const std = @import("std");
const z = @import("zer0");
const s = z.style;
const fx = @import("../shaders/effects.zig");
const parts = @import("parts.zig");
const Showcase = @import("../liquid-glass.zig").Showcase;
const UI = Showcase.UI;

const curves = [parts.ranges.len][6]f32{
    .{ 0.42, 0.58, 0.36, 0.60, 0.52, 0.74 },
    .{ 0.56, 0.44, 0.40, 0.60, 0.68, 0.80 },
    .{ 0.34, 0.52, 0.66, 0.58, 0.78, 0.66 },
    .{ 0.48, 0.36, 0.55, 0.72, 0.60, 0.84 },
    .{ 0.28, 0.44, 0.52, 0.68, 0.76, 0.86 },
};

pub const State = struct {
    range: usize = 1,
    month: usize = 3,
    /// Where the mark is, between months while it moves.
    marked: fx.Spring = .at(3),
    points: [6]fx.Spring = springsAt(curves[1]),

    /// A point on the line, in the canvas.
    fn place(self: *const State, i: usize) z.Point {
        return .init(left + step * @as(f32, @floatFromInt(i)), heightOf(self.points[i].value));
    }

    /// The value at the mark.
    fn value(self: *const State) f32 {
        const at = fx.clamp(self.marked.value, 0, 5);
        const i: usize = @min(@as(usize, @intFromFloat(at)), 4);
        const t = at - @as(f32, @floatFromInt(i));
        return fx.mix(self.points[i].value, self.points[i + 1].value, t);
    }
};

pub fn springsAt(values: [6]f32) [6]fx.Spring {
    var out: [6]fx.Spring = undefined;
    for (&out, values) |*spring, value| spring.* = .at(value);
    return out;
}

// Where things are in the card.
const left: f32 = 56;
const step: f32 = 37;

fn heightOf(value: f32) f32 {
    return 196 - 112 * value;
}

pub fn view(ui: *UI, self: *const Showcase) UI.Node {
    const state = &self.chart;
    return ui.stack(.{ .style = s.fill().fg(parts.ink), .children = &.{
        ui.canvas(.{
            .alt = "Income from January to June",
            .data = state,
            .paint = paint,
            .style = s.fill(),
        }),
        top(ui, state),
        scale(ui),
        months(ui, state),
        tooltip(ui, self),
    } });
}

fn top(ui: *UI, state: *const State) UI.Node {
    var row = ui.beginRow(.{
        .style = s.absolute(.{ .left = 12, .right = 12, .top = 14 }).gapPx(2).items(.center),
    });
    for (parts.ranges, 0..) |name, i| row.append(parts.choice(ui, .{
        .label = name,
        .selected = i == state.range,
        .onClick = ui.bind(pickRange, i),
        .style = s.wPx(28).fg(parts.ink).font(.medium),
        .chosen = s.bg(.hex(0xffffff)),
    }));
    row.append(ui.spacer());
    row.append(parts.date(ui, "Jun 2023", s.bg(.hex(0xffffff)).rounded(.full)));
    return row.end();
}

fn scale(ui: *UI) UI.Node {
    var col = ui.beginCol(.{
        .style = s.absolute(.{ .left = 14, .top = 66 }).gapPx(16).text(.xs).font(.medium),
    });
    for ([_][]const u8{ "$50+", "$40", "$30", "$20", "$10" }) |words| {
        col.append(ui.text(.{ .value = words, .style = s.hPx(15) }));
    }
    return col.end();
}

/// The name of a month, and everything above it, marks the month.
fn months(ui: *UI, state: *const State) UI.Node {
    var row = ui.beginRow(.{
        .style = s.absolute(.{ .left = left - step / 2, .top = 60 }).wPx(step * 6).hPx(172),
    });
    for (parts.months, 0..) |name, i| row.append(ui.button(.{
        .label = name,
        .variant = .bare,
        .selected = i == state.month,
        .onClick = ui.bind(pickMonth, i),
        .style = s.wPx(step).hFull(),
        .content = ui.text(.{
            .value = name,
            .style = s.absolute(.{ .left = 0, .right = 0, .bottom = 4 }).textCenter()
                .text(.xs).font(if (i == state.month) .bold else .medium),
        }),
    }));
    return row.end();
}

fn tooltip(ui: *UI, self: *const Showcase) UI.Node {
    const value = self.chart.value();
    const dollars: u32 = @intFromFloat(@round(12_000 + 19_042 * value));
    const middle = left + step * self.chart.marked.value;
    return ui.box(.{
        .style = s.absolute(.{
            .left = fx.clamp(middle - 32, 42, 190),
            .top = @max(52, heightOf(value) - 56),
        }).wPx(64).hPx(28).roundedPx(11).center().bg(.hex(0xffffff))
            .shadowWith(.{ .y = 3, .blur = 10, .color = 0x00000033 }),
        .pointer = .{ .pass_on = true },
        .children = &.{ui.text(.{
            .value = ui.fmt("{s}{d},{d:0>3}", .{
                self.calculator.symbol(), dollars / 1000, dollars % 1000,
            }),
            .style = s.text(.xs).font(.semibold),
        })},
    });
}

fn paint(canvas: *z.Canvas, state: *const State) void {
    const ink: z.Color = .hex(0x111216);
    const middle: z.Point = .init(
        left + step * state.marked.value,
        heightOf(state.value()),
    );
    canvas.rect(.{
        .bounds = .init(middle.x - 14, middle.y - 30, 28, 196 - middle.y + 30),
        .radius = 6,
        .fill = .vertical(&.{
            .{ 0, ink.withAlpha(0.3) },
            .{ 1, ink.withAlpha(0) },
        }),
    });
    var line = canvas.path();
    line.moveTo(state.place(0).x, state.place(0).y);
    for (0..5) |i| {
        // As steep at each month as the line between the months beside it.
        const from = state.place(i);
        const to = state.place(i + 1);
        const before = state.place(i -| 1);
        const after = state.place(@min(i + 2, 5));
        line.cubicTo(
            from.x + step / 3,
            from.y + (to.y - before.y) / 6,
            to.x - step / 3,
            to.y - (after.y - from.y) / 6,
            to.x,
            to.y,
        );
    }
    line.stroke(.{ .color = ink, .width = 2, .cap = .round });
    canvas.circle(.{ .center = middle, .radius = 5, .fill = .solid(ink) });
}

// ---- what can happen ----

fn pickRange(self: *Showcase, which: usize) void {
    self.chart.range = which;
    for (&self.chart.points, curves[which]) |*point, value| point.target = value;
    self.stir();
}

fn pickMonth(self: *Showcase, which: usize) void {
    self.chart.month = which;
    self.chart.marked.target = @floatFromInt(which);
    self.stir();
}
