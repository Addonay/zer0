//! Typed parent-writer authoring API `View(Action)` matching spec/39-authoring.md.
//! A `View` holds an epoch stamp, a parent index, and a pointer to the active
//! `StagedTree` — no mutable ambient stack, no `end()` calls, no heap allocation
//! per description, and epoch guards catching escaped builders immediately.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const source_loc = @import("source_loc.zig");
const props_mod = @import("props.zig");
const semantics_mod = @import("semantics.zig");
const descriptor = @import("descriptor.zig");

/// Explicit tagged input value for UI properties (spec/39-authoring.md).
pub fn Input(comptime T: type) type {
    return union(enum) {
        fixed: T,
        cell: reactive.Read(T),
        track: reactive.binding.TrackId,

        pub fn val(v: T) @This() {
            return .{ .fixed = v };
        }

        pub fn fromCell(c: reactive.Cell(T)) @This() {
            return .{ .cell = c.readOnly() };
        }

        pub fn fromMemo(m: anytype) @This() {
            return .{ .cell = m.readOnly() };
        }
    };
}

pub const ContainerOptions = struct {
    gap: f32 = 0,
    padding: ?core.geometry.Insets = null,
    margin: ?core.geometry.Insets = null,
    align_items: ?props_mod.Align = null,
    align_self: ?props_mod.Align = null,
    justify_content: ?props_mod.Justify = null,
    flex_grow: f32 = 0,
    flex_shrink: ?f32 = null,
    flex_basis: ?props_mod.Length = null,
    flex_wrap: props_mod.FlexWrap = .no_wrap,
    width: ?props_mod.Length = null,
    height: ?props_mod.Length = null,
    min_width: ?props_mod.Length = null,
    max_width: ?props_mod.Length = null,
    min_height: ?props_mod.Length = null,
    max_height: ?props_mod.Length = null,
    aspect_ratio: ?f32 = null,
    position: props_mod.PositionMode = .relative,
    inset: ?props_mod.OptionalInsets = null,
    z_index: i32 = 0,
    corner_radius: f32 = 0,
    corner_radii: ?core.geometry.CornerRadii = null,
    border_width: f32 = 0,
    border_color: ?Input(core.color.Rgba) = null,
    shadow_radius: f32 = 0,
    backdrop_blur: f32 = 0,
    glass_tint: ?core.color.Rgba = null,
    content_blur: f32 = 0,
    background: ?Input(core.color.Rgba) = null,
    opacity: ?Input(f32) = null,
    translate_x: ?Input(f32) = null,
    translate_y: ?Input(f32) = null,
    scale: ?Input(f32) = null,
    rotation: ?Input(f32) = null,
    clip: props_mod.ClipMode = .none,
    clip_radius: f32 = 0,
    visible: bool = true,
    pointer_transparent: bool = false,
    cursor: ?props_mod.CursorShape = null,
    allow_layout_track: bool = false,
};

pub const LabelOptions = struct {
    role: props_mod.TextRole = .body,
    color: ?Input(core.color.Rgba) = null,
    font_size: ?f32 = null,
    heading_level: u8 = 0,
    accessible_name: ?[]const u8 = null,
    wrap: props_mod.TextWrap = .none,
    text_align: props_mod.TextAlign = .left,
    max_lines: ?usize = null,
    overflow: props_mod.TextOverflow = .clip,
    weight: u16 = 400,
    italic: bool = false,
    letter_spacing: f32 = 0,
    max_width: ?f32 = null,
    family: ?[]const u8 = null,
    pointer_transparent: bool = false,
};

pub fn NumberOptions(comptime T: type) type {
    return struct {
        cell: ?reactive.Cell(T) = null,
        read: ?reactive.Read(T) = null,
        fixed: ?T = null,
        role: props_mod.TextRole = .number,
        font_size: ?f32 = null,
        color: ?Input(core.color.Rgba) = null,
    };
}

pub fn ButtonOptions(comptime Action: type) type {
    return struct {
        label: []const u8,
        accessible_name: ?[]const u8 = null,
        variant: props_mod.ButtonVariant = .primary,
        enabled: bool = true,
        enabled_from: ?reactive.Read(bool) = null,
        width: ?props_mod.Length = null,
        height: ?props_mod.Length = null,
        flex_grow: f32 = 0,
        corner_radius: f32 = 8,
        font_size: ?f32 = null,
        busy: bool = false,
        selected: bool = false,
        selected_from: ?reactive.Read(bool) = null,
        draggable: bool = false,
        cursor: ?props_mod.CursorShape = null,
        offset_x: ?Input(f32) = null,
        offset_y: ?Input(f32) = null,
        activate: ?Action = null,
        secondary_activate: ?Action = null,
        hover_enter: ?Action = null,
        hover_leave: ?Action = null,
    };
}

pub fn InteractiveActions(comptime Action: type) type {
    return struct {
        accessible_name: ?[]const u8 = null,
        enabled: bool = true,
        focusable: bool = true,
        selected: bool = false,
        activate: ?Action = null,
        secondary_activate: ?Action = null,
        hover_enter: ?Action = null,
        hover_leave: ?Action = null,
    };
}

pub fn CheckboxOptions(comptime Action: type) type {
    return struct {
        label: []const u8 = "",
        accessible_name: ?[]const u8 = null,
        checked: bool = false,
        checked_from: ?reactive.Read(bool) = null,
        indeterminate: bool = false,
        enabled: bool = true,
        enabled_from: ?reactive.Read(bool) = null,
        font_size: ?f32 = null,
        activate: ?Action = null,
    };
}

pub fn SwitchOptions(comptime Action: type) type {
    return struct {
        label: []const u8 = "",
        accessible_name: ?[]const u8 = null,
        checked: bool = false,
        checked_from: ?reactive.Read(bool) = null,
        enabled: bool = true,
        enabled_from: ?reactive.Read(bool) = null,
        font_size: ?f32 = null,
        activate: ?Action = null,
    };
}

pub fn RadioOptions(comptime Action: type) type {
    return struct {
        label: []const u8 = "",
        accessible_name: ?[]const u8 = null,
        selected: bool = false,
        selected_from: ?reactive.Read(bool) = null,
        enabled: bool = true,
        enabled_from: ?reactive.Read(bool) = null,
        font_size: ?f32 = null,
        activate: ?Action = null,
    };
}

pub fn SliderOptions(comptime Action: type) type {
    return struct {
        accessible_name: ?[]const u8 = null,
        value: f32 = 0.0,
        value_from: ?reactive.Read(f32) = null,
        min: f32 = 0.0,
        max: f32 = 1.0,
        step: f32 = 0.05,
        width: ?props_mod.Length = .{ .px = 180 },
        height: ?props_mod.Length = .{ .px = 28 },
        flex_grow: f32 = 0,
        enabled: bool = true,
        enabled_from: ?reactive.Read(bool) = null,
        /// Typed action fired via `App.onValueChange(action, new_value)`.
        change: ?Action = null,
    };
}

pub const ProgressOptions = struct {
    accessible_name: ?[]const u8 = null,
    value: Input(f32) = .{ .fixed = 0.0 },
    width: ?props_mod.Length = .{ .px = 180 },
    height: ?props_mod.Length = .{ .px = 8 },
    flex_grow: f32 = 0,
    corner_radius: f32 = 4,
    color: ?core.color.Rgba = null,
    track_color: ?core.color.Rgba = null,
};

pub fn TabOptions(comptime Action: type) type {
    return struct {
        label: []const u8,
        accessible_name: ?[]const u8 = null,
        selected: bool = false,
        selected_from: ?reactive.Read(bool) = null,
        enabled: bool = true,
        font_size: ?f32 = null,
        activate: ?Action = null,
    };
}

pub const DividerOptions = struct {
    axis: props_mod.DividerAxis = .horizontal,
    thickness: f32 = 1.0,
    color: ?core.color.Rgba = null,
    margin: ?core.geometry.Insets = null,
};

pub const BadgeOptions = struct {
    variant: props_mod.BadgeVariant = .neutral,
    font_size: f32 = 12.0,
    corner_radius: f32 = 10.0,
};

pub const ImageOptions = struct {
    texture_id: u32,
    width: ?props_mod.Length = null,
    height: ?props_mod.Length = null,
    flex_grow: f32 = 0,
    corner_radius: f32 = 0,
    corner_radii: ?core.geometry.CornerRadii = null,
    fit: props_mod.ImageFit = .fill,
    tint: core.color.Rgba = core.color.Rgba.white,
    source_uv: core.geometry.Rect = core.geometry.Rect.init(0, 0, 1, 1),
    accessible_name: ?[]const u8 = null,
    pointer_transparent: bool = false,
};

