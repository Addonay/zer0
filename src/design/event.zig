//! What a control does when it is used: a function of the app and the value to
//! call it on, as plain data. The runtime keeps a copy of it, so it holds
//! nothing that belongs to the view it came from.
const std = @import("std");

/// The largest value `UI.bind` can remember, all its values together.
pub const max_bound = 32;
/// The largest value a control can send.
const max_value = 80;

pub const TypeId = *const u8;

/// Tells types apart while the program runs.
pub fn typeId(comptime T: type) TypeId {
    return &struct {
        // Of its own for each type: a constant could be shared between them.
        var id: u8 = 0;
        comptime {
            _ = T;
        }
    }.id;
}

pub const Event = struct {
    call: *const fn (*const Event) anyerror!void,
    /// What the function gets first.
    target: *anyopaque,
    /// The function, unless `call` knows it.
    function: usize = 0,
    /// The type the control must send, null for none.
    takes: ?TypeId = null,
    /// A control has put what it sends in `value`.
    sent: bool = false,
    bound: [max_bound]u8 align(16) = @splat(0),
    value: [max_value]u8 align(16) = @splat(0),

    /// A function that takes only the app, or also the control's value.
    pub fn of(
        comptime Target: type,
        comptime Value: type,
        target: *Target,
        function: *const Function(Target, Value),
    ) Event {
        const Call = struct {
            fn call(event: *const Event) anyerror!void {
                const f: *const Function(Target, Value) = @ptrFromInt(event.function);
                const to: *Target = @ptrCast(@alignCast(event.target));
                if (Value == void) f(to) else f(to, event.valueAs(Value));
            }
        };
        return .{
            .call = Call.call,
            .target = target,
            .function = @intFromPtr(function),
            .takes = if (Value == void) null else typeId(Value),
        };
    }

    /// Nothing happens when the function waits for a value and none came: a
    /// box that can be dragged is also pressed.
    pub fn run(self: *const Event) anyerror!void {
        if (self.takes != null and !self.sent) return;
        return self.call(self);
    }

    pub fn valueAs(self: *const Event, comptime T: type) T {
        comptime checkValue(T);
        return std.mem.bytesToValue(T, self.value[0..@sizeOf(T)]);
    }

    pub fn boundAs(self: *const Event, comptime T: type) T {
        return std.mem.bytesToValue(T, self.bound[0..@sizeOf(T)]);
    }

    /// The same event with the value a control sends. Null when the function
    /// takes another type. Called by the runtime, see `ui/payload.zig`.
    pub fn withPayload(self: Event, value: anytype) ?Event {
        const T = @TypeOf(value);
        // Such as work in the background that returns nothing.
        if (T == void) return if (self.takes == null) self else null;
        if (@sizeOf(T) > max_value) return null;
        if (self.takes != typeId(T)) return null;
        var out = self;
        out.sent = true;
        if (@sizeOf(T) > 0) @memcpy(out.value[0..@sizeOf(T)], std.mem.asBytes(&value));
        return out;
    }
};

/// A handler of `Target` that takes `Value`, or nothing when that is `void`.
pub fn Function(comptime Target: type, comptime Value: type) type {
    return if (Value == void) fn (*Target) void else fn (*Target, Value) void;
}

pub fn checkValue(comptime T: type) void {
    if (@sizeOf(T) > max_value) @compileError(std.fmt.comptimePrint(
        "{s} is {d} bytes, and a handler takes at most {d}: send a pointer to it",
        .{ @typeName(T), @sizeOf(T), max_value },
    ));
}

/// What a fallible handler's error ends up in: `onError` of the app when it
/// has one, the log otherwise.
pub fn report(target: anytype, err: anyerror) void {
    const Target = @typeInfo(@TypeOf(target)).pointer.child;
    if (@hasDecl(Target, "onError")) return target.onError(err);
    std.log.scoped(.zer0).err("{s}: {s}", .{ @typeName(Target), @errorName(err) });
}

