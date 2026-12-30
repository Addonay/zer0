# zer0

An experimental native Zig desktop UI library. The first runnable example, **Afterglow**, uses a local Wio fork, direct Vulkan presentation, a retained Zafi layout and procedural artwork. No SDL runtime is involved.

![Afterglow at rest, tilted and resized](docs/afterglow.png)

## Try it on Linux

Use Zig 0.17.1 with a Wayland or X11 session and a Vulkan 1.3 driver. The first build needs access to the pinned Zig packages. All shaders are written in native Zig and compiled directly to SPIR-V by Zig 0.17.1 with no external shader compiler.

```sh
zig build check
zig build test
zig build test-hmr
zig build test-platform
zig build test-vulkan
zig build dev-counter
zig build dev-controls
zig build run-counter -Dhmr=true
zig build run-controls -Dhmr=true
zig build run
zig build run -- --smoke
zig build run-counter
zig build run-counter -- --smoke --trace
zig build run-motion-probe
zig build run-interact
zig build run-quick-open
zig build run-quick-open -- --items 5000 --smoke --trace
zig build run-controls
zig build run-controls -- --smoke --trace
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
- **Virtualized list (`v.virtualList` + `src/app/virtual_host.zig`):** Realizes only visible + overscan rows via `fixedVisibleRange` (`17` live mounts at both 500 and 5,000 items), preserving overlapping row mounts across parent-scope rebuilds. Binding `active_item`, `active_index` and `reveal_seq` with `.bind(cell)` means selection movement flips `HotNode.flag_selected` directly (zero `results_scope` rebuild, zero unchanged-row reshape) and reveals unrealized targets inside the constrained padded viewport.
- **Explicit scroll/reveal policy:** Ordinary wheel scrolling never snaps back to the active item; keyboard navigation (`Up`/`Down`), filtering, insert/delete/reorder, window resize, and `Enter` reveal the active row so visible selected row, detail pane, and opened key always agree.
- **Retained editable `TextField` (`v.textField`):** Preserves `v.input` while adding UTF-8 `.char` input, grapheme-safe deletion/navigation, `Space` as text (never button activation while focused), `Home`/`End`, `Shift` selection, shaped pointer hit-to-caret and drag selection, clipboard hooks (`Ctrl+C/X/V`), undo/redo (`Ctrl+Z/Shift+Z/Y`), horizontal caret reveal, IME preedit isolation (`.preview_reset`, `.preview_char`, `.preview_cursor` with `Enter`/`Escape` composition guards), and live semantic `value_text`.
- **Foreground portal overlay (`v.portalOverlay`):** Launched from inside a clipped `.scroll` strip (`Commands...`), emitted in a frontmost unclipped root pass with dark scrim, `Escape` dismissal without quitting, outside-click release consumption, focus restoration, and duplicate local keys (`.title`, `.action_btn`) scoped to parent/feature (`UiRuntime.resolveMountByPath`; `resolveMountByKey` rejects ambiguity with `error.AmbiguousKey`).

### Controls & Visuals (`zig build run-controls`)

A single-file showcase in [examples/controls.zig](examples/controls.zig) exercising the expanded retained `zer0.ui.View(Action)` API surface:
- **Theme cascade & presets (`v.theme`, `.theme(.surface)` colours, `zer0.dark_theme` / `zer0.light_theme`, `UiRuntime.publishTheme`):** Live dark/light switching via toggle or `Ctrl+T` global shortcut (`onKeyEvent`).
- **Layout & typography completeness:** `flex_grow`, `flex_shrink`, `flex_wrap`, `flex_basis`, `spacer`, `margin`, `align_self`, `aspect_ratio`, `min`/`max` sizing, `position = .absolute` + `inset`, `z_index`, plus parent-constrained word wrapping (`wrap = .word`), `max_lines`, `overflow = .ellipsis`, `text_align`, `weight`, `italic`, `letter_spacing`, and `font_family`.
- **Standard controls kit & interactions:** `v.checkbox` (with tri-state `indeterminate`), `v.toggleSwitch`, `v.radio`, `v.slider` (pointer seek/drag, keyboard stepping, value delivered in the action), `v.progress` (bound to a reactive `Memo(f32)`), roving-focus `v.tabs` / `v.tab`, `v.divider`, `v.badge`, and `v.interactive` with left click, right click (`secondary_activate`), hover enter/leave, and automatic native OS cursor shape syncing (`cursor = .pointer`/`.text`/etc.).
- **Visuals, textures, canvas & 2D/variable scrolling:** Linear/radial/mesh `v.gradient` with asymmetric `CornerRadii`, frosted glass (`backdrop_blur` + `glass_tint`), `content_blur`, `UiRuntime.createRgbaTexture` + `v.image`, retained custom vector `v.canvasWith`, horizontal/2D `v.scrollWith` (with `Shift+wheel` horizontal routing), and `v.virtualList` with `.rows = .{ .heights = … }` backed by `FenwickHeights` for variable-height virtualized rows.

### Hot Module Reload (HMR) & Sculpted Error Overlay

In downstream projects using `zer0` as a dependency, `zig build run` builds and runs a normal static executable by default (`.hmr = false`). Pass `.hmr = true` on the `zer0` dependency to switch `zig build run` into live Hot Module Reload with automatic `Cell`/field state preservation, live SPIR-V shader reload, and the sculpted dual-ear Error Overlay:

```zig
// build.zig
const std = @import("std");
const zer0 = @import("zer0");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const zer0_dep = b.dependency("zer0", .{
        .target = target,
        .optimize = optimize,
        .hmr = true, // false by default
    });

    const app = zer0.addApp(b, zer0_dep, .{
        .name = "my-app",
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    b.installArtifact(app.artifact);
    b.step("run", "Run the app").dependOn(&app.run.step);
}
```

```zig
// src/main.zig
const zer0 = @import("zer0");

const MyApp = struct {
    pub const Action = enum { inc };
    // ... init, view, onAction ...
};

pub const main = zer0.entry(MyApp, .{
    .title = "My App",
    .width = 800,
    .height = 600,
});
```

### Software-driver checks (X11 / Xvfb)

On Linux with Mesa llvmpipe, `Xvfb`, `xdotool`, and ImageMagick `import` installed:

```sh
xvfb-run -a -s "-screen 0 1280x900x24" env XDG_SESSION_TYPE=x11 \
  VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.x86_64.json \
  zig-out/bin/zer0 --smoke

python3 scripts/verify_counter_x11.py
```

Note: All shaders in `zer0` (both the retained UI renderer and the Afterglow control card) are authored in native Zig (`src/renderer/shaders/ui.zig`, `src/renderer/shaders/standalone.zig`) and compiled ahead-of-time directly to SPIR-V by Zig `0.17.1` via `gpu.addZigShaderImport` with zero GLSL and zero external shader compilers.

## Writing an app

```zig
const zer0 = @import("zer0");

const Mixer = struct {
    pub const Action = union(enum) { mute, volume: f32, name: []const u8 };

    muted: zer0.Cell(bool),
    volume: zer0.Cell(f32),

    pub fn init(graph: *zer0.Graph) !Mixer {
        return .{
            .muted = try zer0.Cell(bool).create(graph, false),
            .volume = try zer0.Cell(f32).create(graph, 40),
        };
    }

    pub fn view(self: *Mixer, v: *zer0.View(Action)) !void {
        var root = try v.column(.root, .{ .gap = 8, .padding = .all(16), .background = .theme(.surface) });
        try root.number(.level, self.volume, .{ .color = .theme(.muted) });
        try root.slider(.volume, .{ .value = .bind(self.volume), .max = 100, .step = 1, .change = .to(.volume) });
        try root.toggleSwitch(.mute, .{ .label = "Mute", .checked = .bind(self.muted), .activate = .mute });
        try root.textField(.name, .{ .placeholder = "Track name", .change = .to(.name) });
    }

    pub fn onAction(self: *Mixer, action: Action) !void {
        switch (action) {
            .mute => try self.muted.set(!try self.muted.get()),
            .volume => |value| try self.volume.set(value),
            .name => |text| _ = text, // Borrowed: copy it to keep it.
        }
    }
};

pub const main = zer0.entry(Mixer, .{ .title = "Mixer" });
```

- **State:** `cell.get()` and `cell.set(value)`. To change several cells as one update, use `zer0.Tx.begin(graph)`, `tx.set(cell, value)` and `tx.apply()`.
- **Properties:** `.val(x)` is fixed and `.bind(cell_or_memo)` follows its source without rebuilding the view. Colours also take `.theme(.surface)`. `v.read(cell)` rebuilds the enclosing view or scope instead, for when the structure itself changes.
- **Values from controls:** `.change = .to(.volume)` puts the new value in the action. A variant with the wrong payload type is a compile error.
- **Layout:** every control accepts `width`, `height`, `min_width`, `max_width`, `margin`, `align_self` and `flex_grow`.
- **Splitting up a view:** `v.scope(key, opts, ctx, build)` rebuilds on its own, and `v.child(key, ChildAction, wrap)` embeds a component with its own action type.

### Testing an app

`zer0.testing.Harness(App)` runs the whole app with no window and a clock the test moves. Targets are the keys from `view`; `.{ .outer, .inner }` names a key used in several places.

```zig
test "the mixer mutes" {
    var h = try zer0.testing.Harness(Mixer).init(std.testing.allocator, std.testing.io, .init(400, 300));
    defer h.deinit();
    try h.click(.mute);
    try std.testing.expect(try h.app().muted.get());
    try h.click(.name);
    try h.typeText("Drums");
    try std.testing.expectEqualStrings("Drums", try h.textOf(.name));
    try h.key(.tab, .{ .shift = true });
    try h.expectFocused(.mute);
    try h.advance(500); // timers and tooltips fire, no sleeping
}
```

## Library boundary

The package exports one module, `zer0`, from [src/root.zig](src/root.zig). Its text, layout, image, GPU and windowing dependencies are implementation details and are not re-exported. An app that wants [cozmic](https://github.com/Addonay/cozmic) or another of them directly adds it to its own `build.zig.zon`. `gpu` is also published as a separate module of this package for custom render passes.

Modules in `src/experimental/` are compiled and tested here but not exported, because nothing in the runtime uses them yet.

- **Afterglow control:** [examples/afterglow.zig](examples/afterglow.zig) and [src/surface/surface.zig](src/surface/surface.zig) (`zer0.surface.run`) are the original procedural fullscreen Vulkan example.
- **Authoritative retained runtime:** [src/app.zig](src/app.zig) is a thin public re-export facade over modular subsystems in `src/app/`:
  - [src/app/structural.zig](src/app/structural.zig): `StructuralScheduler` linking `StagedTree.reads` and `v.scope` boundaries into `reactive.Graph` (with explicit `ScopeSignal` ownership transfer and `rollbackAppended`).
  - [src/app/virtual_host.zig](src/app/virtual_host.zig): `VirtualHost` owning virtual range realization, constrained pre-layout viewport/padding calculation, reveal by stable key/index, and narrow `flag_selected` updates.
  - [src/app/editing.zig](src/app/editing.zig): `FieldRegistry` managing retained `TextField` state, shaped caret/hit mapping, IME preedit, clipboard hooks, and undo/redo.
  - [src/app/input.zig](src/app/input.zig): `DragState` and `ScrollController` (with `virtual_totals` and portal exclusion).
  - [src/app/scene_prep.zig](src/app/scene_prep.zig): OOM-safe `LabelCache` and `emitTree` (selection/caret/preedit rendering, virtual row offsets, deferred unclipped portals).
  - [src/app/runtime.zig](src/app/runtime.zig): `UiRuntime(App)` (`create`/`createWith`) with pre-reserved transactional action swaps, `actions_moved` ownership disarm, `recycle_snap` exclusive double-buffer snapshot reuse, `OverlayStack` sync, `MotionEngine`, `GpuRenderer`, and strict `candidate_snap` → `displayed_snap` promotion (successful `present()` / `executePass()` fallback boundary until OS display-confirmation timing is wired).
  - [src/app/platform.zig](src/app/platform.zig): `runWindow` / `runWindowWith` hosting native Linux Wayland/X11 `wio` windows, IME text input toggling, clipboard callbacks, key repeat, and swapchain presentation.
- **Hot-path & safety optimizations:** Fixed the `ScopeSignal` double-free in `ensureScope`, armed/disarmed `next_actions`/`next_owners` ownership in `rebuildAndCommit`, pre-reserved action swaps before `commitSubtreeInto`, added `rollbackAppended` + transactional `FenwickHeights`/canvas/virtual-list backup restoration on partial registration failure, added full `errdefer` coverage in `createWith`, preserved externally managed `.virtual_list` children across parent-scope rebuilds in `reconciler.zig`, clamped stale `scroll.offsets` in `syncVirtualLists`, added `SceneSnapshot.reset` exclusive buffer recycling, pooled `pass_builds` and `group_stack` in `GpuRenderer`, stack-buffered `TransformTree.ensureWorld`, reusable `diffSnapshotsReusable` / clean-skip `AccessibilityBridge.publishBorrowed`, O(1) `TextEngine.glyph_lookup` hash cache + `ShapedLabel.emitToSnapshotCached` glyph quad caching + 64-entry content-aware `LabelCache` LRU pool, `.scroll` offscreen leaf viewport culling, `GpuRenderer.prepareSnapshot` consecutive-op state memoization + `DrawPacket.clip_id` fast-path, `MountTree`/`Reconciler` scratch & property-list pooling, and `UiRuntime.frame_arena` zero-steady-alloc per-frame stop storage.
- **Integrated windowing & platform (`src/platform/wio/`, `zer0.platform`):** The local Wio fork lives directly inside [src/platform/wio](src/platform/wio) (built as the `wio` module by `build.zig`), with Wayland and X11 monitor enumeration (`wl_output` v4, XRandR + `_NET_WORKAREA`), XDG Desktop Portal theme/power/locale queries, multi-MIME clipboard + Primary Selection (`wl_data_device`, `zwp_primary_selection_v1`, X11 `INCR` + `XFixes`), 5-button mouse, multi-click, high-resolution scroll, Wayland tablet/pen (`zwp_tablet_v2`), touch, drag-and-drop, IME caret areas (`zwp_text_input_v3`, XIM), window constraints/controls, borrowed native surfaces, deadline-based timed waits, and transparent/custom-chrome extensions.
- **Typed authoring:** [examples/counter.zig](examples/counter.zig), [src/probes/motion.zig](src/probes/motion.zig), [examples/interact.zig](examples/interact.zig), [examples/quick-open.zig](examples/quick-open.zig), and [examples/controls.zig](examples/controls.zig) consume only public `zer0.ui.View(Action)`, `zer0.reactive`, and `zer0.app.runWindow` / `runWindowWith`.

## Full-path list benchmarks (`ReleaseFast`, CPU preparation only)

Measured with `zig build bench -Doptimize=ReleaseFast` ([src/probes/list_perf_bench.zig](src/probes/list_perf_bench.zig)) on the dummy GPU backend with a counting backing allocator (`zer0.metrics.Counting`) after a 4-frame warmup (CPU preparation timing only, not GPU latency). Both modes start with default buffer capacity and grow as needed.

| Workload | Items | Metric | Baseline (`.scroll`) | Virtual (`VirtualHost` + `v.scope`) |
| --- | ---: | --- | ---: | ---: |
| Init | 500 | time / mounts / shapes / allocs / live | `23,257 µs` / `504` / `501` / `15,305` / `8.40 MB` | `2,935 µs` / `17` / `12` / `4,900` / `2.43 MB` |
| Same-range scroll (40 × ±10px) | 500 | p50 / p95 / allocs / bytes | `57 µs` / `70 µs` / `0` / `0 B` | `55 µs` / `68 µs` / `0` / `0 B` |
| Range-crossing scroll (40 × ±80px) | 500 | p50 / p95 / vrows / allocs / bytes | `63 µs` / `192 µs` / `0` / `79` / `160 KB` | `124 µs` / `222 µs` / `550` / `1,626` / `977 KB` |
| Warm hover (40 steps) | 500 | p50 / p95 / allocs / bytes | `56 µs` / `66 µs` / `0` / `0 B` | `56 µs` / `76 µs` / `0` / `0 B` |
| Selection nav (20 `Down`) | 500 | p50 / p95 / scopes / layouts / shapes / allocs | n/a | `96 µs` / `118 µs` / `0` / `12` / `0` / `363` |
| Filter (`all→10→all`) | 500 | total / builders / shapes / allocs / peak | `5,588 µs` / `2 root` / `427` / `7,833` / `8.83 MB` | `230 µs` / `0 root, 2 scoped` / `0` / `56` / `3.06 MB` |
| Init | 5,000 | time / mounts / shapes / allocs / live | `120,559 µs` / `5,004` / `5,001` / `111,176` / `68.66 MB` | `2,716 µs` / `17` / `12` / `4,900` / `2.43 MB` |
| Same-range scroll (40 × ±10px) | 5,000 | p50 / p95 / allocs / bytes | `112 µs` / `144 µs` / `0` / `0 B` | `56 µs` / `65 µs` / `0` / `0 B` |
| Range-crossing scroll (40 × ±80px) | 5,000 | p50 / p95 / vrows / allocs / bytes | `115 µs` / `256 µs` / `0` / `79` / `160 KB` | `123 µs` / `238 µs` / `550` / `1,626` / `977 KB` |
| Warm hover (40 steps) | 5,000 | p50 / p95 / allocs / bytes | `113 µs` / `141 µs` / `0` / `0 B` | `56 µs` / `76 µs` / `0` / `0 B` |
| Selection nav (20 `Down`) | 5,000 | p50 / p95 / scopes / layouts / shapes / allocs | n/a | `96 µs` / `116 µs` / `0` / `12` / `0` / `363` |
| Filter (`all→10→all`) | 5,000 | total / builders / shapes / allocs / peak | `71,446 µs` / `2 root` / `4,927` / `88,842` / `70.46 MB` | `308 µs` / `0 root, 2 scoped` / `0` / `56` / `3.06 MB` |

**Optimization summary & remaining work:**
- **Warm frames (`same_scroll`, `hover`):** `0` allocations / `0 B` across 40 steps (`snaps=40`), dropping virtual p50 from `186 µs` → `56 µs` (`3.3×` faster) via `TextEngine` O(1) glyph lookup, cached `ShapedLabel` glyph quads, `GpuRenderer` consecutive-op state & `clip_id` fast-paths, and clean-frame skips for `LabelCache` / `AccessibilityBridge` / `MotionEngine`.
- **Non-virtual `.scroll` culling:** Viewport leaf culling during `emitTree` cuts 5,000-item baseline scroll/hover p50 from `71.2 ms` → `112 µs` (`>600×` faster) and init live RAM from `110.4 MB` → `68.7 MB` (only visible rows populate glyph quads; `x_scroll` allocates `79` quad buffers once when scrolling into newly revealed rows).
- **Range-crossing virtual scroll, selection nav & filter:** Content-aware 64-entry `LabelCache` LRU pooling plus `MountTree`/`Reconciler` scratch & property-list reuse cut virtual `x_scroll` from `275 µs` (`86` shapes, `2,746` allocs / `1.55 MB`) → `123 µs` (`44` shapes, `1,626` allocs / `977 KB`), `sel_nav_20` from `254 µs` (`12` shapes) → `96 µs` (`0` shapes), and 5,000-item `filter` from `639 µs` (`10` shapes, `274` allocs) → `308 µs` (`0` shapes, `56` allocs / `15.7 KB`) while remaining invariant across 500 vs 5,000 items.

## Drawing and native windows

Use `zer0.run` or `zer0.runWith` for a retained app. The host uses wio, Vulkan, GpuRenderer and TextEngine. An optional `pub fn onNativeEvent(self: *App, window: *zer0.platform.Window, event: zer0.platform.Event) !void` receives each event before built-in handling. Linux windows expose `startMove()`, `startResize(.bottom_right)` and `setVisible(bool)`. Request `.custom_chrome = true` for client decorations. For transparency set `.transparent = true` and use a transparent clear color. X11 requires a 32-bit TrueColor visual and a compositor for visible transparency. Pause presentation while hidden on Wayland.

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

`ShapedLabel.update` accepts `alignment`, `max_lines`, `overflow = .ellipsis`, `letter_spacing`, weight, style and `RichSpan` values (`zer0.renderer.text_system.RichSpan`). Span text must concatenate to the label text. Use `TextEngine.resolver()` for all atlas pages. Pages remain allocated until engine teardown to preserve snapshot UVs. Only dirty rows are uploaded.

## Status and verified boundaries

Tested on Linux only: Wayland with `AMD Radeon Graphics (RADV RENOIR)` and X11/Xvfb with Mesa `llvmpipe`.

- **Unit & synthetic runtime suite (`zig build test`, Debug and `ReleaseSafe`, 407 tests):** Includes [src/tests/api_breadth.zig](src/tests/api_breadth.zig) (layout props, spacer, absolute insets, `aspect_ratio`, wrapped typography, standard controls kit, right-click/hover/global shortcuts/cursor, dark/light theme cascade, multi-gradient stop safety, glass/`content_blur`/`z_index`, RGBA textures, custom canvas, 2D scroll, `FenwickHeights` variable-height virtual lists, and `FailingAllocator` OOM rollback), [src/tests/audit.zig](src/tests/audit.zig) (`ScopeSignal` double-free regression + node/edge baseline recovery, deterministic `FailingAllocator` sweeps across `createWith`, dynamic branch rebuilds, handler replacement, and virtual range transitions, virtual reveal/manual-scroll/filter/reorder/empty/recovery/stale-press tests, dual independent runtimes, and 360-byte multibyte UTF-8 query agreement), and [src/tests/structural.zig](src/tests/structural.zig) (`v.read`, lazy memo suppression, `v.peek`, batch coalescing, branch read-set switch, `v.scope` isolation & unmount observer disposal, `TextField` + synthetic IME + shaped hit-to-caret/drag select + reveal + `v.input`, portal overlay + `Escape`/outside-click + scoped duplicate keys).
- **Native interactive windows (`zer0`, `zer0-counter`, `zer0-motion-probe`, `zer0-interact`, `zer0-quick-open`, `zer0-controls`):** Smoke-tested on Wayland/RADV (`--smoke --trace`). Externally driven on X11/Xvfb/`llvmpipe` via `xdotool` + ImageMagick `import`:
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
  - **K:** Dark/light theme cascade, `createRgbaTexture` + `v.image`, `v.canvasWith`, gradients, and standard controls rendered on real RADV hardware with pixel readback verification.
- **Not yet implemented / unverified:** Live OS IME composition engines (IBus/Fcitx/Wayland text-input — IME protocol is tested synthetically in unit tests only), OS presentation-timing feedback (`wp_presentation` / `VK_GOOGLE_display_timing`), OS accessibility IPC (AT-SPI2 / NSAccessibility / UIA; `AccessibilityBridge.platform_status` is `.in_process_only`), Metal/D3D12 backends, macOS/Windows hosting, end-to-end zero-alloc range-crossing scroll profiling, device-lost recovery, multi-touch/pinch/fling/DnD, and any general gesture subsystem. The 8 ms animation retry interval is provisional.

The [source ledger](SOURCES.md) describes code reuse. Read the [design guide](spec/README.md) and [native backend decision](spec/56-native.md) for the longer-term plan.
