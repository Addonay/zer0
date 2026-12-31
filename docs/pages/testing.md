title: Testing
summary: Run an app without a window, with a clock that you move.
---
`zer0.testing.Harness` runs the real app on a pretend GPU. Tests click, type and wait like a person would, but nothing sleeps: `advance` moves the clock.

```zig
test "the counter counts and resets" {
    var h = try zer0.testing.Harness(App).init(std.testing.allocator, std.testing.io, .init(360, 240));
    defer h.deinit();
    try h.click(.plus);
    try h.click(.plus);
    try std.testing.expectEqual(2, try h.app().count.get());
    try h.click(.reset);
    try std.testing.expectEqual(0, try h.app().count.get());
}
```

Nodes are found by their keys. When a key is used more than once, name the way to it: `h.click(.{ .password, .flip })`.

## In build.zig

```zig
const tests = b.addTest(.{ .root_module = exe.root_module });
b.step("test", "Run the tests").dependOn(&b.addRunArtifact(tests).step);
```

## What it can do

{{methods testing.zig:Harness}}
