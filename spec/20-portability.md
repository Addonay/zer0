# Desktop portability strategy

> Historical design note. [The native implementation decision](56-native.md) supersedes SDL proposals and pre-implementation estimates.

**Recommendation for the first experiment** — SDL3 host plus SDL_GPU behind private adapters, using 7games/zig-sdl3 where the binding exposes the required operations. Keep Zig 0.17.1 as the initial test toolchain. The binding's declared minimum is 0.17.0. Compatibility must be tested. The [revised experiment](43-device.md) specifies the surface lease and how to evaluate direct alternatives. A private C bridge is preferable to exposing binding types in public APIs.

The purpose is to exercise Vulkan, Metal and D3D12 with a single command encoder before maintaining three direct backends. SDL availability alone does not prove present pacing, accessibility, shader parity or support for every desired surface.

## Interfaces

Host creates a window, pumps or waits, wakes from another thread, negotiates text services and supplies native integration hooks. Device creates pipelines, buffers, textures and samplers, records render/copy passes, submits and tracks completion. Surface owns format negotiation, resize, acquisition and presentation. Keep OS callbacks on the owning thread. The headless test adapter accepts the same scene without creating a desktop window.

## Blocking experiment

Create two windows with different scales. Render a clipped glyph, perspective image and two-pass blur. Update one texture while the other window sleeps. Resize, hide, restore and close during upload. Collect presentation timing, actual backend selected, supported formats and resource lifetime logs. Repeat on all three systems.

| Finding | Response |
|---|---|
| Missing binding for an SDL function | minimal internal shim with test |
| Window service unavailable | native service adapter, retain graphics path |
| Pacing, surface or GPU feature gap | reproduce directly, then evaluate native backend for that platform |
| Build footprint dominates edit time | prebuild foreign dependencies and isolate linkage |
| SDL host unsuitable | compare Wio and native host with identical scene and input traces |

No automatic runtime dependency on Wio, winit or a second host. Record decisions per operating system. Avoid implementing a general graphics API beyond the operations exercised by the scenes.

## Further design work

- [43 · Device bring-up, frame leases and backend selection](43-device.md)
- [54 · Architecture choices with reversal criteria](54-decision-tests.md)
