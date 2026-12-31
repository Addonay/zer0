# zer0: everything done, everything planned

Updated 2026-12-30. This file is the full hand-off: what was asked for, what we
agreed, what is written, what has been checked and what has not, what is still
to write and how, and every trap found on the way. Someone with no other
context should be able to pick the work up from here.

- Part 0: where everything stands right now (read first)
- Part A: the goal and what we agreed
- Part B: where things stand
- Part C: how the new widget layer works
- Part D: what is left to write, in order
- Part E: testing and debugging, once the code is written
- Part F: optimization, last
- Part G: how to work in this repo
- Part H: the earlier plan from the `os-subsystem` branch, with its status
- Part I: what the spec adds, and how the work is split (written 2026-12-30, later the same day)
- Part J: what each unmerged branch holds, and how to merge them
- Part K: problems the helpers reported, by area
- Part L: the full list of next steps, in order

---

# Part 0: where everything stands right now

**Testing (Part E), 2026-12-30.** Looked at the examples on a private display and fixed what
showed: wrapping text kept its box from shrinking; a list row with a height of 100% was as tall
as the list; a text area was wrapped at 16 px before its first layout, so the document editor
stayed black; a split pushed what follows it out of the window; text areas opened at their end.
Also: a theme around a whole page did not fill
the window, and one-line text had no "…" until its text changed. E.1 (dark, light, scale 1.5
and 2, a tiny window), E.2 and E.3 are done; only the RandR hotplug check cannot run on this
machine (no `xrandr`), and it passes in CI. Next: release v0.7.0, then Part F.
In a debug build the 10,000-line
document still takes 5 to 10 s to appear: shaping only what is in sight is the first job of Part F.


Updated 2026-12-30, after wave 2 was merged. Parts A to I and J to L below are
kept as they were written; where they disagree with this part, this part is
right.

## 0.1 The short version

- **All five wave 2 branches are merged** (`w7`, `w5`, `w9`, `w6`, `w8`, in
  that order), and the API surface from part D, part I and the spec audit is
  written, apart from the short list in 0.2.
- `test-lib`, `check`, `test-hmr`, `test-contracts` and `test-goldens` (11 of
  11, against real pixels) pass on the combined code.
- **The desktop suites have not run on the combined code**, and nobody has
  looked at the examples on a screen. That is part E, the next step.
- Nothing has been released or optimised.

What the merge itself needed, beyond keeping both sides:

- Custom materials (`w6`) are compiled again after a lost device (`w8`).
- `w8` and `w9` each had a function that tells screen readers which row of an
  open list is marked. They are one now, in `src/app/access_host.zig`.
- `avatar` takes any image source instead of a texture id.
- The mouse-button hooks run as transactions like the other hooks.

Written after the merge (`src/tests/presentation.zig` tests all of it):

- `scroll_link` on containers: parallax and reveals that follow scrolling.
- `frames` and `ease` on enter and exit (L.2 item 5).
- Picking ignores enter fades; the 1% workaround is gone (L.2 item 6).
- Text the app sets under a composition keeps the composition and the caret
  beside the same characters (L.2 item 7).
- The `caret` option of text fields, `Ui.undoText`, `redoText` and `loadText`,
  which `examples/document.zig` needed; `Ui.setTexture` and `Ui.now`; background
  work that can fail sends `anyerror!T`.
- `Ui.sender` for components with their own actions; `CanvasOptions.measure_fn`,
  `revision` and `role`; `ImageOptions.sampling`; `pub const ui_fonts` for an
  app that ships its fonts.
- The goldens draw with a font in the repository. **They used to be skipped
  without a word when the driver path was wrong**, which happened with the path
  this plan gives: on Fedora the file is `lvp_icd.x86_64.json`. Now a driver
  that was asked for by name and is not there is a failure.

## 0.2 What is still open

| Item | State |
|---|---|
| Part E, the big test pass | Done for 0.7.0 and repeated for each release |
| `xdg-open` when there is no portal (K.3) | Done in 0.8.0 |
| Shader and theme file watcher (spec 29) | Not written; reloading by call works |
| `wp_presentation` feedback, damage tracking | With part F |
| F, optimisation | Under way. 0.8.0: text areas. Next release: hash table upkeep, grid cells kept across rebuilds, colour conversion. Still open: draw batching (102 draws on the widgets page), rebuilding only the scope a widget is in, `wp_presentation`, damage tracking |
| Opening and resizing long text areas | Every line is laid out: 0.2 s and 33 ms at 10,000 lines. Editing is fast since 0.8.0 |
| M6 Windows and macOS | Out of scope for now |
| Colour emoji on systems whose emoji font is COLRv1 (Fedora) | Open: they are left blank. `cozmic` draws COLRv1 only with its own FreeType (`-Dsystem-libs=false`), not the system's |
| Layer shell windows (panels, docks, overlays on Wayland) | Open: not offered. ZUI's example of one is the only one not carried over |
| SVG files | Done in 0.9.0 with zvg: `View.image`, `src/app/svg_image.zig`. Open: speed of zvg (profiling, SIMD) |

## 0.3 What was asked for in this round, in Don's words, and the order

Don, Dec 30: go back to zer0, read the plan and the spec, fold the spec in,
then "write all the code up front, then all the code, all the tests,
everything that's needed for the whole UI library to be complete. That's
including the windows, the widgets, everything", push to `main`, then run the
tests, checks and verifiers, debug, push again and release, then an
optimisation pass and an optimised release. Use subagents.

So the remaining order is: merge wave 2 (Part J), write what is still missing
(Part L.2), push, Part E, fix, push, release `v0.7.0`, Part F, release
`v0.8.0`.

## 0.4 How the work was done, so the same way can continue

- Each stream was written by a helper in its own git worktree and branch,
  four or five at a time, with a shared brief. The streams and what they
  cover are in the table in I.3 (W1 to W8) plus W9 for widgets, theme and
  window chrome (split out of W7 because W7 was too big).
- Each stream used its own range of property tag numbers in
  `src/ui/props.zig` so merges do not collide: W3 160 to 162, W4 300 to 320,
  W5 400 to 449, W6 450 to 499, W7 500 to 549, W8 550 to 599, W9 600 to 649.
- Each kept `zig build test-lib` and `zig build check` green at every commit.
- Wave 1 merged with only small conflicts (lists of examples in `build.zig`,
  test imports in `src/root.zig`, and adjacent additions in `runtime.zig`,
  `scene_prep.zig`, `ui_handle.zig`, `widget_host.zig`, `view.zig`,
  `props.zig`). Nearly all were "keep both sides".


---

# Part A: the goal and what we agreed

## A.1 What was asked for

1. Merge the `os-subsystem` branch into `main`. Done.
2. Fix the known bugs, look for others, fix those too, and make the API
   complete: "like complete complete, we can come to optimizations later".
3. Then the scope widened. This is not only about windowing: zer0 is a UI
   framework, and a lot was missing from the library itself. Write all the
   remaining functionality first, with its tests.
4. Then test and debug, and only when the code and the API are completely done,
   optimize hard.
5. The reason for that order: so that zer0 can be used in real desktop apps as
   early as possible, and bugs found there come back early.
6. Commit everything, push it to `main`, and write this file.

## A.2 The way of working we settled on

- We talked about whether all the code could be written up front and run later.
  Yes, with one limit: while writing, compile and run the unit tests, because
  they take seconds and catch mistakes before more code is built on them.
- Everything slow waits for one big pass at the end: the desktop suites, the
  examples, stress runs.
- After that pass: fix what it finds. Then optimize.
- Commit each piece separately.

## A.3 What is out of scope for now

- Windows and macOS backends (plan in H, M6). zer0 draws only on Linux today.
- Tray icons, global hotkeys, screen capture, printing.

## A.4 Still open

- Which app will use zer0 first? Knowing that would change the order in part D:
  an editor needs D.2 (multi-line text) first, a file tool needs D.6 (file
  dialogs) first.

---

# Part B: where things stand

## B.1 Commits since `main` was at `1999c07`

| Commit | What it did |
|---|---|
| `a7925f7` | Verify scripts run on newer distributions and stay away from the real desktop |
| `ceec877` | Desktop appearance (accent, contrast, reduced motion) is public; input methods can edit surrounding text |
| `cc0d17c` | `verify_os_x11` is isolated from the session bus for the whole run |
| `906e54f` | Window icons, pointer images, every cursor shape; Wayland windows can hide and show |
| `8e5cb86` | Dragging data out of windows; clipboard data produced on request |
| `1bf6b40` | Several windows in one app (`Application`, `AppWindow`) |
| `b9fa799` | On X11 the GPU driver has its own connection; the check client waits for the server |
| `c72f182` | D-Bus can pass file descriptors |
| `b2d9636` | Groundwork for richer widgets: anchored surfaces, menus, timers, tooltips, toasts, `zer0.Ui` |
| the commit with this file | The widget set, per-state styles, transitions, dividers, controlled fields, this plan |

## B.2 What has been checked

At the commit that adds this file:

| Check | Result |
|---|---|
| `zig build test-lib` | 495 passed |
| `zig build check` (library, tests, demos) | clean |
| `zig build test-hmr` | 4 of 4, no leaks |

## B.3 What has NOT been checked

This matters most to anyone who uses `main` right now.

- **The new widgets have never been seen on a screen.** They compile, and a
  test builds every one of them closed and open. Nobody has clicked one.
  Layout, colours, focus and menu behaviour are unproven. Expect bugs.
- **The desktop suites have not run since `b9fa799`.** The last full results,
  from before it, were: Wayland 42 of 42, X11 56 of 56, D-Bus 37, window frame
  44, accessibility 62, counter 10, interact 10, quick open 10, motion routing
  1, examples 6. The runs of `verify_windows_x11.py` after its fix were clean
  24 times out of 24.
- `zig build examples` has not run since the widget work began.
- Nothing has been measured for speed.

## B.4 Known weak spots in the new code

Written down while they are fresh. Look here first when something is off.

1. Any change to widget state (opening a menu, dragging a divider) rebuilds the
   whole view. It is correct but slow for big views. See F.3.
2. `Looks.prune` restarts its walk after each removal, which is quadratic when
   many animated nodes go away at once.
