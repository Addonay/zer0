//! Colours as an app writes them: a role of its theme (`.primary`), a shade of
//! the built-in palette (`.indigo_600`) or a literal (`.hex(0xe66951)`). Roles are
//! looked up when a view is drawn, so
//! one style suits every theme.
const std = @import("std");
const color = @import("../core/root.zig").color;
const Rgba = color.Rgba;
const Theme = @import("theme.zig").Theme;

/// A colour of a style.
///
/// The value says it all, so nothing is looked up for a shade or a literal.
/// From the low end: 32 bits of RGB or role number, 8 of hue, 8 of
/// kind, and 8 of how see-through it is.
pub const ThemeColor = enum(u64) {
    // Roles of the theme (`Theme.colors`).
    background = 0,
    surface = 1,
    border = 2,
    primary = 3,
    secondary = 4,
    text = 5,
    muted = 6,
    success = 7,
    warning = 8,
    danger = 9,

    // The same in every theme.
    transparent = 0x02_00_00_000000 | 0xff << 48,
    white = 0x02_00_00_ffffff,
    black = 0x02_00_00_000000,

    // The palette, as Tailwind names it.
    slate_50 = 0x01_00_00_f8fafc,
    slate_100 = 0x01_00_00_f1f5f9,
    slate_200 = 0x01_00_00_e2e8f0,
    slate_300 = 0x01_00_00_cbd5e1,
    slate_400 = 0x01_00_00_94a3b8,
    slate_500 = 0x01_00_00_64748b,
    slate_600 = 0x01_00_00_475569,
    slate_700 = 0x01_00_00_334155,
    slate_800 = 0x01_00_00_1e293b,
    slate_900 = 0x01_00_00_0f172a,
    slate_950 = 0x01_00_00_020617,

    gray_50 = 0x01_01_00_f9fafb,
    gray_100 = 0x01_01_00_f3f4f6,
    gray_200 = 0x01_01_00_e5e7eb,
    gray_300 = 0x01_01_00_d1d5db,
    gray_400 = 0x01_01_00_9ca3af,
    gray_500 = 0x01_01_00_6b7280,
    gray_600 = 0x01_01_00_4b5563,
    gray_700 = 0x01_01_00_374151,
    gray_800 = 0x01_01_00_1f2937,
    gray_900 = 0x01_01_00_111827,
    gray_950 = 0x01_01_00_030712,

    zinc_50 = 0x01_02_00_fafafa,
    zinc_100 = 0x01_02_00_f4f4f5,
    zinc_200 = 0x01_02_00_e4e4e7,
    zinc_300 = 0x01_02_00_d4d4d8,
    zinc_400 = 0x01_02_00_a1a1aa,
    zinc_500 = 0x01_02_00_71717a,
    zinc_600 = 0x01_02_00_52525b,
    zinc_700 = 0x01_02_00_3f3f46,
    zinc_800 = 0x01_02_00_27272a,
    zinc_900 = 0x01_02_00_18181b,
    zinc_950 = 0x01_02_00_09090b,

    neutral_50 = 0x01_03_00_fafafa,
    neutral_100 = 0x01_03_00_f5f5f5,
    neutral_200 = 0x01_03_00_e5e5e5,
    neutral_300 = 0x01_03_00_d4d4d4,
    neutral_400 = 0x01_03_00_a3a3a3,
    neutral_500 = 0x01_03_00_737373,
    neutral_600 = 0x01_03_00_525252,
    neutral_700 = 0x01_03_00_404040,
    neutral_800 = 0x01_03_00_262626,
    neutral_900 = 0x01_03_00_171717,
    neutral_950 = 0x01_03_00_0a0a0a,

    stone_50 = 0x01_04_00_fafaf9,
    stone_100 = 0x01_04_00_f5f5f4,
    stone_200 = 0x01_04_00_e7e5e4,
    stone_300 = 0x01_04_00_d6d3d1,
    stone_400 = 0x01_04_00_a8a29e,
    stone_500 = 0x01_04_00_78716c,
    stone_600 = 0x01_04_00_57534e,
    stone_700 = 0x01_04_00_44403c,
    stone_800 = 0x01_04_00_292524,
    stone_900 = 0x01_04_00_1c1917,
    stone_950 = 0x01_04_00_0c0a09,

    red_50 = 0x01_05_00_fef2f2,
    red_100 = 0x01_05_00_fee2e2,
    red_200 = 0x01_05_00_fecaca,
    red_300 = 0x01_05_00_fca5a5,
    red_400 = 0x01_05_00_f87171,
    red_500 = 0x01_05_00_ef4444,
    red_600 = 0x01_05_00_dc2626,
    red_700 = 0x01_05_00_b91c1c,
    red_800 = 0x01_05_00_991b1b,
    red_900 = 0x01_05_00_7f1d1d,
    red_950 = 0x01_05_00_450a0a,

    orange_50 = 0x01_06_00_fff7ed,
    orange_100 = 0x01_06_00_ffedd5,
    orange_200 = 0x01_06_00_fed7aa,
    orange_300 = 0x01_06_00_fdba74,
    orange_400 = 0x01_06_00_fb923c,
    orange_500 = 0x01_06_00_f97316,
    orange_600 = 0x01_06_00_ea580c,
    orange_700 = 0x01_06_00_c2410c,
    orange_800 = 0x01_06_00_9a3412,
    orange_900 = 0x01_06_00_7c2d12,
    orange_950 = 0x01_06_00_431407,

    amber_50 = 0x01_07_00_fffbeb,
    amber_100 = 0x01_07_00_fef3c7,
    amber_200 = 0x01_07_00_fde68a,
    amber_300 = 0x01_07_00_fcd34d,
    amber_400 = 0x01_07_00_fbbf24,
    amber_500 = 0x01_07_00_f59e0b,
    amber_600 = 0x01_07_00_d97706,
    amber_700 = 0x01_07_00_b45309,
    amber_800 = 0x01_07_00_92400e,
    amber_900 = 0x01_07_00_78350f,
    amber_950 = 0x01_07_00_451a03,

    yellow_50 = 0x01_08_00_fefce8,
    yellow_100 = 0x01_08_00_fef9c3,
    yellow_200 = 0x01_08_00_fef08a,
    yellow_300 = 0x01_08_00_fde047,
    yellow_400 = 0x01_08_00_facc15,
    yellow_500 = 0x01_08_00_eab308,
    yellow_600 = 0x01_08_00_ca8a04,
    yellow_700 = 0x01_08_00_a16207,
    yellow_800 = 0x01_08_00_854d0e,
    yellow_900 = 0x01_08_00_713f12,
    yellow_950 = 0x01_08_00_422006,

    lime_50 = 0x01_09_00_f7fee7,
    lime_100 = 0x01_09_00_ecfccb,
    lime_200 = 0x01_09_00_d9f99d,
    lime_300 = 0x01_09_00_bef264,
    lime_400 = 0x01_09_00_a3e635,
    lime_500 = 0x01_09_00_84cc16,
    lime_600 = 0x01_09_00_65a30d,
    lime_700 = 0x01_09_00_4d7c0f,
    lime_800 = 0x01_09_00_3f6212,
    lime_900 = 0x01_09_00_365314,
    lime_950 = 0x01_09_00_1a2e05,

    green_50 = 0x01_0a_00_f0fdf4,
    green_100 = 0x01_0a_00_dcfce7,
    green_200 = 0x01_0a_00_bbf7d0,
    green_300 = 0x01_0a_00_86efac,
    green_400 = 0x01_0a_00_4ade80,
    green_500 = 0x01_0a_00_22c55e,
    green_600 = 0x01_0a_00_16a34a,
    green_700 = 0x01_0a_00_15803d,
    green_800 = 0x01_0a_00_166534,
    green_900 = 0x01_0a_00_14532d,
    green_950 = 0x01_0a_00_052e16,

    emerald_50 = 0x01_0b_00_ecfdf5,
    emerald_100 = 0x01_0b_00_d1fae5,
    emerald_200 = 0x01_0b_00_a7f3d0,
    emerald_300 = 0x01_0b_00_6ee7b7,
    emerald_400 = 0x01_0b_00_34d399,
    emerald_500 = 0x01_0b_00_10b981,
    emerald_600 = 0x01_0b_00_059669,
    emerald_700 = 0x01_0b_00_047857,
    emerald_800 = 0x01_0b_00_065f46,
    emerald_900 = 0x01_0b_00_064e3b,
    emerald_950 = 0x01_0b_00_022c22,

    teal_50 = 0x01_0c_00_f0fdfa,
    teal_100 = 0x01_0c_00_ccfbf1,
    teal_200 = 0x01_0c_00_99f6e4,
    teal_300 = 0x01_0c_00_5eead4,
    teal_400 = 0x01_0c_00_2dd4bf,
    teal_500 = 0x01_0c_00_14b8a6,
    teal_600 = 0x01_0c_00_0d9488,
    teal_700 = 0x01_0c_00_0f766e,
    teal_800 = 0x01_0c_00_115e59,
    teal_900 = 0x01_0c_00_134e4a,
    teal_950 = 0x01_0c_00_042f2e,

    cyan_50 = 0x01_0d_00_ecfeff,
    cyan_100 = 0x01_0d_00_cffafe,
    cyan_200 = 0x01_0d_00_a5f3fc,
    cyan_300 = 0x01_0d_00_67e8f9,
    cyan_400 = 0x01_0d_00_22d3ee,
    cyan_500 = 0x01_0d_00_06b6d4,
    cyan_600 = 0x01_0d_00_0891b2,
    cyan_700 = 0x01_0d_00_0e7490,
    cyan_800 = 0x01_0d_00_155e75,
    cyan_900 = 0x01_0d_00_164e63,
    cyan_950 = 0x01_0d_00_083344,

    sky_50 = 0x01_0e_00_f0f9ff,
    sky_100 = 0x01_0e_00_e0f2fe,
    sky_200 = 0x01_0e_00_bae6fd,
    sky_300 = 0x01_0e_00_7dd3fc,
    sky_400 = 0x01_0e_00_38bdf8,
    sky_500 = 0x01_0e_00_0ea5e9,
    sky_600 = 0x01_0e_00_0284c7,
    sky_700 = 0x01_0e_00_0369a1,
    sky_800 = 0x01_0e_00_075985,
    sky_900 = 0x01_0e_00_0c4a6e,
    sky_950 = 0x01_0e_00_082f49,

    blue_50 = 0x01_0f_00_eff6ff,
    blue_100 = 0x01_0f_00_dbeafe,
    blue_200 = 0x01_0f_00_bfdbfe,
    blue_300 = 0x01_0f_00_93c5fd,
    blue_400 = 0x01_0f_00_60a5fa,
    blue_500 = 0x01_0f_00_3b82f6,
    blue_600 = 0x01_0f_00_2563eb,
    blue_700 = 0x01_0f_00_1d4ed8,
    blue_800 = 0x01_0f_00_1e40af,
    blue_900 = 0x01_0f_00_1e3a8a,
    blue_950 = 0x01_0f_00_172554,

    indigo_50 = 0x01_10_00_eef2ff,
    indigo_100 = 0x01_10_00_e0e7ff,
    indigo_200 = 0x01_10_00_c7d2fe,
    indigo_300 = 0x01_10_00_a5b4fc,
    indigo_400 = 0x01_10_00_818cf8,
    indigo_500 = 0x01_10_00_6366f1,
    indigo_600 = 0x01_10_00_4f46e5,
    indigo_700 = 0x01_10_00_4338ca,
    indigo_800 = 0x01_10_00_3730a3,
    indigo_900 = 0x01_10_00_312e81,
    indigo_950 = 0x01_10_00_1e1b4b,

    violet_50 = 0x01_11_00_f5f3ff,
    violet_100 = 0x01_11_00_ede9fe,
    violet_200 = 0x01_11_00_ddd6fe,
    violet_300 = 0x01_11_00_c4b5fd,
    violet_400 = 0x01_11_00_a78bfa,
    violet_500 = 0x01_11_00_8b5cf6,
    violet_600 = 0x01_11_00_7c3aed,
    violet_700 = 0x01_11_00_6d28d9,
    violet_800 = 0x01_11_00_5b21b6,
    violet_900 = 0x01_11_00_4c1d95,
    violet_950 = 0x01_11_00_2e1065,

    purple_50 = 0x01_12_00_faf5ff,
    purple_100 = 0x01_12_00_f3e8ff,
    purple_200 = 0x01_12_00_e9d5ff,
    purple_300 = 0x01_12_00_d8b4fe,
    purple_400 = 0x01_12_00_c084fc,
    purple_500 = 0x01_12_00_a855f7,
    purple_600 = 0x01_12_00_9333ea,
    purple_700 = 0x01_12_00_7e22ce,
    purple_800 = 0x01_12_00_6b21a8,
    purple_900 = 0x01_12_00_581c87,
    purple_950 = 0x01_12_00_3b0764,

    fuchsia_50 = 0x01_13_00_fdf4ff,
    fuchsia_100 = 0x01_13_00_fae8ff,
    fuchsia_200 = 0x01_13_00_f5d0fe,
    fuchsia_300 = 0x01_13_00_f0abfc,
    fuchsia_400 = 0x01_13_00_e879f9,
    fuchsia_500 = 0x01_13_00_d946ef,
    fuchsia_600 = 0x01_13_00_c026d3,
    fuchsia_700 = 0x01_13_00_a21caf,
    fuchsia_800 = 0x01_13_00_86198f,
    fuchsia_900 = 0x01_13_00_701a75,
    fuchsia_950 = 0x01_13_00_4a044e,

    pink_50 = 0x01_14_00_fdf2f8,
    pink_100 = 0x01_14_00_fce7f3,
    pink_200 = 0x01_14_00_fbcfe8,
    pink_300 = 0x01_14_00_f9a8d4,
    pink_400 = 0x01_14_00_f472b6,
    pink_500 = 0x01_14_00_ec4899,
    pink_600 = 0x01_14_00_db2777,
    pink_700 = 0x01_14_00_be185d,
    pink_800 = 0x01_14_00_9d174d,
    pink_900 = 0x01_14_00_831843,
    pink_950 = 0x01_14_00_500724,

    rose_50 = 0x01_15_00_fff1f2,
    rose_100 = 0x01_15_00_ffe4e6,
    rose_200 = 0x01_15_00_fecdd3,
    rose_300 = 0x01_15_00_fda4af,
    rose_400 = 0x01_15_00_fb7185,
    rose_500 = 0x01_15_00_f43f5e,
    rose_600 = 0x01_15_00_e11d48,
    rose_700 = 0x01_15_00_be123c,
    rose_800 = 0x01_15_00_9f1239,
    rose_900 = 0x01_15_00_881337,
    rose_950 = 0x01_15_00_4c0519,

    _,

    const Kind = enum(u8) { role, shade, literal, _ };

    /// A literal colour, `0xrrggbb`.
    pub fn hex(rgb: u24) ThemeColor {
        return make(.literal, rgb, 0);
    }

    /// A colour by its place on the wheel, how strong and how bright it is,
    /// each from 0 to 1. Red is at 0, green at a third, blue at two thirds.
    pub fn hsv(hue: f32, saturation: f32, value: f32) ThemeColor {
        const c = color.fromHsv(.{ .h = hue, .s = saturation, .v = value }, 1);
        return .of(c);
    }

    /// One that was worked out, such as by a `UI.colorPicker`.
    pub fn of(c: Rgba) ThemeColor {
        const rgb = @as(u24, byte(c.r)) << 16 | @as(u24, byte(c.g)) << 8 | byte(c.b);
        return hex(rgb).alpha(c.a);
    }

    fn byte(share: f32) u8 {
        return @intFromFloat(@round(std.math.clamp(share, 0, 1) * 255));
    }

    /// Black or white, whichever is easier to read on this colour.
    pub fn readable(self: ThemeColor, theme: *const Theme) ThemeColor {
        const c = self.resolve(theme);
        const light = 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b);
        // White while it has a contrast of 3, which large and bold text needs:
        // people expect it on saturated colours.
        return if (1.05 / (light + 0.05) >= 3) .white else .hex(0x18181b);
    }

    fn linear(c: f32) f32 {
        return if (c <= 0.04045) c / 12.92 else std.math.pow(f32, (c + 0.055) / 1.055, 2.4);
    }

    /// The same colour, this much of it: 0 is clear, 1 is solid.
    pub fn alpha(self: ThemeColor, amount: f32) ThemeColor {
        const share = std.math.clamp(amount, 0, 1);
        const clear: u64 = @intFromFloat(@round((1 - share) * 255));
        const bits = @backingInt(self) & 0xffff_ffff_ffff;
        return @fromBackingInt(bits | clear << 48);
    }

    fn make(kind: Kind, payload: u32, clear: u8) ThemeColor {
        const bits = @as(u64, @backingInt(kind)) << 40;
        return @fromBackingInt(@as(u64, clear) << 48 | bits | payload);
    }

    fn payloadOf(self: ThemeColor) u32 {
        return @truncate(@backingInt(self));
    }

    fn kindOf(self: ThemeColor) Kind {
        return @fromBackingInt(@as(u8, @truncate(@backingInt(self) >> 40)));
    }

    fn opacityOf(self: ThemeColor) f32 {
        const clear: u8 = @truncate(@backingInt(self) >> 48);
        return @as(f32, @floatFromInt(255 - clear)) / 255;
    }

    /// The colour itself, in a theme.
    pub fn resolve(self: ThemeColor, theme: *const Theme) Rgba {
        const opacity = self.opacityOf();
        const payload = self.payloadOf();
        const rgb: u24 = switch (self.kindOf()) {
            .role => theme.colors.get(@fromBackingInt(@as(u64, payload))),
            .shade, .literal => @truncate(payload),
            _ => missing,
        };
        return Rgba.rgbHex(rgb, opacity);
    }

    /// Stands out, so that a value made by hand is noticed.
    const missing: u24 = 0xff00ff;
};

test "shades and literals carry their own colour" {
    const none = @import("theme.zig").Theme;
    const shade = ThemeColor.indigo_600.resolve(&none{});
    try std.testing.expect(shade.eql(.hex(0x4f46e5)));
    try std.testing.expect(ThemeColor.hex(0x123456).resolve(&none{}).eql(.hex(0x123456)));
    try std.testing.expectEqual(0, ThemeColor.transparent.resolve(&none{}).a);
    const half = ThemeColor.white.alpha(0.5).resolve(&none{});
    try std.testing.expectApproxEqAbs(0.5, half.a, 0.01);
    try std.testing.expectEqual(ThemeColor.white, ThemeColor.white.alpha(0.2).alpha(1));
}
