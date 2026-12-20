const std = @import("std");
const canvas = @import("canvas");
const Canvas = canvas.Canvas;
const Event = canvas.Event;

const max_nodes = 16;
const max_links = 32;
const node_w: f32 = 216;
const header_h: f32 = 36;
const row_h: f32 = 30;

const Node = struct {
    x: f32 = 0,
    y: f32 = 0,
    id: u32 = 0,
    title: []const u8 = "Node",
    accent: u32 = 0x64748B,
    ink: u32 = 0xFFFFFF,
    n_in: u8 = 1,
    n_out: u8 = 1,
    ins: [2][]const u8 = .{ "Input", "" },
    outs: [2][]const u8 = .{ "Output", "" },

    fn h(self: *const Node) f32 {
        const rows = @max(@max(self.n_in, self.n_out), 1);
        return header_h + @as(f32, @floatFromInt(rows)) * row_h + 14;
    }
    fn inPos(self: *const Node, port: usize) [2]f32 {
        return .{ self.x, self.y + header_h + 20 + @as(f32, @floatFromInt(port)) * row_h };
    }
    fn outPos(self: *const Node, port: usize) [2]f32 {
        return .{ self.x + node_w, self.y + header_h + 20 + @as(f32, @floatFromInt(port)) * row_h };
    }
};

const Link = struct {
    from_node: usize = 0,
    from_port: usize = 0,
    to_node: usize = 0,
    to_port: usize = 0,
};

const PortRef = struct { node: usize, port: usize, out: bool };

const Proto = struct {
    title: []const u8,
    accent: u32,
    ink: u32,
    n_in: u8,
    n_out: u8,
    ins: [2][]const u8,
    outs: [2][]const u8,
};

const protos = [_]Proto{
    .{ .title = "Gain", .accent = 0x10B981, .ink = 0xFFFFFF, .n_in = 1, .n_out = 1, .ins = .{ "Signal", "" }, .outs = .{ "Amplified", "" } },
    .{ .title = "Math", .accent = 0xEC4899, .ink = 0xFFFFFF, .n_in = 2, .n_out = 1, .ins = .{ "A", "B" }, .outs = .{ "Result", "" } },
    .{ .title = "Delay", .accent = 0x3B82F6, .ink = 0xFFFFFF, .n_in = 1, .n_out = 1, .ins = .{ "Signal", "" }, .outs = .{ "Delayed", "" } },
    .{ .title = "Blend", .accent = 0xF97316, .ink = 0xFFFFFF, .n_in = 2, .n_out = 1, .ins = .{ "Foreground", "Background" }, .outs = .{ "Composite", "" } },
};

fn defaultNodes() [max_nodes]Node {
    var a: [max_nodes]Node = @splat(.{});
    a[0] = .{ .x = 64, .y = 300, .id = 1, .title = "Signal Source", .accent = 0xF59E0B, .ink = 0x231603, .n_in = 0, .n_out = 1, .outs = .{ "Waveform", "" } };
    a[1] = .{ .x = 372, .y = 205, .id = 2, .title = "Filter", .accent = 0x8B5CF6, .ink = 0xFFFFFF, .n_in = 2, .n_out = 1, .ins = .{ "Signal", "Frequency" }, .outs = .{ "Filtered", "" } };
    a[2] = .{ .x = 680, .y = 300, .id = 3, .title = "Display", .accent = 0x06B6D4, .ink = 0x083344, .n_in = 2, .n_out = 1, .ins = .{ "Image", "Opacity" }, .outs = .{ "Picture", "" } };
    return a;
}

fn defaultLinks() [max_links]Link {
    var a: [max_links]Link = @splat(.{});
    a[0] = .{ .from_node = 0, .from_port = 0, .to_node = 1, .to_port = 0 };
    a[1] = .{ .from_node = 1, .from_port = 0, .to_node = 2, .to_port = 0 };
    return a;
}

fn near(c: *const Canvas, p: [2]f32) bool {
    const dx = c.mx - p[0];
    const dy = c.my - p[1];
    return dx * dx + dy * dy <= 225;
}

