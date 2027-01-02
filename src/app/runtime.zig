//! Authoritative retained UI runtime (`UiRuntime(App)`): owns reactive graph,
//! `WindowHost`, `StructuralScheduler` (live `v.read` + scoped rebuilds),
//! `FieldRegistry` (editable `TextField` + IME + clipboard + undo/redo),
//! `ScrollController`, `DragState`, `VirtualListHost`s, `OverlayStack` sync,
//! `MotionEngine`, Cozmic `TextEngine` + `LabelCache`, pure-Zig `GpuRenderer`,
//! and strict `candidate_snap` -> `displayed_snap` promotion.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const motion = @import("../motion/root.zig");
const motion_host_mod = @import("motion_host.zig");
const scene = @import("../scene/root.zig");
const gpu = @import("gpu");
const os = @import("../os/root.zig");
const renderer_mod = @import("../renderer/root.zig");
const structural_mod = @import("structural.zig");
const editing_mod = @import("editing.zig");
const caret_mod = @import("caret.zig");
const text_select = @import("text_select.zig");
const input_mod = @import("input.zig");
const virtual_host_mod = @import("virtual_host.zig");
const scene_prep = @import("scene_prep.zig");
const default_fonts = @import("default_fonts.zig");
const widgets_mod = @import("widget_host.zig");
const access_host = @import("access_host.zig");
const inspector_host = @import("inspector_host.zig");
const profile_mod = @import("profile.zig");
const services_mod = @import("services.zig");
const ui_handle = @import("ui_handle.zig");
const input_host_mod = @import("input_host.zig");
const adaptive_mod = @import("adaptive.zig");
const image_cache_mod = @import("image_cache.zig");
const svg_image = @import("svg_image.zig");
const canvas_host_mod = @import("canvas_host.zig");
const materials_mod = @import("materials.zig");

const types = @import("types.zig");
const log = std.log.scoped(.zer0);
const debug = @import("debug.zig");
pub const MotionRequest = types.MotionRequest;
pub const OsDropEvent = types.OsDropEvent;
pub const TouchEventKind = types.TouchEventKind;
pub const TouchEvent = types.TouchEvent;
pub const GestureEvent = types.GestureEvent;
pub const WindowOptions = types.WindowOptions;

pub const RuntimeStats = struct {
    builder_runs: u64 = 0,
    /// Builds left out because the view returned what it did before.
    views_reused: u64 = 0,
    scope_builder_runs: u64 = 0,
    virtual_row_builds: u64 = 0,
    virtual_reveals: u64 = 0,
    selection_toggles: u64 = 0,
    snaps_reused: u64 = 0,
    commits: u64 = 0,
    failed_commits: u64 = 0,
    layout_runs: u64 = 0,
    text_reshapes: u64 = 0,
    draws_emitted: u64 = 0,
    atlas_uploads: u64 = 0,
    frames_presented: u64 = 0,
    /// Frames that turned out to be what the window shows already.
    frames_skipped: u64 = 0,
    /// Pixels sent to the GPU for pictures, in bytes.
    texture_bytes: u64 = 0,
    actions_dispatched: u64 = 0,
    drags_started: u64 = 0,
    drags_committed: u64 = 0,
    drags_cancelled: u64 = 0,
    scroll_events: u64 = 0,
    idle_waits: u64 = 0,
    extent_mismatches: u64 = 0,
    candidates_discarded: u64 = 0,
    displayed_promotions: u64 = 0,
    motions_pruned: u64 = 0,
    scopes_pruned: u64 = 0,
    /// Effects run after commits, and those that failed.
    effect_runs: u64 = 0,
    effect_failures: u64 = 0,
    /// App hooks whose writes were dropped because they returned an error.
    hooks_rolled_back: u64 = 0,
    /// Times the GPU device was lost and everything was rebuilt on a new one.
    device_resets: u64 = 0,
};

const PendingActionKey = struct {
    node_index: u32,
    event: ui.descriptor.HandlerEvent,
};

const ActionKey = struct {
    mount: ui.ids.MountId,
    event: ui.descriptor.HandlerEvent,
};

pub const dark_theme = types.dark_theme;
pub const light_theme = types.light_theme;

pub const OwnedTexture = struct {
    image: gpu.Image,
    view: gpu.View,
    /// A copy of what was uploaded, so a lost device's textures come back.
    pixels: []u8,
    width: u32,
    height: u32,
    format: gpu.PixelFormat,
    dirty: ?Dirty = null,

    // Exclusive upper bounds. All that changes between two frames goes as
    // one rectangle.
    const Dirty = struct {
        left: u32,
        top: u32,
        right: u32,
        bottom: u32,
    };

    fn markAll(self: *OwnedTexture) void {
        self.dirty = .{ .left = 0, .top = 0, .right = self.width, .bottom = self.height };
    }

    pub fn releaseGpu(self: *OwnedTexture, dev: *gpu.Device) void {
        if (self.view != .invalid) dev.destroy(self.view);
        if (self.image != .invalid) dev.destroy(self.image);
        self.view = .invalid;
        self.image = .invalid;
    }

    fn deinit(self: *OwnedTexture, dev: *gpu.Device, allocator: std.mem.Allocator) void {
        self.releaseGpu(dev);
        allocator.free(self.pixels);
    }
};

const PortalRecord = widgets_mod.PortalRecord;

