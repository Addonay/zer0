//! Owners: the state and lifetime of one `View.scope` (spec 39, 40).
//!
//! A scope's builder asks its view for `v.owner()` and keeps local state in
//! it with `remember`, keyed by name instead of call order. The state lives
//! in a reactive `Scope` that the runtime ties to the scope's mount once the
//! first build of it commits, so it survives rebuilds and goes away with the
//! mount. Effects and mount hooks are only declared during a build; they
//! start after a successful commit, so a build that fails starts nothing and
//! the state it made for new owners is dropped.
//!
//! ```zig
//! fn details(app: *App, v: *zer0.View(Action)) !void {
//!     const owner = try v.owner();
//!     const open = try owner.remember(.open, bool, false);
//!     try v.button(.toggle, .{ .label = "More", .activate = .{ .toggle = open } });
//!     if (try v.read(open)) try v.label(.extra, app.notes, .{});
//! }
//! // in onAction: .toggle => |c| try c.set(!try c.get()),
//! ```
const std = @import("std");
const reactive = @import("../reactive/root.zig");
const ids = @import("ids.zig");
const widget = @import("widget.zig");

const ScopeId = reactive.ids.ScopeId;
const log = std.log.scoped(.zer0);

/// A hook or effect declared by the build in progress, with its own copy of
/// the context it was given.
const Pending = struct {
    kind: enum { mount, unmount, effect },
    scope: ScopeId,
    key: u64 = 0,
    ctx: *anyopaque,
    /// For mount hooks: run it. For effects: create it in the scope.
    run: *const fn (*Store, ScopeId, u64, *anyopaque) anyerror!void,
    /// For unmount hooks: what the scope's cleanup runs.
    cleanup: ?*const fn (*anyopaque) void = null,
    free: *const fn (std.mem.Allocator, *anyopaque) void,
};

const Fresh = struct {
    path: widget.PathId,
    scope: ScopeId,
    staged_index: u32,
};

const EffectKey = struct { scope: u64, key: u64 };
const EffectEntry = struct { id: reactive.ids.EffectId, epoch: u64 };

