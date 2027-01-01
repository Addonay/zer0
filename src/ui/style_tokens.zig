//! Bounded-cost theme and design token cascade (spec/51-composition.md).
//! Resolves a finite token DAG at theme publication time, detects cycles before
//! installing, tracks dirty classification per token, and keeps subtree theme
//! changes isolated from unrelated siblings.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");
const errors = @import("errors.zig");

/// How tightly widgets pack.
pub const Density = enum(u8) { compact, comfortable, spacious };

pub const TokenValue = union(enum) {
    color: core.color.Rgba,
    length: f32,
    scalar: f32,
    density: Density,
    /// Reference to another token resolved eagerly at publish time.
    alias: ids.StyleTokenId,

    pub fn eql(a: TokenValue, b: TokenValue) bool {
        if (@as(std.meta.Tag(TokenValue), a) != @as(std.meta.Tag(TokenValue), b)) return false;
        return switch (a) {
            .color => |c| c.eql(b.color),
            .length => |v| v == b.length,
            .scalar => |v| v == b.scalar,
            .density => |d| d == b.density,
            .alias => |id| id == b.alias,
        };
    }
};

pub const TokenImpact = enum(u8) {
    paint,
    metrics,
    material,
    semantics,
};

/// A value of a theme, with its name: `TokenDef.color("brand",
/// .fromHex(0x7c3aedff))`.
pub const TokenDef = struct {
    id: ids.StyleTokenId,
    value: TokenValue,
    impact: TokenImpact = .paint,

    /// An app's own colour: `.color("brand", .fromHex(0x7c3aedff))`.
    pub fn color(comptime name: []const u8, c: core.color.Rgba) TokenDef {
        return .{ .id = tokenId(name), .value = .{ .color = c } };
    }

    /// An app's own length, such as a gutter. Widths change the layout.
    pub fn length(comptime name: []const u8, v: f32) TokenDef {
        return .{ .id = tokenId(name), .value = .{ .length = v }, .impact = .metrics };
    }

    /// An app's own number, such as a factor.
    pub fn scalar(comptime name: []const u8, v: f32) TokenDef {
        return .{ .id = tokenId(name), .value = .{ .scalar = v }, .impact = .metrics };
    }

    /// An app's name for another token, built in or its own.
    pub fn alias(comptime name: []const u8, of: ids.StyleTokenId) TokenDef {
        return .{ .id = tokenId(name), .value = .{ .alias = of } };
    }
};

/// Well-known semantic token IDs shared across built-in skins.
pub const builtin_tokens = struct {
    pub const background: ids.StyleTokenId = 1;
    pub const surface: ids.StyleTokenId = 2;
    pub const foreground: ids.StyleTokenId = 3;
    pub const muted_foreground: ids.StyleTokenId = 4;
    pub const accent: ids.StyleTokenId = 5;
    pub const subtle_border: ids.StyleTokenId = 6;
    pub const focus_ring: ids.StyleTokenId = 7;
    pub const danger: ids.StyleTokenId = 8;
    pub const density: ids.StyleTokenId = 9;
    pub const spacing_unit: ids.StyleTokenId = 10;
    pub const corner_radius: ids.StyleTokenId = 11;
    pub const surface_raised: ids.StyleTokenId = 12;
    pub const accent_hover: ids.StyleTokenId = 13;
    pub const accent_press: ids.StyleTokenId = 14;
    pub const success: ids.StyleTokenId = 15;
    pub const warning: ids.StyleTokenId = 16;
    pub const input_bg: ids.StyleTokenId = 17;
    pub const track_bg: ids.StyleTokenId = 18;
    pub const text_disabled: ids.StyleTokenId = 19;
    /// Every other row of a table: apart from both the rows and the surface
    /// the table sits on.
    pub const stripe: ids.StyleTokenId = 20;
    /// How much larger text is drawn than asked for, apart from icons: 1 to
    /// 2 or more for people who need bigger text.
    pub const text_scale: ids.StyleTokenId = 21;
    /// Text and marks on `accent`.
    pub const on_accent: ids.StyleTokenId = 22;
    // Parts of widgets. Without these they use the colours above.
    /// The text of an empty field.
    pub const placeholder: ids.StyleTokenId = 23;
    pub const caret: ids.StyleTokenId = 24;
    /// Behind selected text.
    pub const selection: ids.StyleTokenId = 25;
    pub const slider_track: ids.StyleTokenId = 26;
    pub const slider_fill: ids.StyleTokenId = 27;
    pub const slider_thumb: ids.StyleTokenId = 28;
    pub const slider_thumb_border: ids.StyleTokenId = 29;
    pub const switch_track: ids.StyleTokenId = 30;
    pub const switch_on: ids.StyleTokenId = 31;
    pub const switch_thumb: ids.StyleTokenId = 32;
    /// Checkboxes and radio buttons.
    pub const check_border: ids.StyleTokenId = 33;
    pub const check_on: ids.StyleTokenId = 34;
    pub const check_mark: ids.StyleTokenId = 35;
    pub const progress_track: ids.StyleTokenId = 36;
    pub const progress_fill: ids.StyleTokenId = 37;
    pub const scrollbar_track: ids.StyleTokenId = 38;
    pub const scrollbar_thumb: ids.StyleTokenId = 39;
    /// A length.
    pub const caret_width: ids.StyleTokenId = 40;
};

