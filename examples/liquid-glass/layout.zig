//! Shared CPU + GPU layout and uniform ABI for the Liquid Glass showcase.
//! Imported directly by both `main.zig` (host CPU hit-testing & typography)
//! and `scene.zig` (Vulkan SPIR-V liquid-glass fragment shader) so glass cards,
//! buttons, bars, and text stay in exact pixel alignment at every window size.

pub const Box = struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    r: f32 = 0.0,

    pub inline fn cx(self: Box) f32 {
        return self.x + self.w * 0.5;
    }
    pub inline fn cy(self: Box) f32 {
        return self.y + self.h * 0.5;
    }
    pub inline fn right(self: Box) f32 {
        return self.x + self.w;
    }
    pub inline fn bottom(self: Box) f32 {
        return self.y + self.h;
    }
    pub inline fn contains(self: Box, px: f32, py: f32) bool {
        return px >= self.x and px < self.x + self.w and py >= self.y and py < self.y + self.h;
    }
};

const builtin = @import("builtin");

pub const Vec4Lane = if (builtin.cpu.arch == .spirv32 or builtin.cpu.arch == .spirv64) @Vector(4, f32) else [4]f32;

pub const Frame = extern struct {
    /// viewport width_px, height_px, ui_scale (physical px per design unit), pulse
    viewport: Vec4Lane,
    /// origin_x_px, origin_y_px, parallax_x, parallax_y
    origin: Vec4Lane,
    /// pointer_x_design, pointer_y_design, frost (0..1), clarity_pulse (0..1)
    pointer: Vec4Lane,
    /// active_preset (0..4), hover_key (-1..14), press_key (-1..14), hover_preset (-1..4)
    calc: Vec4Lane,
    /// active_range (0..4), active_month (0..5), active_value_norm (0..1), hover_month (-1..5)
    chart: Vec4Lane,
    /// selected_day_a (1..30), selected_day_b (1..30), hover_day (-1..30), hover_nav (-1..1)
    cal: Vec4Lane,
    /// active_range (0..4), active_bar (0..5), hover_bar (-1..5), usd_hover (0..1)
    stat: Vec4Lane,
    /// slide_progress (0..1), knob_hover (0..1), knob_press (0..1), ripple (0..1)
    slider: Vec4Lane,
    /// Jan..Apr income capsule heights (0..1)
    bar_income_0: Vec4Lane,
    /// May, Jun income capsule heights, unused, unused
    bar_income_1: Vec4Lane,
    /// Jan..Apr spending capsule heights (0..1)
    bar_spend_0: Vec4Lane,
    /// May, Jun spending capsule heights, unused, unused
    bar_spend_1: Vec4Lane,
    /// Jan..Apr chart curve normalized heights (0..1)
    chart_pts_0: Vec4Lane,
    /// May, Jun chart curve normalized heights, unused, unused
    chart_pts_1: Vec4Lane,
};

// Reference design canvas matching a clean 4:3 studio composition.
pub const design_w: f32 = 1040.0;
pub const design_h: f32 = 760.0;

pub const ViewportTransform = struct {
    scale: f32,
    ox: f32,
    oy: f32,
};

pub inline fn computeTransform(width: f32, height: f32) ViewportTransform {
    const sx = width / design_w;
    const sy = height / design_h;
    const s = @min(sx, sy);
    return .{
        .scale = @max(s, 0.1),
        .ox = (width - design_w * s) * 0.5,
        .oy = (height - design_h * s) * 0.5,
    };
}

// ---- Primary 5 cards --------------------------------------------------------

/// Left: Smoked liquid-glass transfer keypad card.
pub const calc_card = Box{ .x = 98.0, .y = 178.0, .w = 272.0, .h = 368.0, .r = 28.0 };

/// Center-top: Luminous acid-yellow line chart card.
pub const chart_card = Box{ .x = 386.0, .y = 122.0, .w = 266.0, .h = 244.0, .r = 28.0 };

/// Center-bottom: Translucent frosted liquid-glass calendar card.
pub const cal_card = Box{ .x = 386.0, .y = 380.0, .w = 266.0, .h = 284.0, .r = 28.0 };

/// Right-top: Smoked liquid-glass Statistic Overview card.
pub const stat_card = Box{ .x = 668.0, .y = 178.0, .w = 274.0, .h = 298.0, .r = 28.0 };

/// Right-bottom: Smoked liquid-glass Get Started slide pill.
pub const slider_card = Box{ .x = 668.0, .y = 490.0, .w = 274.0, .h = 64.0, .r = 32.0 };

// ---- Calculator sub-elements ------------------------------------------------

pub const usd_pill = Box{ .x = calc_card.x + 198.0, .y = calc_card.y + 32.0, .w = 52.0, .h = 22.0, .r = 11.0 };

pub fn calcPresetBox(idx: u32) Box {
    const w: f32 = 44.0;
    const gap: f32 = 6.0;
    const start_x = calc_card.x + 14.0;
    return .{
        .x = start_x + @as(f32, @floatFromInt(idx)) * (w + gap),
        .y = calc_card.y + 76.0,
        .w = w,
        .h = 24.0,
        .r = 12.0,
    };
}

