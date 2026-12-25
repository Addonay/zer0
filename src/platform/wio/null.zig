const std = @import("std");
const wio = @import("wio.zig");
const internal = @import("wio.internal.zig");
const log = std.log.scoped(.wio);

pub fn init() !void {}

pub fn deinit() void {}

pub fn run(func: fn () anyerror!bool) !void {
    _ = func;
}

pub fn update() void {}

pub fn wait(options: wio.WaitOptions) void {
    _ = options;
}

pub fn cancelWait() void {}

pub fn messageBox(style: wio.MessageBoxStyle, title: []const u8, message: []const u8) void {
    _ = style;
    _ = title;
    _ = message;
}

pub fn openUri(uri: []const u8) void {
    _ = uri;
}

pub fn getDisplays(allocator: std.mem.Allocator) !wio.DisplayList {
    return wio.DisplayList.empty(allocator);
}

pub fn getPrimaryDisplayId() wio.DisplayId {
    return wio.invalid_display_id;
}

pub const globals = struct {
    pub var windows: std.AutoHashMapUnmanaged(*Window, void) = .empty;
    pub var repeat_period: i32 = 0;
    pub var repeat_key: u32 = 0;
    pub var display: *anyopaque = undefined;
};

pub const Window = struct {
    event_fn_data: ?*anyopaque = null,
    window: c_ulong = 0,
    surface: *anyopaque = undefined,

    pub fn create(options: wio.CreateWindowOptions) !*Window {
        const self = try internal.allocator.create(Window);
        self.* = .{ .event_fn_data = options.event_fn_data };
        return self;
    }

    pub fn destroy(self: *Window) void {
        internal.allocator.destroy(self);
    }

    pub fn enableTextInput(self: *Window, options: wio.TextInputOptions) void {
        _ = self;
        _ = options;
    }

    pub fn setTextInputArea(self: *Window, options: wio.TextInputOptions) void {
        _ = self;
        _ = options;
    }

    pub fn disableTextInput(self: *Window) void {
        _ = self;
    }

    pub fn enableRelativeMouse(self: *Window, _: wio.RelativeMouseOptions) void {
        _ = self;
    }

    pub fn disableRelativeMouse(self: *Window) void {
        _ = self;
    }

    pub fn enableDrawAvailableEvents(self: *Window) void {
        _ = self;
    }

    pub fn disableDrawAvailableEvents(self: *Window) void {
        _ = self;
    }

    pub fn setTitle(self: *Window, title: []const u8) void {
        _ = self;
        _ = title;
    }

    pub fn startMove(self: *Window) void {
        _ = self;
    }

    pub fn startResize(self: *Window, edge: wio.ResizeEdge) void {
        _ = self;
        _ = edge;
    }

    pub fn setVisible(self: *Window, visible: bool) void {
        _ = self;
        _ = visible;
    }

    pub fn setMode(self: *Window, mode: wio.WindowMode) void {
        _ = self;
        _ = mode;
    }

    pub fn setPosition(self: *Window, position: wio.Position) void {
        _ = self;
        _ = position;
    }

    pub fn setSize(self: *Window, size: wio.Size) void {
        _ = self;
        _ = size;
    }

    pub fn setParent(self: *Window, parent: usize) void {
        _ = self;
        _ = parent;
    }

    pub fn setCursor(self: *Window, shape: wio.Cursor) void {
        _ = self;
        _ = shape;
    }

    pub fn minimize(self: *Window) void {
        _ = self;
    }

    pub fn requestAttention(self: *Window) void {
        _ = self;
    }

    pub fn setClipboardText(self: *Window, text: []const u8) void {
        _ = self;
        _ = text;
    }

    pub fn getClipboardText(self: *Window, callback: wio.Callback([]const u8)) void {
        _ = self;
        _ = callback;
    }

    pub fn setPrimarySelectionText(_: *Window, _: []const u8) void {}
    pub fn getPrimarySelectionText(_: *Window, _: wio.Callback([]const u8)) void {}
    pub fn hasPrimarySelectionText(_: *Window) bool {
        return false;
    }
    pub fn setClipboardData(_: *Window, _: wio.ClipboardTarget, _: []const wio.ClipboardItem) void {}
    pub fn setClipboardProvider(_: *Window, _: wio.ClipboardTarget, _: []const []const u8, _: wio.ClipboardProvider) void {}
    pub fn clearClipboard(_: *Window, _: wio.ClipboardTarget) void {}
    pub fn getClipboardData(_: *Window, target: wio.ClipboardTarget, mime: []const u8, callback: wio.Callback(wio.ClipboardData)) void {
        callback.call(.{ .target = target, .mime = mime, .bytes = null });
    }
    pub fn getClipboardMimeTypes(_: *Window, _: wio.ClipboardTarget, _: std.mem.Allocator) ![][]u8 {
        return &.{};
    }
    pub fn hasClipboardData(_: *Window, _: wio.ClipboardTarget, _: []const u8) bool {
        return false;
    }
    pub fn setMinSize(_: *Window, _: ?wio.Size) void {}
    pub fn setMaxSize(_: *Window, _: ?wio.Size) void {}
    pub fn setResizable(_: *Window, _: bool) void {}
    pub fn setBordered(_: *Window, _: bool) void {}
    pub fn setAlwaysOnTop(_: *Window, _: bool) void {}
    pub fn setOpacity(_: *Window, _: f32) void {}
    pub fn raise(_: *Window) void {}
    pub fn restore(_: *Window) void {}
    pub fn captureMouse(_: *Window, _: bool) bool {
        return false;
    }
    pub fn warpMouse(_: *Window, _: wio.Position) void {}
    pub fn getPosition(_: *const Window) wio.Position {
        return .{ .x = 0, .y = 0 };
    }
    pub fn getSize(_: *const Window) wio.Size {
        return .{ .width = 0, .height = 0 };
    }
    pub fn getPhysicalSize(_: *const Window) wio.Size {
        return .{ .width = 0, .height = 0 };
    }
    pub fn getMode(_: *const Window) wio.WindowMode {
        return .normal;
    }
    pub fn isFocused(_: *const Window) bool {
        return false;
    }
    pub fn isVisible(_: *const Window) bool {
        return false;
    }
    pub fn getScale(_: *const Window) f32 {
        return 1.0;
    }
    pub fn getDisplayId(_: *const Window) wio.DisplayId {
        return wio.invalid_display_id;
    }

    pub fn createFramebuffer(self: *Window, size: wio.Size) !Framebuffer {
        _ = self;
        _ = size;
        return error.Unexpected;
    }

    pub fn presentFramebuffer(self: *Window, framebuffer: *Framebuffer, options: wio.PresentFramebufferOptions) void {
        _ = self;
        _ = framebuffer;
        _ = options;
    }

    pub fn glCreateContext(self: *Window, options: wio.GlCreateContextOptions) !GlContext {
        _ = self;
        _ = options;
        return error.Unexpected;
    }

    pub fn glMakeContextCurrent(self: *Window, context: GlContext) void {
        _ = self;
        _ = context;
    }

    pub fn glSwapBuffers(self: *Window) void {
        _ = self;
    }

    pub fn glSwapInterval(self: *Window, interval: i32) void {
        _ = self;
        _ = interval;
    }

    pub fn vkCreateSurface(self: *Window, instance: usize, allocation_callbacks: ?*const anyopaque, surface: *u64) i32 {
        _ = self;
        _ = instance;
        _ = allocation_callbacks;
        _ = surface;
        return 0;
    }
};

