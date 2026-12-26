# Native desktop decision and first implementation

**Accepted direction.** This chapter supersedes the SDL-first proposals in 20–23, 36–37, 43–44 and 54. SDL remains a research reference. The implementation uses a locally maintained Wio fork for host integration and direct graphics APIs through the GPU code adapted from ZUI. The native target matrix is Wayland/X11 with Vulkan, AppKit with Metal, and Win32 with D3D12. Only the Linux path has been integrated. The initial time estimates assumed different dependencies and need recalibration.

## Ownership

Wio owns window lifetime, native event delivery and waiting. On Unix it exposes a borrowed, tagged pair of display and window handles. The GPU bootstrap creates its own Vulkan instance and surface. Wio's separate Vulkan loader is disabled. Dispose pipeline and shader after waiting for outstanding device work, then the GPU wrapper, swapchain, Vulkan context, native window, queue and host. Do not copy an initialized swapchain into storage where its context pointer can become stale.

Rendering uses a single window thread. A zero-time Vulkan acquisition returns no image when busy. Retain dirty work, process input, then retry on a bounded timer. Resize still waits for the device before rebuilding. The first implementation does not implement a full independent presenter. The GPU wrapper binds uniform blocks in descriptor set 0. The SDL shader binding conventions are specific to the abandoned experiment.

## Actual boundaries

- The scene in examples/afterglow.zig supplies the program, handles pointer and keyboard events, and owns its spring state. Its procedural mountains have separate depth coefficients. The single fragment pass is an early visual test, not the layered texture and filter graph from chapter 45.
- The library's Center retains a two-node Zafi tree. Extend this into a keyed layout adapter before introducing a separate layout algorithm. Cozmic currently supplies segmentation. The next text slice should measure a shaped label through Zafi and compare its baseline with rendered glyphs.
- One critically damped analytic channel is implemented. The broader response, damping, timeline and shared-transition APIs in the design guide remain proposals.
- A pointer update or key action wakes animation. Elapsed time advances the previous destination before new inputs are applied. The final settled sample is still drawn. Real display-linked scheduling and observed presentation times remain outstanding.

## Next native tests

1. Establish two live surfaces without sharing per-window event state. Suspend one while the other is animating. Verify teardown order during resize.
2. Add one shaped, selectable text line and keyboard focus, retaining the exact same hit geometry during presentation.
3. Validate the Metal and D3D12 paths separately on actual hardware. Native source in the GPU directory alone does not prove a working backend. Build one material fixture and compare the output, including scale and clipping.
4. Rerun the performance protocol on representative content. A process sleeping in poll in a short sample does not establish the zero-wakeup target.

See the [implementation ledger](../SOURCES.md) and [run instructions](../README.md).
