//! Key translation shared by the Wayland and X11 backends. Physical keys come
//! from Linux evdev codes (X11 keycodes are evdev + 8). Logical keys come from
//! keysyms, falling back to the physical key for layouts whose letters are
//! not Latin, so Ctrl+C still means copy on a Cyrillic layout.
const std = @import("std");
const Key = @import("../../core/keys.zig").Key;

/// Evdev code (`KEY_*` in linux/input-event-codes.h) to physical key.
pub fn fromEvdev(code: u32) Key {
    return if (code < evdev_table.len) evdev_table[code] else switch (code) {
        158 => .browser_back,
        159 => .browser_forward,
        163 => .media_next,
        164 => .media_play_pause,
        165 => .media_previous,
        166 => .media_stop,
        172 => .browser_home,
        173 => .browser_refresh,
        183...194 => @fromBackingInt(@intCast(@backingInt(Key.f13) + (code - 183))),
        217 => .browser_search,
        else => .unknown,
    };
}

const evdev_table = blk: {
    var t: [128]Key = @splat(.unknown);
    t[1] = .escape;
    const digits = [_]Key{ .digit_1, .digit_2, .digit_3, .digit_4, .digit_5, .digit_6, .digit_7, .digit_8, .digit_9, .digit_0 };
    for (digits, 2..) |k, i| t[i] = k;
    t[12] = .minus;
    t[13] = .equals;
    t[14] = .backspace;
    t[15] = .tab;
    const row1 = [_]Key{ .key_q, .key_w, .key_e, .key_r, .key_t, .key_y, .key_u, .key_i, .key_o, .key_p, .left_bracket, .right_bracket, .enter, .left_ctrl };
    for (row1, 16..) |k, i| t[i] = k;
    const row2 = [_]Key{ .key_a, .key_s, .key_d, .key_f, .key_g, .key_h, .key_j, .key_k, .key_l, .semicolon, .apostrophe, .grave, .left_shift, .backslash };
    for (row2, 30..) |k, i| t[i] = k;
    const row3 = [_]Key{ .key_z, .key_x, .key_c, .key_v, .key_b, .key_n, .key_m, .comma, .period, .slash, .right_shift, .kp_multiply, .left_alt, .space, .caps_lock };
    for (row3, 44..) |k, i| t[i] = k;
    for (0..10) |i| t[59 + i] = @fromBackingInt(@intCast(@backingInt(Key.f1) + i));
    t[69] = .num_lock;
    t[70] = .scroll_lock;
    const kp = [_]Key{ .kp_7, .kp_8, .kp_9, .kp_subtract, .kp_4, .kp_5, .kp_6, .kp_add, .kp_1, .kp_2, .kp_3, .kp_0, .kp_decimal };
    for (kp, 71..) |k, i| t[i] = k;
    t[86] = .iso_backslash;
    t[87] = .f11;
    t[88] = .f12;
    t[96] = .kp_enter;
    t[97] = .right_ctrl;
    t[98] = .kp_divide;
    t[99] = .print_screen;
    t[100] = .right_alt;
    t[102] = .home;
    t[103] = .arrow_up;
    t[104] = .page_up;
    t[105] = .arrow_left;
    t[106] = .arrow_right;
    t[107] = .end;
    t[108] = .arrow_down;
    t[109] = .page_down;
    t[110] = .insert;
    t[111] = .delete;
    t[113] = .volume_mute;
    t[114] = .volume_down;
    t[115] = .volume_up;
    t[117] = .kp_equals;
    t[119] = .pause;
    t[121] = .kp_comma;
    t[125] = .left_super;
    t[126] = .right_super;
    t[127] = .menu;
    break :blk t;
};

