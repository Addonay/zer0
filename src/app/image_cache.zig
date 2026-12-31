//! The window's image cache: decodes `View.image` sources off the UI thread,
//! shares one decode and one texture between every node that shows the same
//! source, drops decodes nobody waits for any more, and keeps the uploaded
//! textures within a byte budget, least recently used first.
//!
//! Lifecycle of an entry: `request` adds it as `loading` and starts a decode
//! on `io`; the worker parks its result on `done` and wakes the event loop;
//! `harvest`, on the UI thread, uploads the pixels and marks it `ready` (or
//! `failed`); `sweep`, after each commit, drops entries no node shows: a
//! decode still running is cancelled and its result thrown away, a ready
//! texture stays until the soft budget needs its room.
//!
//! An SVG is parsed once and drawn at its own size first. `textureFor` then
//! has it drawn, again on a worker, at the size a node shows it, so it is
//! sharp at every size and scale; until that is done the nearest size shows.
const std = @import("std");
const wuffz = @import("wuffz");
/// Decoding needs a thread, which a web page does not have, so the decoders
/// are left out there.
const can_decode = !@import("builtin").cpu.arch.isWasm();
const exif = @import("exif.zig");
const svg_image = @import("svg_image.zig");
const ui = @import("../ui/root.zig");

pub const Source = ui.image_source.Source;
pub const keyOf = ui.image_source.keyOf;

/// Texture ids the cache hands to the renderer. Below the HMR overlay's
/// `0x7000_0000` range and the text atlas.
pub const first_texture_id: u32 = 0x6000_0000;
pub const last_texture_id: u32 = 0x6FFF_FFFF;

pub const Limits = struct {
    /// Largest image accepted, in pixels (width times height). Larger ones
    /// fail with `error.ImageTooLarge` before any pixel memory is taken.
    max_pixels: u64 = 64 * 1024 * 1024,
    /// Longest side accepted, in pixels.
    max_dimension: u32 = 16384,
    /// Largest file read for a `.path` source.
    max_file_bytes: usize = 256 * 1024 * 1024,
    /// Textures nobody shows are released, oldest first, until the cache
    /// holds no more than this many bytes of decoded pixels.
    soft_bytes: usize = 256 * 1024 * 1024,
    /// Never more than this. An image that does not fit, even after every
    /// unused texture is released, fails with `error.ImageBudgetExceeded`.
    hard_bytes: usize = 1024 * 1024 * 1024,
};

pub const State = enum { loading, ready, failed };

pub const Entry = struct {
    state: State = .loading,
    width: u32 = 0,
    height: u32 = 0,
    /// The renderer's id for the uploaded texture; 0 until ready.
    texture_id: u32 = 0,
    /// Decoded pixel bytes held on the GPU.
    bytes: usize = 0,
    err: ?anyerror = null,
    /// `sweep` count when a node last showed it, for least-recently-used order.
    last_used: u64 = 0,
    /// A node showed it at the last sweep.
    referenced: bool = true,
    look: Look = .{},
    job: ?*Job = null,
    /// Set for an SVG, which can be drawn at any size.
    doc: ?*svg_image.Doc = null,
    /// The sizes an SVG has been drawn at besides its own.
    sizes: std.ArrayList(Drawn) = .empty,
    /// The size a worker could not draw, so that it is not asked for again.
    refused: [2]u32 = .{ 0, 0 },
};

/// An SVG drawn at one size in pixels.
pub const Drawn = struct {
    width: u32,
    height: u32,
    texture_id: u32,
    /// The frame that last showed it.
    frame: u64,

    fn bytes(self: Drawn) usize {
        return @as(usize, self.width) * self.height * 4;
    }
};

/// How a picture is wanted, besides which one.
pub const Look = struct {
    /// Only its shape, in white, for the tint to colour.
    mask: bool = false,
};

/// How the cache gets pixels onto the GPU. The runtime implements it.
pub const Uploader = struct {
    ctx: *anyopaque,
    upload: *const fn (ctx: *anyopaque, texture_id: u32, width: u32, height: u32, rgba_premultiplied: []const u8) anyerror!void,
    release: *const fn (ctx: *anyopaque, texture_id: u32) void,
};

/// Interrupts the event loop's wait once a decode finishes.
pub const Waker = struct {
    ctx: ?*anyopaque = null,
    wake: ?*const fn (ctx: *anyopaque) void = null,

    fn call(self: Waker) void {
        if (self.wake) |f| f(self.ctx.?);
    }
};

pub const Stats = struct {
    decodes_started: u64 = 0,
    decodes_finished: u64 = 0,
    /// Requests answered by an entry that already existed.
    shared: u64 = 0,
    cancelled: u64 = 0,
    failed: u64 = 0,
    evicted: u64 = 0,
};

