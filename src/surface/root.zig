//! Fullscreen fragment-shader window: one SPIR-V stage, one uniform block, no
//! retained UI. Use `zer0.run` for applications.
const surface = @import("surface.zig");

pub const run = surface.run;
pub const Event = surface.Event;
pub const Options = surface.Options;
pub const Center = @import("center.zig").Center;
pub const Spring = @import("spring.zig").Spring;

test {
    @import("std").testing.refAllDecls(@This());
}
