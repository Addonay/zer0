//! Every control of `UI` used as a person does, through `zer0.testing`.
const std = @import("std");
const z = @import("../root.zig");
const s = z.style;
const t = std.testing;

const Shop = struct {
    const Self = @This();
    const UI = z.UI(Self);
    pub const Key = union(enum) {
        tabs,
        plan,
        size,
        bold,
        search,
        city,
        price,
        day,
        tint,
        crumbs,
        pages,
        steps,
        site,
        name,
        card,
        more,
        inside,
        table,
        cells,
        files,
        item: u32,
        board,
        area,
        pad,
        slip,
        file_menu,
        palette,
        fold,
        sheet,
        grid,
        cell: u32,
    };

    tab: usize = 0,
    plan: usize = 0,
    bold: bool = false,
    clicked: u32 = 0,
    sorted: ?usize = null,
    row: ?usize = null,
    pointer: ?z.PointerInfo = null,
    pressed: ?z.KeyCode = null,
    dragged: f32 = 0,
    menu: u32 = 0,
    sheet: bool = false,

    pub fn view(self: *const Self, ui: *UI) UI.Node {
        return ui.scroll(.{ .style = s.fill().p(4).gap(3), .children = &.{
            ui.tabs(.{
                .key = .tabs,
                .label = "Pages",
                .tabs = &.{ "One", "Two" },
                .selected = self.tab,
                .onChange = setTab,
                .content = ui.text(.{ .value = if (self.tab == 0) "First" else "Second" }),
            }),
            ui.segmented(.{
                .key = .plan,
                .label = "Plan",
                .options = &.{ "Free", "Paid" },
                .selected = self.plan,
                .onChange = setPlan,
            }),
            ui.radioGroup(.{ .key = .size, .label = "Size", .options = &.{ "S", "M" } }),
            ui.toggleButton(.{ .key = .bold, .label = "Bold", .on = self.bold, .onClick = flip }),
            ui.search(.{ .key = .search, .value = "" }),
            ui.autocomplete(.{
                .key = .city,
                .label = "City",
                .options = &.{ "Nairobi", "Lagos" },
                .value = "",
            }),
            ui.rangeSlider(.{ .key = .price, .label = "Price", .low = 0.2, .high = 0.8 }),
            ui.datePicker(.{ .key = .day, .label = "Day" }),
            ui.calendar(.{ .today = .{ .year = 2026, .month = 3, .day = 9 } }),
            ui.colorPicker(.{ .key = .tint, .value = .hex(0xe66951) }),
            ui.breadcrumb(.{ .key = .crumbs, .items = &.{ "Home", "Here" } }),
            ui.pagination(.{ .key = .pages, .page = 1, .count = 9 }),
            ui.steps(.{ .key = .steps, .steps = &.{ "Cart", "Pay" }, .current = 1 }),
            ui.link(.{ .key = .site, .label = "Site", .onClick = click }),
            ui.field(.{
                .label = "Name",
                .problem = "Too short",
                .control = ui.input(.{ .key = .name, .label = "Name", .value = "" }),
            }),
            ui.card(.{
                .key = .card,
                .title = "Card",
                .onClick = click,
                .children = &.{ui.text(.{ .value = "Press me" })},
            }),
            ui.badge(.{ .label = "New", .tone = .success }),
            ui.avatar(.{ .name = "Ada Lovelace" }),
            ui.banner(.{ .tone = .warning, .title = "Careful", .onDismiss = click }),
            ui.emptyState(.{ .title = "Nothing here", .action = "Add", .onAction = click }),
            ui.popover(.{
                .trigger = ui.button(.{ .key = .more, .label = "More" }),
                .content = ui.button(.{ .key = .inside, .label = "Inside", .onClick = click }),
            }),
            ui.progressRing(.{ .value = 0.4 }),
            ui.spinner(.{}),
            ui.iconButton(.{ .icon = .plus, .label = "Add" }),
            ui.disclosure(.{
                .key = .fold,
                .title = "Details",
                .content = ui.text(.{ .value = "Folded" }),
            }),
            ui.split(.{
                .first = ui.text(.{ .value = "Left" }),
                .second = ui.text(.{ .value = "Right" }),
                .style = s.h(20).rigid(),
            }),
            ui.grid(.{
                .key = .grid,
                .columns = .{ .count = 3 },
                .style = s.gap(2).w(75),
                .children = &.{
                    ui.box(.{ .key = .{ .cell = 0 }, .style = s.h(5).colSpan(2) }),
                    ui.box(.{ .key = .{ .cell = 1 }, .style = s.h(5) }),
                    ui.text(.{ .key = .{ .cell = 2 }, .value = "3", .style = s.at(3, 2) }),
                },
            }),
            ui.table(.{
                .key = .table,
                .label = "People",
                .columns = &.{ .{ .title = "Name", .sortable = true }, .{ .title = "Age" } },
                .count = 50,
                .cell = cell,
                .row = tableRow,
                .onSort = sort,
                .style = s.h(50).rigid(),
            }),
            ui.cells(.{
                .key = .cells,
                .rows = 100,
                .columns = 100,
                .cell = cell,
                .style = s.h(50).rigid(),
            }),
            ui.tree(.{ .key = .files, .label = "Files", .children = &.{
                ui.treeItem(.{ .label = "src", .initially_open = true, .children = &.{
                    ui.treeItem(.{ .label = "main.zig", .onClick = click }),
                } }),
            } }),
            ui.listBox(.{ .label = "Songs", .children = &.{
                ui.listItem(.{ .key = .{ .item = 1 }, .label = "One", .onSelect = choose }),
                ui.listItem(.{ .label = "Two", .index = 1, .onSelect = choose }),
            } }),
            ui.dropList(.{ .key = .board, .children = &.{
                ui.button(.{ .key = .{ .item = 7 }, .label = "Move me" }),
                ui.button(.{ .key = .{ .item = 8 }, .label = "Me too" }),
            } }),
            ui.richText(.{ .spans = &.{
                .{ .text = "Some " }, .{ .text = "bold", .weight = .bold, .color = .danger },
            } }),
            ui.adaptive(.{ .key = .area, .breakpoints = &.{ 200, 4000 }, .content = adapted }),
            ui.particles(.{ .style = s.size(20) }),
            ui.box(.{
                .key = .pad,
                .style = s.size(20).rigid().bg(.surface)
                    .gradient(.{ .kind = .conic, .from = .primary, .to = .danger }),
                .pointer = .{ .onDown = down },
                .keyboard = .{ .onDown = keyDown },
                .motion = .{ .enter = .{ .y = 8 }, .layout = .default },
                .menu = &.{ .{ .label = "Do", .onClick = menuClick }, .divider },
            }),
            ui.button(.{ .key = .slip, .label = "Drag", .onClick = click, .onDrag = drag }),
            ui.box(.{ .style = s.size(10).gradient(.{
                .kind = .mesh,
                .from = .primary,
                .to = .danger,
            }) }),
            ui.menuBar(.{ .menus = &.{.{ .label = "File", .items = &.{
                .heading("Files"),
                .{ .label = "New", .onClick = menuClick },
                .{ .label = "Recent", .items = &.{.{ .label = "a", .onClick = menuClick }} },
            } }} }),
            ui.commandPalette(.{ .commands = &.{
                .{ .name = "Save", .shortcut = "Ctrl+S", .onRun = menuClick },
            } }),
            if (self.sheet) ui.sheet(.{ .label = "Side", .onDismiss = closeSheet, .children = &.{
                ui.text(.{ .key = .sheet, .value = "In the sheet" }),
            } }) else .empty,
        } });
    }

    fn cell(_: *const Self, ui: *UI, row: usize, column: usize) UI.Node {
        return ui.text(.{ .value = ui.fmt("{d}/{d}", .{ row, column }) });
    }
    fn tableRow(self: *const Self, ui: *UI, row: usize) UI.Node {
        return ui.tableRow(.{ .selected = self.row == row, .onSelect = choose });
    }
    fn adapted(_: *const Self, ui: *UI, layout: usize) UI.Node {
        return ui.text(.{ .value = ui.fmt("layout {d}", .{layout}) });
    }
    fn setTab(self: *Self, i: usize) void {
        self.tab = i;
    }
    fn setPlan(self: *Self, i: usize) void {
        self.plan = i;
    }
    fn flip(self: *Self) void {
        self.bold = !self.bold;
    }
    fn click(self: *Self) void {
        self.clicked += 1;
    }
    fn menuClick(self: *Self) void {
        self.menu += 1;
    }
    fn sort(self: *Self, column: usize) void {
        self.sorted = column;
    }
    fn choose(self: *Self, event: z.SelectEvent) void {
        self.row = event.index;
    }
    fn down(self: *Self, info: z.PointerInfo) void {
        self.pointer = info;
    }
    fn keyDown(self: *Self, info: z.KeyInfo) void {
        self.pressed = info.code;
    }
    fn drag(self: *Self, event: z.DragEvent) void {
        self.dragged = event.total_dx;
    }
    fn closeSheet(self: *Self) void {
        self.sheet = false;
    }
};

