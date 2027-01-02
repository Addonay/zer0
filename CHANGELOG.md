# Changelog

## 0.16.1

### Fixed
- In an app with `onFrame`, every event led to a picture being prepared, also when nothing had changed, such as a
  move of the pointer. `onFrame` is still called then, and a picture follows only when something came of it.

## 0.16.0

Work once for each picture, and less memory for pictures.

### Added
- `onFrame`, a function of the app that is called once before a picture of its window is made, at the pace of
  the screen. `onUpdate` and `view` run for every event, which can be several times as often. What `onFrame`
  changes with `updateTexture` and `setTexture`, or shows with `window.refresh()`, is in that same picture. With
  data every 2 ms on a 60 Hz screen, 4 seconds are 1,795 calls of `onUpdate` and 235 of `onFrame`, for 235
  pictures.

### Changed
- Letters and pictures go to the GPU through one buffer that is as large as what changed. Before, every picture
  and every page of letters had one of its full size. An app that shows one of 2560 x 1440 takes
  about 10 MB less.

### Fixed
- A picture of more than 16 MiB, such as 2600 x 2000, was not shown, and nothing else that was new in that
  frame was either. This was in the `gpu` package, which is now 0.1.1.

## 0.15.1

Editors complete the options of every part.

### Fixed
- In `ui.iconButton(.{ .` and 43 other parts of `UI`, such as `card`, `table` and `tabs`, ZLS offered the
  fields of `ui` and not the options. The same went for `Window`, where `toastWith`, `notify`, `animate` and
  others completed nothing of use.
- Handlers such as `.onClick` are shown as `?*const fn (*App) void` and no longer as `?*const either type`.

### Added
- Names for options that had none: `AnnounceOptions`, `ScrollTarget` and `PlayOptions` in
  `design/services.zig`. Calls stay as they are.

Two things are up to ZLS: inside the app's own struct it completes after the first letter, not after the dot
alone, and it does not offer the names of the app's own `Key`.

## 0.15.0

Faster, and lighter on memory.

### Changed
- A handler that changes nothing in what the view returns does not lay out, reconcile or draw anything. The
  view still runs, and the rows of lists and tables are built again, since they read the app's data.
- Windows with a list or a table no longer prepare a frame after every handler.
- A frame is compared with the one on screen directly, not by a hash of all of it.
- The glyphs of a line are one draw op instead of one each.
- Fonts are mapped once and shared by all windows instead of being copied into each.
- Elements that look the same share one style, and the vertex buffer starts small and grows.
- Shaping text, placing things and finding theme colors do less work per frame.

Times are microseconds per frame, with `zig build bench -Doptimize=ReleaseFast` on the dummy GPU:

| | 0.14.0 | 0.15.0 |
|---|---:|---:|
| Change one row of 150 | 1,024 | 919 |
| A handler that changes nothing | 895 | 413 |
| Type in 2,000 lines | 924 | 571 |
| Scroll 100,000 rows | 328 | 253 |
| Memory of a window of 150 rows | 16.1 MB | 11.2 MB |
| Memory of 2,000 lines of text | 44.5 MB | 33.8 MB |

The bench makes a frame after every step to measure it. In a window, a handler that changes nothing
draws no frame, so it costs about 150 µs.

## 0.14.0

Nothing is drawn when nothing changed, and apps hear of more.

Making zer0 faster and smaller comes later, when the API is complete and has no known bugs. What is here
only leaves out work that had no use. Render passes of an app's own are still to come too.

### Added
- `.version` of a canvas. As long as it is the same number, `.paint` is not called again.
- `onUpdate`, called before each `view`, for what the view needs ready and may not change itself.
- `Window.refresh`, for one window. `Application.refresh` is still for all of them.
- `Application.watch` and `unwatch`, to hear when there is something to read from a pipe, a terminal, a
  socket or another file descriptor.
- `Window.updateTexture`, for a part of a picture from `setTexture`.
- `Window.stats`: how often the window was built, laid out and drawn, and what went to the graphics card.
- `readable` for the user of `z.testing`.