const Input = union(enum) {
    path: []u8,
    bytes: []u8,
    static_bytes: []const u8,
    /// Draw a parsed SVG at another size.
    redraw: struct { doc: *svg_image.Doc, width: u32, height: u32 },
};

const Picture = struct {
    width: u32,
    height: u32,
    /// Premultiplied RGBA, `width * height * 4` bytes.
    pixels: []u8,
};

pub const Job = struct {
    cache: *ImageCache,
    key: u64,
    input: Input,
    limits: Limits,
    look: Look = .{},
    cancelled: std.atomic.Value(bool) = .init(false),
    image: ?Picture = null,
    /// The SVG just parsed, for the entry to keep.
    doc: ?*svg_image.Doc = null,
    err: ?anyerror = null,

    fn destroy(self: *Job) void {
        const a = self.cache.allocator;
        if (self.image) |img| a.free(img.pixels);
        if (self.doc) |d| d.unref();
        switch (self.input) {
            .path => |p| a.free(p),
            .bytes => |b| a.free(b),
            .static_bytes => {},
            .redraw => |r| r.doc.unref(),
        }
        a.destroy(self);
    }

    /// Runs on a worker. Reads and decodes, checking the cancel flag between
    /// the slow steps, then parks itself on the cache's `done` list.
    fn run(self: *Job) void {
        defer self.cache.park(self);
        self.decode() catch |e| {
            self.err = e;
        };
    }

    fn decode(self: *Job) !void {
        if (!can_decode) return error.NoDecoder;
        if (self.cancelled.load(.acquire)) return error.Canceled;
        const a = self.cache.allocator;
        var owned_file: ?[]u8 = null;
        defer if (owned_file) |f| a.free(f);
        const bytes: []const u8 = switch (self.input) {
            .path => |p| blk: {
                owned_file = try std.Io.Dir.cwd().readFileAlloc(self.cache.io, p, a, .limited(self.limits.max_file_bytes));
                break :blk owned_file.?;
            },
            .bytes => |b| b,
            .static_bytes => |b| b,
            .redraw => |r| {
                self.image = .{ .width = r.width, .height = r.height, .pixels = try r.doc.draw(r.width, r.height) };
                self.applyLook();
                return;
            },
        };
        if (self.cancelled.load(.acquire)) return error.Canceled;
        if (svg_image.isSvg(bytes)) {
            const folder: ?[]const u8 = if (self.input == .path) std.fs.path.dirname(self.input.path) orelse "." else null;
            const doc = try svg_image.Doc.parse(a, self.cache.io, bytes, folder);
            self.doc = doc;
            if (self.cancelled.load(.acquire)) return error.Canceled;
            const w, const h = fitLimits(@floatFromInt(doc.width), @floatFromInt(doc.height), self.limits);
            self.image = .{ .width = w, .height = h, .pixels = try doc.draw(w, h) };
        } else try self.decodePixels(bytes);
        self.applyLook();
    }

    /// Keep only how opaque each pixel is.
    fn applyLook(self: *Job) void {
        if (!self.look.mask) return;
        const px = self.image.?.pixels;
        var i: usize = 0;
        while (i + 4 <= px.len) : (i += 4) @memset(px[i..][0..3], px[i + 3]);
    }

    fn decodePixels(self: *Job, bytes: []const u8) !void {
        const a = self.cache.allocator;
        const info = try wuffz.Image.info(a, bytes);
        try checkSize(info.width, info.height, self.limits);
        if (self.cancelled.load(.acquire)) return error.Canceled;
        const pixel_bytes = try pixelBytes(info.width, info.height);
        const decoded = try wuffz.Image.decodeWithOptions(a, bytes, .{
            .format = .rgba8_premultiplied,
            .max_dimension = self.limits.max_dimension,
            .max_pixel_bytes = pixel_bytes,
        });
        self.image = .{ .width = decoded.width, .height = decoded.height, .pixels = decoded.pixels };
        const how = exif.orientation(bytes);
        if (how == .normal) return;
        if (self.cancelled.load(.acquire)) return error.Canceled;
        const image = &self.image.?;
        const upright = try exif.turned(a, image.pixels, image.width, image.height, how);
        a.free(image.pixels);
        image.pixels = upright;
        if (how.swapsSides()) {
            std.mem.swap(u32, &image.width, &image.height);
        }
    }
};

/// The size in pixels to draw an SVG at: as asked, or with the same shape as
/// large as the limits allow.
fn fitLimits(width: f32, height: f32, limits: Limits) [2]u32 {
    const longest: f32 = @floatFromInt(@min(limits.max_dimension, 8192));
    const most: f32 = @floatFromInt(@min(limits.max_pixels, 16 * 1024 * 1024));
    const w = @max(width, 1);
    const h = @max(height, 1);
    const k = @min(@min(1, longest / @max(w, h)), @sqrt(most / w / h));
    return .{ std.math.lossyCast(u32, @max(1, @round(w * k))), std.math.lossyCast(u32, @max(1, @round(h * k))) };
}

