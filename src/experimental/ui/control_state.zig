//! Headless interactive control state machines independent of fonts, pixels,
//! and shaders: button/toggle, tri-state checkbox, radio group, disclosure,
//! tab strip, and clamped slider/stepper.
const std = @import("std");

pub const CheckboxValue = enum(u8) {
    unchecked,
    checked,
    indeterminate,

    pub fn toggle(self: CheckboxValue) CheckboxValue {
        return switch (self) {
            .unchecked, .indeterminate => .checked,
            .checked => .unchecked,
        };
    }
};

pub const ToggleState = struct {
    on: bool = false,
    disabled: bool = false,
    busy: bool = false,

    pub fn press(self: *ToggleState) bool {
        if (self.disabled or self.busy) return false;
        self.on = !self.on;
        return true;
    }
};

pub const CheckboxState = struct {
    value: CheckboxValue = .unchecked,
    disabled: bool = false,

    pub fn activate(self: *CheckboxState) bool {
        if (self.disabled) return false;
        self.value = self.value.toggle();
        return true;
    }
};

pub const DisclosureState = struct {
    expanded: bool = false,
    disabled: bool = false,

    pub fn toggle(self: *DisclosureState) bool {
        if (self.disabled) return false;
        self.expanded = !self.expanded;
        return true;
    }
};

pub const SliderState = struct {
    value: f64,
    min: f64,
    max: f64,
    step: f64,
    disabled: bool = false,

    pub fn init(value: f64, min: f64, max: f64, step: f64) SliderState {
        std.debug.assert(min <= max and step > 0);
        return .{
            .value = std.math.clamp(value, min, max),
            .min = min,
            .max = max,
            .step = step,
        };
    }

    pub fn set(self: *SliderState, raw: f64) bool {
        if (self.disabled or !std.math.isFinite(raw)) return false;
        const clamped = std.math.clamp(raw, self.min, self.max);
        const snapped = @round((clamped - self.min) / self.step) * self.step + self.min;
        const final = std.math.clamp(snapped, self.min, self.max);
        if (final == self.value) return false;
        self.value = final;
        return true;
    }

    pub fn increment(self: *SliderState, steps: f64) bool {
        return self.set(self.value + self.step * steps);
    }

    pub fn normalized(self: SliderState) f64 {
        if (self.max == self.min) return 0;
        return (self.value - self.min) / (self.max - self.min);
    }
};

pub const TabsState = struct {
    count: usize,
    active: usize = 0,

    pub fn select(self: *TabsState, index: usize) bool {
        if (index >= self.count or index == self.active) return false;
        self.active = index;
        return true;
    }

    pub fn next(self: *TabsState) bool {
        if (self.count == 0) return false;
        return self.select((self.active + 1) % self.count);
    }

    pub fn prev(self: *TabsState) bool {
        if (self.count == 0) return false;
        return self.select(if (self.active == 0) self.count - 1 else self.active - 1);
    }
};

test "headless control states enforce disabled, busy, indeterminate, and bounds" {
    var tog: ToggleState = .{ .busy = true };
    try std.testing.expect(!tog.press());
    tog.busy = false;
    try std.testing.expect(tog.press());
    try std.testing.expect(tog.on);

    var cb: CheckboxState = .{ .value = .indeterminate };
    try std.testing.expect(cb.activate());
    try std.testing.expectEqual(CheckboxValue.checked, cb.value);
    try std.testing.expect(cb.activate());
    try std.testing.expectEqual(CheckboxValue.unchecked, cb.value);

    var slider = SliderState.init(5, 0, 10, 2);
    try std.testing.expectEqual(@as(f64, 5), slider.value);
    try std.testing.expect(slider.set(9.2));
    try std.testing.expectEqual(@as(f64, 10), slider.value);
    try std.testing.expectEqual(@as(f64, 1.0), slider.normalized());

    var tabs: TabsState = .{ .count = 3, .active = 0 };
    try std.testing.expect(tabs.prev());
    try std.testing.expectEqual(@as(usize, 2), tabs.active);
    try std.testing.expect(tabs.next());
    try std.testing.expectEqual(@as(usize, 0), tabs.active);
}
