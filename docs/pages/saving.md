title: Settings and resources
summary: Preferences that are saved, and data that is fetched as the view needs it.
---
## Settings

`zer0.Settings(T)` keeps a struct as JSON in the config folder of the desktop.

```zig
const Prefs = struct { theme: []const u8 = "dark", size: f32 = 14 };

const App = struct {
    pub const Action = union(enum) { bigger };
    prefs: zer0.Settings(Prefs),

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, io: std.Io) !App {
        return .{ .prefs = try .load(allocator, io, graph, "my-app", .{}, .{}) };
    }
    pub fn onStart(self: *App, handle: zer0.Ui(Action)) !void {
        self.prefs.autosave(handle);
    }
    pub fn deinit(self: *App) void {
        self.prefs.deinit();
    }
    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const p = try self.prefs.read(v);
        var col = try v.column(.root, .{});
        try col.label(.size, p.theme, .{});
        try col.button(.bigger, .{ .label = "Bigger", .activate = .bigger });
    }
    pub fn onAction(self: *App, act: Action) !void {
        var p = self.prefs.get();
        switch (act) {
            .bigger => p.size += 1,
        }
        try self.prefs.set(p);
    }
};
```

`Options` (the last argument of `load`) takes `dir` (to use another directory,
for tests), `file_name` and `save_after_ms`.

## Resources

`v.resource(key, fn, opts)` runs a function for the
current `input` and gives the view its state: pending, ready, refreshing or
failed. The scope rebuilds as it goes from one to the next. `debounce_ms` waits
for input to settle; `policy` (`.latest` by default) decides what happens to a
running load when the input changes.

```zig
fn search(task: zer0.Task, query: []const u8) u32 {
    _ = query;
    task.checkpoint() catch return 0;
    return 3;
}

// in view:
switch (try v.resource(.hits, search, .{ .input = self.query, .debounce_ms = 90 })) {
    .ready => |n| try v.label(.status, if (n == 0) "No matches" else "Matches", .{}),
    .refreshing => |r| try v.label(.status, if (r.old == 0) "No matches" else "Matches", .{}),
    .idle, .pending => try v.label(.status, "Searching", .{}),
    .failed => try v.label(.status, "Search failed", .{}),
}
```

`self.query` is a `[]const u8` field. `resource` is a method on the view, so it
also works inside a `component`, where its owner gets the value.
