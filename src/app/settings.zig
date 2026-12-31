//! Settings (PLAN D.5): a struct of preferences loaded at start from
//! `$XDG_CONFIG_HOME/<app>/settings.json` (or `~/.config/<app>/...`),
//! kept in a reactive cell the view can read, and saved a moment after the
//! last change, written to a temporary file and renamed over the old one so
//! a crash never leaves half a file.
//!
//! ```zig
//! const Prefs = struct { theme: []const u8 = "dark", font_size: f32 = 14, wrap: bool = true };
//! prefs: zer0.Settings(Prefs),
//! // initWith: self.prefs = try .load(allocator, io, graph, "my-app", .{}, .{});
//! // onStart:  self.prefs.autosave(handle);
//! // view:     const p = try self.prefs.read(v);
//! // action:   var p = self.prefs.get(); p.wrap = !p.wrap; try self.prefs.set(p);
//! // deinit:   self.prefs.deinit(); // writes what is not saved yet
//! ```
//!
//! The file is JSON. Keys it lacks take their value from `defaults`, keys
//! `T` does not know are ignored, and a file that cannot be read is
//! reported and left alone until the next change overwrites it.
const std = @import("std");
const reactive = @import("../reactive/root.zig");
const task_mod = @import("../reactive/task.zig");

const log = std.log.scoped(.zer0);

/// Where the file is, and what to do about old ones.
pub const Options = struct {
    /// Use this directory instead of the XDG one, for tests and portable apps.
    dir: ?[]const u8 = null,
    file_name: []const u8 = "settings.json",
    /// How long after the last change to save.
    save_after_ms: u32 = 500,
};

/// Shared between the settings and their pending saves, which may outlive
/// each other. Only the UI thread changes `refs`.
const WriteState = struct {
    refs: u32,
    mutex: std.Io.Mutex = .init,
    /// The newest revision written, so an older save never lands last.
    written: u64 = 0,
    failures: u64 = 0,
};

