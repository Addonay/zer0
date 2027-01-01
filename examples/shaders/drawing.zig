//! A picture with a band of foil across it, where a second picture, the mask,
//! lets it shine.
const fx = @import("effects.zig");

const vec2 = fx.vec2;
const splat2 = fx.splat2;

pub const Uniforms = extern struct {
    /// Where the band crosses, from 0 to 1.
    band: f32,
    radius: f32,
    _a: f32 = 0,
    _b: f32 = 0,
};

const in = fx.uniforms(Uniforms);
const art = fx.Texture(0);
const mask = fx.Texture(1);

fn fragment() callconv(.{ .spirv_fragment = .{} }) void {
    const size = fx.size();
    const uv = fx.point() / size;
    const picture = art.at(uv);

    const from = uv - vec2(in.band, 0.5);
    const across = @abs(fx.dot2(from, vec2(0.8, 0.6)));
    const shine = (1 - fx.smoothstep(0, 0.12, across)) * mask.at(uv)[0];
    const foil = fx.vec3(1, 0.9, 0.55);
    const color = fx.mix3(.{ picture[0], picture[1], picture[2] }, foil, shine);

    const half = size * splat2(0.5);
    const edge = fx.roundBox(fx.point() - half, half, in.radius);
    fx.writeLight(color, 1 - fx.smoothstep(-0.5, 0.5, edge));
}

comptime {
    if (@import("builtin").target.cpu.arch == .spirv32) {
        @export(&fragment, .{ .name = "main" });
    }
}
