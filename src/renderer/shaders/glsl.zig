//! GLSL ES 3.00 versions of the UI shaders in `ui.zig`, for WebGL2, which
//! takes no SPIR-V. Each stage does the same sums as its Zig twin: change them
//! together.
//!
//! OpenGL keeps a picture's first row at the bottom. Passes that draw into a
//! texture are flipped (`frame.w` is 1), so a texture's first row is the top
//! one, as everywhere else in the renderer; the page's canvas is not.
//! Custom materials (`View.material`) have no GLSL version.
const std = @import("std");
const gpu = @import("gpu");
const shaders = @import("../shaders.zig");

const vertex: [:0]const u8 =
    \\#version 300 es
    \\precision highp float;
    \\layout(location=0) in vec2 inPos;
    \\layout(location=1) in vec2 inUv;
    \\layout(location=2) in vec4 inCol;
    \\layout(location=3) in vec4 inParams;
    \\layout(location=4) in vec4 inRect;
    \\layout(location=5) in vec4 inLocal;
    \\uniform vec4 frame[1];
    \\out vec2 uv; out vec4 col; out vec4 params; out vec4 rect; out vec2 local;
    \\flat out vec2 flip;
    \\void main() {
    \\  vec4 vp = frame[0];
    \\  vec2 ndc = vec2(inPos.x / vp.x * 2.0 - 1.0, 1.0 - inPos.y / vp.y * 2.0);
    \\  if (vp.w > 0.5) ndc.y = -ndc.y;
    \\  float w = inLocal.z > 0.0 ? inLocal.z : 1.0;
    \\  gl_Position = vec4(ndc * w, 0.0, w);
    \\  local = inLocal.w > 0.5 ? inLocal.xy : inPos;
    \\  uv = inUv; col = inCol; params = inParams; rect = inRect;
    \\  flip = vec2(vp.w, vp.y);
    \\}
;

const common =
    \\#version 300 es
    \\precision highp float;
    \\in vec2 uv; in vec4 col; in vec4 params; in vec4 rect; in vec2 local;
    \\flat in vec2 flip;
    \\uniform vec4 clip[30];
    \\out vec4 outCol;
    \\float clamp01(float x) { return clamp(x, 0.0, 1.0); }
    \\float sstep(float a, float b, float x) { float t = clamp01((x - a) / (b - a)); return t * t * (3.0 - 2.0 * t); }
    \\float cornerRadius(vec2 p, vec4 r, vec4 radii) {
    \\  bool px = p.x > r.x;
    \\  return p.y > r.y ? (px ? radii.z : radii.w) : (px ? radii.y : radii.x);
    \\}
    \\float superNorm5(vec2 v) {
    \\  float m = max(max(v.x, v.y), 1e-20);
    \\  vec2 a = v / m;
    \\  return m * exp(log(a.x*a.x*a.x*a.x*a.x + a.y*a.y*a.y*a.y*a.y) * 0.2);
    \\}
    \\float sdf(vec2 p, vec4 r, float sr) {
    \\  bool squircle = sr < 0.0;
    \\  float radius = squircle ? min(-sr * 1.528, min(r.z, r.w)) : sr;
    \\  vec2 q = abs(p - r.xy) - r.zw + vec2(radius);
    \\  vec2 qp = max(q, vec2(0.0));
    \\  return (squircle ? superNorm5(qp) : length(qp)) + min(max(q.x, q.y), 0.0) - radius;
    \\}
    \\float cover(vec2 p, vec4 r, float radius) { return 1.0 - sstep(-0.5, 0.5, sdf(p, r, radius)); }
    \\vec4 clipped(vec4 c) {
    \\  vec3 at = vec3(gl_FragCoord.x, flip.x > 0.5 ? gl_FragCoord.y : flip.y - gl_FragCoord.y, 1.0);
    \\  float cov = 1.0;
    \\  for (int s = 0; s < 30; s += 5) {
    \\    if (clip[s + 2].w > 0.5) {
    \\      float lw = dot(clip[s + 4].xyz, at);
    \\      vec2 p = vec2(dot(clip[s + 2].xyz, at), dot(clip[s + 3].xyz, at)) / (abs(lw) > 1e-6 ? lw : 1e-6);
    \\      cov *= cover(p, clip[s], cornerRadius(p, clip[s], clip[s + 1]));
    \\    }
    \\  }
    \\  return c * cov;
    \\}
    \\
