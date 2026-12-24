# zer0

An experimental native Zig desktop UI library. The first runnable example, **Afterglow**, uses a local Wio fork, direct Vulkan presentation, a retained Zafi layout and procedural artwork. No SDL runtime is involved.

![Afterglow at rest, tilted and resized](docs/afterglow.png)

## Try it on Linux

Use Zig 0.17.1 with a Wayland or X11 session and a Vulkan 1.3 driver. The first build needs access to the pinned Zig packages. The checked-in SPIR-V means ordinary builds do not need a shader compiler.

```sh
zig build check
zig build test
zig build test-vulkan
zig build run
zig build run -- --smoke
zig build run-counter
zig build run-counter -- --smoke --trace
zig build run-motion-probe
zig build run-interact
zig build run-quick-open
zig build run-quick-open -- --items 5000 --smoke --trace
zig build bench -Doptimize=ReleaseFast
python3 scripts/verify_counter_x11.py
python3 scripts/verify_motion_routing_x11.py
python3 scripts/verify_interact_x11.py
python3 scripts/verify_quick_open_x11.py
python3 scripts/verify_examples_x11.py
```

### Afterglow (`zig build run`)

Move the pointer across the card to shift the mountain layers and highlight. Click the card or press Space to toggle zoom. Escape closes the window. Smoke mode presents three frames and exits.

### Counter (`zig build run-counter`)

A native retained example built strictly on the public typed `zer0.ui.View(Action)` API via `zer0.app.runWindow` (no access to `StagedTree.nodes`, raw props, `PaintOp`s, glyph emission, or mount rects). Supports pointer hover/press/capture/release/drag-out cancel, window focus loss cancel, `Tab`/`Shift+Tab` focus traversal with a visible focus ring, `Space`/`Enter` activation, reactive `Memo(bool)` enabling of **Reset**, window resize centering, and clean idle quiescence.

### Motion Probe (`zig build run-motion-probe`)

Uses `zer0.app.MotionRequest` and `WindowOptions.initial_motions` / `reduce_motion` (zero private action-map, slot, or paint-record access) to verify that pointer routing follows the displayed transformed pose instead of stale layout rects (`--dy -54` or `--dy 60`).

### Scroll & Drag (`zig build run-interact`)

A composed public-API example combining:
- An outer clipped `.scroll` region containing `Item 1..8`, a draggable `Scroll Drag` button inside the scrollable content, and a nested `.scroll` (`Sub 1..4`).
- **Explicit scroll & focus policies:**
  - `Tab`/`Shift+Tab` (and window resize while keyboard focus is visible) automatically reveals the focused descendant with a `6 px` focus-ring margin across all nested `.scroll` ancestors (innermost first, accounting for effective reactive/motion offsets).
  - Intentional wheel scrolling is never fought by focus-follow scrolling.
  - Pressing `Enter`/`Space` while the focused control is scrolled out of view reveals it first without firing a hidden activation; a subsequent press activates visibly.
  - `Home`/`End` jump to exact `0` and real content `max_scroll` (verified on lists `> 10,000` logical units).
  - Wheel scrolling preserves fractional high-resolution deltas (`wheel_dy * 40.0` logical px) and chains unconsumed residual deltas upward to enclosing `.scroll` ancestors at bounds.
- **Explicit drag lifecycle (`DragPhase`: `.begin`, `.update`, `.commit`, `.cancel`):**
  - Pointer capture with a `6 px` drag threshold (click below threshold activates once; dragging suppresses click on release), `gesture_id` ownership checking, and application-owned pre-gesture baseline so `Escape` / focus loss / unmount rolls back only the current gesture and preserves prior drags and keyboard `Arrow` nudges.
  - `.mouse_leave` clears hover only (`InputRouter.onPointerLeave`) without emitting synthetic off-screen deltas into active drags, and releasing outside the client area (`in_window = false`) never activates a button at stale `pointer_pos`.

### Quick Open (`zig build run-quick-open`)

