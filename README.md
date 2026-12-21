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
python3 scripts/verify_counter_x11.py
python3 scripts/verify_motion_routing_x11.py
python3 scripts/verify_interact_x11.py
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
- **Authoritative retained runtime:** [src/app.zig](src/app.zig) (`UiRuntime(App)` and `runWindow`) owns the reactive graph, scope tree, `WindowHost`, `MotionEngine`, Cozmic `TextEngine` + shaped label cache, pure-Zig `GpuRenderer`, typed action map (pre-allocated before commit), Zafi layout, focus ring painting, strict prepare-before-acquire swapchain presentation with extent checking, and **displayed-geometry pointer routing**. `candidate_snap` is promoted to `displayed_snap` only after successful `present()` (or offscreen `executePass()`); deferred, discarded, mismatched, or failed frames never replace displayed hit geometry. Because OS display-confirmation timing (`wp_presentation` / `VK_GOOGLE_display_timing`) is not yet wired, successful submission/present is the fallback promotion boundary.
- **Typed authoring:** [src/counter_main.zig](src/counter_main.zig), [src/motion_probe_main.zig](src/motion_probe_main.zig), and [src/interact_main.zig](src/interact_main.zig) consume only `zer0.ui.View(Action)`, `zer0.reactive`, and `zer0.app.runWindow`.

Linux defaults to Cozmic's system library mode. Use `-Dsystem-libs=false` to bundle its native dependencies.

## Drawing and native windows

Use `zer0.desktop.runWindow` for a retained app. The host uses wio, Vulkan, GpuRenderer and TextEngine. An optional `pub fn onNativeEvent(self: *App, window: *zer0.wio.Window, event: zer0.wio.Event) !void` receives each event before built-in handling. Linux windows expose `startMove()`, `startResize(.bottom_right)` and `setVisible(bool)`. Request `.custom_chrome = true` for client decorations. For transparency set `.transparent = true` and use a transparent clear color. X11 requires a 32-bit TrueColor visual and a compositor for visible transparency. Pause presentation while hidden on Wayland.

Swapchains default to sRGB attachments for linear premultiplied paint colors. Initialization fails with `NoUsableSurfaceFormat` if the requested format is unavailable. The fullscreen shader host and examples with pre-encoded colors explicitly select `.linear_blending = false` for UNORM attachments.

### Paint operations

- `.gradient` uses normalized bounds coordinates, up to eight sorted stops for linear or radial fills, or four mesh colors in clockwise order from top left.
- `.path_fill` and `.path_stroke` borrow a `Path2D`. Include the stroke in the supplied bounds. Fills use scanline winding and strokes use round joins and caps with pixel-center coverage. `.particle_batch` takes a slice of colored rectangles with an optional radius. Keep all borrowed data alive through `prepareSnapshot`.
- `.backdrop_blur` samples earlier draws in its current pass. A `.glass` effect adds tint. Set `.content_blur` on a group push to filter the group on composition. The filter uses a fixed 5×5 kernel. Backdrop capture requires a single-sample target.
- Rounded fills, borders, shadows and images carry four radii. Six affine clips fit in the fragment uniform block. Perspective clips and complex masks remain unsupported.
- Assign `GpuRenderer.custom_materials` to handle `.material` operations by pipeline ID. The resolver receives the target signature. Return a compatible UI quad pipeline with frame and clip uniforms in slots 0 and 1, optional uniform blocks starting at 2, views and samplers. Keep bindings alive through execution. Returning null falls back to the foil resolver.

### Fonts

`TextEngine.loadFontMemory(bytes, .{ .family = "Inter", .weight = 600 })` accepts embedded fonts. Use `loadFontFileWithOptions` for the same options on disk. The native host discovers fallback fonts unless `.system_fallback = false`. Custom hosts can call `loadSystemFonts(io)`. Linux defaults to system libraries. Build with `-Dsystem-libs=false` for bundled HarfBuzz and COLRv1 emoji support.

`ShapedLabel.update` accepts `alignment`, `max_lines`, `overflow = .ellipsis`, `letter_spacing`, weight, style and `zer0.cozmic.Buffer.RichSpan` values. Span text must concatenate to the label text. Use `TextEngine.resolver()` for all atlas pages. Pages remain allocated until engine teardown to preserve snapshot UVs. Only dirty rows are uploaded.

## Status and verified boundaries

Tested on Linux only: Wayland with `AMD Radeon Graphics (RADV RENOIR)` and X11/Xvfb with Mesa `llvmpipe`.

- **Native interactive windows (`zer0-counter`, `zer0-motion-probe`, `zer0-interact`):** Smoke-tested on Wayland/RADV (`--smoke --trace`). Externally driven on X11/Xvfb/`llvmpipe` via `xdotool` + ImageMagick `import`:
  - `python3 scripts/verify_counter_x11.py`: disabled Reset noop, `0→1→2`, `Space`/`Enter` (`2→4`), drag-out cancel, `Shift+Tab`+`Space` (`4→3`), `9→10` glyph width reflow, `480x360→640x460` centered resize, reactively enabled Reset back to exact `0` pixels, and idle quiescence (`frames` flat over `0.8s`).
  - `python3 scripts/verify_motion_routing_x11.py`: translated `+` button at `dy=-54` and `dy=+60` hits the visible pose (`actions=1`) and misses the vacated layout pose (`+0`).
  - `python3 scripts/verify_interact_x11.py`: verifies visible sky-blue focus rings across all 14 `Tab` stops (outer `Item 1..8`, `Scroll Drag`, nested `Sub 1..4`, main handle), `Shift+Tab` + `Return` on `Item 5`, intentional wheel scroll away + hidden `Return` reveal-before-activate, click after auto-scroll, handle click without drag, `260→320` drag commit, `320→360` + `Escape` restoring baseline `320`, actual departure outside native client area (`screen 20,20` with window at `100,100`) without synthetic `-10000` jump or stale click, keyboard `ArrowRight` preserving committed position, and idle quiescence.
- **Offscreen Vulkan regression suite (`zig build test-vulkan` on RADV):**
  - **A–C:** Rects, offset clips, fractional scale, rounded rects, borders, shadows, opacity groups, Cozmic/Zafi label shaping, wrap resize, and color-only no-reshape updates.
  - **F:** Settled and active motion poses via `frame_driver.applyMotionToSnapshot` (including unrelated resize, reduced-motion return to `0`, idle wake quiescence, recycled generation isolation, and isolated opacity group animation).
  - **G:** Clipped virtual list rendering; the `warm_allocs=0` measurement covers `syncViewport` only, **not** end-to-end scroll frame allocations.
  - **H:** Two offscreen material fixtures — **not** a public Afterglow control replacement.
  - **I:** Manually constructed 3-card offscreen composition.
  - **J:** Two `WindowHost` instances targeting two offscreen surfaces with manual painting — **not** two native OS windows.
- **Not yet implemented / unverified:** OS presentation-timing feedback (`wp_presentation` / `VK_GOOGLE_display_timing`), OS accessibility IPC (AT-SPI2 / NSAccessibility / UIA; `AccessibilityBridge.platform_status` is `.in_process_only`), Metal/D3D12 backends, macOS/Windows hosting, end-to-end zero-alloc scroll profiling, device-lost recovery, multi-touch/pinch/fling/DnD, and any general gesture subsystem. The 8 ms animation retry interval is provisional. No general performance claims have been validated.

The [source ledger](SOURCES.md) describes code reuse. Read the [design guide](spec/README.md) and [native backend decision](spec/56-native.md) for the longer-term plan.
