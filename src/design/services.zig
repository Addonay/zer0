//! What a `Window` can be asked to do, apart from showing its view: move the
//! focus and things in it, tell the user something, and reach the desktop.
//! Each can be called from any handler, and is carried out after it.
pub const TexturePart = @import("../app/ui_handle.zig").TexturePart;
const std = @import("std");
const ui = @import("../ui/root.zig");
const os = @import("../os/types.zig");
const engine = @import("../app/ui_handle.zig");
const desktop = @import("../app/services.zig");
const core_mod = @import("../core/root.zig");
const behaviour = @import("behaviour.zig");
const event_mod = @import("event.zig");
const key_mod = @import("key.zig");
const surfaces = @import("surfaces.zig");

const Event = event_mod.Event;
const Handle = engine.Ui(Event);
pub const Color = core_mod.color.Rgba;

pub const Channel = engine.Channel;
pub const Keyframe = engine.Keyframe;
pub const TimelineId = engine.TimelineId;
pub const ScrollAlign = ui.virtual_list.ScrollAlign;
pub const FileDialog = os.FileDialogOptions;
/// Which files a dialog shows, such as `.{ .name = "Text", .globs = &.{"*.txt"} }`.
pub const FileFilter = os.FileFilter;
/// What the user chose. `paths` are gone when the handler returns.
pub const FileResult = os.FileDialogResult;
pub const Notification = os.Notification;
pub const NotificationId = desktop.NotificationId;
/// What became of a notification.
pub const NotificationResult = desktop.NotificationResult;
pub const Inhibit = os.Inhibit;

/// One movement of a `Window.play`.
pub fn Step(comptime Key: type) type {
    return struct {
        /// Which box.
        key: Key,
        /// What of it changes.
        channel: Channel,
        /// The value it goes to.
        to: f32 = 0,
        /// For a channel that is a colour.
        color: ?Color = null,
        /// Where it starts. Null is where it is.
        from: ?f32 = null,
        /// How it gets there.
        curve: behaviour.Curve = .default,
        /// Go by these and not straight to `to`.
        keyframes: []const Keyframe = &.{},
        /// From the start, or with `after_previous` from the end of the step
        /// before.
        at_ms: f32 = 0,
        /// Wait for the step before it, or start with it.
        after_previous: bool = false,
    };
}

pub fn Toast(comptime Owner: type) type {
    const Click = *const fn (*Owner) void;
    return struct {
        /// The first line.
        title: []const u8,
        /// More about it, smaller.
        text: []const u8 = "",
        /// Which of the theme's colours it has.
        tone: surfaces.Tone = .info,
        /// The words on a button, such as "Undo".
        action: []const u8 = "",
        /// Called when the first button is pressed.
        onAction: ?Click = null,
        /// Another button after it.
        second: []const u8 = "",
        /// Called when the second button is pressed.
        onSecond: ?Click = null,
        /// 0 keeps it until it is closed.
        duration_ms: u32 = 5000,
    };
}

/// How `Window.announce` says it.
pub const AnnounceOptions = struct {
    /// Before what is being said.
    urgent: bool = false,
};

/// Where `Window.scrollTo` goes, in pixels. Null stays where it is.
pub const ScrollTarget = struct { x: ?f32 = null, y: ?f32 = null };

/// What `Window.play` calls when it is over.
pub fn PlayOptions(comptime Owner: type) type {
    return struct {
        onDone: ?*const fn (*Owner) void = null,
        /// One of them went away, or `stop` was called.
        onCancel: ?*const fn (*Owner) void = null,
    };
}

