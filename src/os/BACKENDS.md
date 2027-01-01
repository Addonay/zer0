# zer0.os backend contract

`src/os/root.zig` owns the public API, the event queue, the cross-thread
waker, watched descriptors, the desktop services, the accessibility bridge
hook and the headless backend. A window-system backend lives in
`src/os/linux/<name>.zig` and exports exactly two types, `Platform` and
`Window`, with the functions below. `root.zig` dispatches to them with
`inline else` (on `Platform`) and `Window.call` / `inline else` (on `Window`,
where the name is a comptime string looked up with `@field`), so a missing or
misspelled function is a compile error once that backend is instantiated.
Backend-only helpers (`intern`, `loadCursor`, `makeCursor`, ...) are not part
of the contract.

The two Linux backends today are `linux/wayland.zig` and `linux/x11.zig`
(XWayland is X11). `Platform.init` in `root.zig` tries the one the environment
names (`ZER0_BACKEND`, `WAYLAND_DISPLAY`, `DISPLAY`) and falls back to X11 when
an automatic Wayland choice fails. `headless` is not a backend file: it lives
in `root.zig`, and `portal.Fake` serves the desktop services there.

## Rules every backend follows

- **No C headers.** Declare the few libc, libwayland-client, libxkbcommon or
  Xlib functions and structs you need by hand (`extern struct`, function
  pointer tables) and load the libraries with `sys.Lib.open` + `Lib.load`.
  The build has no `translate-c` and no `@cImport`. A missing library makes
  `Platform.init` return `error.NoDisplay` so the other backend can be tried.
- **Units.** Everything reported is in logical points (`f32`), with device
  pixels only in `Event.Resize.pixels`. Positions are window-relative, except
  `screenOrigin` and `.moved`, which are desktop-relative.
- **Events.** Push with `core.push(.{ .window = win.id, .data = ... })`. Leave
  `time_ns` at 0 unless the OS gives a better timestamp; `push` stamps it.
  Copy any OS-owned bytes into the queue arena with `core.events.dupe(...)` or
  `dupeList(...)` before pushing (text, preedit, paths, clipboard bytes,
  display names, MIME names). Bytes stay valid until the next `pump`.
- **State.** `push` folds `.resized`, `.moved`, `.mode`, `.visible`, `.focus`,
  `.window_display`, `.decorations`, pointer enter/motion/leave and `.modifiers`
  (and key events) into `os.Window.state` (and `Platform.modifiers`), so report
  changes as events and the state follows. Never write `win.state` directly
  except during `Window.create`.
- **Pumping.** `Platform.pump(timeout_ns, extra)` must:
  1. flush outgoing requests,
  2. poll the display connection, any internal descriptors (clipboard pipes,
     key-repeat timer) **and every fd in `extra`** in one `poll`, honouring
     `timeout_ns` (null = forever, 0 = do not block) and any internal timer
     deadline (key repeat),
  3. leave `revents` of `extra` filled so `root.zig` can report wakes and
     watched descriptors,
  4. read and dispatch all available OS events.
  It must never block for longer than the timeout, and never block on a
  clipboard owner. `extra` arrives already holding `root.zig`'s entries in a
  fixed order (wake pipe, watched descriptors, session bus, AT-SPI socket);
  the backend adds its own descriptors to the same `poll` call, never
  reorders or drops `extra`, and fills `revents` only for the entries it was
  given.
- **Initial events.** After `Window.create` the backend reports, as soon as
  the window is mapped: `.resized` (with the real scale), `.visible = true`,
  `.decorations` and `.frame` once it can be drawn. On Wayland the first
  `.frame` follows the first `xdg_surface.configure`.
- **Threads.** Single-threaded. No helper threads. Every call except
  `Platform.wake` happens on the thread that created the platform.
- **Memory.** Allocate with `core.allocator`. Free everything in `deinit` and
  `destroy`. Tests run under the leak-checking allocator.

## `Platform`

```zig
pub fn init(core: *os.Platform) !*Platform
pub fn deinit(self: *Platform) void
pub fn pump(self: *Platform, timeout_ns: ?u64, extra: []sys.pollfd) void
pub fn displays(self: *Platform) []const types.Display   // primary first
pub fn setClipboard(self: *Platform, target: types.ClipboardTarget, data: *Payload) !void
pub fn readClipboard(self: *Platform, target: types.ClipboardTarget, mime: []const u8, request: u32) void
pub fn clipboardMimes(self: *Platform, target: types.ClipboardTarget) []const []const u8
```

`root.zig` also calls `Platform.deinit` for each backend before it tears down
the services, and `Platform.pump` with the timeout it computed (0 when events
are already queued).