pub fn UiRuntime(comptime App: type) type {
    return struct {
        const Self = @This();
        pub const Action = App.Action;

        pub const Announcement = struct { text: []u8, urgent: bool };

        comptime {
            for ([_][]const u8{ "onTextChange", "onValueChange" }) |name| {
                if (@hasDecl(App, name)) @compileError(@typeName(App) ++ "." ++ name ++ " is never called. Give the action a payload and handle it in onAction: `.change = .to(.my_action)`.");
            }
        }

        allocator: std.mem.Allocator,
        io: std.Io,
        dev: *gpu.Device,
        /// The window's reactive graph, or the application's when windows
        /// share one (`createInGraph`), so one cell can feed several windows.
        graph: *reactive.Graph,
        /// True when `graph` was made by and for this runtime alone.
        owns_graph: bool,
        /// `graph.revision` at the last `pump`: a commit from another
        /// window on a shared graph shows up as a change here.
        seen_revision: u64 = 0,
        /// Tags the nodes the app makes in `init` and its hooks, so closing
        /// the window frees them from a shared graph.
        window_scope: reactive.ids.ScopeId = reactive.ids.ScopeId.invalid(),
        scopes: reactive.ScopeTree,
        /// Owners of `View.scope`s: remembered state and mount hooks.
        owners: ui.owner.Store,
        /// Commands declared with `View.command`, and their shortcuts.
        commands: ui.commands.Registry,
        scheduler: structural_mod.StructuralScheduler,
        host: ui.WindowHost,
        motions: motion.engine.MotionEngine,
        /// `View`'s motion options and `Ui`'s animations.
        motion_host: motion_host_mod.MotionHost,
        renderer: renderer_mod.GpuRenderer,
        text: renderer_mod.TextEngine,
        /// What letters and pictures go to the GPU through.
        uploads: renderer_mod.Uploads,
        labels: scene_prep.LabelCache,
        fields: editing_mod.FieldRegistry,
        scroll: input_mod.ScrollController,
        themes: ui.style_tokens.ThemeRegistry,
        dark_theme_id: ui.ids.ThemeId = ui.ids.ThemeId.invalid(),
        light_theme_id: ui.ids.ThemeId = ui.ids.ThemeId.invalid(),
        user_textures: std.AutoHashMapUnmanaged(u32, renderer_mod.gpu_renderer.TextureBinding) = .empty,
        owned_textures: std.AutoHashMapUnmanaged(u32, OwnedTexture) = .empty,
        external_textures: ?renderer_mod.gpu_renderer.TextureResolver = null,
        canvases: std.AutoHashMapUnmanaged(ui.ids.MountId, ui.descriptor.StagedCanvas) = .empty,
        /// What each canvas painted last, its text runs and pictures.
        canvas_host: canvas_host_mod.CanvasHost,
        /// Decoded `View.image` sources shared by the window's image nodes.
        images: image_cache_mod.ImageCache,
        /// Which cached image each live image node shows.
        image_bindings: std.AutoHashMapUnmanaged(ui.ids.MountId, u64) = .empty,
        /// Custom shader materials compiled for this window's device.
        materials: materials_mod.MaterialTable,
        /// What each live material node draws with.
        material_bindings: std.AutoHashMapUnmanaged(ui.ids.MountId, materials_mod.Binding) = .empty,
        frame_arena: std.heap.ArenaAllocator,
        active_slider: ui.ids.MountId = ui.ids.MountId.invalid(),
        actions: std.AutoHashMapUnmanaged(ActionKey, Action) = .empty,
        action_owner: std.AutoHashMapUnmanaged(ui.ids.MountId, ui.ids.MountId) = .empty,
        virtual_host: virtual_host_mod.VirtualHost,
        portal_records: std.ArrayList(PortalRecord) = .empty,
        portal_scratch: std.ArrayList(ui.ids.MountId) = .empty,
        widgets: ui.widget.Store,
        looks: scene_prep.Looks,
        divider: widgets_mod.Drag = .{},
        /// State of the widgets stream W9 (submenu aim, held toasts, drags).
        w9: widgets_mod.Extra = .{},
        handle_core: ui_handle.Core,
        command_scratch: std.ArrayList(ui_handle.Command) = .empty,
        /// File dialogs, notifications and the like waiting for an answer.
        services: services_mod.State,
        focus_scratch: std.ArrayList(ui.ids.MountId) = .empty,
        timers: std.ArrayList(widgets_mod.Timer(Action)) = .empty,
        /// Time of the last `advance` or frame, from the host's own start.
        now: core.time.Instant = .fromNs(0),
        toasts: std.ArrayList(widgets_mod.Toast) = .empty,
        next_toast: u64 = 1,
        tip: widgets_mod.Tip = .{},
        typeahead_buf: [64]u8 = undefined,
        typeahead_len: usize = 0,
        pointer: core.geometry.Point = .zero,
        last_input_key: bool = false,
        opened_by_hover: bool = false,
        pending_reveal: ui.ids.MountId = ui.ids.MountId.invalid(),
        announcements: std.ArrayList(Announcement) = .empty,
        /// The Ctrl+Shift+I overlay and the clock it can pause.
        inspector: inspector_host.Inspector = .{},
        /// Per-frame timings for `ZER0_PROFILE`, owned by the window host.
        profile: ?*profile_mod.Profile = null,
        staged_to_mount: types.MountOfStaged = .empty,
        reusable_to_remove: std.ArrayList(ActionKey) = .empty,
        reusable_sreads: std.ArrayList(reactive.ids.ReadEntry) = .empty,
        reusable_dirty_anchors: std.ArrayList(ui.ids.MountId) = .empty,
        reusable_vlist_pending: std.AutoHashMapUnmanaged(PendingActionKey, Action) = .empty,
        /// The maps of the build before the last, for the next one to fill.
        spare_actions: std.AutoHashMapUnmanaged(ActionKey, Action) = .empty,
        spare_owners: std.AutoHashMapUnmanaged(ui.ids.MountId, ui.ids.MountId) = .empty,
        drag: input_mod.DragState = .{},
        next_gesture_id: u64 = 1,
        pending_reveal_focus: bool = false,
        app: App,
        primary_family: ?[]const u8 = null,
        keyboard_focus_visible: bool = false,
        needs_paint: bool = true,
        needs_rebuild: bool = false,
        /// `onBeforeView` ran for the build that comes next.
        before_view_done: bool = false,
        /// The fingerprint of the frame in the window. Null when the next one
        /// has to be shown whatever it is.
        shown_frame: ?u64 = null,
        /// Something asked for the frame that was prepared last.
        frame_due: bool = true,
        /// A texture is another than in the frame in the window.
        textures_changed: bool = false,
        /// The last upload failed, and the next frame tries again.
        upload_failed: bool = false,
        stats: RuntimeStats = .{},
        candidate_snap: ?scene.snapshot.SceneSnapshot = null,
        candidate_w: u32 = 0,
        candidate_h: u32 = 0,
        displayed_snap: ?scene.snapshot.SceneSnapshot = null,
        recycle_snap: ?scene.snapshot.SceneSnapshot = null,
        displayed_frame_seq: u64 = 0,
        last_focus_for_ime: ui.ids.MountId = ui.ids.MountId.invalid(),
        ime_state_changed: bool = false,
        ime_area_dirty: bool = false,
        /// What the input method knows of a node that takes text itself.
        typing_seen: u64 = 0,
        /// The node an input method is making text for.
        composing_node: ui.ids.MountId = ui.ids.MountId.invalid(),
        last_target_is_srgb: bool = false,
        /// Optional hook called when `rebuildAndCommit` fails (for diagnostics).
        last_rebuild_error: ?anyerror = null,
        /// The last error an effect returned.
        last_effect_error: ?anyerror = null,
        /// The report of the last failed build or commit (`lastDiagnostic`).
        diagnostic_buf: [1024]u8 = undefined,
        diagnostic_len: usize = 0,
        /// Why the last rebuild ran, kept while `zer0.debug.rebuilds` is on.
        rebuild_reason_buf: [256]u8 = undefined,
        rebuild_reason_len: usize = 0,
        /// The focused field's caret blink; the window's own focus gates it.
        caret_blink: caret_mod.Blink = .{},
        window_focused: bool = true,
        /// The selection in a selectable label, at most one per window.
        label_selection: text_select.Selection = .{},
        /// Scroll bars, scrolling keys, wheel glides, touch scrolling.
        input_host: input_host_mod.InputHost,

        pub fn create(
            allocator: std.mem.Allocator,
            io: std.Io,
            dev: *gpu.Device,
            namespace: ui.ids.Namespace,
            viewport: core.geometry.Size,
        ) !*Self {
            return createWith(allocator, io, dev, namespace, viewport, {});
        }

        pub fn createWith(
            allocator: std.mem.Allocator,
            io: std.Io,
            dev: *gpu.Device,
            namespace: ui.ids.Namespace,
            viewport: core.geometry.Size,
            init_ctx: anytype,
        ) !*Self {
            return createInGraph(allocator, io, dev, namespace, viewport, init_ctx, null);
        }

        /// `createWith` on `shared`, a graph that outlives the runtime and
        /// that other windows may use too; null makes the runtime its own.
        pub fn createInGraph(
            allocator: std.mem.Allocator,
            io: std.Io,
            dev: *gpu.Device,
            namespace: ui.ids.Namespace,
            viewport: core.geometry.Size,
            init_ctx: anytype,
            shared: ?*reactive.Graph,
        ) !*Self {
            const self = try allocator.create(Self);
            errdefer allocator.destroy(self);

            self.allocator = allocator;
            self.io = io;
            self.dev = dev;
            if (shared) |g| {
                self.graph = g;
                self.owns_graph = false;
            } else {
                self.graph = try allocator.create(reactive.Graph);
                self.graph.* = reactive.Graph.init(allocator);
                self.owns_graph = true;
            }
            errdefer if (self.owns_graph) {
                self.graph.deinit();
                allocator.destroy(self.graph);
            };
            self.seen_revision = self.graph.currentRevision();
            self.scopes = reactive.ScopeTree.init(self.graph);
            errdefer self.scopes.deinit();
            self.scheduler = structural_mod.StructuralScheduler.init(allocator);
            errdefer self.scheduler.deinit(self.graph);
            self.host = try ui.WindowHost.init(allocator, namespace, self.graph, &self.scopes);
            errdefer self.host.deinit();
            self.owners = ui.owner.Store.init(allocator, self.graph, &self.scopes);
            errdefer self.owners.deinit();
            self.owners.on_error_ctx = self;
            self.owners.on_error = onOwnerError;
            self.host.staged.owners = &self.owners;
            self.commands = ui.commands.Registry.init(allocator);
            errdefer self.commands.deinit();
            self.host.staged.commands = &self.commands;
            self.host.setViewport(viewport);
            self.motions = motion.engine.MotionEngine.init(allocator);
            errdefer self.motions.deinit();
            self.motion_host = motion_host_mod.MotionHost.init(allocator);
            errdefer self.motion_host.deinit();
            // It grows, doubling, with the first frame that needs more.
            self.renderer = try renderer_mod.GpuRenderer.init(allocator, dev, 4096);
            errdefer self.renderer.deinit();
            self.uploads = .{};
            self.text = try renderer_mod.TextEngine.init(allocator, dev, 512, 512);
            errdefer self.text.deinit();
            self.text.bindRaster();
            self.labels = scene_prep.LabelCache.init(allocator);
            errdefer self.labels.deinit();
            self.fields = editing_mod.FieldRegistry.init(allocator);
            errdefer self.fields.deinit();
            self.scroll = input_mod.ScrollController.init(allocator);
            errdefer self.scroll.deinit();
            self.themes = ui.style_tokens.ThemeRegistry.init(allocator);
            errdefer self.themes.deinit();
            self.dark_theme_id = try self.themes.publishDark();
            self.light_theme_id = try self.themes.publishLight();
            std.debug.assert(self.dark_theme_id.eql(dark_theme));
            std.debug.assert(self.light_theme_id.eql(light_theme));
            self.host.staged.themes = &self.themes;
            self.user_textures = .empty;
            errdefer self.user_textures.deinit(self.allocator);
            self.owned_textures = .empty;
            errdefer self.deinitOwnedTextures();
            self.external_textures = null;
            self.canvases = .empty;
            errdefer self.canvases.deinit(self.allocator);
            self.canvas_host = canvas_host_mod.CanvasHost.init(allocator);
            errdefer self.canvas_host.deinit();
            self.images = image_cache_mod.ImageCache.init(allocator, io, self.imageUploader());
            self.images.waker = .{ .ctx = &self.handle_core, .wake = wakeHandleCore };
            errdefer self.images.deinit();
            self.image_bindings = .empty;
            errdefer self.image_bindings.deinit(self.allocator);
            self.materials = materials_mod.MaterialTable.init(allocator);
            errdefer self.materials.deinit();
            self.material_bindings = .empty;
            errdefer self.deinitMaterialBindings();
            self.renderer.custom_materials = .{ .ctx = self, .resolve = resolveMaterial };
            self.frame_arena = std.heap.ArenaAllocator.init(allocator);
            errdefer self.frame_arena.deinit();
            self.active_slider = ui.ids.MountId.invalid();

            self.actions = .empty;
            errdefer self.actions.deinit(self.allocator);
            self.action_owner = .empty;
            errdefer self.action_owner.deinit(self.allocator);
            self.virtual_host = virtual_host_mod.VirtualHost.init(allocator);
            errdefer self.virtual_host.deinit();
            self.portal_records = .empty;
            errdefer self.portal_records.deinit(self.allocator);
            self.portal_scratch = .empty;
            errdefer self.portal_scratch.deinit(self.allocator);
            self.widgets = ui.widget.Store.init(allocator);
            errdefer self.widgets.deinit();
            self.host.staged.widgets = &self.widgets;
            self.looks = .{ .allocator = allocator };
            errdefer self.looks.deinit();
            self.divider = .{};
            self.w9 = .{};
            self.handle_core = ui_handle.Core.init(allocator, io);
            errdefer self.handle_core.deinit();
            self.handle_core.bindTasks();
            self.owners.tasks = &self.handle_core.tasks;
            self.command_scratch = .empty;
            errdefer self.command_scratch.deinit(self.allocator);
            self.services = .{};
            errdefer self.services.deinit(self.allocator);
            self.focus_scratch = .empty;
            errdefer self.focus_scratch.deinit(self.allocator);
            self.timers = .empty;
            errdefer self.timers.deinit(self.allocator);
            self.now = .fromNs(0);
            self.toasts = .empty;
            self.next_toast = 1;
            self.tip = .{};
            self.typeahead_len = 0;
            self.pointer = .zero;
            self.last_input_key = false;
            self.opened_by_hover = false;
            self.pending_reveal = ui.ids.MountId.invalid();
            self.announcements = .empty;
            self.inspector = .{};
            self.profile = null;
            self.staged_to_mount = .empty;
            errdefer self.staged_to_mount.deinit(self.allocator);
            self.reusable_to_remove = .empty;
            errdefer self.reusable_to_remove.deinit(self.allocator);
            self.reusable_sreads = .empty;
            errdefer self.reusable_sreads.deinit(self.allocator);
            self.reusable_dirty_anchors = .empty;
            errdefer self.reusable_dirty_anchors.deinit(self.allocator);
            self.reusable_vlist_pending = .empty;
            self.spare_actions = .empty;
            errdefer self.spare_actions.deinit(self.allocator);
            self.spare_owners = .empty;
            errdefer self.spare_owners.deinit(self.allocator);
            errdefer self.reusable_vlist_pending.deinit(self.allocator);
            self.drag = .{};
            self.next_gesture_id = 1;
            self.pending_reveal_focus = false;
            self.primary_family = null;
            self.keyboard_focus_visible = false;
            self.needs_paint = true;
            self.needs_rebuild = false;
            self.stats = .{};
            self.candidate_snap = null;
            errdefer if (self.candidate_snap) |*s| s.deinit();
            self.candidate_w = 0;
            self.candidate_h = 0;
            self.displayed_snap = null;
            errdefer if (self.displayed_snap) |*s| s.deinit();
            self.recycle_snap = null;
            errdefer if (self.recycle_snap) |*s| s.deinit();
            self.displayed_frame_seq = 0;
            self.last_focus_for_ime = ui.ids.MountId.invalid();
            self.ime_state_changed = false;
            self.ime_area_dirty = false;
            self.last_target_is_srgb = false;
            self.last_rebuild_error = null;
            self.last_effect_error = null;
            self.diagnostic_len = 0;
            self.rebuild_reason_len = 0;
            if (self.owns_graph) self.graph.setErrorHandler(self, onGraphError);
            self.caret_blink = .{};
            self.window_focused = true;
            self.label_selection = .{};
            self.input_host = input_host_mod.InputHost.init(allocator);
            errdefer self.input_host.deinit();
            if (@hasDecl(App, "smooth_wheel")) self.input_host.smooth_default = App.smooth_wheel;
            // `pub const direction = .rtl;` lays out the whole window right to left.
            if (@hasDecl(App, "direction")) self.host.tree.setDefaultRtl(@as(ui.props.Direction, App.direction) == .rtl);

            self.loadDefaultFonts();
            self.window_scope = (try self.scopes.createRoot()).id;
            const prev_scope = self.graph.active_scope;
            self.graph.active_scope = self.window_scope;
            errdefer self.graph.active_scope = prev_scope;
            self.app = if (@hasDecl(App, "initWith"))
                try App.initWith(allocator, self.graph, init_ctx)
            else
                try App.init(self.graph);
            errdefer if (@hasDecl(App, "deinit")) self.app.deinit();
            // Work started below may still be running when a later step fails.
            errdefer self.handle_core.stopTasks();
            errdefer self.images.stop();
            if (@hasDecl(App, "onStart")) try self.app.onStart(self.handle());
            self.graph.active_scope = prev_scope;
            _ = try self.scheduler.ensureScope(self.graph, self.host.tree.root_id, true, null, null);
            try self.rebuildAndCommit();
            return self;
        }

        pub fn destroy(self: *Self) void {
            // Background work may use the app, so it ends first.
            self.handle_core.stopTasks();
            if (@hasDecl(App, "onBeforeDestroy")) self.app.onBeforeDestroy(self);
            // Unmount hooks may use the app, so owners go before it.
            self.owners.deinit();
            self.commands.deinit();
            if (@hasDecl(App, "deinit")) self.app.deinit();
            // On a shared graph, what this window's app made goes with it.
            if (!self.owns_graph) _ = self.graph.disposeByScope(self.window_scope);
            if (self.recycle_snap) |*s| s.deinit();
            if (self.candidate_snap) |*s| s.deinit();
            if (self.displayed_snap) |*s| s.deinit();
            self.reusable_vlist_pending.deinit(self.allocator);
            self.reusable_dirty_anchors.deinit(self.allocator);
            self.reusable_sreads.deinit(self.allocator);
            self.reusable_to_remove.deinit(self.allocator);
            self.staged_to_mount.deinit(self.allocator);
            for (self.announcements.items) |an| self.allocator.free(an.text);
            self.inspector.deinit(self.allocator);
            self.announcements.deinit(self.allocator);
            if (self.tip.label) |*l| l.deinit();
            for (self.toasts.items) |t| t.data.deinit(self.allocator);
            self.toasts.deinit(self.allocator);
            self.w9.deinit(self.allocator);
            self.timers.deinit(self.allocator);
            self.focus_scratch.deinit(self.allocator);
            self.command_scratch.deinit(self.allocator);
            self.services.deinit(self.allocator);
            self.looks.deinit();
            self.widgets.deinit();
            self.portal_scratch.deinit(self.allocator);
            self.portal_records.deinit(self.allocator);
            self.virtual_host.deinit();
            self.action_owner.deinit(self.allocator);
            self.actions.deinit(self.allocator);
            self.spare_actions.deinit(self.allocator);
            self.spare_owners.deinit(self.allocator);
            self.scroll.deinit();
            self.frame_arena.deinit();
            self.canvas_host.deinit();
            self.canvases.deinit(self.allocator);
            // Before the textures: the cache releases its own through them.
            self.images.deinit();
            // After the cache, which waits for its decodes: one that is just
            // finishing wakes the window through this.
            self.handle_core.deinit();
            self.image_bindings.deinit(self.allocator);
            self.deinitMaterialBindings();
            self.materials.deinit();
            self.deinitOwnedTextures();
            self.user_textures.deinit(self.allocator);
            self.themes.deinit();
            self.fields.deinit();
            self.label_selection.deinit(self.allocator);
            self.labels.deinit();
            self.uploads.deinit(self.allocator, self.dev);
            self.text.deinit();
            self.renderer.deinit();
            self.input_host.deinit();
            self.motion_host.deinit();
            self.motions.deinit();
            self.scheduler.deinit(self.graph);
            self.host.deinit();
            self.scopes.deinit();
            const alloc = self.allocator;
            if (self.owns_graph) {
                self.graph.deinit();
                alloc.destroy(self.graph);
            }
            alloc.destroy(self);
        }

        fn deinitOwnedTextures(self: *Self) void {
            var it = self.owned_textures.valueIterator();
            while (it.next()) |ot| ot.deinit(self.dev, self.allocator);
            self.owned_textures.deinit(self.allocator);
        }

        /// What an app uses to act on its window. Same as `onStart` hands out.
        pub fn handle(self: *Self) ui_handle.Ui(Action) {
            return .{ .core = &self.handle_core };
        }

        pub fn decodeAction(bytes: []const u8) Action {
            if (comptime (@typeInfo(Action) == .@"struct" and @hasDecl(Action, "fromRawBytes"))) return Action.fromRawBytes(bytes);
            var act: Action = undefined;
            if (@sizeOf(Action) > 0) @memcpy(std.mem.asBytes(&act), bytes[0..@sizeOf(Action)]);
            return act;
        }

        /// Fire due timers, rebuild what changed and carry out the calls queued
        /// through `zer0.Ui`. The window host does this on every turn of its
        /// loop, also for a window that is not being drawn.
        pub fn pump(self: *Self, real_now: core.time.Instant) !void {
            return self.pumpAt(self.inspector.mapInstant(real_now));
        }

        /// `pump` on the app's clock, which the inspector may hold.
        fn pumpAt(self: *Self, now: core.time.Instant) !void {
            const t = profile_mod.mark(self.profile);
            defer profile_mod.add(self.profile, .build, t);
            // Another window's commit on a shared graph may have changed
            // what this one shows; its bindings were applied there.
            if (self.graph.currentRevision() != self.seen_revision) {
                self.seen_revision = self.graph.currentRevision();
                _ = try self.graph.flushBindings();
                self.needs_paint = true;
            }
            self.owners.pollResources(now.ns);
            self.harvestImages();
            try widgets_mod.advance(self, now);
            try self.flushDirtyScopes();
            try widgets_mod.runCommands(self);
            // After the commands, so that a selection the app made is reported
            // before it can make another.
            try self.reportCarets();
            try self.flushDirtyScopes();
            self.updateCaretBlink(now.ns);
            self.runEffects();
        }

        /// Nanoseconds until `pump` has something to do, null when it does not.
        pub fn nextWake(self: *Self, real_now: core.time.Instant) ?u64 {
            if (self.handle_core.pending() or self.images.pending()) return 0;
            const now = self.inspector.mapInstant(real_now);
            var timers = widgets_mod.nextWake(self, now.ns);
            if (self.owners.nextDeadline()) |d| {
                const left: u64 = @intCast(@max(0, d - now.ns));
                timers = if (timers) |t| @min(t, left) else left;
            }
            const blink = self.caret_blink.nextWake(now.ns);
            if (timers == null) return blink;
            if (blink == null) return timers;
            return @min(timers.?, blink.?);
        }

        /// Turn the focused field's caret on or off for `now_ns`, asking for
        /// a frame when that changes.
        pub fn updateCaretBlink(self: *Self, now_ns: i64) void {
            const cur = self.host.focus.current();
            const entry = if (cur.isValid()) self.fields.get(cur) else null;
            var stamp: u64 = 0;
            if (entry) |e| {
                var h = std.hash.Wyhash.init(@as(u64, cur.slot) << 32 | cur.generation);
                h.update(std.mem.asBytes(&.{ e.field.revision, e.field.caret, e.field.anchor, e.field.preeditText().len }));
                h.update(std.mem.asBytes(&e.field.composing));
                stamp = h.final() | 1;
            }
            const active = entry != null and self.window_focused and !entry.?.field.read_only;
            if (self.caret_blink.update(now_ns, stamp, active, self.motions.prefs.reduce_motion)) self.needs_paint = true;
            if (entry) |e| e.caret_visible = self.caret_blink.visible;
        }

        pub fn handleWindowFocused(self: *Self) void {
            self.window_focused = true;
            self.needs_paint = true;
        }

        /// Send each field's `caret` action when its caret, selection or text
        /// is not what was last sent.
        fn reportCarets(self: *Self) !void {
            // Sending runs the app, which may add or remove fields, so look
            // again after each one.
            var left = self.fields.entries.count();
            next: while (left > 0) : (left -= 1) {
                var it = self.fields.entries.iterator();
                while (it.next()) |kv| {
                    const f = &kv.value_ptr.field;
                    const at: [3]u64 = .{ f.caret, f.anchor, f.revision };
                    if (kv.value_ptr.reported) |r| if (std.mem.eql(u64, &r, &at)) continue;
                    const act = self.actions.get(.{ .mount = kv.key_ptr.*, .event = .caret_change }) orelse continue;
                    kv.value_ptr.reported = at;
                    try self.dispatchPayload(act, f.caretInfo());
                    _ = try self.graph.flushBindings();
                    self.needs_paint = true;
                    continue :next;
                }
                return;
            }
        }

        /// Undo or redo one step in a field, as Ctrl+Z does.
        pub fn stepFieldHistory(self: *Self, mount: ui.ids.MountId, is_redo: bool) !void {
            const entry = self.fields.get(mount) orelse return;
            if (entry.field.read_only) return;
            self.fields.handlePreeditReset(mount);
            if (!(if (is_redo) try entry.field.redo() else try entry.field.undo())) return;
            _ = try self.host.tree.setLabel(mount, entry.field.text());
            self.ime_area_dirty = true;
            self.needs_paint = true;
            try self.dispatchTextChange(mount);
        }

        /// Give a field another text to edit: nothing of the old one can be
        /// undone, and the caret is at the start.
        pub fn loadFieldText(self: *Self, mount: ui.ids.MountId, text: []const u8) !void {
            try self.replaceFieldText(mount, text);
            const entry = self.fields.get(mount) orelse return;
            entry.field.clearHistory();
            entry.field.moveTo(0, .downstream, false);
        }

        /// Replace a field's text as one edit the user can undo.
        pub fn replaceFieldText(self: *Self, mount: ui.ids.MountId, text: []const u8) !void {
            const hn = self.host.tree.resolveConst(mount) orelse return;
            if (hn.kindId() != .input) return;
            const entry = try self.fields.ensureField(&self.host.tree, mount);
            const was_read_only = entry.field.read_only;
            entry.field.read_only = false;
            defer entry.field.read_only = was_read_only;
            // What was being composed belonged to the old text.
            self.fields.handlePreeditReset(mount);
            entry.field.selectAll();
            if (text.len > 0) try entry.field.insert(text) else if (entry.field.hasSelection()) try entry.field.deleteSelection();
            _ = try self.host.tree.setLabel(mount, entry.field.text());
            self.ime_area_dirty = true;
            self.needs_paint = true;
        }

        pub fn selectFieldText(self: *Self, mount: ui.ids.MountId, start: usize, end: usize) void {
            const entry = self.fields.get(mount) orelse return;
            const len = entry.field.text().len;
            entry.field.anchor = @min(start, len);
            entry.field.caret = @min(end, len);
            self.needs_paint = true;
        }

        pub fn scrollMountTo(self: *Self, mount: ui.ids.MountId, x: ?f32, y: ?f32) !void {
            if (y) |v| _ = try self.scroll.setOffsetClamped(&self.host.tree, &self.motions, mount, v);
            if (x) |v| _ = try self.scroll.setOffsetXClamped(&self.host.tree, &self.motions, mount, v);
            self.needs_paint = true;
        }

        pub fn queueAnnouncement(self: *Self, text: []const u8, urgent: bool) !void {
            const copy = try self.allocator.dupe(u8, text);
            errdefer self.allocator.free(copy);
            try self.announcements.append(self.allocator, .{ .text = copy, .urgent = urgent });
        }

        /// Move the number in a field by whole steps, within its limits.
        pub fn stepField(self: *Self, mount: ui.ids.MountId, steps: i32) !void {
            const tree = &self.host.tree;
            const hn = tree.resolveConst(mount) orelse return;
            if (hn.kindId() != .input or !hn.isEnabled()) return;
            const cfg = self.readSliderConfig(mount);
            const entry = try self.fields.ensureField(tree, mount);
            const now_value = std.fmt.parseFloat(f64, std.mem.trim(u8, entry.field.text(), " ")) catch 0;
            const step: f64 = if (cfg.step > 0) cfg.step else 1;
            var next = now_value + step * @as(f64, @floatFromInt(steps));
            // Land on the step grid, so 0.1 steps do not drift to 0.30000000000000004.
            next = @round(next / step) * step;
            next = std.math.clamp(next, @as(f64, cfg.min), @as(f64, cfg.max));
            var buf: [64]u8 = undefined;
            const text = ui.widget.formatNumber(&buf, next, cfg.step);
            if (std.mem.eql(u8, text, entry.field.text())) return;
            try self.replaceFieldText(mount, text);
            try self.dispatchTextChange(mount);
        }

        pub fn darkTheme(self: *const Self) ui.ids.ThemeId {
            return self.dark_theme_id;
        }

        pub fn lightTheme(self: *const Self) ui.ids.ThemeId {
            return self.light_theme_id;
        }

        pub fn publishTheme(
            self: *Self,
            parent: ?ui.ids.ThemeId,
            defs: []const ui.style_tokens.TokenDef,
        ) !ui.ids.ThemeId {
            return self.themes.publish(parent, defs);
        }

        /// Add the app's own tokens to the built-in dark and light themes,
        /// beside the built-in ones (which they may also override), such as
        /// `TokenDef.color("brand", ...)`. Read with `.theme(.named("brand"))`.
        pub fn defineTokens(self: *Self, dark: []const ui.style_tokens.TokenDef, light: []const ui.style_tokens.TokenDef) !void {
            try self.w9.theme.setAppTokens(self.allocator, dark, light);
            try widgets_mod.applyTheme(self);
        }

        /// How tightly the built-in widgets pack: row heights and paddings.
        pub fn setDensity(self: *Self, density: ui.style_tokens.Density) !void {
            self.w9.theme.density = density;
            try widgets_mod.applyTheme(self);
        }

        /// Draw text this much larger, icons as they are. Null follows the desktop.
        pub fn setTextScale(self: *Self, scale: ?f32) !void {
            self.w9.theme.app_text_scale = scale;
            try widgets_mod.applyTheme(self);
        }

        /// Draw glass as solid surfaces. Null follows the desktop.
        pub fn setReduceTransparency(self: *Self, solid: ?bool) !void {
            self.w9.theme.app_solid = solid;
            try widgets_mod.applyTheme(self);
        }

        pub fn registerTexture(self: *Self, id: u32, binding: renderer_mod.gpu_renderer.TextureBinding) !void {
            self.textures_changed = true;
            try self.user_textures.put(self.allocator, id, binding);
            self.needs_paint = true;
        }

        pub fn unregisterTexture(self: *Self, id: u32) void {
            self.textures_changed = true;
            _ = self.user_textures.remove(id);
            if (self.owned_textures.fetchRemove(id)) |kv| {
                var ot = kv.value;
                ot.deinit(self.dev, self.allocator);
            }
            self.needs_paint = true;
        }

        /// Upload an RGBA8 pixel buffer to the GPU and bind it to `id` for `v.image(...)`.
        pub fn createRgbaTexture(
            self: *Self,
            id: u32,
            width: u32,
            height: u32,
            pixels_rgba: []const u8,
        ) !void {
            return self.createTextureWithFormat(id, width, height, .rgba8, pixels_rgba);
        }

        /// Upload a 4-bpp RGBA/sRGBA pixel buffer with an explicit `gpu.PixelFormat`
        /// (e.g. `.srgb8a8` for hardware sRGB-to-linear decode on sRGB swapchains).
        pub fn createTextureWithFormat(
            self: *Self,
            id: u32,
            width: u32,
            height: u32,
            format: gpu.PixelFormat,
            pixels_rgba: []const u8,
        ) !void {
            if (width == 0 or height == 0) return error.InvalidExtent;
            const expected_len = try std.math.mul(usize, try std.math.mul(usize, width, height), 4);
            if (pixels_rgba.len < expected_len) return error.InvalidExtent;
            const copy = try self.allocator.dupe(u8, pixels_rgba[0..expected_len]);
            errdefer self.allocator.free(copy);
            var tex: OwnedTexture = .{ .image = .invalid, .view = .invalid, .pixels = copy, .width = width, .height = height, .format = format };
            try self.uploadOwnedTexture(&tex);
            errdefer tex.releaseGpu(self.dev);
            try self.owned_textures.ensureUnusedCapacity(self.allocator, 1);
            try self.user_textures.ensureUnusedCapacity(self.allocator, 1);
            if (self.owned_textures.fetchRemove(id)) |old| {
                var o = old.value;
                o.deinit(self.dev, self.allocator);
            }
            self.owned_textures.putAssumeCapacity(id, tex);
            self.user_textures.putAssumeCapacity(id, .{ .view = tex.view, .sampler = self.renderer.sampler_linear });
            self.textures_changed = true;
            self.needs_paint = true;
        }

        /// Change part of a texture that `createTextureWithFormat` made. The
        /// GPU gets it with the next frame, all such parts at once.
        pub fn updateTexturePart(self: *Self, id: u32, part: ui_handle.TexturePart) !void {
            const tex = self.owned_textures.getPtr(id) orelse return error.NoSuchTexture;
            if (part.x > tex.width or part.width > tex.width - part.x) return error.InvalidExtent;
            if (part.y > tex.height or part.height > tex.height - part.y) return error.InvalidExtent;
            const pitch = @as(usize, tex.width) * 4;
            const row = @as(usize, part.width) * 4;
            for (0..part.height) |y| {
                const at = (part.y + y) * pitch + @as(usize, part.x) * 4;
                @memcpy(tex.pixels[at..][0..row], part.pixels[y * row ..][0..row]);
            }
            const before = tex.dirty orelse OwnedTexture.Dirty{
                .left = part.x,
                .top = part.y,
                .right = part.x,
                .bottom = part.y,
            };
            tex.dirty = .{
                .left = @min(before.left, part.x),
                .top = @min(before.top, part.y),
                .right = @max(before.right, part.x + part.width),
                .bottom = @max(before.bottom, part.y + part.height),
            };
            self.textures_changed = true;
            self.needs_paint = true;
        }

        /// Give the GPU letters and pictures that changed, before a pass.
        pub fn uploadTextures(self: *Self) void {
            const sent = self.sendTextures() catch |err| {
                // They stay marked as changed and go with the next frame.
                if (!self.upload_failed) {
                    log.warn("pictures and letters did not reach the GPU: {s}", .{@errorName(err)});
                }
                self.upload_failed = true;
                self.uploads.pending.clearRetainingCapacity();
                return;
            };
            self.upload_failed = false;
            self.stats.texture_bytes += sent;
            self.text.noteUploaded();
            self.stats.atlas_uploads = self.text.atlas_uploads;
            var it = self.owned_textures.valueIterator();
            while (it.next()) |tex| tex.dirty = null;
        }

        /// How many bytes of pictures there were.
        fn sendTextures(self: *Self) !usize {
            var bytes: usize = 0;
            try self.text.addUploads(&self.uploads);
            var it = self.owned_textures.valueIterator();
            while (it.next()) |tex| bytes += try self.addDirty(tex);
            try self.uploads.send(self.dev);
            return bytes;
        }

        fn addDirty(self: *Self, tex: *const OwnedTexture) !usize {
            var rect = tex.dirty orelse return 0;
            const pitch = @as(usize, tex.width) * 4;
            const height = rect.bottom - rect.top;
            const row_bytes = @as(usize, rect.right - rect.left) * 4;
            const start = rect.top * pitch + @as(usize, rect.left) * 4;

            // Full rows and single-row edits already form a contiguous slice.
            // Otherwise the columns are packed, until the next frame.
            const arena = self.frame_arena.allocator();
            const scratch = if (height > 1 and row_bytes != pitch)
                arena.alloc(u8, row_bytes * height) catch null
            else
                null;

            const bytes = if (scratch) |buf| blk: {
                for (0..height) |y| {
                    const src = tex.pixels[start + y * pitch ..][0..row_bytes];
                    @memcpy(buf[y * row_bytes ..][0..row_bytes], src);
                }
                break :blk buf;
            } else if (height == 1)
                tex.pixels[start..][0..row_bytes]
            else blk: {
                // Also safe under allocation pressure: upload whole rows.
                rect.left = 0;
                rect.right = tex.width;
                break :blk tex.pixels[rect.top * pitch .. rect.bottom * pitch];
            };

            const width = rect.right - rect.left;
            try self.uploads.add(self.allocator, .{
                .image = tex.image,
                .x = rect.left,
                .y = rect.top,
                .width = width,
                .height = height,
                .bytes_per_row = width * 4,
                .pixels = bytes,
            });
            return bytes.len;
        }

        /// Whether anything in the window may have changed.
        pub fn wantsFrame(self: *const Self) bool {
            return self.needs_paint or self.scheduler.hasDirty() or self.motions.needsFrame();
        }

        /// Compare the candidate once and retain its fingerprint through presentation.
        pub fn isShown(self: *const Self, frame: *const renderer_mod.gpu_renderer.PreparedFrame, fingerprint: u64) bool {
            const shown = self.shown_frame orelse return false;
            // What an external texture holds is not known here.
            if (self.textures_changed or self.external_textures != null) return false;
            return !self.text.atlasChanged() and shown == fingerprint and self.renderer.isShown(frame);
        }

        /// Record only a successfully presented candidate.
        pub fn noteShown(self: *Self, fingerprint: u64) void {
            self.renderer.noteShown();
            self.shown_frame = fingerprint;
            self.textures_changed = self.upload_failed;
            self.stats.frames_presented += 1;
        }

        /// The next frame is shown even when it is the same: the window lost
        /// its picture or has another size.
        pub fn forgetShown(self: *Self) void {
            self.shown_frame = null;
            self.needs_paint = true;
        }

        /// An app's function ran. Apps whose view says all they show are
        /// asked for that next, and only what comes of it counts.
        pub fn noteHandled(self: *Self) void {
            if (!@hasDecl(App, "view_shows_all")) {
                self.needs_paint = true;
            } else if (self.treeChanged()) self.needs_paint = true;
        }

        fn treeChanged(self: *const Self) bool {
            return self.host.tree.dirty_summary.count() > 0;
        }

        /// After a build: whether there is anything new to draw. False
        /// when there is, or there may be; true when only the rows of lists
        /// and grids can tell, which are then built again right after, so
        /// that rows that come out the same draw nothing. What a shader
        /// reads is not compared, so a window with one gets a frame.
        fn noteBuilt(self: *Self, canvases_changed: bool) bool {
            if (!@hasDecl(App, "view_shows_all") or canvases_changed or self.treeChanged() or
                self.material_bindings.count() > 0)
            {
                self.needs_paint = true;
                return false;
            }
            return self.virtual_host.lists.items.len > 0 or self.virtual_host.grids.items.len > 0;
        }

        /// Whether the canvases of a build paint something else than before.
        /// Those that do not get their new data at once: the old goes away.
        fn canvasesChanged(self: *Self, staged: *const ui.descriptor.StagedTree) bool {
            var changed = false;
            for (staged.canvases.items) |now| {
                const mount = self.staged_to_mount.get(now.node_index) orelse continue;
                const before = self.canvases.get(mount);
                if (before == null or !now.paintsAs(before.?)) {
                    changed = true;
                } else if (self.canvas_host.states.get(mount)) |state| state.hit_ctx = now.ctx;
            }
            return changed;
        }

        /// Create `tex`'s GPU objects on the current device. Its pixels follow
        /// with the next frame.
        pub fn uploadOwnedTexture(self: *Self, tex: *OwnedTexture) !void {
            const width = tex.width;
            const height = tex.height;
            const format = tex.format;
            const img = try self.dev.createImage(.{
                .width = width,
                .height = height,
                .format = format,
                .usage = .{ .writes = .copy },
                .label = "zer0_user_rgba_tex",
            });
            errdefer self.dev.destroy(img);
            const view = try self.dev.createView(.{ .texture = .{ .image = img } });
            tex.markAll();
            tex.image = img;
            tex.view = view;
        }

        /// Pictures are sRGB. On an sRGB target the sampler decodes them to
        /// linear light, as the target expects.
        pub fn createPictureTexture(self: *Self, id: u32, width: u32, height: u32, pixels: []const u8) !void {
            try self.createTextureWithFormat(id, width, height, if (self.last_target_is_srgb) .srgb8a8 else .rgba8, pixels);
        }

        fn imageUploader(self: *Self) image_cache_mod.Uploader {
            const Fn = struct {
                fn upload(raw: *anyopaque, id: u32, w: u32, h: u32, px: []const u8) anyerror!void {
                    const rt: *Self = @ptrCast(@alignCast(raw));
                    try rt.createPictureTexture(id, w, h, px);
                }
                fn release(raw: *anyopaque, id: u32) void {
                    const rt: *Self = @ptrCast(@alignCast(raw));
                    rt.unregisterTexture(id);
                }
            };
            return .{ .ctx = self, .upload = Fn.upload, .release = Fn.release };
        }

        fn wakeHandleCore(raw: *anyopaque) void {
            const core_ptr: *ui_handle.Core = @ptrCast(@alignCast(raw));
            core_ptr.wake();
        }

        /// Upload finished image decodes and repaint and re-measure the nodes
        /// that show them.
        fn harvestImages(self: *Self) void {
            const Fn = struct {
                fn changed(rt: *Self, key: u64) void {
                    var it = rt.image_bindings.iterator();
                    while (it.next()) |kv| {
                        if (kv.value_ptr.* != key) continue;
                        ui.invalidation.markDirty(&rt.host.tree, kv.key_ptr.*, core.flags.DirtySet.initMany(&.{ .measure, .layout, .paint }));
                    }
                    rt.needs_paint = true;
                }
            };
            _ = self.images.harvest(self, Fn.changed);
        }

        /// Cancel decodes and release textures no live node shows any more.
        fn sweepImages(self: *Self) void {
            var dead_m: ?ui.ids.MountId = null;
            while (true) {
                dead_m = null;
                var mit = self.material_bindings.keyIterator();
                while (mit.next()) |m| if (!self.host.tree.isAlive(m.*)) {
                    dead_m = m.*;
                    break;
                };
                const m = dead_m orelse break;
                self.allocator.free(self.material_bindings.fetchRemove(m).?.value.uniforms);
            }
            var dead: ?ui.ids.MountId = null;
            while (true) : (_ = self.image_bindings.remove(dead.?)) {
                dead = null;
                var it = self.image_bindings.keyIterator();
                while (it.next()) |m| if (!self.host.tree.isAlive(m.*)) {
                    dead = m.*;
                    break;
                };
                if (dead == null) break;
            }
            const Fn = struct {
                fn shown(rt: *Self, key: u64) bool {
                    if (rt.canvas_host.isShown(key, rt.host.frame_number)) return true;
                    var mit = rt.material_bindings.valueIterator();
                    while (mit.next()) |b| for (b.textures) |t| if (t == .cached and t.cached == key) return true;
                    var it = rt.image_bindings.valueIterator();
                    while (it.next()) |k| if (k.* == key) return true;
                    return false;
                }
            };
            self.images.sweep(self, Fn.shown);
        }

        fn deinitMaterialBindings(self: *Self) void {
            var it = self.material_bindings.valueIterator();
            while (it.next()) |b| self.allocator.free(b.uniforms);
            self.material_bindings.deinit(self.allocator);
        }

        /// Compile a custom shader material for this window. Nodes use it
        /// through `View.material` with the id returned.
        pub fn registerMaterial(self: *Self, desc: materials_mod.MaterialDesc) !materials_mod.MaterialId {
            return self.materials.add(&self.renderer, desc);
        }

        /// Compile `desc` under an id chosen elsewhere (`Application`'s).
        pub fn registerMaterialAt(self: *Self, id: materials_mod.MaterialId, desc: materials_mod.MaterialDesc) !void {
            try self.materials.put(&self.renderer, @backingInt(id), desc);
            self.needs_paint = true;
        }

        pub fn unregisterMaterial(self: *Self, id: materials_mod.MaterialId) void {
            self.materials.remove(&self.renderer, @backingInt(id));
            self.needs_paint = true;
        }

        /// The renderer's hook for `material` ops: this node's material,
        /// uniform bytes and textures, or null to skip it this frame (an
        /// unknown material, wrong uniform size, or a texture not loaded).
        fn resolveMaterial(raw: ?*anyopaque, op: scene.paint_record.PaintOp, sig: renderer_mod.gpu_renderer.TargetSignature) anyerror!?renderer_mod.gpu_renderer.CustomMaterial {
            const self: *Self = @ptrCast(@alignCast(raw.?));
            const b = self.material_bindings.get(op.mount) orelse return null;
            const e = self.materials.get(b.id) orelse return null;
            if (b.uniforms.len != e.uniform_size) return null;
            const a = self.frame_arena.allocator();
            const views = try a.alloc(gpu.View, e.texture_count);
            const samplers = try a.alloc(gpu.Sampler, e.texture_count);
            const res = self.combinedTextureResolver();
            for (0..e.texture_count) |i| {
                const tex_id: u32 = switch (b.textures[i]) {
                    .none => return null,
                    .texture => |id| id,
                    .cached => |key| blk: {
                        const ce = self.images.get(key) orelse return null;
                        if (ce.state != .ready) return null;
                        break :blk ce.texture_id;
                    },
                };
                const bind = res.resolve_fn(res.ctx, tex_id) orelse return null;
                views[i] = bind.view;
                samplers[i] = bind.sampler;
            }
            const uniforms = try a.alloc([]const u8, if (e.uniform_size > 0) 1 else 0);
            if (e.uniform_size > 0) uniforms[0] = b.uniforms;
            return .{
                .pipeline = try self.renderer.cache.getOrCreatePipeline(self.dev, e.shader, sig, op.blend_mode, .ui_quad),
                .views = views,
                .samplers = samplers,
                .uniforms = uniforms,
            };
        }

        /// The cached image a node shows, if it shows one through the cache.
        pub fn imageEntry(self: *const Self, mount: ui.ids.MountId) ?*const image_cache_mod.Entry {
            const key = self.image_bindings.get(mount) orelse return null;
            return self.images.get(key);
        }

        /// Wait for every image decode started so far and upload the results,
        /// as the next frame would. For tests.
        pub fn awaitImages(self: *Self) void {
            self.images.waitIdle();
            self.harvestImages();
        }

        fn combinedTextureResolver(self: *Self) renderer_mod.gpu_renderer.TextureResolver {
            const Fn = struct {
                fn resolve(raw: ?*anyopaque, tex_id: u32) ?renderer_mod.gpu_renderer.TextureBinding {
                    const rt: *Self = @ptrCast(@alignCast(raw.?));
                    if (tex_id >= renderer_mod.text_system.atlas_texture_id) {
                        const tr = rt.text.resolver();
                        return tr.resolve_fn(tr.ctx, tex_id);
                    }
                    if (rt.user_textures.get(tex_id)) |b| return b;
                    if (rt.external_textures) |ext| return ext.resolve_fn(ext.ctx, tex_id);
                    return null;
                }
            };
            return .{ .ctx = self, .resolve_fn = Fn.resolve };
        }

        /// Pick the first UI and monospace family installed under a known
        /// distribution path. `loadSystemFonts` covers everything else.
        /// The app's own `pub const ui_fonts: []const zer0.FontFace`, or the
        /// first UI family the system has.
        fn loadDefaultFonts(self: *Self) void {
            var own = false;
            if (@hasDecl(App, "ui_fonts")) for (@as([]const types.FontFace, App.ui_fonts)) |f| {
                _ = self.text.loadFontMemory(f.bytes, .{ .family = f.family, .weight = f.weight, .style = if (f.italic) .italic else .normal }) catch continue;
                svg_image.fonts.add(self.io, f.bytes);
                if (!own) self.primary_family = f.family;
                own = true;
            };
            // A host without system fonts, such as a web page, brings its own:
            // `pub const zer0_default_fonts: []const zer0.FontFace` in the root
            // file. A family called "monospace" is the fixed-width one.
            const root = @import("root");
            if (@hasDecl(root, "zer0_default_fonts")) {
                for (@as([]const types.FontFace, root.zer0_default_fonts)) |f| {
                    const mono = std.mem.eql(u8, f.family, "monospace");
                    _ = self.text.loadFontMemory(f.bytes, .{ .family = f.family, .weight = f.weight, .style = if (f.italic) .italic else .normal, .mono = mono }) catch continue;
                    if (!own and !mono) {
                        self.primary_family = f.family;
                        own = true;
                    }
                }
                return;
            }
            if (!own) for (default_fonts.sans) |face| {
                if (!self.loadDefaultFace(face, face.family, false)) continue;
                self.primary_family = face.family;
                break;
            };
            for (default_fonts.mono) |face| {
                if (self.loadDefaultFace(face, "monospace", true)) break;
            }
            for (default_fonts.arabic) |path| {
                if (self.text.loadFontFile(self.io, path, "Noto Sans Arabic", false)) |_| break else |_| {}
            }
        }

        /// Load a family's regular face, then whichever variants exist beside it.
        fn loadDefaultFace(self: *Self, face: default_fonts.Face, family: []const u8, mono: bool) bool {
            var buf: [256]u8 = undefined;
            for (default_fonts.variants, 0..) |v, i| {
                // Monospace gets regular and bold only: each face costs over a megabyte.
                if (mono and i > 0 and (v.weight != 700 or v.style != .normal)) continue;
                const path = std.fmt.bufPrint(&buf, "{s}{s}.ttf", .{ face.prefix, if (i == 0) face.regular else v.suffix }) catch return false;
                _ = self.text.loadFontFileWithOptions(self.io, path, .{ .family = family, .weight = v.weight, .style = v.style, .mono = mono }) catch {
                    if (i == 0) return false;
                };
            }
            return true;
        }

        pub const RecorderCtx = struct {
            alloc: std.mem.Allocator,
            pending: std.AutoHashMapUnmanaged(PendingActionKey, Action) = .empty,

            pub fn record(raw: ?*anyopaque, node_index: u32, event: ui.descriptor.HandlerEvent, bytes: []const u8) anyerror!void {
                const rc: *@This() = @ptrCast(@alignCast(raw.?));
                var act: Action = undefined;
                if (comptime @hasDecl(Action, "fromRawBytes")) {
                    act = Action.fromRawBytes(bytes);
                } else if (@sizeOf(Action) > 0) {
                    @memcpy(std.mem.asBytes(&act), bytes[0..@sizeOf(Action)]);
                }
                try rc.pending.put(rc.alloc, .{ .node_index = node_index, .event = event }, act);
            }
        };

        fn buildStagedLookup(self: *Self) !void {
            self.staged_to_mount.clearRetainingCapacity();
            const pairs = self.host.reconciler.mounted_pairs.items;
            if (pairs.len > 0) {
                try self.staged_to_mount.ensureTotalCapacity(self.allocator, @intCast(pairs.len));
                for (pairs) |p| {
                    self.staged_to_mount.putAssumeCapacity(p.staged_index, p.mount);
                }
            }
        }

        /// Transactionally register staged virtual lists, canvases, and child
        /// `v.scope(...)` entries. On error, rolls back newly appended scopes,
        /// frees temporary Fenwick builders, and restores the previous
        /// `virtual_host.lists` snapshot so live state never diverges.
        fn registerStagedScopesAndVirtualLists(
            self: *Self,
            staged: *const ui.descriptor.StagedTree,
            owner_scope_mount: ?ui.ids.MountId,
        ) !void {
            const prev_scope_len = self.scheduler.scopes.items.len;
            self.virtual_host.backup_lists.clearRetainingCapacity();
            try self.virtual_host.backup_lists.appendSlice(self.allocator, self.virtual_host.lists.items);

            const PendingFenwick = struct { mount: ui.ids.MountId, fh: ui.virtual_list.FenwickHeights };
            var pending_fenwicks: std.ArrayList(PendingFenwick) = .empty;
            var pending_fenwicks_committed = false;
            defer {
                if (!pending_fenwicks_committed) {
                    for (pending_fenwicks.items) |*pf| pf.fh.deinit();
                }
                pending_fenwicks.deinit(self.allocator);
            }

            errdefer {
                self.scheduler.rollbackAppended(prev_scope_len, self.graph);
                self.virtual_host.lists.clearRetainingCapacity();
                self.virtual_host.lists.appendSliceAssumeCapacity(self.virtual_host.backup_lists.items);
            }

            // Build any variable-height Fenwick trees up front before touching live state.
            for (staged.virtual_lists.items) |svl| {
                const vm = self.staged_to_mount.get(svl.node_index) orelse continue;
                if (svl.row_heights) |rh| {
                    var fh = ui.virtual_list.FenwickHeights.init(self.allocator);
                    errdefer fh.deinit();
                    try fh.buildFromF32(rh);
                    try pending_fenwicks.append(self.allocator, .{ .mount = vm, .fh = fh });
                } else if (svl.estimated) {
                    // Measured heights stay while the row count does.
                    if (self.virtual_host.fenwicks.getPtr(vm)) |old| if (old.count() == svl.item_count) continue;
                    var fh = ui.virtual_list.FenwickHeights.init(self.allocator);
                    errdefer fh.deinit();
                    try virtual_host_mod.buildEstimated(&self.virtual_host, vm, &fh, svl);
                    try pending_fenwicks.append(self.allocator, .{ .mount = vm, .fh = fh });
                }
            }
            if (pending_fenwicks.items.len > 0) {
                try self.virtual_host.fenwicks.ensureUnusedCapacity(self.allocator, @intCast(pending_fenwicks.items.len));
            }
            var content = try self.prepareContent(staged);
            defer content.deinit(self.allocator);

            // Build replacement list preserving runtime range/selection state for
            // surviving virtual-list mounts so overlapping rows stay cached!
            if (staged.virtual_lists.items.len > 0) {
                try self.virtual_host.lists.ensureUnusedCapacity(self.allocator, staged.virtual_lists.items.len);
            }
            if (owner_scope_mount == null) {
                self.virtual_host.lists.clearRetainingCapacity();
            } else {
                var i: usize = 0;
                while (i < self.virtual_host.lists.items.len) {
                    const vm = self.virtual_host.lists.items[i].mount;
                    if (!self.host.tree.isAlive(vm) or self.isDescendantOf(vm, owner_scope_mount.?)) {
                        _ = self.virtual_host.lists.orderedRemove(i);
                        continue;
                    }
                    i += 1;
                }
            }
            var pf_cursor: usize = 0;
            const first_registered = self.virtual_host.lists.items.len;
            for (staged.virtual_lists.items) |svl| {
                const vm = self.staged_to_mount.get(svl.node_index) orelse continue;
                const is_var = svl.row_heights != null or svl.estimated;
                const kept_fenwick: ?*ui.virtual_list.FenwickHeights = if (svl.estimated and (pf_cursor >= pending_fenwicks.items.len or !pending_fenwicks.items[pf_cursor].mount.eql(vm)))
                    self.virtual_host.fenwicks.getPtr(vm)
                else
                    null;
                var entry: virtual_host_mod.VirtualListEntry = .{
                    .mount = vm,
                    .item_count = svl.item_count,
                    .row_height = svl.row_height,
                    .has_variable_heights = is_var,
                    .overscan = svl.overscan,
                    .ctx = svl.ctx,
                    .build_row_fn = svl.build_row_fn,
                    .active_key = svl.active_key,
                    .active_index = svl.active_index,
                    .reveal_seq = svl.reveal_seq,
                    .active_item_id_source = svl.active_item_id_source,
                    .active_index_source = svl.active_index_source,
                    .reveal_seq_source = svl.reveal_seq_source,
                    .reveal_on_resize = svl.reveal_on_resize,
                    .dirty = true,
                    .estimated = svl.estimated,
                    .follow_end = svl.follow_end,
                    .row_key_fn = svl.row_key_fn,
                };
                virtual_host_mod.preserveExistingState(self.virtual_host.backup_lists.items, &entry);
                const insets = virtual_host_mod.readPaddingInsets(&self.host.tree, vm);
                const total_h: f32 = if (kept_fenwick) |fh|
                    @floatCast(fh.totalHeight() + insets.top + insets.bottom)
                else if (is_var) blk: {
                    const th = pending_fenwicks.items[pf_cursor].fh.totalHeight();
                    pf_cursor += 1;
                    break :blk @floatCast(th + insets.top + insets.bottom);
                } else @as(f32, @floatFromInt(svl.item_count)) * svl.row_height + insets.top + insets.bottom;
                try self.scroll.virtual_totals.put(self.allocator, vm, total_h);
                try self.virtual_host.lists.append(self.allocator, entry);
            }

            // Register child `v.scope(...)` entries with their own read lists.
            for (staged.scopes.items, 0..) |ss, sidx| {
                const sm = self.staged_to_mount.get(ss.node_index) orelse continue;
                self.reusable_sreads.clearRetainingCapacity();
                for (staged.scope_reads.items) |sr| {
                    if (sr.scope_index == @as(u32, @intCast(sidx))) {
                        try self.reusable_sreads.append(self.allocator, sr.entry);
                    }
                }
                const bsc = try self.scheduler.ensureScope(self.graph, sm, false, ss.ctx, ss.build_fn);
                try self.scheduler.commitReads(self.graph, bsc, self.reusable_sreads.items);
                bsc.build_runs += 1;
                bsc.commits += 1;
            }

            // Infallible commit point for Fenwick trees and canvases!
            for (pending_fenwicks.items) |pf| {
                if (self.virtual_host.fenwicks.fetchRemove(pf.mount)) |old| {
                    var old_fh = old.value;
                    old_fh.deinit();
                }
                self.virtual_host.fenwicks.putAssumeCapacity(pf.mount, pf.fh);
            }
            pending_fenwicks_committed = true;
            // Rows changed under the view: keep it on the row it showed.
            virtual_host_mod.afterRegister(self, first_registered);

            try virtual_host_mod.registerGrids(self, staged, owner_scope_mount);
            self.commitContent(staged, &content);
        }

        /// What nodes show that is not in their props: canvases, pictures
        /// and shaders. Made ready here, where it can fail, and taken over by
        /// `commitContent`, which cannot.
        const Content = struct {
            materials: std.ArrayList(Material) = .empty,

            const Material = struct { mount: ui.ids.MountId, binding: materials_mod.Binding };

            fn deinit(self: *Content, gpa: std.mem.Allocator) void {
                for (self.materials.items) |one| gpa.free(one.binding.uniforms);
                self.materials.deinit(gpa);
            }
        };

        /// For a build of the window or a scope, and for rows of lists and
        /// cells of grids. `staged_to_mount` says where its nodes went.
        fn prepareContent(self: *Self, staged: *const ui.descriptor.StagedTree) !Content {
            try self.canvases.ensureUnusedCapacity(self.allocator, @intCast(staged.canvases.items.len));
            try self.image_bindings.ensureUnusedCapacity(self.allocator, @intCast(staged.images.items.len));
            try self.material_bindings.ensureUnusedCapacity(self.allocator, @intCast(staged.materials.items.len));
            var content: Content = .{};
            errdefer content.deinit(self.allocator);
            for (staged.materials.items) |sm| {
                const mount = self.staged_to_mount.get(sm.node_index) orelse continue;
                try content.materials.ensureUnusedCapacity(self.allocator, 1);
                content.materials.appendAssumeCapacity(.{ .mount = mount, .binding = .{
                    .id = sm.id,
                    .uniforms = try self.allocator.dupe(u8, sm.uniforms),
                } });
                const binding = &content.materials.items[content.materials.items.len - 1].binding;
                for (sm.textures, 0..) |t, i| {
                    binding.textures[i] = switch (t) {
                        .texture => |id| .{ .texture = id },
                        else => .{ .cached = ui.image_source.keyOf(t) },
                    };
                    if (t != .texture) try self.images.request(ui.image_source.keyOf(t), t);
                }
            }
            // Starting a decode early is harmless if the commit fails: the
            // next sweep cancels what no node shows.
            for (staged.images.items) |si| {
                if (self.staged_to_mount.get(si.node_index) == null) continue;
                try self.images.requestAs(si.key, si.source, .{ .mask = si.mask });
            }
            return content;
        }

        /// The nodes of this build lose what they showed before and get the
        /// new. Others are left alone, such as rows of a list, which are
        /// built on their own.
        fn commitContent(self: *Self, staged: *const ui.descriptor.StagedTree, content: *Content) void {
            for (self.staged_to_mount.mounts.items) |mount| {
                if (!mount.isValid()) continue;
                _ = self.canvases.remove(mount);
                _ = self.image_bindings.remove(mount);
                if (self.material_bindings.fetchRemove(mount)) |old| self.allocator.free(old.value.uniforms);
            }
            for (staged.canvases.items) |sc| {
                const mount = self.staged_to_mount.get(sc.node_index) orelse continue;
                self.canvases.putAssumeCapacity(mount, sc);
            }
            for (staged.images.items) |si| {
                const mount = self.staged_to_mount.get(si.node_index) orelse continue;
                self.image_bindings.putAssumeCapacity(mount, si.key);
            }
            for (content.materials.items) |one| self.material_bindings.putAssumeCapacity(one.mount, one.binding);
            content.materials.clearRetainingCapacity();
        }

        /// As for a build, for rows or cells that were just committed.
        pub fn registerRows(self: *Self, staged: *const ui.descriptor.StagedTree) !void {
            var content = try self.prepareContent(staged);
            defer content.deinit(self.allocator);
            self.commitContent(staged, &content);
            self.pruneContent();
        }

        /// Forget what nodes showed that are gone.
        fn pruneContent(self: *Self) void {
            while (true) {
                var dead: ?ui.ids.MountId = null;
                var it = self.canvases.keyIterator();
                while (it.next()) |mount| if (!self.host.tree.isAlive(mount.*)) {
                    dead = mount.*;
                    break;
                };
                _ = self.canvases.remove(dead orelse break);
            }
            self.canvas_host.pruneDead(&self.host.tree);
            self.sweepImages();
            core.table.tidy(&self.canvases);
            core.table.tidy(&self.image_bindings);
            core.table.tidy(&self.material_bindings);
        }

        pub fn isDescendantOf(self: *const Self, node: ui.ids.MountId, ancestor: ui.ids.MountId) bool {
            var cur = node;
            var guard: usize = 0;
            while (cur.isValid() and guard < 128) : (guard += 1) {
                if (cur.eql(ancestor)) return true;
                const hn = self.host.tree.resolveConst(cur) orelse return false;
                if (hn.parent == ui.hot_node.none_slot) return false;
                const p = self.host.tree.hot.items[hn.parent];
                cur = ui.ids.MountId.init(hn.parent, p.generation);
            }
            return false;
        }

        fn sanitizeAfterTopologyChange(self: *Self) !void {
            // Cancel drag BEFORE actions swap if its owner disappeared or changed key.
            if (self.drag.mount.isValid()) {
                const still_valid = self.host.tree.isAlive(self.drag.mount) and
                    self.host.tree.keyOf(self.drag.mount).eql(self.drag.item_key);
                if (!still_valid) try self.cancelActiveDrag();
            }
            self.host.focus.sanitize(&self.host.tree);
            self.host.input.sanitize(&self.host.tree);
            self.scroll.pruneDead(&self.host.tree);
            self.fields.pruneDead(&self.host.tree);
            if (self.active_slider.isValid() and !self.host.tree.isAlive(self.active_slider)) {
                self.active_slider = ui.ids.MountId.invalid();
            }
            self.pruneContent();
            // Prune dead virtual row offsets so filtered-out mounts do not linger.
            self.virtual_host.pruneDeadOffsets(&self.host.tree);
            self.stats.scopes_pruned += self.scheduler.pruneDead(&self.host.tree, self.graph);
            self.owners.pruneDead();
            self.stats.motions_pruned += self.motions.pruneDeadMounts(&self.host.tree, struct {
                fn alive(tree: *const ui.tree.MountTree, m: ui.ids.MountId) bool {
                    return tree.isAlive(m);
                }
            }.alive);
        }

        fn syncPortalRecords(self: *Self) void {
            widgets_mod.syncPortalRecords(self);
        }

        fn updatePortalOverlayBoundsFromDisplayed(self: *Self) void {
            const snap = if (self.displayed_snap) |*s| s else return;
            for (self.portal_records.items) |rec| {
                for (self.host.overlays.entries.items) |*oe| {
                    if (!oe.id.eql(rec.overlay_id)) continue;
                    for (snap.layers.items) |layer| {
                        if (layer.alive and layer.mount.eql(rec.mount)) {
                            const world_tl = snap.transforms.ensureWorld(layer.transform_id) catch break;
                            oe.bounds = core.geometry.Rect.init(
                                @floatCast(world_tl.world.m[12]),
                                @floatCast(world_tl.world.m[13]),
                                layer.width,
                                layer.height,
                            );
                            widgets_mod.widenForAnchor(self, rec, &oe.bounds);
                            break;
                        }
                    }
                    break;
                }
            }
        }

        pub fn findFirstFocusable(self: *const Self, root: ui.ids.MountId) ?ui.ids.MountId {
            const hn = self.host.tree.resolveConst(root) orelse return null;
            if (hn.isVisible() and hn.isEnabled() and hn.isFocusable()) return root;
            var child = hn.first_child;
            while (child != ui.hot_node.none_slot) {
                const cn = self.host.tree.hot.items[child];
                if (self.findFirstFocusable(ui.ids.MountId.init(child, cn.generation))) |f| return f;
                child = cn.next_sibling;
            }
            return null;
        }

        /// Full root rebuild + atomic reconcile + O(1) staged->mount action map swap.
        ///
        /// Transactional invariants:
        /// - All action/owner/lookup storage is pre-allocated BEFORE `commitStaged()`.
        /// - The new maps change places with the live ones in one step.
        /// - If `view()` or `commitStaged()` fails, the prior tree, actions, and read
        ///   edges remain completely intact.
        /// - Drag cancel action is captured before swapping `actions` and fired afterward.
        pub fn rebuildAndCommit(self: *Self) !void {
            var diag: ui.errors.Diagnostic = .{};
            const rows_after = self.rebuildAndCommitWith(&diag) catch |err| {
                if (@hasDecl(App, "onBuildFailed")) self.app.onBuildFailed();
                self.reportFailure(err, &diag);
                return err;
            };
            // Out here, as building rows uses the calls the build just kept.
            if (rows_after) {
                if (self.virtual_host.lists.items.len > 0) try self.syncVirtualListsWith(false);
                if (self.virtual_host.grids.items.len > 0) try virtual_host_mod.syncGrids(self);
            }
        }

        /// True when the rows of lists and grids are to be built next.
        fn rebuildAndCommitWith(self: *Self, diag: *ui.errors.Diagnostic) !bool {
            const before_done = self.before_view_done;
            self.before_view_done = false;
            if (@hasDecl(App, "onBeforeView") and !before_done) try self.app.onBeforeView(self);
            self.reusable_vlist_pending.clearRetainingCapacity();
            var rctx: RecorderCtx = .{
                .alloc = self.allocator,
                .pending = self.reusable_vlist_pending,
            };
            self.reusable_vlist_pending = .empty;
            defer self.reusable_vlist_pending = rctx.pending;

            self.host.reconciler.diagnostic.clear();
            self.graph.diagnostic.clear();
            self.host.staged.base_path = ui.widget.root_path;
            self.widgets.changed = false;
            try self.host.staged.begin(self.host.reconciler.nextEpoch());
            errdefer self.host.staged.end();
            self.owners.beginBuild();
            errdefer self.owners.abortBuild();
            self.commands.beginBuild();
            errdefer self.commands.abortBuild();

            var v = ui.View(Action).root(&self.host.staged, self.graph, diag, .{
                .ctx = &rctx,
                .record_fn = RecorderCtx.record,
            });
            self.stats.builder_runs += 1;
            {
                // Writing a cell while building is a mistake the graph reports.
                const build_phase = reactive.phase.Guard.enter(&self.graph.phase, .build);
                defer build_phase.exit();
                self.app.view(&v) catch |err| {
                    self.last_rebuild_error = err;
                    if (self.scheduler.rootScopeMut()) |rs| rs.failed_commits += 1;
                    return err;
                };
                try widgets_mod.buildToasts(self, &v);
            }
            self.host.staged.end();

            const next_actions = &self.spare_actions;
            const next_owners = &self.spare_owners;
            next_actions.clearRetainingCapacity();
            next_owners.clearRetainingCapacity();
            const wanted: u32 = @intCast(rctx.pending.count());
            try next_actions.ensureTotalCapacity(self.allocator, wanted);
            try next_owners.ensureTotalCapacity(self.allocator, wanted);

            // Pre-reserve lookup capacity BEFORE mutating the live tree.
            try self.staged_to_mount.ensureTotalCapacity(self.allocator, @intCast(self.host.staged.nodes.items.len));

            self.host.commitStaged() catch |err| {
                self.stats.failed_commits += 1;
                self.last_rebuild_error = err;
                if (self.scheduler.rootScopeMut()) |rs| rs.failed_commits += 1;
                return err;
            };

            // O(nodes + actions) staged->mount mapping (replaces nested loop!).
            self.staged_to_mount.clearRetainingCapacity();
            for (self.host.reconciler.mounted_pairs.items) |p| {
                self.staged_to_mount.putAssumeCapacity(p.staged_index, p.mount);
            }

            var pit = rctx.pending.iterator();
            while (pit.next()) |entry| {
                const pk = entry.key_ptr.*;
                if (self.staged_to_mount.get(pk.node_index)) |m| {
                    next_actions.putAssumeCapacity(.{ .mount = m, .event = pk.event }, entry.value_ptr.*);
                    next_owners.putAssumeCapacity(m, self.host.tree.root_id);
                }
            }

            // Capture stale drag cancel payload from old actions BEFORE swapping.
            var cancel_payload: ?struct { started: bool, gid: u64, act: ?Action } = null;
            if (self.drag.mount.isValid()) {
                const still_valid = self.host.tree.isAlive(self.drag.mount) and
                    self.host.tree.keyOf(self.drag.mount).eql(self.drag.item_key);
                if (!still_valid) {
                    cancel_payload = .{
                        .started = self.drag.started,
                        .gid = self.drag.gesture_id,
                        .act = self.actions.get(.{ .mount = self.drag.mount, .event = .activate }),
                    };
                    self.drag = .{};
                    self.host.input.releaseCapture();
                    self.host.input.press.cancel();
                }
            }

            std.mem.swap(@TypeOf(self.actions), &self.actions, next_actions);
            std.mem.swap(@TypeOf(self.action_owner), &self.action_owner, next_owners);

            if (cancel_payload) |cp| {
                if (cp.started) {
                    self.stats.drags_cancelled += 1;
                    if (@hasDecl(App, "onDragEvent")) {
                        if (cp.act) |act| {
                            try self.runHook(void, App.onDragEvent, .{ &self.app, act, input_mod.DragEvent{
                                .phase = .cancel,
                                .gesture_id = cp.gid,
                                .total_dx = 0,
                                .total_dy = 0,
                                .dx = 0,
                                .dy = 0,
                            } });
                        }
                    }
                }
            }

            // Commit structural reads for root and transactionally register child scopes / virtual lists.
            if (self.scheduler.rootScopeMut()) |rs| {
                self.scheduler.commitReads(self.graph, rs, self.host.reconciler.committed_reads.items) catch |err| {
                    self.last_rebuild_error = err;
                    rs.failed_commits += 1;
                    return err;
                };
                rs.build_runs += 1;
                rs.commits += 1;
            }
            const canvases_changed = self.canvasesChanged(&self.host.staged);
            try self.registerStagedScopesAndVirtualLists(&self.host.staged, null);

            try self.sanitizeAfterTopologyChange();
            self.syncPortalRecords();
            self.owners.commitBuild(&OwnerMounts{ .rt = self, .root = self.host.tree.root_id });
            try self.commands.commitBuild(&OwnerMounts{ .rt = self, .root = self.host.tree.root_id });
            self.stats.commits += 1;
            self.needs_rebuild = false;
            self.last_rebuild_error = null;
            self.diagnostic_len = 0;
            return self.noteBuilt(canvases_changed);
        }

        /// Flush every guest-owned reactive node, scope callback, canvas paint
        /// callback, virtual-list callback, and action payload while the old
        /// guest `.so` is STILL mapped, while keeping `MountTree`, `ScrollController`,
        /// `FieldRegistry`, `Focus`, `MotionEngine`, `TextEngine`, `LabelCache`,
        /// `Themes`, and `GpuRenderer` 100% alive in the host.
        pub fn prepareForGuestSwap(self: *Self) void {
            // Background work and owners hold the guest's code and contexts.
            self.handle_core.dropTasks();
            self.owners.abortBuild();
            self.owners.disposeAll();
            self.actions.clearRetainingCapacity();
            self.action_owner.clearRetainingCapacity();
            self.canvases.clearRetainingCapacity();
            // Bytes embedded in the old guest go away with it.
            self.images.forgetStatic();
            self.canvas_host.forgetGuest();
            self.virtual_host.resetForHmr();
            self.host.tree.detachReactiveAndHandlers();
            self.scheduler.resetForHmr(self.graph);
            self.scopes.resetForHmr();
            self.graph.resetForHmr();
            self.drag = .{};
            self.active_slider = ui.ids.MountId.invalid();
            self.external_textures = null;
        }

        /// Re-attach root structural scope and reconcile the newly loaded guest's
        /// `view()` against the preserved `MountTree` (preserving keyed `MountId`s,
        /// scroll offsets, `TextField` buffers/selections, focus, and springs).
        pub fn finishGuestSwap(self: *Self) !void {
            if (self.owns_graph) self.graph.setErrorHandler(self, onGraphError);
            _ = try self.scheduler.ensureScope(self.graph, self.host.tree.root_id, true, null, null);
            try self.rebuildAndCommit();
            self.needs_paint = true;
        }

        /// Prepare an infallible action-map swap for `owner` BEFORE mutating the
        /// live tree (prevents half-cleared action maps on OOM).
        pub fn prepareScopeActionSwap(self: *Self, owner: ui.ids.MountId, rctx: *const RecorderCtx) !void {
            self.reusable_to_remove.clearRetainingCapacity();
            var it = self.actions.keyIterator();
            while (it.next()) |kp| {
                const act_owner = self.action_owner.get(kp.mount) orelse ui.ids.MountId.invalid();
                if (act_owner.eql(owner) or !self.host.tree.isAlive(kp.mount)) {
                    try self.reusable_to_remove.append(self.allocator, kp.*);
                }
            }
            const add_count: u32 = @intCast(rctx.pending.count());
            if (add_count > 0) {
                try self.actions.ensureUnusedCapacity(self.allocator, add_count);
                try self.action_owner.ensureUnusedCapacity(self.allocator, add_count);
            }
        }

        pub fn applyPreparedScopeActions(self: *Self, owner: ui.ids.MountId, rctx: *const RecorderCtx) void {
            for (self.reusable_to_remove.items) |k| {
                _ = self.actions.remove(k);
                _ = self.action_owner.remove(k.mount);
            }
            core.table.tidy(&self.actions);
            core.table.tidy(&self.action_owner);
            var pit = rctx.pending.iterator();
            while (pit.next()) |entry| {
                const pk = entry.key_ptr.*;
                if (self.staged_to_mount.get(pk.node_index)) |m| {
                    self.actions.putAssumeCapacity(.{ .mount = m, .event = pk.event }, entry.value_ptr.*);
                    self.action_owner.putAssumeCapacity(m, owner);
                }
            }
        }

        /// Rebuild ONLY one dirty child `v.scope(...)` without rerunning root or
        /// unrelated sibling scopes. Pre-reserves all swap maps before commit.
        fn rebuildChildScope(self: *Self, anchor: ui.ids.MountId) !void {
            var diag: ui.errors.Diagnostic = .{};
            self.rebuildChildScopeWith(anchor, &diag) catch |err| {
                self.reportFailure(err, &diag);
                return err;
            };
        }

        fn rebuildChildScopeWith(self: *Self, anchor: ui.ids.MountId, diag: *ui.errors.Diagnostic) !void {
            const sc_ptr = self.scheduler.findByAnchorMut(anchor) orelse return;
            const build_fn = sc_ptr.build_fn orelse return;
            const ctx = sc_ptr.ctx;

            var rctx: RecorderCtx = .{ .alloc = self.allocator };
            defer rctx.pending.deinit(self.allocator);
            self.host.reconciler.diagnostic.clear();
            self.graph.diagnostic.clear();
            if (debug.rebuilds) self.noteRebuild(anchor, self.changedRead(sc_ptr.reads.items));

            self.host.staged.base_path = if (self.host.tree.getPropsConst(anchor)) |np| np.path else ui.widget.root_path;
            try self.host.staged.begin(self.host.reconciler.nextEpoch());
            errdefer self.host.staged.end();
            self.owners.beginBuild();
            errdefer self.owners.abortBuild();
            self.commands.beginBuild();
            errdefer self.commands.abortBuild();

            self.stats.scope_builder_runs += 1;
            {
                const build_phase = reactive.phase.Guard.enter(&self.graph.phase, .build);
                defer build_phase.exit();
                build_fn(ctx, &self.host.staged, self.graph, @ptrCast(diag), 0, &rctx, RecorderCtx.record) catch |err| {
                    sc_ptr.failed_commits += 1;
                    self.last_rebuild_error = err;
                    return err;
                };
            }
            self.host.staged.end();

            try self.staged_to_mount.ensureTotalCapacity(self.allocator, @intCast(self.host.staged.nodes.items.len));
            try self.prepareScopeActionSwap(anchor, &rctx);

            self.host.reconciler.commitSubtreeInto(&self.host.tree, anchor, &self.host.staged) catch |err| {
                sc_ptr.failed_commits += 1;
                self.stats.failed_commits += 1;
                self.last_rebuild_error = err;
                return err;
            };

            self.staged_to_mount.clearRetainingCapacity();
            for (self.host.reconciler.mounted_pairs.items) |p| {
                self.staged_to_mount.putAssumeCapacity(p.staged_index, p.mount);
            }

            // Capture stale drag before stripping old owner's action.
            if (self.drag.mount.isValid()) {
                const still_valid = self.host.tree.isAlive(self.drag.mount) and
                    self.host.tree.keyOf(self.drag.mount).eql(self.drag.item_key);
                if (!still_valid) try self.cancelActiveDrag();
            }

            // Infallible action swap (capacity already reserved!).
            self.applyPreparedScopeActions(anchor, &rctx);

            if (self.scheduler.findByAnchorMut(anchor)) |refreshed| {
                try self.scheduler.commitReads(self.graph, refreshed, self.host.staged.reads.items);
                refreshed.build_runs += 1;
                refreshed.commits += 1;
            }
            try self.registerStagedScopesAndVirtualLists(&self.host.staged, anchor);
            try self.sanitizeAfterTopologyChange();
            self.syncPortalRecords();
            self.owners.commitBuild(&OwnerMounts{ .rt = self, .root = anchor });
            try self.commands.commitBuild(&OwnerMounts{ .rt = self, .root = anchor });
            self.stats.commits += 1;
            self.needs_paint = true;
            self.diagnostic_len = 0;
        }

        /// Before a build the app asked for: an app that can tell whether
        /// its view returns what it did is asked, and the build is left out
        /// when it does. The rows of lists and grids come from the app's data
        /// and not from the view, so they are built again all the same.
        fn viewUnchanged(self: *Self) !bool {
            if (!@hasDecl(App, "viewUnchanged")) return false;
            if (self.scheduler.rootScopeMut()) |rs| if (rs.dirty) return false;
            if (@hasDecl(App, "onBeforeView")) try self.app.onBeforeView(self);
            self.before_view_done = true;
            const unchanged = self.app.viewUnchanged() catch |err| {
                // The build that follows finds the same and reports it.
                log.debug("a view to compare failed: {s}", .{@errorName(err)});
                return false;
            };
            if (!unchanged) return false;
            self.before_view_done = false;
            self.needs_rebuild = false;
            self.stats.views_reused += 1;
            for (self.virtual_host.lists.items) |*vl| vl.dirty = true;
            for (self.virtual_host.grids.items) |*g| g.dirty = true;
            if (self.virtual_host.lists.items.len > 0) try self.syncVirtualListsWith(false);
            if (self.virtual_host.grids.items.len > 0) try virtual_host_mod.syncGrids(self);
            return true;
        }

        fn flushDirtyScopes(self: *Self) !void {
            if (@hasDecl(App, "consumeNeedsRebuild") and self.app.consumeNeedsRebuild()) {
                self.needs_rebuild = true;
            }
            const by_widgets = self.widgets.changed;
            if (self.widgets.changed) self.needs_rebuild = true;
            if (self.needs_rebuild or (self.scheduler.rootScopeMut() != null and self.scheduler.rootScopeMut().?.dirty)) {
                if (debug.rebuilds) self.noteRebuild(null, if (self.widgets.changed)
                    "a widget's own state changed"
                else if (self.needs_rebuild)
                    "a rebuild was asked for"
                else
                    self.changedRead(self.scheduler.rootScopeMut().?.reads.items));
                const reason: inspector_host.RebuildReason = if (by_widgets) .widget_state else if (self.needs_rebuild) .app_request else .root_read;
                if (reason == .app_request and try self.viewUnchanged()) return;
                self.inspector.noteRebuild(reason, self.host.tree.root_id, self.host.frame_number);
                try self.rebuildAndCommit();
                return;
            }
            // Collect dirty non-root anchors into reusable buffer (scopes array may reallocate).
            self.reusable_dirty_anchors.clearRetainingCapacity();
            for (self.scheduler.scopes.items) |sc| {
                if (!sc.is_root and sc.dirty and self.host.tree.isAlive(sc.anchor)) {
                    try self.reusable_dirty_anchors.append(self.allocator, sc.anchor);
                }
            }
            for (self.reusable_dirty_anchors.items) |anchor| {
                if (!self.host.tree.isAlive(anchor)) continue;
                self.inspector.noteRebuild(.scope_read, anchor, self.host.frame_number);
                try self.rebuildChildScope(anchor);
            }
        }

        /// Realize ONLY the visible + overscan window for each `v.virtualListItems`,
        /// apply reveal requests by stable index/identity without snapping back on
        /// ordinary wheel scroll, and flip `HotNode.flag_selected` narrowly with
        /// zero parent-scope rebuild or unchanged-row text reshape!
        pub fn syncVirtualLists(self: *Self) !void {
            return self.syncVirtualListsWith(true);
        }

        /// With `tell` false the app is not told which rows are in sight:
        /// that waits for the frame, as it can start a build of its own.
        fn syncVirtualListsWith(self: *Self, comptime tell: bool) !void {
            var i: usize = 0;
            while (i < self.virtual_host.lists.items.len) : (i += 1) {
                var vl = &self.virtual_host.lists.items[i];
                if (!self.host.tree.isAlive(vl.mount)) continue;

                const view_h = virtual_host_mod.constrainedViewHeight(&self.host.tree, vl.mount, self.host.viewport.height);
                const insets = virtual_host_mod.readPaddingInsets(&self.host.tree, vl.mount);
                const inner_h = @max(1.0, view_h - insets.top - insets.bottom);
                const fh_opt = if (vl.has_variable_heights) self.virtual_host.fenwicks.getPtr(vl.mount) else null;
                const total_h: f32 = if (fh_opt) |fh|
                    @floatCast(fh.totalHeight() + insets.top + insets.bottom)
                else
                    @as(f32, @floatFromInt(vl.item_count)) * vl.row_height + insets.top + insets.bottom;
                if (self.scroll.virtual_totals.getPtr(vl.mount)) |existing_t| {
                    existing_t.* = total_h;
                } else {
                    try self.scroll.virtual_totals.put(self.allocator, vl.mount, total_h);
                }

                const eff = virtual_host_mod.VirtualHost.resolveSelectionAndReveal(self.graph, vl);
                const max_s = @max(0.0, total_h - view_h);
                // A list that follows its end stays there as it grows.
                const raw_scroll_y = if (virtual_host_mod.following(vl, self.scroll.getOffset(vl.mount))) max_s else self.scroll.getOffset(vl.mount);
                var scroll_y = std.math.clamp(raw_scroll_y, 0.0, max_s);
                if (@abs(scroll_y - self.scroll.getOffset(vl.mount)) > 0.01) {
                    if (self.scroll.offsets.getPtr(vl.mount)) |op| {
                        op.* = scroll_y;
                    } else {
                        try self.scroll.offsets.put(self.allocator, vl.mount, scroll_y);
                    }
                    self.needs_paint = true;
                }

                const need_reveal = (eff.reveal_seq != vl.last_reveal_seq and eff.active_index != null) or
                    (vl.reveal_on_resize and vl.last_inner_h > 0.0 and @abs(inner_h - vl.last_inner_h) > 0.5 and eff.active_index != null);
                if (need_reveal) {
                    const next_s = if (fh_opt) |fh|
                        virtual_host_mod.revealOffsetForVariableRow(scroll_y, inner_h, fh, eff.active_index.?)
                    else
                        virtual_host_mod.revealOffsetForRow(scroll_y, inner_h, vl.row_height, vl.item_count, eff.active_index.?);
                    if (@abs(next_s - scroll_y) > 0.01) {
                        scroll_y = next_s;
                        if (self.scroll.offsets.getPtr(vl.mount)) |op| {
                            op.* = scroll_y;
                        } else {
                            try self.scroll.offsets.put(self.allocator, vl.mount, scroll_y);
                        }
                        self.scroll.scroll_events += 1;
                        self.stats.scroll_events = self.scroll.scroll_events;
                        self.needs_paint = true;
                    }
                    self.stats.virtual_reveals += 1;
                    self.virtual_host.reveals_applied += 1;
                    vl.last_reveal_seq = eff.reveal_seq;
                } else if (eff.reveal_seq != vl.last_reveal_seq) {
                    vl.last_reveal_seq = eff.reveal_seq;
                }
                vl.last_inner_h = inner_h;

                const range = if (fh_opt) |fh|
                    fh.visibleRange(scroll_y, inner_h, vl.overscan)
                else
                    ui.virtual_list.fixedVisibleRange(
                        vl.item_count,
                        vl.row_height,
                        scroll_y,
                        inner_h,
                        vl.overscan,
                    ) catch continue;

                const need_reconcile = vl.dirty or
                    range.start != vl.last_start or
                    range.end != vl.last_end or
                    vl.item_count != vl.last_item_count;

                if (need_reconcile) {
                    self.reusable_vlist_pending.clearRetainingCapacity();
                    const moved_pending = self.reusable_vlist_pending;
                    self.reusable_vlist_pending = .empty;
                    var rctx: RecorderCtx = .{ .alloc = self.allocator, .pending = moved_pending };
                    defer self.reusable_vlist_pending = rctx.pending;
                    var diag: ui.errors.Diagnostic = .{};

                    self.host.staged.base_path = if (self.host.tree.getPropsConst(vl.mount)) |np| np.path else ui.widget.root_path;
                    try self.host.staged.begin(self.host.reconciler.nextEpoch());
                    errdefer self.host.staged.end();
                    for (range.start..range.end) |row_idx| {
                        const first_node = self.host.staged.nodes.items.len;
                        try vl.build_row_fn(vl.ctx, &self.host.staged, self.graph, @ptrCast(&diag), 0, row_idx, &rctx, RecorderCtx.record);
                        // Screen readers hear "row 5 of 10,000", not "row 5 of 12".
                        if (!vl.estimated) virtual_host_mod.sizeRowNodes(&self.host.staged, first_node, @floatCast(if (fh_opt) |fh| fh.heightAt(row_idx) else vl.row_height));
                        try virtual_host_mod.tagRowNodes(&self.host.staged, first_node, row_idx, vl.item_count);
                        self.stats.virtual_row_builds += 1;
                        self.virtual_host.row_builds += 1;
                    }
                    self.host.staged.end();

                    try self.staged_to_mount.ensureTotalCapacity(self.allocator, @intCast(self.host.staged.nodes.items.len));
                    try self.prepareScopeActionSwap(vl.mount, &rctx);
                    try self.host.reconciler.commitSubtreeInto(&self.host.tree, vl.mount, &self.host.staged);
                    self.staged_to_mount.clearRetainingCapacity();
                    for (self.host.reconciler.mounted_pairs.items) |p| {
                        self.staged_to_mount.putAssumeCapacity(p.staged_index, p.mount);
                    }
                    self.applyPreparedScopeActions(vl.mount, &rctx);
                    try self.registerRows(&self.host.staged);
                    vl.last_start = range.start;
                    vl.last_end = range.end;
                    vl.last_item_count = vl.item_count;
                    vl.dirty = false;
                    // Rows built again as they were change nothing on screen.
                    if (self.treeChanged()) self.needs_paint = true;
                }

                // Narrow selection update (flips flag_selected + .paint dirty only;
                // zero rebuild, zero layout, zero reshape of unchanged rows!).
                // A list without a selection of its own leaves the rows' `selected` alone.
                if ((eff.active_key != null or vl.last_active_key != null) and
                    virtual_host_mod.syncSelectionFlags(&self.host.tree, vl.mount, eff.active_key))
                {
                    self.stats.selection_toggles += 1;
                    self.needs_paint = true;
                }
                vl.last_active_key = eff.active_key;

                if (try self.virtual_host.updateOffsets(&self.host.tree, vl, range.start, range.end, scroll_y, insets.top)) {
                    self.needs_paint = true;
                }
                virtual_host_mod.noteAnchor(&self.virtual_host, vl, scroll_y, max_s, insets.top);
                if (tell) try virtual_host_mod.tellVisible(self, vl, scroll_y, inner_h, insets.top);
            }
        }

        /// Lay out the window right to left or left to right, for nodes with
        /// no `direction` of their own up the tree. Everything that follows it
        /// is laid out and shaped again.
        pub fn setDefaultDirection(self: *Self, dir: ui.props.Direction) void {
            self.host.tree.setDefaultRtl(dir == .rtl);
            self.needs_paint = true;
        }

        /// Scroll a list that builds only what is in sight so that row
        /// `index` shows as `alignment` asks. A list of measured rows aims
        /// again once the row is built and has its height.
        pub fn scrollToIndex(self: *Self, mount: ui.ids.MountId, index: usize, alignment: ui.virtual_list.ScrollAlign) !void {
            for (self.virtual_host.lists.items) |*vl| {
                if (!vl.mount.eql(mount)) continue;
                const insets = virtual_host_mod.readPaddingInsets(&self.host.tree, mount);
                const view_h = virtual_host_mod.constrainedViewHeight(&self.host.tree, mount, self.host.viewport.height);
                const t = virtual_host_mod.offsetForIndex(&self.virtual_host, vl, index, alignment, self.scroll.getOffset(mount), view_h, insets.top, insets.bottom);
                try self.scroll.offsets.put(self.allocator, mount, t);
                self.scroll.scroll_events += 1;
                // A rebuild before the next layout keeps the view on this row.
                const room = virtual_host_mod.contentHeight(&self.virtual_host, vl) + insets.top + insets.bottom - view_h;
                virtual_host_mod.noteAnchor(&self.virtual_host, vl, t, @floatCast(@max(0, room)), insets.top);
                vl.at_end = false;
                if (vl.estimated) vl.scroll_request = .{ .index = index, .alignment = alignment };
                self.needs_paint = true;
                return;
            }
        }

        pub fn scopeStatsByKey(self: *const Self, key: anytype) !?struct { build_runs: u64, commits: u64, failed_commits: u64 } {
            const m = (try self.resolveMountByKey(key)) orelse return null;
            const sc = self.scheduler.findByAnchor(m) orelse return null;
            return .{ .build_runs = sc.build_runs, .commits = sc.commits, .failed_commits = sc.failed_commits };
        }

        pub fn setReduceMotion(self: *Self, enabled: bool) void {
            self.motions.setReduceMotion(enabled);
        }

        /// Resolve a unique live mount by its authored `Key` without exposing
        /// internal slots. Returns `error.AmbiguousKey` when duplicates exist —
        /// use `resolveMountByPath` for scoped/local keys!
        pub fn resolveMountByKey(self: *const Self, key: anytype) !?ui.ids.MountId {
            const target_key = ui.ids.normalizeKey(key);
            var found: ?ui.ids.MountId = null;
            for (self.host.tree.hot.items, 0..) |hn, slot| {
                if (!hn.isAlive()) continue;
                const mid = ui.ids.MountId.init(@intCast(slot), hn.generation);
                if (self.host.tree.keyOf(mid).eql(target_key)) {
                    if (found != null) return error.AmbiguousKey;
                    found = mid;
                }
            }
            return found;
        }

        /// Resolve a mount strictly along a scoped key path (e.g. `.{ .overlay, .title }`),
        /// never guessing globally when duplicate local keys exist across sibling panels.
        pub fn resolveMountByPath(self: *const Self, keys: []const ui.ids.Key) ?ui.ids.MountId {
            var cur = self.host.tree.root_id;
            for (keys) |k| {
                const hn = self.host.tree.resolveConst(cur) orelse return null;
                var child = hn.first_child;
                var matched: ?ui.ids.MountId = null;
                while (child != ui.hot_node.none_slot) {
                    const cn = self.host.tree.hot.items[child];
                    const cm = ui.ids.MountId.init(child, cn.generation);
                    if (self.host.tree.keyOf(cm).eql(k)) {
                        matched = cm;
                        break;
                    }
                    child = cn.next_sibling;
                }
                cur = matched orelse return null;
            }
            return cur;
        }

        pub fn startSpringOn(self: *Self, req: MotionRequest) !bool {
            const mid = (try self.resolveMountByKey(req.key)) orelse return false;
            _ = try self.motions.startSpring(
                motion.ids.TrackKey.init(mid, req.channel, req.user_key),
                req.initial,
                req.target,
                req.params,
                req.priority,
            );
            self.needs_paint = true;
            return true;
        }

        pub fn setViewport(self: *Self, size: core.geometry.Size) void {
            if (!size.eql(self.host.viewport)) {
                self.host.setViewport(size);
                if (@hasDecl(App, "onViewportChanged")) self.app.onViewportChanged(size);
                if (self.hasOpenOverlay()) self.needs_rebuild = true;
                if (self.keyboard_focus_visible and self.host.focus.current().isValid()) {
                    self.pending_reveal_focus = true;
                }
                self.needs_paint = true;
            }
        }

        pub fn discardCandidate(self: *Self) void {
            if (self.candidate_snap) |cand| {
                // Recycle backing buffers exclusively into `recycle_snap` without
                // ever aliasing `displayed_snap`.
                if (self.recycle_snap) |*old_rec| old_rec.deinit();
                self.recycle_snap = cand;
                self.candidate_snap = null;
                self.candidate_w = 0;
                self.candidate_h = 0;
                self.stats.candidates_discarded += 1;
            }
        }

        pub fn candidateMatchesExtent(self: *const Self, width: u32, height: u32) bool {
            return self.candidate_snap != null and self.candidate_w == width and self.candidate_h == height;
        }

        pub fn promoteCandidate(self: *Self) void {
            const cand = self.candidate_snap orelse return;
            if (self.displayed_snap) |old| {
                if (self.recycle_snap) |*old_rec| old_rec.deinit();
                self.recycle_snap = old;
            }
            self.displayed_snap = cand;
            self.candidate_snap = null;
            // Retired canvases' states could only be reached from the scene
            // shown until now.
            self.canvas_host.releaseGraveyard();
            self.candidate_w = 0;
            self.candidate_h = 0;
            self.displayed_frame_seq += 1;
            self.stats.displayed_promotions += 1;
            self.needs_paint = self.looks.moving or self.upload_failed or
                self.input_host.wantsRepick(self);
            self.updatePortalOverlayBoundsFromDisplayed();
        }

        pub fn scrollOffsetOf(self: *const Self, key: anytype) !f32 {
            const mid = (try self.resolveMountByKey(key)) orelse return 0;
            return self.scroll.getOffset(mid);
        }

        pub fn scrollOffsetXOf(self: *const Self, key: anytype) !f32 {
            const mid = (try self.resolveMountByKey(key)) orelse return 0;
            return self.scroll.getOffsetX(mid);
        }

        pub fn maxScrollOf(self: *const Self, key: anytype) !f32 {
            const mid = (try self.resolveMountByKey(key)) orelse return 0;
            return self.scroll.maxScrollFor(&self.host.tree, &self.motions, mid);
        }

        pub fn maxScrollXOf(self: *const Self, key: anytype) !f32 {
            const mid = (try self.resolveMountByKey(key)) orelse return 0;
            return self.scroll.maxScrollXFor(&self.host.tree, &self.motions, mid);
        }

        /// Resolve the desired native mouse cursor shape for the current hover/capture/drag state.
        pub fn cursorShape(self: *Self) ui.props.CursorShape {
            if (self.hasActiveDrag()) return .grabbing;
            if (widgets_mod.edgeCursor(self)) |c| return c;
            const target = if (self.host.input.captured.isValid())
                self.host.input.captured
            else
                self.host.input.hovered;
            if (!target.isValid()) return .default;
            const hn = self.host.tree.resolveConst(target) orelse return .default;
            if (self.host.tree.getPropsConst(target)) |np| {
                for (np.items.items) |prop| {
                    if (prop.tag == .cursor_shape and prop.value == .cursor_val) {
                        return prop.value.cursor_val;
                    }
                }
            }
            const kind = hn.kindId();
            if (kind == .label or kind == .heading) {
                // A hand over a link in rich text, a text cursor over text
                // that can be selected.
                if (text_select.hasLinks(&self.host.tree, target)) {
                    if (self.displayed_snap) |*snap| {
                        if (scene.picking.screenToMountLocal(snap, target, self.pointer.x, self.pointer.y)) |p| {
                            if (text_select.linkAt(self, target, core.geometry.Point.init(@floatCast(p.x), @floatCast(p.y))) != null) return .pointer;
                        }
                    }
                }
                if (text_select.isSelectable(&self.host.tree, target)) return .text;
            }
            if (!hn.isEnabled()) {
                return switch (kind) {
                    .button, .option_row, .checkbox, .toggle_switch, .radio, .slider, .tab, .input, .control => .not_allowed,
                    .panel => if (self.host.tree.getPropsConst(target)) |np| (if (np.actionable) .not_allowed else .default) else .default,
                    else => .default,
                };
            }
            return switch (kind) {
                .input => .text,
                .slider => if (self.host.input.captured.eql(target)) .grabbing else .pointer,
                .button, .option_row, .checkbox, .toggle_switch, .radio, .tab, .control => if (self.isDraggableMount(target)) .grab else .pointer,
                .panel => if (self.host.tree.getPropsConst(target)) |np| (if (np.actionable) .pointer else .default) else .default,
                else => .default,
            };
        }

        pub fn spanInScrollAncestor(self: *const Self, target: ui.ids.MountId, ancestor: ui.ids.MountId) ?input_mod.ScrollSpan {
            return self.scroll.spanInScrollAncestor(&self.host.tree, &self.motions, target, ancestor);
        }

        pub fn isMountVisibleInScrollAncestors(self: *const Self, target: ui.ids.MountId) bool {
            // A row of a list that builds only what is in sight goes by its index.
            if (widgets_mod.rowInView(self, target)) |r| {
                return r.visible and self.scroll.isMountVisibleInScrollAncestors(&self.host.tree, &self.motions, r.list);
            }
            return self.scroll.isMountVisibleInScrollAncestors(&self.host.tree, &self.motions, target);
        }

        pub fn revealMount(self: *Self, target: ui.ids.MountId) !bool {
            // A row of a list that builds only what is in sight goes by its index.
            const in_list = try widgets_mod.revealInList(self, target);
            const outer = if (in_list) |l| l.list else target;
            const moved = try self.scroll.revealMount(&self.host.tree, &self.motions, outer) or (in_list != null and in_list.?.moved);
            self.stats.scroll_events = self.scroll.scroll_events;
            if (moved) self.needs_paint = true;
            return moved;
        }

        pub fn hasActiveDrag(self: *const Self) bool {
            return self.drag.mount.isValid() and self.drag.started;
        }

        pub fn isInputFocused(self: *const Self) bool {
            const cur = self.host.focus.current();
            if (!cur.isValid()) return false;
            const hn = self.host.tree.resolveConst(cur) orelse return false;
            return hn.kindId() == .input and hn.isEnabled();
        }

        /// How much room words take when a canvas draws them.
        pub fn measureText(self: *Self, text: []const u8, options: *const ui.custom_paint.TextOptions) core.geometry.Size {
            return self.canvas_host.measure(&self.text, text, options, self.host.frame_number);
        }

        /// The focused node when it takes typed text itself, as a canvas with
        /// `typing` does.
        fn typingNode(self: *const Self) ?ui.ids.MountId {
            const cur = self.host.focus.current();
            if (!cur.isValid()) return null;
            const hn = self.host.tree.resolveConst(cur) orelse return null;
            if (!hn.isEnabled() or self.host.tree.propOf(cur, .typing_caret) == null) return null;
            return cur;
        }

        /// Whether typed text goes anywhere.
        pub fn takesText(self: *const Self) bool {
            return self.isInputFocused() or self.typingNode() != null;
        }

        /// After a build: see whether the input method has to hear of it.
        pub fn noteTyping(self: *Self) void {
            self.updateImeFocusFlag();
            const mount = self.typingNode() orelse return;
            const state = self.typingState(mount) orelse return;
            var h = std.hash.Wyhash.init(0);
            h.update(std.mem.asBytes(&state.area));
            h.update(std.mem.asBytes(&state.caret));
            h.update(std.mem.asBytes(&.{ state.cursor, state.anchor, @as(u32, @backingInt(state.purpose)) }));
            h.update(state.surrounding);
            const seen = h.final();
            if (seen == self.typing_seen) return;
            self.typing_seen = seen;
            self.ime_area_dirty = true;
        }

        fn typingState(self: *const Self, mount: ui.ids.MountId) ?os.TextInputState {
            const tree = &self.host.tree;
            const caret = (tree.propOf(mount, .typing_caret) orelse return null).f32x4;
            const how = (tree.propOf(mount, .typing_how) orelse return null).f32x4;
            const box = widgets_mod.windowRect(self, mount) orelse tree.resolveConst(mount).?.rect;
            const np = tree.getPropsConst(mount);
            return .{
                .area = .{ .x = box.origin.x, .y = box.origin.y, .width = @max(1, box.size.width), .height = @max(1, box.size.height) },
                .caret = .{ .x = box.origin.x + caret[0], .y = box.origin.y + caret[1], .width = @max(1, caret[2]), .height = @max(1, caret[3]) },
                .purpose = @fromBackingInt(@as(u8, @intFromFloat(how[0]))),
                .surrounding = if (np) |p| (if (p.placeholder_text.isValid()) tree.texts.get(p.placeholder_text) orelse "" else "") else "",
                .cursor = @intFromFloat(how[1]),
                .anchor = @intFromFloat(how[2]),
            };
        }

        /// Send a node that takes text itself what was typed, or what an input
        /// method does.
        fn sendTyping(self: *Self, mount: ui.ids.MountId, event: ui.descriptor.HandlerEvent, value: anytype) !void {
            const action = self.actions.get(.{ .mount = mount, .event = event }) orelse return;
            self.stats.actions_dispatched += 1;
            try self.dispatchPayload(action, value);
            _ = try self.graph.flushBindings();
            self.noteHandled();
        }

        /// Text the keyboard or an input method made, all at once.
        pub fn handleText(self: *Self, text: []const u8) !void {
            if (!std.unicode.utf8ValidateSlice(text)) return;
            if (self.typingNode()) |mount| {
                // Enter, Tab, Backspace and the like are keys, not text.
                if (text.len == 0 or text[0] < 0x20 or text[0] == 0x7f) return;
                return self.sendTyping(mount, .text, text);
            }
            var it = std.unicode.Utf8View.initUnchecked(text).iterator();
            while (it.nextCodepoint()) |cp| try self.handleChar(cp);
        }

        /// Compute the live logical window-space IME caret rectangle and content
        /// purpose for the currently focused `TextField` (SDL3 `SDL_SetTextInputArea`).
        pub fn focusedInputImeOptions(self: *const Self) ?os.TextInputState {
            const cur = self.host.focus.current();
            if (!cur.isValid()) return null;
            if (self.typingNode()) |mount| return self.typingState(mount);
            const hn = self.host.tree.resolveConst(cur) orelse return null;
            if (hn.kindId() != .input or !hn.isEnabled()) return null;

            var origin_x: f32 = hn.rect.origin.x;
            var origin_y: f32 = hn.rect.origin.y;
            var width: f32 = hn.rect.size.width;
            var height: f32 = hn.rect.size.height;
            if (self.displayed_snap) |*snap| {
                for (snap.layers.items) |layer| {
                    if (layer.alive and layer.mount.eql(cur)) {
                        var mutable_tf = snap.transforms;
                        if (mutable_tf.ensureWorld(layer.transform_id)) |tf| {
                            origin_x = @floatCast(tf.world.m[12]);
                            origin_y = @floatCast(tf.world.m[13]);
                            width = layer.width;
                            height = layer.height;
                        } else |_| {}
                        break;
                    }
                }
            }

            var caret_off: f32 = 10.0;
            var caret_y: f32 = 0;
            var caret_h: f32 = height;
            var purpose: os.TextPurpose = .normal;
            var around: @typeInfo(@TypeOf(editing_mod.FieldEntry.surroundingText)).@"fn".return_type.? = .{};
            if (self.fields.getConst(cur)) |entry| {
                around = entry.surroundingText(2000);
                // The candidate window follows the caret's line in a text area.
                const box = entry.caretBox(height);
                caret_off = std.math.clamp(box.x, 0.0, @max(1.0, width));
                if (entry.isMultiline()) {
                    caret_y = std.math.clamp(box.y, 0.0, @max(0.0, height - 1));
                    caret_h = @min(box.height, height - caret_y);
                }
                if (entry.field.password) purpose = .password;
                if (entry.isMultiline()) purpose = .multiline;
            }
            return .{
                .area = .{ .x = origin_x, .y = origin_y, .width = @max(1, width), .height = @max(1, height) },
                .caret = .{ .x = origin_x + caret_off, .y = origin_y + caret_y, .width = 1, .height = @max(1, caret_h) },
                .purpose = purpose,
                .surrounding = around.text,
                .cursor = @intCast(around.caret),
                .anchor = @intCast(around.anchor),
            };
        }

        pub fn isComposing(self: *const Self) bool {
            const cur = self.host.focus.current();
            if (!cur.isValid()) return false;
            if (self.composing_node.eql(cur)) return true;
            const entry = self.fields.getConst(cur) orelse return false;
            return entry.field.composing;
        }

        pub fn hasOpenOverlay(self: *const Self) bool {
            if (self.host.overlays.entries.items.len > 0) return true;
            if (@hasDecl(App, "hasOpenOverlay")) return self.app.hasOpenOverlay();
            return false;
        }

        pub fn fieldTextOf(self: *const Self, key: anytype) !?[]const u8 {
            const m = (try self.resolveMountByKey(key)) orelse return null;
            const entry = self.fields.getConst(m) orelse return null;
            return entry.field.text();
        }

        pub fn fieldPreeditOf(self: *const Self, key: anytype) !?[]const u8 {
            const m = (try self.resolveMountByKey(key)) orelse return null;
            const entry = self.fields.getConst(m) orelse return null;
            return entry.field.preeditText();
        }

        pub fn fieldScrollXOf(self: *const Self, key: anytype) !f32 {
            const m = (try self.resolveMountByKey(key)) orelse return 0;
            const entry = self.fields.getConst(m) orelse return 0;
            return entry.scroll_x;
        }

        pub fn dispatchAction(self: *Self, mount: ui.ids.MountId, event: ui.descriptor.HandlerEvent) !bool {
            // Read before reacting: closing a menu may rebuild what holds it.
            const found = self.actions.get(.{ .mount = mount, .event = event });
            const reacted = try widgets_mod.react(self, mount, event);
            const act = found orelse return reacted;
            self.stats.actions_dispatched += 1;
            try self.deliverAction(act);
            if (self.scheduler.hasDirty()) self.needs_rebuild = false; // scopes handle themselves
            self.noteHandled();
            return true;
        }

        /// Deliver a control's new value inside its action. The HMR host only
        /// holds opaque guest actions, so it forwards the value to the guest.
        pub fn dispatchPayload(self: *Self, act: Action, value: anytype) !void {
            if (comptime @hasDecl(App, "forwardPayload")) return self.runHook(void, App.forwardPayload, .{ &self.app, act, value });
            try self.deliverAction(ui.payload.withPayload(Action, act, value) orelse return error.ActionPayloadMismatch);
        }

        /// Send a rich text's `link` action with the clicked run's link text.
        pub fn activateLink(self: *Self, mount: ui.ids.MountId, link: []const u8) !void {
            const act = self.actions.get(.{ .mount = mount, .event = .activate }) orelse return;
            self.stats.actions_dispatched += 1;
            try self.dispatchPayload(act, link);
            _ = try self.graph.flushBindings();
            if (self.scheduler.hasDirty()) self.needs_rebuild = false;
            self.needs_paint = true;
        }

        pub fn dispatchTextChange(self: *Self, mount: ui.ids.MountId) !void {
            _ = try widgets_mod.react(self, mount, .text_change);
            const act = self.actions.get(.{ .mount = mount, .event = .text_change }) orelse return;
            const entry = self.fields.getConst(mount) orelse return;
            const text: []const u8 = entry.field.text();
            if (self.host.tree.propOf(mount, .color_channel) != null) {
                const c = core.color.Rgba.parseHex(text) orelse return;
                try self.dispatchPayload(act, c);
            } else if (self.isNumberField(mount)) {
                const cfg = self.readSliderConfig(mount);
                const n = std.fmt.parseFloat(f64, std.mem.trim(u8, text, " ")) catch return;
                if (!std.math.isFinite(n)) return;
                try self.dispatchPayload(act, std.math.clamp(n, @as(f64, cfg.min), @as(f64, cfg.max)));
            } else try self.dispatchPayload(act, text);
            _ = try self.graph.flushBindings();
            if (self.scheduler.hasDirty()) self.needs_rebuild = false;
            self.needs_paint = true;
        }

        const SliderConfig = struct {
            value: f32 = 0.0,
            min: f32 = 0.0,
            max: f32 = 1.0,
            step: f32 = 0.05,
        };

        fn readSliderConfig(self: *const Self, mount: ui.ids.MountId) SliderConfig {
            var cfg: SliderConfig = .{};
            if (self.host.tree.getPropsConst(mount)) |np| {
                for (np.items.items) |prop| {
                    switch (prop.tag) {
                        .slider_value => cfg.value = prop.value.f32_val,
                        .slider_min => cfg.min = prop.value.f32_val,
                        .slider_max => cfg.max = prop.value.f32_val,
                        .slider_step => cfg.step = prop.value.f32_val,
                        else => {},
                    }
                }
            }
            return cfg;
        }

        fn quantizeSliderValue(raw: f32, cfg: SliderConfig) f32 {
            var v = std.math.clamp(raw, cfg.min, cfg.max);
            if (cfg.step > 0.0 and std.math.isFinite(cfg.step)) {
                const steps = @round((v - cfg.min) / cfg.step);
                v = std.math.clamp(cfg.min + steps * cfg.step, cfg.min, cfg.max);
            }
            return v;
        }

        fn setSliderValueAndDispatch(self: *Self, mount: ui.ids.MountId, next: f32) !void {
            const cur = self.readSliderConfig(mount).value;
            if (@abs(next - cur) < 1e-6) return;
            if (self.host.tree.getProps(mount)) |np| {
                var found = false;
                for (np.items.items) |*prop| {
                    if (prop.tag == .slider_value) {
                        prop.value = .{ .f32_val = next };
                        found = true;
                        break;
                    }
                }
                if (!found) {
                    try np.items.append(self.allocator, .{ .tag = .slider_value, .value = .{ .f32_val = next } });
                }
                ui.invalidation.markDirty(&self.host.tree, mount, ui.props.PropTag.slider_value.dirtyMask());
            }
            self.needs_paint = true;
            if (self.actions.get(.{ .mount = mount, .event = .value_change })) |act| {
                self.stats.actions_dispatched += 1;
                if (self.host.tree.propOf(mount, .color_channel)) |ch| {
                    const base = (self.host.tree.propOf(mount, .channel_base) orelse return).color;
                    try self.dispatchPayload(act, ui.widgets.withChannel(base, @fromBackingInt(ch.u32_val), next));
                } else try self.dispatchPayload(act, next);
                _ = try self.graph.flushBindings();
                if (self.scheduler.hasDirty()) self.needs_rebuild = false;
            }
        }

        fn updateSliderFromLocalX(self: *Self, mount: ui.ids.MountId, local_x: f32) !void {
            const hn = self.host.tree.resolveConst(mount) orelse return;
            if (!hn.isEnabled()) return;
            const cfg = self.readSliderConfig(mount);
            var look: ui.props.SliderLook = .{};
            if (self.host.tree.propOf(mount, .slider_shape)) |value| look.setShape(value);
            const thumb = look.thumb;
            const track_w = @max(hn.rect.size.width - thumb, 1.0);
            const t = std.math.clamp((local_x - thumb * 0.5) / track_w, 0.0, 1.0);
            const raw = cfg.min + t * (cfg.max - cfg.min);
            try self.setSliderValueAndDispatch(mount, quantizeSliderValue(raw, cfg));
        }

        fn moveTabBarFocus(self: *Self, tab_mount: ui.ids.MountId, code: ui.input_router.KeyCode) bool {
            const hn = self.host.tree.resolveConst(tab_mount) orelse return false;
            if (hn.parent == ui.hot_node.none_slot) return false;
            const pn = self.host.tree.hot.items[hn.parent];
            var siblings: [64]ui.ids.MountId = undefined;
            var count: usize = 0;
            var cur_idx: ?usize = null;
            var scan = pn.first_child;
            while (scan != ui.hot_node.none_slot and count < siblings.len) {
                const cn = self.host.tree.hot.items[scan];
                const cm = ui.ids.MountId.init(scan, cn.generation);
                if (cn.isAlive() and cn.isVisible() and cn.isEnabled() and cn.kindId() == .tab) {
                    if (cm.eql(tab_mount)) cur_idx = count;
                    siblings[count] = cm;
                    count += 1;
                }
                scan = cn.next_sibling;
            }
            if (count <= 1 or cur_idx == null) return false;
            const ci = cur_idx.?;
            const next_idx: usize = switch (code) {
                .arrow_left => if (ci == 0) count - 1 else ci - 1,
                .arrow_right => (ci + 1) % count,
                .home => 0,
                .end => count - 1,
                else => return false,
            };
            _ = self.host.focus.setFocus(&self.host.tree, siblings[next_idx]);
            self.keyboard_focus_visible = true;
            self.needs_paint = true;
            // A tab bar that shows a tab as soon as it is reached (`tabBar`).
            if (self.host.tree.propOf(ui.ids.MountId.init(hn.parent, pn.generation), .roving)) |r| {
                if (ui.widget.Roving.fromInt(r.u32_val).choose) _ = self.dispatchAction(siblings[next_idx], .activate) catch {};
            }
            return true;
        }

        fn isDraggableMount(self: *const Self, mount: ui.ids.MountId) bool {
            const np = self.host.tree.getPropsConst(mount) orelse return false;
            for (np.items.items) |prop| {
                if (prop.tag == .draggable and prop.value == .bool_val) return prop.value.bool_val;
            }
            return false;
        }

        fn mintGestureId(self: *Self) u64 {
            const id = self.next_gesture_id;
            self.next_gesture_id +%= 1;
            if (self.next_gesture_id == 0) self.next_gesture_id = 1;
            return id;
        }

        fn dispatchDragEvent(self: *Self, mount: ui.ids.MountId, ev: input_mod.DragEvent) !void {
            if (!@hasDecl(App, "onDragEvent")) return;
            const act = self.actions.get(.{ .mount = mount, .event = .drag }) orelse
                self.actions.get(.{ .mount = mount, .event = .activate }) orelse return;
            try self.runHook(void, App.onDragEvent, .{ &self.app, act, ev });
            _ = try self.graph.flushBindings();
            self.needs_paint = true;
        }

        fn cancelActiveDrag(self: *Self) !void {
            const was_mount = self.drag.mount;
            const was_started = self.drag.started;
            const was_gid = self.drag.gesture_id;
            self.drag = .{};
            if (!was_mount.isValid()) return;
            self.host.input.releaseCapture();
            self.host.input.press.cancel();
            if (was_started) {
                self.stats.drags_cancelled += 1;
                try self.dispatchDragEvent(was_mount, .{
                    .phase = .cancel,
                    .gesture_id = was_gid,
                    .total_dx = 0,
                    .total_dy = 0,
                    .dx = 0,
                    .dy = 0,
                });
            }
            self.needs_paint = true;
        }

        fn resolveDisplayedHit(self: *Self, pos: core.geometry.Point) ?ui.hit_test.HitResult {
            const snap = if (self.displayed_snap) |*s| s else return null;
            const sh = scene.picking.hitTestSnapshotDetailed(snap, pos.x, pos.y) orelse return null;
            const hn = self.host.tree.resolveConst(sh.mount) orelse return null;
            if (!hn.isVisible() or hn.isExiting()) return null;
            const np = self.host.tree.getPropsConst(sh.mount);
            return .{
                .mount = ui.ids.RoutedMount.init(self.host.tree.namespace, sh.mount),
                .local_point = core.geometry.Point.init(sh.local_point.x, sh.local_point.y),
                .window_rect = hn.rect,
                .actionable = if (np) |p| p.actionable else false,
            };
        }

        pub fn updateImeFocusFlag(self: *Self) void {
            const cur = self.host.focus.current();
            if (!cur.eql(self.last_focus_for_ime)) {
                self.fields.cancelAllPreeditExcept(cur);
                self.typing_seen = 0;
                self.endComposition(cur);
                self.last_focus_for_ime = cur;
                self.ime_state_changed = true;
            }
        }

        /// The focus went elsewhere: what was being made is dropped.
        fn endComposition(self: *Self, focused: ui.ids.MountId) void {
            const mount = self.composing_node;
            if (!mount.isValid() or mount.eql(focused)) return;
            self.composing_node = ui.ids.MountId.invalid();
            if (!self.host.tree.isAlive(mount)) return;
            self.sendTyping(mount, .compose, ui.node_input.Composition{}) catch |err| {
                std.log.scoped(.zer0).err("ending a composition: {s}", .{@errorName(err)});
            };
        }

        pub fn handlePointerLeave(self: *Self) void {
            const prev = self.host.input.hovered;
            widgets_mod.hideTip(self);
            self.input_host.pointerLeft(self) catch {};
            if (self.host.input.onPointerLeave()) {
                if (prev.isValid()) _ = self.dispatchAction(prev, .pointer_leave) catch {};
                self.needs_paint = true;
            }
        }

        pub fn handleChar(self: *Self, codepoint: u21) !void {
            const focused = self.host.focus.current();
            if (!focused.isValid()) return;
            if (try self.fields.handleChar(&self.host.tree, focused, codepoint)) {
                try self.dispatchTextChange(focused);
                self.ime_area_dirty = true;
                self.needs_paint = true;
            } else if (!self.isInputFocused() and codepoint != ' ') {
                _ = try widgets_mod.typeahead(self, focused, codepoint);
            }
        }

        fn isNumberField(self: *const Self, mount: ui.ids.MountId) bool {
            return self.host.tree.propOf(mount, .slider_step) != null;
        }

        pub fn handlePreeditReset(self: *Self) void {
            const focused = self.host.focus.current();
            if (!focused.isValid()) return;
            self.fields.handlePreeditReset(focused);
            self.needs_paint = true;
        }

        pub fn handlePreeditChar(self: *Self, codepoint: u21) !void {
            const focused = self.host.focus.current();
            if (!focused.isValid()) return;
            try self.fields.handlePreeditChar(&self.host.tree, focused, codepoint);
            self.needs_paint = true;
        }

        pub fn handlePreeditCursor(self: *Self, cursor: [2]u16) void {
            const focused = self.host.focus.current();
            if (!focused.isValid()) return;
            self.fields.handlePreeditCursor(focused, cursor);
            self.needs_paint = true;
        }

        /// Replace the whole input-method composition. An empty string ends it.
        pub fn handlePreeditText(self: *Self, text: []const u8, cursor: [2]u16) !void {
            const focused = self.host.focus.current();
            if (!focused.isValid()) return;
            if (self.typingNode()) |mount| {
                if (text.len == 0 and !self.composing_node.isValid()) return;
                self.composing_node = if (text.len > 0) mount else ui.ids.MountId.invalid();
                return self.sendTyping(mount, .compose, ui.node_input.Composition{
                    .text = text,
                    .from = @min(cursor[0], text.len),
                    .to = @min(cursor[1], text.len),
                });
            }
            if (text.len == 0) {
                self.fields.handlePreeditReset(focused);
            } else {
                try self.fields.setPreeditText(&self.host.tree, focused, text);
                self.fields.handlePreeditCursor(focused, cursor);
            }
            self.needs_paint = true;
        }

        /// The input method asked to remove text around the caret.
        pub fn handleDeleteSurrounding(self: *Self, ev: os.Event.DeleteSurrounding) !void {
            const focused = self.host.focus.current();
            if (!focused.isValid()) return;
            if (self.typingNode()) |mount| return self.sendTyping(mount, .text_delete, ui.node_input.TextDelete{
                .before = ev.before,
                .after = ev.after,
            });
            if (try self.fields.deleteSurrounding(&self.host.tree, focused, ev.before, ev.after)) {
                try self.dispatchTextChange(focused);
                self.ime_area_dirty = true;
                self.needs_paint = true;
            }
        }

        pub fn handlePasteText(self: *Self, text: []const u8) !void {
            const focused = self.host.focus.current();
            if (!focused.isValid()) return;
            if (try self.fields.pasteText(&self.host.tree, focused, text)) {
                try self.dispatchTextChange(focused);
                self.ime_area_dirty = true;
                self.needs_paint = true;
            }
        }

        pub fn handleOsDrop(self: *Self, ev: OsDropEvent) !void {
            if (@hasDecl(App, "onDropEvent")) {
                try self.runHook(void, App.onDropEvent, .{ &self.app, ev });
                _ = try self.graph.flushBindings();
                self.needs_paint = true;
                return;
            }
            if (ev == .text and self.isInputFocused()) {
                try self.handlePasteText(ev.text);
            }
        }

        /// The user asked to close the window. `App.onCloseRequested` returns
        /// false to keep it open, for instance to ask about unsaved work.
        pub fn handleCloseRequested(self: *Self) !bool {
            if (!@hasDecl(App, "onCloseRequested")) return true;
            const close = try self.runHook(bool, App.onCloseRequested, .{&self.app});
            _ = try self.graph.flushBindings();
            self.needs_paint = true;
            return close;
        }

        /// A drag out of the window ended, see `os.Window.startDrag`.
        pub fn handleDragFinished(self: *Self, action: os.DragAction) !void {
            if (@hasDecl(App, "onDragFinished")) {
                try self.runHook(void, App.onDragFinished, .{ &self.app, action });
                _ = try self.graph.flushBindings();
                self.needs_paint = true;
            }
        }

        pub fn handleTouch(self: *Self, ev: TouchEvent) !void {
            if (@hasDecl(App, "onTouchEvent")) {
                try self.runHook(void, App.onTouchEvent, .{ &self.app, ev });
                _ = try self.graph.flushBindings();
                self.needs_paint = true;
            }
        }

        pub fn handlePen(self: *Self, ev: os.PenEvent) !void {
            if (@hasDecl(App, "onPenEvent")) {
                try self.runHook(void, App.onPenEvent, .{ &self.app, ev });
                _ = try self.graph.flushBindings();
                self.needs_paint = true;
            }
        }

        pub fn handleGesture(self: *Self, ev: GestureEvent) !void {
            if (@hasDecl(App, "onGestureEvent")) {
                try self.runHook(void, App.onGestureEvent, .{ &self.app, ev });
                _ = try self.graph.flushBindings();
                self.needs_paint = true;
            }
        }

        pub fn handleSystemThemeChanged(self: *Self, theme: os.Theme) !void {
            if (@hasDecl(App, "onSystemThemeChanged")) {
                try self.runHook(void, App.onSystemThemeChanged, .{ &self.app, theme });
                _ = try self.graph.flushBindings();
                self.needs_paint = true;
            }
        }

        /// The desktop's theme, accent colour, contrast or motion preference
        /// changed. Motion follows the desktop unless `always_reduce` is set.
        pub fn handleAppearanceChanged(self: *Self, appearance: os.Appearance, always_reduce: bool) !void {
            self.setReduceMotion(always_reduce or appearance.reduce_motion);
            if (self.w9.theme.takeAppearance(appearance)) try widgets_mod.applyTheme(self);
            if (@hasDecl(App, "onAppearanceChanged")) {
                try self.runHook(void, App.onAppearanceChanged, .{ &self.app, appearance });
                _ = try self.graph.flushBindings();
                self.needs_paint = true;
            }
        }

        pub fn handleClipboardChanged(self: *Self, update: os.ClipboardTarget) !void {
            if (@hasDecl(App, "onClipboardChanged")) {
                try self.runHook(void, App.onClipboardChanged, .{ &self.app, update });
                _ = try self.graph.flushBindings();
                self.needs_paint = true;
            }
        }

        pub fn handleDisplayEvent(self: *Self, event: os.Event) !void {
            if (@hasDecl(App, "onDisplayEvent")) {
                try self.runHook(void, App.onDisplayEvent, .{ &self.app, event });
                _ = try self.graph.flushBindings();
                self.needs_paint = true;
            }
        }

        /// Text and pictures inside a control are part of it: a press on them is
        /// one on the control.
        /// What the pointer at `pos` is over, as `handlePointer` would route it:
        /// nothing behind a modal surface, and the control around text in it.
        pub fn hoverTargetAt(self: *Self, pos: core.geometry.Point) ui.ids.MountId {
            const hit = self.resolveDisplayedHit(pos) orelse return ui.ids.MountId.invalid();
            if (widgets_mod.blockedByModal(self, hit.mount.id)) return ui.ids.MountId.invalid();
            return self.controlAround(hit, pos).mount.id;
        }

        fn controlAround(self: *Self, hit: ui.hit_test.HitResult, at: core.geometry.Point) ui.hit_test.HitResult {
            const tree = &self.host.tree;
            const start = tree.resolveConst(hit.mount.id) orelse return hit;
            switch (start.kindId()) {
                .label, .heading, .number, .icon, .image, .badge, .divider, .progress, .spacer, .row, .column, .panel => {},
                else => return hit,
            }
            var m = hit.mount.id;
            while (tree.resolveConst(m)) |hn| {
                if (if (tree.getPropsConst(m)) |np| np.actionable else false) {
                    if (m.eql(hit.mount.id)) return hit;
                    var out = hit;
                    out.mount.id = m;
                    const p = scene.picking.screenToMountLocal(&self.displayed_snap.?, m, at.x, at.y) orelse return hit;
                    out.local_point = .init(p.x, p.y);
                    return out;
                }
                if ((hn.flags & ui.hot_node.HotNode.flag_portal) != 0 or hn.parent == ui.hot_node.none_slot) break;
                m = ui.ids.MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
            }
            return hit;
        }

        pub fn handlePointer(self: *Self, ev: ui.input_router.PointerEvent) !void {
            const prev_hover = self.host.input.hovered;
            const prev_cap = self.host.input.captured;
            const prev_focus = self.host.focus.current();
            if (ev.kind == .down) self.keyboard_focus_visible = false;
            // A pick made because content moved is not the person using the mouse.
            if (!self.input_host.synthetic) self.last_input_key = false;
            widgets_mod.pointerEvent(self, ev);
            self.pointer = ev.position;
            if (ev.kind == .down or ev.kind == .wheel) widgets_mod.hideTip(self);
            if (self.displayed_snap == null) return;
            if (ev.kind == .cancel) try self.cancelActiveDrag();

            var resolved: ?ui.hit_test.HitResult = if (!ev.in_window and ev.kind == .up)
                null
            else
                self.resolveDisplayedHit(ev.position);
            if (resolved) |hit| if (widgets_mod.blockedByModal(self, hit.mount.id)) {
                resolved = null;
            };
            const raw_hit = if (resolved) |r| r.mount.id else ui.ids.MountId.invalid();
            if (resolved) |hit| resolved = self.controlAround(hit, ev.position);
            // Scroll bars, finger scrolling and nodes' own handlers come first.
            if (try self.input_host.pointerFirst(self, ev, raw_hit, if (resolved) |r| r.mount.id else ui.ids.MountId.invalid())) return;
            const cap_local: ?core.geometry.Point = if (self.host.input.captured.isValid()) blk: {
                const pt = scene.picking.screenToMountLocal(&self.displayed_snap.?, self.host.input.captured, ev.position.x, ev.position.y) orelse break :blk null;
                break :blk core.geometry.Point.init(pt.x, pt.y);
            } else null;

            // An item of a drop zone being dragged owns the pointer.
            if (ev.kind == .move and try widgets_mod.dragMove(self, ev.position)) return;
            if (ev.kind == .up and try widgets_mod.dragRelease(self)) return;
            if (ev.kind == .cancel) _ = try widgets_mod.dragCancel(self);
            if (self.divider.mount.isValid()) {
                if (ev.kind == .up or ev.kind == .cancel or !self.host.tree.isAlive(self.divider.mount)) {
                    self.divider = .{};
                } else if (ev.kind == .move) return widgets_mod.dragTo(self, ev.position);
            }
            // A `drag` container that the pointer is moving owns it.
            if (ev.kind == .move and try self.motion_host.pointerMove(self, ev)) return;
            if ((ev.kind == .up or ev.kind == .cancel) and try self.motion_host.pointerUp(self, ev, ev.kind == .cancel)) return;
            const out = self.host.input.handlePointerResolved(
                &self.host.tree,
                &self.host.overlays,
                &self.host.focus,
                ev,
                resolved,
                cap_local,
            );
            if (!prev_hover.eql(self.host.input.hovered) or
                !prev_cap.eql(self.host.input.captured) or
                !prev_focus.eql(self.host.focus.current()))
            {
                self.needs_paint = true;
            }
            self.updateImeFocusFlag();

            if (out.overlay_dismissed.isValid()) {
                const closed = self.host.overlays.closed[0..self.host.overlays.closed_len];
                for (closed) |entry| {
                    _ = try self.dispatchAction(entry.mount, .dismiss);
                    for (self.portal_records.items) |rec| {
                        if (!rec.mount.eql(entry.mount)) continue;
                        if (rec.opener_focus.isValid() and self.host.tree.isAlive(rec.opener_focus)) {
                            _ = self.host.focus.setFocus(&self.host.tree, rec.opener_focus);
                        }
                        break;
                    }
                }
                return;
            }

            switch (ev.kind) {
                .down => {
                    if (out.aux_button >= ui.input_router.PointerButton.back) {
                        if (@hasDecl(App, "onAuxButton")) {
                            _ = try self.runHook(void, App.onAuxButton, .{ &self.app, out.aux_button, true });
                            _ = try self.graph.flushBindings();
                            self.needs_paint = true;
                        }
                        return;
                    }
                    self.active_slider = ui.ids.MountId.invalid();
                    // The window's frame drawn by the view: edges, drag regions.
                    if (try widgets_mod.chromePress(self, out.hit, ev)) return;
                    // A press selects in a selectable label, or clears its selection.
                    if (try text_select.pointerDown(self, if (out.captured) out.captured_target else out.hit, out.local_point, out.clicks, ev.shift)) {
                        self.drag = .{};
                    }
                    if (out.captured and self.host.tree.resolveConst(out.captured_target) != null) {
                        widgets_mod.dragPress(self, out.captured_target, ev.position);
                        const cap_kind = self.host.tree.resolveConst(out.captured_target).?.kindId();
                        if (try widgets_mod.dragStart(self, out.captured_target, ev.position)) {
                            self.drag = .{};
                        } else if (cap_kind == .input) {
                            _ = try self.fields.handlePointerDownAt(&self.host.tree, out.captured_target, out.local_point.x, out.local_point.y, ev.shift, out.clicks);
                            self.ime_area_dirty = true;
                            self.needs_paint = true;
                            self.drag = .{};
                        } else if (cap_kind == .slider) {
                            self.active_slider = out.captured_target;
                            self.drag = .{};
                            try self.updateSliderFromLocalX(out.captured_target, out.local_point.x);
                        } else if (self.isDraggableMount(out.captured_target)) {
                            self.drag = .{
                                .mount = out.captured_target,
                                .item_key = self.host.tree.keyOf(out.captured_target),
                                .press_pos = ev.position,
                                .last_pos = ev.position,
                            };
                        } else {
                            self.drag = .{};
                        }
                        if (!self.drag.mount.isValid() and !self.active_slider.isValid() and !self.divider.mount.isValid() and cap_kind != .input) {
                            self.motion_host.pointerDown(self, out.hit, ev);
                        }
                    } else {
                        self.drag = .{};
                    }
                },
                .move => {
                    if (out.hover_left.isValid()) {
                        _ = try self.dispatchAction(out.hover_left, .pointer_leave);
                    }
                    if (out.hover_entered.isValid()) {
                        _ = try self.dispatchAction(out.hover_entered, .pointer_enter);
                    }
                    // Menus follow the pointer only when it really moves, so
                    // one opening under a still pointer keeps the keyboard's item.
                    if ((out.hover_left.isValid() or out.hover_entered.isValid()) and !self.input_host.synthetic) {
                        try widgets_mod.hoverChanged(self, self.host.input.hovered);
                    }
                    if (self.active_slider.isValid() and self.host.input.captured.eql(self.active_slider)) {
                        try self.updateSliderFromLocalX(self.active_slider, out.local_point.x);
                    }
                    if (self.host.input.captured.isValid() and self.fields.handlePointerMoveAt(self.host.input.captured, out.local_point.x, out.local_point.y)) {
                        self.needs_paint = true;
                    }
                    _ = text_select.pointerMove(self, out.local_point);
                    if (self.drag.mount.isValid()) {
                        const valid = self.host.input.captured.eql(self.drag.mount) and
                            self.host.tree.isAlive(self.drag.mount) and
                            self.host.tree.keyOf(self.drag.mount).eql(self.drag.item_key);
                        if (!valid) {
                            try self.cancelActiveDrag();
                        } else {
                            if (!self.drag.started) {
                                const ddx = ev.position.x - self.drag.press_pos.x;
                                const ddy = ev.position.y - self.drag.press_pos.y;
                                if (@sqrt(ddx * ddx + ddy * ddy) >= input_mod.DragState.threshold_px) {
                                    self.drag.gesture_id = self.mintGestureId();
                                    self.drag.started = true;
                                    self.motion_host.trackButtonDrag(true, self.drag.press_pos, ev.timestamp_ns);
                                    self.stats.drags_started += 1;
                                    try self.dispatchDragEvent(self.drag.mount, .{
                                        .phase = .begin,
                                        .gesture_id = self.drag.gesture_id,
                                        .total_dx = 0,
                                        .total_dy = 0,
                                        .dx = 0,
                                        .dy = 0,
                                    });
                                }
                            }
                            if (self.drag.started) {
                                const dx = ev.position.x - self.drag.last_pos.x;
                                const dy = ev.position.y - self.drag.last_pos.y;
                                const total_dx = ev.position.x - self.drag.press_pos.x;
                                const total_dy = ev.position.y - self.drag.press_pos.y;
                                self.drag.last_pos = ev.position;
                                self.motion_host.trackButtonDrag(false, ev.position, ev.timestamp_ns);
                                const vel = self.motion_host.buttonVelocity();
                                if (dx != 0 or dy != 0) {
                                    try self.dispatchDragEvent(self.drag.mount, .{
                                        .phase = .update,
                                        .gesture_id = self.drag.gesture_id,
                                        .total_dx = total_dx,
                                        .total_dy = total_dy,
                                        .dx = dx,
                                        .dy = dy,
                                        .velocity_x = vel[0],
                                        .velocity_y = vel[1],
                                    });
                                }
                            }
                        }
                    }
                },
                .up => {
                    if (out.aux_button >= ui.input_router.PointerButton.back) {
                        if (@hasDecl(App, "onAuxButton")) {
                            _ = try self.runHook(void, App.onAuxButton, .{ &self.app, out.aux_button, false });
                            _ = try self.graph.flushBindings();
                            self.needs_paint = true;
                        }
                        return;
                    }
                    self.active_slider = ui.ids.MountId.invalid();
                    if (out.secondary_activated.isValid()) {
                        // A right click on a label is one on the row around it.
                        var on = out.secondary_activated;
                        while (!try self.dispatchAction(on, .secondary_activate)) {
                            const hn = self.host.tree.resolveConst(on) orelse break;
                            if (hn.parent == ui.hot_node.none_slot or (hn.flags & ui.hot_node.HotNode.flag_portal) != 0) break;
                            on = ui.ids.MountId.init(hn.parent, self.host.tree.hot.items[hn.parent].generation);
                        }
                        return;
                    }
                    if (out.middle_activated.isValid()) {
                        if (self.host.tree.resolveConst(out.middle_activated)) |mhn| {
                            if (mhn.kindId() == .input and mhn.isEnabled()) {
                                _ = self.fields.requestPrimaryPaste();
                                return;
                            }
                        }
                        if (@hasDecl(App, "onMiddleClick")) {
                            _ = try self.runHook(void, App.onMiddleClick, .{ &self.app, out.middle_activated });
                            _ = try self.graph.flushBindings();
                            self.needs_paint = true;
                        }
                        return;
                    }
                    if (out.captured_target.isValid()) {
                        self.fields.handlePointerUp(out.captured_target);
                    }
                    text_select.pointerUp(self);
                    var suppress_click = false;
                    if (self.drag.mount.isValid()) {
                        const was_started = self.drag.started;
                        const was_mount = self.drag.mount;
                        const was_key = self.drag.item_key;
                        const was_gid = self.drag.gesture_id;
                        const total_dx = self.drag.last_pos.x - self.drag.press_pos.x;
                        const total_dy = self.drag.last_pos.y - self.drag.press_pos.y;
                        self.drag = .{};
                        if (was_started) {
                            suppress_click = true;
                            if (self.host.tree.isAlive(was_mount) and self.host.tree.keyOf(was_mount).eql(was_key)) {
                                self.stats.drags_committed += 1;
                                const vel = self.motion_host.buttonVelocity();
                                try self.dispatchDragEvent(was_mount, .{
                                    .phase = .commit,
                                    .gesture_id = was_gid,
                                    .total_dx = total_dx,
                                    .total_dy = total_dy,
                                    .dx = 0,
                                    .dy = 0,
                                    .velocity_x = vel[0],
                                    .velocity_y = vel[1],
                                });
                            }
                        }
                    }
                    if (!suppress_click and out.activated.isValid() and text_select.hasLinks(&self.host.tree, out.activated)) {
                        // In rich text only a link reacts, with its own text.
                        if (text_select.linkAt(self, out.activated, out.local_point)) |link| try self.activateLink(out.activated, link);
                    } else if (!suppress_click and out.activated.isValid()) {
                        _ = try self.dispatchAction(out.activated, .activate);
                    }
                },
                .wheel => {
                    // A text area under the pointer scrolls before the page.
                    if (self.fields.scrollBy(out.hit, ev.wheel_dx * 40.0, ev.wheel_dy * 40.0) or try self.motion_host.wheel(self, out.hit, ev)) {
                        self.needs_paint = true;
                        return;
                    }
                    if (try self.input_host.smoothWheel(self, out.hit, ev)) return;
                    var consumed_y: f32 = 0;
                    if (ev.wheel_dy != 0) {
                        consumed_y = try self.scroll.scrollChainFrom(&self.host.tree, &self.motions, out.hit, ev.wheel_dy * 40.0);
                    }
                    if (ev.wheel_dx != 0) {
                        _ = try self.scroll.scrollChainXFrom(&self.host.tree, &self.motions, out.hit, ev.wheel_dx * 40.0);
                    } else if (ev.wheel_dy != 0 and @abs(consumed_y) < 0.001) {
                        // Convenience: mouse wheel over a horizontal-only `.scroll` container scrolls it on X.
                        if (input_mod.ScrollController.nearestScrollAncestor(&self.host.tree, out.hit)) |sm| {
                            if (input_mod.ScrollController.scrollDirectionOf(&self.host.tree, sm) == .horizontal) {
                                _ = try self.scroll.scrollChainXFrom(&self.host.tree, &self.motions, sm, ev.wheel_dy * 40.0);
                            }
                        }
                    }
                    self.stats.scroll_events = self.scroll.scroll_events;
                    self.needs_paint = true;
                },
                .cancel => {
                    self.active_slider = ui.ids.MountId.invalid();
                },
            }
        }

        pub fn handleKey(self: *Self, raw: ui.input_router.KeyEvent) !void {
            if (inspector_host.handleKey(self, raw)) return;
            // Left and Right follow the way the focused widget runs; nodes'
            // own handlers and text get the keys as pressed.
            const ev = self.input_host.mirrorKey(self, raw);
            if (ev.down) {
                widgets_mod.keyEvent(self, ev);
                self.last_input_key = true;
                if (self.tip.visible) {
                    widgets_mod.hideTip(self);
                    if (ev.code == .escape) return;
                }
                // The focused node's own key handlers come before the library's.
                if (!self.isComposing() and try self.input_host.nodeKey(self, raw)) return;
                // Arrow keys move a focused `drag` node between its stops.
                if (!self.isComposing() and try self.motion_host.handleKey(self, ev)) return;
            } else if (!self.isComposing() and try self.input_host.nodeKey(self, raw)) return;
            if (!ev.down) {
                if (!self.isComposing() and @hasDecl(App, "onKeyEvent")) {
                    if (try self.runHook(bool, App.onKeyEvent, .{ &self.app, ev })) {
                        _ = try self.graph.flushBindings();
                        if (self.scheduler.hasDirty()) self.needs_rebuild = false;
                        self.needs_paint = true;
                    }
                }
                return;
            }
            if (ev.code == .escape and self.drag.mount.isValid()) {
                try self.cancelActiveDrag();
                return;
            }
            if (ev.code == .escape and try widgets_mod.dragCancel(self)) return;
            if (!self.isComposing() and @hasDecl(App, "onKeyEvent")) {
                if (try self.runHook(bool, App.onKeyEvent, .{ &self.app, ev })) {
                    _ = try self.graph.flushBindings();
                    if (self.scheduler.hasDirty()) self.needs_rebuild = false;
                    self.needs_paint = true;
                    return;
                }
            }

            // Ctrl+C copies a label selection unless the focused field has one.
            if (ev.ctrl and ev.code == .key_c) {
                const field_sel = if (self.fields.getConst(self.host.focus.current())) |e| e.field.hasSelection() else false;
                if (!field_sel and try text_select.copy(self)) return;
            }

            // Active text field gets first crack at editing keys, IME guards,
            // Space as text, Home/End, Shift selection, clipboard, and undo/redo.
            const cur_focus = self.host.focus.current();
            if (cur_focus.isValid() and (ev.code != .tab or self.fields.wantsTab(cur_focus, ev.shift, ev.ctrl))) {
                const outcome = try self.fields.handleKey(&self.host.tree, cur_focus, ev.code, ev.shift, ev.ctrl);
                switch (outcome) {
                    .changed => {
                        try self.dispatchTextChange(cur_focus);
                        self.ime_area_dirty = true;
                        self.needs_paint = true;
                        return;
                    },
                    .handled, .consumed_ime, .clipboard_copy, .clipboard_cut, .clipboard_paste_request => {
                        self.ime_area_dirty = true;
                        self.needs_paint = true;
                        return;
                    },
                    .submit => {
                        _ = try self.dispatchAction(cur_focus, .submit);
                        return;
                    },
                    .cancel => {
                        if (!try self.dispatchAction(cur_focus, .dismiss)) {
                            if (self.host.overlays.handleEscape()) |dismissed| {
                                _ = try self.dispatchAction(dismissed.mount, .dismiss);
                            }
                        }
                        return;
                    },
                    .nav_up, .nav_down => {
                        const up = outcome == .nav_up;
                        if (!try self.dispatchAction(cur_focus, if (up) .nav_up else .nav_down) and self.isNumberField(cur_focus)) {
                            try self.stepField(cur_focus, if (up) 1 else -1);
                        }
                        return;
                    },
                    .ignored => {},
                }
            }

            // Commands' shortcuts, after a focused field had its turn.
            if (!self.isComposing()) switch (self.commands.match(.{
                .code = ev.code,
                .ctrl = ev.ctrl,
                .shift = ev.shift,
                .alt = ev.alt,
                .super = ev.super,
                .repeat = ev.repeat,
                .in_text_field = self.isInputFocused(),
                .timestamp_ns = ev.timestamp_ns,
            })) {
                .none => {},
                .pending => return,
                .run => |e| {
                    _ = try self.runCommand(e.mount);
                    return;
                },
            };

            // The Menu key and Shift+F10 open the focused node's context menu.
            if (try self.input_host.contextMenuKey(self, ev)) return;

            // Never let Space activate or scroll a focused text input; Wio `.char`
            // delivers `' '` exactly once when text input is enabled.
            if (ev.code == .space and self.isInputFocused()) return;

            // Dismiss deepest open portal overlay on Escape when no drag or IME consumed it.
            if (ev.code == .escape) {
                if (self.host.overlays.handleEscape()) |dismissed| {
                    _ = try self.dispatchAction(dismissed.mount, .dismiss);
                    return;
                }
            }

            // Explicit hidden-activation policy: reveal scrolled-away controls first.
            if (ev.code == .space or ev.code == .enter) {
                if (cur_focus.isValid() and !self.isMountVisibleInScrollAncestors(cur_focus)) {
                    self.keyboard_focus_visible = true;
                    self.pending_reveal_focus = false;
                    _ = try self.revealMount(cur_focus);
                    self.needs_paint = true;
                    return;
                }
            }

            const out = try self.host.handleKey(ev);
            if (ev.code == .tab) {
                const focused_now = self.host.focus.current();
                self.keyboard_focus_visible = focused_now.isValid();
                self.pending_reveal_focus = self.keyboard_focus_visible;
                if (focused_now.isValid() and !self.needs_rebuild and self.host.layout.stats.layout_runs > 0) {
                    _ = try self.revealMount(focused_now);
                    self.pending_reveal_focus = false;
                }
                self.updateImeFocusFlag();
                try widgets_mod.focusTip(self);
                self.needs_paint = true;
            }
            if (out.activated.isValid()) {
                _ = try self.dispatchAction(out.activated, .activate);
                return;
            }
            const focused = self.host.focus.current();
            if (!focused.isValid()) {
                // With nothing focused, keys scroll the area under the pointer.
                _ = try self.input_host.key(self, focused, ev);
                return;
            }
            if (self.host.tree.resolveConst(focused)) |fhn| {
                if (fhn.isEnabled() and fhn.kindId() == .slider) {
                    const cfg = self.readSliderConfig(focused);
                    const step = if (cfg.step > 0) cfg.step else (cfg.max - cfg.min) * 0.05;
                    const next_opt: ?f32 = switch (ev.code) {
                        .arrow_left, .arrow_down => quantizeSliderValue(cfg.value - step, cfg),
                        .arrow_right, .arrow_up => quantizeSliderValue(cfg.value + step, cfg),
                        .page_down => quantizeSliderValue(cfg.value - step * 5.0, cfg),
                        .page_up => quantizeSliderValue(cfg.value + step * 5.0, cfg),
                        .home => cfg.min,
                        .end => cfg.max,
                        else => null,
                    };
                    if (next_opt) |nv| {
                        self.keyboard_focus_visible = true;
                        try self.setSliderValueAndDispatch(focused, nv);
                        return;
                    }
                } else if (fhn.isEnabled() and fhn.kindId() == .tab) {
                    if (self.moveTabBarFocus(focused, ev.code)) return;
                }
            }
            if (try widgets_mod.navKeyWith(self, focused, ev)) {
                try widgets_mod.focusTip(self);
                return;
            }
            if (self.isDraggableMount(focused) and @hasDecl(App, "onDragEvent")) {
                const step: f32 = 12.0;
                const d: ?struct { x: f32, y: f32 } = switch (ev.code) {
                    .arrow_left => .{ .x = -step, .y = 0 },
                    .arrow_right => .{ .x = step, .y = 0 },
                    .arrow_up => .{ .x = 0, .y = -step },
                    .arrow_down => .{ .x = 0, .y = step },
                    else => null,
                };
                if (d) |delta| {
                    if (!self.drag.started) {
                        const gid = self.mintGestureId();
                        try self.dispatchDragEvent(focused, .{ .phase = .begin, .gesture_id = gid, .total_dx = 0, .total_dy = 0, .dx = 0, .dy = 0 });
                        try self.dispatchDragEvent(focused, .{ .phase = .update, .gesture_id = gid, .total_dx = delta.x, .total_dy = delta.y, .dx = delta.x, .dy = delta.y });
                        try self.dispatchDragEvent(focused, .{ .phase = .commit, .gesture_id = gid, .total_dx = delta.x, .total_dy = delta.y, .dx = 0, .dy = 0 });
                        return;
                    }
                }
            }
            _ = try self.input_host.key(self, focused, ev);
        }

        /// The published semantic snapshot as `zer0.os` accessibility nodes,
        /// with text resolved and live text-field contents, allocated in
        /// `arena`. Feed it to `os.Accessibility.update`.
        pub fn accessNodes(self: *const Self, arena: std.mem.Allocator) ![]os.AccessNode {
            const sem = self.host.a11y.currentNodes();
            const out = try arena.alloc(os.AccessNode, sem.len);
            for (sem, out) |sn, *n| {
                const name = self.semanticText(sn.name);
                n.* = .{
                    .id = accessId(sn.mount),
                    .parent = if (sn.parent.isValid()) accessId(sn.parent) else 0,
                    .role = accessRole(sn.role),
                    .name = name,
                    .description = self.semanticText(sn.description),
                    .states = .{
                        .disabled = sn.flags.disabled,
                        .focusable = sn.flags.focusable,
                        .focused = sn.flags.focused,
                        .selected = sn.flags.selected,
                        .checked = sn.flags.checked,
                        .indeterminate = sn.flags.indeterminate,
                        .expanded = sn.flags.expanded,
                        .expandable = sn.flags.expandable,
                        .modal = sn.flags.modal,
                        .busy = sn.flags.busy,
                        .actionable = sn.flags.actionable,
                        .multi_line = sn.flags.multi_line,
                    },
                    // Where it is on screen now: scrolled, and in a list that builds rows in sight.
                    .bounds = blk: {
                        const r = widgets_mod.windowRect(self, sn.mount) orelse sn.bounds;
                        break :blk .{ .x = r.origin.x, .y = r.origin.y, .width = r.size.width, .height = r.size.height };
                    },
                    .labelled_by = if (sn.labelled_by.isValid()) accessId(sn.labelled_by) else 0,
                    .described_by = if (sn.described_by.isValid()) accessId(sn.described_by) else 0,
                    .live = @fromBackingInt(@intCast(@backingInt(sn.live))),
                    .level = sn.heading_level,
                    .pos_in_set = sn.pos_in_set,
                    .set_size = sn.set_size,
                    .active_descendant = if (sn.active_descendant.isValid()) accessId(sn.active_descendant) else 0,
                };
                switch (sn.role) {
                    .slider, .progressbar => if (sn.numeric_f32) |v| {
                        n.value = .{ .current = v, .min = sn.numeric_min, .max = sn.numeric_max, .step = if (sn.role == .slider) self.readSliderConfig(sn.mount).step else 0 };
                    },
                    .text_input => if (self.fields.getConst(sn.mount)) |entry| {
                        const f = &entry.field;
                        const r = f.selectionRange();
                        n.states.editable = !f.read_only;
                        n.states.protected = f.password;
                        n.text = if (f.password) .{
                            // Offsets move onto the three-byte bullets.
                            .content = try maskText(arena, f.text()),
                            .caret = maskedOffset(f.text(), f.caret),
                            .selection_start = maskedOffset(f.text(), r.start),
                            .selection_end = maskedOffset(f.text(), r.end),
                        } else .{
                            .content = f.text(),
                            .caret = @intCast(f.caret),
                            .selection_start = @intCast(r.start),
                            .selection_end = @intCast(r.end),
                        };
                    },
                    .label, .heading, .badge => {
                        if (name.len == 0) {
                            if (sn.numeric_value) |v| n.name = try std.fmt.allocPrint(arena, "{d}", .{v}) else if (sn.numeric_f32) |v| n.name = try std.fmt.allocPrint(arena, "{d}", .{v});
                        }
                        n.text = .{ .content = n.name };
                    },
                    else => {},
                }
            }
            // A control with no name of its own is named by its caption, and
            // described by its help or error, as a browser computes them.
            for (sem, out) |sn, *n| {
                // A caption beats a placeholder standing in for a name, as in a browser.
                const placeholder_name = n.role == .text_input and self.host.tree.propOf(sn.mount, .placeholder) != null;
                if ((n.name.len == 0 or placeholder_name) and sn.labelled_by.isValid()) n.name = relatedText(sem, out, sn.labelled_by);
                if (n.description.len == 0 and sn.described_by.isValid()) n.description = relatedText(sem, out, sn.described_by);
            }
            return out;
        }

        /// Changes whenever `accessNodes` would return something new: a new
        /// snapshot, or an edit, caret or selection move in the focused field.
        pub fn accessStamp(self: *const Self) u64 {
            var h = std.hash.Wyhash.init(self.host.a11y.snapshot_version +% access_host.scrollStamp(self));
            const cur = self.host.focus.current();
            if (self.fields.getConst(cur)) |entry| {
                h.update(std.mem.asBytes(&.{ entry.field.revision, entry.field.caret, entry.field.anchor }));
            }
            return h.final();
        }

        /// Carry out a request from an assistive technology, refusing ones
        /// made against an older snapshot or a node that is gone or disabled.
        pub fn handleAccessibilityRequest(self: *Self, req: os.AccessRequest) !ui.accessibility_bridge.A11yActionResult {
            const mount = mountOfAccessId(req.node);
            const verdict = self.host.a11y.validateAction(&self.host.tree, req.snapshot, mount);
            if (verdict != .accepted) return verdict;
            switch (req.action) {
                .activate => if (!try self.dispatchAction(mount, .activate)) self.focusFromAccessibility(mount),
                .focus => self.focusFromAccessibility(mount),
                .set_value => |v| {
                    const hn = self.host.tree.resolveConst(mount) orelse return .stale_mount;
                    if (hn.kindId() == .slider) {
                        const cfg = self.readSliderConfig(mount);
                        try self.setSliderValueAndDispatch(mount, quantizeSliderValue(@floatCast(v), cfg));
                    }
                },
                else => try access_host.handleRequest(self, mount, req.action),
            }
            return .accepted;
        }

        fn focusFromAccessibility(self: *Self, mount: ui.ids.MountId) void {
            if (!self.host.focus.setFocus(&self.host.tree, mount)) return;
            self.keyboard_focus_visible = true;
            self.pending_reveal_focus = true;
            self.updateImeFocusFlag();
            self.needs_paint = true;
        }

        fn semanticText(self: *const Self, id: ui.ids.TextId) []const u8 {
            if (!id.isValid()) return "";
            return self.host.tree.texts.get(id) orelse "";
        }

        pub fn handleWindowUnfocused(self: *Self) void {
            self.window_focused = false;
            self.active_slider = ui.ids.MountId.invalid();
            if (self.drag.mount.isValid()) self.cancelActiveDrag() catch {};
            self.fields.cancelAllPreeditExcept(ui.ids.MountId.invalid());
            self.host.handleWindowUnfocused();
            self.needs_paint = true;
        }

        fn measureCallback(raw: ?*anyopaque, mount: ui.ids.MountId, known_w: ?f32, _: ?f32) core.geometry.Size {
            const self: *Self = @ptrCast(@alignCast(raw.?));
            const hn = self.host.tree.resolveConst(mount) orelse return core.geometry.Size.zero;
            const kind = hn.kindId();
            switch (kind) {
                .input => {
                    // A text area is as tall as its rows of text.
                    const rows = self.host.tree.propOf(mount, .visible_lines) orelse return core.geometry.Size.init(220.0, 38.0);
                    const fs = self.labels.text_scale * if (self.host.tree.propOf(mount, .font_size)) |p| p.f32_val else scene_prep.defaultFontSizeFor(.body, null);
                    const line = fs * if (self.host.tree.propOf(mount, .line_height)) |p| p.f32_val else scene_prep.usual_leading;
                    const room = if (self.host.tree.propOf(mount, .padding)) |p| p.insets.top * 2 else 16;
                    return core.geometry.Size.init(220.0, @as(f32, @floatFromInt(rows.u32_val)) * line + room);
                },
                .canvas => {
                    const sc = self.canvases.get(mount) orelse return core.geometry.Size.zero;
                    return if (sc.measure_fn) |f| f(sc.ctx, known_w) else core.geometry.Size.zero;
                },
                .slider => return core.geometry.Size.init(180.0, 28.0),
                .progress => return core.geometry.Size.init(180.0, 8.0),
                .divider => {
                    var axis: ui.props.DividerAxis = .horizontal;
                    if (self.host.tree.getPropsConst(mount)) |np| {
                        for (np.items.items) |prop| {
                            if (prop.tag == .divider_axis and prop.value == .divider_axis_val) axis = prop.value.divider_axis_val;
                        }
                    }
                    return if (axis == .horizontal) core.geometry.Size.init(40.0, 1.0) else core.geometry.Size.init(1.0, 40.0);
                },
                .label, .heading => {
                    if (known_w) |w| {
                        if (w <= 0) if (self.labels.get(mount)) |entry| {
                            return core.geometry.Size.init(@ceil(entry.label.narrowestWidth()) + 2.0, @max(@ceil(entry.label.measured_height), 16.0));
                        };
                        return self.labels.measureLabel(&self.text, &self.host.tree, mount, self.primary_family, known_w);
                    }
                    return self.labels.naturalSize(&self.text, &self.host.tree, mount, self.primary_family);
                },
                .checkbox, .radio => {
                    if (self.labels.get(mount)) |entry| {
                        return core.geometry.Size.init(26.0 + @ceil(entry.label.measured_width) + 4.0, @max(@ceil(entry.label.measured_height) + 4.0, 24.0));
                    }
                    return core.geometry.Size.init(20.0, 20.0);
                },
                .toggle_switch => {
                    if (self.labels.get(mount)) |entry| {
                        return core.geometry.Size.init(46.0 + @ceil(entry.label.measured_width) + 4.0, @max(@ceil(entry.label.measured_height) + 4.0, 26.0));
                    }
                    return core.geometry.Size.init(38.0, 22.0);
                },
                .tab => {
                    if (self.labels.get(mount)) |entry| {
                        return core.geometry.Size.init(@max(@ceil(entry.label.measured_width) + 28.0, 56.0), @max(@ceil(entry.label.measured_height) + 16.0, 36.0));
                    }
                    return core.geometry.Size.init(56.0, 36.0);
                },
                .badge => {
                    if (self.labels.get(mount)) |entry| {
                        return core.geometry.Size.init(@max(@ceil(entry.label.measured_width) + 16.0, 28.0), @max(@ceil(entry.label.measured_height) + 6.0, 22.0));
                    }
                    return core.geometry.Size.init(28.0, 22.0);
                },
                .image => {
                    // One picture pixel per logical unit, the aspect kept.
                    const e = self.imageEntry(mount) orelse return core.geometry.Size.zero;
                    if (e.state != .ready) return core.geometry.Size.zero;
                    const px = core.geometry.Size.init(@floatFromInt(e.width), @floatFromInt(e.height));
                    return ui.image_source.naturalSize(px, known_w, null);
                },
                else => {},
            }
            if (self.labels.get(mount)) |entry| {
                const w = @ceil(entry.label.measured_width);
                const h = @ceil(entry.label.measured_height);
                if (kind == .button or kind == .option_row) {
                    return core.geometry.Size.init(@max(w + 28.0, 48.0), @max(h + 16.0, 34.0));
                }
                return core.geometry.Size.init(@max(w + 2.0, 4.0), @max(h, 16.0));
            }
            return core.geometry.Size.zero;
        }

        /// Whether the app is to be asked, before the next picture, for what it
        /// has for it. That alone is no reason to make a picture.
        pub fn frameHookDue(self: *Self) bool {
            return @hasDecl(App, "frameHookDue") and self.app.frameHookDue();
        }

        /// The screen is ready for a picture: ask the app for what it has. Its
        /// changes are in that picture. There is none when nothing came of it.
        pub fn announceFrame(self: *Self, now: core.time.Instant) !void {
            if (!@hasDecl(App, "onFrame")) return;
            const wanted = self.wantsFrame();
            if (!wanted and !self.frameHookDue()) return;
            try self.app.onFrame();
            // Otherwise `prepareFrame` carries out its calls.
            if (!wanted) try self.pump(now);
        }

        pub fn prepareFrame(
            self: *Self,
            real_now: core.time.Instant,
            real_dt_s: f64,
            scale_factor: f64,
            target_sig: renderer_mod.gpu_renderer.TargetSignature,
            viewport_w: u32,
            viewport_h: u32,
            clear_color: scene.color_space.LinearPremul,
        ) !renderer_mod.gpu_renderer.PreparedFrame {
            const now = self.inspector.mapInstant(real_now);
            const dt_s = self.inspector.mapDt(real_dt_s);
            const target_is_srgb_pre = scene_prep.isSrgbFormat(target_sig.color_format);
            if (self.last_target_is_srgb != target_is_srgb_pre) {
                self.last_target_is_srgb = target_is_srgb_pre;
                if (self.hasOpenOverlay()) self.needs_rebuild = true;
            }
            try self.pumpAt(now);
            self.frame_due = self.wantsFrame();
            widgets_mod.restoreKept(self);
            if (self.motions.tracks.items.len > 0) {
                _ = try self.motions.tick(dt_s);
            }
            // A row of a list that builds what is in sight is scrolled to before
            // the list builds, so this frame already shows it where it ends up.
            if (self.pending_reveal_focus and self.host.focus.current().isValid()) _ = try widgets_mod.revealInList(self, self.host.focus.current());
            if (self.pending_reveal.isValid()) _ = try widgets_mod.revealInList(self, self.pending_reveal);
            try self.motion_host.beginFrame(self, now.ns, self.motions.prefs.reduce_motion);
            try self.input_host.tick(self, now.ns);
            try self.syncVirtualLists();
            try virtual_host_mod.syncGrids(self);
            try self.labels.sync(&self.text, &self.host.tree, &self.fields, self.primary_family);
            self.stats.text_reshapes = self.labels.text_reshapes;

            self.host.layout.setMeasureCallback(self, measureCallback);
            self.host.focus.sanitize(&self.host.tree);
            self.host.input.sanitize(&self.host.tree);

            const root_dirty = if (self.host.tree.resolveConst(self.host.tree.root_id)) |r| r.dirtySet() else core.flags.DirtySet.empty;
            const needs_layout = root_dirty.contains(.measure) or root_dirty.contains(.layout) or self.host.layout.stats.layout_runs == 0;
            const layout_t = profile_mod.mark(self.profile);
            const layouts_before = self.host.layout.stats.layout_runs;
            if (needs_layout) {
                try self.host.layout.computeLayout(&self.host.tree, self.host.viewport);
                self.scroll.invalidateExtents();
            }
            // Rows of lists built at their natural height get measured; if that
            // changes which rows are in sight, build and lay them out again.
            if (try virtual_host_mod.measureRows(self)) {
                try self.syncVirtualLists();
                try self.labels.sync(&self.text, &self.host.tree, &self.fields, self.primary_family);
                try self.host.layout.computeLayout(&self.host.tree, self.host.viewport);
                self.scroll.invalidateExtents();
                _ = try virtual_host_mod.measureRows(self);
            }
            // A container that chose its layout by its size and got another
            // size builds again, before anything is drawn.
            if (try adaptive_mod.check(self)) {
                try self.flushDirtyScopes();
                try self.syncVirtualLists();
                try virtual_host_mod.syncGrids(self);
                try self.labels.sync(&self.text, &self.host.tree, &self.fields, self.primary_family);
                try self.host.layout.computeLayout(&self.host.tree, self.host.viewport);
                self.scroll.invalidateExtents();
            }
            if (self.portal_records.items.len > 0) {
                if (try widgets_mod.limitOverlays(self)) {
                    try self.host.layout.computeLayout(&self.host.tree, self.host.viewport);
                    self.scroll.invalidateExtents();
                }
                widgets_mod.placeOverlays(self);
            }
            profile_mod.add(self.profile, .layout, layout_t);
            if (self.profile) |p| p.layouts += self.host.layout.stats.layout_runs - layouts_before;
            _ = self.host.exits.retireFinished(now);
            access_host.syncActiveDescendant(self);
            const needs_a11y = !self.host.a11y.has_published or
                needs_layout or
                self.host.tree.version != self.host.a11y.last_tree_version or
                self.host.tree.dirty_summary.contains(.semantics) or
                self.host.tree.dirty_summary.contains(.visibility) or
                !self.host.focus.current().eql(self.host.a11y.last_focus) or
                !self.host.focus.activeDescendant().eql(self.host.a11y.last_active_descendant);
            if (needs_a11y) {
                const patches = try self.host.a11y.publishBorrowed(&self.host.tree, &self.host.focus);
                try access_host.queueLiveChanges(self, patches);
            }
            ui.invalidation.clearAll(&self.host.tree);
            self.host.frame_number += 1;
            self.stats.layout_runs = self.host.layout.stats.layout_runs;

            if (self.pending_reveal.isValid()) {
                _ = try self.revealMount(self.pending_reveal);
                self.pending_reveal = ui.ids.MountId.invalid();
            }
            if (self.pending_reveal_focus) {
                self.pending_reveal_focus = false;
                if (self.host.focus.current().isValid()) {
                    _ = try self.revealMount(self.host.focus.current());
                }
            }
            try text_select.refresh(self);
            if (try self.fields.reflow(&self.text, &self.host.tree, self.primary_family)) self.labels.text_reshapes += 1;
            try self.labels.fitLines(&self.text, &self.host.tree, self.primary_family, self.host.layout.stats.layout_runs);

            const scene_t = profile_mod.mark(self.profile);
            var snap: scene.snapshot.SceneSnapshot = if (self.recycle_snap) |rec| blk: {
                self.recycle_snap = null;
                var reused = rec;
                reused.reset(
                    @fromBackingInt(@intCast(self.host.frame_number)),
                    .{ .device = 1, .surface = 1, .scene = self.host.frame_number, .sequence = 0 },
                    scene.geometry.Rect.init(0, 0, self.host.viewport.width, self.host.viewport.height),
                    scale_factor,
                );
                self.stats.snaps_reused += 1;
                break :blk reused;
            } else try scene.snapshot.SceneSnapshot.init(
                self.allocator,
                @fromBackingInt(@intCast(self.host.frame_number)),
                .{ .device = 1, .surface = 1, .scene = self.host.frame_number, .sequence = 0 },
                scene.geometry.Rect.init(0, 0, self.host.viewport.width, self.host.viewport.height),
                scale_factor,
            );
            var snap_owned = true;
            errdefer if (snap_owned) snap.deinit();

            const target_is_srgb = scene_prep.isSrgbFormat(target_sig.color_format);
            _ = self.frame_arena.reset(.retain_capacity);
            self.portal_scratch.clearRetainingCapacity();
            const ec: scene_prep.EmitContext = .{
                .tree = &self.host.tree,
                .input = &self.host.input,
                .focus = &self.host.focus,
                .scroll = &self.scroll,
                .motions = &self.motions,
                .labels = &self.labels,
                .fields = &self.fields,
                .text = &self.text,
                .themes = &self.themes,
                .canvases = &self.canvases,
                .frame_arena = self.frame_arena.allocator(),
                .portal_mounts = &self.portal_scratch,
                .keyboard_focus_visible = self.keyboard_focus_visible,
                .frame_num = self.host.frame_number,
                .target_is_srgb = target_is_srgb,
                .virtual_row_offsets = &self.virtual_host.row_offsets,
                .looks = &self.looks,
                .now_ns = now.ns,
                .reduce_motion = self.motions.prefs.reduce_motion,
                .reduce_transparency = self.w9.theme.reduceTransparency(),
                .label_selection = &self.label_selection,
                .motion = &self.motion_host,
                .bars = &self.input_host,
                .images = &self.images,
                .image_bindings = &self.image_bindings,
                .canvas_host = &self.canvas_host,
            };
            self.looks.moving = false;
            self.images.beginFrame();
            defer self.images.endFrame();
            defer self.looks.prune(self.host.frame_number);
            try scene_prep.emitTree(&ec, &snap, self.host.tree.root_id, snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, false);

            // Floating surfaces come last, each in front of the one before.
            // Surfaces inside them are found on the way and join the end.
            var pi: usize = 0;
            while (pi < self.portal_scratch.items.len) : (pi += 1) {
                const pm = self.portal_scratch.items[pi];
                if (widgets_mod.overlayConfig(&self.host.tree, pm).flags.scrim) try snap.paint.emitSolidRect(
                    snap.transforms.root_id,
                    snap.clips.root_id,
                    snap.effects.root_id,
                    scene.geometry.Rect.init(0, 0, self.host.viewport.width, self.host.viewport.height),
                    scene_prep.encodeForTarget(scene.color_space.LinearPremul.fromSrgbHex(0x000000, 0.45), target_is_srgb),
                    ui.ids.MountId.invalid(),
                );
                try scene_prep.emitTree(&ec, &snap, pm, snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, true);
            }
            try widgets_mod.paintDrop(self, &ec, &snap);
            try widgets_mod.paintTip(self, &ec, &snap);
            // A fading bar, a wheel glide or held paging draws the next frame too.
            if (self.input_host.animating) self.looks.moving = true;
            try self.canvas_host.flushImages(&self.images);
            self.canvas_host.endFrame(self.host.frame_number);

            if (self.motions.tracks.items.len > 0 or self.motions.settled_poses.count() > 0) {
                try renderer_mod.frame_driver.applyMotionToSnapshot(&self.motions, &snap);
            }
            try self.motion_host.endFrame(&self.host.tree, &snap, &self.looks);
            try inspector_host.paint(self, &ec, &snap);

            if (self.candidate_snap) |*old| {
                old.deinit();
                self.candidate_snap = null;
                self.stats.candidates_discarded += 1;
            }
            self.candidate_snap = snap;
            snap_owned = false;
            self.candidate_w = viewport_w;
            self.candidate_h = viewport_h;
            errdefer self.discardCandidate();
            profile_mod.add(self.profile, .scene, scene_t);

            const upload_t = profile_mod.mark(self.profile);
            const prepared = try self.renderer.prepareSnapshot(
                &self.candidate_snap.?,
                target_sig,
                viewport_w,
                viewport_h,
                scene_prep.encodeForTarget(clear_color, target_is_srgb),
                self.combinedTextureResolver(),
            );
            profile_mod.add(self.profile, .upload, upload_t);
            if (self.profile) |p| p.batches += prepared.packets.len;
            return prepared;
        }

        pub fn renderOffscreen(
            self: *Self,
            now: core.time.Instant,
            dt_s: f64,
            scale_factor: f64,
            target: *const renderer_mod.gpu_renderer.OffscreenTarget,
            clear_color: scene.color_space.LinearPremul,
        ) !void {
            const prep = try self.prepareFrame(now, dt_s, scale_factor, target.signature, target.width, target.height, clear_color);
            errdefer self.discardCandidate();
            if (!self.candidateMatchesExtent(target.width, target.height)) {
                self.stats.extent_mismatches += 1;
                self.discardCandidate();
                return error.ExtentMismatch;
            }
            self.uploadTextures();
            const draws_before = self.renderer.stats.draws_emitted;
            self.renderer.executePass(prep, .{ .attachments = target.attachments() }, true);
            self.stats.draws_emitted += (self.renderer.stats.draws_emitted - draws_before);
            self.noteShown(prep.fingerprint());
            self.promoteCandidate();
        }

        // ---- App hooks in transactions, effects after commit (spec 40) ----

        /// Run an app hook inside one transaction: its cell writes publish
        /// together when it returns, or not at all when it fails. A hook
        /// called from inside another one joins the outer transaction.
        pub fn runHook(self: *Self, comptime R: type, comptime hook: anytype, args: anytype) anyerror!R {
            var tx = try reactive.Tx.begin(self.graph);
            defer tx.deinit();
            const prev = self.graph.ambient;
            self.graph.ambient = &tx;
            const prev_scope = self.graph.active_scope;
            self.graph.active_scope = self.window_scope;
            defer self.graph.active_scope = prev_scope;
            const result = @call(.auto, hook, args) catch |err| {
                self.graph.ambient = prev;
                self.stats.hooks_rolled_back += 1;
                return err;
            };
            self.graph.ambient = prev;
            const res = try tx.commit();
            if (tx.parent == null) {
                _ = try self.graph.flushBindings();
                if (res.changed_cells > 0) self.needs_paint = true;
            }
            return result;
        }

        /// Run the command declared at `mount`, unless it is disabled.
        pub fn runCommand(self: *Self, mount: ui.ids.MountId) !bool {
            const e = self.commands.byMount(mount) orelse return false;
            if (!e.enabled) return false;
            const m = e.mount;
            // Its own reactions, such as opening the palette, then its action.
            const reacted = try widgets_mod.react(self, m, .activate);
            return try self.dispatchActionOnly(m) or reacted;
        }

        fn dispatchActionOnly(self: *Self, mount: ui.ids.MountId) !bool {
            const act = self.actions.get(.{ .mount = mount, .event = .activate }) orelse return false;
            self.stats.actions_dispatched += 1;
            try self.deliverAction(act);
            if (self.scheduler.hasDirty()) self.needs_rebuild = false;
            self.noteHandled();
            return true;
        }

        /// Run `act` through `App.onAction` as one transaction.
        pub fn deliverAction(self: *Self, act: Action) !void {
            try self.runHook(void, App.onAction, .{ &self.app, act });
        }

        /// Run the effects queued by commits so far. Called once the UI has
        /// published, at the end of `pump`. An effect that fails is reported
        /// and the others still run.
        pub fn runEffects(self: *Self) void {
            if (!self.graph.hasDirtyWork()) return;
            _ = self.graph.flushBindings() catch |err| self.reportGraphError(reactive.ids.NodeId.invalid(), err);
            self.stats.effect_runs += self.graph.flushEffectsGuarded();
        }

        // ---- diagnostics ----

        /// The report of the last failed build or commit, empty when the
        /// last build succeeded.
        pub fn lastDiagnostic(self: *const Self) []const u8 {
            return self.diagnostic_buf[0..self.diagnostic_len];
        }

        /// Why the last rebuild ran, while `zer0.debug.rebuilds` is on.
        pub fn lastRebuildReason(self: *const Self) []const u8 {
            return self.rebuild_reason_buf[0..self.rebuild_reason_len];
        }

        /// Turn a failed build or commit into a report for a person and log
        /// it: the view's diagnostic, the reconciler's or the graph's,
        /// whichever recorded something.
        fn reportFailure(self: *Self, err: anyerror, view_diag: *const ui.errors.Diagnostic) void {
            var path_buf: [256]u8 = undefined;
            const text = blk: {
                inline for (.{ view_diag, &self.host.reconciler.diagnostic }) |d| {
                    if (d.kind != .none) {
                        const path = if (d.parent.isValid()) self.host.tree.formatPath(d.parent, &path_buf) else "";
                        break :blk ui.errors.render(d, err, path, &self.diagnostic_buf);
                    }
                }
                if (self.graph.diagnostic.kind != .none) break :blk self.graph.diagnostic.render(err, &self.diagnostic_buf);
                break :blk ui.errors.render(&.{}, err, "", &self.diagnostic_buf);
            };
            self.diagnostic_len = text.len;
            log.warn("{s}", .{text});
        }

        /// The first value a scope read whose revision moved, as a reason.
        fn changedRead(self: *Self, reads: []const reactive.ids.ReadEntry) []const u8 {
            for (reads) |r| {
                const rec = self.graph.resolveNodeConst(r.producer) orelse continue;
                if (rec.value_rev == r.observed_rev) continue;
                const name = self.graph.getDebugName(r.producer) orelse @tagName(rec.kind);
                return std.fmt.bufPrint(&self.rebuild_reason_buf, "{s} #{d} changed (revision {d} -> {d})", .{ name, r.producer.slot, r.observed_rev, rec.value_rev }) catch "a value it read changed";
            }
            return "a value it read changed";
        }

        fn noteRebuild(self: *Self, anchor: ?ui.ids.MountId, why: []const u8) void {
            var path_buf: [192]u8 = undefined;
            const where = if (anchor) |a| self.host.tree.formatPath(a, &path_buf) else "root";
            var tmp: [256]u8 = undefined;
            const line = std.fmt.bufPrint(&tmp, "rebuild {s}: {s}", .{ where, why }) catch "rebuild";
            @memcpy(self.rebuild_reason_buf[0..line.len], line);
            self.rebuild_reason_len = line.len;
            std.debug.print("zer0: {s}\n", .{line});
        }

        /// Where a committed build's new owners find their mounts.
        const OwnerMounts = struct {
            rt: *Self,
            /// The mount the build hangs under: staged node 0.
            root: ui.ids.MountId,

            pub fn mountOf(m: *const @This(), staged_index: u32) ?ui.ids.MountId {
                if (staged_index == 0) return m.root;
                return m.rt.staged_to_mount.get(staged_index);
            }

            pub fn adopt(m: *const @This(), mount: ui.ids.MountId, scope: reactive.ids.ScopeId) bool {
                return m.rt.host.tree.adoptScope(mount, scope);
            }

            pub fn alive(m: *const @This(), mount: ui.ids.MountId) bool {
                return m.rt.host.tree.isAlive(mount);
            }

            pub fn pathOf(m: *const @This(), mount: ui.ids.MountId) ui.widget.PathId {
                return if (m.rt.host.tree.getPropsConst(mount)) |np| np.path else 0;
            }
        };

        fn onOwnerError(raw: ?*anyopaque, err: anyerror) void {
            const self: *Self = @ptrCast(@alignCast(raw.?));
            self.reportGraphError(reactive.ids.NodeId.invalid(), err);
        }

        fn onGraphError(raw: ?*anyopaque, node: reactive.ids.NodeId, err: anyerror) void {
            const self: *Self = @ptrCast(@alignCast(raw.?));
            self.reportGraphError(node, err);
        }

        fn reportGraphError(self: *Self, node: reactive.ids.NodeId, err: anyerror) void {
            self.stats.effect_failures += 1;
            self.last_effect_error = err;
            const name = self.graph.getDebugName(node) orelse "effect";
            log.warn("{s} failed: {s}", .{ name, @errorName(err) });
        }
    };
}

