title: Styling and themes
summary: Theme colours, looks for each state, gradients and shadows.
---
A colour is `.val(color)`, `.bind(cell)` or `.theme(name)`. Use theme colours where you can: they follow the light and the dark theme, high contrast included.

{{demo theme 260}}

The names are `background`, `surface`, `surface_raised`, `foreground`, `muted`, `disabled`, `border`, `accent`, `accent_hover`, `accent_press`, `focus_ring`, `danger`, `success`, `warning`, `input`, `track` and `stripe`.

`v.theme(key, zer0.light_theme)` puts everything under it in that theme. Without one, the window follows the desktop.

## Colours of your own

Name them once, for both themes, and use them like the others:

```zig
const style = zer0.ui.style_tokens;

pub fn onStart(_: *App, ui: zer0.Ui(Action)) !void {
    ui.defineTokens(
        &.{style.TokenDef.color("brand", .fromHex(0x7c3aedff))},
        &.{style.TokenDef.color("brand", .fromHex(0x5b21b6ff))},
    );
}

// in the view
.background = .theme(.named("brand")),
```

The same call replaces the built-in colours: give a `TokenDef` the id of one from `builtin_tokens`. That is how the demos on this site are grey, where a plain app has slate blue surfaces.

## Gradients and shadows

{{demo gradient 240}}

{{options view.zig:Gradient}}
{{options view.zig:Shadow}}

## States

A container's `states` replace its colours while the pointer is over it, while it is pressed, focused, selected or disabled. `transition_ms` makes them change smoothly.

```zig
.states = .{ .hover = .{ .border = .theme(.accent) } },
.transition_ms = 120,
```

Controls take the same in their `style`:

{{options ControlStyle}}

## Fonts

An app that ships a font declares it. The first one is used for everything that names no family.

```zig
pub const ui_fonts: []const zer0.FontFace = &.{
    .{ .family = "Inter", .bytes = @embedFile("Inter.ttf") },
};
```
