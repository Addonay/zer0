//! What a box does besides holding its children: moving, answering the
//! pointer and the keyboard, and opening a menu on a right click.
const std = @import("std");
const motion_spec = @import("../ui/motion_spec.zig");
const node_input = @import("../ui/node_input.zig");
const view = @import("../ui/view.zig");
const props = @import("../ui/props.zig");
const core = @import("../core/root.zig");
const os = @import("../os/types.zig");
const event = @import("event.zig");
const node = @import("node.zig");

const Event = event.Event;

pub const Curve = motion_spec.Curve;
pub const Ease = motion_spec.Ease;
pub const Pose = motion_spec.Pose;
pub const Stagger = motion_spec.Stagger;
pub const Enter = view.Enter;
pub const Exit = motion_spec.Exit;
pub const Animate = motion_spec.Animate;
pub const Loop = motion_spec.Loop;
pub const ScrollLink = motion_spec.ScrollLink;
pub const Drag = motion_spec.Drag;

/// How a box comes, goes and moves:
///
/// ```zig
/// ui.box(.{ .motion = .{
///     .enter = .{ .y = 8 },
///     .exit = .{ .opacity = 0 },
///     .layout = .bouncy,
/// } })
/// ```
///
/// When the desktop asks for less motion, things jump to where they end up.
pub const Motion = struct {
    /// Where it comes from when it is first shown.
    enter: ?Enter = null,
    /// Where it goes when it is left out of the view.
    exit: ?Exit = null,
    /// Opacity, offset, scale, rotation and colours follow a new value with a
    /// curve instead of jumping.
    animate: ?Animate = null,
    /// It glides to a new place or size in its parent.
    layout: ?Curve = null,
    /// A box of the next view with the same name flies from here.
    shared: []const u8 = "",
    /// A value that keeps moving while it is shown.
    loop: ?Loop = null,
    /// A value that follows how far the scroll area around it has scrolled.
    scroll: ?ScrollLink = null,
    /// It can be dragged, and comes to rest at a stop.
    drag: ?Drag = null,
};

pub const Scrollbars = props.ScrollbarMode;

/// How a scroll area moves.
pub const ScrollOptions = struct {
    /// Which way it scrolls.
    direction: props.ScrollDirection = .vertical,
    /// Momentum, give at the ends, and where it comes to rest.
    motion: ?motion_spec.ScrollMotion = null,
    /// When the scroll bars show.
    bars: Scrollbars = .always,
    /// Whether a notched wheel glides or jumps.
    smooth_wheel: ?bool = null,
};

pub const PointerInfo = node_input.PointerInfo;
pub const KeyInfo = node_input.KeyInfo;
pub const KeyCode = node_input.KeyCode;
pub const WheelInfo = node_input.WheelInfo;
pub const Composition = node_input.Composition;
pub const TextDelete = node_input.TextDelete;
pub const TextPurpose = os.TextPurpose;

/// The text around the caret of something that takes text itself. Input
/// methods use it to guess what comes next, and to put words right.
pub const TextAround = struct {
    /// A few lines are enough, and at most 4000 bytes are used.
    text: []const u8 = "",
    /// Where the caret is in `text`, in bytes.
    caret: u32 = 0,
    /// Where the selection began. The same as `caret` without one.
    anchor: ?u32 = null,
};

/// Where typed text goes, for a node that takes it.
pub const Typing = struct {
    caret: core.geometry.Rect,
    purpose: TextPurpose,
    around: TextAround,
};

/// All of it, as lowering takes it. Only boxes that do something have one.
pub const Extras = struct {
    motion: ?Motion = null,
    scroll: ?ScrollOptions = null,
    typing: ?Typing = null,
    /// The keyboard can stop at it.
    focusable: bool = false,
    handlers: node_input.NodeHandlers(Event) = .{},
    menu: []const node.MenuEntry = &.{},
    drag: ?Event = null,
    /// The stop a `motion.drag` came to rest at.
    settled: ?Event = null,
    secondary: ?Event = null,

    /// Nothing that needs an `Extras`.
    pub fn isPlain(self: *const Extras) bool {
        return self.motion == null and self.scroll == null and self.menu.len == 0 and
            self.drag == null and self.settled == null and self.secondary == null and
            !self.focusable and !self.handlers.hasPointer() and !self.handlers.hasKey() and
            self.typing == null;
    }
};
