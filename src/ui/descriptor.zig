//! Transient flat staged node description emitted during a single build epoch
//! (spec/39-authoring.md). Parent writers append records without heap allocation
//! per child and without a mutable ambient stack.
const std = @import("std");
const ids = @import("ids.zig");
const source_loc = @import("source_loc.zig");
const props_mod = @import("props.zig");
const semantics_mod = @import("semantics.zig");
const custom_paint = @import("custom_paint.zig");
const image_source = @import("image_source.zig");
const widget = @import("widget.zig");
const owner_mod = @import("owner.zig");
const commands_mod = @import("commands.zig");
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
    nav_up,
    nav_down,
    value_change,
    custom,
    /// A node's own pointer and key handlers (`node_input.NodeHandlers`).
    pointer_down,
    pointer_move,
    pointer_up,
    pointer_enter_at,
    pointer_leave_at,
    key_down,
    key_up,
    wheel,
    text,
    compose,
    text_delete,
    /// A field's caret or selection moved.
    caret_change,
    /// It is being dragged. Without one, `activate` is sent along.
    drag,
};

/// Opaque scoped builder trampoline recorded on `StagedTree` when an app uses
/// `v.scope(key, opts, ctx, build_fn)`.
pub const ScopeBuildFn = *const fn (ctx: ?*anyopaque, staged: *StagedTree, graph: *reactive.Graph, diag: *anyopaque, parent_index: u32, recorder_ctx: ?*anyopaque, recorder_fn: ?*const fn (?*anyopaque, u32, HandlerEvent, []const u8) anyerror!void) anyerror!void;

pub const StagedScopeRead = struct {
    scope_index: u32,
    entry: reactive.ids.ReadEntry,
};

pub const StagedScope = struct {
    node_index: u32,
    ctx: ?*anyopaque = null,
    build_fn: ScopeBuildFn,
};

/// Opaque virtual list callback descriptor recorded on `StagedTree` when an app
/// uses `v.virtualListItems(...)`.
pub const VirtualRowBuildFn = *const fn (ctx: ?*anyopaque, staged: *StagedTree, graph: *reactive.Graph, diag: *anyopaque, parent_index: u32, row_index: usize, recorder_ctx: ?*anyopaque, recorder_fn: ?*const fn (?*anyopaque, u32, HandlerEvent, []const u8) anyerror!void) anyerror!void;

/// Opaque custom canvas paint callback recorded on `StagedTree` when an app uses `v.canvasWith(...)`.
pub const CanvasPaintFn = *const fn (ctx: ?*anyopaque, paint: *custom_paint.PaintList) anyerror!void;

/// Whether a point in canvas coordinates is on the canvas for the pointer.
pub const CanvasHitFn = *const fn (ctx: ?*anyopaque, local: @import("../core/root.zig").geometry.Point) bool;

/// How large a canvas wants to be, given the width available when known.
pub const CanvasMeasureFn = *const fn (ctx: ?*anyopaque, width: ?f32) @import("../core/root.zig").geometry.Size;

pub const StagedCanvas = struct {
    node_index: u32,
    ctx: ?*anyopaque = null,
    paint_fn: CanvasPaintFn,
    /// Presses count only on what the canvas painted.
    hit_painted: bool = false,
    /// Decides presses instead, with the same `ctx`.
    hit_fn: ?CanvasHitFn = null,
    measure_fn: ?CanvasMeasureFn = null,
    /// With the same one as before it would paint the same.
    version: ?u64 = null,

    /// Whether it paints what `other` did, in the same place and size.
    pub fn paintsAs(self: StagedCanvas, other: StagedCanvas) bool {
        const version = self.version orelse return false;
        return version == other.version and self.paint_fn == other.paint_fn;
    }
};

/// An image node's source, recorded by `v.image(...)`. Paths and copied bytes
/// live in `StagedTree.text_arena` until the runtime hands them to its cache.
pub const StagedImage = struct {
    node_index: u32,
    source: image_source.Source,
    key: u64,
    /// Only the picture's shape, for its tint to colour.
    mask: bool = false,
};

/// A node drawn through a custom material, recorded by `v.material(...)`.
/// Uniform bytes and texture sources live in `StagedTree.text_arena`.
pub const StagedMaterial = struct {
    node_index: u32,
    id: u16,
    uniforms: []const u8,
    textures: []const image_source.Source,
};

/// The stable id of the item at a list index, so the list can find an item
/// again after rows are inserted or removed before it.
pub const RowKeyFn = *const fn (ctx: ?*anyopaque, index: usize) u64;

