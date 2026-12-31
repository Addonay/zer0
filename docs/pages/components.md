title: Components
summary: Pieces of a view that are built on their own, with or without state of their own.
---
A piece of a view is a function that takes a `View`. That is enough most of the time.

```zig
fn section(parent: *zer0.View(Action), key: anytype, title: []const u8) !zer0.View(Action) {
    var box = try parent.column(key, .{ .gap = 8 });
    try box.heading(.title, title, .{ .font_size = 15 });
    return box.column(.body, .{ .gap = 8 });
}
```

## Components with state

`component` gives the piece an owner. What it `remember`s stays while the piece is shown, and is gone after. Each place it is used has its own.

{{demo component 220}}

{{method component}}

## Scopes

`scope` is a component without an owner: what it reads builds only it again, not the view around it. Put one around a part that changes far more often than the rest.

{{method scope}}

## Components with their own actions

`child` builds a view with another `Action` type, and wraps what it sends.

{{method child}}
