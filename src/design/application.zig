//! The program: its windows, its theme, the clipboard and timers.
//!
//! ```zig
//! pub fn main(init: std.process.Init) !void {
//!     var app = zer0.Application.init(init.gpa, .{});
//!     defer app.deinit();
//!
//!     var counter: Counter = .{};
//!     _ = try app.open(&counter, .{ .title = "Counter" });
//!     try app.run();
//! }
//! ```
const std = @import("std");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const task = @import("../reactive/task.zig");
const ui_handle = @import("../app/ui_handle.zig");
const types = @import("../app/types.zig");
const os = @import("../os/types.zig");
const core_mod = @import("../core/root.zig");
const canvas = @import("canvas.zig");
const behaviour = @import("behaviour.zig");
const event_mod = @import("event.zig");
const key_mod = @import("key.zig");
const keep = @import("keep.zig");
const lower = @import("lower.zig");
const node = @import("node.zig");
const screen_mod = @import("screen.zig");
const services_mod = @import("services.zig");
const source = @import("source.zig");
const state = @import("../hmr/state.zig");
const theme_mod = @import("theme.zig");
const UI = @import("ui.zig").UI;
const builtin = @import("builtin");
const hosted = @import("build_options").hosted;

const Event = event_mod.Event;
const Theme = theme_mod.Theme;
const Owner = node.Owner;

const log = std.log.scoped(.zer0);

/// For a zer0 that is built to live in another program: set it before the app
/// starts.
pub var host_stage: *const Application.Stage = undefined;

pub const Material = types.MaterialDesc;
pub const Screen = screen_mod.Screen;
pub const Frame = screen_mod.Frame;
pub const RenderStats = screen_mod.RenderStats;
pub const MaterialId = ui.view.MaterialId;

