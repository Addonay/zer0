//! The values of a form, and which of its problems to show yet.
const std = @import("std");

/// `Values` is a struct with a default for every field and a function that
/// says what is wrong with one. A problem shows once its field was changed or
/// the form was sent, and not before anything was typed.
///
/// ```zig
/// const Details = struct {
///     name: zer0.TextBuffer(64) = .{},
///     age: f64 = 18,
///
///     pub fn problem(self: *const Details, field: std.meta.FieldEnum(Details)) []const u8 {
///         return switch (field) {
///             .name => if (self.name.len == 0) "A name is needed." else "",
///             .age => if (self.age < 18) "You have to be 18." else "",
///         };
///     }
/// };
///
/// form: zer0.Form(Details) = .{},
/// ```
pub fn Form(comptime Values: type) type {
    return struct {
        const Self = @This();
        pub const Field = std.meta.FieldEnum(Values);

        values: Values = .{},
        changed: std.EnumSet(Field) = .empty,
        /// The user tried to send it.
        sent: bool = false,

        /// A new value from a control. A `TextBuffer` keeps a copy.
        pub fn set(self: *Self, comptime field: Field, value: anytype) void {
            const slot = &@field(self.values, @tagName(field));
            const Slot = @TypeOf(slot.*);
            switch (@typeInfo(Slot)) {
                .@"struct" => if (@hasDecl(Slot, "set")) slot.set(value) else {
                    slot.* = value;
                },
                else => slot.* = value,
            }
            self.changed.insert(field);
        }

        /// What to show as wrong with a field, or "": the `.problem` of a
        /// `UI.field`.
        pub fn problem(self: *const Self, field: Field) []const u8 {
            if (!self.sent and !self.changed.contains(field)) return "";
            return self.values.problem(field);
        }

        /// Whether nothing is wrong with any field.
        pub fn isValid(self: *const Self) bool {
            for (std.enums.values(Field)) |field| {
                if (self.values.problem(field).len > 0) return false;
            }
            return true;
        }

        /// Whether it can be sent. All problems show from now on.
        pub fn submit(self: *Self) bool {
            self.sent = true;
            return self.isValid();
        }

        /// Whether the field was changed since the form was made or reset.
        pub fn isChanged(self: *const Self) bool {
            return self.changed.count() > 0;
        }

        /// Back to how it was at first.
        pub fn reset(self: *Self) void {
            self.* = .{};
        }
    };
}

test "problems show after a change, or when it is sent" {
    const t = std.testing;
    const Details = struct {
        name: @import("text_buffer.zig").TextBuffer(8) = .{},
        age: f64 = 3,

        pub fn problem(self: *const @This(), field: std.meta.FieldEnum(@This())) []const u8 {
            return switch (field) {
                .name => if (self.name.len == 0) "name" else "",
                .age => if (self.age < 18) "age" else "",
            };
        }
    };
    var form: Form(Details) = .{};
    try t.expectEqualStrings("", form.problem(.age));
    form.set(.age, 4);
    try t.expectEqualStrings("age", form.problem(.age));
    try t.expectEqualStrings("", form.problem(.name));
    try t.expect(!form.submit());
    try t.expectEqualStrings("name", form.problem(.name));
    form.set(.name, "Ada");
    form.set(.age, 36);
    try t.expect(form.submit() and form.isChanged());
    form.reset();
    try t.expect(!form.isChanged() and !form.sent);
}
