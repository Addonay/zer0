# zer0 guide

This guide covers writing an app with zer0. The [README](../README.md) has the
install steps and the list of examples. Every name in a snippet below exists in
the code. Where a snippet is taken from a test or an example, the file is named.

zer0 is pre-release and Linux-only (Wayland and X11, Vulkan 1.3). The API may
still change.

## A first app

An app is a struct with an `Action` type, a `view` that describes the screen
from the current state, and an `onAction` that changes the state. The entry
point turns it into a window.

```zig
const zer0 = @import("zer0");

const Mixer = struct {
    pub const Action = union(enum) { mute, volume: f32, name: []const u8 };

    muted: zer0.Cell(bool),
    volume: zer0.Cell(f32),

    pub fn init(graph: *zer0.Graph) !Mixer {
        return .{
            .muted = try zer0.Cell(bool).create(graph, false),
            .volume = try zer0.Cell(f32).create(graph, 40),
        };
    }

    pub fn view(self: *Mixer, v: *zer0.View(Action)) !void {
        var root = try v.column(.root, .{ .gap = 8, .padding = .all(16), .background = .theme(.surface) });
        try root.number(.level, self.volume, .{ .color = .theme(.muted) });
        try root.slider(.volume, .{ .value = .bind(self.volume), .max = 100, .step = 1, .change = .to(.volume) });
        try root.toggleSwitch(.mute, .{ .label = "Mute", .checked = .bind(self.muted), .activate = .mute });
        try root.textField(.name, .{ .placeholder = "Track name", .change = .to(.name) });
    }

    pub fn onAction(self: *Mixer, action: Action) !void {
        switch (action) {
            .mute => try self.muted.set(!try self.muted.get()),
            .volume => |value| try self.volume.set(value),
            .name => |text| _ = text, // Borrowed: copy it to keep it.
        }
    }
};

pub const main = zer0.entry(Mixer, .{ .title = "Mixer" });
```

- `Action` lists what the user can do. A control sends a value of that type:
  `.activate = .mute` sends `.mute`, and `.change = .to(.volume)` sends
  `.{ .volume = value }` with the new number. A handler whose payload type does
  not match the variant is a compile error.
- `view` builds the tree with a key for each node (`.root`, `.volume`). Keys are
  what tests and `zer0.Ui` use to find a node.
- `onAction` is the only place state changes. Nothing else needs to be
  redrawn by hand.
- `zer0.entry` accepts `--smoke`, `--trace` and `--profile`. To handle your own
  flags, write `main` and call `zer0.runWith` (see `examples/counter.zig`).

## State

Three things hold state.

- **`zer0.Cell(T)`** is a value you can read and write. `create(graph, initial)`
  makes one, `get()` reads it, `set(value)` changes it.
- **`zer0.Memo(T)`** is computed from other cells and updates when they change.
  The function gets a `*zer0.Reads` and reads through it:

  ```zig
  fn canReset(reads: *zer0.Reads, count: zer0.Cell(i64)) anyerror!bool {
      return (try reads.get(count)) != 0;
  }
  // in init:
  self.can_reset = try zer0.Memo(bool).create(graph, count, canReset);
  ```

- **Owners and `remember`** hold state that belongs to one part of the screen,
  not to the whole app. `v.component` builds a scope that has its own owner, and
  `remember` gives a value keyed inside it. The value survives rebuilds of that
  scope.

  ```zig
  try v.component(.details, .{}, self, struct {
      fn build(app: *App, w: *zer0.View(Action), o: zer0.Owner) !void {
          const open = try o.remember(.open, bool, false);
          var box = try w.column(.box, .{});
          try box.button(.toggle, .{ .label = "Details", .activate = .toggle });
          if (try open.get()) try box.label(.text, "Shown", .{});
          _ = app;
      }
  }.build);
  ```

  The button above has no handler that changes `open`; the owner is shown here
  for the `remember` call. Use `o.effect`, `o.onMount` and `o.onUnmount` for
  work that starts after a commit and stops when the scope goes away.

