//! A month with two days picked. Each click moves the one picked first.
const z = @import("zer0");
const s = z.style;
const parts = @import("parts.zig");
const Showcase = @import("../liquid-glass.zig").Showcase;
const UI = Showcase.UI;

/// Of 2025, and the column that each begins in, from Monday.
const months = [_]struct { name: []const u8, days: u8, begins: u8 }{
    .{ .name = "August", .days = 31, .begins = 4 },
    .{ .name = "September", .days = 30, .begins = 0 },
    .{ .name = "October", .days = 31, .begins = 2 },
    .{ .name = "November", .days = 30, .begins = 5 },
};

pub const State = struct {
    month: usize = 1,
    picked: [2]u8 = .{ 16, 18 },
};

pub fn view(ui: *UI, state: *const State) UI.Node {
    return ui.col(.{ .style = s.fill().px(3).py(4), .children = &.{
        ui.row(.{ .style = s.hPx(32).pl(1).gap(2).items(.center), .children = &.{
            ui.text(.{
                .value = months[state.month].name,
                .style = s.text(.lg).font(.medium),
            }),
            ui.text(.{ .value = "2025", .style = s.grow().text(.base).fg(.muted) }),
            turn(ui, "Previous month", .chevron_left, months.len - 1),
            turn(ui, "Next month", .chevron_right, 1),
        } }),
        names(ui),
        days(ui, state),
    } });
}

fn turn(ui: *UI, label: []const u8, icon: z.Icon, by: usize) UI.Node {
    return ui.iconButton(.{
        .icon = icon,
        .label = label,
        .variant = .ghost,
        .size = .sm,
        .onClick = ui.bind(turnBy, by),
    });
}

fn names(ui: *UI) UI.Node {
    var row = ui.beginRow(.{ .style = s.hPx(36).gapPx(3).items(.center) });
    for ([_][]const u8{ "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }) |name| {
        row.append(ui.text(.{
            .value = name,
            .style = s.wPx(32).textCenter().text(.xs).font(.medium).fg(.muted),
        }));
    }
    return row.end();
}

fn days(ui: *UI, state: *const State) UI.Node {
    const month = months[state.month];
    var weeks = ui.beginCol(.{ .style = s.gapPx(3) });
    var at: u8 = 0;
    while (at < month.begins + month.days) {
        var week = ui.beginRow(.{ .style = s.gapPx(3) });
        for (0..7) |_| {
            const shown = at >= month.begins and at < month.begins + month.days;
            week.append(if (shown)
                day(ui, state, at - month.begins + 1)
            else
                ui.box(.{ .style = s.sizePx(32) }));
            at += 1;
        }
        weeks.append(week.end());
    }
    return weeks.end();
}

fn day(ui: *UI, state: *const State, which: u8) UI.Node {
    const picked = which == state.picked[0] or which == state.picked[1];
    return ui.button(.{
        .label = ui.fmt("{d}", .{which}),
        .variant = .bare,
        .selected = picked,
        .onClick = ui.bind(pick, which),
        .style = parts.well.p(0).sizePx(32).roundedPx(16).text(.sm)
            .font(if (picked) .semibold else .regular)
            .selected(s.bg(.primary).fg(parts.ink)),
    });
}

// ---- what can happen ----

fn turnBy(self: *Showcase, by: usize) void {
    self.calendar.month = (self.calendar.month + by) % months.len;
    self.stir();
}

fn pick(self: *Showcase, which: u8) void {
    const picked = &self.calendar.picked;
    picked.* = .{ picked[1], which };
    self.stir();
}
