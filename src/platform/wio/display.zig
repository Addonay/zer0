//! SDL3-inspired display/monitor data model, geometry queries, mode sorting,
//! refresh-rate math, and DPI-crossing hysteresis helpers.
const std = @import("std");

/// Stable monotonic display identifier (`0` is invalid; never reused across
/// disconnect/reconnect cycles within a process, matching `SDL_DisplayID`).
pub const DisplayId = u32;
pub const invalid_display_id: DisplayId = 0;

pub const DisplayRect = struct {
    x: i32 = 0,
    y: i32 = 0,
    width: u32 = 0,
    height: u32 = 0,

    pub const zero: DisplayRect = .{};

    pub fn right(self: DisplayRect) i64 {
        return @as(i64, self.x) + @as(i64, self.width);
    }

    pub fn bottom(self: DisplayRect) i64 {
        return @as(i64, self.y) + @as(i64, self.height);
    }

    pub fn isEmpty(self: DisplayRect) bool {
        return self.width == 0 or self.height == 0;
    }

    pub fn eql(a: DisplayRect, b: DisplayRect) bool {
        return a.x == b.x and a.y == b.y and a.width == b.width and a.height == b.height;
    }

    pub fn contains(self: DisplayRect, px: i32, py: i32) bool {
        return px >= self.x and py >= self.y and
            @as(i64, px) < self.right() and @as(i64, py) < self.bottom();
    }

    pub fn intersect(a: DisplayRect, b: DisplayRect) DisplayRect {
        if (a.isEmpty() or b.isEmpty()) return .zero;
        const x1 = @max(@as(i64, a.x), @as(i64, b.x));
        const y1 = @max(@as(i64, a.y), @as(i64, b.y));
        const x2 = @min(a.right(), b.right());
        const y2 = @min(a.bottom(), b.bottom());
        if (x2 <= x1 or y2 <= y1) return .zero;
        return .{
            .x = std.math.lossyCast(i32, x1),
            .y = std.math.lossyCast(i32, y1),
            .width = std.math.lossyCast(u32, x2 - x1),
            .height = std.math.lossyCast(u32, y2 - y1),
        };
    }

    pub fn unionWith(a: DisplayRect, b: DisplayRect) DisplayRect {
        if (a.isEmpty()) return b;
        if (b.isEmpty()) return a;
        const x1 = @min(@as(i64, a.x), @as(i64, b.x));
        const y1 = @min(@as(i64, a.y), @as(i64, b.y));
        const x2 = @max(a.right(), b.right());
        const y2 = @max(a.bottom(), b.bottom());
        return .{
            .x = std.math.lossyCast(i32, x1),
            .y = std.math.lossyCast(i32, y1),
            .width = std.math.lossyCast(u32, x2 - x1),
            .height = std.math.lossyCast(u32, y2 - y1),
        };
    }

    pub fn area(self: DisplayRect) u64 {
        return @as(u64, self.width) * @as(u64, self.height);
    }

    /// Squared Euclidean distance from `(px, py)` to the closest point inside
    /// `self` (matches SDL3 `SDL_GetClosestPointOnRect` distance metric).
    pub fn closestPointDistSq(self: DisplayRect, px: i32, py: i32) u128 {
        const min_x: i64 = self.x;
        const max_x: i64 = if (self.width > 0) self.right() - 1 else self.x;
        const min_y: i64 = self.y;
        const max_y: i64 = if (self.height > 0) self.bottom() - 1 else self.y;
        const cx = std.math.clamp(@as(i64, px), min_x, max_x);
        const cy = std.math.clamp(@as(i64, py), min_y, max_y);
        const dx: i128 = @as(i128, px) - @as(i128, cx);
        const dy: i128 = @as(i128, py) - @as(i128, cy);
        return @intCast(dx * dx + dy * dy);
    }
};

pub const DisplayOrientation = enum(u8) {
    unknown,
    landscape,
    landscape_flipped,
    portrait,
    portrait_flipped,

    pub fn effective(self: DisplayOrientation) DisplayOrientation {
        return if (self == .unknown) .landscape else self;
    }
};

