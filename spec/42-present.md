# A presenter that can explain every frame

A frame is not visible merely because the encoder returned. The most consequential distinction in this design is between the latest model, the latest coherent scene, the most recently submitted picture, and what the user could have seen when they clicked.

## Source findings

[Rune's presenter machine](../.ref/rune/crates/rune-present/src/machine.rs) puts phase-specific data in explicit states and returns effects. Its [patch format](../.ref/rune/crates/rune-present/src/patch.rs) distinguishes structural work from property coalescing. [Feedback](../.ref/rune/crates/rune-present/src/feedback.rs) gives releases different delivery guarantees from observational reports. The [hit history](../.ref/rune/crates/rune-present/src/hit.rs) is worth reading before designing any independent presenter.

Use this separation even when all work initially runs on one UI thread. A deterministic transition function can be fuzzed without a native graphics driver.

## Proposed protocol

```zig
const SurfaceState = union(enum) {
    detached,
    waiting_for_scene: Epoch,
    idle: SnapshotId,
    scheduled: struct { base: SnapshotId, wake: Attempt, due_ns: u64 },
    blocked: struct { latest: SnapshotId, wait: WaitToken },
    suspended: struct { last: ?SnapshotId, cause: SuspendReason },
    recovering: struct { device_epoch: u64, attempt: u32 },
    closed,
};

const Version = struct {
    device: u64,
    surface: u64,
    scene: u64,
    sequence: u64,
};
```

The machine's state describes admission of new work. Keep a separate, bounded table for already submitted serials and their referenced resources. Being idle does not mean all old resources have been released.

| Event | Preconditions | Next action |
|---|---|---|
| Attach | valid native surface | increment surface epoch, request complete scene |
| Snapshot | device and surface match | install if newer, clear patch gap and schedule |
| Patch | exact expected base and valid targets | apply atomically, request one opportunity |
| Timer | attempt matches live schedule | sample latest tracks once |
| Acquire deferred | no texture available | hold latest scene and request paced retry |
| Submit | valid lease and encoded passes | append submission, schedule only if more work |
| Completion | serial still owned | release pins even if scene is superseded |
| Hidden | any attached state | withdraw wake tokens and retain logical intent |
| Resize | old geometry invalidated | reject earlier geometry patches, request snapshot |
| Lost | device invalid | invalidate dependent windows together, begin recovery |
| Close | any state | stop admissions, defer destruction until safe |

An old timer after close does nothing. An old completion after close can still be essential for a resource's lifetime. A command buffer error is not equivalent to a model rollback.

## Snapshot and patch example

Scene 90 has layer 14 generation 2. Patch 91 changes its x coordinate. Patch 92 changes x and opacity. If no observer needs frame 91, one patch from 90 to 92 can carry the final x and opacity. A transition start inside 91 is an observable event and cannot disappear. A removal and insertion of the same slot creates a new generation. No property for the old generation may cross that boundary.

A patch specifies exact base, destination version and affected IDs. Validate all operations into scratch before changing live data. A gap or unknown generation causes one full-snapshot request. Continue displaying the last coherent scene. Bound redundant resync requests. If snapshots repeatedly outpace a slow consumer, keep only the newest complete snapshot plus necessary lifetime signals.

## Choosing a picture for input

Store presentation records with sequence, submit time, predicted time, optional confirmed time, discard flag, surface epoch, hit root and transform revision. OS event times must be mapped to the same monotonic domain. Track mapping uncertainty. Do not silently mix wall clock and monotonic timestamps.

At t=10 ms scene A is confirmed. B was submitted at 12 with predicted visibility 20. C is submitted at 19 with predicted visibility 28. A click stamped 18 is delivered at 31. Pick A. A click stamped 23 with B confirmed at 21 selects B. If B was discarded it must never be selected. If confirmations are unavailable use the newest eligible prediction and mark the trace estimated. Default discrete events never extrapolate. Validate that the current mount still exists. Never retarget an old press to a newly inserted destructive action.

Bound the ring by time and memory. If an old event predates retained geometry, cancel unsafe activation and request hover refresh. Preserve captured gesture identity where its live owner and coordinate transform remain valid. The accessibility bridge can act by semantic ID without requiring geometric picking.

## A split presenter is conditional

Before moving work to a worker, inject 20, 50 and 100 ms UI stalls into an animation. Measure missed opportunities and stale input. A worker may prepare patches and sample pure properties from immutable input. SDL swapchain acquisition must remain on the window-creating thread. A worker that computes poses while the window thread cannot acquire a surface does not guarantee independent presentation. A genuinely independent native backend requires a platform-specific ownership agreement and an orderly return of authority for resize, hide, device loss and destruction.

## Validation

Replay all permutations of close, loss, late timer, dropped patch and completion across two generations. Verify final pins, wake count, snapshot requests and dead target drops. Check that the same event log yields the same effects under inline and simulated worker execution. A missing lifetime release is a correctness failure even if every screenshot matches.
