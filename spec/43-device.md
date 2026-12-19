# Device bring-up, frame leases and backend selection

> Historical design note. [The native implementation decision](56-native.md) supersedes SDL proposals and pre-implementation estimates.

The useful question about SDL is which guarantees it lets zer0 make. We can retain explicit resource lifetimes, a compiled render graph, a typed material ABI and retained scene updates while delegating a subset of host and driver operations. The first experiment must prove the boundary can be removed without rewriting application code.

## Two prototypes with the same observable contract

| Candidate | What it buys | Hard questions |
|---|---|---|
| SDL window plus SDL_GPU | one portable integration for target drivers and a short path to exercising native hardware | display feedback, shader conventions, blocking behavior, surface compositing |
| SDL window plus direct device adapter | control over presentation queues, specialization and synchronization | native surface access, platform-specific error recovery, toolchain and test cost |
| Wio or native host plus direct device | full ownership of event integration and specialized surface behavior | IME, gestures, clipboard, accessibility and maintenance across desktops |

Only build a second version of a failing experiment. First identify the exact missing behavior. The product does not require three independent implementations of every abstraction. Conversely a portable driver interface that cannot express the first showcase is not an adequate long-term choice.

## A lease is an obligation

According to [SDL acquisition](https://wiki.libsdl.org/SDL3/SDL_AcquireGPUSwapchainTexture), success may yield no texture when too many frames are in flight. This function belongs to the window-creating thread. [SDL cancellation](https://wiki.libsdl.org/SDL3/SDL_CancelGPUCommandBuffer) and the [local header](../.ref/sdl3/include/SDL3/SDL_gpu.h) rule out cancellation after acquiring a swapchain texture. The [Zig wrapper](../.ref/zig-sdl3/src/gpu.zig) returns an optional texture plus dimensions. Branch on the optional **before** interpreting the extent.

```text
unopened
  acquire command buffer → recording
recording
  preparation error → cancel once → terminal
  successful acquire, no texture → cancel unneeded work → deferred
  successful acquire, texture → leased
leased
  expected extent → encode guaranteed final operations → submit → terminal
  stale extent → encode safe fallback → submit → invalidate surface
  fatal driver error → invoke backend recovery protocol
terminal
  no further use of command handle
```

A blanket `errdefer cancel()` across this whole flow is wrong. Split the fallible preparation stage from the acquired stage. Reserve allocation budget, compile pipelines, validate all material slots and build the pass list before acquisition. A command buffer holding uploads that must survive a deferred presentation should be a separate upload submission or be replayable. A cancelled command buffer did not upload anything.

## Sketch of the ownership boundary

```zig
fn present(d: *Device, surface: *Surface, plan: *Prepared) !Outcome {
    var recording = try d.recording();
    const acquired = recording.acquire(surface) catch |err| {
        recording.cancelIfLegal();
        return err;
    };
    const lease = acquired orelse {
        recording.cancel();
        return .deferred;
    };
    // Ownership of the command handle is now represented by lease.
    if (!plan.matches(lease.extent, lease.format)) {
        return lease.submitFallback(.resize_pending);
    }
    return lease.encodeAndSubmit(plan);
}
```

Zig value copying does not confer linear ownership. Internally the handle is backed by a generation-checked slot and a debug state. Each terminal call consumes that slot once. A submit failure may have consumed the driver handle. Recovery consults the actual backend contract and never blindly retries the same buffer. If the driver cannot produce a usable fence, quarantine referenced storage until the backend is known idle or its objects are safely destroyed.

## Deferred does not mean idle

The scene still needs delivery. Wait for an actual readiness source if available. Otherwise arm one paced retry aligned with the estimated next display opportunity. If repeated attempts yield nothing, increase the interval and inspect visibility. Never keep an invisible surface in an acquire loop. A close, resize or device event invalidates the pending retry token. A later ready signal cannot resurrect a closed window.

## Three distinct lifetime clocks

1. The application no longer references a logical resource. Remove it from the cache lookup immediately if invalidated.
2. The last GPU command referencing it has completed. Reclaim staging storage and device resources as permitted.
3. Presentation has finished using a particular image or synchronization primitive. A render fence may not prove this.

The [Vulkan swapchain semaphore guidance](https://docs.vulkan.org/guide/latest/swapchain_semaphore_reuse.html) is a concrete reason to separate the last two clocks. A direct backend should associate presentation wait semaphores with swapchain images or another documented completion mechanism. A D3D12 backend must translate declared pass usage into compatible states and barriers, following [Microsoft's resource barrier documentation](https://learn.microsoft.com/en-us/windows/win32/direct3d12/using-resource-barriers-to-synchronize-resource-states-in-direct3d-12). SDL owns its internal barriers. Do not inject redundant native state changes behind it.

## Avoid completion deadlocks

[Rune's retirement tracker](../.ref/rune/crates/rune-gpu/src/retire.rs) distinguishes callbacks that were dequeued from callbacks that have returned. Zer0 should keep its first model simpler. Completion processing detaches a ready list under a short lock. It releases the lock before calling destructors. A callback cannot synchronously wait on its own retirement. A completed fence is delivered once even if multiple resources shared it. Test a destructor that posts another release and a resource shared by two active windows.

## Acceptance log for each driver

Capture driver name, actual formats, sample counts, color convention, window thread ID, acquire outcomes, deferred duration, submit serial, present feedback availability, swapchain size and outstanding bytes. Exercise a window smaller than its minimum, repeated resize during upload, monitor migration, minimize, reopening and device reset after an offscreen pass. Present the same frame to two windows with different scales. A pass requires a correct image, recoverable lifetime behavior and no persistent polling after the last frame.
