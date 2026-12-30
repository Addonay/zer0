//! What the built-in widgets need beyond plain nodes: state the library keeps
//! for them (is this menu open?), the small built-in reactions a node can have
//! (open that menu), and how a floating surface behaves.
const std = @import("std");
const floating = @import("floating.zig");
const ids = @import("ids.zig");
const utils = @import("../utils/root.zig");

/// Where a node sits: a hash of the keys from the root down to it. Unlike a
/// `MountId` it is known while the view is still being built, and it stays the
/// same when a node goes away and comes back.
pub const PathId = u64;

pub const root_path: PathId = 0x7a65_7230;

pub fn childPath(parent: PathId, key: ids.Key) PathId {
    return utils.hash.combine(parent, key.hashOf());
}

/// State the library holds for one widget between rebuilds.
pub const State = struct {
    open: bool = false,
    /// Meaning depends on the widget: a highlighted row, a shown month.
    value: i64 = 0,
    has_value: bool = false,
    /// Where the pointer was when a context menu was asked for.
    x: f32 = 0,
    y: f32 = 0,
};

pub const Store = struct {
    allocator: std.mem.Allocator,
    map: std.AutoHashMapUnmanaged(PathId, State) = .empty,
    /// Something changed, so the view needs another build.
    changed: bool = false,

    pub fn init(allocator: std.mem.Allocator) Store {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Store) void {
        self.map.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn get(self: *const Store, path: PathId) State {
        return self.map.get(path) orelse .{};
    }

    pub fn ptr(self: *Store, path: PathId) !*State {
        const e = try self.map.getOrPut(self.allocator, path);
        if (!e.found_existing) e.value_ptr.* = .{};
        return e.value_ptr;
    }

    pub fn setOpen(self: *Store, path: PathId, open: bool) !void {
        if (self.get(path).open == open) return;
        (try self.ptr(path)).open = open;
        self.changed = true;
    }

    pub fn setValue(self: *Store, path: PathId, value: i64) !void {
        const s = try self.ptr(path);
        if (s.has_value and s.value == value) return;
        s.value = value;
        s.has_value = true;
        self.changed = true;
    }
};

/// A built-in reaction, carried out by the runtime before the app's own action.
pub const Intent = struct {
    target: PathId = 0,
    arg: i32 = 0,
    op: Op,

    pub const Op = enum(u8) {
        open,
        close,
        toggle,
        /// Open at the pointer, for context menus.
        open_here,
        /// Close every open menu.
        close_menus,
        /// Set the target's value to `arg`.
        set_value,
        /// Add `arg` to the target's value.
        add_value,
        /// Step the number in the field at `target` by `arg` steps.
        step_field,
        /// Empty the text field at `target`.
        clear_field,
        close_toast,
        /// Open with the first row highlighted.
        restart,
        /// Put the text of what was chosen into the field at `target` and close
        /// what is open there.
        choose,
        /// Resize the widget before this one along an axis. `arg` holds the
        /// least size on each side, see `packLimits`.
        resize_x,
        resize_y,
        /// Open the address in the node's tooltip with the desktop (`link`).
        open_url,
        /// Run the command whose node is at `target`, closing the palette.
        run_command,
        /// The palette's field changed: filter by its text.
        palette_query,
        /// Drag or step thumb `arg` (0 low, 1 high) of the range slider at
        /// `target`.
        thumb,
        /// A press on a range slider's track moves the nearer thumb there.
        range_track,
        /// Choose row `arg` of a list, tree or table, with Ctrl and Shift
        /// deciding how (`widgets.SelectEvent`).
        select,
        /// Drag the edge of a table column; the width goes to `target`, `arg`
        /// holds the least and most width (`packLimits`).
        resize_column,
        /// Do to the window what `Chrome` value `arg` stands for.
        window,
    };

    pub fn eql(a: Intent, b: Intent) bool {
        return a.op == b.op and a.target == b.target and a.arg == b.arg;
    }
};

/// Smallest sizes before and after a divider, for the resize reactions.
pub fn packLimits(before: f32, after: f32) i32 {
    const b: u32 = @intFromFloat(std.math.clamp(before, 0, 32767));
    const a: u32 = @intFromFloat(std.math.clamp(after, 0, 65535));
    return @bitCast(b << 16 | a);
}

pub fn unpackLimits(arg: i32) struct { before: f32, after: f32 } {
    const v: u32 = @bitCast(arg);
    return .{ .before = @floatFromInt(v >> 16), .after = @floatFromInt(v & 0xffff) };
}

/// Which keys move focus between the controls inside a container.
pub const Nav = enum(u8) { none, vertical, horizontal, both };

/// How a group of controls shares the keyboard, as radio buttons and tabs do.
pub const Roving = packed struct(u32) {
    /// Tab stops once in the group: on the focused control, else the chosen
    /// one, else the first. The arrow keys move inside it.
    one_stop: bool = true,
    /// Moving there with the arrow keys also chooses it.
    choose: bool = false,
    _: u30 = 0,

    pub fn toInt(r: Roving) u32 {
        return @bitCast(r);
    }

    pub fn fromInt(v: u32) Roving {
        return @bitCast(v);
    }
};

/// What part of the window frame a node stands for, in a window that draws
/// its own frame (`WindowOptions.custom_chrome`).
pub const Chrome = enum(u8) {
    none,
    /// Dragging it moves the window, a double click maximises or restores
    /// it, and a right click shows the window menu.
    drag,
    minimize,
    /// Maximise, or restore when maximised.
    maximize,
    /// As the system's close button: the app's `onCloseRequested` decides.
    close,
};

/// How a floating surface is placed and what closes it.
pub const Overlay = struct {
    /// Window position for `.point`.
    x: f32 = 0,
    y: f32 = 0,
    anchor: Anchor = .center,
    side: floating.Side = .bottom,
    alignment: floating.Alignment = .start,
    gap: u8 = 4,
    flags: Flags = .{},

    pub const Anchor = enum(u8) {
        /// The middle of the window.
        center,
        /// The widget added just before this one.
        previous,
        parent,
        point,
        /// An edge or corner of the window, from `side` and `alignment`.
        window,
    };

    pub const Flags = packed struct(u16) {
        /// Nothing behind it can be used while it is open.
        modal: bool = true,
        /// Darken what is behind it.
        scrim: bool = true,
        escape: bool = true,
        outside_click: bool = true,
        /// Move focus into it when it opens and keep Tab inside.
        takes_focus: bool = true,
        /// At least as wide as its anchor.
        match_width: bool = false,
        /// One of a chain of menus: a press outside closes the whole chain,
        /// and hovering an item focuses it.
        menu: bool = false,
        /// Never closed by keys or presses, like a toast.
        passive: bool = false,
        /// Give focus back to what had it when the surface closes.
        restore_focus: bool = true,
        _: u7 = 0,
    };

    pub fn eql(a: Overlay, b: Overlay) bool {
        return a.x == b.x and a.y == b.y and a.anchor == b.anchor and a.side == b.side and
            a.alignment == b.alignment and a.gap == b.gap and a.flags == b.flags;
    }
};

/// Small line drawings the library paints itself, so widgets need no icon font.
pub const Glyph = enum(u8) {
    check,
    chevron_down,
    chevron_up,
    chevron_left,
    chevron_right,
    close,
    plus,
    minus,
    search,
    menu,
    more,
    dot,
    arrow_up,
    arrow_down,
    arrow_left,
    arrow_right,
    calendar,
    info,
    warning,
    copy,
    refresh,
    /// Turns while it is shown.
    spinner,
    /// A window's maximise button.
    square,
    /// A maximised window's restore button: two squares.
    restore,
};

/// One stroke of a glyph in a unit square.
pub const Stroke = struct { x0: f32, y0: f32, x1: f32, y1: f32 };

pub fn glyphStrokes(g: Glyph) []const Stroke {
    // Built at compile time: a slice of an array made at run time would point
    // into this function's stack once it returns.
    return switch (g) {
        inline else => |which| comptime strokesOf(which),
    };
}

fn strokesOf(comptime g: Glyph) []const Stroke {
    const s = struct {
        fn l(comptime v: [4]f32) Stroke {
            return .{ .x0 = v[0], .y0 = v[1], .x1 = v[2], .y1 = v[3] };
        }
    }.l;
    return switch (g) {
        .check => &.{ s(.{ 0.18, 0.54, 0.41, 0.76 }), s(.{ 0.41, 0.76, 0.84, 0.28 }) },
        .chevron_down => &.{ s(.{ 0.24, 0.38, 0.5, 0.64 }), s(.{ 0.5, 0.64, 0.76, 0.38 }) },
        .chevron_up => &.{ s(.{ 0.24, 0.62, 0.5, 0.36 }), s(.{ 0.5, 0.36, 0.76, 0.62 }) },
        .chevron_left => &.{ s(.{ 0.62, 0.24, 0.36, 0.5 }), s(.{ 0.36, 0.5, 0.62, 0.76 }) },
        .chevron_right => &.{ s(.{ 0.38, 0.24, 0.64, 0.5 }), s(.{ 0.64, 0.5, 0.38, 0.76 }) },
        .close => &.{ s(.{ 0.24, 0.24, 0.76, 0.76 }), s(.{ 0.76, 0.24, 0.24, 0.76 }) },
        .plus => &.{ s(.{ 0.5, 0.2, 0.5, 0.8 }), s(.{ 0.2, 0.5, 0.8, 0.5 }) },
        .minus => &.{s(.{ 0.2, 0.5, 0.8, 0.5 })},
        // An octagon reads as a circle at icon size.
        .search => &.{
            s(.{ 0.32, 0.18, 0.54, 0.18 }), s(.{ 0.54, 0.18, 0.68, 0.32 }), s(.{ 0.68, 0.32, 0.68, 0.54 }),
            s(.{ 0.68, 0.54, 0.54, 0.68 }), s(.{ 0.54, 0.68, 0.32, 0.68 }), s(.{ 0.32, 0.68, 0.18, 0.54 }),
            s(.{ 0.18, 0.54, 0.18, 0.32 }), s(.{ 0.18, 0.32, 0.32, 0.18 }), s(.{ 0.62, 0.62, 0.84, 0.84 }),
        },
        .menu => &.{ s(.{ 0.18, 0.28, 0.82, 0.28 }), s(.{ 0.18, 0.5, 0.82, 0.5 }), s(.{ 0.18, 0.72, 0.82, 0.72 }) },
        .more => &.{ s(.{ 0.2, 0.5, 0.21, 0.5 }), s(.{ 0.5, 0.5, 0.51, 0.5 }), s(.{ 0.8, 0.5, 0.81, 0.5 }) },
        .dot => &.{s(.{ 0.5, 0.5, 0.51, 0.5 })},
        .arrow_up => &.{ s(.{ 0.5, 0.2, 0.5, 0.8 }), s(.{ 0.26, 0.44, 0.5, 0.2 }), s(.{ 0.5, 0.2, 0.74, 0.44 }) },
        .arrow_down => &.{ s(.{ 0.5, 0.2, 0.5, 0.8 }), s(.{ 0.26, 0.56, 0.5, 0.8 }), s(.{ 0.5, 0.8, 0.74, 0.56 }) },
        .arrow_left => &.{ s(.{ 0.2, 0.5, 0.8, 0.5 }), s(.{ 0.44, 0.26, 0.2, 0.5 }), s(.{ 0.2, 0.5, 0.44, 0.74 }) },
        .arrow_right => &.{ s(.{ 0.2, 0.5, 0.8, 0.5 }), s(.{ 0.56, 0.26, 0.8, 0.5 }), s(.{ 0.8, 0.5, 0.56, 0.74 }) },
        .calendar => &.{
            s(.{ 0.18, 0.26, 0.82, 0.26 }), s(.{ 0.82, 0.26, 0.82, 0.82 }), s(.{ 0.82, 0.82, 0.18, 0.82 }),
            s(.{ 0.18, 0.82, 0.18, 0.26 }), s(.{ 0.18, 0.44, 0.82, 0.44 }), s(.{ 0.36, 0.16, 0.36, 0.3 }),
            s(.{ 0.64, 0.16, 0.64, 0.3 }),
        },
        .info => &.{ s(.{ 0.5, 0.44, 0.5, 0.8 }), s(.{ 0.5, 0.22, 0.5, 0.23 }) },
        .warning => &.{ s(.{ 0.5, 0.18, 0.5, 0.58 }), s(.{ 0.5, 0.79, 0.5, 0.8 }) },
        .copy => &.{
            s(.{ 0.36, 0.36, 0.82, 0.36 }), s(.{ 0.82, 0.36, 0.82, 0.82 }), s(.{ 0.82, 0.82, 0.36, 0.82 }),
            s(.{ 0.36, 0.82, 0.36, 0.36 }), s(.{ 0.64, 0.2, 0.2, 0.2 }),    s(.{ 0.2, 0.2, 0.2, 0.64 }),
        },
        .spinner => &.{
            s(.{ 0.5, 0.12, 0.5, 0.28 }),   s(.{ 0.77, 0.23, 0.66, 0.34 }), s(.{ 0.88, 0.5, 0.72, 0.5 }),
            s(.{ 0.77, 0.77, 0.66, 0.66 }), s(.{ 0.5, 0.88, 0.5, 0.72 }),   s(.{ 0.23, 0.77, 0.34, 0.66 }),
            s(.{ 0.12, 0.5, 0.28, 0.5 }),   s(.{ 0.23, 0.23, 0.34, 0.34 }),
        },
        .square => &.{
            s(.{ 0.24, 0.24, 0.76, 0.24 }), s(.{ 0.76, 0.24, 0.76, 0.76 }),
            s(.{ 0.76, 0.76, 0.24, 0.76 }), s(.{ 0.24, 0.76, 0.24, 0.24 }),
        },
        .restore => &.{
            s(.{ 0.22, 0.38, 0.62, 0.38 }), s(.{ 0.62, 0.38, 0.62, 0.78 }), s(.{ 0.62, 0.78, 0.22, 0.78 }),
            s(.{ 0.22, 0.78, 0.22, 0.38 }), s(.{ 0.38, 0.22, 0.78, 0.22 }), s(.{ 0.78, 0.22, 0.78, 0.62 }),
        },
        .refresh => &.{
            s(.{ 0.8, 0.5, 0.71, 0.71 }), s(.{ 0.71, 0.71, 0.5, 0.8 }),  s(.{ 0.5, 0.8, 0.29, 0.71 }),
            s(.{ 0.29, 0.71, 0.2, 0.5 }), s(.{ 0.2, 0.5, 0.29, 0.29 }),  s(.{ 0.29, 0.29, 0.5, 0.2 }),
            s(.{ 0.5, 0.2, 0.74, 0.3 }),  s(.{ 0.74, 0.3, 0.76, 0.12 }), s(.{ 0.74, 0.3, 0.56, 0.34 }),
        },
    };
}

/// Whether two texts read as the same number, or the first is what an empty
/// or half-typed second stands for.
pub fn sameNumber(want: []const u8, have: []const u8) bool {
    const h = std.mem.trim(u8, have, " ");
    if (h.len == 0 or std.mem.eql(u8, h, "-") or std.mem.eql(u8, h, ".") or std.mem.eql(u8, h, "-.")) return true;
    const a = std.fmt.parseFloat(f64, want) catch return false;
    const b = std.fmt.parseFloat(f64, h) catch return false;
    return @abs(a - b) <= 1e-9 * @max(1, @abs(a));
}

/// A number as a person would type it, with as many decimals as `step` needs.
pub fn formatNumber(buf: []u8, value: f64, step: f64) []const u8 {
    const v = if (value == 0) 0 else value;
    const s = @abs(step);
    const decimals: usize = if (s == 0 or @abs(s - @round(s)) < 1e-6) 0 else if (@abs(s * 10 - @round(s * 10)) < 1e-4) 1 else if (@abs(s * 100 - @round(s * 100)) < 1e-3) 2 else if (@abs(s * 1000 - @round(s * 1000)) < 1e-2) 3 else 4;
    return std.fmt.bufPrint(buf, "{d:.[1]}", .{ v, decimals }) catch buf[0..0];
}

test "paths tell siblings, depths and key types apart" {
    const a = childPath(root_path, ids.Key.name("a"));
    try std.testing.expect(a == childPath(root_path, ids.Key.name("a")));
    try std.testing.expect(a != childPath(root_path, ids.Key.name("b")));
    try std.testing.expect(a != childPath(a, ids.Key.name("a")));
    try std.testing.expect(childPath(a, ids.Key.item(1)) != childPath(a, ids.Key.name("1")));
}

test "the store reports only real changes" {
    var s = Store.init(std.testing.allocator);
    defer s.deinit();
    try s.setOpen(1, false);
    try std.testing.expect(!s.changed);
    try s.setOpen(1, true);
    try std.testing.expect(s.changed and s.get(1).open and !s.get(2).open);
    s.changed = false;
    try s.setValue(2, 0);
    try std.testing.expect(s.changed and s.get(2).has_value);
    s.changed = false;
    try s.setValue(2, 0);
    try std.testing.expect(!s.changed);
}

test "numbers show the decimals their step needs" {
    var b: [32]u8 = undefined;
    try std.testing.expectEqualStrings("5", formatNumber(&b, 5, 1));
    try std.testing.expectEqualStrings("0.3", formatNumber(&b, 0.30000000000000004, @as(f32, 0.1)));
    try std.testing.expectEqualStrings("1.25", formatNumber(&b, 1.25, 0.05));
    try std.testing.expectEqualStrings("-2", formatNumber(&b, -2, 0));
}

test "glyph strokes stay in the unit square after the call returns" {
    inline for (@typeInfo(Glyph).@"enum".field_names) |name| {
        const strokes = glyphStrokes(@field(Glyph, name));
        // Something else on the stack must not change them.
        var noise: [256]u8 = @splat(0xAA);
        std.mem.doNotOptimizeAway(&noise);
        try std.testing.expect(strokes.len > 0);
        for (strokes) |st| for ([_]f32{ st.x0, st.y0, st.x1, st.y1 }) |v| try std.testing.expect(v >= 0 and v <= 1);
    }
}
