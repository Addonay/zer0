title: Scroll area
summary: A part of the window that scrolls.
---
{{demo scroll 320}}


`scroll` is up and down, and `scrollWith(key, options, .horizontal)` or `.both` the rest. It takes what every [container](layout#container-options) does, and needs a height to scroll within.

`scroll_motion` adds momentum, a rubber band and resting points. `sticky` on a child keeps it in sight at the top.

{{options motion_spec.zig:ScrollMotion}}