pub const DisplayMode = struct {
    width: u32 = 0,
    height: u32 = 0,
    pixel_density: f32 = 1.0,
    /// Refresh rate in millihertz (e.g., 60000 = 60.00 Hz, 59940 = 59.94 Hz).
    refresh_rate_mhz: u32 = 60_000,
    refresh_num: u32 = 60,
    refresh_den: u32 = 1,

    pub fn refreshRateHz(self: DisplayMode) f32 {
        if (self.refresh_den != 0 and self.refresh_num != 0) {
            return @as(f32, @floatFromInt(self.refresh_num)) / @as(f32, @floatFromInt(self.refresh_den));
        }
        return @as(f32, @floatFromInt(self.refresh_rate_mhz)) / 1000.0;
    }

    pub fn eql(a: DisplayMode, b: DisplayMode) bool {
        return a.width == b.width and
            a.height == b.height and
            a.refresh_rate_mhz == b.refresh_rate_mhz and
            @abs(a.pixel_density - b.pixel_density) < 0.001;
    }

    /// Descending resolution, descending refresh rate, ascending pixel density
    /// (matches SDL3 `cmpmodes` in `SDL_video.c`).
    pub fn lessThan(_: void, a: DisplayMode, b: DisplayMode) bool {
        if (a.width != b.width) return a.width > b.width;
        if (a.height != b.height) return a.height > b.height;
        if (a.refresh_rate_mhz != b.refresh_rate_mhz) return a.refresh_rate_mhz > b.refresh_rate_mhz;
        return a.pixel_density < b.pixel_density;
    }
};

pub const DisplayHdr = struct {
    enabled: bool = false,
    sdr_white_level: f32 = 1.0,
    hdr_headroom: f32 = 1.0,

    pub fn normalized(self: DisplayHdr) DisplayHdr {
        const sdr = @max(1.0, self.sdr_white_level);
        const headroom = @max(1.0, self.hdr_headroom);
        return .{
            .enabled = self.enabled or headroom > 1.0,
            .sdr_white_level = sdr,
            .hdr_headroom = headroom,
        };
    }
};

pub const DisplayChangeKind = enum(u8) {
    bounds,
    usable_bounds,
    mode,
    scale,
    orientation,
    hdr,
};

pub const DisplayChange = struct {
    id: DisplayId,
    kind: DisplayChangeKind,
};

pub const DisplayInfo = struct {
    id: DisplayId = invalid_display_id,
    name: []const u8 = "",
    connector: []const u8 = "",
    bounds: DisplayRect = .zero,
    usable_bounds: DisplayRect = .zero,
    physical_width_mm: u32 = 0,
    physical_height_mm: u32 = 0,
    content_scale: f32 = 1.0,
    natural_orientation: DisplayOrientation = .landscape,
    orientation: DisplayOrientation = .landscape,
    current_mode: DisplayMode = .{},
    desktop_mode: DisplayMode = .{},
    modes: []const DisplayMode = &.{},
    hdr: DisplayHdr = .{},
    is_primary: bool = false,

    pub fn dpi(self: DisplayInfo) f32 {
        return self.content_scale * 96.0;
    }

    pub fn diagonalInches(self: DisplayInfo) f32 {
        if (self.physical_width_mm == 0 or self.physical_height_mm == 0) return 0;
        const w: f64 = @floatFromInt(self.physical_width_mm);
        const h: f64 = @floatFromInt(self.physical_height_mm);
        return @floatCast(@sqrt(w * w + h * h) / 25.4);
    }
};

