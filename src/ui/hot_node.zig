//! Compact hot retained node record obeying the 64-byte budget from
//! spec/53-internals.md (verified at compile time!). Optional metadata, debug
//! labels, payloads, and handlers live in cold side tables.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");

pub const none_slot: u32 = std.math.maxInt(u32);

/// Hot layout/traversal/invalidation record stored contiguously inside `MountTree`.
/// Budget: <= 64 bytes per mounted node (~6.10 MiB for 100,000 nodes).
pub const HotNode = struct {
    // 16 bytes: parent and sibling intrusive traversal indices (raw slot indices).
    parent: u32 = none_slot,
    first_child: u32 = none_slot,
    last_child: u32 = none_slot,
    next_sibling: u32 = none_slot,

    // 16 bytes: local rectangle (x, y, w, h).
    rect: core.geometry.Rect = core.geometry.Rect.zero,

    // 8 bytes: previous sibling + generation (keeps doubly-linked removal O(1) while staying <= 64B).
    prev_sibling: u32 = none_slot,
    generation: u32 = 1,

    // 8 bytes: property slice range index & kind.
    props_start: u32 = 0,
    props_count: u16 = 0,
    kind: u16 = 0,

    // 4 bytes: dirty flags + lifecycle flags.
    dirty: u16 = 0,
    flags: u16 = 0,

    // 4 bytes: semantic / handler cold table index.
    semantic_idx: u32 = none_slot,

    // 8 bytes: version / epoch summary.
    version: u64 = 1,

    pub const flag_alive: u16 = 1 << 0;
    pub const flag_visible: u16 = 1 << 1;
    pub const flag_enabled: u16 = 1 << 2;
    pub const flag_focusable: u16 = 1 << 3;
    pub const flag_exiting: u16 = 1 << 4;
    pub const flag_portal: u16 = 1 << 5;
    pub const flag_has_scope: u16 = 1 << 6;
    pub const flag_busy: u16 = 1 << 7;
    pub const flag_selected: u16 = 1 << 8;
    pub const flag_checked: u16 = 1 << 9;
    pub const flag_active: u16 = 1 << 10;

    pub fn isAlive(self: HotNode) bool {
        return (self.flags & flag_alive) != 0;
    }

    pub fn isVisible(self: HotNode) bool {
        return (self.flags & flag_visible) != 0;
    }

    pub fn isEnabled(self: HotNode) bool {
        return (self.flags & flag_enabled) != 0;
    }

    pub fn isFocusable(self: HotNode) bool {
        return (self.flags & flag_focusable) != 0;
    }

    pub fn isExiting(self: HotNode) bool {
        return (self.flags & flag_exiting) != 0;
    }

    pub fn kindId(self: HotNode) ids.ComponentKindId {
        return @fromBackingInt(@intCast(self.kind));
    }

    pub fn dirtySet(self: HotNode) core.flags.DirtySet {
        return core.flags.DirtySet{ .bits = .{ .mask = @truncate(self.dirty) } };
    }

    pub fn setDirtySet(self: *HotNode, set: core.flags.DirtySet) void {
        self.dirty = @intCast(set.bits.mask);
    }

    pub fn addDirty(self: *HotNode, what: core.flags.Dirty) void {
        var s = self.dirtySet();
        s.insert(what);
        self.setDirtySet(s);
    }

    pub fn mergeDirty(self: *HotNode, set: core.flags.DirtySet) void {
        self.setDirtySet(self.dirtySet().unionWith(set));
    }

    pub fn clearDirty(self: *HotNode) void {
        self.dirty = 0;
    }

    pub fn hasDirty(self: HotNode) bool {
        return self.dirty != 0;
    }
};

comptime {
    if (@sizeOf(HotNode) > 64) {
        @compileError("HotNode exceeded the 64-byte budget from spec/53-internals.md");
    }
}

test "hot node stays within 64-byte budget and encodes dirty flags" {
    try std.testing.expect(@sizeOf(HotNode) <= 64);
    var n: HotNode = .{ .flags = HotNode.flag_alive | HotNode.flag_visible };
    try std.testing.expect(n.isAlive());
    try std.testing.expect(n.isVisible());
    try std.testing.expect(!n.hasDirty());
    n.addDirty(.paint);
    n.addDirty(.semantics);
    try std.testing.expect(n.dirtySet().contains(.paint));
    try std.testing.expect(n.dirtySet().contains(.semantics));
    try std.testing.expect(!n.dirtySet().contains(.layout));
    n.clearDirty();
    try std.testing.expect(!n.hasDirty());
}
