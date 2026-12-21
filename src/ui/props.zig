//! Typed UI property tags, values, explicit equality (never comparing struct
//! padding bytes), and conservative dirty-mask classification per
//! spec/07-invalidation.md and spec/39-authoring.md.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");

pub const Dirty = core.flags.Dirty;
pub const DirtySet = core.flags.DirtySet;

/// Physical or logical dimension with distinct unit representation.
pub const Length = union(enum) {
    auto,
    px: f32,
    dp: f32,
    percent: f32,
    fill,

    pub fn isFixed(self: Length) bool {
        return self == .px or self == .dp;
    }

    pub fn eql(a: Length, b: Length) bool {
        if (@as(std.meta.Tag(Length), a) != @as(std.meta.Tag(Length), b)) return false;
        return switch (a) {
            .auto, .fill => true,
            .px => |v| v == b.px,
            .dp => |v| v == b.dp,
            .percent => |v| v == b.percent,
        };
    }
};

pub const Align = enum(u8) { start, center, end, stretch, baseline };
pub const Justify = enum(u8) { start, center, end, space_between, space_around, space_evenly };
pub const ClipMode = enum(u8) { none, bounds, rounded };
pub const ButtonVariant = enum(u8) { primary, secondary, quiet, destructive };
pub const ControlBehavior = enum(u8) { none, button, toggle, checkbox, radio, input, combobox, option, dialog, tab };
pub const TextRole = enum(u8) { body, caption, title, heading1, heading2, heading3, mono, number };
pub const ImageFit = enum(u8) { contain, cover, fill, none };

/// Property identifiers owning their invalidation classification.
pub const PropTag = enum(ids.PropId) {
    background_color = 1,
    foreground_color = 2,
    border_color = 3,
    opacity = 4,
    translate_x = 5,
    translate_y = 6,
    scale = 7,
    rotation = 8,
    corner_radius = 9,
    border_width = 10,
    gap = 11,
    padding = 12,
    width = 13,
    height = 14,
    min_width = 15,
    max_width = 16,
    min_height = 17,
    max_height = 18,
    align_items = 19,
    justify_content = 20,
    clip_mode = 21,
    clip_radius = 22,
    blur_radius = 23,
    shadow_radius = 24,
    text = 25,
    accessible_name = 26,
    text_role = 27,
    font_size = 28,
    visible = 29,
    enabled = 30,
    busy = 31,
    checked = 32,
    selected = 33,
    active = 34,
    focusable = 35,
    button_variant = 36,
    control_behavior = 37,
    image_id = 38,
    image_fit = 39,
    number_value = 40,
    z_index = 41,
    theme_id = 42,
    pointer_transparent = 43,
    placeholder = 44,
    token_bg = 45,
    token_fg = 46,
    token_border = 47,
    draggable = 48,
    read_only = 49,
    password = 50,
    max_bytes = 51,

    /// Narrowest conservative dirty set required when this property changes
    /// (spec/07-invalidation.md).
    pub fn dirtyMask(self: PropTag) DirtySet {
        var mask = DirtySet.empty;
        switch (self) {
            .background_color, .foreground_color, .border_color, .button_variant, .image_id, .image_fit, .token_bg, .token_fg, .token_border => {
                mask.insert(.paint);
            },
            .opacity, .translate_x, .translate_y, .scale, .rotation, .z_index => {
                mask.insert(.composite);
                mask.insert(.hit);
                mask.insert(.semantics);
            },
            .clip_mode, .clip_radius, .blur_radius, .shadow_radius => {
                mask.insert(.composite);
                mask.insert(.paint);
            },
            .border_width, .gap, .padding, .width, .height, .min_width, .max_width, .min_height, .max_height, .align_items, .justify_content, .corner_radius => {
                mask.insert(.measure);
                mask.insert(.layout);
                mask.insert(.paint);
                mask.insert(.hit);
                mask.insert(.semantics);
            },
            .text, .placeholder, .number_value => {
                mask.insert(.text);
                mask.insert(.measure);
                mask.insert(.paint);
                mask.insert(.semantics);
            },
            .text_role, .font_size => {
                mask.insert(.text);
                mask.insert(.measure);
                mask.insert(.layout);
                mask.insert(.paint);
                mask.insert(.semantics);
            },
            .visible => {
                mask.insert(.visibility);
                mask.insert(.composite);
                mask.insert(.layout);
                mask.insert(.hit);
                mask.insert(.semantics);
            },
            .accessible_name, .checked, .selected, .active, .busy, .control_behavior => {
                mask.insert(.semantics);
                mask.insert(.paint);
            },
            .enabled, .focusable, .pointer_transparent, .draggable => {
                mask.insert(.hit);
                mask.insert(.semantics);
                mask.insert(.paint);
            },
            .read_only, .password, .max_bytes => {
                mask.insert(.semantics);
                mask.insert(.paint);
            },
            .theme_id => {
                mask.insert(.style);
                mask.insert(.paint);
                mask.insert(.semantics);
            },
        }
        return mask;
    }

    pub fn affectsLayout(self: PropTag) bool {
        const m = self.dirtyMask();
        return m.contains(.measure) or m.contains(.layout);
    }
};

