# Spec audit, 2026-12-30

Each chapter of spec/ checked against src/ at 36c55ab. DONE, PARTIAL, MISSING or EXPERIMENTAL-ONLY. Docs/PLAN.md Part I turns the gaps into work.


Repo state: `main` at `36c55ab`. Read-only audit; nothing in the repo was changed.
Statuses: DONE (wired and usable by an app), PARTIAL (what is missing), MISSING,
EXPERIMENTAL-ONLY (in `src/experimental`, not exported or wired). "Lib only" means
the module is exported under `zer0.motion` / `zer0.scene` / … and tested, but the
runtime (`src/app`) never uses it, so an app can't get the behaviour through `View`/`Ui`.
Chapters 20–23 SDL/Wio mechanics skipped (spec 56 supersedes them).

## 01 Charter
- DONE: an idle window requests no frames — `src/app/application.zig:596` only draws when `needs_paint`, dirty scopes or `motions.needsFrame()`
- MISSING: caret blink. `caret_visible` (`src/app/editing.zig:41`) is never toggled, so the caret is always on (no wakeups, but no blink and no blink timer either)
- DONE: compositor-only property changes without rebuilding — `Input.bind` on opacity/translate/scale/rotation/colours goes through graph bindings (`src/ui/reactive_bridge.zig`, `src/ui/view.zig:27`)
- PARTIAL: reduced motion is honoured (`runtime.handleAppearanceChanged`). High contrast is only passed to `onAppearanceChanged`, with no built-in high-contrast theme. A 200% text setting is MISSING (there is no text scale factor)
- PARTIAL: diagnostics. There are allocation counters (`src/utils/metrics.zig`, `zer0.metrics`), `runtime.stats` and `MotionEngine.enableTrace`. Missing: "why did this node rebuild" and "why did this frame run". The inspector is EXPERIMENTAL-ONLY (`src/experimental/ui/inspector.zig`)

## 02 Architecture
- DONE: one caller allocator, with process / window / mount lifetimes (`Application`, `AppWindow`, `MountTree`)
- MISSING: `zer0.testing` with injectable time, events and surfaces (PLAN D.1)
- MISSING: device-loss recovery. The `gpu` package reports `DeviceLost` (zig-pkg gpu `root.zig:436`), but `src/app` does not rebuild pipelines or re-upload assets on a new device epoch. The "shared image across two windows, lose device, close one" case has no test

## 03 Authoring model
- DONE: typed parent writers with fallible calls, keyed children, borrowed strings copied into staging (`src/ui/view.zig`)
- DONE: typed action payloads by value — `Handler(Action, T)`, `.to(.tag)` (`src/ui/payload.zig`)
- DONE: subscribing read vs snapshot read — `View.read` and `View.peek` (`view.zig:602,621`)
- PARTIAL: post-commit effects. `Graph.createEffect` exists (`src/reactive/graph.zig:409`), but the runtime never calls `flushEffects`, so an app effect never runs
- PARTIAL: imperative drawing leaf. `canvasWith(paint_fn)` exists, but `PaintList` only has fill_rect, stroke_rect, line and clip (`src/ui/custom_paint.zig:8`). Missing: paths, gradients, images, text, a hit shape and a measured size. The renderer already supports `path_fill` and `path_stroke` (`src/renderer/gpu_renderer.zig:1260`)
- DONE: custom controls with built-in keyboard, focus and semantics and no private imports — `View.control`, `View.interactive`, `reaction`, `arrowKeys`
- PARTIAL: embedding hatch (ingest/advance/prepare/encode/present). `UiRuntime` + `frame_driver.zig` exist and tests drive them headless; there is no documented public embed API

## 04 Identity and transactions
- DONE: generational slot ids, with mounts identified by parent, key and kind (`src/utils/slot_map.zig`, `src/ui/tree.zig`)
- DONE: duplicate keys rejected with a diagnostic (`src/ui/errors.zig:90`). A kind change replaces the mount (`src/ui/reconciler.zig`)
- DONE: a failed commit keeps the previous scene (`runtime.zig` `rebuildAndCommit` with an on-error hook). The OOM-at-every-staging-allocation sweep is not yet a test (PLAN E.2)
- PARTIAL: a late async result for a replaced mount is dropped — `Ui.run` exists, and "work that ends after close" is in PLAN E.2. Unproven

## 05 Scheduler
- DONE: monotonic ns clock, timers and earliest deadline (`runtime.nextWake`, `widget_host.nextWake`), cross-thread wake (`Ui` core `wake`)
- DONE: a zero-area or hidden drawable doesn't spin (`application.zig:596` `drawable` check)
- MISSING: wake-reason, slept-time and missed-deadline telemetry (partly PLAN F.1 profile flag)

## 06 Memory
- DONE: caller allocator, counting allocator (`zer0.metrics`); widgets use no global allocator (grep finds no page/c allocator in ui/app)
- MISSING: soft and hard budgets for glyphs, images and layers with eviction policy. The atlas only has a full reset (`src/renderer/atlas.zig:196`)

## 07 Invalidation
- DONE: per-property dirty masks (`src/ui/props.zig:256`). The differential oracle exists (`src/ui/oracle.zig`, `src/reactive/oracle.zig`)
- PARTIAL: narrow invalidation in practice. Widget state rebuilds the whole view (PLAN B.4.1, F.3). The damage tracker and raster cache are lib only (`src/scene/damage.zig`, `raster_cache.zig`)

## 08 Layout
- DONE: logical px, min/max, padding/margin, flex grow/shrink/basis/wrap, percent lengths, aspect ratio, baseline align, overlay with absolute/inset, scroll (`ContainerOptions`, `src/ui/zafi_bridge.zig`)
- MISSING: grid (PLAN D.3)
- MISSING: RTL / logical start-end direction. There is no `direction`, and `TextAlign` only has left, center and right (`props.zig:46`)

