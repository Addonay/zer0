//! Pure-Zig SPIR-V 1.3 built-in shader library — emits real, validated binary
//! SPIR-V bytecode at runtime/tests with ZERO external `glslc` invocation:
//! - `fullscreenVert`: exact equivalent of `fullscreen.vert` using `gl_VertexIndex`
//! - `solidColorFrag`: uniform-driven linear premultiplied fill
//! - `roundedRectFrag`: analytic SDF rounded-rectangle + AA edge coverage shader
//! - `texturedQuadFrag`: sampled 2D texture * tint color
//! - `blurFrag`: separable 1D Gaussian blur pass sampling texel direction uniform
//! - `foilFrag`: `spec/44-material-abi.md` `FoilParams` (48 B, align 16) shader
//! - `gradientFrag`: linear premultiplied two-stop gradient shader
const std = @import("std");
const spec = @import("spec.zig");
const types = @import("types.zig");
const module = @import("module.zig");
const validator = @import("validator.zig");
const reflect = @import("reflect.zig");

/// Pure-Zig bounded UI vertex shader consuming `UiVertex` attributes (`loc 0..4`)
/// and `FrameUniforms { vec4 viewport_scale }` at `set=0, binding=0`.
/// Converts top-left physical framebuffer pixels `(x, y)` into Vulkan's
/// flipped-viewport NDC (`(-1, +1)` top-left, `(+1, -1)` bottom-right).
pub fn buildUiQuadVert(allocator: std.mem.Allocator) ![]align(4) u8 {
    var mb = module.ModuleBuilder.init(allocator);
    defer mb.deinit();

    try mb.addCapability(.shader);
    try mb.setMemoryModel(.logical, .glsl450);

    const void_t = try mb.typeVoid();
    const fn_t = try mb.typeFunction(void_t, &.{});
    const f32_t = try mb.typeFloat(32);
    const v2f_t = try mb.typeVector(f32_t, 2);
    const v4f_t = try mb.typeVector(f32_t, 4);

    const ubo_t = try mb.typeStruct(&.{v4f_t});
    try mb.decorate(ubo_t.raw(), .block, &.{});
    try mb.memberDecorate(ubo_t, 0, .offset, &.{0});

    const ptr_ubo = try mb.typePointer(.uniform, ubo_t);
    const ptr_ubo_v4f = try mb.typePointer(.uniform, v4f_t);
    const ptr_in_v2f = try mb.typePointer(.input, v2f_t);
    const ptr_in_v4f = try mb.typePointer(.input, v4f_t);
    const ptr_out_v2f = try mb.typePointer(.output, v2f_t);
    const ptr_out_v4f = try mb.typePointer(.output, v4f_t);

    const ubo_var = try mb.globalVar(ptr_ubo, .uniform);
    const in_pos = try mb.globalVar(ptr_in_v2f, .input);
    const in_uv = try mb.globalVar(ptr_in_v2f, .input);
    const in_col = try mb.globalVar(ptr_in_v4f, .input);
    const in_params = try mb.globalVar(ptr_in_v4f, .input);
    const in_rect = try mb.globalVar(ptr_in_v4f, .input);

    const out_pos = try mb.globalVar(ptr_out_v4f, .output);
    const out_uv = try mb.globalVar(ptr_out_v2f, .output);
    const out_col = try mb.globalVar(ptr_out_v4f, .output);
    const out_params = try mb.globalVar(ptr_out_v4f, .output);
    const out_rect = try mb.globalVar(ptr_out_v4f, .output);

    try mb.decorate(ubo_var.raw(), .descriptor_set, &.{0});
    try mb.decorate(ubo_var.raw(), .binding, &.{0});
    try mb.decorate(in_pos.raw(), .location, &.{0});
    try mb.decorate(in_uv.raw(), .location, &.{1});
    try mb.decorate(in_col.raw(), .location, &.{2});
    try mb.decorate(in_params.raw(), .location, &.{3});
    try mb.decorate(in_rect.raw(), .location, &.{4});

    try mb.decorate(out_pos.raw(), .built_in, &.{@backingInt(spec.BuiltIn.position)});
    try mb.decorate(out_uv.raw(), .location, &.{0});
    try mb.decorate(out_col.raw(), .location, &.{1});
    try mb.decorate(out_params.raw(), .location, &.{2});
    try mb.decorate(out_rect.raw(), .location, &.{3});

    const c_0i = try mb.constI32(0);
    const c_0f = try mb.constF32(0.0);
    const c_1f = try mb.constF32(1.0);
    const c_2f = try mb.constF32(2.0);

    const main_fn = try mb.beginFunction(void_t, fn_t);
    _ = try mb.label();

    const pos = try mb.load(v2f_t, in_pos.raw());
    const vp_vec = try mb.load(v4f_t, (try mb.accessChain(ptr_ubo_v4f, ubo_var.raw(), &.{c_0i.raw()})).raw());
    const px = try mb.compositeExtract(f32_t, pos.raw(), 0);
    const py = try mb.compositeExtract(f32_t, pos.raw(), 1);
    const vw = try mb.compositeExtract(f32_t, vp_vec.raw(), 0);
    const vh = try mb.compositeExtract(f32_t, vp_vec.raw(), 1);

    const ux = try mb.emitResult(.f_div, f32_t, &.{ px.raw(), vw.raw() });
    const uy = try mb.emitResult(.f_div, f32_t, &.{ py.raw(), vh.raw() });
    const nx = try mb.emitResult(.f_sub, f32_t, &.{
        (try mb.emitResult(.f_mul, f32_t, &.{ ux.raw(), c_2f.raw() })).raw(),
        c_1f.raw(),
    });
    // Vulkan backend flips viewport height negative, so NDC y=+1 is top edge.
    const ny = try mb.emitResult(.f_sub, f32_t, &.{
        c_1f.raw(),
        (try mb.emitResult(.f_mul, f32_t, &.{ uy.raw(), c_2f.raw() })).raw(),
    });
    const gl_pos = try mb.compositeConstruct(v4f_t, &.{ nx.raw(), ny.raw(), c_0f.raw(), c_1f.raw() });
    try mb.store(out_pos.raw(), gl_pos.raw());
    try mb.store(out_uv.raw(), (try mb.load(v2f_t, in_uv.raw())).raw());
    try mb.store(out_col.raw(), (try mb.load(v4f_t, in_col.raw())).raw());
    try mb.store(out_params.raw(), (try mb.load(v4f_t, in_params.raw())).raw());
    try mb.store(out_rect.raw(), (try mb.load(v4f_t, in_rect.raw())).raw());
    try mb.ret();
    try mb.endFunction();

    try mb.addEntryPoint(.vertex, main_fn, "main", &.{
        in_pos,  in_uv,  in_col,  in_params,  in_rect,
        out_pos, out_uv, out_col, out_params, out_rect,
    });
    return mb.finalizeBytes(allocator);
}

const ClipUboDecl = struct {
    f32_t: types.TypeId,
    bool_t: types.TypeId,
    v2f_t: types.TypeId,
    v4f_t: types.TypeId,
    ptr_ubo_v4f: types.TypeId,
    fc_var: types.VarId,
    clip_ubo_var: types.VarId,
    c_0f: types.Id,
    c_half: types.Id,
    c_neg_half: types.Id,
    c_1f: types.Id,
    c_15: types.Id,
    v2_zero: types.Id,
};

fn declareClipUbo(
    mb: *module.ModuleBuilder,
    f32_t: types.TypeId,
    bool_t: types.TypeId,
    v2f_t: types.TypeId,
    v4f_t: types.TypeId,
    fc_var: types.VarId,
) !ClipUboDecl {
    const members: [24]types.TypeId = @splat(v4f_t);
    const ubo_t = try mb.typeStruct(&members);
    try mb.decorate(ubo_t.raw(), .block, &.{});
    for (0..members.len) |i| try mb.memberDecorate(ubo_t, @intCast(i), .offset, &.{@intCast(i * 16)});

    const ptr_ubo = try mb.typePointer(.uniform, ubo_t);
    const ptr_ubo_v4f = try mb.typePointer(.uniform, v4f_t);
    const clip_ubo_var = try mb.globalVar(ptr_ubo, .uniform);
    try mb.decorate(clip_ubo_var.raw(), .descriptor_set, &.{0});
    try mb.decorate(clip_ubo_var.raw(), .binding, &.{1});

    const c_0f = try mb.constF32(0.0);
    return .{
        .f32_t = f32_t,
        .bool_t = bool_t,
        .v2f_t = v2f_t,
        .v4f_t = v4f_t,
        .ptr_ubo_v4f = ptr_ubo_v4f,
        .fc_var = fc_var,
        .clip_ubo_var = clip_ubo_var,
        .c_0f = c_0f,
        .c_half = try mb.constF32(0.5),
        .c_neg_half = try mb.constF32(-0.5),
        .c_1f = try mb.constF32(1.0),
        .c_15 = try mb.constF32(1.5),
        .v2_zero = try mb.constComposite(v2f_t, &.{ c_0f, c_0f }),
    };
}

fn cornerRadius(mb: *module.ModuleBuilder, d: ClipUboDecl, xy: types.Id, rect: types.Id, radii: types.Id) !types.Id {
    var positive: [2]types.Id = undefined;
    inline for (0..2) |i| {
        const coord = try mb.compositeExtract(d.f32_t, xy.raw(), i);
        const center = try mb.compositeExtract(d.f32_t, rect.raw(), i);
        positive[i] = try mb.emitResult(.f_ord_greater_than, d.bool_t, &.{ coord.raw(), center.raw() });
    }
    var r: [4]types.Id = undefined;
    inline for (0..4) |i| r[i] = try mb.compositeExtract(d.f32_t, radii.raw(), i);
    const top = try mb.emitResult(.select, d.f32_t, &.{ positive[0].raw(), r[1].raw(), r[0].raw() });
    const bottom = try mb.emitResult(.select, d.f32_t, &.{ positive[0].raw(), r[2].raw(), r[3].raw() });
    return mb.emitResult(.select, d.f32_t, &.{ positive[1].raw(), bottom.raw(), top.raw() });
}