3. `autocomplete`: a press on the field itself while its list is open counts as
   a press outside, so it closes the list and is swallowed.
4. `table` rows: Up and Down move between built rows only. Whether reveal then
   builds the next rows in time is unproven.
5. The scroll area inside menus depends on the layout engine giving it its
   content height up to a limit. If menus show up empty or too tall, start in
   `hangingList` in `src/ui/widgets.zig`.
6. Right click bubbles up to the nearest container that reacts. A nested
   container without a reaction of its own passes it on, which is intended.
7. A press on text or a picture inside a control now counts as one on the
   control (`controlAround` in `src/app/runtime.zig`). That is new behaviour
   for existing apps too.
8. `announce` queues text, but nothing sends it to screen readers yet (D.7).
9. Exit animations do not exist. A closed popup disappears at once.
10. `Ui.setOpen(key, …)` uses the path of the node with that key. For
    `contextMenu` and `autocomplete` the state is stored under a different
    path, so it does not reach them.
11. Number and colour values cross the hot-reload boundary now, but
    `src/guest_root.zig` has no stand-ins for `Application`, `AppWindow`, `Ui`
    or `TimerId`, and `onStart` is not called for a hot-reloaded guest.

---

# Part C: how the new widget layer works

## C.1 The idea

`View` still emits plain nodes. Three things were added so rich widgets need no
state in the app:

- **Widget state by path.** `src/ui/widget.zig` has a `Store` that maps a
  `PathId` (a hash of the keys from the root down) to a small `State`: `open`,
  `value`, and a position. A path is known while the view is being built, and
  survives the node going away and coming back. A `MountId` does neither.
- **Intents.** A node can carry a built-in reaction as a property: open that
  menu, step that number, close every menu. The runtime runs it, then the app's
  own action.
- **Anchored surfaces.** `View.floating` stages a portal with an `Overlay`
  configuration: what it hangs from, which side, and what closes it.

The rule for what lives where: state only the widget cares about (is the menu
open) is the library's. State the app cares about (which row is chosen) is the
app's: it passes it in and hears about changes through an action.

## C.2 Files

| File | What is in it |
|---|---|
| `src/ui/widget.zig` | `PathId`, `State`, `Store`, `Intent`, `Nav`, `Overlay`, `Glyph` and its strokes, number formatting |
| `src/ui/widgets.zig` | Every composed widget, `Date`, colour channels, and the test that builds them all |
| `src/ui/view.zig` | `floating`, `tip`, `reaction`, `arrowKeys`, `iconButton`, `glyph`, `StateStyles`, `ControlStyle`, `Enter`, and the widgets as methods |
| `src/ui/props.zig` | The new property tags. The order of the per-state colours matters to `scene_prep.zig` |
| `src/app/widget_host.zig` | The runtime side: placing, opening and closing surfaces, keys, hover, dividers, timers, tooltips, toasts, commands |
| `src/app/ui_handle.zig` | `zer0.Ui`: the queue of calls an app can make from any thread |
| `src/app/scene_prep.zig` | Per-state colours, transitions (`Looks`), enter animations, glyph painting |
| `src/app/runtime.zig` | Owns all of it and calls into `widget_host` |

## C.3 The widgets that exist

| Group | Methods on `View` |
|---|---|
| Popups | `popover`, `menu`, `submenu`, `contextMenu`, `menuBar`, `menuItem`, `menuDivider`, `menuHeading`, `confirm`, `floating`, `tip` |
| Choosing | `select`, `autocomplete`, `segmented`, `calendar`, `datePicker`, `colorPicker` |
| Fields | `searchField`, `numberField`, `formField`, and `value` on `textField` for fields the app controls |
| Structure | `disclosure` (several make an accordion), `split`, `tree`, `treeItem`, `table`, `tableHeader`, `tableRow`, `toolbar`, `list` |
| Small ones | `spinner`, `link`, `keyHint`, `iconButton`, `glyph` |

```zig
if (try v.menu(.file, .{ .label = "File" })) |menu| {
    var m = menu;
    try m.menuItem(.open, .{ .label = "Open…", .shortcut = "Ctrl+O", .activate = .open });
    try m.menuDivider(.line);
    try m.menuItem(.quit, .{ .label = "Quit", .activate = .quit });
}
try v.select(.size, .{ .options = &.{ "Small", "Large" }, .selected = app.size, .change = .to(.size_picked) });
try v.button(.save, .{ .label = "Save", .activate = .save });
try v.tip("Save the file");
```

A closed popup returns null, so its content costs nothing.

## C.4 `zer0.Ui`, the app's handle

An app that has `pub fn onStart(self: *App, handle: zer0.Ui(Action)) !void`
gets a handle it can keep and call from any thread:

`send`, `focus`, `focusNext`, `focusPrevious`, `blur`, `reveal`, `scrollTo`,
`setText`, `selectText`, `after`, `every`, `cancel`, `toast`, `closeToasts`,
`announce`, `setOpen`, `closeMenus`, `repaint`, and `run(work, args, done)` for
work in the background.

Calls are queued and carried out after the next build, so focusing something
that the current action is about to create works.

## C.5 How one frame goes

1. `Application.tick` calls `runtime.pump(now)`: due timers fire, dirty scopes
   rebuild, queued commands run, and what they changed rebuilds.
2. `prepareFrame` re-opens surfaces the app was asked to close but kept.
3. Layout runs. `limitOverlays` works out how much room each anchored surface
   has, and layout runs once more if a limit changed.
4. `placeOverlays` positions the surfaces, parents before the ones that hang
   from them. This runs every frame because anchors move with scrolling.
5. The tree is painted, then the surfaces in opening order, then the tooltip.
6. If a transition, an enter animation or a spinner is running, another frame
   is asked for.

## C.6 Behaviour that is meant to hold

These are the claims the tests in E.2 have to prove.

- Escape closes the front surface. A press outside closes a whole menu chain
  and is swallowed.
- A dialog keeps Tab inside it, and focus returns to what opened it.
- In a menu: Up, Down, Home and End move and wrap. Right opens a submenu, Left
  closes it. Left and Right at the top level move along the menu bar. Typing
  letters jumps to an item.
- Resting on an item for 180 ms opens its submenu and closes its siblings.
- While one menu of a bar is open, moving to another title switches at once.
- A tooltip shows after 500 ms, at once if another was just showing, and hides
  on a press, a key or the wheel. Keyboard focus shows it too.
- At most four toasts show. The oldest goes first.
- A field with `value` follows the app, but "1." is left alone while someone is
  on the way to typing "1.5".

---

# Part D: what is left to write, in order

Each item says what to build, where, and when it is done. While writing, only
compile and run the unit tests.

## D.1 A test harness for apps

Do this first, because everything after it is tested with it.
`src/tests/platform_input.zig` already runs a whole `UiRuntime` on the dummy GPU
backend, with no window.

- New `src/testing.zig`, exported as `zer0.testing`.
- `Harness(App)`: `init(allocator, io, size)`, `deinit`, `frame()`,
  `advance(ms)`, `click(key)`, `rightClick(key)`, `hover(key)`, `moveTo(point)`,
  `drag(from, to)`, `scroll(key, dy)`, `key(code, mods)`, `typeText(text)`,
  `textOf(key)`, `rectOf(key)`, `isShown(key)`, `focusedKey()`,
  `expectShown(key)`, `accessTree()`.
- A clock the test controls, so timers and tooltips need no waiting.
- Done when: the new widgets are driven through it (E.2), and the README shows
  an app test of about ten lines.

## D.2 Text

- **Multi-line editor**, `textArea`. `src/ui/text_field.zig` is single line.
  Needs: line breaks, soft wrap, Up and Down that keep the column, PageUp and
  PageDown, Home and End per visual line, selection painted per line, vertical
  scrolling that follows the caret, Tab as a character or as focus (an option),
  read-only mode, undo that groups typing, and input method support across
  lines. The Wayland and X11 caret rectangle must follow the line.
- **Rich text**, `richText(key, spans, opts)`: weight, italic, colour, size,
  family, underline, strike and links inside a paragraph. `LabelConfig.spans`
  and `RichSpan` already exist in the renderer, so this is mostly plumbing from
  `View` through the text store.
- **Selectable labels**: `selectable = true` on `label`, with drag, double and
  triple click, Ctrl+C and the X11 primary selection.
- Done when: each has unit tests for editing at the ends, with multi-byte text
  and with combining characters, and works in the harness.

## D.3 Layout

- **Grid**: `grid(key, .{ .columns, .rows, .gap, … })` and `column_span` and
  `row_span` on children. The layout engine already supports grid templates;
  `zafi_bridge.buildStyle` has to pass them on.
- **Draggable scrollbars.** They are painted, but thin and not interactive.
  Dragging the thumb, a press on the track to page, and a wider thumb on hover.
- **Smooth wheel scrolling** as an option that respects reduced motion.
- Sticky headers in lists.

## D.4 Motion

- **Exit animations**: `exit` beside `enter`. `src/ui/exit_layer.zig` keeps
  snapshots of nodes that left, but does not paint them. Keep the last painted
  ops of a leaving subtree and fade those.
- `animate` on layout changes, from `src/experimental/motion/layout_transition.zig`.
- Stagger and keyframes, from the same folder.

## D.5 App-level pieces

- **Commands and shortcuts**: a registry where an action has a name, a shortcut
  and an enabled state. Menus show the shortcut from it and the command palette
  lists it. `src/ui/shortcuts.zig` (chords, sequences, conflicts) and
  `src/ui/command_palette.zig` exist and are not wired to the runtime.
- **Forms**: values, touched and dirty flags, rules, submit only when valid.
  Start from `src/experimental/reactive/form.zig` and connect it to `formField`.
- **Settings**: load at start, save after a pause, in the XDG config directory,
  written to a temporary file and renamed. See `experimental/reactive/persist.zig`.
- **Undo history** for app state, from `experimental/ui/undo_history.zig`.
- **Drag and drop inside a window**: reorder a list, move between lists, with a
  drop indicator and a keyboard way to do it. `experimental/ui/drag_drop.zig`.
- **Images**: `image` from a file path, from memory and later from a URL, with
  decoding in the background, a placeholder and a cache. `icon` with an image
  id is still not painted; only glyphs are.