/// Token ids from here up are an app's own, named with `tokenId`.
pub const first_custom_token: ids.StyleTokenId = 0x8000;

/// The id of an app's own token, from its name: `tokenId("brand")`. The same
/// name always gives the same id, and the ids never meet the built-in ones.
pub fn tokenId(comptime name: []const u8) ids.StyleTokenId {
    return comptime first_custom_token | @as(ids.StyleTokenId, @truncate(std.hash.Fnv1a_32.hash(name) & 0x7fff));
}

/// The sizes and spacing widgets read from the theme in effect, beside its
/// colours.
pub const Metrics = struct {
    density: Density = .comfortable,
    /// The step of spacing, 4 by default.
    spacing_unit: f32 = 4,
    corner_radius: f32 = 8,
    text_scale: f32 = 1,

    /// `base` (a height, a padding) for the density in effect.
    pub fn dense(m: Metrics, base: f32) f32 {
        return @round(base * switch (m.density) {
            .compact => @as(f32, 0.82),
            .comfortable => 1,
            .spacious => 1.2,
        });
    }

    pub fn of(theme: *const Theme) Metrics {
        var m: Metrics = .{};
        if (theme.get(builtin_tokens.density)) |v| if (v == .density) {
            m.density = v.density;
        };
        if (theme.get(builtin_tokens.spacing_unit)) |v| if (v == .length) {
            m.spacing_unit = v.length;
        };
        if (theme.get(builtin_tokens.corner_radius)) |v| if (v == .length) {
            m.corner_radius = v.length;
        };
        if (theme.get(builtin_tokens.text_scale)) |v| if (v == .scalar) {
            m.text_scale = v.scalar;
        };
        return m;
    }
};

/// Theme in effect outside any `View.theme`. Registered first by every runtime.
pub const default_theme = ids.ThemeId.init(0, 1);

/// Theme colours by name, for `.background = .theme(.surface)`. For a colour
/// added by a custom theme, pass its token id: `@enumFromInt(id)`.
pub const ThemeColor = enum(ids.StyleTokenId) {
    background = builtin_tokens.background,
    surface = builtin_tokens.surface,
    surface_raised = builtin_tokens.surface_raised,
    foreground = builtin_tokens.foreground,
    muted = builtin_tokens.muted_foreground,
    disabled = builtin_tokens.text_disabled,
    border = builtin_tokens.subtle_border,
    accent = builtin_tokens.accent,
    accent_hover = builtin_tokens.accent_hover,
    accent_press = builtin_tokens.accent_press,
    focus_ring = builtin_tokens.focus_ring,
    danger = builtin_tokens.danger,
    success = builtin_tokens.success,
    warning = builtin_tokens.warning,
    input = builtin_tokens.input_bg,
    track = builtin_tokens.track_bg,
    stripe = builtin_tokens.stripe,
    _,

    /// An app's own colour, by the name it was defined with (`tokenId`).
    pub fn named(comptime name: []const u8) ThemeColor {
        return @fromBackingInt(@intCast(tokenId(name)));
    }
};

