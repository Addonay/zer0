title: Testing
summary: Use an app without a window, on a clock that you move.
---
`z.testing` opens windows on no screen. A test is a user of one: it clicks, types and waits like a person would, but nothing sleeps, as `wait` moves the clock.

```zig
test "the counter counts and resets" {
    const t = std.testing;
    var app = z.testing.application(t.allocator, t.io, .{});
    defer app.deinit();

    var counter: Counter = .{};
    const window = try app.open(&counter, .{ .width = 360, .height = 240 });
    const user = z.testing.user(Counter, window);

    try user.click(.plus);
    try user.click(.plus);
    try t.expectEqual(2, counter.count);
    try t.expectEqualStrings("2", try user.textOf(.value));
}
```

Things are found by their [key](state#keys), so give one to what a test needs: `.key = .plus`.

Handlers are functions of a struct, so much can be tested with no window at all: call `counter.increment()` and look at the fields.

## In build.zig

```zig
const tests = b.addTest(.{ .root_module = exe.root_module });
b.step("test", "Run the tests").dependOn(&b.addRunArtifact(tests).step);
```

## Looking into a running app

Any app takes these from the environment, set to `1`:

| Variable | Does |
|---|---|
| `ZER0_TRACE` | Prints what each frame did: views, layouts, draws, handlers. |
| `ZER0_PROFILE` | Prints where the time of each frame went. |
| `ZER0_SMOKE` | Draws a few frames and ends, to see that it starts. |
| `ZER0_LOSE_DEVICE` | Takes the graphics card away after two frames, to see it recover. |
| `ZER0_SCALE` | Draws at another scale, such as `2`. |

## What a user can do

{{methods design/testing.zig:User}}
