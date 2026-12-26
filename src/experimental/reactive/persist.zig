//! Versioned state persistence envelopes with FNV-1a integrity checksums,
//! ordered schema migrations (`v1 -> v2 -> v3`), corruption fallback, and a
//! durable debounced autosave queue that survives view unmount (spec/41-async.md).
const std = @import("std");
const core = @import("../../core/root.zig");
const utils = @import("../../utils/root.zig");

pub const SchemaVersion = u32;
pub const magic_header = "Z0ST";

pub const Error = error{
    CorruptEnvelope,
    ChecksumMismatch,
    UnsupportedVersion,
    BufferTooSmall,
    MissingMigration,
    OutOfMemory,
};

pub const Header = struct {
    version: SchemaVersion,
    payload_len: u32,
    checksum: u64,
};

/// Encode `payload` into a checksummed binary envelope:
/// `[4B magic "Z0ST"][4B version LE][4B len LE][8B fnv1a64 LE][payload...]`.
pub fn encodeEnvelope(
    allocator: std.mem.Allocator,
    version: SchemaVersion,
    payload: []const u8,
) ![]u8 {
    const header_size = 4 + 4 + 4 + 8;
    const total = header_size + payload.len;
    const out = try allocator.alloc(u8, total);
    @memcpy(out[0..4], magic_header);
    std.mem.writeInt(u32, out[4..8], version, .little);
    std.mem.writeInt(u32, out[8..12], @intCast(payload.len), .little);
    const sum = utils.hash.fnv1a64(payload);
    std.mem.writeInt(u64, out[12..20], sum, .little);
    @memcpy(out[20..total], payload);
    return out;
}

pub const DecodedEnvelope = struct {
    version: SchemaVersion,
    payload: []const u8,
};

/// Decode and verify envelope magic, length, and FNV-1a checksum.
pub fn decodeEnvelope(bytes: []const u8) Error!DecodedEnvelope {
    if (bytes.len < 20) return error.CorruptEnvelope;
    if (!std.mem.eql(u8, bytes[0..4], magic_header)) return error.CorruptEnvelope;
    const version = std.mem.readInt(u32, bytes[4..8], .little);
    const len = std.mem.readInt(u32, bytes[8..12], .little);
    const stored_sum = std.mem.readInt(u64, bytes[12..20], .little);
    if (bytes.len != 20 + len) return error.CorruptEnvelope;
    const payload = bytes[20 .. 20 + len];
    if (utils.hash.fnv1a64(payload) != stored_sum) return error.ChecksumMismatch;
    return .{ .version = version, .payload = payload };
}

/// One step migrating persisted bytes from `from_version` to `to_version`.
pub const Migration = struct {
    from_version: SchemaVersion,
    to_version: SchemaVersion,
    transform_fn: *const fn (std.mem.Allocator, []const u8) anyerror![]u8,
};

/// Apply ordered migrations until `version == target_version`.
/// Caller owns returned slice.
pub fn migratePayload(
    allocator: std.mem.Allocator,
    start_version: SchemaVersion,
    target_version: SchemaVersion,
    initial_payload: []const u8,
    migrations: []const Migration,
) ![]u8 {
    if (start_version > target_version) return error.UnsupportedVersion;
    var current_version = start_version;
    var current = try allocator.dupe(u8, initial_payload);
    errdefer allocator.free(current);

    while (current_version < target_version) {
        var matched: ?Migration = null;
        for (migrations) |m| {
            if (m.from_version == current_version and m.to_version > current_version and m.to_version <= target_version) {
                matched = m;
                break;
            }
        }
        const step = matched orelse return error.MissingMigration;
        const next = try step.transform_fn(allocator, current);
        allocator.free(current);
        current = next;
        current_version = step.to_version;
    }
    return current;
}