- **`zer0.Tx`** applies several changes as one update, so the view rebuilds
  once:

  ```zig
  var tx = try zer0.Tx.begin(self.graph);
  defer tx.deinit();
  try tx.set(self.match_count, @intCast(items.len));
  try tx.set(self.active_index, 0);
  try tx.apply();
  ```

**Reading in a view.** A property can take a value, a bound cell, or a theme
colour:

- `.val(x)` is fixed.
- `.bind(cell)` follows a cell or memo without rebuilding the view.
- `v.read(cell)` returns the value and rebuilds the enclosing scope when it
  changes. Use it when the structure of the screen depends on the value.
- `v.peek(cell)` reads without subscribing.

## Layout

Containers are `row`, `column`, `panel` (a column with a fill and corners),
`overlay` and `layer`. Their options are `zer0.ui.view.ContainerOptions`: `gap`,
`padding`, `margin`, `align_items`, `justify_content`, sizes (`.px`, `.percent`,
`.fill`, `.auto`), `flex_grow`, `min_width` and the other `min_`/`max_` fields,
`position` with `inset`, and `z_index`.

```zig
var root = try v.column(.root, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 14 });
var row = try root.row(.toolbar, .{ .align_items = .center, .justify_content = .space_between });
try row.label(.title, "Files", .{ .role = .heading2 });
try row.button(.add, .{ .label = "Add", .variant = .primary, .activate = .add });
```

**Grid.** `grid` takes a `GridOptions`. `columns` is `.{ .count = 3 }`, a list of
tracks such as `.{ .tracks = &.{ .px(120), .fr(1) } }`, or
`.autoFill(&.{.minmax(.{ .px = 160 }, .{ .fr = 1 })})`, which fits as many
columns as the width allows.

```zig
var cards = try v.grid(.cards, .{ .columns = .autoFill(&.{.minmax(.{ .px = 160 }, .{ .fr = 1 })}), .gap = 12 });
try cards.label(.wide, "Spans two", .{});
try cards.place(.{ .column_span = 2 });
```

**Scroll.** `scroll` scrolls vertically, `scrollWith(key, opts, .horizontal)`
horizontally, and `.both` in two directions. Its options are the same
`ContainerOptions`, so give it a size.

```zig
var list = try v.scroll(.list, .{ .height = .{ .px = 200 }, .gap = 4 });
try list.label(.first, "One", .{});
```