/// Width times height times four, or `error.ImageTooLarge` when that does
/// not fit in memory sizes.
pub fn pixelBytes(width: u32, height: u32) error{ImageTooLarge}!usize {
    const area = std.math.mul(usize, width, height) catch return error.ImageTooLarge;
    return std.math.mul(usize, area, 4) catch error.ImageTooLarge;
}

pub fn checkSize(width: u32, height: u32, limits: Limits) error{ ImageTooLarge, EmptyImage }!void {
    if (width == 0 or height == 0) return error.EmptyImage;
    if (width > limits.max_dimension or height > limits.max_dimension) return error.ImageTooLarge;
    const area = std.math.mul(u64, width, height) catch return error.ImageTooLarge;
    if (area > limits.max_pixels) return error.ImageTooLarge;
}

pub const ImageCache = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    limits: Limits = .{},
    uploader: Uploader,
    waker: Waker = .{},
    entries: std.AutoHashMapUnmanaged(u64, Entry) = .empty,
    tasks: std.Io.Group = .init,
    mutex: std.Io.Mutex = .init,
    /// Finished jobs waiting for `harvest`. Guarded by `mutex`. Its capacity
    /// always covers every job in flight, so parking never allocates.
    done: std.ArrayList(*Job) = .empty,
    in_flight: usize = 0,
    next_texture: u32 = first_texture_id,
    free_textures: std.ArrayList(u32) = .empty,
    /// Bytes of decoded pixels on the GPU.
    resident_bytes: usize = 0,
    /// Counts frames painted, to tell which sizes of an SVG still show.
    frame: u64 = 0,
    clock: u64 = 0,
    stats: Stats = .{},

    pub fn init(allocator: std.mem.Allocator, io: std.Io, uploader: Uploader) ImageCache {
        return .{ .allocator = allocator, .io = io, .uploader = uploader };
    }

    /// Cancels and waits for every decode, then releases every texture.
    /// Cancel every decode and wait until none runs. Nothing calls the waker
    /// after this unless something new is requested.
    pub fn stop(self: *ImageCache) void {
        var it = self.entries.valueIterator();
        while (it.next()) |e| if (e.job) |j| j.cancelled.store(true, .release);
        self.tasks.cancel(self.io);
    }

    pub fn deinit(self: *ImageCache) void {
        self.stop();
        for (self.done.items) |j| j.destroy();
        self.done.deinit(self.allocator);
        var it = self.entries.valueIterator();
        while (it.next()) |e| {
            if (e.texture_id != 0) self.uploader.release(self.uploader.ctx, e.texture_id);
            for (e.sizes.items) |d| self.uploader.release(self.uploader.ctx, d.texture_id);
            e.sizes.deinit(self.allocator);
            if (e.doc) |d| d.unref();
        }
        self.entries.deinit(self.allocator);
        self.free_textures.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn get(self: *const ImageCache, key: u64) ?*const Entry {
        return self.entries.getPtr(key);
    }

    /// Make sure `src` is cached or on its way. A second request for the same
    /// key shares the first. `.texture` sources need no cache entry.
    pub fn request(self: *ImageCache, key: u64, src: Source) !void {
        return self.requestAs(key, src, .{});
    }

    /// `request` with a look; a mask has a key of its own, `maskKey`.
    pub fn requestAs(self: *ImageCache, key: u64, src: Source, look: Look) !void {
        if (src == .texture) return;
        if (self.entries.getPtr(key)) |e| {
            e.referenced = true;
            self.stats.shared += 1;
            return;
        }
        try self.entries.ensureUnusedCapacity(self.allocator, 1);
        try self.reserveJob();
        const job = try self.allocator.create(Job);
        errdefer self.allocator.destroy(job);
        job.* = .{
            .cache = self,
            .key = key,
            .limits = self.limits,
            .look = look,
            .input = switch (src) {
                .path => |p| .{ .path = try self.allocator.dupe(u8, p) },
                .bytes => |b| .{ .bytes = try self.allocator.dupe(u8, b) },
                .static_bytes => |b| .{ .static_bytes = b },
                .texture => unreachable,
            },
        };
        self.entries.putAssumeCapacity(key, .{ .job = job, .last_used = self.clock });
        self.stats.decodes_started += 1;
        self.start(job);
    }

    /// Room on `done` for one more job, so that a worker never allocates there.
    fn reserveJob(self: *ImageCache) !void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        try self.done.ensureTotalCapacity(self.allocator, self.in_flight + 1);
    }

    fn start(self: *ImageCache, job: *Job) void {
        {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            self.in_flight += 1;
        }
        self.tasks.concurrent(self.io, Job.run, .{job}) catch {
            // No worker threads here: decode on this thread instead. The
            // result still goes through `harvest` like any other.
            job.run();
        };
    }

    /// The texture to draw a ready picture with, shown `width` by `height`
    /// pixels large. An SVG not drawn at that size yet is asked for, and the
    /// nearest size it has shows until then.
    pub fn textureFor(self: *ImageCache, key: u64, width: f32, height: f32) u32 {
        const e = self.entries.getPtr(key) orelse return 0;
        const doc = e.doc orelse return e.texture_id;
        if (!(width > 0 and height > 0)) return e.texture_id;
        const w, const h = fitLimits(width, height, self.limits);
        const own_w, const own_h = fitLimits(@floatFromInt(e.width), @floatFromInt(e.height), self.limits);
        if (w == own_w and h == own_h) return e.texture_id;
        // The smallest that is large enough, or else the largest.
        var best = e.texture_id;
        var best_w = own_w;
        for (e.sizes.items) |*d| {
            if (d.width == w and d.height == h) {
                d.frame = self.frame;
                return d.texture_id;
            }
            const better = if (best_w < w) d.width > best_w else d.width >= w and d.width < best_w;
            if (better) {
                best = d.texture_id;
                best_w = d.width;
            }
        }
        for (e.sizes.items) |*d| if (d.texture_id == best) {
            d.frame = self.frame;
        };
        // One at a time: while a window is being resized the sizes in between are skipped.
        if (e.job == null and (e.refused[0] != w or e.refused[1] != h)) self.redraw(e, key, doc, w, h) catch {};
        return best;
    }

    fn redraw(self: *ImageCache, e: *Entry, key: u64, doc: *svg_image.Doc, w: u32, h: u32) !void {
        try e.sizes.ensureUnusedCapacity(self.allocator, 1);
        try self.reserveJob();
        const job = try self.allocator.create(Job);
        job.* = .{
            .cache = self,
            .key = key,
            .limits = self.limits,
            .look = e.look,
            .input = .{ .redraw = .{ .doc = doc.ref(), .width = w, .height = h } },
        };
        e.job = job;
        self.start(job);
    }

    /// Before the nodes of a frame are painted.
    pub fn beginFrame(self: *ImageCache) void {
        self.frame += 1;
    }

    /// After them: releases sizes of an SVG that no node showed, once there
    /// are more than a few.
    pub fn endFrame(self: *ImageCache) void {
        const keep = 3;
        var it = self.entries.valueIterator();
        while (it.next()) |e| {
            var i: usize = 0;
            while (e.sizes.items.len > keep and i < e.sizes.items.len) {
                // The frame before may still be on the screen.
                if (e.sizes.items[i].frame + 1 >= self.frame) {
                    i += 1;
                } else self.releaseSize(e, i);
            }
        }
    }

    fn releaseSize(self: *ImageCache, e: *Entry, i: usize) void {
        const d = e.sizes.orderedRemove(i);
        self.uploader.release(self.uploader.ctx, d.texture_id);
        self.free_textures.append(self.allocator, d.texture_id) catch {};
        self.resident_bytes -= d.bytes();
        e.bytes -= d.bytes();
    }

    /// Called by a worker when its job is finished, cancelled or failed.
    fn park(self: *ImageCache, job: *Job) void {
        {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            self.done.appendAssumeCapacity(job);
        }
        self.waker.call();
    }

    /// Finished decodes are waiting for `harvest`.
    pub fn pending(self: *ImageCache) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.done.items.len > 0;
    }

    /// Cancel decodes that read `.static_bytes` and wait until none runs, so
    /// the memory they borrow (a hot-reloaded guest's embedded files) can go.
    pub fn forgetStatic(self: *ImageCache) void {
        var keys: std.ArrayList(u64) = .empty;
        defer keys.deinit(self.allocator);
        var it = self.entries.iterator();
        while (it.next()) |kv| {
            const j = kv.value_ptr.job orelse continue;
            if (j.input != .static_bytes) continue;
            // Without room to list it, cancel it in place; waiting below
            // still keeps its bytes from being read after we return.
            keys.append(self.allocator, kv.key_ptr.*) catch j.cancelled.store(true, .release);
        }
        for (keys.items) |k| self.drop(k);
        self.waitIdle();
    }

    /// Wait for every decode started so far (tests and shutdown).
    pub fn waitIdle(self: *ImageCache) void {
        self.tasks.await(self.io) catch {};
    }

    /// Upload finished decodes. Calls `changed(ctx, key)` for each entry that
    /// became ready or failed, so the runtime can repaint and re-measure the
    /// nodes that show it. Returns how many entries changed.
    pub fn harvest(self: *ImageCache, ctx: anytype, comptime changed: fn (@TypeOf(ctx), u64) void) usize {
        // Workers only take the lock to park, so holding it while uploading
        // delays nothing but a finished worker's exit.
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        var n: usize = 0;
        for (self.done.items) |job| {
            defer job.destroy();
            self.in_flight -= 1;
            const e = self.entries.getPtr(job.key) orelse continue;
            // The entry was swept and requested again: this is a stale decode.
            if (e.job != job) continue;
            e.job = null;
            if (job.input == .redraw) {
                self.finishRedraw(e, job);
            } else {
                self.stats.decodes_finished += 1;
                self.finish(e, job);
            }
            changed(ctx, job.key);
            n += 1;
        }
        self.done.clearRetainingCapacity();
        return n;
    }

    fn finish(self: *ImageCache, e: *Entry, job: *Job) void {
        if (job.err) |err| return self.fail(e, err);
        const img = job.image orelse return self.fail(e, error.DecodeFailed);
        const bytes = pixelBytes(img.width, img.height) catch |err| return self.fail(e, err);
        if (!self.makeRoom(bytes)) return self.fail(e, error.ImageBudgetExceeded);
        const id = self.takeTextureId() orelse return self.fail(e, error.ImageBudgetExceeded);
        self.uploader.upload(self.uploader.ctx, id, img.width, img.height, img.pixels[0..bytes]) catch |err| {
            self.free_textures.append(self.allocator, id) catch {};
            return self.fail(e, err);
        };
        e.* = .{
            .state = .ready,
            .width = img.width,
            .height = img.height,
            .texture_id = id,
            .bytes = bytes,
            .last_used = e.last_used,
            .referenced = e.referenced,
            .look = job.look,
        };
        if (job.doc) |doc| {
            e.width = doc.width;
            e.height = doc.height;
            e.doc = doc;
            job.doc = null;
        }
        self.resident_bytes += bytes;
    }

    /// Without room or memory the sizes it has keep showing.
    fn finishRedraw(self: *ImageCache, e: *Entry, job: *Job) void {
        const r = job.input.redraw;
        self.addSize(e, job) catch {
            e.refused = .{ r.width, r.height };
        };
    }

    fn addSize(self: *ImageCache, e: *Entry, job: *Job) !void {
        const img = job.image orelse return job.err orelse error.DecodeFailed;
        const drawn: Drawn = .{ .width = img.width, .height = img.height, .texture_id = 0, .frame = self.frame };
        // Making room must not evict the entry itself.
        const referenced = e.referenced;
        e.referenced = true;
        defer e.referenced = referenced;
        if (!self.makeRoom(drawn.bytes())) return error.ImageBudgetExceeded;
        const id = self.takeTextureId() orelse return error.ImageBudgetExceeded;
        self.uploader.upload(self.uploader.ctx, id, img.width, img.height, img.pixels) catch |err| {
            self.free_textures.append(self.allocator, id) catch {};
            return err;
        };
        // `redraw` made the room.
        e.sizes.appendAssumeCapacity(drawn);
        e.sizes.items[e.sizes.items.len - 1].texture_id = id;
        e.bytes += drawn.bytes();
        self.resident_bytes += drawn.bytes();
    }

    fn fail(self: *ImageCache, e: *Entry, err: anyerror) void {
        e.state = .failed;
        e.err = err;
        self.stats.failed += 1;
    }

    fn takeTextureId(self: *ImageCache) ?u32 {
        if (self.free_textures.pop()) |id| return id;
        if (self.next_texture > last_texture_id) return null;
        defer self.next_texture += 1;
        return self.next_texture;
    }

    /// Release unused textures until `extra` more bytes fit under the hard
    /// budget. False when even that is not enough.
    fn makeRoom(self: *ImageCache, extra: usize) bool {
        if (extra > self.limits.hard_bytes) return false;
        while (self.resident_bytes + extra > self.limits.hard_bytes) {
            if (!self.evictOldestUnused()) return false;
        }
        return true;
    }

    fn evictOldestUnused(self: *ImageCache) bool {
        var oldest: ?u64 = null;
        var oldest_used: u64 = std.math.maxInt(u64);
        var it = self.entries.iterator();
        while (it.next()) |kv| {
            const e = kv.value_ptr;
            if (e.referenced or e.state != .ready) continue;
            if (e.last_used < oldest_used) {
                oldest_used = e.last_used;
                oldest = kv.key_ptr.*;
            }
        }
        const key = oldest orelse return false;
        self.drop(key);
        self.stats.evicted += 1;
        return true;
    }

    fn drop(self: *ImageCache, key: u64) void {
        const kv = self.entries.fetchRemove(key) orelse return;
        var e = kv.value;
        while (e.sizes.items.len > 0) self.releaseSize(&e, e.sizes.items.len - 1);
        e.sizes.deinit(self.allocator);
        if (e.doc) |d| d.unref();
        if (e.job) |j| {
            // The worker still owns it; `harvest` frees it when it parks.
            j.cancelled.store(true, .release);
            self.stats.cancelled += 1;
        }
        if (e.texture_id != 0) {
            self.uploader.release(self.uploader.ctx, e.texture_id);
            self.free_textures.append(self.allocator, e.texture_id) catch {};
            self.resident_bytes -= e.bytes;
        }
    }

    /// After a commit: `isShown(ctx, key)` says whether a live node shows the
    /// key. Unshown decodes are cancelled, unshown failures forgotten (so a
    /// later request tries again), and unshown textures released oldest
    /// first while the cache is over its soft budget.
    pub fn sweep(self: *ImageCache, ctx: anytype, comptime isShown: fn (@TypeOf(ctx), u64) bool) void {
        self.clock += 1;
        var gone: std.ArrayList(u64) = .empty;
        defer gone.deinit(self.allocator);
        var it = self.entries.iterator();
        while (it.next()) |kv| {
            const e = kv.value_ptr;
            e.referenced = isShown(ctx, kv.key_ptr.*);
            if (e.referenced) {
                e.last_used = self.clock;
                continue;
            }
            if (e.state != .ready) gone.append(self.allocator, kv.key_ptr.*) catch {
                // Kept one more round; the next sweep tries again.
                continue;
            };
        }
        for (gone.items) |key| self.drop(key);
        while (self.resident_bytes > self.limits.soft_bytes) {
            if (!self.evictOldestUnused()) break;
        }
    }
};

