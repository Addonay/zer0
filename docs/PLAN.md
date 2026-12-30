# zer0: what landed on `os-subsystem`, and the plan for the rest

Written 2026-12-30 at the end of the `os-subsystem` work. The branch was cut
from `main` at `4adc32d`. This file is the hand-off: section 1 says what is
there today and how to check it, section 2 lists every known bug and limit,
and sections 3 to 10 are the milestones still open, in the order I suggest.
Each milestone names the files to touch and the test that says it is done.

---

## 1. State today

### 1.1 What the branch did

- **wio is gone.** `src/platform/` (about 16.7k lines of wio and its
  translate-c headers) is deleted, along with the `win32`, `wio_unix_headers`,
  `rc` and `translate_c` dependencies in `build.zig.zon` and the `test-wio`
  step. Nothing in the tree includes a C header any more; every system
  library is opened with `dlopen`.
- **`zer0.os` replaces it** (`src/os/`, about 14k lines). It is a pull-style
  windowing subsystem with three backends chosen at run time: Wayland, X11
  and headless. `ZER0_BACKEND=wayland|x11|headless` overrides the choice.
- Everything that used wio now uses `os`: `src/app/platform.zig` (the app
  host), `src/surface/surface.zig`, `src/hmr/host.zig` and `guest.zig`, the
  probes, every example and `src/tests/platform_input.zig`.
- **One key enum.** `src/core/keys.zig` holds `Key` and `Modifiers`;
  `ui.input_router.KeyCode` is now an alias of `core.keys.Key`, so input no
  longer gets translated between two enums.
- **Frame pacing in the host.** The old fixed 8 ms sleep is gone. Wayland
  uses a mailbox swapchain and the compositor's frame callback
  (`window.requestFrame()` then the `.frame` event); X11 uses FIFO. When
  nothing is dirty the loop blocks in `poll` with no timeout.

### 1.2 Layout of `src/os/`

| File | What it is |
|---|---|
| `root.zig` | `Platform` and `Window`, the public API. `pump`/`next`, windows, displays, clipboard, theme, power, locales, fd watching, waking from another thread, accessibility. |
| `types.zig` | Every public type: ids, logical and pixel sizes, `Event` and its payloads, `Cursor`, `TextInputState`, `PenEvent`, `Display`, `Theme`, `WindowOptions`, `ClickTracker`, the `Access*` types. |
| `queue.zig` | The event queue. Coalesces motion, resize, relative motion, frame and modifier events; owns a payload arena. |
| `BACKENDS.md` | The contract a backend must meet. Read it before writing the Windows or macOS backend. |
| `linux/sys.zig` | `nowNs`, `poll`, pipes, `eventfd` waker, `dlopen` wrapper, env. |
| `linux/keymap.zig` | evdev and keysym to `Key`, keysym to codepoint. |
| `linux/system.zig` | Theme, accent, contrast and reduce-motion from the XDG portal; power from sysfs; locales. |
| `linux/wayland.zig`, `wl_proto.zig` | The Wayland backend. Protocol tables are generated at compile time; requests go through `wl_proxy_marshal_array_flags`, events through `wl_proxy_add_dispatcher`. |
| `linux/wl_cursor.zig` | Cursor themes and `cursor-shape-v1`. |
| `linux/wl_frame.zig`, `wl_frame_font.zig` | The fallback window frame drawn by zer0 itself (subsurfaces, `wl_shm`, a small SIMD rasterizer and a built-in vector font) for compositors without `xdg-decoration`. See `docs/csd-frame.png`. |
| `linux/x11.zig`, `x11_abi.zig`, `x11_clip.zig`, `x11_display.zig` | The X11 backend on Xlib through `dlopen`: XI2 input, XIM, INCR clipboard, XDND v5, RandR 1.5, live `Xft.dpi`. `x11_abi.zig` has hand-written struct layouts with size and offset tests. |
| `linux/dbus.zig` | A native D-Bus client: wire codec, SASL EXTERNAL, method calls, signals, and a small server API. |
| `linux/atspi.zig`, `atspi_proto.zig` | The AT-SPI2 bridge, built on the D-Bus client. |

