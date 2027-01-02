//! Hands the tree of a view to the engine: each `Node` becomes one or a few of
//! the nodes `ui/view.zig` stages, with the theme, the style and what is
//! inherited from around it worked out.
const std = @import("std");
const ui = @import("../ui/root.zig");
const core_mod = @import("../core/root.zig");
const node = @import("node.zig");
const style_mod = @import("style.zig");
const Theme = @import("theme.zig").Theme;
const source_mod = @import("source.zig");
const merge_mod = @import("merge.zig");
const merge = merge_mod.merge;
const over = merge_mod.over;
const behaviour = @import("behaviour.zig");
const Event = @import("event.zig").Event;

const Rgba = core_mod.color.Rgba;
const Insets = core_mod.geometry.Insets;
const PropTag = ui.props.PropTag;
const View = ui.View(Event);
const Input = ui.Input(Rgba);
const Style = style_mod.Style;
const Element = node.Element;
const Node = node.Node;
const Caret = ui.text_field.TextCaret;

/// What the window does for the tree it shows.
pub const Services = struct {
    ctx: *anyopaque,
    /// Loads a font the app brought, the first time it is used, and returns
    /// the name the engine knows it by.
    font: *const fn (*anyopaque, source_mod.Font) []const u8,
    /// Makes another theme known to the engine.
    scope: *const fn (*anyopaque, *const Theme) anyerror!Scope,
};

/// A theme that is not the window's own, in a place where it stays.
pub const Scope = struct { theme: *const Theme, id: ui.ids.ThemeId };

/// What a node gets from those around it.
pub const Scene = struct {
    core: *node.Core,
    services: Services,
    /// The window's, or that of the nearest `UI.theme` around.
    theme: *const Theme,
    letters: style_mod.Type = .{},
    /// Inside a button, where presses are the button's.
    pressed_by_parent: bool = false,
    /// The box around it puts its children in the middle.
    centred: bool = false,
    frame: Frame = .{},

    pub fn color(self: *const Scene, which: style_mod.ThemeColor) Rgba {
        return which.resolve(self.theme);
    }

    /// The letters everything starts from in this theme.
    fn startOfText(self: *const Scene) style_mod.Type {
        const t = self.theme;
        const own = t.components.text.font;
        return .{
            .face = .system(own.family orelse t.defaults.font.?),
            .size = .{ .px = t.measure("typography", own.size orelse t.defaults.font_size.?) },
            .weight = own.weight orelse .regular,
        };
    }

    fn textColor(self: *const Scene) style_mod.ThemeColor {
        return self.theme.components.text.foreground orelse self.theme.defaults.foreground.?;
    }

    pub fn input(self: *const Scene, which: ?style_mod.ThemeColor) ?Input {
        return .val(self.color(which orelse return null));
    }
};

/// What is known about the box around a node before anything is laid out.
pub const Frame = struct {
    /// What its children are laid out along.
    along: enum { none, col, row } = .none,
    /// Its children are as wide, or as high, as it is.
    stretches: bool = false,
    /// Its size comes from outside, and not from what is in it.
    fixed_width: bool = false,
    fixed_height: bool = false,

    /// That of a box with this layout in this one.
    pub fn of(outer: Frame, l: *const style_mod.Layout, along: @FieldType(Frame, "along")) Frame {
        const fits = if (l.self) |where| where == .stretch else outer.stretches;
        const grows = (l.grow orelse 0) > 0;
        return .{
            .along = along,
            .stretches = l.items == null or l.items.? == .stretch,
            .fixed_width = if (l.width) |width| switch (width) {
                .px, .steps => true,
                .share => outer.fixed_width,
            } else outer.fixed_width and switch (outer.along) {
                .row => grows,
                .col => fits,
                .none => false,
            },
            .fixed_height = if (l.height) |height| switch (height) {
                .px, .steps => true,
                .share => outer.fixed_height,
            } else outer.fixed_height and switch (outer.along) {
                .row => fits,
                .col => grows,
                .none => false,
            },
        };
    }

    /// What grows takes the room there is, and no more because of what is in
    /// it: a list in it scrolls instead of pushing it out of the window.
    fn leastWidth(self: Frame, l: *const style_mod.Layout) ?ui.props.Length {
        const shares = self.along == .row and self.fixed_width;
        return if (shares and (l.grow orelse 0) > 0) .{ .px = 0 } else null;
    }

    fn leastHeight(self: Frame, l: *const style_mod.Layout) ?ui.props.Length {
        const shares = self.along == .col and self.fixed_height;
        return if (shares and (l.grow orelse 0) > 0) .{ .px = 0 } else null;
    }
};

/// The whole window: the theme's background with the app's view on it.
pub fn window(
    v: *View,
    core: *node.Core,
    services: Services,
    root: Node,
    see_through: bool,
) !void {
    var scene: Scene = .{ .core = core, .services = services, .theme = core.theme };
    scene.letters = scene.startOfText();
    scene.frame = .{
        .along = .col,
        .stretches = true,
        .fixed_width = true,
        .fixed_height = true,
    };

    var page = try v.column("~page", .{
        .width = .{ .percent = 1 },
        .height = .{ .percent = 1 },
        .background = if (see_through) null else .val(scene.color(.background)),
    });
    try late(&page, page.parent_index, .foreground_color, .{ .color = scene.color(scene.textColor()) });
    try children(&page, scene, &.{root});
}

/// One row of a list, in the place the engine made for it.
pub fn listRow(v: *View, scene: Scene, row: Node, index: usize, height: ?f32) !void {
    var element = (row.element orelse return).*;
    if (element.key == null) element.key = .item(index);
    var tall: style_mod.Style = undefined;
    if (height) |h| if (element.style.layout.height == null) {
        tall = element.style.hPx(h);
        element.style = &tall;
    };
    try lower(v, scene, &element, element.key.?);
}

pub fn children(v: *View, scene: Scene, nodes: []const Node) !void {
    var made: Counted = .{};
    for (nodes) |child| {
        const element = child.element orelse continue;
        // A node without a key is known by what it is and how many of its kind
        // come before it, so that it keeps its state when others come and go.
        const key = element.key orelse made.next(element);
        try lower(v, scene, element, key);
    }
}