- **Custom theme tokens**: publish an app's own names beside the built-in ones.
- **`Ui.setOpen` for every widget** (B.4 item 10).
- Resizable and reorderable table columns, multiple selection in `list`, `tree`
  and `table`, and range selection with Shift.
- Go through `src/experimental` (about 10,000 lines, tested but not exported).
  Promote what is good, delete what the new code replaces: its menu, tooltip,
  toast, tree and table models overlap with C.3.

## D.6 Desktop services

New `src/os/linux/portal.zig`. It shares the session bus connection held by
`System` in `system.zig`, which passes on messages it does not know. A dropped
bus fails every outstanding request.

**Portal requests.** Send a random `handle_token`. Subscribe to `Response`
(`ua{sv}`) on `/org/freedesktop/portal/desktop/request/SENDER/TOKEN` before
calling. If the reply names another path, use that one. Cancel with
`Request.Close`, then push the cancelled event ourselves.

**File dialogs.** `Platform.showFileDialog(options) !u32`, answered by a
`.file_dialog` event with the request, `accepted`, `cancelled` or `failed`, the
paths, the chosen filter and the choices.
- Kinds: open, save, folder.
- Options: `title`, `accept_label`, `multiple`, `modal`, `filters` (`a(sa(us))`),
  `current_filter`, starting directory (`current_folder` is `ay` ending in NUL),
  file name, `choices` (`a(ssa(ss)s)`).
- Results come as `uris` and go through `uri_list.parse`.

**Opening things.** `openUri(uri, parent)` and `openPath(path, open or
show_in_folder, parent)`. Files need `OpenURI.OpenFile` or `OpenDirectory` with
a descriptor, sent with `sendFds` (that part exists). A `file:` URI goes to
`openPath`. Answered by `.open_result`. Then `link` can take a `url`.

**Notifications.** `notify(Notification) !u32` and `closeNotification(id)`, with
a `.notification` event for actions, closing and failure, carrying the
activation token.
- `org.freedesktop.Notifications` first: `Notify` is `susssasa{sv}i` returning
  `u`. Ask `GetCapabilities` first without blocking, hold notifications until it
  answers, and escape the body when the server has `body-markup`.
- Fall back to the portal's `AddNotification` and `RemoveNotification`.

**Keeping the machine awake.** `Window.setInhibit(.{ idle, suspend, logout },
reason)`.
- Wayland idle: `zwp_idle_inhibit_manager_v1`.
- Portal `Inhibit`: 1 is logout, 4 suspend, 8 idle. Release with `Request.Close`.
- Fallback: `org.freedesktop.ScreenSaver.Inhibit` and `UnInhibit`.
- X11 can also use `XScreenSaverSuspend` when libXss is there.

**Parent windows**, so dialogs stay on top of the right window.
- X11: `x11:` and the window id in hex.
- Wayland: `wayland:` and a handle from `zxdg_exporter_v2`, exported in
  `Window.show` and dropped in `dropRole`. Add it to `Globals` and `wl_proto.zig`.

**The rest.** `Window.activateWith(token)`, and an app hook `onOsEvent(event)`
for events the runtime does not use. That hook must not force a repaint for
every pointer motion.

## D.7 Accessibility

Tooltips are descriptions, expandable controls say so, dialogs are modal, and
the new roles map to AT-SPI ones. Still missing:

- Send `announce` and changes in `alert` and `status` nodes to screen readers.
  The queue is `runtime.announcements`; nothing empties it.
- Interfaces: EditableText, `SetCaretOffset`, Selection, Table and TableCell,
  Collection. Orca uses Collection for quick navigation.
- `pos_in_set` and `set_size`, heading levels, and labelled-by and described-by,
  so `formField` ties its caption and problem to its control.
- Bounds ignore scroll offsets. `widget_host.windowRect` has the right maths.
- Real screen coordinates on X11.
- Check that a table's inner row and the unnamed groups do not get in the way.
- Try Orca on a real desktop, not only the C client.

## D.8 Known bugs

1. Wayland lays a window out twice at scale 1.5, and its first scale is a guess.
   Hold the first size in `Window.show` until `preferred_scale` or
   `preferred_buffer_scale` arrives, with a short cap.
2. `src/os/linux/wl_frame.zig` imports `ui/window_icons.zig`. The window layer
   should not reach into the UI. Move the icon paths into `os`.
3. The Escape release is swallowed after a cancelled X11 drag.
4. The accessibility script has no check for a changed window title.
5. Hot reload stand-ins and hooks (B.4 item 11). The vtable needs an entry that
   passes the handle's `*Core` to the guest.
6. `zig build test-vulkan` fails with `FileNotFound`, on old `main` too. It looks
   like the environment. Find out.
7. Many old files fail `zig fmt --check`. Fix them in a commit of their own.

## D.9 Documentation

- README: still mentions wio and "six examples", and names a hook
  `onNativeEvent` that is not called that.
- `src/os/BACKENDS.md`: add everything new in the contract.
- An example, `examples/widgets.zig`, that shows every widget on one page. It is
  also the quickest way to see what looks wrong. Write it early.
- A guide: a first app, state, layout, styling, menus and dialogs, background
  work, testing an app.

---

# Part E: testing and debugging

Starts when part D is written. This is the big pass we agreed on.

## E.1 Look at it

Run `examples/widgets.zig` on a real desktop, in the dark and the light theme, at
scale 1, 1.5 and 2, and at a very small window size. Most layout and colour bugs
show in a minute of looking and in no unit test.

## E.2 Harness tests

One test per claim in C.6, plus:

- a menu near each edge of the window flips or slides to stay inside;
- a list longer than the window scrolls;
- a menu whose button disappears closes and forgets it was open;
- a dialog opened from a menu gets focus, and gives it back to the right place;
- a popup inside a scrolled container follows it;
- a timer that starts itself again does not hold up the frame;
- a sleeping app wakes for a timer, and an idle one draws nothing;
- background work that ends after the window closed is dropped safely;
- out-of-memory at every allocation in `testBuild`, with
  `std.testing.checkAllAllocationFailures`.

## E.3 The desktop suites

`verify_os_x11.sh`, `verify_os_wayland.sh`, `verify_os_dbus.sh`,
`verify_os_csd.sh`, `verify_os_a11y.sh`, and the Python ones for counter,
interact, quick open, motion routing, examples and windows.

- Add a probe flag and a line for each new `os` feature. For D.6 that means modes
  in `dbus_probe.zig` with a fake portal in `verify_os_dbus.sh`.
- They do not depend on each other, so run several at once, but not so many that
  timing checks fail from load.
- The examples suite needs `zig build install examples` first.
- The Wayland drag-out check expects exactly 29 bytes.

## E.4 Rule for flaky checks

Do not rerun until green. Find the cause. The windows check failed now and then
because its test client exited right after `XFlush`; with `XSync` it passed 24
times in a row.

---

# Part F: optimization, last

Not before the code and API are done. Measure first, change one thing, measure
again, and drop what gains nothing. Sections M2, M3 and M8 in part H have the
details on frames, batching, layout, SIMD and benchmarks.

Done so far (released in v0.8.0): text areas, see
`docs/benchmarks.md`. Left there: laying out only the visible lines when a text
opens or its width changes.

New since part H:

1. **A profile flag** in the host: time per frame for events, build, layout, scene,
   upload and submit, with counts of layouts, nodes and batches. Everything else
   here depends on it.
2. **Menus and dividers.** Dragging a divider rebuilds the view for every pointer
   event. Handle at most one per frame, and let the divider change only the size
   of the pane.
3. **Widget state should dirty the scope it is in**, not the root. The path tells
   which scope that is.
4. **Popups** lay out twice when their limit changes. Remember the last limit.
5. **`syncPortalRecords`, `findPath` and `resolveMountByKey`** walk every node.
   Keep a list of portals and a map from path to mount.
6. **`select` and `autocomplete`** build a node for every option. Use the virtual
   list above about 50.
7. **`paletteFor`** walks up the tree for each portal and builds a palette.
   Cache one per theme revision.
8. **Glyphs** are drawn as one rounded rectangle per stroke, each with its own
   transform. Put them in the atlas.
9. **`Looks.prune`** (B.4 item 2).
10. **Property lookup.** `propOf` scans a node's properties. It is called several
    times per key press and per hover, which is fine, but not in painting.

---

# Part G: how to work in this repo

## G.1 Fast loops

- `zig build test-lib` takes 5 to 10 seconds once warm. Use it while writing.
- `zig build check` builds nine programs. Run it before a commit.
- After changing anything a view stages, or an app hook, run `zig build test-hmr`.
- Widgets are generic, so nothing compiles them until something calls them. Add
  every new one to `testBuild` in `src/ui/widgets.zig`.

## G.2 Rules

- Keep probes away from the real desktop: their own display, their own session
  bus, and no inherited `WAYLAND_DISPLAY` or `SWAYSOCK`. A probe once connected
  to the real session because of an inherited variable.
- Commit in pieces. Do not commit `.zig-cache` or `zig-pkg`.
- Every backend function goes into both `wayland.zig` and `x11.zig`.
- System libraries are opened with `dlopen`, never linked.

## G.3 Zig 0.17 traps

- No `std.fs.cwd()`; use `std.Io.Dir.cwd()` and an `io`.
- `bufPrintSentinel`, not `bufPrintZ`. `dupeSentinel`, not `dupeZ`.
- No `**` on arrays; use `@splat`.
- `ArrayList` is unmanaged and starts as `.empty`.
- `@backingInt` and `@fromBackingInt` for enums.
- `@typeInfo(T).@"struct"` has `field_names` and `field_types`.
- A capture may not have the name of a declaration around it.
- `@reduce(.Max, …)` gives wrong answers in Debug builds.

## G.4 Hot reload

The guest works on the host's own staged tree, so widget state works for guests.
`abi_hash` covers the struct layouts. A new app hook or a new kind of value needs
changes in `src/hmr/abi.zig`, `guest.zig` and `host.zig`, and
`src/guest_root.zig` has to mirror what the root exports.

## G.5 The next steps, in one list

1. `zer0.testing` (D.1).
2. `examples/widgets.zig` (D.9), and look at it.
3. Harness tests for the widgets (E.2), and fix what they find.
4. Text (D.2), then layout (D.3).
5. App-level pieces (D.5).
6. Desktop services (D.6).
7. Accessibility (D.7) and the known bugs (D.8).
8. Exit animations (D.4) and the documentation.
9. The big test pass (rest of E).
10. Optimization (F).

