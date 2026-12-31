# Changelog

## Unreleased

### Added
- Forty-one small examples in `examples/small/`, one idea each: `zig build run-hello-world`,
  `run-data-table`, `run-drag-drop`, `run-window-kinds` and so on. The README lists them.
- `zer0.images`: decoding picture files to pixels, and an animation frame by frame.
- Photos are shown the right way up, as their EXIF note says.
- A documentation site, `zig build docs`: a page for every widget with the widget running beside its
  code, search, and Markdown and `llms.txt` for agents. A Zig program builds it from the comments in
  the source, `docs/pages` and `docs/demos`; the demos are zer0 compiled to WebAssembly on WebGL2.
- Comments on the whole public API. `zig build docs-inline` shows them in Zig's own viewer.

### Fixed
- Hot reload did not compile for apps with `onAppearanceChanged`, `onDragEvent`, `onPenEvent`,
  `onDropEvent`, `onTouchEvent` or `onGestureEvent`.
- With hot reload, an app whose `Action` has a single value never got it.
- The chosen day of a calendar was hard to read.
- The soft shadow under popups and dialogs is lighter in light themes.
- Hovered, disabled and scrolling parts follow an app's own dark surface colours.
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