/// Counts the children without a key, each kind by itself.
const Counted = struct {
    kinds: [@typeInfo(node.Kind).@"union".field_names.len]u32 = @splat(0),
    widgets: [8]struct { name: usize = 0, count: u32 = 0 } = @splat(.{}),

    fn next(self: *Counted, element: *const Element) ui.Key {
        const kind: usize = @backingInt(std.meta.activeTag(element.kind));
        if (element.kind != .widget) return keyOf(kind, take(&self.kinds[kind]));
        const name = element.kind.widget.name;
        for (&self.widgets) |*seen| {
            if (seen.name != 0 and seen.name != @intFromPtr(name.ptr)) continue;
            seen.name = @intFromPtr(name.ptr);
            return keyOf(std.hash.Wyhash.hash(kind, name), take(&seen.count));
        }
        return keyOf(kind, take(&self.kinds[kind]));
    }

    fn take(count: *u32) u32 {
        defer count.* += 1;
        return count.*;
    }

    fn keyOf(kind: u64, count: u32) ui.Key {
        return .item(0x7a65_7230_0000_0000 ^ (kind *% 0x9e37_79b9_7f4a_7c15) +% count);
    }
};

/// One node in the place a widget has for it, under `key` unless it has one.
pub fn one(v: *View, scene: Scene, child: Node, key: ui.Key) !void {
    const element = child.element orelse return;
    try lower(v, scene, element, element.key orelse key);
}

fn lower(v: *View, outer: Scene, element: *Element, key: ui.Key) anyerror!void {
    if (!outer.core.themed) {
        // One theme for all: nobody needs the style as it was before. The
        // next tree is resolved the same way when it is compared with this.
        // The style is in the build's memory, or `Style.none`, which has
        // nothing to resolve.
        @constCast(element.style).resolve(outer.theme);
        return lowerKind(v, outer, element, key, element.style);
    }
    var look = element.style.*;
    const wanted = element.theme orelse {
        look.resolve(outer.theme);
        return lowerKind(v, outer, element, key, &look);
    };

    const scope = try outer.services.scope(outer.services.ctx, wanted);
    var scene = outer;
    scene.theme = scope.theme;
    scene.letters = scene.startOfText();
    // What follows the text around it has to start again in this theme.
    look.resolve(scope.theme);
    switch (element.kind) {
        .box, .text, .icon, .list, .widget => if (look.paint.foreground == null) {
            look.paint.foreground = scene.textColor();
        },
        else => {},
    }
    const first = v.staged.nodes.items.len;
    try lowerKind(v, scene, element, key, &look);
    if (v.staged.nodes.items.len == first) return;
    v.staged.nodes.items[first].theme_id = scope.id;
    try late(v, @intCast(first), .theme_id, .{ .theme = scope.id });
}

fn lowerKind(
    v: *View,
    scene: Scene,
    element: *const Element,
    key: ui.Key,
    look: *const Style,
) anyerror!void {
    switch (element.kind) {
        .box => |*box| try lowerBox(v, scene, look, key, box),
        .text => |*text| try lowerText(v, scene, look, key, text),
        .button => |*button| try lowerButton(v, scene, look, key, button),
        .icon => |icon| {
            const size: f32 = pixels(look.layout.width) orelse 16;
            try v.glyph(key, icon.which, .{
                .size = size,
                .color = scene.input(look.paint.foreground),
                .accessible_name = if (icon.alt.len > 0) icon.alt else null,
                .margin = insets(look.layout.margin),
                .align_self = selfAlign(look.layout),
            });
            if (look.paint.opacity) |n| {
                try late(v, v.lastIndex().?, .opacity, .{ .f32_val = n });
            }
        },
        .divider => |way| {
            const line = scene.theme.components.divider;
            try v.divider(key, .{
                .axis = if (way == .horizontal) .horizontal else .vertical,
                .thickness = line.thickness.?,
                .color = .val(scene.color(line.color.?)),
            });
            const at = v.lastIndex().?;
            try late(v, at, .flex_shrink, .{ .f32_val = 0 });
            // Among centred things a full line is out of place: one about as
            // high as the words beside it.
            if (way == .vertical and scene.centred) {
                try late(v, at, .height, .{ .length = .{ .px = 18 } });
            }
        },
        .spacer => {
            var room = try v.panel(key, .{ .flex_grow = 1, .pointer_transparent = true });
            room.setRole(.none);
        },
        .picture => |picture| {
            try v.image(key, picture.src.toImage(), sized(ui.view.ImageOptions, .{
                .fit = picture.fit,
                .accessible_name = if (picture.alt.len > 0) picture.alt else null,
                .tint = scene.input(picture.tint),
                .mask = picture.tint != null,
                .source_uv = .init(
                    picture.part[0],
                    picture.part[1],
                    picture.part[2],
                    picture.part[3],
                ),
                .corner_radius = px(look.layout.radius) orelse 0,
                .pointer_transparent = true,
            }, &look.layout));
            try finish(v, scene, look);
        },
        .canvas => |canvas| {
            canvas.around.* = .{ .theme = scene.theme, .services = scene.services };
            const version: ?u64 = if (canvas.version) |version| std.hash.Wyhash.hash(
                scene.core.looks_version,
                std.mem.asBytes(&[_]u64{ version, @intFromPtr(scene.theme) }),
            ) else null;
            try v.canvasWith(key, sized(ui.view.CanvasOptions, .{
                .accessible_name = canvas.alt,
                .ctx = canvas.ctx,
                .paint_fn = canvas.draw,
                .measure_fn = canvas.measure,
                // Without a version it is another one each time.
                .revision = @truncate(version orelse @intFromPtr(canvas.ctx)),
                .version = version,
                .corner_radius = px(look.layout.radius) orelse 0,
                .background = scene.input(look.paint.background),
                .role = .image,
                .pointer_transparent = canvas.extras == null,
            }, &look.layout));
            try finish(v, scene, look);
            if (canvas.extras) |extras| try behave(v, v.lastIndex().?, extras);
            // The engine clips a picture to the corners only when asked.
            if (px(look.layout.radius)) |r| if (r > 0) {
                try late(v, v.lastIndex().?, .clip_mode, .{ .clip_val = .rounded });
            };
        },
        .controls => |controls| try v.windowControls(key, .{
            .maximized = scene.core.maximized,
            .width = if (controls.compact) 34 else 46,
            .height = if (controls.compact) 30 else 32,
        }),
        .list => |list| try lowerList(v, scene, look, key, list),
        .widget => |widget| {
            const first = v.staged.nodes.items.len;
            try widget.lower(widget.data, v, scene, look.*, key);
            if (v.staged.nodes.items.len > first) {
                try places(v, @intCast(first), &look.layout);
                try surface(v, scene, @intCast(first), look);
                try ownLetters(v, first, merge(scene.letters, look.letters), scene);
            }
        },
        else => try lowerControl(v, scene, look, key, &element.kind),
    }
    if (element.tip.len > 0) try v.tip(element.tip);
    switch (element.kind) {
        .box, .button, .list => return,
        else => {},
    }
    const layout = &look.layout;
    if (std.meta.eql(layout.cell, style_mod.Cell{})) return;
    try v.place(.{
        .column = layout.cell.column,
        .row = layout.cell.row,
        .column_span = layout.cell.columns orelse 1,
        .row_span = layout.cell.rows orelse 1,
    });
}