Steps 2 and 3 come this early because the widgets are already on `main`.

---

# Part I: what the spec adds, and how the work is split

Written after Don asked (Dec 30) for the whole library to be written up front,
robust and complete even if unoptimized, then pushed to `main`, tested,
released, optimized and released again. Every chapter of `spec/` was checked
against `src/`; the full result, chapter by chapter, is in
`docs/spec-audit.md`. This part lists what the spec asks for that parts D and
F did not already cover, and the order the work is done in.

## I.1 The main finding

The low-level pieces the spec asks for mostly exist and are tested (analytic
springs, tracks, timelines, shared elements, inertia, rubber band, snap, scene
ops, render graph, reactive resources), but `src/app` never wires them, so an
app cannot reach them through `View` or `Ui`. Most of the work below is wiring
and API, not new algorithms.

## I.2 Spec items not in part D

Motion (spec 18, 19, 27, 47):
1. Animate any number (opacity, translate, scale, rotation, size, colour) when
   it changes, with a spring or a tween that keeps velocity when retargeted, and
   follows reduced motion. `View` option plus `Ui.animate`.
2. Timelines from the app, with completion actions, cancelled on unmount.
3. Shared-element transitions with a `transition_key`.
4. Kinetic scrolling, overscroll rubber band, snap points.
5. Drag on any container, release velocity, release to snap points, keyboard
   stops (promote `experimental/motion/gesture_spring.zig`).
6. A phase clock for continuous animation that pauses when hidden.
7. Particles as a view leaf (promote `experimental/motion/particles.zig`).

Input and lists (spec 09, 10, 48):
8. Per-node pointer down, move and up with a local point, per-node keys, stop
   propagation.
9. Pick hover again when content moves under a still pointer.
10. Virtual list v2: estimated then measured heights, anchor kept on insert,
    follow-end for chat, a visible-range callback, a total count for screen
    readers. Virtual grid (promote `experimental/ui/virtual_grid.zig`).
11. Container queries (`adaptive`) with hysteresis.
12. Right-to-left layout and mirroring.

Drawing (spec 13, 15, 16, 17):
13. Canvas v2: paths (fill, stroke, dashes, joins), gradients, images, text,
    a hit shape.
14. Multi-stop and conic gradients; shadow offset, colour and spread;
    continuous corners.
15. Perspective and tilt on a node, with picking that follows.
16. Custom shader materials from the view (stop nulling
    `renderer.custom_materials` in the runtime).
17. Image limits: maximum decoded pixels, cancelling stale decodes, sharing
    requests, cache budgets (with D.5 images).

Text (spec 11, 12, 49):
18. Caret blink (steady under reduced motion), caret affinity, separate anchor
    and active ends, a surrounding-text window for large buffers on Wayland.
19. OpenType features and variable axes on labels.

Authoring, state and async (spec 03, 40, 41, 51):
20. Run post-commit effects (the runtime never calls `flushEffects`).
21. Run `onAction` inside a transaction: a failing action keeps none of its
    writes.
22. `View.scope` gives an owner for `remember` and mount effects.
23. Declarative resources per mount (`reactive/resource.zig` policies), and a
    cancellable `Ui.run` with latest-wins and drop after unmount.
24. One graph for the whole application, so a cell can feed two windows.
25. Readable diagnostics printed on a failed build or commit.

Theme and inclusion (spec 24, 25):
26. Built-in high-contrast palette, reduced transparency, a text scale that is
    separate from icons (200%), density read by widgets, non-colour tokens.
27. Widgets: range slider, sheet, banner, toggle button, radio group with one
    tab stop; toasts pause on hover and focus; active descendant and focus
    options for combobox and dialog; a safe triangle for submenus.
28. Window chrome from the view: drag regions and title-bar controls.

Runtime and tooling (spec 02, 29, 35, 42):
29. Device-loss recovery: recreate the device, pipelines, atlas and textures,
    keep app state.
30. `zig build test-contracts` for `spec/checks/contracts.zig` (12 tests, pass
    today, run by nothing), golden pixel captures on lavapipe through the
    harness, a fault suite, and an external consumer build.
31. Inspector overlay (bounds, tokens, rebuild reason, tracks), pause and step
    time, rebuild reasons (promote `experimental/ui/inspector.zig`).
32. Showcase apps driven by the harness: a gallery of 7,300 items, a document
    editor, a motion lab.

The benchmark workloads and pass numbers from spec 30 and 52 are listed at the
end of `docs/spec-audit.md`; they belong to part F.

## I.3 How the work is split

Eight streams. Each one is written by a helper in its own worktree and branch,
merged into `main` by the lead after `test-lib` and `check` pass. Four run at a
time, because they share `view.zig`, `runtime.zig`, `props.zig` and
`scene_prep.zig`.

| Stream | Covers | Wave |
|---|---|---|
| W1 Harness | D.1, `examples/widgets.zig` from D.9, harness tests for C.6 and E.2, I.30 pixel goldens and contracts step | 1 |
| W2 Desktop services | D.6 (file dialogs, open, notifications, inhibit, parent windows), D.8 item 2 | 1 |
| W3 Text | D.2, I.18, I.19 | 1 |
| W4 Motion | D.4, I.1 to I.7 | 1 |
| W5 Input, layout and lists | D.3, I.8 to I.12 | 2 |
| W6 Drawing and images | D.5 images, I.13 to I.17 | 2 |
| W7 App-level and authoring | rest of D.5, I.20 to I.28 | 2 |
| W8 Accessibility, bugs, runtime, docs | D.7, D.8, I.29, I.31, I.32, D.9 | 2 |

After both waves: push to `main`, then part E in full, fix, push, release
`v0.7.0`; then part F, release `v0.8.0`.

---

# Part H: the earlier plan

What follows was written at the end of the `os-subsystem` work and is kept for
its details. Where it disagrees with the parts above, the parts above are right.
What has changed since:

| Section | Status now |
|---|---|
| 2.1, items 1 and 2 (typed keys quit the app, `SWAYSOCK`) | Fixed |
| 2.1, items 3 and 4 (double layout, guessed scale) | Open, see D.8 |
| 2.2, hiding Wayland windows, `delete_surrounding_text` | Done |
| 2.2, D-Bus descriptors, appearance getters and event | Done |
| 2.2, several windows in one app | Done |
| 2.2, `wl_frame` importing from `ui` | Open, see D.8 |
| M1, release 0.7.0 | Merged; version, changelog and tag are open |
| M2, M3, M8, speed, SIMD, benchmarks | Open, see F |
| M4, accessibility | Partly done, see D.7 |
| M5, appearance, windows, drag source, lazy clipboard, icons, cursors | Done |
| M5, portals | Open, see D.6 |
| M6, Windows and macOS | Open, out of scope for now |
| M7, CI | Open |

## zer0: what landed on `os-subsystem`, and the plan for the rest

Written 2026-12-30 at the end of the `os-subsystem` work. The branch was cut
from `main` at `4adc32d`. This file is the hand-off: section 1 says what is
there today and how to check it, section 2 lists every known bug and limit,
and sections 3 to 10 are the milestones still open, in the order I suggest.
Each milestone names the files to touch and the test that says it is done.

---

### 1. State today

#### 1.1 What the branch did

- **wio is gone.** `src/platform/` (about 16.7k lines of wio and its
  translate-c headers) is deleted, along with the `win32`, `wio_unix_headers`,
  `rc` and `translate_c` dependencies in `build.zig.zon` and the `test-wio`
  step. Nothing in the tree includes a C header any more; every system
  library is opened with `dlopen`.
- **`zer0.os` replaces it** (`src/os/`, about 14k lines). It is a pull-style
  windowing subsystem with three backends chosen at run time: Wayland, X11
  and headless. `ZER0_BACKEND=wayland|x11|headless` overrides the choice.
- Everything that used wio now uses `os`: `src/app/platform.zig` (the app
  host), `src/surface/surface.zig`, `src/hmr/host.zig` and `guest.zig`, the
  probes, every example and `src/tests/platform_input.zig`.
- **One key enum.** `src/core/keys.zig` holds `Key` and `Modifiers`;
  `ui.input_router.KeyCode` is now an alias of `core.keys.Key`, so input no
  longer gets translated between two enums.
- **Frame pacing in the host.** The old fixed 8 ms sleep is gone. Wayland
  uses a mailbox swapchain and the compositor's frame callback
  (`window.requestFrame()` then the `.frame` event); X11 uses FIFO. When
  nothing is dirty the loop blocks in `poll` with no timeout.

#### 1.2 Layout of `src/os/`

| File | What it is |
|---|---|
| `root.zig` | `Platform` and `Window`, the public API. `pump`/`next`, windows, displays, clipboard, theme, power, locales, fd watching, waking from another thread, accessibility. |
| `types.zig` | Every public type: ids, logical and pixel sizes, `Event` and its payloads, `Cursor`, `TextInputState`, `PenEvent`, `Display`, `Theme`, `WindowOptions`, `ClickTracker`, the `Access*` types. |
| `queue.zig` | The event queue. Coalesces motion, resize, relative motion, frame and modifier events; owns a payload arena. |
| `BACKENDS.md` | The contract a backend must meet. Read it before writing the Windows or macOS backend. |
| `linux/sys.zig` | `nowNs`, `poll`, pipes, `eventfd` waker, `dlopen` wrapper, env. |
| `linux/keymap.zig` | evdev and keysym to `Key`, keysym to codepoint. |
| `linux/system.zig` | Theme, accent, contrast and reduce-motion from the XDG portal; power from sysfs; locales. |
| `linux/wayland.zig`, `wl_proto.zig` | The Wayland backend. Protocol tables are generated at compile time; requests go through `wl_proxy_marshal_array_flags`, events through `wl_proxy_add_dispatcher`. |
| `linux/wl_cursor.zig` | Cursor themes and `cursor-shape-v1`. |
| `linux/wl_frame.zig`, `wl_frame_font.zig` | The fallback window frame drawn by zer0 itself (subsurfaces, `wl_shm`, a small SIMD rasterizer and a built-in vector font) for compositors without `xdg-decoration`. See `docs/csd-frame.png`. |
| `linux/x11.zig`, `x11_abi.zig`, `x11_clip.zig`, `x11_display.zig` | The X11 backend on Xlib through `dlopen`: XI2 input, XIM, INCR clipboard, XDND v5, RandR 1.5, live `Xft.dpi`. `x11_abi.zig` has hand-written struct layouts with size and offset tests. |
| `linux/dbus.zig` | A native D-Bus client: wire codec, SASL EXTERNAL, method calls, signals, and a small server API. |
| `linux/atspi.zig`, `atspi_proto.zig` | The AT-SPI2 bridge, built on the D-Bus client. |