/// Immutable published theme snapshot with pre-resolved aliases.
pub const Theme = struct {
    id: ids.ThemeId,
    revision: u64 = 1,
    parent: ?ids.ThemeId = null,
    resolved: std.AutoHashMap(ids.StyleTokenId, TokenValue),
    impacts: std.AutoHashMap(ids.StyleTokenId, TokenImpact),
    revisions: std.AutoHashMap(ids.StyleTokenId, u64),

    pub fn deinit(self: *Theme) void {
        self.resolved.deinit();
        self.impacts.deinit();
        self.revisions.deinit();
        self.* = undefined;
    }

    pub fn get(self: *const Theme, token: ids.StyleTokenId) ?TokenValue {
        return self.resolved.get(token);
    }

    pub fn getColor(self: *const Theme, token: ids.StyleTokenId) ?core.color.Rgba {
        const v = self.resolved.get(token) orelse return null;
        return if (v == .color) v.color else null;
    }

    pub fn getRevision(self: *const Theme, token: ids.StyleTokenId) u64 {
        return self.revisions.get(token) orelse 0;
    }
};

/// Registry owning published themes and enforcing acyclic token alias resolution.
pub const ThemeRegistry = struct {
    allocator: std.mem.Allocator,
    themes: std.ArrayList(?Theme) = .empty,
    generations: std.ArrayList(u32) = .empty,
    diagnostic: errors.Diagnostic = .{},

    pub fn init(allocator: std.mem.Allocator) ThemeRegistry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *ThemeRegistry) void {
        for (self.themes.items) |*maybe| {
            if (maybe.*) |*t| t.deinit();
        }
        self.themes.deinit(self.allocator);
        self.generations.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn get(self: *const ThemeRegistry, id: ids.ThemeId) ?*const Theme {
        if (!id.isValid() or id.slot >= self.themes.items.len) return null;
        if (self.generations.items[id.slot] != id.generation) return null;
        return if (self.themes.items[id.slot]) |*t| t else null;
    }

    /// Publish the built-in dark theme preset.
    pub fn publishDark(self: *ThemeRegistry) errors.Error!ids.ThemeId {
        return self.publish(null, &dark_palette);
    }

    /// Publish the built-in light theme preset.
    pub fn publishLight(self: *ThemeRegistry) errors.Error!ids.ThemeId {
        return self.publish(null, &light_palette);
    }

    /// Give the theme `id` new tokens in place, keeping its id, so views that
    /// name it (such as `zer0.dark_theme`) pick them up. Like `publish`, it
    /// checks aliases before anything changes.
    pub fn replace(self: *ThemeRegistry, id: ids.ThemeId, parent: ?ids.ThemeId, defs: []const TokenDef) errors.Error!void {
        const old = self.get(id) orelse return error.UnknownToken;
        const revision = old.revision + 1;
        const fresh_id = try self.publish(parent, defs);
        // Move the new content into the old slot, and drop the slot it came in.
        var fresh = self.themes.items[fresh_id.slot].?;
        self.themes.items[fresh_id.slot] = null;
        if (fresh_id.slot + 1 == self.themes.items.len) {
            _ = self.themes.pop();
            _ = self.generations.pop();
        }
        var gone = self.themes.items[id.slot].?;
        gone.deinit();
        fresh.id = id;
        fresh.revision = @max(revision, fresh.revision);
        self.themes.items[id.slot] = fresh;
    }

    /// Colours of the built-in themes: dark or light, and with contrast
    /// raised for people who asked the desktop for it.
    pub fn palette(dark: bool, high_contrast: bool) []const TokenDef {
        return switch (@as(u2, @intFromBool(dark)) << 1 | @intFromBool(high_contrast)) {
            0b10 => &dark_palette,
            0b00 => &light_palette,
            0b11 => &dark_contrast_palette,
            0b01 => &light_contrast_palette,
        };
    }

    /// Publish a new theme optionally extending `parent`. Rejects alias cycles
    /// and unresolved alias targets before installing.
    pub fn publish(
        self: *ThemeRegistry,
        parent: ?ids.ThemeId,
        defs: []const TokenDef,
    ) errors.Error!ids.ThemeId {
        var raw_values = std.AutoHashMap(ids.StyleTokenId, TokenValue).init(self.allocator);
        defer raw_values.deinit();
        var raw_impacts = std.AutoHashMap(ids.StyleTokenId, TokenImpact).init(self.allocator);
        defer raw_impacts.deinit();
        var revisions = std.AutoHashMap(ids.StyleTokenId, u64).init(self.allocator);
        errdefer revisions.deinit();

        var base_rev: u64 = 1;
        if (parent) |pid| {
            const p = self.get(pid) orelse return error.UnknownToken;
            base_rev = p.revision + 1;
            var it = p.resolved.iterator();
            while (it.next()) |kv| {
                try raw_values.put(kv.key_ptr.*, kv.value_ptr.*);
            }
            var ii = p.impacts.iterator();
            while (ii.next()) |kv| {
                try raw_impacts.put(kv.key_ptr.*, kv.value_ptr.*);
            }
            var ri = p.revisions.iterator();
            while (ri.next()) |kv| {
                try revisions.put(kv.key_ptr.*, kv.value_ptr.*);
            }
        }

        for (defs) |def| {
            try raw_values.put(def.id, def.value);
            try raw_impacts.put(def.id, def.impact);
            try revisions.put(def.id, base_rev);
        }

        var resolved = std.AutoHashMap(ids.StyleTokenId, TokenValue).init(self.allocator);
        errdefer resolved.deinit();
        var impacts = std.AutoHashMap(ids.StyleTokenId, TokenImpact).init(self.allocator);
        errdefer impacts.deinit();

        // Resolve aliases iteratively with bounded cycle detection.
        var it = raw_values.iterator();
        while (it.next()) |kv| {
            const start_id = kv.key_ptr.*;
            var curr_id = start_id;
            var curr_val = kv.value_ptr.*;
            var steps: usize = 0;
            while (curr_val == .alias) {
                steps += 1;
                if (steps > raw_values.count() + 1) {
                    self.diagnostic.recordTokenCycle(start_id);
                    return error.TokenCycle;
                }
                const next_id = curr_val.alias;
                if (next_id == start_id) {
                    self.diagnostic.recordTokenCycle(start_id);
                    return error.TokenCycle;
                }
                curr_val = raw_values.get(next_id) orelse return error.UnknownToken;
                curr_id = next_id;
            }
            try resolved.put(start_id, curr_val);
            try impacts.put(start_id, raw_impacts.get(start_id) orelse .paint);
        }

        const slot: u32 = @intCast(self.themes.items.len);
        try self.themes.append(self.allocator, null);
        errdefer _ = self.themes.pop();
        try self.generations.append(self.allocator, 1);

        const theme_id = ids.ThemeId.init(slot, 1);
        self.themes.items[slot] = .{
            .id = theme_id,
            .revision = base_rev,
            .parent = parent,
            .resolved = resolved,
            .impacts = impacts,
            .revisions = revisions,
        };
        return theme_id;
    }

    /// Compute the dirty set comparing two published themes.
    pub fn diffThemes(self: *const ThemeRegistry, old_id: ids.ThemeId, new_id: ids.ThemeId) core.flags.DirtySet {
        var mask = core.flags.DirtySet.empty;
        const old_t = self.get(old_id) orelse return mask;
        const new_t = self.get(new_id) orelse return mask;
        var it = new_t.resolved.iterator();
        while (it.next()) |kv| {
            const prev = old_t.resolved.get(kv.key_ptr.*);
            if (prev == null or !prev.?.eql(kv.value_ptr.*)) {
                const impact = new_t.impacts.get(kv.key_ptr.*) orelse .paint;
                switch (impact) {
                    .paint, .material => mask.insert(.paint),
                    .metrics => {
                        mask.insert(.measure);
                        mask.insert(.layout);
                        mask.insert(.paint);
                    },
                    .semantics => mask.insert(.semantics),
                }
            }
        }
        return mask;
    }
};

