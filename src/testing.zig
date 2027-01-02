//! Drive a whole app in a test: no window, no GPU, and a clock the test owns.
//!
//! `Harness(App)` builds the app's `UiRuntime` on the dummy GPU backend and
//! feeds it the same pointer, wheel and key events a window would. Every input
//! helper finishes with a frame, so what the test asks next (`isShown`,
//! `rectOf`, `focusedKey`) sees the result. Time only moves when the test calls
//! `advance`, so tooltips, submenus and timers need no waiting.
//!
//! Targets are the keys the app wrote in its `View` (`.save`, `"name"`, `3`).
//! A key used in more than one place is named by a path from an outer key to
//! the inner one, outer first: `.{ .calendar, 2, 5 }` is the node keyed `5`
//! inside one keyed `2` inside `.calendar`. The keys in a path need not be
//! parent and child, only nested in that order; when several nodes fit, the
//! one with the fewest nodes between it and the outer keys is meant, and a tie
//! is an error.
//!
//! ```zig
//! test "the counter counts" {
//!     var h = try zer0.testing.Harness(Counter).init(std.testing.allocator, std.testing.io, .init(320, 200));
//!     defer h.deinit();
//!     try h.click(.plus);
//!     try h.click(.plus);
//!     try std.testing.expectEqualStrings("2", try h.textOf(.count));
//!     try h.key(.tab, .{});
//!     try h.expectFocused(.minus);
//!     try h.hover(.minus);
//!     try h.advance(500);
//!     try std.testing.expect(h.tipShown());
//! }
//! ```
const std = @import("std");
const gpu = @import("gpu");
const core = @import("core/root.zig");
const ui = @import("ui/root.zig");
const scene = @import("scene/root.zig");
const reactive = @import("reactive/root.zig");
const os = @import("os/root.zig");
const renderer_mod = @import("renderer/root.zig");
const runtime_mod = @import("app/runtime.zig");
const widget_host = @import("app/widget_host.zig");

/// PNG reading and writing for pixel goldens.
pub const png = @import("testing/png.zig");
/// Comparing captures with PNG goldens.
pub const golden = @import("testing/golden.zig");

const MountId = ui.ids.MountId;
const Point = core.geometry.Point;
const Rect = core.geometry.Rect;
const Size = core.geometry.Size;
pub const PointerButton = ui.input_router.PointerButton;

/// Keys held down with a key press or a click.
pub const Mods = struct {
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    super: bool = false,
};

pub const Error = error{
    /// No node has that key, or no node is nested along that path.
    KeyNotFound,
    /// More than one node matches. Name it by a longer path.
    AmbiguousKey,
    /// The node exists but takes no room, so it cannot be pointed at.
    NotOnScreen,
    ExpectedShown,
    ExpectedHidden,
    ExpectedFocus,
};

/// Length of one frame while `advance` moves the clock.
pub const frame_ms: u64 = 16;

