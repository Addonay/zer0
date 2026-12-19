# Material authoring, translation and ABI

> Historical design note. [The native implementation decision](56-native.md) supersedes SDL proposals and pre-implementation estimates.

A user should be able to ship an unusual visual effect without learning the binding conventions for three APIs. The library author must still understand them. This chapter narrows the original open-ended shader proposal to a falsifiable experiment.

## First source candidates

[SDL_shadercross](https://github.com/libsdl-org/SDL_shadercross) accepts HLSL or SPIR-V as input. WGSL is not one of those direct inputs. For a first SDL experiment, use a small HLSL source and the offline translation route. Compare it to a WGSL source compiled to a compatible intermediate representation with reflection and binding remapping. [WGSL's layout rules](https://www.w3.org/TR/WGSL/) matter if the WGSL path survives. A file extension does not establish ABI compatibility.

Freeze neither source language until both candidates have been evaluated on the same four fixtures. The public stable format is a manifest plus typed values and versioned backend artifacts. Avoid runtime compilation of arbitrary strings in release applications. [Impeller's approach to shader preparation](https://docs.flutter.dev/perf/impeller) motivates testing first-use stalls explicitly.

| Fixture | Why include it |
|---|---|
| Solid rounded button | verify vertex orientation, pixel center and constant color |
| Two-texture foil | verify texture ordering, sampler behavior, derivative use and clipping |
| Separable blur | verify intermediate formats, texel offsets and boundary handling |
| Animated instanced grid | verify storage stride, integer flags and per-draw transforms |

## Logical manifest

```text
package         demo.foil
version         1
stage           fragment
entry           foil_main
domain          local_fill
read_extent     local_uv
input0          art, sampled_2d, linear_clamp
input1          mask, sampled_2d, linear_clamp
uniform0        FoilParams, size 48, alignment 16
output          linear premultiplied rgba
animation       on_input
fallback        demo.static_highlight
```

Uniform offsets for the first experiment deliberately use complete four-float lanes. Offset 0 carries pointer x/y and tilt x/y. Offset 16 carries logical width, height, strength and phase. Offset 32 carries tint RGB and opacity. Write 48 bytes, including unused values deterministically. Do not conflate the logical byte count with the alignment of a dynamic upload allocation. A target may require padding between blocks.

```zig
const FoilParams = extern struct {
    pointer_tilt: [4]f32,
    size_strength_phase: [4]f32,
    tint_opacity: [4]f32,
};
comptime {
    if (@sizeOf(FoilParams) != 48) @compileError("foil ABI size");
    if (@offsetOf(FoilParams, "tint_opacity") != 32)
        @compileError("foil ABI offset");
}
var params: FoilParams align(16) = .{
    .pointer_tilt = .{ u, v, pitch, yaw },
    .size_strength_phase = .{ width, height, strength, phase },
    .tint_opacity = .{ 1.0, 0.86, 0.7, visibility },
};
```

The struct's ABI alignment is not automatically 16. Align the destination explicitly and verify packing against reflection. Encode booleans as specified integers. Do not upload pointer-bearing Zig structures, uninitialized padding or a compiler-dependent tagged union. Define row versus column convention for every matrix and include an asymmetric transform fixture that catches transposition.

## Lowering an SDL fragment stage

[SDL_CreateGPUShader](https://wiki.libsdl.org/SDL3/SDL_CreateGPUShader) has different resource conventions per artifact. For the fragment experiment use SPIR-V set 2 for sampled inputs and set 3 for uniforms. HLSL uses t0/s0 and t1/s1 in space2, and b0 in space3. Metal translation must match the fragment texture, sampler and buffer tables. Check the produced resource counts, consecutive indices and entry name. Do not reuse the graphics mapping for compute.

```hlsl
Texture2D<float4> art : register(t0, space2);
Texture2D<float4> mask_tex : register(t1, space2);
SamplerState art_sampler : register(s0, space2);
SamplerState mask_sampler : register(s1, space2);
cbuffer Foil : register(b0, space3) {
    float4 pointer_tilt;
    float4 size_strength_phase;
    float4 tint_opacity;
};

float4 foil_main(float2 uv : TEXCOORD0) : SV_Target0 {
    float4 base = art.Sample(art_sampler, uv);
    float mask = mask_tex.Sample(mask_sampler, uv).r;
    float2 delta = uv - pointer_tilt.xy;
    float stripe = dot(delta, float2(0.8, 0.6)) + pointer_tilt.w * 0.2;
    float width = max(fwidth(stripe), 0.001);
    float glow = 1.0 - smoothstep(0.0, 0.12 + width, abs(stripe));
    float amount = saturate(mask * glow * size_strength_phase.z);
    float3 rgb = lerp(base.rgb, tint_opacity.rgb * base.a, amount);
    return float4(rgb, base.a) * saturate(tint_opacity.a);
}
```

This deliberately small parity shader assumes premultiplied linear input and a linear data mask. A production card needs richer effects. First ensure that the strip moves the correct way on all platforms and cannot color transparent texels. Set the mask to zero and verify identity at opacity one. Then test a half-alpha image with a full mask on black and white.

## Build product and hot replacement

Compute the artifact key from normalized source closure, import versions, compiler executable identity, flags, target profile, entry, binding map and interface version. Save reflection, diagnostic mapping and a stable logical schema hash. Replacing an artifact with the same schema can reuse input bindings. A schema change requires validation and a new binding block. Keep the old pipeline alive through its last submission. Publish replacement atomically, including any dependent passes.

Measure shader translation, pipeline creation, cache lookup and first draw separately. A precompiled shader can still have a first-use pipeline cost. Warm only pipelines likely to be needed for the first interaction, with an explicit byte and time budget. A shader error must report the material name, backend, source line and whether fallback occurred.

## Limits of a portable material

A local fill can access only declared resources and bounded coordinates. An isolated filter reads a subtree snapshot. A backdrop filter requests a specific previously composed region. A history effect has a reset policy for resize, device loss, scene discontinuity and reduced motion. Arbitrary readback or sampling of future siblings is outside these contracts. A plugin requiring direct native commands uses a different opt-in interface and cannot claim automatic portability.
