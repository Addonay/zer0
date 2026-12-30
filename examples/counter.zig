//! Real native retained Counter example (`zig build run-counter`).
//!
//! Uses strictly the public typed `zer0` authoring API:
//! - No access to `StagedTree.nodes`, node indices, raw props, or `PaintOp`s.
//! - No manual glyph emission, mount rect assignment, snapshot construction,
//!   dirty flag mutation, or direct handler invocation.
const std = @import("std");
const zer0 = @import("zer0");

const CounterApp = struct {
    pub const Action = union(enum) {
        increment,
        decrement,
        reset,
    };

    graph: *zer0.Graph,
    count: zer0.Cell(i64),
    can_reset: zer0.Memo(bool),

    const card_bg = zer0.Color.fromBytes(0x16, 0x1b, 0x26, 0xff);
    const card_border = zer0.Color.fromBytes(0x2a, 0x33, 0x45, 0xff);
    const text_primary = zer0.Color.fromBytes(0xf1, 0xf5, 0xf9, 0xff);
    const text_muted = zer0.Color.fromBytes(0x94, 0xa3, 0xb8, 0xff);

    fn computeCanReset(reads: *zer0.Reads, count_cell: zer0.Cell(i64)) anyerror!bool {
        return (try reads.get(count_cell)) != 0;
    }

    pub fn init(graph: *zer0.Graph) !CounterApp {
        const count = try zer0.Cell(i64).create(graph, 0);
        const can_reset = try zer0.Memo(bool).create(graph, count, computeCanReset);
        return .{ .graph = graph, .count = count, .can_reset = can_reset };
    }

    pub fn view(self: *CounterApp, v: *zer0.View(Action)) !void {
        var root = try v.column(.app, .{
            .width = .fill,
            .height = .fill,
            .padding = zer0.Insets.all(32),
            .gap = 16,
            .align_items = .center,
            .justify_content = .center,
        });
        var card = try root.panel(.card, .{
            .padding = zer0.Insets.all(28),
            .gap = 20,
            .corner_radius = 16,
            .border_width = 1,
            .border_color = .val(card_border),
            .background = .val(card_bg),
            .shadow_radius = 10,
            .align_items = .center,
        });
        try card.label(.title, "Counter", .{
            .role = .heading1,
            .heading_level = 1,
            .color = .val(text_primary),
            .font_size = 24,
        });
        try card.label(.subtitle, "Tab to focus · Space or Enter activates", .{
            .role = .caption,
            .color = .val(text_muted),
            .font_size = 13,
        });
        var readout = try card.row(.readout, .{
            .align_items = .center,
            .justify_content = .center,
            .padding = .{ .top = 6, .bottom = 6, .left = 12, .right = 12 },
        });
        try readout.number(.value, self.count, .{
            .role = .number,
            .font_size = 56,
            .color = .val(text_primary),
        });
        var controls = try card.row(.controls, .{
            .gap = 12,
            .align_items = .center,
            .justify_content = .center,
        });
        try controls.button(.decrement, .{
            .label = "-",
            .accessible_name = "Decrement",
            .variant = .secondary,
            .width = .{ .px = 68 },
            .height = .{ .px = 48 },
            .font_size = 24,
            .activate = .decrement,
        });
        try controls.button(.increment, .{
            .label = "+",
            .accessible_name = "Increment",
            .variant = .primary,
            .width = .{ .px = 68 },
            .height = .{ .px = 48 },
            .font_size = 24,
            .activate = .increment,
        });
        try controls.button(.reset, .{
            .label = "Reset",
            .accessible_name = "Reset counter",
            .variant = .quiet,
            .enabled = .bind(self.can_reset),
            .width = .{ .px = 104 },
            .height = .{ .px = 48 },
            .font_size = 16,
            .activate = .reset,
        });
    }

    pub fn onAction(self: *CounterApp, action: Action) !void {
        const cur = try self.count.get();
        const next: i64 = switch (action) {
            .increment => cur + 1,
            .decrement => cur - 1,
            .reset => 0,
        };
        try self.count.set(next);
    }
};

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    var trace = false;
    var lose_device = false;
    var profile = false;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) {
            smoke = true;
        } else if (std.mem.eql(u8, arg, "--trace")) {
            trace = true;
        } else if (std.mem.eql(u8, arg, "--profile")) {
            profile = true;
        } else if (std.mem.eql(u8, arg, "--lose-device")) {
            // Exercise GPU device-loss recovery after the second frame.
            lose_device = true;
        } else {
            return error.UnknownOption;
        }
    }
    try zer0.run(CounterApp, init.gpa, init.io, .{
        .title = "zer0  /  Counter",
        .app_id = "zer0-counter",
        .width = 480,
        .height = 360,
        .frame_limit = if (smoke) (if (lose_device) 6 else 3) else null,
        .trace = trace,
        .lose_device_after = if (lose_device) 2 else null,
        .profile = profile,
    });
}

comptime {
    if (@import("builtin").output_mode == .Lib) {
        zer0.hmr.exportApp(CounterApp, .{
            .title = "zer0  /  Counter (HMR)",
            .width = 480,
            .height = 360,
        });
    }
}
