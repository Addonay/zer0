//! What an app keeps when it is hot-reloaded: its fields without pointers, by
//! name and type, and what its own `saveState` adds.
const std = @import("std");
const reactive = @import("../reactive/root.zig");

pub const EntryKind = enum(u8) {
    pod = 0,
    custom = 1,
};

pub const Entry = struct {
    name: []u8,
    type_id: reactive.ids.TypeId,
    kind: EntryKind,
    bytes: []u8,
};

/// Host-allocator-owned keyed snapshot bag surviving across guest `.so` reloads.
/// Holds zero pointers into any guest `.so` `.text` or `.rodata` section.
pub const StateBag = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(Entry) = .empty,

    pub fn init(allocator: std.mem.Allocator) StateBag {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *StateBag) void {
        self.clear();
        self.entries.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn clear(self: *StateBag) void {
        for (self.entries.items) |e| {
            self.allocator.free(e.name);
            if (e.bytes.len > 0) self.allocator.free(e.bytes);
        }
        self.entries.clearRetainingCapacity();
    }

    pub fn put(
        self: *StateBag,
        name: []const u8,
        kind: EntryKind,
        type_id: reactive.ids.TypeId,
        bytes: []const u8,
    ) !void {
        for (self.entries.items) |*e| {
            if (e.kind == kind and std.mem.eql(u8, e.name, name)) {
                const dup_bytes: []u8 = if (bytes.len > 0) try self.allocator.dupe(u8, bytes) else @constCast(&[_]u8{});
                if (e.bytes.len > 0) self.allocator.free(e.bytes);
                e.type_id = type_id;
                e.bytes = dup_bytes;
                return;
            }
        }
        const dup_name = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(dup_name);
        const dup_bytes: []u8 = if (bytes.len > 0) try self.allocator.dupe(u8, bytes) else @constCast(&[_]u8{});
        errdefer if (dup_bytes.len > 0) self.allocator.free(dup_bytes);
        try self.entries.append(self.allocator, .{
            .name = dup_name,
            .type_id = type_id,
            .kind = kind,
            .bytes = dup_bytes,
        });
    }

    pub fn find(
        self: *const StateBag,
        name: []const u8,
        kind: EntryKind,
        type_id: reactive.ids.TypeId,
    ) ?[]const u8 {
        for (self.entries.items) |e| {
            if (e.kind == kind and e.type_id.eql(type_id) and std.mem.eql(u8, e.name, name)) {
                return e.bytes;
            }
        }
        return null;
    }

    pub fn findCustom(self: *const StateBag, name: []const u8) ?[]const u8 {
        for (self.entries.items) |e| {
            if (e.kind == .custom and std.mem.eql(u8, e.name, name)) {
                return e.bytes;
            }
        }
        return null;
    }
};

/// What `pub fn saveState(self: *App, to: *zer0.StateWriter) !void` writes to.
pub const StateWriter = struct {
    bag: *StateBag,

    pub fn putBytes(self: *StateWriter, key: []const u8, bytes: []const u8) !void {
        try self.bag.put(key, .custom, reactive.ids.TypeId.of([]const u8), bytes);
    }

    pub fn putValue(self: *StateWriter, key: []const u8, comptime T: type, value: T) !void {
        comptime {
            if (!isPodType(T)) @compileError("StateWriter.putValue requires a pointer-free POD type");
        }
        try self.bag.put(key, .custom, reactive.ids.TypeId.of(T), std.mem.asBytes(&value));
    }
};

/// What `pub fn loadState(self: *App, from: *const zer0.StateReader) !void`
/// reads from.
pub const StateReader = struct {
    bag: *const StateBag,

    pub fn getBytes(self: *const StateReader, key: []const u8) ?[]const u8 {
        return self.bag.findCustom(key);
    }

    pub fn getValue(self: *const StateReader, key: []const u8, comptime T: type) ?T {
        comptime {
            if (!isPodType(T)) @compileError("StateReader.getValue requires a pointer-free POD type");
        }
        const raw = self.bag.find(key, .custom, reactive.ids.TypeId.of(T)) orelse return null;
        if (raw.len != @sizeOf(T)) return null;
        var out: T = undefined;
        @memcpy(std.mem.asBytes(&out), raw);
        return out;
    }
};