pub const GradientOptions = struct {
    kind: props_mod.GradientKind = .linear,
    start_color: core.color.Rgba,
    end_color: core.color.Rgba,
    /// Optional 3rd & 4th corner colors when `kind == .mesh` (clockwise: start=TL, end=TR, extra_a=BR, extra_b=BL).
    extra_a: ?core.color.Rgba = null,
    extra_b: ?core.color.Rgba = null,
    /// Normalized gradient geometry: linear `(x0, y0, x1, y1)`, radial `(cx, cy, radius, 0)`.
    axis: [4]f32 = .{ 0.0, 0.0, 1.0, 0.0 },
    container: ContainerOptions = .{},
};

pub const CanvasOptions = struct {
    width: ?props_mod.Length = null,
    height: ?props_mod.Length = null,
    flex_grow: f32 = 0,
    corner_radius: f32 = 0,
    background: ?core.color.Rgba = null,
    accessible_name: []const u8 = "",
    ctx: ?*anyopaque = null,
    paint_fn: ?descriptor.CanvasPaintFn = null,
    pointer_transparent: bool = false,
};

pub fn ControlOptions(comptime Action: type) type {
    return struct {
        behavior: props_mod.ControlBehavior = .button,
        name: ?[]const u8 = null,
        enabled: bool = true,
        busy: bool = false,
        checked: ?Input(bool) = null,
        selected: bool = false,
        focusable: bool = true,
        activate: ?Action = null,
    };
}

pub const TextFieldOptions = struct {
    pub fn Type(comptime Action: type) type {
        return struct {
            placeholder: []const u8 = "",
            accessible_name: ?[]const u8 = null,
            enabled: bool = true,
            enabled_from: ?reactive.Read(bool) = null,
            read_only: bool = false,
            password: bool = false,
            max_bytes: ?usize = null,
            width: ?props_mod.Length = null,
            height: ?props_mod.Length = null,
            font_size: ?f32 = null,
            initial_text: []const u8 = "",
            /// Optional typed action fired synchronously on text change (`onTextChange(action, text)`).
            change: ?Action = null,
            /// Optional typed action fired on `Enter` when IME is NOT composing.
            submit: ?Action = null,
            /// Optional typed action fired on `Escape` when IME is NOT composing.
            cancel: ?Action = null,
            /// Optional typed actions for `Up`/`Down` list navigation while editing.
            arrow_up: ?Action = null,
            arrow_down: ?Action = null,
        };
    }
};

pub const IconOptions = struct {
    name: ?[]const u8 = null,
    tint: ?Input(core.color.Rgba) = null,
    decorative: bool = true,
};

pub fn DialogOptions(comptime Action: type) type {
    return struct {
        title: []const u8,
        open: bool = true,
        dismiss: ?Action = null,
    };
}

/// Optional callback invoked when a `View` captures an action binding so the
/// caller/reconciler can route typed actions cleanly without retaining stack pointers.
pub const ActionRecorder = struct {
    ctx: ?*anyopaque = null,
    record_fn: ?*const fn (ctx: ?*anyopaque, node_index: u32, event: descriptor.HandlerEvent, bytes: []const u8) anyerror!void = null,
};

pub fn ChildActionAdapter(comptime ChildAction: type, comptime ParentAction: type) type {
    return struct {
        parent: ActionRecorder,
        wrap_fn: *const fn (ChildAction) ParentAction,

        pub fn forward(raw_ctx: ?*anyopaque, node_index: u32, event: descriptor.HandlerEvent, child_bytes: []const u8) anyerror!void {
            const self: *const @This() = @ptrCast(@alignCast(raw_ctx.?));
            const rec_fn = self.parent.record_fn orelse return;
            var child_action: ChildAction = undefined;
            if (@sizeOf(ChildAction) > 0) {
                @memcpy(std.mem.asBytes(&child_action), child_bytes[0..@sizeOf(ChildAction)]);
            }
            const wrapped = self.wrap_fn(child_action);
            const out_bytes = if (@sizeOf(ParentAction) > 0) std.mem.asBytes(&wrapped) else &.{};
            try rec_fn(self.parent.ctx, node_index, event, out_bytes);
        }
    };
}