/// The words a widget puts in by itself look like those around it. Those that
/// have a size already, a title or what the app put in, keep it.
fn ownLetters(v: *View, first: usize, letters: style_mod.Type, scene: Scene) !void {
    const size = px(letters.size) orelse return;
    const family = familyOf(scene, letters.face);
    for (first..v.staged.nodes.items.len) |i| {
        const at: u32 = @intCast(i);
        const made = &v.staged.nodes.items[i];
        switch (made.kind) {
            .label, .button, .option_row, .checkbox, .toggle_switch => {},
            .radio, .tab, .input => {},
            else => continue,
        }
        const has_own = for (v.staged.propsOf(at)) |prop| switch (prop.tag) {
            .font_size => break true,
            .text_role => if (prop.value.text_role_val != .body) break true,
            else => {},
        } else false;
        if (has_own) continue;
        if (made.font_family_slice == null) made.font_family_slice = family;
        try late(v, at, .font_size, .{ .f32_val = size });
    }
}

/// Where a widget of several parts goes, which its options may not say.
fn places(v: *View, at: u32, l: *const style_mod.Layout) !void {
    if (insets(l.margin)) |room| try late(v, at, .margin, .{ .insets = room });
    if (selfAlign(l)) |where| try late(v, at, .align_self, .{ .align_val = where });
    if (l.grow) |n| try late(v, at, .flex_grow, .{ .f32_val = n });
    if (l.shrink) |n| try late(v, at, .flex_shrink, .{ .f32_val = n });
    inline for (.{
        .{ PropTag.width, l.width },
        .{ PropTag.height, l.height },
        .{ PropTag.min_width, l.min_width },
        .{ PropTag.max_width, l.max_width },
        .{ PropTag.min_height, l.min_height },
        .{ PropTag.max_height, l.max_height },
        .{ PropTag.flex_basis, l.basis },
    }) |side| {
        if (length(side[1])) |n| try late(v, at, side[0], .{ .length = n });
    }
}

fn lowerBox(v: *View, outer: Scene, look: *const Style, key: ui.Key, box: *const node.Box) !void {
    var shadows: [3]ui.view.Shadow = undefined;
    var stops: [3]ui.view.GradientStop = undefined;
    var options = try container(outer, look, shadowsOf(outer, look, &shadows));
    options.gradient = gradientOf(outer, look, &stops);
    options.pointer_transparent = outer.pressed_by_parent and box.extras == null;
    options.window_drag = box.moves_window;
    if (box.extras) |extras| animate(&options, extras);
    if (box.title_bar) {
        options.flex_shrink = options.flex_shrink orelse 0;
        options.align_items = options.align_items orelse .center;
    }

    // What scrolls sideways also lies side by side.
    var scrolls = box.scrolls;
    if (scrolls != null) if (box.extras) |extras| if (extras.scroll) |scroll| {
        scrolls = scroll.direction;
    };

    var inside = if (scrolls) |way|
        try v.scrollWith(key, options, way)
    else if (meshOf(outer, look)) |mesh| blk: {
        var wanted = mesh;
        wanted.container = options;
        break :blk try v.gradient(key, wanted);
    } else if (box.grid) |grid|
        try v.grid(key, .{
            .columns = grid.columns,
            .rows = grid.rows,
            .auto_rows = grid.auto_rows,
            .flow = grid.flow,
            .gap = options.gap,
            .container = options,
        })
    else switch (box.flow) {
        .col => try v.column(key, options),
        .row => try v.row(key, options),
        .stack => try v.overlay(key, options),
    };
    if (box.title_bar) inside.setRole(.toolbar);
    if (box.label.len > 0) try inside.setName(box.label);
    try dress(&inside, outer, inside.parent_index, look);
    if (box.extras) |extras| try behave(&inside, inside.parent_index, extras);

    for (box.shortcuts, 0..) |shortcut, i| {
        const name = try std.fmt.allocPrint(outer.core.arena, "~shortcut{d}", .{i});
        try inside.command(ui.Key.name(name), .{
            .name = shortcut.combo,
            .shortcut = shortcut.combo,
            .action = shortcut.event,
            .in_palette = false,
            .repeats = shortcut.repeats,
        });
    }

    var scene = outer;
    scene.letters = merge(outer.letters, look.letters);
    scene.centred = box.flow == .row and options.align_items == .center;
    scene.frame = .of(outer.frame, &look.layout, if (box.grid != null) .none else switch (box.flow) {
        .col => .col,
        .row => .row,
        .stack => .none,
    });
    if (scrolls) |way| switch (way) {
        .vertical => scene.frame.fixed_height = false,
        .horizontal => scene.frame.fixed_width = false,
        else => scene.frame = .{},
    };
    scene.pressed_by_parent = outer.pressed_by_parent and box.extras == null;
    try children(&inside, scene, box.children);
    if (box.extras) |extras| if (extras.menu.len > 0) {
        if (try inside.contextMenu("~menu", .{})) |opened| {
            var list = opened;
            try menuItems(&list, extras.menu);
        }
    };
}

