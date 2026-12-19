# Frame scheduling and wakeups

Each window tracks dirty roots, the earliest timer, active tracks, surface availability, queued redraw and last submitted version. A process-wide scheduler chooses the minimum deadline across visible windows and nonvisual timers. Time is monotonic integer nanoseconds. Never derive progression from a frame counter.

## One turn

1. Drain a bounded batch of host events and worker completions in arrival order. Preserve key, button, IME and scroll phase boundaries.
2. Dispatch against geometry eligible at the event timestamp. Select a confirmed picture or the best eligible prediction under the [presentation protocol](42-present.md). Tag this distinction in traces.
3. Commit model writes. Rebuild dirty scopes and resolve layout. Sample tracks against one target display time. Update paint, hit transforms and semantics.
4. If drawable, encode changed surfaces once. Publish a version only after successful submission. Retain dirty flags if acquisition is temporarily unavailable.
5. Compute the next wake. A visible continuous animation requests the next display opportunity. A delayed start or discrete timer arms a deadline. Otherwise block.

## Avoid losing a wake

A producer enqueues a completion before setting the pending bit and signaling the host. The consumer clears the bit before rechecking the queue under the agreed synchronization protocol. A signal between final check and sleep must remain observable through the host queue. Test all three interleavings with a fake wait primitive.

## Backpressure

Limit in-flight work per surface to two submissions initially. Merge redundant property changes while waiting, never events with separate semantic meaning. Occlusion stops decorative frame requests. On resume sample wall-time animations at current time, pause explicitly interactive simulations and reset their input baseline. A zero area drawable must not spin.

Record wake reason, slept duration, queue length, missed deadlines and unnecessary submissions. Test a 60 Hz and 144 Hz pair with only one window animating, then hide it and observe no recurring library wake. OS callbacks and driver threads are accounted separately.

## Further design work

- [42 · A presenter that can explain every frame](42-present.md)
- [43 · Device bring-up, frame leases and backend selection](43-device.md)
