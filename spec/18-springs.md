# Analytic motion and numerical behavior

A scalar spring stores position x, velocity v, target g, mass m > 0, stiffness k > 0, damping c ≥ 0 and last sample time. Use seconds and logical units. Reject nonfinite inputs. Motion presets resolve to inspectable coefficients. Derive angular frequency w = sqrt(k/m), decay a = c/(2m) and damping ratio a/w.

## Constant-target integration

Let y = x − g, t be elapsed time and d = w² − a². Compute two decayed basis values C and S.

| Branch | C | S |
|---|---|---|
| d positive, b = sqrt(d) | exp(−at) cos(bt) | exp(−at) sin(bt)/b |
| d zero | exp(−at) | t exp(−at) |
| d negative, b = sqrt(−d) | (E1 + E2)/2 | (E1 − E2)/(2b) |

For the last branch use E1 = exp(−w²t/(a+b)) and E2 = exp(−(a+b)t). Near the critical point use a series in d t² for the cosine and sinc factors to avoid cancellation. Compute in f64. Update simultaneously from old values.

    x_next = g + C*y + S*(v + a*y)
    v_next = C*v − S*(w*w*y + a*v)

At t = 0 return unchanged. Discard backward timestamps and record a clock diagnostic. For a retarget at time T sample the old solution at T, preserve x and v, then replace g. For a target moving linearly at speed u, solve the relative equation with shifted displacement x − g + c*u/k and relative velocity v − u. Recover world position and velocity after advancing g. A ramp is opt-in.

## Settlement and tests

Use property-specific position and velocity tolerances. Check displacement and speed together so a turning point cannot falsely settle. Snap exactly to target once settled and unregister the track. Undamped tracks require explicit cancellation or duration. Constrained opacity clamps output without feeding clamped values back into an unconstrained oscillator.

Golden case — m=1, k=100, c=20, x=0, v=0, g=1. At 0.1 s expect x=1−2/e and v=10/e. Compare one 100 ms step against ten 10 ms steps. Sweep near-critical ratios, long stalls, 60/120/144/240 Hz samples, repeated reversals and equal-time retargets.

## Further design work

- [47 · A motion language for interruption, sequencing and gestures](47-motion-api.md)
- [55 · A review path and the first implementation boundary](55-review.md)