/// Every owner of one window, keyed by the path of its scope node.
pub const Store = struct {
    allocator: std.mem.Allocator,
    graph: *reactive.Graph,
    scopes: *reactive.ScopeTree,
    owners: std.AutoHashMapUnmanaged(widget.PathId, ScopeId) = .empty,
    fresh: std.ArrayList(Fresh) = .empty,
    pending: std.ArrayList(Pending) = .empty,
    effects: std.AutoHashMapUnmanaged(EffectKey, EffectEntry) = .empty,
    /// Owners whose builder asked for them in the build in progress.
    touched: std.AutoHashMapUnmanaged(u64, void) = .empty,
    epoch: u64 = 0,
    building: bool = false,
    /// Background work; work tied to an owner is cancelled when it goes.
    tasks: ?*reactive.task.Registry = null,
    /// Resources declared with `Owner.resource`, by owner and key.
    resources: std.AutoHashMapUnmanaged(EffectKey, ResourceEntry) = .empty,
    /// Resources whose input the build in progress changed.
    kicked: std.ArrayList(EffectKey) = .empty,
    /// The runtime's clock, for debounce deadlines.
    now_ns: i64 = 0,
    /// Hears hooks that failed; the runtime counts and logs them.
    on_error_ctx: ?*anyopaque = null,
    on_error: ?*const fn (?*anyopaque, anyerror) void = null,

    pub fn init(allocator: std.mem.Allocator, graph: *reactive.Graph, scopes: *reactive.ScopeTree) Store {
        return .{ .allocator = allocator, .graph = graph, .scopes = scopes };
    }

    pub fn deinit(self: *Store) void {
        self.abortBuild();
        self.disposeAll();
        self.owners.deinit(self.allocator);
        self.fresh.deinit(self.allocator);
        self.pending.deinit(self.allocator);
        self.effects.deinit(self.allocator);
        self.touched.deinit(self.allocator);
        self.resources.deinit(self.allocator);
        self.kicked.deinit(self.allocator);
        self.* = undefined;
    }

    /// Drop every owner now, running unmount hooks, while what they refer
    /// to is still alive.
    pub fn disposeAll(self: *Store) void {
        var it = self.owners.valueIterator();
        while (it.next()) |sid| {
            if (self.tasks) |t| t.cancelOwner(scopeBits(sid.*));
            self.scopes.disposeScope(sid.*);
        }
        self.owners.clearRetainingCapacity();
        self.effects.clearRetainingCapacity();
    }

    /// A build is about to run.
    pub fn beginBuild(self: *Store) void {
        self.abortBuild();
        self.epoch += 1;
        self.building = true;
        self.touched.clearRetainingCapacity();
    }

    /// The build failed: new owners and everything declared are dropped and
    /// nothing runs.
    pub fn abortBuild(self: *Store) void {
        for (self.fresh.items) |f| {
            _ = self.owners.remove(f.path);
            self.scopes.disposeScope(f.scope);
        }
        self.fresh.clearRetainingCapacity();
        for (self.pending.items) |p| p.free(self.allocator, p.ctx);
        self.pending.clearRetainingCapacity();
        for (self.kicked.items) |k| if (self.resources.get(k)) |e| e.vtable.abort(e.ptr);
        self.kicked.clearRetainingCapacity();
        self.building = false;
    }

    /// The owner of the scope node at `path`, staged at `staged_index`.
    pub fn ownerAt(self: *Store, path: widget.PathId, staged_index: u32) !Owner {
        if (!self.building) return error.NoOwnerHere;
        if (self.owners.get(path)) |sid| {
            if (self.scopes.isAlive(sid)) {
                try self.touched.put(self.allocator, scopeBits(sid), {});
                return .{ .store = self, .scope = sid, .path = path, .first = self.isFresh(sid) };
            }
        }
        try self.owners.ensureUnusedCapacity(self.allocator, 1);
        try self.fresh.ensureUnusedCapacity(self.allocator, 1);
        try self.touched.ensureUnusedCapacity(self.allocator, 1);
        const s = try self.scopes.createRoot();
        self.owners.putAssumeCapacity(path, s.id);
        self.fresh.appendAssumeCapacity(.{ .path = path, .scope = s.id, .staged_index = staged_index });
        self.touched.putAssumeCapacity(scopeBits(s.id), {});
        return .{ .store = self, .scope = s.id, .path = path, .first = true };
    }

    fn isFresh(self: *const Store, sid: ScopeId) bool {
        for (self.fresh.items) |f| if (f.scope.eql(sid)) return true;
        return false;
    }

    /// The build committed. `Mounts` resolves a staged node index to its
    /// mount (`mountOf`) and hands an owner's scope to it (`adopt`), so the
    /// mount's release disposes the scope. Effects are created and queued;
    /// mount hooks run.
    pub fn commitBuild(self: *Store, mounts: anytype) void {
        defer self.building = false;
        for (self.fresh.items) |f| {
            const m = mounts.mountOf(f.staged_index);
            if (m == null or !(mounts.adopt(m.?, f.scope))) {
                _ = self.owners.remove(f.path);
                self.scopes.disposeScope(f.scope);
            }
        }
        for (self.kicked.items) |k| if (self.resources.get(k)) |e| e.vtable.commit(e.ptr);
        self.kicked.clearRetainingCapacity();
        // Effects first, so a mount hook's writes reach them.
        for (self.pending.items) |p| {
            if (p.kind != .effect or !self.scopes.isAlive(p.scope)) continue;
            const k: EffectKey = .{ .scope = scopeBits(p.scope), .key = p.key };
            if (self.effects.getPtr(k)) |e| {
                if (self.graph.isAlive(reactive.ids.toNodeId(e.id))) {
                    e.epoch = self.epoch;
                    continue;
                }
            }
            p.run(self, p.scope, p.key, p.ctx) catch |err| self.fail(err);
        }
        self.pruneEffects();
        for (self.pending.items) |p| {
            const first = self.scopes.isAlive(p.scope) and self.isFresh(p.scope);
            switch (p.kind) {
                .effect => {},
                .mount => if (first) p.run(self, p.scope, p.key, p.ctx) catch |err| self.fail(err),
                .unmount => if (first) {
                    // The scope takes over the context and frees it.
                    if (self.scopes.addCleanup(p.scope, p.ctx, p.cleanup.?, p.free)) |_| continue else |err| self.fail(err);
                },
            }
            p.free(self.allocator, p.ctx);
        }
        self.pending.clearRetainingCapacity();
        self.fresh.clearRetainingCapacity();
    }

    /// Effects of owners rebuilt in this build that it no longer declares
    /// stop; entries of owners that went away are forgotten.
    fn pruneEffects(self: *Store) void {
        while (true) {
            var it = self.effects.iterator();
            const doomed: ?EffectKey = while (it.next()) |e| {
                const alive = self.graph.isAlive(reactive.ids.toNodeId(e.value_ptr.id));
                if (!alive) break e.key_ptr.*;
                if (self.touched.contains(e.key_ptr.scope) and e.value_ptr.epoch != self.epoch) {
                    self.graph.disposeNode(reactive.ids.toNodeId(e.value_ptr.id));
                    break e.key_ptr.*;
                }
            } else null;
            const k = doomed orelse return;
            _ = self.effects.remove(k);
        }
    }

    fn fail(self: *Store, err: anyerror) void {
        if (self.on_error) |f| f(self.on_error_ctx, err) else log.warn("owner hook failed: {s}", .{@errorName(err)});
    }

    /// Forget owners whose scope went away with their mount, and cancel
    /// the work tied to them.
    pub fn pruneDead(self: *Store) void {
        while (true) {
            var it = self.owners.iterator();
            const dead = while (it.next()) |e| {
                if (!self.scopes.isAlive(e.value_ptr.*)) break e;
            } else return;
            if (self.tasks) |t| t.cancelOwner(scopeBits(dead.value_ptr.*));
            _ = self.owners.remove(dead.key_ptr.*);
        }
    }

    pub fn count(self: *const Store) usize {
        return self.owners.count();
    }

    /// Start debounced resource fetches that are due at `now_ns`.
    pub fn pollResources(self: *Store, now_ns: i64) void {
        self.now_ns = now_ns;
        var it = self.resources.valueIterator();
        while (it.next()) |e| e.vtable.poll(e.ptr, now_ns);
    }

    /// The earliest debounce deadline, in the runtime's clock.
    pub fn nextDeadline(self: *Store) ?i64 {
        var best: ?i64 = null;
        var it = self.resources.valueIterator();
        while (it.next()) |e| if (e.vtable.deadline(e.ptr)) |d| {
            best = if (best) |b| @min(b, d) else d;
        };
        return best;
    }
};

