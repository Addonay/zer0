//! Host-owned keyed state snapshots & automatic comptime schema migration for
//! zer0 HMR. Captures `reactive.Cell(T)` values, POD struct/primitive fields,
//! and optional custom `saveHmrState`/`loadHmrState` entries into a host-owned
//! `StateBag` before guest teardown, then restores all name+type-matching fields
//! into the newly loaded guest (even when fields were added, removed, or
//! reordered across reloads).
const std = @import("std");
const reactive = @import("../reactive/root.zig");

pub const EntryKind = enum(u8) {
    pod = 0,
    cell_pod = 1,
    custom = 2,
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

/// Ergonomic writer passed to optional `App.saveHmrState(self, writer)`.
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

/// Ergonomic reader passed to optional `App.loadHmrState(self, reader)`.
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
            // Exclude reactive handle wrappers (`Cell`, `Memo`, `Read`, `Effect`, etc.)
            // and host handles so they are handled via their dedicated reactive path.
            if (@hasDecl(T, "ValueType") and (@hasField(T, "id") or @hasField(T, "node"))) break :blk false;
            if (isReactiveHandleType(T)) break :blk false;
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

fn isReactiveHandleType(comptime T: type) bool {
    return T == reactive.ids.NodeId or
        T == reactive.ids.CellId or
        T == reactive.ids.MemoId or
        T == reactive.ids.EffectId or
        T == reactive.ids.ScopeId or
        T == reactive.ids.BindingId or
        T == reactive.ids.ExternalId or
        T == reactive.ids.ResourceId or
        T == reactive.Effect;
}

/// Detects `zer0.reactive.Cell(V)` handles at comptime.
pub fn isCellType(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct") return false;
    if (!@hasDecl(T, "ValueType")) return false;
    if (!@hasField(T, "id")) return false;
    return @FieldType(T, "id") == reactive.ids.CellId;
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

/// Comptime structural fingerprint of `App` and `App.Action` (independent of
/// module/type name) used to report whether a reload preserved or changed the
/// app's data schema.
pub fn appSchemaHash(comptime App: type) u64 {
    return comptime blk: {
        var h: u64 = 0xcbf29ce484222325;
        hashSchemaStruct(App, &h);
        if (@hasDecl(App, "Action")) {
            hashSchemaStruct(App.Action, &h);
        }
        break :blk h;
    };
}

/// Capture all `reactive.Cell(POD)` fields, POD struct fields, and optional
/// `saveHmrState` entries from `app` into `bag`.
pub fn captureAppState(
    comptime App: type,
    app: *const App,
    graph: *reactive.Graph,
    bag: *StateBag,
) !void {
    bag.clear();
    const info = @typeInfo(App).@"struct";
    inline for (info.field_names, info.field_types, info.field_attrs) |fname, F, attrs| {
        if (attrs.@"comptime") continue;
        if (comptime isCellType(F)) {
            const V = F.ValueType;
            if (comptime isPodType(V)) {
                const cell = @field(app, fname);
                if (cell.peek(graph)) |val| {
                    var copy = val;
                    try bag.put(fname, .cell_pod, reactive.ids.TypeId.of(V), std.mem.asBytes(&copy));
                } else |_| {}
            }
        } else if (comptime isPodType(F)) {
            var copy = @field(app, fname);
            try bag.put(fname, .pod, reactive.ids.TypeId.of(F), std.mem.asBytes(&copy));
        }
    }
    if (@hasDecl(App, "saveHmrState")) {
        var writer: StateWriter = .{ .bag = bag };
        try app.saveHmrState(&writer);
    }
}

/// Restore all name+type-matching `reactive.Cell(POD)` fields (inside a single
/// reactive `Tx`), POD struct fields, and optional `loadHmrState` entries into
/// a freshly initialized `app`. Returns the number of automatically restored fields.
pub fn restoreAppState(
    comptime App: type,
    app: *App,
    graph: *reactive.Graph,
    bag: *const StateBag,
) !usize {
    var restored: usize = 0;
    const info = @typeInfo(App).@"struct";

    var tx = try reactive.Tx.begin(graph);
    defer tx.deinit();

    inline for (info.field_names, info.field_types, info.field_attrs) |fname, F, attrs| {
        if (attrs.@"comptime") continue;
        if (comptime isCellType(F)) {
            const V = F.ValueType;
            if (comptime isPodType(V)) {
                if (bag.find(fname, .cell_pod, reactive.ids.TypeId.of(V))) |raw| {
                    if (raw.len == @sizeOf(V)) {
                        var val: V = undefined;
                        @memcpy(std.mem.asBytes(&val), raw);
                        _ = try tx.set(@field(app, fname), val);
                        restored += 1;
                    }
                }
            }
        } else if (comptime isPodType(F)) {
            if (bag.find(fname, .pod, reactive.ids.TypeId.of(F))) |raw| {
                if (raw.len == @sizeOf(F)) {
                    var val: F = undefined;
                    @memcpy(std.mem.asBytes(&val), raw);
                    @field(app, fname) = val;
                    restored += 1;
                }
            }
        }
    }

    _ = try tx.commit();

    if (@hasDecl(App, "loadHmrState")) {
        const reader: StateReader = .{ .bag = bag };
        try app.loadHmrState(&reader);
    }

    return restored;
}
