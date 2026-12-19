# zer0

An experimental native Zig desktop UI library. The first runnable example, **Afterglow**, uses a local Wio fork, direct Vulkan presentation, a retained Zafi layout and procedural artwork. No SDL runtime is involved.

![Afterglow at rest, tilted and resized](docs/afterglow.png)

## Try it on Linux

Use Zig 0.17.1 with a Wayland or X11 session and a Vulkan 1.3 driver. The first build needs access to the pinned Zig packages. The checked-in SPIR-V means ordinary builds do not need a shader compiler.

```sh
zig build check
zig build test
zig build run
zig build run -- --smoke
```

Move the pointer across the card to shift the mountain layers and highlight. Click the card or press Space to toggle zoom. Escape closes the window. Smoke mode presents three frames and exits.

For a software-driver check on Fedora with Mesa and Xvfb installed, run after `zig build`.

```sh
xvfb-run -a -s "-screen 0 1280x900x24" env XDG_SESSION_TYPE=x11 \
  VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.x86_64.json \
  zig-out/bin/zer0 --smoke
```

Regenerate the Vulkan shader pair after editing the GLSL sources.

```sh
glslc src/renderer/fullscreen.vert -o src/renderer/fullscreen.vert.spv
glslc src/renderer/card.frag -o src/renderer/card.frag.spv
```

## Library boundary

The package exports the `zer0` module in [src/root.zig](src/root.zig). [Afterglow](src/main.zig) is a consumer. Its scene receives logical input, computes card layout only on size changes and supplies physical uniforms for a fullscreen pass. [runSurface](src/desktop.zig) is an experimental one-window Linux API. It owns the host, swapchain and device. The application supplies a fragment shader with one uniform block at set 0, binding 0. The scene's fallible event handler runs before acquisition. Its uniform writer must not fail or perform IO. Returning false from advance lets the host sleep after drawing the final sample.

The public foundation also includes logical geometry, a critically damped spring, a centered flex layout and borrowed UTF-8 text with grapheme-aware navigation. Linux defaults to Cozmic's system library mode. Use `-Dsystem-libs=false` to bundle its native dependencies. The example does not draw text yet.

## Status

Tested on Wayland with RADV and X11 with Mesa llvmpipe. The [source ledger](SOURCES.md) describes code reuse. Windows and macOS hosting, a general widget tree, text rendering, accessibility, presentation feedback and device recovery remain future work. The 8 ms animation retry interval is provisional. The screenshot is from X11. No performance claims have been validated.

Read the [design guide](spec/README.md) and [native backend decision](spec/56-native.md) for the longer-term plan.
