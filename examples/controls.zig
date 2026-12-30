//! Single-file Controls & Visuals Gallery (`zig build run-controls`).
//!
//! Demonstrates zer0's full retained authoring surface in one standalone app:
//! - Live Dark / Light theme cascade (`v.theme`, `zer0.dark_theme`, `light_theme`) + `Ctrl+T` shortcut.
//! - Flex layout completeness (`flex_grow`, `flex_wrap`, `spacer`, `margin`, `align_self`, `position = .absolute` + `inset`).
//! - Wrapped & ellipsized typography (`wrap = .word`, `max_lines`, `overflow = .ellipsis`, `weight`, `italic`).
//! - Standard interactive controls (`checkbox`, `toggleSwitch`, `radio`, `slider`, `progress`, `tabs`/`tab`, `divider`, `badge`).
//! - Interactive surface card (`v.interactive` with click, right-click `secondary_activate`, and hover enter/leave).
//! - GPU visuals (`v.gradient` linear/radial/mesh with asymmetric `corner_radii`, frosted glass `backdrop_blur` + `glass_tint`, `content_blur`, `v.canvasWith` sparkline).
//! - Horizontal scroll strip (`v.scrollWith(..., .horizontal)`) & variable-height `FenwickHeights` virtual list (`v.virtualListVariable`).
const std = @import("std");
const zer0 = @import("zer0");

const Rgba = zer0.Color;
const Insets = zer0.Insets;
const Rect = zer0.Rect;
const Point = zer0.Point;
const CornerRadii = zer0.CornerRadii;

