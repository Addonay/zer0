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
pub fn setClipboard(self: *Platform, target: types.ClipboardTarget, items: []const types.ClipboardItem) !void
pub fn readClipboard(self: *Platform, target: types.ClipboardTarget, mime: []const u8, request: u32) void
pub fn clipboardMimes(self: *Platform, target: types.ClipboardTarget) []const []const u8
```

- `setClipboard` copies the items, takes ownership of the selection and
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
pub fn setParent(self: *Window, parent: ?*os.Window) void
```

`win.id` is the `WindowId` to put on events; `win.state` is the live state.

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
  (decoded to local paths, percent-decoding applied) and text. Push
  `.drop` events `enter`, `motion`, `leave`, `drop`.
