//! Commands: things the app can do, each with a name, a shortcut and an
//! enabled state, declared in the view and run from a key, a menu or the
//! command palette (PLAN D.5).
//!
//! ```zig
//! try v.command(.save, .{ .name = "Save", .shortcut = "Ctrl+S", .enabled = dirty, .action = .save });
//! try v.command(.undo, .{ .name = "Undo", .shortcut = "Ctrl+Z", .action = .undo });
//! if (try v.menu(.file, .{ .label = "File" })) |m| {
//!     var menu = m;
//!     try menu.commandItem(.save_item, .save); // label, shortcut and state from the command
//! }
//! try v.commandPalette(.palette, .{}); // Ctrl+Shift+P lists every command
//! ```
//!
//! A command is a hidden node holding its action, so it runs exactly as a
//! button with that action would, through the app's `onAction`. The
//! runtime keeps the committed commands in a `Registry` and binds their
//! shortcuts in a `shortcuts.ShortcutMap` (chords such as "Ctrl+K Ctrl+S"
//! included). Two commands with the same shortcut are reported; the one
//! declared later wins.
const std = @import("std");
const ids = @import("ids.zig");
const widget = @import("widget.zig");
const shortcuts = @import("shortcuts.zig");
const props_mod = @import("props.zig");
const descriptor = @import("descriptor.zig");
const core = @import("../core/root.zig");

const log = std.log.scoped(.zer0);

pub fn CommandOptions(comptime Action: type) type {
    return struct {
        /// What menus and the palette call it.
        name: []const u8,
        /// "Ctrl+S", "Alt+Enter", or a sequence of two such as "Ctrl+K Ctrl+S".
        shortcut: ?[]const u8 = null,
        enabled: bool = true,
        action: Action,
        /// Listed in the command palette.
        in_palette: bool = true,
        /// Fires while a text field has focus even without Ctrl, Alt or Super.
        in_text_fields: bool = false,
        /// Fires again while the keys are held down.
        repeats: bool = false,
    };
}

/// One command as declared by the build in progress.
const Decl = struct {
    node_index: u32,
    key: ids.Key,
    name: []const u8,
    shortcut: []const u8,
    enabled: bool,
    in_palette: bool,
    in_text_fields: bool,
    repeats: bool = false,
    /// The action's bytes and its type's name, for `commandItem`.
    action: []const u8,
    action_type: []const u8,
};

/// A committed command.
pub const Entry = struct {
    mount: ids.MountId,
    path: widget.PathId,
    key: ids.Key,
    name: []u8,
    shortcut: []u8,
    chord: ?shortcuts.Chord,
    enabled: bool,
    in_palette: bool,
    in_text_fields: bool,
    repeats: bool = false,

    fn deinit(self: *Entry, a: std.mem.Allocator) void {
        a.free(self.name);
        a.free(self.shortcut);
        if (self.key == .text) a.free(self.key.text.bytes);
    }
};

