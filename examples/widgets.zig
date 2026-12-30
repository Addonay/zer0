//! Every built-in widget on one page (`zig build run-widgets`).
//!
//! The quickest way to see what looks wrong: menus, pickers, fields,
//! structure, small pieces, tooltips, toasts and a confirmation, side by side.
//!
//! Flags: `--smoke` draws three frames and exits, `--light` starts in the light
//! theme, `--open=<key>` opens that menu or popup on start (`file`, `view`,
//! `size`, `date`, `ask`, `toasts`), `--size=WxH` sets the window size,
//! `--trace` prints runtime stats.
const std = @import("std");
const zer0 = @import("zer0");

const Date = zer0.ui.widgets.Date;
const Rgba = zer0.Color;

const cities = [_][]const u8{ "Amsterdam", "Athens", "Auckland", "Bangkok", "Berlin", "Bogotá", "Cairo", "Lagos", "Lima", "Lisbon", "London", "Nairobi", "Osaka", "Oslo", "Paris", "Quito", "Seoul", "Sydney" };
const sizes = [_][]const u8{ "Small", "Medium", "Large", "Extra large" };
const ranges = [_][]const u8{ "Day", "Week", "Month", "Year" };
const swatches = [_]Rgba{ .rgbHex(0xe5484d, 1), .rgbHex(0xf76b15, 1), .rgbHex(0xffc53d, 1), .rgbHex(0x46a758, 1), .rgbHex(0x0090ff, 1), .rgbHex(0x8e4ec6, 1) };
const files = [_]struct { name: []const u8, kind: []const u8, size: u32 }{
    .{ .name = "README.md", .kind = "Text", .size = 14 },
    .{ .name = "build.zig", .kind = "Zig", .size = 22 },
    .{ .name = "logo.png", .kind = "Image", .size = 310 },
    .{ .name = "notes.txt", .kind = "Text", .size = 3 },
    .{ .name = "widgets.zig", .kind = "Zig", .size = 18 },
};
const table_rows = 400;

pub const Options = struct {
    light: bool = false,
    open: []const u8 = "",
};

