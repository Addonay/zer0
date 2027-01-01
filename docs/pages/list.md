title: List
summary: Rows to choose from, one or several.
---
{{demo list 280}}

`z.Selection` keeps which rows are chosen, and `apply` does what Ctrl, Shift and Ctrl+A mean.

For thousands of rows, use a [virtual list](virtual-list). `ui.selectable` makes cards in a grid something to choose in the same way, and a `ui.toolbar` is a row of buttons the arrow keys move in.

## Keyboard

The arrow keys move and choose, with Shift they extend. Ctrl+Space adds the row, Ctrl+A takes all, Enter calls `onClick`.

## Options

{{options ListBoxOptions}}
{{options ListItemOptions}}
