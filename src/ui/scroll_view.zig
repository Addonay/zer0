//! Scroll container state: clamping, rubberband overscroll math,
//! scroll-to-reveal-rect for keyboard focus & active options, bottom-pin chat
//! mode, scrollbar thumb geometry, and sticky header offset calculation
//! (spec/09-lists.md, spec/47-motion-api.md).
const std = @import("std");
const core = @import("../core/root.zig");

pub const ScrollThumb = struct {
    offset: f32,
    length: f32,
    visible: bool,
};

pub const ScrollState = struct {
    offset_x: f64 = 0,
    offset_y: f64 = 0,
    content_width: f64 = 0,
    content_height: f64 = 0,
    viewport_width: f64 = 0,
    viewport_height: f64 = 0,
    /// When true (e.g. chat transcript), keeps end distance pinned across growth.
    pin_to_bottom: bool = false,
    velocity_x: f64 = 0,
    velocity_y: f64 = 0,

    pub fn maxScrollX(self: ScrollState) f64 {
        return @max(0.0, self.content_width - self.viewport_width);
    }

    pub fn maxScrollY(self: ScrollState) f64 {
        return @max(0.0, self.content_height - self.viewport_height);
    }

    pub fn isAtBottom(self: ScrollState, tolerance: f64) bool {
        return self.maxScrollY() - self.offset_y <= tolerance;
    }

    pub fn clamp(self: *ScrollState) void {
        self.offset_x = std.math.clamp(self.offset_x, 0.0, self.maxScrollX());
        self.offset_y = std.math.clamp(self.offset_y, 0.0, self.maxScrollY());
    }

    pub fn setContentSize(self: *ScrollState, width: f64, height: f64) void {
        const old_max_y = self.maxScrollY();
        const dist_from_bottom = @max(0.0, old_max_y - self.offset_y);
        self.content_width = @max(0.0, width);
        self.content_height = @max(0.0, height);
        if (self.pin_to_bottom) {
            self.offset_y = @max(0.0, self.maxScrollY() - dist_from_bottom);
        }
        self.clamp();
    }

    pub fn scrollBy(self: *ScrollState, dx: f64, dy: f64) void {
        self.offset_x += dx;
        self.offset_y += dy;
        self.clamp();
        if (dy < 0 and !self.isAtBottom(2.0)) {
            self.pin_to_bottom = false;
        }
    }

    /// Minimal scroll delta to make `[item_top, item_top + item_height]` visible.
    pub fn revealVertical(self: *ScrollState, item_top: f64, item_height: f64, padding: f64) void {
        const top = item_top - padding;
        const bottom = item_top + item_height + padding;
        if (top < self.offset_y) {
            self.offset_y = top;
        } else if (bottom > self.offset_y + self.viewport_height) {
            self.offset_y = bottom - self.viewport_height;
        }
        self.clamp();
    }

    /// Compute vertical scrollbar thumb position & length (enforcing min thumb size).
    pub fn verticalThumb(self: ScrollState, track_length: f32, min_thumb: f32) ScrollThumb {
        if (self.content_height <= self.viewport_height or self.content_height <= 0 or track_length <= 0) {
            return .{ .offset = 0, .length = track_length, .visible = false };
        }
        const ratio = @as(f32, @floatCast(self.viewport_height / self.content_height));
        const len = std.math.clamp(track_length * ratio, min_thumb, track_length);
        const travel = @max(0.0, track_length - len);
        const frac = @as(f32, @floatCast(self.offset_y / self.maxScrollY()));
        return .{
            .offset = travel * std.math.clamp(frac, 0.0, 1.0),
            .length = len,
            .visible = true,
        };
    }

    /// Rubberband displacement resistance curve for overscroll (spec/47-motion-api.md).
    pub fn rubberBand(overscroll: f64, limit: f64) f64 {
        if (limit <= 0 or overscroll == 0) return 0;
        const sign: f64 = if (overscroll < 0) -1.0 else 1.0;
        const mag = @abs(overscroll);
        const c: f64 = 0.55;
        return sign * (1.0 - (1.0 / ((mag * c / limit) + 1.0))) * limit;
    }

    /// Compute sticky header Y offset clamped between its natural start and the next header.
    pub fn stickyOffset(self: ScrollState, section_top: f64, section_height: f64, header_height: f64) f32 {
        const min_y = section_top;
        const max_y = section_top + @max(0.0, section_height - header_height);
        return @floatCast(std.math.clamp(self.offset_y, min_y, max_y) - section_top);
    }

    /// Exponential momentum decay step; returns `true` while still moving.
    pub fn advanceMomentum(self: *ScrollState, dt_seconds: f64, decay_per_second: f64) bool {
        if (dt_seconds <= 0) return @abs(self.velocity_x) > 0.5 or @abs(self.velocity_y) > 0.5;
        const factor = @exp(-decay_per_second * dt_seconds);
        self.offset_x += self.velocity_x * dt_seconds;
        self.offset_y += self.velocity_y * dt_seconds;
        self.velocity_x *= factor;
        self.velocity_y *= factor;
        self.clamp();
        if (@abs(self.velocity_x) < 0.5) self.velocity_x = 0;
        if (@abs(self.velocity_y) < 0.5) self.velocity_y = 0;
        return self.velocity_x != 0 or self.velocity_y != 0;
    }
};

pub fn dummyBoundsCheck(r: core.geometry.Rect) bool {
    return r.size.width >= 0 and r.size.height >= 0;
}

test "scroll state handles reveal, bottom-pin, thumbs, rubberband, and sticky headers" {
    var s: ScrollState = .{
        .content_height = 1000,
        .viewport_height = 200,
        .pin_to_bottom = true,
    };
    s.offset_y = 800; // at bottom
    s.setContentSize(0, 1200);
    try std.testing.expectEqual(@as(f64, 1000), s.offset_y); // stays pinned!

    s.scrollBy(0, -500);
    try std.testing.expect(!s.pin_to_bottom);
    try std.testing.expectEqual(@as(f64, 500), s.offset_y);

    s.revealVertical(100, 30, 10);
    try std.testing.expectEqual(@as(f64, 90), s.offset_y);

    const thumb = s.verticalThumb(200, 24);
    try std.testing.expect(thumb.visible);
    try std.testing.expect(thumb.length >= 24);

    // Rubberband strictly compresses large overscroll below limit.
    const rb = ScrollState.rubberBand(500, 80);
    try std.testing.expect(rb > 0 and rb < 80);

    s.offset_y = 150;
    try std.testing.expectEqual(@as(f32, 50), s.stickyOffset(100, 200, 30));
    s.offset_y = 500;
    try std.testing.expectEqual(@as(f32, 170), s.stickyOffset(100, 200, 30));
}
