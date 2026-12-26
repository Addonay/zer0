//! Ergonomic reactive signal combinators built directly on `Graph`, `Cell`,
//! `Memo`, and `Scope`: `map`, `combine2`, `combine3`, `select`, `distinct`,
//! `previous`, `fold`, `clamp`, `toggle`, `when`, and `switchMap`.
const std = @import("std");
const ids = @import("../../reactive/ids.zig");
const equality = @import("../../reactive/equality.zig");
const graph_mod = @import("../../reactive/graph.zig");
const reads_mod = @import("../../reactive/reads.zig");
const cell_mod = @import("../../reactive/cell.zig");
const memo_mod = @import("../../reactive/memo.zig");
const tx_mod = @import("../../reactive/tx.zig");
const scope_mod = @import("../../reactive/scope.zig");

/// Transform a `Read(A)` into a derived `Memo(B)` with `map_fn`.
pub fn map(
    comptime A: type,
    comptime B: type,
    scope: scope_mod.Scope,
    source: cell_mod.Read(A),
    comptime map_fn: fn (A) B,
) !memo_mod.Memo(B) {
    const Ctx = struct {
        src: cell_mod.Read(A),
        fn compute(r: *reads_mod.Reads, c: @This()) anyerror!B {
            return map_fn(try r.get(c.src));
        }
    };
    return scope.memo(B, Ctx{ .src = source }, Ctx.compute);
}

/// Transform a `Read(A)` with an explicit context value into `Memo(B)`.
pub fn mapWith(
    comptime A: type,
    comptime B: type,
    scope: scope_mod.Scope,
    source: cell_mod.Read(A),
    ctx: anytype,
    comptime map_fn: fn (@TypeOf(ctx), A) B,
) !memo_mod.Memo(B) {
    const Ctx = struct {
        src: cell_mod.Read(A),
        user: @TypeOf(ctx),
        fn compute(r: *reads_mod.Reads, c: @This()) anyerror!B {
            return map_fn(c.user, try r.get(c.src));
        }
    };
    return scope.memo(B, Ctx{ .src = source, .user = ctx }, Ctx.compute);
}

/// Derive `Memo(Out)` from two independent sources.
pub fn combine2(
    comptime A: type,
    comptime B: type,
    comptime Out: type,
    scope: scope_mod.Scope,
    first: cell_mod.Read(A),
    second: cell_mod.Read(B),
    comptime combine_fn: fn (A, B) Out,
) !memo_mod.Memo(Out) {
    const Ctx = struct {
        a: cell_mod.Read(A),
        b: cell_mod.Read(B),
        fn compute(r: *reads_mod.Reads, c: @This()) anyerror!Out {
            const va = try r.get(c.a);
            const vb = try r.get(c.b);
            return combine_fn(va, vb);
        }
    };
    return scope.memo(Out, Ctx{ .a = first, .b = second }, Ctx.compute);
}

/// Derive `Memo(Out)` from three independent sources.
pub fn combine3(
    comptime A: type,
    comptime B: type,
    comptime C: type,
    comptime Out: type,
    scope: scope_mod.Scope,
    first: cell_mod.Read(A),
    second: cell_mod.Read(B),
    third: cell_mod.Read(C),
    comptime combine_fn: fn (A, B, C) Out,
) !memo_mod.Memo(Out) {
    const Ctx = struct {
        a: cell_mod.Read(A),
        b: cell_mod.Read(B),
        c: cell_mod.Read(C),
        fn compute(r: *reads_mod.Reads, s: @This()) anyerror!Out {
            const va = try r.get(s.a);
            const vb = try r.get(s.b);
            const vc = try r.get(s.c);
            return combine_fn(va, vb, vc);
        }
    };
    return scope.memo(Out, Ctx{ .a = first, .b = second, .c = third }, Ctx.compute);
}

/// Project one struct field out of `Read(S)` so changes to sibling fields
/// compare equal on the projected output and stop propagation.
pub fn selectField(
    comptime S: type,
    comptime field_name: []const u8,
    scope: scope_mod.Scope,
    source: cell_mod.Read(S),
) !memo_mod.Memo(@FieldType(S, field_name)) {
    const F = @FieldType(S, field_name);
    const Ctx = struct {
        src: cell_mod.Read(S),
        fn compute(r: *reads_mod.Reads, c: @This()) anyerror!F {
            const s = try r.get(c.src);
            return @field(s, field_name);
        }
    };
    return scope.memo(F, Ctx{ .src = source }, Ctx.compute);
}