pub const StagedVirtualList = struct {
    node_index: u32,
    item_count: usize,
    row_height: f32,
    /// Optional per-item heights for variable-height Fenwick-indexed virtualization.
    /// Copied into `StagedTree.text_arena` during staging so caller slices can be transient.
    row_heights: ?[]const f32 = null,
    overscan: usize = 2,
    ctx: ?*anyopaque = null,
    build_row_fn: VirtualRowBuildFn,
    /// Optional explicit active/selected item identity & index for narrow
    /// selection painting and range reveal without rebuilding the parent scope.
    active_key: ?ids.Key = null,
    active_index: ?usize = null,
    reveal_seq: u64 = 0,
    active_item_id_source: ?reactive.ids.NodeId = null,
    active_index_source: ?reactive.ids.NodeId = null,
    reveal_seq_source: ?reactive.ids.NodeId = null,
    reveal_on_resize: bool = true,
    /// Rows are built at their natural height; `row_height` is the guess for
    /// rows not yet built, corrected as they are.
    estimated: bool = false,
    /// While scrolled to the end, stay there as rows are added or grow.
    follow_end: bool = false,
    row_key_fn: ?RowKeyFn = null,
};

/// One cell builder of a `View.virtualGrid`.
pub const VirtualCellBuildFn = *const fn (ctx: ?*anyopaque, staged: *StagedTree, graph: *reactive.Graph, diag: *anyopaque, parent_index: u32, row: usize, col: usize, recorder_ctx: ?*anyopaque, recorder_fn: ?*const fn (?*anyopaque, u32, HandlerEvent, []const u8) anyerror!void) anyerror!void;

