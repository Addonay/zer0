//! `UI.chart`: a small line or bar chart. The marks are a canvas; the title,
//! the numbers and the names around it are text like any other.
const std = @import("std");
const canvas_mod = @import("canvas.zig");
const style = @import("style.zig");

const Canvas = canvas_mod.Canvas;
const ThemeColor = style.ThemeColor;
const s: style.Style = .{};

pub const Kind = enum { line, bar };

pub const Axis = struct {
    /// What each value stands over, from the left.
    labels: []const []const u8 = &.{},
    /// Written after each label.
    unit: []const u8 = "",
};

pub const Range = struct {
    /// The ends of the scale. Null takes them from the values, and 0 with
    /// them so that heights can be compared.
    min: ?f32 = null,
    /// The largest it can be.
    max: ?f32 = null,
    /// Written after each number.
    unit: []const u8 = "",
};

pub const Series = struct {
    /// Shown in the legend when there are several.
    name: []const u8,
    /// The numbers, from the left.
    values: []const f32,
    /// The colour of its line or bars.
    color: ThemeColor = .primary,
};

/// Where the values of a series are in `Data.values`.
const Line = struct { first: u16, len: u16, color: ThemeColor };

/// The most values in all the series of a chart. They are kept inside the
/// canvas's data.
pub const max_values = 512;
pub const max_series = 8;

const Data = struct {
    kind: Kind,
    low: f32,
    high: f32,
    count: u16,
    lines: [max_series]Line,
    line_count: u8,
    values: [max_values]f32,
};

pub fn build(comptime U: type, ui: *U, options: U.ChartOptions) U.Node {
    var data: Data = undefined;
    if (problem(options)) |message| {
        std.log.scoped(.zer0).warn("chart \"{s}\": {s}", .{ options.title, message });
        return ui.text(.{ .value = ui.fmt("{s}: {s}", .{ options.title, message }) });
    }
    data.kind = options.kind;
    data.low = options.y.min orelse 0;
    data.high = options.y.max orelse 0;
    data.line_count = @intCast(options.series.len);
    data.count = @intCast(options.series[0].values.len);
    var used: u16 = 0;
    for (options.series, 0..) |series, i| {
        const len: u16 = @intCast(series.values.len);
        data.lines[i] = .{ .first = used, .len = len, .color = series.color };
        @memcpy(data.values[used..][0..len], series.values);
        used += len;
        for (series.values) |value| {
            if (options.y.min == null) data.low = @min(data.low, value);
            if (options.y.max == null) data.high = @max(data.high, value);
        }
    }
    if (data.high <= data.low) data.high = data.low + 1;

    const small = s.text(.xs).fg(.muted);
    var whole = ui.beginCol(.{
        .key = options.key,
        .style = s.gap(2).with(options.style),
        .label = options.title,
    });
    var head = ui.beginRow(.{ .style = s.items(.center).gap(3) });
    head.append(ui.text(.{ .value = options.title, .style = s.grow().font(.medium) }));
    if (options.series.len > 1) for (options.series) |series| {
        head.append(ui.row(.{ .style = s.items(.center).gap(1.5), .children = &.{
            ui.box(.{ .style = s.size(2).rounded(.full).bg(series.color) }),
            ui.text(.{ .value = series.name, .style = small }),
        } }));
    };
    whole.append(head.end());

    const unit = options.y.unit;
    whole.append(ui.row(.{ .style = s.grow().gap(2), .children = &.{
        ui.col(.{ .style = s.justify(.between).items(.end), .children = &.{
            ui.text(.{ .value = ui.fmt("{d}{s}", .{ data.high, unit }), .style = small }),
            ui.text(.{ .value = ui.fmt("{d}{s}", .{ data.low, unit }), .style = small }),
        } }),
        ui.canvas(.{
            .alt = describe(U, ui, options),
            .style = s.grow().minH(20),
            .data = data,
            .paint = paint,
        }),
    } }));

    if (options.x.labels.len > 0) {
        var names = ui.beginRow(.{ .style = s.pl(8) });
        for (options.x.labels) |name| {
            names.append(ui.text(.{ .value = name, .style = small.grow().textCenter() }));
        }
        if (options.x.unit.len > 0) {
            names.append(ui.text(.{ .value = options.x.unit, .style = small }));
        }
        whole.append(names.end());
    }
    return whole.end();
}

fn problem(options: anytype) ?[]const u8 {
    if (options.series.len == 0) return "it has no series";
    if (options.series.len > max_series) return "it has more than 8 series";
    const count = options.series[0].values.len;
    if (count == 0) return "it has no values";
    if (count * options.series.len > max_values) return "it has more than 512 values";
    for (options.series) |series| {
        if (series.values.len != count) return "its series differ in length";
        for (series.values) |value| if (!std.math.isFinite(value)) return "a value is not a number";
    }
    const labels = options.x.labels.len;
    if (labels != 0 and labels != count) return "it has not one label to each value";
    return null;
}

/// The numbers, for those who cannot see the picture.
fn describe(comptime U: type, ui: *U, options: U.ChartOptions) []const u8 {
    var out: std.ArrayList(u8) = .empty;
    const arena = ui.core.arena;
    write(&out, arena, options) catch |err| ui.core.fail(err);
    return out.items;
}

fn write(out: *std.ArrayList(u8), arena: std.mem.Allocator, options: anytype) !void {
    try out.print(arena, "{s}.", .{options.title});
    for (options.series) |series| {
        try out.print(arena, " {s}:", .{series.name});
        // Past this a list of numbers helps nobody.
        for (series.values[0..@min(series.values.len, 24)], 0..) |value, i| {
            const name = if (options.x.labels.len > 0) options.x.labels[i] else "";
            try out.print(arena, " {s} {d}{s},", .{ name, value, options.y.unit });
        }
    }
}

fn paint(canvas: *Canvas, data: Data) void {
    const size = canvas.size;
    const grid = canvas.themed(.border);
    for (0..5) |i| {
        const y = size.height * @as(f32, @floatFromInt(i)) / 4;
        canvas.rect(.{ .bounds = .init(0, y - 0.5, size.width, 1), .fill = .solid(grid) });
    }

    const slot = size.width / @as(f32, @floatFromInt(data.count));
    for (data.lines[0..data.line_count], 0..) |line, which| {
        const values = data.values[line.first..][0..line.len];
        const color = canvas.themed(line.color);
        switch (data.kind) {
            .line => {
                var path = canvas.path();
                for (values, 0..) |value, i| {
                    const x = slot * (@as(f32, @floatFromInt(i)) + 0.5);
                    const y = size.height * (1 - part(data, value));
                    if (i == 0) path.moveTo(x, y) else path.lineTo(x, y);
                }
                path.stroke(.{ .color = color, .width = 2, .cap = .round, .join = .round });
            },
            .bar => {
                const group = slot * 0.7;
                const width = group / @as(f32, @floatFromInt(data.line_count));
                const zero = size.height * (1 - part(data, 0));
                for (values, 0..) |value, i| {
                    const left = slot * (@as(f32, @floatFromInt(i)) + 0.15) +
                        width * @as(f32, @floatFromInt(which));
                    const y = size.height * (1 - part(data, value));
                    canvas.rect(.{
                        .bounds = .init(left + 1, @min(y, zero), @max(width - 2, 1), @abs(zero - y)),
                        .fill = .solid(color),
                        .radius = 2,
                    });
                }
            },
        }
    }
}

/// How far up the scale a value is, 0 to 1.
fn part(data: Data, value: f32) f32 {
    return std.math.clamp((value - data.low) / (data.high - data.low), 0, 1);
}