A single-file example in [examples/quick-open.zig](examples/quick-open.zig) authored strictly on the public typed `zer0` API with zero process globals (`--items N`, `--smoke`, `--trace`; default 500 synthetic paths):
- **Application-owned lifecycle:** Initialized via `zer0.app.runWindowWith` (`initWith` / `deinit`) with heap-owned dynamic UTF-8 query and opened-path buffers (no fixed-byte truncation).
- **Live structural `v.read(...)` reactivity:** Header title/match count updates automatically when `match_count` changes (zero manual `needs_rebuild`), with `v.peek` untracked, lazy memo equal-value suppression, transaction coalescing, dynamic branch read-set replacement, deterministic `FailingAllocator` rollback safety, and observer disposal on unmount.
- **Scoped rebuilds (`v.scope`):** `results_scope` and `detail_scope` subscribe independently so typing, selecting, or reordering never rebuilds unrelated siblings or disrupts the focused editor.
- **Virtualized list (`v.virtualListItemsWithOptions` + `src/app/virtual_host.zig`):** Realizes only visible + overscan rows via `fixedVisibleRange` (`17` live mounts at both 500 and 5,000 items), preserving overlapping row mounts across parent-scope rebuilds. Supports narrow reactive `active_item_id_from`, `active_index_from`, and `reveal_seq_from` bindings so selection movement flips `HotNode.flag_selected` directly (zero `results_scope` rebuild, zero unchanged-row reshape) and reveals unrealized targets inside the constrained padded viewport.
- **Explicit scroll/reveal policy:** Ordinary wheel scrolling never snaps back to the active item; keyboard navigation (`Up`/`Down`), filtering, insert/delete/reorder, window resize, and `Enter` reveal the active row so visible selected row, detail pane, and opened key always agree.
- **Retained editable `TextField` (`v.textField`):** Preserves `v.input` while adding UTF-8 `.char` input, grapheme-safe deletion/navigation, `Space` as text (never button activation while focused), `Home`/`End`, `Shift` selection, shaped pointer hit-to-caret and drag selection, clipboard hooks (`Ctrl+C/X/V`), undo/redo (`Ctrl+Z/Shift+Z/Y`), horizontal caret reveal, IME preedit isolation (`.preview_reset`, `.preview_char`, `.preview_cursor` with `Enter`/`Escape` composition guards), and live semantic `value_text`.
- **Foreground portal overlay (`v.portalOverlay`):** Launched from inside a clipped `.scroll` strip (`Commands...`), emitted in a frontmost unclipped root pass with dark scrim, `Escape` dismissal without quitting, outside-click release consumption, focus restoration, and duplicate local keys (`.title`, `.action_btn`) scoped to parent/feature (`UiRuntime.resolveMountByPath`; `resolveMountByKey` rejects ambiguity with `error.AmbiguousKey`).

### Software-driver checks (X11 / Xvfb)

On Linux with Mesa llvmpipe, `Xvfb`, `xdotool`, and ImageMagick `import` installed:

```sh
xvfb-run -a -s "-screen 0 1280x900x24" env XDG_SESSION_TYPE=x11 \
  VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.x86_64.json \
  zig-out/bin/zer0 --smoke

python3 scripts/verify_counter_x11.py
```

Note: `src/spirv/` emits pure-Zig SPIR-V 1.3 for the retained renderer; the GLSL commands below apply only to the preserved Afterglow control shader pair.

```sh
glslc src/renderer/fullscreen.vert -o src/renderer/fullscreen.vert.spv
glslc src/renderer/card.frag -o src/renderer/card.frag.spv
```

## Library boundary