/// A style's gradient, unless it is a mesh, which the engine has a node for.
fn gradientOf(
    scene: Scene,
    look: *const Style,
    out: *[3]ui.view.GradientStop,
) ?ui.view.Gradient {
    const wanted = look.effects.gradient orelse return null;
    if (wanted.kind == .mesh) return null;
    var n: usize = 0;
    for ([_]?style_mod.ThemeColor{ wanted.from, wanted.via, wanted.to }, 0..) |maybe, i| {
        const color = maybe orelse continue;
        const half = @as(f32, @floatFromInt(i)) / 2;
        out[n] = .{
            .position = std.math.lerp(wanted.from_at, wanted.to_at, half),
            .color = .val(scene.color(color)),
        };
        n += 1;
    }
    const turn = std.math.degreesToRadians(wanted.angle);
    const c = wanted.center;
    // A line through the middle, as long as the box is in that direction.
    const reach = (@abs(@cos(turn)) + @abs(@sin(turn))) / 2;
    const x = @cos(turn) * reach;
    const y = @sin(turn) * reach;
    return .{
        .kind = switch (wanted.kind) {
            .linear => .linear,
            .radial => .radial,
            .conic => .conic,
            .mesh => unreachable,
        },
        .stops = out[0..n],
        .axis = switch (wanted.kind) {
            .linear => .{ 0.5 - x, 0.5 - y, 0.5 + x, 0.5 + y },
            .radial => .{ c[0], c[1], wanted.radius, 0 },
            .conic => .{ c[0], c[1], turn, 0 },
            .mesh => unreachable,
        },
    };
}

fn meshOf(scene: Scene, look: *const Style) ?ui.view.GradientOptions {
    const wanted = look.effects.gradient orelse return null;
    if (wanted.kind != .mesh) return null;
    return .{
        .kind = .mesh,
        .start_color = .val(scene.color(wanted.from)),
        .end_color = .val(scene.color(wanted.via orelse wanted.from)),
        .extra_a = .val(scene.color(wanted.to)),
        .extra_b = .val(scene.color(wanted.last orelse wanted.to)),
    };
}

/// What an `Extras` has for the engine's containers.
fn animate(options: *ui.view.ContainerOptions, extras: *const behaviour.Extras) void {
    if (extras.motion) |motion| {
        options.enter = motion.enter;
        options.exit = motion.exit;
        options.animate = motion.animate;
        options.animate_layout = motion.layout;
        options.transition_key = if (motion.shared.len > 0) motion.shared else null;
        options.loop = motion.loop;
        options.scroll_link = motion.scroll;
        options.drag = motion.drag;
    }
    if (extras.scroll) |scroll| {
        options.scroll_motion = scroll.motion;
        options.scrollbars = scroll.bars;
        options.smooth_wheel = scroll.smooth_wheel;
    }
}

/// The handlers of node `at`, the one added last.
fn behave(v: *View, at: u32, extras: *const behaviour.Extras) !void {
    const made = &v.staged.nodes.items[at];
    if (extras.focusable or extras.drag != null) {
        made.focusable = true;
        made.actionable = true;
    }
    if (extras.drag) |event| {
        try v.recordAction(at, .drag, event);
        const own = if (extras.motion) |motion| motion.drag != null else false;
        if (!own) try late(v, at, .draggable, .{ .bool_val = true });
    }
    if (extras.settled) |event| try v.recordAction(at, .value_change, event);
    if (extras.secondary) |event| try v.recordAction(at, .secondary_activate, event);
    if (extras.typing) |typing| try takeText(v, at, &typing);
    try v.handlersOf(at, extras.handlers);
}

/// Where typed text goes, for the input method. Byte places are whole
/// numbers, which a float holds exactly far beyond the 4000 that are used.
fn takeText(v: *View, at: u32, typing: *const behaviour.Typing) !void {
    const caret = typing.caret;
    const around = typing.around;
    const most: u32 = @intCast(around.text.len);
    try late(v, at, .typing_caret, .{ .f32x4 = .{
        caret.origin.x,
        caret.origin.y,
        caret.size.width,
        caret.size.height,
    } });
    try late(v, at, .typing_how, .{ .f32x4 = .{
        @floatFromInt(@backingInt(typing.purpose)),
        @floatFromInt(@min(around.caret, most)),
        @floatFromInt(@min(around.anchor orelse around.caret, most)),
        0,
    } });
    const text = if (most > 0) try v.staged.copyString(around.text) else null;
    v.staged.nodes.items[at].placeholder_slice = text;
}

pub fn menuItems(list: *View, items: []const node.MenuEntry) anyerror!void {
    for (items, 0..) |item, i| switch (item.kind) {
        .divider => try list.menuDivider(i),
        .heading => try list.menuHeading(i, item.label),
        .submenu => if (try list.submenu(i, .{
            .label = item.label,
            .glyph = item.icon,
            .enabled = item.enabled,
        })) |opened| {
            var inside = opened;
            try menuItems(&inside, item.items);
        },
        .item => try list.menuItem(i, .{
            .label = item.label,
            .glyph = item.icon,
            .shortcut = item.shortcut,
            .checked = item.checked,
            .enabled = item.enabled,
            .danger = item.danger,
            .keep_open = item.keep_open,
            .activate = item.event,
        }),
    };
}

fn lowerText(v: *View, outer: Scene, own: *const Style, key: ui.Key, text: anytype) !void {
    const usual = outer.core.looks.text(outer.theme, text.number);
    const words: Words = .{
        .value = text.value,
        .heading = text.heading,
        .selectable = text.selectable,
        .tabular = text.number,
    };
    // Size and weight came down from the window already.
    var letters = usual.look.letters;
    over(style_mod.Type, &letters, &outer.letters);
    over(style_mod.Type, &letters, &own.letters);
    if (usual.is_bare and own.hasOnly(of_a_label)) {
        const color = own.paint.foreground orelse usual.look.paint.foreground;
        return writeLabel(v, outer, &letters, color, &own.layout, key, words);
    }

    var look = usual.look;
    over(Style, &look, own);
    look.letters = letters;
    if (look.hasOnly(of_a_label)) return label(v, outer, &look, key, words);

    // Room inside, a background, a fixed height: a box with the text in it.
    var shadows: [3]ui.view.Shadow = undefined;
    var around = look;
    around.layout.wrap = null;
    if (around.layout.justify == null) around.layout.justify = .center;
    var options = try container(outer, &around, shadowsOf(outer, &look, &shadows));
    options.pointer_transparent = true;
    var inside = try v.column(key, options);
    inside.setRole(.none);
    try dress(&inside, outer, inside.parent_index, &around);

    var inner: Style = .{ .letters = look.letters };
    inner.layout.wrap = look.layout.wrap;
    return label(&inside, outer, &inner, ui.Key.name("~words"), words);
}

pub const Words = struct {
    value: []const u8,
    heading: u8 = 0,
    selectable: bool = false,
    tabular: bool = false,
    alt: ?[]const u8 = null,
};

