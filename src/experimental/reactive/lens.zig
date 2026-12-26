//! Composable typed lenses (`Lens(S, A)`) and fine-grained `StructStore(S)`
//! records so updating one field only wakes observers reading that field.
const std = @import("std");
const equality = @import("../../reactive/equality.zig");
const graph_mod = @import("../../reactive/graph.zig");
const reads_mod = @import("../../reactive/reads.zig");
const cell_mod = @import("../../reactive/cell.zig");
const memo_mod = @import("../../reactive/memo.zig");
const tx_mod = @import("../../reactive/tx.zig");
const scope_mod = @import("../../reactive/scope.zig");

/// Functional optic projecting field `A` out of immutable value `S`.
pub fn Lens(comptime S: type, comptime A: type) type {
    return struct {
        get_fn: *const fn (S) A,
        set_fn: *const fn (S, A) S,

        const Self = @This();

        pub fn get(self: Self, whole: S) A {
            return self.get_fn(whole);
        }

        pub fn set(self: Self, whole: S, part: A) S {
            return self.set_fn(whole, part);
        }

        pub fn modify(self: Self, whole: S, comptime f: fn (A) A) S {
            return self.set_fn(whole, f(self.get_fn(whole)));
        }

        /// Focus a `Cell(S)` into a read-only `Memo(A)` view.
        pub fn view(self: Self, scope: scope_mod.Scope, source: cell_mod.Read(S)) !memo_mod.Memo(A) {
            const Ctx = struct {
                src: cell_mod.Read(S),
                lens: Self,
                fn compute(r: *reads_mod.Reads, c: @This()) anyerror!A {
                    return c.lens.get(try r.get(c.src));
                }
            };
            return scope.memo(A, Ctx{ .src = source, .lens = self }, Ctx.compute);
        }

        /// Write through this lens into `cell` inside an active `Tx`.
        pub fn writeTx(self: Self, tx: *tx_mod.Tx, cell: cell_mod.Cell(S), part: A) !void {
            const cur = try tx.get(cell);
            const next = self.set_fn(cur, part);
            try tx.set(cell, next);
        }
    };
}

/// Generate a typed `Lens(S, FieldType)` for struct field `name` at comptime.
pub fn fieldLens(comptime S: type, comptime name: []const u8) Lens(S, @FieldType(S, name)) {
    const F = @FieldType(S, name);
    return .{
        .get_fn = struct {
            fn get(s: S) F {
                return @field(s, name);
            }
        }.get,
        .set_fn = struct {
            fn set(s: S, v: F) S {
                var copy = s;
                @field(copy, name) = v;
                return copy;
            }
        }.set,
    };
}

/// Compose `outer: Lens(S, A)` with `inner: Lens(A, B)` into `Lens(S, B)`.
pub fn compose(
    comptime S: type,
    comptime A: type,
    comptime B: type,
    comptime outer: Lens(S, A),
    comptime inner: Lens(A, B),
) Lens(S, B) {
    return .{
        .get_fn = struct {
            fn get(s: S) B {
                return inner.get(outer.get(s));
            }
        }.get,
        .set_fn = struct {
            fn set(s: S, b: B) S {
                const updated_a = inner.set(outer.get(s), b);
                return outer.set(s, updated_a);
            }
        }.set,
    };
}

