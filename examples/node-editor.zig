//! Boxes joined by wires (`zig build run-node-editor`). Drag a box by its
//! title. Press a port, then the port it goes to. N makes a box, and Delete
//! takes the chosen one away.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

const night = z.dark.with(.{
    .colors = .{
        .background = 0x0f1219,
        .surface = 0x1a2130,
        .border = 0x2a3448,
        .primary = 0x0f766e,
        .text = 0xe2e8f0,
        .muted = 0x8b98b0,
    },
});

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{
        .app_id = "zer0-node-editor",
        .theme = &night,
    });
    defer app.deinit();

    var editor: Editor = .{ .gpa = init.gpa };
    defer editor.deinit();
    try editor.start();
    _ = try app.open(&editor, .{ .title = "Node editor", .width = 960, .height = 640 });
    try app.run();
}

const box_width = 216;
const title_height = 36;
const row_height = 30;
const port_size = 17;

const Kind = enum {
    source,
    filter,
    display,
    gain,
    math,
    delay,
    blend,

    const Facts = struct {
        name: []const u8,
        color: u24,
        /// Words on the title.
        ink: u24 = 0xffffff,
        in: []const []const u8,
        out: []const []const u8,
    };

    fn facts(kind: Kind) Facts {
        return switch (kind) {
            .source => .{
                .name = "Signal source",
                .color = 0xf59e0b,
                .ink = 0x231603,
                .in = &.{},
                .out = &.{"Waveform"},
            },
            .filter => .{
                .name = "Filter",
                .color = 0x8b5cf6,
                .in = &.{ "Signal", "Frequency" },
                .out = &.{"Filtered"},
            },
            .display => .{
                .name = "Display",
                .color = 0x06b6d4,
                .ink = 0x083344,
                .in = &.{ "Image", "Opacity" },
                .out = &.{"Picture"},
            },
            .gain => .{
                .name = "Gain",
                .color = 0x10b981,
                .in = &.{"Signal"},
                .out = &.{"Amplified"},
            },
            .math => .{
                .name = "Math",
                .color = 0xec4899,
                .in = &.{ "A", "B" },
                .out = &.{"Result"},
            },
            .delay => .{
                .name = "Delay",
                .color = 0x3b82f6,
                .in = &.{"Signal"},
                .out = &.{"Delayed"},
            },
            .blend => .{
                .name = "Blend",
                .color = 0xf97316,
                .in = &.{ "Foreground", "Background" },
                .out = &.{"Composite"},
            },
        };
    }
};

const Side = enum { in, out };

const Port = struct { box: u32, side: Side, index: u8 };

const Wire = struct { from: Port, to: Port };

const Box = struct {
    id: u32,
    kind: Kind,
    at: z.Point,

    fn height(self: Box) f32 {
        const facts = self.kind.facts();
        const rows: f32 = @floatFromInt(@max(facts.in.len, facts.out.len));
        return title_height + rows * row_height + 10;
    }

    /// The middle of a port.
    fn port(self: Box, side: Side, index: usize) z.Point {
        const row: f32 = @floatFromInt(index);
        const x = if (side == .in) self.at.x else self.at.x + box_width;
        return .init(x, self.at.y + title_height + 20 + row * row_height);
    }
};

