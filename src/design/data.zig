//! The parts of `UI` for many things at once: tables, trees, grids of cells
//! and lists to choose from or put in order.
const std = @import("std");
const engine = @import("../ui/widgets.zig");
const ui_mod = @import("../ui/root.zig");
const tracks = @import("../ui/grid.zig");
const key_mod = @import("key.zig");
const node = @import("node.zig");
const lower = @import("lower.zig");
const style_mod = @import("style.zig");
const widgets = @import("widgets.zig");
const Source = @import("source.zig").Source;
const Event = @import("event.zig").Event;
const Style = style_mod.Style;
const ThemeColor = style_mod.ThemeColor;
const Core = node.Core;

/// How big a column or row of a `UI.grid` is:
/// `.fixed(.{ .px = 200 })`, `.minmax(.{ .px = 160 }, .{ .fr = 1 })`.
pub const Track = tracks.Track;
/// The columns or rows of a `UI.grid`.
pub const Tracks = tracks.Template;
pub const Column = engine.Column;
pub const Sort = engine.Sort;
pub const ColumnWidth = engine.ColumnWidth;
pub const Selection = engine.Selection;
pub const SelectEvent = engine.SelectEvent;
pub const DropMove = engine.DropMove;
/// The rows in sight, as `UI.list` sends them.
pub const ListRange = ui_mod.virtual_list.ListRange;
/// Where the caret is, as a field's `onCaret` sends it.
pub const Caret = ui_mod.text_field.TextCaret;

/// The numbers a shader gets, as they are in memory.
pub const Uniforms = struct {
    bytes: []const u8 = &.{},

    /// From a pointer to an extern struct laid out as the shader has it.
    pub fn of(value: anytype) Uniforms {
        const T = @typeInfo(@TypeOf(value)).pointer.child;
        const is_extern = switch (@typeInfo(T)) {
            .@"struct" => |info| info.layout != .auto,
            else => false,
        };
        if (!is_extern) @compileError("uniforms are an extern struct, as the shader has it");
        return .{ .bytes = std.mem.asBytes(value) };
    }
};

