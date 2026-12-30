//! Keyboard chord parser, focus-scoped keymap registry, multi-stroke chord
//! sequence buffer (e.g. `Ctrl+K Ctrl+S`), conflict detection, repeat policy,
//! and IME/text-input bypass rules (spec/50-behavior.md).
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");

pub const Modifiers = packed struct(u8) {
    ctrl: bool = false,
    shift: bool = false,
    alt: bool = false,
    super: bool = false,
    _pad: u4 = 0,

    pub const none: Modifiers = .{};

    pub fn eql(a: Modifiers, b: Modifiers) bool {
        return @as(u8, @bitCast(a)) == @as(u8, @bitCast(b));
    }

    pub fn hasCommandMod(self: Modifiers) bool {
        return self.ctrl or self.alt or self.super;
    }
};

pub const KeyCode = enum(u16) {
    none = 0,
    a,
    b,
    c,
    d,
    e,
    f,
    g,
    h,
    i,
    j,
    k,
    l,
    m,
    n,
    o,
    p,
    q,
    r,
    s,
    t,
    u,
    v,
    w,
    x,
    y,
    z,
    d0,
    d1,
    d2,
    d3,
    d4,
    d5,
    d6,
    d7,
    d8,
    d9,
    enter,
    escape,
    tab,
    backspace,
    delete,
    space,
    up,
    down,
    left,
    right,
    home,
    end,
    page_up,
    page_down,
    f1,
    f2,
    f3,
    f4,
    f5,
    f6,
    f7,
    f8,
    f9,
    f10,
    f11,
    f12,
    slash,
    comma,
    period,
    minus,
    equal,
    bracket_left,
    bracket_right,

    pub fn isPrintable(self: KeyCode) bool {
        const v = @backingInt(self);
        return (v >= @backingInt(KeyCode.a) and v <= @backingInt(KeyCode.d9)) or
            self == .space or self == .slash or self == .comma or
            self == .period or self == .minus or self == .equal or
            self == .bracket_left or self == .bracket_right;
    }
};

pub const Stroke = struct {
    key: KeyCode,
    mods: Modifiers = .none,

    pub fn eql(a: Stroke, b: Stroke) bool {
        return a.key == b.key and a.mods.eql(b.mods);
    }

    pub fn hash(self: Stroke) u64 {
        const raw: u64 = (@as(u64, @backingInt(self.key)) << 8) | @as(u8, @bitCast(self.mods));
        return raw *% 0x9e3779b97f4a7c15;
    }

    /// Parse strings like `"Ctrl+Shift+K"`, `"Cmd+P"`, `"Alt+Enter"`, or `"Escape"`.
    pub fn parse(spec: []const u8) error{InvalidChord}!Stroke {
        var mods: Modifiers = .none;
        var key: ?KeyCode = null;
        var it = std.mem.splitScalar(u8, spec, '+');
        while (it.next()) |raw_part| {
            const part = std.mem.trim(u8, raw_part, " \t");
            if (part.len == 0) return error.InvalidChord;
            if (std.ascii.eqlIgnoreCase(part, "ctrl") or std.ascii.eqlIgnoreCase(part, "control")) {
                mods.ctrl = true;
            } else if (std.ascii.eqlIgnoreCase(part, "shift")) {
                mods.shift = true;
            } else if (std.ascii.eqlIgnoreCase(part, "alt") or std.ascii.eqlIgnoreCase(part, "option")) {
                mods.alt = true;
            } else if (std.ascii.eqlIgnoreCase(part, "super") or std.ascii.eqlIgnoreCase(part, "cmd") or std.ascii.eqlIgnoreCase(part, "meta")) {
                mods.super = true;
            } else {
                if (key != null) return error.InvalidChord;
                key = parseKeyName(part) orelse return error.InvalidChord;
            }
        }
        return .{ .key = key orelse return error.InvalidChord, .mods = mods };
    }
};

