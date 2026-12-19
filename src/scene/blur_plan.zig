//! Gaussian blur kernel generator and card-wall / frosted-dialog pass planner
//! implementing `spec/17-effects.md` and `spec/45-render-plan.md` (P0..P7 with
//! exact `C`/`E` intermediate aliasing and `ceil(3*sigma*scale)` halo math).
const std = @import("std");
const errors = @import("errors.zig");
const geometry = @import("geometry.zig");
const resource_pool = @import("resource_pool.zig");
const render_graph = @import("render_graph.zig");

/// Generate normalized 1D truncated Gaussian weights covering `[-radius, +radius]`.
pub fn gaussianKernel(allocator: std.mem.Allocator, sigma_px: f64) !struct {
    radius: usize,
    weights: []f32,
} {
    if (!std.math.isFinite(sigma_px) or sigma_px <= 0) {
        const w = try allocator.alloc(f32, 1);
        w[0] = 1.0;
        return .{ .radius = 0, .weights = w };
    }
    const radius: usize = @intFromFloat(@ceil(3.0 * sigma_px));
    const len = radius * 2 + 1;
    const weights = try allocator.alloc(f32, len);
    const inv_2sig2 = 1.0 / (2.0 * sigma_px * sigma_px);
    var sum: f64 = 0;
    for (0..len) |i| {
        const d: f64 = @as(f64, @floatFromInt(i)) - @as(f64, @floatFromInt(radius));
        const val = @exp(-(d * d) * inv_2sig2);
        weights[i] = @floatCast(val);
        sum += val;
    }
    for (weights) |*w| w.* = @floatCast(@as(f64, w.*) / sum);
    return .{ .radius = radius, .weights = weights };
}

pub const CardWallMetrics = struct {
    physical_frame_w: u32,
    physical_frame_h: u32,
    padded_panel_w: u32,
    padded_panel_h: u32,
    half_w: u32,
    half_h: u32,
    single_half_bytes: usize,
    aliased_blur_pair_bytes: usize,
    isolated_card_bytes: usize,
};

/// Build the worked 8-pass card-wall render graph from `spec/45-render-plan.md`:
///   P0: base gradient + cards -> A
///   P1: 4 foreground planes -> isolated card B
///   P2: composite B + foil -> A (attachment load)
///   P3: copy+downsample expanded panel footprint -> half-res C
///   P4: horizontal blur C -> D
///   P5: vertical blur D -> E
///   P6: composite masked E + tint + foreground text -> A
///   P7: encode A -> swapchain image
pub fn buildCardWallGraph(
    rg: *render_graph.RenderGraph,
    logical_w: f32,
    logical_h: f32,
    scale: f64,
    card_w: f32,
    card_h: f32,
    panel_w: f32,
    panel_h: f32,
    sigma_logical: f64,
) errors.Error!CardWallMetrics {
    const fw: u32 = @intFromFloat(@ceil(logical_w * @as(f32, @floatCast(scale))));
    const fh: u32 = @intFromFloat(@ceil(logical_h * @as(f32, @floatCast(scale))));
    const halo: u32 = @intFromFloat(geometry.InkBounds.blurHaloPx(sigma_logical, scale));
    const pw: u32 = @as(u32, @intFromFloat(@ceil(panel_w * @as(f32, @floatCast(scale))))) + halo * 2;
    const ph: u32 = @as(u32, @intFromFloat(@ceil(panel_h * @as(f32, @floatCast(scale))))) + halo * 2;
    const hw: u32 = @max(1, pw / 2);
    const hh: u32 = @max(1, ph / 2);
    const cw: u32 = @intFromFloat(@ceil(card_w * @as(f32, @floatCast(scale))));
    const ch: u32 = @intFromFloat(@ceil(card_h * @as(f32, @floatCast(scale))));

    const a = try rg.createResource("A_working", .{ .width = fw, .height = fh, .format = .rgba16_float }, .linear, false);
    const b = try rg.createResource("B_isolated_card", .{ .width = cw, .height = ch, .format = .rgba16_float }, .linear, false);
    const c_desc: resource_pool.ImageDesc = .{ .width = hw, .height = hh, .format = .rgba16_float };
    const c = try rg.createResource("C_downsample", c_desc, .linear, false);
    const d = try rg.createResource("D_blur_h", c_desc, .linear, false);
    const e = try rg.createResource("E_blur_v", c_desc, .linear, false);
    const swap = try rg.createResource("SWAP", .{ .width = fw, .height = fh, .format = .rgba8_srgb, .is_swapchain = true }, .srgb, false);

    const p0 = try rg.addPass("P0_background", .clear, .store);
    _ = try rg.writeAttachment(p0, a);

    const p1 = try rg.addPass("P1_isolated_card", .clear, .store);
    _ = try rg.writeAttachment(p1, b);

    const p2 = try rg.addPass("P2_composite_card", .load, .store);
    try rg.readSampled(p2, b);
    _ = try rg.writeAttachment(p2, a);

    const p3 = try rg.addPass("P3_downsample_backdrop", .clear, .store);
    try rg.readSampled(p3, a);
    _ = try rg.writeAttachment(p3, c);

    const p4 = try rg.addPass("P4_blur_h", .clear, .store);
    try rg.readSampled(p4, c);
    _ = try rg.writeAttachment(p4, d);

    const p5 = try rg.addPass("P5_blur_v", .clear, .store);
    try rg.readSampled(p5, d);
    _ = try rg.writeAttachment(p5, e);

    const p6 = try rg.addPass("P6_composite_glass", .load, .store);
    try rg.readSampled(p6, e);
    _ = try rg.writeAttachment(p6, a);

    const p7 = try rg.addPass("P7_present", .clear, .store);
    try rg.readSampled(p7, a);
    _ = try rg.writeAttachment(p7, swap);
    rg.markPresent(p7);

    const single_half = try c_desc.byteSize();
    const card_bytes = try (resource_pool.ImageDesc{ .width = cw, .height = ch, .format = .rgba16_float }).byteSize();
    return .{
        .physical_frame_w = fw,
        .physical_frame_h = fh,
        .padded_panel_w = pw,
        .padded_panel_h = ph,
        .half_w = hw,
        .half_h = hh,
        .single_half_bytes = single_half,
        .aliased_blur_pair_bytes = single_half * 2,
        .isolated_card_bytes = card_bytes,
    };
}

test "gaussian kernel normalizes to 1.0 and is symmetric" {
    const k = try gaussianKernel(std.testing.allocator, 4.0);
    defer std.testing.allocator.free(k.weights);
    try std.testing.expectEqual(@as(usize, 12), k.radius);
    var sum: f32 = 0;
    for (k.weights) |w| sum += w;
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), sum, 1e-5);
    try std.testing.expectApproxEqAbs(k.weights[0], k.weights[k.weights.len - 1], 1e-7);
}