- `setClipboard` takes `data` (`payload.zig`) over on success, owns the
  selection and serves every listed MIME type to other clients until another
  client takes ownership (then push `.clipboard_changed`). Items with no bytes
  are lazy: serving one calls `data.get(mime)`, which asks the `DataProvider`
  once and caches the result. `root.zig` only offers this through
  `setClipboardLazy`; `setClipboard` is the same call with no provider. The
  backend must not keep the payload after a failed call; `root.zig` frees it.
- `readClipboard` answers with exactly one `.clipboard_data` event carrying
  `request`, with `bytes = null` on failure or after a 2 s inactivity timeout
  (Wayland `clipboard_timeout_ns`, X11 `timeout_ns`). Reading our own selection
  must work without a round trip to the server. Text targets:
  `text/plain;charset=utf-8` (`types.text_mime`) is the canonical MIME; map it
  to `UTF8_STRING` on X11. `payload.text_aliases` (`text/plain`, `UTF8_STRING`,
  `STRING`, `TEXT`) are what other clients may ask for, and `payload.zig`
  answers them from the same bytes.
- `displays` lists outputs (Wayland `wl_output`, X11 XRandR 1.5 monitors with a
  one-display fallback). Push `.display_added`, `.display_removed` and
  `.display_changed` as outputs come and go, and per window `.window_display`
  when a window moves to another output.
- Theme and appearance are not the backend's: `root.zig` reads them from
  `system.zig` (the session bus settings) during `pump` and pushes
  `.theme_changed` then `.appearance_changed`. `Platform.theme()`,
  `Platform.appearance()` and `Platform.locales()` are answered by
  `system.zig` too.

## `Window`

```zig
pub fn create(plat: *Platform, win: *os.Window, options: types.WindowOptions) !*Window
pub fn destroy(self: *Window) void
pub fn nativeSurface(self: *Window) types.NativeSurface
pub fn setTitle(self: *Window, title: []const u8) void
pub fn setSize(self: *Window, size: types.LogicalSize) void
pub fn setMinSize(self: *Window, size: ?types.LogicalSize) void
pub fn setMaxSize(self: *Window, size: ?types.LogicalSize) void
pub fn setPosition(self: *Window, pos: types.LogicalPoint) void      // no-op on Wayland
pub fn setResizable(self: *Window, resizable: bool) void
pub fn setDecorations(self: *Window, decorations: types.Decorations) void
pub fn setMode(self: *Window, mode: types.WindowMode) void
pub fn setVisible(self: *Window, visible: bool) void
pub fn setAlwaysOnTop(self: *Window, on_top: bool) void              // no-op on Wayland
pub fn setBlurBehind(self: *Window, on: bool) void
pub fn blursBehind(self: *const Window) bool
pub fn setOpacity(self: *Window, opacity: f32) void                  // no-op on Wayland
pub fn setCursor(self: *Window, cursor: types.Cursor) void
pub fn setCursorImage(self: *Window, cursor: types.CursorImage) error{ OutOfMemory, Unsupported }!void
pub fn setIcon(self: *Window, images: []const types.Image) error{OutOfMemory}!void
pub fn setCursorVisible(self: *Window, visible: bool) void
pub fn setPointerLock(self: *Window, lock: types.PointerLock) bool
pub fn warpPointer(self: *Window, pos: types.LogicalPoint) void
pub fn startMove(self: *Window) void
pub fn startResize(self: *Window, edge: types.ResizeEdge) void
pub fn showWindowMenu(self: *Window, pos: types.LogicalPoint) void
pub fn requestAttention(self: *Window) void
pub fn activate(self: *Window) void
pub fn setTextInput(self: *Window, state: ?types.TextInputState) void
pub fn requestFrame(self: *Window) void
pub fn startDrag(self: *Window, options: types.DragOptions, data: *Payload) error{ OutOfMemory, DragRefused }!void
pub fn setDropAction(self: *Window, action: types.DragAction) void
pub fn setParent(self: *Window, parent: ?*os.Window) void
pub fn exportHandle(self: *Window, buf: []u8) []const u8          // portal parent handle
pub fn setIdleInhibit(self: *Window, on: bool) types.IdleInhibit
pub fn activateWith(self: *Window, token: []const u8) void
pub fn screenOrigin(self: *Window) ?types.LogicalPoint            // content origin on screen
```

