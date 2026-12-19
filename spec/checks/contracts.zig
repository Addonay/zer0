//! Small reference models for the specification. These do not import zer0.
//! Keep these slow, inspectable and independent of any future optimized implementation.
const std = @import("std");
const check = std.testing.expect;
fn near(a: f64, b: f64) !void {
    try std.testing.expectApproxEqAbs(a, b, 1e-9);
}

const Spring = struct {
    x: f64,
    v: f64,
    fn sample(s: Spring, goal: f64, k: f64, c: f64, t: f64) Spring {
        // m = 1, positive k, nonnegative c and t.
        const a = c / 2;
        const d = k - a * a;
        const q = d * t * t;
        const b = @sqrt(@abs(d));
        const e = @exp(-a * t);
        var C: f64 = undefined;
        var S: f64 = undefined;
        if (@abs(q) < 1e-6) {
            C = e * (1 - q / 2 + q * q / 24);
            S = e * t * (1 - q / 6 + q * q / 120);
        } else if (d > 0) {
            C = e * @cos(b * t);
            S = e * @sin(b * t) / b;
        } else {
            const slow = @exp(-k * t / (a + b));
            const fast = @exp(-(a + b) * t);
            C = (slow + fast) / 2;
            S = (slow - fast) / (2 * b);
        }
        const y = s.x - goal;
        return .{ .x = goal + C * y + S * (s.v + a * y), .v = C * s.v - S * (k * y + a * s.v) };
    }
};

test "18 critical damping has a known solution" {
    const s: Spring = .{ .x = 0, .v = 0 };
    const p = s.sample(1, 100, 20, 0.1);
    try near(1 - 2 / @exp(@as(f64, 1)), p.x);
    try near(10 / @exp(@as(f64, 1)), p.v);
}

test "18 one interval agrees with subdivisions across damping regimes" {
    const start: Spring = .{ .x = 0.3, .v = 3 };
    for ([_]f64{ 0, 4, 19.999999999, 20, 20.000000001, 40, 400 }) |c| {
        const expected = start.sample(-2, 100, c, 1);
        for ([_]u32{ 60, 120, 144, 240 }) |hz| {
            var s = start;
            for (0..hz) |_| s = s.sample(-2, 100, c, 1 / @as(f64, @floatFromInt(hz)));
            try near(expected.x, s.x);
            try near(expected.v, s.v);
        }
    }
}

test "28 a retarget is continuous at the handoff" {
    const start: Spring = .{ .x = 0, .v = 0 };
    const mid = start.sample(1, 220, 28, 0.063);
    const next = mid.sample(-1, 160, 22, 0);
    try near(mid.x, next.x);
    try near(mid.v, next.v);
    try check(mid.v > 0 and next.sample(-1, 160, 22, 0.001).x > mid.x);
}

test "27 exponential fling displacement and edge crossing" {
    const rate: f64 = 4;
    const speed: f64 = 800;
    const edge: f64 = 120;
    const t = -@log(1 - edge * rate / speed) / rate;
    try near(edge, speed * (1 - @exp(-rate * t)) / rate);
    try near(320, speed * @exp(-rate * t));
}

test "08 freeze the capped item and snap shared edges" {
    const remaining: f64 = 320 - 16 - 102 - 100 - 80;
    const widths = [_]f64{ 102, 100 + remaining / 3, 80 + 2 * remaining / 3 };
    var pos: f64 = 0;
    var pixels: f64 = 0;
    for (widths, 0..) |w, i| {
        const next = pos + w;
        pixels += @round(next * 1.25) - @round(pos * 1.25);
        pos = next;
        if (i < 2) {
            pixels += @round((pos + 8) * 1.25) - @round(pos * 1.25);
            pos += 8;
        }
    }
    try near(320, pos);
    try near(400, pixels);
}

