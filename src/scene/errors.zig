//! Explicit errors and compositor telemetry counters for `src/scene/`.
const std = @import("std");

pub const Error = error{
    CycleDetected,
    UninitializedRead,
    FeedbackLoop,
    InvalidExtent,
    InvalidFormat,
    InvalidParameters,
    SingularTransform,
    PatchGap,
    StaleGeneration,
    DeviceLost,
    Overflow,
    BudgetExceeded,
    NodeNotFound,
    OutOfMemory,
};

pub const FrameStats = struct {
    draws_submitted: u64 = 0,
    draws_culled_scissor: u64 = 0,
    batches_emitted: u64 = 0,
    batch_breaks: u64 = 0,
    backdrop_breaks: u64 = 0,
    passes_declared: u64 = 0,
    passes_culled: u64 = 0,
    transient_bytes_allocated: usize = 0,
    peak_concurrent_bytes: usize = 0,
    aliasing_reuses: u64 = 0,
    pixels_recomputed: u64 = 0,
    pixels_presented: u64 = 0,
    cache_hits: u64 = 0,
    cache_misses: u64 = 0,
    cache_promotions: u64 = 0,
    cache_evictions: u64 = 0,
};

test "frame stats initializes cleanly to zeros" {
    const s: FrameStats = .{};
    try std.testing.expectEqual(@as(u64, 0), s.batch_breaks);
    try std.testing.expectEqual(@as(usize, 0), s.peak_concurrent_bytes);
}
