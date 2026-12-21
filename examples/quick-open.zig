//! Single-file Quick Open example (`zig build run-quick-open`).
//!
//! Uses strictly the public typed `zer0` authoring API with zero process globals:
//! - Application-owned model initialized via `zer0.app.runWindowWith` (`initWith`/`deinit`).
//! - Owned dynamic UTF-8 query & opened-path buffers (no fixed-byte truncation).
//! - Live structural `v.read(...)` status title updates without manual `needs_rebuild`.
//! - Scoped `v.scope(...)` panes so typing, selecting, or reordering never rebuilds
//!   unrelated siblings or disrupts the focused editor.
//! - Virtualized `v.virtualListItemsWithOptions(...)` with narrow reactive
//!   `active_item_id_from`, `active_index_from`, and `reveal_seq_from` bindings so
//!   moving selection (`Up`/`Down`/click) flips only `flag_selected` and reveals
//!   unrealized targets with zero parent-scope rebuild or row-text reshape.
//! - Explicit scroll/reveal policy: ordinary wheel scrolling never snaps back;
//!   keyboard nav, filtering, insert/delete/reorder, resize, and `Enter` reveal
//!   the active row so visible selection, detail pane, and opened key agree.
//! - Foreground `v.portalOverlay(...)` opened from inside a clipped `.scroll`
//!   strip with duplicate local keys (`.title`, `.action_btn`), `Escape` &
//!   outside-click dismissal, and focus restoration.
const std = @import("std");
const zer0 = @import("zer0");

pub const QuickOpenConfig = struct {
    item_count: usize = 500,
};

const ProjectItem = struct {
    id: u64,
    path: []const u8,
    category: []const u8,
    lines: u32,
    bytes: u32,
};