**Virtual lists.** A `virtualList` builds only the rows near the viewport. Give
the row count (or each row's height) and a builder function; the builder's rows
should be keyed with `zer0.Key.item`.

```zig
try v.virtualList(.rows, .{
    .container = .{ .width = .fill, .flex_grow = 1 },
    .rows = .{ .uniform = .{ .count = self.items.len, .height = 32 } },
    .overscan = 3,
}, self, buildRow);

fn buildRow(self: *App, v: *zer0.View(Action), row: usize) !void {
    try v.label(zer0.Key.item(@intCast(row)), self.items[row], .{});
}
```

Other row sizes are `.heights = slice` (one height per row) and
`.estimated = .{ .count, .height }` (rows measured once built). For a selection,
bind `active_item` and `active_index` and set `reveal_seq` to scroll to it. Pattern:
`examples/quick-open.zig`.

**Adaptive.** `adaptive` picks a layout by the room it gets, not by the window
size. The builder gets an index: 0 below the first breakpoint, 1 between the
first and second, and so on.

```zig
try v.adaptive(.card, .{ .breakpoints = &.{ 360, 720 } }, self, buildCard);

fn buildCard(self: *App, v: *zer0.View(Action), layout: usize) !void {
    _ = self;
    var box = if (layout == 0) try v.column(.box, .{}) else try v.row(.box, .{});
    try box.label(.a, "First", .{});
    try box.label(.b, "Second", .{});
}
```

## Styling and themes

Colours are `zer0.Color` (also `zer0.Color.fromBytes(r, g, b, a)` and
`fromHex(0xrrggbbaa)`). A property takes `.val(colour)` or `.theme(name)`.
Theme names are `zer0.ui.ThemeColor` values: `background`, `surface`,
`surface_raised`, `foreground`, `muted`, `disabled`, `border`, `accent`,
`accent_hover`, `accent_press`, `focus_ring`, `danger`, `success`, `warning`,
`input`, `track`, `stripe`.

```zig
var root = try v.column(.root, .{ .background = .theme(.surface), .padding = .all(16) });
try root.label(.title, "Hello", .{ .color = .theme(.foreground) });
try root.button(.save, .{
    .label = "Save",
    .variant = .primary,
    .style = .{ .background = .val(zer0.Color.fromBytes(0x2a, 0x6f, 0xdb, 0xff)) },
});
_ = try root.panel(.focusable, .{ .states = .{ .focused = .{ .border = .theme(.focus_ring) } } });
```

**Light and dark.** `v.theme(key, id)` starts a subtree with a theme. The built-in
ids are `zer0.dark_theme` and `zer0.light_theme`.

```zig
var themed = try v.theme(.themed, if (self.dark) zer0.dark_theme else zer0.light_theme);
try themed.label(.note, "Follows the theme", .{ .color = .theme(.foreground) });
```

**App colours and density.** `Ui.defineTokens(dark, light)` adds named colours
and lengths. Read them with `zer0.ui.ThemeColor.named`. `Ui.setDensity` takes
`.compact`, `.comfortable` or `.spacious`; `Ui.setTextScale` takes a scale or
`null`.

```zig
const style = zer0.ui.style_tokens;
// in onStart, with a handle `ui`:
ui.defineTokens(
    &.{style.TokenDef.color("brand", zer0.Color.fromHex(0x7c3aedff))},
    &.{style.TokenDef.color("brand", zer0.Color.fromHex(0x5b21b6ff))},
);
// in view:
_ = try root.panel(.badge, .{ .background = .theme(zer0.ui.ThemeColor.named("brand")) });
```

**Fonts.** An app can ship its own fonts with a declaration on the app struct.
The first family is the one text uses unless it names another; without the
declaration the system UI font is used.

```zig
pub const ui_fonts = [_]zer0.FontFace{
    .{ .family = "Inter", .bytes = @embedFile("fonts/Inter-Regular.ttf") },
};
```

## Animation

Motion is set on the node, not in a separate timeline.

- `enter` runs when a node first appears; `exit` runs when it is removed or
  hidden. Both take a pose (`opacity`, `x`, `y`, `scale`) and a duration.
- `animate` makes changes to opacity, position, scale, rotation, colours and,
  with `size = true`, width and height follow a curve instead of jumping.
- `loop` keeps one channel moving.
- `transition_key` makes a node in the next view fly from the one with the same
  key.

```zig
var card = try v.panel(.card, .{
    .enter = .{ .opacity = 0, .y = 12, .duration_ms = 200 },
    .exit = .{ .opacity = 0, .duration_ms = 120 },
    .animate = .{ .curve = .gentle },
    .background = .val(warm),
});
try card.label(.body, "Hello", .{ .animate = .{} });
```

Staggered entrances use `Enter.staggered(index, count, .{ .step_ms = 40 })`.
Keyframes for an entrance go in `frames`, a list of poses with `at` from 0 to 1,
and `ease` shapes the stretch between two poses:

```zig
.enter = .{ .y = 24, .duration_ms = 300, .ease = .linear, .frames = &.{.{ .at = 0.6, .y = -6, .scale = 1.04 }} },
```

A loop runs one channel back and forth, and a scroll link moves something with
scrolling. `scroll_link` is on containers; `range = .offset` maps the points
scrolled, from `start` to `end`, onto `from`..`to`:

```zig
_ = try list.panel(.hero, .{
    .height = .{ .px = 100 },
    .scroll_link = .{ .channel = .opacity, .from = 1, .to = 0, .range = .offset, .start = 0, .end = 200 },
});
```

From the app, `Ui` starts animations on a node by key:

```zig
self.ui.?.animate(.card, .translate_x, 120, .bouncy);
_ = self.ui.?.play(&.{
    .{ .target = .name("title"), .channel = .opacity, .from = 0, .to = 1 },
    .{ .target = .name("card"), .channel = .translate_y, .from = 40, .to = 0, .after_previous = true },
}, .{ .done = .intro_done });
```

`Ui.animate` leaves the channel at its value; `Ui.release` gives it back to the
view. `WindowOptions.reduce_motion` turns motion off for the window. Scroll
links marked `decorative` (the default) are left out under reduced motion.

Example: `examples/motion-lab.zig`, with `examples/animations.zig` for a
custom shader.

## Canvases and images

A custom canvas paints with a `PaintList` and can size itself. Give it a
`measure_fn` for its size when the width is not fixed, and change `revision`
when that size should be asked again.

```zig
try root.canvasWith(.chart, .{
    .ctx = self,
    .paint_fn = paint,
    .measure_fn = measure,
    .revision = @intFromFloat(self.rows),
    .role = .image,
    .accessible_name = "Sales",
});

fn paint(_: ?*anyopaque, list: *zer0.ui.PaintList) !void {
    try list.fillRect(.init(0, 0, 10, 10), .white, 0);
}

fn measure(raw: ?*anyopaque, _: ?f32) zer0.Size {
    const self: *App = @ptrCast(@alignCast(raw.?));
    return .init(120, self.rows * 20);
}
```

`role = .image` is what a screen reader announces. An image with `.sampling = .nearest`
keeps hard pixels (for pixel art or a data texture):

```zig
try root.image(.pixels, .{ .texture = 9 }, .{ .width = .{ .px = 40 }, .height = .{ .px = 40 }, .sampling = .nearest });
```

The pixels come from the app's handle, four bytes each (red, green, blue,
alpha). Setting the same id again replaces the picture:

