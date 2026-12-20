//! Native motion-routing probe (`zig build run-motion-probe`) authored strictly
//! through the public `zer0.ui.View` + `zer0.app.MotionRequest` API — zero
//! access to private action maps, mount slots, or manual paint records.
const std = @import("std");
const zer0 = @import("zer0");

const ProbeApp = struct {
    pub const Action = union(enum) { increment, decrement, reset };

    graph: *zer0.reactive.Graph,
    count: zer0.reactive.Cell(i64),
    can_reset: zer0.reactive.Memo(bool),

    const card_bg = zer0.core.color.Rgba.fromBytes(0x16, 0x1b, 0x26, 0xff);
    const card_border = zer0.core.color.Rgba.fromBytes(0x2a, 0x33, 0x45, 0xff);
    const text_primary = zer0.core.color.Rgba.fromBytes(0xf1, 0xf5, 0xf9, 0xff);
    const text_muted = zer0.core.color.Rgba.fromBytes(0x94, 0xa3, 0xb8, 0xff);

    fn computeCanReset(reads: *zer0.reactive.reads.Reads, cell: zer0.reactive.Cell(i64)) anyerror!bool {
        return (try reads.get(cell)) != 0;
    }

    pub fn init(graph: *zer0.reactive.Graph) !ProbeApp {
        const count = try zer0.reactive.Cell(i64).create(graph, 0);
        const can_reset = try zer0.reactive.Memo(bool).create(graph, count, computeCanReset);
        return .{ .graph = graph, .count = count, .can_reset = can_reset };
    }

    pub fn view(self: *ProbeApp, v: *zer0.ui.View(Action)) !void {
        var root = try v.column(.app, .{
            .width = .fill,
            .height = .fill,
            .padding = zer0.core.geometry.Insets.all(32),
            .gap = 16,
            .align_items = .center,
            .justify_content = .center,
        });
        var card = try root.panel(.card, .{
            .padding = zer0.core.geometry.Insets.all(28),
            .gap = 20,
            .corner_radius = 16,
            .border_width = 1,
            .border_color = .{ .fixed = card_border },
            .background = .{ .fixed = card_bg },
            .shadow_radius = 10,
            .align_items = .center,
        });
        try card.label(.title, "Motion Probe", .{
            .role = .heading1,
            .heading_level = 1,
            .color = .{ .fixed = text_primary },
            .font_size = 24,
        });
        try card.label(.subtitle, "Translated + button routing check", .{
            .role = .caption,
            .color = .{ .fixed = text_muted },
            .font_size = 13,
        });
        var readout = try card.row(.readout, .{
            .align_items = .center,
            .justify_content = .center,
            .padding = .{ .top = 6, .bottom = 6, .left = 12, .right = 12 },
        });
        try readout.number(i64, .value, .{
            .cell = self.count,
            .role = .number,
            .font_size = 56,
            .color = .{ .fixed = text_primary },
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
            .enabled_from = self.can_reset.readOnly(),
            .width = .{ .px = 104 },
            .height = .{ .px = 48 },
            .font_size = 16,
            .activate = .reset,
        });
    }

    pub fn onAction(self: *ProbeApp, action: Action) !void {
        const cur = try self.count.peek(self.graph);
        const next: i64 = switch (action) {
            .increment => cur + 1,
            .decrement => cur - 1,
            .reset => 0,
        };
        _ = try zer0.reactive.batch.setAndFlush(self.graph, self.count, next);
    }
};

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var dy: f64 = -54.0;
    var trace = false;
    var smoke = false;
    var reduce_motion = true;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--dy")) {
            const raw = args.next() orelse return error.MissingArg;
            dy = try std.fmt.parseFloat(f64, raw);
        } else if (std.mem.eql(u8, arg, "--trace")) {
            trace = true;
        } else if (std.mem.eql(u8, arg, "--smoke")) {
            smoke = true;
        } else if (std.mem.eql(u8, arg, "--animate")) {
            reduce_motion = false;
        } else {
            return error.UnknownOption;
        }
    }
    const motions = [_]zer0.app.MotionRequest{
        .{
            .key = zer0.ui.ids.normalizeKey(.increment),
            .channel = .translate_y,
            .initial = 0,
            .target = dy,
        },
    };
    try zer0.app.runWindow(ProbeApp, init.gpa, init.io, .{
        .title = "zer0  /  Motion Probe",
        .app_id = "zer0-motion-probe",
        .width = 480,
        .height = 360,
        .frame_limit = if (smoke) 3 else null,
        .trace = trace,
        .reduce_motion = reduce_motion,
        .initial_motions = &motions,
    });
}