/// A struct of preferences kept in a file under the XDG config directory.
/// Fields a file lacks take their default.
pub fn Settings(comptime T: type) type {
    return struct {
        const Self = @This();
        /// The value with the generation of the parse that owns its text.
        pub const Snapshot = struct { value: T, gen: u64 };
        const Owned = struct { parsed: std.json.Parsed(T), gen: u64 };

        allocator: std.mem.Allocator,
        io: std.Io,
        graph: *reactive.Graph,
        cell: reactive.Cell(Snapshot),
        path: []u8,
        tmp_path: []u8,
        dir: []u8,
        owned: std.ArrayList(Owned) = .empty,
        next_gen: u64 = 1,
        /// Counts changes; the file holds `state.written`.
        revision: u64 = 0,
        save_after_ms: u32,
        state: *WriteState,
        tasks: ?*task_mod.Registry = null,
        pending: task_mod.TaskId = .none,
        /// The file existed but could not be read.
        load_failed: bool = false,

        /// Read the settings of `app_name`, or `defaults` where there are none.
        pub fn load(allocator: std.mem.Allocator, io: std.Io, graph: *reactive.Graph, app_name: []const u8, defaults: T, opts: Options) !Self {
            const dir = if (opts.dir) |d| try allocator.dupe(u8, d) else try configDir(allocator, app_name);
            errdefer allocator.free(dir);
            const path = try std.fs.path.join(allocator, &.{ dir, opts.file_name });
            errdefer allocator.free(path);
            const tmp_path = try std.mem.concat(allocator, u8, &.{ path, ".tmp" });
            errdefer allocator.free(tmp_path);
            const state = try allocator.create(WriteState);
            state.* = .{ .refs = 1 };
            errdefer allocator.destroy(state);

            var self: Self = .{
                .allocator = allocator,
                .io = io,
                .graph = graph,
                .cell = undefined,
                .path = path,
                .tmp_path = tmp_path,
                .dir = dir,
                .save_after_ms = opts.save_after_ms,
                .state = state,
            };
            errdefer self.freeOwned(0);
            const first = self.readFile(defaults) catch |err| blk: {
                if (err != error.FileNotFound) {
                    self.load_failed = true;
                    log.warn("settings: cannot read {s} ({s}); using defaults", .{ path, @errorName(err) });
                }
                break :blk try self.adopt(defaults);
            };
            self.cell = try .createWithPolicy(graph, first, reactive.equality.alwaysChangedPolicy());
            return self;
        }

        /// Writes what is not saved yet, then frees everything.
        pub fn deinit(self: *Self) void {
            if (self.tasks) |t| t.cancel(self.pending);
            self.flush() catch |err| log.warn("settings: cannot save {s} ({s})", .{ self.path, @errorName(err) });
            releaseState(self.allocator, self.state);
            self.graph.disposeNode(self.cell.nodeId());
            self.freeOwned(0);
            self.owned.deinit(self.allocator);
            self.allocator.free(self.path);
            self.allocator.free(self.tmp_path);
            self.allocator.free(self.dir);
            self.* = undefined;
        }

        /// Save in the background a moment after each change, through the
        /// window's task queue (`handle` is a `zer0.Ui`). Without it,
        /// changes are saved by `flush` and `deinit`.
        pub fn autosave(self: *Self, handle: anytype) void {
            handle.core.bindTasks();
            self.tasks = &handle.core.tasks;
        }

        /// The settings as they are now.
        pub fn get(self: *Self) T {
            return (self.cell.get() catch unreachable).value;
        }

        /// The current settings, read so the view rebuilds when they change.
        pub fn read(self: *Self, v: anytype) !T {
            return (try v.read(self.cell)).value;
        }

        /// Replace the settings. Text in `value` is copied.
        pub fn set(self: *Self, value: T) !void {
            const snap = try self.adopt(value);
            try self.cell.set(snap);
            self.revision += 1;
            self.prune();
            if (self.tasks == null) return;
            // Inside an action the save waits for its commit, so a failing
            // action saves nothing; several changes in one action save once.
            if (self.graph.ambient) |tx| if (self.graph.phase == .transaction) {
                return tx.queueCommand(@intFromPtr(self.state), self, startSave);
            };
            startSave(self, 0);
        }

        fn startSave(self: *Self, _: reactive.ids.RequestId) void {
            const t = self.tasks orelse return;
            self.scheduleSave(t) catch |err| {
                log.warn("settings: cannot schedule a save ({s}); saving now", .{@errorName(err)});
                self.flush() catch |e| log.warn("settings: cannot save {s} ({s})", .{ self.path, @errorName(e) });
            };
        }

        /// A change is not on disk yet.
        pub fn isDirty(self: *Self) bool {
            self.state.mutex.lockUncancelable(self.io);
            defer self.state.mutex.unlock(self.io);
            return self.state.written < self.revision;
        }

        /// Write now if a change is not on disk yet, whether or not a
        /// background save is waiting.
        pub fn flush(self: *Self) !void {
            if (!self.isDirty()) return;
            const bytes = try std.json.Stringify.valueAlloc(self.allocator, self.get(), .{ .whitespace = .indent_2 });
            defer self.allocator.free(bytes);
            try writeAtomic(self.io, self.state, self.dir, self.path, self.tmp_path, bytes, self.revision);
        }

        /// Deep-copy `value` through JSON, so the copy owns its text.
        fn adopt(self: *Self, value: T) !Snapshot {
            const bytes = try std.json.Stringify.valueAlloc(self.allocator, value, .{});
            defer self.allocator.free(bytes);
            return self.adoptJson(bytes);
        }

        fn adoptJson(self: *Self, bytes: []const u8) !Snapshot {
            try self.owned.ensureUnusedCapacity(self.allocator, 1);
            const parsed = try std.json.parseFromSlice(T, self.allocator, bytes, .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
            const gen = self.next_gen;
            self.next_gen += 1;
            self.owned.appendAssumeCapacity(.{ .parsed = parsed, .gen = gen });
            return .{ .value = parsed.value, .gen = gen };
        }

        /// Read the file, filling in what it lacks from `defaults`.
        fn readFile(self: *Self, defaults: T) !Snapshot {
            const bytes = try std.Io.Dir.cwd().readFileAlloc(self.io, self.path, self.allocator, .limited(1 << 22));
            defer self.allocator.free(bytes);
            var arena: std.heap.ArenaAllocator = .init(self.allocator);
            defer arena.deinit();
            const a = arena.allocator();
            const file = try std.json.parseFromSliceLeaky(std.json.Value, a, bytes, .{});
            if (file != .object) return error.NotAnObject;
            const base_text = try std.json.Stringify.valueAlloc(a, defaults, .{});
            var merged = try std.json.parseFromSliceLeaky(std.json.Value, a, base_text, .{});
            var it = file.object.iterator();
            while (it.next()) |e| try merged.object.put(a, e.key_ptr.*, e.value_ptr.*);
            const text = try std.json.Stringify.valueAlloc(a, merged, .{});
            return self.adoptJson(text);
        }

        /// Free the copies no cell can hold: all but the committed value (a
        /// failing action may fall back to it) and the newest.
        fn prune(self: *Self) void {
            const committed: u64 = blk: {
                const rec = self.graph.resolveNodeConst(self.cell.nodeId()) orelse break :blk 0;
                break :blk (rec.value.asConstPtr(Snapshot) orelse break :blk 0).gen;
            };
            const newest = self.next_gen - 1;
            var i: usize = 0;
            while (i < self.owned.items.len) {
                const o = self.owned.items[i];
                if (o.gen == committed or o.gen == newest) {
                    i += 1;
                } else {
                    o.parsed.deinit();
                    _ = self.owned.swapRemove(i);
                }
            }
        }

        fn freeOwned(self: *Self, keep: usize) void {
            while (self.owned.items.len > keep) self.owned.pop().?.parsed.deinit();
        }

        const Job = struct {
            allocator: std.mem.Allocator,
            state: *WriteState,
            bytes: []u8,
            dir: []u8,
            path: []u8,
            tmp: []u8,
            revision: u64,
            delay_ms: u32,
            io: std.Io,

            fn free(j: *Job) void {
                j.allocator.free(j.bytes);
                j.allocator.free(j.dir);
                j.allocator.free(j.path);
                j.allocator.free(j.tmp);
                releaseState(j.allocator, j.state);
            }
        };

        /// Runs on a worker: wait out the pause, then write unless a newer
        /// change took over.
        fn saveLater(task: task_mod.Task, job: *Job) bool {
            job.io.sleep(.fromMilliseconds(job.delay_ms), .awake) catch return false;
            task.checkpoint() catch return false;
            writeAtomic(job.io, job.state, job.dir, job.path, job.tmp, job.bytes, job.revision) catch |err| {
                log.warn("settings: cannot save {s} ({s})", .{ job.path, @errorName(err) });
                return false;
            };
            return true;
        }

        const Hooks = struct {
            pub fn deliver(p: **Job, _: bool, _: *const task_mod.Sink) anyerror!void {
                p.*.free();
                p.*.allocator.destroy(p.*);
            }
            pub fn discard(p: **Job, _: bool) void {
                p.*.free();
                p.*.allocator.destroy(p.*);
            }
        };

        fn scheduleSave(self: *Self, tasks: *task_mod.Registry) !void {
            const a = self.allocator;
            const job = try a.create(Job);
            errdefer a.destroy(job);
            const bytes = try std.json.Stringify.valueAlloc(a, self.get(), .{ .whitespace = .indent_2 });
            errdefer a.free(bytes);
            const dir = try a.dupe(u8, self.dir);
            errdefer a.free(dir);
            const path = try a.dupe(u8, self.path);
            errdefer a.free(path);
            const tmp = try a.dupe(u8, self.tmp_path);
            errdefer a.free(tmp);
            job.* = .{ .allocator = a, .state = self.state, .bytes = bytes, .dir = dir, .path = path, .tmp = tmp, .revision = self.revision, .delay_ms = self.save_after_ms, .io = self.io };
            self.state.refs += 1;
            errdefer self.state.refs -= 1;
            // Latest wins: a newer change cancels the save still waiting.
            self.pending = try tasks.spawn(saveLater, .{job}, job, Hooks, .{ .key = @intFromPtr(self.state) | 1 });
        }
    };
}

fn releaseState(a: std.mem.Allocator, s: *WriteState) void {
    s.refs -= 1;
    if (s.refs == 0) a.destroy(s);
}

/// Write `bytes` to `tmp`, then rename it over `path`, unless a newer
/// revision is already there.
fn writeAtomic(io: std.Io, state: *WriteState, dir: []const u8, path: []const u8, tmp: []const u8, bytes: []const u8, revision: u64) !void {
    state.mutex.lockUncancelable(io);
    defer state.mutex.unlock(io);
    if (revision < state.written) return;
    const cwd = std.Io.Dir.cwd();
    errdefer state.failures += 1;
    try cwd.createDirPath(io, dir);
    try cwd.writeFile(io, .{ .sub_path = tmp, .data = bytes });
    try cwd.rename(tmp, cwd, path, io);
    state.written = revision;
}

/// `$XDG_CONFIG_HOME/<app>`, else `$HOME/.config/<app>`.
pub fn configDir(allocator: std.mem.Allocator, app_name: []const u8) ![]u8 {
    if (std.c.getenv("XDG_CONFIG_HOME")) |x| {
        const base = std.mem.span(x);
        if (base.len > 0 and base[0] == '/') return std.fs.path.join(allocator, &.{ base, app_name });
    }
    const home = std.mem.span(std.c.getenv("HOME") orelse return error.NoHomeDirectory);
    return std.fs.path.join(allocator, &.{ home, ".config", app_name });
}

test "settings load defaults, merge a partial file, save atomically and reload" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    // Its own directory: several test runs may be going at once.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/settings", .{tmp.sub_path});
    defer a.free(dir);
    const file = try std.fmt.allocPrint(a, "{s}/settings.json", .{dir});
    defer a.free(file);
    var g = reactive.Graph.init(a);
    defer g.deinit();
    const Prefs = struct { theme: []const u8 = "dark", size: f32 = 14, wrap: bool = true };

    {
        var s = try Settings(Prefs).load(a, io, &g, "unused", .{}, .{ .dir = dir });
        defer s.deinit();
        try std.testing.expectEqualStrings("dark", s.get().theme);
        var buf = "light".*;
        var p = s.get();
        p.theme = &buf;
        try s.set(p);
        buf[0] = 'X';
        try std.testing.expectEqualStrings("light", s.get().theme);
        p = s.get();
        p.size = 18;
        try s.set(p);
        try std.testing.expect(s.isDirty());
        try s.flush();
        try std.testing.expect(!s.isDirty());
    }
    // A file written by hand with a key missing and one unknown.
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = file, .data = "{\"theme\":\"solar\",\"extra\":1}" });
    {
        var s = try Settings(Prefs).load(a, io, &g, "unused", .{ .size = 11 }, .{ .dir = dir });
        defer s.deinit();
        try std.testing.expectEqualStrings("solar", s.get().theme);
        try std.testing.expectEqual(@as(f32, 11), s.get().size);
        try std.testing.expect(!s.load_failed);
    }
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = file, .data = "{not json" });
    {
        var s = try Settings(Prefs).load(a, io, &g, "unused", .{}, .{ .dir = dir });
        defer s.deinit();
        try std.testing.expect(s.load_failed);
        try std.testing.expectEqualStrings("dark", s.get().theme);
    }
}
