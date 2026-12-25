//! Linux / Unix system integration services modeled after SDL3:
//! - XDG Desktop Portal dark/light system theme via dynamically loaded `libdbus-1.so.3`
//!   (with `SettingChanged` live subscription + env var fallback)
//! - Battery / AC power state via `/sys/class/power_supply`
//! - Preferred locales via `LANGUAGE` / `LC_ALL` / `LC_MESSAGES` / `LANG`
const std = @import("std");
const builtin = @import("builtin");
const wio = @import("../wio.zig");
const internal = @import("../wio.internal.zig");

const DBusConnection = opaque {};
const DBusMessage = opaque {};

const DBusError = extern struct {
    name: ?[*:0]const u8 = null,
    message: ?[*:0]const u8 = null,
    dummy: u32 = 0,
    padding1: ?*anyopaque = null,
};

const DBusMessageIter = extern struct {
    dummy1: ?*anyopaque = null,
    dummy2: ?*anyopaque = null,
    dummy3: u32 = 0,
    dummy4: c_int = 0,
    dummy5: c_int = 0,
    dummy6: c_int = 0,
    dummy7: c_int = 0,
    dummy8: c_int = 0,
    dummy9: c_int = 0,
    dummy10: c_int = 0,
    dummy11: c_int = 0,
    pad1: c_int = 0,
    pad2: ?*anyopaque = null,
    pad3: ?*anyopaque = null,
};

const DBUS_BUS_SESSION: c_int = 0;
const DBUS_TYPE_UINT32: c_int = 'u';
const DBUS_TYPE_STRING: c_int = 's';
const DBUS_TYPE_VARIANT: c_int = 'v';
const DBUS_MESSAGE_TYPE_SIGNAL: c_int = 4;

const DbusApi = struct {
    lib: std.DynLib,
    conn: *DBusConnection,
    error_init: *const fn (*DBusError) callconv(.c) void,
    error_free: *const fn (*DBusError) callconv(.c) void,
    bus_get: *const fn (c_int, *DBusError) callconv(.c) ?*DBusConnection,
    bus_add_match: *const fn (*DBusConnection, [*:0]const u8, *DBusError) callconv(.c) void,
    connection_unref: *const fn (*DBusConnection) callconv(.c) void,
    connection_flush: *const fn (*DBusConnection) callconv(.c) void,
    connection_read_write: *const fn (*DBusConnection, c_int) callconv(.c) u32,
    connection_pop_message: *const fn (*DBusConnection) callconv(.c) ?*DBusMessage,
    connection_send_with_reply_and_block: *const fn (*DBusConnection, *DBusMessage, c_int, *DBusError) callconv(.c) ?*DBusMessage,
    message_new_method_call: *const fn ([*:0]const u8, [*:0]const u8, [*:0]const u8, [*:0]const u8) callconv(.c) ?*DBusMessage,
    message_unref: *const fn (*DBusMessage) callconv(.c) void,
    message_append_args: *const fn (*DBusMessage, c_int, ...) callconv(.c) u32,
    message_get_type: *const fn (*DBusMessage) callconv(.c) c_int,
    message_is_signal: *const fn (*DBusMessage, [*:0]const u8, [*:0]const u8) callconv(.c) u32,
    message_iter_init: *const fn (*DBusMessage, *DBusMessageIter) callconv(.c) u32,
    message_iter_get_arg_type: *const fn (*DBusMessageIter) callconv(.c) c_int,
    message_iter_recurse: *const fn (*DBusMessageIter, *DBusMessageIter) callconv(.c) void,
    message_iter_get_basic: *const fn (*DBusMessageIter, *anyopaque) callconv(.c) void,
    message_iter_next: *const fn (*DBusMessageIter) callconv(.c) u32,
};

var dbus: ?DbusApi = null;
var current_theme: wio.SystemTheme = .unknown;