/// Owned snapshot of connected displays returned by `wio.getDisplays(allocator)`.
/// Primary display is always placed at index `0` when non-empty.
pub const DisplayList = struct {
    allocator: std.mem.Allocator,
    items: []DisplayInfo = &.{},

    pub fn empty(allocator: std.mem.Allocator) DisplayList {
        return .{ .allocator = allocator, .items = &.{} };
    }

    pub fn deinit(self: *DisplayList) void {
        for (self.items) |d| {
            if (d.name.len > 0) self.allocator.free(d.name);
            if (d.connector.len > 0) self.allocator.free(d.connector);
            if (d.modes.len > 0) self.allocator.free(d.modes);
        }
        if (self.items.len > 0) self.allocator.free(self.items);
        self.items = &.{};
    }

    pub fn primary(self: *const DisplayList) ?*const DisplayInfo {
        if (self.items.len == 0) return null;
        for (self.items) |*d| {
            if (d.is_primary) return d;
        }
        return &self.items[0];
    }

    pub fn findById(self: *const DisplayList, id: DisplayId) ?*const DisplayInfo {
        if (id == invalid_display_id) return null;
        for (self.items) |*d| {
            if (d.id == id) return d;
        }
        return null;
    }

    pub fn findForPoint(self: *const DisplayList, x: i32, y: i32) ?*const DisplayInfo {
        return findDisplayForPoint(self.items, x, y);
    }

    pub fn findForRect(self: *const DisplayList, rect: DisplayRect) ?*const DisplayInfo {
        return findDisplayForRect(self.items, rect);
    }

    pub fn desktopBounds(self: *const DisplayList) DisplayRect {
        return computeDesktopBounds(self.items);
    }
};

/// Deep-clone a slice of `DisplayInfo` into an owned `DisplayList`, ensuring
/// the primary display is positioned first at index `0`.
pub fn cloneDisplayList(allocator: std.mem.Allocator, src: []const DisplayInfo) !DisplayList {
    if (src.len == 0) return DisplayList.empty(allocator);
    const out = try allocator.alloc(DisplayInfo, src.len);
    var cloned: usize = 0;
    errdefer {
        for (out[0..cloned]) |d| {
            if (d.name.len > 0) allocator.free(d.name);
            if (d.connector.len > 0) allocator.free(d.connector);
            if (d.modes.len > 0) allocator.free(d.modes);
        }
        allocator.free(out);
    }

    // Place primary display first, then remaining displays in order.
    var primary_idx: ?usize = null;
    for (src, 0..) |d, i| {
        if (d.is_primary) {
            primary_idx = i;
            break;
        }
    }

    if (primary_idx) |pi| {
        out[cloned] = try cloneOne(allocator, src[pi]);
        cloned += 1;
    }
    for (src, 0..) |d, i| {
        if (primary_idx != null and i == primary_idx.?) continue;
        out[cloned] = try cloneOne(allocator, d);
        cloned += 1;
    }
    return .{ .allocator = allocator, .items = out };
}

fn cloneOne(allocator: std.mem.Allocator, d: DisplayInfo) !DisplayInfo {
    const name = if (d.name.len > 0) try allocator.dupe(u8, d.name) else "";
    errdefer if (name.len > 0) allocator.free(name);
    const conn = if (d.connector.len > 0) try allocator.dupe(u8, d.connector) else "";
    errdefer if (conn.len > 0) allocator.free(conn);
    const modes = if (d.modes.len > 0) try allocator.dupe(DisplayMode, d.modes) else &.{};
    var copy = d;
    copy.name = name;
    copy.connector = conn;
    copy.modes = modes;
    copy.hdr = copy.hdr.normalized();
    return copy;
}

/// SDL3 `GetDisplayForRect` / `SDL_GetDisplayForPoint` lookup:
/// returns the first display containing `(x, y)`, otherwise the display whose
/// bounds have the minimum squared Euclidean distance to `(x, y)`.
pub fn findDisplayForPoint(displays: []const DisplayInfo, x: i32, y: i32) ?*const DisplayInfo {
    if (displays.len == 0) return null;
    var best: ?*const DisplayInfo = null;
    var best_dist: u128 = std.math.maxInt(u128);
    for (displays) |*d| {
        if (d.bounds.contains(x, y)) return d;
        const dist = d.bounds.closestPointDistSq(x, y);
        if (dist < best_dist) {
            best_dist = dist;
            best = d;
        }
    }
    return best;
}

