//! Realistic Liquid Glass UI showcase in pure Zig.
//! Pass 1: Pure-Zig SPIR-V fullscreen shader renders the studio-lit sculptural
//!         monochrome folded-ribbon backdrop and physically-inspired Liquid Glass
//!         cards, buttons, capsules, dispersion bevels, frosted blur, and rims.
//! Pass 2: `zer0.renderer.GpuRenderer` + `TextEngine` composites crisp multi-weight
//!         typography, smooth spline chart geometry, and geometric icons on top.
const builtin = @import("builtin");
const is_shader = builtin.target.cpu.arch == .spirv32;
const std = @import("std");
const z = if (is_shader) struct {} else @import("zer0");
const gpu = if (is_shader) struct {} else @import("gpu");
const wio = if (is_shader) struct {} else @import("wio");
/// 0 = host, 1 = glass fragment stage, 2 = backdrop fragment stage.
const shader_stage: u8 = if (is_shader) @import("shader_stage").stage else 0;

const vk = gpu.vulkan;
const scene = z.scene;
const Snapshot = scene.snapshot.SceneSnapshot;
const Color = scene.color_space.LinearPremul;
const Rect = scene.geometry.Rect;
const Mat4 = scene.geometry.Mat4;
const owner = scene.ids.MountId.init(1, 1);

const backdrop_tex_id: u32 = 0x474C_0001;
const backdrop_spv align(4) = @embedFile("backdrop.spv").*;
const frag_spv align(4) = @embedFile("scene.spv").*;

fn rgba(hex: u32, alpha: f32) Color {
    const r = @as(f32, @floatFromInt((hex >> 16) & 0xff)) / 255.0;
    const g = @as(f32, @floatFromInt((hex >> 8) & 0xff)) / 255.0;
    const b = @as(f32, @floatFromInt(hex & 0xff)) / 255.0;
    return .{ .r = r * alpha, .g = g * alpha, .b = b * alpha, .a = alpha };
}

fn rgb(hex: u32) Color {
    return rgba(hex, 1.0);
}

const CompositeTextures = struct {
    glass_view: gpu.View,
    glass_sampler: gpu.Sampler,
    text_resolver: z.renderer.gpu_renderer.TextureResolver,

    fn resolve(ctx: ?*anyopaque, tex_id: u32) ?z.renderer.gpu_renderer.TextureBinding {
        const self: *const CompositeTextures = @ptrCast(@alignCast(ctx.?));
        if (tex_id == backdrop_tex_id) {
            return .{ .view = self.glass_view, .sampler = self.glass_sampler };
        }
        return self.text_resolver.resolve_fn(self.text_resolver.ctx, tex_id);
    }

    fn resolver(self: *CompositeTextures) z.renderer.gpu_renderer.TextureResolver {
        return .{ .ctx = self, .resolve_fn = resolve };
    }
};

const FontSet = struct {
    regular: []const u8 = "Sans",
    medium: []const u8 = "Sans",
    semibold: []const u8 = "Sans",
    light: []const u8 = "Sans",
};

fn loadFirst(te: *z.renderer.TextEngine, io: std.Io, family: []const u8, paths: []const []const u8) bool {
    for (paths) |p| {
        _ = te.loadFontFile(io, p, family, false) catch continue;
        return true;
    }
    return false;
}