`win.id` is the `WindowId` to put on events; `win.state` is the live state.
`root.zig` checks images (`Image.check`, `CursorImage.check`) and returns
`error.InvalidImage` before the backend sees them, so backends never see a
bad image. Its own wrappers add things the backend does not do: `setSize` on
headless reports `.resized` itself, `setOpacity` clamps to 0..1, `setMode` and
`setVisible` on headless push `.mode` and `.visible`, and `requestFrame` on
headless pushes `.frame`. `Window.destroy` withdraws the bus-side inhibit and
removes the accessibility tree before the backend's `destroy`, which releases
its own native inhibit (see Desktop services).

- `setCursorImage` and `setIcon` get images `root.zig` has checked and must
  copy what they keep. `setCursor` ends a custom image. An empty icon list
  goes back to the desktop file's icon.
- `setVisible(false)` on Wayland destroys the xdg role (and zer0's frame) and
  detaches the buffer; `true` builds the role again on the same `wl_surface`
  with the title, limits, icon, parent and mode it had, then reports
  `.visible`, `.focus` and `.frame` as for a new window. Requests made while
  hidden are kept. The application must not wait for `.frame` while hidden.
- `screenOrigin` asks the window system where the content area starts on
  screen, for screen-reader coordinates: X11 translates (0, 0) to the root
  window each time, which is right under any window manager; Wayland never
  says and returns null. The AT-SPI bridge falls back to (0, 0) on null, so
  Wayland screen-reader boxes are window-relative. `state.position` holds the
  last `.moved` and is not a substitute.
- On Wayland, `show` reports the first configure at the scale the compositor
  prefers. When the compositor announces a scale for the surface but has not
  sent it yet, `show` waits up to 60 ms (`scale_wait_ns`) for
  `preferred_scale` / `preferred_buffer_scale` before reporting; scales worked
  out from an output's size are rounded to the protocol's 1/120 steps.

## Events

`root.zig`'s `Event.Data` (in `types.zig`) is the vocabulary. A backend must
push the events in the first table for every window it creates; the second
table is what the other pieces of the code push, so a backend must not push
them itself.

| Event | Pushed by (Wayland / X11) | Notes |
|---|---|---|
| `close_requested` | both | title-bar button, Alt+F4, `WM_DELETE_WINDOW` |
| `desktop_gone` | both | the connection is lost; X11 needs libX11 1.7, before that Xlib ends the program |
| `focus` | both | `root.zig` also forwards it to the accessibility bridge |
| `visible` | both | mapped, minimized, occluded |
| `resized` | both | logical, pixel and scale together |
| `moved` | X11 only | Wayland has no window position |
| `mode` | both | normal, maximized, fullscreen, minimized, tiled |
| `frame` | both | after `requestFrame` and the first configure |
| `decorations` | both | `Window.clientDecorated()` once mapped and on change |
| `pointer_enter` / `pointer_motion` / `pointer_leave` | both | `pointer_leave` also from `x11_drag.zig` |
| `pointer_button` | both | `clicks` from `ClickTracker` |
| `scroll` | both | pixels and notches, `phase = .stop` at the end of a touchpad gesture |
| `relative_motion` | both | raw deltas, for pointer lock |
| `key` | both | `physical` and `key` from `keymap.zig` |
| `modifiers` | both | whenever they change |
| `text` | both | committed UTF-8 |
| `preedit` | both | whole composition string each time |
| `delete_surrounding` | Wayland only | text-input-v3; X11 does not send it |
| `touch` | both | |
| `pen` | both | tablet |
| `pinch` | Wayland only | `zwp_pointer_gestures_v1`; X11 does not report pinch |
| `drop` | both | X11 from `x11_clip.zig`, Wayland from its data-device code |
| `drag_finished` | both | from `Window.startDrag` (X11 `x11_drag.zig`) |
| `clipboard_data` | both | exactly one per `readClipboard` |
| `clipboard_changed` | both | another client took the selection |
| `display_added` / `display_removed` / `display_changed` | both | outputs (Wayland `wl_output`, X11 XRandR) |
| `window_display` | both | the window moved to another output |

| Event | Pushed by | Notes |
|---|---|---|
| `theme_changed`, `appearance_changed` | `root.zig` from `system.zig` | not by a backend |
| `wake` | `root.zig` from `Platform.wake` | |
| `fd_ready` | `root.zig` from `watchFd` | |
| `accessibility` | `atspi.zig` | AT-SPI requests, not a backend concern |
| `file_dialog`, `open_result`, `notification` | `portal.zig` (or `portal.Fake`) | |

## Desktop services

File dialogs, opening links and files, notifications and inhibiting are not
backend work: `linux/portal.zig` does them over the session bus connection
`System` holds (system.zig passes on every message it does not use, and
tells it when the bus drops). Results arrive as `.file_dialog`,
`.open_result` and `.notification` events. `Options.services` (`.auto`,
`.bus`, `.fake`) picks the bus or the fake: `.auto` uses `portal.Fake` on the
headless backend and the bus everywhere else. `Platform.fakeServices()` gives
tests the fake's state. A backend supplies three things:

- `exportHandle` writes the handle a portal dialog uses to stay above the
  window into `buf`: `x11:` and the window id in lower-case hex, or
  `wayland:` and the handle from `zxdg_exporter_v2.export_toplevel`. The
  Wayland export is made in `show` and dropped with the role, so a hidden
  window has none; return `""` when there is none (yet).
- `setIdleInhibit(on)` keeps the session from going idle by the window
  system's own means and says how far that goes: `full` when the compositor
  keeps the session awake (`zwp_idle_inhibit_manager_v1`, which holds while
  the surface is visible), `partial` when the session may still go idle on
  its own (`XScreenSaverSuspend`, reference-counted per display, with libXss
  opened on first use), `unavailable` otherwise. `root.zig` asks the
  Inhibit portal for idle unless the answer is `full`, and always for suspend
  and logout. `false` releases; `destroy` must release too.
- `activateWith(token)` raises and focuses the window with a token from
  elsewhere: `xdg_activation_v1.activate` on Wayland; on X11
  `_NET_STARTUP_ID` set to the token and `_NET_ACTIVE_WINDOW` sent with the
  time the token carries (`…_TIME<n>`). Without a token the system may only
  mark the window urgent (`requestAttention`).

## Window chrome

- **Move and resize.** `startMove` and `startResize(edge)` begin the
  compositor's or window manager's interactive move or resize; call them from
  a pointer-press handler. Wayland uses `xdg_toplevel.move` and `resize` with
  the active seat's serial; X11 sends `_NET_WM_MOVERESIZE` (edges 0 to 7, from
  top-left clockwise, and 8 for move) to the root window.