pub const Gallery = struct {
    pub const Action = union(enum) {
        new_file,
        open_file,
        save,
        quit,
        toggle_wrap,
        toggle_minimap,
        zoom: i32,
        size: usize,
        city_typed: []const u8,
        city_chosen: usize,
        range: usize,
        day: Date,
        colour: Rgba,
        query: []const u8,
        clear_query,
        amount: f64,
        name: []const u8,
        pick_file: usize,
        sort: usize,
        row: usize,
        list_pick: usize,
        tool: u8,
        toast: zer0.app.ui_handle.ToastKind,
        undo,
        ask,
        confirmed,
        cancelled,
        copy,
        paste,
        theme,
        link,
        // Layout, input and lists.
        pad: zer0.ui.node_input.PointerInfo,
        toggle_rtl,
        bold,
        pick_align: usize,
        price: zer0.ui.widgets.Range,
        hide_banner,
        page: usize,
        step: usize,
        tab: usize,
        details,
        close_details,
        moved: zer0.ui.widgets.DropMove,
        chose: zer0.ui.widgets.SelectEvent,
        density: usize,
    };

    handle: ?zer0.Ui(Action) = null,
    options: Options,
    /// The page is small, so any action rebuilds all of it: every handler
    /// bumps this and `view` reads it.
    version: zer0.Cell(u32),
    dark: bool,
    wrap: bool = true,
    minimap: bool = false,
    zoom: i32 = 100,
    size: ?usize = null,
    city: [64]u8 = undefined,
    city_len: usize = 0,
    offered: [cities.len][]const u8 = undefined,
    offered_len: usize = cities.len,
    range: usize = 1,
    day: ?Date = null,
    colour: Rgba = .rgbHex(0x0090ff, 1),
    query: [64]u8 = undefined,
    query_len: usize = 0,
    amount: f64 = 3,
    name: [64]u8 = undefined,
    name_len: usize = 0,
    file: usize = 0,
    sort: zer0.ui.widgets.Sort = .{ .column = 0 },
    row: ?usize = null,
    list_pick: usize = 0,
    asking: bool = false,
    deleted: u32 = 0,
    status: []const u8 = "Ready",
    rtl: bool = false,
    pad_at: [2]f32 = .{ 0, 0 },
    bold: bool = false,
    alignment: ?usize = 0,
    price: zer0.ui.widgets.Range = .{ .low = 20, .high = 80 },
    banner: bool = true,
    page: usize = 3,
    step: usize = 1,
    tab: usize = 0,
    details: bool = false,
    lanes: [2][4]u8 = .{ .{ 'A', 'B', 'C', 0 }, .{ 'D', 0, 0, 0 } },
    lane_len: [2]usize = .{ 3, 1 },
    chosen: zer0.ui.widgets.Selection = .{},
    allocator: std.mem.Allocator = undefined,
    density: usize = 1,

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, options: Options) !Gallery {
        var g: Gallery = .{ .options = options, .version = try .create(graph, 0), .dark = !options.light, .allocator = allocator };
        g.filterCities();
        return g;
    }

    pub fn onStart(self: *Gallery, handle: zer0.Ui(Action)) !void {
        self.handle = handle;
        const o = self.options.open;
        if (o.len == 0) return;
        if (std.mem.eql(u8, o, "ask")) {
            self.asking = true;
        } else if (std.mem.eql(u8, o, "toasts")) {
            for ([_]zer0.app.ui_handle.ToastKind{ .info, .success, .warning, .failure }) |k| self.showToast(k);
        } else handle.setOpen(o, true);
    }

    fn filterCities(self: *Gallery) void {
        const typed = self.city[0..self.city_len];
        self.offered_len = 0;
        for (cities) |c| {
            if (typed.len > 0 and !std.ascii.startsWithIgnoreCase(c, typed)) continue;
            // An exact match needs no list.
            if (std.ascii.eqlIgnoreCase(c, typed)) continue;
            self.offered[self.offered_len] = c;
            self.offered_len += 1;
        }
    }

    fn keep(buf: []u8, len: *usize, text: []const u8) void {
        const n = @min(buf.len, text.len);
        @memcpy(buf[0..n], text[0..n]);
        len.* = n;
    }

    fn showToast(self: *Gallery, kind: zer0.app.ui_handle.ToastKind) void {
        const h = self.handle orelse return;
        switch (kind) {
            .info => h.toast(.{ .title = "Saved to drafts", .body = "Your changes are kept on this computer.", .kind = .info }),
            .success => h.toast(.{ .title = "Upload finished", .kind = .success }),
            .warning => h.toast(.{ .title = "Low disk space", .body = "Less than 1 GB is left.", .kind = .warning, .duration_ms = 0 }),
            .failure => h.toast(.{ .title = "File deleted", .kind = .failure, .button = .{ .label = "Undo", .action = .undo } }),
        }
    }

    pub fn onAction(self: *Gallery, action: Action) !void {
        switch (action) {
            .new_file => self.status = "New file",
            .open_file => self.status = "Open…",
            .save => self.status = "Saved",
            .quit => self.status = "Quit asked",
            .toggle_wrap => self.wrap = !self.wrap,
            .toggle_minimap => self.minimap = !self.minimap,
            .zoom => |by| self.zoom = std.math.clamp(self.zoom + by, 50, 200),
            .size => |i| self.size = i,
            .city_typed => |t| {
                keep(&self.city, &self.city_len, t);
                self.filterCities();
            },
            .city_chosen => |i| if (i < self.offered_len) {
                keep(&self.city, &self.city_len, self.offered[i]);
                self.filterCities();
            },
            .range => |i| self.range = i,
            .day => |d| self.day = d,
            .colour => |c| self.colour = c,
            .query => |t| keep(&self.query, &self.query_len, t),
            .clear_query => self.query_len = 0,
            .amount => |n| self.amount = n,
            .name => |t| keep(&self.name, &self.name_len, t),
            .pick_file => |i| self.file = i,
            .sort => |c| self.sort = if (self.sort.column == c) .{ .column = c, .descending = !self.sort.descending } else .{ .column = c },
            .row => |i| self.row = i,
            .list_pick => |i| self.list_pick = i,
            .tool => |t| self.status = switch (t) {
                0 => "Bold",
                1 => "Copy",
                2 => "Refresh",
                else => "Info",
            },
            .toast => |k| self.showToast(k),
            .undo => self.status = "Undone",
            .ask => self.asking = true,
            .confirmed => {
                self.asking = false;
                self.deleted += 1;
                self.status = "Deleted";
            },
            .cancelled => self.asking = false,
            .copy => self.status = "Copied",
            .paste => self.status = "Pasted",
            .theme => self.dark = !self.dark,
            .link => self.status = "Link followed",
            .pad => |p| {
                self.pad_at = .{ p.x, p.y };
                self.status = "Pad pressed";
            },
            .toggle_rtl => {
                self.rtl = !self.rtl;
                if (self.handle) |h| h.setDirection(if (self.rtl) .rtl else .ltr);
            },
            .bold => self.bold = !self.bold,
            .pick_align => |i| self.alignment = i,
            .price => |r| self.price = r,
            .hide_banner => self.banner = false,
            .page => |p| self.page = p,
            .step => |st| self.step = st,
            .tab => |t| self.tab = t,
            .details => self.details = true,
            .close_details => self.details = false,
            .moved => |m| self.moveCard(m),
            .chose => |e| try self.chosen.apply(self.allocator, e, files.len),
            .density => |d| {
                self.density = d;
                if (self.handle) |h| h.setDensity(@fromBackingInt(@intCast(d)));
            },
        }
        try self.version.set(try self.version.get() +% 1);
    }

    pub fn deinit(self: *Gallery) void {
        self.chosen.deinit(self.allocator);
    }

    /// Take a card out of its lane and put it into the other, or back.
    fn moveCard(self: *Gallery, m: zer0.ui.widgets.DropMove) void {
        const from = &self.lanes[m.from_list];
        const c = from[m.from];
        std.mem.copyForwards(u8, from[m.from .. self.lane_len[m.from_list] - 1], from[m.from + 1 .. self.lane_len[m.from_list]]);
        self.lane_len[m.from_list] -= 1;
        const to = &self.lanes[m.to_list];
        const at = @min(m.to, self.lane_len[m.to_list]);
        std.mem.copyBackwards(u8, to[at + 1 .. self.lane_len[m.to_list] + 1], to[at..self.lane_len[m.to_list]]);
        to[at] = c;
        self.lane_len[m.to_list] += 1;
    }

    const card: zer0.ui.view.ContainerOptions = .{
        .padding = .all(16),
        .gap = 10,
        .corner_radius = 10,
        .border_width = 1,
        .border_color = .theme(.border),
        .background = .theme(.surface),
        .min_width = .{ .px = 300 },
        .flex_grow = 1,
        .flex_basis = .{ .px = 320 },
        .align_items = .start,
    };

    fn section(v: *zer0.View(Action), key: anytype, title: []const u8) !zer0.View(Action) {
        var c = try v.column(key, card);
        try c.heading(.title, title, .{ .font_size = 15, .weight = 600 });
        return c;
    }

    fn caption(v: *zer0.View(Action), key: anytype, text: []const u8) !void {
        try v.label(key, text, .{ .font_size = 12, .color = .theme(.muted), .margin = .{ .top = 4 } });
    }

    pub fn view(self: *Gallery, root_view: *zer0.View(Action)) !void {
        _ = try root_view.read(self.version);
        var themed = try root_view.theme(.themed, if (self.dark) zer0.dark_theme else zer0.light_theme);
        var page = try themed.column(.page, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .background = .theme(.background) });

        try self.topBar(&page);
        var body = try page.scroll(.body, .{ .flex_grow = 1, .flex_shrink = 1, .min_height = .{ .px = 0 }, .padding = .all(16) });
        var grid = try body.row(.grid, .{ .gap = 16, .flex_wrap = .wrap, .align_items = .start, .width = .{ .percent = 1 } });

        try self.choosing(&grid);
        try self.fields(&grid);
        try self.structure(&grid);
        try self.small(&grid);
        try self.layoutAndLists(&grid);
        try self.more(&grid);

        if (self.asking) try page.confirm(.ask, .{
            .title = "Delete “notes.txt”?",
            .message = "The file goes to the bin. You can bring it back from there.",
            .confirm_label = "Delete",
            .danger = true,
            .confirm = .confirmed,
            .cancel = .cancelled,
        });
    }

    fn topBar(self: *Gallery, page: *zer0.View(Action)) !void {
        var top = try page.row(.top, .{ .gap = 8, .align_items = .center, .padding = .symmetric(12, 6), .background = .theme(.surface), .border_width = 1, .border_color = .theme(.border) });
        var bar = try top.menuBar(.menus, .{ .accessible_name = "Main menu" });
        if (try bar.menu(.file, .{ .label = "File", .chevron = false })) |menu| {
            var m = menu;
            try m.menuItem(.new, .{ .label = "New", .shortcut = "Ctrl+N", .glyph = .plus, .activate = .new_file });
            try m.menuItem(.open, .{ .label = "Open…", .shortcut = "Ctrl+O", .activate = .open_file });
            if (try m.submenu(.recent, .{ .label = "Open recent" })) |sub| {
                var s = sub;
                try s.menuHeading(.heading, "This week");
                for (files, 0..) |f, i| try s.menuItem(i, .{ .label = f.name, .activate = .{ .pick_file = i } });
            }
            try m.menuItem(.save, .{ .label = "Save", .shortcut = "Ctrl+S", .activate = .save });
            try m.menuDivider(.line);
            try m.menuItem(.quit, .{ .label = "Quit", .shortcut = "Ctrl+Q", .danger = true, .activate = .quit });
        }
        if (try bar.menu(.edit, .{ .label = "Edit", .chevron = false })) |menu| {
            var m = menu;
            try m.menuItem(.copy, .{ .label = "Copy", .shortcut = "Ctrl+C", .glyph = .copy, .activate = .copy });
            try m.menuItem(.paste, .{ .label = "Paste", .shortcut = "Ctrl+V", .activate = .paste });
            try m.menuItem(.undo, .{ .label = "Undo", .shortcut = "Ctrl+Z", .enabled = false });
        }
        if (try bar.menu(.view, .{ .label = "View", .chevron = false })) |menu| {
            var m = menu;
            try m.menuHeading(.heading, "Editor");
            try m.menuItem(.wrap, .{ .label = "Word wrap", .checked = self.wrap, .keep_open = true, .activate = .toggle_wrap });
            try m.menuItem(.minimap, .{ .label = "Minimap", .checked = self.minimap, .keep_open = true, .activate = .toggle_minimap });
            try m.menuDivider(.line);
            if (try m.submenu(.zoom, .{ .label = "Zoom" })) |sub| {
                var s = sub;
                try s.menuItem(.zoom_in, .{ .label = "Zoom in", .shortcut = "Ctrl++", .activate = .{ .zoom = 10 } });
                try s.menuItem(.zoom_out, .{ .label = "Zoom out", .shortcut = "Ctrl+-", .activate = .{ .zoom = -10 } });
            }
            try m.menuItem(.theme_item, .{ .label = if (self.dark) "Light theme" else "Dark theme", .activate = .theme });
        }
        _ = try top.panel(.gap, .{ .flex_grow = 1 });
        try top.label(.status, self.status, .{ .color = .theme(.muted), .font_size = 13 });
        try top.iconButton(.theme_button, .{ .glyph = if (self.dark) .dot else .info, .accessible_name = "Switch theme", .activate = .theme });
        try top.tip("Switch between the dark and light theme");
        if (try top.menu(.more, .{ .glyph = .more, .accessible_name = "More", .chevron = false, .variant = .bare, .alignment = .end, .min_width = 180 })) |menu| {
            var m = menu;
            try m.menuItem(.about, .{ .label = "About zer0", .glyph = .info });
            try m.menuItem(.reload, .{ .label = "Reload", .glyph = .refresh, .shortcut = "F5" });
        }
    }

    fn choosing(self: *Gallery, grid: *zer0.View(Action)) !void {
        var c = try section(grid, .choosing, "Choosing");
        try caption(&c, .select_caption, "Select");
        try c.select(.size, .{ .options = &sizes, .selected = self.size, .placeholder = "Pick a size", .change = .to(.size) });
        try caption(&c, .auto_caption, "Autocomplete");
        try c.autocomplete(.city, .{
            .options = self.offered[0..self.offered_len],
            .value = self.city[0..self.city_len],
            .placeholder = "City",
            .change = .to(.city_typed),
            .choose = .to(.city_chosen),
        });
        try caption(&c, .range_caption, "Segmented");
        try c.segmented(.range, .{ .options = &ranges, .selected = self.range, .accessible_name = "Range", .change = .to(.range) });
        try caption(&c, .date_caption, "Date picker");
        try c.datePicker(.date, .{ .calendar = .{ .value = self.day, .today = .{ .year = 2026, .month = 12, .day = 30 }, .change = .to(.day) } });
        try caption(&c, .calendar_caption, "Calendar");
        try c.calendar(.calendar, .{ .value = self.day, .today = .{ .year = 2026, .month = 12, .day = 30 }, .change = .to(.day) });
        try caption(&c, .colour_caption, "Colour picker");
        try c.colorPicker(.colour, .{ .value = self.colour, .alpha = true, .swatches = &swatches, .change = .to(.colour) });
    }

    fn fields(self: *Gallery, grid: *zer0.View(Action)) !void {
        var c = try section(grid, .fields, "Fields");
        try caption(&c, .search_caption, "Search");
        try c.searchField(.search, .{ .value = self.query[0..self.query_len], .placeholder = "Search files", .change = .to(.query), .cancel = .clear_query });
        try caption(&c, .number_caption, "Number");
        try c.numberField(.amount, .{ .value = self.amount, .min = 0, .max = 10, .step = 0.5, .accessible_name = "Amount", .change = .to(.amount) });
        var name = try c.formField(.name_form, .{
            .label = "Display name",
            .required = true,
            .help = "Shown to people you share with.",
            .problem = if (self.name_len == 0) "A name is needed." else "",
        });
        try name.textField(.name, .{ .placeholder = "Ada Lovelace", .value = self.name[0..self.name_len], .width = .{ .px = 260 }, .change = .to(.name) });

        try caption(&c, .context_caption, "Context menu");
        var area = try c.column(.context_area, .{
            .width = .{ .px = 260 },
            .height = .{ .px = 64 },
            .corner_radius = 8,
            .border_width = 1,
            .border_color = .theme(.border),
            .background = .theme(.surface_raised),
            .justify_content = .center,
            .align_items = .center,
        });
        try area.label(.hint, "Right-click here", .{ .color = .theme(.muted) });
        if (try area.contextMenu(.context, .{ .min_width = 180 })) |menu| {
            var m = menu;
            try m.menuItem(.copy, .{ .label = "Copy", .shortcut = "Ctrl+C", .activate = .copy });
            try m.menuItem(.paste, .{ .label = "Paste", .shortcut = "Ctrl+V", .activate = .paste });
            try m.menuDivider(.line);
            try m.menuItem(.delete, .{ .label = "Delete…", .danger = true, .activate = .ask });
        }

        try caption(&c, .popover_caption, "Popover");
        try c.button(.filters, .{ .label = "Filters", .variant = .secondary });
        if (try c.popover(.filter_panel, .{ .accessible_name = "Filters" })) |p| {
            var panel = p;
            try panel.label(.title, "Show", .{ .weight = 600 });
            try panel.checkbox(.unread, .{ .label = "Unread only" });
            try panel.checkbox(.starred, .{ .label = "Starred" });
        }
    }

    fn tableRow(self: *Gallery, v: *zer0.View(Action), i: usize) anyerror!void {
        const n = if (self.sort.descending) table_rows - 1 - i else i;
        const f = files[n % files.len];
        var r = try v.tableRow(i, .{ .columns = &columns, .striped = true, .index = i, .selected = self.row == i, .activate = .{ .row = i } });
        var buf: [32]u8 = undefined;
        try r.text(std.fmt.bufPrint(&buf, "{d}. {s}", .{ n + 1, f.name }) catch f.name);
        try r.text(f.kind);
        try r.text(std.fmt.bufPrint(&buf, "{d} KB", .{f.size}) catch "");
    }

    const columns = [_]zer0.ui.widgets.Column{
        .{ .title = "Name", .sortable = true },
        .{ .title = "Kind", .width = .{ .px = 80 } },
        .{ .title = "Size", .width = .{ .px = 80 }, .alignment = .end },
    };

    fn structure(self: *Gallery, grid: *zer0.View(Action)) !void {
        var c = try section(grid, .structure, "Structure");
        try caption(&c, .toolbar_caption, "Toolbar");
        var tools = try c.toolbar(.tools, .{ .accessible_name = "Formatting", .container = .{ .gap = 2 } });
        const glyphs = [_]zer0.ui.widget.Glyph{ .menu, .copy, .refresh, .info };
        const names = [_][]const u8{ "Bold", "Copy", "Refresh", "Info" };
        for (glyphs, names, 0..) |g, n, i| {
            try tools.iconButton(i, .{ .glyph = g, .accessible_name = n, .activate = .{ .tool = @intCast(i) } });
            try tools.tip(n);
        }

        try caption(&c, .disclosure_caption, "Disclosure");
        var acc = try c.column(.accordion, .{ .width = .{ .percent = 1 } });
        if (try acc.disclosure(.general, .{ .title = "General", .initially_open = true })) |b| {
            var body = b;
            try body.label(.text, "Several disclosures under each other make an accordion.", .{ .wrap = .word, .color = .theme(.muted) });
        }
        if (try acc.disclosure(.advanced, .{ .title = "Advanced" })) |b| {
            var body = b;
            try body.checkbox(.verbose, .{ .label = "Verbose logging" });
        }

        try caption(&c, .split_caption, "Split");
        var holder = try c.row(.split_holder, .{ .width = .{ .percent = 1 }, .height = .{ .px = 150 }, .corner_radius = 8, .border_width = 1, .border_color = .theme(.border), .clip = .bounds });
        var panes = try holder.split(.panes, .{ .initial = 150, .min_first = 90, .min_second = 120 });
        var tree = try panes.first.tree(.files, .{ .accessible_name = "Files", .container = .{ .gap = 1, .padding = .all(6) } });
        if (try tree.treeItem(.src, .{ .label = "src", .expandable = true, .initially_open = true })) |u| {
            var under = u;
            if (try under.treeItem(.ui, .{ .label = "ui", .expandable = true })) |uu| {
                var deeper = uu;
                _ = try deeper.treeItem(.view, .{ .label = "view.zig", .selected = self.file == 4, .activate = .{ .pick_file = 4 } });
            }
            _ = try under.treeItem(.root, .{ .label = "root.zig", .selected = self.file == 1, .activate = .{ .pick_file = 1 } });
        }
        _ = try tree.treeItem(.readme, .{ .label = "README.md", .selected = self.file == 0, .activate = .{ .pick_file = 0 } });
        var preview = try panes.second.column(.preview, .{ .padding = .all(10), .gap = 6 });
        try preview.label(.name, files[self.file].name, .{ .weight = 600 });
        try preview.label(.kind, files[self.file].kind, .{ .color = .theme(.muted) });

        try caption(&c, .table_caption, "Table");
        var tbox = try c.column(.table_box, .{ .width = .{ .percent = 1 }, .height = .{ .px = 220 }, .corner_radius = 8, .border_width = 1, .border_color = .theme(.border), .clip = .bounds });
        try tbox.table(.table, .{ .columns = &columns, .count = table_rows, .sort = self.sort, .sort_change = .to(.sort), .accessible_name = "Files" }, self, tableRow);

        try caption(&c, .list_caption, "List");
        var list = try c.list(.list, .{ .accessible_name = "Inbox", .container = .{ .gap = 2, .width = .{ .percent = 1 } } });
        for ([_][]const u8{ "Inbox", "Drafts", "Sent", "Archive" }, 0..) |name, i| {
            try list.button(i, .{ .label = name, .variant = if (self.list_pick == i) .secondary else .bare, .selected = .val(self.list_pick == i), .activate = .{ .list_pick = i } });
        }
    }

    fn more(self: *Gallery, grid: *zer0.View(Action)) !void {
        var c = try section(grid, .more, "More widgets");
        if (self.banner) try c.banner(.offline, .{ .tone = .warning, .title = "You are offline", .body = "Changes are kept here until you reconnect.", .action_label = "Retry", .action = .link, .dismiss = .hide_banner });
        try c.breadcrumb(.trail, .{ .items = &.{ "Home", "Projects", "zer0" }, .navigate = .{ .action = .{ .page = 0 } } });
        var tools = try c.row(.tools, .{ .gap = 6, .align_items = .center });
        try tools.toggleButton(.bold, .{ .label = "Bold", .pressed = self.bold, .activate = .bold });
        try tools.segmented(.density, .{ .options = &.{ "Compact", "Comfortable", "Spacious" }, .selected = self.density, .change = .to(.density) });
        try caption(&c, .align_caption, "Radio group: one tab stop, arrows choose");
        try c.radioGroup(.alignment, .{ .options = &.{ "Left", "Centre", "Right" }, .selected = self.alignment, .axis = .horizontal, .change = .to(.pick_align) });
        try caption(&c, .price_caption, "Range slider");
        try c.rangeSlider(.price, .{ .low = self.price.low, .high = self.price.high, .min = 0, .max = 100, .step = 1, .min_gap = 5, .change = .to(.price) });
        var people = try c.row(.people, .{ .gap = 8, .align_items = .center });
        for ([_][]const u8{ "Ada Lovelace", "Grace Hopper", "Alan Turing", "Edsger Dijkstra" }, 0..) |n, i| try people.avatar(i, .{ .name = n });
        try people.progressRing(.ring, .{ .value = @as(f32, @floatFromInt(self.step + 1)) / 4 });
        try people.progressRing(.busy, .{ .size = 24 });
        try c.stepper(.steps, .{ .steps = &.{ "Cart", "Address", "Pay", "Done" }, .current = self.step, .change = .to(.step) });
        try c.pagination(.pages, .{ .page = self.page, .count = 12, .change = .to(.page) });
        var shown = try c.tabBar(.tabs, .{ .tabs = &.{ "Lanes", "Pick several", "Empty" }, .selected = self.tab, .change = .to(.tab) });
        switch (self.tab) {
            0 => {
                var lanes = try shown.row(.lanes, .{ .gap = 12 });
                inline for (.{ "todo", "done" }, 0..) |name, id| {
                    var zone = try lanes.dropZone(@as([]const u8, name), .{ .id = id, .group = 1, .accessible_name = name, .container = .{ .gap = 4, .width = .{ .px = 120 }, .min_height = .{ .px = 90 }, .padding = .all(6), .corner_radius = 8, .background = .theme(.background) }, .move = .to(.moved) });
                    for (self.lanes[id][0..self.lane_len[id]]) |ch| try zone.listItem(@as(u64, ch), .{ .label = &.{ 'C', 'a', 'r', 'd', ' ', ch } });
                }
                try caption(&shown, .lanes_caption, "Drag between lanes, or Alt and the arrow keys");
            },
            1 => {
                var l = try shown.list(.files, .{ .multi_select = true });
                for (files, 0..) |f, i| try l.listItem(i, .{ .label = f.name, .detail = f.kind, .index = i, .selected = self.chosen.contains(i), .select = .to(.chose) });
            },
            else => try shown.emptyState(.empty, .{ .title = "Nothing here yet", .body = "Files you add show up here.", .action_label = "Add a file", .action = .new_file, .container = .{ .padding = .all(12), .gap = 6, .align_items = .center } }),
        }
        var card_box = try c.card(.card, .{ .title = "A card", .subtitle = "Click to open the details sheet", .activate = .details });
        try card_box.label(.body, "Cards group related content.", .{ .color = .theme(.muted), .pointer_transparent = true });
        if (self.details) {
            var sheet = try c.sheet(.details_sheet, .{ .accessible_name = "Details", .dismiss = .close_details, .initial_focus = "done" });
            try sheet.heading(.title, "Details", .{ .font_size = 18, .weight = 600 });
            try sheet.label(.body, "Sheets slide in from an edge. Escape or a press beside it closes this one.", .{ .wrap = .word, .color = .theme(.muted) });
            try sheet.button(.done, .{ .label = "Done", .activate = .close_details });
        }
    }

    fn small(self: *Gallery, grid: *zer0.View(Action)) !void {
        var c = try section(grid, .small, "Small pieces");
        var row = try c.row(.busy_row, .{ .gap = 10, .align_items = .center });
        try row.spinner(.spinner, .{});
        try row.label(.loading, "Loading…", .{ .color = .theme(.muted) });

        try c.link(.link, "Read the guide", .{ .activate = .link });

        var keys = try c.row(.keys, .{ .gap = 4, .align_items = .center });
        try keys.keyHint(.ctrl, "Ctrl");
        try keys.label(.plus, "+", .{ .color = .theme(.muted) });
        try keys.keyHint(.k, "K");
        try keys.label(.what, "opens the command palette", .{ .color = .theme(.muted), .margin = .{ .left = 6 } });

        try caption(&c, .icons_caption, "Icon buttons with tooltips");
        var icons = try c.row(.icons, .{ .gap = 4 });
        const glyphs = [_]zer0.ui.widget.Glyph{ .plus, .minus, .search, .calendar, .warning, .close };
        const tips = [_][]const u8{ "Add", "Remove", "Search", "Pick a date", "Warnings", "Close" };
        for (glyphs, tips, 0..) |g, t, i| {
            try icons.iconButton(i, .{ .glyph = g, .accessible_name = t, .variant = .quiet });
            try icons.tip(t);
        }

        try caption(&c, .toast_caption, "Toasts");
        var toasts = try c.row(.toast_buttons, .{ .gap = 6, .flex_wrap = .wrap });
        try toasts.button(.info, .{ .label = "Info", .variant = .secondary, .activate = .{ .toast = .info } });
        try toasts.button(.success, .{ .label = "Success", .variant = .secondary, .activate = .{ .toast = .success } });
        try toasts.button(.warning, .{ .label = "Warning", .variant = .secondary, .activate = .{ .toast = .warning } });
        try toasts.button(.failure, .{ .label = "Failure", .variant = .secondary, .activate = .{ .toast = .failure } });

        try caption(&c, .confirm_caption, "Confirm dialog");
        try c.button(.delete, .{ .label = "Delete notes.txt…", .variant = .destructive, .activate = .ask });
        if (self.deleted > 0) {
            var buf: [32]u8 = undefined;
            try c.label(.deleted, std.fmt.bufPrint(&buf, "Deleted {d} times", .{self.deleted}) catch "", .{ .color = .theme(.muted), .font_size = 13 });
        }
    }

    fn layoutAndLists(self: *Gallery, grid: *zer0.View(Action)) !void {
        var c = try section(grid, .layout, "Layout, input and lists");
        try caption(&c, .grid_caption, "A grid that fits as many 90 px columns as it can");
        var cards = try c.grid(.cards, .{ .columns = .autoFill(&.{.minmax(.{ .px = 90 }, .{ .fr = 1 })}), .gap = 6, .container = .{ .width = .{ .percent = 1 } } });
        for (0..7) |i| {
            var cell = try cards.column(i, .{ .padding = .all(8), .corner_radius = 6, .background = .theme(.surface_raised), .column_span = if (i == 0) 2 else 1 });
            try cell.label(.t, if (i == 0) "Two wide" else "Card", .{ .font_size = 12 });
        }

        try caption(&c, .sticky_caption, "Sticky headers; bars hide at rest");
        var list = try c.scroll(.sections, .{ .width = .{ .percent = 1 }, .height = .{ .px = 140 }, .scrollbars = .auto_hide, .smooth_wheel = true });
        for ([_][]const u8{ "Fruit", "Vegetables", "Grains" }, 0..) |name, s| {
            var sec = try list.column(s, .{});
            var head = try sec.row(.head, .{ .sticky = true, .padding = .symmetric(8, 4), .background = .theme(.surface_raised) });
            try head.label(.name, name, .{ .font_size = 12, .weight = 600 });
            for (0..6) |i| {
                var buf: [24]u8 = undefined;
                try sec.label(i, std.fmt.bufPrint(&buf, "{s} {d}", .{ name, i + 1 }) catch "", .{ .margin = .symmetric(8, 3) });
            }
        }

        try caption(&c, .sheet_caption, "A virtual grid: 10,000 rows, 200 columns, headers stay");
        try c.virtualGrid(.sheet, .{
            .container = .{ .width = .{ .percent = 1 }, .height = .{ .px = 150 }, .corner_radius = 6 },
            .rows = 10_000,
            .columns = 200,
            .row_height = 24,
            .column_width = 72,
            .column_widths = &.{48},
            .sticky_rows = 1,
            .sticky_columns = 1,
            .accessible_name = "Sheet",
        }, self, sheetCell);

        try caption(&c, .adaptive_caption, "Picks its layout by the width it gets");
        try c.adaptive(.adaptive, .{ .breakpoints = &.{280}, .container = .{ .width = .{ .percent = 1 } } }, self, adaptiveCard);

        try caption(&c, .pad_caption, "A pad with its own pointer handler");
        var pad = try c.panel(.pad, .{ .width = .{ .percent = 1 }, .height = .{ .px = 60 }, .corner_radius = 6, .background = .theme(.surface_raised) });
        var buf: [48]u8 = undefined;
        try pad.label(.at, std.fmt.bufPrint(&buf, "Pressed at {d:.0}, {d:.0}", .{ self.pad_at[0], self.pad_at[1] }) catch "", .{ .margin = .all(8), .color = .theme(.muted), .pointer_transparent = true });
        try c.on(.{ .pointer_down = .to(.pad) });

        try c.button(.rtl, .{ .label = if (self.rtl) "Left to right" else "Right to left", .variant = .secondary, .activate = .toggle_rtl });
    }
};

