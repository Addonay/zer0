//! Headless tooltip state machine with open hover delay, shared sibling warm-up
//! grace window (instant swap while warm), immediate focus reveal, Escape
//! dismissal, and viewport-safe placement via `floating.solve`.
const std = @import("std");
const core = @import("../../core/root.zig");
const ids = @import("../../ui/ids.zig");
const floating = @import("../../ui/floating.zig");

pub const Phase = enum(u8) {
    closed,
    delay_open,
    open,
    delay_close,
};

pub const TooltipConfig = struct {
    open_delay: core.time.Duration = core.time.Duration.fromMs(450),
    close_delay: core.time.Duration = core.time.Duration.fromMs(120),
    warmup_grace: core.time.Duration = core.time.Duration.fromMs(500),
    placement: floating.FloatingOptions = .{ .side = .top, .alignment = .center, .gap = 6 },
};

pub const TooltipHost = struct {
    config: TooltipConfig = .{},
    phase: Phase = .closed,
    active_trigger: ids.MountId = ids.MountId.invalid(),
    anchor_rect: core.geometry.Rect = core.geometry.Rect.zero,
    popup_size: core.geometry.Size = core.geometry.Size.zero,
    deadline: ?core.time.Instant = null,
    warm_until: ?core.time.Instant = null,
    dismissed_trigger: ids.MountId = ids.MountId.invalid(),

    pub fn isOpen(self: *const TooltipHost) bool {
        return self.phase == .open or self.phase == .delay_close;
    }

    pub fn isWarm(self: *const TooltipHost, now: core.time.Instant) bool {
        const until = self.warm_until orelse return false;
        return now.ns < until.ns;
    }

    pub fn hoverEnter(
        self: *TooltipHost,
        trigger: ids.MountId,
        anchor: core.geometry.Rect,
        popup_size: core.geometry.Size,
        now: core.time.Instant,
    ) void {
        if (self.dismissed_trigger.eql(trigger)) return;
        self.dismissed_trigger = ids.MountId.invalid();
        self.active_trigger = trigger;
        self.anchor_rect = anchor;
        self.popup_size = popup_size;

        if (self.isOpen() or self.isWarm(now)) {
            self.phase = .open;
            self.deadline = null;
        } else {
            self.phase = .delay_open;
            self.deadline = now.plus(self.config.open_delay);
        }
    }

    pub fn hoverLeave(self: *TooltipHost, trigger: ids.MountId, now: core.time.Instant) void {
        if (self.dismissed_trigger.eql(trigger)) self.dismissed_trigger = ids.MountId.invalid();
        if (!self.active_trigger.eql(trigger)) return;
        switch (self.phase) {
            .delay_open => {
                self.phase = .closed;
                self.active_trigger = ids.MountId.invalid();
                self.deadline = null;
            },
            .open => {
                self.phase = .delay_close;
                self.deadline = now.plus(self.config.close_delay);
            },
            else => {},
        }
    }

    pub fn focusEnter(
        self: *TooltipHost,
        trigger: ids.MountId,
        anchor: core.geometry.Rect,
        popup_size: core.geometry.Size,
    ) void {
        self.dismissed_trigger = ids.MountId.invalid();
        self.active_trigger = trigger;
        self.anchor_rect = anchor;
        self.popup_size = popup_size;
        self.phase = .open;
        self.deadline = null;
    }

    pub fn focusLeave(self: *TooltipHost, trigger: ids.MountId, now: core.time.Instant) void {
        if (!self.active_trigger.eql(trigger)) return;
        self.closeNow(now);
    }

    pub fn escape(self: *TooltipHost, now: core.time.Instant) bool {
        if (self.phase == .closed) return false;
        self.dismissed_trigger = self.active_trigger;
        self.closeNow(now);
        return true;
    }

    pub fn closeNow(self: *TooltipHost, now: core.time.Instant) void {
        if (self.isOpen()) {
            self.warm_until = now.plus(self.config.warmup_grace);
        }
        self.phase = .closed;
        self.active_trigger = ids.MountId.invalid();
        self.deadline = null;
    }

    pub fn tick(self: *TooltipHost, now: core.time.Instant) bool {
        const dl = self.deadline orelse return false;
        if (now.ns < dl.ns) return false;
        self.deadline = null;
        switch (self.phase) {
            .delay_open => {
                self.phase = .open;
                return true;
            },
            .delay_close => {
                self.warm_until = now.plus(self.config.warmup_grace);
                self.phase = .closed;
                self.active_trigger = ids.MountId.invalid();
                return true;
            },
            else => return false,
        }
    }

    pub fn nextWake(self: *const TooltipHost) ?core.time.Instant {
        return self.deadline;
    }

    pub fn placement(self: *const TooltipHost, viewport: core.geometry.Rect) ?floating.FloatingResult {
        if (!self.isOpen()) return null;
        return floating.solve(self.anchor_rect, self.popup_size, viewport, self.config.placement);
    }
};

test "tooltip enforces hover delay, warms siblings, supports immediate focus, and dismisses on escape" {
    var tip: TooltipHost = .{};
    const t1 = ids.MountId.init(1, 1);
    const t2 = ids.MountId.init(2, 1);
    const anchor1 = core.geometry.Rect.init(100, 100, 40, 24);
    const anchor2 = core.geometry.Rect.init(160, 100, 40, 24);
    const pop = core.geometry.Size.init(120, 32);

    const t0 = core.time.Instant.fromNs(0);
    tip.hoverEnter(t1, anchor1, pop, t0);
    try std.testing.expectEqual(Phase.delay_open, tip.phase);
    try std.testing.expect(!tip.tick(t0.plus(core.time.Duration.fromMs(200))));
    try std.testing.expect(tip.tick(t0.plus(core.time.Duration.fromMs(500))));
    try std.testing.expect(tip.isOpen());
    try std.testing.expect(tip.placement(core.geometry.Rect.init(0, 0, 800, 600)) != null);

    // Leaving starts close delay and opens warmup window for sibling.
    const t_leave = t0.plus(core.time.Duration.fromMs(600));
    tip.hoverLeave(t1, t_leave);
    try std.testing.expectEqual(Phase.delay_close, tip.phase);
    try std.testing.expect(tip.tick(t_leave.plus(core.time.Duration.fromMs(150))));
    try std.testing.expect(!tip.isOpen());

    // Hovering t2 within warmup grace opens immediately.
    tip.hoverEnter(t2, anchor2, pop, t_leave.plus(core.time.Duration.fromMs(300)));
    try std.testing.expectEqual(Phase.open, tip.phase);

    // Escape closes and suppresses reopening on same trigger until pointer leaves.
    try std.testing.expect(tip.escape(t_leave.plus(core.time.Duration.fromMs(350))));
    tip.hoverEnter(t2, anchor2, pop, t_leave.plus(core.time.Duration.fromMs(400)));
    try std.testing.expectEqual(Phase.closed, tip.phase);
    tip.hoverLeave(t2, t_leave.plus(core.time.Duration.fromMs(410)));
    tip.focusEnter(t2, anchor2, pop);
    try std.testing.expectEqual(Phase.open, tip.phase);
}