- **Window menu.** `showWindowMenu(pos)` opens the system window menu at a
  position in the window. Wayland uses `xdg_toplevel.show_window_menu`; X11
  sends the GTK `_GTK_SHOW_WINDOW_MENU` message, which only some window
  managers honour.
- **Hit regions (zer0's own frame).** When the backend draws the frame
  (`linux/wl_frame.zig`), `Hit` names what is under the pointer: caption,
  the minimize, maximize and close buttons, the edges and the corners. The
  caption moves the window and opens the window menu on right click; buttons
  act on release; edges and corners set resize cursors and start a resize with
  the edge under the pointer, diagonal within 20 points of a corner. Pointer
  and touch input on the frame never reach the application.
- **Client-side frame constants.** `title_height` 36, `border` 1 and `corner`
  20 points in `wl_frame.zig`; the shadow margin sits outside the border.

## Decorations

`.decorations` carries `Window.clientDecorated()`: `true` only when the
application has to draw its own frame, that is for `Decorations.none` or when
no frame can be had at all. A backend reports it once the window is mapped and
again whenever it changes.

- **X11.** The window manager frames `Decorations.system` windows; `none`
  clears the frame through `_MOTIF_WM_HINTS`.
- **Wayland.** `Decorations.system` asks for server-side decorations through
  xdg-decoration. When the compositor has no decoration manager or answers
  `client_side`, the backend draws zer0's own frame (`linux/wl_frame.zig`)
  and still reports `false`:
  - Four synchronized `wl_subsurface`s around the content surface (top,
    left, right, bottom), each with double-buffered `wl_shm` buffers
    rasterized on the CPU at the window's scale, through a `wp_viewport`
    per subsurface for fractional scales. The application's surface stays
    the content; the swapchain never sees the frame.
  - A 36-point title bar (title in a built-in vector font; close,
    maximize/restore, minimize), a 1-point border, rounded top corners and
    an 8-point shadow margin that resizes the window. Maximized: title bar
    only. Tiled: no margin. Fullscreen: no frame. Light and dark follow
    `Platform.theme()`; the bar dims when the window is unfocused.
  - `xdg_surface.set_window_geometry` covers title bar and border, never the
    margin, so the logical size the application sees is the content size.
    Configure sizes, bounds and `set_min_size`/`set_max_size` are window
    geometry: the frame is subtracted from the first two and added to the
    limits.
  - Pointer and touch input on the frame never reach the application (see
    Window chrome).
  - Parts re-render only when their pixels change (size, scale, focus,
    hover or press, title, theme, mode). A new size reaches the screen with
    the application's next frame, so frame and content change together;
    other changes commit the content surface themselves.

## Cursors and icons

- **Named cursors.** `setCursor(types.Cursor)` shows a system cursor. Wayland
  asks the compositor by name (cursor-shape-v1) and, without it, loads the
  cursor from the Xcursor theme (`wl_cursor.zig`); X11 loads it with Xcursor
  (`loadCursor`).
- **Cursors from pixels.** `setCursorImage` shows the application's own image
  until the next `setCursor`. Wayland copies it into a `wl_shm` buffer; X11
  builds an Xcursor (`makeCursor`). `error.Unsupported` when the system cannot
  show one; the pointer then keeps its shape.
- **Window icons.** `setIcon` gives the window one or more sizes (`types.Image`,
  checked by `root.zig`); the system picks. X11 sets `_NET_WM_ICON`. Wayland
  sends `xdg_toplevel_icon` where the compositor has it and otherwise shows
  the desktop file's icon for `app_id`. An empty list restores that icon.
- **Blur behind.** With `blur_behind` a backend keeps the blurred area at the
  window's size, inside `corner_radius` (`round_region.zig`), and square while
  maximized. Wayland uses `ext_background_effect_manager_v1` or KDE's older
  protocol, X11 sets `_KDE_NET_WM_BLUR_BEHIND_REGION`. Without any of them
  nothing happens. `setBlurBehind` switches it, and `blursBehind` tells whether
  it is done: by the protocol's `capabilities`, or on X11 by the property KWin
  sets on the root window.
- **Round corners.** `corner_radius` of a transparent window is cut out of it
  on X11 (`syncShape`) while no compositor owns `_NET_WM_CM_Sn`.
- **Window-control glyphs.** `window_icons.zig` draws minimize, maximize,
  restore and close as geometry; the Wayland frame uses it.

## Input expectations

- **Keyboard.** `Event.KeyEvent.physical = keymap.fromEvdev(evdev_code)` and
  `key = keymap.logical(keysym, physical)`. Report `.modifiers` whenever they
  change and set `mods` on key events. Committed text arrives as `.text`
  (UTF-8, never for control characters or when Ctrl/Super is held without an
  input method composing). Key repeat: Wayland repeats client-side using the
  compositor's rate and delay (`repeat = true` events plus `.text`); X11 uses
  detectable auto-repeat (`XkbSetDetectableAutoRepeat`) so repeats arrive as
  `down = true, repeat = true` with no fake releases.
- **IME.** `setTextInput(state)` enables composition and positions the
  candidate window at `state.caret`; `null` disables it. Composition arrives as
  `.preedit` (whole string each time, cursor as byte offsets, empty string to
  end) and the result as `.text`. Wayland (text-input-v3) also sends
  `.delete_surrounding` before the text that replaces it.
- **Pointer.** Button clicks carry `clicks` from `types.ClickTracker`.
  `.scroll` carries logical pixel deltas *and* notch steps: a wheel notch is
  `steps = ±1` and `dy = ±40 * steps` logical pixels if the OS gives no pixel
  value (X11 `wheel_px`). Touchpads report `source = .finger` and end with
  `phase = .stop`.
- **Touch, pen, pinch.** Map native touch, tablet and gesture protocols to
  `.touch`, `.pen` and `.pinch` where the system offers them. Wayland does
  all three; X11 does touch and pen through XInput2 and no pinch.
- **Drag and drop (target).** For windows with `accept_drops`, accept
  `text/uri-list` (decoded to local paths, percent-decoding applied) and text;
  the window's own types (`setDropTypes`) come first, `win.pickDropType`
  chooses. Push `.drop` events `enter` (with every offered type), `motion`,
  `leave`, `drop` (with the raw bytes and the action). Reset `win.drop_action`
  to `copy` on `enter` and answer with it from then on. `setDropAction` only
  records the answer on `win.drop_action`: Wayland applies it to the offer;
  X11 (`x11.zig`) ignores the argument and reads `win.drop_action` at each
  `XdndStatus` reply.
- **Dragging out (source).** `startDrag` takes `data` over on success, ends a
  drag still running, and reports `.pointer_leave` and later exactly one
  `.drag_finished`. X11 runs the drag itself (`linux/x11_drag.zig`: pointer
  grab, XDND 5, Escape); on Wayland the compositor does.
- **Accessibility.** `Platform.accessibility()` (in `root.zig`) connects the
  AT-SPI bridge (`linux/atspi.zig`) on first use and keeps it as long as the
  accessibility bus answers. The bridge needs nothing from a backend beyond
  what is already reported: `focus` events, the title (`Window.setTitle`
  forwards it), `screenOrigin` for node bounds, and `removeWindow` when the
  window is destroyed. Applications publish trees with `Accessibility.update`;
  requests from assistive technologies arrive as `.accessibility` events.
