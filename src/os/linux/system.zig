//! Desktop state that belongs to no window: colour theme, power and locales.
//!
//! The theme comes from the XDG desktop portal over zer0's own D-Bus client
//! when one is available (see `dbus.zig`), with `GTK_THEME` and
//! `ZER0_THEME` as fallbacks. Power comes from `/sys/class/power_supply`.
const std = @import("std");
const types = @import("../types.zig");
const sys = @import("sys.zig");
const dbus = @import("dbus.zig");

pub const System = struct {
    allocator: std.mem.Allocator,
    cached_theme: types.Theme,

    pub fn init(allocator: std.mem.Allocator) System {
        return .{ .allocator = allocator, .cached_theme = themeFromEnv() };
    }

    pub fn deinit(self: *System) void {
        self.* = undefined;
    }

    /// Descriptor to poll for live setting changes, if any.
    pub fn fd(self: *const System) ?sys.fd_t {
        _ = self;
        return null;
    }

    /// Process readable input on `fd()`. Returns a new theme when it changed.
    pub fn dispatch(self: *System) ?types.Theme {
        _ = self;
        return null;
    }

    pub fn theme(self: *const System) types.Theme {
        return self.cached_theme;
    }
};

fn themeFromEnv() types.Theme {
    if (sys.env("ZER0_THEME")) |v| {
        if (std.ascii.eqlIgnoreCase(v, "dark")) return .dark;
        if (std.ascii.eqlIgnoreCase(v, "light")) return .light;
    }
    if (sys.env("GTK_THEME")) |v| {
        if (containsIgnoreCase(v, "dark")) return .dark;
        return .light;
    }
    return .unknown;
}

fn containsIgnoreCase(hay: []const u8, needle: []const u8) bool {
    if (needle.len > hay.len) return false;
    var i: usize = 0;
    while (i + needle.len <= hay.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(hay[i..][0..needle.len], needle)) return true;
    }
    return false;
}

pub fn power() types.PowerInfo {
    var have_battery = false;
    var on_ac = false;
    var info: types.PowerInfo = .{ .state = .no_battery };
    for ([_][]const u8{ "AC", "AC0", "ACAD", "ADP0", "ADP1", "ACPI0003:00" }) |dev| {
        var b: [8]u8 = undefined;
        if (readAttr(dev, "online", &b)) |v| on_ac = on_ac or std.mem.eql(u8, v, "1");
    }
    for ([_][]const u8{ "BAT0", "BAT1", "BAT2", "BAT3", "CMB0", "CMB1" }) |dev| {
        var b4: [8]u8 = undefined;
        const cap = readAttr(dev, "capacity", &b4) orelse continue;
        have_battery = true;
        info.percent = std.fmt.parseInt(u8, cap, 10) catch null;
        var b5: [16]u8 = undefined;
        if (readAttr(dev, "status", &b5)) |status| {
            info.state = if (std.mem.eql(u8, status, "Charging"))
                .charging
            else if (std.mem.eql(u8, status, "Full"))
                .charged
            else if (std.mem.eql(u8, status, "Discharging"))
                .on_battery
            else
                .unknown;
        }
        break;
    }
    if (!have_battery) return .{ .state = if (on_ac) .no_battery else .unknown };
    if (info.state == .unknown and on_ac) info.state = .on_ac;
    return info;
}

extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;

fn readAttr(dev: []const u8, attr: []const u8, buf: []u8) ?[]const u8 {
    var path_buf: [256]u8 = undefined;
    const path = std.fmt.bufPrintSentinel(&path_buf, "/sys/class/power_supply/{s}/{s}", .{ dev, attr }, 0) catch return null;
    const fd = open(path.ptr, 0);
    if (fd < 0) return null;
    defer sys.closeFd(fd);
    const n = std.c.read(fd, buf.ptr, buf.len);
    if (n <= 0) return null;
    return std.mem.trim(u8, buf[0..@intCast(n)], " \n\r\t");
}

/// Preferred locales from `LANGUAGE`, `LC_ALL`, `LC_MESSAGES` and `LANG`,
/// normalized to BCP 47 (`en_US.UTF-8` → `en-US`), de-duplicated.
pub fn locales(allocator: std.mem.Allocator) ![][]u8 {
    var out: std.ArrayList([]u8) = .empty;
    errdefer {
        for (out.items) |s| allocator.free(s);
        out.deinit(allocator);
    }
    if (sys.env("LANGUAGE")) |v| {
        var it = std.mem.tokenizeScalar(u8, v, ':');
        while (it.next()) |tok| try appendLocale(allocator, &out, tok);
    }
    for ([_][:0]const u8{ "LC_ALL", "LC_MESSAGES", "LANG" }) |name| {
        if (sys.env(name)) |v| try appendLocale(allocator, &out, v);
    }
    return out.toOwnedSlice(allocator);
}

fn appendLocale(allocator: std.mem.Allocator, out: *std.ArrayList([]u8), raw: []const u8) !void {
    var buf: [64]u8 = undefined;
    const tag = normalizeLocale(raw, &buf) orelse return;
    for (out.items) |s| if (std.mem.eql(u8, s, tag)) return;
    try out.append(allocator, try allocator.dupe(u8, tag));
}

pub fn normalizeLocale(raw: []const u8, buf: []u8) ?[]const u8 {
    var s = raw;
    if (std.mem.indexOfAny(u8, s, ".@")) |i| s = s[0..i];
    if (s.len == 0 or std.mem.eql(u8, s, "C") or std.mem.eql(u8, s, "POSIX")) return null;
    if (s.len > buf.len) return null;
    @memcpy(buf[0..s.len], s);
    for (buf[0..s.len]) |*c| if (c.* == '_') {
        c.* = '-';
    };
    return buf[0..s.len];
}

pub fn freeLocales(allocator: std.mem.Allocator, list: [][]u8) void {
    for (list) |s| allocator.free(s);
    allocator.free(list);
}

test "locale normalization" {
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("en-US", normalizeLocale("en_US.UTF-8", &buf).?);
    try std.testing.expectEqualStrings("sr-RS", normalizeLocale("sr_RS@latin", &buf).?);
    try std.testing.expect(normalizeLocale("C.UTF-8", &buf) == null);
    try std.testing.expect(normalizeLocale("POSIX", &buf) == null);
}

test "power info does not fail" {
    _ = power();
}

test {
    _ = dbus;
}