fn emitSingleRoundedClipCov(
    mb: *module.ModuleBuilder,
    d: ClipUboDecl,
    fxy: types.Id,
    clip_rect: types.Id,
    radius: types.Id,
) !types.Id {
    const center = try mb.vectorShuffle(d.v2f_t, clip_rect.raw(), clip_rect.raw(), &.{ 0, 1 });
    const half_sz = try mb.vectorShuffle(d.v2f_t, clip_rect.raw(), clip_rect.raw(), &.{ 2, 3 });
    const p = try mb.extGlsl(d.v2f_t, .f_abs, &.{
        (try mb.emitResult(.f_sub, d.v2f_t, &.{ fxy.raw(), center.raw() })).raw(),
    });
    const r_vec = try mb.compositeConstruct(d.v2f_t, &.{ radius.raw(), radius.raw() });
    const q = try mb.emitResult(.f_add, d.v2f_t, &.{
        (try mb.emitResult(.f_sub, d.v2f_t, &.{ p.raw(), half_sz.raw() })).raw(),
        r_vec.raw(),
    });
    const q_pos = try mb.extGlsl(d.v2f_t, .f_max, &.{ q.raw(), d.v2_zero.raw() });
    const out_d = try mb.extGlsl(d.f32_t, .length, &.{q_pos.raw()});
    const qx = try mb.compositeExtract(d.f32_t, q.raw(), 0);
    const qy = try mb.compositeExtract(d.f32_t, q.raw(), 1);
    const in_d = try mb.extGlsl(d.f32_t, .f_min, &.{
        (try mb.extGlsl(d.f32_t, .f_max, &.{ qx.raw(), qy.raw() })).raw(),
        d.c_0f.raw(),
    });
    const sdf = try mb.emitResult(.f_sub, d.f32_t, &.{
        (try mb.emitResult(.f_add, d.f32_t, &.{ out_d.raw(), in_d.raw() })).raw(),
        radius.raw(),
    });
    return mb.emitResult(.f_sub, d.f32_t, &.{
        d.c_1f.raw(),
        (try mb.extGlsl(d.f32_t, .smooth_step, &.{ d.c_neg_half.raw(), d.c_half.raw(), sdf.raw() })).raw(),
    });
}

fn emitRoundedClipMultiply(mb: *module.ModuleBuilder, d: ClipUboDecl, col: types.Id) !types.Id {
    const fc = try mb.load(d.v4f_t, d.fc_var.raw());
    const fxy = try mb.vectorShuffle(d.v2f_t, fc.raw(), fc.raw(), &.{ 0, 1 });
    var clip_cov = d.c_1f;
    for (0..6) |slot| {
        var data: [4]types.Id = undefined;
        for (&data, 0..) |*value, i| {
            const index = try mb.constI32(@intCast(slot * 4 + i));
            value.* = try mb.load(d.v4f_t, (try mb.accessChain(d.ptr_ubo_v4f, d.clip_ubo_var.raw(), &.{index.raw()})).raw());
        }
        var coords: [2]u32 = undefined;
        for (&coords, data[2..]) |*coord, row| {
            const axis = try mb.vectorShuffle(d.v2f_t, row.raw(), row.raw(), &.{ 0, 1 });
            const offset = try mb.compositeExtract(d.f32_t, row.raw(), 2);
            const value = try mb.emitResult(.dot, d.f32_t, &.{ axis.raw(), fxy.raw() });
            coord.* = (try mb.emitResult(.f_add, d.f32_t, &.{ value.raw(), offset.raw() })).raw();
        }
        const local = try mb.compositeConstruct(d.v2f_t, &coords);
        const radius = try cornerRadius(mb, d, local, data[0], data[1]);
        const cov = try emitSingleRoundedClipCov(mb, d, local, data[0], radius);
        const enabled = try mb.compositeExtract(d.f32_t, data[2].raw(), 3);
        const active = try mb.emitResult(.f_ord_greater_than, d.bool_t, &.{ enabled.raw(), d.c_half.raw() });
        const factor = try mb.emitResult(.select, d.f32_t, &.{ active.raw(), cov.raw(), d.c_1f.raw() });
        clip_cov = try mb.emitResult(.f_mul, d.f32_t, &.{ clip_cov.raw(), factor.raw() });
    }
    return mb.emitResult(.vector_times_scalar, d.v4f_t, &.{ col.raw(), clip_cov.raw() });
}

/// Pure-Zig fragment shader emitting linear premultiplied vertex color with
/// hard pixel-exact quad boundaries (used for solid rects) plus up to 6 nested
/// rounded clips from `ClipUniforms` (`set=0, binding=1`).
pub fn buildUiSolidFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return buildFillFrag(allocator, false);
}

pub fn buildGradientFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return buildFillFrag(allocator, true);
}

fn mixColor(mb: *module.ModuleBuilder, d: ClipUboDecl, a: types.Id, b: types.Id, t: types.Id) !types.Id {
    const weight = try mb.compositeConstruct(d.v4f_t, &.{ t.raw(), t.raw(), t.raw(), t.raw() });
    return mb.extGlsl(d.v4f_t, .f_mix, &.{ a.raw(), b.raw(), weight.raw() });
}

fn buildFillFrag(allocator: std.mem.Allocator, comptime gradient: bool) ![]align(4) u8 {
    var mb = module.ModuleBuilder.init(allocator);
    defer mb.deinit();

    try mb.addCapability(.shader);
    _ = try mb.importGlslStd450();
    try mb.setMemoryModel(.logical, .glsl450);

    const void_t = try mb.typeVoid();
    const fn_t = try mb.typeFunction(void_t, &.{});
    const f32_t = try mb.typeFloat(32);
    const bool_t = try mb.typeBool();
    const v2f_t = try mb.typeVector(f32_t, 2);
    const v4f_t = try mb.typeVector(f32_t, 4);

    const ptr_in_v2f = try mb.typePointer(.input, v2f_t);
    const ptr_in_v4f = try mb.typePointer(.input, v4f_t);
    const ptr_out_v4f = try mb.typePointer(.output, v4f_t);

    const fc_var = try mb.globalVar(ptr_in_v4f, .input);
    const in_uv = try mb.globalVar(ptr_in_v2f, .input);
    const in_col = try mb.globalVar(ptr_in_v4f, .input);
    const in_params = try mb.globalVar(ptr_in_v4f, .input);
    const in_rect = try mb.globalVar(ptr_in_v4f, .input);
    const out_var = try mb.globalVar(ptr_out_v4f, .output);

    try mb.decorate(fc_var.raw(), .built_in, &.{@backingInt(spec.BuiltIn.frag_coord)});
    try mb.decorate(in_uv.raw(), .location, &.{0});
    try mb.decorate(in_col.raw(), .location, &.{1});
    try mb.decorate(in_params.raw(), .location, &.{2});
    try mb.decorate(in_rect.raw(), .location, &.{3});
    try mb.decorate(out_var.raw(), .location, &.{0});

    const clip_d = try declareClipUbo(&mb, f32_t, bool_t, v2f_t, v4f_t, fc_var);

    const block = if (gradient) blk: {
        const members: [11]types.TypeId = @splat(v4f_t);
        const ty = try mb.typeStruct(&members);
        try mb.decorate(ty.raw(), .block, &.{});
        for (0..members.len) |i| try mb.memberDecorate(ty, @intCast(i), .offset, &.{@intCast(i * 16)});
        const ptr = try mb.typePointer(.uniform, ty);
        const variable = try mb.globalVar(ptr, .uniform);
        try mb.decorate(variable.raw(), .descriptor_set, &.{0});
        try mb.decorate(variable.raw(), .binding, &.{2});
        break :blk variable;
    } else {};
    const main_fn = try mb.beginFunction(void_t, fn_t);
    _ = try mb.label();
    const col = if (!gradient) try mb.load(v4f_t, in_col.raw()) else blk: {
        var data: [11]types.Id = undefined;
        for (&data, 0..) |*item, i| {
            const idx = try mb.constI32(@intCast(i));
            item.* = try mb.load(v4f_t, (try mb.accessChain(clip_d.ptr_ubo_v4f, block.raw(), &.{idx.raw()})).raw());
        }
        const uv = try mb.load(v2f_t, in_uv.raw());
        const x = try mb.compositeExtract(f32_t, uv.raw(), 0);
        const y = try mb.compositeExtract(f32_t, uv.raw(), 1);
        const mode = try mb.compositeExtract(f32_t, data[10].raw(), 0);
        const radial = try mb.emitResult(.f_ord_greater_than, bool_t, &.{ mode.raw(), clip_d.c_half.raw() });
        const distance = try mb.extGlsl(f32_t, .length, &.{uv.raw()});
        const t = try mb.emitResult(.select, f32_t, &.{ radial.raw(), distance.raw(), x.raw() });
        var result = data[0];
        var prev = try mb.compositeExtract(f32_t, data[8].raw(), 0);
        const eps = try mb.constF32(0.000001);
        for (1..8) |i| {
            const pos = try mb.compositeExtract(f32_t, data[8 + i / 4].raw(), @intCast(i % 4));
            const delta = try mb.emitResult(.f_sub, f32_t, &.{ t.raw(), prev.raw() });
            const width = try mb.emitResult(.f_sub, f32_t, &.{ pos.raw(), prev.raw() });
            const safe = try mb.extGlsl(f32_t, .f_max, &.{ width.raw(), eps.raw() });
            const frac = try mb.emitResult(.f_div, f32_t, &.{ delta.raw(), safe.raw() });
            const weight = try mb.extGlsl(f32_t, .f_clamp, &.{ frac.raw(), clip_d.c_0f.raw(), clip_d.c_1f.raw() });
            result = try mixColor(&mb, clip_d, result, data[i], weight);
            prev = pos;
        }
        const top = try mixColor(&mb, clip_d, data[0], data[1], x);
        const bottom = try mixColor(&mb, clip_d, data[3], data[2], x);
        const mesh = try mixColor(&mb, clip_d, top, bottom, y);
        const use_mesh = try mb.emitResult(.f_ord_greater_than, bool_t, &.{ mode.raw(), clip_d.c_15.raw() });
        const factor = try mb.emitResult(.select, f32_t, &.{ use_mesh.raw(), clip_d.c_1f.raw(), clip_d.c_0f.raw() });
        const grad_col = try mixColor(&mb, clip_d, result, mesh, factor);
        const fc = try mb.load(v4f_t, fc_var.raw());
        const xy = try mb.vectorShuffle(v2f_t, fc.raw(), fc.raw(), &.{ 0, 1 });
        const rect = try mb.load(v4f_t, in_rect.raw());
        const radius = try cornerRadius(&mb, clip_d, xy, rect, try mb.load(v4f_t, in_params.raw()));
        const cov = try emitSingleRoundedClipCov(&mb, clip_d, xy, rect, radius);
        break :blk try mb.emitResult(.vector_times_scalar, v4f_t, &.{ grad_col.raw(), cov.raw() });
    };
    const out_col = try emitRoundedClipMultiply(&mb, clip_d, col);
    try mb.store(out_var.raw(), out_col.raw());
    try mb.ret();
    try mb.endFunction();

    try mb.addEntryPoint(.fragment, main_fn, "main", &.{ fc_var, in_uv, in_col, in_params, in_rect, out_var });
    try mb.addExecutionMode(main_fn, .origin_upper_left, &.{});
    return mb.finalizeBytes(allocator);
}

