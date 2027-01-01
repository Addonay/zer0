title: Themes
summary: Colors, scales and the look of every widget and component, in a .zon file.
---
A theme says what an app looks like, so that its views do not have to. It is plain data in a `.zon` file, and every field may be left out: what a theme does not say comes from zer0's own light or dark theme.

```zig
// themes/base.zon
.{
    .name = "Studio",
    .spacing = 4,
    .radius = .{ .sm = 4, .md = 8, .lg = 12, .xl = 16 },
    .typography = .{ .sm = 13, .base = 15, .lg = 18, .xl = 22 },
    .defaults = .{ .font = .sans, .font_size = .sm, .foreground = .text },
    .components = .{
        .button = .{
            .radius = .md,
            .active = .{ .scale = 0.97 },
            .focus = .{ .ring = .{ .width = 2, .color = .primary, .offset = 2 } },
            .variants = .{ .destructive = .{ .background = .danger } },
            .sizes = .{ .sm = .{ .height = 28, .padding = .{ .x = 10 } } },
        },
        .input = .{ .caret = .{ .color = .primary, .width = 2 } },
    },
    .custom = .{
        .track_card = .{
            .background = .surface,
            .padding = .{ .all = 12 },
            .playing = .{ .background = .primary },
        },
    },
}
```

## What is in it

- `colors`, each `0xrrggbb`: `background`, `surface`, `border`, `primary`, `secondary`, `text`, `muted`, `success`, `warning` and `danger`.
- `fonts` names the families for `.sans`, `.mono` and `.serif`.
- `spacing`, `radius` and `typography` are the scales behind `s.p(4)`, `s.rounded(.lg)` and `s.text(.xl)`. `shadows` and `transitions` are those behind `s.shadow(.md)` and `s.transition(.snappy)`.
- `defaults` is the text everything starts from.
- `components` has a look for each widget: `button`, `input`, `select`, `slider`, `toggle`, `checkbox`, `progress`, `scrollbar`, `accordion`, `dialog`, `divider`, `text` and `number`.
- `custom` has one for each component of your own.

A look has a `background`, `foreground`, `border`, `padding`, `gap`, `width`, `height`, `radius`, `shadow`, `font`, `opacity` and `transition`, and what changes in the states `hover`, `selected`, `active`, `focus` and `disabled`. Text on a filled button is black or white, whichever can be read, unless the theme picks a color.

## Light, dark and the rest

`with` lays one theme over another, however deep. A theme file only has to hold what differs.

```zig
const base = z.Theme.of(Custom, @import("themes/base.zon"));
const light = base.with(@import("themes/light.zon"));
const dark = base.with(@import("themes/dark.zon"));
```

`app.setTheme(&dark)` changes every window at once. A window takes a `.theme` of its own when it opens, and `ui.theme(.{ .theme = &dark, .content = sidebar })` is for a part of one.

## Your own components

Say which there are, in a `Custom` struct on the app. `LookWith` adds parts or states of your own to a look.

```zig
pub const Custom = struct {
    track_card: z.LookWith(struct { playing: z.LookState = .{} }) = .{},
    player_bar: z.LookWith(struct { progress: z.Look = .{} }) = .{},
};
```

A component then asks for its look by name, and can go on from there:

```zig
const card = ui.style(.track_card);
const look = if (playing) card.with(ui.style(.{ .track_card, .playing })) else card;
return ui.row(.{ .style = look.grow(), .children = children });
```

## What goes before what

From the weakest: zer0's own theme, the app's theme, the window's, `ui.theme`, then within it the widget, its `variant`, its `size`, and last the `.style` on the element.

## Themes read while the app runs

`app.loadTheme("themes/mine.zon", .{ .over = &base, .watch = true })` reads a theme from disk and reads it again when the file changes. A file with a mistake in it is reported, and the theme before it stays.
