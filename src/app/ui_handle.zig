//! `zer0.Ui(Action)`: what an app uses to act on its window from outside
//! `view`: move focus, scroll, start timers, run work in the background.
//!
//! Get it from the `onStart` hook and keep it; it is valid until `deinit`.
//! Everything here may be called from any thread. Calls are queued and carried
//! out on the UI thread after the next build, so a key may name a widget that
//! only the coming build creates.
//!
//! ```zig
//! pub fn onStart(self: *App, handle: zer0.Ui(Action)) !void {
//!     self.ui = handle;
//!     self.ui.focus(.search);
//!     _ = self.ui.every(1000, .tick);
//! }
//! ```
const std = @import("std");
const ui = @import("../ui/root.zig");
const payload = @import("../ui/payload.zig");
const os = @import("../os/root.zig");
const services = @import("services.zig");
const color = @import("../core/root.zig").color;
const task_mod = @import("../reactive/task.zig");

pub const Task = task_mod.Task;
pub const TaskId = task_mod.TaskId;

pub const TimerId = enum(u64) { none = 0, _ };

/// A running `Ui.play` timeline.
pub const TimelineId = enum(u64) { none = 0, _ };

const motion_spec = ui.view.motion_spec;
pub const Channel = motion_spec.Channel;
pub const Curve = motion_spec.Curve;
pub const Keyframe = motion_spec.Keyframe;

/// A timeline step as queued: its key and keyframes are owned.
pub const StepData = struct {
    key: ui.Key,
    channel: Channel,
    to: [4]f32,
    from: ?f32,
    curve: Curve,
    at_ms: f32,
    after_previous: bool,
    keyframes: []Keyframe,

    fn deinit(self: StepData, a: std.mem.Allocator) void {
        freeKey(a, self.key);
        a.free(self.keyframes);
    }
};

/// The mark on a toast, and how urgently it is announced.
pub const ToastKind = enum(u8) { info, success, warning, failure };

/// New pixels for a part of a picture.
pub const TexturePart = struct {
    /// Where its left edge goes, in pixels of the picture.
    x: u32,
    /// Where its top edge goes.
    y: u32,
    /// How wide the part is.
    width: u32,
    /// How high it is.
    height: u32,
    /// As for `Window.setTexture`, but only those of the part.
    pixels: []const u8,
};

pub const Command = union(enum) {
    action: []u8,
    focus: ui.Key,
    focus_next: bool,
    blur,
    reveal: ui.Key,
    scroll: struct { key: ui.Key, x: ?f32, y: ?f32 },
    scroll_to_index: struct { key: ui.Key, index: usize, alignment: ui.virtual_list.ScrollAlign },
    direction: ui.props.Direction,
    set_text: struct { key: ui.Key, text: []u8, load: bool = false },
    text_history: struct { key: ui.Key, redo: bool },
    select: struct { key: ui.Key, start: usize, end: usize },
    timer: struct { id: TimerId, delay_ns: u64, repeat: bool, action: []u8 },
    cancel_timer: TimerId,
    toast: ToastData,
    close_toasts,
    announce: struct { text: []u8, urgent: bool },
    open: struct { key: ui.Key, open: bool },
    close_menus,
    repaint,
    /// Pixels for `ImageSource.texture`; null takes them away.
    texture: struct { id: u32, width: u32, height: u32, pixels: ?[]u8 },
    texture_part: struct { id: u32, part: TexturePart },
    /// A file dialog, opening, a notification or inhibiting.
    service: *services.Call,
    animate: struct { key: ui.Key, channel: Channel, to: [4]f32, curve: Curve, release: bool },
    play: struct { id: TimelineId, steps: []StepData, done: ?[]u8, cancelled: ?[]u8 },
    stop_timeline: TimelineId,
    burst: struct { key: ui.Key, count: u16 },
    /// Background work that returned; delivered unless it was cancelled.
    task_done: *task_mod.State,
    /// Density, text scale, solid surfaces or the app's own tokens.
    theme: ThemeCall,
    /// Minimise, maximise, close or retitle the window.
    window: WindowCall,

    pub fn deinit(self: Command, a: std.mem.Allocator) void {
        switch (self) {
            .action => |b| a.free(b),
            .focus, .reveal => |k| freeKey(a, k),
            .scroll => |c| freeKey(a, c.key),
            .scroll_to_index => |c| freeKey(a, c.key),
            .set_text => |c| {
                freeKey(a, c.key);
                a.free(c.text);
            },
            .select => |c| freeKey(a, c.key),
            .text_history => |c| freeKey(a, c.key),
            .timer => |c| a.free(c.action),
            .toast => |t| t.deinit(a),
            .announce => |c| a.free(c.text),
            .texture => |c| if (c.pixels) |p| a.free(p),
            .texture_part => |c| a.free(c.part.pixels),
            .open => |c| freeKey(a, c.key),
            .service => |c| c.destroy(),
            .animate => |c| freeKey(a, c.key),
            .burst => |c| freeKey(a, c.key),
            .task_done => |st| st.registry.drop(st),
            .window => |c| if (c == .title) a.free(c.title),
            .theme => |c| if (c == .tokens) {
                a.free(c.tokens.dark);
                a.free(c.tokens.light);
            },
            .play => |c| {
                for (c.steps) |st| st.deinit(a);
                a.free(c.steps);
                if (c.done) |b| a.free(b);
                if (c.cancelled) |b| a.free(b);
            },
            else => {},
        }
    }
};

