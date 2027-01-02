title: Handlers, timers and work
summary: What runs when something is pressed, when time has passed, and on another thread.
---
A handler is a function of the app. It gets the app, and the value of a control that has one.

```zig
ui.button(.{ .label = "Save", .onClick = save })
ui.slider(.{ .label = "Volume", .value = self.volume, .onChange = setVolume })

fn save(self: *App) void { ... }
fn setVolume(self: *App, volume: f32) void { ... }
```

After one has run the view runs again. `ui.bind` fills in values, see [state](state#which-one-was-pressed), and `UI.attempt` is for a handler that can [fail](first-app#when-something-can-fail).

## Timers

`app.after` calls a function once and `app.every` again and again. A timer has a key: starting it again replaces it, and `app.cancel` stops it. It ends with the window, or with the component it is for.

{{demo timer 260}}

{{method after}}
{{method every}}

## Work that takes time

Handlers run on the thread that draws, so slow work belongs elsewhere. `background` runs a function on another thread, and calls a handler with what it returns:

```zig
fn load(self: *App) !void {
    try self.window.?.app.background(self, readNotes, .{self.path}, loaded);
}

/// On another thread: it gets copies and knows nothing of the app.
fn readNotes(path: []const u8) !Notes { ... }

fn loaded(self: *App, result: anyerror!Notes) void {
    self.notes = result catch |err| return self.fail(err);
}
```

{{method background}}

`backgroundLatest` is for a search while typing: starting work with the same key again drops what was running. Work that takes a `z.Task` first can ask it whether to go on.

{{method backgroundLatest}}

## Pipes, terminals and sockets

`app.watch` calls a handler when there is something to read from a file descriptor, without a thread that waits for it. It is for those that do not hold up the app: open them with `NONBLOCK`, and read until nothing is left.

```zig
try app.watch(self, .output, self.terminal.fd, UI.attempt(readOutput));
```

It is called on the app's thread, as all handlers are, and ends with its owner. Call `unwatch` before closing the descriptor.

{{method watch}}
{{method unwatch}}

## The pointer and the keyboard

A box hears both when it is given functions for them. The [canvas](drawing#hearing-the-pointer) has a demo.

{{options Pointer}}
{{options Keyboard}}
{{options PointerInfo}}
{{options WheelInfo}}

Something that draws its own text, such as an editor, takes what is typed with [`.typing`](drawing#taking-text).

## Shortcuts

A box can have keys that work wherever the focus is, as long as the box is shown. For those of the whole app, use [commands](commands).

```zig
ui.col(.{
    .shortcuts = &.{.{ .key = .key_f, .ctrl = true, .onPress = find }},
    ...
})
```

{{options design/ui.zig:Shortcut}}