/// Keypad indices 0..14:
///   0..2:  1, 2, 3       3: Backspace (cream)
///   4..6:  4, 5, 6       7: C (cream)
///   8..10: 7, 8, 9      11: Confirm check (tall yellow pill, spans rows 2-3)
///  12..14: $, 0, .
pub fn calcKeyBox(idx: u32) Box {
    const size: f32 = 54.0;
    const gx: f32 = 8.0;
    const gy: f32 = 8.0;
    const x0 = calc_card.x + 16.0;
    const y0 = calc_card.y + 114.0;
    if (idx == 11) {
        return .{
            .x = x0 + 3.0 * (size + gx),
            .y = y0 + 2.0 * (size + gy),
            .w = size,
            .h = size * 2.0 + gy,
            .r = size * 0.5,
        };
    }
    const row: u32 = if (idx < 12) idx / 4 else 3;
    const col: u32 = if (idx < 12) idx % 4 else idx - 12;
    return .{
        .x = x0 + @as(f32, @floatFromInt(col)) * (size + gx),
        .y = y0 + @as(f32, @floatFromInt(row)) * (size + gy),
        .w = size,
        .h = size,
        .r = size * 0.5,
    };
}

// ---- Yellow Chart sub-elements ----------------------------------------------

pub fn chartRangeBox(idx: u32) Box {
    const w: f32 = 28.0;
    const gap: f32 = 2.0;
    return .{
        .x = chart_card.x + 12.0 + @as(f32, @floatFromInt(idx)) * (w + gap),
        .y = chart_card.y + 16.0,
        .w = w,
        .h = 22.0,
        .r = 11.0,
    };
}

pub const chart_date_pill = Box{ .x = chart_card.x + 166.0, .y = chart_card.y + 14.0, .w = 88.0, .h = 26.0, .r = 13.0 };

pub fn chartMonthX(idx: u32) f32 {
    const x0 = chart_card.x + 56.0;
    const span = 186.0;
    return x0 + @as(f32, @floatFromInt(idx)) * (span / 5.0);
}

pub fn chartValueY(norm: f32) f32 {
    const y_top = chart_card.y + 84.0;
    const y_bot = chart_card.y + 196.0;
    return y_bot - norm * (y_bot - y_top);
}

pub fn chartTooltipBox(active_month: f32, active_val: f32) Box {
    const mx = chart_card.x + 56.0 + active_month * (186.0 / 5.0);
    const my = chartValueY(active_val);
    const w: f32 = 64.0;
    const h: f32 = 28.0;
    const min_x = chart_card.x + 42.0;
    const max_x = chart_card.right() - w - 12.0;
    const tx = @min(@max(mx - w * 0.5, min_x), max_x);
    const ty = @max(chart_card.y + 52.0, my - 56.0);
    return .{ .x = tx, .y = ty, .w = w, .h = h, .r = 11.0 };
}

// ---- Calendar sub-elements --------------------------------------------------

pub const cal_prev_box = Box{ .x = cal_card.x + 190.0, .y = cal_card.y + 20.0, .w = 24.0, .h = 24.0, .r = 12.0 };
pub const cal_next_box = Box{ .x = cal_card.x + 226.0, .y = cal_card.y + 20.0, .w = 24.0, .h = 24.0, .r = 12.0 };

/// Calendar day cells: `1` starts on column 1 (Tue) so `16` and `18` sit centered on row 3.
pub const cal_start_col: u32 = 1;
pub const cal_days_count: u32 = 30;

pub fn calDayBox(day_1based: u32) Box {
    const slot = (day_1based - 1) + cal_start_col;
    const col = slot % 7;
    const row = slot / 7;
    const cell: f32 = 32.0;
    const gx: f32 = 3.0;
    const gy: f32 = 3.0;
    const x0 = cal_card.x + 12.0;
    const y0 = cal_card.y + 92.0;
    return .{
        .x = x0 + @as(f32, @floatFromInt(col)) * (cell + gx),
        .y = y0 + @as(f32, @floatFromInt(row)) * (cell + gy),
        .w = cell,
        .h = cell,
        .r = cell * 0.5,
    };
}

// ---- Statistic Overview sub-elements ----------------------------------------

pub fn statRangeBox(idx: u32) Box {
    const w: f32 = 28.0;
    const gap: f32 = 2.0;
    return .{
        .x = stat_card.x + 14.0 + @as(f32, @floatFromInt(idx)) * (w + gap),
        .y = stat_card.y + 72.0,
        .w = w,
        .h = 22.0,
        .r = 11.0,
    };
}

pub const stat_bar_w: f32 = 36.0;
pub const stat_bar_gap: f32 = 6.0;
pub const stat_bar_top: f32 = stat_card.y + 114.0;
pub const stat_bar_bot: f32 = stat_card.y + 234.0;

pub fn statBarColumnBox(idx: u32) Box {
    const x0 = stat_card.x + 14.0;
    return .{
        .x = x0 + @as(f32, @floatFromInt(idx)) * (stat_bar_w + stat_bar_gap),
        .y = stat_bar_top,
        .w = stat_bar_w,
        .h = stat_bar_bot - stat_bar_top,
        .r = stat_bar_w * 0.5,
    };
}

pub fn statTooltipBox(active_bar: u32) Box {
    const col = statBarColumnBox(active_bar);
    const w: f32 = 58.0;
    const h: f32 = 22.0;
    const x = @min(@max(col.cx() - w * 0.5, stat_card.x + 12.0), stat_card.right() - w - 12.0);
    return .{ .x = x, .y = stat_bar_top - 10.0, .w = w, .h = h, .r = 11.0 };
}

pub const stat_legend_pill = Box{ .x = stat_card.x + 76.0, .y = stat_card.y + 266.0, .w = 122.0, .h = 24.0, .r = 12.0 };

// ---- Get Started Slider knob ------------------------------------------------

pub fn sliderKnobBox(progress: f32) Box {
    const size: f32 = 48.0;
    const pad: f32 = 8.0;
    const travel = slider_card.w - size - pad * 2.0;
    return .{
        .x = slider_card.x + pad + travel * progress,
        .y = slider_card.y + pad,
        .w = size,
        .h = size,
        .r = size * 0.5,
    };
}