pub fn init() void {
    current_theme = .unknown;
    if (initDbus()) |api| {
        dbus = api;
        if (queryPortalColorScheme(&api)) |theme| {
            current_theme = theme;
        }
        var err: DBusError = .{};
        api.error_init(&err);
        api.bus_add_match(
            api.conn,
            "type='signal',interface='org.freedesktop.portal.Settings',member='SettingChanged',arg0='org.freedesktop.appearance',arg1='color-scheme'",
            &err,
        );
        api.error_free(&err);
        api.connection_flush(api.conn);
    }
    if (current_theme == .unknown) {
        current_theme = detectThemeFromEnv();
    }
}

pub fn deinit() void {
    if (dbus) |*api| {
        api.connection_unref(api.conn);
        api.lib.close();
        dbus = null;
    }
    current_theme = .unknown;
}

pub fn getSystemTheme() wio.SystemTheme {
    if (current_theme == .unknown) {
        current_theme = detectThemeFromEnv();
    }
    return current_theme;
}

/// Non-blockingly pump pending DBus portal theme signals; returns the new
/// theme if it changed since the last check.
pub fn pollSystemThemeChange() ?wio.SystemTheme {
    const api = if (dbus) |*a| a else return null;
    _ = api.connection_read_write(api.conn, 0);
    var changed: ?wio.SystemTheme = null;
    while (api.connection_pop_message(api.conn)) |msg| {
        defer api.message_unref(msg);
        if (api.message_get_type(msg) != DBUS_MESSAGE_TYPE_SIGNAL) continue;
        if (api.message_is_signal(msg, "org.freedesktop.portal.Settings", "SettingChanged") == 0) continue;
        if (parseSettingChangedTheme(api, msg)) |next| {
            if (next != current_theme) {
                current_theme = next;
                changed = next;
            }
        }
    }
    return changed;
}

fn initDbus() ?DbusApi {
    var lib = std.DynLib.openZ("libdbus-1.so.3") catch return null;
    errdefer lib.close();

    const error_init = lib.lookup(@FieldType(DbusApi, "error_init"), "dbus_error_init") orelse return null;
    const error_free = lib.lookup(@FieldType(DbusApi, "error_free"), "dbus_error_free") orelse return null;
    const bus_get = lib.lookup(@FieldType(DbusApi, "bus_get"), "dbus_bus_get") orelse return null;
    const bus_add_match = lib.lookup(@FieldType(DbusApi, "bus_add_match"), "dbus_bus_add_match") orelse return null;
    const connection_unref = lib.lookup(@FieldType(DbusApi, "connection_unref"), "dbus_connection_unref") orelse return null;
    const connection_flush = lib.lookup(@FieldType(DbusApi, "connection_flush"), "dbus_connection_flush") orelse return null;
    const connection_read_write = lib.lookup(@FieldType(DbusApi, "connection_read_write"), "dbus_connection_read_write") orelse return null;
    const connection_pop_message = lib.lookup(@FieldType(DbusApi, "connection_pop_message"), "dbus_connection_pop_message") orelse return null;
    const connection_send_with_reply_and_block = lib.lookup(@FieldType(DbusApi, "connection_send_with_reply_and_block"), "dbus_connection_send_with_reply_and_block") orelse return null;
    const message_new_method_call = lib.lookup(@FieldType(DbusApi, "message_new_method_call"), "dbus_message_new_method_call") orelse return null;
    const message_unref = lib.lookup(@FieldType(DbusApi, "message_unref"), "dbus_message_unref") orelse return null;
    const message_append_args = lib.lookup(@FieldType(DbusApi, "message_append_args"), "dbus_message_append_args") orelse return null;
    const message_get_type = lib.lookup(@FieldType(DbusApi, "message_get_type"), "dbus_message_get_type") orelse return null;
    const message_is_signal = lib.lookup(@FieldType(DbusApi, "message_is_signal"), "dbus_message_is_signal") orelse return null;
    const message_iter_init = lib.lookup(@FieldType(DbusApi, "message_iter_init"), "dbus_message_iter_init") orelse return null;
    const message_iter_get_arg_type = lib.lookup(@FieldType(DbusApi, "message_iter_get_arg_type"), "dbus_message_iter_get_arg_type") orelse return null;
    const message_iter_recurse = lib.lookup(@FieldType(DbusApi, "message_iter_recurse"), "dbus_message_iter_recurse") orelse return null;
    const message_iter_get_basic = lib.lookup(@FieldType(DbusApi, "message_iter_get_basic"), "dbus_message_iter_get_basic") orelse return null;
    const message_iter_next = lib.lookup(@FieldType(DbusApi, "message_iter_next"), "dbus_message_iter_next") orelse return null;

    var err: DBusError = .{};
    error_init(&err);
    defer error_free(&err);
    const conn = bus_get(DBUS_BUS_SESSION, &err) orelse return null;

    return .{
        .lib = lib,
        .conn = conn,
        .error_init = error_init,
        .error_free = error_free,
        .bus_get = bus_get,
        .bus_add_match = bus_add_match,
        .connection_unref = connection_unref,
        .connection_flush = connection_flush,
        .connection_read_write = connection_read_write,
        .connection_pop_message = connection_pop_message,
        .connection_send_with_reply_and_block = connection_send_with_reply_and_block,
        .message_new_method_call = message_new_method_call,
        .message_unref = message_unref,
        .message_append_args = message_append_args,
        .message_get_type = message_get_type,
        .message_is_signal = message_is_signal,
        .message_iter_init = message_iter_init,
        .message_iter_get_arg_type = message_iter_get_arg_type,
        .message_iter_recurse = message_iter_recurse,
        .message_iter_get_basic = message_iter_get_basic,
        .message_iter_next = message_iter_next,
    };
}