fn visible(extents: []const u32, offset: u64, height: u64) ![2]usize {
    // O(n) oracle for a later prefix-sum index. Empty viewport has canonical range [0,0).
    if (height == 0) return .{ 0, 0 };
    var lo = extents.len;
    var hi = lo;
    var top: u64 = 0;
    for (extents, 0..) |h, i| {
        if (h == 0) return error.EmptyRow;
        const bottom = try std.math.add(u64, top, h);
        if (bottom > offset and top < offset +| height) {
            lo = @min(lo, i);
            hi = i + 1;
        }
        top = bottom;
    }
    return .{ lo, hi };
}

test "09 half-open boundaries and variable height anchor" {
    const rows = [_]u32{ 20, 40, 15, 25 };
    try check(std.meta.eql(try visible(&rows, 20, 40), [2]usize{ 1, 2 }));
    try check(std.meta.eql(try visible(&rows, 59, 2), [2]usize{ 1, 3 }));
    try check(std.meta.eql(try visible(&rows, 100, 1), [2]usize{ 4, 4 }));
    try check(std.meta.eql(try visible(&.{ 50, 20, 40, 15, 25 }, 109, 2), [2]usize{ 2, 4 }));
    try std.testing.expectError(error.EmptyRow, visible(&.{0}, 0, 1));
}

const Request = struct { slot: u32, generation: u32, attempt: u64, revision: u64 };
test "41 obsolete attempts cannot write into a recycled owner" {
    const current: Request = .{ .slot = 301, .generation = 8, .attempt = 46, .revision = 3 };
    var stale = current;
    inline for (@typeInfo(Request).@"struct".field_names) |f| {
        stale = current;
        @field(stale, f) -= 1;
        try check(!std.meta.eql(current, stale));
    }
}

const Picture = struct { id: u32, time: u64, discarded: bool = false };
fn pick(history: []const Picture, stamp: u64) ?u32 {
    var best: ?Picture = null;
    for (history) |p| {
        if (p.discarded or p.time > stamp) continue;
        if (best == null or p.time > best.?.time or (p.time == best.?.time and p.id > best.?.id)) best = p;
    }
    return if (best) |b| b.id else null;
}
test "42 late input follows confirmed time, never a discarded picture" {
    const history = [_]Picture{ .{ .id = 2, .time = 21 }, .{ .id = 1, .time = 10 }, .{ .id = 3, .time = 28, .discarded = true } };
    try check(pick(&history, 9) == null);
    try check(pick(&history, 18) == 1);
    try check(pick(&history, 23) == 2);
    try check(pick(&history, 31) == 2);
}

const Lease = enum {
    recording,
    acquired,
    terminal,
    fn apply(l: *Lease, op: enum { cancel, acquire, submit }) !void {
        l.* = switch (op) {
            .cancel => if (l.* == .recording) .terminal else return error.IllegalCancel,
            .acquire => if (l.* == .recording) .acquired else return error.IllegalAcquire,
            .submit => if (l.* == .acquired) .terminal else return error.IllegalSubmit,
        };
    }
};
test "43 presentation lease forbids cancellation after acquisition and double submission" {
    var lease: Lease = .recording;
    try lease.apply(.acquire);
    try std.testing.expectError(error.IllegalCancel, lease.apply(.cancel));
    try lease.apply(.submit);
    try std.testing.expectError(error.IllegalSubmit, lease.apply(.submit));
}

test "44 foil ABI" {
    const Params = extern struct { pointer_tilt: [4]f32, size_strength_phase: [4]f32, tint_opacity: [4]f32 };
    try check(@sizeOf(Params) == 48 and @offsetOf(Params, "tint_opacity") == 32);
}

test "45 blur footprint and intermediate allocations" {
    const halo = 3 * 8 * 2;
    const bytes = (360 * 2 + 2 * halo) / 2 * ((120 * 2 + 2 * halo) / 2) * 8;
    try check(bytes == 548352 and bytes * 2 == 1096704);
}

test "45 group opacity differs from repeated child opacity" {
    const a: f64 = 0.5;
    try near(0.5, a * 1);
    try near(0.75, a + a * (1 - a));
}
