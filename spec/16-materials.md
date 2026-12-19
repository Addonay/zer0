# Portable shaders and material contracts

A material package contains source, declared textures, typed uniforms, sampling bounds, animation inputs, blend mode, quality variants and a fallback. A fill sees local coordinates. A layer filter sees its isolated subtree. A backdrop sees a bounded earlier scene region. History is explicit and double buffered.

## Build proposal

For the first SDL fixture use the [HLSL experiment](44-material-abi.md). As the second candidate prototype WGSL as the authoring language, translate offline through a pinned tool such as Naga and compile target-native artifacts where required. Validate SPIR-V, Metal source/library and HLSL/DXIL against the chosen backend. This is an experiment with a blocking parity gate. Test derivatives, texture arrays, color handling, precision and uniform layout on real devices before freezing syntax. Keep compiler tools out of shipped binaries by default.

Generate Zig parameter writers from reflection. Specify sizes, alignment, matrix order, texture slots, stage visibility and reserved bindings. Reject missing bindings, backend divergence and unbounded reads at build time where statically knowable. Include compiler version, flags, source closure and output format in cache keys.

## Coordinates and time

Local UV starts at top left. Inputs provide logical size, physical texel size, inverse transform, pointer in local units, seed and optional time relative to activation. A shader consuming time requests frames only while visible and active. Remapping the pointer must not recompile a pipeline.

## Example package

    foil
      inputs      art: texture2d, mask: texture2d
      uniforms    tilt: vec2f, light: vec2f, strength: f32
      domain      isolated layer
      reads       inside local UV
      fallback    masked gradient highlight
      variants    full, reduced, still

Treat shaders as trusted application code. Do not accept arbitrary document-provided shaders. Retain the last good pipeline during development reload. Show errors with source locations and backend logs. Unsupported essential materials fail capability negotiation. Optional materials use an explicitly registered fallback and report it.

## Further design work

- [44 · Material authoring, translation and ABI](44-material-abi.md)
