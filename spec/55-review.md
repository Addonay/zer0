# A review path and the first implementation boundary

> Historical design note. [The native implementation decision](56-native.md) supersedes SDL proposals and pre-implementation estimates.

The highest leverage review is deciding how the library should feel to use. Read [the counter and typed inputs](39-authoring.md), [Night Garden](46-membership.md), [the workspace](51-composition.md) and [the palette](50-behavior.md) in that order. Look for awkward ownership, excessive ceremony and cases where a visual choice changes application logic.

## First usable slice

A first window should demonstrate a real interaction, not a set of unrelated primitives. Open a resizable surface containing a title, a keyboard-activatable control and one illustrated card. Moving the pointer tilts the plane, shifts artwork and moves a highlight. Moving away lets every track settle. Pressing the control switches to a detail state. Escape reverses it. After settlement the app sleeps.

The first slice does not need a universal toolkit. Use a single fixed scene, one prepared font, one original illustration separated into layers and one custom material. Keep the staging and lifetime contracts real. Instrument even the first frame. A shortcut implemented for the experiment belongs in the demo, never in the public library.

## Implementation checkpoints after approval

| Checkpoint | Artifact | Failure that blocks moving on |
|---|---|---|
| 0. Contract harness | debug and optimized reference checks, pinned toolchain | nominal tests only, missing negative cases |
| 1. Device | two-window probe, lifecycle trace, first readable pixel | acquisition spin or invalid cancellation |
| 2. Geometry | static card, reference colors, physical-size captures | mirrored UV, gamma errors, clipped edges |
| 3. Motion | pointer trace, reversal test and zero-wake still state | drift at rest, discontinuity, wrong hit target |
| 4. API | same scene authored via retained declarations | bespoke renderer branches or per-frame builders |
| 5. Data | virtualized collection and asynchronous art | wrong item after recycling or unbounded storage |
| 6. Input | searchable list and composing text | duplicate commits, inaccessible focus or stale commands |
| 7. Hosts | native parity traces and support table | cross-compilation presented as a runtime pass |

[The original roadmap](36-roadmap.md) provides provisional effort ranges. The larger research agenda is not all on the critical path. Do not add independent presentation, a general compute rasterizer, native hot swapping, HDR, a shipping CPU fallback and binary extensions to the first window estimate. Estimate each optional experiment after identifying the exact limitation it is meant to resolve.

## Evidence still missing

No hardware runs for zer0 exist. No public API example has been linked against a library. The reference checks validate only small independent models. No official Coffee code has been analyzed. The current sources demonstrate that certain patterns are feasible in other engines, not that zer0 inherits their performance.

Record a separate status for Linux Wayland, Linux X11, macOS Metal and Windows D3D12. For each record build, native launch, text, input, accessibility, frame pacing, effect parity and clean installation. A single green status must not hide a missing native run.

## How to use the executable notes

From the project root run the following with Zig 0.17.1.

```sh
zig test spec/checks/contracts.zig
zig test spec/checks/contracts.zig -O ReleaseSafe
```

The [independent reference models](checks/contracts.zig) check analytic spring samples, time subdivision, interruption, decay, shared-edge rounding, indexed geometry, stale requests, confirmed presentation history, frame lease rules, uniform offsets, temporary texture bytes and group opacity. They intentionally avoid importing application code. Once a real implementation exists, compare it against these oracles instead of rewriting the oracle to match an optimized result.

## Review order for deeper engineering

- If motion is the deciding feature, examine [motion authoring](47-motion-api.md), [solver math](18-springs.md), [continuity gates](28-motion-review.md) and [presentation](42-present.md).
- If performance is the deciding feature, examine [dependency tracking](40-reactivity.md), [memory representation](53-internals.md), [the frame plan](45-render-plan.md) and [the performance lab](52-performance-lab.md).
- If a cross-platform application is the deciding feature, examine [device ownership](43-device.md), [text](49-text-engine.md), [headless behavior](50-behavior.md) and the individual desktop contracts.
- If the architecture feels too ambitious, review [the reversal criteria](54-decision-tests.md). The stable commitments are observable behavior and ownership. Internal representations, shader tools and platform adapters remain replaceable.