/// Pure-Zig analytic SDF fragment shader supporting rounded-rect fills (`mode=1`),
/// rounded borders (`mode=2`), and Gaussian outer drop shadows (`mode=3`).
/// `params = (tl, tr, br, bl), uv = (border width or shadow sigma, mode)`
/// `rect_local = (center_x, center_y, half_w, half_h)` in top-left physical px.
pub fn buildUiShapeFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    var mb = module.ModuleBuilder.init(allocator);
    defer mb.deinit();

    try mb.addCapability(.shader);
    _ = try mb.importGlslStd450();
    try mb.setMemoryModel(.logical, .glsl450);

    const void_t = try mb.typeVoid();
    const fn_t = try mb.typeFunction(void_t, &.{});
    const f32_t = try mb.typeFloat(32);
    const bool_t = try mb.typeBool();
    const v2f_t = try mb.typeVector(f32_t, 2);
    const v4f_t = try mb.typeVector(f32_t, 4);

    const ptr_in_v2f = try mb.typePointer(.input, v2f_t);
    const ptr_in_v4f = try mb.typePointer(.input, v4f_t);
    const ptr_out_v4f = try mb.typePointer(.output, v4f_t);

    const fc_var = try mb.globalVar(ptr_in_v4f, .input);
    const in_uv = try mb.globalVar(ptr_in_v2f, .input);
    const in_col = try mb.globalVar(ptr_in_v4f, .input);
    const in_params = try mb.globalVar(ptr_in_v4f, .input);
    const in_rect = try mb.globalVar(ptr_in_v4f, .input);
    const out_var = try mb.globalVar(ptr_out_v4f, .output);

    try mb.decorate(fc_var.raw(), .built_in, &.{@backingInt(spec.BuiltIn.frag_coord)});
    try mb.decorate(in_uv.raw(), .location, &.{0});
    try mb.decorate(in_col.raw(), .location, &.{1});
    try mb.decorate(in_params.raw(), .location, &.{2});
    try mb.decorate(in_rect.raw(), .location, &.{3});
    try mb.decorate(out_var.raw(), .location, &.{0});

    const clip_d = try declareClipUbo(&mb, f32_t, bool_t, v2f_t, v4f_t, fc_var);
    const c_0f = clip_d.c_0f;
    const c_half = clip_d.c_half;
    const c_neg_half = clip_d.c_neg_half;
    const c_1f = clip_d.c_1f;
    const c_15 = clip_d.c_15;
    const c_25 = try mb.constF32(2.5);
    const c_eps = try mb.constF32(0.001);
    const v2_zero = clip_d.v2_zero;

    const main_fn = try mb.beginFunction(void_t, fn_t);
    _ = try mb.label();

    const fc = try mb.load(v4f_t, fc_var.raw());
    const col = try mb.load(v4f_t, in_col.raw());
    const params = try mb.load(v4f_t, in_params.raw());
    const rloc = try mb.load(v4f_t, in_rect.raw());

    const fxy = try mb.vectorShuffle(v2f_t, fc.raw(), fc.raw(), &.{ 0, 1 });
    const center = try mb.vectorShuffle(v2f_t, rloc.raw(), rloc.raw(), &.{ 0, 1 });
    const half_sz = try mb.vectorShuffle(v2f_t, rloc.raw(), rloc.raw(), &.{ 2, 3 });
    const radius = try cornerRadius(&mb, clip_d, fxy, rloc, params);
    const style = try mb.load(v2f_t, in_uv.raw());
    const border_w = try mb.compositeExtract(f32_t, style.raw(), 0);
    const sigma_raw = border_w;
    const mode = try mb.compositeExtract(f32_t, style.raw(), 1);

    const p = try mb.extGlsl(v2f_t, .f_abs, &.{
        (try mb.emitResult(.f_sub, v2f_t, &.{ fxy.raw(), center.raw() })).raw(),
    });
    const r_vec = try mb.compositeConstruct(v2f_t, &.{ radius.raw(), radius.raw() });
    const q = try mb.emitResult(.f_add, v2f_t, &.{
        (try mb.emitResult(.f_sub, v2f_t, &.{ p.raw(), half_sz.raw() })).raw(),
        r_vec.raw(),
    });
    const q_pos = try mb.extGlsl(v2f_t, .f_max, &.{ q.raw(), v2_zero.raw() });
    const out_d = try mb.extGlsl(f32_t, .length, &.{q_pos.raw()});
    const qx = try mb.compositeExtract(f32_t, q.raw(), 0);
    const qy = try mb.compositeExtract(f32_t, q.raw(), 1);
    const in_d = try mb.extGlsl(f32_t, .f_min, &.{
        (try mb.extGlsl(f32_t, .f_max, &.{ qx.raw(), qy.raw() })).raw(),
        c_0f.raw(),
    });
    const sdf = try mb.emitResult(.f_sub, f32_t, &.{
        (try mb.emitResult(.f_add, f32_t, &.{ out_d.raw(), in_d.raw() })).raw(),
        radius.raw(),
    });

    // Mode 1: filled rounded rect coverage = 1 - smoothstep(-0.5, 0.5, sdf)
    const cov_fill = try mb.emitResult(.f_sub, f32_t, &.{
        c_1f.raw(),
        (try mb.extGlsl(f32_t, .smooth_step, &.{ c_neg_half.raw(), c_half.raw(), sdf.raw() })).raw(),
    });

    // Mode 2: inner border ring coverage = inside outer edge AND outside inner edge (sdf + border_w > 0)
    const inner_sdf = try mb.emitResult(.f_add, f32_t, &.{ sdf.raw(), border_w.raw() });
    const inside_inner = try mb.emitResult(.f_sub, f32_t, &.{
        c_1f.raw(),
        (try mb.extGlsl(f32_t, .smooth_step, &.{ c_neg_half.raw(), c_half.raw(), inner_sdf.raw() })).raw(),
    });
    const cov_border = try mb.extGlsl(f32_t, .f_clamp, &.{
        (try mb.emitResult(.f_sub, f32_t, &.{ cov_fill.raw(), inside_inner.raw() })).raw(),
        c_0f.raw(),
        c_1f.raw(),
    });

    // Mode 3: soft outer shadow falloff exp(-max(sdf, 0)^2 / (2 * sigma^2))
    const sigma = try mb.extGlsl(f32_t, .f_max, &.{ sigma_raw.raw(), c_eps.raw() });
    const d_pos = try mb.extGlsl(f32_t, .f_max, &.{ sdf.raw(), c_0f.raw() });
    const neg_d2 = try mb.emitResult(.f_negate, f32_t, &.{
        (try mb.emitResult(.f_mul, f32_t, &.{ d_pos.raw(), d_pos.raw() })).raw(),
    });
    const denom = try mb.emitResult(.f_mul, f32_t, &.{
        (try mb.emitResult(.f_add, f32_t, &.{ sigma.raw(), sigma.raw() })).raw(),
        sigma.raw(),
    });
    const cov_shadow = try mb.extGlsl(f32_t, .exp, &.{
        (try mb.emitResult(.f_div, f32_t, &.{ neg_d2.raw(), denom.raw() })).raw(),
    });

    const is_border = try mb.emitResult(.f_ord_greater_than, bool_t, &.{ mode.raw(), c_15.raw() });
    const is_shadow = try mb.emitResult(.f_ord_greater_than, bool_t, &.{ mode.raw(), c_25.raw() });
    const cov_fb = try mb.emitResult(.select, f32_t, &.{ is_border.raw(), cov_border.raw(), cov_fill.raw() });
    const cov = try mb.emitResult(.select, f32_t, &.{ is_shadow.raw(), cov_shadow.raw(), cov_fb.raw() });

    const shape_col = try mb.emitResult(.vector_times_scalar, v4f_t, &.{ col.raw(), cov.raw() });
    const out_col = try emitRoundedClipMultiply(&mb, clip_d, shape_col);
    try mb.store(out_var.raw(), out_col.raw());
    try mb.ret();
    try mb.endFunction();

    try mb.addEntryPoint(.fragment, main_fn, "main", &.{ fc_var, in_uv, in_col, in_params, in_rect, out_var });
    try mb.addExecutionMode(main_fn, .origin_upper_left, &.{});
    return mb.finalizeBytes(allocator);
}

const SampledMode = enum { textured, glyph, blur, downsample };

/// Pure-Zig fragment shader for separate-image/sampler bindings expected by
/// `src/gpu/backends/vulkan/descriptor_sets.zig` (`set=1, b0` image, `set=1, b1` sampler).
/// When `alpha_mask_only` is true, uses `.r` channel as glyph coverage multiplying `loc 1` color,
/// with perceptual foreground-luminance gamma compensation when `in_params.x > 0.5` (sRGB linear target).
pub fn buildUiSampledFrag(allocator: std.mem.Allocator, alpha_mask_only: bool) ![]align(4) u8 {
    return if (alpha_mask_only) buildSampled(allocator, .glyph) else buildSampled(allocator, .textured);
}

/// Pure-Zig separable 17-tap (9 hardware-bilinear fetches) 1D Gaussian blur shader
/// reading `BlurKernelUniforms` at `set=0, binding=2` and applying native corner radii SDF
/// from `in_params` / `in_rect`.
pub fn buildUiBlurFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return buildSampled(allocator, .blur);
}

/// Pure-Zig 5-tap Dual-Kawase (`[1,3,3,1]/8` B-spline) 2× prefilter downsample shader
/// reading `(1/src_w, 1/src_h)` from `in_params.xy`.
pub fn buildUiDownsampleFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return buildSampled(allocator, .downsample);
}