pub const WindowCall = union(enum) {
    chrome: ui.widget.Chrome,
    title: []u8,
};

pub const ThemeCall = union(enum) {
    density: ui.style_tokens.Density,
    text_scale: ?f32,
    solid: ?bool,
    tokens: struct { dark: []ui.style_tokens.TokenDef, light: []ui.style_tokens.TokenDef },
};

pub const ToastData = struct {
    kind: ToastKind,
    title: []u8,
    body: []u8,
    label: []u8,
    action: ?[]u8,
    /// A second button, such as "View" beside "Undo".
    label2: []u8 = &.{},
    action2: ?[]u8 = null,
    duration_ns: u64,

    pub fn deinit(self: ToastData, a: std.mem.Allocator) void {
        a.free(self.title);
        a.free(self.body);
        a.free(self.label);
        if (self.action) |b| a.free(b);
        a.free(self.label2);
        if (self.action2) |b| a.free(b);
    }
};

fn freeKey(a: std.mem.Allocator, k: ui.Key) void {
    if (k == .text) a.free(k.text.bytes);
}

fn ownKey(a: std.mem.Allocator, key: anytype) !ui.Key {
    const k = ui.ids.normalizeKey(key);
    return if (k == .text) ui.Key.name(try a.dupe(u8, k.text.bytes)) else k;
}

/// The queue behind every `Ui(Action)`. Actions are kept as bytes so that a
/// hot-reloaded guest and its host can share one.
pub const Core = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    mutex: std.Io.Mutex = .init,
    queue: std.ArrayList(Command) = .empty,
    next_timer: u64 = 1,
    next_note: u32 = 1,
    /// Work started with `Ui.run` and `Ui.spawn`, and resources' fetches.
    tasks: task_mod.Registry,
    /// Interrupts the event loop's wait, see `connect`.
    wake_ctx: ?*anyopaque = null,
    wake_fn: ?*const fn (*anyopaque) void = null,
    /// A command was lost because memory ran out.
    dropped: bool = false,

    pub fn init(allocator: std.mem.Allocator, io: std.Io) Core {
        return .{ .allocator = allocator, .io = io, .tasks = .init(allocator, io) };
    }

    /// Stops background work first: it may still be about to report back.
    /// Results that came back and were not delivered are dropped.
    pub fn deinit(self: *Core) void {
        self.stopTasks();
        for (self.queue.items) |c| c.deinit(self.allocator);
        self.queue.deinit(self.allocator);
        self.tasks.deinit();
        self.* = undefined;
    }

    /// Cancel all background work and wait for it.
    pub fn stopTasks(self: *Core) void {
        self.tasks.stop();
    }

    /// `stopTasks`, and drop the results already queued, so no code of the
    /// work's is left to run (before a hot-reload swap unloads it).
    pub fn dropTasks(self: *Core) void {
        self.stopTasks();
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        var i: usize = 0;
        while (i < self.queue.items.len) {
            const c = self.queue.items[i];
            if (c == .task_done) {
                _ = self.queue.orderedRemove(i);
                c.deinit(self.allocator);
            } else i += 1;
        }
    }

    /// Route finished work to this queue. Called before each spawn, since
    /// `Core` is copied into place after `init`.
    pub fn bindTasks(self: *Core) void {
        self.tasks.post_ctx = self;
        self.tasks.post_fn = postTask;
    }

    fn postTask(raw: ?*anyopaque, st: *task_mod.State) void {
        const self: *Core = @ptrCast(@alignCast(raw.?));
        self.push(.{ .task_done = st });
    }

    pub fn push(self: *Core, cmd: anyerror!Command) void {
        const c = cmd catch return self.lost();
        {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            self.queue.append(self.allocator, c) catch {
                c.deinit(self.allocator);
                self.dropped = true;
                return;
            };
        }
        self.wake();
    }

    fn lost(self: *Core) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.dropped = true;
    }

    /// Say how to interrupt the event loop's wait. Work started before may
    /// already be finishing on another thread.
    pub fn connect(self: *Core, ctx: *anyopaque, wake_fn: *const fn (*anyopaque) void) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.wake_ctx = ctx;
        self.wake_fn = wake_fn;
    }

    /// Have the event loop look at the queue, from any thread.
    pub fn wake(self: *Core) void {
        self.mutex.lockUncancelable(self.io);
        const call = self.wake_fn;
        const ctx = self.wake_ctx;
        self.mutex.unlock(self.io);
        if (call) |f| f(ctx.?);
    }

    /// Move everything queued so far into `out`.
    pub fn take(self: *Core, out: *std.ArrayList(Command)) !void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        try out.appendSlice(self.allocator, self.queue.items);
        self.queue.clearRetainingCapacity();
    }

    pub fn pending(self: *Core) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.queue.items.len > 0;
    }

    fn newNote(self: *Core) services.NotificationId {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        defer self.next_note +%= 1;
        if (self.next_note == 0) self.next_note = 1;
        return @fromBackingInt(self.next_note);
    }

    fn newTimer(self: *Core) TimerId {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        defer self.next_timer += 1;
        return @fromBackingInt(@intCast(self.next_timer));
    }
};