;

const solid: [:0]const u8 = common ++
    \\void main() { outCol = clipped(col); }
;

const gradient: [:0]const u8 = common ++
    \\uniform vec4 grad[11];
    \\float turnOf(float y, float x) {
    \\  float ax = abs(x), ay = abs(y);
    \\  float a = min(ax, ay) / max(max(ax, ay), 1e-20), q = a * a;
    \\  float r = ((-0.0464964749 * q + 0.15931422) * q - 0.327622764) * q * a + a;
    \\  if (ay > ax) r = 1.57079637 - r;
    \\  if (x < 0.0) r = 3.14159274 - r;
    \\  return y < 0.0 ? -r : r;
    \\}
    \\void main() {
    \\  float mode = grad[10].x;
    \\  float turn = (turnOf(uv.y, uv.x) - grad[10].y) * 0.159154943;
    \\  float t = mode > 2.5 ? turn - floor(turn) : mode > 0.5 ? length(uv) : uv.x;
    \\  vec4 result = grad[0];
    \\  float prev = grad[8].x;
    \\  for (int i = 1; i < 8; i++) {
    \\    float pos = grad[8 + i / 4][i % 4];
    \\    result = mix(result, grad[i], clamp01((t - prev) / max(pos - prev, 0.000001)));
    \\    prev = pos;
    \\  }
    \\  vec4 mesh = mix(mix(grad[0], grad[1], uv.x), mix(grad[3], grad[2], uv.x), uv.y);
    \\  vec4 g = (mode > 1.5 && mode < 2.5) ? mesh : result;
    \\  outCol = clipped(g * cover(local, rect, cornerRadius(local, rect, params)) * col.w);
    \\}
;

const shape: [:0]const u8 = common ++
    \\float erfOf(float x) {
    \\  float x2 = x * x;
    \\  float t = sqrt(1.0 - exp(-x2 * (1.2732395 + 0.147 * x2) / (1.0 + 0.147 * x2)));
    \\  return x < 0.0 ? -t : t;
    \\}
    \\void main() {
    \\  float d = sdf(local, rect, cornerRadius(local, rect, params));
    \\  float fill = 1.0 - sstep(-0.5, 0.5, d);
    \\  float mode = uv.y, sigma = max(uv.x, 0.001), cov = fill;
    \\  if (mode > 3.5) {
    \\    float s = 0.5 + 0.5 * erfOf(d * (0.70710678 / sigma));
    \\    cov = mode > 4.5 ? 1.0 - s : s;
    \\  } else if (mode > 2.5) {
    \\    float p = max(d, 0.0);
    \\    cov = exp(-(p * p) / (2.0 * sigma * sigma));
    \\  } else if (mode > 1.5) cov = clamp01(fill - (1.0 - sstep(-0.5, 0.5, d + uv.x)));
    \\  outCol = clipped(col * cov);
    \\}
;

const textured: [:0]const u8 = common ++
    \\uniform sampler2D tex;
    \\void main() {
    \\  outCol = clipped(texture(tex, uv) * col * cover(local, rect, cornerRadius(local, rect, params)));
    \\}
;

const glyph: [:0]const u8 = common ++
    \\uniform sampler2D tex;
    \\void main() {
    \\  float cov = texture(tex, uv).r;
    \\  if (params.x > 0.5) {
    \\    vec3 c = col.rgb / max(col.a, 0.0001);
    \\    float w = sstep(0.15, 0.65, sqrt(clamp01(dot(c, vec3(0.2126, 0.7152, 0.0722)))));
    \\    cov *= 1.0 + (1.0 - 2.0 * w) * (1.0 - cov);
    \\  }
    \\  outCol = clipped(col * cov);
    \\}
;

const blur: [:0]const u8 = common ++
    \\uniform sampler2D tex;
    \\uniform vec4 kernel[3];
    \\void main() {
    \\  vec4 sum = texture(tex, uv) * kernel[0].z;
    \\  for (int i = 0; i < 4; i++) {
    \\    vec2 d = kernel[0].xy * kernel[1][i];
    \\    sum += (texture(tex, uv + d) + texture(tex, uv - d)) * kernel[2][i];
    \\  }
    \\  outCol = clipped(sum * col * cover(local, rect, cornerRadius(local, rect, params)));
    \\}
