//! Authoritative `zer0` HMR Host runtime (`HmrHostApp` + `AsyncBuilder`).
//!
//! `HmrHostApp` plugs directly into `UiRuntime(HmrHostApp)` and `runWindowWith`
//! with ZERO duplication of `UiRuntime` or `platform.zig`:
//! - Transactional `.so` hot-swap: captures `StateBag`, safely flushes guest
//!   reactive/callback pointers while `old.so` is still mapped, loads `new.so`,
//!   restores matching state, reconciles against the preserved `MountTree`
//!   (keeping scroll, focus, `TextField` buffers/caret/undo, springs, fonts,
//!   and Vulkan swapchain alive!), and rolls back automatically on failure.
//! - Live SPIR-V shader hot reload (`UiShaderSlot`) via `inotify` + GPU drain.
//! - Optional single-thread background `zig build <guest-step>` runner that
//!   coalesces saves and wakes the event loop immediately via `os.Platform.wake`.
//! - Built-in frosted-glass in-window compile/reload error overlay & status toast.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const os = @import("../os/root.zig");
const renderer_mod = @import("../renderer/root.zig");
const input_mod = @import("../app/input.zig");
const runtime_mod = @import("../app/runtime.zig");
const abi = @import("abi.zig");
const state = @import("state.zig");
const loader = @import("loader.zig");
const ui_handle = @import("../app/ui_handle.zig");
const watcher_mod = @import("watcher.zig");
pub const diagnostics = @import("diagnostics.zig");
pub const error_overlay = @import("error_overlay.zig");

pub const HmrStats = struct {
    generation: u64 = 1,
    reloads_succeeded: u64 = 0,
    reloads_failed: u64 = 0,
    rollbacks: u64 = 0,
    shader_reloads: u64 = 0,
    last_build_ms: u64 = 0,
    last_swap_us: u64 = 0,
    last_fields_restored: usize = 0,
    schema_changed: bool = false,
};

pub const HostConfig = struct {
    /// Path to the guest shared library (e.g. `zig-out/lib/libzer0-hot-counter.so`).
    lib_path: []const u8,
    /// Optional source file or directory to watch for automatic rebuilds.
    watch_source: ?[]const u8 = null,
    /// Optional directory containing `.spv` shaders to hot-reload live.
    watch_spv_dir: ?[]const u8 = null,
    /// Optional Zig compiler executable used by the persistent incremental watch daemon.
    zig_exe: ?[]const u8 = null,
    /// Optional `zig build <step>` name watched with `--watch` (e.g. `"hot-counter"`).
    build_step: ?[]const u8 = null,
    /// Optional extra CLI flags forwarded to the background `zig build <step>` command
    /// (e.g. `"-Dhmr=true"` when enabled via a CLI build option).
    build_args: []const []const u8 = &.{},
    /// Pass `-fincremental` to `zig build --watch` (Debug mode: ~40-90ms rebuilds!).
    incremental: bool = true,
    /// Debounce window in milliseconds for coalescing editor/install bursts.
    debounce_ms: u32 = 15,
    /// Show sleek reload status pill & compile-error overlay inside the window.
    show_overlay: bool = true,
    /// Log HMR timing & reload summaries to stderr.
    verbose: bool = true,
};

