# Second design review · what should feel modern

Start with a user dragging the boundary between a file list and a preview. The pointer changes on every display interval. A network completion changes one title halfway down the list. A low-resolution thumbnail fades into a sharp one. The user changes theme, presses Escape and starts typing into search. Which parts of the program run?

A declarative API by itself doesn't answer that question. The proposal here is a **persistent, versioned document of intent with independently sampled presentation**. A component declares the identity, behavior and dependencies of a part of the interface. A change propagates to the cheapest consumer that can apply it correctly. The OS receives one coherent semantic update. The GPU sees a compact rendering plan. No application view runs because a spring moved another fraction of a pixel.

## The decisions to review first

| Question | Proposed default | What the developer sees |
|---|---|---|
| Where does state live? | Owned by explicit application, window, feature or mount scopes | A handle survives rearrangement and fails predictably after disposal |
| Which code reruns? | Tracked reads inside named evaluation boundaries | A counter on a binding can prove that the enclosing view stayed asleep |
| How do actions change state? | Typed messages enter a synchronous transaction | No hidden mutable global or signal writes during rendering |
| How is async work modeled? | Scoped, versioned resources with cancellation and a delivery policy | Loading, refreshing, failure and disposal are explicit states |
| How is the interface described? | Small typed descriptions and ordinary Zig functions | No code generator or separate language for basic controls |
| How does motion work? | A change of destination plus a transition policy | A second destination can interrupt the first at the current velocity |
| How are rich effects exposed? | Local drawing, subtree filters and bounded backdrop reads | A material states what it samples and what it costs |
| What does the backend own? | Window services, presentation and resource execution | Public components never import SDL, Wayland, Metal or D3D |
| How do we know an optimization worked? | Capture the same inputs, compare output and count work | A regression names a mount, event, pass and frame |

## Why phase-local reads matter

[Jetpack Compose's phase model](https://developer.android.com/develop/ui/compose/phases) is particularly useful here. Reading a value during construction is a different promise from reading it while placing or drawing a node. [Inside Flutter](https://docs.flutter.dev/resources/inside-flutter) describes the value of sublinear work and constraints that permit pruning. Pair those observations with [Rune's commit code](../.ref/rune/crates/rune-runtime/src/runtime/commit.rs), which centralizes the environment available to measurement.

For zer0 a phase is a dependency boundary, not just a label in a profiler. These operations have different costs.

```zig
// One structural read. Reevaluate this scope if the mode changes.
if (v.read(model.mode) == .split) try preview(v, model);

// One placement binding. The pane's content can remain mounted.
try v.place(.divider, .{ .x = v.bind(model.divider_x) });

// One paint binding. A new tint does not change a glyph's advance.
try v.icon(.activity, .sync, .{ .tint = v.bind(model.status_color) });

// A presentation track. No model notification per sample.
try v.layer(.hover, .{ .opacity = v.animate(model.hovered, .fade) });
```

Here and throughout this review, Zig blocks containing zer0 names are API sketches. Shape and semantics matter. The code is not a promise that the compiler can infer an overloaded field type. See [the Zig lowering proposal](39-authoring.md) for explicit tagged alternatives.

A divider translation is cheap only while it is a visual guide. A pane changed by live resizing must reflow its text. In that case bind width as a measurement input. The runtime must never use an old caret map merely to keep a resize counter low.

## Worked turn

At commit 80 the divider is at 360. Two pointer moves arrive with destinations 364 and 371. A worker returns a title for row 17. A display opportunity is approaching.

1. Preserve both samples for velocity estimation. Only the last destination is needed for the guide. A drag-end boundary would force a flush.
2. Check the worker's window, request token and item revision. Update the title atomically with its status. A stale result is destroyed on its owning allocator.
3. Propagate divider and title revisions. A computed row count evaluates to the same number and does not invalidate the scrollbar.
4. In guide mode place one guide and remeasure one title if visible. In live mode propagate the changed constraints through the two panes. Reuse unaffected text shapes where only wrapping changed.
5. Sample the thumbnail's crossfade at the predicted display time. A new opacity does not request a new image.
6. Generate a hit index for the candidate scene. Keep the old one selectable until presentation is known. Emit a semantic change for the title, not for the thumbnail alpha.
7. If the surface cannot accept a frame, retain the newest candidate. Process the next key event against an eligible visible snapshot and the current logical command state. Never dispatch to a destroyed control.

A trace answering this scenario should show builder count, placement count, line layout count, title revision, thumbnail resource ID, frame outcome and selected input snapshot. Without these observations we cannot establish how much work the design avoided.

## Approaches intentionally left optional

- A universal virtual DOM diff duplicates a great deal of work when the only change is a color. Narrow structural reconciliation remains valuable when a keyed branch changes.
- A universal immediate redraw is convenient for custom canvases. Let a canvas record a fresh display list when its dependencies change without imposing that model on the rest of the window.
- A dedicated render thread can keep visual motion alive through UI stalls. It also introduces snapshot age, synchronization, OS ownership and teardown problems. First make the data independently consumable and measure stalls. Then split only work a host can safely run elsewhere.
- A compute-first path renderer has excellent precedents such as [Vello](https://github.com/linebender/vello). An instanced rectangle and atlas pipeline remains a useful comparison on ordinary editor scenes. Add complex path workloads to the evaluation before choosing either as universal.
- A scripting or markup language can later lower to the same operations. The core API must be comfortable when Zig is the only language installed.

## How the original chapters change

Chapters 01–37 provide the initial product scope and acceptance goals. These longer chapters refine the design. In a conflict prefer the explicit state machines, failure policies and API choices in the second review. In particular the push/pop builder in chapter 03 becomes a low-level implementation option, native GPU API names in chapter 20 designate target drivers, and WGSL in chapter 16 is one authoring candidate. Nothing in this review commits the project to vendoring a renderer.
