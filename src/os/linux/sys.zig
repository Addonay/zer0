//! Thin libc wrappers shared by the Linux backends: monotonic time, polling,
//! an eventfd for cross-thread wakes, non-blocking pipes and `dlopen`.
const std = @import("std");

pub const fd_t = std.c.fd_t;
pub const pollfd = std.c.pollfd;
pub const POLL = std.c.POLL;

extern "c" fn close(fd: fd_t) c_int;
extern "c" fn pipe2(fds: *[2]fd_t, flags: c_int) c_int;
extern "c" fn clock_gettime(clk: c_int, tp: *Timespec) c_int;

const Timespec = extern struct { sec: isize, nsec: isize };
const CLOCK_MONOTONIC = 1;
pub const O_NONBLOCK: c_int = 0o4000;
pub const O_CLOEXEC: c_int = 0o2000000;
const EFD_NONBLOCK: c_uint = 0o4000;
const EFD_CLOEXEC: c_uint = 0o2000000;
pub const F_SETFL: c_int = 4;
pub const F_GETFL: c_int = 3;

/// Monotonic nanoseconds since an arbitrary start.
pub fn nowNs() u64 {
    var ts: Timespec = undefined;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
    return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
}

pub fn closeFd(fd: fd_t) void {
    _ = close(fd);
}

/// Poll with an optional timeout in nanoseconds (null waits forever).
/// Interrupted calls count as a timeout. Returns the number of ready fds.
pub fn pollFds(fds: []pollfd, timeout_ns: ?u64) usize {
    const ms: c_int = if (timeout_ns) |ns|
        @intCast(@min(std.math.maxInt(c_int), (ns + std.time.ns_per_ms - 1) / std.time.ns_per_ms))
    else
        -1;
    const rc = std.c.poll(fds.ptr, @intCast(fds.len), ms);
    return if (rc < 0) 0 else @intCast(rc);
}

pub fn readable(p: pollfd) bool {
    return p.revents & (POLL.IN | POLL.HUP | POLL.ERR) != 0;
}

pub fn setNonBlocking(fd: fd_t) void {
    const flags = std.c.fcntl(fd, F_GETFL);
    if (flags >= 0) _ = std.c.fcntl(fd, F_SETFL, flags | O_NONBLOCK);
}

pub fn makePipe(nonblock_read: bool) ![2]fd_t {
    var fds: [2]fd_t = undefined;
    if (pipe2(&fds, O_CLOEXEC) != 0) return error.PipeFailed;
    if (nonblock_read) setNonBlocking(fds[0]);
    return fds;
}

/// Read what is available without blocking. Returns false at end of file or
/// on a hard error, true when more may come later.
pub fn drainInto(fd: fd_t, allocator: std.mem.Allocator, out: *std.ArrayList(u8), limit: usize) bool {
    var buf: [16 * 1024]u8 = undefined;
    while (true) {
        const n = std.c.read(fd, &buf, buf.len);
        if (n > 0) {
            const take = @min(@as(usize, @intCast(n)), limit -| out.items.len);
            out.appendSlice(allocator, buf[0..take]) catch return false;
            if (out.items.len >= limit) return false;
            continue;
        }
        if (n == 0) return false;
        const err = std.c._errno().*;
        return err == @backingInt(std.c.E.AGAIN) or err == @backingInt(std.c.E.INTR);
    }
}

/// Write all bytes to a (blocking) fd, giving up on error.
pub fn writeAll(fd: fd_t, bytes: []const u8) void {
    var off: usize = 0;
    while (off < bytes.len) {
        const n = std.c.write(fd, bytes[off..].ptr, bytes.len - off);
        if (n <= 0) {
            if (n < 0 and std.c._errno().* == @backingInt(std.c.E.INTR)) continue;
            return;
        }
        off += @intCast(n);
    }
}

/// Cross-thread wake signal backed by an eventfd.
pub const Waker = struct {
    fd: fd_t,

    pub fn init() !Waker {
        const fd = std.c.eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
        if (fd < 0) return error.EventFdFailed;
        return .{ .fd = fd };
    }

    pub fn deinit(self: *Waker) void {
        closeFd(self.fd);
    }

    /// Safe from any thread.
    pub fn signal(self: *const Waker) void {
        const one: u64 = 1;
        _ = std.c.write(self.fd, std.mem.asBytes(&one), 8);
    }

    /// Clear pending signals. Returns true if any were pending.
    pub fn drain(self: *const Waker) bool {
        var v: u64 = 0;
        return std.c.read(self.fd, std.mem.asBytes(&v), 8) == 8;
    }
};

/// A dlopen'd shared library. Libraries are loaded on demand so zer0 binaries
/// start on systems that lack the X11 or Wayland stack they do not use.
pub const Lib = struct {
    handle: *anyopaque,

    pub fn open(names: []const [:0]const u8) ?Lib {
        for (names) |name| {
            if (std.c.dlopen(name, .{ .LAZY = true, .LOCAL = true })) |h| return .{ .handle = h };
        }
        return null;
    }

    pub fn sym(self: Lib, comptime T: type, name: [:0]const u8) ?T {
        const p = std.c.dlsym(self.handle, name) orelse return null;
        return @ptrCast(@alignCast(p));
    }

    /// Fill every function-pointer field of `table` from this library. Field
    /// names are the C symbol names. Optional fields may be missing.
    pub fn load(self: Lib, table: anytype) bool {
        const T = @typeInfo(@TypeOf(table)).pointer.child;
        inline for (@typeInfo(T).@"struct".fields) |f| {
            const name = f.name ++ "";
            switch (@typeInfo(f.type)) {
                .optional => |o| @field(table, f.name) = self.sym(o.child, name),
                else => @field(table, f.name) = self.sym(f.type, name) orelse return false,
            }
        }
        return true;
    }
};

/// Read an environment variable as a slice.
pub fn env(name: [:0]const u8) ?[]const u8 {
    const p = std.c.getenv(name) orelse return null;
    return std.mem.span(p);
}

test "waker signals and drains" {
    var w = try Waker.init();
    defer w.deinit();
    try std.testing.expect(!w.drain());
    w.signal();
    w.signal();
    var p = [_]pollfd{.{ .fd = w.fd, .events = POLL.IN, .revents = 0 }};
    try std.testing.expectEqual(@as(usize, 1), pollFds(&p, 0));
    try std.testing.expect(w.drain());
    try std.testing.expect(!w.drain());
}

test "pipe drain reads to end of file" {
    const fds = try makePipe(true);
    writeAll(fds[1], "abc");
    closeFd(fds[1]);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    try std.testing.expect(!drainInto(fds[0], std.testing.allocator, &out, 1 << 20));
    closeFd(fds[0]);
    try std.testing.expectEqualStrings("abc", out.items);
}
