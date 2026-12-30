//! Strongly-typed generational handles and identity keys for the UI mount tree
//! and reconciliation engine (spec/04-identity.md, spec/53-internals.md).
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");

pub const Namespace = core.ids.Namespace;
pub const Key = core.ids.Key;
pub const TextKey = core.ids.TextKey;
pub const Revision = core.version.Version;
pub const Generation = core.version.Generation;
pub const Stamp = core.version.Stamp;

pub const MountDomain = struct { _tag: u8 = 20 };

/// Generational handle to a retained mount node inside one `MountTree`.
pub const MountId = core.ids.Id(MountDomain);

/// Mount handle qualified by a window namespace for routed events/actions.
pub const RoutedMount = core.ids.Routed(MountDomain);

/// Unique component kind identifier (e.g. built-in control or user component).
pub const ComponentKindId = enum(u32) {
    root = 0,
    row = 1,
    column = 2,
    overlay = 3,
    stack = 4,
    layer = 5,
    panel = 6,
    label = 7,
    heading = 8,
    number = 9,
    button = 10,
    control = 11,
    icon = 12,
    image = 13,
    spacer = 14,
    focus_ring = 15,
    input = 16,
    canvas = 17,
    dialog = 18,
    portal = 19,
    theme = 20,
    scroll = 21,
    virtual_list = 22,
    combobox = 23,
    option_row = 24,
    checkbox = 25,
    toggle_switch = 26,
    radio = 27,
    slider = 28,
    progress = 29,
    tabs = 30,
    tab = 31,
    divider = 32,
    badge = 33,
    gradient = 34,
    custom_base = 1024,
    _,

    pub fn fromCustom(id: u32) ComponentKindId {
        return @fromBackingInt(@intCast(@backingInt(ComponentKindId.custom_base) +| id));
    }

    pub fn isBuiltIn(self: ComponentKindId) bool {
        return @backingInt(self) < @backingInt(ComponentKindId.custom_base);
    }

    pub fn eql(a: ComponentKindId, b: ComponentKindId) bool {
        return a == b;
    }

    /// Derive a deterministic `ComponentKindId` for a Zig component type `T`.
    pub fn ofType(comptime T: type) ComponentKindId {
        const name = @typeName(T);
        const h = @import("../utils/hash.zig").fnv1a64(name);
        const low: u32 = @truncate(h);
        return @fromBackingInt(@intCast(@backingInt(ComponentKindId.custom_base) | (low & 0x7fff_ffff)));
    }
};

/// Sibling identity under one parent: `(parent, key, kind)`.
pub const SiblingIdentity = struct {
    parent: MountId,
    key: Key,
    kind: ComponentKindId,

    pub fn matchesKey(a: SiblingIdentity, b: SiblingIdentity) bool {
        return a.parent.eql(b.parent) and a.key.eql(b.key);
    }

    pub fn eql(a: SiblingIdentity, b: SiblingIdentity) bool {
        return a.matchesKey(b) and a.kind == b.kind;
    }
};

/// Epoch stamping transient `View` builders so escaped builders fail fast.
pub const ViewEpoch = struct {
    value: u64 = 1,

    pub fn next(self: *ViewEpoch) u64 {
        self.value +%= 1;
        if (self.value == 0) self.value = 1;
        return self.value;
    }

    pub fn eql(a: ViewEpoch, b: ViewEpoch) bool {
        return a.value == b.value;
    }
};

/// Handles for auxiliary UI tables.
pub const HandlerId = core.ids.Id(struct { _tag: u8 = 21 });
pub const TextId = core.ids.Id(struct { _tag: u8 = 22 });
pub const OverlayId = core.ids.Id(struct { _tag: u8 = 23 });
pub const PortalId = core.ids.Id(struct { _tag: u8 = 24 });
pub const FocusId = core.ids.Id(struct { _tag: u8 = 25 });
pub const StyleTokenId = u16;
pub const ThemeId = core.ids.Id(struct { _tag: u8 = 26 });
pub const PropId = u16;
pub const ExitLayerId = core.ids.Id(struct { _tag: u8 = 27 });
pub const ScopeId = reactive.ids.ScopeId;
pub const ReactiveNodeId = reactive.ids.NodeId;
pub const TargetId = reactive.ids.TargetId;

/// Convert an enum literal (`.controls`) or explicit `Key` into a concrete `Key`.
/// Rejects arbitrary unsupported types with a clear compile error.
pub fn normalizeKey(key: anytype) Key {
    const T = @TypeOf(key);
    if (T == Key) return key;
    if (T == u64 or T == usize or T == u32 or T == i64 or T == i32 or T == comptime_int) {
        return Key.item(@intCast(key));
    }
    return switch (@typeInfo(T)) {
        .enum_literal, .@"enum" => Key.name(@tagName(key)),
        .pointer => |info| switch (info.size) {
            .slice => if (info.child == u8) Key.name(key) else @compileError("slice key must be []const u8"),
            .one => switch (@typeInfo(info.child)) {
                .array => |arr| if (arr.child == u8) Key.name(key) else @compileError("array string key must be u8"),
                else => @compileError("unsupported pointer key type"),
            },
            else => @compileError("unsupported pointer key type"),
        },
        else => @compileError("key must be Key, enum literal, integer ID, or string slice"),
    };
}

test "mount identities normalize enum literals, integers, strings, and Keys" {
    const k1 = normalizeKey(.controls);
    const k2 = normalizeKey(Key.name("controls"));
    const k3 = normalizeKey("controls");
    const k4 = normalizeKey(@as(u64, 42));
    const k5 = normalizeKey(42);
    try std.testing.expect(k1.eql(k2));
    try std.testing.expect(k1.eql(k3));
    try std.testing.expect(k4.eql(k5));
    try std.testing.expect(!k1.eql(k4));
    try std.testing.expect(!Key.name("42").eql(k4));

    const Dummy = struct { x: u8 };
    const kid = ComponentKindId.ofType(Dummy);
    try std.testing.expect(!kid.isBuiltIn());
    try std.testing.expect(ComponentKindId.row.isBuiltIn());
}