const ResourceEntry = struct {
    ptr: *anyopaque,
    vtable: *const ResourceVTable,
};

const ResourceVTable = struct {
    /// The build that changed the input committed: ask for a fetch.
    commit: *const fn (*anyopaque) void,
    /// The build failed: forget the input it declared.
    abort: *const fn (*anyopaque) void,
    poll: *const fn (*anyopaque, i64) void,
    deadline: *const fn (*anyopaque) ?i64,
};

/// How `Owner.resource` loads. `In` is what the fetch depends on: a new
/// value (by `eql`, or by value, or by bytes for `[]const u8`) starts a new
/// attempt. A `[]const u8` input is copied for each attempt; any other
/// slice in it must outlive the attempt.
pub fn ResourceOptions(comptime In: type, comptime T: type) type {
    return struct {
        input: In,
        /// `.latest` cancels the running attempt when the input changes;
        /// `.ignore_duplicate` keeps it and ignores new input until it ends.
        policy: reactive.resource.Policy = .latest,
        /// Wait this long after the last input change before fetching.
        debounce_ms: u32 = 0,
        /// Show the last value while a new one loads (`refreshing`), as
        /// long as `domain` is the same.
        keep_previous: bool = true,
        /// What the data belongs to, such as an account: a value from
        /// another domain is never kept while the next one loads.
        domain: u64 = 0,
        eql: ?*const fn (In, In) bool = null,
        /// Frees a value that is replaced or dropped.
        destroy: ?*const fn (T) void = null,
    };
}

fn fnInfo(comptime start: anytype) std.lang.Type.Fn {
    return @typeInfo(@TypeOf(start)).@"fn";
}

/// What a resource's `start` takes after its optional `zer0.Task`.
pub fn InputOf(comptime start: anytype) type {
    const params = fnInfo(start).param_types;
    return params[params.len - 1].?;
}

/// What a resource's `start` produces, without its error set.
pub fn ValueOf(comptime start: anytype) type {
    const R = fnInfo(start).return_type.?;
    return switch (@typeInfo(R)) {
        .error_union => |eu| eu.payload,
        else => R,
    };
}

fn ownInput(comptime In: type, a: std.mem.Allocator, v: In) !In {
    return if (In == []const u8) a.dupe(u8, v) else v;
}

