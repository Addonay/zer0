//! A node's own pointer and key handlers (spec/10 "per-node event handlers",
//! PLAN I.8): what they receive, how they pass an event on, and the options
//! `View.on` and `InteractiveActions.on` take.
//!
//! Pointer events go to the deepest node under the pointer that has a handler
//! for them, then to enclosing nodes with handlers, until one stops them. A
//! press captures: moves and the release go to the node that took the press
//! until every button is up, even outside it. Key events go to the focused
//! node and then to the nodes around it the same way.
const std = @import("std");
const payload = @import("payload.zig");
const props = @import("props.zig");
const input_router = @import("input_router.zig");

pub const KeyCode = input_router.KeyCode;

/// The modifier keys held.
pub const Mods = packed struct(u8) {
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    super: bool = false,
    _pad: u4 = 0,
};

/// What did it: a mouse, a finger or a pen.
pub const Source = enum(u8) { mouse, touch, pen };

/// What a pointer handler receives. `extern` so it crosses the hot-reload
/// boundary as it is.
pub const PointerInfo = extern struct {
    /// Where the pointer is, in the node's own coordinates (its top-left is 0, 0).
    x: f32 = 0,
    y: f32 = 0,
    /// Pen pressure, 0 to 1; 0 for a mouse.
    pressure: f32 = 0,
    /// The button that went down or up (`PointerButton`); for a move, the
    /// lowest one held, or 255 for none.
    button: u8 = 255,
    /// Every button held, one bit per `PointerButton` value.
    buttons: u8 = 0,
    /// The keys held.
    mods: Mods = .{},
    /// 2 for the second press of a double click.
    clicks: u8 = 1,
    /// A mouse, a finger or a pen.
    source: Source = .mouse,

    pub fn held(self: PointerInfo, button: u8) bool {
        return button < 8 and (self.buttons >> @intCast(button)) & 1 != 0;
    }
};

/// What a key handler receives.
pub const KeyInfo = extern struct {
    code: KeyCode = .tab,
    mods: Mods = .{},
    repeat: bool = false,
    down: bool = true,
};

/// What turned the wheel: notches, or fingers that move smoothly.
pub const WheelSource = enum(u8) { wheel, touchpad, other };

/// What a wheel handler receives.
pub const WheelInfo = extern struct {
    /// Where the pointer is, in the node's own coordinates (its top-left is 0, 0).
    x: f32 = 0,
    y: f32 = 0,
    /// How far to scroll, in logical pixels: right and down are positive.
    dx: f32 = 0,
    dy: f32 = 0,
    /// The same in notches of a wheel, 0 when it has none.
    notches_x: f32 = 0,
    notches_y: f32 = 0,
    /// The keys held. With Shift a plain wheel already goes sideways.
    mods: Mods = .{},
    /// A wheel with notches, a touchpad, or something else.
    source: WheelSource = .wheel,
    /// The fingers were lifted, and nothing moved: time to glide on.
    done: bool = false,
    /// The user has scrolling turned around ("natural").
    inverted: bool = false,
};

/// What an input method is still making. Show it at the caret, without
/// keeping it: the finished text comes as typed text.
pub const Composition = struct {
    /// All of it so far. Empty when it is over. Good until the handler returns.
    text: []const u8 = "",
    /// The caret in it, or what is marked, in bytes.
    from: u32 = 0,
    to: u32 = 0,
};

/// Text an input method takes away around the caret, to put something better
/// in its place.
pub const TextDelete = struct {
    /// How many bytes before the caret or selection.
    before: u32 = 0,
    /// How many bytes after it.
    after: u32 = 0,
};

/// Up to this many keys in a handler's `keys`.
pub const max_filter_keys = 12;

/// The keys a key handler takes, packed three to a float (8 bits each, the
/// key's value plus one; 0 is empty) so the whole filter is one property and
/// every value is an integer a float holds exactly.
pub const KeyFilter = struct {
    pub fn encode(keys: []const KeyCode) error{TooManyKeys}![4]f32 {
        if (keys.len > max_filter_keys) return error.TooManyKeys;
        var lanes: [4]u32 = @splat(0);
        for (keys, 0..) |k, i| lanes[i / 3] |= (@as(u32, @backingInt(k)) + 1) << @intCast((i % 3) * 8);
        var out: [4]f32 = undefined;
        for (&out, lanes) |*o, l| o.* = @floatFromInt(l);
        return out;
    }

    pub fn contains(raw: [4]f32, key: KeyCode) bool {
        const want: u32 = @as(u32, @backingInt(key)) + 1;
        for (raw) |f| {
            const lane: u32 = @intFromFloat(f);
            inline for (0..3) |i| if ((lane >> (i * 8)) & 0xff == want) return true;
        }
        return false;
    }
};

