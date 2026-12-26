//! Inspectable named spring presets built from perceptual and physical forms
//! matching spec/18-springs.md and spec/47-motion-api.md.
const std = @import("std");
const spring_params = @import("spring_params.zig");

pub const PresetName = enum(u8) {
    tap,
    snappy,
    smooth,
    gentle,
    bouncy,
    stiff,
    sheet,
    popover,
    detent,
    critical_default,
};

pub const PresetInfo = struct {
    name: PresetName,
    label: []const u8,
    params: spring_params.SpringParams,
};

/// `spec/47-motion-api.md`: `response(.ms(190), bounce = 0.04)`.
pub const tap: spring_params.SpringParams = .{
    .mass = 1.0,
    .stiffness = (std.math.tau / 0.19) * (std.math.tau / 0.19),
    .damping = 2.0 * (1.0 - 0.04) * (std.math.tau / 0.19),
};

/// `spec/47-motion-api.md`: panel spring `mass = 1, stiffness = 320, damping = 28`.
pub const sheet: spring_params.SpringParams = .{
    .mass = 1.0,
    .stiffness = 320.0,
    .damping = 28.0,
};

pub const snappy: spring_params.SpringParams = .{
    .mass = 1.0,
    .stiffness = (std.math.tau / 0.24) * (std.math.tau / 0.24),
    .damping = 2.0 * 0.92 * (std.math.tau / 0.24),
};

pub const smooth: spring_params.SpringParams = .{
    .mass = 1.0,
    .stiffness = (std.math.tau / 0.36) * (std.math.tau / 0.36),
    .damping = 2.0 * 1.0 * (std.math.tau / 0.36),
};

pub const gentle: spring_params.SpringParams = .{
    .mass = 1.0,
    .stiffness = (std.math.tau / 0.50) * (std.math.tau / 0.50),
    .damping = 2.0 * 0.96 * (std.math.tau / 0.50),
};

pub const bouncy: spring_params.SpringParams = .{
    .mass = 1.0,
    .stiffness = (std.math.tau / 0.34) * (std.math.tau / 0.34),
    .damping = 2.0 * 0.65 * (std.math.tau / 0.34),
};

pub const stiff: spring_params.SpringParams = .{
    .mass = 1.0,
    .stiffness = 520.0,
    .damping = 42.0,
};

pub const popover: spring_params.SpringParams = .{
    .mass = 1.0,
    .stiffness = (std.math.tau / 0.22) * (std.math.tau / 0.22),
    .damping = 2.0 * 0.88 * (std.math.tau / 0.22),
};

pub const detent: spring_params.SpringParams = .{
    .mass = 1.0,
    .stiffness = 440.0,
    .damping = 38.0,
};

/// Matches legacy `src/surface/spring.zig` critically damped `frequency = 15.0`.
pub const critical_default: spring_params.SpringParams = .{
    .mass = 1.0,
    .stiffness = 225.0,
    .damping = 30.0,
};

pub fn get(name: PresetName) spring_params.SpringParams {
    return switch (name) {
        .tap => tap,
        .snappy => snappy,
        .smooth => smooth,
        .gentle => gentle,
        .bouncy => bouncy,
        .stiff => stiff,
        .sheet => sheet,
        .popover => popover,
        .detent => detent,
        .critical_default => critical_default,
    };
}

pub fn all() [10]PresetInfo {
    return .{
        .{ .name = .tap, .label = "tap", .params = tap },
        .{ .name = .snappy, .label = "snappy", .params = snappy },
        .{ .name = .smooth, .label = "smooth", .params = smooth },
        .{ .name = .gentle, .label = "gentle", .params = gentle },
        .{ .name = .bouncy, .label = "bouncy", .params = bouncy },
        .{ .name = .stiff, .label = "stiff", .params = stiff },
        .{ .name = .sheet, .label = "sheet", .params = sheet },
        .{ .name = .popover, .label = "popover", .params = popover },
        .{ .name = .detent, .label = "detent", .params = detent },
        .{ .name = .critical_default, .label = "critical_default", .params = critical_default },
    };
}

test "all spring presets validate and expose finite settle estimates" {
    for (all()) |info| {
        try info.params.validate();
        const est = info.params.estimatedSettleSeconds();
        try std.testing.expect(est > 0 and est < 5.0);
    }
    try std.testing.expectEqual(spring_params.Regime.critical, critical_default.regime());
}
