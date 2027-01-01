//! Fields to type in, and menus that open on a press.
const z = @import("zer0");
const s = z.style;
const parts = @import("parts.zig");

pub const Fields = struct {
    const UI = z.UI(Fields);

    query: z.TextBuffer(64) = .{},
    amount: f64 = 3,
    name: z.TextBuffer(64) = .{},
    unread: bool = true,
    starred: bool = false,
    said: []const u8 = "Right-click here",

    pub fn view(self: *const Fields, ui: *UI) UI.Node {
        return ui.col(.{ .style = parts.card, .children = &.{
            parts.title(ui, "Fields"),
            parts.caption(ui, "Search"),
            ui.search(.{
                .label = "Search files",
                .value = self.query.text(),
                .placeholder = "Search files",
                .onChange = setQuery,
            }),
            parts.caption(ui, "Number"),
            ui.numberField(.{
                .label = "Amount",
                .value = self.amount,
                .min = 0,
                .max = 10,
                .step = 0.5,
                .onChange = setAmount,
            }),
            ui.field(.{
                .label = "Display name",
                .required = true,
                .help = "Shown to people you share with.",
                .problem = if (self.name.text().len == 0) "A name is needed." else "",
                .control = ui.input(.{
                    .label = "Display name",
                    .value = self.name.text(),
                    .placeholder = "Ada Lovelace",
                    .onChange = setName,
                }),
            }),
            parts.caption(ui, "Context menu"),
            self.area(ui),
            parts.caption(ui, "Popover"),
            self.filters(ui),
        } });
    }

    fn area(self: *const Fields, ui: *UI) UI.Node {
        return ui.box(.{
            .style = s.wPx(260).hPx(64).center().rounded(.lg).border(.border)
                .bg(.background).fg(.muted),
            .menu = &.{
                .{ .label = "Copy", .onClick = ui.bind(say, "Copied") },
                .{ .label = "Paste", .onClick = ui.bind(say, "Pasted") },
                .divider,
                .{
                    .label = "Delete",
                    .danger = true,
                    .onClick = ui.bind(say, "Deleted"),
                },
            },
            .children = &.{ui.text(.{ .value = self.said })},
        });
    }

    fn filters(self: *const Fields, ui: *UI) UI.Node {
        return ui.popover(.{
            .label = "Filters",
            .trigger = ui.button(.{ .label = "Filters", .variant = .secondary }),
            .content = ui.col(.{ .style = s.gap(2), .children = &.{
                ui.text(.{ .value = "Show", .style = s.font(.semibold) }),
                ui.checkbox(.{
                    .label = "Unread only",
                    .on = self.unread,
                    .onClick = toggleUnread,
                }),
                ui.checkbox(.{
                    .label = "Starred",
                    .on = self.starred,
                    .onClick = toggleStarred,
                }),
            } }),
        });
    }

    fn setQuery(self: *Fields, text: []const u8) void {
        self.query.set(text);
    }

    fn setAmount(self: *Fields, amount: f64) void {
        self.amount = amount;
    }

    fn setName(self: *Fields, text: []const u8) void {
        self.name.set(text);
    }

    fn say(self: *Fields, words: []const u8) void {
        self.said = words;
    }

    fn toggleUnread(self: *Fields) void {
        self.unread = !self.unread;
    }

    fn toggleStarred(self: *Fields) void {
        self.starred = !self.starred;
    }
};