The package exports the `zer0` module in [src/root.zig](src/root.zig):
- **Afterglow control:** [src/main.zig](src/main.zig) and [src/desktop.zig](src/desktop.zig) (`runSurface`) remain untouched as the original procedural fullscreen Vulkan example.
- **Authoritative retained runtime:** [src/app.zig](src/app.zig) is a thin public re-export facade over modular subsystems in `src/app/`:
  - [src/app/structural.zig](src/app/structural.zig): `StructuralScheduler` linking `StagedTree.reads` and `v.scope` boundaries into `reactive.Graph` (with explicit `ScopeSignal` ownership transfer and `rollbackAppended`).
  - [src/app/virtual_host.zig](src/app/virtual_host.zig): `VirtualHost` owning virtual range realization, constrained pre-layout viewport/padding calculation, reveal by stable key/index, and narrow `flag_selected` updates.
  - [src/app/editing.zig](src/app/editing.zig): `FieldRegistry` managing retained `TextField` state, shaped caret/hit mapping, IME preedit, clipboard hooks, and undo/redo.
  - [src/app/input.zig](src/app/input.zig): `DragState` and `ScrollController` (with `virtual_totals` and portal exclusion).
  - [src/app/scene_prep.zig](src/app/scene_prep.zig): OOM-safe `LabelCache` and `emitTree` (selection/caret/preedit rendering, virtual row offsets, deferred unclipped portals).
  - [src/app/runtime.zig](src/app/runtime.zig): `UiRuntime(App)` (`create`/`createWith`) with pre-reserved transactional action swaps, `actions_moved` ownership disarm, `recycle_snap` exclusive double-buffer snapshot reuse, `OverlayStack` sync, `MotionEngine`, `GpuRenderer`, and strict `candidate_snap` → `displayed_snap` promotion (successful `present()` / `executePass()` fallback boundary until OS display-confirmation timing is wired).
  - [src/app/platform.zig](src/app/platform.zig): `runWindow` / `runWindowWith` hosting native Linux Wayland/X11 `wio` windows, IME text input toggling, clipboard callbacks, key repeat, and swapchain presentation.
- **Hot-path & safety fixes:** Fixed the `ScopeSignal` double-free in `ensureScope`, armed/disarmed `next_actions`/`next_owners` ownership in `rebuildAndCommit`, pre-reserved action swaps before `commitSubtreeInto`, added `rollbackAppended` + virtual-list backup restoration on partial registration failure, added full `errdefer` coverage in `createWith`, preserved externally managed `.virtual_list` children across parent-scope rebuilds in `reconciler.zig`, clamped stale `scroll.offsets` in `syncVirtualLists`, added `SceneSnapshot.reset` exclusive buffer recycling, pooled `pass_builds` and `group_stack` in `GpuRenderer`, stack-buffered `TransformTree.ensureWorld`, reusable `diffSnapshotsReusable` / `AccessibilityBridge.publishBorrowed`, `zafi_bridge.zig` `.portal` vertical/absolute layout, and the `05a6a1e` `prepareFrame` double-free on `prepareSnapshot` errors.
- **Integrated windowing (`src/platform/wio/`):** The local Wio fork now lives directly inside [src/platform/wio](src/platform/wio) (built as the `wio` module by `build.zig` with no `vendor/` directory), preserving X11/Wayland support, borrowed native surfaces, deadline-based timed waits, and `v0.1.0` transparent/custom-chrome extensions.
- **Typed authoring:** [src/counter_main.zig](src/counter_main.zig), [src/motion_probe_main.zig](src/motion_probe_main.zig), [src/interact_main.zig](src/interact_main.zig), and [examples/quick-open.zig](examples/quick-open.zig) consume only public `zer0.ui.View(Action)`, `zer0.reactive`, and `zer0.app.runWindow` / `runWindowWith`.

## Full-path list benchmarks (`ReleaseFast`, CPU preparation only)

Measured with `zig build bench -Doptimize=ReleaseFast` ([src/probes/list_perf_bench.zig](src/probes/list_perf_bench.zig)) on the dummy GPU backend with a counting backing allocator (`zer0.utils.metrics.Counting`) after a 4-frame warmup (CPU preparation timing only, not GPU latency). The recorded baseline used a preallocated 1,500,000-vertex buffer. Both modes now start with the default capacity and grow as needed.

