# What zer0 should make possible

**Status — proposed for review.** The product is a Zig desktop UI library. An application ships native code, controls its event loop when embedded, and owns its domain data. The same application source must be capable of a dense editor, a 7,300-image browser and an illustrated, interactive onboarding sequence. These three workloads pull the architecture in different directions. A result on one cannot substitute for the others.

## Observable promises

1. A still window with no outstanding work requests no frames. A blinking caret schedules its next edge, not a continuous animation.
2. A warmed fixed-size list can move without requesting heap storage. Cold decoding, first use of new glyphs and capacity growth remain visible in telemetry.
3. A compositor property may change without running application builders or measuring text. A geometry change must still update picking and accessibility.
4. Effects written once have the same parameter meaning and stacking order on Linux, Windows and macOS. Report reduced quality explicitly. Platform text rasterization and system decorations may differ.
5. A keyboard user can complete every flagship flow, including under reduced motion, high contrast and a 200% text setting.
6. A programmer can explain why a node rebuilt, what allocated and why a frame ran using tools shipped with the library.

## Priority when goals collide

Correct input, ownership and readable output come first. Then predictable frame delivery, then visual embellishment, then binary size. A decorative blur may be reduced under pressure. A selection, essential contrast boundary or focus ring may not disappear. Keep changes reversible by using explicit quality tiers.

No GPUI API compatibility requirement. No browser runtime, scripting VM, mobile shell, full CSS engine, 3D world engine or general-purpose editor buffer in the first desktop release. Applications can supply large document stores and render external scenes through bounded interfaces.

## Evidence

Coffee is a target for experiments. The supplied posts provide no implementation proof, allocator boundary or independent result. Claims of superiority require equivalent scenes, comparable quality, fixed revisions and published traces. The zero in the name does not impose a ban on dependencies.

## Further design work

- [38 · Second design review · what should feel modern](38-design.md)
- [55 · A review path and the first implementation boundary](55-review.md)