```zig
try self.ui.?.setTexture(9, 2, 1, &.{ 255, 0, 0, 255, 0, 0, 255, 255 });
```

[wuffz](https://github.com/Addonay/wuffz) decodes picture files to pixels, for
apps that need them, and gives the frames of an animation. zer0 uses it inside
but does not export it, so add it to your own `build.zig.zon`.
`examples/small/gif.zig` plays a GIF this way.

## Menus, dialogs and popups

Menus are built in the view. A menu returns `null` when it is closed, so its
items cost nothing until it opens.

```zig
pub fn view(self: *App, v: *zer0.View(Action)) !void {
    var bar = try v.menuBar(.menus, .{ .accessible_name = "Main menu" });
    if (try bar.menu(.file, .{ .label = "File", .chevron = false })) |menu| {
        var m = menu;
        try m.menuItem(.new, .{ .label = "New", .shortcut = "Ctrl+N", .activate = .new });
        try m.menuItem(.save, .{ .label = "Save", .shortcut = "Ctrl+S", .enabled = try v.read(self.dirty), .activate = .save });
        try m.menuDivider(.line);
        try m.menuItem(.wrap, .{ .label = "Word wrap", .checked = try v.read(self.wrap), .keep_open = true, .activate = .toggle_wrap });
        if (try m.submenu(.recent, .{ .label = "Open recent" })) |sub| {
            var s = sub;
            try s.menuItem(.recent_0, .{ .label = "notes.txt", .activate = .{ .open = 0 } }); // Action has open: usize
        }
        try m.menuItem(.quit, .{ .label = "Quit", .danger = true, .activate = .quit });
    }
}
```

- `contextMenu(key, opts)` opens on a right click on its parent. `popover(key, opts)`
  is a panel that hangs from its parent.
- `confirm` asks a question and sends `confirm` or `cancel`. Show it only while
  the question is open:

  ```zig
  if (self.asking) try v.confirm(.ask, .{
      .title = "Delete “notes.txt”?",
      .message = "The file goes to the bin.",
      .confirm_label = "Delete",
      .danger = true,
      .confirm = .confirmed,
      .cancel = .cancelled,
  });
  ```

- `dialog(key, opts)` is a modal surface. It is built only while `open` is true
  (the `open` field defaults to `true`, so pass the flag). Escape sends `dismiss`.
  Tab stays inside, and focus returns to what opened it.

  ```zig
  var d = try v.dialog(.about, .{ .title = "About", .open = self.about_open, .dismiss = .close_about });
  try d.label(.body, "zer0 demo", .{});
  try d.button(.close, .{ .label = "Close", .activate = .close_about });
  ```

- `sheet(key, opts)` is a dialog that slides in from an edge (`side`, `size`).
- `tip(text)` after a control gives it a tooltip.
- `Ui.toast(.{ .title = "Saved", .duration_ms = 2000 })` shows a toast. A toast
  can carry a button: `.button = .{ .label = "Undo", .action = .undo }`.

Example: `examples/widgets.zig` shows every widget on one page.

## Forms, commands, settings and undo

**Forms.** `zer0.Form(Values)` holds the values of a form with a rule per
field, and tracks touched and dirty fields. `formField` draws a label, the
control, and the problem text. The test in `src/tests/authoring.zig` is the
pattern used here.

```zig
const Signup = struct {
    pub const Action = union(enum) { name: []const u8, email: []const u8, send };
    const Values = struct { name: []const u8, email: []const u8 };
    form: zer0.Form(Values),
    sent: u32 = 0,

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, _: void) !Signup {
        var form = try zer0.Form(Values).init(allocator, graph, .{ .name = "", .email = "" });
        errdefer form.deinit();
        try form.rule(.name, required);
        try form.rule(.email, needsAt);
        return .{ .form = form };
    }
    pub fn deinit(self: *Signup) void {
        self.form.deinit();
    }
    fn required(v: []const u8) zer0.reactive.form.ValidationResult {
        return if (v.len == 0) .{ .invalid = "Required" } else .valid;
    }
    fn needsAt(v: []const u8) zer0.reactive.form.ValidationResult {
        return if (std.mem.indexOfScalar(u8, v, '@') == null) .{ .invalid = "Needs an @" } else .valid;
    }
    pub fn view(self: *Signup, v: *zer0.View(Action)) !void {
        var col = try v.column(.root, .{ .gap = 8, .padding = .all(8) });
        var name = try self.form.formField(&col, .name_field, .name, zer0.ui.widgets.FormFieldOptions{ .label = "Name", .required = true });
        try name.textField(.input, .{ .change = .to(.name) });
        var email = try self.form.formField(&col, .email_field, .email, zer0.ui.widgets.FormFieldOptions{ .label = "Email" });
        try email.textField(.input, .{ .change = .to(.email) });
        try col.button(.send, .{ .label = "Send", .activate = .send });
    }
    pub fn onAction(self: *Signup, act: Action) !void {
        switch (act) {
            .name => |t| try self.form.set(.name, t),
            .email => |t| try self.form.set(.email, t),
            .send => if (try self.form.submit()) {
                self.sent += 1;
                try self.form.finishSubmit(null);
            },
        }
    }
};
```

`submit()` runs the rules and returns `false` if any fails. `finishSubmit(err)`
ends the submit and shows `err` (or nothing, with `null`). `form.get(.email)`
reads a value; `isDirty()` and `isValid()` report the whole form.

**Commands.** A command is a named action with a shortcut. It runs from its
shortcut, from a menu item, or from the command palette.

```zig
try v.command(.save_cmd, .{ .name = "Save", .shortcut = "Ctrl+S", .action = .save });
// in a menu:
try m.commandItem(.save_item, .save_cmd);
// a searchable list of every command (Ctrl+Shift+P by default):
try v.commandPalette(.palette, .{});
```

`commandItem` takes the command's key. Its action type has to be the same as the
view's `Action`.

**Settings.** `zer0.Settings(T)` keeps a struct of preferences in the XDG config
directory (as JSON). It loads at start, saves a short while after a change, and
is written on the way out if a change is still waiting. The test in
`src/tests/authoring.zig` uses the same calls.

```zig
const Prefs = struct { theme: []const u8 = "dark", size: f32 = 14 };

const App = struct {
    pub const Action = union(enum) { bigger };
    prefs: zer0.Settings(Prefs),

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, io: std.Io) !App {
        return .{ .prefs = try .load(allocator, io, graph, "my-app", .{}, .{}) };
    }
    pub fn onStart(self: *App, handle: zer0.Ui(Action)) !void {
        self.prefs.autosave(handle);
    }
    pub fn deinit(self: *App) void {
        self.prefs.deinit();
    }
    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const p = try self.prefs.read(v);
        var col = try v.column(.root, .{});
        try col.label(.size, p.theme, .{});
        try col.button(.bigger, .{ .label = "Bigger", .activate = .bigger });
    }
    pub fn onAction(self: *App, act: Action) !void {
        var p = self.prefs.get();
        switch (act) {
            .bigger => p.size += 1,
        }
        try self.prefs.set(p);
    }
};
```

`Options` (the last argument of `load`) takes `dir` (to use another directory,
for tests), `file_name` and `save_after_ms`.

**Undo.** `zer0.History(T)` is a timeline of values of `T`. Each `push` adds an
entry, and pushes with the same `coalesce_key` within the coalesce window
(500 ms by default) become one step, which is what a slider drag needs.

```zig
const Counter = struct {
    pub const Action = union(enum) { add, undo, redo };
    history: zer0.History(i64),
    ui: ?zer0.Ui(Action) = null,

    pub fn init(graph: *zer0.Graph) !Counter {
        return .{ .history = try .init(graph, 0, .{}) };
    }
    pub fn deinit(self: *Counter) void {
        self.history.deinit();
    }
    pub fn onStart(self: *Counter, handle: zer0.Ui(Action)) !void {
        self.ui = handle;
    }
    pub fn view(self: *Counter, v: *zer0.View(Action)) !void {
        try self.history.commands(v, Action.undo, Action.redo); // Ctrl+Z, Ctrl+Shift+Z, Ctrl+Y
        var col = try v.column(.root, .{});
        try col.button(.add, .{ .label = "Add", .activate = .add });
    }
    pub fn onAction(self: *Counter, act: Action) !void {
        switch (act) {
            .add => _ = try self.history.push(self.history.current() + 1, "Add", self.ui.?.now(), null),
            .undo => _ = try self.history.undo(),
            .redo => _ = try self.history.redo(),
        }
    }
};
```

`commands` declares the three shortcuts and enables them only when there is
something to undo or redo. `push` takes the time, which `Ui.now()` gives, to
decide what belongs to one step.

## Background work and resources

**The handle.** An app that declares `onStart(self, handle: zer0.Ui(Action))`
gets a handle it may keep. Every call on it is queued and runs on the UI
thread after the next build, so calls from other threads are safe too.

```zig
pub fn onStart(self: *App, handle: zer0.Ui(Action)) !void {
    self.ui = handle;
}
```

Useful calls: `send(action)`, `focus(key)`, `focusNext()`, `reveal(key)`,
`setText(key, text)`, `loadText(key, text)` (a new text, with nothing to undo),
`undoText(key)`, `redoText(key)`, `setOpen(key, open)`, `announce(text, urgent)`,
`setWindowTitle(text)`, `after(ms, action)` and `every(ms, action)` (both return a
`TimerId` for `cancel`), `toast(...)`, and `repaint()`.

**Work on another thread.** `run` starts a function on a worker and sends its
result as an action. The function can take a `zer0.Task` first, which it checks
between steps with `checkpoint()`; the other arguments are the tuple you pass.

```zig
fn sumTo(task: zer0.Task, n: u32) u32 {
    var total: u32 = 0;
    var i: u32 = 0;
    while (i < n) : (i += 1) {
        task.checkpoint() catch return total;
        total += i;
    }
    return total;
}

// in onAction:
try self.ui.?.run(sumTo, .{@as(u32, 1_000_000)}, .to(.summed));
```

`spawn` does the same but returns a `TaskHandle`, and takes options:

```zig
const job = try self.ui.?.spawn(sumTo, .{n}, .to(.summed), .{ .key = .name("sum") });
// later
job.cancel();
```

With a `key`, starting the same key again cancels the earlier job, and its result
is dropped. With `owner` (an `Owner.token()`), the job is cancelled when that
owner unmounts. Results of cancelled jobs are never delivered.

Work that can fail reports its error the same way. The action carries
`anyerror!T`:

```zig
// loaded: anyerror![]const u8
fn load(io: std.Io, path: []const u8) ![]const u8 { ... }

// in onAction:
.loaded => |result| if (result) |text| self.open(text) else |err| self.fail(err),
```

**Components that send their own actions.** A component with its own action type
(a picker, say) can send through the app's handle. `sender` wraps each of its
actions into the app's `Action`:

```zig
const Pick = union(enum) { first, nth: u8 };

fn wrap(p: Pick) Action {
    return .{ .picked = switch (p) {
        .first => 1,
        .nth => |n| n,
    } };
}

// with the app's handle, stored in onStart:
const picker = self.ui.?.sender(Pick, wrap);
picker.send(.first); // from any thread
```

`Sender` has one method, `send`. The example is adapted from
`src/tests/presentation.zig`.

**Resources in a view.** `v.resource(key, fn, opts)` runs a function for the
current `input` and gives the view its state: pending, ready, refreshing or
failed. The scope rebuilds as it goes from one to the next. `debounce_ms` waits
for input to settle; `policy` (`.latest` by default) decides what happens to a
running load when the input changes.

```zig
fn search(task: zer0.Task, query: []const u8) u32 {
    _ = query;
    task.checkpoint() catch return 0;
    return 3;
}

// in view:
switch (try v.resource(.hits, search, .{ .input = self.query, .debounce_ms = 90 })) {
    .ready => |n| try v.label(.status, if (n == 0) "No matches" else "Matches", .{}),
    .refreshing => |r| try v.label(.status, if (r.old == 0) "No matches" else "Matches", .{}),
    .idle, .pending => try v.label(.status, "Searching", .{}),
    .failed => try v.label(.status, "Search failed", .{}),
}
```

`self.query` is a `[]const u8` field. `resource` is a method on the view, so it
also works inside a `component`, where its owner gets the value.

## Several windows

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

## Testing an app

`zer0.testing.Harness(App)` runs an app with no window, on a dummy GPU, with a
clock that the test moves. Targets are the keys from `view`. A key used in more
than one place is named with a path: `.{ .outer, .inner }`.

Here is the Mixer from the first app, with its test:

```zig
const std = @import("std");

test "the mixer mutes" {
    var h = try zer0.testing.Harness(Mixer).init(std.testing.allocator, std.testing.io, .init(400, 300));
    defer h.deinit();
    try h.click(.mute);
    try std.testing.expect(try h.app().muted.get());
    try h.click(.name);
    try h.typeText("Drums");
    try std.testing.expectEqualStrings("Drums", try h.textOf(.name));
    try h.key(.tab, .{ .shift = true });
    try h.expectFocused(.mute);
    try h.advance(500);
}
```

The helpers, all in `src/testing.zig`:

- Input: `click`, `rightClick`, `clickWith`, `hover`, `moveTo`, `press`,
  `release`, `drag(from, to)`, `scroll(target, dy)`, `key(code, mods)`,
  `typeText(text)`. Each one ends with a frame.
- Time: `advance(ms)` moves the clock and fires timers, tooltips and
  animations. Nothing sleeps.
- State: `app()` returns the app pointer; `handle()` returns the `Ui` handle;
  `frame()`; `resize(size)`.
- Looking: `find`, `isShown`, `expectShown`, `expectHidden`, `rectOf`, `textOf`,
  `focusedKey`, `isFocused`, `expectFocused`, `tipShown`, `tipText`,
  `openSurfaces`, `accessOf` (the accessible name and role), `accessTree`.
- Pixels: `capture(allocator)` returns a PNG image of the frame. For real
  rendering, build the harness with `initOn` on a GPU device you own (see
  `src/tests/goldens.zig`).

For a form, check the problem text, the submit gate and the value:

```zig
try h.click(.{ .email_field, .input });
try h.typeText("ada");
try h.frame();
try std.testing.expectEqualStrings("Needs an @", try h.textOf(.{ .email_field, .problem }));
try h.expectHidden(.{ .name_field, .problem });
```

To put the app's test into a build, see the README (Test an app).

## Hot reload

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

Limits:

- A new kind of app hook or value needs changes in `src/hmr/abi.zig`,
  `src/hmr/guest.zig` and `src/hmr/host.zig` (see `docs/PLAN.md`, G.4).
- Run `zig build test-hmr` after changing what a view stages or an app hook.