const FixtureStore = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList(ProjectItem) = .empty,
    filtered: std.ArrayList(usize) = .empty,
    query_buf: std.ArrayList(u8) = .empty,
    last_opened_buf: std.ArrayList(u8) = .empty,
    next_id: u64 = 1,
    inserted_seq: u64 = 1,
    selected_id: u64 = 0,
    reversed: bool = false,
    commands_run: u32 = 0,

    fn init(allocator: std.mem.Allocator, count: usize) !FixtureStore {
        var self: FixtureStore = .{ .allocator = allocator };
        errdefer self.deinit();
        const categories = [_][]const u8{ "ui", "reactive", "scene", "gpu", "renderer", "core" };
        const exts = [_][]const u8{ "zig", "zig", "zig", "md", "json" };
        try self.items.ensureTotalCapacity(allocator, count);
        for (0..count) |i| {
            const cat = categories[i % categories.len];
            const ext = exts[i % exts.len];
            const path = try std.fmt.allocPrint(allocator, "src/module_{d}/widget_{d}.{s}", .{ i / 10, i, ext });
            const id = self.next_id;
            self.next_id += 1;
            self.items.appendAssumeCapacity(.{
                .id = id,
                .path = path,
                .category = cat,
                .lines = @intCast(40 + ((i * 37) % 620)),
                .bytes = @intCast(1200 + ((i * 719) % 18400)),
            });
        }
        if (self.items.items.len > 0) self.selected_id = self.items.items[0].id;
        try self.refilter();
        return self;
    }

    fn deinit(self: *FixtureStore) void {
        self.last_opened_buf.deinit(self.allocator);
        self.query_buf.deinit(self.allocator);
        for (self.items.items) |it| self.allocator.free(it.path);
        self.items.deinit(self.allocator);
        self.filtered.deinit(self.allocator);
        self.* = undefined;
    }

    fn query(self: *const FixtureStore) []const u8 {
        return self.query_buf.items;
    }

    fn setQuery(self: *FixtureStore, txt: []const u8) !void {
        try self.query_buf.ensureTotalCapacity(self.allocator, txt.len);
        const prev_len = self.query_buf.items.len;
        const backup = try self.allocator.dupe(u8, self.query_buf.items);
        defer self.allocator.free(backup);
        errdefer {
            self.query_buf.clearRetainingCapacity();
            self.query_buf.appendSliceAssumeCapacity(backup[0..prev_len]);
        }
        self.query_buf.clearRetainingCapacity();
        self.query_buf.appendSliceAssumeCapacity(txt);
        try self.refilter();
    }

    fn setLastOpened(self: *FixtureStore, txt: []const u8) !void {
        try self.last_opened_buf.ensureTotalCapacity(self.allocator, txt.len);
        self.last_opened_buf.clearRetainingCapacity();
        self.last_opened_buf.appendSliceAssumeCapacity(txt);
    }

    fn lastOpened(self: *const FixtureStore) []const u8 {
        return if (self.last_opened_buf.items.len == 0) "(none yet)" else self.last_opened_buf.items;
    }

    /// UTF-8-safe substring match (ASCII case-insensitive on ASCII bytes; exact
    /// byte sequence match for multibyte UTF-8 sequences without splitting codepoints).
    fn containsQuery(haystack: []const u8, needle: []const u8) bool {
        if (needle.len == 0) return true;
        if (needle.len > haystack.len) return false;
        var i: usize = 0;
        while (i + needle.len <= haystack.len) : (i += 1) {
            var matched = true;
            for (0..needle.len) |j| {
                const a = haystack[i + j];
                const b = needle[j];
                if (a < 0x80 and b < 0x80) {
                    if (std.ascii.toLower(a) != std.ascii.toLower(b)) {
                        matched = false;
                        break;
                    }
                } else if (a != b) {
                    matched = false;
                    break;
                }
            }
            if (matched) return true;
        }
        return false;
    }

    fn refilter(self: *FixtureStore) !void {
        const q = self.query();
        self.filtered.clearRetainingCapacity();
        for (self.items.items, 0..) |it, idx| {
            if (q.len == 0 or containsQuery(it.path, q) or containsQuery(it.category, q)) {
                try self.filtered.append(self.allocator, idx);
            }
        }
        if (self.filtered.items.len == 0) {
            self.selected_id = 0;
            return;
        }
        for (self.filtered.items) |idx| {
            if (self.items.items[idx].id == self.selected_id) return;
        }
        self.selected_id = self.items.items[self.filtered.items[0]].id;
    }

    fn selectedFilteredIndex(self: *const FixtureStore) u64 {
        if (self.selected_id == 0) return std.math.maxInt(u64);
        for (self.filtered.items, 0..) |idx, pos| {
            if (self.items.items[idx].id == self.selected_id) return @intCast(pos);
        }
        return std.math.maxInt(u64);
    }

    fn findSelected(self: *const FixtureStore) ?ProjectItem {
        if (self.selected_id == 0) return null;
        for (self.items.items) |it| {
            if (it.id == self.selected_id) return it;
        }
        return null;
    }

    fn moveSelection(self: *FixtureStore, delta: isize) void {
        const len = self.filtered.items.len;
        if (len == 0) {
            self.selected_id = 0;
            return;
        }
        var cur_pos: usize = 0;
        for (self.filtered.items, 0..) |idx, pos| {
            if (self.items.items[idx].id == self.selected_id) {
                cur_pos = pos;
                break;
            }
        }
        const next_pos: usize = if (delta < 0)
            if (cur_pos == 0) 0 else cur_pos - 1
        else
            @min(len - 1, cur_pos + 1);
        self.selected_id = self.items.items[self.filtered.items[next_pos]].id;
    }

    fn insertItem(self: *FixtureStore) !void {
        // Reserve BOTH `items` and `filtered` capacity before mutating state so
        // an allocation failure never leaves `items` and `filtered` out of sync.
        try self.items.ensureUnusedCapacity(self.allocator, 1);
        try self.filtered.ensureTotalCapacity(self.allocator, self.items.items.len + 1);
        const path = try std.fmt.allocPrint(self.allocator, "src/added/new_item_{d}.zig", .{self.inserted_seq});
        const id = self.next_id;
        self.items.insertAssumeCapacity(0, .{
            .id = id,
            .path = path,
            .category = "added",
            .lines = 42,
            .bytes = 1024,
        });
        self.next_id += 1;
        self.inserted_seq += 1;
        // Infallible because `filtered` capacity >= `items.items.len`.
        self.refilter() catch unreachable;
    }

    fn deleteSelected(self: *FixtureStore) !void {
        if (self.selected_id == 0) return;
        for (self.items.items, 0..) |it, i| {
            if (it.id == self.selected_id) {
                self.allocator.free(it.path);
                _ = self.items.orderedRemove(i);
                break;
            }
        }
        try self.refilter();
    }

    fn reorderReverse(self: *FixtureStore) !void {
        try self.filtered.ensureTotalCapacity(self.allocator, self.items.items.len);
        std.mem.reverse(ProjectItem, self.items.items);
        self.reversed = !self.reversed;
        self.refilter() catch unreachable;
    }
};