### 1.3 Numbers at the hand-off commit

All of these ran green on the merged branch before the push:

| Check | Result |
|---|---|
| `zig build test-lib` | 479 passed, 0 failed (409 when the branch started) |
| `zig build check`, `zig build examples` | clean |
| `scripts/verify_os_x11.sh` | 46 PASS |
| `scripts/verify_os_wayland.sh` | 31 PASS |
| `scripts/verify_os_dbus.sh` | 36 PASS |
| `scripts/verify_os_csd.sh` | 45 PASS |
| `scripts/verify_os_a11y.sh` | 62 PASS |
| `scripts/verify_counter_x11.py` | 10 PASS |
| `scripts/verify_motion_routing_x11.py` | 1 PASS |
| `scripts/verify_interact_x11.py` | 10 PASS (one run failed once and passed on rerun) |
| `scripts/verify_quick_open_x11.py` | 10 PASS |
| `scripts/verify_examples_x11.py` | 6 PASS |
| `zig build test-hmr` | 4 checks PASS, 0 leaks |
| `zig build test-platform` (X11) | PASS |
| every example with `--smoke` | presents 3 frames on X11; nine also checked on headless sway |

### 1.4 How to set up a machine to run all of that

The sandbox I used blocked ziglang.org and codeberg.org, so:

- **Zig 0.17.1** came from the PyPI wheel: `pip download ziglang==0.17.1`,
  unzip it, and put `ziglang/zig` on `PATH`.
- **Dependencies** were cloned with git and added with `zig fetch <dir>`
  because `zig fetch <url>` failed through the proxy. Tarball dependencies
  sometimes kept their top-level folder; rename the folder in the package
  cache to the hash `build.zig.zon` expects and move its contents up.
- **Linux packages** for the test beds: `xvfb xdotool xclip openbox sway
  weston wtype wl-clipboard dbus at-spi2-core mesa-vulkan-drivers` (for
  lavapipe), plus a C compiler for the two small C test clients.
- **Vulkan without a GPU:** `VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json`
  (some distros name it `lvp_icd.x86_64.json`; the scripts look for both).
- **Headless sway:** `WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1
  WLR_RENDERER=pixman sway`. It has a seat, the clipboard, `text-input-v3`,
  fractional scale, `cursor-shape` and `xdg-decoration`, which makes it the
  best Wayland test bed. Unset `SWAYSOCK` before running
  `verify_os_wayland.sh` (see 2.1).
- **Weston headless** has no seat and no `xdg-decoration`; it is what
  `verify_os_csd.sh` uses to force the fallback frame.

Zig 0.17 notes that bit me, so you don't trip on them: there is no
`std.fs.cwd()`; `bufPrintZ` is now `bufPrintSentinel`; `**` on arrays is gone
(use `@splat`); `ArrayList` is unmanaged; `RTLD` has no `.LOCAL`; and
`@reduce(.Max, …)` gives wrong answers in Debug builds, so avoid it or test
in ReleaseSafe.

### 1.5 Reference clones and their licences

I studied these while writing `os`. Ideas were borrowed; no code was copied.

| Library | Licence | What it was useful for |
|---|---|---|
| rune (anomalyco/rune) | MIT | win32 and objc bindings worth reading for M6 |
| gooey (duanebester/gooey) | MIT | Zig UI, macOS Metal path, its benchmark harness |
| zgx (zeronsh/zgx) | MIT | Zig GPU layer, batching ideas |
| gpui (zed-industries/gpui) | Apache-2.0 | scene batching, platform traits, the a11y plan |
| SDL3 | zlib | event queue design, backend split, Windows and macOS details |

---

## 2. Known bugs and limits

None of these are fixed. Each is small enough to pick up on its own.

### 2.1 Bugs

