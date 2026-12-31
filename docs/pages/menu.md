title: Menu
summary: A button, or a menu bar, with a list of things to do.
---
{{demo menu 320}}


`menu` returns null while it is closed, so its items cost nothing until it opens. `submenu` works the same way inside.

`shortcut` is only shown. To make it work, declare a [command](actions#commands) and use `commandItem`.

## Keyboard

Down opens a menu. The arrow keys move, Right opens a submenu and Left leaves it, typing jumps to an item, Escape closes. In a menu bar, Left and Right go to the next menu.

## Options

{{options MenuOptions}}
{{options MenuItemOptions}}