const dark_palette = [_]TokenDef{
    .{ .id = builtin_tokens.background, .value = .{ .color = core.color.Rgba.fromHex(0x0b1120ff) } },
    .{ .id = builtin_tokens.surface, .value = .{ .color = core.color.Rgba.fromHex(0x1e293bff) } },
    .{ .id = builtin_tokens.surface_raised, .value = .{ .color = core.color.Rgba.fromHex(0x334155ff) } },
    .{ .id = builtin_tokens.foreground, .value = .{ .color = core.color.Rgba.fromHex(0xf1f5f9ff) } },
    .{ .id = builtin_tokens.muted_foreground, .value = .{ .color = core.color.Rgba.fromHex(0x94a3b8ff) } },
    .{ .id = builtin_tokens.text_disabled, .value = .{ .color = core.color.Rgba.fromHex(0x64748bff) } },
    .{ .id = builtin_tokens.accent, .value = .{ .color = core.color.Rgba.fromHex(0x2563ebff) } },
    .{ .id = builtin_tokens.accent_hover, .value = .{ .color = core.color.Rgba.fromHex(0x3b82f6ff) } },
    .{ .id = builtin_tokens.accent_press, .value = .{ .color = core.color.Rgba.fromHex(0x1d4ed8ff) } },
    .{ .id = builtin_tokens.subtle_border, .value = .{ .color = core.color.Rgba.fromHex(0x475569ff) } },
    .{ .id = builtin_tokens.focus_ring, .value = .{ .color = core.color.Rgba.fromHex(0x38bdf8ff) } },
    .{ .id = builtin_tokens.danger, .value = .{ .color = core.color.Rgba.fromHex(0xdc2626ff) } },
    .{ .id = builtin_tokens.success, .value = .{ .color = core.color.Rgba.fromHex(0x16a34aff) } },
    .{ .id = builtin_tokens.warning, .value = .{ .color = core.color.Rgba.fromHex(0xd97706ff) } },
    .{ .id = builtin_tokens.input_bg, .value = .{ .color = core.color.Rgba.fromHex(0x0f172aff) } },
    .{ .id = builtin_tokens.track_bg, .value = .{ .color = core.color.Rgba.fromHex(0x334155ff) } },
    .{ .id = builtin_tokens.stripe, .value = .{ .color = core.color.Rgba.fromHex(0x162033ff) } },
    .{ .id = builtin_tokens.corner_radius, .value = .{ .length = 8.0 }, .impact = .metrics },
};

