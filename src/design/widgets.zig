//! Controls that the engine has whole: what `UI` takes for them becomes the
//! engine's own options, and the style goes on top.
const std = @import("std");
const ui = @import("../ui/root.zig");
const engine = @import("../ui/widgets.zig");
const core_mod = @import("../core/root.zig");
const node = @import("node.zig");
const low = @import("lower.zig");
const style_mod = @import("style.zig");
const merge = @import("merge.zig").merge;
const Event = @import("event.zig").Event;

const View = ui.View(Event);
const Key = ui.Key;
const Node = node.Node;
const Scene = low.Scene;
const Style = style_mod.Style;

/// The engine's control of this name with these options.
pub fn Engine(comptime name: []const u8, comptime Options: type) type {
    return struct {
        options: Options,

        pub fn lower(self: *const @This(), v: *View, _: Scene, _: Style, key: Key) !void {
            try @field(View, name)(v, key, self.options);
        }
    };
}

/// As `Engine`, for one that gives back a place for children.
pub fn Holder(comptime name: []const u8, comptime Options: type) type {
    return struct {
        options: Options,
        children: []const Node,

        pub fn lower(self: *const @This(), v: *View, outer: Scene, look: Style, key: Key) !void {
            var inside = try @field(View, name)(v, key, self.options);
            try inner(&inside, outer, look, self.children);
        }
    };
}

/// Children in a widget that has made room for them.
fn inner(inside: *View, outer: Scene, look: Style, nodes: []const Node) !void {
    try innerIn(.{}, inside, outer, look, nodes);
}

/// As `inner`, in a column of which more is known.
fn innerIn(
    frame: low.Frame,
    inside: *View,
    outer: Scene,
    look: Style,
    nodes: []const Node,
) !void {
    var scene = outer;
    scene.letters = merge(outer.letters, look.letters);
    scene.pressed_by_parent = false;
    scene.centred = false;
    scene.frame = frame;
    try low.children(inside, scene, nodes);
}

/// `look` with what it leaves out from `under`, as the engine's containers
/// take it.
fn box(scene: Scene, under: Style, look: Style) !ui.view.ContainerOptions {
    return low.container(scene, &under.resolved(scene.theme).with(look), &.{});
}

const plain: Style = .{};

/// Of a widget that fills the room there is, unless its height is given.
fn growing(look: *const Style) Style {
    return if (look.layout.height == null) plain.grow() else plain;
}

pub const Card = struct {
    options: engine.CardOptions(Event),
    children: []const Node,

    pub fn lower(self: *const Card, v: *View, outer: Scene, look: Style, key: Key) !void {
        var options = self.options;
        options.container = try box(outer, plain.p(4).gap(2), look);
        var inside = try v.card(key, options);
        var scene = outer;
        // A card that can be pressed is a button: what is in it is its face.
        scene.pressed_by_parent = options.activate != null;
        scene.letters = merge(outer.letters, look.letters);
        scene.centred = false;
        scene.frame = .{};
        try low.children(&inside, scene, self.children);
    }
};

pub const Popover = struct {
    trigger: Node,
    content: Node,
    options: engine.PopoverOptions,

    pub fn lower(self: *const Popover, v: *View, outer: Scene, look: Style, key: Key) !void {
        // One box, so that the two stay together wherever they are put.
        var pair = try v.column(key, .{ .align_items = .start });
        pair.setRole(.none);
        try low.one(&pair, outer, self.trigger, .name("~trigger"));
        var options = self.options;
        options.container = try box(outer, plain.p(3).gap(2), look);
        options.container.width = low.length(look.layout.width);
        var panel = (try pair.popover("~panel", options)) orelse return;
        try inner(&panel, outer, look, &.{self.content});
    }
};

pub const ContextMenu = struct {
    content: Node,
    items: []const node.MenuEntry,

    pub fn lower(self: *const ContextMenu, v: *View, outer: Scene, look: Style, key: Key) !void {
        var around = try v.column(key, try low.container(outer, &look, &.{}));
        try low.children(&around, outer, &.{self.content});
        var list = (try around.contextMenu("~menu", .{})) orelse return;
        try low.menuItems(&list, self.items);
    }
};

pub const MenuBar = struct {
    label: []const u8,
    menus: []const Menu,

    pub const Menu = struct { label: []const u8, items: []const node.MenuEntry };

    pub fn lower(self: *const MenuBar, v: *View, outer: Scene, look: Style, key: Key) !void {
        var bar = try v.menuBar(key, .{
            .accessible_name = self.label,
            .container = try low.container(outer, &look, &.{}),
        });
        for (self.menus, 0..) |menu, i| {
            const opened = try bar.menu(i, .{
                .label = menu.label,
                .chevron = false,
                .variant = .bare,
            });
            var list = opened orelse continue;
            try low.menuItems(&list, menu.items);
        }
    }
};

