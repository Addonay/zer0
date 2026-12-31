title: Actions and timers
summary: Everything an app does goes through onAction. The Ui handle sends actions from elsewhere.
---
Controls send actions. So can the app, through the handle that `onStart` gets. It can be kept, and used from any thread.

{{demo timer 260}}

## The handle

{{methods ui_handle.zig:Ui}}

## Work that takes time

`onAction` runs on the thread that draws, so slow work belongs elsewhere. `run` does it on another thread and sends the result as an action:

```zig
pub const Action = union(enum) { load, loaded: anyerror![]const u8 };

pub fn onAction(self: *App, action: Action) !void {
    switch (action) {
        .load => try self.ui.?.run(readNotes, .{ self.io, "notes.txt" }, .to(.loaded)),
        .loaded => |result| if (result) |text| self.show(text) else |err| self.fail(err),
    }
}
```

`spawn` also returns a handle to cancel it with, and takes a `key`: starting work with the same key again cancels what was running, which is what a search box wants.

Work can stop early by taking a `zer0.Task` first and calling `task.checkpoint()` between steps.

## Commands

A command is an action with a name and a shortcut. Menus and the command palette (Ctrl+Shift+P) show it.

```zig
try v.command(.save, .{ .name = "Save", .shortcut = "Ctrl+S", .action = .save });
try v.commandPalette(.palette, .{});
```

## Undo

`zer0.History(T)` keeps what a value was. Changes with the same key in quick succession are one step, so a whole drag is.

{{demo undo 320}}