/// Persistent background `zig build <step> --watch [-fincremental]` daemon that
/// keeps Zig's AST/ZIR/AIR & linker state warm in RAM for sub-100ms rebuilds.
/// Streams structured compiler diagnostics to the in-window error overlay and
/// wakes the event loop immediately via `os.Platform.wake`.
pub const WatchDaemon = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    child: std.process.Child,
    mutex: std.Io.Mutex = .init,
    thread: ?std.Thread = null,
    stopping: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    has_event: bool = false,
    last_ok: bool = true,
    last_build_ms: u64 = 0,
    last_error: std.ArrayList(u8) = .empty,
    /// Event loop to wake when a build finishes; set by the host on its first tick.
    wake_target: std.atomic.Value(?*os.Platform) = .init(null),

    pub const DaemonEvent = struct {
        ok: bool,
        elapsed_ms: u64,
        /// Owned by caller when non-empty (`allocator.free`).
        error_msg: []u8 = @constCast(&[_]u8{}),
    };

    pub fn create(
        allocator: std.mem.Allocator,
        io: std.Io,
        zig_exe: []const u8,
        build_step: []const u8,
        incremental: bool,
        extra_args: []const []const u8,
    ) !*WatchDaemon {
        const self = try allocator.create(WatchDaemon);
        errdefer allocator.destroy(self);

        var argv: std.ArrayList([]const u8) = .empty;
        defer argv.deinit(allocator);
        try argv.appendSlice(allocator, &.{ zig_exe, "build", build_step, "--watch" });
        if (incremental) try argv.append(allocator, "-fincremental");
        try argv.appendSlice(allocator, &.{ "-freference-trace=12", "--color", "off" });
        for (extra_args) |ea| try argv.append(allocator, ea);

        const child = try std.process.spawn(io, .{
            .argv = argv.items,
            .stdin = .ignore,
            .stdout = .ignore,
            .stderr = .pipe,
        });

        self.* = .{
            .allocator = allocator,
            .io = io,
            .child = child,
        };
        self.thread = try std.Thread.spawn(.{}, readerMain, .{self});
        return self;
    }

    pub fn destroy(self: *WatchDaemon) void {
        self.stopping.store(true, .release);
        self.child.kill(self.io);
        if (self.thread) |t| t.join();
        self.last_error.deinit(self.allocator);
        const alloc = self.allocator;
        alloc.destroy(self);
    }

    pub fn takeEvent(self: *WatchDaemon) ?DaemonEvent {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (!self.has_event) return null;
        self.has_event = false;
        const msg: []u8 = self.last_error.toOwnedSlice(self.allocator) catch @constCast(&[_]u8{});
        return .{
            .ok = self.last_ok,
            .elapsed_ms = self.last_build_ms,
            .error_msg = msg,
        };
    }

    fn parseCompileMs(text: []const u8) u64 {
        // Parses "... success 38ms" or "... success 1.2s" from Zig's watch summary.
        var it = std.mem.tokenizeAny(u8, text, " \t\r\n");
        var prev: []const u8 = "";
        while (it.next()) |tok| {
            if (std.mem.eql(u8, prev, "success")) {
                if (std.mem.endsWith(u8, tok, "ms")) {
                    return std.fmt.parseInt(u64, tok[0 .. tok.len - 2], 10) catch 0;
                }
                if (std.mem.endsWith(u8, tok, "s")) {
                    const secs = std.fmt.parseFloat(f64, tok[0 .. tok.len - 1]) catch 0.0;
                    return @intFromFloat(@max(0.0, secs * 1000.0));
                }
            }
            prev = tok;
        }
        return 0;
    }

    fn readerMain(self: *WatchDaemon) void {
        const stderr_file = self.child.stderr orelse return;
        const fd = stderr_file.handle;
        var cycle_buf: std.ArrayList(u8) = .empty;
        defer cycle_buf.deinit(self.allocator);
        var chunk: [4096]u8 = undefined;

        while (!self.stopping.load(.acquire)) {
            const n_rc = std.c.read(fd, &chunk, chunk.len);
            if (n_rc <= 0) break;
            const got = chunk[0..@intCast(n_rc)];
            cycle_buf.appendSlice(self.allocator, got) catch {
                cycle_buf.clearRetainingCapacity();
                continue;
            };

            // Zig watch cycles terminate with a "Build Summary:" block followed by
            // a blank line (or stderr flushes complete cycle output).
            const txt = cycle_buf.items;
            const has_summary = std.mem.indexOf(u8, txt, "Build Summary:") != null;
            const ends_newline = txt.len > 0 and txt[txt.len - 1] == '\n';
            const has_err_end = std.mem.indexOf(u8, txt, "failed)") != null or
                std.mem.indexOf(u8, txt, "compilation errors") != null or
                std.mem.indexOf(u8, txt, "transitive failure") != null;

            if (has_summary and ends_newline) {
                const is_ok = !has_err_end and std.mem.indexOf(u8, txt, "succeeded") != null;
                const ms = parseCompileMs(txt);
                self.mutex.lockUncancelable(self.io);
                self.has_event = true;
                self.last_ok = is_ok;
                if (ms > 0) self.last_build_ms = ms;
                self.last_error.clearRetainingCapacity();
                if (!is_ok) {
                    // Extract concise error lines before "failed command:" if present.
                    const cut = std.mem.indexOf(u8, txt, "failed command:") orelse txt.len;
                    const body = std.mem.trim(u8, txt[0..cut], " \t\r\n");
                    self.last_error.appendSlice(self.allocator, body) catch {};
                }
                self.mutex.unlock(self.io);
                cycle_buf.clearRetainingCapacity();
                if (self.wake_target.load(.acquire)) |plat| plat.wake();
            } else if (cycle_buf.items.len > 64 * 1024) {
                cycle_buf.clearRetainingCapacity();
            }
        }
    }
};

pub const InitCtx = struct {
    io: std.Io,
    config: HostConfig,
};