/// Accessibility node ids are mount ids, offset so that none is 0.
pub fn accessId(m: ui.ids.MountId) u64 {
    return ((@as(u64, m.generation) << 32) | m.slot) +% 1;
}

pub fn mountOfAccessId(id: u64) ui.ids.MountId {
    const raw = id -% 1;
    return .{ .slot = @truncate(raw), .generation = @truncate(raw >> 32) };
}

pub fn accessRole(role: ui.semantics.Role) os.AccessRole {
    return switch (role) {
        .none, .window => .unknown,
        inline else => |r| @field(os.AccessRole, @tagName(r)),
    };
}

/// The name a related node published, for naming or describing another.
fn relatedText(sem: []const ui.semantics.SemanticNode, out: []const os.AccessNode, mount: ui.ids.MountId) []const u8 {
    for (sem, out) |sn, n| if (sn.mount.eql(mount)) return n.name;
    return "";
}

/// Password fields expose one bullet per character, as GTK does.
fn maskText(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    const n = std.unicode.utf8CountCodepoints(text) catch text.len;
    const out = try arena.alloc(u8, n * 3);
    for (0..n) |i| @memcpy(out[i * 3 ..][0..3], "\u{25CF}");
    return out;
}

fn maskedOffset(text: []const u8, byte: usize) u32 {
    const chars = std.unicode.utf8CountCodepoints(text[0..@min(byte, text.len)]) catch byte;
    return @intCast(chars * 3);
}

