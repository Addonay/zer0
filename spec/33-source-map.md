# Source review and decisions

Paths resolve inside the local reference directory. The [revision ledger](34-revisions.md) identifies exactly which snapshots were available. These are design observations from selected files. No upstream benchmark or visual parity is asserted.

## Motion and presentation

- [Rune architecture](../.ref/rune/ARCHITECTURE.md) separates layout, motion, paint, presentation, text and CPU boot. Its documented default path still runs substantial work on the UI thread. Keep our semantic split independent of thread count. [Runtime wake logic](../.ref/rune/crates/rune-runtime/src/runtime/frame/motion.rs) distinguishes motion and caret wakes. Give every deadline an owner.
- [Rune spring](../.ref/rune/crates/rune-motion/src/spring.rs) converts duration and bounce to physical parameters. Offer both forms, with perceptual duration clearly distinct from settling time. [Handover checks](../.ref/rune/crates/rune-devtools/src/motion_gate/check/handovers.rs) pair outgoing and incoming tracks. Test the visible join as well as the math.
- [GPUI spring](../.ref/gpui/crates/gpui/src/spring.rs) includes step_ramp and a propagator. Include moving endpoints in tests. [Scene](../.ref/gpui/crates/gpui/src/scene.rs) has layer insertion, ordered primitives and batch iteration. Preserve stacking as a first-class invariant before optimizing draw count.
- [Gooey animation](../.ref/gooey/src/core/animation.zig) exposes keyed loops, tweens, triggered tweens and presence motion. Keep common transitions brief to author. Its [README](../.ref/gooey/readme.md) limits the custom-fill example to Metal. Require the same material test on every backend.

## Zeron and ZGX

- [Sign-in](../.ref/zgx/ui/screens/onboarding/signin.luau) builds depth-ordered art from WebP assets and specifies a long wall cycle. [Frame](../.ref/zgx/ui/ds/onboarding_frame.luau) separates progress opacity and material timing. Preserve that independence in the showcase.
- [Member card](../.ref/zgx/ui/ds/member_card.luau) uses separate sky, foil and glare shading. The plane tilt uses stiffness 220 and damping 28, while a depth offset uses 160 and 22. That difference is a useful motion study. Expose independent parameter tracks rather than a hard-coded card widget.
- [Zeron visual GPU shader state](../.ref/zeron/crates/visual-gpu/src/shader.rs) includes paired buffer textures and an HDR intermediate format. This is an adjacent renderer reference, not evidence that every onboarding draw uses it. Keep history explicit and budget its full double-buffer size.

## Data structures and host boundary

- [CPUI cache](../.ref/cpui/crates/cpui-render/src/cache.rs) uses generation rotation and slack. Test a hot set crossing the rotation threshold. GPU residency additionally needs pinning. [CPU renderer](../.ref/cpui/crates/cpui-render/src/renderer.rs) exposes a font-system revision. Carry font versions into measurement caches.
- [DVUI window](../.ref/dvui/src/Window.zig) centralizes focus, capture and wait timing. Keep these window-local. Avoid a global current-window dependency for embedded use.
- [Taffy cache](../.ref/taffy/src/tree/cache.rs) distinguishes known dimensions, available space and parent-size dependencies. A width-only cache fails when percentages or intrinsic measurement modes change.
- [Wio](../.ref/wio/src/wio.zig) exposes compact backend selection, wait and text-input operations. [winit](../.ref/winit/winit-core/src/application/mod.rs) separates surface readiness, window events and pre-wait callbacks. Keep host lifecycle separate from widget creation.
- [SDL events](../.ref/sdl3/src/events/SDL_events.c) coordinates wakeups with event waiting. [SDL GPU](../.ref/sdl3/src/gpu/SDL_gpu.c) and [Zig binding](../.ref/zig-sdl3/src/gpu.zig) provide the first window claim, acquisition, submission and fence experiment. Inspect actual [Vulkan](../.ref/sdl3/src/gpu/vulkan/SDL_gpu_vulkan.c), [Metal](../.ref/sdl3/src/gpu/metal/SDL_gpu_metal.m) and [D3D12](../.ref/sdl3/src/gpu/d3d12/SDL_gpu_d3d12.c) paths before blaming the abstraction for a backend-specific issue.

## Further design work

- [54 · Architecture choices with reversal criteria](54-decision-tests.md)
