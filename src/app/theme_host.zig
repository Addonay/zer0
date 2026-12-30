//! Keeps the built-in themes (`zer0.dark_theme`, `zer0.light_theme`) in line
//! with what the desktop and the app ask for: high contrast, solid surfaces,
//! density, a text scale apart from icons, and the app's own tokens beside
//! the built-in ones. The themes are rebuilt in place, so views that name
//! them pick the changes up with no change of their own.
const std = @import("std");
const ui = @import("../ui/root.zig");
const os = @import("../os/root.zig");

const style = ui.style_tokens;
const TokenDef = style.TokenDef;
const bt = style.builtin_tokens;

pub const ThemeHost = struct {
    /// The app's own tokens for each built-in theme, kept to rebuild them.
    app_dark: std.ArrayList(TokenDef) = .empty,
    app_light: std.ArrayList(TokenDef) = .empty,
    high_contrast: bool = false,
    /// From the desktop; `app_transparency` wins when set.
    desktop_solid: bool = false,
    app_solid: ?bool = null,
    density: style.Density = .comfortable,
    desktop_text_scale: f32 = 1,
    app_text_scale: ?f32 = null,

    pub fn deinit(self: *ThemeHost, allocator: std.mem.Allocator) void {
        self.app_dark.deinit(allocator);
        self.app_light.deinit(allocator);
        self.* = undefined;
    }

    /// Solid surfaces instead of see-through glass.
    pub fn reduceTransparency(self: *const ThemeHost) bool {
        return self.app_solid orelse (self.desktop_solid or self.high_contrast);
    }

    /// How much larger text is drawn, 0.5 to 3.
    pub fn textScale(self: *const ThemeHost) f32 {
        return std.math.clamp(self.app_text_scale orelse self.desktop_text_scale, 0.5, 3);
    }

    /// The tokens of one built-in theme: its palette, the metrics, then the
    /// app's own, which may also override built-in ones.
    pub fn defs(self: *const ThemeHost, allocator: std.mem.Allocator, dark: bool) !std.ArrayList(TokenDef) {
        var out: std.ArrayList(TokenDef) = .empty;
        errdefer out.deinit(allocator);
        try out.appendSlice(allocator, style.ThemeRegistry.palette(dark, self.high_contrast));
        try out.appendSlice(allocator, &.{
            .{ .id = bt.density, .value = .{ .density = self.density }, .impact = .metrics },
            .{ .id = bt.spacing_unit, .value = .{ .length = (style.Metrics{ .density = self.density }).dense(4) }, .impact = .metrics },
            .{ .id = bt.text_scale, .value = .{ .scalar = self.textScale() }, .impact = .metrics },
        });
        try out.appendSlice(allocator, if (dark) self.app_dark.items else self.app_light.items);
        return out;
    }

    /// Rebuild both built-in themes in `themes`.
    pub fn rebuild(self: *const ThemeHost, allocator: std.mem.Allocator, themes: *style.ThemeRegistry, dark: ui.ids.ThemeId, light: ui.ids.ThemeId) !void {
        inline for (.{ true, false }, .{ dark, light }) |is_dark, id| {
            var list = try self.defs(allocator, is_dark);
            defer list.deinit(allocator);
            try themes.replace(id, null, list.items);
        }
    }

    /// Take in what the desktop asks for. True when anything changed.
    pub fn takeAppearance(self: *ThemeHost, a: os.Appearance) bool {
        const changed = self.high_contrast != a.high_contrast or self.desktop_solid != a.reduce_transparency or self.desktop_text_scale != a.text_scale;
        self.high_contrast = a.high_contrast;
        self.desktop_solid = a.reduce_transparency;
        self.desktop_text_scale = a.text_scale;
        return changed;
    }

    /// Replace the app's own tokens. Checked by the caller's rebuild.
    pub fn setAppTokens(self: *ThemeHost, allocator: std.mem.Allocator, dark: []const TokenDef, light: []const TokenDef) !void {
        var d: std.ArrayList(TokenDef) = .empty;
        errdefer d.deinit(allocator);
        try d.appendSlice(allocator, dark);
        var l: std.ArrayList(TokenDef) = .empty;
        errdefer l.deinit(allocator);
        try l.appendSlice(allocator, light);
        self.app_dark.deinit(allocator);
        self.app_light.deinit(allocator);
        self.app_dark = d;
        self.app_light = l;
    }
};

test "the host builds palettes with contrast, metrics and the app's tokens" {
    const a = std.testing.allocator;
    var reg = style.ThemeRegistry.init(a);
    defer reg.deinit();
    const dark = try reg.publishDark();
    const light = try reg.publishLight();
    var host: ThemeHost = .{};
    defer host.deinit(a);
    try host.setAppTokens(a, &.{TokenDef.color("brand", .fromHex(0x7c3aedff))}, &.{TokenDef.color("brand", .fromHex(0x5b21b6ff))});
    host.density = .compact;
    try std.testing.expect(host.takeAppearance(.{ .high_contrast = true, .text_scale = 2 }));
    try std.testing.expect(!host.takeAppearance(.{ .high_contrast = true, .text_scale = 2 }));
    try host.rebuild(a, &reg, dark, light);
    const d = reg.get(dark).?;
    try std.testing.expect(d.getColor(bt.background).?.eql(.fromHex(0x000000ff)));
    try std.testing.expect(d.getColor(style.tokenId("brand")).?.eql(.fromHex(0x7c3aedff)));
    try std.testing.expect(reg.get(light).?.getColor(style.tokenId("brand")).?.eql(.fromHex(0x5b21b6ff)));
    const m = style.Metrics.of(d);
    try std.testing.expectEqual(style.Density.compact, m.density);
    try std.testing.expectEqual(@as(f32, 2), m.text_scale);
    try std.testing.expect(host.reduceTransparency());
    host.app_solid = false;
    try std.testing.expect(!host.reduceTransparency());
    host.app_text_scale = 9;
    try std.testing.expectEqual(@as(f32, 3), host.textScale());
}