fn freeInput(comptime In: type, a: std.mem.Allocator, v: In) void {
    if (In == []const u8) a.free(v);
}

fn inputEql(comptime In: type, eql: ?*const fn (In, In) bool, x: In, y: In) bool {
    if (eql) |f| return f(x, y);
    if (In == []const u8) return std.mem.eql(u8, x, y);
    return std.meta.eql(x, y);
}

fn ResourceRecord(comptime start: anytype) type {
    const In = InputOf(start);
    const T = ValueOf(start);
    const R = fnInfo(start).return_type.?;
    const Load = reactive.Load(T);
    return struct {
        const Self = @This();
        store: *Store,
        scope: ScopeId,
        key: EffectKey,
        ctrl: reactive.ResourceController(T),
        cell: reactive.Cell(Load),
        opts: ResourceOptions(In, T),
        /// The input of the last commit, owned.
        input: ?In = null,
        /// The input the build in progress declared, owned, if it differs.
        next: ?In = null,
        rev: u64 = 0,

        const vtable: ResourceVTable = .{ .commit = commit, .abort = abort, .poll = poll, .deadline = deadline };

        fn create(store: *Store, sid: ScopeId, k: EffectKey, opts: ResourceOptions(In, T)) !*Self {
            const a = store.allocator;
            const s: reactive.Scope = .{ .tree = store.scopes, .id = sid };
            try store.resources.ensureUnusedCapacity(a, 1);
            const self = try a.create(Self);
            errdefer a.destroy(self);
            self.* = .{
                .store = store,
                .scope = sid,
                .key = k,
                .ctrl = .init(a, 0, 1, opts.policy, .fromMs(opts.debounce_ms), opts.keep_previous),
                // Only changes are published, so no comparison is needed.
                .cell = try s.cellWithPolicy(Load, .idle, reactive.equality.alwaysChangedPolicy()),
                .opts = opts,
            };
            self.ctrl.destroy_ctx = self;
            self.ctrl.destroy_with = destroyValue;
            // The record goes with its owner.
            try store.scopes.addCleanup(sid, self, release, null);
            store.resources.putAssumeCapacity(k, .{ .ptr = self, .vtable = &vtable });
            return self;
        }

        fn destroyValue(raw: ?*anyopaque, v: T) void {
            const self: *Self = @ptrCast(@alignCast(raw.?));
            if (self.opts.destroy) |f| f(v);
        }

        /// The owner went away: cancel the attempt, free what is held.
        fn release(raw: *anyopaque) void {
            const self: *Self = @ptrCast(@alignCast(raw));
            const a = self.store.allocator;
            if (self.store.tasks) |t| t.cancelKey(self.taskKey());
            _ = self.store.resources.remove(self.key);
            self.ctrl.deinit();
            if (self.input) |v| freeInput(In, a, v);
            if (self.next) |v| freeInput(In, a, v);
            a.destroy(self);
        }

        fn taskKey(self: *const Self) u64 {
            return @intFromPtr(self) | 1;
        }

        /// During a build: note the declared input.
        fn declare(self: *Self, input: In) !void {
            const same_as = if (self.next) |n| n else self.input;
            if (same_as) |cur| if (inputEql(In, self.opts.eql, cur, input)) return;
            const owned = try ownInput(In, self.store.allocator, input);
            if (self.next) |n| freeInput(In, self.store.allocator, n) else try self.store.kicked.append(self.store.allocator, self.key);
            self.next = owned;
        }

        fn abort(raw: *anyopaque) void {
            const self: *Self = @ptrCast(@alignCast(raw));
            if (self.next) |n| freeInput(In, self.store.allocator, n);
            self.next = null;
        }

        fn commit(raw: *anyopaque) void {
            const self: *Self = @ptrCast(@alignCast(raw));
            const n = self.next orelse return;
            self.next = null;
            if (self.input) |old| freeInput(In, self.store.allocator, old);
            self.input = n;
            self.rev += 1;
            if (self.ctrl.request(.fromNs(self.store.now_ns), self.opts.domain, self.rev)) |adm| self.startAttempt(adm);
            self.publish();
        }

        fn poll(raw: *anyopaque, now_ns: i64) void {
            const self: *Self = @ptrCast(@alignCast(raw));
            if (self.ctrl.pending_debounce_until == null) return;
            if (self.ctrl.pollDebounce(.fromNs(now_ns))) |adm| {
                self.startAttempt(adm);
                self.publish();
            }
        }

        fn deadline(raw: *anyopaque) ?i64 {
            const self: *Self = @ptrCast(@alignCast(raw));
            const d = self.ctrl.pending_debounce_until orelse return null;
            return d.ns;
        }

        fn publish(self: *Self) void {
            self.cell.set(self.ctrl.state) catch |err| self.store.fail(err);
        }

        const Pay = struct {
            rec: *Self,
            request: reactive.ids.RequestId,
            input: In,
            allocator: std.mem.Allocator,
            destroy: ?*const fn (T) void,
        };

        pub const Hooks = struct {
            pub fn deliver(p: *Pay, result: R, _: *const reactive.task.Sink) anyerror!void {
                freeInput(In, p.allocator, p.input);
                p.rec.complete(p.request, result);
            }
            pub fn discard(p: *Pay, result: R) void {
                freeInput(In, p.allocator, p.input);
                const f = p.destroy orelse return;
                if (@typeInfo(R) == .error_union) {
                    if (result) |v| f(v) else |_| {}
                } else f(result);
            }
        };

        fn startAttempt(self: *Self, adm: reactive.resource.AdmittedRequest) void {
            const tasks = self.store.tasks orelse return self.failWith(.unavailable, "no background work here");
            const a = self.store.allocator;
            const input = ownInput(In, a, self.input.?) catch return self.failWith(.out_of_memory, "OutOfMemory");
            const pay: Pay = .{ .rec = self, .request = adm.request_id, .input = input, .allocator = a, .destroy = self.opts.destroy };
            _ = tasks.spawn(start, .{input}, pay, Hooks, .{ .key = self.taskKey(), .owner = scopeBits(self.scope) }) catch |err| {
                freeInput(In, a, input);
                self.failWith(.unavailable, @errorName(err));
            };
        }

        fn failWith(self: *Self, kind: reactive.resource.FailureKind, summary: []const u8) void {
            const req = self.ctrl.active_request orelse return;
            _ = self.ctrl.completeFailure(0, 1, req, .{ .kind = kind, .summary = summary });
        }

        fn complete(self: *Self, request: reactive.ids.RequestId, result: R) void {
            if (@typeInfo(R) == .error_union) {
                const v = result catch |err| {
                    const kind: reactive.resource.FailureKind = if (err == error.Canceled) .cancelled else .io;
                    if (self.ctrl.completeFailure(0, 1, request, .{ .kind = kind, .summary = @errorName(err) })) self.publish();
                    return;
                };
                self.accept(request, v);
            } else self.accept(request, result);
        }

        fn accept(self: *Self, request: reactive.ids.RequestId, v: T) void {
            // A stale value is destroyed by the controller.
            if (self.ctrl.completeSuccess(0, 1, request, v)) self.publish();
        }
    };
}

