//! Strongly-typed generational handles and version stamps for the scene graph,
//! property trees, render graph, and presenter (spec/13, spec/14, spec/42).
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");

pub const MountId = ui.ids.MountId;

pub const NodeDomain = struct { _tag: u8 = 60 };
pub const TransformDomain = struct { _tag: u8 = 61 };
pub const ClipDomain = struct { _tag: u8 = 62 };
pub const EffectDomain = struct { _tag: u8 = 63 };
pub const ResourceDomain = struct { _tag: u8 = 64 };
pub const PassDomain = struct { _tag: u8 = 65 };
pub const CacheDomain = struct { _tag: u8 = 66 };

pub const SceneNodeId = core.ids.Id(NodeDomain);
pub const TransformId = core.ids.Id(TransformDomain);
pub const ClipId = core.ids.Id(ClipDomain);
pub const EffectId = core.ids.Id(EffectDomain);
pub const ResourceId = core.ids.Id(ResourceDomain);
pub const PassId = core.ids.Id(PassDomain);
pub const CacheId = core.ids.Id(CacheDomain);

pub const SnapshotId = enum(u64) { none = 0, _ };
pub const CompletionSerial = enum(u64) { none = 0, _ };
pub const WakeAttempt = enum(u64) { none = 0, _ };
pub const WaitToken = enum(u64) { none = 0, _ };
pub const SurfaceEpoch = u64;
pub const DeviceEpoch = u64;

/// Four-dimensional monotonically ordered scene version from spec/42-present.md.
pub const SceneVersion = struct {
    device: DeviceEpoch = 1,
    surface: SurfaceEpoch = 1,
    scene: u64 = 0,
    sequence: u64 = 0,

    pub fn eql(a: SceneVersion, b: SceneVersion) bool {
        return a.device == b.device and a.surface == b.surface and
            a.scene == b.scene and a.sequence == b.sequence;
    }

    pub fn matchesDomain(self: SceneVersion, device: DeviceEpoch, surface: SurfaceEpoch) bool {
        return self.device == device and self.surface == surface;
    }

    pub fn isNewerThan(self: SceneVersion, other: SceneVersion) bool {
        if (self.device != other.device) return self.device > other.device;
        if (self.surface != other.surface) return self.surface > other.surface;
        if (self.scene != other.scene) return self.scene > other.scene;
        return self.sequence > other.sequence;
    }
};

/// Resource version identifying a unique write generation inside a `RenderGraph`.
pub const ResourceVersion = struct {
    resource: ResourceId,
    version: u32,

    pub fn eql(a: ResourceVersion, b: ResourceVersion) bool {
        return a.resource.eql(b.resource) and a.version == b.version;
    }
};

test "scene version compares epochs in strict hierarchy" {
    const a: SceneVersion = .{ .device = 1, .surface = 1, .scene = 10, .sequence = 2 };
    const b: SceneVersion = .{ .device = 1, .surface = 1, .scene = 10, .sequence = 3 };
    const c: SceneVersion = .{ .device = 1, .surface = 2, .scene = 1, .sequence = 0 };
    const d: SceneVersion = .{ .device = 2, .surface = 1, .scene = 0, .sequence = 0 };
    try std.testing.expect(b.isNewerThan(a));
    try std.testing.expect(c.isNewerThan(b));
    try std.testing.expect(d.isNewerThan(c));
    try std.testing.expect(a.matchesDomain(1, 1));
    try std.testing.expect(!c.matchesDomain(1, 1));
}
