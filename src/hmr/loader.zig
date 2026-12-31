//! Versioned dynamic library loader for zer0 HMR guest `.so` modules.
//!
//! Copies each new shared library to a unique per-generation temp path before
//! `dlopen(path, RTLD_NOW)` so glibc/macOS never return a stale cached handle,
//! validates `ABI_VERSION` and `abi_hash` upfront before running any guest code,
//! and cleanly `dlclose()`s + unlinks the temporary copy on unload.
const std = @import("std");
const builtin = @import("builtin");
const abi = @import("abi.zig");

pub const LoadError = error{
    SourceReadFailed,
    CopyWriteFailed,
    DlOpenFailed,
    MissingEntrySymbol,
    AbiVersionMismatch,
    AbiLayoutMismatch,
    OutOfMemory,
};

pub const GuestModule = struct {
    allocator: std.mem.Allocator,
    handle: *anyopaque,
    vtable: *const abi.GuestVTable,
    copy_path_z: [:0]u8,
    generation: u64,

    /// Copy `so_path` to a unique temporary file, open with `RTLD_NOW`, look up
    /// `zer0_hmr_entry`, and verify exact ABI version & struct-layout hash.
    pub fn load(
        allocator: std.mem.Allocator,
        so_path: []const u8,
        generation: u64,
        diag_buf: ?[]u8,
        diag_len: ?*usize,
    ) LoadError!GuestModule {
        if (diag_len) |dl| dl.* = 0;

        const pid: u32 = if (builtin.os.tag == .linux) @intCast(std.os.linux.getpid()) else 0;
        const src_dir = std.fs.path.dirname(so_path) orelse ".";

        const src_z = try allocator.dupeSentinel(u8, so_path, 0);
        defer allocator.free(src_z);

        // Prefer a same-directory unique temp copy so Linux `FICLONE` (Btrfs/XFS)
        // creates a brand-new inode with zero data copies in ~30us, while still
        // defeating glibc's `(st_dev, st_ino)` dlopen cache! Fall back to `/tmp/`.
        var copy_path_z = try std.fmt.allocPrintSentinel(
            allocator,
            "{s}/.zer0_hmr_{d}_{d}.so",
            .{ src_dir, pid, generation },
            0,
        );
        var stage_path_z = try std.fmt.allocPrintSentinel(
            allocator,
            "{s}/.zer0_hmr_{d}_{d}.so.tmp",
            .{ src_dir, pid, generation },
            0,
        );

        copyFileAtomic(src_z, stage_path_z, copy_path_z) catch {
            allocator.free(copy_path_z);
            allocator.free(stage_path_z);
            copy_path_z = try std.fmt.allocPrintSentinel(
                allocator,
                "/tmp/zer0_hmr_{d}_{d}.so",
                .{ pid, generation },
                0,
            );
            stage_path_z = try std.fmt.allocPrintSentinel(
                allocator,
                "/tmp/zer0_hmr_{d}_{d}.so.tmp",
                .{ pid, generation },
                0,
            );
            copyFileAtomic(src_z, stage_path_z, copy_path_z) catch |err| {
                allocator.free(stage_path_z);
                allocator.free(copy_path_z);
                writeDiag(diag_buf, diag_len, "failed copying guest library: {s} ({s})", .{ so_path, @errorName(err) });
                return switch (err) {
                    error.SourceReadFailed => error.SourceReadFailed,
                    else => error.CopyWriteFailed,
                };
            };
        };
        allocator.free(stage_path_z);
        errdefer allocator.free(copy_path_z);
        errdefer _ = std.c.unlink(copy_path_z.ptr);

        const handle = std.c.dlopen(copy_path_z.ptr, .{ .NOW = true }) orelse {
            const dl_err = if (std.c.dlerror()) |ptr| std.mem.sliceTo(ptr, 0) else "unknown dlopen error";
            writeDiag(diag_buf, diag_len, "dlopen failed: {s}", .{dl_err});
            return error.DlOpenFailed;
        };
        errdefer _ = std.c.dlclose(handle);

        const raw_sym = std.c.dlsym(handle, abi.ENTRY_SYMBOL.ptr) orelse {
            writeDiag(diag_buf, diag_len, "missing symbol `{s}` — did you call `zer0.hmr.exportApp(...)`?", .{abi.ENTRY_SYMBOL});
            return error.MissingEntrySymbol;
        };
        const entry_fn: abi.EntryFn = @ptrCast(@alignCast(raw_sym));
        const vtable = entry_fn();

        if (vtable.abi_version != abi.ABI_VERSION) {
            writeDiag(diag_buf, diag_len, "HMR ABI version mismatch: guest={d}, host={d}", .{ vtable.abi_version, abi.ABI_VERSION });
            return error.AbiVersionMismatch;
        }
        if (vtable.abi_hash != abi.abi_hash) {
            writeDiag(diag_buf, diag_len, "HMR ABI struct layout mismatch (guest=0x{x}, host=0x{x}) — rebuild host & guest with matching Zig/optimize flags", .{ vtable.abi_hash, abi.abi_hash });
            return error.AbiLayoutMismatch;
        }

        return .{
            .allocator = allocator,
            .handle = handle,
            .vtable = vtable,
            .copy_path_z = copy_path_z,
            .generation = generation,
        };
    }

    /// Close the shared library handle and remove the temporary copy on disk.
    /// Caller MUST guarantee zero live code/rodata pointers into this module!
    pub fn unload(self: *GuestModule) void {
        _ = std.c.dlclose(self.handle);
        forgetUnwindInfo();
        _ = std.c.unlink(self.copy_path_z.ptr);
        self.allocator.free(self.copy_path_z);
        self.* = undefined;
    }
};