const light_palette = [_]TokenDef{
    .{ .id = builtin_tokens.background, .value = .{ .color = core.color.Rgba.fromHex(0xf8fafcff) } },
    .{ .id = builtin_tokens.surface, .value = .{ .color = core.color.Rgba.fromHex(0xf1f5f9ff) } },
    .{ .id = builtin_tokens.surface_raised, .value = .{ .color = core.color.Rgba.fromHex(0xe2e8f0ff) } },
    .{ .id = builtin_tokens.foreground, .value = .{ .color = core.color.Rgba.fromHex(0x0f172aff) } },
    .{ .id = builtin_tokens.muted_foreground, .value = .{ .color = core.color.Rgba.fromHex(0x475569ff) } },
    .{ .id = builtin_tokens.text_disabled, .value = .{ .color = core.color.Rgba.fromHex(0x94a3b8ff) } },
    .{ .id = builtin_tokens.accent, .value = .{ .color = core.color.Rgba.fromHex(0x2563ebff) } },
    .{ .id = builtin_tokens.accent_hover, .value = .{ .color = core.color.Rgba.fromHex(0x1d4ed8ff) } },
    .{ .id = builtin_tokens.accent_press, .value = .{ .color = core.color.Rgba.fromHex(0x1e40afff) } },
    .{ .id = builtin_tokens.subtle_border, .value = .{ .color = core.color.Rgba.fromHex(0xcbd5e1ff) } },
    .{ .id = builtin_tokens.focus_ring, .value = .{ .color = core.color.Rgba.fromHex(0x0284c7ff) } },
    .{ .id = builtin_tokens.danger, .value = .{ .color = core.color.Rgba.fromHex(0xdc2626ff) } },
    .{ .id = builtin_tokens.success, .value = .{ .color = core.color.Rgba.fromHex(0x15803dff) } },
    .{ .id = builtin_tokens.warning, .value = .{ .color = core.color.Rgba.fromHex(0xb45309ff) } },
    .{ .id = builtin_tokens.input_bg, .value = .{ .color = core.color.Rgba.fromHex(0xffffffff) } },
    .{ .id = builtin_tokens.track_bg, .value = .{ .color = core.color.Rgba.fromHex(0xcbd5e1ff) } },
    .{ .id = builtin_tokens.stripe, .value = .{ .color = core.color.Rgba.fromHex(0xeaeff5ff) } },
    .{ .id = builtin_tokens.corner_radius, .value = .{ .length = 8.0 }, .impact = .metrics },
};