// ---------------------------------------------------------------- tests

const TestGpu = struct {
    uploads: std.AutoHashMapUnmanaged(u32, [2]u32) = .empty,
    released: usize = 0,
    fail_next: bool = false,

    fn upload(raw: *anyopaque, id: u32, w: u32, h: u32, px: []const u8) anyerror!void {
        const self: *TestGpu = @ptrCast(@alignCast(raw));
        if (self.fail_next) {
            self.fail_next = false;
            return error.OutOfDeviceMemory;
        }
        try std.testing.expectEqual(@as(usize, w) * h * 4, px.len);
        try self.uploads.put(std.testing.allocator, id, .{ w, h });
    }

    fn release(raw: *anyopaque, id: u32) void {
        const self: *TestGpu = @ptrCast(@alignCast(raw));
        _ = self.uploads.remove(id);
        self.released += 1;
    }

    fn uploader(self: *TestGpu) Uploader {
        return .{ .ctx = self, .upload = upload, .release = release };
    }

    fn deinit(self: *TestGpu) void {
        self.uploads.deinit(std.testing.allocator);
    }
};

/// A valid PNG of `w` by `h` opaque red pixels, built with the deflate
/// "stored" mode so the test needs no encoder.
pub fn testPng(allocator: std.mem.Allocator, w: u32, h: u32) ![]u8 {
    return testPngWith(allocator, w, h, struct {
        fn px(_: u32, _: u32, _: u32, _: u32) [4]u8 {
            return .{ 255, 0, 0, 255 };
        }
    }.px);
}

