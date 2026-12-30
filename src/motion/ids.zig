//! Strongly-typed handles and track identity keys for the motion subsystem
//! (spec/19-motion.md, spec/47-motion-api.md).
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");

pub const MountId = ui.ids.MountId;

pub const TrackDomain = struct { _tag: u8 = 40 };
pub const TimelineDomain = struct { _tag: u8 = 41 };
pub const TransitionDomain = struct { _tag: u8 = 42 };
pub const SimDomain = struct { _tag: u8 = 43 };
pub const OverlayDomain = struct { _tag: u8 = 44 };

pub const TrackId = core.ids.Id(TrackDomain);
pub const TimelineId = core.ids.Id(TimelineDomain);
pub const TransitionId = core.ids.Id(TransitionDomain);
pub const SimId = core.ids.Id(SimDomain);
pub const LayerId = core.ids.Id(OverlayDomain);

/// Animated property channel identity. Custom channels start at `custom_base`.
pub const ChannelId = enum(u32) {
    opacity = 1,
    translate_x = 2,
    translate_y = 3,
    translate_z = 4,
    scale_x = 5,
    scale_y = 6,
    scale = 7,
    rotation = 8,
    width = 9,
    height = 10,
    corner_radius = 11,
    border_width = 12,
    background_color = 13,
    foreground_color = 14,
    border_color = 15,
    blur_radius = 16,
    shadow_radius = 17,
    shadow_offset_y = 18,
    scroll_x = 19,
    scroll_y = 20,
    clip_rect = 21,
    transform = 22,
    shader_param_0 = 23,
    shader_param_1 = 24,
    custom_base = 1024,
    _,

    pub fn fromCustom(offset: u32) ChannelId {
        return @fromBackingInt(@intCast(@backingInt(ChannelId.custom_base) +| offset));
    }

    pub fn isSpatial(self: ChannelId) bool {
        return switch (self) {
            .translate_x, .translate_y, .translate_z, .scale_x, .scale_y, .scale, .rotation, .width, .height, .scroll_x, .scroll_y, .clip_rect, .transform => true,
            else => false,
        };
    }

    pub fn isAlphaBounded(self: ChannelId) bool {
        return self == .opacity;
    }

    pub fn isColor(self: ChannelId) bool {
        return switch (self) {
            .background_color, .foreground_color, .border_color => true,
            else => false,
        };
    }
};

/// Canonical identity of an animation track: mount, channel, and optional user key.
/// One writer owns a `TrackKey` unless additive blending is explicitly enabled.
pub const TrackKey = struct {
    mount: MountId = MountId.invalid(),
    channel: ChannelId = .opacity,
    user_key: u64 = 0,

    pub fn init(mount: MountId, channel: ChannelId, user_key: u64) TrackKey {
        return .{ .mount = mount, .channel = channel, .user_key = user_key };
    }

    pub fn eql(a: TrackKey, b: TrackKey) bool {
        return a.mount.eql(b.mount) and a.channel == b.channel and a.user_key == b.user_key;
    }

    pub fn hash(self: TrackKey) u64 {
        var h: u64 = 14695981039346656037;
        inline for (.{ self.mount.slot, self.mount.generation, @backingInt(self.channel) }) |v| {
            h ^= v;
            h *%= 1099511628211;
        }
        h ^= self.user_key;
        h *%= 1099511628211;
        return h;
    }
};

pub const TrackKeyContext = struct {
    pub fn hash(_: TrackKeyContext, k: TrackKey) u64 {
        return k.hash();
    }
    pub fn eql(_: TrackKeyContext, a: TrackKey, b: TrackKey) bool {
        return a.eql(b);
    }
};

/// Termination cause recorded in traces and completion callbacks.
pub const TerminationCause = enum(u8) {
    active,
    settled,
    finished,
    cancelled,
    retargeted,
    preempted,
    lifetime_expired,
    reduced_motion,
    owner_disposed,
    destination_missing,
    device_lost,
    unstable_quarantined,
};

/// Priority tiers governing channel ownership when multiple sources compete.
pub const SourcePriority = enum(u8) {
    decorative = 0,
    ambient = 1,
    reactive = 2,
    timeline = 3,
    transition = 4,
    direct_manipulation = 5,

    pub fn outranks(self: SourcePriority, other: SourcePriority) bool {
        return @backingInt(self) >= @backingInt(other);
    }
};

test "track keys distinguish mount generation, channel, and user key" {
    const m1 = MountId.init(1, 1);
    const m1_stale = MountId.init(1, 2);
    const a = TrackKey.init(m1, .translate_x, 0);
    const b = TrackKey.init(m1_stale, .translate_x, 0);
    const c = TrackKey.init(m1, .opacity, 0);
    const d = TrackKey.init(m1, .translate_x, 9);
    try std.testing.expect(!a.eql(b));
    try std.testing.expect(!a.eql(c));
    try std.testing.expect(!a.eql(d));
    try std.testing.expect(a.hash() != b.hash());
    try std.testing.expect(ChannelId.translate_x.isSpatial());
    try std.testing.expect(ChannelId.opacity.isAlphaBounded());
    try std.testing.expect(SourcePriority.direct_manipulation.outranks(.decorative));
}
