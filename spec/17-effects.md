# Blur, depth, illustration and particles

## Blur and glass

Expose blur as standard deviation in logical pixels. For a truncated Gaussian expand by ceil(3 × sigma × scale) physical pixels before cropping. A large-radius approximation may downsample if impulse-response tests stay within the declared tolerance. Clamp sampling at window edges. Distinguish content blur, in-app backdrop blur and system-provided translucent window effects.

A glass recipe combines a blurred backdrop, bounded displacement, tint, optional grain, inner edge and foreground. Declare maximum displacement in addition to filter support. Respect reduced transparency with an opaque high-contrast material. Do not distort the foreground text or focus indicator.

## Perspective

Use a planar projective transform about an explicit anchor. Clip geometry against a positive homogeneous w threshold before division. Map pointer coordinates through the inverse plane homography. Reject ill-conditioned inverses. A rectangular screen-space bounding box is only a broad phase. Keep translucent planes in explicit painter order unless an isolated depth pass is requested.

## Illustrated card

Use a stationary interaction container and a tilted visual child to avoid the feedback loop where hover changes the geometry that controls hover. Calculate normalized pointer displacement relative to the container. Drive yaw and pitch with bounded springs. Offset art layers by declared depth with enough bleed for maximum travel. Apply foil to a mask, glare to the surface and crisp text last. A stationary pointer must eventually stop requesting frames.

## Extensions

A particle emitter declares seed, max live count, lifetime, blend and clip. Preallocate slots and record dropped emissions. A 3D plugin renders to a versioned image in an isolated pass with explicit depth and color formats. No application callback may alter unrelated pass state. Start with CPU-updated particles and instanced draws. Compute simulation is optional after profiling.

## Further design work

- [46 · Membership · designing the first memorable interaction](46-membership.md)
- [44 · Material authoring, translation and ABI](44-material-abi.md)
