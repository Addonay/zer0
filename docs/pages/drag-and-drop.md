title: Drag and drop
summary: Things to put in order, and to move between lists.
---
{{demo drag_drop 320}}

Put the items in a `dropList` and give them keys. Lists of one `group` trade items. `onMove` says what was moved where, and `DropMove.apply` does it to lists of your own.

For files from other apps, see `onDrop` in [windows](windows#hooks).

## Keyboard

Alt with the arrow keys moves the item that has the focus, also to the next list.

## Options

{{options DropListOptions}}