/// Sends one component's actions to the app it is in. See `Ui.sender`.
pub fn Sender(comptime Action: type) type {
    return struct {
        core: *Core,
        send_fn: *const fn (*Core, Action) void,

        pub fn send(self: @This(), action: Action) void {
            self.send_fn(self.core, action);
        }
    };
}

/// The handle an app gets in `onStart`, for all that is not part of the view.
/// Small and safe to copy. Calls are queued, from any thread, and carried out
/// on the UI thread; text and actions are copied.
pub fn Ui(comptime Action: type) type {
    return struct {
        core: *Core,

        const Self = @This();

        /// A message for `toast`.
        pub const Toast = struct {
            /// The message.
            title: []const u8,
            /// More about it, in smaller text.
            body: []const u8 = "",
            /// The mark beside it, and how urgently it is announced.
            kind: ToastKind = .info,
            /// A button in the toast, such as "Undo".
            button: ?struct { label: []const u8, action: Action } = null,
            /// Another button after it.
            second: ?struct { label: []const u8, action: Action } = null,
            /// 0 keeps it until it is closed. The time stops while the pointer
            /// or keyboard focus is on a toast.
            duration_ms: u32 = 5000,
        };

        /// A handle that only sends, for a component with actions of its own:
        /// `wrap` puts them into the app's, as for `View.child`. It can be
        /// kept and used from any thread, as this one.
        ///
        /// ```zig
        /// self.picker.start(handle.sender(Picker.Action, wrapPicker));
        /// ```
        pub fn sender(self: Self, comptime ChildAction: type, comptime wrap: fn (ChildAction) Action) Sender(ChildAction) {
            return .{ .core = self.core, .send_fn = struct {
                fn send(c: *Core, action: ChildAction) void {
                    const parent: Self = .{ .core = c };
                    parent.send(wrap(action));
                }
            }.send };
        }

        /// Run `action` through `onAction` on the UI thread.
        pub fn send(self: Self, action: Action) void {
            const a = self.core.allocator;
            self.core.push(if (bytesOf(a, action)) |b| .{ .action = b } else |e| e);
        }

        /// Give a widget the keyboard focus, as if it had been tabbed to.
        pub fn focus(self: Self, key: anytype) void {
            self.core.push(if (ownKey(self.core.allocator, key)) |k| .{ .focus = k } else |e| e);
        }

        /// Move the focus on, as Tab does.
        pub fn focusNext(self: Self) void {
            self.core.push(.{ .focus_next = false });
        }

        /// Move the focus back, as Shift+Tab does.
        pub fn focusPrevious(self: Self) void {
            self.core.push(.{ .focus_next = true });
        }

        /// Leave no widget focused.
        pub fn blur(self: Self) void {
            self.core.push(.blur);
        }

        /// The time now, for `History.push` and measuring how long things
        /// take. It only goes forward and has nothing to do with the date.
        pub fn now(self: Self) @import("../core/root.zig").time.Instant {
            return .fromNs(@intCast(std.Io.Clock.awake.now(self.core.io).nanoseconds));
        }

        /// Give `id` pixels of the app's own, four bytes each (red, green,
        /// blue, alpha, in sRGB, the colours multiplied by alpha), row by row from the top, for an image with the source
        /// `.{ .texture = id }`. They are copied. Setting them again replaces
        /// the picture, so this also does for video or a plot.
        pub fn setTexture(self: Self, id: u32, width: u32, height: u32, rgba: []const u8) !void {
            const len = try std.math.mul(usize, try std.math.mul(usize, width, height), 4);
            if (len == 0 or rgba.len != len) return error.InvalidExtent;
            self.core.push(.{ .texture = .{ .id = id, .width = width, .height = height, .pixels = try self.core.allocator.dupe(u8, rgba) } });
        }

        /// Change only a part of what `setTexture` set.
        pub fn updateTexture(self: Self, id: u32, part: TexturePart) !void {
            const len = try std.math.mul(usize, try std.math.mul(usize, part.width, part.height), 4);
            if (len == 0 or part.pixels.len != len) return error.InvalidExtent;
            var kept = part;
            kept.pixels = try self.core.allocator.dupe(u8, part.pixels);
            self.core.push(.{ .texture_part = .{ .id = id, .part = kept } });
        }

        /// Free what `setTexture` set.
        pub fn removeTexture(self: Self, id: u32) void {
            self.core.push(.{ .texture = .{ .id = id, .width = 0, .height = 0, .pixels = null } });
        }

        /// Scroll whatever contains the widget until it is visible.
        pub fn reveal(self: Self, key: anytype) void {
            self.core.push(if (ownKey(self.core.allocator, key)) |k| .{ .reveal = k } else |e| e);
        }

        /// Scroll a container to an offset from its start, clamped to its content.
        pub fn scrollTo(self: Self, key: anytype, to: struct { x: ?f32 = null, y: ?f32 = null }) void {
            self.core.push(if (ownKey(self.core.allocator, key)) |k| .{ .scroll = .{ .key = k, .x = to.x, .y = to.y } } else |e| e);
        }

        /// Scroll a `virtualList` so that row `index` shows: `.nearest` scrolls
        /// as little as it takes, `.start`, `.center` and `.end` put the row
        /// there. Rows not built yet are found by their (estimated) heights.
        pub fn scrollToIndex(self: Self, key: anytype, index: usize, alignment: ui.virtual_list.ScrollAlign) void {
            self.core.push(if (ownKey(self.core.allocator, key)) |k| .{ .scroll_to_index = .{ .key = k, .index = index, .alignment = alignment } } else |e| e);
        }

        /// Lay the window out right to left (`.rtl`) or left to right, for
        /// everything without a `direction` of its own: when the language changes.
        pub fn setDirection(self: Self, dir: ui.props.Direction) void {
            self.core.push(.{ .direction = dir });
        }

        /// Replace the text in a field. The user can undo it. The field's
        /// `change` action does not fire.
        pub fn setText(self: Self, key: anytype, text: []const u8) void {
            self.core.push(self.setTextCommand(key, text, false));
        }

        /// Give a field another text to edit, such as a file just opened.
        /// Unlike `setText`, nothing before it can be undone, and the caret
        /// goes to the start. The field's `change` action does not fire.
        pub fn loadText(self: Self, key: anytype, text: []const u8) void {
            self.core.push(self.setTextCommand(key, text, true));
        }

        /// Undo the last edit in a field, as Ctrl+Z in it does: for an Edit
        /// menu. Its `change` action fires when there was one.
        pub fn undoText(self: Self, key: anytype) void {
            self.core.push(if (ownKey(self.core.allocator, key)) |k| .{ .text_history = .{ .key = k, .redo = false } } else |e| e);
        }

        /// Put back what `undoText` or Ctrl+Z took away.
        pub fn redoText(self: Self, key: anytype) void {
            self.core.push(if (ownKey(self.core.allocator, key)) |k| .{ .text_history = .{ .key = k, .redo = true } } else |e| e);
        }

        fn setTextCommand(self: Self, key: anytype, text: []const u8, load: bool) !Command {
            const a = self.core.allocator;
            const k = try ownKey(a, key);
            errdefer freeKey(a, k);
            return .{ .set_text = .{ .key = k, .text = try a.dupe(u8, text), .load = load } };
        }

        /// Select bytes `start..end` of a field; both are clamped to its text.
        pub fn selectText(self: Self, key: anytype, start: usize, end: usize) void {
            self.core.push(if (ownKey(self.core.allocator, key)) |k| .{ .select = .{ .key = k, .start = start, .end = end } } else |e| e);
        }

        /// Send `action` once, `ms` from now.
        pub fn after(self: Self, ms: u64, action: Action) TimerId {
            return self.startTimer(ms, false, action);
        }

        /// Send `action` every `ms` until cancelled.
        pub fn every(self: Self, ms: u64, action: Action) TimerId {
            return self.startTimer(@max(ms, 1), true, action);
        }

        fn startTimer(self: Self, ms: u64, repeat: bool, action: Action) TimerId {
            const id = self.core.newTimer();
            self.core.push(if (bytesOf(self.core.allocator, action)) |b|
                .{ .timer = .{ .id = id, .delay_ns = ms *| std.time.ns_per_ms, .repeat = repeat, .action = b } }
            else |e|
                e);
            return id;
        }

        /// Stop a timer. Harmless if it already fired.
        pub fn cancel(self: Self, id: TimerId) void {
            if (id != .none) self.core.push(.{ .cancel_timer = id });
        }

        /// Show a short message in the corner of the window.
        pub fn toast(self: Self, t: Toast) void {
            self.core.push(self.toastCommand(t));
        }

        fn toastCommand(self: Self, t: Toast) !Command {
            const a = self.core.allocator;
            const title = try a.dupe(u8, t.title);
            errdefer a.free(title);
            const body = try a.dupe(u8, t.body);
            errdefer a.free(body);
            const label = try a.dupe(u8, if (t.button) |b| b.label else "");
            errdefer a.free(label);
            const label2 = try a.dupe(u8, if (t.second) |b| b.label else "");
            errdefer a.free(label2);
            const action = if (t.button) |b| try bytesOf(a, b.action) else null;
            errdefer if (action) |b| a.free(b);
            return .{ .toast = .{
                .kind = t.kind,
                .title = title,
                .body = body,
                .label = label,
                .action = action,
                .label2 = label2,
                .action2 = if (t.second) |b| try bytesOf(a, b.action) else null,
                .duration_ns = @as(u64, t.duration_ms) * std.time.ns_per_ms,
            } };
        }

        /// Close every toast.
        pub fn closeToasts(self: Self) void {
            self.core.push(.close_toasts);
        }

        /// Minimise the window the view is in.
        pub fn minimizeWindow(self: Self) void {
            self.core.push(.{ .window = .{ .chrome = .minimize } });
        }

        /// Maximise the window, or restore it when it is maximised.
        pub fn toggleMaximize(self: Self) void {
            self.core.push(.{ .window = .{ .chrome = .maximize } });
        }

        /// Ask the window to close, as its close button would: the app's
        /// `onCloseRequested` still decides.
        pub fn closeWindow(self: Self) void {
            self.core.push(.{ .window = .{ .chrome = .close } });
        }

        /// Change the title the desktop shows.
        pub fn setWindowTitle(self: Self, title: []const u8) void {
            self.core.push(if (self.core.allocator.dupe(u8, title)) |t| .{ .window = .{ .title = t } } else |e| e);
        }

        /// How tightly the built-in widgets pack: row heights and paddings.
        pub fn setDensity(self: Self, density: ui.style_tokens.Density) void {
            self.core.push(.{ .theme = .{ .density = density } });
        }

        /// Draw text this much larger, icons as they are; null follows the desktop.
        pub fn setTextScale(self: Self, scale: ?f32) void {
            self.core.push(.{ .theme = .{ .text_scale = scale } });
        }

        /// Draw glass as solid surfaces; null follows the desktop.
        pub fn setReduceTransparency(self: Self, solid: ?bool) void {
            self.core.push(.{ .theme = .{ .solid = solid } });
        }

        /// The app's own tokens, beside the built-in ones of the dark and
        /// light themes. They are copied.
        pub fn defineTokens(self: Self, dark: []const ui.style_tokens.TokenDef, light: []const ui.style_tokens.TokenDef) void {
            const a = self.core.allocator;
            const d = a.dupe(ui.style_tokens.TokenDef, dark) catch |e| return self.core.push(e);
            const l = a.dupe(ui.style_tokens.TokenDef, light) catch |e| {
                a.free(d);
                return self.core.push(e);
            };
            self.core.push(.{ .theme = .{ .tokens = .{ .dark = d, .light = l } } });
        }

        /// Have a screen reader say `text`. `urgent` interrupts what it is saying.
        pub fn announce(self: Self, text: []const u8, urgent: bool) void {
            self.core.push(if (self.core.allocator.dupe(u8, text)) |t| .{ .announce = .{ .text = t, .urgent = urgent } } else |e| e);
        }

        /// Open or close a menu, select, combobox, date field or expander by its key.
        pub fn setOpen(self: Self, key: anytype, open: bool) void {
            self.core.push(if (ownKey(self.core.allocator, key)) |k| .{ .open = .{ .key = k, .open = open } } else |e| e);
        }

        /// Close every menu and popover.
        pub fn closeMenus(self: Self) void {
            self.core.push(.close_menus);
        }

        /// Draw another frame, for a canvas whose content changed without the
        /// view knowing.
        pub fn repaint(self: Self) void {
            self.core.push(.repaint);
        }

        /// Ask the user for files with the desktop's own dialog, kept above
        /// this window unless `options.parent` names another. `done` gets
        /// the result, accepted, cancelled or failed:
        ///
        /// ```zig
        /// self.ui.showFileDialog(.{ .title = "Open image", .filters = &.{.{ .name = "Images", .mimes = &.{"image/*"} }} }, .to(.picked));
        /// // in onAction:  .picked => |r| if (r.status == .accepted) for (r.paths) |p| try self.load(p),
        /// ```
        ///
        /// The paths are valid until `onAction` returns.
        pub fn showFileDialog(self: Self, options: os.FileDialogOptions, done: payload.Handler(Action, services.FileDialogResult)) void {
            self.service(.{ .file_dialog = options }, done.action);
        }

        /// Open a link with the user's default application. A `file:` URI
        /// opens the file. `done`, if given, hears whether it worked.
        pub fn openUri(self: Self, uri: []const u8, done: ?payload.Handler(Action, services.OpenResult)) void {
            self.service(.{ .open_uri = uri }, if (done) |d| d.action else null);
        }

        /// Open a local file or folder, or show it in the file manager.
        pub fn openPath(self: Self, path: []const u8, how: os.OpenHow, done: ?payload.Handler(Action, services.OpenResult)) void {
            self.service(.{ .open_path = .{ .path = path, .how = how } }, if (done) |d| d.action else null);
        }

        pub const NotifyOptions = struct {
            /// Hears clicks (`activated`, with the button id), closing and failure.
            done: ?payload.Handler(Action, services.NotificationResult) = null,
            /// Raise this window when the notification is clicked.
            raise: bool = true,
        };

        /// Show a desktop notification. The id closes it and comes back in
        /// `done`'s result.
        pub fn notify(self: Self, n: os.Notification, opts: NotifyOptions) services.NotificationId {
            const id = self.core.newNote();
            self.service(.{ .notify = .{ .id = id, .n = n, .raise = opts.raise } }, if (opts.done) |d| d.action else null);
            return id;
        }

        /// Take back a desktop notification sent with `notify`.
        pub fn closeNotification(self: Self, id: services.NotificationId) void {
            if (id != .none) self.service(.{ .close_notification = id }, null);
        }

        /// Keep the session from going idle, suspending or logging out while
        /// this window is open, for `reason`; an empty set lets go.
        pub fn setInhibit(self: Self, flags: os.Inhibit, reason: []const u8) void {
            self.service(.{ .inhibit = .{ .flags = flags, .reason = reason } }, null);
        }

        fn service(self: Self, what: services.Call.What, done: ?Action) void {
            const a = self.core.allocator;
            const bytes: ?[]u8 = if (done) |d| bytesOf(a, d) catch return self.core.push(error.OutOfMemory) else null;
            defer if (bytes) |b| a.free(b);
            self.core.push(if (services.Call.create(a, what, bytes)) |c| .{ .service = c } else |e| e);
        }

        /// Move a node's value to `to` along `curve`, from what it shows now,
        /// keeping any velocity it has. It stays there, whatever the view
        /// says, until `release`.
        ///
        /// ```zig
        /// self.ui.animate(.card, .translate_x, 120, .bouncy);
        /// ```
        pub fn animate(self: Self, key: anytype, channel: Channel, to: f32, curve: Curve) void {
            self.core.push(if (ownKey(self.core.allocator, key)) |k| .{ .animate = .{ .key = k, .channel = channel, .to = .{ to, 0, 0, 0 }, .curve = curve, .release = false } } else |e| e);
        }

        /// `animate` for `.background`, `.foreground` and `.border`.
        pub fn animateColor(self: Self, key: anytype, channel: Channel, to: color.Rgba, curve: Curve) void {
            self.core.push(if (ownKey(self.core.allocator, key)) |k| .{ .animate = .{ .key = k, .channel = channel, .to = .{ to.r, to.g, to.b, to.a }, .curve = curve, .release = false } } else |e| e);
        }

        /// Give `channel` back to the view, travelling to its value along `curve`.
        pub fn release(self: Self, key: anytype, channel: Channel, curve: Curve) void {
            self.core.push(if (ownKey(self.core.allocator, key)) |k| .{ .animate = .{ .key = k, .channel = channel, .to = @splat(0), .curve = curve, .release = true } } else |e| e);
        }

        /// One animation of a timeline.
        pub const Step = struct {
            target: ui.Key,
            channel: Channel,
            to: f32 = 0,
            /// The target of a colour channel.
            color: ?color.Rgba = null,
            /// Start here instead of at what shows.
            from: ?f32 = null,
            curve: Curve = .default,
            /// Play these instead of travelling to `to`. Times are from the
            /// step's start.
            keyframes: []const Keyframe = &.{},
            /// When it starts: from the timeline's start, or with
            /// `after_previous` from the end of the step before.
            at_ms: f32 = 0,
            after_previous: bool = false,
        };

        pub const PlayOptions = struct {
            /// Sent when every step has finished.
            done: ?Action = null,
            /// Sent instead when a node it moves goes away, or on `stop`.
            cancelled: ?Action = null,
        };

        /// Play steps in sequence or together. Steps keep their final value,
        /// as `animate` does. Stagger them with `zer0.ui.view.motion_spec.stagger`.
        ///
        /// ```zig
        /// _ = self.ui.play(&.{
        ///     .{ .target = .name("title"), .channel = .opacity, .from = 0, .to = 1 },
        ///     .{ .target = .name("card"), .channel = .translate_y, .from = 40, .to = 0, .after_previous = true },
        /// }, .{ .done = .intro_done });
        /// ```
        pub fn play(self: Self, steps: []const Step, opts: PlayOptions) TimelineId {
            const id: TimelineId = @fromBackingInt(@intCast(@backingInt(self.core.newTimer())));
            self.core.push(self.playCommand(id, steps, opts));
            return id;
        }

        fn playCommand(self: Self, id: TimelineId, steps: []const Step, opts: PlayOptions) !Command {
            const a = self.core.allocator;
            const owned = try a.alloc(StepData, steps.len);
            var n: usize = 0;
            errdefer {
                for (owned[0..n]) |st| st.deinit(a);
                a.free(owned);
            }
            for (steps) |st| {
                const k = try ownKey(a, st.target);
                errdefer freeKey(a, k);
                owned[n] = .{
                    .key = k,
                    .channel = st.channel,
                    .to = if (st.color) |c| .{ c.r, c.g, c.b, c.a } else .{ st.to, 0, 0, 0 },
                    .from = st.from,
                    .curve = st.curve,
                    .at_ms = st.at_ms,
                    .after_previous = st.after_previous,
                    .keyframes = try a.dupe(Keyframe, st.keyframes),
                };
                n += 1;
            }
            const done = if (opts.done) |d| try bytesOf(a, d) else null;
            errdefer if (done) |b| a.free(b);
            const cancelled = if (opts.cancelled) |c| try bytesOf(a, c) else null;
            return .{ .play = .{ .id = id, .steps = owned, .done = done, .cancelled = cancelled } };
        }

        /// Stop a timeline where it is. Its `cancelled` action is sent.
        pub fn stop(self: Self, id: TimelineId) void {
            if (id != .none) self.core.push(.{ .stop_timeline = id });
        }

        /// Emit `count` more dots from a `particles` node.
        pub fn burst(self: Self, key: anytype, count: u16) void {
            self.core.push(if (ownKey(self.core.allocator, key)) |k| .{ .burst = .{ .key = k, .count = count } } else |e| e);
        }

        /// Run `work` on another thread and send its result as an action:
        ///
        /// ```zig
        /// try self.ui.run(readConfig, .{path}, .to(.config_read));
        /// ```
        ///
        /// The result is what `work` returns. When that can be an error, the
        /// action carries `anyerror!T`: `config_read: anyerror!Config`. Work still running when the window closes
        /// is cancelled and waited for, so it must return soon after a
        /// cancelled I/O call. `spawn` does the same and can be cancelled.
        pub fn run(
            self: Self,
            comptime work: anytype,
            args: task_mod.ArgsOf(work),
            done: payload.Handler(Action, task_mod.PayloadOf(work)),
        ) !void {
            _ = try self.spawn(work, args, done, .{});
        }

        /// For `spawn`: which work it replaces and who owns it.
        pub fn SpawnOptions(comptime Result: type) type {
            return struct {
                /// Latest wins: starting work with the same key cancels
                /// the older one, whose result is then dropped.
                key: ?ui.Key = null,
                /// Tie the work to an owner (`Owner.token()`): when the
                /// owner unmounts, the work is cancelled.
                owner: u64 = 0,
                /// Frees a result that is dropped instead of delivered.
                discard: ?*const fn (Result) void = null,
            };
        }

        /// `run` that hands back a `TaskHandle` to cancel the work. When
        /// `work`'s first parameter is a `zer0.Task`, it gets one and should
        /// call `task.checkpoint()` between steps; `args` are the others.
        /// A cancelled task's result is dropped, never sent; so is one that
        /// comes back after the window closed or its owner unmounted.
        ///
        /// ```zig
        /// // hits: anyerror!Hits
        /// fn search(task: zer0.Task, query: []const u8) !Hits { ... try task.checkpoint(); ... }
        /// _ = try self.ui.spawn(search, .{q}, .to(.hits), .{ .key = .name("search") });
        /// ```
        pub fn spawn(
            self: Self,
            comptime work: anytype,
            args: task_mod.ArgsOf(work),
            done: payload.Handler(Action, task_mod.PayloadOf(work)),
            opts: SpawnOptions(task_mod.PayloadOf(work)),
        ) !TaskHandle {
            const R = task_mod.PayloadOf(work);
            const Pay = struct { action: Action, discard: ?*const fn (R) void };
            const Hooks = struct {
                pub fn deliver(p: *Pay, result: R, sink: *const task_mod.Sink) anyerror!void {
                    const act = payload.withPayload(Action, p.action, result) orelse return error.ActionPayloadMismatch;
                    try sink.dispatch(sink.ctx, if (@sizeOf(Action) > 0) std.mem.asBytes(&act) else &.{});
                }
                pub fn discard(p: *Pay, result: R) void {
                    if (p.discard) |f| f(result);
                }
            };
            self.core.bindTasks();
            const key: u64 = if (opts.key) |k| ui.ids.normalizeKey(k).hashOf() | 1 else 0;
            const id = try self.core.tasks.spawn(work, args, Pay{ .action = done.action, .discard = opts.discard }, Hooks, .{ .key = key, .owner = opts.owner });
            return .{ .tasks = &self.core.tasks, .id = id };
        }

        /// Cancel every task started with `key`.
        pub fn cancelKey(self: Self, key: anytype) void {
            self.core.tasks.cancelKey(ui.ids.normalizeKey(key).hashOf() | 1);
        }

        fn bytesOf(a: std.mem.Allocator, action: Action) ![]u8 {
            return a.dupe(u8, if (@sizeOf(Action) > 0) std.mem.asBytes(&action) else &.{});
        }
    };
}

