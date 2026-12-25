//! Native zero-CPU Linux `inotify` file/directory watcher with smart save
//! debouncing (handles atomic editor renames like vim/VSCode/Helix cleanly)
//! and direct integration with `wio.registerWakeFd(watcher.fd())`.
const std = @import("std");
const builtin = @import("builtin");

pub const PollResult = struct {
    triggered: bool = false,
    /// Last matching filename observed in the coalesced batch (owned by watcher,
    /// valid until the next `poll()` call).
    last_name: []const u8 = "",
    /// Full path (`dir/name`) when available (valid until the next `poll()`).
    last_path: []const u8 = "",
};

const WatchEntry = struct {
    wd: i32,
    dir_path: []u8,
    /// When watching a single file inside a parent directory, filter to this basename.
    file_filter: ?[]u8 = null,
};

pub const FileWatcher = struct {
    allocator: std.mem.Allocator,
    inotify_fd: std.posix.fd_t = -1,
    watches: std.ArrayList(WatchEntry) = .empty,
    extensions: std.ArrayList([]u8) = .empty,
    debounce_ns: i64 = 25 * std.time.ns_per_ms,
    pending_since_ns: ?i64 = null,
    last_name_buf: [256]u8 = undefined,
    last_name_len: usize = 0,
    last_path_buf: [512]u8 = undefined,
    last_path_len: usize = 0,

    pub fn init(allocator: std.mem.Allocator, debounce_ms: u32) !FileWatcher {
        if (builtin.os.tag != .linux) {
            return .{
                .allocator = allocator,
                .inotify_fd = -1,
                .debounce_ns = @as(i64, debounce_ms) * std.time.ns_per_ms,
            };
        }
        const linux = std.os.linux;
        const rc = linux.inotify_init1(linux.IN.NONBLOCK | linux.IN.CLOEXEC);
        const err = linux.errno(rc);
        if (err != .SUCCESS) return error.InotifyInitFailed;
        return .{
            .allocator = allocator,
            .inotify_fd = @intCast(rc),
            .debounce_ns = @as(i64, debounce_ms) * std.time.ns_per_ms,
        };
    }

    pub fn deinit(self: *FileWatcher) void {
        if (builtin.os.tag == .linux and self.inotify_fd >= 0) {
            _ = std.c.close(self.inotify_fd);
        }
        for (self.watches.items) |w| {
            self.allocator.free(w.dir_path);
            if (w.file_filter) |f| self.allocator.free(f);
        }
        self.watches.deinit(self.allocator);
        for (self.extensions.items) |ext| self.allocator.free(ext);
        self.extensions.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn fd(self: *const FileWatcher) ?std.posix.fd_t {
        if (self.inotify_fd < 0) return null;
        return self.inotify_fd;
    }

    /// Restrict events to filenames ending with one of these extensions (e.g. `".zig"`).
    /// If no extensions are added, all filenames match.
    pub fn addExtension(self: *FileWatcher, ext: []const u8) !void {
        try self.extensions.append(self.allocator, try self.allocator.dupe(u8, ext));
    }

    /// Watch a single file by watching its parent directory and filtering by basename
    /// (robust against atomic save-and-rename where the inode changes on every save!).
    pub fn watchFile(self: *FileWatcher, file_path: []const u8) !void {
        const dir_slice = std.fs.path.dirname(file_path) orelse ".";
        const base_slice = std.fs.path.basename(file_path);
        try self.addDirWatch(dir_slice, base_slice);
    }

    /// Watch a single directory (non-recursive).
    pub fn watchDir(self: *FileWatcher, dir_path: []const u8) !void {
        try self.addDirWatch(dir_path, null);
    }

    /// Recursively watch `root_dir` and all subdirectories (skipping `.git`,
    /// `.zig-cache`, `zig-out`, `.ref`).
    pub fn watchDirRecursive(self: *FileWatcher, io: std.Io, root_dir: []const u8) !void {
        try self.addDirWatch(root_dir, null);
        var stack: std.ArrayList([]u8) = .empty;
        defer {
            for (stack.items) |p| self.allocator.free(p);
            stack.deinit(self.allocator);
        }
        try stack.append(self.allocator, try self.allocator.dupe(u8, root_dir));

        while (stack.pop()) |cur| {
            defer self.allocator.free(cur);
            var dir = std.Io.Dir.cwd().openDir(io, cur, .{ .iterate = true }) catch continue;
            defer dir.close(io);
            var it = dir.iterate();
            while (it.next(io) catch null) |entry| {
                if (entry.kind != .directory) continue;
                if (shouldSkipDir(entry.name)) continue;
                const child = try std.fs.path.join(self.allocator, &.{ cur, entry.name });
                errdefer self.allocator.free(child);
                self.addDirWatch(child, null) catch {
                    self.allocator.free(child);
                    continue;
                };
                try stack.append(self.allocator, child);
            }
        }
    }

    fn shouldSkipDir(name: []const u8) bool {
        return std.mem.eql(u8, name, ".git") or
            std.mem.eql(u8, name, ".zig-cache") or
            std.mem.eql(u8, name, "zig-out") or
            std.mem.eql(u8, name, ".ref") or
            std.mem.eql(u8, name, "zig-pkg");
    }

    fn addDirWatch(self: *FileWatcher, dir_path: []const u8, file_filter: ?[]const u8) !void {
        if (builtin.os.tag != .linux or self.inotify_fd < 0) return;
        const linux = std.os.linux;
        const path_z = try self.allocator.dupeSentinel(u8, dir_path, 0);
        defer self.allocator.free(path_z);

        const mask: u32 = linux.IN.CLOSE_WRITE | linux.IN.MOVED_TO | linux.IN.CREATE;
        const rc = linux.inotify_add_watch(self.inotify_fd, path_z.ptr, mask);
        if (linux.errno(rc) != .SUCCESS) return error.InotifyWatchFailed;
        const wd: i32 = @intCast(rc);

        // Deduplicate if the same (wd, filter) pair is already registered.
        for (self.watches.items) |w| {
            if (w.wd == wd) {
                if (w.file_filter == null and file_filter == null) return;
                if (w.file_filter != null and file_filter != null and std.mem.eql(u8, w.file_filter.?, file_filter.?)) return;
            }
        }

        const dir_dup = try self.allocator.dupe(u8, dir_path);
        errdefer self.allocator.free(dir_dup);
        const filter_dup = if (file_filter) |f| try self.allocator.dupe(u8, f) else null;
        errdefer if (filter_dup) |f| self.allocator.free(f);

        try self.watches.append(self.allocator, .{
            .wd = wd,
            .dir_path = dir_dup,
            .file_filter = filter_dup,
        });
    }

    /// Returns `true` when an event is still inside its debounce window and
    /// requires a short bounded `wio.wait()` timeout instead of infinite sleep.
    pub fn hasPendingDebounce(self: *const FileWatcher) bool {
        return self.pending_since_ns != null;
    }

    /// Non-blocking poll draining queued `inotify` events and applying debounce.
    pub fn poll(self: *FileWatcher, now_ns: i64) PollResult {
        if (builtin.os.tag == .linux and self.inotify_fd >= 0) {
            const linux = std.os.linux;
            var raw_buf: [4096]u8 align(@alignOf(linux.inotify_event)) = undefined;
            while (true) {
                const n_rc = std.c.read(self.inotify_fd, &raw_buf, raw_buf.len);
                if (n_rc <= 0) break;
                const total: usize = @intCast(n_rc);
                var off: usize = 0;
                while (off + @sizeOf(linux.inotify_event) <= total) {
                    const ev: *const linux.inotify_event = @ptrCast(@alignCast(&raw_buf[off]));
                    const step = @sizeOf(linux.inotify_event) + ev.len;
                    if (off + step > total) break;
                    off += step;

                    const name = ev.getName() orelse continue;
                    // Ignore editor temp/swap files.
                    if (name.len == 0 or name[0] == '.' or name[name.len - 1] == '~') continue;

                    if (self.matchEvent(ev.wd, name)) |dir_path| {
                        self.pending_since_ns = now_ns;
                        const nlen = @min(name.len, self.last_name_buf.len);
                        @memcpy(self.last_name_buf[0..nlen], name[0..nlen]);
                        self.last_name_len = nlen;

                        const joined = std.fmt.bufPrint(&self.last_path_buf, "{s}/{s}", .{ dir_path, name }) catch "";
                        self.last_path_len = joined.len;
                    }
                }
            }
        }

        if (self.pending_since_ns) |since| {
            if (now_ns - since >= self.debounce_ns) {
                self.pending_since_ns = null;
                return .{
                    .triggered = true,
                    .last_name = self.last_name_buf[0..self.last_name_len],
                    .last_path = self.last_path_buf[0..self.last_path_len],
                };
            }
        }
        return .{};
    }

    fn matchEvent(self: *const FileWatcher, wd: i32, name: []const u8) ?[]const u8 {
        var matched_dir: ?[]const u8 = null;
        for (self.watches.items) |w| {
            if (w.wd != wd) continue;
            if (w.file_filter) |f| {
                if (std.mem.eql(u8, f, name)) return w.dir_path;
            } else {
                matched_dir = w.dir_path;
            }
        }
        const dir = matched_dir orelse return null;
        if (self.extensions.items.len == 0) return dir;
        for (self.extensions.items) |ext| {
            if (std.mem.endsWith(u8, name, ext)) return dir;
        }
        return null;
    }
};