/// A node's own handlers. Each fills its action's payload with what happened.
///
/// ```zig
/// try v.canvasWith(.pad, .{ .accessible_name = "Drawing", .width = .{ .px = 300 }, .height = .{ .px = 200 } });
/// try v.on(.{ .pointer_down = .to(.pen_down), .pointer_move = .to(.pen_move), .pointer_up = .to(.pen_up) });
/// ```
pub fn NodeHandlers(comptime Action: type) type {
    return struct {
        /// A button was pressed on it, or a finger put down.
        pointer_down: ?payload.Handler(Action, PointerInfo) = null,
        /// Moves over the node, and every move while it holds a press.
        pointer_move: ?payload.Handler(Action, PointerInfo) = null,
        /// The button was let go, wherever the pointer is by then.
        pointer_up: ?payload.Handler(Action, PointerInfo) = null,
        /// The pointer came over the node or something inside it.
        pointer_enter: ?payload.Handler(Action, PointerInfo) = null,
        /// The pointer left it.
        pointer_leave: ?payload.Handler(Action, PointerInfo) = null,
        /// The wheel or two fingers scrolled over the node.
        wheel: ?payload.Handler(Action, WheelInfo) = null,
        /// Text was typed while the node has focus.
        text: ?payload.Handler(Action, []const u8) = null,
        /// An input method is making text, or stopped.
        compose: ?payload.Handler(Action, Composition) = null,
        /// An input method removes text around the caret.
        text_delete: ?payload.Handler(Action, TextDelete) = null,
        /// Keys while the node or something inside it has focus.
        key_down: ?payload.Handler(Action, KeyInfo) = null,
        /// A key was let go while it has focus.
        key_up: ?payload.Handler(Action, KeyInfo) = null,
        /// Only these keys reach `key_down` and `key_up`; empty takes all.
        /// At most `max_filter_keys`.
        keys: []const KeyCode = &.{},
        /// Pointer events this node handles do not go on to enclosing nodes'
        /// handlers, and a wheel it handles scrolls nothing around it.
        stop_pointer: bool = true,
        /// The same for keys.
        stop_keys: bool = true,
        /// Pointer events this node handles skip the library's own reaction:
        /// focus, clicks, drags and scrolling.
        prevent_pointer: bool = false,
        /// Keys this node handles skip the library's own reaction: editing,
        /// focus moves, `onKeyEvent` and the rest.
        prevent_keys: bool = false,

        pub fn hasPointer(self: @This()) bool {
            return self.pointer_down != null or self.pointer_move != null or self.pointer_up != null or self.pointer_enter != null or self.pointer_leave != null or self.wheel != null;
        }

        pub fn hasText(self: @This()) bool {
            return self.text != null or self.compose != null or self.text_delete != null;
        }

        pub fn hasKey(self: @This()) bool {
            return self.key_down != null or self.key_up != null;
        }

        /// The `input_flags` property for these handlers.
        pub fn flags(self: @This()) u32 {
            var f: u32 = 0;
            if (self.hasPointer()) {
                if (self.stop_pointer) f |= props.input_stop_pointer;
                if (self.prevent_pointer) f |= props.input_prevent_pointer;
            }
            if (self.hasKey()) {
                if (self.stop_keys) f |= props.input_stop_key;
                if (self.prevent_keys) f |= props.input_prevent_key;
            }
            return f;
        }
    };
}

test "a key filter holds up to twelve keys and finds them" {
    const raw = try KeyFilter.encode(&.{ .enter, .escape, .key_a, .arrow_up });
    try std.testing.expect(KeyFilter.contains(raw, .enter));
    try std.testing.expect(KeyFilter.contains(raw, .arrow_up));
    try std.testing.expect(!KeyFilter.contains(raw, .tab));
    const all: [12]KeyCode = @splat(.menu);
    _ = try KeyFilter.encode(&all);
    const too_many: [13]KeyCode = @splat(.menu);
    try std.testing.expectError(error.TooManyKeys, KeyFilter.encode(&too_many));
}

test "handler flags follow which handlers are set" {
    const A = union(enum) { p: PointerInfo, k: KeyInfo };
    const h: NodeHandlers(A) = .{ .pointer_down = .to(.p), .prevent_pointer = true };
    try std.testing.expectEqual(props.input_stop_pointer | props.input_prevent_pointer, h.flags());
    const k: NodeHandlers(A) = .{ .key_down = .to(.k), .stop_keys = false };
    try std.testing.expectEqual(@as(u32, 0), k.flags());
    const info: PointerInfo = .{ .buttons = 0b101 };
    try std.testing.expect(info.held(0) and !info.held(1) and info.held(2));
}