fn scopeBits(sid: ScopeId) u64 {
    return (@as(u64, sid.generation) << 32) | sid.slot;
}

/// The owner of one scope: what `v.owner()` returns while it builds.
pub const Owner = struct {
    store: *Store,
    scope: ScopeId,
    path: widget.PathId,
    /// True until the first build of this owner commits.
    first: bool,

    /// The reactive scope holding this owner's state, for memos and cells
    /// that should go away with it.
    pub fn reactiveScope(self: Owner) reactive.Scope {
        return .{ .tree = self.store.scopes, .id = self.scope };
    }

    /// An id that stays the same for this owner's lifetime and is never
    /// reused, for tasks tied to it (`Ui.spawn`'s `owner`).
    pub fn token(self: Owner) u64 {
        return scopeBits(self.scope);
    }

    /// State kept under `key`, made with `initial` on the first build.
    /// Read it with `v.read` so the scope rebuilds when it changes; change
    /// it from an action, for instance by passing the cell in the action.
    /// The same key with another type is `error.TypeMismatch`.
    pub fn remember(self: Owner, key: anytype, comptime T: type, initial: T) !reactive.Cell(T) {
        return self.reactiveScope().remember(ids.normalizeKey(key), T, initial);
    }

    /// `remember` with a factory, run only when the state is made.
    pub fn rememberWith(self: Owner, key: anytype, comptime T: type, ctx: anytype, comptime factory: fn (@TypeOf(ctx)) anyerror!T) !reactive.Cell(T) {
        return self.reactiveScope().rememberWith(ids.normalizeKey(key), T, ctx, factory);
    }

    /// Run `run(ctx, reads)` after the commit that first declares it, and
    /// again after any commit that changes what it read through `reads`.
    /// It may post actions (`Ui.send`) but not write cells. It stops when
    /// the owner goes away, or when a rebuild of the owner stops declaring
    /// `key`. `ctx` is copied when the effect starts.
    pub fn effect(self: Owner, key: anytype, ctx: anytype, comptime run: fn (@TypeOf(ctx), *reactive.Reads) anyerror!void) !void {
        const Ctx = @TypeOf(ctx);
        const Wrap = struct {
            user: Ctx,
            fn body(r: *reactive.Reads, w: @This()) anyerror!?reactive.graph.CleanupFn {
                try run(w.user, r);
                return null;
            }
            fn create(store: *Store, sid: ScopeId, k: u64, raw: *anyopaque) anyerror!void {
                const c: *Ctx = @ptrCast(@alignCast(raw));
                try store.effects.ensureUnusedCapacity(store.allocator, 1);
                const s: reactive.Scope = .{ .tree = store.scopes, .id = sid };
                const id = try s.effect(@This(){ .user = c.* }, body);
                store.effects.putAssumeCapacity(.{ .scope = scopeBits(sid), .key = k }, .{ .id = id, .epoch = store.epoch });
            }
        };
        try self.declare(.effect, ctx, Wrap.create, null, keyHash(key));
    }

    /// A value loaded in the background by `start(task, input)`, starting
    /// after the commit that first declares it and again whenever `input`
    /// changes, and cancelled when the owner goes. Read the result with
    /// `v.read` (or use `View.resource`, which does). A new attempt for the
    /// same input: change something in the input, such as a retry count.
    pub fn resource(self: Owner, key: anytype, comptime start: anytype, opts: ResourceOptions(InputOf(start), ValueOf(start))) !reactive.Read(reactive.Load(ValueOf(start))) {
        switch (opts.policy) {
            .latest, .ignore_duplicate => {},
            // Those order or share work across many keys: SerialQueue,
            // JoinCoordinator and BoundedPool are for services.
            else => return error.UnsupportedPolicy,
        }
        const Rec = ResourceRecord(start);
        const k: EffectKey = .{ .scope = scopeBits(self.scope), .key = keyHash(key) };
        const rec: *Rec = if (self.store.resources.get(k)) |e| blk: {
            if (e.vtable != &Rec.vtable) return error.TypeMismatch;
            break :blk @ptrCast(@alignCast(e.ptr));
        } else try Rec.create(self.store, self.scope, k, opts);
        rec.opts.eql = opts.eql;
        rec.opts.destroy = opts.destroy;
        try rec.declare(opts.input);
        return rec.cell.readOnly();
    }

    /// Run `f(ctx)` once, after the first build of this owner commits.
    /// It may write cells.
    pub fn onMount(self: Owner, ctx: anytype, comptime f: fn (@TypeOf(ctx)) anyerror!void) !void {
        if (!self.first) return;
        const Ctx = @TypeOf(ctx);
        const W = struct {
            fn run(_: *Store, _: ScopeId, _: u64, raw: *anyopaque) anyerror!void {
                return f(@as(*Ctx, @ptrCast(@alignCast(raw))).*);
            }
        };
        try self.declare(.mount, ctx, W.run, null, 0);
    }

    /// Run `f(ctx)` when this owner goes away with its mount, or when the
    /// window closes. Declared on the first build; later calls are ignored.
    pub fn onUnmount(self: Owner, ctx: anytype, comptime f: fn (@TypeOf(ctx)) void) !void {
        if (!self.first) return;
        const Ctx = @TypeOf(ctx);
        const W = struct {
            fn run(_: *Store, _: ScopeId, _: u64, _: *anyopaque) anyerror!void {}
            fn cleanup(raw: *anyopaque) void {
                f(@as(*Ctx, @ptrCast(@alignCast(raw))).*);
            }
        };
        try self.declare(.unmount, ctx, W.run, W.cleanup, 0);
    }

    fn declare(
        self: Owner,
        kind: @FieldType(Pending, "kind"),
        ctx: anytype,
        run: *const fn (*Store, ScopeId, u64, *anyopaque) anyerror!void,
        cleanup: ?*const fn (*anyopaque) void,
        key: u64,
    ) !void {
        const Ctx = @TypeOf(ctx);
        const a = self.store.allocator;
        try self.store.pending.ensureUnusedCapacity(a, 1);
        const copy = try a.create(Ctx);
        copy.* = ctx;
        self.store.pending.appendAssumeCapacity(.{
            .kind = kind,
            .scope = self.scope,
            .key = key,
            .ctx = @ptrCast(copy),
            .run = run,
            .cleanup = cleanup,
            .free = struct {
                fn free(al: std.mem.Allocator, raw: *anyopaque) void {
                    al.destroy(@as(*Ctx, @ptrCast(@alignCast(raw))));
                }
            }.free,
        });
    }
};