| Workload | Items | Metric | Baseline (`.scroll`) | Virtual (`VirtualHost` + `v.scope`) |
| --- | ---: | --- | ---: | ---: |
| Init | 500 | time / mounts / shapes / allocs / live | `28,262 µs` / `504` / `501` / `12,577` / `11.37 MB` | `2,950 µs` / `17` / `12` / `1,326` / `2.23 MB` |
| Same-range scroll (40 × ±10px) | 500 | p50 / p95 / allocs / bytes | `5,640 µs` / `5,858 µs` / `0` / `0 B` | `155 µs` / `199 µs` / `0` / `0 B` |
| Range-crossing scroll (40 × ±80px) | 500 | p50 / p95 / vrows / allocs / bytes | `5,614 µs` / `5,759 µs` / `0` / `0` / `0 B` | `236 µs` / `323 µs` / `550` / `2,746` / `1.51 MB` |
| Warm hover (40 steps) | 500 | p50 / p95 / allocs / bytes | `5,559 µs` / `5,793 µs` / `0` / `0 B` | `155 µs` / `182 µs` / `0` / `0 B` |
| Selection nav (20 `Down`) | 500 | p50 / p95 / scopes / layouts / shapes / allocs | n/a | `214 µs` / `238 µs` / `0` / `12` / `12` / `659` |
| Filter (`all→10→all`) | 500 | total / builders / shapes / allocs / peak | `10,610 µs` / `2 root` / `490` / `9,894` / `15.15 MB` | `477 µs` / `0 root, 2 scoped` / `10` / `274` / `2.49 MB` |
| Init | 5,000 | time / mounts / shapes / allocs / live | `197,795 µs` / `5,004` / `5,001` / `108,452` / `92.98 MB` | `2,828 µs` / `17` / `12` / `1,326` / `2.23 MB` |
| Same-range scroll (40 × ±10px) | 5,000 | p50 / p95 / allocs / bytes | `61,755 µs` / `66,539 µs` / `0` / `0 B` | `154 µs` / `208 µs` / `0` / `0 B` |
| Range-crossing scroll (40 × ±80px) | 5,000 | p50 / p95 / vrows / allocs / bytes | `61,977 µs` / `63,547 µs` / `0` / `0` / `0 B` | `232 µs` / `326 µs` / `550` / `2,746` / `1.51 MB` |
| Warm hover (40 steps) | 5,000 | p50 / p95 / allocs / bytes | `61,216 µs` / `63,893 µs` / `0` / `0 B` | `154 µs` / `166 µs` / `0` / `0 B` |
| Selection nav (20 `Down`) | 5,000 | p50 / p95 / scopes / layouts / shapes / allocs | n/a | `214 µs` / `225 µs` / `0` / `12` / `12` / `659` |
| Filter (`all→10→all`) | 5,000 | total / builders / shapes / allocs / peak | `118,022 µs` / `2 root` / `4,990` / `99,903` / `123.09 MB` | `566 µs` / `0 root, 2 scoped` / `10` / `274` / `2.49 MB` |

**Regression & remaining work:** After exclusive `recycle_snap` reuse and `GpuRenderer` scratch pooling (`pass_builds_pool`, `group_stack_scratch`), warm **same-range scroll** and **hover** allocate `0 B` (`0` allocs across 40 steps, `snaps=40`). Range-crossing scroll (`±80 px`, >2 rows/step) still allocates `2,746` times / `1.51 MB` across 40 steps (mounting/unmounting and shaping `86` newly entering rows), though CPU p50 is `267×` faster than the 5,000-item baseline and invariant across 500 vs 5,000 items.

## Drawing and native windows

Use `zer0.desktop.runWindow` or `runWindowWith` for a retained app. The host uses wio, Vulkan, GpuRenderer and TextEngine. An optional `pub fn onNativeEvent(self: *App, window: *zer0.wio.Window, event: zer0.wio.Event) !void` receives each event before built-in handling. Linux windows expose `startMove()`, `startResize(.bottom_right)` and `setVisible(bool)`. Request `.custom_chrome = true` for client decorations. For transparency set `.transparent = true` and use a transparent clear color. X11 requires a 32-bit TrueColor visual and a compositor for visible transparency. Pause presentation while hidden on Wayland.