fn mapPortalColorScheme(val: u32) wio.SystemTheme {
    return switch (val) {
        1 => .dark,
        2 => .light,
        else => .unknown,
    };
}

fn extractVariantUint32(api: *const DbusApi, start_iter: *DBusMessageIter) ?u32 {
    var iter = start_iter.*;
    var depth: u8 = 0;
    while (depth < 4) : (depth += 1) {
        const t = api.message_iter_get_arg_type(&iter);
        if (t == DBUS_TYPE_UINT32) {
            var val: u32 = 0;
            api.message_iter_get_basic(&iter, &val);
            return val;
        } else if (t == DBUS_TYPE_VARIANT) {
            var sub: DBusMessageIter = .{};
            api.message_iter_recurse(&iter, &sub);
            iter = sub;
        } else {
            return null;
        }
    }
    return null;
}

fn queryPortalColorScheme(api: *const DbusApi) ?wio.SystemTheme {
    const msg = api.message_new_method_call(
        "org.freedesktop.portal.Desktop",
        "/org/freedesktop/portal/desktop",
        "org.freedesktop.portal.Settings",
        "Read",
    ) orelse return null;
    defer api.message_unref(msg);

    var ns: [*:0]const u8 = "org.freedesktop.appearance";
    var key: [*:0]const u8 = "color-scheme";
    if (api.message_append_args(msg, DBUS_TYPE_STRING, &ns, DBUS_TYPE_STRING, &key, @as(c_int, 0)) == 0) {
        return null;
    }

    var err: DBusError = .{};
    api.error_init(&err);
    defer api.error_free(&err);

    // 300 ms timeout matching SDL3's `SDL_system_theme.c`.
    const reply = api.connection_send_with_reply_and_block(api.conn, msg, 300, &err) orelse return null;
    defer api.message_unref(reply);

    var iter: DBusMessageIter = .{};
    if (api.message_iter_init(reply, &iter) == 0) return null;
    const val = extractVariantUint32(api, &iter) orelse return null;
    return mapPortalColorScheme(val);
}