/// A function with some of its parameters filled in, behind an address that
/// passes for the function that is left. See `UI.bind`.
pub const Bound = struct {
    /// Aligned as a function may have to be, for its address to pass for one.
    event: Event align(16),

    /// For a view that ran out of memory and is dropped.
    pub const nothing: Bound = .{ .event = .{
        .call = struct {
            fn call(_: *const Event) anyerror!void {}
        }.call,
        .target = @constCast(&@as(u8, 0)),
    } };
};

/// What `UI.bind` makes of `f` and the values for its first parameters after
/// the app.
pub fn Binding(comptime Target: type, comptime f: anytype, comptime Args: type) type {
    const info = switch (@typeInfo(@TypeOf(f))) {
        .@"fn" => |info| info,
        else => @compileError("bind takes a function of " ++ @typeName(Target)),
    };
    const params = info.param_types;
    if (params.len == 0 or params[0] != *Target) {
        @compileError("the first parameter of a handler here must be *" ++ @typeName(Target));
    }
    const given = if (isTuple(Args)) @typeInfo(Args).@"struct".field_names.len else 1;
    if (params.len < given + 1 or params.len > given + 2) {
        @compileError(std.fmt.comptimePrint(
            "this function takes {d} values after the app, and {d} were given. " ++
                "One may be left for the control to send",
            .{ params.len - 1, given },
        ));
    }
    const Left = if (params.len == given + 2) params[given + 1].? else void;
    comptime checkValue(Left);

    var types: [given]type = undefined;
    for (&types, params[1..][0..given]) |*T, param| T.* = param.?;
    const fixed = types;
    const Values = @Tuple(&fixed);
    if (@sizeOf(Values) > max_bound) @compileError(std.fmt.comptimePrint(
        "bind remembers at most {d} bytes, and these are {d}: bind an id or a pointer",
        .{ max_bound, @sizeOf(Values) },
    ));

    return struct {
        pub const Pointer = *const Function(Target, Left);

        pub fn event(target: *Target, args: Args) Event {
            var values: Values = undefined;
            if (comptime isTuple(Args)) {
                inline for (0..given) |i| values[i] = args[i];
            } else values[0] = args;
            var out: Event = .{
                .call = call,
                .target = target,
                .takes = if (Left == void) null else typeId(Left),
            };
            if (@sizeOf(Values) > 0) {
                @memcpy(out.bound[0..@sizeOf(Values)], std.mem.asBytes(&values));
            }
            return out;
        }

        fn call(self: *const Event) anyerror!void {
            const target: *Target = @ptrCast(@alignCast(self.target));
            const values = self.boundAs(Values);
            const result = if (Left == void)
                @call(.auto, f, .{target} ++ values)
            else
                @call(.auto, f, .{target} ++ values ++ .{self.valueAs(Left)});
            finish(target, result);
        }

        fn finish(target: *Target, result: anytype) void {
            if (@typeInfo(@TypeOf(result)) == .error_union) {
                result catch |err| report(target, err);
            }
        }
    };
}

fn isTuple(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct" => |info| info.is_tuple,
        else => false,
    };
}

test "an event calls its function with what was bound and what was sent" {
    const App = struct {
        sum: f32 = 0,
        failed: ?anyerror = null,

        fn add(self: *@This(), index: usize, sent: f32) void {
            self.sum += @as(f32, @floatFromInt(index)) + sent;
        }
        fn reset(self: *@This()) void {
            self.sum = 0;
        }
        fn save(_: *@This(), _: u8, _: u8) !void {
            return error.DiskFull;
        }
        pub fn onError(self: *@This(), err: anyerror) void {
            self.failed = err;
        }
    };
    var app: App = .{};
    const add = Binding(App, App.add, usize).event(&app, 3);
    try std.testing.expectEqual(null, add.withPayload(true));
    try add.withPayload(@as(f32, 0.5)).?.run();
    try std.testing.expectEqual(3.5, app.sum);

    try Event.of(App, void, &app, App.reset).run();
    try std.testing.expectEqual(0, app.sum);

    try Binding(App, App.save, struct { u8, u8 }).event(&app, .{ 1, 2 }).run();
    try std.testing.expectEqual(error.DiskFull, app.failed.?);
}
