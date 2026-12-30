//! Stable C-ABI contract and comptime layout fingerprint shared between the
//! `zer0` HMR host executable and every dynamically loaded guest `.so`.
//!
//! Safety invariants:
//! - Every exported vtable function uses `callconv(.c)` and integer `StatusCode`
//!   returns (never returning Zig error unions across `.so` boundaries where
//!   error integer IDs differ per compilation unit).
//! - `abi_hash` hashes `@sizeOf` and `@offsetOf` of every boundary struct so
//!   any host/guest compiler or struct-layout drift is rejected cleanly before
//!   executing a single guest instruction.
const std = @import("std");
const reactive = @import("../reactive/root.zig");
const ui_descriptor = @import("../ui/descriptor.zig");
const ui_errors = @import("../ui/errors.zig");
const ui_input = @import("../ui/input_router.zig");
const ui_node_input = @import("../ui/node_input.zig");
const ui_virtual_list = @import("../ui/virtual_list.zig");
const state = @import("state.zig");
const ui_handle = @import("../app/ui_handle.zig");
const os_types = @import("../os/types.zig");

pub const HmrDragEvent = extern struct {
    phase: u8 = 0,
    gesture_id: u64 = 0,
    total_dx: f32 = 0,
    total_dy: f32 = 0,
    dx: f32 = 0,
    dy: f32 = 0,
    velocity_x: f32 = 0,
    velocity_y: f32 = 0,
    /// The stop a released `drag` container heads for, -1 for none.
    stop: i16 = -1,
};

pub const HmrPenEvent = extern struct {
    pen_id: u32 = 0,
    tool: u8 = 0,
    kind: u8 = 4,
    x: f32 = 0,
    y: f32 = 0,
    pressure: f32 = 0,
    tilt_x: f32 = 0,
    tilt_y: f32 = 0,
    rotation: f32 = 0,
    distance: f32 = 0,
    button: u8 = 0,
    in_proximity: bool = false,
    tip_down: bool = false,
    eraser: bool = false,
};

pub const HmrAppearance = extern struct {
    theme: u8 = 0,
    has_accent: bool = false,
    high_contrast: bool = false,
    reduce_motion: bool = false,
    accent: [3]f32 = @splat(0),
    reduce_transparency: bool = false,
    text_scale: f32 = 1,
};

pub const ABI_VERSION: u32 = 3;
pub const ENTRY_SYMBOL: [:0]const u8 = "zer0_hmr_entry";

pub const StatusCode = enum(i32) {
    ok = 0,
    err = 1,
};