/// Runs an app without a window, on a clock the test moves. A target is a key,
/// or a tuple of keys from outer to inner.
pub fn Harness(comptime App: type) type {
    return struct {
        const Self = @This();
        pub const Runtime = runtime_mod.UiRuntime(App);

        allocator: std.mem.Allocator,
        io: std.Io,
        dev: *gpu.Device,
        owns_dev: bool,
        /// The runtime under test. Reach in for anything the helpers lack.
        rt: *Runtime,
        size: Size,
        /// The test's clock, in nanoseconds from the start.
        now_ns: i64 = 0,
        pointer: Point = .zero,
        /// Holds what `accessTree` returns until the next call.
        access_arena: std.heap.ArenaAllocator,

        /// The app, built with `App.init(graph)`, on a dummy GPU, `size` large.
        pub fn init(allocator: std.mem.Allocator, io: std.Io, size: Size) !Self {
            return initWith(allocator, io, size, {});
        }

        /// As `init`, for apps built with `App.initWith(allocator, graph, ctx)`.
        pub fn initWith(allocator: std.mem.Allocator, io: std.Io, size: Size, init_ctx: anytype) !Self {
            const dev = try allocator.create(gpu.Device);
            errdefer allocator.destroy(dev);
            dev.* = try gpu.Device.init(allocator, .{
                .backend = .dummy,
                .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
            });
            errdefer dev.deinit();
            var self = try start(allocator, io, dev, size, init_ctx);
            self.owns_dev = true;
            return self;
        }

        /// The app on a device the caller made and keeps, such as a real Vulkan
        /// device for pixel captures (see `capture`).
        pub fn initOn(allocator: std.mem.Allocator, io: std.Io, dev: *gpu.Device, size: Size, init_ctx: anytype) !Self {
            return start(allocator, io, dev, size, init_ctx);
        }

        fn start(allocator: std.mem.Allocator, io: std.Io, dev: *gpu.Device, size: Size, init_ctx: anytype) !Self {
            const rt = try Runtime.createWith(allocator, io, dev, 1, size, init_ctx);
            errdefer rt.destroy();
            var self: Self = .{
                .allocator = allocator,
                .io = io,
                .dev = dev,
                .owns_dev = false,
                .rt = rt,
                .size = size,
                .access_arena = .init(allocator),
            };
            try self.frame();
            return self;
        }

        /// Ends the app as closing its window would.
        pub fn deinit(self: *Self) void {
            self.access_arena.deinit();
            self.rt.destroy();
            if (self.owns_dev) {
                self.dev.deinit();
                self.allocator.destroy(self.dev);
            }
            self.* = undefined;
        }

        /// The app itself, for looking at its state.
        pub fn app(self: *Self) *App {
            return &self.rt.app;
        }

        /// Counters of what the runtime did: rebuilds, layouts, actions.
        pub fn stats(self: *const Self) runtime_mod.RuntimeStats {
            return self.rt.stats;
        }

        /// What the app's `onStart` gets: the same queue of calls.
        pub fn handle(self: *Self) @TypeOf(self.rt.handle()) {
            return self.rt.handle();
        }

        // ---- time and frames ----

        fn now(self: *const Self) core.time.Instant {
            return .fromNs(self.now_ns);
        }

        fn hasFrameHook(self: *const Self) bool {
            return @hasDecl(App, "hasFrameHook") and self.rt.app.hasFrameHook();
        }

        fn frameAfter(self: *Self, dt_s: f64) !void {
            const sig: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
            const w: u32 = @intFromFloat(@ceil(self.size.width));
            const h: u32 = @intFromFloat(@ceil(self.size.height));
            const rt = self.rt;
            // As a window does it: the events first, then the hook.
            if (self.hasFrameHook()) {
                try rt.pump(self.now());
                try rt.announceFrame(self.now());
            }
            const black = scene.color_space.LinearPremul.black_opaque;
            const frame_ = try rt.prepareFrame(self.now(), dt_s, 1.0, sig, w, h, black);
            const fingerprint = frame_.fingerprint();
            if (rt.isShown(&frame_, fingerprint)) {
                rt.stats.frames_skipped += 1;
            } else {
                // A window would not have drawn this.
                const missed = !rt.frame_due and rt.shown_frame != null;
                if (missed and @hasDecl(App, "view_shows_all")) return error.ChangeNotNoticed;
                rt.uploadTextures();
                self.dev.commit();
                rt.noteShown(fingerprint);
            }
            rt.promoteCandidate();
        }

        /// Run due timers, rebuild what changed, lay out and paint, without
        /// moving the clock.
        pub fn frame(self: *Self) !void {
            try self.frameAfter(0);
        }

        /// Move the clock by `ms`, one frame at a time, so timers fire and
        /// animations step as they would on screen.
        pub fn advance(self: *Self, ms: u64) !void {
            var left = ms;
            while (left > 0) {
                const step: u64 = @min(left, frame_ms);
                left -= step;
                self.now_ns += @intCast(step * std.time.ns_per_ms);
                try self.frameAfter(@as(f64, @floatFromInt(step)) / 1000.0);
            }
        }

        /// A new window size, then a frame.
        pub fn resize(self: *Self, size: Size) !void {
            self.size = size;
            self.rt.setViewport(size);
            try self.frame();
        }

        // ---- finding nodes ----

        /// The one live node at `target`: a key, or a tuple of keys from outer
        /// to inner.
        pub fn find(self: *const Self, target: anytype) !MountId {
            return (try self.lookup(target)) orelse error.KeyNotFound;
        }

        fn lookup(self: *const Self, target: anytype) !?MountId {
            const T = @TypeOf(target);
            if (comptime isPath(T)) {
                var path: [@typeInfo(T).@"struct".field_names.len]ui.Key = undefined;
                inline for (0..path.len) |i| path[i] = ui.ids.normalizeKey(target[i]);
                return findPath(&self.rt.host.tree, &path);
            }
            if (T == MountId) return if (self.rt.host.tree.isAlive(target)) target else null;
            const k = [1]ui.Key{ui.ids.normalizeKey(target)};
            return findPath(&self.rt.host.tree, &k);
        }

        /// Whether `target` exists and nothing around it is hidden.
        pub fn isShown(self: *const Self, target: anytype) !bool {
            const m = (try self.lookup(target)) orelse return false;
            const tree = &self.rt.host.tree;
            var slot = m.slot;
            while (slot != ui.hot_node.none_slot) {
                const n = tree.hot.items[slot];
                if (!n.isVisible()) return false;
                slot = n.parent;
            }
            return true;
        }

        /// Fails unless `target` exists and can be seen.
        pub fn expectShown(self: *const Self, target: anytype) !void {
            if (!try self.isShown(target)) return failed(error.ExpectedShown, "expected {any} to be shown", .{target});
        }

        /// Fails if `target` can be seen.
        pub fn expectHidden(self: *const Self, target: anytype) !void {
            if (try self.isShown(target)) return failed(error.ExpectedHidden, "expected {any} to be hidden", .{target});
        }

        /// Where `target` is in the window, scrolling included.
        pub fn rectOf(self: *const Self, target: anytype) !Rect {
            const m = try self.find(target);
            return widget_host.windowRect(self.rt, m) orelse error.NotOnScreen;
        }

        /// What `target` reads as: a field's text, a label's text, or the text
        /// of the first label inside it.
        pub fn textOf(self: *const Self, target: anytype) ![]const u8 {
            const m = try self.find(target);
            return nodeText(self.rt, m) orelse "";
        }

        /// The key of the focused node, or null when nothing has focus.
        pub fn focusedKey(self: *const Self) ?ui.Key {
            const f = self.rt.host.focus.current();
            if (!f.isValid() or !self.rt.host.tree.isAlive(f)) return null;
            return self.rt.host.tree.keyOf(f);
        }

        /// Whether `target` has the keyboard focus.
        pub fn isFocused(self: *const Self, target: anytype) !bool {
            const m = (try self.lookup(target)) orelse return false;
            return self.rt.host.focus.current().eql(m);
        }

        /// Fails, naming what has it, unless `target` has the focus.
        pub fn expectFocused(self: *const Self, target: anytype) !void {
            if (!try self.isFocused(target)) {
                const k = self.focusedKey();
                return failed(error.ExpectedFocus, "expected {any} to have focus, focus is on {any}", .{ target, k });
            }
        }

        /// Whether a tooltip is showing, and for which node.
        pub fn tipShown(self: *const Self) bool {
            return self.rt.tip.visible;
        }

        /// What the tooltip on show says.
        pub fn tipText(self: *const Self) ?[]const u8 {
            if (!self.rt.tip.visible) return null;
            return self.rt.host.tree.tipOf(self.rt.tip.mount);
        }

        /// How many floating surfaces (menus, popovers, dialogs, toasts) are open.
        pub fn openSurfaces(self: *const Self) usize {
            return self.rt.portal_records.items.len;
        }

        /// The accessibility tree as a screen reader gets it. Valid until the
        /// next call.
        pub fn accessTree(self: *Self) ![]os.AccessNode {
            _ = self.access_arena.reset(.retain_capacity);
            return self.rt.accessNodes(self.access_arena.allocator());
        }

        /// The accessibility node of `target`. Valid until the next call to
        /// this or `accessTree`.
        pub fn accessOf(self: *Self, target: anytype) !os.AccessNode {
            const id = runtime_mod.accessId(try self.find(target));
            for (try self.accessTree()) |n| if (n.id == id) return n;
            return error.KeyNotFound;
        }

        // ---- pointer ----

        fn pointOf(self: *const Self, target: anytype) !Point {
            if (@TypeOf(target) == Point) return target;
            const r = try self.rectOf(target);
            if (r.size.width <= 0 or r.size.height <= 0) return error.NotOnScreen;
            return .init(r.origin.x + r.size.width * 0.5, r.origin.y + r.size.height * 0.5);
        }

        fn pointer_event(self: *Self, kind: ui.input_router.PointerEventKind, button: u8, mods: Mods) !void {
            try self.rt.handlePointer(.{
                .kind = kind,
                .position = self.pointer,
                .button = button,
                .shift = mods.shift,
                .ctrl = mods.ctrl,
                .alt = mods.alt,
                .super = mods.super,
                .timestamp_ns = self.now_ns,
            });
        }

        /// Move the pointer to a window point.
        pub fn moveTo(self: *Self, at: Point) !void {
            self.pointer = at;
            try self.pointer_event(.move, 0, .{});
            try self.frame();
        }

        /// Move the pointer onto the middle of `target`, a key or a point.
        pub fn hover(self: *Self, target: anytype) !void {
            try self.moveTo(try self.pointOf(target));
        }

        /// Press a button where the pointer is.
        pub fn press(self: *Self, button: u8, mods: Mods) !void {
            try self.pointer_event(.down, button, mods);
            try self.frame();
        }

        /// Let go of a button pressed with `press`.
        pub fn release(self: *Self, button: u8, mods: Mods) !void {
            try self.pointer_event(.up, button, mods);
            try self.frame();
        }

        /// Move onto `target`, then press and release the left button.
        pub fn click(self: *Self, target: anytype) !void {
            try self.clickWith(target, PointerButton.left, .{});
        }

        /// As `click`, with the right button.
        pub fn rightClick(self: *Self, target: anytype) !void {
            try self.clickWith(target, PointerButton.right, .{});
        }

        /// As `click`, with any button and with keys held.
        pub fn clickWith(self: *Self, target: anytype, button: u8, mods: Mods) !void {
            try self.hover(target);
            try self.press(button, mods);
            try self.release(button, mods);
        }

        /// Press on `from`, move to `to` in a few steps, release. Each is a key
        /// or a point.
        pub fn drag(self: *Self, from: anytype, to: anytype) !void {
            const a = try self.pointOf(from);
            const b = try self.pointOf(to);
            try self.moveTo(a);
            try self.press(PointerButton.left, .{});
            const steps = 4;
            for (1..steps + 1) |i| {
                const t: f32 = @as(f32, @floatFromInt(i)) / steps;
                try self.moveTo(.init(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t));
            }
            try self.release(PointerButton.left, .{});
        }

        /// Turn the wheel over `target` by `dy` notches; positive moves the
        /// content up, as scrolling down a page does.
        pub fn scroll(self: *Self, target: anytype, dy: f32) !void {
            try self.hover(target);
            try self.rt.handlePointer(.{ .kind = .wheel, .position = self.pointer, .wheel_dy = dy, .wheel_steps_y = dy, .timestamp_ns = self.now_ns });
            try self.frame();
        }

        // ---- keyboard ----

        /// Press and release a key.
        pub fn key(self: *Self, code: ui.input_router.KeyCode, mods: Mods) !void {
            var ev: ui.input_router.KeyEvent = .{ .code = code, .shift = mods.shift, .ctrl = mods.ctrl, .alt = mods.alt, .super = mods.super, .timestamp_ns = self.now_ns };
            try self.rt.handleKey(ev);
            ev.down = false;
            try self.rt.handleKey(ev);
            try self.frame();
        }

        /// Type text into whatever has focus, as an input method would.
        pub fn typeText(self: *Self, text: []const u8) !void {
            if (!std.unicode.utf8ValidateSlice(text)) return error.InvalidUtf8;
            try self.rt.handleText(text);
            try self.frame();
        }

        // ---- pixels ----

        /// Render the current frame through the real renderer and read it back
        /// as RGBA8, rows from the top. Needs a harness made with `initOn` and a
        /// device that renders, such as Vulkan on lavapipe. Free the pixels
        /// with `allocator`.
        pub fn capture(self: *Self, allocator: std.mem.Allocator) !png.Image {
            const w: u32 = @intFromFloat(@ceil(self.size.width));
            const h: u32 = @intFromFloat(@ceil(self.size.height));
            var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(self.dev, w, h, .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 });
            defer target.deinit();
            try self.rt.renderOffscreen(self.now(), 0, 1.0, &target, scene.color_space.LinearPremul.black_opaque);
            const pixels = try allocator.alloc(u8, @as(usize, w) * h * 4);
            errdefer allocator.free(pixels);
            try self.dev.readImage(target.color_img, .{}, pixels, .{});
            return .{ .width = w, .height = h, .pixels = pixels };
        }
    };
}

