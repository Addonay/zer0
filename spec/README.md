# zer0 · architecture and implementation guide

**Implementation update.** [56 · Native desktop decision and first implementation](56-native.md) supersedes the initial SDL proposals and pre-implementation status below. See the [running Linux demo](../README.md). The remaining guide is design intent, not a feature list.

**Start with [the design argument](38-design.md), [the proposed Zig API](39-authoring.md) and [the illustrated onboarding walkthrough](46-membership.md).** Then use the [review path](55-review.md) to decide what to keep. The second review refines the initial contracts. Where an example differs, follow the newer chapters.

## What changed

The application-facing API uses typed parent writers, named scopes and phase-specific bindings. Model updates, view commits, presented pictures and GPU completion are distinct versions. The proposed material pipeline now has a concrete HLSL fixture and a WGSL comparison. The first experiment must show whether the same art, gestures and timing survive backend changes.

## Second review

### Developer experience and execution

- [38 · Second design review · what should feel modern](38-design.md)
- [39 · Authoring real components in Zig](39-authoring.md)
- [40 · Incremental computation from first read to disposal](40-reactivity.md)
- [41 · Structured concurrency, resources and cancellation](41-async.md)
- [42 · A presenter that can explain every frame](42-present.md)

### GPU ownership and shader portability

- [43 · Device bring-up, frame leases and backend selection](43-device.md)
- [44 · Material authoring, translation and ABI](44-material-abi.md)
- [45 · Compiling a card wall into GPU work](45-render-plan.md)

### Applications, motion and interaction

- [46 · Membership · designing the first memorable interaction](46-membership.md)
- [47 · A motion language for interruption, sequencing and gestures](47-motion-api.md)
- [48 · Layout execution, adaptive composition and long lists](48-layout-engine.md)
- [49 · An editable text pipeline that survives real input](49-text-engine.md)
- [50 · A headless component kit through one command palette](50-behavior.md)
- [51 · Larger applications, modules and composition boundaries](51-composition.md)

### Performance, alternatives and acceptance

- [52 · Performance lab · experiments that can reject a design](52-performance-lab.md)
- [53 · Internal representation, cost model and the limits of cleverness](53-internals.md)
- [54 · Architecture choices with reversal criteria](54-decision-tests.md)
- [55 · A review path and the first implementation boundary](55-review.md)

## Initial contracts and reference material

The following shorter chapters define the original product scope. Each links to the detailed follow-up where applicable.

## Purpose and runtime

- [01 · What zer0 should make possible](01-charter.md)
- [02 · Ownership and data flow](02-architecture.md)
- [03 · The Zig authoring model](03-api.md)
- [04 · Mount identity, state and transactions](04-identity.md)
- [05 · Frame scheduling and wakeups](05-scheduler.md)
- [06 · Storage, allocation accounting and failure](06-memory.md)
- [07 · Change propagation and reuse](07-invalidation.md)

## Layout, interaction and text

- [08 · Constraint solving and placement](08-layout.md)
- [09 · Virtual collections and scrolling](09-lists.md)
- [10 · Input routing and gesture ownership](10-input.md)
- [11 · Text shaping, fallback and rasterization](11-text.md)
- [12 · Editing, clipboard and IME](12-editing.md)

## Rendering and motion

- [13 · Paint records and compositing](13-scene.md)
- [14 · Render graph and GPU resource lifetime](14-graph.md)
- [15 · Raster quality and color](15-rendering.md)
- [16 · Portable shaders and material contracts](16-materials.md)
- [17 · Blur, depth, illustration and particles](17-effects.md)
- [18 · Analytic motion and numerical behavior](18-springs.md)
- [19 · Tracks, timelines and shared transitions](19-motion.md)

## Desktop and application services

- [20 · Desktop portability strategy](20-portability.md)
- [21 · Linux host contract](21-linux.md)
- [22 · macOS host contract](22-macos.md)
- [23 · Windows host contract](23-windows.md)
- [24 · Semantics and inclusive interaction](24-accessibility.md)
- [25 · Behavior primitives and visual system](25-components.md)
- [26 · Asynchronous assets and background work](26-assets.md)

## Physics, tools and evidence

- [27 · Gesture physics, decay and coupled systems](27-physics.md)
- [28 · Proving motion quality](28-motion-review.md)
- [29 · Build graph, iteration and inspection](29-tooling.md)
- [30 · Performance contract and comparison protocol](30-benchmarks.md)
- [31 · Reading the Coffee evidence](31-coffee.md)
- [32 · Flagship applications as integration tests](32-showcases.md)

## Research and delivery

- [33 · Source review and decisions](33-source-map.md)
- [34 · Pinned reference checkouts](34-revisions.md)
- [35 · Verification and release gates](35-validation.md)
- [36 · Implementation sequence and time estimates](36-roadmap.md)
- [37 · Decision register and grounds for revision](37-decisions.md)
