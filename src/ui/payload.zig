//! Actions that carry a control's new value: `.change = .to(.volume_changed)`
//! delivers `.{ .volume_changed = 65 }` to `App.onAction`.
const std = @import("std");

/// An action whose payload zer0 fills in when the control fires. `to` rejects
/// a tag with the wrong payload type at compile time.
pub fn Handler(comptime Action: type, comptime Payload: type) type {
    return struct {
        action: Action,

        /// The action that takes the value: `.to(.volume)` for `volume: f32` in
        /// the `Action` union. Checked when compiling.
        pub fn to(comptime tag: anytype) @This() {
            const name = @tagName(tag);
            const placeholder: Payload = if (Payload == []const u8)
                ""
            else if (@typeInfo(Payload) == .error_union)
                error.Pending
            else
                std.mem.zeroes(Payload);
            if (@typeInfo(Action) != .@"union" or !@hasField(Action, name)) {
                @compileError("Action needs a variant `" ++ name ++ ": " ++ @typeName(Payload) ++ "`");
            }
            if (@FieldType(Action, name) != Payload) {
                @compileError("Action." ++ name ++ " must carry " ++ @typeName(Payload) ++ ", found " ++ @typeName(@FieldType(Action, name)));
            }
            return .{ .action = @unionInit(Action, name, placeholder) };
        }
    };
}

/// Replace the payload of `action`, looking through the wrappers that
/// `View.child` adds. Null when no variant on the path carries `Payload`.
///
/// An action that is not a union says itself how it takes a value, with
/// `pub fn withPayload(self: Action, value: anytype) ?Action`.
pub fn withPayload(comptime Action: type, action: Action, payload: anytype) ?Action {
    if (@typeInfo(Action) == .@"struct" and @hasDecl(Action, "withPayload")) return action.withPayload(payload);
    const info = @typeInfo(Action);
    if (info != .@"union" or info.@"union".tag_type == null) return null;
    switch (action) {
        inline else => |inner, tag| {
            const Inner = @TypeOf(inner);
            if (Inner == @TypeOf(payload)) return @unionInit(Action, @tagName(tag), payload);
            if (@typeInfo(Inner) != .@"union") return null;
            const filled = withPayload(Inner, inner, payload) orelse return null;
            return @unionInit(Action, @tagName(tag), filled);
        },
    }
}

test "payload reaches plain and wrapped actions" {
    const Child = union(enum) { volume: f32, name: []const u8, close };
    const Parent = union(enum) { child: Child, quit };

    const volume = Handler(Child, f32).to(.volume);
    try std.testing.expectEqual(@as(f32, 65), withPayload(Child, volume.action, @as(f32, 65)).?.volume);

    const wrapped: Parent = .{ .child = Handler(Child, []const u8).to(.name).action };
    try std.testing.expectEqualStrings("zer0", withPayload(Parent, wrapped, @as([]const u8, "zer0")).?.child.name);

    try std.testing.expect(withPayload(Parent, .quit, @as(f32, 1)) == null);
    try std.testing.expect(withPayload(Parent, .{ .child = .close }, @as(f32, 1)) == null);
}
