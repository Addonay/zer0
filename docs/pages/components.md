title: Components
summary: Parts of a view in functions and files of their own, with or without state.
---
A component is a function that returns a `UI.Node`. Put it wherever it reads best: in the app, or in a file of its own.

```zig
// components/section.zig
const z = @import("zer0");
const s = z.style;
const UI = @import("../main.zig").App.UI;

pub fn view(ui: *UI, title: []const u8, content: UI.Node) UI.Node {
    return ui.col(.{
        .style = s.gap(2),
        .children = &.{
            ui.text(.{ .value = title, .style = s.font(.semibold) }),
            content,
        },
    });
}
```

```zig
section.view(ui, "Sound", self.soundSettings(ui))
```

## Something, or nothing

A node that is not there is `.empty`:

```zig
.children = &.{
    header(ui),
    if (self.open) details(ui) else .empty,
}
```

## Many

`beginCol`, `beginRow`, `beginStack` and `beginScroll` take their children one by one:

```zig
var list = ui.beginCol(.{ .style = s.gap(2) });
for (self.tracks) |*track| list.append(row(ui, track));
return list.end();
```

`ui.nodes()` collects them for a part that has no `begin` of its own, such as a grid:

{{method nodes}}

For more rows than fit in the window there is the [virtual list](virtual-list).

## Components with state

A component with fields is a struct with a `view`, as an app is. Whoever uses it owns it, and its handlers get the component and not the app.

{{demo component 220}}

{{method component}}

## Components for any app

A component with state knows only itself: `z.UI(Stars)`, and not the app. So the same one works in any app, also one from another package. What it shows it has in its fields, and what happened it tells through a function it was given:

```zig
pub const Stars = struct {
    const UI = z.UI(Stars);

    given: u8 = 0,
    owner: *anyopaque,
    onRate: *const fn (*anyopaque, u8) void,

    fn rate(self: *Stars, star: u8) void {
        self.given = star;
        self.onRate(self.owner, star);
    }
};
```