1. **Any key quits on Wayland when typed through a virtual keyboard.**
   `escape_quits` in `src/app/platform.zig` checks `k.physical == .escape`.
   `wtype` sends every key on the same physical code, so tests that type text
   can quit the app. Fix: check `k.logical == .escape` (fall back to physical
   only when logical is `.unknown`). Test: type "abc" with wtype into the
   counter example and assert it keeps running.
2. **`verify_os_wayland.sh` breaks when `SWAYSOCK` is already set**, because
   `swaymsg` then talks to the wrong compositor. Fix: `unset SWAYSOCK` at the
   top of the script and export the one for the sway it starts.
3. **Two resize events at scale 1.5 on sway.** The first configure comes
   before the fractional scale, so the window is laid out twice. Fix: hold
   the first `resized` until `wp_fractional_scale_v1.preferred_scale` or the
   first `wl_surface.preferred_buffer_scale` has arrived, with a short cap.
4. **The first frame's scale on Wayland is a guess** (the output's integer
   scale). Same fix as 3.

### 2.2 Gaps in what `os` supports

- Wayland: `Window.setVisible(false)` is unsupported (xdg-shell has no hide;
  the usual answer is to destroy and recreate the role). `text-input-v3`
  `delete_surrounding_text` is received but dropped; it needs a new
  `Event.data.delete_surrounding` and handling in `runtime`.
- X11: smooth scroll, touch and pen through XI2 are written but were never
  checked against real devices. On-the-spot XIM is unverified. No real window
  manager was tested beyond openbox.
- Fallback frame: never tried on mutter; the shadow margins outside the window
  geometry are only unit-tested. `os/linux/wl_frame.zig` imports
  `ui/window_icons`, which is a layering wart (the os layer should not reach
  into ui). Move the icon paths into `os` or pass them in.
- D-Bus: no fd passing (`SCM_RIGHTS`), so portals that hand back fds (file
  chooser with `--fd`, screencast) won't work yet. TCP transports are skipped.
- Accent colour, high contrast and reduce-motion are read only through
  `plat.system`; there is no public getter on `Platform` and no event when
  they change.
- Multi-window: `os` supports many windows, but `app.runWindow` drives one.
  The accessibility bridge publishes one window and does not republish the
  title when it changes.

### 2.3 Repo hygiene

- `zig build test-vulkan` fails with `error: FileNotFound` after
  `B_move_updates_old_and_new`. It fails the same way on `main` at `4adc32d`,
  so it is an environment problem, not this branch.
- Many files outside this branch's changes fail `zig fmt --check`. I only
  formatted files I touched. A one-off `zig fmt src examples build.zig`
  commit on its own would clear it.

---

## 3. M1: Release 0.7.0 (needs you)

This is yours because it publishes and merges to `main`.

1. Open the PR `os-subsystem` → `main`:
   https://github.com/Addonay/zer0/pull/new/os-subsystem. Suggested title
   "Replace wio with zer0.os". A description is in 3.1.
2. Fix 2.1 item 1 (the escape check) before merging; it is a one-liner and
   tests that type text depend on it.
3. Bump `.version` in `build.zig.zon` from `0.6.0` to `0.7.0`.
4. Add `CHANGELOG.md` with the 0.7.0 entry (draft in 3.2).
5. Tag `v0.7.0` on the merge commit and make the GitHub release from the
   changelog entry.

**Done when:** the PR is merged, `v0.7.0` is tagged, and CI (M7) is green on
the tag.

### 3.1 PR description draft

> Before: windows, input, clipboard and displays came from wio, which pulled
> in translate-c, C headers and about 16.7k lines of vendored code.
>
> After: zer0 has its own windowing layer, `zer0.os`, with Wayland, X11 and
> headless backends loaded at run time with `dlopen`. It adds a native D-Bus
> client, portal theme settings, an AT-SPI2 accessibility bridge, a fallback
> window frame for compositors without server-side decorations, and frame
> pacing from the compositor.
>
> How: `src/os/` is new; every caller of wio was moved to it; wio and its
> dependencies are deleted. 479 library tests pass, plus the X11, Wayland,
> D-Bus, frame and accessibility scripts listed in `docs/PLAN.md`.