test "accessibility nodes mirror the semantic tree and requests are validated" {
    const TestApp = struct {
        pub const Action = union(enum) { inc };
        graph: *reactive.Graph,
        count: reactive.Cell(i64),

        pub fn init(graph: *reactive.Graph) !@This() {
            return .{ .graph = graph, .count = try reactive.Cell(i64).create(graph, 0) };
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var card = try v.panel(.card, .{ .padding = .all(10), .gap = 8 });
            try card.number(.value, self.count, .{});
            try card.button(.inc_btn, .{ .label = "+", .accessible_name = "Increment", .width = .{ .px = 60 }, .height = .{ .px = 40 }, .activate = .inc });
        }

        pub fn onAction(self: *@This(), _: Action) !void {
            try self.count.set(try self.count.get() + 1);
        }
    };
    var dev = try gpu.Device.init(std.testing.allocator, .{ .backend = .dummy, .defaults = .{ .color_format = .rgba8, .depth_format = .depth } });
    defer dev.deinit();
    const rt = try UiRuntime(TestApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(300, 200));
    defer rt.destroy();
    std.testing.allocator.free((try rt.host.endFrame(core.time.Instant.fromNs(0))).semantic_patches);

    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const nodes = try rt.accessNodes(arena.allocator());
    var button: ?os.AccessNode = null;
    for (nodes, 0..) |n, i| {
        try std.testing.expect(n.id != 0);
        // Pre-order: a parent always comes before its children.
        if (n.parent != 0) {
            var seen = false;
            for (nodes[0..i]) |p| seen = seen or p.id == n.parent;
            try std.testing.expect(seen);
        }
        if (n.role == .button) button = n;
    }
    const b = button.?;
    try std.testing.expectEqualStrings("Increment", b.name);
    // The unnamed card is a plain layout group and is left out of the tree.
    try std.testing.expect(b.states.actionable and b.states.focusable and b.parent == 0);
    try std.testing.expect(b.bounds.x >= 10 and b.bounds.width == 60);
    try std.testing.expectEqual(b.id, accessId(mountOfAccessId(b.id)));

    const snap = rt.host.a11y.snapshot_version;
    try std.testing.expectEqual(ui.accessibility_bridge.A11yActionResult.accepted, try rt.handleAccessibilityRequest(.{ .node = b.id, .snapshot = snap, .action = .activate }));
    try std.testing.expectEqual(@as(i64, 1), try rt.app.count.peek(rt.graph));
    try std.testing.expectEqual(ui.accessibility_bridge.A11yActionResult.stale_snapshot, try rt.handleAccessibilityRequest(.{ .node = b.id, .snapshot = snap -% 1, .action = .activate }));
    try std.testing.expectEqual(ui.accessibility_bridge.A11yActionResult.stale_mount, try rt.handleAccessibilityRequest(.{ .node = b.id +% 0x100000000, .snapshot = snap, .action = .focus }));
    try std.testing.expectEqual(@as(i64, 1), try rt.app.count.peek(rt.graph));
    try std.testing.expectEqual(ui.accessibility_bridge.A11yActionResult.accepted, try rt.handleAccessibilityRequest(.{ .node = b.id, .snapshot = snap, .action = .focus }));
    try std.testing.expect(rt.host.focus.current().eql(mountOfAccessId(b.id)));

    std.testing.allocator.free((try rt.host.endFrame(core.time.Instant.fromNs(16_000_000))).semantic_patches);
    var saw_count = false;
    for (try rt.accessNodes(arena.allocator())) |n| saw_count = saw_count or (n.role == .label and std.mem.eql(u8, n.name, "1"));
    try std.testing.expect(saw_count);
    try std.testing.expect(rt.accessStamp() != 0);
}