/// Keep it in `main` and give its address to whoever needs it. It must not
/// move once a window is open.
pub const Application = struct {
    gpa: std.mem.Allocator,
    options: Options,
    /// The theme of every window. Change it with `setTheme`.
    theme: *const Theme,
    /// Themes read from files. A window may still show one that was replaced,
    /// and they are small, so they stay until the end.
    files: std.heap.ArenaAllocator,
    theme_file: ?ThemeFile = null,
    watcher: ?*Window = null,
    clipboard: Clipboard = .{},

    stage: *const Stage,
    /// What the stage keeps.
    engine: ?*anyopaque = null,
    own_io: ?*std.Io.Threaded = null,
    windows: std.ArrayList(*Window) = .empty,
    timers: std.ArrayList(Timer) = .empty,
    watches: std.ArrayList(Watch) = .empty,
    next_watch: u64 = 0,
    /// Goes up with everything that may have changed what windows show.
    version: u64 = 1,

    pub const Options = struct {
        /// It is not copied, so that `app.theme == &dark` tells which is on.
        theme: *const Theme = &theme_mod.light,
        /// The name of the app's `.desktop` file, by which the desktop finds
        /// its icon.
        app_id: [:0]const u8 = "zer0",
        /// Fonts to use by name, in `Theme.fonts` or `Font.named`.
        fonts: []const NamedFont = &.{},
        /// What to read files and run work with. Without one the application
        /// makes its own.
        io: ?std.Io = null,
        /// Ctrl+Shift+I opens the inspector, which shows how a window is
        /// built. Off, those keys are the app's.
        inspector: bool = builtin.mode == .debug,
    };

    /// What windows open on: the desktop, a test, a web page, or the program
    /// that loads this one again when its source changes.
    pub const Stage = struct {
        open: *const fn (*Window) anyerror!void,
        /// A window that did not go by itself when the application ends.
        end: *const fn (*Window) void = nothing,
        run: *const fn (*Application) anyerror!void = atOnce,
        deinit: *const fn (*Application) void = nothingMore,
        register_material: *const fn (*Application, Material) anyerror!MaterialId = anyMaterial,
        /// What the desktop prefers, also before there is a window.
        appearance: *const fn (*Application) os.Appearance = noAppearance,
        displays: *const fn (*Application) []const os.Display = noDisplays,

        fn nothing(_: *Window) void {}
        fn atOnce(_: *Application) anyerror!void {}
        fn nothingMore(_: *Application) void {}
        fn anyMaterial(_: *Application, _: Material) anyerror!MaterialId {
            return @fromBackingInt(0);
        }
        fn noAppearance(_: *Application) os.Appearance {
            return .{};
        }
        fn noDisplays(_: *Application) []const os.Display {
            return &.{};
        }
    };

    /// A font the app brings, for themes and styles to use by name.
    pub const NamedFont = struct {
        name: []const u8,
        /// A TrueType or OpenType file, which must stay around.
        source: source.Source,
        mono: bool = false,
    };

    /// Nothing is opened or connected to before the first `open`.
    pub fn init(gpa: std.mem.Allocator, options: Options) Application {
        return .{
            .gpa = gpa,
            .options = options,
            .theme = options.theme,
            .files = .init(gpa),
            .stage = if (hosted) host_stage else &@import("desktop.zig").stage,
        };
    }

    /// Closes what is still open. Windows from `open` are gone after this.
    pub fn deinit(self: *Application) void {
        for (self.windows.items) |window| window.end();
        self.stage.deinit(self);
        for (self.windows.items) |window| window.destroy();
        self.windows.deinit(self.gpa);
        self.timers.deinit(self.gpa);
        self.watches.deinit(self.gpa);
        self.files.deinit();
        self.clipboard.text.deinit(self.gpa);
        if (self.own_io) |own| {
            own.deinit();
            self.gpa.destroy(own);
        }
        self.* = undefined;
    }

    /// Open a window that shows `root`, a pointer to a struct with a
    /// `pub fn view(self: *const Root, ui: *zer0.UI(Root)) Node`. The struct
    /// belongs to the caller and must live until the window is closed. The
    /// result is good until `deinit`.
    pub fn open(self: *Application, root: anytype, options: WindowOptions) !*Window {
        try self.windows.ensureUnusedCapacity(self.gpa, 1);
        const window = try Window.create(self, .of(root), options);
        errdefer window.destroy();
        // Its `onOpen` runs in there, and may start timers or open another.
        self.windows.appendAssumeCapacity(window);
        errdefer _ = self.windows.orderedRemove(
            std.mem.findScalar(*Window, self.windows.items, window).?,
        );
        try self.stage.open(window);
        return window;
    }

    /// For zer0 itself.
    pub fn ioOf(self: *Application) !std.Io {
        if (self.options.io) |io| return io;
        if (self.own_io == null) {
            const own = try self.gpa.create(std.Io.Threaded);
            own.* = .init(self.gpa, .{});
            self.own_io = own;
        }
        return self.own_io.?.io();
    }

    /// Answer the user until the last window is closed.
    pub fn run(self: *Application) !void {
        try self.stage.run(self);
    }

    /// Close every window, which ends `run`.
    pub fn quit(self: *Application) void {
        for (self.windows.items) |window| window.close();
    }

    /// Change the look of every window. The theme is not copied.
    pub fn setTheme(self: *Application, theme: *const Theme) void {
        self.theme = theme;
        self.refresh();
    }

    /// Use a theme from a `.zon` file on disk, such as one a user wrote. It
    /// goes on top of `over`. With an error the theme stays as it is, and the
    /// log tells what is wrong in the file and where.
    pub fn loadTheme(self: *Application, path: []const u8, options: struct {
        over: ?*const Theme = null,
        /// Read it again whenever it is saved, to try things out.
        watch: bool = false,
    }) !void {
        const arena = self.files.allocator();
        const file: ThemeFile = .{
            .path = try arena.dupe(u8, path),
            .over = options.over orelse self.options.theme,
            .saved = try self.savedAt(path),
        };
        const theme = try self.readTheme(file);
        self.theme_file = if (options.watch) file else null;
        self.setTheme(theme);
        self.keepWatching();
    }

    fn readTheme(self: *Application, file: ThemeFile) !*const Theme {
        const arena = self.files.allocator();
        const text = try std.Io.Dir.cwd().readFileAllocOptions(
            try self.ioOf(),
            file.path,
            arena,
            .limited(1 << 20),
            .of(u8),
            0,
        );
        var problems: std.zon.parse.Diagnostics = undefined;
        const read = Theme.parse(arena, text, file.over, &problems) catch |err| {
            if (err == error.ParseZon) log.warn("{f}", .{problems.fmt(file.path)});
            return err;
        };
        const theme = try arena.create(Theme);
        theme.* = file.over.with(read);
        return theme;
    }

    fn savedAt(self: *Application, path: []const u8) !std.Io.Timestamp {
        const stat = try std.Io.Dir.cwd().statFile(try self.ioOf(), path, .{});
        return stat.mtime;
    }

    /// One of the windows looks at the file now and then.
    fn keepWatching(self: *Application) void {
        if (self.theme_file == null) return;
        if (self.watcher) |window| if (!window.closed) return;
        self.watcher = null;
        for (self.windows.items) |window| {
            const handle = window.handle orelse continue;
            _ = handle.every(500, .of(Application, void, self, checkThemeFile));
            self.watcher = window;
            return;
        }
    }

    fn checkThemeFile(self: *Application) void {
        const file = if (self.theme_file) |*file| file else return;
        // An editor may have it away for a moment while it saves.
        const saved = self.savedAt(file.path) catch return;
        if (std.meta.eql(saved, file.saved)) return;
        file.saved = saved;
        self.setTheme(self.readTheme(file.*) catch return);
    }

    /// A shader of the app for `UI.material`, compiled to SPIR-V. The id is
    /// good in every window.
    pub fn registerMaterial(self: *Application, material: Material) !MaterialId {
        return self.stage.register_material(self, material);
    }

    /// Whether the desktop is dark, wants less motion, and so on. After that
    /// `onAppearance` of a window's root tells of changes.
    pub fn appearance(self: *Application) os.Appearance {
        return self.stage.appearance(self);
    }

    /// The screens of this computer, with where they are and how large.
    pub fn displays(self: *Application) []const os.Display {
        return self.stage.displays(self);
    }

    /// Show what changed outside of a handler, in every window. After
    /// handlers, timers and finished work it happens by itself. See also
    /// `Window.refresh`.
    pub fn refresh(self: *Application) void {
        self.version += 1;
        for (self.windows.items) |window| {
            if (window.handle) |handle| handle.core.wake();
        }
    }

    // ---- later ----

    /// Call `then` on `owner` once, `ms` from now. `owner` is the root of a
    /// window or a component in one; when it goes away the timer does too.
    /// Starting a timer with the same key again replaces the first.
    pub fn after(
        self: *Application,
        owner: anytype,
        key: anytype,
        ms: u64,
        then: *const fn (*Pointee(@TypeOf(owner))) void,
    ) void {
        self.start(owner, key, ms, false, then);
    }

    /// As `after`, every `ms` until `cancel`.
    pub fn every(
        self: *Application,
        owner: anytype,
        key: anytype,
        ms: u64,
        then: *const fn (*Pointee(@TypeOf(owner))) void,
    ) void {
        self.start(owner, key, ms, true, then);
    }

    fn start(
        self: *Application,
        owner: anytype,
        key: anytype,
        ms: u64,
        repeats: bool,
        then: *const fn (*Pointee(@TypeOf(owner))) void,
    ) void {
        self.cancel(owner, key);
        const window = self.windowOf(.of(owner)) orelse
            return log.warn("a timer needs an open window", .{});
        const event = Event.of(Pointee(@TypeOf(owner)), void, owner, then);
        self.timers.ensureUnusedCapacity(self.gpa, 1) catch
            return log.err("no memory for a timer", .{});
        self.timers.appendAssumeCapacity(.{
            .owner = .of(owner),
            .key = keyHash(key),
            .window = window,
            .id = if (repeats)
                window.handle.?.every(ms, event)
            else
                window.handle.?.after(ms, event),
            .shown = window.owns(.of(owner)),
        });
    }

    /// Stop a timer. Harmless when there is none.
    pub fn cancel(self: *Application, owner: anytype, key: anytype) void {
        const who: Owner = .of(owner);
        const which = keyHash(key);
        for (self.timers.items, 0..) |timer, i| {
            if (timer.key != which or !std.meta.eql(timer.owner, who)) continue;
            timer.stop();
            _ = self.timers.swapRemove(i);
            return;
        }
    }

    // ---- files, pipes and sockets ----

    /// Call `then` on `owner` whenever there is something to read from `fd`:
    /// a pipe of another program, a terminal, a socket, a file watcher. It is
    /// called again until all is read, and when the other end was closed.
    ///
    /// `fd` stays the app's. Watching with the same key again replaces the
    /// first, and it ends with its owner, as a timer does. Stop it with
    /// `unwatch` before closing `fd`.
    pub fn watch(
        self: *Application,
        owner: anytype,
        key: anytype,
        fd: std.posix.fd_t,
        then: *const fn (*Pointee(@TypeOf(owner))) void,
    ) !void {
        self.unwatch(owner, key);
        const window = self.windowOf(.of(owner)) orelse return error.NoWindow;
        try self.watches.ensureUnusedCapacity(self.gpa, 1);
        if (window.frame) |frame| {
            if (!frame.calls.watch(frame.ctx, fd, true)) return error.OutOfMemory;
        }
        self.watches.appendAssumeCapacity(.{
            .serial = self.next_watch,
            .owner = .of(owner),
            .key = keyHash(key),
            .window = window,
            .fd = fd,
            .event = .of(Pointee(@TypeOf(owner)), void, owner, then),
            .shown = window.owns(.of(owner)),
        });
        self.next_watch += 1;
    }

    /// Stop what `watch` started. Harmless when there is none.
    pub fn unwatch(self: *Application, owner: anytype, key: anytype) void {
        const who: Owner = .of(owner);
        const which = keyHash(key);
        for (self.watches.items, 0..) |one, i| {
            if (one.key == which and std.meta.eql(one.owner, who)) return self.endWatch(i);
        }
    }

    fn endWatch(self: *Application, at: usize) void {
        const gone = self.watches.orderedRemove(at);
        for (self.watches.items) |other| if (other.fd == gone.fd) return;
        if (gone.window.frame) |frame| _ = frame.calls.watch(frame.ctx, gone.fd, false);
    }

    /// There is something to read. Every window hears of it, and calls those
    /// that are its own. They may stop themselves or others.
    fn readable(self: *Application, window: *Window, fd: std.posix.fd_t) !void {
        // A callback may remove earlier entries, moving itself down, or
        // append replacements. Visit only registrations older than the one
        // just called. orderedRemove keeps those in their original order.
        var before = self.next_watch;
        var handled = false;
        defer if (handled) self.refresh();
        var i = self.watches.items.len;
        while (i > 0) {
            i -= 1;
            if (i >= self.watches.items.len) continue;
            const one = self.watches.items[i];
            if (one.serial >= before or one.fd != fd or one.window != window) continue;
            before = one.serial;
            handled = true;
            try one.event.run();
        }
    }

    // ---- work on other threads ----

    /// Run `work` on another thread and call `done` on `owner` with what it
    /// returns:
    ///
    /// ```zig
    /// try self.app.background(self, readNotes, .{path}, notesRead);
    ///
    /// fn readNotes(path: []const u8) !Notes { ... }
    /// fn notesRead(self: *Studio, result: anyerror!Notes) void { ... }
    /// ```
    ///
    /// What `work` gets and returns is copied, so it may point only to things
    /// that stay. Work still running when the window closes is cancelled.
    pub fn background(
        self: *Application,
        owner: anytype,
        comptime work: anytype,
        args: task.ArgsOf(work),
        done: *const event_mod.Function(Pointee(@TypeOf(owner)), task.PayloadOf(work)),
    ) !void {
        const Result = task.PayloadOf(work);
        comptime event_mod.checkValue(Result);
        const window = self.windowOf(.of(owner)) orelse return error.NoWindow;
        const event = Event.of(Pointee(@TypeOf(owner)), Result, owner, done);
        try window.handle.?.run(work, args, .{ .action = event });
    }

    /// As `background`, for work where only the newest matters, such as a
    /// search while typing: starting it again with the same key drops what was
    /// running. When the first parameter of `work` is a `zer0.Task` it can ask
    /// that whether to go on, and `args` are the others.
    pub fn backgroundLatest(
        self: *Application,
        owner: anytype,
        key: anytype,
        comptime work: anytype,
        args: task.ArgsOf(work),
        done: *const event_mod.Function(Pointee(@TypeOf(owner)), task.PayloadOf(work)),
    ) !void {
        const Result = task.PayloadOf(work);
        comptime event_mod.checkValue(Result);
        const window = self.windowOf(.of(owner)) orelse return error.NoWindow;
        const event = Event.of(Pointee(@TypeOf(owner)), Result, owner, done);
        _ = try window.handle.?.spawn(work, args, .{ .action = event }, .{
            .key = .item(keyHash(key)),
        });
    }

    /// Drop what `backgroundLatest` started with this key.
    pub fn cancelBackground(self: *Application, owner: anytype, key: anytype) void {
        const window = self.windowOf(.of(owner)) orelse return;
        window.handle.?.cancelKey(ui.Key.item(keyHash(key)));
    }

    fn openWindow(self: *Application) ?*Window {
        for (self.windows.items) |window| if (!window.closed) return window;
        return null;
    }

    /// The window that shows `owner`, or any while none does yet. When two do,
    /// as while something moves to a new window, it is the newest.
    fn windowOf(self: *Application, owner: Owner) ?*Window {
        var any: ?*Window = null;
        var i = self.windows.items.len;
        while (i > 0) {
            i -= 1;
            const window = self.windows.items[i];
            if (window.closed or window.handle == null) continue;
            if (std.meta.eql(window.root.owner, owner) or window.owns(owner)) return window;
            any = window;
        }
        return any;
    }
};