/// A four-colour test card: red, green, blue and white quarters from the
/// top left, with a half-transparent band down the middle, so a golden
/// shows orientation, cropping and alpha.
pub fn testCard(allocator: std.mem.Allocator, w: u32, h: u32) ![]u8 {
    return testPngWith(allocator, w, h, struct {
        fn px(x: u32, y: u32, cw: u32, ch: u32) [4]u8 {
            if (x * 16 / cw == 7 or x * 16 / cw == 8) return .{ 0, 0, 0, 128 };
            const right = x * 2 >= cw;
            const bottom = y * 2 >= ch;
            return if (!right and !bottom) .{ 230, 40, 40, 255 } else if (right and !bottom) .{ 40, 200, 80, 255 } else if (!right) .{ 40, 90, 230, 255 } else .{ 245, 245, 245, 255 };
        }
    }.px);
}

/// A valid, uncompressed PNG whose pixels `pixel(x, y, w, h)` gives (RGBA).
pub fn testPngWith(allocator: std.mem.Allocator, w: u32, h: u32, comptime pixel: fn (u32, u32, u32, u32) [4]u8) ![]u8 {
    var raw: std.ArrayList(u8) = .empty;
    defer raw.deinit(allocator);
    for (0..h) |y| {
        try raw.append(allocator, 0);
        for (0..w) |x| try raw.appendSlice(allocator, &pixel(@intCast(x), @intCast(y), w, h));
    }
    var z: std.ArrayList(u8) = .empty;
    defer z.deinit(allocator);
    try z.appendSlice(allocator, &.{ 0x78, 0x01 });
    var off: usize = 0;
    while (true) {
        const n = @min(raw.items.len - off, 65535);
        const last = off + n == raw.items.len;
        try z.append(allocator, if (last) 1 else 0);
        try z.appendSlice(allocator, &std.mem.toBytes(std.mem.nativeToLittle(u16, @intCast(n))));
        try z.appendSlice(allocator, &std.mem.toBytes(std.mem.nativeToLittle(u16, ~@as(u16, @intCast(n)))));
        try z.appendSlice(allocator, raw.items[off..][0..n]);
        off += n;
        if (last) break;
    }
    try z.appendSlice(allocator, &std.mem.toBytes(std.mem.nativeToBig(u32, std.hash.Adler32.hash(raw.items))));

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, "\x89PNG\r\n\x1a\n");
    var ihdr: [13]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], w, .big);
    std.mem.writeInt(u32, ihdr[4..8], h, .big);
    ihdr[8..13].* = .{ 8, 6, 0, 0, 0 };
    try chunk(allocator, &out, "IHDR", &ihdr);
    try chunk(allocator, &out, "IDAT", z.items);
    try chunk(allocator, &out, "IEND", "");
    return out.toOwnedSlice(allocator);
}

