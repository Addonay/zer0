# zer0.os backend contract

`src/os/root.zig` owns the public API, the event queue, the cross-thread
waker, watched descriptors and the headless backend. A window-system backend
lives in `src/os/linux/<name>.zig` and exports exactly two types,
`Platform` and `Window`, with the functions below. `root.zig` dispatches to
them with `inline else`, so a missing or misspelled function is a compile
error.

## Rules every backend follows

- **No C headers.** Declare the few libc, libwayland-client, libxkbcommon or
  Xlib functions and structs you need by hand (`extern struct`, function
  pointer tables) and load the libraries with `sys.Lib.open` + `Lib.load`.
  The build has no `translate-c` and no `@cImport`. A missing library makes
  `Platform.init` return `error.NoDisplay` so the other backend can be tried.
- **Units.** Everything reported is in logical points (`f32`), with device
  pixels only in `Event.Resize.pixels`. Positions are window-relative.
- **Events.** Push with `core.push(.{ .window = win.id, .data = ... })`. Leave
  `time_ns` at 0 unless the OS gives a better timestamp; `push` stamps it.
  Copy any OS-owned bytes into the queue arena with `core.events.dupe(...)`
  before pushing (text, preedit, paths, clipboard bytes, display names).
- **State.** `push` folds `.resized`, `.moved`, `.mode`, `.visible`, `.focus`,
  `.window_display`, `.decorations` and pointer events into `os.Window.state`,
  so report changes as events and the state follows. Never write
  `win.state` directly except during `Window.create`.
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
  clipboard owner.
- **Initial events.** After `Window.create` the backend reports, as soon as
  the window is mapped: `.resized` (with the real scale), `.visible = true`,
  and `.frame` once it can be drawn. On Wayland the first `.frame` follows the
  first `xdg_surface.configure`.
- **Threads.** Single-threaded. No helper threads.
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

- `setClipboard` takes `data` (`payload.zig`) over on success, owns the selection and
  serves every listed MIME type to other clients until another client takes
  ownership (then push `.clipboard_changed`). `readClipboard` answers with
  exactly one `.clipboard_data` event carrying `request`, with `bytes = null`
  on failure or after a 2 s timeout. Reading our own selection must work
  without a round trip to the server. Text targets: `text/plain;charset=utf-8`
  is the canonical MIME; map it to `UTF8_STRING` on X11.
- Pushes `.display_added`, `.display_removed`, `.display_changed` and per
  window `.window_display` as outputs come and go.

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
  says and returns null.
- On Wayland, `show` reports the first configure at the scale the
  compositor prefers: with more than one output it waits up to 60 ms for
  `preferred_scale`/`preferred_buffer_scale`; scales worked out from an
  output's sizes are rounded to the protocol's 1/120 steps.

## Desktop services

File dialogs, opening links and files, notifications and inhibiting are not
backend work: `linux/portal.zig` does them over the session bus connection
`System` holds (system.zig passes on every message it does not use, and
tells it when the bus drops). Results arrive as `.file_dialog`,
`.open_result` and `.notification` events. On the headless backend
`portal.Fake` answers instead, unless `Options.services` says otherwise.
A backend supplies three things:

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
  Inhibit portal for idle unless the answer is `full`, and always for
  suspend and logout. `false` releases; `destroy` releases too.
- `activateWith(token)` raises and focuses the window with a token from
  elsewhere: `xdg_activation_v1.activate` on Wayland; on X11
  `_NET_STARTUP_ID` set to the token and `_NET_ACTIVE_WINDOW` sent with the
  time the token carries (`…_TIME<n>`).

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
  - Pointer input on the frame never reaches the application. The bar
    moves the window on press, toggles maximize on double click and opens
    the compositor's window menu on right click; buttons act on release;
    margins and border set resize cursors and start `xdg_toplevel.resize`
    with the edge under the pointer, diagonal within 20 points of a corner.
    Touch on the frame moves, resizes or presses a button.
  - Parts re-render only when their pixels change (size, scale, focus,
    hover or press, title, theme, mode). A new size reaches the screen with
    the application's next frame, so frame and content change together;
    other changes commit the content surface themselves.

## Input expectations

- **Keyboard.** `Event.KeyEvent.physical = keymap.fromEvdev(evdev_code)` and
  `key = keymap.logical(keysym, physical)`. Report `.modifiers` whenever they
  change and set `mods` on key events. Committed text arrives as `.text`
  (UTF-8, never for control characters or when Ctrl/Super is held without an
  input method composing). Key repeat: Wayland repeats client-side using the
  compositor's rate and delay (`repeat = true` events plus `.text`); X11 uses
  detectable auto-repeat so repeats arrive as `down = true, repeat = true`
  with no fake releases.
- **IME.** `setTextInput(state)` enables composition and positions the
  candidate window at `state.caret`; `null` disables it. Composition arrives as
  `.preedit` (whole string each time, cursor as byte offsets, empty string to
  end) and the result as `.text`.
- **Pointer.** Button clicks carry `clicks` from `types.ClickTracker`.
  `.scroll` carries logical pixel deltas *and* notch steps: a wheel notch is
  `steps = ±1` and `dy = ±40 * steps` logical pixels if the OS gives no pixel
  value. Touchpads report `source = .finger` and end with `phase = .stop`.
- **Touch, pen, pinch.** Map native touch, tablet and gesture protocols to
  `.touch`, `.pen` and `.pinch` where the system offers them.
- **Drag and drop.** For windows with `accept_drops`, accept `text/uri-list`
  (decoded to local paths, percent-decoding applied) and text; the window's
  own types (`setDropTypes`) come first, `win.pickDropType` chooses. Push
  `.drop` events `enter` (with every offered type), `motion`, `leave`,
  `drop` (with the raw bytes and the action). Reset `win.drop_action` to
  `copy` on `enter` and answer with it from then on.
- **Dragging out.** `startDrag` takes `data` over on success, ends a drag
  still running, and reports `.pointer_leave` and later exactly one
  `.drag_finished`. X11 runs the drag itself (`linux/x11_drag.zig`: pointer
  grab, XDND 5, Escape); on Wayland the compositor does.
