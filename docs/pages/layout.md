title: Layout
summary: Rows, columns and grids, and how room is shared out.
---
A `row` puts its children side by side and a `col` under each other. A `stack` puts them on top of each other, the last one in front, and is as big as the biggest. A `box` is for something with no children: a swatch, a bar.

{{demo layout 240}}

Sizes are part of the [style](styling). Numbers are steps of the theme's spacing, four pixels unless it says otherwise, so `s.p(4)` is 16 pixels.

| Style | Means |
|---|---|
| `s.w(20)`, `s.h(8)`, `s.size(8)` | That many steps wide, high, or both. |
| `s.wPx(200)`, `s.hPx(90)` | Pixels. The display's scale is taken care of. |
| `s.wFull()`, `s.hFull()`, `s.fill()` | As much as the parent has: across, down, or both. |
| `s.wPart(0.5)` | A share of the parent. |
| `s.grow()` | A share of what the others leave over. |
| `s.p(4)`, `s.px(4)`, `s.pt(2)` | Room inside: everywhere, left and right, at the top. |
| `s.m(4)`, `s.mx(4)`, `s.mt(2)` | Room outside. |
| `s.gap(3)` | Between children. |
| `s.items(.center)` | Where children sit across the direction they run in. |
| `s.justify(.between)` | Where they sit along it. |
| `s.center()` | In the middle, both ways. |
| `s.place(.end)` | As `items`, for one child alone. |
| `s.wrap()` | Carry on in another line when one is full. |

`ui.spacer()` takes the room that is left, which pushes what follows to the far end. `ui.divider(.horizontal)` is a thin line.

## What grows

A child with `s.grow()` takes what the others leave, however much is in it: what does not fit scrolls or is cut off inside it, and does not push the window wider. Two that grow share the room evenly, and `s.grow().minW(40)` keeps one from getting too narrow.

Everything else gives way a little when there is not enough room. `s.rigid()` keeps a toolbar or a button at its size.

## Out of the flow

`s.offsetPx(x, y)` and `s.rotate(4)` move the drawing and leave its place as it was, for what a drag or a spring moves. `s.offset` counts in steps, like the sizes. `s.absolute(.{ ... })` takes a child out of its row or column and pins it to the edges of the parent.

## Grid

`.autoFill` makes as many columns as there is room for.

{{demo grid 300}}

Columns can also be a count, `.{ .count = 3 }`, or a list of tracks, `.{ .tracks = &.{ .px(120), .fr(1) } }`. A child says with its style how many it covers, `s.colSpan(2)` and `s.rowSpan(2)`, or where it sits, `s.at(1, 2)`.

{{options GridOptions}}

## By the room there is

`adaptive` picks a layout by its own width, so a card can be used in a wide place and in a narrow one.

{{demo adaptive 260}}

{{options AdaptiveOptions}}

## Every part

Two options are on everything, so the tables leave them out:

- `key` names it, see [state](state#keys).
- `style` is how it looks and how big it is, see [styling](styling).

## Box options

What `row`, `col`, `stack`, `box`, `scroll` and `titleBar` take.

{{options BoxOptions}}