### 3.2 Changelog draft

```
## 0.7.0

### Added
- zer0.os: native windowing with Wayland, X11 and headless backends
  (ZER0_BACKEND overrides the choice).
- Wayland: xdg-decoration with a zer0-drawn fallback frame, fractional
  scale, cursor-shape, text-input-v3, frame-callback pacing.
- X11: XI2 input, XIM, INCR clipboard, XDND v5 drag and drop, RandR 1.5
  displays, live Xft.dpi.
- Native D-Bus client; theme, accent, contrast and reduce-motion from the
  XDG desktop portal.
- AT-SPI2 accessibility bridge.
- core.keys.Key shared by the os layer and the input router.

### Changed
- The app host paces frames from the compositor instead of sleeping 8 ms.

### Removed
- wio and its dependencies (win32, wio_unix_headers, rc, translate_c).
- The root `platform` facade; use `zer0.os`.
```

---

## 4. M2: Speed fixes

Don's December 26 session found three problems: frames that are prepared and
then thrown away, no draw batching, and full relayouts. Here is where each
one lives and what to do. **Profile before and after each change** (see
4.4), and land them one at a time.

### 4.1 Thrown-away frames

Where: `src/app/platform.zig`, the block that starts at
`const active = runtime.needs_paint or …` (around line 450).

- The loop prepares a frame **before** it acquires a swapchain image. When
  the acquired extent differs from the one prepared for (any live resize),
  `runtime.discardCandidate()` throws the whole prepared frame away and
  prepares a second one. Fix: during a resize, read the extent the swapchain
  will give (`surface.currentExtent()` or the last configure) before
  preparing, and only fall back to discard-and-redo when it still differs.
  Count it: `runtime.stats.extent_mismatches` should stay near 0 while
  dragging a window edge.
- `active` is true whenever `runtime.motions.needsFrame()` is true, even if
  the motion moved nothing visible this frame (finished springs that have not
  been reaped, off-screen nodes). Fix: have `motions` report whether any
  value changed by more than half a device pixel, and reap finished motions
  in the same pass.
- `options.frame_limit != null` forces a frame every loop. That is fine for
  `--smoke` but make sure nothing else sets it.
- `runtime.needs_paint` is set by several paths that only changed hover or
  cursor state. Audit the setters in `src/app/runtime.zig` and make each one
  mark the smallest dirty mask (the `ui.invalidation` masks already exist).

**Done when:** an idle app presents 0 frames per second (it does today, keep
it), a hover over a button presents exactly the frames its transition needs,
and `extent_mismatches` is 0 during an interactive resize on sway and X11.

### 4.2 Draw batching

Where: `src/renderer/gpu_renderer.zig` (`prepareSnapshot` at about line 959,
`executePass` further down) and `src/scene/batcher.zig`.

Today `executePass` walks `prepared.passes` and issues a draw per op, with a
comment that each draw takes up to two descriptor sets. `stats.batches_emitted`
counts packets, and the test "batches quads, isolates opacity groups" shows
some merging exists. `src/scene/batcher.zig` only merges **adjacent** ops
with the same `(pipeline, target, texture, blend, clip)` key, in strict
painter order, so a label on a button (quad, glyphs, quad, glyphs…) breaks the
batch at every op.

Plan, following gpui's scene and zgx's renderer:

1. Reorder primitives inside each layer by (pipeline, texture or atlas
   page, clip), moving an op past another only when their bounds do not
   overlap. gpui batches by kind within a z-range and splits only on
   overlap; the batcher already has the bounds it needs for that test.
2. Put all quads, all glyphs and all image draws of a batch into one
   instance buffer each and issue one instanced draw per batch.
3. Bind the glyph atlas and image atlas once per pass; use a texture array
   or bindless indexing so a new atlas page does not split the batch.