/// Work started with `Ui.spawn`.
pub const TaskHandle = struct {
    tasks: *task_mod.Registry,
    id: TaskId,

    /// Stop wanting the result: the work sees it at its next checkpoint and
    /// whatever it returns is dropped. Harmless once it was delivered.
    pub fn cancel(self: TaskHandle) void {
        self.tasks.cancel(self.id);
    }

    /// Not yet delivered and not cancelled.
    pub fn isRunning(self: TaskHandle) bool {
        return self.tasks.isRunning(self.id);
    }
};

test "finished work wakes the event loop" {
    const Action = union(enum) { done, sum: u32 };
    const Loop = struct {
        woken: std.Io.Event = .unset,

        fn wake(raw: *anyopaque) void {
            const self: *@This() = @ptrCast(@alignCast(raw));
            self.woken.set(std.testing.io);
        }
        fn add(a: u32, b: u32) u32 {
            return a + b;
        }
    };
    var loop: Loop = .{};
    var core = Core.init(std.testing.allocator, std.testing.io);
    defer core.deinit();
    core.connect(&loop, Loop.wake);
    const h: Ui(Action) = .{ .core = &core };
    try h.run(Loop.add, .{ 2, 3 }, .to(.sum));
    try loop.woken.wait(std.testing.io);
}

