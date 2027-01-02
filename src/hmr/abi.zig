//! What the program that hot-reloads (`hmr/host.zig`) and the library it loads
//! again and again (`hmr/guest.zig`) say to each other.
//!
//! Both are compiled from the same zer0 by the same compiler, so Zig types go
//! across as they are, and `abi_hash` refuses a library where one of them is
//! laid out otherwise. Two things do not go across: error codes, which have
//! other numbers in each, and addresses that stand for a type.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ui_descriptor = @import("../ui/descriptor.zig");
const ui_errors = @import("../ui/errors.zig");
const ui_input = @import("../ui/input_router.zig");
const ui_node_input = @import("../ui/node_input.zig");
const ui_virtual_list = @import("../ui/virtual_list.zig");
const ui_widgets = @import("../ui/widgets.zig");
const screen = @import("../design/screen.zig");
const services = @import("../app/services.zig");
const state = @import("state.zig");
const types = @import("../app/types.zig");
const ui_handle = @import("../app/ui_handle.zig");
const os = @import("../os/types.zig");

pub const ABI_VERSION: u32 = 9;
pub const ENTRY_SYMBOL: [:0]const u8 = "zer0_hmr_entry";

/// Value-copied opaque action stored inside `UiRuntime(HmrHostApp)` so the host
/// stays monomorphized once while hosting arbitrary guest `App.Action` types.
pub const OpaqueAction = struct {
    pub const max_bytes: usize = 160;

    bytes: [max_bytes]u8 = @splat(0),
    len: u8 = 0,

    pub fn fromRawBytes(raw: []const u8) OpaqueAction {
        // Host-authored `View(OpaqueAction)` controls serialize the full `OpaqueAction`
        // value (`@sizeOf(OpaqueAction) == max_bytes + 1`), whereas guest actions are
        // strictly `<= max_bytes` (checked at comptime in `guest.zig`).
        if (raw.len == @sizeOf(OpaqueAction)) {
            var exact: OpaqueAction = undefined;
            @memcpy(std.mem.asBytes(&exact), raw);
            return exact;
        }
        var out: OpaqueAction = .{};
        const n = @min(raw.len, max_bytes);
        if (n > 0) @memcpy(out.bytes[0..n], raw[0..n]);
        out.len = @intCast(n);
        return out;
    }

    pub fn slice(self: *const OpaqueAction) []const u8 {
        return self.bytes[0..self.len];
    }
};

/// The window the app asks for.
pub const WindowHints = struct {
    title: []const u8,
    width: u16,
    height: u16,
    custom_chrome: bool,
    escape_quits: bool,
    transparent: bool,
    blur_behind: bool,
    corner_radius: f32,
    linear_blending: bool,
    inspector: bool,
    clear_color: @FieldType(types.WindowOptions, "clear_color"),
};

pub const ActionRecordFn = *const fn (
    ?*anyopaque,
    u32,
    ui_descriptor.HandlerEvent,
    []const u8,
) anyerror!void;

/// Everything a control can send.
pub const payloads = [_]type{
    f32,
    f64,
    u32,
    []const u8,
    core.color.Rgba,
    ui_node_input.PointerInfo,
    ui_node_input.KeyInfo,
    ui_node_input.WheelInfo,
    ui_node_input.Composition,
    ui_node_input.TextDelete,
    ui_virtual_list.ListRange,
    types.DragEvent,
    os.FileDialogResult,
    services.OpenResult,
    services.NotificationResult,
} ++ ui_widgets.struct_payloads;

/// Names a type on both sides.
pub fn payloadKind(comptime T: type) u64 {
    return comptime std.hash.Wyhash.hash(0, @typeName(T));
}

/// Why something failed, in words.
pub const Failure = struct {
    buffer: [256]u8 = undefined,
    len: usize = 0,

    pub fn say(self: *Failure, words: []const u8) void {
        self.len = @min(words.len, self.buffer.len);
        @memcpy(self.buffer[0..self.len], words[0..self.len]);
    }

    pub fn text(self: *const Failure) []const u8 {
        return self.buffer[0..self.len];
    }
};

/// What a build of the tree goes into.
pub const Build = struct {
    staged: *ui_descriptor.StagedTree,
    graph: *reactive.Graph,
    diagnostic: *ui_errors.Diagnostic,
    record_ctx: ?*anyopaque,
    record: ?ActionRecordFn,
};

