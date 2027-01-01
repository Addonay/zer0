//! Laying one value over another.

/// `base` with everything `patch` sets on top. An optional that is not null is
/// set, and so is a slice that is not empty. Structs are merged field by field,
/// and what an array holds comes after what the other does.
///
/// A struct with two fields for one thing, such as an edge and all edges, has
/// a `yield` that clears what the patch says in the other way.
pub fn merge(base: anytype, patch: @TypeOf(base)) @TypeOf(base) {
    var out = base;
    over(@TypeOf(base), &out, &patch);
    return out;
}

/// As `merge`, in place: the values are large and there are many of them.
pub fn over(comptime T: type, out: *T, patch: *const T) void {
    switch (@typeInfo(T)) {
        .optional => if (patch.* != null) {
            out.* = patch.*;
        },
        .pointer => if (patch.len > 0) {
            out.* = patch.*;
        },
        .@"struct" => |info| {
            if (@hasDecl(T, "yield")) out.yield(patch.*);
            inline for (info.field_names) |name| {
                over(@FieldType(T, name), &@field(out, name), &@field(patch, name));
            }
        },
        .array => {
            var n: usize = 0;
            while (n < out.len and isSet(out[n])) n += 1;
            for (patch) |one| {
                if (!isSet(one)) continue;
                if (n == out.len) @panic("too many themes or theme styles on top of each other");
                out[n] = one;
                n += 1;
            }
        },
        else => @compileError("a theme needs optional fields, as " ++
            "`height: ?f32 = null`, to tell what is set: got " ++ @typeName(T)),
    }
}

fn isSet(value: anytype) bool {
    return if (@typeInfo(@TypeOf(value)) == .optional) value != null else value.len > 0;
}
