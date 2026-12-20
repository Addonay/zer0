//! Shared pure-Zig math and SDF primitives for SPIR-V fragment shaders.
//! Compiled directly to Vulkan SPIR-V by Zig's native SPIR-V backend.
pub const Vec2 = @Vector(2, f32);
pub const Vec3 = @Vector(3, f32);
pub const Vec4 = @Vector(4, f32);

pub const pi: f32 = 3.14159265359;

pub inline fn vec2(x: f32, y: f32) Vec2 {
    return .{ x, y };
}

pub inline fn vec3(x: f32, y: f32, z: f32) Vec3 {
    return .{ x, y, z };
}

pub inline fn vec4(x: f32, y: f32, z: f32, w: f32) Vec4 {
    return .{ x, y, z, w };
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

fn atanUnit(z: f32) f32 {
    // Minimax polynomial for atan(z) on [0, 1], max error < 2e-7 rad.
    const z2 = z * z;
    return z * (0.99999933 + z2 * (-0.33329856 + z2 * (0.19946536 + z2 * (-0.13908534 + z2 * (0.09642004 + z2 * (-0.05590989 + z2 * (0.02186123 - 0.00405406 * z2)))))));
}

/// Column-major 2D rotation matching `mat2(c, s, -s, c) * p`.
pub inline fn rotate2(angle: f32, p: Vec2) Vec2 {
    const c = @cos(angle);
    const s = @sin(angle);
    return .{ c * p[0] - s * p[1], s * p[0] + c * p[1] };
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
