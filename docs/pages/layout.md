title: Layout
summary: Rows, columns and grids, and how sizes are shared out.
---
A `row` puts its children side by side and a `column` under each other. `panel` is a column meant to be seen, `overlay` puts children on top of each other.

{{demo layout 240}}

Sizes are `zer0.ui.props.Length` values:

| Length | Means |
|---|---|
| `.{ .px = 200 }` | Logical pixels. The display's scale is taken care of. |
| `.{ .percent = 0.5 }` | A share of the parent, 1 being all of it. |
| `.fill` | All of the parent. |
| `.auto` | What the content needs. |

What is left over goes to children by `flex_grow`: 2 takes twice as much as 1.

## Grid

`.autoFill` makes as many columns as there is room for.

{{demo grid 300}}

Columns can also be a count, `.{ .count = 3 }`, or a list of tracks, `.{ .tracks = &.{ .px(120), .fr(1) } }`. A child says where it goes with `column`, `row`, `column_span` and `row_span`, or with `place`.

{{options GridOptions}}

## By the room there is

`adaptive` picks a layout by its own width, so a card can be used in a wide place and in a narrow one.

{{demo adaptive 260}}

{{method adaptive}}

## Container options

Everything a `row`, `column`, `panel`, `overlay` or `scroll` takes. The sizes and margins here are the ones most widgets have too.

{{options ContainerOptions}}