/// Zig's stack traces, which the debug allocator takes at every allocation,
/// remember where each library was loaded. The next one may be mapped over
/// where this one was, and walking its frames would read what is gone; with
/// the list empty, Zig makes it again.
fn forgetUnwindInfo() void {
    if (builtin.object_format != .elf or std.debug.SelfInfo == void) return;
    const info = std.debug.getSelfDebugInfo() catch return;
    if (!@hasField(std.debug.SelfInfo, "ranges")) return;
    const io = std.Options.debug_io;
    info.rwlock.lockUncancelable(io);
    defer info.rwlock.unlock(io);
    info.ranges.clearRetainingCapacity();
    if (std.debug.SelfInfo.can_unwind) if (info.unwind_cache) |cache| @memset(cache, .empty);
}

fn writeDiag(buf_opt: ?[]u8, len_opt: ?*usize, comptime fmt: []const u8, args: anytype) void {
    const buf = buf_opt orelse return;
    const out_len = len_opt orelse return;
    const slice = std.fmt.bufPrint(buf, fmt, args) catch buf[0..0];
    out_len.* = slice.len;
}

fn copyFileAtomic(src_z: [:0]const u8, stage_z: [:0]const u8, dst_z: [:0]const u8) !void {
    const in_fd = std.c.open(src_z.ptr, .{ .ACCMODE = .RDONLY }, @as(std.c.mode_t, 0));
    if (in_fd < 0) return error.SourceReadFailed;
    defer _ = std.c.close(in_fd);

    const out_fd = std.c.open(
        stage_z.ptr,
        .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true },
        @as(std.c.mode_t, 0o755),
    );
    if (out_fd < 0) return error.CopyWriteFailed;
    var closed = false;
    errdefer {
        if (!closed) _ = std.c.close(out_fd);
        _ = std.c.unlink(stage_z.ptr);
    }

    // Fast path on Linux Btrfs/XFS: zero-copy CoW reflink (`FICLONE`) creates a
    // brand-new inode in microseconds without copying megabytes of DWARF data!
    var cloned = false;
    if (builtin.os.tag == .linux) {
        const FICLONE: u32 = 0x40049409;
        const rc = std.os.linux.ioctl(out_fd, FICLONE, @as(usize, @intCast(in_fd)));
        if (std.os.linux.errno(rc) == .SUCCESS) {
            cloned = true;
        }
    }

    if (!cloned) {
        var buf: [65536]u8 = undefined;
        while (true) {
            const n = std.c.read(in_fd, &buf, buf.len);
            if (n < 0) return error.SourceReadFailed;
            if (n == 0) break;
            var off: usize = 0;
            const total: usize = @intCast(n);
            while (off < total) {
                const w = std.c.write(out_fd, buf[off..].ptr, total - off);
                if (w <= 0) return error.CopyWriteFailed;
                off += @intCast(w);
            }
        }
    }
    _ = std.c.close(out_fd);
    closed = true;

    if (std.c.rename(stage_z.ptr, dst_z.ptr) != 0) {
        _ = std.c.unlink(stage_z.ptr);
        return error.CopyWriteFailed;
    }
}