;

const downsample: [:0]const u8 = common ++
    \\uniform sampler2D tex;
    \\void main() {
    \\  vec2 s = params.xy;
    \\  vec4 sum = texture(tex, uv) * 0.5;
    \\  sum += (texture(tex, uv - s) + texture(tex, uv + s) + texture(tex, uv + vec2(s.x, -s.y)) + texture(tex, uv + vec2(-s.x, s.y))) * 0.125;
    \\  outCol = clipped(sum * col);
    \\}
;

const foil: [:0]const u8 = common ++
    \\uniform vec4 foil[3];
    \\void main() {
    \\  float d = sdf(local, rect, params.x);
    \\  vec2 off = uv - foil[0].xy;
    \\  float glare = exp(dot(off, off) * -6.0) * foil[1].z;
    \\  float ph = (uv.x + uv.y) * 6.2831853 + (foil[0].z - foil[0].w) * 4.0 + foil[1].w;
    \\  vec3 sheen = 0.5 + 0.5 * cos(vec3(ph, ph + 2.0943951, ph + 4.1887902));
    \\  vec3 tint = foil[2].xyz;
    \\  vec3 lit = clamp(col.rgb + sheen * tint * 0.28 * foil[1].z + tint * glare * 0.55 + tint * sstep(-6.0, 0.0, d) * 0.25, 0.0, 1.0);
    \\  outCol = clipped(vec4(lit, 1.0) * (1.0 - sstep(-0.5, 0.5, d)) * clamp01(foil[2].w));
    \\}
;

const Stage = struct { spirv: []const u8, source: [:0]const u8, block: ?[:0]const u8 = null };

const stages = [_]Stage{
    .{ .spirv = &shaders.ui_solid_frag, .source = solid },
    .{ .spirv = &shaders.ui_gradient_frag, .source = gradient, .block = "grad" },
    .{ .spirv = &shaders.ui_shape_frag, .source = shape },
    .{ .spirv = &shaders.ui_textured_frag, .source = textured },
    .{ .spirv = &shaders.ui_glyph_frag, .source = glyph },
    .{ .spirv = &shaders.ui_blur_frag, .source = blur, .block = "kernel" },
    .{ .spirv = &shaders.ui_downsample_frag, .source = downsample },
    .{ .spirv = &shaders.ui_foil_frag, .source = foil, .block = "foil" },
};

/// `desc` with the GLSL twins of its SPIR-V stages, for an OpenGL ES device.
/// A shader without one is `error.ShaderHasNoGlsl`.
pub fn createShader(dev: *gpu.Device, frag_spv: []const u8, desc: gpu.ShaderDesc) !gpu.Shader {
    const stage = for (stages) |s| {
        if (s.spirv.ptr == frag_spv.ptr) break s;
    } else return error.ShaderHasNoGlsl;
    var out = desc;
    out.stages = .{ .render = .{
        .vertex = .{ .code = .{ .source = vertex } },
        .fragment = .{ .code = .{ .source = stage.source } },
    } };
    var blocks: [3]gpu.ShaderUniformBlock = undefined;
    var uniforms: [3][1]gpu.ShaderUniformBlock.GlslUniform = undefined;
    for (desc.uniform_blocks, 0..) |block, i| {
        const name = switch (block.slot) {
            0 => "frame",
            1 => "clip",
            else => stage.block orelse return error.ShaderHasNoGlsl,
        };
        uniforms[i][0] = .{ .type = .float4, .array_count = @intCast(block.size / 16), .name = name };
        blocks[i] = block;
        blocks[i].glsl_uniforms = &uniforms[i];
    }
    out.uniform_blocks = blocks[0..desc.uniform_blocks.len];
    var pairs: [1]gpu.TextureSamplerPair = undefined;
    if (desc.texture_sampler_pairs.len > 0) {
        pairs[0] = desc.texture_sampler_pairs[0];
        pairs[0].glsl_name = "tex";
        out.texture_sampler_pairs = &pairs;
    }
    return dev.createShader(out);
}