/// SDL3 `SDL_GetDisplayForRect` lookup: computes rect center and delegates to
/// enclosing-or-nearest point match.
pub fn findDisplayForRect(displays: []const DisplayInfo, rect: DisplayRect) ?*const DisplayInfo {
    const cx: i32 = std.math.lossyCast(i32, @as(i64, rect.x) + @as(i64, rect.width / 2));
    const cy: i32 = std.math.lossyCast(i32, @as(i64, rect.y) + @as(i64, rect.height / 2));
    return findDisplayForPoint(displays, cx, cy);
}

/// SDL3 `SDL_CheckWindowDisplayChanged` 80% overlap hysteresis rule:
/// when dragging a window across displays with different DPI scales, require at
/// least 80% of the overlapping window area to sit on `new_bounds` before
/// switching displays to prevent feedback oscillation on resize.
pub fn shouldSwitchDisplayWithHysteresis(
    old_bounds: DisplayRect,
    new_bounds: DisplayRect,
    window_rect: DisplayRect,
) bool {
    const old_area = old_bounds.intersect(window_rect).area();
    const new_area = new_bounds.intersect(window_rect).area();
    const total = old_area + new_area;
    if (total == 0) return true;
    return (@as(f64, @floatFromInt(new_area)) / @as(f64, @floatFromInt(total))) >= 0.80;
}

pub fn computeDesktopBounds(displays: []const DisplayInfo) DisplayRect {
    var bounds: DisplayRect = .zero;
    for (displays) |d| {
        bounds = bounds.unionWith(d.bounds);
    }
    return bounds;
}

/// Sort modes in descending resolution/refresh order and deduplicate identical
/// entries in-place, returning the deduplicated slice length.
pub fn sortAndDedupModes(modes: []DisplayMode) usize {
    if (modes.len <= 1) return modes.len;
    std.mem.sort(DisplayMode, modes, {}, DisplayMode.lessThan);
    var out_len: usize = 1;
    for (modes[1..]) |m| {
        if (!modes[out_len - 1].eql(m)) {
            modes[out_len] = m;
            out_len += 1;
        }
    }
    return out_len;
}

/// Exact refresh rate calculation from XRandR `XRRModeInfo` fields (matching
/// SDL3 `CalculateXRandRRefreshRate` in `SDL_x11modes.c`).
pub fn calculateXrandrRefresh(
    dot_clock: u64,
    h_total: u64,
    v_total_raw: u64,
    double_scan: bool,
    interlace: bool,
) struct { mhz: u32, num: u32, den: u32 } {
    var v_total = v_total_raw;
    if (double_scan) v_total *= 2;
    if (interlace) v_total /= 2;
    const denom = h_total * v_total;
    if (dot_clock == 0 or denom == 0) return .{ .mhz = 60_000, .num = 60, .den = 1 };
    const g = std.math.gcd(dot_clock, denom);
    const num: u32 = std.math.lossyCast(u32, dot_clock / g);
    const den: u32 = std.math.lossyCast(u32, denom / g);
    const mhz: u32 = std.math.lossyCast(u32, (dot_clock * 1000 + denom / 2) / denom);
    return .{ .mhz = mhz, .num = num, .den = den };
}

/// Map Wayland `wl_output_transform` (0..7) + natural panel aspect to orientation.
pub fn orientationFromWaylandTransform(natural_landscape: bool, transform: i32) DisplayOrientation {
    const rot = transform & 3;
    return if (natural_landscape) switch (rot) {
        0 => .landscape,
        1 => .portrait,
        2 => .landscape_flipped,
        3 => .portrait_flipped,
        else => .landscape,
    } else switch (rot) {
        0 => .portrait,
        1 => .landscape,
        2 => .portrait_flipped,
        3 => .landscape_flipped,
        else => .portrait,
    };
}

