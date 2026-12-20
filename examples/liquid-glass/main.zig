//! Realistic Liquid Glass UI showcase in pure Zig.
//! Pass 1: Pure-Zig SPIR-V fullscreen shader renders the studio-lit sculptural
//!         monochrome folded-ribbon backdrop and physically-inspired Liquid Glass
//!         cards, buttons, capsules, dispersion bevels, frosted blur, and rims.
//! Pass 2: `zer0.renderer.GpuRenderer` + `TextEngine` composites crisp multi-weight
//!         typography, smooth spline chart geometry, and geometric icons on top.
const std = @import("std");
const z = @import("zer0");
const wio = @import("wio");
const L = @import("layout");

const vk = z.renderer.vulkan;
const gpu = z.gpu;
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
    px: z.Spring = .{},
    py: z.Spring = .{},
    frost: z.Spring = .{ .value = 0.22, .target = 0.22 },
    pulse: z.Spring = .{},
    slide: z.Spring = .{},
    chart_month_s: z.Spring = .{ .value = 3.0, .target = 3.0 },
    chart_pts: [6]z.Spring = initSprings(chart_curves[1]),
    bar_inc: [6]z.Spring = initSprings(stat_income_sets[1]),
    bar_sp: [6]z.Spring = initSprings(stat_spend_sets[1]),

    // Calculator state
    amount: u64 = 56_000,
    currency: usize = 0,
    active_preset: usize = 2, // $100
    hover_key: i32 = -1,
    press_key: i32 = -1,
    hover_preset: i32 = -1,
    usd_hover: bool = false,
    confirmed_flash: z.Spring = .{},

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

    fn initSprings(vals: [6]f32) [6]z.Spring {
        var out: [6]z.Spring = undefined;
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

    var surface = try vk.WindowSwapchain.init(&ctx, native, physical.width, physical.height, .{});
    defer surface.deinit();

    var dev = try gpu.Device.init(a, .{
        .backend = ctx.device_options(),
        .defaults = .{ .color_format = surface.color_format, .depth_format = .depth },
    });
    defer dev.deinit();

    // Pure-Zig SPIR-V fullscreen vertex + two-pass Liquid Glass pipelines
    // (Pass 1A: studio folded-ribbon backdrop -> Pass 1B: texture-refracted Liquid Glass).
    const vs_spv = try z.spirv.shaders.buildFullscreenVert(a);
    defer a.free(vs_spv);

    const backdrop_shader = try dev.createShader(.{
        .stages = .{ .render = .{
            .vertex = .{ .code = .{ .bytecode = vs_spv } },
            .fragment = .{ .code = .{ .bytecode = &backdrop_spv } },
        } },
        .uniform_blocks = &.{.{ .slot = 0, .stage = .fragment, .size = @sizeOf(L.Frame), .bindings = .{ .spirv = 0 } }},
        .label = "liquid_glass_backdrop_shader",
    });
    defer dev.destroy(backdrop_shader);

    const backdrop_pipe = try dev.createPipeline(.{
        .shader = backdrop_shader,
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
                .size_physical => |s| {
                    physical = s;
                    dirty = true;
                },
                .size_logical => |s| {
                    logical = s;
                    state.width = @floatFromInt(s.width);
                    state.height = @floatFromInt(s.height);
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