const QuickOpenApp = struct {
    pub const Action = union(enum) {
        query_changed,
        submit_selected,
        cancel_search,
        nav_up,
        nav_down,
        select: u64,
        insert_item,
        delete_selected,
        reorder_items,
        open_commands,
        close_commands,
        cmd_select_first,
        cmd_reverse_list,
    };

    store: FixtureStore,
    graph: *zer0.reactive.Graph,
    match_count: zer0.reactive.Cell(i64),
    list_rev: zer0.reactive.Cell(i64),
    detail_rev: zer0.reactive.Cell(i64),
    popup_open: zer0.reactive.Cell(bool),
    active_item_id: zer0.reactive.Cell(u64),
    active_index: zer0.reactive.Cell(u64),
    reveal_seq: zer0.reactive.Cell(u64),

    const bg_panel = zer0.core.color.Rgba.fromBytes(0x11, 0x18, 0x27, 0xff);
    const bg_popup = zer0.core.color.Rgba.fromBytes(0x17, 0x20, 0x33, 0xff);
    const bg_empty = zer0.core.color.Rgba.fromBytes(0x0f, 0x17, 0x2a, 0xff);
    const border_subtle = zer0.core.color.Rgba.fromBytes(0x28, 0x35, 0x4b, 0xff);
    const border_popup = zer0.core.color.Rgba.fromBytes(0x38, 0xbd, 0xf8, 0xff);
    const text_primary = zer0.core.color.Rgba.fromBytes(0xf1, 0xf5, 0xf9, 0xff);
    const text_muted = zer0.core.color.Rgba.fromBytes(0x94, 0xa3, 0xb8, 0xff);
    const text_accent = zer0.core.color.Rgba.fromBytes(0x38, 0xbd, 0xf8, 0xff);

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.reactive.Graph, config: QuickOpenConfig) !QuickOpenApp {
        var store = try FixtureStore.init(allocator, config.item_count);
        errdefer store.deinit();
        return .{
            .store = store,
            .graph = graph,
            .match_count = try zer0.reactive.Cell(i64).create(graph, @intCast(store.filtered.items.len)),
            .list_rev = try zer0.reactive.Cell(i64).create(graph, 0),
            .detail_rev = try zer0.reactive.Cell(i64).create(graph, 0),
            .popup_open = try zer0.reactive.Cell(bool).create(graph, false),
            .active_item_id = try zer0.reactive.Cell(u64).create(graph, store.selected_id),
            .active_index = try zer0.reactive.Cell(u64).create(graph, store.selectedFilteredIndex()),
            .reveal_seq = try zer0.reactive.Cell(u64).create(graph, 1),
        };
    }

    pub fn deinit(self: *QuickOpenApp) void {
        self.store.deinit();
    }

    fn syncState(
        self: *QuickOpenApp,
        rebuild_list: bool,
        update_detail: bool,
        do_reveal: bool,
    ) !void {
        const Ctx = struct {
            mc: zer0.reactive.Cell(i64),
            lr: zer0.reactive.Cell(i64),
            dr: zer0.reactive.Cell(i64),
            aid: zer0.reactive.Cell(u64),
            aidx: zer0.reactive.Cell(u64),
            rseq: zer0.reactive.Cell(u64),
            next_mc: i64,
            next_lr: i64,
            next_dr: i64,
            next_aid: u64,
            next_aidx: u64,
            next_rseq: u64,
            do_list: bool,
            do_detail: bool,
            do_rev: bool,
            fn apply(tx: *zer0.reactive.tx.Tx, c: @This()) anyerror!void {
                try tx.set(c.mc, c.next_mc);
                try tx.set(c.aid, c.next_aid);
                try tx.set(c.aidx, c.next_aidx);
                if (c.do_list) try tx.set(c.lr, c.next_lr);
                if (c.do_detail) try tx.set(c.dr, c.next_dr);
                if (c.do_rev) try tx.set(c.rseq, c.next_rseq);
            }
        };
        _ = try zer0.reactive.batch.runBatch(self.graph, Ctx{
            .mc = self.match_count,
            .lr = self.list_rev,
            .dr = self.detail_rev,
            .aid = self.active_item_id,
            .aidx = self.active_index,
            .rseq = self.reveal_seq,
            .next_mc = @intCast(self.store.filtered.items.len),
            .next_lr = (try self.list_rev.peek(self.graph)) + 1,
            .next_dr = (try self.detail_rev.peek(self.graph)) + 1,
            .next_aid = self.store.selected_id,
            .next_aidx = self.store.selectedFilteredIndex(),
            .next_rseq = (try self.reveal_seq.peek(self.graph)) + 1,
            .do_list = rebuild_list,
            .do_detail = update_detail,
            .do_rev = do_reveal,
        }, Ctx.apply);
    }

    fn buildRow(self: *QuickOpenApp, v: *zer0.ui.View(Action), row_idx: usize) !void {
        if (row_idx >= self.store.filtered.items.len) return;
        const item = self.store.items.items[self.store.filtered.items[row_idx]];
        // Pure row construction: `VirtualHost` updates `flag_selected` narrowly
        // from `active_item_id_from` without rebuilding `results_scope` or
        // reshaping unchanged row labels!
        try v.button(zer0.ui.ids.Key.item(item.id), .{
            .label = item.path,
            .accessible_name = item.path,
            .variant = .quiet,
            .width = .{ .px = 404 },
            .height = .{ .px = 30 },
            .corner_radius = 6,
            .font_size = 13,
            .activate = .{ .select = item.id },
        });
    }

    fn buildResultsScope(self: *QuickOpenApp, v: *zer0.ui.View(Action)) !void {
        _ = try v.read(self.list_rev);
        const is_open = try v.read(self.popup_open);
        const count = self.store.filtered.items.len;

        // Scoped local key `.title` intentionally reused inside `.cmd_popup` below!
        var res_header = try v.row(.results_header, .{ .gap = 8, .align_items = .center });
        var hdr_buf: [64]u8 = undefined;
        const hdr_txt = try std.fmt.bufPrint(&hdr_buf, "Results ({d}){s}", .{ count, if (self.store.reversed) " · Reversed" else "" });
        try res_header.label(.title, hdr_txt, .{ .role = .caption, .color = .{ .fixed = text_muted }, .font_size = 12 });

        if (count == 0) {
            var empty = try v.panel(.empty_state, .{
                .width = .{ .px = 428 },
                .height = .{ .px = 296 },
                .background = .{ .fixed = bg_empty },
                .border_width = 1,
                .border_color = .{ .fixed = border_subtle },
                .corner_radius = 10,
                .padding = zer0.core.geometry.Insets.all(24),
                .gap = 8,
                .align_items = .center,
                .justify_content = .center,
            });
            try empty.label(.empty_title, "No matching files", .{ .role = .heading3, .color = .{ .fixed = text_primary }, .font_size = 18 });
            try empty.label(.empty_hint, "Edit query or press Backspace to recover", .{ .role = .caption, .color = .{ .fixed = text_muted }, .font_size = 13 });
        } else {
            try v.virtualListItemsWithOptions(
                .results_list,
                .{
                    .width = .{ .px = 428 },
                    .height = .{ .px = 296 },
                    .background = .{ .fixed = bg_empty },
                    .border_width = 1,
                    .border_color = .{ .fixed = border_subtle },
                    .corner_radius = 10,
                    .padding = zer0.core.geometry.Insets.all(6),
                    .clip = .bounds,
                },
                count,
                34.0,
                .{
                    .overscan = 3,
                    .active_item_id_from = self.active_item_id.readOnly(),
                    .active_index_from = self.active_index.readOnly(),
                    .reveal_seq_from = self.reveal_seq.readOnly(),
                    .reveal_on_resize = true,
                },
                QuickOpenApp,
                self,
                buildRow,
            );
        }

        // Clipped scroll strip demonstrating a portal popup launched from inside a clip.
        var strip = try v.scroll(.action_strip, .{
            .width = .{ .px = 428 },
            .height = .{ .px = 48 },
            .clip = .bounds,
            .padding = zer0.core.geometry.Insets.all(4),
            .gap = 8,
        });
        try strip.button(.open_cmd_btn, .{
            .label = "Commands...",
            .variant = .secondary,
            .width = .{ .px = 140 },
            .height = .{ .px = 36 },
            .font_size = 13,
            .activate = .open_commands,
        });

        if (is_open) {
            var pop = try strip.portalOverlay(.cmd_popup, .{
                .width = .{ .px = 320 },
                .height = .{ .px = 248 },
                .background = .{ .fixed = bg_popup },
                .border_width = 1.5,
                .border_color = .{ .fixed = border_popup },
                .corner_radius = 12,
                .padding = zer0.core.geometry.Insets.all(18),
                .gap = 10,
                .shadow_radius = 12,
            }, .close_commands);
            try pop.label(.title, "Command Palette", .{ .role = .heading3, .color = .{ .fixed = text_primary }, .font_size = 18 });
            try pop.label(.subtitle, "Escape or click outside to dismiss", .{ .role = .caption, .color = .{ .fixed = text_muted }, .font_size = 12 });
            try pop.button(.action_btn, .{
                .label = "Jump to First Match",
                .variant = .primary,
                .width = .{ .px = 280 },
                .height = .{ .px = 38 },
                .font_size = 14,
                .activate = .cmd_select_first,
            });
            try pop.button(.reverse_btn, .{
                .label = "Reverse Result Order",
                .variant = .secondary,
                .width = .{ .px = 280 },
                .height = .{ .px = 38 },
                .font_size = 14,
                .activate = .cmd_reverse_list,
            });
            try pop.button(.close_btn, .{
                .label = "Close Overlay",
                .variant = .quiet,
                .width = .{ .px = 280 },
                .height = .{ .px = 34 },
                .font_size = 13,
                .activate = .close_commands,
            });
        }
    }

    fn buildDetail(self: *QuickOpenApp, v: *zer0.ui.View(Action)) !void {
        _ = try v.read(self.detail_rev);
        var card = try v.panel(.detail_card, .{
            .width = .{ .px = 290 },
            .height = .{ .px = 368 },
            .background = .{ .fixed = bg_panel },
            .border_width = 1,
            .border_color = .{ .fixed = border_subtle },
            .corner_radius = 12,
            .padding = zer0.core.geometry.Insets.all(18),
            .gap = 10,
        });
        try card.label(.title, "Selection Detail", .{ .role = .heading3, .color = .{ .fixed = text_primary }, .font_size = 17 });
        if (self.store.findSelected()) |it| {
            try card.label(.path_lbl, it.path, .{ .role = .body, .color = .{ .fixed = text_accent }, .font_size = 14 });
            var buf: [64]u8 = undefined;
            try card.label(.key_lbl, try std.fmt.bufPrint(&buf, "Key ID: item({d})", .{it.id}), .{ .role = .caption, .color = .{ .fixed = text_muted }, .font_size = 13 });
            try card.label(.cat_lbl, try std.fmt.bufPrint(&buf, "Subsystem: {s}", .{it.category}), .{ .role = .caption, .color = .{ .fixed = text_primary }, .font_size = 13 });
            try card.label(.meta_lbl, try std.fmt.bufPrint(&buf, "{d} lines · {d} bytes", .{ it.lines, it.bytes }), .{ .role = .caption, .color = .{ .fixed = text_muted }, .font_size = 13 });
        } else {
            try card.label(.no_sel, "No file selected", .{ .role = .body, .color = .{ .fixed = text_muted }, .font_size = 14 });
        }
        try card.spacer(.detail_gap, .{ .px = 8 });
        try card.label(.opened_hdr, "Last opened (Enter):", .{ .role = .caption, .color = .{ .fixed = text_muted }, .font_size = 12 });
        try card.label(.opened_val, self.store.lastOpened(), .{ .role = .caption, .color = .{ .fixed = text_primary }, .font_size = 12 });
        var cbuf: [48]u8 = undefined;
        try card.label(.cmd_count, try std.fmt.bufPrint(&cbuf, "Commands run: {d}", .{self.store.commands_run}), .{ .role = .caption, .color = .{ .fixed = text_muted }, .font_size = 12 });
    }

    pub fn view(self: *QuickOpenApp, v: *zer0.ui.View(Action)) !void {
        var root = try v.column(.app_root, .{
            .width = .fill,
            .height = .fill,
            .padding = zer0.core.geometry.Insets.all(20),
            .gap = 12,
        });

        const mc = try v.read(self.match_count);
        var header = try root.row(.header, .{ .gap = 12, .align_items = .center });
        var title_buf: [64]u8 = undefined;
        const title_txt = if (mc == 0)
            "Quick Open — Empty"
        else
            try std.fmt.bufPrint(&title_buf, "Quick Open — {d} matches", .{mc});
        try header.label(.header_title, title_txt, .{
            .role = .heading2,
            .heading_level = 1,
            .color = .{ .fixed = text_primary },
            .font_size = 20,
        });
        try header.number(i64, .match_badge, .{
            .cell = self.match_count,
            .role = .caption,
            .font_size = 14,
            .color = .{ .fixed = text_accent },
        });

        var toolbar = try root.row(.toolbar, .{ .gap = 10, .align_items = .center });
        try toolbar.textField(.search, .{
            .placeholder = "Search project files...",
            .width = .{ .px = 340 },
            .height = .{ .px = 38 },
            .font_size = 14,
            .change = .query_changed,
            .submit = .submit_selected,
            .cancel = .cancel_search,
            .arrow_up = .nav_up,
            .arrow_down = .nav_down,
        });
        try toolbar.button(.insert_btn, .{
            .label = "Insert",
            .variant = .secondary,
            .width = .{ .px = 76 },
            .height = .{ .px = 38 },
            .font_size = 13,
            .activate = .insert_item,
        });
        try toolbar.button(.delete_btn, .{
            .label = "Delete",
            .variant = .quiet,
            .width = .{ .px = 76 },
            .height = .{ .px = 38 },
            .font_size = 13,
            .activate = .delete_selected,
        });
        try toolbar.button(.reorder_btn, .{
            .label = "Reorder",
            .variant = .quiet,
            .width = .{ .px = 86 },
            .height = .{ .px = 38 },
            .font_size = 13,
            .activate = .reorder_items,
        });
        try toolbar.button(.action_btn, .{
            .label = "Palette",
            .variant = .primary,
            .width = .{ .px = 92 },
            .height = .{ .px = 38 },
            .font_size = 13,
            .activate = .open_commands,
        });

        var main_split = try root.row(.main_split, .{ .gap = 16 });
        try main_split.scope(.results_scope, .{ .gap = 8 }, QuickOpenApp, self, buildResultsScope);
        try main_split.scope(.detail_scope, .{}, QuickOpenApp, self, buildDetail);
    }

    pub fn onTextChange(self: *QuickOpenApp, action: Action, text: []const u8) !void {
        if (action == .query_changed) {
            const prev_sel = self.store.selected_id;
            try self.store.setQuery(text);
            try self.syncState(true, self.store.selected_id != prev_sel, true);
        }
    }

    pub fn onAction(self: *QuickOpenApp, action: Action) !void {
        switch (action) {
            .query_changed => {},
            .select => |id| {
                const changed = self.store.selected_id != id;
                self.store.selected_id = id;
                try self.syncState(false, changed, true);
            },
            .nav_up => {
                const prev_sel = self.store.selected_id;
                self.store.moveSelection(-1);
                try self.syncState(false, self.store.selected_id != prev_sel, true);
            },
            .nav_down => {
                const prev_sel = self.store.selected_id;
                self.store.moveSelection(1);
                try self.syncState(false, self.store.selected_id != prev_sel, true);
            },
            .submit_selected => {
                // Explicit policy: opening the active item also reveals it so
                // visible selected row, detail pane, and opened key always agree.
                if (self.store.findSelected()) |it| {
                    try self.store.setLastOpened(it.path);
                    try self.syncState(false, true, true);
                }
            },
            .cancel_search => {},
            .insert_item => {
                const prev_sel = self.store.selected_id;
                try self.store.insertItem();
                try self.syncState(true, self.store.selected_id != prev_sel, true);
            },
            .delete_selected => {
                try self.store.deleteSelected();
                try self.syncState(true, true, true);
            },
            .reorder_items => {
                try self.store.reorderReverse();
                try self.syncState(true, false, true);
            },
            .open_commands => {
                _ = try zer0.reactive.batch.setAndFlush(self.graph, self.popup_open, true);
            },
            .close_commands => {
                _ = try zer0.reactive.batch.setAndFlush(self.graph, self.popup_open, false);
            },
            .cmd_select_first => {
                self.store.commands_run += 1;
                if (self.store.filtered.items.len > 0) {
                    self.store.selected_id = self.store.items.items[self.store.filtered.items[0]].id;
                }
                _ = try zer0.reactive.batch.setAndFlush(self.graph, self.popup_open, false);
                try self.syncState(false, true, true);
            },
            .cmd_reverse_list => {
                self.store.commands_run += 1;
                try self.store.reorderReverse();
                _ = try zer0.reactive.batch.setAndFlush(self.graph, self.popup_open, false);
                try self.syncState(true, true, true);
            },
        }
    }
};

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    var trace = false;
    var item_count: usize = 500;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) {
            smoke = true;
        } else if (std.mem.eql(u8, arg, "--trace")) {
            trace = true;
        } else if (std.mem.eql(u8, arg, "--items")) {
            const val = args.next() orelse return error.MissingItemCount;
            item_count = try std.fmt.parseInt(usize, val, 10);
        } else {
            return error.UnknownOption;
        }
    }

    try zer0.app.runWindowWith(QuickOpenApp, init.gpa, init.io, QuickOpenConfig{ .item_count = item_count }, .{
        .title = "zer0  /  Quick Open",
        .app_id = "zer0-quick-open",
        .width = 780,
        .height = 520,
        .frame_limit = if (smoke) 3 else null,
        .trace = trace,
        .escape_quits = false,
    });
}