fn isPort(q: ?PortRef, node: usize, port: usize, out: bool) bool {
    if (q) |v| return v.node == node and v.port == port and v.out == out;
    return false;
}

fn inside(c: *const Canvas, x: f32, y: f32, w: f32, h: f32) bool {
    return c.mx >= x and c.mx < x + w and c.my >= y and c.my < y + h;
}

fn drawWire(c: *Canvas, p0: [2]f32, p1: [2]f32, thickness: f32, color: u32, dashed: bool) !void {
    const dx = @max(46.0, @abs(p1[0] - p0[0]) * 0.45);
    const c0 = [2]f32{ p0[0] + dx, p0[1] };
    const c1 = [2]f32{ p1[0] - dx, p1[1] };
    var prev = p0;
    var i: usize = 1;
    while (i <= 20) : (i += 1) {
        const t = @as(f32, @floatFromInt(i)) / 20.0;
        const u = 1 - t;
        const a = u * u * u;
        const b = 3 * u * u * t;
        const d = 3 * u * t * t;
        const e = t * t * t;
        const pt = [2]f32{
            a * p0[0] + b * c0[0] + d * c1[0] + e * p1[0],
            a * p0[1] + b * c0[1] + d * c1[1] + e * p1[1],
        };
        if (!(dashed and i % 2 == 0)) try c.line(prev[0], prev[1], pt[0], pt[1], thickness, color);
        prev = pt;
    }
}

fn drawPort(c: *Canvas, n: *const Node, port: usize, out: bool, color: u32, hover: bool, active: bool) !void {
    const p = if (out) n.outPos(port) else n.inPos(port);
    if (active) try c.dot(p[0], p[1], 12.5, 0xF8FAFC);
    try c.dot(p[0], p[1], if (hover) 10.5 else 8.5, color);
    try c.dot(p[0], p[1], 5, 0x101623);
    try c.dot(p[0], p[1], 2, if (hover or active) 0xF8FAFC else color);
}

