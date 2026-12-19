//! Transient flat staged node description emitted during a single build epoch
//! (spec/39-authoring.md). Parent writers append records without heap allocation
//! per child and without a mutable ambient stack.
const std = @import("std");
const ids = @import("ids.zig");
const source_loc = @import("source_loc.zig");
const props_mod = @import("props.zig");
const semantics_mod = @import("semantics.zig");
const reactive = @import("../reactive/root.zig");

pub const none_index: u32 = std.math.maxInt(u32);

/// Deferred reactive binding captured while emitting a staged node.
pub const StagedBinding = struct {
    node_index: u32,
    prop: props_mod.PropTag,
    source_node: reactive.ids.NodeId,
    is_memo: bool = false,
};

/// Staged handler binding stored by value (never a pointer to a loop variable).
pub const StagedHandler = struct {
    node_index: u32,
    event: HandlerEvent,
    route_id: u32,
    action_bytes: [max_action_bytes]u8 = @splat(0),
    action_len: u16 = 0,
    action_align: u8 = 1,
    dispatch_fn: *const fn (*anyopaque, []const u8) anyerror!void,

    pub const max_action_bytes: usize = 32;
};

pub const HandlerEvent = enum(u8) {
    activate,
    secondary_activate,
    dismiss,
    focus_in,
    focus_out,
    pointer_enter,
    pointer_leave,
    text_change,
    submit,
    scroll,
    custom,
};

/// One transiently described UI node. Owned text is referenced by copied slice
/// inside `StagedTree.text_arena` so caller stack buffers can be reused immediately!
pub const StagedNode = struct {
    parent_index: u32 = none_index,
    first_child: u32 = none_index,
    last_child: u32 = none_index,
    next_sibling: u32 = none_index,
    child_count: u32 = 0,

    key: ids.Key = .none,
    kind: ids.ComponentKindId = .row,
    loc: source_loc.SourceLoc = .none,

    props_start: u32 = 0,
    props_count: u16 = 0,
    handlers_start: u32 = 0,
    handlers_count: u16 = 0,
    bindings_start: u32 = 0,
    bindings_count: u16 = 0,

    label_slice: ?[]const u8 = null,
    accessible_name_slice: ?[]const u8 = null,
    role: semantics_mod.Role = .none,
    actionable: bool = false,
    visible: bool = true,
    enabled: bool = true,
    focusable: bool = false,
    busy: bool = false,
    selected: bool = false,
    checked: bool = false,
    portal: bool = false,
    heading_level: u8 = 0,
    theme_id: ids.ThemeId = ids.ThemeId.invalid(),
    /// Optional explicit component vtable index for stateful user components.
    component_desc_id: u32 = none_index,
};

