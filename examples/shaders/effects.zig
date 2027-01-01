//! What the shaders in this folder share: the arithmetic shaders are used to,
//! what `zer0.UI.material` gives a shader, and a spring for the numbers that
//! go into one.
//!
//! A shader is a Zig file compiled for the graphics card, see `addShader` in
//! `build.zig`. Its entry point is exported as `main`, and it gets the
//! `.uniforms` of the node as they are.
const std = @import("std");

pub const Vec2 = @Vector(2, f32);
pub const Vec3 = @Vector(3, f32);
pub const Vec4 = @Vector(4, f32);

pub const pi: f32 = std.math.pi;

// ---- the node being drawn ----

/// The `.uniforms` of the node, an extern struct a multiple of 16 bytes long.
/// Write its fields as numbers: the card wants what is in an array to be 16
/// bytes long too.
pub fn uniforms(comptime T: type) *addrspace(.uniform) const T {
    return @extern(*addrspace(.uniform) const T, .{
        .name = "uniforms",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 2 } },
    });
}

/// The middle of the node and half its size, in logical pixels.
const rect = @extern(*addrspace(.input) const Vec4, .{
    .name = "rect",
    .decoration = .{ .location = 3 },
});

const local = @extern(*addrspace(.input) const Vec2, .{
    .name = "local",
    .decoration = .{ .location = 4 },
});

const color_out = @extern(*addrspace(.output) Vec4, .{
    .name = "color",
    .decoration = .{ .location = 0 },
});

/// One of the `.textures` of the node, by its place among them.
pub fn Texture(comptime index: u8) type {
    return struct {
        const Image = @SpirvType(.{ .image = .{
            .usage = .{ .sampled = f32 },
            .format = .unknown,
            .dim = .@"2d",
            .depth = .not_depth,
            .access = .unknown,
            .arrayed = false,
            .multisampled = false,
        } });
        const Sampler = @SpirvType(.sampler);
        const Sampled = @SpirvType(.{ .sampled_image = Image });

        const image = @extern(*addrspace(.constant) const Image, .{
            .name = "image" ++ .{'0' + index},
            .decoration = .{ .descriptor = .{ .set = 1, .binding = 2 * index } },
        });
        const sampler = @extern(*addrspace(.constant) const Sampler, .{
            .name = "sampler" ++ .{'0' + index},
            .decoration = .{ .descriptor = .{ .set = 1, .binding = 2 * index + 1 } },
        });

        /// Its light at a place from 0, 0 to 1, 1.
        pub inline fn at(uv: Vec2) Vec4 {
            return asm volatile (
                \\%image = OpLoad %Image %image_at
                \\%sampler = OpLoad %Sampler %sampler_at
                \\%sampled = OpSampledImage %Sampled %image %sampler
                \\%ret = OpImageSampleImplicitLod %Vec4 %sampled %uv
                : [ret] "" (-> Vec4),
                : [Image] "t" (Image),
                  [image_at] "" (image),
                  [Sampler] "t" (Sampler),
                  [sampler_at] "" (sampler),
                  [Sampled] "t" (Sampled),
                  [Vec4] "t" (Vec4),
                  [uv] "" (uv),
            );
        }
    };
}

/// How big the node is, in logical pixels.
pub inline fn size() Vec2 {
    return @max(zw(rect.*) * splat2(2), splat2(1));
}

/// The point to colour, from the top left corner of the node.
pub inline fn point() Vec2 {
    return local.* - xy(rect.*) + zw(rect.*);
}

/// The pixel of the screen, for noise.
pub inline fn pixel() Vec2 {
    return xy(std.spirv.frag_coord);
}

/// Colour the point. The numbers are as in `#rrggbb`, from 0 to 1.
pub inline fn write(color: Vec3) void {
    writeOver(color, 1);
}

/// Colour the point, which is see-through when `alpha` is less than 1.
pub inline fn writeOver(color: Vec3, alpha: f32) void {
    const c = light(@min(@max(color, splat3(0)), splat3(1))) * splat3(alpha);
    color_out.* = .{ c[0], c[1], c[2], alpha };
}

/// Colour the point with light instead, as it comes out of a `Texture`.
pub inline fn writeLight(color: Vec3, alpha: f32) void {
    const c = color * splat3(alpha);
    color_out.* = .{ c[0], c[1], c[2], alpha };
}

