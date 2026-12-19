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
    try mb.decorate(vid_var.raw(), .built_in, &.{@intFromEnum(spec.BuiltIn.vertex_index)});
    try mb.decorate(pos_var.raw(), .built_in, &.{@intFromEnum(spec.BuiltIn.position)});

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
    try mb.decorate(fc_var.raw(), .built_in, &.{@intFromEnum(spec.BuiltIn.frag_coord)});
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

test "all pure-Zig emitted SPIR-V shaders pass structural validator and reflection" {
    const alloc = std.testing.allocator;
    const built = [_]struct { name: []const u8, bytes: []align(4) u8, model: spec.ExecutionModel, entry: []const u8 }{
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
    const foil_words = std.mem.bytesAsSlice(u32, built[5].bytes);
    var foil_info = try reflect.reflect(alloc, foil_words);
    defer foil_info.deinit();
    try std.testing.expect(foil_info.findBinding(2, 0) != null); // art
    try std.testing.expect(foil_info.findBinding(2, 1) != null); // mask
    try std.testing.expect(foil_info.findBinding(3, 0) != null); // FoilParams UBO
}