test "design: every control answers the one who uses it" {
    var app = z.testing.application(t.allocator, t.io, .{});
    defer app.deinit();
    var shop: Shop = .{};
    const window = try app.open(&shop, .{ .width = 900, .height = 6000 });
    const user = z.testing.user(Shop, window);
    const h = user.harness();

    try user.click(.bold);
    try t.expect(shop.bold);
    try user.click(.site);
    try t.expectEqual(1, shop.clicked);
    try user.click(.card);
    try t.expectEqual(2, shop.clicked);

    try t.expect(!try user.isShown(.inside));
    try user.click(.more);
    try user.click(.inside);
    try t.expectEqual(3, shop.clicked);
    try user.press(.escape, .{});
    try t.expect(!try user.isShown(.inside));

    try user.click(.{ .item = 1 });
    try t.expectEqual(0, shop.row.?);

    // A box that takes the pointer and the keys.
    try user.click(.pad);
    try t.expectApproxEqAbs(40, shop.pointer.?.x, 1);
    try user.press(.key_a, .{});
    try t.expectEqual(.key_a, shop.pressed.?);

    // A button that can be dragged is still pressed.
    try user.click(.slip);
    try t.expectEqual(4, shop.clicked);
    try user.press(.key_s, .{ .ctrl = true });
    try t.expectEqual(1, shop.menu);

    const wide = try user.rectOf(.{ .cell = 0 });
    const narrow = try user.rectOf(.{ .cell = 1 });
    try t.expectApproxEqAbs(narrow.size.width * 2 + 8, wide.size.width, 1);
    const third = try user.rectOf(.{ .cell = 2 });
    try t.expect(third.origin.x >= narrow.origin.x - 1);
    try t.expect(third.origin.y > wide.origin.y);

    shop.sheet = true;
    app.refresh();
    try user.wait(500);
    try t.expect(try user.isShown(.sheet));
    try user.press(.escape, .{});
    try t.expect(!shop.sheet);
    app.setTheme(&z.dark);
    try user.wait(50);
    _ = h;
}