fn buildSampled(allocator: std.mem.Allocator, comptime mode: SampledMode) ![]align(4) u8 {
    var mb = module.ModuleBuilder.init(allocator);
    defer mb.deinit();

    try mb.addCapability(.shader);
    _ = try mb.importGlslStd450();
    try mb.setMemoryModel(.logical, .glsl450);

    const void_t = try mb.typeVoid();
    const fn_t = try mb.typeFunction(void_t, &.{});
    const f32_t = try mb.typeFloat(32);
    const bool_t = try mb.typeBool();
    const v2f_t = try mb.typeVector(f32_t, 2);
    const v3f_t = if (mode == .glyph) try mb.typeVector(f32_t, 3) else {};
    const v4f_t = try mb.typeVector(f32_t, 4);
    const img_t = try mb.typeImage2D(f32_t, .unknown);
    const smp_t = try mb.typeSampler();
    const simp_t = try mb.typeSampledImage(img_t);

    const ptr_img = try mb.typePointer(.uniform_constant, img_t);
    const ptr_smp = try mb.typePointer(.uniform_constant, smp_t);
    const ptr_in_v2f = try mb.typePointer(.input, v2f_t);
    const ptr_in_v4f = try mb.typePointer(.input, v4f_t);
    const ptr_out_v4f = try mb.typePointer(.output, v4f_t);

    const img_var = try mb.globalVar(ptr_img, .uniform_constant);
    const smp_var = try mb.globalVar(ptr_smp, .uniform_constant);
    const fc_var = try mb.globalVar(ptr_in_v4f, .input);
    const in_uv = try mb.globalVar(ptr_in_v2f, .input);
    const in_col = try mb.globalVar(ptr_in_v4f, .input);
    const in_params = try mb.globalVar(ptr_in_v4f, .input);
    const in_rect = try mb.globalVar(ptr_in_v4f, .input);
    const out_var = try mb.globalVar(ptr_out_v4f, .output);

    try mb.decorate(img_var.raw(), .descriptor_set, &.{1});
    try mb.decorate(img_var.raw(), .binding, &.{0});
    try mb.decorate(smp_var.raw(), .descriptor_set, &.{1});
    try mb.decorate(smp_var.raw(), .binding, &.{1});
    try mb.decorate(fc_var.raw(), .built_in, &.{@backingInt(spec.BuiltIn.frag_coord)});
    try mb.decorate(in_uv.raw(), .location, &.{0});
    try mb.decorate(in_col.raw(), .location, &.{1});
    try mb.decorate(in_params.raw(), .location, &.{2});
    try mb.decorate(in_rect.raw(), .location, &.{3});
    try mb.decorate(out_var.raw(), .location, &.{0});

    const clip_d = try declareClipUbo(&mb, f32_t, bool_t, v2f_t, v4f_t, fc_var);

    const blur_ubo = if (mode == .blur) blk: {
        const members: [3]types.TypeId = @splat(v4f_t);
        const ty = try mb.typeStruct(&members);
        try mb.decorate(ty.raw(), .block, &.{});
        for (0..members.len) |i| try mb.memberDecorate(ty, @intCast(i), .offset, &.{@intCast(i * 16)});
        const ptr = try mb.typePointer(.uniform, ty);
        const variable = try mb.globalVar(ptr, .uniform);
        try mb.decorate(variable.raw(), .descriptor_set, &.{0});
        try mb.decorate(variable.raw(), .binding, &.{2});
        break :blk variable;
    } else {};

    const main_fn = try mb.beginFunction(void_t, fn_t);
    _ = try mb.label();
    const uv = try mb.load(v2f_t, in_uv.raw());
    const col = try mb.load(v4f_t, in_col.raw());
    const img = try mb.load(img_t, img_var.raw());
    const smp = try mb.load(smp_t, smp_var.raw());
    const combined = try mb.emitResult(.sampled_image, simp_t, &.{ img.raw(), smp.raw() });
    const texel = try mb.emitResult(.image_sample_implicit_lod, v4f_t, &.{ combined.raw(), uv.raw() });
    const raw_col = switch (mode) {
        .blur => blk: {
            // Separable 17-tap (9 hardware-bilinear fetches) 1D Gaussian blur + native corner radii SDF.
            const dir_w0 = try mb.load(v4f_t, (try mb.accessChain(clip_d.ptr_ubo_v4f, blur_ubo.raw(), &.{(try mb.constI32(0)).raw()})).raw());
            const offsets = try mb.load(v4f_t, (try mb.accessChain(clip_d.ptr_ubo_v4f, blur_ubo.raw(), &.{(try mb.constI32(1)).raw()})).raw());
            const weights = try mb.load(v4f_t, (try mb.accessChain(clip_d.ptr_ubo_v4f, blur_ubo.raw(), &.{(try mb.constI32(2)).raw()})).raw());
            const dir_xy = try mb.vectorShuffle(v2f_t, dir_w0.raw(), dir_w0.raw(), &.{ 0, 1 });
            const w0 = try mb.compositeExtract(f32_t, dir_w0.raw(), 2);
            var sum = try mb.emitResult(.vector_times_scalar, v4f_t, &.{ texel.raw(), w0.raw() });
            inline for (0..4) |i| {
                const off = try mb.compositeExtract(f32_t, offsets.raw(), i);
                const wt = try mb.compositeExtract(f32_t, weights.raw(), i);
                const delta = try mb.emitResult(.vector_times_scalar, v2f_t, &.{ dir_xy.raw(), off.raw() });
                const uv_pos = try mb.emitResult(.f_add, v2f_t, &.{ uv.raw(), delta.raw() });
                const uv_neg = try mb.emitResult(.f_sub, v2f_t, &.{ uv.raw(), delta.raw() });
                const s_pos = try mb.emitResult(.image_sample_implicit_lod, v4f_t, &.{ combined.raw(), uv_pos.raw() });
                const s_neg = try mb.emitResult(.image_sample_implicit_lod, v4f_t, &.{ combined.raw(), uv_neg.raw() });
                const pair = try mb.emitResult(.f_add, v4f_t, &.{ s_pos.raw(), s_neg.raw() });
                const term = try mb.emitResult(.vector_times_scalar, v4f_t, &.{ pair.raw(), wt.raw() });
                sum = try mb.emitResult(.f_add, v4f_t, &.{ sum.raw(), term.raw() });
            }
            const tinted = try mb.emitResult(.f_mul, v4f_t, &.{ sum.raw(), col.raw() });
            const fc = try mb.load(v4f_t, fc_var.raw());
            const xy = try mb.vectorShuffle(v2f_t, fc.raw(), fc.raw(), &.{ 0, 1 });
            const rect = try mb.load(v4f_t, in_rect.raw());
            const radius = try cornerRadius(&mb, clip_d, xy, rect, try mb.load(v4f_t, in_params.raw()));
            const cov = try emitSingleRoundedClipCov(&mb, clip_d, xy, rect, radius);
            break :blk try mb.emitResult(.vector_times_scalar, v4f_t, &.{ tinted.raw(), cov.raw() });
        },
        .downsample => blk: {
            // 5-tap Dual-Kawase prefilter: 0.5 * center + 0.125 * sum of 4 diagonal ±step corners.
            const params = try mb.load(v4f_t, in_params.raw());
            const sx = try mb.compositeExtract(f32_t, params.raw(), 0);
            const sy = try mb.compositeExtract(f32_t, params.raw(), 1);
            const nsx = try mb.emitResult(.f_negate, f32_t, &.{sx.raw()});
            const nsy = try mb.emitResult(.f_negate, f32_t, &.{sy.raw()});
            const c_0125 = try mb.constF32(0.125);
            var sum = try mb.emitResult(.vector_times_scalar, v4f_t, &.{ texel.raw(), clip_d.c_half.raw() });
            const corners = [4][2]types.Id{
                .{ nsx, nsy },
                .{ sx, nsy },
                .{ nsx, sy },
                .{ sx, sy },
            };
            for (corners) |c| {
                const delta = try mb.compositeConstruct(v2f_t, &.{ c[0].raw(), c[1].raw() });
                const coord = try mb.emitResult(.f_add, v2f_t, &.{ uv.raw(), delta.raw() });
                const sample = try mb.emitResult(.image_sample_implicit_lod, v4f_t, &.{ combined.raw(), coord.raw() });
                const term = try mb.emitResult(.vector_times_scalar, v4f_t, &.{ sample.raw(), c_0125.raw() });
                sum = try mb.emitResult(.f_add, v4f_t, &.{ sum.raw(), term.raw() });
            }
            break :blk try mb.emitResult(.f_mul, v4f_t, &.{ sum.raw(), col.raw() });
        },
        .glyph => blk: {
            // R8 alpha-mask coverage. When targeting an sRGB linear-blending surface (in_params.x > 0.5),
            // apply foreground-luminance gamma compensation so light-on-dark glyphs do not bloat and
            // dark-on-light glyphs do not thin out relative to perceptual sRGB compositing.
            const cov = try mb.compositeExtract(f32_t, texel.raw(), 0);
            const params = try mb.load(v4f_t, in_params.raw());
            const srgb_flag = try mb.compositeExtract(f32_t, params.raw(), 0);
            const is_srgb = try mb.emitResult(.f_ord_greater_than, bool_t, &.{ srgb_flag.raw(), clip_d.c_half.raw() });

            const col_a = try mb.compositeExtract(f32_t, col.raw(), 3);
            const safe_a = try mb.extGlsl(f32_t, .f_max, &.{ col_a.raw(), (try mb.constF32(0.0001)).raw() });
            const inv_a = try mb.emitResult(.f_div, f32_t, &.{ clip_d.c_1f.raw(), safe_a.raw() });
            const col_rgb = try mb.vectorShuffle(v3f_t, col.raw(), col.raw(), &.{ 0, 1, 2 });
            const fg_rgb = try mb.emitResult(.vector_times_scalar, v3f_t, &.{ col_rgb.raw(), inv_a.raw() });
            const luma_w = try mb.constComposite(v3f_t, &.{
                try mb.constF32(0.2126),
                try mb.constF32(0.7152),
                try mb.constF32(0.0722),
            });
            const y_raw = try mb.emitResult(.dot, f32_t, &.{ fg_rgb.raw(), luma_w.raw() });
            const y_lin = try mb.extGlsl(f32_t, .f_clamp, &.{ y_raw.raw(), clip_d.c_0f.raw(), clip_d.c_1f.raw() });
            const luma = try mb.extGlsl(f32_t, .sqrt, &.{y_lin.raw()});
            const w = try mb.extGlsl(f32_t, .smooth_step, &.{
                (try mb.constF32(0.15)).raw(),
                (try mb.constF32(0.65)).raw(),
                luma.raw(),
            });
            // cov_adj = mix(1 - (1 - cov)^2, cov^2, w) = cov * (1 + (1 - 2*w) * (1 - cov))
            const two_w = try mb.emitResult(.f_add, f32_t, &.{ w.raw(), w.raw() });
            const bias = try mb.emitResult(.f_sub, f32_t, &.{ clip_d.c_1f.raw(), two_w.raw() });
            const one_minus_cov = try mb.emitResult(.f_sub, f32_t, &.{ clip_d.c_1f.raw(), cov.raw() });
            const scale_f = try mb.emitResult(.f_add, f32_t, &.{
                clip_d.c_1f.raw(),
                (try mb.emitResult(.f_mul, f32_t, &.{ bias.raw(), one_minus_cov.raw() })).raw(),
            });
            const cov_adj = try mb.emitResult(.f_mul, f32_t, &.{ cov.raw(), scale_f.raw() });
            const eff_cov = try mb.emitResult(.select, f32_t, &.{ is_srgb.raw(), cov_adj.raw(), cov.raw() });
            break :blk try mb.emitResult(.vector_times_scalar, v4f_t, &.{ col.raw(), eff_cov.raw() });
        },
        .textured => blk: {
            const fc = try mb.load(v4f_t, fc_var.raw());
            const xy = try mb.vectorShuffle(v2f_t, fc.raw(), fc.raw(), &.{ 0, 1 });
            const rect = try mb.load(v4f_t, in_rect.raw());
            const radius = try cornerRadius(&mb, clip_d, xy, rect, try mb.load(v4f_t, in_params.raw()));
            const cov = try emitSingleRoundedClipCov(&mb, clip_d, xy, rect, radius);
            const tinted = try mb.emitResult(.f_mul, v4f_t, &.{ texel.raw(), col.raw() });
            break :blk try mb.emitResult(.vector_times_scalar, v4f_t, &.{ tinted.raw(), cov.raw() });
        },
    };
    const out_col = try emitRoundedClipMultiply(&mb, clip_d, raw_col);
    try mb.store(out_var.raw(), out_col.raw());
    try mb.ret();
    try mb.endFunction();

    try mb.addEntryPoint(.fragment, main_fn, "main", &.{ fc_var, in_uv, in_col, in_params, in_rect, out_var });
    try mb.addExecutionMode(main_fn, .origin_upper_left, &.{});
    return mb.finalizeBytes(allocator);
}

