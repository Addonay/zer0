//! Desktop state that belongs to no window: colour theme, accent colour,
//! contrast and motion preferences, power and locales.
//!
//! Appearance comes from the XDG desktop portal's Settings interface over
//! zer0's own D-Bus client (`dbus.zig`), live through `fd()`/`dispatch()`,
//! with `ZER0_THEME` and `GTK_THEME` as fallbacks. Power comes from
//! `/sys/class/power_supply`.
const std = @import("std");
const types = @import("../types.zig");
const sys = @import("sys.zig");
const dbus = @import("dbus.zig");

const portal_name = "org.freedesktop.portal.Desktop";
const portal_path = "/org/freedesktop/portal/desktop";
const settings_iface = "org.freedesktop.portal.Settings";
/// How long `init` waits for the portal before carrying on. Late answers
/// still arrive through `dispatch`.
const startup_timeout_ns = 250 * std.time.ns_per_ms;

const Setting = enum {
    color_scheme,
    accent_color,
    contrast,
    enable_animations,
    text_scaling_factor,

    fn namespace(s: Setting) []const u8 {
        return switch (s) {
            .enable_animations, .text_scaling_factor => "org.gnome.desktop.interface",
            else => "org.freedesktop.appearance",
        };
    }

    fn key(s: Setting) []const u8 {
        return switch (s) {
            .color_scheme => "color-scheme",
            .accent_color => "accent-color",
            .contrast => "contrast",
            .enable_animations => "enable-animations",
            .text_scaling_factor => "text-scaling-factor",
        };
    }

    fn find(ns: []const u8, k: []const u8) ?Setting {
        for (std.enums.values(Setting)) |s| {
            if (std.mem.eql(u8, s.namespace(), ns) and std.mem.eql(u8, s.key(), k)) return s;
        }
        return null;
    }
};

/// Who gets the messages `System` does not use, and hears when the bus
/// drops: the desktop services in portal.zig.
pub const Listener = struct {
    ctx: *anyopaque,
    message: *const fn (ctx: *anyopaque, m: *const dbus.Message) void,
    dropped: *const fn (ctx: *anyopaque) void,
};

/// An outstanding portal read: its serial, and whether it already fell
/// back from `ReadOne` to the older `Read`.
const Pending = struct { serial: u32 = 0, legacy: bool = false };

