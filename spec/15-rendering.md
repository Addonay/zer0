# Raster quality and color

All public colors declare encoding. Hex literals default to sRGB. Convert colors to linear working values and premultiply before interpolation and blending unless a gradient explicitly requests a perceptual interpolation space. Default source-over yields Cs + Cd × (1 − As) for premultiplied color. Guard unpremultiplication at zero alpha. Encode once at the surface boundary.

## Primitives

Use instanced analytic coverage for simple rounded rectangles and borders. Normalize adjacent radii proportionally when their sum exceeds an edge. An inner border with collapsed dimensions becomes a fill. Implement continuous corners as an explicit curve family. Do not label ordinary circular arcs as continuous corners.

Paths accept move, line, quadratic, cubic and close, with nonzero and even-odd fill. Flatten with an error tolerance specified in device pixels after transform. Bound subdivision depth and work. Handle degenerate segments, self-intersections, dash phase, miter limits and winding holes. Cache geometry by tolerance class. Use scissor for aligned rectangles and masks or stencil for complex intersections.

## Images and gradients

Generate mips in linear premultiplied space to prevent transparent fringes. Include sampling mode, source rectangle and edge extension in image records. Specify gradient stops in ascending order with deterministic hard edges at repeated positions. Offer linear, radial and conic modes. Dither low-contrast ramps at final conversion with a stable seed in screenshot tests.

SDR sRGB is mandatory. Wide gamut and HDR require explicit surface support, profile handling and a reference-white policy. RGBA16F intermediate storage alone is not HDR display output. Provide a tone-mapped SDR path.

## Quality gates

Render one-pixel borders at 1, 1.25, 1.5 and 2× scales. Inspect shared edges, rotated clips, translucent shadows on black and white, color emoji, near-transparent gradients and mirrored paths. Compare analytic patches to a high-precision CPU oracle and publish per-backend error maps.

## Further design work

- [45 · Compiling a card wall into GPU work](45-render-plan.md)
