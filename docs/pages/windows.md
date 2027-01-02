title: Windows
summary: Opening them, drawing your own title bar, and what the desktop tells an app.
---
`app.open` shows a struct in a window. Call it once for each: every window has a struct of its own, and they share what you let them point to.

```zig
const Main = struct {
    const UI = z.UI(Main);

    window: ?*z.Window = null,
    letter: Letter = .{},

    pub fn onOpen(self: *Main, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(_: *const Main, ui: *UI) UI.Node {
        return ui.button(.{ .label = "Write", .onClick = UI.attempt(write) });
    }

    fn write(self: *Main) !void {
        _ = try self.window.?.app.open(&self.letter, .{ .title = "Letter", .width = 480 });
    }
};
```

The struct has to stay where it is until its window is closed. `app.run()` returns when the last one is, or after `app.quit()`.

{{options application.zig:WindowOptions}}

## Hooks

A struct can have these functions. All of them are optional.

| Function | Called |
|---|---|
| `onOpen(self, window: *z.Window) void` | once, before the first view |
| `onUpdate(self) void` | before each `view` |
| `onFrame(self) void` | before a picture of the window is made, at most once for each |
| `onClose(self) void` | when the window is gone |
| `onCloseRequested(self) bool` | when someone wants to close it; `false` keeps it open |
| `onDesktopGone(self) void` | when the desktop has ended or crashed, before the window closes |
| `onFocus(self, focused: bool) void` | when the window gets the keyboard or loses it |
| `onScale(self, scale: f32) void` | when it has more or fewer pixels for its size, as on another screen |
| `onKey(self, key: z.KeyEvent) bool` | for every key, before the control with the focus; `true` keeps it from that |
| `onDrop(self, drop: z.DropEvent) void` | when files or text are dropped on the window |
| `onAppearance(self, appearance: z.Appearance) void` | when the desktop changes to dark, or asks for less motion |
| `onEvent(self, event: z.WindowEvent) void` | for everything else the window system says |
| `onError(self, err: anyerror) void` | when something wrapped in `UI.attempt`, or one of these, failed |

Each of them can also return an error, such as `!void` or `!bool`, which then goes to `onError`.

`view` only reads the app. `onUpdate` is the place to get ready what it reads, such as the lines of a terminal that came in since. It may run often, so it should do little when nothing is new.

`onFrame` is for work that is worth doing once for each picture and not for each event, such as drawing the pixels of a terminal or a video. The data may come in a thousand times a second: keep it, call `window.refresh()`, and do the work in `onFrame`. It is called at the pace of the screen, and not at all while the window is hidden or nothing happened. What it changes is in the picture that follows, and when it changes nothing, none is made for it:

```zig
fn received(self: *Player, bytes: []const u8) void {
    self.decoder.feed(bytes);
    self.window.refresh();
}

pub fn onFrame(self: *Player) !void {
    const lines = self.decoder.take() orelse return;
    try self.window.updateTexture(video_id, lines);
}
```

When the view shows something that `onFrame` changed, such as the `version` of a canvas, call `window.refresh()` in it. The view then runs again before the same picture.

`onFocus` and `onScale` tell of changes after `onOpen`. `Window.isFocused` and `Window.scale` tell how it is now, in `onOpen` too.

Nobody can answer a question after `onDesktopGone`, so `onCloseRequested` is not asked. It is the last chance to write down what is not saved. Every window hears of it, then they all close and `app.run()` returns.

## A title bar of your own

With `.titlebar = .custom` the whole window is yours. `ui.titleBar` is a row to move the window by, and `ui.windowControls` are the buttons to minimise, maximise and close it, where and how the desktop has them.

```zig
ui.titleBar(.{
    .style = s.h(11).px(3).gap(2).items(.center).bg(.surface),
    .children = &.{
        ui.text(.{ .value = "Studio", .style = s.font(.semibold) }),
        ui.spacer(),
        ui.search(.{ .value = self.query.text(), .onChange = find }),
        ui.windowControls(.{}),
    },
})
```

A double click on the bar maximises the window and a right click opens its menu, as on any other. Any other box can be a place to hold the window by, with `.moves_window = true`. When the desktop insists on a bar of its own, `windowControls` shows nothing.

{{options WindowControlsOptions}}

## Seeing through it

With `.transparent` the desktop shows where the app draws nothing. `.blur_behind` blurs it, on KDE, recent GNOME and other desktops with the Wayland protocol for that. Draw round corners and say how round, so that the blur keeps within them. On X11 without a compositor nothing shows through, and the corners are cut out of the window.

```zig
_ = try app.open(&panel, .{
    .title = "Panel",
    .titlebar = .custom,
    .transparent = true,
    .blur_behind = true,
    .corner_radius = 12,
    .icon = .embed(@embedFile("panel.svg")),
});
```

Text over a blurred background is easy to read, and over a sharp one it is not. `Window.blursBehind` tells which it is, for a more solid background where nothing is blurred.

{{options Blending}}

## The window

What is not in the tree is asked of the window: messages, the focus, scrolling to somewhere, dialogs for files. Things are named by their [key](state#keys).

{{methods services.zig:Services}}
{{methods application.zig:Window}}

## What is drawn when

After each handler, timer and finished task zer0 calls `view` again, and draws only when something in the window is another than before. For changes that come from elsewhere there is `app.refresh()` for all windows, and `window.refresh()` for one.

`window.stats()` counts since the window was opened. Compare two of them to see what something costs:

```zig
const before = window.stats();
// ... later
const frames = window.stats().frames - before.frames;
```

{{options RenderStats}}

## Files

`askForFile` shows the dialog of the desktop, to open or to save:

```zig
fn chooseFile(self: *App) void {
    self.window.?.askForFile(self, .{
        .title = "Open a note",
        .filters = &.{.{ .name = "Notes", .globs = &.{ "*.txt", "*.md" } }},
    }, chosen);
}

fn chosen(self: *App, result: z.FileResult) void {
    if (result.status != .accepted) return;
    for (result.paths) |path| self.load(path);
}
```

{{options FileDialogOptions}}

## Dark and light

The desktop says what the user prefers, and `onAppearance` tells when that changes:

```zig
pub fn onAppearance(self: *App, appearance: z.Appearance) void {
    self.window.?.app.setTheme(if (appearance.theme == .dark) &z.dark else &z.light);
}
```

Before the first window, ask `app.appearance()`.

## The application

{{methods application.zig:Application}}