const Editor = struct {
    pub const Key = union(enum) { title: u32, port: Port };
    const UI = z.UI(Editor);

    gpa: std.mem.Allocator,
    /// The last is on top.
    boxes: std.ArrayList(Box) = .empty,
    wires: std.ArrayList(Wire) = .empty,
    next_id: u32 = 1,
    selected: ?u32 = null,
    /// Where a new wire starts.
    pending: ?Port = null,
    pointer: z.Point = .zero,
    grabbed_at: z.Point = .zero,

    fn start(self: *Editor) !void {
        const source = try self.add(.source, .init(64, 246));
        const filter = try self.add(.filter, .init(372, 150));
        const display = try self.add(.display, .init(680, 246));
        try self.join(source, filter);
        try self.join(filter, display);
    }

    fn deinit(self: *Editor) void {
        self.boxes.deinit(self.gpa);
        self.wires.deinit(self.gpa);
    }

    fn find(self: *const Editor, id: u32) ?*Box {
        for (self.boxes.items) |*box| if (box.id == id) return box;
        return null;
    }

    // ---- what it shows ----

    pub fn view(self: *const Editor, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill(),
            .shortcuts = &.{
                .{ .key = .key_n, .onPress = UI.attempt(addNext) },
                .{ .key = .delete, .onPress = delete },
                .{ .key = .backspace, .onPress = delete },
                .{ .key = .escape, .onPress = letGo },
                .{ .key = .arrow_left, .onPress = ui.bind(nudge, .{ -8, 0 }) },
                .{ .key = .arrow_right, .onPress = ui.bind(nudge, .{ 8, 0 }) },
                .{ .key = .arrow_up, .onPress = ui.bind(nudge, .{ 0, -8 }) },
                .{ .key = .arrow_down, .onPress = ui.bind(nudge, .{ 0, 8 }) },
            },
            .children = &.{ self.head(ui), self.table(ui) },
        });
    }

    fn head(self: *const Editor, ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.h(14).px(4).gap(2.5).items(.center).rigid().bg(.surface),
            .children = &.{
                ui.col(.{ .style = s.grow().px(2), .children = &.{
                    ui.text(.{
                        .value = "Node editor",
                        .heading = 1,
                        .style = s.text(.base).font(.semibold),
                    }),
                    ui.text(.{
                        .value = "Drag a title, or press a port and then its partner",
                        .style = s.text(.xs).fg(.muted),
                    }),
                } }),
                ui.button(.{
                    .label = "New box",
                    .icon = .plus,
                    .tip = "N",
                    .onClick = UI.attempt(addNext),
                }),
                ui.button(.{
                    .label = "Delete",
                    .variant = .destructive,
                    .enabled = self.selected != null,
                    .onClick = delete,
                }),
            },
        });
    }

    fn table(self: *const Editor, ui: *UI) UI.Node {
        var things = ui.beginStack(.{
            .style = s.grow().clip(),
            .pointer = .{ .onDown = press, .onMove = follow },
        });
        things.append(ui.canvas(.{
            .alt = "Wires",
            .data = self,
            .paint = paint,
            .style = s.fill(),
        }));
        for (self.boxes.items) |box| things.append(self.card(ui, box));
        for (self.boxes.items) |box| {
            const facts = box.kind.facts();
            for (0..facts.in.len) |i| things.append(self.port(ui, box, .in, i));
            for (0..facts.out.len) |i| things.append(self.port(ui, box, .out, i));
        }
        things.append(ui.row(.{
            .style = s.absolute(.{ .left = 0, .right = 0, .bottom = 12 })
                .justify(.center),
            .children = &.{ui.text(.{
                .value = self.hint(ui),
                .style = s.px(4).py(1.5).rounded(.lg).bg(.surface).text(.xs),
            })},
        }));
        return things.end();
    }

    fn hint(self: *const Editor, ui: *UI) []const u8 {
        if (self.pending != null) return "Press the port the wire goes to. Escape lets go.";
        const id = self.selected orelse return "Press an output, then an input";
        const box = self.find(id) orelse return "";
        return ui.fmt("{s}: the arrow keys move it, Delete takes it away", .{
            box.kind.facts().name,
        });
    }

    fn card(self: *const Editor, ui: *UI, box: Box) UI.Node {
        const facts = box.kind.facts();
        const color: z.ThemeColor = .hex(facts.color);
        var rows = ui.beginCol(.{ .style = s.py(1.25) });
        for (0..@max(facts.in.len, facts.out.len)) |i| {
            rows.append(ui.row(.{
                .style = s.hPx(row_height).px(4.5).items(.center).text(.xs),
                .children = &.{
                    ui.text(.{
                        .value = if (i < facts.in.len) facts.in[i] else "",
                        .style = s.grow(),
                    }),
                    ui.text(.{ .value = if (i < facts.out.len) facts.out[i] else "" }),
                },
            }));
        }
        return ui.col(.{
            .style = s.absolute(.{ .left = box.at.x, .top = box.at.y })
                .wPx(box_width).hPx(box.height()).rounded(.xl).clip().bg(.surface)
                .shadow(.lg).ring(2, if (self.selected == box.id) color else .transparent),
            .children = &.{
                ui.button(.{
                    .key = .{ .title = box.id },
                    .label = facts.name,
                    .onClick = ui.bind(select, box.id),
                    .onDrag = ui.bind(drag, box.id),
                    .style = s.hPx(title_height).px(3.5).rounded(.none).justify(.start)
                        .bg(color).fg(.hex(facts.ink)).cursor(.grab),
                }),
                rows.end(),
            },
        });
    }

    fn port(self: *const Editor, ui: *UI, box: Box, side: Side, i: usize) UI.Node {
        const facts = box.kind.facts();
        const this: Port = .{ .box = box.id, .side = side, .index = @intCast(i) };
        const color = self.colorOf(this) orelse 0x64748b;
        const at = box.port(side, i);
        const names = if (side == .in) facts.in else facts.out;
        const is_pending = if (self.pending) |p| std.meta.eql(p, this) else false;
        return ui.button(.{
            .key = .{ .port = this },
            .label = ui.fmt("{s}, {s}", .{ facts.name, names[i] }),
            .variant = .bare,
            .content = .empty,
            .onClick = ui.bind(connect, this),
            .style = s.absolute(.{
                .left = at.x - port_size / 2,
                .top = at.y - port_size / 2,
            }).sizePx(port_size).rounded(.full).bg(.background).borderPx(4)
                .border(if (is_pending) .white else .hex(color))
                .hover(s.scale(1.25)).transition(.snappy),
        });
    }

    /// An output has that of its box, an input that of what comes in.
    fn colorOf(self: *const Editor, which: Port) ?u24 {
        if (which.side == .out) return self.find(which.box).?.kind.facts().color;
        for (self.wires.items) |wire| {
            if (std.meta.eql(wire.to, which)) return self.colorOf(wire.from);
        }
        return null;
    }

    fn paint(canvas: *z.Canvas, self: *const Editor) void {
        const dots = canvas.themed(.border);
        var y: f32 = 20;
        while (y < canvas.size.height) : (y += 28) {
            var x: f32 = 18;
            while (x < canvas.size.width) : (x += 28) {
                canvas.circle(.{ .center = .init(x, y), .radius = 1.5, .fill = .solid(dots) });
            }
        }
        for (self.wires.items) |wire| {
            const color: z.Color = .hex(self.colorOf(wire.from).?);
            paintWire(canvas, self.middle(wire.from), self.middle(wire.to), color, &.{});
        }
        const from = self.pending orelse return;
        const begin = self.middle(from);
        const ends = if (from.side == .out)
            .{ begin, self.pointer }
        else
            .{ self.pointer, begin };
        paintWire(canvas, ends[0], ends[1], .white, &.{ 7, 7 });
    }

    fn paintWire(
        canvas: *z.Canvas,
        from: z.Point,
        to: z.Point,
        color: z.Color,
        dash: []const f32,
    ) void {
        const bend = @max(46, @abs(to.x - from.x) * 0.45);
        var path = canvas.path();
        path.moveTo(from.x, from.y);
        path.cubicTo(from.x + bend, from.y, to.x - bend, to.y, to.x, to.y);
        path.stroke(.{ .color = color, .width = 3, .dash = dash });
    }

    fn middle(self: *const Editor, which: Port) z.Point {
        return self.find(which.box).?.port(which.side, which.index);
    }

    // ---- what can happen ----

    fn add(self: *Editor, kind: Kind, at: z.Point) !u32 {
        const id = self.next_id;
        try self.boxes.append(self.gpa, .{ .id = id, .kind = kind, .at = at });
        self.next_id += 1;
        return id;
    }

    /// From the first output of one box to the first input of another.
    fn join(self: *Editor, from: u32, to: u32) !void {
        try self.wires.append(self.gpa, .{
            .from = .{ .box = from, .side = .out, .index = 0 },
            .to = .{ .box = to, .side = .in, .index = 0 },
        });
    }

    fn addNext(self: *Editor) !void {
        const kinds = [_]Kind{ .gain, .math, .delay, .blend };
        const n: f32 = @floatFromInt(self.next_id % 7);
        const at: z.Point = .init(80 + n * 96, if (self.next_id % 2 == 0) 24 else 400);
        self.selected = try self.add(kinds[self.next_id % kinds.len], at);
    }

    fn select(self: *Editor, id: u32) void {
        self.selected = id;
        self.pending = null;
        for (self.boxes.items, 0..) |box, i| if (box.id == id) {
            self.boxes.appendAssumeCapacity(self.boxes.orderedRemove(i));
            return;
        };
    }

    fn drag(self: *Editor, id: u32, event: z.DragEvent) void {
        if (event.phase == .begin) {
            self.select(id);
            self.grabbed_at = self.find(id).?.at;
        }
        const box = self.find(id) orelse return;
        box.at = .init(
            @max(0, self.grabbed_at.x + event.total_dx),
            @max(0, self.grabbed_at.y + event.total_dy),
        );
    }

    fn nudge(self: *Editor, x: f32, y: f32) void {
        const box = self.find(self.selected orelse return) orelse return;
        box.at = .init(@max(0, box.at.x + x), @max(0, box.at.y + y));
    }

    /// The first press takes the end of a wire, the second puts it down. An
    /// input has one wire, so a new one takes the place of the old.
    fn connect(self: *Editor, to: Port) !void {
        self.selected = to.box;
        const from = self.pending orelse {
            self.pending = to;
            self.pointer = self.middle(to);
            return;
        };
        if (std.meta.eql(from, to)) {
            self.pending = null;
            return;
        }
        if (from.side == to.side or from.box == to.box) {
            self.pending = to;
            return;
        }
        const wire: Wire = if (from.side == .out)
            .{ .from = from, .to = to }
        else
            .{ .from = to, .to = from };
        self.pending = null;
        for (self.wires.items) |*old| if (std.meta.eql(old.to, wire.to)) {
            old.* = wire;
            return;
        };
        try self.wires.append(self.gpa, wire);
    }

    fn delete(self: *Editor) void {
        const id = self.selected orelse return;
        self.letGo();
        var i = self.wires.items.len;
        while (i > 0) {
            i -= 1;
            const wire = self.wires.items[i];
            if (wire.from.box == id or wire.to.box == id) _ = self.wires.orderedRemove(i);
        }
        for (self.boxes.items, 0..) |box, at| if (box.id == id) {
            _ = self.boxes.orderedRemove(at);
            return;
        };
    }

    fn letGo(self: *Editor) void {
        self.pending = null;
        self.selected = null;
    }

    fn press(self: *Editor, _: z.PointerInfo) void {
        self.letGo();
    }

    fn follow(self: *Editor, pointer: z.PointerInfo) void {
        if (self.pending != null) self.pointer = .init(pointer.x, pointer.y);
    }
};