/// Flat arena-backed description built during one epoch and consumed by the reconciler.
pub const StagedTree = struct {
    allocator: std.mem.Allocator,
    epoch: u64 = 1,
    active: bool = false,
    nodes: std.ArrayList(StagedNode) = .empty,
    props: std.ArrayList(props_mod.PropEntry) = .empty,
    handlers: std.ArrayList(StagedHandler) = .empty,
    bindings: std.ArrayList(StagedBinding) = .empty,
    /// Temporary byte storage duplicating caller strings so stack buffers cannot alias.
    text_bytes: std.ArrayList(u8) = .empty,
    /// Temporary key byte ranges copied into `text_bytes` during staging.
    key_spans: std.ArrayList(struct { node: u32, start: usize, len: usize }) = .empty,
    /// Recorded reactive reads during this build epoch (committed only on success).
    reads: std.ArrayList(reactive.ids.ReadEntry) = .empty,
    /// Whether this build called a live `read(...)` creating structural dependencies.
    structural_reads: usize = 0,

    pub fn init(allocator: std.mem.Allocator) StagedTree {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *StagedTree) void {
        self.nodes.deinit(self.allocator);
        self.props.deinit(self.allocator);
        self.handlers.deinit(self.allocator);
        self.bindings.deinit(self.allocator);
        self.text_bytes.deinit(self.allocator);
        self.key_spans.deinit(self.allocator);
        self.reads.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn begin(self: *StagedTree, next_epoch: u64) !void {
        self.epoch = next_epoch;
        self.active = true;
        self.nodes.clearRetainingCapacity();
        self.props.clearRetainingCapacity();
        self.handlers.clearRetainingCapacity();
        self.bindings.clearRetainingCapacity();
        self.text_bytes.clearRetainingCapacity();
        self.key_spans.clearRetainingCapacity();
        self.reads.clearRetainingCapacity();
        self.structural_reads = 0;

        // Node 0 is always the logical root container.
        try self.nodes.append(self.allocator, .{
            .kind = .root,
            .key = ids.Key.name("root"),
            .role = .group,
        });
    }

    pub fn end(self: *StagedTree) void {
        self.active = false;
    }

    /// Copy string bytes into the staging buffer so transient caller buffers
    /// can be overwritten immediately after the call returns.
    pub fn copyString(self: *StagedTree, bytes: []const u8) ![]const u8 {
        const start = self.text_bytes.items.len;
        try self.text_bytes.appendSlice(self.allocator, bytes);
        return self.text_bytes.items[start..][0..bytes.len];
    }

    /// Return the stable copied key for `node_index` (handles `text_bytes` reallocation).
    pub fn resolveKey(self: *const StagedTree, node_index: u32) ids.Key {
        const node = self.nodes.items[node_index];
        if (node.key != .text) return node.key;
        for (self.key_spans.items) |span| {
            if (span.node == node_index) {
                return ids.Key.name(self.text_bytes.items[span.start..][0..span.len]);
            }
        }
        return node.key;
    }

    /// Append a new child node under `parent_index` in insertion order.
    pub fn appendNode(
        self: *StagedTree,
        parent_index: u32,
        key: ids.Key,
        kind: ids.ComponentKindId,
        loc: source_loc.SourceLoc,
    ) !u32 {
        std.debug.assert(parent_index < self.nodes.items.len);
        const idx: u32 = @intCast(self.nodes.items.len);
        var stored_key = key;
        if (key == .text) {
            const start = self.text_bytes.items.len;
            try self.text_bytes.appendSlice(self.allocator, key.text.bytes);
            try self.key_spans.append(self.allocator, .{ .node = idx, .start = start, .len = key.text.bytes.len });
            stored_key = ids.Key.name(self.text_bytes.items[start..][0..key.text.bytes.len]);
        }

        try self.nodes.append(self.allocator, .{
            .parent_index = parent_index,
            .key = stored_key,
            .kind = kind,
            .loc = loc,
            .props_start = @intCast(self.props.items.len),
            .handlers_start = @intCast(self.handlers.items.len),
            .bindings_start = @intCast(self.bindings.items.len),
        });

        var parent = &self.nodes.items[parent_index];
        if (parent.first_child == none_index) {
            parent.first_child = idx;
            parent.last_child = idx;
        } else {
            self.nodes.items[parent.last_child].next_sibling = idx;
            parent.last_child = idx;
        }
        parent.child_count += 1;
        return idx;
    }

    pub fn addProp(self: *StagedTree, node_index: u32, prop: props_mod.PropEntry) !void {
        var node = &self.nodes.items[node_index];
        if (node.props_count == 0) {
            node.props_start = @intCast(self.props.items.len);
        }
        try self.props.append(self.allocator, prop);
        node.props_count += 1;
    }

    pub fn addBinding(self: *StagedTree, node_index: u32, binding: StagedBinding) !void {
        var node = &self.nodes.items[node_index];
        if (node.bindings_count == 0) {
            node.bindings_start = @intCast(self.bindings.items.len);
        }
        try self.bindings.append(self.allocator, binding);
        node.bindings_count += 1;
    }

    pub fn propsOf(self: *const StagedTree, node_index: u32) []const props_mod.PropEntry {
        const node = self.nodes.items[node_index];
        return self.props.items[node.props_start..][0..node.props_count];
    }

    pub fn childIndices(self: *const StagedTree, parent_index: u32, out: *std.ArrayList(u32)) !void {
        out.clearRetainingCapacity();
        var curr = self.nodes.items[parent_index].first_child;
        while (curr != none_index) {
            try out.append(self.allocator, curr);
            curr = self.nodes.items[curr].next_sibling;
        }
    }

    /// Record a reactive producer read during this staged build.
    pub fn recordRead(self: *StagedTree, producer: reactive.ids.NodeId, observed_rev: u64) !void {
        for (self.reads.items) |*entry| {
            if (entry.producer.eql(producer)) {
                entry.observed_rev = observed_rev;
                return;
            }
        }
        try self.reads.append(self.allocator, .{ .producer = producer, .observed_rev = observed_rev });
        self.structural_reads += 1;
    }
};

test "staged tree copies keys from reused stack buffers and links siblings" {
    var st = StagedTree.init(std.testing.allocator);
    defer st.deinit();
    try st.begin(1);

    var buf: [16]u8 = undefined;
    const k1_str = try std.fmt.bufPrint(&buf, "item-{d}", .{1});
    const n1 = try st.appendNode(0, ids.Key.name(k1_str), .label, source_loc.SourceLoc.fromBuiltin(@src()));
    const k2_str = try std.fmt.bufPrint(&buf, "item-{d}", .{2});
    const n2 = try st.appendNode(0, ids.Key.name(k2_str), .button, source_loc.SourceLoc.fromBuiltin(@src()));
    @memset(&buf, '!');

    try std.testing.expectEqualStrings("item-1", st.resolveKey(n1).text.bytes);
    try std.testing.expectEqualStrings("item-2", st.resolveKey(n2).text.bytes);
    var kids: std.ArrayList(u32) = .empty;
    defer kids.deinit(std.testing.allocator);
    try st.childIndices(0, &kids);
    try std.testing.expectEqualSlices(u32, &.{ n1, n2 }, kids.items);
}