/// The commands of one window.
pub const Registry = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(Entry) = .empty,
    decls: std.ArrayList(Decl) = .empty,
    map: shortcuts.ShortcutMap,
    /// What the palette's field holds.
    query: std.ArrayList(u8) = .empty,
    /// The palette's widget-state path, 0 without a palette.
    palette_path: widget.PathId = 0,
    /// Shortcuts shared by two commands, as of the last commit.
    conflicts: u32 = 0,
    /// The last shortcut two commands shared, for tests and diagnostics.
    last_conflict: [96]u8 = undefined,
    last_conflict_len: usize = 0,

    pub fn init(allocator: std.mem.Allocator) Registry {
        return .{ .allocator = allocator, .map = .init(allocator) };
    }

    pub fn deinit(self: *Registry) void {
        for (self.entries.items) |*e| e.deinit(self.allocator);
        self.entries.deinit(self.allocator);
        self.decls.deinit(self.allocator);
        self.map.deinit();
        self.query.deinit(self.allocator);
        self.* = undefined;
    }

    /// A build begins: what it declares replaces nothing until it commits.
    pub fn beginBuild(self: *Registry) void {
        self.decls.clearRetainingCapacity();
    }

    pub fn abortBuild(self: *Registry) void {
        self.decls.clearRetainingCapacity();
    }

    /// The build committed. Commands whose node went away are dropped;
    /// those it declared are added or updated. `mounts.mountOf(index)`
    /// finds a staged node's mount, `mounts.alive(mount)` and
    /// `mounts.pathOf(mount)` read the tree.
    pub fn commitBuild(self: *Registry, mounts: anytype) !void {
        var i: usize = 0;
        while (i < self.entries.items.len) {
            if (!mounts.alive(self.entries.items[i].mount)) {
                var e = self.entries.orderedRemove(i);
                e.deinit(self.allocator);
            } else i += 1;
        }
        for (self.decls.items) |d| {
            const m = mounts.mountOf(d.node_index) orelse continue;
            const chord: ?shortcuts.Chord = if (d.shortcut.len == 0) null else shortcuts.Chord.parse(d.shortcut) catch blk: {
                log.warn("command \"{s}\": cannot read the shortcut \"{s}\"", .{ d.name, d.shortcut });
                break :blk null;
            };
            const existing = for (self.entries.items) |*e| {
                if (e.mount.eql(m)) break e;
            } else null;
            if (existing) |e| {
                if (!std.mem.eql(u8, e.name, d.name)) {
                    const n = try self.allocator.dupe(u8, d.name);
                    self.allocator.free(e.name);
                    e.name = n;
                }
                if (!std.mem.eql(u8, e.shortcut, d.shortcut)) {
                    const s = try self.allocator.dupe(u8, d.shortcut);
                    self.allocator.free(e.shortcut);
                    e.shortcut = s;
                }
                e.chord = chord;
                e.enabled = d.enabled;
                e.in_palette = d.in_palette;
                e.in_text_fields = d.in_text_fields;
                e.repeats = d.repeats;
                continue;
            }
            try self.entries.ensureUnusedCapacity(self.allocator, 1);
            const name = try self.allocator.dupe(u8, d.name);
            errdefer self.allocator.free(name);
            const sc = try self.allocator.dupe(u8, d.shortcut);
            errdefer self.allocator.free(sc);
            const key: ids.Key = if (d.key == .text) ids.Key.name(try self.allocator.dupe(u8, d.key.text.bytes)) else d.key;
            self.entries.appendAssumeCapacity(.{
                .mount = m,
                .path = mounts.pathOf(m),
                .key = key,
                .name = name,
                .shortcut = sc,
                .chord = chord,
                .enabled = d.enabled,
                .in_palette = d.in_palette,
                .in_text_fields = d.in_text_fields,
                .repeats = d.repeats,
            });
        }
        self.decls.clearRetainingCapacity();
        try self.rebind();
    }

    /// Bind every command's shortcut again, reporting shared ones (once,
    /// not on every rebuild).
    fn rebind(self: *Registry) !void {
        self.map.bindings.clearRetainingCapacity();
        self.map.resetPending();
        self.conflicts = 0;
        var seen: [96]u8 = undefined;
        const before = seen[0..self.last_conflict_len];
        @memcpy(before, self.last_conflict[0..self.last_conflict_len]);
        for (self.entries.items, 0..) |e, i| {
            const chord = e.chord orelse continue;
            // Later declarations win: a higher priority for each.
            const conflict = try self.map.register(.{
                .command_id = @intCast(i),
                .chord = chord,
                .priority = @intCast(@min(i, std.math.maxInt(i16))),
                .allow_in_text_input = e.in_text_fields,
                .allow_repeat = e.repeats,
            });
            if (conflict) |c| {
                self.conflicts += 1;
                const first = self.entries.items[c.existing_command].name;
                const text = std.fmt.bufPrint(&self.last_conflict, "{s}: \"{s}\" and \"{s}\"", .{ e.shortcut, first, e.name }) catch "";
                self.last_conflict_len = text.len;
                if (!std.mem.eql(u8, text, before)) log.warn("two commands share the shortcut {s}", .{text});
            }
        }
    }

    pub fn lastConflict(self: *const Registry) []const u8 {
        return self.last_conflict[0..self.last_conflict_len];
    }

    pub fn find(self: *const Registry, key: ids.Key) ?*const Entry {
        for (self.entries.items) |*e| if (e.key.eql(key)) return e;
        return null;
    }

    pub fn byMount(self: *const Registry, m: ids.MountId) ?*const Entry {
        for (self.entries.items) |*e| if (e.mount.eql(m)) return e;
        return null;
    }

    /// The command a key press runs, if any. `.pending` while the first
    /// stroke of a sequence waits for the second.
    pub fn match(self: *Registry, ev: KeyPress) union(enum) { none, pending, run: *const Entry } {
        const stroke = toStroke(ev) orelse return .none;
        const res = self.map.dispatch(&.{}, .{
            .stroke = stroke,
            .is_repeat = ev.repeat,
            .in_text_input = ev.in_text_field,
            .timestamp = core.time.Instant.fromNs(ev.timestamp_ns),
        });
        return switch (res) {
            .unhandled => .none,
            .pending_chord => .pending,
            .matched => |id| if (id < self.entries.items.len) .{ .run = &self.entries.items[id] } else .none,
        };
    }

    pub fn setQuery(self: *Registry, text: []const u8) !void {
        self.query.clearRetainingCapacity();
        try self.query.appendSlice(self.allocator, text);
    }
};