fn keyHash(key: anytype) u64 {
    return ids.normalizeKey(key).hashOf();
}

test "owners keep state across builds, start effects after commit and drop with their mount" {
    const a = std.testing.allocator;
    var g = reactive.Graph.init(a);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var store = Store.init(a, &g, &scopes);
    defer store.deinit();

    const Probe = struct {
        mounted: u32 = 0,
        unmounted: u32 = 0,
        runs: u32 = 0,
        fn mount(p: *@This()) anyerror!void {
            p.mounted += 1;
        }
        fn unmount(p: *@This()) void {
            p.unmounted += 1;
        }
        fn eff(p: *@This(), _: *reactive.Reads) anyerror!void {
            p.runs += 1;
        }
    };
    var probe: Probe = .{};
    // A stand-in for the mount tree: one adopted scope per mount.
    const Mounts = struct {
        adopted: ?ScopeId = null,
        fn mountOf(_: *@This(), idx: u32) ?ids.MountId {
            return ids.MountId.init(idx, 1);
        }
        fn adopt(m: *@This(), _: ids.MountId, sid: ScopeId) bool {
            m.adopted = sid;
            return true;
        }
    };
    var mounts: Mounts = .{};

    // A failed first build keeps nothing and runs nothing.
    store.beginBuild();
    {
        const o = try store.ownerAt(42, 3);
        _ = try o.remember(.open, bool, true);
        try o.onMount(&probe, Probe.mount);
        try o.onUnmount(&probe, Probe.unmount);
        try o.effect(.watch, &probe, Probe.eff);
    }
    store.abortBuild();
    try std.testing.expectEqual(@as(usize, 0), store.count());
    try std.testing.expectEqual(@as(u32, 0), probe.mounted + probe.unmounted);

    store.beginBuild();
    var cell: reactive.Cell(bool) = undefined;
    {
        const o = try store.ownerAt(42, 3);
        try std.testing.expect(o.first);
        cell = try o.remember(.open, bool, false);
        try std.testing.expectError(error.TypeMismatch, o.remember(.open, u32, 1));
        try o.onMount(&probe, Probe.mount);
        try o.onUnmount(&probe, Probe.unmount);
        try o.effect(.watch, &probe, Probe.eff);
    }
    store.commitBuild(&mounts);
    try std.testing.expectEqual(@as(u32, 1), probe.mounted);
    _ = try g.flushEffects();
    try std.testing.expectEqual(@as(u32, 1), probe.runs);

    // A rebuild finds the same state and starts nothing twice.
    try cell.set(true);
    store.beginBuild();
    {
        const o = try store.ownerAt(42, 3);
        try std.testing.expect(!o.first);
        const again = try o.remember(.open, bool, false);
        try std.testing.expect(try again.get());
        try o.onMount(&probe, Probe.mount);
        try o.effect(.watch, &probe, Probe.eff);
    }
    store.commitBuild(&mounts);
    _ = try g.flushEffects();
    try std.testing.expectEqual(@as(u32, 1), probe.mounted);
    try std.testing.expectEqual(@as(u32, 1), probe.runs);

    // A rebuild that no longer declares the effect stops it.
    store.beginBuild();
    _ = try store.ownerAt(42, 3);
    store.commitBuild(&mounts);
    try std.testing.expectEqual(@as(usize, 0), store.effects.count());

    // The mount goes away: its scope with it, running the unmount hook.
    scopes.disposeScope(mounts.adopted.?);
    store.pruneDead();
    try std.testing.expectEqual(@as(u32, 1), probe.unmounted);
    try std.testing.expectEqual(@as(usize, 0), store.count());
}