/// Deduplicate a source using a custom equality comparator.
pub fn distinctBy(
    comptime T: type,
    scope: scope_mod.Scope,
    source: cell_mod.Read(T),
    comptime eql_fn: fn (T, T) bool,
) !memo_mod.Memo(T) {
    const Ctx = struct {
        src: cell_mod.Read(T),
        fn compute(r: *reads_mod.Reads, c: @This()) anyerror!T {
            return r.get(c.src);
        }
    };
    return scope.memoWithPolicy(
        T,
        Ctx{ .src = source },
        Ctx.compute,
        equality.customPolicy(T, eql_fn),
    );
}

/// Dynamic switch signal: reads `selector`, picks either `when_true` or
/// `when_false`, and automatically unsubscribes from the inactive branch.
pub fn selectBranch(
    comptime T: type,
    scope: scope_mod.Scope,
    condition: cell_mod.Read(bool),
    when_true: cell_mod.Read(T),
    when_false: cell_mod.Read(T),
) !memo_mod.Memo(T) {
    const Ctx = struct {
        cond: cell_mod.Read(bool),
        t: cell_mod.Read(T),
        f: cell_mod.Read(T),
        fn compute(r: *reads_mod.Reads, c: @This()) anyerror!T {
            if (try r.get(c.cond)) return r.get(c.t);
            return r.get(c.f);
        }
    };
    return scope.memo(T, Ctx{ .cond = condition, .t = when_true, .f = when_false }, Ctx.compute);
}

/// Clamp a numeric source into `[min_val, max_val]`.
pub fn clamp(
    comptime T: type,
    scope: scope_mod.Scope,
    source: cell_mod.Read(T),
    min_val: T,
    max_val: T,
) !memo_mod.Memo(T) {
    const Ctx = struct {
        src: cell_mod.Read(T),
        lo: T,
        hi: T,
        fn compute(r: *reads_mod.Reads, c: @This()) anyerror!T {
            const v = try r.get(c.src);
            return std.math.clamp(v, c.lo, c.hi);
        }
    };
    return scope.memo(T, Ctx{ .src = source, .lo = min_val, .hi = max_val }, Ctx.compute);
}

/// Flip a boolean cell inside a transaction and return the new value.
pub fn toggle(graph: *graph_mod.Graph, flag: cell_mod.Cell(bool)) !bool {
    var tx = try tx_mod.Tx.begin(graph);
    defer tx.deinit();
    const next = !(try tx.get(flag));
    try tx.set(flag, next);
    _ = try tx.commit();
    return next;
}

/// Pair of `{ prev, curr }` updated whenever `source` moves.
pub fn Transition(comptime T: type) type {
    return struct {
        prev: ?T = null,
        curr: T,
    };
}

/// Track previous and current values of `source` inside a stateful memo.
pub fn previous(
    comptime T: type,
    scope: scope_mod.Scope,
    source: cell_mod.Read(T),
) !memo_mod.Memo(Transition(T)) {
    const State = struct {
        src: cell_mod.Read(T),
        last_cell: cell_mod.Cell(?T),
        has_seen: cell_mod.Cell(bool),
        fn compute(r: *reads_mod.Reads, s: @This()) anyerror!Transition(T) {
            const next = try r.get(s.src);
            const g = r.graph;
            const prev = try s.last_cell.peek(g);
            // Only store history inside the backing record (untracked peek) without
            // mutating graph revision during derived evaluation.
            if (g.resolveNode(s.last_cell.nodeId())) |rec| {
                if (rec.value.asPtr(?T)) |ptr| {
                    ptr.* = next;
                }
            }
            if (g.resolveNode(s.has_seen.nodeId())) |rec| {
                if (rec.value.asPtr(bool)) |ptr| {
                    ptr.* = true;
                }
            }
            return .{ .prev = prev, .curr = next };
        }
    };
    const last_cell = try scope.cell(?T, null);
    const has_seen = try scope.cell(bool, false);
    return scope.memo(
        Transition(T),
        State{ .src = source, .last_cell = last_cell, .has_seen = has_seen },
        State.compute,
    );
}