/// The functions of `Window`, in a file of their own. `Window` has a method for
/// each, see there.
pub fn Services(comptime Window: type) type {
    return struct {
        /// A short message in the corner, which goes away by itself.
        pub fn toast(self: *Window, message: []const u8) void {
            const handle = self.handle orelse return;
            handle.toast(.{ .title = message });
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
        pub fn toastWith(self: *Window, owner: anytype, options: Toast(Pointee(@TypeOf(owner)))) void {
            const Owner = Pointee(@TypeOf(owner));
            const handle = self.handle orelse return;
            handle.toast(.{
                .title = options.title,
                .body = options.text,
                .kind = options.tone.as(engine.ToastKind),
                .button = if (options.onAction) |f|
                    .{ .label = options.action, .action = .of(Owner, void, owner, f) }
                else
                    null,
                .second = if (options.onSecond) |f|
                    .{ .label = options.second, .action = .of(Owner, void, owner, f) }
                else
                    null,
                .duration_ms = options.duration_ms,
            });
        }

        /// Close all of them.
        pub fn closeToasts(self: *Window) void {
            if (self.handle) |handle| handle.closeToasts();
        }

        /// Have screen readers say something that is not on the screen.
        pub fn announce(self: *Window, text: []const u8, options: AnnounceOptions) void {
            if (self.handle) |handle| handle.announce(text, options.urgent);
        }

        // ---- by key ----

        /// Give a control the keyboard.
        pub fn focus(self: *Window, key: anytype) void {
            var name: Name = undefined;
            if (self.handle) |handle| handle.focus(name.of(key) orelse return);
        }

        /// As Tab does.
        pub fn focusNext(self: *Window) void {
            if (self.handle) |handle| handle.focusNext();
        }

        /// As Shift+Tab does.
        pub fn focusPrevious(self: *Window) void {
            if (self.handle) |handle| handle.focusPrevious();
        }

        /// Scroll until something is in sight.
        pub fn reveal(self: *Window, key: anytype) void {
            var name: Name = undefined;
            if (self.handle) |handle| handle.reveal(name.of(key) orelse return);
        }

        /// Scroll to a place, in pixels. Null leaves that way as it is.
        pub fn scrollTo(
            self: *Window,
            key: anytype,
            to: ScrollTarget,
        ) void {
            var name: Name = undefined;
            const handle = self.handle orelse return;
            handle.scrollTo(name.of(key) orelse return, .{ .x = to.x, .y = to.y });
        }

        /// Scroll a `UI.list` to one of its rows.
        pub fn scrollToRow(self: *Window, key: anytype, row: usize, where: ScrollAlign) void {
            var name: Name = undefined;
            if (self.handle) |handle| {
                handle.scrollToIndex(name.of(key) orelse return, row, where);
            }
        }

        /// Open or close a menu, popover, `disclosure` or `treeItem`.
        pub fn setOpen(self: *Window, key: anytype, open: bool) void {
            var name: Name = undefined;
            if (self.handle) |handle| handle.setOpen(name.of(key) orelse return, open);
        }

        /// Close every menu and popover.
        pub fn closeMenus(self: *Window) void {
            if (self.handle) |handle| handle.closeMenus();
        }

        /// Select a part of the text in a field, in bytes.
        pub fn selectText(self: *Window, key: anytype, start: usize, end: usize) void {
            var name: Name = undefined;
            if (self.handle) |handle| handle.selectText(name.of(key) orelse return, start, end);
        }

        /// Undo in the text field with this key.
        pub fn undoText(self: *Window, key: anytype) void {
            var name: Name = undefined;
            if (self.handle) |handle| handle.undoText(name.of(key) orelse return);
        }

        /// Redo in the text field with this key.
        pub fn redoText(self: *Window, key: anytype) void {
            var name: Name = undefined;
            if (self.handle) |handle| handle.redoText(name.of(key) orelse return);
        }

        /// Put another text in a field and forget its undo steps, for when it
        /// shows another document.
        pub fn loadText(self: *Window, key: anytype, text: []const u8) void {
            var name: Name = undefined;
            if (self.handle) |handle| handle.loadText(name.of(key) orelse return, text);
        }

        // ---- motion ----

        /// Move something, whatever the view says, until `release`.
        pub fn animate(
            self: *Window,
            key: anytype,
            channel: Channel,
            to: f32,
            curve: behaviour.Curve,
        ) void {
            var name: Name = undefined;
            const handle = self.handle orelse return;
            handle.animate(name.of(key) orelse return, channel, to, curve);
        }

        /// As `animate`, for a colour.
        pub fn animateColor(
            self: *Window,
            key: anytype,
            channel: Channel,
            to: Color,
            curve: behaviour.Curve,
        ) void {
            var name: Name = undefined;
            const handle = self.handle orelse return;
            handle.animateColor(name.of(key) orelse return, channel, to, curve);
        }

        /// Let something go back to where the view has it.
        pub fn release(self: *Window, key: anytype, channel: Channel, curve: behaviour.Curve) void {
            var name: Name = undefined;
            const handle = self.handle orelse return;
            handle.release(name.of(key) orelse return, channel, curve);
        }

        /// Play movements one after the other or together. Things stay where
        /// they end up, as with `animate`. `owner` is the one whose keys these
        /// are and whose function is called at the end.
        pub fn play(
            self: *Window,
            owner: anytype,
            steps: []const Step(key_mod.KeyOf(Pointee(@TypeOf(owner)))),
            options: PlayOptions(Pointee(@TypeOf(owner))),
        ) TimelineId {
            const Owner = Pointee(@TypeOf(owner));
            const handle = self.handle orelse return .none;
            var arena = std.heap.ArenaAllocator.init(self.app.gpa);
            defer arena.deinit();
            const a = arena.allocator();
            const out = a.alloc(Handle.Step, steps.len) catch return .none;
            for (out, steps) |*to, step| to.* = .{
                .target = key_mod.encode(a, step.key) catch return .none,
                .channel = step.channel,
                .to = step.to,
                .color = step.color,
                .from = step.from,
                .curve = step.curve,
                .keyframes = step.keyframes,
                .at_ms = step.at_ms,
                .after_previous = step.after_previous,
            };
            return handle.play(out, .{
                .done = if (options.onDone) |f| .of(Owner, void, owner, f) else null,
                .cancelled = if (options.onCancel) |f| .of(Owner, void, owner, f) else null,
            });
        }

        /// Stop a `play` where it is.
        pub fn stop(self: *Window, timeline: TimelineId) void {
            if (self.handle) |handle| handle.stop(timeline);
        }

        /// That many dots at once from a `UI.particles`.
        pub fn burst(self: *Window, key: anytype, count: u16) void {
            var name: Name = undefined;
            if (self.handle) |handle| handle.burst(name.of(key) orelse return, count);
        }

        // ---- pictures made while the app runs ----

        /// Pixels to show with `Source{ .texture = id }`, row by row from the
        /// top, four bytes each: red, green and blue, already multiplied by
        /// alpha, and alpha. Setting them again changes the picture wherever
        /// it is shown.
        pub fn setTexture(self: *Window, id: u32, width: u32, height: u32, rgba: []const u8) !void {
            const handle = self.handle orelse return error.NoWindow;
            try handle.setTexture(id, width, height, rgba);
        }

        /// Change only a part of it, such as the line of a terminal that got
        /// new text. Less goes to the graphics card than with `setTexture`.
        pub fn updateTexture(self: *Window, id: u32, part: TexturePart) !void {
            const handle = self.handle orelse return error.NoWindow;
            try handle.updateTexture(id, part);
        }

        /// Free what `setTexture` was given.
        pub fn removeTexture(self: *Window, id: u32) void {
            if (self.handle) |handle| handle.removeTexture(id);
        }

        // ---- the desktop ----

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
            options: FileDialog,
            done: *const fn (*Pointee(@TypeOf(owner)), FileResult) void,
        ) void {
            const handle = self.handle orelse return;
            handle.showFileDialog(options, sends(FileResult, owner, done));
        }

        /// Open a link in the browser, or whatever opens it.
        pub fn openUri(self: *Window, uri: []const u8) void {
            if (self.handle) |handle| handle.openUri(uri, null);
        }

        /// Open a file or folder with the app it belongs to.
        pub fn openPath(self: *Window, path: []const u8) void {
            if (self.handle) |handle| handle.openPath(path, .open, null);
        }

        /// Show a file in the file manager.
        pub fn showInFolder(self: *Window, path: []const u8) void {
            if (self.handle) |handle| handle.openPath(path, .show_in_folder, null);
        }

        /// A notification of the desktop, which is there when the window is
        /// not. A click on it raises the window.
        pub fn notify(self: *Window, notification: Notification) NotificationId {
            const handle = self.handle orelse return .none;
            return handle.notify(notification, .{});
        }

        /// As `notify`, and `done` hears of clicks and of its closing.
        pub fn notifyWith(
            self: *Window,
            owner: anytype,
            notification: Notification,
            done: *const fn (*Pointee(@TypeOf(owner)), NotificationResult) void,
        ) NotificationId {
            const handle = self.handle orelse return .none;
            return handle.notify(notification, .{
                .done = sends(NotificationResult, owner, done),
            });
        }

        /// Take a notification of `notifyWith` back.
        pub fn closeNotification(self: *Window, id: NotificationId) void {
            if (self.handle) |handle| handle.closeNotification(id);
        }

        /// Keep the computer from sleeping or blanking the screen while the
        /// window is open, and say why. `.{}` lets go again.
        pub fn inhibit(self: *Window, what: Inhibit, reason: []const u8) void {
            if (self.handle) |handle| handle.setInhibit(what, reason);
        }

        fn sends(
            comptime Value: type,
            owner: anytype,
            done: *const event_mod.Function(Pointee(@TypeOf(owner)), Value),
        ) ui.Handler(Event, Value) {
            return .{ .action = .of(Pointee(@TypeOf(owner)), Value, owner, done) };
        }
    };
}

/// A key as the engine has it, for as long as the call takes.
const Name = struct {
    buffer: [256]u8,

    fn of(self: *Name, key: anytype) ?ui.ids.Key {
        var fixed = std.heap.FixedBufferAllocator.init(&self.buffer);
        return key_mod.encodeAny(fixed.allocator(), key) catch null;
    }
};

fn Pointee(comptime Pointer: type) type {
    return switch (@typeInfo(Pointer)) {
        .pointer => |info| info.child,
        else => @compileError("pass a pointer, not a " ++ @typeName(Pointer)),
    };
}