#### 1.3 Numbers at the hand-off commit

All of these ran green on the merged branch before the push:

| Check | Result |
|---|---|
| `zig build test-lib` | 479 passed, 0 failed (409 when the branch started) |
| `zig build check`, `zig build examples` | clean |
| `scripts/verify_os_x11.sh` | 46 PASS |
| `scripts/verify_os_wayland.sh` | 31 PASS |
| `scripts/verify_os_dbus.sh` | 36 PASS |
| `scripts/verify_os_csd.sh` | 45 PASS |
| `scripts/verify_os_a11y.sh` | 62 PASS |
| `scripts/verify_counter_x11.py` | 10 PASS |
| `scripts/verify_motion_routing_x11.py` | 1 PASS |
| `scripts/verify_interact_x11.py` | 10 PASS (one run failed once and passed on rerun) |
| `scripts/verify_quick_open_x11.py` | 10 PASS |
| `scripts/verify_examples_x11.py` | 6 PASS |
| `zig build test-hmr` | 4 checks PASS, 0 leaks |
| `zig build test-platform` (X11) | PASS |
| every example with `--smoke` | presents 3 frames on X11; nine also checked on headless sway |

#### 1.4 How to set up a machine to run all of that

The sandbox I used blocked ziglang.org and codeberg.org, so:

- **Zig 0.17.1** came from the PyPI wheel: `pip download ziglang==0.17.1`,
  unzip it, and put `ziglang/zig` on `PATH`.
- **Dependencies** were cloned with git and added with `zig fetch <dir>`
  because `zig fetch <url>` failed through the proxy. Tarball dependencies
  sometimes kept their top-level folder; rename the folder in the package
  cache to the hash `build.zig.zon` expects and move its contents up.
- **Linux packages** for the test beds: `xvfb xdotool xclip openbox sway
  weston wtype wl-clipboard dbus at-spi2-core mesa-vulkan-drivers` (for
  lavapipe), plus a C compiler for the two small C test clients.
- **Vulkan without a GPU:** `VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.x86_64.json`
  (some distros name it `lvp_icd.x86_64.json`; the scripts look for both).
- **Headless sway:** `WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1
  WLR_RENDERER=pixman sway`. It has a seat, the clipboard, `text-input-v3`,
  fractional scale, `cursor-shape` and `xdg-decoration`, which makes it the
  best Wayland test bed. Unset `SWAYSOCK` before running
  `verify_os_wayland.sh` (see 2.1).
- **Weston headless** has no seat and no `xdg-decoration`; it is what
  `verify_os_csd.sh` uses to force the fallback frame.

Zig 0.17 notes that bit me, so you don't trip on them: there is no
`std.fs.cwd()`; `bufPrintZ` is now `bufPrintSentinel`; `**` on arrays is gone
(use `@splat`); `ArrayList` is unmanaged; `RTLD` has no `.LOCAL`; and
`@reduce(.Max, …)` gives wrong answers in Debug builds, so avoid it or test
in ReleaseSafe.

#### 1.5 Reference clones and their licences

I studied these while writing `os`. Ideas were borrowed; no code was copied.

| Library | Licence | What it was useful for |
|---|---|---|
| rune (anomalyco/rune) | MIT | win32 and objc bindings worth reading for M6 |
| gooey (duanebester/gooey) | MIT | Zig UI, macOS Metal path, its benchmark harness |
| zgx (zeronsh/zgx) | MIT | Zig GPU layer, batching ideas |
| gpui (zed-industries/gpui) | Apache-2.0 | scene batching, platform traits, the a11y plan |
| SDL3 | zlib | event queue design, backend split, Windows and macOS details |

---

### 2. Known bugs and limits

None of these are fixed. Each is small enough to pick up on its own.

#### 2.1 Bugs

1. **Any key quits on Wayland when typed through a virtual keyboard.**
   `escape_quits` in `src/app/platform.zig` checks `k.physical == .escape`.
   `wtype` sends every key on the same physical code, so tests that type text
   can quit the app. Fix: check `k.logical == .escape` (fall back to physical
   only when logical is `.unknown`). Test: type "abc" with wtype into the
   counter example and assert it keeps running.
2. **`verify_os_wayland.sh` breaks when `SWAYSOCK` is already set**, because
   `swaymsg` then talks to the wrong compositor. Fix: `unset SWAYSOCK` at the
   top of the script and export the one for the sway it starts.
3. **Two resize events at scale 1.5 on sway.** The first configure comes
   before the fractional scale, so the window is laid out twice. Fix: hold
   the first `resized` until `wp_fractional_scale_v1.preferred_scale` or the
   first `wl_surface.preferred_buffer_scale` has arrived, with a short cap.
4. **The first frame's scale on Wayland is a guess** (the output's integer
   scale). Same fix as 3.

#### 2.2 Gaps in what `os` supports

- Wayland: `Window.setVisible(false)` is unsupported (xdg-shell has no hide;
  the usual answer is to destroy and recreate the role). `text-input-v3`
  `delete_surrounding_text` is received but dropped; it needs a new
  `Event.data.delete_surrounding` and handling in `runtime`.
- X11: smooth scroll, touch and pen through XI2 are written but were never
  checked against real devices. On-the-spot XIM is unverified. No real window
  manager was tested beyond openbox.
- Fallback frame: never tried on mutter; the shadow margins outside the window
  geometry are only unit-tested. `os/linux/wl_frame.zig` imports
  `ui/window_icons`, which is a layering wart (the os layer should not reach
  into ui). Move the icon paths into `os` or pass them in.
- D-Bus: no fd passing (`SCM_RIGHTS`), so portals that hand back fds (file
  chooser with `--fd`, screencast) won't work yet. TCP transports are skipped.
- Accent colour, high contrast and reduce-motion are read only through
  `plat.system`; there is no public getter on `Platform` and no event when
  they change.
- Multi-window: `os` supports many windows, but `app.runWindow` drives one.
  The accessibility bridge publishes one window and does not republish the
  title when it changes.

#### 2.3 Repo hygiene

- `zig build test-vulkan` fails with `error: FileNotFound` after
  `B_move_updates_old_and_new`. It fails the same way on `main` at `4adc32d`,
  so it is an environment problem, not this branch.
- Many files outside this branch's changes fail `zig fmt --check`. I only
  formatted files I touched. A one-off `zig fmt src examples build.zig`
  commit on its own would clear it.

---

### 3. M1: Release 0.7.0 (needs you)

This is yours because it publishes and merges to `main`.

1. Open the PR `os-subsystem` → `main`:
   https://github.com/Addonay/zer0/pull/new/os-subsystem. Suggested title
   "Replace wio with zer0.os". A description is in 3.1.
2. Fix 2.1 item 1 (the escape check) before merging; it is a one-liner and
   tests that type text depend on it.
3. Bump `.version` in `build.zig.zon` from `0.6.0` to `0.7.0`.
4. Add `CHANGELOG.md` with the 0.7.0 entry (draft in 3.2).
5. Tag `v0.7.0` on the merge commit and make the GitHub release from the
   changelog entry.

**Done when:** the PR is merged, `v0.7.0` is tagged, and CI (M7) is green on
the tag.

#### 3.1 PR description draft

> Before: windows, input, clipboard and displays came from wio, which pulled
> in translate-c, C headers and about 16.7k lines of vendored code.
>
> After: zer0 has its own windowing layer, `zer0.os`, with Wayland, X11 and
> headless backends loaded at run time with `dlopen`. It adds a native D-Bus
> client, portal theme settings, an AT-SPI2 accessibility bridge, a fallback
> window frame for compositors without server-side decorations, and frame
> pacing from the compositor.
>
> How: `src/os/` is new; every caller of wio was moved to it; wio and its
> dependencies are deleted. 479 library tests pass, plus the X11, Wayland,
> D-Bus, frame and accessibility scripts listed in `docs/PLAN.md`.

#### 3.2 Changelog draft

```
### 0.7.0

#### Added
- zer0.os: native windowing with Wayland, X11 and headless backends
  (ZER0_BACKEND overrides the choice).
- Wayland: xdg-decoration with a zer0-drawn fallback frame, fractional
  scale, cursor-shape, text-input-v3, frame-callback pacing.
- X11: XI2 input, XIM, INCR clipboard, XDND v5 drag and drop, RandR 1.5
  displays, live Xft.dpi.
- Native D-Bus client; theme, accent, contrast and reduce-motion from the
  XDG desktop portal.
- AT-SPI2 accessibility bridge.
- core.keys.Key shared by the os layer and the input router.

#### Changed
- The app host paces frames from the compositor instead of sleeping 8 ms.

#### Removed
- wio and its dependencies (win32, wio_unix_headers, rc, translate_c).
- The root `platform` facade; use `zer0.os`.
```

---

### 4. M2: Speed fixes

Don's December 26 session found three problems: frames that are prepared and
then thrown away, no draw batching, and full relayouts. Here is where each
one lives and what to do. **Profile before and after each change** (see
4.4), and land them one at a time.

#### 4.1 Thrown-away frames

Where: `src/app/platform.zig`, the block that starts at
`const active = runtime.needs_paint or …` (around line 450).

- The loop prepares a frame **before** it acquires a swapchain image. When
  the acquired extent differs from the one prepared for (any live resize),
  `runtime.discardCandidate()` throws the whole prepared frame away and
  prepares a second one. Fix: during a resize, read the extent the swapchain
  will give (`surface.currentExtent()` or the last configure) before
  preparing, and only fall back to discard-and-redo when it still differs.
  Count it: `runtime.stats.extent_mismatches` should stay near 0 while
  dragging a window edge.
