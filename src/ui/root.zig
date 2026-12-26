//! zer0 component system, authoring API, keyed reconciliation, Zafi layout
//! bridge, hit-testing, input routing, scrolling, editable text field, focus &
//! overlay management, nested menus, virtualized collections, headless
//! behaviors, accessibility bridge, and differential oracle.
pub const ids = @import("ids.zig");
pub const source_loc = @import("source_loc.zig");
pub const errors = @import("errors.zig");
pub const props = @import("props.zig");
pub const text_store = @import("text_store.zig");
pub const style_tokens = @import("style_tokens.zig");
pub const hot_node = @import("hot_node.zig");
pub const semantics = @import("semantics.zig");
pub const descriptor = @import("descriptor.zig");
pub const handler = @import("handler.zig");
pub const custom_paint = @import("custom_paint.zig");
pub const text = @import("text.zig");
pub const window_icons = @import("window_icons.zig");
pub const payload = @import("payload.zig");
pub const view = @import("view.zig");
pub const tree = @import("tree.zig");
pub const reconcile_keyed = @import("reconcile_keyed.zig");
pub const staging = @import("staging.zig");
pub const patch = @import("patch.zig");
pub const exit_layer = @import("exit_layer.zig");
pub const invalidation = @import("invalidation.zig");
pub const reactive_bridge = @import("reactive_bridge.zig");
pub const reconciler = @import("reconciler.zig");
pub const zafi_bridge = @import("zafi_bridge.zig");
pub const hit_test = @import("hit_test.zig");
pub const input_router = @import("input_router.zig");
pub const scroll_view = @import("scroll_view.zig");
pub const text_field = @import("text_field.zig");
pub const list_adapter = @import("list_adapter.zig");
pub const accessibility_bridge = @import("accessibility_bridge.zig");
pub const component_host = @import("component_host.zig");
pub const focus = @import("focus.zig");
pub const overlay = @import("overlay.zig");
pub const portal = @import("portal.zig");
pub const floating = @import("floating.zig");
pub const virtual_list = @import("virtual_list.zig");
pub const splitter = @import("splitter.zig");
pub const shortcuts = @import("shortcuts.zig");
pub const press_guard = @import("press_guard.zig");
pub const command_palette = @import("command_palette.zig");

pub const Text = text.Text;
pub const PaintList = custom_paint.PaintList;
pub const KeyEvent = input_router.KeyEvent;
pub const MountId = ids.MountId;
pub const ComponentKindId = ids.ComponentKindId;
pub const Key = ids.Key;
pub const View = view.View;
pub const ChildActionAdapter = view.ChildActionAdapter;
pub const Input = view.Input;
pub const Handler = view.Handler;
pub const ThemeColor = view.ThemeColor;
pub const StagedTree = descriptor.StagedTree;
pub const MountTree = tree.MountTree;
pub const Reconciler = reconciler.Reconciler;
pub const ZafiBridge = zafi_bridge.ZafiBridge;
pub const InputRouter = input_router.InputRouter;
pub const ScrollState = scroll_view.ScrollState;
pub const TextField = text_field.TextField;
pub const ListAdapter = list_adapter.ListAdapter;
pub const AccessibilityBridge = accessibility_bridge.AccessibilityBridge;
pub const WindowHost = component_host.WindowHost;
pub const Sink = handler.Sink;
pub const ThemeRegistry = style_tokens.ThemeRegistry;
pub const FocusManager = focus.FocusManager;
pub const OverlayStack = overlay.OverlayStack;
pub const PortalRegistry = portal.PortalRegistry;
pub const FenwickHeights = virtual_list.FenwickHeights;
pub const RowPool = virtual_list.RowPool;
pub const SplitView = splitter.SplitView;
pub const ShortcutMap = shortcuts.ShortcutMap;
pub const PressGuard = press_guard.PressGuard;
pub const PaletteMachine = command_palette.PaletteMachine;
pub const ExitManager = exit_layer.ExitManager;
pub const Error = errors.Error;

test {
    @import("std").testing.refAllDecls(@This());
    _ = @import("oracle.zig");
    _ = @import("tests/counter.zig");
    _ = @import("tests/palette.zig");
    _ = @import("tests/composition.zig");
    _ = @import("tests/milestones_d_e.zig");
    _ = @import("tests/suite.zig");
}