/// What a label can do by itself. Anything else needs a box around it.
const of_a_label: []const []const u8 = &.{
    "letters",
    "paint.foreground",
    "layout.width",
    "layout.min_width",
    "layout.max_width",
    "layout.margin",
    "layout.grow",
    "layout.shrink",
    "layout.basis",
    "layout.self",
    "layout.wrap",
    // Placed with everything else.
    "layout.cell",
};

pub fn label(v: *View, scene: Scene, look: *const Style, key: ui.Key, words: Words) !void {
    const color = look.paint.foreground;
    return writeLabel(v, scene, &look.letters, color, &look.layout, key, words);
}

fn writeLabel(
    v: *View,
    scene: Scene,
    letters: *const style_mod.Type,
    color: ?style_mod.ThemeColor,
    layout: *const style_mod.Layout,
    key: ui.Key,
    words: Words,
) !void {
    const cut = letters.truncate orelse false;
    const tabular = letters.tabular orelse words.tabular;
    const wraps = layout.wrap orelse false;
    var options = sized(ui.view.LabelOptions, .{
        .font_size = px(letters.size),
        .weight = @backingInt(letters.weight orelse .regular),
        .family = familyOf(scene, letters.face),
        .italic = letters.italic orelse false,
        .letter_spacing = letters.tracking orelse 0,
        .line_height = letters.leading,
        .color = scene.input(color),
        .text_align = switch (letters.alignment orelse .left) {
            .left => .left,
            .center => .center,
            .right => .right,
        },
        .wrap = if (letters.anywhere orelse false) .glyph else if (wraps) .word else .none,
        .max_lines = if (letters.lines) |n| n else null,
        .overflow = if (cut) .ellipsis else .clip,
        .heading_level = words.heading,
        .accessible_name = words.alt,
        .selectable = words.selectable,
        .features = if (tabular) &.{.{ .tag = "tnum".* }} else &.{},
        .pointer_transparent = !words.selectable,
    }, layout);
    if (cut or wraps) options.min_width = options.min_width orelse .{ .px = 0 };
    try v.label(key, words.value, options);
    const at = v.lastIndex().?;
    if (layout.shrink) |n| try late(v, at, .flex_shrink, .{ .f32_val = n });
    if (length(layout.basis)) |n| try late(v, at, .flex_basis, .{ .length = n });
}

fn lowerButton(v: *View, outer: Scene, own: *const Style, key: ui.Key, button: *const node.Button) !void {
    var look = outer.core.looks.button(outer.theme, button.variant, button.size).*;
    over(Style, &look, own);
    var shadows: [3]ui.view.Shadow = undefined;
    var options = try container(outer, &look, shadowsOf(outer, &look, &shadows));
    if (button.extras) |extras| animate(&options, extras);
    options.flex_shrink = options.flex_shrink orelse 0;
    if (button.content == null) {
        // Its label is a line of text: `.justify(.start)` is the side it starts.
        if (own.layout.justify) |side| switch (side) {
            .start, .center, .end => {
                options.align_items = switch (side) {
                    .start => .start,
                    .end => .end,
                    else => .center,
                };
                options.justify_content = null;
            },
            else => {},
        };
        options.justify_content = options.justify_content orelse .center;
        options.align_items = options.align_items orelse
            switch (look.letters.alignment orelse .center) {
                .left => .start,
                .center => .center,
                .right => .end,
            };
    }

    var inside = try v.interactive(key, options, .{
        .accessible_name = button.label,
        .enabled = .val(button.enabled),
        .selected = .val(button.selected),
        .activate = button.click,
        .focusable = button.tab_stop,
    });
    const at = inside.parent_index;
    try dress(&inside, outer, at, &look);
    if (button.busy) inside.staged.nodes.items[at].busy = true;
    if (button.expanded) |open| try late(&inside, at, .expanded, .{ .bool_val = open });
    if (button.extras) |extras| try behave(&inside, at, extras);

    var scene = outer;
    scene.letters = merge(outer.letters, look.letters);
    scene.letters.alignment = null;
    scene.pressed_by_parent = true;
    scene.centred = false;
    scene.frame = .{};
    if (button.content) |content| return children(&inside, scene, &.{content});

    const words: Words = .{ .value = button.label };
    const name = ui.Key.name("~label");
    const mark = button.icon orelse
        return writeLabel(&inside, scene, &scene.letters, null, &.{}, name, words);
    var row = try inside.row(ui.Key.name("~face"), .{
        .gap = px(look.layout.gap) orelse 8,
        .align_items = .center,
        .pointer_transparent = true,
    });
    try row.glyph(ui.Key.name("~icon"), mark, .{});
    if (button.label.len > 0) {
        try writeLabel(&row, scene, &scene.letters, null, &.{}, name, words);
    }
}

