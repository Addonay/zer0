title: Toast
summary: A short message that goes away.
---
{{demo toast 260}}

Toasts are sent through the [window](windows#the-window), since they are something that happens, not something that is. `window.toast("Saved")` is enough for most. The clock stops while the pointer or the focus is on one, and screen readers announce them.

For a message that must not be missed, use a [banner](banner).

{{options services.zig:Toast}}