- `active` is true whenever `runtime.motions.needsFrame()` is true, even if
  the motion moved nothing visible this frame (finished springs that have not
  been reaped, off-screen nodes). Fix: have `motions` report whether any
  value changed by more than half a device pixel, and reap finished motions
  in the same pass.
- `options.frame_limit != null` forces a frame every loop. That is fine for
  `--smoke` but make sure nothing else sets it.
- `runtime.needs_paint` is set by several paths that only changed hover or
  cursor state. Audit the setters in `src/app/runtime.zig` and make each one
  mark the smallest dirty mask (the `ui.invalidation` masks already exist).

**Done when:** an idle app presents 0 frames per second (it does today, keep
it), a hover over a button presents exactly the frames its transition needs,
and `extent_mismatches` is 0 during an interactive resize on sway and X11.

#### 4.2 Draw batching

Where: `src/renderer/gpu_renderer.zig` (`prepareSnapshot` at about line 959,
`executePass` further down) and `src/scene/batcher.zig`.

Today `executePass` walks `prepared.passes` and issues a draw per op, with a
comment that each draw takes up to two descriptor sets. `stats.batches_emitted`
counts packets, and the test "batches quads, isolates opacity groups" shows
some merging exists. `src/scene/batcher.zig` only merges **adjacent** ops
with the same `(pipeline, target, texture, blend, clip)` key, in strict
painter order, so a label on a button (quad, glyphs, quad, glyphs…) breaks the
batch at every op.

Plan, following gpui's scene and zgx's renderer:

1. Reorder primitives inside each layer by (pipeline, texture or atlas
   page, clip), moving an op past another only when their bounds do not
   overlap. gpui batches by kind within a z-range and splits only on
   overlap; the batcher already has the bounds it needs for that test.
2. Put all quads, all glyphs and all image draws of a batch into one
   instance buffer each and issue one instanced draw per batch.
3. Bind the glyph atlas and image atlas once per pass; use a texture array
   or bindless indexing so a new atlas page does not split the batch.
4. Move clip rects into the instance data (a clip index into a storage
   buffer) instead of changing the scissor per draw.
5. Keep opacity groups as the only forced split.

6. Use damage for presentation. `src/scene/damage.zig` already computes a
   recompute rect and a present rect; pass the present rect to
   `VK_KHR_incremental_present` and to `wl_surface.damage_buffer`, and keep
   the previous image (`preserved` swapchain or a copy) so a blinking caret
   repaints a few hundred pixels instead of the whole window.

**Done when:** the editor example at 1080p draws under 20 batches per frame
(log `batches_emitted` per frame with `--trace`), a caret blink presents
only its damage rect, and pixels match the current output in the existing
renderer tests (`src/scene/cpu_oracle.zig` is the reference).

#### 4.3 Full relayouts

Where: `src/ui/zafi_bridge.zig` `computeLayout` (about line 426) and its
caller in `runtime.prepareFrame`.

`computeLayout` already skips when nothing changed, but when anything at all
changed it re-runs `compute_layout` from the root and then walks **every**
live node in `tree.hot` to copy rects back.

1. Track which nodes' layout inputs changed (style, text measure, child list)
   during `sync`, and mark only those and their ancestors dirty in the zafi
   tree. Check whether zafi (taffy-style) supports partial recompute with a
   cache per node; taffy does, through its layout cache, so expose that.
2. Paint-only changes (colour, opacity, transform, hover) must not reach
   `computeLayout` at all. The invalidation masks in `ui/invalidation.zig`
   can tell them apart; make `sync` return `changed = false` for them.
3. Copy rects back only for nodes whose layout changed (zafi can report
   that), not for all of `tree.hot`.
4. Text measurement: cache shaped runs by (string hash, font, size, width
   constraint) so a relayout does not reshape unchanged text.

**Done when:** typing a character in the editor example re-lays out only the
edited line's ancestors (add a counter of nodes laid out to `stats`), and a
hover never increments `layout_runs`.

#### 4.4 How to measure

Add a `--profile` flag to the host that prints, per frame, the time spent in
event handling, rebuild, layout, scene prep, upload and submit, plus
`layout_runs`, nodes laid out, batches and bytes uploaded. Use it on
`examples/editor.zig`, `node-editor.zig` and `liquid-glass.zig` at 1080p.
This is a profiling tool, not the benchmark suite (M8), so it is fine to do
now.

---

### 5. M3: SIMD

Don asked for SIMD where it pays. Profile first (4.4) and only vectorise what
shows up. `@Vector` is used today in `images/swizzle.zig`, the shader helpers
and `os/linux/wl_frame.zig`.

Candidates, roughly in the order I expect them to matter:

1. **Glyph rasterisation and atlas upload.** Coverage accumulation and the
   8-bit to sRGB/premultiplied conversion when copying into the atlas are
   classic SIMD loops. `src/renderer/text_system.zig` and
   `src/renderer/atlas.zig`.
2. **Colour conversion.** sRGB ↔ linear and premultiply for images and
   gradients; extend `src/images/swizzle.zig` and
   `src/scene/color_space.zig`.
3. **Transforms and clips.** Applying a 2×3 transform and clip to many rects
   in `src/scene/transform_tree.zig` and `clip_tree.zig`: process 4 or 8
   rects at a time in
   structure-of-arrays form.
4. **Hit testing.** Point-in-rect over many nodes in
   `src/scene/picking.zig`: SoA rects and a vector compare, then pick the
   topmost hit.
5. **Layout.** Mostly branchy; only flex distribution over many children is
   worth trying.

Rules: write a scalar version first and keep it as the test oracle; pick
vector width with `std.simd.suggestVectorLength`; avoid `@reduce(.Max)` in
Debug (1.4); add a unit test that compares SIMD and scalar output on random
input for each kernel.

**Done when:** each kernel has an oracle test and shows a measured gain in
the `--profile` numbers; anything without a gain is reverted.

---

### 6. M4: Finish accessibility

What exists: an AT-SPI2 bridge (`os/linux/atspi.zig`) that publishes the
widget tree from `runtime.accessNodes`, with roles, names, values, states,
actions (press, focus, increment and decrement), Component (extents,
contains, grab focus) and Text for inputs. `verify_os_a11y.sh` checks it with
a C client and the accessibility probe.

Still to do:

1. **Coordinates.** X11 reports logical points and Wayland reports
   window-relative points. AT-SPI expects screen pixels where the platform
   can know them. On X11 use `XTranslateCoordinates` and the scale; on
   Wayland, screen coordinates are not available, so report window-relative
   with `ATSPI_COORD_TYPE_WINDOW` and say so in the docs.
2. **More interfaces:** EditableText (insert, delete, cut, paste for inputs),
   Selection (lists, tabs, menus), Table and TableCell (data grids),
   Collection (Orca uses it for fast navigation; without it Orca falls back
   to walking the tree).
3. **Semantic model** in `ui`: expanded and collapsed, `pos_in_set` and
   `set_size`, descriptions, `labelled-by` and `described-by` relations,
   headings with levels, and live regions (polite and assertive
   announcements through `Object:announcement` or a live-region attribute).
4. **Windows:** publish every window, update the title on `setTitle`, and
   emit `window:activate` and `deactivate`.
5. **Orca check.** Run Orca against the counter and editor examples on a real
   desktop, not just the C client, and fix what it trips on.
6. **Windows and macOS** (with M6): UI Automation and NSAccessibility. The
   `Access*` types in `os/types.zig` were written so a backend only has to
   map them; gpui's `accesskit` plan is a good reference for the mapping.

**Done when:** `verify_os_a11y.sh` covers the new interfaces, and Orca reads
and operates every widget in the editor example.

---

### 7. M5: API polish

Each item is small and independent.

- `Platform.accentColor()`, `Platform.highContrast()`,
  `Platform.reduceMotion()`, and an `.appearance_changed` event fired from the
  portal's `SettingChanged` signal (it already arrives in
  `linux/system.zig`).
- Multi-window `app.runWindows` (or let `runWindow` accept a list), routing
  each `Event.window` to its own runtime.
- Drag source (`Window.startDrag(items)`): XDND source on X11 and
  `wl_data_source` with `start_drag` on Wayland. Receiving drops works today.
- Lazy clipboard provider: let `setClipboard` take a callback so large or
  many-format payloads are produced only when another app pastes.
- Portals over D-Bus: file open and save dialogs, notifications, idle and
  sleep inhibit, open URI. File dialogs need fd passing (2.2).
- Window icon (`_NET_WM_ICON` on X11, `xdg-toplevel-icon-v1` on Wayland) and
  custom cursors from pixels.
- `delete_surrounding_text` and `setVisible` on Wayland (2.2).
- The escape check (2.1 item 1) and the `wl_frame` → `ui` import (2.2).

**Done when:** each item has a probe flag and a line in the matching
`verify_os_*.sh`.

---

### 8. M6: Windows and macOS

zer0 can only render on Linux today. This was already true with wio: the gpu
package's `NativeSurface` has only `wayland` and `x11`, so wio's Windows and
macOS code could open a window but never draw into it. Two parts are needed
per platform.

#### 8.1 The gpu side

- Windows: add `win32: { hinstance, hwnd }` to the gpu package's
  `NativeSurface` and create the surface with `VK_KHR_win32_surface`
  (`vkCreateWin32SurfaceKHR`).
