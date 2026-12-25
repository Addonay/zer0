//! SDL3-inspired input state trackers, multi-click detection (using accumulated
//! relative motion just like `SDL_mouse.c`), keyboard state bitset, stylus/pen
//! event model, multi-MIME clipboard store with lazy provider & sequence guard,
//! and system theme / power / text-input types.
const std = @import("std");

pub const SystemTheme = enum(u8) {
    unknown,
    light,
    dark,
};

pub const PowerState = enum(u8) {
    unknown,
    on_battery,
    no_battery,
    charging,
    charged,
};

pub const PowerInfo = struct {
    state: PowerState = .unknown,
    /// Battery charge percentage `0..100` when available.
    percent: ?u8 = null,
    /// Estimated seconds remaining when discharging, if known.
    seconds_remaining: ?u32 = null,
};

pub const TextInputPurpose = enum(u8) {
    normal,
    password,
    email,
    number,
    url,
    search,
    phone,
    terminal,
};

pub const ScrollSource = enum(u8) {
    unknown,
    wheel,
    finger,
    continuous,
    wheel_tilt,
};

pub const ScrollMeta = struct {
    inverted: bool = false,
    source: ScrollSource = .unknown,
};

pub const MousePosition = struct {
    x: f32 = 0,
    y: f32 = 0,
};

pub const MouseButtons = packed struct(u8) {
    left: bool = false,
    right: bool = false,
    middle: bool = false,
    back: bool = false,
    forward: bool = false,
    _pad: u3 = 0,

    pub fn any(self: MouseButtons) bool {
        return @as(u8, @bitCast(self)) != 0;
    }
};

/// Extended modifier state preserving backward-compatible `control/shift/alt/gui`
/// fields while adding left/right distinction and lock keys (SDL3 `SDL_Keymod`).
pub const Modifiers = struct {
    control: bool = false,
    shift: bool = false,
    alt: bool = false,
    gui: bool = false,
    left_control: bool = false,
    right_control: bool = false,
    left_shift: bool = false,
    right_shift: bool = false,
    left_alt: bool = false,
    right_alt: bool = false,
    left_gui: bool = false,
    right_gui: bool = false,
    caps_lock: bool = false,
    num_lock: bool = false,
    scroll_lock: bool = false,
    alt_gr: bool = false,

    pub fn eql(a: Modifiers, b: Modifiers) bool {
        return std.meta.eql(a, b);
    }

    pub fn normalizeComposites(self: *Modifiers) void {
        self.control = self.control or self.left_control or self.right_control;
        self.shift = self.shift or self.left_shift or self.right_shift;
        self.alt = self.alt or self.left_alt or self.right_alt;
        self.gui = self.gui or self.left_gui or self.right_gui;
    }
};

/// Live pressed-key bitset indexed by `@intFromEnum(wio.Key)` (USB HID key
/// code space 0..255), matching SDL3 `SDL_GetKeyboardState`.
pub const KeyboardState = struct {
    down: std.StaticBitSet(256) = .empty,
    modifiers: Modifiers = .{},

    pub fn onKeyDown(self: *KeyboardState, key_code: u8) void {
        self.down.set(key_code);
    }

    pub fn onKeyUp(self: *KeyboardState, key_code: u8) void {
        self.down.unset(key_code);
    }

    pub fn isDown(self: *const KeyboardState, key_code: u8) bool {
        return self.down.isSet(key_code);
    }

    pub fn count(self: *const KeyboardState) usize {
        return self.down.count();
    }

    pub fn clear(self: *KeyboardState) void {
        self.down = .empty;
        self.modifiers = .{};
    }
};

