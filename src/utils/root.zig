//! General-purpose utilities, data structures, allocators, text helpers,
//! concurrency primitives, and testing helpers shared across zer0.
pub const meta = @import("meta.zig");
pub const hash = @import("hash.zig");
pub const bits = @import("bits.zig");
pub const sort = @import("sort.zig");
pub const diff = @import("diff.zig");
pub const rng = @import("rng.zig");
pub const alloc = @import("alloc.zig");
pub const scratch = @import("scratch.zig");
pub const pool = @import("pool.zig");
pub const slot_map = @import("slot_map.zig");
pub const dense_map = @import("dense_map.zig");
pub const small_vec = @import("small_vec.zig");
pub const ring = @import("ring.zig");
pub const intrusive = @import("intrusive.zig");
pub const sparse_set = @import("sparse_set.zig");
pub const stack = @import("stack.zig");
pub const heap = @import("heap.zig");
pub const ordered_map = @import("ordered_map.zig");
pub const ordered_string_map = @import("ordered_string_map.zig");
pub const lru = @import("lru.zig");
pub const cache = @import("cache.zig");
pub const intern = @import("intern.zig");
pub const rc = @import("rc.zig");
pub const str = @import("str.zig");
pub const utf8 = @import("utf8.zig");
pub const fmt = @import("fmt.zig");
pub const path = @import("path.zig");
pub const buf = @import("buf.zig");
pub const atomic = @import("atomic.zig");
pub const lock = @import("lock.zig");
pub const cancel = @import("cancel.zig");
pub const channel = @import("channel.zig");
pub const callbacks = @import("callbacks.zig");
pub const defer_queue = @import("defer_queue.zig");
pub const budget = @import("budget.zig");
pub const metrics = @import("metrics.zig");
pub const debug = @import("debug.zig");
pub const testing = @import("testing.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
