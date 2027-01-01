title: Scroll area
summary: A part of the window that scrolls.
---
{{demo scroll 320}}

`ui.scroll` is a column that scrolls up and down, and takes what every [box](layout#box-options) does. It needs a height to scroll within, or `s.grow()`. `.scrolling` says what else there is to say: another direction, momentum, when to show the bars.

`s.sticky()` on a child keeps it in sight at the top.

## Scrolling

{{options behaviour.zig:ScrollOptions}}
{{options motion_spec.zig:ScrollMotion}}