const Desk = struct {
    const Self = @This();
    const UI = z.UI(Self);
    pub const Key = enum { box, field, list, go, dots, row };

    const Uniforms = extern struct { a: f32 = 1 };

    window: ?*z.Window = null,
    undone: bool = false,
    played: bool = false,
    pasted: z.TextBuffer(32) = .{},
    found: u32 = 0,
    keys: u32 = 0,
    files: usize = 0,
    clicked: bool = false,

    pub fn view(_: *const Self, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill(), .children = &.{
            ui.box(.{ .key = .box, .style = s.size(10).bg(.primary) }),
            ui.input(.{ .key = .field, .label = "Field", .value = "hello" }),
            ui.list(.{
                .key = .list,
                .count = 1000,
                .row_height = 20,
                .row = row,
                .style = s.h(40),
            }),
            ui.particles(.{ .key = .dots, .rate = 0, .style = s.size(10) }),
            ui.image(.{ .src = .{ .texture = 7 }, .decorative = true }),
            ui.button(.{ .key = .go, .label = "Go", .onClick = go }),
            ui.material(.{
                .material = @as(z.MaterialId, @fromBackingInt(0)),
                .uniforms = .of(&Uniforms{}),
                .children = &.{ui.text(.{ .value = "On a shader" })},
            }),
        } });
    }

    fn row(_: *const Self, ui: *UI, index: usize) UI.Node {
        if (index == 500) return ui.number(.{ .key = .row, .value = index });
        return ui.number(.{ .value = index });
    }

    pub fn onOpen(self: *Self, window: *z.Window) void {
        self.window = window;
    }
    pub fn onKey(self: *Self, key: z.KeyEvent) bool {
        self.keys += 1;
        return key.code == .key_z;
    }
    pub fn onDrop(self: *Self, drop: z.DropEvent) void {
        if (drop == .file) self.files += 1;
    }
    pub fn onAppearance(_: *Self, _: z.Appearance) void {}
    pub fn onEvent(_: *Self, _: z.WindowEvent) void {}

    fn go(self: *Self) void {
        self.clicked = true;
    }
    fn undo(self: *Self) void {
        self.undone = true;
    }
    fn done(self: *Self) void {
        self.played = true;
    }
    fn paste(self: *Self, text: ?[]const u8) void {
        self.pasted.set(text orelse "");
    }
    fn picked(_: *Self, _: z.FileResult) void {}
    fn noted(_: *Self, _: z.NotificationResult) void {}
    fn find(task: z.Task, n: u32) !u32 {
        try task.checkpoint();
        return n * 2;
    }
    fn got(self: *Self, result: anyerror!u32) void {
        self.found = result catch 0;
    }
};