fn loadFonts(te: *z.renderer.TextEngine, io: std.Io) !FontSet {
    var set: FontSet = .{};
    if (!loadFirst(te, io, "Sans", &.{
        "/usr/share/fonts/google-noto/NotoSans-Regular.ttf",
        "/usr/share/fonts/adwaita-sans-fonts/AdwaitaSans-Regular.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    })) return error.NoDemoFont;
    if (loadFirst(te, io, "SansMed", &.{
        "/usr/share/fonts/google-noto/NotoSans-Medium.ttf",
        "/usr/share/fonts/adwaita-sans-fonts/AdwaitaSans-Regular.ttf",
    })) set.medium = "SansMed";
    if (loadFirst(te, io, "SansSemi", &.{
        "/usr/share/fonts/google-noto/NotoSans-SemiBold.ttf",
        "/usr/share/fonts/google-noto/NotoSans-Bold.ttf",
        "/usr/share/fonts/abattis-cantarell-fonts/Cantarell-Bold.otf",
    })) set.semibold = "SansSemi";
    if (loadFirst(te, io, "SansLight", &.{
        "/usr/share/fonts/google-noto/NotoSans-Light.ttf",
        "/usr/share/fonts/abattis-cantarell-fonts/Cantarell-Light.otf",
    })) set.light = "SansLight";
    return set;
}

// ---- Data presets for interactive widgets -----------------------------------

const currencies = [_][]const u8{ "USD", "EUR", "GBP" };
const currency_symbols = [_][]const u8{ "$", "€", "£" };
const preset_labels = [_][]const u8{ "$10", "$50", "$100", "$500", "$1000" };
const preset_amounts = [_]u64{ 10_000, 50_000, 56_000, 120_000, 250_000 };
const range_labels = [_][]const u8{ "1D", "1W", "4M", "8M", "All" };
const months_short = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun" };
const weekdays = [_][]const u8{ "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" };
const cal_months = [_][]const u8{ "August", "September", "October", "November" };

const chart_curves = [_][6]f32{
    .{ 0.42, 0.58, 0.36, 0.60, 0.52, 0.74 }, // 1D
    .{ 0.56, 0.44, 0.40, 0.60, 0.68, 0.80 }, // 1W (graceful wave matching reference!)
    .{ 0.34, 0.52, 0.66, 0.58, 0.78, 0.66 }, // 4M
    .{ 0.48, 0.36, 0.55, 0.72, 0.60, 0.84 }, // 8M
    .{ 0.28, 0.44, 0.52, 0.68, 0.76, 0.86 }, // All
};

const stat_income_sets = [_][6]f32{
    .{ 0.44, 0.52, 0.38, 0.88, 0.62, 0.46 }, // 1D
    .{ 0.48, 0.54, 0.36, 0.94, 0.70, 0.48 }, // 1W (matches reference!)
    .{ 0.60, 0.42, 0.50, 0.86, 0.56, 0.64 }, // 4M
    .{ 0.52, 0.64, 0.46, 0.90, 0.58, 0.52 }, // 8M
    .{ 0.66, 0.58, 0.48, 0.92, 0.74, 0.62 }, // All
};

const stat_spend_sets = [_][6]f32{
    .{ 0.50, 0.44, 0.58, 0.40, 0.36, 0.46 },
    .{ 0.52, 0.46, 0.60, 0.42, 0.32, 0.48 },
    .{ 0.42, 0.54, 0.48, 0.46, 0.44, 0.38 },
    .{ 0.46, 0.38, 0.54, 0.40, 0.42, 0.48 },
    .{ 0.36, 0.44, 0.52, 0.38, 0.30, 0.40 },
};

const stat_bar_deltas = [_][]const u8{ "+5%", "-5%", "-5%", "+8%", "+5%", "+5%" };
const stat_bar_values = [_][]const u8{ "$74.20", "$86.50", "$62.10", "$108.00", "$94.40", "$79.80" };

const State = struct {
    width: f32 = L.design_w,
    height: f32 = L.design_h,
    mx: f32 = -1000.0,
    my: f32 = -1000.0,
    pointer_in: bool = false,
    close: bool = false,

    // Smooth springs for optical feel & interactive animations.
    px: z.surface.Spring = .{},
    py: z.surface.Spring = .{},
    frost: z.surface.Spring = .{ .value = 0.22, .target = 0.22 },
    pulse: z.surface.Spring = .{},
    slide: z.surface.Spring = .{},
    chart_month_s: z.surface.Spring = .{ .value = 3.0, .target = 3.0 },
    chart_pts: [6]z.surface.Spring = initSprings(chart_curves[1]),
    bar_inc: [6]z.surface.Spring = initSprings(stat_income_sets[1]),
    bar_sp: [6]z.surface.Spring = initSprings(stat_spend_sets[1]),

    // Calculator state
    amount: u64 = 56_000,
    currency: usize = 0,
    active_preset: usize = 2, // $100
    hover_key: i32 = -1,
    press_key: i32 = -1,
    hover_preset: i32 = -1,
    usd_hover: bool = false,
    confirmed_flash: z.surface.Spring = .{},

    // Chart state
    chart_range: usize = 1, // 1W
    chart_month: usize = 3, // Apr
    hover_chart_month: i32 = -1,

    // Calendar state
    cal_month_idx: usize = 1, // September
    cal_day_a: u32 = 16,
    cal_day_b: u32 = 18,
    hover_cal_day: i32 = -1,
    cal_next_slot_b: bool = false,

    // Statistic Overview state
    stat_range: usize = 1, // 1W
    stat_active_bar: usize = 3, // Apr
    hover_stat_bar: i32 = -1,

    // Get Started slider state
    dragging_slider: bool = false,
    slider_drag_ox: f32 = 0.0,
    knob_hover: bool = false,
    slider_done: bool = false,

    fn initSprings(vals: [6]f32) [6]z.surface.Spring {
        var out: [6]z.surface.Spring = undefined;
        for (vals, 0..) |v, i| out[i] = .{ .value = v, .target = v };
        return out;
    }

    fn designPoint(self: *const State) [2]f32 {
        const tf = L.computeTransform(self.width, self.height);
        return .{ (self.mx - tf.ox) / tf.scale, (self.my - tf.oy) / tf.scale };
    }

    fn updateHover(self: *State) void {
        self.hover_key = -1;
        self.hover_preset = -1;
        self.usd_hover = false;
        self.hover_chart_month = -1;
        self.hover_cal_day = -1;
        self.hover_stat_bar = -1;
        self.knob_hover = false;

        if (!self.pointer_in) {
            self.px.target = 0;
            self.py.target = 0;
            return;
        }

        const dp = self.designPoint();
        const x = dp[0];
        const y = dp[1];

        self.px.target = std.math.clamp((x / L.design_w) * 2.0 - 1.0, -1.0, 1.0);
        self.py.target = std.math.clamp((y / L.design_h) * 2.0 - 1.0, -1.0, 1.0);

        if (L.usd_pill.contains(x, y)) self.usd_hover = true;
        for (0..5) |i| {
            if (L.calcPresetBox(@intCast(i)).contains(x, y)) self.hover_preset = @intCast(i);
        }
        for (0..15) |i| {
            if (L.calcKeyBox(@intCast(i)).contains(x, y)) self.hover_key = @intCast(i);
        }
        if (L.chart_card.contains(x, y) and y > L.chart_card.y + 46.0) {
            var best: usize = 0;
            var best_d: f32 = 1e9;
            for (0..6) |i| {
                const d = @abs(x - L.chartMonthX(@intCast(i)));
                if (d < best_d) {
                    best_d = d;
                    best = i;
                }
            }
            if (best_d < 24.0) self.hover_chart_month = @intCast(best);
        }
        for (1..L.cal_days_count + 1) |day| {
            if (L.calDayBox(@intCast(day)).contains(x, y)) self.hover_cal_day = @intCast(day);
        }
        for (0..6) |i| {
            if (L.statBarColumnBox(@intCast(i)).contains(x, y)) self.hover_stat_bar = @intCast(i);
        }
        const knob = L.sliderKnobBox(@floatCast(self.slide.value));
        if (knob.contains(x, y)) self.knob_hover = true;

        if (self.dragging_slider) {
            const pad: f32 = 8.0;
            const travel = L.slider_card.w - 50.0 - pad * 2.0;
            const p = std.math.clamp((x - self.slider_drag_ox - (L.slider_card.x + pad)) / travel, 0.0, 1.0);
            self.slide.value = p;
            self.slide.target = p;
            self.slide.velocity = 0;
        }
    }

    fn triggerPulse(self: *State) void {
        self.pulse.value = 1.0;
        self.pulse.velocity = 0.0;
        self.pulse.target = 0.0;
    }

    fn onPress(self: *State) void {
        if (!self.pointer_in) return;
        self.updateHover();
        const dp = self.designPoint();
        const x = dp[0];
        const y = dp[1];

        // 1. USD / currency pill.
        if (L.usd_pill.contains(x, y)) {
            self.currency = (self.currency + 1) % currencies.len;
            self.triggerPulse();
            return;
        }

        // 2. Quick amount presets ($10, $50, $100, $500, $1000).
        for (0..5) |i| {
            if (L.calcPresetBox(@intCast(i)).contains(x, y)) {
                self.active_preset = i;
                self.amount = preset_amounts[i];
                self.triggerPulse();
                return;
            }
        }

        // 3. Keypad buttons.
        for (0..15) |i| {
            if (L.calcKeyBox(@intCast(i)).contains(x, y)) {
                self.press_key = @intCast(i);
                switch (i) {
                    0, 1, 2 => self.appendDigit(i + 1),
                    4, 5, 6 => self.appendDigit(i),
                    8, 9, 10 => self.appendDigit(i - 1),
                    13 => self.appendDigit(0),
                    3 => self.amount /= 10, // Backspace
                    7 => self.amount = 0, // Clear
                    12 => self.currency = (self.currency + 1) % currencies.len, // $
                    11 => { // Confirm check
                        if (self.amount == 0) self.amount = 56_000;
                        self.confirmed_flash.value = 1.0;
                        self.confirmed_flash.target = 0.0;
                        self.slider_done = !self.slider_done;
                        self.slide.target = if (self.slider_done) 1.0 else 0.0;
                    },
                    else => {},
                }
                self.triggerPulse();
                return;
            }
        }

        // 4. Yellow chart range pills & month scrubbing.
        for (0..5) |i| {
            if (L.chartRangeBox(@intCast(i)).contains(x, y)) {
                self.chart_range = i;
                for (0..6) |m| self.chart_pts[m].target = chart_curves[i][m];
                self.triggerPulse();
                return;
            }
        }
        if (self.hover_chart_month >= 0) {
            self.chart_month = @intCast(self.hover_chart_month);
            self.chart_month_s.target = @floatFromInt(self.chart_month);
            self.triggerPulse();
            return;
        }

        // 5. Calendar navigation & day selection.
        if (L.cal_prev_box.contains(x, y)) {
            self.cal_month_idx = (self.cal_month_idx + cal_months.len - 1) % cal_months.len;
            self.triggerPulse();
            return;
        }
        if (L.cal_next_box.contains(x, y)) {
            self.cal_month_idx = (self.cal_month_idx + 1) % cal_months.len;
            self.triggerPulse();
            return;
        }
        if (self.hover_cal_day > 0) {
            const d: u32 = @intCast(self.hover_cal_day);
            if (!self.cal_next_slot_b) {
                self.cal_day_a = d;
            } else {
                self.cal_day_b = d;
            }
            self.cal_next_slot_b = !self.cal_next_slot_b;
            self.triggerPulse();
            return;
        }

        // 6. Statistic Overview range tabs & bar selection.
        for (0..5) |i| {
            if (L.statRangeBox(@intCast(i)).contains(x, y)) {
                self.stat_range = i;
                for (0..6) |m| {
                    self.bar_inc[m].target = stat_income_sets[i][m];
                    self.bar_sp[m].target = stat_spend_sets[i][m];
                }
                self.triggerPulse();
                return;
            }
        }
        if (self.hover_stat_bar >= 0) {
            self.stat_active_bar = @intCast(self.hover_stat_bar);
            self.triggerPulse();
            return;
        }

        // 7. Get Started slider knob drag / track click.
        const knob = L.sliderKnobBox(@floatCast(self.slide.value));
        if (knob.contains(x, y)) {
            self.dragging_slider = true;
            self.slider_drag_ox = x - knob.x;
            return;
        }
        if (L.slider_card.contains(x, y)) {
            self.slider_done = !self.slider_done;
            self.slide.target = if (self.slider_done) 1.0 else 0.0;
            self.triggerPulse();
            return;
        }

        // Clicking empty studio backdrop gently toggles frost depth.
        self.frost.target = if (self.frost.target > 0.5) 0.22 else 0.85;
        self.triggerPulse();
    }

    fn onRelease(self: *State) void {
        self.press_key = -1;
        if (self.dragging_slider) {
            self.dragging_slider = false;
            self.slider_done = self.slide.value >= 0.45;
            self.slide.target = if (self.slider_done) 1.0 else 0.0;
        }
    }

    fn appendDigit(self: *State, d: usize) void {
        if (self.amount >= 999_999) self.amount = 0;
        self.amount = self.amount * 10 + d;
    }

    fn advance(self: *State, dt: f64) bool {
        var moving = false;
        if (self.px.advance(dt)) moving = true;
        if (self.py.advance(dt)) moving = true;
        if (self.frost.advance(dt)) moving = true;
        if (self.pulse.advance(dt)) moving = true;
        if (self.confirmed_flash.advance(dt)) moving = true;
        if (!self.dragging_slider and self.slide.advance(dt)) moving = true;
        if (self.chart_month_s.advance(dt)) moving = true;
        for (&self.chart_pts) |*sp| if (sp.advance(dt)) {
            moving = true;
        };
        for (&self.bar_inc) |*sp| if (sp.advance(dt)) {
            moving = true;
        };
        for (&self.bar_sp) |*sp| if (sp.advance(dt)) {
            moving = true;
        };
        return moving;
    }

    fn evalCurveAt(self: *const State, u: f32) f32 {
        // Catmull-Rom smooth spline over the 6 monthly spring points.
        const seg_f = std.math.clamp(u, 0.0, 5.0);
        const idx: usize = @min(@as(usize, @intFromFloat(@floor(seg_f))), 4);
        const t = seg_f - @as(f32, @floatFromInt(idx));
        const p0: f32 = @floatCast(self.chart_pts[if (idx > 0) idx - 1 else 0].value);
        const p1: f32 = @floatCast(self.chart_pts[idx].value);
        const p2: f32 = @floatCast(self.chart_pts[idx + 1].value);
        const p3: f32 = @floatCast(self.chart_pts[if (idx + 2 < 6) idx + 2 else 5].value);
        const t2 = t * t;
        const t3 = t2 * t;
        return 0.5 * ((2.0 * p1) +
            (-p0 + p2) * t +
            (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 +
            (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3);
    }

    fn uniforms(self: *const State, phys_w: u32, phys_h: u32) L.Frame {
        const pw: f32 = @floatFromInt(@max(phys_w, 1));
        const ph: f32 = @floatFromInt(@max(phys_h, 1));
        const tf = L.computeTransform(pw, ph);
        const dp = if (self.pointer_in) self.designPoint() else [2]f32{ -1000.0, -1000.0 };
        const cm: f32 = @floatCast(self.chart_month_s.value);
        const cv = self.evalCurveAt(cm);
        return .{
            .viewport = .{ pw, ph, tf.scale, @floatCast(self.confirmed_flash.value) },
            .origin = .{ tf.ox, tf.oy, @floatCast(self.px.value), @floatCast(self.py.value) },
            .pointer = .{ dp[0], dp[1], @floatCast(self.frost.value), @floatCast(self.pulse.value) },
            .calc = .{
                @floatFromInt(self.active_preset),
                @floatFromInt(self.hover_key),
                @floatFromInt(self.press_key),
                @floatFromInt(self.hover_preset),
            },
            .chart = .{
                @floatFromInt(self.chart_range),
                cm,
                cv,
                @floatFromInt(self.hover_chart_month),
            },
            .cal = .{
                @floatFromInt(self.cal_day_a),
                @floatFromInt(self.cal_day_b),
                @floatFromInt(self.hover_cal_day),
                0.0,
            },
            .stat = .{
                @floatFromInt(self.stat_range),
                @floatFromInt(self.stat_active_bar),
                @floatFromInt(self.hover_stat_bar),
                if (self.usd_hover) 1.0 else 0.0,
            },
            .slider = .{
                @floatCast(self.slide.value),
                if (self.knob_hover) 1.0 else 0.0,
                if (self.dragging_slider) 1.0 else 0.0,
                if (self.slider_done) 1.0 else 0.0,
            },
            .bar_income_0 = .{
                @floatCast(self.bar_inc[0].value),
                @floatCast(self.bar_inc[1].value),
                @floatCast(self.bar_inc[2].value),
                @floatCast(self.bar_inc[3].value),
            },
            .bar_income_1 = .{
                @floatCast(self.bar_inc[4].value),
                @floatCast(self.bar_inc[5].value),
                0.0,
                0.0,
            },
            .bar_spend_0 = .{
                @floatCast(self.bar_sp[0].value),
                @floatCast(self.bar_sp[1].value),
                @floatCast(self.bar_sp[2].value),
                @floatCast(self.bar_sp[3].value),
            },
            .bar_spend_1 = .{
                @floatCast(self.bar_sp[4].value),
                @floatCast(self.bar_sp[5].value),
                0.0,
                0.0,
            },
            .chart_pts_0 = .{
                @floatCast(self.chart_pts[0].value),
                @floatCast(self.chart_pts[1].value),
                @floatCast(self.chart_pts[2].value),
                @floatCast(self.chart_pts[3].value),
            },
            .chart_pts_1 = .{
                @floatCast(self.chart_pts[4].value),
                @floatCast(self.chart_pts[5].value),
                0.0,
                0.0,
            },
        };
    }
};

// ---- Drawing helpers for crisp Pass 2 vectors & Cozmic typography -----------

const Painter = struct {
    snap: *Snapshot,
    te: *z.renderer.TextEngine,
    label: *z.renderer.ShapedLabel,
    fonts: FontSet,
    tf: L.ViewportTransform,
    frame: u64,

    inline fn sx(self: *const Painter, dx: f32) f32 {
        return self.tf.ox + dx * self.tf.scale;
    }
    inline fn sy(self: *const Painter, dy: f32) f32 {
        return self.tf.oy + dy * self.tf.scale;
    }
    inline fn sw(self: *const Painter, dv: f32) f32 {
        return dv * self.tf.scale;
    }

    fn dot(self: *Painter, dx: f32, dy: f32, r: f32, col: Color) !void {
        const px = self.sx(dx);
        const py = self.sy(dy);
        const pr = self.sw(r);
        try self.snap.paint.emitRoundedRect(
            self.snap.transforms.root_id,
            self.snap.clips.root_id,
            self.snap.effects.root_id,
            .{ .rect = Rect.init(px - pr, py - pr, pr * 2.0, pr * 2.0), .radii = scene.geometry.CornerRadii.uniform(pr) },
            col,
            owner,
        );
    }

    fn line(self: *Painter, x1: f32, y1: f32, x2: f32, y2: f32, thickness: f32, col: Color) !void {
        const px1 = self.sx(x1);
        const py1 = self.sy(y1);
        const px2 = self.sx(x2);
        const py2 = self.sy(y2);
        const dx = px2 - px1;
        const dy = py2 - py1;
        const len = @sqrt(dx * dx + dy * dy);
        if (len < 0.05) return;
        const t = @max(1.0, self.sw(thickness));
        const tr = try self.snap.transforms.add(
            self.snap.transforms.root_id,
            Mat4.translation(px1, py1, 0).mul(Mat4.rotationZ(std.math.atan2(dy, dx))),
        );
        try self.snap.paint.emitSolidRect(tr, self.snap.clips.root_id, self.snap.effects.root_id, Rect.init(-t * 0.25, -t * 0.5, len + t * 0.5, t), col, owner);
    }

    fn textLeft(self: *Painter, dx: f32, dy: f32, size: f32, family: []const u8, col: Color, str: []const u8) !f32 {
        if (str.len == 0) return 0;
        const sz = @max(6.0, self.sw(size));
        _ = try self.label.update(self.te, .{ .text = str, .font_size = sz, .line_height = sz * 1.25, .wrap = .none, .family = family });
        _ = try self.label.emitToSnapshot(self.te, self.snap, self.snap.transforms.root_id, self.snap.clips.root_id, self.snap.effects.root_id, self.sx(dx), self.sy(dy), col, owner, self.frame);
        return self.label.measured_width / self.tf.scale;
    }

    fn textCenter(self: *Painter, b: L.Box, size: f32, family: []const u8, col: Color, str: []const u8) !void {
        if (str.len == 0) return;
        const sz = @max(6.0, self.sw(size));
        _ = try self.label.update(self.te, .{ .text = str, .font_size = sz, .line_height = sz * 1.2, .wrap = .none, .family = family });
        const px = self.sx(b.cx()) - self.label.measured_width * 0.5;
        const py = self.sy(b.cy()) - sz * 0.62;
        _ = try self.label.emitToSnapshot(self.te, self.snap, self.snap.transforms.root_id, self.snap.clips.root_id, self.snap.effects.root_id, px, py, col, owner, self.frame);
    }

    fn textCenterAt(self: *Painter, cx: f32, cy: f32, size: f32, family: []const u8, col: Color, str: []const u8) !void {
        if (str.len == 0) return;
        const sz = @max(6.0, self.sw(size));
        _ = try self.label.update(self.te, .{ .text = str, .font_size = sz, .line_height = sz * 1.2, .wrap = .none, .family = family });
        const px = self.sx(cx) - self.label.measured_width * 0.5;
        const py = self.sy(cy) - sz * 0.62;
        _ = try self.label.emitToSnapshot(self.te, self.snap, self.snap.transforms.root_id, self.snap.clips.root_id, self.snap.effects.root_id, px, py, col, owner, self.frame);
    }

    fn checkmark(self: *Painter, cx: f32, cy: f32, scale: f32, thickness: f32, col: Color) !void {
        try self.line(cx - 5.2 * scale, cy + 0.2 * scale, cx - 1.4 * scale, cy + 4.0 * scale, thickness, col);
        try self.line(cx - 1.4 * scale, cy + 4.0 * scale, cx + 5.6 * scale, cy - 3.8 * scale, thickness, col);
    }

    fn chevronRight(self: *Painter, cx: f32, cy: f32, r: f32, thickness: f32, col: Color) !void {
        try self.line(cx - r * 0.45, cy - r, cx + r * 0.55, cy, thickness, col);
        try self.line(cx + r * 0.55, cy, cx - r * 0.45, cy + r, thickness, col);
    }

    fn chevronLeft(self: *Painter, cx: f32, cy: f32, r: f32, thickness: f32, col: Color) !void {
        try self.line(cx + r * 0.45, cy - r, cx - r * 0.55, cy, thickness, col);
        try self.line(cx - r * 0.55, cy, cx + r * 0.45, cy + r, thickness, col);
    }

    fn chevronDown(self: *Painter, cx: f32, cy: f32, r: f32, thickness: f32, col: Color) !void {
        try self.line(cx - r, cy - r * 0.45, cx, cy + r * 0.5, thickness, col);
        try self.line(cx, cy + r * 0.5, cx + r, cy - r * 0.45, thickness, col);
    }

    fn backspaceIcon(self: *Painter, cx: f32, cy: f32, col: Color) !void {
        // Crisp pentagon outline + inner X.
        try self.line(cx - 8.5, cy, cx - 3.5, cy - 5.2, 1.5, col);
        try self.line(cx - 3.5, cy - 5.2, cx + 7.5, cy - 5.2, 1.5, col);
        try self.line(cx + 7.5, cy - 5.2, cx + 7.5, cy + 5.2, 1.5, col);
        try self.line(cx + 7.5, cy + 5.2, cx - 3.5, cy + 5.2, 1.5, col);
        try self.line(cx - 3.5, cy + 5.2, cx - 8.5, cy, 1.5, col);
        try self.line(cx - 0.5, cy - 2.3, cx + 4.0, cy + 2.3, 1.4, col);
        try self.line(cx + 4.0, cy - 2.3, cx - 0.5, cy + 2.3, 1.4, col);
    }

    fn calendarIcon(self: *Painter, cx: f32, cy: f32, col: Color) !void {
        const w: f32 = 10.0;
        const h: f32 = 9.0;
        const x0 = cx - w * 0.5;
        const y0 = cy - h * 0.5;
        try self.line(x0, y0, x0 + w, y0, 1.15, col);
        try self.line(x0 + w, y0, x0 + w, y0 + h, 1.15, col);
        try self.line(x0 + w, y0 + h, x0, y0 + h, 1.15, col);
        try self.line(x0, y0 + h, x0, y0, 1.15, col);
        try self.line(x0, y0 + 3.0, x0 + w, y0 + 3.0, 1.0, col);
        try self.line(x0 + 2.8, y0 - 1.8, x0 + 2.8, y0 + 1.0, 1.15, col);
        try self.line(x0 + 7.2, y0 - 1.8, x0 + 7.2, y0 + 1.0, 1.15, col);
    }
};

fn formatAmount(buf: []u8, sym: []const u8, val: u64) []const u8 {
    // Format as `$56.000` (dot thousands separator matching reference style).
    if (val >= 1_000_000) {
        return std.fmt.bufPrint(buf, "{s}{d}.{d:0>3}.{d:0>3}", .{ sym, val / 1_000_000, (val / 1000) % 1000, val % 1000 }) catch "$56.000";
    }
    if (val >= 1000) {
        return std.fmt.bufPrint(buf, "{s}{d}.{d:0>3}", .{ sym, val / 1000, val % 1000 }) catch "$56.000";
    }
    return std.fmt.bufPrint(buf, "{s}{d}", .{ sym, val }) catch "$0";
}

fn emitOverlay(st: *const State, p: *Painter) !void {
    const dark = rgb(0x111216);
    const white = rgb(0xF6F7FA);
    const silver = rgba(0xC6CBD4, 0.88);
    const muted = rgba(0x8D93A0, 0.78);

    // 0. Full-viewport Liquid Glass pass image at the bottom of Pass 2.
    const full = Rect.init(0, 0, st.width, st.height);
    try p.snap.paint.emit(.{
        .kind = .image,
        .transform = p.snap.transforms.root_id,
        .clip = p.snap.clips.root_id,
        .effect = p.snap.effects.root_id,
        .local_bounds = full,
        .ink_bounds = .{ .rect = full },
        .color = .{ .r = 1, .g = 1, .b = 1, .a = 1 },
        .texture_id = backdrop_tex_id,
        .source_uv = Rect.init(0, 0, 1, 1),
        .mount = owner,
    });

    var buf: [64]u8 = undefined;

    // ---- 1. Calculator Card Typography & Icons ------------------------------
    {
        const amount_str = formatAmount(&buf, currency_symbols[st.currency], st.amount);
        _ = try p.textLeft(L.calc_card.x + 18.0, L.calc_card.y + 18.0, 32.0, p.fonts.semibold, white, amount_str);

        const usd_label = L.Box{ .x = L.usd_pill.x, .y = L.usd_pill.y, .w = L.usd_pill.w - 11.0, .h = L.usd_pill.h };
        try p.textCenter(usd_label, 10.0, p.fonts.semibold, dark, currencies[st.currency]);
        try p.chevronDown(L.usd_pill.right() - 10.0, L.usd_pill.cy() + 0.5, 2.8, 1.2, dark);

        for (0..5) |i| {
            const pb = L.calcPresetBox(@intCast(i));
            const active = i == st.active_preset;
            try p.textCenter(pb, 10.5, if (active) p.fonts.semibold else p.fonts.regular, if (active) dark else silver, preset_labels[i]);
        }

        const key_labels = [_][]const u8{
            "1", "2", "3", "",
            "4", "5", "6", "C",
            "7", "8", "9", "",
            "$", "0", ".",
        };
        for (0..15) |i| {
            const kb = L.calcKeyBox(@intCast(i));
            if (i == 3) {
                try p.backspaceIcon(kb.cx(), kb.cy(), dark);
            } else if (i == 11) {
                try p.checkmark(kb.cx(), kb.cy(), 1.1, 1.9, dark);
            } else if (i == 7 or i == 12) {
                const lbl = if (i == 12) currency_symbols[st.currency] else "C";
                try p.textCenter(kb, 18.0, p.fonts.medium, dark, lbl);
            } else {
                try p.textCenter(kb, 18.0, p.fonts.regular, white, key_labels[i]);
            }
        }
    }

    // ---- 2. Yellow Chart Card Typography & Spline Curve ---------------------
    {
        for (0..5) |i| {
            const rb = L.chartRangeBox(@intCast(i));
            try p.textCenter(rb, 10.0, if (i == st.chart_range) p.fonts.semibold else p.fonts.medium, dark, range_labels[i]);
        }

        try p.calendarIcon(L.chart_date_pill.x + 15.0, L.chart_date_pill.cy(), dark);
        const date_box = L.Box{ .x = L.chart_date_pill.x + 22.0, .y = L.chart_date_pill.y, .w = 50.0, .h = L.chart_date_pill.h };
        try p.textCenter(date_box, 10.0, p.fonts.medium, dark, "Jun 2023");
        try p.chevronDown(L.chart_date_pill.right() - 10.0, L.chart_date_pill.cy() + 0.5, 2.8, 1.2, dark);

        const y_labels = [_][]const u8{ "$50+", "$40", "$30", "$20", "$10" };
        for (y_labels, 0..) |yl, i| {
            const yy = L.chart_card.y + 68.0 + @as(f32, @floatFromInt(i)) * 31.0;
            _ = try p.textLeft(L.chart_card.x + 14.0, yy, 10.5, p.fonts.medium, dark, yl);
        }

        for (months_short, 0..) |ml, i| {
            const mx = L.chartMonthX(@intCast(i));
            try p.textCenterAt(mx, L.chart_card.y + 220.0, 10.5, if (i == st.chart_month) p.fonts.semibold else p.fonts.medium, dark, ml);
        }

        // Dynamic callout value inside the floating white pill (spline & dot rendered analytically in GPU shader).
        const active_m: f32 = @floatCast(st.chart_month_s.value);
        const active_v = st.evalCurveAt(active_m);
        const tip = L.chartTooltipBox(active_m, active_v);
        const dollars: u64 = @intFromFloat(@round(12_000.0 + active_v * 19_042.0));
        const tip_str = std.fmt.bufPrint(&buf, "{s}{d},{d:0>3}", .{ currency_symbols[st.currency], dollars / 1000, dollars % 1000 }) catch "$23,425";
        try p.textCenter(tip, 10.5, p.fonts.semibold, dark, tip_str);
    }

    // ---- 3. Liquid-Glass Calendar Typography & Arrows -----------------------
    {
        const m_name = cal_months[st.cal_month_idx];
        const mw = try p.textLeft(L.cal_card.x + 16.0, L.cal_card.y + 22.0, 18.0, p.fonts.medium, white, m_name);
        _ = try p.textLeft(L.cal_card.x + 16.0 + mw + 8.0, L.cal_card.y + 24.0, 15.5, p.fonts.light, rgba(0xB4BAC8, 0.72), "2025");

        try p.chevronLeft(L.cal_prev_box.cx(), L.cal_prev_box.cy(), 4.2, 1.4, white);
        try p.chevronRight(L.cal_next_box.cx(), L.cal_next_box.cy(), 4.2, 1.4, white);

        for (weekdays, 0..) |wd, i| {
            const cx = L.cal_card.x + 12.0 + @as(f32, @floatFromInt(i)) * 35.0 + 16.0;
            try p.textCenterAt(cx, L.cal_card.y + 72.0, 10.5, p.fonts.medium, silver, wd);
        }

        for (1..L.cal_days_count + 1) |day| {
            const d32: u32 = @intCast(day);
            const db = L.calDayBox(d32);
            const selected = (d32 == st.cal_day_a or d32 == st.cal_day_b);
            const col = if (selected) dark else if (d32 <= 5) muted else white;
            const d_str = std.fmt.bufPrint(&buf, "{d}", .{d32}) catch "1";
            try p.textCenter(db, 11.5, if (selected) p.fonts.semibold else p.fonts.regular, col, d_str);
        }
    }

    // ---- 4. Liquid-Glass Statistic Overview Typography ----------------------
    {
        _ = try p.textLeft(L.stat_card.x + 16.0, L.stat_card.y + 18.0, 21.0, p.fonts.medium, white, "Statistic Overview");
        _ = try p.textLeft(L.stat_card.x + 16.0, L.stat_card.y + 46.0, 11.5, p.fonts.regular, muted, "Nov 1, 2024 - Nov 30, 2024");

        for (0..5) |i| {
            const rb = L.statRangeBox(@intCast(i));
            const active = i == st.stat_range;
            try p.textCenter(rb, 10.0, if (active) p.fonts.semibold else p.fonts.regular, if (active) white else silver, range_labels[i]);
        }

        try p.calendarIcon(L.stat_card.x + 183.0, L.stat_card.y + 83.0, silver);
        const dw = try p.textLeft(L.stat_card.x + 194.0, L.stat_card.y + 76.0, 11.0, p.fonts.medium, white, "Aug 2024");
        try p.chevronDown(L.stat_card.x + 194.0 + dw + 8.0, L.stat_card.y + 83.0, 2.8, 1.3, white);

        // Tooltip above active bar ($108.00).
        const tip = L.statTooltipBox(@intCast(st.stat_active_bar));
        try p.textCenter(tip, 10.0, p.fonts.semibold, white, stat_bar_values[st.stat_active_bar]);

        // Tiny delta badges (+5% / -5%) + month labels.
        const full_h = L.stat_bar_bot - L.stat_bar_top;
        for (0..6) |i| {
            const cb = L.statBarColumnBox(@intCast(i));
            if (i != st.stat_active_bar) {
                const inc_h = @max(22.0, full_h * @as(f32, @floatCast(st.bar_inc[i].value)));
                const badge = L.Box{
                    .x = cb.cx() - 16.0,
                    .y = L.stat_bar_top + 4.0 + inc_h - 8.0,
                    .w = 32.0,
                    .h = 15.0,
                };
                try p.textCenter(badge, 8.8, p.fonts.semibold, white, stat_bar_deltas[i]);
            }
            const m_col = if (i == 2) rgb(0xF3FD2A) else if (i == st.stat_active_bar) white else silver;
            try p.textCenterAt(cb.cx(), L.stat_bar_bot + 16.0, 10.5, if (i == st.stat_active_bar) p.fonts.semibold else p.fonts.regular, m_col, months_short[i]);
        }

        // Bottom frosted legend pill: (yellow dot) Income  (white dot) Spending.
        const lp = L.stat_legend_pill;
        try p.dot(lp.x + 13.0, lp.cy(), 2.8, rgb(0xF3FD2A));
        _ = try p.textLeft(lp.x + 20.0, lp.y + 5.5, 9.5, p.fonts.medium, white, "Income");
        try p.dot(lp.x + 65.0, lp.cy(), 2.8, white);
        _ = try p.textLeft(lp.x + 72.0, lp.y + 5.5, 9.5, p.fonts.medium, silver, "Spending");
    }

    // ---- 5. Get Started Liquid-Glass Slide Pill -----------------------------
    {
        const prog: f32 = @floatCast(st.slide.value);
        const knob = L.sliderKnobBox(prog);
        try p.checkmark(knob.cx(), knob.cy(), 1.15, 2.0, dark);

        const lbl = if (prog > 0.65) "Confirmed" else "Get Started";
        const lbl_alpha = 1.0 - 0.65 * @max(0.0, 1.0 - @abs(prog - 0.5) * 3.0);
        try p.textCenterAt(L.slider_card.cx() + 8.0, L.slider_card.cy(), 14.5, p.fonts.medium, rgba(0xF4F6FA, lbl_alpha), lbl);

        // Three fading right chevrons > > >.
        const arrow_fade = @max(0.0, 1.0 - prog * 1.8);
        if (arrow_fade > 0.02) {
            try p.chevronRight(L.slider_card.right() - 42.0, L.slider_card.cy(), 5.5, 1.2, rgba(0xFFFFFF, 0.22 * arrow_fade));
            try p.chevronRight(L.slider_card.right() - 31.0, L.slider_card.cy(), 5.5, 1.3, rgba(0xFFFFFF, 0.48 * arrow_fade));
            try p.chevronRight(L.slider_card.right() - 20.0, L.slider_card.cy(), 5.5, 1.4, rgba(0xFFFFFF, 0.82 * arrow_fade));
        }
    }
}

pub fn main(init: std.process.Init) !void {
    const a = init.gpa;
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) smoke = true else return error.UnknownOption;
    }

    try wio.init(.{ .allocator = a, .io = init.io, .eventFn = wio.EventQueue.eventFn });
    defer wio.deinit();
    var events: wio.EventQueue = .empty;
    defer events.deinit();

    var logical: wio.Size = .{ .width = @intFromFloat(L.design_w), .height = @intFromFloat(L.design_h) };
    var physical = logical;
    var win = try wio.Window.create(.{
        .title = "zer0  /  Liquid Glass",
        .app_id = "zer0",
        .event_fn_data = &events,
        .size = logical,
        .scale = 1,
    });
    defer win.destroy();

    const native: vk.NativeSurface = switch (wio.backend.nativeSurface(win.backend)) {
        .wayland => |w| .{ .wayland = .{ .display = w.display, .surface = w.surface } },
        .x11 => |x| .{ .x11 = .{ .display = x.display, .window = x.window } },
    };
    var ctx = try vk.Context.init(switch (native) {
        .x11 => .x11,
        .wayland => .wayland,
    }, .any);
    defer ctx.deinit();

    var surface = try vk.WindowSwapchain.init(&ctx, native, physical.width, physical.height, .{ .linear_blending = false });
    defer surface.deinit();

    var dev = try gpu.Device.init(a, .{
        .backend = ctx.device_options(),
        .defaults = .{ .color_format = surface.color_format, .depth_format = .depth },
    });
    defer dev.deinit();

    // Pure-Zig SPIR-V fullscreen vertex + two-pass Liquid Glass pipelines
    // (Pass 1A: studio folded-ribbon backdrop -> Pass 1B: texture-refracted Liquid Glass).
    const vs_spv = try z.renderer.shaders.buildFullscreenVert(a);
    defer a.free(vs_spv);

    const backdrop_shader_mod = try dev.createShader(.{
        .stages = .{ .render = .{
            .vertex = .{ .code = .{ .bytecode = vs_spv } },
            .fragment = .{ .code = .{ .bytecode = &backdrop_spv } },
        } },
        .uniform_blocks = &.{.{ .slot = 0, .stage = .fragment, .size = @sizeOf(L.Frame), .bindings = .{ .spirv = 0 } }},
        .label = "liquid_glass_backdrop_shader",
    });
    defer dev.destroy(backdrop_shader_mod);

    const backdrop_pipe = try dev.createPipeline(.{
        .shader = backdrop_shader_mod,
        .depth = .{ .format = .none },
        .colors = &.{.{ .format = surface.color_format }},
        .sample_count = 1,
        .label = "liquid_glass_backdrop_pipeline",
    });
    defer dev.destroy(backdrop_pipe);

    const glass_shader = try dev.createShader(.{
        .stages = .{ .render = .{
            .vertex = .{ .code = .{ .bytecode = vs_spv } },
            .fragment = .{ .code = .{ .bytecode = &frag_spv } },
        } },
        .uniform_blocks = &.{.{ .slot = 0, .stage = .fragment, .size = @sizeOf(L.Frame), .bindings = .{ .spirv = 0 } }},
        .views = &.{.{ .slot = 0, .stage = .fragment, .kind = .{ .texture = .{ .image_type = .@"2d", .sample_type = .float } }, .bindings = .{ .spirv = 0 } }},
        .samplers = &.{.{ .slot = 0, .stage = .fragment, .type = .filtering, .bindings = .{ .spirv = 1 } }},
        .texture_sampler_pairs = &.{.{ .stage = .fragment, .view = 0, .sampler = 0 }},
        .label = "liquid_glass_shader",
    });
    defer dev.destroy(glass_shader);

    const glass_pipe = try dev.createPipeline(.{
        .shader = glass_shader,
        .depth = .{ .format = .none },
        .colors = &.{.{ .format = surface.color_format }},
        .sample_count = 1,
        .label = "liquid_glass_pipeline",
    });
    defer dev.destroy(glass_pipe);

    const glass_sampler = try dev.createSampler(.{
        .min_filter = .linear,
        .mag_filter = .linear,
        .wrap_u = .clamp_to_edge,
        .wrap_v = .clamp_to_edge,
        .label = "liquid_glass_sampler",
    });
    defer dev.destroy(glass_sampler);

    var backdrop_surface: ?z.renderer.gpu_renderer.GroupSurface = null;
    defer if (backdrop_surface) |*bs| bs.deinit();
    var glass_surface: ?z.renderer.gpu_renderer.GroupSurface = null;
    defer if (glass_surface) |*gs| gs.deinit();

    var renderer = try z.renderer.GpuRenderer.init(a, &dev, 65536);
    defer renderer.deinit();

    var te = try z.renderer.TextEngine.init(a, &dev, 1024, 1024);
    defer te.deinit();
    te.bindRaster();
    const fonts = try loadFonts(&te, init.io);

    var label = try z.renderer.ShapedLabel.init(a, 16, 20);
    defer label.deinit();

    defer ctx.wait_idle();

    var state: State = .{};
    var animating = false;
    var dirty = true;
    var visible = false;
    var last = std.Io.Clock.awake.now(init.io);
    var frames: u64 = 0;

    std.debug.print("zer0 {s} / Vulkan / {s}\n", .{ @tagName(native), ctx.device_label() });

    while (!state.close) {
        wio.update();
        const now = std.Io.Clock.awake.now(init.io);
        const dt = @as(f64, @floatFromInt(last.durationTo(now).toNanoseconds())) / 1e9;
        last = now;

        if (animating) {
            animating = state.advance(dt);
            dirty = true;
        }

        while (events.pop()) |event| {
            switch (event) {
                .close => return,
                .visible => {
                    visible = true;
                    dirty = true;
                },
                .hidden => visible = false,
                .draw => dirty = true,
                .size_physical => |sz| {
                    physical = sz;
                    dirty = true;
                },
                .size_logical => |sz| {
                    logical = sz;
                    state.width = @floatFromInt(sz.width);
                    state.height = @floatFromInt(sz.height);
                    state.updateHover();
                    dirty = true;
                },
                .mouse => |pos| {
                    state.mx = @floatFromInt(pos.x);
                    state.my = @floatFromInt(pos.y);
                    state.pointer_in = true;
                    state.updateHover();
                    dirty = true;
                    animating = true;
                },
                .mouse_leave, .unfocused => {
                    state.pointer_in = false;
                    state.onRelease();
                    state.updateHover();
                    dirty = true;
                    animating = true;
                },
                .mouse_press => |btn| if (btn == .left) {
                    state.onPress();
                    dirty = true;
                    animating = true;
                },
                .mouse_release => |btn| if (btn == .left) {
                    state.onRelease();
                    dirty = true;
                    animating = true;
                },
                .key_press => |key| switch (key.physical) {
                    .escape => return,
                    .space => {
                        state.frost.target = if (state.frost.target > 0.5) 0.22 else 0.85;
                        state.triggerPulse();
                        dirty = true;
                        animating = true;
                    },
                    else => {},
                },
                else => {},
            }
        }

        const drawable = visible and logical.width > 0 and logical.height > 0 and physical.width > 0 and physical.height > 0;
        if (drawable and (dirty or smoke)) {
            if (try surface.acquire(physical.width, physical.height)) |sc| {
                // Resize offscreen backdrop & Liquid Glass targets when physical swapchain size changes.
                const need_rebuild = if (glass_surface) |gs|
                    gs.target.width != sc.width or gs.target.height != sc.height
                else
                    true;
                if (need_rebuild) {
                    if (glass_surface != null or backdrop_surface != null) ctx.wait_idle();
                    if (glass_surface) |*gs| gs.deinit();
                    if (backdrop_surface) |*bs| bs.deinit();
                    backdrop_surface = try z.renderer.gpu_renderer.GroupSurface.init(&dev, sc.width, sc.height, surface.color_format);
                    glass_surface = try z.renderer.gpu_renderer.GroupSurface.init(&dev, sc.width, sc.height, surface.color_format);
                }
                const bs = &backdrop_surface.?;
                const gs = &glass_surface.?;

                const scale = @as(f64, @floatFromInt(sc.width)) / @as(f64, @floatFromInt(logical.width));
                var snap = try Snapshot.init(
                    a,
                    @fromBackingInt(frames + 1),
                    .{ .device = 1, .surface = 1, .scene = frames + 1, .sequence = 0 },
                    Rect.init(0, 0, state.width, state.height),
                    scale,
                );
                defer snap.deinit();

                var painter: Painter = .{
                    .snap = &snap,
                    .te = &te,
                    .label = &label,
                    .fonts = fonts,
                    .tf = L.computeTransform(state.width, state.height),
                    .frame = frames,
                };
                try emitOverlay(&state, &painter);

                var comp_tex: CompositeTextures = .{
                    .glass_view = gs.sampled_view,
                    .glass_sampler = glass_sampler,
                    .text_resolver = te.resolver(),
                };
                const prep = try renderer.prepareSnapshot(
                    &snap,
                    .{ .color_format = surface.color_format, .depth_format = .depth, .sample_count = 1 },
                    sc.width,
                    sc.height,
                    rgb(0x060709),
                    comp_tex.resolver(),
                );

                const ubo = state.uniforms(sc.width, sc.height);

                // Pass 1A: Render 3D sculptural monochrome folded-ribbon backdrop once per pixel.
                var bpass = dev.beginPass(.{
                    .target = .{ .attachments = bs.target.attachments() },
                    .colors = &.{.{ .load = .dont_care, .store = .store }},
                    .label = "liquid_glass_backdrop_pass",
                });
                bpass.setViewport(.{ .width = @intCast(sc.width), .height = @intCast(sc.height) }, .top_left);
                bpass.setPipeline(backdrop_pipe);
                bpass.setUniforms(0, &ubo);
                bpass.draw(.{ .count = 3 });
                bpass.end();

                // Pass 1B: Render screen-space texture-refracted Liquid Glass UI over the backdrop.
                var gpass = dev.beginPass(.{
                    .target = .{ .attachments = gs.target.attachments() },
                    .colors = &.{.{ .load = .dont_care, .store = .store }},
                    .label = "liquid_glass_pass",
                });
                gpass.setViewport(.{ .width = @intCast(sc.width), .height = @intCast(sc.height) }, .top_left);
                gpass.setPipeline(glass_pipe);
                gpass.setBindings(.{ .views = &.{bs.sampled_view}, .samplers = &.{glass_sampler} });
                gpass.setUniforms(0, &ubo);
                gpass.draw(.{ .count = 3 });
                gpass.end();

                // Pass 2: Composite Liquid Glass texture + crisp typography & vectors to swapchain.
                te.syncAtlasToGpu();
                renderer.executePass(prep, .{ .swapchain = sc }, true);
                try surface.present();

                frames += 1;
                dirty = false;
                if (smoke and frames == 3) {
                    std.debug.print("presented {d} frames at {d}x{d}\n", .{ frames, sc.width, sc.height });
                    return;
                }
            } else dirty = true;
        }

        wio.wait(.{ .timeout_ns = if (drawable and (animating or dirty or smoke)) 8 * std.time.ns_per_ms else null });
    }
}

const L = struct {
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
        const fit = @min(sx, sy);
        return .{
            .scale = @max(fit, 0.1),
            .ox = (width - design_w * fit) * 0.5,
            .oy = (height - design_h * fit) * 0.5,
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
};

const s = struct {
    pub const Vec2 = @Vector(2, f32);
    pub const Vec3 = @Vector(3, f32);
    pub const Vec4 = @Vector(4, f32);

    pub const pi: f32 = 3.14159265359;

    pub inline fn vec2(x: f32, y: f32) Vec2 {
        return .{ x, y };
    }

    pub inline fn vec3(x: f32, y: f32, z_: f32) Vec3 {
        return .{ x, y, z_ };
    }

    pub inline fn vec4(x: f32, y: f32, z_: f32, w: f32) Vec4 {
        return .{ x, y, z_, w };
    }

    pub inline fn splat2(x: f32) Vec2 {
        return @splat(x);
    }

    pub inline fn splat3(x: f32) Vec3 {
        return @splat(x);
    }

    pub inline fn xy(v: Vec4) Vec2 {
        return .{ v[0], v[1] };
    }

    pub inline fn zw(v: Vec4) Vec2 {
        return .{ v[2], v[3] };
    }

    pub inline fn squared(x: f32) f32 {
        return x * x;
    }

    pub inline fn fract(x: anytype) @TypeOf(x) {
        return x - @floor(x);
    }

    pub inline fn clamp(x: f32, lo: f32, hi: f32) f32 {
        return @min(@max(x, lo), hi);
    }

    pub inline fn mix(a: f32, b: f32, t: f32) f32 {
        return a + (b - a) * t;
    }

    pub inline fn mix2(a: Vec2, b: Vec2, t: f32) Vec2 {
        return a + (b - a) * splat2(t);
    }

    pub inline fn mix3(a: Vec3, b: Vec3, t: f32) Vec3 {
        return a + (b - a) * splat3(t);
    }

    pub inline fn step(edge: f32, x: f32) f32 {
        return if (x < edge) 0.0 else 1.0;
    }

    pub inline fn smoothstep(e0: f32, e1: f32, x: f32) f32 {
        const t = clamp((x - e0) / (e1 - e0), 0.0, 1.0);
        return t * t * (3.0 - 2.0 * t);
    }

    pub inline fn dot2(a: Vec2, b: Vec2) f32 {
        return a[0] * b[0] + a[1] * b[1];
    }

    pub inline fn length2(v: Vec2) f32 {
        return @sqrt(dot2(v, v));
    }

    pub inline fn normalize2(v: Vec2) Vec2 {
        return v / splat2(length2(v));
    }

    pub inline fn pow(x: f32, y: f32) f32 {
        return if (x <= 0.0) 0.0 else @exp2(y * @log2(x));
    }

    pub inline fn pow3(v: Vec3, y: f32) Vec3 {
        return .{ pow(v[0], y), pow(v[1], y), pow(v[2], y) };
    }

    pub inline fn cos3(v: Vec3) Vec3 {
        return .{ @cos(v[0]), @cos(v[1]), @cos(v[2]) };
    }

    pub inline fn exp3(v: Vec3) Vec3 {
        return .{ @exp(v[0]), @exp(v[1]), @exp(v[2]) };
    }

    pub fn atan2(y: f32, x: f32) f32 {
        const ax = @abs(x);
        const ay = @abs(y);
        if (ax == 0.0 and ay == 0.0) return 0.0;
        const base = if (ax >= ay) atanUnit(ay / ax) else (pi * 0.5) - atanUnit(ax / ay);
        const q = if (x < 0.0) pi - base else base;
        return if (y < 0.0) -q else q;
    }

    fn atanUnit(z_: f32) f32 {
        // Minimax polynomial for atan(z) on [0, 1], max error < 2e-7 rad.
        const z2 = z_ * z_;
        return z_ * (0.99999933 + z2 * (-0.33329856 + z2 * (0.19946536 + z2 * (-0.13908534 + z2 * (0.09642004 + z2 * (-0.05590989 + z2 * (0.02186123 - 0.00405406 * z2)))))));
    }

    /// Column-major 2D rotation matching `mat2(c, s, -s, c) * p`.
    pub inline fn rotate2(angle: f32, p: Vec2) Vec2 {
        const c = @cos(angle);
        const sn = @sin(angle);
        return .{ c * p[0] - sn * p[1], sn * p[0] + c * p[1] };
    }

    pub fn hash(p_in: Vec2) f32 {
        var p = fract(p_in * vec2(123.34, 456.21));
        p += splat2(dot2(p, p + splat2(45.32)));
        return fract(p[0] * p[1]);
    }

    pub fn noise(p: Vec2) f32 {
        const i = @floor(p);
        var f = fract(p);
        f = f * f * (splat2(3.0) - splat2(2.0) * f);
        const a = hash(i);
        const b = hash(i + vec2(1.0, 0.0));
        const c = hash(i + vec2(0.0, 1.0));
        const d = hash(i + vec2(1.0, 1.0));
        return mix(mix(a, b, f[0]), mix(c, d, f[0]), f[1]);
    }

    pub fn palette(t: f32) Vec3 {
        const phase = splat3(6.28318) * (splat3(t) + vec3(0.0, 0.33, 0.67));
        return splat3(0.5) + splat3(0.5) * cos3(phase);
    }

    pub fn sdRoundBox(p: Vec2, b: Vec2, r: f32) f32 {
        const q = @abs(p) - b + splat2(r);
        return length2(@max(q, splat2(0.0))) + @min(@max(q[0], q[1]), 0.0) - r;
    }
};

const scene_shader = struct {
    const Vec2 = s.Vec2;
    const Vec3 = s.Vec3;
    const Vec4 = s.Vec4;
    const vec2 = s.vec2;
    const vec3 = s.vec3;
    const vec4 = s.vec4;
    const splat2 = s.splat2;
    const splat3 = s.splat3;

    const Img2D = @SpirvType(.{ .image = .{
        .usage = .{ .sampled = f32 },
        .format = .unknown,
        .dim = .@"2d",
        .depth = .not_depth,
        .access = .unknown,
        .arrayed = false,
        .multisampled = false,
    } });
    const Sampler = @SpirvType(.sampler);
    const SampledImg2D = @SpirvType(.{ .sampled_image = Img2D });

    const frame = @extern(*addrspace(.uniform) const L.Frame, .{
        .name = "frame",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
    });

    const bg_img = @extern(*addrspace(.constant) const Img2D, .{
        .name = "bgImg",
        .decoration = .{ .descriptor = .{ .set = 1, .binding = 0 } },
    });

    const bg_smp = @extern(*addrspace(.constant) const Sampler, .{
        .name = "bgSmp",
        .decoration = .{ .descriptor = .{ .set = 1, .binding = 1 } },
    });

    const out_color = @extern(*addrspace(.output) Vec4, .{
        .name = "outColor",
        .decoration = .{ .location = 0 },
    });

    const col_yellow = vec3(0.953, 0.992, 0.165); // electric acid yellow #F3FD2A
    const col_yellow_hi = vec3(0.980, 1.000, 0.255);
    const col_cream = vec3(0.992, 0.945, 0.773); // warm ivory #FDF1C5
    const col_cream_hi = vec3(1.000, 0.972, 0.855);

    inline fn sampleBgUv(uv: Vec2) Vec3 {
        const tex = asm volatile (
            \\%img = OpLoad %Img %bg_img
            \\%smp = OpLoad %Smp %bg_smp
            \\%comb = OpSampledImage %SImg %img %smp
            \\%ret = OpImageSampleImplicitLod %Res %comb %uv
            : [ret] "" (-> Vec4),
            : [Img] "t" (Img2D),
              [bg_img] "" (bg_img),
              [Smp] "t" (Sampler),
              [bg_smp] "" (bg_smp),
              [SImg] "t" (SampledImg2D),
              [Res] "t" (Vec4),
              [uv] "" (uv),
        );
        return vec3(tex[0], tex[1], tex[2]);
    }

    inline fn sampleBackdrop(dp: Vec2) Vec3 {
        const ui_scale = @max(frame.viewport[2], 0.35);
        const uv = (s.xy(frame.origin) + dp * splat2(ui_scale)) / s.xy(frame.viewport);
        return sampleBgUv(uv);
    }

    /// 9-tap dual-ring hardware-filtered frosted Gaussian blur of the backdrop texture.
    fn sampleBlurredBackdrop(dp: Vec2, radius: f32) Vec3 {
        if (radius <= 0.35) return sampleBackdrop(dp);
        const r1 = radius * 0.48;
        const r2 = radius;
        var acc = sampleBackdrop(dp) * splat3(0.24);
        // Inner 4 diagonal taps
        acc += sampleBackdrop(dp + vec2(r1, r1)) * splat3(0.11);
        acc += sampleBackdrop(dp + vec2(-r1, r1)) * splat3(0.11);
        acc += sampleBackdrop(dp + vec2(r1, -r1)) * splat3(0.11);
        acc += sampleBackdrop(dp + vec2(-r1, -r1)) * splat3(0.11);
        // Outer 4 cardinal taps
        acc += sampleBackdrop(dp + vec2(r2, 0.0)) * splat3(0.08);
        acc += sampleBackdrop(dp + vec2(-r2, 0.0)) * splat3(0.08);
        acc += sampleBackdrop(dp + vec2(0.0, r2)) * splat3(0.08);
        acc += sampleBackdrop(dp + vec2(0.0, -r2)) * splat3(0.08);
        return acc;
    }

    inline fn boxSdf(p: Vec2, b: L.Box) f32 {
        return s.sdRoundBox(p - vec2(b.cx(), b.cy()), vec2(b.w * 0.5, b.h * 0.5), b.r);
    }

    /// Exact analytic outward normal of a rounded rectangle.
    fn boxNormal(p: Vec2, b: L.Box) Vec2 {
        const rel = p - vec2(b.cx(), b.cy());
        const sx: f32 = if (rel[0] < 0.0) -1.0 else 1.0;
        const sy: f32 = if (rel[1] < 0.0) -1.0 else 1.0;
        const qx = @abs(rel[0]) - (b.w * 0.5 - b.r);
        const qy = @abs(rel[1]) - (b.h * 0.5 - b.r);
        if (qx > 0.0 and qy > 0.0) {
            const inv = 1.0 / @max(@sqrt(qx * qx + qy * qy), 1e-5);
            return vec2(sx * qx * inv, sy * qy * inv);
        }
        if (qx > qy) return vec2(sx, 0.0);
        return vec2(0.0, sy);
    }

    const GlassStyle = struct {
        bevel: f32,
        refract: f32,
        dispersion: f32,
        blur: f32,
        smoke: f32,
        rim_boost: f32,
    };

    /// Physically-inspired curved Liquid Glass compositor sampling the live backdrop texture.
    fn compositeLiquidGlass(bg: Vec3, dp: Vec2, b: L.Box, st: GlassStyle) Vec3 {
        const ui_scale = @max(frame.viewport[2], 0.35);
        const aa = 0.80 / ui_scale;
        const d = boxSdf(dp, b);
        const inside = 1.0 - s.smoothstep(-aa, aa, d);

        // Soft contact + elevation shadow outside the glass.
        const sd = boxSdf(dp - vec2(0.0, 12.0), b);
        const shadow_far = @exp(-@max(0.0, sd) / 26.0) * 0.66;
        const shadow_contact = @exp(-@max(0.0, d) / 6.0) * 0.32;
        const out = bg * splat3(1.0 - @min(0.88, shadow_far + shadow_contact) * (1.0 - inside));

        if (inside <= 0.0005) {
            return out + splat3(@exp(-@max(0.0, d) / 1.15) * 0.08 * st.rim_boost);
        }

        const frost_ctrl = frame.pointer[2];
        const clarity_pulse = frame.pointer[3];
        const edge = @max(-d, 0.0);
        const bevel = @min(st.bevel, @min(b.w, b.h) * 0.44);

        // Smooth zero-derivative bevel curve (1 at outer rim, 0 at inner bevel edge -> zero crease).
        const t_bevel = s.clamp(1.0 - edge / bevel, 0.0, 1.0);
        const curve = t_bevel * t_bevel * (3.0 - 2.0 * t_bevel);
        const steep = s.pow(t_bevel, 2.8);
        const n = boxNormal(dp, b);

        // Hardware texture refraction + 9-tap frosted blur + R/G/B chromatic bevel dispersion.
        const bend_len = st.refract * (0.88 + 0.32 * clarity_pulse) * curve;
        const base_sample = dp - n * splat2(bend_len);
        const blur_r = (st.blur * (0.55 + 1.05 * frost_ctrl)) * (1.0 - 0.60 * steep);

        var refracted = sampleBlurredBackdrop(base_sample, blur_r);
        if (steep > 0.08) {
            const disp = st.dispersion * steep * (0.75 + 0.45 * (1.0 - frost_ctrl));
            const r_col = sampleBackdrop(base_sample - n * splat2(disp));
            const b_col = sampleBackdrop(base_sample + n * splat2(disp));
            refracted = s.mix3(refracted, vec3(r_col[0], refracted[1], b_col[2]), steep * 0.84);
        }

        // Smoked optical glass absorption: deep obsidian glass transmitting bright silver highlights.
        const luma = refracted[0] * 0.299 + refracted[1] * 0.587 + refracted[2] * 0.114;
        const dark_base = vec3(0.022, 0.024, 0.029);
        const trans = 1.0 - st.smoke * (0.88 - 0.36 * s.smoothstep(0.14, 0.84, luma));
        var glass = s.mix3(dark_base, refracted * vec3(0.95, 0.97, 1.02), trans);
        glass = s.mix3(glass, vec3(0.12, 0.13, 0.16) + refracted * splat3(0.54), frost_ctrl * 0.24);

        // Prismatic bevel caustic where bright sculptural light bends across the curved lip.
        const caustic = s.smoothstep(0.08, 0.62, luma) * steep;
        const prism = s.mix3(
            vec3(0.28, 0.50, 1.00),
            vec3(1.00, 0.78, 0.40),
            s.smoothstep(-0.6, 0.6, n[0] - n[1] * 0.5),
        );
        glass += prism * splat3(caustic * 0.54 * st.rim_boost);

        // Razor-sharp studio Fresnel specular rim + pointer grazing reflection.
        const key_dir = s.normalize2(vec2(-0.62, -0.78));
        const fill_dir = s.normalize2(vec2(0.58, 0.81));
        const ptr_pos = s.xy(frame.pointer);
        const to_ptr = ptr_pos - dp;
        const ptr_dist = s.length2(to_ptr);
        const ptr_dir = to_ptr / splat2(@max(ptr_dist, 1.0));
        const ptr_fall = @exp(-ptr_dist / 220.0);

        const ndot_key = @max(s.dot2(n, key_dir), 0.0);
        const ndot_fill = @max(s.dot2(n, fill_dir), 0.0);
        const ndot_ptr = @max(s.dot2(n, ptr_dir), 0.0) * ptr_fall;

        const crisp_border = @exp(-edge / (0.90 / ui_scale));
        const inner_lip = @exp(-@abs(edge - 2.3) / 1.8) * (0.06 + 0.14 * luma);
        const broad_fresnel = @exp(-edge / 8.5) * (0.018 + 0.075 * ndot_key + 0.045 * ndot_fill);

        const rim_intensity = (0.14 +
            0.56 * s.pow(ndot_key, 1.7) +
            0.34 * s.pow(ndot_fill, 2.0) +
            0.38 * ndot_ptr +
            0.36 * luma) * st.rim_boost;

        const rim_col = s.mix3(vec3(0.84, 0.90, 1.00), vec3(1.00, 0.98, 0.94), ndot_key);
        glass += rim_col * splat3(crisp_border * rim_intensity);
        glass += vec3(0.76, 0.84, 1.00) * splat3(inner_lip * st.rim_boost);
        glass += vec3(0.90, 0.94, 1.00) * splat3(broad_fresnel * st.rim_boost);

        const local_uv = (dp - vec2(b.x, b.y)) / vec2(b.w, b.h);
        const sheen = @exp(-12.0 * s.squared((local_uv[0] * 0.65 + local_uv[1] * 0.85) - 0.16)) * 0.028;
        glass += vec3(0.92, 0.96, 1.00) * splat3(sheen);

        if (ptr_pos[0] > -500.0) {
            glass += vec3(0.88, 0.93, 1.00) * splat3(@exp(-ptr_dist / 120.0) * 0.036);
        }

        return s.mix3(out, glass, inside);
    }

    fn compositeDarkGlassPill(base: Vec3, dp: Vec2, b: L.Box, aa: f32, hover: f32, press: f32, alpha_tint: f32, rim_scale: f32) Vec3 {
        const d = boxSdf(dp, b);
        if (d > 3.0) return base;
        const m = 1.0 - s.smoothstep(-aa, aa, d);
        if (m <= 0.0005) return base;

        const edge = @max(-d, 0.0);
        const n = boxNormal(dp, b);
        const top_lit = @max(s.dot2(n, s.normalize2(vec2(-0.35, -0.93))), 0.0);
        const bot_lit = @max(s.dot2(n, s.normalize2(vec2(0.30, 0.95))), 0.0);

        const well_col = base * splat3(0.72 + 0.12 * hover) + vec3(0.115, 0.120, 0.132) * splat3(alpha_tint + 0.34 * hover + 0.45 * press);
        const rim = @exp(-edge / 1.05) * (0.10 + 0.30 * top_lit + 0.12 * bot_lit + 0.30 * hover + 0.30 * press) * rim_scale;
        return s.mix3(base, well_col + vec3(0.88, 0.92, 1.00) * splat3(rim), m);
    }

    fn compositeSolidPill(base: Vec3, dp: Vec2, b: L.Box, aa: f32, c_top: Vec3, c_bot: Vec3, hover: f32, press: f32, shadow_amt: f32) Vec3 {
        const d = boxSdf(dp, b);
        if (d > 14.0) return base;

        var out = base;
        if (shadow_amt > 0.0) {
            const sd = boxSdf(dp - vec2(0.0, 3.0), b);
            out *= splat3(1.0 - @exp(-@max(0.0, sd) / 7.0) * shadow_amt);
        }

        const m = 1.0 - s.smoothstep(-aa, aa, d);
        if (m <= 0.0005) return out;

        const ty = s.clamp((dp[1] - b.y) / @max(b.h, 1.0), 0.0, 1.0);
        var fill = s.mix3(c_top, c_bot, ty) * splat3(1.0 + 0.06 * hover - 0.08 * press);
        const edge = @max(-d, 0.0);
        const n = boxNormal(dp, b);
        fill += splat3(@exp(-edge / 1.05) * (0.08 + 0.20 * @max(-n[1], 0.0)));
        return s.mix3(out, fill, m);
    }

    // ---- O(1) Card-specific interior glass details ------------------------------

    fn drawCalcDetails(col_in: Vec3, dp: Vec2, aa: f32) Vec3 {
        var col = col_in;
        const b = L.calc_card;

        if (dp[0] >= b.x + 14.0 and dp[0] <= b.right() - 14.0 and @abs(dp[1] - (b.y + 66.0)) < 3.0) {
            col += vec3(0.85, 0.90, 1.0) * splat3(@exp(-@abs(dp[1] - (b.y + 66.0)) * 2.4) * 0.13);
        }

        col = compositeSolidPill(col, dp, L.usd_pill, aa, col_yellow_hi, col_yellow, frame.stat[3], 0.0, 0.16);

        if (dp[1] >= b.y + 70.0 and dp[1] <= b.y + 106.0) {
            const idx_f = @floor((dp[0] - (b.x + 14.0)) / 50.0);
            if (idx_f >= 0.0 and idx_f < 5.0) {
                const ii: i32 = @intFromFloat(idx_f);
                const active_preset: i32 = @intFromFloat(@round(frame.calc[0]));
                const hover_preset: i32 = @intFromFloat(@round(frame.calc[3]));
                const pb = L.calcPresetBox(@intCast(ii));
                if (ii == active_preset) {
                    col = compositeSolidPill(col, dp, pb, aa, col_yellow_hi, col_yellow, if (ii == hover_preset) 1.0 else 0.0, 0.0, 0.20);
                } else if (ii == hover_preset) {
                    col = compositeDarkGlassPill(col, dp, pb, aa, 0.8, 0.0, 0.85, 0.85);
                }
            }
        }

        if (dp[1] >= b.y + 108.0 and dp[1] <= b.bottom() - 8.0) {
            const cf = @floor((dp[0] - (b.x + 12.0)) / 62.0);
            const rf = @floor((dp[1] - (b.y + 110.0)) / 62.0);
            if (cf >= 0.0 and cf < 4.0 and rf >= 0.0 and rf < 4.0) {
                const ci: u32 = @intFromFloat(cf);
                const ri: u32 = @intFromFloat(rf);
                const key_idx: u32 = if (ci == 3 and ri >= 2) 11 else if (ri < 3) ri * 4 + ci else 12 + ci;
                const ii: i32 = @intCast(key_idx);
                const kb = L.calcKeyBox(key_idx);
                const hover_key: i32 = @intFromFloat(@round(frame.calc[1]));
                const press_key: i32 = @intFromFloat(@round(frame.calc[2]));
                const hov: f32 = if (ii == hover_key) 1.0 else 0.0;
                const prs: f32 = if (ii == press_key) 1.0 else 0.0;

                if (key_idx == 11) {
                    col = compositeSolidPill(col, dp, kb, aa, col_yellow_hi, col_yellow, hov, prs, 0.24);
                } else if (key_idx == 3 or key_idx == 7 or key_idx == 12) {
                    col = compositeSolidPill(col, dp, kb, aa, col_cream_hi, col_cream, hov, prs, 0.22);
                } else {
                    col = compositeDarkGlassPill(col, dp, kb, aa, hov, prs, 0.88, 0.62 + 0.55 * hov);
                }
            }
        }

        return col;
    }

    inline fn chartPt(idx: i32) f32 {
        return switch (idx) {
            0 => frame.chart_pts_0[0],
            1 => frame.chart_pts_0[1],
            2 => frame.chart_pts_0[2],
            3 => frame.chart_pts_0[3],
            4 => frame.chart_pts_1[0],
            else => frame.chart_pts_1[1],
        };
    }

    fn evalChartY(x: f32) f32 {
        const x0 = L.chart_card.x + 56.0;
        const span: f32 = 186.0;
        const u = s.clamp((x - x0) / span * 5.0, 0.0, 5.0);
        const i_raw: i32 = @intFromFloat(@floor(u));
        const idx: i32 = if (i_raw > 4) 4 else i_raw;
        const t = u - @as(f32, @floatFromInt(idx));
        const p0 = chartPt(if (idx > 0) idx - 1 else 0);
        const p1 = chartPt(idx);
        const p2 = chartPt(idx + 1);
        const p3 = chartPt(if (idx + 2 < 6) idx + 2 else 5);
        const t2 = t * t;
        const t3 = t2 * t;
        const v = 0.5 * ((2.0 * p1) +
            (-p0 + p2) * t +
            (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 +
            (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3);
        return L.chartValueY(v);
    }

    fn drawChartCard(col_in: Vec3, dp: Vec2, aa: f32) Vec3 {
        var col = col_in;
        const b = L.chart_card;
        const d = boxSdf(dp, b);
        if (d > 80.0) return col;

        const sd = boxSdf(dp - vec2(0.0, 12.0), b);
        const sh = @exp(-@max(0.0, sd) / 24.0) * 0.64;
        const inside = 1.0 - s.smoothstep(-aa, aa, d);
        col *= splat3(1.0 - sh * (1.0 - inside));
        if (inside <= 0.0005) return col;

        const ty = s.clamp((dp[1] - b.y) / b.h, 0.0, 1.0);
        var card = s.mix3(col_yellow_hi, vec3(0.925, 0.965, 0.115), ty);
        const edge = @max(-d, 0.0);
        const n = boxNormal(dp, b);
        card += splat3(@exp(-edge / 1.4) * (0.26 * @max(-n[1] - n[0] * 0.35, 0.0)));

        const active_m = frame.chart[1];
        const active_v = frame.chart[2];
        const mx = L.chart_card.x + 56.0 + active_m * (186.0 / 5.0);
        const my = L.chartValueY(active_v);
        const col_box = L.Box{
            .x = mx - 14.0,
            .y = my - 30.0,
            .w = 28.0,
            .h = (b.y + 196.0) - (my - 30.0),
            .r = 6.0,
        };
        const cd = boxSdf(dp, col_box);
        if (cd < aa) {
            const cm = 1.0 - s.smoothstep(-aa, aa, cd);
            const fade = s.clamp((dp[1] - col_box.y) / @max(col_box.h, 1.0), 0.0, 1.0);
            card = s.mix3(card, s.mix3(vec3(0.64, 0.68, 0.16), card, fade * 0.92), cm * 0.72);
        }

        // Silky analytic anti-aliased Catmull-Rom spline curve.
        const x_start = L.chart_card.x + 52.0;
        const x_end = L.chart_card.x + 246.0;
        if (dp[0] >= x_start - 2.0 and dp[0] <= x_end + 2.0 and dp[1] >= b.y + 72.0 and dp[1] <= b.y + 206.0) {
            const cy = evalChartY(dp[0]);
            const slope = (evalChartY(dp[0] + 1.0) - evalChartY(dp[0] - 1.0)) * 0.5;
            const perp_dist = @abs(dp[1] - cy) / @sqrt(1.0 + slope * slope);
            const cap_x = @max(x_start - dp[0], dp[0] - x_end);
            const line_d = @max(perp_dist, cap_x);
            const line_m = 1.0 - s.smoothstep(0.75 - aa * 0.5, 0.75 + aa * 0.85, line_d);
            card = s.mix3(card, vec3(0.06, 0.065, 0.08), line_m);
        }

        const dot_d = s.length2(dp - vec2(mx, my)) - 5.4;
        if (dot_d < aa + 1.0) {
            card = s.mix3(card, vec3(0.06, 0.065, 0.08), 1.0 - s.smoothstep(-aa, aa, dot_d));
        }

        const active_range: u32 = @intFromFloat(@max(0.0, @min(4.0, @round(frame.chart[0]))));
        card = compositeSolidPill(card, dp, L.chartRangeBox(active_range), aa, vec3(1.0, 1.0, 1.0), vec3(0.97, 0.97, 0.97), 0.0, 0.0, 0.08);
        card = compositeSolidPill(card, dp, L.chart_date_pill, aa, vec3(1.0, 1.0, 1.0), vec3(0.97, 0.97, 0.97), 0.0, 0.0, 0.08);

        const tip = L.chartTooltipBox(active_m, active_v);
        const tip_d = boxSdf(dp, tip);
        const notch_p = dp - vec2(tip.cx(), tip.bottom() + 2.0);
        const notch_d = @max(@abs(notch_p[0]) + notch_p[1] * 1.15 - 4.5, -notch_p[1] - 3.5);
        const full_tip_d = @min(tip_d, notch_d);
        if (full_tip_d < 14.0) {
            card *= splat3(1.0 - @exp(-@max(0.0, full_tip_d) / 6.0) * 0.14);
            card = s.mix3(card, vec3(1.0, 1.0, 1.0), 1.0 - s.smoothstep(-aa, aa, full_tip_d));
        }

        return s.mix3(col, card, inside);
    }

    fn drawCalDetails(col_in: Vec3, dp: Vec2, aa: f32) Vec3 {
        var col = col_in;
        const b = L.cal_card;
        const cf = @floor((dp[0] - (b.x + 10.5)) / 35.0);
        const rf = @floor((dp[1] - (b.y + 90.5)) / 35.0);
        if (cf >= 0.0 and cf < 7.0 and rf >= 0.0 and rf < 5.0) {
            const slot: i32 = @as(i32, @intFromFloat(rf)) * 7 + @as(i32, @intFromFloat(cf));
            const day: i32 = slot - @as(i32, L.cal_start_col) + 1;
            if (day >= 1 and day <= @as(i32, L.cal_days_count)) {
                const db = L.calDayBox(@intCast(day));
                const sel_a: i32 = @intFromFloat(@round(frame.cal[0]));
                const sel_b: i32 = @intFromFloat(@round(frame.cal[1]));
                const hov_d: i32 = @intFromFloat(@round(frame.cal[2]));
                if (day == sel_a or day == sel_b) {
                    col = compositeSolidPill(col, dp, db, aa, col_yellow_hi, col_yellow, if (day == hov_d) 1.0 else 0.0, 0.0, 0.25);
                } else {
                    const hov: f32 = if (day == hov_d) 1.0 else 0.0;
                    col = compositeDarkGlassPill(col, dp, db, aa, hov, 0.0, 0.28, 0.22 + 0.78 * hov);
                }
            }
        }
        return col;
    }

    inline fn barIncome(idx: u32) f32 {
        return switch (idx) {
            0 => frame.bar_income_0[0],
            1 => frame.bar_income_0[1],
            2 => frame.bar_income_0[2],
            3 => frame.bar_income_0[3],
            4 => frame.bar_income_1[0],
            else => frame.bar_income_1[1],
        };
    }

    inline fn barSpend(idx: u32) f32 {
        return switch (idx) {
            0 => frame.bar_spend_0[0],
            1 => frame.bar_spend_0[1],
            2 => frame.bar_spend_0[2],
            3 => frame.bar_spend_0[3],
            4 => frame.bar_spend_1[0],
            else => frame.bar_spend_1[1],
        };
    }

    fn drawStatDetails(col_in: Vec3, dp: Vec2, aa: f32) Vec3 {
        var col = col_in;
        const b = L.stat_card;

        const active_range: u32 = @intFromFloat(@max(0.0, @min(4.0, @round(frame.stat[0]))));
        col = compositeDarkGlassPill(col, dp, L.statRangeBox(active_range), aa, 0.25, 0.0, 0.72, 0.85);

        const active_bar: i32 = @intFromFloat(@round(frame.stat[1]));
        const hover_bar: i32 = @intFromFloat(@round(frame.stat[2]));
        const full_h = L.stat_bar_bot - L.stat_bar_top;

        if (dp[1] >= L.stat_bar_top - 4.0 and dp[1] <= L.stat_bar_bot + 12.0) {
            const cf = @floor((dp[0] - (b.x + 11.0)) / (L.stat_bar_w + L.stat_bar_gap));
            if (cf >= 0.0 and cf < 6.0) {
                const idx: u32 = @intFromFloat(cf);
                const ii: i32 = @intCast(idx);
                const col_box = L.statBarColumnBox(idx);
                const inc_h = @max(22.0, full_h * barIncome(idx));
                const sp_h = @max(22.0, full_h * barSpend(idx));
                const hov: f32 = if (ii == hover_bar) 1.0 else 0.0;

                if (ii != active_bar) {
                    const spend_box = L.Box{
                        .x = col_box.x,
                        .y = L.stat_bar_bot - sp_h,
                        .w = col_box.w,
                        .h = sp_h,
                        .r = col_box.w * 0.5,
                    };
                    const sd = boxSdf(dp, spend_box);
                    if (sd < aa) {
                        const sm = 1.0 - s.smoothstep(-aa, aa, sd);
                        const edge = @max(-sd, 0.0);
                        const ty = s.clamp((dp[1] - spend_box.y) / @max(spend_box.h, 1.0), 0.0, 1.0);
                        var sp_col = col * splat3(0.54) + s.mix3(vec3(0.28, 0.29, 0.32), vec3(0.075, 0.080, 0.090), ty);
                        sp_col += vec3(0.85, 0.90, 1.0) * splat3(@exp(-edge / 1.1) * (0.14 + 0.16 * hov));
                        col = s.mix3(col, sp_col, sm * 0.90);
                    }
                }

                const inc_box = if (ii == active_bar)
                    L.Box{ .x = col_box.x, .y = L.stat_bar_top + 4.0, .w = col_box.w, .h = full_h - 4.0, .r = col_box.w * 0.5 }
                else
                    L.Box{ .x = col_box.x, .y = L.stat_bar_top + 4.0, .w = col_box.w, .h = inc_h, .r = col_box.w * 0.5 };

                if (ii == active_bar) {
                    col = compositeSolidPill(col, dp, inc_box, aa, vec3(1.0, 1.0, 1.0), vec3(0.95, 0.96, 0.98), hov, 0.0, 0.28);
                } else if (idx == 1 or idx == 2) {
                    col = compositeSolidPill(col, dp, inc_box, aa, col_cream_hi, col_cream, hov, 0.0, 0.22);
                } else {
                    col = compositeSolidPill(col, dp, inc_box, aa, col_yellow_hi, col_yellow, hov, 0.0, 0.22);
                }

                if (ii != active_bar) {
                    const badge = L.Box{
                        .x = col_box.cx() - 16.0,
                        .y = L.stat_bar_top + 4.0 + inc_h - 8.0,
                        .w = 32.0,
                        .h = 15.0,
                        .r = 7.5,
                    };
                    const bd = boxSdf(dp, badge);
                    if (bd < 6.0) {
                        col *= splat3(1.0 - @exp(-@max(0.0, bd) / 3.5) * 0.36);
                        const bm = 1.0 - s.smoothstep(-aa, aa, bd);
                        const edge = @max(-bd, 0.0);
                        var pill = col * splat3(0.22) + vec3(0.045, 0.050, 0.060);
                        pill += vec3(0.88, 0.92, 1.0) * splat3(@exp(-edge / 0.95) * 0.34);
                        col = s.mix3(col, pill, bm);
                    }
                }
            }
        }

        const tip = L.statTooltipBox(@intCast(@max(active_bar, 0)));
        const td = boxSdf(dp, tip);
        if (td < 8.0) {
            col *= splat3(1.0 - @exp(-@max(0.0, td) / 5.0) * 0.42);
            const tm = 1.0 - s.smoothstep(-aa, aa, td);
            const edge = @max(-td, 0.0);
            var pill = col * splat3(0.20) + vec3(0.045, 0.050, 0.060);
            pill += vec3(0.90, 0.94, 1.0) * splat3(@exp(-edge / 0.95) * 0.38);
            col = s.mix3(col, pill, tm);
        }

        col = compositeDarkGlassPill(col, dp, L.stat_legend_pill, aa, 0.12, 0.0, 0.65, 0.72);
        return col;
    }

    fn drawSliderDetails(col_in: Vec3, dp: Vec2, aa: f32) Vec3 {
        var col = col_in;
        const b = L.slider_card;
        const progress = s.clamp(frame.slider[0], 0.0, 1.0);
        const knob = L.sliderKnobBox(progress);

        if (progress > 0.01) {
            const trail = L.Box{
                .x = b.x + 6.0,
                .y = b.y + 6.0,
                .w = (knob.cx() - (b.x + 6.0)) + knob.r,
                .h = b.h - 12.0,
                .r = (b.h - 12.0) * 0.5,
            };
            const td = boxSdf(dp, trail);
            if (td < aa) {
                col = s.mix3(col, col * splat3(0.5) + col_yellow * splat3(0.28 * progress), 1.0 - s.smoothstep(-aa, aa, td));
            }
        }

        return compositeSolidPill(col, dp, knob, aa, vec3(1.0, 1.0, 1.0), vec3(0.93, 0.94, 0.96), frame.slider[1], frame.slider[2], 0.36);
    }

    fn fragment() callconv(.{ .spirv_fragment = .{} }) void {
        const frag_xy = s.xy(std.spirv.frag_coord);
        const ui_scale = @max(frame.viewport[2], 0.35);
        const aa = 0.80 / ui_scale;
        const dp = (frag_xy - s.xy(frame.origin)) / splat2(ui_scale);

        var col = sampleBgUv(frag_xy / s.xy(frame.viewport));

        const d_calc = boxSdf(dp, L.calc_card);
        const d_cal = boxSdf(dp, L.cal_card);
        const d_stat = boxSdf(dp, L.stat_card);
        const d_slider = boxSdf(dp, L.slider_card);

        var best_d = d_calc;
        var best_id: u32 = 0;
        if (d_cal < best_d) {
            best_d = d_cal;
            best_id = 1;
        }
        if (d_stat < best_d) {
            best_d = d_stat;
            best_id = 2;
        }
        if (d_slider < best_d) {
            best_d = d_slider;
            best_id = 3;
        }

        if (best_d < 84.0) {
            const card_box = switch (best_id) {
                0 => L.calc_card,
                1 => L.cal_card,
                2 => L.stat_card,
                else => L.slider_card,
            };
            const style: GlassStyle = switch (best_id) {
                0 => .{ .bevel = 22.0, .refract = 22.0, .dispersion = 5.4, .blur = 8.4, .smoke = 0.68, .rim_boost = 1.04 },
                1 => .{ .bevel = 20.0, .refract = 24.0, .dispersion = 5.6, .blur = 7.4, .smoke = 0.42, .rim_boost = 1.06 },
                2 => .{ .bevel = 22.0, .refract = 24.0, .dispersion = 6.4, .blur = 8.8, .smoke = 0.66, .rim_boost = 1.12 },
                else => .{ .bevel = 16.0, .refract = 18.0, .dispersion = 4.4, .blur = 7.2, .smoke = 0.64, .rim_boost = 1.02 },
            };
            col = compositeLiquidGlass(col, dp, card_box, style);
            if (best_d < 2.0) {
                col = switch (best_id) {
                    0 => drawCalcDetails(col, dp, aa),
                    1 => drawCalDetails(col, dp, aa),
                    2 => drawStatDetails(col, dp, aa),
                    else => drawSliderDetails(col, dp, aa),
                };
            }
        }

        col = drawChartCard(col, dp, aa);

        col += splat3((s.hash(frag_xy) - 0.5) * 0.008);
        const out = @max(@min(col, splat3(1.0)), splat3(0.0));
        out_color.* = vec4(out[0], out[1], out[2], 1.0);
    }
};

const backdrop_shader = struct {
    const Vec2 = s.Vec2;
    const Vec3 = s.Vec3;
    const Vec4 = s.Vec4;
    const vec2 = s.vec2;
    const vec3 = s.vec3;
    const vec4 = s.vec4;
    const splat2 = s.splat2;
    const splat3 = s.splat3;

    const frame = @extern(*addrspace(.uniform) const L.Frame, .{
        .name = "frame",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
    });

    const out_color = @extern(*addrspace(.output) Vec4, .{
        .name = "outColor",
        .decoration = .{ .location = 0 },
    });

    fn blendRibbon(
        base: Vec3,
        d: f32,
        half_w: f32,
        lit_side: f32,
        peak_bright: f32,
        mid_bright: f32,
        shadow_width: f32,
        shadow_strength: f32,
    ) Vec3 {
        const dist_out = @abs(d) - half_w;
        if (dist_out > shadow_width * 4.5) return base;

        const sh_side: f32 = if (d * lit_side < 0.0) 1.0 else 0.45;
        const sh = @exp(-@max(0.0, dist_out) / shadow_width) * shadow_strength * sh_side;
        var out = base * splat3(1.0 - sh);

        const edge_aa: f32 = 0.0045;
        if (dist_out > edge_aa) return out;
        const mask = 1.0 - s.smoothstep(-edge_aa, edge_aa, dist_out);

        const t = s.clamp((d / half_w) * lit_side, -1.0, 1.0);
        const arch = @sqrt(@max(0.0, 1.0 - t * t * 0.72));
        const lit_ramp = s.smoothstep(-0.75, 0.92, t);
        const spec_ridge = @exp(-s.squared((t - 0.72) * 3.6));
        const rim_sheen = @exp(-s.squared((t - 0.96) * 11.0));
        const back_rim = @exp(-s.squared((t + 0.92) * 9.0)) * 0.14;

        const shade = 0.020 +
            mid_bright * arch * (0.28 + 0.72 * lit_ramp) +
            peak_bright * (0.58 * spec_ridge + 0.48 * rim_sheen) +
            peak_bright * back_rim;

        const ribbon_col = vec3(shade * 0.985, shade * 0.995, shade * 1.015);
        out = s.mix3(out, ribbon_col, mask);
        return out;
    }

    fn fragment() callconv(.{ .spirv_fragment = .{} }) void {
        const frag_xy = s.xy(std.spirv.frag_coord);
        const ui_scale = @max(frame.viewport[2], 0.35);
        const dp = (frag_xy - s.xy(frame.origin)) / splat2(ui_scale);

        const par = s.zw(frame.origin);
        const ux = dp[0] / L.design_w;
        const vy = dp[1] / L.design_h;

        var col = s.mix3(
            vec3(0.020, 0.022, 0.026),
            vec3(0.044, 0.047, 0.053),
            s.smoothstep(0.95, 0.05, vy) * 0.65,
        );

        // Layer 1: Far right vertical obsidian-satin fins behind Statistic Overview's right bevel.
        {
            const u = ux + par[0] * 0.008;
            const v = vy + par[1] * 0.008;
            col = blendRibbon(col, u - (0.94 - 0.09 * @sin(v * 2.5 - 0.2)), 0.082, -1.0, 0.22, 0.09, 0.08, 0.55);
            col = blendRibbon(col, u - (0.86 - 0.08 * @sin(v * 2.7 + 0.3)), 0.068, -1.0, 0.48, 0.15, 0.08, 0.60);
        }

        // Layer 2: Upper-left deep matte charcoal sweep behind Calculator top.
        {
            const u = ux + par[0] * 0.012;
            const v = vy + par[1] * 0.012;
            const c = (v - 0.16) - 0.22 * @sin((u - 0.06) * 2.4) + 0.11 * u;
            col = blendRibbon(col, c, 0.140, 1.0, 0.20, 0.08, 0.10, 0.62);
        }

        // Layer 3: Upper-center luminous silver crest peeking above yellow chart
        // and grazing the top-right curve of Statistic Overview.
        {
            const u = ux + par[0] * 0.018;
            const v = vy + par[1] * 0.018;
            const arc = v - (-0.09 + 0.42 * u * u + 0.04 * u);
            const along = s.smoothstep(0.10, 0.34, u) * (1.0 - s.smoothstep(0.84, 1.06, u));
            col = blendRibbon(col, arc, 0.108, -1.0, 0.90 * along + 0.12, 0.24 * along + 0.04, 0.10, 0.72);
        }

        // Layer 4: Hero diagonal silky silver ribbon sweeping behind Calendar rows 2..4.
        {
            const u = ux + par[0] * 0.024;
            const v = vy + par[1] * 0.024;
            const dx = u - 0.54;
            const dy = v - 0.68;
            const diag = (dy + dx * 0.74) + 0.09 * @sin(dx * 4.0 + 0.25);
            const span = s.smoothstep(0.22, 0.44, u) * (1.0 - s.smoothstep(0.70, 0.92, u));
            col = blendRibbon(col, diag, 0.084, -1.0, 0.88 * span + 0.06, 0.28 * span + 0.04, 0.09, 0.70);
        }

        // Layer 5: Dramatic lower-left sweeping silver-white architectural lip curving
        // under the Calculator & Calendar.
        {
            const u = ux + par[0] * 0.030;
            const v = vy + par[1] * 0.030;
            const q = vec2(u - 0.46, (v - 0.25) * 1.18);
            const lip_d = s.length2(q) - 0.62;
            const arc_mask = s.smoothstep(0.34, 0.66, v) * (1.0 - s.smoothstep(0.46, 0.76, u));
            col = blendRibbon(col, lip_d, 0.072, 1.0, 0.88 * arc_mask + 0.08, 0.26 * arc_mask + 0.04, 0.09, 0.76);
        }

        // Layer 6: Foreground velvety obsidian curls framing top-left & bottom-right.
        {
            const u = ux + par[0] * 0.034;
            const v = vy + par[1] * 0.034;
            col = blendRibbon(col, (u * 0.82 + v * 0.62) - 0.24, 0.16, 1.0, 0.15, 0.04, 0.09, 0.68);
            col = blendRibbon(col, ((1.0 - u) * 0.75 + (1.0 - v) * 0.85) - 0.22, 0.15, -1.0, 0.13, 0.04, 0.09, 0.65);
        }

        const vig = vec2(ux - 0.5, vy - 0.5);
        col *= splat3(1.0 - 0.36 * s.dot2(vig, vig));
        const out = @max(@min(col, splat3(1.0)), splat3(0.0));
        out_color.* = vec4(out[0], out[1], out[2], 1.0);
    }
};

comptime {
    if (shader_stage == 1) @export(&scene_shader.fragment, .{ .name = "main" });
    if (shader_stage == 2) @export(&backdrop_shader.fragment, .{ .name = "main" });
}