/// How much light a colour is. zer0 blends light, not colours.
fn light(color: Vec3) Vec3 {
    const low = color / splat3(12.92);
    const high = pow3((color + splat3(0.055)) / splat3(1.055), 2.4);
    return @select(f32, color <= splat3(0.04045), low, high);
}

// ---- arithmetic ----

pub inline fn vec2(x: f32, y: f32) Vec2 {
    return .{ x, y };
}

pub inline fn vec3(x: f32, y: f32, z: f32) Vec3 {
    return .{ x, y, z };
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

pub inline fn fract(x: anytype) @TypeOf(x) {
    return x - @floor(x);
}

pub inline fn clamp(x: f32, low: f32, high: f32) f32 {
    return @min(@max(x, low), high);
}

pub inline fn squared(x: f32) f32 {
    return x * x;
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
    return if (x < edge) 0 else 1;
}

pub inline fn smoothstep(from: f32, to: f32, x: f32) f32 {
    const t = clamp((x - from) / (to - from), 0, 1);
    return t * t * (3 - 2 * t);
}

pub inline fn dot2(a: Vec2, b: Vec2) f32 {
    return a[0] * b[0] + a[1] * b[1];
}

pub inline fn length2(v: Vec2) f32 {
    return @sqrt(dot2(v, v));
}

pub inline fn pow(x: f32, y: f32) f32 {
    return if (x <= 0) 0 else @exp2(y * @log2(x));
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
    if (ax == 0 and ay == 0) return 0;
    const base = if (ax >= ay) atanUnit(ay / ax) else pi / 2 - atanUnit(ax / ay);
    const quarter = if (x < 0) pi - base else base;
    return if (y < 0) -quarter else quarter;
}

/// The arc tangent between 0 and 1, by a polynomial.
fn atanUnit(z: f32) f32 {
    const factors = [_]f32{
        0.02186123, -0.05590989, 0.09642004, -0.13908534,
        0.19946536, -0.33329856, 0.99999933,
    };
    const z2 = z * z;
    var sum: f32 = -0.00405406;
    inline for (factors) |factor| sum = factor + z2 * sum;
    return z * sum;
}

/// A number between 0 and 1 that looks random, the same for the same point.
pub fn hash(at: Vec2) f32 {
    var p = fract(at * vec2(123.34, 456.21));
    p += splat2(dot2(p, p + splat2(45.32)));
    return fract(p[0] * p[1]);
}

/// `hash`, changing smoothly from one whole point to the next.
pub fn noise(at: Vec2) f32 {
    const i = @floor(at);
    var f = fract(at);
    f = f * f * (splat2(3) - splat2(2) * f);
    const top = mix(hash(i), hash(i + vec2(1, 0)), f[0]);
    const bottom = mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f[0]);
    return mix(top, bottom, f[1]);
}

/// All the hues, round and round.
pub fn palette(t: f32) Vec3 {
    const phase = splat3(2 * pi) * (splat3(t) + vec3(0, 0.33, 0.67));
    return splat3(0.5) + splat3(0.5) * cos3(phase);
}

/// How far a point is from a box with round corners around 0. Less than 0 is
/// inside.
pub fn roundBox(p: Vec2, half: Vec2, radius: f32) f32 {
    const q = @abs(p) - half + splat2(radius);
    return length2(@max(q, splat2(0))) + @min(@max(q[0], q[1]), 0) - radius;
}

// ---- on the processor ----

/// A number that follows its target and stops there without going past. It
/// keeps its speed when the target changes on the way.
pub const Spring = struct {
    value: f32 = 0,
    speed: f32 = 0,
    target: f32 = 0,

    pub fn at(value: f32) Spring {
        return .{ .value = value, .target = value };
    }

    /// Let some time go by. False once it has arrived.
    pub fn advance(self: *Spring, seconds: f32) bool {
        const stiffness = 15;
        const away = self.value - self.target;
        const slope = self.speed + stiffness * away;
        const decay = @exp(-stiffness * seconds);
        self.value = self.target + (away + slope * seconds) * decay;
        self.speed = (self.speed - stiffness * slope * seconds) * decay;
        if (@abs(self.value - self.target) > 0.0001) return true;
        if (@abs(self.speed) > 0.001) return true;
        self.* = .at(self.target);
        return false;
    }
};
