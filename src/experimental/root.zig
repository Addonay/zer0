//! Building blocks that no part of the zer0 runtime uses yet.
//!
//! Everything here compiles and is tested, but nothing is reachable from
//! `@import("zer0")`. A module moves back to `ui`, `reactive` or `motion` once
//! `View` or the runtime actually uses it.

pub const ui = struct {
    pub const clipboard = @import("ui/clipboard.zig");
    pub const component = @import("ui/component.zig");
    pub const context = @import("ui/context.zig");
    pub const control_state = @import("ui/control_state.zig");
    pub const dialog_host = @import("ui/dialog_host.zig");
    pub const drag_drop = @import("ui/drag_drop.zig");
    pub const inspector = @import("ui/inspector.zig");
    pub const menu = @import("ui/menu.zig");
    pub const table_model = @import("ui/table_model.zig");
    pub const tabs = @import("ui/tabs.zig");
    pub const toast = @import("ui/toast.zig");
    pub const tooltip = @import("ui/tooltip.zig");
    pub const tree_view = @import("ui/tree_view.zig");
    pub const virtual_grid = @import("ui/virtual_grid.zig");
};

pub const reactive = struct {
    pub const context = @import("reactive/context.zig");
    pub const event_bus = @import("reactive/event_bus.zig");
    pub const fsm = @import("reactive/fsm.zig");
    pub const persist = @import("reactive/persist.zig");
    pub const time_travel = @import("reactive/time_travel.zig");
};

pub const motion = struct {
    pub const channel_value = @import("motion/channel_value.zig");
    pub const choreography = @import("motion/choreography.zig");
    pub const constraints = @import("motion/constraints.zig");
    pub const follow_chain = @import("motion/follow_chain.zig");
    pub const integrators = @import("motion/integrators.zig");
    pub const oscillator = @import("motion/oscillator.zig");
    pub const quality_review = @import("motion/quality_review.zig");
    pub const quaternion = @import("motion/quaternion.zig");
    pub const replay = @import("motion/replay.zig");
    pub const scroll_driver = @import("motion/scroll_driver.zig");
    pub const svg_morph = @import("motion/svg_morph.zig");
    pub const transition = @import("motion/transition.zig");
    pub const xpbd = @import("motion/xpbd.zig");
};

test {
    const testing = @import("std").testing;
    testing.refAllDecls(ui);
    testing.refAllDecls(reactive);
    testing.refAllDecls(motion);
}