/// A key press as commands see it.
pub const KeyPress = struct {
    code: core.keys.Key,
    ctrl: bool = false,
    shift: bool = false,
    alt: bool = false,
    super: bool = false,
    repeat: bool = false,
    in_text_field: bool = false,
    timestamp_ns: i64 = 0,
};

fn toStroke(ev: KeyPress) ?shortcuts.Stroke {
    const key: shortcuts.KeyCode = switch (ev.code) {
        .enter, .kp_enter => .enter,
        .escape => .escape,
        .tab => .tab,
        .backspace => .backspace,
        .delete => .delete,
        .space => .space,
        .arrow_up => .up,
        .arrow_down => .down,
        .arrow_left => .left,
        .arrow_right => .right,
        .home => .home,
        .end => .end,
        .page_up => .page_up,
        .page_down => .page_down,
        .slash => .slash,
        .comma => .comma,
        .period => .period,
        .minus => .minus,
        .equals => .equal,
        .left_bracket => .bracket_left,
        .right_bracket => .bracket_right,
        inline .key_a, .key_b, .key_c, .key_d, .key_e, .key_f, .key_g, .key_h, .key_i, .key_j, .key_k, .key_l, .key_m, .key_n, .key_o, .key_p, .key_q, .key_r, .key_s, .key_t, .key_u, .key_v, .key_w, .key_x, .key_y, .key_z => |k| @field(shortcuts.KeyCode, @tagName(k)[4..]),
        inline .digit_0, .digit_1, .digit_2, .digit_3, .digit_4, .digit_5, .digit_6, .digit_7, .digit_8, .digit_9 => |k| @field(shortcuts.KeyCode, "d" ++ @tagName(k)[6..]),
        inline .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12 => |k| @field(shortcuts.KeyCode, @tagName(k)),
        else => return null,
    };
    return .{ .key = key, .mods = .{ .ctrl = ev.ctrl, .shift = ev.shift, .alt = ev.alt, .super = ev.super } };
}

/// Whether `name` matches what was typed: every word of the query appears
/// in it, ignoring case.
pub fn matches(name: []const u8, query: []const u8) bool {
    var words = std.mem.tokenizeScalar(u8, query, ' ');
    while (words.next()) |w| {
        if (!containsIgnoreCase(name, w)) return false;
    }
    return true;
}

fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(haystack[i .. i + needle.len], needle)) return true;
    }
    return false;
}

pub const PaletteOptions = struct {
    /// Opens and closes the palette.
    shortcut: []const u8 = "Ctrl+Shift+P",
    placeholder: []const u8 = "Type a command",
    title: []const u8 = "Command Palette",
    width: f32 = 480,
    /// The most rows shown at once.
    max_rows: usize = 12,
};