const ThemeFile = struct {
    path: []const u8,
    over: *const Theme,
    saved: std.Io.Timestamp,
};

const Timer = struct {
    owner: Owner,
    key: u64,
    window: *Window,
    id: ui_handle.TimerId,
    /// Its owner has been in the window: when it is not any more, it is over.
    shown: bool,

    fn stop(self: Timer) void {
        if (self.window.handle) |handle| handle.cancel(self.id);
    }
};

const Watch = struct {
    serial: u64,
    owner: Owner,
    key: u64,
    window: *Window,
    fd: std.posix.fd_t,
    event: Event,
    /// As of a timer.
    shown: bool,
};

/// Text to paste elsewhere, and from elsewhere. Fields do this by themselves.
pub const Clipboard = struct {
    /// What was written last, when there is no desktop to keep it.
    text: std.ArrayList(u8) = .empty,
    /// Who waits for the text asked for last.
    request: u32 = 0,
    reader: ?Event = null,

    /// Ask for the text there is. `done` gets it, or null when there is none,
    /// and has to copy what it keeps.
    pub fn readText(
        self: *Clipboard,
        owner: anytype,
        done: *const fn (*Pointee(@TypeOf(owner)), ?[]const u8) void,
    ) !void {
        const app: *Application = @alignCast(@fieldParentPtr("clipboard", self));
        const window = app.openWindow() orelse return error.NoWindow;
        // A test has only what was written before.
        const frame = window.frame orelse return done(owner, self.text.items);
        self.reader = .of(Pointee(@TypeOf(owner)), ?[]const u8, owner, done);
        self.request = frame.calls.read_clipboard(frame.ctx);
    }

    fn answer(self: *Clipboard, data: os.ClipboardData) !bool {
        if (self.request != data.request) return false;
        const app: *Application = @alignCast(@fieldParentPtr("clipboard", self));
        const reader = self.reader orelse return false;
        self.reader = null;
        defer app.refresh();
        try reader.withPayload(data.bytes).?.run();
        return true;
    }

    pub fn writeText(self: *Clipboard, text: []const u8) !void {
        const app: *Application = @alignCast(@fieldParentPtr("clipboard", self));
        const window = app.openWindow() orelse return error.NoWindow;
        if (window.frame) |frame| {
            if (frame.calls.write_clipboard(frame.ctx, text)) return;
            return error.ClipboardFailed;
        }
        self.text.clearRetainingCapacity();
        try self.text.appendSlice(app.gpa, text);
    }
};

pub const WindowOptions = struct {
    /// In the title bar and the list of windows.
    title: []const u8 = "zer0",
    /// The size of what is inside when it opens, in logical pixels.
    width: u16 = 800,
    height: u16 = 600,
    /// How small it can be made. 0 is no limit.
    min_width: ?u16 = null,
    min_height: ?u16 = null,
    /// How large it can be made. 0 is no limit.
    max_width: ?u16 = null,
    max_height: ?u16 = null,
    /// Whether its size can be changed by hand.
    resizable: bool = true,
    /// `.custom` leaves the title bar to the app: see `UI.titleBar`.
    titlebar: enum { system, custom } = .system,
    /// What this window has different from the application's theme.
    theme: Theme = .{},
    /// Normal, maximised or full screen.
    mode: os.WindowMode = .normal,
    /// Close when Escape is pressed and nothing in the window wants it.
    close_on_escape: bool = false,
    /// The window it belongs to, for dialogs and tools. It stays above that
    /// one and closes with it.
    parent: ?*Window = null,
    /// Above the windows of other apps too, where the desktop allows it.
    always_on_top: bool = false,
    /// What is behind the window shows where the app draws nothing.
    transparent: bool = false,
    /// Blur what shows through a `transparent` window. KDE and recent GNOME
    /// do, and others with the Wayland protocol for it. Elsewhere nothing
    /// changes.
    blur_behind: bool = false,
    /// How round the corners are that the app draws for a `transparent`
    /// window, in pixels. The blur keeps within them.
    corner_radius: f32 = 0,
    /// For the list of windows, in the place of the icon of the `.desktop`
    /// file: a picture up to 1024 pixels wide, or an SVG.
    icon: ?source.Source = null,
    /// How colours mix where one is over another.
    blending: Blending = .linear,
    /// Off: it opens hidden, until `Window.setVisible`.
    visible: bool = true,
};

/// How colours mix where one is over another, as at the edges of letters.
pub const Blending = enum {
    /// As light does, which keeps soft edges even.
    linear,
    /// As browsers and most design programs do. Light text on a dark ground
    /// looks thinner.
    srgb,
};