pub const ControlsApp = struct {
    pub const Action = union(enum) {
        select_tab: u8,
        toggle_theme,
        toggle_auto_save,
        toggle_tri_state,
        select_density: u8,
        volume_changed: f32,
        card_click,
        card_right_click,
        card_hover_enter,
        card_hover_leave,
        pick_vrow: usize,
        jump_deep_row,
        chip_click: u8,
        open_link: []const u8,
    };

    allocator: std.mem.Allocator,
    graph: *zer0.Graph,
    active_tab: zer0.Cell(u8),
    dark_mode: zer0.Cell(bool),
    auto_save: zer0.Cell(bool),
    tri_state: zer0.Cell(u8), // 0 = off, 1 = indeterminate, 2 = checked
    density: zer0.Cell(u8), // 0 = compact, 1 = cozy, 2 = spacious
    volume: zer0.Cell(f32),
    progress_frac: zer0.Memo(f32),
    card_clicks: zer0.Cell(i64),
    card_right_clicks: zer0.Cell(i64),
    card_hovered: zer0.Cell(bool),
    selected_vrow_id: zer0.Cell(u64),
    selected_vrow_idx: zer0.Cell(u64),
    reveal_seq: zer0.Cell(u64),
    vrow_heights: []f32,
    vrow_labels: [][]u8,
    sparkline_samples: [12]f32 = .{ 0.22, 0.48, 0.35, 0.64, 0.58, 0.82, 0.71, 0.90, 0.66, 0.78, 0.88, 0.95 },

    fn computeProgress(reads: *zer0.Reads, vol: zer0.Cell(f32)) anyerror!f32 {
        return std.math.clamp((try reads.get(vol)) / 100.0, 0.0, 1.0);
    }

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, _: void) !ControlsApp {
        const count: usize = 300;
        const heights = try allocator.alloc(f32, count);
        errdefer allocator.free(heights);
        const labels = try allocator.alloc([]u8, count);
        errdefer allocator.free(labels);
        var built: usize = 0;
        errdefer for (labels[0..built]) |s| allocator.free(s);
        for (0..count) |i| {
            const h: f32 = switch (i % 3) {
                0 => 34.0,
                1 => 48.0,
                else => 62.0,
            };
            heights[i] = h;
            labels[i] = try std.fmt.allocPrint(allocator, "Row #{d:0>3}  ·  height {d:.0}px  ·  Fenwick indexed", .{ i + 1, h });
            built += 1;
        }
        const volume = try zer0.Cell(f32).create(graph, 65.0);
        return .{
            .allocator = allocator,
            .graph = graph,
            .active_tab = try zer0.Cell(u8).create(graph, 0),
            .dark_mode = try zer0.Cell(bool).create(graph, true),
            .auto_save = try zer0.Cell(bool).create(graph, true),
            .tri_state = try zer0.Cell(u8).create(graph, 1),
            .density = try zer0.Cell(u8).create(graph, 1),
            .volume = volume,
            .progress_frac = try zer0.Memo(f32).create(graph, volume, computeProgress),
            .card_clicks = try zer0.Cell(i64).create(graph, 0),
            .card_right_clicks = try zer0.Cell(i64).create(graph, 0),
            .card_hovered = try zer0.Cell(bool).create(graph, false),
            .selected_vrow_id = try zer0.Cell(u64).create(graph, 1),
            .selected_vrow_idx = try zer0.Cell(u64).create(graph, 0),
            .reveal_seq = try zer0.Cell(u64).create(graph, 0),
            .vrow_heights = heights,
            .vrow_labels = labels,
        };
    }

    pub fn deinit(self: *ControlsApp) void {
        for (self.vrow_labels) |s| self.allocator.free(s);
        self.allocator.free(self.vrow_labels);
        self.allocator.free(self.vrow_heights);
    }

    fn paintSparkline(raw_ctx: ?*anyopaque, paint: *zer0.PaintList) anyerror!void {
        const self: *const ControlsApp = @ptrCast(@alignCast(raw_ctx.?));
        const w = paint.clip_bounds.size.width;
        const h = paint.clip_bounds.size.height;
        if (w <= 4 or h <= 4) return;
        const pad: f32 = 12.0;
        const inner_w = @max(w - pad * 2.0, 1.0);
        const inner_h = @max(h - pad * 2.0, 1.0);

        // Subtle grid lines.
        try paint.line(Point.init(pad, pad), Point.init(w - pad, pad), Rgba.rgbHex(0x64748b, 0.25), 1.0);
        try paint.line(Point.init(pad, pad + inner_h * 0.5), Point.init(w - pad, pad + inner_h * 0.5), Rgba.rgbHex(0x64748b, 0.25), 1.0);
        try paint.line(Point.init(pad, h - pad), Point.init(w - pad, h - pad), Rgba.rgbHex(0x64748b, 0.35), 1.0);

        const n = self.sparkline_samples.len;
        const bar_gap: f32 = 6.0;
        const bar_w = @max((inner_w - bar_gap * @as(f32, @floatFromInt(n - 1))) / @as(f32, @floatFromInt(n)), 4.0);
        var prev_pt: ?Point = null;
        for (self.sparkline_samples, 0..) |sample, i| {
            const x = pad + @as(f32, @floatFromInt(i)) * (bar_w + bar_gap);
            const bh = @max(sample * inner_h, 3.0);
            const y = h - pad - bh;
            try paint.fillRect(Rect.init(x, y, bar_w, bh), Rgba.rgbHex(0x38bdf8, 0.35), 4.0);
            const pt = Point.init(x + bar_w * 0.5, y);
            if (prev_pt) |pp| {
                try paint.line(pp, pt, Rgba.rgbHex(0x60a5fa, 0.95), 2.5);
            }
            prev_pt = pt;
        }
        try paint.strokeRect(Rect.init(1, 1, w - 2, h - 2), Rgba.rgbHex(0x475569, 0.5), 1.0);
    }

    fn buildVirtualRow(self: *ControlsApp, v: *zer0.View(Action), row_idx: usize) anyerror!void {
        if (row_idx >= self.vrow_labels.len) return;
        const h = self.vrow_heights[row_idx];
        try v.button(zer0.Key.item(@intCast(row_idx + 1)), .{
            .label = self.vrow_labels[row_idx],
            .variant = .quiet,
            .width = .fill,
            .height = .{ .px = h - 4.0 },
            .activate = .{ .pick_vrow = row_idx },
        });
    }

    pub fn view(self: *ControlsApp, v: *zer0.View(Action)) !void {
        const is_dark = try v.read(self.dark_mode);
        const tab_idx = try v.read(self.active_tab);
        const tri = try v.read(self.tri_state);
        const dens = try v.read(self.density);
        const hovered = try v.read(self.card_hovered);

        const theme_id = if (is_dark) zer0.dark_theme else zer0.light_theme;

        var themed = try v.theme(.theme_root, theme_id);
        var root = try themed.column(.shell, .{
            .width = .fill,
            .height = .fill,
            .padding = Insets.all(18),
            .gap = 14,
            .background = .theme(.background),
        });

        // Header bar with title, badges, spacer, and Dark/Light switch.
        {
            var header = try root.row(.header, .{
                .width = .fill,
                .align_items = .center,
                .gap = 10,
            });
            try header.heading(.title, "zer0 Controls & Visuals", .{
                .role = .heading2,
                .weight = 700,
            });
            try header.badge(.ver_badge, "v0.3", .{ .variant = .accent });
            try header.badge(.theme_badge, if (is_dark) "Dark" else "Light", .{
                .variant = if (is_dark) .neutral else .success,
            });
            try header.spacer(.hdr_spacer, .fill);
            try header.toggleSwitch(.theme_switch, .{
                .label = "Dark Mode (Ctrl+T)",
                .checked = .val(is_dark),
                .activate = .toggle_theme,
            });
        }

        // Roving-focus tab bar.
        {
            var tab_bar = try root.tabs(.tab_bar, .{
                .width = .fill,
                .gap = 6,
                .align_items = .center,
            });
            try tab_bar.tab(.tab_controls, .{
                .label = "Controls & Typography",
                .selected = .val(tab_idx == 0),
                .activate = .{ .select_tab = 0 },
            });
            try tab_bar.tab(.tab_visuals, .{
                .label = "Gradients, Glass & Canvas",
                .selected = .val(tab_idx == 1),
                .activate = .{ .select_tab = 1 },
            });
            try tab_bar.tab(.tab_lists, .{
                .label = "Variable Virtual List (300)",
                .selected = .val(tab_idx == 2),
                .activate = .{ .select_tab = 2 },
            });
        }
        try root.divider(.top_div, .{});

        if (tab_idx == 0) {
            var grid = try root.row(.ctrl_grid, .{
                .width = .fill,
                .flex_grow = 1.0,
                .gap = 14,
            });

            // Left card: checkboxes, radios, slider, progress, badges.
            {
                var left = try grid.panel(.left_card, .{
                    .flex_grow = 1.0,
                    .padding = Insets.all(16),
                    .gap = 12,
                    .corner_radius = 12,
                    .border_width = 1,
                    .border_color = .theme(.border),
                    .background = .theme(.surface),
                });
                try left.heading(.sec_inputs, "Interactive Controls", .{ .role = .heading3 });
                try left.checkbox(.cb_autosave, .{
                    .label = "Enable automatic snapshots",
                    .checked = .bind(self.auto_save),
                    .activate = .toggle_auto_save,
                });
                try left.checkbox(.cb_tristate, .{
                    .label = if (tri == 1) "Mixed permissions (indeterminate)" else if (tri == 2) "All permissions granted" else "Permissions off",
                    .checked = .val(tri == 2),
                    .indeterminate = tri == 1,
                    .activate = .toggle_tri_state,
                });
                try left.checkbox(.cb_disabled, .{
                    .label = "Disabled read-only policy",
                    .checked = .val(true),
                    .enabled = .val(false),
                });
                try left.divider(.div_radio, .{});

                var radios = try left.row(.radio_row, .{ .gap = 14, .flex_wrap = .wrap });
                try radios.radio(.rad_compact, .{ .label = "Compact", .selected = .val(dens == 0), .activate = .{ .select_density = 0 } });
                try radios.radio(.rad_cozy, .{ .label = "Cozy", .selected = .val(dens == 1), .activate = .{ .select_density = 1 } });
                try radios.radio(.rad_spacious, .{ .label = "Spacious", .selected = .val(dens == 2), .activate = .{ .select_density = 2 } });

                try left.divider(.div_slider, .{});
                try left.label(.vol_lbl, "Master Output Level (drag or Arrow keys)", .{ .role = .caption, .color = .theme(.muted) });
                try left.slider(.vol_slider, .{
                    .accessible_name = "Master Output Level",
                    .value = .bind(self.volume),
                    .min = 0.0,
                    .max = 100.0,
                    .step = 5.0,
                    .width = .fill,
                    .change = .to(.volume_changed),
                });
                try left.progress(.vol_prog, .{
                    .accessible_name = "Master Output Progress",
                    .value = .bind(self.progress_frac),
                    .width = .fill,
                    .height = .{ .px = 10 },
                });

                var badges = try left.row(.badge_row, .{ .gap = 8, .flex_wrap = .wrap });
                try badges.badge(.b1, "Neutral", .{ .variant = .neutral });
                try badges.badge(.b2, "Accent", .{ .variant = .accent });
                try badges.badge(.b3, "Success", .{ .variant = .success });
                try badges.badge(.b4, "Warning", .{ .variant = .warning });
                try badges.badge(.b5, "Destructive", .{ .variant = .destructive });
            }

            // Right card: typography + interactive hover/right-click surface.
            {
                var right = try grid.panel(.right_card, .{
                    .flex_grow = 1.0,
                    .padding = Insets.all(16),
                    .gap = 12,
                    .corner_radius = 12,
                    .border_width = 1,
                    .border_color = .theme(.border),
                    .background = .theme(.surface),
                });
                try right.heading(.sec_type, "Typography & Wrapping", .{ .role = .heading3 });
                try right.label(.wrapped_para, "Parent-constrained word wrapping flows dynamically through Zafi's measure callback and shapes with Cozmic without oscillating across steady frames.", .{
                    .wrap = .word,
                    .font_size = 14,
                    .color = .theme(.muted),
                });
                try right.label(.ellipsized_line, "Single-line ellipsis truncation keeps long file paths or command summaries tidy inside constrained inspector panels.", .{
                    .wrap = .word,
                    .max_lines = 1,
                    .overflow = .ellipsis,
                    .italic = true,
                    .font_size = 13,
                    .max_width = .{ .px = 300 },
                });
                try right.richText(.rich_para, &.{
                    .{ .text = "Rich text mixes " },
                    .{ .text = "bold", .weight = 700 },
                    .{ .text = ", " },
                    .{ .text = "italic", .italic = true },
                    .{ .text = ", " },
                    .{ .text = "struck", .strike = true },
                    .{ .text = " and " },
                    .{ .text = "larger", .size = 18 },
                    .{ .text = " runs with a " },
                    .{ .text = "link", .underline = true, .color = .{ .r = 0.15, .g = 0.45, .b = 0.95 }, .link = "https://github.com/Addonay/zer0" },
                    .{ .text = ". Drag to select, Ctrl+C to copy." },
                }, .{ .font_size = 14, .selectable = true, .link = .to(.open_link), .features = &.{.{ .tag = "tnum".* }} });
                try right.textArea(.notes, .{
                    .placeholder = "Notes: several lines, soft wrap, Ctrl+Enter to finish",
                    .rows = 4,
                    .width = .fill,
                    .font_size = 14,
                });
                try right.divider(.div_card, .{});

                var surface = try right.interactive(.interactive_card, .{
                    .width = .fill,
                    .padding = Insets.all(14),
                    .gap = 6,
                    .corner_radius = 10,
                    .border_width = 1.5,
                    .border_color = if (hovered) .theme(.focus_ring) else .theme(.border),
                    .background = .theme(.input),
                    .cursor = .pointer,
                }, .{
                    .accessible_name = "Interactive surface card",
                    .activate = .card_click,
                    .secondary_activate = .card_right_click,
                    .hover_enter = .card_hover_enter,
                    .hover_leave = .card_hover_leave,
                });
                try surface.label(.ic_title, if (hovered) "Hovering! Click or Right-Click" else "Click or Right-Click this Card", .{ .weight = 600 });
                var stats_row = try surface.row(.ic_stats, .{ .gap = 16, .align_items = .center });
                try stats_row.label(.l_lbl, "Left clicks:", .{ .role = .caption, .color = .theme(.muted) });
                try stats_row.number(.l_cnt, self.card_clicks, .{ .font_size = 18 });
                try stats_row.label(.r_lbl, "Right clicks:", .{ .role = .caption, .color = .theme(.muted) });
                try stats_row.number(.r_cnt, self.card_right_clicks, .{ .font_size = 18 });
            }
        } else if (tab_idx == 1) {
            var visuals = try root.column(.visuals_col, .{
                .width = .fill,
                .flex_grow = 1.0,
                .gap = 14,
            });

            var top_row = try visuals.row(.grad_row, .{ .width = .fill, .gap = 14 });
            // Asymmetric rounded linear gradient with frosted glass overlay child!
            {
                var grad = try top_row.gradient(.hero_grad, .{
                    .kind = .linear,
                    .start_color = .val(Rgba.fromHex(0x2563ebff)),
                    .end_color = .val(Rgba.fromHex(0xec4899ff)),
                    .axis = .{ 0.0, 0.0, 1.0, 1.0 },
                    .container = .{
                        .flex_grow = 1.0,
                        .height = .{ .px = 140 },
                        .padding = Insets.all(14),
                        .justify_content = .end,
                        .corner_radii = .{ .tl = 22, .tr = 8, .br = 22, .bl = 8 },
                    },
                });
                var glass = try grad.panel(.glass_pill, .{
                    .padding = Insets.symmetric(14, 10),
                    .corner_radius = 12,
                    .backdrop_blur = 10.0,
                    .glass_tint = .val(Rgba.rgbHex(0x0f172a, 0.35)),
                    .border_width = 1.0,
                    .border_color = .val(Rgba.rgbHex(0xffffff, 0.25)),
                });
                try glass.label(.glass_lbl, "Frosted Glass over Rounded Gradient", .{
                    .font_size = 14,
                    .color = .val(Rgba.white),
                });
            }

            // 4-corner mesh gradient.
            {
                var mesh = try top_row.gradient(.mesh_grad, .{
                    .kind = .mesh,
                    .start_color = .val(Rgba.fromHex(0x06b6d4ff)),
                    .end_color = .val(Rgba.fromHex(0x8b5cf6ff)),
                    .extra_a = .val(Rgba.fromHex(0xf97316ff)),
                    .extra_b = .val(Rgba.fromHex(0x10b981ff)),
                    .container = .{
                        .width = .{ .px = 220 },
                        .height = .{ .px = 140 },
                        .padding = Insets.all(14),
                        .justify_content = .end,
                        .corner_radius = 16,
                    },
                });
                try mesh.label(.mesh_lbl, "4-Corner Mesh", .{
                    .font_size = 14,
                    .color = .val(Rgba.white),
                });
            }

            // Custom Canvas sparkline + horizontal scroll chip strip.
            try visuals.canvasWith(.sparkline, .{
                .width = .fill,
                .height = .{ .px = 110 },
                .corner_radius = 10,
                .background = .theme(.surface),
                .accessible_name = "Sparkline telemetry canvas",
                .ctx = self,
                .paint_fn = paintSparkline,
            });

            var hscroll = try visuals.scrollWith(.chip_strip, .{
                .width = .fill,
                .height = .{ .px = 54 },
                .padding = Insets.symmetric(8, 8),
                .gap = 10,
                .corner_radius = 10,
                .background = .theme(.surface),
                .border_width = 1,
                .border_color = .theme(.border),
            }, .horizontal);
            const chip_names = [_][]const u8{
                "Vulkan 1.3",    "Pure-Zig SPIR-V", "Zafi Flexbox",  "Cozmic Text",
                "Fenwick Lists", "Frosted Glass",   "Custom Canvas", "Dark / Light",
                "Roving Focus",  "2D Scrolling",
            };
            for (chip_names, 0..) |name, ci| {
                try hscroll.button(zer0.Key.item(@intCast(ci + 1)), .{
                    .label = name,
                    .variant = .secondary,
                    .height = .{ .px = 34 },
                    .activate = .{ .chip_click = @intCast(ci) },
                });
            }
        } else {
            var list_col = try root.column(.vlist_col, .{
                .width = .fill,
                .flex_grow = 1.0,
                .gap = 10,
            });
            var bar = try list_col.row(.vlist_bar, .{ .width = .fill, .align_items = .center, .gap = 10 });
            try bar.label(.vlist_info, "300 variable-height rows (34px / 48px / 62px) indexed by FenwickHeights.", .{
                .font_size = 13,
                .color = .theme(.muted),
            });
            try bar.spacer(.vlist_sp, .fill);
            try bar.button(.jump_btn, .{
                .label = "Reveal Row #240",
                .variant = .primary,
                .activate = .jump_deep_row,
            });
            try list_col.virtualList(.var_list, .{
                .container = .{
                    .width = .fill,
                    .flex_grow = 1.0,
                    .padding = Insets.all(6),
                    .corner_radius = 10,
                    .background = .theme(.surface),
                    .border_width = 1,
                    .border_color = .theme(.border),
                },
                .rows = .{ .heights = self.vrow_heights },
                .overscan = 3,
                .active_item = .bind(self.selected_vrow_id),
                .active_index = .bind(self.selected_vrow_idx),
                .reveal_seq = .bind(self.reveal_seq),
            }, self, buildVirtualRow);
        }
    }

    pub fn onKeyEvent(self: *ControlsApp, ev: zer0.KeyEvent) !bool {
        if (ev.ctrl and ev.code == .key_t) {
            const cur = try self.dark_mode.get();
            try self.dark_mode.set(!cur);
            return true;
        }
        return false;
    }

    pub fn onAction(self: *ControlsApp, action: Action) !void {
        switch (action) {
            .select_tab => |t| try self.active_tab.set(t),
            .open_link => |url| std.log.info("link: {s}", .{url}),
            .toggle_theme => {
                const cur = try self.dark_mode.get();
                try self.dark_mode.set(!cur);
            },
            .toggle_auto_save => {
                const cur = try self.auto_save.get();
                try self.auto_save.set(!cur);
            },
            .toggle_tri_state => {
                const cur = try self.tri_state.get();
                try self.tri_state.set((cur + 1) % 3);
            },
            .select_density => |d| try self.density.set(d),
            .card_click => {
                const cur = try self.card_clicks.get();
                try self.card_clicks.set(cur + 1);
            },
            .card_right_click => {
                const cur = try self.card_right_clicks.get();
                try self.card_right_clicks.set(cur + 1);
            },
            .card_hover_enter => try self.card_hovered.set(true),
            .card_hover_leave => try self.card_hovered.set(false),
            .pick_vrow => |idx| {
                try self.selected_vrow_id.set(@as(u64, @intCast(idx + 1)));
                try self.selected_vrow_idx.set(@as(u64, @intCast(idx)));
            },
            .jump_deep_row => {
                const target: usize = 239;
                const seq = try self.reveal_seq.get();
                try self.selected_vrow_id.set(@as(u64, target + 1));
                try self.selected_vrow_idx.set(@as(u64, target));
                try self.reveal_seq.set(seq + 1);
            },
            .volume_changed => |volume| try self.volume.set(volume),
            .chip_click => {},
        }
    }
};

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    var trace = false;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) {
            smoke = true;
        } else if (std.mem.eql(u8, arg, "--trace")) {
            trace = true;
        } else {
            return error.UnknownOption;
        }
    }

    try zer0.runWith(ControlsApp, init.gpa, init.io, {}, .{
        .title = "zer0  /  Controls & Visuals",
        .app_id = "zer0-controls",
        .width = 900,
        .height = 600,
        .frame_limit = if (smoke) 3 else null,
        .trace = trace,
    });
}

comptime {
    if (@import("builtin").output_mode == .Lib) {
        zer0.hmr.exportApp(ControlsApp, .{
            .title = "zer0  /  Controls & Visuals (HMR)",
            .width = 900,
            .height = 600,
        });
    }
}