/// Emit exact equivalent of `src/renderer/fullscreen.vert`:
///   vec2 p = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);
///   gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);
pub fn buildFullscreenVert(allocator: std.mem.Allocator) ![]align(4) u8 {
    var mb = module.ModuleBuilder.init(allocator);
    defer mb.deinit();

    try mb.addCapability(.shader);
    try mb.setMemoryModel(.logical, .glsl450);

    const void_t = try mb.typeVoid();
    const fn_t = try mb.typeFunction(void_t, &.{});
    const i32_t = try mb.typeInt(32, true);
    const f32_t = try mb.typeFloat(32);
    const v4f_t = try mb.typeVector(f32_t, 4);
    const ptr_in_i32 = try mb.typePointer(.input, i32_t);
    const ptr_out_v4f = try mb.typePointer(.output, v4f_t);

    const vid_var = try mb.globalVar(ptr_in_i32, .input);
    const pos_var = try mb.globalVar(ptr_out_v4f, .output);
    try mb.decorate(vid_var.raw(), .built_in, &.{@backingInt(spec.BuiltIn.vertex_index)});
    try mb.decorate(pos_var.raw(), .built_in, &.{@backingInt(spec.BuiltIn.position)});

    const c_1i = try mb.constI32(1);
    const c_2i = try mb.constI32(2);
    const c_2f = try mb.constF32(2.0);
    const c_1f = try mb.constF32(1.0);
    const c_0f = try mb.constF32(0.0);

    const main_fn = try mb.beginFunction(void_t, fn_t);
    _ = try mb.label();
    const vid = try mb.load(i32_t, vid_var.raw());
    const shifted = try mb.emitResult(.shift_left_logical, i32_t, &.{ vid.raw(), c_1i.raw() });
    const xi = try mb.emitResult(.bitwise_and, i32_t, &.{ shifted.raw(), c_2i.raw() });
    const yi = try mb.emitResult(.bitwise_and, i32_t, &.{ vid.raw(), c_2i.raw() });
    const xf = try mb.emitResult(.convert_s_to_f, f32_t, &.{xi.raw()});
    const yf = try mb.emitResult(.convert_s_to_f, f32_t, &.{yi.raw()});
    const sx = try mb.emitResult(.f_mul, f32_t, &.{ xf.raw(), c_2f.raw() });
    const sy = try mb.emitResult(.f_mul, f32_t, &.{ yf.raw(), c_2f.raw() });
    const nx = try mb.emitResult(.f_sub, f32_t, &.{ sx.raw(), c_1f.raw() });
    const ny = try mb.emitResult(.f_sub, f32_t, &.{ sy.raw(), c_1f.raw() });
    const pos = try mb.compositeConstruct(v4f_t, &.{ nx.raw(), ny.raw(), c_0f.raw(), c_1f.raw() });
    try mb.store(pos_var.raw(), pos.raw());
    try mb.ret();
    try mb.endFunction();

    try mb.addEntryPoint(.vertex, main_fn, "main", &.{ vid_var, pos_var });
    return mb.finalizeBytes(allocator);
}

/// Emit a solid-color fragment shader reading `vec4 color` at `set=0, binding=0`.
pub fn buildSolidColorFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    var mb = module.ModuleBuilder.init(allocator);
    defer mb.deinit();

    try mb.addCapability(.shader);
    try mb.setMemoryModel(.logical, .glsl450);

    const void_t = try mb.typeVoid();
    const fn_t = try mb.typeFunction(void_t, &.{});
    const f32_t = try mb.typeFloat(32);
    const v4f_t = try mb.typeVector(f32_t, 4);
    const ubo_t = try mb.typeStruct(&.{v4f_t});
    try mb.decorate(ubo_t.raw(), .block, &.{});
    try mb.memberDecorate(ubo_t, 0, .offset, &.{0});

    const ptr_ubo = try mb.typePointer(.uniform, ubo_t);
    const ptr_ubo_v4f = try mb.typePointer(.uniform, v4f_t);
    const ptr_out_v4f = try mb.typePointer(.output, v4f_t);

    const ubo_var = try mb.globalVar(ptr_ubo, .uniform);
    const out_var = try mb.globalVar(ptr_out_v4f, .output);
    try mb.decorate(ubo_var.raw(), .descriptor_set, &.{0});
    try mb.decorate(ubo_var.raw(), .binding, &.{0});
    try mb.decorate(out_var.raw(), .location, &.{0});

    const c_0i = try mb.constI32(0);
    const main_fn = try mb.beginFunction(void_t, fn_t);
    _ = try mb.label();
    const ptr_col = try mb.accessChain(ptr_ubo_v4f, ubo_var.raw(), &.{c_0i.raw()});
    const col = try mb.load(v4f_t, ptr_col.raw());
    try mb.store(out_var.raw(), col.raw());
    try mb.ret();
    try mb.endFunction();

    try mb.addEntryPoint(.fragment, main_fn, "main", &.{out_var});
    try mb.addExecutionMode(main_fn, .origin_upper_left, &.{});
    return mb.finalizeBytes(allocator);
}

/// Emit an analytic SDF rounded-rectangle fragment shader with `std140` block:
///   offset 0:  vec4 rect_xywh
///   offset 16: vec4 color_premul
///   offset 32: vec4 radius_aa_pad (x = radius, y = aa_px)
pub fn buildRoundedRectFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    var mb = module.ModuleBuilder.init(allocator);
    defer mb.deinit();

    try mb.addCapability(.shader);
    _ = try mb.importGlslStd450();
    try mb.setMemoryModel(.logical, .glsl450);

    const void_t = try mb.typeVoid();
    const fn_t = try mb.typeFunction(void_t, &.{});
    const f32_t = try mb.typeFloat(32);
    const v2f_t = try mb.typeVector(f32_t, 2);
    const v4f_t = try mb.typeVector(f32_t, 4);

    const ubo_t = try mb.typeStruct(&.{ v4f_t, v4f_t, v4f_t });
    try mb.decorate(ubo_t.raw(), .block, &.{});
    try mb.memberDecorate(ubo_t, 0, .offset, &.{0});
    try mb.memberDecorate(ubo_t, 1, .offset, &.{16});
    try mb.memberDecorate(ubo_t, 2, .offset, &.{32});

    const ptr_ubo = try mb.typePointer(.uniform, ubo_t);
    const ptr_ubo_v4f = try mb.typePointer(.uniform, v4f_t);
    const ptr_in_v4f = try mb.typePointer(.input, v4f_t);
    const ptr_out_v4f = try mb.typePointer(.output, v4f_t);

    const ubo_var = try mb.globalVar(ptr_ubo, .uniform);
    const fc_var = try mb.globalVar(ptr_in_v4f, .input);
    const out_var = try mb.globalVar(ptr_out_v4f, .output);
    try mb.decorate(ubo_var.raw(), .descriptor_set, &.{0});
    try mb.decorate(ubo_var.raw(), .binding, &.{0});
    try mb.decorate(fc_var.raw(), .built_in, &.{@backingInt(spec.BuiltIn.frag_coord)});
    try mb.decorate(out_var.raw(), .location, &.{0});

    const c_0i = try mb.constI32(0);
    const c_1i = try mb.constI32(1);
    const c_2i = try mb.constI32(2);
    const c_0f = try mb.constF32(0.0);
    const c_half = try mb.constF32(0.5);
    const c_1f = try mb.constF32(1.0);
    const v2_zero = try mb.constComposite(v2f_t, &.{ c_0f, c_0f });
    const v2_half = try mb.constComposite(v2f_t, &.{ c_half, c_half });

    const main_fn = try mb.beginFunction(void_t, fn_t);
    _ = try mb.label();

    const p_rect = try mb.load(v4f_t, (try mb.accessChain(ptr_ubo_v4f, ubo_var.raw(), &.{c_0i.raw()})).raw());
    const p_col = try mb.load(v4f_t, (try mb.accessChain(ptr_ubo_v4f, ubo_var.raw(), &.{c_1i.raw()})).raw());
    const p_misc = try mb.load(v4f_t, (try mb.accessChain(ptr_ubo_v4f, ubo_var.raw(), &.{c_2i.raw()})).raw());
    const fc = try mb.load(v4f_t, fc_var.raw());

    const frag_xy = try mb.vectorShuffle(v2f_t, fc.raw(), fc.raw(), &.{ 0, 1 });
    const rect_xy = try mb.vectorShuffle(v2f_t, p_rect.raw(), p_rect.raw(), &.{ 0, 1 });
    const rect_zw = try mb.vectorShuffle(v2f_t, p_rect.raw(), p_rect.raw(), &.{ 2, 3 });
    const half_sz = try mb.emitResult(.f_mul, v2f_t, &.{ rect_zw.raw(), v2_half.raw() });
    const center = try mb.emitResult(.f_add, v2f_t, &.{ rect_xy.raw(), half_sz.raw() });
    const rel = try mb.emitResult(.f_sub, v2f_t, &.{ frag_xy.raw(), center.raw() });
    const abs_rel = try mb.extGlsl(v2f_t, .f_abs, &.{rel.raw()});

    const radius = try mb.compositeExtract(f32_t, p_misc.raw(), 0);
    const aa = try mb.compositeExtract(f32_t, p_misc.raw(), 1);
    const r_vec = try mb.compositeConstruct(v2f_t, &.{ radius.raw(), radius.raw() });
    const q = try mb.emitResult(.f_add, v2f_t, &.{
        (try mb.emitResult(.f_sub, v2f_t, &.{ abs_rel.raw(), half_sz.raw() })).raw(),
        r_vec.raw(),
    });
    const q_pos = try mb.extGlsl(v2f_t, .f_max, &.{ q.raw(), v2_zero.raw() });
    const out_dist = try mb.extGlsl(f32_t, .length, &.{q_pos.raw()});
    const qx = try mb.compositeExtract(f32_t, q.raw(), 0);
    const qy = try mb.compositeExtract(f32_t, q.raw(), 1);
    const in_max = try mb.extGlsl(f32_t, .f_max, &.{ qx.raw(), qy.raw() });
    const in_dist = try mb.extGlsl(f32_t, .f_min, &.{ in_max.raw(), c_0f.raw() });
    const sdf = try mb.emitResult(.f_sub, f32_t, &.{
        (try mb.emitResult(.f_add, f32_t, &.{ out_dist.raw(), in_dist.raw() })).raw(),
        radius.raw(),
    });
    const neg_aa = try mb.emitResult(.f_negate, f32_t, &.{aa.raw()});
    const edge = try mb.extGlsl(f32_t, .smooth_step, &.{ neg_aa.raw(), aa.raw(), sdf.raw() });
    const cov = try mb.emitResult(.f_sub, f32_t, &.{ c_1f.raw(), edge.raw() });
    const out_col = try mb.emitResult(.vector_times_scalar, v4f_t, &.{ p_col.raw(), cov.raw() });

    try mb.store(out_var.raw(), out_col.raw());
    try mb.ret();
    try mb.endFunction();

    try mb.addEntryPoint(.fragment, main_fn, "main", &.{ fc_var, out_var });
    try mb.addExecutionMode(main_fn, .origin_upper_left, &.{});
    return mb.finalizeBytes(allocator);
}