### Changed
- A handler, a timer or a finished task that changes nothing in the window draws nothing. Before, each
  drew a whole frame, also each move of the pointer over something that hears of it.
- A frame that would look just like the one in the window is not shown.
- Pixels from `setTexture` go to the graphics card once per frame, however often they were set.
- Of a picture changed with `updateTexture` only the rectangle around the changes goes to the graphics card.

### Fixed
- Canvases, pictures and shaders in the rows of a list or a table were not shown at all.
- Buttons faded in when they were first shown. Now they are there at once.
- GNOME logged "Buggy client" for a window with a blurred background, an icon or a smallest size. 0.13.3
  said so of another cause, which was not it.

## 0.13.3

### Fixed
- A letter followed quickly by a shortcut, such as `k` and Ctrl+S, could be lost: it was taken to be typed
  with Ctrl held. Clicks and the wheel had the same mistake.
- On Wayland a window could draw before a busy compositor had configured it.

## 0.13.2

### Fixed
- Work in the background that finished was not noticed until the next event or timer. Now `done` is called
  at once. The same goes for pictures that were decoded.
- `background` and `backgroundLatest` ended the app when the work returned nothing.
- The view did not follow its handlers when the root has its `Application` as a field and both had the same
  address.

### Changed
- `onEvent` is not called for `wake`, which zer0 now uses itself.

## 0.13.1

What an app needs to know of its window.

### Added
- `onFocus` and `Window.isFocused`.
- `onScale` and `Window.scale`, for pictures made in pixels of the screen.
- `onDesktopGone`, to save what is not saved when the desktop ends or crashes. After it all windows close
  and `app.run()` returns. On X11 such an app was ended at once before, and on Wayland it was asked to close.
- `Window.blursBehind` and `Window.setBlurBehind`.
- `.inspector` of the application's options.
- `focusWindow` for the user of `z.testing`.

### Changed
- Ctrl+Shift+I opens the inspector in debug builds only, unless `.inspector` is set.
- The `.corner_radius` of a transparent window is cut out of it on X11 without a compositor.

## 0.13.0

Enough for an app that draws its own editor, terminal or map.

### Added
- `.onWheel` in `.pointer`: the wheel and the touchpad for a box or canvas, with the distance in pixels,
  the notches, what it came from, and when the fingers were lifted.
- `.typing` for a box or canvas that takes text itself: what is typed, what an input method is making,
  and where the caret is, so that accents, other layouts, Chinese and Japanese work there too.
- On a canvas: `measure`, `shadow`, a radius for each corner, fonts, italics and wrapping for `text`, and a
  part, opacity and round corners for `image`. A path can have a `rect`.
- `Window.measureText`, for carets and clicks in text an app draws.
- `.icon` of a window and `Window.setIcon`, from any picture or SVG.
- `.blur_behind` and `.corner_radius` for transparent windows, on KDE, recent GNOME and other
  desktops with `ext-background-effect`.
- `.blending`, for colours and letters that mix as they do in browsers.
- `Window.activateWith`, `startMove` and `showMenu`.
- `scroll` and `compose` for the user of `z.testing`.

### Fixed
- `.instead` of a box's `.keyboard` also kept the pointer from giving it the focus, and `.pass_on` of its
  `.pointer` passed its keys on.
- Hot reload opened transparent windows as solid ones.

## 0.12.0