/// The `View` methods, instantiated for one `View(Action)`.
pub fn Methods(comptime Self: type, comptime Action: type) type {
    return struct {
        /// Declare a command: a hidden node keyed `key` in this container,
        /// holding `opts.action`, run by its shortcut, a `commandItem` or
        /// the palette. Its key shares the container with its siblings'.
        pub fn command(self: *Self, key: anytype, opts: CommandOptions(Action)) !void {
            try self.ensureEpoch();
            const k = ids.normalizeKey(key);
            const idx = try hidden(self, k);
            try self.recordAction(idx, .activate, opts.action);
            const reg = self.staged.commands orelse return;
            try reg.decls.append(reg.allocator, .{
                .node_index = idx,
                .key = self.staged.nodes.items[idx].key,
                .name = try self.staged.copyString(opts.name),
                .shortcut = try self.staged.copyString(opts.shortcut orelse ""),
                .enabled = opts.enabled,
                .in_palette = opts.in_palette,
                .in_text_fields = opts.in_text_fields,
                .repeats = opts.repeats,
                .action = try self.staged.copyString(if (@sizeOf(Action) > 0) std.mem.asBytes(&opts.action) else ""),
                .action_type = @typeName(Action),
            });
        }

        fn hidden(self: *Self, k: ids.Key) !u32 {
            const idx = try self.staged.appendNode(self.parent_index, k, .spacer, .none);
            const node = &self.staged.nodes.items[idx];
            node.visible = false;
            node.focusable = false;
            return idx;
        }

        /// A menu item for a command this build declared earlier: its name,
        /// shortcut and enabled state come from the command.
        pub fn commandItem(self: *Self, key: anytype, command_key: anytype) !void {
            const reg = self.staged.commands orelse return error.UnknownCommand;
            const ck = ids.normalizeKey(command_key);
            const d = for (reg.decls.items) |*d| {
                if (d.key.eql(ck)) break d;
            } else return error.UnknownCommand;
            if (!std.mem.eql(u8, d.action_type, @typeName(Action))) return error.CommandActionMismatch;
            var act: Action = undefined;
            if (@sizeOf(Action) > 0) @memcpy(std.mem.asBytes(&act), d.action[0..@sizeOf(Action)]);
            try self.menuItem(key, .{ .label = d.name, .shortcut = d.shortcut, .enabled = d.enabled, .activate = act });
        }

        /// A searchable list of every command, opened by `opts.shortcut`
        /// (or `Ui.setOpen(key, true)`). Up and Down move, Enter runs,
        /// Escape closes.
        pub fn commandPalette(self: *Self, key: anytype, opts: PaletteOptions) !void {
            try self.ensureEpoch();
            const k = ids.normalizeKey(key);
            const target = widget.childPath(self.staged.nodes.items[self.parent_index].path, k);
            const reg_opt = self.staged.commands;
            if (reg_opt) |reg| reg.palette_path = target;

            // The opener is itself a command, so its shortcut is bound the same way.
            const opener = try hidden(self, ids.Key.item(k.hashOf() ^ 0x6f70_656e));
            try self.addLateProp(opener, .{ .tag = .on_activate, .value = .{ .intent = .{ .op = .toggle, .target = target } } });
            if (reg_opt) |reg| try reg.decls.append(reg.allocator, .{
                .node_index = opener,
                .key = self.staged.nodes.items[opener].key,
                .name = try self.staged.copyString(opts.title),
                .shortcut = try self.staged.copyString(opts.shortcut),
                .enabled = true,
                .in_palette = false,
                .in_text_fields = true,
                .action = "",
                .action_type = "",
            });
            const state = self.staged.widgetState(target);
            if (!state.open) return;
            const reg = reg_opt orelse return;

            var w = try self.floating(k, .{
                .width = .{ .px = opts.width },
                .padding = .all(8),
                .gap = 6,
                .background = .theme(.surface),
                .border_color = .theme(.border),
                .border_width = 1,
                .corner_radius = 10,
                .shadow_radius = 24,
            }, .{ .flags = .{ .modal = true, .scrim = true } }, null);
            try w.setName(opts.title);
            try self.addLateProp(w.parent_index, .{ .tag = .on_dismiss, .value = .{ .intent = .{ .op = .close, .target = target } } });

            // What matches, in declaration order.
            var shown: [64]u32 = undefined;
            var n: usize = 0;
            for (reg.entries.items, 0..) |e, i| {
                if (!e.in_palette or !matches(e.name, reg.query.items)) continue;
                if (n == shown.len or n == opts.max_rows) break;
                shown[n] = @intCast(i);
                n += 1;
            }
            const marked: usize = if (n == 0) 0 else @intCast(@mod(state.value, @as(i64, @intCast(n))));

            try w.textField(.query, .{ .placeholder = opts.placeholder, .accessible_name = opts.title, .width = .fill });
            const field = w.lastIndex().?;
            self.staged.nodes.items[field].role = .combobox;
            try self.addLateProp(field, .{ .tag = .on_text_change, .value = .{ .intent = .{ .op = .palette_query, .target = target } } });
            try self.addLateProp(field, .{ .tag = .on_nav_down, .value = .{ .intent = .{ .op = .add_value, .target = target, .arg = 1 } } });
            try self.addLateProp(field, .{ .tag = .on_nav_up, .value = .{ .intent = .{ .op = .add_value, .target = target, .arg = -1 } } });
            if (n > 0) try self.addLateProp(field, .{ .tag = .on_submit, .value = .{ .intent = .{ .op = .run_command, .target = reg.entries.items[shown[marked]].path } } });

            var list = try w.column(.items, .{ .gap = 1 });
            list.setRole(.listbox);
            if (n == 0) try list.label(.empty, "No matching commands", .{ .color = .theme(.muted), .margin = .all(8) });
            for (shown[0..n], 0..) |ei, row_i| {
                const e = reg.entries.items[ei];
                var row = try list.interactive(ids.Key.item(e.path), .{
                    .height = .{ .px = 30 },
                    .padding = .symmetric(10, 0),
                    .corner_radius = 5,
                    .flex_shrink = 0,
                    .states = .{ .hover = .{ .background = .theme(.surface_raised) }, .selected = .{ .background = .theme(.surface_raised) } },
                }, .{ .accessible_name = e.name, .enabled = .val(e.enabled), .selected = .val(row_i == marked), .focusable = false });
                row.setRole(.option);
                try self.addLateProp(row.parent_index, .{ .tag = .on_activate, .value = .{ .intent = .{ .op = .run_command, .target = e.path } } });
                var face = try row.row(.face, .{ .gap = 8, .align_items = .center, .height = .{ .percent = 1 }, .pointer_transparent = true });
                try face.label(.name, e.name, .{ .flex_grow = 1, .overflow = .ellipsis, .pointer_transparent = true, .color = .theme(if (e.enabled) .foreground else .disabled) });
                if (e.shortcut.len > 0) try face.label(.shortcut, e.shortcut, .{ .font_size = 13, .color = .theme(.muted), .pointer_transparent = true });
            }
        }
    };
}

