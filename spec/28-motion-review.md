# Proving motion quality

The goal is a measurable improvement in authoring and continuity. Matching a spring equation alone cannot establish that zer0 surpasses Rune.

## Trace schema

For each sampled property record scene version, mount/key, channel, source, target, value, velocity when defined, presentation time, bounds, clip, layer owner and cause of termination. Include input timestamps and the first frame each affects. Keep traces bounded. Export screenshots around failures and a short numeric excerpt.

## Five tests

1. **Retarget storm** — reverse a panel after 17, 63 and 147 ms. Evaluate both solutions at the exact handoff. Position and velocity match within solver tolerance except for documented impulses.
2. **Shared card** — move from grid cell to modal while scrolling. Assert one visual owner at the join, no missing frame and no duplicate semantic button. Compare screen-space corners before and after transfer at identical time.
3. **Moving parent** — drag an item while its parent scrolls and scales. The grabbed point stays under the pointer within one physical pixel in the synthetic synchronized trace.
4. **Long stall** — inject 90 ms of blocked UI work. Record missed presentation separately from solver correctness. Verify no burst of obsolete intermediate frames.
5. **Settle** — wait until all decorative tracks finish, then observe five seconds with no animation-driven wake. Repeat after hiding and restoring the window.

## Human review

Use side-by-side recordings with the same geometry, input and refresh rate. Review overshoot, legibility during transition, spatial continuity, time until interaction is available and behavior when interrupted. Keep authoring code and setup effort beside frame traces. A faster frame that silently removes blur or animation fails visual equivalence.

## Further design work

- [47 · A motion language for interruption, sequencing and gestures](47-motion-api.md)
- [42 · A presenter that can explain every frame](42-present.md)