/// Lightweight parent writer parameterized only on its local `Action` union.
pub fn View(comptime Action: type) type {
    return struct {
        staged: *descriptor.StagedTree,
        graph: *reactive.Graph,
        diagnostic: *errors.Diagnostic,
        parent_index: u32,
        epoch: u64,
        recorder: ActionRecorder = .{},

        const Self = @This();

        pub fn root(
            staged: *descriptor.StagedTree,
            graph: *reactive.Graph,
            diagnostic: *errors.Diagnostic,
            recorder: ActionRecorder,
        ) Self {
            return .{
                .staged = staged,
                .graph = graph,
                .diagnostic = diagnostic,
                .parent_index = 0,
                .epoch = staged.epoch,
                .recorder = recorder,
            };
        }

        fn ensureEpoch(self: *const Self) errors.Error!void {
            if (!self.staged.active or self.staged.epoch != self.epoch) {
                self.diagnostic.recordEscapedBuilder(self.staged.epoch, self.epoch);
                return error.EscapedBuilder;
            }
        }

        fn childWriter(self: *const Self, node_index: u32) Self {
            return .{
                .staged = self.staged,
                .graph = self.graph,
                .diagnostic = self.diagnostic,
                .parent_index = node_index,
                .epoch = self.epoch,
                .recorder = self.recorder,
            };
        }

        /// Structural read subscribing this build epoch to `source`.
        pub fn read(self: *Self, source: anytype) anyerror!@TypeOf(source).ValueType {
            try self.ensureEpoch();
            const S = @TypeOf(source);
            if (@hasDecl(S, "readOnly")) {
                const ro = source.readOnly();
                const value = try ro.peek(self.graph);
                if (self.graph.resolveNodeConst(ro.node)) |rec| {
                    try self.staged.recordRead(ro.node, rec.value_rev);
                }
                return value;
            }
            const value = try source.peek(self.graph);
            if (self.graph.resolveNodeConst(source.node)) |rec| {
                try self.staged.recordRead(source.node, rec.value_rev);
            }
            return value;
        }

        /// Untracked snapshot read (skips subscription intentionally).
        pub fn peek(self: *const Self, source: anytype) anyerror!@TypeOf(source).ValueType {
            try self.ensureEpoch();
            return source.peek(self.graph);
        }

        fn applyContainerOpts(self: *Self, node_idx: u32, opts: ContainerOptions) !void {
            if (opts.gap != 0) try self.staged.addProp(node_idx, .{ .tag = .gap, .value = .{ .f32_val = opts.gap } });
            if (opts.padding) |p| try self.staged.addProp(node_idx, .{ .tag = .padding, .value = .{ .insets = p } });
            if (opts.margin) |m| try self.staged.addProp(node_idx, .{ .tag = .margin, .value = .{ .insets = m } });
            if (opts.align_items) |a| try self.staged.addProp(node_idx, .{ .tag = .align_items, .value = .{ .align_val = a } });
            if (opts.align_self) |a| try self.staged.addProp(node_idx, .{ .tag = .align_self, .value = .{ .align_val = a } });
            if (opts.justify_content) |j| try self.staged.addProp(node_idx, .{ .tag = .justify_content, .value = .{ .justify_val = j } });
            if (opts.flex_grow != 0) try self.staged.addProp(node_idx, .{ .tag = .flex_grow, .value = .{ .f32_val = opts.flex_grow } });
            if (opts.flex_shrink) |fs| try self.staged.addProp(node_idx, .{ .tag = .flex_shrink, .value = .{ .f32_val = fs } });
            if (opts.flex_basis) |fb| try self.staged.addProp(node_idx, .{ .tag = .flex_basis, .value = .{ .length = fb } });
            if (opts.flex_wrap != .no_wrap) try self.staged.addProp(node_idx, .{ .tag = .flex_wrap, .value = .{ .flex_wrap_val = opts.flex_wrap } });
            if (opts.width) |w| try self.staged.addProp(node_idx, .{ .tag = .width, .value = .{ .length = w } });
            if (opts.height) |h| try self.staged.addProp(node_idx, .{ .tag = .height, .value = .{ .length = h } });
            if (opts.min_width) |mw| try self.staged.addProp(node_idx, .{ .tag = .min_width, .value = .{ .length = mw } });
            if (opts.max_width) |mw| try self.staged.addProp(node_idx, .{ .tag = .max_width, .value = .{ .length = mw } });
            if (opts.min_height) |mh| try self.staged.addProp(node_idx, .{ .tag = .min_height, .value = .{ .length = mh } });
            if (opts.max_height) |mh| try self.staged.addProp(node_idx, .{ .tag = .max_height, .value = .{ .length = mh } });
            if (opts.aspect_ratio) |ar| try self.staged.addProp(node_idx, .{ .tag = .aspect_ratio, .value = .{ .f32_val = ar } });
            if (opts.position != .relative) try self.staged.addProp(node_idx, .{ .tag = .position_mode, .value = .{ .position_val = opts.position } });
            if (opts.inset) |ins| try self.staged.addProp(node_idx, .{ .tag = .inset, .value = .{ .f32x4 = ins.toRaw() } });
            if (opts.z_index != 0) try self.staged.addProp(node_idx, .{ .tag = .z_index, .value = .{ .int_val = opts.z_index } });
            if (opts.corner_radius > 0) try self.staged.addProp(node_idx, .{ .tag = .corner_radius, .value = .{ .f32_val = opts.corner_radius } });
            if (opts.corner_radii) |cr| try self.staged.addProp(node_idx, .{ .tag = .corner_radii, .value = .{ .radii = cr } });
            if (opts.border_width > 0) try self.staged.addProp(node_idx, .{ .tag = .border_width, .value = .{ .f32_val = opts.border_width } });
            if (opts.border_color) |bc| switch (bc) {
                .fixed => |c| try self.staged.addProp(node_idx, .{ .tag = .border_color, .value = .{ .color = c } }),
                .cell => |src| {
                    try self.staged.addProp(node_idx, .{ .tag = .border_color, .value = .{ .color = try src.peek(self.graph) } });
                    try self.staged.addBinding(node_idx, .{
                        .node_index = node_idx,
                        .prop = .border_color,
                        .source_node = src.node,
                        .is_memo = src.kind == .memo,
                    });
                },
                .track => {},
            };
            if (opts.shadow_radius > 0) try self.staged.addProp(node_idx, .{ .tag = .shadow_radius, .value = .{ .f32_val = opts.shadow_radius } });
            if (opts.backdrop_blur > 0) try self.staged.addProp(node_idx, .{ .tag = .backdrop_blur, .value = .{ .f32_val = opts.backdrop_blur } });
            if (opts.glass_tint) |gt| try self.staged.addProp(node_idx, .{ .tag = .glass_tint, .value = .{ .color = gt } });
            if (opts.content_blur > 0) try self.staged.addProp(node_idx, .{ .tag = .content_blur, .value = .{ .f32_val = opts.content_blur } });
            if (opts.clip != .none) try self.staged.addProp(node_idx, .{ .tag = .clip_mode, .value = .{ .clip_val = opts.clip } });
            if (opts.clip_radius != 0) try self.staged.addProp(node_idx, .{ .tag = .clip_radius, .value = .{ .f32_val = opts.clip_radius } });
            if (opts.background) |bg| switch (bg) {
                .fixed => |c| try self.staged.addProp(node_idx, .{ .tag = .background_color, .value = .{ .color = c } }),
                .cell => |src| {
                    try self.staged.addProp(node_idx, .{ .tag = .background_color, .value = .{ .color = try src.peek(self.graph) } });
                    try self.staged.addBinding(node_idx, .{
                        .node_index = node_idx,
                        .prop = .background_color,
                        .source_node = src.node,
                        .is_memo = src.kind == .memo,
                    });
                },
                .track => {
                    if (!opts.allow_layout_track and props_mod.PropTag.background_color.affectsLayout()) {
                        self.diagnostic.recordLayoutTrack(@intFromEnum(props_mod.PropTag.background_color));
                        return error.LayoutTrackDisallowed;
                    }
                },
            };
            if (opts.opacity) |op| switch (op) {
                .fixed => |v| try self.staged.addProp(node_idx, .{ .tag = .opacity, .value = .{ .f32_val = v } }),
                .cell => |src| {
                    try self.staged.addProp(node_idx, .{ .tag = .opacity, .value = .{ .f32_val = try src.peek(self.graph) } });
                    try self.staged.addBinding(node_idx, .{
                        .node_index = node_idx,
                        .prop = .opacity,
                        .source_node = src.node,
                        .is_memo = src.kind == .memo,
                    });
                },
                .track => {},
            };
            if (opts.translate_x) |tx| switch (tx) {
                .fixed => |v| try self.staged.addProp(node_idx, .{ .tag = .translate_x, .value = .{ .f32_val = v } }),
                .cell => |src| {
                    try self.staged.addProp(node_idx, .{ .tag = .translate_x, .value = .{ .f32_val = try src.peek(self.graph) } });
                    try self.staged.addBinding(node_idx, .{ .node_index = node_idx, .prop = .translate_x, .source_node = src.node, .is_memo = src.kind == .memo });
                },
                .track => {},
            };
            if (opts.translate_y) |ty| switch (ty) {
                .fixed => |v| try self.staged.addProp(node_idx, .{ .tag = .translate_y, .value = .{ .f32_val = v } }),
                .cell => |src| {
                    try self.staged.addProp(node_idx, .{ .tag = .translate_y, .value = .{ .f32_val = try src.peek(self.graph) } });
                    try self.staged.addBinding(node_idx, .{ .node_index = node_idx, .prop = .translate_y, .source_node = src.node, .is_memo = src.kind == .memo });
                },
                .track => {},
            };
            if (opts.scale) |sc| switch (sc) {
                .fixed => |v| try self.staged.addProp(node_idx, .{ .tag = .scale, .value = .{ .f32_val = v } }),
                .cell => |src| {
                    try self.staged.addProp(node_idx, .{ .tag = .scale, .value = .{ .f32_val = try src.peek(self.graph) } });
                    try self.staged.addBinding(node_idx, .{ .node_index = node_idx, .prop = .scale, .source_node = src.node, .is_memo = src.kind == .memo });
                },
                .track => {},
            };
            if (opts.rotation) |rot| switch (rot) {
                .fixed => |v| try self.staged.addProp(node_idx, .{ .tag = .rotation, .value = .{ .f32_val = v } }),
                .cell => |src| {
                    try self.staged.addProp(node_idx, .{ .tag = .rotation, .value = .{ .f32_val = try src.peek(self.graph) } });
                    try self.staged.addBinding(node_idx, .{ .node_index = node_idx, .prop = .rotation, .source_node = src.node, .is_memo = src.kind == .memo });
                },
                .track => {},
            };
            if (opts.cursor) |cur| try self.staged.addProp(node_idx, .{ .tag = .cursor_shape, .value = .{ .cursor_val = cur } });
            if (opts.pointer_transparent) try self.staged.addProp(node_idx, .{ .tag = .pointer_transparent, .value = .{ .bool_val = true } });
            self.staged.nodes.items[node_idx].visible = opts.visible;
        }

        fn emitContainer(self: *Self, kind: ids.ComponentKindId, key: anytype, opts: ContainerOptions, loc: source_loc.SourceLoc) !Self {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), kind, loc);
            self.staged.nodes.items[idx].role = .group;
            try self.applyContainerOpts(idx, opts);
            return self.childWriter(idx);
        }

        pub fn row(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            return self.emitContainer(.row, key, opts, .none);
        }

        pub fn rowAt(self: *Self, key: anytype, opts: ContainerOptions, loc: std.builtin.SourceLocation) !Self {
            return self.emitContainer(.row, key, opts, source_loc.SourceLoc.fromBuiltin(loc));
        }

        pub fn column(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            return self.emitContainer(.column, key, opts, .none);
        }

        pub fn columnAt(self: *Self, key: anytype, opts: ContainerOptions, loc: std.builtin.SourceLocation) !Self {
            return self.emitContainer(.column, key, opts, source_loc.SourceLoc.fromBuiltin(loc));
        }

        pub fn overlay(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            return self.emitContainer(.overlay, key, opts, .none);
        }

        pub fn panel(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            return self.emitContainer(.panel, key, opts, .none);
        }

        pub fn layer(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            return self.emitContainer(.layer, key, opts, .none);
        }

        pub fn portal(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            const portal_view = try self.emitContainer(.portal, key, opts, .none);
            self.staged.nodes.items[portal_view.parent_index].portal = true;
            return portal_view;
        }

        /// Unclipped frontmost portal overlay with optional typed `dismiss` action
        /// fired on `Escape` or outside click (with release consumption and focus
        /// restoration managed by `UiRuntime`).
        pub fn portalOverlay(self: *Self, key: anytype, opts: ContainerOptions, dismiss: ?Action) !Self {
            const portal_view = try self.emitContainer(.portal, key, opts, .none);
            const idx = portal_view.parent_index;
            self.staged.nodes.items[idx].portal = true;
            self.staged.nodes.items[idx].role = .dialog;
            if (dismiss) |act| try self.recordAction(idx, .dismiss, act);
            return portal_view;
        }

        pub fn theme(self: *Self, key: anytype, theme_id: ids.ThemeId) !Self {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .theme, .none);
            self.staged.nodes.items[idx].theme_id = theme_id;
            self.staged.nodes.items[idx].role = .region;
            try self.staged.addProp(idx, .{ .tag = .theme_id, .value = .{ .theme = theme_id } });
            return self.childWriter(idx);
        }

        pub fn dialog(self: *Self, key: anytype, opts: DialogOptions(Action)) !Self {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .dialog, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = .dialog;
            node.visible = opts.open;
            node.accessible_name_slice = try self.staged.copyString(opts.title);
            if (opts.dismiss) |act| {
                try self.recordAction(idx, .dismiss, act);
            }
            return self.childWriter(idx);
        }

        pub fn label(self: *Self, key: anytype, text: []const u8, opts: LabelOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .label, .none);
            const copied = try self.staged.copyString(text);
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.role = if (opts.heading_level > 0) .heading else .label;
            node.heading_level = opts.heading_level;
            if (opts.accessible_name) |an| node.accessible_name_slice = try self.staged.copyString(an);
            if (opts.family) |fam| node.font_family_slice = try self.staged.copyString(fam);
            try self.staged.addProp(idx, .{ .tag = .text_role, .value = .{ .text_role_val = opts.role } });
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.wrap != .none) try self.staged.addProp(idx, .{ .tag = .text_wrap, .value = .{ .text_wrap_val = opts.wrap } });
            if (opts.text_align != .left) try self.staged.addProp(idx, .{ .tag = .text_align, .value = .{ .text_align_val = opts.text_align } });
            if (opts.max_lines) |ml| try self.staged.addProp(idx, .{ .tag = .max_lines, .value = .{ .u32_val = @intCast(ml) } });
            if (opts.overflow != .clip) try self.staged.addProp(idx, .{ .tag = .text_overflow, .value = .{ .text_overflow_val = opts.overflow } });
            if (opts.weight != 400) try self.staged.addProp(idx, .{ .tag = .font_weight, .value = .{ .u32_val = opts.weight } });
            if (opts.italic) try self.staged.addProp(idx, .{ .tag = .font_italic, .value = .{ .bool_val = true } });
            if (opts.letter_spacing != 0) try self.staged.addProp(idx, .{ .tag = .letter_spacing, .value = .{ .f32_val = opts.letter_spacing } });
            if (opts.max_width) |mw| try self.staged.addProp(idx, .{ .tag = .max_width, .value = .{ .length = .{ .px = mw } } });
            if (opts.pointer_transparent) try self.staged.addProp(idx, .{ .tag = .pointer_transparent, .value = .{ .bool_val = true } });
            if (opts.color) |col| switch (col) {
                .fixed => |c| try self.staged.addProp(idx, .{ .tag = .foreground_color, .value = .{ .color = c } }),
                .cell => |src| {
                    try self.staged.addProp(idx, .{ .tag = .foreground_color, .value = .{ .color = try src.peek(self.graph) } });
                    try self.staged.addBinding(idx, .{
                        .node_index = idx,
                        .prop = .foreground_color,
                        .source_node = src.node,
                        .is_memo = src.kind == .memo,
                    });
                },
                .track => {},
            };
        }

        pub fn heading(self: *Self, key: anytype, text: []const u8, opts: LabelOptions) !void {
            var hopts = opts;
            if (hopts.heading_level == 0) hopts.heading_level = 1;
            try self.label(key, text, hopts);
            self.staged.nodes.items[self.staged.nodes.items.len - 1].kind = .heading;
        }

        /// Reactive numeric binding: updates only the text/number record without
        /// reconstructing sibling buttons (spec/39-authoring.md).
        pub fn number(self: *Self, comptime T: type, key: anytype, opts: NumberOptions(T)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .number, .none);
            self.staged.nodes.items[idx].role = .label;
            try self.staged.addProp(idx, .{ .tag = .text_role, .value = .{ .text_role_val = opts.role } });
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.color) |col| switch (col) {
                .fixed => |c| try self.staged.addProp(idx, .{ .tag = .foreground_color, .value = .{ .color = c } }),
                .cell => |src| try self.staged.addBinding(idx, .{
                    .node_index = idx,
                    .prop = .foreground_color,
                    .source_node = src.node,
                    .is_memo = src.kind == .memo,
                }),
                .track => {},
            };
            if (opts.cell) |c| {
                const v = try c.peek(self.graph);
                try self.staged.addProp(idx, .{ .tag = .number_value, .value = .{ .int_val = @intCast(v) } });
                try self.staged.addBinding(idx, .{
                    .node_index = idx,
                    .prop = .number_value,
                    .source_node = c.nodeId(),
                    .is_memo = false,
                });
            } else if (opts.read) |r| {
                const v = try r.peek(self.graph);
                try self.staged.addProp(idx, .{ .tag = .number_value, .value = .{ .int_val = @intCast(v) } });
                try self.staged.addBinding(idx, .{
                    .node_index = idx,
                    .prop = .number_value,
                    .source_node = r.node,
                    .is_memo = r.kind == .memo,
                });
            } else if (opts.fixed) |v| {
                try self.staged.addProp(idx, .{ .tag = .number_value, .value = .{ .int_val = @intCast(v) } });
            }
        }

        pub fn button(self: *Self, key: anytype, opts: ButtonOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .button, .none);
            const copied = try self.staged.copyString(opts.label);
            const is_enabled = if (opts.enabled_from) |ro| try ro.peek(self.graph) else opts.enabled;
            const is_selected = if (opts.selected_from) |ro| try ro.peek(self.graph) else opts.selected;
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = if (opts.accessible_name) |an| try self.staged.copyString(an) else copied;
            node.role = .button;
            node.actionable = true;
            node.enabled = is_enabled;
            node.busy = opts.busy;
            node.selected = is_selected;
            node.focusable = is_enabled;
            try self.staged.addProp(idx, .{ .tag = .button_variant, .value = .{ .variant_val = opts.variant } });
            if (opts.width) |w| try self.staged.addProp(idx, .{ .tag = .width, .value = .{ .length = w } });
            if (opts.height) |h| try self.staged.addProp(idx, .{ .tag = .height, .value = .{ .length = h } });
            if (opts.flex_grow != 0) try self.staged.addProp(idx, .{ .tag = .flex_grow, .value = .{ .f32_val = opts.flex_grow } });
            if (opts.corner_radius > 0) try self.staged.addProp(idx, .{ .tag = .corner_radius, .value = .{ .f32_val = opts.corner_radius } });
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.cursor) |cur| try self.staged.addProp(idx, .{ .tag = .cursor_shape, .value = .{ .cursor_val = cur } });
            if (opts.enabled_from) |ro| {
                try self.staged.addProp(idx, .{ .tag = .enabled, .value = .{ .bool_val = is_enabled } });
                try self.staged.addBinding(idx, .{
                    .node_index = idx,
                    .prop = .enabled,
                    .source_node = ro.node,
                    .is_memo = ro.kind == .memo,
                });
            }
            if (opts.selected_from) |ro| {
                try self.staged.addProp(idx, .{ .tag = .selected, .value = .{ .bool_val = is_selected } });
                try self.staged.addBinding(idx, .{
                    .node_index = idx,
                    .prop = .selected,
                    .source_node = ro.node,
                    .is_memo = ro.kind == .memo,
                });
            }
            if (opts.draggable) try self.staged.addProp(idx, .{ .tag = .draggable, .value = .{ .bool_val = true } });
            if (opts.offset_x) |ox| switch (ox) {
                .fixed => |val| try self.staged.addProp(idx, .{ .tag = .translate_x, .value = .{ .f32_val = val } }),
                .cell => |src| {
                    try self.staged.addProp(idx, .{ .tag = .translate_x, .value = .{ .f32_val = try src.peek(self.graph) } });
                    try self.staged.addBinding(idx, .{ .node_index = idx, .prop = .translate_x, .source_node = src.node, .is_memo = src.kind == .memo });
                },
                .track => {},
            };
            if (opts.offset_y) |oy| switch (oy) {
                .fixed => |val| try self.staged.addProp(idx, .{ .tag = .translate_y, .value = .{ .f32_val = val } }),
                .cell => |src| {
                    try self.staged.addProp(idx, .{ .tag = .translate_y, .value = .{ .f32_val = try src.peek(self.graph) } });
                    try self.staged.addBinding(idx, .{ .node_index = idx, .prop = .translate_y, .source_node = src.node, .is_memo = src.kind == .memo });
                },
                .track => {},
            };
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
            if (opts.secondary_activate) |act| try self.recordAction(idx, .secondary_activate, act);
            if (opts.hover_enter) |act| try self.recordAction(idx, .pointer_enter, act);
            if (opts.hover_leave) |act| try self.recordAction(idx, .pointer_leave, act);
        }

        /// Interactive container card/surface supporting click, right-click, and hover actions.
        pub fn interactive(self: *Self, key: anytype, opts: ContainerOptions, actions: InteractiveActions(Action)) !Self {
            const child_w = try self.emitContainer(.panel, key, opts, .none);
            const idx = child_w.parent_index;
            var node = &self.staged.nodes.items[idx];
            node.role = .button;
            node.actionable = true;
            node.enabled = actions.enabled;
            node.selected = actions.selected;
            node.focusable = actions.focusable and actions.enabled;
            if (actions.accessible_name) |an| node.accessible_name_slice = try self.staged.copyString(an);
            if (actions.activate) |act| try self.recordAction(idx, .activate, act);
            if (actions.secondary_activate) |act| try self.recordAction(idx, .secondary_activate, act);
            if (actions.hover_enter) |act| try self.recordAction(idx, .pointer_enter, act);
            if (actions.hover_leave) |act| try self.recordAction(idx, .pointer_leave, act);
            return child_w;
        }

        pub fn checkbox(self: *Self, key: anytype, opts: CheckboxOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .checkbox, .none);
            const is_enabled = if (opts.enabled_from) |ro| try ro.peek(self.graph) else opts.enabled;
            const is_checked = if (opts.checked_from) |ro| try ro.peek(self.graph) else opts.checked;
            const copied = if (opts.label.len > 0) try self.staged.copyString(opts.label) else null;
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = if (opts.accessible_name) |an| try self.staged.copyString(an) else copied;
            node.role = .checkbox;
            node.actionable = true;
            node.enabled = is_enabled;
            node.checked = is_checked;
            node.focusable = is_enabled;
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.indeterminate) try self.staged.addProp(idx, .{ .tag = .indeterminate, .value = .{ .bool_val = true } });
            if (opts.checked_from) |ro| {
                try self.staged.addProp(idx, .{ .tag = .checked, .value = .{ .bool_val = is_checked } });
                try self.staged.addBinding(idx, .{ .node_index = idx, .prop = .checked, .source_node = ro.node, .is_memo = ro.kind == .memo });
            }
            if (opts.enabled_from) |ro| {
                try self.staged.addProp(idx, .{ .tag = .enabled, .value = .{ .bool_val = is_enabled } });
                try self.staged.addBinding(idx, .{ .node_index = idx, .prop = .enabled, .source_node = ro.node, .is_memo = ro.kind == .memo });
            }
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
        }

        pub fn toggleSwitch(self: *Self, key: anytype, opts: SwitchOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .toggle_switch, .none);
            const is_enabled = if (opts.enabled_from) |ro| try ro.peek(self.graph) else opts.enabled;
            const is_checked = if (opts.checked_from) |ro| try ro.peek(self.graph) else opts.checked;
            const copied = if (opts.label.len > 0) try self.staged.copyString(opts.label) else null;
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = if (opts.accessible_name) |an| try self.staged.copyString(an) else copied;
            node.role = .toggle_button;
            node.actionable = true;
            node.enabled = is_enabled;
            node.checked = is_checked;
            node.focusable = is_enabled;
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.checked_from) |ro| {
                try self.staged.addProp(idx, .{ .tag = .checked, .value = .{ .bool_val = is_checked } });
                try self.staged.addBinding(idx, .{ .node_index = idx, .prop = .checked, .source_node = ro.node, .is_memo = ro.kind == .memo });
            }
            if (opts.enabled_from) |ro| {
                try self.staged.addProp(idx, .{ .tag = .enabled, .value = .{ .bool_val = is_enabled } });
                try self.staged.addBinding(idx, .{ .node_index = idx, .prop = .enabled, .source_node = ro.node, .is_memo = ro.kind == .memo });
            }
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
        }

        pub fn radio(self: *Self, key: anytype, opts: RadioOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .radio, .none);
            const is_enabled = if (opts.enabled_from) |ro| try ro.peek(self.graph) else opts.enabled;
            const is_selected = if (opts.selected_from) |ro| try ro.peek(self.graph) else opts.selected;
            const copied = if (opts.label.len > 0) try self.staged.copyString(opts.label) else null;
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = if (opts.accessible_name) |an| try self.staged.copyString(an) else copied;
            node.role = .radio;
            node.actionable = true;
            node.enabled = is_enabled;
            node.selected = is_selected;
            node.checked = is_selected;
            node.focusable = is_enabled;
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.selected_from) |ro| {
                try self.staged.addProp(idx, .{ .tag = .selected, .value = .{ .bool_val = is_selected } });
                try self.staged.addBinding(idx, .{ .node_index = idx, .prop = .selected, .source_node = ro.node, .is_memo = ro.kind == .memo });
            }
            if (opts.enabled_from) |ro| {
                try self.staged.addProp(idx, .{ .tag = .enabled, .value = .{ .bool_val = is_enabled } });
                try self.staged.addBinding(idx, .{ .node_index = idx, .prop = .enabled, .source_node = ro.node, .is_memo = ro.kind == .memo });
            }
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
        }

        pub fn slider(self: *Self, key: anytype, opts: SliderOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .slider, .none);
            const is_enabled = if (opts.enabled_from) |ro| try ro.peek(self.graph) else opts.enabled;
            const val = if (opts.value_from) |ro| try ro.peek(self.graph) else opts.value;
            var node = &self.staged.nodes.items[idx];
            node.role = .slider;
            node.actionable = true;
            node.enabled = is_enabled;
            node.focusable = is_enabled;
            if (opts.accessible_name) |an| node.accessible_name_slice = try self.staged.copyString(an);
            if (opts.width) |w| try self.staged.addProp(idx, .{ .tag = .width, .value = .{ .length = w } });
            if (opts.height) |h| try self.staged.addProp(idx, .{ .tag = .height, .value = .{ .length = h } });
            if (opts.flex_grow != 0) try self.staged.addProp(idx, .{ .tag = .flex_grow, .value = .{ .f32_val = opts.flex_grow } });
            try self.staged.addProp(idx, .{ .tag = .slider_value, .value = .{ .f32_val = val } });
            try self.staged.addProp(idx, .{ .tag = .slider_min, .value = .{ .f32_val = opts.min } });
            try self.staged.addProp(idx, .{ .tag = .slider_max, .value = .{ .f32_val = opts.max } });
            try self.staged.addProp(idx, .{ .tag = .slider_step, .value = .{ .f32_val = opts.step } });
            if (opts.value_from) |ro| {
                try self.staged.addBinding(idx, .{ .node_index = idx, .prop = .slider_value, .source_node = ro.node, .is_memo = ro.kind == .memo });
            }
            if (opts.enabled_from) |ro| {
                try self.staged.addProp(idx, .{ .tag = .enabled, .value = .{ .bool_val = is_enabled } });
                try self.staged.addBinding(idx, .{ .node_index = idx, .prop = .enabled, .source_node = ro.node, .is_memo = ro.kind == .memo });
            }
            if (opts.change) |act| try self.recordAction(idx, .value_change, act);
        }

        pub fn progress(self: *Self, key: anytype, opts: ProgressOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .progress, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = .progressbar;
            if (opts.accessible_name) |an| node.accessible_name_slice = try self.staged.copyString(an);
            if (opts.width) |w| try self.staged.addProp(idx, .{ .tag = .width, .value = .{ .length = w } });
            if (opts.height) |h| try self.staged.addProp(idx, .{ .tag = .height, .value = .{ .length = h } });
            if (opts.flex_grow != 0) try self.staged.addProp(idx, .{ .tag = .flex_grow, .value = .{ .f32_val = opts.flex_grow } });
            if (opts.corner_radius > 0) try self.staged.addProp(idx, .{ .tag = .corner_radius, .value = .{ .f32_val = opts.corner_radius } });
            if (opts.color) |c| try self.staged.addProp(idx, .{ .tag = .foreground_color, .value = .{ .color = c } });
            if (opts.track_color) |tc| try self.staged.addProp(idx, .{ .tag = .track_color, .value = .{ .color = tc } });
            switch (opts.value) {
                .fixed => |v| try self.staged.addProp(idx, .{ .tag = .progress_value, .value = .{ .f32_val = v } }),
                .cell => |src| {
                    try self.staged.addProp(idx, .{ .tag = .progress_value, .value = .{ .f32_val = try src.peek(self.graph) } });
                    try self.staged.addBinding(idx, .{ .node_index = idx, .prop = .progress_value, .source_node = src.node, .is_memo = src.kind == .memo });
                },
                .track => {},
            }
        }

        pub fn tabs(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            const child_w = try self.emitContainer(.tabs, key, opts, .none);
            self.staged.nodes.items[child_w.parent_index].role = .tab_list;
            return child_w;
        }

        pub fn tab(self: *Self, key: anytype, opts: TabOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .tab, .none);
            const is_selected = if (opts.selected_from) |ro| try ro.peek(self.graph) else opts.selected;
            const copied = try self.staged.copyString(opts.label);
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = if (opts.accessible_name) |an| try self.staged.copyString(an) else copied;
            node.role = .tab;
            node.actionable = true;
            node.enabled = opts.enabled;
            node.selected = is_selected;
            node.focusable = opts.enabled;
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.selected_from) |ro| {
                try self.staged.addProp(idx, .{ .tag = .selected, .value = .{ .bool_val = is_selected } });
                try self.staged.addBinding(idx, .{ .node_index = idx, .prop = .selected, .source_node = ro.node, .is_memo = ro.kind == .memo });
            }
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
        }

        pub fn divider(self: *Self, key: anytype, opts: DividerOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .divider, .none);
            self.staged.nodes.items[idx].role = .separator;
            try self.staged.addProp(idx, .{ .tag = .divider_axis, .value = .{ .divider_axis_val = opts.axis } });
            const thick = @max(opts.thickness, 1.0);
            if (opts.axis == .horizontal) {
                try self.staged.addProp(idx, .{ .tag = .width, .value = .{ .length = .fill } });
                try self.staged.addProp(idx, .{ .tag = .height, .value = .{ .length = .{ .px = thick } } });
            } else {
                try self.staged.addProp(idx, .{ .tag = .width, .value = .{ .length = .{ .px = thick } } });
                try self.staged.addProp(idx, .{ .tag = .height, .value = .{ .length = .fill } });
            }
            if (opts.color) |c| try self.staged.addProp(idx, .{ .tag = .background_color, .value = .{ .color = c } });
            if (opts.margin) |m| try self.staged.addProp(idx, .{ .tag = .margin, .value = .{ .insets = m } });
        }

        pub fn badge(self: *Self, key: anytype, text: []const u8, opts: BadgeOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .badge, .none);
            const copied = try self.staged.copyString(text);
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = copied;
            node.role = .badge;
            try self.staged.addProp(idx, .{ .tag = .badge_variant, .value = .{ .badge_variant_val = opts.variant } });
            try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = opts.font_size } });
            if (opts.corner_radius > 0) try self.staged.addProp(idx, .{ .tag = .corner_radius, .value = .{ .f32_val = opts.corner_radius } });
        }

        pub fn image(self: *Self, key: anytype, opts: ImageOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .image, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = if (opts.accessible_name != null) .image else .none;
            if (opts.accessible_name) |an| node.accessible_name_slice = try self.staged.copyString(an);
            try self.staged.addProp(idx, .{ .tag = .image_id, .value = .{ .u32_val = opts.texture_id } });
            try self.staged.addProp(idx, .{ .tag = .image_fit, .value = .{ .image_fit_val = opts.fit } });
            try self.staged.addProp(idx, .{ .tag = .source_uv, .value = .{ .rect = opts.source_uv } });
            try self.staged.addProp(idx, .{ .tag = .foreground_color, .value = .{ .color = opts.tint } });
            if (opts.width) |w| try self.staged.addProp(idx, .{ .tag = .width, .value = .{ .length = w } });
            if (opts.height) |h| try self.staged.addProp(idx, .{ .tag = .height, .value = .{ .length = h } });
            if (opts.flex_grow != 0) try self.staged.addProp(idx, .{ .tag = .flex_grow, .value = .{ .f32_val = opts.flex_grow } });
            if (opts.corner_radius > 0) try self.staged.addProp(idx, .{ .tag = .corner_radius, .value = .{ .f32_val = opts.corner_radius } });
            if (opts.corner_radii) |cr| try self.staged.addProp(idx, .{ .tag = .corner_radii, .value = .{ .radii = cr } });
            if (opts.pointer_transparent) try self.staged.addProp(idx, .{ .tag = .pointer_transparent, .value = .{ .bool_val = true } });
        }

        /// Container surface painted with a GPU linear, radial, or 4-corner mesh gradient
        /// honoring native corner radii without consuming clip slots.
        pub fn gradient(self: *Self, key: anytype, opts: GradientOptions) !Self {
            const child_w = try self.emitContainer(.gradient, key, opts.container, .none);
            const idx = child_w.parent_index;
            try self.staged.addProp(idx, .{ .tag = .gradient_kind, .value = .{ .gradient_kind_val = opts.kind } });
            try self.staged.addProp(idx, .{ .tag = .gradient_start_color, .value = .{ .color = opts.start_color } });
            try self.staged.addProp(idx, .{ .tag = .gradient_end_color, .value = .{ .color = opts.end_color } });
            if (opts.extra_a) |c| try self.staged.addProp(idx, .{ .tag = .gradient_extra_a, .value = .{ .color = c } });
            if (opts.extra_b) |c| try self.staged.addProp(idx, .{ .tag = .gradient_extra_b, .value = .{ .color = c } });
            try self.staged.addProp(idx, .{ .tag = .gradient_axis, .value = .{ .f32x4 = opts.axis } });
            return child_w;
        }

        pub fn control(self: *Self, key: anytype, opts: ControlOptions(Action)) !Self {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .control, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = switch (opts.behavior) {
                .toggle => .toggle_button,
                .checkbox => .checkbox,
                .radio => .radio,
                .input => .text_input,
                .combobox => .combobox,
                .option => .option,
                .dialog => .dialog,
                .tab => .tab,
                else => .button,
            };
            node.actionable = true;
            node.enabled = opts.enabled;
            node.busy = opts.busy;
            node.selected = opts.selected;
            node.focusable = opts.focusable and opts.enabled;
            if (opts.name) |n| node.accessible_name_slice = try self.staged.copyString(n);
            if (opts.checked) |chk| switch (chk) {
                .fixed => |v| {
                    node.checked = v;
                    try self.staged.addProp(idx, .{ .tag = .checked, .value = .{ .bool_val = v } });
                },
                .cell => |src| {
                    node.checked = try src.peek(self.graph);
                    try self.staged.addBinding(idx, .{
                        .node_index = idx,
                        .prop = .checked,
                        .source_node = src.node,
                        .is_memo = src.kind == .memo,
                    });
                },
                .track => {},
            };
            try self.staged.addProp(idx, .{ .tag = .control_behavior, .value = .{ .behavior_val = opts.behavior } });
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
            return self.childWriter(idx);
        }

        pub fn icon(self: *Self, key: anytype, icon_id: u32, opts: IconOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .icon, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = if (opts.decorative) .none else .image;
            if (opts.name) |n| node.accessible_name_slice = try self.staged.copyString(n);
            try self.staged.addProp(idx, .{ .tag = .image_id, .value = .{ .u32_val = icon_id } });
            if (opts.tint) |t| switch (t) {
                .fixed => |c| try self.staged.addProp(idx, .{ .tag = .foreground_color, .value = .{ .color = c } }),
                .cell => |src| try self.staged.addBinding(idx, .{
                    .node_index = idx,
                    .prop = .foreground_color,
                    .source_node = src.node,
                    .is_memo = src.kind == .memo,
                }),
                .track => {},
            };
        }

        pub fn focusRing(self: *Self, key: anytype, offset: f32) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .focus_ring, .none);
            self.staged.nodes.items[idx].role = .none;
            try self.staged.addProp(idx, .{ .tag = .border_width, .value = .{ .f32_val = offset } });
        }

        pub fn spacer(self: *Self, key: anytype, size: props_mod.Length) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .spacer, .none);
            switch (size) {
                .fill, .auto => try self.staged.addProp(idx, .{ .tag = .flex_grow, .value = .{ .f32_val = 1.0 } }),
                .px, .dp, .percent => {
                    try self.staged.addProp(idx, .{ .tag = .flex_basis, .value = .{ .length = size } });
                    try self.staged.addProp(idx, .{ .tag = .flex_shrink, .value = .{ .f32_val = 0.0 } });
                    try self.staged.addProp(idx, .{ .tag = .height, .value = .{ .length = size } });
                },
            }
        }

        pub fn input(self: *Self, key: anytype, placeholder: []const u8, enabled: bool) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .input, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = .text_input;
            node.actionable = true;
            node.enabled = enabled;
            node.focusable = enabled;
            if (placeholder.len > 0) {
                node.accessible_name_slice = try self.staged.copyString(placeholder);
            }
        }

        pub fn textField(self: *Self, key: anytype, opts: TextFieldOptions.Type(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .input, .none);
            const is_enabled = if (opts.enabled_from) |ro| try ro.peek(self.graph) else opts.enabled;
            var node = &self.staged.nodes.items[idx];
            node.role = .text_input;
            node.actionable = true;
            node.enabled = is_enabled;
            node.focusable = is_enabled;
            if (opts.placeholder.len > 0) {
                const ph = try self.staged.copyString(opts.placeholder);
                node.accessible_name_slice = if (opts.accessible_name) |an| try self.staged.copyString(an) else ph;
                try self.staged.addProp(idx, .{ .tag = .placeholder, .value = .{ .u32_val = 0 } });
                // Store placeholder text in `label_slice` only as initial value when provided;
                // placeholder itself is read from accessible_name when empty.
                if (opts.initial_text.len > 0) {
                    node.label_slice = try self.staged.copyString(opts.initial_text);
                }
            } else {
                if (opts.accessible_name) |an| node.accessible_name_slice = try self.staged.copyString(an);
                if (opts.initial_text.len > 0) node.label_slice = try self.staged.copyString(opts.initial_text);
            }
            if (opts.width) |w| try self.staged.addProp(idx, .{ .tag = .width, .value = .{ .length = w } });
            if (opts.height) |h| try self.staged.addProp(idx, .{ .tag = .height, .value = .{ .length = h } });
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.read_only) try self.staged.addProp(idx, .{ .tag = .read_only, .value = .{ .bool_val = true } });
            if (opts.password) try self.staged.addProp(idx, .{ .tag = .password, .value = .{ .bool_val = true } });
            if (opts.max_bytes) |mb| try self.staged.addProp(idx, .{ .tag = .max_bytes, .value = .{ .u32_val = @intCast(mb) } });
            if (opts.enabled_from) |ro| {
                try self.staged.addProp(idx, .{ .tag = .enabled, .value = .{ .bool_val = is_enabled } });
                try self.staged.addBinding(idx, .{
                    .node_index = idx,
                    .prop = .enabled,
                    .source_node = ro.node,
                    .is_memo = ro.kind == .memo,
                });
            }
            if (opts.change) |act| try self.recordAction(idx, .text_change, act);
            if (opts.submit) |act| try self.recordAction(idx, .submit, act);
            if (opts.cancel) |act| try self.recordAction(idx, .dismiss, act);
            if (opts.arrow_up) |act| try self.recordAction(idx, .nav_up, act);
            if (opts.arrow_down) |act| try self.recordAction(idx, .nav_down, act);
        }

        /// Scoped reactive subtree boundary: reads performed inside `build_fn`
        /// subscribe ONLY this container mount so mutating a source read here
        /// rebuilds only this subtree without rerunning sibling scopes or root.
        pub fn scope(
            self: *Self,
            key: anytype,
            opts: ContainerOptions,
            comptime Ctx: type,
            ctx: *Ctx,
            comptime build_fn: fn (*Ctx, *Self) anyerror!void,
        ) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .column, .none);
            self.staged.nodes.items[idx].role = .group;
            try self.applyContainerOpts(idx, opts);

            const Trampoline = struct {
                fn call(
                    raw_ctx: ?*anyopaque,
                    st: *descriptor.StagedTree,
                    g: *reactive.Graph,
                    diag_raw: *anyopaque,
                    parent_idx: u32,
                    rec_ctx: ?*anyopaque,
                    rec_fn: ?*const fn (?*anyopaque, u32, descriptor.HandlerEvent, []const u8) anyerror!void,
                ) anyerror!void {
                    const typed_ctx: *Ctx = @ptrCast(@alignCast(raw_ctx.?));
                    const typed_diag: *errors.Diagnostic = @ptrCast(@alignCast(diag_raw));
                    var writer: Self = .{
                        .staged = st,
                        .graph = g,
                        .diagnostic = typed_diag,
                        .parent_index = parent_idx,
                        .epoch = st.epoch,
                        .recorder = .{ .ctx = rec_ctx, .record_fn = rec_fn },
                    };
                    try build_fn(typed_ctx, &writer);
                }
            };

            const sidx = self.staged.scopes.items.len;
            try self.staged.scopes.append(self.staged.allocator, .{
                .node_index = idx,
                .ctx = ctx,
                .build_fn = Trampoline.call,
            });
            const prev_target = self.staged.active_scope_target;
            self.staged.active_scope_target = sidx + 1;
            defer self.staged.active_scope_target = prev_target;

            var child_w = self.childWriter(idx);
            try build_fn(ctx, &child_w);
        }

        pub fn scroll(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            return self.scrollWith(key, opts, .vertical);
        }

        pub fn scrollWith(self: *Self, key: anytype, opts: ContainerOptions, direction: props_mod.ScrollDirection) !Self {
            const child_w = try self.emitContainer(.scroll, key, opts, .none);
            const idx = child_w.parent_index;
            self.staged.nodes.items[idx].role = .scroll_area;
            if (direction != .vertical) {
                try self.staged.addProp(idx, .{ .tag = .scroll_direction, .value = .{ .scroll_dir_val = direction } });
            }
            return child_w;
        }

        pub fn virtualList(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            const child_w = try self.emitContainer(.virtual_list, key, opts, .none);
            self.staged.nodes.items[child_w.parent_index].role = .listbox;
            return child_w;
        }

        /// Options for `virtualListItemsWithOptions`: supports stable active-item
        /// identity and index reveal driven by narrow reactive cells so moving
        /// selection or revealing an unrealized row does NOT rebuild the parent scope.
        pub const VirtualListConfig = struct {
            overscan: usize = 2,
            active_key: ?ids.Key = null,
            active_index: ?usize = null,
            reveal_seq: u64 = 0,
            active_item_id_from: ?reactive.Read(u64) = null,
            active_index_from: ?reactive.Read(u64) = null,
            reveal_seq_from: ?reactive.Read(u64) = null,
            reveal_on_resize: bool = true,
        };

        /// Virtualized scrollable list backed by `fixedVisibleRange` + bounded slot
        /// realization in `VirtualHost`: `build_row_fn` is called ONLY for visible
        /// plus overscan rows, never for offscreen items.
        pub fn virtualListItems(
            self: *Self,
            key: anytype,
            opts: ContainerOptions,
            item_count: usize,
            row_height: f32,
            overscan: usize,
            comptime Ctx: type,
            ctx: *Ctx,
            comptime build_row_fn: fn (*Ctx, *Self, usize) anyerror!void,
        ) !void {
            return self.virtualListItemsWithOptions(key, opts, item_count, row_height, .{ .overscan = overscan }, Ctx, ctx, build_row_fn);
        }

        pub fn virtualListItemsWithOptions(
            self: *Self,
            key: anytype,
            opts: ContainerOptions,
            item_count: usize,
            row_height: f32,
            config: VirtualListConfig,
            comptime Ctx: type,
            ctx: *Ctx,
            comptime build_row_fn: fn (*Ctx, *Self, usize) anyerror!void,
        ) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .virtual_list, .none);
            self.staged.nodes.items[idx].role = .listbox;
            try self.applyContainerOpts(idx, opts);
            try self.staged.addProp(idx, .{ .tag = .clip_mode, .value = .{ .clip_val = .bounds } });

            const Trampoline = struct {
                fn call(
                    raw_ctx: ?*anyopaque,
                    st: *descriptor.StagedTree,
                    g: *reactive.Graph,
                    diag_raw: *anyopaque,
                    parent_idx: u32,
                    row_idx: usize,
                    rec_ctx: ?*anyopaque,
                    rec_fn: ?*const fn (?*anyopaque, u32, descriptor.HandlerEvent, []const u8) anyerror!void,
                ) anyerror!void {
                    const typed_ctx: *Ctx = @ptrCast(@alignCast(raw_ctx.?));
                    const typed_diag: *errors.Diagnostic = @ptrCast(@alignCast(diag_raw));
                    var writer: Self = .{
                        .staged = st,
                        .graph = g,
                        .diagnostic = typed_diag,
                        .parent_index = parent_idx,
                        .epoch = st.epoch,
                        .recorder = .{ .ctx = rec_ctx, .record_fn = rec_fn },
                    };
                    try build_row_fn(typed_ctx, &writer, row_idx);
                }
            };
            try self.staged.virtual_lists.append(self.staged.allocator, .{
                .node_index = idx,
                .item_count = item_count,
                .row_height = @max(row_height, 1.0),
                .overscan = config.overscan,
                .ctx = ctx,
                .build_row_fn = Trampoline.call,
                .active_key = config.active_key,
                .active_index = config.active_index,
                .reveal_seq = config.reveal_seq,
                .active_item_id_source = if (config.active_item_id_from) |r| r.node else null,
                .active_index_source = if (config.active_index_from) |r| r.node else null,
                .reveal_seq_source = if (config.reveal_seq_from) |r| r.node else null,
                .reveal_on_resize = config.reveal_on_resize,
            });
        }

        /// Variable-height virtualized scrollable list backed by `FenwickHeights`
        /// (`O(log N)` prefix sums, visible-range lookup, and active-row reveal).
        pub fn virtualListVariable(
            self: *Self,
            key: anytype,
            opts: ContainerOptions,
            row_heights: []const f32,
            config: VirtualListConfig,
            comptime Ctx: type,
            ctx: *Ctx,
            comptime build_row_fn: fn (*Ctx, *Self, usize) anyerror!void,
        ) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .virtual_list, .none);
            self.staged.nodes.items[idx].role = .listbox;
            try self.applyContainerOpts(idx, opts);
            try self.staged.addProp(idx, .{ .tag = .clip_mode, .value = .{ .clip_val = .bounds } });
            const copied_heights = try self.staged.copyF32Slice(row_heights);

            const Trampoline = struct {
                fn call(
                    raw_ctx: ?*anyopaque,
                    st: *descriptor.StagedTree,
                    g: *reactive.Graph,
                    diag_raw: *anyopaque,
                    parent_idx: u32,
                    row_idx: usize,
                    rec_ctx: ?*anyopaque,
                    rec_fn: ?*const fn (?*anyopaque, u32, descriptor.HandlerEvent, []const u8) anyerror!void,
                ) anyerror!void {
                    const typed_ctx: *Ctx = @ptrCast(@alignCast(raw_ctx.?));
                    const typed_diag: *errors.Diagnostic = @ptrCast(@alignCast(diag_raw));
                    var writer: Self = .{
                        .staged = st,
                        .graph = g,
                        .diagnostic = typed_diag,
                        .parent_index = parent_idx,
                        .epoch = st.epoch,
                        .recorder = .{ .ctx = rec_ctx, .record_fn = rec_fn },
                    };
                    try build_row_fn(typed_ctx, &writer, row_idx);
                }
            };
            try self.staged.virtual_lists.append(self.staged.allocator, .{
                .node_index = idx,
                .item_count = row_heights.len,
                .row_height = if (row_heights.len > 0) @max(row_heights[0], 1.0) else 32.0,
                .row_heights = copied_heights,
                .overscan = config.overscan,
                .ctx = ctx,
                .build_row_fn = Trampoline.call,
                .active_key = config.active_key,
                .active_index = config.active_index,
                .reveal_seq = config.reveal_seq,
                .active_item_id_source = if (config.active_item_id_from) |r| r.node else null,
                .active_index_source = if (config.active_index_from) |r| r.node else null,
                .reveal_seq_source = if (config.reveal_seq_from) |r| r.node else null,
                .reveal_on_resize = config.reveal_on_resize,
            });
        }

        pub fn combobox(self: *Self, key: anytype, name: []const u8) !Self {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .combobox, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = .combobox;
            node.actionable = true;
            node.focusable = true;
            node.accessible_name_slice = try self.staged.copyString(name);
            return self.childWriter(idx);
        }

        pub fn optionRow(self: *Self, key: anytype, text: []const u8, selected: bool, enabled: bool, activate: ?Action) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .option_row, .none);
            const copied = try self.staged.copyString(text);
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = copied;
            node.role = .option;
            node.actionable = true;
            node.selected = selected;
            node.enabled = enabled;
            if (activate) |act| try self.recordAction(idx, .activate, act);
        }

        pub fn canvas(self: *Self, key: anytype, accessible_name: []const u8) !void {
            return self.canvasWith(key, .{ .accessible_name = accessible_name });
        }

        pub fn canvasWith(self: *Self, key: anytype, opts: CanvasOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .canvas, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = .canvas;
            if (opts.accessible_name.len > 0) {
                node.accessible_name_slice = try self.staged.copyString(opts.accessible_name);
            }
            if (opts.width) |w| try self.staged.addProp(idx, .{ .tag = .width, .value = .{ .length = w } });
            if (opts.height) |h| try self.staged.addProp(idx, .{ .tag = .height, .value = .{ .length = h } });
            if (opts.flex_grow != 0) try self.staged.addProp(idx, .{ .tag = .flex_grow, .value = .{ .f32_val = opts.flex_grow } });
            if (opts.corner_radius > 0) try self.staged.addProp(idx, .{ .tag = .corner_radius, .value = .{ .f32_val = opts.corner_radius } });
            if (opts.background) |bg| try self.staged.addProp(idx, .{ .tag = .background_color, .value = .{ .color = bg } });
            if (opts.pointer_transparent) try self.staged.addProp(idx, .{ .tag = .pointer_transparent, .value = .{ .bool_val = true } });
            if (opts.paint_fn) |pfn| {
                try self.staged.canvases.append(self.staged.allocator, .{
                    .node_index = idx,
                    .ctx = opts.ctx,
                    .paint_fn = pfn,
                });
            }
        }

        /// Map a child component writer whose actions wrap into `Action`
        /// (`PickerAction -> ShellAction`, spec/39-authoring.md).
        /// Pass a caller-lived `ActionMapperStorage` slot so the forwarding
        /// thunk never points into an expired stack frame during this build epoch.
        pub fn child(
            self: *Self,
            key: anytype,
            comptime ChildAction: type,
            comptime wrap_fn: fn (ChildAction) Action,
            adapter_slot: *ChildActionAdapter(ChildAction, Action),
        ) !View(ChildAction) {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .stack, .none);
            self.staged.nodes.items[idx].role = .group;
            adapter_slot.* = .{
                .parent = self.recorder,
                .wrap_fn = wrap_fn,
            };
            return .{
                .staged = self.staged,
                .graph = self.graph,
                .diagnostic = self.diagnostic,
                .parent_index = idx,
                .epoch = self.epoch,
                .recorder = .{
                    .ctx = adapter_slot,
                    .record_fn = ChildActionAdapter(ChildAction, Action).forward,
                },
            };
        }

        fn recordAction(self: *Self, node_idx: u32, event: descriptor.HandlerEvent, action: Action) !void {
            if (self.recorder.record_fn) |rec_fn| {
                const bytes = if (@sizeOf(Action) > 0) std.mem.asBytes(&action) else &.{};
                try rec_fn(self.recorder.ctx, node_idx, event, bytes);
            }
        }
    };
}

test "view writer detects escaped builder after epoch ends" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var staged = descriptor.StagedTree.init(std.testing.allocator);
    defer staged.deinit();
    var diag: errors.Diagnostic = .{};

    try staged.begin(1);
    const Action = union(enum) { ping };
    var v = View(Action).root(&staged, &g, &diag, .{});
    try v.button(.ok, .{ .label = "OK", .activate = .ping });
    staged.end();

    try std.testing.expectError(error.EscapedBuilder, v.label(.late, "Oops", .{}));
    try std.testing.expectEqual(errors.DiagnosticKind.escaped_builder, diag.kind);
}
