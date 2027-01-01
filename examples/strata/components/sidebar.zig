const s = @import("zer0").style;
const Studio = @import("../main.zig").Studio;
const UI = Studio.UI;
const palettes = @import("../palettes.zig").all;

pub fn view(ui: *UI, selected: usize) UI.Node {
    var rail = ui.beginCol(.{
        .style = s.wPx(222).px(3.5).py(6).gap(2).bg(.surface),
    });

    rail.append(ui.text(.{
        .value = "COLLECTION",
        .style = s.px(3).pb(2).text(.xs).font(.medium).fg(.muted),
    }));

    for (palettes, 0..) |_, index| {
        rail.append(entry(ui, index, index == selected));
    }

    rail.append(ui.spacer());
    rail.append(ui.text(.{
        .value = "↑  ↓    Browse palettes",
        .style = s.px(3).text(.xs).fg(.muted),
    }));

    return rail.end();
}

fn entry(ui: *UI, index: usize, selected: bool) UI.Node {
    const palette = palettes[index];

    var heading = ui.beginRow(.{ .style = s.items(.center) });
    heading.append(ui.text(.{
        .value = palette.name,
        .style = s.grow().font(if (selected) .medium else .regular),
    }));
    if (selected) heading.append(ui.icon(.check));

    return ui.button(.{
        .key = .{ .palette = index },
        .label = palette.name,
        .selected = selected,
        .onClick = ui.bind(Studio.select, index),
        .variant = .bare,
        .style = ui.style(.entry),
        .content = ui.col(.{
            .style = s.gap(2.5),
            .children = &.{
                heading.end(),
                strip(ui, palette.colors),
            },
        }),
    });
}

fn strip(ui: *UI, colors: [6]u24) UI.Node {
    var row = ui.beginRow(.{ .style = s.h(4).rounded(.sm).clip() });

    for (colors) |rgb| {
        row.append(ui.box(.{ .style = s.grow().bg(.hex(rgb)) }));
    }

    return row.end();
}