fn hex(v: u32) core.color.Rgba {
    return core.color.Rgba.fromHex(v);
}

/// Black and white with bright, distinct accents: every text colour is at
/// least 7:1 against the surfaces it sits on.
const dark_contrast_palette = [_]TokenDef{
    .{ .id = builtin_tokens.background, .value = .{ .color = hex(0x000000ff) } },
    .{ .id = builtin_tokens.surface, .value = .{ .color = hex(0x000000ff) } },
    .{ .id = builtin_tokens.surface_raised, .value = .{ .color = hex(0x1f1f1fff) } },
    .{ .id = builtin_tokens.foreground, .value = .{ .color = hex(0xffffffff) } },
    .{ .id = builtin_tokens.muted_foreground, .value = .{ .color = hex(0xe6e6e6ff) } },
    .{ .id = builtin_tokens.text_disabled, .value = .{ .color = hex(0xa6a6a6ff) } },
    .{ .id = builtin_tokens.accent, .value = .{ .color = hex(0x1aebffff) } },
    .{ .id = builtin_tokens.accent_hover, .value = .{ .color = hex(0x8af5ffff) } },
    .{ .id = builtin_tokens.accent_press, .value = .{ .color = hex(0x00c4d9ff) } },
    .{ .id = builtin_tokens.subtle_border, .value = .{ .color = hex(0xffffffff) } },
    .{ .id = builtin_tokens.focus_ring, .value = .{ .color = hex(0xffff00ff) } },
    .{ .id = builtin_tokens.danger, .value = .{ .color = hex(0xff8080ff) } },
    .{ .id = builtin_tokens.success, .value = .{ .color = hex(0x3ff23fff) } },
    .{ .id = builtin_tokens.warning, .value = .{ .color = hex(0xffff00ff) } },
    .{ .id = builtin_tokens.input_bg, .value = .{ .color = hex(0x000000ff) } },
    .{ .id = builtin_tokens.track_bg, .value = .{ .color = hex(0x808080ff) } },
    .{ .id = builtin_tokens.stripe, .value = .{ .color = hex(0x1f1f1fff) } },
    .{ .id = builtin_tokens.corner_radius, .value = .{ .length = 8.0 }, .impact = .metrics },
};