/// SDL3-style per-button multi-click detector (`SDL_mouse.c`).
/// Tracks accumulated relative motion (`motion_x`, `motion_y`) since the last
/// press rather than clamped absolute positions, so double/triple clicks work
/// reliably near window borders and in relative mode.
pub const MultiClickTracker = struct {
    pub const max_buttons: usize = 8;

    const ButtonState = struct {
        last_timestamp_ns: i64 = 0,
        clicks: u8 = 0,
        motion_x: f64 = 0,
        motion_y: f64 = 0,
        has_last: bool = false,
    };

    double_click_time_ns: i64 = 500 * std.time.ns_per_ms,
    double_click_radius: f32 = 8.0,
    last_x: f32 = 0,
    last_y: f32 = 0,
    has_pos: bool = false,
    states: [max_buttons]ButtonState = @splat(.{}),

    pub fn onMotionAbs(self: *MultiClickTracker, x: f32, y: f32) void {
        if (self.has_pos) {
            self.onMotionDelta(x - self.last_x, y - self.last_y);
        }
        self.last_x = x;
        self.last_y = y;
        self.has_pos = true;
    }

    pub fn onMotionDelta(self: *MultiClickTracker, dx: f32, dy: f32) void {
        for (&self.states) |*st| {
            if (st.has_last) {
                st.motion_x += @abs(@as(f64, dx));
                st.motion_y += @abs(@as(f64, dy));
            }
        }
    }

    pub fn onButtonDown(self: *MultiClickTracker, button: u8, timestamp_ns: i64) u8 {
        if (button >= max_buttons) return 1;
        // Pressing a different button resets other buttons' multi-click streaks.
        for (&self.states, 0..) |*other, idx| {
            if (idx != button) other.has_last = false;
        }
        const st = &self.states[button];
        const radius: f64 = self.double_click_radius;
        const within_time = st.has_last and
            timestamp_ns >= st.last_timestamp_ns and
            (timestamp_ns - st.last_timestamp_ns) <= self.double_click_time_ns;
        const within_radius = st.motion_x <= radius and st.motion_y <= radius;
        if (within_time and within_radius) {
            st.clicks = st.clicks +| 1;
        } else {
            st.clicks = 1;
        }
        st.last_timestamp_ns = timestamp_ns;
        st.motion_x = 0;
        st.motion_y = 0;
        st.has_last = true;
        return st.clicks;
    }

    pub fn lastClicks(self: *const MultiClickTracker, button: u8) u8 {
        if (button >= max_buttons) return 1;
        const c = self.states[button].clicks;
        return if (c == 0) 1 else c;
    }

    pub fn reset(self: *MultiClickTracker) void {
        self.states = @splat(.{});
        self.has_pos = false;
    }
};

pub const PenId = u32;

pub const PenTool = enum(u8) {
    unknown,
    pen,
    eraser,
    brush,
    pencil,
    airbrush,
};

pub const PenEventKind = enum(u8) {
    proximity_in,
    proximity_out,
    down,
    up,
    motion,
    button_down,
    button_up,
};

/// Stylus / drawing tablet event modeled after SDL3's `SDL_pen.h`.
pub const PenEvent = struct {
    pen_id: PenId = 1,
    tool: PenTool = .pen,
    kind: PenEventKind = .motion,
    x: f32 = 0,
    y: f32 = 0,
    /// Normalized `0.0..1.0`.
    pressure: f32 = 0,
    /// Horizontal tilt angle `-90.0..90.0` degrees.
    tilt_x: f32 = 0,
    /// Vertical tilt angle `-90.0..90.0` degrees.
    tilt_y: f32 = 0,
    /// Hover distance `0.0..1.0`.
    distance: f32 = 0,
    /// Barrel rotation `-180.0..179.9` degrees.
    rotation: f32 = 0,
    /// Airbrush / finger wheel slider `0.0..1.0`.
    slider: f32 = 0,
    eraser: bool = false,
    in_proximity: bool = false,
    tip_down: bool = false,
    /// Barrel button index (`1..5`, `0` when not a button event).
    button: u8 = 0,
};

pub const ClipboardTarget = enum(u8) {
    system,
    primary,
};

pub const ClipboardItem = struct {
    mime: []const u8,
    bytes: []const u8,
};

pub const ClipboardData = struct {
    target: ClipboardTarget,
    mime: []const u8,
    bytes: ?[]const u8,
};

pub const ClipboardUpdate = struct {
    target: ClipboardTarget,
    /// True if this process owns the updated selection; false if another app took it.
    owner: bool,
};

/// Lazy SDL3-style clipboard provider (`SDL_ClipboardDataCallback` + cleanup).
pub const ClipboardProvider = struct {
    getData: *const fn (userdata: ?*anyopaque, mime: []const u8) ?[]const u8,
    cleanup: ?*const fn (userdata: ?*anyopaque) void = null,
    userdata: ?*anyopaque = null,
};

/// Standard text MIME types in SDL3 priority order.
pub const text_mime_types = [_][]const u8{
    "text/plain;charset=utf-8",
    "UTF8_STRING",
    "text/plain",
    "STRING",
    "TEXT",
};

pub fn isTextMime(mime: []const u8) bool {
    for (text_mime_types) |t| {
        if (std.mem.eql(u8, mime, t)) return true;
    }
    return false;
}

