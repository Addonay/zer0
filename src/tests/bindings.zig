//! State writes, property bindings and action payloads through a live runtime.
const std = @import("std");
const gpu = @import("gpu");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const scene = @import("../scene/root.zig");
const app_mod = @import("../app.zig");

const BindingsApp = struct {
    pub const Action = union(enum) { volume: f32, name: []const u8, bump };

    ratio: reactive.Cell(f32),
    small: reactive.Cell(u8),
    doubled: reactive.Memo(f32),
    locked: reactive.Cell(bool),
    seen_volume: f32 = 0,
    seen_name: [16]u8 = undefined,
    seen_name_len: usize = 0,
    builds: usize = 0,
    bumps: usize = 0,

    fn double(r: *reactive.Reads, c: reactive.Cell(f32)) anyerror!f32 {
        return (try r.get(c)) * 2;
    }

    fn unlocked(r: *reactive.Reads, c: reactive.Cell(bool)) anyerror!bool {
        return !(try r.get(c));
    }

    pub fn init(graph: *reactive.Graph) !@This() {
        const ratio = try reactive.Cell(f32).create(graph, 1.5);
        return .{
            .ratio = ratio,
            .small = try reactive.Cell(u8).create(graph, 7),
            .doubled = try reactive.Memo(f32).create(graph, ratio, double),
            .locked = try reactive.Cell(bool).create(graph, true),
        };
    }

    pub fn view(self: *@This(), v: *ui.View(Action)) !void {
        self.builds += 1;
        // Peeking a memo from a view must compile and must not subscribe.
        _ = try v.peek(self.doubled);
        var root = try v.column(.root, .{ .width = .fill, .height = .fill, .gap = 8 });
        try root.number(.ratio, self.ratio, .{});
        try root.number(.doubled, self.doubled, .{});
        try root.number(.small, self.small, .{});
        try root.number(.fixed, 42, .{});
        try root.slider(.volume, .{ .max = 100, .step = 10, .width = .{ .px = 200 }, .height = .{ .px = 28 }, .change = .to(.volume) });
        try root.textField(.name, .{ .width = .{ .px = 200 }, .height = .{ .px = 32 }, .change = .to(.name) });
        try root.button(.bump, .{ .label = "Bump", .enabled = .bind(self.locked), .activate = .bump });
    }

    pub fn onAction(self: *@This(), action: Action) !void {
        switch (action) {
            .volume => |v| self.seen_volume = v,
            .name => |text| {
                self.seen_name_len = @min(text.len, self.seen_name.len);
                @memcpy(self.seen_name[0..self.seen_name_len], text[0..self.seen_name_len]);
            },
            .bump => self.bumps += 1,
        }
    }
};

const Runtime = app_mod.UiRuntime(BindingsApp);

fn expectNumber(rt: *Runtime, key: anytype, expected: f64) !void {
    const mount = (try rt.resolveMountByKey(key)) orelse return error.MissingMount;
    const props = rt.host.tree.getProps(mount) orelse return error.MissingProps;
    for (props.items.items) |prop| if (prop.tag == .number_value) {
        const actual: f64 = switch (prop.value) {
            .int_val => |v| @floatFromInt(v),
            .f32_val => |v| v,
            else => return error.UnexpectedNumberEncoding,
        };
        return std.testing.expectApproxEqAbs(expected, actual, 0.0001);
    };
    return error.MissingNumber;
}

fn frame(rt: anytype, time_ns: i64) !void {
    _ = try rt.prepareFrame(core.time.Instant.fromNs(time_ns), 0.0, 1.0, .{
        .color_format = .rgba8,
        .depth_format = .depth,
        .sample_count = 1,
    }, 400, 400, scene.color_space.LinearPremul.black_opaque);
    rt.promoteCandidate();
}

test "numbers of any width show and follow their source without a rebuild" {
    var dev = try gpu.Device.init(std.testing.allocator, .{ .backend = .dummy });
    defer dev.deinit();
    const rt = try Runtime.create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(400, 400));
    defer rt.destroy();
    try frame(rt, 0);
    try expectNumber(rt, .ratio, 1.5);
    try expectNumber(rt, .doubled, 3.0);
    try expectNumber(rt, .small, 7);
    try expectNumber(rt, .fixed, 42);

    const builds = rt.app.builds;
    try rt.app.ratio.set(2.25);
    try rt.app.small.set(9);
    try frame(rt, 16_000_000);
    try expectNumber(rt, .ratio, 2.25);
    try expectNumber(rt, .doubled, 4.5);
    try expectNumber(rt, .small, 9);
    try std.testing.expectEqual(builds, rt.app.builds);
}