/// The app in the library. Functions that can fail return false.
pub const GuestVTable = extern struct {
    abi_version: u32,
    abi_hash: u64,

    /// Run the app's `main` up to its `run`.
    create: *const fn (*const std.process.Init, *Failure) callconv(.c) ?*anyopaque,
    destroy: *const fn (*anyopaque) callconv(.c) void,
    window_hints: *const fn (*anyopaque, *WindowHints) callconv(.c) void,
    /// Changes when the fields of the app do.
    schema: *const fn (*anyopaque) callconv(.c) u64,
    capture_state: *const fn (*anyopaque, *state.StateBag) callconv(.c) bool,
    /// How many fields got their value back.
    restore_state: *const fn (*anyopaque, *const state.StateBag) callconv(.c) usize,

    start: *const fn (*anyopaque, *ui_handle.Core) callconv(.c) void,
    /// The window on the desktop, when there is one.
    set_frame: *const fn (*anyopaque, *const screen.Frame) callconv(.c) void,
    /// Before each `view`.
    prepare: *const fn (*anyopaque, *const screen.Screen) callconv(.c) bool,
    /// Whether something happened since `on_frame`.
    frame_hook_due: *const fn (*anyopaque) callconv(.c) bool,
    /// Before each picture.
    on_frame: *const fn (*anyopaque) callconv(.c) void,
    view: *const fn (*anyopaque, *const Build, *Failure) callconv(.c) bool,
    needs_rebuild: *const fn (*anyopaque) callconv(.c) bool,

    on_action: *const fn (*anyopaque, [*]const u8, usize) callconv(.c) bool,
    /// An action with what the control sends, one of `payloads`.
    on_payload: *const fn (
        *anyopaque,
        [*]const u8,
        usize,
        kind: u64,
        value: *const anyopaque,
    ) callconv(.c) bool,
    /// Whether the app used the key.
    on_key: *const fn (*anyopaque, *const ui_input.KeyEvent) callconv(.c) bool,
    on_drop: *const fn (*anyopaque, *const types.OsDropEvent) callconv(.c) void,
    on_appearance: *const fn (*anyopaque, *const os.Appearance) callconv(.c) void,
    on_os_event: *const fn (*anyopaque, *const os.Event) callconv(.c) bool,
    may_close: *const fn (*anyopaque) callconv(.c) bool,
};

pub const EntryFn = *const fn () callconv(.c) *const GuestVTable;

fn mix(h: *u64, v: u64) void {
    h.* ^= v;
    h.* *%= 0x100000001b3;
}

fn hashStructLayout(comptime T: type, h: *u64) void {
    @setEvalBranchQuota(20_000);
    mix(h, @sizeOf(T));
    mix(h, @alignOf(T));
    const info = @typeInfo(T).@"struct";
    mix(h, info.field_names.len);
    inline for (info.field_names, info.field_attrs) |fname, attrs| {
        if (!attrs.@"comptime") {
            mix(h, @offsetOf(T, fname));
        }
    }
}

/// Unions have no offsets to compare; their size, alignment and number of
/// fields still catch drift.
fn hashUnionLayout(comptime T: type, h: *u64) void {
    mix(h, @sizeOf(T));
    mix(h, @alignOf(T));
    mix(h, @typeInfo(T).@"union".field_names.len);
}

/// Comptime ABI layout hash checked on every `dlopen` so host & guest are
/// guaranteed to agree on every shared struct's exact size & field offsets.
pub const abi_hash: u64 = blk: {
    var h: u64 = 0xcbf29ce484222325;
    mix(&h, ABI_VERSION);
    hashStructLayout(std.mem.Allocator, &h);
    hashStructLayout(ui_descriptor.StagedTree, &h);
    hashStructLayout(ui_descriptor.StagedNode, &h);
    hashStructLayout(ui_descriptor.StagedScope, &h);
    hashStructLayout(ui_descriptor.StagedCanvas, &h);
    hashStructLayout(ui_descriptor.StagedImage, &h);
    hashStructLayout(ui_descriptor.StagedMaterial, &h);
    hashStructLayout(ui_descriptor.StagedVirtualList, &h);
    hashStructLayout(reactive.Graph, &h);
    hashStructLayout(reactive.graph.NodeRecord, &h);
    hashStructLayout(reactive.value_store.Box, &h);
    hashStructLayout(ui_errors.Diagnostic, &h);
    hashStructLayout(ui_input.KeyEvent, &h);
    hashStructLayout(types.DragEvent, &h);
    hashStructLayout(ui_node_input.PointerInfo, &h);
    hashStructLayout(ui_node_input.KeyInfo, &h);
    hashStructLayout(ui_node_input.WheelInfo, &h);
    hashStructLayout(ui_virtual_list.ListRange, &h);
    hashUnionLayout(types.OsDropEvent, &h);
    hashStructLayout(os.Appearance, &h);
    hashStructLayout(screen.Screen.Calls, &h);
    hashStructLayout(screen.Frame.Calls, &h);
    hashStructLayout(std.process.Init, &h);
    hashStructLayout(WindowHints, &h);
    hashStructLayout(Build, &h);
    hashStructLayout(state.StateBag, &h);
    hashStructLayout(GuestVTable, &h);
    // The guest pushes `Command`s onto the host's `Core` and reads its events.
    hashStructLayout(ui_handle.Core, &h);
    hashUnionLayout(ui_handle.Command, &h);
    hashStructLayout(os.Event, &h);
    hashUnionLayout(os.Event.Data, &h);
    break :blk h;
};
