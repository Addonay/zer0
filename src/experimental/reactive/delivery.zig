//! Pre-reserved async completion delivery queue with coalescible ready bitmap
//! per spec/41-async.md. Every admitted request reserves its own terminal
//! completion slot up front, so even a capacity-1 delivery queue can never
//! deadlock a worker trying to post a terminal result or cleanup.
const std = @import("std");
const ids = @import("../../reactive/ids.zig");
const resource = @import("../../reactive/resource.zig");

pub const EnvelopeStatus = enum(u8) {
    empty,
    reserved,
    ready,
};

pub const DestructorFn = *const fn (std.mem.Allocator, *anyopaque) void;
pub const DeliverFn = *const fn (ctx: *anyopaque, outcome: Outcome, env: *const EnvelopeMeta) bool;

pub const EnvelopeMeta = struct {
    owner_slot: u32,
    owner_generation: u32,
    effect_generation: u32,
    attempt: ids.RequestId,
    input_revision: u64,
};

pub const Outcome = union(enum) {
    success: *anyopaque,
    failure: resource.Failure,
};

const CompletionSlot = struct {
    status: EnvelopeStatus = .empty,
    meta: EnvelopeMeta = undefined,
    outcome: ?Outcome = null,
    destructor: ?DestructorFn = null,
    /// Optional latest progress value (coalesced; never blocks terminal delivery).
    progress_percent: u8 = 0,
    has_progress: bool = false,
};

/// Single-transfer completion channel with pre-reserved slots and a ready bitmap.
/// Guarantees every payload is destroyed exactly once—even if rejected as stale
/// or abandoned on channel shutdown.
pub const DeliveryChannel = struct {
    allocator: std.mem.Allocator,
    slots: []CompletionSlot,
    ready_bits: []u64,
    ready_count: usize = 0,
    destroyed_count: usize = 0,
    stale_count: usize = 0,

    pub fn init(allocator: std.mem.Allocator, max_inflight: usize) !DeliveryChannel {
        std.debug.assert(max_inflight > 0);
        const slots = try allocator.alloc(CompletionSlot, max_inflight);
        errdefer allocator.free(slots);
        @memset(slots, .{});
        const words = (max_inflight + 63) / 64;
        const ready_bits = try allocator.alloc(u64, words);
        @memset(ready_bits, 0);
        return .{
            .allocator = allocator,
            .slots = slots,
            .ready_bits = ready_bits,
        };
    }

    pub fn deinit(self: *DeliveryChannel) void {
        for (self.slots) |*slot| {
            self.destroySlotPayload(slot);
        }
        self.allocator.free(self.slots);
        self.allocator.free(self.ready_bits);
        self.* = undefined;
    }

    fn setReadyBit(self: *DeliveryChannel, index: usize) void {
        const word = index / 64;
        const bit: u6 = @intCast(index % 64);
        const mask = @as(u64, 1) << bit;
        if ((self.ready_bits[word] & mask) == 0) {
            self.ready_bits[word] |= mask;
            self.ready_count += 1;
        }
    }

    fn clearReadyBit(self: *DeliveryChannel, index: usize) void {
        const word = index / 64;
        const bit: u6 = @intCast(index % 64);
        const mask = @as(u64, 1) << bit;
        if ((self.ready_bits[word] & mask) != 0) {
            self.ready_bits[word] &= ~mask;
            self.ready_count -= 1;
        }
    }

    fn destroySlotPayload(self: *DeliveryChannel, slot: *CompletionSlot) void {
        if (slot.outcome) |outcome| {
            switch (outcome) {
                .success => |ptr| {
                    if (slot.destructor) |destroy| {
                        destroy(self.allocator, ptr);
                        self.destroyed_count += 1;
                    }
                },
                .failure => {},
            }
        }
        slot.outcome = null;
        slot.destructor = null;
        slot.has_progress = false;
        slot.status = .empty;
    }

    /// Reserve a terminal completion slot when admitting a request.
    /// Returns `error.QueueFull` if all pre-allocated slots are occupied.
    pub fn reserveSlot(self: *DeliveryChannel, meta: EnvelopeMeta) error{QueueFull}!usize {
        for (self.slots, 0..) |*slot, i| {
            if (slot.status == .empty) {
                slot.* = .{
                    .status = .reserved,
                    .meta = meta,
                };
                return i;
            }
        }
        return error.QueueFull;
    }

    /// Coalescible progress update. Replaces any earlier unread progress byte.
    pub fn reportProgress(self: *DeliveryChannel, slot_index: usize, percent: u8) void {
        if (slot_index >= self.slots.len) return;
        const slot = &self.slots[slot_index];
        if (slot.status != .reserved) return;
        slot.progress_percent = @min(percent, 100);
        slot.has_progress = true;
    }

    /// Deliver terminal completion into a pre-reserved slot. Never allocates and
    /// never blocks even when queue capacity is 1.
    pub fn postTerminal(
        self: *DeliveryChannel,
        slot_index: usize,
        outcome: Outcome,
        destructor: ?DestructorFn,
    ) void {
        std.debug.assert(slot_index < self.slots.len);
        const slot = &self.slots[slot_index];
        std.debug.assert(slot.status == .reserved);
        slot.outcome = outcome;
        slot.destructor = destructor;
        slot.status = .ready;
        self.setReadyBit(slot_index);
    }

    /// Post directly without prior reservation; returns false (and caller keeps
    /// destruction responsibility!) if no slot is free.
    pub fn tryPost(
        self: *DeliveryChannel,
        meta: EnvelopeMeta,
        outcome: Outcome,
        destructor: ?DestructorFn,
    ) bool {
        const idx = self.reserveSlot(meta) catch return false;
        self.postTerminal(idx, outcome, destructor);
        return true;
    }

    /// Drain all ready envelopes through `deliver_fn`. Returning `false` from
    /// `deliver_fn` marks the envelope stale and destroys its payload cleanly.
    pub fn drain(self: *DeliveryChannel, ctx: *anyopaque, deliver_fn: DeliverFn) usize {
        var processed: usize = 0;
        for (self.ready_bits, 0..) |*word_ptr, w| {
            var bits = word_ptr.*;
            while (bits != 0) {
                const tz: u6 = @intCast(@ctz(bits));
                const idx = w * 64 + tz;
                bits &= bits - 1;
                if (idx >= self.slots.len) break;

                self.clearReadyBit(idx);
                var slot = &self.slots[idx];
                if (slot.status != .ready) continue;
                const outcome = slot.outcome orelse {
                    slot.status = .empty;
                    continue;
                };
                const meta = slot.meta;
                const accepted = deliver_fn(ctx, outcome, &meta);
                if (!accepted) {
                    self.stale_count += 1;
                }
                // Channel retains ownership and always destroys the transferred
                // payload once delivery handling completes (accepted or rejected).
                self.destroySlotPayload(slot);
                processed += 1;
            }
        }
        return processed;
    }
};