test "a transaction applies several cells together, and a dropped one changes nothing" {
    var graph = reactive.Graph.init(std.testing.allocator);
    defer graph.deinit();
    const a = try reactive.Cell(i64).create(&graph, 1);
    const b = try reactive.Cell(i64).create(&graph, 2);
    {
        var tx = try reactive.Tx.begin(&graph);
        defer tx.deinit();
        try tx.set(a, 10);
    }
    try std.testing.expectEqual(@as(i64, 1), try a.get());
    {
        var tx = try reactive.Tx.begin(&graph);
        defer tx.deinit();
        try tx.set(a, 10);
        try tx.set(b, try tx.get(a) + 1);
        try tx.apply();
    }
    try std.testing.expectEqual(@as(i64, 10), try a.get());
    try std.testing.expectEqual(@as(i64, 11), try b.get());
    // The graph is writable again after both.
    try a.set(3);
    try std.testing.expectEqual(@as(i64, 3), try a.get());
}

test "controls deliver their value inside the action" {
    var dev = try gpu.Device.init(std.testing.allocator, .{ .backend = .dummy });
    defer dev.deinit();
    const rt = try Runtime.create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(400, 400));
    defer rt.destroy();
    try frame(rt, 0);

    try rt.handleKey(.{ .code = .tab, .down = true });
    try rt.handleKey(.{ .code = .arrow_right, .down = true });
    try std.testing.expectEqual(@as(f32, 10), rt.app.seen_volume);

    try rt.handleKey(.{ .code = .tab, .down = true });
    try rt.handleChar('h');
    try rt.handleChar('i');
    try std.testing.expectEqualStrings("hi", rt.app.seen_name[0..rt.app.seen_name_len]);
}

test "every control takes the same sizing and placement options" {
    const LayoutApp = struct {
        pub const Action = union(enum) { noop };
        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }
        pub fn view(_: *@This(), v: *ui.View(Action)) !void {
            var root = try v.column(.root, .{ .width = .fill, .height = .fill });
            const margin = core.geometry.Insets.all(5);
            try root.checkbox(.checkbox, .{ .label = "a", .width = .{ .px = 90 }, .height = .{ .px = 30 }, .margin = margin });
            try root.toggleSwitch(.toggle, .{ .label = "a", .width = .{ .px = 90 }, .height = .{ .px = 30 }, .margin = margin });
            try root.radio(.radio, .{ .label = "a", .width = .{ .px = 90 }, .height = .{ .px = 30 }, .margin = margin });
            try root.slider(.slider, .{ .width = .{ .px = 90 }, .height = .{ .px = 30 }, .margin = margin });
            try root.progress(.progress, .{ .width = .{ .px = 90 }, .height = .{ .px = 30 }, .margin = margin });
            try root.badge(.badge, "a", .{ .width = .{ .px = 90 }, .height = .{ .px = 30 }, .margin = margin });
            try root.button(.button, .{ .label = "a", .width = .{ .px = 90 }, .height = .{ .px = 30 }, .margin = margin });
            try root.textField(.field, .{ .width = .{ .px = 90 }, .height = .{ .px = 30 }, .margin = margin });
            try root.label(.label, "a", .{ .width = .{ .px = 90 }, .margin = margin });
            try root.number(.number, 1, .{ .width = .{ .px = 90 }, .margin = margin });
        }
        pub fn onAction(_: *@This(), _: Action) !void {}
    };
    var dev = try gpu.Device.init(std.testing.allocator, .{ .backend = .dummy });
    defer dev.deinit();
    const rt = try app_mod.UiRuntime(LayoutApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(400, 600));
    defer rt.destroy();
    try frame(rt, 0);
    inline for (.{ .checkbox, .toggle, .radio, .slider, .progress, .badge, .button, .field, .label, .number }) |key| {
        const mount = (try rt.resolveMountByKey(key)) orelse return error.MissingMount;
        const rect = rt.host.tree.resolveConst(mount).?.rect;
        try std.testing.expectApproxEqAbs(@as(f32, 5), rect.origin.x, 0.5);
        try std.testing.expectApproxEqAbs(@as(f32, 90), rect.size.width, 0.5);
    }
}