zer0 has a new API, and the old one is gone. An app written for 0.11.0 has to be rewritten; the
[documentation](https://zer0-ui.vercel.app) is all about the new one.

### Changed
- An app is a struct whose fields are its state. Its `view` returns a tree of `UI.Node`, handlers are
  plain functions, and looks are chained styles over a theme. `Cell`, `Memo`, `View`, `Action` and
  `onAction` are no longer needed, and no longer there.
- Every widget takes one struct of options with its label in it. A component is a function that returns
  a `UI.Node`, in any file.
- `main` and `build.zig` are ordinary: `z.Application.init`, `app.open`, `app.run`, and `addExecutable`.
  `zer0.entry`, `zer0.run` and `addApp` are gone. Hot reload is one step, `zer0.addHotReload`.
- Windows do not close on Escape unless `.close_on_escape` is set.
- The flags `--smoke`, `--trace` and `--profile` are the environment variables `ZER0_SMOKE`,
  `ZER0_TRACE` and `ZER0_PROFILE`, which work in every app.
- All examples and the documentation use the new API.

### Added
- Themes in `.zon` files: ten colours, scales, defaults, a look for every widget with variants, sizes and
  states, and looks for an app's own components. They are laid over each other, go for the app, a window
  or a part of one, and can be read again while the app runs.
- Charts and node graphs, `ui.chart` and `ui.graph`.
- Title bars of your own, with `ui.titleBar` and `ui.windowControls`.
- Shaders as a background, with `ui.material`, and an extern struct for their numbers.
- `z.testing`: a user that clicks, types, drags and waits.
- `examples/strata`, a whole app: `zig build run-strata`.
- Line height, fonts in fields, rings with an offset, easing for state changes, and sliders whose shape
  and thumb can be set.

### Fixed
- zer0 builds as a package again: a file that its `build.zig` needs was missing from 0.11.0.
- On X11, a window with its own title bar was told that the window manager drew its frame.
- A label that changed kept the width of the text before it.
- Text in something selected, hovered or disabled follows the colour of that state.
- A text aligned to the centre or right fills the width its column gives it, as wrapped text did.

## 0.11.0

### Added
- A documentation site, [zer0-ui.vercel.app](https://zer0-ui.vercel.app) or `zig build docs`: a page for every widget with the widget running beside its
  code, search, and Markdown and `llms.txt` for agents. A Zig program builds it from the comments in
  the source, `docs/pages` and `docs/demos`; the demos are zer0 compiled to WebAssembly on WebGL2.
- Comments on the public API that apps use. `zig build docs-inline` shows them in Zig's own viewer.

### Changed
- The soft shadow under popups and dialogs is lighter in light themes.
- Uses zafi 0.6.2, which also builds for 32-bit targets such as WebAssembly.

### Fixed
- Hot reload did not compile for apps with `onAppearanceChanged`, `onDragEvent`, `onPenEvent`,
  `onDropEvent`, `onTouchEvent` or `onGestureEvent`.
- With hot reload, an app whose `Action` has a single value never got it.
- The chosen day of a calendar was hard to read.
- Hovered, disabled and scrolling parts follow an app's own dark surface colours.

## 0.10.1

### Fixed
- `.@"system-libs" = false` builds again. Zig could not fetch FreeType from its own server; cozmic
  0.5.1 gets the same file from SourceForge.

## 0.10.0

### Changed
- zer0 no longer exports libraries that are packages of their own. Add the ones you use to your own
  `build.zig.zon`, at the commit that zer0's names, and pass them the same `target` and `optimize`:
  - `zer0_dep.module("gpu")` is gone: use [gpu](https://github.com/Addonay/gpu).
  - `zer0.images` is gone: use [wuffz](https://github.com/Addonay/wuffz).
  - `zer0.svg` is gone: use [zvg](https://github.com/Addonay/zvg).

  `View.image` still shows pictures and SVG files by itself.
- Uses zafi 0.6.1 and cozmic 0.5.0.

## 0.9.0

### Added
- `View.image` shows SVG files, from a path or from bytes, drawn for the size they have on the screen so
  that they are sharp at any size and scale. Text in them uses the app's own fonts and the system's. The
  work is done by [zvg](https://github.com/Addonay/zvg), also there as `zer0.svg`.
- `.mask = true` on an image keeps only its shape, filled with `tint` or else the theme's text colour:
  for icons of one colour that follow the theme.
- Forty-one small examples in `examples/small/`, one idea each: `zig build run-hello-world`,
  `run-data-table`, `run-drag-drop`, `run-window-kinds` and so on. The README lists them.
- `zer0.images`: decoding picture files to pixels, and an animation frame by frame.
- Photos are shown the right way up, as their EXIF note says.

### Changed
- The image decoders are a package of their own, [wuffz](https://github.com/Addonay/wuffz). zer0 no longer
  exports a module called `wuffs`; use `zer0.images`, or depend on wuffz.

### Fixed
- Hot reload in debug builds could crash after a library was replaced.
- Closing a window while one of its pictures was still decoding could crash.
- Pictures set with `Ui.setTexture` came out too light on most displays.
- A text field that starts with text showed only the end of it until it was used.
- Slanting lines drawn with `PaintList.line` have smooth edges.
- Rebuilding a page no longer recreates the cells of its virtual grids, which lost the focus and the
  widget state inside them.
- A window no longer gets slower the longer things on it come and go.

### Faster
- Rebuilding a page and changing the theme: about half the time on the widgets page. Every repaint: about
  a third less. `zig build bench-widgets` measures it; the results are in `docs/benchmarks.md`.

## 0.8.0

### Faster
- Text areas: an edit reshapes only the lines it touches, and only the visible lines are painted. With
  10,000 lines a key press takes 4 ms instead of 319, and a repaint 0.5 ms instead of 53.
- Opening, resizing, deleting a selection and moving the caret in long texts.
- `zig build bench-text` measures all of this; the results are in `docs/benchmarks.md`.

### Added
- Links and files open with `xdg-open` when the desktop has no portal. A portal that refuses is not
  worked around.

### Changed
- `ui.text_area`: `Stop.offset` counts from the start of its line, and `Line.baseline` is gone.
- `openUri` refuses text that does not start like a link.

### Known limits
- Linux only.
- Opening a long text, or changing its width, still lays out every line: about 0.2 s and 33 ms for
  10,000 lines.

## 0.7.0

### Added

**Windows and the desktop**
- `zer0.os`: zer0's own windowing layer for Wayland and X11, plus a headless backend.
  `ZER0_BACKEND` overrides the choice. Several windows in one app.
- Wayland: fractional scale, text input, frame pacing from the compositor, and a window frame drawn by
  zer0 where the compositor draws none.
- X11: XI2 input, XIM, large clipboard transfers, drag and drop, display changes while running.
- File dialogs, notifications, opening links, keeping the screen awake, and the desktop's theme,
  accent, contrast and reduced motion, over zer0's own D-Bus client.
- Screen readers: an AT-SPI2 bridge with roles, relations, live regions, tables, selection and text editing.

**Widgets and layout**
- Menus, menu bars, context menus, dialogs, sheets, popovers, tooltips, toasts, select, autocomplete,
  date and colour pickers, tables, trees, lists, split panes, and more: see `examples/widgets.zig`.
- Text areas, rich text, selectable labels, OpenType features and variable fonts.
- Grid layout, container queries, sticky headers, right to left, virtual lists with measured rows,
  and a virtual grid.
- Commands with shortcuts and a command palette, forms, settings that save themselves, undo history,
  background work that can be cancelled, and drag and drop inside a window.

**Drawing and motion**
- Springs, exits, layout glides, shared elements, scroll links, timelines and particles.
- Images decoded in the background, multi-stop and conic gradients, layered shadows, perspective,
  custom shader materials, and a canvas with paths, text and hit shapes.

**Working on an app**
- `zer0.testing` drives a whole app in a test, with no window and a test clock.
- An inspector overlay, `--profile`, readable build errors, and pixel goldens.
- A guide in `docs/`, and new examples: widgets, gallery, document, drawing, desktop, windows, motion lab.

### Changed
- Frames are paced by the compositor instead of an 8 ms sleep.
- Text areas open at their beginning.
- Wrapping text shrinks with its box; one-line text with `.overflow = .ellipsis` never gets wider than
  what holds it; a theme fills its parent when its only child does.

### Removed
- wio and the packages it needed.
- The root `platform` facade: use `zer0.os`.
- The widget models in `experimental/ui` that the built-in widgets replace.

### Known limits
- Linux only.
- A text area shapes its whole text on every edit, so typing slows down past about 1,000 lines.