/// Commands with their shortcuts, and the list that finds them by name.
pub const Palette = struct {
    options: ui.commands.PaletteOptions,
    commands: []const ui.commands.CommandOptions(Event),

    pub fn lower(self: *const Palette, v: *View, _: Scene, _: Style, key: Key) !void {
        for (self.commands, 0..) |command, i| {
            try v.command(Key.item(key.hashOf() +% i), command);
        }
        try v.commandPalette(key, self.options);
    }
};

pub const Sheet = struct {
    options: engine.SheetOptions(Event),
    children: []const Node,

    pub fn lower(self: *const Sheet, v: *View, outer: Scene, look: Style, key: Key) !void {
        var options = self.options;
        options.container = try box(outer, plain.p(5).gap(3), look);
        var inside = try v.sheet(key, options);
        try inner(&inside, outer, look, self.children);
    }
};

pub const Split = struct {
    options: engine.SplitOptions,
    first: Node,
    second: Node,

    pub fn lower(self: *const Split, v: *View, outer: Scene, look: Style, key: Key) !void {
        var options = self.options;
        options.container = try box(outer, growing(&look).fill(), look);
        const panes = try v.split(key, options);
        var first = panes.first;
        const around = growing(&look).fill().with(look);
        var frame: low.Frame = .of(outer.frame, &around.layout, .col);
        frame.stretches = true;
        try innerIn(frame, &first, outer, look, &.{self.first});
        var second = panes.second;
        try innerIn(frame, &second, outer, look, &.{self.second});
    }
};

pub const Tabs = struct {
    options: engine.TabBarOptions(Event),
    content: Node,

    pub fn lower(self: *const Tabs, v: *View, outer: Scene, look: Style, key: Key) !void {
        var panel = try v.tabBar(key, self.options);
        if (look.layout.grow != null or look.layout.height != null) {
            try low.late(&panel, panel.parent_index, .flex_grow, .{ .f32_val = 1 });
            try low.late(&panel, panel.parent_index, .flex_shrink, .{ .f32_val = 1 });
            try low.late(&panel, panel.parent_index, .flex_basis, .{ .length = .{ .px = 0 } });
        }
        const frame: low.Frame = .of(outer.frame, &look.layout, .col);
        try innerIn(frame, &panel, outer, look, &.{self.content});
    }
};

pub const Field = struct {
    options: engine.FormFieldOptions,
    control: Node,

    pub fn lower(self: *const Field, v: *View, outer: Scene, look: Style, key: Key) !void {
        var options = self.options;
        options.container = try box(outer, plain.gap(1.5), look);
        var slot = try v.formField(key, options);
        try inner(&slot, outer, look, &.{self.control});
    }
};

pub const Link = struct {
    text: []const u8,
    options: engine.LinkOptions(Event),

    pub fn lower(self: *const Link, v: *View, outer: Scene, look: Style, key: Key) !void {
        var options = self.options;
        options.font_size = low.px(look.letters.size orelse outer.letters.size);
        try v.link(key, self.text, options);
    }
};

pub const Badge = struct {
    label: []const u8,
    tone: ui.props.BadgeVariant,

    pub fn lower(self: *const Badge, v: *View, _: Scene, look: Style, key: Key) !void {
        try v.badge(key, self.label, .{
            .variant = self.tone,
            .font_size = low.px(look.letters.size) orelse 12,
        });
    }
};

pub const Spinner = struct {
    label: []const u8,
    size: f32,

    pub fn lower(self: *const Spinner, v: *View, scene: Scene, look: Style, key: Key) !void {
        try v.spinner(key, .{
            .size = self.size,
            .accessible_name = self.label,
            .color = scene.input(look.paint.foreground),
        });
    }
};

pub const EmptyState = struct {
    options: engine.EmptyStateOptions(Event),

    pub fn lower(self: *const EmptyState, v: *View, outer: Scene, look: Style, key: Key) !void {
        var options = self.options;
        const under = plain.p(8).gap(2).center().grow();
        options.container = try box(outer, under, look);
        try v.emptyState(key, options);
    }
};

/// A heading and what is under it, which the library opens and closes.
pub const Disclosure = struct {
    options: engine.DisclosureOptions,
    content: Node,

    pub fn lower(self: *const Disclosure, v: *View, outer: Scene, look: Style, key: Key) !void {
        var around = try v.column(key, try low.container(outer, &look, &.{}));
        var body = (try around.disclosure("~head", self.options)) orelse return;
        try inner(&body, outer, look, &.{self.content});
    }
};