test "commands bind their shortcuts, report shared ones and follow their nodes" {
    var reg = Registry.init(std.testing.allocator);
    defer reg.deinit();
    const Mounts = struct {
        dead: ?ids.MountId = null,
        fn mountOf(_: *const @This(), idx: u32) ?ids.MountId {
            return ids.MountId.init(idx, 1);
        }
        fn alive(m: *const @This(), id: ids.MountId) bool {
            return if (m.dead) |d| !d.eql(id) else true;
        }
        fn pathOf(_: *const @This(), id: ids.MountId) widget.PathId {
            return id.slot;
        }
    };
    reg.beginBuild();
    try reg.decls.append(std.testing.allocator, .{ .node_index = 1, .key = ids.Key.name("save"), .name = "Save", .shortcut = "Ctrl+S", .enabled = true, .in_palette = true, .in_text_fields = false, .action = "", .action_type = "" });
    try reg.decls.append(std.testing.allocator, .{ .node_index = 2, .key = ids.Key.name("split"), .name = "Split", .shortcut = "Ctrl+K Ctrl+S", .enabled = true, .in_palette = true, .in_text_fields = false, .action = "", .action_type = "" });
    try reg.decls.append(std.testing.allocator, .{ .node_index = 3, .key = ids.Key.name("store"), .name = "Store", .shortcut = "Ctrl+S", .enabled = true, .in_palette = true, .in_text_fields = false, .action = "", .action_type = "" });
    var mounts: Mounts = .{};
    try reg.commitBuild(&mounts);
    try std.testing.expectEqual(@as(u32, 1), reg.conflicts);
    try std.testing.expectEqualStrings("Ctrl+S: \"Save\" and \"Store\"", reg.lastConflict());

    // The later of the two wins; a sequence waits for its second stroke.
    try std.testing.expectEqualStrings("Store", reg.match(.{ .code = .key_s, .ctrl = true }).run.name);
    try std.testing.expect(reg.match(.{ .code = .key_k, .ctrl = true }) == .pending);
    try std.testing.expectEqualStrings("Split", reg.match(.{ .code = .key_s, .ctrl = true }).run.name);
    // A plain letter in a text field is typing, not a command.
    try std.testing.expect(reg.match(.{ .code = .key_s, .in_text_field = true }) == .none);

    // A command whose node went away goes with it.
    mounts.dead = ids.MountId.init(3, 1);
    reg.beginBuild();
    try reg.commitBuild(&mounts);
    try std.testing.expectEqual(@as(usize, 2), reg.entries.items.len);
    try std.testing.expectEqualStrings("Save", reg.match(.{ .code = .key_s, .ctrl = true }).run.name);
    try std.testing.expect(matches("Toggle Word Wrap", "word tog"));
    try std.testing.expect(!matches("Save", "open"));
}