4. Move clip rects into the instance data (a clip index into a storage
   buffer) instead of changing the scissor per draw.
5. Keep opacity groups as the only forced split.

6. Use damage for presentation. `src/scene/damage.zig` already computes a
   recompute rect and a present rect; pass the present rect to
   `VK_KHR_incremental_present` and to `wl_surface.damage_buffer`, and keep
   the previous image (`preserved` swapchain or a copy) so a blinking caret
   repaints a few hundred pixels instead of the whole window.

**Done when:** the editor example at 1080p draws under 20 batches per frame
(log `batches_emitted` per frame with `--trace`), a caret blink presents
only its damage rect, and pixels match the current output in the existing
renderer tests (`src/scene/cpu_oracle.zig` is the reference).

### 4.3 Full relayouts

Where: `src/ui/zafi_bridge.zig` `computeLayout` (about line 426) and its
caller in `runtime.prepareFrame`.

`computeLayout` already skips when nothing changed, but when anything at all
changed it re-runs `compute_layout` from the root and then walks **every**
live node in `tree.hot` to copy rects back.

1. Track which nodes' layout inputs changed (style, text measure, child list)
   during `sync`, and mark only those and their ancestors dirty in the zafi
   tree. Check whether zafi (taffy-style) supports partial recompute with a
   cache per node; taffy does, through its layout cache, so expose that.
2. Paint-only changes (colour, opacity, transform, hover) must not reach
   `computeLayout` at all. The invalidation masks in `ui/invalidation.zig`
   can tell them apart; make `sync` return `changed = false` for them.
3. Copy rects back only for nodes whose layout changed (zafi can report
   that), not for all of `tree.hot`.
4. Text measurement: cache shaped runs by (string hash, font, size, width
   constraint) so a relayout does not reshape unchanged text.

**Done when:** typing a character in the editor example re-lays out only the
edited line's ancestors (add a counter of nodes laid out to `stats`), and a
hover never increments `layout_runs`.

### 4.4 How to measure

Add a `--profile` flag to the host that prints, per frame, the time spent in
event handling, rebuild, layout, scene prep, upload and submit, plus
`layout_runs`, nodes laid out, batches and bytes uploaded. Use it on
`examples/editor.zig`, `node-editor.zig` and `liquid-glass.zig` at 1080p.
This is a profiling tool, not the benchmark suite (M8), so it is fine to do
now.

---

## 5. M3: SIMD

Don asked for SIMD where it pays. Profile first (4.4) and only vectorise what
shows up. `@Vector` is used today in `images/swizzle.zig`, the shader helpers
and `os/linux/wl_frame.zig`.

Candidates, roughly in the order I expect them to matter:

1. **Glyph rasterisation and atlas upload.** Coverage accumulation and the
   8-bit to sRGB/premultiplied conversion when copying into the atlas are
   classic SIMD loops. `src/renderer/text_system.zig` and
   `src/renderer/atlas.zig`.
2. **Colour conversion.** sRGB ↔ linear and premultiply for images and
   gradients; extend `src/images/swizzle.zig` and
   `src/scene/color_space.zig`.
3. **Transforms and clips.** Applying a 2×3 transform and clip to many rects
   in `src/scene/transform_tree.zig` and `clip_tree.zig`: process 4 or 8
   rects at a time in
   structure-of-arrays form.
4. **Hit testing.** Point-in-rect over many nodes in
   `src/scene/picking.zig`: SoA rects and a vector compare, then pick the
   topmost hit.
5. **Layout.** Mostly branchy; only flex distribution over many children is
   worth trying.

Rules: write a scalar version first and keep it as the test oracle; pick
vector width with `std.simd.suggestVectorLength`; avoid `@reduce(.Max)` in
Debug (1.4); add a unit test that compares SIMD and scalar output on random
input for each kernel.

**Done when:** each kernel has an oracle test and shows a measured gain in
the `--profile` numbers; anything without a gain is reverted.

