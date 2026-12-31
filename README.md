# zer0

zer0 is a native retained UI library for desktop apps, written in Zig 0.17.1.
You describe the window in a `View` each time the state changes, and zer0
keeps the parts that did not change. Apps get reactive state (`Cell`, `Memo`),
a set of built-in widgets (buttons, fields, menus, dialogs, lists, a virtual
list, and more), animation, forms, settings, undo, background work and a test
harness that runs an app without a window.

![Afterglow at rest, tilted and resized](docs/afterglow.png)

## Status

zer0 is pre-release. It has not been through its full desktop test pass (the
Part E checks in [docs/PLAN.md](docs/PLAN.md) have not run on the combined
code), and nothing has been released or optimised yet. The API may still change.

What works today:

- **Platform:** Linux only. Wayland and X11, through `zer0.os`. Windows and
  macOS are planned.
- **Rendering:** Vulkan 1.3. Shaders are written in Zig and compiled to SPIR-V
  by the Zig compiler, with no external shader tools.
- **Tests:** the library tests, the hot reload suite, the golden image
  comparisons and the contract checks run from `zig build`. See
  [Build steps](#build-steps).

## Requirements

- Zig 0.17.1.
- A Wayland or X11 session with a Vulkan 1.3 driver.
- The first build fetches the pinned Zig packages listed in `build.zig.zon`, so
  it needs network access.

## Add zer0 to a project

Add the dependency to your `build.zig.zon`. The URL is the address of this
repository; `zig fetch` fills in the hash:

```sh
zig fetch --save <url-of-this-repository>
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

For hot reload, build the app with zer0's `addApp` helper instead. See
[docs/guide.md](docs/guide.md#hot-reload).

## A small app

This is a complete app: a counter with a reset button that is enabled only when
the count is not zero. Save it as `src/main.zig`.

```zig
const zer0 = @import("zer0");

const Counter = struct {
    pub const Action = enum { minus, plus, reset };

    count: zer0.Cell(i64),
    can_reset: zer0.Memo(bool),

    fn canReset(reads: *zer0.Reads, count: zer0.Cell(i64)) anyerror!bool {
        return (try reads.get(count)) != 0;
    }

    pub fn init(graph: *zer0.Graph) !Counter {
        const count = try zer0.Cell(i64).create(graph, 0);
        return .{ .count = count, .can_reset = try zer0.Memo(bool).create(graph, count, canReset) };
    }

    pub fn view(self: *Counter, v: *zer0.View(Action)) !void {
        var root = try v.column(.root, .{ .gap = 12, .padding = .all(20), .align_items = .center });
        try root.number(.value, self.count, .{ .font_size = 48 });
        var row = try root.row(.buttons, .{ .gap = 8 });
        try row.button(.minus, .{ .label = "-", .activate = .minus });
        try row.button(.plus, .{ .label = "+", .activate = .plus });
        try row.button(.reset, .{ .label = "Reset", .variant = .quiet, .enabled = .bind(self.can_reset), .activate = .reset });
    }

    pub fn onAction(self: *Counter, action: Action) !void {
        const n = try self.count.get();
        try self.count.set(switch (action) {
            .minus => n - 1,
            .plus => n + 1,
            .reset => 0,
        });
    }
};

pub const main = zer0.entry(Counter, .{ .title = "Counter", .width = 320, .height = 200 });
```

- `init` runs once and builds the state. `Cell` holds a value you change with
  `set`; `Memo` is computed from other cells and updates when they change.
- `view` runs when the state changes. Each control has a key (`.plus`) that
  the app and the test harness use to find it.
- `activate = .plus` sends that action to `onAction` when the button is pressed.
- `zer0.entry` gives the program's `main`. It accepts `--smoke` (three frames,
  then exit) and `--trace`.

The documentation is at [zer0-ui.vercel.app](https://zer0-ui.vercel.app): every widget
running beside its code. `zig build docs` builds the same site and serves it here. `zig build docs-inline` shows the comments in the source as Zig's own
docs do. See [docs/guide.md](docs/guide.md) for state, layout, styling, animation,
menus, forms, background work, several windows and hot reload.

## Test an app

`zer0.testing.Harness` runs the app with no window, on a dummy GPU, and with a
clock that the test moves. Add this to the same file:

```zig
const std = @import("std");

test "the counter counts and resets" {
    var h = try zer0.testing.Harness(Counter).init(std.testing.allocator, std.testing.io, .init(320, 200));
    defer h.deinit();
    try h.click(.plus);
    try h.click(.plus);
    try h.click(.minus);
    try std.testing.expectEqual(@as(i64, 1), try h.app().count.get());
    try h.click(.reset);
    try std.testing.expectEqual(@as(i64, 0), try h.app().count.get());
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

The harness finds targets by the keys the view uses, so `.plus` is the button
built with `.plus`.

## What is in the library

| Area | Where | What it is for |
|---|---|---|
| Running an app | `zer0.entry`, `zer0.run`, `zer0.runWith`, `zer0.Application` | The program's entry point, one window, or several windows |
| Describing the UI | `zer0.View(Action)` | Containers, controls, text, images, canvases, virtual lists, scopes |
| Widgets | `View` methods such as `menu`, `select`, `dialog`, `table`, `tree` | Composed widgets with keyboard and accessibility behaviour built in |
| State | `zer0.Cell`, `zer0.Memo`, `zer0.Tx`, `zer0.Graph` | Reactive values; several changes applied as one update |
| Background work | `zer0.Ui(Action)`: `run`, `spawn`, `after`, `every`, `toast`, `showFileDialog` | Work on other threads that reports back as an action |
| Forms | `zer0.Form` | Fields with rules, touched and dirty flags, and a submit gate |
| Settings | `zer0.Settings` | Preferences saved in the XDG config directory |
| Undo | `zer0.History` | Undo and redo for app state, with Ctrl+Z and Ctrl+Shift+Z |
| Testing | `zer0.testing.Harness` | Clicks, keys, typing, time and rendered captures without a window |
| Window system | `zer0.os` | Windows, input, clipboard, displays, file dialogs and notifications |

`zer0.os` is the window-system layer. It is what the runtime uses on Linux, and
an app can use it directly (for a custom render loop, for example):

```zig
const os = zer0.os;

// gpa is a std.mem.Allocator.
const plat = try os.Platform.init(.{ .allocator = gpa, .app_id = "my-app" });
defer plat.deinit();
const win = try plat.createWindow(.{ .title = "Probe", .size = .{ .width = 640, .height = 480 } });
defer win.destroy();
plat.pump(0);
while (plat.next()) |event| switch (event.data) {
    else => {},
};
```

Backends and their contract are in [src/os/BACKENDS.md](src/os/BACKENDS.md).

`zer0` exports one module, from [src/root.zig](src/root.zig). Its text, layout,
image, GPU and windowing dependencies are implementation details and are not
re-exported. An app that needs one of them adds it to its own `build.zig.zon`:
[gpu](https://github.com/Addonay/gpu) for custom render passes,
[wuffz](https://github.com/Addonay/wuffz) for the pixels of picture files,
[zvg](https://github.com/Addonay/zvg) for the shapes in SVG files. Name the same
commit as zer0's `build.zig.zon` does, and pass the same `target` and `optimize`,
so that both share one copy and their types match.

## Examples

Each example is one file in [examples/](examples/). Most are listed in the
examples table in [build.zig](build.zig) and run with `zig build run-<name>`.
Add `-- --smoke` to draw a few frames and exit, or `-- --trace` to print runtime
statistics.

| Example | Run | What it shows |
|---|---|---|
| afterglow | `zig build run` | The first demo: a card with parallax layers and a zoom toggle |
| counter | `zig build run-counter` | The retained basics: state, buttons, a memo, an HMR-ready build |
| controls | `zig build run-controls` | The controls kit, theme switching, layout options, canvas and scrolling |
| interact | `zig build run-interact` | Scroll and drag gestures with rollback on Escape |
| quick-open | `zig build run-quick-open` | A searchable list: an editable field, a virtual list of 5,000 rows, scoped rebuilds, a foreground overlay |
| widgets | `zig build run-widgets` | Every built-in widget on one page |
| gallery | `zig build run-gallery` | A searchable gallery of 7,300 pictures, with a virtual list and a side sheet |
| windows | `zig build run-windows` | Several windows that belong to one application |
| desktop | `zig build run-desktop` | File dialogs, opening files and links, notifications, keeping the session awake |
| editor | `zig build run-editor` | A small monospaced scratchpad |
| node-editor | `zig build run-node-editor` | A node-graph editor |
| titlebar | `zig build run-titlebar` | A window that draws its own title bar |
| document | `zig build run-document` | A text editor: 10,000 generated lines, find, outline, open and save (`--lines=`, `--file=`) |
| drawing | `zig build run-drawing` | Vector drawing and image decoding (pass an image path as the first argument) |
| motion-lab | `zig build run-motion-lab` | Every motion option of `View` and every animation call of `Ui` |
| animations | `zig build run-animations` | Animations with a custom fragment shader (SPIR-V) |
| transitions | `zig build run-transitions` | Transitions with a custom fragment shader (SPIR-V) |
| liquid-glass | `zig build run-liquid-glass` | A glass-style showcase with two custom shader passes |

Build all of them without running: `zig build examples`. The binaries go to
`zig-out/bin/`.

Five examples (afterglow, counter, controls, interact and quick-open) have
their own steps in `build.zig`, not the table, but the commands are the same.
`zig build dev-counter` and `zig build dev-controls` run counter and controls
with live hot reload. `zig build run-motion-probe`, `zig build os-probe`,
`zig build dbus-probe` and `zig build a11y-probe` run window-system probes.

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
| `zig build test` | Runs the library tests and the image (Wuffs) tests |
| `zig build test-hmr` | Runs the live `.so` hot reload suite |
| `zig build test-goldens` | Compares rendered frames with the PNG goldens (needs a Vulkan driver, for example lavapipe) |
| `zig build test-contracts` | Runs the specification's reference-model checks |
| `zig build examples` | Builds and installs every example |

Other steps are listed by `zig build --help`, among them `test-platform`,
`test-vulkan` and `bench`.

For a Mesa software driver with `Xvfb`, see the software-driver notes in
[docs/PLAN.md](docs/PLAN.md) (Part G, how to work in this repo).

## Documentation

- [docs/guide.md](docs/guide.md): the guide, from a first app to hot reload.
- [src/os/BACKENDS.md](src/os/BACKENDS.md): the contract every window-system backend follows.
- [docs/PLAN.md](docs/PLAN.md): the working plan, what is done, what is open, and how to merge the work in progress.
- [docs/spec-audit.md](docs/spec-audit.md): the specification audit.

## Licence and credits

The repository does not yet contain a licence file. Until one is added, the
terms of use are not stated.

Third-party code is listed in [SOURCES.md](SOURCES.md). Pictures are decoded by
[wuffz](https://github.com/Addonay/wuffz), a Zig port of Wuffs, which is MIT licensed,
and SVG files by [zvg](https://github.com/Addonay/zvg), a Zig port of resvg.
