//! Drive an app in a test: no window, no GPU, and a clock the test owns.
//!
//! ```zig
//! test "the counter counts" {
//!     var app = zer0.testing.application(std.testing.allocator, std.testing.io, .{});
//!     defer app.deinit();
//!     var counter: Counter = .{};
//!     const window = try app.open(&counter, .{});
//!
//!     const user = zer0.testing.user(Counter, window);
//!     try user.click(.plus);
//!     try std.testing.expectEqualStrings("1", try user.textOf(.value));
//! }
//! ```
const std = @import("std");
const core = @import("../core/root.zig");
const testing = @import("../testing.zig");
const application_mod = @import("application.zig");
const key_mod = @import("key.zig");

const Application = application_mod.Application;
const Window = application_mod.Window;

pub const Harness = testing.Harness(application_mod.Host);
pub const Mods = testing.Mods;

/// An application whose windows are on no screen. Text written to its
/// clipboard is in `app.clipboard.text.items`.
pub fn application(
    gpa: std.mem.Allocator,
    io: std.Io,
    options: Application.Options,
) Application {
    var with_io = options;
    with_io.io = io;
    var app: Application = .init(gpa, with_io);
    app.stage = &stage;
    return app;
}

const stage: Application.Stage = .{ .open = open, .end = close };

fn open(window: *Window) anyerror!void {
    const app = window.app;
    const size: core.geometry.Size = .init(
        @floatFromInt(window.options.width),
        @floatFromInt(window.options.height),
    );
    const harness = try app.gpa.create(Harness);
    errdefer app.gpa.destroy(harness);
    harness.* = try Harness.initWith(app.gpa, app.options.io.?, size, window);
    window.place = harness;
}

fn close(window: *Window) void {
    const harness: *Harness = @ptrCast(@alignCast(window.place.?));
    harness.deinit();
    window.app.gpa.destroy(harness);
    window.place = null;
}

/// Someone who uses `window`, which shows an `App`.
pub fn user(comptime App: type, window: *Window) User(App) {
    return .{ .window = window };
}

pub fn User(comptime App: type) type {
    return struct {
        const Self = @This();
        pub const Key = key_mod.KeyOf(App);

        window: *Window,

        /// Everything else there is to ask and do, by the engine's keys.
        pub fn harness(self: Self) *Harness {
            return @ptrCast(@alignCast(self.window.place.?));
        }

        /// Press and let go of the left button on it.
        pub fn click(self: Self, key: Key) !void {
            var name: Name = undefined;
            try self.fresh();
            try self.harness().click(try name.of(key));
            try self.fresh();
        }

        /// Move the pointer over it.
        pub fn hover(self: Self, key: Key) !void {
            var name: Name = undefined;
            try self.fresh();
            try self.harness().hover(try name.of(key));
        }

        /// Press the left button on it and move to these places, which are
        /// in the window. Then let go.
        pub fn drag(self: Self, key: Key, through: []const core.geometry.Point) !void {
            var name: Name = undefined;
            try self.fresh();
            const there = self.harness();
            try there.hover(try name.of(key));
            try there.press(testing.PointerButton.left, .{});
            for (through) |place| try there.moveTo(place);
            try there.release(testing.PointerButton.left, .{});
            try self.fresh();
        }

        /// Press a key, such as `.enter`.
        pub fn press(self: Self, key: core.keys.Key, mods: Mods) !void {
            try self.fresh();
            try self.harness().key(key, mods);
            try self.fresh();
        }

        /// Type into what has the focus.
        pub fn write(self: Self, text: []const u8) !void {
            try self.fresh();
            try self.harness().typeText(text);
            try self.fresh();
        }

        /// Turn the wheel over it by this many notches, down when positive.
        pub fn scroll(self: Self, key: Key, notches: f32) !void {
            var name: Name = undefined;
            try self.fresh();
            try self.harness().scroll(try name.of(key), notches);
            try self.fresh();
        }

        /// Be in the middle of typing with an input method: `text` is what it
        /// has so far, with the caret at its end. Empty ends it.
        pub fn compose(self: Self, text: []const u8) !void {
            try self.fresh();
            const end: u16 = @intCast(text.len);
            try self.harness().rt.handlePreeditText(text, .{ end, end });
            try self.fresh();
        }

        /// Give the keyboard to another window, or back to this one.
        pub fn focusWindow(self: Self, focused: bool) !void {
            try self.fresh();
            const runtime = self.harness().rt;
            if (focused) runtime.handleWindowFocused() else runtime.handleWindowUnfocused();
            try runtime.app.onOsEvent(.{ .data = .{ .focus = focused } });
            try self.fresh();
        }

        /// Say that there is something to read from `fd`, which
        /// `Application.watch` was told to watch. A test has no desktop that
        /// would look.
        pub fn readable(self: Self, fd: std.posix.fd_t) !void {
            try self.fresh();
            try self.harness().rt.app.onOsEvent(.{ .data = .{ .fd_ready = fd } });
            try self.fresh();
        }

        /// Let time go by: timers go off and animations move on.
        pub fn wait(self: Self, ms: u64) !void {
            try self.fresh();
            try self.harness().advance(ms);
            try self.fresh();
        }

        /// The words on something, or the first inside it.
        pub fn textOf(self: Self, key: Key) ![]const u8 {
            var name: Name = undefined;
            try self.fresh();
            return self.harness().textOf(try name.of(key));
        }

        /// Where it is in the window.
        pub fn rectOf(self: Self, key: Key) !core.geometry.Rect {
            var name: Name = undefined;
            try self.fresh();
            return self.harness().rectOf(try name.of(key));
        }

        /// Whether it is in the window.
        pub fn isShown(self: Self, key: Key) !bool {
            var name: Name = undefined;
            try self.fresh();
            return self.harness().isShown(try name.of(key));
        }

        /// Whether it has the focus.
        pub fn isFocused(self: Self, key: Key) !bool {
            var name: Name = undefined;
            try self.fresh();
            return self.harness().isFocused(try name.of(key));
        }

        /// Another window may have changed what this one shows.
        fn fresh(self: Self) !void {
            if (self.window.closed) return error.WindowClosed;
            try self.harness().frame();
        }

        const Name = struct {
            buffer: [256]u8,

            fn of(self: *Name, key: Key) !@import("../ui/ids.zig").Key {
                var fixed = std.heap.FixedBufferAllocator.init(&self.buffer);
                return key_mod.encode(fixed.allocator(), key);
            }
        };
    };
}
