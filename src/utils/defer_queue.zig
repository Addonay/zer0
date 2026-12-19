//! A fixed-capacity cleanup stack. Entries run in reverse order of pushing.
const std = @import("std");

pub fn DeferQueue(comptime capacity: usize) type {
    return struct {
        entries: [capacity]Entry = undefined,
        len: usize = 0,

        const Self = @This();
        const Entry = struct { context: *anyopaque, run_fn: *const fn (*anyopaque) void };

        pub const Error = error{Full};

        pub fn push(self: *Self, context: anytype, comptime function: anytype) Error!void {
            if (self.len == capacity) return error.Full;
            const Context = @TypeOf(context);
            comptime {
                if (@typeInfo(Context) != .pointer) @compileError("defer context must be a pointer");
            }
            self.entries[self.len] = .{
                .context = @ptrCast(@constCast(context)),
                .run_fn = struct {
                    fn run(ptr: *anyopaque) void {
                        const typed: Context = @ptrCast(@alignCast(ptr));
                        function(typed);
                    }
                }.run,
            };
            self.len += 1;
        }

        /// Run everything pushed so far, newest first.
        pub fn run(self: *Self) void {
            while (self.len > 0) {
                self.len -= 1;
                const entry = self.entries[self.len];
                entry.run_fn(entry.context);
            }
        }

        /// Discard pending entries without running them.
        pub fn clear(self: *Self) void {
            self.len = 0;
        }

        pub fn count(self: *const Self) usize {
            return self.len;
        }

        pub fn isEmpty(self: *const Self) bool {
            return self.len == 0;
        }
    };
}

test "deferred work runs in reverse order" {
    const Log = struct { items: [4]u8 = undefined, len: usize = 0 };
    const Task = struct {
        log: *Log,
        tag: u8,

        fn run(self: *@This()) void {
            self.log.items[self.log.len] = self.tag;
            self.log.len += 1;
        }
    };
    var log = Log{};
    var first = Task{ .log = &log, .tag = 'a' };
    var second = Task{ .log = &log, .tag = 'b' };

    var queue = DeferQueue(4){};
    try queue.push(&first, Task.run);
    try queue.push(&second, Task.run);
    try std.testing.expectEqual(@as(usize, 2), queue.count());
    queue.run();
    try std.testing.expectEqualStrings("ba", log.items[0..log.len]);
    try std.testing.expect(queue.isEmpty());
}

test "defer queue reports a full stack" {
    const Ctx = struct { hits: usize = 0 };
    var ctx = Ctx{};
    const bump = struct {
        fn call(c: *Ctx) void {
            c.hits += 1;
        }
    }.call;
    var queue = DeferQueue(1){};
    try queue.push(&ctx, bump);
    try std.testing.expectError(error.Full, queue.push(&ctx, bump));
    queue.clear();
    try std.testing.expectEqual(@as(usize, 0), ctx.hits);
}