- macOS: either Vulkan through MoltenVK with `VK_EXT_metal_surface` (a
  `CAMetalLayer` on the window's view), or a Metal backend in the gpu
  package. MoltenVK is the shorter road; `docs/gpu-parity.md` and
  `docs/gpu-gemini.md` already discuss the backend options.
- Load `vulkan-1.dll` and `libMoltenVK.dylib` at run time, as Linux does.

#### 8.2 The os side

Follow `src/os/BACKENDS.md` exactly: every backend implements the same
functions, returns the same events and passes the same probe checks.

- **Windows** (`src/os/windows/`): a window class and `WndProc` that feeds
  the event queue; `WM_POINTER*` for pen and touch; raw input for relative
  motion; IME through `WM_IME_*` and `ImmSetCompositionWindow`; clipboard
  with `OpenClipboard` and delayed rendering; per-monitor DPI v2;
  `DwmExtendFrameIntoClientArea` for custom title bars; the waker as an event
  object in `MsgWaitForMultipleObjectsEx`.
- **macOS** (`src/os/macos/`): `NSApplication`, `NSWindow` and an `NSView`
  subclass made at run time through the objc runtime (no headers);
  `NSTextInputClient` for IME; `NSPasteboard`; `NSScreen` for displays;
  `CVDisplayLink` or `CADisplayLink` for frame pacing; the waker as a
  `CFRunLoopSource`.
- References: wio at `4adc32d` (`src/platform/` on `main`) has working
  window and input code for both; rune's `rune-win32` and `rune-objc` show a
  header-free binding style that fits zer0; SDL3's `video/windows` and
  `video/cocoa` cover the hard corners (DPI, IME, fullscreen spaces).

**Done when:** every example runs with `--smoke` on Windows 11 and macOS 14,
and the probe checks in a `verify_os_windows` and `verify_os_macos` script
pass.

---

### 9. M7: CI

Add `.github/workflows/ci.yml`:

- Job `lib`: install Zig 0.17.1 (from the official tarball on CI; PyPI if
  that is blocked), run `zig build check`, `zig build test-lib` and
  `zig fmt --check` on the files the PR changes.
- Job `linux-x11`: install the packages in 1.4, run `verify_os_x11.sh`,
  `verify_os_dbus.sh`, `verify_os_a11y.sh` and the Python X11 scripts under
  Xvfb with lavapipe.
- Job `linux-wayland`: run `verify_os_wayland.sh` under headless sway and
  `verify_os_csd.sh` under headless weston.
- Job `hmr`: `zig build test-hmr`.
- Later, jobs for Windows and macOS once M6 lands.

Cache the Zig package directory between runs. Keep the scripts' output as
artifacts so a failure shows which check broke.

**Done when:** a PR to `main` shows all jobs green.

---

### 10. M8: Benchmarks (last)

Don asked for benchmarks only once the library is complete, so this comes
after M2 to M6. Plan:

1. **Workloads**, each written once per library as close to identical as
   their APIs allow:
   - idle window (CPU and wakeups per second; should be 0 frames);
   - a list of 10,000 rows scrolling at 60 px per frame;
   - 1,000 animated rectangles;
   - a text editor buffer of 5,000 lines, typing one character per frame;
   - resize from 800×600 to 1920×1080 and back over 2 seconds;
   - startup to first presented frame;
   - binary size and resident memory after startup.
2. **Libraries:** zer0, gooey, gpui, zgx and rune. SDL3 is not a UI library,
   so compare against it only for the os layer: event latency (input to
   event delivered) and clipboard round trip.
3. **Method:** same machine, release builds, vsync off where possible,
   30 seconds per run after a 5 second warm-up, 5 runs, report median and
   p99 frame time. Record CPU, GPU, driver, compositor and the exact commit
   of each library. Write the harness under `bench/` so others can rerun it.
4. **Report:** a table per workload in `docs/benchmarks.md`, with the raw
   numbers kept in `bench/results/`.

**Done when:** the report exists and each number can be reproduced with one
command.

---

### 11. Suggested order

1. M1 with the escape fix (merge and release what works).
2. M7 (CI), so every later change is checked.
3. M2 (speed), measuring with 4.4.
4. M3 (SIMD), only where M2's profile points.
5. M5 and M4 together (many small items).
6. M6 (Windows, then macOS).
7. M8 (benchmarks).

---

# Part J: what each unmerged branch holds, and how to merge them

All five branches are pushed to `origin` and start from `main` at `778cf58`.
Each one passed `zig build test-lib` and `zig build check` at every commit on
its own. None of them has been merged with the others yet, so the combination
is untested.

## J.1 `w5-layout`: input, layout and lists (D.3, I.8 to I.12)

10 commits, about 4,400 lines added.

- **Grid layout**: `View.grid` with px, fr, auto, minmax and repeat tracks,
  placement and spans (`src/ui/grid.zig`, passed through
  `src/ui/zafi_bridge.zig`).
- **Scrollbars you can drag**, track paging, auto-hide, paging keys, smooth
  wheel scrolling and touch scrolling (`src/app/scrollbars.zig`,
  `src/app/input_host.zig`).
- **Sticky children**: `ContainerOptions.sticky` keeps a header at the top of
  its scroll area (`src/app/sticky.zig`).
- **Per-node pointer and key handlers** with capture, stop and prevent, and
  hover picked again when content moves under a still pointer
  (`src/ui/node_input.zig`, `src/app/input_host.zig`).
- **Virtual list v2**: measured rows, kept scroll anchor, `follow_end`,
  visible-range callback, set size for screen readers, `scrollToIndex`
  (`src/app/virtual_host.zig`).
- **`View.virtualGrid`**: a two-way scrolling grid that builds only the cells
  near the view (promoted from `src/experimental/ui/virtual_grid.zig`).
- **`View.adaptive`**: container queries with hysteresis (`src/app/adaptive.zig`).
- **Right to left**: window direction (`setDirection`), mirrored arrow keys
  and pointing glyphs.
- **Keyboard context menus** (Menu key, Shift+F10), link and text cursors,
  auto-scroll while dragging out of a text area or list.
- Tests: `src/tests/layout.zig` (about 935 lines). Gallery additions in
  `examples/widgets.zig`.

## J.2 `w6-drawing`: drawing and images (D.5 images, I.13 to I.17)

8 commits, about 5,000 lines added.

- **Renderer**: rotated and tilted shapes are drawn in their own frame (they
  used to be drawn as their upright bounding box); glyph strokes are rotated
  bars again instead of rows of dots (`src/renderer/gpu_renderer.zig`,
  `src/renderer/shaders/ui.zig`).
- **Images**: `View.image(key, source, opts)` with decoding in the
  background and a per-window cache (`src/app/image_cache.zig`,
  `src/ui/image_source.zig`). Pictures loaded before the swapchain exists
  are uploaded for its colour space.
- **Drawing**: multi-stop and conic gradients, layered and inset shadows,
  squircle corners, perspective tilt.
- **Canvas v2**: paths, gradient paints, strokes with caps, joins and dashes,
  images, text, transforms, clips and hit shapes (`src/ui/custom_paint.zig`,
  `src/app/canvas_host.zig`, `src/scene/path.zig`).
- **Custom shader materials** from the view: `registerMaterial` and
  `View.material` (`src/app/materials.zig`).
- `examples/drawing.zig`, and seven new goldens: canvas, fills, glass,
  images, foil material, rotated shapes, tilt. Tests in
  `src/tests/drawing.zig`, `drawing_goldens.zig` and `images.zig`.

## J.3 `w7-app`: authoring, state and async (D.5, I.20 to I.25)

12 commits, about 4,700 lines added and 1,700 removed (experimental code
promoted or replaced).

- **App hooks run as one transaction**, and effects run after commit.
- **Owners**: `View.owner`, `View.component`, `remember` and mount hooks
  (`src/ui/owner.zig`).
- **Cancellable background work**: `Ui.spawn`, `Task.checkpoint`,
  latest-wins keys, `cancel`, `cancelKey`, `isRunning`
  (`src/reactive/task.zig`).
- **Declarative resources per mount**: `Owner.resource` and `View.resource`.
- **One reactive graph per `Application`**, so a cell can feed two windows.
- **Readable diagnostics** for failed builds, and `zer0.debug.rebuilds`
  (`src/app/debug.zig`).
- **Commands** with shortcuts, command menu items and a command palette
  (`src/ui/commands.zig`).
- **Forms**: `reactive/form.zig` promoted, plus `Form(Values)`.
- **Settings**: loaded from the XDG config directory, saved after a pause
  (`src/app/settings.zig`).
- **Undo history** for app state with Ctrl+Z and Ctrl+Shift+Z commands.
- `src/experimental/reactive/` gone through: what is good is promoted, what
  is replaced is deleted.
- Tests: `src/tests/authoring.zig` (about 880 lines).

## J.4 `w8-a11y`: accessibility, bugs, runtime, tooling (D.7, D.8, I.29 to I.31)

10 commits, about 3,600 lines added. **This helper was stopped by Don's stop
before it sent its final report**, so its last checks (the desktop scripts at
the end of its brief) may not have run. Its commits are clean.

- **Accessibility**: relations (labelled-by, described-by), set positions,
  live regions and announcements, active descendant, bounds that include
  scrolling, text requests; AT-SPI EditableText, Selection, Table, TableCell
  and Collection (`src/os/linux/atspi.zig`, `src/app/access_host.zig`,
  `src/ui/accessibility_bridge.zig`). The check script covers windows, title
  changes, X11 screen coordinates, relations, editing, tables, selection and
  collection.
- **Bugs**: Wayland lays a window out once at the right scale on fractional
  outputs (D.8.1); Escape after a cancelled X11 drag (D.8.3); `test-vulkan`
  finds fonts where the text system looks (D.8.6); window title check (D.8.4).
- **Hot reload**: `onStart` and `onOsEvent` for guests; `Ui`, `TimerId` and
  `Application` stand-ins (B.4 item 11).
- **Device-loss recovery**: rebuild device, swapchain, pipelines, atlas and
  textures, keep app state (`src/app/device_host.zig`).
- **Inspector overlay** with pause and step, and `--profile` per-frame
  timings (`src/app/inspector_host.zig`, `src/app/profile.zig`). This is the
  F.1 profile flag that Part F depends on.
- **Fault suite**: windows closed, input and background work in random
  orders (`src/tests/faults.zig`).

## J.5 `w9-widgets`: widgets, theme and window chrome (I.26 to I.28, I.32)

12 commits, about 4,700 lines added and 2,000 removed.

- **New widgets**: toggle button, radio group with one tab stop, banner,
  avatar, card, empty state, breadcrumb, pagination, stepper, progress ring,
  sheet, range slider with two thumbs, tab lists sharing one tab stop.
- **Behaviour**: toasts hold their time while hovered or focused and take a
  second button; dialog focus options; combobox highlight kept apart from
  the choice; submenu aim (safe triangle).
- **Tables and lists**: several rows at once (Ctrl and Shift) in lists, trees
  and tables; resizable and reorderable table columns; striped rows with
  their own colour.
- **Drag and drop inside a window**: drop zones, a drop line, keys.
- **Theme**: an app's own tokens (`defineTokens`, `token`), metrics that
  widgets read, density, high contrast, solid surfaces instead of glass
  (reduced transparency), text scale (`src/app/theme_host.zig`,
  `src/ui/style_tokens.zig`).
- **Window chrome from the view**: drag regions, title-bar controls, resize
  edges; `examples/titlebar.zig` rewritten to use it.
- `src/experimental/ui/`: the widget models the built-in widgets replace are
  deleted (menu, tooltip, toast, tree, table, tabs, dialog, control state).
- **`examples/gallery.zig`**: 7,300 pictures in a virtual list, with search,
  a shape filter, Ctrl and Shift choice and a details sheet. It is also a
  benchmark workload for Part F.
- Tests: `src/tests/w9_widgets.zig` (about 1,240 lines).

## J.6 How to merge them

Merge in this order, running `zig build test-lib` and `zig build check`
after each:

1. `w7-app` first. It touches the runtime's action and build paths, which
   the others build on, and removes experimental files.
2. `w5-layout`. It touches input and layout paths in `runtime.zig`,
   `scene_prep.zig`, `view.zig` and `widgets.zig`.
3. `w9-widgets`. Largest overlap with `w5` in `widgets.zig`,
   `widget_host.zig` and `examples/widgets.zig`; both add to the gallery and
   to `testBuild`.
4. `w6-drawing`. Overlaps mostly in `scene_prep.zig` and the renderer.
5. `w8-a11y` last. Touches `atspi.zig`, `application.zig` and the hot-reload
   files that `w7` also touched (`src/guest_root.zig`).

What to expect:

- **`build.zig`**: lists of examples and test steps. Keep every entry.
- **`src/root.zig`**: test imports. Keep every line.
- **`src/ui/props.zig`**: no number clashes, because each stream used its
  own range (see 0.4). Keep both sides. The `dirtyMask` switch may need
  both sides' cases.
- **`src/ui/view.zig`**: new fields in `ContainerOptions`, `LabelOptions` and
  `InteractiveActions` from several branches. Keep all fields; where two
  branches each added a line at the end of the same function, keep both
  lines in that function.
- **`src/app/runtime.zig`**: new fields, init and deinit lines, calls in
  `prepareFrame`, `handlePointer` and `handleKey`. Watch the pointer and
  wheel paths: `w5` adds per-node handlers and scrollbars, `w4` (on main)
  added drag and kinetic scrolling, `w3` (on main) added text-area wheel
  scrolling. The order that works: text area first, then per-node handlers
  that stop propagation, then motion (drag and kinetic), then scrollbars,
  then the scroll chain.
- **`src/ui/widgets.zig` and `examples/widgets.zig`**: `w5` and `w9` both add
  sections. Keep both.
- **`src/experimental/root.zig`**: `w5`, `w7` and `w9` each remove exports.
  Remove all the ones any branch removed.
- **`src/guest_root.zig`**: `w7` and `w8` both add stand-ins. Keep both.
- After each merge, also run `zig build test-hmr` and, with
  `VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.x86_64.json`,
  `zig build test-goldens`. If a golden changes because another branch
  changed the renderer (`w6`), look at the `.diff.png` before rewriting it.

When wave 1 merged, `ui_handle.zig` needed a closing brace put back by hand
after a "keep both" (a function's tail was in the common part). Look for that
kind of break first when a merge fails to compile.

---

# Part K: problems the helpers reported, by area

Collected from the wave 1 reports in full. The wave 2 helpers (`w5`, `w6`,
`w7`, `w9`) finished, but their reports were not folded in before the stop,
and `w8` was stopped before reporting; read each branch's commit messages and
tests for its details.

## K.1 Text (on main)

- Variable font axes: only `wght`, `ital` and `slnt` reach the font (cozmic
  exposes no other axes). Other axes are accepted and do nothing.
- Rich labels are re-shaped on every update (`configMatches` gives up on
  styled runs). For Part F.
- Not done: auto-scroll while dragging outside a text area (done in `w5`),
  link cursor (done in `w5`), multi-line state for screen readers (done in
  `w8`), re-basing the input-method composition when the text changes under
  it.
- During composition the caret sits at the end of the composed text; the
  input method's own cursor inside it is ignored.
- Selectable labels and link paragraphs take presses, so a click on them no
  longer reaches a clickable row around them.
- `textField` now turns pasted line breaks into spaces.
- The X11 primary selection was not checked with xclip.

## K.2 Motion (on main)

- Keyframes work in timeline steps only, not in enter or exit (properties
  cannot hold slices).
- Kinetic scrolling only for touchpad finger scrolls that end with a stop
  event. Whether X11 and Wayland report the finger source on real hardware is
  unchecked. Smooth wheel scrolling and touch drag are in `w5`.
- Shared elements fly only when the old node goes away in the same build the
  new one appears; the offset maths assumes ancestors only translate; the old
  node is a picture, not live; it draws above popups while flying.
- Exits: canvas paths are not replayed; glyphs reuse atlas positions, so an
  atlas eviction during an exit could garble text; a child leaving alone is
  drawn over its parent's later children; the modal scrim disappears at once.
- Layout glides compare parent-relative rectangles; scaling stretches text;
  size animation only for pixel sizes.
- Drag: at most 8 stops; release with no stops clamps without inertia.
- Speed (Part F): exit and shared paint is copied every frame, track lookups
  are linear, a pending `Ui.animate` sends every node through `nodeBegin`.

## K.3 Desktop services (on main)

- Links and files open with `xdg-open` when there is no portal (since 0.8.0).
- Wayland idle inhibitor checked at the protocol level only.
- `XScreenSaverSuspend` is called but its effect cannot be checked here.
- Nothing tested against a real xdg-desktop-portal, GNOME or KDE; only a fake
  desktop built on our own D-Bus server code (`scripts/verify_os_portal.sh`,
  52 checks).
- `Inhibit.sleep`, not `suspend` (a reserved word in Zig 0.17).
- A link's url is stored as its tooltip, as GTK does; a later `tip()` on the
  same link replaces it.
- The X11 C test helper needs `Xfixes.h` and the `libXfixes.so` link, which
  this container lacks; the helper ran with `CPATH` pointed at the headers in
  `zig-pkg/wio_unix_headers…/include` and `LIBRARY_PATH` at a temporary
  symlink.

## K.4 Harness and widgets (on main)

- Twelve widget and runtime bugs were found by the new tests and fixed
  (glyph slices on the stack, slanted strokes, menus ignoring input for
  110 ms during their fade-in, timers firing a frame late, autocomplete field
  press, table keys past the built rows, `setOpen` for context menus, table
  selection not shown, the reconciler dropping reaction properties, header
  alignment, narrow select lists, the date picker focusing the wrong button).
- The fix for menus ignoring input starts the enter fade at 1% opacity. The
  cleaner fix is picking that ignores enter fades (`src/scene/picking.zig`).
- Goldens depend on the machine's fonts.
- Wheel scrolling under Xvfb with xdotool did not scroll; harness scrolling
  works.
- A 1180×1640 window rendered only about 1390 tall on Xvfb; not looked into.
- The harness has no helpers for clipboard, input methods or drops; use
  `h.rt` directly.

## K.5 Environment

- `zig build test-vulkan` failed at milestone C because the probe hard-codes
  Fedora font paths; fixed in `w8`.
- Zig 0.17.1 comes from the PyPI wheel in this container; deps from
  `zig fetch <dir>` (see H 1.4).

---

# Part L: the full list of next steps, in order

## L.1 Merge wave 2

Part J.6. Then push `main`.

## L.2 Still to write after the merge

These were in the plan or the spec and no stream covered them, or a stream
left them out:

1. README: still mentions wio and "six examples", and names a hook
   `onNativeEvent` that is now `onOsEvent`. Rewrite it around `zer0.os`,
   `View`, the widgets, `zer0.Ui` and `zer0.testing`.
2. `src/os/BACKENDS.md`: check that everything added since (services,
   inhibit, export handles, activation, screen origin, first scale) is in the
   contract.
3. A guide in `docs/`: a first app, state, layout, styling, menus and
   dialogs, background work, testing an app.
4. A document editor showcase (spec 32, I.32): 10,000 lines, mixed scripts,
   driven by the harness. It is also a Part F workload.
5. Enter and exit keyframes (K.2).
6. Picking that ignores enter fades, then drop the 1% workaround (K.4).
7. Re-base input-method composition when text changes under it (K.1).
8. `xdg-open` fallback (K.3): done.
9. CI (Part H, M7): `.github/workflows/ci.yml` with the jobs listed there,
   plus `test-contracts` and `test-goldens` with lavapipe.
10. `zig fmt` over the whole tree, in a commit of its own, after everything
    else is merged (D.8 item 7).

## L.3 Push, then the big test pass

Part E in full, on the merged code:

- Look at `examples/widgets.zig`, `drawing.zig`, `gallery.zig`,
  `motion-lab.zig`, `desktop.zig`, `titlebar.zig`, `editor.zig` and the rest,
  in dark and light, at scale 1, 1.5 and 2, and at a small window size.
- Every desktop suite: `verify_os_x11.sh`, `verify_os_wayland.sh`,
  `verify_os_dbus.sh`, `verify_os_portal.sh`, `verify_os_csd.sh`,
  `verify_os_a11y.sh`, and the Python ones (counter, interact, quick open,
  motion routing, examples, windows), plus `test-hmr`, `test-goldens`,
  `test-contracts`, `test-platform`, `test-vulkan`.
- The rule from E.4: find the cause of a flaky check; do not rerun until
  green.
- Then fix, push, and release `v0.7.0` (Part H, M1: version in
  `build.zig.zon`, `CHANGELOG.md`, tag, GitHub release).

## L.4 Optimise, then release again

Part F, with the `--profile` flag from `w8` and the workloads listed at the
end of `docs/spec-audit.md` (quiescent window, warm scrolling with no
allocations, 7,300-item gallery, 10,000-line document, 13,000-item grid,
200 moving cards, 120 Hz frame budget, start-up under 75 ms, a minimal app
under 2 MiB). The slow spots each stream already knows about are in K and in
F.2 to F.10. Measure, change one thing, measure again. Then release `v0.8.0`
with the numbers in `docs/benchmarks.md`.