/// Drop-in `App` adapter hosting any hot-reloadable guest `.so` inside
/// `UiRuntime(HmrHostApp)` and `runWindowWith`.
pub const HmrHostApp = struct {
    pub const Action = abi.OpaqueAction;

    allocator: std.mem.Allocator,
    io: std.Io,
    graph: *reactive.Graph,
    config: HostConfig,
    lib_path: []u8,

    guest: loader.GuestModule,
    guest_app: *anyopaque,
    guest_destroyed: bool = false,
    /// The runtime's `Ui` queue, from `onStart`; every guest instance gets it.
    handle_core: ?*ui_handle.Core = null,
    state_bag: state.StateBag,
    stats: HmrStats = .{},

    lib_watcher: ?watcher_mod.FileWatcher = null,
    shader_watcher: ?watcher_mod.FileWatcher = null,
    daemon: ?*WatchDaemon = null,
    wake_fds_registered: bool = false,
    wake_platform: ?*os.Platform = null,

    overlay: error_overlay.ErrorOverlayState,
    overlay_dirty: bool = false,
    toast_text: [192]u8 = undefined,
    toast_len: usize = 0,
    toast_until_ns: i64 = 0,

    pub fn initWith(allocator: std.mem.Allocator, graph: *reactive.Graph, ctx: InitCtx) !HmrHostApp {
        const lib_dup = try allocator.dupe(u8, ctx.config.lib_path);
        errdefer allocator.free(lib_dup);

        var diag_buf: [512]u8 = undefined;
        var diag_len: usize = 0;
        var mod = loader.GuestModule.load(allocator, lib_dup, 1, &diag_buf, &diag_len) catch |err| {
            if (diag_len > 0) std.debug.print("HMR initial load error: {s}\n", .{diag_buf[0..diag_len]});
            return err;
        };
        errdefer mod.unload();

        var raw_app: ?*anyopaque = null;
        var err_buf: [256]u8 = undefined;
        var err_len: usize = 0;
        if (mod.vtable.create(&allocator, graph, &raw_app, &err_buf, err_buf.len, &err_len) != @backingInt(abi.StatusCode.ok) or raw_app == null) {
            std.debug.print("HMR initial guest create failed: {s}\n", .{err_buf[0..err_len]});
            return error.GuestCreateFailed;
        }
        errdefer mod.vtable.destroy(&allocator, raw_app.?);

        var self: HmrHostApp = .{
            .allocator = allocator,
            .io = ctx.io,
            .graph = graph,
            .config = ctx.config,
            .lib_path = lib_dup,
            .guest = mod,
            .guest_app = raw_app.?,
            .state_bag = state.StateBag.init(allocator),
            .overlay = error_overlay.ErrorOverlayState.init(allocator),
        };
        errdefer self.state_bag.deinit();
        errdefer self.overlay.deinit();

        // Always watch the guest `.so` via `inotify` (handles both integrated
        // `zig build --watch -fincremental` AND external watcher workflows!).
        var lw = try watcher_mod.FileWatcher.init(allocator, ctx.config.debounce_ms);
        errdefer lw.deinit();
        lw.watchFile(lib_dup) catch {};
        self.lib_watcher = lw;

        if (ctx.config.zig_exe != null and ctx.config.build_step != null) {
            self.daemon = try WatchDaemon.create(
                allocator,
                ctx.io,
                ctx.config.zig_exe.?,
                ctx.config.build_step.?,
                ctx.config.incremental,
                ctx.config.build_args,
            );
        }

        if (ctx.config.watch_spv_dir) |spv_dir| {
            var shw = try watcher_mod.FileWatcher.init(allocator, ctx.config.debounce_ms);
            errdefer shw.deinit();
            try shw.addExtension(".spv");
            shw.watchDir(spv_dir) catch {};
            self.shader_watcher = shw;
        }

        return self;
    }

    /// Runs right before `deinit()` while `runtime` and `guest` `.so` are both
    /// still alive, ensuring every guest-owned reactive node (`Memo.destroy_ctx`,
    /// `Box.destroy_fn`), scope, canvas, and virtual-list callback is disposed
    /// BEFORE `dlclose(guest.handle)`!
    pub fn onBeforeDestroy(self: *HmrHostApp, runtime: *runtime_mod.UiRuntime(HmrHostApp)) void {
        self.stopGuestWork();
        if (!self.guest_destroyed) {
            self.guest.vtable.destroy(&self.allocator, self.guest_app);
            self.guest_destroyed = true;
        }
        runtime.prepareForGuestSwap();
    }

    pub fn deinit(self: *HmrHostApp) void {
        if (self.wake_fds_registered) {
            if (self.wake_platform) |plat| {
                if (self.lib_watcher) |*w| if (w.fd()) |fd| plat.unwatchFd(fd);
                if (self.shader_watcher) |*w| if (w.fd()) |fd| plat.unwatchFd(fd);
            }
            self.wake_fds_registered = false;
        }
        if (self.daemon) |d| d.destroy();
        if (self.lib_watcher) |*w| w.deinit();
        if (self.shader_watcher) |*w| w.deinit();
        self.overlay.deinit();
        // Destroy guest app BEFORE unloading guest `.so` (fallback if called outside UiRuntime.destroy).
        if (!self.guest_destroyed) {
            self.guest.vtable.destroy(&self.allocator, self.guest_app);
            self.guest_destroyed = true;
        }
        self.state_bag.deinit();
        self.guest.unload();
        self.allocator.free(self.lib_path);
    }

    pub fn windowHints(self: *const HmrHostApp) abi.GuestWindowHints {
        return self.guest.vtable.window_hints;
    }

    pub fn hasErrors(self: *const HmrHostApp) bool {
        return self.overlay.hasErrors();
    }

    pub fn hasOpenOverlay(self: *const HmrHostApp) bool {
        return self.config.show_overlay and self.overlay.isExpanded();
    }

    pub fn consumeNeedsRebuild(self: *HmrHostApp) bool {
        if (!self.overlay_dirty) return false;
        self.overlay_dirty = false;
        return true;
    }

    pub fn onViewportChanged(self: *HmrHostApp, size: core.geometry.Size) void {
        self.overlay.setViewport(size.width, size.height);
    }

    pub fn onBeforeView(self: *HmrHostApp, runtime: *runtime_mod.UiRuntime(HmrHostApp)) !void {
        self.overlay.setViewport(runtime.host.viewport.width, runtime.host.viewport.height);
        if (self.config.show_overlay and self.overlay.hasErrors()) {
            try self.overlay.ensureIconTextures(runtime);
            if (self.overlay.isExpanded()) {
                try self.overlay.ensureSculptedTextures(runtime, runtime.last_target_is_srgb);
            }
        }
    }

    /// Transactionally hot-swap the guest `.so` at `so_path` inside `runtime`.
    /// Preserves all host UI state (`MountTree`, scroll, `TextField`, focus,
    /// springs, GPU/fonts) and migrates matching `App` state by name & type.
    /// Rolls back cleanly to the previous live guest on any load/init/view error.
    pub fn reloadFromPath(
        self: *HmrHostApp,
        runtime: *runtime_mod.UiRuntime(HmrHostApp),
        so_path: []const u8,
    ) !bool {
        const t0 = std.Io.Clock.awake.now(self.io).nanoseconds;
        const next_gen = self.stats.generation + 1;

        var diag_buf: [512]u8 = undefined;
        var diag_len: usize = 0;
        var next_mod = loader.GuestModule.load(self.allocator, so_path, next_gen, &diag_buf, &diag_len) catch |err| {
            self.stats.reloads_failed += 1;
            const msg = if (diag_len > 0) diag_buf[0..diag_len] else @errorName(err);
            self.overlay.setReloadError(msg);
            self.overlay_dirty = true;
            runtime.needs_rebuild = true;
            runtime.needs_paint = true;
            return false;
        };

        // 1. Capture live state from the old guest into host-owned `state_bag`.
        _ = self.guest.vtable.capture_state(self.guest_app, self.graph, &self.state_bag);

        // 2. Tear down old guest app and flush all guest code pointers in `runtime`
        //    WHILE `old_mod` is still mapped!
        var old_mod = self.guest;
        const old_schema = old_mod.vtable.app_schema_hash;
        self.stopGuestWork();
        old_mod.vtable.destroy(&self.allocator, self.guest_app);
        runtime.prepareForGuestSwap();

        // 3. Create new guest app & restore matching state.
        var next_app: ?*anyopaque = null;
        var err_buf: [256]u8 = undefined;
        var err_len: usize = 0;
        const created_ok = next_mod.vtable.create(&self.allocator, self.graph, &next_app, &err_buf, err_buf.len, &err_len) == @backingInt(abi.StatusCode.ok) and next_app != null;
        if (!created_ok) {
            const msg = if (err_len > 0) err_buf[0..err_len] else "guest create() failed";
            try self.rollbackToOld(runtime, old_mod, msg);
            next_mod.unload();
            return false;
        }

        var fields_restored: usize = 0;
        _ = next_mod.vtable.restore_state(next_app.?, self.graph, &self.state_bag, &fields_restored);
        const queued = self.queuedCount();
        self.startGuest(next_mod, next_app.?) catch {
            self.dropQueuedSince(queued);
            next_mod.vtable.destroy(&self.allocator, next_app.?);
            runtime.prepareForGuestSwap();
            try self.rollbackToOld(runtime, old_mod, "guest onStart() failed during reload");
            next_mod.unload();
            return false;
        };

        // 4. Install new guest and commit its `view()` against the preserved `MountTree`.
        self.guest = next_mod;
        self.guest_app = next_app.?;
        self.overlay.clear();

        runtime.finishGuestSwap() catch |view_err| {
            const msg = std.fmt.bufPrint(&err_buf, "guest view() failed during reload: {s}", .{@errorName(view_err)}) catch "guest view() failed";
            // Tear down partial new guest BEFORE rolling back to old_mod.
            // What its onStart queued was meant for it, not the old guest.
            self.stopGuestWork();
            self.dropQueuedSince(queued);
            next_mod.vtable.destroy(&self.allocator, next_app.?);
            runtime.prepareForGuestSwap();
            try self.rollbackToOld(runtime, old_mod, msg);
            next_mod.unload();
            return false;
        };

        // 5. Success! Now ZERO pointers anywhere reference `old_mod` — unload safely!
        const new_schema = next_mod.vtable.app_schema_hash;
        old_mod.unload();

        const t1 = std.Io.Clock.awake.now(self.io).nanoseconds;
        const swap_us: u64 = @intCast(@max(0, t1 - t0) / std.time.ns_per_us);

        self.stats.generation = next_gen;
        self.stats.reloads_succeeded += 1;
        self.stats.last_swap_us = swap_us;
        self.stats.last_fields_restored = fields_restored;
        self.stats.schema_changed = (old_schema != new_schema);

        const toast = std.fmt.bufPrint(
            &self.toast_text,
            "HMR #{d}  ·  {d}ms build  ·  {d}us swap  ·  {d} fields{s}",
            .{
                self.stats.reloads_succeeded,
                self.stats.last_build_ms,
                swap_us,
                fields_restored,
                if (self.stats.schema_changed) " (migrated)" else "",
            },
        ) catch "";
        self.toast_len = toast.len;
        self.toast_until_ns = @as(i64, @intCast(t1)) + 3 * std.time.ns_per_s;

        if (self.config.verbose) {
            std.debug.print("[zer0-hmr] {s}\n", .{toast});
        }
        return true;
    }

    fn rollbackToOld(
        self: *HmrHostApp,
        runtime: *runtime_mod.UiRuntime(HmrHostApp),
        old_mod: loader.GuestModule,
        reason: []const u8,
    ) !void {
        self.stats.reloads_failed += 1;
        self.stats.rollbacks += 1;
        self.overlay.setReloadError(reason);
        self.overlay_dirty = true;

        var restored_app: ?*anyopaque = null;
        var eb: [128]u8 = undefined;
        var el: usize = 0;
        if (old_mod.vtable.create(&self.allocator, self.graph, &restored_app, &eb, eb.len, &el) != @backingInt(abi.StatusCode.ok) or restored_app == null) {
            return error.RollbackFailed;
        }
        var dummy: usize = 0;
        _ = old_mod.vtable.restore_state(restored_app.?, self.graph, &self.state_bag, &dummy);
        try self.startGuest(old_mod, restored_app.?);
        self.guest = old_mod;
        self.guest_app = restored_app.?;
        try runtime.finishGuestSwap();
        if (self.config.verbose) {
            std.debug.print("[zer0-hmr] rolled back to gen #{d}: {s}\n", .{ self.stats.generation, reason });
        }
    }

    pub fn setErrorMessage(self: *HmrHostApp, raw: []const u8) void {
        self.overlay.setBuildError(raw);
        self.overlay_dirty = true;
    }

    /// Invoked once per main-loop iteration by `platform.zig` before `prepareFrame`.
    pub fn onHostTick(
        self: *HmrHostApp,
        runtime: *runtime_mod.UiRuntime(HmrHostApp),
        window: *os.Window,
        vk_ctx: anytype,
    ) !void {
        if (!self.wake_fds_registered) {
            const plat = window.platform;
            if (self.lib_watcher) |*w| if (w.fd()) |fd| plat.watchFd(fd) catch {};
            if (self.shader_watcher) |*w| if (w.fd()) |fd| plat.watchFd(fd) catch {};
            if (self.daemon) |d| d.wake_target.store(plat, .release);
            self.wake_platform = plat;
            self.wake_fds_registered = true;
        }

        const now_ns: i64 = @intCast(std.Io.Clock.awake.now(self.io).nanoseconds);

        // 0. Flush any pending clipboard copy or Open-in-Editor requests from the Error Overlay.
        if (self.overlay.takePendingClipboard()) |clip_txt| {
            defer self.allocator.free(clip_txt);
            window.platform.setClipboardText(.clipboard, clip_txt) catch {};
        }
        if (self.overlay.takePendingOpenEditor()) |target_val| {
            var target = target_val;
            defer target.deinit(self.allocator);
            error_overlay.openInEditor(self.allocator, self.io, target);
        }
        if (self.overlay.copied_until_ns != 0 and now_ns >= self.overlay.copied_until_ns) {
            self.overlay.copied_until_ns = 0;
            self.overlay_dirty = true;
        }

        // 1. Persistent incremental watch daemon build status & compiler errors
        if (self.daemon) |d| {
            if (d.takeEvent()) |ev| {
                defer if (ev.error_msg.len > 0) self.allocator.free(ev.error_msg);
                if (ev.elapsed_ms > 0) self.stats.last_build_ms = ev.elapsed_ms;
                if (!ev.ok) {
                    self.stats.reloads_failed += 1;
                    const msg = if (ev.error_msg.len > 0) ev.error_msg else "zig build failed";
                    self.overlay.setBuildError(msg);
                    self.overlay_dirty = true;
                    if (self.config.verbose) {
                        std.debug.print("[zer0-hmr] build failed:\n{s}\n", .{msg});
                    }
                    runtime.needs_rebuild = true;
                    runtime.needs_paint = true;
                }
            }
        }

        // 2. `.so` updated on disk (from persistent watch daemon or external watcher)
        if (self.lib_watcher) |*lw| {
            const res = lw.poll(now_ns);
            if (res.triggered) {
                _ = try self.reloadFromPath(runtime, self.lib_path);
            }
        }

        // 4. Live SPIR-V shader hot reload
        if (self.shader_watcher) |*shw| {
            const res = shw.poll(now_ns);
            if (res.triggered and res.last_path.len > 0) {
                if (renderer_mod.gpu_renderer.UiShaderSlot.fromFilename(res.last_name)) |slot| {
                    if (readAlignedSpirv(self.allocator, res.last_path)) |spv| {
                        defer self.allocator.free(spv);
                        vk_ctx.wait_idle();
                        if (runtime.renderer.reloadUiShader(slot, null, spv)) |_| {
                            self.stats.shader_reloads += 1;
                            const toast = std.fmt.bufPrint(&self.toast_text, "Shader hot-reloaded: {s} (#{d})", .{ @tagName(slot), self.stats.shader_reloads }) catch "";
                            self.toast_len = toast.len;
                            self.toast_until_ns = now_ns + 3 * std.time.ns_per_s;
                            runtime.needs_rebuild = true;
                            runtime.needs_paint = true;
                            if (self.config.verbose) {
                                std.debug.print("[zer0-hmr] {s}\n", .{toast});
                            }
                        } else |sh_err| {
                            var eb: [160]u8 = undefined;
                            const msg = std.fmt.bufPrint(&eb, "SPIR-V reload rejected ({s}): {s}", .{ res.last_name, @errorName(sh_err) }) catch "SPIR-V reload rejected";
                            self.overlay.setShaderError(msg);
                            self.overlay_dirty = true;
                            runtime.needs_rebuild = true;
                            runtime.needs_paint = true;
                        }
                    } else |_| {}
                }
            }
        }

        // 5. Auto-expire green status toast without keeping the GPU busy after expiry.
        if (self.toast_len > 0 and now_ns >= self.toast_until_ns) {
            self.toast_len = 0;
            self.overlay_dirty = true;
        }
        if (self.overlay_dirty) {
            self.overlay_dirty = false;
            runtime.needs_rebuild = true;
            runtime.needs_paint = true;
        }
    }

    /// Optional bounded wait hint for `platform.zig`: returns `null` when fully
    /// idle (0% CPU `poll()` sleep), short remaining debounce while coalescing
    /// editor saves, or remaining toast duration while the status pill is shown.
    pub fn nextHostWaitNs(self: *const HmrHostApp, now_ns: i64) ?u64 {
        if (self.overlay_dirty) return 0;
        var min_wait: ?u64 = null;
        const watchers = [_]?watcher_mod.FileWatcher{ self.lib_watcher, self.shader_watcher };
        for (watchers) |w_opt| {
            if (w_opt) |w| {
                if (w.pending_since_ns) |since| {
                    const rem: u64 = @intCast(@max(1 * std.time.ns_per_ms, w.debounce_ns - (now_ns - since)));
                    min_wait = if (min_wait) |m| @min(m, rem) else rem;
                }
            }
        }
        if (self.toast_len > 0) {
            const rem: u64 = @intCast(@max(1 * std.time.ns_per_ms, self.toast_until_ns - now_ns));
            min_wait = if (min_wait) |m| @min(m, rem) else rem;
        }
        if (self.overlay.copied_until_ns != 0) {
            const rem: u64 = @intCast(@max(1 * std.time.ns_per_ms, self.overlay.copied_until_ns - now_ns));
            min_wait = if (min_wait) |m| @min(m, rem) else rem;
        }
        return min_wait;
    }

    // ---- UiRuntime App contract forwarding cleanly to the active GuestVTable ----

    pub fn view(self: *HmrHostApp, v: *ui.View(Action)) !void {
        var err_buf: [256]u8 = undefined;
        var err_len: usize = 0;
        const rc = self.guest.vtable.view(
            self.guest_app,
            v.staged,
            v.graph,
            v.diagnostic,
            v.recorder.ctx,
            v.recorder.record_fn,
            &err_buf,
            err_buf.len,
            &err_len,
        );
        if (rc != @backingInt(abi.StatusCode.ok)) {
            return error.GuestViewFailed;
        }

        if (!self.config.show_overlay) return;

        // Render sculpted Next.js 15.2-style Error Overlay & bottom-left Issue Pill
        // (absolute z-top, never perturbs guest layout or state!)
        if (self.overlay.hasErrors()) {
            const now_ns: i64 = @intCast(std.Io.Clock.awake.now(self.io).nanoseconds);
            try error_overlay.emitOverlay(&self.overlay, v, now_ns);
        } else if (self.toast_len > 0) {
            var pill = try v.row(.hmr_toast, .{
                .position = .absolute,
                .inset = .{ .right = 16, .bottom = 16 },
                .z_index = 99998,
                .padding = .{ .top = 6, .bottom = 6, .left = 12, .right = 12 },
                .corner_radius = 999,
                .border_width = 1,
                .border_color = .{ .fixed = core.color.Rgba.fromBytes(0x34, 0xd3, 0x99, 0xcc) },
                .background = .{ .fixed = core.color.Rgba.fromBytes(0x0b, 0x22, 0x1a, 0xe8) },
                .backdrop_blur = 10,
                .pointer_transparent = true,
            });
            try pill.label(.hmr_toast_label, self.toast_text[0..self.toast_len], .{
                .role = .caption,
                .font_size = 11.5,
                .color = .{ .fixed = core.color.Rgba.fromBytes(0xa7, 0xf3, 0xd0, 0xff) },
            });
        }
    }

    pub fn onAction(self: *HmrHostApp, act: Action) !void {
        if (act.len == error_overlay.host_action_sentinel) {
            const now_ns: i64 = @intCast(std.Io.Clock.awake.now(self.io).nanoseconds);
            if (self.overlay.handleAction(act, now_ns)) {
                self.overlay_dirty = true;
            }
            return;
        }
        const s = act.slice();
        if (self.guest.vtable.on_action(self.guest_app, s.ptr, s.len) != @backingInt(abi.StatusCode.ok)) {
            self.overlay.setRuntimeError("Guest onAction() returned an error during event dispatch");
            self.overlay_dirty = true;
        }
    }

    /// Called by `UiRuntime` in place of filling the payload itself.
    fn isStructPayload(comptime T: type) bool {
        inline for (ui.widgets.struct_payloads) |P| if (P == T) return true;
        return false;
    }

    pub fn forwardPayload(self: *HmrHostApp, act: Action, value: anytype) !void {
        if (act.len == error_overlay.host_action_sentinel) return;
        const s = act.slice();
        const status = switch (@TypeOf(value)) {
            f32 => (self.guest.vtable.on_value_change orelse return)(self.guest_app, s.ptr, s.len, value),
            f64 => (self.guest.vtable.on_number_change orelse return)(self.guest_app, s.ptr, s.len, value),
            u32 => (self.guest.vtable.on_index_change orelse return)(self.guest_app, s.ptr, s.len, value),
            ui.node_input.PointerInfo => (self.guest.vtable.on_pointer_info orelse return)(self.guest_app, s.ptr, s.len, &value),
            ui.node_input.KeyInfo => (self.guest.vtable.on_key_info orelse return)(self.guest_app, s.ptr, s.len, &value),
            ui.virtual_list.ListRange => (self.guest.vtable.on_list_range orelse return)(self.guest_app, s.ptr, s.len, &value),
            core.color.Rgba => (self.guest.vtable.on_color_change orelse return)(self.guest_app, s.ptr, s.len, &.{ value.r, value.g, value.b, value.a }),
            []const u8 => (self.guest.vtable.on_text_change orelse return)(self.guest_app, s.ptr, s.len, value.ptr, value.len),
            else => if (comptime isStructPayload(@TypeOf(value)))
                (self.guest.vtable.on_struct_change orelse return)(self.guest_app, s.ptr, s.len, abi.payloadKind(@TypeOf(value)), std.mem.asBytes(&value), @sizeOf(@TypeOf(value)))
            else
                @compileError("no HMR transport for payload " ++ @typeName(@TypeOf(value))),
        };
        if (status != @backingInt(abi.StatusCode.ok)) return error.GuestActionFailed;
    }

    pub fn onDragEvent(self: *HmrHostApp, act: Action, ev: input_mod.DragEvent) !void {
        if (act.len == error_overlay.host_action_sentinel) return;
        const cb = self.guest.vtable.on_drag_event orelse return;
        const s = act.slice();
        const wire: abi.HmrDragEvent = .{
            .phase = @backingInt(ev.phase),
            .gesture_id = ev.gesture_id,
            .total_dx = ev.total_dx,
            .total_dy = ev.total_dy,
            .dx = ev.dx,
            .dy = ev.dy,
            .velocity_x = ev.velocity_x,
            .velocity_y = ev.velocity_y,
            .stop = if (ev.stop) |st| st else -1,
        };
        if (cb(self.guest_app, s.ptr, s.len, &wire) != @backingInt(abi.StatusCode.ok)) {
            return error.GuestActionFailed;
        }
    }

    /// Keep the runtime's handle and give it to the guest's `onStart`.
    pub fn onStart(self: *HmrHostApp, handle: ui_handle.Ui(Action)) !void {
        self.handle_core = handle.core;
        try self.startGuest(self.guest, self.guest_app);
    }

    /// Run a new guest instance's `onStart`, as the runtime does for an app.
    fn startGuest(self: *HmrHostApp, mod: loader.GuestModule, app: *anyopaque) !void {
        const core_ptr = self.handle_core orelse return;
        const cb = mod.vtable.on_start orelse return;
        if (cb(app, core_ptr) != @backingInt(abi.StatusCode.ok)) return error.GuestStartFailed;
    }

    /// An event the runtime had no use for (`App.onOsEvent`).
    pub fn onOsEvent(self: *HmrHostApp, event: os.Event) !void {
        const cb = self.guest.vtable.on_os_event orelse return;
        if (cb(self.guest_app, &event) != @backingInt(abi.StatusCode.ok)) return error.GuestActionFailed;
    }

    fn queuedCount(self: *HmrHostApp) usize {
        const c = self.handle_core orelse return 0;
        c.mutex.lockUncancelable(c.io);
        defer c.mutex.unlock(c.io);
        return c.queue.items.len;
    }

    /// Forget commands queued after `mark` (by a guest being rolled back).
    fn dropQueuedSince(self: *HmrHostApp, mark: usize) void {
        const c = self.handle_core orelse return;
        c.mutex.lockUncancelable(c.io);
        defer c.mutex.unlock(c.io);
        if (c.queue.items.len <= mark) return;
        for (c.queue.items[mark..]) |cmd| cmd.deinit(c.allocator);
        c.queue.shrinkRetainingCapacity(mark);
    }

    /// Background work runs guest code; it must be over before that code is
    /// unmapped. Work the old guest started is cancelled, as on closing.
    fn stopGuestWork(self: *HmrHostApp) void {
        if (self.handle_core) |c| c.stopTasks();
    }

    pub fn onKeyEvent(self: *HmrHostApp, ev: ui.input_router.KeyEvent) !bool {
        if (self.overlay.handleKey(ev)) {
            self.overlay_dirty = true;
            return true;
        }
        const cb = self.guest.vtable.on_key_event orelse return false;
        var handled = false;
        if (cb(self.guest_app, &ev, &handled) != @backingInt(abi.StatusCode.ok)) {
            return error.GuestActionFailed;
        }
        return handled;
    }

    pub fn onAuxButton(self: *HmrHostApp, button: u8, down: bool) !void {
        const cb = self.guest.vtable.on_aux_button orelse return;
        _ = cb(self.guest_app, button, down);
    }

    pub fn onMiddleClick(self: *HmrHostApp, mount: ui.ids.MountId) !void {
        const cb = self.guest.vtable.on_middle_click orelse return;
        _ = cb(self.guest_app, mount.slot, mount.generation);
    }

    pub fn onSystemThemeChanged(self: *HmrHostApp, theme: os.Theme) !void {
        switch (theme) {
            .dark => self.overlay.syncSystemTheme(true),
            .light => self.overlay.syncSystemTheme(false),
            else => {},
        }
        if (self.overlay.hasErrors()) self.overlay_dirty = true;
        const cb = self.guest.vtable.on_system_theme_changed orelse return;
        _ = cb(self.guest_app, @backingInt(theme));
    }

    pub fn onAppearanceChanged(self: *HmrHostApp, a: os.Appearance) !void {
        const cb = self.guest.vtable.on_appearance_changed orelse return;
        const wire: abi.HmrAppearance = .{
            .theme = @backingInt(a.theme),
            .has_accent = a.accent != null,
            .high_contrast = a.high_contrast,
            .reduce_motion = a.reduce_motion,
            .accent = a.accent orelse @splat(0),
            .reduce_transparency = a.reduce_transparency,
            .text_scale = a.text_scale,
        };
        _ = cb(self.guest_app, &wire);
    }

    pub fn onPenEvent(self: *HmrHostApp, ev: os.PenEvent) !void {
        const cb = self.guest.vtable.on_pen_event orelse return;
        const wire: abi.HmrPenEvent = .{
            .pen_id = ev.pen,
            .tool = @backingInt(ev.tool),
            .kind = @backingInt(ev.phase),
            .x = ev.x,
            .y = ev.y,
            .pressure = ev.pressure,
            .tilt_x = ev.tilt_x,
            .tilt_y = ev.tilt_y,
            .rotation = ev.rotation,
            .distance = ev.distance,
            .button = ev.button,
            .in_proximity = ev.phase != .proximity_out,
            .tip_down = ev.pressure > 0,
            .eraser = ev.tool == .eraser,
        };
        _ = cb(self.guest_app, &wire);
    }

    pub fn onDropEvent(self: *HmrHostApp, ev: runtime_mod.OsDropEvent) !void {
        const cb = self.guest.vtable.on_drop_event orelse return;
        switch (ev) {
            .begin => _ = cb(self.guest_app, 0, 0, 0, &.{}, 0),
            .position => |p| _ = cb(self.guest_app, 1, p.x, p.y, &.{}, 0),
            .file => |f| _ = cb(self.guest_app, 2, 0, 0, f.ptr, f.len),
            .text => |t| _ = cb(self.guest_app, 3, 0, 0, t.ptr, t.len),
            .end => _ = cb(self.guest_app, 4, 0, 0, &.{}, 0),
        }
    }

    pub fn onTouchEvent(self: *HmrHostApp, ev: runtime_mod.TouchEvent) !void {
        const cb = self.guest.vtable.on_touch_event orelse return;
        _ = cb(self.guest_app, ev.id, @backingInt(ev.kind), ev.position.x, ev.position.y);
    }

    pub fn onGestureEvent(self: *HmrHostApp, ev: runtime_mod.GestureEvent) !void {
        const cb = self.guest.vtable.on_gesture_event orelse return;
        switch (ev) {
            .zoom => |z| _ = cb(self.guest_app, 0, z),
            .rotate => |r| _ = cb(self.guest_app, 1, r),
            .commit => _ = cb(self.guest_app, 2, 0),
            .cancel => _ = cb(self.guest_app, 3, 0),
        }
    }
};

fn readAlignedSpirv(allocator: std.mem.Allocator, path: []const u8) ![]align(4) u8 {
    const path_z = try allocator.dupeSentinel(u8, path, 0);
    defer allocator.free(path_z);
    const fd = std.c.open(path_z.ptr, .{ .ACCMODE = .RDONLY }, @as(std.c.mode_t, 0));
    if (fd < 0) return error.FileNotFound;
    defer _ = std.c.close(fd);

    var tmp: std.ArrayList(u8) = .empty;
    defer tmp.deinit(allocator);
    var chunk: [16384]u8 = undefined;
    while (true) {
        const n = std.c.read(fd, &chunk, chunk.len);
        if (n < 0) return error.ReadFailed;
        if (n == 0) break;
        try tmp.appendSlice(allocator, chunk[0..@intCast(n)]);
    }
    if (tmp.items.len < 20 or (tmp.items.len & 3) != 0) return error.InvalidSpirv;
    const out = try allocator.alignedAlloc(u8, .@"4", tmp.items.len);
    @memcpy(out, tmp.items);
    return out;
}