test "design: a window does what it is asked" {
    var app = z.testing.application(t.allocator, t.io, .{});
    defer app.deinit();
    var desk: Desk = .{};
    const window = try app.open(&desk, .{});
    const user = z.testing.user(Desk, window);
    try t.expect(desk.window == window);

    window.toastWith(&desk, .{
        .title = "Deleted",
        .tone = .success,
        .action = "Undo",
        .onAction = Desk.undo,
    });
    window.announce("Done", .{ .urgent = true });
    window.scrollToRow(.list, 500, .start);
    try user.wait(300);
    try t.expect(try user.isShown(.row));
    window.scrollTo(.list, .{ .y = 0 });
    window.reveal(.go);
    window.focus(.field);
    try user.wait(50);
    try t.expect(try user.isFocused(.field));
    window.selectText(.field, 0, 5);
    window.undoText(.field);
    window.redoText(.field);
    window.loadText(.field, "other");
    window.focusNext();
    window.focusPrevious();
    window.setOpen(.go, false);
    window.closeMenus();

    window.animate(.box, .translate_x, 100, .default);
    window.animateColor(.box, .background, .hex(0xff0000), .default);
    try user.wait(1000);
    window.release(.box, .translate_x, .default);
    const timeline = window.play(&desk, &.{
        .{ .key = .box, .channel = .opacity, .from = 0, .to = 1 },
        .{ .key = .go, .channel = .translate_y, .to = 4, .after_previous = true },
    }, .{ .onDone = Desk.done });
    try user.wait(3000);
    try t.expect(desk.played);
    window.stop(timeline);
    window.burst(.dots, 8);
    try window.setTexture(7, 1, 1, &.{ 255, 0, 0, 255 });
    try user.wait(50);
    window.removeTexture(7);

    try app.clipboard.writeText("from elsewhere");
    try app.clipboard.readText(&desk, Desk.paste);
    try t.expectEqualStrings("from elsewhere", desk.pasted.text());

    try app.backgroundLatest(&desk, .search, Desk.find, .{1}, Desk.got);
    try app.backgroundLatest(&desk, .search, Desk.find, .{21}, Desk.got);
    for (0..200) |_| {
        if (desk.found != 0) break;
        try t.io.sleep(.fromMilliseconds(5), .awake);
        try user.wait(1);
    }
    try t.expectEqual(42, desk.found);
    app.cancelBackground(&desk, .search);

    try user.press(.key_z, .{});
    try t.expect(desk.keys > 0);
    try user.harness().rt.handleOsDrop(.{ .file = "/tmp/a" });
    try t.expectEqual(1, desk.files);

    // No desktop is there to answer these.
    window.askForFile(&desk, .{ .title = "Open" }, Desk.picked);
    window.openUri("https://example.org");
    window.openPath("/tmp");
    window.showInFolder("/tmp");
    window.closeNotification(window.notify(.{ .title = "Hi" }));
    _ = window.notifyWith(&desk, .{ .title = "Hi" }, Desk.noted);
    window.inhibit(.{ .idle = true }, "a film");
    window.inhibit(.{}, "");
    window.setMode(.maximized);
    window.setDirection(.rtl);
    window.activate();
    window.requestAttention();
    _ = app.registerMaterial(.{ .fragment = &.{} }) catch unreachable;
    window.closeToasts();
    try user.wait(100);
    // The button never heard of the toast.
    try t.expect(!desk.undone);
}
