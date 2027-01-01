//! What more than one of the cards has.
const z = @import("zer0");
const s = z.style;
const UI = @import("../liquid-glass.zig").Showcase.UI;

/// On acid yellow, cream and white.
pub const ink: z.ThemeColor = .hex(0x111216);

const white: z.ThemeColor = .hex(0xffffff);

/// Glass on glass: a little lighter, with an edge that catches the light.
pub const well = s.bg(white.alpha(0.022))
    .shadowInside(.{ .y = 1, .blur = 1, .color = 0xffffff22 })
    .hover(s.bg(white.alpha(0.1)))
    .transition(.fast);

pub const ranges = [_][]const u8{ "1D", "1W", "4M", "8M", "All" };
pub const months = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun" };

const Choice = struct {
    label: []const u8,
    selected: bool,
    onClick: UI.Click,
    style: z.Style = .{},
    chosen: z.Style,
};

/// One of a row of words, of which one is chosen.
pub fn choice(ui: *UI, options: Choice) UI.Node {
    const look = options.style.px(0).py(0).hPx(24).rounded(.full).text(.xs)
        .transition(.fast);
    return ui.button(.{
        .label = options.label,
        .variant = .bare,
        .selected = options.selected,
        .onClick = options.onClick,
        .style = if (options.selected)
            look.with(options.chosen).font(.semibold)
        else
            look,
    });
}

/// Words on a bright pill that has more to choose from.
pub fn withChevron(ui: *UI, words: []const u8) UI.Node {
    return ui.row(.{
        .style = s.gap(1).items(.center).text(.xs).font(.semibold).fg(ink),
        .children = &.{
            ui.text(.{ .value = words }),
            ui.iconWith(.{ .icon = .chevron_down, .style = s.sizePx(11) }),
        },
    });
}

/// A month that could be chosen, were there a dialog for it.
pub fn date(ui: *UI, words: []const u8, style: z.Style) UI.Node {
    return ui.row(.{
        .style = style.hPx(26).px(1.5).gap(1).items(.center).text(.xs).font(.medium),
        .children = &.{
            ui.iconWith(.{ .icon = .calendar, .style = s.sizePx(13) }),
            ui.text(.{ .value = words }),
            ui.iconWith(.{ .icon = .chevron_down, .style = s.sizePx(11) }),
        },
    });
}