/// Map XRandR rotation bits (`RR_Rotate_0=1, 90=2, 180=4, 270=8`) to orientation.
pub fn orientationFromXrandrRotation(natural_landscape: bool, rotation: u16) DisplayOrientation {
    const rot = rotation & 0xF;
    return if (natural_landscape) switch (rot) {
        2 => .portrait,
        4 => .landscape_flipped,
        8 => .portrait_flipped,
        else => .landscape,
    } else switch (rot) {
        2 => .landscape,
        4 => .portrait_flipped,
        8 => .landscape_flipped,
        else => .portrait,
    };
}

test "display geometry lookup, desktop union, hysteresis, refresh math, and mode sorting" {
    const displays = [_]DisplayInfo{
        .{
            .id = 1,
            .name = "Primary",
            .bounds = .{ .x = 0, .y = 0, .width = 1920, .height = 1080 },
            .usable_bounds = .{ .x = 0, .y = 32, .width = 1920, .height = 1048 },
            .content_scale = 1.0,
            .is_primary = true,
        },
        .{
            .id = 2,
            .name = "Right 4K",
            .bounds = .{ .x = 1920, .y = 0, .width = 3840, .height = 2160 },
            .usable_bounds = .{ .x = 1920, .y = 0, .width = 3840, .height = 2160 },
            .content_scale = 2.0,
            .is_primary = false,
        },
    };

    try std.testing.expectEqual(@as(DisplayId, 1), findDisplayForPoint(&displays, 500, 500).?.id);
    try std.testing.expectEqual(@as(DisplayId, 2), findDisplayForPoint(&displays, 2500, 1000).?.id);
    // Out-of-bounds point snaps to nearest display edge.
    try std.testing.expectEqual(@as(DisplayId, 1), findDisplayForPoint(&displays, -200, 500).?.id);
    try std.testing.expectEqual(@as(DisplayId, 2), findDisplayForPoint(&displays, 6000, 500).?.id);

    const union_rect = computeDesktopBounds(&displays);
    try std.testing.expect(union_rect.eql(.{ .x = 0, .y = 0, .width = 5760, .height = 2160 }));

    // Hysteresis: 50/50 straddling window stays on old monitor; >= 80% on new switches.
    const straddle = DisplayRect{ .x = 1820, .y = 100, .width = 200, .height = 200 };
    try std.testing.expect(!shouldSwitchDisplayWithHysteresis(displays[0].bounds, displays[1].bounds, straddle));
    const mostly_new = DisplayRect{ .x = 1890, .y = 100, .width = 200, .height = 200 };
    try std.testing.expect(shouldSwitchDisplayWithHysteresis(displays[0].bounds, displays[1].bounds, mostly_new));

    // Exact XRandR refresh calculation (148.5 MHz / (2200 * 1125) = 60.000 Hz).
    const r = calculateXrandrRefresh(148_500_000, 2200, 1125, false, false);
    try std.testing.expectEqual(@as(u32, 60_000), r.mhz);
    try std.testing.expectEqual(@as(u32, 60), r.num);
    try std.testing.expectEqual(@as(u32, 1), r.den);

    // Mode sort + dedup.
    var modes = [_]DisplayMode{
        .{ .width = 1920, .height = 1080, .refresh_rate_mhz = 60_000 },
        .{ .width = 2560, .height = 1440, .refresh_rate_mhz = 144_000 },
        .{ .width = 1920, .height = 1080, .refresh_rate_mhz = 120_000 },
        .{ .width = 1920, .height = 1080, .refresh_rate_mhz = 60_000 },
    };
    const count = sortAndDedupModes(&modes);
    try std.testing.expectEqual(@as(usize, 3), count);
    try std.testing.expectEqual(@as(u32, 2560), modes[0].width);
    try std.testing.expectEqual(@as(u32, 120_000), modes[1].refresh_rate_mhz);
    try std.testing.expectEqual(@as(u32, 60_000), modes[2].refresh_rate_mhz);
}
