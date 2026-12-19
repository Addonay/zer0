# Tracks, timelines and shared transitions

Track identity is mount, property channel and optional user key. One writer owns a channel unless an explicit additive blend is configured. Direct manipulation outranks decorative loops. When a gesture takes over, sample presentation state first. When it ends, seed the next track with measured velocity from recent timestamps. Never use event count as a velocity estimate.

## Composition

A track exposes start, sample, pause, resume, seek where defined, finish and cancel. Sequence advances by actual child completion, parallel waits for all, stagger uses stable child keys and offsets. Infinite children require a cancellation boundary. Timeline events fire once per crossed boundary in traversal order. A seek defaults to sampling without side effects. Completion handlers run after commit and may schedule later work.

Interpolate scalar and vector values by channel. Rotate along a declared shortest arc unless an explicit turn count exists. Interpolate transforms through decomposed translation, scale and rotation when possible. For incompatible paths or singular transforms use a declared crossfade. Shader parameters follow the same lifecycle as UI properties.

## Layout transitions

Measure final layout once. Compute a visual transform mapping the final box to the previous presentation box. Animate to identity. Use live layout animation only when siblings must continuously reflow. Under interruption sample the displayed geometry before computing the next mapping. Prefer separate text layers to avoid long-lived stretched glyphs.

Shared elements match unique transition keys within a window. Capture source visual, reserve destination layout and animate in a temporary overlay. Keep one semantic owner. Transfer focus once. Cancel if destination disappears, window closes or device loss invalidates the capture. Release snapshots on every exit route.

## Reduced motion

Replace spatial travel and parallax with instantaneous state or short opacity changes. Suppress autoplaying decorative loops. A timing preference change during a sequence must still resolve logical completion once. Test mid-flight reversal, simultaneous removals, zero-duration children, hidden window resume and switching preferences during a modal transition.

## Further design work

- [47 · A motion language for interruption, sequencing and gestures](47-motion-api.md)
- [46 · Membership · designing the first memorable interaction](46-membership.md)