fn lowerControl(v: *View, outer: Scene, own: *const Style, key: ui.Key, kind: *const node.Kind) !void {
    const size = px(own.letters.size orelse outer.letters.size);
    switch (kind.*) {
        .check => |check| switch (check.how) {
            .toggle => try v.toggleSwitch(key, sized(ui.view.SwitchOptions(Event), .{
                .label = check.label,
                .checked = .val(check.on),
                .enabled = .val(check.enabled),
                .font_size = size,
                .activate = check.click,
            }, &own.layout)),
            .checkbox => try v.checkbox(key, sized(ui.view.CheckboxOptions(Event), .{
                .label = check.label,
                .checked = .val(check.on),
                .indeterminate = check.partly,
                .enabled = .val(check.enabled),
                .font_size = size,
                .activate = check.click,
            }, &own.layout)),
            .radio => try v.radio(key, sized(ui.view.RadioOptions(Event), .{
                .label = check.label,
                .selected = .val(check.on),
                .enabled = .val(check.enabled),
                .font_size = size,
                .activate = check.click,
            }, &own.layout)),
        },
        .slider => |slider| {
            const wanted = outer.theme.components.slider;
            try v.slider(key, sized(ui.view.SliderOptions(Event), .{
                .accessible_name = slider.label,
                .value = .val(slider.value),
                .min = slider.min,
                .max = slider.max,
                .step = slider.step,
                .enabled = .val(slider.enabled),
                .change = handler(f32, slider.change),
            }, &own.layout));
            const drawn: ui.props.SliderLook = .{
                .track = wanted.track.height.?,
                .track_radius = outer.theme.measure("radius", wanted.track.radius.?),
                .thumb = wanted.thumb.size.?,
                .thumb_radius = outer.theme.measure("radius", wanted.thumb.radius.?),
                .thumb_border = wanted.thumb.border.width.?,
                .hover_scale = wanted.thumb.hover.scale.?,
                .active_scale = wanted.thumb.active.scale.?,
            };
            const at = v.lastIndex().?;
            try late(v, at, .slider_shape, drawn.shape());
            try late(v, at, .slider_thumb, drawn.thumbOf());
        },
        .stepper => |stepper| try v.numberField(key, .{
            .accessible_name = stepper.label,
            .value = stepper.value,
            .min = stepper.min,
            .max = stepper.max,
            .step = stepper.step,
            .enabled = stepper.enabled,
            .width = length(own.layout.width) orelse .{ .px = 132 },
            .change = handler(f64, stepper.change),
        }),
        .progress => |progress| {
            const wanted = outer.theme.components.progress.track;
            var layout = own.layout;
            if (layout.height == null) layout.height = .{ .px = wanted.height.? };
            try v.progress(key, sized(ui.view.ProgressOptions, .{
                .accessible_name = progress.label,
                .value = .val(progress.value),
                .color = outer.input(own.paint.foreground),
                .track_color = outer.input(own.paint.background),
                .corner_radius = px(own.layout.radius) orelse
                    outer.theme.measure("radius", wanted.radius.?),
            }, &layout));
        },
        .choice => |choice| {
            const look = outer.theme.look(outer.theme.components.select).with(own.*);
            const at: u32 = @intCast(v.staged.nodes.items.len);
            try v.select(key, .{
                .options = choice.options,
                .selected = choice.selected,
                .placeholder = choice.hint,
                .accessible_name = choice.label,
                .enabled = .val(choice.enabled),
                .width = length(look.layout.width) orelse .{ .px = 200 },
                .height = pixels(look.layout.height) orelse 36,
                .flex_grow = look.layout.grow orelse 0,
                .margin = insets(look.layout.margin),
                .change = handler(usize, choice.change),
            });
            try surface(v, outer, at, &look);
        },
        .field => |field| try lowerField(v, outer, own, key, field.*),
        .menu => |menu| {
            const opened = try v.menu(key, .{
                .label = if (menu.icon == null) menu.label else "",
                .glyph = menu.icon,
                .accessible_name = menu.alt,
                .height = pixels(own.layout.height) orelse 34,
            });
            var list = opened orelse return;
            try menuItems(&list, menu.items);
        },
        .dialog => |dialog| {
            var inside = try v.dialog(key, .{
                .title = dialog.title,
                .dismiss = dialog.dismiss,
                .width = pixels(own.layout.width) orelse 420,
            });
            const look = outer.theme.look(outer.theme.components.dialog).with(own.*);
            const at = inside.parent_index;
            try surface(&inside, outer, at, &look);
            if (insets(look.layout.padding)) |room| {
                try late(&inside, at, .padding, .{ .insets = room });
            }
            if (px(look.layout.gap)) |n| try late(&inside, at, .gap, .{ .f32_val = n });
            var scene = outer;
            scene.letters = merge(outer.letters, look.letters);
            scene.pressed_by_parent = false;
            try children(&inside, scene, dialog.children);
        },
        else => unreachable,
    }
}

fn lowerField(v: *View, outer: Scene, own: *const Style, key: ui.Key, field: node.Field) !void {
    const look = outer.core.looks.input(outer.theme, field.size).with(own.*);
    const letters = merge(outer.letters, look.letters);
    const states = look.states;
    const drawn: ui.view.ControlStyle = .{
        .background = outer.input(look.paint.background),
        .foreground = outer.input(look.paint.foreground),
        .border = outer.input(look.paint.border),
        .border_width = look.layout.border_width orelse 1,
        .states = .{
            .hover = stateColors(outer, &states.hover),
            .focused = stateColors(outer, &states.focus),
            .disabled = stateColors(outer, &states.disabled),
        },
        .transition_ms = if (look.motion) |m| m.value.duration else 0,
    };
    if (field.rows > 1) {
        var layout = look.layout;
        // The theme's height is that of one line.
        layout.height = own.layout.height;
        try v.textArea(key, sized(ui.view.TextAreaOptions(Event), .{
            .accessible_name = field.label,
            .placeholder = field.hint,
            .value = field.value,
            .rows = field.rows,
            .enabled = .val(field.enabled),
            .read_only = field.read_only,
            .font_size = px(letters.size),
            .family = familyOf(outer, letters.face),
            .line_height = letters.leading,
            .style = drawn,
            .change = handler([]const u8, field.change),
            .caret = handler(Caret, field.caret),
            .submit = field.submit,
            .cancel = field.cancel,
            .max_bytes = field.max_bytes,
            .wrap = field.wraps,
            .tab_inserts = field.tab_inserts,
            .submit_on_enter = field.submit_on_enter,
        }, &layout));
    } else try v.textField(key, sized(ui.view.TextFieldOptions(Event), .{
        .accessible_name = field.label,
        .placeholder = field.hint,
        .value = field.value,
        .password = field.password,
        .enabled = .val(field.enabled),
        .read_only = field.read_only,
        .font_size = px(letters.size),
        .family = familyOf(outer, letters.face),
        .style = drawn,
        .change = handler([]const u8, field.change),
        .caret = handler(Caret, field.caret),
        .submit = field.submit,
        .cancel = field.cancel,
        .max_bytes = field.max_bytes,
        .arrow_up = field.up,
        .arrow_down = field.down,
    }, &look.layout));
    const at = v.lastIndex().?;
    if (px(look.layout.radius)) |r| try late(v, at, .corner_radius, .{ .f32_val = r });
    if (insets(look.layout.padding)) |room| try late(v, at, .padding, .{ .insets = room });
    try ease(v, at, &look);
    const weight = outer.theme.components.input.placeholder.weight.?;
    try late(v, at, .placeholder_weight, .{ .u32_val = @backingInt(weight) });
}

/// What a list keeps to make its rows with: it is called as rows come into
/// sight, when the view and all it made are gone.
const RowMaker = struct {
    rows: node.Rows,
    scene: Scene,
    height: ?f32,

    fn build(self: *RowMaker, v: *View, index: usize) anyerror!void {
        const base = self.scene.core;
        var arena = std.heap.ArenaAllocator.init(base.keeper.gpa);
        defer arena.deinit();
        var core = base.within(arena.allocator(), self.scene.theme);
        const row = self.rows.make(self.rows, &core, index);
        if (core.failed) |err| return err;
        var scene = self.scene;
        scene.core = &core;
        try listRow(v, scene, row, index, self.height);
    }
};