/// Reusable multi-MIME + lazy-provider clipboard store with monotonic sequence
/// guard (prevents stale async OS cancellation events from clobbering newer
/// ownership, matching `SDL_clipboard.c`).
pub const ClipboardStore = struct {
    const OwnedEntry = struct {
        mime: []u8,
        bytes: []u8,
    };

    entries: std.ArrayList(OwnedEntry) = .empty,
    provider: ?ClipboardProvider = null,
    provider_mimes: std.ArrayList([]u8) = .empty,
    sequence: u64 = 0,
    owned: bool = false,

    pub fn deinit(self: *ClipboardStore, allocator: std.mem.Allocator) void {
        self.clear(allocator);
        self.entries.deinit(allocator);
        self.provider_mimes.deinit(allocator);
    }

    fn nextSeq(self: *ClipboardStore) u64 {
        self.sequence +%= 1;
        if (self.sequence == 0) self.sequence = 1;
        return self.sequence;
    }

    pub fn clear(self: *ClipboardStore, allocator: std.mem.Allocator) void {
        if (self.provider) |prov| {
            if (prov.cleanup) |cleanup_fn| cleanup_fn(prov.userdata);
            self.provider = null;
        }
        for (self.provider_mimes.items) |m| allocator.free(m);
        self.provider_mimes.clearRetainingCapacity();

        for (self.entries.items) |e| {
            allocator.free(e.mime);
            allocator.free(e.bytes);
        }
        self.entries.clearRetainingCapacity();
        self.owned = false;
    }

    /// Clear ownership only if `expected_seq` still matches the active sequence.
    pub fn cancelIfSequence(self: *ClipboardStore, allocator: std.mem.Allocator, expected_seq: u64) bool {
        if (self.sequence != expected_seq) return false;
        self.clear(allocator);
        return true;
    }

    pub fn setItems(self: *ClipboardStore, allocator: std.mem.Allocator, items: []const ClipboardItem) !u64 {
        self.clear(allocator);
        for (items) |it| {
            const m = try allocator.dupe(u8, it.mime);
            errdefer allocator.free(m);
            const b = try allocator.dupe(u8, it.bytes);
            errdefer allocator.free(b);
            try self.entries.append(allocator, .{ .mime = m, .bytes = b });
        }
        self.owned = true;
        return self.nextSeq();
    }

    pub fn setText(self: *ClipboardStore, allocator: std.mem.Allocator, text: []const u8) !u64 {
        return self.setItems(allocator, &.{
            .{ .mime = "text/plain;charset=utf-8", .bytes = text },
            .{ .mime = "UTF8_STRING", .bytes = text },
            .{ .mime = "text/plain", .bytes = text },
        });
    }

    pub fn setProvider(
        self: *ClipboardStore,
        allocator: std.mem.Allocator,
        mimes: []const []const u8,
        provider: ClipboardProvider,
    ) !u64 {
        self.clear(allocator);
        for (mimes) |mime| {
            const dup = try allocator.dupe(u8, mime);
            errdefer allocator.free(dup);
            try self.provider_mimes.append(allocator, dup);
        }
        self.provider = provider;
        self.owned = true;
        return self.nextSeq();
    }

    pub fn mimeCount(self: *const ClipboardStore) usize {
        return if (self.provider != null) self.provider_mimes.items.len else self.entries.items.len;
    }

    pub fn mimeAt(self: *const ClipboardStore, idx: usize) []const u8 {
        return if (self.provider != null) self.provider_mimes.items[idx] else self.entries.items[idx].mime;
    }

    pub fn hasMime(self: *const ClipboardStore, mime: []const u8) bool {
        if (!self.owned) return false;
        const n = self.mimeCount();
        for (0..n) |i| {
            if (std.mem.eql(u8, self.mimeAt(i), mime)) return true;
        }
        return false;
    }

    pub fn getData(self: *const ClipboardStore, mime: []const u8) ?[]const u8 {
        if (!self.owned) return null;
        if (self.provider) |prov| {
            if (!self.hasMime(mime)) return null;
            return prov.getData(prov.userdata, mime);
        }
        for (self.entries.items) |e| {
            if (std.mem.eql(u8, e.mime, mime)) return e.bytes;
        }
        // Text MIME alias fallback (e.g., requesting STRING/TEXT when UTF8_STRING is stored).
        if (isTextMime(mime)) {
            for (text_mime_types) |tm| {
                for (self.entries.items) |e| {
                    if (std.mem.eql(u8, e.mime, tm)) return e.bytes;
                }
            }
        }
        return null;
    }

    pub fn getText(self: *const ClipboardStore) ?[]const u8 {
        for (text_mime_types) |tm| {
            if (self.getData(tm)) |bytes| return bytes;
        }
        return null;
    }

    pub fn copyMimeTypes(self: *const ClipboardStore, allocator: std.mem.Allocator) ![][]u8 {
        const n = self.mimeCount();
        if (!self.owned or n == 0) return &.{};
        const out = try allocator.alloc([]u8, n);
        var built: usize = 0;
        errdefer {
            for (out[0..built]) |s| allocator.free(s);
            allocator.free(out);
        }
        for (0..n) |i| {
            out[built] = try allocator.dupe(u8, self.mimeAt(i));
            built += 1;
        }
        return out;
    }
};

