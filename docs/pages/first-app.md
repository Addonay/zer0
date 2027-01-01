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

- **The fields** are what the app knows, with the values it starts with.
- **`view`** returns what the window looks like for them. Parts are made with `ui`, and each takes one struct with everything about it: its label, its style, its children, what it does.
- **The functions** change the fields. A control is given one by name, `.onClick = increment`, and calls it with the app. The window shows the result by itself.
- **`main`** is an ordinary one. It makes the application and the app's struct, opens a window for it, and runs until the last window is closed.

`z` is zer0 and `s` is an empty style to build others from, see [styling](styling). `UI` is zer0's `UI` for this app, so the compiler checks that a handler fits the control it is given to: a slider's `onChange` takes a function with an `f32`.

## A window, and memory

The `App` belongs to `main`, so `main` can fill it in. What needs the window gets it in `onOpen`, and cleans up in `onClose`:

```zig
window: ?*z.Window = null,
gpa: std.mem.Allocator = undefined,
notes: std.ArrayList(Note) = .empty,

pub fn onOpen(self: *App, window: *z.Window) void {
    self.window = window;
    self.gpa = window.app.gpa;
}

pub fn onClose(self: *App) void {
    self.notes.deinit(self.gpa);
}
```

There are more of these, see [windows](windows#hooks).

## When something can fail

A handler returns nothing. Wrap one that can fail in `UI.attempt`. The error goes to the app's `onError`, or to the log when it has none:

```zig
ui.button(.{ .label = "Save", .onClick = UI.attempt(save) })

fn save(self: *App) !void { ... }

pub fn onError(self: *App, err: anyerror) void {
    self.window.?.toast(@errorName(err));
}
```