/// An open window. Good until the application's `deinit`, closed or not.
pub const Window = struct {
    app: *Application,
    root: Root,
    options: WindowOptions,
    /// It is gone from the screen.
    closed: bool = false,
    /// Its `onOpen` was called.
    opened: bool = false,

    handle: ?ui_handle.Ui(Event) = null,
    screen: ?Screen = null,
    frame: ?Frame = null,
    /// What the stage keeps.
    place: ?*anyopaque = null,

    /// What the view returned lives in one of these until the build after
    /// the next: `shown` in `arenas[current]`, a new one in the other.
    arenas: [2]std.heap.ArenaAllocator,
    current: u1 = 0,
    /// The tree the engine has, and what else went into it.
    shown: ?Built = null,
    /// A tree made to compare with `shown` that was not the same, for the
    /// build that follows.
    pending: ?Built = null,
    keeper: keep.Keeper,
    core: node.Core,
    looks: node.Looks = .{},
    /// The application's theme with the window's own on top.
    theme: Theme = .{},
    theme_from: ?*const Theme = null,
    owners: std.ArrayList(Owner) = .empty,
    /// The themes of `UI.theme`, each with a place in the engine.
    scopes: std.ArrayList(*KeptScope) = .empty,
    fonts: std.AutoHashMapUnmanaged(u64, []const u8) = .empty,
    built: u64 = 0,
    /// `refresh` was called since.
    stale: bool = false,
    /// The view ran for something that `onFrame` has not seen.
    frame_hook_due: bool = false,
    /// The next view is for what `onFrame` did.
    refreshed_by_hook: bool = false,
    /// What was last heard from the desktop.
    focused: bool = true,
    pixel_scale: f32 = 1,
    blurred: bool = false,

    fn create(app: *Application, root: Root, options: WindowOptions) !*Window {
        const self = try app.gpa.create(Window);
        self.* = .{
            .app = app,
            .root = root,
            .options = options,
            .arenas = .{ .init(app.gpa), .init(app.gpa) },
            .keeper = .init(app.gpa),
            .core = undefined,
        };
        self.core = .{
            .arena = self.arenas[0].allocator(),
            .gpa = app.gpa,
            .keeper = &self.keeper,
            .looks = &self.looks,
            .theme = &self.theme,
            .draws_frame = options.titlebar == .custom,
        };
        return self;
    }

    fn destroy(self: *Window) void {
        const gpa = self.app.gpa;
        self.owners.deinit(gpa);
        for (self.scopes.items) |kept| gpa.destroy(kept);
        self.scopes.deinit(gpa);
        self.fonts.deinit(gpa);
        self.core.bound.deinit(gpa);
        self.keeper.deinit();
        for (&self.arenas) |*arena| arena.deinit();
        gpa.destroy(self);
    }

    /// Close it, without asking `onCloseRequested`.
    pub fn close(self: *Window) void {
        if (self.closed) return;
        const frame = self.frame orelse return self.end();
        frame.calls.close(frame.ctx);
        if (self.handle) |handle| handle.core.wake();
    }

    /// Close at once, which only a window without a frame can.
    fn end(self: *Window) void {
        if (self.closed) return;
        self.app.stage.end(self);
    }

    /// Show what changed outside of a handler, in this window only.
    /// `Application.refresh` is for what several of them show.
    pub fn refresh(self: *Window) void {
        self.stale = true;
        if (self.handle) |handle| handle.core.wake();
    }

    /// What it has done since it opened, to find out what something costs.
    pub fn stats(self: *const Window) RenderStats {
        const screen = self.screen orelse return .{};
        return screen.stats();
    }

    /// Milliseconds on a clock that only goes forward, for how long ago
    /// something was. In a test it is the clock of the test.
    pub fn now(self: *const Window) u64 {
        const screen = self.screen orelse return 0;
        return @intCast(@divTrunc(@max(0, screen.now()), std.time.ns_per_ms));
    }

    /// The title in the title bar and the list of windows.
    pub fn setTitle(self: *Window, title: []const u8) void {
        if (self.closed) return;
        if (self.frame) |frame| frame.calls.set_title(frame.ctx, title);
    }

    /// In the units of a style's pixels.
    pub fn resize(self: *Window, width: u16, height: u16) void {
        if (self.closed) return;
        if (self.frame) |frame| frame.calls.resize(frame.ctx, width, height);
    }

    /// How big what is inside is, in logical pixels.
    pub fn size(self: *const Window) core_mod.geometry.Size {
        const frame = self.frame orelse {
            return .init(@floatFromInt(self.options.width), @floatFromInt(self.options.height));
        };
        return frame.calls.size(frame.ctx);
    }

    /// How many pixels of the screen there are to a logical one, such as 1.5.
    /// It can change, see `onScale`.
    pub fn scale(self: *const Window) f32 {
        const frame = self.frame orelse return self.pixel_scale;
        return frame.calls.scale(frame.ctx);
    }

    /// Whether the keyboard goes to this window. See also `onFocus`.
    pub fn isFocused(self: *const Window) bool {
        const frame = self.frame orelse return self.focused;
        return frame.calls.is_focused(frame.ctx);
    }

    /// Whether the desktop blurs what is behind it now, as `blur_behind`
    /// asks for. Where it does not, text may need a more solid background.
    /// On X11 only KDE tells.
    pub fn blursBehind(self: *const Window) bool {
        const frame = self.frame orelse return false;
        return frame.calls.blurs_behind(frame.ctx);
    }

    /// Turn `blur_behind` on or off. The window has to be `transparent`.
    pub fn setBlurBehind(self: *Window, on: bool) void {
        if (self.closed or !self.options.transparent) return;
        if (self.frame) |frame| frame.calls.set_blur_behind(frame.ctx, on);
    }

    /// Put its top left corner here on the desktop. X11 does as it is told,
    /// Wayland lets no app decide.
    pub fn moveTo(self: *Window, x: f32, y: f32) void {
        if (self.closed) return;
        if (self.frame) |frame| frame.calls.move_to(frame.ctx, x, y);
    }

    /// Hide it without closing it, or show it again.
    pub fn setVisible(self: *Window, visible: bool) void {
        if (self.closed) return;
        if (self.frame) |frame| frame.calls.set_visible(frame.ctx, visible);
    }

    /// Let the pointer that was just pressed resize the window by this edge,
    /// for a frame the app draws itself.
    pub fn startResize(self: *Window, edge: os.ResizeEdge) void {
        if (self.closed) return;
        if (self.frame) |frame| frame.calls.start_resize(frame.ctx, edge);
    }

    /// Normal, maximised or full screen.
    pub fn mode(self: *const Window) os.WindowMode {
        const frame = self.frame orelse return self.options.mode;
        return frame.calls.mode(frame.ctx);
    }

    /// Maximise, minimise, fill the screen, or go back to `.normal`.
    pub fn setMode(self: *Window, wanted: os.WindowMode) void {
        if (self.frame) |frame| frame.calls.set_mode(frame.ctx, wanted);
    }

    /// Bring it to the front and give it the keyboard, if the desktop lets it.
    pub fn activate(self: *Window) void {
        if (self.frame) |frame| frame.calls.activate(frame.ctx);
    }

    /// As `activate`, with a token another program handed over, such as one
    /// that asked this one to open a file. Wayland needs it.
    pub fn activateWith(self: *Window, token: []const u8) void {
        if (self.frame) |frame| frame.calls.activate_with(frame.ctx, token);
    }

    /// Let the pointer that was just pressed move the window. `UI.titleBar`
    /// and `.moves_window` do this by themselves.
    pub fn startMove(self: *Window) void {
        if (self.closed) return;
        if (self.frame) |frame| frame.calls.start_move(frame.ctx);
    }

    /// Open the desktop's own menu for the window, here in it.
    pub fn showMenu(self: *Window, x: f32, y: f32) void {
        if (self.closed) return;
        if (self.frame) |frame| frame.calls.show_menu(frame.ctx, x, y);
    }

    /// Another icon in the list of windows. Null is that of the app.
    pub fn setIcon(self: *Window, icon: ?source.Source) !void {
        const frame = self.frame orelse return;
        const from = if (icon) |*one| one else null;
        if (!frame.calls.set_icon(frame.ctx, from)) return error.BadIcon;
    }

    /// How much room words take, with the same options as on a canvas. For
    /// finding the letter that was clicked, and the place of a caret.
    pub fn measureText(
        self: *Window,
        options: canvas.MeasureOptions,
    ) core_mod.geometry.Size {
        const screen = self.screen orelse return .init(0, 0);
        return screen.measureText(options.value, options.lettering(.{
            .theme = &self.theme,
            .services = self.services(),
        }));
    }

    fn services(self: *Window) lower.Services {
        return .{ .ctx = self, .font = loadFont, .scope = enterScope };
    }

    /// Ask for the user's attention without taking it.
    pub fn requestAttention(self: *Window) void {
        if (self.frame) |frame| frame.calls.request_attention(frame.ctx);
    }

    /// Lay it out from right to left, or back.
    pub fn setDirection(self: *Window, direction: ui.props.Direction) void {
        if (self.handle) |handle| handle.setDirection(direction);
    }

    // Methods, not `pub const toast = Services.toast`, for completion in editors:
    // see the same in `UI`.
    const Services = services_mod.Services(Window);

    /// A short message in the corner, which goes away by itself.
    pub fn toast(self: *Window, message: []const u8) void {
        return Services.toast(self, message);
    }

    /// As `toast`, with a mark, more words, or buttons that call a
    /// function of `owner`:
    ///
    /// ```zig
    /// window.toastWith(self, .{
    ///     .title = "Note deleted",
    ///     .action = "Undo",
    ///     .onAction = undo,
    /// });
    /// ```
    pub fn toastWith(self: *Window, owner: anytype, options: services_mod.Toast(Pointee(@TypeOf(owner)))) void {
        return Services.toastWith(self, owner, options);
    }

    /// Close all of them.
    pub fn closeToasts(self: *Window) void {
        return Services.closeToasts(self);
    }

    /// Have screen readers say something that is not on the screen.
    pub fn announce(self: *Window, text: []const u8, options: services_mod.AnnounceOptions) void {
        return Services.announce(self, text, options);
    }

    /// Give a control the keyboard.
    pub fn focus(self: *Window, key: anytype) void {
        return Services.focus(self, key);
    }

    /// As Tab does.
    pub fn focusNext(self: *Window) void {
        return Services.focusNext(self);
    }

    /// As Shift+Tab does.
    pub fn focusPrevious(self: *Window) void {
        return Services.focusPrevious(self);
    }

    /// Scroll until something is in sight.
    pub fn reveal(self: *Window, key: anytype) void {
        return Services.reveal(self, key);
    }

    /// Scroll to a place, in pixels. Null leaves that way as it is.
    pub fn scrollTo(self: *Window, key: anytype, to: services_mod.ScrollTarget) void {
        return Services.scrollTo(self, key, to);
    }

    /// Scroll a `UI.list` to one of its rows.
    pub fn scrollToRow(self: *Window, key: anytype, row: usize, where: services_mod.ScrollAlign) void {
        return Services.scrollToRow(self, key, row, where);
    }

    /// Open or close a menu, popover, `disclosure` or `treeItem`.
    pub fn setOpen(self: *Window, key: anytype, is_open: bool) void {
        return Services.setOpen(self, key, is_open);
    }

    /// Close every menu and popover.
    pub fn closeMenus(self: *Window) void {
        return Services.closeMenus(self);
    }

    /// Select a part of the text in a field, in bytes.
    pub fn selectText(self: *Window, key: anytype, first: usize, last: usize) void {
        return Services.selectText(self, key, first, last);
    }

    /// Undo in the text field with this key.
    pub fn undoText(self: *Window, key: anytype) void {
        return Services.undoText(self, key);
    }

    /// Redo in the text field with this key.
    pub fn redoText(self: *Window, key: anytype) void {
        return Services.redoText(self, key);
    }

    /// Put another text in a field and forget its undo steps, for when it
    /// shows another document.
    pub fn loadText(self: *Window, key: anytype, text: []const u8) void {
        return Services.loadText(self, key, text);
    }

    /// Move something, whatever the view says, until `release`.
    pub fn animate(self: *Window, key: anytype, channel: services_mod.Channel, to: f32, curve: behaviour.Curve) void {
        return Services.animate(self, key, channel, to, curve);
    }

    /// As `animate`, for a colour.
    pub fn animateColor(
        self: *Window,
        key: anytype,
        channel: services_mod.Channel,
        to: services_mod.Color,
        curve: behaviour.Curve,
    ) void {
        return Services.animateColor(self, key, channel, to, curve);
    }

    /// Let something go back to where the view has it.
    pub fn release(self: *Window, key: anytype, channel: services_mod.Channel, curve: behaviour.Curve) void {
        return Services.release(self, key, channel, curve);
    }

    /// Play movements one after the other or together. Things stay where
    /// they end up, as with `animate`. `owner` is the one whose keys these
    /// are and whose function is called at the end.
    pub fn play(
        self: *Window,
        owner: anytype,
        steps: []const services_mod.Step(key_mod.KeyOf(Pointee(@TypeOf(owner)))),
        options: services_mod.PlayOptions(Pointee(@TypeOf(owner))),
    ) services_mod.TimelineId {
        return Services.play(self, owner, steps, options);
    }

    /// Stop a `play` where it is.
    pub fn stop(self: *Window, timeline: services_mod.TimelineId) void {
        return Services.stop(self, timeline);
    }

    /// That many dots at once from a `UI.particles`.
    pub fn burst(self: *Window, key: anytype, count: u16) void {
        return Services.burst(self, key, count);
    }

    /// Pixels to show with `Source{ .texture = id }`, row by row from the
    /// top, four bytes each: red, green and blue, already multiplied by
    /// alpha, and alpha. Setting them again changes the picture wherever
    /// it is shown.
    pub fn setTexture(self: *Window, id: u32, width: u32, height: u32, rgba: []const u8) !void {
        return Services.setTexture(self, id, width, height, rgba);
    }

    /// Change only a part of it, such as the line of a terminal that got
    /// new text. Less goes to the graphics card than with `setTexture`.
    pub fn updateTexture(self: *Window, id: u32, part: services_mod.TexturePart) !void {
        return Services.updateTexture(self, id, part);
    }

    /// Free what `setTexture` was given.
    pub fn removeTexture(self: *Window, id: u32) void {
        return Services.removeTexture(self, id);
    }

    /// Ask for a file, several, a folder, or where to save, with the
    /// desktop's own dialog:
    ///
    /// ```zig
    /// window.askForFile(self, .{ .title = "Open image" }, picked);
    ///
    /// fn picked(self: *Editor, result: zer0.FileResult) void {
    ///     if (result.status != .accepted) return;
    ///     for (result.paths) |path| self.open(path);
    /// }
    /// ```
    pub fn askForFile(
        self: *Window,
        owner: anytype,
        options: services_mod.FileDialog,
        done: *const fn (*Pointee(@TypeOf(owner)), services_mod.FileResult) void,
    ) void {
        return Services.askForFile(self, owner, options, done);
    }

    /// Open a link in the browser, or whatever opens it.
    pub fn openUri(self: *Window, uri: []const u8) void {
        return Services.openUri(self, uri);
    }

    /// Open a file or folder with the app it belongs to.
    pub fn openPath(self: *Window, path: []const u8) void {
        return Services.openPath(self, path);
    }

    /// Show a file in the file manager.
    pub fn showInFolder(self: *Window, path: []const u8) void {
        return Services.showInFolder(self, path);
    }

    /// A notification of the desktop, which is there when the window is
    /// not. A click on it raises the window.
    pub fn notify(self: *Window, notification: services_mod.Notification) services_mod.NotificationId {
        return Services.notify(self, notification);
    }

    /// As `notify`, and `done` hears of clicks and of its closing.
    pub fn notifyWith(
        self: *Window,
        owner: anytype,
        notification: services_mod.Notification,
        done: *const fn (*Pointee(@TypeOf(owner)), services_mod.NotificationResult) void,
    ) services_mod.NotificationId {
        return Services.notifyWith(self, owner, notification, done);
    }

    /// Take a notification of `notifyWith` back.
    pub fn closeNotification(self: *Window, id: services_mod.NotificationId) void {
        return Services.closeNotification(self, id);
    }

    /// Keep the computer from sleeping or blanking the screen while the
    /// window is open, and say why. `.{}` lets go again.
    pub fn inhibit(self: *Window, what: services_mod.Inhibit, reason: []const u8) void {
        return Services.inhibit(self, what, reason);
    }

    fn owns(self: *const Window, owner: Owner) bool {
        for (self.owners.items) |o| if (std.meta.eql(o, owner)) return true;
        return false;
    }

    /// For zer0 itself.
    pub fn engineOptions(self: *Window) types.WindowOptions {
        const o = self.options;
        self.takeTheme();
        const backdrop = theme_mod.backdropOf(&self.theme, o.transparent);
        return .{
            .title = o.title,
            .app_id = self.app.options.app_id,
            .width = o.width,
            .height = o.height,
            .min_width = o.min_width,
            .min_height = o.min_height,
            .max_width = o.max_width,
            .max_height = o.max_height,
            .resizable = o.resizable,
            .custom_chrome = o.titlebar == .custom,
            .mode = o.mode,
            .escape_quits = o.close_on_escape,
            .always_on_top = o.always_on_top,
            .transparent = o.transparent,
            .blur_behind = o.blur_behind and o.transparent,
            .corner_radius = o.corner_radius,
            .linear_blending = o.blending == .linear,
            .inspector = self.app.options.inspector,
            .visible = o.visible,
            .clear_color = backdrop,
        };
    }

    /// Tell the app, once.
    fn open(self: *Window) void {
        if (self.opened) return;
        self.opened = true;
        self.pixel_scale = self.scale();
        self.blurred = self.blursBehind();
        self.root.on_open(self.root.pointer, self);
    }

    fn takeTheme(self: *Window) void {
        self.theme = self.app.theme.with(self.options.theme).complete();
        self.core.looks_version += 1;
    }

    /// A tree the view returned, and what else lowering it depends on.
    const Built = struct {
        root: node.Node,
        looks_version: u64,
        maximized: bool,
        draws_frame: bool,
        /// Some part has a theme of its own, which is not compared.
        themed: bool,

        fn sameAs(self: *const Built, other: *const Built, theme: *const Theme) bool {
            return !self.themed and !other.themed and self.looks_version == other.looks_version and
                self.maximized == other.maximized and self.draws_frame == other.draws_frame and
                @import("same.zig").same(theme, self.root, other.root);
        }
    };

    /// Run the app's view into the arena not in use.
    fn makeTree(self: *Window) !Built {
        const spare = &self.arenas[1 - self.current];
        _ = spare.reset(.retain_capacity);
        self.looks.clear();
        const core = &self.core;
        core.arena = spare.allocator();
        core.bound.clearRetainingCapacity();
        core.owners = .empty;
        core.failed = null;
        core.themed = false;
        core.recent = @splat(null);
        try core.owners.append(core.arena, self.root.owner);
        const root = self.root.view(self.root.pointer, core);
        if (core.failed) |err| return err;
        return .{
            .root = root,
            .looks_version = core.looks_version,
            .maximized = core.maximized,
            .draws_frame = core.draws_frame,
            .themed = core.themed,
        };
    }

    /// Whether the view now returns what the engine has already, in which
    /// case there is nothing to build. Otherwise the new tree is kept for
    /// `build`, which comes next.
    fn viewUnchanged(self: *Window) !bool {
        self.pending = null;
        const made = try self.makeTree();
        const shown = if (self.shown) |*s| s else {
            self.pending = made;
            return false;
        };
        if (!made.sameAs(shown, self.core.theme)) {
            self.pending = made;
            return false;
        }
        // What was just made goes; the engine keeps what it has.
        self.core.arena = self.arenas[self.current].allocator();
        try self.keepOwners();
        return true;
    }

    /// Run the app's view and hand the result to the engine.
    fn build(self: *Window, v: *ui.View(Event)) !void {
        const made = if (self.pending) |p| p else try self.makeTree();
        self.pending = null;
        // The engine's tree is unknown from here until lowering ends well.
        self.shown = null;
        for (self.scopes.items) |kept| kept.used = false;
        try lower.window(v, &self.core, self.services(), made.root, self.options.transparent);
        self.current = 1 - self.current;
        self.shown = made;
        try self.keepOwners();
    }

    fn keepOwners(self: *Window) !void {
        const core = &self.core;
        self.owners.clearRetainingCapacity();
        try self.owners.appendSlice(self.app.gpa, core.owners.items);
        core.owners = .empty;
        self.endTimers();
        self.endWatches();
    }

    /// Those that were asked for before the window was there.
    fn startWatches(self: *Window) void {
        const frame = self.frame.?;
        for (self.app.watches.items) |one| {
            if (one.window != self or frame.calls.watch(frame.ctx, one.fd, true)) continue;
            log.warn("file descriptor {d} is not watched: out of memory", .{one.fd});
        }
    }

    /// As `endTimers`.
    fn endWatches(self: *Window) void {
        const watches = &self.app.watches;
        var i = watches.items.len;
        while (i > 0) {
            i -= 1;
            const one = &watches.items[i];
            if (one.window != self) continue;
            if (self.owns(one.owner)) one.shown = true else if (one.shown) self.app.endWatch(i);
        }
    }

    /// Stop the timers of components that are not in the window any more.
    fn endTimers(self: *Window) void {
        const timers = &self.app.timers;
        var i: usize = 0;
        while (i < timers.items.len) {
            const timer = &timers.items[i];
            const here = self.owns(timer.owner);
            if (timer.window != self or here or !timer.shown) {
                if (timer.window == self and here) timer.shown = true;
                i += 1;
                continue;
            }
            timer.stop();
            _ = timers.swapRemove(i);
        }
    }

    const KeptScope = struct {
        theme: Theme,
        id: ui.ids.ThemeId,
        /// By the build in progress.
        used: bool,
    };

    fn enterScope(raw: *anyopaque, wanted: *const Theme) anyerror!lower.Scope {
        const self: *Window = @ptrCast(@alignCast(raw));
        const theme = wanted.complete();
        for (self.scopes.items) |kept| {
            if (!std.meta.eql(kept.theme, theme)) continue;
            kept.used = true;
            return .{ .theme = &kept.theme, .id = kept.id };
        }
        const screen = self.screen.?;
        const dark = theme.isDark();
        const tokens = theme.tokens();
        // A theme that changes takes the place of what it was before.
        for (self.scopes.items) |kept| {
            if (kept.used) continue;
            try screen.replaceTheme(kept.id, dark, &tokens);
            self.core.looks_version += 1;
            kept.theme = theme;
            kept.used = true;
            return .{ .theme = &kept.theme, .id = kept.id };
        }
        const gpa = self.app.gpa;
        try self.scopes.ensureUnusedCapacity(gpa, 1);
        const kept = try gpa.create(KeptScope);
        errdefer gpa.destroy(kept);
        kept.* = .{
            .theme = theme,
            .id = try screen.publishTheme(dark, &tokens),
            .used = true,
        };
        self.scopes.appendAssumeCapacity(kept);
        return .{ .theme = &kept.theme, .id = kept.id };
    }

    /// The fonts of the application, under the names it gave them.
    fn loadNamedFonts(self: *Window) !void {
        for (self.app.options.fonts) |font| {
            self.addFont(font.source, font.name, font.mono) catch |err| {
                log.err("cannot load the font {s}: {s}", .{ font.name, @errorName(err) });
            };
        }
    }

    fn loadFont(raw: *anyopaque, font: source.Font) []const u8 {
        const self: *Window = @ptrCast(@alignCast(raw));
        return self.fontFamily(font) catch |err| {
            log.err("cannot load a font: {s}", .{@errorName(err)});
            return "";
        };
    }

    fn fontFamily(self: *Window, font: source.Font) ![]const u8 {
        const from = font.source.?;
        // A font file is told by where it is: hashing it would take longer
        // than the rest of the view.
        var hash = std.hash.Wyhash.init(0);
        switch (from) {
            .path => |path| hash.update(path),
            .texture => return error.NotAFont,
            .data, .embedded => |bytes| {
                hash.update(std.mem.asBytes(&bytes.ptr));
                hash.update(std.mem.asBytes(&bytes.len));
            },
        }
        const id = hash.final();
        if (self.fonts.get(id)) |family| return family;

        var buffer: [32]u8 = undefined;
        const name = try std.fmt.bufPrint(&buffer, "zer0-font-{x}", .{id});
        const family = try self.keeper.text(name);
        // Kept even when it cannot be read, to say so once and not each time.
        try self.fonts.put(self.app.gpa, id, family);
        try self.addFont(from, family, font.family == .mono);
        return family;
    }

    fn addFont(self: *Window, from: source.Source, family: []const u8, mono: bool) !void {
        const screen = self.screen.?;
        switch (from) {
            .texture => return error.NotAFont,
            .data, .embedded => |bytes| try screen.loadFont(bytes, family, mono),
            .path => |path| {
                const gpa = self.app.gpa;
                const bytes = try std.Io.Dir.cwd().readFileAlloc(
                    try self.app.ioOf(),
                    path,
                    gpa,
                    .limited(32 << 20),
                );
                defer gpa.free(bytes);
                try screen.loadFont(bytes, family, mono);
            },
        }
    }
};