/// Returns `true` if `T` is a plain-old-data value with zero pointers, slices,
/// allocators, or reactive handles (safe to serialize by value across reloads).
pub fn isPodType(comptime T: type) bool {
    @setEvalBranchQuota(20_000);
    return switch (@typeInfo(T)) {
        .void, .bool, .int, .float, .@"enum" => true,
        .optional => |o| isPodType(o.child),
        .array => |a| isPodType(a.child),
        .vector => |v| isPodType(v.child),
        .@"struct" => |s| blk: {
            inline for (s.field_types, s.field_attrs) |F, attrs| {
                if (attrs.@"comptime") continue;
                if (!isPodType(F)) break :blk false;
            }
            break :blk true;
        },
        .@"union" => |u| blk: {
            if (u.tag_type == null) break :blk false;
            inline for (u.field_types) |F| {
                if (!isPodType(F)) break :blk false;
            }
            break :blk true;
        },
        else => false,
    };
}

fn hashSchemaStruct(comptime T: type, h: *u64) void {
    @setEvalBranchQuota(20_000);
    const mix = struct {
        fn u(acc: *u64, v: u64) void {
            acc.* ^= v;
            acc.* *%= 0x100000001b3;
        }
        fn bytes(acc: *u64, b: []const u8) void {
            for (b) |c| {
                acc.* ^= c;
                acc.* *%= 0x100000001b3;
            }
            acc.* ^= 0xff;
            acc.* *%= 0x100000001b3;
        }
    };
    const info = @typeInfo(T);
    switch (info) {
        .@"struct" => |s| {
            mix.u(h, @sizeOf(T));
            mix.u(h, @alignOf(T));
            mix.u(h, s.field_names.len);
            inline for (s.field_names, s.field_types, s.field_attrs) |fname, F, attrs| {
                if (attrs.@"comptime") continue;
                mix.bytes(h, fname);
                mix.u(h, @offsetOf(T, fname));
                const ftid = reactive.ids.TypeId.of(F);
                mix.u(h, ftid.hash_lo);
                mix.u(h, ftid.hash_hi);
            }
        },
        .@"union" => |u| {
            mix.u(h, @sizeOf(T));
            mix.u(h, u.field_names.len);
            inline for (u.field_names, u.field_types) |fname, F| {
                mix.bytes(h, fname);
                const ftid = reactive.ids.TypeId.of(F);
                mix.u(h, ftid.hash_lo);
                mix.u(h, ftid.hash_hi);
            }
        },
        .@"enum" => |e| {
            mix.u(h, e.field_names.len);
            inline for (e.field_names, e.field_values) |fname, fval| {
                mix.bytes(h, fname);
                mix.u(h, @as(u64, @truncate(@as(u128, @bitCast(@as(i128, fval))))));
            }
        },
        else => {
            const tid = reactive.ids.TypeId.of(T);
            mix.u(h, tid.hash_lo);
            mix.u(h, tid.hash_hi);
        },
    }
}

/// Changes when the fields of `App` do.
pub fn schemaOf(comptime App: type) u64 {
    return comptime blk: {
        var h: u64 = 0xcbf29ce484222325;
        hashSchemaStruct(App, &h);
        break :blk h;
    };
}

/// A component keeps its state as the app does. What is in any other struct
/// with pointers may not make sense without them.
fn isComponent(comptime T: type) bool {
    return @typeInfo(T) == .@"struct" and @hasDecl(T, "view");
}

pub fn capture(
    comptime App: type,
    comptime at: []const u8,
    app: *App,
    bag: *StateBag,
) !void {
    const info = @typeInfo(App).@"struct";
    inline for (info.field_names, info.field_types, info.field_attrs) |name, F, attrs| {
        if (attrs.@"comptime") continue;
        const field = &@field(app, name);
        if (comptime isPodType(F)) {
            const id = reactive.ids.TypeId.of(F);
            try bag.put(at ++ name, .pod, id, std.mem.asBytes(field));
        } else if (comptime isComponent(F)) try capture(F, at ++ name ++ ".", field, bag);
    }
    if (@hasDecl(App, "saveState")) {
        var writer: StateWriter = .{ .bag = bag };
        try app.saveState(&writer);
    }
}

/// Returns how many fields got their value back.
pub fn restore(
    comptime App: type,
    comptime at: []const u8,
    app: *App,
    bag: *const StateBag,
) !usize {
    var count: usize = 0;
    const info = @typeInfo(App).@"struct";
    inline for (info.field_names, info.field_types, info.field_attrs) |name, F, attrs| {
        if (attrs.@"comptime") continue;
        const field = &@field(app, name);
        if (comptime isPodType(F)) {
            const id = reactive.ids.TypeId.of(F);
            if (bag.find(at ++ name, .pod, id)) |bytes| if (bytes.len == @sizeOf(F)) {
                @memcpy(std.mem.asBytes(field), bytes);
                count += 1;
            };
        } else if (comptime isComponent(F)) {
            count += try restore(F, at ++ name ++ ".", field, bag);
        }
    }
    if (@hasDecl(App, "loadState")) {
        const reader: StateReader = .{ .bag = bag };
        try app.loadState(&reader);
    }
    return count;
}
