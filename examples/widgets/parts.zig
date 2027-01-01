//! What all cards of the page have in common.
const z = @import("zer0");
const s = z.style;

/// As wide as its neighbours, three or so in a row.
pub const card = s.grow().wPx(320).minW(75).p(4).gap(2.5).items(.start)
    .rounded(.xl).border(.border).bg(.surface);

pub fn title(ui: anytype, words: []const u8) @TypeOf(ui.*).Node {
    return ui.text(.{
        .value = words,
        .heading = 2,
        .style = s.textPx(15).font(.semibold),
    });
}

/// The name of what comes below it.
pub fn caption(ui: anytype, words: []const u8) @TypeOf(ui.*).Node {
    return ui.text(.{ .value = words, .style = s.text(.xs).fg(.muted).pt(1) });
}