Swapchains default to sRGB attachments for linear premultiplied paint colors. Initialization fails with `NoUsableSurfaceFormat` if the requested format is unavailable. The fullscreen shader host and examples with pre-encoded colors explicitly select `.linear_blending = false` for UNORM attachments.

### Paint operations

- `.gradient` uses normalized bounds coordinates, up to eight sorted stops for linear or radial fills, or four mesh colors in clockwise order from top left.
- `.path_fill` and `.path_stroke` borrow a `Path2D`. Include the stroke in the supplied bounds. Fills use scanline winding and strokes use round joins and caps with pixel-center coverage. `.particle_batch` takes a slice of colored rectangles with an optional radius. Keep all borrowed data alive through `prepareSnapshot`.
- `.backdrop_blur` samples earlier draws in its current pass. A `.glass` effect adds tint. Set `.content_blur` on a group push to filter the group on composition. Blurs use a separable 17-tap (9-fetch bilinear) Gaussian kernel with a progressive 5-tap Dual-Kawase downsample pyramid for `sigma > 3.5` px (eliminating large-sigma ghosting). Backdrop capture requires a single-sample target.
- Rounded fills, borders, shadows, images, gradients, and backdrop blurs carry four independent corner radii natively (without consuming clip slots). Six affine clips fit in the fragment uniform block. Perspective clips and complex masks remain unsupported.
- When rendering R8 alpha-mask glyphs onto sRGB linear-blending targets (`linear_blending = true`), `fs_ui_glyph` applies foreground-luminance gamma compensation so light-on-dark text does not bloat and dark-on-light text retains perceptual weight; UNORM targets (`linear_blending = false`) pass raw coverage through unchanged.
- Assign `GpuRenderer.custom_materials` to handle `.material` operations by pipeline ID. The resolver receives the target signature. Return a compatible UI quad pipeline with frame and clip uniforms in slots 0 and 1, optional uniform blocks starting at 2, views and samplers. Keep bindings alive through execution. Returning null falls back to the foil resolver.

### Fonts

`TextEngine.loadFontMemory(bytes, .{ .family = "Inter", .weight = 600 })` accepts embedded fonts. Use `loadFontFileWithOptions` for the same options on disk. The native host discovers fallback fonts unless `.system_fallback = false`. Custom hosts can call `loadSystemFonts(io)`. Linux defaults to system libraries. Build with `-Dsystem-libs=false` for bundled HarfBuzz and COLRv1 emoji support.

`ShapedLabel.update` accepts `alignment`, `max_lines`, `overflow = .ellipsis`, `letter_spacing`, weight, style and `zer0.cozmic.Buffer.RichSpan` values. Span text must concatenate to the label text. Use `TextEngine.resolver()` for all atlas pages. Pages remain allocated until engine teardown to preserve snapshot UVs. Only dirty rows are uploaded.

## Status and verified boundaries

Tested on Linux only: Wayland with `AMD Radeon Graphics (RADV RENOIR)` and X11/Xvfb with Mesa `llvmpipe`.