pub const Framebuffer = struct {
    pub fn destroy(self: *Framebuffer) void {
        _ = self;
    }

    pub fn setPixel(self: *Framebuffer, x: usize, y: usize, rgb: u32) void {
        _ = self;
        _ = x;
        _ = y;
        _ = rgb;
    }
};

pub const GlContext = struct {
    pub fn destroy(self: GlContext) void {
        _ = self;
    }
};

pub fn glGetProcAddress(name: [*:0]const u8) ?*const anyopaque {
    _ = name;
    return null;
}

pub fn glReleaseCurrentContext() void {}

pub fn vkGetInstanceProcAddr(instance: usize, name: [*:0]const u8) ?*const fn () void {
    _ = instance;
    _ = name;
    return null;
}

pub fn getRequiredVulkanInstanceExtensions() []const [*:0]const u8 {
    return &.{};
}

pub const JoystickDeviceIterator = struct {
    pub fn init() JoystickDeviceIterator {
        return .{};
    }

    pub fn deinit(self: *JoystickDeviceIterator) void {
        _ = self;
    }

    pub fn next(self: *JoystickDeviceIterator) ?JoystickDevice {
        _ = self;
        return null;
    }
};

pub const JoystickDevice = struct {
    pub fn release(self: JoystickDevice) void {
        _ = self;
    }

    pub fn open(self: JoystickDevice) !Joystick {
        _ = self;
        return error.Unexpected;
    }

    pub fn getId(self: JoystickDevice, allocator: std.mem.Allocator) ![]u8 {
        _ = self;
        _ = allocator;
        return error.Unexpected;
    }

    pub fn getName(self: JoystickDevice, allocator: std.mem.Allocator) ![]u8 {
        _ = self;
        _ = allocator;
        return error.Unexpected;
    }
};

pub const Joystick = struct {
    pub fn close(self: *Joystick) void {
        _ = self;
    }

    pub fn poll(self: *Joystick) ?wio.JoystickState {
        _ = self;
        return null;
    }
};

pub const AudioDeviceIterator = struct {
    pub fn init(mode: wio.AudioDeviceType) AudioDeviceIterator {
        _ = mode;
        return .{};
    }

    pub fn deinit(self: *AudioDeviceIterator) void {
        _ = self;
    }

    pub fn next(self: *AudioDeviceIterator) ?AudioDevice {
        _ = self;
        return null;
    }
};

pub const AudioDevice = struct {
    pub fn release(self: AudioDevice) void {
        _ = self;
    }

    pub fn openOutput(self: AudioDevice, callback: wio.Callback([]f32), format: wio.AudioFormat) !AudioOutput {
        _ = self;
        _ = callback;
        _ = format;
        return error.Unexpected;
    }

    pub fn openInput(self: AudioDevice, callback: wio.Callback([]const f32), format: wio.AudioFormat) !AudioInput {
        _ = self;
        _ = callback;
        _ = format;
        return error.Unexpected;
    }

    pub fn getId(self: AudioDevice, allocator: std.mem.Allocator) ![]u8 {
        _ = self;
        _ = allocator;
        return error.Unexpected;
    }

    pub fn getName(self: AudioDevice, allocator: std.mem.Allocator) ![]u8 {
        _ = self;
        _ = allocator;
        return error.Unexpected;
    }
};

pub const AudioOutput = struct {
    pub fn close(self: *AudioOutput) void {
        _ = self;
    }
};

pub const AudioInput = struct {
    pub fn close(self: *AudioInput) void {
        _ = self;
    }
};