fn isPath(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct" => |s| s.is_tuple,
        else => false,
    };
}

fn failed(err: Error, comptime fmt: []const u8, args: anytype) Error {
    std.debug.print("zer0.testing: " ++ fmt ++ "\n", args);
    return err;
}

/// The live node keyed `keys[keys.len - 1]` that sits inside nodes keyed by
/// the earlier ones, in that order. When several do, the one with the fewest
/// nodes between it and the outer keys wins; a tie is ambiguous.
fn findPath(tree: *const ui.MountTree, keys: []const ui.Key) !?MountId {
    std.debug.assert(keys.len > 0);
    var found: ?MountId = null;
    var best: usize = std.math.maxInt(usize);
    var tied = false;
    for (tree.hot.items, 0..) |hn, slot| {
        if (!hn.isAlive()) continue;
        const m = MountId.init(@intCast(slot), hn.generation);
        if (!tree.keyOf(m).eql(keys[keys.len - 1])) continue;
        var want = keys.len - 1;
        var up = hn.parent;
        // Nodes passed over between matched keys; above the outermost key
        // nothing counts.
        var skipped: usize = 0;
        while (want > 0 and up != ui.hot_node.none_slot) {
            const pn = tree.hot.items[up];
            if (tree.keyOf(MountId.init(up, pn.generation)).eql(keys[want - 1])) want -= 1 else skipped += 1;
            up = pn.parent;
        }
        if (want != 0) continue;
        if (keys.len == 1) skipped = 0;
        if (skipped < best) {
            best = skipped;
            found = m;
            tied = false;
        } else if (skipped == best) tied = true;
    }
    if (tied) return error.AmbiguousKey;
    return found;
}

