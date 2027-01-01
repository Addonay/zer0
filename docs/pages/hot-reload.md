title: Hot reload
summary: Change the code and see it in the running app, with its state kept.
---
With hot reload the app is compiled as a library, which a small program loads again each time the source changes. The window stays where it is, and the fields of the app keep their values.

Add a step for it to `build.zig`. The app itself needs no change:

```zig
const zer0 = @import("zer0"); // zer0's own build.zig, by its name in build.zig.zon

const live = zer0.addHotReload(b, .{ .app = exe, .zer0 = zer0_dependency });
b.step("dev", "Run, and reload when the source changes").dependOn(&live.step);
```

{{options HotReloadOptions}}

`zig build dev-counter` in the repository shows it.

## What is kept

Fields that are plain data: numbers, enums, structs and arrays of them, and a `TextBuffer`. So are those of [components](components#components-with-state). What has pointers in it starts again, unless the app takes it across itself:

```zig
pub fn saveState(self: *App, to: *z.StateWriter) !void {
    try to.putBytes("notes", self.notes.items);
}

pub fn loadState(self: *App, from: *const z.StateReader) !void {
    const bytes = from.getBytes("notes") orelse return;
    try self.notes.appendSlice(self.gpa, bytes);
}
```

When the fields themselves change, those that are still there keep their values.

## What to know

It shows the first window an app opens, and the others only when the app runs by itself. `main` runs again after each reload, up to `app.run()`.
