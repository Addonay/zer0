title: Your first app
summary: A project, a window, and what each part of an app does.
---
## A project

In a folder with a `build.zig.zon`, add zer0:

```sh
zig fetch --save git+https://github.com/Addonay/zer0.git
```

Then import it in `build.zig`:

```zig
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const zer0 = b.dependency("zer0", .{ .target = target, .optimize = optimize });

    const exe = b.addExecutable(.{
        .name = "my-app",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zer0", .module = zer0.module("zer0") }},
        }),
    });
    b.installArtifact(exe);
    b.step("run", "Run the app").dependOn(&b.addRunArtifact(exe).step);
}
```

## The app

Save this as `src/main.zig`, and `zig build run` opens it in a window.

{{demo counter 260}}

An app is a struct with four parts:

- **`Action`** lists what can happen. A control sends one: `.activate = .plus` sends `.plus`. Controls with a value put it in the action: `.change = .to(.volume)` on a slider sends `.{ .volume = 0.4 }`, and does not compile if `volume` is not an `f32`.
- **`init`** makes the state, once. `count` is a [cell](state); `can_reset` is computed from it.
- **`view`** describes the window. Each node has a key, such as `.plus`: it is how zer0 matches a node with the one it was before, and how tests find it.
- **`onAction`** is where state changes. The parts of the window that show it follow.

`zer0.entry` makes the program's `main`. It also gives the program the flags `--smoke`, which draws three frames and exits, `--trace` and `--profile`.

## When it needs an allocator

Declare `initWith` in the place of `init`, and `deinit` for what it made:

```zig
pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, _: void) !App {
    return .{ .allocator = allocator, .count = try .create(graph, 0) };
}

pub fn deinit(self: *App) void {
    self.items.deinit(self.allocator);
}
```

## The window

The second argument of `zer0.entry` says how the window opens. Note that Escape closes it unless `escape_quits` is off.

{{options WindowOptions}}