/// Folding accumulator (`scan`) that reduces each new value of `source` into `Acc`.
pub fn scan(
    comptime T: type,
    comptime Acc: type,
    scope: scope_mod.Scope,
    source: cell_mod.Read(T),
    initial: Acc,
    comptime step_fn: fn (Acc, T) Acc,
) !memo_mod.Memo(Acc) {
    const State = struct {
        src: cell_mod.Read(T),
        acc_cell: cell_mod.Cell(Acc),
        fn compute(r: *reads_mod.Reads, s: @This()) anyerror!Acc {
            const item = try r.get(s.src);
            const cur = try s.acc_cell.peek(r.graph);
            const next = step_fn(cur, item);
            if (r.graph.resolveNode(s.acc_cell.nodeId())) |rec| {
                if (rec.value.asPtr(Acc)) |ptr| {
                    ptr.* = next;
                }
            }
            return next;
        }
    };
    const acc_cell = try scope.cell(Acc, initial);
    return scope.memo(Acc, State{ .src = source, .acc_cell = acc_cell }, State.compute);
}

/// Dynamic `switchMap`: resolves `source` to a `Read(Out)` handle and tracks
/// only the currently active inner signal.
pub fn switchMap(
    comptime In: type,
    comptime Out: type,
    scope: scope_mod.Scope,
    source: cell_mod.Read(In),
    ctx: anytype,
    comptime select_fn: fn (@TypeOf(ctx), In) cell_mod.Read(Out),
) !memo_mod.Memo(Out) {
    const Ctx = struct {
        src: cell_mod.Read(In),
        user: @TypeOf(ctx),
        fn compute(r: *reads_mod.Reads, c: @This()) anyerror!Out {
            const key = try r.get(c.src);
            const inner = select_fn(c.user, key);
            return r.get(inner);
        }
    };
    return scope.memo(Out, Ctx{ .src = source, .user = ctx }, Ctx.compute);
}

/// Memoize a gated signal that only updates when `gate` is true; while `gate`
/// is false it freezes on the last accepted value and unsubscribes from `source`.
pub fn gate(
    comptime T: type,
    scope: scope_mod.Scope,
    source: cell_mod.Read(T),
    open: cell_mod.Read(bool),
    initial: T,
) !memo_mod.Memo(T) {
    const State = struct {
        src: cell_mod.Read(T),
        open: cell_mod.Read(bool),
        held: cell_mod.Cell(T),
        fn compute(r: *reads_mod.Reads, s: @This()) anyerror!T {
            if (!(try r.get(s.open))) {
                return s.held.peek(r.graph);
            }
            const next = try r.get(s.src);
            if (r.graph.resolveNode(s.held.nodeId())) |rec| {
                if (rec.value.asPtr(T)) |ptr| {
                    ptr.* = next;
                }
            }
            return next;
        }
    };
    const held = try scope.cell(T, initial);
    return scope.memo(T, State{ .src = source, .open = open, .held = held }, State.compute);
}

/// Boolean helper that checks whether a `Read(i64)` equals a target constant.
pub fn isEqual(
    comptime T: type,
    scope: scope_mod.Scope,
    source: cell_mod.Read(T),
    target: T,
) !memo_mod.Memo(bool) {
    const Ctx = struct {
        src: cell_mod.Read(T),
        wanted: T,
        fn compute(r: *reads_mod.Reads, c: @This()) anyerror!bool {
            return equality.valueEql(T, try r.get(c.src), c.wanted);
        }
    };
    return scope.memo(bool, Ctx{ .src = source, .wanted = target }, Ctx.compute);
}

/// Logical AND across two boolean sources.
pub fn allOf(
    scope: scope_mod.Scope,
    a: cell_mod.Read(bool),
    b: cell_mod.Read(bool),
) !memo_mod.Memo(bool) {
    const fnAnd = struct {
        fn call(x: bool, y: bool) bool {
            return x and y;
        }
    }.call;
    return combine2(bool, bool, bool, scope, a, b, fnAnd);
}

/// Logical OR across two boolean sources.
pub fn anyOf(
    scope: scope_mod.Scope,
    a: cell_mod.Read(bool),
    b: cell_mod.Read(bool),
) !memo_mod.Memo(bool) {
    const fnOr = struct {
        fn call(x: bool, y: bool) bool {
            return x or y;
        }
    }.call;
    return combine2(bool, bool, bool, scope, a, b, fnOr);
}

/// Expose node count utility for combinator cleanup assertions.
pub fn isNodeAlive(graph: *const graph_mod.Graph, id: ids.NodeId) bool {
    return graph.isAlive(id);
}