/// An app's struct without its type.
const Root = struct {
    pointer: *anyopaque,
    reload: if (hosted) Reload else void,
    owner: Owner,
    view: *const fn (*anyopaque, *node.Core) node.Node,
    may_close: *const fn (*anyopaque) bool,
    on_close: *const fn (*anyopaque) void,
    on_open: *const fn (*anyopaque, *Window) void,
    on_key: ?*const fn (*anyopaque, ui.KeyEvent) bool,
    on_drop: ?*const fn (*anyopaque, types.OsDropEvent) void,
    on_appearance: ?*const fn (*anyopaque, os.Appearance) void,
    on_focus: ?*const fn (*anyopaque, bool) void,
    on_scale: ?*const fn (*anyopaque, f32) void,
    on_desktop_gone: ?*const fn (*anyopaque) void,
    on_event: ?*const fn (*anyopaque, os.Event) void,
    on_update: ?*const fn (*anyopaque) void,
    on_frame: ?*const fn (*anyopaque) void,

    /// How hot reload takes its state to the next library.
    const Reload = struct {
        schema: u64,
        capture: *const fn (*anyopaque, *state.StateBag) anyerror!void,
        restore: *const fn (*anyopaque, *const state.StateBag) anyerror!usize,

        fn of(comptime App: type) Reload {
            const Calls = struct {
                fn capture(raw: *anyopaque, bag: *state.StateBag) anyerror!void {
                    try state.capture(App, "", @ptrCast(@alignCast(raw)), bag);
                }
                fn restore(raw: *anyopaque, bag: *const state.StateBag) anyerror!usize {
                    return state.restore(App, "", @ptrCast(@alignCast(raw)), bag);
                }
            };
            return .{
                .schema = state.schemaOf(App),
                .capture = Calls.capture,
                .restore = Calls.restore,
            };
        }
    };

    fn of(root: anytype) Root {
        const App = Pointee(@TypeOf(root));
        if (@typeInfo(@TypeOf(root)).pointer.attrs.@"const") {
            @compileError("open takes a pointer to a var: handlers change it");
        }
        if (!@hasDecl(App, "view")) @compileError(@typeName(App) ++ " needs a pub fn view");
        const Calls = struct {
            /// These may fail, and it goes the way of a handler's error.
            fn settle(raw: *anyopaque, result: anytype) void {
                if (@TypeOf(result) == void) return;
                result catch |err| {
                    const app: *App = @ptrCast(@alignCast(raw));
                    event_mod.report(app, err);
                };
            }
            fn view(raw: *anyopaque, core: *node.Core) node.Node {
                const app: *App = @ptrCast(@alignCast(raw));
                var of_app: UI(App) = .{ .core = core, .target = app };
                return app.view(&of_app);
            }
            fn mayClose(raw: *anyopaque) bool {
                if (!@hasDecl(App, "onCloseRequested")) return true;
                return App.onCloseRequested(@ptrCast(@alignCast(raw)));
            }
            fn onOpen(raw: *anyopaque, window: *Window) void {
                if (!@hasDecl(App, "onOpen")) return;
                settle(raw, App.onOpen(@ptrCast(@alignCast(raw)), window));
            }
            fn onKey(raw: *anyopaque, key: ui.KeyEvent) bool {
                return App.onKey(@ptrCast(@alignCast(raw)), key);
            }
            fn onDrop(raw: *anyopaque, drop: types.OsDropEvent) void {
                settle(raw, App.onDrop(@ptrCast(@alignCast(raw)), drop));
            }
            fn onAppearance(raw: *anyopaque, appearance: os.Appearance) void {
                settle(raw, App.onAppearance(@ptrCast(@alignCast(raw)), appearance));
            }
            fn onFocus(raw: *anyopaque, focused: bool) void {
                settle(raw, App.onFocus(@ptrCast(@alignCast(raw)), focused));
            }
            fn onScale(raw: *anyopaque, scale: f32) void {
                settle(raw, App.onScale(@ptrCast(@alignCast(raw)), scale));
            }
            fn onDesktopGone(raw: *anyopaque) void {
                settle(raw, App.onDesktopGone(@ptrCast(@alignCast(raw))));
            }
            fn onEvent(raw: *anyopaque, event: os.Event) void {
                settle(raw, App.onEvent(@ptrCast(@alignCast(raw)), event));
            }
            fn onUpdate(raw: *anyopaque) void {
                settle(raw, App.onUpdate(@ptrCast(@alignCast(raw))));
            }
            fn onFrame(raw: *anyopaque) void {
                settle(raw, App.onFrame(@ptrCast(@alignCast(raw))));
            }
            fn onClose(raw: *anyopaque) void {
                if (@hasDecl(App, "onClose")) App.onClose(@ptrCast(@alignCast(raw)));
            }
        };
        return .{
            .pointer = root,
            .reload = if (hosted) .of(App) else {},
            .owner = .of(root),
            .view = Calls.view,
            .may_close = Calls.mayClose,
            .on_close = Calls.onClose,
            .on_open = Calls.onOpen,
            .on_key = if (@hasDecl(App, "onKey")) Calls.onKey else null,
            .on_drop = if (@hasDecl(App, "onDrop")) Calls.onDrop else null,
            .on_appearance = if (@hasDecl(App, "onAppearance")) Calls.onAppearance else null,
            .on_focus = if (@hasDecl(App, "onFocus")) Calls.onFocus else null,
            .on_scale = if (@hasDecl(App, "onScale")) Calls.onScale else null,
            .on_desktop_gone = if (@hasDecl(App, "onDesktopGone")) Calls.onDesktopGone else null,
            .on_event = if (@hasDecl(App, "onEvent")) Calls.onEvent else null,
            .on_update = if (@hasDecl(App, "onUpdate")) Calls.onUpdate else null,
            .on_frame = if (@hasDecl(App, "onFrame")) Calls.onFrame else null,
        };
    }
};