## 09 Lists
- DONE: virtual list with uniform heights or a heights slice, a Fenwick index, overscan, reveal of the active row and bindable selection (`View.virtualList`, `src/app/virtual_host.zig`)
- MISSING: estimated or measured row heights, correcting as rows are built. Heights must be known up front
- MISSING: scroll anchor preservation when heights change or rows are inserted above
- MISSING: pin to bottom for chat (`ScrollState.isAtBottom` exists but isn't used by any View option)
- MISSING: prefetch / range-change callback for the data source
- EXPERIMENTAL-ONLY: 2D virtual grid (`src/experimental/ui/virtual_grid.zig`)
- PARTIAL: sticky headers — `ScrollState.stickyOffset` math only (PLAN D.3)

## 10 Input
- DONE: physical vs layout key, keysym, scancode, separate text commit; scroll source/phase/steps (`src/os/types.zig:526-549`)
- DONE: pointer capture tied to a mount generation, released on unmount and focus loss (`src/ui/input_router.zig`). The disabled guard is in `runtime.zig:1388`
- DONE: nested scroll chains the residual to ancestors (`src/app/input.zig:376`). There is a 6 px drag threshold (`input.zig:17`)
- PARTIAL: per-node event handlers. Nodes have only activate, secondary, hover enter/leave, focus, text, scroll and value (`descriptor.zig:36`). Missing: pointer down/move/up with local coordinates, a key handler on a node (keys only reach the app-wide `onKeyEvent`), drag on any container (only `ButtonOptions.draggable`, delivered through `onDragEvent(action, ev)`), and stop-propagation / prevent-default
- MISSING: hover is not recomputed when geometry moves under a still pointer (no re-pick after layout or scroll in `runtime.zig`)
- MISSING: drag release velocity in `DragEvent` (`src/app/types.zig:16`). `motion.VelocityTracker` is lib only
- PARTIAL: chords with a deadline. `src/ui/shortcuts.zig` exists but isn't wired (PLAN D.5)
- DONE: modal Tab trap and focus restore (overlay `takes_focus`, PLAN C.6)

## 11 Text
- DONE: HarfBuzz shaping via cozmic, system font fallback (`TextEngine.loadSystemFonts`), colour glyph pages (`src/renderer/text_system.zig:1-2`), wrap, max_lines, ellipsis, weight, italic, family, letter spacing
- PARTIAL: bidi. Shaping is bidi-capable, but `caretXForByteOffset` is documented as single-line (`text_system.zig:506`). Mixed-direction caret and selection are unverified
- MISSING: OpenType features and variable-font axes on labels (`LabelOptions` has neither)
- MISSING: rich text from `View` (PLAN D.2; `RichSpan` exists in the renderer)
- MISSING: multi-line editor and selectable labels (PLAN D.2)

## 12 Editing
- DONE: IME preedit overlay, commit as one replacement, surrounding text, caret rectangle (`src/ui/text_field.zig`, `runtime.zig:1428`)
- DONE: coalesced undo/redo, word navigation, Shift-extend, max bytes; passwords suppress copy, cut and a11y export (`text_field.zig:233-240`, `editing.zig:58`)
- DONE: async clipboard paste and the X11/Wayland primary selection (`application.zig` ClipboardBridge)
- PARTIAL: preferred column for vertical movement and grapheme deletion across lines need the multi-line editor (PLAN D.2)

## 13 Scene
- DONE: paint ops for rects, rounded rects, borders, shadows, glyphs, images, paths, materials, backdrop blur and gradients; isolated group opacity (`src/scene/paint_record.zig:12`, `gpu_renderer.zig:1033`)
- DONE: portals and floating surfaces keep their logical owner (`View.portal`, `View.floating`)
- PARTIAL: the app can reach paths and images only through fixed widgets (see 03 canvas)

## 14 Render graph
- DONE (internal): render graph, blur plan, lease protocol (`src/scene/render_graph.zig`, `lease_protocol.zig`); prepare-before-acquire (`application.zig:606`)
- MISSING: device-loss epoch / recreate (see 02)

## 15 Raster and colour
- DONE: hex colours are sRGB, linear premultiplied blending (`src/core/color.zig`, `scene/color_space.zig`)
- PARTIAL: gradients. `GradientOptions` takes 2 colours, linear, radial or 4-corner mesh (`view.zig:370`). Multi-stop is MISSING even though `scene.gradient.Stop[]` supports it. Conic is MISSING
- PARTIAL: continuous (squircle) corners — the `RoundedRect.continuous_corners` flag is in `src/scene/geometry.zig:63`; there is no View option
- PARTIAL: images — `ImageOptions` has fit, uv and tint. No sampling or edge mode, no mip policy (scene has `SampleMode`/`EdgeMode`)
- Out of scope: HDR / wide gamut

## 16 Materials
- PARTIAL: custom shader materials. `MaterialRegistry` (`src/renderer/material.zig`) and `GpuRenderer.custom_materials` exist, but the runtime sets it to null (`runtime.zig:989`). There is no View node or registration API. `zer0.surface` covers only fullscreen shaders

## 17 Effects
- DONE: content blur, backdrop blur, glass tint (`ContainerOptions.content_blur/backdrop_blur/glass_tint`)
- PARTIAL: shadows — `shadow_radius` only. No offset, colour or spread on `ContainerOptions` (the motion channel `shadow_offset_y` exists)
- PARTIAL: perspective / tilt card. `scene.geometry.unprojectWithHomography` and `motion.TiltCard` are lib only. `View` has only 2D `rotation`
- MISSING: reduced-transparency preference with an opaque glass fallback (not in `os.Appearance`, `src/os/types.zig:338`)
- EXPERIMENTAL-ONLY: particles (`src/experimental/motion/particles.zig`). The renderer has a `particle_batch` op, but there is no View API
- MISSING: 3D plugin pass (reasonable to defer)

## 18 Springs
- DONE (lib): analytic spring with all damping branches, f64, retarget keeping velocity, ramp/moving target, settle tolerances, presets (`src/motion/spring_solver.zig`, `spring_presets.zig`, `engine.zig:90`)
- PARTIAL: app access. Springs on node channels only come from `WindowOptions.initial_motions` at start (`application.zig:303`). `runtime.startSpringOn` has no `Ui` or `View` route, and `transition_ms` is an eased colour fade, not a spring (`scene_prep.zig:1006`)

## 19 Tracks, timelines, shared transitions
- DONE (lib): tracks with pause, resume, seek, finish, cancel and Hermite handoff (`src/motion/track.zig`). Timeline with sequence and markers (`src/motion/timeline.zig`). Reduced-motion policy (`reduced_motion.zig`)
- MISSING: an app API to animate a numeric property (opacity, translate, scale, size, colour) when its value changes, with a spring or tween. Today only colours fade (`transition_ms`) and `enter` plays once
- PARTIAL: timeline/sequence/parallel with completion actions — lib only, not reachable from `Ui`
- EXPERIMENTAL-ONLY: stagger, keyframes, layout transitions (`src/experimental/motion/{stagger,keyframe,layout_transition}.zig`) — PLAN D.4
- PARTIAL: shared-element transitions — `motion.SharedElementManager` (`src/motion/shared_element.zig`) is lib only, with no transition key on nodes
- EXPERIMENTAL-ONLY: presence transition with mid-flight reversal (`experimental/motion/transition.zig`), transform decomposition and shortest arc (`channel_value.zig`), choreography recipes (`choreography.zig`)
- MISSING: exit animations (PLAN D.4)
- DONE: reduced motion suppresses enter, transitions and the spinner (`scene_prep.zig:857,1006,1469`)

## 20 Portability / 22 macOS / 23 Windows
- Out of scope now (PLAN H M6). Host/device/surface split exists in `src/os` + `gpu`

## 21 Linux host
- DONE: Wayland + X11 + headless, logical vs physical size, fractional scale, clipboard, IME, AT-SPI, theme/appearance changes (`src/os/linux/*`)
- MISSING: file chooser / open URI portals (PLAN D.6)
- PARTIAL: interactive move and resize — `os.Window.startMove/startResize` exist (`src/os/root.zig:752`), but a `View` app can't mark a drag region or titlebar controls. `AppWindow` exposes only `close`, `repaint` and `as`
- D.8: Wayland first-scale guess

## 24 Accessibility
- DONE: semantic tree with role, name, description, value, states, pos/set size fields, heading level. AT-SPI Accessible, Component, Action, Text and Value (`src/ui/semantics.zig`, `src/os/linux/atspi.zig`). Modal flag. `core.color.contrastRatio` helper
- MISSING: sending announcements and live regions (PLAN D.7)
- MISSING: EditableText, Selection, Table, Collection; labelled-by / described-by (PLAN D.7)
- MISSING: virtual list reports total count and visible indices, plus on-demand realization by key (not in D.7)
- MISSING: built-in high-contrast palette chosen when `Appearance.high_contrast` is set

## 25 Components and theme
- DONE: button, icon button, checkbox (with mixed state), switch, radio, slider (keyboard steps, `runtime.zig:2275`), progress, text/password/search (with clear), number field, menu, submenu, menu bar, context menu, select, autocomplete (typeahead `widget_host.zig:735`), popover, dialog, confirm, tooltip, toast, tabs, split (keyboard resize `widget_host.zig:586`), tree, table with sort header, disclosure, segmented, calendar, date and colour pickers, spinner, link, badge — `src/ui/view.zig`, `src/ui/widgets.zig`
- DONE: anchor flipping and sliding (`src/ui/floating.zig:68`)
- PARTIAL: toggle button only via `control(.behavior = .toggle)`; no convenience method
- PARTIAL: radio group gets arrow navigation via an `arrowKeys` container. No group helper or single tab stop guarantee (unverified)
- MISSING: range slider (two thumbs); sheet (edge-attached dialog); banner
- MISSING: toast pauses its timeout on hover or focus (`ui_handle.zig:169` has only `duration_ms`)
- PARTIAL: table — range and multiple selection, resizable columns (PLAN D.5), frozen header (D.3 sticky), virtualised rows (F.6)
- DONE: semantic tokens, theme subtree overrides via `View.theme`, alias cycle detection (`src/ui/style_tokens.zig:197`), skins via `ControlStyle` and `StateStyles`
- PARTIAL: custom app tokens (PLAN D.5)
- PARTIAL: density — the `Density` token exists (`style_tokens.zig:10`) but no widget reads it
- MISSING: independent text scaling (200%) and RTL mirroring of widgets
- PARTIAL: loading state — `busy` on button and control; whether the width is reserved is unverified

## 26 Assets
- PARTIAL: `image(texture_id)` plus `runtime.createRgbaTexture`. The codecs (`src/images`, a separate `images` module) aren't wired. Background decode, placeholder and cache are in PLAN D.5
- MISSING: resource generation and cancelling stale decodes, request dedup, decoded-pixel and overflow limits, CPU/GPU residency budgets (not spelled out in D.5)
- EXPERIMENTAL-ONLY: keyed async query cache with budget (`experimental/reactive/query_cache.zig`)

## 27 Physics
- DONE (lib): velocity tracker, inertia with edge spring, rubberband, snap points with hysteresis, fixed-step simulation (`src/motion/{velocity_tracker,inertia,rubberband,snap,simulation}.zig`)
- MISSING in scroll containers: kinetic fling, overscroll rubberband, scroll snap points, OS momentum passthrough. `scroll_view.zig` has the math, but `src/app/input.zig` applies wheel deltas directly. D.3 only has smooth wheel scrolling
- EXPERIMENTAL-ONLY: gesture to spring handoff for drag-to-dismiss (`experimental/motion/gesture_spring.zig`), replay recorder (`replay.zig`), XPBD (`xpbd.zig`), follow chain

## 28 Motion review
- DONE (lib): motion trace record (`src/motion/trace.zig`, `MotionEngine.enableTrace`). The engine goes silent on settle (`engine.zig:383` test)
- PARTIAL: no app or debug switch to turn tracing on or export it
- EXPERIMENTAL-ONLY: the five automated motion-quality tests (`experimental/motion/quality_review.zig`)

## Not in PLAN.md Part D but should be
1. Animate any numeric property on change (opacity, translate, scale, rotation, size, colour) with a spring or tween: `ContainerOptions.animate` in `src/ui/view.zig`, sampled through `MotionEngine` in `src/app/scene_prep.zig`. Add `Ui.animate(key, channel, target, spring)` in `src/app/ui_handle.zig`, routed to `runtime.startSpringOn`
2. Timelines from the app (sequence, parallel, completion action): wrap `motion.Timeline` behind `Ui.play(...)` in `ui_handle.zig` plus a runtime tick
3. Shared-element transitions: a `transition_key` on `ContainerOptions`. Wire `motion.SharedElementManager` in `runtime.zig` and `scene_prep.zig`, next to the D.4 exit layer
4. Kinetic scrolling, overscroll rubberband, scroll snap points and momentum passthrough: `src/app/input.zig` scroll path using `motion.inertia`, `rubberband` and `snap`. Snap and overscroll options go on `View.scrollWith`
5. Drag release velocity and drag on any container: add `velocity_x/y` to `DragEvent` (`src/app/types.zig`) from `motion.VelocityTracker`, and `draggable` on `InteractiveActions`/`ContainerOptions`. Promote `experimental/motion/gesture_spring.zig`
6. Per-node pointer and key handlers (down, move and up with local point; key on the focused node; stop propagation): new `HandlerEvent`s in `src/ui/descriptor.zig`, options on `InteractiveActions`, dispatch in `runtime.handlePointer` and `handleKey`
7. Re-pick hover after layout or scroll moves content under a still pointer: `runtime.zig` after layout, using the last pointer position
8. Virtual list: estimated heights corrected on build, scroll anchor preservation, pin to bottom, a range/prefetch callback and a11y total count: `VirtualListOptions` in `view.zig` plus `src/app/virtual_host.zig`. Promote `experimental/ui/virtual_grid.zig` as `View.virtualGrid`
9. Canvas drawing: paths (fill and stroke, with fill rule, dash and joins), gradients, images and text in `src/ui/custom_paint.zig` `PaintList`, mapped to existing `path_fill`/`path_stroke`/`gradient`/`image` ops in `scene_prep.zig`. Add a hit-shape callback
10. Gradients: multi-stop (`stops: []const Stop`) and conic in `GradientOptions` (`view.zig`). Conic also needs a shader branch in `src/renderer/shaders/ui.zig`
11. Shadow offset, colour and spread, plus `continuous_corners`, on `ContainerOptions`. Plumb them to the scene `RoundedRect` and shadow op
12. Perspective / 3D tilt: `rotation_x`, `rotation_y` and `perspective` on `ContainerOptions`, using `scene.geometry` homography for paint and picking. Optional `tilt` driven by `motion.TiltCard`
13. Custom shader materials on nodes: `Application.registerMaterial` plus `View.material(key, id, uniforms)`. Stop nulling `renderer.custom_materials` (`runtime.zig:989`)
14. Particles: promote `experimental/motion/particles.zig` as `View.particles(...)` emitting `particle_batch` ops
15. High-contrast palette and reduced transparency: `ThemeRegistry.publishHighContrast` in `style_tokens.zig`, selected in `runtime.handleAppearanceChanged`. Add `reduce_transparency` to `os.Appearance` and make glass fall back to an opaque surface in `scene_prep.zig`
16. Text scale (200%) independent of icons: `text_scale` in `WindowOptions`/`Appearance`, applied where `scene_prep`/`zafi_bridge` resolve font sizes
17. RTL direction and mirroring: `direction` on `ContainerOptions` passed to zafi in `zafi_bridge.buildStyle`, `TextAlign.start/end`, and mirrored glyphs and arrow keys in `widgets.zig`/`widget_host.zig`
18. Density (compact/comfortable/spacious): have widgets in `widgets.zig` read the `density` token for padding and row heights
19. OpenType features and variable axes on `LabelOptions`, passed to cozmic attrs in `text_system.zig`
20. Caret blink with timed edges (steady under reduced motion): toggle `caret_visible` (`src/app/editing.zig`) from a `widget_host` timer
21. Run post-commit effects: call `graph.flushEffectsGuarded()` in `runtime.pump` after commit
22. Device-loss recovery: handle `DeviceLost` in `application.zig`; recreate the device, pipelines, atlas and textures and keep app state. Add a test with two windows
23. Widgets: range slider, sheet, banner, toggle button and radio group helper (one tab stop) in `widgets.zig`. Toast timeout pause on hover or focus in `widget_host.zig`
24. Image asset limits: max decoded pixels, overflow check, stale-decode cancellation, request dedup and soft/hard cache budgets, spelled out in the D.5 images work (`src/app` image cache, `src/images`)
25. View-level window chrome: a `window_drag` region and titlebar control roles calling `os.Window.startMove/startResize`. Expose the `os.Window` (title, mode) through `AppWindow`
26. Debug tooling: rebuild reasons, motion trace export and promoting `experimental/ui/inspector.zig` as `zer0.debug`, next to the F.1 profile flag
27. Public embed API (ingest, advance, prepare, encode, present over `UiRuntime`) documented in `src/app.zig` (low priority)


Read-only audit at `main` 36c55ab. Classes: DONE (file), PARTIAL (what is missing), MISSING, EXPERIMENTAL-ONLY (in `src/experimental`, not exported or wired), UNWIRED (exported module in `zer0.scene`/`zer0.motion`/`zer0.ui`/`zer0.reactive`, but neither the runtime nor `View` uses it). SDL/Wio mechanics are skipped (ch 56 supersedes them; the project owns `src/os`). Windows/macOS: out of scope. Only `src/os/linux` exists, and Metal/D3D12 parity (ch 37/54/55/56) is still open.

`spec/checks/contracts.zig`: all 12 oracle tests pass under Zig 0.17.1 (run from /tmp with a private cache). No build step runs them, and no src test compares a real implementation against them.

## 29 Tooling
- DONE: `zig build check`, `test`, `test-lib`, `bench`, `examples`, `test-vulkan` (build.zig). Zig→SPIR-V shader compilation happens inside the build graph (build.zig:50).
- MISSING: `zig build gallery`. PLAN D.9 `examples/widgets.zig` would serve as the gallery.
- MISSING: `zig build replay` (trace → snapshots, counters, image deltas). The recorder is EXPERIMENTAL-ONLY (src/experimental/motion/replay.zig).
- PARTIAL: reload ladder. The shader hot-reload API exists (`GpuRenderer.reloadUiShader`, renderer/pipeline_cache.zig, renderer/material.zig) but no file watcher feeds it. Theme reload exists only as system-theme switching. Image reload is missing. State-snapshot restart and native hot swap with rollback are DONE (src/hmr/host.zig, src/hmr/state.zig).
- PARTIAL: inspector. Tree report, memory stats and DOT export are EXPERIMENTAL-ONLY (src/experimental/ui/inspector.zig). Selecting an element to see bounds, inherited tokens, rebuild reason, constraints, draw order, clips, role and live tracks is MISSING.
- MISSING: pause time and step one presentation, for debugging.
- PARTIAL: work counters. `RuntimeStats` (app/runtime.zig:33) counts builder runs, layouts, reshapes and draws. There is no tracing on/off cost comparison and no per-node pass counts.

## 32 Showcases as integration tests
- MISSING: Membership / Night Garden (layered tilted card, shared-key transfer, reduced-motion still). Blocked by the 46/47 gaps below.
- PARTIAL: Workspace. Pieces exist: `tree`, `split`, `tabs`, `menuBar`, examples/quick-open.zig, examples/editor.zig. Still missing: a single workspace app, a split diff, a streaming timeline with anchor stability, and a modal during a sidebar animation.
- MISSING: Gallery (7,300 varied-aspect images, missing/cold assets, churn). Needs `image` from file plus a cache (PLAN D.5) and a variable-height virtual list.
- MISSING: Motion lab (knobs, replay, slow motion, trajectory plots) and Studio (pass toggles, scene export).
- PARTIAL: "scripted replay + free mode" per app. Only Python xdotool scripts exist (scripts/verify_*_x11.py). There is no in-process replay. PLAN D.1 covers the harness.

## 33 Source review (contracts that change what a developer can do)
- DONE: focus, capture and wait timing are window-local; there is no global current window (app/application.zig WindowHost per window).
- PARTIAL: perceptual and physical spring forms. `SpringParams.response/physical/toPerceptual` are DONE (motion/spring_params.zig) but cannot be reached from `View`.
- MISSING: handover tests that check the visible join between outgoing and incoming tracks through the runtime. The math exists in EXPERIMENTAL-ONLY src/experimental/motion/quality_review.zig.

## 35 Validation and release gates
- MISSING: fake clock + deterministic input for app tests (`zer0.testing` Harness). PLAN D.1 covers it.
- PARTIAL: golden images. Pixel readback exists only in probes/vulkan_regression.zig (and `test-vulkan` fails, PLAN D.8.6). There is no `Harness.capture()` on lavapipe, no declared-colour-space compare, and no golden review flow.
- PARTIAL: OOM sweeps. Several exist (src/tests/audit.zig FailingAllocator). Missing: create+commit at every allocation index for a full app (PLAN E.2 covers `testBuild` only).
- MISSING: fault suite. Randomised close/input/async-result order; device lost mid-transition (no device-loss recovery in renderer/app at all); locale change during pending measure; repeated window open/close with live-resource count back at baseline.
- MISSING: release gate "clean example build outside the checkout" (an external consumer project depending on zer0 by path). `build.zig.zon .paths` is already explicit (DONE).

## 36/37 (historical)
- Nothing user-facing beyond the 35 gates. The decision register is superseded by 56.

## 38 Design review
- DONE: structural reads `v.read` / `v.peek` (ui/view.zig). Paint vs layout dirty classification per prop (ui/props.zig:256). Bound `Input.cell` props update without rebuilding the view (`flushBindings`).
- MISSING: presentation track bound to a property (`v.animate` / `Input(T).track`). `Input` has only fixed/cell/themed (ui/view.zig:27). Springs are reachable only via `WindowOptions.initial_motions` and `UiRuntime.startSpringOn`.
- PARTIAL: "a regression names a mount, event, pass and frame". There are only global counters (`RuntimeStats`).

## 39 Authoring
- DONE: component = struct + `view(*View(Action))`, typed action unions (`onAction`). Parent writers `row/column/panel/layer/overlay` with insertion order and no end calls. Epoch check against escaped builders (`ensureEpoch`). `Key.name/Key.item` + enum-literal keys (ui/ids.zig `normalizeKey`). Child action mapping `v.child(key, ChildAction, wrap)`. Custom `v.control` + `focusRing` + `icon`. `number` as a binding.
- PARTIAL: tagged `Input(T)`. It has `fixed/cell/themed` but no `track` variant, and there is no opt-in for layout-affecting tracks (the `layout_track_disallowed` diagnostic exists with nothing to trigger it).
- PARTIAL: local state without hooks. `reactive.Scope.remember/rememberWith` exists (reactive/scope.zig:322), but `View.scope(key, opts, ctx, fn)` hands out no owner. Inside a view there is no `scope.remember(.expanded, bool, false)`. Widget-private state lives in the library `widget.Store` only.
- PARTIAL: `update(tx, action)` as one transaction. `zer0.Tx` exists (reactive/tx.zig), but the runtime calls `onAction(act)` directly (app/runtime.zig:1510). Each `Cell.set` flushes on its own, and a failing action does not roll back its earlier writes.
- PARTIAL: diagnostics. Error set + `Diagnostic` with both source locations exist (ui/errors.zig, reconcile_keyed.zig:79), but nothing formats or prints them on a failed commit. The developer only sees `last_rebuild_error`.
- MISSING: authoring-cost acceptance (1/50/500 repetitions: code size and incremental compile time). This is a bench-phase item.

## 40 Reactivity
- DONE: Cell / Memo / Reads with dynamic dependencies, push-and-check, cycle path, equality policies including fixed-point, effects, transactions with savepoints, validators and queued commands, external-store stamps (reactive/graph.zig, tx.zig, equality.zig, effect.zig). Differential oracle (reactive/oracle.zig).
- PARTIAL: effects tied to UI mount (start a subscription only after a successful mount, cleanup on unmount). `Scope.effect` exists, but `View` has no `effect`/`onMount` and runtime scopes register no effects. Lifecycle hooks are EXPERIMENTAL-ONLY (src/experimental/ui/component.zig).
- PARTIAL: one application cell feeding several windows. Each `UiRuntime` owns its own `Graph` (app/runtime.zig:97). examples/windows.zig shares plain data plus `repaint`. The hidden-window stale tracker is EXPERIMENTAL-ONLY (src/experimental/reactive/window_view.zig).
- EXPERIMENTAL-ONLY: combinators `map/combine/select` (signal_ops.zig), keyed collections (map_signal.zig, entity_store.zig, derived_slice.zig), lenses, context injection (reactive/context.zig).

## 41 Async, resources, cancellation
- DONE: `Ui.run(work, args, done)` background work posting a typed action (app/ui_handle.zig:309). `Ui.after/every/cancel` timers.
- UNWIRED: `Load(T)`, `ResourceController` (latest/serial/join/ignore/parallel policies, debounce, owner-generation reset), `SerialQueue`, `JoinCoordinator`, `BoundedPool` (reactive/resource.zig). Nothing in app/ or ui/ uses them.
- MISSING: declarative `scope.resource(.key, .{ .input, .start, .policy, .debounce, .keep_previous })` owned by a mount, with the runtime diffing declarations, admitting tasks and publishing `Load(T)` revisions into a cell.
- MISSING: cancellation for `Ui.run`. It returns no handle, has no `task.checkpoint()`, no latest-wins supersession and no delivery-after-unmount guard. A result that arrives after its owner is gone is still sent as an action (E.2 only tests the closed-window case).
- EXPERIMENTAL-ONLY: pre-reserved completion delivery (reactive/delivery.zig), optimistic actions (optimistic.zig), query cache (query_cache.zig), persist/autosave (persist.zig, PLAN D.5 settings).

## 42 Presenter
- DONE: input hit-tests against the displayed snapshot, not the newest staged one (app/runtime.zig:1694 `displayed_snap`). The idle app sleeps (`nextHostWaitNs`). Wayland frame callbacks.
- UNWIRED: `PresenterMachine` (scene/presenter.zig) and the hit-history ring with confirmed/predicted pick (scene/picking.zig history parts). renderer/frame_driver.zig references the machine; app/ does not.
- MISSING: presentation feedback (`wp_presentation`) for confirmed display times. Needed for the 30/52 latency clocks (bench phase).

## 43 Device (superseded parts skipped)
- MISSING: device-loss recovery (invalidate dependent windows, rebuild, keep logical intent).
- PARTIAL: deferred acquire retains dirty work with a bounded retry (ch 56, app/application.zig). No test covers minimized/hidden windows not spinning.

## 44 Materials
- PARTIAL: custom materials. `Manifest`, cache key, variants, fallback and atomic reload exist (renderer/material.zig), and the renderer has a `CustomResolver` hook (renderer/gpu_renderer.zig:47). The runtime sets it to null (app/runtime.zig:989), and there is no `View` API to attach a material with typed uniforms or texture inputs to a node.
- MISSING: material fixtures (rounded button, two-texture foil, separable blur, instanced grid) run through the public API with pixel compare. ABI checks exist only in contracts.zig and renderer/abi.zig.

## 45 Render plan
- DONE: isolated group opacity (`GroupSurface`, renderer/gpu_renderer.zig:131). Backdrop/content blur via `backdrop_blur`, `content_blur`, `glass_tint` on containers. Paths flattened with Mat4 world transforms (gpu_renderer.zig:792). CPU colour oracle used in scene tests (scene/cpu_oracle.zig).
- UNWIRED: render-graph compiler (scene/render_graph.zig), damage tracking (scene/damage.zig), blur plan (scene/blur_plan.zig), raster cache, resource pool. These are an optimization-phase decision.

## 46 Membership (capabilities the showcase needs)
- MISSING: 3D perspective / tilt on a layer (`perspective`, `tilt` props). Containers take only translate/scale/rotation/opacity (ui/view.zig:91). The math exists (motion/tilt_card.zig, EXPERIMENTAL-ONLY quaternion.zig).
- MISSING: per-node local pointer stream (normalized pointer relative to a stationary interaction rect). `HandlerEvent` has only enter/leave/activate (ui/descriptor.zig:36).
- MISSING: continuous phase value driving a property (`scope.phase(period, clock, pause_when, reduce_motion)`). `PhaseClock` with pause-reason sets is UNWIRED (motion/clock.zig). The oscillator is EXPERIMENTAL-ONLY.
- PARTIAL: layered art. `image` takes only a `texture_id` (ui/view.zig:352). Loading from file is covered by PLAN D.5. A depth offset per plane needs the track binding.
- DONE: reduced-motion preference follows the desktop (app/runtime.zig:1859). Enter/transition/spinner honour it (app/scene_prep.zig:857).

## 47 Motion API
- UNWIRED: `Timeline` DAG with skip/restart/generation (motion/timeline.zig), `SharedElementManager` (motion/shared_element.zig), `VelocityTracker`, inertia, snap, rubberband (motion/*).
- MISSING: `scope.transition(key, cell, .{ enter, leave, on_reverse = .preserve_velocity, reduce_motion })`: a destination track retargeted from the current pose and velocity when a bound value changes. Only colour tweens exist (`transition_ms`, `Looks` in app/scene_prep.zig:571). Presence logic is EXPERIMENTAL-ONLY (src/experimental/motion/transition.zig).
- MISSING: timeline authoring from a view with `.on(.finished, action)`. PLAN D.4 lists stagger and keyframes only.
- MISSING: shared-element transfer (`tx.transfer(key, source, destination, when_missing)`) across a navigation.
- MISSING: gesture handoff `drag(...).releaseTo(stops, projection, spring)` with rubber-band and keyboard stop selection. `draggable` + `onDragEvent` exist. The controller is EXPERIMENTAL-ONLY (src/experimental/motion/gesture_spring.zig).
- EXPERIMENTAL-ONLY: scroll-linked progress (scroll_driver.zig), FLIP layout transitions (layout_transition.zig, PLAN D.4), choreography recipes, follow chains, keyframes, stagger (PLAN D.4).

## 48 Layout engine
- DONE: flex row/column with grow/shrink/basis/wrap, min/max, aspect, absolute inset, baseline alignment (ui/zafi_bridge.zig:236). Keyed virtual list with uniform or given heights, overscan, active row reveal (`View.virtualList`). Fenwick heights + anchor helper (ui/virtual_list.zig).
- MISSING: grid with bounded `min/ideal/max` tracks and spans. PLAN D.3 covers it.
- MISSING: adaptive scopes / container queries. A branch is chosen from the constraints the parent offers, with optional hysteresis from the previous committed mode.
- PARTIAL: virtual list. Missing: estimated plus measured row heights (async height correction), a keyed source (`key_at`, `revision_at`), anchor preservation on insert and height correction, `follow_end`, directional overscan, and per-mode anchor precedence (thumb drag / follow end / explicit target).
- PARTIAL: sticky headers. Only math exists (ui/scroll_view.zig:101). PLAN D.3 covers it.
- MISSING: inspector per-node measure pass counts and constraint changes.

## 49 Text engine
- DONE: shaping, bidi and fallback through cozmic + HarfBuzz/FreeType (renderer/text_system.zig, zig-pkg cozmic bidi_para.zig, fallback.zig). System font loading. Single-line field with grapheme-safe edits, word navigation, undo coalescing, password masking (no copy, protected a11y state, Wayland content type) (ui/text_field.zig, app/runtime.zig:2374). IME preedit and commit on Wayland and X11. Enter submits only outside composition. AT-SPI Text Get/SetCaretOffset.
- MISSING: multi-line `textArea`, rich text, selectable labels. PLAN D.2 covers all three.
- MISSING: caret affinity (upstream/downstream) at soft-wrap boundaries, plus anchor/active selection kept separately for Shift-extend direction. Needed by textArea; not named in D.2.
- PARTIAL: Wayland surrounding text is sent only when the whole buffer is under 4000 bytes (os/linux/wayland.zig:1535). Large documents need a valid UTF-8 window around the caret with a stored base offset.
- MISSING: large-document support. Rope or checkpoint byte↔UTF-16/line maps, and the a11y long-text exposure without per-character subtrees.
- MISSING: rewrap oracle test (600→370→600 compared with a cold layout, including caret stops and both affinities).

## 50 Behaviour / headless kit
- DONE: dialog with title/open/dismiss, focus kept inside and returned to the opener (widget_host.zig:303). Floating placement flip/shift/constrain (ui/floating.zig + `limitOverlays`). Nested surfaces with Escape and outside-press closing the chain. Busy/disabled/selected/active as separate semantic states. Semantic diff by property group (ui/semantics.zig:156). `pos_in_set/set_size` fields.
- PARTIAL: dialog options. `initial_focus` / `restore_focus` policy are not configurable (`DialogOptions` has only title/open/dismiss, ui/view.zig:489).
- PARTIAL: combobox. `View.combobox` primitive + `autocomplete` widget exist. Missing: highlight separate from committed selection, active-descendant exposure to AT-SPI (`FocusManager.active_descendant` exists, ui/focus.zig:19), and async result refresh that keeps the active key. `PaletteMachine` (ui/command_palette.zig) is UNWIRED; PLAN D.5 covers it.
- UNWIRED: press guard against content changing under a held press (`PressGuard`, ui/press_guard.zig). Destructive rows reached by reorder need it.
- PARTIAL: submenu safe triangle. `floating.pointInTriangle` exists, but menus use a 180 ms rest only. `MenuAim` is EXPERIMENTAL-ONLY (src/experimental/ui/menu.zig).
- MISSING: conformance script (keyboard-only palette with Japanese IME commit, theme switch, trackpad scroll, late stale result, hidden window). It also needs logical action log + semantic event export.

## 51 Composition
- PARTIAL: `Sink(Action)` type exists (ui/handler.zig:37), but there is no `child.sink()` on `View`. Background producers use `Ui.send` (DONE).
- PARTIAL: style cascade. `View.theme(key, ThemeId)` subtree + `UiRuntime.publishTheme(parent, defs)` with cycle detection exist (ui/style_tokens.zig, app/runtime.zig:464). Missing: an app-facing `extend` reachable from the view or `Ui`, non-colour tokens (density, spacing, radius, font scale), and inherited locale/density/contrast/font-scale context (EXPERIMENTAL-ONLY src/experimental/ui/context.zig). PLAN D.5 covers custom names only.
- PARTIAL: `canvas`. It records only fill_rect, stroke_rect, line and clip (ui/custom_paint.zig:8). Missing: path, text, image and gradient commands, plus `measure`, `hit` (stable logical ranges), `semantics` and `actions` callbacks. The renderer already draws paths.
- DONE (undocumented): embedding through `UiRuntime` (`pump(now)`, `nextHostWaitNs`, `handlePointer`, `prepareFrame`, app/runtime.zig). There is no embedding guide or example.
- MISSING: module acceptance test (two windows, two themes, one document, a save surviving a window close).

## 53 Internals (user-visible parts)
- PARTIAL: cache budgets / memory governor. utils/budget.zig exists; there is no shared governor for image and glyph caches. Images are not loaded yet (PLAN D.5).
- DONE: failure-atomic staging with journal and rollback (ui/staging.zig, ui/reconciler.zig).

## 54/55 Decision tests, first slice
- MISSING: first-slice demo through the public API (an illustrated card that tilts and settles, keyboard detail/back, sleeps after settling). It needs the 46/47 items.
- MISSING: build step running spec/checks/contracts.zig, and differential tests of the real solver, virtual list range, picking and lease against those oracles.
- PARTIAL: per-host status table (build/launch/text/input/a11y/pacing/effects/clean install). Linux suites exist (scripts/verify_os_*.sh); there is no table.

## 56 Native
- DONE: owned windowing in src/os (Wayland, X11, headless). Two live windows (`Application`/`AppWindow`). Bounded retry when acquire gives no image.
- PARTIAL: "one shaped selectable text line with the same hit geometry": selectable labels are PLAN D.2.

---

## Not in PLAN.md Part D but should be
- Track-bound properties: `Input(T).track` + `v.animate(source, transition)` on opacity/translate/scale/rotation, wired to `MotionEngine` → src/ui/view.zig (Input), src/app/scene_prep.zig (sample), src/app/runtime.zig.
- Value transitions on cell change (`View.transition` / `Spring.response` policy, velocity-preserving retarget, reduced-motion policy): promote src/experimental/motion/transition.zig → src/motion/, API on View.
- Timeline from a view with completion actions, plus generation invalidation on unmount: wire motion/timeline.zig → src/app/runtime.zig, `View.timeline`.
- Shared-element transfer across navigation: wire motion/shared_element.zig → src/app/scene_prep.zig overlay pass.
- Gesture release-to-snap (`drag().releaseTo`), rubber-band, keyboard stops: promote experimental/motion/gesture_spring.zig, use motion/snap.zig + velocity_tracker → View option on `control`.
- Continuous phase driver with pause reasons (`View.phase`): wire motion/clock.zig PhaseClock → runtime deadlines (idle-wake aware).
- Perspective/tilt layer transform and per-node local pointer events: new props in src/ui/props.zig, `pointer_move` HandlerEvent in ui/descriptor.zig, Mat4 already in renderer.
- Custom materials from the view (`View.material(key, Manifest, uniforms, textures)`): wire renderer `CustomResolver` in src/app/runtime.zig. Add the foil fixture to the harness.
- Declarative resources: `View`/scope `resource(...)` publishing `Load(T)`, using reactive/resource.zig policies; delivery via experimental/reactive/delivery.zig → new src/app/resources.zig.
- Cancellable `Ui.run`: return a task handle with `cancel()`, cooperative `checkpoint`, latest-wins, drop after owner unmount → src/app/ui_handle.zig.
- Transactional actions: run `onAction` inside `Tx` (or a batch), roll back on error, publish once → src/app/runtime.zig `dispatchAction`.
- View-level local state and mount effects: `View.scope` hands an owner with `remember` and `effect`/`onMount` → src/ui/view.zig + reactive/scope.zig.
- Shared application graph across windows, so one Cell feeds both windows → src/app/application.zig (Application-owned Graph) or a promoted experimental/reactive/window_view.zig.
- Readable diagnostics: format `ui.errors.Diagnostic` (parent path, both source locations, remedy) and log it on failed build/commit → src/ui/errors.zig + runtime.
- Virtual list v2: estimated/measured heights, keyed source with revision, anchor preservation, `follow_end`, scrollbar-thumb/explicit-target precedence → src/ui/view.zig `virtualList`, src/app/virtual_host.zig.
- Adaptive scopes / container queries with optional hysteresis → src/ui/view.zig (`adaptive`), zafi_bridge constraint hand-off.
- Text: caret affinity, separate anchor/active, a Wayland surrounding-text window for large buffers, rope/checkpoint maps, rewrap oracle test → src/ui/text_area.zig (D.2), src/os/linux/wayland.zig.
- Canvas v2: path/text/image/gradient commands plus measure/hit/semantics/actions callbacks → src/ui/custom_paint.zig, src/ui/view.zig `canvasWith`.
- Combobox/dialog completeness: highlight vs selection, active descendant to AT-SPI, `initial_focus`/`restore_focus` options; wire `PressGuard` and a safe-triangle menu aim → src/ui/widgets.zig, src/app/widget_host.zig, src/os/linux/atspi.zig.
- Theme: `Child.sink()`, non-colour tokens (density, spacing, radius), inherited context (locale, contrast, font scale), desktop text-scale factor from the portal → src/ui/style_tokens.zig, src/os/linux/system.zig (appearance), promote experimental/ui/context.zig.
- Device-loss recovery path → src/renderer/gpu_renderer.zig + src/app/application.zig.
- Validation: `zig build test-contracts` (spec/checks), a harness pixel capture on lavapipe with goldens, the fault suite (random close/input/async order, open/close resource baseline), and an external consumer build script → build.zig, src/testing.zig, scripts/verify_consumer.sh.
- Tooling: a select-to-inspect inspector overlay (bounds, tokens, rebuild reason, tracks), pause/step time, and a shader/theme file watcher feeding `reloadUiShader` → promote experimental/ui/inspector.zig into src/app/inspector.zig.
- Showcases as harness-driven integration apps: Night Garden, Workspace, Gallery (7,300 items), Motion lab → examples/ + scripts.

## For the optimization/benchmark phase
Workloads and acceptance numbers (spec 30, 52; Coffee figures in 31 are reference only, not reproduced):
- Quiescent window: 0 library frames or polling timers in 30 s (host wake trace, caret blink off, external observation).
- Warm fixed list: 0 backing-allocator calls across 10,000 frames. Warm scroll gate: alloc/resize/remap = 0, retained capacity settles, 0 GPU resource creations in the resident case.
- Warm image shelf: median UI CPU < 100 µs, p99 < 500 µs.
- 120 Hz: p99 end-to-end frame service < 8.33 ms on the baseline scene.
- Minimal app: < 2 MiB stripped, < 30 MiB private resident idle.
- Local view edit: < 500 ms to displayed change.
- Clean build: debug < 5 s, optimized < 20 s (warm and cold reported separately).
- Startup: first useful frame < 75 ms. Also log first CPU frame, first GPU frame and first responsive input.
- Minimal launch (heading + field + button), cold and warm series.
- Gallery 7,300 items: resident, cold traversal and pressure runs. Scroll trace in units/s over time: ramp to 1,800 u/s over 0.25 s, hold 2 s, reverse over 0.5 s.
- Document edit: 10,000 seeded lines (ASCII, RTL, combining marks, tabs, long lines). Insert at start, middle and end; paragraph join; IME commit.
- Dense grid: 13,000 items. Width sweep and oscillation around one threshold.
- Pure motion: 200 cards with independent transforms + one moving overlay. Transform-only runs need 0 structural evaluations after warmup.
- Reactivity storage (40): 50,000 rows × 2 bindings, one theme source with 50,000 subscribers, 5,000 conditional flips, a 10,000-memo chain, including teardown.
- Lists (48): 10,000 and 1,000,000 rows. Create, scroll, mid insert, resize, density change, font load.
- Memory (53): peak by subsystem at 100, 10,000 and 100,000 nodes. Node hot-record budget 64 B (≈6.1 MiB per 100k nodes).
- Stall injection (42/54): 20, 50 and 100 ms UI stalls. Measure missed opportunities and click accuracy.
- Protocol: pin revision, compiler, flags, driver, scale, fonts and assets. At least 5 interleaved rounds. Nearest-rank percentiles (index ceil(pN)−1), integer-ns raw samples, JSON manifest (spec 52). Count allocations at four boundaries (UI arena, backing allocator, native, GPU).
- Prerequisites to build then: a per-frame profile flag (PLAN F.1), `wp_presentation` feedback, the PresenterMachine, and damage/render-graph wiring (scene/), all UNWIRED today.