test "map, combine2, selectField, clamp, toggle, and distinctBy compose cleanly" {
    const batch = @import("../../reactive/batch.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();
    const root = try scopes.createRoot();

    const User = struct { age: u32, name: []const u8 };
    const user = try root.cell(User, .{ .age = 20, .name = "Ada" });
    const age = try selectField(User, "age", root, user.readOnly());
    const clamped = try clamp(u32, root, age.readOnly(), 18, 65);
    const doubled = try map(u32, u32, root, clamped.readOnly(), struct {
        fn f(x: u32) u32 {
            return x * 2;
        }
    }.f);

    try std.testing.expectEqual(@as(u32, 40), try doubled.peek(&g));
    const rev_before = doubled.revision(&g).?;

    // Changing only `name` keeps `age` equal so `doubled` never bumps revision!
    _ = try batch.setAndFlush(&g, user, .{ .age = 20, .name = "Grace" });
    try std.testing.expectEqual(@as(u32, 40), try doubled.peek(&g));
    try std.testing.expectEqual(rev_before, doubled.revision(&g).?);

    // Toggle helper flips boolean cell cleanly.
    const flag = try root.cell(bool, false);
    try std.testing.expect(try toggle(&g, flag));
    try std.testing.expectEqual(true, try flag.peek(&g));

    // Combine2 joins independent sources.
    const x = try root.cell(i32, 3);
    const y = try root.cell(i32, 4);
    const sum = try combine2(i32, i32, i32, root, x.readOnly(), y.readOnly(), struct {
        fn add(a: i32, b: i32) i32 {
            return a + b;
        }
    }.add);
    try std.testing.expectEqual(@as(i32, 7), try sum.peek(&g));
    _ = try batch.setAndFlush(&g, x, 10);
    try std.testing.expectEqual(@as(i32, 14), try sum.peek(&g));
}

test "previous, scan, switchMap, and gate track history and switch subscriptions" {
    const batch = @import("../../reactive/batch.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();
    const root = try scopes.createRoot();

    const counter = try root.cell(i64, 5);
    const prev = try previous(i64, root, counter.readOnly());
    const t1 = try prev.peek(&g);
    try std.testing.expectEqual(@as(?i64, null), t1.prev);
    try std.testing.expectEqual(@as(i64, 5), t1.curr);

    _ = try batch.setAndFlush(&g, counter, 9);
    const t2 = try prev.peek(&g);
    try std.testing.expectEqual(@as(?i64, 5), t2.prev);
    try std.testing.expectEqual(@as(i64, 9), t2.curr);

    // Scan accumulates values across updates.
    const delta = try root.cell(i64, 2);
    const running = try scan(i64, i64, root, delta.readOnly(), 0, struct {
        fn add(acc: i64, v: i64) i64 {
            return acc + v;
        }
    }.add);
    try std.testing.expectEqual(@as(i64, 2), try running.peek(&g));
    _ = try batch.setAndFlush(&g, delta, 7);
    try std.testing.expectEqual(@as(i64, 9), try running.peek(&g));

    // Gate freezes while closed and unsubscribes from source.
    const open = try root.cell(bool, true);
    const val = try root.cell(i64, 10);
    const gated = try gate(i64, root, val.readOnly(), open.readOnly(), 10);
    try std.testing.expectEqual(@as(i64, 10), try gated.peek(&g));
    _ = try batch.setAndFlush(&g, open, false);
    try std.testing.expectEqual(@as(i64, 10), try gated.peek(&g));
    _ = try batch.setAndFlush(&g, val, 999);
    try std.testing.expectEqual(@as(i64, 10), try gated.peek(&g));
    _ = try batch.setAndFlush(&g, open, true);
    try std.testing.expectEqual(@as(i64, 999), try gated.peek(&g));

    // switchMap picks inner source dynamically.
    const s_a = try root.cell(i64, 100);
    const s_b = try root.cell(i64, 200);
    const pick = try root.cell(bool, true);
    const Pair = struct { a: cell_mod.Read(i64), b: cell_mod.Read(i64) };
    const switched = try switchMap(bool, i64, root, pick.readOnly(), Pair{ .a = s_a.readOnly(), .b = s_b.readOnly() }, struct {
        fn sel(p: Pair, flag: bool) cell_mod.Read(i64) {
            return if (flag) p.a else p.b;
        }
    }.sel);
    try std.testing.expectEqual(@as(i64, 100), try switched.peek(&g));
    _ = try batch.setAndFlush(&g, pick, false);
    try std.testing.expectEqual(@as(i64, 200), try switched.peek(&g));
}
