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
    pub const undo_history = @import("ui/undo_history.zig");
    pub const virtual_grid = @import("ui/virtual_grid.zig");
};

pub const reactive = struct {
    pub const computed_map = @import("reactive/computed_map.zig");
    pub const context = @import("reactive/context.zig");
    pub const delivery = @import("reactive/delivery.zig");
    pub const derived_slice = @import("reactive/derived_slice.zig");
    pub const entity_store = @import("reactive/entity_store.zig");
    pub const event_bus = @import("reactive/event_bus.zig");
    pub const form = @import("reactive/form.zig");
    pub const fsm = @import("reactive/fsm.zig");
    pub const history = @import("reactive/history.zig");
    pub const journal = @import("reactive/journal.zig");
    pub const lens = @import("reactive/lens.zig");
    pub const map_signal = @import("reactive/map_signal.zig");
    pub const optimistic = @import("reactive/optimistic.zig");
    pub const persist = @import("reactive/persist.zig");
    pub const query_cache = @import("reactive/query_cache.zig");
    pub const scheduler = @import("reactive/scheduler.zig");
    pub const selection = @import("reactive/selection.zig");
    pub const signal_ops = @import("reactive/signal_ops.zig");
    pub const store = @import("reactive/store.zig");
    pub const time_travel = @import("reactive/time_travel.zig");
    pub const window_view = @import("reactive/window_view.zig");
};

pub const motion = struct {
    pub const channel_value = @import("motion/channel_value.zig");
    pub const choreography = @import("motion/choreography.zig");
    pub const constraints = @import("motion/constraints.zig");
    pub const follow_chain = @import("motion/follow_chain.zig");
    pub const gesture_spring = @import("motion/gesture_spring.zig");
    pub const integrators = @import("motion/integrators.zig");
    pub const keyframe = @import("motion/keyframe.zig");
    pub const layout_transition = @import("motion/layout_transition.zig");
    pub const oscillator = @import("motion/oscillator.zig");
    pub const particles = @import("motion/particles.zig");
    pub const quality_review = @import("motion/quality_review.zig");
    pub const quaternion = @import("motion/quaternion.zig");
    pub const replay = @import("motion/replay.zig");
    pub const scroll_driver = @import("motion/scroll_driver.zig");
    pub const stagger = @import("motion/stagger.zig");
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
