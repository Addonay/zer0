//! Type-erased callbacks that keep a typed function and its context.
const std = @import("std");

/// A function pointer plus an opaque context pointer. The context must be a
/// pointer so its lifetime is explicit at the call site.
pub fn Delegate(comptime Params: type) type {
    return struct {
        context: *anyopaque,
        invoke_fn: *const fn (*anyopaque, Params) void,

        const Self = @This();

        pub fn init(context: anytype, comptime function: anytype) Self {
            const Context = @TypeOf(context);
            comptime {
                if (@typeInfo(Context) != .pointer) @compileError("delegate context must be a pointer");
            }
            return .{
                .context = @ptrCast(@constCast(context)),
                .invoke_fn = struct {
                    fn invoke(ptr: *anyopaque, params: Params) void {
                        const typed: Context = @ptrCast(@alignCast(ptr));
                        function(typed, params);
                    }
                }.invoke,
            };
        }

        pub fn invoke(self: Self, params: Params) void {
            self.invoke_fn(self.context, params);
        }
    };
}

/// A callback that can be invoked repeatedly with different arguments.
pub fn Callback(comptime Params: type) type {
    return Delegate(Params);
}

test "delegates keep their context" {
    const State = struct {
        total: u32 = 0,

        fn add(self: *@This(), amount: u32) void {
            self.total += amount;
        }
    };
    var state = State{};
    const add = Delegate(u32).init(&state, State.add);
    add.invoke(3);
    add.invoke(4);
    try std.testing.expectEqual(@as(u32, 7), state.total);
}
