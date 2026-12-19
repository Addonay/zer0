# Input routing and gesture ownership

Normalize events with window, seat, device, pointer ID, monotonic time, modifiers, logical coordinates and original units. Preserve physical key, logical key and text commit as separate events. Normalize line and pixel scroll deltas exactly once. Retain trackpad momentum phase where available.

## Dispatch

Pick front to back using the visible stacking order and inverse transforms, respecting nested clips. Freeze the target path for capture, target and bubble phases. Stopping propagation and preventing a default action are independent. Queue tree changes until dispatch completes. A destroyed target invalidates later queued actions.

A pointer capture belongs to a pointer ID and mount generation. Cancel on capture loss, detach, focus loss where required or device disconnect. A disabled button never activates. Clicking through a transparent surface requires explicit hit policy. Hover recomputes on geometry change even if the mouse never moves.

## Arbitration

A tap, drag and scroll may observe the initial contact. A movement threshold in logical units and the predominant axis choose a winner. Send cancellation to losers. Nested scroll consumes available movement and offers the residual to ancestors. Apply overscroll resistance at the terminal owner only. Preserve high-resolution wheel deltas. Do not synthesize inertia on top of platform momentum.

## Keyboard

Resolve modal scope, focused control, ancestors and window commands in order. Protect text composition and system shortcuts. A command chord has a deadline and an explicit cancel path. Tab traversal follows declared logical order. A dismissed modal restores prior focus if still valid.

Replay pointer movement over an animated tilted card, a nested horizontal gallery in a vertical list, capture loss while pressing a button, and focus transfer between windows during a chord. Assert one activation at most.

## Further design work

- [42 · A presenter that can explain every frame](42-present.md)
- [50 · A headless component kit through one command palette](50-behavior.md)
