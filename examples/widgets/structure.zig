//! What holds other things: a toolbar, sections, panes, a tree and a table.
const z = @import("zer0");
const s = z.style;
const parts = @import("parts.zig");

const File = enum {
    @"README.md",
    @"build.zig",
    @"logo.png",
    @"notes.txt",
    @"widgets.zig",

    fn kind(file: File) []const u8 {
        return switch (file) {
            .@"README.md", .@"notes.txt" => "Text",
            .@"build.zig", .@"widgets.zig" => "Zig",
            .@"logo.png" => "Image",
        };
    }

    fn size(file: File) u32 {
        return 3 + @as(u32, @backingInt(file)) * 17 % 41;
    }
};

const row_count = 400;

pub const Structure = struct {
    const UI = z.UI(Structure);

    file: File = .@"README.md",
    descending: bool = false,
    row: ?usize = null,
    verbose: bool = false,

    pub fn view(self: *const Structure, ui: *UI) UI.Node {
        return ui.col(.{ .style = parts.card, .children = &.{
            parts.title(ui, "Structure"),
            parts.caption(ui, "Toolbar"),
            tools(ui),
            parts.caption(ui, "Disclosure"),
            self.sections(ui),
            parts.caption(ui, "Split"),
            self.panes(ui),
            parts.caption(ui, "Table"),
            self.orders(ui),
        } });
    }

    fn tools(ui: *UI) UI.Node {
        const names = [_][]const u8{ "Menu", "Copy", "Refresh", "About" };
        const icons = [_]z.Icon{ .menu, .copy, .refresh, .info };
        var buttons = ui.nodes();
        for (names, icons) |name, icon| {
            buttons.append(ui.iconButton(.{ .icon = icon, .label = name }));
        }
        return ui.toolbar(.{
            .label = "Tools",
            .children = buttons.all(),
            .style = s.gap(0.5),
        });
    }

    fn sections(self: *const Structure, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.wFull(), .children = &.{
            ui.disclosure(.{
                .title = "General",
                .initially_open = true,
                .content = ui.text(.{
                    .value = "Several of these under each other make an accordion.",
                    .style = s.wrap().fg(.muted),
                }),
            }),
            ui.disclosure(.{
                .title = "Advanced",
                .content = ui.checkbox(.{
                    .label = "Verbose logging",
                    .on = self.verbose,
                    .onClick = toggleVerbose,
                }),
            }),
        } });
    }

    fn panes(self: *const Structure, ui: *UI) UI.Node {
        return ui.split(.{
            .initial = 150,
            .min_first = 90,
            .min_second = 120,
            .style = s.wFull().hPx(150).rounded(.lg).border(.border).clip(),
            .first = self.files(ui),
            .second = ui.col(.{ .style = s.p(2.5).gap(1.5), .children = &.{
                ui.text(.{ .value = @tagName(self.file), .style = s.font(.semibold) }),
                ui.text(.{ .value = self.file.kind(), .style = s.fg(.muted) }),
            } }),
        });
    }

    fn files(self: *const Structure, ui: *UI) UI.Node {
        return ui.tree(.{
            .label = "Files",
            .style = s.p(1.5).gapPx(1),
            .children = &.{
                ui.treeItem(.{
                    .label = "src",
                    .initially_open = true,
                    .children = &.{
                        self.item(ui, .@"widgets.zig"),
                        self.item(ui, .@"build.zig"),
                    },
                }),
                self.item(ui, .@"README.md"),
            },
        });
    }

    fn item(self: *const Structure, ui: *UI, file: File) UI.Node {
        return ui.treeItem(.{
            .label = @tagName(file),
            .selected = self.file == file,
            .onClick = ui.bind(open, file),
        });
    }

    fn orders(self: *const Structure, ui: *UI) UI.Node {
        return ui.table(.{
            .label = "Files",
            .columns = &.{
                .{ .title = "Name", .sortable = true },
                .{ .title = "Kind", .width = .{ .px = 80 } },
                .{ .title = "Size", .width = .{ .px = 80 }, .alignment = .end },
            },
            .count = row_count,
            .cell = cell,
            .row = tableRow,
            .sort = .{ .column = 0, .descending = self.descending },
            .onSort = sort,
            .style = s.wFull().hPx(220).rounded(.lg).border(.border),
        });
    }

    fn cell(self: *const Structure, ui: *UI, row: usize, column: usize) UI.Node {
        const n = if (self.descending) row_count - 1 - row else row;
        const file: File = @fromBackingInt(@intCast(n % 5));
        return ui.text(.{ .value = switch (column) {
            0 => ui.fmt("{d}. {t}", .{ n + 1, file }),
            1 => file.kind(),
            else => ui.fmt("{d} KB", .{file.size()}),
        } });
    }

    fn tableRow(self: *const Structure, ui: *UI, row: usize) UI.Node {
        return ui.tableRow(.{
            .striped = true,
            .selected = self.row == row,
            .onClick = ui.bind(choose, row),
        });
    }

    fn open(self: *Structure, file: File) void {
        self.file = file;
    }

    fn toggleVerbose(self: *Structure) void {
        self.verbose = !self.verbose;
    }

    fn sort(self: *Structure, _: usize) void {
        self.descending = !self.descending;
    }

    fn choose(self: *Structure, row: usize) void {
        self.row = row;
    }
};
