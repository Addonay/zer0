# zer0

zer0 is a UI library for desktop apps, written in Zig 0.17.1. An app is a
struct. Its fields are the state, `view` returns what the window shows, and
handlers are plain functions.

It comes with themes in `.zon` files, widgets (buttons, fields,
menus, dialogs, tables, charts and more), animation, forms, settings, undo, work
in the background, hot reload, and tests that use an app without a window.

The documentation is at [zer0-ui.vercel.app](https://zer0-ui.vercel.app), with
every widget running beside its code.

![Afterglow at rest, tilted and resized](docs/afterglow.png)

## Status

zer0 is not at 1.0 yet, and the API may still change.

- **Platform:** Linux only. Wayland and X11, through `zer0.os`. Windows and
  macOS are planned.
- **Rendering:** Vulkan 1.3. Shaders are written in Zig and compiled to SPIR-V
  by the Zig compiler, with no external shader tools.
- **Accessibility:** widgets speak to screen readers through AT-SPI.

## Requirements

- Zig 0.17.1.
- A Wayland or X11 session with a Vulkan 1.3 driver.
- The first build fetches the pinned Zig packages listed in `build.zig.zon`, so
  it needs network access.

## Add zer0 to a project

```sh
zig fetch --save git+https://github.com/Addonay/zer0.git#v0.13.1
```

Then import the `zer0` module in `build.zig`:

```zig
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const zer0_dep = b.dependency("zer0", .{ .target = target, .optimize = optimize });

    const exe = b.addExecutable(.{
        .name = "my-app",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zer0", .module = zer0_dep.module("zer0") }},
        }),
    });
    b.installArtifact(exe);

    const run = b.addRunArtifact(exe);
    b.step("run", "Run the app").dependOn(&run.step);
}
```

`main` is your own. For hot reload, add one step, see
[the page about it](https://zer0-ui.vercel.app/docs/hot-reload).

## A small app

This is a complete app. Save it as `src/main.zig`.

```zig
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .theme = &z.dark });
    defer app.deinit();

    var counter: Counter = .{};
    _ = try app.open(&counter, .{ .title = "Counter", .width = 320, .height = 200 });
    try app.run();
}

const Counter = struct {
    const UI = z.UI(Counter);

    count: i32 = 0,

    pub fn view(self: *const Counter, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(4),
            .children = &.{
                ui.number(.{ .value = self.count, .style = s.text(.xl5) }),
                ui.row(.{ .style = s.gap(2), .children = &.{
                    ui.button(.{ .label = "Add one", .onClick = increment }),
                    ui.button(.{
                        .label = "Reset",
                        .variant = .ghost,
                        .enabled = self.count != 0,
                        .onClick = reset,
                    }),
                } }),
            },
        });
    }

    fn increment(self: *Counter) void {
        self.count += 1;
    }

    fn reset(self: *Counter) void {
        self.count = 0;
    }
};
```

- State is fields. `view` reads them and returns the window as a tree of nodes.
- A handler is a function that gets the app. The view runs again after it.
- Every element takes one struct of options. `.style` chains what differs from
  the theme: `s.p(4).rounded(.lg).fg(.primary)`.
- A component is a function that returns a `UI.Node`, in any file you like.

[examples/strata](examples/strata) is a whole app in this style, with a title
bar of its own, a canvas, and light and dark themes: `zig build run-strata`.

### Themes

A theme is a `.zon` file. It holds the colors, scales and defaults, how each
widget looks, and how your own components look:

```zig
// themes/base.zon
.{
    .name = "Studio",
    .spacing = 4,
    .radius = .{ .sm = 4, .md = 8, .lg = 12, .xl = 16 },
    .typography = .{ .sm = 13, .base = 15, .lg = 18, .xl = 22 },
    .defaults = .{ .font = .sans, .font_size = .sm, .foreground = .text },
    .components = .{
        .button = .{
            .radius = .md,
            .active = .{ .scale = 0.97 },
            .focus = .{ .ring = .{ .width = 2, .color = .primary, .offset = 2 } },
            .variants = .{ .destructive = .{ .background = .danger } },
            .sizes = .{ .sm = .{ .height = 28, .padding = .{ .x = 10 } } },
        },
        .input = .{ .caret = .{ .color = .primary, .width = 2 } },
    },
    .custom = .{
        .track_card = .{
            .background = .surface,
            .padding = .{ .all = 12 },
            .playing = .{ .background = .primary },
        },
    },
}
```

```zig
const base = z.Theme.of(Custom, @import("themes/base.zon"));
const dark = base.with(@import("themes/dark.zon")); // only what differs
```

See [docs/pages/themes.md](docs/pages/themes.md).

## Test an app

`z.testing` opens windows on no screen, with a clock that the test moves. Give
what the test needs a key in the view (`.key = .more`), and use it as a person
would:

```zig
test "the counter counts" {
    const t = std.testing;
    var app = z.testing.application(t.allocator, t.io, .{});
    defer app.deinit();

    var counter: Counter = .{};
    const window = try app.open(&counter, .{ .width = 320, .height = 200 });
    const user = z.testing.user(Counter, window);

    try user.click(.more);
    try t.expectEqual(1, counter.count);
}
```

To run it, add a test step to your `build.zig`:

```zig
const tests = b.addTest(.{
    .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zer0", .module = zer0_dep.module("zer0") }},
    }),
});
b.step("test", "Run the app tests").dependOn(&b.addRunArtifact(tests).step);
```

## What is in the library

| Name | What it is for |
|---|---|
| `z.Application`, `z.Window` | Windows, timers, work in the background, the clipboard, file dialogs, notifications |
| `z.UI(App)` | The widgets. Each takes one struct of options and returns a `UI.Node` |
| `z.style` | How something looks and how big it is, chained |
| `z.Theme`, `z.light`, `z.dark` | Colours, scales, and the looks of widgets and of your own components |
| `z.TextBuffer`, `z.Form`, `z.History`, `z.Settings` | Text for a field, a form with its problems, undo, preferences in a file |
| `z.Canvas` | Drawing by hand |
| `z.testing` | Using an app in a test |

`zer0` exports one module, from [src/root.zig](src/root.zig). Its text, layout,
image, GPU and windowing dependencies are implementation details and are not
re-exported. An app that needs one of them adds it to its own `build.zig.zon`:
[gpu](https://github.com/Addonay/gpu) for custom render passes,
[wuffz](https://github.com/Addonay/wuffz) for the pixels of picture files,
[zvg](https://github.com/Addonay/zvg) for the shapes in SVG files. Name the same
commit as zer0's `build.zig.zon` does, and pass the same `target` and `optimize`,
so that both share one copy and their types match.

## Examples

They are in [examples/](examples/) and run with `zig build run-<name>`.
`zig build dev-<name>` runs one with hot reload.

| Example | Run | What it shows |
|---|---|---|
| afterglow | `zig build run` | A card with layers that follow the pointer, drawn by shaders |
| strata | `zig build run-strata` | A whole app: a title bar of its own, a canvas, themes |
| counter | `zig build run-counter` | State, buttons and keys |
| controls | `zig build run-controls` | Controls, colours and a long list in tabs, light or dark |
| interact | `zig build run-interact` | Lists in lists, and dragging that Escape takes back |
| quick-open | `zig build run-quick-open` | A box that finds files as you type, and a command palette |
| widgets | `zig build run-widgets` | Every built-in widget on one page |
| gallery | `zig build run-gallery` | A searchable gallery of 7,300 pictures, with a virtual list and a side sheet |
| windows | `zig build run-windows` | Several windows that belong to one application |
| desktop | `zig build run-desktop` | File dialogs, opening files and links, notifications, keeping the session awake |
| editor | `zig build run-editor` | A notebook of one file, with line numbers and undo |
| node-editor | `zig build run-node-editor` | A node-graph editor |
| titlebar | `zig build run-titlebar` | A window that draws its own title bar |
| document | `zig build run-document` | A text editor: 10,000 generated lines, find, outline, open and save |
| drawing | `zig build run-drawing` | Paths, text and pictures on a canvas |
| motion-lab | `zig build run-motion-lab` | Everything that can move: entrances, springs, drags, timelines |
| animations | `zig build run-animations` | Animations with a custom fragment shader (SPIR-V) |
| transitions | `zig build run-transitions` | Transitions with a custom fragment shader (SPIR-V) |
| liquid-glass | `zig build run-liquid-glass` | A glass-style showcase with two custom shader passes |

Build all of them without running: `zig build examples`. The binaries go to
`zig-out/bin/`.

### Small examples

[examples/small/](examples/small/) has one idea to a file, each short enough to
read in one go. Every file is a whole program that can be copied out; here they
share one executable to keep the build quick. Run one with
`zig build run-<name>`, and list them all with `zig-out/bin/zer0-small --list`
after `zig build examples`.

| | |
|---|---|
| First steps | hello-world, composition, shared-state, testing |
| Text | text-layout, text-wrap, typography, text-input |
| Layout | grid-layout, scrolling, deep-tree |
| Lists | uniform-list, bottom-list, data-table |
| Painting | gradients, shadows, opacity, patterns, vector-icon, painting |
| Pictures | images, image-loading, photo-grid, gif |
| Motion | springs, spinners |
| Input and focus | drag-drop, focus-ring, tab-order, pressure |
| Popups | anchors, popovers, menus, notifications |
| Windows | window-kinds, window-position, window-moving, window-shadow, quit-on-close, move-between-windows, window-on-demand |

## Build steps

| Step | What it does |
|---|---|
| `zig build check` | Compiles the library, its tests and the examples, without running them |
| `zig build test-lib` | Runs the library tests |
| `zig build test` | Runs the library and hot reload tests |
| `zig build test-hmr` | Runs the live `.so` hot reload suite |
| `zig build test-goldens` | Compares rendered frames with the PNG goldens (needs a Vulkan driver, for example lavapipe) |
| `zig build test-contracts` | Runs the specification's reference-model checks |
| `zig build docs-site` | Builds the documentation site into `zig-out/docs` |
| `zig build examples` | Builds and installs every example |

Other steps are listed by `zig build --help`, among them `test-platform`,
`test-vulkan` and `bench`.

The scripts in [scripts/](scripts/) use the examples on a screen of their own,
with Mesa's software driver. CI runs them.

## Documentation

- [zer0-ui.vercel.app](https://zer0-ui.vercel.app), written in [docs/pages](docs/pages). `zig build docs` serves it here.
- [src/os/BACKENDS.md](src/os/BACKENDS.md): what a window-system backend has to do.

## Licence and credits

The repository does not yet contain a licence file. Until one is added, the
terms of use are not stated.

Third-party code is listed in [SOURCES.md](SOURCES.md). Pictures are decoded by
[wuffz](https://github.com/Addonay/wuffz), a Zig port of Wuffs, which is MIT licensed,
and SVG files by [zvg](https://github.com/Addonay/zvg), a Zig port of resvg.