pub const ListBox = struct {
    options: engine.ListOptions,
    role: enum { list, tree, toolbar, drop },
    zone: engine.DropZoneOptions(Event) = .{},
    children: []const Node,

    pub fn lower(self: *const ListBox, v: *View, outer: Scene, look: Style, key: Key) !void {
        var options = self.options;
        options.container = try box(outer, plain.gapPx(2), look);
        var inside = switch (self.role) {
            .list => try v.list(key, options),
            .tree => try v.tree(key, options),
            .toolbar => try v.toolbar(key, options),
            .drop => blk: {
                var zone = self.zone;
                zone.container = options.container;
                break :blk try v.dropZone(key, zone);
            },
        };
        try inner(&inside, outer, look, self.children);
    }
};

pub const TreeItem = struct {
    options: engine.TreeItemOptions(Event),
    children: []const Node,

    pub fn lower(self: *const TreeItem, v: *View, outer: Scene, look: Style, key: Key) !void {
        var under = (try v.treeItem(key, self.options)) orelse return;
        try inner(&under, outer, look, self.children);
    }
};

/// Something made to be chosen in a list: a card in a grid.
pub const Selectable = struct {
    content: Node,
    index: usize,
    select: Event,

    pub fn lower(self: *const Selectable, v: *View, outer: Scene, _: Style, key: Key) !void {
        try low.one(v, outer, self.content, key);
        try v.selects(self.index, .{ .action = self.select });
    }
};

pub const RichText = struct {
    spans: []const ui.rich_text.Span,
    link: ?Event,
    selectable: bool,
    alt: []const u8,

    pub fn lower(self: *const RichText, v: *View, scene: Scene, look: Style, key: Key) !void {
        const letters = merge(scene.letters, look.letters);
        try v.richText(key, self.spans, low.sized(ui.view.RichTextOptions(Event), .{
            .font_size = low.px(letters.size),
            .weight = @backingInt(letters.weight orelse .regular),
            .family = low.familyOf(scene, letters.face),
            .italic = letters.italic orelse false,
            .color = scene.input(look.paint.foreground),
            .text_align = switch (letters.alignment orelse .left) {
                .left => .left,
                .center => .center,
                .right => .right,
            },
            .wrap = if (look.layout.wrap orelse true) .word else .none,
            .max_lines = if (letters.lines) |n| n else null,
            .overflow = if (letters.truncate orelse false) .ellipsis else .clip,
            .selectable = self.selectable,
            .accessible_name = if (self.alt.len > 0) self.alt else null,
            .link = low.handler([]const u8, self.link),
        }, &look.layout));
    }
};

pub const Particles = struct {
    options: ui.motion_spec.Particles,
    start: style_mod.ThemeColor,
    end: style_mod.ThemeColor,

    pub fn lower(self: *const Particles, v: *View, scene: Scene, look: Style, key: Key) !void {
        var options = self.options;
        options.width = low.length(look.layout.width) orelse .fill;
        options.height = low.length(look.layout.height) orelse .fill;
        options.color_start = scene.color(self.start);
        options.color_end = scene.color(self.end);
        try v.particles(key, options);
    }
};

/// A box whose background is drawn by a shader of the app.
pub const Material = struct {
    id: ui.view.MaterialId,
    uniforms: []const u8,
    textures: []const ui.view.ImageSource,
    tint: core_mod.color.Rgba,
    children: []const Node,

    pub fn lower(self: *const Material, v: *View, outer: Scene, look: Style, key: Key) !void {
        var shadows: [3]ui.view.Shadow = undefined;
        var inside = try v.material(key, self.id, self.uniforms, self.textures, .{
            .tint = self.tint,
            .container = try low.container(
                outer,
                &look,
                low.shadowsOf(outer, &look, &shadows),
            ),
        });
        try inner(&inside, outer, look, self.children);
    }
};

/// Makes a part of the tree later, when the engine knows what to make: which
/// cell of a grid came into sight, how much room there is.
pub const Maker = struct {
    target: *anyopaque,
    function: usize,
    call: *const fn (Maker, *node.Core, usize, usize) Node,
};