fn sheetCell(_: *Gallery, v: *zer0.View(Gallery.Action), row: usize, col: usize) anyerror!void {
    var buf: [24]u8 = undefined;
    const text = if (row == 0 and col == 0) "" else if (row == 0) std.fmt.bufPrint(&buf, "Col {d}", .{col}) catch "" else if (col == 0) std.fmt.bufPrint(&buf, "{d}", .{row}) catch "" else std.fmt.bufPrint(&buf, "{d}:{d}", .{ row, col }) catch "";
    const header = row == 0 or col == 0;
    var box = try v.column(.box, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .padding = .symmetric(6, 4), .background = .theme(if (header) .surface_raised else .surface), .border_width = 0.5, .border_color = .theme(.border) });
    try box.label(.t, text, .{ .font_size = 12, .color = .theme(if (header) .foreground else .muted) });
}

fn adaptiveCard(_: *Gallery, v: *zer0.View(Gallery.Action), layout: usize) anyerror!void {
    var box = if (layout == 0) try v.column(.box, .{ .gap = 6 }) else try v.row(.box, .{ .gap = 12, .align_items = .center });
    _ = try box.panel(.swatch, .{ .width = .{ .px = 48 }, .height = .{ .px = 48 }, .corner_radius = 8, .background = .theme(.accent) });
    try box.label(.what, if (layout == 0) "Narrow: stacked" else "Wide: side by side", .{ .color = .theme(.muted) });
}

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    var trace = false;
    var profile = false;
    var options: Options = .{};
    var width: u16 = 1180;
    var height: u16 = 820;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) {
            smoke = true;
        } else if (std.mem.eql(u8, arg, "--trace")) {
            trace = true;
        } else if (std.mem.eql(u8, arg, "--profile")) {
            profile = true;
        } else if (std.mem.eql(u8, arg, "--light")) {
            options.light = true;
        } else if (std.mem.startsWith(u8, arg, "--open=")) {
            options.open = arg["--open=".len..];
        } else if (std.mem.startsWith(u8, arg, "--size=")) {
            var it = std.mem.splitScalar(u8, arg["--size=".len..], 'x');
            width = try std.fmt.parseInt(u16, it.next() orelse "", 10);
            height = try std.fmt.parseInt(u16, it.next() orelse return error.UnknownOption, 10);
        } else return error.UnknownOption;
    }
    try zer0.runWith(Gallery, init.gpa, init.io, options, .{
        .title = "zer0  /  Widgets",
        .app_id = "zer0-widgets",
        .width = width,
        .height = height,
        .frame_limit = if (smoke) 3 else null,
        .trace = trace,
        .profile = profile,
    });
}
