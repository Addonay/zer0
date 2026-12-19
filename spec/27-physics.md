# Gesture physics, decay and coupled systems

A pointer-following spring and a kinetic scroll are different contracts. While a finger is down, content follows displacement directly within bounds. On release estimate logical velocity from recent timestamped samples. Reject duplicate timestamps, cap implausible discontinuities and reset the estimate after a pause. Let an OS momentum stream drive the content until it ends.

## Inertia and edges

For friction rate r > 0, v(t)=v0 exp(−rt) and displacement = v0(1−exp(−rt))/r. Use expm1 for very small arguments. If the projected path crosses an edge inside the step, find the crossing time, evaluate velocity there and integrate the boundary spring for the remaining interval. Avoid snapping at the next frame. Snap points choose the nearest legal stop to the projected endpoint with directional hysteresis.

When dragging beyond an edge use a saturating displacement L d/(L+|d|), where d is raw overtravel and L depends on viewport size. Keep raw displacement separate. On release transform velocity by the derivative L²/(L+|d|)². Clamp travel under reduced motion. Test reversing through the bound without a discontinuity.

## Coupled motion

Offer a separate fixed-step simulation for linked controls, particles and constraints. Start at 1/240 s with a bounded catch-up count and interpolated presentation. Enforce a stability range for the chosen integrator. Clamp accumulated debt after suspension and report dropped simulation time. An unstable system must not poison layout with NaNs. Keep ordinary UI springs analytic.

Expose a deterministic seed and record interaction samples. Replay a fling, interrupt at 70 ms, drag across an edge and release. Compare position, velocity, selected snap target and final scroll range across display rates.

## Further design work

- [47 · A motion language for interruption, sequencing and gestures](47-motion-api.md)