test "calls are queued in order with their own copies" {
    const Action = union(enum) { tick, picked: u32 };
    var core = Core.init(std.testing.allocator, std.testing.io);
    defer core.deinit();
    const h: Ui(Action) = .{ .core = &core };
    var name = "note".*;
    h.setText(@as([]const u8, &name), "hello");
    name[0] = 'X';
    h.send(.{ .picked = 7 });
    const t = h.after(5, .tick);
    try std.testing.expect(t != .none and h.every(5, .tick) != t);
    h.toast(.{ .title = "Saved", .button = .{ .label = "Undo", .action = .tick } });

    var out: std.ArrayList(Command) = .empty;
    defer {
        for (out.items) |c| c.deinit(std.testing.allocator);
        out.deinit(std.testing.allocator);
    }
    try core.take(&out);
    try std.testing.expectEqual(@as(usize, 5), out.items.len);
    try std.testing.expect(out.items[0].set_text.key.eql(ui.Key.name("note")));
    try std.testing.expectEqualStrings("hello", out.items[0].set_text.text);
    try std.testing.expectEqualStrings("Undo", out.items[4].toast.label);
    try std.testing.expect(!core.pending() and !core.dropped);
}

test "background work reports back" {
    const Action = union(enum) { done: u64 };
    var core = Core.init(std.testing.allocator, std.testing.io);
    defer core.deinit();
    const h: Ui(Action) = .{ .core = &core };
    const W = struct {
        fn sum(n: u64) u64 {
            var t: u64 = 0;
            for (0..n + 1) |i| t += i;
            return t;
        }
    };
    try h.run(W.sum, .{100}, .to(.done));
    try core.tasks.group.await(std.testing.io);
    var out: std.ArrayList(Command) = .empty;
    defer {
        for (out.items) |c| c.deinit(std.testing.allocator);
        out.deinit(std.testing.allocator);
    }
    try core.take(&out);
    try std.testing.expectEqual(@as(usize, 1), out.items.len);
    const Got = struct {
        value: u64 = 0,
        fn dispatch(raw: *anyopaque, bytes: []const u8) anyerror!void {
            const g: *@This() = @ptrCast(@alignCast(raw));
            g.value = std.mem.bytesToValue(Action, bytes).done;
        }
    };
    var got: Got = .{};
    const st = out.items[0].task_done;
    out.clearRetainingCapacity();
    try st.registry.finish(st, &.{ .ctx = &got, .dispatch = Got.dispatch });
    try std.testing.expectEqual(@as(u64, 5050), got.value);
}
