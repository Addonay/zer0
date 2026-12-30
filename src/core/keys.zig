//! One key vocabulary for the whole library. The OS layer (`zer0.os`) reports
//! keys with these values and the UI routes them unchanged, so there is no
//! translation table between the window system and widgets.
//!
//! The first block keeps the order of the original `ui.input_router.KeyCode`
//! so stored values stay stable. New keys are appended.
pub const Key = enum(u8) {
    tab,
    space,
    enter,
    escape,
    backspace,
    delete,
    insert,
    print_screen,
    pause,
    caps_lock,
    num_lock,
    scroll_lock,
    menu,
    arrow_up,
    arrow_down,
    arrow_left,
    arrow_right,
    home,
    end,
    page_up,
    page_down,
    key_a,
    key_b,
    key_c,
    key_d,
    key_e,
    key_f,
    key_g,
    key_h,
    key_i,
    key_j,
    key_k,
    key_l,
    key_m,
    key_n,
    key_o,
    key_p,
    key_q,
    key_r,
    key_s,
    key_t,
    key_u,
    key_v,
    key_w,
    key_x,
    key_y,
    key_z,
    digit_0,
    digit_1,
    digit_2,
    digit_3,
    digit_4,
    digit_5,
    digit_6,
    digit_7,
    digit_8,
    digit_9,
    minus,
    equals,
    left_bracket,
    right_bracket,
    backslash,
    semicolon,
    apostrophe,
    grave,
    comma,
    period,
    slash,
    kp_add,
    kp_subtract,
    kp_multiply,
    kp_divide,
    kp_decimal,
    f1,
    f2,
    f3,
    f4,
    f5,
    f6,
    f7,
    f8,
    f9,
    f10,
    f11,
    f12,
    f13,
    f14,
    f15,
    f16,
    f17,
    f18,
    f19,
    f20,
    f21,
    f22,
    f23,
    f24,
    left_shift,
    right_shift,
    left_ctrl,
    right_ctrl,
    left_alt,
    right_alt,
    left_super,
    right_super,
    // Appended in 0.7.
    kp_0,
    kp_1,
    kp_2,
    kp_3,
    kp_4,
    kp_5,
    kp_6,
    kp_7,
    kp_8,
    kp_9,
    kp_enter,
    kp_equals,
    kp_comma,
    iso_backslash,
    media_play_pause,
    media_stop,
    media_next,
    media_previous,
    volume_up,
    volume_down,
    volume_mute,
    browser_back,
    browser_forward,
    browser_refresh,
    browser_home,
    browser_search,
    unknown,

    /// True for keys that only change modifier state.
    pub fn isModifier(k: Key) bool {
        return switch (k) {
            .left_shift, .right_shift, .left_ctrl, .right_ctrl, .left_alt, .right_alt, .left_super, .right_super, .caps_lock, .num_lock => true,
            else => false,
        };
    }

    /// True for main-block keys that type a character. Only these may stand in
    /// for a keysym that has no `Key`: the position of a Cyrillic letter still
    /// names a shortcut, but virtual keyboards number their keys arbitrarily,
    /// so a typed "é" can sit where Escape or Backspace would be.
    pub fn isPrintable(k: Key) bool {
        return switch (k) {
            .key_a, .key_b, .key_c, .key_d, .key_e, .key_f, .key_g, .key_h, .key_i, .key_j, .key_k, .key_l, .key_m => true,
            .key_n, .key_o, .key_p, .key_q, .key_r, .key_s, .key_t, .key_u, .key_v, .key_w, .key_x, .key_y, .key_z => true,
            .digit_0, .digit_1, .digit_2, .digit_3, .digit_4, .digit_5, .digit_6, .digit_7, .digit_8, .digit_9 => true,
            .minus, .equals, .left_bracket, .right_bracket, .backslash, .iso_backslash => true,
            .semicolon, .apostrophe, .grave, .comma, .period, .slash => true,
            else => false,
        };
    }

    /// Fold keypad keys onto their main-block equivalents (`kp_1` → `digit_1`).
    /// Widgets that do not care where a digit came from match on the result.
    pub fn unified(k: Key) Key {
        return switch (k) {
            .kp_0 => .digit_0,
            .kp_1 => .digit_1,
            .kp_2 => .digit_2,
            .kp_3 => .digit_3,
            .kp_4 => .digit_4,
            .kp_5 => .digit_5,
            .kp_6 => .digit_6,
            .kp_7 => .digit_7,
            .kp_8 => .digit_8,
            .kp_9 => .digit_9,
            .kp_enter => .enter,
            .kp_equals => .equals,
            .kp_comma => .comma,
            .iso_backslash => .backslash,
            else => k,
        };
    }
};

/// Modifier state as one byte. Left and right variants are folded.
pub const Modifiers = packed struct(u8) {
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    super: bool = false,
    caps_lock: bool = false,
    num_lock: bool = false,
    alt_gr: bool = false,
    _pad: u1 = 0,

    pub const none: Modifiers = .{};

    pub fn eql(a: Modifiers, b: Modifiers) bool {
        return @as(u8, @bitCast(a)) == @as(u8, @bitCast(b));
    }

    /// The platform's primary shortcut modifier (Ctrl on Linux and Windows).
    pub fn primary(m: Modifiers) bool {
        return m.ctrl;
    }
};

test "unified folds keypad keys" {
    const std = @import("std");
    try std.testing.expectEqual(Key.digit_3, Key.kp_3.unified());
    try std.testing.expectEqual(Key.enter, Key.kp_enter.unified());
    try std.testing.expectEqual(Key.key_a, Key.key_a.unified());
    try std.testing.expect(Key.left_shift.isModifier());
    try std.testing.expectEqual(@as(usize, 1), @sizeOf(Modifiers));
}