/// Emit a textured quad fragment shader sampling `set=1, binding=0` combined
/// image sampler and multiplying by uniform tint color (`set=0, binding=0`).
pub fn buildTexturedQuadFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    var mb = module.ModuleBuilder.init(allocator);
    defer mb.deinit();

    try mb.addCapability(.shader);
    try mb.setMemoryModel(.logical, .glsl450);

    const void_t = try mb.typeVoid();
    const fn_t = try mb.typeFunction(void_t, &.{});
    const f32_t = try mb.typeFloat(32);
    const v2f_t = try mb.typeVector(f32_t, 2);
    const v4f_t = try mb.typeVector(f32_t, 4);
    const img_t = try mb.typeImage2D(f32_t, .unknown);
    const simp_t = try mb.typeSampledImage(img_t);
    const ubo_t = try mb.typeStruct(&.{v4f_t});
    try mb.decorate(ubo_t.raw(), .block, &.{});
    try mb.memberDecorate(ubo_t, 0, .offset, &.{0});

    const ptr_ubo = try mb.typePointer(.uniform, ubo_t);
    const ptr_ubo_v4f = try mb.typePointer(.uniform, v4f_t);
    const ptr_simp = try mb.typePointer(.uniform_constant, simp_t);
    const ptr_in_v2f = try mb.typePointer(.input, v2f_t);
    const ptr_out_v4f = try mb.typePointer(.output, v4f_t);

    const ubo_var = try mb.globalVar(ptr_ubo, .uniform);
    const tex_var = try mb.globalVar(ptr_simp, .uniform_constant);
    const uv_var = try mb.globalVar(ptr_in_v2f, .input);
    const out_var = try mb.globalVar(ptr_out_v4f, .output);
    try mb.decorate(ubo_var.raw(), .descriptor_set, &.{0});
    try mb.decorate(ubo_var.raw(), .binding, &.{0});
    try mb.decorate(tex_var.raw(), .descriptor_set, &.{1});
    try mb.decorate(tex_var.raw(), .binding, &.{0});
    try mb.decorate(uv_var.raw(), .location, &.{0});
    try mb.decorate(out_var.raw(), .location, &.{0});

    const c_0i = try mb.constI32(0);
    const main_fn = try mb.beginFunction(void_t, fn_t);
    _ = try mb.label();
    const uv = try mb.load(v2f_t, uv_var.raw());
    const samp = try mb.load(simp_t, tex_var.raw());
    const texel = try mb.emitResult(.image_sample_implicit_lod, v4f_t, &.{ samp.raw(), uv.raw() });
    const tint = try mb.load(v4f_t, (try mb.accessChain(ptr_ubo_v4f, ubo_var.raw(), &.{c_0i.raw()})).raw());
    const out_col = try mb.emitResult(.f_mul, v4f_t, &.{ texel.raw(), tint.raw() });
    try mb.store(out_var.raw(), out_col.raw());
    try mb.ret();
    try mb.endFunction();

    try mb.addEntryPoint(.fragment, main_fn, "main", &.{ uv_var, out_var });
    try mb.addExecutionMode(main_fn, .origin_upper_left, &.{});
    return mb.finalizeBytes(allocator);
}

/// Emit the separable 1D Gaussian blur pass fragment shader (`set=1, binding=0`
/// texture, `set=0, binding=0` `BlurUniforms { vec4 dir_step_sigma; vec4 weights }`).
pub fn buildBlurFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    var mb = module.ModuleBuilder.init(allocator);
    defer mb.deinit();

    try mb.addCapability(.shader);
    try mb.setMemoryModel(.logical, .glsl450);

    const void_t = try mb.typeVoid();
    const fn_t = try mb.typeFunction(void_t, &.{});
    const f32_t = try mb.typeFloat(32);
    const v2f_t = try mb.typeVector(f32_t, 2);
    const v4f_t = try mb.typeVector(f32_t, 4);
    const img_t = try mb.typeImage2D(f32_t, .unknown);
    const simp_t = try mb.typeSampledImage(img_t);
    const ubo_t = try mb.typeStruct(&.{ v4f_t, v4f_t });
    try mb.decorate(ubo_t.raw(), .block, &.{});
    try mb.memberDecorate(ubo_t, 0, .offset, &.{0});
    try mb.memberDecorate(ubo_t, 1, .offset, &.{16});

    const ptr_ubo = try mb.typePointer(.uniform, ubo_t);
    const ptr_ubo_v4f = try mb.typePointer(.uniform, v4f_t);
    const ptr_simp = try mb.typePointer(.uniform_constant, simp_t);
    const ptr_in_v2f = try mb.typePointer(.input, v2f_t);
    const ptr_out_v4f = try mb.typePointer(.output, v4f_t);

    const ubo_var = try mb.globalVar(ptr_ubo, .uniform);
    const tex_var = try mb.globalVar(ptr_simp, .uniform_constant);
    const uv_var = try mb.globalVar(ptr_in_v2f, .input);
    const out_var = try mb.globalVar(ptr_out_v4f, .output);
    try mb.decorate(ubo_var.raw(), .descriptor_set, &.{0});
    try mb.decorate(ubo_var.raw(), .binding, &.{0});
    try mb.decorate(tex_var.raw(), .descriptor_set, &.{1});
    try mb.decorate(tex_var.raw(), .binding, &.{0});
    try mb.decorate(uv_var.raw(), .location, &.{0});
    try mb.decorate(out_var.raw(), .location, &.{0});

    const c_0i = try mb.constI32(0);
    const c_1i = try mb.constI32(1);
    const main_fn = try mb.beginFunction(void_t, fn_t);
    _ = try mb.label();
    const uv = try mb.load(v2f_t, uv_var.raw());
    const samp = try mb.load(simp_t, tex_var.raw());
    const step_v4 = try mb.load(v4f_t, (try mb.accessChain(ptr_ubo_v4f, ubo_var.raw(), &.{c_0i.raw()})).raw());
    const w_v4 = try mb.load(v4f_t, (try mb.accessChain(ptr_ubo_v4f, ubo_var.raw(), &.{c_1i.raw()})).raw());
    const step_xy = try mb.vectorShuffle(v2f_t, step_v4.raw(), step_v4.raw(), &.{ 0, 1 });
    const w0 = try mb.compositeExtract(f32_t, w_v4.raw(), 0);
    const w1 = try mb.compositeExtract(f32_t, w_v4.raw(), 1);

    const c0 = try mb.emitResult(.image_sample_implicit_lod, v4f_t, &.{ samp.raw(), uv.raw() });
    const uv_p1 = try mb.emitResult(.f_add, v2f_t, &.{ uv.raw(), step_xy.raw() });
    const uv_m1 = try mb.emitResult(.f_sub, v2f_t, &.{ uv.raw(), step_xy.raw() });
    const cp1 = try mb.emitResult(.image_sample_implicit_lod, v4f_t, &.{ samp.raw(), uv_p1.raw() });
    const cm1 = try mb.emitResult(.image_sample_implicit_lod, v4f_t, &.{ samp.raw(), uv_m1.raw() });

    const acc0 = try mb.emitResult(.vector_times_scalar, v4f_t, &.{ c0.raw(), w0.raw() });
    const tap1 = try mb.emitResult(.vector_times_scalar, v4f_t, &.{ (try mb.emitResult(.f_add, v4f_t, &.{ cp1.raw(), cm1.raw() })).raw(), w1.raw() });
    const out_col = try mb.emitResult(.f_add, v4f_t, &.{ acc0.raw(), tap1.raw() });
    try mb.store(out_var.raw(), out_col.raw());
    try mb.ret();
    try mb.endFunction();

    try mb.addEntryPoint(.fragment, main_fn, "main", &.{ uv_var, out_var });
    try mb.addExecutionMode(main_fn, .origin_upper_left, &.{});
    return mb.finalizeBytes(allocator);
}