/// Fine-grained reactive struct store: stores one independent `Cell` per field
/// of `S` so writing field `x` never invalidates or wakes observers of field `y`.
pub fn StructStore(comptime S: type) type {
    const info = @typeInfo(S).@"struct";
    const field_count = info.field_names.len;

    return struct {
        graph: *graph_mod.Graph,
        /// Stores raw typed cell IDs indexed identically to `info.field_names`.
        node_ids: [field_count]@import("../../reactive/ids.zig").CellId,

        const Self = @This();

        pub fn init(scope: scope_mod.Scope, initial: S) !Self {
            var node_ids: [field_count]@import("../../reactive/ids.zig").CellId = undefined;
            inline for (info.field_names, info.field_types, 0..) |name, F, idx| {
                const c = try scope.cell(F, @field(initial, name));
                node_ids[idx] = c.id;
            }
            return .{
                .graph = scope.graph(),
                .node_ids = node_ids,
            };
        }

        fn fieldIndex(comptime name: []const u8) comptime_int {
            inline for (info.field_names, 0..) |fname, i| {
                if (std.mem.eql(u8, fname, name)) return i;
            }
            @compileError("StructStore has no field named " ++ name);
        }

        /// Return the typed mutable `Cell(FieldType)` for field `name`.
        pub fn field(self: *const Self, comptime name: []const u8) cell_mod.Cell(@FieldType(S, name)) {
            const idx = comptime fieldIndex(name);
            return .{ .id = self.node_ids[idx], .graph = self.graph };
        }

        /// Return the read-only `Read(FieldType)` for field `name`.
        pub fn readField(self: *const Self, comptime name: []const u8) cell_mod.Read(@FieldType(S, name)) {
            return self.field(name).readOnly();
        }

        /// Read a single field snapshot without subscribing.
        pub fn get(self: *const Self, comptime name: []const u8) !@FieldType(S, name) {
            return self.field(name).peek(self.graph);
        }

        /// Atomically snapshot the whole struct from all field cells.
        pub fn snapshot(self: *const Self) !S {
            var out: S = undefined;
            inline for (info.field_names, info.field_types, 0..) |name, F, idx| {
                const c: cell_mod.Cell(F) = .{ .id = self.node_ids[idx], .graph = self.graph };
                @field(out, name) = try c.peek(self.graph);
            }
            return out;
        }

        /// Atomically write the entire struct inside a single transaction; only
        /// fields that actually changed propagate to their subscribers.
        pub fn setAll(self: *const Self, next: S) !tx_mod.Tx.CommitResult {
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            inline for (info.field_names, info.field_types, 0..) |name, F, idx| {
                const c: cell_mod.Cell(F) = .{ .id = self.node_ids[idx], .graph = self.graph };
                try tx.set(c, @field(next, name));
            }
            return tx.commit();
        }

        /// Write a single field in its own transaction.
        pub fn setField(self: *const Self, comptime name: []const u8, value: @FieldType(S, name)) !tx_mod.Tx.CommitResult {
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.field(name), value);
            return tx.commit();
        }

        /// Check equality across all fields using reactive value equality.
        pub fn eqlValues(a: S, b: S) bool {
            return equality.valueEql(S, a, b);
        }
    };
}

test "composed lens reads and writes nested immutable structs" {
    const Address = struct { city: []const u8, zip: u32 };
    const Profile = struct { name: []const u8, addr: Address };

    const profile_zip = comptime compose(
        Profile,
        Address,
        u32,
        fieldLens(Profile, "addr"),
        fieldLens(Address, "zip"),
    );

    const p: Profile = .{ .name = "Ada", .addr = .{ .city = "London", .zip = 10001 } };
    try std.testing.expectEqual(@as(u32, 10001), profile_zip.get(p));
    const p2 = profile_zip.set(p, 94107);
    try std.testing.expectEqual(@as(u32, 94107), p2.addr.zip);
    try std.testing.expectEqualStrings("London", p2.addr.city);
    try std.testing.expectEqualStrings("Ada", p2.name);
}

test "struct store isolates field notifications cleanly" {
    const batch = @import("../../reactive/batch.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();
    const root = try scopes.createRoot();

    const Settings = struct { theme: u32, zoom: f32, sidebar_open: bool };
    const store = try StructStore(Settings).init(root, .{ .theme = 1, .zoom = 1.0, .sidebar_open = true });

    var zoom_runs: usize = 0;
    const Obs = struct {
        zoom: cell_mod.Read(f32),
        runs: *usize,
        fn run(r: *reads_mod.Reads, s: @This()) anyerror!?graph_mod.CleanupFn {
            _ = try r.get(s.zoom);
            s.runs.* += 1;
            return null;
        }
    };
    const fx = try root.effect(Obs{ .zoom = store.readField("zoom"), .runs = &zoom_runs }, Obs.run);
    _ = try g.runEffectIfNeeded(@import("../../reactive/ids.zig").toNodeId(fx));
    try std.testing.expectEqual(@as(usize, 1), zoom_runs);

    // Updating `theme` must NOT wake the `zoom` observer!
    _ = try store.setField("theme", 2);
    _ = try g.flushEffects();
    try std.testing.expectEqual(@as(usize, 1), zoom_runs);

    // Updating `zoom` wakes it immediately.
    _ = try batch.setAndFlush(&g, store.field("zoom"), 1.5);
    try std.testing.expectEqual(@as(usize, 2), zoom_runs);

    const snap = try store.snapshot();
    try std.testing.expectEqual(@as(u32, 2), snap.theme);
    try std.testing.expectEqual(@as(f32, 1.5), snap.zoom);
    try std.testing.expectEqual(true, snap.sidebar_open);
}
