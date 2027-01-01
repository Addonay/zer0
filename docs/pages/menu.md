title: Menu
summary: A button, or a menu bar, with a list of things to do.
---
{{demo menu 320}}

`ui.menu` is one button that opens a list, and `ui.menuBar` several side by side. An item with `items` of its own opens another menu beside it. `.divider` is a line and `.heading("Sort by")` a title between items.

`shortcut` is only shown. To make it work, give it to a [command](commands) as well.

## Keyboard

Down opens a menu. The arrow keys move, Right opens a menu in a menu and Left leaves it, typing jumps to an item, Escape closes. In a menu bar, Left and Right go to the next menu.

## Options

{{options MenuOptions}}
{{options MenuItem}}
{{options MenuBarOptions}}