fn chunk(allocator: std.mem.Allocator, out: *std.ArrayList(u8), kind: *const [4]u8, data: []const u8) !void {
    var len: [4]u8 = undefined;
    std.mem.writeInt(u32, &len, @intCast(data.len), .big);
    try out.appendSlice(allocator, &len);
    try out.appendSlice(allocator, kind);
    try out.appendSlice(allocator, data);
    var crc = std.hash.Crc32.init();
    crc.update(kind);
    crc.update(data);
    var c: [4]u8 = undefined;
    std.mem.writeInt(u32, &c, crc.final(), .big);
    try out.appendSlice(allocator, &c);
}

const Changes = struct {
    keys: std.ArrayList(u64) = .empty,
    fn note(self: *Changes, key: u64) void {
        self.keys.append(std.testing.allocator, key) catch {};
    }
};

fn all(_: void, _: u64) bool {
    return true;
}
fn none(_: void, _: u64) bool {
    return false;
}

test "a decode is shared, uploaded once and reported" {
    const a = std.testing.allocator;
    var gpu: TestGpu = .{};
    defer gpu.deinit();
    var cache = ImageCache.init(a, std.testing.io, gpu.uploader());
    defer cache.deinit();
    const png = try testPng(a, 3, 2);
    defer a.free(png);
    const src: Source = .{ .bytes = png };
    const key = keyOf(src);
    try cache.request(key, src);
    try cache.request(key, src);
    try std.testing.expectEqual(@as(u64, 1), cache.stats.decodes_started);
    try std.testing.expectEqual(@as(u64, 1), cache.stats.shared);
    try std.testing.expectEqual(State.loading, cache.get(key).?.state);
    cache.waitIdle();
    var ch: Changes = .{};
    defer ch.keys.deinit(a);
    try std.testing.expectEqual(@as(usize, 1), cache.harvest(&ch, Changes.note));
    try std.testing.expectEqualSlices(u64, &.{key}, ch.keys.items);
    const e = cache.get(key).?;
    try std.testing.expectEqual(State.ready, e.state);
    try std.testing.expectEqual(@as(u32, 3), e.width);
    try std.testing.expectEqual(@as(u32, 2), e.height);
    try std.testing.expectEqual(@as(usize, 24), cache.resident_bytes);
    try std.testing.expectEqual([2]u32{ 3, 2 }, gpu.uploads.get(e.texture_id).?);
}