/// Debounced durable autosave queue owned by an application service rather than
/// a transient tab/view scope (spec/41-async.md).
pub const AutosaveQueue = struct {
    debounce: core.time.Duration,
    dirty: bool = false,
    pending_revision: u64 = 0,
    last_saved_revision: u64 = 0,
    deadline: ?core.time.Instant = null,
    saves_completed: u64 = 0,
    saves_failed: u64 = 0,

    pub fn init(debounce: core.time.Duration) AutosaveQueue {
        return .{ .debounce = debounce };
    }

    pub fn markDirty(self: *AutosaveQueue, revision: u64, now: core.time.Instant) void {
        if (revision <= self.last_saved_revision and !self.dirty) return;
        self.dirty = true;
        self.pending_revision = @max(self.pending_revision, revision);
        self.deadline = now.plus(self.debounce);
    }

    /// Returns the revision to flush when the debounce window has elapsed.
    pub fn pollDueRevision(self: *const AutosaveQueue, now: core.time.Instant) ?u64 {
        if (!self.dirty) return null;
        const d = self.deadline orelse return null;
        if (now.ns < d.ns) return null;
        return self.pending_revision;
    }

    /// Force an immediate flush revision (e.g. app shutdown or explicit Save).
    pub fn flushRevision(self: *const AutosaveQueue) ?u64 {
        return if (self.dirty) self.pending_revision else null;
    }

    pub fn markSaved(self: *AutosaveQueue, saved_revision: u64) void {
        self.last_saved_revision = @max(self.last_saved_revision, saved_revision);
        self.saves_completed += 1;
        if (self.pending_revision <= self.last_saved_revision) {
            self.dirty = false;
            self.deadline = null;
        }
    }

    pub fn markFailed(self: *AutosaveQueue, now: core.time.Instant, retry_delay: core.time.Duration) void {
        self.saves_failed += 1;
        self.deadline = now.plus(retry_delay);
    }
};

test "persist envelope detects tampering and runs ordered schema migrations" {
    const raw = try encodeEnvelope(std.testing.allocator, 1, "v1data");
    defer std.testing.allocator.free(raw);

    const ok = try decodeEnvelope(raw);
    try std.testing.expectEqual(@as(SchemaVersion, 1), ok.version);
    try std.testing.expectEqualStrings("v1data", ok.payload);

    // Flipping one payload byte triggers ChecksumMismatch.
    var bad = try std.testing.allocator.dupe(u8, raw);
    defer std.testing.allocator.free(bad);
    bad[bad.len - 1] ^= 0xff;
    try std.testing.expectError(error.ChecksumMismatch, decodeEnvelope(bad));

    const migrations = [_]Migration{
        .{
            .from_version = 1,
            .to_version = 2,
            .transform_fn = struct {
                fn m(alloc: std.mem.Allocator, in: []const u8) anyerror![]u8 {
                    return std.fmt.allocPrint(alloc, "{s}->v2", .{in});
                }
            }.m,
        },
        .{
            .from_version = 2,
            .to_version = 3,
            .transform_fn = struct {
                fn m(alloc: std.mem.Allocator, in: []const u8) anyerror![]u8 {
                    return std.fmt.allocPrint(alloc, "{s}->v3", .{in});
                }
            }.m,
        },
    };
    const upgraded = try migratePayload(std.testing.allocator, 1, 3, ok.payload, &migrations);
    defer std.testing.allocator.free(upgraded);
    try std.testing.expectEqualStrings("v1data->v2->v3", upgraded);
}

test "autosave queue debounces edits and retries failures cleanly" {
    var q = AutosaveQueue.init(core.time.Duration.fromMs(200));
    const ms = struct {
        fn t(v: i64) core.time.Instant {
            return core.time.Instant.fromNs(v * core.time.ns_per_ms);
        }
    }.t;

    q.markDirty(1, ms(0));
    q.markDirty(2, ms(100));
    try std.testing.expect(q.pollDueRevision(ms(250)) == null);
    try std.testing.expectEqual(@as(?u64, 2), q.pollDueRevision(ms(300)));

    q.markFailed(ms(300), core.time.Duration.fromMs(500));
    try std.testing.expect(q.pollDueRevision(ms(700)) == null);
    try std.testing.expectEqual(@as(?u64, 2), q.pollDueRevision(ms(800)));

    q.markSaved(2);
    try std.testing.expect(!q.dirty);
    try std.testing.expectEqual(@as(u64, 1), q.saves_completed);
    try std.testing.expectEqual(@as(u64, 1), q.saves_failed);
}
