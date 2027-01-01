const s = @import("zer0").style;
const Studio = @import("../main.zig").Studio;
const UI = Studio.UI;
const palettes = @import("../palettes.zig").all;
const landscape = @import("landscape.zig");

pub fn view(ui: *UI, index: usize, feedback: Studio.Feedback) UI.Node {
    const palette = palettes[index];

    return ui.col(.{
        .style = s.grow().p(7.5).gap(4.5),
        .children = &.{
            heading(ui, palette.name, feedback == .copied_css),
            landscape.view(ui, index),
            caption(ui, feedback == .unavailable),
            swatches(ui, palette.colors, feedback),
        },
    });
}

fn heading(ui: *UI, name: []const u8, copied: bool) UI.Node {
    return ui.row(.{
        .style = s.items(.center).gap(3),
        .children = &.{
            ui.text(.{
                .value = name,
                .style = s.grow().text(.xl3).font(.bold),
            }),
            ui.button(.{
                .key = .copy_css,
                .label = if (copied) "Copied!" else "Copy CSS",
                .onClick = Studio.copyCss,
            }),
        },
    });
}

fn caption(ui: *UI, failed: bool) UI.Node {
    const hint = if (failed)
        "Clipboard unavailable"
    else
        "Click a color to copy its hex code";

    return ui.row(.{
        .style = s.items(.center),
        .children = &.{
            ui.text(.{
                .value = "COLORS",
                .style = s.grow().text(.xs).font(.medium).fg(.muted),
            }),
            ui.text(.{ .value = hint, .style = s.text(.xs).fg(.muted) }),
        },
    });
}

fn swatches(ui: *UI, colors: [6]u24, feedback: Studio.Feedback) UI.Node {
    var row = ui.beginRow(.{ .style = s.gap(2.5) });

    for (colors, 0..) |rgb, index| {
        const copied = feedback == .copied_hex and feedback.copied_hex == index;
        row.append(swatch(ui, index, rgb, copied));
    }

    return row.end();
}

fn swatch(ui: *UI, index: usize, rgb: u24, copied: bool) UI.Node {
    const code = ui.fmt("#{X:0>6}", .{rgb});
    const chip = s.h(16).rounded(.md).bg(.hex(rgb)).transition(.snappy);

    return ui.button(.{
        .key = .{ .swatch = index },
        .label = ui.fmt("Copy {s}", .{code}),
        .onClick = ui.bind(Studio.copyHex, index),
        .variant = .bare,
        .style = ui.style(.swatch).grow(),
        .content = ui.col(.{
            .style = s.gap(2),
            .children = &.{
                ui.box(.{ .style = chip }),
                ui.text(.{
                    .value = if (copied) "Copied!" else code,
                    .style = s.text(.sm).font(.medium).textCenter(),
                }),
            },
        }),
    });
}