/// Keysym to logical key, or null when the keysym has no `Key`.
pub fn fromKeysym(sym: u32) ?Key {
    switch (sym) {
        'a'...'z' => return @fromBackingInt(@intCast(@backingInt(Key.key_a) + (sym - 'a'))),
        'A'...'Z' => return @fromBackingInt(@intCast(@backingInt(Key.key_a) + (sym - 'A'))),
        '0'...'9' => return @fromBackingInt(@intCast(@backingInt(Key.digit_0) + (sym - '0'))),
        ' ' => return .space,
        '\'' => return .apostrophe,
        ',' => return .comma,
        '-' => return .minus,
        '.' => return .period,
        '/' => return .slash,
        ';' => return .semicolon,
        '=' => return .equals,
        '[' => return .left_bracket,
        '\\' => return .backslash,
        ']' => return .right_bracket,
        '`' => return .grave,
        0xff08 => return .backspace,
        0xff09, 0xfe20 => return .tab,
        0xff0d => return .enter,
        0xff13 => return .pause,
        0xff14 => return .scroll_lock,
        0xff15, 0xff61 => return .print_screen,
        0xff1b => return .escape,
        0xffff => return .delete,
        0xff50 => return .home,
        0xff51 => return .arrow_left,
        0xff52 => return .arrow_up,
        0xff53 => return .arrow_right,
        0xff54 => return .arrow_down,
        0xff55 => return .page_up,
        0xff56 => return .page_down,
        0xff57 => return .end,
        0xff63 => return .insert,
        0xff67 => return .menu,
        0xff7f => return .num_lock,
        0xff8d => return .kp_enter,
        0xff95 => return .kp_7,
        0xff96 => return .kp_4,
        0xff97 => return .kp_8,
        0xff98 => return .kp_6,
        0xff99 => return .kp_2,
        0xff9a => return .kp_9,
        0xff9b => return .kp_3,
        0xff9c => return .kp_1,
        0xff9d => return .kp_5,
        0xff9e => return .kp_0,
        0xff9f => return .kp_decimal,
        0xffaa => return .kp_multiply,
        0xffab => return .kp_add,
        0xffac => return .kp_comma,
        0xffad => return .kp_subtract,
        0xffae => return .kp_decimal,
        0xffaf => return .kp_divide,
        0xffb0...0xffb9 => return @fromBackingInt(@intCast(@backingInt(Key.kp_0) + (sym - 0xffb0))),
        0xffbd => return .kp_equals,
        0xffbe...0xffd5 => return @fromBackingInt(@intCast(@backingInt(Key.f1) + (sym - 0xffbe))),
        0xffe1 => return .left_shift,
        0xffe2 => return .right_shift,
        0xffe3 => return .left_ctrl,
        0xffe4 => return .right_ctrl,
        0xffe5 => return .caps_lock,
        0xffe7, 0xffe9 => return .left_alt,
        0xffe8, 0xffea, 0xfe03 => return .right_alt,
        0xffeb => return .left_super,
        0xffec => return .right_super,
        0x1008ff11 => return .volume_down,
        0x1008ff12 => return .volume_mute,
        0x1008ff13 => return .volume_up,
        0x1008ff14 => return .media_play_pause,
        0x1008ff15 => return .media_stop,
        0x1008ff16 => return .media_previous,
        0x1008ff17 => return .media_next,
        0x1008ff18 => return .browser_home,
        0x1008ff1b => return .browser_search,
        0x1008ff26 => return .browser_back,
        0x1008ff27 => return .browser_forward,
        0x1008ff29 => return .browser_refresh,
        else => return null,
    }
}

/// The logical key for a keysym. A keysym without a `Key` falls back to the
/// physical key when that types a character, and a key without a keysym (no
/// keymap) always does.
pub fn logical(sym: u32, physical: Key) Key {
    if (fromKeysym(sym)) |k| return k;
    return if (sym == 0 or physical.isPrintable()) physical else .unknown;
}

/// Keysym to Unicode for the Latin-1 and direct-Unicode ranges, used when an
/// input method is absent. Returns null for function keys.
pub fn keysymToCodepoint(sym: u32) ?u21 {
    if ((sym >= 0x20 and sym <= 0x7e) or (sym >= 0xa0 and sym <= 0xff)) return @intCast(sym);
    if (sym & 0xff000000 == 0x01000000) {
        const cp = sym & 0x00ffffff;
        if (cp <= 0x10ffff) return @intCast(cp);
    }
    return null;
}

test "evdev and keysym tables agree on common keys" {
    try std.testing.expectEqual(Key.key_a, fromEvdev(30));
    try std.testing.expectEqual(Key.key_q, fromEvdev(16));
    try std.testing.expectEqual(Key.key_z, fromEvdev(44));
    try std.testing.expectEqual(Key.digit_1, fromEvdev(2));
    try std.testing.expectEqual(Key.digit_0, fromEvdev(11));
    try std.testing.expectEqual(Key.f10, fromEvdev(68));
    try std.testing.expectEqual(Key.f13, fromEvdev(183));
    try std.testing.expectEqual(Key.kp_0, fromEvdev(82));
    try std.testing.expectEqual(Key.right_super, fromEvdev(126));
    try std.testing.expectEqual(Key.key_c, fromKeysym('C').?);
    try std.testing.expectEqual(Key.f24, fromKeysym(0xffd5).?);
    try std.testing.expectEqual(Key.kp_9, fromKeysym(0xffb9).?);
    // Cyrillic "es" falls back to the physical key.
    try std.testing.expectEqual(Key.key_c, logical(0x6d3, .key_c));
    // A virtual keyboard may put "é" on evdev code 1 (Escape) or 14 (Backspace).
    try std.testing.expectEqual(Key.unknown, logical(0xe9, fromEvdev(1)));
    try std.testing.expectEqual(Key.unknown, logical(0xe9, fromEvdev(14)));
    try std.testing.expectEqual(Key.escape, logical(0, .escape));
    try std.testing.expectEqual(@as(?u21, 'é'), keysymToCodepoint(0xe9));
    try std.testing.expectEqual(@as(?u21, 0x20ac), keysymToCodepoint(0x10020ac));
    try std.testing.expectEqual(@as(?u21, null), keysymToCodepoint(0xff0d));
}