test "bad data, missing files and oversized images fail cleanly" {
    const a = std.testing.allocator;
    var gpu: TestGpu = .{};
    defer gpu.deinit();
    var cache = ImageCache.init(a, std.testing.io, gpu.uploader());
    cache.limits.max_pixels = 100;
    defer cache.deinit();
    const big = try testPng(a, 20, 20);
    defer a.free(big);
    const garbage: Source = .{ .bytes = "not an image at all" };
    const missing: Source = .{ .path = "/nonexistent/zer0-missing.png" };
    const huge: Source = .{ .bytes = big };
    for ([_]Source{ garbage, missing, huge }) |s| try cache.request(keyOf(s), s);
    cache.waitIdle();
    var ch: Changes = .{};
    defer ch.keys.deinit(a);
    try std.testing.expectEqual(@as(usize, 3), cache.harvest(&ch, Changes.note));
    for ([_]Source{ garbage, missing, huge }) |s| try std.testing.expectEqual(State.failed, cache.get(keyOf(s)).?.state);
    try std.testing.expectEqual(error.FileNotFound, cache.get(keyOf(missing)).?.err.?);
    try std.testing.expectEqual(error.ImageTooLarge, cache.get(keyOf(huge)).?.err.?);
    try std.testing.expectEqual(@as(usize, 0), gpu.uploads.count());
    // A failure nobody shows is forgotten, so asking again retries.
    cache.sweep({}, none);
    try std.testing.expect(cache.get(keyOf(garbage)) == null);
}