fn nodeText(rt: anytype, m: MountId) ?[]const u8 {
    if (rt.fields.getConst(m)) |entry| return entry.field.text();
    const tree = &rt.host.tree;
    if (tree.getPropsConst(m)) |np| if (np.label_text.isValid()) return tree.texts.get(np.label_text);
    const hn = tree.resolveConst(m) orelse return null;
    var slot = hn.first_child;
    while (slot != ui.hot_node.none_slot) {
        const n = tree.hot.items[slot];
        // Text in a surface hanging from a node is not the node's text.
        if ((n.flags & ui.hot_node.HotNode.flag_portal) == 0) {
            if (nodeText(rt, MountId.init(slot, n.generation))) |t| return t;
        }
        slot = n.next_sibling;
    }
    return null;
}

const Counter = struct {
    pub const Action = union(enum) { plus, minus, typed: []const u8 };
    count: reactive.Cell(i64),
    text_len: usize = 0,

    pub fn init(graph: *reactive.Graph) !Counter {
        return .{ .count = try .create(graph, 0) };
    }

    pub fn view(self: *Counter, v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(12), .gap = 8 });
        var buf: [24]u8 = undefined;
        try root.label(.count, std.fmt.bufPrint(&buf, "{d}", .{try v.read(self.count)}) catch "", .{});
        var buttons = try root.row(.buttons, .{ .gap = 8 });
        try buttons.button(.plus, .{ .label = "+", .activate = .plus });
        try buttons.button(.minus, .{ .label = "-", .activate = .minus });
        try buttons.tip("Take one away");
        try root.textField(.name, .{ .change = .to(.typed) });
        var a = try root.row(.a, .{});
        try a.label(.same, "in a", .{});
        var b = try root.row(.b, .{});
        try b.label(.same, "in b", .{});
    }

    pub fn onAction(self: *Counter, act: Action) !void {
        switch (act) {
            .plus => try self.count.set(try self.count.get() + 1),
            .minus => try self.count.set(try self.count.get() - 1),
            .typed => |t| self.text_len = t.len,
        }
    }
};

