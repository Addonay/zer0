//! Whether two trees a view returned would come out the same in the engine,
//! so that a build whose view returned what the one before did can stop
//! there. Anything that cannot be compared counts as changed.
const std = @import("std");
const node = @import("node.zig");
const theme_mod = @import("theme.zig");
const style_mod = @import("style.zig");

/// True when `a` and `b` give the engine the same, as far as can be told.
/// `b` was lowered with `theme` for all, which resolved its styles in place:
/// those of `a` are resolved as they are compared, as lowering `a` would.
pub fn same(theme: *const theme_mod.Theme, a: anytype, b: @TypeOf(a)) bool {
    resolving = theme;
    defer resolving = null;
    return eql(@TypeOf(a), &a, &b);
}

/// The theme of the comparison under way.
var resolving: ?*const theme_mod.Theme = null;

/// What `node.Widget.same` is, for the type of a widget's data.
pub fn widgetData(comptime Data: type) *const fn (*const anyopaque, *const anyopaque) bool {
    return struct {
        fn call(a: *const anyopaque, b: *const anyopaque) bool {
            const x: *const Data = @ptrCast(@alignCast(a));
            const y: *const Data = @ptrCast(@alignCast(b));
            return eql(Data, x, y);
        }
    }.call;
}

fn eql(comptime T: type, a: *const T, b: *const T) bool {
    // The same bytes are the same value, whatever lies between the fields.
    if (@sizeOf(T) > 0 and std.mem.eql(u8, std.mem.asBytes(a), std.mem.asBytes(b))) return true;
    if (T == node.Kind) return kinds(a, b);
    if (T == style_mod.Style) {
        // Resolving twice changes nothing, so the tree can be lowered after.
        @constCast(a).resolve(resolving orelse return false);
        if (std.mem.eql(u8, std.mem.asBytes(a), std.mem.asBytes(b))) return true;
    }
    return switch (@typeInfo(T)) {
        .void => true,
        .bool, .int, .float, .@"enum" => a.* == b.*,
        .optional => |info| if (a.*) |*x| (if (b.*) |*y| eql(info.child, x, y) else false) else b.* == null,
        .array => |info| for (a, b) |*x, *y| {
            if (!eql(info.child, x, y)) break false;
        } else true,
        .pointer => |info| switch (info.size) {
            .slice => if (a.len != b.len)
                false
            else if (a.ptr == b.ptr)
                true
            else if (info.child == u8)
                std.mem.eql(u8, a.*, b.*)
            else for (a.*, b.*) |*x, *y| {
                if (!eql(info.child, x, y)) break false;
            } else true,
            .one => if (a.* == b.*)
                true
            else if (comptime byAddress(info.child))
                false
            else
                eql(info.child, a.*, b.*),
            else => @compileError("cannot compare " ++ @typeName(T)),
        },
        .@"struct" => |info| inline for (info.field_names, info.field_types, info.field_attrs) |name, F, attrs| {
            if (attrs.@"comptime") continue;
            if (!eql(F, &@field(a, name), &@field(b, name))) break false;
        } else true,
        .@"union" => if (std.meta.activeTag(a.*) != std.meta.activeTag(b.*)) false else switch (a.*) {
            inline else => |*x, tag| eql(@TypeOf(x.*), x, &@field(b.*, @tagName(tag))),
        },
        .@"fn" => a == b,
        else => @compileError("cannot compare " ++ @typeName(T)),
    };
}

/// Pointers to these are the same only at the same address: what they point
/// to is not the view's, or is compared some other way.
fn byAddress(comptime T: type) bool {
    return T == anyopaque or @typeInfo(T) == .@"fn" or T == theme_mod.Theme;
}

fn kinds(a: *const node.Kind, b: *const node.Kind) bool {
    if (std.meta.activeTag(a.*) != std.meta.activeTag(b.*)) return false;
    return switch (a.*) {
        // What a canvas draws is told by its version, and without one it
        // is drawn anew with every build.
        .canvas => |*x| blk: {
            const y = &b.canvas;
            break :blk x.version != null and x.version.? == (y.version orelse break :blk false) and
                x.ctx == y.ctx and x.draw == y.draw and x.measure == y.measure and x.around == y.around and
                eql(@TypeOf(x.extras), &x.extras, &y.extras);
        },
        .widget => |*x| blk: {
            const y = &b.widget;
            break :blk x.lower == y.lower and x.same == y.same and x.same(x.data, y.data);
        },
        inline else => |*x, tag| eql(@TypeOf(x.*), x, &@field(b.*, @tagName(tag))),
    };
}

test "trees with the same words are the same, others not" {
    var e1: node.Element = .{ .kind = .{ .text = .{ .value = "one" } } };
    var e2: node.Element = .{ .kind = .{ .text = .{ .value = "one" } } };
    var e3: node.Element = .{ .kind = .{ .text = .{ .value = "two" } } };
    const a = [_]node.Node{ .{ .element = &e1 }, .empty };
    const b = [_]node.Node{ .{ .element = &e2 }, .empty };
    const c = [_]node.Node{ .{ .element = &e3 }, .empty };
    var box_a: node.Element = .{ .kind = .{ .box = .{ .children = &a } } };
    var box_b: node.Element = .{ .kind = .{ .box = .{ .children = &b } } };
    var box_c: node.Element = .{ .kind = .{ .box = .{ .children = &c } } };
    const theme = theme_mod.light.complete();
    try std.testing.expect(same(&theme, node.Node{ .element = &box_a }, .{ .element = &box_b }));
    try std.testing.expect(!same(&theme, node.Node{ .element = &box_a }, .{ .element = &box_c }));
    try std.testing.expect(!same(&theme, node.Node{ .element = &box_a }, .empty));
}