/// What the engine runs in every window, whatever the app.
pub const Host = struct {
    pub const Action = Event;
    /// What is in the window comes from the view alone, so nothing has to be
    /// drawn when an app's function ran and the view then is as before.
    pub const view_shows_all = true;

    window: *Window,

    pub fn initWith(_: std.mem.Allocator, _: *reactive.Graph, window: *Window) !Host {
        return .{ .window = window };
    }

    pub fn onStart(self: *Host, handle: ui_handle.Ui(Event)) !void {
        self.window.handle = handle;
        self.window.app.keepWatching();
    }

    /// The desktop has a window for it. Called before anything is built.
    pub fn connect(window: *Window, engine: anytype) void {
        window.frame = @import("desktop.zig").frameOf(engine);
        window.startWatches();
    }

    /// Before the focused control gets it.
    pub fn onKeyEvent(self: *Host, key: ui.KeyEvent) !bool {
        const root = self.window.root;
        const call = root.on_key orelse return false;
        defer self.window.app.refresh();
        return call(root.pointer, key);
    }

    pub fn onDragEvent(self: *Host, event: Event, drag: types.DragEvent) !void {
        defer self.window.app.refresh();
        try (event.withPayload(drag) orelse return).run();
    }

    pub fn onDropEvent(self: *Host, drop: types.OsDropEvent) !void {
        const root = self.window.root;
        const call = root.on_drop orelse return;
        defer self.window.app.refresh();
        call(root.pointer, drop);
    }

    pub fn onAppearanceChanged(self: *Host, appearance: os.Appearance) !void {
        const root = self.window.root;
        const call = root.on_appearance orelse return;
        defer self.window.app.refresh();
        call(root.pointer, appearance);
    }

    pub fn onOsEvent(self: *Host, event: os.Event) !void {
        const window = self.window;
        switch (event.data) {
            .clipboard_data => |data| if (try window.app.clipboard.answer(data)) return,
            // A refresh wakes the loop, so this must not end in one.
            .wake => return,
            .focus => |focused| return self.focusChanged(focused),
            .resized => |to| return self.scaleChanged(to.scale),
            .fd_ready => |fd| return window.app.readable(window, fd),
            .desktop_gone => if (window.root.on_desktop_gone) |call| {
                return call(window.root.pointer);
            },
            else => {},
        }
        const call = window.root.on_event orelse return;
        defer window.app.refresh();
        call(window.root.pointer, event);
    }

    /// Before `onOpen` the app is not told: it can ask in there.
    fn focusChanged(self: *Host, focused: bool) void {
        const window = self.window;
        window.focused = focused;
        defer window.app.refresh();
        if (!window.opened) return;
        if (window.root.on_focus) |call| call(window.root.pointer, focused);
    }

    /// The window has another size, and maybe another scale.
    fn scaleChanged(self: *Host, scale: f32) void {
        const window = self.window;
        if (window.pixel_scale == scale) return;
        window.pixel_scale = scale;
        defer window.app.refresh();
        if (!window.opened) return;
        if (window.root.on_scale) |call| call(window.root.pointer, scale);
    }

    /// The first thing of a build: the screen is there from here on.
    pub fn onBeforeView(self: *Host, runtime: anytype) !void {
        try self.prepare(.of(runtime));
    }

    pub fn hasFrameHook(self: *const Host) bool {
        return self.window.root.on_frame != null;
    }

    /// Something happened since `onFrame` ran.
    pub fn frameHookDue(self: *const Host) bool {
        return self.hasFrameHook() and self.window.frame_hook_due;
    }

    /// A picture is about to be made, and it is the last moment to change it.
    pub fn onFrame(self: *Host) !void {
        const window = self.window;
        const call = window.root.on_frame orelse return;
        window.frame_hook_due = false;
        const stale = window.stale;
        const version = window.app.version;
        window.stale = false;
        call(window.root.pointer);
        window.refreshed_by_hook = window.stale or window.app.version != version;
        window.stale = window.stale or stale;
    }

    pub fn prepare(self: *Host, screen: Screen) !void {
        const window = self.window;
        const first = window.screen == null;
        window.screen = screen;
        if (first) {
            try window.loadNamedFonts();
            window.open();
        }
        if (window.root.on_update) |call| call(window.root.pointer);
        // What came in may wait for `onFrame`. The view that `onFrame` itself
        // asked for brings nothing new.
        if (!window.refreshed_by_hook) window.frame_hook_due = true;
        window.refreshed_by_hook = false;
        // After it, so that it may call `refresh` itself.
        window.built = window.app.version;
        window.stale = false;
        if (window.theme_from == window.app.theme) return;
        window.takeTheme();
        const tokens = window.theme.tokens();
        try screen.defineTokens(&tokens);
        window.theme_from = window.app.theme;
    }

    pub fn view(self: *Host, v: *ui.View(Event)) !void {
        try self.window.build(v);
    }

    /// Asked, after `onBeforeView`, before a build the app asked for: true
    /// when the view returns what it did, and the build can be left out.
    pub fn viewUnchanged(self: *Host) !bool {
        return self.window.viewUnchanged();
    }

    /// The last build did not reach the screen, whatever the view returned.
    pub fn onBuildFailed(self: *Host) void {
        self.window.shown = null;
        self.window.pending = null;
    }

    pub fn onAction(self: *Host, event: Event) !void {
        // Looking at a theme file shows by itself what came of it. It is told
        // by its function: an app's root can be where its `Application` is.
        const looks = event.function == @intFromPtr(&Application.checkThemeFile);
        defer if (!looks) self.window.app.refresh();
        try event.run();
    }

    /// Asked before each frame, between builds.
    pub fn consumeNeedsRebuild(self: *Host) bool {
        const window = self.window;
        if (window.keeper.grewMuch()) if (window.screen) |screen| window.keeper.sweep(screen);
        if (window.frame) |frame| {
            const maximized = frame.calls.mode(frame.ctx) == .maximized;
            const draws_frame = frame.calls.draws_frame(frame.ctx);
            const blurred = frame.calls.blurs_behind(frame.ctx);
            if (window.blurred != blurred) {
                window.blurred = blurred;
                return true;
            }
            if (window.core.maximized != maximized or window.core.draws_frame != draws_frame) {
                window.core.maximized = maximized;
                window.core.draws_frame = draws_frame;
                return true;
            }
        }
        return window.stale or window.built != window.app.version;
    }

    pub fn onCloseRequested(self: *Host) !bool {
        return self.window.root.may_close(self.window.root.pointer);
    }

    pub fn onBeforeDestroy(self: *Host, _: anytype) void {
        self.gone();
    }

    pub fn gone(self: *Host) void {
        const window = self.window;
        const timers = &window.app.timers;
        var i: usize = timers.items.len;
        while (i > 0) {
            i -= 1;
            if (timers.items[i].window == window) _ = timers.swapRemove(i);
        }
        i = window.app.watches.items.len;
        while (i > 0) {
            i -= 1;
            if (window.app.watches.items[i].window == window) window.app.endWatch(i);
        }
        window.closed = true;
        window.handle = null;
        window.frame = null;
        window.screen = null;
        window.root.on_close(window.root.pointer);
        window.app.keepWatching();
        window.app.refresh();
    }
};

fn Pointee(comptime Pointer: type) type {
    return switch (@typeInfo(Pointer)) {
        .pointer => |info| info.child,
        else => @compileError("pass a pointer, not a " ++ @typeName(Pointer)),
    };
}

fn keyHash(key: anytype) u64 {
    var buffer: [256]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&buffer);
    const named = key_mod.encodeAny(fixed.allocator(), key) catch return 0;
    return named.hashOf();
}
