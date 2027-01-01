title: Settings
summary: Preferences that are there again the next time.
---
`z.Settings(T)` keeps a struct as JSON in the user's config folder. Every field needs a default, which is used when the file does not have it.

```zig
const Prefs = struct { wrap: bool = true, size: f32 = 14 };

pub fn main(init: std.process.Init) !void {
    var prefs: z.Settings(Prefs) = try .load(init.gpa, init.io, "my-app", .{});
    defer prefs.deinit(); // saves what is not saved yet

    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();
    var editor: Editor = .{ .prefs = &prefs };
    _ = try app.open(&editor, .{ .title = "Editor" });
    try app.run();
}
```

Change `prefs.value` like any other field. `save` writes only when something is new, and a crash leaves either the old file or the new one. To save a moment after the last change, use a timer, which starts over each time:

```zig
fn flipWrap(self: *Editor) void {
    self.prefs.value.wrap = !self.prefs.value.wrap;
    self.window.?.app.after(self, .save, 500, UI.attempt(save));
}

fn save(self: *Editor) !void {
    try self.prefs.save();
}
```

{{methods Settings}}
{{options SettingsOptions}}