fn parseKeyName(name: []const u8) ?KeyCode {
    if (name.len == 1) {
        const ch = std.ascii.toLower(name[0]);
        if (ch >= 'a' and ch <= 'z') return @fromBackingInt(@intCast(@backingInt(KeyCode.a) + (ch - 'a')));
        if (ch >= '0' and ch <= '9') return @fromBackingInt(@intCast(@backingInt(KeyCode.d0) + (ch - '0')));
        return switch (ch) {
            '/' => .slash,
            ',' => .comma,
            '.' => .period,
            '-' => .minus,
            '=' => .equal,
            '[' => .bracket_left,
            ']' => .bracket_right,
            ' ' => .space,
            else => null,
        };
    }
    const table = [_]struct { []const u8, KeyCode }{
        .{ "enter", .enter },
        .{ "return", .enter },
        .{ "esc", .escape },
        .{ "escape", .escape },
        .{ "tab", .tab },
        .{ "backspace", .backspace },
        .{ "del", .delete },
        .{ "delete", .delete },
        .{ "space", .space },
        .{ "up", .up },
        .{ "down", .down },
        .{ "left", .left },
        .{ "right", .right },
        .{ "home", .home },
        .{ "end", .end },
        .{ "pageup", .page_up },
        .{ "pagedown", .page_down },
        .{ "f1", .f1 },
        .{ "f2", .f2 },
        .{ "f3", .f3 },
        .{ "f4", .f4 },
        .{ "f5", .f5 },
        .{ "f6", .f6 },
        .{ "f7", .f7 },
        .{ "f8", .f8 },
        .{ "f9", .f9 },
        .{ "f10", .f10 },
        .{ "f11", .f11 },
        .{ "f12", .f12 },
    };
    for (table) |pair| {
        if (std.ascii.eqlIgnoreCase(name, pair[0])) return pair[1];
    }
    return null;
}

pub const max_chord_len: usize = 2;

pub const Chord = struct {
    strokes: [max_chord_len]Stroke = @splat(.{ .key = .none }),
    len: u8 = 0,

    pub fn single(s: Stroke) Chord {
        return .{ .strokes = .{ s, .{ .key = .none } }, .len = 1 };
    }

    pub fn pair(first: Stroke, second: Stroke) Chord {
        return .{ .strokes = .{ first, second }, .len = 2 };
    }

    /// Parse space-separated sequence such as `"Ctrl+K Ctrl+S"`.
    pub fn parse(spec: []const u8) error{InvalidChord}!Chord {
        var c: Chord = .{};
        var it = std.mem.tokenizeScalar(u8, spec, ' ');
        while (it.next()) |tok| {
            if (c.len >= max_chord_len) return error.InvalidChord;
            c.strokes[c.len] = try Stroke.parse(tok);
            c.len += 1;
        }
        if (c.len == 0) return error.InvalidChord;
        return c;
    }

    pub fn eql(a: Chord, b: Chord) bool {
        if (a.len != b.len) return false;
        for (0..a.len) |i| {
            if (!a.strokes[i].eql(b.strokes[i])) return false;
        }
        return true;
    }

    pub fn matchesPrefix(self: Chord, prefix: []const Stroke) bool {
        if (prefix.len > self.len) return false;
        for (prefix, 0..) |s, i| {
            if (!self.strokes[i].eql(s)) return false;
        }
        return true;
    }
};

pub const Scope = union(enum) {
    global,
    mount: ids.MountId,
};

pub const Binding = struct {
    command_id: u32,
    chord: Chord,
    scope: Scope = .global,
    priority: i16 = 0,
    allow_repeat: bool = false,
    allow_in_text_input: bool = false,
    enabled: bool = true,
};

pub const KeyInput = struct {
    stroke: Stroke,
    is_repeat: bool = false,
    ime_composing: bool = false,
    in_text_input: bool = false,
    timestamp: core.time.Instant = core.time.Instant.fromNs(0),
};

pub const DispatchResult = union(enum) {
    unhandled,
    pending_chord,
    matched: u32,
};

pub const Conflict = struct {
    existing_command: u32,
    incoming_command: u32,
    chord: Chord,
};