test "the harness clicks, types, focuses and keeps time for an app" {
    var h = try Harness(Counter).init(std.testing.allocator, std.testing.io, .init(320, 240));
    defer h.deinit();
    try h.click(.plus);
    try h.click(.plus);
    try std.testing.expectEqual(@as(i64, 2), try h.app().count.get());
    try std.testing.expectEqualStrings("2", try h.textOf(.count));
    try std.testing.expectEqualStrings("+", try h.textOf(.plus));

    // Keys and paths.
    try h.expectFocused(.plus);
    try h.key(.tab, .{});
    try h.expectFocused(.minus);
    try std.testing.expect(h.focusedKey().?.eql(ui.ids.normalizeKey(.minus)));
    try std.testing.expectError(error.AmbiguousKey, h.textOf(.same));
    try std.testing.expectEqualStrings("in b", try h.textOf(.{ .b, .same }));
    try std.testing.expectEqualStrings("in a", try h.textOf(.{ .root, .a, .same }));
    try std.testing.expectError(error.KeyNotFound, h.find(.{ .a, .b }));
    try std.testing.expect(!try h.isShown(.nothing));

    // The tooltip waits for the clock, not for the wall.
    try h.hover(.minus);
    try std.testing.expect(!h.tipShown());
    try h.advance(499);
    try std.testing.expect(!h.tipShown());
    try h.advance(1);
    try std.testing.expectEqualStrings("Take one away", h.tipText().?);

    try h.click(.name);
    try h.typeText("héllo");
    try std.testing.expectEqualStrings("héllo", try h.textOf(.name));
    try std.testing.expectEqual(@as(usize, 6), h.app().text_len);
    try h.key(.backspace, .{});
    try std.testing.expectEqualStrings("héll", try h.textOf(.name));

    const r = try h.rectOf(.minus);
    try std.testing.expect(r.size.width > 0 and r.origin.x > (try h.rectOf(.plus)).origin.x);
    try std.testing.expectEqualStrings("-", (try h.accessOf(.minus)).name);
    try std.testing.expect(h.stats().actions_dispatched >= 2);
}

