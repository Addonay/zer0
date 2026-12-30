//! HMR test fixture v5: the app hooks a hot-reloaded guest gets like any
//! app. `onStart` receives a working `Ui` (it sends an action and starts a
//! timer through the host's queue) and `onOsEvent` hears events the runtime
//! had no use for. `count` carries over from the guest before.
const std = @import("std");
const zer0 = @import("zer0");

const HooksApp = struct {
    pub const Action = union(enum) { started, ticked };

    count: zer0.Cell(i64),
    starts: zer0.Cell(i64),
    ticks: zer0.Cell(i64),
    moved_x: zer0.Cell(i64),
    ui: ?zer0.Ui(Action) = null,
    timer: zer0.TimerId = .none,

    pub fn initWith(_: std.mem.Allocator, graph: *zer0.Graph, _: void) !HooksApp {
        return .{
            .count = try zer0.Cell(i64).create(graph, 0),
            .starts = try zer0.Cell(i64).create(graph, 0),
            .ticks = try zer0.Cell(i64).create(graph, 0),
            .moved_x = try zer0.Cell(i64).create(graph, 0),
        };
    }

    pub fn onStart(self: *HooksApp, handle: zer0.Ui(Action)) !void {
        self.ui = handle;
        try self.starts.set(try self.starts.get() + 1);
        handle.send(.started);
        self.timer = handle.after(30, .ticked);
    }

    pub fn onOsEvent(self: *HooksApp, event: zer0.os.Event) !void {
        switch (event.data) {
            .moved => |p| try self.moved_x.set(@intFromFloat(p.x)),
            else => {},
        }
    }

    pub fn view(self: *HooksApp, v: *zer0.View(Action)) !void {
        var root = try v.column(.root, .{ .width = .fill, .height = .fill, .padding = zer0.Insets.all(12), .gap = 8 });
        try root.label(.banner, "v5-hooks", .{});
        try root.number(.count_readout, self.count, .{});
        try root.number(.starts_readout, self.starts, .{});
        try root.number(.ticks_readout, self.ticks, .{});
        try root.number(.moved_readout, self.moved_x, .{});
    }

    pub fn onAction(self: *HooksApp, action: Action) !void {
        switch (action) {
            .started => try self.count.set(try self.count.get() + 1000),
            .ticked => try self.ticks.set(try self.ticks.get() + 1),
        }
    }
};

comptime {
    zer0.hmr.exportApp(HooksApp, .{ .title = "HMR Fixture V5", .width = 480, .height = 360 });
}