/// Emit the `spec/44-material-abi.md` `demo.foil` fragment shader in pure Zig
/// SPIR-V using `set=2` bindings for `art` (b0) and `mask` (b1) and `set=3, b0`
/// for the 48-byte `FoilParams` uniform block!
pub fn buildFoilFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    var mb = module.ModuleBuilder.init(allocator);
    defer mb.deinit();

    try mb.addCapability(.shader);
    _ = try mb.importGlslStd450();
    try mb.setMemoryModel(.logical, .glsl450);

    const void_t = try mb.typeVoid();
    const fn_t = try mb.typeFunction(void_t, &.{});
    const f32_t = try mb.typeFloat(32);
    const v2f_t = try mb.typeVector(f32_t, 2);
    const v3f_t = try mb.typeVector(f32_t, 3);
    const v4f_t = try mb.typeVector(f32_t, 4);
    const img_t = try mb.typeImage2D(f32_t, .unknown);
    const simp_t = try mb.typeSampledImage(img_t);

    const foil_t = try mb.typeStruct(&.{ v4f_t, v4f_t, v4f_t });
    try mb.decorate(foil_t.raw(), .block, &.{});
    try mb.memberDecorate(foil_t, 0, .offset, &.{0});
    try mb.memberDecorate(foil_t, 1, .offset, &.{16});
    try mb.memberDecorate(foil_t, 2, .offset, &.{32});

    const ptr_ubo = try mb.typePointer(.uniform, foil_t);
    const ptr_ubo_v4f = try mb.typePointer(.uniform, v4f_t);
    const ptr_simp = try mb.typePointer(.uniform_constant, simp_t);
    const ptr_in_v2f = try mb.typePointer(.input, v2f_t);
    const ptr_out_v4f = try mb.typePointer(.output, v4f_t);

    const art_var = try mb.globalVar(ptr_simp, .uniform_constant);
    const mask_var = try mb.globalVar(ptr_simp, .uniform_constant);
    const ubo_var = try mb.globalVar(ptr_ubo, .uniform);
    const uv_var = try mb.globalVar(ptr_in_v2f, .input);
    const out_var = try mb.globalVar(ptr_out_v4f, .output);
    try mb.decorate(art_var.raw(), .descriptor_set, &.{2});
    try mb.decorate(art_var.raw(), .binding, &.{0});
    try mb.decorate(mask_var.raw(), .descriptor_set, &.{2});
    try mb.decorate(mask_var.raw(), .binding, &.{1});
    try mb.decorate(ubo_var.raw(), .descriptor_set, &.{3});
    try mb.decorate(ubo_var.raw(), .binding, &.{0});
    try mb.decorate(uv_var.raw(), .location, &.{0});
    try mb.decorate(out_var.raw(), .location, &.{0});

    const c_0i = try mb.constI32(0);
    const c_1i = try mb.constI32(1);
    const c_2i = try mb.constI32(2);
    const c_0f = try mb.constF32(0.0);
    const c_1f = try mb.constF32(1.0);
    const c_012 = try mb.constF32(0.12);
    const c_020 = try mb.constF32(0.2);
    const c_08 = try mb.constF32(0.8);
    const c_06 = try mb.constF32(0.6);
    const c_eps = try mb.constF32(0.001);
    const dir = try mb.constComposite(v2f_t, &.{ c_08, c_06 });

    const main_fn = try mb.beginFunction(void_t, fn_t);
    _ = try mb.label();
    const uv = try mb.load(v2f_t, uv_var.raw());
    const base = try mb.emitResult(.image_sample_implicit_lod, v4f_t, &.{ (try mb.load(simp_t, art_var.raw())).raw(), uv.raw() });
    const mask_col = try mb.emitResult(.image_sample_implicit_lod, v4f_t, &.{ (try mb.load(simp_t, mask_var.raw())).raw(), uv.raw() });
    const mask_r = try mb.compositeExtract(f32_t, mask_col.raw(), 0);

    const pt_tilt = try mb.load(v4f_t, (try mb.accessChain(ptr_ubo_v4f, ubo_var.raw(), &.{c_0i.raw()})).raw());
    const sz_str = try mb.load(v4f_t, (try mb.accessChain(ptr_ubo_v4f, ubo_var.raw(), &.{c_1i.raw()})).raw());
    const tint_op = try mb.load(v4f_t, (try mb.accessChain(ptr_ubo_v4f, ubo_var.raw(), &.{c_2i.raw()})).raw());

    const ptr_xy = try mb.vectorShuffle(v2f_t, pt_tilt.raw(), pt_tilt.raw(), &.{ 0, 1 });
    const yaw = try mb.compositeExtract(f32_t, pt_tilt.raw(), 3);
    const strength = try mb.compositeExtract(f32_t, sz_str.raw(), 2);
    const opacity = try mb.compositeExtract(f32_t, tint_op.raw(), 3);
    const delta = try mb.emitResult(.f_sub, v2f_t, &.{ uv.raw(), ptr_xy.raw() });
    const stripe = try mb.emitResult(.f_add, f32_t, &.{
        (try mb.emitResult(.dot, f32_t, &.{ delta.raw(), dir.raw() })).raw(),
        (try mb.emitResult(.f_mul, f32_t, &.{ yaw.raw(), c_020.raw() })).raw(),
    });
    const fw = try mb.emitResult(.fwidth, f32_t, &.{stripe.raw()});
    const width = try mb.extGlsl(f32_t, .f_max, &.{ fw.raw(), c_eps.raw() });
    const edge_hi = try mb.emitResult(.f_add, f32_t, &.{ c_012.raw(), width.raw() });
    const abs_s = try mb.extGlsl(f32_t, .f_abs, &.{stripe.raw()});
    const glow = try mb.emitResult(.f_sub, f32_t, &.{
        c_1f.raw(),
        (try mb.extGlsl(f32_t, .smooth_step, &.{ c_0f.raw(), edge_hi.raw(), abs_s.raw() })).raw(),
    });
    const amount = try mb.extGlsl(f32_t, .f_clamp, &.{
        (try mb.emitResult(.f_mul, f32_t, &.{
            (try mb.emitResult(.f_mul, f32_t, &.{ mask_r.raw(), glow.raw() })).raw(),
            strength.raw(),
        })).raw(),
        c_0f.raw(),
        c_1f.raw(),
    });

    const base_rgb = try mb.vectorShuffle(v3f_t, base.raw(), base.raw(), &.{ 0, 1, 2 });
    const base_a = try mb.compositeExtract(f32_t, base.raw(), 3);
    const tint_rgb = try mb.vectorShuffle(v3f_t, tint_op.raw(), tint_op.raw(), &.{ 0, 1, 2 });
    const premul_tint = try mb.emitResult(.vector_times_scalar, v3f_t, &.{ tint_rgb.raw(), base_a.raw() });
    const amt_v3 = try mb.compositeConstruct(v3f_t, &.{ amount.raw(), amount.raw(), amount.raw() });
    const rgb = try mb.extGlsl(v3f_t, .f_mix, &.{ base_rgb.raw(), premul_tint.raw(), amt_v3.raw() });
    const r = try mb.compositeExtract(f32_t, rgb.raw(), 0);
    const g = try mb.compositeExtract(f32_t, rgb.raw(), 1);
    const b = try mb.compositeExtract(f32_t, rgb.raw(), 2);
    const merged = try mb.compositeConstruct(v4f_t, &.{ r.raw(), g.raw(), b.raw(), base_a.raw() });
    const op_clamped = try mb.extGlsl(f32_t, .f_clamp, &.{ opacity.raw(), c_0f.raw(), c_1f.raw() });
    const final_col = try mb.emitResult(.vector_times_scalar, v4f_t, &.{ merged.raw(), op_clamped.raw() });

    try mb.store(out_var.raw(), final_col.raw());
    try mb.ret();
    try mb.endFunction();

    try mb.addEntryPoint(.fragment, main_fn, "foil_main", &.{ uv_var, out_var });
    try mb.addExecutionMode(main_fn, .origin_upper_left, &.{});
    return mb.finalizeBytes(allocator);
}