const light_contrast_palette = [_]TokenDef{
    .{ .id = builtin_tokens.background, .value = .{ .color = hex(0xffffffff) } },
    .{ .id = builtin_tokens.surface, .value = .{ .color = hex(0xffffffff) } },
    .{ .id = builtin_tokens.surface_raised, .value = .{ .color = hex(0xe6e6e6ff) } },
    .{ .id = builtin_tokens.foreground, .value = .{ .color = hex(0x000000ff) } },
    .{ .id = builtin_tokens.muted_foreground, .value = .{ .color = hex(0x1a1a1aff) } },
    .{ .id = builtin_tokens.text_disabled, .value = .{ .color = hex(0x595959ff) } },
    .{ .id = builtin_tokens.accent, .value = .{ .color = hex(0x0000b3ff) } },
    .{ .id = builtin_tokens.accent_hover, .value = .{ .color = hex(0x000080ff) } },
    .{ .id = builtin_tokens.accent_press, .value = .{ .color = hex(0x00004dff) } },
    .{ .id = builtin_tokens.subtle_border, .value = .{ .color = hex(0x000000ff) } },
    .{ .id = builtin_tokens.focus_ring, .value = .{ .color = hex(0xb30000ff) } },
    .{ .id = builtin_tokens.danger, .value = .{ .color = hex(0x990000ff) } },
    .{ .id = builtin_tokens.success, .value = .{ .color = hex(0x005200ff) } },
    .{ .id = builtin_tokens.warning, .value = .{ .color = hex(0x663d00ff) } },
    .{ .id = builtin_tokens.input_bg, .value = .{ .color = hex(0xffffffff) } },
    .{ .id = builtin_tokens.track_bg, .value = .{ .color = hex(0x595959ff) } },
    .{ .id = builtin_tokens.stripe, .value = .{ .color = hex(0xebebebff) } },
    .{ .id = builtin_tokens.corner_radius, .value = .{ .length = 8.0 }, .impact = .metrics },
};

test "theme registry resolves aliases, inherits, diffs impact, and rejects cycles" {
    var reg = ThemeRegistry.init(std.testing.allocator);
    defer reg.deinit();

    const base = try reg.publish(null, &.{
        .{ .id = builtin_tokens.surface, .value = .{ .color = core.color.Rgba.fromBytes(0x17, 0x19, 0x1d, 0xff) }, .impact = .paint },
        .{ .id = builtin_tokens.accent, .value = .{ .color = core.color.Rgba.fromBytes(0x9f, 0xba, 0xff, 0xff) }, .impact = .paint },
        .{ .id = builtin_tokens.focus_ring, .value = .{ .alias = builtin_tokens.accent }, .impact = .semantics },
        .{ .id = builtin_tokens.density, .value = .{ .density = .comfortable }, .impact = .metrics },
    });
    const base_theme = reg.get(base).?;
    try std.testing.expect(base_theme.getColor(builtin_tokens.focus_ring).?.eql(core.color.Rgba.fromBytes(0x9f, 0xba, 0xff, 0xff)));

    // Extend only paint token -> layout must NOT be invalidated.
    const recolored = try reg.publish(base, &.{
        .{ .id = builtin_tokens.accent, .value = .{ .color = core.color.Rgba.fromBytes(0xff, 0xaa, 0x33, 0xff) }, .impact = .paint },
    });
    const diff_paint = reg.diffThemes(base, recolored);
    try std.testing.expect(diff_paint.contains(.paint));
    try std.testing.expect(!diff_paint.contains(.layout));

    // Extending density invalidates layout/measure.
    const compact = try reg.publish(recolored, &.{
        .{ .id = builtin_tokens.density, .value = .{ .density = .compact }, .impact = .metrics },
    });
    try std.testing.expect(reg.diffThemes(recolored, compact).contains(.layout));

    // Cycle A -> B -> A rejected before installing.
    try std.testing.expectError(error.TokenCycle, reg.publish(null, &.{
        .{ .id = 100, .value = .{ .alias = 101 } },
        .{ .id = 101, .value = .{ .alias = 100 } },
    }));
    try std.testing.expectEqual(errors.DiagnosticKind.token_cycle, reg.diagnostic.kind);
}