---

## 6. M4: Finish accessibility

What exists: an AT-SPI2 bridge (`os/linux/atspi.zig`) that publishes the
widget tree from `runtime.accessNodes`, with roles, names, values, states,
actions (press, focus, increment and decrement), Component (extents,
contains, grab focus) and Text for inputs. `verify_os_a11y.sh` checks it with
a C client and the accessibility probe.

Still to do:

1. **Coordinates.** X11 reports logical points and Wayland reports
   window-relative points. AT-SPI expects screen pixels where the platform
   can know them. On X11 use `XTranslateCoordinates` and the scale; on
   Wayland, screen coordinates are not available, so report window-relative
   with `ATSPI_COORD_TYPE_WINDOW` and say so in the docs.
2. **More interfaces:** EditableText (insert, delete, cut, paste for inputs),
   Selection (lists, tabs, menus), Table and TableCell (data grids),
   Collection (Orca uses it for fast navigation; without it Orca falls back
   to walking the tree).
3. **Semantic model** in `ui`: expanded and collapsed, `pos_in_set` and
   `set_size`, descriptions, `labelled-by` and `described-by` relations,
   headings with levels, and live regions (polite and assertive
   announcements through `Object:announcement` or a live-region attribute).
4. **Windows:** publish every window, update the title on `setTitle`, and
   emit `window:activate` and `deactivate`.
5. **Orca check.** Run Orca against the counter and editor examples on a real
   desktop, not just the C client, and fix what it trips on.
6. **Windows and macOS** (with M6): UI Automation and NSAccessibility. The
   `Access*` types in `os/types.zig` were written so a backend only has to
   map them; gpui's `accesskit` plan is a good reference for the mapping.

**Done when:** `verify_os_a11y.sh` covers the new interfaces, and Orca reads
and operates every widget in the editor example.

---

## 7. M5: API polish

Each item is small and independent.

- `Platform.accentColor()`, `Platform.highContrast()`,
  `Platform.reduceMotion()`, and an `.appearance_changed` event fired from the
  portal's `SettingChanged` signal (it already arrives in
  `linux/system.zig`).
- Multi-window `app.runWindows` (or let `runWindow` accept a list), routing
  each `Event.window` to its own runtime.
- Drag source (`Window.startDrag(items)`): XDND source on X11 and
  `wl_data_source` with `start_drag` on Wayland. Receiving drops works today.
- Lazy clipboard provider: let `setClipboard` take a callback so large or
  many-format payloads are produced only when another app pastes.
- Portals over D-Bus: file open and save dialogs, notifications, idle and
  sleep inhibit, open URI. File dialogs need fd passing (2.2).
- Window icon (`_NET_WM_ICON` on X11, `xdg-toplevel-icon-v1` on Wayland) and
  custom cursors from pixels.
- `delete_surrounding_text` and `setVisible` on Wayland (2.2).
- The escape check (2.1 item 1) and the `wl_frame` → `ui` import (2.2).

**Done when:** each item has a probe flag and a line in the matching
`verify_os_*.sh`.

---

## 8. M6: Windows and macOS

zer0 can only render on Linux today. This was already true with wio: the gpu
package's `NativeSurface` has only `wayland` and `x11`, so wio's Windows and
macOS code could open a window but never draw into it. Two parts are needed
per platform.

### 8.1 The gpu side

- Windows: add `win32: { hinstance, hwnd }` to the gpu package's
  `NativeSurface` and create the surface with `VK_KHR_win32_surface`
  (`vkCreateWin32SurfaceKHR`).