/// Tagged inline property value (compact, allocation-free, explicit equality).
pub const PropValue = union(enum) {
    none,
    bool_val: bool,
    int_val: i64,
    u32_val: u32,
    f32_val: f32,
    color: core.color.Rgba,
    length: Length,
    insets: core.geometry.Insets,
    text: ids.TextId,
    token: ids.StyleTokenId,
    theme: ids.ThemeId,
    align_val: Align,
    justify_val: Justify,
    clip_val: ClipMode,
    variant_val: ButtonVariant,
    behavior_val: ControlBehavior,
    text_role_val: TextRole,
    image_fit_val: ImageFit,

    pub fn eql(a: PropValue, b: PropValue) bool {
        if (@as(std.meta.Tag(PropValue), a) != @as(std.meta.Tag(PropValue), b)) return false;
        return switch (a) {
            .none => true,
            .bool_val => |v| v == b.bool_val,
            .int_val => |v| v == b.int_val,
            .u32_val => |v| v == b.u32_val,
            .f32_val => |v| (if (v == 0) @as(f32, 0) else v) == (if (b.f32_val == 0) @as(f32, 0) else b.f32_val),
            .color => |c| c.eql(b.color),
            .length => |l| l.eql(b.length),
            .insets => |in| in.top == b.insets.top and in.right == b.insets.right and in.bottom == b.insets.bottom and in.left == b.insets.left,
            .text => |t| t.eql(b.text),
            .token => |tk| tk == b.token,
            .theme => |th| th.eql(b.theme),
            .align_val => |v| v == b.align_val,
            .justify_val => |v| v == b.justify_val,
            .clip_val => |v| v == b.clip_val,
            .variant_val => |v| v == b.variant_val,
            .behavior_val => |v| v == b.behavior_val,
            .text_role_val => |v| v == b.text_role_val,
            .image_fit_val => |v| v == b.image_fit_val,
        };
    }
};

pub const PropEntry = struct {
    tag: PropTag,
    value: PropValue,

    pub fn eql(a: PropEntry, b: PropEntry) bool {
        return a.tag == b.tag and a.value.eql(b.value);
    }
};

/// Compute the union dirty mask for differences between two sorted/unsorted prop slices.
pub fn diffPropsDirty(old_props: []const PropEntry, new_props: []const PropEntry) DirtySet {
    var mask = DirtySet.empty;
    for (new_props) |np| {
        var found = false;
        for (old_props) |op| {
            if (op.tag == np.tag) {
                found = true;
                if (!op.value.eql(np.value)) {
                    mask = mask.unionWith(np.tag.dirtyMask());
                }
                break;
            }
        }
        if (!found) mask = mask.unionWith(np.tag.dirtyMask());
    }
    for (old_props) |op| {
        var found = false;
        for (new_props) |np| {
            if (op.tag == np.tag) {
                found = true;
                break;
            }
        }
        if (!found) mask = mask.unionWith(op.tag.dirtyMask());
    }
    return mask;
}

test "property tags classify minimal dirty masks and detect value diffs" {
    const color_mask = PropTag.foreground_color.dirtyMask();
    try std.testing.expect(color_mask.contains(.paint));
    try std.testing.expect(!color_mask.contains(.layout));
    try std.testing.expect(!PropTag.foreground_color.affectsLayout());
    try std.testing.expect(PropTag.gap.affectsLayout());
    try std.testing.expect(PropTag.text.dirtyMask().contains(.text));

    const old = [_]PropEntry{
        .{ .tag = .foreground_color, .value = .{ .color = core.color.Rgba.white } },
        .{ .tag = .gap, .value = .{ .f32_val = 8 } },
    };
    const same = old;
    try std.testing.expectEqual(@as(usize, 0), diffPropsDirty(&old, &same).count());

    const recolored = [_]PropEntry{
        .{ .tag = .foreground_color, .value = .{ .color = core.color.Rgba.black } },
        .{ .tag = .gap, .value = .{ .f32_val = 8 } },
    };
    const diff = diffPropsDirty(&old, &recolored);
    try std.testing.expect(diff.contains(.paint));
    try std.testing.expect(!diff.contains(.layout));
}
