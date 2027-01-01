//! `UI.graph`: named boxes joined by lines, for a pipeline or a routing.
const std = @import("std");
const canvas_mod = @import("canvas.zig");
const style = @import("style.zig");

const s: style.Style = .{};

/// A box of the graph.
pub const Point = struct {
    /// What edges call it.
    id: []const u8,
    /// The words in it.
    label: []const u8 = "",
    /// Where its middle is, as a share of the width and the height.
    x: f32,
    y: f32,
};

/// A line from one box to another, by their ids.
pub const Edge = struct {
    /// The `id` of the box it starts at.
    from: []const u8,
    /// The `id` of the box it ends at.
    to: []const u8,
};

pub const max_nodes = 64;
pub const max_edges = 128;

const Box = struct { x: f32, y: f32, label: [24]u8, len: u8 };
const Data = struct {
    boxes: [max_nodes]Box,
    box_count: u8,
    lines: [max_edges][2]u8,
    line_count: u8,
};

pub fn build(comptime U: type, ui: *U, options: U.GraphOptions) U.Node {
    var data: Data = undefined;
    fill(&data, options.nodes, options.edges) catch |err| {
        std.log.scoped(.zer0).warn("graph \"{s}\": {s}", .{ options.title, @errorName(err) });
        return ui.text(.{
            .value = ui.fmt("{s}: {s}", .{ options.title, @errorName(err) }),
        });
    };
    var alt: std.ArrayList(u8) = .empty;
    alt.print(ui.core.arena, "{s}.", .{options.title}) catch |err| ui.core.fail(err);
    for (options.edges) |edge| {
        alt.print(ui.core.arena, " {s} to {s}.", .{ edge.from, edge.to }) catch |err|
            ui.core.fail(err);
    }
    return ui.canvas(.{
        .key = options.key,
        .alt = alt.items,
        .style = s.minH(40).with(options.style),
        .data = data,
        .paint = paint,
    });
}

const Error = error{ TooLarge, SameIdTwice, OutsideTheGraph, EdgeToNothing };

fn fill(data: *Data, nodes: []const Point, edges: []const Edge) Error!void {
    if (nodes.len > max_nodes or edges.len > max_edges) return error.TooLarge;
    data.box_count = @intCast(nodes.len);
    data.line_count = @intCast(edges.len);
    for (nodes, 0..) |point, i| {
        // Also false for a number that is none.
        const inside = point.x >= 0 and point.x <= 1 and point.y >= 0 and point.y <= 1;
        if (!inside) return error.OutsideTheGraph;
        for (nodes[0..i]) |before| {
            if (std.mem.eql(u8, before.id, point.id)) return error.SameIdTwice;
        }
        const label = if (point.label.len > 0) point.label else point.id;
        var box: Box = .{ .x = point.x, .y = point.y, .label = undefined, .len = 0 };
        var it = (std.unicode.Utf8View.init(label) catch std.unicode.Utf8View.initUnchecked("?"))
            .iterator();
        while (it.nextCodepointSlice()) |letter| {
            if (box.len + letter.len > box.label.len) break;
            @memcpy(box.label[box.len..][0..letter.len], letter);
            box.len += @intCast(letter.len);
        }
        data.boxes[i] = box;
    }
    for (edges, 0..) |edge, i| {
        data.lines[i] = .{ try indexOf(nodes, edge.from), try indexOf(nodes, edge.to) };
    }
}

fn indexOf(nodes: []const Point, id: []const u8) Error!u8 {
    for (nodes, 0..) |point, i| if (std.mem.eql(u8, point.id, id)) return @intCast(i);
    return error.EdgeToNothing;
}

const box_width = 104;
const box_height = 32;

fn paint(canvas: *canvas_mod.Canvas, data: Data) void {
    const size = canvas.size;
    const boxes = data.boxes[0..data.box_count];
    for (data.lines[0..data.line_count]) |line| {
        const a = middle(size, boxes[line[0]]);
        const b = middle(size, boxes[line[1]]);
        const bend = (b.x - a.x) / 2;
        var path = canvas.path();
        path.moveTo(a.x, a.y);
        path.cubicTo(a.x + bend, a.y, b.x - bend, b.y, b.x, b.y);
        path.stroke(.{ .color = canvas.themed(.muted), .width = 1.5 });
    }
    for (boxes) |box| {
        const at = middle(size, box);
        const left = at.x - box_width / 2;
        const top = at.y - box_height / 2;
        canvas.rect(.{
            .bounds = .init(left, top, box_width, box_height),
            .fill = .solid(canvas.themed(.border)),
            .radius = 8,
        });
        canvas.rect(.{
            .bounds = .init(left + 1, top + 1, box_width - 2, box_height - 2),
            .fill = .solid(canvas.themed(.surface)),
            .radius = 7,
        });
        canvas.text(.{
            .at = .init(left + 12, top + 7),
            .value = box.label[0..box.len],
            .color = canvas.themed(.text),
            .size = 13,
        });
    }
}

/// Boxes at 0 and 1 stay whole.
fn middle(size: canvas_mod.Size, box: Box) canvas_mod.Point {
    return .init(
        box_width / 2 + box.x * @max(size.width - box_width, 0),
        box_height / 2 + box.y * @max(size.height - box_height, 0),
    );
}

test "a graph that does not hold together says what is wrong" {
    var data: Data = undefined;
    const two = [_]Point{ .{ .id = "a", .x = 0, .y = 0 }, .{ .id = "b", .x = 1, .y = 1 } };
    try fill(&data, &two, &.{.{ .from = "a", .to = "b" }});
    try std.testing.expectEqual([2]u8{ 0, 1 }, data.lines[0]);
    const astray = [_]Edge{.{ .from = "a", .to = "c" }};
    try std.testing.expectError(error.EdgeToNothing, fill(&data, &two, &astray));
    const twice = [_]Point{ two[0], two[0] };
    try std.testing.expectError(error.SameIdTwice, fill(&data, &twice, &.{}));
    const outside = [_]Point{.{ .id = "a", .x = 1.5, .y = 0 }};
    try std.testing.expectError(error.OutsideTheGraph, fill(&data, &outside, &.{}));
}
