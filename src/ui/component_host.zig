//! Unified per-window UI host combining `MountTree`, `Reconciler`, `ZafiBridge`,
//! `FocusManager`, `OverlayStack`, `PortalRegistry`, `InputRouter`, `ExitManager`,
//! `ThemeRegistry`, and `AccessibilityBridge` into one cohesive runtime frame loop.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ids = @import("ids.zig");
const descriptor = @import("descriptor.zig");
const tree_mod = @import("tree.zig");
const reconciler_mod = @import("reconciler.zig");
const zafi_bridge = @import("zafi_bridge.zig");
const focus_mod = @import("focus.zig");
const overlay_mod = @import("overlay.zig");
const portal_mod = @import("portal.zig");
const input_router = @import("input_router.zig");
const exit_layer = @import("exit_layer.zig");
const style_tokens = @import("style_tokens.zig");
const accessibility_bridge = @import("accessibility_bridge.zig");
const invalidation = @import("invalidation.zig");
const semantics = @import("semantics.zig");

pub const FrameResult = struct {
    semantic_patches: []semantics.SemanticPatch,
    exits_retired: usize,
    layout_ran: bool,
};

pub const WindowHost = struct {
    allocator: std.mem.Allocator,
    namespace: ids.Namespace,
    tree: tree_mod.MountTree,
    reconciler: reconciler_mod.Reconciler,
    layout: zafi_bridge.ZafiBridge,
    focus: focus_mod.FocusManager,
    overlays: overlay_mod.OverlayStack,
    portals: portal_mod.PortalRegistry,
    input: input_router.InputRouter = .{},
    exits: exit_layer.ExitManager,
    themes: style_tokens.ThemeRegistry,
    a11y: accessibility_bridge.AccessibilityBridge,
    staged: descriptor.StagedTree,
    viewport: core.geometry.Size = core.geometry.Size.init(1120, 740),
    frame_number: u64 = 0,

    pub fn init(
        allocator: std.mem.Allocator,
        namespace: ids.Namespace,
        graph: *reactive.Graph,
        scopes: *reactive.ScopeTree,
    ) !WindowHost {
        var tree = try tree_mod.MountTree.init(allocator, namespace, graph, scopes);
        errdefer tree.deinit();
        return .{
            .allocator = allocator,
            .namespace = namespace,
            .tree = tree,
            .reconciler = reconciler_mod.Reconciler.initDetached(allocator),
            .layout = zafi_bridge.ZafiBridge.init(allocator),
            .focus = focus_mod.FocusManager.init(allocator),
            .overlays = overlay_mod.OverlayStack.init(allocator),
            .portals = portal_mod.PortalRegistry.init(allocator),
            .exits = exit_layer.ExitManager.init(allocator),
            .themes = style_tokens.ThemeRegistry.init(allocator),
            .a11y = accessibility_bridge.AccessibilityBridge.init(allocator),
            .staged = descriptor.StagedTree.init(allocator),
        };
    }

    pub fn deinit(self: *WindowHost) void {
        self.staged.deinit();
        self.a11y.deinit();
        self.themes.deinit();
        self.exits.deinit();
        self.portals.deinit();
        self.overlays.deinit();
        self.focus.deinit();
        self.layout.deinit();
        self.reconciler.deinit();
        self.tree.deinit();
        self.* = undefined;
    }

    /// No-op compatibility shim: `WindowHost` no longer stores an interior
    /// `reconciler.tree` pointer and is safe to move by value after `init`.
    pub fn fixupPointers(self: *WindowHost) void {
        _ = self;
    }

    /// Explicitly commit the currently staged descriptor tree into `tree`.
    /// On failure, the previously committed `tree` remains intact.
    pub fn commitStaged(self: *WindowHost) !void {
        try self.reconciler.commitInto(&self.tree, &self.staged);
    }

    pub fn setViewport(self: *WindowHost, size: core.geometry.Size) void {
        if (!size.eql(self.viewport)) {
            self.viewport = size;
            invalidation.markDirty(&self.tree, self.tree.root_id, core.flags.DirtySet.initOne(.layout));
        }
    }

    /// Sanitize focus/input pointers, compute Zafi layout if dirty, retire finished
    /// exit layers, and emit semantic diffs. Does NOT commit `staged` — callers
    /// must invoke `commitStaged()` first.
    pub fn endFrame(self: *WindowHost, now: core.time.Instant) !FrameResult {
        self.focus.sanitize(&self.tree);
        self.input.sanitize(&self.tree);

        const root_dirty = if (self.tree.resolveConst(self.tree.root_id)) |r| r.dirtySet() else core.flags.DirtySet.empty;
        const needs_layout = root_dirty.contains(.measure) or root_dirty.contains(.layout) or self.layout.stats.layout_runs == 0;
        if (needs_layout) {
            try self.layout.computeLayout(&self.tree, self.viewport);
        }

        const retired = self.exits.retireFinished(now);
        const sem_patches = try self.a11y.publish(&self.tree, &self.focus);
        invalidation.clearAll(&self.tree);
        self.frame_number += 1;

        return .{
            .semantic_patches = sem_patches,
            .exits_retired = retired,
            .layout_ran = needs_layout,
        };
    }

    pub fn handlePointer(self: *WindowHost, ev: input_router.PointerEvent) input_router.RouteOutcome {
        return self.input.handlePointer(&self.tree, &self.portals, &self.overlays, &self.focus, ev);
    }

    pub fn handleKey(self: *WindowHost, ev: input_router.KeyEvent) !input_router.KeyOutcome {
        return self.input.handleKey(&self.tree, &self.focus, ev);
    }

    pub fn handleWindowUnfocused(self: *WindowHost) void {
        self.input.onWindowUnfocused();
    }
};

test "window host coordinates commit, zafi layout, pointer routing, and semantic publish" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();

    var host = try WindowHost.init(std.testing.allocator, 1, &g, &scopes);
    defer host.deinit();
    host.fixupPointers();
    host.setViewport(core.geometry.Size.init(800, 600));

    try host.staged.begin(host.reconciler.nextEpoch());
    const col = try host.staged.appendNode(0, ids.Key.name("main"), .column, .none);
    const btn = try host.staged.appendNode(col, ids.Key.name("cta"), .button, .none);
    host.staged.nodes.items[btn].label_slice = try host.staged.copyString("Continue");
    host.staged.nodes.items[btn].role = .button;
    host.staged.nodes.items[btn].actionable = true;
    host.staged.nodes.items[btn].focusable = true;
    try host.staged.addProp(btn, .{ .tag = .width, .value = .{ .length = .{ .px = 160 } } });
    try host.staged.addProp(btn, .{ .tag = .height, .value = .{ .length = .{ .px = 44 } } });
    host.staged.end();

    try host.commitStaged();
    const fr = try host.endFrame(core.time.Instant.fromNs(0));
    defer std.testing.allocator.free(fr.semantic_patches);
    try std.testing.expect(fr.layout_ran);
    try std.testing.expectEqual(@as(usize, 1), fr.semantic_patches.len);

    // Click inside button focuses it.
    _ = host.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(20, 20) });
    try std.testing.expect(host.focus.current().isValid());
}