const State = struct {
    nodes: [max_nodes]Node = defaultNodes(),
    node_count: usize = 3,
    links: [max_links]Link = defaultLinks(),
    link_count: usize = 2,
    sel: ?usize = null,
    drag: ?usize = null,
    drag_ox: f32 = 0,
    drag_oy: f32 = 0,
    pending: ?PortRef = null,
    next_id: u32 = 4,
    added: usize = 0,

    fn portAt(self: *const State, c: *const Canvas) ?PortRef {
        var i = self.node_count;
        while (i > 0) {
            i -= 1;
            const n = &self.nodes[i];
            var p: usize = 0;
            while (p < n.n_out) : (p += 1) {
                if (near(c, n.outPos(p))) return .{ .node = i, .port = p, .out = true };
            }
            p = 0;
            while (p < n.n_in) : (p += 1) {
                if (near(c, n.inPos(p))) return .{ .node = i, .port = p, .out = false };
            }
        }
        return null;
    }

    fn inputColor(self: *const State, node_idx: usize, port: usize) u32 {
        for (self.links[0..self.link_count]) |l| {
            if (l.to_node == node_idx and l.to_port == port) return self.nodes[l.from_node].accent;
        }
        return 0x64748B;
    }

    fn slotFree(self: *const State, x: f32, y: f32, h: f32) bool {
        var i: usize = 0;
        while (i < self.node_count) : (i += 1) {
            const n = &self.nodes[i];
            const pad: f32 = 20;
            if (x < n.x + node_w + pad and x + node_w + pad > n.x and y < n.y + n.h() + pad and y + h + pad > n.y) return false;
        }
        return true;
    }

    fn addNode(self: *State, c: *Canvas) void {
        if (self.node_count >= max_nodes) return;
        const pr = protos[self.added % protos.len];
        self.added += 1;
        var node = Node{ .title = pr.title, .accent = pr.accent, .ink = pr.ink, .n_in = pr.n_in, .n_out = pr.n_out, .ins = pr.ins, .outs = pr.outs };
        const xs = [_]f32{ 64, 372, 680 };
        const ys = [_]f32{ 84, 424, 478 };
        var placed = false;
        outer: for (ys) |yy| {
            for (xs) |xx| {
                if (xx + node_w <= c.width and yy + node.h() < c.height - 38 and self.slotFree(xx, yy, node.h())) {
                    node.x = xx;
                    node.y = yy;
                    placed = true;
                    break :outer;
                }
            }
        }
        if (!placed) {
            node.x = @min(64 + @as(f32, @floatFromInt((self.next_id * 149) % 560)), @max(0, c.width - node_w - 40));
            node.y = @min(84 + @as(f32, @floatFromInt((self.next_id * 97) % 400)), @max(60, c.height - node.h() - 70));
        }
        node.id = self.next_id;
        self.next_id += 1;
        self.nodes[self.node_count] = node;
        self.node_count += 1;
        self.sel = self.node_count - 1;
    }

    fn connect(self: *State, from: PortRef, to: PortRef) void {
        if (from.node == to.node) return;
        var w: usize = 0;
        var i: usize = 0;
        while (i < self.link_count) : (i += 1) {
            const l = self.links[i];
            if (l.to_node == to.node and l.to_port == to.port) continue;
            self.links[w] = l;
            w += 1;
        }
        self.link_count = w;
        if (w >= max_links) return;
        self.links[w] = .{ .from_node = from.node, .from_port = from.port, .to_node = to.node, .to_port = to.port };
        self.link_count = w + 1;
    }

    fn deleteNode(self: *State, idx: usize) void {
        if (idx >= self.node_count) return;
        var w: usize = 0;
        var i: usize = 0;
        while (i < self.link_count) : (i += 1) {
            var l = self.links[i];
            if (l.from_node == idx or l.to_node == idx) continue;
            if (l.from_node > idx) l.from_node -= 1;
            if (l.to_node > idx) l.to_node -= 1;
            self.links[w] = l;
            w += 1;
        }
        self.link_count = w;
        i = idx;
        while (i + 1 < self.node_count) : (i += 1) self.nodes[i] = self.nodes[i + 1];
        self.node_count -= 1;
        self.nodes[self.node_count] = .{};
        self.drag = null;
        if (self.sel) |s| {
            if (s == idx) self.sel = null else if (s > idx) self.sel = s - 1;
        }
        if (self.pending) |p| {
            if (p.node == idx) {
                self.pending = null;
            } else if (p.node > idx) {
                var q = p;
                q.node -= 1;
                self.pending = q;
            }
        }
    }

    fn nudge(self: *State, c: *Canvas, dx: f32, dy: f32) void {
        const s = self.sel orelse return;
        const n = &self.nodes[s];
        n.x = @min(@max(n.x + dx, 0), c.width - node_w);
        n.y = @min(@max(n.y + dy, 60), c.height - n.h() - 8);
    }

    fn onDown(self: *State, c: *Canvas) void {
        if (c.hit(c.width - 262, 13, 118, 30)) {
            self.addNode(c);
            return;
        }
        if (c.hit(c.width - 134, 13, 118, 30)) {
            if (self.sel) |s| self.deleteNode(s);
            return;
        }
        if (self.portAt(c)) |hit| {
            if (self.pending) |p| {
                if (isPort(self.pending, hit.node, hit.port, hit.out)) {
                    self.pending = null;
                    return;
                }
                if (hit.out != p.out) {
                    self.connect(if (p.out) p else hit, if (p.out) hit else p);
                    self.pending = null;
                    return;
                }
                self.pending = hit;
                self.sel = hit.node;
                return;
            }
            self.pending = hit;
            self.sel = hit.node;
            return;
        }
        var i = self.node_count;
        while (i > 0) {
            i -= 1;
            const n = &self.nodes[i];
            if (c.hit(n.x + node_w - 30, n.y + 6, 24, 24)) {
                self.deleteNode(i);
                return;
            }
            if (c.hit(n.x, n.y, node_w, header_h)) {
                self.pending = null;
                self.sel = i;
                self.drag = i;
                self.drag_ox = c.mx - n.x;
                self.drag_oy = c.my - n.y;
                return;
            }
        }
        i = self.node_count;
        while (i > 0) {
            i -= 1;
            const n = &self.nodes[i];
            if (inside(c, n.x, n.y, node_w, n.h())) {
                self.pending = null;
                self.sel = i;
                return;
            }
        }
        self.sel = null;
        self.pending = null;
    }

    pub fn event(self: *State, c: *Canvas, e: Event) !void {
        switch (e) {
            .move => {
                if (self.drag) |d| {
                    const n = &self.nodes[d];
                    n.x = @min(@max(c.mx - self.drag_ox, 0), c.width - node_w);
                    n.y = @min(@max(c.my - self.drag_oy, 60), c.height - n.h() - 8);
                }
            },
            .down => self.onDown(c),
            .up => self.drag = null,
            .leave => self.drag = null,
            .blur => {
                self.drag = null;
                self.pending = null;
            },
            .wheel => {},
            .character => |ch| {
                switch (ch) {
                    'n', 'N' => self.addNode(c),
                    'd', 'D' => {
                        if (self.sel) |s| self.deleteNode(s);
                    },
                    else => {},
                }
            },
            .key => |k| {
                switch (k) {
                    .delete, .backspace => {
                        if (self.sel) |s| self.deleteNode(s);
                    },
                    .escape => {
                        if (self.pending == null and self.sel == null) c.close = true;
                        self.pending = null;
                        self.sel = null;
                    },
                    .left => self.nudge(c, -8, 0),
                    .right => self.nudge(c, 8, 0),
                    .up => self.nudge(c, 0, -8),
                    .down => self.nudge(c, 0, 8),
                    .space, .enter => self.addNode(c),
                    else => {},
                }
            },
        }
    }

    pub fn draw(self: *State, c: *Canvas) !void {
        try c.rect(0, 0, c.width, c.height, 0, 0x0F1219);

        var gy: f32 = 74;
        while (gy < c.height - 10) : (gy += 28) {
            var gx: f32 = 18;
            while (gx < c.width - 8) : (gx += 28) try c.dot(gx, gy, 1.5, 0x263148);
        }

        for (self.links[0..self.link_count]) |l| {
            const a = &self.nodes[l.from_node];
            const b = &self.nodes[l.to_node];
            const p0 = a.outPos(l.from_port);
            const p1 = b.inPos(l.to_port);
            try drawWire(c, p0, p1, 7, 0x090C12, false);
            try drawWire(c, p0, p1, 3, a.accent, false);
        }

        if (self.pending) |p| {
            const n = &self.nodes[p.node];
            const start = if (p.out) n.outPos(p.port) else n.inPos(p.port);
            try drawWire(c, start, .{ c.mx, c.my }, 3, 0xF8FAFC, true);
        }

        const hp = self.portAt(c);
        var i: usize = 0;
        while (i < self.node_count) : (i += 1) {
            const n = &self.nodes[i];
            const selected = self.sel != null and self.sel.? == i;
            const nh = n.h();
            if (selected) try c.rect(n.x - 2.5, n.y - 2.5, node_w + 5, nh + 5, 14, n.accent);
            try c.rect(n.x + 5, n.y + 7, node_w, nh, 14, 0x07090E);
            try c.rect(n.x, n.y, node_w, nh, 12, if (selected) 0x222A3D else 0x1A2130);
            try c.rect(n.x, n.y, node_w, header_h, 12, n.accent);
            try c.rect(n.x, n.y + header_h - 12, node_w, 12, 0, n.accent);
            try c.rect(n.x, n.y + header_h - 1, node_w, 1, 0, 0x0B0F18);

            var buf: [40]u8 = undefined;
            const title = if (n.id > 3) (std.fmt.bufPrint(&buf, "{s} #{d}", .{ n.title, n.id }) catch n.title) else n.title;
            try c.text(n.x + 14, n.y + 11, 15, n.ink, title);
            try c.dot(n.x + node_w - 56, n.y + 18, 2, n.ink);
            try c.dot(n.x + node_w - 48, n.y + 18, 2, n.ink);
            try c.dot(n.x + node_w - 40, n.y + 18, 2, n.ink);
            if (selected or c.hit(n.x, n.y, node_w, header_h)) {
                try c.text(n.x + node_w - 24, n.y + 9, 15, n.ink, "x");
            }

            const rows = @max(@max(n.n_in, n.n_out), 1);
            var r: usize = 1;
            while (r < rows) : (r += 1) {
                const yy = n.y + header_h + @as(f32, @floatFromInt(r)) * row_h + 4;
                try c.line(n.x + 14, yy, n.x + node_w - 14, yy, 1, 0x28334A);
            }

            var pi: usize = 0;
            while (pi < n.n_in) : (pi += 1) {
                const pos = n.inPos(pi);
                try c.text(n.x + 18, pos[1] - 6, 12, 0xCBD5E1, n.ins[pi]);
                try drawPort(c, n, pi, false, self.inputColor(i, pi), isPort(hp, i, pi, false), isPort(self.pending, i, pi, false));
            }
            pi = 0;
            while (pi < n.n_out) : (pi += 1) {
                const pos = n.outPos(pi);
                const lbl = n.outs[pi];
                const est = @as(f32, @floatFromInt(lbl.len)) * 6.7;
                try c.text(@max(n.x + 70, n.x + node_w - 18 - est), pos[1] - 6, 12, 0xE2E8F0, lbl);
                try drawPort(c, n, pi, true, n.accent, isPort(hp, i, pi, true), isPort(self.pending, i, pi, true));
            }
        }

        try c.rect(0, 0, c.width, 54, 0, 0x161B27);
        try c.line(0, 54, c.width, 54, 1, 0x2A3448);
        try c.dot(27, 27, 5, 0x14B8A6);
        try c.text(42, 10, 18, 0xF8FAFC, "NODE EDITOR");
        try c.text(42, 34, 11, 0x8B98B0, "Drag headers  |  Click a port, then its partner  |  N new  Del delete");

        const add_hover = c.hit(c.width - 262, 13, 118, 30);
        try c.rect(c.width - 262, 13, 118, 30, 8, if (add_hover) 0x14B8A6 else 0x0F766E);
        try c.text(c.width - 246, 21, 13, 0xF8FAFC, "+ New node");

        const del_enabled = self.sel != null;
        const del_hover = del_enabled and c.hit(c.width - 134, 13, 118, 30);
        const del_bg: u32 = if (!del_enabled) 0x232A3A else if (del_hover) 0xE11D48 else 0x9F1239;
        const del_fg: u32 = if (del_enabled) 0xF8FAFC else 0x64748B;
        try c.rect(c.width - 134, 13, 118, 30, 8, del_bg);
        try c.text(c.width - 108, 21, 13, del_fg, "Delete");

        const pill_w = @min(560, c.width - 32);
        const pill_x = (c.width - pill_w) / 2;
        const pill_y = c.height - 38;
        try c.rect(pill_x, pill_y, pill_w, 28, 10, 0x161B27);
        try c.dot(pill_x + 16, pill_y + 14, 3, if (self.pending != null) 0xF8FAFC else 0x14B8A6);

        var sbuf: [96]u8 = undefined;
        var msg: []const u8 = "Tip: click an output port, then an input port to create a wire";
        if (self.pending != null) {
            msg = "Click a highlighted port to finish this wire - Esc cancels";
        } else if (self.sel) |s| {
            msg = std.fmt.bufPrint(&sbuf, "Selected: {s}  |  Drag header to move  |  Del deletes", .{self.nodes[s].title}) catch "Selected node";
        }
        try c.text(pill_x + 28, pill_y + 8, 12, 0xCBD5E1, msg);
    }
};

pub fn main(init: std.process.Init) !void {
    var state: State = .{};
    try canvas.run(init, &state, .{ .title = "zer0 Node Editor", .width = 960, .height = 640, .typing = true });
}