pub const System = struct {
    allocator: std.mem.Allocator,
    env_theme: types.Theme,
    cached_theme: types.Theme,
    bus: ?dbus.Connection = null,
    pending: [std.enums.values(Setting).len]Pending = @splat(.{}),
    /// Portal `color-scheme`: 0 no preference, 1 dark, 2 light.
    color_scheme: u32 = 0,
    accent: ?[3]f32 = null,
    high_contrast: bool = false,
    reduce_motion: bool = false,
    text_scale: f32 = 1,
    listener: ?Listener = null,

    pub fn init(allocator: std.mem.Allocator) System {
        const env_theme = themeFromEnv();
        var self: System = .{ .allocator = allocator, .env_theme = env_theme, .cached_theme = env_theme };
        self.bus = dbus.Connection.session(allocator, .{ .timeout_ns = startup_timeout_ns }) catch null;
        if (self.bus != null) self.startPortal() catch self.dropBus();
        self.cached_theme = self.computeTheme();
        return self;
    }

    pub fn deinit(self: *System) void {
        self.dropBus();
        self.* = undefined;
    }

    fn dropBus(self: *System) void {
        const had = self.bus != null;
        if (self.bus) |*b| b.deinit();
        self.bus = null;
        if (had) if (self.listener) |l| l.dropped(l.ctx);
    }

    /// Subscribe to changes, then ask for every setting in one burst and
    /// give the portal a short while to answer.
    fn startPortal(self: *System) dbus.Error!void {
        const b = &self.bus.?;
        try b.addMatch(.{ .sender = portal_name, .path = portal_path, .interface = settings_iface, .member = "SettingChanged" });
        for (std.enums.values(Setting)) |s| try self.request(s, false);
        const deadline = sys.nowNs() + startup_timeout_ns;
        while (self.waiting()) {
            while (try b.dispatch()) |m| self.handle(&m);
            const now = sys.nowNs();
            if (!self.waiting() or now >= deadline or !try b.wait(deadline - now)) break;
        }
    }

    fn waiting(self: *const System) bool {
        for (self.pending) |p| if (p.serial != 0) return true;
        return false;
    }

    fn request(self: *System, s: Setting, legacy: bool) dbus.Error!void {
        const h = dbus.methodCall(portal_name, portal_path, settings_iface, if (legacy) "Read" else "ReadOne");
        self.pending[@backingInt(s)] = .{ .serial = try self.bus.?.sendArgs(h, .{ s.namespace(), s.key() }), .legacy = legacy };
    }

    fn handle(self: *System, m: *const dbus.Message) void {
        if (m.isSignal(settings_iface, "SettingChanged")) {
            if (!std.mem.eql(u8, m.path orelse "", portal_path)) return;
            var r = m.reader();
            const ns = r.string() catch return;
            const k = r.string() catch return;
            if (Setting.find(ns, k)) |s| self.apply(s, &r);
            return;
        }
        if (!self.handleReply(m)) if (self.listener) |l| l.message(l.ctx, m);
    }

    /// A reply to one of the settings reads. False for any other message.
    fn handleReply(self: *System, m: *const dbus.Message) bool {
        for (&self.pending, 0..) |*p, i| {
            if (p.serial == 0 or !m.isReplyTo(p.serial)) continue;
            const s: Setting = @fromBackingInt(@intCast(i));
            const legacy = p.legacy;
            p.* = .{};
            if (m.kind == .method_return) {
                var r = m.reader();
                self.apply(s, &r);
            } else if (!legacy and std.mem.eql(u8, m.error_name orelse "", "org.freedesktop.DBus.Error.UnknownMethod")) {
                // Portal versions before 2 only have `Read`.
                self.request(s, true) catch {};
            }
            return true;
        }
        return false;
    }

    /// Store a setting from a reader positioned at its variant. `Read`
    /// wraps the value in a second variant, so unwrap as many as there are.
    fn apply(self: *System, s: Setting, r: *dbus.Reader) void {
        var v = r.variant() catch return;
        while (v.peek() == 'v') v = v.variant() catch return;
        switch (s) {
            .color_scheme => self.color_scheme = readUint(&v) orelse 0,
            .contrast => self.high_contrast = (readUint(&v) orelse 0) == 1,
            .enable_animations => self.reduce_motion = !(v.boolean() catch true),
            .accent_color => self.accent = readAccent(&v),
            .text_scaling_factor => self.text_scale = readScale(&v),
        }
    }

    fn computeTheme(self: *const System) types.Theme {
        return switch (self.color_scheme) {
            1 => .dark,
            2 => .light,
            else => self.env_theme,
        };
    }

    /// Descriptor to poll for live setting changes, if any.
    pub fn fd(self: *const System) ?sys.fd_t {
        return if (self.bus) |*b| b.fd() else null;
    }

    /// Output is waiting for the socket; poll `fd()` for writing too.
    pub fn wantsWrite(self: *const System) bool {
        return if (self.bus) |*b| b.wantsWrite() else false;
    }

    /// Write pending output and process readable input on `fd()`; compare
    /// `appearance` before and after to see what changed.
    pub fn dispatch(self: *System) void {
        const b = if (self.bus) |*b| b else return;
        while (true) {
            const m = b.dispatch() catch {
                self.dropBus();
                break;
            } orelse break;
            self.handle(&m);
        }
        self.cached_theme = self.computeTheme();
    }

    pub fn appearance(self: *const System) types.Appearance {
        return .{
            .theme = self.cached_theme,
            .accent = self.accent,
            .high_contrast = self.high_contrast,
            .reduce_motion = self.reduce_motion,
            .reduce_transparency = self.high_contrast,
            .text_scale = self.text_scale,
        };
    }

    pub fn theme(self: *const System) types.Theme {
        return self.cached_theme;
    }
};