pub fn Data(comptime Self: type, comptime Root: type) type {
    return struct {
        const Node = node.Node;
        // As in `UI`, from `Root`: editors cannot look them up in `Self`.
        const Key = key_mod.KeyOf(Root);
        const Click = *const fn (*Root) void;
        const Handler = Self.Handler;

        fn event(ui: *Self, comptime Value: type, handler: ?Handler(Value)) ?Event {
            return ui.core.eventOf(Root, Value, ui.target, handler);
        }

        fn sends(ui: *Self, comptime Value: type, handler: ?Handler(Value)) ?ui_mod.Handler(Event, Value) {
            return lower.handler(Value, event(ui, Value, handler));
        }

        /// A function of the app that makes a part from one number, or two.
        fn Make(comptime numbers: usize) type {
            return switch (numbers) {
                1 => fn (*const Root, *Self, usize) Node,
                else => fn (*const Root, *Self, usize, usize) Node,
            };
        }

        fn maker(ui: *Self, comptime numbers: usize, f: *const Make(numbers)) widgets.Maker {
            const Call = struct {
                fn call(m: widgets.Maker, core: *Core, a: usize, b: usize) Node {
                    const made: *const Make(numbers) = @ptrFromInt(m.function);
                    const target: *Root = @ptrCast(@alignCast(m.target));
                    var inside: Self = .{ .core = core, .target = target };
                    return if (numbers == 1) made(target, &inside, a) else made(target, &inside, a, b);
                }
            };
            return .{ .target = ui.target, .function = @intFromPtr(f), .call = Call.call };
        }

        pub const GridOptions = struct {
            key: ?Key = null,
            /// What screen readers call it.
            label: []const u8 = "",
            /// `.{ .count = 3 }` shares the width among three.
            /// `.autoFill(&.{.minmax(.{ .px = 160 }, .{ .fr = 1 })})` makes as
            /// many as fit.
            columns: Tracks = .none,
            rows: Tracks = .none,
            /// Of rows that `rows` says nothing about.
            auto_rows: []const Track = &.{},
            /// The order in which children without a place fill it.
            flow: tracks.Flow = .row,
            /// What is inside, in order.
            children: []const Node = &.{},
            style: Style = .{},
        };

        /// Children in columns and rows. A child says with its style how many
        /// it covers (`colSpan`, `rowSpan`) or where it sits (`at`).
        pub fn grid(ui: *Self, options: GridOptions) Node {
            const core = ui.core;
            const kept = core.arena.create(node.Grid) catch |err| {
                core.fail(err);
                return .empty;
            };
            kept.* = .{
                .columns = template(core, options.columns),
                .rows = template(core, options.rows),
                .auto_rows = core.slice(Track, options.auto_rows),
                .flow = options.flow,
            };
            return ui.make(options.key, options.style, .{ .box = .{
                .label = core.copy(options.label),
                .children = core.slice(Node, options.children),
                .grid = kept,
            } });
        }

        fn template(core: *Core, wanted: Tracks) Tracks {
            return switch (wanted) {
                .none, .count => wanted,
                .tracks => |list| .{ .tracks = core.slice(Track, list) },
                .repeat => |r| .{ .repeat = .{
                    .times = r.times,
                    .tracks = core.slice(Track, r.tracks),
                } },
            };
        }

        pub const TableOptions = struct {
            key: ?Key = null,
            /// What screen readers call it.
            label: []const u8 = "",
            /// The columns, from the left.
            columns: []const Column,
            /// How many rows there are. Only those in sight are made.
            count: usize,
            /// Pixels.
            row_height: f32 = 34,
            /// Makes what is in a row and column.
            cell: *const Make(2),
            /// Says more about a row: `ui.tableRow(.{ .selected = ... })`.
            row: ?*const Make(1) = null,
            /// The column with the arrow. The app does the sorting.
            sort: ?Sort = null,
            /// Gets the column whose title was pressed.
            onSort: ?*const fn (*Root, usize) void = null,
            /// The user made a column wider or narrower. The table remembers
            /// it by itself.
            onResize: ?*const fn (*Root, ColumnWidth) void = null,
            /// With it, columns can be dragged to another place.
            onMove: ?*const fn (*Root, DropMove) void = null,
            /// Ctrl and Shift choose several rows.
            multi_select: bool = false,
            style: Style = .{},
        };

        /// Rows and columns with titles, for any number of rows. Give it a
        /// height, or `grow`.
        pub fn table(ui: *Self, options: TableOptions) Node {
            const core = ui.core;
            const columns = core.arena.dupe(Column, options.columns) catch |err| {
                core.fail(err);
                return .empty;
            };
            for (columns) |*column| column.title = core.copy(column.title);
            return core.widget(ui.keyOf(options.key), options.style, widgets.Table{
                .options = .{
                    .columns = columns,
                    .count = options.count,
                    .row_height = options.row_height,
                    .sort = options.sort,
                    .sort_change = sends(ui, usize, options.onSort),
                    .column_resize = sends(ui, ColumnWidth, options.onResize),
                    .column_move = sends(ui, DropMove, options.onMove),
                    .multi_select = options.multi_select,
                    .accessible_name = core.copy(options.label),
                },
                .cell = maker(ui, 2, options.cell),
                .row = if (options.row) |row| maker(ui, 1, row) else null,
            });
        }

        pub const TableRowOptions = struct {
            /// Needed when rows change places.
            key: ?Key = null,
            /// What screen readers call it.
            label: []const u8 = "",
            /// Whether it is chosen.
            selected: bool = false,
            /// A slightly different background, for every other row.
            striped: bool = false,
            /// Called when it is pressed, or chosen with Enter.
            onClick: ?Click = null,
            /// Called on a right click.
            onRightClick: ?Click = null,
            /// It was chosen, with a click or the keys. See `zer0.Selection`.
            onSelect: ?*const fn (*Root, SelectEvent) void = null,
        };

        /// What `TableOptions.row` returns.
        pub fn tableRow(ui: *Self, options: TableRowOptions) Node {
            return ui.core.widget(ui.keyOf(options.key), .{}, widgets.TableRow{
                .selected = options.selected,
                .striped = options.striped,
                .label = ui.core.copy(options.label),
                .click = event(ui, void, options.onClick),
                .secondary = event(ui, void, options.onRightClick),
                .select = event(ui, SelectEvent, options.onSelect),
            });
        }

        pub const CellsOptions = struct {
            key: ?Key = null,
            /// What it is called, for people and for screen readers.
            label: []const u8 = "",
            /// How many rows there are.
            rows: usize,
            /// How many columns there are.
            columns: usize,
            /// Pixels.
            row_height: f32 = 28,
            column_width: f32 = 100,
            /// One for each, when they are not all the same.
            row_heights: ?[]const f32 = null,
            column_widths: ?[]const f32 = null,
            /// How many of the first stay in sight while the rest scrolls.
            sticky_rows: usize = 0,
            sticky_columns: usize = 0,
            /// Makes what is in a row and column.
            cell: *const Make(2),
            style: Style = .{},
        };

        /// Cells that scroll both ways, of which only those in sight are made:
        /// a spreadsheet.
        pub fn cells(ui: *Self, options: CellsOptions) Node {
            const core = ui.core;
            return core.widget(ui.keyOf(options.key), options.style, widgets.Cells{
                .options = .{
                    .rows = options.rows,
                    .columns = options.columns,
                    .row_height = options.row_height,
                    .column_width = options.column_width,
                    .row_heights = if (options.row_heights) |all| core.slice(f32, all) else null,
                    .column_widths = if (options.column_widths) |all|
                        core.slice(f32, all)
                    else
                        null,
                    .sticky_rows = options.sticky_rows,
                    .sticky_columns = options.sticky_columns,
                    .accessible_name = if (options.label.len > 0)
                        core.copy(options.label)
                    else
                        null,
                },
                .cell = maker(ui, 2, options.cell),
            });
        }

        pub const ListBoxOptions = struct {
            key: ?Key = null,
            /// What screen readers call it.
            label: []const u8 = "",
            /// Ctrl and Shift choose several, and Ctrl+A all.
            multi_select: bool = false,
            /// What is inside, in order.
            children: []const Node,
            style: Style = .{},
        };

        /// A short list the arrow keys and typed letters move in. Its children
        /// are `listItem`s. For a long one see `list`.
        pub fn listBox(ui: *Self, options: ListBoxOptions) Node {
            return holder(ui, options, .list);
        }

        /// Things in things. Its children are `treeItem`s.
        pub fn tree(ui: *Self, options: ListBoxOptions) Node {
            return holder(ui, options, .tree);
        }

        /// A row of buttons the arrow keys move in, as one stop for Tab.
        pub fn toolbar(ui: *Self, options: ListBoxOptions) Node {
            return holder(ui, options, .toolbar);
        }

        fn holder(
            ui: *Self,
            options: ListBoxOptions,
            role: @FieldType(widgets.ListBox, "role"),
        ) Node {
            const core = ui.core;
            return core.widget(ui.keyOf(options.key), options.style, widgets.ListBox{
                .options = .{
                    .accessible_name = core.copy(options.label),
                    .multi_select = options.multi_select,
                },
                .role = role,
                .children = core.slice(Node, options.children),
            });
        }

        pub const ListItemOptions = struct {
            key: ?Key = null,
            /// The first line.
            label: []const u8,
            /// Quieter, at the end: a size, a date.
            detail: []const u8 = "",
            /// A mark before the label.
            icon: ?node.Icon = null,
            /// Its place in the list, which `onSelect` gets.
            index: usize = 0,
            /// Whether it is chosen.
            selected: bool = false,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// It was chosen, with a click or the keys. See `zer0.Selection`.
            onSelect: ?*const fn (*Root, SelectEvent) void = null,
            /// A click, or Enter.
            onClick: ?Click = null,
            /// Called on a right click.
            onRightClick: ?Click = null,
            style: Style = .{},
        };

        pub fn listItem(ui: *Self, options: ListItemOptions) Node {
            const core = ui.core;
            const Item = widgets.Engine("listItem", engine.ListItemOptions(Event));
            return core.widget(ui.keyOf(options.key), options.style, Item{ .options = .{
                .label = core.copy(options.label),
                .detail = core.copy(options.detail),
                .glyph = options.icon,
                .index = options.index,
                .selected = options.selected,
                .enabled = options.enabled,
                .select = sends(ui, SelectEvent, options.onSelect),
                .activate = event(ui, void, options.onClick),
                .secondary_activate = event(ui, void, options.onRightClick),
            } });
        }

        pub const TreeItemOptions = struct {
            key: ?Key = null,
            /// The words on it.
            label: []const u8,
            /// A mark before the label.
            icon: ?node.Icon = null,
            /// What is under it. With any it can be opened.
            children: []const Node = &.{},
            /// It can be opened though nothing is under it yet.
            expandable: bool = false,
            /// Open the first time it is shown. After that it remembers.
            initially_open: bool = false,
            /// Its place among those shown, which `onSelect` gets.
            index: usize = 0,
            /// Whether it is chosen.
            selected: bool = false,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// Called when it is clicked, with the keys that were held.
            onSelect: ?*const fn (*Root, SelectEvent) void = null,
            /// A click, or Enter. Without it a click opens and closes it.
            onClick: ?Click = null,
            style: Style = .{},
        };

        pub fn treeItem(ui: *Self, options: TreeItemOptions) Node {
            const core = ui.core;
            return core.widget(ui.keyOf(options.key), options.style, widgets.TreeItem{
                .options = .{
                    .label = core.copy(options.label),
                    .glyph = options.icon,
                    .expandable = options.expandable or options.children.len > 0,
                    .initially_open = options.initially_open,
                    .selected = options.selected,
                    .enabled = options.enabled,
                    .index = options.index,
                    .activate = event(ui, void, options.onClick),
                    .select = sends(ui, SelectEvent, options.onSelect),
                },
                .children = core.slice(Node, options.children),
            });
        }

        pub const SelectableOptions = struct {
            /// Something that can be pressed: a `button` or a `card`.
            content: Node,
            index: usize,
            onSelect: *const fn (*Root, SelectEvent) void,
        };

        /// Makes its content something to choose, as a `listItem` is, for
        /// cards in a grid. The key is that of the content.
        pub fn selectable(ui: *Self, options: SelectableOptions) Node {
            const element = options.content.element orelse return .empty;
            return ui.core.widget(element.key, .{}, widgets.Selectable{
                .content = options.content,
                .index = options.index,
                .select = event(ui, SelectEvent, options.onSelect).?,
            });
        }

        pub const DropListOptions = struct {
            key: ?Key = null,
            /// What screen readers call it.
            label: []const u8 = "",
            /// Tells lists apart in what `onMove` gets.
            id: u32 = 0,
            /// Things move between lists of the same group only.
            group: u16 = 0,
            /// Which way it runs.
            direction: enum { vertical, horizontal } = .vertical,
            /// The app moves the thing, see `zer0.DropMove.apply`.
            onMove: ?*const fn (*Root, DropMove) void = null,
            /// What is inside, in order.
            children: []const Node,
            style: Style = .{},
        };

        /// A list whose children can be dragged to another place in it, or to
        /// another list of the same group. Alt and the arrow keys do the same.
        /// Give the children keys.
        pub fn dropList(ui: *Self, options: DropListOptions) Node {
            const core = ui.core;
            return core.widget(ui.keyOf(options.key), options.style, widgets.ListBox{
                .options = .{},
                .role = .drop,
                .zone = .{
                    .id = options.id,
                    .group = options.group,
                    .axis = switch (options.direction) {
                        .vertical => .vertical,
                        .horizontal => .horizontal,
                    },
                    .accessible_name = core.copy(options.label),
                    .move = sends(ui, DropMove, options.onMove),
                },
                .children = core.slice(Node, options.children),
            });
        }

        /// Words that look different from those around them.
        pub const Span = struct {
            /// The words.
            text: []const u8,
            /// How bold they are.
            weight: ?style_mod.Weight = null,
            /// Slanted letters.
            italic: ?bool = null,
            /// Their colour. Null is that of the paragraph, or of links.
            color: ?ThemeColor = null,
            /// Pixels.
            size: ?f32 = null,
            /// Letters of equal width, as for code.
            mono: bool = false,
            /// A line under them. Null is only for links.
            underline: ?bool = null,
            /// A line through them.
            strike: bool = false,
            /// Makes it a link; `onLink` gets this.
            link: []const u8 = "",
        };

        pub const RichTextOptions = struct {
            key: ?Key = null,
            /// The pieces, one after the other.
            spans: []const Span,
            /// Called with the `link` of the piece that was pressed.
            onLink: ?*const fn (*Root, []const u8) void = null,
            /// The text can be selected and copied.
            selectable: bool = false,
            /// Said in the place of the words.
            alt: []const u8 = "",
            style: Style = .{},
        };

        /// A paragraph of words that do not all look the same.
        pub fn richText(ui: *Self, options: RichTextOptions) Node {
            const core = ui.core;
            const out = core.arena.alloc(ui_mod.rich_text.Span, options.spans.len) catch |err| {
                core.fail(err);
                return .empty;
            };
            for (out, options.spans) |*to, span| to.* = spanOf(core, span);
            return core.widget(ui.keyOf(options.key), options.style, widgets.RichText{
                .spans = out,
                .link = event(ui, []const u8, options.onLink),
                .selectable = options.selectable,
                .alt = core.copy(options.alt),
            });
        }

        fn spanOf(core: *node.Core, span: Span) ui_mod.rich_text.Span {
            const is_link = span.link.len > 0;
            const color = span.color orelse if (is_link) ThemeColor.primary else null;
            return .{
                .text = core.copy(span.text),
                .weight = if (span.weight) |weight| @backingInt(weight) else null,
                .italic = span.italic,
                .color = if (color) |c| c.resolve(core.theme) else null,
                .size = span.size,
                .family = if (span.mono) "monospace" else null,
                .underline = span.underline orelse is_link,
                .strike = span.strike,
                .link = if (is_link) core.copy(span.link) else null,
            };
        }

        pub const AdaptiveOptions = struct {
            key: ?Key = null,
            /// Pixels, smallest first, four at most.
            breakpoints: []const f32,
            /// Go by the height and not the width.
            by_height: bool = false,
            /// Gets how many breakpoints fit: 0 when it is narrowest.
            content: *const Make(1),
            style: Style = .{},
        };

        /// A part that looks different in little room than in much. It goes by
        /// the room it gets and not by the size of the window.
        pub fn adaptive(ui: *Self, options: AdaptiveOptions) Node {
            return ui.core.widget(ui.keyOf(options.key), options.style, widgets.Adaptive{
                .breakpoints = ui.core.slice(f32, options.breakpoints),
                .by_height = options.by_height,
                .content = maker(ui, 1, options.content),
            });
        }

        pub const MaterialOptions = struct {
            key: ?Key = null,
            /// What `Application.registerMaterial` returned.
            material: ui_mod.view.MaterialId,
            /// The numbers the shader gets: `.of(&Foil{ .band = 0.3 })`.
            uniforms: Uniforms = .{},
            /// Pictures the shader reads, in its order.
            textures: []const Source = &.{},
            /// Given to the shader as the colour of the box.
            tint: ThemeColor = .white,
            /// What is inside, in order.
            children: []const Node = &.{},
            style: Style = .{},
        };

        /// A box whose background is drawn by a shader.
        pub fn material(ui: *Self, options: MaterialOptions) Node {
            const core = ui.core;
            const textures = core.arena.alloc(
                ui_mod.view.ImageSource,
                options.textures.len,
            ) catch |err| {
                core.fail(err);
                return .empty;
            };
            for (textures, options.textures) |*to, from| to.* = from.toImage();
            return core.widget(ui.keyOf(options.key), options.style, widgets.Material{
                .id = options.material,
                .uniforms = core.slice(u8, options.uniforms.bytes),
                .textures = textures,
                .tint = options.tint.resolve(core.theme),
                .children = core.slice(Node, options.children),
            });
        }

        pub const ParticlesOptions = struct {
            key: ?Key = null,
            /// Dots a second. 0 for `Window.burst` only.
            rate: f32 = 30,
            /// At once, when it is first shown.
            burst: u16 = 0,
            /// The largest it can be.
            max: u16 = 128,
            /// Another number gives other chances.
            seed: u32 = 1,
            /// Between these two: how long a dot lives, how fast it starts and
            /// which way, in degrees. 0 is to the right and 90 down.
            lifetime_ms: [2]f32 = .{ 400, 1000 },
            speed: [2]f32 = .{ 40, 140 },
            angle: [2]f32 = .{ 0, 360 },
            /// Pixels per second squared, down.
            gravity: f32 = 200,
            drag: f32 = 0.5,
            /// Shares of the width and height.
            origin: [2]f32 = .{ 0.5, 0.5 },
            /// At the start and the end of a dot.
            size: [2]f32 = .{ 6, 1 },
            /// What a particle looks like when it starts.
            from: ThemeColor = .primary,
            /// What it looks like at the end of its life.
            to: ThemeColor = .transparent,
            style: Style = .{},
        };

        /// Dots that fly: sparks, snow, confetti.
        pub fn particles(ui: *Self, options: ParticlesOptions) Node {
            return ui.core.widget(ui.keyOf(options.key), options.style, widgets.Particles{
                .options = .{
                    .rate = options.rate,
                    .burst = options.burst,
                    .max = options.max,
                    .seed = options.seed,
                    .lifetime_ms = options.lifetime_ms,
                    .speed = options.speed,
                    .angle_deg = options.angle,
                    .gravity = options.gravity,
                    .drag = options.drag,
                    .origin = options.origin,
                    .size = options.size,
                },
                .start = options.from,
                .end = options.to,
            });
        }
    };
}