/// What is kept in the window to call a `Maker` with.
const Kept = struct {
    maker: Maker,
    scene: Scene,
    columns: []const engine.Column = &.{},
    row: ?Maker = null,
    row_height: f32 = 0,

    /// Called by the keeper.
    pub fn deinit(self: *Kept, gpa: std.mem.Allocator) void {
        gpa.free(self.columns);
    }

    fn build(self: *Kept, v: *View, maker: Maker, a: usize, b: usize, key: Key) !void {
        const base = self.scene.core;
        var arena = std.heap.ArenaAllocator.init(base.keeper.gpa);
        defer arena.deinit();
        var core = base.within(arena.allocator(), self.scene.theme);
        const made = maker.call(maker, &core, a, b);
        if (core.failed) |err| return err;
        var scene = self.scene;
        scene.core = &core;
        try low.one(v, scene, made, key);
    }

    fn cell(self: *Kept, v: *View, row: usize, column: usize) anyerror!void {
        try self.build(v, self.maker, row, column, .name("~cell"));
    }

    fn adapted(self: *Kept, v: *View, layout: usize) anyerror!void {
        try self.build(v, self.maker, layout, 0, .item(layout));
    }

    fn tableRow(self: *Kept, v: *View, index: usize) anyerror!void {
        var options: engine.TableRowOptions(Event) = .{
            .columns = self.columns,
            .index = index,
            .height = self.row_height,
        };
        if (self.row) |describe| {
            const base = self.scene.core;
            var arena = std.heap.ArenaAllocator.init(base.keeper.gpa);
            defer arena.deinit();
            var core = base.within(arena.allocator(), self.scene.theme);
            const made = describe.call(describe, &core, index, 0);
            if (core.failed) |err| return err;
            if (made.element) |element| {
                const given: *const TableRow = @ptrCast(@alignCast(element.kind.widget.data));
                options.selected = given.selected;
                options.striped = given.striped;
                options.accessible_name = given.label;
                options.activate = given.click;
                options.secondary_activate = given.secondary;
                options.select = low.handler(engine.SelectEvent, given.select);
                return self.cells(v, if (element.key) |key| key else .item(index), options);
            }
        }
        try self.cells(v, .item(index), options);
    }

    fn cells(self: *Kept, v: *View, key: Key, options: engine.TableRowOptions(Event)) !void {
        var row = try v.tableRow(key, options);
        for (0..self.columns.len) |column| {
            var place = try row.cell();
            var scene = self.scene;
            scene.pressed_by_parent = options.activate != null or options.select != null;
            const plain_scene = self.scene;
            defer self.scene = plain_scene;
            self.scene = scene;
            try self.build(&place, self.maker, options.index, column, .name("~cell"));
        }
    }
};

/// What the app says about one row of a table, passed through a `Node`.
pub const TableRow = struct {
    selected: bool,
    striped: bool,
    label: []const u8,
    click: ?Event,
    secondary: ?Event,
    select: ?Event,

    pub fn lower(_: *const TableRow, _: *View, _: Scene, _: Style, _: Key) !void {}
};

/// `scene` in words that outlive the build.
fn keptScene(outer: Scene, look: Style) !Scene {
    var scene = outer;
    scene.letters = merge(outer.letters, look.letters);
    scene.pressed_by_parent = false;
    scene.centred = false;
    scene.frame = .{};
    if (scene.letters.face) |*face| {
        if (face.name.len > 0) face.name = try outer.core.keeper.text(face.name);
    }
    return scene;
}

pub const Table = struct {
    options: engine.TableOptions(Event),
    cell: Maker,
    row: ?Maker,

    pub fn lower(self: *const Table, v: *View, outer: Scene, look: Style, key: Key) !void {
        const keeper = outer.core.keeper;
        // Rows are made as they come into sight, when this build is gone.
        const columns = try keeper.gpa.dupe(engine.Column, self.options.columns);
        errdefer keeper.gpa.free(columns);
        for (columns) |*column| column.title = try keeper.text(column.title);
        const kept = try keeper.keep(Kept{
            .maker = self.cell,
            .scene = try keptScene(outer, look),
            .columns = columns,
            .row = self.row,
            .row_height = self.options.row_height,
        });
        var options = self.options;
        options.columns = columns;
        options.container = try box(outer, growing(&look), look);
        try v.table(key, options, kept, Kept.tableRow);
    }
};

pub const Cells = struct {
    options: View.VirtualGridOptions,
    cell: Maker,

    pub fn lower(self: *const Cells, v: *View, outer: Scene, look: Style, key: Key) !void {
        const kept = try outer.core.keeper.keep(Kept{
            .maker = self.cell,
            .scene = try keptScene(outer, look),
        });
        var options = self.options;
        options.container = try low.container(outer, &look, &.{});
        try v.virtualGrid(key, options, kept, Kept.cell);
    }
};

/// A part that depends on how much room it gets.
pub const Adaptive = struct {
    breakpoints: []const f32,
    by_height: bool,
    content: Maker,

    pub fn lower(self: *const Adaptive, v: *View, outer: Scene, look: Style, key: Key) !void {
        const kept = try outer.core.keeper.keep(Kept{
            .maker = self.content,
            .scene = try keptScene(outer, look),
        });
        try v.adaptive(key, .{
            .breakpoints = self.breakpoints,
            .by_height = self.by_height,
            .container = try low.container(outer, &look, &.{}),
        }, kept, Kept.adapted);
    }
};