/// A double in a sane range for a text scale; 1 for anything else.
fn readScale(r: *dbus.Reader) f32 {
    if (r.peek() != 'd') return 1;
    const d = r.double() catch return 1;
    return if (std.math.isFinite(d) and d >= 0.5 and d <= 4) @floatCast(d) else 1;
}

fn readUint(r: *dbus.Reader) ?u32 {
    return switch (r.peek() orelse return null) {
        'u' => r.uint32() catch null,
        'i' => std.math.cast(u32, r.int32() catch return null),
        else => null,
    };
}

/// `(ddd)` with every component in 0..1; anything else means "not set".
fn readAccent(r: *dbus.Reader) ?[3]f32 {
    var c = r.structure() catch return null;
    var out: [3]f32 = undefined;
    for (&out) |*o| {
        const d = c.double() catch return null;
        if (!(d >= 0 and d <= 1)) return null;
        o.* = @floatCast(d);
    }
    return if (c.more()) null else out;
}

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

fn applyBody(sys_: *System, s: Setting, body: anytype) !void {
    var w: dbus.Writer = .init(std.testing.allocator);
    defer w.deinit();
    try w.put(body);
    var r = try dbus.Reader.init(w.bytes(), w.signature(), false);
    sys_.apply(s, &r);
}

test "portal values map to theme, accent, contrast and motion" {
    const V = dbus.Variant;
    var s: System = .{ .allocator = std.testing.allocator, .env_theme = .unknown, .cached_theme = .unknown };
    try applyBody(&s, .color_scheme, V(u32){ .value = 1 });
    try std.testing.expectEqual(types.Theme.dark, s.computeTheme());
    // `Read` (portal version 1) wraps the value in a second variant.
    try applyBody(&s, .color_scheme, V(V(u32)){ .value = .{ .value = 2 } });
    try std.testing.expectEqual(types.Theme.light, s.computeTheme());
    try applyBody(&s, .color_scheme, V(u32){ .value = 0 });
    try std.testing.expectEqual(types.Theme.unknown, s.computeTheme());
    s.env_theme = .dark;
    try std.testing.expectEqual(types.Theme.dark, s.computeTheme());
    try applyBody(&s, .accent_color, V(struct { f64, f64, f64 }){ .value = .{ 0.2, 0.4, 1.0 } });
    try std.testing.expectEqual([3]f32{ 0.2, 0.4, 1.0 }, s.accent.?);
    try applyBody(&s, .accent_color, V(struct { f64, f64, f64 }){ .value = .{ -1, 0, 0 } });
    try std.testing.expect(s.accent == null);
    try applyBody(&s, .contrast, V(u32){ .value = 1 });
    try std.testing.expect(s.high_contrast);
    try applyBody(&s, .enable_animations, V(bool){ .value = false });
    try std.testing.expect(s.appearance().reduce_motion);
    // A value of the wrong type leaves a sane default.
    try applyBody(&s, .color_scheme, V([]const u8){ .value = "dark" });
    try std.testing.expectEqual(@as(u32, 0), s.color_scheme);
    try std.testing.expectEqual(Setting.contrast, Setting.find("org.freedesktop.appearance", "contrast").?);
    try std.testing.expect(Setting.find("org.freedesktop.appearance", "nope") == null);
    // High contrast asks for solid surfaces too.
    try std.testing.expect(s.appearance().reduce_transparency);
    try applyBody(&s, .text_scaling_factor, V(f64){ .value = 1.5 });
    try std.testing.expectEqual(@as(f32, 1.5), s.appearance().text_scale);
    try applyBody(&s, .text_scaling_factor, V(f64){ .value = 40 });
    try std.testing.expectEqual(@as(f32, 1), s.appearance().text_scale);
    try std.testing.expectEqual(Setting.text_scaling_factor, Setting.find("org.gnome.desktop.interface", "text-scaling-factor").?);
}