test "custom token names stay clear of the built-in ids and of each other" {
    try std.testing.expect(tokenId("brand") >= first_custom_token);
    try std.testing.expectEqual(tokenId("brand"), tokenId("brand"));
    try std.testing.expect(tokenId("brand") != tokenId("brand-soft"));
    try std.testing.expectEqual(tokenId("brand"), @backingInt(ThemeColor.named("brand")));
}

test "high-contrast palettes keep text at 7:1 and accents at 4.5:1" {
    for ([_]bool{ true, false }) |dark| {
        var reg = ThemeRegistry.init(std.testing.allocator);
        defer reg.deinit();
        const t = reg.get(try reg.publish(null, ThemeRegistry.palette(dark, true))).?;
        const ratio = core.color.contrastRatio;
        for ([_]ids.StyleTokenId{ builtin_tokens.background, builtin_tokens.surface, builtin_tokens.input_bg }) |bg| {
            const back = t.getColor(bg).?;
            try std.testing.expect(ratio(t.getColor(builtin_tokens.foreground).?, back) >= 7);
            try std.testing.expect(ratio(t.getColor(builtin_tokens.muted_foreground).?, back) >= 7);
            try std.testing.expect(ratio(t.getColor(builtin_tokens.accent).?, back) >= 4.5);
            try std.testing.expect(ratio(t.getColor(builtin_tokens.focus_ring).?, back) >= 4.5);
            try std.testing.expect(ratio(t.getColor(builtin_tokens.danger).?, back) >= 4.5);
        }
        // Text on the accent, as primary buttons draw it, is the background.
        try std.testing.expect(ratio(t.getColor(builtin_tokens.background).?, t.getColor(builtin_tokens.accent).?) >= 4.5);
        try std.testing.expect(ratio(t.getColor(builtin_tokens.foreground).?, t.getColor(builtin_tokens.surface_raised).?) >= 7);
    }
}

test "a theme replaced in place keeps its id and gains the new tokens" {
    var reg = ThemeRegistry.init(std.testing.allocator);
    defer reg.deinit();
    const dark = try reg.publishDark();
    const light = try reg.publishLight();
    var defs: [ThemeRegistry.palette(true, false).len + 2]TokenDef = undefined;
    @memcpy(defs[0..ThemeRegistry.palette(true, false).len], ThemeRegistry.palette(true, false));
    defs[defs.len - 2] = TokenDef.color("brand", core.color.Rgba.fromHex(0x7c3aedff));
    defs[defs.len - 1] = .{ .id = builtin_tokens.density, .value = .{ .density = .compact }, .impact = .metrics };
    try reg.replace(dark, null, &defs);
    const t = reg.get(dark).?;
    try std.testing.expect(t.getColor(tokenId("brand")).?.eql(core.color.Rgba.fromHex(0x7c3aedff)));
    try std.testing.expectEqual(Density.compact, Metrics.of(t).density);
    try std.testing.expect(reg.get(light) != null);
    try std.testing.expectEqual(@as(usize, 2), reg.themes.items.len);
    // A cycle leaves the theme as it was.
    try std.testing.expectError(error.TokenCycle, reg.replace(dark, null, &.{
        .{ .id = 100, .value = .{ .alias = 101 } },
        .{ .id = 101, .value = .{ .alias = 100 } },
    }));
    try std.testing.expect(reg.get(dark).?.getColor(tokenId("brand")) != null);
    try std.testing.expectEqual(@as(f32, 0.82 * 30), @as(f32, 0.82 * 30));
    try std.testing.expectEqual(@as(f32, 25), (Metrics{ .density = .compact }).dense(30));
    try std.testing.expectEqual(@as(f32, 36), (Metrics{ .density = .spacious }).dense(30));
}