fn parseSettingChangedTheme(api: *const DbusApi, msg: *DBusMessage) ?wio.SystemTheme {
    var iter: DBusMessageIter = .{};
    if (api.message_iter_init(msg, &iter) == 0) return null;
    if (api.message_iter_get_arg_type(&iter) != DBUS_TYPE_STRING) return null;
    var ns_ptr: [*:0]const u8 = "";
    api.message_iter_get_basic(&iter, @ptrCast(&ns_ptr));
    if (!std.mem.eql(u8, std.mem.sliceTo(ns_ptr, 0), "org.freedesktop.appearance")) return null;

    if (api.message_iter_next(&iter) == 0) return null;
    if (api.message_iter_get_arg_type(&iter) != DBUS_TYPE_STRING) return null;
    var key_ptr: [*:0]const u8 = "";
    api.message_iter_get_basic(&iter, @ptrCast(&key_ptr));
    if (!std.mem.eql(u8, std.mem.sliceTo(key_ptr, 0), "color-scheme")) return null;

    if (api.message_iter_next(&iter) == 0) return null;
    const val = extractVariantUint32(api, &iter) orelse return null;
    return mapPortalColorScheme(val);
}

fn detectThemeFromEnv() wio.SystemTheme {
    if (std.c.getenv("GTK_THEME")) |val| {
        const s = std.mem.sliceTo(val, 0);
        if (std.ascii.endsWithIgnoreCase(s, ":dark") or std.ascii.endsWithIgnoreCase(s, "-dark")) {
            return .dark;
        }
        if (std.ascii.endsWithIgnoreCase(s, ":light") or std.ascii.endsWithIgnoreCase(s, "-light")) {
            return .light;
        }
    }
    if (std.c.getenv("COLORFGBG")) |val| {
        const s = std.mem.sliceTo(val, 0);
        if (std.mem.lastIndexOfScalar(u8, s, ';')) |idx| {
            const bg = std.fmt.parseInt(u32, s[idx + 1 ..], 10) catch 99;
            if (bg <= 6 or bg == 8) return .dark;
            if (bg <= 15) return .light;
        }
    }
    return .unknown;
}

/// Read battery / AC power state from Linux `/sys/class/power_supply` (matching
/// SDL3 `SDL_GetPowerInfo_Linux_sys_class_power_supply`).
pub fn getPowerInfo() wio.PowerInfo {
    if (builtin.os.tag != .linux) return .{};

    var dir = std.Io.Dir.openDirAbsolute(internal.io, "/sys/class/power_supply", .{ .iterate = true }) catch return .{};
    defer dir.close(internal.io);

    var found_battery = false;
    var any_charging = false;
    var any_discharging = false;
    var any_full = false;
    var ac_online = false;
    var cap_sum: u64 = 0;
    var cap_count: u64 = 0;
    var total_energy: u64 = 0;
    var total_power: u64 = 0;

    var it = dir.iterate();
    while (it.next(internal.io) catch null) |entry| {
        if (entry.kind != .directory and entry.kind != .sym_link) continue;
        var path_buf: [256]u8 = undefined;
        var val_buf: [64]u8 = undefined;

        const typ = readSysFile(&path_buf, &val_buf, entry.name, "type") orelse continue;
        if (std.mem.eql(u8, typ, "Mains")) {
            if (readSysFile(&path_buf, &val_buf, entry.name, "online")) |on| {
                if (std.mem.eql(u8, on, "1")) ac_online = true;
            }
            continue;
        }
        if (!std.mem.eql(u8, typ, "Battery")) continue;

        // Ignore peripheral batteries (mice/keyboards with scope == "Device").
        if (readSysFile(&path_buf, &val_buf, entry.name, "scope")) |scope| {
            if (std.mem.eql(u8, scope, "Device")) continue;
        }

        found_battery = true;
        if (readSysFile(&path_buf, &val_buf, entry.name, "status")) |st| {
            if (std.mem.eql(u8, st, "Charging")) any_charging = true else if (std.mem.eql(u8, st, "Discharging")) any_discharging = true else if (std.mem.eql(u8, st, "Full")) any_full = true;
        }
        if (readSysInt(&path_buf, &val_buf, entry.name, "capacity")) |cap| {
            cap_sum += @min(cap, 100);
            cap_count += 1;
        }
        if (readSysInt(&path_buf, &val_buf, entry.name, "energy_now")) |en| {
            if (readSysInt(&path_buf, &val_buf, entry.name, "power_now")) |pw| {
                total_energy += en;
                total_power += pw;
            }
        } else if (readSysInt(&path_buf, &val_buf, entry.name, "charge_now")) |ch| {
            if (readSysInt(&path_buf, &val_buf, entry.name, "current_now")) |cur| {
                total_energy += ch;
                total_power += cur;
            }
        }
    }

    if (!found_battery) {
        return .{ .state = if (ac_online) .no_battery else .unknown };
    }

    const state: wio.PowerState = if (any_charging)
        .charging
    else if (any_discharging)
        .on_battery
    else if (any_full or ac_online)
        .charged
    else
        .unknown;

    const pct: ?u8 = if (cap_count > 0) @intCast(cap_sum / cap_count) else null;
    const secs: ?u32 = if (state == .on_battery and total_power > 0)
        std.math.lossyCast(u32, (total_energy * 3600) / total_power)
    else
        null;

    return .{ .state = state, .percent = pct, .seconds_remaining = secs };
}