- **Unit & synthetic runtime suite (`zig build test`, Debug and `ReleaseSafe`):** Includes [src/app_audit_test.zig](src/app_audit_test.zig) (`ScopeSignal` double-free regression + node/edge baseline recovery, deterministic `FailingAllocator` sweeps across `createWith`, dynamic branch rebuilds, handler replacement, and virtual range transitions, virtual reveal/manual-scroll/filter/reorder/empty/recovery/stale-press tests, dual independent runtimes, and 360-byte multibyte UTF-8 query agreement) plus [src/app_structural_test.zig](src/app_structural_test.zig) (`v.read`, lazy memo suppression, `v.peek`, batch coalescing, branch read-set switch, `v.scope` isolation & unmount observer disposal, `TextField` + synthetic IME + shaped hit-to-caret/drag select + reveal + `v.input`, portal overlay + `Escape`/outside-click + scoped duplicate keys).
- **Native interactive windows (`zer0`, `zer0-counter`, `zer0-motion-probe`, `zer0-interact`, `zer0-quick-open`):** Smoke-tested on Wayland/RADV (`--smoke --trace`). Externally driven on X11/Xvfb/`llvmpipe` via `xdotool` + ImageMagick `import`:
  - `python3 scripts/verify_quick_open_x11.py`: drives 5,000 items checking actual selected-row highlight pixels across init (`widget_0` at top), `Tab` + `Down`×20 + `Return` (`widget_20` revealed & highlighted at bottom, detail & `Last opened` updated, zero `results_scope`/root rebuild), `Up`×20 back to top, deep wheel scroll away without snap-back, narrowing filter to `module_1/widget_1` (`widget_10` revealed & highlighted at top), empty state & recovery, Command Palette `Reverse Result Order` preserving highlighted selection, `Escape` dismissal, outside-click release consumption over `Delete`, `780×520→860×580` resize, and idle quiescence.
  - `python3 scripts/verify_counter_x11.py`: disabled Reset noop, `0→1→2`, `Space`/`Enter` (`2→4`), drag-out cancel, `Shift+Tab`+`Space` (`4→3`), `9→10` glyph width reflow, `480x360→640x460` centered resize, reactively enabled Reset back to exact `0` pixels, and idle quiescence (`frames` flat over `0.8s`).
  - `python3 scripts/verify_motion_routing_x11.py`: translated `+` button at `dy=-54` and `dy=+60` hits the visible pose (`actions=1`) and misses the vacated layout pose (`+0`).
  - `python3 scripts/verify_interact_x11.py`: verifies visible sky-blue focus rings across all 14 `Tab` stops (outer `Item 1..8`, `Scroll Drag`, nested `Sub 1..4`, main handle), `Shift+Tab` + `Return` on `Item 5`, intentional wheel scroll away + hidden `Return` reveal-before-activate, click after auto-scroll, handle click without drag, `260→320` drag commit, `320→360` + `Escape` restoring baseline `320`, actual departure outside native client area (`screen 20,20` with window at `100,100`) without synthetic `-10000` jump or stale click, keyboard `ArrowRight` preserving committed position, and idle quiescence.
  - `python3 scripts/verify_examples_x11.py`: all 6 flattened examples (`editor`, `titlebar`, `node-editor`, `liquid-glass`, `animations`, `transitions`).
- **Offscreen Vulkan regression suite (`zig build test-vulkan` on RADV):**
  - **A–C:** Rects, offset clips, fractional scale, rounded rects, borders, shadows, opacity groups, Cozmic/Zafi label shaping, wrap resize, and color-only no-reshape updates.
  - **F:** Settled and active motion poses via `frame_driver.applyMotionToSnapshot` (including unrelated resize, reduced-motion return to `0`, idle wake quiescence, recycled generation isolation, and isolated opacity group animation).
  - **G:** Clipped virtual list rendering; the `warm_allocs=0` measurement covers `syncViewport` only, **not** end-to-end scroll frame allocations.
  - **H:** Two offscreen material fixtures — **not** a public Afterglow control replacement.
  - **I:** Manually constructed 3-card offscreen composition.
  - **J:** Two `WindowHost` instances targeting two offscreen surfaces with manual painting — **not** two native OS windows.
- **Not yet implemented / unverified:** Live OS IME composition engines (IBus/Fcitx/Wayland text-input — IME protocol is tested synthetically in unit tests only), OS presentation-timing feedback (`wp_presentation` / `VK_GOOGLE_display_timing`), OS accessibility IPC (AT-SPI2 / NSAccessibility / UIA; `AccessibilityBridge.platform_status` is `.in_process_only`), Metal/D3D12 backends, macOS/Windows hosting, variable-height retained `virtualListItems` (`FenwickHeights` exists in `ui/virtual_list.zig` but runtime currently uses `fixedVisibleRange`), end-to-end zero-alloc scroll profiling, device-lost recovery, multi-touch/pinch/fling/DnD, and any general gesture subsystem. The 8 ms animation retry interval is provisional.

The [source ledger](SOURCES.md) describes code reuse. Read the [design guide](spec/README.md) and [native backend decision](spec/56-native.md) for the longer-term plan.
