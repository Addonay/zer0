//! Strict painter-order draw batcher grouping adjacent compatible operations
//! by `(pipeline, target, texture, blend, clip)`, breaking on backdrop reads,
//! counting batch breaks, and applying early scissor rejection (spec/13-scene.md).
const std = @import("std");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const color_space = @import("color_space.zig");
const geometry = @import("geometry.zig");
const paint_record = @import("paint_record.zig");

pub const BatchKey = struct {
    pipeline_id: u16,
    target_id: u32,
    texture_id: u32,
    blend_mode: color_space.BlendMode,
    clip: ids.ClipId,

    pub fn eql(a: BatchKey, b: BatchKey) bool {
        return a.pipeline_id == b.pipeline_id and
            a.target_id == b.target_id and
            a.texture_id == b.texture_id and
            a.blend_mode == b.blend_mode and
            a.clip.eql(b.clip);
    }
};

pub const DrawBatch = struct {
    key: BatchKey,
    start_op: usize,
    op_count: usize,
    reads_backdrop: bool,
};

pub const BatchResult = struct {
    batches: std.ArrayList(DrawBatch) = .empty,
    batch_breaks: u64 = 0,
    backdrop_breaks: u64 = 0,
    culled_scissor: u64 = 0,

    pub fn deinit(self: *BatchResult, allocator: std.mem.Allocator) void {
        self.batches.deinit(allocator);
        self.* = undefined;
    }
};

/// Batch `ops` in strict painter order, skipping operations whose conservative
/// ink bounds lie entirely outside `scissor` (when known).
pub fn batchOps(
    allocator: std.mem.Allocator,
    ops: []const paint_record.PaintOp,
    target_id: u32,
    scissor: geometry.Rect,
) errors.Error!BatchResult {
    var result: BatchResult = .{};
    errdefer result.deinit(allocator);

    for (ops, 0..) |op, idx| {
        if (op.kind == .group_push or op.kind == .group_pop) {
            result.batch_breaks += 1;
            continue;
        }
        // Early scissor rejection when ink bounds are known.
        if (!op.ink_bounds.unknown) {
            const inter = op.ink_bounds.rect.intersect(scissor) orelse {
                result.culled_scissor += 1;
                continue;
            };
            if (inter.size.width <= 0 or inter.size.height <= 0) {
                result.culled_scissor += 1;
                continue;
            }
        }

        const key: BatchKey = .{
            .pipeline_id = op.pipeline_id,
            .target_id = target_id,
            .texture_id = op.texture_id,
            .blend_mode = op.blend_mode,
            .clip = op.clip,
        };
        const is_backdrop = op.readsBackdrop();
        if (is_backdrop) {
            result.backdrop_breaks += 1;
            result.batch_breaks += 1;
            try result.batches.append(allocator, .{
                .key = key,
                .start_op = idx,
                .op_count = 1,
                .reads_backdrop = true,
            });
            continue;
        }

        if (result.batches.items.len > 0) {
            var last = &result.batches.items[result.batches.items.len - 1];
            if (!last.reads_backdrop and last.key.eql(key) and last.start_op + last.op_count == idx) {
                last.op_count += 1;
                continue;
            }
            result.batch_breaks += 1;
        }
        try result.batches.append(allocator, .{
            .key = key,
            .start_op = idx,
            .op_count = 1,
            .reads_backdrop = false,
        });
    }
    return result;
}

test "batcher merges compatible adjacent ops, breaks on backdrop reads, and culls offscreen draws" {
    const tid = ids.TransformId.init(0, 1);
    const cid = ids.ClipId.init(0, 1);
    const eid = ids.EffectId.init(0, 1);
    const ops = [_]paint_record.PaintOp{
        .{ .kind = .rect, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.init(0, 0, 50, 50), .ink_bounds = geometry.InkBounds.fromRect(geometry.Rect.init(0, 0, 50, 50)), .pipeline_id = 1 },
        .{ .kind = .rect, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.init(10, 10, 50, 50), .ink_bounds = geometry.InkBounds.fromRect(geometry.Rect.init(10, 10, 50, 50)), .pipeline_id = 1 },
        // Offscreen draw gets scissor-culled.
        .{ .kind = .rect, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.init(900, 900, 20, 20), .ink_bounds = geometry.InkBounds.fromRect(geometry.Rect.init(900, 900, 20, 20)), .pipeline_id = 1 },
        // Backdrop read forces a batch break.
        .{ .kind = .backdrop_blur, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.init(0, 0, 50, 50), .ink_bounds = geometry.InkBounds.fromRect(geometry.Rect.init(0, 0, 50, 50)), .pipeline_id = 3 },
        .{ .kind = .rect, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.init(0, 0, 20, 20), .ink_bounds = geometry.InkBounds.fromRect(geometry.Rect.init(0, 0, 20, 20)), .pipeline_id = 1 },
    };
    var res = try batchOps(std.testing.allocator, &ops, 0, geometry.Rect.init(0, 0, 400, 400));
    defer res.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 3), res.batches.items.len);
    try std.testing.expectEqual(@as(usize, 2), res.batches.items[0].op_count);
    try std.testing.expectEqual(@as(u64, 1), res.culled_scissor);
    try std.testing.expectEqual(@as(u64, 1), res.backdrop_breaks);
}