fn lowerList(v: *View, outer: Scene, look: *const Style, key: ui.Key, list: anytype) !void {
    var scene = outer;
    scene.letters = merge(outer.letters, look.letters);
    scene.centred = false;
    scene.frame = .{};
    // Its words belong to this build, and a font's name with them.
    if (scene.letters.face) |*face| {
        if (face.name.len > 0) face.name = try outer.core.keeper.text(face.name);
    }
    const maker = try outer.core.keeper.keep(RowMaker{
        .rows = list.rows,
        .scene = scene,
        .height = if (list.measured) null else list.row_height,
    });
    try v.virtualList(key, .{
        .container = try container(outer, look, &.{}),
        .rows = if (list.heights.len > 0)
            .{ .heights = list.heights }
        else if (list.measured)
            .{ .estimated = .{ .count = list.count, .height = list.row_height } }
        else
            .{ .uniform = .{ .count = list.count, .height = list.row_height } },
        .follow_end = list.follow_end,
        .visible = handler(ui.virtual_list.ListRange, list.visible),
        .active_index = if (list.selected) |i| .val(i) else null,
        // A new row to show is a new number to go to.
        .reveal_seq = .val(if (list.selected) |i| i + 1 else 0),
    }, maker, RowMaker.build);
    const at = v.lastIndex().?;
    if (list.label.len > 0) {
        v.staged.nodes.items[at].accessible_name_slice = try v.staged.copyString(list.label);
    }
    try dress(v, outer, at, look);
}

// ---- styles ----

/// What a style says about the surface of a widget the engine puts together.
pub fn surface(v: *View, scene: Scene, at: u32, look: *const Style) !void {
    const p = look.paint;
    if (p.background) |c| try late(v, at, .background_color, .{ .color = scene.color(c) });
    if (p.foreground) |c| try late(v, at, .foreground_color, .{ .color = scene.color(c) });
    if (p.border) |c| {
        try late(v, at, .border_color, .{ .color = scene.color(c) });
        try late(v, at, .border_width, .{ .f32_val = look.layout.border_width orelse 1 });
    }
    if (px(look.layout.radius)) |r| try late(v, at, .corner_radius, .{ .f32_val = r });
}

/// Everything of a style that the engine's containers take as options.
pub fn container(
    scene: Scene,
    look: *const Style,
    shadows: []const ui.view.Shadow,
) !ui.view.ContainerOptions {
    const l = &look.layout;
    const p = &look.paint;
    const e = &look.effects;
    return .{
        .gap = px(l.gap) orelse 0,
        .padding = insets(l.padding),
        .margin = insets(l.margin),
        .align_items = alignOf(l.items),
        .align_self = selfAlign(l),
        .justify_content = if (l.justify) |j| switch (j) {
            .start => .start,
            .center => .center,
            .end => .end,
            .between => .space_between,
            .around => .space_around,
            .evenly => .space_evenly,
        } else null,
        .flex_grow = l.grow orelse 0,
        .flex_shrink = l.shrink,
        .flex_basis = length(l.basis),
        .flex_wrap = if (l.wrap orelse false) .wrap else .no_wrap,
        .width = length(l.width),
        .height = length(l.height),
        .min_width = length(l.min_width) orelse scene.frame.leastWidth(l),
        .max_width = length(l.max_width),
        .min_height = length(l.min_height) orelse scene.frame.leastHeight(l),
        .max_height = length(l.max_height),
        .aspect_ratio = l.aspect,
        .position = if (l.inset == null) .relative else .absolute,
        .inset = if (l.inset) |at| .{
            .top = at.top,
            .right = at.right,
            .bottom = at.bottom,
            .left = at.left,
        } else null,
        .z_index = l.order orelse 0,
        .corner_radius = px(l.radius) orelse 0,
        .border_width = l.border_width orelse if (p.border != null) 1 else 0,
        .border_color = scene.input(p.border),
        .background = scene.input(p.background),
        .opacity = if (p.opacity) |n| .val(n) else null,
        .scale = if (p.scale) |n| .val(n) else null,
        .translate_x = if (px(l.offset_x)) |n| .val(n) else null,
        .translate_y = if (px(l.offset_y)) |n| .val(n) else null,
        .rotation = if (l.turn) |n| .val(std.math.degreesToRadians(n)) else null,
        .clip = if (!(l.clip orelse false))
            .none
        else if ((px(l.radius) orelse 0) > 0)
            .rounded
        else
            .bounds,
        .cursor = l.cursor,
        .shadows = shadows,
        .states = .{
            .hover = stateColors(scene, &look.states.hover),
            .pressed = stateColors(scene, &look.states.active),
            .focused = stateColors(scene, &look.states.focus),
            .selected = stateColors(scene, &look.states.selected),
            .disabled = stateColors(scene, &look.states.disabled),
        },
        .transition_ms = if (look.motion) |m| m.value.duration else 0,
        .visible = !(l.hidden orelse false),
        .sticky = l.sticky orelse false,
        .column = l.cell.column,
        .row = l.cell.row,
        .column_span = l.cell.columns orelse 1,
        .row_span = l.cell.rows orelse 1,
        .content_blur = e.blur orelse 0,
        .backdrop_blur = e.glass orelse 0,
        .rotation_x = if (e.tilt_x) |n| .val(std.math.degreesToRadians(n)) else null,
        .rotation_y = if (e.tilt_y) |n| .val(std.math.degreesToRadians(n)) else null,
        .continuous_corners = e.smooth orelse false,
        .corner_radii = if (e.corners) |c| .{
            .tl = c[0],
            .tr = c[1],
            .br = c[2],
            .bl = c[3],
        } else null,
    };
}