/// Value-copied opaque action stored inside `UiRuntime(HmrHostApp)` so the host
/// stays monomorphized once while hosting arbitrary guest `App.Action` types.
pub const OpaqueAction = struct {
    pub const max_bytes: usize = 64;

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

pub const GuestWindowHints = extern struct {
    title_ptr: [*]const u8,
    title_len: usize,
    width: u16,
    height: u16,
    transparent: bool,
    custom_chrome: bool,
    escape_quits: bool,
    clear_r: f32,
    clear_g: f32,
    clear_b: f32,
    clear_a: f32,

    pub fn title(self: GuestWindowHints) []const u8 {
        return self.title_ptr[0..self.title_len];
    }
};

pub const ActionRecordFn = *const fn (?*anyopaque, u32, ui_descriptor.HandlerEvent, []const u8) anyerror!void;

/// Tells the payload structs `on_struct_change` carries apart. Host and guest
/// are built from the same source, so the names agree.
pub fn payloadKind(comptime T: type) u64 {
    return comptime std.hash.Wyhash.hash(0, @typeName(T));
}

pub const GuestVTable = extern struct {
    abi_version: u32,
    abi_hash: u64,
    app_schema_hash: u64,
    action_size: u32,
    window_hints: GuestWindowHints,

    create: *const fn (
        allocator: *const std.mem.Allocator,
        graph: *reactive.Graph,
        out_app: *?*anyopaque,
        err_buf: [*]u8,
        err_cap: usize,
        err_len: *usize,
    ) callconv(.c) i32,

    destroy: *const fn (
        allocator: *const std.mem.Allocator,
        app: *anyopaque,
    ) callconv(.c) void,

    capture_state: *const fn (
        app: *const anyopaque,
        graph: *reactive.Graph,
        bag: *state.StateBag,
    ) callconv(.c) i32,

    restore_state: *const fn (
        app: *anyopaque,
        graph: *reactive.Graph,
        bag: *const state.StateBag,
        out_restored: *usize,
    ) callconv(.c) i32,

    view: *const fn (
        app: *anyopaque,
        staged: *ui_descriptor.StagedTree,
        graph: *reactive.Graph,
        diag: *ui_errors.Diagnostic,
        rec_ctx: ?*anyopaque,
        rec_fn: ?ActionRecordFn,
        err_buf: [*]u8,
        err_cap: usize,
        err_len: *usize,
    ) callconv(.c) i32,

    on_action: *const fn (
        app: *anyopaque,
        action_ptr: [*]const u8,
        action_len: usize,
    ) callconv(.c) i32,

    on_text_change: ?*const fn (
        app: *anyopaque,
        action_ptr: [*]const u8,
        action_len: usize,
        text_ptr: [*]const u8,
        text_len: usize,
    ) callconv(.c) i32,

    on_value_change: ?*const fn (
        app: *anyopaque,
        action_ptr: [*]const u8,
        action_len: usize,
        value: f32,
    ) callconv(.c) i32,

    /// Number fields.
    on_number_change: ?*const fn (
        app: *anyopaque,
        action_ptr: [*]const u8,
        action_len: usize,
        value: f64,
    ) callconv(.c) i32,

    /// Colour pickers: red, green, blue, alpha.
    on_color_change: ?*const fn (
        app: *anyopaque,
        action_ptr: [*]const u8,
        action_len: usize,
        value: *const [4]f32,
    ) callconv(.c) i32,

    /// Choices by index, such as the stop a `drag` container rests at.
    on_index_change: ?*const fn (
        app: *anyopaque,
        action_ptr: [*]const u8,
        action_len: usize,
        value: u32,
    ) callconv(.c) i32,

    /// A node's own pointer handlers.
    on_pointer_info: ?*const fn (
        app: *anyopaque,
        action_ptr: [*]const u8,
        action_len: usize,
        value: *const ui_node_input.PointerInfo,
    ) callconv(.c) i32,

    /// A node's own key handlers.
    on_key_info: ?*const fn (
        app: *anyopaque,
        action_ptr: [*]const u8,
        action_len: usize,
        value: *const ui_node_input.KeyInfo,
    ) callconv(.c) i32,

    /// The rows in sight of a virtual list.
    on_list_range: ?*const fn (
        app: *anyopaque,
        action_ptr: [*]const u8,
        action_len: usize,
        value: *const ui_virtual_list.ListRange,
    ) callconv(.c) i32,

    on_drag_event: ?*const fn (
        app: *anyopaque,
        action_ptr: [*]const u8,
        action_len: usize,
        ev: *const HmrDragEvent,
    ) callconv(.c) i32,

    /// The small value structs of the built-in widgets (`widgets.struct_payloads`),
    /// such as both ends of a range slider: their bytes, and `payloadKind` of
    /// their type so the guest knows which it is.
    on_struct_change: ?*const fn (
        app: *anyopaque,
        action_ptr: [*]const u8,
        action_len: usize,
        kind: u64,
        bytes: [*]const u8,
        bytes_len: usize,
    ) callconv(.c) i32,

    on_key_event: ?*const fn (
        app: *anyopaque,
        ev: *const ui_input.KeyEvent,
        out_handled: *bool,
    ) callconv(.c) i32,

    on_aux_button: ?*const fn (
        app: *anyopaque,
        button: u8,
        down: bool,
    ) callconv(.c) i32,

    on_middle_click: ?*const fn (
        app: *anyopaque,
        mount_slot: u32,
        mount_gen: u32,
    ) callconv(.c) i32,

    on_system_theme_changed: ?*const fn (
        app: *anyopaque,
        theme: u8,
    ) callconv(.c) i32,

    on_appearance_changed: ?*const fn (
        app: *anyopaque,
        appearance: *const HmrAppearance,
    ) callconv(.c) i32,

    on_pen_event: ?*const fn (
        app: *anyopaque,
        ev: *const HmrPenEvent,
    ) callconv(.c) i32,

    on_drop_event: ?*const fn (
        app: *anyopaque,
        kind: u8,
        x: f32,
        y: f32,
        payload_ptr: [*]const u8,
        payload_len: usize,
    ) callconv(.c) i32,

    on_touch_event: ?*const fn (
        app: *anyopaque,
        id: u8,
        kind: u8,
        x: f32,
        y: f32,
    ) callconv(.c) i32,

    on_gesture_event: ?*const fn (
        app: *anyopaque,
        kind: u8,
        value: f32,
    ) callconv(.c) i32,

    /// `App.onStart`: `core` is the host runtime's `ui_handle.Core`, the queue
    /// behind every `Ui(Action)`. Called after `create` and after each
    /// reload's state restore, since every guest instance is new.
    on_start: ?*const fn (
        app: *anyopaque,
        core: *ui_handle.Core,
    ) callconv(.c) i32,

    /// `App.onOsEvent` with an event the runtime had no use for. Its slices
    /// live until the host's next `pump`.
    on_os_event: ?*const fn (
        app: *anyopaque,
        event: *const os_types.Event,
    ) callconv(.c) i32,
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
    hashStructLayout(HmrDragEvent, &h);
    hashStructLayout(ui_node_input.PointerInfo, &h);
    hashStructLayout(ui_node_input.KeyInfo, &h);
    hashStructLayout(ui_virtual_list.ListRange, &h);
    hashStructLayout(HmrPenEvent, &h);
    hashStructLayout(HmrAppearance, &h);
    hashStructLayout(state.StateBag, &h);
    hashStructLayout(GuestVTable, &h);
    // The guest pushes `Command`s onto the host's `Core` and reads its events.
    hashStructLayout(ui_handle.Core, &h);
    hashUnionLayout(ui_handle.Command, &h);
    hashStructLayout(os_types.Event, &h);
    hashUnionLayout(os_types.Event.Data, &h);
    break :blk h;
};
