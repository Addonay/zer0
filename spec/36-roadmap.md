# Implementation sequence and time estimates

> Historical design note. [The native implementation decision](56-native.md) supersedes SDL proposals and pre-implementation estimates.

These are provisional **active agent work hours** for one implementation stream, including coding, local builds, debugging and review of captured output. They are not elapsed calendar promises. No zer0 implementation has been timed. Estimates assume reuse of SDL3, existing shaping and Unicode libraries, available shader tooling and access to Mac and Windows runners. Waiting for hardware or user review is outside the ranges.

| Increment | Additional hours | Exit evidence |
|---|---:|---|
| A. Binding and GPU spike | 4–10 | Linux window, textured quad, fence, idle trace, resize and teardown |
| B. First visual slice | 10–24 | one tilted layered card with a shader, spring, text and frame capture |
| C. Runtime foundations | 18–40 | keyed commits, signals, allocation failures, replay, focus and picking |
| D. Layout and collections | 16–36 | measured layout, stable virtual shelf, CPU and memory trace |
| E. Text and editing | 24–60 | fallback, bidi, caret, IME, clipboard and undo corpus on Linux |
| F. Motion and compositor | 24–60 | material graph, masks, blur, transitions, motion stress suite |
| G. Desktop integration | 32–90 | native Metal and D3D12 visits, input, packaging, DPI and lifecycle fixes |
| H. Kit and accessibility | 36–90 | baseline controls, platform semantic bridges, keyboard and AT passes |
| I. Showcase and hardening | 24–70 | five runnable scenes, regression traces and external consumer builds |

**Planning totals** — A+B is 14–34 active hours. Through D is 48–110. Through I is 188–480 for a scoped desktop alpha. A polished production release has no reliable date until field testing. The alpha does not promise every optional effect, full CSS, full editor functionality, genuine native code hot swapping or benchmark wins.

## Order and checkpoints

Run a small shader and window probe on the other two hosts as early as A/B if runners exist. G budgets the follow-through. B is a narrow vertical experiment, not the final widget abstraction. Rebuild its card through the public API after C and F. Keep the experiment's screenshots and timing as a baseline.

After A record elapsed build and debugging time, unresolved backend issues and the smallest viable dependency graph. After B reassess the ranges using observed throughput and count remaining untested systems. If a host fails the material test, time-box a direct native reproduction before changing architecture. Re-estimate direct backend work separately. Do not convert these hours into a fixed delivery date.

## First review decision

Approve or revise the vertical slice, host choice and initial scope. This review leaves the Zig starter files untouched. Before publishing, replace the broad package path in build.zig.zon with explicit distribution paths and verify that .ref is excluded.

## Further design work

- [55 · A review path and the first implementation boundary](55-review.md)