pub const ShortcutMap = struct {
    allocator: std.mem.Allocator,
    bindings: std.ArrayList(Binding) = .empty,
    pending: [max_chord_len]Stroke = @splat(.{ .key = .none }),
    pending_len: u8 = 0,
    pending_since: core.time.Instant = core.time.Instant.fromNs(0),
    chord_timeout: core.time.Duration = core.time.Duration.fromMs(1200),

    pub fn init(allocator: std.mem.Allocator) ShortcutMap {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *ShortcutMap) void {
        self.bindings.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn resetPending(self: *ShortcutMap) void {
        self.pending_len = 0;
    }

    pub fn register(self: *ShortcutMap, binding: Binding) !?Conflict {
        var conflict: ?Conflict = null;
        for (self.bindings.items) |existing| {
            if (!existing.enabled) continue;
            if (sameScope(existing.scope, binding.scope) and existing.chord.eql(binding.chord)) {
                conflict = .{
                    .existing_command = existing.command_id,
                    .incoming_command = binding.command_id,
                    .chord = binding.chord,
                };
                break;
            }
        }
        try self.bindings.append(self.allocator, binding);
        return conflict;
    }

    pub fn removeByCommand(self: *ShortcutMap, command_id: u32) usize {
        var removed: usize = 0;
        var i: usize = 0;
        while (i < self.bindings.items.len) {
            if (self.bindings.items[i].command_id == command_id) {
                _ = self.bindings.orderedRemove(i);
                removed += 1;
            } else {
                i += 1;
            }
        }
        return removed;
    }

    pub fn removeMountScope(self: *ShortcutMap, mount: ids.MountId) usize {
        var removed: usize = 0;
        var i: usize = 0;
        while (i < self.bindings.items.len) {
            const match = switch (self.bindings.items[i].scope) {
                .mount => |m| m.eql(mount),
                .global => false,
            };
            if (match) {
                _ = self.bindings.orderedRemove(i);
                removed += 1;
            } else {
                i += 1;
            }
        }
        return removed;
    }

    fn sameScope(a: Scope, b: Scope) bool {
        return switch (a) {
            .global => b == .global,
            .mount => |ma| switch (b) {
                .mount => |mb| ma.eql(mb),
                .global => false,
            },
        };
    }

    fn scopeRank(scope: Scope, focus_chain: []const ids.MountId) ?i32 {
        return switch (scope) {
            .global => 0,
            .mount => |m| {
                // Earlier entries in `focus_chain` are nearer to focus (higher rank).
                for (focus_chain, 0..) |fm, idx| {
                    if (fm.eql(m)) return @intCast(focus_chain.len - idx);
                }
                return null;
            },
        };
    }

    fn matchSequence(
        self: *const ShortcutMap,
        seq: []const Stroke,
        focus_chain: []const ids.MountId,
        input: KeyInput,
    ) struct { best: ?Binding, has_longer: bool } {
        var best: ?Binding = null;
        var best_score: i64 = std.math.minInt(i64);
        var has_longer = false;

        for (self.bindings.items) |b| {
            if (!b.enabled) continue;
            if (input.is_repeat and !b.allow_repeat) continue;
            if (input.in_text_input and !b.allow_in_text_input and !input.stroke.mods.hasCommandMod() and input.stroke.key != .escape) {
                continue;
            }
            const srank = scopeRank(b.scope, focus_chain) orelse continue;
            if (!b.chord.matchesPrefix(seq)) continue;
            if (b.chord.len > seq.len) {
                has_longer = true;
                continue;
            }
            const score = @as(i64, srank) * 100_000 + @as(i64, b.priority);
            if (best == null or score >= best_score) {
                best = b;
                best_score = score;
            }
        }
        return .{ .best = best, .has_longer = has_longer };
    }

    /// Dispatch a key press against global + focused mount scopes.
    /// `focus_chain` lists active mounts ordered nearest-to-focus first.
    pub fn dispatch(
        self: *ShortcutMap,
        focus_chain: []const ids.MountId,
        input: KeyInput,
    ) DispatchResult {
        if (input.ime_composing) return .unhandled;

        if (self.pending_len > 0) {
            if (input.timestamp.since(self.pending_since).ns > self.chord_timeout.ns) {
                self.pending_len = 0;
            }
        }

        if (self.pending_len > 0 and self.pending_len < max_chord_len) {
            self.pending[self.pending_len] = input.stroke;
            const seq = self.pending[0 .. self.pending_len + 1];
            const res = self.matchSequence(seq, focus_chain, input);
            if (res.best) |b| {
                self.pending_len = 0;
                return .{ .matched = b.command_id };
            }
            if (res.has_longer) {
                self.pending_len += 1;
                self.pending_since = input.timestamp;
                return .pending_chord;
            }
            // Chord aborted; fall through and evaluate stroke as a fresh chord.
            self.pending_len = 0;
        }

        const single = [_]Stroke{input.stroke};
        const res = self.matchSequence(&single, focus_chain, input);
        if (res.has_longer) {
            self.pending[0] = input.stroke;
            self.pending_len = 1;
            self.pending_since = input.timestamp;
            return .pending_chord;
        }
        if (res.best) |b| return .{ .matched = b.command_id };
        return .unhandled;
    }
};

test "shortcut map parses chords, resolves focus scope, handles sequences, and respects IME" {
    var map = ShortcutMap.init(std.testing.allocator);
    defer map.deinit();

    const save = try Chord.parse("Ctrl+S");
    const split = try Chord.parse("Ctrl+K Ctrl+S");
    const dup = try map.register(.{ .command_id = 1, .chord = save });
    try std.testing.expect(dup == null);
    const conflict = try map.register(.{ .command_id = 2, .chord = save, .priority = 5 });
    try std.testing.expect(conflict != null);
    _ = try map.register(.{ .command_id = 10, .chord = split });

    const panel = ids.MountId.init(1, 1);
    const editor = ids.MountId.init(2, 1);
    _ = try map.register(.{ .command_id = 99, .chord = save, .scope = .{ .mount = editor } });

    // IME composing ignores shortcuts completely.
    const ime = map.dispatch(&.{ editor, panel }, .{
        .stroke = try Stroke.parse("Ctrl+S"),
        .ime_composing = true,
    });
    try std.testing.expectEqual(DispatchResult.unhandled, ime);

    // Focused editor scope overrides global priority.
    const scoped = map.dispatch(&.{ editor, panel }, .{ .stroke = try Stroke.parse("Ctrl+S") });
    try std.testing.expectEqual(@as(u32, 99), scoped.matched);

    // Global fallback wins with higher priority when editor is unfocused.
    const global = map.dispatch(&.{panel}, .{ .stroke = try Stroke.parse("Ctrl+S") });
    try std.testing.expectEqual(@as(u32, 2), global.matched);

    // Two-stroke chord waits for second stroke and times out cleanly.
    const s1 = map.dispatch(&.{}, .{
        .stroke = try Stroke.parse("Ctrl+K"),
        .timestamp = core.time.Instant.fromNs(0),
    });
    try std.testing.expectEqual(DispatchResult.pending_chord, s1);
    const s2 = map.dispatch(&.{}, .{
        .stroke = try Stroke.parse("Ctrl+S"),
        .timestamp = core.time.Instant.fromNs(200_000_000),
    });
    try std.testing.expectEqual(@as(u32, 10), s2.matched);

    // Timed-out prefix does not swallow the next chord.
    _ = map.dispatch(&.{}, .{
        .stroke = try Stroke.parse("Ctrl+K"),
        .timestamp = core.time.Instant.fromNs(0),
    });
    const after_timeout = map.dispatch(&.{}, .{
        .stroke = try Stroke.parse("Ctrl+S"),
        .timestamp = core.time.Instant.fromNs(2_000_000_000),
    });
    try std.testing.expectEqual(@as(u32, 2), after_timeout.matched);

    // Printable bindings are blocked while typing unless allowed or modified.
    _ = try map.register(.{ .command_id = 55, .chord = try Chord.parse("j") });
    try std.testing.expectEqual(DispatchResult.unhandled, map.dispatch(&.{}, .{
        .stroke = try Stroke.parse("j"),
        .in_text_input = true,
    }));
    try std.testing.expectEqual(@as(u32, 55), map.dispatch(&.{}, .{
        .stroke = try Stroke.parse("j"),
        .in_text_input = false,
    }).matched);
    try std.testing.expectEqual(@as(usize, 1), map.removeMountScope(editor));
}
