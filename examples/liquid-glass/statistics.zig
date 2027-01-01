//! Income beside spending, a bar for each month.
const std = @import("std");
const z = @import("zer0");
const s = z.style;
const fx = @import("../shaders/effects.zig");
const parts = @import("parts.zig");
const springsAt = @import("chart.zig").springsAt;
const Showcase = @import("../liquid-glass.zig").Showcase;
const UI = Showcase.UI;

/// How much of each bar is income.
const shares = [parts.ranges.len][6]f32{
    .{ 0.44, 0.52, 0.38, 0.88, 0.62, 0.46 },
    .{ 0.48, 0.54, 0.36, 0.94, 0.70, 0.48 },
    .{ 0.60, 0.42, 0.50, 0.86, 0.56, 0.64 },
    .{ 0.52, 0.64, 0.46, 0.90, 0.58, 0.52 },
    .{ 0.66, 0.58, 0.48, 0.92, 0.74, 0.62 },
};
const changes = [6][]const u8{ "+5%", "-5%", "-5%", "+8%", "+5%", "+5%" };
const sums = [6][]const u8{ "$74.20", "$86.50", "$62.10", "$108.00", "$94.40", "$79.80" };

pub const State = struct {
    range: usize = 1,
    month: usize = 3,
    income: [6]fx.Spring = springsAt(shares[1]),
};

const bar_height = 116;

pub fn view(ui: *UI, state: *const State) UI.Node {
    return ui.col(.{ .style = s.fill().px(3.5).py(4), .children = &.{
        ui.text(.{
            .value = "Statistic Overview",
            .heading = 2,
            .style = s.textPx(21).font(.medium),
        }),
        ui.text(.{
            .value = "Nov 1, 2024 - Nov 30, 2024",
            .style = s.text(.sm).fg(.muted),
        }),
        ranges(ui, state),
        bars(ui, state),
        legend(ui),
    } });
}

fn ranges(ui: *UI, state: *const State) UI.Node {
    var row = ui.beginRow(.{ .style = s.hPx(44).gapPx(2).items(.center) });
    for (parts.ranges, 0..) |name, i| row.append(parts.choice(ui, .{
        .label = name,
        .selected = i == state.range,
        .onClick = ui.bind(pickRange, i),
        .style = s.wPx(28).fg(.muted).hover(s.fg(.text)),
        .chosen = parts.well.fg(.text),
    }));
    row.append(ui.spacer());
    row.append(parts.date(ui, "Aug 2024", .{}));
    return row.end();
}

fn bars(ui: *UI, state: *const State) UI.Node {
    var row = ui.beginRow(.{ .style = s.mt(2).justify(.between) });
    for (parts.months, 0..) |name, i| row.append(ui.button(.{
        .label = ui.fmt("{s}, {s}", .{ name, sums[i] }),
        .variant = .bare,
        .selected = i == state.month,
        .onClick = ui.bind(pickMonth, i),
        .style = s.hover(s.opacity(0.9)),
        .content = ui.col(.{ .style = s.gap(1.5).items(.center), .children = &.{
            if (i == state.month) whole(ui, sums[i]) else split(ui, state, i),
            ui.text(.{ .value = name, .style = nameStyle(i == state.month) }),
        } }),
    }));
    return row.end();
}

fn nameStyle(chosen: bool) z.Style {
    const style = s.text(.xs);
    return if (chosen) style.font(.semibold) else style.fg(.muted);
}

const bar = s.wPx(36).roundedPx(18);

/// The month that is chosen is white, with its sum above it.
fn whole(ui: *UI, sum: []const u8) UI.Node {
    return ui.stack(.{ .style = bar.hPx(bar_height).bg(.text), .children = &.{
        badge(ui, sum, s.absolute(.{ .left = -11, .top = -14 }).wPx(58).hPx(22)),
    } });
}

fn split(ui: *UI, state: *const State, i: usize) UI.Node {
    const income = @max(28, bar_height * state.income[i].value);
    const color: z.ThemeColor = if (i == 1 or i == 2) .secondary else .primary;
    return ui.stack(.{ .style = s.wPx(36).hPx(bar_height), .children = &.{
        ui.box(.{ .style = bar.absolute(.{ .top = 0 }).hPx(income).bg(color) }),
        ui.box(.{
            .style = parts.well.with(bar).absolute(.{ .bottom = 0 })
                .hPx(@max(28, bar_height - income)),
        }),
        badge(ui, changes[i], s.absolute(.{ .left = 2, .top = income - 8 }).wPx(32).hPx(16)),
    } });
}

fn badge(ui: *UI, words: []const u8, place: z.Style) UI.Node {
    return ui.box(.{
        .style = place.center().rounded(.full).bg(.surface).borderPx(1)
            .border(.border),
        .children = &.{ui.text(.{
            .value = words,
            .style = s.textPx(9.5).font(.semibold).fg(.text),
        })},
    });
}

fn legend(ui: *UI) UI.Node {
    const pill = ui.row(.{
        .style = parts.well.hPx(24).px(2.5).gap(1.5).rounded(.full)
            .items(.center).text(.xs),
        .children = &.{
            ui.box(.{ .style = s.size(1.5).rounded(.full).bg(.primary) }),
            ui.text(.{ .value = "Income" }),
            ui.box(.{ .style = s.size(1.5).ml(1).rounded(.full).bg(.text) }),
            ui.text(.{ .value = "Spending", .style = s.fg(.muted) }),
        },
    });
    return ui.row(.{ .style = s.mt(2).justify(.center), .children = &.{pill} });
}

// ---- what can happen ----

fn pickRange(self: *Showcase, which: usize) void {
    self.statistics.range = which;
    for (&self.statistics.income, shares[which]) |*share, value| share.target = value;
    self.stir();
}

fn pickMonth(self: *Showcase, which: usize) void {
    self.statistics.month = which;
    self.stir();
}