test "capacity-1 delivery channel never deadlocks and destroys rejected envelopes" {
    var ch = try DeliveryChannel.init(std.testing.allocator, 1);
    defer ch.deinit();

    const slot = try ch.reserveSlot(.{
        .owner_slot = 301,
        .owner_generation = 7,
        .effect_generation = 1,
        .attempt = 44,
        .input_revision = 1,
    });
    // Coalescible progress overwrites without occupying another slot.
    ch.reportProgress(slot, 10);
    ch.reportProgress(slot, 80);

    // Extra concurrent admission fails cleanly instead of blocking.
    try std.testing.expectError(
        error.QueueFull,
        ch.reserveSlot(.{
            .owner_slot = 301,
            .owner_generation = 7,
            .effect_generation = 2,
            .attempt = 45,
            .input_revision = 2,
        }),
    );

    const payload = try std.testing.allocator.create(u64);
    payload.* = 999;
    const destroy = struct {
        fn run(alloc: std.mem.Allocator, raw: *anyopaque) void {
            const p: *u64 = @ptrCast(@alignCast(raw));
            alloc.destroy(p);
        }
    }.run;
    ch.postTerminal(slot, .{ .success = payload }, destroy);

    var dummy: u8 = 0;
    const reject = struct {
        fn deliver(_: *anyopaque, _: Outcome, _: *const EnvelopeMeta) bool {
            return false;
        }
    }.deliver;
    try std.testing.expectEqual(@as(usize, 1), ch.drain(&dummy, reject));
    try std.testing.expectEqual(@as(usize, 1), ch.stale_count);
    try std.testing.expectEqual(@as(usize, 1), ch.destroyed_count);
}