/// The app and test from the README, kept here so the README stays true.
const Mixer = struct {
    pub const Action = union(enum) { mute, volume: f32, name: []const u8 };

    muted: reactive.Cell(bool),
    volume: reactive.Cell(f32),

    pub fn init(graph: *reactive.Graph) !Mixer {
        return .{
            .muted = try reactive.Cell(bool).create(graph, false),
            .volume = try reactive.Cell(f32).create(graph, 40),
        };
    }

    pub fn view(self: *Mixer, v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{ .gap = 8, .padding = .all(16), .background = .theme(.surface) });
        try root.number(.level, self.volume, .{ .color = .theme(.muted) });
        try root.slider(.volume, .{ .value = .bind(self.volume), .max = 100, .step = 1, .change = .to(.volume) });
        try root.toggleSwitch(.mute, .{ .label = "Mute", .checked = .bind(self.muted), .activate = .mute });
        try root.textField(.name, .{ .placeholder = "Track name", .change = .to(.name) });
    }

    pub fn onAction(self: *Mixer, action: Action) !void {
        switch (action) {
            .mute => try self.muted.set(!try self.muted.get()),
            .volume => |value| try self.volume.set(value),
            .name => |text| _ = text,
        }
    }
};

test "the mixer mutes" {
    var h = try Harness(Mixer).init(std.testing.allocator, std.testing.io, .init(400, 300));
    defer h.deinit();
    try h.click(.mute);
    try std.testing.expect(try h.app().muted.get());
    try h.click(.name);
    try h.typeText("Drums");
    try std.testing.expectEqualStrings("Drums", try h.textOf(.name));
    try h.key(.tab, .{ .shift = true });
    try h.expectFocused(.mute);
    try h.advance(500);
}

test {
    _ = png;
    _ = golden;
}