/// Pure-Zig SPIR-V 1.3 procedural holographic foil & Afterglow card material
/// compatible with `buildUiQuadVert` (`set=0, b1` `ClipUniforms`, `set=0, b2`
/// `FoilParams` 48 B std140). Clips cleanly to rounded card SDF (`in_rect`, `in_params.x`).
pub fn buildUiFoilFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    var mb = module.ModuleBuilder.init(allocator);
    defer mb.deinit();

    try mb.addCapability(.shader);
    _ = try mb.importGlslStd450();
    try mb.setMemoryModel(.logical, .glsl450);

    const void_t = try mb.typeVoid();
    const fn_t = try mb.typeFunction(void_t, &.{});
    const f32_t = try mb.typeFloat(32);
    const bool_t = try mb.typeBool();
    const v2f_t = try mb.typeVector(f32_t, 2);
    const v3f_t = try mb.typeVector(f32_t, 3);
    const v4f_t = try mb.typeVector(f32_t, 4);

    const ptr_in_v2f = try mb.typePointer(.input, v2f_t);
    const ptr_in_v4f = try mb.typePointer(.input, v4f_t);
    const ptr_out_v4f = try mb.typePointer(.output, v4f_t);

    const fc_var = try mb.globalVar(ptr_in_v4f, .input);
    const in_uv = try mb.globalVar(ptr_in_v2f, .input);
    const in_col = try mb.globalVar(ptr_in_v4f, .input);
    const in_params = try mb.globalVar(ptr_in_v4f, .input);
    const in_rect = try mb.globalVar(ptr_in_v4f, .input);
    const out_var = try mb.globalVar(ptr_out_v4f, .output);

    try mb.decorate(fc_var.raw(), .built_in, &.{@backingInt(spec.BuiltIn.frag_coord)});
    try mb.decorate(in_uv.raw(), .location, &.{0});
    try mb.decorate(in_col.raw(), .location, &.{1});
    try mb.decorate(in_params.raw(), .location, &.{2});
    try mb.decorate(in_rect.raw(), .location, &.{3});
    try mb.decorate(out_var.raw(), .location, &.{0});

    const clip_d = try declareClipUbo(&mb, f32_t, bool_t, v2f_t, v4f_t, fc_var);

    // FoilParams UBO at set=0, binding=2 (matches `abi.FoilParams` 48 B std140).
    const foil_t = try mb.typeStruct(&.{ v4f_t, v4f_t, v4f_t });
    try mb.decorate(foil_t.raw(), .block, &.{});
    try mb.memberDecorate(foil_t, 0, .offset, &.{0});
    try mb.memberDecorate(foil_t, 1, .offset, &.{16});
    try mb.memberDecorate(foil_t, 2, .offset, &.{32});
    const ptr_foil = try mb.typePointer(.uniform, foil_t);
    const foil_var = try mb.globalVar(ptr_foil, .uniform);
    try mb.decorate(foil_var.raw(), .descriptor_set, &.{0});
    try mb.decorate(foil_var.raw(), .binding, &.{2});

    const c_0f = clip_d.c_0f;
    const c_half = clip_d.c_half;
    const c_neg_half = clip_d.c_neg_half;
    const c_1f = clip_d.c_1f;
    const c_028 = try mb.constF32(0.28);
    const c_055 = try mb.constF32(0.55);
    const c_neg6 = try mb.constF32(-6.0);
    const c_4f = try mb.constF32(4.0);
    const c_628 = try mb.constF32(6.2831853);
    const c_ph_g = try mb.constF32(2.0943951);
    const c_ph_b = try mb.constF32(4.1887902);
    const c_025 = try mb.constF32(0.25);

    const main_fn = try mb.beginFunction(void_t, fn_t);
    _ = try mb.label();

    const fc = try mb.load(v4f_t, fc_var.raw());
    const uv = try mb.load(v2f_t, in_uv.raw());
    const col = try mb.load(v4f_t, in_col.raw());
    const params = try mb.load(v4f_t, in_params.raw());
    const rloc = try mb.load(v4f_t, in_rect.raw());

    const f_pt = try mb.load(v4f_t, (try mb.accessChain(clip_d.ptr_ubo_v4f, foil_var.raw(), &.{(try mb.constI32(0)).raw()})).raw());
    const f_sp = try mb.load(v4f_t, (try mb.accessChain(clip_d.ptr_ubo_v4f, foil_var.raw(), &.{(try mb.constI32(1)).raw()})).raw());
    const f_to = try mb.load(v4f_t, (try mb.accessChain(clip_d.ptr_ubo_v4f, foil_var.raw(), &.{(try mb.constI32(2)).raw()})).raw());

    const fxy = try mb.vectorShuffle(v2f_t, fc.raw(), fc.raw(), &.{ 0, 1 });
    const center = try mb.vectorShuffle(v2f_t, rloc.raw(), rloc.raw(), &.{ 0, 1 });
    const half_sz = try mb.vectorShuffle(v2f_t, rloc.raw(), rloc.raw(), &.{ 2, 3 });
    const radius = try mb.compositeExtract(f32_t, params.raw(), 0);

    // Card rounded-rect SDF coverage.
    const p = try mb.extGlsl(v2f_t, .f_abs, &.{
        (try mb.emitResult(.f_sub, v2f_t, &.{ fxy.raw(), center.raw() })).raw(),
    });
    const r_vec = try mb.compositeConstruct(v2f_t, &.{ radius.raw(), radius.raw() });
    const q = try mb.emitResult(.f_add, v2f_t, &.{
        (try mb.emitResult(.f_sub, v2f_t, &.{ p.raw(), half_sz.raw() })).raw(),
        r_vec.raw(),
    });
    const q_pos = try mb.extGlsl(v2f_t, .f_max, &.{ q.raw(), clip_d.v2_zero.raw() });
    const out_d = try mb.extGlsl(f32_t, .length, &.{q_pos.raw()});
    const qx = try mb.compositeExtract(f32_t, q.raw(), 0);
    const qy = try mb.compositeExtract(f32_t, q.raw(), 1);
    const in_d = try mb.extGlsl(f32_t, .f_min, &.{
        (try mb.extGlsl(f32_t, .f_max, &.{ qx.raw(), qy.raw() })).raw(),
        c_0f.raw(),
    });
    const sdf = try mb.emitResult(.f_sub, f32_t, &.{
        (try mb.emitResult(.f_add, f32_t, &.{ out_d.raw(), in_d.raw() })).raw(),
        radius.raw(),
    });
    const cov_card = try mb.emitResult(.f_sub, f32_t, &.{
        c_1f.raw(),
        (try mb.extGlsl(f32_t, .smooth_step, &.{ c_neg_half.raw(), c_half.raw(), sdf.raw() })).raw(),
    });

    // Pointer-driven specular glare lobe.
    const ptr_uv = try mb.vectorShuffle(v2f_t, f_pt.raw(), f_pt.raw(), &.{ 0, 1 });
    const pitch = try mb.compositeExtract(f32_t, f_pt.raw(), 2);
    const yaw = try mb.compositeExtract(f32_t, f_pt.raw(), 3);
    const strength = try mb.compositeExtract(f32_t, f_sp.raw(), 2);
    const phase = try mb.compositeExtract(f32_t, f_sp.raw(), 3);
    const tint_rgb = try mb.vectorShuffle(v3f_t, f_to.raw(), f_to.raw(), &.{ 0, 1, 2 });
    const opacity = try mb.compositeExtract(f32_t, f_to.raw(), 3);

    const d_uv = try mb.emitResult(.f_sub, v2f_t, &.{ uv.raw(), ptr_uv.raw() });
    const d2 = try mb.emitResult(.dot, f32_t, &.{ d_uv.raw(), d_uv.raw() });
    const glare_exp = try mb.extGlsl(f32_t, .exp, &.{
        (try mb.emitResult(.f_mul, f32_t, &.{ d2.raw(), c_neg6.raw() })).raw(),
    });
    const glare_s = try mb.emitResult(.f_mul, f32_t, &.{ glare_exp.raw(), strength.raw() });

    // Diagonal cosine iridescence driven by UV, tilt (pitch - yaw), and phase.
    const u = try mb.compositeExtract(f32_t, uv.raw(), 0);
    const v = try mb.compositeExtract(f32_t, uv.raw(), 1);
    const diag = try mb.emitResult(.f_mul, f32_t, &.{
        (try mb.emitResult(.f_add, f32_t, &.{ u.raw(), v.raw() })).raw(),
        c_628.raw(),
    });
    const tilt_term = try mb.emitResult(.f_mul, f32_t, &.{
        (try mb.emitResult(.f_sub, f32_t, &.{ pitch.raw(), yaw.raw() })).raw(),
        c_4f.raw(),
    });
    const ph_base = try mb.emitResult(.f_add, f32_t, &.{
        (try mb.emitResult(.f_add, f32_t, &.{ diag.raw(), tilt_term.raw() })).raw(),
        phase.raw(),
    });
    const sr = try mb.emitResult(.f_add, f32_t, &.{
        c_half.raw(),
        (try mb.emitResult(.f_mul, f32_t, &.{ c_half.raw(), (try mb.extGlsl(f32_t, .cos, &.{ph_base.raw()})).raw() })).raw(),
    });
    const sg = try mb.emitResult(.f_add, f32_t, &.{
        c_half.raw(),
        (try mb.emitResult(.f_mul, f32_t, &.{
            c_half.raw(),
            (try mb.extGlsl(f32_t, .cos, &.{(try mb.emitResult(.f_add, f32_t, &.{ ph_base.raw(), c_ph_g.raw() })).raw()})).raw(),
        })).raw(),
    });
    const sb = try mb.emitResult(.f_add, f32_t, &.{
        c_half.raw(),
        (try mb.emitResult(.f_mul, f32_t, &.{
            c_half.raw(),
            (try mb.extGlsl(f32_t, .cos, &.{(try mb.emitResult(.f_add, f32_t, &.{ ph_base.raw(), c_ph_b.raw() })).raw()})).raw(),
        })).raw(),
    });
    const sheen_v = try mb.compositeConstruct(v3f_t, &.{ sr.raw(), sg.raw(), sb.raw() });
    const irid_scale = try mb.emitResult(.f_mul, f32_t, &.{ c_028.raw(), strength.raw() });
    const irid_rgb = try mb.emitResult(.vector_times_scalar, v3f_t, &.{
        (try mb.emitResult(.f_mul, v3f_t, &.{ sheen_v.raw(), tint_rgb.raw() })).raw(),
        irid_scale.raw(),
    });

    const glare_rgb = try mb.emitResult(.vector_times_scalar, v3f_t, &.{
        tint_rgb.raw(),
        (try mb.emitResult(.f_mul, f32_t, &.{ glare_s.raw(), c_055.raw() })).raw(),
    });
    const rim = try mb.emitResult(.f_mul, f32_t, &.{
        (try mb.extGlsl(f32_t, .smooth_step, &.{ c_neg6.raw(), c_0f.raw(), sdf.raw() })).raw(),
        c_025.raw(),
    });
    const rim_rgb = try mb.emitResult(.vector_times_scalar, v3f_t, &.{ tint_rgb.raw(), rim.raw() });

    const base_rgb = try mb.vectorShuffle(v3f_t, col.raw(), col.raw(), &.{ 0, 1, 2 });
    const lit_a = try mb.emitResult(.f_add, v3f_t, &.{ base_rgb.raw(), irid_rgb.raw() });
    const lit_b = try mb.emitResult(.f_add, v3f_t, &.{ lit_a.raw(), glare_rgb.raw() });
    const lit_c = try mb.emitResult(.f_add, v3f_t, &.{ lit_b.raw(), rim_rgb.raw() });
    const lit_clamped = try mb.extGlsl(v3f_t, .f_clamp, &.{
        lit_c.raw(),
        (try mb.compositeConstruct(v3f_t, &.{ c_0f.raw(), c_0f.raw(), c_0f.raw() })).raw(),
        (try mb.compositeConstruct(v3f_t, &.{ c_1f.raw(), c_1f.raw(), c_1f.raw() })).raw(),
    });
    const cr = try mb.compositeExtract(f32_t, lit_clamped.raw(), 0);
    const cg = try mb.compositeExtract(f32_t, lit_clamped.raw(), 1);
    const cb = try mb.compositeExtract(f32_t, lit_clamped.raw(), 2);
    const merged = try mb.compositeConstruct(v4f_t, &.{ cr.raw(), cg.raw(), cb.raw(), c_1f.raw() });

    const op_clamped = try mb.extGlsl(f32_t, .f_clamp, &.{ opacity.raw(), c_0f.raw(), c_1f.raw() });
    const alpha = try mb.emitResult(.f_mul, f32_t, &.{ cov_card.raw(), op_clamped.raw() });
    const foil_col = try mb.emitResult(.vector_times_scalar, v4f_t, &.{ merged.raw(), alpha.raw() });
    const out_col = try emitRoundedClipMultiply(&mb, clip_d, foil_col);

    try mb.store(out_var.raw(), out_col.raw());
    try mb.ret();
    try mb.endFunction();

    try mb.addEntryPoint(.fragment, main_fn, "main", &.{ fc_var, in_uv, in_col, in_params, in_rect, out_var });
    try mb.addExecutionMode(main_fn, .origin_upper_left, &.{});
    return mb.finalizeBytes(allocator);
}

test "all pure-Zig emitted SPIR-V shaders pass structural validator and reflection" {
    const alloc = std.testing.allocator;
    const built = [_]struct { name: []const u8, bytes: []align(4) u8, model: spec.ExecutionModel, entry: []const u8 }{
        .{ .name = "ui_quad.vert", .bytes = try buildUiQuadVert(alloc), .model = .vertex, .entry = "main" },
        .{ .name = "ui_solid.frag", .bytes = try buildUiSolidFrag(alloc), .model = .fragment, .entry = "main" },
        .{ .name = "ui_gradient.frag", .bytes = try buildGradientFrag(alloc), .model = .fragment, .entry = "main" },
        .{ .name = "ui_shape.frag", .bytes = try buildUiShapeFrag(alloc), .model = .fragment, .entry = "main" },
        .{ .name = "ui_textured.frag", .bytes = try buildUiSampledFrag(alloc, false), .model = .fragment, .entry = "main" },
        .{ .name = "ui_glyph.frag", .bytes = try buildUiSampledFrag(alloc, true), .model = .fragment, .entry = "main" },
        .{ .name = "ui_blur.frag", .bytes = try buildUiBlurFrag(alloc), .model = .fragment, .entry = "main" },
        .{ .name = "ui_downsample.frag", .bytes = try buildUiDownsampleFrag(alloc), .model = .fragment, .entry = "main" },
        .{ .name = "ui_foil.frag", .bytes = try buildUiFoilFrag(alloc), .model = .fragment, .entry = "main" },
        .{ .name = "fullscreen.vert", .bytes = try buildFullscreenVert(alloc), .model = .vertex, .entry = "main" },
        .{ .name = "solid.frag", .bytes = try buildSolidColorFrag(alloc), .model = .fragment, .entry = "main" },
        .{ .name = "rounded_rect.frag", .bytes = try buildRoundedRectFrag(alloc), .model = .fragment, .entry = "main" },
        .{ .name = "textured_quad.frag", .bytes = try buildTexturedQuadFrag(alloc), .model = .fragment, .entry = "main" },
        .{ .name = "blur.frag", .bytes = try buildBlurFrag(alloc), .model = .fragment, .entry = "main" },
        .{ .name = "foil.frag", .bytes = try buildFoilFrag(alloc), .model = .fragment, .entry = "foil_main" },
    };
    defer for (built) |item| alloc.free(item.bytes);

    for (built) |item| {
        const words = std.mem.bytesAsSlice(u32, item.bytes);
        const rep = try validator.validate(alloc, words);
        try std.testing.expectEqual(@as(usize, 1), rep.entry_point_count);
        try std.testing.expectEqual(@as(usize, 1), rep.function_count);

        var info = try reflect.reflect(alloc, words);
        defer info.deinit();
        try std.testing.expectEqual(item.model, info.entries.items[0].model);
        try std.testing.expectEqualStrings(item.entry, info.entries.items[0].name);
    }

    // Verify foil shader reflects exact spec/44 descriptor sets 2 & 3!
    const foil_words = std.mem.bytesAsSlice(u32, built[14].bytes);
    var foil_info = try reflect.reflect(alloc, foil_words);
    defer foil_info.deinit();
    try std.testing.expect(foil_info.findBinding(2, 0) != null); // art
    try std.testing.expect(foil_info.findBinding(2, 1) != null); // mask
    try std.testing.expect(foil_info.findBinding(3, 0) != null); // FoilParams UBO
}
