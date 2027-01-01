//! Pictures that take a while (`zig build run-image-loading`): one arrives at
//! once, one after two seconds, one fails after one. The fetching runs on
//! another thread and is only pretended here; a program would download the
//! bytes. Click a picture to fetch it again.
pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{
        .app_id = "zer0-image-loading",
        .io = init.io,
    });
    defer app.deinit();

    var pictures: ImageLoading = .{ .io = init.io };
    _ = try app.open(&pictures, .{ .title = "Image loading", .width = 680, .height = 260 });
    try app.run();
}

const Fetch = struct { name: []const u8, delay_ms: i64, ok: bool = true };
const fetches = [_]Fetch{
    .{ .name = "Quick", .delay_ms = 30 },
    .{ .name = "Slow", .delay_ms = 2000 },
    .{ .name = "Fails", .delay_ms = 1000, .ok = false },
};

/// What a fetch sends back: which one it was, and whether it worked.
const Done = struct { index: usize, ok: bool };

/// Runs on another thread. Cancelling the work ends the sleep.
fn fetch(io: std.Io, index: usize) Done {
    const wanted = fetches[index];
    io.sleep(.fromMilliseconds(wanted.delay_ms), .awake) catch
        return .{ .index = index, .ok = false };
    return .{ .index = index, .ok = wanted.ok };
}

const ImageLoading = struct {
    const UI = z.UI(ImageLoading);
    const State = enum { loading, ready, failed };

    io: std.Io,
    window: ?*z.Window = null,
    states: [fetches.len]State = @splat(.loading),

    pub fn onOpen(self: *ImageLoading, window: *z.Window) void {
        self.window = window;
        for (0..fetches.len) |i| self.load(i);
    }

    pub fn view(self: *const ImageLoading, ui: *UI) UI.Node {
        var row = ui.beginRow(.{ .style = s.fill().center().gap(5) });
        for (fetches, self.states, 0..) |wanted, state, i| row.append(ui.button(.{
            .label = wanted.name,
            .variant = .bare,
            .onClick = ui.bind(load, i),
            .style = s.w(45).h(40).p(2.5).rounded(.lg).bg(.surface).hover(s.bg(.border)),
            .content = ui.col(.{ .style = s.gap(2).items(.center), .children = &.{
                picture(ui, state),
                ui.text(.{ .value = wanted.name, .style = s.text(.sm) }),
            } }),
        }));
        return row.end();
    }

    fn picture(ui: *UI, state: State) UI.Node {
        const shape = s.wPx(160).hPx(107).rounded(.md);
        return switch (state) {
            // A grey box that breathes until the picture is there.
            .loading => ui.box(.{
                .style = shape.bg(.border),
                .motion = .{ .loop = .{
                    .channel = .opacity,
                    .from = 0.35,
                    .to = 1,
                    .period_ms = 1200,
                    .wave = .sine,
                } },
            }),
            .ready => ui.image(.{
                .src = .embed(@embedFile("assets/hills.png")),
                .alt = "Hills",
                .style = shape,
            }),
            .failed => ui.col(.{ .style = shape.bg(.border).center(), .children = &.{
                ui.iconWith(.{ .icon = .warning, .style = s.textPx(32).fg(.danger) }),
            } }),
        };
    }

    fn load(self: *ImageLoading, index: usize) void {
        self.states[index] = .loading;
        // The same key, so clicking again replaces the fetch that is still
        // running.
        const app = self.window.?.app;
        const key: z.AnyKey = .item(index);
        app.backgroundLatest(self, key, fetch, .{ self.io, index }, loaded) catch {
            self.states[index] = .failed;
        };
    }

    fn loaded(self: *ImageLoading, done: Done) void {
        self.states[done.index] = if (done.ok) .ready else .failed;
    }
};

test "a fetch that works shows the picture and one that fails says so" {
    var page: ImageLoading = .{ .io = std.testing.io };
    page.loaded(.{ .index = 0, .ok = true });
    page.loaded(.{ .index = 2, .ok = false });
    try std.testing.expectEqual([3]ImageLoading.State{ .ready, .loading, .failed }, page.states);
}
const std = @import("std");
const z = @import("zer0");
const s = z.style;
