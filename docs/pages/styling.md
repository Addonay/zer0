title: Styling
summary: Styles are chained together, like classes in a style sheet, and checked by the compiler.
---
`z.style` is an empty style, and every function on it returns one with something added. Name it `s`:

```zig
const s = z.style;

ui.button(.{
    .label = "Save",
    .style = s.px(4).py(2).rounded(.md).bg(.primary).fg(.white).hover(s.opacity(0.9)),
})
```

A style is a value, so parts of one can be named and used again:

```zig
const panel = s.p(4).rounded(.lg).bg(.surface).border(.border);

ui.col(.{ .style = panel.gap(2), ... })
ui.col(.{ .style = if (selected) panel.border(.primary) else panel, ... })
```

`a.with(b)` puts all of `b` on top of `a`.

## Colours

There are ten, and the [theme](themes) says what each is: `background`, `surface`, `border`, `primary`, `secondary`, `text`, `muted`, `success`, `warning` and `danger`. Besides those there are `.white`, `.black`, `.transparent`, `.hex(0x3e63dd)`, `.hsv(0.6, 0.5, 0.9)` and `.of(color)` for a `z.Color`.

`.alpha(0.5)` makes any of them see-through: `z.ThemeColor.primary.alpha(0.5)`. Text on a filled button is black or white by itself, whichever can be read.

{{demo theme 260}}

## Sizes and letters

`s.text(.sm)`, `s.rounded(.lg)`, `s.shadow(.md)` and `s.transition(.snappy)` take a step on a scale of the theme. `s.textPx(20)` and `s.roundedPx(6)` take pixels.

`s.font(.semibold)` is the weight and `s.face(.mono)` the font. A box passes the colour, size, weight and font of its letters on to what is in it. Fields and text areas take them too.

`s.leading(1.6)` is the height of a line for its letters, `s.tracking(0.5)` the room between letters. Text stays on one line unless it has `s.wrap()`; `s.wrapAnywhere()` also breaks inside words, for long addresses, and `s.lines(2)` ends in dots after two.

## States

`hover`, `active`, `focus`, `selected` and `disabled` take a style that goes on top meanwhile. With a `transition` the change is smooth.

```zig
s.bg(.surface).hover(s.bg(.border)).active(s.scale(0.98)).transition(.fast)
```

## Gradients and shadows

{{demo gradient 240}}

{{options Gradient}}
{{options Drop}}

## Fonts

A font is a file you bring or one that is installed. It is loaded the first time it is used.

```zig
const lilex: z.Font = .{ .source = .embed(@embedFile("Lilex.ttf")) };

ui.text(.{ .value = "fn main", .style = s.face(lilex) })
ui.text(.{ .value = "Hello", .style = s.face(.named("Inter")) })
```

To use one for everything, give it a name and say so in the theme:

```zig
var app = z.Application.init(init.gpa, .{
    .fonts = &.{.{ .name = "Lilex", .source = .embed(@embedFile("Lilex.ttf")) }},
    .theme = &z.light.with(.{ .fonts = .{ .mono = "Lilex" } }),
});
```

## All of it

{{methods Style}}