/// What they do not take: the colour of text inside, and what states do
/// besides colours.
pub fn dress(v: *View, scene: Scene, at: u32, look: *const Style) !void {
    if (look.paint.foreground) |c| {
        try late(v, at, .foreground_color, .{ .color = scene.color(c) });
    }
    try ease(v, at, look);
    if (look.states.isEmpty()) return;
    try late(v, at, .state_rules, .{ .bool_val = true });
    inline for (.{
        .{ "hover", PropTag.hover_effect, PropTag.hover_ring },
        .{ "active", PropTag.pressed_effect, PropTag.pressed_ring },
        .{ "focus", PropTag.focused_effect, PropTag.focused_ring },
        .{ "selected", PropTag.selected_effect, PropTag.selected_ring },
        .{ "disabled", PropTag.disabled_effect, PropTag.disabled_ring },
    }) |state| {
        const paint = &@field(look.states, state[0]);
        const width = if (paint.ring) |r| r.width else -1;
        const gap = if (paint.ring) |r| r.offset else 0;
        if (paint.opacity != null or paint.scale != null or paint.ring != null) {
            const effect = [4]f32{ paint.opacity orelse -1, paint.scale orelse -1, width, gap };
            try late(v, at, state[1], .{ .f32x4 = effect });
        }
        if (paint.ring) |r| try late(v, at, state[2], .{ .color = scene.color(r.color) });
    }
}

/// How its transition moves. How long it takes is an option everywhere.
fn ease(v: *View, at: u32, look: *const Style) !void {
    const how: ui.motion_spec.Ease = switch ((look.motion orelse return).value.easing) {
        .linear => .linear,
        .ease_in => .in_cubic,
        .ease_out => .out_cubic,
        .ease_in_out => .in_out_cubic,
    };
    try late(v, at, .transition_ease, .{ .u32_val = @backingInt(how) });
}

/// The rest of a style on a picture or canvas, which is a node of its own kind.
fn finish(v: *View, scene: Scene, look: *const Style) !void {
    const at = v.lastIndex().?;
    const l = &look.layout;
    if (l.shrink) |n| try late(v, at, .flex_shrink, .{ .f32_val = n });
    if (length(l.basis)) |n| try late(v, at, .flex_basis, .{ .length = n });
    if (length(l.min_height)) |n| try late(v, at, .min_height, .{ .length = n });
    if (length(l.max_height)) |n| try late(v, at, .max_height, .{ .length = n });
    if (l.aspect) |n| try late(v, at, .aspect_ratio, .{ .f32_val = n });
    if (look.paint.opacity) |n| try late(v, at, .opacity, .{ .f32_val = n });
    if (look.paint.border) |c| {
        try late(v, at, .border_color, .{ .color = scene.color(c) });
        try late(v, at, .border_width, .{ .f32_val = l.border_width orelse 1 });
    }
}

fn stateColors(scene: Scene, paint: *const style_mod.Paint) ui.view.StateStyle {
    return .{
        .background = scene.input(paint.background),
        .foreground = scene.input(paint.foreground),
        .border = scene.input(paint.border),
    };
}

pub fn shadowsOf(scene: Scene, look: *const Style, out: *[3]ui.view.Shadow) []const ui.view.Shadow {
    var n: usize = 0;
    if (look.paint.ring) |ring| {
        out[n] = .{
            .color = .val(scene.color(ring.color)),
            .offset_y = 0,
            .blur = 0,
            .spread = ring.width,
        };
        n += 1;
    }
    if (look.effects.inner) |inner| {
        out[n] = .{
            .color = .val(.fromHex(inner.color)),
            .offset_x = inner.x,
            .offset_y = inner.y,
            .blur = inner.blur,
            .spread = inner.spread,
            .inset = true,
        };
        n += 1;
    }
    const drop = (look.layout.shadow orelse return out[0..n]).value;
    out[n] = .{
        .color = .val(.fromHex(drop.color)),
        .offset_x = drop.x,
        .offset_y = drop.y,
        .blur = drop.blur,
        .spread = drop.spread,
    };
    return out[0 .. n + 1];
}

/// `options` with the size and place of `l`, as far as it has fields for them.
pub fn sized(comptime Options: type, options: Options, l: *const style_mod.Layout) Options {
    var out = options;
    inline for (.{ "width", "height", "min_width", "max_width" }) |name| {
        if (@hasField(Options, name)) if (length(@field(l, name))) |n| {
            @field(out, name) = n;
        };
    }
    out.margin = insets(l.margin);
    out.align_self = selfAlign(l);
    out.flex_grow = l.grow orelse 0;
    return out;
}

pub fn insets(edges: style_mod.Edges) ?Insets {
    if (std.meta.eql(edges, style_mod.Edges{})) return null;
    return .{
        .top = px(edges.top) orelse 0,
        .right = px(edges.right) orelse 0,
        .bottom = px(edges.bottom) orelse 0,
        .left = px(edges.left) orelse 0,
    };
}

/// The pixels of a measure. `Style.resolved` has left nothing else.
pub fn px(measure: anytype) ?f32 {
    return (measure orelse return null).px;
}

pub fn length(measure: ?style_mod.Length) ?ui.props.Length {
    return switch (measure orelse return null) {
        .px => |n| .{ .px = n },
        .share => |n| .{ .percent = n },
        .steps => unreachable,
    };
}

pub fn selfAlign(l: anytype) ?ui.props.Align {
    return alignOf(l.self);
}

fn alignOf(where: ?style_mod.Align) ?ui.props.Align {
    return switch (where orelse return null) {
        inline else => |tag| @field(ui.props.Align, @tagName(tag)),
    };
}

/// As `px`, where a share of the parent is no use.
pub fn pixels(measure: ?style_mod.Length) ?f32 {
    return switch (measure orelse return null) {
        .px => |n| n,
        .share => null,
        .steps => unreachable,
    };
}

pub fn familyOf(scene: Scene, face: ?source_mod.Font) ?[]const u8 {
    return familyIn(scene.theme, scene.services, face);
}

/// The name the engine knows a font by. Null is the window's own.
pub fn familyIn(
    theme: *const Theme,
    services: ?Services,
    face: ?source_mod.Font,
) ?[]const u8 {
    const font = face orelse return null;
    if (font.source != null) {
        const from = services orelse return null;
        return from.font(from.ctx, font);
    }
    if (font.name.len > 0) return font.name;
    const named = switch (font.family) {
        inline else => |which| @field(theme.fonts, @tagName(which)),
    };
    if (named.len > 0) return named;
    return switch (font.family) {
        .sans => null,
        .mono => "monospace",
        .serif => "serif",
    };
}

pub fn handler(comptime T: type, event: ?Event) ?ui.view.Handler(Event, T) {
    return .{ .action = event orelse return null };
}

pub fn late(v: *View, at: u32, tag: PropTag, value: ui.props.PropValue) !void {
    try v.addLateProp(at, .{ .tag = tag, .value = value });
}
