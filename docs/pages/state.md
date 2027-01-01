title: State
summary: An app is a struct, and its view is a function of it.
---
Keep state in the fields of the app. There is nothing to wrap it in and nothing to tell: after a handler, a timer or finished work has run, zer0 calls `view` again, compares the tree with the one before, and changes what is different.

```zig
const App = struct {
    const UI = z.UI(App);

    volume: f32 = 40,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.slider(.{
            .label = "Volume",
            .value = self.volume,
            .max = 100,
            .onChange = setVolume,
        });
    }

    fn setVolume(self: *App, volume: f32) void {
        self.volume = volume;
    }
};
```

A view only reads: it gets a `*const App`. What it makes is gone after the window took it over, so never keep a `Node`.

## Controls show what the app has

A control does not change its own value. It tells the app, and the next view says what it shows. So an app can correct what is typed or refuse a choice, and two controls for one value always agree.

A few things zer0 remembers by itself, because apps seldom care: where a list is scrolled to, where the caret is, which [disclosure](disclosure) is open, how wide a table column is.

## Text

What a field sends is gone when the handler returns. `z.TextBuffer(n)` keeps up to `n` bytes of it without an allocator:

```zig
name: z.TextBuffer(64) = .{},

ui.input(.{ .label = "Name", .value = self.name.text(), .onChange = rename })

fn rename(self: *App, text: []const u8) void {
    self.name.set(text);
}
```

In a view, `ui.fmt("{d} files", .{count})` makes text that lasts as long as it has to.

## Which one was pressed

`ui.bind` fills in the first values of a handler, for when many controls share one:

```zig
for (self.projects) |project| list.append(ui.button(.{
    .label = project.name,
    .onClick = ui.bind(open, project.id),
}));

fn open(self: *App, id: u32) void { ... }
```

{{method bind}}

## Keys

zer0 matches the parts of one view with those of the next by where they are, which is right for most. Give a key to what can move among others, and to what you want to name elsewhere. An app says which there are:

```zig
pub const Key = union(enum) { search, note: u32 };

ui.input(.{ .key = .search, ... })
ui.listItem(.{ .key = .{ .note = note.id }, ... })

window.focus(.search);
```

An app without a `Key` uses `.item(id)` and `.name("…")`.

## Undo

`z.History(T, steps)` keeps what a value was. Changes of the same kind in quick succession are one step, so a whole drag is.

{{demo undo 320}}

{{methods History}}
