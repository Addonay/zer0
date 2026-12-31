title: Hot reload
summary: Change the code and see it in the running app, with its state kept.
---
With hot reload, the app is built as a shared library, and a host program
reloads it each time the source changes. Widget state and the values of cells
are kept across a reload.

Switch it on in the dependency:

```zig
const zer0_dep = b.dependency("zer0", .{
    .target = target,
    .optimize = optimize,
    .hmr = true, // false by default
});
```

Then let `addApp` build the app. It makes a normal program, or the hot-reloaded
one when hot reload is on, and `run` starts either:

```zig
const zer0 = @import("zer0"); // zer0's build.zig, by its name in build.zig.zon

const app = zer0.addApp(b, zer0_dep, .{
    .name = "my-app",
    .root_source_file = b.path("src/main.zig"),
    .target = target,
    .optimize = optimize,
});
b.installArtifact(app.artifact);
b.step("run", "Run the app").dependOn(&app.run.step);
```

The
repository's own live examples are `zig build dev-counter` and
`zig build dev-controls`.

The app's entry is still `zer0.entry`:

```zig
pub const main = zer0.entry(MyApp, .{ .title = "My App", .width = 800, .height = 600 });
```

Plain fields of the app are carried across a reload. For other state, the app
can write and read its own values:

```zig
pub fn saveHmrState(self: *const App, w: *zer0.hmr.StateWriter) !void {
    try w.putValue("custom", u64, self.custom);
}

pub fn loadHmrState(self: *App, r: *const zer0.hmr.StateReader) !void {
    if (r.getValue("custom", u64)) |v| self.custom = v;
}
```

## Working on zer0 itself

- A new kind of app hook or value needs changes in `src/hmr/abi.zig`,
  `src/hmr/guest.zig` and `src/hmr/host.zig` (see `docs/PLAN.md`, G.4).
- Run `zig build test-hmr` after changing what a view stages or an app hook.