test "multi-click tracker counts double and triple clicks, respects radius and timeout, resets on button switch" {
    var mc: MultiClickTracker = .{
        .double_click_time_ns = 500 * std.time.ns_per_ms,
        .double_click_radius = 6.0,
    };
    mc.onMotionAbs(100, 100);
    try std.testing.expectEqual(@as(u8, 1), mc.onButtonDown(0, 100 * std.time.ns_per_ms));
    mc.onMotionAbs(103, 102); // dx=3, dy=2 <= 6
    try std.testing.expectEqual(@as(u8, 2), mc.onButtonDown(0, 300 * std.time.ns_per_ms));
    mc.onMotionAbs(104, 103); // dx=1, dy=1 <= 6
    try std.testing.expectEqual(@as(u8, 3), mc.onButtonDown(0, 500 * std.time.ns_per_ms));

    // Timeout resets count to 1.
    try std.testing.expectEqual(@as(u8, 1), mc.onButtonDown(0, 1200 * std.time.ns_per_ms));

    // Motion exceeding radius resets count to 1 even within timeout.
    mc.onMotionDelta(5.0, 0.0);
    mc.onMotionDelta(-5.0, 0.0); // total motion_x = 10 > 6! (SDL3 accumulated-delta invariant!)
    try std.testing.expectEqual(@as(u8, 1), mc.onButtonDown(0, 1300 * std.time.ns_per_ms));

    // Pressing another button resets button 0 streak.
    try std.testing.expectEqual(@as(u8, 1), mc.onButtonDown(1, 1350 * std.time.ns_per_ms));
    try std.testing.expectEqual(@as(u8, 1), mc.onButtonDown(0, 1400 * std.time.ns_per_ms));
}

test "clipboard store supports multi-MIME, lazy provider with cleanup, and sequence guard" {
    const alloc = std.testing.allocator;
    var store: ClipboardStore = .{};
    defer store.deinit(alloc);

    const seq1 = try store.setItems(alloc, &.{
        .{ .mime = "text/plain;charset=utf-8", .bytes = "hello" },
        .{ .mime = "text/html", .bytes = "<b>hello</b>" },
    });
    try std.testing.expect(store.hasMime("text/html"));
    try std.testing.expectEqualStrings("hello", store.getText().?);
    try std.testing.expectEqualStrings("<b>hello</b>", store.getData("text/html").?);

    const State = struct {
        cleaned: usize = 0,
        calls: usize = 0,
        fn get(raw: ?*anyopaque, mime: []const u8) ?[]const u8 {
            const st: *@This() = @ptrCast(@alignCast(raw.?));
            st.calls += 1;
            if (std.mem.eql(u8, mime, "image/png")) return "\x89PNG";
            return null;
        }
        fn clean(raw: ?*anyopaque) void {
            const st: *@This() = @ptrCast(@alignCast(raw.?));
            st.cleaned += 1;
        }
    };
    var state: State = .{};
    const seq2 = try store.setProvider(alloc, &.{"image/png"}, .{
        .getData = State.get,
        .cleanup = State.clean,
        .userdata = &state,
    });
    // Stale cancel from seq1 must NOT clear seq2!
    try std.testing.expect(!store.cancelIfSequence(alloc, seq1));
    try std.testing.expectEqual(@as(usize, 0), state.cleaned);
    try std.testing.expectEqualStrings("\x89PNG", store.getData("image/png").?);
    try std.testing.expectEqual(@as(usize, 1), state.calls);

    // Matching sequence clears & invokes cleanup exactly once.
    try std.testing.expect(store.cancelIfSequence(alloc, seq2));
    try std.testing.expectEqual(@as(usize, 1), state.cleaned);
    try std.testing.expect(!store.owned);
}