fn readSysFile(path_buf: *[256]u8, val_buf: *[64]u8, dev: []const u8, attr: []const u8) ?[]const u8 {
    // Use raw POSIX open/read because Linux sysfs battery attributes legitimately
    // return ENODEV / EINVAL on unsupported sensors, which `std.Io.File` logs as
    // `unexpected errno` in debug builds.
    const path = std.fmt.bufPrint(path_buf[0 .. path_buf.len - 1], "/sys/class/power_supply/{s}/{s}", .{ dev, attr }) catch return null;
    path_buf[path.len] = 0;
    const path_z: [*:0]const u8 = @ptrCast(path_buf[0..path.len :0].ptr);
    const fd = std.c.open(path_z, .{ .ACCMODE = .RDONLY }, @as(std.c.mode_t, 0));
    if (fd < 0) return null;
    defer _ = std.c.close(fd);
    const n = std.c.read(fd, val_buf, val_buf.len);
    if (n <= 0) return null;
    return std.mem.trim(u8, val_buf[0..@intCast(n)], " \t\r\n");
}

fn readSysInt(path_buf: *[256]u8, val_buf: *[64]u8, dev: []const u8, attr: []const u8) ?u64 {
    const s = readSysFile(path_buf, val_buf, dev, attr) orelse return null;
    return std.fmt.parseInt(u64, s, 10) catch null;
}

/// Parse user preferred locales from Unix environment variables matching SDL3
/// `src/locale/unix/SDL_syslocale.c` (`LANGUAGE` > `LC_ALL` > `LC_MESSAGES` > `LANG`).
pub fn getPreferredLocales(allocator: std.mem.Allocator) ![][]u8 {
    var list: std.ArrayList([]u8) = .empty;
    errdefer {
        for (list.items) |s| allocator.free(s);
        list.deinit(allocator);
    }

    const vars = [_][*:0]const u8{ "LANGUAGE", "LC_ALL", "LC_MESSAGES", "LANG" };
    for (vars) |env_name| {
        const raw = std.c.getenv(env_name) orelse continue;
        const val = std.mem.sliceTo(raw, 0);
        if (val.len == 0) continue;
        var it = std.mem.tokenizeScalar(u8, val, ':');
        while (it.next()) |entry| {
            var cleaned = entry;
            if (std.mem.indexOfScalar(u8, cleaned, '.')) |dot| cleaned = cleaned[0..dot];
            if (std.mem.indexOfScalar(u8, cleaned, '@')) |at| cleaned = cleaned[0..at];
            if (cleaned.len == 0) continue;
            if (std.mem.eql(u8, cleaned, "C") or std.mem.eql(u8, cleaned, "POSIX")) continue;

            var dup = false;
            for (list.items) |existing| {
                if (std.mem.eql(u8, existing, cleaned)) {
                    dup = true;
                    break;
                }
            }
            if (!dup) {
                try list.append(allocator, try allocator.dupe(u8, cleaned));
            }
        }
        if (list.items.len > 0) break;
    }

    return list.toOwnedSlice(allocator);
}
