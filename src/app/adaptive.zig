//! Containers that choose their layout by the room they get (`View.adaptive`,
//! spec/48 "adaptive scopes / container queries", PLAN I.11).
//!
//! An adaptive container is a scope. Its build reads the layout index from
//! the widget store at the container's path. After layout, `check` compares
//! the size the container got with its breakpoints; when the index changes
//! it is stored and the scope marked dirty, so the runtime builds and lays
//! out again before drawing. Hysteresis keeps a size resting near a
//! breakpoint from flipping the layout on every frame.
const std = @import("std");
const ui = @import("../ui/root.zig");

/// The layout index for a container `size` large with `breaks` (smallest
/// first, NaN for unused), coming from layout `previous` (null the first time).
pub fn pick(size: f32, breaks: [4]f32, hysteresis: f32, previous: ?usize) usize {
    var n: usize = 0;
    while (n < 4 and !std.math.isNan(breaks[n])) n += 1;
    const prev = previous orelse {
        var raw: usize = 0;
        while (raw < n and size >= breaks[raw]) raw += 1;
        return raw;
    };
    var m = @min(prev, n);
    while (m < n and size >= breaks[m] + hysteresis) m += 1;
    while (m > 0 and size < breaks[m - 1] - hysteresis) m -= 1;
    return m;
}

/// After layout: store each adaptive container's new layout index and mark
/// its scope dirty when it changed. Returns whether any did.
pub fn check(rt: anytype) !bool {
    var any = false;
    const tree = &rt.host.tree;
    for (rt.scheduler.scopes.items) |*sc| {
        if (sc.is_root or !tree.isAlive(sc.anchor)) continue;
        const breaks = tree.propOf(sc.anchor, .adaptive_breaks) orelse continue;
        const how = if (tree.propOf(sc.anchor, .adaptive_how)) |v| v.f32x4 else [4]f32{ 8, 0, 0, 0 };
        const hn = tree.resolveConst(sc.anchor).?;
        const size = if (how[1] != 0) hn.rect.size.height else hn.rect.size.width;
        // Not laid out yet: nothing to go by.
        if (size <= 0 and !hn.isVisible()) continue;
        const np = tree.getPropsConst(sc.anchor) orelse continue;
        const st = try rt.widgets.ptr(np.path);
        const now = pick(size, breaks.f32x4, how[0], if (st.has_value) @intCast(@max(st.value, 0)) else null);
        if (st.has_value and @as(usize, @intCast(@max(st.value, 0))) == now) continue;
        const was_set = st.has_value;
        const was: usize = if (was_set) @intCast(@max(st.value, 0)) else 0;
        st.value = @intCast(now);
        st.has_value = true;
        // The first build guessed 0; it only needs another if that was wrong.
        if (!was_set and now == was) continue;
        sc.dirty = true;
        any = true;
    }
    return any;
}

test "a container's layout follows its size, with hysteresis around each breakpoint" {
    const breaks = [4]f32{ 300, 600, std.math.nan(f32), std.math.nan(f32) };
    try std.testing.expectEqual(@as(usize, 0), pick(200, breaks, 10, null));
    try std.testing.expectEqual(@as(usize, 1), pick(305, breaks, 10, null));
    try std.testing.expectEqual(@as(usize, 2), pick(900, breaks, 10, null));
    // Coming from 0, 305 is not far enough past 300.
    try std.testing.expectEqual(@as(usize, 0), pick(305, breaks, 10, 0));
    try std.testing.expectEqual(@as(usize, 1), pick(311, breaks, 10, 0));
    // Coming from 1, 295 is not far enough below.
    try std.testing.expectEqual(@as(usize, 1), pick(295, breaks, 10, 1));
    try std.testing.expectEqual(@as(usize, 0), pick(289, breaks, 10, 1));
    // A big jump crosses several.
    try std.testing.expectEqual(@as(usize, 2), pick(1000, breaks, 10, 0));
    try std.testing.expectEqual(@as(usize, 0), pick(10, breaks, 10, 2));
}