- macOS: either Vulkan through MoltenVK with `VK_EXT_metal_surface` (a
  `CAMetalLayer` on the window's view), or a Metal backend in the gpu
  package. MoltenVK is the shorter road; `docs/gpu-parity.md` and
  `docs/gpu-gemini.md` already discuss the backend options.
- Load `vulkan-1.dll` and `libMoltenVK.dylib` at run time, as Linux does.

### 8.2 The os side

Follow `src/os/BACKENDS.md` exactly: every backend implements the same
functions, returns the same events and passes the same probe checks.

- **Windows** (`src/os/windows/`): a window class and `WndProc` that feeds
  the event queue; `WM_POINTER*` for pen and touch; raw input for relative
  motion; IME through `WM_IME_*` and `ImmSetCompositionWindow`; clipboard
  with `OpenClipboard` and delayed rendering; per-monitor DPI v2;
  `DwmExtendFrameIntoClientArea` for custom title bars; the waker as an event
  object in `MsgWaitForMultipleObjectsEx`.
- **macOS** (`src/os/macos/`): `NSApplication`, `NSWindow` and an `NSView`
  subclass made at run time through the objc runtime (no headers);
  `NSTextInputClient` for IME; `NSPasteboard`; `NSScreen` for displays;
  `CVDisplayLink` or `CADisplayLink` for frame pacing; the waker as a
  `CFRunLoopSource`.
- References: wio at `4adc32d` (`src/platform/` on `main`) has working
  window and input code for both; rune's `rune-win32` and `rune-objc` show a
  header-free binding style that fits zer0; SDL3's `video/windows` and
  `video/cocoa` cover the hard corners (DPI, IME, fullscreen spaces).

**Done when:** every example runs with `--smoke` on Windows 11 and macOS 14,
and the probe checks in a `verify_os_windows` and `verify_os_macos` script
pass.

---

## 9. M7: CI

Add `.github/workflows/ci.yml`:

- Job `lib`: install Zig 0.17.1 (from the official tarball on CI; PyPI if
  that is blocked), run `zig build check`, `zig build test-lib` and
  `zig fmt --check` on the files the PR changes.
- Job `linux-x11`: install the packages in 1.4, run `verify_os_x11.sh`,
  `verify_os_dbus.sh`, `verify_os_a11y.sh` and the Python X11 scripts under
  Xvfb with lavapipe.
- Job `linux-wayland`: run `verify_os_wayland.sh` under headless sway and
  `verify_os_csd.sh` under headless weston.
- Job `hmr`: `zig build test-hmr`.
- Later, jobs for Windows and macOS once M6 lands.

Cache the Zig package directory between runs. Keep the scripts' output as
artifacts so a failure shows which check broke.

**Done when:** a PR to `main` shows all jobs green.

---

## 10. M8: Benchmarks (last)

Don asked for benchmarks only once the library is complete, so this comes
after M2 to M6. Plan:

1. **Workloads**, each written once per library as close to identical as
   their APIs allow:
   - idle window (CPU and wakeups per second; should be 0 frames);
   - a list of 10,000 rows scrolling at 60 px per frame;
   - 1,000 animated rectangles;
   - a text editor buffer of 5,000 lines, typing one character per frame;
   - resize from 800×600 to 1920×1080 and back over 2 seconds;
   - startup to first presented frame;
   - binary size and resident memory after startup.
2. **Libraries:** zer0, gooey, gpui, zgx and rune. SDL3 is not a UI library,
   so compare against it only for the os layer: event latency (input to
   event delivered) and clipboard round trip.
3. **Method:** same machine, release builds, vsync off where possible,
   30 seconds per run after a 5 second warm-up, 5 runs, report median and
   p99 frame time. Record CPU, GPU, driver, compositor and the exact commit
   of each library. Write the harness under `bench/` so others can rerun it.
4. **Report:** a table per workload in `docs/benchmarks.md`, with the raw
   numbers kept in `bench/results/`.

**Done when:** the report exists and each number can be reproduced with one
command.

---

## 11. Suggested order

1. M1 with the escape fix (merge and release what works).
2. M7 (CI), so every later change is checked.
3. M2 (speed), measuring with 4.4.
4. M3 (SIMD), only where M2's profile points.
5. M5 and M4 together (many small items).
6. M6 (Windows, then macOS).
7. M8 (benchmarks).
