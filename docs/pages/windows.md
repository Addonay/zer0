title: Windows and hooks
summary: More than one window, and what the desktop tells an app.
---
`zer0.Application` runs more than one window in one process. Each window is an
app of its own, with its own state. What they share goes in the init context.

```zig
const std = @import("std");
const zer0 = @import("zer0");

const Shared = struct {
    application: *zer0.Application,
    opened: usize = 0,
};

const Main = struct {
    pub const Action = enum { open, quit };

    shared: *Shared,
    window: ?*zer0.AppWindow = null,

    pub fn initWith(_: std.mem.Allocator, _: *zer0.Graph, shared: *Shared) !Main {
        return .{ .shared = shared };
    }
    pub fn onWindowOpen(self: *Main, window: *zer0.AppWindow) !void {
        self.window = window;
    }
    pub fn view(_: *Main, v: *zer0.View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(24), .gap = 14 });
        try root.button(.open, .{ .label = "New document", .activate = .open });
        try root.button(.quit, .{ .label = "Quit", .variant = .quiet, .activate = .quit });
    }
    pub fn onAction(self: *Main, action: Action) !void {
        switch (action) {
            .open => {
                self.shared.opened += 1;
                _ = try self.shared.application.open(Document, self.shared.opened, .{
                    .title = "Document",
                    .width = 360,
                    .height = 220,
                    .parent = if (self.window) |w| w.window.id else .none,
                });
            },
            .quit => self.shared.application.quit(),
        }
    }
};

const Document = struct {
    pub const Action = enum { change, save };

    number: usize,
    changes: zer0.Cell(i64),
    window: ?*zer0.AppWindow = null,

    pub fn initWith(_: std.mem.Allocator, graph: *zer0.Graph, number: usize) !Document {
        return .{ .number = number, .changes = try .create(graph, 0) };
    }
    pub fn onWindowOpen(self: *Document, window: *zer0.AppWindow) !void {
        self.window = window;
    }
    pub fn view(_: *Document, v: *zer0.View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(24), .gap = 14 });
        try root.button(.change, .{ .label = "Change", .activate = .change });
        try root.button(.save, .{ .label = "Save", .variant = .primary, .activate = .save });
    }
    pub fn onAction(self: *Document, action: Action) !void {
        try self.changes.set(switch (action) {
            .change => try self.changes.get() + 1,
            .save => 0,
        });
    }
    /// Return false to keep the window open.
    pub fn onCloseRequested(self: *Document) !bool {
        return try self.changes.get() == 0;
    }
};

pub fn main(init: std.process.Init) !void {
    const application = try zer0.Application.init(init.gpa, init.io, .{ .app_id = "my-app" });
    defer application.deinit();
    var shared: Shared = .{ .application = application };
    _ = try application.open(Main, &shared, .{ .title = "Documents", .width = 420, .height = 260 });
    try application.run();
}
```

- `Application.open(App, init_ctx, options)` returns the new `*AppWindow`. The
  app's `initWith(allocator, graph, init_ctx)` is called for it.
- `parent` makes a window belong to another one (for dialogs and tool windows).
- `onWindowOpen` gets the window, so the app can set its title or close it.
- `onCloseRequested` returns `false` to refuse the close. `examples/windows.zig`
  uses this for a document with unsaved changes.
- `application.quit()` ends the run. `AppWindow.close()` closes one window.

## App hooks

These optional declarations on the app struct receive events from the window
system. Declare only the ones you use.

| Declaration | Called with |
|---|---|
| `onStart(self, handle: zer0.Ui(Action))` | once, with the handle |
| `onOsEvent(self, event: zer0.os.Event) !void` | window-system events the runtime does not use (desktop answers, for example) |
| `onKeyEvent(self, ev: zer0.KeyEvent) !bool` | a key press; return `true` if it was handled |
| `onWindowOpen(self, window: *zer0.AppWindow) !void` | the window exists |
| `onCloseRequested(self) !bool` | a close was asked for; `false` refuses it |
| `onDragEvent`, `onDropEvent`, `onGestureEvent`, `onTouchEvent`, `onPenEvent`, `onMiddleClick`, `onAuxButton` | pointer, touch, pen and drop input (signatures in `src/app/application.zig`) |
| `onSystemThemeChanged`, `onAppearanceChanged`, `onViewportChanged` | the desktop's theme, appearance or the window's size changed |
| `onBeforeView`, `onBeforeDestroy`, `onDeviceReset`, `onClipboardChanged` | before a view build, before the window goes, after a GPU reset, clipboard changes |
| `pub const smooth_wheel = true` | smooth wheel scrolling for the app's scroll areas (`src/app/input_host.zig`) |

Examples: `examples/controls.zig` (`onKeyEvent`), `examples/desktop.zig`
(`onOsEvent`).