test "size checks catch overflow before allocating" {
    try std.testing.expectError(error.ImageTooLarge, checkSize(70000, 70000, .{ .max_dimension = 100000, .max_pixels = 1 << 32 }));
    try std.testing.expectError(error.ImageTooLarge, checkSize(20000, 10, .{}));
    try std.testing.expectError(error.EmptyImage, checkSize(0, 10, .{}));
    try checkSize(100, 100, .{});
    try std.testing.expectError(error.ImageTooLarge, pixelBytes(std.math.maxInt(u32), std.math.maxInt(u32)));
}

test "a decode nobody shows any more is cancelled and its result dropped" {
    const a = std.testing.allocator;
    var gpu: TestGpu = .{};
    defer gpu.deinit();
    var cache = ImageCache.init(a, std.testing.io, gpu.uploader());
    defer cache.deinit();
    const png = try testPng(a, 4, 4);
    defer a.free(png);
    const src: Source = .{ .bytes = png };
    const key = keyOf(src);
    try cache.request(key, src);
    cache.sweep({}, none);
    try std.testing.expect(cache.get(key) == null);
    try std.testing.expectEqual(@as(u64, 1), cache.stats.cancelled);
    cache.waitIdle();
    var ch: Changes = .{};
    defer ch.keys.deinit(a);
    try std.testing.expectEqual(@as(usize, 0), cache.harvest(&ch, Changes.note));
    try std.testing.expectEqual(@as(usize, 0), gpu.uploads.count());
    // Requested again, it decodes afresh and the stale result cannot win.
    try cache.request(key, src);
    cache.waitIdle();
    try std.testing.expectEqual(@as(usize, 1), cache.harvest(&ch, Changes.note));
    try std.testing.expectEqual(State.ready, cache.get(key).?.state);
}

test "unused textures go oldest first past the soft budget; the hard budget refuses" {
    const a = std.testing.allocator;
    var gpu: TestGpu = .{};
    defer gpu.deinit();
    var cache = ImageCache.init(a, std.testing.io, gpu.uploader());
    cache.limits.soft_bytes = 2 * 64;
    cache.limits.hard_bytes = 3 * 64;
    defer cache.deinit();
    var keys: [4]u64 = undefined;
    var pngs: [4][]u8 = @splat(&.{});
    defer for (pngs) |p| a.free(p);
    var ch: Changes = .{};
    defer ch.keys.deinit(a);
    // Four 4x4 images (64 bytes each), loaded one after another, each shown
    // at the sweep after it loads, so 0 is the least recently shown.
    for (0..4) |i| {
        const png = try testPng(a, 4, 4);
        defer a.free(png);
        // Distinct bytes per image: one byte after IEND, which decoders skip.
        pngs[i] = try a.alloc(u8, png.len + 1);
        @memcpy(pngs[i][0..png.len], png);
        pngs[i][png.len] = @intCast(i);
        const s: Source = .{ .bytes = pngs[i] };
        keys[i] = keyOf(s);
        try cache.request(keys[i], s);
        cache.waitIdle();
        _ = cache.harvest(&ch, Changes.note);
        cache.sweep({}, all);
    }
    // Three fit under the hard budget; the fourth needed room and every
    // texture was still shown, so none could be released for it.
    try std.testing.expectEqual(State.failed, cache.get(keys[3]).?.state);
    try std.testing.expectEqual(error.ImageBudgetExceeded, cache.get(keys[3]).?.err.?);
    try std.testing.expectEqual(@as(usize, 3 * 64), cache.resident_bytes);

    // Only image 2 is still shown: the soft budget releases 0, then 1.
    const Shown = struct {
        key: u64,
        fn f(self: @This(), k: u64) bool {
            return k == self.key;
        }
    };
    cache.sweep(Shown{ .key = keys[2] }, Shown.f);
    try std.testing.expect(cache.get(keys[0]) == null);
    try std.testing.expect(cache.get(keys[1]) != null);
    try std.testing.expect(cache.get(keys[3]) == null);
    try std.testing.expectEqual(cache.limits.soft_bytes, cache.resident_bytes);
    try std.testing.expect(cache.get(keys[2]) != null);
    try std.testing.expectEqual(@as(u64, 1), cache.stats.evicted);
}

test "an upload failure marks the entry failed and returns the texture id" {
    const a = std.testing.allocator;
    var gpu: TestGpu = .{ .fail_next = true };
    defer gpu.deinit();
    var cache = ImageCache.init(a, std.testing.io, gpu.uploader());
    defer cache.deinit();
    const png = try testPng(a, 2, 2);
    defer a.free(png);
    const s: Source = .{ .static_bytes = png };
    try cache.request(keyOf(s), s);
    cache.waitIdle();
    var ch: Changes = .{};
    defer ch.keys.deinit(a);
    _ = cache.harvest(&ch, Changes.note);
    try std.testing.expectEqual(error.OutOfDeviceMemory, cache.get(keyOf(s)).?.err.?);
    try std.testing.expectEqual(@as(usize, 1), cache.free_textures.items.len);
}