pub const StagedVirtualGrid = struct {
    node_index: u32,
    rows: usize,
    cols: usize,
    row_height: f32,
    col_width: f32,
    /// Optional sizes per row and per column, copied into `text_arena`.
    row_heights: ?[]const f32 = null,
    col_widths: ?[]const f32 = null,
    /// Leading rows and columns that stay in view, like table headers.
    sticky_rows: usize = 0,
    sticky_cols: usize = 0,
    overscan_rows: usize = 2,
    overscan_cols: usize = 1,
    ctx: ?*anyopaque = null,
    build_cell_fn: VirtualCellBuildFn,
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
    path: widget.PathId = widget.root_path,
    loc: source_loc.SourceLoc = .none,

    props_start: u32 = 0,
    props_count: u16 = 0,
    handlers_start: u32 = 0,
    handlers_count: u16 = 0,
    bindings_start: u32 = 0,
    bindings_count: u16 = 0,

    label_slice: ?[]const u8 = null,
    accessible_name_slice: ?[]const u8 = null,
    font_family_slice: ?[]const u8 = null,
    /// Tooltip, also the description assistive technology reads.
    tip_slice: ?[]const u8 = null,
    placeholder_slice: ?[]const u8 = null,
    /// Styled runs and font settings (`rich_text.encode`), for labels.
    rich_slice: ?[]const u8 = null,
    /// Track templates of a grid (`grid.encode`), for `View.grid`.
    grid_slice: ?[]const u8 = null,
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
    /// A `View.scope` node: the owner of what its builder remembers.
    is_scope: bool = false,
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
    /// Arena duplicating caller strings so stack buffers cannot alias and
    /// earlier slices remain valid across growth within one staging epoch.
    text_arena: std.heap.ArenaAllocator,
    /// Recorded reactive reads during this build epoch (committed only on success).
    reads: std.ArrayList(reactive.ids.ReadEntry) = .empty,
    /// Per-scope read entries tagged by `scope_index` so nested scopes never overlap.
    scope_reads: std.ArrayList(StagedScopeRead) = .empty,
    /// Scoped builders registered during this build epoch.
    scopes: std.ArrayList(StagedScope) = .empty,
    /// Virtual lists registered during this build epoch.
    virtual_lists: std.ArrayList(StagedVirtualList) = .empty,
    /// Custom canvas paint callbacks registered during this build epoch.
    canvases: std.ArrayList(StagedCanvas) = .empty,
    /// Virtual grids registered during this build epoch.
    virtual_grids: std.ArrayList(StagedVirtualGrid) = .empty,
    /// Image sources registered during this build epoch.
    images: std.ArrayList(StagedImage) = .empty,
    /// Material nodes registered during this build epoch.
    materials: std.ArrayList(StagedMaterial) = .empty,
    /// Active read-collection target (0 = root `reads`, >0 = index+1 into `scopes`).
    active_scope_target: usize = 0,
    /// Whether this build called a live `read(...)` creating structural dependencies.
    structural_reads: usize = 0,

    /// Widget state kept by the runtime. Null in bare tests, where every
    /// widget is in its initial state.
    widgets: ?*widget.Store = null,
    /// Owners of scopes, kept by the runtime (`View.owner`). Null in bare tests.
    owners: ?*owner_mod.Store = null,
    /// The window's commands (`View.command`). Null in bare tests.
    commands: ?*commands_mod.Registry = null,
    /// Path of the node this build hangs under: the scope or list being rebuilt.
    base_path: widget.PathId = widget.root_path,
    /// The runtime's themes, so widgets can read density and other metrics
    /// of the theme they are in while the view is built.
    themes: ?*const @import("style_tokens.zig").ThemeRegistry = null,

    pub fn init(allocator: std.mem.Allocator) StagedTree {
        return .{
            .allocator = allocator,
            .text_arena = std.heap.ArenaAllocator.init(allocator),
        };
    }

    pub fn deinit(self: *StagedTree) void {
        self.nodes.deinit(self.allocator);
        self.props.deinit(self.allocator);
        self.handlers.deinit(self.allocator);
        self.bindings.deinit(self.allocator);
        self.text_arena.deinit();
        self.reads.deinit(self.allocator);
        self.scope_reads.deinit(self.allocator);
        self.scopes.deinit(self.allocator);
        self.virtual_lists.deinit(self.allocator);
        self.canvases.deinit(self.allocator);
        self.virtual_grids.deinit(self.allocator);
        self.images.deinit(self.allocator);
        self.materials.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn begin(self: *StagedTree, next_epoch: u64) !void {
        self.epoch = next_epoch;
        self.active = true;
        self.nodes.clearRetainingCapacity();
        self.props.clearRetainingCapacity();
        self.handlers.clearRetainingCapacity();
        self.bindings.clearRetainingCapacity();
        _ = self.text_arena.reset(.retain_capacity);
        self.reads.clearRetainingCapacity();
        self.scope_reads.clearRetainingCapacity();
        self.scopes.clearRetainingCapacity();
        self.virtual_lists.clearRetainingCapacity();
        self.canvases.clearRetainingCapacity();
        self.virtual_grids.clearRetainingCapacity();
        self.images.clearRetainingCapacity();
        self.materials.clearRetainingCapacity();
        self.active_scope_target = 0;
        self.structural_reads = 0;

        // Node 0 is always the logical root container.
        try self.nodes.append(self.allocator, .{
            .kind = .root,
            .key = ids.Key.name("root"),
            .path = self.base_path,
            .role = .group,
        });
    }

    pub fn widgetState(self: *const StagedTree, path: widget.PathId) widget.State {
        return if (self.widgets) |w| w.get(path) else .{};
    }

    pub fn end(self: *StagedTree) void {
        self.active = false;
    }

    /// Copy string bytes into the epoch arena so transient caller buffers
    /// can be overwritten immediately and subsequent copies never invalidate
    /// previously returned slices.
    pub fn copyString(self: *StagedTree, bytes: []const u8) ![]const u8 {
        return self.text_arena.allocator().dupe(u8, bytes);
    }

    pub fn copyF32Slice(self: *StagedTree, values: []const f32) ![]const f32 {
        return self.text_arena.allocator().dupe(f32, values);
    }

    /// Return the stable copied key for `node_index`.
    pub fn resolveKey(self: *const StagedTree, node_index: u32) ids.Key {
        return self.nodes.items[node_index].key;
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
        const stored_key = if (key == .text)
            ids.Key.name(try self.copyString(key.text.bytes))
        else
            key;

        try self.nodes.append(self.allocator, .{
            .parent_index = parent_index,
            .key = stored_key,
            .kind = kind,
            .path = widget.childPath(self.nodes.items[parent_index].path, stored_key),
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
        const node = &self.nodes.items[node_index];
        if (node.props_count == 0) {
            node.props_start = @intCast(self.props.items.len);
        }
        if (self.props.items.len == self.props.capacity) {
            try self.props.ensureUnusedCapacity(self.allocator, 1);
        }
        self.props.appendAssumeCapacity(prop);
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

    /// Record a reactive producer read during this staged build into the
    /// currently active scope (`root` or innermost `v.scope(...)`).
    pub fn recordRead(self: *StagedTree, producer: reactive.ids.NodeId, observed_rev: u64) !void {
        if (self.active_scope_target == 0) {
            for (self.reads.items) |*entry| {
                if (entry.producer.eql(producer)) {
                    entry.observed_rev = observed_rev;
                    return;
                }
            }
            try self.reads.append(self.allocator, .{ .producer = producer, .observed_rev = observed_rev });
        } else {
            const sidx: u32 = @intCast(self.active_scope_target - 1);
            for (self.scope_reads.items) |*sr| {
                if (sr.scope_index == sidx and sr.entry.producer.eql(producer)) {
                    sr.entry.observed_rev = observed_rev;
                    return;
                }
            }
            try self.scope_reads.append(self.allocator, .{
                .scope_index = sidx,
                .entry = .{ .producer = producer, .observed_rev = observed_rev },
            });
        }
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

test "staged tree label and accessible_name slices stay valid past arena block growth" {
    var st = StagedTree.init(std.testing.allocator);
    defer st.deinit();
    try st.begin(1);

    const first = try st.appendNode(0, ids.Key.name("first"), .label, .none);
    st.nodes.items[first].label_slice = try st.copyString("Counter");
    st.nodes.items[first].accessible_name_slice = try st.copyString("Counter heading");

    var filler: [256]u8 = @splat('x');
    for (0..48) |i| {
        var kbuf: [24]u8 = undefined;
        const k = try std.fmt.bufPrint(&kbuf, "k-{d}", .{i});
        const idx = try st.appendNode(0, ids.Key.name(k), .label, .none);
        st.nodes.items[idx].label_slice = try st.copyString(&filler);
    }

    try std.testing.expectEqualStrings("first", st.resolveKey(first).text.bytes);
    try std.testing.expectEqualStrings("Counter", st.nodes.items[first].label_slice.?);
    try std.testing.expectEqualStrings("Counter heading", st.nodes.items[first].accessible_name_slice.?);
}
